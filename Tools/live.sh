#!/usr/bin/env bash
# Dedicated, disposable iOS simulator. Never put API credentials in launch arguments.
set +x
set -euo pipefail
umask 077
key="$DEEPSEEK_API_KEY"
unset DEEPSEEK_API_KEY
[[ "$key" =~ ^sk-[A-Za-z0-9_-]{13,253}$ ]] || { echo "Missing or malformed environment secret"; exit 2; }
cd "$(dirname "$0")/.."
out="$PWD/artifacts/ios"
ev="$out/evidence"
work="$out/private-live"
mkdir "$work"
test "$(git rev-parse HEAD)" = "$GITHUB_SHA"
test "$GITHUB_RUN_ATTEMPT" = 1
test "$(head -1 "$ev/status.txt")" = phase=prepared
read -r device runtime < "$out/device.txt"
bundle=app.echomind.course.test
read -r udid < "$out/live-udid"
[[ "$udid" =~ ^[0-9A-Fa-f-]{36}$ ]]
recorder=""
stop_video(){
  if [[ -n "$recorder" ]]; then
    kill -INT "$recorder" 2>/dev/null || true
    wait "$recorder" || true
    recorder=""
  fi
}
cleanup(){
  set +e
  stop_video
  xcrun simctl shutdown "$udid" >/dev/null 2>&1
  xcrun simctl delete "$udid"
}
trap cleanup EXIT
xcrun simctl bootstatus "$udid" -b
xcrun simctl ui "$udid" appearance light
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 || true
xcrun simctl install "$udid" "$out/DerivedData/Build/Products/Debug-iphonesimulator/EchoMind.app"
data=$(xcrun simctl get_app_container "$udid" "$bundle" data)
test -d "$data/Library"
mkdir -p "$data/Library/Application Support"
( set -C; printf '%s' "$key" > "$data/Library/Application Support/echomind-live.key" )
unset key
for attempt in 1 2; do
xcrun simctl io "$udid" recordVideo --codec=h264 "$work/live.mov" > "$work/video.log" 2>&1 &
recorder=$!
result="$work/Live-$attempt.xcresult"
rc=0
xcodebuild test-without-building -project iOS/EchoMind.xcodeproj -scheme EchoMind \
  -destination "platform=iOS Simulator,id=$udid" -configuration Debug \
  -derivedDataPath "$out/DerivedData" -onlyUsePackageVersionsFromResolvedFile \
  EM_ENV=test CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- -parallel-testing-enabled NO \
  -only-testing:EchoUITests/LaunchTests/testDeepSeekLive \
  -resultBundlePath "$result" > "$work/test.log" 2>&1 || rc=$?
stop_video
if [[ "$rc" == 65 && "$attempt" == 1 ]] && ! grep -Eq 'Test Case .*testDeepSeekLive.*started' "$work/test.log" && grep -Eq 'Failed to initialize for UI testing|AX loaded notification|Early unexpected exit|Failed to establish communication|Timed out waiting for .*Runner' "$work/test.log"; then
  data=$(xcrun simctl get_app_container "$udid" "$bundle" data)
  if [[ -f "$data/Library/Application Support/echomind-live.key" && ! -e "$data/Library/Application Support/S61-c1.used" && ! -e "$data/Library/Application Support/S61-c2.used" ]]; then
    echo "Runner startup fault before key import and before any call. Restarting once."
    mv "$work/live.mov" "$work/boot-failure.mov"
    xcrun simctl shutdown "$udid"
    xcrun simctl boot "$udid"
    xcrun simctl bootstatus "$udid" -b
    continue
  fi
fi
break
done
if [[ "$rc" != 0 ]]; then
  grep -Eo 'Failed to initialize for UI testing|AX loaded notification|Early unexpected exit|Failed to establish communication|Timed out waiting|Failed to launch|Unable to boot|Testing failed|failed to install|Failed to install|operation was canceled' "$work/test.log" | sort -u || true
  grep -Eo 'S61-live failure=[a-z0-9-]+|LaunchTests.swift:[0-9]+: error:|Test Case .*testDeepSeekLive.* (failed|started)' "$work/test.log" || true
  data=$(xcrun simctl get_app_container "$udid" "$bundle" data) || true
  if [[ -n "$data" ]]; then
    for label in c1 c2; do
      [[ ! -f "$data/Library/Application Support/S61-$label.used" ]] || echo "Reserved $label"
      [[ ! -f "$data/Documents/S61-$label.json" ]] || echo "Validated receipt $label"
    done
    if [[ -f "$data/Documents/S61-failure.txt" ]]; then
      grep -Ex 'candidate-digest|no-recommendation|http-[0-9]{3}|timeout|network|cancelled|storage-or-duplicate|invalid-or-unavailable' "$data/Documents/S61-failure.txt" || true
    fi
  fi
  # Preserve only a separately marked, validated subset. Never count it as a completed run.
  if [[ -n "$data" && -f "$data/Documents/S61-c2.json" && ! -e "$data/Library/Application Support/echomind-live.key" ]]; then
    xcrun xcresulttool export attachments --path "$result" --output-path "$work/captures"
    xcrun swift Tools/VerifyMovie.swift "$work/live.mov"
    python3 Tools/verify_live.py "$data/Documents" "$work/captures" "$work" partial "$GITHUB_SHA"
    mkdir "$out/partial-live"
    cp "$work/partial.json" "$work/live.mov" "$work"/screens/*.png "$out/partial-live/"
  fi
  echo "Live acceptance failed. No raw logs, credentials or unverified captures exported."
  exit "$rc"
fi
data=$(xcrun simctl get_app_container "$udid" "$bundle" data)
test ! -e "$data/Library/Application Support/echomind-live.key"
xcrun xcresulttool get test-results summary --path "$result" > "$work/summary.json"
xcrun xcresulttool export attachments --path "$result" --output-path "$work/captures"
xcrun swift Tools/VerifyMovie.swift "$work/live.mov"
python3 Tools/verify_live.py "$data/Documents" "$work/captures" "$work" "$work/summary.json" "$GITHUB_SHA"
mkdir "$ev/screens"
cp "$work/live.json" "$work/live.mov" "$ev/"
cp "$work"/screens/*.png "$ev/screens/"
(cd "$ev" && find . -type f ! -name SHA256SUMS.txt -print | LC_ALL=C sort | while read -r file; do
    shasum -a 256 "$file"
 done > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
echo "Live receipt and movie validated"
