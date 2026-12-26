# Headless OL runtime (experimental)

The headless runtime runs an OL application through the experimental Wasm backend.
Application decisions and protocol handling belong in OL. This library provides
reusable operating-system effects; it contains no model-provider, agent-tool,
conversation, approval, or compaction policy.

Build from the repository's root (Linux; README.md there says what is needed):

    tools/build.sh
    tools/build.sh test
    OL_STD=outcome-lang/std _build/default/headless_build/export.exe examples/headless/echo.ol /tmp/echo
    _build/default/headless/main.exe /tmp/echo.bundle --mount temp=/tmp --

Create the destination directory before exporting. Keep the generated .bundle
and .parts/ together. The exporter also writes compiled modules to cache/; the
host uses them, or any cache, only when OL_HOST_CACHE names the directory, and
compiles the modules itself otherwise.
OL_HOST_TRACE=1 logs event kinds and request IDs, without arguments or content.
OL_HOST_METRICS=1 reports tick count, peak Wasm memory, and Linux peak process RSS.

## Execution and verification

std/headless.ol defines tagged events, checked raw input contracts, and effect
outputs. An application emits host_request(rid, id, operation, arguments) with
JSON arguments. The result arrives in a later tick as host_result and JSON
pointer fields in host_field. Compound values are available as JSON text;
strings are decoded strings. The event.emit operation queues an application
event with a fixed kind and a corresponding <kind>_raw input relation.

The exporter folds closed expressions and prunes rules that cannot match each
event kind/request ID. It loads one Wasm module at a time. These two optimization
passes are **not proved compiler passes**. The bundle retains the original,
unspecialized program. Before releasing any effect, the runner compares the
entire next state and output database against the extracted reference evaluator.
A trap, invalid input, exhausted evaluation fuel, or disagreement stops execution.
An exit tick suppresses all OS requests, including ones derived alongside an
error. Equal immutable reference syntax is shared without changing expressions;
the exporter checks structural equality before serializing it.

Use fixed event kinds and request IDs. Unknown event/ID combinations fail closed.
Each application must run ol check --fresh --strict as part of its build.
This verifies its declared and inferred OL properties under the input contracts;
it does not prove the behavior of processes, filesystems, HTTP servers, or SQL.
The Wasm fallback primitives remain experimental. The compiler's memo_body
is identity in Rocq; extraction memoizes pure loop-body compilation by type.

## Effect interface

| Operations | Purpose |
| --- | --- |
| system.info, environment | Process information, mounts, explicitly named environment variables |
| console.read, console.write | Bounded terminal input/output |
| json.decode, json.read | Strict JSON decoding, optional pointer selection and file byte limit |
| file.read, file.write, file.remove, file.stat, file.digest | Bounded files; writes/removals support an expected SHA-256 or missing-file precondition |
| file.list, file.search, file.mkdir | Bounded directory walking and literal search |
| blob.put, blob.capture, blob.restore | Content-addressed snapshots and compare-and-swap restoration |
| lock.acquire, lock.release | Nonblocking OS advisory locks, released on process death |
| db.open, db.query, db.script, db.batch, db.backup, db.close | SQLite with bound parameters, atomic batches, and bounded results |
| process.exec, process.run, process.collect | Shell commands or literal argv; foreground/background execution |
| process.start, socket.listen, stream.write, stream.next, stream.finish, stream.close | JSONL, text-line, or Content-Length streams; Unix sockets |
| http.request, http.start | Bounded HTTP or streamed response lines through curl |
| buffer.append, buffer.take | Bounded byte buffers |
| temp.directory, temp.remove, hash.sha256 | Owned temporary directories and hashing |

ports.ml is the canonical argument schema and bounds for each operation.
Capabilities use mount:relative/path. Traversal, NULs, and symlink components
are refused. Mounts can name existing files as well as directories. Process
execution has the permissions of the host process; capability paths are not an
OS sandbox. Run untrusted applications inside an appropriate OS/container boundary.

SQL works on the database it was opened for. SQLite itself (an authorizer on
every connection, host_stubs.c) refuses ATTACH, DETACH, VACUUM, load_extension
and every PRAGMA but those that describe a table; db.backup makes a copy.

HTTP requests go to public addresses. A name is looked up once, every address
it has must be public, and curl connects to those; a name that does not resolve
is refused. No proxy is used and no .curlrc is read. http.request follows
redirects only when asked ("redirects": true), at most five, each checked in
the same way; at another origin only Accept, Accept-Language, Content-Type and
User-Agent go along, and 301, 302 and 303 are followed with GET.
OL_HEADLESS_ALLOW_INTERNAL=HOST:PORT,... lists internal endpoints a program may
use as well. OL_HEADLESS_ALLOW_PRIVATE_NET=1 turns the check off, and lets curl
use the proxy that http_proxy and the like name. This guards the HTTP effects,
not what a command that the program runs may reach.

Commands (process.*) get PATH, HOME, USER, LOGNAME, SHELL, LANG, LANGUAGE, LC_*,
TERM, TMPDIR, TZ and the names of certificate files from the host's environment,
and the names in OL_HOST_ENV_ALLOW=NAME,..., which are also the only ones the
environment operation tells. OL_HOST_ENV_INHERIT=1 gives commands all of it.

## Resource bounds and trusted surface

The host retains at most 8 streams, 8 databases, 8 buffers, 8 owned temporary
directories, 16 locks, and 4 background jobs. A tick has a 16 MiB Wasm memory
ceiling, a 5-second Wasm deadline, and 1,000,000 reference-evaluator fuel units.
State/output limits are 4,096/128 facts; the event queue holds at most 128 events.
Frames are at most 1 MiB. A stream with 128 frames or 2 MiB waiting is not read
until stream.next takes one, so its source waits; a frame past its limit ends
that stream, and stream.next says why.
The JSON field image is bounded by 4,096 fields and 2 MiB. Encoding overhead
counts toward these limits. Individual operations may impose smaller limits.

SQLite disables mmap and uses a 512 KiB page cache per database, bounded query
results, and a 256 MiB database ceiling. Process output is capped at 32 KiB. A
command is done when it has ended and nothing holds its output any more; what is
left of its process group is ended then, as it is on a timeout. A process that
starts a session of its own (setsid) leaves the group and stays. Filesystem compare-and-swap checks prevent common
lost updates but are not a proof of atomicity against hostile filesystem races.

The OCaml runtime, extracted evaluator, Wasmtime and C bindings, JSON parser,
SQLite, curl, operating system, and compiled artifacts are trusted. Bundles are
read by the proved codec (outcome-lang's theories/Codec.v) and name each part's
SHA-256, which the host checks before it compiles the part. That finds a damaged
or mixed-up export. It is not a signature: whoever can write the bundle can
write its digests too. Compiled caches are native code in Wasmtime's own format
and are not checked. Load only trusted build artifacts, and keep bundles and
caches outside model-writable workspaces.

There is no Python runtime or custom Rust host. Wasmtime itself is an upstream
dependency; building its C API may require its own Rust toolchain.

