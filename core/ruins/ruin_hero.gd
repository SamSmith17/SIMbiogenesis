class_name RuinHero
extends RefCounted

## Ruins and reclamation, Phase 5 (F-045): the "hero" ruins. The merged street
## is a shell the wall and roof shaders cut holes in; they cannot draw what
## stands INSIDE a hole. A few mapped houses nearest the site centre get that as
## real geometry: floor slabs where the roof and the storeys have fallen in,
## columns and rebar, fallen beams, rubble, plants on the open floors and
## creepers up the walls.
##
## Pure and static (no Node, no Mesh, no autoload): `build` returns plain
## arrays, so it runs on a worker thread; RuinHeroRuntime makes the meshes.
## LOOK ONLY: nothing in the simulation reads any of it, and nothing is saved
## (it is derived from the ruin records and the map's buildings).
##
## The first half is the GDScript mirror of the shader's collapse pattern
## (core/ruins/ruin_look.gdshaderinc: rl_hash, rl_fall, rl_fall_edge,
## rl_wall_low, rl_wall_top). Edit both; the selftest reads the shader's
## constants as text and pins five points.

const STRUCT_ROOT := "RuinHeroes"
const PLANT_ROOT := "RuinHeroPlants"

# --- mirrored constants (RLK_* in ruin_look.gdshaderinc) ---
const FALL_FROM := -0.1
const FALL_GAIN := 1.25
const FALL_M := 30.0
const WALL_OPEN_EDGE := -0.06   ## a wall only breaks where the roof over it is this far gone

# --- selection ---
const MIN_AREA_M2 := 16.0       ## BuildingBuilder.MIN_FOOTPRINT_AREA_M2: smaller is not on the street

# --- the build ---
const STOREY_M := 2.9
const BAND := 0.12              ## floors are built this far under an intact roof edge (seen at a slant)
const CELLS_MAX := 380          ## slab cells a hero, all levels together
const COLUMNS_MAX := 18
const REBAR_MAX := 70
const MOUNDS_MAX := 26
const CHUNKS_MAX := 44
const BEAMS_MAX := 14
const PLANT_TRIS_MAX := 2600
const VINE_PLANTS_MAX := 4
const VINE_CROP := "hops"       ## a bine with side arms: reads as a wild creeper; never a crop here
const VINE_DETAIL := 0.4
const VINE_MIN_H := 1.4
const VINE_MAX_H := 5.5
const VINE_SPACING_M := 2.4

const C_CONCRETE := Color(0.46, 0.45, 0.43)
const C_PLANK := Color(0.34, 0.26, 0.18)
const C_DIRT := Color(0.24, 0.21, 0.17)
const C_REBAR := Color(0.33, 0.17, 0.10)
const C_MOSS := Color(0.16, 0.24, 0.08)
const C_LEAF_A := Color(0.13, 0.30, 0.07)
const C_LEAF_B := Color(0.26, 0.42, 0.10)
const C_DEAD := Color(0.36, 0.30, 0.20)
const C_STEM := Color(0.25, 0.19, 0.12)


# =========================================================== the mirror ====

static func _fr(x: float) -> float:
	return x - floorf(x)


## rl_hash: Hoskins' hash, no sine.
static func hash2(cx: float, cy: float) -> float:
	var qx := _fr(cx * 0.1031)
	var qy := _fr(cy * 0.1031)
	var qz := _fr(cx * 0.1031)
	var d := qx * (qy + 33.33) + qy * (qz + 33.33) + qz * (qx + 33.33)
	qx += d
	qy += d
	qz += d
	return _fr((qx + qy) * qz)


## rl_fall: where a house has fallen in, about 0 (first to go) to 1 (last), at a
## WORLD position.
static func fall(xz: Vector2, seed: float) -> float:
	var d := (Vector2(_fr(seed * 7.31) - 0.5, _fr(seed * 3.77) - 0.5) + Vector2(0.001, 0.001)).normalized()
	var along := xz.dot(d)
	var across := xz.dot(Vector2(-d.y, d.x))
	return absf(_fr(along / (2.0 * FALL_M) + seed * 5.0) * 2.0 - 1.0) \
		+ (absf(_fr(across / 4.3 + seed * 3.0) * 2.0 - 1.0) - 0.5) * 0.06 \
		+ (absf(_fr((along * 0.6 + across) / 1.7) * 2.0 - 1.0) - 0.5) * 0.025


## rl_fall_edge: below 0 the roof is gone.
static func fall_edge(f: float, roof_loss: float) -> float:
	return 1.0 if roof_loss < 0.002 else f - (FALL_FROM + FALL_GAIN * roof_loss)


## How deep into the hole a spot is: 0 at its edge, 1 where the house fell first.
static func depth(edge: float, roof_loss: float) -> float:
	return clampf(-edge / maxf(FALL_GAIN * roof_loss, 0.001), 0.0, 1.0)


## rl_wall_low: no wall is broken below this height above its base.
static func wall_low(eave: float, wall_loss: float) -> float:
	if wall_loss < 0.002:
		return 1000.0
	return (eave + 3.0) * (1.0 - wall_loss * 1.98) - 2.6 * minf(1.0, wall_loss * 6.0)


## The look's noise (RuinModel.noise_image, RGBA8, repeating, bilinear) at a uv:
## (r, g) as 0..1.
static func noise_rg(noise: PackedByteArray, u: float, v: float) -> Vector2:
	var n := RuinModel.NOISE_PX
	if noise.size() < n * n * 4:
		return Vector2(0.5, 0.5)
	var x := _fr(u) * float(n) - 0.5
	var y := _fr(v) * float(n) - 0.5
	var x0 := int(floorf(x))
	var y0 := int(floorf(y))
	var tx := x - float(x0)
	var ty := y - float(y0)
	var xa := posmod(x0, n)
	var xb := posmod(x0 + 1, n)
	var ya := posmod(y0, n)
	var yb := posmod(y0 + 1, n)
	var out := Vector2.ZERO
	for ch in 2:
		var a := float(noise[(ya * n + xa) * 4 + ch])
		var b := float(noise[(ya * n + xb) * 4 + ch])
		var c := float(noise[(yb * n + xa) * 4 + ch])
		var d := float(noise[(yb * n + xb) * 4 + ch])
		out[ch] = lerpf(lerpf(a, b, tx), lerpf(c, d, tx), ty) / 255.0
	return out


## rl_wall_top: the height above its base a facade is broken down to, 1000 =
## whole. `u` = metres along the facade from its first corner, `smat` the shader's
## material (RuinModel.wall_mat), `tier` the quality tier (ruin_look.z).
static func wall_top(noise: PackedByteArray, f: float, u: float, eave: float, seed: float,
		smat: int, roof_loss: float, wall_loss: float, tier: int) -> float:
	if wall_loss < 0.002 or fall_edge(f, roof_loss) > WALL_OPEN_EDGE:
		return 1000.0
	var ref := eave + 3.0
	var deep := wall_loss * ref * (0.3 + 1.3 * clampf(0.75 - f, 0.0, 1.0))
	var amt := minf(1.0, wall_loss * 6.0)
	var tj := noise_rg(noise, u / 9.0, seed * 5.3)
	var bite := (tj.x - 0.5) * 2.4 + (tj.y - 0.5) * 1.0
	var jag := 0.0
	if smat == 0 or smat == 3:
		var sp := hash2(floorf(u / 0.14), seed * 91.0)
		jag = sp * sp * 0.55
	else:
		jag = floorf(hash2(floorf(u / 0.47), seed * 91.0) * 3.0) * 0.15
		bite = floorf(bite / 0.3) * 0.3
	return ref - deep - (bite * amt + jag * amt * float(tier) * 0.5)


