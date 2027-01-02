package dev.paperdesk.paperdesk

import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private var source: File? = null
    private var reply: MethodChannel.Result? = null
    private var voice: Voice? = null

    /// Other apps can start this one with options of their choice, such as another server to sync with.
    /// Only a test build listens to them.
    override fun getDartEntrypointArgs(): List<String>? =
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) super.getDartEntrypointArgs() else null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        voice = Voice(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paperdesk/files").setMethodCallHandler { call, result ->
            if (call.method != "save") return@setMethodCallHandler result.notImplemented()
            if (reply != null) return@setMethodCallHandler result.error("busy", "Another file is being saved", null)
            source = File(call.argument<String>("path")!!)
            reply = result
            val ask = Intent(Intent.ACTION_CREATE_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("application/pdf")
                .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
            try {
                @Suppress("DEPRECATION")
                startActivityForResult(ask, SAVE)
            } catch (e: Exception) {
                done { it.error("save", e.message, null) }
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        voice?.answered(requestCode, grantResults)
    }

    override fun onDestroy() {
        voice?.close()
        super.onDestroy()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != SAVE) {
            @Suppress("DEPRECATION")
            return super.onActivityResult(requestCode, resultCode, data)
        }
        val to = data?.data
        val from = source
        if (resultCode != Activity.RESULT_OK || to == null || from == null) return done { it.success(null) }
        thread {
            try {
                contentResolver.openOutputStream(to, "wt")!!.use { out -> from.inputStream().use { it.copyTo(out) } }
                val name = nameOf(to)
                runOnUiThread { done { it.success(name) } }
            } catch (e: Exception) {
                runOnUiThread { done { it.error("save", e.message, null) } }
            }
        }
    }

    private fun nameOf(uri: Uri): String =
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        } ?: "the chosen file"

    private fun done(tell: (MethodChannel.Result) -> Unit) {
        val r = reply
        reply = null
        source = null
        r?.let(tell)
    }

    private companion object {
        const val SAVE = 4711
    }
}
