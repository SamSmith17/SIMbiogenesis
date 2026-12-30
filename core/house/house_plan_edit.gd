class_name HousePlanEdit
extends RefCounted

## Every rule the plan-view editor needs (F-043 Phase 2): snapping, typed
## lengths, rooms from inside dimensions, wall edits, openings dropped onto
## walls, picking, deleting, measuring, stairs and voids. Pure and
## autoload-free (UnitsPref is only read for a default argument), so the UI is
## thin and every rule is tested. Frame: house-local metres, Vector2(x, z).
##
## Typed lengths measure INSIDE faces (decision D1): a wall's "inside length"
## is its shorter face. The centre line is shown beside it in the inspector.
## All functions work on ONE storey (a HousePlan dict) unless they take a doc.

const GRID_M := 0.1
const FINE_M := 0.01
const ANGLE_TOL_DEG := 5.0
const MIN_ROOM_SIDE_M := 0.3
const FT_M := 0.3048
const IN_M := 0.0254
const OPENING_REACH_M := 0.6      ## a window or door lands on a wall this near the pointer


# --- lengths --------------------------------------------------------------------

## Text to metres, or NAN. Forms: 3.6  3.6m  360cm  3600mm  12'  12'6"
## 12' 6 1/2"  150in  10ft 6in  6 1/2". A bare number is metres when
## `metric_default` is true and feet otherwise.
static func parse_length(text: String, metric_default: bool = UnitsPref.metric()) -> float:
	var s := text.strip_edges().to_lower().replace(",", ".")
	s = s.replace("″", "\"").replace("′", "'").replace("''", "\"")
	if s.is_empty():
		return NAN
	for pair: Array in [["feet", "'"], ["foot", "'"], ["ft", "'"], ["inches", "\""], ["inch", "\""], ["in", "\""]]:
		s = s.replace(str(pair[0]), str(pair[1]))
	s = s.replace("-", " ").strip_edges()
	var num := RegEx.new()
	num.compile("^(\\d+(?:\\.\\d+)?|\\.\\d+)\\s*(mm|cm|m)?$")
	var m := num.search(s)
	if m != null:
		var v := float(m.get_string(1))
		match m.get_string(2):
			"mm":
				return v * 0.001
			"cm":
				return v * 0.01
			"m":
				return v
		return v if metric_default else v * FT_M
	var feet := 0.0
	var rest := s
	if s.contains("'"):
		var parts := s.split("'", true, 1)
		var fs := parts[0].strip_edges()
		if not fs.is_valid_float():
			return NAN
		feet = float(fs)
		rest = parts[1].strip_edges()
	elif not s.ends_with("\""):
		return NAN
	var inches := 0.0
	rest = rest.trim_suffix("\"").strip_edges()
	if not rest.is_empty():
		inches = _inches_of(rest)
		if is_nan(inches):
			return NAN
	return feet * FT_M + inches * IN_M


## "6", "6.5", "6 1/2", "1/2" as inches, or NAN.
static func _inches_of(s: String) -> float:
	var total := 0.0
	var toks := s.split(" ", false)
	if toks.is_empty() or toks.size() > 2:
		return NAN
	for tk in toks:
		if tk.contains("/"):
			var f := tk.split("/")
			if f.size() != 2 or not f[0].is_valid_float() or not f[1].is_valid_float() or float(f[1]) == 0.0:
				return NAN
			total += float(f[0]) / float(f[1])
		elif tk.is_valid_float():
			total += float(tk)
		else:
			return NAN
	return total


## Metres as the player reads them: "3.20 m" or 10' 6 1/2" (to 1/8").
static func format_length(m: float, metric: bool = UnitsPref.metric()) -> String:
	if is_nan(m):
		return ""
	if metric:
		return "%.2f m" % m
	var eighths := roundi(absf(m) / IN_M * 8.0)
	var sign_s := "-" if m < 0.0 and eighths > 0 else ""
	var feet := eighths / 96
	var rem := eighths - feet * 96
	var whole := rem / 8
	var fr := rem % 8
	var fr_s := ""
	if fr > 0:
		var n := fr
		var d := 8
		while n % 2 == 0:
			n /= 2
			d /= 2
		fr_s = "%d/%d" % [n, d]
	var inch_s := ""
	if whole > 0 and fr > 0:
		inch_s = "%d %s\"" % [whole, fr_s]
	elif whole > 0:
		inch_s = "%d\"" % whole
	elif fr > 0:
		inch_s = "%s\"" % fr_s
	if feet > 0 and not inch_s.is_empty():
		return "%s%d' %s" % [sign_s, feet, inch_s]
	if feet > 0:
		return "%s%d'" % [sign_s, feet]
	return sign_s + (inch_s if not inch_s.is_empty() else "0\"")


static func format_area(m2: float, metric: bool = UnitsPref.metric()) -> String:
	if metric:
		return "%.1f m²" % m2
	return "%.0f ft²" % (m2 / (FT_M * FT_M))


# --- snapping -------------------------------------------------------------------

