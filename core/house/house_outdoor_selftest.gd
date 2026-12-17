extends SceneTree

## Offline checks for HouseOutdoor / HouseOutdoorBuilder (F-057 phase 4): decks,
## porches and pergolas as plan objects. Run (after --import):
##   Godot --headless --path . --script core/house/house_outdoor_selftest.gd

const EXPECTED_CHECKS := 109

## Pins of a plan with NO outdoor objects (taken before this phase): the
## storey meshes' vertex hashes and the collision mesh [hash, triangles], per
## fixture and floor step. The interior builds exactly as it did.
const NO_OUTDOOR_PINS := [
	["u", 2, -1.0, [702364666, 887446057], 1001624787, 458],
	["u", 2, 0.35, [1037209942, 887446057], 324181687, 458],
	["spiral", 2, -1.0, [2001162170, 1073482313], 1242578075, 1078],
	["spiral", 2, 0.35, [1975518486, 1073482313], 2139034751, 1078],
	["straight", 1, -1.0, [1190369500], 2040302517, 228],
	["straight", 1, 0.35, [1941607224], 516347545, 228]]

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_shapes_and_edits()
	_test_rails_and_stairs()
	_test_walk()
	_test_pergola_porch()
	_test_checks_and_pick()
	_test_winding()
	_test_look()
	_test_migrate()
	_test_migrated_door_reachable()
	_test_pins()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_outdoor_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.4f vs %.4f)" % [what, a, b])


# --- fixtures ---------------------------------------------------------------------

func _rect(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


func _wall_between(plan: Dictionary, p: Vector2, q: Vector2) -> String:
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		if (a.distance_to(p) < 0.01 and b.distance_to(q) < 0.01) or (a.distance_to(q) < 0.01 and b.distance_to(p) < 0.01):
			return wid
	return ""


## The interior selftest's house: 10 x 8 m, a front door on the south wall at x 2.45.
func _house(shape: String = "u", storeys: int = 2) -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, 0), Vector2(4.9, 0), {"t": 0.12})
	var south := _wall_between(plan, Vector2(4.9, 3.9), Vector2(0, 3.9))
	HousePlan.add_opening(plan, south, 2.45, 0.9, {"type": "door"})
	var part := _wall_between(plan, Vector2(0, 0), Vector2(0, 3.9))
	HousePlan.add_opening(plan, part, 1.95, 0.9, {"type": "door", "swing": "l"})
	var east := _wall_between(plan, Vector2(4.9, -3.9), Vector2(4.9, 0))
	HousePlan.add_opening(plan, east, 2.0, 1.2, {"type": "window"})
	HousePlan.tag_room(plan, Vector2(-2.5, 2.0), "Living", "living")
	HousePlan.tag_room(plan, Vector2(-2.5, -2.0), "Kitchen", "kitchen")
	if storeys > 1:
		HouseDoc.copy_up(doc, 0)
		var at := Vector2(-4.5, -3.0)
		var opts := {"shape": shape, "at": at, "yaw_deg": 0.0, "turn": "right"}
		if shape == "spiral":
			opts = {"shape": "spiral", "at": Vector2(-3.4, -2.6), "turn": "right"}
		HouseDoc.add_stair(doc, 0, opts)
	return HouseDoc.normalize(doc)


func _seg(tris: Array, p: Vector3, q: Vector3) -> float:
	var best := -1.0
	var d := q - p
	for t: Array in tris:
		var a: Vector3 = t[0]
		var e1: Vector3 = (t[1] as Vector3) - a
		var e2: Vector3 = (t[2] as Vector3) - a
		var h := d.cross(e2)
		var det := e1.dot(h)
		if absf(det) < 1e-9:
			continue
		var f := 1.0 / det
		var s := p - a
		var u := f * s.dot(h)
		if u < 0.0 or u > 1.0:
			continue
		var qv := s.cross(e1)
		var v := f * d.dot(qv)
		if v < 0.0 or u + v > 1.0:
			continue
		var tt := f * e2.dot(qv)
		if tt >= 0.0 and tt <= 1.0 and (best < 0.0 or tt < best):
			best = tt
	return best


