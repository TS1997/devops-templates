#!/usr/bin/env bash
# Usage: find-repo.sh OWNER/REPO
# Prints the path of a local checkout whose origin is OWNER/REPO (any host or SSH alias).
set -euo pipefail

want="${1:?Usage: find-repo.sh OWNER/REPO}"
want="$(tr '[:upper:]' '[:lower:]' <<<"${want%.git}")"
# e.g. TS1997/devops-templates -> DEVOPS_TEMPLATES_DIR
var="$(tr 'a-z.-' 'A-Z__' <<<"${want#*/}")_DIR"

matches() {
  local url
  url="$(git -C "$1" remote get-url origin 2>/dev/null)" || return 1
  url="$(tr '[:upper:]' '[:lower:]' <<<"${url%.git}")"
  [[ "$url" == *[:/]"$want" ]]
}

git_dirs() {
  find "$1" -maxdepth "$2" \
    \( -name node_modules -o -name .cache -o -name .local -o -name .direnv -o -name .devenv -o -name vendor \) -prune \
    -o -name .git -prune -print 2>/dev/null | sed 's|/\.git$||'
}

candidates() {
  if [[ -n "${!var:-}" ]]; then
    echo "${!var}"
  fi
  local top
  if top="$(git rev-parse --show-toplevel 2>/dev/null)"; then
    git_dirs "$(dirname "$top")" 2
  fi
  if [[ -n "${REPOS_ROOT:-}" ]]; then
    git_dirs "$REPOS_ROOT" 3
  fi
  git_dirs "$HOME" 4
}

while IFS= read -r dir; do
  if matches "$dir"; then
    echo "$dir"
    exit 0
  fi
done < <(candidates)

echo "No local checkout of $1 found; set $var or REPOS_ROOT, or ask the user." >&2
exit 1
