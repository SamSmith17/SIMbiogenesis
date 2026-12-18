"""Draws house_autowire_probe.gd's JSON from above: python tools/diag/house_autowire_draw.py in.json out.png [storey]"""
import json, math, sys
from PIL import Image, ImageDraw

d = json.load(open(sys.argv[1], encoding="utf-8"))
si = int(sys.argv[3]) if len(sys.argv) > 3 else 0
st = d["doc"]["storeys"][si]
P = {k: (v[0], v[1]) if isinstance(v, list) else (v["x"], v["z"]) for k, v in st["nodes"].items()}
xs = [p[0] for p in P.values()]; zs = [p[1] for p in P.values()]
S = 1800 / (max(xs) - min(xs) + 2); ox, oz = min(xs) - 1, min(zs) - 1
COL = {"power": (230, 170, 30), "cold": (40, 110, 230), "hot": (220, 50, 40), "drain": (90, 90, 90), "vent": (40, 160, 90), "gas": (190, 130, 0)}
FX = {"outlet": (230, 170, 30), "switch": (150, 100, 0), "light": (255, 220, 0), "panel": (0, 0, 0), "tap": (40, 110, 230),
      "tap_hot": (220, 50, 40), "heater": (220, 50, 40), "drain": (90, 90, 90), "stack": (0, 0, 0), "entry": (0, 60, 200),
      "gas": (190, 130, 0), "gas_entry": (120, 80, 0), "roof_vent": (40, 160, 90)}
q = lambda x, z: ((x - ox) * S, (z - oz) * S)
svcs = [["power"], ["cold", "hot", "gas"], ["drain", "vent"]]
H = int((max(zs) - min(zs) + 2) * S)
im = Image.new("RGB", (1800, H * 3), "white"); dr = ImageDraw.Draw(im)
for k, sv in enumerate(svcs):
    o = lambda x, z: (q(x, z)[0], q(x, z)[1] + k * H)
    for w in st["walls"].values():
        dr.line([o(*P[w["a"]]), o(*P[w["b"]])], fill=(215, 215, 215), width=max(int(w["t"] * S), 2))
    for op in st["openings"].values():
        w = st["walls"][op["wall"]]; a, b = P[w["a"]], P[w["b"]]; L = math.dist(a, b); u = ((b[0]-a[0])/L, (b[1]-a[1])/L)
        e = [(a[0]+u[0]*(op["at"]+s*op["w"]/2), a[1]+u[1]*(op["at"]+s*op["w"]/2)) for s in (-1, 1)]
        dr.line([o(*e[0]), o(*e[1])], fill={"door": (255, 235, 220), "window": (200, 235, 255)}.get(op["type"], (255, 220, 220)), width=max(int(w["t"]*S), 2))
    for it in d["items"]:
        if it["si"] != si: continue
        c, s, y = it["c"], it["s"], math.radians(it["yaw"])
        pts = [o(c[0]+math.cos(y)*dx*s[0]/2+math.sin(y)*dz*s[1]/2, c[1]-math.sin(y)*dx*s[0]/2+math.cos(y)*dz*s[1]/2) for dx, dz in ((-1,-1),(1,-1),(1,1),(-1,1))]
        dr.polygon(pts, outline=(170, 170, 200)); dr.text(o(*c), it["label"][:12], fill=(150, 150, 190), anchor="mm")
    for r in d["doc"]["runs"]:
        if r["svc"] not in sv: continue
        pts = [o(p[0], p[2]) for p in r["path"]]
        dr.line(pts, fill=COL[r["svc"]], width=int(1 + 2 * r.get("size", 0.5)) if r["svc"] in ("drain", "vent") else 2)
    for f in d["fixtures"]:
        x, y = o(f["p"][0], f["p"][2]); c = FX.get(f["kind"], (255, 0, 255))
        dr.ellipse([x-5, y-5, x+5, y+5], fill=c, outline=(0, 0, 0))
im.save(sys.argv[2])
