#!/bin/sh
# Write the runtime SPA config from the container environment.
# The nginx image runs every executable /docker-entrypoint.d/*.sh at start.
set -eu

root="${SPA_ROOT:-/usr/share/nginx/html}"
key="${CARTO_API_KEY:-}"

cat > "$root/config.json" <<EOF
{"cartoApiKey":"${key}"}
EOF
