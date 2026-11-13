package dev.openpush.openpush

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.util.Log
import io.flutter.FlutterInjector

/**
 * Installs [PatchedFlutterLoader] into the [FlutterInjector].
 *
 * Android creates content providers before `Application.onCreate()`, so this
 * runs before any `FlutterEngine` can exist and the app needs no changes to
 * its `Application` or `MainActivity`. The provider has no data; it exists
 * only for its `onCreate`.
 */
class OpenpushInitProvider : ContentProvider() {

    override fun onCreate(): Boolean {
        val context = context ?: return false
        try {
            val store = PatchStore(context.applicationContext)
            FlutterInjector.setInstance(
                FlutterInjector.Builder().setFlutterLoader(PatchedFlutterLoader(store)).build()
            )
            Log.i(PatchStore.TAG, "patched FlutterLoader installed")
        } catch (e: IllegalStateException) {
            // Something read FlutterInjector before us. Patches will not boot in this process.
            Log.e(PatchStore.TAG, "FlutterInjector was already read; openpush cannot install its loader", e)
        }
        return true
    }

    override fun query(uri: Uri, projection: Array<String>?, selection: String?, selectionArgs: Array<String>?, sortOrder: String?): Cursor? = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<String>?): Int = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<String>?): Int = 0
}
