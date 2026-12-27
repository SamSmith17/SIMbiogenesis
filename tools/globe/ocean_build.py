"""Builds the globe's ocean mask and depth (core/globe/data/ocean_mask.bin).

    python tools/globe/ocean_build.py [--cache <dir>] [--out core/globe/data/ocean_mask.bin]
    python tools/globe/ocean_build.py --self-check

Elevation: AWS Terrain Tiles (Terrarium) zoom 5, the same 1,024 tiles and the
same "sea joined to the ocean" rule as sea_rise_build.py. That rule also takes
in the Antarctic ice shelves and land below sea level behind dikes, so those
are cut out again:
  - south of 60 S: cells NSIDC's south mask calls coast or land;
  - north of 60 S: cells more than 4 steps of 9.8 km inside a country polygon
    (countries-110m).

File (little endian): "OCNM", u8 version 1, 3 zero bytes, u16 width, u16
height, then a zlib stream of width x height bytes, north row first, lon -180
first. 0 = not water (the photo stays). 128..255 = water, depth 0..200 m or
more, linear, in 16 steps.
"""
import argparse
import json
import math
import os
import struct
import sys
import tempfile
import time
import zlib

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
from sea_rise_build import mosaic, to_equirect, ocean  # noqa: E402

OUT = os.path.join(ROOT, "core", "globe", "data", "ocean_mask.bin")
ICE_MASK = os.path.join(ROOT, "core", "globe", "data", "sea_ice", "south_mask.bin")
COUNTRIES = os.path.join(ROOT, "scenes", "ui", "location_picker", "data", "countries-110m.json")
MAGIC = b"OCNM"
DEPTH_M = 200.0
DEPTH_STEPS = 15
MAX_BYTES = 3 * 1024 * 1024
SOUTH_LAT = -60.0
LAND_W, LAND_H = 4096, 2048
LAND_ERODE = 4
# NSIDC south grid (as GlobeSeaIce.GRIDS[1]).
ELL_A, ELL_E2 = 6378273.0, 0.006693883
S_W, S_H, S_X0, S_Y0, S_CELL, S_LAT_TS = 316, 332, -3950000.0, 4350000.0, 25000.0, 70.0

WATER = [("Pacific", 0.0, -160.0), ("Black Sea", 43.0, 34.0)]
DRY = [("Caspian", 42.0, 50.5), ("Ross shelf", -81.0, -175.0), ("Ronne shelf", -79.0, -60.0),
       ("Amery shelf", -70.0, 71.0), ("Larsen shelf", -67.5, -62.0), ("Flevoland", 52.45, 5.4),
       ("Lake Superior", 47.7, -87.5)]


def read_ice_mask():
    with open(ICE_MASK, "rb") as f:
        raw = f.read()
    w, h = struct.unpack_from("<HH", raw, 12)
    if raw[:4] != b"SICE" or (w, h) != (S_W, S_H):
        raise SystemExit("unexpected south_mask.bin")
    return np.frombuffer(zlib.decompress(raw[20:]), dtype=np.uint8).reshape(h, w)


def _t_of(phi):
    e = math.sqrt(ELL_E2)
    es = e * np.sin(phi)
    return np.tan(math.pi / 4.0 - phi / 2.0) / np.power((1.0 - es) / (1.0 + es), e / 2.0)


def cut_antarctica(water):
    """Clears the cells south of 60 S that NSIDC calls coast or land."""
    ice = read_ice_mask()
    h, w = water.shape
    lon = np.radians(-180.0 + (np.arange(w) + 0.5) / w * 360.0)
    phic = math.radians(S_LAT_TS)
    mc = math.cos(phic) / math.sqrt(1.0 - ELL_E2 * math.sin(phic) ** 2)
    k = ELL_A * mc / float(_t_of(np.float64(phic)))
    cut = 0
    for y in range(h):
        lat = 90.0 - (y + 0.5) / h * 180.0
        if lat >= SOUTH_LAT:
            continue
        rho = k * float(_t_of(np.float64(math.radians(-lat))))
        gx = np.floor((rho * np.sin(lon) - S_X0) / S_CELL).astype(np.int64)
        gy = np.floor((S_Y0 - rho * np.cos(lon)) / S_CELL).astype(np.int64)
        ok = (gx >= 0) & (gx < S_W) & (gy >= 0) & (gy < S_H)
        land = np.zeros(w, dtype=bool)
        land[ok] = ice[gy[ok], gx[ok]] != 0
        cut += int((water[y] & land).sum())
        water[y] &= ~land
    return cut


def country_rings():
    with open(COUNTRIES, "r", encoding="utf-8") as f:
        d = json.load(f)
    sc, tr = d["transform"]["scale"], d["transform"]["translate"]
    arcs = []
    for a in d["arcs"]:
        x = y = 0
        pts = []
        for p in a:
            x += p[0]
            y += p[1]
            pts.append((x * sc[0] + tr[0], y * sc[1] + tr[1]))
        arcs.append(pts)
    rings = []
    for g in d["objects"]["countries"]["geometries"]:
        polys = g["arcs"] if g["type"] == "MultiPolygon" else [g["arcs"]]
        for poly in polys:
            ring = []
            for i in poly[0]:          # the outer ring only
                seg = arcs[i] if i >= 0 else arcs[~i][::-1]
                ring += seg if not ring else seg[1:]
            rings.append(ring)
    return rings


