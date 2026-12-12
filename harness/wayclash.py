"""双路同组同时命中冲突：策略定义、仿真解析与翻转核验。

两种互斥处置规则：
  wayclash_reject —— 双路冲突拒交：告警灯点亮，且不得交付任何成品数据字；
  wayclash_way0   —— 冲突听路零：告警灯点亮，并按路零数据字正常交付读数。

仅有一路正常命中的常规查表路径不受本策略影响，维持原有交付口径。
"""

from __future__ import annotations

import os

from harness import log_parser, runner

POLICY_LABELS = {
    "wayclash_reject": "双路冲突拒交",
    "wayclash_way0": "冲突听路零",
}

RULE_TEXT = {
    "reject": "双路冲突拒交：冲突当拍点亮告警灯，且不得向外吐出任何成品数据字",
    "way0": "冲突听路零：冲突当拍点亮告警灯，并按路零数据字正常交出读数",
}

DEFAULT_POLICY = "wayclash_reject"

# 四档冲突样本的规范标签（与 tb 输出一致）
SAMPLE_ORDER = ["front_set0", "middle_set7", "both_dirty_set12"]
SAMPLE_LABELS = {
    "front_set0": "靠前组号冲突（第 0 组）",
    "middle_set7": "居中组号冲突（第 7 组）",
    "both_dirty_set12": "同组两路皆脏冲突（第 12 组）",
    "normal_single": "常规单路命中对照（第 5 组）",
}


def active_policy() -> str:
    """当前取用的冲突处置策略，可用环境变量 WAYCLASH_POLICY 翻转。"""
    val = (os.environ.get("WAYCLASH_POLICY") or "").strip().lower()
    if val in runner.WAYCLASH_POLICIES:
        return val
    return DEFAULT_POLICY


def policy_rule(code: str) -> str:
    return runner.WAYCLASH_POLICIES[code]["rule"]


def policy_meta(code: str | None = None) -> dict:
    code = code or active_policy()
    info = runner.WAYCLASH_POLICIES[code]
    rule = info["rule"]
    return {
        "code": code,
        "label": info["label"],
        "rule": rule,
        "rule_text": RULE_TEXT[rule],
        "deliver": rule == "way0",
        "lamp": True,
        "script": info["script"],
        "log": info["log"],
    }


def parse_clash(log: str) -> list[dict]:
    return log_parser.parse_tagged_lines(log, "CLASH")


def parse_single(log: str) -> list[dict]:
    return log_parser.parse_tagged_lines(log, "SINGLE")


def policy_log_ok(log: str) -> bool:
    return ("SIM_PASS wayclash_reject" in log) or ("SIM_PASS wayclash_way0" in log)


def load_policy(code: str | None = None, force_run: bool = False) -> tuple[bool, str, dict]:
    """读取（必要时现场重跑）某策略的冲突仿真日志。"""
    code = code or active_policy()
    info = runner.WAYCLASH_POLICIES[code]
    log = runner.read_run_log(info["log"])
    ok = policy_log_ok(log)
    if force_run or not log:
        ok, log = runner.run_script(info["script"])
    return ok, log, policy_meta(code)


def sample_rows(log: str, meta: dict) -> list[dict]:
    """把冲突仿真日志里的三档冲突样本规整为展示行。"""
    rows = []
    for item in parse_clash(log):
        label = item.get("label", "")
        delivered = item.get("delivered", "0") == "1"
        rdata = item.get("rdata", "0x00000000")
        lamp = item.get("lamp", "0") == "1"
        rule_ok = (lamp is True) and (delivered == meta["deliver"])
        rows.append(
            {
                "label": label,
                "label_cn": SAMPLE_LABELS.get(label, label),
                "set": item.get("set", "—"),
                "addr": item.get("addr", ""),
                "hit": item.get("hit", "0"),
                "lamp": lamp,
                "delivered": delivered,
                "rdata": rdata,
                "confcnt": item.get("confcnt", "0"),
                "rule_ok": rule_ok,
            }
        )
    return rows


