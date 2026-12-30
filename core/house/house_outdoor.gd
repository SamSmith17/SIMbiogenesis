class_name HouseOutdoor
extends RefCounted

## Decks, porches and pergolas as PLAN objects (F-057 phase 4). Pure,
## autoload-free. They live in the doc as `doc["outdoor"]`, a list of
##   {id, kind deck | porch | pergola, poly [[x, z], ...] (counter-clockwise),
##    top_m (the walking surface over the house floor; <= 0 is lower),
##    storey (the storey whose floor it is level with: an upper deck or balcony;
##    absent = the ground storey. Its walls are the ones it stands against),
##    h_m (a pergola's height over the ground, a porch roof's low eave over its deck),
##    rails [bool per edge] ([] = the rule), stairs [{id, edge, at, w, shape, turn}],
##    posts, board, shade none | slats | cloth, rafter_m, roof, pitch_deg}.
## Frame: house-local plan metres, Vector2(x, z); y is up with the house floor at
## 0, the ground at -floor_step (HouseInteriorBuilder.floor_step_m).
## An edge i runs poly[i] -> poly[i + 1]; its outward normal is (d.y, -d.x).
## A doc with no `outdoor` key is exactly what it was before this file existed.

const KINDS := ["deck", "porch", "pergola", "garage", "pool"]
## A swimming pool: `poly` is the water's edge, `top_m` its rim (over the house
## floor), `depth_m`, `coping_m` (the stone edge), `apron_m` (the paving round
## it, 0 = none), `liner` (the basin's colour). The ground is dug out under it
## and made level round it (HouseSite.pool_works).
const POOL_DEPTH_M := 1.5
const POOL_COPING_M := 0.3
const POOL_APRON_M := 1.2
const POOL_WATER_DROP_M := 0.12
const POOL_LINERS := {"blue": Color(0.42, 0.72, 0.86), "white": Color(0.86, 0.90, 0.90),
	"dark": Color(0.16, 0.24, 0.30), "green": Color(0.36, 0.62, 0.56)}
const SHAPES := ["straight", "landing", "l", "u"]
const RAIL_H := 1.0
const GUARD_DROP_M := 0.76         ## IRC R312.1.1: 30 in, a guard where the drop is over it
const TOUCH_M := 0.09              ## an edge this near the house wall is on the house
const NEAR_HOUSE_M := 0.35        ## with no edge ON the wall, the nearest edge within this still counts
const SNAP_M := 0.2
const POST_SPACING_M := 2.4
const MIN_CLEAR_M := 2.1
const JOIST_SPACING_M := 0.4
const DEFAULT_ROOF_H := 2.4
const DEFAULT_PITCH := 10.0
const MIN_AREA_M2 := 0.5
const MIN_CLIMB_M := 0.1
const STAIR_W := 1.1
const STAIR_W_MIN := 0.6           ## HouseStair clamps its width to this and STAIR_W_MAX
const STAIR_W_MAX := 2.0
const MAX_RISER_CODE_M := 0.1969   ## IRC R311.7.5.1: 7 3/4 in
const MIN_TREAD_CODE_M := 0.254    ## IRC R311.7.5.2: 10 in
const MAX_FLIGHT_RISE_M := 3.658   ## IRC R311.7.3: 12 ft 3 in between landings
const HANDRAIL_MIN_M := 0.864      ## IRC R311.7.8.1: 34 in above the nosings ...
const HANDRAIL_MAX_M := 0.965      ## ... to 38 in
const HANDRAIL_RISERS := 4         ## a flight of four risers or more needs a handrail
const STAIR_EDGE_M := 0.05         ## a stair keeps this far in from the ends of its edge


# --- the list ---------------------------------------------------------------------

static func list(doc: Dictionary) -> Array:
	var v: Variant = doc.get("outdoor", [])
	return v if v is Array else []


static func has_any(doc: Dictionary) -> bool:
	return not list(doc).is_empty()


## The live object (edits go straight into the doc), {} when there is none.
static func find(doc: Dictionary, id: String) -> Dictionary:
	for o: Variant in list(doc):
		if o is Dictionary and str((o as Dictionary).get("id", "")) == id:
			return o
	return {}


