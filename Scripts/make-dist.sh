#!/bin/zsh
# Builds dist/Metrolist+.app as a release build, plus a zip of it.
#
#   Scripts/make-dist.sh [version]              Apple silicon only (default)
#   Scripts/make-dist.sh [version] --universal  also include an Intel slice
#
# The default is Apple silicon only because macOS 28 no longer opens Intel code: an app
# carrying an x86_64 slice triggers the "will not open in macOS 28" warning whenever that
# slice is run. Intel Macs stop at macOS 26, so --universal is only for sharing with them.
set -euo pipefail
cd "$(dirname "$0")/.."

UNIVERSAL=false
VERSION="3.0"
for argument in "$@"; do
  if [[ "$argument" == "--universal" ]]; then UNIVERSAL=true; else VERSION="$argument"; fi
done

if $UNIVERSAL; then
  swift build -c release --arch arm64 --arch x86_64 2>&1 | grep -E "error:|Build complete" || true
  BINARY=".build/out/Products/Release/Metrolist"
else
  swift build -c release --arch arm64 2>&1 | grep -E "error:|Build complete" || true
  BINARY="$(swift build -c release --arch arm64 --show-bin-path)/Metrolist"
fi
[[ -x "$BINARY" ]] || { echo "Release build failed"; exit 1; }

mkdir -p build dist
# The icon is Resources/AppIcon.icon (an Icon Composer document). Its compiled forms,
# Resources/Assets.car (Liquid Glass: light, dark, clear and tinted) and Resources/AppIcon.icns
# (older systems and Finder previews; its 512 and 1024 px sizes are added from AppIcon-source.png,
# because actool writes only up to 256 px), are checked in, so building needs no full Xcode. After
# changing the icon, recompile them with:
#   xcrun actool Resources/AppIcon.icon --compile <out> --platform macosx \
#     --minimum-deployment-target 26.0 --app-icon AppIcon --output-partial-info-plist <out>/info.plist
if [[ ! -f Resources/AppIcon.icns || ! -f Resources/Assets.car ]]; then
  echo "warning: Resources/AppIcon.icns or Assets.car missing; using the plain icon"
  # Resources/AppIcon-source.png is the finished icon at 1024 px (rendered from AppIcon.icon).
  mkdir -p build/AppIcon.iconset
  for size in 16 32 128 256 512; do
    sips -z $size $size Resources/AppIcon-source.png --out "build/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Resources/AppIcon-source.png --out "build/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi

# The app is named Metrolist+. Its bundle identifier, data folder and keychain items keep the
# names they had, so an installed copy keeps its library and settings.
APP="dist/Metrolist+.app"
[[ -d "$APP" ]] && mv "$APP" "dist/.Metrolist+-previous-$(date +%s).app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/Metrolist+"
strip -x "$APP/Contents/MacOS/Metrolist+" 2>/dev/null || true
if [[ -f Resources/AppIcon.icns && -f Resources/Assets.car ]]; then
  cp Resources/AppIcon.icns Resources/Assets.car "$APP/Contents/Resources/"
else
  cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
cp LICENSE "$APP/Contents/Resources/LICENSE" 2>/dev/null || true
# AutoMix's beat model (Beat This!, MIT licence) and its front-end constants. Without them the
# app falls back to its built-in beat tracker.
if [[ -d Models/BeatThis.mlpackage ]]; then
  mkdir -p "$APP/Contents/Resources/Models"
  cp -R Models/BeatThis.mlpackage Models/BeatThis-window.f32 Models/BeatThis-mel.f32 Models/BeatThis.json Models/BeatThis-LICENSE.txt "$APP/Contents/Resources/Models/"
else
  echo "warning: Models/BeatThis.mlpackage missing; AutoMix will use its built-in beat tracker"
fi
# The stem model (HT-Demucs, MIT licence, about 200 MB, not in git: make it with
# Tools/ml/convert_demucs.py Models). Without it, transitions don't use stems.
if [[ -d Models/HTDemucs.mlpackage ]]; then
  mkdir -p "$APP/Contents/Resources/Models"
  cp -R Models/HTDemucs.mlpackage "$APP/Contents/Resources/Models/"
  [[ -f Models/HTDemucs-LICENSE.txt ]] && cp Models/HTDemucs-LICENSE.txt "$APP/Contents/Resources/Models/"
else
  echo "warning: Models/HTDemucs.mlpackage missing; transitions will not use stems"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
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
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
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

if ! $UNIVERSAL && [[ "$(lipo -archs "$APP/Contents/MacOS/Metrolist+")" != "arm64" ]]; then
  echo "error: expected an arm64-only binary"; exit 1
fi
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP" && echo "Signature OK (ad-hoc)"
ditto -c -k --norsrc --noextattr --keepParent "$APP" "dist/Metrolist+.zip"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Metrolist+")) and dist/Metrolist+.zip"
