# Immich v4.0.1 — local build (2026-12-25, IMF backport 2026-12-26)

Successor of `../v3.4.3/` (same customisations, rebased onto the v4 major release).

Deployed images (selected in `/root/immich-app/docker-compose.override.yml`):

| Image | Base |
|---|---|
| `local/immich-server:v4.0.1-custom-20261226` | `ghcr.io/immich-app/immich-server:v4.0.1@sha256:f77527b0…` (commit 276e3c4d) |
| `local/immich-machine-learning:v4.0.1-security-20261226` | `ghcr.io/immich-app/immich-machine-learning:v4.0.1@sha256:0d8d2f2f…` |

## What is customised

Source changes live in `patches/` (`git format-patch v4.0.1..custom-v4.0.1` in `source/`):

1. `0001` Gather: `POST /api/libraries/{id}/scan/path` (admin + `library.update`), folder-scoped scans.
2. `0002` Shared-album timeline preference (default off), cross-account duplicate display stacks
   on web timelines/albums/folders/galleries (see `../timeline-v3.3.5/README.txt`).

Security carry-forwards in `Dockerfile` / `ml/Dockerfile`:

| Item | Status in v4.0.1 |
|---|---|
| Debian trixie security updates (`--only-upgrade` of stable/-security/-updates candidates) | still needed (glibc, openssl, zlib, zstd, shadow pending on 2026-12-25) |
| `libexpat.so.1.13.0` (2.9.0 + upstream PR1444/1450) | still needed: Debian still ships unpatched `2.9.0-1~deb13u1` |
| remove `libgsf-1-114` (CVE-2026-116124) | still needed: still installed |
| ML: `hf_xet` 1.7.1 (sha256 matches PyPI) | still needed: v4.0.1 ships 1.6.0; `pip check` runs in the image build |
| Node.js override | **dropped**: v4.0.1 ships Node 26.15.1 (current latest) |
| `libavformat.so.62` IMF backport (CVE-2026-120210) | **needed**: v4.0.1 ships jellyfin-ffmpeg8 `8.1.3-2-trixie`, still affected (FFmpeg 5.0–9.0.2). Rebuilt from jellyfin-ffmpeg 8.1.3-2 with FFmpeg PR 25341 (unmerged); sha256 `c1548b01…`. Recipe, patches and verification in `security/ffmpeg-imf/` (see its README). `build.sh` runs `imf-runtime-test.sh` against every built image. |

## Rebase notes (v3.4.3 → v4.0.1)

- `git am -3` cannot build a fake ancestor across the v3.4/v4 branch split; the patches were
  cherry-picked from the v3.4.3 branch instead (513 upstream commits in between).
- **Gather (0001)**: v4 replaced the two-job library scan (`LibrarySyncFilesQueueAll` crawl +
  `LibrarySyncAssetsQueueAll` offline sweep) with one ordered disk-vs-database diff
  (`diffLibrary`, `walkOrdered` × `streamLibraryScan`). The scoped scan is now a single
  `LibrarySyncFilesQueueAll { id, path }` job that walks only `path` **and** streams only DB assets
  whose `originalPath` is below `path/` (`getLibraryScanPage(..., directory)`, escaped `LIKE` with a
  directory boundary). Restricting both sides is essential: a scoped walk against the whole-library
  stream would offline everything outside the folder. The prefix subset keeps the stream's sort
  order, which `diffLibrary` requires. `refreshedAt` is still only updated by full scans; the
  folder is revalidated (traversal, roots, symlinks) in the worker before any walk/stream.
  If the folder no longer exists the scoped job fails instead of offlining; a full scan handles it.
  `LibraryRepository.streamAssetIds` is no longer patched.
- **Timeline/duplicates (0002)**: `resized` was removed from `AssetResponseDto` upstream; web
  components moved to TanStack queries. The asset viewer's imperative `refreshStack()` was replaced
  by a query: `getDuplicateStackViewQuery(id, assetIds)` (key `['stacks', id, 'duplicate-view', ids]`,
  POST `/stacks/:id/duplicate-view`) for duplicate display stacks, upstream `getStackQuery` otherwise.
  `query-keys.spec.ts` covers the new query (POST allow-list). Shared-album setting uses the v4
  query-based SharingSettings.
- `tests/scan-path.test.cjs` rewritten for the v4 scan design (adds an explicit check that a
  scoped scan never offlines an asset outside the folder).
- v4 links the Rust addon `@immich/native-core`; `build.sh` copies the prebuilt `dist/` from the
  pinned official image instead of building Rust (unpatched).
- Tooling: built on the pinned official v4.0.1 server image (Node 26.15.1 and the libvips/libuhdr/libraw
  builds the native addon links), plus pnpm 12.26.0.

## Deployment changes (compose/.env)

- `MACHINE_LEARNING_MODEL_REVISION=main` in `.env`: v4 defaults to `v2` model exports, which
  re-downloads models and changes the CLIP/face embeddings used by smart search and duplicates.
  This deployment has deliberately stayed on the old models (as in v3).
- `./cache:/cache` mounted into immich-server (recommended by the v4 migration guide).
- Postgres stays on `18-vectorchord1.1.1` (v4 needs VectorChord ≥ 0.4; pg19 is optional).
- v4 enables the bundled helmet headers by default (CSP/HSTS/frame policy). Immich is served by
  Apache as a plain reverse proxy, without framing, so this is fine.
- Mobile apps on v2 are no longer supported by a v4 server.

## Build and test

The web map test "asset panel asks for timeline visibility when partner assets are included" fails
on unpatched upstream v4.0.1 in the headless build container too (verified 2026-12-25); `build.sh`
skips only that test by name.

    ./build.sh            # deps, type checks, unit tests, nest/vite builds, both images

## Upgrade / rollback

v4 migrates the database. Do **not** roll back by changing image tags alone: restore
`backups/pre-v4.0.1-20261225/immich.dump` into an empty database and run the v3.4.3 images.
