# Moonrun integration tests

Run from the repository root with Git and the MoonBit SDK on your PATH.
Pull requests and manual CI runs execute the upstream suite on macOS and
the ecosystem comparisons on Linux. The root `moon test` also checks
guest stack unwinding on all three CI platforms.

## Ecosystem projects

Run `moon update` first to refresh the registry index. The script uses
`moon fetch --no-update` for all six published modules.

```sh
# All six projects
moon run tests/run.mbtx

# Selected projects
moon run tests/run.mbtx -- sqlite3.mbt openseek
moon run tests/run.mbtx -- x cmark.mbt typst toml
```

| Selector | Upstream tests | Targets |
| --- | --- | --- |
| `sqlite3.mbt` | `moonbit-community/sqlite3` with async descriptor leak checks | wasm |
| `openseek` | `moonbitlang/openseek` main module, including agent, session, CLI and MCP tests | wasm |
| `x` | `moonbitlang/x` | wasm, wasm-gc |
| `cmark.mbt` | `moonbit-community/cmark` | wasm, wasm-gc |
| `typst` | `moonbitlang/typst` and a CLI render of [sample.typ](sample.typ) | wasm |
| `toml` | `moonbit-community/toml` workspace including the TOML conformance tests | wasm, wasm-gc |

OpenSeek's layout test expects `cmd/viz_app/e2e` from a sibling module.
The script creates that empty directory in the temporary copy and leaves
workspace discovery enabled for the nested `moon check` tests.

[run.mbtx](run.mbtx) pins the upstream versions and builds this repository's
Release runner. For each target it runs `moon test -j 1` with the installed
`moonrun`, then twice with the local runner using a fresh JIT cache. Each
run must succeed and report the same test totals, including skips and
unsupported tests. The script checks for a cache miss on the first local
run and only hits on the second.

The Typst check also compiles the Release CLI, disables system font discovery
and compares the generated SVG files byte for byte. The script removes the
temporary project copies, build outputs and JIT caches when it exits.

## Upstream moonrun compatibility

[official.mbtx](official.mbtx) runs the MoonBit ports in [official/](official/).
They use the original MoonBit projects and WebAssembly text fixtures from
[moonrun's Rust tests](https://github.com/moonbitlang/moon/tree/bfc3989d3d58c99d5a9c1f5afc0e4b2e720b8f02/crates/moonrun/tests)
and the corresponding [async submodule](https://github.com/moonbitlang/async/tree/d53eadfc623d343edaf01f0b11dad28badcb1274).
The script checks out both revisions in a temporary directory and removes
it on exit. To fetch from a local clone, set `MOON_REPO` to its absolute
path with `third_party/moonbitlang_async` initialized.

```sh
# Build and test the local Release CLI
moon run tests/official.mbtx

# Use the installed moonrun for CLI cases
moon run tests/official.mbtx -- --reference

# Forward a moon test filter
moon run tests/official.mbtx -- -f '*SIGINT*'
moon run tests/official.mbtx -- --reference -f '*SIGINT*'
```

Both modes run embedding tests against the local MoonBit runtime. The CLI
cases include nested `moon test` invocations via `MOONRUN_OVERRIDE`.
Failures return a nonzero exit status, including differences in diagnostics.
This suite has its own workspace so the root `moon test` stays independent
of the upstream checkouts.

Coverage includes CLI arguments, the test driver, stack traces, async I/O,
SQLite, memory sanitizer reports, policies, WASI, host imports and module
reuse. Concurrent HTTP guests run in separate CLI processes. The port
does not cover Rust-specific scheduling, virtual process trees, IPC,
Moon handoff or Windows-specific integration tests.
