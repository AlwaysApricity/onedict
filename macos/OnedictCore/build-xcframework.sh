#!/usr/bin/env bash
# Build onedict-core into an XCFramework the macOS app links against, and
# (re)generate the Swift bindings. Produces a universal (arm64 + x86_64) static
# library so nothing extra needs to ship at runtime.
#
# Usage:  ./build-xcframework.sh [--release]
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CORE_DIR="$HERE/../../core"

# Pin the Rust objects to the app's minimum macOS version so the linker doesn't
# warn about a version mismatch. Keep in sync with Package.swift `platforms`.
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"
OUT_DIR="$HERE"
GEN_DIR="$HERE/generated"
BUILD_DIR="$HERE/.build"

PROFILE="debug"
CARGO_FLAGS=(--features "ffi net" -p onedict-core)
if [[ "${1:-}" == "--release" ]]; then
  PROFILE="release"
  CARGO_FLAGS+=(--release)
fi

# rustup is optional: a Homebrew `rust` install has no rustup and only the host
# target's std. Add the Apple targets only when rustup exists; otherwise build
# whatever the toolchain can, so a stale framework never silently survives.
if command -v rustup >/dev/null 2>&1; then
  echo "==> Ensuring Rust targets are installed"
  rustup target add aarch64-apple-darwin x86_64-apple-darwin >/dev/null || true
else
  echo "==> rustup not found — building for the host target only"
fi

echo "==> Building onedict-core ($PROFILE)"
SLICES=()
for T in aarch64-apple-darwin x86_64-apple-darwin; do
  if ( cd "$CORE_DIR" && cargo build "${CARGO_FLAGS[@]}" --target "$T" ) 2>/dev/null; then
    SLICES+=("$CORE_DIR/target/$T/$PROFILE/libonedict_core.a")
    echo "    ✓ $T"
  else
    echo "    · skip $T (std unavailable in this toolchain)"
  fi
done
# Fall back to a plain host build if neither explicit target could compile.
if [[ ${#SLICES[@]} -eq 0 ]]; then
  ( cd "$CORE_DIR" && cargo build "${CARGO_FLAGS[@]}" )
  SLICES+=("$CORE_DIR/target/$PROFILE/libonedict_core.a")
  echo "    ✓ host ($(rustc -vV | awk '/host:/{print $2}'))"
fi

echo "==> Creating static library from ${#SLICES[@]} slice(s)"
mkdir -p "$BUILD_DIR"
lipo -create "${SLICES[@]}" -output "$BUILD_DIR/libonedict_core.a"
LIB_FOR_BINDGEN="${SLICES[0]}"

echo "==> Generating Swift bindings"
rm -rf "$GEN_DIR" && mkdir -p "$GEN_DIR"
( cd "$CORE_DIR" && cargo run "${CARGO_FLAGS[@]}" --bin uniffi-bindgen -- \
    generate --library "$LIB_FOR_BINDGEN" --language swift --out-dir "$GEN_DIR" )

# The app target compiles its OWN copy of the Swift bindings — keep it in sync,
# otherwise a new FFI method silently links against stale bindings (build error
# "has no member …"). This is the single source of truth going forward.
APP_GEN="$HERE/../Onedict/Sources/Onedict/Generated"
if [[ -d "$APP_GEN" ]]; then
  cp "$GEN_DIR/onedict_core.swift" "$APP_GEN/onedict_core.swift"
  echo "    ↳ synced bindings into app target ($APP_GEN)"
fi

# XCFramework wants the modulemap named `module.modulemap` beside the headers.
echo "==> Assembling headers for the XCFramework"
HEADERS="$BUILD_DIR/headers"
rm -rf "$HEADERS" && mkdir -p "$HEADERS"
cp "$GEN_DIR/onedict_coreFFI.h" "$HEADERS/"
cp "$GEN_DIR/onedict_coreFFI.modulemap" "$HEADERS/module.modulemap"

echo "==> Building OnedictCore.xcframework"
rm -rf "$OUT_DIR/OnedictCore.xcframework"
xcodebuild -create-xcframework \
  -library "$BUILD_DIR/libonedict_core.a" -headers "$HEADERS" \
  -output "$OUT_DIR/OnedictCore.xcframework"

echo "==> Done."
echo "    XCFramework: $OUT_DIR/OnedictCore.xcframework"
echo "    Swift API:   $GEN_DIR/onedict_core.swift  (add to the app target)"
