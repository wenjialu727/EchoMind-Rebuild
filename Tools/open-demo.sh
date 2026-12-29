#!/usr/bin/env bash
# Prepare a clean local source copy for an interactive simulator demo on macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo "Requires macOS and Xcode"; exit 2; }
xcodebuild -version
lock=iOS/EchoMind.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
[[ -s "$lock" ]] || { echo "Missing dependency lock"; exit 2; }
if [[ -e iOS/EchoMind.xcodeproj/project.pbxproj ]]; then
  echo "Project already exists. Open that project or use a fresh source copy."
  exit 2
fi
mkdir -p artifacts
out=$(mktemp -d "$PWD/artifacts/demo.XXXXXX")
cp "$lock" "$out/expected.lock"
if [[ ! -f Resources/Generated/lexicon.sqlite ]]; then
  python3 Tools/build_lexicon.py --fetch --cache "$out/sources"
fi
python3 Tools/test_lexicon.py
curl -fsSL --max-time 90 https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip -o "$out/xcodegen.zip"
echo "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b  $out/xcodegen.zip" | shasum -a 256 -c -
unzip -q "$out/xcodegen.zip" -d "$out"
"$out/xcodegen/bin/xcodegen" generate --spec iOS/project.yml
mkdir -p "$(dirname "$lock")"
cp "$out/expected.lock" "$lock"
xcodebuild -resolvePackageDependencies -project iOS/EchoMind.xcodeproj -scheme EchoMind -onlyUsePackageVersionsFromResolvedFile
open iOS/EchoMind.xcodeproj
echo "Choose the EchoMind scheme and an iPhone simulator, then press Command-R."
