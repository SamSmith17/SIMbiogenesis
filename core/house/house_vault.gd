class_name HouseVault
extends RefCounted

## Vaulted (cathedral) ceilings that follow the roof (F-057 phase 10). Pure and
## autoload-free.
##
## A room on the top storey wears a `ceiling` key on its tag:
##   {kind: "flat" | "vaulted" | "tray", depth: 0.25, tray_h: 3.2, beams: false}
## A room with no key (or kind flat) is built exactly as before.
##
## The ceiling surface is the roof's underside: the roof model's height
## (RoofPieces, the max over the pieces) less `depth` (rafter and insulation),
## never lower than the flat ceiling (the walls' own top), and for a TRAY
## never higher than `tray_h` metres over the floor: the slopes rise, then the
## middle is flat. There is no attic floor over it: the flat ceiling is not
## built for that room, the walls above their flat top are built up to the
## slope (a gable wall to the ridge, a side wall stops at the eave), and the
## services' attic zone leaves it out.
##
## Triangles are cut along the roof's crease lines and at the two clamp levels,
## so every triangle lies in ONE plane and the ridge is a true crease. Each
## triangle's normal is written by hand (down, along its own plane).

const KINDS := ["flat", "vaulted", "tray"]
const DEPTH_DEFAULT := 0.25
const DEPTH_MIN := 0.05
const DEPTH_MAX := 0.6
const TRAY_DEFAULT_M := 3.2          ## the flat middle's height over the floor
const TRAY_MIN_M := 2.4
const TRAY_MAX_M := 8.0
const STEP_M := 0.3                  ## wall sampling along a face
const BEAM_W := 0.14
const BEAM_H := 0.28
const TIE_STEP_M := 1.2
const TIE_W := 0.10
const TIE_H := 0.20
const BEAM_COL := Color(0.45, 0.31, 0.19)
const LIGHT_MAX_H := 3.4             ## a room light hangs no higher than this over the floor


# --- the setting -----------------------------------------------------------------

## A room's (or tag's) ceiling choice, cleaned: {} for flat, else
## {kind, depth, tray_h, beams}.
static func setting(room: Dictionary) -> Dictionary:
	var c: Variant = room.get("ceiling")
	if not c is Dictionary:
		return {}
	var k := str((c as Dictionary).get("kind", "flat"))
	if not k in ["vaulted", "tray"]:
		return {}
	return {"kind": k,
		"depth": clampf(float((c as Dictionary).get("depth", DEPTH_DEFAULT)), DEPTH_MIN, DEPTH_MAX),
		"tray_h": clampf(float((c as Dictionary).get("tray_h", TRAY_DEFAULT_M)), TRAY_MIN_M, TRAY_MAX_M),
		"beams": bool((c as Dictionary).get("beams", false))}


## A tag value ready to store: the cleaned setting, or {} to go back to flat.
static func make(kind: String, depth: float = DEPTH_DEFAULT, tray_h: float = TRAY_DEFAULT_M,
		beams: bool = false) -> Dictionary:
	if not kind in ["vaulted", "tray"]:
		return {"kind": "flat"}
	return {"kind": kind, "depth": depth, "tray_h": tray_h, "beams": beams}


## True when any tag of the top storey asks for a vault (a cheap test: no rooms are made).
static func has_any(doc: Dictionary) -> bool:
	var n := HouseDoc.count(doc)
	if n < 1:
		return false
	for tg: Variant in HouseDoc.storey(doc, n - 1).get("tags", []):
		if tg is Dictionary and not setting(tg as Dictionary).is_empty():
			return true
	return false


## The rooms of the top storey that are vaulted: [{room, set}].
static func vaulted_rooms(doc: Dictionary) -> Array:
	var out: Array = []
	if not has_any(doc):
		return out
	var plan := HouseDoc.storey(doc, HouseDoc.count(doc) - 1)
	for r: Dictionary in HousePlan.rooms(plan):
		var s := setting(r)
		if not s.is_empty():
			out.append({"room": r, "set": s})
	return out


# --- the roof it follows ----------------------------------------------------------

