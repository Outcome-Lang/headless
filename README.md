# outcome-lang-headless

Experimental headless OS-effect runtime (`olhost`), bundle exporter (`headless_build`), narrowed core slice (`headless_core`), and `std/headless.ol` extracted from [`outcome-lang`](https://github.com/the-rooster/outcome-lang) at commit `cc5247a`.

## Layout

| Path | Contents |
| --- | --- |
| `headless/` | `olhost` OS-effect host (filesystem, SQLite, processes, sockets, HTTP, framing) and checks (see [headless/README.md](headless/README.md)) |
| `headless_core/` | Narrowed OCaml core slice build rules |
| `headless_build/` | Bundle exporter and specialization passes (`export`, `narrow`) |
| `std/headless.ol` | Event/effect contract declarations for headless OL apps |
| `examples/headless/` | `echo.ol` and `json.ol` example apps |
| `outcome-lang.pin`, `tools/` | The outcome-lang commit this is built against, and the scripts that fetch it and build |
| `tests/bundles.sh` | Checks, exports and runs the examples, and tampers with a bundle |

## Building

```sh
tools/build.sh          # the host, the exporter and ol, against the pinned outcome-lang
tools/build.sh test     # the host's checks, and the examples as bundles
```

This runs on Linux. It needs OCaml 5 with dune, zarith, sqlite3, digestif and yojson, SQLite's header (`libsqlite3-dev`), curl 7.76 or later, and `WASMTIME_DIR` naming [Wasmtime's C API](https://github.com/bytecodealliance/wasmtime/releases) (48.0.12 is what CI uses; the pinned `outcome-lang` still names an older one, which has known security problems): without it everything builds, but no bundle can run.

It fetches the outcome-lang commit named in `outcome-lang.pin` to `./outcome-lang` (`OUTCOME_LANG=DIR` takes it from a clone in `DIR`; while outcome-lang is private, one of the two needs access to it).

## Status

Experimental. Depends on core `outcome-lang` libraries (`oc_core`, `ollang`, `olcodec`, `girwasm`, `wasmrt`) for bundle export and Wasm execution.

## License

MIT — see [LICENSE](LICENSE).
