#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/Checks
probe_directory=$(mktemp -d "$PWD/build/Checks/menu-icons.XXXXXX")
trap 'rm -rf "$probe_directory"' EXIT
python3 - <<'PYSETTINGS'
import json
import subprocess
from pathlib import Path

pbxproj_text = Path('Buckle.xcodeproj/project.pbxproj').read_text()
assert 'FinderIcons' not in pbxproj_text, 'Removed FinderIcons references must not remain in project.pbxproj'
objects = json.loads(subprocess.check_output([
    'plutil', '-convert', 'json', '-o', '-', 'Buckle.xcodeproj/project.pbxproj',
]))['objects']
target = next(value for value in objects.values()
              if value.get('isa') == 'PBXNativeTarget' and value.get('name') == 'Buckle')
for identifier in objects[target['buildConfigurationList']]['buildConfigurations']:
    settings = objects[identifier]['buildSettings']
    assert settings['ASSETCATALOG_COMPILER_APPICON_NAME'] == 'Buckle'
PYSETTINGS
xcrun swiftc -parse-as-library -swift-version 6 -target "$(uname -m)-apple-macos15.0" \
    App/Core/FinderIntegration.swift App/FinderMenuIcon.swift Tests/FinderMenuIconCheck.swift \
    -o "$probe_directory/check"
"$probe_directory/check"
