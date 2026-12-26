#!/usr/bin/env bash
# Builds this repository against the pinned outcome-lang (Linux).
#
#   tools/build.sh              the host (ol-headless), the exporter and the compiler (ol)
#   tools/build.sh test         the host's checks, and the examples exported and run
#   tools/build.sh TARGET...    those dune targets
#
# Needs OCaml 5 with dune, zarith, sqlite3, digestif and yojson (opam), SQLite's
# header, curl, and WASMTIME_DIR naming Wasmtime's C API (without it everything
# builds, but nothing can run a bundle).
# OUTCOME_LANG=DIR takes outcome-lang from a clone in DIR instead of fetching it.
set -euo pipefail
cd "$(dirname "$0")/.."
tools/outcome-lang.sh
dune=(dune)
command -v dune >/dev/null || dune=(opam exec -- dune)
targets=(headless/main.exe headless_build/export.exe outcome-lang/runtime/bin/ol.exe)
case "${1:-}" in
  "") exec "${dune[@]}" build "${targets[@]}" ;;
  test) shift; "${dune[@]}" build "${targets[@]}" @headless/runtest "$@"; exec tests/bundles.sh ;;
  *) exec "${dune[@]}" build "$@" ;;
esac
