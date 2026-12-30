class_name HouseInteriorBuilder
extends RefCounted

## The inside of a house with a plan (F-043 Phase 3): per storey the inside
## faces of every wall with real door and window holes (and the jambs that
## close them), floors with the voids and stairwells cut, ceilings, the slab
## edge round every void, guard rails where a void edge is not a wall, door
## leaves standing open, interior window glass and the stairs. Plus the
## collision (a hidden mesh of solids, as the vehicles do it: walls with door
## gaps, slabs, ramp slabs for the stairs) and a few room lights.
##
## Pure geometry in `build_all(doc)`; `attach(root, spec)` makes the nodes and
## caches the meshes by the plan's hash (rebuilding every prop does not
## re-mesh an unchanged house). Frame: the house's own, y = 0 at the ground
## floor, plan (x, z). Winding: every triangle goes through HouseMesh.tri.
##
## The outer walls' OUTSIDE is the shell's (BuildingBuilder / HouseShell). Each
## outer wall gets only its inside face here, plus the jambs that join it to the
## shell's hole.

const SURFACES := ["walls", "floors", "trim", "glass", "fixtures"]
## The outside face of the outer walls and a base slab, drawn only while a
## cutaway view hides the real shell (its own hidden mesh, S<n>_skin).
const SKIN := "skin"
const CAP := Color(0.20, 0.20, 0.22)          ## the cut top of a wall (a section's poché)
const CASING := Color(0.95, 0.94, 0.91)
const CASING_W := 0.07
const CASING_T := 0.012
const SKIN_BASE := Color(0.52, 0.50, 0.48)
const SKIN_BELOW_M := 0.3
const PATTERNS := {"wood": 1.0, "tile": 2.0, "carpet": 3.0, "concrete": 4.0, "stone": 5.0, "pine": 1.0, "tile_beige": 2.0}
const FLOOR_LIFT := 0.005          ## floors sit this far over the storey height
const ZONE_FLOOR_LIFT := 0.003     ## a zone's own floor lies this far over the room's
const GUARD_H := 1.0
const POST_STEP_M := 1.2
const WALK_GAP_M := 0.9            ## a doorway never collides narrower than this
const SLAB_T0 := 0.3               ## the ground slab's thickness
const CEIL_T := 0.15               ## the top ceiling's slab
const RAMP_RUN := 1.6              ## the invisible ramp outside a ground door
const RAMP_DROP := 0.7
const RAMP_T := 0.2
const LEAF_T := 0.04
const MAX_LIGHTS := 8
const VISIBLE_END_M := 60.0

const WALL_DEFAULT := Color(0.89, 0.86, 0.80)
const CEILING := Color(0.93, 0.92, 0.89)
const REVEAL := Color(0.90, 0.89, 0.86)
const REVEAL_FLAG := 1.0           ## CUSTOM1.w on a doorway's jambs: house_albedo paints no skirting there
const RIM := Color(0.74, 0.70, 0.64)
const LEAF := Color(0.78, 0.73, 0.64)
const GLASS := Color(0.62, 0.76, 0.86, 0.28)
const RAIL_COL := Color(0.28, 0.20, 0.13)
const PAINTS := {
	"white": Color(0.94, 0.94, 0.92), "cream": Color(0.90, 0.85, 0.72),
	"grey": Color(0.62, 0.63, 0.65), "blue": Color(0.55, 0.68, 0.82),
	"green": Color(0.62, 0.76, 0.60), "yellow": Color(0.92, 0.82, 0.45),
	"beige": Color(0.84, 0.77, 0.64), "sage": Color(0.63, 0.69, 0.56)}
const FLOORS := {
	"wood": Color(0.55, 0.38, 0.22), "tile": Color(0.78, 0.78, 0.76),
	"carpet": Color(0.52, 0.48, 0.46), "concrete": Color(0.58, 0.58, 0.57),
	"stone": Color(0.55, 0.52, 0.48), "pine": Color(0.74, 0.53, 0.29),
	"tile_beige": Color(0.80, 0.74, 0.64)}
const TILE_ROOMS := ["bathroom", "kitchen", "utility"]

static var _cache: Dictionary = {}
static var _cache_order: Array = []
const CACHE_MAX := 16
static var stat_builds := 0          ## meshes made (a cache hit does not count)
static var stat_hits := 0
static var _mats: Dictionary = {}


# --- the build -----------------------------------------------------------------

## Everything the interior needs, pure:
## {storeys: [HouseMesh], collision: HouseMesh, lights: [..], gaps: [..],
##  stats: {wall_area, wall_expected, ...}}
static func build_all(doc: Dictionary, step_m: float = -1.0, pieces: Array = [], vault_pieces: Array = []) -> Dictionary:
	# vaulted ceilings (HouseVault) follow the roof pieces; {} = every ceiling flat
	var vctx := HouseVault.context(doc, vault_pieces if not vault_pieces.is_empty() else pieces)
	var storeys: Array = []
	var lights: Array = []
	var gaps: Array = []
	var wall_area := 0.0
	var wall_expected := 0.0
	var floor_area := 0.0
	var floor_expected := 0.0
	for si in HouseDoc.count(doc):
		var plan := HouseDoc.storey(doc, si)
		var rooms := HousePlan.rooms(plan)
		var m := HouseMesh.new()
		m.c1 = Color(HouseDoc.storey_y(doc, si), HouseDoc.ceiling_y(doc, si), 0.0, 0.0)
		var vc: Dictionary = vctx if si == HouseDoc.count(doc) - 1 else {}
		var ex := _walls(m, doc, si, plan, rooms, vc)
		m.c0 = Color(0, 0, 0, 0)
		wall_expected += ex
		_floors(m, doc, si, plan, rooms, vc)
		m.c0 = Color(0, 0, 0, 0)
		m.c1.b = 0.0
		_rims(m, doc, si, plan)
		HouseFixtures.emit(m, doc, si)
		m.c0 = Color(0, 0, 0, 0)
		for st: Dictionary in doc["stairs"]:
			if int(st["storey"]) == si:
				var ssol := HouseDoc.stair_solved(doc, str(st["id"]))
				if ssol.get("spiral") is Dictionary and not ((ssol["spiral"] as Dictionary).get("run", {}) as Dictionary).is_empty():
					# a straight top landing's rails stop where the opening does
					ssol = ssol.duplicate()
					ssol["open_above"] = HouseDoc.voids(doc, si + 1)
				HouseStairs.emit(m, ssol, HouseDoc.storey_y(doc, si))
		wall_area += float(m.tags.get("wallface", 0.0))
		floor_area += float(m.tags.get("floor", 0.0))
		storeys.append(m)
		lights.append_array(_room_lights(doc, si, rooms, vc))
		var sgaps := door_gaps(doc, si, plan)
		gaps.append_array(sgaps)
		if si == 0 and step_m > 0.0:
			m.c0 = Color(0, 0, 0, 0)
			_door_steps(m, plan, sgaps, HouseDoc.storey_y(doc, 0), step_m)
	lights.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["area"]) > float(b["area"]))
	if lights.size() > MAX_LIGHTS:
		lights.resize(MAX_LIGHTS)
	var res := {"storeys": storeys, "collision": collision_mesh(doc, step_m, pieces), "lights": lights, "gaps": gaps,
		"stats": {"wall_area": wall_area, "wall_expected": wall_expected, "floor_area": floor_area}}
	if HouseOutdoor.has_any(doc) or HouseBarriers.has_any(doc):
		var om := HouseMesh.new()
		HouseOutdoorBuilder.emit(om, doc, outdoor_fs(step_m))
		res["outdoor"] = om
	return res


## The floor step the outdoor objects are built against (the shell's, else a plain 0.35 m).
static func outdoor_fs(step_m: float) -> float:
	return step_m if step_m > 0.0 else 0.35


