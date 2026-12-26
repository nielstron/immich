# Immich v4.0.1 with local integrations and carried-forward security backports.
# Build with ./build.sh (it prepares overlay/ and www/ from source/ first).
FROM ghcr.io/immich-app/immich-server:v4.0.1@sha256:f77527b0defb6cb2a031913d654664096258383d80888cae77c15661b9593907

# Debian trixie security/point-release updates not yet in the official image (2026-12-25:
# glibc, openssl, zlib, zstd, shadow). Only packages whose candidate is from trixie(-security/-updates)
# are upgraded; the intel/libpq packages the image pins from testing are left alone.
RUN apt-get update \
 && pkgs=$(apt list --upgradable 2>/dev/null | awk -F'[/ ]' 'NR>1 && $2 ~ /^(stable|trixie)(-security|-updates)?(,|$)/ {print $1}') \
 && echo "upgrading: $pkgs" && apt-get install -y --no-install-recommends --only-upgrade $pkgs \
 && rm -rf /var/lib/apt/lists/*

# Node: v4.0.1 already ships 26.15.1 (latest), so no override.

# Gather scoped scans + shared-album timeline + duplicate display stacks.
# Server modules are compiled with upstream's own `nest build`; only the changed files are overlaid.
COPY overlay/ /usr/src/app/server/dist/
RUN rm -rf /build/www
COPY www/ /build/www/
COPY patches/ /usr/src/app/local-patches/

# expat 2.9.0 + upstream PR1444/PR1450 backport (Debian still ships unpatched 2.9.0-1~deb13u1).
COPY security/libexpat.so.1.13.0 /usr/local/lib/libexpat.so.1.13.0
# CVE-2026-120210 IMF asset-map path containment (FFmpeg PR 25341, unmerged as of 2026-12-26).
# libavformat rebuilt from jellyfin-ffmpeg 8.1.3-2 with the fix; recipe and proof in security/ffmpeg-imf/
# (the unpatched rebuild equals the shipped library in all loaded sections).
COPY security/libavformat.so.62 /usr/lib/jellyfin-ffmpeg/lib/libavformat.so.62
RUN echo "c1548b01462dadf0dcfa9afa960d73ebbb4a78fe03e43ba776ba79f63d7d3f40  /usr/lib/jellyfin-ffmpeg/lib/libavformat.so.62" | sha256sum -c -
# CVE-2026-116124: libgsf is not linked by any binary in the image; remove it.
RUN apt-get remove -y --no-auto-remove libgsf-1-114 && ldconfig

LABEL org.opencontainers.image.description="Immich v4.0.1 with Gather scans, shared-album timeline, duplicate display stacks and local security backports"
