#!/bin/bash
# Builds Kururuhand.app, so the permissions go to this app instead of the whole Terminal
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

rm -rf "./Kururuhand.app"
mkdir -p "./Kururuhand.app/Contents/MacOS" "./Kururuhand.app/Contents/Resources"
cp "Icon/AppIcon.icns" "./Kururuhand.app/Contents/Resources/AppIcon.icns"
cp -R "Assets/Rig" "./Kururuhand.app/Contents/Resources/Rig"
cp ".build/release/Kururuhand" "./Kururuhand.app/Contents/MacOS/Kururuhand"
strip -S -x "./Kururuhand.app/Contents/MacOS/Kururuhand"     # Leaves out the folder names of this Mac

cat > "./Kururuhand.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Kururuhand</string>
    <key>CFBundleIdentifier</key><string>io.github.tckong5.kururuhand</string>
    <key>CFBundleExecutable</key><string>Kururuhand</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hant</string></array>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict>
</plist>
PLIST

# Both languages, so macOS offers them for this app
mkdir -p "./Kururuhand.app/Contents/Resources/en.lproj" "./Kururuhand.app/Contents/Resources/zh-Hant.lproj"

# With a certificate macOS recognises every build as the same app and keeps its permissions.
# Without one (-), the permissions must be given again after every build.
# SIGN=- leaves out who built it.
IDENTITY="${SIGN:-$(security find-identity -v -p codesigning | awk '/Developer ID Application|Apple Development/ {print $2; exit}')}"
codesign --force --sign "${IDENTITY:--}" "./Kururuhand.app"
echo "OK → $(pwd)/Kururuhand.app"
