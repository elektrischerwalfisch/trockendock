#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Smoke: wp-stack multisite convert help + guards (no live WP convert).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WP_STACK="${ROOT}/stacks/wordpress/bin/wp-stack"
FOLDER="smoke-multisite-convert-$$"

# shellcheck disable=SC1091
source "${ROOT}/config/load-config.sh"

PROJECT_DIR="${WEBSITES_ROOT}/${FOLDER}"
cleanup() {
  rm -rf "${PROJECT_DIR}"
}
trap cleanup EXIT

mkdir -p "${PROJECT_DIR}"
cp "${ROOT}/templates/wordpress/docker-compose.yml" "${PROJECT_DIR}/docker-compose.yml"
cat >"${PROJECT_DIR}/.env" <<'EOF'
PROJECT_SLUG=smoke-multisite-convert
WORDPRESS_IMAGE=wordpress:6.4.3-php8.2-apache
MARIADB_IMAGE=mariadb:10.11
WP_PORT=8098
PMA_PORT=8198
MAILHOG_UI_PORT=8298
MAILHOG_SMTP_PORT=8398
WP_DB_NAME=wordpress
WP_DB_USER=wpuser
WP_DB_PASSWORD=test
WP_DB_ROOT_PASSWORD=testroot
WP_TABLE_PREFIX=wp_
WP_MULTISITE=0
WP_MULTISITE_SUBDOMAIN=0
EOF

out="/tmp/wp-multisite-convert-smoke.out"
err="/tmp/wp-multisite-convert-smoke.err"

"${WP_STACK}" multisite convert --help >"$out" 2>"$err"
grep -q 'multisite convert' "$out" || {
  echo "expected help to mention multisite convert" >&2
  cat "$out" "$err" >&2
  exit 1
}
grep -qi 'path Multisite' "$out" || {
  echo "expected help to state path Multisite" >&2
  cat "$out" >&2
  exit 1
}
grep -qi 'unsupported' "$out" || {
  echo "expected help to state multi-domain/subdomain unsupported" >&2
  cat "$out" >&2
  exit 1
}

# Already Multisite flag — refuse before needing a running container.
sed -i 's/^WP_MULTISITE=0/WP_MULTISITE=1/' "${PROJECT_DIR}/.env"
if "${WP_STACK}" multisite convert --project "${FOLDER}" >"$out" 2>"$err"; then
  echo "expected WP_MULTISITE=1 to refuse" >&2
  cat "$out" "$err" >&2
  exit 1
fi
grep -qi 'WP_MULTISITE=1 already' "$err" || {
  echo "expected WP_MULTISITE=1 refuse message" >&2
  cat "$err" >&2
  exit 1
}

# Flag off, no running container — refuse with clear message.
sed -i 's/^WP_MULTISITE=1/WP_MULTISITE=0/' "${PROJECT_DIR}/.env"
if "${WP_STACK}" multisite convert --project "${FOLDER}" >"$out" 2>"$err"; then
  echo "expected missing wordpress container to refuse" >&2
  cat "$out" "$err" >&2
  exit 1
fi
grep -qi 'not running' "$err" || {
  echo "expected not-running refuse message" >&2
  cat "$err" >&2
  exit 1
}

bash -n "${ROOT}/bin/menu.sh"
bash -n "${ROOT}/stacks/wordpress/lib/multisite-convert.sh"
bash -n "${ROOT}/stacks/wordpress/bin/wp-stack"
grep -q 'menu_wordpress_multisite_convert' "${ROOT}/bin/menu.sh"
grep -q 'multisite convert' "${ROOT}/bin/menu.sh"

echo "smoke-wp-stack-multisite-convert: OK"