def deep_land():
    """4096 x 2048 bools: more than LAND_ERODE steps inside a country."""
    img = Image.new("1", (LAND_W, LAND_H), 0)
    draw = ImageDraw.Draw(img)
    for ring in country_rings():
        lons = [p[0] for p in ring]
        if len(ring) < 3 or max(lons) - min(lons) > 180.0:
            continue                   # crosses the antimeridian
        draw.polygon([((lon + 180.0) / 360.0 * LAND_W, (90.0 - lat) / 180.0 * LAND_H)
                      for lon, lat in ring], fill=1)
    land = np.asarray(img, dtype=bool).copy()
    for _ in range(LAND_ERODE):
        e = land & np.roll(land, 1, axis=1) & np.roll(land, -1, axis=1)
        e[1:] &= land[:-1]
        e[:-1] &= land[1:]
        land = e
    return land


def read_mask(path):
    with open(path, "rb") as f:
        raw = f.read()
    if raw[:4] != MAGIC or raw[4] != 1:
        raise SystemExit("not an ocean mask: " + path)
    w, h = struct.unpack_from("<HH", raw, 8)
    return np.frombuffer(zlib.decompress(raw[12:]), dtype=np.uint8).reshape(h, w)


def value_at(m, lat, lon):
    h, w = m.shape
    y = min(max(int((90.0 - lat) / 180.0 * h), 0), h - 1)
    return int(m[y, int((lon + 180.0) / 360.0 * w) % w])


def water_share(m):
    h = m.shape[0]
    lat = np.radians(90.0 - (np.arange(h) + 0.5) / h * 180.0)
    weight = np.cos(lat)
    return float(((m > 0).mean(axis=1) * weight).sum() / weight.sum())


def self_check(path):
    m = read_mask(path)
    print("size %d bytes, %d x %d, water share of the area %.4f"
          % (os.path.getsize(path), m.shape[1], m.shape[0], water_share(m)))
    fails = 0
    for wet, points in ((True, WATER), (False, DRY)):
        for name, lat, lon in points:
            v = value_at(m, lat, lon)
            ok = v >= 128 if wet else v == 0
            fails += 0 if ok else 1
            print("%s %-14s (%7.2f, %8.2f) value %3d, expected %s"
                  % ("PASS" if ok else "FAIL", name, lat, lon, v, "water" if wet else "0"))
            if not ok:
                h, w = m.shape
                y = int((90.0 - lat) / 180.0 * h)
                x = int((lon + 180.0) / 360.0 * w)
                print("     values around it (16 cells a step):")
                for dy in range(-48, 49, 16):
                    print("     " + " ".join("%3d" % m[min(max(y + dy, 0), h - 1), (x + dx) % w]
                                            for dx in range(-48, 49, 16)))
    if os.path.getsize(path) > MAX_BYTES:
        fails += 1
        print("FAIL the file is over %d bytes" % MAX_BYTES)
    print("self-check: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
    return fails


def build(cache, out):
    os.makedirs(cache, exist_ok=True)
    t0 = time.time()
    merc = mosaic(5, cache)
    print("mosaic", merc.shape, "%.0f s" % (time.time() - t0))
    eq, w, h = to_equirect(merc)
    del merc
    water = ocean(eq, w, h)
    print("sea from the tiles: %d cells, %.0f s" % (int(water.sum()), time.time() - t0))
    print("cut south of 60 S (NSIDC):", cut_antarctica(water))
    land = np.repeat(np.repeat(deep_land(), h // LAND_H, axis=0), w // LAND_W, axis=1)
    land[(90.0 - (np.arange(h) + 0.5) / h * 180.0) < SOUTH_LAT] = False
    print("cut inside countries:", int((water & land).sum()))
    water &= ~land
    depth = np.clip(-np.nan_to_num(eq, nan=0.0) / DEPTH_M, 0.0, 1.0)
    step = np.round(depth * DEPTH_STEPS) / DEPTH_STEPS
    m = np.where(water, np.round(128.0 + step * 127.0), 0).astype(np.uint8)
    head = MAGIC + struct.pack("<B3xHH", 1, w, h)
    blob = head + zlib.compress(m.tobytes(), 9)
    if len(blob) > MAX_BYTES:
        raise SystemExit("mask is %d bytes, over %d" % (len(blob), MAX_BYTES))
    with open(out, "wb") as f:
        f.write(blob)
    side = {"source": "AWS Terrain Tiles (Terrarium), zoom 5; NSIDC south mask; countries-110m",
            "size": [w, h], "depth_m": DEPTH_M, "depth_steps": DEPTH_STEPS + 1,
            "water_share": round(water_share(m), 4), "built": time.strftime("%Y-%m-%d")}
    with open(os.path.splitext(out)[0] + ".json", "w", encoding="utf-8", newline="") as f:
        json.dump(side, f, indent=1)
    print("wrote", out, len(blob), "bytes, %.0f s" % (time.time() - t0))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", default=os.path.join(tempfile.gettempdir(), "simbio_terrarium"))
    ap.add_argument("--out", default=OUT)
    ap.add_argument("--self-check", action="store_true")
    a = ap.parse_args()
    if not a.self_check:
        build(a.cache, a.out)
    sys.exit(1 if self_check(a.out) else 0)


if __name__ == "__main__":
    main()