static func poly_of(o: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q: Variant in o.get("poly", []):
		if q is Vector2:
			out.append(q)
		elif q is Array and (q as Array).size() >= 2:
			out.append(Vector2(float(q[0]), float(q[1])))
	return out


static func _pairs(poly: PackedVector2Array) -> Array:
	var out: Array = []
	for q in poly:
		out.append([snappedf(q.x, 0.001), snappedf(q.y, 0.001)])
	return out


static func _next_id(doc: Dictionary, prefix: String, ids: Array) -> String:
	var n := 1
	while ids.has("%s%d" % [prefix, n]):
		n += 1
	return "%s%d" % [prefix, n]


# --- levels -----------------------------------------------------------------------

## The storey an object is level with (0 = the ground storey).
static func level_of(doc: Dictionary, o: Dictionary) -> int:
	return clampi(int(o.get("storey", 0)), 0, maxi(HouseDoc.count(doc) - 1, 0))


## The outline of storey `si` (the ground storey's when there is none).
static func storey_poly(doc: Dictionary, si: int) -> PackedVector2Array:
	if si > 0 and si < HouseDoc.count(doc):
		var fp := HouseDoc.storey_footprint(doc, si)
		if fp.size() >= 3:
			return fp
	return HouseDoc.footprint(doc)


## The walls an object stands against: its own storey's outline.
static func house_poly(doc: Dictionary, o: Dictionary) -> PackedVector2Array:
	return storey_poly(doc, level_of(doc, o))


## Puts a deck or porch level with storey `si`'s floor (0 = back on the ground storey).
static func set_level(doc: Dictionary, id: String, si: int) -> bool:
	var o := find(doc, id)
	if o.is_empty():
		return false
	si = clampi(si, 0, maxi(HouseDoc.count(doc) - 1, 0))
	if si == 0:
		o.erase("storey")
	else:
		o["storey"] = si
	o["top_m"] = HouseDoc.storey_y(doc, si)
	refit_stairs(o)
	return true


# --- shapes -----------------------------------------------------------------------

## An axis-aligned rectangle between two corners, counter-clockwise.
static func rect(a: Vector2, b: Vector2) -> PackedVector2Array:
	var lo := Vector2(minf(a.x, b.x), minf(a.y, b.y))
	var hi := Vector2(maxf(a.x, b.x), maxf(a.y, b.y))
	return PackedVector2Array([lo, Vector2(hi.x, lo.y), hi, Vector2(lo.x, hi.y)])


## A polygon with its corners that lie within `tol` of the house outline moved
## onto it (so a deck drawn against a wall sits on the wall).
static func snap_poly(doc: Dictionary, poly: PackedVector2Array, tol: float = SNAP_M, si: int = 0) -> PackedVector2Array:
	var fp := storey_poly(doc, si)
	if fp.size() < 3:
		return poly
	var out := PackedVector2Array()
	for q in poly:
		var best := q
		var bd := tol
		for i in fp.size():
			var c := Geometry2D.get_closest_point_to_segment(q, fp[i], fp[(i + 1) % fp.size()])
			var d := q.distance_to(c)
			if d < bd:
				bd = d
				best = c
		out.append(best)
	return out


## The part of `poly` outside the house (the largest piece when the house cuts it in two).
static func clip_house(doc: Dictionary, poly: PackedVector2Array, si: int = 0) -> PackedVector2Array:
	var fp := storey_poly(doc, si)
	if fp.size() < 3:
		return poly
	var over := Geometry2D.intersect_polygons(poly, fp)
	var a := 0.0
	for r in over:
		a += absf(HouseGeo.area(r))
	if a < 0.05:
		return poly
	var best := PackedVector2Array()
	var best_a := 0.0
	for r in Geometry2D.clip_polygons(poly, fp):
		var ar := HouseGeo.area(r)
		if ar > best_a:         # a hole comes back with a negative area
			best_a = ar
			best = r
	return best if best.size() >= 3 else poly


static func edge_count(o: Dictionary) -> int:
	return (o.get("poly", []) as Array).size()


static func edge_frame(o: Dictionary, i: int) -> Dictionary:
	var poly := poly_of(o)
	var n := poly.size()
	if n < 3:
		return {}
	i = posmod(i, n)
	var p0 := poly[i]
	var p1 := poly[(i + 1) % n]
	var ln := p0.distance_to(p1)
	if ln < 1e-4:
		return {}
	var d := (p1 - p0) / ln
	return {"p0": p0, "p1": p1, "dir": d, "out": Vector2(d.y, -d.x), "len": ln}


## True when edge i stands on the house wall (nothing to guard, nowhere for a stair).
static func touches_house(doc: Dictionary, o: Dictionary, i: int) -> bool:
	var fp := house_poly(doc, o)
	var f := edge_frame(o, i)
	if fp.size() < 3 or f.is_empty():
		return false
	var p0: Vector2 = f["p0"]
	var p1: Vector2 = f["p1"]
	return HouseGeo.edge_dist(p0, fp) < TOUCH_M and HouseGeo.edge_dist(p1, fp) < TOUCH_M \
		and HouseGeo.edge_dist((p0 + p1) * 0.5, fp) < TOUCH_M


## Edges of an object that touch the house.
static func house_edges(doc: Dictionary, o: Dictionary) -> Array:
	var out: Array = []
	for i in edge_count(o):
		if touches_house(doc, o, i):
			out.append(i)
	if out.is_empty():
		# An object drawn to the wall's centre line (or left there when the wall got
		# thicker) still stands against the house: its nearest edge, within a wall's
		# thickness. Without this a porch lost its roof the next time roofs were derived.
		var fp := house_poly(doc, o)
		var best := -1
		var best_d := NEAR_HOUSE_M
		for i in edge_count(o):
			var f := edge_frame(o, i)
			if fp.size() < 3 or f.is_empty():
				continue
			var p0: Vector2 = f["p0"]
			var p1: Vector2 = f["p1"]
			var dmax := maxf(HouseGeo.edge_dist(p0, fp), maxf(HouseGeo.edge_dist(p1, fp), HouseGeo.edge_dist((p0 + p1) * 0.5, fp)))
			if dmax < best_d:
				best_d = dmax
				best = i
		if best >= 0:
			out.append(best)
	return out


static func floor_step(spec: Dictionary) -> float:
	return HouseInteriorBuilder.floor_step_m(spec)


# --- pools --------------------------------------------------------------------------

static func is_pool(o: Dictionary) -> bool:
	return str(o.get("kind", "")) == "pool"


static func pools(doc: Dictionary) -> Array:
	var out: Array = []
	for o: Dictionary in list(doc):
		if is_pool(o):
			out.append(o)
	return out


static func pool_depth(o: Dictionary) -> float:
	return clampf(float(o.get("depth_m", POOL_DEPTH_M)), 0.3, 4.0)


static func pool_coping(o: Dictionary) -> float:
	return clampf(float(o.get("coping_m", POOL_COPING_M)), 0.1, 1.0)


static func pool_apron(o: Dictionary) -> float:
	return clampf(float(o.get("apron_m", POOL_APRON_M)), 0.0, 6.0)


static func pool_liner(o: Dictionary) -> Color:
	return POOL_LINERS.get(str(o.get("liner", "blue")), POOL_LINERS["blue"])


## The water's height (in the plan's frame, like top_m).
static func pool_water_y(o: Dictionary) -> float:
	return float(o.get("top_m", 0.0)) - POOL_WATER_DROP_M


## The pool's outline grown `by` metres (square corners); the outline itself at 0.
static func pool_ring(o: Dictionary, by: float) -> PackedVector2Array:
	var p := HouseGeo.ccw(poly_of(o))
	if by <= 1e-4 or p.size() < 3:
		return p
	var grown := Geometry2D.offset_polygon(p, by, Geometry2D.JOIN_MITER)
	var best := p
	var area := 0.0
	for g: PackedVector2Array in grown:
		if absf(HouseGeo.area(g)) > area:
			area = absf(HouseGeo.area(g))
			best = HouseGeo.ccw(g)
	return best


## Height of the walking surface over the ground.
static func above_ground(o: Dictionary, fs: float) -> float:
	if str(o.get("kind", "deck")) == "pergola":
		return 0.0
	if str(o.get("kind", "deck")) == "garage":
		return fs + HouseGarage.floor_y(o, fs)
	return fs + float(o.get("top_m", 0.0))


static func top_y(o: Dictionary, fs: float) -> float:
	if str(o.get("kind", "deck")) == "pergola":
		return -fs + float(o.get("h_m", DEFAULT_ROOF_H))
	if str(o.get("kind", "deck")) == "garage":
		return HouseGarage.floor_y(o, fs)
	return float(o.get("top_m", 0.0))


# --- editing ----------------------------------------------------------------------

## Adds an object. `poly` is any polygon; it is made counter-clockwise and cut
## where it runs into the house. Returns the id, "" when it is too small.
## opts: top_m, h_m, board, shade, roof, pitch_deg.
static func add(doc: Dictionary, kind: String, poly: PackedVector2Array, opts: Dictionary = {}) -> String:
	if not KINDS.has(kind) or poly.size() < 3:
		return ""
	var lvl := clampi(int(opts.get("storey", 0)), 0, maxi(HouseDoc.count(doc) - 1, 0))
	var p := HouseGeo.ccw(clip_house(doc, poly, lvl))
	if absf(HouseGeo.area(p)) < MIN_AREA_M2:
		return ""
	if not doc.has("outdoor") or not doc["outdoor"] is Array:
		doc["outdoor"] = []
	var ids: Array = []
	for o: Variant in doc["outdoor"]:
		ids.append(str((o as Dictionary).get("id", "")))
	var o := {"id": _next_id(doc, "o", ids), "kind": kind, "poly": _pairs(p), "top_m": 0.0,
		"h_m": DEFAULT_ROOF_H, "rails": [], "stairs": [], "posts": true, "board": "wood",
		"shade": "slats" if kind == "pergola" else "none", "rafter_m": 0.5}
	if kind == "porch":
		o["roof"] = true
		o["pitch_deg"] = DEFAULT_PITCH
	if kind == "pool":
		o.erase("h_m")
		o.erase("shade")
		o.erase("rafter_m")
		o.erase("board")
		o["posts"] = false
		o["depth_m"] = POOL_DEPTH_M
		o["coping_m"] = POOL_COPING_M
		o["apron_m"] = POOL_APRON_M
		o["liner"] = "blue"
	for k: String in opts:
		if kind == "pool" and ["h_m", "shade", "rafter_m", "board", "storey", "roof", "pitch_deg"].has(k):
			continue
		o[k] = opts[k]
	if lvl > 0 and kind != "garage" and kind != "pergola" and kind != "pool":
		o["storey"] = lvl
		if not opts.has("top_m"):
			o["top_m"] = HouseDoc.storey_y(doc, lvl)
	else:
		o.erase("storey")
	(doc["outdoor"] as Array).append(o)
	if kind == "garage":
		HouseGarage.refresh(doc, str(o["id"]))
	return str(o["id"])


## Changes keys of an object. A new polygon must keep its corner count.
static func set_keys(doc: Dictionary, id: String, patch: Dictionary) -> bool:
	var o := find(doc, id)
	if o.is_empty():
		return false
	for k: String in patch:
		if k == "poly":
			var np: Variant = patch[k]
			var arr: Array = _pairs(np) if np is PackedVector2Array else (np as Array)
			if arr.size() != edge_count(o):
				return false
			o["poly"] = arr
		else:
			o[k] = patch[k]
	if str(o.get("kind", "")) == "garage":
		HouseGarage.refresh(doc, id, false)
	return true


static func move(doc: Dictionary, id: String, offset: Vector2) -> bool:
	var o := find(doc, id)
	if o.is_empty():
		return false
	var poly := poly_of(o)
	for i in poly.size():
		poly[i] += offset
	o["poly"] = _pairs(poly)
	if str(o.get("kind", "")) == "garage":
		HouseGarage.refresh(doc, id, false)
	return true


## Moves one corner. False (and nothing changes) when the shape would collapse.
static func move_vertex(doc: Dictionary, id: String, vi: int, to: Vector2) -> bool:
	var o := find(doc, id)
	if o.is_empty():
		return false
	if str(o.get("kind", "")) == "garage":
		return HouseGarage.move_corner(doc, id, vi, to)
	var poly := poly_of(o)
	if vi < 0 or vi >= poly.size():
		return false
	poly[vi] = to
	if HouseGeo.area(poly) < MIN_AREA_M2:
		return false
	o["poly"] = _pairs(poly)
	refit_stairs(o)
	return true


## Moves a whole edge across (along its outward normal): the two corners it joins.
static func move_edge(doc: Dictionary, id: String, ei: int, across: float) -> bool:
	var o := find(doc, id)
	if o.is_empty():
		return false
	var f := edge_frame(o, ei)
	if f.is_empty():
		return false
	var poly := poly_of(o)
	var n := poly.size()
	var i := posmod(ei, n)
	var off: Vector2 = (f["out"] as Vector2) * across
	poly[i] += off
	poly[(i + 1) % n] += off
	if HouseGeo.area(poly) < MIN_AREA_M2:
		return false
	o["poly"] = _pairs(poly)
	refit_stairs(o)
	if str(o.get("kind", "")) == "garage":
		HouseGarage.refresh(doc, id, false)
	return true


static func remove(doc: Dictionary, id: String) -> bool:
	var arr := list(doc)
	for i in arr.size():
		if str((arr[i] as Dictionary).get("id", "")) == id:
			if str((arr[i] as Dictionary).get("kind", "")) == "garage":
				HouseGarage.drop_link(doc, id)
			arr.remove_at(i)
			if arr.is_empty():
				doc.erase("outdoor")
			return true
	return false


## A stair on edge `edge`, centred `at` metres along it (< 0 = the middle).
## Returns its id, "" when the edge is on the house or too short.
static func add_stair(doc: Dictionary, id: String, edge: int, at: float = -1.0, w: float = STAIR_W,
		shape: String = "straight") -> String:
	var o := find(doc, id)
	if o.is_empty() or str(o["kind"]) == "pergola" or str(o["kind"]) == "garage" or is_pool(o):
		return ""
	var f := edge_frame(o, edge)
	if f.is_empty() or touches_house(doc, o, edge):
		return ""
	var ln: float = f["len"]
	# a short edge takes a narrower stair, down to the narrowest one
	w = minf(clampf(w, STAIR_W_MIN, STAIR_W_MAX), ln - STAIR_EDGE_M * 2.0)
	if w < STAIR_W_MIN - 1e-6:
		return ""
	var ids: Array = []
	for s: Variant in o.get("stairs", []):
		ids.append(str((s as Dictionary).get("id", "")))
	var sid := _next_id(doc, "s", ids)
	if not o.get("stairs") is Array:
		o["stairs"] = []
	var st := {"id": sid, "edge": posmod(edge, edge_count(o)), "at": ln * 0.5 if at < 0.0 else at,
		"w": w, "shape": shape if SHAPES.has(shape) else "straight", "turn": "left"}
	clamp_stair(o, st)
	(o["stairs"] as Array).append(st)
	return sid


static func find_stair(o: Dictionary, sid: String) -> Dictionary:
	for s: Variant in o.get("stairs", []):
		if s is Dictionary and str((s as Dictionary).get("id", "")) == sid:
			return s
	return {}


static func set_stair_keys(doc: Dictionary, id: String, sid: String, patch: Dictionary) -> bool:
	var o := find(doc, id)
	var st := find_stair(o, sid)
	if st.is_empty():
		return false
	for k: String in patch:
		st[k] = patch[k]
	clamp_stair(o, st)
	return true


## Keeps a stair on its edge: its width in range and inside the edge's length, its
## centre far enough in that the whole width stays on the edge. False when the edge
## cannot hold even the narrowest stair.
static func clamp_stair(o: Dictionary, st: Dictionary) -> bool:
	var f := edge_frame(o, int(st.get("edge", -1)))
	if f.is_empty():
		return false
	var ln: float = f["len"]
	var w := clampf(float(st.get("w", STAIR_W)), STAIR_W_MIN, STAIR_W_MAX)
	w = minf(w, ln - STAIR_EDGE_M * 2.0)
	if w < STAIR_W_MIN - 1e-6:
		return false
	st["w"] = snappedf(w, 0.01)
	var a := clampf(float(st.get("at", ln * 0.5)), w * 0.5 + STAIR_EDGE_M, ln - w * 0.5 - STAIR_EDGE_M)
	st["at"] = snappedf(a, 0.01)
	return true


## After a corner or an edge moved: every stair is brought back onto its edge, and a
## stair whose edge became too short for one is taken away.
static func refit_stairs(o: Dictionary) -> void:
	var arr: Array = o.get("stairs", [])
	var i := arr.size() - 1
	while i >= 0:
		if not clamp_stair(o, arr[i] as Dictionary):
			arr.remove_at(i)
		i -= 1


## Slides a stair along its edge: its centre `at` metres from the edge's start.
static func move_stair(doc: Dictionary, id: String, sid: String, at: float) -> bool:
	return set_stair_keys(doc, id, sid, {"at": at})


## Moves a stair to the edge of its deck nearest plan point `p` (any edge off the
## house that is long enough for the narrowest stair), at the spot nearest `p`.
## Its own edge keeps it until another is `keep_m` nearer, so it does not flip
## at a corner. A shorter edge narrows it. False when nothing changed.
static func move_stair_near(doc: Dictionary, id: String, sid: String, p: Vector2, keep_m: float = 0.15) -> bool:
	var o := find(doc, id)
	var st := find_stair(o, sid)
	if st.is_empty():
		return false
	var cur := int(st.get("edge", -1))
	var best := -1
	var best_d := INF
	var best_at := 0.0
	for i in edge_count(o):
		var f := edge_frame(o, i)
		if f.is_empty() or float(f["len"]) < STAIR_W_MIN + STAIR_EDGE_M * 2.0 or touches_house(doc, o, i):
			continue
		var c := Geometry2D.get_closest_point_to_segment(p, f["p0"], f["p1"])
		var d := p.distance_to(c) - (keep_m if i == cur else 0.0)
		if d < best_d:
			best_d = d
			best = i
			best_at = (c - (f["p0"] as Vector2)).dot(f["dir"] as Vector2)
	if best < 0:
		return false
	var patch := {"edge": best, "at": best_at}
	if best != cur:
		# its wanted width comes back when the edge has room for it
		patch["w"] = float(st.get("w_want", st.get("w", STAIR_W)))
		if not st.has("w_want"):
			st["w_want"] = float(st.get("w", STAIR_W))
	return set_stair_keys(doc, id, sid, patch)


## Puts a stair in the middle of the next side of its deck that can take one.
static func next_stair_side(doc: Dictionary, id: String, sid: String) -> bool:
	var o := find(doc, id)
	var st := find_stair(o, sid)
	if st.is_empty():
		return false
	var n := edge_count(o)
	var cur := int(st.get("edge", 0))
	for k in range(1, n):
		var i := posmod(cur + k, n)
		var f := edge_frame(o, i)
		if f.is_empty() or float(f["len"]) < STAIR_W_MIN + STAIR_EDGE_M * 2.0 or touches_house(doc, o, i):
			continue
		if not st.has("w_want"):
			st["w_want"] = float(st.get("w", STAIR_W))
		return set_stair_keys(doc, id, sid, {"edge": i, "at": float(f["len"]) * 0.5, "w": float(st["w_want"])})
	return false


## Sets a stair's width, its centre staying where it is (as far as the edge allows).
static func set_stair_width(doc: Dictionary, id: String, sid: String, w: float) -> bool:
	return set_stair_keys(doc, id, sid, {"w": w, "w_want": w})


## The stretch of its edge a stair takes: [from, to] metres along the edge. The
## deck's guard leaves exactly this gap.
static func stair_gap(st: Dictionary) -> Array:
	var half := clampf(float(st.get("w", STAIR_W)), STAIR_W_MIN, STAIR_W_MAX) * 0.5
	return [float(st.get("at", 0.0)) - half, float(st.get("at", 0.0)) + half]


## The best edge of an object for a stair: the longest edge off the house whose stair
## runs into nothing; "" when there is none. {i, at} of the edge middle.
static func best_stair_edge(doc: Dictionary, spec: Dictionary, id: String, w: float = STAIR_W) -> Dictionary:
	var o := find(doc, id)
	if o.is_empty() or str(o.get("kind", "deck")) == "pergola" or is_pool(o):
		return {}
	var fs := floor_step(spec)
	var order: Array = []
	for i in edge_count(o):
		var f := edge_frame(o, i)
		if f.is_empty() or touches_house(doc, o, i) or float(f["len"]) < w + STAIR_EDGE_M * 2.0 + 0.05:
			continue
		order.append([float(f["len"]), i])
	order.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	var fallback := {}
	for e: Array in order:
		var i: int = e[1]
		var f2 := edge_frame(o, i)
		var probe := {"id": "_probe", "edge": i, "at": float(f2["len"]) * 0.5, "w": w, "shape": "straight", "turn": "left"}
		var sol := _solve_stair(doc, o, probe, maxf(above_ground(o, fs), MIN_CLIMB_M), "straight", "left")
		if fallback.is_empty():
			fallback = {"i": i, "at": float(f2["len"]) * 0.5}
		if not sol.is_empty() and not _stair_hits(doc, o, sol):
			return {"i": i, "at": float(f2["len"]) * 0.5}
	return fallback


static func remove_stair(doc: Dictionary, id: String, sid: String) -> bool:
	var o := find(doc, id)
	var arr: Array = o.get("stairs", [])
	for i in arr.size():
		if str((arr[i] as Dictionary).get("id", "")) == sid:
			arr.remove_at(i)
			return true
	return false


# --- stairs -----------------------------------------------------------------------

## The stair of a deck solved for the climb from the ground to the deck: a
## HouseStair.solve record placed so its last step is the deck's edge. {} when
## the deck stands under MIN_CLIMB_M over the ground or the edge is gone.
## `spec` supplies the foundation (the floor's height over the ground).
static func stair_solved(doc: Dictionary, spec: Dictionary, id: String, sid: String) -> Dictionary:
	return stair_solved_fs(doc, floor_step(spec), id, sid)


static func stair_solved_fs(doc: Dictionary, fs: float, id: String, sid: String) -> Dictionary:
	var o := find(doc, id)
	if o.is_empty():
		return {}
	var st := find_stair(o, sid)
	if st.is_empty():
		return {}
	var climb := above_ground(o, fs)
	if climb < MIN_CLIMB_M:
		return {}
	var shape := str(st.get("shape", "straight"))
	var turn := str(st.get("turn", "left"))
	var sol := _solve_stair(doc, o, st, climb, shape, turn)
	if sol.is_empty():
		return {}
	# A straight flight that is too tall for one run, or runs into something, turns
	# or lands instead: the first of these that is clear (and why is said in `auto`).
	if shape == "straight":
		var tall := climb > MAX_FLIGHT_RISE_M + 1e-6
		if tall or _stair_hits(doc, o, sol):
			var first := {}
			for cand: Array in [["landing", "left"], ["l", "left"], ["l", "right"], ["u", "left"], ["u", "right"]]:
				var s2 := _solve_stair(doc, o, st, climb, str(cand[0]), str(cand[1]))
				if s2.is_empty():
					continue
				if first.is_empty():
					first = s2
					first["auto_shape"] = str(cand[0])
				if not _stair_hits(doc, o, s2):
					sol = s2
					sol["auto_shape"] = str(cand[0])
					break
			if tall and str(sol.get("auto_shape", "")) == "" and not first.is_empty():
				sol = first
	sol["climb"] = climb
	return sol


## One HouseStair record solved for the climb, placed so its last riser lands on the
## stair's edge point and it leaves the deck outward.
static func _solve_stair(doc: Dictionary, o: Dictionary, st: Dictionary, climb: float, shape: String, turn: String) -> Dictionary:
	var f := edge_frame(o, int(st.get("edge", -1)))
	if f.is_empty():
		return {}
	var rec := {"shape": shape, "turn": turn,
		"width_m": clampf(float(st.get("w", STAIR_W)), STAIR_W_MIN, STAIR_W_MAX), "at": [0.0, 0.0], "yaw_deg": 0.0}
	var s0 := HouseStair.solve(rec, climb, 0.0)
	var into: Vector2 = -(f["out"] as Vector2)
	rec["yaw_deg"] = rad_to_deg(into.angle() - (s0["top_dir"] as Vector2).angle())
	var s1 := HouseStair.solve(rec, climb, 0.0)
	var target: Vector2 = (f["p0"] as Vector2) + (f["dir"] as Vector2) * float(st.get("at", 0.0))
	var at := target - (s1["top"] as Vector2)
	rec["at"] = [at.x, at.y]
	var sol := HouseStair.solve(rec, climb, 0.0)
	sol["edge_pt"] = target
	return sol


## True when the stair's footprint runs into the house or into its own deck.
static func _stair_hits(doc: Dictionary, o: Dictionary, sol: Dictionary) -> bool:
	var fp := HouseDoc.footprint(doc)
	var own := HouseGeo.ccw(poly_of(o))
	for fpoly: PackedVector2Array in sol.get("footprint", []):
		for other: PackedVector2Array in [fp, own]:
			if other.size() < 3:
				continue
			var hit := 0.0
			for r in Geometry2D.intersect_polygons(fpoly, other):
				hit += absf(HouseGeo.area(r))
			if hit > 0.05:
				return true
	return false


## Where a stair meets the ground, for the people who walk to it: the bottom of the
## first flight (on the ground), the deck edge it climbs to, its width and climb.
## {} when the stair has no solve (the deck stands at the ground).
static func stair_entry(doc: Dictionary, fs: float, id: String, sid: String) -> Dictionary:
	var sol := stair_solved_fs(doc, fs, id, sid)
	if sol.is_empty():
		return {}
	return {"foot": sol["bottom"], "foot_dir": sol["bottom_dir"], "top": sol["top"], "width": float(sol["width"]),
		"climb": float(sol["climb"]), "id": id, "sid": sid}


# --- rails ------------------------------------------------------------------------

## Which edges get a rail by the rule: every edge off the house when the walking
## surface stands GUARD_DROP_M or more over the ground (deck and porch only).
static func default_rails(doc: Dictionary, spec: Dictionary, id: String) -> Array:
	return _default_rails(doc, floor_step(spec), find(doc, id))


static func _default_rails(doc: Dictionary, fs: float, o: Dictionary) -> Array:
	var out: Array = []
	var need := not o.is_empty() and str(o.get("kind", "deck")) != "pergola" and str(o.get("kind", "deck")) != "garage" \
		and not is_pool(o) and above_ground(o, fs) >= GUARD_DROP_M - 1e-6
	for i in edge_count(o):
		out.append(need and not touches_house(doc, o, i))
	return out


## The rails of an object as drawn: its own list, else the rule.
static func rails_of(doc: Dictionary, fs: float, o: Dictionary) -> Array:
	if str(o.get("kind", "deck")) == "pergola" or str(o.get("kind", "deck")) == "garage" or is_pool(o):
		return []
	var own: Variant = o.get("rails", [])
	if own is Array and (own as Array).size() == edge_count(o) and not (own as Array).is_empty():
		var out: Array = []
		for v: Variant in own:
			out.append(bool(v))
		return out
	return _default_rails(doc, fs, o)


## The runs of rail: [[p, q]] in plan, each edge with a rail minus the width of
## every stair that meets it.
static func rail_runs(doc: Dictionary, fs: float, o: Dictionary) -> Array:
	var rails := rails_of(doc, fs, o)
	var out: Array = []
	for i in rails.size():
		if not bool(rails[i]):
			continue
		var f := edge_frame(o, i)
		if f.is_empty():
			continue
		var cuts: Array = []
		for s: Variant in o.get("stairs", []):
			var st := s as Dictionary
			if posmod(int(st["edge"]), rails.size()) == i:
				cuts.append(stair_gap(st))
		cuts.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
		var cursor := 0.0
		var ln: float = f["len"]
		for c: Array in cuts:
			if float(c[0]) - cursor > 0.05:
				out.append([(f["p0"] as Vector2) + (f["dir"] as Vector2) * cursor,
					(f["p0"] as Vector2) + (f["dir"] as Vector2) * float(c[0])])
			cursor = maxf(cursor, float(c[1]))
		if ln - cursor > 0.05:
			out.append([(f["p0"] as Vector2) + (f["dir"] as Vector2) * cursor, f["p1"]])
	return out


# --- framing ----------------------------------------------------------------------

## The long axis of the polygon: its longest edge's direction.
static func axis_of(poly: PackedVector2Array) -> Vector2:
	var best := Vector2.RIGHT
	var bl := 0.0
	for i in poly.size():
		var d := poly[(i + 1) % poly.size()] - poly[i]
		if d.length() > bl:
			bl = d.length()
			best = d.normalized()
	return best


## [tmin, tmax] where the line origin + t * dir is inside the polygon (a convex
## shape; a notched one is spanned across the notch). [] when it misses.
static func _line_span(poly: PackedVector2Array, origin: Vector2, dir: Vector2) -> Array:
	var lo := INF
	var hi := -INF
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var e := b - a
		var den := dir.cross(e)
		if absf(den) < 1e-9:
			continue
		var w := a - origin
		var t := w.cross(e) / den
		var u := w.cross(dir) / den
		if u >= -1e-6 and u <= 1.0 + 1e-6:
			lo = minf(lo, t)
			hi = maxf(hi, t)
	return [lo, hi] if lo < hi - 1e-4 else []


## Every stretch of the line origin + t * dir that lies inside the polygon:
## [[t0, t1], ...] in order. An L or U shape gives two where the line crosses the notch.
static func line_spans(poly: PackedVector2Array, origin: Vector2, dir: Vector2) -> Array:
	var ts: Array = []
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var e := b - a
		var den := dir.cross(e)
		if absf(den) < 1e-9:
			continue
		var w := a - origin
		var u := w.cross(dir) / den
		# half-open: a line through a corner counts that corner once
		if u >= 0.0 and u < 1.0:
			ts.append(w.cross(e) / den)
	ts.sort()
	var out: Array = []
	var k := 0
	while k + 1 < ts.size():
		if float(ts[k + 1]) - float(ts[k]) > 1e-4:
			out.append([ts[k], ts[k + 1]])
		k += 2
	return out


## Parallel lines across the short side every `spacing`: [[p, q]] in plan.
static func cross_lines(poly: PackedVector2Array, spacing: float) -> Array:
	var out: Array = []
	if poly.size() < 3 or spacing < 0.05:
		return out
	var ax := axis_of(poly)
	var across := Vector2(-ax.y, ax.x)
	var lo := INF
	var hi := -INF
	for q in poly:
		lo = minf(lo, q.dot(ax))
		hi = maxf(hi, q.dot(ax))
	var n := maxi(int(floor((hi - lo) / spacing)), 1)
	var step := (hi - lo) / float(n)
	for k in range(0, n + 1):
		var s := lo + step * float(k)
		# the first and last lines lie along an edge: just inside it
		var origin := ax * (s + (0.01 if k == 0 else (-0.01 if k == n else 0.0)))
		var spans := line_spans(poly, origin, across)
		if spans.is_empty():
			var span := _line_span(poly, origin, across)
			if span.is_empty():
				continue
			spans = [span]
		for sp: Array in spans:
			out.append([origin + across * float(sp[0]), origin + across * float(sp[1])])
	return out


## Floor joists of a deck or porch: across the short side, 0.4 m apart.
static func joists(o: Dictionary) -> Array:
	return cross_lines(poly_of(o), JOIST_SPACING_M)


## Rafters of a pergola (or its shade rails), `rafter_m` apart.
static func rafters(o: Dictionary) -> Array:
	return cross_lines(poly_of(o), clampf(float(o.get("rafter_m", 0.5)), 0.15, 1.5))


## Post positions (plan): under a deck or porch roof and a pergola, along the
## edges off the house, none nearer than TOUCH_M to the house wall (those are
## carried by it) and one at each stair-free corner.
## The widest gap between two posts along a free edge: `post_gap_m` on the object, else
## POST_SPACING_M (a trellis over a garage door spans it with a post at each end).
static func post_gap(o: Dictionary) -> float:
	var g := float(o.get("post_gap_m", 0.0))
	return clampf(g, 0.6, 12.0) if g > 0.0 else POST_SPACING_M


static func posts(doc: Dictionary, o: Dictionary) -> Array:
	var out: Array = []
	if not bool(o.get("posts", true)) or str(o.get("kind", "")) == "garage" or is_pool(o):
		return out
	var fp := house_poly(doc, o)
	# an upper deck: no post comes down through the storeys under it
	var under: Array = []
	for lv in level_of(doc, o):
		var lp := HouseDoc.storey_footprint(doc, lv)
		if lp.size() >= 3:
			under.append(lp)
	var poly := poly_of(o)
	var n := poly.size()
	for i in n:
		if touches_house(doc, o, i):
			continue
		var f := edge_frame(o, i)
		var cnt := maxi(int(ceil(float(f["len"]) / post_gap(o) - 1e-6)), 1)
		for k in range(0, cnt + 1):
			var q: Vector2 = (f["p0"] as Vector2) + (f["dir"] as Vector2) * (float(f["len"]) * float(k) / float(cnt))
			if fp.size() >= 3 and HouseGeo.edge_dist(q, fp) < TOUCH_M:
				continue
			var inside := false
			for lp2: PackedVector2Array in under:
				if Geometry2D.is_point_in_polygon(q, lp2) or HouseGeo.edge_dist(q, lp2) < TOUCH_M:
					inside = true
					break
			if inside:
				continue
			var dup := false
			for e: Vector2 in out:
				if e.distance_to(q) < 0.1:
					dup = true
					break
			if not dup:
				out.append(q)
	return out


## The columns a roofed porch always has: the header over its free edges rests on a
## post at each free corner, even with the "posts" switch off (that switch is about
## the posts between them). A corner on the house wall is carried by the wall.
static func roof_corner_posts(doc: Dictionary, o: Dictionary) -> Array:
	var out: Array = []
	if str(o.get("kind", "")) != "porch" or not bool(o.get("roof", true)):
		return out
	var fp := house_poly(doc, o)
	var poly := HouseGeo.ccw(poly_of(o))
	var n := poly.size()
	for i in n:
		# a corner is carried when both of its edges lie on the house
		var e0 := (i + n - 1) % n
		if touches_house(doc, o, i) and touches_house(doc, o, e0):
			continue
		var q := poly[i]
		if fp.size() >= 3 and HouseGeo.edge_dist(q, fp) < TOUCH_M:
			continue
		out.append(q)
	return out


## The posts a porch roof stands on: its posts, else just the corners.
static func roof_posts(doc: Dictionary, o: Dictionary) -> Array:
	var ps := posts(doc, o)
	return ps if not ps.is_empty() else roof_corner_posts(doc, o)


## The top surface of a porch's roof at plan point q (house frame), from the derived
## piece: its low eave rising toward the house at the piece's slope. NAN with no roof.
static func porch_roof_y(doc: Dictionary, o: Dictionary, q: Vector2, wall_top: float) -> float:
	for pc: Dictionary in porch_pieces(doc, wall_top):
		if str(pc.get("outdoor_id", "")) != str(o.get("id", "")):
			continue
		var a := Vector2(pc["a"][0], pc["a"][1])
		var b := Vector2(pc["b"][0], pc["b"][1])
		var d := (b - a).normalized()
		var nrm := Vector2(-d.y, d.x)
		var s := (q - a).dot(nrm)
		if str(pc.get("shape", "")) != "skillion":
			# a gable: from its eaves (base_y, half a width off the ridge) up to the ridge
			var half := float(pc["w"][0])
			return float(pc["base_y"]) + clampf(half - absf(s), 0.0, half) * tan(deg_to_rad(float(pc["pitch"][0])))
		return float(pc["base_y"]) + clampf(float(pc["slope"]) * s, 0.0, float(pc["rise"]))
	return NAN


# --- picking ----------------------------------------------------------------------

## What is under plan point p: {kind: "outdoor", id, part vertex | edge | stair | body, i or sid}.
## Corners first, then stairs, then edges, then the body.
static func pick(doc: Dictionary, p: Vector2, tol: float = 0.15, spec: Dictionary = {}) -> Dictionary:
	var fs := floor_step(spec) if not spec.is_empty() else 0.35
	var best := {}
	var arr := list(doc)
	for k in range(arr.size() - 1, -1, -1):
		var o: Dictionary = arr[k]
		var poly := poly_of(o)
		for i in poly.size():
			if p.distance_to(poly[i]) <= tol:
				return {"kind": "outdoor", "id": str(o["id"]), "part": "vertex", "i": i}
	for k in range(arr.size() - 1, -1, -1):
		var o: Dictionary = arr[k]
		for s: Variant in o.get("stairs", []):
			var sol := stair_solved_fs(doc, fs, str(o["id"]), str((s as Dictionary)["id"]))
			for fpoly: PackedVector2Array in sol.get("footprint", []):
				if Geometry2D.is_point_in_polygon(p, fpoly):
					return {"kind": "outdoor", "id": str(o["id"]), "part": "stair", "sid": str((s as Dictionary)["id"])}
	for k in range(arr.size() - 1, -1, -1):
		var o: Dictionary = arr[k]
		var poly := poly_of(o)
		for i in poly.size():
			var c := Geometry2D.get_closest_point_to_segment(p, poly[i], poly[(i + 1) % poly.size()])
			if p.distance_to(c) <= tol and not touches_house(doc, o, i):
				return {"kind": "outdoor", "id": str(o["id"]), "part": "edge", "i": i}
	for k in range(arr.size() - 1, -1, -1):
		var o: Dictionary = arr[k]
		if Geometry2D.is_point_in_polygon(p, poly_of(o)):
			best = {"kind": "outdoor", "id": str(o["id"]), "part": "body"}
			break
	return best


# --- checks -----------------------------------------------------------------------

## [{level, text, id}] for the whole outdoor set.
static func check(doc: Dictionary, spec: Dictionary) -> Array:
	var out: Array = []
	var fs := floor_step(spec)
	var fp := HouseDoc.footprint(doc)
	if has_any(doc) and float(spec.get("skirt_m", 0.0)) > 0.5:
		out.append({"level": "warn", "text": "The house stands high on its foundation: decks and stairs meet it %s up, so they are tall." % HousePlanEdit.format_length(fs), "id": ""})
	for o: Dictionary in list(doc):
		var id := str(o["id"])
		var kind := str(o["kind"])
		var label := "%s %s" % [kind.capitalize(), id]
		var poly := poly_of(o)
		if fp.size() >= 3:
			var over := 0.0
			for r in Geometry2D.intersect_polygons(poly, fp):
				over += absf(HouseGeo.area(r))
			if over > 0.1:
				out.append({"level": "error", "text": "%s is inside the house: move it out against a wall." % label, "id": id})
		if kind == "garage" or kind == "pool":
			continue
		if kind != "pergola":
			var rails := rails_of(doc, fs, o)
			var dropped := above_ground(o, fs) >= GUARD_DROP_M - 1e-6
			if dropped:
				for i in rails.size():
					if not bool(rails[i]) and not touches_house(doc, o, i) and not _stair_on_edge(o, i):
						out.append({"level": "error", "text": "%s has an open edge %s over the ground with no rail (a guard is needed over %s)." % [
							label, HousePlanEdit.format_length(above_ground(o, fs)), HousePlanEdit.format_length(GUARD_DROP_M)], "id": id})
						break
			for s: Variant in o.get("stairs", []):
				var sol := stair_solved_fs(doc, fs, id, str((s as Dictionary)["id"]))
				if sol.is_empty():
					continue
				var hit_wall := false
				for fpoly: PackedVector2Array in sol.get("footprint", []):
					var hit := 0.0
					if fp.size() >= 3:
						for r in Geometry2D.intersect_polygons(fpoly, fp):
							hit += absf(HouseGeo.area(r))
					if hit > 0.05:
						hit_wall = true
						break
				if hit_wall:
					var why := ""
					if str((s as Dictionary).get("shape", "straight")) == "straight":
						why = " There is no room to turn or land it either: move it to another edge." if str(sol.get("auto_shape", "")) != "" or float(sol.get("climb", 0.0)) > MAX_FLIGHT_RISE_M else " Move it to another edge."
					out.append({"level": "error", "text": "A stair of %s runs into a wall.%s" % [label, why], "id": id})
				if float(sol.get("riser", 0.0)) > MAX_RISER_CODE_M + 1e-6:
					out.append({"level": "error", "text": "A stair of %s has risers over 7 3/4 in (%s)." % [label, HousePlanEdit.format_length(float(sol["riser"]))], "id": id})
				if float(sol.get("tread", 1.0)) < MIN_TREAD_CODE_M - 1e-6:
					out.append({"level": "error", "text": "A stair of %s has treads under 10 in (%s)." % [label, HousePlanEdit.format_length(float(sol["tread"]))], "id": id})
				if str(sol.get("auto_shape", "")) != "" and not hit_wall:
					out.append({"level": "warn", "text": "The stair of %s %s: one straight flight %s (%s climb)." % [label,
						"has a landing" if str(sol["auto_shape"]) == "landing" else "turns",
						"would be too tall (over 12 ft between landings)" if float(sol["climb"]) > MAX_FLIGHT_RISE_M else "ran into something",
						HousePlanEdit.format_length(float(sol["climb"]))], "id": id})
			if kind == "porch" and bool(o.get("roof", true)):
				var clear := float(o.get("h_m", DEFAULT_ROOF_H))
				if clear < MIN_CLEAR_M:
					out.append({"level": "warn", "text": "The roof of %s is only %s over its floor: under %s you bump your head." % [
						label, HousePlanEdit.format_length(clear), HousePlanEdit.format_length(MIN_CLEAR_M)], "id": id})
		else:
			if float(o.get("h_m", DEFAULT_ROOF_H)) < MIN_CLEAR_M:
				out.append({"level": "warn", "text": "%s stands only %s high: under %s you bump your head." % [
					label, HousePlanEdit.format_length(float(o.get("h_m", 0.0))), HousePlanEdit.format_length(MIN_CLEAR_M)], "id": id})
	out.append_array(HouseGarage.checks(doc, spec))
	return out


static func _stair_on_edge(o: Dictionary, i: int) -> bool:
	for s: Variant in o.get("stairs", []):
		if posmod(int((s as Dictionary)["edge"]), edge_count(o)) == i:
			return true
	return false


# --- the porch roof ---------------------------------------------------------------

## The roof pieces of every porch with a roof: a one-sloped piece (kind "porch")
## from the porch's outer edge up toward the house, its low eave `h_m` over the
## porch floor and its high edge held under the wall top. They are derived: the
## doc keeps the porch, never the pieces.
##
## `roof_shape: "gable"` on the porch makes it a gable instead, its ridge square to the
## house wall and run up into the house roof (a valley each side), its open end over
## the porch's outer edge. `h_m` is then the eave height.
const PORCH_ROOFS := ["", "gable"]
const PORCH_GABLE_PITCH := 24.0
## What a porch's or pergola's frame is made of: "" the painted columns, else timber.
const FRAMES := ["", "wood", "dark", "grey"]


static func is_gable_porch(o: Dictionary) -> bool:
	return str(o.get("kind", "")) == "porch" and str(o.get("roof_shape", "")) == "gable"


static func porch_pieces(doc: Dictionary, wall_top: float, house_pitch_deg: float = 28.0) -> Array:
	var out: Array = []
	for o: Dictionary in list(doc):
		if str(o["kind"]) != "porch" or not bool(o.get("roof", true)):
			continue
		var hes := house_edges(doc, o)
		if hes.is_empty():
			continue
		var poly := poly_of(o)
		var n := poly.size()
		# the house edge and the opposite (outer) edge: the one farthest from it
		var he: int = hes[0]
		var hf := edge_frame(o, he)
		var toward_house: Vector2 = hf["out"]       # the house edge's outward normal points at the house
		# the extent of the porch along `toward_house`, and the span along the house edge
		var d: Vector2 = hf["dir"]
		var lo_n := INF
		var hi_n := -INF
		var lo_t := INF
		var hi_t := -INF
		for q in poly:
			lo_n = minf(lo_n, q.dot(toward_house))
			hi_n = maxf(hi_n, q.dot(toward_house))
			lo_t = minf(lo_t, q.dot(d))
			hi_t = maxf(hi_t, q.dot(d))
		var depth := hi_n - lo_n
		if depth < 0.5:
			continue
		# a->b along the outer edge, direction such that its left normal points at the house
		var a := d * lo_t + toward_house * (lo_n + 0.3)
		var b := d * hi_t + toward_house * (lo_n + 0.3)
		var nrm := Vector2(-d.y, d.x)
		if nrm.dot(toward_house) < 0.0:
			var tmp := a
			a = b
			b = tmp
		var low := float(o.get("top_m", 0.0)) + float(o.get("h_m", DEFAULT_ROOF_H))
		if is_gable_porch(o):
			var half := (hi_t - lo_t) * 0.5
			var gp := clampf(float(o.get("pitch_deg", PORCH_GABLE_PITCH)), 5.0, 45.0)
			var apex := low + half * tan(deg_to_rad(gp))
			var ext := 0.3
			if apex > wall_top:
				ext = clampf((apex - wall_top) / maxf(tan(deg_to_rad(house_pitch_deg)), 0.15), 0.4, 8.0)
			var mid := d * ((lo_t + hi_t) * 0.5)
			var ga := mid + toward_house * (hi_n + ext)
			var gb := mid + toward_house * lo_n
			out.append({"id": "po_" + str(o["id"]), "a": [ga.x, ga.y], "b": [gb.x, gb.y],
				"w": [half, half], "pitch": [gp, gp], "ends": ["join", "gable"], "clip": [0.35, 0.35],
				"eave_m": 0.3, "kind": "porch", "auto": true, "storey": 0, "base_y": low,
				"outdoor_id": str(o["id"])})
			continue
		var reach := maxf(depth - 0.3, 0.3)
		var want := tan(deg_to_rad(clampf(float(o.get("pitch_deg", DEFAULT_PITCH)), 2.0, 30.0)))
		var cap := maxf((wall_top - 0.25 - low) / reach, 0.03)
		var slope := minf(want, cap)
		out.append({"id": "po_" + str(o["id"]), "a": [a.x, a.y], "b": [b.x, b.y], "w": [reach, 0.3],
			"pitch": [10.0, 10.0], "ends": ["gable", "gable"], "clip": [0.35, 0.35], "eave_m": 0.0,
			"kind": "porch", "auto": true, "storey": 0, "base_y": low, "shape": "skillion",
			"slope": slope, "rise": slope * reach, "outdoor_id": str(o["id"])})
	return out


# --- the old porch, steps and columns ----------------------------------------------

## True when a spec still carries facade porch / steps elements this file replaces.
static func needs_migration(spec: Dictionary) -> bool:
	for e: Variant in spec.get("elements", []):
		if e is Dictionary and ["porch", "steps"].has(BuildingFeatures.element_type(e)):
			return true
	return false


## Turns the facade's porch, steps and the columns standing in a porch into plan
## objects: a porch for each porch element (rails on its open edges when the
## element had a rail, a roof when it had one), a stair on its outer edge for
## steps that stand in it, a small landing deck with its stair for steps that
## stand alone. The porch floor is level with the house floor. Columns inside a
## migrated porch go (the porch has posts); lights, doors, windows and other
## columns stay. Returns {doc, elements, count}; the inputs are not changed.
static func migrate(spec: Dictionary, doc: Dictionary) -> Dictionary:
	var elements: Array = spec.get("elements", []) if spec.get("elements") is Array else []
	var out_doc := doc.duplicate(true)
	if not needs_migration(spec):
		return {"doc": out_doc, "elements": elements.duplicate(true), "count": 0}
	var rp := BuildingBuilder.resolve_building_params(BuildingFeatures.record_for(spec), spec)
	var ring: PackedVector2Array = rp["poly"]
	var made := 0
	var porches: Array = []                  # {id, edge (spec), u0, u1, he_frame}
	var gone: Dictionary = {}                # element index -> true
	for k in elements.size():
		if not elements[k] is Dictionary:
			continue
		var e: Dictionary = elements[k]
		if BuildingFeatures.element_type(e) != "porch":
			continue
		var f := BuildingBuilder._edge_frame(ring, int(e.get("edge", 0)))
		if not bool(f.get("ok", false)):
			continue
		var ln: float = f["len"]
		var w := float(e.get("w_m", 0.0))
		if w < 0.3:
			w = maxf(ln - 1.0, 0.8)
		w = clampf(w, 0.6, maxf(ln - 0.2, 0.6))
		var u := clampf(float(e.get("u_m", ln * 0.5)), w * 0.5, maxf(ln - w * 0.5, w * 0.5))
		var depth := clampf(float(e.get("depth_m", 2.0)), 0.6, 4.0)
		var p0: Vector2 = f["p0"]
		var dir: Vector2 = f["dir"]
		var outv: Vector2 = f["out"]
		var a := p0 + dir * (u - w * 0.5)
		var b := p0 + dir * (u + w * 0.5)
		var poly := snap_poly(out_doc, PackedVector2Array([a, b, b + outv * depth, a + outv * depth]), 0.35)
		var id := add(out_doc, "porch", poly, {"roof": bool(e.get("roof", true)), "top_m": 0.0})
		if id == "":
			continue
		var o := find(out_doc, id)
		var rails: Array = []
		var want_rail := bool(e.get("rail", true))
		for i in edge_count(o):
			rails.append(want_rail and not touches_house(out_doc, o, i))
		o["rails"] = rails
		porches.append({"id": id, "u0": u - w * 0.5, "u1": u + w * 0.5, "edge": int(e.get("edge", 0)),
			"p0": p0, "dir": dir, "out": outv, "depth": depth})
		gone[k] = true
		made += 1
	for k in elements.size():
		if not elements[k] is Dictionary:
			continue
		var e: Dictionary = elements[k]
		var typ := BuildingFeatures.element_type(e)
		if typ == "steps":
			var f := BuildingBuilder._edge_frame(ring, int(e.get("edge", 0)))
			if not bool(f.get("ok", false)):
				continue
			var u := float(e.get("u_m", 0.0))
			var sw := float(e.get("width_m", 1.0))
			var into := {}
			for pc: Dictionary in porches:
				if int(pc["edge"]) == int(e.get("edge", 0)) and u >= float(pc["u0"]) - 0.01 and u <= float(pc["u1"]) + 0.01:
					into = pc
					break
			if not into.is_empty():
				var po := find(out_doc, str(into["id"]))
				# the porch edge farthest from the house: it faces the way the porch grows
				var far := -1
				for i in edge_count(po):
					var pf := edge_frame(po, i)
					if not pf.is_empty() and (pf["out"] as Vector2).dot(into["out"] as Vector2) > 0.9:
						far = i
						break
				if far >= 0:
					var pf2 := edge_frame(po, far)
					var q: Vector2 = (into["p0"] as Vector2) + (into["dir"] as Vector2) * u + (into["out"] as Vector2) * float(into["depth"])
					var at := (q - (pf2["p0"] as Vector2)).dot(pf2["dir"] as Vector2)
					if add_stair(out_doc, str(into["id"]), far, at, sw) != "":
						gone[k] = true
						made += 1
						continue
			var p0: Vector2 = f["p0"]
			var dir: Vector2 = f["dir"]
			var outv: Vector2 = f["out"]
			var lw := sw + 0.4
			var a := p0 + dir * (u - lw * 0.5)
			var b := p0 + dir * (u + lw * 0.5)
			var poly := snap_poly(out_doc, PackedVector2Array([a, b, b + outv * 0.9, a + outv * 0.9]), 0.35)
			var lid := add(out_doc, "deck", poly, {"top_m": 0.0})
			if lid != "":
				var lo := find(out_doc, lid)
				var far2 := -1
				for i in edge_count(lo):
					if not touches_house(out_doc, lo, i) and ((edge_frame(lo, i)["out"] as Vector2).dot(outv) > 0.9):
						far2 = i
						break
				if far2 >= 0:
					add_stair(out_doc, lid, far2, -1.0, sw)
				gone[k] = true
				made += 1
		elif typ == "column" and not gone.has(k):
			var cu := float(e.get("u_m", 0.0))
			for pc: Dictionary in porches:
				if int(pc["edge"]) == int(e.get("edge", 0)) and cu >= float(pc["u0"]) - 0.4 and cu <= float(pc["u1"]) + 0.4:
					gone[k] = true
					break
	var kept: Array = []
	for k in elements.size():
		if not gone.has(k):
			kept.append((elements[k] as Variant).duplicate(true) if elements[k] is Dictionary else elements[k])
	return {"doc": out_doc, "elements": kept, "count": made}
