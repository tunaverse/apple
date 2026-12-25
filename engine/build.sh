#!/bin/bash
# usage: engine/build.sh [TARGET]...
# Makes what the iOS app carries, in build/ios: Engine.xcframework, all of Tuna that is C, and engine/, the folder of
# plugins and libraries that Tuna reads. TARGET is iphoneos or iphonesimulator; both by default.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD here=$PWD/engine out=$PWD/build/ios
. "$here/pins.sh"
targets=${*:-iphoneos iphonesimulator}
minimum=17.0 jobs=${JOBS:-$(sysctl -n hw.ncpu)}
# Apple's own tools before any the user has added, whose sed and cp take other options.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
# What the user's shell sets for his own Tuna and his own builds is not for this one.
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME TUNA_STORE TUNA_COMPILED CC CFLAGS CPPFLAGS LDFLAGS LIBS MAKEFLAGS MFLAGS MAKELEVEL
[ "$(uname -s) $(uname -m)" = "Darwin arm64" ] || { echo "the engine is built on a Mac with Apple silicon" >&2; exit 1; }
for tool in cmake python3 zig; do command -v $tool > /dev/null || { echo "the engine's build needs $tool" >&2; exit 1; }; done
[ -d "$(brew --prefix openssl@3 2> /dev/null)" ] || pkg-config --exists openssl || { echo "the engine's build needs OpenSSL, as brew install openssl@3 gives it" >&2; exit 1; }
mkdir -p "$out"/{done,logs,downloads}
cd "$out"
case $out in *[[:space:]]*) echo "the engine is not built in a folder with a space in its name: $out" >&2; exit 1;; esac

chez=$out/chez/tpb64l scheme=$out/chez/tpb64l/bin/tpb64l/scheme boot=$out/chez/tpb64l/boot/tpb64l
home=$out/home store=$out/home/.local/share/tuna/store
xcode=$(xcodebuild -version) sdk=$(xcrun --sdk iphoneos --show-sdk-version)

sum() { cat "$@" | shasum -a 256 | cut -c1-64; }
of() { local n; for n in "$@"; do cat "done/$n"; done; }
failed() { echo "$1: failed; the end of build/ios/logs/$1.log:" >&2; tail -30 "logs/$1.log" >&2; exit 1; }

# step NAME INPUT...: calls the function NAME, or for NAME@TARGET the function with TARGET, unless it is done already with
# the same text and the same inputs. File times cannot say so: a fresh clone and a cache restored by CI have new ones.
step() {
  local name=$1 function=${1%@*} target= began=$SECONDS made; shift
  case $name in *@*) target=${name#*@};; esac
  made=$({ declare -f "$function"; printf '%s\n' "$@"; } | sum)
  if [ "$(cat "done/$name" 2> /dev/null)" = "$made" ]; then return; fi
  rm -f "done/$name"
  echo "$name: begun"
  # Not joined with ||, inside which bash goes on after a command that fails.
  set +e
  ( set -euo pipefail; "$function" $target ) > "logs/$name.log" 2>&1
  local status=$?
  set -e
  [ $status = 0 ] || failed "$name"
  echo "$made" > "done/$name"
  echo "$name: $((SECONDS - began)) s"
  worked=1
}

unpack() { # unpack FOLDER URL SHA256
  local file=downloads/$3.tar.gz
  if ! echo "$3  $file" | shasum -a 256 -c - > /dev/null 2>&1; then
    curl -fsSL --retry 3 "$2" -o "$file"
    echo "$3  $file" | shasum -a 256 -c -
  fi
  rm -rf "$1" "$1.new"; mkdir -p "$1.new"
  tar xzf "$file" -C "$1.new" --strip-components 1
  mv "$1.new" "$1"
}

