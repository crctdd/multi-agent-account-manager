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
app="$RUNNER_TEMP/Preview.app"
mkdir -p "$app" screens
bundle=com.crctdd.ensemble.preview
python3 - "$app" "$bundle" <<'PY'
import plistlib,sys
with open(sys.argv[1]+"/Info.plist","wb") as out:
    plistlib.dump(dict(CFBundleIdentifier=sys.argv[2],CFBundleExecutable="Preview",
      CFBundleName="Preview",CFBundleVersion="1",CFBundleShortVersionString="1.0",
      CFBundlePackageType="APPL",MinimumOSVersion="16.0",UIDeviceFamily=[1],
      CFBundleDevelopmentRegion="zh-Hans",UILaunchScreen={}),out)
PY
cp Design/Brands/*.png public/logos/*.png "$app"
cp -R Design/Localization/*.lproj "$app"
cp Design/AppIcon/Ensemble-v1-1024.png "$app/Ensemble.png"
xcrun swiftc -parse-as-library -whole-module-optimization -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
  -target "$(uname -m)-apple-ios16.0-simulator" src-tauri/plugins/account-session/ios/Sources/Ensemble*.swift \
  scripts/ios-preview/Preview.swift -o "$app/Preview"
codesign -s - -f "$app"
wait "$boot"
xcrun simctl install "$device" "$app"
marker="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents/ready"
for page in empty inbox accounts tools settings chat dark english; do
  SIMCTL_CHILD_PREVIEW_PAGE=$page xcrun simctl launch --terminate-running-process "$device" "$bundle" -AppleLanguages '(zh-Hans)'
  for i in {1..25}; do
    if test -s "$marker"; then break; fi
    sleep 1
  done
  test -s "$marker"
  rm "$marker"
  xcrun simctl io "$device" screenshot "screens/$page.png"
done
xcrun simctl shutdown "$device"
