package app.shoko.shoko

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log

/** Keeps the reader's Flutter TTS session available while the activity is hidden. */
class ReaderAudioService : Service() {
    private companion object {
        const val CHANNEL = "reader_audio"
        const val NOTIFICATION = 94313
        const val PLAY = "app.shoko.shoko.reader.PLAY"
        const val PAUSE = "app.shoko.shoko.reader.PAUSE"
        const val STOP = "app.shoko.shoko.reader.STOP"
        const val PAUSED_FOREGROUND_MS = 10 * 60 * 1000L
    }

    private val handler = Handler(Looper.getMainLooper())
    private val audio by lazy { getSystemService(AudioManager::class.java) }
    private val notifications by lazy { getSystemService(NotificationManager::class.java) }
    private val wakeLock by lazy {
        getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$packageName:ReaderAudio")
            .apply { setReferenceCounted(false) }
    }
    private lateinit var session: MediaSession
    private lateinit var labels: ReaderAudioLabels
    private var bridge: ReaderAudioBridge? = null
    private var playing = false
    private var foreground = false
    private var finished = false
    private var focusRequest: AudioFocusRequest? = null
    private var hasFocus = false
    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        if (!playing) return@OnAudioFocusChangeListener
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS -> finish()
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> pauseFromSystem()
        }
    }
    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) pauseFromSystem()
        }
    }
    private val demote = Runnable {
        if (foreground && !playing) {
            stopForeground(STOP_FOREGROUND_DETACH)
            foreground = false
        }
    }

    override fun onCreate() {
        super.onCreate()
        session = MediaSession(this, "Shoko reader").apply {
            setSessionActivity(openReader())
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() = requestPlay()
                override fun onPause() = pauseFromSystem()
                override fun onStop() = finish()

                override fun onCustomAction(action: String, extras: android.os.Bundle?) {
                    if (action == STOP) finish()
                }
            }, handler)
        }
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(noisy, filter, RECEIVER_NOT_EXPORTED)
        else registerReceiver(noisy, filter)
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            PLAY -> requestPlay()
            PAUSE -> pauseFromSystem()
            STOP -> finish()
            else -> {
                bridge = ReaderAudioBridge.current
                bridge?.started(this) ?: finish()
            }
        }
        if (!session.isActive) finish()
        return START_NOT_STICKY
    }

    @SuppressLint("WakelockTimeout")
    internal fun play(newLabels: ReaderAudioLabels): Boolean {
        if (finished) return false
        if (playing && newLabels == labels) return true
        labels = newLabels
        session.setMetadata(MediaMetadata.Builder().putString(MediaMetadata.METADATA_KEY_TITLE, labels.title).build())
        if (Build.VERSION.SDK_INT >= 26) {
            notifications.createNotificationChannel(
                NotificationChannel(CHANNEL, labels.title, NotificationManager.IMPORTANCE_LOW),
            )
        }
        if (!foreground) {
            // Android 15 requires foreground status before background playback can request focus.
            try {
                if (Build.VERSION.SDK_INT >= 29) {
                    startForeground(NOTIFICATION, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
                } else {
                    startForeground(NOTIFICATION, notification())
                }
                foreground = true
            } catch (e: RuntimeException) {
                Log.w("ShokoReaderAudio", "Could not enter foreground playback", e)
                return false
            }
        }
        if (!hasFocus && !requestFocus()) {
            handler.postDelayed(demote, PAUSED_FOREGROUND_MS)
            return false
        }
        handler.removeCallbacks(demote)
        playing = true
        wakeLock.acquire()
        session.isActive = true
        publishState()
        return true
    }

    internal fun pause() {
        if (!playing || finished) return
        playing = false
        releasePlaybackResources()
        publishState()
        // Leave a short window for headset or lock-screen resume while the reader is hidden.
        handler.postDelayed(demote, PAUSED_FOREGROUND_MS)
    }

    private fun pauseFromSystem() {
        if (!playing || finished) return
        pause()
        bridge?.command(this, "pause")
    }

    private fun requestPlay() {
        if (!playing && !finished && session.isActive) bridge?.command(this, "play")
    }

    internal fun finish() {
        if (finished) return
        finished = true
        bridge?.ended(this)
        stopSelf()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        finish()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        handler.removeCallbacks(demote)
        unregisterReceiver(noisy)
        releasePlaybackResources()
        session.release()
        if (foreground) stopForeground(STOP_FOREGROUND_REMOVE)
        notifications.cancel(NOTIFICATION)
        bridge?.ended(this)
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    private fun requestFocus(): Boolean {
        val result = if (Build.VERSION.SDK_INT >= 26) {
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                .setWillPauseWhenDucked(true)
                .setOnAudioFocusChangeListener(focusListener, handler)
                .build()
            audio.requestAudioFocus(request).also {
                if (it == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) focusRequest = request
            }
        } else {
            audio.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN)
        }
        hasFocus = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        return hasFocus
    }

    @Suppress("DEPRECATION")
    private fun releasePlaybackResources() {
        if (wakeLock.isHeld) wakeLock.release()
        if (!hasFocus) return
        hasFocus = false
        if (Build.VERSION.SDK_INT >= 26) {
            focusRequest?.let { audio.abandonAudioFocusRequest(it) }
            focusRequest = null
        } else {
            audio.abandonAudioFocus(focusListener)
        }
    }

    private fun publishState() {
        val status = if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                    PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_STOP)
                .setState(status, PlaybackState.PLAYBACK_POSITION_UNKNOWN, if (playing) 1f else 0f)
                .addCustomAction(STOP, labels.stop, android.R.drawable.ic_menu_close_clear_cancel)
                .build(),
        )
        notifications.notify(NOTIFICATION, notification())
    }

    @Suppress("DEPRECATION")
    private fun notification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL)
        else Notification.Builder(this)
        return builder
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle(labels.title)
            .setContentIntent(openReader())
            .setDeleteIntent(actionIntent(STOP))
            .setOnlyAlertOnce(true)
            .setOngoing(playing)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(
                if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                if (playing) labels.pause else labels.play,
                actionIntent(if (playing) PAUSE else PLAY),
            )
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, labels.stop, actionIntent(STOP))
            .setStyle(Notification.MediaStyle().setMediaSession(session.sessionToken).setShowActionsInCompactView(0, 1))
            .build()
    }

    private fun openReader(): PendingIntent = PendingIntent.getActivity(
        this, 0, Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE,
    )

    private fun actionIntent(action: String): PendingIntent = PendingIntent.getService(
        this, 0, Intent(this, ReaderAudioService::class.java).setAction(action),
        PendingIntent.FLAG_IMMUTABLE,
    )
}
