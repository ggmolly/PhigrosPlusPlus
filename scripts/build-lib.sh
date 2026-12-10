#!/usr/bin/env bash
# usage: build-lib.sh <apks folder | ios:<version>>, builds the library (build.zig) with the tools of shell.nix (make
# runs this): build/libphigrospp.so against the android ndk for the game of a folder of apks, build/libphigrospp.dylib
# against the ios sdk for a version of the ios game, without any of its files. OLD=<names> builds those ported files
# from their .c (build.zig's -Dold)
set -euo pipefail
GAME=${1:?usage: build-lib.sh <apks folder | ios:<version>>}
MOD=$(dirname "$(dirname "$(realpath "$0")")")
SRC=$MOD/phigrospp
DOBBY=$MOD/vendor/dobby # github.com/jmpews/Dobby at b0176de574, later commits don't build
# github.com/KhronosGroup/glslang and SPIRV-Cross at vulkan-sdk-1.4.363.0: metal takes no GLSL, on ios they make it MSL
GLSLANG=$MOD/vendor/glslang
CROSS=$MOD/vendor/spirv-cross
OUT=$MOD/build
mkdir -p "$OUT/ogg"
# the integer types libogg's configure would write, its os_types.h asks for them on android
cat > "$OUT/ogg/config_types.h" <<'TYPES'
#include <stdint.h>
typedef int16_t ogg_int16_t;
typedef uint16_t ogg_uint16_t;
typedef int32_t ogg_int32_t;
typedef uint32_t ogg_uint32_t;
typedef int64_t ogg_int64_t;
typedef uint64_t ogg_uint64_t;
TYPES

