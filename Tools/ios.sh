#!/usr/bin/env bash
# Run on a clean checkout, never against a personal simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
layout=${LAYOUT:-regular}
case "$layout" in regular|compact) ;; *) exit 2 ;; esac
out="$PWD/artifacts/ios"
ev="$out/evidence"
mkdir -p "$out"
mode=${1:-all}
case "$mode" in
  release) test -f "$ev/summary.json" && test -f "$out/expected.lock" || exit 2 ;;
  resume) test -f "$ev/live.json" && test -f "$out/expected.lock" || exit 2 ;;
  prepare|test|all) mkdir "$ev" || { echo "Use a fresh checkout to avoid stale evidence"; exit 2; } ;;
  *) exit 2 ;;
esac
result="$out/Tests.xcresult"
udid=""
recorder=""
phase=prepare

stop_video() {
  if [[ -n "$recorder" ]]; then
    kill -INT "$recorder" 2>/dev/null || true
    for _ in {1..20}; do
      kill -0 "$recorder" 2>/dev/null || break
      sleep 0.5
    done
    if kill -0 "$recorder" 2>/dev/null; then kill -TERM "$recorder" 2>/dev/null || true; fi
    wait "$recorder" || true
    recorder=""
  fi
}
finish() {
  rc=$?
  trap - EXIT
  set +e
  stop_video
  if [[ -n "$udid" ]]; then
    xcrun simctl shutdown "$udid" >/dev/null
    xcrun simctl delete "$udid"
  fi
  printf 'phase=%s\nexit=%s\n' "$phase" "$rc" > "$ev/status.txt"
  (cd "$ev" && find . -type f ! -name SHA256SUMS.txt -print | LC_ALL=C sort | while read -r file; do
     shasum -a 256 "$file"
   done > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt) || exit 1
  exit "$rc"
}
trap finish EXIT
lock=iOS/EchoMind.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
if [[ "$mode" != release ]]; then
if [[ "$mode" != resume ]]; then
{
  if [[ -n "${GITHUB_SHA:-}" ]]; then
    [[ "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]] || exit 1
    echo "commit=$GITHUB_SHA"
  elif [[ -f preflight/S00-M-candidate.sha256 ]]; then
    shasum -a 256 -c preflight/S00-M-candidate.sha256
    shasum -a 256 preflight/S00-M-candidate.sha256
  else
    git rev-parse HEAD
  fi
  echo "layout=$layout image=${ImageVersion:-local} run=${GITHUB_RUN_ID:-local} attempt=${GITHUB_RUN_ATTEMPT:-1}"
  date -u
  xcodebuild -version
  xcrun swift --version
  xcrun --sdk iphonesimulator --show-sdk-version
  shasum -a 256 Fixtures/ENV06-cases.csv Resources/D114.txt
} | tee "$ev/revision.txt"

phase=generate
echo "Preparing XcodeGen and starting a disposable simulator"
cp "$lock" "$out/expected.lock"
curl -fsSL --max-time 90 https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip -o "$out/xcodegen.zip"
echo "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b  $out/xcodegen.zip" | shasum -a 256 -c -
unzip -q "$out/xcodegen.zip" -d "$out"
python3 Tools/build_lexicon.py --fetch --cache "$out/sources"
python3 Tools/test_storage.py
python3 Tools/test_shared.py
python3 Tools/test_import.py
python3 Tools/test_learning.py
python3 Tools/test_management.py
python3 Tools/test_materials.py
python3 Tools/test_lexicon.py
"$out/xcodegen/bin/xcodegen" generate --spec iOS/project.yml
mkdir -p "$(dirname "$lock")"
cp "$out/expected.lock" "$lock"

fi
phase=simulator
xcrun simctl list --json > "$out/devices.json"
python3 Tools/select_simulator.py "$out/devices.json" "$layout" > "$out/device.txt"
read -r device runtime < "$out/device.txt"
[[ "$mode" == resume ]] || cat "$out/device.txt" | tee -a "$ev/revision.txt"
udid=$(xcrun simctl create EchoMind-CI "$device" "$runtime")
xcrun simctl boot "$udid"
# Boot concurrently with the Debug compilation.
appearance=light
if [[ "$layout" == compact ]]; then appearance=dark; fi
echo "Boot requested: $appearance"

python3 Tools/test_evidence.py
python3 Tools/test_simulator.py
args=(-project iOS/EchoMind.xcodeproj -scheme EchoMind -destination "platform=iOS Simulator,id=$udid"
      -derivedDataPath "$out/DerivedData" -onlyUsePackageVersionsFromResolvedFile
      EM_ENV=test CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-)
if [[ "$mode" != resume ]]; then
phase=compile
xcodebuild build-for-testing "${args[@]}" -configuration Debug | tee "$out/compile.log"
if [[ "$mode" == prepare ]]; then
  xcrun simctl bootstatus "$udid" -b
  printf '%s\n' "$udid" > "$out/live-udid"
  udid="" # Ownership transfers to live.sh on this ephemeral job only.
  phase=prepared
  exit 0
fi
fi
phase=test
for attempt in 1 2; do
xcrun simctl bootstatus "$udid" -b
if [[ "$attempt" == 1 ]]; then
  xcrun swift Tools/MakePhoto.swift "$out/river.png"
  xcrun simctl addmedia "$udid" "$out/river.png"
fi
xcrun simctl ui "$udid" appearance "$appearance"
xcrun simctl status_bar "$udid" override --time '9:41' --batteryState charged --batteryLevel 100 || true
xcrun simctl io "$udid" recordVideo --codec=h264 "$ev/navigation.mov" > "$out/video.log" 2>&1 &
recorder=$!
test_rc=0
xcodebuild test-without-building "${args[@]}" -configuration Debug -parallel-testing-enabled NO \
  -skip-testing:EchoUITests/LaunchTests/testDeepSeekLive -resultBundlePath "$result" | tee "$out/test.log" || test_rc=$?
stop_video
if [[ "$attempt" == 1 && "$test_rc" == 65 ]] && python3 Tools/simulator_retry.py "$out/test.log"; then
  echo "AX bootstrap timed out before UI start; restarting disposable simulator once" | tee -a "$ev/revision.txt"
  mv "$ev/navigation.mov" "$out/bootstrap.mov"
  mv "$out/test.log" "$out/bootstrap.log"
  result="$out/Retry.xcresult"
  xcrun simctl shutdown "$udid"
  xcrun simctl boot "$udid"
  continue
fi
break
done
xcrun xcresulttool get test-results summary --path "$result" > "$ev/summary.json"
xcrun xcresulttool get test-results tests --path "$result" > "$ev/tests.json"
xcrun xcresulttool export attachments --path "$result" --output-path "$out/captures"
if [[ "$test_rc" != 0 ]]; then exit "$test_rc"; fi
phase=evidence
python3 Tools/verify_evidence.py "$ev" "$out/captures"
xcrun swift Tools/VerifyMovie.swift "$ev/navigation.mov" | tee -a "$ev/revision.txt"
phase=test-complete
if [[ "$mode" == test || "$mode" == resume ]]; then exit 0; fi
fi
phase=release
xcodebuild build -project iOS/EchoMind.xcodeproj -scheme EchoMind -configuration Release \
  -destination "generic/platform=iOS Simulator" -derivedDataPath "$out/DerivedData" \
  -onlyUsePackageVersionsFromResolvedFile EM_ENV=test CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
  ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES | tee "$out/release.log"
python3 - "$lock" "$out/expected.lock" <<'PY'
import json, sys
from pathlib import Path
actual, expected = [json.loads(Path(f).read_text())["pins"] for f in sys.argv[1:]]
if actual != expected:
    raise SystemExit("Dependency drift")
PY
phase=complete
