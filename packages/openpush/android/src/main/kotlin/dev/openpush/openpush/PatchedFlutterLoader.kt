package dev.openpush.openpush

import android.content.Context
import android.util.Log
import io.flutter.embedding.engine.FlutterJNI
import io.flutter.embedding.engine.loader.FlutterLoader
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * A [FlutterLoader] that adds `--aot-shared-library-name=<patch>` to the
 * engine arguments when [PatchStore.libraryToBoot] says there is a patch to
 * boot.
 *
 * `FlutterLoader` validates the path (it must live inside `filesDir` and end
 * in `.so`), places it before the bundled `libapp.so`, and the engine uses the
 * first library it can load. If the patch cannot be loaded, the bundled
 * library is used; nothing else in the app changes.
 *
 * The constructor deliberately avoids `FlutterLoader()` and
 * `FlutterLoader(FlutterJNI)`: both read `FlutterInjector.instance()`, which
 * would freeze the injector before [OpenpushInitProvider] replaces it.
 */
internal class PatchedFlutterLoader(
    private val store: PatchStore,
    executor: ExecutorService = Executors.newCachedThreadPool { r ->
        Thread(r, "openpush-flutter-loader").apply { isDaemon = true }
    },
) : FlutterLoader(FlutterJNI(), executor) {

    /**
     * Decided once per process. `ensureInitializationCompleteAsync` delegates to
     * `ensureInitializationComplete`, and the engine may call either more than
     * once; the boot-attempt counter in the store must only move once.
     */
    private val bootPath: String? by lazy {
        try {
            store.libraryToBoot()
        } catch (e: Exception) {
            Log.e(PatchStore.TAG, "could not decide which library to boot; using bundled", e)
            null
        }
    }

    override fun ensureInitializationComplete(applicationContext: Context, args: Array<String>?) {
        super.ensureInitializationComplete(applicationContext, withPatch(args))
    }

    private fun withPatch(args: Array<String>?): Array<String>? {
        val existing = args ?: emptyArray()
        if (existing.any { it.startsWith(ARG) }) {
            Log.w(PatchStore.TAG, "app already passes $ARG; openpush will not override it")
            return existing
        }
        val path = bootPath ?: return args
        return existing + "$ARG$path"
    }

    private companion object {
        const val ARG = "--aot-shared-library-name="
    }
}
