r"""Phase 2, second pass: wrap formatted strings ANYWHERE in a script, plus canvas text.

    python tools/i18n/codemod_scan.py scenes/ui            # count what would change
    python tools/i18n/codemod_scan.py scenes/ui --diff     # show the changes
    python tools/i18n/codemod_scan.py scenes system_graph core --apply

codemod.py handles `x.text = "..." % args`. This pass scans the whole file for
every `"<words> %…" % <operand>` and rewrites it to I18n.f with named
placeholders (the same rewrite, the same formatting kept), wherever it stands:
a dictionary value, an argument, a return, an append. It also wraps the text
argument of draw_string / draw_multiline_string (canvas text is never
translated by Godot): a literal becomes I18n.t("..."), a variable I18n.t(x).

Left alone, because a translation there would break something:
  - files that write machine text (YAML, G-code, CSV, SVG / DXF, ICS, saves,
    Home Assistant entity ids, SCAD), by name (MACHINE_FILE);
  - lines that log, assert, write files, name nodes, or use the string as a key
    (MACHINE_LINE), a literal used as a subscript key d["%s" % k];
  - templates that are ids, paths or keys: no word, no space and no capital,
    `|`, `{`, `res://`, `user://`, `http`;
  - anything in a comment, a multi-line list holding a comment, `# i18n:skip`.
English output is unchanged: I18n.f is the same text when nothing is translated.
"""

from __future__ import annotations

import argparse
import difflib
import os
import re
import sys

sys.path.insert(0, os.path.dirname(__file__))
import codemod  # noqa: E402
import extract  # noqa: E402

ROOT = extract.ROOT
MACHINE_FILE = re.compile(
    r"(yaml|gcode|_cam\.gd|_cam_|export|csv|_ics|ics_|ical|scad|dxf|svg|codec|serial|writer|_io\.gd|"
    r"locale_format|i18n\.gd|ha_url|ha_token|ha_units|ha_targets|ha_link|ha_service|ha_websocket|"
    r"ha_history|ha_fake|esphome|mqtt|_key\.gd|save_system|world_store|world_paths|asset_pack_format|"
    r"safe_zip|coord_token|job_store|ui_text\.gd|harness|actuators|discord_http|_samples\.gd|tc_proc_control|simkit|_observed)", re.I)
MACHINE_LINE = re.compile(
    r"(\bprint\w*\(|push_(warning|error)\(|assert\(|store_\w+\(|\.write\(|FileAccess|DirAccess|JSON\.|"
    r"OS\.(execute|shell)|HTTP|\.request\(|call_service|entity_id|get_node|has_node|find_child|find_children|"
    r"NodePath|\$[A-Za-z_]|[gs]et_meta\(|has_meta\(|\bload\(|preload\(|\.connect\(|has_method\(|\.call\(|call_deferred|"
    r"ProjectSettings|Input\.|\.name\s*=|\bname\s*=|\"name\"\s*:|\bid\s*=|\"id\"\s*:|_id\s*=|\bkey\s*=|_key\s*=|"
    r"\.has\(|\.get\(\s*\"[^\"]*%|\bpath\s*=|_path\s*=|\burl\b|\"url\"|i18n:skip|I18n\.|\btr\(|atr\(|"
    r"Content-Type|set_name\(|add_to_group|StringName|set_shader_parameter|global_shader|\.erase\(|RegEx|to_snake|cache)")
SPEC = codemod.SPEC
WORD = codemod.WORD
DRAW = re.compile(r"(?:\b|\.)draw_(?:multiline_)?string\(")


def tokens(src: str) -> list[tuple[int, int, str]]:
    """(start, end, kind) for every string literal; kind "s" = a plain
    double-quoted string, "o" = any other (single quotes, triple, r / & / ^)."""
    out, i, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if c == "#":
            j = src.find("\n", i)
            i = n if j < 0 else j
            continue
        if c in "\"'":
            pre = src[i - 1] if i > 0 else ""
            kind = "o" if pre in "r&^" or c == "'" else "s"
            if src.startswith(c * 3, i):
                j = src.find(c * 3, i + 3)
                j = n if j < 0 else j + 3
                out.append((i, j, "o"))
                i = j
                continue
            j = i + 1
            while j < n and src[j] != c and src[j] != "\n":
                j += 2 if src[j] == "\\" else 1
            out.append((i, min(j + 1, n), kind))
            i = j + 1
            continue
        i += 1
    return out


