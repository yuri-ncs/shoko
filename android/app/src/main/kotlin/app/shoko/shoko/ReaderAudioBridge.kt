package app.shoko.shoko

import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal data class ReaderAudioLabels(
    val title: String,
    val play: String,
    val pause: String,
    val stop: String,
)

internal class ReaderAudioBridge(private val context: Context, messenger: BinaryMessenger) {
    companion object {
        var current: ReaderAudioBridge? = null
            private set
    }

    private val channel = MethodChannel(messenger, "shoko/reader_audio")
    private var service: ReaderAudioService? = null
    private var labels: ReaderAudioLabels? = null
    private val pending = mutableListOf<MethodChannel.Result>()
    private var starting = false

    init {
        current?.close()
        current = this
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "play" -> play(
                    ReaderAudioLabels(
                        call.argument<String>("label") ?: "Read aloud",
                        call.argument<String>("play") ?: "Play",
                        call.argument<String>("pause") ?: "Pause",
                        call.argument<String>("stop") ?: "Stop",
                    ),
                    result,
                )
                "pause" -> {
                    completePending(false)
                    service?.pause()
                    result.success(null)
                }
                "stop" -> {
                    stop()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun play(labels: ReaderAudioLabels, result: MethodChannel.Result) {
        val running = service
        if (running != null) {
            result.success(running.play(labels))
            return
        }
        this.labels = labels
        pending.add(result)
        if (starting) return
        starting = true
        val intent = Intent(context, ReaderAudioService::class.java)
        try {
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
            else context.startService(intent)
        } catch (e: RuntimeException) {
            Log.w("ShokoReaderAudio", "Could not start the playback service", e)
            starting = false
            completePending(false)
        }
    }

    fun started(running: ReaderAudioService) {
        starting = false
        val initialLabels = labels
        if (pending.isEmpty() || initialLabels == null) {
            running.finish()
            return
        }
        service = running
        val success = running.play(initialLabels)
        completePending(success)
        if (!success) running.finish()
    }

    fun command(running: ReaderAudioService, command: String) {
        if (service === running) channel.invokeMethod(command, null)
    }

    fun ended(running: ReaderAudioService) {
        if (service !== running) return
        service = null
        channel.invokeMethod("stop", null)
    }

    private fun completePending(success: Boolean) {
        pending.forEach { it.success(success) }
        pending.clear()
        labels = null
    }

    private fun stop() {
        completePending(false)
        val running = service
        service = null
        running?.finish()
    }

    fun close() {
        if (current !== this) return
        current = null
        stop()
        channel.setMethodCallHandler(null)
    }
}
