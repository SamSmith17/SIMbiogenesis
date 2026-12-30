class_name HouseFireplace
extends RefCounted

## A fireplace in a wall (F-057): an opening of type "fireplace". Pure, autoload-free.
##
## It sits IN a wall like a door or a window, and is open on one face of the wall
## (`sides` "l" | "r", the left / right of the wall walked from node a to b) or on
## both (`sides` "both": a see-through fireplace in a thick wall between two rooms).
## Where the wall is too thin for a firebox, the masonry stands out of the wall as a
## chimney breast (`breast_m`, -1 = as much as the firebox needs). In front of each
## open face: a hearth on the floor, a surround round the opening and a mantel shelf.
##
## Opening keys (HousePlan's own: wall, at, w, h, sill = the raised hearth's height):
##   sides "l" | "r" | "both", surround "stone" | "brick" | "plaster", breast_m (-1 auto),
##   hearth_m (how far the hearth reaches into the room), mantel (bool), lit (bool).
##
## Frame: house-local, plan (x, z) as Vector2(x, y); `e` is the offset across the wall
## along its left normal nl = (-d.y, d.x), so the left face is at e = +t/2.
## A fireplace is never a doorway: door gaps, nav and collision keep the wall solid.

const W := 0.9                 ## the firebox opening, default
const H := 0.75
const SILL := 0.0
const HEARTH_M := 0.45
const FIREBOX_D := 0.42        ## a firebox needs this much depth from the opening to its back
const BACK_T := 0.1            ## the masonry behind the firebox
const PIER_W := 0.28           ## a breast's masonry either side of the opening
const SURR_W := 0.16           ## the surround's frame round the opening
const SURR_T := 0.03           ## how far the surround stands proud
const MANTEL_D := 0.2
const MANTEL_T := 0.07
const MANTEL_GAP := 0.1        ## between the surround's top and the shelf
const HEARTH_T := 0.04
const HEARTH_WIDE := 0.3       ## the hearth reaches this far past the surround each side
const SIDES := ["l", "r", "both"]
const SURROUNDS := ["stone", "brick", "plaster"]
const COLORS := {
	"stone": Color(0.58, 0.55, 0.50), "brick": Color(0.56, 0.27, 0.19), "plaster": Color(0.90, 0.88, 0.83)}
const BREASTS := ["", "planks"]           ## key `breast_finish`: "" = like the surround, planks = white boards
const PLANK_COL := Color(0.93, 0.92, 0.89)
const PLANK_W := 0.14
const HEARTH_COL := Color(0.30, 0.29, 0.28)
const FIREBRICK := Color(0.40, 0.21, 0.14)
const SOOT := Color(0.07, 0.065, 0.06)
const MANTEL_COL := Color(0.36, 0.24, 0.15)
const LOG_COL := Color(0.24, 0.15, 0.09)
const GRATE_COL := Color(0.10, 0.10, 0.11)


static func defaults() -> Dictionary:
	return {"type": "fireplace", "w": W, "h": H, "sill": SILL, "style": "", "swing": "", "flip": false,
		"sides": "l", "surround": "stone", "breast_m": -1.0, "hearth_m": HEARTH_M, "mantel": true, "lit": true}


static func is_fireplace(o: Dictionary) -> bool:
	return str(o.get("type", "")) == "fireplace"


## Fills a fireplace's own keys (and clamps them).
static func fill(o: Dictionary) -> Dictionary:
	var d := defaults()
	if not BREASTS.has(str(o.get("breast_finish", ""))):
		o["breast_finish"] = ""
	for k: String in ["sides", "surround", "breast_m", "hearth_m", "mantel", "lit"]:
		if not o.has(k):
			o[k] = d[k]
	if not SIDES.has(str(o["sides"])):
		o["sides"] = "l"
	if not SURROUNDS.has(str(o["surround"])):
		o["surround"] = "stone"
	o["breast_m"] = clampf(float(o["breast_m"]), -1.0, 1.5)
	o["hearth_m"] = clampf(float(o["hearth_m"]), 0.0, 1.5)
	o["mantel"] = bool(o["mantel"])
	o["lit"] = bool(o["lit"])
	return o


