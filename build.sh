#!/bin/bash
# Build Demo Better.app with Swift Package Manager + Command Line Tools (no Xcode).
#
#   ./build.sh                     build the app bundle into build/
#   ./build.sh --install           build, then copy it to /Applications
#   ./build.sh --reset-permissions forget the Camera / Microphone / Screen Recording grants first
#
# Signing reuses the persistent self-signed identity "Notetaker Local Signing" so macOS keeps
# the permission grants across rebuilds. Falls back to ad-hoc (with a warning) if it is missing.
set -euo pipefail
cd "$(dirname "$0")"

EXEC_NAME="DemoBetter"
DISPLAY_NAME="Demo Better"
BUNDLE_ID="com.chriscordon.demobetter"
BUILD_DIR="build"
APP_DIR="${BUILD_DIR}/${DISPLAY_NAME}.app"
IDENTITY="Notetaker Local Signing"

DO_INSTALL=false
DO_RESET=false
for arg in "$@"; do
  case "$arg" in
    --install) DO_INSTALL=true ;;
    --reset-permissions) DO_RESET=true ;;
    *) echo "Unknown option: $arg" >&2; exit 1 ;;
  esac
done

if [ "$DO_RESET" = true ]; then
  echo "==> Resetting Camera / Microphone / Screen Recording permissions for ${BUNDLE_ID}"
  tccutil reset Camera "$BUNDLE_ID" || true
  tccutil reset Microphone "$BUNDLE_ID" || true
  tccutil reset ScreenCapture "$BUNDLE_ID" || true
fi

echo "==> Compiling (release)"
swift build -c release
BINARY="$(swift build -c release --show-bin-path)/${EXEC_NAME}"
[ -x "$BINARY" ] || { echo "Build did not produce ${BINARY}" >&2; exit 1; }

echo "==> Assembling ${APP_DIR}"
rm -rf "${APP_DIR:?}"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources"
cp "$BINARY" "${APP_DIR}/Contents/MacOS/${EXEC_NAME}"
chmod +x "${APP_DIR}/Contents/MacOS/${EXEC_NAME}"

# App icon (source art in icon/icon-art.swift).
cp Resources/AppIcon.icns "${APP_DIR}/Contents/Resources/AppIcon.icns"
cp Resources/DoBetterLogo-light.png Resources/DoBetterLogo-dark.png "${APP_DIR}/Contents/Resources/"
# Sora, the DoBetter face; the app falls back to the system font without them.
mkdir -p "${APP_DIR}/Contents/Resources/Fonts"
cp Resources/Fonts/Sora-*.ttf "${APP_DIR}/Contents/Resources/Fonts/"

cat > "${APP_DIR}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleExecutable</key>
    <string>${EXEC_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSCameraUsageDescription</key>
    <string>Demo Better shows your face in the bubble that appears in your videos.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Demo Better records your voice while you talk through your screen.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Demo Better records your screen so you can share short explainer videos.</string>
</dict>
</plist>
PLIST
printf 'APPL????' > "${APP_DIR}/Contents/PkgInfo"

if security find-identity -v -p codesigning | grep -q "$IDENTITY"; then
  echo "==> Signing with \"${IDENTITY}\""
  codesign --force --deep --sign "$IDENTITY" "$APP_DIR"
else
  echo "WARNING: identity \"${IDENTITY}\" not found; ad-hoc signing (macOS will re-ask permissions each rebuild)." >&2
  codesign --force --deep --sign - "$APP_DIR"
fi
codesign --verify --deep --strict --verbose=2 "$APP_DIR"
echo "==> Built ${APP_DIR}"

if [ "$DO_INSTALL" = true ]; then
  echo "==> Installing to /Applications/${DISPLAY_NAME}.app"
  rm -rf "/Applications/${DISPLAY_NAME}.app"
  ditto "$APP_DIR" "/Applications/${DISPLAY_NAME}.app"
  rm -rf "${APP_DIR:?}"
  echo "==> Installed /Applications/${DISPLAY_NAME}.app"
fi
