# CVE-2026-120210 backport for jellyfin-ffmpeg 8.1.3-2 (2026-12-26)

FFmpeg 5.0–9.0.2: the IMF demuxer joins unvalidated ASSETMAP `Path` values to the package
directory, so a crafted IMF package can open files outside it (`../`, absolute paths, URLs).
Immich v4.0.1 ships jellyfin-ffmpeg8 `8.1.3-2-trixie`, which is affected; `imf-runtime-test.sh
expect-vulnerable` demonstrates it against the official image.

## Fix

- `patches/0001-*`: FFmpeg PR 25341 commit `69e4e928` (Timo Rothenpieler), unchanged. Rejects
  URLs, absolute paths and any path whose `..` components step above the asset map directory;
  contained `..` (allowed by ST 429-9) still works. The PR was **not merged** upstream as of
  2026-12-26 (open, under review); re-check before the next ffmpeg update.
- `patches/0002-*`: PR test commit `374ffedd` with three expectations corrected (backslash paths
  without `..` → 0 on POSIX). Upstream CI fails `fate-imf` on exactly these rows; see the PR review.
  Used only for `fate-imf`, it does not change the library.

## How the library is built (`build.sh` → `build-libavformat.sh`)

Pinned `debian:trixie` (gcc 14.2.0-19, as in the shipped build), source at `/ffmpeg` like Jellyfin's
builder, all 106 Jellyfin patches (quilt), Jellyfin's environment (`CFLAGS`/`LDFLAGS`, rpath) and its
vendored zlib 1.3.2, libiconv 1.19, libxml2 2.15.3, chromaprint 1.6.0. Configure uses the options that
libavformat's code and linkage depend on; the full shipped configuration string is written into
`config.h` (no "library configuration mismatch"). Stripped like `dh_strip`.

## Verification (2026-12-26)

- Unpatched rebuild vs shipped `libavformat.so.62` (sha256 `811dacae…`): every loaded section
  (`.text`, `.rodata`, `.data*`, `.dynsym`, `.dynstr`, `.rela.dyn`, `.eh_frame`, …) byte-identical;
  dynamic section, 157 exported symbols and all 785 code regions identical. Only the build-id note
  differs and `.gnu_debuglink` is absent (debug info is not reproducible from outside).
- Patched vs unpatched: only the IMF demuxer's code region and the new error string change.
  Two runs produced identical output (patched sha256 `c1548b01…`).
- `fate-imf` passes (path classification table, contained `assets/../x.mxf` accepted, escaping
  `assets/../../x.mxf` rejected).
- `imf-runtime-test.sh expect-fixed` in the image: in-package and contained paths open; escaping
  `../`, absolute path and `file://` rejected; mp4 probe, x264/aac transcode, webp thumbnail and mkv
  remux work; demuxer/protocol lists unchanged (371/70).

Rerun `./build.sh` (~12 min) only when the upstream image's jellyfin-ffmpeg changes, then update the
sha256 in `../../Dockerfile`.
