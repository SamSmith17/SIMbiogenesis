class_name RoofPieces
extends RefCounted

## A roof made of pieces (F-057 phase 2). Pure and autoload-free.
##
## A piece is a convex roof: its surface is the MIN of its planes (a left and a
## right slope, and an end plane at a hip or clipped end). The roof of a house
## is the MAX over its pieces, each inside its own rectangle (its region), so
## valleys, cross gables and a wing dying into the main slope come out of the
## max with no special case. A point no piece covers falls back to the flat
## eave (the builder draws it as a membrane).
##
## A piece (building_spec.roof_pieces[i]), plain arrays of floats:
##   id, a [x, z], b [x, z]      the ridge, house-local plan metres
##   w [left, right]             ridge line to each wall line (left = the
##                               +perp side, perp = (-d.z, d.x))
##   pitch [left, right]         degrees
##   ends [a end, b end]         "gable" | "hip" | "clipped" | "join"
##   clip [a, b]                 clipped end: share of the rise the hip takes
##   eave_m                      overhang past the wall lines (rakes too)
##   storey, kind, base_y, material, outdoor_id, auto    (see the plan, §1)
##   shape "skillion" + slope + rise   the one-sloped piece (parity with the
##                               old frame; the designer never makes one)
##
## The two slopes keep their own pitch whatever w says: when pitch or w differ
## the apex shifts off the nominal ridge line (a saltbox), it is never bent.

const EPS := 1e-4
const MIN_RIDGE_M := 0.0002
const MAX_PIECES := 12
const MAX_AUTO := 4
const COVER_STOP := 0.99
const MIN_PIECE_M2 := 4.0
const AXIS_TOL_DEG := 3.0
const EDGE_MIN_M := 0.5
const END_KINDS := ["gable", "hip", "clipped", "join"]
const SAMPLES := 9
const CACHE_MAX := 24

static var _cache: Dictionary = {}
static var _cache_order: Array = []
static var stat_builds := 0         ## models made (a cache hit does not count)


static func clear_cache() -> void:
	_cache.clear()
	_cache_order.clear()


# --- the data -----------------------------------------------------------------

static func defaults() -> Dictionary:
	return {"id": "rp1", "a": [0.0, 0.0], "b": [4.0, 0.0], "w": [3.0, 3.0],
		"pitch": [28.0, 28.0], "ends": ["gable", "gable"], "clip": [0.35, 0.35],
		"eave_m": 0.3, "kind": "main", "auto": false}


static func _pair(v: Variant, fallback: Array) -> Array:
	if v is Array and (v as Array).size() >= 2:
		var a: Array = v
		var x := float(a[0])
		var y := float(a[1])
		if is_finite(x) and is_finite(y):
			return [x, y]
	elif v is Vector2:
		return [(v as Vector2).x, (v as Vector2).y]
	elif (v is float or v is int) and is_finite(float(v)):
		return [float(v), float(v)]
	return fallback.duplicate()


## Cleans a saved list: floats, clamped values, ids, known end kinds. An
## entry that cannot be a roof is dropped.
static func normalize(pieces: Variant) -> Array:
	var out: Array = []
	if not pieces is Array:
		return out
	var n := 0
	for v: Variant in pieces:
		if not v is Dictionary:
			continue
		var p := _clean(v, n)
		if p.is_empty():
			continue
		out.append(p)
		n += 1
		if n >= MAX_PIECES:
			break
	return out


static func _clean(v: Dictionary, idx: int) -> Dictionary:
	var a := _pair(v.get("a"), [])
	var b := _pair(v.get("b"), [])
	if a.is_empty() or b.is_empty():
		return {}
	var out := {}
	for k: Variant in v.keys():
		out[str(k)] = v[k]
	out["id"] = str(v.get("id", "")) if str(v.get("id", "")) != "" else "rp%d" % (idx + 1)
	var d := Vector2(float(b[0]) - float(a[0]), float(b[1]) - float(a[1]))
	if d.length() < MIN_RIDGE_M:
		var dir := d.normalized() if d.length() > 1e-9 else Vector2(1, 0)
		var mid := Vector2(float(a[0]) + float(b[0]), float(a[1]) + float(b[1])) * 0.5
		a = [mid.x - dir.x * MIN_RIDGE_M * 0.5, mid.y - dir.y * MIN_RIDGE_M * 0.5]
		b = [mid.x + dir.x * MIN_RIDGE_M * 0.5, mid.y + dir.y * MIN_RIDGE_M * 0.5]
	out["a"] = a
	out["b"] = b
	var w := _pair(v.get("w"), [3.0, 3.0])
	out["w"] = [clampf(float(w[0]), 0.3, 30.0), clampf(float(w[1]), 0.3, 30.0)]
	var pt := _pair(v.get("pitch"), [28.0, 28.0])
	out["pitch"] = [clampf(float(pt[0]), 2.0, 80.0), clampf(float(pt[1]), 2.0, 80.0)]
	var ends: Array = ["gable", "gable"]
	if v.get("ends") is Array and (v["ends"] as Array).size() >= 2:
		for i in 2:
			var e := str(v["ends"][i])
			ends[i] = e if END_KINDS.has(e) else "gable"
	out["ends"] = ends
	var cl := _pair(v.get("clip"), [0.35, 0.35])
	out["clip"] = [clampf(float(cl[0]), 0.05, 0.9), clampf(float(cl[1]), 0.05, 0.9)]
	out["eave_m"] = clampf(float(v.get("eave_m", 0.3)), 0.0, 1.5)
	out["kind"] = str(v.get("kind", "main"))
	out["auto"] = bool(v.get("auto", false))
	if v.has("storey"):
		out["storey"] = int(v["storey"])
	if v.has("base_y"):
		out["base_y"] = float(v["base_y"])
	if str(v.get("shape", "")) == "skillion":
		out["shape"] = "skillion"
		out["slope"] = float(v.get("slope", 0.5))
		out["rise"] = maxf(float(v.get("rise", 1.0)), 0.0)
		out["ends"] = ["gable", "gable"]
	return out


## Highest ridge over the eave among the pieces that count towards the house's
## height (a dormer does not).
static func max_rise(pieces: Array) -> float:
	var best := 0.0
	for p: Dictionary in normalize(pieces):
		var kd := str(p.get("kind", "main"))
		if kd == "dormer" or kd == "porch":
			continue
		best = maxf(best, _rise_of(_geo(p)))
	return best


## The pieces whose roof is storey `si`'s (an absent `storey` = the top one).
static func for_storey(pieces: Array, si: int, count: int) -> Array:
	var out: Array = []
	for p: Variant in pieces:
		if not p is Dictionary:
			continue
		var s := int((p as Dictionary).get("storey", count - 1))
		if s == si:
			out.append(p)
	return out


## True when every piece was made by the auto split and not edited since.
static func all_auto(pieces: Array) -> bool:
	if pieces.is_empty():
		return false
	for p: Variant in pieces:
		if not (p is Dictionary and bool((p as Dictionary).get("auto", false))):
			return false
	return true


