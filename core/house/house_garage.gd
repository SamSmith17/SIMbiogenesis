class_name HouseGarage
extends RefCounted

## Garages, attached and detached (F-057 phase 11). Pure, autoload-free.
##
## A garage is an outdoor plan object (HouseOutdoor kind "garage"), so it moves,
## packs, saves and deletes with the house record and shares the corner / edge
## editing, the plan picking and the 3D picking of decks and porches.
##   {id, kind "garage", poly (a rectangle, counter-clockwise, edge 0 = the door edge),
##    door_style sectional | carriage | tilt, door_w, door_h, door_at (the door's middle
##    along edge 0, metres from its start), roof gable | lean_to, pitch_deg, wall_h,
##    attached (derived: an edge stands on the house wall), link (the id of the person
##    door the shared wall got), step_m}
## Frame: house-local plan metres, y up, the house floor at 0 and the ground at -floor_step.
## The door edge is edge 0 of the polygon, so its outward normal is the way a car leaves.
## A garage with no door edge on the house is detached; one whose back edge stands on the
## house wall is attached, its floor `step_m` under the house floor, its roof a piece of the
## house roof (a derived "porch" piece, valley and all). Doc keys a house with no garage
## never has: a house without one builds exactly as before.

const FT := 0.3048
const PRESETS := {
	"single": {"w": 12.0 * FT, "d": 20.0 * FT, "label": "Single (12 x 20 ft)"},
	"double": {"w": 20.0 * FT, "d": 22.0 * FT, "label": "Double (20 x 22 ft)"}}
const PRESET_ORDER := ["single", "double"]
const DOOR_WIDTHS := [8.0 * FT, 9.0 * FT, 16.0 * FT, 18.0 * FT]
const DOOR_HEIGHTS := [7.0 * FT, 8.0 * FT]
const STYLES := ["sectional", "carriage", "tilt"]
const STYLE_LABELS := {"sectional": "Sectional (rolls up)", "carriage": "Carriage (swings out)",
	"tilt": "Tilt-up (swings up and out)"}
## How a door LOOKS (apart from how it opens): "" the plain panels, "raised" raised
## panels, "glass_row" a row of lights across the top, "carriage" boards in a frame with
## a row of lights, strap hinges and handles (a roll-up door that reads as two leaves).
const LOOKS := ["", "raised", "glass_row", "carriage"]
const LOOK_LABELS := {"": "Plain panels", "raised": "Raised panels", "glass_row": "Row of windows",
	"carriage": "Carriage house"}
const GLASS_COL := Color(0.16, 0.20, 0.25)
const HARDWARE_COL := Color(0.08, 0.08, 0.09)
const ROOFS := ["gable", "lean_to", "none"]   ## "none": an attached garage under the house roof (no roof piece)
const WALL_T := 0.15
const SLAB_T := 0.15
const STEP_M := 0.17               ## the garage floor stands this far under the house floor
const DETACHED_RISE := 0.1         ## a detached slab's top over the ground
const HEADER_M := 0.3              ## wall left over the door
const MIN_W := 2.4
const MIN_D := 3.0
const MAX_SIDE := 14.0
const PITCH_GABLE := 18.0
const PITCH_LEAN := 6.0
const EAVE_M := 0.3
const DEFAULT_WALL_H := 2.75
const LINK_W := 0.9
const LINK_H := 2.03
const ATTACH_REACH_M := 3.0
const DOOR_EDGE_MIN_M := 0.6       ## wall left each side of the door
const DOOR_Z := 0.05               ## a closed door stands this far inside the wall's outer face
const CAR := Vector3(1.9, 4.9, 1.6)   ## a car: width, length, height
const CAR_CLEAR_M := 0.5           ## to leave on each side and at the ends
const PANELS := 4
const OPEN_ANGLE := 100.0          ## degrees a carriage door swings
const WALL_COL := Color(0.86, 0.84, 0.78)
const SLAB_COL := Color(0.62, 0.61, 0.58)
const ROOF_COL := Color(0.30, 0.30, 0.33)
const DOOR_COL := Color(0.93, 0.92, 0.89)

## Which garage doors an open state holds, by placed house: {prop id: {garage id: true}}.
## The runtime writes it; the nav reads it (a door shut is a wall).
static var _open: Dictionary = {}
static var open_rev := 0


# --- the list -----------------------------------------------------------------------

static func is_garage(o: Dictionary) -> bool:
	return str(o.get("kind", "")) == "garage"


static func garages(doc: Dictionary) -> Array:
	var out: Array = []
	for o: Variant in HouseOutdoor.list(doc):
		if o is Dictionary and is_garage(o as Dictionary):
			out.append(o)
	return out


## The garage doors that stand in the HOUSE's own outer walls (a door opening styled
## "garage"): a garage inside the house, under the house roof, with no roof piece of its
## own. Each is a garage-shaped dict {id "po_<opening>", plan_door, door_w, door_h,
## door_style, xf (the door's frame in the house: x along it, z into the house, origin at
## the wall's outer face on the floor)}.
static func plan_doors(doc: Dictionary) -> Array:
	var out: Array = []
	if HouseDoc.count(doc) < 1:
		return out
	var plan := HouseDoc.storey(doc, 0)
	if plan.is_empty():
		return out
	for g: Dictionary in HouseInteriorBuilder.door_gaps(doc, 0, plan):
		if str(g.get("style", "")) != "garage" or not bool(g.get("outside", false)):
			continue
		var oid := str(g["opening"])
		var op: Dictionary = plan["openings"][oid]
		if str(op.get("type", "door")) != "door":
			continue
		var w: Dictionary = plan["walls"][str(g["wall"])]
		var no: Vector2 = g["out_normal"]
		var c := HousePlan.opening_pos(plan, oid) + no * (float(w["t"]) * 0.5)
		var d := Vector2(-no.y, no.x)
		var inn := -no
		out.append({"id": "po_" + oid, "kind": "plan_garage_door", "plan_door": true, "opening": oid,
			"door_w": float(op["w"]), "door_h": float(op["h"]),
			"door_style": str(op.get("garage_style", "sectional")),
			"door_look": str(op.get("garage_look", "")),
			"xf": Transform3D(Basis(Vector3(d.x, 0.0, d.y), Vector3.UP, Vector3(inn.x, 0.0, inn.y)),
				Vector3(c.x, 0.0, c.y))})
	return out


