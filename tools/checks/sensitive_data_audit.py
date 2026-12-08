#!/usr/bin/env python3
"""Stop private data reaching GitHub: emails, keys, tokens, home folders, places.

    python tools/checks/sensitive_data_audit.py                 # every file that is or would be tracked
    python tools/checks/sensitive_data_audit.py --install-hooks # run it on every commit and push (once per clone)
    python tools/checks/sensitive_data_audit.py --redact        # blank emails and home folders, then check again
    python tools/checks/sensitive_data_audit.py --history       # every version of every file ever committed
    python tools/checks/sensitive_data_audit.py --self-check    # test the rules

Two kinds of rule:

* GENERAL rules (committed, also run by GitHub): the shape of a secret. Emails,
  provider keys, login tokens, private keys, webhooks, quoted passwords, home
  folders, files that never belong here, photos that carry a GPS position.
* PERSONAL rules (this computer only, never written to the repository): the real
  values on this machine. It reads the game's own settings (Home Assistant,
  UISP, Discord and map keys), environment variables named like a key, the login
  name, and the position and address of every world at a street address, and
  looks for exactly those. They catch what no general pattern can: your own
  house is just two numbers.

A value is never printed in full. Exit 0 clean, 1 something found, 2 could not run.
The files must be clean. In an OLDER commit, an email, a name or a place GitHub
already shows is listed but does not block: stopping this push cannot take it back
(see docs/LOCAL_CONFIG.md, "If something leaked"). A key always blocks.

A false alarm: prefer changing the value to an obviously fake one (example.com,
YOUR_API_KEY, C:/Users/someone, a test token issued at 1700000000). Otherwise add
it to sensitive_data_allow.json with a reason.
"""
from __future__ import annotations

import argparse
import base64
import configparser
import fnmatch
import gzip
import hashlib
import json
import math
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ALLOW_FILE = "tools/checks/sensitive_data_allow.json"
PACK_FORMAT = "core/sharing/asset_pack_format.gd"
ZERO = "0" * 40

# --------------------------------------------------------------------------
# General rules
# --------------------------------------------------------------------------

STREET_WORDS = {"street", "avenue", "drive", "lane", "road", "highway", "route", "state", "county", "court", "place",
                "north", "south", "east", "west", "northeast", "northwest", "southeast", "southwest", "main", "first",
                "second", "third", "fourth", "fifth", "church", "school", "park", "river", "creek", "washington"}
PACKED = re.compile(r"H4sI[A-Za-z0-9+/]{16,}={0,2}")
# What may stay in an older commit once GitHub shows it (Audit.already_public).
PUBLIC_OK = ("email", "home-folder", "my-login-name", "my-place", "my-address")

EMAIL = re.compile(r"(?<![\w.%+-])([A-Za-z0-9][\w.%+-]*@(?:[A-Za-z0-9-]+\.)+([A-Za-z]{2,24}))(?![\w-])")
# Not an address: made-up domains, and "icon@2x.png".
EMAIL_OK_DOMAIN = re.compile(r"(?i)@(?:[\w-]+\.)*(?:example(?:\.(?:com|org|net))?|invalid|test|localhost|local)$"
                             r"|@users\.noreply\.github\.com$|^cursoragent@cursor\.com$")
EMAIL_OK_USER = re.compile(r"(?i)^(?:no-?reply|git)@")
EMAIL_NOT_TLD = {"png", "jpg", "jpeg", "svg", "webp", "gd", "tscn", "tres", "glb", "json", "js", "ts", "css", "uid"}
FREEMAIL = re.compile(r"(?i)@(?:gmail|googlemail|outlook|hotmail|live|yahoo|icloud|me|proton|protonmail|aol|gmx)\.")

B = r"(?<![A-Za-z0-9_-])"
# (rule, a piece every match contains, the pattern)
KEYS = [
    ("private-key", "PRIVATE KEY", re.compile(r"-----BEGIN (?:[A-Z]+ )*PRIVATE KEY(?: BLOCK)?-----")),
    ("aws-key", "AKIA", re.compile(B + r"AKIA[0-9A-Z]{16}(?![0-9A-Z])")),
    ("aws-key", "ASIA", re.compile(B + r"ASIA[0-9A-Z]{16}(?![0-9A-Z])")),
    ("google-key", "AIza", re.compile(B + r"AIza[0-9A-Za-z_-]{35}")),
    ("github-token", "gh", re.compile(B + r"gh[pousr]_[0-9A-Za-z]{36,}")),
    ("github-token", "github_pat_", re.compile(B + r"github_pat_[0-9A-Za-z_]{40,}")),
    ("ai-key", "sk-", re.compile(B + r"sk-(?:ant-|proj-|svcacct-)?[A-Za-z0-9_-]{32,}")),
    ("hf-token", "hf_", re.compile(B + r"hf_[A-Za-z0-9]{30,}")),
    ("slack-token", "xox", re.compile(B + r"xox[abeoprs]-[0-9A-Za-z-]{10,}")),
    ("stripe-key", "k_live_", re.compile(B + r"[rs]k_live_[0-9A-Za-z]{20,}")),
    ("npm-token", "npm_", re.compile(B + r"npm_[0-9A-Za-z]{36}")),
    ("mapillary-token", "MLY|", re.compile(r"MLY\|\d{10,}\|[0-9a-f]{20,}")),
    ("discord-webhook", "/api/webhooks/", re.compile(r"discord(?:app)?\.com/api/webhooks/\d{15,}/[\w-]{40,}")),
    ("discord-token", ".", re.compile(B + r"[MNO][A-Za-z\d_-]{23,25}\.[A-Za-z\d_-]{6}\.[A-Za-z\d_-]{27,}")),
    ("community-file", "SMBC1:", re.compile(r"SMBC1:[A-Za-z0-9+/=]{80,}")),
    ("home-assistant-cloud", "nabu.casa", re.compile(r"(?i)\b[a-z0-9]{24,}\.ui\.nabu\.casa")),
    ("password-in-url", "://", re.compile(r"\b[a-z][a-z0-9+.-]*://[^\s/:@\"'<>{}$%]+:(?![\d]+[/@])[^\s/:@\"'<>{}$%]{3,}@[\w.-]+")),
]
JWT = re.compile(B + r"(eyJ[A-Za-z0-9_-]{10,})\.(eyJ[A-Za-z0-9_-]{10,})\.[A-Za-z0-9_-]{20,}")
TEST_TOKEN_ISSUED = 1700000000      # a login token "issued" at exactly this second is one of our fakes