## What the wall shader draws at (u, v): false = cut away.
static func wall_drawn(noise: PackedByteArray, world_xz: Vector2, u: float, v: float, eave: float,
		seed: float, smat: int, roof_loss: float, wall_loss: float, tier: int) -> bool:
	if roof_loss <= 0.002:
		return true
	if v <= wall_low(eave, wall_loss):
		return true
	return v <= wall_top(noise, fall(world_xz, seed), u, eave, seed, smat, roof_loss, wall_loss, tier)


# ============================================================ selection ====

static func _area(pts: PackedVector2Array) -> float:
	var a := 0.0
	var j := pts.size() - 1
	for i in pts.size():
		a += (pts[j].x + pts[i].x) * (pts[j].y - pts[i].y)
		j = i
	return absf(a) * 0.5


## The `n` mapped houses nearest `centre` (the site marker), nearest first; ties
## by tag, so the set is the same on every run. `skip` = {building idx: anything}
## (houses a placed prop replaced, and styled ones: they are not on the street).
## `half_m` > 0 = only houses the street draws (inside the hi-res square).
## Each: {i (position in `houses`), idx, tag, c (centroid), d2}.
static func pick(houses: Array, centre: Vector2, n: int, skip: Dictionary = {}, half_m: float = 0.0) -> Array:
	return nearest(candidates(houses, skip, half_m), centre, n)


## Every house that could be a hero: {i, idx, tag, c}. Kept by the runtime while
## the street stands, so a moved marker only measures distances again.
static func candidates(houses: Array, skip: Dictionary = {}, half_m: float = 0.0) -> Array:
	var out: Array = []
	for i in houses.size():
		var cd := candidate_of(houses[i], i, skip, half_m)
		if not cd.is_empty():
			out.append(cd)
	return out


## One house as a candidate, or {} (too small for the street, left out of it,
## outside the square the street is drawn in).
static func candidate_of(house: Variant, i: int, skip: Dictionary, half_m: float) -> Dictionary:
	if not (house is Dictionary):
		return {}
	var b: Dictionary = house
	var idx := int(b.get("idx", -1))
	if skip.has(idx):
		return {}
	var pv: Variant = b.get("points", PackedVector2Array())
	if not (pv is PackedVector2Array):
		return {}
	var pts: PackedVector2Array = pv
	if pts.size() < 3 or _area(pts) < MIN_AREA_M2:
		return {}
	var c := BuildingBuilder.poly_centroid(pts)
	if half_m > 0.0 and (absf(c.x) > half_m or absf(c.y) > half_m):
		return {}
	return {"i": i, "idx": idx, "tag": BuildingBuilder.tag_at(c), "c": c}