func _ground_y(tris: Array, x: float, z: float, from_y: float) -> float:
	var t := _seg(tris, Vector3(x, from_y, z), Vector3(x, from_y - 20.0, z))
	return from_y - 20.0 * t if t >= 0.0 else -999.0


## The 4 x 3 m deck against the south wall, flush with the floor.
func _with_deck(doc: Dictionary) -> String:
	return HouseOutdoor.add(doc, "deck", HouseOutdoor.rect(Vector2(0.5, 4.0), Vector2(4.5, 7.0)))


# --- the tests --------------------------------------------------------------------

func _test_shapes_and_edits() -> void:
	var r := HouseOutdoor.rect(Vector2(4.5, 7.0), Vector2(0.5, 4.0))
	_ok(HouseGeo.area(r) > 0.0, "rect is counter-clockwise whichever way it is dragged")
	var doc := _house("straight", 1)
	var fp := HouseDoc.footprint(doc)
	_near(HouseGeo.bounds(fp).end.y, 4.0, 0.001, "the fixture's south face is at z 4")
	var id := _with_deck(doc)
	_ok(id == "o1", "add returns the first id")
	var o := HouseOutdoor.find(doc, id)
	_ok(HouseGeo.area(HouseOutdoor.poly_of(o)) > 0.0, "the stored polygon is counter-clockwise")
	_near(HouseGeo.area(HouseOutdoor.poly_of(o)), 12.0, 0.01, "a 4 x 3 deck is 12 m2")
	_ok(HouseOutdoor.house_edges(doc, o) == [0], "only the first edge touches the house")
	var cw := PackedVector2Array([Vector2(6, -2), Vector2(6, 2), Vector2(9, 2), Vector2(9, -2)])
	var id2 := HouseOutdoor.add(doc, "deck", cw)
	_ok(id2 == "o2" and HouseGeo.area(HouseOutdoor.poly_of(HouseOutdoor.find(doc, id2))) > 0.0, "a clockwise polygon is turned counter-clockwise")
	_ok(HouseOutdoor.add(doc, "deck", HouseOutdoor.rect(Vector2(20, 20), Vector2(20.3, 20.5))) == "", "a deck under half a m2 is refused")
	_ok(HouseOutdoor.add(doc, "shed", cw) == "", "an unknown kind is refused")
	# a deck drawn over the wall is cut at the house
	var over := HouseOutdoor.add(doc, "deck", HouseOutdoor.rect(Vector2(-4.0, 3.0), Vector2(-1.0, 6.0)))
	var op := HouseOutdoor.poly_of(HouseOutdoor.find(doc, over))
	_near(HouseGeo.bounds(op).position.y, 4.0, 0.01, "a deck drawn over the wall stops at the wall")
	_ok(HouseOutdoor.remove(doc, over), "remove takes it out")
	_ok(HouseOutdoor.find(doc, over).is_empty(), "and it is gone")
	# corners and edges move
	var before := HouseGeo.area(HouseOutdoor.poly_of(o))
	_ok(HouseOutdoor.move_vertex(doc, id, 2, Vector2(5.5, 7.0)), "a corner moves")
	_ok(HouseGeo.area(HouseOutdoor.poly_of(o)) > before, "and the deck grew")
	_ok(not HouseOutdoor.move_vertex(doc, id, 2, Vector2(0.4, 4.0)), "a corner dragged onto another is refused")
	_ok(HouseOutdoor.move_edge(doc, id, 2, 1.0), "an edge moves across")
	_near(HouseGeo.bounds(HouseOutdoor.poly_of(o)).end.y, 8.0, 0.001, "it moved one metre out")
	_ok(HouseGeo.area(HouseOutdoor.poly_of(o)) > 0.0, "and is still counter-clockwise")
	HouseOutdoor.move(doc, id, Vector2(0.0, 0.0))
	var snapped := HouseOutdoor.snap_poly(doc, PackedVector2Array([Vector2(0.5, 4.1), Vector2(4.5, 4.1), Vector2(4.5, 7.0), Vector2(0.5, 7.0)]))
	_near(snapped[0].y, 4.0, 0.001, "a corner near the wall snaps onto it")