static func _paint_color(id: String) -> Color:
	return PAINTS.get(id, WALL_DEFAULT) if id != "" else WALL_DEFAULT


static func _floor_kind(r: Dictionary) -> String:
	var f := str(r.get("floor", ""))
	if FLOORS.has(f):
		return f
	return "tile" if TILE_ROOMS.has(str(r.get("type", ""))) else "wood"


static func _floor_color(r: Dictionary) -> Color:
	return FLOORS[_floor_kind(r)]


## The room that holds a plan point (the smallest whose floor holds it, an
## island's outside excluded), or {}.
static func room_holding(rooms: Array, p: Vector2) -> Dictionary:
	var best: Dictionary = {}
	for r: Dictionary in rooms:
		if not Geometry2D.is_point_in_polygon(p, r["net"]):
			continue
		var in_hole := false
		for h: Dictionary in r["holes"]:
			if Geometry2D.is_point_in_polygon(p, h["outer"]):
				in_hole = true
		if in_hole:
			continue
		if best.is_empty() or float(r["area"]) < float(best["area"]):
			best = r
	return best


## A wall side's point at height y: u along the wall from node a, `side` +1
## left / -1 right, on the face line.
static func _fp(a: Vector2, d: Vector2, n: Vector2, h: float, u: float, y: float) -> Vector3:
	return Vector3(a.x + d.x * u + n.x * h, y, a.y + d.y * u + n.y * h)


static func _is_exposed(outer: PackedVector2Array, probe: Vector2) -> bool:
	return outer.size() < 3 or Geometry2D.is_point_in_polygon(probe, outer)


## The wall faces of one storey into m ("walls"), the jambs, door leaves and
## interior glass. Returns the area the faces SHOULD have (the check pins the
## emitted area to it).
static func _walls(m: HouseMesh, doc: Dictionary, si: int, plan: Dictionary, rooms: Array, vc: Dictionary = {}) -> float:
	var fy := HouseDoc.storey_y(doc, si)
	var cy := HouseDoc.ceiling_y(doc, si)
	var outer := HousePlan.outer_poly(plan)
	var outer_ids := HousePlan.outer_walls(plan)
	var count := HouseDoc.count(doc)
	var skin_y0 := fy - (SKIN_BELOW_M if si == 0 else float(plan.get("joist_m", HousePlan.JOIST_M)))
	var skin_y1 := cy + (HouseDoc.PLATE_M if si == count - 1 else 0.0)
	var expected := 0.0
	var wids: Array = (plan["walls"] as Dictionary).keys()
	wids.sort()
	if outer.size() >= 3:
		# the base the cutaway stands on (doorways have no room floor)
		m.c0 = Color(0, 0, 0, 0)
		m.fill(SKIN, outer, HouseDoc.voids(doc, si) if si > 0 else [], fy - 0.004, true, SKIN_BASE)
	for wid: String in wids:
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		var wl := a.distance_to(b)
		if wl < 1e-4:
			continue
		var d := (b - a) / wl
		var nl := Vector2(-d.y, d.x)
		var h := float(w["t"]) * 0.5
		var info := HouseCut.wall_info(plan, wid, outer_ids, outer)
		var wn: Vector2 = info["n"]
		var c_wall := Color(wn.x, wn.y, float(info["kind"]), float(HouseCut.ROLE_WALL))
		var c_with := Color(wn.x, wn.y, float(info["kind"]), float(HouseCut.ROLE_WITH_WALL))
		m.c0 = c_wall
		var faces := HousePlan.wall_faces(plan, wid)
		var ops := HousePlan.openings_on(plan, wid)
		var holes: Array = []
		var exposed := {}
		for side in ["l", "r"]:
			var n2 := nl if side == "l" else -nl
			var f: Array = faces[side]
			exposed[side] = _is_exposed(outer, ((f[0] as Vector2) + (f[1] as Vector2)) * 0.5 + n2 * 0.06)
		# a door or window cuts both faces; a fireplace only the faces it is open on
		var side_holes := {"l": [], "r": []}
		for oid: String in ops:
			var o: Dictionary = plan["openings"][oid]
			if HouseFireplace.is_fireplace(o):
				for sd: String in ["l", "r"]:
					(side_holes[sd] as Array).append_array(HouseFireplace.face_holes(o, sd, fy, cy))
				continue
			var y0 := fy + float(o["sill"])
			var y1 := minf(y0 + float(o["h"]), cy)
			holes.append([float(o["at"]) - float(o["w"]) * 0.5, float(o["at"]) + float(o["w"]) * 0.5, y0, y1])
		for sd: String in ["l", "r"]:
			side_holes[sd] = holes + (side_holes[sd] as Array)
		# a flush panel's box sits in the stud bay: its face side has a hole (F-061 P2a)
		for fx_v: Variant in HouseFixtures.list(doc, si):
			var pf: Dictionary = fx_v
			if str(pf.get("kind", "")) != "panel" or str(pf.get("wall", "")) != wid:
				continue
			var plc := LoadCenter.of(pf)
			if LoadCenter.read_only(plc) or str(plc.get("mount", "flush")) != "flush":
				continue
			var pbx := LoadCenter.box_size(plc)
			var pat := float(pf.get("at", 0.0))
			var py := fy + float(pf.get("y", float((HouseFixtures.KINDS["panel"] as Dictionary)["y"])))
			var psd := str(pf.get("side", "l"))
			(side_holes[psd] as Array).append([pat - pbx.x * 0.5, pat + pbx.x * 0.5,
				maxf(py - pbx.y * 0.5, fy), minf(py + pbx.y * 0.5, cy)])
		var fin: Dictionary = w.get("fin", {}) if w.get("fin") is Dictionary else {}
		for side in ["l", "r"]:
			var n2 := nl if side == "l" else -nl
			var f: Array = faces[side]
			var u0: float = ((f[0] as Vector2) - a).dot(d)
			var u1: float = ((f[1] as Vector2) - a).dot(d)
			var lo := minf(u0, u1)
			var hi := maxf(u0, u1)
			var fholes: Array = side_holes[side]
			if not exposed[side]:
				# the outside of an outer wall: only the cutaway's skin draws it
				if int(info["kind"]) == HouseCut.KIND_OUTER:
					var n3s := Vector3(n2.x, 0.0, n2.y)
					for r: Array in HouseGeo.panel_rects(lo, hi, skin_y0, skin_y1, fholes):
						var below := float(r[3]) <= fy + 1e-4
						m.quad(SKIN, _fp(a, d, n2, h, float(r[0]), float(r[2])), _fp(a, d, n2, h, float(r[1]), float(r[2])),
							_fp(a, d, n2, h, float(r[1]), float(r[3])), _fp(a, d, n2, h, float(r[0]), float(r[3])), n3s,
							SKIN_BASE if below else Color.WHITE)
				continue
			var room := room_holding(rooms, ((f[0] as Vector2) + (f[1] as Vector2)) * 0.5 + n2 * 0.06)
			var paint := str(fin.get(side, "")) if fin.get(side) is String else ""
			if paint == "":
				paint = str(room.get("paint", ""))
			var col := _paint_color(paint)
			var n3 := Vector3(n2.x, 0.0, n2.y)
			var rects := HouseGeo.panel_rects(lo, hi, fy, cy, fholes)
			for r: Array in rects:
				m.quad("walls", _fp(a, d, n2, h, float(r[0]), float(r[2])), _fp(a, d, n2, h, float(r[1]), float(r[2])),
					_fp(a, d, n2, h, float(r[1]), float(r[3])), _fp(a, d, n2, h, float(r[0]), float(r[3])), n3, col)
				m.add_tag_area("wallface", (float(r[1]) - float(r[0])) * (float(r[3]) - float(r[2])))
			if not vc.is_empty():
				var vs := HouseVault.setting(room)
				var prof: Array = []
				if not vs.is_empty():
					prof = HouseVault.face_profile(vc["model"], vs, fy, cy, a, d, n2 * h, lo, hi)
				elif not (vc.get("areas", []) as Array).is_empty():
					prof = HouseVault.face_profile_areas(vc["model"], vc["areas"], fy, cy, a, d, n2 * h, n2 * 0.06, lo, hi)
				if not prof.is_empty():
					HouseVault.emit_face(m, prof, cy, n3, col, func(u: float, y: float) -> Vector3:
						return _fp(a, d, n2, h, u, y))
			var hole_a := 0.0
			for hl: Array in fholes:
				var cu0 := clampf(float(hl[0]), lo, hi)
				var cu1 := clampf(float(hl[1]), lo, hi)
				hole_a += maxf(cu1 - cu0, 0.0) * maxf(float(hl[3]) - float(hl[2]), 0.0)
			expected += (hi - lo) * (cy - fy) - hole_a
		var any_exposed: bool = bool(exposed["l"]) or bool(exposed["r"])
		var both: bool = bool(exposed["l"]) and bool(exposed["r"])
		if not any_exposed:
			continue
		_cap(m, plan, wid, a, d, h, ops, fy, cy)
		for oid: String in ops:
			var o: Dictionary = plan["openings"][oid]
			if HouseFireplace.is_fireplace(o):
				m.c0 = c_wall
				HouseFireplace.emit(m, plan, oid, fy, cy, c_with, exposed)
				continue
			m.c0 = c_wall
			_reveal(m, a, d, nl, h, o, fy, cy, c_with)
			m.c0 = c_with
			for side in ["l", "r"]:
				if exposed[side]:
					_casing(m, a, d, nl if side == "l" else -nl, h, o, fy, cy)
			var typ := str(o["type"])
			if typ == "door":
				_leaves(m, a, d, nl, h, o, fy, cy, both, bool(exposed["l"]))
			elif typ == "window" and both:
				var mid := float(o["at"])
				var y0 := fy + float(o["sill"])
				var y1 := minf(y0 + float(o["h"]), cy)
				var gu0 := mid - float(o["w"]) * 0.5
				var gu1 := mid + float(o["w"]) * 0.5
				m.quad2("glass", _fp(a, d, nl, 0.0, gu0, y0), _fp(a, d, nl, 0.0, gu1, y0),
					_fp(a, d, nl, 0.0, gu1, y1), _fp(a, d, nl, 0.0, gu0, y1), Vector3(nl.x, 0.0, nl.y), GLASS)
	_joints(m, plan, rooms, outer_ids, outer, fy, cy)
	return expected


