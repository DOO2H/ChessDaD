#!/bin/bash
# Fail if any function in src/core has a stack frame larger than 16 KB.
# iOS GCD worker threads have a 512 KB stack; large frames caused the v1.0.9 Chrome SIGBUS.
set -euo pipefail
cd "$(dirname "$0")/.."
LIMIT=16384
CXX_BIN="${CXX_BIN:-clang++}"
TARGET_FLAGS="${TARGET_FLAGS:-}"
SDK_FLAGS="${SDK_FLAGS:-}"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
fail=0
: > "$TMP/warn.txt"
: > "$TMP/err.txt"
for f in src/core/*.cpp; do
  # shellcheck disable=SC2086
  "$CXX_BIN" $TARGET_FLAGS $SDK_FLAGS -std=c++17 -O2 -DNDEBUG -DIS_64BIT -DNNUE_EMBEDDING_OFF \
    -Isrc/core -Ithird_party/stockfish/src -Wframe-larger-than=$LIMIT -Werror=frame-larger-than \
    -c "$f" -o "$TMP/$(basename "$f").o" 2>>"$TMP/err.txt" || fail=1
  # shellcheck disable=SC2086
  "$CXX_BIN" $TARGET_FLAGS $SDK_FLAGS -std=c++17 -O2 -DNDEBUG -DIS_64BIT -DNNUE_EMBEDDING_OFF \
    -Isrc/core -Ithird_party/stockfish/src -Wframe-larger-than=1 \
    -c "$f" -o "$TMP/$(basename "$f").sizes.o" 2>>"$TMP/warn.txt" || true
done
echo "Largest stack frames in src/core (limit ${LIMIT} bytes):"
python3 - "$TMP/warn.txt" <<'PY'
import re,sys
rows=[]
for line in open(sys.argv[1], errors="replace"):
    m=re.search(r"stack frame size of (\d+) bytes in function '([^']+)'", line)
    if m:
        rows.append((int(m.group(1)), m.group(2)))
rows.sort(reverse=True)
for size,name in rows[:12]:
    print(f"{size:8d}  {name}")
over=[r for r in rows if r[0] > 16384]
print(f"functions measured: {len(rows)}; over 16384: {len(over)}")
PY
if [ "$fail" -ne 0 ]; then
  echo "FRAME CHECK FAILED" >&2
  cat "$TMP/err.txt" >&2
  exit 1
fi
echo "FRAME CHECK PASSED"
