# Moonrun performance benchmarks

Measure how long a developer waits for the MoonBit core test suite and how
much CPU time and memory each runner uses. Compare **Release** runners on
the same prebuilt **Wasm linear-memory** tests with Moon's **default
concurrency**. Leave the OS file cache alone throughout the experiment.

## Five configurations

| Runner | Cross-process JIT cache | Setup |
| --- | --- | --- |
| V8 | Default | Use the official V8 backend as the baseline. |
| Wasmoon | Off | Set `MOONRUN_JIT_CACHE_DIR=""` explicitly. Unsetting it restores the default cache. |
| Wasmoon | Warm | Set `MOONRUN_JIT_CACHE_DIR` to a private absolute path and `MOONRUN_JIT_CACHE_TRACE=1`. |
| Wasmtime | Off | Leave the engine's compilation cache disabled. |
| Wasmtime | Warm | Configure the engine to use its own prepopulated compilation cache. |

Off means no disk cache reads or writes. An empty directory still incurs
compilation and cache writes. Use that first run only for warm-up. There is
no timed cold-cache group.

## Prepare the runners

Build Wasmoon from this workspace with `moon build moonrun --target native --release`.
Use the same binary for both modes. See the [CLI cache settings](../moonrun/README.md#cross-process-jit-cache).

Build V8 and Wasmtime from the same pinned revision of `moonbitlang/moon`.
Use separate output directories so the two `moonrun` executables coexist.
For example, from the Rust workspace root:

```sh
cargo build --release --locked --target-dir target/v8 -p moonrun --no-default-features --features v8
cargo build --release --locked --target-dir target/wasmtime -p moonrun --no-default-features --features wasmtime
```

**Wasmtime prerequisite.** At `bfc3989d3`, the stock Wasmtime build above
only supports the off group. The workspace disables Wasmtime's default
features and the runner never configures a cache. For the paired comparison,
enable the Wasmtime dependency's `cache` feature in a benchmark copy and
configure `Config::cache` before creating the engine. Select `None` or
`Some(cache)` in the same Release binary, keeping Cranelift settings fixed.
Record the patch and lockfile changes. The Wasmoon environment variables
have no effect on Wasmtime.

## Run the comparison

1. Copy one SDK's `moonbitlang/core` sources into a scratch directory using
   the exclusions in [the core acceptance script](../scripts/test-moonrun-core.sh).
   Run the commands below from that copy. Omit `-j` throughout.

   ```sh
   export MOON_WORK=off
   moon test --target wasm --release --build-only
   ```

2. Record the top-level test module list and SHA-256 hashes of all generated
   Wasm files. Reuse these artifacts for every configuration and verify the
   hashes again after timing. Keep runner builds and guest compilation outside
   the measurements.
3. Populate each warm cache separately with one untimed full pass. Start
   fresh processes for every subsequent pass. Count Wasmoon's `JIT cache hit`
   and `JIT cache miss` lines. Instrument Wasmtime's cache hits and misses
   around module compilation. Check the counts against the top-level module
   list on every warm run. Flag misses or missing evidence and withhold a
   warm result until reuse is verified.
4. Run five rounds, one configuration at a time. Start with the table order
   and move the first entry to the end after each round. This gives each
   configuration each position once. Set the cache options for the current
   run only. On macOS, with `RUNNER` set to the absolute executable path:

   ```sh
   MOONRUN_OVERRIDE="$RUNNER" /usr/bin/time -lp moon test --target wasm --release
   ```

5. Save the order, exit status, test totals, skipped tests, failure names,
   cache counts and logs for each run. Compare failures against V8. Distinguish
   shared failures from runner-specific ones and disclose incomplete runs.
   If unrelated workload interferes, repeat the entire affected round in
   the same order and retain both sets of measurements with the reason.

## Check the effect of a slow test

Keep the full suite as the baseline. To investigate the previously observed
compression outlier, skip only `compress output matches the original framing byte for byte`
in `compress/zlib/frame_wbtest.mbt` in a separate core copy. Identify it by
name because test indices can change. Apply `#skip`, prebuild again and repeat
the same five configurations. Verify one additional skip, the same module
list and matching Wasm hashes. Disclose any artifact differences.

Compare wall time and CPU time separately. Record the last active modules
while concurrency falls. A CPU-heavy test can overlap with another module's
I/O or timer waits, so the change in suite wall time cannot establish the
duration of the skipped test.

## Report

Deliver a single self-contained interactive HTML file. Include:

- Five individual measurements per group, medians, ranges and a selectable
  baseline. Compute relative change as `(median / baseline median - 1) × 100%`.
  Compare each warm mode with its own uncached result as well as V8.
- Wall time (`real`), cumulative CPU seconds (`user + sys`) and peak process-tree
  RSS. Sample the tree about every 20 ms, sum RSS at each instant, then take
  the maximum. Shared pages can be counted more than once.
- Per-round RSS and concurrency traces, cache hit counts and disk usage,
  failure differences, reruns and any full-suite versus single-skip comparison.
- Hardware, OS, toolchain and core versions, runner commits and hashes,
  commands and build options. Explain which differences persist across
  rounds and where variability or test failures limit the conclusions.
