#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -eq 0 ]; then
  printf 'Usage: bash scripts/test-moonrun-core.sh <toolchain-core-directory> [wasm|wasm-gc ...]\n' >&2
  exit 2
fi
core="$(cd "$1" && pwd)"
shift
targets=("$@")
if [ "${#targets[@]}" -eq 0 ]; then
  targets=(wasm wasm-gc)
fi
for target in "${targets[@]}"; do
  case "$target" in
    wasm|wasm-gc) ;;
    *) printf 'Unsupported core target: %s\n' "$target" >&2; exit 2 ;;
  esac
done

cd "$(dirname "$0")/.."
moon version --all
moon build moonrun --target native --release
official="$(command -v moonrun)"
runner="$PWD/_build/native/release/build/moonbit-community/moonrun/moonrun.exe"
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT

# Use unmodified source from the selected toolchain and rebuild its tests.
# Installed interfaces and build caches must not enter the test baseline.
tar -cf - --exclude=.git --exclude=_build --exclude=target \
  --exclude=.mooncakes --exclude='*.mi' --exclude='*.core' \
  --exclude=symbols.jsonl -C "$core" . | tar -xf - -C "$scratch"

for target in "${targets[@]}"; do
  printf 'Official core baseline (%s): %s\n' "$target" "$core"
  MOON_WORK=off MOONRUN_OVERRIDE="$official" \
    moon -C "$scratch" test --target "$target" -j 4
  # Reuse the same artifacts and the official test driver's result handling,
  # including expected panics, snapshots, and the library's skipped tests.
  printf 'MoonBit moonrun core comparison (%s)\n' "$target"
  MOON_WORK=off MOONRUN_OVERRIDE="$runner" \
    moon -C "$scratch" test --target "$target" -j 4
done
