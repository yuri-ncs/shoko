package app.shoko.shoko

import android.content.ComponentName
import android.content.pm.PackageManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity: exigido pelo plugin de biometria (local_auth).
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // "Esconder na troca de apps": FLAG_SECURE tira o conteúdo do multitarefa e das capturas.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "shoko/window")
            .setMethodCallHandler { call, result ->
                if (call.method == "secure") {
                    if (call.arguments == true) {
                        window.setFlags(
                            WindowManager.LayoutParams.FLAG_SECURE,
                            WindowManager.LayoutParams.FLAG_SECURE
                        )
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                } else if (call.method == "total") {
                    result.success(filesDir.totalSpace)
                } else if (call.method == "free") {
                    result.success(filesDir.usableSpace) // espaço livre do aparelho
                } else if (call.method == "icon") {
                    // Troca de ícone: liga o alias escolhido antes de desligar os outros.
                    val names = listOf("Editorial", "Coral", "Marcador", "Kanji")
                    val chosen = call.arguments as? String
                    if (chosen !in names) {
                        result.error("icon", "ícone desconhecido", null)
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
}
