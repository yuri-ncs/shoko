package app.shoko.shoko

import android.content.ComponentName
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.os.Build
import android.provider.MediaStore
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
                } else if (call.method == "saveDownload") {
                    // Grava em Downloads/Shoko sem pedir permissão (MediaStore);
                    // "keep" guarda só os N mais novos com o prefixo; "share"
                    // abre a folha de compartilhar do sistema com o arquivo.
                    try {
                        if (Build.VERSION.SDK_INT < 29) {
                            result.error("save", "precisa do Android 10 ou mais novo", null)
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
                    // Passeio pelas telas, pedido por quem abriu o app (adb), uma vez só.
                    val asked = intent?.getBooleanExtra("tour", false) == true
                    intent?.removeExtra("tour")
                    result.success(asked)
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
