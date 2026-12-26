#!/bin/sh
# Rebuild jellyfin-ffmpeg 8.1.3-2's libavformat.so.62 with the CVE-2026-120210 fix (FFmpeg PR 25341).
# Runs inside debian:trixie. Mirrors jellyfin-ffmpeg's Dockerfile.in environment and docker-build.sh
# for the vendored libraries that libavformat links (zlib, GNU libiconv, libxml2, chromaprint).
# Inputs (read-only mounts): /in/jf.tar.gz (jellyfin-ffmpeg v8.1.3-2),
#   /in/0001-*.patch (PR 25341 fix commit 69e4e928, unchanged), /in/0002-*.patch (PR test commit 374ffedd,
#   three expectations corrected, see its header)
# Output: /out/unpatched/libavformat.so.62, /out/patched/libavformat.so.62, /out/fate-imf.log
set -eux
export DEBIAN_FRONTEND=noninteractive
export TARGET_DIR=/usr/lib/jellyfin-ffmpeg
export PKG_CONFIG_PATH=${TARGET_DIR}/lib/pkgconfig
export LD_LIBRARY_PATH=${TARGET_DIR}/lib
export LDFLAGS="-Wl,--disable-new-dtags -Wl,-rpath=${TARGET_DIR}/lib -L${TARGET_DIR}/lib -lm"
export CXXFLAGS="-I${TARGET_DIR}/include"
export CPPFLAGS="-I${TARGET_DIR}/include"
export CFLAGS="-I${TARGET_DIR}/include"
J=$(nproc)

apt-get update -qq
apt-get install -y -qq --no-install-recommends build-essential nasm pkg-config cmake git wget ca-certificates \
  autoconf automake libtool quilt binutils \
  libgmp-dev libgnutls28-dev libbluray-dev libopenmpt-dev libmp3lame-dev libopus-dev libtheora-dev \
  libvorbis-dev libvpx-dev libx264-dev libbz2-dev libfftw3-dev >/dev/null
gcc --version | head -1

mkdir -p /deps && cd /deps
# zlib v1.3.2
git clone -q -b v1.3.2 --depth=1 https://github.com/madler/zlib.git
(cd zlib && ./configure --prefix=${TARGET_DIR} --shared >/dev/null && make -j$J >/dev/null && make install >/dev/null)
# GNU libiconv 1.19
wget -q https://ftpmirror.gnu.org/gnu/libiconv/libiconv-1.19.tar.gz -O iconv.tar.gz
tar xaf iconv.tar.gz
(cd libiconv-1.19 && ./configure --prefix=${TARGET_DIR} --disable-static --enable-shared --enable-extra-encodings --with-pic >/dev/null \
  && make -j$J >/dev/null && make install >/dev/null)
# libxml2 v2.15.3
git clone -q -b v2.15.3 --depth=1 https://github.com/GNOME/libxml2.git
(cd libxml2 && ./autogen.sh --prefix=${TARGET_DIR} --disable-static --disable-maintainer-mode --enable-shared --without-python >/dev/null \
  && make -j$J >/dev/null && make install >/dev/null)
# chromaprint v1.6.0 (system fftw3f here; only its header/soname matter for libavformat)
git clone -q -b v1.6.0 --depth=1 https://github.com/acoustid/chromaprint.git
(cd chromaprint && echo "Libs.private: -lfftw3f -lstdc++" >> libchromaprint.pc.cmake \
  && echo "Cflags.private: -DCHROMAPRINT_NODLL" >> libchromaprint.pc.cmake && mkdir build && cd build \
  && cmake -DCMAKE_INSTALL_PREFIX=${TARGET_DIR} -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DBUILD_TOOLS=OFF -DBUILD_TESTS=OFF -DFFT_LIB=fftw3f .. >/dev/null \
  && make -j$J >/dev/null && make install >/dev/null)

# Source at the same path as the Jellyfin builder (paths can end up in the binary).
mkdir /ffmpeg && tar xzf /in/jf.tar.gz -C /ffmpeg --strip-components=1
cd /ffmpeg
QUILT_PATCHES=debian/patches quilt push -a -q >/dev/null
echo "jellyfin patches applied: $(QUILT_PATCHES=debian/patches quilt applied | wc -l)"