## The pieces a vaulted ceiling follows: the spec's own, else the one frame
## the shell draws for its roof shape ([] when the house has no pitched roof).
static func pieces_for(spec: Dictionary) -> Array:
	var rp: Variant = spec.get("roof_pieces", [])
	if rp is Array and not (rp as Array).is_empty():
		return rp
	var doc: Dictionary = spec.get("plan", {})
	if doc.is_empty() or not has_any(doc):
		return []
	var loop := HouseDoc.storey_footprint(doc, HouseDoc.count(doc) - 1)
	if loop.size() < 3:
		return []
	var tmp := spec.duplicate(true)
	tmp.erase("roof_pieces")
	tmp["footprint"] = HouseSync._pairs(loop)
	var res := BuildingBuilder.resolve_building_params(BuildingFeatures.record_for(tmp), tmp)
	var top := HouseDoc.wall_top_m(doc)
	return RoofPieces.from_frame(res["poly"], res["roof"], top, top + BuildingBuilder.roof_rise_m(res["roof"], res["poly"]))


## The roof model in the house frame ({} with no pieces). Only the top
## storey's own pieces count (a dormer or porch piece is not a ceiling).
static func model_of(doc: Dictionary, pieces: Array) -> Dictionary:
	if pieces.is_empty():
		return {}
	var count := HouseDoc.count(doc)
	var mine: Array = []
	for p: Variant in RoofPieces.normalize(pieces):
		if not p is Dictionary:
			continue
		var kd := str((p as Dictionary).get("kind", "main"))
		if kd == "dormer" or kd == "porch":
			continue
		if int((p as Dictionary).get("storey", count - 1)) != count - 1:
			continue
		mine.append(p)
	if mine.is_empty():
		return {}
	return RoofPieces.model(mine, HouseRoofEdit.eaves_for(doc), 0.0)


## What the build needs: {model, fy, cy} or {} when the top storey has no vault.
static func context(doc: Dictionary, pieces: Array) -> Dictionary:
	if not has_any(doc):
		return {}
	var m := model_of(doc, pieces)
	if m.is_empty():
		return {}
	var top := HouseDoc.count(doc) - 1
	return {"model": m, "fy": HouseDoc.storey_y(doc, top), "cy": HouseDoc.ceiling_y(doc, top)}


# --- the height ---------------------------------------------------------------------

## The roof's height at p, or the eave where no piece covers it.
static func roof_at(model: Dictionary, p: Vector2) -> float:
	var h := RoofPieces.height_at(model, p)
	if h == -INF or not is_finite(h):
		return float(model.get("eave_y", 0.0))
	return h


## The ceiling's height at plan point p for a setting over a floor at `fy` and a
## flat ceiling at `cy` (the roof's underside less the depth, never under the
## flat ceiling, a tray capped at its flat height).
static func ceiling_at(model: Dictionary, p: Vector2, set: Dictionary, fy: float, cy: float) -> float:
	if set.is_empty() or model.is_empty():
		return cy
	return _clamp_h(roof_at(model, p) - float(set["depth"]), set, fy, cy)


static func _clamp_h(raw: float, set: Dictionary, fy: float, cy: float) -> float:
	var h := maxf(raw, cy)
	if str(set["kind"]) == "tray":
		h = minf(h, maxf(fy + float(set["tray_h"]), cy))
	return h


# --- the surface ----------------------------------------------------------------------

## The ceiling of one vaulted room into `m` (surface "walls"), as the flat
## ceiling would be: the net polygon minus `holes`. c0 / c1 are the caller's.
## Adds the "ceiling" and "vault" area tags.
static func emit_ceiling(m: HouseMesh, net: PackedVector2Array, holes: Array, set: Dictionary,
		ctx: Dictionary, col: Color) -> void:
	var model: Dictionary = ctx["model"]
	var fy: float = ctx["fy"]
	var cy: float = ctx["cy"]
	var depth: float = set["depth"]
	var tris2: Array = []
	var flat := HouseGeo.triangulate(net, holes)
	for i in range(0, flat.size(), 3):
		tris2.append([flat[i], flat[i + 1], flat[i + 2]])
	tris2 = RoofPieces.split(tris2, model)
	var levels: Array = [cy + depth]          # raw heights where the clamp starts (raw = roof)
	if str(set["kind"]) == "tray":
		levels.append(maxf(fy + float(set["tray_h"]), cy) + depth)
	for t: Array in tris2:
		var tri3: Array = []
		for k in 3:
			var q: Vector2 = t[k]
			tri3.append(Vector3(q.x, roof_at(model, q), q.y))
		var pieces: Array = [tri3]
		for lv: float in levels:
			var nxt: Array = []
			for tr: Array in pieces:
				nxt.append_array(_split_level(tr, lv))
			pieces = nxt
		for tr: Array in pieces:
			var p3: Array = []
			for v: Vector3 in tr:
				p3.append(Vector3(v.x, _clamp_h(v.y - depth, set, fy, cy), v.z))
			var n: Vector3 = (p3[1] - p3[0]).cross(p3[2] - p3[0])
			if n.length_squared() < 1e-14:
				continue
			n = n.normalized()
			if n.y > 0.0:
				n = -n
			m.tri("walls", p3[0], p3[1], p3[2], n, col)
			m.add_tag_area("vault", n_area(p3))
	m.add_tag_area("ceiling", HouseGeo.area(net))