func _test_rails_and_stairs() -> void:
	var doc := _house("straight", 1)
	var id := _with_deck(doc)
	var stem := {"foundation": "stem"}
	var slab := {"foundation": "slab"}
	var low := HouseOutdoor.default_rails(doc, slab, id)
	_ok(not low.has(true), "a deck 0.35 m over the ground has no guard")
	var tall := HouseOutdoor.default_rails(doc, stem, id)
	_ok(tall == [false, true, true, true], "a deck 0.85 m up is guarded on the three open edges")
	HouseOutdoor.set_keys(doc, id, {"top_m": -0.2})
	_ok(not HouseOutdoor.default_rails(doc, stem, id).has(true), "0.65 m over the ground needs none (the rule is 0.76 m)")
	HouseOutdoor.set_keys(doc, id, {"top_m": 0.0})
	_ok(HouseOutdoor.add_stair(doc, id, 0) == "", "no stair on the house wall")
	var sid := HouseOutdoor.add_stair(doc, id, 2)
	_ok(sid == "s1", "a stair on the far edge")
	var sol := HouseOutdoor.stair_solved(doc, stem, id, sid)
	_ok(not sol.is_empty(), "the stair solves")
	_ok(float(sol["riser"]) <= 0.196, "the riser is at most 0.196 m")
	_near(float(sol["riser"]) * float(sol["n"]), 0.85, 1e-6, "it climbs exactly the deck's height over the ground")
	_ok((sol["top"] as Vector2).distance_to(sol["edge_pt"] as Vector2) < 1e-4, "its last step is the deck's edge")
	var f := HouseOutdoor.edge_frame(HouseOutdoor.find(doc, id), 2)
	var away: float = ((sol["flights"][0]["foot"] as Vector2) - (f["p0"] as Vector2)).dot(f["out"] as Vector2)
	_ok(away > 0.5, "the stair starts out in the yard")
	var slab_sol := HouseOutdoor.stair_solved(doc, slab, id, sid)
	_near(float(slab_sol["riser"]) * float(slab_sol["n"]), 0.35, 1e-6, "a slab house's deck is climbed by 0.35 m")
	HouseOutdoor.set_keys(doc, id, {"top_m": -0.8})
	_ok(HouseOutdoor.stair_solved(doc, stem, id, sid).is_empty(), "a deck at the ground has no stair")
	HouseOutdoor.set_keys(doc, id, {"top_m": 0.0})
	# an L stair still ends on the edge
	var lid := HouseOutdoor.add_stair(doc, id, 1, 1.5, 1.0, "l")
	var lsol := HouseOutdoor.stair_solved(doc, stem, id, lid)
	_ok(not lsol.is_empty() and (lsol["top"] as Vector2).distance_to(lsol["edge_pt"] as Vector2) < 1e-4, "an L stair ends on its edge too")
	var runs := HouseOutdoor.rail_runs(doc, 0.85, HouseOutdoor.find(doc, id))
	var total := 0.0
	for rr: Array in runs:
		total += (rr[0] as Vector2).distance_to(rr[1] as Vector2)
	_ok(total < 3.0 + 4.0 + 3.0 - 1.0, "the stairs cut gaps in the rails")
	_ok(HouseOutdoor.remove_stair(doc, id, lid), "a stair can be removed")