## What closes the walls where they meet, so one wall can drop in a cutaway and
## leave no hole in the next. Where three or more meet, the bands leave a piece
## between them (HousePlan.joint): a wall running straight through the node owns
## it as a post (its faces toward the other walls, and its top). Walls that end
## there, or turn a corner, get an end face. All of it lies inside the walls as
## built, so it is ROLE_JOINT (drawn only once the storey is opened). A wall
## ending in the open gets a real end.
static func _joints(m: HouseMesh, plan: Dictionary, rooms: Array, outer_ids: Array,
		outer: PackedVector2Array, fy: float, cy: float) -> void:
	var nids: Array = (plan["nodes"] as Dictionary).keys()
	nids.sort()
	for nid: String in nids:
		var fan := HousePlan._fan(plan, nid)
		if fan.is_empty():
			continue
		var edges: Array = []      # per wall: [right corner, left corner] walking away from the node
		var cols: Array = []       # its cut data
		for f: Array in fan:
			var c := HousePlan._end_corners(plan, str(f[0]), nid)
			edges.append([c[1], c[0]])
			var info := HouseCut.wall_info(plan, str(f[0]), outer_ids, outer)
			var wn: Vector2 = info["n"]
			cols.append(Color(wn.x, wn.y, float(info["kind"]), float(HouseCut.ROLE_JOINT)))
		if fan.size() == 1:
			m.c0 = Color(cols[0].r, cols[0].g, cols[0].b, float(HouseCut.ROLE_WALL))
			var dir: Vector2 = fan[0][1]
			var probe := HousePlan.pos(plan, nid) - dir * 0.06
			_end_face(m, edges[0], -dir, fy, cy, _paint_color(str(room_holding(rooms, probe).get("paint", ""))))
			continue
		var through := {}          # walls that run on as another: index -> its partner
		for i in fan.size():
			for j in range(i + 1, fan.size()):
				if (fan[i][1] as Vector2).dot(fan[j][1]) < -0.999 and is_equal_approx(cols[i].b, cols[j].b):
					through[i] = j
					through[j] = i
		var post := HousePlan.joint(plan, nid)
		for i in fan.size():
			m.c0 = cols[i]
			var runs_on := through.has(i)
			if post.size() >= 3 and (runs_on or through.is_empty()):
				if runs_on and int(through[i]) < i:
					continue           # its partner drew the post
				m.fill("walls", post, [], cy, true, CAP)
				for k in fan.size():
					if k == i or (runs_on and k == int(through[i])):
						continue
					var to: Vector2 = fan[k][1]
					_end_face(m, edges[k], to, fy, cy, _side_paint(plan, rooms, str(fan[i][0]), to))
			elif not runs_on:
				_end_face(m, edges[i], -(fan[i][1] as Vector2), fy, cy, CAP)
			elif not is_equal_approx(float(plan["walls"][fan[i][0]]["t"]), float(plan["walls"][fan[int(through[i])][0]]["t"])):
				# a straight run that changes thickness: the step shows as built too
				m.c0.a = float(HouseCut.ROLE_WALL)
				_end_face(m, edges[i], -(fan[i][1] as Vector2), fy, cy, WALL_DEFAULT)
	m.c0 = Color(0, 0, 0, 0)


## A wall's end, standing on the plan line e = [p, q], facing the side `to` points to.
static func _end_face(m: HouseMesh, e: Array, to: Vector2, fy: float, cy: float, col: Color) -> void:
	var p: Vector2 = e[0]
	var q: Vector2 = e[1]
	if p.distance_to(q) < 1e-5:
		return
	var n := (q - p).orthogonal().normalized()
	if n.dot(to) < 0.0:
		n = -n
	m.wall_quad("walls", p, q, fy, cy, n, col)


## The paint of wall `wid` on the side `to` points to.
static func _side_paint(plan: Dictionary, rooms: Array, wid: String, to: Vector2) -> Color:
	var w: Dictionary = plan["walls"][wid]
	var d := (HousePlan.pos(plan, str(w["b"])) - HousePlan.pos(plan, str(w["a"]))).normalized()
	var nl := Vector2(-d.y, d.x)
	var side := "l" if nl.dot(to) > 0.0 else "r"
	var fin: Dictionary = w.get("fin", {}) if w.get("fin") is Dictionary else {}
	var paint := str(fin.get(side, "")) if fin.get(side) is String else ""
	if paint == "":
		var f: Array = HousePlan.wall_faces(plan, wid)[side]
		var n2 := nl if side == "l" else -nl
		paint = str(room_holding(rooms, ((f[0] as Vector2) + (f[1] as Vector2)) * 0.5 + n2 * 0.06).get("paint", ""))
	return _paint_color(paint)


