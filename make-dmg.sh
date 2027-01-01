#!/bin/bash
# Builds Kururuhand.dmg with the app and a shortcut to Applications, for installing on another Mac
set -euo pipefail
cd "$(dirname "$0")"

# A development certificate holds an email address, so the shared app carries no identity. To use a Developer ID: SIGN="Developer ID Application: …"
SIGN="${SIGN:--}" ./make-app.sh

rm -rf "./dmg-staging" "./Kururuhand.dmg"
mkdir "./dmg-staging"
cp -R "./Kururuhand.app" "./dmg-staging/"
ln -s /Applications "./dmg-staging/Applications"

hdiutil create -volname "Kururuhand" -srcfolder "./dmg-staging" -ov -format UDZO "./Kururuhand.dmg"
rm -rf "./dmg-staging"
echo "OK → $(pwd)/Kururuhand.dmg"