# --- one piece ------------------------------------------------------------------

static func _geo(p: Dictionary) -> Dictionary:
	var a := Vector2(float(p["a"][0]), float(p["a"][1]))
	var b := Vector2(float(p["b"][0]), float(p["b"][1]))
	var d := b - a
	var len := d.length()
	d = d / len if len > 1e-9 else Vector2(1, 0)
	var wl := float(p["w"][0])
	var wr := float(p["w"][1])
	var tl := tan(deg_to_rad(float(p["pitch"][0])))
	var tr := tan(deg_to_rad(float(p["pitch"][1])))
	var skill := str(p.get("shape", "")) == "skillion"
	return {"a": a, "b": b, "d": d, "n": Vector2(-d.y, d.x), "len": len,
		"wl": wl, "wr": wr, "tl": tl, "tr": tr, "ends": p["ends"], "clip": p["clip"],
		"eave": float(p["eave_m"]), "skill": skill,
		"slope": float(p.get("slope", 0.0)), "srise": float(p.get("rise", 0.0))}


static func _rise_of(g: Dictionary) -> float:
	if bool(g["skill"]):
		return float(g["srise"])
	var tl: float = g["tl"]
	var tr: float = g["tr"]
	return (float(g["wl"]) + float(g["wr"])) * tl * tr / (tl + tr)


static func _end_ext(g: Dictionary, k: int) -> float:
	var e := str((g["ends"] as Array)[k])
	var eave: float = g["eave"]
	if bool(g["skill"]):
		return eave
	match e:
		"hip":
			return (float(g["wl"]) + float(g["wr"])) * 0.5 + eave
		"join":
			return 0.0
	return eave


## The planes of a piece whose eave stands at height `eave_y`:
## [{c, gx, gz, kind}], height = c + gx x + gz z. A skillion piece also has
## {"lo": y}: its surface is max(lo, min(planes)).
static func planes(piece: Dictionary, eave_y: float) -> Array:
	var p := _clean(piece, 0) if not piece.has("w") or not piece.has("pitch") or not piece.has("ends") else piece
	return _planes_of(_geo(p), eave_y)


static func _planes_of(g: Dictionary, e: float) -> Array:
	var a: Vector2 = g["a"]
	var b: Vector2 = g["b"]
	var d: Vector2 = g["d"]
	var n: Vector2 = g["n"]
	var out: Array = []
	if bool(g["skill"]):
		var sl: float = g["slope"]
		out.append({"c": e - sl * a.dot(n), "gx": sl * n.x, "gz": sl * n.y, "kind": "slope"})
		var sext := float(g["eave"]) * absf(sl)
		out.append({"c": e + float(g["srise"]) + sext, "gx": 0.0, "gz": 0.0, "kind": "top"})
		return out
	var wl: float = g["wl"]
	var wr: float = g["wr"]
	var tl: float = g["tl"]
	var tr: float = g["tr"]
	var an := a.dot(n)
	out.append({"c": e + tl * wl + tl * an, "gx": -tl * n.x, "gz": -tl * n.y, "kind": "left"})
	out.append({"c": e + tr * wr - tr * an, "gx": tr * n.x, "gz": tr * n.y, "kind": "right"})
	var ge := (tl + tr) * 0.5
	var run := (wl + wr) * 0.5
	var rise := _rise_of(g)
	var ends: Array = g["ends"]
	var clip: Array = g["clip"]
	for k in 2:
		var kind := str(ends[k])
		if kind != "hip" and kind != "clipped":
			continue
		var pt := b if k == 1 else a
		var sg := 1.0 if k == 1 else -1.0       # +1: the end at b, where d leaves the ridge
		# A hip plane passes through the wall line (run past the ridge end) at
		# the eave; a clipped one is shifted up so it meets the ridge `clip` of
		# the rise below the top, and the gable wall fills below it.
		var base := e + ge * run
		if kind == "clipped":
			base = e + rise * (1.0 - float(clip[k]))
		out.append({"c": base + sg * ge * d.dot(pt), "gx": -sg * ge * d.x, "gz": -sg * ge * d.y,
			"kind": "end_b" if k == 1 else "end_a"})
	return out


## Where the surface is clamped from below (skillion), else -INF.
static func _lo_of(g: Dictionary, e: float) -> float:
	if bool(g["skill"]):
		return e - float(g["eave"]) * absf(float(g["slope"]))
	return -INF


## The region's extents in the piece frame (t along the ridge from a, s across
## to the left): [t0, t1, s0, s1].
static func _extents(g: Dictionary) -> Array:
	var eave: float = g["eave"]
	return [-_end_ext(g, 0), float(g["len"]) + _end_ext(g, 1),
		-(float(g["wr"]) + eave), float(g["wl"]) + eave]


static func _corners(g: Dictionary) -> PackedVector2Array:
	var ex := _extents(g)
	var a: Vector2 = g["a"]
	var d: Vector2 = g["d"]
	var n: Vector2 = g["n"]
	return PackedVector2Array([a + d * ex[0] + n * ex[2], a + d * ex[1] + n * ex[2],
		a + d * ex[1] + n * ex[3], a + d * ex[0] + n * ex[3]])


## The region of one piece as a polygon (CCW), eaves included.
static func region_poly(piece: Dictionary) -> PackedVector2Array:
	var p := piece if piece.has("w") and piece.has("pitch") and piece.has("ends") else _clean(piece, 0)
	return _corners(_geo(p))


## The regions of the pieces that sit on storey `si`, for a deck cut.
static func cover_polys(pieces: Array, si: int, count: int) -> Array:
	var out: Array = []
	for p: Dictionary in for_storey(normalize(pieces), si, count):
		out.append(region_poly(p))
	return out


# --- the model ------------------------------------------------------------------

## The roof as planes and lines. `eaves` maps a storey to the height of its
## eave ({-1: y} is the default, the top storey's); `floor_y` is the house
## floor (a dormer's `base_y` is measured from it).
## {pieces: [...], planes: [{c, gx, gz, piece, kind}], lines: [Vector3],
##  boxes: [Rect2] (where each line is a real crease), creases, regions,
##  eave_y, top_y, has_eave, max_eave}.
## `lines` is the plan-coordinate form BuildingBuilder._crease_eval reads with
## center 0, axis (1, 0), perp (0, 1): the crease is ca*x + cb*z + c0 = 0.
## Cached on its inputs: the model is read-only.
static func model(pieces: Array, eaves: Dictionary, floor_y: float = 0.0) -> Dictionary:
	var key := var_to_str([pieces, eaves, floor_y])
	if _cache.has(key):
		_cache_order.erase(key)
		_cache_order.append(key)
		return _cache[key]
	var m := _build(normalize(pieces), eaves, floor_y)
	stat_builds += 1
	_cache[key] = m
	_cache_order.append(key)
	while _cache_order.size() > CACHE_MAX:
		_cache.erase(_cache_order.pop_front())
	return m