## Every garage door of a house: the outdoor garages' and the ones in its own walls.
static func all_doors(doc: Dictionary) -> Array:
	return garages(doc) + plan_doors(doc)


static func has_any(doc: Dictionary) -> bool:
	for o: Variant in HouseOutdoor.list(doc):
		if o is Dictionary and is_garage(o as Dictionary):
			return true
	return false


static func set_open(prop_id: String, gid: String, open: bool) -> void:
	var d: Dictionary = _open.get(prop_id, {})
	if bool(d.get(gid, false)) == open:
		return
	if open:
		d[gid] = true
	else:
		d.erase(gid)
	_open[prop_id] = d
	open_rev += 1


static func open_for(prop_id: String) -> Dictionary:
	return (_open.get(prop_id, {}) as Dictionary).duplicate()


static func clear_open(prop_id: String) -> void:
	if _open.erase(prop_id):
		open_rev += 1


# --- sizes and the door --------------------------------------------------------------

static func preset_size(preset: String) -> Vector2:
	var p: Dictionary = PRESETS.get(preset, PRESETS["single"])
	return Vector2(float(p["w"]), float(p["d"]))


## The standard door width nearest to `w` that the edge can hold (leaving
## DOOR_EDGE_MIN_M of wall each side); a typed width wins when it is one of the list.
static func snap_door_w(w: float, edge_len: float) -> float:
	var room := edge_len - DOOR_EDGE_MIN_M * 2.0
	var best := -1.0
	var bd := INF
	for s: float in DOOR_WIDTHS:
		if s > room + 1e-6:
			continue
		var d := absf(s - w)
		if d < bd:
			bd = d
			best = s
	return best if best > 0.0 else maxf(minf(w, room), 0.0)


static func _is_std(w: float) -> bool:
	for s: float in DOOR_WIDTHS:
		if absf(s - w) < 0.002:
			return true
	return false


static func snap_door_h(h: float, wall_h: float) -> float:
	var best := DOOR_HEIGHTS[0]
	var bd := INF
	for s: float in DOOR_HEIGHTS:
		if s > wall_h - 0.2 + 1e-6:
			continue
		var d := absf(s - h)
		if d < bd:
			bd = d
			best = s
	return best


## The door width a garage of this width starts with: 9 ft on a single, 16 ft on a double.
static func default_door_w(width: float) -> float:
	return snap_door_w(16.0 * FT if width >= 5.2 else 9.0 * FT, width)


static func defaults(width: float, extra: Dictionary = {}) -> Dictionary:
	var roof := str(extra.get("roof", "gable"))
	var out := {"door_style": "sectional", "door_w": default_door_w(width), "door_h": 7.0 * FT,
		"door_at": -1.0, "roof": roof, "pitch_deg": PITCH_GABLE if roof == "gable" else PITCH_LEAN,
		"wall_h": DEFAULT_WALL_H, "step_m": STEP_M, "posts": false, "attached": false, "link": ""}
	for k: String in extra:
		out[k] = extra[k]
	return out


# --- the frame ----------------------------------------------------------------------

## floor height of the garage over the house floor (y = 0): attached ones step down
## from the house, detached ones sit on a slab just over the ground.
## A detached garage may have a floor height of its own (`floor_m`, against the house
## floor): on a slope it stands on its own ground, not at the house's.
static func floor_y(o: Dictionary, fs: float) -> float:
	if has_own_floor(o):
		return clampf(float(o["floor_m"]), -12.0, 12.0)
	if bool(o.get("attached", false)):
		return -minf(float(o.get("step_m", STEP_M)), fs)
	return -fs + DETACHED_RISE


static func has_own_floor(o: Dictionary) -> bool:
	return not bool(o.get("attached", false)) and o.has("floor_m") \
		and (o["floor_m"] is float or o["floor_m"] is int) and is_finite(float(o["floor_m"]))


static func wall_top(o: Dictionary, fs: float) -> float:
	return floor_y(o, fs) + float(o.get("wall_h", DEFAULT_WALL_H))


## {p0, p1, d, out, inn, w (the door edge length), depth, valid}: the door edge (edge 0)
## and which way is in.
static func frame(o: Dictionary) -> Dictionary:
	var f := HouseOutdoor.edge_frame(o, 0)
	if f.is_empty():
		return {}
	var poly := HouseOutdoor.poly_of(o)
	var inn: Vector2 = -(f["out"] as Vector2)
	var depth := 0.0
	for q in poly:
		depth = maxf(depth, (q - (f["p0"] as Vector2)).dot(inn))
	return {"p0": f["p0"], "p1": f["p1"], "d": f["dir"], "out": f["out"], "inn": inn,
		"w": float(f["len"]), "depth": depth}


