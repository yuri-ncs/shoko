# Device probe

Runs the script from `tool/sources-example/` for real on a phone, without
touching the screen or the installed Shoko's data: it is a separate app
(`app.shoko.shoko.probe`) that searches, reads, downloads and
background-checks a novel through the script and writes the result to logcat.

```sh
python3 - <<'PY'   # embeds the current script
import hashlib
js = open('tool/sources-example/freewebnovel.js').read()
open('tool/probe/script.g.dart', 'w').write(
    "const exampleScript = r'''" + js + "''';\n"
    "const exampleSha = '" + hashlib.sha256(js.encode()).hexdigest() + "';\n")
PY
flutter build apk --debug -t tool/probe/main.dart --android-project-arg probe=1
(cd android && ./gradlew --stop)
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell am start -n app.shoko.shoko.probe/app.shoko.shoko.MainActivity
adb logcat -s flutter | grep PROBE      # until "PROBE END" shows up
adb uninstall app.shoko.shoko.probe
```