def operand(src: str, i: int) -> int:
    """End of the % operand starting at i (after spaces), or -1."""
    n = len(src)
    if i >= n:
        return -1
    if src[i] in "[(":
        j = codemod._close(src, i)
        if j < 0:
            return -1
        j += 1
    else:
        m = re.match(r"-?(?:[A-Za-z_]\w*|\d+(?:\.\d+)?)", src[i:])
        if not m:
            return -1
        j = i + m.end()
    while j < n:
        if src[j] == "." and j + 1 < n and (src[j + 1].isalpha() or src[j + 1] == "_"):
            m = re.match(r"\.[A-Za-z_]\w*", src[j:])
            j += m.end()
        elif src[j] in "([":
            k = codemod._close(src, j)
            if k < 0:
                return -1
            j = k + 1
        else:
            break
    return j


def line_of(src: str, i: int) -> str:
    a = src.rfind("\n", 0, i) + 1
    b = src.find("\n", i)
    return src[a: len(src) if b < 0 else b]


def template_ok(fmt: str) -> bool:
    if "{" in fmt or "}" in fmt or "|" in fmt:
        return False
    if any(x in fmt for x in ("res://", "user://", "http", "\\t")):
        return False
    words = SPEC.sub("", fmt)
    if not WORD.search(words):
        return False
    if re.match(r"\s*[#;]|\s*-\s+\w+:|\s*[a-z_]+:\s", fmt):
        return False   # a YAML / G-code line or comment
    if " " not in fmt.strip():
        return False   # "key_%d", "Wheel%d": an id, a key or a node name, not prose
    if any(s.group("conv") in "xXoc*v" for s in SPEC.finditer(fmt) if s.group("conv") != "%"):
        return False
    return True


def build_f(fmt: str, args: list[str]) -> str | None:
    specs = list(SPEC.finditer(fmt))
    real = [s for s in specs if s.group("conv") != "%"]
    if len(args) != len(real):
        return None
    used: set[str] = set()
    out, pairs, pos, k = "", [], 0, 0
    for s in specs:
        out += fmt[pos:s.start()]
        pos = s.end()
        if s.group("conv") == "%":
            out += "%"
            continue
        expr = args[k].strip()
        k += 1
        nm = codemod.name_for(expr, used)
        out += "{" + nm + "}"
        st = s.group(0)
        if st == "%s":
            val = expr
        elif re.fullmatch(r"-?[\w.]+(?:\([^()]*\))?(?:\[[^\[\]]*\])?", expr):
            val = f'"{st}" % {expr}'
        else:
            val = f'"{st}" % ({expr})'
        pairs.append(f'"{nm}": {val}')
    out += fmt[pos:]
    return f'I18n.f("{out}", {{' + ", ".join(pairs) + "})"


def flatten(span: str) -> str | None:
    """A bracketed operand as one line; None when a comment is inside."""
    if "#" in codemod._mask(span):
        return None
    return re.sub(r"\s*\\?\s*\n\s*", " ", span)