## Where a point lands. Priority: node, guide (the extension of a wall's line
## or alignment with a node), on a wall, angle from `from`, grid.
## opts: tol (metres), grid, ctrl (fine grid), alt (no grid, no angle),
## shift (15 degree steps), skip_nodes (ids a drag ignores). `from` is null or the previous point.
## Returns {p, kind: node|guide|wall|angle|grid|none, id, guide?: [origin, p]}.
static func snap(plan: Dictionary, p: Vector2, from: Variant = null, opts: Dictionary = {}) -> Dictionary:
	var tol := float(opts.get("tol", 0.12))
	var alt := bool(opts.get("alt", false))
	var skip: Array = opts.get("skip_nodes", [])
	var nid := ""
	var nd := tol
	for n0: String in plan["nodes"]:
		if skip.has(n0):
			continue
		var d0 := HousePlan.pos(plan, n0).distance_to(p)
		if d0 <= nd:
			nd = d0
			nid = n0
	if nid != "":
		return {"p": HousePlan.pos(plan, nid), "kind": "node", "id": nid}
	# Guides.
	var lines: Array = []   # [origin, dir, id]
	for n: String in plan["nodes"]:
		if skip.has(n):
			continue
		var np := HousePlan.pos(plan, n)
		lines.append([np, Vector2.RIGHT, n])
		lines.append([np, Vector2.DOWN, n])
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		if skip.has(str(w["a"])) or skip.has(str(w["b"])):
			continue
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		var d := b - a
		var ln := d.length()
		if ln < 1e-6:
			continue
		d /= ln
		var t := (p - a).dot(d)
		if t < -tol or t > ln + tol:
			lines.append([a, d, wid])
	var hits: Array = []
	for L: Array in lines:
		var dist := absf((p - (L[0] as Vector2)).cross(L[1] as Vector2))
		if dist < tol:
			hits.append([dist, L])
	hits.sort_custom(func(x: Array, y: Array) -> bool: return float(x[0]) < float(y[0]))
	if not hits.is_empty():
		var g1: Array = (hits[0] as Array)[1]
		var q1 := _on_line(p, g1[0], g1[1])
		for h: Array in hits:
			var g2: Array = h[1]
			if absf((g1[1] as Vector2).cross(g2[1] as Vector2)) > 0.3:
				var x: Variant = HousePlan._line_hit(g1[0], g1[1], g2[0], g2[1])
				if x != null and (x as Vector2).distance_to(p) < tol * 2.0:
					return {"p": x, "kind": "guide", "id": str(g1[2]), "guide": [g1[0], x]}
		return {"p": q1, "kind": "guide", "id": str(g1[2]), "guide": [g1[0], q1]}
	# On a wall.
	var best_w := ""
	var best_d := tol
	var best_q := p
	for wid: String in plan["walls"]:
		var w2: Dictionary = plan["walls"][wid]
		if skip.has(str(w2["a"])) or skip.has(str(w2["b"])):
			continue
		var a2 := HousePlan.pos(plan, str(w2["a"]))
		var b2 := HousePlan.pos(plan, str(w2["b"]))
		var q := Geometry2D.get_closest_point_to_segment(p, a2, b2)
		if q.distance_to(p) < best_d:
			best_d = q.distance_to(p)
			best_w = wid
			best_q = q
	if best_w != "":
		return {"p": best_q, "kind": "wall", "id": best_w}
	var grid := FINE_M if bool(opts.get("ctrl", false)) else float(opts.get("grid", GRID_M))
	# Angle from the previous point.
	if from is Vector2 and not alt:
		var v := p - (from as Vector2)
		var ln2 := v.length()
		if ln2 > tol:
			var step := deg_to_rad(15.0 if bool(opts.get("shift", false)) else 45.0)
			var q_ang := roundf(v.angle() / step) * step
			if absf(angle_difference(v.angle(), q_ang)) < deg_to_rad(ANGLE_TOL_DEG if not bool(opts.get("shift", false)) else 3.0):
				var l2 := snappedf(ln2, grid)
				return {"p": (from as Vector2) + Vector2.from_angle(q_ang) * l2, "kind": "angle", "id": ""}
	if alt:
		return {"p": p, "kind": "none", "id": ""}
	return {"p": Vector2(snappedf(p.x, grid), snappedf(p.y, grid)), "kind": "grid", "id": ""}


static func _on_line(p: Vector2, o: Vector2, d: Vector2) -> Vector2:
	return o + d * (p - o).dot(d)


# --- walls and rooms ------------------------------------------------------------

## The wall's length between its faces: its shorter face (what a tape in the
## room reads).
static func wall_inside_len(plan: Dictionary, wid: String) -> float:
	return minf(HousePlan.face_len(plan, wid, "l"), HousePlan.face_len(plan, wid, "r"))


## Draws a wall of an exact INSIDE length from `from` toward `toward`.
## Returns {ok, wid, walls, inside}. A wall that gets split by what it
## crosses keeps its drawn length (wid "" then).
static func add_wall_typed(plan: Dictionary, from: Vector2, toward: Vector2, len_m: float,
		opts: Dictionary = {}) -> Dictionary:
	var d := (toward - from)
	if d.length() < 1e-6 or len_m < HousePlan.SNAP_M:
		return {"ok": false, "wid": "", "walls": [], "inside": 0.0}
	d = d.normalized()
	var made := HousePlan.add_wall(plan, from, from + d * len_m, opts)
	if made.size() != 1:
		return {"ok": not made.is_empty(), "wid": "", "walls": made, "inside": 0.0}
	var wid := str(made[0])
	# `a` is at `from`: move the far end until the inside face is right.
	for _i in 2:
		var cur := wall_inside_len(plan, wid)
		if absf(cur - len_m) < 0.0005:
			break
		set_wall_length(plan, wid, len_m, "a", "inside")
		if not (plan["walls"] as Dictionary).has(wid):
			return {"ok": true, "wid": "", "walls": made, "inside": 0.0}
	return {"ok": true, "wid": wid, "walls": made, "inside": wall_inside_len(plan, wid)}