## The four sides of a hole through the wall, joining its two faces.
static func _reveal(m: HouseMesh, a: Vector2, d: Vector2, nl: Vector2, h: float, o: Dictionary,
		fy: float, cy: float, c_with: Color = Color(0, 0, 0, 0)) -> void:
	var at := float(o["at"])
	var u0 := at - float(o["w"]) * 0.5
	var u1 := at + float(o["w"]) * 0.5
	var y0 := fy + float(o["sill"])
	if float(o["sill"]) < 0.01:
		y0 = fy + FLOOR_LIFT
	var y1 := minf(fy + float(o["sill"]) + float(o["h"]), cy)
	var d3 := Vector3(d.x, 0.0, d.y)
	# the jambs are not wall faces: no skirting board runs round them into the opening
	# (CUSTOM1.w = 1 tells house_albedo so)
	var c1_keep := m.c1
	m.c1.a = REVEAL_FLAG
	# a sill over the knee would lie in the cut wall's top: it goes with the wall
	var c_keep := m.c0
	if y0 > fy + HouseCut.KNEE_M - 1e-3:
		m.c0 = c_with
	m.quad("walls", _fp(a, d, nl, h, u0, y0), _fp(a, d, nl, h, u1, y0), _fp(a, d, nl, -h, u1, y0),
		_fp(a, d, nl, -h, u0, y0), Vector3.UP, REVEAL)
	m.c0 = c_keep
	if y1 < cy - 1e-4:
		m.quad("walls", _fp(a, d, nl, h, u0, y1), _fp(a, d, nl, h, u1, y1), _fp(a, d, nl, -h, u1, y1),
			_fp(a, d, nl, -h, u0, y1), Vector3.DOWN, REVEAL)
	m.quad("walls", _fp(a, d, nl, h, u0, y0), _fp(a, d, nl, h, u0, y1), _fp(a, d, nl, -h, u0, y1),
		_fp(a, d, nl, -h, u0, y0), d3, REVEAL)
	m.quad("walls", _fp(a, d, nl, h, u1, y0), _fp(a, d, nl, h, u1, y1), _fp(a, d, nl, -h, u1, y1),
		_fp(a, d, nl, -h, u1, y0), -d3, REVEAL)
	m.c1 = c1_keep


## Door leaves standing open at 90 degrees. "l" hinges at the a-side jamb, "r"
## at the b-side; the leaf opens to the left of a to b, `flip` to the right.
## A door in an outside wall opens to the inside. Sliding and pocket doors are
## drawn as an open doorway, and a garage door rolls up (no leaf).
static func _leaves(m: HouseMesh, a: Vector2, d: Vector2, nl: Vector2, h: float, o: Dictionary,
		fy: float, cy: float, both_sides: bool, left_exposed: bool) -> void:
	var style := str(o.get("style", "single"))
	if style in ["sliding", "pocket", "garage"]:
		return
	var at := float(o["at"])
	var wd := float(o["w"])
	var swing := str(o.get("swing", "l"))
	var open_left := not bool(o.get("flip", false))
	if not both_sides:
		open_left = left_exposed
	var no := nl if open_left else -nl
	var y0 := fy + FLOOR_LIFT
	var hh := minf(float(o["h"]), cy - y0 - 0.02)
	var leaves: Array = []
	if style == "double":
		leaves = [[at - wd * 0.5, 1.0, wd * 0.5], [at + wd * 0.5, -1.0, wd * 0.5]]
	else:
		var hinge := at - wd * 0.5 if swing != "r" else at + wd * 0.5
		leaves = [[hinge, 1.0 if swing != "r" else -1.0, wd]]
	for lf: Array in leaves:
		var uh := float(lf[0])
		var e := float(lf[1])
		var ln: float = float(lf[2]) - 0.02
		var cu := uh + e * LEAF_T * 0.5
		var cen2 := a + d * cu + no * (h + ln * 0.5)
		var d3 := Vector3(d.x, 0.0, d.y)
		var o3 := Vector3(no.x, 0.0, no.y)
		var xf := Transform3D(Basis(d3, Vector3.UP, d3.cross(Vector3.UP)),
			Vector3(cen2.x, y0 + hh * 0.5, cen2.y))
		# the box is LEAF_T along the wall, ln out of it
		m.obox("walls", Transform3D(Basis(o3, Vector3.UP, o3.cross(Vector3.UP)), xf.origin),
			Vector3(ln, hh, LEAF_T), LEAF)


## The cut top of a wall: its band at ceiling height (unseen under the ceiling
## until a cutaway brings it down to the knee), left open over doorways.
static func _cap(m: HouseMesh, plan: Dictionary, wid: String, a: Vector2, d: Vector2, h: float,
		ops: Array, fy: float, cy: float) -> void:
	var nl := Vector2(-d.y, d.x)
	var pieces: Array = [HousePlan.outline(plan, wid)]
	for oid: String in ops:
		var o: Dictionary = plan["openings"][oid]
		if float(o["sill"]) > HouseCut.KNEE_M - 1e-3 or HouseFireplace.is_fireplace(o):
			continue
		var u0 := float(o["at"]) - float(o["w"]) * 0.5
		var u1 := float(o["at"]) + float(o["w"]) * 0.5
		var hole := PackedVector2Array([a + d * u0 - nl * (h + 0.5), a + d * u1 - nl * (h + 0.5),
			a + d * u1 + nl * (h + 0.5), a + d * u0 + nl * (h + 0.5)])
		var next: Array = []
		for pc: PackedVector2Array in pieces:
			for q: PackedVector2Array in Geometry2D.clip_polygons(pc, hole):
				if HouseGeo.area(q) > 1e-5:
					next.append(q)
		pieces = next
	for pc: PackedVector2Array in pieces:
		m.fill("walls", pc, [], cy, true, CAP)


## The casing round an opening on one face of its wall: two jambs and a head
## (and a sill board under a window). It goes with the wall when the wall is cut.
static func _casing(m: HouseMesh, a: Vector2, d: Vector2, n: Vector2, h: float, o: Dictionary,
		fy: float, cy: float) -> void:
	var u0 := float(o["at"]) - float(o["w"]) * 0.5
	var u1 := float(o["at"]) + float(o["w"]) * 0.5
	var y0 := fy + float(o["sill"])
	var y1 := minf(y0 + float(o["h"]), cy)
	var is_window := str(o["type"]) == "window"
	if y1 - y0 < 0.1:
		return
	var out := h + CASING_T * 0.5
	var d3 := Vector3(d.x, 0.0, d.y)
	var basis := Basis(d3, Vector3.UP, d3.cross(Vector3.UP))
	var bar := func(ua: float, ya: float, ub: float, yb: float) -> void:
		var c := (_fp(a, d, n, out, ua, ya) + _fp(a, d, n, out, ub, yb)) * 0.5
		var size := Vector3(CASING_W, absf(yb - ya), CASING_T)
		if is_equal_approx(ya, yb):
			size = Vector3(absf(ub - ua) + CASING_W, CASING_W, CASING_T)
		m.obox("walls", Transform3D(basis, c), size, CASING)
	bar.call(u0 - CASING_W * 0.5, y0, u0 - CASING_W * 0.5, y1)
	bar.call(u1 + CASING_W * 0.5, y0, u1 + CASING_W * 0.5, y1)
	if y1 < cy - CASING_W:
		bar.call(u0 - CASING_W * 0.5, y1 + CASING_W * 0.5, u1 + CASING_W * 0.5, y1 + CASING_W * 0.5)
	if is_window:
		bar.call(u0 - CASING_W * 0.5, y0 - CASING_W * 0.5, u1 + CASING_W * 0.5, y0 - CASING_W * 0.5)


# --- floors, ceilings -----------------------------------------------------------

