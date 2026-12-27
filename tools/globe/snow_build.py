"""Builds the globe's snow-on-land data from NASA's monthly MODIS snow cover.

Source: MODIS/Terra Snow Cover Monthly L3 Global 0.05Deg CMG (MOD10CM, Hall &
Riggs, NASA NSIDC DAAC), as drawn by NASA GIBS (layer
MODIS_Terra_L3_Snow_Cover_Monthly_Average_Pct, open, no login). One picture a
month since March 2000. The colours are GIBS' own table
(colormaps/v1.0/MODIS_NDSI_Snow_Cover.xml), one a percent, so the pictures turn
back into numbers exactly.

    python tools/globe/snow_build.py [--cache <dir>] [--out core/globe/data/snow]
        [--last 2026-11] [--download-only]

The pictures (about 0.4 MB each, ~110 MB in all) are kept in --cache (a temp
folder, never the repo). They are averaged to a 0.5 degree grid of
90 N .. 60 S (720 x 300; Antarctica is left to the photo), in 5 % steps.

Two things the pictures cannot say are filled in here:
  - Sea and lakes are transparent, like bare ground. The land share of each cell
    is kept beside the snow (land.bin, off the globe's ocean mask), and the snow
    is spread one cell out over the coast, so the reader never sees a bare rim.
  - In the polar night MODIS sees nothing. A row with no picture takes, cell by
    cell, the larger of the last month before and the first month after that
    had one: the snow that was there when the light went, or came back.

A month NASA answers with an error (October and November 2025 when this was
built), or in which Terra was down for weeks (August 2000, June 2001, March 2002,
December 2003, February 2016), is left out; the game uses the long-term mean there.

Written: land.bin, <YYYY>.bin a year, mean.bin (12 monthly means of the whole
record, for dates outside it), index.json.

File layout (little endian): a 16-byte header, then a zlib stream.
   0 "SNOW"   4 version (1)   5 kind (0 land, 1 year, 2 mean)   6 step (%)
   8 year u16   10 months u16 (bit m-1: month m is stored)   12 width u16
  14 height u16
The stream holds one width x height plane a stored month, in month order, a
byte a cell: percent / step.
"""
import argparse, concurrent.futures as cf, io, json, os, re, struct, tempfile, time, urllib.request, zlib
import numpy as np
from PIL import Image

LAYER = "MODIS_Terra_L3_Snow_Cover_Monthly_Average_Pct"
WMS = ("https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi?SERVICE=WMS&REQUEST=GetMap&VERSION=1.3.0"
       "&LAYERS=" + LAYER + "&STYLES=&FORMAT=image/png&TRANSPARENT=TRUE&CRS=EPSG:4326&TIME=%04d-%02d-01"
       "&BBOX=-60,-180,90,180&WIDTH=2880&HEIGHT=1200")
CMAP = "https://gibs.earthdata.nasa.gov/colormaps/v1.0/MODIS_NDSI_Snow_Cover.xml"
W, H, STEP = 720, 300, 5


def get(url, path):
    if not os.path.exists(path):
        for t in range(3):
            try:
                d = urllib.request.urlopen(url, timeout=60).read()
                if path.endswith(".png") and d[:4] != b"\x89PNG":
                    raise ValueError("not a picture")
                with open(path + ".part", "wb") as f:
                    f.write(d)
                os.replace(path + ".part", path)
                break
            except Exception as e:
                if t == 2:
                    print("no", os.path.basename(path), e)
                    return b""
                time.sleep(2 * (t + 1))
    return open(path, "rb").read()


def table(cache):
    xml = get(CMAP, os.path.join(cache, "colormap.xml")).decode()
    lut = {}
    for rgb, v in re.findall(r'rgb="([\d,]+)"[^>]*value="\[(\d+)\]"', xml):
        r, g, b = map(int, rgb.split(","))
        if int(v) <= 100:
            lut.setdefault((r << 16) | (g << 8) | b, int(v))
    keys = np.array(sorted(lut)); return keys, np.array([lut[k] for k in keys])


