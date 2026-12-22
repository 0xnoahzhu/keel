#!/bin/zsh
# Headless off-screen Light & Dark UI snapshot runner (Rule 15: zero windows, zero audio, zero ~/Library access).
# Usage: zsh scripts/snapshot.sh [output-folder] [--only <name> ...]
set -euo pipefail

RAW_OUT="${1:-.build/snapshots}"
if [ $# -ge 1 ]; then
  shift
fi

mkdir -p "$RAW_OUT"
OUT_DIR="$(cd "$RAW_OUT" && pwd)"

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

mkdir -p "$REPO_ROOT/.build/module-cache"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$REPO_ROOT/.build/module-cache}"
export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-$REPO_ROOT/.build/module-cache}"

swift build --disable-sandbox --jobs 4 -Xswiftc -warnings-as-errors --product KeelApp
BIN_DIR="$(swift build --disable-sandbox --jobs 4 -Xswiftc -warnings-as-errors --show-bin-path)"

exec "$BIN_DIR/KeelApp" --snapshot "$OUT_DIR" "$@"