static func _build(pcs: Array, eaves: Dictionary, floor_y: float) -> Dictionary:
	var ps: Array = []
	var all_planes: Array = []
	var regions: Array = []
	var eave_min := INF
	var top := -INF
	var max_eave := 0.0
	for i in pcs.size():
		var pc: Dictionary = pcs[i]
		var g := _geo(pc)
		var si := int(pc.get("storey", -1))
		var e := float(eaves.get(si, eaves.get(-1, floor_y)))
		if (str(pc.get("kind", "")) == "dormer" or str(pc.get("kind", "")) == "porch") and pc.has("base_y"):
			e = floor_y + float(pc["base_y"])
		var ex := _extents(g)
		var pl := _planes_of(g, e)
		var pf := PackedFloat64Array()
		for q: Dictionary in pl:
			pf.append(float(q["c"]))
			pf.append(float(q["gx"]))
			pf.append(float(q["gz"]))
			all_planes.append({"c": q["c"], "gx": q["gx"], "gz": q["gz"], "piece": i, "kind": q["kind"]})
		var a: Vector2 = g["a"]
		var d: Vector2 = g["d"]
		var n: Vector2 = g["n"]
		var corners := _corners(g)
		regions.append(corners)
		var apex := e + _rise_of(g)
		if str(pc.get("kind", "")) != "dormer" and str(pc.get("kind", "")) != "porch":
			eave_min = minf(eave_min, e)
		top = maxf(top, apex)
		max_eave = maxf(max_eave, float(g["eave"]))
		ps.append({"i": i, "id": str(pc["id"]), "g": g, "ax": a.x, "az": a.y, "dx": d.x, "dz": d.y,
			"nx": n.x, "nz": n.y, "len": g["len"], "t0": ex[0], "t1": ex[1], "s0": ex[2], "s1": ex[3],
			"corners": corners, "planes": pl, "pf": pf, "lo": _lo_of(g, e), "eave_y": e, "apex": apex,
			"eave_m": g["eave"], "kind": str(pc.get("kind", "main")), "material": str(pc.get("material", "")),
			"wavg": (float(g["wl"]) + float(g["wr"])) * 0.5, "area": (ex[1] - ex[0]) * (ex[3] - ex[2])})
	if ps.is_empty():
		eave_min = floor_y
		top = floor_y
	if eave_min == INF:
		eave_min = float(eaves.get(-1, floor_y))
	var lb := _lines_of(ps)
	return {"pieces": ps, "planes": all_planes, "lines": lb["lines"], "boxes": lb["boxes"],
		"creases": lb["creases"], "regions": regions, "eave_y": eave_min, "top_y": top,
		"has_eave": max_eave > 0.02, "max_eave": max_eave}


static func _piece_h(pm: Dictionary, x: float, z: float) -> float:
	var pf: PackedFloat64Array = pm["pf"]
	var h := INF
	var k := 0
	while k < pf.size():
		h = minf(h, pf[k] + pf[k + 1] * x + pf[k + 2] * z)
		k += 3
	var lo: float = pm["lo"]
	if lo > -INF:
		h = maxf(h, lo)
	return h


static func _covers(pm: Dictionary, x: float, z: float, eps: float) -> bool:
	var rx := x - float(pm["ax"])
	var rz := z - float(pm["az"])
	var t := rx * float(pm["dx"]) + rz * float(pm["dz"])
	if t < float(pm["t0"]) - eps or t > float(pm["t1"]) + eps:
		return false
	var s := rx * float(pm["nx"]) + rz * float(pm["nz"])
	return s >= float(pm["s0"]) - eps and s <= float(pm["s1"]) + eps


## The roof's height at plan point p: the max over the pieces whose region
## holds p of the min of their planes; -INF where no piece covers it.
static func height_at(m: Dictionary, p: Vector2) -> float:
	var best := -INF
	for pm: Dictionary in m["pieces"]:
		if _covers(pm, p.x, p.y, EPS):
			best = maxf(best, _piece_h(pm, p.x, p.y))
	return best


## The id of the piece whose surface is the roof at p ("" where none).
static func piece_at(m: Dictionary, p: Vector2) -> String:
	var best := -INF
	var id := ""
	for pm: Dictionary in m["pieces"]:
		if _covers(pm, p.x, p.y, EPS):
			var h := _piece_h(pm, p.x, p.y)
			if h > best + 1e-9:
				best = h
				id = str(pm["id"])
	return id


static func _rects_overlap(a: Dictionary, b: Dictionary) -> bool:
	var axes := [Vector2(a["dx"], a["dz"]), Vector2(a["nx"], a["nz"]),
		Vector2(b["dx"], b["dz"]), Vector2(b["nx"], b["nz"])]
	var ca: PackedVector2Array = a["corners"]
	var cb: PackedVector2Array = b["corners"]
	for ax: Vector2 in axes:
		var a0 := INF
		var a1 := -INF
		var b0 := INF
		var b1 := -INF
		for q in ca:
			var v := q.dot(ax)
			a0 = minf(a0, v)
			a1 = maxf(a1, v)
		for q in cb:
			var v := q.dot(ax)
			b0 = minf(b0, v)
			b1 = maxf(b1, v)
		if a1 < b0 - 1e-6 or b1 < a0 - 1e-6:
			return false
	return true


## Clips the line p0 + u dir to a piece's region: narrows [lo, hi].
static func _clip(range_: Vector2, p0: Vector2, dir: Vector2, pm: Dictionary) -> Vector2:
	var a := Vector2(pm["ax"], pm["az"])
	var d := Vector2(pm["dx"], pm["dz"])
	var n := Vector2(pm["nx"], pm["nz"])
	var lo := range_.x
	var hi := range_.y
	# four half-planes  sign * ((p - a) . v) >= bound
	for h in [[d, 1.0, float(pm["t0"])], [d, -1.0, -float(pm["t1"])],
			[n, 1.0, float(pm["s0"])], [n, -1.0, -float(pm["s1"])]]:
		var v: Vector2 = h[0]
		var sg: float = h[1]
		var k0 := sg * (p0 - a).dot(v) - float(h[2])
		var k1 := sg * dir.dot(v)
		if absf(k1) < 1e-9:
			if k0 < -EPS:
				return Vector2(1.0, -1.0)
			continue
		var u := -k0 / k1
		if k1 > 0.0:
			lo = maxf(lo, u)
		else:
			hi = minf(hi, u)
	return Vector2(lo, hi)


