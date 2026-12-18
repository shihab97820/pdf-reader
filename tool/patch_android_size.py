"""Makes the release APK smaller (runs in GitHub Actions after `flutter create`).

- R8 code shrinking + resource shrinking (removes unused Java/Kotlin code and resources)
- native libraries stored compressed inside the APK (much smaller download)
- English-only Android resources (drops the translations bundled by libraries)
"""
import pathlib
import re
import sys

app = pathlib.Path("android/app/build.gradle.kts")
text = app.read_text(encoding="utf-8")
if "useLegacyPackaging" in text:
    print("Already patched")
    sys.exit(0)

settings = pathlib.Path("android/settings.gradle.kts").read_text(encoding="utf-8")
m = re.search(r'id\("com\.android\.application"\)\s+version\s+"(\d+)\.(\d+)', settings)
agp = (int(m.group(1)), int(m.group(2))) if m else (8, 0)
print(f"Android Gradle Plugin {agp[0]}.{agp[1]}")

if agp >= (9, 0):
    locales = '    androidResources {\n        localeFilters += listOf("en")\n    }\n'
else:
    locales = '    defaultConfig {\n        resourceConfigurations += listOf("en")\n    }\n'

extra = (
    "    packaging {\n"
    "        jniLibs {\n"
    "            useLegacyPackaging = true\n"
    "        }\n"
    "    }\n"
    + locales
    + "\n    buildTypes {"
)
if "    buildTypes {" not in text:
    print("Unexpected build.gradle.kts format:\n" + text)
    sys.exit(1)
text = text.replace("    buildTypes {", extra, 1)

text, n = re.subn(r"(\n\s+release \{\n)", r"\1            isMinifyEnabled = true\n            isShrinkResources = true\n", text, count=1)
if n != 1:
    print("Could not find the release build type:\n" + text)
    sys.exit(1)

app.write_text(text, encoding="utf-8")
print("Patched for a small release APK")
