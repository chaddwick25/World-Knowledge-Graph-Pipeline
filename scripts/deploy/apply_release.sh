#!/usr/bin/env bash
# Apply a release manifest to the prod app plane and the k80 worker.
#
# Usage:
#   ./scripts/deploy/apply_release.sh [--dry-run] [--skip-k80] [--allow-placeholders] <release.json>
#
# Required for the k80 step:
#   K80_HOST       ssh target for the data-tier host (deployment-specific)
#   K80_COMPOSE    path on the k80, default /opt/worldkg-deploy/compose.worker.yml
#
# The prod app plane uses compose.prod.yml (repo root) and the APP_TAG/EDGE_TAG
# from the manifest. Run from the repo root, or let the script find it.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

MANIFEST=""
DRY_RUN=0
SKIP_K80=0
ALLOW_PLACEHOLDERS=0

usage() {
  cat <<'USAGE'
Usage: apply_release.sh [--dry-run] [--skip-k80] [--allow-placeholders] <release.json>

  --dry-run             print the commands without running them
  --skip-k80            deploy the prod app plane only
  --allow-placeholders  accept a manifest with <...> placeholders

Environment:
  K80_HOST              ssh target for the k80
  K80_COMPOSE           path on the k80, default /opt/worldkg-deploy/compose.worker.yml
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --skip-k80) SKIP_K80=1; shift ;;
    --allow-placeholders) ALLOW_PLACEHOLDERS=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
    *) MANIFEST="$1"; shift ;;
  esac
done

if [[ -z "$MANIFEST" || ! -f "$MANIFEST" ]]; then
  echo "usage: $0 [--dry-run] [--skip-k80] [--allow-placeholders] <release.json>" >&2
  exit 2
fi

if [[ ! -f compose.prod.yml ]]; then
  echo "compose.prod.yml not found; run from the repo root" >&2
  exit 2
fi

read -r APP_TAG EDGE_TAG REGISTRY SNAPSHOT ENVIRONMENT < <(
  python3 - "$MANIFEST" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
print(
    d["deployment"]["app_tag"],
    d["images"]["edge"]["tag"].rsplit(":", 1)[-1],
    d["images"]["backend"]["tag"].rsplit("/", 1)[0],
    d["snapshot"]["id"],
    d["deployment"]["environment"],
)
PY
)

python3 - "$MANIFEST" "$ALLOW_PLACEHOLDERS" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
allow = sys.argv[2] == "1"
values = [d["images"][k]["digest"] for k in d["images"]]
values += [
    d["migrations"]["default"],
    d["migrations"]["vectors"],
    d["snapshot"]["planet_md5"],
    d["deployment"]["ingress_hostname"],
]
bad = [v for v in values if "<" in v and ">" in v]
if bad and not allow:
    print("manifest has placeholders: " + ", ".join(bad), file=sys.stderr)
    sys.exit(1)
PY

echo "release:     $APP_TAG"
echo "edge tag:    $EDGE_TAG"
echo "snapshot:    $SNAPSHOT"
echo "environment: $ENVIRONMENT"

run() {
  if [[ "$DRY_RUN" == "1" ]]; then
    printf 'DRY:'
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

echo "== prod app plane =="
run env APP_TAG="$APP_TAG" EDGE_TAG="$EDGE_TAG" \
  docker compose -f compose.prod.yml -p worldkg-prod \
  --env-file env/prod.env --project-directory . pull
run env APP_TAG="$APP_TAG" EDGE_TAG="$EDGE_TAG" \
  docker compose -f compose.prod.yml -p worldkg-prod \
  --env-file env/prod.env --project-directory . up -d

if [[ "$SKIP_K80" == "1" ]]; then
  echo "== k80 skipped =="
  exit 0
fi

if [[ -z "${K80_HOST:-}" ]]; then
  echo "K80_HOST is not set; export it or pass --skip-k80" >&2
  exit 2
fi

K80_IMAGE="$REGISTRY/k80-worker:$APP_TAG"
K80_COMPOSE="${K80_COMPOSE:-/opt/worldkg-deploy/compose.worker.yml}"

echo "== k80 worker =="
if [[ "$DRY_RUN" == "1" ]]; then
  echo "DRY: ssh $K80_HOST pull $K80_IMAGE, tag worldkg/k80-worker:$APP_TAG, up $K80_COMPOSE"
else
  ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
    "$K80_HOST" bash -s <<EOF
set -euo pipefail
docker pull "$K80_IMAGE"
docker tag "$K80_IMAGE" "worldkg/k80-worker:$APP_TAG"
cd "$(dirname "$K80_COMPOSE")"
APP_TAG="$APP_TAG" docker compose -f "$(basename "$K80_COMPOSE")" up -d
EOF
fi

echo "== deployed $APP_TAG =="