static func _floors(m: HouseMesh, doc: Dictionary, si: int, plan: Dictionary, rooms: Array, vc: Dictionary = {}) -> void:
	var fy := HouseDoc.storey_y(doc, si)
	var cy := HouseDoc.ceiling_y(doc, si)
	var voids: Array = HouseDoc.voids(doc, si) if si > 0 else []
	var choles: Array = HouseDoc.ceiling_holes(doc, si)
	for r: Dictionary in rooms:
		var keep: Array = []
		for hh: Dictionary in r["holes"]:
			keep.append(hh["outer"])
		for sp: String in r["spurs"]:
			keep.append(HousePlan.outline(plan, sp))
		m.c0 = Color(0, 0, 0, 0)
		m.c1.b = float(PATTERNS.get(_floor_kind(r), 0.0))
		m.fill("floors", r["net"], keep + voids, fy + FLOOR_LIFT, true, _floor_color(r), "floor")
		m.c1.b = 0.0
		m.c0 = Color(0, 0, 0, float(HouseCut.ROLE_CEILING))
		var vs: Dictionary = HouseVault.setting(r) if not vc.is_empty() else {}
		var parts: Array = HouseVault.area_parts(vc.get("areas", []), r["net"]) if vs.is_empty() and not vc.is_empty() else []
		if vs.is_empty() and not parts.is_empty():
			# open to above over part of the room: the flat ceiling round it, the vault over it
			var cut: Array = []
			for pt: Dictionary in parts:
				cut.append(pt["poly"])
			m.fill("walls", r["net"], keep + choles + cut, cy, false, CEILING, "ceiling")
			for pt: Dictionary in parts:
				HouseVault.emit_ceiling(m, pt["poly"], keep + choles, pt["set"], vc, CEILING)
				HouseVault.emit_area_edges(m, pt["poly"], r["net"], pt["set"], vc, CEILING)
				HouseVault.emit_beams(m, pt["poly"], pt["set"], vc)
		elif vs.is_empty():
			m.fill("walls", r["net"], keep + choles, cy, false, CEILING, "ceiling")
		else:
			HouseVault.emit_ceiling(m, r["net"], keep + choles, vs, vc, CEILING)
			HouseVault.emit_beams(m, r["net"], vs, vc)
		m.c0 = Color(0, 0, 0, 0)
		m.add_tag_area("ceiling_n", 1.0)
	# a zone with a floor of its own (tile in the kitchen end of an open plan) lies on the room's
	# floor as an inlay, a few mm up
	for z: Dictionary in HousePlan.zones(plan, rooms):
		if (str(z.get("floor", "")) == "" and not TILE_ROOMS.has(str(z.get("type", "")))) \
				or (z["net"] as PackedVector2Array).size() < 3:
			continue
		m.c0 = Color(0, 0, 0, 0)
		m.c1.b = float(PATTERNS.get(_floor_kind(z), 0.0))
		m.fill("floors", HouseGeo.ccw(z["net"]), voids, fy + FLOOR_LIFT + ZONE_FLOOR_LIFT, true, _floor_color(z))
		m.c1.b = 0.0


## The slab's edge round every void of this storey (what you see looking
## down a stairwell) and the guard rails along the edges that are not walls.
static func _rims(m: HouseMesh, doc: Dictionary, si: int, plan: Dictionary) -> void:
	if si == 0:
		return
	var fy := HouseDoc.storey_y(doc, si)
	var joist := float(plan.get("joist_m", HousePlan.JOIST_M))
	var bands: Array = []
	for wid: String in plan["walls"]:
		bands.append(HousePlan.outline(plan, wid))
	var exits: Array = []
	var styled: Array = []          # [polygon, rail style]: the opening's own record, a stair's well
	for st: Dictionary in doc["stairs"]:
		if int(st["storey"]) == si - 1:
			var sol := HouseDoc.stair_solved(doc, str(st["id"]))
			if not sol.is_empty():
				var run: Dictionary = (sol.get("spiral", {}) as Dictionary).get("run", {}) if sol.get("spiral") is Dictionary else {}
				if run.is_empty():
					exits.append([sol["top"], sol["top_dir"], float(sol["width"])])
				else:
					# a spiral's straight top landing: the gap is as wide as the landing, where it crosses the edge
					exits.append([sol["top"], sol["top_dir"], float(run["w"]), run["p0"]])
				for wp: Variant in sol.get("well", []):
					if wp is PackedVector2Array:
						styled.append([wp, str(sol.get("rail", "bars"))])
	for vr: Variant in plan.get("voids", []):
		if vr is Dictionary and not HouseVault.is_area(vr) and (vr as Dictionary).get("poly") is Array:
			styled.push_front([HousePlan._poly_of((vr as Dictionary)["poly"]), HouseRails.style_of((vr as Dictionary).get("rail", "bars"))])
	for poly: PackedVector2Array in HouseDoc.voids(doc, si):
		var p := HouseGeo.ccw(poly)
		var n := p.size()
		for i in n:
			var pa := p[i]
			var pb := p[(i + 1) % n]
			var el := pa.distance_to(pb)
			if el < 0.03:
				continue
			var d := (pb - pa) / el
			var n_in := Vector2(-d.y, d.x)
			m.wall_quad("walls", pa, pb, fy - joist, fy, n_in, RIM)
			# rails: runs of the edge that stand clear of walls and the stair's exit
			var steps := maxi(ceili(el / 0.4), 1)
			var run_start := -1.0
			for k in range(steps + 1):
				var open := false
				var t0 := float(k) / float(steps) * el
				if k < steps:
					var mid := pa + d * ((float(k) + 0.5) / float(steps) * el)
					open = not _near_band(bands, mid, 0.05) and not _at_exit(exits, mid, d)
				if open and run_start < 0.0:
					run_start = t0
				elif not open and run_start >= 0.0:
					var style := "bars"
					var pmid := pa + d * ((run_start + t0) * 0.5)
					for sv: Array in styled:
						if Geometry2D.is_point_in_polygon(pmid + n_in * 0.06, sv[0]) \
								or Geometry2D.is_point_in_polygon(pmid - n_in * 0.06, sv[0]):
							style = str(sv[1])
							break
					if style == "bars":
						_guard(m, pa + d * run_start, pa + d * t0, fy)
					else:
						var ga := pa + d * run_start
						var gb := pa + d * t0
						HouseRails.emit(m, Vector3(ga.x, fy, ga.y), Vector3(gb.x, fy, gb.y), GUARD_H, style, RAIL_COL)
					run_start = -1.0


static func _near_band(bands: Array, q: Vector2, tol: float) -> bool:
	for poly: PackedVector2Array in bands:
		if Geometry2D.is_point_in_polygon(q, poly) or HouseGeo.edge_dist(q, poly) < tol:
			return true
	return false


## Is this void-edge point where a stair steps off onto this floor?
static func _at_exit(exits: Array, q: Vector2, edge_dir: Vector2) -> bool:
	for e: Array in exits:
		var top: Vector2 = e[0]
		var td: Vector2 = e[1]
		if e.size() > 3:
			var p0: Vector2 = e[3]
			var cl := Geometry2D.get_closest_point_to_segment(q, p0 - td * 0.3, top + td * 0.05)
			if q.distance_to(cl) < float(e[2]) * 0.5 + 0.08 and absf(edge_dir.dot(td)) < 0.75:
				return true
			continue
		if q.distance_to(top + td * 0.05) < float(e[2]) * 0.5 + 0.3 and absf(edge_dir.dot(td)) < 0.75:
			return true
	return false


static func _guard(m: HouseMesh, p: Vector2, q: Vector2, fy: float) -> void:
	var a := Vector3(p.x, fy, p.y)
	var b := Vector3(q.x, fy, q.y)
	m.bar("trim", a + Vector3(0, GUARD_H, 0), b + Vector3(0, GUARD_H, 0), 0.05, 0.05, RAIL_COL)
	m.bar("trim", a + Vector3(0, GUARD_H * 0.45, 0), b + Vector3(0, GUARD_H * 0.45, 0), 0.03, 0.03, RAIL_COL)
	var ln := a.distance_to(b)
	var posts := maxi(ceili(ln / POST_STEP_M), 1)
	for i in range(posts + 1):
		var c := a.lerp(b, float(i) / float(posts))
		m.box("trim", c + Vector3(0, GUARD_H * 0.5, 0), Vector3(0.06, GUARD_H, 0.06), RAIL_COL)


# --- lights -----------------------------------------------------------------------