static func centres_of(cands: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(cands.size())
	for i in cands.size():
		out[i] = (cands[i] as Dictionary)["c"]
	return out


## The `n` candidates nearest `centre`, nearest first, ties by tag (copies, each
## with d2). `centres` = centres_of(cands), when the caller keeps it.
static func nearest(cands: Array, centre: Vector2, n: int, centres: PackedVector2Array = PackedVector2Array()) -> Array:
	var out: Array = []
	if n <= 0:
		return out
	if centres.size() != cands.size():
		centres = centres_of(cands)
	var worst := INF
	for k in centres.size():
		var d2 := centres[k].distance_squared_to(centre)
		if d2 > worst:
			continue
		var cd: Dictionary = cands[k]
		if out.size() >= n and d2 == worst and str(cd["tag"]) >= str((out[out.size() - 1] as Dictionary)["tag"]):
			continue
		var e := cd.duplicate()
		e["d2"] = d2
		var at := out.size()
		while at > 0:
			var prev: Dictionary = out[at - 1]
			if float(prev["d2"]) < d2 or (float(prev["d2"]) == d2 and str(prev["tag"]) <= str(e["tag"])):
				break
			at -= 1
		out.insert(at, e)
		if out.size() > n:
			out.resize(n)
		if out.size() >= n:
			worst = float((out[out.size() - 1] as Dictionary)["d2"])
	return out


## What decides the pick, as text: it is made again only when this moves.
## `street_sig` = the loader's own signature of the merged street (it moves when
## a house is styled, replaced or its ruin record is baked in).
static func pick_sig(centre: Vector2, n: int, street_sig: String, count: int) -> String:
	return "%d|%d|%d|%d|%s" % [roundi(centre.x), roundi(centre.y), n, count, street_sig]


## What one hero's geometry depends on (its place and shape are in `shape_key`).
## Losses in steps of 0.02, plants in steps of 0.1: a moving year rebuilds a hero
## only when its holes really move.
static func cond_key(c: Dictionary) -> String:
	return "%d|%d|%d|%d|%d" % [roundi(float(c.get("roof_loss", 0.0)) * 50.0),
		roundi(float(c.get("wall_loss", 0.0)) * 50.0), roundi(float(c.get("vine", 0.0)) * 10.0),
		roundi(float(c.get("verd", 0.5)) * 4.0), int(c.get("tier", 2))]


## Is there anything to add to this house? (A whole roof and no plants: no.)
static func wanted(c: Dictionary) -> bool:
	return float(c.get("roof_loss", 0.0)) > 0.01 or float(c.get("vine", 0.0)) > 0.04


## One house's facts for `build`, from BuildingBuilder's own resolved params (the
## ones the street was built from), its seat height and its condition
## (RuinModel.channels + verd + tier).
static func describe(tag: String, params: Dictionary, base_y: float, cond: Dictionary) -> Dictionary:
	var poly: PackedVector2Array = params["poly"]
	var height := float(params["height_m"])
	var roof: Dictionary = params["roof"]
	var wall_h := BuildingBuilder._wall_height_m(height, roof, poly)
	var frame := BuildingBuilder._roof_frame(poly, roof, base_y, wall_h, height)
	var flat := frame.is_empty()
	var colors: Dictionary = params.get("colors", {})
	var wall_col: Color = colors.get("wall", Color(0.74, 0.71, 0.67))
	return {
		"tag": tag, "poly": poly, "base_y": base_y,
		"eave": height if flat else wall_h, "top": height, "flat": flat,
		"seed": float(params.get("wall_seed", 0.0)),
		"smat": RuinModel.wall_mat(int(params.get("wall_mode", 0))),
		"wall_col": Color(wall_col.r, wall_col.g, wall_col.b),
		"roof_loss": float(cond.get("roof_loss", 0.0)), "wall_loss": float(cond.get("wall_loss", 0.0)),
		"vine": float(cond.get("vine", 0.0)), "verd": float(cond.get("verd", 0.5)),
		"tier": int(cond.get("tier", 2)),
	}


static func shape_key(h: Dictionary) -> String:
	var poly: PackedVector2Array = h["poly"]
	return "%s|%d|%d|%.2f|%.2f|%d|%d|%.3f" % [str(h["tag"]), poly.size(), hash(poly), float(h["base_y"]),
		float(h["eave"]), int(h["flat"]), int(h["smat"]), float(h["seed"])]


# ============================================================== buffers ====

## Triangles as plain arrays. Every triangle is wound clockwise seen from the
## side its normal points to (Godot's front face).
class Buf:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var c := PackedColorArray()
	var uv := PackedVector2Array()
	var with_uv := false

	func tris() -> int:
		return v.size() / 3

	## One triangle facing `hint`.
	func tri(a: Vector3, b: Vector3, cc: Vector3, col: Color, hint: Vector3,
			ua: Vector2 = Vector2.ZERO, ub: Vector2 = Vector2.ZERO, uc: Vector2 = Vector2.ZERO) -> void:
		var nn := (b - a).cross(cc - a)
		if nn.length_squared() < 1e-14:
			return
		nn = nn.normalized()
		if nn.dot(hint) > 0.0:
			v.append(a); v.append(cc); v.append(b)
			if with_uv:
				uv.append(ua); uv.append(uc); uv.append(ub)
		else:
			nn = -nn
			v.append(a); v.append(b); v.append(cc)
			if with_uv:
				uv.append(ua); uv.append(ub); uv.append(uc)
		for k in 3:
			n.append(nn)
			c.append(col)

	func quad(a: Vector3, b: Vector3, cc: Vector3, d: Vector3, col: Color, hint: Vector3) -> void:
		tri(a, b, cc, col, hint)
		tri(a, cc, d, col, hint)

	## A box from a centre, three half-axis vectors.
	func box(o: Vector3, ax: Vector3, ay: Vector3, az: Vector3, col: Color, bottom: bool = true) -> void:
		var p := [o - ax - ay - az, o + ax - ay - az, o + ax - ay + az, o - ax - ay + az,
			o - ax + ay - az, o + ax + ay - az, o + ax + ay + az, o - ax + ay + az]
		quad(p[4], p[5], p[6], p[7], col, ay)
		if bottom:
			quad(p[0], p[1], p[2], p[3], col * 0.6, -ay)
		quad(p[0], p[1], p[5], p[4], col * 0.82, -az)
		quad(p[3], p[2], p[6], p[7], col * 0.82, az)
		quad(p[0], p[3], p[7], p[4], col * 0.72, -ax)
		quad(p[1], p[2], p[6], p[5], col * 0.72, ax)

	## A thin three-sided rod (rebar, a stalk).
	func rod(a: Vector3, b: Vector3, r: float, col: Color) -> void:
		var d := b - a
		if d.length_squared() < 1e-8:
			return
		var s := d.cross(Vector3.UP)
		if s.length_squared() < 1e-6:
			s = d.cross(Vector3.RIGHT)
		s = s.normalized() * r
		var t := d.normalized().cross(s)
		var o := [s, -s * 0.5 + t * 0.866, -s * 0.5 - t * 0.866]
		for i in 3:
			var p0: Vector3 = o[i]
			var p1: Vector3 = o[(i + 1) % 3]
			var out := (p0 + p1)
			quad(a + p0, a + p1, b + p1, b + p0, col, out)

	func arrays() -> Dictionary:
		var d := {"v": v, "n": n, "c": c}
		if with_uv:
			d["uv"] = uv
		return d


static func _h(a: int, b: int, c: int) -> float:
	return float(hash(Vector3i(a, b, c)) % 100003) / 100003.0


static func _shade(col: Color, k: float) -> Color:
	return Color(col.r * k, col.g * k, col.b * k)


static func _mixc(a: Color, b: Color, t: float) -> Color:
	return Color(lerpf(a.r, b.r, t), lerpf(a.g, b.g, t), lerpf(a.b, b.b, t))


# ================================================================ build ====

## Everything one hero adds, in ITS frame: the origin is (centroid x, the
## house's seat height, centroid z), axes the world's.
##   h      describe()'s dictionary
##   noise  RuinModel.noise_image().get_data()
## -> {origin: Vector3, struct: {v, n, c}, plants: {v, n, c, uv (sway 0..1, seed)},
##     vines: [{xf, length_m, height_m, spacing_m, seed}], open: [Vector3 world spots on
##     open floors], stats {levels, cells, columns, rebar, mounds, plants, ...}}
static func build(h: Dictionary, noise: PackedByteArray) -> Dictionary:
	var poly: PackedVector2Array = h["poly"]
	var cen := BuildingBuilder.poly_centroid(poly)
	var origin := Vector3(cen.x, float(h["base_y"]), cen.y)
	var sb := Buf.new()
	var pb := Buf.new()
	pb.with_uv = true
	var out := {"origin": origin, "struct": sb.arrays(), "plants": pb.arrays(), "vines": [], "open": [],
		"stats": {"levels": 0, "cells": 0, "columns": 0, "rebar": 0, "mounds": 0, "chunks": 0, "beams": 0,
			"plants": 0, "struct_tris": 0, "plant_tris": 0}}
	if poly.size() < 3:
		return out
	var seed := float(h["seed"])
	var eave := maxf(float(h["eave"]), 1.0)
	var roof_loss := float(h["roof_loss"])
	var wall_loss := float(h["wall_loss"])
	var smat := int(h["smat"])
	var tier := int(h["tier"])
	var green := clampf(float(h["vine"]), 0.0, 1.0)
	var verd := float(h["verd"])
	var dead := verd < 0.12
	var hard := smat == RuinModel.Mat.MASONRY or smat == RuinModel.Mat.STUCCO
	var wall_col: Color = h["wall_col"]
	var si := int(roundf(seed * 1024.0)) + 17
	var stats: Dictionary = out["stats"]
	var rebar_n := 0

	# ---- floors -------------------------------------------------------
	var storeys := clampi(roundi(eave / STOREY_M), 1, 12)
	var sh := eave / float(storeys)
	var levels: Array = [0.06]
	for k in range(1, storeys):
		levels.append(sh * float(k))
	if not bool(h["flat"]):
		levels.append(eave - 0.05)
	var nl := levels.size()
	stats["levels"] = nl
	var bb := Rect2(poly[0], Vector2.ZERO)
	for q in poly:
		bb = bb.expand(q)
	var area := _area(poly)
	var inner := poly
	var ins := Geometry2D.offset_polygon(poly, -0.14)
	var best := 0.0
	for ip: PackedVector2Array in ins:
		var ia := _area(ip)
		if ia > best:
			best = ia
			inner = ip
	var g := clampf(sqrt(area / 150.0), 1.2, 4.5)
	var nx := 0
	var nz := 0
	var cells: Array = []        # per cell: {i, j, e, t, full, on: PackedByteArray per level}
	var index := {}
	for attempt in 4:
		nx = maxi(1, ceili(bb.size.x / g))
		nz = maxi(1, ceili(bb.size.y / g))
		cells.clear()
		index.clear()
		var total := 0
		if roof_loss > 0.01:
			for j in nz:
				for i in nx:
					var c0 := bb.position + Vector2(float(i) * g, float(j) * g)
					var mid := c0 + Vector2(g, g) * 0.5
					var e := fall_edge(fall(mid, seed), roof_loss)
					if e > BAND:
						continue
					var inside := 0
					for cq: Vector2 in [c0, c0 + Vector2(g, 0), c0 + Vector2(g, g), c0 + Vector2(0, g)]:
						if Geometry2D.is_point_in_polygon(cq, inner):
							inside += 1
					if inside == 0 and not Geometry2D.is_point_in_polygon(mid, inner):
						continue
					var t := depth(e, roof_loss)
					var on := PackedByteArray()
					on.resize(nl)
					for k in nl:
						# The ground stays; each floor above has fallen in further than the one under it.
						var reach := 1.0 if k == 0 else 0.16 + 0.7 * float(nl - 1 - k) / float(maxi(nl - 1, 1))
						on[k] = 1 if (e >= 0.0 or t <= reach) else 0
						total += int(on[k])
					index[Vector2i(i, j)] = cells.size()
					cells.append({"i": i, "j": j, "e": e, "t": t, "full": inside == 4, "on": on, "c0": c0})
		if total <= CELLS_MAX:
			break
		g *= 1.3
	stats["cells"] = cells.size()
	var slab_col := C_CONCRETE if hard else C_PLANK
	var thick := 0.22 if hard else 0.16
	var open_spots: Array = []     # {p: Vector3 local, k, t, edge: bool}
	var edge_spots: Array = []     # {p, out: Vector3, k}
	var corner_cache := {}
	for cell: Dictionary in cells:
		var ci := int(cell["i"])
		var cj := int(cell["j"])
		var c0: Vector2 = cell["c0"]
		var on: PackedByteArray = cell["on"]
		var e := float(cell["e"])
		var t := float(cell["t"])
		var ring := PackedVector2Array([c0, c0 + Vector2(g, 0), c0 + Vector2(g, g), c0 + Vector2(0, g)])
		var polys: Array = [ring]
		if not bool(cell["full"]):
			polys = Geometry2D.intersect_polygons(ring, inner)
		var top_k := -1
		for k in nl:
			if on[k] == 1:
				top_k = k
		for k in nl:
			if on[k] == 0:
				continue
			var y := float(levels[k])
			# A floor nearer the hole than its reach sags into it.
			var sag := 0.0
			if k > 0 and e < 0.0:
				sag = 0.34 * t * t + 0.1 * _h(ci * 7 + k, cj, si)
			var shade := 0.82 + 0.3 * _h(ci, cj * 5 + k, si + 3)
			var col := _shade(_mixc(slab_col, C_DIRT, 0.75) if k == 0 else slab_col, shade)
			var mossy := clampf(green * (1.2 if e < 0.0 else 0.3) * _h(ci + 31, cj + k, si), 0.0, 0.8)
			var top_col := _mixc(col, C_MOSS, mossy)
			for pv: Variant in polys:
				var pp: PackedVector2Array = pv
				if pp.size() < 3:
					continue
				var tri_i := PackedInt32Array([0, 1, 2, 0, 2, 3]) if pp.size() == 4 and bool(cell["full"]) \
					else Geometry2D.triangulate_polygon(pp)
				var p3 := PackedVector3Array()
				for q in pp:
					var jx := 0.0
					var jz := 0.0
					var dy := 0.0
					if bool(cell["full"]) and k > 0:
						var key := Vector3i(roundi((q.x - bb.position.x) / g), roundi((q.y - bb.position.y) / g), k)
						if not corner_cache.has(key):
							var ee := fall_edge(fall(q, seed), roof_loss)
							var tt := depth(ee, roof_loss)
							corner_cache[key] = Vector3((_h(key.x, key.y, si + 5) - 0.5) * 0.3 * g * minf(1.0, tt * 4.0),
								-(0.3 * tt + 0.12 * _h(key.x, key.y + k, si + 9)) if ee < 0.0 else 0.0,
								(_h(key.x, key.y, si + 6) - 0.5) * 0.3 * g * minf(1.0, tt * 4.0))
						var cv: Vector3 = corner_cache[key]
						if _all_full(index, cells, key.x, key.y):
							jx = cv.x
							jz = cv.z
						dy = cv.y
					p3.append(Vector3(q.x + jx - cen.x, y + dy, q.y + jz - cen.y))
				for ti in range(0, tri_i.size(), 3):
					sb.tri(p3[tri_i[ti]], p3[tri_i[ti + 1]], p3[tri_i[ti + 2]], top_col, Vector3.UP)
					if k > 0:
						var dn := Vector3(0.0, thick, 0.0)
						sb.tri(p3[tri_i[ti]] - dn, p3[tri_i[ti + 1]] - dn, p3[tri_i[ti + 2]] - dn, _shade(col, 0.42), Vector3.DOWN)
				# Edges toward a missing neighbour (in the hole): the broken edge of the slab.
				if k > 0 and bool(cell["full"]):
					var nb := [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]
					for s4 in 4:
						var nk: Vector2i = Vector2i(ci, cj) + (nb[s4] as Vector2i)
						if not index.has(nk):
							continue      # the wall's side, or under the whole roof: unseen
						var ncell: Dictionary = cells[int(index[nk])]
						if (ncell["on"] as PackedByteArray)[k] == 1:
							continue
						var a3 := p3[s4]
						var b3 := p3[(s4 + 1) % 4]
						var outv := Vector3(float((nb[s4] as Vector2i).x), 0.0, float((nb[s4] as Vector2i).y))
						var dn2 := Vector3(0.0, thick, 0.0)
						sb.quad(a3, b3, b3 - dn2, a3 - dn2, _shade(col, 0.6), outv)
						edge_spots.append({"p": (a3 + b3) * 0.5, "out": outv, "k": k, "len": a3.distance_to(b3)})
			var midl := c0 + Vector2(g, g) * 0.5
			if k == top_k and e < 0.0 and Geometry2D.is_point_in_polygon(midl, inner):
				open_spots.append({"p": Vector3(midl.x - cen.x, y - sag * 0.5, midl.y - cen.y), "k": k, "t": t,
					"i": ci, "j": cj})
				(out["open"] as Array).append(Vector3(midl.x, y, midl.y))

	# ---- rebar and beams off the broken slab edges ---------------------
	var beams := 0
	for es: Dictionary in edge_spots:
		var p: Vector3 = es["p"]
		var o: Vector3 = es["out"]
		var hi := int(roundf(p.x * 13.0))
		var hj := int(roundf(p.z * 13.0))
		var r := _h(hi, hj, si + int(es["k"]) * 11)
		if hard and r < 0.5 and rebar_n < REBAR_MAX:
			for q in 2:
				var side := o.cross(Vector3.UP) * (float(q) - 0.5) * float(es["len"]) * 0.5
				var a := p + side - Vector3(0.0, thick * 0.5, 0.0)
				var ln := 0.35 + 0.7 * _h(hi + q, hj, si + 21)
				sb.rod(a, a + o * ln + Vector3(0.0, -ln * (0.2 + 0.9 * _h(hi, hj + q, si + 23)), 0.0), 0.014, C_REBAR)
				rebar_n += 1
		elif r > 0.72 and beams < BEAMS_MAX and int(es["k"]) > 0:
			# A joist or a beam hanging from the edge down to the floor below.
			var drop := sh
			var a2 := p - Vector3(0.0, thick, 0.0)
			var b2 := p + o * (0.7 + 1.6 * _h(hi, hj, si + 31)) * minf(g, 2.5) - Vector3(0.0, drop * (0.75 + 0.2 * r), 0.0)
			var axis := b2 - a2
			var sx := axis.cross(Vector3.UP).normalized() * (0.11 if hard else 0.045)
			var sy := sx.cross(axis).normalized() * (0.13 if hard else 0.09)
			sb.box((a2 + b2) * 0.5, sx, sy, axis * 0.5, _shade(slab_col, 0.8))
			beams += 1
	stats["beams"] = beams

	# ---- columns standing in the hole ----------------------------------
	var cols := 0
	var cand: Array = []
	for cell: Dictionary in cells:
		if not bool(cell["full"]) or float(cell["e"]) >= -0.02:
			continue
		var ci2 := int(cell["i"])
		var cj2 := int(cell["j"])
		var every := 2 if g >= 2.0 else 3
		if ci2 % every != 0 or cj2 % every != 0:
			continue
		cand.append([_h(ci2, cj2, si + 41), cell])
	cand.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for ce: Array in cand:
		if cols >= COLUMNS_MAX:
			break
		var cell2: Dictionary = ce[1]
		var c0b: Vector2 = cell2["c0"]
		var on2: PackedByteArray = cell2["on"]
		var top_k2 := 0
		for k in nl:
			if on2[k] == 1:
				top_k2 = k
		var r2 := float(ce[0])
		var y_top := minf(float(levels[top_k2]) + sh * (0.35 + 0.9 * _h(int(cell2["i"]), int(cell2["j"]), si + 43)), eave)
		var px := c0b.x - cen.x
		var pz := c0b.y - cen.y
		var lean := Vector3((_h(int(cell2["i"]), 3, si + 45) - 0.5) * 0.08, 0.0, (_h(4, int(cell2["j"]), si + 46) - 0.5) * 0.08)
		if hard:
			var w := 0.17
			var mid3 := Vector3(px, y_top * 0.5, pz) + lean * y_top * 0.5
			sb.box(mid3, Vector3(w, 0, 0), Vector3(lean.x * y_top * 0.5, y_top * 0.5, lean.z * y_top * 0.5), Vector3(0, 0, w),
				_shade(C_CONCRETE, 0.8 + 0.25 * r2), false)
			var tp := Vector3(px, y_top, pz) + lean * y_top
			for q in 4:
				if rebar_n >= REBAR_MAX:
					break
				var off := Vector3((float(q % 2) - 0.5) * 0.2, 0.0, (float(q / 2) - 0.5) * 0.2)
				var ln2 := 0.3 + 0.75 * _h(int(cell2["i"]) + q, int(cell2["j"]), si + 47)
				sb.rod(tp + off, tp + off * (1.0 + 2.0 * _h(q, int(cell2["j"]), si + 48)) + Vector3(0.0, ln2, 0.0), 0.013, C_REBAR)
				rebar_n += 1
		else:
			var w2 := 0.055
			var mid4 := Vector3(px, y_top * 0.5, pz) + lean * y_top
			sb.box(mid4, Vector3(w2, 0, 0), Vector3(lean.x * y_top, y_top * 0.5, lean.z * y_top), Vector3(0, 0, w2 * 1.6),
				_shade(C_PLANK, 0.75 + 0.3 * r2), false)
		cols += 1
	stats["columns"] = cols

	# ---- the walls' broken tops: rebar or studs, grass, and where rubble fell out ---
	var n := poly.size()
	var foot_spots: Array = []      # {p: Vector3 local (outside the wall), drop: m of wall gone, dir: Vector3 along}
	var top_spots: Array = []       # {p, out}
	var facades: Array = []         # {i, len, min_top}
	for i in n:
		var a2d := poly[i]
		var b2d := poly[(i + 1) % n]
		var ln3 := a2d.distance_to(b2d)
		if ln3 < 1.5:
			continue
		var dir := (b2d - a2d) / ln3
		var nrm := Vector2(dir.y, -dir.x)
		if Geometry2D.is_point_in_polygon((a2d + b2d) * 0.5 + nrm * 0.25, poly):
			nrm = -nrm
		var min_top := eave
		var steps := maxi(2, int(ln3 / 0.9))
		var last_foot := -99.0
		for s in steps:
			var u := (float(s) + 0.5) * ln3 / float(steps)
			var wp := a2d + dir * u
			var topv := eave
			if roof_loss > 0.002 and wall_loss >= 0.002:
				topv = minf(eave, maxf(wall_top(noise, fall(wp, seed), u, eave, seed, smat, roof_loss, wall_loss, tier),
					maxf(wall_low(eave, wall_loss), 0.0)))
			min_top = minf(min_top, topv)
			if topv >= eave - 0.02:
				continue
			var base3 := Vector3(wp.x - cen.x - nrm.x * 0.1, topv, wp.y - cen.y - nrm.y * 0.1)
			var hs := _h(i * 131 + s, si, 51)
			if hard:
				if hs < 0.55 and rebar_n < REBAR_MAX:
					var up := 0.25 + 0.6 * _h(i * 131 + s, si, 52)
					sb.rod(base3 - Vector3(0, 0.1, 0), base3 + Vector3((hs - 0.3) * 0.5, up, (0.3 - hs) * 0.4), 0.013, C_REBAR)
					rebar_n += 1
			elif hs < 0.4 and rebar_n < REBAR_MAX:
				var up2 := 0.3 + 1.0 * _h(i * 131 + s, si, 53)
				sb.box(base3 + Vector3(0, up2 * 0.5 - 0.05, 0), Vector3(dir.x, 0, dir.y) * 0.022, Vector3((hs - 0.2) * 0.2, up2 * 0.5, 0),
					Vector3(nrm.x, 0, nrm.y) * 0.045, _shade(C_PLANK, 0.8), false)
				rebar_n += 1
			top_spots.append({"p": base3 + Vector3(nrm.x, 0, nrm.y) * 0.1, "out": Vector3(nrm.x, 0, nrm.y)})
			if u - last_foot > 2.6 and eave - topv > 0.6:
				last_foot = u
				foot_spots.append({"p": Vector3(wp.x - cen.x + nrm.x, 0.0, wp.y - cen.y + nrm.y),
					"out": Vector3(nrm.x, 0, nrm.y), "drop": eave - topv, "dir": Vector3(dir.x, 0, dir.y)})
		facades.append({"i": i, "len": ln3, "min_top": min_top, "a": a2d, "dir": dir, "nrm": nrm})
	stats["rebar"] = rebar_n

	# ---- rubble ---------------------------------------------------------
	var rub_col := _mixc(_mixc(wall_col, C_CONCRETE if hard else C_PLANK, 0.7), C_DIRT, 0.25 if hard else 0.4)
	rub_col = _mixc(rub_col, C_MOSS, 0.3 * clampf(float(h.get("verd", 0.5)), 0.0, 1.0))
	var mounds := 0
	var chunks := 0
	var mound_at: Array = []        # {p, r, h}
	var gcand: Array = []
	for cell: Dictionary in cells:
		if float(cell["t"]) > 0.12 and float(cell["e"]) < 0.0 and Geometry2D.is_point_in_polygon((cell["c0"] as Vector2) + Vector2(g, g) * 0.5, inner):
			gcand.append([_h(int(cell["i"]), int(cell["j"]), si + 61), cell])
	gcand.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var inside_max := mini(MOUNDS_MAX - 10, maxi(2, int(float(gcand.size()) * 0.4)))
	for ge: Array in gcand:
		if mounds >= inside_max:
			break
		var cell3: Dictionary = ge[1]
		var m2: Vector2 = (cell3["c0"] as Vector2) + Vector2(g, g) * (0.3 + 0.4 * float(ge[0]))
		var rr := g * (0.45 + 0.45 * _h(int(cell3["i"]), int(cell3["j"]), si + 62))
		var hh := (0.2 + 0.7 * float(cell3["t"])) * minf(1.0 + 0.22 * float(storeys), 2.6) * (0.6 + 0.6 * float(ge[0]))
		var mp := Vector3(m2.x - cen.x, 0.04, m2.y - cen.y)
		_mound(sb, mp, rr, rr, Vector3.RIGHT, hh, rub_col, si + mounds * 7)
		mound_at.append({"p": mp, "r": rr, "h": hh})
		mounds += 1
	for fs: Dictionary in foot_spots:
		if mounds >= MOUNDS_MAX:
			break
		var drop2 := float(fs["drop"])
		var hh2 := clampf(0.2 + drop2 * 0.11, 0.25, 1.3)
		var rr2 := clampf(0.55 + drop2 * 0.18, 0.6, 1.7)
		var fp: Vector3 = fs["p"]
		fp += (fs["out"] as Vector3) * (rr2 * 0.35 - 0.6)
		_mound(sb, fp, rr2 * 1.9, rr2, fs["dir"], hh2, rub_col, si + mounds * 7 + 3)
		mound_at.append({"p": fp, "r": rr2, "h": hh2})
		mounds += 1
	stats["mounds"] = mounds
	for mi in mound_at.size():
		var md: Dictionary = mound_at[mi]
		var per := 2 if mound_at.size() > 14 else 3
		for q in per:
			if chunks >= CHUNKS_MAX:
				break
			var ang := TAU * _h(mi, q, si + 71)
			var rad := float(md["r"]) * (0.25 + 0.75 * _h(mi, q, si + 72))
			var mp2: Vector3 = md["p"]
			var cp := mp2 + Vector3(cos(ang) * rad, float(md["h"]) * maxf(0.0, 1.0 - rad / float(md["r"])) * 0.8 + 0.08, sin(ang) * rad)
			var bs := Basis.from_euler(Vector3(TAU * _h(mi, q, si + 73), ang, 0.9 * (_h(mi, q, si + 74) - 0.5)))
			var plate := hard and q == 0
			var sz := Vector3(0.55 + 0.6 * _h(mi, q, si + 75), 0.09, 0.45 + 0.4 * _h(mi, q, si + 76)) if plate \
				else Vector3(0.14 + 0.22 * _h(mi, q, si + 75), 0.1 + 0.16 * _h(mi, q, si + 77), 0.12 + 0.2 * _h(mi, q, si + 76))
			if plate:
				bs = Basis.from_euler(Vector3(0.4 + 0.7 * _h(mi, q, si + 73), ang, 0.0))
				cp.y += 0.2
			sb.box(cp, bs.x * sz.x, bs.y * sz.y, bs.z * sz.z,
				_shade(_mixc(rub_col, C_CONCRETE if hard else C_PLANK, _h(mi, q, si + 78)), 0.7 + 0.4 * _h(mi, q, si + 79)))
			chunks += 1
	stats["chunks"] = chunks

	# ---- plants on the open floors, the rubble and the broken tops ------
	var plants := 0
	var pcand: Array = []
	for os: Dictionary in open_spots:
		pcand.append([_h(int(os["i"]) + 3, int(os["j"]) + int(os["k"]) * 5, si + 81), os["p"], int(os["k"]), 0])
	for ts: Dictionary in top_spots:
		var tp2: Vector3 = ts["p"]
		pcand.append([_h(int(roundf(tp2.x * 9.0)), int(roundf(tp2.z * 9.0)), si + 82), tp2, 1, 1, ts["out"]])
	for es: Dictionary in edge_spots:
		var ep: Vector3 = es["p"]
		pcand.append([_h(int(roundf(ep.x * 9.0)), int(roundf(ep.z * 9.0)), si + 83), ep, int(es["k"]), 2, es["out"]])
	for mi in mound_at.size():
		var md2: Dictionary = mound_at[mi]
		pcand.append([_h(mi, 5, si + 84), (md2["p"] as Vector3) + Vector3(0, float(md2["h"]) * 0.7, 0), 0, 0])
	pcand.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var share := 0.12 if dead else clampf(0.15 + green * 0.95, 0.0, 1.0)
	var want := int(ceilf(float(pcand.size()) * share))
	for pi in pcand.size():
		if pi >= want or pb.tris() >= PLANT_TRIS_MAX:
			break
		var pe: Array = pcand[pi]
		var pp3: Vector3 = pe[1]
		var kind := int(pe[3])
		var hi2 := int(roundf(pp3.x * 17.0)) + pi
		var hj2 := int(roundf(pp3.z * 17.0))
		var r3 := _h(hi2, hj2, si + 91)
		var size := 0.7 + 0.7 * _h(hi2, hj2, si + 92)
		if dead:
			_stalks(pb, pp3, size, hi2, hj2, si)
		elif kind == 2:
			if r3 < 0.6:
				_hanger(pb, pp3, pe[4], size * (0.8 + 1.6 * green), hi2, hj2, si)
			else:
				_tuft(pb, pp3, size, hi2, hj2, si, green)
		elif kind == 1:
			if r3 < 0.35:
				_hanger(pb, pp3, pe[4], size * (0.6 + 1.2 * green), hi2, hj2, si)
			else:
				_tuft(pb, pp3, size * 0.8, hi2, hj2, si, green)
		else:
			var lush := green * (1.15 if int(pe[2]) == 0 else 0.9)
			if r3 < 0.34:
				_tuft(pb, pp3, size, hi2, hj2, si, green)
			elif r3 < 0.62:
				_fern(pb, pp3, size * (0.7 + 0.6 * lush), hi2, hj2, si)
			elif r3 < 0.86 or lush < 0.45:
				_shrub(pb, pp3, size * (0.6 + 0.9 * lush), hi2, hj2, si, false)
			else:
				_shrub(pb, pp3, size * (1.4 + 1.6 * lush), hi2, hj2, si, true)
		plants += 1
	stats["plants"] = plants

	# ---- creepers up the longest walls ----------------------------------
	if green > 0.04 or (dead and roof_loss > 0.05):
		facades.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if float(a["len"]) != float(b["len"]):
				return float(a["len"]) > float(b["len"])
			return int(a["i"]) < int(b["i"]))
		var left := VINE_PLANTS_MAX
		for fi in mini(2, facades.size()):
			var fd: Dictionary = facades[fi]
			var hgt := minf(float(fd["min_top"]) - 0.15, VINE_MAX_H)
			if hgt < VINE_MIN_H or float(fd["len"]) < 3.0 or left <= 0:
				continue
			# A patch of creeper, not a thin line of it: two or three plants close
			# together somewhere along the wall.
			var sites := clampi(int((float(fd["len"]) - 0.6) / VINE_SPACING_M), 1, mini(left, 2))
			left -= sites
			var ln4 := minf(float(fd["len"]) - 0.6, float(sites) * VINE_SPACING_M)
			var slack := float(fd["len"]) - 0.6 - ln4
			var at := 0.3 + ln4 * 0.5 + slack * _h(int(fd["i"]), si, 141)
			var dir2: Vector2 = fd["dir"]
			var nr: Vector2 = fd["nrm"]
			var mid2: Vector2 = (fd["a"] as Vector2) + dir2 * at + nr * 0.05
			var zb := Vector3(nr.x, 0.0, nr.y)
			var xb := Vector3.UP.cross(zb)
			(out["vines"] as Array).append({
				"xf": Transform3D(Basis(xb, Vector3.UP, zb), Vector3(mid2.x - cen.x, 0.0, mid2.y - cen.y)),
				"length_m": ln4, "height_m": hgt, "spacing_m": ln4 / float(sites) - 0.01,
				"seed": si + fi * 101})
	stats["struct_tris"] = sb.tris()
	stats["plant_tris"] = pb.tris()
	out["struct"] = sb.arrays()
	out["plants"] = pb.arrays()
	return out