checkout() { # checkout FOLDER URL COMMIT
  [ -d "$1/.git" ] || git init -q "$1"
  # An interrupted build leaves its locks.
  rm -f "$1"/.git/*.lock
  git -C "$1" fetch -q --depth 1 "$2" "$3"
  git -C "$1" checkout -q --force "$3"
  git -C "$1" clean -qfdx
}

target() { # target TARGET: how C is compiled for it
  sdkroot=$(xcrun --sdk "$1" --show-sdk-path)
  case $1 in
    iphoneos) triple=arm64-apple-ios$minimum;;
    iphonesimulator) triple=arm64-apple-ios$minimum-simulator;;
    *) echo "no such target: $1"; return 1;;
  esac
  cc="$(xcrun --find clang) -target $triple -isysroot $sdkroot"
  mkdir -p "$1/include"
}

compile() { # compile FOLDER FLAGS FILE...: one object for each file
  local folder=$1 flags=$2; shift 2
  rm -rf "$folder"; mkdir -p "$folder"
  printf '%s\n' "$@" | nice -n 19 xargs -P "$jobs" -n 1 sh -c "$cc -O2 $flags -c \$0 -o $folder/\$(basename \$0 .c).o"
}

archive() { rm -f "$1"; xcrun libtool -static -no_warning_for_no_symbols -o "$@"; }

# The folder of a library in the store, at the commit the carried plugins name.
library() { echo "$store/libraries/$1/$(ls "carried/libraries-cache/$1")"; }

# Chez for this Mac as portable bytecode, the machine type the phone runs: it compiles Tuna and turns bytecode into C.
chez() {
  unpack chez "$CHEZ_URL" "$CHEZ_SHA256"
  cd chez
  patch -p1 < "$here/chez-10.4.1.patch"
  ./configure --pb --disable-curses --disable-x11 CC=/usr/bin/cc
  nice -n 19 make bootquick XM=tpb64l
  ./configure --as-is --force --disable-curses --disable-x11 --enable-libffi -m=tpb64l --os=tarm64osx CC=/usr/bin/cc \
    CFLAGS="-O2 -arch arm64 -I$(xcrun --sdk macosx --show-sdk-path)/usr/include/ffi"
  nice -n 19 make kernel
  ln -sf ../../lz4/lib/liblz4.a ../../zlib/libz.a "$boot/"
  [ "$(echo '(display (machine-type))' | "$scheme" -q)" = tpb64l ]
}

# libgit2 without SSH, its own zlib or a test suite, installed into PREFIX; the zlib it calls is the one Chez is linked with.
libgit2_cmake() { # libgit2_cmake FOLDER PREFIX [OPTION]...
  local folder=$1 prefix=$2; shift 2
  rm -rf "$folder"
  cmake -S libgit2 -B "$folder" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_INSTALL_LIBDIR=lib \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTS=OFF -DBUILD_CLI=OFF -DUSE_SSH=OFF -DUSE_REGEX=builtin -DUSE_HTTP_PARSER=builtin \
    -DUSE_COMPRESSION=zlib -DUSE_AUTH_NTLM=OFF -DUSE_AUTH_NEGOTIATE=OFF -DUSE_I18N=OFF "$@"
  nice -n 19 cmake --build "$folder" -j "$jobs"
  cmake --install "$folder"
}

libgit2_source() { checkout libgit2 "$LIBGIT2_URL" "$LIBGIT2_COMMIT"; }

# For the Tuna that runs on this Mac to build the app's, which fetches with libgit2 as the app does.
libgit2_host() { libgit2_cmake host/libgit2 "$out/host/prefix" -DCMAKE_OSX_ARCHITECTURES=arm64; }

# The app's OpenSSL does the TLS, and iOS judges the certificates, those the user installed too.
libgit2() {
  target "$1"
  local prefix=$out/$1/prefix
  libgit2_cmake "$1/libgit2" "$prefix" $(cmake_options "$sdkroot") -DUSE_HTTPS=openssl-sectrust -DCMAKE_FIND_ROOT_PATH="$prefix" \
    -DOPENSSL_ROOT_DIR="$prefix" -DOPENSSL_INCLUDE_DIR="$prefix/include" -DOPENSSL_SSL_LIBRARY="$prefix/lib/libssl.a" \
    -DOPENSSL_CRYPTO_LIBRARY="$prefix/lib/libcrypto.a"
}

tuna() {
  checkout kernel "$KERNEL_URL" "$KERNEL_COMMIT"
  git -C kernel submodule update -q --init --depth 1
  nice -n 19 make -C kernel exe SCHEME="$scheme" CHEZ_DIR="$boot" MACHINE=tpb64l SYSTEM_LIBRARIES='-lffi -liconv -lm' CC=/usr/bin/cc \
    LIBGIT2_CFLAGS="-I$out/host/prefix/include" \
    LIBGIT2_LIBRARIES="$out/host/prefix/lib/libgit2.a -framework Security -framework CoreFoundation -liconv"
}

plugins() {
  checkout plugins "$PLUGINS_URL" "$PLUGINS_COMMIT"
}

install() { (cd "$home" && HOME=$home nice -n 19 "$1" --install < /dev/null) 2>&1 | tee install.log; ! grep '^! ' install.log; }

# Which plugins the first init.ss reaches, one a line. ansi-colors and file-watch are carried besides: their libraries'
# C is in the app, and no user's init.ss can have it built on a phone.
reached() {
  rm -rf "$home/.config" "$home/.cache"; mkdir -p "$home/.config/tuna"
  # A script's first line says it is Tuna code, so the source goes after it.
  sed -e '1!d' "$root/iOS/init.ss" > "$home/.config/tuna/init.ss"
  { echo "(source plugins (local \"$out/plugins\"))"; sed 1d "$root/iOS/init.ss"; printf '(use-plugin %s)\n' ansi-colors file-watch; } \
    >> "$home/.config/tuna/init.ss"
  install "$out/kernel/build/bin/tuna"
  ls -d "$home"/.cache/tuna/compiled/*/*/local/*/ | sed -E 's|.*/local/(.*)/$|\1|; s|-[0-9a-f]{16}$||' | sort -u > reached.new
  mv reached.new reached.txt; cat reached.txt
}

