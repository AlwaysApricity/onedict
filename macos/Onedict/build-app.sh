#!/usr/bin/env bash
# Build the Onedict.app bundle: ensure the XCFramework exists, (re)generate the
# Xcode project, strip xattrs (macOS stamps com.apple.provenance, which breaks
# ad-hoc codesign), and build. Prints the resulting .app path.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

# Rebuild the XCFramework when it's missing OR any core source changed since it
# was built. The old `[[ ! -d ]]` guard silently shipped a STALE core whenever
# the framework already existed — a Rust fix would build green yet never reach
# the app. Compare core sources against the built static lib's mtime.
XCF=../OnedictCore/OnedictCore.xcframework
# `find` on a missing framework exits non-zero; with `set -e`/`pipefail` that
# aborted the whole script before the "is it missing?" check below could run.
# Only probe when the directory exists.
XCF_LIB=""
if [[ -d "$XCF" ]]; then
  XCF_LIB="$(find "$XCF" -name 'libonedict_core.a' 2>/dev/null | head -1 || true)"
fi
NEEDS_CORE=0
if [[ ! -d "$XCF" || -z "$XCF_LIB" ]]; then
  NEEDS_CORE=1
elif [[ -n "$(find ../../core/crates \( -name '*.rs' -o -name 'Cargo.toml' -o -name 'Cargo.lock' \) -newer "$XCF_LIB" -print -quit)" ]]; then
  NEEDS_CORE=1
fi
if [[ "$NEEDS_CORE" == 1 ]]; then
  echo "==> Building OnedictCore.xcframework (missing or core changed)"
  ( cd ../OnedictCore && ./build-xcframework.sh )
else
  echo "==> OnedictCore.xcframework is up to date"
fi

echo "==> Generating Xcode project"
xcodegen generate

echo "==> Stripping extended attributes"
xattr -cr . 2>/dev/null || true

echo "==> Building"
# Don't abort if codesign flakes (macOS intermittently stamps com.apple.provenance
# xattrs that make codesign reject a "sealed resource"); we self-heal below.
set +e
xcodebuild -project Onedict.xcodeproj -scheme Onedict \
  -configuration Debug -derivedDataPath .build/xcode build
BUILD_EXIT=$?
set -e

APP="$HERE/.build/xcode/Build/Products/Debug/Onedict.app"

# `project.yml` pins the upstream author's DEVELOPMENT_TEAM. On another Mac
# that team doesn't exist, so the signed build fails before producing an app.
# Fall back to an unsigned build; the block below re-signs it with whatever
# "Apple Development" identity this Mac has (or ad-hoc).
if [[ $BUILD_EXIT -ne 0 || ! -d "$APP" ]]; then
  echo "==> Signing failed (xcodebuild exit $BUILD_EXIT) — rebuilding without code signing"
  xcodebuild -project Onedict.xcodeproj -scheme Onedict \
    -configuration Debug -derivedDataPath .build/xcode \
    CODE_SIGNING_ALLOWED=NO build
fi

# Verify the signature; if it flaked, strip xattrs and re-sign directly.
if [[ -d "$APP" ]] && ! codesign -v --strict "$APP" >/dev/null 2>&1; then
  echo "==> codesign flaked — stripping xattrs and re-signing"
  xattr -cr "$APP" 2>/dev/null || true
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | grep -oE '"Apple Development: [^"]+"' | head -1 | tr -d '"')"
  codesign --force --deep --sign "${IDENTITY:--}" -o runtime "$APP"
  codesign -v --strict "$APP"
fi

echo "==> Built: $APP"
echo "    open \"$APP\"   # to launch"
