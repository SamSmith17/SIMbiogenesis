#!/usr/bin/env python3
"""Export the night sky from Stellarium as two maps: the stars and the Milky Way.

    python tools/starmap_export.py            # 8k stars + the Milky Way (about a minute)
    python tools/starmap_export.py --high     # 16k stars only
    python tools/starmap_export.py --shots <dir>   # reuse earlier shots, no Stellarium

Runs tools/stellarium_starmap_export.ssc in a THROWAWAY Stellarium profile (a
copy of the player's config; the real one is never touched). Stellarium needs a
real graphics window, so one opens for the length of the run and closes itself.

Writes:
  assets/sky/starmap_equirect_8k.png / _16k.png + .json
      stars only, through tools/starmap_prepare.py, which MEASURES the
      registration and refuses to write a map whose stars are misplaced.
      No black floor: with the Milky Way out of the picture the background is 0.
  assets/sky/milkyway_equirect_4k.png + .json
      the Milky Way only, same session and so the same registration (copied
      from the stars' sidecar). Two exposures are merged so the dark parts do
      not band, the look of the old combined map is kept (LOOK_GAMMA), and the result is stored as its SQUARE ROOT: 8 bits spread
      over the dark end. The sky shaders square it.
"""

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timezone

import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None  # the 16k shots

import starmap_prepare

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKY = os.path.join(REPO, "assets", "sky")
SCRIPT = os.path.join(REPO, "tools", "stellarium_starmap_export.ssc")
MW_OUT = os.path.join(SKY, "milkyway_equirect_4k.png")
MW_SIZE = (4096, 2048)     # Stellarium's own panorama is 2048x1024
HI_OVER_LO = 9.0 / 2.5     # the two Milky Way intensities in the .ssc
LOOK_GAMMA = 0.75          # the old combined map's curve, so the game's Milky Way
                           # brightness means what it did (its black floor is not
                           # needed any more: it cut the band's soft edges off)
GRAIN_SIGMA = 2.0          # px of smoothing in the dim parts, where Stellarium's
GRAIN_LUM = (6.0, 30.0)    # panorama is mostly noise: all of it below, none above
STAR_GAMMA = 0.75


