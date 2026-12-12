#!/bin/bash
set -euo pipefail
: "${GITHUB_ACTIONS:?Run on a macOS Actions runner}"
device=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
devices=json.load(sys.stdin)["devices"]
print(next(d["udid"] for runtime in sorted(devices,reverse=True) if ".iOS-" in runtime
           for d in devices[runtime] if d["name"].startswith("iPhone") and "Max" not in d["name"]))')
xcrun simctl bootstatus "$device" -b &
boot=$!
work="$RUNNER_TEMP/EnsemblePreview"
mkdir -p "$work/Sources" screens
bundle=com.crctdd.ensemble.preview
cp scripts/ios-preview/{project.yml,ThemeTests.swift} "$work/"
cp scripts/ios-preview/Preview.swift src-tauri/plugins/account-session/ios/Sources/Ensemble*.swift "$work/Sources/"
cp Design/Brands/*.png public/logos/*.png "$work/Sources/"
cp -R Design/Localization/*.lproj "$work/Sources/"
cp Design/AppIcon/Ensemble-v1-1024.png "$work/Sources/Ensemble.png"
generator="$work/xcodegen.zip"
curl --fail --silent --show-error --location --retry 3 --output "$generator" \
  https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
echo "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b  $generator" | shasum -a 256 -c -
unzip -q "$generator" -d "$work/generator"
xcodegen=$(find "$work/generator" -type f -name xcodegen -print -quit)
test -x "$xcodegen"
(cd "$work" && "$xcodegen" generate)
build=(xcodebuild -project "$work/Preview.xcodeproj" -scheme Preview -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$work/Derived" -parallel-testing-enabled NO)
"${build[@]}" -quiet build-for-testing
app="$work/Derived/Build/Products/Debug-iphonesimulator/Preview.app"
wait "$boot"
xcrun simctl install "$device" "$app"
marker="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents/ready"
for page in usage sms-dark sms rich models empty inbox accounts tools settings chat dark english add-cue add-dot add-hark login login-dot callback-dot login-hark login-muse login-grok login-instinct backup recovery; do
  mode=0
  case "$page" in
    rich|chat|sms-dark|backup|models|settings|accounts|usage) mode=1 ;;
  esac
  SIMCTL_CHILD_PREVIEW_IOS15=$mode SIMCTL_CHILD_PREVIEW_PAGE=$page xcrun simctl launch --terminate-running-process "$device" "$bundle" -AppleLanguages '(zh-Hans)'
  for i in {1..25}; do
    if test -s "$marker"; then break; fi
    sleep 1
  done
  test -s "$marker"
  rm "$marker"
  xcrun simctl io "$device" screenshot "screens/$page.png"
done
result="$work/Theme.xcresult"
status=0
"${build[@]}" test-without-building -resultBundlePath "$result" || status=$?
xcrun xcresulttool export attachments --path "$result" --output-path "$work/attachments"
python3 - "$work/attachments" <<'PYTEST'
from pathlib import Path
import json,sys,subprocess
folder=Path(sys.argv[1])
for case in json.loads((folder/"manifest.json").read_text()):
    for shot in case["attachments"]:
        for name in ["theme-menu","settings-iris","quick-confirm","quick-saved","quick-restore","quick-clear"]:
            if name in shot.get("suggestedHumanReadableName",""):
                subprocess.run(["sips","-s","format","png",str(folder/shot["exportedFileName"]),"--out",f"screens/{name}.png"],check=True)
PYTEST
xcrun simctl shutdown "$device"
exit "$status"
