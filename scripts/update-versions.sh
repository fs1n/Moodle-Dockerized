#!/usr/bin/env bash
#
# Version check and update for Moodle-Dockerized.
#
# This is the only place in the repository that knows how to find, compare
# and apply PHP and Moodle versions.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

die() {
    echo "Error: $*" >&2
    exit 1
}

usage() {
    cat <<'EOF'
Usage: ./scripts/update-versions.sh COMMAND [php] [moodle]

Commands:
  check              Read the current versions from the Dockerfile and compare
                     them with the latest Moodle release and the PHP version
                     that release supports. No update is reported when the
                     current version is equal to or newer than the latest one.
  update [php] [moodle]
                     Write the requested versions to the Dockerfile,
                     supervisord.conf and the README. Without arguments
                     the detected latest versions are used. A missing PHP
                     version is taken from the release notes of the requested
                     Moodle version. Downgrades and malformed versions are
                     refused.
  help               Show this help.

Version sources:
  - Moodle: the highest final tag vX.Y.Z of https://github.com/moodle/moodle,
    written as XYY (for example 5.3.2 is 503).
  - PHP: the highest version on the "PHP version:" line of
    https://raw.githubusercontent.com/moodle/devdocs/main/general/releases/X.Y.md
    for that Moodle release.

If a source cannot be read or parsed, the command fails with a non-zero exit
status. There are no fallback versions.

Examples:
  ./scripts/update-versions.sh check
  ./scripts/update-versions.sh update
  ./scripts/update-versions.sh update 8.4 503
EOF
}

get_current_php() {
    local current
    [ -f Dockerfile ] || die "Dockerfile not found in ${REPO_ROOT}"
    current="$(grep -oE 'php[0-9]+\.[0-9]+' Dockerfile | head -n 1 | sed 's/^php//' || true)"
    [ -n "$current" ] || die "cannot read the PHP version from Dockerfile"
    printf '%s\n' "$current"
}

get_current_moodle() {
    local current
    [ -f Dockerfile ] || die "Dockerfile not found in ${REPO_ROOT}"
    current="$(grep -oE 'stable[0-9]+' Dockerfile | head -n 1 | sed 's/^stable//' || true)"
    [ -n "$current" ] || die "cannot read the Moodle version from Dockerfile"
    printf '%s\n' "$current"
}

moodle_display() {
    local code="$1"
    printf '%d.%d\n' "$((10#${code} / 100))" "$((10#${code} % 100))"
}

get_latest_moodle() {
    local tags latest major minor patch
    tags="$(git ls-remote --tags --refs https://github.com/moodle/moodle 'refs/tags/v*' 2>/dev/null)" \
        || die "cannot read Moodle tags from https://github.com/moodle/moodle"
    latest="$(printf '%s\n' "$tags" \
        | sed -nE 's#.*refs/tags/v([0-9]+\.[0-9]+\.[0-9]+)$#\1#p' \
        | sort -V \
        | tail -n 1)"
    [ -n "$latest" ] || die "no final Moodle tag vX.Y.Z found at https://github.com/moodle/moodle"

    IFS=. read -r major minor patch <<<"$latest"
    if [ -z "$major" ] || [ -z "$minor" ] || [ -z "$patch" ]; then
        die "cannot parse the Moodle tag '${latest}'"
    fi
    printf '%d\n' "$((10#${major} * 100 + 10#${minor}))"
}

get_php_for_moodle() {
    local code="$1" url document line php
    url="https://raw.githubusercontent.com/moodle/devdocs/main/general/releases/$(moodle_display "$code").md"
    document="$(curl -fsSL --connect-timeout 10 --max-time 30 "$url")" \
        || die "cannot read the Moodle release notes at ${url}"
    line="$(printf '%s\n' "$document" | grep -i -m 1 'PHP version:' || true)"
    [ -n "$line" ] || die "no 'PHP version:' line in ${url}"
    php="$(printf '%s\n' "$line" | grep -oE '[0-9]+\.[0-9]+' | sort -V | tail -n 1)"
    [ -n "$php" ] || die "cannot parse the PHP version from ${url}"
    printf '%s\n' "$php"
}

validate_php() {
    [[ "$1" =~ ^[0-9]+\.[0-9]+$ ]] \
        || die "invalid PHP version '$1' (expected X.Y, for example 8.4)"
}

validate_moodle() {
    [[ "$1" =~ ^[1-9][0-9]{2,}$ ]] \
        || die "invalid Moodle version '$1' (expected the release code, for example 503 for 5.3)"
}