## The open sides as a list: ["l"], ["r"] or ["l", "r"].
static func open_sides(o: Dictionary) -> Array:
	var s := str(o.get("sides", "l"))
	return ["l", "r"] if s == "both" else [s if s == "r" else "l"]


static func is_open(o: Dictionary, side: String) -> bool:
	return open_sides(o).has(side)


## How far the masonry stands out of the wall face on `side` (0 on a closed side).
static func breast(o: Dictionary, t: float, side: String) -> float:
	if not is_open(o, side):
		return 0.0
	var b := float(o.get("breast_m", -1.0))
	if b >= 0.0:
		return b
	var need := FIREBOX_D + BACK_T
	if open_sides(o).size() == 2:
		return maxf(0.0, (need - t) * 0.5)
	return maxf(0.0, need - t)


## The width of the masonry face (the breast) along the wall.
static func breast_w(o: Dictionary) -> float:
	return float(o["w"]) + 2.0 * PIER_W


## The plan frame of a fireplace: {a, d, nl, h (half the wall), t, at, u0, u1, ...}.
static func frame(plan: Dictionary, oid: String) -> Dictionary:
	var o: Dictionary = plan["openings"][oid]
	var w: Dictionary = plan["walls"][str(o["wall"])]
	var a := HousePlan.pos(plan, str(w["a"]))
	var d := (HousePlan.pos(plan, str(w["b"])) - a).normalized()
	var t := float(w["t"])
	var at := float(o["at"])
	return {"a": a, "d": d, "nl": Vector2(-d.y, d.x), "t": t, "h": t * 0.5, "at": at,
		"u0": at - float(o["w"]) * 0.5, "u1": at + float(o["w"]) * 0.5,
		"bl": breast(o, t, "l"), "br": breast(o, t, "r")}


## The front of the masonry on `side` as an offset e across the wall.
static func front_e(f: Dictionary, side: String) -> float:
	return float(f["h"]) + float(f["bl"]) if side == "l" else -(float(f["h"]) + float(f["br"]))


## The firebox's back as an offset e (for one open side; a see-through one has none).
static func back_e(f: Dictionary, o: Dictionary) -> float:
	var sides := open_sides(o)
	if sides.size() == 2:
		return NAN
	var hh := float(f["h"])
	var front := front_e(f, str(sides[0]))
	if str(sides[0]) == "l":
		return minf(-hh + BACK_T, front - 0.12)
	return maxf(hh - BACK_T, front + 0.12)


static func _pt(f: Dictionary, u: float, e: float) -> Vector2:
	return (f["a"] as Vector2) + (f["d"] as Vector2) * u + (f["nl"] as Vector2) * e


## A box in the wall's frame: u along, e across, y up (centres and sizes).
static func _box(m: HouseMesh, surface: String, f: Dictionary, uc: float, ec: float, yc: float,
		su: float, se: float, sy: float, col: Color) -> void:
	if su < 1e-4 or se < 1e-4 or sy < 1e-4:
		return
	var d := f["d"] as Vector2
	var d3 := Vector3(d.x, 0.0, d.y)
	var p := _pt(f, uc, ec)
	m.obox(surface, Transform3D(Basis(d3, Vector3.UP, d3.cross(Vector3.UP)), Vector3(p.x, yc, p.y)),
		Vector3(su, sy, se), col)


## A quad in the wall's frame from four (u, e, y) corners, facing n3.
static func _q(m: HouseMesh, f: Dictionary, c: Array, n3: Vector3, col: Color) -> void:
	var pts: Array = []
	for k: Vector3 in c:
		var p := _pt(f, k.x, k.y)
		pts.append(Vector3(p.x, k.z, p.y))
	m.quad("walls", pts[0], pts[1], pts[2], pts[3], n3, col)


## The holes a fireplace cuts in the wall's face on `side`: [[u0, u1, y0, y1]] or [].
static func face_holes(o: Dictionary, side: String, fy: float, cy: float) -> Array:
	if not is_open(o, side):
		return []
	var y0 := fy + float(o["sill"])
	return [[float(o["at"]) - float(o["w"]) * 0.5, float(o["at"]) + float(o["w"]) * 0.5, y0,
		minf(y0 + float(o["h"]), cy)]]


