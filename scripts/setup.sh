#!/bin/bash
# Gets what the Xcode project needs but git doesn't keep: Python for iOS (from python.org)
# and AnyDrop's Python packages. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."

PYTHON_VERSION=3.15.3
PYTHON_SHA256=0b397be1701f9a82169a0105fb726ec094b42cf0c8e8e53a0a23eb459481278e

if [ ! -f Python.xcframework/.anydrop-"$PYTHON_SHA256" ]; then
  work=$(mktemp -d)
  curl -fsSL -o "$work/python.tar.gz" \
    "https://www.python.org/ftp/python/$PYTHON_VERSION/python-$PYTHON_VERSION-iOS-XCframework.tar.gz"
  printf '%s  %s\n' "$PYTHON_SHA256" "$work/python.tar.gz" | shasum -a 256 -c -
  tar -xzf "$work/python.tar.gz" -C "$work"
  touch "$work/Python.xcframework/.anydrop-$PYTHON_SHA256"
  if [ -d Python.xcframework ]; then mv Python.xcframework "$work/previous"; fi
  mv "$work/Python.xcframework" .
  rm -rf "$work"
fi
# CPython's own test suite is 170 of the app's 280 MB, and AnyDrop never runs it.
find Python.xcframework -type d -path "*/lib/python${PYTHON_VERSION%.*}/test" -prune -exec rm -rf {} +

find Python.xcframework -type d -name idle_test -prune -exec rm -rf {} +
# Drop CPython's compiled test extensions before install_python wraps each one as a signed framework.
find Python.xcframework -type f -path '*/lib-dynload/*' \
  \( -name '_test*.so' -o -name '_xxtest*.so' -o -name '_ctypes_test.*.so' -o -name 'xxlimited*.so' -o -name 'xxsubtype.*.so' \) -delete

# The unused XZ codec in this PSF distribution predates several liblzma security fixes.
find Python.xcframework -type f -path '*/lib-dynload/_lzma.*.so' -delete

# Pure-Python packages, the same for device and simulator. A venv keeps pip off the system Python.
venv=$(mktemp -d)
python3 -m venv "$venv"
for platform in iphoneos iphonesimulator; do
  rm -rf "app_packages.$platform"
  "$venv/bin/pip" --isolated install --index-url https://pypi.org/simple --require-hashes --quiet --disable-pip-version-check --no-deps --no-compile --only-binary=:all: \
    --python-version 3.15 --target "app_packages.$platform" -r scripts/requirements-ios.txt
  "$venv/bin/python" scripts/prepare-extractors.py "app_packages.$platform"
  rm -rf "app_packages.$platform/certifi/tests" "app_packages.$platform/bin" "app_packages.$platform/share"
done
rm -rf "$venv"
echo "Ready: run 'xcodegen generate', then open AnyDrop.xcodeproj"