## Sets a wall's length by moving the end that is not `keep_end` ("a" | "b")
## along the wall. mode "inside" measures the shorter face, "centre" the
## centre line. Returns {ok, node, dropped}.
static func set_wall_length(plan: Dictionary, wid: String, len_m: float, keep_end: String = "a",
		mode: String = "inside") -> Dictionary:
	if not (plan["walls"] as Dictionary).has(wid) or len_m < HousePlan.SNAP_M:
		return {"ok": false, "node": "", "dropped": []}
	var w: Dictionary = plan["walls"][wid]
	var keep := str(w[keep_end])
	var free := HousePlan.other_end(w, keep)
	var dropped: Array = []
	# A mitre depends on the angle, so one move can leave a millimetre or two
	# when the neighbours are not square: correct a few times.
	for _i in 4:
		if not (plan["walls"] as Dictionary).has(wid):
			break
		var cur := wall_inside_len(plan, wid) if mode == "inside" else HousePlan.wall_len(plan, wid)
		if absf(cur - len_m) < 0.0002:
			break
		var centre := HousePlan.wall_len(plan, wid) + (len_m - cur)
		if centre < HousePlan.SNAP_M:
			return {"ok": false, "node": "", "dropped": dropped}
		var a := HousePlan.pos(plan, keep)
		var dir := (HousePlan.pos(plan, free) - a).normalized()
		dropped.append_array(HousePlan.move_node(plan, free, a + dir * centre))
		if not (plan["nodes"] as Dictionary).has(free):
			break
	return {"ok": true, "node": free, "dropped": dropped}


## A room from its INSIDE corners a and b (any two opposite corners): four
## walls whose faces enclose exactly that rectangle. With `inside` false the
## corners are centre lines. opts: t (thickness), snap_walls (a side within
## reach of a parallel wall's centre line joins it). Returns {ok, walls,
## inside: Rect2, centre: Rect2}.
static func rect_room(plan: Dictionary, a: Vector2, b: Vector2, inside: bool = true,
		opts: Dictionary = {}) -> Dictionary:
	var t := float(opts.get("t", HousePlan.INT_T))
	var lo := Vector2(minf(a.x, b.x), minf(a.y, b.y))
	var hi := Vector2(maxf(a.x, b.x), maxf(a.y, b.y))
	var grow := t * 0.5 if inside else 0.0
	lo -= Vector2(grow, grow)
	hi += Vector2(grow, grow)
	if bool(opts.get("snap_walls", false)):
		var r := _snap_edges(plan, lo, hi, t)
		lo = r[0]
		hi = r[1]
	if hi.x - lo.x - 2.0 * (t * 0.5 if inside else 0.0) < MIN_ROOM_SIDE_M \
			or hi.y - lo.y - 2.0 * (t * 0.5 if inside else 0.0) < MIN_ROOM_SIDE_M:
		return {"ok": false, "walls": [], "inside": Rect2(), "centre": Rect2()}
	var c := [lo, Vector2(hi.x, lo.y), hi, Vector2(lo.x, hi.y)]
	var walls: Array = []
	for i in 4:
		walls.append_array(HousePlan.add_wall(plan, c[i], c[(i + 1) % 4], {"t": t}))
	var h := t * 0.5
	return {"ok": true, "walls": walls,
		"inside": Rect2(lo + Vector2(h, h), hi - lo - Vector2(t, t)),
		"centre": Rect2(lo, hi - lo)}


## Moves each side of a centre-line rectangle onto a parallel axis-aligned
## wall that is within reach and overlaps it.
static func _snap_edges(plan: Dictionary, lo: Vector2, hi: Vector2, t: float) -> Array:
	var reach := t * 0.5 + 0.1
	var out_lo := lo
	var out_hi := hi
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		if absf(a.x - b.x) < 1e-6:        # a wall along z at x = a.x
			var z0 := minf(a.y, b.y)
			var z1 := maxf(a.y, b.y)
			if z1 < lo.y + 0.05 or z0 > hi.y - 0.05:
				continue
			if absf(a.x - lo.x) <= reach:
				out_lo.x = a.x
			if absf(a.x - hi.x) <= reach:
				out_hi.x = a.x
		elif absf(a.y - b.y) < 1e-6:      # a wall along x at z = a.y
			var x0 := minf(a.x, b.x)
			var x1 := maxf(a.x, b.x)
			if x1 < lo.x + 0.05 or x0 > hi.x - 0.05:
				continue
			if absf(a.y - lo.y) <= reach:
				out_lo.y = a.y
			if absf(a.y - hi.y) <= reach:
				out_hi.y = a.y
	return [out_lo, out_hi]


## Moves a wall sideways by the part of `offset` across it. Both end nodes
## move, the walls that share them stretch. Returns the dropped opening ids.
static func drag_wall(plan: Dictionary, wid: String, offset: Vector2) -> Array:
	if not (plan["walls"] as Dictionary).has(wid):
		return []
	var w: Dictionary = plan["walls"][wid]
	var a := str(w["a"])
	var b := str(w["b"])
	var d := (HousePlan.pos(plan, b) - HousePlan.pos(plan, a)).normalized()
	var n := Vector2(-d.y, d.x)
	var shift := n * offset.dot(n)
	HousePlan.move_node(plan, a, HousePlan.pos(plan, a) + shift, false)
	HousePlan.move_node(plan, b, HousePlan.pos(plan, b) + shift, false)
	var dropped: Array = []
	for nid: String in [a, b]:
		if (plan["nodes"] as Dictionary).has(nid):
			dropped.append_array(HousePlan.settle(plan, nid))
	return dropped