def run_stellarium(stel_dir, width, height, with_mw, out_dir):
    exe = os.path.join(stel_dir, "stellarium.exe" if os.name == "nt" else "stellarium")
    work = tempfile.mkdtemp(prefix="stel_starmap_")
    try:
        user = os.path.join(work, "user")
        os.makedirs(user)
        # A copy, not a minimal hand-written file: 26.2 crashes on one of those.
        with open(os.path.join(os.environ.get("APPDATA", ""), "Stellarium", "config.ini"), encoding="utf-8") as f:
            lines = f.read().splitlines()
        want = {"screenshot_custom_size": "true", "screenshot_custom_width": str(width),
                "screenshot_custom_height": str(height), "screenshot_format": "png",
                "fullscreen": "false", "screen_w": "1280", "screen_h": "640"}
        lines = [("%s = %s" % (ln.split("=")[0].strip(), want[ln.split("=")[0].strip()])
                  if ln.split("=")[0].strip() in want else ln) for ln in lines]
        with open(os.path.join(user, "config.ini"), "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        with open(SCRIPT, encoding="utf-8") as f:
            script = f.read()
        if not with_mw:
            script = script.replace("var WITH_MILKY_WAY = true;", "var WITH_MILKY_WAY = false;")
        ssc = os.path.join(work, "export.ssc")
        with open(ssc, "w", encoding="utf-8") as f:
            f.write(script)
        print("running Stellarium at %dx%d ..." % (width, height))
        subprocess.run([exe, "--user-dir", user, "--startup-script", ssc, "--screenshot-dir", out_dir,
                        "--fullscreen", "no"], cwd=stel_dir, timeout=300, check=False,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        with open(os.path.join(user, "log.txt"), encoding="utf-8", errors="replace") as f:
            for ln in f:
                if "This is Stellarium" in ln:
                    return ln.split("This is ")[1].split(" - ")[0].strip()
        return "Stellarium"
    finally:
        shutil.rmtree(work, ignore_errors=True)


def script_text_pixels(path):
    """Pixels of Stellarium's red script notice: pure red, which no star is."""
    r, g, b = (np.asarray(c) for c in Image.open(path).convert("RGB").split())
    return int(((r > 60) & (g < r * 0.3) & (b < r * 0.3)).sum())


def load_small(path):
    """An RGB shot as floats, box-filtered down to MW_SIZE."""
    img = Image.open(path).convert("RGB")
    a = np.array(img, dtype=np.float32)
    a[:, -1] = (a[:, -2] + a[:, 0]) * 0.5  # Stellarium leaves the last column black: a seam in the sky
    fy, fx = a.shape[0] // MW_SIZE[1], a.shape[1] // MW_SIZE[0]
    if fy < 1 or fy != fx:
        sys.exit("starmap_export: %s is %dx%d" % (path, a.shape[1], a.shape[0]))
    return a.reshape(MW_SIZE[1], fy, MW_SIZE[0], fx, 3).mean((1, 3)), a.max(2).reshape(MW_SIZE[1], fy, MW_SIZE[0], fx).max((1, 3))


def blurred(a, sigma):
    """Gaussian blur; RA wraps, the poles do not."""
    r = int(sigma * 3 + 0.5)
    k = np.exp(-0.5 * (np.arange(-r, r + 1) / sigma) ** 2)
    k = (k / k.sum()).astype(np.float32)
    x = np.pad(a, ((0, 0), (r, r), (0, 0)), mode="wrap")
    a = sum(k[i] * x[:, i:i + a.shape[1]] for i in range(2 * r + 1))
    y = np.pad(a, ((r, r), (0, 0), (0, 0)), mode="edge")
    return sum(k[i] * y[i:i + a.shape[0]] for i in range(2 * r + 1))


def build_milkyway(shots, star_sidecar, version):
    blank, _ = load_small(os.path.join(shots, "starmap_blank.png"))
    lo, lo_peak = load_small(os.path.join(shots, "starmap_mw_lo.png"))
    hi, hi_peak = load_small(os.path.join(shots, "starmap_mw_hi.png"))
    if lo_peak.max() >= 255:
        print("starmap_export: the dim Milky Way shot clips; its core will be flat")
    # The bright shot wherever none of its pixels is near clipping, blending over.
    w = np.clip((230.0 - hi_peak) / 60.0, 0.0, 1.0)[..., None]
    lin = np.maximum(lo - blank, 0.0) * (1.0 - w) + np.maximum(hi - blank, 0.0) / HI_OVER_LO * w
    luma = np.array([0.299, 0.587, 0.114], dtype=np.float32)
    soft = blurred(lin, GRAIN_SIGMA)
    keep_sharp = np.clip((soft @ luma - GRAIN_LUM[0]) / (GRAIN_LUM[1] - GRAIN_LUM[0]), 0.0, 1.0)[..., None]
    lin = soft + (lin - soft) * keep_sharp
    look = (lin * (lin @ luma)[..., None] / 255.0 ** 2) ** LOOK_GAMMA
    out = np.sqrt(np.clip(look, 0.0, 1.0)) * 255.0
    Image.fromarray(np.rint(out).astype(np.uint8)).save(MW_OUT)
    keep = ("projection", "frame", "epoch", "north_up", "ra_direction", "ra_deg_at_u0")
    side = {"schema": 1, "file": os.path.basename(MW_OUT), "width": MW_SIZE[0], "height": MW_SIZE[1],
            "content": "milky_way", "encoding": "sqrt"}
    side.update({k2: star_sidecar[k2] for k2 in keep})
    side["registration"] = {"method": "copied from the star map of the same Stellarium session"}
    side["source"] = {"note": version, "script": "tools/stellarium_starmap_export.ssc",
                      "prepared_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
    side["prepare"] = {"tool": "tools/starmap_export.py", "gamma": LOOK_GAMMA, "grain_sigma_px": GRAIN_SIGMA}
    with open(os.path.splitext(MW_OUT)[0] + ".json", "w", encoding="utf-8") as f:
        json.dump(side, f, indent=2)
        f.write("\n")
    print("wrote %s: %.1f %% of the sky holds some Milky Way, peak %.2f" % (
        MW_OUT, 100.0 * float((look.max(2) > 0.004).mean()), float(look.max())))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--stellarium", default="C:/Program Files/Stellarium")
    ap.add_argument("--high", action="store_true", help="the optional 16384x8192 star map, stars only")
    ap.add_argument("--shots", default="", help="folder of earlier shots to use instead of running Stellarium")
    ap.add_argument("--keep-shots", default="", help="keep the raw shots in this folder")
    args = ap.parse_args()
    width = 16384 if args.high else 8192
    tmp = ""
    version = "Stellarium (earlier shots)"
    if args.shots:
        shots = args.shots
    else:
        shots = os.path.abspath(args.keep_shots) if args.keep_shots else tempfile.mkdtemp(prefix="starmap_shots_")
        tmp = "" if args.keep_shots else shots
        os.makedirs(shots, exist_ok=True)
        version = run_stellarium(args.stellarium, width, width // 2, not args.high, shots)
    try:
        stars = os.path.join(shots, "starmap_stars.png")
        if not os.path.isfile(stars):
            sys.exit("starmap_export: Stellarium wrote no star shot (%s)" % stars)
        text = script_text_pixels(stars)
        if text > 50:
            sys.exit("starmap_export: Stellarium's red script notice is in the star shot (%d pixels); "
                     "lengthen the first core.wait in the .ssc" % text)
        out = os.path.join(SKY, "starmap_equirect_%s.png" % ("16k" if args.high else "8k"))
        code = starmap_prepare.main([
            stars, "--subtract", os.path.join(shots, "starmap_blank.png"), "--content", "stars",
            "--floor", "0", "--gamma", str(STAR_GAMMA), "--out", out, "--search-px", "96" if args.high else "48",
            "--note", version + ", tools/starmap_export.py: stars only, Milky Way off"])
        if code != 0:
            sys.exit(code)
        if not args.high:
            with open(os.path.splitext(out)[0] + ".json", encoding="utf-8") as f:
                build_milkyway(shots, json.load(f), version)
    finally:
        if tmp:
            shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
