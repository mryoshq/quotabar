#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/QuotaBar.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

INSTALL_APP=0
INSTALL_SYSTEM_APPLICATIONS=0
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL_APP=1 ;;
    --install-applications) INSTALL_SYSTEM_APPLICATIONS=1 ;;
  esac
done

echo "Building QuotaBarApp and quotabar-cli (release)..."
cd "$ROOT_DIR"
# shellcheck disable=SC2086
swift build -c release ${SWIFT_BUILD_EXTRA_FLAGS:-}

# shellcheck disable=SC2086
BIN_DIR="$(swift build -c release ${SWIFT_BUILD_EXTRA_FLAGS:-} --show-bin-path)"
APP_BIN="$BIN_DIR/QuotaBarApp"
CLI_BIN="$BIN_DIR/quotabar-cli"

if [ ! -x "$APP_BIN" ]; then
  echo "Error: compiled QuotaBarApp not found at $APP_BIN" >&2
  exit 1
fi

echo "Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$APP_BIN" "$MACOS_DIR/QuotaBarApp"
if [ -x "$CLI_BIN" ]; then
  cp "$CLI_BIN" "$MACOS_DIR/quotabar-cli"
fi

if [ -f "$ROOT_DIR/assets/brand/QuotaBar.icns" ]; then
  cp "$ROOT_DIR/assets/brand/QuotaBar.icns" "$RESOURCES_DIR/QuotaBar.icns"
fi
if [ -d "$ROOT_DIR/Sources/QuotaBarApp/Resources" ]; then
  cp "$ROOT_DIR/Sources/QuotaBarApp/Resources/"*.png "$RESOURCES_DIR/" 2>/dev/null || true
fi
if [ -d "$BIN_DIR/QuotaBar_QuotaBarApp.bundle" ]; then
  cp -R "$BIN_DIR/QuotaBar_QuotaBarApp.bundle" "$RESOURCES_DIR/"
fi

cat > "$CONTENTS_DIR/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>QuotaBarApp</string>
    <key>CFBundleIconFile</key>
    <string>QuotaBar</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.quotabar</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>QuotaBar</string>
    <key>CFBundleDisplayName</key>
    <string>QuotaBar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${QUOTABAR_VERSION:-1.2.0}</string>
    <key>CFBundleVersion</key>
    <string>${QUOTABAR_BUILD:-4}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

if command -v codesign >/dev/null 2>&1; then
  if [ -n "${QUOTABAR_SIGN_IDENTITY:-}" ]; then
    SIGN_ID="$QUOTABAR_SIGN_IDENTITY"
  elif security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"QuotaBar Local Signing"'; then
    SIGN_ID="QuotaBar Local Signing"
  elif security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"Klean Local Signing"'; then
    SIGN_ID="Klean Local Signing"
  else
    SIGN_ID="-"
  fi
  echo "Applying code signature (${SIGN_ID})..."
  codesign --force --deep --sign "$SIGN_ID" "$APP_BUNDLE"
fi

echo "Built bundle: $APP_BUNDLE"

if [ "$INSTALL_APP" -eq 1 ]; then
  DEST="$HOME/Applications/QuotaBar.app"
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  cp -R "$APP_BUNDLE" "$DEST"
  echo "Installed to: $DEST"
fi

if [ "$INSTALL_SYSTEM_APPLICATIONS" -eq 1 ]; then
  DEST="/Applications/QuotaBar.app"
  osascript -e 'tell application "QuotaBar" to quit' >/dev/null 2>&1 || true
  sleep 0.6
  rm -rf "$DEST"
  cp -R "$APP_BUNDLE" "$DEST"
  xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
  rm -rf "$APP_BUNDLE"
  touch "$DEST"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" >/dev/null 2>&1 || true
  echo "Installed to: $DEST (cleaned build duplicate from dist/)"
fi