## Moves a node. During a drag pass final = false (no re-intersecting) on a
## copy; on release pass true. Returns the dropped opening ids.
static func drag_node(plan: Dictionary, nid: String, p: Vector2, final: bool = true) -> Array:
	return HousePlan.move_node(plan, nid, p, final)


## Thickness and height of a wall, clamped.
static func set_wall(plan: Dictionary, wid: String, patch: Dictionary) -> bool:
	if not (plan["walls"] as Dictionary).has(wid):
		return false
	var w: Dictionary = plan["walls"][wid]
	if patch.has("t"):
		w["t"] = clampf(float(patch["t"]), 0.05, 0.6)
	if patch.has("h"):
		w["h"] = clampf(float(patch["h"]), 1.0, 6.0)
	if patch.has("ext"):
		if bool(patch["ext"]):
			w["ext"] = true
		else:
			w.erase("ext")
	return true


# --- openings -------------------------------------------------------------------

## What a door of this style draws in the plan: "leaf" + "arc" per swinging
## leaf (two of each for a double), one "track" line for sliding, pocket and
## garage doors. The finished plan and the placement ghost both draw from it.
static func door_marks(style: String) -> Array:
	match style:
		"double":
			return ["leaf", "arc", "leaf", "arc"]
		"sliding", "pocket", "garage":
			return ["track"]
	return ["leaf", "arc"]


## Where an opening of type/width would land when the pointer is at p: the
## nearest wall, clamped to the jamb rule, slid to the nearest free spot.
## Returns {ok, wid, at, w}; nothing is changed.
static func place_opening(plan: Dictionary, p: Vector2, type: String = "door", w: float = 0.0,
		opts: Dictionary = {}) -> Dictionary:
	var best_w := ""
	var best_d := float(opts.get("reach", OPENING_REACH_M))
	for wid: String in plan["walls"]:
		var wl: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(wl["a"]))
		var b := HousePlan.pos(plan, str(wl["b"]))
		var d := Geometry2D.get_closest_point_to_segment(p, a, b).distance_to(p) - float(wl["t"]) * 0.5
		if d < best_d:
			best_d = d
			best_w = wid
	if best_w == "":
		return {"ok": false, "wid": "", "at": 0.0, "w": w}
	return _fit_opening(plan, best_w, p, type, w, str(opts.get("skip", "")))


static func _fit_opening(plan: Dictionary, wid: String, p: Vector2, type: String, w: float,
		skip: String) -> Dictionary:
	var wl: Dictionary = plan["walls"][wid]
	var a := HousePlan.pos(plan, str(wl["a"]))
	var dir := (HousePlan.pos(plan, str(wl["b"])) - a).normalized()
	var width := w
	if width <= 0.0:
		width = float(HousePlan._opening_defaults(type)["w"])
	var wlen := HousePlan.wall_len(plan, wid)
	var avail := wlen - HousePlan._end_inset(plan, wid, str(wl["a"])) \
		- HousePlan._end_inset(plan, wid, str(wl["b"])) - 2.0 * HousePlan.JAMB_M
	if avail < HousePlan.MIN_OPENING_M:
		return {"ok": false, "wid": wid, "at": 0.0, "w": width}
	width = minf(width, avail)
	var r := HousePlan.opening_range(plan, wid, width)
	var at := clampf((p - a).dot(dir), float(r[0]), float(r[1]))
	var free := _free_at(plan, wid, at, width, skip, r)
	if is_nan(free):
		return {"ok": false, "wid": wid, "at": at, "w": width}
	return {"ok": true, "wid": wid, "at": free, "w": width}


## The centre nearest `at` in `range` where a width-w opening overlaps no other.
static func _free_at(plan: Dictionary, wid: String, at: float, w: float, skip: String,
		range_: Array) -> float:
	var blocks: Array = []
	for oid: String in HousePlan.openings_on(plan, wid):
		if oid == skip:
			continue
		var o: Dictionary = plan["openings"][oid]
		var half := (float(o["w"]) + w) * 0.5
		blocks.append([float(o["at"]) - half, float(o["at"]) + half])
	var cands: Array = [at]
	for bk: Array in blocks:
		cands.append(float(bk[0]))
		cands.append(float(bk[1]))
	var best := NAN
	var best_d := INF
	for c_v: Variant in cands:
		var c := clampf(float(c_v), float(range_[0]), float(range_[1]))
		var ok := true
		for bk2: Array in blocks:
			if c > float(bk2[0]) + 1e-6 and c < float(bk2[1]) - 1e-6:
				ok = false
		if ok and absf(c - at) < best_d:
			best_d = absf(c - at)
			best = c
	return best


## Adds an opening where `place_opening` says. Returns the id or "".
static func add_opening_at(plan: Dictionary, p: Vector2, type: String = "door", w: float = 0.0,
		opts: Dictionary = {}) -> String:
	var r := place_opening(plan, p, type, w, opts)
	if not bool(r["ok"]):
		return ""
	var o := opts.duplicate()
	o["type"] = type
	return HousePlan.add_opening(plan, str(r["wid"]), float(r["at"]), float(r["w"]), o)


