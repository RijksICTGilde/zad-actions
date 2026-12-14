#!/usr/bin/env bash
# SPDX-License-Identifier: EUPL-1.2
# Deleting GHCR container versions by tag pattern.
# Source this file from composite action steps.

# Split a whitespace-separated tag pattern string into one pattern per line.
# Not `read -ra`: that stops at the first newline and would drop every pattern after it.
#
# Usage: tag_patterns <patterns>
tag_patterns() {
  printf '%s' "$1" | tr -s '[:space:]' '\n' | grep -v '^$' || true
}

# A pattern matches a whole tag: '*' stands for any run of characters, every other
# character is literal, so 'pr-1-*' reaches 'pr-1-20261201-abc' but not 'pr-10-abc'.
#
# Usage: container_version_ids <listing-json> <pattern>...
container_version_ids() {
  local listing="$1"
  shift
  # The patterns reach jq as arguments and are escaped there, so no tag or pattern can
  # smuggle in a regex. --paginate hands jq one array per page, which '.[]' reads in turn.
  printf '%s' "$listing" | jq -r '
    def esc: gsub("(?<c>[^a-zA-Z0-9_-])"; "\\\(.c)");
    def to_regex: split("*") | map(esc) | join(".*");
    ("^(" + ([$ARGS.positional[] | to_regex] | join("|")) + ")$") as $re
    | .[]
    | select((.metadata.container.tags? // []) | any(test($re)))
    | .id' --args "$@"
}

# Sets CONTAINER_DELETED_COUNT and CONTAINER_FAILED ("true", "false").
#
# Usage: delete_container_versions <org> <package> <patterns> <package-fallback> [leftover-hint]
#
# package-fallback 'true' answers GHCR's refusal to delete the last tagged version by
# deleting the whole package. That cannot be undone, so it is only done when the caller
# named exactly one tag, never under a pattern.
# shellcheck disable=SC2034  # CONTAINER_DELETED_COUNT and CONTAINER_FAILED are read by the sourcing script
delete_container_versions() {
  local org="$1" package="$2" patterns_string="$3" package_fallback="$4" hint="${5:-}"
  CONTAINER_DELETED_COUNT=0
  CONTAINER_FAILED="false"

  local patterns
  mapfile -t patterns < <(tag_patterns "$patterns_string")
  if [ "${#patterns[@]}" -eq 0 ]; then
    echo "::warning::No tag pattern given for '$package'; nothing to delete${hint:+. $hint}"
    CONTAINER_FAILED="true"
    return 0
  fi

  local exact_tag="false"
  if [ "${#patterns[@]}" -eq 1 ] && [ "${patterns[0]#*\*}" = "${patterns[0]}" ]; then
    exact_tag="true"
  fi

  local listing versions version_id delete_output
  # --paginate because the first page is only the 30 newest versions, and a package with
  # main builds has far more than that.
  if ! listing=$(gh api "orgs/$org/packages/container/$package/versions?per_page=100" --paginate 2>/dev/null); then
    echo "::warning::Could not list the container versions of '$package'${hint:+. $hint}"
    CONTAINER_FAILED="true"
    return 0
  fi
  if ! versions=$(container_version_ids "$listing" "${patterns[@]}" 2>/dev/null); then
    echo "::warning::Could not read the container versions of '$package'${hint:+. $hint}"
    CONTAINER_FAILED="true"
    return 0
  fi
  if [ -z "$versions" ]; then
    echo "No version of '$package' matches: ${patterns[*]}"
    return 0
  fi

  for version_id in $versions; do
    if delete_output=$(gh api "orgs/$org/packages/container/$package/versions/$version_id" -X DELETE 2>&1); then
      echo "Deleted container version $version_id of '$package'"
      CONTAINER_DELETED_COUNT=$((CONTAINER_DELETED_COUNT + 1))
      continue
    fi
    printf '%s\n' "$delete_output"

    if ! printf '%s' "$delete_output" | grep -q "You cannot delete the last tagged version"; then
      echo "::warning::Failed to delete container version $version_id of '$package'${hint:+. $hint}"
      CONTAINER_FAILED="true"
      continue
    fi
    if [ "$package_fallback" != "true" ] || [ "$exact_tag" != "true" ]; then
      echo "::warning::Container version $version_id is the last tagged version of '$package';" \
        "deleting the whole package is not safe for a tag pattern, so it is left behind${hint:+. $hint}"
      CONTAINER_FAILED="true"
      continue
    fi

    echo "Version $version_id is the last tagged version of '$package'; deleting the package instead"
    if gh api "orgs/$org/packages/container/$package" -X DELETE 2>&1; then
      echo "Deleted package '$package'"
      CONTAINER_DELETED_COUNT=$((CONTAINER_DELETED_COUNT + 1))
    else
      echo "::warning::Failed to delete package '$package'${hint:+. $hint}"
      CONTAINER_FAILED="true"
    fi
  done
}

# Whether a tag pattern string holds at least one pattern and nothing but usable ones.
# The patterns end up in log lines, so no character may forge a workflow command.
#
# Usage: valid_tag_patterns <patterns>
valid_tag_patterns() {
  local patterns pattern
  mapfile -t patterns < <(tag_patterns "$1")
  [ "${#patterns[@]}" -gt 0 ] || return 1
  for pattern in "${patterns[@]}"; do
    case "$pattern" in
      *[!a-zA-Z0-9._*-]*) return 1 ;;
    esac
  done
  return 0
}
