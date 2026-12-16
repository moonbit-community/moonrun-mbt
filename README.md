# moonrun

A native MoonBit WebAssembly runner powered by Wasmoon.

## Modules

- [moonrun](moonrun/README.md): the CLI and embedding library.
- [moonrun-sqlite3](moonrun-sqlite3/README.md): native SQLite bindings for the host.

## Development

Run workspace commands from the repository root:

```sh
moon check --deny-warn
moon build
moon test
moon info
moon fmt
```

Run a Wasm program or compare the runner with the official moonrun:

```sh
moon run moonrun -- program.wasm -- argument
bash scripts/test-moonrun.sh
```

Run the [ecosystem tests](tests/README.md#ecosystem-projects) with
`moon run tests/run.mbtx` and the [upstream compatibility tests](tests/README.md#upstream-moonrun-compatibility)
with `moon run tests/official.mbtx`.

On macOS, run the [performance benchmarks](benchmark/README.md) with
`moon run benchmark/run.mbtx` or select workloads with
`moon run benchmark/run.mbtx -- x typst-render`.

## License

[Apache-2.0](LICENSE).
