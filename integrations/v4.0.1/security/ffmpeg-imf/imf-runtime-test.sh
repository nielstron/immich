#!/bin/sh
# CVE-2026-120210 runtime check against the real jellyfin-ffmpeg in the Immich image.
# Usage (inside the image): sh imf-runtime-test.sh expect-fixed|expect-vulnerable
# Builds IMF packages whose ASSETMAP points the track file inside / outside the package and runs ffprobe.
set -u
MODE=$1
FF=/usr/lib/jellyfin-ffmpeg
W=$(mktemp -d /tmp/imf.XXXXXX)
mkdir -p "$W/pkg/media" "$W/outside"
"$FF/ffmpeg" -v error -f lavfi -i testsrc=size=64x64:rate=24 -t 1 -c:v mpeg2video -f mxf "$W/outside/secret.mxf"
cp "$W/outside/secret.mxf" "$W/pkg/video.mxf"

TRACK=6f768ca4-c89e-4dac-9056-a29425d40ba1
cat > "$W/pkg/CPL.xml" <<EOF
<CompositionPlaylist xmlns="http://www.smpte-ra.org/schemas/2067-3/2016" xmlns:cc="http://www.smpte-ra.org/schemas/2067-2/2016" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
<Id>urn:uuid:8713c020-2489-45f5-a9f7-87be539e20b5</Id><ContentTitle>t</ContentTitle><EditRate>24 1</EditRate>
<SegmentList><Segment><Id>urn:uuid:81fed4e5-9722-400a-b9d1-7f2bd21df4b6</Id><SequenceList>
<cc:MainImageSequence><Id>urn:uuid:6ae100b0-92d1-41be-9321-85e0933dfc42</Id><TrackId>urn:uuid:e8ef9653-565c-479c-8039-82d4547973c5</TrackId>
<ResourceList><Resource xsi:type="TrackFileResourceType"><Id>urn:uuid:7d418acb-07a3-4e57-984c-b8ea2f7de4ec</Id>
<IntrinsicDuration>24</IntrinsicDuration><TrackFileId>urn:uuid:$TRACK</TrackFileId></Resource></ResourceList>
</cc:MainImageSequence></SequenceList></Segment></SegmentList></CompositionPlaylist>
EOF

assetmap() {
  cat > "$W/pkg/ASSETMAP.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<am:AssetMap xmlns:am="http://www.smpte-ra.org/schemas/429-9/2007/AM"><am:Id>urn:uuid:68d9f591-8191-46b5-38b4-affb87a14132</am:Id>
<am:AssetList><am:Asset><am:Id>urn:uuid:$TRACK</am:Id><am:ChunkList><am:Chunk><am:Path>$1</am:Path></am:Chunk></am:ChunkList></am:Asset></am:AssetList></am:AssetMap>
EOF
}

fail=0
check() { # name path expectation(open|reject)
  assetmap "$2"
  out=$("$FF/ffprobe" -hide_banner -v error -f imf -show_entries stream=codec_name -of csv=p=0 "$W/pkg/CPL.xml" 2>&1)
  rc=$?
  if [ $rc -eq 0 ] && echo "$out" | grep -q mpeg2video; then got=open
  elif echo "$out" | grep -q "not below asset map dir"; then got=reject
  else got="error($rc): $(echo "$out" | head -2 | tr '\n' ' ')"; fi
  if [ "$got" = "$3" ]; then echo "ok    $1: $got"; else echo "FAIL  $1: expected $3, got $got"; fail=1; fi
}

check "in-package path" "video.mxf" open
check "contained ../ path" "media/../video.mxf" open
if [ "$MODE" = expect-fixed ]; then
  check "escaping ../ path" "../outside/secret.mxf" reject
  check "absolute path" "$W/outside/secret.mxf" reject
  check "file:// URL" "file://$W/outside/secret.mxf" reject
else
  check "escaping ../ path (vulnerable)" "../outside/secret.mxf" open
  check "absolute path (vulnerable)" "$W/outside/secret.mxf" open
fi

# Regression smoke tests for the media paths Immich uses (probe, transcode, thumbnail).
"$FF/ffmpeg" -v error -f lavfi -i testsrc2=size=640x360:rate=30 -f lavfi -i sine=frequency=440 -t 3 -c:v libx264 -c:a aac -movflags +faststart -y "$W/in.mp4" \
  && "$FF/ffprobe" -v error -show_entries stream=codec_name -of csv=p=0 "$W/in.mp4" | tr '\n' ' ' | grep -q "h264 aac" \
  && "$FF/ffmpeg" -v error -i "$W/in.mp4" -c:v libx264 -preset ultrafast -c:a aac -f mp4 -y "$W/out.mp4" \
  && "$FF/ffmpeg" -v error -i "$W/in.mp4" -vf thumbnail -frames:v 1 -c:v libwebp -y "$W/thumb.webp" \
  && "$FF/ffmpeg" -v error -i "$W/in.mp4" -c copy -f matroska -y "$W/out.mkv" \
  && "$FF/ffprobe" -v error -show_format "$W/out.mkv" | grep -q "format_name=matroska" \
  && echo "ok    media smoke (mp4 probe, x264/aac transcode, webp thumbnail, mkv remux)" \
  || { echo "FAIL  media smoke"; fail=1; }

rm -rf "$W"
exit $fail