func _test_walk() -> void:
	var doc := _house("straight", 1)
	var id := _with_deck(doc)
	var sid := HouseOutdoor.add_stair(doc, id, 2)
	var fs := 0.85
	var all := HouseInteriorBuilder.build_all(doc, fs)
	var col: HouseMesh = all["collision"]
	var tris := col.triangles("col")
	print("outdoor collision: %d triangles in all, %d of the deck, stair and rails" % [col.triangle_count(),
		col.triangle_count() - HouseInteriorBuilder.build_all(_house("straight", 1), fs)["collision"].triangle_count()])
	var gaps: Array = all["gaps"]
	var onwards := 0
	for g: Dictionary in gaps:
		if bool(g.get("on_deck", false)):
			onwards += 1
	_ok(onwards == 1, "the front door is marked as opening onto the deck")
	var bare := HouseInteriorBuilder.build_all(_house("straight", 1), fs)
	var trim_with: int = (all["storeys"][0] as HouseMesh).vertex_count("trim")
	var trim_without: int = (bare["storeys"][0] as HouseMesh).vertex_count("trim")
	_ok(trim_with < trim_without, "the doorstep blocks are not drawn over a deck")
	# up the stair: the surface is within a step of every walk point, no jump over 0.1 per 10 cm
	var sol := HouseOutdoor.stair_solved_fs(doc, fs, id, sid)
	var worst := 0.0
	var prev := NAN
	var count := 0
	var walk: Array = sol["walk"]
	for k in range(1, walk.size()):
		var a: Vector3 = walk[k - 1]
		var b: Vector3 = walk[k]
		for i in 11:
			var q := a.lerp(b, float(i) / 10.0)
			var gy := _ground_y(tris, q.x, q.z, -fs + q.y + 1.2)
			if gy < -900.0:
				continue
			count += 1
			if not is_nan(prev):
				worst = maxf(worst, absf(gy - prev))
			prev = gy
	_ok(count > 20, "the stair is walkable from the ground (%d samples)" % count)
	_ok(worst < 0.15, "no step taller than the lip an interior stair's top has (%.3f)" % worst)
	var end := _ground_y(tris, (sol["top"] as Vector2).x, (sol["top"] as Vector2).y - 0.05, 2.0)
	_near(end, 0.0, 0.01, "it ends on the deck at the floor's height")
	_near(_ground_y(tris, 2.5, 5.5, 3.0), 0.0, 0.01, "the deck is solid at floor height")
	# across the deck and in at the door
	for y in [0.3, 0.9, 1.5]:
		_ok(_seg(tris, Vector3(2.45, y, 6.0), Vector3(2.45, y, 2.0)) < 0.0, "a body walks through the front door at %.1f m" % y)
	_ok(_seg(tris, Vector3(0.9, 0.9, 6.0), Vector3(0.9, 0.9, 2.0)) >= 0.0, "the wall beside the door stops a body")
	_ok(_seg(tris, Vector3(1.0, 0.5, 6.5), Vector3(1.0, 0.5, 7.6)) >= 0.0, "a rail stops a body")
	_ok(_seg(tris, Vector3(2.5, 0.5, 6.5), Vector3(2.5, 0.5, 7.6)) < 0.0, "the stair opening in the rail lets one through")
	_ok(_seg(tris, Vector3(4.2, 0.5, 6.0), Vector3(6.0, 0.5, 6.0)) >= 0.0, "the side rail stops a body")