static func rect_poly(p0: Vector2, p1: Vector2, depth: float) -> PackedVector2Array:
	var d := (p1 - p0).normalized()
	var inn := Vector2(-d.y, d.x)
	return PackedVector2Array([p0, p1, p1 + inn * depth, p0 + inn * depth])


## The roof height over a plan point (the walls' tops follow it): a gable climbs from
## both side walls to the ridge, a lean-to from the door edge to the back.
static func top_at(o: Dictionary, fs: float, q: Vector2) -> float:
	var fr := frame(o)
	var base := wall_top(o, fs)
	if fr.is_empty():
		return base
	var t := tan(deg_to_rad(clampf(float(o.get("pitch_deg", PITCH_GABLE)), 2.0, 45.0)))
	var rel: Vector2 = q - (fr["p0"] as Vector2)
	if str(o.get("roof", "gable")) == "lean_to":
		return base + clampf(rel.dot(fr["inn"] as Vector2), 0.0, float(fr["depth"])) * t
	var su := clampf(rel.dot(fr["d"] as Vector2), 0.0, float(fr["w"]))
	return base + minf(su, float(fr["w"]) - su) * t


## The door's frame in the house: x along the door, y up from the garage floor, z into
## the garage; its origin the door's middle on the wall's OUTER face.
static func door_xf(o: Dictionary, fs: float) -> Transform3D:
	var fr := frame(o)
	if fr.is_empty():
		return Transform3D.IDENTITY
	var at := door_at_m(o, float(fr["w"]))
	var c: Vector2 = (fr["p0"] as Vector2) + (fr["d"] as Vector2) * at
	var d: Vector2 = fr["d"]
	var inn: Vector2 = fr["inn"]
	return Transform3D(Basis(Vector3(d.x, 0.0, d.y), Vector3.UP, Vector3(inn.x, 0.0, inn.y)),
		Vector3(c.x, floor_y(o, fs), c.y))


static func door_at_m(o: Dictionary, edge_len: float) -> float:
	var w := float(o.get("door_w", 2.4))
	var at := float(o.get("door_at", -1.0))
	if at < 0.0:
		at = edge_len * 0.5
	return clampf(at, w * 0.5 + DOOR_EDGE_MIN_M, maxf(edge_len - w * 0.5 - DOOR_EDGE_MIN_M, w * 0.5 + DOOR_EDGE_MIN_M))


## [u0, u1] along the door edge.
static func door_span(o: Dictionary) -> Array:
	var fr := frame(o)
	if fr.is_empty():
		return [0.0, 0.0]
	var at := door_at_m(o, float(fr["w"]))
	var hw := float(o.get("door_w", 2.4)) * 0.5
	return [at - hw, at + hw]


## The inner rectangle (the floor) as a polygon: the walls' thickness in from the
## edges that are walls of the garage's own.
static func inner_poly(doc: Dictionary, o: Dictionary) -> PackedVector2Array:
	var fr := frame(o)
	if fr.is_empty():
		return PackedVector2Array()
	var p0: Vector2 = fr["p0"]
	var d: Vector2 = fr["d"]
	var inn: Vector2 = fr["inn"]
	var w: float = fr["w"]
	var depth: float = fr["depth"]
	var t_door := WALL_T
	var t_right := 0.0 if _edge_on_house(doc, o, 1) else WALL_T
	var t_back := 0.0 if _edge_on_house(doc, o, 2) else WALL_T
	var t_left := 0.0 if _edge_on_house(doc, o, 3) else WALL_T
	return PackedVector2Array([p0 + d * t_left + inn * t_door, p0 + d * (w - t_right) + inn * t_door,
		p0 + d * (w - t_right) + inn * (depth - t_back), p0 + d * t_left + inn * (depth - t_back)])


static func _edge_on_house(doc: Dictionary, o: Dictionary, i: int) -> bool:
	return not doc.is_empty() and HouseOutdoor.touches_house(doc, o, i)


## The walls the garage builds for itself: [{i, a, b (edge ends, plan), out, d, len, door [u0, u1] or []}],
## none on an edge that stands on the house.
static func walls(doc: Dictionary, o: Dictionary) -> Array:
	var out: Array = []
	for i in HouseOutdoor.edge_count(o):
		if _edge_on_house(doc, o, i):
			continue
		var f := HouseOutdoor.edge_frame(o, i)
		if f.is_empty():
			continue
		out.append({"i": i, "a": f["p0"], "b": f["p1"], "out": f["out"], "d": f["dir"], "len": f["len"],
			"door": door_span(o) if i == 0 else []})
	return out


# --- inside the garage ------------------------------------------------------------------

## The clear floor: width and depth between the walls, as a Vector2.
static func clear_size(doc: Dictionary, o: Dictionary) -> Vector2:
	var fr := frame(o)
	if fr.is_empty():
		return Vector2.ZERO
	var inner := inner_poly(doc, o)
	if inner.size() < 4:
		return Vector2.ZERO
	return Vector2(inner[0].distance_to(inner[1]), inner[1].distance_to(inner[2]))


## True when a car (`size` = width, length, height) parks inside with CAR_CLEAR_M to spare
## on each side and at the ends, and fits through the door.
static func car_fits(doc: Dictionary, o: Dictionary, size: Vector3 = CAR) -> bool:
	var cs := clear_size(doc, o)
	if cs.x < size.x + CAR_CLEAR_M or cs.y < size.y + CAR_CLEAR_M:
		return false
	return float(o.get("door_w", 0.0)) >= size.x + CAR_CLEAR_M * 0.6 and float(o.get("door_h", 0.0)) >= size.z + 0.2


