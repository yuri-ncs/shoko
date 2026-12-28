package app.shoko.shoko

import android.content.ComponentName
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.os.Build
import android.provider.MediaStore
import android.content.pm.PackageManager
import android.view.KeyEvent
import android.webkit.CookieManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity: required by the biometrics plugin (local_auth).
class MainActivity : FlutterFragmentActivity() {
    private var backups: BackupFiles? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == Intent.ACTION_VIEW) backups?.notifyOpen()
    }

    private var updates: AppUpdates? = null
    private var channel: MethodChannel? = null
    private var readerAudio: ReaderAudioBridge? = null

    // The reader in Pages mode asks for the volume buttons: they turn the page.
    private var volumeTurnsPages = false

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val code = event.keyCode
        if (volumeTurnsPages &&
            (code == KeyEvent.KEYCODE_VOLUME_DOWN || code == KeyEvent.KEYCODE_VOLUME_UP)
        ) {
            if (event.action == KeyEvent.ACTION_DOWN) {
                channel?.invokeMethod("volume", code == KeyEvent.KEYCODE_VOLUME_DOWN)
            }
            return true // also swallows the release, so the volume panel stays away
        }
        return super.dispatchKeyEvent(event)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        backups = BackupFiles(this, flutterEngine.dartExecutor.binaryMessenger)
        updates = AppUpdates(this, flutterEngine.dartExecutor.binaryMessenger)
        readerAudio = ReaderAudioBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "shoko/window")
        // "Esconder na troca de apps": FLAG_SECURE keeps the content out of the app switcher and screenshots.
        channel!!
            .setMethodCallHandler { call, result ->
                if (call.method == "cookies") {
                    // The WebView's cookies for an address, as a Cookie header: the
                    // app's direct requests share the jar with the internal browser.
                    result.success(CookieManager.getInstance().getCookie(call.arguments as String) ?: "")
                } else if (call.method == "setCookies") {
                    val manager = CookieManager.getInstance()
                    val url = call.argument<String>("url")!!
                    for (cookie in call.argument<List<String>>("cookies").orEmpty()) {
                        manager.setCookie(url, cookie)
                    }
                    manager.flush()
                    result.success(null)
                } else if (call.method == "volumeKeys") {
                    volumeTurnsPages = call.arguments == true
                    result.success(null)
                } else if (call.method == "brightness") {
                    // The reader's brightness, 0 to 1, for this window only; -1 gives it
                    // back to the system (BRIGHTNESS_OVERRIDE_NONE).
                    val value = (call.arguments as? Double)?.toFloat() ?: -1f
                    window.attributes = window.attributes.apply { screenBrightness = value }
                    result.success(null)
                } else if (call.method == "secure") {
                    if (call.arguments == true) {
                        window.setFlags(
                            WindowManager.LayoutParams.FLAG_SECURE,
                            WindowManager.LayoutParams.FLAG_SECURE
                        )
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                } else if (call.method == "saveDownload") {
                    // Writes to Downloads/Shoko without asking for permission (MediaStore);
                    // "keep" keeps only the N newest with the prefix; "share"
                    // opens the system share sheet with the file.
                    try {
                        if (Build.VERSION.SDK_INT < 29) {
                            result.error("save", "needs Android 10 or newer", null)
                            return@setMethodCallHandler
                        }
                        val name = call.argument<String>("name")!!
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        val values = ContentValues().apply {
                            put(MediaStore.Downloads.DISPLAY_NAME, name)
                            put(MediaStore.Downloads.MIME_TYPE, mime)
                            put(MediaStore.Downloads.RELATIVE_PATH, "Download/Shoko")
                        }
                        val uri = contentResolver.insert(
                            MediaStore.Downloads.EXTERNAL_CONTENT_URI, values
                        )!!
                        contentResolver.openOutputStream(uri)!!.use {
                            it.write(call.argument<ByteArray>("bytes")!!)
                        }
                        val keep = call.argument<Int>("keep") ?: 0
                        val prefix = call.argument<String>("prefix") ?: ""
                        if (keep > 0 && prefix.isNotEmpty()) {
                            contentResolver.query(
                                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                                arrayOf(MediaStore.Downloads._ID),
                                "${MediaStore.Downloads.DISPLAY_NAME} LIKE ? AND " +
                                    "${MediaStore.Downloads.RELATIVE_PATH} LIKE ?",
                                arrayOf("$prefix%", "Download/Shoko%"),
                                "${MediaStore.Downloads.DATE_ADDED} DESC, ${MediaStore.Downloads._ID} DESC"
                            )?.use { c ->
                                var i = 0
                                while (c.moveToNext()) {
                                    if (i++ >= keep) {
                                        contentResolver.delete(
                                            ContentUris.withAppendedId(
                                                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                                                c.getLong(0)
                                            ), null, null
                                        )
                                    }
                                }
                            }
                        }
                        if (call.argument<Boolean>("share") == true) {
                            startActivity(
                                Intent.createChooser(
                                    Intent(Intent.ACTION_SEND).setType(mime)
                                        .putExtra(Intent.EXTRA_STREAM, uri)
                                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
                                    null
                                )
                            )
                        }
                        result.success(uri.toString())
                    } catch (e: Exception) {
                        result.error("save", e.message, null)
                    }
                } else if (call.method == "tour") {
                    // Tour of the screens, requested by whoever launched the app (adb), only once.
                    val asked = intent?.getBooleanExtra("tour", false) == true
                    intent?.removeExtra("tour")
                    result.success(asked)
                } else if (call.method == "share") {
                    // System share sheet with a piece of text (the novel's link).
                    startActivity(
                        Intent.createChooser(
                            Intent(Intent.ACTION_SEND).setType("text/plain")
                                .putExtra(Intent.EXTRA_TEXT, call.arguments as String),
                            null
                        )
                    )
                    result.success(null)
                } else if (call.method == "total") {
                    result.success(filesDir.totalSpace)
                } else if (call.method == "free") {
                    result.success(filesDir.usableSpace) // free space on the device
                } else if (call.method == "icon") {
                    // Icon switch: enables the chosen alias before disabling the others.
                    val names = listOf("Editorial", "Coral", "Bookmark", "Kanji")
                    val chosen = call.arguments as? String
                    if (chosen !in names) {
                        result.error("icon", "unknown icon", null)
                    } else {
                        for (n in names.sortedByDescending { it == chosen }) {
                            packageManager.setComponentEnabledSetting(
                                ComponentName(this, "app.shoko.shoko.Icon$n"),
                                if (n == chosen) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                                else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                                PackageManager.DONT_KILL_APP
                            )
                        }
                        result.success(null)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        backups?.close()
        backups = null
        updates?.close()
        updates = null
        readerAudio?.close()
        readerAudio = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
