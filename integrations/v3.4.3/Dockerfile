# Immich v3.4.3 with local integrations and carried-forward security backports.
# Build with ./build.sh (it prepares overlay/ and www/ from source/ first).
FROM ghcr.io/immich-app/immich-server:v3.4.3@sha256:28d427a66d98fd2812211fb596639eab213d3450472b458601cf8de8d2e81440

# Debian trixie security/point-release updates not yet in the official image (2026-12-25:
# openexr 3.2.12-1~deb13u2, openssl 3.5.9, glibc deb13u5, zlib, zstd, krb5, freetype, nghttp2,
# shadow, apt). Only packages whose candidate is from trixie(-security/-updates) are upgraded;
# the intel/libpq packages the image pins from testing are left alone.
RUN apt-get update \
 && pkgs=$(apt list --upgradable 2>/dev/null | awk -F'[/ ]' 'NR>1 && $2 ~ /^(stable|trixie)(-security|-updates)?(,|$)/ {print $1}') \
 && echo "upgrading: $pkgs" && apt-get install -y --no-install-recommends --only-upgrade $pkgs \
 && rm -rf /var/lib/apt/lists/*

# Node.js 24.22.3 (Nov 11 2026 security release: HTTP/2, TLS, llhttp fixes); v3.4.3 ships 24.22.1.
COPY --from=node@sha256:4d00acb4bcc42c454c4eb801526f7ad7f772ea3bd4fd168c5cc2e384abcbb9d4 /usr/local/bin/node /usr/local/bin/node

# Gather scoped scans + shared-album timeline + duplicate display stacks.
# Server modules are compiled with upstream's own `nest build`; only the 18 changed files are overlaid.
COPY overlay/ /usr/src/app/server/dist/
RUN rm -rf /build/www
COPY www/ /build/www/
COPY patches/ /usr/src/app/local-patches/

# expat 2.9.0 + upstream PR1444/PR1450 backport (Debian still ships unpatched 2.9.0-1~deb13u1).
COPY security/libexpat.so.1.13.0 /usr/local/lib/libexpat.so.1.13.0
# CVE-2026-120210 IMF path-containment backport. v3.4.3 still ships jellyfin-ffmpeg 7.1.4-3-trixie
# with byte-identical libraries, so the libavformat built on 2026-11-01 is reused unchanged.
COPY security/libavformat.so.61 /usr/lib/jellyfin-ffmpeg/lib/libavformat.so.61
# CVE-2026-116124: libgsf is not linked by any binary in the image; remove it.
RUN apt-get remove -y --no-auto-remove libgsf-1-114 && ldconfig

LABEL org.opencontainers.image.description="Immich v3.4.3 with Gather scans, shared-album timeline, duplicate display stacks and local security backports"