## Slides an existing opening to the wall nearest p (it may change walls).
static func move_opening_to(plan: Dictionary, oid: String, p: Vector2) -> bool:
	if not (plan["openings"] as Dictionary).has(oid):
		return false
	var o: Dictionary = plan["openings"][oid]
	var r := place_opening(plan, p, str(o["type"]), float(o["w"]), {"skip": oid})
	if not bool(r["ok"]):
		return false
	return HousePlan.move_opening(plan, oid, float(r["at"]), str(r["wid"]))


## Edits an opening: type, style, w, h, sill, swing, flip, at. A width that
## does not fit or would overlap is refused (false, nothing changes).
## Look keys an opening may carry: a window's `grid` (BuildingBuilder.WINDOW_GRIDS) and
## `bay_m` (a box bay's depth), a garage-style door's `garage_style` (how it opens,
## HouseGarage.STYLES) and `garage_look` (HouseGarage.LOOKS).
const OPENING_LOOK_KEYS := ["grid", "bay_m", "garage_style", "garage_look"]
## A fireplace's own keys (HouseFireplace), set as given and clamped by its fill.
const FIREPLACE_KEYS := ["sides", "surround", "breast_m", "hearth_m", "mantel", "lit", "breast_finish"]


## What a copied style holds: the look (`look`: style and the optional look keys, ""
## where the opening has none) and the size (`size`: w, h, sill), with the `type` it
## came from. Never where it is.
static func opening_style(plan: Dictionary, oid: String) -> Dictionary:
	if not (plan.get("openings", {}) as Dictionary).has(oid):
		return {}
	var o: Dictionary = plan["openings"][oid]
	var look := {"style": str(o.get("style", ""))}
	for k: String in OPENING_LOOK_KEYS:
		look[k] = o.get(k, "")
	return {"type": str(o["type"]), "look": look,
		"size": {"w": float(o["w"]), "h": float(o["h"]), "sill": float(o["sill"])}}


## Gives opening `oid` a copied style: its look, and with `with_size` its size too (it
## keeps its place, so a wider one must still fit). Only onto the same type. False
## when nothing was changed.
static func paste_opening_style(plan: Dictionary, oid: String, st: Dictionary, with_size: bool = false) -> bool:
	if st.is_empty() or not (plan.get("openings", {}) as Dictionary).has(oid):
		return false
	var o: Dictionary = plan["openings"][oid]
	if str(o["type"]) != str(st.get("type", "")):
		return false
	var before := o.duplicate(true)
	var patch: Dictionary = (st.get("look", {}) as Dictionary).duplicate(true)
	if with_size:
		patch.merge(st.get("size", {}) as Dictionary, true)
	if not set_opening(plan, oid, patch):
		return false
	return (plan["openings"][oid] as Dictionary) != before


static func set_opening(plan: Dictionary, oid: String, patch: Dictionary) -> bool:
	if not (plan["openings"] as Dictionary).has(oid):
		return false
	var o: Dictionary = plan["openings"][oid]
	var before := o.duplicate(true)
	for k: String in ["type", "style", "h", "sill", "swing", "flip"]:
		if patch.has(k):
			o[k] = patch[k]
	# optional look keys: an empty value takes the key away (the plain look)
	for k: String in OPENING_LOOK_KEYS:
		if not patch.has(k):
			continue
		var pv: Variant = patch[k]
		if pv == null or (pv is String and str(pv) == "") or ((pv is float or pv is int) and float(pv) <= 0.0):
			o.erase(k)
		else:
			o[k] = pv
	if str(o["type"]) == "fireplace":
		for k: String in FIREPLACE_KEYS:
			if patch.has(k):
				o[k] = patch[k]
		HouseFireplace.fill(o)
		if str(before.get("type", "")) != "fireplace" and not patch.has("h"):
			o["h"] = HouseFireplace.H
	if patch.has("w"):
		o["w"] = clampf(float(patch["w"]), HousePlan.MIN_OPENING_M, 6.0)
	elif str(patch.get("style", "")) == "garage" and str(o["type"]) == "door" and float(o["w"]) < 1.5:
		# turning a door into a garage door makes it a garage-door size
		o["w"] = HousePlan.GARAGE_DOOR_W
		if not patch.has("h"):
			o["h"] = HousePlan.GARAGE_DOOR_H
	o["h"] = clampf(float(o["h"]), 0.3, 4.0)
	o["sill"] = clampf(float(o["sill"]), 0.0, 3.0)
	var wid := str(o["wall"])
	var r := HousePlan.opening_range(plan, wid, float(o["w"]))
	var at := float(patch.get("at", o["at"]))
	if r.is_empty():
		(plan["openings"] as Dictionary)[oid] = before
		return false
	o["at"] = clampf(at, float(r[0]), float(r[1]))
	if HousePlan._opening_clash(plan, oid):
		(plan["openings"] as Dictionary)[oid] = before
		return false
	return true


# --- rooms ---------------------------------------------------------------------

## A stable key for a room: its nodes, sorted.
static func room_key(room: Dictionary) -> String:
	var ids: Array = (room["nodes"] as Array).duplicate()
	ids.sort()
	return "|".join(ids)


static func room_by_key(plan: Dictionary, key: String) -> Dictionary:
	for r: Dictionary in HousePlan.rooms(plan):
		if room_key(r) == key:
			return r
	return {}