static func _all_full(index: Dictionary, cells: Array, ci: int, cj: int) -> bool:
	for d: Vector2i in [Vector2i(0, 0), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(-1, -1)]:
		var k := Vector2i(ci, cj) + d
		if not index.has(k) or not bool((cells[int(index[k])] as Dictionary)["full"]):
			return false
	return true


## A heap: an apex, a ring half way and a foot ring sunk under the ground (the
## ground outside a house is seldom level with its seat).
static func _mound(b: Buf, p: Vector3, rx: float, rz: float, along: Vector3, hgt: float, col: Color, s: int) -> void:
	var ax := along.normalized()
	var az := Vector3.UP.cross(ax)
	var sides := 7
	var top := p + Vector3((_h(s, 1, 5) - 0.5) * rx * 0.4, hgt, (_h(s, 2, 5) - 0.5) * rz * 0.4)
	var mid: Array = []
	var foot: Array = []
	for i in sides:
		var a := TAU * (float(i) + 0.4 * _h(s, i, 7)) / float(sides)
		var k := 0.8 + 0.4 * _h(s, i, 8)
		var d := ax * cos(a) * rx + az * sin(a) * rz
		mid.append(p + d * 0.62 * k + Vector3(0, hgt * (0.4 + 0.45 * _h(s, i, 9)), 0))
		foot.append(p + d * k - Vector3(0, 0.7, 0))
	for i in sides:
		var j := (i + 1) % sides
		var m0: Vector3 = mid[i]
		var m1: Vector3 = mid[j]
		var f0: Vector3 = foot[i]
		var f1: Vector3 = foot[j]
		var c1 := _shade(col, 0.7 + 0.3 * _h(s, i, 11))
		var c2 := _shade(col, 0.55 + 0.3 * _h(s, i, 12))
		var outw := (m0 + m1) * 0.5 - p
		outw.y = absf(outw.y) + 0.5
		b.tri(top, m0, m1, c1, outw)
		b.tri(m0, f0, f1, c2, outw)
		b.tri(m0, f1, m1, c2, outw)


