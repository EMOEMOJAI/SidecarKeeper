#!/usr/bin/env bash
set -euo pipefail

mode="${1:-run}"
app_name="SidecarKeeper Menu"
executable="SidecarKeeperMenu"
bundle_id="fr.farheinheigt.sidecarkeeper-menu"
root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dist_dir="$root_dir/dist"
app_bundle="$dist_dir/$app_name.app"
installed="/Applications/$app_name.app"
installed_binary="$installed/Contents/MacOS/$executable"

case "$mode" in
  --login-status|--unregister-login) exec "$installed_binary" "$mode" ;;
  run|--verify|--debug|--logs|--telemetry|--install) ;;
  *)
    echo "Usage : $0 [--install|--login-status|--unregister-login|--verify|--debug|--logs|--telemetry]" >&2
    exit 2
    ;;
esac

cd "$root_dir"
configuration=debug
if [[ "$mode" == --install ]]; then configuration=release; fi
swift build --configuration "$configuration"
binary="$(swift build --configuration "$configuration" --show-bin-path)/$executable"

mkdir -p "$dist_dir"
build_dir="$(mktemp -d "$dist_dir/.bundle.XXXXXX")"
trap 'rm -rf "$build_dir"' EXIT
staged="$build_dir/$app_name.app"
mkdir -p "$staged/Contents/MacOS"
install -m 755 "$binary" "$staged/Contents/MacOS/$executable"

cat > "$staged/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$executable</string>
  <key>CFBundleIdentifier</key>
  <string>$bundle_id</string>
  <key>CFBundleName</key>
  <string>$app_name</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.3.1</string>
  <key>CFBundleVersion</key>
  <string>10</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>LSMultipleInstancesProhibited</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

/usr/bin/plutil -lint "$staged/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$staged"
/usr/bin/codesign --verify --strict "$staged"

if [[ "$mode" == --install && -e "$installed" ]]; then
  existing_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$installed/Contents/Info.plist")"
  if [[ "$existing_id" != "$bundle_id" ]]; then
    echo "Une autre app occupe $installed" >&2
    exit 1
  fi
fi

if /usr/bin/pkill -u "$(/usr/bin/id -u)" -x "$executable"; then
  for attempt in {1..20}; do
    if ! /usr/bin/pgrep -u "$(/usr/bin/id -u)" -x "$executable" >/dev/null; then break; fi
    sleep 0.1
  done
fi

rm -rf "$app_bundle"
mv "$staged" "$app_bundle"

if [[ "$mode" == --install ]]; then
  /usr/bin/ditto "$app_bundle" "$installed"
  /usr/bin/codesign --verify --strict "$installed"
  /usr/bin/open -n "$installed"
  "$installed_binary" --register-login
  exit
fi

/usr/bin/open -n "$app_bundle"
case "$mode" in
  --verify)
    for attempt in {1..20}; do
      if /usr/bin/pgrep -u "$(/usr/bin/id -u)" -x "$executable"; then exit 0; fi
      sleep 0.1
    done
    exit 1
    ;;
  --debug) exec lldb -n "$executable" ;;
  --logs|--telemetry)
    exec /usr/bin/log stream --info --style compact --predicate "subsystem == \"$bundle_id\""
    ;;
esac
