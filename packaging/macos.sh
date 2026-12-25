#!/usr/bin/env bash
# Builds SKradle.app and a .dmg from the release binary. Needs Qt's bin folder on PATH (macdeployqt).
#   packaging/macos.sh <binary> <version> <output-dir> [arch-name]
# For the drag-to-Applications window it also needs dmgbuild.
# The result is not signed with a developer certificate (macdeployqt signs ad hoc). A downloaded copy carries the
# quarantine flag: run `xattr -cr SKradle.app` once, or right-click > Open.
set -euo pipefail

binary=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")   # absolute: the steps below change directory
version=$2
out=$3
mkdir -p "$out"; out=$(cd "$out" && pwd)   # absolute: the steps below change directory
arch=${4:-macos}
root=$(cd "$(dirname "$0")/.." && pwd)

work=$(mktemp -d)
# A leftover SKradle.app shows up as a second copy in macOS's app lists.
trap 'rm -rf "${work:?}"' EXIT
app="$work/SKradle.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/skradle"
cp "$root/assets/icons/skradle.icns" "$app/Contents/Resources/skradle.icns"
# macOS 26 draws the layered icon (its ground follows the theme) from the compiled Icon Composer document. Older systems
# read the .icns inside it; without Xcode 26's actool the flat icon above stays.
icon_name_key=""
icon_out="$work/icon"; mkdir "$icon_out"
if xcrun actool "$root/assets/brand/skonstruct.icon" --compile "$icon_out" --platform macosx --minimum-deployment-target 13.0 \
    --app-icon skonstruct --output-partial-info-plist "$icon_out/info.plist" >/dev/null 2>&1 \
    && [ -f "$icon_out/Assets.car" ] && [ -f "$icon_out/skonstruct.icns" ]; then
  cp "$icon_out/Assets.car" "$app/Contents/Resources/Assets.car"
  cp "$icon_out/skonstruct.icns" "$app/Contents/Resources/skradle.icns"
  icon_name_key="<key>CFBundleIconName</key><string>skonstruct</string>"
else
  echo "warning: actool could not build skonstruct.icon (needs Xcode 26); using the flat icon" >&2
fi
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>SKradle</string>
  <key>CFBundleDisplayName</key><string>SKradle</string>
  <key>CFBundleExecutable</key><string>skradle</string>
  <key>CFBundleIdentifier</key><string>com.skradle.SKradle</string>
  <key>CFBundleIconFile</key><string>skradle</string>
  ${icon_name_key}
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${version}</string>
  <key>CFBundleVersion</key><string>${version}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
</dict>
</plist>
PLIST

# -qmldir: the QML files are compiled into the binary, but the Qt modules they import are found at run time, so
# macdeployqt reads the sources to know which ones to bundle.
# (It also warns that QtWebChannel is missing: only the WebEngine web view plugin needs that, and macOS uses the native
# one, so the unused plugin is removed.)
macdeployqt "$app" -qmldir="$root/app/qml" -qmldir="$root/app/qml-web" -always-overwrite 2>&1 | grep -v "QtWebChannel\|Cannot resolve rpath\|using QList\|no file at\|otool-classic" || true
rm -f "$app"/Contents/PlugIns/webview/libqtwebview_webengine.dylib
# The SQL driver plugins (their PostgreSQL one points at a path on Qt's build machine) are not used either.
rm -rf "$app"/Contents/PlugIns/sqldrivers
# Removing plugins after macdeployqt signed the bundle breaks its seal; sign ad hoc again so Gatekeeper sees a consistent bundle.
codesign --force --deep -s - "$app"
# macdeployqt's own exit status is not trusted above (its output is filtered): the bundle must hold Qt and the plugins.
for needed in Frameworks/QtQuick.framework Frameworks/QtQuickDialogs2.framework PlugIns/platforms/libqcocoa.dylib PlugIns/webview/libqtwebview_darwin.dylib; do
  [ -e "$app/Contents/$needed" ] || { echo "packaging/macos.sh: $needed is missing from the bundle" >&2; exit 1; }
done

# <output-dir>/SKradle-<version>-<arch>/SKradle-<version>-<arch>.dmg (the CI artifact is the zip around the folder)
pkg="$out/SKradle-${version}-${arch}"
mkdir -p "$pkg"
dmg="$pkg/SKradle-${version}-${arch}.dmg"
rm -f "$dmg"
# dmgbuild (pip install dmgbuild==2.0.0, or $DMGBUILD) makes the usual drag-to-Applications window; without it the image
# is plain (the app alone), which installs just as well.
dmgbuild=${DMGBUILD:-$(command -v dmgbuild || true)}
if [ -n "$dmgbuild" ]; then
  # the window's background: the 1x and 2x PNGs (packaging/macos/render-background.py) as one Retina TIFF; if tiffutil
  # fails, dmgbuild's plain arrow is used
  bg="$work/background.tiff"
  tiffutil -cathidpicheck "$root/packaging/macos/background.png" "$root/packaging/macos/background@2x.png" -out "$bg" 2>/dev/null \
    || rm -f "$bg"
  bg_args=(); [ -s "$bg" ] && bg_args=(-D "background=$bg")
  "$dmgbuild" -s "$root/packaging/macos/dmg-settings.py" -D "app=$app" -D "icon=$root/assets/icons/skradle.icns" "${bg_args[@]}" SKradle "$dmg" >/dev/null
else
  echo "packaging/macos.sh: dmgbuild not found, making a plain disk image" >&2
  hdiutil create -volname SKradle -srcfolder "$app" -ov -format UDZO "$dmg" >/dev/null
fi
[ -s "$dmg" ] || { echo "packaging/macos.sh: no disk image was produced" >&2; exit 1; }
echo "$dmg"
