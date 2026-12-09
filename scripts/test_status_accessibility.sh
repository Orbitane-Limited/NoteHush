#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

python3 scripts/check_runner_storage.py
python3 scripts/check_ui_automation.py
mkdir -p build/status-accessibility

toolchain="$(xcodebuild -version | sed -n '1p')"
if [[ "$toolchain" != "Xcode 26.6" ]]; then
  echo "Expected Xcode 26.6; found $toolchain" >&2
  exit 1
fi

architecture="$(uname -m)"
derived_data="build/StatusAccessibilityDerivedData"
test_app="$derived_data/Build/Products/DebugUITesting/NoteHush.app"
xcodebuild -project NoteHush.xcodeproj -scheme NoteHush -configuration DebugUITesting \
  -destination "platform=macOS,arch=$architecture" -derivedDataPath "$derived_data" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build-for-testing \
  2>&1 | tee build/status-accessibility/build.log

codesign --force --sign - --entitlements Config/NoteHush.entitlements "$test_app"
python3 scripts/verify_test_app.py "$test_app"
python3 scripts/check_runner_storage.py
python3 scripts/check_ui_automation.py

result_bundle="build/status-accessibility/StatusAccessibility-$(uuidgen).xcresult"
xcodebuild -project NoteHush.xcodeproj -scheme NoteHush -configuration DebugUITesting \
  -destination "platform=macOS,arch=$architecture" -derivedDataPath "$derived_data" \
  -resultBundlePath "$result_bundle" -parallel-testing-enabled NO \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 30 \
  -maximum-test-execution-time-allowance 60 \
  -only-testing:NoteHushUITests/EditingTests/testNativeFindReplaceUnicodeCaseAndIndependentUndo \
  -only-testing:NoteHushUITests/EditingTests/testGoToLineStatusAndQuitWithSheetOpenPreserveDraft \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual test-without-building \
  2>&1 | tee build/status-accessibility/tests.log
python3 scripts/verify_test_app.py "$test_app"