## A soft light for each named room (the bigger ones first; the caller keeps
## MAX_LIGHTS). Unnamed rooms of 6 m2 or more also get one when nothing is named.
static func _room_lights(doc: Dictionary, si: int, rooms: Array, vc: Dictionary = {}) -> Array:
	var out: Array = []
	var fy := HouseDoc.storey_y(doc, si)
	var cy := HouseDoc.ceiling_y(doc, si)
	for r: Dictionary in rooms:
		var named := str(r["name"]) != "" or str(r["type"]) != ""
		if not named and float(r["net_area"]) < 6.0:
			continue
		var c := HouseGeo.inner_point(r["net"])
		var rng := clampf(sqrt(maxf(float(r["net_area"]), 1.0)) * 1.3 + 1.5, 3.0, 9.0)
		var ly := cy - 0.25
		var vs: Dictionary = HouseVault.setting(r) if not vc.is_empty() else {}
		if vs.is_empty() and not vc.is_empty():
			var ar: Dictionary = HouseVault.area_at(vc.get("areas", []), c)
			if not ar.is_empty():
				vs = ar["set"]
		if not vs.is_empty():
			ly = HouseVault.light_y(vc["model"], c, vs, fy, cy)
			rng += maxf(ly - (cy - 0.25), 0.0)
		out.append({"storey": si, "pos": Vector3(c.x, ly, c.y), "range": rng,
			"energy": 0.9, "area": float(r["net_area"]), "room": str(r["name"]), "floor_y": fy})
	return out


# --- doors for the walk-in ---------------------------------------------------------

## The doorways a body walks through on storey si: {storey, wall, opening,
## u0, u1 (along the wall from node a), p0, p1 (plan), width, h, outside
## (true when one side of the wall is the outside)}. A drawn door narrower
## than WALK_GAP_M still gets that much.
static func door_gaps(doc: Dictionary, si: int, plan: Dictionary = {}) -> Array:
	if plan.is_empty():
		plan = HouseDoc.storey(doc, si)
	var out: Array = []
	var outer := HousePlan.outer_poly(plan)
	var has_decks := HouseOutdoor.has_any(doc)
	var wids: Array = (plan["walls"] as Dictionary).keys()
	wids.sort()
	for wid: String in wids:
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		var wl := a.distance_to(b)
		if wl < 1e-4:
			continue
		var d := (b - a) / wl
		var nl := Vector2(-d.y, d.x)
		var mid := (a + b) * 0.5
		var out_l := not _is_exposed(outer, mid + nl * (float(w["t"]) * 0.5 + 0.06))
		var out_r := not _is_exposed(outer, mid - nl * (float(w["t"]) * 0.5 + 0.06))
		for oid: String in HousePlan.openings_on(plan, wid):
			var o: Dictionary = plan["openings"][oid]
			if str(o["type"]) == "window" or HouseFireplace.is_fireplace(o):
				continue       # a fireplace is never a way through
			var half := maxf(float(o["w"]), WALK_GAP_M) * 0.5
			var u0 := maxf(float(o["at"]) - half, 0.0)
			var u1 := minf(float(o["at"]) + half, wl)
			out.append({"storey": si, "wall": wid, "opening": oid, "u0": u0, "u1": u1, "style": str(o.get("style", "")),
				"p0": a + d * u0, "p1": a + d * u1, "width": u1 - u0, "h": float(o["h"]),
				"outside": out_l or out_r, "out_normal": (nl if out_l else -nl) if (out_l or out_r) else Vector2.ZERO})
			if si == 0 and (out_l or out_r) and has_decks:
				var g: Dictionary = out[out.size() - 1]
				var probe: Vector2 = ((g["p0"] as Vector2) + (g["p1"] as Vector2)) * 0.5 \
					+ (g["out_normal"] as Vector2) * (float(w["t"]) * 0.5 + 0.35)
				for dk: Dictionary in HouseOutdoor.list(doc):
					if str(dk["kind"]) != "pergola" and Geometry2D.is_point_in_polygon(probe, HouseOutdoor.poly_of(dk)):
						g["on_deck"] = true       # the door opens onto a deck: no ramp, no steps
						break
	return out


# --- collision ------------------------------------------------------------------------

## The walk-in collision as a mesh of closed solids (surface "col"): per storey
## the floor slab (voids cut), every wall in pieces with the doorways left open
## and a header over them, the stairs, the decks of a setback, the ceiling slab
## on top, and a ramp outside each ground-floor door.
static func collision_mesh(doc: Dictionary, step_m: float = -1.0, pieces: Array = []) -> HouseMesh:
	var m := HouseMesh.new()
	var count := HouseDoc.count(doc)
	for si in count:
		var plan := HouseDoc.storey(doc, si)
		var fy := HouseDoc.storey_y(doc, si)
		var joist := float(plan.get("joist_m", HousePlan.JOIST_M)) if si > 0 else SLAB_T0
		var top_y := HouseDoc.storey_y(doc, si + 1) if si < count - 1 else HouseDoc.wall_top_m(doc)
		var outer := HousePlan.outer_poly(plan)
		if outer.size() >= 3:
			var voids: Array = HouseDoc.voids(doc, si) if si > 0 else []
			slab(m, outer, voids, fy - joist, fy)
		var wids: Array = (plan["walls"] as Dictionary).keys()
		wids.sort()
		var storey_gaps := door_gaps(doc, si, plan)
		for wid: String in wids:
			_wall_solids(m, storey_gaps, plan, wid, fy, top_y, step_m)
		for oid: String in plan["openings"]:
			if HouseFireplace.is_fireplace(plan["openings"][oid]):
				HouseFireplace.collision(m, plan, oid, fy, HouseDoc.ceiling_y(doc, si))
		for st: Dictionary in doc["stairs"]:
			if int(st["storey"]) == si:
				HouseStairs.collision(m, HouseDoc.stair_solved(doc, str(st["id"])), fy)
		if si < count - 1:
			var ytop := HouseDoc.storey_y(doc, si + 1)
			var cover: Array = RoofPieces.cover_polys(pieces, si, count) if not pieces.is_empty() else []
			for dp: PackedVector2Array in HouseDoc.deck_polys(doc, si, cover):
				slab(m, dp, [], ytop - 0.2, ytop)
	if count > 0:
		var top_plan := HouseDoc.storey(doc, count - 1)
		var top_outer := HousePlan.outer_poly(top_plan)
		if top_outer.size() >= 3:
			var cyt := HouseDoc.ceiling_y(doc, count - 1)
			slab(m, top_outer, [], cyt, cyt + CEIL_T)
	if HouseOutdoor.has_any(doc) or HouseBarriers.has_any(doc):
		HouseOutdoorBuilder.collision(m, doc, outdoor_fs(step_m))
	return m


## A closed slab: top, bottom and the sides of the outline and of every hole.
static func slab(m: HouseMesh, outer: PackedVector2Array, holes: Array, y0: float, y1: float) -> void:
	var o := HouseGeo.ccw(outer)
	m.fill("col", o, holes, y1, true, WALL_DEFAULT)
	m.fill("col", o, holes, y0, false, WALL_DEFAULT)
	for i in o.size():
		var a := o[i]
		var b := o[(i + 1) % o.size()]
		var d := (b - a).normalized()
		m.wall_quad("col", a, b, y0, y1, Vector2(d.y, -d.x), WALL_DEFAULT)
	for h: PackedVector2Array in holes:
		var hp := HouseGeo.ccw(h)
		for i in hp.size():
			var a := hp[i]
			var b := hp[(i + 1) % hp.size()]
			var d := (b - a).normalized()
			m.wall_quad("col", a, b, y0, y1, Vector2(-d.y, d.x), WALL_DEFAULT)