func _test_pergola_porch() -> void:
	var doc := _house("straight", 1)
	var pid := HouseOutdoor.add(doc, "pergola", HouseOutdoor.rect(Vector2(6.0, -2.0), Vector2(10.0, 2.0)))
	var po := HouseOutdoor.find(doc, pid)
	_ok(HouseOutdoor.posts(doc, po).size() == 8, "a 4 x 4 pergola has four corner posts and four between")
	_ok(HouseOutdoor.rafters(po).size() == 9, "its rafters stand 0.5 m apart")
	var wide := po.duplicate()
	wide["rafter_m"] = 1.0
	_ok(HouseOutdoor.rafters(wide).size() == 5, "and a 1 m spacing makes five")
	var om := HouseMesh.new()
	HouseOutdoorBuilder.emit(om, doc, 0.35)
	_ok(om.vertex_count("wood") > 0 and om.vertex_count("trim") == 0, "a slatted pergola is wood only")
	HouseOutdoor.set_keys(doc, pid, {"shade": "cloth"})
	var om2 := HouseMesh.new()
	HouseOutdoorBuilder.emit(om2, doc, 0.35)
	_ok(om2.vertex_count("trim") > 0, "a cloth pergola has its cloth")
	var cm := HouseMesh.new()
	HouseOutdoorBuilder.collision(cm, doc, 0.35)
	_ok(_seg(cm.triangles("col"), Vector3(5.0, 1.0, -2.0), Vector3(7.0, 1.0, -2.0)) >= 0.0, "a pergola post is solid")
	_ok(_seg(cm.triangles("col"), Vector3(7.5, 1.0, 0.5), Vector3(8.5, 1.0, 0.5)) < 0.0, "and the middle of it is open")
	# a porch and its roof piece
	var d2 := _house("straight", 1)
	var porch := HouseOutdoor.add(d2, "porch", HouseOutdoor.rect(Vector2(0.5, 4.0), Vector2(4.5, 5.8)))
	var pcs := HouseOutdoor.porch_pieces(d2, HouseDoc.wall_top_m(d2))
	_ok(pcs.size() == 1 and str(pcs[0]["kind"]) == "porch", "a porch makes one roof piece")
	var eaves := HouseRoofEdit.eaves_for(d2)
	var model := RoofPieces.model(pcs, eaves, 0.0)
	var outer := RoofPieces.height_at(model, Vector2(2.5, 5.7))
	_ok(outer >= 2.1 - 0.001, "the roof is over 2.1 m high at the porch's outer edge (%.2f)" % outer)
	var at_wall := RoofPieces.height_at(model, Vector2(2.5, 4.1))
	_ok(at_wall > outer and at_wall < HouseDoc.wall_top_m(d2), "it rises toward the house and stays under the wall top (%.2f)" % at_wall)
	var cm2 := HouseMesh.new()
	HouseOutdoorBuilder.collision(cm2, d2, 0.35)
	var ceil_y := _ground_y(cm2.triangles("col"), 2.5, 5.0, 4.0)
	_near(ceil_y, 2.4, 0.01, "the porch ceiling is solid overhead, so the sky reads covered")
	HouseOutdoor.set_keys(d2, porch, {"h_m": 1.9})
	var warn := false
	for c: Dictionary in HouseOutdoor.check(d2, {"foundation": "slab"}):
		if str(c["text"]).contains("head"):
			warn = true
	_ok(warn, "a porch roof under 2.1 m is flagged")
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), d2)
	var kinds: Array = []
	for p: Dictionary in spec.get("roof_pieces", []):
		kinds.append(str(p.get("kind", "main")))
	_ok(kinds.has("porch") and kinds.has("main"), "apply_plan gives the house its roof and the porch's")
	var no_porch := HouseSync.apply_plan(BuildingPresets.cottage(), _house("straight", 1))
	_near(float(spec["height_m"]), float(no_porch["height_m"]), 0.001, "a porch roof does not change the house's height")


func _test_checks_and_pick() -> void:
	var doc := _house("straight", 1)
	var id := _with_deck(doc)
	var stem := {"foundation": "stem"}
	var texts := func(spec: Dictionary) -> String:
		var s := ""
		for c: Dictionary in HouseOutdoor.check(doc, spec):
			s += str(c["text"]) + "|"
		return s
	_ok(not (texts.call(stem) as String).contains("no rail"), "a guarded deck has no open-edge problem")
	HouseOutdoor.set_keys(doc, id, {"rails": [false, false, false, false]})
	_ok((texts.call(stem) as String).contains("no rail"), "an open edge 0.85 m up with no rail is an error")
	_ok(not (texts.call({"foundation": "slab"}) as String).contains("no rail"), "but not 0.35 m up")
	_ok((texts.call({"foundation": "stem", "skirt_m": 0.9}) as String).contains("high on its foundation"), "a tall foundation is noted")
	HouseOutdoor.set_keys(doc, id, {"rails": []})
	var o := HouseOutdoor.find(doc, id)
	(o["stairs"] as Array).append({"id": "s9", "edge": 0, "at": 2.0, "w": 1.0, "shape": "straight", "turn": "left"})
	_ok((texts.call(stem) as String).contains("runs into a wall"), "a stair onto the house wall is an error")
	(o["stairs"] as Array).clear()
	HouseOutdoor.set_keys(doc, id, {"poly": [[-1.0, 3.0], [2.0, 3.0], [2.0, 6.0], [-1.0, 6.0]]})
	_ok((texts.call(stem) as String).contains("inside the house"), "a deck inside the house is an error")
	HouseOutdoor.set_keys(doc, id, {"poly": [[0.5, 4.0], [4.5, 4.0], [4.5, 7.0], [0.5, 7.0]]})
	var sid := HouseOutdoor.add_stair(doc, id, 2)
	var pk := HouseOutdoor.pick(doc, Vector2(4.5, 7.0), 0.15, stem)
	_ok(str(pk.get("part", "")) == "vertex" and int(pk["i"]) == 2, "a click on a corner picks the corner")
	var sol := HouseOutdoor.stair_solved(doc, stem, id, sid)
	var w1: Vector3 = sol["walk"][1]
	var inside := Vector2(w1.x, w1.z)
	pk = HouseOutdoor.pick(doc, inside, 0.15, stem)
	_ok(str(pk.get("part", "")) == "stair", "a click on the stair picks the stair")
	pk = HouseOutdoor.pick(doc, Vector2(0.55, 5.5), 0.15, stem)
	_ok(str(pk.get("part", "")) == "edge" and int(pk["i"]) == 3, "a click on an edge picks the edge")
	pk = HouseOutdoor.pick(doc, Vector2(1.5, 5.5), 0.15, stem)
	_ok(str(pk.get("part", "")) == "body", "and on the boards the deck")
	_ok(HouseOutdoor.pick(doc, Vector2(9.0, 9.0), 0.15, stem).is_empty(), "open ground picks nothing")


