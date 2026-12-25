# Immich v3.4.3 — local build (2026-12-25)

Same recipe as `../v3.4.2/`, rebased onto v3.4.3, which fixes a critical exiftool RCE on upload
(immich-app/immich#34126, "ignore exiftool json tags").

Deployed images (selected in `/root/immich-app/docker-compose.override.yml`):

| Image | Base |
|---|---|
| `local/immich-server:v3.4.3-custom-20261225` | `ghcr.io/immich-app/immich-server:v3.4.3@sha256:28d427a6…` (commit 3cda48cf) |
| `local/immich-machine-learning:v3.4.3-security-20261225` | `ghcr.io/immich-app/immich-machine-learning:v3.4.3@sha256:a8a8c972…` |

## What is customised

Source changes live in `patches/` (from `git format-patch v3.4.3..custom-v3.4.3` in `source/`):

1. `0001` Gather: `POST /api/libraries/{id}/scan/path` (admin + `library.update`), folder-scoped scans.
2. `0002` Shared-album timeline preference (default off), cross-account duplicate display stacks
   on web timelines/albums/folders/galleries. Behaviour is unchanged from the v3.3.5 build;
   see `../timeline-v3.3.5/README.txt` for the full description.

Security carry-forwards in `Dockerfile` (`security/` and `ml/` hold the exact binaries):

| Item | Why still needed in v3.4.3 |
|---|---|
| Debian trixie security updates (`apt-get install --only-upgrade` of stable/-security/-updates candidates) | official v3.4.3 (like v3.4.2) still has openexr 3.1.13, openssl 3.5.7, glibc deb13u4, zlib, zstd, krb5, freetype, nghttp2 |
| Node.js 24.22.3 binary from `node:24.22.3-trixie-slim` (digest-pinned) | v3.4.3 ships 24.22.1 (Nov 11 2026 Node security release) |
| `libexpat.so.1.13.0` (2.9.0 + upstream PR1444/1450) | Debian still ships unpatched `2.9.0-1~deb13u1` |
| `libavformat.so.61` (CVE-2026-120210 IMF backport, sha256 `8419e4bb…`) | v3.4.3 ships the same jellyfin-ffmpeg `7.1.4-3-trixie`; every other ffmpeg file is byte-identical, so the 2026-11-01 build is reused unchanged |
| remove `libgsf-1-114` (CVE-2026-116124) | still installed; no ELF in the image links it |
| ML: `hf_xet` 1.7.1 (sha256 matches PyPI) | v3.4.3 ships 1.6.0 with the vulnerable Rustls |

Dropped because upstream fixed it: the nodemailer overlay (v3.4.1 ships 10.2.1).

## Rebase notes (v3.4.2 → v3.4.3)

Both patches rebased cleanly. v3.4.3 only changes metadata.repository (exiftool JSON tags) and
telemetry.repository; no overlaid module, no DB migration. The official v3.4.3 runtime is identical
to v3.4.2 for the carry-forwards (Node 24.22.1, jellyfin-ffmpeg 7.1.4-3 with byte-identical libs,
libgsf installed, hf-xet 1.6.0), so all security items above still apply unchanged.
Rollback: switch the override back to the v3.4.2 local images.

## Rebase notes (v3.4.1 → v3.4.2)

Both patches applied cleanly with `git am -3`. v3.4.2 changes no overlaid server module
(only telemetry.repository and utils/media), so the overlay list is unchanged. No DB migrations.
2026-11-26: build.sh passed (server tsc + unit suite, web tsc/svelte-check/unit suite, Gather 8/8).
Rollback: switch the override back to the v3.4.1 local images (no migration in between); DB dump
of 2026-11-26 in `backups/pre-v3.4.2-20261126/`.

## Rebase notes (v3.3.5 → v3.4.1)

- `DuplicateRepository.get()` owner scoping is now upstream (#32603) with `(userId, duplicateId)`
  argument order; the patch uses upstream's version.
- `asset.service get()`: upstream moved shared-link stripping into `mapAsset()` (#32561); the patch
  only adds the stack-access check and duplicate-stack decoration (still skipped for shared links).
- Recently-added month filter: the patch's `inTimelineMonth()` already had the `createdAt` range
  that upstream added (#32434); it is used for both the main query and the duplicate CTE.
- Upstream never follows symlinks in library crawls/watchers (#32614), so Gather's per-call
  `followSymbolicLinks` option was removed. The old patch also referenced an undefined
  `walkOptions` inside the unused `crawl()`, and omitted the required `totalAssets` on scoped
  sync jobs (progress logged `NaN %`). Both are fixed.
- Web: SvelteKit 3 / `#lib/*.ts` imports, removed `readonly` Thumbnail prop, `{const}` tags,
  test factories moved to `web/test/common/factories.ts`.

## Build and test

    ./build.sh            # deps, type checks, unit tests, nest/vite builds, both images

`build.sh` does not deploy. Server modules are compiled with upstream's `nest build`; only
changed files are overlaid. On 2026-11-18, 455 of 473 compiled files were byte-identical to
the official image, and the 18 that differed were exactly the patched modules.

Validation on 2026-11-18:
- server `tsc` clean; full server unit suite 2455 passed (2 upstream tests adjusted for
  the patch: admin-route allowlist and the partner-timeline `withDuplicateStacks` default)
- web `tsc` + `svelte-check` clean (0 warnings); web unit suite 446 passed (includes 4 duplicate-stack tests)
- Gather regression tests (`tests/scan-path.test.cjs`) 8/8 against the built image
- IMF runtime cases 10/10 (`backport/test-runtime.py`), H.264 transcode smoke test, `pip check` clean

## Upgrade / rollback

Pre-upgrade backup: `/root/immich-app/backups/pre-v3.4.1-20261118/` (custom-format `pg_dump`
taken with the app stopped, plus `.env`, compose files, image IDs and SHA256SUMS).
v3.4 migrates the database. Do **not** roll back by changing image tags alone: restore that
dump into an empty database and run it with the matching v3.3.5 images.

The ML setting `MACHINE_LEARNING_MODEL_REVISION=v2` (newer model exports, in upstream's
compose file) is deliberately **not** enabled. It re-downloads models and may change embeddings
used by smart search and duplicate detection.

The upstream source files and the patches are licensed under GNU AGPL v3 (`LICENSE`).