static func n_area(p3: Array) -> float:
	return ((p3[1] - p3[0]).cross(p3[2] - p3[0])).length() * 0.5


## Splits a 3D triangle by the plane y = level into triangles that each lie on
## one side (the plan points are shared exactly, the height is linear).
static func _split_level(tri: Array, level: float) -> Array:
	var d: Array = []
	for v: Vector3 in tri:
		d.append(v.y - level)
	var has_pos := false
	var has_neg := false
	for x: float in d:
		if x > 1e-4:
			has_pos = true
		if x < -1e-4:
			has_neg = true
	if not (has_pos and has_neg):
		return [tri]
	var pos: Array = []
	var neg: Array = []
	for i in 3:
		var j := (i + 1) % 3
		var di: float = d[i]
		var dj: float = d[j]
		if di >= -1e-4:
			pos.append(tri[i])
		if di <= 1e-4:
			neg.append(tri[i])
		if (di > 1e-4 and dj < -1e-4) or (di < -1e-4 and dj > 1e-4):
			var x: Vector3 = (tri[i] as Vector3).lerp(tri[j], di / (di - dj))
			pos.append(x)
			neg.append(x)
	var out: Array = []
	for side: Array in [pos, neg]:
		for k in range(1, side.size() - 1):
			out.append([side[0], side[k], side[k + 1]])
	return out


# --- the walls up to it --------------------------------------------------------------------

## The extra wall face above the flat top along a room's wall face, up to the
## ceiling: [[u, h_top] ...] samples (u along the face from `lo`), empty when
## the face never rises above `cy`. `p_at(u)` = the plan point on the face line.
static func face_profile(model: Dictionary, set: Dictionary, fy: float, cy: float,
		a: Vector2, d: Vector2, n_off: Vector2, lo: float, hi: float) -> Array:
	var us: Array = [lo, hi]
	var steps := maxi(ceili((hi - lo) / STEP_M), 1)
	for i in range(1, steps):
		us.append(lerpf(lo, hi, float(i) / float(steps)))
	var p_lo := a + d * lo + n_off
	var p_hi := a + d * hi + n_off
	var lines: Array = model["lines"]
	var boxes: Array = model["boxes"]
	for li in lines.size():
		var L: Vector3 = lines[li]
		var d0 := L.x * p_lo.x + L.y * p_lo.y + L.z
		var d1 := L.x * p_hi.x + L.y * p_hi.y + L.z
		if (d0 > 1e-5 and d1 < -1e-5) or (d0 < -1e-5 and d1 > 1e-5):
			var t := d0 / (d0 - d1)
			var q := p_lo.lerp(p_hi, t)
			if (boxes[li] as Rect2).grow(0.05).has_point(q):
				us.append(lerpf(lo, hi, t))
	us.sort()
	# the clamps' kinks: where the raw height crosses the flat top or the tray
	var raw: Array = []
	for u: float in us:
		raw.append(roof_at(model, a + d * u + n_off) - float(set["depth"]))
	var levels: Array = [cy]
	if str(set["kind"]) == "tray":
		levels.append(maxf(fy + float(set["tray_h"]), cy))
	var out_u: Array = [us[0]]
	for i in range(1, us.size()):
		for lv: float in levels:
			var r0: float = raw[i - 1]
			var r1: float = raw[i]
			if (r0 - lv) * (r1 - lv) < 0.0:
				out_u.append(lerpf(float(us[i - 1]), float(us[i]), (lv - r0) / (r1 - r0)))
		out_u.append(us[i])
	out_u.sort()
	var prof: Array = []
	var any := false
	for u: float in out_u:
		var h := ceiling_at(model, a + d * u + n_off, set, fy, cy)
		if h > cy + 1e-3:
			any = true
		prof.append([u, h])
	return prof if any else []


## The wall face's extension into `m` (surface "walls", c0 the wall's): quads
## from the flat top up to the ceiling. `fp(u, y)` places a point on the face.
static func emit_face(m: HouseMesh, prof: Array, cy: float, n3: Vector3, col: Color,
		fp: Callable) -> void:
	for i in range(prof.size() - 1):
		var u0: float = prof[i][0]
		var u1: float = prof[i + 1][0]
		var h0: float = prof[i][1]
		var h1: float = prof[i + 1][1]
		if u1 - u0 < 1e-6:
			continue
		if h0 <= cy + 1e-4 and h1 <= cy + 1e-4:
			continue
		m.quad("walls", fp.call(u0, cy), fp.call(u1, cy), fp.call(u1, maxf(h1, cy)), fp.call(u0, maxf(h0, cy)), n3, col)


