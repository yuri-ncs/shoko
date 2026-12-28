package app.shoko.shoko

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

class UpdateFileProvider : FileProvider()

/** Only open the verified Shoko APK from the private update directory. */
class AppUpdates(private val activity: Activity, messenger: BinaryMessenger) {
    private val apk = File(activity.cacheDir, "shoko-updates/update.apk")
    private val channel = MethodChannel(messenger, "shoko/update")

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "install" -> install(call.arguments as? String, result)
                else -> result.notImplemented()
            }
        }
    }

    fun close() = channel.setMethodCallHandler(null)

    private fun requestPermission(host: Activity): Boolean {
        if (Build.VERSION.SDK_INT < 26 || activity.packageManager.canRequestPackageInstalls()) return true
        host.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:${activity.packageName}")))
        return false
    }

    @Suppress("DEPRECATION")
    private fun PackageInfo.signers() =
        if (Build.VERSION.SDK_INT >= 28) signingInfo?.apkContentsSigners?.toSet()
        else signatures?.toSet()

    @Suppress("DEPRECATION")
    private fun PackageInfo.buildNumber() =
        if (Build.VERSION.SDK_INT >= 28) longVersionCode else versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun compatible(version: String?): Boolean {
        val pm = activity.packageManager
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
                    else PackageManager.GET_SIGNATURES
        val candidate = pm.getPackageArchiveInfo(apk.absolutePath, flags) ?: return false
        val installed = pm.getPackageInfo(activity.packageName, flags)
        val current = installed.signers()
        return version != null && candidate.packageName == activity.packageName &&
            candidate.versionName == version && candidate.buildNumber() > installed.buildNumber() &&
            !current.isNullOrEmpty() && candidate.signers() == current
    }

    private fun install(version: String?, result: MethodChannel.Result) {
        Thread {
            try {
                if (!compatible(version)) {
                    result.error("incompatible", "APK does not match this installation", null)
                } else {
                    Handler(Looper.getMainLooper()).post { openInstaller(result) }
                }
            } catch (e: Exception) {
                result.error("installer", e.message, null)
            }
        }.start()
    }

    private fun openInstaller(result: MethodChannel.Result) {
        try {
            val host = activity
            if (host.isFinishing || host.isDestroyed || !host.hasWindowFocus()) {
                result.error("inactive", "Activity is not in the foreground", null)
            } else if (!requestPermission(host)) {
                result.success(false)
            } else {
                val uri = FileProvider.getUriForFile(host, "${host.packageName}.updates", apk)
                host.startActivity(Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                })
                result.success(true)
            }
        } catch (e: Exception) {
            result.error("installer", e.message, null)
        }
    }
}