if [[ $GAME == ios:* ]]; then
  SDK=${IOS_SDK:?run it in the nix shell of shell.nix}
  TARGET=arm64-apple-ios15.0
  PLATFORM=ios LIB=libphigrospp.dylib CC=(clang -target "$TARGET" -isysroot "$SDK")
  CMAKE=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_SYSTEM_PROCESSOR=arm64 -DCMAKE_OSX_SYSROOT="$SDK"
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DCMAKE_C_COMPILER=clang
    -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_C_COMPILER_TARGET="$TARGET" -DCMAKE_CXX_COMPILER_TARGET="$TARGET"
    -DCMAKE_ASM_COMPILER_TARGET="$TARGET" -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY)
  RESOLVER=ON # dobby's code patcher looks up a function of the system with it
  GAME=${GAME#ios:}
  ZIG=(-Dtarget=aarch64-ios.15.0) INCLUDE=$SDK/usr/include SYS_INCLUDE=$SDK/usr/include CRT=$SDK/usr/lib DARWIN=$SDK
else
  NDK=${ANDROID_NDK:?run it in the nix shell of shell.nix}
  SYSROOT=$NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot
  PLATFORM=android LIB=libphigrospp.so CC=("$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android24-clang")
  CMAKE=(-DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" -DANDROID_ABI=arm64-v8a
    -DANDROID_PLATFORM=android-24)
  RESOLVER=OFF
  GAME=$(aapt2 dump badging "$GAME/base.apk" | sed -n "s/^package:.* versionName='\([^']*\)'.*/\1/p")
  # the cpu the ndk's clang builds for: cortex-a53's erratum avoided and atomics that use lse where the cpu has it
  ZIG=(-Dtarget=aarch64-linux-android.24 -Dcpu=generic+fix_cortex_a53_835769+outline_atomics)
  INCLUDE=$SYSROOT/usr/include SYS_INCLUDE=$SYSROOT/usr/include/aarch64-linux-android
  CRT=$SYSROOT/usr/lib/aarch64-linux-android/24 DARWIN=
fi

# a vendored cmake project built once per platform in build/<name>-<platform>: its source, the library it makes, its
# targets, then its own flags
vendored() {
  local name=$1 source=$2 lib=$3 targets=$4
  shift 4
  if [ ! -f "$OUT/$name-$PLATFORM/$lib" ]; then
    cmake -S "$source" -B "$OUT/$name-$PLATFORM" -G Ninja -DCMAKE_POLICY_VERSION_MINIMUM=3.5 "${CMAKE[@]}" "$@" >/dev/null
    cmake --build "$OUT/$name-$PLATFORM" --target $targets >/dev/null
  fi
  LIBS+=("$OUT/$name-$PLATFORM/$lib")
}
LIBS=()
vendored dobby "$DOBBY" libdobby.a dobby_static -DCMAKE_BUILD_TYPE=Release -DDOBBY_DEBUG=OFF \
  -DPlugin.SymbolResolver=$RESOLVER
if [ $PLATFORM = ios ]; then
  SMALL=(-DCMAKE_BUILD_TYPE=MinSizeRel "-DCMAKE_CXX_FLAGS=-ffunction-sections -fdata-sections -flto -ffile-prefix-map=$MOD=.")
  vendored glslang "$GLSLANG" glslang/libglslang.a "glslang glslang-default-resource-limits" "${SMALL[@]}" \
    -DENABLE_HLSL=OFF -DENABLE_OPT=OFF -DENABLE_GLSLANG_BINARIES=OFF -DGLSLANG_TESTS=OFF -DBUILD_EXTERNAL=OFF \
    -DENABLE_PCH=OFF -DGLSLANG_ENABLE_INSTALL=OFF
  LIBS+=("$OUT/glslang-$PLATFORM/glslang/libglslang-default-resource-limits.a")
  vendored spirv-cross "$CROSS" libspirv-cross-c.a spirv-cross-c "${SMALL[@]}" -DSPIRV_CROSS_SHARED=OFF \
    -DSPIRV_CROSS_CLI=OFF -DSPIRV_CROSS_ENABLE_TESTS=OFF -DSPIRV_CROSS_ENABLE_HLSL=OFF -DSPIRV_CROSS_ENABLE_CPP=OFF \
    -DSPIRV_CROSS_ENABLE_REFLECT=OFF -DSPIRV_CROSS_ENABLE_UTIL=OFF -DSPIRV_CROSS_SKIP_INSTALL=ON
  LIBS+=("$OUT"/spirv-cross-$PLATFORM/libspirv-cross-{msl,glsl,core}.a)
fi

# downloaded bundles only run on the game they list, so the one this library ships with must be listed
grep -qx "$PLATFORM:$GAME" "$SRC/GAMES" || { echo "add $PLATFORM:$GAME to phigrospp/GAMES" >&2; exit 1; }

"$MOD/scripts/bundle.sh"
node -e '
  const fs = require("fs");
  const [bundle, key] = process.argv.slice(1);
  const bytes = (data) => [...data].join(",");
  process.stdout.write(`static const char builtin[] = {${bytes(fs.readFileSync(bundle))},0};\n`);
  process.stdout.write(`static const unsigned char release_key[] = {${bytes(Buffer.from(fs.readFileSync(key, "ascii").trim(), "hex"))}};\n`);
' "$OUT/phigrospp.bundle" "$SRC/release.pub" > "$OUT/bundle.h"

# zig has no libc for these targets: libc.txt points it at the ndk's or the sdk's
printf 'include_dir=%s\nsys_include_dir=%s\ncrt_dir=%s\ncc_dir=%s\nmsvc_lib_dir=\nkernel32_lib_dir=\ndarwin_sdk_dir=%s\n' \
  "$INCLUDE" "$SYS_INCLUDE" "$CRT" "$CRT" "$DARWIN" > "$OUT/libc-$PLATFORM.txt"
(cd "$MOD" && zig build "${ZIG[@]}" -Dlibc-file="$OUT/libc-$PLATFORM.txt" "${CC[@]/#/-Dcc=}" "${LIBS[@]/#/-Dlib=}" \
  -Dgame="$GAME" -Dnative="$(cat "$SRC/NATIVE")" ${OLD:+-Dold=$OLD} --cache-dir "$OUT/zig-cache" --prefix "$OUT/zig-$PLATFORM")
# the symbols stay in build/libphigrospp.sym.*, for make profile to name its functions
cp "$OUT/zig-$PLATFORM/lib/$LIB" "$OUT/${LIB/./.sym.}"
llvm-strip --strip-all -o "$OUT/$LIB" "$OUT/${LIB/./.sym.}"
echo "built: $OUT/$LIB ($(stat -c %s "$OUT/$LIB") bytes)"