## Names the room at p (replacing a name it already had). Returns the tag id,
## or "" when p is in no room.
static func name_room(plan: Dictionary, p: Vector2, room_name: String, room_type: String = "",
		opts: Dictionary = {}) -> String:
	var r := HousePlan.room_at(plan, p)
	if r.is_empty():
		return ""
	var keep: Array = []
	for tg: Dictionary in plan["tags"]:
		var a: Array = tg["at"]
		if not Geometry2D.is_point_in_polygon(Vector2(float(a[0]), float(a[1])), r["poly"]):
			keep.append(tg)
	plan["tags"] = keep
	return HousePlan.tag_room(plan, p, room_name, room_type, opts)


## Edits the tag a room wears: name, type, floor, paint, open.
static func set_room(plan: Dictionary, tag_id: String, patch: Dictionary) -> bool:
	for tg: Dictionary in plan["tags"]:
		if str(tg["id"]) == tag_id:
			for k: String in ["name", "type", "floor", "paint", "open", "ceiling"]:
				if patch.has(k):
					tg[k] = patch[k]
			return true
	return false


# --- picking, deleting, measuring ------------------------------------------------

## What is under p. Priority: opening, node, wall, room. {kind, id}.
static func pick(plan: Dictionary, p: Vector2, tol: float = 0.12) -> Dictionary:
	for oid: String in plan["openings"]:
		var o: Dictionary = plan["openings"][oid]
		var w: Dictionary = plan["walls"][str(o["wall"])]
		var a := HousePlan.pos(plan, str(w["a"]))
		var d := (HousePlan.pos(plan, str(w["b"])) - a).normalized()
		var rel := p - a
		var along := rel.dot(d)
		var across := absf(rel.cross(d))
		if absf(along - float(o["at"])) <= float(o["w"]) * 0.5 + tol * 0.5 \
				and across <= float(w["t"]) * 0.5 + tol * 0.5:
			return {"kind": "opening", "id": oid}
	var nid := HousePlan._node_at(plan, p, tol)
	if nid != "":
		return {"kind": "node", "id": nid}
	var best := ""
	var best_d := INF
	for wid: String in plan["walls"]:
		var wl: Dictionary = plan["walls"][wid]
		var a2 := HousePlan.pos(plan, str(wl["a"]))
		var b2 := HousePlan.pos(plan, str(wl["b"]))
		var dist := Geometry2D.get_closest_point_to_segment(p, a2, b2).distance_to(p)
		if dist <= float(wl["t"]) * 0.5 + tol * 0.5 and dist < best_d:
			best_d = dist
			best = wid
	if best != "":
		return {"kind": "wall", "id": best}
	var room := HousePlan.room_at(plan, p)
	if not room.is_empty():
		return {"kind": "room", "id": room_key(room)}
	return {}


## Like `pick`, with the doc's stairs and voids between the walls and rooms.
static func pick_doc(doc: Dictionary, si: int, p: Vector2, tol: float = 0.12) -> Dictionary:
	var plan := HouseDoc.storey(doc, si)
	if plan.is_empty():
		return {}
	var base := pick(plan, p, tol)
	if not base.is_empty() and str(base["kind"]) != "room":
		return base
	for st: Dictionary in doc["stairs"]:
		if int(st["storey"]) != si:
			continue
		for poly: PackedVector2Array in HouseDoc.stair_footprint(doc, str(st["id"])):
			if Geometry2D.is_point_in_polygon(p, poly):
				return {"kind": "stair", "id": str(st["id"])}
	for v: Dictionary in plan["voids"]:
		if Geometry2D.is_point_in_polygon(p, HousePlan._poly_of(v["poly"])):
			return {"kind": "void", "id": str(v["id"])}
	var zc := zone_corner_at(plan, p, tol)
	if not zc.is_empty():
		return zc
	var z := HousePlan.zone_at(plan, p)
	if not z.is_empty():
		return {"kind": "zone", "id": str(z["zid"])}
	return base


## A zone's corner under p: {kind "zone_corner", id, corner} or {}.
static func zone_corner_at(plan: Dictionary, p: Vector2, tol: float = 0.12) -> Dictionary:
	var best := {}
	var best_d := tol * 1.5
	for z: Dictionary in plan.get("zones", []):
		var poly := HousePlan.zone_poly(z)
		for i in poly.size():
			var d := poly[i].distance_to(p)
			if d <= best_d:
				best_d = d
				best = {"kind": "zone_corner", "id": str(z["id"]), "corner": i}
	return best


## Deletes what `pk` names. A node takes its walls with it. A room only loses
## its name. Returns {ok, dropped} (dropped = opening ids lost with walls).
static func delete(plan: Dictionary, pk: Dictionary) -> Dictionary:
	var dropped: Array = []
	match str(pk.get("kind", "")):
		"node":
			for wid: String in HousePlan.walls_at(plan, str(pk["id"])):
				if (plan["walls"] as Dictionary).has(wid):
					dropped.append_array(HousePlan.remove_wall(plan, wid))
			return {"ok": true, "dropped": dropped}
		"wall":
			return {"ok": (plan["walls"] as Dictionary).has(str(pk["id"])),
				"dropped": HousePlan.remove_wall(plan, str(pk["id"]))}
		"opening":
			return {"ok": HousePlan.remove_opening(plan, str(pk["id"])), "dropped": []}
		"void":
			return {"ok": HousePlan.remove_void(plan, str(pk["id"])), "dropped": []}
		"zone", "zone_corner":
			return {"ok": HousePlan.remove_zone(plan, str(pk["id"])), "dropped": []}
		"room":
			var r := room_by_key(plan, str(pk["id"]))
			var tag := str(r.get("tag", ""))
			if tag == "":
				return {"ok": false, "dropped": []}
			var keep: Array = []
			for tg: Dictionary in plan["tags"]:
				if str(tg["id"]) != tag:
					keep.append(tg)
			plan["tags"] = keep
			return {"ok": true, "dropped": []}
	return {"ok": false, "dropped": []}