## The rooms the people sim sees: type "garage", no fixtures, no auto-furniture.
static func rooms(doc: Dictionary) -> Array:
	var out: Array = []
	var n := 0
	for o: Dictionary in garages(doc):
		n += 1
		var inner := inner_poly(doc, o)
		if inner.size() < 3:
			continue
		var tag := "g_" + str(o["id"])
		out.append({"key": "0:" + tag, "tag_id": tag, "storey": 0,
			"name": "Garage" if n == 1 else "Garage %d" % n, "type": "garage", "poly": inner,
			"point": HouseGeo.inner_point(inner), "area": absf(HouseGeo.area(inner)),
			"garage": true, "id": str(o["id"]), "attached": bool(o.get("attached", false))})
	return out


# --- placing -----------------------------------------------------------------------------

## The house wall nearest to p (a footprint edge): {p0, p1, d, out, len, at} or {}.
static func nearest_wall(doc: Dictionary, p: Vector2, reach: float = ATTACH_REACH_M) -> Dictionary:
	var fp := HouseGeo.ccw(HouseDoc.footprint(doc))
	if fp.size() < 3:
		return {}
	var best := {}
	var bd := reach
	for i in fp.size():
		var a := fp[i]
		var b := fp[(i + 1) % fp.size()]
		var ln := a.distance_to(b)
		if ln < 1.0:
			continue
		var c := Geometry2D.get_closest_point_to_segment(p, a, b)
		var dist := p.distance_to(c)
		if dist < bd:
			bd = dist
			var d := (b - a) / ln
			best = {"p0": a, "p1": b, "d": d, "out": Vector2(d.y, -d.x), "len": ln,
				"at": clampf((p - a).dot(d), 0.0, ln)}
	return best


## The polygon of a garage of width w and depth d put at `p`: against the nearest house
## wall within reach when the wall is long enough (attached, the door on the far side),
## else detached and axis-aligned with the door facing +z (south). {poly, attached}.
## The door edge is always edge 0 and its outward normal the way a car leaves.
static func place_poly(doc: Dictionary, p: Vector2, w: float, d: float, attach: bool = true) -> Dictionary:
	if attach:
		var wall := nearest_wall(doc, p)
		if not wall.is_empty() and float(wall["len"]) >= w + 0.3:
			var dir: Vector2 = wall["d"]
			var out_n: Vector2 = wall["out"]
			var at := clampf(float(wall["at"]), w * 0.5, float(wall["len"]) - w * 0.5)
			var back0: Vector2 = (wall["p0"] as Vector2) + dir * (at - w * 0.5)
			var back1: Vector2 = (wall["p0"] as Vector2) + dir * (at + w * 0.5)
			return {"poly": rect_poly(back0 + out_n * d, back1 + out_n * d, d), "attached": true}
	# detached: the door edge runs toward -x on the +z side, so its normal is +z
	var lo := p - Vector2(w, d) * 0.5
	return {"poly": PackedVector2Array([Vector2(lo.x + w, lo.y + d), Vector2(lo.x, lo.y + d),
		Vector2(lo.x, lo.y), Vector2(lo.x + w, lo.y)]), "attached": false}


## Adds a garage. `poly` is its footprint (a rectangle whose edge 0 is the door edge); opts:
## roof, door_style, door_w, door_h, wall_h, pitch_deg. Returns the id, "" when it is too
## small or inside the house.
static func add(doc: Dictionary, poly: PackedVector2Array, opts: Dictionary = {}) -> String:
	if poly.size() < 4:
		return ""
	var fr_w := poly[0].distance_to(poly[1])
	var o_opts := defaults(fr_w, opts)
	return HouseOutdoor.add(doc, "garage", poly, o_opts)


## A garage of w x d put at p (see place_poly); `attach` false forces it detached.
static func add_at(doc: Dictionary, p: Vector2, w: float, d: float, opts: Dictionary = {}, attach: bool = true) -> String:
	w = clampf(w, MIN_W, MAX_SIDE)
	d = clampf(d, MIN_D, MAX_SIDE)
	var pl := place_poly(doc, p, w, d, attach)
	return add(doc, pl["poly"], opts)


## A garage drawn as any rectangle `rect` (counter-clockwise, as HouseOutdoor.rect makes
## it): its door edge is the one facing away from the house wall it stands on, else the
## south side. Returns the id, "" when it does not fit.
static func add_rect(doc: Dictionary, rect: PackedVector2Array, opts: Dictionary = {}) -> String:
	if rect.size() != 4:
		return ""
	var snapped := HouseOutdoor.snap_poly(doc, rect)
	var probe := {"poly": HouseOutdoor._pairs(snapped)}
	var k := 2
	var hes := HouseOutdoor.house_edges(doc, probe)
	if not hes.is_empty():
		k = (int(hes[0]) + 2) % 4
	var poly := PackedVector2Array()
	for i in 4:
		poly.append(snapped[(i + k) % 4])
	var sz := HouseGeo.bounds(poly).size
	if minf(sz.x, sz.y) < MIN_W * 0.7 or maxf(sz.x, sz.y) > MAX_SIDE * 2.0:
		return ""
	return add(doc, poly, opts)


# --- keeping it consistent -------------------------------------------------------------------