func _test_winding() -> void:
	var doc := _house("straight", 1)
	var id := _with_deck(doc)
	HouseOutdoor.add_stair(doc, id, 2)
	HouseOutdoor.add(doc, "pergola", HouseOutdoor.rect(Vector2(6.0, -2.0), Vector2(10.0, 2.0)), {"shade": "cloth"})
	HouseOutdoor.add(doc, "porch", HouseOutdoor.rect(Vector2(-4.5, 4.0), Vector2(-1.0, 5.8)))
	var om := HouseMesh.new()
	HouseOutdoorBuilder.emit(om, doc, 0.85)
	_ok(om.winding_ok("wood") and om.winding_ok("trim"), "every drawn outdoor triangle is wound clockwise from its normal")
	var cm := HouseMesh.new()
	HouseOutdoorBuilder.collision(cm, doc, 0.85)
	_ok(cm.winding_ok("col"), "and every collision triangle")
	print("outdoor mesh: %d triangles drawn, %d of collision" % [om.triangle_count(), cm.triangle_count()])
	var all := HouseInteriorBuilder.build_all(doc, 0.85)
	_ok(all.has("outdoor"), "build_all returns the outdoor mesh when there is any")
	var e := HouseInteriorBuilder.meshes_for({"plan": doc, "foundation": "stem"})
	_ok(e.has("outdoor") and (e["outdoor"] as ArrayMesh).get_surface_count() == 2, "the cached entry carries it as two surfaces")
	var bare := HouseInteriorBuilder.build_all(_house("straight", 1), 0.85)
	_ok(not bare.has("outdoor"), "and not when there is none")


## Phase 7: balusters a 4 inch ball cannot pass (IRC R312.1.3), boards and cloth.
func _test_look() -> void:
	var worst := 0.0
	var fewest := 99
	for ln: float in [0.5, 0.9, 1.2, 1.37, 1.8, 2.4, 3.05]:
		var offs := HouseOutdoorBuilder.baluster_offsets(ln)
		fewest = mini(fewest, offs.size())
		var prev := HouseOutdoorBuilder.RAIL_POST_W * 0.5
		for o: float in offs:
			worst = maxf(worst, o - HouseOutdoorBuilder.BALUSTER_W * 0.5 - prev)
			prev = o + HouseOutdoorBuilder.BALUSTER_W * 0.5
		worst = maxf(worst, ln - HouseOutdoorBuilder.RAIL_POST_W * 0.5 - prev)
	_ok(worst <= 0.1016 and fewest >= 1, "no gap between balusters lets a 4 inch ball through (widest %.4f m)" % worst)
	var doc := _house("straight", 1)
	_with_deck(doc)
	var plain := HouseMesh.new()
	HouseOutdoorBuilder.emit(plain, doc, 0.85)
	_ok(plain.triangle_count() > 600 and plain.winding_ok("wood") and plain.winding_ok("trim"),
		"a deck is boards, joists, rails and balusters (%d triangles)" % plain.triangle_count())
	var d2 := _house("straight", 1)
	HouseOutdoor.add(d2, "pergola", HouseOutdoor.rect(Vector2(6.0, -2.0), Vector2(10.0, 2.0)), {"shade": "cloth"})
	var cloth := HouseMesh.new()
	HouseOutdoorBuilder.emit(cloth, d2, 0.85)
	var d3 := _house("straight", 1)
	HouseOutdoor.add(d3, "pergola", HouseOutdoor.rect(Vector2(6.0, -2.0), Vector2(10.0, 2.0)), {"shade": "open"})
	var open := HouseMesh.new()
	HouseOutdoorBuilder.emit(open, d3, 0.85)
	_ok(cloth.triangle_count() > open.triangle_count() and cloth.winding_ok("wood") and cloth.winding_ok("trim"),
		"a cloth pergola draws its cloth between the rafters")
	var cc := HouseMesh.new()
	HouseOutdoorBuilder.collision(cc, doc, 0.85)
	_ok(cc.triangle_count() < plain.triangle_count() / 4, "the look adds nothing to what is walked on (%d collision triangles)" % cc.triangle_count())


