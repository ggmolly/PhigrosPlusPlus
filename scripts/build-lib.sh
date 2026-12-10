#!/usr/bin/env bash
# usage: build-lib.sh <apks folder | ios:<version>>, builds the library (lua, the il2cpp bridge, dobby and the bundle)
# with the tools of shell.nix (make runs this): build/libphigrospp.so with the android ndk for the game of a folder of
# apks, build/libphigrospp.dylib with clang and the ios sdk for a version of the ios game, without any of its files
set -euo pipefail
GAME=${1:?usage: build-lib.sh <apks folder | ios:<version>>}
MOD=$(dirname "$(dirname "$(realpath "$0")")")
SRC=$MOD/phigrospp
LUA=$MOD/vendor/lua # github.com/lua/lua at v5.4.7
DOBBY=$MOD/vendor/dobby # github.com/jmpews/Dobby at b0176de574, later commits don't build
NACL=$MOD/vendor/tweetnacl # tweetnacl.cr.yp.to 20140427
OPUS=$MOD/vendor/opus # github.com/xiph/opus at v1.6.1, the linker drops all but the decoder
TINF=$MOD/vendor/tinf # github.com/jibsen/tinf at v1.2.1, inflates the bundle
OGG=$MOD/vendor/ogg # github.com/xiph/ogg at v1.3.6, the pages tremor reads its packets from
# gitlab.xiph.org/xiph/tremor at 820fb3237e (it has no releases), from github.com/libsdl-org/tremor since xiph's gitlab
# is often down. decodes ogg vorbis with integers, at half the size of libvorbis
TREMOR=$MOD/vendor/tremor
# github.com/ggmolly/coo: the code shared with phigros.tools (charts, replays, rules, fan charts, the editor), in zig
COO=$MOD/vendor/coo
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
  PLATFORM=ios LIB=libphigrospp.dylib OWN=("$SRC/ios.c" "$SRC/metal.c" -I"$GLSLANG" -I"$CROSS")
  # ios has no system(), so lua's os.execute says no shell (lua's own option, the vendored code stays as it is)
  CC=(clang -target "$TARGET" -isysroot "$SDK" '-Dl_system(cmd)=((cmd) == NULL ? 0 : -1)')
  CMAKE=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_SYSTEM_PROCESSOR=arm64 -DCMAKE_OSX_SYSROOT="$SDK"
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DCMAKE_C_COMPILER=clang
    -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_C_COMPILER_TARGET="$TARGET" -DCMAKE_CXX_COMPILER_TARGET="$TARGET"
    -DCMAKE_ASM_COMPILER_TARGET="$TARGET" -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY)
  RESOLVER=ON # dobby's code patcher looks up a function of the system with it
  # nothing is exported: dyld runs the constructor, the rest is found through it
  LINK=(-fuse-ld=lld -install_name @executable_path/Frameworks/$LIB -framework AudioToolbox -framework CoreFoundation
    -framework UIKit -lobjc -lc++ -flto -Wl,-dead_strip -Wl,-exported_symbols_list,/dev/null)
  GAME=${GAME#ios:}
  ZIG=aarch64-ios.15.0 INCLUDE=$SDK/usr/include SYS_INCLUDE=$SDK/usr/include CRT=$SDK/usr/lib DARWIN=$SDK
else
  NDK=${ANDROID_NDK:?run it in the nix shell of shell.nix}
  PLATFORM=android LIB=libphigrospp.so OWN=("$SRC/android.c" "$SRC/gles.c")
  # android's sys/types.h doesn't say the byte order tremor's misc.h takes from it (the vendored code stays as it is)
  CC=("$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android24-clang" -DBYTE_ORDER=1234
    -DLITTLE_ENDIAN=1234)
  CMAKE=(-DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" -DANDROID_ABI=arm64-v8a
    -DANDROID_PLATFORM=android-24)
  RESOLVER=OFF
  LINK=(-l:libc++_static.a -l:libc++abi.a -llog -lmediandk -ldl -lEGL -lGLESv3 -Wl,--gc-sections -Wl,--exclude-libs,ALL
    -Wl,-z,max-page-size=16384 -Wl,--build-id=none)
  GAME=$(aapt2 dump badging "$GAME/base.apk" | sed -n "s/^package:.* versionName='\([^']*\)'.*/\1/p")
  SYSROOT=$NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot
  ZIG=aarch64-linux-android.24 INCLUDE=$SYSROOT/usr/include SYS_INCLUDE=$SYSROOT/usr/include/aarch64-linux-android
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

# zig has no libc for these targets: libc.txt points it at the ndk's or the sdk's
mkdir -p "$OUT/coo-$PLATFORM"
printf 'include_dir=%s\nsys_include_dir=%s\ncrt_dir=%s\ncc_dir=%s\nmsvc_lib_dir=\nkernel32_lib_dir=\ndarwin_sdk_dir=%s\n' \
  "$INCLUDE" "$SYS_INCLUDE" "$CRT" "$CRT" "$DARWIN" > "$OUT/coo-$PLATFORM/libc.txt"
(cd "$COO" && zig build lib -Dtarget=$ZIG -Dlibc-file="$OUT/coo-$PLATFORM/libc.txt" -Dlua-include="$LUA" \
  --prefix "$OUT/coo-$PLATFORM")
LIBS+=("$OUT/coo-$PLATFORM/lib/libcoo.a")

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

sources=()
for file in "$LUA"/*.c "$OPUS"/src/*.c "$OPUS"/celt/*.c "$OPUS"/silk/*.c "$OGG"/src/*.c "$TREMOR"/*.c; do
  case $(basename "$file") in
    lua.c | ltests.c | onelua.c | *_demo.c | *_compare.c | *_example.c) ;;
    *) sources+=("$file") ;;
  esac
done

# -ffile-prefix-map keeps the folder it's built in out of the lib (tinf's asserts name their file). the last two
# warnings are tremor's: its tables are const twice and it takes abs() of a long
"${CC[@]}" -shared -fPIC -O2 -std=gnu11 -fvisibility=hidden -Wall -Wno-unused-function -ffile-prefix-map="$MOD"=. \
  -Wno-duplicate-decl-specifier -Wno-absolute-value -ffunction-sections -fdata-sections \
  -DTHUNKS=1024 -DLUA_USE_POSIX -DOPUS_BUILD -DOPUS_EXPORT= -DUSE_ALLOCA -DHAVE_LRINTF -DHAVE_LRINT -DLUA_USE_DLOPEN -DNATIVE="$(cat "$SRC/NATIVE")" -DGAME="\"$GAME\"" \
  -I"$LUA" -I"$DOBBY/include" -I"$NACL" -I"$TINF/src" -I"$OPUS/include" -I"$OPUS/celt" -I"$OPUS/silk" -I"$OPUS/silk/float" -I"$OGG/include" -I"$TREMOR" -I"$OUT" \
  "${sources[@]}" "$TINF/src/tinflate.c" "$SRC/phigrospp.c" "${OWN[@]}" "$SRC/sync.c" "$SRC/bundle.c" "$SRC/media.c" "$SRC/gif.c" "$SRC/effects.c" \
  "$SRC/thunks.S" "${LIBS[@]}" -o "$OUT/${LIB/./.sym.}" -lm "${LINK[@]}"
# the symbols stay in build/libphigrospp.sym.*, for make profile to name its functions
llvm-strip --strip-all -o "$OUT/$LIB" "$OUT/${LIB/./.sym.}"
echo "built: $OUT/$LIB ($(stat -c %s "$OUT/$LIB") bytes)"
