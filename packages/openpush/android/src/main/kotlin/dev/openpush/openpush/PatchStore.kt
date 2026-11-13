package dev.openpush.openpush

import android.content.Context
import android.content.pm.PackageInfo
import android.os.Build
import android.os.Process
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/**
 * Owns everything under `<filesDir>/openpush/`: the state file and the patch
 * libraries. All decisions about which library boots, and whether a patch
 * survives a crashing boot, are made here, in Kotlin, so that they hold even
 * when Dart never starts.
 *
 * Layout:
 * ```
 * <filesDir>/openpush/state.json
 * <filesDir>/openpush/patches/<patch_number>/libapp.so
 * <filesDir>/openpush/tmp/              (downloads in progress, owned by Dart)
 * ```
 *
 * The engine only accepts an AOT library that lives inside `filesDir` and
 * ends in `.so` (see FlutterLoader.getSafeAotSharedLibraryName), which this
 * layout satisfies.
 */
internal class PatchStore(private val context: Context) {

    companion object {
        const val TAG = "openpush"
        const val STATE_VERSION = 1

        /** Boots that ended without a health confirmation before a patch is dropped. */
        const val MAX_BOOT_FAILURES = 2
    }

    val root: File get() = File(context.filesDir, "openpush")
    val patchesDir: File get() = File(root, "patches")
    val tmpDir: File get() = File(root, "tmp")
    private val stateFile: File get() = File(root, "state.json")

    /** `versionName+versionCode` of the running app; must equal the patch's release id. */
    val releaseId: String
        get() {
            val info: PackageInfo = context.packageManager.getPackageInfo(context.packageName, 0)
            val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else {
                @Suppress("DEPRECATION") info.versionCode.toLong()
            }
            return "${info.versionName}+$code"
        }

    /** ABI of the running process, which is the ABI the patch library must target. */
    val abi: String
        get() {
            val candidates = if (Process.is64Bit()) Build.SUPPORTED_64_BIT_ABIS else Build.SUPPORTED_32_BIT_ABIS
            return candidates.firstOrNull() ?: Build.SUPPORTED_ABIS.first()
        }

    fun patchLibrary(patchNumber: Int): File = File(File(patchesDir, patchNumber.toString()), "libapp.so")

    // ------------------------------------------------------------------ state

    @Synchronized
    fun readState(): JSONObject {
        if (!stateFile.exists()) return newState()
        return try {
            val parsed = JSONObject(stateFile.readText())
            if (parsed.optInt("version", 0) != STATE_VERSION) newState() else parsed
        } catch (e: Exception) {
            Log.e(TAG, "state.json unreadable, starting fresh", e)
            newState()
        }
    }

    @Synchronized
    fun writeState(state: JSONObject) {
        root.mkdirs()
        val tmp = File(root, "state.json.tmp")
        tmp.writeText(state.toString())
        if (!tmp.renameTo(stateFile)) {
            // rename over an existing file is atomic on Linux; a failure here is a real problem.
            Log.e(TAG, "could not replace state.json")
            tmp.delete()
        }
    }

    private fun newState(): JSONObject = JSONObject().apply {
        put("version", STATE_VERSION)
        put("install_id", UUID.randomUUID().toString())
        put("active", JSONObject.NULL)
        put("staged", JSONObject.NULL)
        put("booting", JSONObject.NULL)
        put("boot_attempts", 0)
        put("boot_failures", 0)
        put("bad_patches", JSONArray())
        put("events", JSONArray())
        put("event_seq", 0)
        put("reported_seq", 0)
    }

    /**
     * Patches that were dropped (crashed on boot, revoked, rolled back) for a
     * release. They are never staged again, otherwise the next check would
     * download the same broken patch and the app would crash-loop.
     */
    private fun badPatches(state: JSONObject): JSONArray =
        state.optJSONArray("bad_patches") ?: JSONArray().also { state.put("bad_patches", it) }

    private fun isBad(state: JSONObject, patchNumber: Int, releaseId: String): Boolean {
        val bad = badPatches(state)
        return (0 until bad.length()).any {
            val e = bad.getJSONObject(it)
            e.optInt("patch_number") == patchNumber && e.optString("release_id") == releaseId
        }
    }

    private fun JSONObject.entry(key: String): JSONObject? = if (isNull(key)) null else optJSONObject(key)

    private fun event(state: JSONObject, type: String, patchNumber: Int, detail: String) {
        val events = state.optJSONArray("events") ?: JSONArray().also { state.put("events", it) }
        val seq = state.optInt("event_seq", 0) + 1
        state.put("event_seq", seq)
        events.put(JSONObject().apply {
            put("seq", seq); put("type", type); put("patch_number", patchNumber); put("detail", detail)
            put("release_id", releaseId)
            put("at", System.currentTimeMillis())
        })
        // Keep the file small. Dart reports events with seq > reported_seq and acks them.
        while (events.length() > 50) events.remove(0)
    }

    // ------------------------------------------------------------------ boot

