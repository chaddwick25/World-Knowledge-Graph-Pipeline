#!/usr/bin/env bash
# Validate an env file against the required keys for its scope.
#
# Usage:
#   ./scripts/deploy/check_env.sh build   scripts/deploy/env/build.env
#   ./scripts/deploy/check_env.sh release scripts/deploy/env/release.env
#   ./scripts/deploy/check_env.sh runtime env/prod.env

set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: check_env.sh <build|release|runtime> <env-file>

Checks the required keys for the scope and rejects <...> placeholders unless
ALLOW_PLACEHOLDERS=1.
USAGE
}

if [[ $# -ne 2 ]]; then
  usage >&2
  exit 2
fi

SCOPE="$1"
FILE="$2"

if [[ ! -f "$FILE" ]]; then
  echo "missing env file: $FILE" >&2
  exit 2
fi

case "$SCOPE" in
  build)
    REQUIRED=(REGISTRY TAG VITE_API_BASE_URL)
    ;;
  release)
    REQUIRED=(SNAPSHOT_ID COUNTRIES PLANET_MD5 MIGRATION_DEFAULT MIGRATION_VECTORS PUBLIC_INGRESS_HOSTNAME)
    ;;
  runtime)
    REQUIRED=(APP_TAG EDGE_TAG DJANGO_SECRET_KEY PIPELINE_TRIGGER_KEY REDIS_PASSWORD POSTGRES_USER POSTGRES_PASSWORD POSTGRES_DB PGVECTOR_USER PGVECTOR_PASSWORD PGVECTOR_DB SPA_ROOT)
    ;;
  *)
    echo "unknown scope: $SCOPE" >&2
    usage >&2
    exit 2
    ;;
esac

set -a
# shellcheck disable=SC1090
source "$FILE"
set +a

missing=()
for key in "${REQUIRED[@]}"; do
  if [[ -z "${!key:-}" ]]; then
    missing+=("$key")
  fi
done

if [[ ${#missing[@]} -gt 0 ]]; then
  echo "missing required $SCOPE vars in $FILE: ${missing[*]}" >&2
  exit 1
fi

if [[ "${ALLOW_PLACEHOLDERS:-0}" != "1" ]]; then
  bad=()
  for key in "${REQUIRED[@]}"; do
    value="${!key:-}"
    if [[ "$value" == *"<"*">"* ]]; then
      bad+=("$key")
    fi
  done
  if [[ ${#bad[@]} -gt 0 ]]; then
    echo "placeholders remain in $FILE: ${bad[*]}" >&2
    echo "fill them, or set ALLOW_PLACEHOLDERS=1 for a dry run" >&2
    exit 1
  fi
fi

echo "$SCOPE env OK: $FILE"