## Doc-level delete: a stair too, else the storey's own delete.
static func delete_doc(doc: Dictionary, si: int, pk: Dictionary) -> Dictionary:
	if str(pk.get("kind", "")) == "stair":
		return {"ok": HouseDoc.remove_stair(doc, str(pk["id"])), "dropped": []}
	return delete(HouseDoc.storey(doc, si), pk)


## A tape measure from a to b: each end lands on the nearest wall FACE within
## `tol`. Two parallel faces give the distance between them. Returns
## {a, b, len, snapped: bool}.
static func measure(plan: Dictionary, a: Vector2, b: Vector2, tol: float = 0.15) -> Dictionary:
	var fa := _face_point(plan, a, tol)
	var fb := _face_point(plan, b, tol)
	var pa: Vector2 = fa["p"]
	var pb: Vector2 = fb["p"]
	var ln := pa.distance_to(pb)
	var snapped_ := bool(fa["hit"]) and bool(fb["hit"])
	if snapped_ and absf((fa["dir"] as Vector2).cross(fb["dir"] as Vector2)) < 1e-3:
		var n := Vector2(-(fa["dir"] as Vector2).y, (fa["dir"] as Vector2).x)
		ln = absf((pb - pa).dot(n))
		pb = pa + n * (pb - pa).dot(n)
	return {"a": pa, "b": pb, "len": ln, "snapped": snapped_}


static func _face_point(plan: Dictionary, p: Vector2, tol: float) -> Dictionary:
	var best := {"p": p, "hit": false, "dir": Vector2.ZERO}
	var best_d := tol
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		var d := (b - a).normalized()
		var n := Vector2(-d.y, d.x)
		var t := (p - a).dot(d)
		var wl := a.distance_to(b)
		if t < 0.0 or t > wl:
			continue
		for sgn: float in [-1.0, 1.0]:
			var face := a + d * t + n * sgn * float(w["t"]) * 0.5
			var dist := face.distance_to(p)
			if dist < best_d:
				best_d = dist
				best = {"p": face, "hit": true, "dir": d}
	return best


# --- zones (spaces with no walls) ------------------------------------------------

## A rectangular zone (a space inside a room: the kitchen end of an open plan).
## Returns its id or "".
static func add_zone_rect(plan: Dictionary, a: Vector2, b: Vector2, zone_name: String = "",
		zone_type: String = "") -> String:
	var lo := Vector2(minf(a.x, b.x), minf(a.y, b.y))
	var hi := Vector2(maxf(a.x, b.x), maxf(a.y, b.y))
	if hi.x - lo.x < MIN_ROOM_SIDE_M or hi.y - lo.y < MIN_ROOM_SIDE_M:
		return ""
	return HousePlan.add_zone(plan, PackedVector2Array([lo, Vector2(hi.x, lo.y), hi, Vector2(lo.x, hi.y)]),
		zone_name, zone_type)


## A zone from clicked corners (3 or more). Returns its id or "".
static func add_zone_poly(plan: Dictionary, pts: PackedVector2Array, zone_name: String = "",
		zone_type: String = "") -> String:
	return HousePlan.add_zone(plan, pts, zone_name, zone_type)


## Moves one corner of a zone to p. False when the zone would be too small.
static func move_zone_corner(plan: Dictionary, zid: String, corner: int, p: Vector2) -> bool:
	var z := HousePlan.zone(plan, zid)
	if z.is_empty():
		return false
	var poly: Array = (z["poly"] as Array).duplicate(true)
	if corner < 0 or corner >= poly.size():
		return false
	poly[corner] = [p.x, p.y]
	return HousePlan.set_zone(plan, zid, {"poly": poly})


# --- voids and stairs (doc level) -----------------------------------------------

## A rectangular void (open to below) on storey si. Returns its id or "".
static func add_void_rect(doc: Dictionary, si: int, a: Vector2, b: Vector2, kind: String = "") -> String:
	var plan := HouseDoc.storey(doc, si)
	var lo := Vector2(minf(a.x, b.x), minf(a.y, b.y))
	var hi := Vector2(maxf(a.x, b.x), maxf(a.y, b.y))
	if plan.is_empty() or hi.x - lo.x < MIN_ROOM_SIDE_M or hi.y - lo.y < MIN_ROOM_SIDE_M:
		return ""
	return HousePlan.add_void(plan, PackedVector2Array([lo, Vector2(hi.x, lo.y), hi, Vector2(lo.x, hi.y)]), kind)


## Sets an open-to-above area's own keys (depth under the roof, exposed beams).
static func set_void(plan: Dictionary, vid: String, patch: Dictionary) -> bool:
	var v := HousePlan.void_rec(plan, vid)
	if v.is_empty():
		return false
	if patch.has("depth"):
		v["depth"] = clampf(float(patch["depth"]), HouseVault.DEPTH_MIN, HouseVault.DEPTH_MAX)
	if patch.has("beams"):
		v["beams"] = bool(patch["beams"])
	if patch.has("beam_white"):
		v["beam_white"] = bool(patch["beam_white"])
	if patch.has("beam_rafters"):
		v["beam_rafters"] = bool(patch["beam_rafters"])
	if patch.has("rail"):
		v["rail"] = HouseRails.style_of(patch["rail"])
	return true


