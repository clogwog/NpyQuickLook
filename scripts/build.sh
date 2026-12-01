#!/bin/bash
# Build NpyQuickLook.app (host app + Quick Look preview extension) without an Xcode project.
#   scripts/build.sh            -> build/NpyQuickLook.app
#   scripts/build.sh install    -> also copy to ~/Applications and register with Quick Look
#   scripts/build.sh zip        -> also write build/NpyQuickLook.zip for a GitHub release
set -euo pipefail
cd "$(dirname "$0")/.."

BUILD=build
APP=$BUILD/NpyQuickLook.app
APPEX=$APP/Contents/PlugIns/NpyPreview.appex
SDK=$(xcrun --show-sdk-path --sdk macosx)
ARCHS=(arm64 x86_64)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APPEX/Contents/MacOS" "$BUILD/obj"

for arch in "${ARCHS[@]}"; do
  xcrun swiftc -O -sdk "$SDK" -target "$arch-apple-macos12.0" \
    -module-name NpyPreview -parse-as-library -application-extension \
    Sources/NpyCore/*.swift Extension/PreviewProvider.swift \
    -framework QuickLookUI -Xlinker -e -Xlinker _NSExtensionMain \
    -o "$BUILD/obj/NpyPreview-$arch"
  xcrun swiftc -O -sdk "$SDK" -target "$arch-apple-macos12.0" \
    -module-name NpyQuickLook App/main.swift \
    -o "$BUILD/obj/NpyQuickLook-$arch"
done
lipo -create "${ARCHS[@]/#/$BUILD/obj/NpyPreview-}" -output "$APPEX/Contents/MacOS/NpyPreview"
lipo -create "${ARCHS[@]/#/$BUILD/obj/NpyQuickLook-}" -output "$APP/Contents/MacOS/NpyQuickLook"

cp Extension/Info.plist "$APPEX/Contents/Info.plist"
cp App/Info.plist "$APP/Contents/Info.plist"

# Ad-hoc signing ("Sign to Run Locally"); the extension must be sandboxed.
codesign --force --sign - --entitlements Extension/NpyPreview.entitlements "$APPEX"
codesign --force --sign - "$APP"
echo "built $APP"

if [[ "${1:-}" == "zip" ]]; then
  rm -f "$BUILD/NpyQuickLook.zip"
  ditto -c -k --keepParent "$APP" "$BUILD/NpyQuickLook.zip"
  echo "wrote $BUILD/NpyQuickLook.zip"
fi

if [[ "${1:-}" == "install" ]]; then
  DEST="$HOME/Applications/NpyQuickLook.app"
  mkdir -p "$HOME/Applications"
  pluginkit -r "$DEST/Contents/PlugIns/NpyPreview.appex" 2>/dev/null || true
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R "$DEST"
  pluginkit -a "$DEST/Contents/PlugIns/NpyPreview.appex"
  # pkd drops extensions whose host app has never been launched, so launch it once.
  open "$DEST"
  sleep 2
  pluginkit -e use -i io.github.clogwog.npyquicklook.preview
  qlmanage -r >/dev/null 2>&1
  qlmanage -r cache >/dev/null 2>&1
  echo "installed $DEST"
  pluginkit -m -v -i io.github.clogwog.npyquicklook.preview
fi