static func _wall_solids(m: HouseMesh, all_gaps: Array, plan: Dictionary, wid: String,
		fy: float, top_y: float, step_m: float = -1.0) -> void:
	var w: Dictionary = plan["walls"][wid]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	var wl := a.distance_to(b)
	if wl < 1e-4:
		return
	var d := (b - a) / wl
	var t := float(w["t"])
	var h := t * 0.5
	var d3 := Vector3(d.x, 0.0, d.y)
	var basis := Basis(d3, Vector3.UP, d3.cross(Vector3.UP))
	var gaps: Array = []
	for g: Dictionary in all_gaps:
		if str(g["wall"]) == wid:
			gaps.append(g)
	var piece := func(u0: float, u1: float, y0: float, y1: float) -> void:
		if u1 - u0 < 0.01 or y1 - y0 < 0.01:
			return
		var c := a + d * ((u0 + u1) * 0.5)
		m.obox("col", Transform3D(basis, Vector3(c.x, (y0 + y1) * 0.5, c.y)),
			Vector3(u1 - u0, y1 - y0, t), WALL_DEFAULT)
	var cursor := -h
	for g: Dictionary in gaps:
		piece.call(cursor, float(g["u0"]), fy, top_y)
		var door_top := minf(fy + float(g["h"]), top_y)
		piece.call(float(g["u0"]), float(g["u1"]), door_top, top_y)
		cursor = maxf(cursor, float(g["u1"]))
	piece.call(cursor, wl + h, fy, top_y)
	# an invisible ramp outside a ground-floor door whose sill stands over the ground
	for g: Dictionary in gaps:
		if int(g["storey"]) != 0 or not bool(g["outside"]) or bool(g.get("on_deck", false)):
			continue
		var no: Vector2 = g["out_normal"]
		var n3 := Vector3(no.x, 0.0, no.y)
		var cen := ((g["p0"] as Vector2) + (g["p1"] as Vector2)) * 0.5 + no * h
		var rr := step_run(step_m)
		var ang := atan2(rr.y, rr.x)
		var shift := RAMP_T * 0.5 / cos(ang)
		m.bar("col", Vector3(cen.x, fy - shift, cen.y),
			Vector3(cen.x, fy - shift, cen.y) + n3 * rr.x + Vector3(0, -rr.y, 0),
				float(g["width"]) + 0.3, RAMP_T, WALL_DEFAULT)


# --- the doorstep ------------------------------------------------------------------------

const STEP_RISE_MAX := 0.18
const STEP_BURY_M := 0.15          ## the steps go this far past the floor's height over the ground
const STEP_COL := Color(0.62, 0.61, 0.59)


## How far a house's ground floor stands over the ground at its base (the
## foundation the shell draws): what the steps at an outside door climb.
static func floor_step_m(spec: Dictionary) -> float:
	match str(spec.get("foundation", "slab")):
		"stem":
			return 0.85
		"piers":
			return 0.06
	return clampf(float(spec.get("skirt_m", 0.0)), BuildingBuilder.FOUNDATION_SKIRT_M, 1.6)


## (run, drop) of the way down from an outside door: the invisible ramp a body
## walks and the steps drawn over it. `step_m` <= 0 is the plain ramp (no steps).
static func step_run(step_m: float) -> Vector2:
	if step_m <= 0.0:
		return Vector2(RAMP_RUN, RAMP_DROP)
	var drop := step_m + STEP_BURY_M
	return Vector2(drop * RAMP_RUN / RAMP_DROP, drop)


## Steps down from each outside door of the ground floor: a landing at the sill
## and treads down to the ground (a solid block, so it also closes the gap under
## the door on a slope), over the ramp the collision has there.
static func _door_steps(m: HouseMesh, plan: Dictionary, gaps: Array, fy: float, step_m: float) -> void:
	var rr := step_run(step_m)
	var n := maxi(ceili(rr.y / STEP_RISE_MAX), 1)
	var rise := rr.y / float(n)
	var tread := rr.x / float(n)
	for g: Dictionary in gaps:
		if not bool(g["outside"]) or bool(g.get("on_deck", false)) or str(g.get("style", "")) == "garage":
			continue
		var w: Dictionary = plan["walls"][str(g["wall"])]
		var no: Vector2 = g["out_normal"]
		var n3 := Vector3(no.x, 0.0, no.y)
		var side := Vector3(-no.y, 0.0, no.x)
		var cen2 := ((g["p0"] as Vector2) + (g["p1"] as Vector2)) * 0.5 + no * (float(w["t"]) * 0.5 + 0.03)
		var width := float(g["width"]) + 0.4
		var bottom := fy - rr.y - 0.35
		for k in n:
			var top := fy - float(k) * rise - 0.02
			var c := Vector3(cen2.x, (top + bottom) * 0.5, cen2.y) + n3 * ((float(k) + 0.5) * tread)
			m.obox("trim", Transform3D(Basis(side, Vector3.UP, n3), c), Vector3(width, top - bottom, tread), STEP_COL)


# --- nodes -----------------------------------------------------------------------------

static func key_of(spec: Dictionary) -> String:
	var pieces: Variant = spec.get("roof_pieces", [])
	var extra := "" if not (pieces is Array and not (pieces as Array).is_empty()) else "|" + JSON.stringify(pieces)
	# a vaulted ceiling follows the roof the spec draws, so the roof's own keys join the key
	if HouseVault.has_any(spec.get("plan", {})):
		extra += "|v%s,%s,%s,%s" % [str(spec.get("roof_shape", "")), str(spec.get("roof_pitch_deg", "")),
			str(spec.get("overhang_m", "")), str(spec.get("height_m", ""))]
	return str(("%s|%.3f%s" % [JSON.stringify(spec.get("plan", {})), floor_step_m(spec), extra]).hash())


const SHADER_SURFACE := "res://core/house/house_surface.gdshader"
const SHADER_GLASS := "res://core/house/house_glass.gdshader"
const SHADER_GHOST := "res://core/house/house_ghost.gdshader"


## The shared materials of every house's inside: "opaque" (walls, ceilings,
## floors, trim, fixtures: house_surface.gdshader with the cut off) and "glass".
## A cutaway view gives a house its own copies (HouseView); these never change.
static func _material(kind: String) -> ShaderMaterial:
	if _mats.has(kind):
		return _mats[kind]
	var mat := ShaderMaterial.new()
	mat.shader = load(SHADER_GLASS if kind == "glass" else SHADER_SURFACE) as Shader
	_mats[kind] = mat
	return mat


static func shared_material(kind: String) -> ShaderMaterial:
	return _material(kind)


## The cached meshes of a plan: {meshes: [[ArrayMesh, [surface names]]], col: ArrayMesh,
## lights: [...], stats}. Built once per plan hash.
static func meshes_for(spec: Dictionary) -> Dictionary:
	var key := key_of(spec)
	if _cache.has(key):
		stat_hits += 1
		_cache_order.erase(key)
		_cache_order.append(key)
		return _cache[key]
	stat_builds += 1
	var rp: Variant = spec.get("roof_pieces", [])
	var all := build_all(spec["plan"], floor_step_m(spec), rp if rp is Array else [], HouseVault.pieces_for(spec))
	var meshes: Array = []
	for hm: HouseMesh in all["storeys"]:
		var kept: Array = []
		var mesh := hm.to_mesh(SURFACES, kept)
		meshes.append([mesh, kept, hm.to_mesh([SKIN])])
	var col: HouseMesh = all["collision"]
	var entry := {"meshes": meshes, "col": col.to_mesh(["col"]), "lights": all["lights"],
		"stats": all["stats"], "gaps": all["gaps"]}
	if all.has("outdoor"):
		var kept_o: Array = []
		entry["outdoor"] = (all["outdoor"] as HouseMesh).to_mesh(["wood", "trim"], kept_o)
		entry["outdoor_kept"] = kept_o
		entry["outdoor_tris"] = (all["outdoor"] as HouseMesh).triangle_count()
	_cache[key] = entry
	_cache_order.append(key)
	while _cache_order.size() > CACHE_MAX:
		_cache.erase(_cache_order.pop_front())
	return entry


