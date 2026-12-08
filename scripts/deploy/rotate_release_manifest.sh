#!/usr/bin/env bash
# Rotate the current release manifest into the rollback slot.
#
# Run this before generating the next release.json, so the rollback block in
# the new manifest points at the release that is currently deployed.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

if [[ -f scripts/deploy/release.json ]]; then
  cp scripts/deploy/release.json scripts/deploy/release.previous.json
  echo "rotated scripts/deploy/release.json -> scripts/deploy/release.previous.json"
else
  echo "no scripts/deploy/release.json to rotate"
fi