## Everything a fireplace draws inside the house, into m ("walls"): the breast, the
## firebox lining, the surround and mantel, the hearth, the logs. `c_with` is the
## cutaway role of things that go with the wall; the hearth stays on the floor.
static func emit(m: HouseMesh, plan: Dictionary, oid: String, fy: float, cy: float,
		c_with: Color = Color(0, 0, 0, 0), exposed: Dictionary = {"l": true, "r": true}) -> void:
	var o: Dictionary = plan["openings"][oid]
	var f := frame(plan, oid)
	var hh := float(f["h"])
	var u0 := float(f["u0"])
	var u1 := float(f["u1"])
	var at := float(f["at"])
	var y0 := fy + float(o["sill"])
	var y1 := minf(y0 + float(o["h"]), cy - 0.05)
	var col: Color = COLORS.get(str(o["surround"]), COLORS["stone"])
	var c1_keep := m.c1
	var c0_keep := m.c0
	m.c1.a = HouseInteriorBuilder.REVEAL_FLAG      # no skirting board painted on masonry
	m.c1.b = 0.0
	m.c0 = c_with
	var sides := open_sides(o)
	var bw := breast_w(o)
	# the breast: piers either side, a lintel over the opening, a raised hearth's front under it
	for side: String in sides:
		var b := float(f["bl"]) if side == "l" else float(f["br"])
		if b < 0.005 or not bool(exposed.get(side, true)):
			continue
		var sg := 1.0 if side == "l" else -1.0
		var ec := sg * (hh + b * 0.5)
		var pw := (bw - float(o["w"])) * 0.5
		var planks := str(o.get("breast_finish", "")) == "planks"
		var bcol: Color = PLANK_COL if planks else col
		_box(m, "walls", f, u0 - pw * 0.5, ec, (fy + cy) * 0.5, pw, b, cy - fy, bcol)
		_box(m, "walls", f, u1 + pw * 0.5, ec, (fy + cy) * 0.5, pw, b, cy - fy, bcol)
		_box(m, "walls", f, at, ec, (y1 + cy) * 0.5, u1 - u0, b, cy - y1, bcol)
		if planks:
			# the joints between the boards, and stone round the firebox up to the mantel
			var ef0 := sg * (hh + b)
			var nb := maxi(int(round(bw / PLANK_W)), 2)
			var stone_top := y1 + SURR_W + MANTEL_GAP
			# only over the boards: run down to the floor they crossed the firebox's mouth
			for i in range(1, nb):
				_box(m, "walls", f, at - bw * 0.5 + bw * float(i) / float(nb), ef0 + sg * 0.001, (stone_top + cy) * 0.5,
					0.008, 0.004, cy - stone_top, PLANK_COL.darkened(0.22))
			_box(m, "walls", f, at, ef0 + sg * 0.008, (y1 + stone_top) * 0.5, bw, 0.016, stone_top - y1, col)
			_box(m, "walls", f, u0 - pw * 0.5, ef0 + sg * 0.008, (fy + y1) * 0.5, pw, 0.016, y1 - fy, col)
			_box(m, "walls", f, u1 + pw * 0.5, ef0 + sg * 0.008, (fy + y1) * 0.5, pw, 0.016, y1 - fy, col)
		if y0 > fy + 0.01:
			_box(m, "walls", f, at, ec, (fy + y0) * 0.5, u1 - u0, b, y0 - fy, col)
	# the firebox: floor, two sides, the soffit and (one side open) the back
	var e_a := front_e(f, str(sides[0]))
	var e_b := front_e(f, "r") if sides.size() == 2 else back_e(f, o)
	var e_lo := minf(e_a, e_b)
	var e_hi := maxf(e_a, e_b)
	var d := f["d"] as Vector2
	var d3 := Vector3(d.x, 0.0, d.y)
	var nl := f["nl"] as Vector2
	var n3 := Vector3(nl.x, 0.0, nl.y)
	_q(m, f, [Vector3(u0, e_lo, y0 + 0.002), Vector3(u0, e_hi, y0 + 0.002), Vector3(u1, e_hi, y0 + 0.002),
		Vector3(u1, e_lo, y0 + 0.002)], Vector3.UP, HEARTH_COL)
	_q(m, f, [Vector3(u0, e_lo, y0), Vector3(u0, e_lo, y1), Vector3(u0, e_hi, y1), Vector3(u0, e_hi, y0)], d3, FIREBRICK)
	_q(m, f, [Vector3(u1, e_lo, y0), Vector3(u1, e_hi, y0), Vector3(u1, e_hi, y1), Vector3(u1, e_lo, y1)], -d3, FIREBRICK)
	_q(m, f, [Vector3(u0, e_lo, y1), Vector3(u1, e_lo, y1), Vector3(u1, e_hi, y1), Vector3(u0, e_hi, y1)], Vector3.DOWN, SOOT)
	if sides.size() == 1:
		var eb := back_e(f, o)
		var facing := n3 if str(sides[0]) == "l" else -n3
		_q(m, f, [Vector3(u0, eb, y0), Vector3(u1, eb, y0), Vector3(u1, eb, y1), Vector3(u0, eb, y1)], facing,
			FIREBRICK.lerp(SOOT, 0.55))
	# the surround, the mantel and the hearth on each open face
	for side: String in sides:
		if not bool(exposed.get(side, true)):
			continue
		var sg := 1.0 if side == "l" else -1.0
		var ef := front_e(f, side)
		var es := ef + sg * SURR_T * 0.5
		var top := y1 + SURR_W
		_box(m, "walls", f, u0 - SURR_W * 0.5, es, (fy + top) * 0.5, SURR_W, SURR_T, top - fy, col.darkened(0.08))
		_box(m, "walls", f, u1 + SURR_W * 0.5, es, (fy + top) * 0.5, SURR_W, SURR_T, top - fy, col.darkened(0.08))
		_box(m, "walls", f, at, es, (y1 + top) * 0.5, u1 - u0, SURR_T, top - y1, col.darkened(0.08))
		if bool(o.get("mantel", true)) and top + MANTEL_GAP + MANTEL_T < cy - 0.05:
			var my := top + MANTEL_GAP + MANTEL_T * 0.5
			_box(m, "walls", f, at, ef + sg * MANTEL_D * 0.5, my, bw + 0.1, MANTEL_D, MANTEL_T, MANTEL_COL)
		var hd := float(o.get("hearth_m", HEARTH_M))
		if hd > 0.01:
			m.c0 = Color(0, 0, 0, 0)
			var ht := maxf(HEARTH_T, float(o["sill"]))
			_box(m, "walls", f, at, ef + sg * hd * 0.5, fy + ht * 0.5, (u1 - u0) + 2.0 * (SURR_W + HEARTH_WIDE),
				hd, ht, HEARTH_COL)
			m.c0 = c_with
	# a grate and two logs on the firebox floor
	var ec2 := (e_lo + e_hi) * 0.5
	var depth := e_hi - e_lo
	var lw := minf((u1 - u0) * 0.7, 0.75)
	_box(m, "walls", f, at, ec2, y0 + 0.04, lw + 0.08, minf(depth * 0.6, 0.35), 0.03, GRATE_COL)
	_box(m, "walls", f, at, ec2 - depth * 0.08, y0 + 0.1, lw, 0.1, 0.1, LOG_COL)
	_box(m, "walls", f, at, ec2 + depth * 0.08, y0 + 0.19, lw * 0.85, 0.09, 0.09, LOG_COL.darkened(0.2))
	m.c0 = c0_keep
	m.c1 = c1_keep