    /**
     * Called by the loader once per process, before the engine starts.
     * Returns the absolute path of the library to boot, or null to boot the
     * library bundled in the APK.
     */
    @Synchronized
    fun libraryToBoot(): String? {
        val state = readState()
        val currentRelease = releaseId

        // A previous boot of a patch never reported healthy: count it.
        if (state.optInt("boot_attempts", 0) > 0) {
            val failures = state.optInt("boot_failures", 0) + 1
            state.put("boot_failures", failures)
            state.put("boot_attempts", 0)
            val booting = state.entry("booting")
            Log.w(TAG, "previous boot of patch ${booting?.optInt("patch_number")} did not confirm health ($failures/$MAX_BOOT_FAILURES)")
            if (failures >= MAX_BOOT_FAILURES && booting != null) {
                drop(state, booting.optInt("patch_number"), "crashed $failures times during boot")
                state.put("boot_failures", 0)
            }
        }

        var candidate = state.entry("staged") ?: state.entry("active")
        if (candidate != null) {
            val number = candidate.optInt("patch_number")
            val lib = patchLibrary(number)
            when {
                candidate.optString("release_id") != currentRelease -> {
                    drop(state, number, "built for release ${candidate.optString("release_id")}, app is $currentRelease")
                    candidate = null
                }
                !lib.isFile -> {
                    drop(state, number, "library file missing")
                    candidate = null
                }
            }
        }

        if (candidate == null) {
            state.put("booting", JSONObject.NULL)
            writeState(state)
            return null
        }

        state.put("booting", JSONObject(candidate.toString()))
        state.put("boot_attempts", state.optInt("boot_attempts", 0) + 1)
        writeState(state)
        val path = patchLibrary(candidate.optInt("patch_number")).absolutePath
        Log.i(TAG, "booting patch ${candidate.optInt("patch_number")} from $path")
        return path
    }

    /** Dart (or the app) reports that the booted patch is healthy. */
    @Synchronized
    fun markBootSuccessful(): JSONObject {
        val state = readState()
        val booting = state.entry("booting")
        state.put("boot_attempts", 0)
        state.put("boot_failures", 0)
        if (booting != null) {
            val staged = state.entry("staged")
            if (staged != null && staged.optInt("patch_number") == booting.optInt("patch_number")) {
                val previous = state.entry("active")
                state.put("active", staged)
                state.put("staged", JSONObject.NULL)
                event(state, "activated", staged.optInt("patch_number"), "")
                if (previous != null) deleteFiles(previous.optInt("patch_number"))
            }
        }
        writeState(state)
        return state
    }

    // ------------------------------------------------------------------ staging

    /**
     * Moves a verified library into place and marks it as the next patch to boot.
     * [source] must be a file Dart wrote under [tmpDir].
     */
    @Synchronized
    fun stage(patchNumber: Int, releaseId: String, source: File): JSONObject {
        require(source.isFile) { "patch source does not exist: $source" }
        val current = readState()
        if (isBad(current, patchNumber, releaseId)) {
            source.delete()
            throw IllegalStateException("patch $patchNumber was dropped before on this device and will not be staged again")
        }
        val target = patchLibrary(patchNumber)
        target.parentFile!!.mkdirs()
        target.delete()
        if (!source.renameTo(target)) {
            source.copyTo(target, overwrite = true)
            source.delete()
        }
        val state = readState()
        val previousStaged = state.entry("staged")
        if (previousStaged != null && previousStaged.optInt("patch_number") != patchNumber) {
            deleteFiles(previousStaged.optInt("patch_number"))
        }
        state.put("staged", JSONObject().apply {
            put("patch_number", patchNumber)
            put("release_id", releaseId)
            put("staged_at", System.currentTimeMillis())
        })
        event(state, "staged", patchNumber, "")
        writeState(state)
        return state
    }

    /** Removes a patch everywhere (staged or active) so the next boot uses the bundled library. */
    @Synchronized
    fun rollback(patchNumber: Int?, reason: String): JSONObject {
        val state = readState()
        val numbers = listOfNotNull(state.entry("staged"), state.entry("active"))
            .map { it.optInt("patch_number") }
            .filter { patchNumber == null || it == patchNumber }
        numbers.forEach { drop(state, it, reason) }
        writeState(state)
        return state
    }

    private fun drop(state: JSONObject, patchNumber: Int, reason: String) {
        Log.w(TAG, "dropping patch $patchNumber: $reason")
        val entry = listOf("staged", "active", "booting").firstNotNullOfOrNull { key ->
            state.entry(key)?.takeIf { it.optInt("patch_number") == patchNumber }
        }
        val releaseId = entry?.optString("release_id")
        // A patch built for another release is irrelevant, not bad.
        if (releaseId != null && releaseId == this.releaseId && !isBad(state, patchNumber, releaseId)) {
            badPatches(state).put(JSONObject().apply {
                put("patch_number", patchNumber); put("release_id", releaseId); put("reason", reason)
            })
        }
        listOf("staged", "active", "booting").forEach { key ->
            if (state.entry(key)?.optInt("patch_number") == patchNumber) state.put(key, JSONObject.NULL)
        }
        event(state, "dropped", patchNumber, reason)
        deleteFiles(patchNumber)
    }

    private fun deleteFiles(patchNumber: Int) {
        File(patchesDir, patchNumber.toString()).deleteRecursively()
    }

    /** Dart delivered every event up to [seq] to the app's onEvent handler. */
    @Synchronized
    fun ackEvents(seq: Int): JSONObject {
        val state = readState()
        if (seq > state.optInt("reported_seq", 0)) state.put("reported_seq", seq)
        writeState(state)
        return state
    }

    /** Everything Dart needs to talk to the server and to write downloads. */
    fun info(): Map<String, Any?> = mapOf(
        "application_id" to context.packageName,
        "release_id" to releaseId,
        "abi" to abi,
        "root" to root.absolutePath,
        "tmp_dir" to tmpDir.also { it.mkdirs() }.absolutePath,
        "state" to readState().toString(),
    )
}
