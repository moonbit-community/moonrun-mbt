# Moonrun benchmarks

On macOS, install the MoonBit SDK, Git, Rust 1.95.0 and Xcode Command Line
Tools. Put `moon`, `cargo` and `rustc` on your PATH and run `moon update`
from the repository root to refresh the registry index.

```sh
# All eight workloads
moon run benchmark/run.mbtx

# One or more workloads
moon run benchmark/run.mbtx -- core
moon run benchmark/run.mbtx -- sqlite3.mbt openseek x cmark.mbt typst toml
moon run benchmark/run.mbtx -- typst typst-render

# Core with and without the zlib framing test
moon run benchmark/run.mbtx -- --compare-zlib

# List the selectors
moon run benchmark/run.mbtx -- --help
```

`core` uses the installed SDK. The six [ecosystem projects](../tests/README.md#ecosystem-projects)
use the same pinned versions and environment as the correctness tests.
`openseek` runs the published `moonbitlang/openseek` main module, including
tests that wait for background tasks and timeouts. Each project runs on
the linear-memory Wasm target. `typst-render` separately times the prebuilt
Typst CLI compiling [sample.typ](../tests/sample.typ) to SVG with system
fonts disabled. Every output must match the warm-up SVG byte for byte.

Selectors can be combined and duplicates run once. `--compare-zlib` adds
both core runs to the selection. On its own it runs only that pair.

The script builds Release runners and prebuilds each workload before timing
it. It rotates four configurations over five rounds at Moon's default
concurrency. V8 and Wasmtime use the official runner's defaults. Wasmoon
runs with its JIT cache disabled and with a verified warm cache. Each
workload has its own cache and an excluded warm-up pass.

Open the printed `_build/benchmark/run.*/report.html` offline. The overview
sums median wall times across selected workloads, excluding the extra zlib
comparison. Select a workload to inspect wall time, CPU time, memory,
cache hits and failures. Each workload directory contains raw logs, module
hashes and `rows.json`. A completed benchmark can include failing tests.

Each run checks out `moonbitlang/moon` at `bfc3989d3` in a temporary clone.
Set `MOON_REPO` to a local clone containing that commit to avoid downloading
the runner repository.
