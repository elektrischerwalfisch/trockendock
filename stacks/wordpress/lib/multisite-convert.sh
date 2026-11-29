#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Convert a fresh local single-site WordPress project to path Multisite.
# Order is mandatory: WP-CLI convert → .env flags → recreate wordpress.
# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

wp_stack_multisite_convert_usage() {
  cat <<'EOF'
Usage: wp-stack multisite convert [options]

Convert a fresh single-site WordPress install to path Multisite locally.
Enforces: core multisite-convert → WP_MULTISITE=1 + WP_MULTISITE_SUBDOMAIN=0 → recreate wordpress.

Always path Multisite (SUBDOMAIN=0). No subdomain chooser. Local multi-domain /
subdomain Multisite is unsupported (DOMAIN_CURRENT_SITE is localhost:<WP_PORT>).
WP_MULTISITE_SUBDOMAIN remains in .env for migrate/Compose fidelity only.

Without --yes, prints the plan only (dry-run). Requires the stack to be running
and WordPress already installed once.

Options:
  --project <folder>  Project under $WEBSITES_ROOT (default: current directory)
  --title <title>     Network title (default: current blogname, else folder name)
  --yes               Apply convert + .env + recreate (destructive to single-site shape)
  -h, --help          Show this help

Example:
  wp-stack multisite convert --project kundin-a
  wp-stack multisite convert --project kundin-a --title "My Network" --yes
EOF
}

# Derive wordpress:cli image tag (same rules as urls.sh).
wp_stack_multisite_wp_cli_image() {
  local php
  php="$(echo "${WORDPRESS_IMAGE:-}" | sed -n 's/.*-\(php[0-9.]*\)-apache/\1/p')"
  if [[ -n "$php" ]]; then
    echo "wordpress:cli-${php}"
  else
    echo "wordpress:cli"
  fi
}

wp_stack_multisite_wp_running() {
  local slug="$1"
  local state
  state="$(docker inspect -f '{{.State.Running}}' "${slug}-wp" 2>/dev/null || true)"
  [[ "$state" == "true" ]]
}

# Returns 0 if {prefix}blogs exists in the project DB.
wp_stack_multisite_blogs_table_exists() {
  local dir="$1"
  local prefix="${WP_TABLE_PREFIX:-wp_}"
  local has_blogs
  has_blogs="$(
    cd "$dir" && docker compose exec -T db \
      mariadb -u"${WP_DB_USER}" -p"${WP_DB_PASSWORD}" -N -e \
      "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=DATABASE() AND table_name='${prefix}blogs';" \
      "${WP_DB_NAME}" 2>/dev/null || echo 0
  )"
  [[ "${has_blogs//$'\r'/}" == "1" ]]
}

# Run a WP-CLI command against the project's wordpress container network/volumes.
# Remaining args are passed after "wp --path=/var/www/html".
wp_stack_multisite_run_wp_cli() {
  local dir="$1"
  shift
  local image config_extra
  image="$(wp_stack_multisite_wp_cli_image)"
  config_extra="$(cd "$dir" && docker compose exec -T wordpress printenv WORDPRESS_CONFIG_EXTRA)"

  docker run --rm --user 33:33 \
    --volumes-from "${PROJECT_SLUG}-wp" \
    --network "container:${PROJECT_SLUG}-wp" \
    -e WORDPRESS_DB_HOST=db:3306 \
    -e WORDPRESS_DB_USER="${WP_DB_USER}" \
    -e WORDPRESS_DB_PASSWORD="${WP_DB_PASSWORD}" \
    -e WORDPRESS_DB_NAME="${WP_DB_NAME}" \
    -e WORDPRESS_TABLE_PREFIX="${WP_TABLE_PREFIX:-wp_}" \
    -e WORDPRESS_CONFIG_EXTRA="${config_extra}" \
    "${image}" wp --path=/var/www/html "$@"
}

