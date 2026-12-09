"""Builds the globe's sea-ice data from the NSIDC Sea Ice Index (G02135 v4.0).

Source: NOAA/NSIDC Sea Ice Index, monthly sea-ice concentration GeoTIFFs,
January 1979 to the newest complete month, both poles. Open, no login:
https://noaadata.apps.nsidc.org/NOAA/G02135/{north,south}/monthly/geotiff/<MM_Mon>/
{N,S}_YYYYMM_concentration_v4.0.tif . NSIDC asks for a citation (CREDITS.md).

    python tools/globe/sea_ice_build.py [--cache <dir>] [--out core/globe/data/sea_ice]
        [--step 2] [--only-year 1979] [--clim-recent-years 10] [--download-only]

The monthly files (about 0.65 MB each, ~750 MB for both poles) are downloaded
once into --cache (a temp folder, never the repo). Each is an uncompressed
16-bit palette TIFF on NSIDC's own 25 km polar stereographic grid (north
304 x 448 = EPSG:3411, south 316 x 332 = EPSG:3412): values 0..1000 = concentration
x 10, 2510 = the pole hole, 2530 = coast, 2540 = land. Pillow cannot open them;
the strips are read with the standard library and numpy.

The grids are KEPT (no reprojection here): GlobeSeaIce (core/globe/globe_sea_ice.gd)
projects a latitude / longitude onto them. What is written, per pole:

  <pole>_mask.bin        ocean 0 / coast 1 / land 2 per cell
  <pole>_<YYYY>.bin      that year's months, concentration in --step % units
  <pole>_early.bin       12 monthly medians of 1979..1988 (dates before 2003, before
                         the record and the 1987-88 gap)
  <pole>_recent.bin      12 monthly medians of the last 10 complete years (dates from
                         2003 the record lacks, and after the record)
  index.json             what exists, the source, the build date, the grids

File layout (little endian): a 20-byte header, then a zlib stream.
   0  "SICE"            4  version (1)       5  pole (0 north, 1 south)
   6  kind (0 mask, 1 year, 2 climatology)   7  step (percent per stored unit)
   8  year_a u16        10 months_mask u16 (bit m-1: month m is stored)
  12  width u16         14 height u16        16 year_b u16   18 reserved
  year_a / year_b: the year (both) for a year file, first / last year of a
  climatology, 0 for the mask.
The zlib stream holds one width x height plane per stored month, in month
order, each cell = round(concentration % / step). Land and coast cells store 0
(the mask file says which they are). The pole hole is filled with the mean of
the ice round it (the 2007-on hole is small; the 1979-87 one is ~1250 km).
Months NSIDC does not publish (Dec 1987, Jan 1988) are simply absent.
"""
import argparse
import json
import os
import re
import struct
import sys
import tempfile
import time
import urllib.request
import zlib
from concurrent.futures import ThreadPoolExecutor

import numpy as np

BASE = "https://noaadata.apps.nsidc.org/NOAA/G02135/%s/monthly/geotiff/"
POLES = [("north", "N", 0), ("south", "S", 1)]
MONTH_DIRS = ["01_Jan", "02_Feb", "03_Mar", "04_Apr", "05_May", "06_Jun",
              "07_Jul", "08_Aug", "09_Sep", "10_Oct", "11_Nov", "12_Dec"]
GRIDS = {  # width, height, x of the left edge (m), y of the top edge (m), cell (m)
    "north": (304, 448, -3850000.0, 5850000.0, 25000.0),
    "south": (316, 332, -3950000.0, 4350000.0, 25000.0),
}
CODE_HOLE = 2510
CODE_COAST = 2530
CODE_LAND = 2540
MAGIC = b"SICE"
VERSION = 1
KIND_MASK, KIND_YEAR, KIND_CLIM = 0, 1, 2
UA = {"User-Agent": "SIMbiogenesis sea ice build"}


# -- download -----------------------------------------------------------------

def list_files(pole: str, letter: str) -> dict:
    """{(year, month): url} for every concentration file of one pole."""
    out = {}
    for mi, d in enumerate(MONTH_DIRS):
        url = BASE % pole + d + "/"
        req = urllib.request.Request(url, headers=UA)
        with urllib.request.urlopen(req, timeout=60) as r:
            html = r.read().decode("utf-8", "replace")
        for m in set(re.findall(r'%s_(\d{6})_concentration_v4\.0\.tif' % letter, html)):
            y, mo = int(m[:4]), int(m[4:])
            if mo == mi + 1:
                out[(y, mo)] = "%s%s_%s_concentration_v4.0.tif" % (url, letter, m)
    return out


