#!/bin/zsh
# Builds "ezmac Power Locker.app" into ~/Applications. Re-run after editing PowerLocker.swift.
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Applications/ezmac Power Locker.app"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

mkdir -p "$BUILD/ezmac Power Locker.app/Contents/MacOS" "$BUILD/ezmac Power Locker.app/Contents/Resources"
B="$BUILD/ezmac Power Locker.app/Contents"

swiftc -O "$SRC/PowerLocker.swift" -o "$B/MacOS/PowerLocker"

swift "$SRC/make-icon.swift" "$BUILD/AppIcon.iconset"
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$B/Resources/AppIcon.icns"

cat > "$B/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>ezmac Power Locker</string>
  <key>CFBundleDisplayName</key><string>ezmac Power Locker</string>
  <key>CFBundleIdentifier</key><string>local.ezmac.powerlocker</string>
  <key>CFBundleExecutable</key><string>PowerLocker</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Copyright © 2026 Eric Zaworski. MIT License. Free and open source.</string>
</dict>
</plist>
EOF

codesign --force --sign - "$BUILD/ezmac Power Locker.app"

mkdir -p "$HOME/Applications"
pkill -x PowerLocker 2>/dev/null && sleep 1 || true
rm -rf "$APP"
mv "$BUILD/ezmac Power Locker.app" "$APP"
echo "Built: $APP"
