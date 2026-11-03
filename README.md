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

## License

[Apache-2.0](LICENSE).
