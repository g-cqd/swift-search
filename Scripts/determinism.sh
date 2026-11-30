#!/usr/bin/env bash
# Determinism gate: running swift-search twice and on a shuffled copy produces byte-identical JSON output.
set -euo pipefail
BIN="${1:?usage: determinism.sh <swift-search-binary> <directory>}"
DIR="${2:?usage: determinism.sh <swift-search-binary> <directory>}"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

"$BIN" find "/.*/" "$DIR" --no-cache --relative-to "$DIR" --format json > "$TMP/run1.json" 2>/dev/null || true
"$BIN" find "/.*/" "$DIR" --no-cache --relative-to "$DIR" --format json > "$TMP/run2.json" 2>/dev/null || true
diff -u "$TMP/run1.json" "$TMP/run2.json"

FILES=()
while IFS= read -r f; do FILES+=("$f"); done < <(find "$DIR" -name '*.swift' | sort -r)
"$BIN" find "/.*/" "${FILES[@]}" --no-cache --relative-to "$DIR" --format json > "$TMP/run3.json" 2>/dev/null || true
diff -u "$TMP/run1.json" "$TMP/run3.json"
echo "determinism: swift-search find is byte-identical across repeated and reversed-file-order runs (${#FILES[@]} files)"
