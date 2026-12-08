#!/usr/bin/env python3
"""Name the check for the files just touched.

Headless selftests always. A windowed harness line only when the slice is a
look (Fable) or a shader changed. Windowed runs are harness.ps1 lines, on
Mount Vernon unless the paths are festival or crowd work.

    python tools/checks/gate.py
    python tools/checks/gate.py core/coast/tide_harmonics.gd
    python tools/checks/gate.py --slice F-032 2a
    python tools/checks/gate.py --self-check

Does not launch Godot.
"""
from __future__ import annotations

import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CHECKS = ROOT / "tools" / "checks"
UI_COMPILE = Path("scenes/ui/ui_compile_selftest.gd")
INPUT_MAP = Path("core/input_map_selftest.gd")
CODE_EXT = {".gd", ".gdshader", ".gdshaderinc", ".tscn"}
SKIP_TOKENS = {"test", "selftest", "check", "probe", "gd"}


def godot_bin() -> str:
    env = os.environ.get("SIMBIO_GODOT", "").strip()
    if env:
        return env
    harness = (ROOT / "tools" / "harness.ps1").read_text(encoding="utf-8")
    m = re.search(r'\$Godot = Join-Path \$env:USERPROFILE "([^"]+)"', harness)
    if m and (Path.home() / m.group(1)).is_file():
        return str(Path.home() / m.group(1))
    return "Godot"


def git_paths() -> list[str]:
    out = subprocess.run(
        ["git", "-C", str(ROOT), "status", "--porcelain", "-u"],
        capture_output=True, text=True, check=False)
    if out.returncode != 0:
        print(out.stderr.strip() or "git status failed", file=sys.stderr)
        return []
    paths = []
    for line in out.stdout.splitlines():
        if len(line) < 4:
            continue
        path = line[3:].strip()
        if " -> " in path:
            path = path.split(" -> ", 1)[1]
        paths.append(path.replace("\\", "/"))
    return paths


def tokens(name: str) -> set[str]:
    stem = Path(name).stem
    stem = stem.replace("_selftest", "").replace("_check", "").replace("_probe", "")
    return {t for t in re.split(r"[_\W]+", stem.lower()) if len(t) > 2 and t not in SKIP_TOKENS}


def nearest_selftests(rel: str) -> list[Path]:
    p = ROOT / rel
    if p.name.endswith("_selftest.gd"):
        return [p]
    directory = p.parent
    for _ in range(8):
        if directory == ROOT or not str(directory).startswith(str(ROOT)):
            break
        hits = sorted(directory.glob("*_selftest.gd"))
        if hits:
            return hits
        if directory.parent == directory:
            break
        directory = directory.parent
    return []


def rank(rel: str, tests: list[Path]) -> list[Path]:
    if len(tests) <= 1:
        return tests
    want = tokens(rel) | tokens(Path(rel).parent.name)
    scored = []
    for t in tests:
        score = len(want & tokens(t.name))
        scored.append((score, t))
    scored.sort(key=lambda item: (-item[0], len(item[1].name)))
    best = scored[0][0]
    if best == 0:
        return []
    return [t for score, t in scored if score == best][:3]


def related_checks(selftest: Path) -> list[Path]:
    key = selftest.stem.replace("_selftest", "")
    if len(key) < 4:
        return []
    found = []
    for c in sorted(CHECKS.glob("*.gd")):
        if key in c.stem and c.stem != key:
            found.append(c)
        elif c.stem == key or c.stem.startswith(key + "_"):
            found.append(c)
    # Unique, shortest names first (the general check before the specialised ones).
    uniq = list(dict.fromkeys(found))
    uniq.sort(key=lambda p: (len(p.stem), p.name))
    return uniq[:4]


def world_for(paths: list[str]) -> str:
    blob = " ".join(paths).lower()
    if any(w in blob for w in ("festival", "crowd", "venue_crowd", "popin")):
        return "walton"
    return "mtvernon"


