# Moonrun benchmarks

On macOS, install the MoonBit SDK, Git, Rust 1.95.0 and Xcode Command Line
Tools. With `moon`, `cargo` and `rustc` on your PATH, run from the repository root

```sh
moon run benchmark/run.mbtx --target native
```

The script builds Release runners and prebuilds the SDK's core Wasm tests.
It rotates five configurations over five rounds at Moon's default concurrency.
V8 uses its defaults. Wasmoon and Wasmtime each run with the disk cache
disabled and with a verified warm cache. Warm-up passes are excluded.

To also repeat the comparison with just the zlib framing test skipped, run

```sh
moon run benchmark/run.mbtx --target native --compare-zlib
```

Open the printed `_build/benchmark/run.*/report.html` offline to compare
wall time, CPU time, memory, cache hits and test failures. Inspect the logs
beside it if a run fails. A completed benchmark can include failing tests.

Each run checks out `moonbitlang/moon` at `bfc3989d3` in a temporary clone.
Set `MOON_REPO` to a local clone containing that commit to avoid downloading
the repository. The [Wasmtime cache patch](wasmtime.patch) applies only to
the temporary clone. Both Wasmtime modes use the same binary.