# Those plugins beside the program and compiled as its own, with their libraries: carried/.
carried() {
  local p l compiled
  git -C plugins submodule status | awk '{print $2}' | while read -r l; do
    p=${l#plugins/}; ! grep -qx "${p%%/*}" reached.txt || git -C plugins submodule update -q --init --depth 1 "$l"
  done
  rm -rf carried; cp -Rp kernel/build/bin carried; rm -rf carried/plugins-cache carried/plugins/*/tests
  for p in $(cat reached.txt); do rsync -a --exclude tests --exclude .git --exclude .github plugins/plugins/$p carried/plugins/; done
  # Of these two repositories a plugin reads the icons.
  for l in codicons/src/codicons/vscode-codicons/src/icons material-icons/src/material-icons/vscode-material-icon-theme/icons; do
    p=$(echo $l | cut -d/ -f1-4); rm -rf carried/plugins/$p; mkdir -p carried/plugins/$l
    cp -Rp plugins/plugins/$l/. carried/plugins/$l/; cp plugins/plugins/$p/LICENSE* carried/plugins/$p/
  done
  rm -rf "$home/.config" "$home/.cache"; mkdir -p "$home/.config/tuna"
  { echo '#!tuna'
    (cd carried/plugins && find */src -name '*.sls') |
      sed -e '/^start\//d' -e '/^plugins\//d' -e 's|^[^/]*/src/||' -e 's|\.sls$||' -e 's|/| |g' -e 's|.*|(import (&))|'
  } > "$home/.config/tuna/init.ss"
  install "$out/carried/tuna"
  mkdir -p carried/{plugins-cache,libraries,libraries-cache}
  for compiled in "$home"/.cache/tuna/compiled/*/*; do
    cp -Rp "$compiled/program/plugins-cache/." carried/plugins-cache/; cp -Rp "$compiled/libraries/." carried/libraries-cache/
  done
  # The C of a library is in the app, and what was built of it for this Mac must not be.
  for l in $(cd carried/libraries-cache && ls -d */*); do
    mkdir -p "carried/libraries/$l"
    rsync -am --exclude .git --exclude .github --exclude vendor --exclude tests --exclude bench --exclude deps --exclude cmake \
      --exclude '*.[cho]' --exclude '*.so' --exclude '*.dylib' --exclude layout --exclude 'zig-*' --exclude /build/ghostty "$store/libraries/$l/" "carried/libraries/$l/"
  done
  starts_compiling_nothing
  du -sh carried/*
}

# The first init.ss with each LINE after its first, which says it is Tuna code.
init_with() {
  sed -e '1!d' "$root/iOS/init.ss"
  [ $# = 0 ] || printf '%s\n' "$@"
  sed 1d "$root/iOS/init.ss"
}

# A start of the first init.ss with the folder only read, as in the app: what is compiled there would be on the phone too.
starts_compiling_nothing() { # starts_compiling_nothing [LINE]...
  local trial=$out/trial status=0
  rm -rf "$trial"; mkdir -p "$trial/.config/tuna"
  init_with "$@" > "$trial/.config/tuna/init.ss"
  chmod -R a-w carried
  HOME=$trial carried/tuna --install < /dev/null > "$trial/said" 2>&1 || status=$?
  chmod -R u+w carried
  cat "$trial/said"
  if [ $status != 0 ] || grep -q '^! ' "$trial/said"; then return 1; fi
  if find "$trial/.cache" -name '*.so' 2> /dev/null | grep .; then echo "these are compiled again by a start"; return 1; fi
  if grep -E '(Fetching|Updating) ' "$trial/said"; then echo "a first start needs the network for these"; return 1; fi
  rm -rf "$trial"
}

# The clones that a source naming the plugins at the commit the app was built from needs, their submodules' too: a first
# start copies them into the store and needs no network. Tuna makes them as it installs from that source, with the
# program that carries the libraries, so no library is cloned.
seeds() {
  local line="(source plugins (git \"${PLUGINS_URL%.git}\") (commit \"$PLUGINS_COMMIT\"))" clone
  rm -rf "$home/.config" "$home/.cache" seed-store; mkdir -p "$home/.config/tuna"
  init_with "$line" > "$home/.config/tuna/init.ss"
  (export TUNA_STORE=$out/seed-store; install "$out/carried/tuna")
  rm -rf carried/repositories
  (cd seed-store/repositories && find . -type d -name '*.git' -prune) | while read -r clone; do
    mkdir -p "carried/repositories/$clone"
    cp -Rp "seed-store/repositories/$clone/." "carried/repositories/$clone/"
  done
  rm -rf seed-store
  starts_compiling_nothing "$line"
  du -sh carried/repositories
}

# Turns the bytecode of Chez, Tuna and the carried plugins into C, which calls none: converted/*.c, the boot files that name
# its pieces in boot/, and engine/, the folder in the app.
converted() {
  # Without the framework no app builds, so none gets this folder with the C of an older one.
  rm -rf converted boot engine work Engine.xcframework; mkdir -p converted boot work
  cp -Rp carried engine; rm -f engine/tuna; cp -Rp kernel work/kernel
  (cd engine && find plugins-cache libraries-cache -name '*.so' | sort) | sed 's/.*/"&"/' > work/objects
  SCHEME=$scheme CHEZ_DIR=$boot nice -n 19 "$scheme" -q --optimize-level 2 --script "$here/convert.ss"
  rm -rf work
}

