# Sonda de aparelho

Roda o script de `tool/fontes-exemplo/` de verdade num telefone, sem tocar na
tela nem nos dados do Shoko instalado: é um app à parte
(`app.shoko.shoko.probe`) que busca, lê, baixa e checa em segundo plano uma
obra pelo script e escreve o resultado no logcat.

```sh
python3 - <<'PY'   # embute o script atual
import hashlib
js = open('tool/fontes-exemplo/freewebnovel.js').read()
open('tool/sonda/script.g.dart', 'w').write(
    "const exampleScript = r'''" + js + "''';\n"
    "const exampleSha = '" + hashlib.sha256(js.encode()).hexdigest() + "';\n")
PY
flutter build apk --debug -t tool/sonda/main.dart --android-project-arg probe=1
(cd android && ./gradlew --stop)
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell am start -n app.shoko.shoko.probe/app.shoko.shoko.MainActivity
adb logcat -s flutter | grep SONDA      # até aparecer "SONDA FIM"
adb uninstall app.shoko.shoko.probe
```