def month_grid(png, keys, vals):
    a = np.asarray(Image.open(io.BytesIO(png)).convert("RGBA")).astype(np.int64)
    code = (a[..., 0] << 16) | (a[..., 1] << 8) | a[..., 2]
    i = np.clip(np.searchsorted(keys, code), 0, len(keys) - 1)
    pct = np.where((a[..., 3] > 0) & (keys[i] == code), vals[i], 0).astype(np.float32)
    return pct.reshape(H, 4, W, 4)


def pack(kind, year, months, planes):
    out = bytearray(struct.pack("<4sBBBBHHHH", b"SNOW", 1, kind, STEP, 0, year,
                                sum(1 << (m - 1) for m in months), W, H))
    d = np.stack(planes).astype(np.uint8)
    out += zlib.compress(d.tobytes(), 9)
    return bytes(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", default=os.path.join(tempfile.gettempdir(), "simbio_snow"))
    ap.add_argument("--out", default="core/globe/data/snow")
    ap.add_argument("--last", default="2026-11")
    ap.add_argument("--download-only", action="store_true")
    o = ap.parse_args()
    os.makedirs(o.cache, exist_ok=True)
    ly, lm = map(int, o.last.split("-"))
    ym = [(y, m) for y in range(2000, ly + 1) for m in range(1, 13) if (2000, 3) <= (y, m) <= (ly, lm)]
    p = lambda y, m: os.path.join(o.cache, "%04d_%02d.png" % (y, m))
    with cf.ThreadPoolExecutor(6) as ex:
        list(ex.map(lambda t: get(WMS % t, p(*t)), ym))
    ym = [t for t in ym if os.path.exists(p(*t))]  # a month NASA does not serve is left out
    print("months", len(ym), "MB", sum(os.path.getsize(p(*t)) for t in ym) // 1000000)
    if o.download_only:
        return
    keys, vals = table(o.cache)

    d = open("core/globe/data/ocean_mask.bin", "rb").read()
    m = np.frombuffer(zlib.decompress(d[12:]), np.uint8).reshape(4096, 8192) == 0
    # land share: the mask sampled on 8 x 8 points a cell
    la = 90 - (np.arange(H * 8) + 0.5) * 150 / (H * 8)
    lo = (np.arange(W * 8) + 0.5) / (W * 8)
    land = m[np.ix_((((90 - la) / 180) * 4096).astype(int), (lo * 8192).astype(int))]
    land = land.reshape(H, 8, W, 8).mean((1, 3)).astype(np.float32)
    land[(90 - (np.arange(H) + 0.5) * 0.5) > 84] = 0  # the mask says nothing past 86 N
    lat = 90 - (np.arange(H) + 0.5) * 0.5

    raw, dark = [], []
    for t in ym:
        g = month_grid(open(p(*t), "rb").read(), keys, vals)
        n = (g > 0).sum((1, 3))
        # mean over the cell's own pixels, but bare / sea pixels at a coast do not dilute it
        g = np.where(land >= 0.98, g.mean((1, 3)), np.where(n > 0, g.sum((1, 3)) / np.maximum(n, 16 * np.maximum(land, 0.25)), 0))
        g = np.clip(g, 0, 100)
        seen = ((g > 0) & (land > 0.5)).sum(1) / np.maximum((land > 0.5).sum(1), 1)
        # a northern winter row nobody saw, which the sun left
        win = t[1] in (10, 11, 12, 1, 2, 3)
        dk = win & (lat > 58) & (seen < 0.35)
        # ... and the three half-lit rows south of it, which drew a dark line
        for k in (1, 2, 3):
            dk = dk | (np.roll(dk, k) & (lat > 50) & win)
        raw.append(g); dark.append(dk)
    raw = np.stack(raw); dark = np.stack(dark)
    # Months Terra was down for most of: far less snow than that month ever has.
    area = (raw * land * np.cos(np.radians(lat))[:, None])[:, lat > 0].sum((1, 2))
    keep = [i for i, t in enumerate(ym) if area[i] > 0.7 * np.median([area[k] for k, u in enumerate(ym) if u[1] == t[1]])]
    print("left out (satellite outage):", ["%d-%02d" % t for i, t in enumerate(ym) if i not in keep])
    ym = [ym[i] for i in keep]; raw = raw[keep]; dark = dark[keep]
    fill = raw.copy()
    for i in range(len(ym)):
        for r in np.nonzero(dark[i])[0]:
            a = next((k for k in range(i - 1, max(-1, i - 7), -1) if not dark[k][r]), None)
            b = next((k for k in range(i + 1, min(len(ym), i + 7)) if not dark[k][r]), None)
            c = [raw[k][r] for k in (a, b) if k is not None]
            if c:
                fill[i][r] = np.maximum(np.maximum.reduce(c), raw[i][r])
    # Big northern lakes: the product has no snow over water, which left dark
    # holes in the winter. They freeze and are snowed over; when is not in the
    # data, so this is an estimate: as white as the land round them January to
    # April, partly in December and May.
    solid = land > 0.5
    def around(g):
        s = [np.where(np.roll(np.roll(solid, y, 0), x, 1), np.roll(np.roll(g, y, 0), x, 1), np.nan)
             for y in range(-4, 5) for x in range(-4, 5)]
        with np.errstate(all="ignore"):
            return np.nan_to_num(np.nanpercentile(np.stack(s), 65, axis=0))
    feb = np.mean([fill[i] for i, t in enumerate(ym) if t[1] in (2, 3)], 0)
    fa = around(feb)
    lake = solid & (lat[:, None] > 50) & (fa > 70) & (feb < fa - 18)
    print("lake cells", int(lake.sum()))
    for i, t in enumerate(ym):
        share = {1: 1, 2: 1, 3: 1, 4: 1, 12: 0.6, 5: 0.5}.get(t[1], 0)
        if share:
            fill[i] = np.where(lake, np.maximum(fill[i], around(fill[i]) * share), fill[i])
    # spread over the coast: a cell with little land takes its landward neighbours' mean
    near = np.zeros_like(land)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            near += np.roll(np.roll(solid, dy, 0), dx, 1)
    out = []
    for g in fill:
        s = np.zeros_like(land)
        gs = g * solid
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                s += np.roll(np.roll(gs, dy, 0), dx, 1)
        out.append(np.where(solid, g, np.where(near > 0, s / np.maximum(near, 1), 0)))
    q = [np.rint(g / STEP) for g in out]

    os.makedirs(o.out, exist_ok=True)
    def write(n, b):
        with open(os.path.join(o.out, n), "wb") as f:
            f.write(b)
        return len(b)
    tot = write("land.bin", pack(0, 0, [1], [np.rint(land * 100 / STEP)]))
    years = {}
    for y in range(2000, ly + 1):
        k = [i for i, t in enumerate(ym) if t[0] == y]
        tot += write("%d.bin" % y, pack(1, y, [ym[i][1] for i in k], [q[i] for i in k]))
        years[str(y)] = [ym[i][1] for i in k]
    means = [np.rint(np.mean([out[i] for i, t in enumerate(ym) if t[1] == mo], 0) / STEP) for mo in range(1, 13)]
    tot += write("mean.bin", pack(2, 0, list(range(1, 13)), means))
    json.dump({"source": "MODIS/Terra MOD10CM via NASA GIBS " + LAYER, "built": time.strftime("%Y-%m-%d"),
               "w": W, "h": H, "lat_top": 90, "lat_bottom": -60, "step": STEP, "first": "2000-03", "last": o.last,
               "years": years}, open(os.path.join(o.out, "index.json"), "w", newline="\n"), indent=1)
    print("written %.1f MB" % (tot / 1e6))
    area = np.cos(np.radians(lat))[:, None] * 55.6 ** 2 / 1e6
    for y in (2003, 2012, 2020, 2024):
        print(y, "N land snow, million km2:", [round(float((q[ym.index((y, mo))] * STEP / 100 * land * area)[lat > 0].sum()), 1) for mo in range(1, 13) if (y, mo) in ym])


if __name__ == "__main__":
    main()