## Is the plane A of piece P (equal to plane B of piece Q at q, height h) what
## the roof shows at q?
static func _visible(ps: Array, pi: int, plane_a: int, qi: int, plane_b: int, q: Vector2) -> bool:
	var P: Dictionary = ps[pi]
	var pfa: PackedFloat64Array = P["pf"]
	var h := pfa[plane_a * 3] + pfa[plane_a * 3 + 1] * q.x + pfa[plane_a * 3 + 2] * q.y
	for idx in [[pi, plane_a], [qi, plane_b]]:
		var pm: Dictionary = ps[idx[0]]
		if not _covers(pm, q.x, q.y, EPS):
			return false
		var pf: PackedFloat64Array = pm["pf"]
		var k := 0
		while k < pf.size():
			if pf[k] + pf[k + 1] * q.x + pf[k + 2] * q.y < h - 1e-5:
				return false
			k += 3
		var lo: float = pm["lo"]
		if lo > -INF and h < lo - 1e-5:
			return false
		if qi == pi:
			break
	for pm: Dictionary in ps:
		var ii := int(pm["i"])
		if ii == pi or ii == qi:
			continue
		if _covers(pm, q.x, q.y, EPS) and _piece_h(pm, q.x, q.y) > h + 1e-4:
			return false
	return true


static func _line_key(l: Vector3) -> String:
	var s := 1.0
	if l.x < -1e-9 or (absf(l.x) <= 1e-9 and l.y < 0.0):
		s = -1.0
	return "%d,%d,%d" % [roundi(l.x * s * 500.0), roundi(l.y * s * 500.0), roundi(l.z * s * 500.0)]


static func _add_line(out: Dictionary, l: Vector3, box: Rect2) -> void:
	var k := _line_key(l)
	if out["index"].has(k):
		var i: int = out["index"][k]
		out["boxes"][i] = (out["boxes"][i] as Rect2).merge(box)
		return
	out["index"][k] = out["lines"].size()
	out["lines"].append(l)
	out["boxes"].append(box)


static func _box_of(a: Vector2, b: Vector2, grow: float) -> Rect2:
	var r := Rect2(a, Vector2.ZERO).expand(b)
	return r.grow(grow)


static func _lines_of(ps: Array) -> Dictionary:
	var out := {"index": {}, "lines": [], "boxes": [], "creases": []}
	# every region edge
	for pm: Dictionary in ps:
		var c: PackedVector2Array = pm["corners"]
		for k in 4:
			var a := c[k]
			var b := c[(k + 1) % 4]
			var dir := b - a
			if dir.length() < 1e-6:
				continue
			dir = dir.normalized()
			var nrm := Vector2(-dir.y, dir.x)
			_add_line(out, Vector3(nrm.x, nrm.y, -nrm.dot(a)), _box_of(a, b, 0.05))
	# plane pairs: inside one piece, and between pieces whose regions overlap
	for i in ps.size():
		for j in range(i, ps.size()):
			if i != j and not _rects_overlap(ps[i], ps[j]):
				continue
			var pa: Array = (ps[i] as Dictionary)["planes"]
			var pb: Array = (ps[j] as Dictionary)["planes"]
			for ai in pa.size():
				for bj in (range(ai + 1, pb.size()) if i == j else range(pb.size())):
					_crease_pair(out, ps, i, ai, j, bj)
	# the lower clamp of a skillion piece
	for pm: Dictionary in ps:
		var lo: float = pm["lo"]
		if lo == -INF:
			continue
		var pf: PackedFloat64Array = pm["pf"]
		var k := 0
		while k < pf.size():
			var ca: float = pf[k + 1]
			var cb: float = pf[k + 2]
			var l := sqrt(ca * ca + cb * cb)
			if l > 1e-6:
				var c0: float = pf[k] - lo
				var p0 := Vector2(-ca / l * c0 / l, -cb / l * c0 / l)
				var dir := Vector2(-cb / l, ca / l)
				var rg := _clip(Vector2(-1e4, 1e4), p0, dir, pm)
				if rg.y > rg.x:
					_add_line(out, Vector3(ca / l, cb / l, c0 / l), _box_of(p0 + dir * rg.x, p0 + dir * rg.y, 0.1))
			k += 3
	return out


static func _crease_pair(out: Dictionary, ps: Array, i: int, ai: int, j: int, bj: int) -> void:
	var P: Dictionary = ps[i]
	var Q: Dictionary = ps[j]
	var A: Dictionary = (P["planes"] as Array)[ai]
	var B: Dictionary = (Q["planes"] as Array)[bj]
	var ca := float(A["gx"]) - float(B["gx"])
	var cb := float(A["gz"]) - float(B["gz"])
	var c0 := float(A["c"]) - float(B["c"])
	var l := sqrt(ca * ca + cb * cb)
	if l < 1e-6:
		return
	ca /= l
	cb /= l
	c0 /= l
	var p0 := Vector2(-ca * c0, -cb * c0)
	var dir := Vector2(-cb, ca)
	var rg := _clip(Vector2(-1e4, 1e4), p0, dir, P)
	if i != j:
		rg = _clip(rg, p0, dir, Q)
	if rg.y - rg.x < 1e-3:
		return
	var first := -1
	var last := -1
	for k in SAMPLES:
		var u := rg.x + (rg.y - rg.x) * (float(k) + 0.5) / float(SAMPLES)
		if _visible(ps, i, ai, j, bj, p0 + dir * u):
			if first < 0:
				first = k
			last = k
	if first < 0:
		return
	var step := (rg.y - rg.x) / float(SAMPLES)
	var u0 := maxf(rg.x, rg.x + (float(first) - 0.5) * step - 1e-3)
	var u1 := minf(rg.y, rg.x + (float(last) + 1.5) * step + 1e-3)
	var a := p0 + dir * u0
	var b := p0 + dir * u1
	_add_line(out, Vector3(ca, cb, c0), _box_of(a, b, 0.1))
	var kind := "valley"
	if i == j:
		var ka := str(A["kind"])
		var kb := str(B["kind"])
		kind = "ridge" if (ka in ["left", "right", "slope", "top"] and kb in ["left", "right", "slope", "top"]) else "hip"
	(out["creases"] as Array).append({"a": a, "b": b, "kind": kind, "piece": str(P["id"])})


## The creases as segments for drawing: [{a, b, kind: ridge|hip|valley|edge}].
## Their ends are within a step of the true ones (they come from samples).
static func crease_segments(m: Dictionary) -> Array:
	var out: Array = (m["creases"] as Array).duplicate()
	for pm: Dictionary in m["pieces"]:
		var c: PackedVector2Array = pm["corners"]
		for k in 4:
			out.append({"a": c[k], "b": c[(k + 1) % 4], "kind": "edge", "piece": str(pm["id"])})
	return out


