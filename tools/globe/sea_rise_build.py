"""Builds the globe's sea-level-rise layer: for every low coastal cell, the
rise of the sea (m) at which ocean water can first reach it.

Source: AWS Terrain Tiles, Terrarium encoding (Mapzen; ETOPO1 under the sea,
SRTM / GMTED and others on land; attribution in CREDITS.md), zoom 5 (~4.9 km
at the equator), metres about mean sea level (EGM96).

    python tools/globe/sea_rise_build.py [--zoom 5] [--cache <dir>]
        [--out core/globe/data/sea_rise.png]

Method (a bathtub with connectivity, not a flood model):
1. Mosaic the Mercator tiles and resample to an equirect grid (north up,
   longitude -180 at the left; rows past 85.05 degrees have no data).
2. The SEA: cells at or below 0 m joined (4-connected) to the world ocean,
   seeded in the Pacific, plus seeds for seas whose straits are narrower
   than a cell (Black Sea, Marmara, Azov). Basins walled off by land (the
   Caspian, the Dead Sea, Qattara, Death Valley) stay apart.
3. A priority flood from the coast over land up to MAX_RISE_M: a cell's
   value is the lowest sea level at which water can walk to it, never
   through ground higher than that. Land heights are whole metres at this
   zoom, so each is taken ROUND_M lower (the bottom of its metre).
Output PNG (RGB): R = rise / MAX_RISE_M (0..255), G = 255 where a land cell
floods by MAX_RISE_M, B = 255 for the sea. A JSON sidecar records the source.
Ignores dikes, levees and every defence, and land motion.
"""
import argparse
import heapq
import io
import json
import math
import os
import sys
import tempfile
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

import numpy as np
from PIL import Image

URL = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/%d/%d/%d.png"
MAX_RISE_M = 10.0
## Terrarium's land heights at low zoom are whole metres: a cell that reads
## 1 m stands anywhere from 0.5 to 1.5 m, so it is taken at its lower half.
ROUND_M = 0.5
MERC_LAT = 85.05112878


def fetch(z, x, y, cache):
    p = os.path.join(cache, "%d_%d_%d.png" % (z, x, y))
    if not os.path.exists(p):
        req = urllib.request.Request(URL % (z, x, y), headers={"User-Agent": "SIMbiogenesis sea rise build"})
        for attempt in range(4):
            try:
                with urllib.request.urlopen(req, timeout=60) as r:
                    data = r.read()
                with open(p + ".tmp", "wb") as f:
                    f.write(data)
                os.replace(p + ".tmp", p)
                break
            except Exception as e:  # retry a flaky request
                if attempt == 3:
                    raise
                time.sleep(2.0 * (attempt + 1))
    a = np.asarray(Image.open(p).convert("RGB"), dtype=np.float32)
    return a[:, :, 0] * 256.0 + a[:, :, 1] + a[:, :, 2] / 256.0 - 32768.0


def mosaic(z, cache):
    n = 2 ** z
    out = np.zeros((n * 256, n * 256), dtype=np.float32)
    jobs = [(x, y) for y in range(n) for x in range(n)]
    with ThreadPoolExecutor(8) as ex:
        for (x, y), tile in zip(jobs, ex.map(lambda xy: fetch(z, xy[0], xy[1], cache), jobs)):
            out[y * 256:(y + 1) * 256, x * 256:(x + 1) * 256] = tile
    return out


def to_equirect(merc):
    size = merc.shape[0]
    w, h = size, size // 2
    lat = 90.0 - (np.arange(h) + 0.5) / h * 180.0
    ok = np.abs(lat) < MERC_LAT
    phi = np.radians(np.clip(lat, -MERC_LAT, MERC_LAT))
    my = (1.0 - np.log(np.tan(phi) + 1.0 / np.cos(phi)) / math.pi) / 2.0 * size
    rows = np.clip(my.astype(np.int64), 0, size - 1)
    eq = merc[rows, :]
    eq[~ok, :] = np.nan
    return eq, w, h


# Seas joined to the ocean only by a strait narrower than a grid cell, so
# the flood cannot find the join: each gets its own seed (lat, lon).
# Inland basins below sea level (the Caspian, the Dead Sea, Qattara, Death
# Valley) are deliberately absent.
SEA_SEEDS = [
    (0.0, -160.0),   # the Pacific (and with it every ocean)
    (43.0, 34.0),    # the Black Sea (the Bosporus is ~1 km wide)
    (40.75, 28.0),   # the Sea of Marmara (the Dardanelles)
    (46.0, 36.5),    # the Sea of Azov (the Kerch Strait)
]


