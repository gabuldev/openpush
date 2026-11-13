package dev.openpush.openpush

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Method channel between the Dart API and [PatchStore]. Dart does the
 * networking, signature checks and hashing; this side only moves verified
 * files and keeps the boot state.
 */
class OpenpushPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private lateinit var channel: MethodChannel
    private lateinit var store: PatchStore

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        store = PatchStore(binding.applicationContext)
        channel = MethodChannel(binding.binaryMessenger, "dev.openpush/openpush")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "getInfo" -> result.success(store.info())
                "getState" -> result.success(store.readState().toString())
                "markBootSuccessful" -> result.success(store.markBootSuccessful().toString())
                "stagePatch" -> {
                    val number = call.argument<Int>("patch_number")!!
                    val releaseId = call.argument<String>("release_id")!!
                    val path = call.argument<String>("path")!!
                    result.success(store.stage(number, releaseId, File(path)).toString())
                }
                "ackEvents" -> result.success(store.ackEvents(call.argument<Int>("seq")!!).toString())
                "rollback" -> {
                    val number = call.argument<Int>("patch_number")
                    val reason = call.argument<String>("reason") ?: "requested"
                    result.success(store.rollback(number, reason).toString())
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("openpush", e.message, e.toString())
        }
    }
}