ASSIGNED = re.compile(
    r"(?i)((?:api[_-]?key|secret|passw(?:or)?d|access[_-]?token|auth[_-]?token|refresh[_-]?token|bearer|token))"
    r"[\"']?\s*(?::=|=|:|,)\s*[\"']([^\"'\s]{12,200})[\"']")
PLACEHOLDER = re.compile(r"(?i)your|example|placeholder|changeme|redacted|dummy|sample|fake|test|xxxx|\.\.\.|^!|[{}<>$%*]|://|^res:|^user:")

HOME = re.compile(r"(?i)(?:[a-z]:[\\/]+users[\\/]+|(?<![\w.])/(?:home|users)/)([\w.-]+)(?=[\\/])")
HOME_OK = {"someone", "x", "you", "user", "username", "name", "me", "public", "default", "runner", "all", "shared",
           "root", "player", "alice", "bob"}

# Files that never belong in the repository, whatever is in them.
BAD_FILES = [".env", ".env.*", "*.pem", "*.p12", "*.pfx", "*.jks", "*.keystore", "*.ppk", "id_rsa", "id_dsa",
             "id_ecdsa", "id_ed25519", ".netrc", ".npmrc", ".pypirc", ".cdsapirc", "credentials.json",
             "*.simcommunity", "*.simpack.zip", "*.har", "ha_automation_*.yaml"]
BAD_FILES_OK = ["docs/config-templates/*", ".env.example"]
PHOTOS = (".jpg", ".jpeg", ".png", ".webp", ".tif", ".tiff", ".heic")


class Hit:
    def __init__(self, rule: str, path: str, line: int, value: str, local: bool = False, where: str = ""):
        self.rule, self.path, self.line, self.value, self.local, self.where = rule, path, line, value, local, where
        self.packed = ""            # the share code it was found inside

    @property
    def fp(self) -> str:
        return hashlib.sha256(f"{self.rule}|{self.value}".encode()).hexdigest()[:16]

    def shown(self) -> str:
        """Enough to find it, never enough to use it."""
        if self.local:
            return "(a value from this computer)"
        v = self.value
        if self.rule in ("file-type", "photo-position"):
            return v
        if self.rule == "email":
            return v[:2] + "***" + v[v.index("@"):]
        return v[:4] + "***"


def entropy(s: str) -> float:
    n = len(s)
    return -sum(c / n * math.log2(c / n) for c in (s.count(x) for x in set(s)))


def is_test_token(payload: str) -> bool:
    try:
        d = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
        return int(d.get("iat", 0)) == TEST_TOKEN_ISSUED
    except (ValueError, AttributeError, TypeError):
        return False


def packed_texts(text: str) -> list[tuple[int, str, str]]:
    """Share codes (a join code, a design) are gzip in base64: (line, code, what it
    says), so a position cannot hide in one."""
    out = []
    for m in PACKED.finditer(text) if "H4sI" in text else ():
        code = m.group(0).rstrip("=")
        try:
            raw = zlib.decompressobj(31).decompress(base64.b64decode(code + "=" * (-len(code) % 4)), 4_000_000)
        except (ValueError, zlib.error):
            continue
        out.append((text.count("\n", 0, m.start()) + 1, m.group(0), raw.decode("utf-8", "replace")))
    return out


def scan_text(path: str, text: str, binary: bool) -> list[Hit]:
    out: list[Hit] = []

    def add(rule: str, pos: int, value: str) -> None:
        out.append(Hit(rule, path, text.count("\n", 0, pos) + 1 if not binary else 0, value))

    if "@" in text:
        for m in EMAIL.finditer(text):
            v = m.group(1)
            if m.group(2).lower() in EMAIL_NOT_TLD or EMAIL_OK_DOMAIN.search(v) or EMAIL_OK_USER.search(v):
                continue
            if binary and not FREEMAIL.search(v):
                continue                        # fonts and libraries carry their makers' addresses
            add("email", m.start(), v.lower())
    for rule, piece, rx in KEYS:
        if piece not in text or (binary and rule in ("discord-token", "password-in-url")):
            continue
        for m in rx.finditer(text):
            add(rule, m.start(), m.group(0))
    if "eyJ" in text:
        for m in JWT.finditer(text):
            if not is_test_token(m.group(2)):
                add("login-token", m.start(), m.group(0))
    for m in HOME.finditer(text) if re.search(r"[Uu]sers|/home/", text) else ():
        if m.group(1).lower() not in HOME_OK:
            add("home-folder", m.start(), m.group(0))
    if not binary:
        for m in ASSIGNED.finditer(text):
            v = m.group(2)
            if PLACEHOLDER.search(v) or not re.search(r"\d", v) or not re.search(r"[A-Za-z]", v) or entropy(v) < 3.3:
                continue
            add("quoted-secret", m.start(), v)
    return out


