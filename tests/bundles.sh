#!/usr/bin/env bash
# Checks the examples, exports them, and runs them as bundles (tools/build.sh test).
# Needs the built host, exporter and compiler, and Wasmtime (WASMTIME_DIR).
set -euo pipefail
cd "$(dirname "$0")/.."
host=$PWD/_build/default/headless/main.exe
export=$PWD/_build/default/headless_build/export.exe
ol=$PWD/_build/default/outcome-lang/runtime/bin/ol.exe
export OL_STD=$PWD/outcome-lang/std
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
for app in echo json; do
  "$ol" check "examples/headless/$app.ol" > "$work/$app.check" 2>&1 || { cat "$work/$app.check"; fail "$app.ol does not check"; }
  "$export" "examples/headless/$app.ol" "$work/$app" > "$work/$app.export" 2>&1 || { cat "$work/$app.export"; fail "$app.ol is not exported"; }
done
is() { # is EXPECTED ACTUAL WHAT
  [ "$1" = "$2" ] || fail "$3: expected '$1', got '$2'"
}
is 'hello from OL' "$("$host" "$work/echo.bundle" --)" "echo"
is '"a\"b\u0000"' "$("$host" "$work/json.bundle" -- 'a"b')" "json"
echo "bundles: the examples check, export and run"
