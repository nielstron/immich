#!/bin/sh
# Rebuild local/immich-server and local/immich-machine-learning for v3.4.3. Does not deploy.
set -eu
DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$DIR"
SERVER_TAG=${SERVER_TAG:-local/immich-server:v3.4.3-custom-$(date +%Y%m%d)}
ML_TAG=${ML_TAG:-local/immich-machine-learning:v3.4.3-security-$(date +%Y%m%d)}

if [ ! -d source/.git ]; then
  git clone --filter=blob:none --no-checkout https://github.com/immich-app/immich.git source
  git -C source sparse-checkout set server web packages/sdk packages/plugin-sdk i18n open-api
  git -C source fetch --depth=1 origin tag v3.4.3
  git -C source checkout -q -b custom-v3.4.3 v3.4.3
  git -C source -c user.name=local-build -c user.email=local-build@localhost am "$DIR"/patches/*.patch
fi
# Refuse a checkout that does not match the shipped patches.
[ "$(git -C source rev-parse v3.4.3^{commit})" = 3cda48cf1587ab1d7bece6a52418bc78b4f98789 ]
git -C source diff --quiet
want=$(cat patches/*.patch | git -C source patch-id --stable | cut -d' ' -f1 | sort)
have=$(git -C source format-patch --stdout v3.4.3..HEAD | git -C source patch-id --stable | cut -d' ' -f1 | sort)
[ "$want" = "$have" ] || { echo "source/ does not match patches/; refusing to build" >&2; exit 1; }

docker build -t immich-local-tooling:v3.4.3 -f Dockerfile.tooling .
mkdir -p pnpm-store
docker run --rm --memory=3g --memory-swap=4g -e NODE_OPTIONS=--max-old-space-size=2048 \
  -v "$DIR/source:/source" -v "$DIR/pnpm-store:/pnpm-store" immich-local-tooling:v3.4.3 sh -ec '
    pnpm config set store-dir /pnpm-store
    pnpm install --frozen-lockfile --filter @immich/sdk --filter @immich/plugin-sdk --filter immich --filter immich-web
    pnpm --filter @immich/sdk build
    pnpm --filter @immich/plugin-sdk build
    (cd server && npx tsc --noEmit && npx vitest run --config test/vitest.config.mjs)
    (cd web && npx tsc --noEmit && npx svelte-check --no-tsconfig --fail-on-warnings --compiler-warnings "state_referenced_locally:ignore")
    (cd web && npx playwright install --with-deps chromium-headless-shell && npx vitest run)
    rm -rf server/dist web/build
    pnpm --filter immich build
    pnpm --filter immich-web build'

# Overlay only the compiled modules that the patches change.
rm -rf overlay www && mkdir overlay
for f in controllers/library.controller controllers/stack.controller dtos/asset-response.dto dtos/library.dto \
  dtos/stack.dto dtos/time-bucket.dto dtos/user-preferences.dto repositories/asset.repository \
  repositories/duplicate.repository repositories/library.repository services/asset.service \
  services/duplicate.service services/library.service services/stack.service services/timeline.service \
  services/view.service utils/preferences utils/timeline; do
  mkdir -p "overlay/$(dirname "$f")"
  cp "source/server/dist/$f.js" "source/server/dist/$f.js.map" "source/server/dist/$f.d.ts" "overlay/$(dirname "$f")/"
done
cp -a source/web/build www

docker build -t "$SERVER_TAG" .
docker build -t "$ML_TAG" ml
docker run --rm --entrypoint node -v "$DIR/tests/scan-path.test.cjs:/scan-path.test.cjs:ro" "$SERVER_TAG" --test /scan-path.test.cjs

# Leave only the recipe behind; dependencies can be reinstalled in about a minute.
rm -rf pnpm-store overlay www source/server/dist source/web/build source/web/.svelte-kit
find source -name node_modules -type d -prune -exec rm -rf {} +
echo "Built $SERVER_TAG and $ML_TAG (not deployed)."