version_gt() {
    local left="$1" right="$2" highest
    [ "$left" != "$right" ] || return 1
    highest="$(printf '%s\n%s\n' "$left" "$right" | sort -V | tail -n 1)"
    [ "$highest" = "$left" ]
}

update_files() {
    local php="$1" moodle="$2" supervisor="docker/supervisor/supervisord.conf" display

    [ -f Dockerfile ] || die "Dockerfile not found in ${REPO_ROOT}"
    sed -i -E "s|php8\.[0-9]+|php${php}|g" Dockerfile
    sed -i -E "s|/8\.[0-9]+/|/${php}/|g" Dockerfile
    sed -i -E "s|stable[0-9]+|stable${moodle}|g" Dockerfile
    sed -i -E "s|latest-[0-9]+|latest-${moodle}|g" Dockerfile

    [ -f "$supervisor" ] || die "${supervisor} not found in ${REPO_ROOT}"
    sed -i -E "s|php-fpm8\.[0-9]+|php-fpm${php}|g" "$supervisor"
    sed -i -E "s|/etc/php/8\.[0-9]+/|/etc/php/${php}/|g" "$supervisor"

    [ -f README.md ] || die "README.md not found in ${REPO_ROOT}"
    display="$(moodle_display "$moodle")"
    sed -i -E "s|PHP-[0-9]+\.[0-9]+-blue|PHP-${php}-blue|g" README.md
    sed -i -E "s|Moodle-[^-]+-green|Moodle-${display}-green|g" README.md
    sed -i -E "s|The image contains Moodle [0-9]+\.[0-9]+ and PHP [0-9]+\.[0-9]+\.|The image contains Moodle ${display} and PHP ${php}.|g" README.md
    sed -i -E "s|ghlix/moodle-dockerized:v[0-9]+\.[0-9]+|ghlix/moodle-dockerized:v${display}|g" README.md

    printf 'Updated Dockerfile, %s and README.\n' "$supervisor"
    printf 'PHP: %s\nMoodle: %s (badge %s)\n' "$php" "$moodle" "$display"
}

cmd_check() {
    local current_php current_moodle latest_moodle latest_php
    local php_update=false moodle_update=false update_available=false

    current_php="$(get_current_php)"
    current_moodle="$(get_current_moodle)"
    latest_moodle="$(get_latest_moodle)"
    latest_php="$(get_php_for_moodle "$latest_moodle")"

    if version_gt "$latest_php" "$current_php"; then
        php_update=true
    fi
    if ((10#${latest_moodle} > 10#${current_moodle})); then
        moodle_update=true
    fi
    if [ "$php_update" = true ] || [ "$moodle_update" = true ]; then
        update_available=true
    fi

    printf 'Current PHP: %s\n' "$current_php"
    printf 'Current Moodle: %s\n' "$current_moodle"
    printf 'Latest PHP: %s\n' "$latest_php"
    printf 'Latest Moodle: %s\n' "$latest_moodle"

    if [ "$update_available" = true ]; then
        printf 'Update available.\n'
    else
        printf 'No update available.\n'
    fi

    # Machine-readable values for the scheduled workflow.
    printf 'current_php=%s\n' "$current_php"
    printf 'current_moodle=%s\n' "$current_moodle"
    printf 'latest_php=%s\n' "$latest_php"
    printf 'latest_moodle=%s\n' "$latest_moodle"
    printf 'php_update=%s\n' "$php_update"
    printf 'moodle_update=%s\n' "$moodle_update"
    printf 'update_available=%s\n' "$update_available"
}

cmd_update() {
    local php_arg="${1:-}" moodle_arg="${2:-}"
    local current_php current_moodle

    current_php="$(get_current_php)"
    current_moodle="$(get_current_moodle)"

    if [ -z "$moodle_arg" ]; then
        moodle_arg="$(get_latest_moodle)"
    fi
    validate_moodle "$moodle_arg"

    if [ -z "$php_arg" ]; then
        php_arg="$(get_php_for_moodle "$moodle_arg")"
    fi
    validate_php "$php_arg"

    if version_gt "$current_php" "$php_arg"; then
        die "refusing to downgrade PHP from ${current_php} to ${php_arg}"
    fi
    if ((10#${moodle_arg} < 10#${current_moodle})); then
        die "refusing to downgrade Moodle from ${current_moodle} to ${moodle_arg}"
    fi

    update_files "$php_arg" "$moodle_arg"
}

main() {
    case "${1:-check}" in
        check)
            cmd_check
            ;;
        update)
            shift
            cmd_update "$@"
            ;;
        help | -h | --help)
            usage
            ;;
        *)
            usage >&2
            exit 1
            ;;
    esac
}

main "$@"
