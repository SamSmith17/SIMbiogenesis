class_name WildfireLook
extends RefCounted
## What a wildfire LOOKS like at an instant (F-048 slices 8b and 8c). Pure: a function of the fire
## record, its arrival map (WildfireSpread.solve) and the clock, so it grows, dies down and scrubs
## back with the clock. Look only: nothing in the simulation reads it. WildfireVfx draws it.
##
##   plume(ev, map, abs_h)   the smoke column, the pyrocumulus cap over it when the fire is strong
##                           enough to lift it past the condensation level, and the smoke layer
##                           that spreads downwind (wildfire_plume.gdshader).
##   flames(map, abs_h, ...) the cells burning now, for the flame cards (wildfire_flame.gdshader).
##   ground_image(map)       the arrival map as the texture the terrain and vegetation read
##                           (fire_ground.gdshaderinc): charred behind the front, embers at night.
##
## Every size here is an ESTIMATE of the general picture, labelled where it is set:
##   * the column's top grows with the square root of the burning area (a plume's rise goes with the
##     cube root of its heat, Briggs 1975; area is a stand-in for heat), bent lower by the wind;
##   * the cap's base is the lifting condensation level of the frozen weather row (125 m per degree
##     of dew-point depression, Espy), and a cap forms once the column tops it by ~400 m;
##   * the column leans by the wind over an updraught of ~15 m/s; it widens 0.16 m a metre.

const BUCKET_H := 0.25
## Cells that arrived within this many hours make the column's base (the active front).
const ACTIVE_H := 1.0
## Below this burning area (ha, forest equivalents) there is no column at all.
const MIN_Q := 0.05
const TOP_MIN_M := 300.0
const TOP_MAX_M := 9500.0
const UPDRAUGHT_MS := 15.0
const SPREAD := 0.3
const CAP_FROM_M := 400.0
const CAP_FULL_M := 2500.0
## Flames: the flaming time is FLAME_H by fuel; a card stands while the cell is younger than this
## share of it (the rest is the glowing ground).
const FLAME_CARD_SHARE := 1.0
## Flame height by fuel, metres (grass, shrub, broadleaf, conifer crown): ESTIMATE.
const FLAME_M := [0.0, 1.2, 3.0, 8.0, 16.0]


## The cells sorted by arrival bucket, made once per map and kept in it: {start, cells, nb}.
static func index_of(map: Dictionary) -> Dictionary:
	if map.has("_look_idx"):
		return map["_look_idx"]
	var arrival: PackedFloat32Array = map["arrival"]
	var nn := arrival.size()
	var nb := int((float(map.get("last_h", 0.0)) + 1.0) / BUCKET_H) + 2
	var count := PackedInt32Array()
	count.resize(nb + 1)
	for i in nn:
		var a := arrival[i]
		if a < WildfireSpread.NEVER:
			count[mini(int(a / BUCKET_H), nb - 1) + 1] += 1
	for k in nb:
		count[k + 1] += count[k]
	var start := count.duplicate()
	var fill := count.duplicate()
	var cells := PackedInt32Array()
	cells.resize(count[nb])
	for i in nn:
		var a := arrival[i]
		if a < WildfireSpread.NEVER:
			var k := mini(int(a / BUCKET_H), nb - 1)
			cells[fill[k]] = i
			fill[k] += 1
	var idx := {"start": start, "cells": cells, "nb": nb}
	map["_look_idx"] = idx
	return idx