## The breast boxes a body bumps into (closed solids for the collision mesh), plus a
## raised hearth: [[centre Vector3, size Vector3, basis]].
static func collision(m: HouseMesh, plan: Dictionary, oid: String, fy: float, cy: float) -> void:
	var o: Dictionary = plan["openings"][oid]
	var f := frame(plan, oid)
	var hh := float(f["h"])
	for side: String in open_sides(o):
		var b := float(f["bl"]) if side == "l" else float(f["br"])
		var sg := 1.0 if side == "l" else -1.0
		if b > 0.005:
			_box(m, "col", f, float(f["at"]), sg * (hh + b * 0.5), (fy + cy) * 0.5, breast_w(o), b, cy - fy,
				HouseInteriorBuilder.WALL_DEFAULT)
		if float(o["sill"]) > 0.15:
			var hd := float(o.get("hearth_m", HEARTH_M))
			var ef := front_e(f, side)
			_box(m, "col", f, float(f["at"]), ef + sg * hd * 0.5, fy + float(o["sill"]) * 0.5,
				float(o["w"]) + 2.0 * (SURR_W + HEARTH_WIDE), hd, float(o["sill"]), HouseInteriorBuilder.WALL_DEFAULT)


## The plan marks the 2D view draws: {breasts: [poly], hearths: [poly], box: poly
## (the firebox), fire: Vector2 (its middle)}.
static func plan_marks(plan: Dictionary, oid: String) -> Dictionary:
	var o: Dictionary = plan["openings"][oid]
	var f := frame(plan, oid)
	var hh := float(f["h"])
	var u0 := float(f["u0"])
	var u1 := float(f["u1"])
	var at := float(f["at"])
	var bw := breast_w(o)
	var out := {"breasts": [], "hearths": [], "box": PackedVector2Array(), "fire": Vector2.ZERO}
	for side: String in open_sides(o):
		var sg := 1.0 if side == "l" else -1.0
		var b := float(f["bl"]) if side == "l" else float(f["br"])
		if b > 0.005:
			(out["breasts"] as Array).append(_rect(f, at - bw * 0.5, at + bw * 0.5, sg * hh, sg * (hh + b)))
		var ef := front_e(f, side)
		var hd := float(o.get("hearth_m", HEARTH_M))
		if hd > 0.01:
			var half := (u1 - u0) * 0.5 + SURR_W + HEARTH_WIDE
			(out["hearths"] as Array).append(_rect(f, at - half, at + half, ef, ef + sg * hd))
	var sides := open_sides(o)
	var e_a := front_e(f, str(sides[0]))
	var e_b := front_e(f, "r") if sides.size() == 2 else back_e(f, o)
	out["box"] = _rect(f, u0, u1, e_a, e_b)
	out["fire"] = _pt(f, at, (e_a + e_b) * 0.5)
	return out