def slice_visual(args: list[str]) -> tuple[bool, list[str]]:
    if "--slice" not in args:
        return False, args
    i = args.index("--slice")
    rest = args[:i] + args[i + 1:]
    # Next tokens are F-0NN and an optional slice query, until a path or flag.
    query: list[str] = []
    kept: list[str] = []
    taking = True
    for tok in rest:
        if taking and (re.fullmatch(r"F-\d{3}", tok, re.I) or (
                query and not tok.startswith("-") and "/" not in tok and "\\" not in tok)):
            query.append(tok)
            continue
        taking = False
        kept.append(tok)
    visual = False
    if query:
        sys.path.insert(0, str(CHECKS))
        import slice_brief
        fid = query[0].upper()
        text = slice_brief.IDEAS.read_text(encoding="utf-8") if slice_brief.IDEAS.is_file() else ""
        entry = slice_brief.find_entry(text, fid) if text else None
        rows = slice_brief.slices_of(entry or "")
        q = " ".join(query[1:])
        hit = slice_brief.match_slices(rows, q) if q else []
        visual = len(hit) == 1 and hit[0]["model"] == "Fable"
    return visual, kept


def is_code(path: str) -> bool:
    p = Path(path)
    return p.suffix in CODE_EXT or p.name == "project.godot"


def added_paths() -> set[str]:
    out = subprocess.run(
        ["git", "-C", str(ROOT), "status", "--porcelain", "-u"],
        capture_output=True, text=True, check=False)
    if out.returncode != 0:
        return set()
    added = set()
    for line in out.stdout.splitlines():
        if len(line) < 4:
            continue
        status, path = line[:2], line[3:].strip()
        if " -> " in path:
            path = path.split(" -> ", 1)[1]
        path = path.replace("\\", "/")
        if "?" in status or "A" in status:
            added.add(path)
    return added


def collect(paths: list[str], visual: bool, added: set[str] | None = None) -> dict:
    if added is None:
        added = set()
    code = [p for p in paths if is_code(p)]
    shaders = [p for p in code if Path(p).suffix in {".gdshader", ".gdshaderinc"}]
    visual = visual or bool(shaders)
    chosen: list[Path] = []
    unnamed: list[str] = []
    for rel in code:
        tests = nearest_selftests(rel)
        picked = rank(rel, tests)
        if picked:
            chosen.extend(picked)
        elif tests:
            unnamed.append(rel)
        rel_path = Path(rel)
        if rel_path.as_posix().startswith("scenes/ui/") or "scenes/ui/" in rel_path.as_posix():
            chosen.append(ROOT / UI_COMPILE)
        if rel_path.name == "project.godot":
            chosen.append(ROOT / INPUT_MAP)
    # Dedupe preserving order.
    seen = set()
    ordered = []
    for t in chosen:
        key = t.as_posix()
        if key not in seen and t.is_file():
            seen.add(key)
            ordered.append(t)
    new_class = False
    for rel in code:
        if rel not in added:
            continue
        p = ROOT / rel
        if p.is_file() and re.search(r"(?m)^class_name\s+\w+", p.read_text(encoding="utf-8", errors="replace")):
            new_class = True
            break
    return {
        "code": code,
        "visual": visual,
        "selftests": ordered,
        "unnamed": unnamed,
        "import_first": new_class,
        "world": world_for(code),
    }


def quote(bin_path: str) -> str:
    return f'"{bin_path}"' if " " in bin_path else bin_path


