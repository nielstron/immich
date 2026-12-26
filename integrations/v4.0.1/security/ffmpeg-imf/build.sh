#!/bin/sh
# Rebuild jellyfin-ffmpeg 8.1.3-2's libavformat.so.62 with the CVE-2026-120210 IMF fix and verify it.
# Writes ../libavformat.so.62 (used by ../../Dockerfile). Not run by ../../build.sh: rerun only when
# the upstream image's jellyfin-ffmpeg changes, then update the sha256 in ../../Dockerfile and README.
set -eu
DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$DIR"
TRIXIE=debian@sha256:db311a288aef4e4e0a3c2c1de9a948150774c7a16ac449fc117c899faff8902c
BASE=ghcr.io/immich-app/immich-server:v4.0.1@sha256:f77527b0defb6cb2a031913d654664096258383d80888cae77c15661b9593907
SRC_SHA=f8fefe98e57cb02b884bc67b843712071b7c652822b86786fd64da7e015e4078   # jellyfin-ffmpeg v8.1.3-2 tag tarball

rm -rf work out && mkdir -p work/in out
curl -sfL -o work/in/jf.tar.gz https://github.com/jellyfin/jellyfin-ffmpeg/archive/refs/tags/v8.1.3-2.tar.gz
echo "$SRC_SHA  work/in/jf.tar.gz" | sha256sum -c -
cp patches/*.patch work/in/
docker run --rm --memory=3g --memory-swap=4g -v "$DIR/work/in:/in:ro" -v "$DIR/out:/out" \
  -v "$DIR/build-libavformat.sh:/build.sh:ro" "$TRIXIE" sh /build.sh > out/build.log 2>&1
grep -a "fate-imf: PASS" out/build.log

# The unpatched rebuild must match the shipped library (proves the configuration is equivalent).
cid=$(docker create "$BASE"); docker cp "$cid:/usr/lib/jellyfin-ffmpeg/lib/libavformat.so.62" work/shipped.so; docker rm "$cid" >/dev/null
echo "### shipped vs rebuilt unpatched"; sh compare-libavformat.sh work/shipped.so out/unpatched/libavformat.so.62
echo "### rebuilt unpatched vs patched"; sh compare-libavformat.sh out/unpatched/libavformat.so.62 out/patched/libavformat.so.62

cp out/patched/libavformat.so.62 ../libavformat.so.62
rm -rf work
echo "built ../libavformat.so.62: $(sha256sum ../libavformat.so.62 | cut -d' ' -f1)"