def ocean(eq, w, h):
    """Cells at or below 0 m joined to a seed through cells at or below 0 m
    (4-connected, longitude wraps). A plain BFS over the whole grid."""
    low = bytearray((np.nan_to_num(eq, nan=1.0) <= 0.0).astype(np.uint8).tobytes())
    seen = bytearray(w * h)
    front = []
    for lat, lon in SEA_SEEDS:
        y = int((90.0 - lat) / 180.0 * h)
        x = int((lon + 180.0) / 360.0 * w) % w
        i = y * w + x
        if not low[i]:
            raise SystemExit("sea seed %s is not sea" % str((lat, lon)))
        seen[i] = 1
        front.append(i)
    n = w * h
    while front:
        nxt = []
        app = nxt.append
        for i in front:
            x = i % w
            for j in (i - w, i + w, i - x + (x + 1) % w, i - x + (x - 1) % w):
                if 0 <= j < n and low[j] and not seen[j]:
                    seen[j] = 1
                    app(j)
        front = nxt
    return np.frombuffer(bytes(seen), dtype=np.uint8).reshape(h, w).astype(bool)


def flood(eq, sea, w, h):
    elev = np.nan_to_num(eq, nan=1e4)
    spill = np.full((h, w), np.inf, dtype=np.float32)
    # The frontier: land cells (not sea) next to the sea, at most MAX_RISE_M up.
    nb = np.zeros((h, w), dtype=bool)
    nb[1:, :] |= sea[:-1, :]
    nb[:-1, :] |= sea[1:, :]
    nb |= np.roll(sea, 1, axis=1) | np.roll(sea, -1, axis=1)
    front = nb & ~sea & (elev <= MAX_RISE_M)
    ys, xs = np.nonzero(front)
    heap = [(max(float(elev[y, x]) - ROUND_M, 0.0), int(y), int(x)) for y, x in zip(ys, xs)]
    heapq.heapify(heap)
    for v, y, x in heap:
        spill[y, x] = v
    done = np.zeros((h, w), dtype=bool)
    while heap:
        v, y, x = heapq.heappop(heap)
        if done[y, x]:
            continue
        done[y, x] = True
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            yy, xx = y + dy, (x + dx) % w
            if not (0 <= yy < h) or done[yy, xx] or sea[yy, xx]:
                continue
            e = float(elev[yy, xx]) - ROUND_M
            if e > MAX_RISE_M:
                continue
            nv = max(v, e, 0.0)
            if nv < spill[yy, xx]:
                spill[yy, xx] = nv
                heapq.heappush(heap, (nv, yy, xx))
    return spill, done


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--zoom", type=int, default=5)
    ap.add_argument("--cache", default=os.path.join(tempfile.gettempdir(), "simbio_terrarium"))
    ap.add_argument("--out", default="core/globe/data/sea_rise.png")
    a = ap.parse_args()
    os.makedirs(a.cache, exist_ok=True)
    t0 = time.time()
    merc = mosaic(a.zoom, a.cache)
    print("mosaic", merc.shape, "%.0f s" % (time.time() - t0))
    eq, w, h = to_equirect(merc)
    del merc
    sea = ocean(eq, w, h)
    print("sea share %.3f" % sea.mean(), "%.0f s" % (time.time() - t0))
    spill, done = flood(eq, sea, w, h)
    land = done & ~sea
    print("low land cells", int(land.sum()), "%.0f s" % (time.time() - t0))
    rgb = np.zeros((h, w, 3), dtype=np.uint8)
    rgb[:, :, 0] = np.where(land, np.clip(np.round(spill / MAX_RISE_M * 255.0), 0, 255), 0).astype(np.uint8)
    rgb[:, :, 1] = np.where(land, 255, 0).astype(np.uint8)
    rgb[:, :, 2] = np.where(sea, 255, 0).astype(np.uint8)
    Image.fromarray(rgb, "RGB").save(a.out, optimize=True)
    side = {"source": "AWS Terrain Tiles (Terrarium), zoom %d" % a.zoom, "max_rise_m": MAX_RISE_M,
        "size": [w, h], "round_m": ROUND_M, "seeds": SEA_SEEDS, "built": time.strftime("%Y-%m-%d"),
        "method": "bathtub with connectivity: priority flood from the world ocean over land <= max_rise_m"}
    with open(os.path.splitext(a.out)[0] + ".json", "w", encoding="utf-8") as f:
        json.dump(side, f, indent=1)
    print("wrote", a.out, os.path.getsize(a.out), "bytes")


if __name__ == "__main__":
    main()