# --------------------------------------------------------------- plants ---
# UV.x = how far a vertex sways (0 at the root), UV.y = a number per plant.

static func _leaf(b: Buf, p: Vector3, dir: Vector3, side: Vector3, ln: float, w: float, col: Color, sw: float, sd: float) -> void:
	var tip := p + dir * ln
	var m := p + dir * ln * 0.45
	var up := dir.cross(side)
	b.tri(p, m + side * w, tip, col, up, Vector2(sw * 0.6, sd), Vector2(sw, sd), Vector2(sw, sd))
	b.tri(p, tip, m - side * w, _shade(col, 0.86), up, Vector2(sw * 0.6, sd), Vector2(sw, sd), Vector2(sw, sd))


static func _tuft(b: Buf, p: Vector3, size: float, hi: int, hj: int, si: int, green: float) -> void:
	var sd := _h(hi, hj, si + 101)
	for q in 5:
		var a := TAU * (float(q) + _h(hi + q, hj, si + 102)) / 5.0
		var out := Vector3(cos(a), 0.0, sin(a))
		var hgt := size * (0.28 + 0.4 * _h(hi, hj + q, si + 103))
		var tip := p + out * hgt * 0.45 + Vector3(0, hgt, 0)
		var s := Vector3(-out.z, 0.0, out.x) * 0.03 * size
		var col := _mixc(_mixc(C_LEAF_A, C_LEAF_B, _h(hi + q, hj, si + 104)), Color(0.5, 0.45, 0.2), 0.45 * (1.0 - green))
		b.tri(p + s, p - s, tip, col, out + Vector3.UP, Vector2(0, sd), Vector2(0, sd), Vector2(1, sd))