def scan_name(path: str, secret_names: set[str]) -> list[Hit]:
    name = path.rsplit("/", 1)[-1]
    if any(fnmatch.fnmatch(path, p) or name == p for p in BAD_FILES_OK):
        return []
    if name in secret_names or any(fnmatch.fnmatch(name.lower(), p) for p in BAD_FILES):
        return [Hit("file-type", path, 0, name)]
    return []


def photo_has_position(data: bytes) -> bool:
    """A GPS block in the picture's own metadata (EXIF or XMP)."""
    if re.search(rb"exif:GPSL(?:atitude|ongitude)", data):
        return True
    starts = [m.end() for m in re.finditer(rb"Exif\0\0", data)]
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        starts += [m.end() for m in re.finditer(rb"eXIf", data)]
    if data[:4] in (b"II*\0", b"MM\0*"):
        starts.append(0)
    for at in starts:
        t = data[at:]
        end = {b"II": "<", b"MM": ">"}.get(t[:2])
        try:
            if end is None or struct.unpack(end + "H", t[2:4])[0] != 42:
                continue
            ifd = struct.unpack(end + "I", t[4:8])[0]
            for i in range(struct.unpack(end + "H", t[ifd:ifd + 2])[0]):
                e = ifd + 2 + i * 12
                if struct.unpack(end + "H", t[e:e + 2])[0] != 0x8825:
                    continue
                gps = struct.unpack(end + "I", t[e + 8:e + 12])[0]
                tags = [struct.unpack(end + "H", t[gps + 2 + j * 12:gps + 4 + j * 12])[0]
                        for j in range(struct.unpack(end + "H", t[gps:gps + 2])[0])]
                if 2 in tags or 4 in tags:      # latitude, longitude
                    return True
        except struct.error:
            continue
    return False


# --------------------------------------------------------------------------
# Personal rules: this computer's own values. Held in memory only.
# --------------------------------------------------------------------------

NEAR_DEG = 0.002                                # about 200 m
NEAR_LINES = 2
BIG_TABLE = 5_000_000                           # a file of numbers this long matches any place by chance


class Personal:
    """The real secrets, names and places on this machine."""

    def __init__(self) -> None:
        self.strings: dict[str, str] = {}       # value -> rule
        self.places: list[tuple[float, float]] = []
        self.addresses: list[tuple[str, re.Pattern[str]]] = []
        self._starts: re.Pattern[str] | None = None
        self.notes: list[str] = []

    def add_secret(self, value: str, rule: str = "my-secret") -> None:
        v = value.strip().strip('"')
        if len(v) >= 12 and not PLACEHOLDER.search(v) and len(set(v)) > 5:
            self.strings[v] = rule

    def load(self, user_dir: Path | None, secret_names: set[str]) -> "Personal":
        for k, v in os.environ.items():
            if re.search(r"(?i)api[_-]?key|token|secret|passw", k):
                self.add_secret(v)
        login = os.environ.get("USERNAME") or os.environ.get("USER") or ""
        if len(login) >= 4 and login.lower() not in HOME_OK:
            self.strings[login] = "my-login-name"
        if user_dir is None or not user_dir.is_dir():
            self.notes.append("no game settings found on this computer: only the general rules ran")
            return self
        for name in sorted(secret_names):
            self._settings(user_dir / name)
        for f in (user_dir / "communities").glob("*.json") if (user_dir / "communities").is_dir() else []:
            for m in re.finditer(r"https://discord[^\"\s]+/api/webhooks/[^\"\s]+", _read(f)):
                self.add_secret(m.group(0))
        for f in user_dir.glob("worlds/*/world.json"):
            try:
                m = json.loads(_read(f)).get("map", {})
                self.add_place(float(m["lat"]), float(m["lon"]), str(m.get("label", "")))
            except (ValueError, KeyError, TypeError, AttributeError):
                continue
        return self

    def _settings(self, f: Path) -> None:
        if not f.is_file() or f.suffix != ".cfg":
            return
        cp = configparser.RawConfigParser(strict=False, interpolation=None)
        try:
            cp.read_string(_read(f))
        except configparser.Error:
            self.notes.append(f"{f.name} could not be read: its keys were not looked for")
            return
        for s in cp.sections():
            for k, v in cp.items(s):
                if re.search(r"(?i)key|token|secret|passw|webhook", k):
                    self.add_secret(v)
                elif re.search(r"(?i)url|host|address", k) and not re.search(r"://(?:192\.168|10\.|127\.|localhost)", v):
                    self.add_secret(v, "my-server")

    def add_place(self, lat: float, lon: float, label: str) -> None:
        """Only somewhere that looks like a home or a property: a numbered
        address, or a spot with no name. Towns and landmarks are not private."""
        m = re.match(r"\s*(\d{1,6}),?\s+([^,]{3,})", label)
        bare = re.fullmatch(r"\s*-?\d+\.\d+,\s*-?\d+\.\d+\s*", label)
        if m is None and bare is None and label.strip():
            return
        self.places.append((abs(lat), abs(lon)))
        every = {s for la, lo in self.places for v in (la, lo) for s in _starts(v)}
        self._starts = re.compile("|".join(re.escape(s) for s in sorted(every)))
        if m is not None:
            words = m.group(2).split()
            street = r"\s+".join(re.escape(w) for w in words)
            # "Main Street" is everywhere; a street name with a rarer word in it
            # gives the place away without its house number.
            rare = len(words) > 1 and any(len(w) > 4 and w.lower() not in STREET_WORDS for w in words)
            number = rf"(?:{m.group(1)},?\s+)?" if rare else rf"{m.group(1)},?\s+"
            self.addresses.append((words[0].lower(), re.compile(rf"(?i)\b{number}{street}\b")))

    def scan(self, path: str, text: str, binary: bool) -> list[Hit]:
        out: list[Hit] = []

        def line_of(pos: int) -> int:
            return text.count("\n", 0, pos) + 1 if not binary else 0

        low = text.lower()
        for v, rule in self.strings.items():
            if rule == "my-login-name":
                if v.lower() not in low:
                    continue
                for m in re.finditer(rf"(?i)(?<![A-Za-z0-9]){re.escape(v)}(?![A-Za-z0-9])", text):
                    out.append(Hit(rule, path, line_of(m.start()), v, True))
            elif v in text:
                out.append(Hit(rule, path, line_of(text.index(v)), v, True))
        if binary:
            return out
        for word, rx in self.addresses:
            for m in rx.finditer(text) if word in low else ():
                out.append(Hit("my-address", path, line_of(m.start()), m.group(0).lower(), True))
        out += self._near_places(path, text)
        return out

    def _near_places(self, path: str, text: str) -> list[Hit]:
        if self._starts is None or len(text) > BIG_TABLE:
            return []
        here = set(self._starts.findall(text))
        out, seen = [], set()
        for i, (la, lo) in enumerate(self.places):
            if here.isdisjoint(_starts(la)) or here.isdisjoint(_starts(lo)):
                continue
            lats = _lines_near(text, la)
            lons = _lines_near(text, lo) if lats else []
            for n in lats:
                if n not in seen and any(abs(n - k) <= NEAR_LINES for k in lons):
                    seen.add(n)
                    out.append(Hit("my-place", path, n, f"place {i}", True))
        return out

    def needles(self, h: Hit) -> list[str]:
        """Plain strings to look for a hit's value by, elsewhere."""
        if h.rule == "my-place":
            return _starts(self.places[int(h.value.split()[1])][0])
        return [h.value]


