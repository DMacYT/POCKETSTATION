#!/usr/bin/env bash
set -euo pipefail

# iPSX2 App Store interpreter lineage. Pin a reviewed upstream revision so CI
# never silently switches to a different CPU backend.
IPSX2_REPOSITORY="https://github.com/otti83/iPSX2.git"
IPSX2_REVISION="f6354b417efc7e48f6e51586d48e3c61749b5e7d"
SOURCE_DIR="$PWD/build/ipsx2-nojit-source"
BUILD_DIR="$PWD/build/ps2-nojit"

rm -rf "$SOURCE_DIR" "$BUILD_DIR"
mkdir -p build
git init "$SOURCE_DIR"
git -C "$SOURCE_DIR" remote add origin "$IPSX2_REPOSITORY"
git -C "$SOURCE_DIR" fetch --depth 1 origin "$IPSX2_REVISION"
git -C "$SOURCE_DIR" checkout --detach FETCH_HEAD

ACTUAL_REVISION="$(git -C "$SOURCE_DIR" rev-parse HEAD)"
if [[ "$ACTUAL_REVISION" != "$IPSX2_REVISION" ]]; then
  echo "Unexpected upstream revision: $ACTUAL_REVISION"
  exit 1
fi

# This builds the PCSX2 engine library only, not the upstream iPSX2 app.
# The upstream App Store configuration uses IV2/interpreter modes and removes
# JIT from the UI. The library is not linked into POCKETSTATION until its
# Objective-C++ bridge and runtime lifecycle have been adapted and tested.
cmake -S "$SOURCE_DIR/src/cpp" -B "$BUILD_DIR" -G Ninja \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 \
  -DIPSX2_IOS_DEPLOYMENT_TARGET=18.0 \
  -DiPSX2_REAL_DEVICE=ON \
  -DUSE_VULKAN=OFF \
  -DLTO_PCSX2_CORE=OFF \
  -DENABLE_TESTS=OFF \
  -DENABLE_GSRUNNER=OFF \
  -DCMAKE_BUILD_TYPE=Release

cmake --build "$BUILD_DIR" --target PCSX2 --parallel 3

LIBRARY="$(find "$BUILD_DIR" -type f -name 'libPCSX2.a' -print -quit)"
if [[ -z "$LIBRARY" || ! -s "$LIBRARY" ]]; then
  echo "PCSX2 static library was not produced."
  find "$BUILD_DIR" -maxdepth 5 -type f \( -name '*.a' -o -name '*.dylib' \) -print
  exit 1
fi

lipo "$LIBRARY" -verify_arch arm64
mkdir -p "$PWD/build/ps2-nojit"
if [[ "$LIBRARY" != "$PWD/build/ps2-nojit/libPCSX2.a" ]]; then
  cp "$LIBRARY" "$PWD/build/ps2-nojit/libPCSX2.a"
fi
printf '%s\n' "$ACTUAL_REVISION" > "$PWD/build/ps2-nojit/UPSTREAM-REVISION.txt"
cat > "$PWD/build/ps2-nojit/BUILD-CONFIG.txt" <<'CONFIG'
Target: iOS device / arm64
Upstream: otti83/iPSX2
CPU execution policy: interpreter/IV2 only at runtime; JIT must remain disabled
Renderer: Vulkan disabled; upstream iOS Metal path to be integrated separately
Deployment target: iOS 18.0 (matches upstream iPSX2 requirement)
Artifact: PCSX2 engine static library only; not yet linked into POCKETSTATION
CONFIG

file "$PWD/build/ps2-nojit/libPCSX2.a"
echo "PS2 engine library built. This is a compile milestone, not proof of game boot."
