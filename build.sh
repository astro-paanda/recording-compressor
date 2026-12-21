#!/usr/bin/env bash
# Builds dist/Shrnk.zip. Needs Mono's C# compiler (mcs), e.g. apt install mono-mcs mono-devel
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(tr -d '[:space:]' < VERSION)"
mkdir -p build dist
python3 tools/check_xaml.py src/Shrnk.ps1   # catches XAML mistakes WPF would only show at launch
sed "s/@VERSION@/${VERSION}.0/g" src/Launcher.cs > build/Launcher.cs
cp src/Shrnk.ps1 src/icon.ico build/
FONT_RES=()
for f in src/fonts/*; do FONT_RES+=("-resource:../$f,fonts/$(basename "$f")"); done
( cd build && mcs -target:winexe -platform:x64 -sdk:4.8 -optimize+ -out:Shrnk.exe \
    -win32icon:icon.ico -r:System.Windows.Forms.dll \
    -resource:Shrnk.ps1,Shrnk.ps1 -resource:icon.ico,icon.ico "${FONT_RES[@]}" Launcher.cs )
rm -f dist/Shrnk.zip
( cd build && python3 -c "import zipfile; z=zipfile.ZipFile('../dist/Shrnk.zip','w',zipfile.ZIP_DEFLATED); z.write('Shrnk.exe'); z.close()" )
echo "Built dist/Shrnk.zip (version $VERSION)"
