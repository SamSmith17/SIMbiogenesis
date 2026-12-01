"""F-008 Phase 0, M2: how fast and how good a local model is at proposing
automation rules from a short brief (plans/LOCAL_AI_OPTIMIZER_PLAN.md §3.2).

    python tools/optimizer/ollama_rule_spike.py --brief <brief.json> [--models qwen3:14b,gemma4:latest] [--runs 20]

The brief is a JSON file: {"text": "<the ~500-token brief>", "targets": {"L1": "Heater", ...},
"tanks": {"T1": "Cistern", ...}, "rules": {"R1": "...", ...}}. The model answers in a fixed
JSON schema (Ollama's `format`), 5 ideas a call, `think: false`. Each idea goes through a
Python mirror of the planned OptimizerGuard. Prints per model: tokens/s, seconds a call,
the share of ideas that pass, and the share that are distinct. Localhost only.
Stdlib only, like tools/i18n/translate.py.
"""
import argparse
import json
import sys
import time
import urllib.request

TEMPLATES = ["time_window", "soc_shed", "solar_surplus", "tank_band", "temp_gate", "disable_rule"]

SYSTEM = (
    "You help run an off-grid site. You suggest automation rules for its loads and machines. "
    "Answer only with JSON in the given schema: exactly 5 ideas, each one rule from a template. "
    "Use only the target, tank and rule names listed in the brief. Times are hours of the day "
    "(0-23.75, quarter hours). Percentages are battery or tank fill. Watts are solar power. "
    "Each idea's 'why' is one plain sentence, under 160 characters, about the problem it fixes. "
    "Give five different ideas.\n"
    "Templates and their params:\n"
    "- time_window: on_at, off_at (hours), weekdays (list of 0-6, empty = every day)\n"
    "- soc_shed: off_below_pct (10-90), on_above_pct (more than off_below_pct + 5, up to 95), for_min (0-60)\n"
    "- solar_surplus: on_above_w (200-20000), soc_above_pct (50-100), off_below_w (less than on_above_w)\n"
    "- tank_band: tank, on_below_pct (5-90), off_above_pct (more than on_below_pct + 5, up to 100)\n"
    "- temp_gate: on_above_c (-10 to 45), off_below_c (below on_above_c - 1), after (hour), before (hour)\n"
    "- disable_rule: rule\n"
)


def schema(brief: dict) -> dict:
    targets = list(brief.get("targets", {}).keys()) or ["L1"]
    tanks = list(brief.get("tanks", {}).keys()) or ["none"]
    rules = list(brief.get("rules", {}).keys()) or ["none"]
    num = {"type": "number"}
    params = {"type": "object", "properties": {
        "on_at": num, "off_at": num, "weekdays": {"type": "array", "items": {"type": "integer"}},
        "off_below_pct": num, "on_above_pct": num, "for_min": num,
        "on_above_w": num, "soc_above_pct": num, "off_below_w": num,
        "tank": {"type": "string", "enum": tanks}, "on_below_pct": num, "off_above_pct": num,
        "on_above_c": num, "off_below_c": num, "after": num, "before": num,
        "rule": {"type": "string", "enum": rules},
    }}
    idea = {"type": "object", "properties": {
        "why": {"type": "string"},
        "template": {"type": "string", "enum": TEMPLATES},
        "target": {"type": "string", "enum": targets},
        "params": params,
    }, "required": ["why", "template", "target", "params"]}
    return {"type": "object", "properties": {"ideas": {"type": "array", "items": idea,
            "minItems": 5, "maxItems": 5}}, "required": ["ideas"]}