# Shipped configuration, restricted to the options that libavformat's code or linkage depends on
# (vendored/system libs it links, and the codec CONFIG_* macros it reads). Hardware/filter/codec-only
# options do not reach libavformat; this is verified by comparing the unpatched build with the shipped .so.
./configure --prefix=${TARGET_DIR} --target-os=linux --extra-version=Jellyfin --disable-unstable --disable-doc \
  --disable-ffplay --disable-static --disable-libxcb --disable-libxcb-shm --disable-libxcb-xfixes \
  --disable-libxcb-shape --disable-xlib --disable-sdl2 --enable-lto=auto --enable-gpl --enable-version3 \
  --enable-shared --enable-gmp --enable-gnutls --enable-chromaprint --enable-libxml2 --enable-libbluray \
  --enable-libmp3lame --enable-libopus --enable-libtheora --enable-libvorbis --enable-libopenmpt \
  --enable-libvpx --enable-libx264 --arch=amd64 > /out/configure.log 2>&1 || { tail -30 /out/configure.log; exit 1; }

# Record the shipped configuration string (avformat_configuration(); ffmpeg warns on mismatches between
# its libraries). It is the full CONFIG list from jellyfin-ffmpeg's debian/rules for amd64.
SHIPPED_CONFIG="--prefix=/usr/lib/jellyfin-ffmpeg --target-os=linux --extra-version=Jellyfin --disable-unstable --disable-doc --disable-ffplay --disable-static --disable-libxcb --disable-libxcb-shm --disable-libxcb-xfixes --disable-libxcb-shape --disable-xlib --disable-sdl2 --enable-lto=auto --enable-gpl --enable-version3 --enable-shared --enable-gmp --enable-gnutls --enable-chromaprint --enable-opencl --enable-libdrm --enable-libxml2 --enable-libass --enable-libfreetype --enable-libfribidi --enable-libfontconfig --enable-libharfbuzz --enable-libbluray --enable-libmp3lame --enable-libopus --enable-libtheora --enable-libvorbis --enable-libopenmpt --enable-libdav1d --enable-libsvtav1 --enable-libwebp --enable-libvpx --enable-libx264 --enable-libx265 --enable-libzvbi --enable-libzimg --enable-libfdk-aac --enable-libshaderc --enable-libplacebo --enable-vulkan --enable-vulkan-static --enable-vaapi --enable-ffnvcodec --enable-cuda --enable-cuda-llvm --enable-cuvid --enable-nvdec --enable-nvenc --arch=amd64 --enable-libvpl --enable-amf"
sed -i "s|^#define FFMPEG_CONFIGURATION .*|#define FFMPEG_CONFIGURATION \"$SHIPPED_CONFIG\"|" config.h
grep -c "enable-amf" config.h

strip_like_dh() { strip --remove-section=.comment --remove-section=.note --strip-unneeded "$1"; }

make -j$J libavformat/libavformat.so.62 > /out/make-unpatched.log 2>&1 || { tail -40 /out/make-unpatched.log; exit 1; }
mkdir -p /out/unpatched /out/patched
cp libavformat/libavformat.so.62 /out/unpatched/ && strip_like_dh /out/unpatched/libavformat.so.62

patch -p1 < /in/0001-imfdec-reject-asset-map-paths-leaving-package.patch
make -j$J libavformat/libavformat.so.62 > /out/make-patched.log 2>&1 || { tail -40 /out/make-patched.log; exit 1; }
cp libavformat/libavformat.so.62 /out/patched/ && strip_like_dh /out/patched/libavformat.so.62

# Upstream's own IMF unit test (asset map path containment cases added by the PR).
patch -p1 < /in/0002-tests-imf-asset-map-path-containment.patch
# The test binary needs the freshly built shared libraries (the rpath points at the install dir).
LD_LIBRARY_PATH=/ffmpeg/libavformat:/ffmpeg/libavcodec:/ffmpeg/libavutil:/ffmpeg/libswresample:${TARGET_DIR}/lib \
  make -j$J fate-imf > /out/fate-imf.log 2>&1 && echo "fate-imf: PASS" \
  || { echo "fate-imf: FAIL"; tail -30 /out/fate-imf.log; cat tests/data/fate/imf.err 2>/dev/null | tail -20; exit 1; }
sha256sum /out/*/libavformat.so.62