## After any edit: the polygon back to a rectangle on the door edge, the door
## edge off the house, the door inside its edge, `attached` and the shared door.
static func refresh(doc: Dictionary, id: String, rectify: bool = true) -> void:
	var o := HouseOutdoor.find(doc, id)
	if o.is_empty() or not is_garage(o):
		return
	if rectify:
		_rectify(doc, o)
	var n := HouseOutdoor.edge_count(o)
	var hes := HouseOutdoor.house_edges(doc, o)
	o["attached"] = not hes.is_empty()
	# the door is never on the house wall: turn the garage so its door edge is another one
	if hes.has(0) and n == 4:
		_turn_door_to(doc, o, 2 if not hes.has(2) else (1 if not hes.has(1) else 3))
		hes = HouseOutdoor.house_edges(doc, o)
		o["attached"] = not hes.is_empty()
	var fr := frame(o)
	if not fr.is_empty():
		var wh := clampf(float(o.get("wall_h", DEFAULT_WALL_H)), 2.2, 4.0)
		o["wall_h"] = wh
		o["door_h"] = snap_door_h(float(o.get("door_h", 7.0 * FT)), wh)
		if not _is_std(float(o.get("door_w", 0.0))) or float(o["door_w"]) > float(fr["w"]) - DOOR_EDGE_MIN_M * 2.0 + 1e-6:
			o["door_w"] = snap_door_w(float(o.get("door_w", 2.4)), float(fr["w"]))
		o["door_at"] = door_at_m(o, float(fr["w"])) if float(o.get("door_at", -1.0)) >= 0.0 else -1.0
	sync_link(doc, id)


## The rectangle on edge 0's line, spanning the polygon's depth.
static func _rectify(doc: Dictionary, o: Dictionary) -> void:
	var fr := frame(o)
	if fr.is_empty():
		return
	var depth := maxf(float(fr["depth"]), MIN_D * 0.5)
	o["poly"] = HouseOutdoor._pairs(rect_poly(fr["p0"], fr["p1"], depth))


## Turns the garage so edge k becomes edge 0 (door edge): the polygon's corners rotate.
static func _turn_door_to(doc: Dictionary, o: Dictionary, k: int) -> void:
	var poly := HouseOutdoor.poly_of(o)
	var n := poly.size()
	if n != 4:
		return
	var out := PackedVector2Array()
	for i in n:
		out.append(poly[(i + k) % n])
	o["poly"] = HouseOutdoor._pairs(out)
	o["door_at"] = -1.0


## Drags one corner: the garage stays a rectangle on its door edge's axes, the
## opposite corner held. False when it would be too small.
static func move_corner(doc: Dictionary, id: String, vi: int, to: Vector2) -> bool:
	var o := HouseOutdoor.find(doc, id)
	if o.is_empty():
		return false
	var poly := HouseOutdoor.poly_of(o)
	if poly.size() != 4 or vi < 0 or vi >= 4:
		return false
	var fr := frame(o)
	if fr.is_empty():
		return false
	var d: Vector2 = fr["d"]
	var inn: Vector2 = fr["inn"]
	var org: Vector2 = fr["p0"]
	# every corner as (s, t) in the door edge's frame
	var st: Array = []
	for q in poly:
		st.append(Vector2((q - org).dot(d), (q - org).dot(inn)))
	var mv: Vector2 = st[vi]
	var tgt := Vector2((to - org).dot(d), (to - org).dot(inn))
	var opp: Vector2 = st[(vi + 2) % 4]
	if absf(tgt.x - opp.x) < MIN_W or absf(tgt.y - opp.y) < MIN_D:
		return false
	var out := PackedVector2Array()
	for k in 4:
		var c: Vector2 = st[k]
		if k == vi:
			c = tgt
		elif k != (vi + 2) % 4:
			# a neighbour: it shares s with the moving corner or t
			if absf(c.x - mv.x) < 1e-6:
				c.x = tgt.x
			else:
				c.y = tgt.y
		out.append(org + d * c.x + inn * c.y)
	if HouseGeo.area(out) < HouseOutdoor.MIN_AREA_M2:
		return false
	o["poly"] = HouseOutdoor._pairs(out)
	refresh(doc, id, false)
	return true


## The door's own keys, clamped and standard. False when the garage is gone.
static func set_door(doc: Dictionary, id: String, patch: Dictionary) -> bool:
	var o := HouseOutdoor.find(doc, id)
	if o.is_empty() or not is_garage(o):
		return false
	for k: String in patch:
		match k:
			"style":
				if STYLES.has(str(patch[k])):
					o["door_style"] = str(patch[k])
			"look":
				if str(patch[k]) == "":
					o.erase("door_look")
				elif LOOKS.has(str(patch[k])):
					o["door_look"] = str(patch[k])
			"w":
				o["door_w"] = float(patch[k])
			"h":
				o["door_h"] = float(patch[k])
			"at":
				o["door_at"] = float(patch[k])
	refresh(doc, id, false)
	return true


## Turns the door to the next edge that is not on the house (the garage is rotated
## so the door edge stays edge 0).
static func next_door_edge(doc: Dictionary, id: String) -> bool:
	var o := HouseOutdoor.find(doc, id)
	if o.is_empty() or not is_garage(o):
		return false
	var n := HouseOutdoor.edge_count(o)
	for k in range(1, n):
		if not HouseOutdoor.touches_house(doc, o, k):
			_turn_door_to(doc, o, k)
			refresh(doc, id, false)
			return true
	return false


# --- the shared wall ---------------------------------------------------------------------

