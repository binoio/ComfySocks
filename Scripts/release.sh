#!/bin/zsh
#
# release.sh: Build, sign, notarize (App Store Connect API), EdDSA-sign,
# and package a ComfySocks release with an updated Sparkle appcast.

set -euo pipefail

IDENTITY="${COMFYSOCKS_SIGN_IDENTITY:-${SOCKYSTICK_SIGN_IDENTITY:-Developer ID Application: Michael Bino (43L352U8Y8)}}"
REPO="binoio/ComfySocks"

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

NOTARY_PROFILE=""
for candidate in "${COMFYSOCKS_NOTARY_PROFILE:-}" comfysocks-notary "${SOCKYSTICK_NOTARY_PROFILE:-}" sockystick-notary edith-notary atmo-notary; do
    [[ -n "$candidate" ]] || continue
    if xcrun notarytool history --keychain-profile "$candidate" >/dev/null 2>&1; then
        NOTARY_PROFILE="$candidate"
        break
    fi
done

VERSION=$(grep -m1 'MARKETING_VERSION' ComfySocks.xcodeproj/project.pbxproj | sed 's/[^0-9.]*//g')
BUILD_NUMBER=$(grep -m1 'CURRENT_PROJECT_VERSION' ComfySocks.xcodeproj/project.pbxproj | sed 's/[^0-9.]*//g')
TAG="v${VERSION}"
DERIVED_DATA="build/DerivedData"
APP="dist/ComfySocks.app"
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
ZIP="dist/ComfySocks-${VERSION}.zip"
NOTES_MD="ReleaseNotes/ComfySocks-${VERSION}.md"
NOTES_HTML="ReleaseNotes/ComfySocks-${VERSION}.html"

echo "==> Preflight for ComfySocks ${VERSION} (build ${BUILD_NUMBER}, notary profile: ${NOTARY_PROFILE:-none})"

[[ "$BUILD_NUMBER" == "$VERSION" ]] || { echo "error: CURRENT_PROJECT_VERSION ($BUILD_NUMBER) must match MARKETING_VERSION ($VERSION)" >&2; exit 1; }
[[ -f "$NOTES_MD" ]] || { echo "error: $NOTES_MD missing" >&2; exit 1; }
[[ -f "$NOTES_HTML" ]] || { echo "error: $NOTES_HTML missing" >&2; exit 1; }

echo "==> Building (Release, unsigned; signed inside-out below)"
xcodebuild \
    -project ComfySocks.xcodeproj \
    -scheme ComfySocks \
    -configuration Release \
    -derivedDataPath "$DERIVED_DATA" \
    -destination 'generic/platform=macOS' \
    build \
    ARCHS=arm64 CODE_SIGNING_ALLOWED=NO

mkdir -p dist
rm -rf "$APP"
ditto "$DERIVED_DATA/Build/Products/Release/ComfySocks.app" "$APP"

SPARKLE_BIN=$(find "$DERIVED_DATA/SourcePackages/artifacts" -type d -name bin -path "*parkle*" 2>/dev/null | head -1)

# SwiftPM can copy a universal Sparkle framework even for a single-architecture build.
# Thin every embedded Mach-O before signing, including both XPC services.
while IFS= read -r -d '' binary; do
    [[ "$(/usr/bin/file -b "$binary")" == *Mach-O* ]] || continue
    if [[ "$(xcrun lipo -archs "$binary")" != arm64 ]]; then
        xcrun lipo "$binary" -thin arm64 -output "$binary"
    fi
    [[ "$(xcrun lipo -archs "$binary")" == arm64 ]] || exit 1
done < <(find "$APP" -type f -print0)

echo "==> Verifying bundle"
PLIST="$APP/Contents/Info.plist"
[[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$PLIST")" == "com.binoio.sockystick" ]] || { echo "error: wrong bundle id" >&2; exit 1; }
[[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$PLIST")" == "$VERSION" ]] || { echo "error: bundle version mismatch" >&2; exit 1; }

if [[ -n "$IDENTITY" && "$IDENTITY" != "none" ]]; then
    echo "==> Codesigning (inside-out; never --deep)"
    zsh Scripts/codesign_app.sh "$APP" "$IDENTITY"
    codesign --verify --deep --strict "$APP"
fi

if [[ -n "$NOTARY_PROFILE" ]]; then
    echo "==> Notarizing via App Store Connect API"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
fi

rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

if [[ -n "$SPARKLE_BIN" && -x "$SPARKLE_BIN/generate_appcast" ]]; then
    echo "==> Generating appcast"
    WORK="dist/appcast-work"
    rm -rf "$WORK"
    mkdir -p "$WORK"
    cp "$ZIP" "$WORK/"
    cp "$NOTES_HTML" "$WORK/ComfySocks-${VERSION}.html"
    "$SPARKLE_BIN/generate_appcast" \
        --download-url-prefix "https://github.com/${REPO}/releases/download/${TAG}/" \
        --maximum-versions 100 --embed-release-notes \
        -o docs/appcast.xml "$WORK"
    # Keep Intel Macs on the last universal update.
    python3 - "$VERSION" <<'PYTHON'
import sys
from pathlib import Path
import xml.etree.ElementTree as ET

path = Path("docs/appcast.xml")
item = ET.parse(path).find("channel/item")
ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
if item.findtext(ns + "version") != sys.argv[1]:
    raise SystemExit("Failed to generate the new release entry")
if item.find(ns + "hardwareRequirements") is None:
    marker = "<sparkle:minimumSystemVersion>"
    path.write_text(path.read_text().replace(marker, "<sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>\n            " + marker, 1))
PYTHON
    zsh Scripts/check.sh
else
    echo "Sparkle generate_appcast is required" >&2
    exit 1
fi

echo "==> Build & release packaging complete: $ZIP"
