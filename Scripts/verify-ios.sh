#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if ! command -v xcodebuild >/dev/null 2>&1 || ! command -v xcrun >/dev/null 2>&1; then
  echo 'Xcode와 iOS 27 시뮬레이터가 설치된 Mac에서 실행해 주세요.' >&2
  exit 69
fi
xcodebuild -version
device="${1:-}"
if [[ -z "$device" ]]; then
  device="$(xcrun simctl list devices available -j | python3 -c '
import json,sys,re
pool=[]
for runtime,devices in json.load(sys.stdin)["devices"].items():
    match=re.search(r"iOS-(\d+)",runtime)
    if not match or int(match[1]) < 27: continue
    for d in devices:
        if d["name"].startswith("iPhone"):
            pool.append((not any(w in d["name"] for w in ["mini","SE","16e","17e"]),d["state"]!="Booted",d["udid"]))
print(min(pool)[2] if pool else "")
')"
fi
if [[ -z "$device" ]]; then
  echo "사용 가능한 iOS 27 이상 iPhone 시뮬레이터가 없습니다." >&2
  exit 1
fi
dir="Reports/$(date '+%Y%m%d-%H%M%S')-$$"
mkdir -p "$dir"
echo "$device" > "$dir/device.txt"
run=(xcodebuild -project Chagok.xcodeproj -scheme Chagok -configuration Debug -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$PWD/DerivedData" CODE_SIGNING_ALLOWED=NO)
"${run[@]}" build-for-testing | tee "$dir/build.log"
status=0
"${run[@]}" test-without-building -resultBundlePath "$dir/Chagok.xcresult" | tee "$dir/tests.log" || status=$?
if [[ -d "$dir/Chagok.xcresult" ]]; then
  xcrun xcresulttool export attachments --path "$dir/Chagok.xcresult" --output-path "$dir/screenshots"
  echo "결과 저장 위치 $dir"
fi
exit "$status"
