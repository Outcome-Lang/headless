#!/usr/bin/env bash
# Puts the pinned outcome-lang (outcome-lang.pin) at ./outcome-lang, where the
# root dune file takes its libraries, compiler and standard modules from.
#
#   tools/outcome-lang.sh                fetches the commit from the pin's repository
#   OUTCOME_LANG=DIR tools/outcome-lang.sh    takes it from a clone in DIR (only read)
#
# It is a copy without outcome-lang's own dune-project, so that its libraries
# are this project's to use, and with this repository's std/ among its standard
# modules; it is not a checkout to work in.
set -euo pipefail
cd "$(dirname "$0")/.."
pin() { sed -n "s/^$1=//p" outcome-lang.pin; }
commit=$(pin commit)
repository=$(pin repository)
dir=outcome-lang
if [ "$(cat "$dir/.pinned" 2>/dev/null || true)" != "$commit" ]; then
  if [ -e "$dir" ] && [ ! -f "$dir/.pinned" ]; then
    echo "$dir is there and is not this script's copy of the pin: move it away" >&2
    exit 1
  fi
  rm -rf "$dir.new"
  mkdir "$dir.new"
  if [ -n "${OUTCOME_LANG:-}" ]; then from=$OUTCOME_LANG; at=$commit
  else
    from=$dir.new/.fetched; at=FETCH_HEAD
    git init -q "$from"
    git -C "$from" fetch -q --depth 1 "$repository" "$commit"
  fi
  git -C "$from" archive "$at" runtime std scripts LICENSE | tar -x -C "$dir.new"
  rm -rf "$dir.new/.fetched" "$dir.new/runtime/dune-project"
  echo "$commit" > "$dir.new/.pinned"
  rm -rf "$dir"
  mv "$dir.new" "$dir"
fi
cp std/*.ol "$dir/std/"
# what this repository needs of it
for need in runtime/bin/ol.ml runtime/core/oc_core.ml runtime/codec/cdio.ml runtime/wasmrt/wasmrt.ml; do
  [ -f "$dir/$need" ] || { echo "outcome-lang $commit has no $need" >&2; exit 1; }
done
echo "outcome-lang $commit is at $dir"