def render(info: dict) -> str:
    g = quote(godot_bin())
    lines = ["GATE", f"world: {info['world']}", f"visual: {'yes' if info['visual'] else 'no'}"]
    if not info["code"]:
        lines.append("files: (no game scripts, shaders, or scenes in the paths)")
        lines.append("headless: (none)")
        return "\n".join(lines)
    lines.append("files:")
    for rel in info["code"]:
        lines.append(f"  {rel}")
    if info["import_first"]:
        lines.append("import_first: yes — a class_name is in the diff. Import before the selftests if that class is new:")
        lines.append(f"  {g} --headless --path . --import")
    else:
        lines.append("import_first: no")
    lines.append("headless:")
    if info["selftests"]:
        for t in info["selftests"]:
            rel = t.relative_to(ROOT).as_posix()
            lines.append(f"  {g} --headless --path . --script {rel}")
    else:
        lines.append("  (none matched by name)")
    for rel in info["unnamed"]:
        lines.append(f"  no named selftest for {rel}; do not run every selftest in its folder")
    if info["visual"]:
        lines.append("windowed required:")
        lines.append(f"  tools\\harness.ps1 -World {info['world']} -Capture look -Label gate")
        primaries = []
        extras = []
        for t in info["selftests"]:
            found = related_checks(t)
            if found:
                primaries.append(found[0])
                extras.extend(found[1:])
        if primaries:
            c = primaries[0]
            rel = c.relative_to(ROOT).as_posix()
            lines.append(
                f"  tools\\harness.ps1 -World {info['world']} -RunScript res://{rel} -Label {c.stem}")
        else:
            lines.append("  (no tools/checks script shares a selftest name)")
        if extras:
            lines.append("windowed also, only when the slice is that check:")
            for c in extras:
                rel = c.relative_to(ROOT).as_posix()
                lines.append(
                    f"  tools\\harness.ps1 -World {info['world']} -RunScript res://{rel} -Label {c.stem}")
    else:
        lines.append("windowed: none")
    lines.append("rules:")
    lines.append("  Launch windowed runs only through tools\\harness.ps1.")
    lines.append("  Do not pass a SOAK or Mars scene.")
    lines.append("  Before a commit that adds or moves a res:// file: "
                 "python tools/checks/res_path_audit.py --baseline tools/checks/res_path_baseline.json")
    return "\n".join(lines)


def self_check() -> int:
    coast = collect(["core/coast/tide_harmonics.gd"], False)
    coast_scripts = [p.name for p in coast["selftests"]]
    if coast_scripts != ["coast_selftest.gd"]:
        print("FAIL coast", coast_scripts)
        return 1
    lights = collect(["core/placed_lights/led_effects.gd"], False)
    light_names = [p.name for p in lights["selftests"]]
    if "placed_lights_selftest.gd" not in light_names:
        print("FAIL lights", light_names)
        return 1
    ui = collect(["scenes/ui/timeline_ui.gd"], False)
    if not any(p.name == "ui_compile_selftest.gd" for p in ui["selftests"]):
        print("FAIL ui", [p.name for p in ui["selftests"]])
        return 1
    proj = collect(["project.godot"], False)
    if not any(p.name == "input_map_selftest.gd" for p in proj["selftests"]):
        print("FAIL project.godot", [p.name for p in proj["selftests"]])
        return 1
    shader = collect(["scenes/ui/globe/globe_surface.gdshader"], False)
    if not shader["visual"]:
        print("FAIL shader visual")
        return 1
    fest = collect(["core/population/venue_crowd_selftest.gd"], False)
    if fest["world"] != "walton":
        print("FAIL world", fest["world"])
        return 1
    text = render(coast)
    if "soak" in text.lower() and "do not pass a soak" not in text.lower():
        print("FAIL suggested soak")
        return 1
    if "coast_selftest.gd" not in text or "windowed: none" not in text:
        print("FAIL render", text)
        return 1
    print("OK gate")
    return 0


def main(argv: list[str]) -> int:
    if "--self-check" in argv:
        return self_check()
    visual, args = slice_visual(argv)
    paths = [a.replace("\\", "/") for a in args if not a.startswith("-")]
    if not paths:
        paths = [p for p in git_paths() if is_code(p)]
    info = collect(paths, visual, added_paths())
    print(render(info))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
