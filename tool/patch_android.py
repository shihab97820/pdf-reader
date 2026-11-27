"""Adds the permanent release signing key to android/app/build.gradle.kts (runs in GitHub Actions).

Using the same key for every build lets a new APK install over the old one (keeps your data).
"""
import pathlib
import sys

path = pathlib.Path("android/app/build.gradle.kts")
text = path.read_text(encoding="utf-8")

if 'create("release")' in text:
    print("Already patched")
    sys.exit(0)

signing = '''    signingConfigs {
        create("release") {
            storeFile = file("release.p12")
            storePassword = System.getenv("ANDROID_KEY_PASSWORD")
            keyAlias = "pdfreader"
            keyPassword = System.getenv("ANDROID_KEY_PASSWORD")
            storeType = "PKCS12"
        }
    }

    buildTypes {'''

if "    buildTypes {" not in text or 'signingConfigs.getByName("debug")' not in text:
    print("Unexpected build.gradle.kts format:\n" + text)
    sys.exit(1)

text = text.replace("    buildTypes {", signing, 1)
text = text.replace('signingConfig = signingConfigs.getByName("debug")', 'signingConfig = signingConfigs.getByName("release")')
path.write_text(text, encoding="utf-8")
print("Patched release signing")