# --- exposed beams --------------------------------------------------------------------------

## A ridge beam under each ridge that crosses the room, and collar ties
## across it every TIE_STEP_M (into `m`, surface "trim"). Not on a tray.
static func emit_beams(m: HouseMesh, net: PackedVector2Array, set: Dictionary, ctx: Dictionary) -> void:
	if not bool(set["beams"]) or str(set["kind"]) != "vaulted":
		return
	var model: Dictionary = ctx["model"]
	var fy: float = ctx["fy"]
	var cy: float = ctx["cy"]
	for seg: Dictionary in RoofPieces.crease_segments(model):
		if str(seg["kind"]) != "ridge":
			continue
		var a: Vector2 = seg["a"]
		var b: Vector2 = seg["b"]
		var len := a.distance_to(b)
		if len < 0.6:
			continue
		var dir := (b - a) / len
		var perp := Vector2(-dir.y, dir.x)
		var n := maxi(ceili(len / 0.2), 1)
		var run_start := -1.0
		var runs: Array = []
		for i in range(n + 1):
			var t := len * float(i) / float(n)
			var inside := i <= n and Geometry2D.is_point_in_polygon(a + dir * t, net)
			if inside and run_start < 0.0:
				run_start = t
			elif not inside and run_start >= 0.0:
				runs.append([run_start, len * float(i - 1) / float(n)])
				run_start = -1.0
		if run_start >= 0.0:
			runs.append([run_start, len])
		for r: Array in runs:
			var t0: float = r[0]
			var t1: float = r[1]
			if t1 - t0 < 0.5:
				continue
			var ya := ceiling_at(model, a + dir * t0, set, fy, cy)
			var yb := ceiling_at(model, a + dir * t1, set, fy, cy)
			if minf(ya, yb) <= cy + 0.3:
				continue
			var pa := Vector3((a + dir * t0).x, ya - BEAM_H * 0.5, (a + dir * t0).y)
			var pb := Vector3((a + dir * t1).x, yb - BEAM_H * 0.5, (a + dir * t1).y)
			m.bar("trim", pa, pb, BEAM_W, BEAM_H, BEAM_COL)
			var k := 0
			var s := t0 + TIE_STEP_M * 0.5
			while s < t1 - 0.3 and k < 24:
				var c := a + dir * s
				var yr := ceiling_at(model, c, set, fy, cy)
				var ty := (cy + yr) * 0.5
				if ty - cy < 0.3:
					s += TIE_STEP_M
					continue
				var ends: Array = []
				for sgn in [1.0, -1.0]:
					var q := c
					var ok := false
					var step := 0.05
					var dist := 0.0
					while dist < 9.0:
						dist += step
						var qq: Vector2 = c + perp * (sgn * dist)
						if ceiling_at(model, qq, set, fy, cy) <= ty:
							q = qq
							ok = true
							break
					if ok and Geometry2D.is_point_in_polygon(q - perp * (sgn * 0.02), net):
						ends.append(q)
				if ends.size() == 2:
					m.bar("trim", Vector3(ends[0].x, ty, ends[0].y), Vector3(ends[1].x, ty, ends[1].y),
						TIE_W, TIE_H, BEAM_COL)
				s += TIE_STEP_M
				k += 1


# --- lights and zones --------------------------------------------------------------------------

## Where a room's light hangs: its ceiling height at the room's middle, never
## higher over the floor than LIGHT_MAX_H.
static func light_y(model: Dictionary, p: Vector2, set: Dictionary, fy: float, cy: float) -> float:
	return minf(ceiling_at(model, p, set, fy, cy) - 0.25, fy + LIGHT_MAX_H)


## True when plan point p (of the top storey) is under a vaulted room's ceiling
## (the services' attic zone leaves it out).
static func under_vault(nets: Array, p: Vector2) -> bool:
	for net: PackedVector2Array in nets:
		if Geometry2D.is_point_in_polygon(p, net):
			return true
	return false


## The net floor polygons of the top storey's vaulted rooms.
static func vault_nets(doc: Dictionary) -> Array:
	var out: Array = []
	for v: Dictionary in vaulted_rooms(doc):
		out.append(v["room"]["net"])
	return out
