#!/bin/sh
# 双路同组同时命中冲突 · 冲突拒交策略验证
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"
RTL="rtl/addr_decoder.v rtl/tag_array.v rtl/data_array.v rtl/repl_lru.v rtl/hit_arbiter.v rtl/wb_buffer.v rtl/refill_fsm.v rtl/maint_engine.v rtl/perf_counters.v rtl/bus_watchdog.v rtl/line_checksum.v rtl/waycache_top.v"
# 拒交为默认策略，不带策略宏；冷启动复跑共用同一脚本
iverilog -g2005 -I rtl -o "$OUT/wayclash_reject.vvp" $RTL tb/tb_wayclash_policy.v
vvp "$OUT/wayclash_reject.vvp" 2>&1 | tee "$OUT/wayclash_reject.log"
grep -q "SIM_PASS wayclash_reject" "$OUT/wayclash_reject.log"
