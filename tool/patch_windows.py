"""Sets the window title and file description of the Windows app (runs in GitHub Actions)."""
import pathlib

main_cpp = pathlib.Path("windows/runner/main.cpp")
s = main_cpp.read_text(encoding="utf-8")
s = s.replace('L"pdf_reader"', 'L"PDF Reader"')
main_cpp.write_text(s, encoding="utf-8")

rc = pathlib.Path("windows/runner/Runner.rc")
if rc.exists():
    t = rc.read_text(encoding="utf-8", errors="replace")
    t = t.replace('"FileDescription", "pdf_reader"', '"FileDescription", "PDF Reader"')
    t = t.replace('"ProductName", "pdf_reader"', '"ProductName", "PDF Reader"')
    rc.write_text(t, encoding="utf-8")
print("Patched Windows runner")