func _test_migrate() -> void:
	var spec := BuildingPresets.cottage()
	var col := {"type": "column", "edge": 0, "u_m": 1.5, "h_m": 2.4, "id": "colx1"}
	var col2 := col.duplicate()
	col2["edge"] = 1
	col2["u_m"] = 2.0
	col2["id"] = "colx2"
	var els: Array = (spec["elements"] as Array).duplicate(true)
	els.append(col)
	els.append(col2)
	spec["elements"] = els
	var doc := HouseDoc.from_footprint(BuildingFeatures.footprint_of(spec), 1)
	_ok(HouseOutdoor.needs_migration(spec), "a cottage with a porch needs migrating")
	var r := HouseOutdoor.migrate(spec, doc)
	_ok(int(r["count"]) == 2, "the porch and its steps become two objects")
	var kept: Array = r["elements"]
	var types: Array = []
	for e: Dictionary in kept:
		types.append(BuildingFeatures.element_type(e))
	_ok(not types.has("porch") and not types.has("steps"), "no porch or steps element is left")
	var again := HouseOutdoor.migrate({"elements": kept}, r["doc"])
	_ok(not HouseOutdoor.needs_migration({"elements": kept}) and int(again["count"]) == 0 and var_to_str(again["doc"]) == var_to_str(r["doc"]),
		"migrating twice changes nothing (opening an applied house leaves its doc alone)")
	_ok(types.count("column") == 1 and types.has("light") and types.has("door"), "one column, the light and the door stay")
	var d2: Dictionary = r["doc"]
	var objs := HouseOutdoor.list(d2)
	_ok(objs.size() == 1 and str(objs[0]["kind"]) == "porch", "one porch object")
	var po: Dictionary = objs[0]
	_near(absf(HouseGeo.area(HouseOutdoor.poly_of(po))), 10.8, 0.1, "its floor is 6 x 1.8 m")
	_ok(HouseOutdoor.house_edges(d2, po).size() == 1, "it stands on one house edge")
	var rails := HouseOutdoor.rails_of(d2, 0.85, po)
	var n_rail := 0
	for v: Variant in rails:
		if bool(v):
			n_rail += 1
	_ok(n_rail == 3, "with rails on its three open edges")
	_ok((po["stairs"] as Array).size() == 1, "the steps are a stair on its outer edge")
	_ok(bool(po.get("roof", false)) and HouseOutdoor.porch_pieces(d2, HouseDoc.wall_top_m(d2)).size() == 1, "it keeps its roof")
	_near(float(po["top_m"]), 0.0, 1e-6, "its floor is level with the house floor")
	# steps with no porch become a landing and a stair
	var s2 := BuildingPresets.cottage()
	var els2: Array = []
	for e: Dictionary in s2["elements"]:
		if BuildingFeatures.element_type(e) != "porch":
			els2.append(e)
	s2["elements"] = els2
	var r2 := HouseOutdoor.migrate(s2, doc)
	var lo := HouseOutdoor.list(r2["doc"])
	_ok(lo.size() == 1 and str(lo[0]["kind"]) == "deck" and (lo[0]["stairs"] as Array).size() == 1, "steps alone are a landing deck with a stair")
	var applied := HouseSync.apply_plan(spec.merged({"elements": kept}, true), d2)
	var left := 0
	for e: Dictionary in applied["elements"]:
		if ["porch", "steps"].has(BuildingFeatures.element_type(e)):
			left += 1
	_ok(left == 0, "apply_plan leaves no porch or steps element")
	_ok(HouseSync.has_plan(applied) and HouseOutdoor.list(applied["plan"]).size() == 1, "and the plan keeps the porch")


