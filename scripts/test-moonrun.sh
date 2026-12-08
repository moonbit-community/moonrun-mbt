#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
moon build moonrun --target native --release
moon build moonrun/acceptance --target native --release
runner="$PWD/_build/native/release/build/moonbit-community/moonrun/moonrun.exe"
fixtures="$PWD/moonrun/fixtures"
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
selection='main.mbt:0-3'
status=0
MOONRUN_INHERITED_POLICY=unsupported "$runner" --version > "$scratch/actual" 2> "$scratch/error" || status=$?
test "$status" -eq 2
status=0
"$runner" > "$scratch/actual" 2> "$scratch/error" || status=$?
test "$status" -eq 2
for size in 0 -1 invalid 9223372036854775807; do
  status=0
  "$runner" --stack-size="$size" ignored.wasm > "$scratch/actual" 2> "$scratch/error" || status=$?
  test "$status" -eq 2
done
status=0
"$runner" --stack-size > "$scratch/actual" 2> "$scratch/error" || status=$?
test "$status" -eq 2
status=0
"$runner" --policy deny.json ignored.wasm > "$scratch/actual" 2> "$scratch/error" || status=$?
test "$status" -eq 1
targets=("$@")
if [ "${#targets[@]}" -eq 0 ]; then
  targets=(wasm wasm-gc)
fi

