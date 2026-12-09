#!/usr/bin/env bash
# Builds WorldFamilyTree_RTV_Network_V0.1.0_Windows.zip from a mingw-w64 cross build.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build-win"
DIST="$ROOT/dist"
NAME="WorldFamilyTree_RTV_Network_V0.1.0_Windows"
cmake -S "$ROOT" -B "$BUILD" -DCMAKE_TOOLCHAIN_FILE="$ROOT/cmake/mingw-w64.cmake" -DCMAKE_BUILD_TYPE=Release -DZMF_BUILD_TESTS=OFF > /dev/null
cmake --build "$BUILD" -j"$(nproc)"
rm -rf "$DIST/$NAME" "$DIST/$NAME.zip"
mkdir -p "$DIST/$NAME/tools" "$DIST/$NAME/docs"
cp "$BUILD/WorldFamilyTreeRTV.exe" "$BUILD/zmf_rtv_server.exe" "$DIST/$NAME/"
x86_64-w64-mingw32-strip "$DIST/$NAME/"*.exe
cp -r "$ROOT/data" "$DIST/$NAME/data"
cp "$ROOT/tools/install_dependencies.ps1" "$ROOT/tools/start_llm.ps1" "$DIST/$NAME/tools/"
cp "$ROOT"/docs/*.md "$DIST/$NAME/docs/"
cat > "$DIST/$NAME/README.txt" <<TXT
WorldFamilyTree RTV Competition Network V0.1.0 (Windows 10/11 x64)
ZMF Hollywood Studios

1. Optional: right-click tools\\install_dependencies.ps1 > Run with PowerShell
   (FFmpeg for live streaming + MP4 episodes; optional local AI). Nothing downloads without your approval.
2. Start WorldFamilyTreeRTV.exe.
3. iPhone: open the RTV+ Devices app (16) in the control room and follow the pairing steps.

Read docs\\README.md, docs\\USER_MANUAL.md and docs\\STATUS.md (what is complete and what is not).
TXT
( cd "$DIST/$NAME" && sha256sum *.exe > SHA256SUMS.txt )
( cd "$DIST" && rm -f "$NAME.zip" && zip -qr "$NAME.zip" "$NAME" )
ls -la "$DIST/$NAME.zip"