## Splits plan triangles along the creases, each only near where it is a real
## crease (`boxes`), so a roof of several pieces is not cut by lines that mean
## nothing out there. Same rule as BuildingBuilder._split_tris_at_line.
static func split(tris: Array, m: Dictionary) -> Array:
	var lines: Array = m["lines"]
	var boxes: Array = m["boxes"]
	for li in lines.size():
		var L: Vector3 = lines[li]
		var box: Rect2 = boxes[li]
		var bx0 := box.position.x
		var bz0 := box.position.y
		var bx1 := box.end.x
		var bz1 := box.end.y
		var out: Array = []
		for tri: Array in tris:
			var p0: Vector2 = tri[0]
			var p1: Vector2 = tri[1]
			var p2: Vector2 = tri[2]
			if maxf(p0.x, maxf(p1.x, p2.x)) < bx0 or minf(p0.x, minf(p1.x, p2.x)) > bx1 \
					or maxf(p0.y, maxf(p1.y, p2.y)) < bz0 or minf(p0.y, minf(p1.y, p2.y)) > bz1:
				out.append(tri)
				continue
			var d0 := L.x * p0.x + L.y * p0.y + L.z
			var d1 := L.x * p1.x + L.y * p1.y + L.z
			var d2 := L.x * p2.x + L.y * p2.y + L.z
			var has_pos := d0 > 0.001 or d1 > 0.001 or d2 > 0.001
			var has_neg := d0 < -0.001 or d1 < -0.001 or d2 < -0.001
			if not (has_pos and has_neg):
				out.append(tri)
				continue
			var ds := [d0, d1, d2]
			var pos: Array = []
			var neg: Array = []
			for i in 3:
				var j := (i + 1) % 3
				var di: float = ds[i]
				var dj: float = ds[j]
				if di >= -0.001:
					pos.append(tri[i])
				if di <= 0.001:
					neg.append(tri[i])
				if (di > 0.001 and dj < -0.001) or (di < -0.001 and dj > 0.001):
					var x: Vector2 = (tri[i] as Vector2).lerp(tri[j], di / (di - dj))
					pos.append(x)
					neg.append(x)
			for side: Array in [pos, neg]:
				for k in range(1, side.size() - 1):
					if absf(((side[k] as Vector2) - (side[0] as Vector2)).cross((side[k + 1] as Vector2) - (side[0] as Vector2))) > 1e-7:
						out.append([side[0], side[k], side[k + 1]])
		tris = out
	return tris


# --- the outline and the frame ---------------------------------------------------

static func _signed_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var j := (i + 1) % poly.size()
		a += poly[i].x * poly[j].y - poly[j].x * poly[i].y
	return a * 0.5


static func _ccw(poly: PackedVector2Array) -> PackedVector2Array:
	if _signed_area(poly) < 0.0:
		var r := poly.duplicate()
		r.reverse()
		return r
	return poly


static func _expanded(poly: PackedVector2Array, d: float) -> PackedVector2Array:
	if d <= 0.02:
		return poly
	var best := PackedVector2Array()
	var best_a := 0.0
	for r: PackedVector2Array in Geometry2D.offset_polygon(poly, d, Geometry2D.JOIN_MITER):
		var a := absf(_signed_area(r))
		if a > best_a:
			best_a = a
			best = r
	if best.size() < 3 or best_a < absf(_signed_area(poly)):
		return poly
	return _ccw(best)


## The outline of the roof: the regions and the footprint grown by the
## biggest eave, merged. When the union is not one solid piece (a hole, or a
## piece off on its own) the grown footprint is used, so the roof always has
## one outline. `{poly, fallback}`.
static func outline_of(m: Dictionary, footprint: PackedVector2Array) -> Dictionary:
	var foot := _expanded(_ccw(footprint), float(m["max_eave"]))
	var acc := foot
	for pm: Dictionary in m["pieces"]:
		var res := Geometry2D.merge_polygons(acc, pm["corners"])
		if res.is_empty():
			return {"poly": foot, "fallback": true}
		var big := 0.0
		var sign_big := 1.0
		for r: PackedVector2Array in res:
			var a := _signed_area(r)
			if absf(a) > big:
				big = absf(a)
				sign_big = 1.0 if a >= 0.0 else -1.0
		var outers: Array = []
		for r: PackedVector2Array in res:
			var a2 := _signed_area(r)
			if absf(a2) < 1e-6:
				continue
			if (a2 >= 0.0) == (sign_big > 0.0):
				outers.append(r)
			else:
				return {"poly": foot, "fallback": true}
		if outers.size() != 1:
			return {"poly": foot, "fallback": true}
		acc = outers[0]
	return {"poly": _ccw(acc), "fallback": false}


static func outline(m: Dictionary, footprint: PackedVector2Array) -> PackedVector2Array:
	return outline_of(m, footprint)["poly"]


## The frame BuildingBuilder's roof code takes (the same keys it reads of a
## one-ridge frame, plus `model`): center 0, axis (1, 0), perp (0, 1), so
## _crease_eval reads the model's lines unchanged. `chim` is the frame of the
## biggest ridged piece, for the chimney.
static func frame(m: Dictionary) -> Dictionary:
	var ps: Array = m["pieces"]
	if ps.is_empty() or float(m["top_y"]) - float(m["eave_y"]) < 0.01:
		return {}
	var fr := {"shape": "pieces", "model": m, "center": Vector2.ZERO, "axis": Vector2(1, 0),
		"perp": Vector2(0, 1), "eave_y": m["eave_y"], "top_y": m["top_y"],
		"rise": float(m["top_y"]) - float(m["eave_y"]), "half_w": 1.0, "ridge_half_len": 1.0,
		"fascia": bool(m["has_eave"])}
	var best: Dictionary = {}
	for pm: Dictionary in ps:
		if bool((pm["g"] as Dictionary)["skill"]) or str(pm["kind"]) == "dormer" or str(pm["kind"]) == "porch":
			continue
		if best.is_empty() or float(pm["area"]) > float(best["area"]):
			best = pm
	if not best.is_empty():
		var g: Dictionary = best["g"]
		var a: Vector2 = g["a"]
		var b: Vector2 = g["b"]
		fr["half_w"] = float(best["wavg"])
		fr["ridge_half_len"] = float(g["len"]) * 0.5
		fr["chim"] = {"shape": "gabled", "axis": g["d"], "perp": g["n"], "center": (a + b) * 0.5,
			"half_w": float(best["wavg"]), "ridge_half_len": maxf(float(g["len"]) * 0.5, 0.01),
			"top_y": float(best["apex"]), "eave_y": float(best["eave_y"])}
	return fr


## True when the roof height at p is an actual piece's (not the flat fallback).
static func is_covered(m: Dictionary, p: Vector2) -> bool:
	for pm: Dictionary in m["pieces"]:
		if _covers(pm, p.x, p.y, EPS):
			return true
	return false


## The first point where a ray meets the roof surface: {hit, t, point, id}.
static func ray_hit(m: Dictionary, origin: Vector3, dir: Vector3, tmax: float = 200.0) -> Dictionary:
	var step := 0.2
	var t := 0.0
	var prev_f := NAN
	var prev_t := 0.0
	while t <= tmax:
		var x := origin.x + dir.x * t
		var z := origin.z + dir.z * t
		var h := height_at(m, Vector2(x, z))
		if is_finite(h):
			var f := origin.y + dir.y * t - h
			if is_finite(prev_f) and prev_f > 0.0 and f <= 0.0:
				var lo := prev_t
				var hi := t
				for _k in 24:
					var mid := (lo + hi) * 0.5
					var hm := height_at(m, Vector2(origin.x + dir.x * mid, origin.z + dir.z * mid))
					if is_finite(hm) and origin.y + dir.y * mid - hm > 0.0:
						lo = mid
					else:
						hi = mid
				var pt := origin + dir * hi
				return {"hit": true, "t": hi, "point": pt, "id": piece_at(m, Vector2(pt.x, pt.z))}
			prev_f = f
			prev_t = t
		else:
			prev_f = NAN
		t += step
	return {"hit": false}


