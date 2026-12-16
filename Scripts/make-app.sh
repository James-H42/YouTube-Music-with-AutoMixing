#!/bin/zsh
# Builds a release binary and assembles build/Metrolist+.app (no Xcode required).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release 2>&1 | grep -E "error|Build complete" || true
BINARY=".build/release/Metrolist"
[[ -x "$BINARY" ]] || { echo "Build failed"; exit 1; }

APP="build/Metrolist+.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/Metrolist+"

# The icon is Resources/AppIcon.icon (an Icon Composer document). Its compiled forms,
# Resources/Assets.car (Liquid Glass: light, dark, clear and tinted) and Resources/AppIcon.icns
# (older systems and Finder previews), are checked in, so building needs no full Xcode. After
# changing the icon, recompile them with:
#   xcrun actool Resources/AppIcon.icon --compile <out> --platform macosx \
#     --minimum-deployment-target 26.0 --app-icon AppIcon --output-partial-info-plist <out>/info.plist
if [[ -f Resources/AppIcon.icns && -f Resources/Assets.car ]]; then
  cp Resources/AppIcon.icns Resources/Assets.car "$APP/Contents/Resources/"
else
  echo "warning: Resources/AppIcon.icns or Assets.car missing; using the plain icon"
  # Resources/AppIcon-source.png is the finished icon at 1024 px (rendered from AppIcon.icon).
  mkdir -p build/AppIcon.iconset
  for size in 16 32 128 256 512; do
    sips -z $size $size Resources/AppIcon-source.png --out "build/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Resources/AppIcon-source.png --out "build/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns || echo "warning: icon generation failed"
  [[ -f build/AppIcon.icns ]] && cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
# AutoMix's beat model (Beat This!, MIT licence), its front-end constants and its licence notice,
# so the app keeps it when it is moved out of the repository.
mkdir -p "$APP/Contents/Resources/Models"
cp -R Models/BeatThis.mlpackage Models/BeatThis-window.f32 Models/BeatThis-mel.f32 Models/BeatThis.json Models/BeatThis-LICENSE.txt "$APP/Contents/Resources/Models/"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Metrolist+</string>
  <key>CFBundleDisplayName</key><string>Metrolist+</string>
  <key>CFBundleIdentifier</key><string>app.metrolist.mac.automix</string>
  <key>CFBundleExecutable</key><string>Metrolist+</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>3.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSLocalNetworkUsageDescription</key><string>Lets a paired Android phone find and control Metrolist+ on your Wi-Fi when you switch on Device Connect.</string>
  <key>NSBonjourServices</key><array><string>_metrolist-connect._tcp</string></array>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSHumanReadableCopyright</key><string>Unofficial macOS client for YouTube Music, with AutoMix. Inspired by Metrolist and not affiliated with it. GPL-3.0.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "warning: ad-hoc signing failed"
echo "Built $APP"