def fetch(url: str, cache: str) -> str:
    p = os.path.join(cache, url.rsplit("/", 1)[1])
    if os.path.exists(p) and os.path.getsize(p) > 1000:
        return p
    for attempt in range(5):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=90) as r:
                data = r.read()
            with open(p + ".tmp", "wb") as f:
                f.write(data)
            os.replace(p + ".tmp", p)
            return p
        except Exception:
            if attempt == 4:
                raise
            time.sleep(2.0 * (attempt + 1))
    return p


# -- the TIFF -----------------------------------------------------------------

def read_tiff(path: str) -> np.ndarray:
    """An uncompressed single-band 16-bit TIFF (strips) as a uint16 array."""
    d = open(path, "rb").read()
    bo = "<" if d[:2] == b"II" else ">"
    off = struct.unpack(bo + "I", d[4:8])[0]
    n = struct.unpack(bo + "H", d[off:off + 2])[0]
    size = {1: 1, 2: 1, 3: 2, 4: 4, 12: 8}
    fmt = {1: "B", 3: "H", 4: "I", 12: "d"}
    tags = {}
    for i in range(n):
        tag, typ, cnt, val = struct.unpack(bo + "HHII", d[off + 2 + i * 12:off + 14 + i * 12])
        if typ not in fmt:
            continue
        nb = size[typ] * cnt
        raw = d[off + 10 + i * 12:off + 10 + i * 12 + nb] if nb <= 4 else d[val:val + nb]
        tags[tag] = struct.unpack(bo + str(cnt) + fmt[typ], raw)
    if tags[259][0] != 1 or tags[258][0] != 16:
        raise SystemExit("%s: expected an uncompressed 16-bit TIFF" % path)
    w, h, rps = tags[256][0], tags[257][0], tags[278][0]
    a = np.empty((h, w), dtype=np.uint16)
    for s, (o, c) in enumerate(zip(tags[273], tags[279])):
        r0 = s * rps
        rows = min(c // (w * 2), h - r0)
        a[r0:r0 + rows] = np.frombuffer(d[o:o + rows * w * 2], dtype=bo + "u2").reshape(rows, w)
    return a


# -- cells --------------------------------------------------------------------

def mask_of(raw: np.ndarray) -> np.ndarray:
    """0 ocean (incl. the pole hole), 1 coast, 2 land."""
    m = np.zeros(raw.shape, dtype=np.uint8)
    m[raw == CODE_COAST] = 1
    m[(raw == CODE_LAND) | ((raw > 1000) & (raw != CODE_HOLE) & (raw != CODE_COAST))] = 2
    return m


def concentration(raw: np.ndarray, mask: np.ndarray) -> np.ndarray:
    """Percent 0..100 as float32; land / coast 0; the pole hole = the mean of
    the ice cells touching it."""
    c = np.where(raw <= 1000, raw.astype(np.float32) / 10.0, 0.0).astype(np.float32)
    hole = (raw == CODE_HOLE) & (mask == 0)
    if hole.any():
        # Cells next to the hole that carry data (ocean, not the hole itself).
        ring = np.zeros_like(hole)
        ring[1:, :] |= hole[:-1, :]
        ring[:-1, :] |= hole[1:, :]
        ring[:, 1:] |= hole[:, :-1]
        ring[:, :-1] |= hole[:, 1:]
        ring &= (raw <= 1000) & (mask == 0)
        fill = float(c[ring].mean()) if ring.any() else 100.0
        c[hole] = fill
    c[mask != 0] = 0.0
    return c


def quantize(c: np.ndarray, step: int) -> np.ndarray:
    return np.clip(np.round(c / float(step)), 0, int(round(100.0 / step))).astype(np.uint8)


# -- files --------------------------------------------------------------------

def pack(pole_i: int, kind: int, step: int, year_a: int, year_b: int, months: dict,
         w: int, h: int) -> bytes:
    mmask = 0
    body = bytearray()
    for m in sorted(months):
        mmask |= 1 << (m - 1)
        body += months[m].tobytes()
    head = MAGIC + struct.pack("<BBBBHHHHHH", VERSION, pole_i, kind, step, year_a, mmask, w, h, year_b, 0)
    return head + zlib.compress(bytes(body), 9)


def median_clim(cubes: list) -> dict:
    """Month -> median plane over a list of {month: plane} dicts (months a year
    lacks are skipped)."""
    out = {}
    for m in range(1, 13):
        planes = [c[m] for c in cubes if m in c]
        if planes:
            out[m] = np.median(np.stack(planes), axis=0)
    return out


def build_pole(pole: str, letter: str, pole_i: int, cache: str, out: str, step: int,
               only_year: int, recent_years: int, download_only: bool) -> dict:
    files = list_files(pole, letter)
    if only_year:
        files = {k: v for k, v in files.items() if k[0] == only_year}  # a size test, not a build
    print("%s: %d monthly files, %d-%02d .. %d-%02d" % (pole, len(files), *min(files), *max(files)))
    keys = sorted(files)
    t0 = time.time()
    with ThreadPoolExecutor(8) as ex:
        paths = list(ex.map(lambda k: fetch(files[k], cache), keys))
    print("  downloaded / cached in %.0f s" % (time.time() - t0))
    if download_only:
        return {}
    w, h, _x0, _y0, _cell = GRIDS[pole]
    mask = None
    mask_bad = 0
    years: dict = {}
    for k, p in zip(keys, paths):
        raw = read_tiff(p)
        if raw.shape != (h, w):
            raise SystemExit("%s is %s, expected %s" % (p, raw.shape, (h, w)))
        m = mask_of(raw)
        if mask is None:
            mask = m
        else:
            mask_bad += int((m != mask).sum())
        years.setdefault(k[0], {})[k[1]] = quantize(concentration(raw, mask), step)
    print("  cells whose land / coast flag differs from the first month's: %d" % mask_bad)
    os.makedirs(out, exist_ok=True)
    info = {"years": {}, "grid": {"width": w, "height": h, "x0": GRIDS[pole][2], "y0": GRIDS[pole][3],
                                   "cell_m": GRIDS[pole][4]}}
    blob = pack(pole_i, KIND_MASK, 1, 0, 0, {1: mask}, w, h)
    with open(os.path.join(out, "%s_mask.bin" % pole), "wb") as f:
        f.write(blob)
    total = len(blob)
    for y in sorted(years):
        blob = pack(pole_i, KIND_YEAR, step, y, y, years[y], w, h)
        with open(os.path.join(out, "%s_%d.bin" % (pole, y)), "wb") as f:
            f.write(blob)
        total += len(blob)
        info["years"][str(y)] = sum(1 << (m - 1) for m in years[y])
    # Climatologies, from the quantized planes (a median of whole steps).
    early = [years[y] for y in range(1979, 1989) if y in years]
    complete = [y for y in sorted(years) if len(years[y]) == 12]
    rec_y = complete[-recent_years:]
    for name, cubes, ya, yb in (("early", early, 1979, 1988),
                                ("recent", [years[y] for y in rec_y],
                                 rec_y[0] if rec_y else 0, rec_y[-1] if rec_y else 0)):
        if not cubes:
            continue
        clim = {m: quantize(v * step, step) for m, v in median_clim(cubes).items()}
        blob = pack(pole_i, KIND_CLIM, step, ya, yb, clim, w, h)
        with open(os.path.join(out, "%s_%s.bin" % (pole, name)), "wb") as f:
            f.write(blob)
        total += len(blob)
        info[name] = {"first_year": ya, "last_year": yb, "months": sorted(clim)}
    info["bytes"] = total
    print("  wrote %d files, %.2f MB" % (len(years) + 3, total / 1e6))
    return info


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", default=os.path.join(tempfile.gettempdir(), "simbio_nsidc_g02135"))
    ap.add_argument("--out", default="core/globe/data/sea_ice")
    ap.add_argument("--step", type=int, default=5,
                    help="percent per stored unit (5 = ~90 KB a year a pole; 2 = ~135 KB, 1 = ~170 KB)")
    ap.add_argument("--only-year", type=int, default=0, help="test: build just this year")
    ap.add_argument("--clim-recent-years", type=int, default=10)
    ap.add_argument("--download-only", action="store_true")
    ap.add_argument("--poles", default="north,south")
    a = ap.parse_args()
    os.makedirs(a.cache, exist_ok=True)
    meta = {"source": "NOAA/NSIDC Sea Ice Index, G02135 v4.0, monthly sea-ice concentration GeoTIFFs",
            "url": "https://nsidc.org/data/g02135", "access": "open, no login",
            "citation": "Fetterer, F., K. Knowles, W. N. Meier, M. Savoie, A. K. Windnagel. "
                        "Sea Ice Index, Version 4. NSIDC, Boulder, Colorado USA.",
            "step_percent": a.step, "built": time.strftime("%Y-%m-%d"),
            "encoding": "per pole: <pole>_mask.bin, <pole>_<year>.bin, <pole>_early.bin, <pole>_recent.bin; "
                        "see tools/globe/sea_ice_build.py",
            "version": VERSION}
    for pole, letter, pi in POLES:
        if pole not in a.poles.split(","):
            continue
        meta[pole] = build_pole(pole, letter, pi, a.cache, a.out, a.step, a.only_year,
                                a.clim_recent_years, a.download_only)
    if a.download_only:
        return
    p = os.path.join(a.out, "index.json")
    with open(p, "w", encoding="utf-8", newline="\n") as f:
        json.dump(meta, f, indent=1)
    print("wrote", p)


if __name__ == "__main__":
    main()
