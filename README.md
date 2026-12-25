# outcome-lang-headless

Experimental headless OS-effect runtime (`olhost`), bundle exporter (`headless_build`), narrowed core slice (`headless_core`), and `std/headless.ol` extracted from [`outcome-lang`](https://github.com/outcome-lang/outcome-lang) at commit `cc5247a`.

## Layout

| Path | Contents |
| --- | --- |
| `headless/` | `olhost` OS-effect host (filesystem, SQLite, processes, sockets, HTTP, framing) and checks (see [headless/README.md](headless/README.md)) |
| `headless_core/` | Narrowed OCaml core slice build rules |
| `headless_build/` | Bundle exporter and specialization passes (`export`, `narrow`) |
| `std/headless.ol` | Event/effect contract declarations for headless OL apps |
| `examples/headless/` | `echo.ol` and `json.ol` example apps |

## Status

Extracted cleanly from `outcome-lang@cc5247a`. Depends on core `outcome-lang` libraries (`oc_core`, `ollang`, `olcodec`, `girwasm`, `wasmrt`) for bundle export and Wasm execution.

## License

MIT — see [LICENSE](LICENSE).