## The crease lines of a model (Vector3 ca, cb, c0 over plan x, z).
static func lines(m: Dictionary) -> Array:
	return m["lines"]


# --- dormers (F-057 phase 3) -----------------------------------------------------

const DORMER_STEPS := 8
const DORMER_WINDOW_MAX_W := 1.0
const DORMER_WINDOW_MAX_H := 1.1

## The roof's height at p counting only the pieces that are not dormers (what a
## dormer stands on); -INF where no host piece covers p.
static func host_height_at(m: Dictionary, p: Vector2) -> float:
	var best := -INF
	for pm: Dictionary in m["pieces"]:
		if str(pm["kind"]) == "dormer":
			continue
		if _covers(pm, p.x, p.y, EPS):
			best = maxf(best, _piece_h(pm, p.x, p.y))
	return best


## The piece record of a model by id ({} when there is none).
static func piece_model(m: Dictionary, id: String) -> Dictionary:
	for pm: Dictionary in m["pieces"]:
		if str(pm["id"]) == id:
			return pm
	return {}


## A triangle turned so its cross product (BuildingBuilder's convention: the
## normal comes from the winding) points along `out`.
static func _tri_out(a: Vector3, b: Vector3, c: Vector3, out: Vector3) -> Array:
	if (b - a).cross(c - a).dot(out) < 0.0:
		return [a, c, b]
	return [a, b, c]


static func _tri_area2(a: Vector3, b: Vector3, c: Vector3) -> float:
	return (b - a).cross(c - a).length()


## A vertical wall along p0 -> p1 (plan), from the host roof up to the piece's
## own surface, wherever the piece stands above the host. Sampled at `steps`
## points, which both surfaces are straight between, so the wall is exactly on
## them and where they cross the wall tapers to a point.
static func _wall_strip(faces: Array, m: Dictionary, pm: Dictionary, p0: Vector2, p1: Vector2,
		out: Vector2, steps: int, kind: String) -> void:
	var out3 := Vector3(out.x, 0.0, out.y)
	var id := str(pm["id"])
	var pp := p0
	var pb := 0.0
	var pt := 0.0
	var have := false
	for i in steps + 1:
		var p := p0.lerp(p1, float(i) / float(steps))
		var top := _piece_h(pm, p.x, p.y)
		var bot := host_height_at(m, p)
		if bot == -INF or not is_finite(bot):
			bot = top
		if have:
			var d0 := pt - pb
			var d1 := top - bot
			var B0 := Vector3(pp.x, pb, pp.y)
			var T0 := Vector3(pp.x, pt, pp.y)
			var B1 := Vector3(p.x, bot, p.y)
			var T1 := Vector3(p.x, top, p.y)
			if d0 >= 0.0 and d1 >= 0.0:
				for tri: Array in [[B0, T0, T1], [B0, T1, B1]]:
					if _tri_area2(tri[0], tri[1], tri[2]) > 1e-7:
						var t := _tri_out(tri[0], tri[1], tri[2], out3)
						faces.append({"tri": t, "kind": kind, "piece": id, "out": out3})
			elif d0 > 0.0 or d1 > 0.0:
				var u := d0 / (d0 - d1)
				var xp := pp.lerp(p, u)
				var xh := lerpf(pb, bot, u)
				var X := Vector3(xp.x, xh, xp.y)
				var tri2: Array = [B0, T0, X] if d0 > 0.0 else [X, T1, B1]
				if _tri_area2(tri2[0], tri2[1], tri2[2]) > 1e-7:
					faces.append({"tri": _tri_out(tri2[0], tri2[1], tri2[2], out3), "kind": kind, "piece": id, "out": out3})
		pp = p
		pb = bot
		pt = top
		have = true


## The walls of every dormer: a front wall on each end that is not a join,
## and a cheek along each side, all from the host roof up to the dormer's own
## surface. {faces: [{tri: [Vector3 x3], kind: front|cheek, piece}], windows:
## [{p: Vector2 (the window's middle on the wall), dir, out, u0, u1, y0, y1,
## piece}]}. Triangles wind so cross(b - a, c - a) points out of the dormer
## (BuildingBuilder takes its normals from the winding).
static func dormer_geometry(m: Dictionary) -> Dictionary:
	var faces: Array = []
	var windows: Array = []
	for pm: Dictionary in m["pieces"]:
		if str(pm["kind"]) != "dormer":
			continue
		var g: Dictionary = pm["g"]
		var a: Vector2 = g["a"]
		var d: Vector2 = g["d"]
		var n: Vector2 = g["n"]
		var len: float = g["len"]
		var wl: float = g["wl"]
		var wr: float = g["wr"]
		var run := (wl + wr) * 0.5
		var ends: Array = g["ends"]
		var tl: float = g["tl"]
		var tr: float = g["tr"]
		var t_end: Array = [0.0, len]
		for k in 2:
			if str(ends[k]) == "hip":
				t_end[k] = (-run) if k == 0 else (len + run)
		var s_apex := (tl * wl - tr * wr) / (tl + tr)
		for k in 2:
			var kind := str(ends[k])
			if kind == "join":
				continue
			var t: float = t_end[k]
			var out2: Vector2 = -d if k == 0 else d
			var q0 := a + d * t - n * wr
			var q1 := a + d * t + n * wl
			var cuts: Array = [0.0]
			if s_apex > -wr + 0.01 and s_apex < wl - 0.01:
				cuts.append((s_apex + wr) / (wr + wl))
			cuts.append(1.0)
			for ci in cuts.size() - 1:
				_wall_strip(faces, m, pm, q0.lerp(q1, float(cuts[ci])), q0.lerp(q1, float(cuts[ci + 1])),
					out2, DORMER_STEPS, "front")
			if kind != "hip":
				var win := _dormer_window(m, pm, a + d * t + n * ((wl - wr) * 0.5), out2)
				if not win.is_empty():
					windows.append(win)
		var tlo: float = minf(float(t_end[0]), 0.0) if str(ends[0]) == "hip" else 0.0
		var thi: float = maxf(float(t_end[1]), len) if str(ends[1]) == "hip" else len
		for side in 2:
			var s := wl if side == 1 else -wr
			var o2 := n if side == 1 else -n
			_wall_strip(faces, m, pm, a + d * tlo + n * s, a + d * thi + n * s, o2, DORMER_STEPS * 2, "cheek")
	return {"faces": faces, "windows": windows}