static func _stalks(b: Buf, p: Vector3, size: float, hi: int, hj: int, si: int) -> void:
	var sd := _h(hi, hj, si + 101)
	for q in 3:
		var a := TAU * _h(hi + q, hj, si + 102)
		var out := Vector3(cos(a), 0.0, sin(a))
		var hgt := size * (0.3 + 0.5 * _h(hi, hj + q, si + 103))
		var tip := p + out * hgt * 0.5 + Vector3(0, hgt, 0)
		var s := Vector3(-out.z, 0.0, out.x) * 0.012
		b.tri(p + s, p - s, tip, _shade(C_DEAD, 0.7 + 0.5 * _h(hi + q, hj, si + 104)), out + Vector3.UP,
			Vector2(0, sd), Vector2(0, sd), Vector2(0.6, sd))


static func _fern(b: Buf, p: Vector3, size: float, hi: int, hj: int, si: int) -> void:
	var sd := _h(hi, hj, si + 111)
	var fronds := 6
	for q in fronds:
		var a := TAU * (float(q) + 0.6 * _h(hi + q, hj, si + 112)) / float(fronds)
		var out := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-out.z, 0.0, out.x)
		var ln := size * (0.55 + 0.35 * _h(hi, hj + q, si + 113))
		var col := _mixc(C_LEAF_A, C_LEAF_B, 0.3 + 0.6 * _h(hi + q, hj, si + 114))
		var prev := p
		var prev_w := 0.02
		for s in 3:
			var t := float(s + 1) / 3.0
			var pt := p + out * ln * t + Vector3(0, ln * (0.75 * t - 0.62 * t * t), 0)
			var w := ln * 0.2 * (1.0 - t) * (1.3 if s == 0 else 1.0) + 0.004
			var upn := side.cross(pt - prev)
			b.tri(prev + side * prev_w, prev - side * prev_w, pt + side * w, col, upn,
				Vector2(t * 0.6, sd), Vector2(t * 0.6, sd), Vector2(t, sd))
			b.tri(prev - side * prev_w, pt - side * w, pt + side * w, _shade(col, 0.88), upn,
				Vector2(t * 0.6, sd), Vector2(t, sd), Vector2(t, sd))
			prev = pt
			prev_w = w