## The cells (indices) that arrived between `t_from` and `t_to` hours after ignition.
static func cells_between(map: Dictionary, t_from: float, t_to: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	if t_to < 0.0 or t_to < t_from:
		return out
	var idx := index_of(map)
	var nb: int = idx["nb"]
	var start: PackedInt32Array = idx["start"]
	var cells: PackedInt32Array = idx["cells"]
	var arrival: PackedFloat32Array = map["arrival"]
	var k0 := clampi(int(maxf(t_from, 0.0) / BUCKET_H), 0, nb - 1)
	var k1 := clampi(int(t_to / BUCKET_H), 0, nb - 1)
	for q in range(start[k0], start[k1 + 1]):
		var c := cells[q]
		var a := arrival[c]
		if a >= t_from and a <= t_to:
			out.append(c)
	return out


static func cell_xz(map: Dictionary, i: int) -> Vector2:
	var n: int = map["n"]
	var cell: float = map["cell"]
	var c: Vector2 = map["centre"]
	var half: float = map["half"]
	return Vector2(c.x - half + float(i % n) * cell, c.y - half + float(i / n) * cell)


## The active front at `abs_h`: {n, at (Vector2 centroid), ax (Vector2 along the front), half_len,
## half_w, flaming_ha (forest equivalents), conifer (share of the weight in crowns)}. n 0 = nothing.
static func front(map: Dictionary, abs_h: float, window_h: float = ACTIVE_H) -> Dictionary:
	var t := abs_h - float(map["ignite_h"])
	var out := {"n": 0, "at": Vector2.ZERO, "ax": Vector2(1.0, 0.0), "half_len": 0.0, "half_w": 0.0,
		"flaming_ha": 0.0, "conifer": 0.0}
	if t < 0.0:
		return out
	var cs := cells_between(map, t - window_h, t)
	if cs.is_empty():
		return out
	var fuel: PackedByteArray = map["fuel"]
	var cover: PackedFloat32Array = map["cover"]
	var arrival: PackedFloat32Array = map["arrival"]
	var cell: float = map["cell"]
	var area := cell * cell / 10000.0
	var sw := 0.0
	var sx := 0.0
	var sz := 0.0
	var con := 0.0
	var fl := 0.0
	for c in cs:
		var f := int(fuel[c])
		var w := float(WildfireSpread.CONSUME[f]) * maxf(cover[c], 0.2) + 0.05
		var p := cell_xz(map, c)
		sw += w
		sx += w * p.x
		sz += w * p.y
		if f == WildfireSpread.CONIFER:
			con += w
		if t - float(arrival[c]) < float(WildfireSpread.FLAME_H[f]):
			fl += area * float(WildfireSpread.CONSUME[f]) / 0.9
	var m := Vector2(sx / sw, sz / sw)
	var cxx := 0.0
	var cxz := 0.0
	var czz := 0.0
	for c in cs:
		var f := int(fuel[c])
		var w := float(WildfireSpread.CONSUME[f]) * maxf(cover[c], 0.2) + 0.05
		var d := cell_xz(map, c) - m
		cxx += w * d.x * d.x
		cxz += w * d.x * d.y
		czz += w * d.y * d.y
	cxx /= sw
	cxz /= sw
	czz /= sw
	# The principal axis of the burning cells: the front's line.
	var tr := cxx + czz
	var det := cxx * czz - cxz * cxz
	var disc := sqrt(maxf(tr * tr * 0.25 - det, 0.0))
	var l1 := tr * 0.5 + disc
	var l2 := maxf(tr * 0.5 - disc, 0.0)
	var ax := Vector2(cxz, l1 - cxx) if absf(cxz) > 1.0e-6 else (Vector2(1.0, 0.0) if cxx >= czz else Vector2(0.0, 1.0))
	ax = ax.normalized() if ax.length() > 1.0e-6 else Vector2(1.0, 0.0)
	out["n"] = cs.size()
	out["at"] = m
	out["ax"] = ax
	# sqrt(3) sigma: the half length of a uniform line with that spread.
	out["half_len"] = sqrt(l1) * 1.73 + cell * 0.5
	out["half_w"] = sqrt(l2) * 1.73 + cell * 0.5
	out["flaming_ha"] = fl
	out["conifer"] = con / sw
	return out


## The weather row of `ev` at `abs_h`: {wind_ms, down (Vector2 toward), temp_c, rh}.
static func weather(ev: Dictionary, abs_h: float) -> Dictionary:
	var row: Array = WildfireEvent.wx_row(ev, int(maxf(abs_h - WildfireEvent.start_h(ev), 0.0)))
	return {"wind_ms": float(row[0]), "down": WindMath.downwind_xz(float(row[1])), "temp_c": float(row[2]),
		"rh": float(row[3])}


## Lifting condensation level over the ground, metres: 125 m per degree of dew-point depression
## (Magnus dew point).
static func lcl_m(temp_c: float, rh_pct: float) -> float:
	var rh := clampf(rh_pct, 1.0, 100.0) / 100.0
	var g := log(rh) + 17.62 * temp_c / (243.12 + temp_c)
	var td := 243.12 * g / (17.62 - g)
	return clampf(125.0 * (temp_c - td), 400.0, 6500.0)


## The plume's look at `abs_h`, or {"on": false}. Positions are world x / z; heights over the ground
## at `at`.
static func plume(ev: Dictionary, map: Dictionary, abs_h: float) -> Dictionary:
	if map.is_empty():
		return {"on": false}
	var q := WildfireSpread.source_q(map, abs_h)
	if q < MIN_Q:
		return {"on": false}
	var fr := front(map, abs_h)
	var at: Vector2
	var ax := Vector2(1.0, 0.0)
	var half_len := 0.0
	var half_w := 0.0
	var flaming := 0.0
	if int(fr["n"]) > 0:
		at = fr["at"]
		ax = fr["ax"]
		half_len = float(fr["half_len"])
		half_w = float(fr["half_w"])
		flaming = float(fr["flaming_ha"])
	else:
		# Nothing new for an hour: the smouldering source's centroid (WildfireSpread's tables).
		var t := abs_h - float(map["ignite_h"])
		var sx: PackedFloat32Array = map["src_x"]
		var sz: PackedFloat32Array = map["src_z"]
		var k := clampi(int(t / WildfireSpread.BUCKET_H), 0, sx.size() - 1)
		at = Vector2(float(sx[k]), float(sz[k]))
		half_len = 100.0
		half_w = 60.0
	var wx := weather(ev, abs_h)
	var u := float(wx["wind_ms"])
	var bend := 1.0 + maxf(u - 3.0, 0.0) / 12.0
	# ESTIMATE: the column's heat is the flaming area (and a little of the smouldering): ~2.8 km at
	# 25 ha flaming, ~5.3 km at 100 ha, the cap of 9.5 km from ~350 ha (calm air).
	var heat := flaming + 0.05 * q
	var h_top := clampf((300.0 + 500.0 * sqrt(heat)) / bend, TOP_MIN_M, TOP_MAX_M)
	var h_c := lcl_m(float(wx["temp_c"]), float(wx["rh"]))
	var cap := smoothstep(h_c + CAP_FROM_M, h_c + CAP_FULL_M, h_top)
	if cap <= 0.0:
		h_c = maxf(h_c, h_top)
	var r0 := clampf(half_w * 0.6 + 120.0 + 30.0 * sqrt(q), 120.0, 1800.0)
	half_len = clampf(half_len * 0.8, 0.0, 2200.0)
	var lean := minf(h_c, h_top) * clampf(u / UPDRAUGHT_MS, 0.03, 1.6) * 0.8
	var r_c := r0 + SPREAD * minf(h_c, h_top) + half_len * 0.35
	var cap_r := clampf(0.55 * (h_top - h_c) + 0.3 * r_c, 500.0, 4500.0)
	var amt := smoothstep(MIN_Q, 2.0, q)
	var glow := 1.0 - exp(-flaming / 25.0)
	var haze_h := clampf(0.86 * minf(h_top, h_c), 300.0, 5200.0)
	var haze_len := clampf((2500.0 + 600.0 * sqrt(q)) * clampf(0.5 + u / 8.0, 0.6, 1.8), 2000.0, 22000.0)
	return {
		"on": true, "x": at.x, "z": at.y, "q": q, "ax": ax, "half_len": half_len, "r0": r0,
		"down": wx["down"], "wind_ms": u, "lean": lean, "h_c": h_c, "h_top": h_top, "cap": cap,
		"cap_r": cap_r, "amt": amt, "glow": glow, "flaming_ha": flaming,
		"haze_h": haze_h, "haze_th": clampf(0.34 * haze_h, 250.0, 2200.0), "haze_len": haze_len,
		"haze_amt": amt * smoothstep(0.5, 20.0, q), "seed": int(ev.get("seed", 1)),
	}


## Where the cap stands: its centre over the ground point, metres from (x, z).
static func cap_centre(lk: Dictionary) -> Vector2:
	var down: Vector2 = lk["down"]
	return down * float(lk["lean"]) * 1.1


## The two boxes, metres from the plume's ground point: {column (with the cap), haze} -> [min, max].
static func boxes(lk: Dictionary) -> Dictionary:
	var down: Vector2 = lk["down"]
	var ax: Vector2 = lk["ax"]
	var hl := float(lk["half_len"])
	var top := float(lk["h_top"])
	var h_c := float(lk["h_c"])
	var r_top := float(lk["r0"]) + SPREAD * minf(h_c, top) + hl * 0.35
	var cc := cap_centre(lk)
	var cap_on := float(lk["cap"]) > 0.0
	var rr := maxf(r_top, float(lk["cap_r"]) * 1.75) if cap_on else r_top * 1.4
	var pts: Array = [ax * hl, -ax * hl, cc]
	var lo := Vector2(1e9, 1e9)
	var hi := Vector2(-1e9, -1e9)
	for p: Vector2 in pts:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	var pad := maxf(rr, float(lk["r0"]) * 1.4) + 60.0
	var c_min := Vector3(lo.x - pad, -10.0, lo.y - pad)
	var c_max := Vector3(hi.x + pad, top * 1.06 + 80.0, hi.y + pad)
	# The haze: from the column out downwind, widening.
	var hh := float(lk["haze_h"])
	var th := float(lk["haze_th"])
	var len := float(lk["haze_len"])
	var far := cc + down * len
	var wide := float(lk["haze_len"]) * 0.35 + r_top
	var side := Vector2(-down.y, down.x) * wide
	var up := cc - down * r_top * 2.2
	var hp: Array = [up + side * 0.3, up - side * 0.3, far + side, far - side]
	var a := Vector2(1e9, 1e9)
	var b := Vector2(-1e9, -1e9)
	for p: Vector2 in hp:
		a = Vector2(minf(a.x, p.x), minf(a.y, p.y))
		b = Vector2(maxf(b.x, p.x), maxf(b.y, p.y))
	var h_min := Vector3(a.x, maxf(hh - th, 0.0), a.y)
	var h_max := Vector3(b.x, hh + th * 1.1, b.y)
	return {"column": [c_min, c_max], "haze": [h_min, h_max]}


## The cells with flames at `abs_h` within `reach_m` of (ex, ez), nearest first, at most `max_n`:
## [[x, z, flame_m, age 0..1, seed], ...]. Flame height by fuel (FLAME_M) times the cell's cover and
## a little of its rate.
static func flames(map: Dictionary, abs_h: float, ex: float, ez: float, reach_m: float, max_n: int) -> Array:
	var t := abs_h - float(map["ignite_h"])
	var out: Array = []
	if t < 0.0:
		return out
	var fuel: PackedByteArray = map["fuel"]
	var cover: PackedFloat32Array = map["cover"]
	var arrival: PackedFloat32Array = map["arrival"]
	var cs := cells_between(map, t - 0.7 * FLAME_CARD_SHARE, t)
	var r2 := reach_m * reach_m
	var cand: Array = []
	for c in cs:
		var f := int(fuel[c])
		var life := float(WildfireSpread.FLAME_H[f]) * FLAME_CARD_SHARE
		var age := t - float(arrival[c])
		if age > life or life <= 0.0:
			continue
		var p := cell_xz(map, c)
		var d2 := (p.x - ex) * (p.x - ex) + (p.y - ez) * (p.y - ez)
		if d2 > r2:
			continue
		var k := age / life
		# Up fast, then down slowly: a crown fire flares and dies.
		var env := smoothstep(0.0, 0.06, k) * (1.0 - smoothstep(0.15, 0.75, k))
		var h := float(FLAME_M[f]) * maxf(cover[c], 0.25) * (0.15 + 0.85 * env)
		cand.append([d2, p.x, p.y, h, k, float(c % 997) / 997.0])
	cand.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for i in mini(cand.size(), max_n):
		var e: Array = cand[i]
		out.append([e[1], e[2], e[3], e[4], e[5]])
	return out


## The arrival map as the ground texture (RGBA float): R arrival hours x mask, G mask, B the fuel
## (0..4) x mask, A the smouldering hours x mask. Linear filtering never blends a "never" in: divide
## by G.
static func ground_image(map: Dictionary) -> Image:
	var n: int = map["n"]
	var arrival: PackedFloat32Array = map["arrival"]
	var fuel: PackedByteArray = map["fuel"]
	var data := PackedFloat32Array()
	data.resize(n * n * 4)
	for i in n * n:
		var a := arrival[i]
		if a < WildfireSpread.NEVER:
			var f := int(fuel[i])
			data[i * 4] = a
			data[i * 4 + 1] = 1.0
			data[i * 4 + 2] = float(f)
			data[i * 4 + 3] = float(WildfireSpread.FLAME_H[f]) + float(WildfireSpread.SMOULDER_H[f])
	return Image.create_from_data(n, n, false, Image.FORMAT_RGBAF, data.to_byte_array())


## The ground rect: (x0, z0, size) of the texture's texel edges.
static func ground_rect(map: Dictionary) -> Vector3:
	var c: Vector2 = map["centre"]
	var cell: float = map["cell"]
	var n: int = map["n"]
	var half: float = map["half"]
	return Vector3(c.x - half - cell * 0.5, c.y - half - cell * 0.5, float(n) * cell)