chez_c() {
  target "$1"
  local folder=../chez file files=
  cd "$1"
  local flags="-w -DPORTABLE_BYTECODE -DDISABLE_CURSES -DHAVE_UNISTD_H -Iinclude -I$boot -I$chez/c -I$out/chez/c -I$chez/zlib -I$chez/lz4/lib"
  for file in "$chez"/c/*.o; do file=$(basename "$file" .o); [ "$file" = main ] || files="$files $out/chez/c/$file.c"; done
  compile chez "$flags" $files
  compile zlib "$flags" "$out"/chez/zlib/{adler32,compress,crc32,deflate,gzclose,gzlib,gzread,gzwrite,infback,inffast,inflate,inftrees,trees,uncompr,zutil}.c
  compile lz4 "$flags" "$out"/chez/lz4/lib/{lz4,lz4frame,lz4hc,xxhash}.c
  archive libchez.a chez/*.o zlib/*.o lz4/*.o
}

libffi() {
  target "$1"; unpack "$1/libffi" "$LIBFFI_URL" "$LIBFFI_SHA256"
  cd "$1/libffi"
  ./configure --host=aarch64-apple-darwin --disable-shared --disable-docs CC="$cc" CFLAGS=-O2
  nice -n 19 make -j"$jobs"
  cp aarch64-apple-darwin/.libs/libffi.a ../; cp aarch64-apple-darwin/include/ffi*.h ../include/
}

openssl() {
  target "$1"; unpack "$1/openssl" "$OPENSSL_URL" "$OPENSSL_SHA256"
  local prefix=$out/$1/prefix name version
  case $1 in
    iphoneos) name=ios64-xcrun version=-mios-version-min=$minimum;;
    iphonesimulator) name=iossimulator-arm64-xcrun version=-mios-simulator-version-min=$minimum;;
  esac
  cd "$1/openssl"
  ./Configure $name no-shared no-tests no-apps no-docs no-module no-async no-dso --prefix="$prefix" --libdir=lib $version
  nice -n 19 make -j"$jobs" build_libs; make install_dev
}

# How the libraries' own builds make their C for the target.
cmake_options() {
  echo "-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=$1 -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=$minimum -DCMAKE_MACOSX_BUNDLE=OFF"
}

h2o() {
  target "$1"
  local prefix=$out/$1/prefix
  rm -rf "$1/h2o"
  nice -n 19 make -C "$(library chez-h2o)" static STATIC="$out/$1/h2o" CC=/usr/bin/cc CFLAGS= \
    STATIC_CMAKE_OPTIONS="$(cmake_options "$1") -DWITH_BROTLI=OFF -DWITH_ZSTD=OFF -DOPENSSL_ROOT_DIR=$prefix -DCMAKE_FIND_ROOT_PATH=$prefix \
      -DOPENSSL_INCLUDE_DIR=$prefix/include -DOPENSSL_SSL_LIBRARY=$prefix/lib/libssl.a -DOPENSSL_CRYPTO_LIBRARY=$prefix/lib/libcrypto.a"
  cp "$1/h2o/libh2o-evloop.a" "$1/libh2o.a"
}

pcre2() {
  target "$1"; unpack "$1/pcre2-source" "$PCRE2_URL" "$PCRE2_SHA256"
  rm -rf "$1/pcre2"
  nice -n 19 make -C "$(library chez-pcre2)" static STATIC="$out/$1/pcre2" PCRE2_SOURCE="$out/$1/pcre2-source" CC=/usr/bin/cc CFLAGS= \
    CMAKE_OPTIONS="$(cmake_options "$1")"
  cp "$1/pcre2/libpcre2-8.a" "$1/libpcre2.a"
}

process() {
  target "$1"; rm -rf "$1/process"
  make -C "$(library chez-process)" static SYSTEM=ios STATIC="$out/$1/process" CC="$cc" CFLAGS=-O2
  cp "$1/process/libchez-process.a" "$1/"
}

md4c() {
  target "$1"; rm -rf "$1/md4c"
  make -C "$(library chez-md4c)" static STATIC="$out/$1/md4c" CC="$cc" CFLAGS=-O2
  cp "$1/md4c/libchez-md4c.a" "$1/"
}

ghostty() {
  target "$1"
  nice -n 19 make -C "$(library chez-libghostty)" static STATIC="$out/$1/ghostty" \
    STATIC_ZIG_OPTIONS="-Dtarget=aarch64-ios.${triple#arm64-apple-ios} -j$jobs"
  cp "$1/ghostty/libghostty-vt.a" "$1/"
}

file_notify() {
  target "$1"; rm -rf "$1/file-notify"
  make -C "$(library chez-file-notify)" static SYSTEM=ios STATIC="$out/$1/file-notify" CC="$cc" CFLAGS=-O2
  cp "$1/file-notify/libchez-file-notify.a" "$1/"
}

converted_c() { target "$1"; compile "$1/converted" "-w -DPORTABLE_BYTECODE -I$1/include -I$boot -I$chez/c -I$out/chez/c" converted/*.c; }

archives() {
  target "$1"
  (cd boot && $cc -c -I. ../kernel/boot/embed.S -o "$out/$1/boot.o")
  compile "$1/tuna" "-Wall -I$1/include -I$boot -I$1/prefix/include" kernel/boot/tuna.c kernel/plugins/plugins/git-libgit2.c
  archive "$1/libEngine.a" "$1"/{boot.o,tuna/tuna.o,tuna/git-libgit2.o} "$1"/converted/*.o "$1"/lib{chez,ffi,h2o,pcre2,chez-process,chez-md4c,ghostty-vt,chez-file-notify}.a "$1"/prefix/lib/*.a
  # Some of it names debug information that is not there, of which dsymutil warns.
  xcrun strip -S "$1/libEngine.a"
}

# Every C name the carried Scheme calls: those of our archives, which the linker must keep, and the system's.
names() { python3 "$here/names.py" "$1"; }

framework() {
  local t arguments=
  rm -rf Engine.xcframework headers; mkdir headers
  cp kernel/boot/tuna.h "$here/converted.h" "$here/module.modulemap" headers/
  for t in $targets; do arguments="$arguments -library $t/libEngine.a -headers headers"; done
  xcodebuild -create-xcframework $arguments -output Engine.xcframework
}

worked=
step chez "$CHEZ_SHA256" "$(sum "$here/chez-10.4.1.patch")" "$(xcrun --sdk macosx --show-sdk-version)"
step libgit2_source "$LIBGIT2_COMMIT"
step libgit2_host "$(of libgit2_source)" "$xcode"
step tuna "$KERNEL_COMMIT" "$(of chez libgit2_host)"
step plugins "$PLUGINS_COMMIT"
step reached "$(sum "$root/iOS/init.ss")" "$(of tuna plugins)"
step carried "$(of reached)"
step seeds "$PLUGINS_COMMIT" "$(sum "$root/iOS/init.ss")" "$(of carried)"
step converted "$(of seeds)" "$(sum "$here/convert.ss")"
grep numbers logs/converted.log | tail -1
for t in $targets; do
  step libffi@$t "$LIBFFI_SHA256" "$xcode" "$sdk"
  step openssl@$t "$OPENSSL_SHA256" "$xcode" "$sdk"
  step libgit2@$t "$(of libgit2_source openssl@$t)" "$xcode" "$sdk"
  step pcre2@$t "$PCRE2_SHA256" "$(library chez-pcre2)" "$xcode" "$sdk"
  step chez_c@$t "$(of chez libffi@$t)"
  step h2o@$t "$(library chez-h2o)" "$(of openssl@$t)"
  step process@$t "$(library chez-process)" "$xcode" "$sdk"
  step md4c@$t "$(library chez-md4c)" "$xcode" "$sdk"
  step ghostty@$t "$(library chez-libghostty)" "$(zig version)" "$xcode" "$sdk"
  step file_notify@$t "$(library chez-file-notify)" "$xcode" "$sdk"
  step converted_c@$t "$(of converted chez_c@$t)"
  step archives@$t "$(of converted_c@$t h2o@$t pcre2@$t process@$t md4c@$t ghostty@$t file_notify@$t libgit2@$t)"
  step names@$t "$(of archives@$t)" "$(sum "$here/names.py")"
done
step framework "$(for t in $targets; do of names@$t; done)" "$(sum "$here/converted.h" "$here/module.modulemap")"
[ -n "$worked" ] || echo "build/ios is up to date"