func _test_pins() -> void:
	for cfg: Array in NO_OUTDOOR_PINS:
		var d := _house(str(cfg[0]), int(cfg[1]))
		var all := HouseInteriorBuilder.build_all(d, float(cfg[2]))
		var hs: Array = []
		for m: HouseMesh in all["storeys"]:
			hs.append(m.vertex_hash())
		var cm: HouseMesh = all["collision"]
		_ok(hs == cfg[3] and cm.vertex_hash() == int(cfg[4]) and cm.triangle_count() == int(cfg[5]),
			"no-outdoor pin %s %d %.2f: %s %d %d" % [cfg[0], cfg[1], cfg[2], str(hs), cm.vertex_hash(), cm.triangle_count()])


## The cottage's porch and steps on the door's own edge, migrated: from the ground a body
## walks up the stair ramp, across the porch floor and in at the front door.
func _test_migrated_door_reachable() -> void:
	var doc := _house("straight", 1)
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), doc)
	spec["elements"] = [
		{"type": "porch", "id": "el_porch_t", "edge": 1, "u_m": 5.0, "depth_m": 1.8, "w_m": 6.0},
		{"type": "steps", "id": "el_steps_t", "edge": 1, "u_m": 5.0, "width_m": 1.1, "run_m": 1.2}]
	var fs := HouseOutdoor.floor_step(spec)
	var r := HouseOutdoor.migrate(spec, doc)
	_ok(int(r["count"]) == 2, "the porch and its steps are migrated")
	var d2: Dictionary = r["doc"]
	var objs := HouseOutdoor.list(d2)
	if objs.size() != 1:
		_ok(false, "one porch object")
		return
	var o: Dictionary = objs[0]
	var sid := str(o["stairs"][0]["id"])
	var all := HouseInteriorBuilder.build_all(d2, fs)
	var tris := (all["collision"] as HouseMesh).triangles("col")
	var on_deck := 0
	for g: Dictionary in all["gaps"]:
		if bool(g.get("on_deck", false)):
			on_deck += 1
	_ok(on_deck >= 1, "the front door now opens onto the porch floor")
	var sol := HouseOutdoor.stair_solved(d2, spec, str(o["id"]), sid)
	var walk: Array = sol["walk"]
	var free := true
	var prev := Vector3.INF
	for w: Vector3 in walk:
		var q := Vector3(w.x, -fs + w.y + 0.5, w.z)
		if prev != Vector3.INF and _seg(tris, prev, q) >= 0.0:
			free = false
		prev = q
	_ok(free, "a body walks up the stair ramp from the ground to the porch floor")
	_near(_ground_y(tris, (sol["top"] as Vector2).x, (sol["top"] as Vector2).y, 2.0), 0.0, 0.01, "the stair ends on the porch floor at the house floor's height")
	var top_p := Vector3((sol["top"] as Vector2).x, 0.5, (sol["top"] as Vector2).y)
	var steps := [top_p, Vector3(2.45, 0.5, 5.0), Vector3(2.45, 0.5, 4.4), Vector3(2.45, 0.5, 3.0)]
	var through := true
	for i in range(1, steps.size()):
		if _seg(tris, steps[i - 1], steps[i]) >= 0.0:
			through = false
	_ok(through, "then across the porch floor and through the front door gap into the house")
	_near(_ground_y(tris, 2.45, 4.9, 2.0), 0.0, 0.01, "the porch floor reaches the door sill")
	# without the stair the rails keep a body off the deck from the side
	_ok(_seg(tris, Vector3(2.0, 0.5, 6.5), Vector3(2.0, 0.5, 5.0)) >= 0.0, "the porch rail stops a body climbing over it")
