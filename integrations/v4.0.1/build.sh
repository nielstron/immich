#!/bin/sh
# Rebuild local/immich-server and local/immich-machine-learning for v4.0.1. Does not deploy.
set -eu
DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$DIR"
SERVER_TAG=${SERVER_TAG:-local/immich-server:v4.0.1-custom-$(date +%Y%m%d)}
ML_TAG=${ML_TAG:-local/immich-machine-learning:v4.0.1-security-$(date +%Y%m%d)}
BASE=ghcr.io/immich-app/immich-server:v4.0.1@sha256:f77527b0defb6cb2a031913d654664096258383d80888cae77c15661b9593907

if [ ! -d source/.git ]; then
  git clone --filter=blob:none --no-checkout https://github.com/immich-app/immich.git source
  git -C source sparse-checkout set server web packages/sdk packages/plugin-sdk i18n open-api native/crates/native_core_node
  git -C source fetch --depth=1 origin tag v4.0.1
  git -C source checkout -q -b custom-v4.0.1 v4.0.1
  git -C source -c user.name=local-build -c user.email=local-build@localhost am "$DIR"/patches/*.patch
fi
# Refuse a checkout that does not match the shipped patches.
[ "$(git -C source rev-parse v4.0.1^{commit})" = 276e3c4d6ad2090ae82fbd530a3cef6912ecae1a ]
git -C source diff --quiet
want=$(cat patches/*.patch | git -C source patch-id --stable | cut -d' ' -f1 | sort)
have=$(git -C source format-patch --stdout v4.0.1..HEAD | git -C source patch-id --stable | cut -d' ' -f1 | sort)
[ "$want" = "$have" ] || { echo "source/ does not match patches/; refusing to build" >&2; exit 1; }

# v4 links the Rust @immich/native-core addon. Building it needs a Rust toolchain; the patches do not
# touch it, so reuse the exact prebuilt addon from the official image (only needed for tsc/tests/nest build).
rm -rf source/native/crates/native_core_node/dist
cid=$(docker create "$BASE")
docker cp "$cid:/usr/src/app/server/node_modules/@immich/native-core/dist" source/native/crates/native_core_node/dist
docker rm -f "$cid" >/dev/null

docker build -t immich-local-tooling:v4.0.1 -f Dockerfile.tooling .
mkdir -p pnpm-store
docker run --rm --memory=3g --memory-swap=4g -e NODE_OPTIONS=--max-old-space-size=2048 \
  -v "$DIR/source:/source" -v "$DIR/pnpm-store:/pnpm-store" immich-local-tooling:v4.0.1 sh -ec '
    pnpm config set store-dir /pnpm-store
    pnpm install --frozen-lockfile --filter @immich/sdk --filter @immich/plugin-sdk --filter immich --filter immich-web
    pnpm --filter @immich/sdk build
    pnpm --filter @immich/plugin-sdk build
    (cd server && npx tsc --noEmit && npx vitest run --config test/vitest.config.mjs)
    (cd web && npx tsc --noEmit && npx svelte-check --no-tsconfig --fail-on-warnings --compiler-warnings "state_referenced_locally:ignore")
    # One upstream map test also fails on unpatched v4.0.1 in this headless environment; skip only that test.
    (cd web && npx playwright install --with-deps chromium-headless-shell \
      && npx vitest run -t "^(?!.*asset panel asks for timeline visibility when partner assets are included).*\$")
    rm -rf server/dist web/build
    pnpm --filter immich build
    pnpm --filter immich-web build'

# Overlay only the compiled modules that the patches change.
rm -rf overlay www official-dist && mkdir overlay
for f in controllers/library.controller controllers/stack.controller dtos/asset-response.dto dtos/library.dto \
  dtos/stack.dto dtos/time-bucket.dto dtos/user-preferences.dto repositories/asset.repository \
  repositories/duplicate.repository services/asset.service services/duplicate.service services/library.service \
  services/stack.service services/timeline.service services/view.service utils/preferences utils/timeline; do
  mkdir -p "overlay/$(dirname "$f")"
  cp "source/server/dist/$f.js" "source/server/dist/$f.js.map" "source/server/dist/$f.d.ts" "overlay/$(dirname "$f")/"
done
# Report how the local compile compares with the official dist (expect only the overlaid modules to differ).
cid=$(docker create "$BASE"); docker cp "$cid:/usr/src/app/server/dist" official-dist; docker rm -f "$cid" >/dev/null
echo "compiled .js files differing from the official v4.0.1 dist:"
(cd source/server/dist && find . -name '*.js' | sort | while read -r f; do cmp -s "$f" "../../../official-dist/$f" || echo "  $f"; done)
rm -rf official-dist
cp -a source/web/build www

docker build -t "$SERVER_TAG" .
docker build -t "$ML_TAG" ml
docker run --rm --entrypoint node -v "$DIR/tests/scan-path.test.cjs:/scan-path.test.cjs:ro" "$SERVER_TAG" --test /scan-path.test.cjs
docker run --rm --entrypoint sh -v "$DIR/security/ffmpeg-imf/imf-runtime-test.sh:/imf-runtime-test.sh:ro" "$SERVER_TAG" /imf-runtime-test.sh expect-fixed

# Leave only the recipe behind; dependencies can be reinstalled in about a minute.
rm -rf pnpm-store overlay www source/server/dist source/web/build source/web/.svelte-kit source/native/crates/native_core_node/dist
find source -name node_modules -type d -prune -exec rm -rf {} +
echo "Built $SERVER_TAG and $ML_TAG (not deployed)."