def _num(p: dict, k: str):
    v = p.get(k)
    return float(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def _in(v, lo, hi):
    return v is not None and lo <= v <= hi


def guard(idea: dict, brief: dict) -> str:
    """'' = fine, else why it is refused (mirror of the planned OptimizerGuard)."""
    if not isinstance(idea, dict):
        return "not an object"
    t = idea.get("template")
    if t not in TEMPLATES:
        return "unknown template"
    if idea.get("target") not in brief.get("targets", {}):
        return "unknown target"
    why = str(idea.get("why", ""))
    if not why.strip() or len(why) > 160:
        return "why missing or too long"
    p = idea.get("params")
    if not isinstance(p, dict):
        return "no params"
    if t == "time_window":
        a, b = _num(p, "on_at"), _num(p, "off_at")
        if not (_in(a, 0, 23.75) and _in(b, 0, 23.75)) or a == b:
            return "bad hours"
        wd = p.get("weekdays", [])
        if not isinstance(wd, list) or any(not isinstance(x, int) or x < 0 or x > 6 for x in wd):
            return "bad weekdays"
    elif t == "soc_shed":
        lo, hi = _num(p, "off_below_pct"), _num(p, "on_above_pct")
        if not _in(lo, 10, 90) or not _in(hi, lo + 5 if lo is not None else 0, 95):
            return "bad battery band"
        if p.get("for_min") is not None and not _in(_num(p, "for_min"), 0, 60):
            return "bad for_min"
    elif t == "solar_surplus":
        on, soc, off = _num(p, "on_above_w"), _num(p, "soc_above_pct"), _num(p, "off_below_w")
        if not _in(on, 200, 20000) or not _in(soc, 50, 100):
            return "bad surplus thresholds"
        if off is not None and not off < on:
            return "off not below on"
    elif t == "tank_band":
        if p.get("tank") not in brief.get("tanks", {}):
            return "unknown tank"
        lo, hi = _num(p, "on_below_pct"), _num(p, "off_above_pct")
        if not _in(lo, 5, 90) or not _in(hi, lo + 5 if lo is not None else 0, 100):
            return "bad tank band"
    elif t == "temp_gate":
        on, off = _num(p, "on_above_c"), _num(p, "off_below_c")
        if not _in(on, -10, 45) or off is None or not off < on - 1:
            return "bad temperatures"
    elif t == "disable_rule":
        if p.get("rule") not in brief.get("rules", {}):
            return "unknown rule"
    return ""


def key_of(idea: dict) -> str:
    p = idea.get("params", {}) if isinstance(idea.get("params"), dict) else {}
    rounded = {k: (round(v) if isinstance(v, float) else v) for k, v in sorted(p.items())}
    return json.dumps([idea.get("template"), idea.get("target"), rounded], sort_keys=True)


def chat(url: str, model: str, brief: dict, history: str) -> dict:
    user = brief["text"] + ("\n\nAlready tried:\n" + history if history else "")
    body = {"model": model, "stream": False, "think": False, "format": schema(brief),
            "options": {"temperature": 0.7, "num_ctx": 8192},
            "messages": [{"role": "system", "content": SYSTEM}, {"role": "user", "content": user}],
            "keep_alive": "10m"}
    req = urllib.request.Request(url.rstrip("/") + "/api/chat", data=json.dumps(body).encode("utf-8"),
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=900) as r:
        return json.loads(r.read())


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--brief", required=True)
    ap.add_argument("--models", default="qwen3:14b,gemma4:latest")
    ap.add_argument("--runs", type=int, default=20)
    ap.add_argument("--url", default="http://127.0.0.1:11434")
    ap.add_argument("--out", default="")
    a = ap.parse_args()
    host = a.url.split("//", 1)[-1].split("/", 1)[0].split(":")[0]
    if host not in ("127.0.0.1", "localhost", "::1", "[::1]"):
        print("refused: the model must run on this machine (localhost)")
        return 2
    with open(a.brief, encoding="utf-8") as f:
        brief = json.load(f)
    results = {}
    for model in [m.strip() for m in a.models.split(",") if m.strip()]:
        calls = []
        seen = set()
        n_ideas = n_pass = n_distinct = n_bad_json = 0
        reasons = {}
        history = ""
        for i in range(a.runs):
            t0 = time.time()
            try:
                rep = chat(a.url, model, brief, history)
                content = json.loads(rep["message"]["content"])
            except Exception as e:  # noqa: BLE001 — a spike: count and go on
                n_bad_json += 1
                print(f"  {model} run {i + 1}: error {e}")
                continue
            wall = time.time() - t0
            ev, evd = rep.get("eval_count", 0), rep.get("eval_duration", 1) / 1e9
            pe, ped = rep.get("prompt_eval_count", 0), rep.get("prompt_eval_duration", 1) / 1e9
            load = rep.get("load_duration", 0) / 1e9
            calls.append({"wall": wall, "tok": ev, "tps": ev / max(evd, 1e-9), "prompt_tok": pe,
                          "prompt_tps": pe / max(ped, 1e-9), "load_s": load})
            ok_now = []
            for idea in content.get("ideas", []):
                n_ideas += 1
                why = guard(idea, brief)
                if why:
                    reasons[why] = reasons.get(why, 0) + 1
                    continue
                n_pass += 1
                k = key_of(idea)
                if k not in seen:
                    seen.add(k)
                    n_distinct += 1
                ok_now.append(idea)
            # The next call sees a short history, as the loop will.
            tried = [f"- {x['template']} on {x['target']}: {json.dumps(x['params'])}" for x in ok_now[:3]]
            history = "\n".join((history.splitlines() + tried)[-8:])
            print(f"  {model} run {i + 1}: {wall:.1f} s, {ev} tok at {calls[-1]['tps']:.1f} tok/s, "
                  f"{len(ok_now)}/5 pass")
        if calls:
            calls_w = sorted(c["wall"] for c in calls)
            res = {
                "calls": len(calls), "bad_json": n_bad_json,
                "median_s": calls_w[len(calls_w) // 2],
                "first_s": calls[0]["wall"], "first_load_s": calls[0]["load_s"],
                "tok_per_s": sum(c["tps"] for c in calls) / len(calls),
                "prompt_tok_per_s": sum(c["prompt_tps"] for c in calls) / len(calls),
                "out_tok": sum(c["tok"] for c in calls) / len(calls),
                "pass_pct": 100.0 * n_pass / max(n_ideas, 1),
                "distinct_pct": 100.0 * n_distinct / max(n_pass, 1),
                "reasons": reasons,
            }
        else:
            res = {"calls": 0, "bad_json": n_bad_json}
        results[model] = res
        print(f"M2 {model}: " + json.dumps(res))
    if a.out:
        with open(a.out, "w", encoding="utf-8", newline="") as f:
            json.dump(results, f, indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