## The proud window on a dormer's front wall, centred at plan point `c` on the
## wall: as wide as fits, between the host roof and the dormer roof.
static func _dormer_window(m: Dictionary, pm: Dictionary, c: Vector2, out: Vector2) -> Dictionary:
	var g: Dictionary = pm["g"]
	var width := float(g["wl"]) + float(g["wr"])
	var ww := minf(DORMER_WINDOW_MAX_W, width * 0.5)
	if ww < 0.35:
		return {}
	var dir := Vector2(-out.y, out.x)
	var lo := INF
	var hi := -INF
	var hh := -INF
	var ht := INF
	for u in [-ww * 0.5, 0.0, ww * 0.5]:
		var p: Vector2 = c + dir * float(u)
		var top := _piece_h(pm, p.x, p.y)
		var bot := host_height_at(m, p)
		if bot == -INF:
			return {}
		hh = maxf(hh, bot)
		ht = minf(ht, top)
	var y0 := hh + 0.12
	var y1 := ht - 0.12
	if y1 - y0 < 0.3:
		return {}
	if y1 - y0 > DORMER_WINDOW_MAX_H:
		var mid := (y0 + y1) * 0.5
		y0 = mid - DORMER_WINDOW_MAX_H * 0.5
		y1 = mid + DORMER_WINDOW_MAX_H * 0.5
	lo = -ww * 0.5
	hi = ww * 0.5
	return {"p": c, "dir": dir, "out": out, "u0": lo, "u1": hi, "y0": y0, "y1": y1, "piece": str(pm["id"])}


# --- from the old one-ridge roof -------------------------------------------------

static func _centroid(poly: PackedVector2Array) -> Vector2:
	var c := Vector2.ZERO
	for p in poly:
		c += p
	return c / float(maxi(poly.size(), 1))


static func _axis_of(poly: PackedVector2Array, roof: Dictionary) -> Vector2:
	if roof.has("direction_deg") and is_finite(float(roof["direction_deg"])):
		var rad := deg_to_rad(float(roof["direction_deg"]))
		return Vector2(sin(rad), cos(rad)).normalized()
	var best_len := 0.0
	var best := Vector2(1, 0)
	for i in poly.size():
		var e := poly[(i + 1) % poly.size()] - poly[i]
		if e.length_squared() > best_len:
			best_len = e.length_squared()
			best = e.normalized()
	if str(roof.get("orientation", "along")) == "across":
		best = Vector2(-best.y, best.x)
	return best


## The one-ridge roof BuildingBuilder._roof_frame describes, as one piece (the
## same surface: the parity test compares them). `wall_h` = eave height over
## the base, `height_m` = ridge height over the base. [] for a flat roof.
static func from_frame(poly: PackedVector2Array, roof: Dictionary, wall_h: float, height_m: float) -> Array:
	var shape := str(roof.get("shape", "flat"))
	if not shape in ["gabled", "saltbox", "hipped", "pyramidal", "round", "mansard", "skillion", "lean_to"]:
		return []
	if height_m - wall_h < 0.01 or poly.size() < 3:
		return []
	var axis := _axis_of(poly, roof)
	var n := Vector2(-axis.y, axis.x)
	var c := _centroid(poly)
	var hw := 1.0
	var hl := 1.0
	for p in poly:
		hw = maxf(hw, absf((p - c).dot(n)))
		hl = maxf(hl, absf((p - c).dot(axis)))
	var rise := height_m - wall_h
	var eave := clampf(float(roof.get("eave_m", 0.0)), 0.0, 1.5)
	var p := defaults()
	p["id"] = "rp1"
	p["auto"] = false
	p["eave_m"] = eave
	p["w"] = [hw, hw]
	if shape in ["skillion", "lean_to"]:
		var slope := tan(deg_to_rad(float(roof.get("angle_deg", 30.0))))
		if bool(roof.get("skillion_flip", false)):
			slope = -slope
		p["shape"] = "skillion"
		p["slope"] = slope
		p["rise"] = rise
		p["a"] = [(c - axis * hl).x, (c - axis * hl).y]
		p["b"] = [(c + axis * hl).x, (c + axis * hl).y]
		return normalize([p])
	var pitch := rad_to_deg(atan(rise / hw))
	p["pitch"] = [pitch, pitch]
	var half := hl
	var ends := "gable"
	if shape in ["hipped", "round", "mansard"]:
		half = maxf(hl - hw, MIN_RIDGE_M * 0.5)
		ends = "hip"
	elif shape == "pyramidal":
		half = MIN_RIDGE_M * 0.5
		ends = "hip"
	p["ends"] = [ends, ends]
	p["a"] = [(c - axis * half).x, (c - axis * half).y]
	p["b"] = [(c + axis * half).x, (c + axis * half).y]
	return normalize([p])


# --- the automatic split ----------------------------------------------------------

static func _cluster(vals: Array) -> Array:
	vals.sort()
	var out: Array = []
	for v: float in vals:
		if out.is_empty() or v - float(out[out.size() - 1]) > 0.05:
			out.append(v)
	return out