for target in "${targets[@]}"; do
  case "$target" in
    wasm|wasm-gc) ;;
    *) printf 'Unsupported fixture target: %s\n' "$target" >&2; exit 2 ;;
  esac
  MOON_WORK=off moon -C "$fixtures" build --target "$target" --debug
  MOON_WORK=off moon -C "$fixtures" test --build-only --target "$target" --debug
  program="$fixtures/_build/$target/debug/build/plain/plain.wasm"
  status=0
  moonrun "$program" -- --flag '中文' > "$scratch/expected" || status=$?
  test "$status" -eq 17
  status=0
  "$runner" "$program" -- --flag '中文' > "$scratch/actual" || status=$?
  test "$status" -eq 17
  cmp "$scratch/expected" "$scratch/actual"

  status=0
  "$runner" --stack-size 1024 --no-stack-trace "$program" -- --flag '中文' > "$scratch/actual" || status=$?
  test "$status" -eq 17
  cmp "$scratch/expected" "$scratch/actual"
  status=0
  "$runner" --stack-size=1024 "$program" -- --flag '中文' > "$scratch/actual" || status=$?
  test "$status" -eq 17
  cmp "$scratch/expected" "$scratch/actual"

  # A leading response file expands once, with the inline suffix kept literal.
  printf '\357\273\277"%s" -- "two words" "" @literal' "${program#"$PWD/"}" > "$scratch/args"
  status=0
  moonrun "$program" -- 'two words' '' @literal --no-stack-trace > "$scratch/expected" || status=$?
  test "$status" -eq 17
  status=0
  response_path="$scratch/args"
  if command -v cygpath >/dev/null; then response_path="$(cygpath -w "$response_path")"; fi
  "$runner" "@$response_path" --no-stack-trace > "$scratch/actual" || status=$?
  test "$status" -eq 17
  cmp "$scratch/expected" "$scratch/actual"

  program="$fixtures/_build/$target/debug/build/files_core/files_core.wasm"
  mkdir "$scratch/files"
  moonrun "$program" "$scratch/files" > "$scratch/expected"
  "$runner" "$program" "$scratch/files" > "$scratch/actual"
  cmp "$scratch/expected" "$scratch/actual"
  rmdir "$scratch/files"

  # The core async library supports the linear-memory Wasm backend.
  if [ "$target" = wasm ]; then
    program="$fixtures/_build/$target/debug/build/async_timers/async_timers.wasm"
    moonrun "$program" > "$scratch/expected"
    "$runner" "$program" > "$scratch/actual"
    cmp "$scratch/expected" "$scratch/actual"

    program="$fixtures/_build/$target/debug/build/sqlite/sqlite.wasm"
    MOONBIT_ASYNC_CHECK_FD_LEAK=1 moonrun "$program" "$scratch/sqlite-official.db" > "$scratch/expected"
    MOONBIT_ASYNC_CHECK_FD_LEAK=1 "$runner" "$program" "$scratch/sqlite-candidate.db" > "$scratch/actual"
    cmp "$scratch/expected" "$scratch/actual"

    program="$fixtures/_build/$target/debug/build/async_fs/async_fs.wasm"
    mkdir "$scratch/async-files"
    moonrun "$program" "$scratch/async-files" > "$scratch/expected"
    "$runner" "$program" "$scratch/async-files" > "$scratch/actual"
    cmp "$scratch/expected" "$scratch/actual"
    rmdir "$scratch/async-files"

    program="$fixtures/_build/$target/debug/build/async_process/async_process.wasm"
    moonrun "$program" > "$scratch/expected" 2> "$scratch/expected-errors"
    "$runner" "$program" > "$scratch/actual" 2> "$scratch/actual-errors"
    cmp "$scratch/expected" "$scratch/actual"
    cmp "$scratch/expected-errors" "$scratch/actual-errors"
    "$PWD/_build/native/release/build/moonbit-community/moonrun/acceptance/acceptance.exe" "$program" process
    program="$fixtures/_build/$target/debug/build/async_process_failure/async_process_failure.wasm"
    "$PWD/_build/native/release/build/moonbit-community/moonrun/acceptance/acceptance.exe" "$program" process-failure
    program="$fixtures/_build/$target/debug/build/async_process_exit/async_process_exit.wasm"
    "$PWD/_build/native/release/build/moonbit-community/moonrun/acceptance/acceptance.exe" "$program" process-exit
    program="$fixtures/_build/$target/debug/build/async_process_output/async_process_output.wasm"
    "$PWD/_build/native/release/build/moonbit-community/moonrun/acceptance/acceptance.exe" "$program" process-output
    program="$fixtures/_build/$target/debug/build/async_policy/async_policy.wasm"
    official="$(command -v moonrun)"
    printf '%s\n' '{"fs":{"read":["."]},"env":{"from_host":["*"]},"process":{"spawn":true}}' > "$scratch/parent-policy.json"
    printf '%s\n' '[fs]' 'read = ["."]' '[env]' 'from_host = ["*"]' '[process]' 'spawn = true' > "$scratch/parent-policy.toml"
    printf '%s\n' '// policy:' '//   fs:' '//     read: ["."]' '//   env:' '//     from_host: ["*"]' '//   process:' '//     spawn: true' '///|' 'fn main {}' > "$scratch/parent-policy.mbtx"
    printf '%s\n' '{"fs":{"read":["*"],"write":["*"]},"process":{"spawn":true}}' > "$scratch/child-policy.json"
    # Each CLI reads the .mbtx syntax it supports; the grants are identical.
    printf '%s\n' '---' 'permission(' '  fs: { "read": ["."] },' '  env: { "from_host": ["*"] },' '  process: { "spawn": true },' ')' '---' 'fn main {}' > "$scratch/official-policy.mbtx"
    printf '%s\n' '{"fs":{"write":["*",{"glob":"!forbidden"}]},"process":{"spawn":true}}' > "$scratch/glob-parent.json"
    for parent in "$runner" "$official"; do
      for child in "$runner" "$official"; do
        cp "$child" "$scratch/moonrun.exe"
        "$parent" --policy "$scratch/glob-parent.json" "$program" "$scratch/moonrun.exe" "$program" "$scratch/child-policy.json" "$scratch/forbidden"
        cp "$child" "$scratch/moonx.exe"
        for format in json toml mbtx; do
          policy="$scratch/parent-policy.$format"
          if [ "$format" = mbtx ] && [ "$parent" = "$official" ]; then
            policy="$scratch/official-policy.mbtx"
          fi
          "$parent" --policy "$policy" "$program" "$scratch/moonx.exe" "$program" "$scratch/child-policy.json" "$scratch/forbidden"
        done
      done
    done
    test ! -e "$scratch/forbidden"
    printf '%s\n' '{"fs":{"write":["*"]},"process":{"spawn":true}}' > "$scratch/writable-parent.json"
    cp "$runner" "$scratch/moonx.exe"
    "$runner" --policy "$scratch/writable-parent.json" "$program" "$scratch/moonx.exe" "$program" "$scratch/parent-policy.json" "$scratch/forbidden-by-child"
    test ! -e "$scratch/forbidden-by-child"
    program="$fixtures/_build/$target/debug/build/async_orphan/async_orphan.wasm"
    "$PWD/_build/native/release/build/moonbit-community/moonrun/acceptance/acceptance.exe" "$program" orphan

    program="$fixtures/_build/$target/debug/build/async_watch/async_watch.wasm"
    moonrun "$program" > "$scratch/expected"
    "$runner" "$program" > "$scratch/actual"
    cmp "$scratch/expected" "$scratch/actual"

    program="$fixtures/_build/$target/debug/build/async_stdio/async_stdio.wasm"
    "$PWD/_build/native/release/build/moonbit-community/moonrun/acceptance/acceptance.exe" "$program"

    # Core exposes the TLS server to its own white-box tests.
    core="$(dirname "$(command -v moonc)")/../lib/core"
    mkdir "$scratch/core"
    tar -cf - --exclude=.git --exclude=_build --exclude=target --exclude=.mooncakes \
      --exclude='*.mi' --exclude='*.core' --exclude=symbols.jsonl -C "$core" . | tar -xf - -C "$scratch/core"
    cp scripts/fixtures/tls_transfer_wbtest.mbt "$scratch/core/async/tls/"
    for engine in "$official" "$runner"; do
      (cd "$scratch/core" && MOON_WORK=off MOONBIT_ASYNC_CHECK_FD_LEAK=1 MOONRUN_OVERRIDE="$engine" \
        moon test async/tls/tls_transfer_wbtest.mbt --target wasm)
    done

    program="$fixtures/_build/$target/debug/build/async_net/async_net.wasm"
    moonrun "$program" > "$scratch/expected"
    "$runner" "$program" > "$scratch/actual"
    cmp "$scratch/expected" "$scratch/actual"
    "$PWD/_build/native/release/build/moonbit-community/moonrun/acceptance/acceptance.exe" "$program" network
    program="$fixtures/_build/$target/debug/build/async_net_cancel/async_net_cancel.wasm"
    "$PWD/_build/native/release/build/moonbit-community/moonrun/acceptance/acceptance.exe" "$program" cancel
  fi

  program="$fixtures/_build/$target/debug/test/plain/plain.internal_test.wasm"
  moonrun --test-args "$selection" "$program" > "$scratch/expected"
  "$runner" --test-args "$selection" "$program" > "$scratch/actual"
  cmp "$scratch/expected" "$scratch/actual"
done
printf 'moonrun acceptance passed for: %s\n' "${targets[*]}"