## The person door the attached garage gets in the house wall it stands on: found by
## the shared edge, one door per garage (its id kept in `link`), taken out when the
## garage is detached or removed. The plan is edited in place.
static func sync_link(doc: Dictionary, id: String) -> void:
	var o := HouseOutdoor.find(doc, id)
	if o.is_empty():
		return
	var plan := HouseDoc.storey(doc, 0)
	if plan.is_empty():
		return
	var old := str(o.get("link", ""))
	var want := _link_target(doc, o, plan)
	if old != "" and (plan["openings"] as Dictionary).has(old):
		var op: Dictionary = plan["openings"][old]
		if not want.is_empty() and str(op["wall"]) == str(want["wall"]):
			# still the right wall: slide it to the middle of the shared edge
			HousePlan.move_opening(plan, old, float(want["at"]))
			return
		HousePlan.remove_opening(plan, old)
	o["link"] = ""
	if want.is_empty():
		return
	var oid := HousePlan.add_opening(plan, str(want["wall"]), float(want["at"]), LINK_W,
		{"type": "door", "style": "single", "h": LINK_H, "swing": "l"})
	if oid != "":
		o["link"] = oid


## {wall, at}: the plan wall under the garage's shared edge, the point on it mid-way
## along the overlap. {} when the garage does not stand on the house.
static func _link_target(doc: Dictionary, o: Dictionary, plan: Dictionary) -> Dictionary:
	var hes := HouseOutdoor.house_edges(doc, o)
	if hes.is_empty():
		return {}
	var f := HouseOutdoor.edge_frame(o, hes[0])
	if f.is_empty():
		return {}
	var mid: Vector2 = ((f["p0"] as Vector2) + (f["p1"] as Vector2)) * 0.5
	var best := ""
	var bd := INF
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		var wl := a.distance_to(b)
		if wl < 1.0:
			continue
		var d := (b - a) / wl
		if absf(d.cross(f["dir"] as Vector2)) > 0.1:
			continue
		var c := Geometry2D.get_closest_point_to_segment(mid, a, b)
		var dist := mid.distance_to(c)
		if dist <= float(w["t"]) * 0.5 + 0.12 and dist < bd:
			bd = dist
			best = wid
	if best == "":
		return {}
	var w2: Dictionary = plan["walls"][best]
	var a2 := HousePlan.pos(plan, str(w2["a"]))
	var b2 := HousePlan.pos(plan, str(w2["b"]))
	var d2 := (b2 - a2).normalized()
	# the overlap of the shared edge with the wall, along the wall
	var s0 := (f["p0"] as Vector2 - a2).dot(d2)
	var s1 := (f["p1"] as Vector2 - a2).dot(d2)
	var lo := maxf(minf(s0, s1), 0.0)
	var hi := minf(maxf(s0, s1), a2.distance_to(b2))
	if hi - lo < LINK_W + 0.3:
		return {}
	return {"wall": best, "at": (lo + hi) * 0.5}


## Takes the garage's shared door out of the plan (call before removing the object).
static func drop_link(doc: Dictionary, id: String) -> void:
	var o := HouseOutdoor.find(doc, id)
	if o.is_empty():
		return
	var oid := str(o.get("link", ""))
	var plan := HouseDoc.storey(doc, 0)
	if oid != "" and not plan.is_empty():
		HousePlan.remove_opening(plan, oid)
	o["link"] = ""


# --- the roof ------------------------------------------------------------------------------

## The roof pieces of every ATTACHED garage, derived (the doc keeps the garage, never the
## piece). A gable runs its ridge door to back, its house end carried into the house roof
## until the garage's slope meets it (a valley); a lean-to slopes down from the house wall
## to the door. kind "porch" on purpose: every roof tool already treats that kind as a
## piece the plan derives (never saved, never counted in the house height).
static func pieces(doc: Dictionary, house_wall_top: float, house_pitch_deg: float = 28.0, fs: float = 0.35) -> Array:
	var out: Array = []
	for o: Dictionary in garages(doc):
		if not bool(o.get("attached", false)) or str(o.get("roof", "gable")) == "none":
			continue
		var fr := frame(o)
		if fr.is_empty():
			continue
		var p0: Vector2 = fr["p0"]
		var p1: Vector2 = fr["p1"]
		var d: Vector2 = fr["d"]
		var inn: Vector2 = fr["inn"]
		var w: float = fr["w"]
		var depth: float = fr["depth"]
		var low := wall_top(o, fs)
		var pitch := clampf(float(o.get("pitch_deg", PITCH_GABLE)), 2.0, 45.0)
		var back_on_house := HouseOutdoor.touches_house(doc, o, 2)
		if str(o.get("roof", "gable")) == "lean_to" and back_on_house:
			var a := p0 + inn * 0.3
			var b := p1 + inn * 0.3
			var reach := maxf(depth - 0.3, 0.3)
			var cap := maxf((house_wall_top - 0.25 - low) / reach, 0.03)
			var slope := minf(tan(deg_to_rad(pitch)), cap)
			out.append({"id": "go_" + str(o["id"]), "a": [a.x, a.y], "b": [b.x, b.y], "w": [reach, 0.3],
				"pitch": [10.0, 10.0], "ends": ["gable", "gable"], "clip": [0.35, 0.35], "eave_m": 0.0,
				"kind": "porch", "auto": true, "storey": 0, "base_y": low, "shape": "skillion",
				"slope": slope, "rise": slope * reach, "outdoor_id": str(o["id"]), "garage": true})
			continue
		var half := w * 0.5
		var apex := low + half * tan(deg_to_rad(pitch))
		var ext := 0.3
		var ends: Array = ["gable", "gable"]
		if back_on_house:
			if apex > house_wall_top:
				ext = clampf((apex - house_wall_top) / maxf(tan(deg_to_rad(house_pitch_deg)), 0.15), 0.4, 6.0)
			ends = ["join", "gable"]
		var mid_door := (p0 + p1) * 0.5
		var mid_back := mid_door + inn * depth
		var a2 := mid_back + inn * ext if back_on_house else mid_back
		out.append({"id": "go_" + str(o["id"]), "a": [a2.x, a2.y], "b": [mid_door.x, mid_door.y],
			"w": [half, half], "pitch": [pitch, pitch], "ends": ends, "clip": [0.35, 0.35], "eave_m": EAVE_M,
			"kind": "porch", "auto": true, "storey": 0, "base_y": low, "outdoor_id": str(o["id"]), "garage": true})
	return out


