package app.shoko.shoko

import android.app.Activity
import android.content.Intent
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** A document provider may hide the file name behind a numeric content URI. */
class BackupFiles(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "shoko/backup")
    private val worker = Executors.newSingleThreadExecutor()

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "take") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val intent = activity.intent
            val uri = intent?.data
            if (intent?.action != Intent.ACTION_VIEW || uri?.scheme != "content") {
                result.success(null)
                return@setMethodCallHandler
            }
            // Consume once, including when Android recreates the activity.
            intent.data = null
            val resolver = activity.contentResolver
            worker.execute {
                var temp: File? = null
                try {
                    val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME),
                        null, null, null)?.use {
                        if (it.moveToFirst()) it.getString(0) else null
                    } ?: uri.lastPathSegment.orEmpty().substringAfterLast('/')
                    if (!name.endsWith(".shoko", ignoreCase = true)) {
                        activity.runOnUiThread { result.error("format", null, null) }
                        return@execute
                    }
                    val file = File.createTempFile("restore-", ".shoko", activity.cacheDir)
                    temp = file
                    requireNotNull(resolver.openInputStream(uri)).use { input ->
                        file.outputStream().use { output ->
                            val buffer = ByteArray(65536)
                            var total = 0L
                            while (true) {
                                val count = input.read(buffer)
                                if (count == -1) break
                                total += count
                                require(total <= 512L * 1024 * 1024)
                                output.write(buffer, 0, count)
                            }
                        }
                    }
                    activity.runOnUiThread {
                        result.success(mapOf("name" to name, "path" to file.absolutePath))
                    }
                } catch (_: Exception) {
                    temp?.delete()
                    activity.runOnUiThread { result.error("read", null, null) }
                }
            }
        }
    }

    fun notifyOpen() = channel.invokeMethod("open", null)

    fun close() {
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }
}
