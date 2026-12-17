#!/bin/sh
set -eu

tools_dir="$TARGET_BUILD_DIR/$WRAPPER_NAME/Contents/Helpers/android-tools"
resources_dir="$TARGET_BUILD_DIR/$WRAPPER_NAME/Contents/Resources/android-tools"
"$FLUTTER_ROOT/bin/cache/dart-sdk/bin/dart" "$PROJECT_DIR/../tool/bundle_tools.dart" macos "$tools_dir"

# Xcode's code signer expects only executable code inside Contents/Helpers.
# Keep the server payload, icons and license in Contents/Resources instead.
for platform in macos-arm64 macos-x64; do
  mkdir -p "$resources_dir/$platform"
  for resource in LICENSE ADB-NOTICE.txt scrcpy-server scrcpy.1 scrcpy.png disconnected.png; do
    mv -f "$tools_dir/$platform/$resource" "$resources_dir/$platform/$resource"
  done
  rm -rf "$resources_dir/$platform/licenses"
  mv "$tools_dir/$platform/licenses" "$resources_dir/$platform/licenses"
done

# The outer bundle is signed by Xcode after this phase.
if [ "${CODE_SIGNING_ALLOWED:-YES}" = YES ]; then
  identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
  for platform in macos-arm64 macos-x64; do
    for tool in adb scrcpy; do
      /usr/bin/codesign --force --sign "$identity" --options runtime "$tools_dir/$platform/$tool"
    done
  done
fi
