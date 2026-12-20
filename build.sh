#!/usr/bin/env bash
# Builds dist/RecordingCompressor.zip. Needs Mono's C# compiler (mcs), e.g. apt install mono-mcs mono-devel
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(tr -d '[:space:]' < VERSION)"
mkdir -p build dist
sed "s/@VERSION@/${VERSION}.0/g" src/Launcher.cs > build/Launcher.cs
cp src/RecordingCompressor.ps1 src/icon.ico build/
( cd build && mcs -target:winexe -platform:x64 -sdk:4.8 -optimize+ -out:RecordingCompressor.exe \
    -win32icon:icon.ico -r:System.Windows.Forms.dll \
    -resource:RecordingCompressor.ps1,RecordingCompressor.ps1 -resource:icon.ico,icon.ico Launcher.cs )
rm -f dist/RecordingCompressor.zip
( cd build && python3 -c "import zipfile; z=zipfile.ZipFile('../dist/RecordingCompressor.zip','w',zipfile.ZIP_DEFLATED); z.write('RecordingCompressor.exe'); z.close()" )
echo "Built dist/RecordingCompressor.zip (version $VERSION)"
