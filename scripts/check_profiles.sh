#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
COUNT=0
for f in "$ROOT"/configs/profiles/*/profile.cfg; do
  if [ -f "$f" ]; then
    COUNT=$((COUNT + 1))
  fi
done
if [ "$COUNT" -lt 26 ]; then
  echo "PROFILE_FAIL expected_at_least_26 got=$COUNT"
  exit 1
fi

# 双路冲突两种互斥处置策略目录必须齐备
MISSING=""
for p in wayclash_reject wayclash_way0; do
  if [ ! -d "$ROOT/policies/$p" ]; then
    MISSING="$MISSING $p"
  fi
done
if [ -n "$MISSING" ]; then
  echo "PROFILE_FAIL missing_policies:$MISSING"
  exit 1
fi

echo "PROFILE_PASS count=$COUNT policies=2"
