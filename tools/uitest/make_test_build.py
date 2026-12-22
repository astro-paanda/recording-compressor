#!/usr/bin/env python3
"""Builds a TEST copy of Shrnk.exe that runs harness.ps1 instead of opening the app. Never released.
usage: make_test_build.py <Shrnk.ps1> <out.exe>"""
import re, subprocess, sys, shutil, pathlib
here = pathlib.Path(__file__).resolve().parent; repo = here.parents[1]
src, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
s = src.read_text(encoding='utf-8-sig'); h = (here / 'harness.ps1').read_text(encoding='utf-8')
def sub(pat, new):
    global s
    s, n = re.subn(pat, lambda m: new, s, count=1, flags=re.S); assert n == 1, pat
# its own settings file, so the real one is never read or written
sub(r"\$settingsDir  = Join-Path \$env:APPDATA 'Shrnk'", "$settingsDir  = Join-Path $env:TEMP 'ShrnkUiTest'; try { [IO.Directory]::Delete($settingsDir, $true) } catch { }")
sub(r"\$oldSettings = Join-Path \$env:APPDATA '[^']+'", "$oldSettings = 'Z:\\none'")
m = re.search(r"# -+ (design preview|go)\n", s); end = s.index("\n} catch {\n    Show-Error $_\n}", m.start())
s = s[:m.start()] + h + s[end:]
b = repo / 'build-test'; shutil.rmtree(b, ignore_errors=True); b.mkdir()
(b / 'Shrnk.ps1').write_text(s, encoding='utf-8-sig')
# keeps the installed version number, so the launcher's shortcut and icon step has nothing to do
(b / 'Launcher.cs').write_text((repo / 'src/Launcher.cs').read_text().replace('@VERSION@', '2.1.1.0'))
shutil.copy(repo / 'src/icon.ico', b)
res = ['-resource:Shrnk.ps1,Shrnk.ps1', '-resource:icon.ico,icon.ico'] + [f'-resource:{f},fonts/{f.name}' for f in (repo / 'src/fonts').iterdir()]
subprocess.check_call(['mcs', '-target:winexe', '-platform:x64', '-sdk:4.8', f'-out:{out}', '-win32icon:icon.ico', '-r:System.Windows.Forms.dll', *res, 'Launcher.cs'], cwd=b)
print('test build', out, out.stat().st_size)
