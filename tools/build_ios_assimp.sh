#!/usr/bin/env bash
set -euo pipefail

sdk=${1:-iphoneos}
case "$sdk" in
  iphoneos) arch=arm64 ;;
  iphonesimulator) arch=${IOS_SIMULATOR_ARCHS:-arm64;x86_64} ;;
  *) echo "Use iphoneos or iphonesimulator." >&2; exit 1 ;;
esac

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
source_version=fb375dd8c0a032106a2122815fb18dffe0283721 # Assimp 6.0.2
curl --fail --silent --show-error --location --retry 3 \
  "https://codeload.github.com/assimp/assimp/tar.gz/$source_version" |
  tar -xz -C "$work"
install_path="$root/ios/Flutter/Native/$sdk"
cmake -S "$work/assimp-$source_version" -B "$work/build" \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$(xcrun --sdk "$sdk" --show-sdk-path)" \
  -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$install_path" \
  -DBUILD_SHARED_LIBS=OFF -DASSIMP_BUILD_ZLIB=OFF -DASSIMP_BUILD_TESTS=OFF \
  -DASSIMP_BUILD_ASSIMP_TOOLS=OFF -DASSIMP_BUILD_SAMPLES=OFF \
  -DASSIMP_WARNINGS_AS_ERRORS=OFF -DASSIMP_BUILD_ALL_IMPORTERS_BY_DEFAULT=OFF \
  -DASSIMP_BUILD_OBJ_IMPORTER=ON -DASSIMP_BUILD_FBX_IMPORTER=ON \
  -DASSIMP_BUILD_STL_IMPORTER=ON -DASSIMP_BUILD_PLY_IMPORTER=ON \
  -DASSIMP_BUILD_COLLADA_IMPORTER=ON -DASSIMP_BUILD_3DS_IMPORTER=ON \
  -DASSIMP_BUILD_BLEND_IMPORTER=ON -DASSIMP_BUILD_GLTF_IMPORTER=ON \
  -DASSIMP_BUILD_ALL_EXPORTERS_BY_DEFAULT=OFF -DASSIMP_BUILD_GLTF_EXPORTER=ON
cmake --build "$work/build" --config Release --parallel "$(sysctl -n hw.ncpu)"
cmake --install "$work/build" --config Release
cp "$work/assimp-$source_version/LICENSE" "$install_path/ASSIMP-LICENSE.txt"