## Cuts a footprint of axis-aligned wings into rectangles and gives each a roof
## piece. `roof` is the building's resolved roof dict (shape, direction_deg,
## orientation, angle_deg); `opts` {eave_m, pitch_deg}. [] when there is
## nothing to split (one rectangle, angled walls, a skillion or flat roof,
## more than 14 distinct wall lines a side).
static func auto_split(poly: PackedVector2Array, roof: Dictionary, opts: Dictionary = {}) -> Array:
	var shape := str(roof.get("shape", "flat"))
	if not shape in ["gabled", "saltbox", "hipped", "pyramidal", "round", "mansard"]:
		return []
	var pl := poly
	if pl.size() >= 4 and pl[0].distance_squared_to(pl[pl.size() - 1]) < 0.01:
		pl = pl.slice(0, pl.size() - 1)
	if pl.size() < 4:
		return []
	pl = _ccw(pl)
	var d := _axis_of(pl, roof)
	var n := Vector2(-d.y, d.x)
	var tol := cos(deg_to_rad(AXIS_TOL_DEG))
	for i in pl.size():
		var e := pl[(i + 1) % pl.size()] - pl[i]
		if e.length() <= EDGE_MIN_M:
			continue
		var ed := e.normalized()
		if absf(ed.dot(d)) < tol and absf(ed.dot(n)) < tol:
			return []
	var us: Array = []
	var vs: Array = []
	for p in pl:
		us.append(p.dot(d))
		vs.append(p.dot(n))
	var U := _cluster(us)
	var V := _cluster(vs)
	if U.size() < 3 or V.size() < 3 or U.size() > 14 or V.size() > 14:
		return []
	var nu := U.size() - 1
	var nv := V.size() - 1
	var inside: Array = []
	var uncovered: Array = []
	for i in nu:
		var row_in: Array = []
		var row_un: Array = []
		for j in nv:
			var cp := d * ((float(U[i]) + float(U[i + 1])) * 0.5) + n * ((float(V[j]) + float(V[j + 1])) * 0.5)
			var inn := Geometry2D.is_point_in_polygon(cp, pl)
			row_in.append(1 if inn else 0)
			row_un.append((float(U[i + 1]) - float(U[i])) * (float(V[j + 1]) - float(V[j])) if inn else 0.0)
		inside.append(row_in)
		uncovered.append(row_un)
	var total := 0.0
	for i in nu:
		for j in nv:
			total += float(uncovered[i][j])
	if total < MIN_PIECE_M2:
		return []
	var rects: Array = []
	var left := total
	while rects.size() < MAX_AUTO and left > total * (1.0 - COVER_STOP):
		var best_score := 0.0
		var best_area := 0.0
		var best: Array = []
		for i0 in nu:
			for i1 in range(i0, nu):
				for j0 in nv:
					for j1 in range(j0, nv):
						var ok := true
						var score := 0.0
						for i in range(i0, i1 + 1):
							for j in range(j0, j1 + 1):
								if int(inside[i][j]) == 0:
									ok = false
									break
								score += float(uncovered[i][j])
							if not ok:
								break
						if not ok:
							continue
						var area := (float(U[i1 + 1]) - float(U[i0])) * (float(V[j1 + 1]) - float(V[j0]))
						if score > best_score + 1e-6 or (absf(score - best_score) <= 1e-6 and area > best_area + 1e-6 and score > 0.0):
							best_score = score
							best_area = area
							best = [i0, i1, j0, j1]
		if best.is_empty() or best_score < MIN_PIECE_M2:
			break
		for i in range(best[0], best[1] + 1):
			for j in range(best[2], best[3] + 1):
				left -= float(uncovered[i][j])
				uncovered[i][j] = 0.0
		rects.append([float(U[best[0]]), float(U[best[1] + 1]), float(V[best[2]]), float(V[best[3] + 1])])
	if rects.size() < 2:
		return []
	var eave := float(opts.get("eave_m", 0.3))
	var pitch := float(opts.get("pitch_deg", roof.get("angle_deg", 28.0)))
	var hip := shape in ["hipped", "round", "mansard", "pyramidal"]
	var out: Array = []
	for k in rects.size():
		var r: Array = rects[k]
		var hu := float(r[1]) - float(r[0])
		var hv := float(r[3]) - float(r[2])
		var uc := (float(r[0]) + float(r[1])) * 0.5
		var vc := (float(r[2]) + float(r[3])) * 0.5
		var a: Vector2
		var b: Vector2
		var w: float
		var rd: Vector2
		if hu >= hv:
			w = hv * 0.5
			rd = d
			a = d * float(r[0]) + n * vc
			b = d * float(r[1]) + n * vc
		else:
			w = hu * 0.5
			rd = n
			a = d * uc + n * float(r[2])
			b = d * uc + n * float(r[3])
		var ends := "hip" if hip else "gable"
		if hip:
			var len := (b - a).length() - 2.0 * w
			if shape == "pyramidal" or len <= MIN_RIDGE_M:
				var mid := (a + b) * 0.5
				a = mid - rd * (MIN_RIDGE_M * 0.5)
				b = mid + rd * (MIN_RIDGE_M * 0.5)
			else:
				a += rd * w
				b -= rd * w
		var piece := defaults()
		piece["id"] = "rp%d" % (k + 1)
		piece["a"] = [a.x, a.y]
		piece["b"] = [b.x, b.y]
		piece["w"] = [w, w]
		piece["pitch"] = [pitch, pitch]
		piece["ends"] = [ends, ends]
		piece["eave_m"] = eave
		piece["kind"] = "main" if k == 0 else "wing"
		piece["auto"] = true
		out.append(piece)
	if not hip:
		_trim_joins(out)
	return normalize(out)


## A wing that meets a wider-or-equal piece at a right angle ends its ridge on
## that piece's ridge (a join), so the two ridges meet in a valley.
static func _trim_joins(ps: Array) -> void:
	for bi in range(1, ps.size()):
		var B: Dictionary = ps[bi]
		var ba := Vector2(B["a"][0], B["a"][1])
		var bb := Vector2(B["b"][0], B["b"][1])
		var bd := (bb - ba)
		var blen := bd.length()
		if blen < 1e-6:
			continue
		bd /= blen
		for ai in bi:
			var A: Dictionary = ps[ai]
			var aa := Vector2(A["a"][0], A["a"][1])
			var ab := Vector2(A["b"][0], A["b"][1])
			var ad := ab - aa
			var alen := ad.length()
			if alen < 1e-6:
				continue
			ad /= alen
			if absf(ad.dot(bd)) > 0.1:
				continue
			var wa := float(A["w"][0])
			if float(B["w"][0]) > wa + 0.01:
				continue
			# where B's ridge line meets A's ridge line
			var na := Vector2(-ad.y, ad.x)
			if absf(bd.dot(na)) < 1e-9:
				continue
			var tb := (aa - ba).dot(na) / bd.dot(na)
			var x := ba + bd * tb
			var ta := (x - aa).dot(ad)
			if ta < -0.01 or ta > alen + 0.01:
				continue
			var da := absf(tb)
			var db := absf(blen - tb)
			var near_a := da <= wa + 0.01
			var near_b := db <= wa + 0.01
			if near_a == near_b or tb < -wa or tb > blen + wa:
				continue
			if near_a:
				B["a"] = [x.x, x.y]
				(B["ends"] as Array)[0] = "join"
			else:
				B["b"] = [x.x, x.y]
				(B["ends"] as Array)[1] = "join"
			break


# --- checks ------------------------------------------------------------------------

## Plain-word problems with a roof: [{level, text, ids}].
static func check(pieces: Array, footprint: PackedVector2Array) -> Array:
	var out: Array = []
	var pcs := normalize(pieces)
	if pcs.is_empty() or footprint.size() < 3:
		return out
	var m := model(pcs, {-1: 0.0})
	var pts: Array = []
	for i in footprint.size():
		var a := footprint[i]
		var b := footprint[(i + 1) % footprint.size()]
		pts.append(a)
		pts.append((a + b) * 0.5)
	var bad := 0
	for p: Vector2 in pts:
		if not is_covered(m, p):
			bad += 1
	if bad > 0:
		out.append({"level": "warn", "ids": [],
			"text": "Part of the house has no roof piece over it. \"Fit to the wings\" lays them out again."})
	var grown := _expanded(_ccw(footprint), 2.0)
	var stray: Array = []
	for pm: Dictionary in m["pieces"]:
		if str(pm["kind"]) == "porch":
			continue        # a porch roof stands out from the wall by design
		var g: Dictionary = pm["g"]
		var inside_any := false
		for q: Vector2 in [g["a"], g["b"], ((g["a"] as Vector2) + (g["b"] as Vector2)) * 0.5]:
			if Geometry2D.is_point_in_polygon(q, grown):
				inside_any = true
		if not inside_any:
			stray.append(str(pm["id"]))
	if not stray.is_empty():
		out.append({"level": "warn", "ids": stray,
			"text": "A roof piece stands away from the house."})
	return out
