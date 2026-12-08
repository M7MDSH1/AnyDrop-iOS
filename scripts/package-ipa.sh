#!/bin/bash
# Checks that a device build of AnyDrop.app has everything it needs, then packs it into an
# unsigned .ipa. Sideloading tools (Sideloadly, AltStore, SideStore) sign it with your Apple ID.
# Usage: scripts/package-ipa.sh path/to/AnyDrop.app out/AnyDrop-unsigned.ipa
set -euo pipefail
app=$1
mkdir -p "$(dirname "$2")"
ipa="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"

fail() { echo "::error::$*"; exit 1; }
info() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Info.plist"; }
need() { [ -e "$app/$1" ] || fail "missing in the app: $1"; }

[ "$(info DTPlatformName)" = iphoneos ] || fail "not an iPhone build"
lipo -archs "$app/AnyDrop" | grep -qw arm64 || fail "AnyDrop is not built for arm64"
need Frameworks/Python.framework/Python
need python/lib/python3.15/os.py
need app/anydrop_engine.py
need app_packages/yt_dlp/__init__.py
need app_packages/certifi/cacert.pem
need PlugIns/AnyDropShare.appex/AnyDropShare
need ar.lproj/Localizable.strings
need Assets.car
[ "$(info CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName)" = AppIcon ] || fail "the app has no icon"
[ ! -e "$app/python/lib/python3.15/test" ] || fail "CPython's test suite is in the app (scripts/setup.sh removes it)"
# iOS loads no loose .so files: each of Python's compiled modules must have become a framework.
loose=$(find "$app" -name '*.so' | head -5)
[ -z "$loose" ] || fail "loose .so files: $loose"
modules=$(find "$app" -name '*.fwork' | wc -l | tr -d ' ')
[ "$modules" -gt 0 ] || fail "no Python modules were turned into frameworks"
codesign --verify "$app/Frameworks/_ssl.framework" || fail "Python's modules are not signed"
echo "AnyDrop $(info CFBundleShortVersionString) ($(info CFBundleVersion)), iOS $(info MinimumOSVersion) or later," \
  "$modules Python modules"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/Payload"
cp -Rp "$app" "$work/Payload/"
rm -f "$ipa"
(cd "$work" && zip -qry "$ipa" Payload)
ls -lh "$ipa"
