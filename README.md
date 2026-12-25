# Local Immich build recipes

This orphan branch holds the build recipes for the self-hosted Immich images. The source changes
themselves are on the code branches of this fork:

| Branch | Base | Status |
|---|---|---|
| `custom-v3.4.3` | upstream `v3.4.3` + 2 patches | deployed 2026-12-25, superseded by v4.0.1 |
| `custom-v4.0.1` | upstream `v4.0.1` + 2 patches (rebased; library scan reworked for v4) | built, tested and deployed 2026-12-25 |

Patches (identical to `integrations/<version>/patches/`):

1. Gather: `POST /api/libraries/{id}/scan/path`, folder-scoped external-library scans.
2. Shared-album timeline preference and cross-account duplicate display stacks (web + server).

Each `integrations/<version>/` has `build.sh` (clones upstream, applies `patches/`, runs type checks
and unit tests, builds the server and ML images on top of digest-pinned official images, runs the
Gather regression tests) plus the security carry-forwards. See each README for details.

Updating: rebase the `custom-*` branch onto the new tag, `git format-patch <tag>..HEAD` into a new
`integrations/<tag>/patches/`, and adapt `build.sh`/Dockerfiles.

Upstream code and patches: GNU AGPL v3 (`LICENSE`).
