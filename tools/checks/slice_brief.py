#!/usr/bin/env python3
"""Print one feature-idea slice and the model that should build it.

Reads plans/FEATURE_IDEAS.md. Does not upgrade a slice's model.

    python tools/checks/slice_brief.py F-032          # list slices (exit 2)
    python tools/checks/slice_brief.py F-032 1        # one slice
    python tools/checks/slice_brief.py F-032 2a
    python tools/checks/slice_brief.py F-032 1 --redo # a slice marked done
    python tools/checks/slice_brief.py --self-check

Exit 0 brief, 2 list or unknown, 3 the slice is marked done.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
IDEAS = ROOT / "plans" / "FEATURE_IDEAS.md"

SLUGS = {
    "Composer": "composer-2.5-fast",
    "Sonnet": "claude-sonnet-5-5-high",
    "Opus": "claude-opus-5-5-medium",
    "Fable": "claude-fable-5-2-high",
}
MODELS = set(SLUGS)


def _heading_spans(text: str) -> list[re.Match[str]]:
    return list(re.finditer(r"^### (F-\d{3})(?: to (F-\d{3}))?.*$", text, re.M))


def find_entry(text: str, fid: str) -> str | None:
    n = int(fid.split("-")[1])
    spans = _heading_spans(text)
    for i, m in enumerate(spans):
        start = int(m.group(1).split("-")[1])
        end = int(m.group(2).split("-")[1]) if m.group(2) else start
        if start <= n <= end:
            nxt = spans[i + 1].start() if i + 1 < len(spans) else len(text)
            return text[m.start():nxt]
    return None


def parse_part(part: str) -> dict | None:
    hits = list(re.finditer(r"\b(Composer|Sonnet|Opus|Fable)\b", part))
    if len(hits) != 1:
        return None
    hit = hits[0]
    done = "(done)" in part
    blocked = bool(re.search(r"\(blocked\b", part, re.I))
    name = (part[:hit.start()] + part[hit.end():]).strip()
    name = re.sub(r"\([^)]*\)", "", name)
    name = name.strip(" \t-–—,;.")
    sid = ""
    title = name
    m = re.match(r"^(F-\d{3})\b\s*(.*)$", name)
    if m:
        sid, title = m.group(1), m.group(2).strip()
    else:
        m = re.match(
            r"^(phases\s+\d+[a-z]?(?:\s*[-–]\s*\d+[a-z]?)?)\b\s*(.*)$",
            name, re.I)
        if m:
            sid, title = m.group(1), m.group(2).strip()
        else:
            m = re.match(r"^(\d+[a-z]?(?:\s*[-–]\s*\d+[a-z]?)?)\b\s*(.*)$", name)
            if m:
                sid, title = m.group(1), m.group(2).strip()
    if not title:
        title = sid or name
    return {
        "id": sid.replace("–", "-"),
        "name": title.strip(),
        "model": hit.group(1),
        "done": done,
        "blocked": blocked,
    }


def split_parts(body: str) -> list[str]:
    """One model word per part. A part that names two models is split there."""
    out: list[str] = []
    for part in (p.strip() for p in body.split("·")):
        if not part:
            continue
        hits = list(re.finditer(r"\b(?:Composer|Sonnet|Opus|Fable)\b", part))
        if len(hits) <= 1:
            out.append(part)
            continue
        edges = [0] + [h.end() for h in hits[:-1]]
        for start, hit in zip(edges, hits):
            chunk = part[start:hit.end()].strip(" ,;")
            if chunk:
                out.append(chunk)
    return out


def slices_of(entry: str) -> list[dict]:
    m = re.search(r"^\*\*Models:\*\*\s*(.+)$", entry, re.M)
    if not m:
        return []
    found = []
    for part in split_parts(m.group(1).strip()):
        row = parse_part(part)
        if row:
            found.append(row)
    return found


def _range(sid: str) -> tuple[int, int] | None:
    m = re.fullmatch(r"(?:phases\s+)?(\d+)\s*-\s*(\d+)", sid, re.I)
    if not m:
        return None
    return int(m.group(1)), int(m.group(2))


def match_slices(rows: list[dict], query: str) -> list[dict]:
    q = query.strip().lower().replace("–", "-")
    q = re.sub(r"^slice\s+", "", q)
    exact = [r for r in rows if r["id"].lower() == q]
    if exact:
        return exact
    num = re.fullmatch(r"(\d+)", q)
    if num:
        n = int(num.group(1))
        ranged = []
        for r in rows:
            span = _range(r["id"])
            if span and span[0] <= n <= span[1]:
                ranged.append(r)
        if ranged:
            return ranged
    named = []
    for r in rows:
        blob = f"{r['id']} {r['name']}".lower()
        if q and (q in blob.split() or q in r["name"].lower()):
            named.append(r)
    return named


def entry_status(entry: str) -> str:
    first = entry.splitlines()[0]
    m = re.search(r"\[([a-z][a-z -]*)\]", first)
    return m.group(1).strip() if m else ""


def plan_path(entry: str) -> Path | None:
    m = re.search(r"^\*\*Plan:\*\*\s*(.+)$", entry, re.M)
    if not m or "none yet" in m.group(1).lower():
        return None
    link = re.search(r"\(([^)]+)\)", m.group(1))
    rel = link.group(1) if link else m.group(1).strip()
    p = (IDEAS.parent / rel).resolve()
    return p if p.is_file() else None


def excerpt(entry: str) -> str:
    lines = entry.strip().splitlines()
    keep = []
    on = False
    for line in lines[:1]:
        keep.append(line)
    for line in lines[1:]:
        if line.startswith("**Fits with:**") or line.startswith("**Approach:**") \
                or line.startswith("**Models:**") or line.startswith("**Decid"):
            on = True
        if line.startswith("**Log:**") or line.startswith("**Plan:**"):
            on = False
        if on:
            keep.append(line)
        if len(keep) > 80:
            keep.append("…")
            break
    return "\n".join(keep).strip()


def phase_excerpt(plan: Path, row: dict) -> str:
    text = plan.read_text(encoding="utf-8")
    lines = text.splitlines()
    heads = [i for i, line in enumerate(lines) if line.startswith("## ") or line.startswith("### ")]
    sid = row["id"].lower().replace("–", "-")
    name = row["name"].lower()
    for i in heads:
        title = lines[i].lower().replace("–", "-")
        phase_hit = bool(sid) and re.search(
            rf"\b(?:phase|slice)\s+{re.escape(sid)}\b", title)
        name_hit = len(name) > 8 and name[:18] in title
        if phase_hit or name_hit:
            nxt = next((h for h in heads if h > i), len(lines))
            body = "\n".join(lines[i:nxt]).strip()
            if len(body) > 4000:
                body = body[:4000] + "\n…"
            return body
    return ""


def emit_list(fid: str, rows: list[dict]) -> int:
    print(f"SLICES {fid}")
    for r in rows:
        flag = " done" if r["done"] else ""
        block = " blocked" if r["blocked"] else ""
        ident = r["id"] or "-"
        print(f"  {ident}: {r['name']} — {r['model']}{flag}{block}")
    print("Pass the slice id (1, 2a, 3b) or a word from its name.")
    return 2


def emit_one(fid: str, entry: str, row: dict) -> int:
    plan = plan_path(entry)
    visual = "yes" if row["model"] == "Fable" else "no"
    print(f"SLICE {fid} {row['id'] or row['name']}")
    print(f"name: {row['name']}")
    print(f"model: {row['model']}")
    print(f"slug: {SLUGS[row['model']]}")
    print(f"status: {entry_status(entry)}")
    print(f"done: {'yes' if row['done'] else 'no'}")
    print(f"blocked: {'yes' if row['blocked'] else 'no'}")
    print(f"visual: {visual}")
    print(f"plan: {plan.relative_to(ROOT).as_posix() if plan else 'none'}")
    print("---")
    print(excerpt(entry))
    if plan:
        phase = phase_excerpt(plan, row)
        if phase:
            print("--- plan phase")
            print(phase)
        else:
            print("--- plan phase")
            print("(no heading matched this slice; read the plan file before inventing steps)")
    return 0


def brief(fid: str, query: str, redo: bool) -> int:
    if not IDEAS.is_file():
        print(f"missing {IDEAS}", file=sys.stderr)
        return 2
    text = IDEAS.read_text(encoding="utf-8")
    entry = find_entry(text, fid)
    if entry is None:
        print(f"no entry {fid}", file=sys.stderr)
        return 2
    status = entry_status(entry)
    if status == "seed":
        print(f"{fid} is still a seed. Run /idea before /slice.")
        return 2
    rows = slices_of(entry)
    if not rows:
        print(f"{fid} has no **Models:** line.", file=sys.stderr)
        return 2
    if not query:
        return emit_list(fid, rows)
    hit = match_slices(rows, query)
    if len(hit) != 1:
        print(f"slice {query!r} matched {len(hit)} rows in {fid}.")
        return emit_list(fid, hit or rows)
    row = hit[0]
    if row["done"] and not redo:
        print(f"{fid} slice {row['id'] or row['name']} is marked done. "
              "Pass --redo to brief it again.")
        return 3
    if row["blocked"]:
        print(f"note: {fid} slice {row['id'] or row['name']} is marked blocked.")
    return emit_one(fid, entry, row)


def self_check() -> int:
    text = IDEAS.read_text(encoding="utf-8")
    # Only real entries, not the template.
    body = text.split("## Ideas", 1)[-1]
    bad = []
    count = 0
    for m in re.finditer(r"^\*\*Models:\*\*\s*(.+)$", body, re.M):
        for part in split_parts(m.group(1).strip()):
            if not re.search(r"\b(?:Composer|Sonnet|Opus|Fable)\b", part):
                continue
            count += 1
            if parse_part(part) is None:
                bad.append(part)
    if bad:
        print(f"FAIL {len(bad)} unparsed model parts:")
        for p in bad:
            print(" ", p)
        return 1
    # Pins that the tags stay on the cheap model where we said they would.
    pins = {
        ("F-032", "1"): ("Sonnet", False),
        ("F-032", "2a"): ("Fable", False),
        ("F-032", "2b"): ("Composer", False),
        ("F-040", "3"): ("Sonnet", False),
        ("F-008", "3b"): ("Opus", False),
        ("F-005", "1"): ("Sonnet", True),
    }
    for (fid, q), (model, done) in pins.items():
        entry = find_entry(text, fid)
        row = match_slices(slices_of(entry or ""), q)
        if len(row) != 1 or row[0]["model"] != model or row[0]["done"] != done:
            print(f"FAIL pin {fid} {q}: {row}")
            return 1
    print(f"OK {count} model parts, pins held")
    return 0


def main(argv: list[str]) -> int:
    if "--self-check" in argv:
        return self_check()
    redo = "--redo" in argv
    args = [a for a in argv if a != "--redo"]
    if not args or not re.fullmatch(r"F-\d{3}", args[0], re.I):
        print("usage: python tools/checks/slice_brief.py F-0NN [slice] [--redo]")
        return 2
    fid = args[0].upper()
    query = " ".join(args[1:])
    return brief(fid, query, redo)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
