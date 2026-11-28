"""Copies the app icon (branding/) over the default Flutter icons (runs in GitHub Actions)."""
import pathlib
import shutil

root = pathlib.Path(".")
b = root / "branding"
if (root / "android").exists():
    for d in (b / "android").iterdir():
        dst = root / "android/app/src/main/res" / d.name
        dst.mkdir(parents=True, exist_ok=True)
        shutil.copy(d / "ic_launcher.png", dst / "ic_launcher.png")
if (root / "windows/runner/resources").exists():
    shutil.copy(b / "app_icon.ico", root / "windows/runner/resources/app_icon.ico")
if (root / "web").exists():
    shutil.copy(b / "web/favicon.png", root / "web/favicon.png")
    (root / "web/icons").mkdir(exist_ok=True)
    for f in (b / "web/icons").iterdir():
        shutil.copy(f, root / "web/icons" / f.name)
print("Icons applied")