static func _rect(f: Dictionary, ua: float, ub: float, ea: float, eb: float) -> PackedVector2Array:
	var poly := PackedVector2Array([_pt(f, ua, ea), _pt(f, ub, ea), _pt(f, ub, eb), _pt(f, ua, eb)])
	return HouseGeo.ccw(poly)


## Where the fire burns, for a placed house's fire node: {pos Vector3 (the firebox's floor
## middle), along Vector3 (the wall's direction), w, h, depth, storey, lit, id}, one per
## fireplace of every storey.
static func fires(doc: Dictionary) -> Array:
	var out: Array = []
	for si in HouseDoc.count(doc):
		var plan := HouseDoc.storey(doc, si)
		var fy := HouseDoc.storey_y(doc, si)
		for oid: String in plan["openings"]:
			var o: Dictionary = plan["openings"][oid]
			if not is_fireplace(o):
				continue
			var mk := plan_marks(plan, oid)
			var f := frame(plan, oid)
			var d := f["d"] as Vector2
			var sides := open_sides(o)
			var e_a := front_e(f, str(sides[0]))
			var e_b := front_e(f, "r") if sides.size() == 2 else back_e(f, o)
			var c: Vector2 = mk["fire"]
			out.append({"id": "%d:%s" % [si, oid], "storey": si, "lit": bool(o.get("lit", true)),
				"pos": Vector3(c.x, fy + float(o["sill"]), c.y), "along": Vector3(d.x, 0.0, d.y),
				"w": float(o["w"]), "h": float(o["h"]), "depth": absf(e_b - e_a)})
	return out
