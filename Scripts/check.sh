#!/bin/zsh
# Validate repository files on macOS or Linux without Xcode.
set -euo pipefail

cd "$(dirname "$0")/.."

for script in Scripts/*.sh; do
    zsh -n "$script"
done
echo "Shell syntax checks passed"

python3 - <<'PY'
import json
import plistlib
import re
import xml.etree.ElementTree as ET
from pathlib import Path

version = Path('VERSION').read_text().strip()
project = Path('ComfySocks.xcodeproj/project.pbxproj').read_text()
for setting in ('MARKETING_VERSION', 'CURRENT_PROJECT_VERSION'):
    values = re.findall(rf'\b{setting}\s*=\s*([^;]+);', project)
    assert values and all(value.strip() == version for value in values), (
        f'{setting} must match VERSION ({version})'
    )

for suffix in ('md', 'html'):
    assert Path(f'ReleaseNotes/ComfySocks-{version}.{suffix}').is_file(), (
        f'Missing {suffix} release notes for {version}'
    )

for path in (Path('ComfySocks/Info.plist'), Path('ComfySocks/ComfySocks.entitlements')):
    with path.open('rb') as file:
        plistlib.load(file)

for path in Path('ComfySocks/Assets.xcassets').rglob('Contents.json'):
    json.loads(path.read_text())

# Preserve upgrade identity while moving the app and its signed update feed.
info = plistlib.loads(Path("ComfySocks/Info.plist").read_bytes())
assert info["CFBundleName"] == "ComfySocks"
assert info["CFBundleIdentifier"] == "com.binoio.sockystick"
assert info["SUFeedURL"] == "https://raw.githubusercontent.com/binoio/ComfySocks/main/docs/appcast.xml"
assert "https://github.com/binoio/ComfySocks/releases/latest" in Path("docs/index.html").read_text()

channel = ET.parse('docs/appcast.xml').find('channel')
assert channel.findtext('link') == 'https://bino.io/ComfySocks/appcast.xml'
# The binary is published before the feed, so validate the advertised version.
latest = channel.find('item')
release = latest.findtext('title')
# Never offer a native-only build to Intel Macs.
ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
for item in channel.findall("item"):
    if tuple(map(int, item.findtext(ns + "version").split("."))) >= (1, 2, 1):
        assert item.findtext(ns + "hardwareRequirements") == "arm64", "Missing Apple silicon requirement"
asset = latest.find('enclosure')
assert asset.get('url') == (
    f'https://github.com/binoio/ComfySocks/releases/download/v{release}/ComfySocks-{release}.zip'
)
assert asset.get('{http://www.andymatuschak.org/xml-namespaces/sparkle}edSignature')
print('Version, release notes, property lists, asset catalogs, and appcast checks passed')
PY
