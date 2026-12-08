#!/usr/bin/env bash
# Build, push, manifest, deploy, and verify a release.
#
# Usage:
#   ./scripts/deploy/release.sh [--dry-run] [--skip-k80] build|push|manifest|deploy|verify|all
#
# Env files:
#   scripts/deploy/env/build.env    REGISTRY, TAG, VITE_API_BASE_URL, VITE_CARTO_API_KEY
#   scripts/deploy/env/release.env  SNAPSHOT_ID, COUNTRIES, PLANET_MD5, MIGRATION_*,
#                                   PUBLIC_INGRESS_HOSTNAME, ALLOW_PLACEHOLDERS
#
# The runtime env (DJANGO_SECRET_KEY, POSTGRES_*, PGVECTOR_*, REDIS_PASSWORD,
# SPA_ROOT, ...) lives on the host, not here.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

BUILD_ENV="${BUILD_ENV:-scripts/deploy/env/build.env}"
RELEASE_ENV="${RELEASE_ENV:-scripts/deploy/env/release.env}"

DRY_RUN=0
SKIP_K80=0
COMMAND=""

usage() {
  cat <<'USAGE'
Usage: release.sh [--dry-run] [--skip-k80] build|push|manifest|deploy|verify|all

  build     build backend, edge, k80-worker
  push      check each image exists locally, then push all three
  manifest  rotate the previous manifest and write scripts/deploy/release.json
  deploy    apply scripts/deploy/release.json to the prod plane and the k80
  verify    check the local digests and the public status endpoint
  all       build, push, manifest, deploy, verify
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --skip-k80) SKIP_K80=1; shift ;;
    -h|--help) usage; exit 0 ;;
    build|push|manifest|deploy|verify|all) COMMAND="$1"; shift ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$COMMAND" ]]; then
  usage >&2
  exit 2
fi

load_env() {
  local file="$1"
  if [[ -f "$file" ]]; then
    set -a
    # shellcheck disable=SC1090
    source "$file"
    set +a
  fi
}

load_env "$BUILD_ENV"
load_env "$RELEASE_ENV"

: "${REGISTRY:?set REGISTRY in $BUILD_ENV or the environment}"
: "${TAG:?set TAG in $BUILD_ENV or the environment}"

APP_TAG="${APP_TAG:-$TAG}"
EDGE_TAG="${EDGE_TAG:-$TAG}"

run() {
  if [[ "$DRY_RUN" == "1" ]]; then
    printf 'DRY:'
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

build() {
  [[ -f backend/Dockerfile ]] || { echo "missing backend/Dockerfile" >&2; exit 2; }
  [[ -f frontend-v3/edge.Dockerfile ]] || { echo "missing frontend-v3/edge.Dockerfile" >&2; exit 2; }
  [[ -f backend/Dockerfile.k80-worker ]] || { echo "missing backend/Dockerfile.k80-worker" >&2; exit 2; }

  if [[ -f scripts/deploy/check_env.sh && -f "$BUILD_ENV" ]]; then
    ./scripts/deploy/check_env.sh build "$BUILD_ENV"
  fi

  run docker build --build-arg VERSION="$TAG" \
    -t "$REGISTRY/backend:$TAG" backend/
  run docker build \
    --build-arg VITE_API_BASE_URL="${VITE_API_BASE_URL:-/api}" \
    -t "$REGISTRY/edge:$TAG" \
    -f frontend-v3/edge.Dockerfile frontend-v3/
  run docker build -t "$REGISTRY/k80-worker:$TAG" \
    -f backend/Dockerfile.k80-worker backend/
}

push() {
  for image in backend edge k80-worker; do
    if [[ "$DRY_RUN" != "1" ]] && ! docker image inspect "$REGISTRY/$image:$TAG" >/dev/null 2>&1; then
      echo "missing local image: $REGISTRY/$image:$TAG" >&2
      echo "run '$0 build' first, or build the missing image" >&2
      exit 1
    fi
    run docker push "$REGISTRY/$image:$TAG"
  done
}

manifest() {
  if [[ -f scripts/deploy/check_env.sh && -f "$RELEASE_ENV" ]]; then
    ./scripts/deploy/check_env.sh release "$RELEASE_ENV"
  fi

  run ./scripts/deploy/rotate_release_manifest.sh

  local prev=()
  if [[ -f scripts/deploy/release.previous.json ]]; then
    prev=(--previous-manifest scripts/deploy/release.previous.json)
  fi

  local allow=()
  if [[ "${ALLOW_PLACEHOLDERS:-0}" == "1" ]]; then
    allow=(--allow-placeholders)
  fi

  run python scripts/deploy/generate_release_manifest.py \
    --tag "$TAG" \
    --registry "$REGISTRY" \
    --snapshot-id "${SNAPSHOT_ID:-2026_11_02}" \
    --planet-file "${PLANET_OSM_FILE_PATH:-history-261102.osh.pbf}" \
    --planet-md5 "${PLANET_MD5:-<planet file md5>}" \
    --countries "${COUNTRIES:-IE,JM,MX}" \
    --migration-default "${MIGRATION_DEFAULT:-<latest default migration>}" \
    --migration-vectors "${MIGRATION_VECTORS:-<latest vectors migration>}" \
    "${prev[@]}" "${allow[@]}"
}

deploy() {
  local args=()
  if [[ "${ALLOW_PLACEHOLDERS:-0}" == "1" ]]; then
    args+=(--allow-placeholders)
  fi
  if [[ "$SKIP_K80" == "1" ]]; then
    args+=(--skip-k80)
  fi
  run ./scripts/deploy/apply_release.sh "${args[@]}" scripts/deploy/release.json
}

verify() {
  for image in backend edge k80-worker; do
    echo "== $image =="
    docker inspect --format '{{index .RepoDigests 0}}' \
      "$REGISTRY/$image:$TAG" 2>/dev/null || echo "missing local image"
  done

  if [[ -n "${PUBLIC_INGRESS_HOSTNAME:-}" ]]; then
    echo "== status =="
    if [[ "$DRY_RUN" == "1" ]]; then
      echo "DRY: curl -fsS https://$PUBLIC_INGRESS_HOSTNAME/api/system/status/"
    else
      curl -fsS "https://$PUBLIC_INGRESS_HOSTNAME/api/system/status/" | head -c 400 || true
      echo
    fi
  fi
}

case "$COMMAND" in
  build) build ;;
  push) push ;;
  manifest) manifest ;;
  deploy) deploy ;;
  verify) verify ;;
  all) build; push; manifest; deploy; verify ;;
esac