static func _shrub(b: Buf, p: Vector3, size: float, hi: int, hj: int, si: int, tree: bool) -> void:
	var sd := _h(hi, hj, si + 121)
	var stems := 1 if tree else 3
	var leaves := 15 if tree else 4
	for q in stems:
		var a := TAU * _h(hi + q, hj, si + 122)
		var lean := Vector3(cos(a), 0.0, sin(a)) * (0.12 if tree else 0.45)
		var hgt := size * (1.0 if tree else 0.55 + 0.3 * _h(hi, hj + q, si + 123))
		var top := p + lean * hgt + Vector3(0, hgt, 0)
		var r := 0.03 * size if tree else 0.012
		var sdir := Vector3(-lean.z, 0.0, lean.x).normalized() if lean.length_squared() > 1e-6 else Vector3.RIGHT
		b.tri(p + sdir * r, p - sdir * r, top, C_STEM, lean + Vector3(0.2, 0.3, 0.1), Vector2(0, sd), Vector2(0, sd), Vector2(0.7, sd))
		b.tri(p + sdir.cross(Vector3.UP) * r, p - sdir.cross(Vector3.UP) * r, top, _shade(C_STEM, 0.8), sdir,
			Vector2(0, sd), Vector2(0, sd), Vector2(0.7, sd))
		for l in leaves:
			var t := 0.35 + 0.65 * _h(hi + l, hj + q, si + 124)
			var la := TAU * _h(hi + l * 3, hj + q, si + 125)
			var ld := Vector3(cos(la), 0.25 + 0.5 * _h(hi + l, hj, si + 126), sin(la)).normalized()
			var base := p + (top - p) * t
			if tree:
				base += Vector3(cos(la), 0.0, sin(la)) * size * 0.22 * (1.0 - t * 0.6) * _h(hi + l, hj + 9, si + 127)
			var lsz := (0.2 if tree else 0.16) * (0.7 + 0.6 * _h(hi + l, hj + q, si + 128)) * maxf(sqrt(size), 0.7)
			_leaf(b, base, ld, ld.cross(Vector3.UP).normalized(), lsz, lsz * 0.36,
				_mixc(C_LEAF_A, C_LEAF_B, _h(hi + l, hj + q, si + 129)), 0.5 + 0.5 * t, sd)