# --- the doors' poses (pure; the builder and the runtime read them) ----------------------------

## The parts of a garage door as {id, size, colour, rows}. A sectional door is PANELS
## panels, a carriage door two leaves, a tilt-up one panel.
static func door_parts(o: Dictionary) -> Array:
	var w := float(o.get("door_w", 2.44))
	var h := float(o.get("door_h", 2.13))
	var col := DOOR_COL
	var look := str(o.get("door_look", ""))
	var out: Array = []
	match str(o.get("door_style", "sectional")):
		"carriage":
			out = [{"id": 0, "size": Vector3(w * 0.5 - 0.01, h, 0.06), "colour": col, "deco": "x",
					"rect": Rect2(-w * 0.5, 0.0, w * 0.5, h)},
				{"id": 1, "size": Vector3(w * 0.5 - 0.01, h, 0.06), "colour": col, "deco": "x",
					"rect": Rect2(0.0, 0.0, w * 0.5, h)}]
		"tilt":
			out = [{"id": 0, "size": Vector3(w - 0.02, h - 0.02, 0.05), "colour": col, "deco": "window",
				"rect": Rect2(-w * 0.5, 0.0, w, h)}]
		_:
			var ph := h / float(PANELS)
			for k in PANELS:
				out.append({"id": k, "size": Vector3(w - 0.02, ph - 0.012, 0.045), "colour": col,
					"deco": "window" if k == PANELS - 1 else "",
					"rect": Rect2(-w * 0.5, float(k) * ph, w, ph)})
	if look == "" or not LOOKS.has(look):
		for pd: Dictionary in out:
			pd.erase("rect")
		return out
	# a look replaces the plain trim: its pieces are laid out over the whole door, then
	# cut to each part, so a look reads the same however the door opens
	var trim := look_trim(look, w, h)
	for pd: Dictionary in out:
		var r: Rect2 = pd["rect"]
		pd.erase("rect")
		pd["deco"] = "trim"
		var mine: Array = []
		for t: Dictionary in trim:
			var c: Rect2 = (t["rect"] as Rect2).intersection(r.grow(-0.004))
			if c.size.x < 0.004 or c.size.y < 0.004:
				continue
			mine.append({"kind": t["kind"], "proud": t["proud"],
				"rect": Rect2(c.position - r.get_center(), c.size)})
		pd["trim"] = mine
	return out


## A look's trim over a whole door w x h: [{kind glass | board | groove | hardware,
## rect (x from the door's middle, y up from the floor), proud (m out of the panel)}].
static func look_trim(look: String, w: float, h: float) -> Array:
	var out: Array = []
	var ph := h / float(PANELS)
	match look:
		"raised":
			var n := maxi(2, int(round(w / 0.62)))
			var cw := w / float(n)
			for k in PANELS:
				for i in n:
					var r := Rect2(-w * 0.5 + cw * float(i) + 0.07, float(k) * ph + 0.075, cw - 0.14, ph - 0.15)
					out.append({"kind": "groove", "rect": r, "proud": 0.003})
					out.append({"kind": "board", "rect": r.grow(-0.035), "proud": 0.012})
		"glass_row":
			var n2 := maxi(2, int(round(w / 0.62)))
			var cw2 := w / float(n2)
			var y0 := float(PANELS - 1) * ph
			for i in n2:
				out.append({"kind": "glass", "proud": 0.006,
					"rect": Rect2(-w * 0.5 + cw2 * float(i) + 0.07, y0 + 0.09, cw2 - 0.14, ph - 0.18)})
		"carriage":
			var st := 0.11                      # stile / rail width
			var leaves := 2 if w >= 3.6 else 1  # a double door reads as two pairs: keep it to two leaves
			var lw := w / float(leaves)
			var lights_y := h - ph              # the row of lights fills the top panel
			for li in leaves:
				var x0 := -w * 0.5 + lw * float(li)
				# the frame: two stiles, top / bottom rails and the rail under the lights
				out.append({"kind": "board", "rect": Rect2(x0 + 0.01, 0.0, st, h), "proud": 0.014})
				out.append({"kind": "board", "rect": Rect2(x0 + lw - st - 0.01, 0.0, st, h), "proud": 0.014})
				out.append({"kind": "board", "rect": Rect2(x0 + 0.01 + st, h - st, lw - 2.0 * st - 0.02, st), "proud": 0.014})
				out.append({"kind": "board", "rect": Rect2(x0 + 0.01 + st, 0.0, lw - 2.0 * st - 0.02, st * 1.4), "proud": 0.014})
				out.append({"kind": "board", "rect": Rect2(x0 + 0.01 + st, lights_y - st * 0.5, lw - 2.0 * st - 0.02, st), "proud": 0.014})
				# a centre stile where a leaf is wide enough to be a pair of doors
				var inner0 := x0 + 0.01 + st
				var inner_w := lw - 2.0 * st - 0.02
				var bays := 2 if lw >= 2.0 else 1
				var bw := (inner_w - st * float(bays - 1)) / float(bays)
				for bi in bays:
					var bx := inner0 + (bw + st) * float(bi)
					if bi > 0:
						out.append({"kind": "board", "rect": Rect2(bx - st, st * 1.4, st, h - st * 2.4), "proud": 0.014})
					# the lights: square panes between glazing bars
					var gy0 := lights_y + st * 0.5 + 0.02
					var gh := h - st - 0.02 - gy0
					var nl := maxi(1, int(round(bw / maxf(gh, 0.2))))
					var gw := (bw - 0.03 * float(nl + 1)) / float(nl)
					for gi in nl:
						out.append({"kind": "glass", "proud": 0.005,
							"rect": Rect2(bx + 0.03 + (gw + 0.03) * float(gi), gy0, gw, gh)})
					# the boards under them: a groove every 14 cm
					var ng := int(floor(bw / 0.14))
					for gi in range(1, ng):
						out.append({"kind": "groove", "proud": 0.002,
							"rect": Rect2(bx + bw * float(gi) / float(ng) - 0.005, st * 1.4, 0.01, lights_y - st * 1.9)})
				# strap hinges at the outer stile, handles by the meeting stile
				var outer := x0 + 0.01 if li == 0 else x0 + lw - 0.01 - 0.34
				if leaves == 1:
					outer = x0 + 0.01
				for hy: float in [h * 0.16, h * 0.62]:
					out.append({"kind": "hardware", "rect": Rect2(outer, hy, 0.34, 0.045), "proud": 0.022})
				var hx := x0 + lw - st * 0.5 - 0.03 if li == 0 else x0 + st * 0.5
				if leaves == 1:
					hx = x0 + lw - st * 0.5 - 0.03
				out.append({"kind": "hardware", "rect": Rect2(hx, h * 0.42, 0.03, 0.2), "proud": 0.03})
	return out


