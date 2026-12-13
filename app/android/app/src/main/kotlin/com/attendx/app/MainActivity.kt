package com.attendx.app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException

class MainActivity : FlutterActivity() {
    private var detachUpdater: (() -> Unit)? = null
    private var pickerResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        detachUpdater = attachAttendXUpdater(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.attendx.app/files")
            .setMethodCallHandler { call, result ->
                if (call.method == "chooseBackup") chooseBackup(result) else result.notImplemented()
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        detachUpdater?.invoke()
        detachUpdater = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun chooseBackup(result: MethodChannel.Result) {
        if (pickerResult != null) {
            result.error("busy", "A file picker is already open.", null)
            return
        }
        val picker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
        }
        pickerResult = result
        try {
            startActivityForResult(picker, BACKUP_REQUEST)
        } catch (_: ActivityNotFoundException) {
            pickerResult = null
            result.error("no_picker", "This device does not have a file picker.", null)
        }
    }

    @Deprecated("The FlutterActivity embedding exposes the activity result callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != BACKUP_REQUEST) return
        val result = pickerResult ?: return
        pickerResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        Thread {
            try {
                val bytes = contentResolver.openInputStream(uri)?.use { input ->
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    var count = input.read(buffer)
                    while (count >= 0) {
                        if (output.size() + count > MAX_BACKUP_BYTES) {
                            throw IllegalArgumentException("Backup exceeds the size limit")
                        }
                        output.write(buffer, 0, count)
                        count = input.read(buffer)
                    }
                    output.toByteArray()
                } ?: throw IOException("Unable to open the file")
                runOnUiThread { result.success(bytes) }
            } catch (_: IllegalArgumentException) {
                runOnUiThread { result.error("size", "Choose a backup smaller than 8 MB.", null) }
            } catch (_: IOException) {
                runOnUiThread { result.error("read", "The backup file could not be opened.", null) }
            } catch (_: SecurityException) {
                runOnUiThread { result.error("read", "Android could not open the selected file.", null) }
            }
        }.start()
    }

    private companion object {
        const val BACKUP_REQUEST = 2041
        const val MAX_BACKUP_BYTES = 8_000_000
    }
}