wp_stack_multisite_convert() {
  local project="" title="" yes=0

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -h|--help|help)
        wp_stack_multisite_convert_usage
        exit 0
        ;;
      --project)
        [[ $# -ge 2 ]] || wp_stack_die "--project requires a value"
        project="$2"
        shift 2
        ;;
      --title)
        [[ $# -ge 2 ]] || wp_stack_die "--title requires a value"
        title="$2"
        shift 2
        ;;
      --yes)
        yes=1
        shift
        ;;
      --dry-run)
        # Alias for default plan-only mode (explicit in scripts/docs).
        yes=0
        shift
        ;;
      --*)
        wp_stack_die "unknown option: $1"
        ;;
      *)
        wp_stack_die "unexpected argument: $1"
        ;;
    esac
  done

  wp_stack_resolve_project "$project"
  local dir="$WP_STACK_PROJECT_DIR"
  wp_stack_load_env "$dir"

  : "${PROJECT_SLUG:?PROJECT_SLUG missing in .env}"
  : "${WP_PORT:?WP_PORT missing in .env}"
  : "${WP_DB_USER:?WP_DB_USER missing in .env}"
  : "${WP_DB_PASSWORD:?WP_DB_PASSWORD missing in .env}"
  : "${WP_DB_NAME:?WP_DB_NAME missing in .env}"
  : "${WORDPRESS_IMAGE:?WORDPRESS_IMAGE missing in .env}"

  local folder_name
  folder_name="$(basename "$dir")"

  # Guard: Multisite flag already on — never convert after enabling defines.
  if [[ "${WP_MULTISITE:-0}" == "1" ]]; then
    wp_stack_die "WP_MULTISITE=1 already set in ${dir}/.env — refuse convert (would break order). For live Multisite dumps use: wp-stack migrate"
  fi

  if ! wp_stack_multisite_wp_running "$PROJECT_SLUG"; then
    wp_stack_die "wordpress container not running (${PROJECT_SLUG}-wp). Start the stack first: cd ${dir} && docker compose up -d"
  fi

  if ! wp_stack_multisite_run_wp_cli "$dir" core is-installed --allow-root >/dev/null 2>&1; then
    wp_stack_die "WordPress is not installed yet — complete the installer at http://localhost:${WP_PORT}/ first"
  fi

  if wp_stack_multisite_blogs_table_exists "$dir"; then
    wp_stack_die "already Multisite (table ${WP_TABLE_PREFIX:-wp_}blogs exists) — nothing to convert"
  fi

  if [[ -z "$title" ]]; then
    title="$(wp_stack_multisite_run_wp_cli "$dir" option get blogname --allow-root 2>/dev/null || true)"
    title="${title:-$folder_name}"
  fi

  local image
  image="$(wp_stack_multisite_wp_cli_image)"

  cat <<EOF
wp-stack multisite convert — path Multisite only (always WP_MULTISITE_SUBDOMAIN=0)

  project:   ${dir}
  slug:      ${PROJECT_SLUG}
  port:      ${WP_PORT}
  title:     ${title}
  cli image: ${image}

  note: no subdomain / multi-domain option locally (unsupported)

Plan:
  1. wp core multisite-convert --title=… --base=/
  2. set WP_MULTISITE=1 and WP_MULTISITE_SUBDOMAIN=0 in .env
  3. docker compose up -d --force-recreate wordpress
EOF

  if [[ "$yes" -ne 1 ]]; then
    wp_stack_info "dry run — no changes made (pass --yes to apply)"
    return 0
  fi

  wp_stack_info "running core multisite-convert…"
  wp_stack_multisite_run_wp_cli "$dir" core multisite-convert \
    --title="$title" \
    --base=/ \
    --allow-root

  wp_stack_info "writing .env Multisite flags…"
  trockendock_set_env_var "$dir" WP_MULTISITE 1 \
    || wp_stack_die "failed to set WP_MULTISITE in ${dir}/.env"
  trockendock_set_env_var "$dir" WP_MULTISITE_SUBDOMAIN 0 \
    || wp_stack_die "failed to set WP_MULTISITE_SUBDOMAIN in ${dir}/.env"

  # Compose prefers shell env over project .env — stale exports block the flag.
  unset WP_MULTISITE WP_MULTISITE_SUBDOMAIN || true
  wp_stack_info "unset shell WP_MULTISITE WP_MULTISITE_SUBDOMAIN (Compose must read .env)"

  wp_stack_info "recreating wordpress container…"
  ( cd "$dir" && docker compose up -d --force-recreate wordpress )

  wp_stack_info "done — verify http://localhost:${WP_PORT}/ and Network Admin /wp-admin/network/"
}