## Where part k stands in the door's frame when the door is `t` open (0 shut .. 1 open).
static func part_xf(o: Dictionary, k: int, t: float) -> Transform3D:
	var w := float(o.get("door_w", 2.44))
	var h := float(o.get("door_h", 2.13))
	t = clampf(t, 0.0, 1.0)
	match str(o.get("door_style", "sectional")):
		"carriage":
			var side := -1.0 if k == 0 else 1.0
			var hinge := Vector3(side * w * 0.5, 0.0, DOOR_Z)
			var ang := deg_to_rad(OPEN_ANGLE) * t * (1.0 if k == 0 else -1.0)
			var rot := Basis(Vector3.UP, ang)
			var local := Vector3(-side * w * 0.25, h * 0.5, 0.0)
			return Transform3D(rot, hinge + rot * local)
		"tilt":
			var pivot := Vector3(0.0, h, DOOR_Z)
			var alpha := (PI * 0.5 + 0.05) * t
			var rot2 := Basis(Vector3.RIGHT, alpha)
			return Transform3D(rot2, pivot + rot2 * Vector3(0.0, -h * 0.5, 0.0))
	var ph := h / float(PANELS)
	var a := (float(k) + 0.5) * ph + t * h
	if a <= h:
		return Transform3D(Basis.IDENTITY, Vector3(0.0, a, DOOR_Z))
	var dd := a - h
	var blend := clampf(dd / 0.3, 0.0, 1.0)
	return Transform3D(Basis(Vector3.RIGHT, blend * PI * 0.5),
		Vector3(0.0, h + 0.1 * blend, DOOR_Z + dd))


## A box in the door's frame that holds the opening (what the crosshair asks, and the
## blocker of a shut door): {centre, size}.
static func opening_box(o: Dictionary) -> Dictionary:
	var w := float(o.get("door_w", 2.44))
	var h := float(o.get("door_h", 2.13))
	return {"centre": Vector3(0.0, h * 0.5, 0.15), "size": Vector3(w, h, 0.4)}


# --- checks --------------------------------------------------------------------------------

static func checks(doc: Dictionary, spec: Dictionary) -> Array:
	var out: Array = []
	for o: Dictionary in garages(doc):
		var id := str(o["id"])
		var label := "Garage %s" % id
		var cs := clear_size(doc, o)
		if cs.x < MIN_W - WALL_T * 2.0 or cs.y < MIN_D - WALL_T * 2.0:
			out.append({"level": "warn", "text": "%s is small: %s x %s inside." % [label,
				HousePlanEdit.format_length(cs.x), HousePlanEdit.format_length(cs.y)], "id": id})
		elif not car_fits(doc, o):
			out.append({"level": "warn", "text": "A car will not fit in %s (it needs about %s x %s clear, with room to open a door)." % [
				label, HousePlanEdit.format_length(CAR.x + CAR_CLEAR_M), HousePlanEdit.format_length(CAR.y + CAR_CLEAR_M)], "id": id})
		if bool(o.get("attached", false)) and str(o.get("link", "")) == "":
			out.append({"level": "info", "text": "%s stands on the house but there is no door through the shared wall (the wall is too short or not straight)." % label, "id": id})
		var fr := frame(o)
		if not fr.is_empty() and float(o.get("door_w", 0.0)) > float(fr["w"]) - DOOR_EDGE_MIN_M * 2.0 + 1e-6:
			out.append({"level": "error", "text": "The door of %s is wider than its wall allows." % label, "id": id})
	return out
