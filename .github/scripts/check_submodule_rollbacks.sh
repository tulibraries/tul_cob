#!/usr/bin/env bash
set -euo pipefail

base=${1:?usage: check_submodule_rollbacks.sh BASE HEAD}
head=${2:?usage: check_submodule_rollbacks.sh BASE HEAD}
workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
failed=0
count=0

changes=$(git diff --ignore-submodules=none --raw --no-abbrev --no-renames --diff-filter=M "$base" "$head")

while IFS=$'\t' read -r meta path; do
  read -r old_mode new_mode old new _ <<< "$meta"
  [[ "$old_mode" == ":160000" && "$new_mode" == "160000" ]] || continue

  key=$(git config --blob "$head:.gitmodules" --get-regexp '^submodule\..*\.path$' |
    awk -v path="$path" '$2 == path { print $1 }')
  url=$(git config --blob "$head:.gitmodules" --get "${key%.path}.url")
  count=$((count + 1))
  repo="$workdir/$count"
  git clone --quiet --bare --filter=blob:none "$url" "$repo"

  result=0
  git -C "$repo" merge-base --is-ancestor "$old" "$new" || result=$?
  case "$result" in
    0)
      echo "OK: $path moves forward from ${old:0:7} to ${new:0:7}"
      ;;
    1)
      echo "::error::$path moves from ${old:0:7} to ${new:0:7}, which does not include the current commit. Restore the pointer to ${old:0:7}."
      failed=1
      ;;
    *)
      echo "::error::Could not compare ${old:0:7} and ${new:0:7} for $path."
      failed=1
      ;;
  esac
done <<< "$changes"

[[ "$count" -gt 0 ]] || echo "No submodule pointer changes."
exit "$failed"
