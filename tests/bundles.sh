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

# a part that is not the one that was exported is refused, before it runs
refused() { # refused WHAT
  if "$host" "$work/echo.bundle" -- > "$work/out" 2>&1; then fail "$1 was run"; fi
  grep -q "$2" "$work/out" || { cat "$work/out"; fail "$1 failed for another reason"; }
  if grep -q "hello from OL" "$work/out"; then fail "$1 had effects"; fi
}
cp -r "$work/echo.parts" "$work/exported"
others=("$work"/json.parts/*.wasm)
for part in "$work"/echo.parts/*.wasm; do cp "${others[0]}" "$part"; done
refused "a changed part" "not the one that was exported"
rm -f "$work"/echo.parts/*.wasm
refused "a missing part" "missing bundle part"
rm -r "$work/echo.parts"; ln -s "$work/exported" "$work/echo.parts"
refused "a part behind a symbolic link" "must be a directory"
rm "$work/echo.parts"; mv "$work/exported" "$work/echo.parts"
is 'hello from OL' "$("$host" "$work/echo.bundle" --)" "echo, restored"
sed '1s/OLHEADLESS4/OLHEADLESS3/' "$work/echo.bundle" > "$work/old.bundle"
if "$host" "$work/old.bundle" -- > "$work/out" 2>&1; then fail "an older bundle was run"; fi
grep -q "export it again" "$work/out" || fail "an older bundle failed for another reason"
echo "bundles: the examples check, export and run; changed, missing and moved parts are refused"
