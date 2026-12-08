#!/bin/bash
# Gets what the Xcode project needs but git doesn't keep: Python for iOS (from python.org)
# and AnyDrop's Python packages. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."

PYTHON_VERSION=3.15.2
PACKAGES=(yt-dlp==2026.12.6 certifi==2026.11.20)

if [ ! -d Python.xcframework ]; then
  work=$(mktemp -d)
  curl -fsSL -o "$work/python.tar.gz" \
    "https://www.python.org/ftp/python/$PYTHON_VERSION/python-$PYTHON_VERSION-iOS-XCframework.tar.gz"
  shasum -a 256 "$work/python.tar.gz"
  tar -xzf "$work/python.tar.gz" -C "$work"
  mv "$work/Python.xcframework" .
  rm -rf "$work"
fi
# CPython's own test suite is 170 of the app's 280 MB, and AnyDrop never runs it.
find Python.xcframework -type d -path "*/lib/python${PYTHON_VERSION%.*}/test" -prune -exec rm -rf {} +

# Pure-Python packages, the same for device and simulator. A venv keeps pip off the system Python.
venv=$(mktemp -d)
python3 -m venv "$venv"
for platform in iphoneos iphonesimulator; do
  rm -rf "app_packages.$platform"
  "$venv/bin/pip" install --quiet --disable-pip-version-check --no-deps --only-binary=:all: \
    --python-version 3.15 --target "app_packages.$platform" "${PACKAGES[@]}"
  rm -rf "app_packages.$platform/bin" "app_packages.$platform/share"
done
rm -rf "$venv"
echo "Ready: run 'xcodegen generate', then open AnyDrop.xcodeproj"