## A creeper hanging from an edge: a thin stem down, leaves along it.
static func _hanger(b: Buf, p: Vector3, out_v: Variant, size: float, hi: int, hj: int, si: int) -> void:
	var o: Vector3 = out_v if out_v is Vector3 else Vector3.FORWARD
	var sd := _h(hi, hj, si + 131)
	var ln := 0.7 + 1.1 * size
	var side := o.cross(Vector3.UP).normalized()
	var a := p + o * 0.06
	var segs := 3
	var prev := a
	for s in segs:
		var t := float(s + 1) / float(segs)
		var pt := a + o * 0.1 * t + Vector3(0, -ln * t, 0) + side * (_h(hi + s, hj, si + 132) - 0.5) * 0.25
		b.tri(prev + side * 0.012, prev - side * 0.012, pt, C_STEM, o, Vector2(t * 0.7, sd), Vector2(t * 0.7, sd), Vector2(t, sd))
		for l in 3:
			var la := (_h(hi + s * 3 + l, hj, si + 133) - 0.5) * 2.4
			var ld := (side * sin(la) + Vector3(0, -0.55, 0) + o * 0.35).normalized()
			var base := prev.lerp(pt, (float(l) + 0.5) / 3.0)
			var lsz := 0.13 + 0.09 * _h(hi + l, hj + s, si + 134)
			_leaf(b, base, ld, ld.cross(o).normalized(), lsz, lsz * 0.42,
				_mixc(C_LEAF_A, C_LEAF_B, _h(hi + l, hj + s, si + 135)), t, sd)
		prev = pt


# ---------------------------------------------------------------- vines ---

## The creepers of one hero as ONE set of arrays in the hero's frame (worker
## thread): VineGrower's wall-climbing form, no fruit, no flowers.
static func vine_arrays(specs: Array) -> Dictionary:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var c := PackedColorArray()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var cus := PackedFloat32Array()
	for sp: Dictionary in specs:
		var a := VineGrower.build_arrays({"crop": VINE_CROP, "form": "climb", "length_m": float(sp["length_m"]),
			"height_m": float(sp["height_m"]), "width_m": 0.0, "spacing_m": float(sp["spacing_m"]),
			"seed": int(sp["seed"])}, VINE_DETAIL)
		var xf: Transform3D = sp["xf"]
		var av: PackedVector3Array = a["v"]
		var an: PackedVector3Array = a["n"]
		var ac: PackedFloat32Array = a["cus"]
		for i in av.size():
			v.append(xf * av[i])
			n.append(xf.basis * an[i])
			var pv := xf * Vector3(ac[i * 4], ac[i * 4 + 1], ac[i * 4 + 2])
			cus.append(pv.x)
			cus.append(pv.y)
			cus.append(pv.z)
			cus.append(ac[i * 4 + 3])
		c.append_array(a["c"])
		uv.append_array(a["uv"])
		uv2.append_array(a["uv2"])
	return {"v": v, "n": n, "c": c, "uv": uv, "uv2": uv2, "cus": cus, "tris": v.size() / 3}


## The vine shader's parameters for a condition: how far up the wall the
## creeper has come, in leaf or dead. No rebuild as the years move.
##   -> {fixed_f, mature, sen_from, drop_at, autumn, alive}
static func vine_params(vine: float, verd: float, roof_loss: float) -> Dictionary:
	var dead := verd < 0.12
	var reach := clampf(vine * 1.15, 0.0, 1.0)
	if dead:
		# What grew before the place went bleak: bare stems part of the way up.
		reach = clampf(0.25 + roof_loss * 0.6, 0.0, 0.8)
	var f := 0.6
	# The shader's reach = smoothstep(f / mature).
	var g := clampf(reach, 0.02, 1.0)
	return {"fixed_f": f, "mature": f / g,
		"sen_from": 0.0 if dead else 0.9, "drop_at": 0.3 if dead else 0.99,
		"autumn": Color(0.33, 0.27, 0.19) if dead else Color(0.55, 0.5, 0.25), "alive": not dead}