def rewrite(src: str, canvas: bool) -> tuple[str, int, int]:
    toks = tokens(src)
    edits: list[tuple[int, int, str]] = []
    left = 0
    for (a, b, kind) in toks:
        if kind != "s":
            continue
        j = b
        while j < len(src) and src[j] in " \t":
            j += 1
        if j >= len(src) or src[j] != "%" or src[j + 1: j + 2] == "=":
            continue
        k = j + 1
        while k < len(src) and src[k] in " \t":
            k += 1
        e = operand(src, k)
        if e < 0:
            left += 1
            continue
        fmt = src[a + 1: b - 1]
        if not template_ok(fmt):
            continue
        ln = line_of(src, a)
        before = src[src.rfind("\n", 0, a) + 1: a]
        if MACHINE_LINE.search(ln) or extract.NOISE.match(ln.strip()):
            continue
        if re.search(r"[\w\])]\[\s*$", before):   # d["%s" % k]: a key
            continue
        after = src[e:e + 12]
        if re.search(r"(==|!=|\bin|\bnot in)\s*$", before) or re.match(r"\s*(==|!=|\bin\b|\bnot in\b)", after):
            continue   # compared with something: must stay as it is
        span = flatten(src[k:e])
        if span is None:
            left += 1
            continue
        whole = span[:1] in "[(" and codemod._close(span, 0) == len(span) - 1
        if span[:1] == "[" and whole:
            args = codemod.split_args(span)
        elif span[:1] == "(" and whole:
            inner = span[1:-1]
            parts = codemod.split_args("[" + inner + "]")
            args = parts if parts and len(parts) > 1 else [span]
        else:
            args = [span]
        if not args:
            left += 1
            continue
        new = build_f(fmt, args)
        if new is None:
            left += 1
            continue
        edits.append((a, e, new))
    if canvas:
        for m in DRAW.finditer(src):
            st = m.end() - 1
            if "#" in line_of(src, m.start()).split("draw_")[0]:
                continue
            en = codemod._close(src, st)
            if en < 0:
                continue
            body = src[st + 1: en]
            # Split the arguments at top level, keeping their positions.
            parts, depth, q, cur0 = [], 0, "", 0
            i = 0
            while i < len(body):
                ch = body[i]
                if q:
                    if ch == "\\":
                        i += 2
                        continue
                    if ch == q:
                        q = ""
                elif ch in "\"'":
                    q = ch
                elif ch in "([{":
                    depth += 1
                elif ch in ")]}":
                    depth -= 1
                elif ch == "," and depth == 0:
                    parts.append((cur0, i))
                    cur0 = i + 1
                i += 1
            parts.append((cur0, len(body)))
            if len(parts) < 3:
                continue
            pa, pb = parts[2]
            raw = body[pa:pb]
            arg = raw.strip()
            if not arg or "I18n." in arg or "tr(" in arg:
                continue
            s0 = st + 1 + pa + (len(raw) - len(raw.lstrip()))
            s1 = s0 + len(arg)
            if any(x[0] <= s0 < x[1] or s0 <= x[0] < s1 for x in edits):
                continue   # its format is already being rewritten
            lit = re.fullmatch(r'"((?:[^"\\\n]|\\.)*)"', arg)
            if lit:
                txt = lit.group(1)
                if WORD.search(SPEC.sub("", txt)) and template_ok(txt.replace("%", "%%")) or \
                        (WORD.search(txt) and " " in txt):
                    edits.append((s0, s1, f'I18n.t({arg})'))
                continue
            if re.fullmatch(r"[A-Za-z_][\w.]*(?:\[[^\[\]]+\])?|str\([^()]*(?:\([^()]*\))?[^()]*\)", arg) \
                    and not re.search(r"(?i)(num|txt_v|value|val|amount|pct|time|clock|date|digits|sz)\b", arg):
                edits.append((s0, s1, f"I18n.t({arg})"))
    # Apply from the end; drop overlaps (keep the outer, earlier-found one).
    edits.sort(key=lambda x: x[0])
    clean, last = [], -1
    for ed in edits:
        if ed[0] >= last:
            clean.append(ed)
            last = ed[1]
    out = src
    for a, e, new in reversed(clean):
        out = out[:a] + new + out[e:]
    return out, len(clean), left


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("paths", nargs="+")
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--diff", action="store_true")
    ap.add_argument("--no-canvas", action="store_true")
    ap.add_argument("--list", help="write the changed files' res-relative paths here")
    args = ap.parse_args()
    total = left = 0
    changed = []
    for path in codemod.files_under(args.paths):
        rel = os.path.relpath(path, ROOT).replace(os.sep, "/")
        if MACHINE_FILE.search(os.path.basename(path)):
            continue
        with open(path, encoding="utf-8", newline="") as fh:
            src = fh.read()
        if "i18n:skip-file" in src[:2000]:
            continue
        new, n, l2 = rewrite(src, not args.no_canvas)
        left += l2
        if not n:
            continue
        total += n
        changed.append(rel)
        if args.diff:
            sys.stdout.writelines(difflib.unified_diff(src.splitlines(True), new.splitlines(True), rel, rel, n=0))
        if args.apply:
            with open(path, "w", encoding="utf-8", newline="") as fh:
                fh.write(new)
    if args.list:
        with open(args.list, "w", encoding="utf-8") as fh:
            fh.write("\n".join(changed) + "\n")
    print(f"codemod_scan: {total} rewrites in {len(changed)} files "
          f"({'written' if args.apply else 'dry run'}); {left} formatted strings left")
    return 0


if __name__ == "__main__":
    sys.exit(main())