def _starts(v: float) -> list[str]:
    """How a number within NEAR_DEG of this one begins ("48.32", "48p32")."""
    cut = {math.floor((v + d) * 100 + 1e-9) / 100 for d in (-NEAR_DEG, 0.0, NEAR_DEG)}
    return [t for c in sorted(cut) for t in (f"{c:.2f}", f"{c:.2f}".replace(".", "p"))]


def _lines_near(text: str, v: float) -> list[int]:
    out = []
    for start in _starts(v):
        if start not in text:
            continue
        for m in re.finditer(rf"(?<![\d.]){re.escape(start)}(\d+)", text):
            if abs(float(start.replace("p", ".") + m.group(1)) - v) <= NEAR_DEG:
                out.append(text.count("\n", 0, m.start()) + 1)
    return sorted(set(out))


def _read(f: Path) -> str:
    try:
        return f.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def user_dir() -> Path | None:
    for base in (os.environ.get("APPDATA"), str(Path.home() / ".local/share"),
                 str(Path.home() / "Library/Application Support")):
        for sub in ("Godot", "godot"):
            p = Path(base or "", sub, "app_userdata", "SIMbiogenesis")
            if base and p.is_dir():
                return p
    return None


# --------------------------------------------------------------------------
# Git
# --------------------------------------------------------------------------

