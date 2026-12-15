# moonrun

A native MoonBit WebAssembly runner using Wasmoon's JIT compiler. This module is under development and does not yet replace the official moonrun.

Run it from the workspace root:

```sh
moon run moonrun -- program.wasm -- argument
moon run moonrun -- --test-args 'main.mbt:0-3' tests.wasm
```

The root package is the CLI. The `moonbit-community/moonrun/runtime` package provides `Module::from_bytes`, `Module::load_file`, and synchronous `Module::run`. Each run has fresh guest state, arguments, environment, working directory, and optional standard-stream callbacks. Guest termination returns `Completed`, `Exited(code)`, `Signaled(signal)`, or `Trapped(message)` without exiting the embedding process. Invalid input and setup failures raise errors. Execution blocks the calling thread and does not require an async event loop. Native workers own blocking jobs; guest async scheduling remains inside the Wasm module. An optional `RunControl`, with a polling callback, forwards signals to one guest without installing process-wide signal handlers. Polling takes place during host calls and event-bus waits. Pure Wasm loops run without interruption from the embedding callback. The CLI relays signals while the guest subscribes to them and otherwise leaves their handling to the operating system.

Implemented interfaces include character output, core environment and filesystem imports, JS strings, `ffi-bytes`, SQLite, TLS, Wasm exceptions, WASI Preview 1, the MoonBit test-driver protocol, and MoonBit async timers, worker jobs, file I/O, directory operations and watchers, TCP/UDP sockets, DNS, process spawning and waiting, pipes, readiness events, and Windows completion records. Guest event-bus waits use independent native storage and cancellable waits. Pending jobs retain their resources until completion or cancellation acknowledgement; host reference values are retained until the run ends.

Policies can be supplied through `--policy <PATH>` or `Policy::load_file`. A `.mbtx` file uses YAML from its leading `// policy:` comment block. Other files use JSON when their extension is `.json` or their first non-whitespace character is `{`, and TOML otherwise. `Policy::from_json` also accepts JSON directly. All formats share the same schema and deny core/async filesystem, network, environment, and process access by default. Filesystem roots are resolved relative to the policy file, or to `--policy-source-dir` when supplied. Direct child `moonrun` and `moonx` invocations inherit version 3 policy restrictions. If the child supplies `--policy`, each operation must be allowed by both policies, and the child policy provisions its environment. The reader also accepts legacy MoonBit policy transfers. Filesystem grants include literal roots, `"*"`, and whole-path glob rules such as `{"glob":"src/**/*.mbt"}`. A leading `!` in a glob excludes matching paths from that policy group. WASI Preview 1 checks file opens and directory operations against the filesystem policy and the directory capability. Open regular files retain their acquired access after a rename. Allowing a process to spawn grants that process the host user's ambient access; it is not an operating-system sandbox. SQLite file access follows the filesystem policy. As in the Rust runner, SQL authorization rejects ATTACH, DETACH, and PRAGMA statements other than encoding.

Unsupported imports fail explicitly. Use `--stack-size <KiB>` to configure the native guest stack (16 MiB by default), and `--no-stack-trace` to omit guest frames from trap messages.

## Cross-process JIT cache

The CLI caches Wasmoon native code by default. Each process still validates the Wasm binary and creates a fresh instance with its own imports, memory and globals. Wasmoon checks the input digest, target and compiler settings before reuse. A missing or invalid entry triggers compilation. Failed cache writes do not prevent execution. Runs with an explicit or inherited policy skip the cache.

| Platform | Default directory |
| --- | --- |
| macOS | `~/Library/Caches/moonrun-jit` |
| Linux | `$XDG_CACHE_HOME/moonrun-jit` or `~/.cache/moonrun-jit` |
| Windows | `%LOCALAPPDATA%\moonrun-jit` |

Set `MOONRUN_JIT_CACHE_DIR` to an absolute path to override the directory. An empty value disables caching. Use a dedicated, trusted directory that only your account can modify. The CLI creates it as mode 0700 on Unix and uses inherited permissions on Windows. It skips unsuitable directories. To see hits and misses on stderr for the current runner, set `MOONRUN_JIT_CACHE_TRACE=1`.

The CLI occasionally checks the cache size after a miss and removes the oldest artifacts first above a soft 1 GiB limit. To clear the cache, remove the dedicated directory while runners are idle.

Embedders can call the asynchronous `Module::load_file_cached(path, cache_dir=dir)` with an existing trusted directory. It returns `(module, cache_hit)`. The caller manages the directory and its size. The synchronous `Module::load_file` and `Module::from_bytes` do not use the disk cache.

## Acceptance tests

The acceptance script builds unmodified MoonBit fixtures and compares output and exit status with the installed official runner:

```sh
bash scripts/test-moonrun.sh
```
