#!/bin/sh
# 双路同组同时命中冲突 · 冲突听路零策略验证
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"
RTL="rtl/addr_decoder.v rtl/tag_array.v rtl/data_array.v rtl/repl_lru.v rtl/hit_arbiter.v rtl/wb_buffer.v rtl/refill_fsm.v rtl/maint_engine.v rtl/perf_counters.v rtl/bus_watchdog.v rtl/line_checksum.v rtl/waycache_top.v"
iverilog -g2005 -I rtl -DWC_WAYCLASH_WAY0 -o "$OUT/wayclash_way0.vvp" $RTL tb/tb_wayclash_policy.v
vvp "$OUT/wayclash_way0.vvp" 2>&1 | tee "$OUT/wayclash_way0.log"
grep -q "SIM_PASS wayclash_way0" "$OUT/wayclash_way0.log"