## The colour a cutaway paints the outside of the outer walls: the shell's own
## wall colour when the spec resolves one, else a neutral render.
static func skin_color(spec: Dictionary) -> Color:
	var c: Variant = spec.get("wall_color")
	if c is Color:
		return c
	if c is Array and (c as Array).size() >= 3:
		return Color(float(c[0]), float(c[1]), float(c[2]))
	if c is String and Color.html_is_valid(c):
		return Color.html(c)
	if spec.has("footprint") or spec.has("plan"):
		var look := BuildingBuilder.resolve_building_params(BuildingFeatures.record_for(spec), spec)
		var colors: Variant = look.get("colors")
		if colors is Dictionary and (colors as Dictionary).get("wall") is Color:
			return (colors as Dictionary)["wall"]
	return Color(0.86, 0.83, 0.77)


## How far the look's Raise lifts the shell (BuildingBuilder clamps it to +-5 m).
static func house_lift_m(spec: Dictionary) -> float:
	return clampf(float(spec.get("base_y_offset_m", 0.0)), -5.0, 5.0)


## The frame the PLAN stands in, for a house whose model stands at `house_xf`: storey
## 0's floor is y = 0 in it. Everything placed by the plan (furniture, outlets, the
## people's floors) uses this, never the model's frame: a raised house
## (base_y_offset_m) has its floors that much higher.
static func plan_xf(house_xf: Transform3D, spec: Dictionary) -> Transform3D:
	var lift := house_lift_m(spec)
	return house_xf if lift == 0.0 else house_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, lift, 0.0))


## Adds the interior and the collision to a built house: "Interior" (a mesh per
## storey S0, S1, ... and a few lights) and the hidden "CollisionMesh".
static func attach(root: Node3D, spec: Dictionary) -> void:
	var e := meshes_for(spec)
	var inner := Node3D.new()
	inner.name = "Interior"
	# The look's "Raise" (base_y_offset_m) lifts the shell; the rooms, the porches and the
	# collision stand in the same frame, so they rise with it (else the porch header and the
	# roof, and every floor and door sill, were that far apart).
	var lift := house_lift_m(spec)
	inner.position.y = lift
	root.add_child(inner)
	inner.set_meta("skin_color", skin_color(spec))
	var idx := 0
	for pair: Array in e["meshes"]:
		var mesh: ArrayMesh = pair[0]
		var kept: Array = pair[1]
		if mesh.get_surface_count() > 0:
			var mi := MeshInstance3D.new()
			mi.name = "S%d" % idx
			mi.mesh = mesh
			for s in kept.size():
				mi.set_surface_override_material(s, _material("glass" if str(kept[s]) == "glass" else "opaque"))
			mi.set_meta("skip_prop_collision", true)
			mi.set_meta("storey", idx)
			mi.set_meta("surfaces", kept)
			mi.visibility_range_end = VISIBLE_END_M
			mi.visibility_range_end_margin = 5.0
			inner.add_child(mi)
		var skin: ArrayMesh = pair[2] if pair.size() > 2 else null
		if skin != null and skin.get_surface_count() > 0:
			# Hidden until a cutaway view takes the real shell away (no draw call as built).
			var sk := MeshInstance3D.new()
			sk.name = "S%d_skin" % idx
			sk.mesh = skin
			sk.visible = false
			sk.set_surface_override_material(0, _material("opaque"))
			sk.set_meta("skip_prop_collision", true)
			sk.set_meta("storey", idx)
			sk.set_meta("house_skin", true)
			inner.add_child(sk)
		idx += 1
	var lamp_k := 0
	for l: Dictionary in e["lights"]:
		var lamp := OmniLight3D.new()
		# Each its own name: a second "RoomLight" is renamed by Godot and HouseRoomLights lost it.
		lamp.name = "RoomLight%d" % lamp_k
		lamp_k += 1
		lamp.set_meta("room_light", true)
		lamp.position = l["pos"]
		lamp.omni_range = float(l["range"])
		lamp.light_energy = float(l["energy"])
		lamp.light_color = Color(1.0, 0.93, 0.80)
		lamp.shadow_enabled = false
		lamp.distance_fade_enabled = true
		lamp.distance_fade_begin = 30.0
		lamp.distance_fade_length = 15.0
		lamp.set_meta("bld_light_mode", "on")
		lamp.set_meta("storey", int(l["storey"]))
		inner.add_child(lamp)
	if not (e["lights"] as Array).is_empty():
		# the lamps follow dusk and each room's bedtime (they burned all day before)
		var habits := HouseRoomLights.new()
		habits.name = "RoomLightHabits"
		inner.add_child(habits)
	# the overhead service: a pole, the wire and the mast over the meter (HouseServiceDrop)
	var crawl := HouseCrawlspace.build(spec)
	if crawl != null:
		inner.add_child(crawl)
	var drop := HouseServiceDrop.plan_for(spec)
	if not drop.is_empty():
		var sd := HouseServiceDrop.new()
		sd.name = "ServiceDrop"
		sd.configure(drop)
		inner.add_child(sd)
	# a lit fireplace burns (HouseFireplace): flames and a warm light in its firebox
	if spec.get("plan") is Dictionary:
		for fr: Dictionary in HouseFireplace.fires(spec["plan"]):
			if not bool(fr["lit"]):
				continue
			var fire := HouseHearthFire.new()
			fire.name = "HearthFire_%s" % str(fr["id"]).replace(":", "_")
			fire.configure(float(fr["w"]), float(fr["h"]), float(fr["depth"]))
			var al: Vector3 = fr["along"]
			fire.transform = Transform3D(Basis(al, Vector3.UP, al.cross(Vector3.UP)), fr["pos"])
			fire.set_meta("storey", int(fr["storey"]))
			inner.add_child(fire)
	if e.has("outdoor") and (e["outdoor"] as ArrayMesh).get_surface_count() > 0:
		var ok: Array = e["outdoor_kept"]
		var om := MeshInstance3D.new()
		om.name = "Outdoor"
		om.mesh = e["outdoor"]
		for s in ok.size():
			om.set_surface_override_material(s, _material("opaque"))
		om.set_meta("skip_prop_collision", true)
		om.visibility_range_end = VISIBLE_END_M
		om.visibility_range_end_margin = 5.0
		om.position.y = lift
		root.add_child(om)
	# the water of the pools: the game's own still water, on its own node
	if spec.get("plan") is Dictionary and not HouseOutdoor.pools(spec["plan"]).is_empty():
		var wm := HouseOutdoorBuilder.pool_water_mesh(spec["plan"])
		if wm != null:
			var wn := MeshInstance3D.new()
			wn.name = "PoolWater"
			wn.mesh = wm
			wn.material_override = WaterLook.make_material(WaterLook.STILL)
			wn.layers = WaterBuilder.WATER_RENDER_LAYER
			wn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			wn.set_meta("skip_prop_collision", true)
			wn.position.y = lift
			root.add_child(wn)
	var col: ArrayMesh = e["col"]
	if col != null and col.get_surface_count() > 0:
		var cm := MeshInstance3D.new()
		cm.name = "CollisionMesh"
		cm.mesh = col
		cm.visible = false
		cm.position.y = lift
		root.add_child(cm)
	# the garage doors move, so they are nodes of their own, not part of the cached meshes
	if spec.get("plan") is Dictionary and (HouseOutdoor.has_any(spec["plan"] as Dictionary)
			or not HouseGarage.plan_doors(spec["plan"] as Dictionary).is_empty()):
		GarageDoors.attach(root, spec)
		var gdn := root.get_node_or_null("GarageDoors") as Node3D
		if gdn != null:
			gdn.position.y = lift
	# a house's panel is drawn in detail by its own node (F-061 P2a), in the rooms' frame
	LoadCenterNode.attach_all(inner, spec)
	HouseBackupNode.attach_all(inner, spec)