def single_row(log: str) -> dict | None:
    items = parse_single(log)
    if not items:
        return None
    item = items[-1]
    return {
        "label": "normal_single",
        "label_cn": SAMPLE_LABELS["normal_single"],
        "set": item.get("set", "5"),
        "hit": item.get("hit", "0") == "1",
        "lamp": item.get("lamp", "0") == "1",
        "delivered": item.get("delivered", "0") == "1",
        "rdata": item.get("rdata", ""),
        "confcnt": item.get("confcnt", "0"),
    }


def conflict_count(log: str) -> int:
    """缓存概貌页统计的冲突条数：以冲突计数终值为准。"""
    rows = parse_clash(log)
    if rows:
        try:
            return int(rows[-1].get("confcnt", "0"))
        except ValueError:
            return len(rows)
    items = log_parser.parse_summary(log)
    try:
        return int(items.get("conflicts", "0"))
    except ValueError:
        return 0


def flip_report(force_run: bool = False) -> dict:
    """把处置规则翻转，核对靠前/居中组号冲突样本有无成品字须同步对调。

    同时覆盖冷启动重跑：force_run 时两种策略均现场重新编译并执行。
    冷启动重跑后须与常态读取的结论完全一致（规则不随重跑漂移）。
    """
    results = {}
    for code in ("wayclash_reject", "wayclash_way0"):
        ok, log, meta = load_policy(code, force_run=force_run)
        by_label = {r["label"]: r for r in sample_rows(log, meta)}
        results[code] = {"ok": ok, "meta": meta, "samples": by_label}

    rej = results["wayclash_reject"]
    w0 = results["wayclash_way0"]
    flips = []
    consistent = rej["ok"] and w0["ok"]
    for label in ("front_set0", "middle_set7"):
        r = rej["samples"].get(label)
        w = w0["samples"].get(label)
        if not r or not w:
            consistent = False
            flips.append({"label": label, "label_cn": SAMPLE_LABELS.get(label, label), "flip": False})
            continue
        # 拒交不交付、听路零交付，两者必须相反
        flip = (r["delivered"] is False) and (w["delivered"] is True)
        # 两种策略都必须点亮告警灯
        lamp_ok = r["lamp"] and w["lamp"]
        flips.append(
            {
                "label": label,
                "label_cn": SAMPLE_LABELS.get(label, label),
                "flip": flip and lamp_ok,
                "reject_delivered": r["delivered"],
                "way0_delivered": w["delivered"],
                "reject_rdata": r["rdata"],
                "way0_rdata": w["rdata"],
                "lamp_ok": lamp_ok,
            }
        )
        consistent = consistent and flip and lamp_ok

    return {
        "ok": consistent,
        "policies": results,
        "flips": flips,
        "cold": bool(force_run),
    }


def cold_start_agrees() -> dict:
    """冷启动重跑冲突样本后，核验终评结论仍认准同一套规则。

    对比常态读取与现场重跑两种取数方式下，三档冲突样本的
    （告警灯、成品字有无、规则一致性）三元组是否逐档一致。
    """
    steady = flip_report(force_run=False)
    cold = flip_report(force_run=True)

    def _pat(code: str, rep: dict) -> list[tuple]:
        samples = rep["policies"].get(code, {}).get("samples", {})
        return [
            (lbl, samples.get(lbl, {}).get("lamp"), samples.get(lbl, {}).get("delivered"))
            for lbl in SAMPLE_ORDER
        ]

    stable = True
    detail = []
    for code in ("wayclash_reject", "wayclash_way0"):
        a = _pat(code, steady)
        b = _pat(code, cold)
        same = a == b
        stable = stable and same
        detail.append({"policy": code, "steady": a, "cold": b, "same": same})

    return {
        "ok": stable and cold["ok"] and steady["ok"],
        "steady_ok": steady["ok"],
        "cold_ok": cold["ok"],
        "detail": detail,
    }