## A void as a polygon from clicked corners (3 or more). Returns its id or "".
static func add_void_poly(doc: Dictionary, si: int, pts: PackedVector2Array) -> String:
	var plan := HouseDoc.storey(doc, si)
	if plan.is_empty() or pts.size() < 3 or absf(HouseDoc._area(pts)) < 0.09:
		return ""
	var p := pts.duplicate()
	if HouseDoc._area(p) < 0.0:
		p.reverse()
	return HousePlan.add_void(plan, p)


## Adds a stair from storey si to the one above at `at`. opts: shape, yaw_deg,
## turn, ... Returns the id, or "" when there is no storey above.
static func place_stair(doc: Dictionary, si: int, at: Vector2, opts: Dictionary = {}) -> String:
	var o := opts.duplicate(true)
	o["at"] = at
	return HouseDoc.add_stair(doc, si, o)


static func set_stair(doc: Dictionary, sid: String, patch: Dictionary) -> bool:
	var st := HouseDoc.stair(doc, sid)
	if st.is_empty():
		return false
	var merged := st.duplicate(true)
	for k: String in patch:
		merged[k] = patch[k]
	if merged.get("at") is Vector2:
		merged["at"] = [(merged["at"] as Vector2).x, (merged["at"] as Vector2).y]
	var rec := HouseStair.resolve(merged)
	rec["id"] = sid
	rec["storey"] = int(st["storey"])
	for k2: String in rec:
		st[k2] = rec[k2]
	return true


static func move_stair(doc: Dictionary, sid: String, at: Vector2) -> bool:
	return set_stair(doc, sid, {"at": at})


## Adds a storey on top that starts as a copy of the top one. Returns its index.
static func add_storey(doc: Dictionary) -> int:
	return HouseDoc.copy_up(doc, HouseDoc.count(doc) - 1)


# --- the plan picture (underlay) ---------------------------------------------------
# A picture's transform xf = [ox, oz, rot_rad, m_per_px]: the plan point of a
# picture pixel px is o + rotate(px * m_per_px, rot). Picture pixels run x right,
# y down, like the plan's (x, z).

static func underlay_to_plan(xf: Array, px: Vector2) -> Vector2:
	return Vector2(float(xf[0]), float(xf[1])) + (px * float(xf[3])).rotated(float(xf[2]))


static func underlay_to_px(xf: Array, p: Vector2) -> Vector2:
	return (p - Vector2(float(xf[0]), float(xf[1]))).rotated(-float(xf[2])) / float(xf[3])


## Metres per pixel when px_a to px_b is a wall `len_m` long. 0 when the two
## clicks are on top of each other or no length is given.
static func underlay_scale(px_a: Vector2, px_b: Vector2, len_m: float) -> float:
	var d := px_a.distance_to(px_b)
	if d < 1e-3 or len_m <= 0.0:
		return 0.0
	return len_m / d


## The picture at a new scale, held still where px_a is: the plan point under
## that pixel does not move.
static func underlay_with_scale(xf: Array, px_a: Vector2, m_per_px: float) -> Array:
	var keep := underlay_to_plan(xf, px_a)
	var out: Array = [float(xf[0]), float(xf[1]), float(xf[2]), m_per_px]
	var now := underlay_to_plan(out, px_a)
	out[0] = float(out[0]) + keep.x - now.x
	out[1] = float(out[1]) + keep.y - now.y
	return out


## The similarity that puts picture pixels px_a, px_b on plan points plan_a,
## plan_b (match two corners). [] when either pair is a single point.
static func underlay_from_pairs(px_a: Vector2, px_b: Vector2, plan_a: Vector2, plan_b: Vector2) -> Array:
	var dpx := px_b - px_a
	var dpl := plan_b - plan_a
	if dpx.length() < 1e-3 or dpl.length() < 1e-4:
		return []
	var m := dpl.length() / dpx.length()
	var rot := dpl.angle() - dpx.angle()
	var o := plan_a - (px_a * m).rotated(rot)
	return [o.x, o.y, rot, m]


## The picture turned `deg` about a plan point.
static func underlay_rotate(xf: Array, deg: float, about: Vector2) -> Array:
	var r := deg_to_rad(deg)
	var o := Vector2(float(xf[0]), float(xf[1]))
	var o2 := about + (o - about).rotated(r)
	return [o2.x, o2.y, float(xf[2]) + r, float(xf[3])]


static func underlay_move(xf: Array, delta: Vector2) -> Array:
	return [float(xf[0]) + delta.x, float(xf[1]) + delta.y, float(xf[2]), float(xf[3])]


## The picture's four corners in the plan (top-left, top-right, bottom-right,
## bottom-left of the image).
static func underlay_corners(xf: Array, size_px: Vector2) -> PackedVector2Array:
	return PackedVector2Array([underlay_to_plan(xf, Vector2.ZERO),
		underlay_to_plan(xf, Vector2(size_px.x, 0.0)), underlay_to_plan(xf, size_px),
		underlay_to_plan(xf, Vector2(0.0, size_px.y))])


## Where a new picture starts: centred on the plan's box, about 30 % wider than
## the house, upright. The scale is a guess until the player sets it.
static func underlay_start(size_px: Vector2, plan_box: Rect2) -> Array:
	var w_m := maxf(plan_box.size.x, 4.0) * 1.3
	var m := w_m / maxf(size_px.x, 1.0)
	var c := plan_box.get_center()
	var o := c - size_px * m * 0.5
	return [o.x, o.y, 0.0, m]