class Git:
    def __init__(self, root: Path):
        self.root = root

    def run(self, *args: str, check: bool = True, stdin: bytes | None = None) -> bytes:
        r = subprocess.run(["git", "-C", str(self.root), *args], capture_output=True, input=stdin)
        if check and r.returncode != 0:
            raise RuntimeError(f"git {args[0]} failed: {r.stderr.decode('utf-8', 'replace').strip()}")
        return r.stdout

    def names(self, *args: str) -> list[str]:
        return [x for x in self.run(*args).decode("utf-8", "replace").split("\0") if x]

    def blobs(self, wanted: list[tuple[str, str]]):
        """(object, path) -> yields (path, bytes), one object at a time."""
        p = subprocess.Popen(["git", "-C", str(self.root), "cat-file", "--batch"],
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        try:
            for obj, path in wanted:
                p.stdin.write(obj.encode() + b"\n")
                p.stdin.flush()
                head = p.stdout.readline().split()
                if len(head) < 3:
                    continue
                data = p.stdout.read(int(head[2]))
                p.stdout.read(1)
                if head[1] == b"blob":
                    yield path, data
        finally:
            p.stdin.close()
            p.wait()

    def objects(self, *revs: str) -> list[tuple[str, str]]:
        out = []
        for line in self.run("rev-list", "--objects", *revs).decode("utf-8", "replace").splitlines():
            obj, _, path = line.partition(" ")
            if path:
                out.append((obj, path))
        return out


# --------------------------------------------------------------------------
# The audit
# --------------------------------------------------------------------------

class Audit:
    def __init__(self, root: Path, personal: Personal | None):
        self.git = Git(root)
        self.root = root
        self.personal = personal
        self.secret_names = secret_names(root)
        self.allow = load_allow(root)
        self.hits: list[Hit] = []
        self.files = 0
        self._ref: str | None = None

    def scan(self, path: str, data: bytes, where: str = "") -> None:
        self.files += 1
        binary = b"\0" in data[:8000]
        text = data.decode("latin-1" if binary else "utf-8", "replace")
        found = scan_name(path, self.secret_names) + self.look(path, text, binary)
        if path.lower().endswith(PHOTOS) and photo_has_position(data):
            found.append(Hit("photo-position", path, 0, path.rsplit("/", 1)[-1]))
        for h in found:
            h.where = where
            if (h.path, h.rule, h.fp) not in self.allow:
                self.hits.append(h)

    def look(self, path: str, text: str, binary: bool) -> list[Hit]:
        found = scan_text(path, text, binary)
        if self.personal is not None:
            found += self.personal.scan(path, text, binary)
        for line, code, inner in [] if binary else packed_texts(text):
            for h in self.look(path, inner, False):
                h.line, h.packed = line, code
                found.append(h)
        return found

    def tree(self) -> None:
        for path in self.git.names("ls-files", "-z", "--cached", "--others", "--exclude-standard"):
            f = self.root / path
            if f.is_file():
                self.scan(path, f.read_bytes())

    def staged(self) -> None:
        names = self.git.names("diff", "--cached", "--name-only", "--diff-filter=ACMRT", "-z")
        for path, data in self.git.blobs([(f":{n}", n) for n in names if "\n" not in n]):
            self.scan(path, data)

    def commits(self, *revs: str) -> None:
        """Everything NEW in these commits: a secret added and later removed is
        still in what gets pushed. Their messages too."""
        for path, data in self.git.blobs(self.git.objects(*revs)):
            self.scan(path, data, "in a commit")
        msgs = self.git.run("log", "--format=%h%x00%B%x01", *revs).decode("utf-8", "replace")
        for chunk in msgs.split("\x01"):
            sha, _, body = chunk.strip().partition("\0")
            if body:
                self.scan(f"(message of commit {sha})", body.encode())

    def already_public(self, h: Hit) -> bool:
        """A private value in an older commit that GitHub shows already: that
        commit would have to be rewritten for nothing. In the files themselves
        (and in the next commit) it still fails. Never a key."""
        ref = self.public_ref()
        if ref == "" or not h.where or h.rule not in PUBLIC_OK:
            return False
        needles = [h.packed] if h.packed else self.personal.needles(h) if h.local else [h.value]
        args = [x for n in needles for x in ("-e", n)]
        names = self.git.run("grep", "-lIiF", "-z", *args, ref, check=False).decode("utf-8", "replace").split("\0")
        for name in filter(None, names):
            path = name[len(ref) + 1:]
            text = self.git.run("show", f"{ref}:{path}", check=False).decode("utf-8", "replace")
            if any(o.fp == h.fp for o in self.look(path, text, False)):
                return True
        return False

    def public_ref(self) -> str:
        if self._ref is None:
            self._ref = next((r for r in ("origin/HEAD", "origin/main")
                              if self.git.run("rev-parse", "-q", "--verify", r, check=False)), "")
        return self._ref

    def report(self) -> int:
        seen, bad, public = set(), [], []
        cache: dict[tuple, bool] = {}
        for h in self.hits:
            key = (h.path, h.rule, h.line, h.fp)
            if key in seen:
                continue
            seen.add(key)
            ck = (h.fp, bool(h.where))
            if ck not in cache:
                cache[ck] = self.already_public(h)
            (public if cache[ck] else bad).append(h)
        for n in (self.personal.notes if self.personal else []):
            print(f"note: {n}")
        if public:
            files = sorted({(h.path, h.rule) for h in public})
            print(f"Private, but GitHub already shows it ({len(files)} files). This does not block a push:")
            for p, rule in files:
                print(f"  {rule:<18} {p}")
        if not bad:
            print(f"sensitive_data_audit: PASS - {self.files} files, nothing new to worry about")
            return 0
        print(f"\nPRIVATE DATA FOUND ({len(bad)}). Nothing has been sent.")
        for h in bad:
            at = f"{h.path}:{h.line}" if h.line else h.path
            print(f"  {h.rule:<18} {at}   {h.shown()} {h.where}".rstrip())
        print("\n  Email or home folder:  python tools/checks/sensitive_data_audit.py --redact"
              "\n  Key, token, password:  revoke it at the service, then take it out of the file"
              "\n  In an earlier commit:  that commit must be rewritten before pushing (git rebase)"
              "\n  False alarm:           see the top of tools/checks/sensitive_data_audit.py"
              "\n  More:                  docs/LOCAL_CONFIG.md, \"Before you push\"")
        return 1


def secret_names(root: Path) -> set[str]:
    """The game's own list of files that hold secrets: one list for both."""
    m = re.search(r"const SECRET_FILES := \[(.*?)\]", _read(root / PACK_FORMAT), re.S)
    return set(re.findall(r'"([^"]+)"', m.group(1))) if m else set()


def load_allow(root: Path) -> set[tuple[str, str, str]]:
    f = root / ALLOW_FILE
    if not f.is_file():
        return set()
    return {(a["path"], a["rule"], a["id"]) for a in json.loads(f.read_text(encoding="utf-8"))["allow"]}


def redact(root: Path) -> int:
    """Blank emails and home folders in the working copy. Never keys: those have
    to be revoked, and quietly removing one would hide that."""
    a = Audit(root, None)
    n = 0
    for path in a.git.names("ls-files", "-z", "--cached", "--others", "--exclude-standard"):
        f = root / path
        if not f.is_file():
            continue
        data = f.read_bytes()
        if b"\0" in data[:8000]:
            continue
        new = data
        for h in scan_text(path, data.decode("utf-8", "replace"), False):
            if (path, h.rule, h.fp) in a.allow:
                continue
            if h.rule == "email":
                new = re.sub(re.escape(h.value.encode()), b"redacted@example.invalid", new, flags=re.I)
            elif h.rule == "home-folder":
                user = HOME.search(h.value + "/").group(1)
                new = new.replace(h.value.encode(), h.value[:-len(user)].encode() + b"someone")
        if new != data:
            f.write_bytes(new)
            n += 1
            print(f"redacted {path}")
    print(f"{n} file{'' if n == 1 else 's'} changed. Read the diff: a redacted address may need a real "
          "replacement, such as the project's page.")
    return n


HOOK = """#!/bin/sh
# Written by tools/checks/sensitive_data_audit.py --install-hooks
top="$(git rev-parse --show-toplevel)"
script="$top/tools/checks/sensitive_data_audit.py"
[ -f "$script" ] || script="$(git rev-parse --git-common-dir)/hooks/sensitive_data_audit.py"
for py in python3 python "py -3"; do
	if $py -c "" >/dev/null 2>&1; then
		exec $py "$script" --root "$top" %s
	fi
done
echo "Python was not found, so the private-data check could not run. Nothing was sent." >&2
exit 2
"""


def install_hooks(root: Path) -> int:
    git = Git(root)
    custom = git.run("config", "--get", "core.hooksPath", check=False).decode().strip()
    if custom:
        print(f"This clone keeps its hooks in {custom} (core.hooksPath): add the check there by hand.")
        return 2
    hooks = Path(git.run("rev-parse", "--path-format=absolute", "--git-common-dir").decode().strip()) / "hooks"
    hooks.mkdir(exist_ok=True)
    for name, arg in (("pre-commit", "--staged"), ("pre-push", '--push "$1"')):
        f = hooks / name
        if f.exists() and "sensitive_data_audit" not in _read(f):
            print(f"{f} already exists and is not ours: left alone.")
            return 2
        f.write_bytes((HOOK % arg).encode())
        f.chmod(0o755)
    # A branch from before this check still gets it.
    shutil.copyfile(__file__, hooks / "sensitive_data_audit.py")
    print(f"Installed. Every commit and push from this clone is checked now ({hooks}).")
    return 0


def push(a: Audit, remote: str, lines: list[str]) -> None:
    """git feeds a pre-push hook: <local ref> <local sha> <remote ref> <remote sha>."""
    tips = [p[1] for p in (ln.split() for ln in lines) if len(p) == 4 and p[1] != ZERO]
    if tips:
        a.commits(*tips, "--not", f"--remotes={remote}" if remote else "--remotes")


# --------------------------------------------------------------------------
# Self-check: plants each kind of leak in a throwaway repository. The samples
# are put together at run time, so this file does not trip its own rules.
# --------------------------------------------------------------------------

def self_check() -> int:
    ok = total = 0

    def check(name: str, cond: bool) -> None:
        nonlocal ok, total
        total += 1
        ok += bool(cond)
        if not cond:
            print(f"FAIL {name}")

    def rules(text: str) -> set[str]:
        return {h.rule for h in scan_text("a.gd", text, False)}

    def token(iat: int) -> str:
        enc = [base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip("=")
               for d in ({"alg": "HS256", "typ": "JWT"}, {"iss": "abcdef0123456789", "iat": iat})]
        return ".".join(enc + ["Qm9vbVNoYWthTGFrYTEyMzQ1Njc4OTA"])

    mail = "jo.bloggs" + "@" + "gmail.com"
    rnd = "q7Zt2LmX9vRb4KcW8sJd3NfG6hYp1TeU5aQo"
    for rule, text in [
        ("email", f'"User-Agent: Game/1.0 ({mail})"'),
        ("aws-key", "AKIA" + "Q7ZT2LMX9VRB4KCW"),
        ("google-key", "AIza" + rnd[:35]),
        ("github-token", "ghp_" + rnd),
        ("ai-key", "sk-" + "ant-" + rnd),
        ("slack-token", "xoxb-" + rnd),
        ("mapillary-token", "MLY|" + "1234567890123|" + "0123456789abcdef0123456789"),
        ("discord-webhook", "https://discord.com/api/webhooks/" + "123456789012345678/" + rnd + rnd),
        ("private-key", "-----BEGIN " + "RSA PRIVATE KEY-----"),
        ("login-token", token(1712345678)),
        ("home-assistant-cloud", "https://" + "abcdefgh12345678ijklmnop90" + ".ui.nabu.casa"),
        ("password-in-url", "http://" + "admin:hunter22" + "@10.0.0.5/"),
        ("quoted-secret", 'api_key' + f' = "{rnd}"'),
        ("quoted-secret", 'const WIFI_PASSWORD' + f' := "{rnd[:16]}"'),
        ("home-folder", "C:/Users/" + "jbloggs/Documents/x.glb"),
        ("home-folder", "C:\\\\Users\\\\" + "jbloggs\\\\x"),
        ("home-folder", "/home/" + "jbloggs/game"),
    ]:
        check(f"{rule} found", rule in rules(text))
    for what, text in [
        ("example address", "someone" + "@" + "example.com"),
        ("noreply address", "noreply" + "@" + "anthropic.com"),
        ("a tool's co-author line", "cursoragent" + "@" + "cursor.com"),
        ("picture name", "icon" + "@2x.png"),
        ("git address", "git" + "@" + "github.com:a/b.git"),
        ("decorator", "@export var x := 1\n@onready var y = $Z"),
        ("placeholder key", 'api_key="YOUR_OPENTOPOGRAPHY_API_KEY"'),
        ("code path", 'token = "res://core/ha/ha_token2.gd"'),
        ("our test token", token(TEST_TOKEN_ISSUED)),
        ("example folder", "C:/Users/" + "someone/Pictures/stars.png"),
        ("web address with a port", "http://localhost:8123/api"),
        ("the project's page", "Game/1.0 (+https://github.com/SamSmith17/SIMbiogenesis)"),
    ]:
        check(f"{what} is fine (got {rules(text)})", not rules(text))

    check("a secret file name", bool(scan_name("x/ha_profiles.cfg", {"ha_profiles.cfg"})))
    check("a key file", bool(scan_name("certs/me.pem", set())))
    check("a template is fine", not scan_name("docs/config-templates/ha_connection.example.cfg", set()))
    check("the game's secret list is read", "ha_profiles.cfg" in secret_names(ROOT))

    ifd = struct.pack("<H", 1) + struct.pack("<HHII", 0x8825, 4, 1, 26) + struct.pack("<I", 0)
    sub = struct.pack("<H", 1) + struct.pack("<HHII", 2, 5, 3, 0)
    tiff = b"II*\0" + struct.pack("<I", 8) + ifd + sub
    check("a photo with a position", photo_has_position(b"\xff\xd8\xff\xe1\0\0Exif\0\0" + tiff))
    check("a photo without one", not photo_has_position(b"\xff\xd8\xff\xe1\0\0Exif\0\0II*\0" + struct.pack("<IH", 8, 0)))

    me = Personal()
    me.add_place(12.34567, -98.76543, "4321, Old Mill Road, Nowhere, Some County")
    me.add_place(1.2345, -2.3456, "77, Quillfeather Lane, Nowhere")
    me.add_place(51.1789, -1.8262, "Stonehenge, Amesbury, England")
    me.add_secret(rnd)
    me.strings["jbloggs"] = "my-login-name"

    def mine(text: str) -> set[str]:
        return {h.rule for h in me.scan("a.gd", text, False)}

    check("my place", "my-place" in mine("var lat := 12.3459\nvar lon := -98.7650"))
    check("my place in a map export", "my-place" in mine("<coordinates>-98.7654301,12.3456702,0</coordinates>"))
    check("my place in a file name", "my-place" in mine("loc_12p3457_n98p7654.tres"))
    check("one matching number is not a place", not mine("var x := 12.3456"))
    packed = base64.b64encode(gzip.compress(b'{"lat": 12.3457, "lon": -98.7654}')).decode()
    check("my place inside a share code", "my-place" in {h.rule for h in Audit(ROOT, me).look("a.gd", f'"SMB2:{packed}"', False)})
    check("another place", not mine("12.9999, -98.1111"))
    check("a landmark is not private", not mine("51.1789, -1.8262"))
    check("my address", "my-address" in mine("send it to 4321 Old Mill Road please"))
    check("a rare street name without its number", "my-address" in mine("the Quillfeather Lane site"))
    check("a common one is not private", not mine("an old mill road"))
    check("my secret", "my-secret" in mine(f"x = {rnd}"))
    check("my login name", "my-login-name" in mine("c-users-" + "jbloggs-documents"))
    check("never shown", all(rnd not in h.shown() for h in me.scan("a", f"x = {rnd}", False)))

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "repo"
        bare = Path(tmp) / "hub.git"
        root.mkdir()
        g = Git(root)
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(bare)], check=True)
        g.run("init", "-q", "-b", "main")
        for k, v in (("user.name", "t"), ("user.email", "t" + "@" + "example.com"), ("core.autocrlf", "false")):
            g.run("config", k, v)
        g.run("remote", "add", "origin", str(bare))

        def commit(name: str, text: str, msg: str = "x") -> str:
            (root / name).write_text(text, encoding="utf-8")
            g.run("add", "-A")
            g.run("commit", "-q", "--no-verify", "-m", msg)
            return g.run("rev-parse", "HEAD").decode().strip()

        def audit(fn, personal: Personal | None = None) -> Audit:
            a = Audit(root, personal)
            fn(a)
            return a

        first = commit("a.gd", "lat = 12.3457\nlon = -98.7654\n")
        check("clean tree passes", not audit(lambda a: a.tree()).hits)
        g.run("push", "-q", "origin", "main")
        g.run("remote", "set-head", "origin", "main")
        a = audit(lambda a: a.tree(), me)
        check("a place in the files fails even when public", a.hits and not any(a.already_public(h) for h in a.hits))
        moved = commit("a2.gd", "# again\nlat = 12.3457\nlon = -98.7654\n")
        a = audit(lambda a: a.commits(f"{first}..{moved}"), me)
        check("in a commit, a place GitHub shows does not block", a.hits and all(a.already_public(h) for h in a.hits))
        g.run("reset", "-q", "--hard", first)
        (root / "new.gd").write_text(mail, encoding="utf-8")
        check("a file not yet added is checked", bool(audit(lambda a: a.tree()).hits))
        check("not staged: the commit check ignores it", not audit(lambda a: a.staged()).hits)
        g.run("add", "new.gd")
        check("staged: the commit check finds it", bool(audit(lambda a: a.staged()).hits))
        commit("new.gd", mail)
        tip = commit("new.gd", "gone")
        line = [f"refs/heads/main {tip} refs/heads/main {first}"]
        check("gone from the files", not audit(lambda a: a.tree()).hits)
        check("but the push still carries it", bool(audit(lambda a: push(a, "origin", line)).hits))
        check("deleting a branch is fine", not audit(lambda a: push(a, "origin", [f"(delete) {ZERO} x {first}"])).hits)
        g.run("reset", "-q", "--hard", first)
        tip = commit("b.gd", "x", f"Thanks {mail}")
        check("a commit message", bool(audit(lambda a: a.commits(f"{first}..{tip}")).hits))
        (root / "c.gd").write_bytes(f"a {mail} b C:/Users/".encode() + b"jbloggs/x\r\n")
        check("redact changes the file", redact(root) == 1)
        check("redact keeps the rest",
              (root / "c.gd").read_bytes() == b"a redacted" + b"@example.invalid b C:/Users/" + b"someone/x\r\n")
        check("redacted tree passes", not audit(lambda a: a.tree()).hits)

        # The hooks themselves, through git. No settings on this "computer".
        check("hooks install", install_hooks(root) == 0)
        env = {**os.environ, "SIMBIO_AUDIT_GENERAL_ONLY": "1"}
        (root / "d.gd").write_text(mail, encoding="utf-8")
        g.run("add", "d.gd")
        r = subprocess.run(["git", "-C", str(root), "commit", "-q", "-m", "x"], capture_output=True, env=env)
        check("git commit is refused", r.returncode != 0 and b"PRIVATE DATA" in r.stdout + r.stderr)
        g.run("commit", "-q", "--no-verify", "-m", "x")
        r = subprocess.run(["git", "-C", str(root), "push", "-q", "origin", "main"], capture_output=True, env=env)
        check("git push is refused", r.returncode != 0 and b"PRIVATE DATA" in r.stdout + r.stderr)
        g.run("reset", "-q", "--hard", tip + "~1")
        commit("e.gd", "fine")
        r = subprocess.run(["git", "-C", str(root), "push", "-q", "origin", "main"], capture_output=True, env=env)
        check("a clean push goes through", r.returncode == 0)

        # What GitHub already shows: an email in an older commit is listed, not blocked.
        commit("f.gd", mail)
        g.run("push", "-q", "--no-verify", "origin", "main")
        a = audit(lambda a: a.tree())
        check("an email in the files fails even when public", a.hits and not any(a.already_public(h) for h in a.hits))
        (root / "g.gd").write_text(f"staged {mail}", encoding="utf-8")
        g.run("add", "g.gd")
        a = audit(lambda a: a.staged())
        check("so does a staged one", a.hits and not any(a.already_public(h) for h in a.hits))
        tip = commit("g.gd", f"again {mail}")
        a = audit(lambda a: a.commits(f"{tip}~1..{tip}"))
        check("in a commit, an email GitHub shows does not block", a.hits and all(a.already_public(h) for h in a.hits))
        tip = commit("h.gd", f"other {mail.replace('@', 'x@')}")
        a = audit(lambda a: a.commits(f"{tip}~1..{tip}"))
        check("another email in a commit does", a.hits and not any(a.already_public(h) for h in a.hits))
        tip = commit("f.gd", "ghp_" + rnd)
        g.run("push", "-q", "--no-verify", "origin", "main")
        a = audit(lambda a: a.commits(f"{tip}~1..{tip}"))
        check("a key always blocks", a.hits and not any(a.already_public(h) for h in a.hits))

    print(f"sensitive_data_audit --self-check: {'PASS' if ok == total else 'FAIL'} ({ok}/{total})")
    return 0 if ok == total else 1


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", default=str(ROOT), help=argparse.SUPPRESS)
    ap.add_argument("--staged", action="store_true", help="only what the next commit would add (the pre-commit hook)")
    ap.add_argument("--push", metavar="REMOTE", nargs="?", const="", help="what git is about to push, on stdin (the pre-push hook)")
    ap.add_argument("--range", metavar="A..B", help="everything new in these commits")
    ap.add_argument("--history", action="store_true", help="everything ever committed")
    ap.add_argument("--general-only", action="store_true", help="skip this computer's own values (what GitHub runs)")
    ap.add_argument("--redact", action="store_true")
    ap.add_argument("--install-hooks", action="store_true")
    ap.add_argument("--self-check", action="store_true")
    ap.add_argument("--ids", action="store_true", help="print the ids sensitive_data_allow.json needs")
    args = ap.parse_args()
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    root = Path(args.root)
    if args.self_check:
        return self_check()
    if args.install_hooks:
        return install_hooks(root)
    if args.redact:
        redact(root)
    personal = None
    if not args.general_only and os.environ.get("SIMBIO_AUDIT_GENERAL_ONLY", "") != "1":
        personal = Personal().load(user_dir(), secret_names(root) | secret_names(ROOT))
    a = Audit(root, personal)
    if args.push is not None:
        push(a, args.push, sys.stdin.read().splitlines())
    elif args.staged:
        a.staged()
    elif args.range:
        a.commits(args.range)
    elif args.history:
        a.commits("--all")
    else:
        a.tree()
    if args.ids:
        for h in a.hits:
            if not h.local:
                print(json.dumps({"path": h.path, "rule": h.rule, "id": h.fp, "why": ""}))
    return a.report()


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, OSError) as e:
        # Could not look is not the same as clean: a hook must stop here.
        print(f"sensitive_data_audit could not run: {e}", file=sys.stderr)
        sys.exit(2)
