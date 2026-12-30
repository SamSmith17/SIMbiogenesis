extends SceneTree

## Offline checks for HouseOutdoor / HouseOutdoorBuilder (F-057 phase 4): decks,
## porches and pergolas as plan objects. Run (after --import):
##   Godot --headless --path . --script core/house/house_outdoor_selftest.gd

const EXPECTED_CHECKS := 208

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
	_test_deck_stairs()
	_test_pergola_porch()
	_test_checks_and_pick()
	_test_winding()
	_test_look()
	_test_migrate()
	_test_migrated_door_reachable()
	_test_pins()
	_test_garage()
	_test_match_pass()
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


## Phase 9: stairs on decks, the guard's gap, rails along the pitch.
func _runs_on(runs: Array, z: float) -> Array:
	var out: Array = []
	for r: Array in runs:
		if absf((r[0] as Vector2).y - z) < 1e-4 and absf((r[1] as Vector2).y - z) < 1e-4:
			out.append(r)
	return out


func _run_len(runs: Array) -> float:
	var t := 0.0
	for r: Array in runs:
		t += (r[0] as Vector2).distance_to(r[1] as Vector2)
	return t


func _covered(runs: Array, x: float) -> bool:
	for r: Array in runs:
		var a := minf((r[0] as Vector2).x, (r[1] as Vector2).x)
		var b := maxf((r[0] as Vector2).x, (r[1] as Vector2).x)
		if x > a + 1e-6 and x < b - 1e-6:
			return true
	return false


func _test_deck_stairs() -> void:
	var fs := 0.85
	var spec := {"foundation": "stem"}
	var doc := _house("straight", 1)
	var id := _with_deck(doc)
	var best := HouseOutdoor.best_stair_edge(doc, spec, id, 1.2)
	_ok(not best.is_empty() and int(best["i"]) == 2, "the best edge for a stair is the longest open one (far edge)")
	var sid := HouseOutdoor.add_stair(doc, id, 2, 2.0, 1.2)
	var o := HouseOutdoor.find(doc, id)
	var runs := _runs_on(HouseOutdoor.rail_runs(doc, fs, o), 7.0)
	_near(_run_len(runs), 4.0 - 1.2, 1e-6, "the guard's gap is exactly the stair's width")
	_ok(not _covered(runs, 2.5) and _covered(runs, 1.5) and _covered(runs, 3.6), "and sits where the stair lands")
	HouseOutdoor.move_stair(doc, id, sid, 1.0)
	runs = _runs_on(HouseOutdoor.rail_runs(doc, fs, o), 7.0)
	_ok(not _covered(runs, 3.5) and _covered(runs, 2.5) and _covered(runs, 4.3), "moving the stair moves the gap")
	_near(_run_len(runs), 2.8, 1e-6, "(the same width)")
	HouseOutdoor.move_stair(doc, id, sid, -3.0)
	_near(float(HouseOutdoor.find_stair(o, sid)["at"]), 0.65, 1e-6, "a stair slid off the end stops with its whole width on the edge")
	HouseOutdoor.move_stair(doc, id, sid, 2.0)
	HouseOutdoor.set_stair_width(doc, id, sid, 1.6)
	runs = _runs_on(HouseOutdoor.rail_runs(doc, fs, o), 7.0)
	_near(_run_len(runs), 2.4, 1e-6, "widening it widens the gap")
	HouseOutdoor.set_stair_width(doc, id, sid, 9.0)
	_near(float(HouseOutdoor.find_stair(o, sid)["w"]), 2.0, 1e-6, "a stair is at most 2 m wide")
	HouseOutdoor.set_stair_width(doc, id, sid, 1.2)
	# code numbers
	var sol := HouseOutdoor.stair_solved_fs(doc, fs, id, sid)
	_ok(float(sol["riser"]) <= HouseOutdoor.MAX_RISER_CODE_M and float(sol["tread"]) >= HouseOutdoor.MIN_TREAD_CODE_M,
		"risers at most 7 3/4 in, treads at least 10 in (%.3f, %.3f)" % [float(sol["riser"]), float(sol["tread"])])
	# rails along the pitch at code heights
	var g := HouseOutdoorBuilder.stair_guard(sol, -fs)
	var hand: Array = g["hand"]
	_ok(hand.size() == 2, "a flight of five risers has a handrail each side")
	var pitch_ok := true
	var h_ok := true
	var lat_ok := true
	var fl: Dictionary = sol["flights"][0]
	for hr: Dictionary in hand:
		var a: Vector3 = hr["a"]
		var b: Vector3 = hr["b"]
		var run_h := Vector2(b.x - a.x, b.z - a.z).length()
		pitch_ok = pitch_ok and absf((b.y - a.y) / run_h - float(sol["riser"]) / float(sol["tread"])) < 1e-5
		for e: Vector3 in [a, b]:
			var s_e := (Vector2(e.x, e.z) - (fl["foot"] as Vector2)).dot(fl["dir"] as Vector2)
			var hh := e.y - HouseOutdoorBuilder.nosing_y(sol, fl, s_e, -fs)
			h_ok = h_ok and hh >= HouseOutdoor.HANDRAIL_MIN_M - 1e-6 and hh <= HouseOutdoor.HANDRAIL_MAX_M + 1e-6
			var lat := absf((Vector2(e.x, e.z) - (fl["foot"] as Vector2)).dot(Vector2(-(fl["dir"] as Vector2).y, (fl["dir"] as Vector2).x)))
			lat_ok = lat_ok and absf(lat - 0.6) < 1e-5
	_ok(pitch_ok, "the handrails follow the stair's pitch")
	_ok(h_ok, "34 to 38 in above the nosings, at both ends")
	_ok(lat_ok, "on the flight's two sides")
	var bal: Array = g["balusters"]
	_ok(bal.size() > 4, "balusters stand along a flight that climbs over 30 in (%d)" % bal.size())
	var plumb := true
	for bb: Dictionary in bal:
		plumb = plumb and float(bb["y1"]) > float(bb["y0"]) + 0.5
	_ok(plumb, "each a full rail tall")
	# along a bay the clear between balusters is under 4 in
	var worst := 0.0
	var by_side := {}
	for bb: Dictionary in bal:
		var s_b2 := (Vector2(float(bb["x"]), float(bb["z"])) - (fl["foot"] as Vector2)).dot(fl["dir"] as Vector2)
		var lat2 := snappedf((Vector2(float(bb["x"]), float(bb["z"])) - (fl["foot"] as Vector2)).dot(Vector2(-(fl["dir"] as Vector2).y, (fl["dir"] as Vector2).x)), 0.01)
		if not by_side.has(lat2):
			by_side[lat2] = []
		(by_side[lat2] as Array).append(s_b2)
	for k: Variant in by_side:
		var arr: Array = by_side[k]
		arr.sort()
		var s_a := -float(sol["tread"]) * 0.5
		var np := maxi(int(ceil((float(fl["run"]) - s_a) / HouseOutdoorBuilder.STAIR_POST_GAP - 1e-6)), 1)
		var bay_len := (float(fl["run"]) - s_a) / float(np)
		for i in range(1, arr.size()):
			var gap := float(arr[i]) - float(arr[i - 1]) - HouseOutdoorBuilder.BALUSTER_W
			if int(floor((float(arr[i]) - s_a) / bay_len)) == int(floor((float(arr[i - 1]) - s_a) / bay_len)):
				worst = maxf(worst, gap)
	_ok(worst <= 0.1016 and by_side.size() == 2, "no 4 inch ball passes between the stair's balusters (widest %.4f m)" % worst)
	var sm := HouseMesh.new()
	HouseOutdoorBuilder.emit(sm, doc, fs)
	_ok(sm.winding_ok("trim") and sm.winding_ok("wood"), "a deck with a railed stair is wound clockwise from its normals")
	# no handrail under four risers, no guard under 30 in
	HouseOutdoor.set_keys(doc, id, {"top_m": -0.5})   # a deck 0.35 m over the ground on a stem wall
	var low_sol := HouseOutdoor.stair_solved_fs(doc, fs, id, sid)
	var lg := HouseOutdoorBuilder.stair_guard(low_sol, -fs)
	_ok((lg["hand"] as Array).is_empty() and (lg["balusters"] as Array).is_empty(), "a two-step stair has no rail (under four risers, under 30 in)")
	HouseOutdoor.set_keys(doc, id, {"top_m": 0.0})
	# the foot of the stair, for people
	var ent := HouseOutdoor.stair_entry(doc, fs, id, sid)
	_ok(not ent.is_empty() and absf(float(ent["climb"]) - 0.85) < 1e-6 and (ent["foot"] as Vector2).y > 7.5, "the entry is at the foot, out in the yard")
	# collision: a side wall on the flight, the middle stays open
	var cm := HouseMesh.new()
	HouseOutdoorBuilder.collision(cm, doc, fs)
	var tris := cm.triangles("col")
	var dir: Vector2 = fl["dir"]
	var n2 := Vector2(-dir.y, dir.x)
	var top_pt: Vector2 = (fl["foot"] as Vector2) + dir * float(fl["run"])
	var from_pt := top_pt + n2 * 0.9
	var to_pt := top_pt - n2 * 0.0
	var yy := -fs + 0.85 + 0.5
	_ok(_seg(tris, Vector3(from_pt.x, yy, from_pt.y), Vector3(to_pt.x, yy, to_pt.y)) >= 0.0, "the stair's side stops a body stepping off it")
	# a deck too high for one flight gets a landing, with a guard round it
	var d2 := _house("straight", 1)
	var id2 := _with_deck(d2)
	HouseOutdoor.set_keys(d2, id2, {"top_m": 3.5})
	var sid2 := HouseOutdoor.add_stair(d2, id2, 2, 2.0, 1.2)
	var sol2 := HouseOutdoor.stair_solved_fs(d2, fs, id2, sid2)
	_ok(str(sol2.get("auto_shape", "")) == "landing" and (sol2["flights"] as Array).size() == 2, "a deck 4.35 m up gets a landing")
	var rise_ok := true
	for f2: Dictionary in sol2["flights"]:
		rise_ok = rise_ok and float(f2["y1"]) - float(f2["y0"]) <= HouseOutdoor.MAX_FLIGHT_RISE_M
	_ok(rise_ok and float(sol2["riser"]) <= HouseOutdoor.MAX_RISER_CODE_M, "no flight climbs over 12 ft, risers still within the code")
	var g2 := HouseOutdoorBuilder.stair_guard(sol2, -fs)
	var per := 0.0
	var lpoly: PackedVector2Array = (sol2["landings"][0] as Dictionary)["poly"]
	for i in lpoly.size():
		per += lpoly[i].distance_to(lpoly[(i + 1) % lpoly.size()])
	var lr := 0.0
	for r: Dictionary in g2["landing_runs"]:
		lr += (r["p"] as Vector2).distance_to(r["q"] as Vector2)
	_near(lr, per - 2.0 * 1.2, 0.03, "the landing is guarded all round except where the two flights join it")
	_ok(not HouseOutdoor.check(d2, spec).is_empty() and _has_text(HouseOutdoor.check(d2, spec), "landing"), "the checks say why it has a landing")
	var sm2 := HouseMesh.new()
	HouseOutdoorBuilder.emit(sm2, d2, fs)
	_ok(sm2.winding_ok("trim"), "the landing's guards are wound clockwise too")
	# an edge that shrinks takes its stair with it back in
	var d3 := _house("straight", 1)
	var id3 := _with_deck(d3)
	var sid3 := HouseOutdoor.add_stair(d3, id3, 2, 3.0, 1.2)
	HouseOutdoor.move_vertex(d3, id3, 3, Vector2(2.5, 7.0))
	var st3 := HouseOutdoor.find_stair(HouseOutdoor.find(d3, id3), sid3)
	var f3 := HouseOutdoor.edge_frame(HouseOutdoor.find(d3, id3), 2)
	_ok(not st3.is_empty() and float(st3["at"]) + float(st3["w"]) * 0.5 <= float(f3["len"]) + 1e-6 and float(st3["at"]) - float(st3["w"]) * 0.5 >= -1e-6,
		"a shorter edge brings its stair back onto it")
	# 3D handles and picks
	var hs := HouseHandles.handles_for({"kind": "outdoor", "id": id, "storey": 0, "sid": sid}, doc, spec, [])
	_ok(hs.size() == 3 and str((hs[0] as Dictionary)["op"]) == "out_stair_move", "a selected stair has a middle and two side handles")
	var st := HouseOutdoor.find_stair(HouseOutdoor.find(doc, id), sid)
	var at0 := float(st["at"])
	var w0 := float(st["w"])
	var state := {"doc": doc, "spec": spec, "pieces": [], "items": []}
	_ok(HouseHandles.apply(state, HouseHandles.find(hs, "sm"), 0.5) and absf(float(st["at"]) - (at0 + 0.5)) < 1e-6, "the middle handle slides it along the edge")
	HouseOutdoor.move_stair(doc, id, sid, at0)
	_ok(HouseHandles.apply(state, HouseHandles.find(hs, "sw1"), 0.3) and absf(float(st["w"]) - (w0 + 0.3)) < 1e-6
		and absf(float(st["at"]) - (at0 + 0.15)) < 1e-6, "a side handle widens it with the far side held")
	var bx := HousePick3D.boxes(doc, spec, [], {})
	var with_sid := 0
	for b_v: Variant in bx:
		if (b_v as Dictionary).has("sid"):
			with_sid += 1
	_ok(with_sid >= 1 and HousePick3D.boxes_of(bx, {"kind": "outdoor", "id": id, "sid": sid}).size() == with_sid
		and HousePick3D.boxes_of(bx, {"kind": "outdoor", "id": id}).size() == bx.size() - with_sid - _others(bx, id), "a stair is its own pick, outlined alone")


func _others(bx: Array, id: String) -> int:
	var n := 0
	for b_v: Variant in bx:
		var b: Dictionary = b_v
		if not (str(b["kind"]) == "outdoor" and str(b["id"]) == id):
			n += 1
	return n


func _has_text(list: Array, word: String) -> bool:
	for e: Dictionary in list:
		if str(e.get("text", "")).contains(word):
			return true
	return false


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
	# a porch drawn to the wall's centre line (0.1 m inside the outer face) still stands
	# against the house, and a second porch does not take its roof away
	var dq := _house("straight", 1)
	var fp3 := HouseDoc.footprint(dq)
	var zmax := -INF
	for q: Vector2 in fp3:
		zmax = maxf(zmax, q.y)
	var p_in := HouseOutdoor.add(dq, "porch", HouseOutdoor.rect(Vector2(0.5, zmax), Vector2(2.6, zmax + 1.8)))
	var o_in := HouseOutdoor.find(dq, p_in)
	var moved: Array = []
	for c: Variant in o_in["poly"]:
		moved.append([float(c[0]), float(c[1]) - 0.1 if absf(float(c[1]) - zmax) < 0.05 else float(c[1])])
	o_in["poly"] = moved
	_ok(HouseOutdoor.house_edges(dq, o_in).size() == 1, "a porch whose edge is 0.1 m inside the wall face is on the house")
	_ok(HouseOutdoor.porch_pieces(dq, HouseDoc.wall_top_m(dq)).size() == 1, "and has its roof piece")
	HouseOutdoor.add(dq, "porch", HouseOutdoor.rect(Vector2(3.4, zmax), Vector2(4.5, zmax + 1.5)))
	_ok(HouseOutdoor.porch_pieces(dq, HouseDoc.wall_top_m(dq)).size() == 2, "a second porch leaves the first one's roof")
	var far_id := HouseOutdoor.add(dq, "deck", HouseOutdoor.rect(Vector2(0.5, zmax + 5.0), Vector2(3.0, zmax + 7.0)))
	_ok(HouseOutdoor.house_edges(dq, HouseOutdoor.find(dq, far_id)).is_empty(), "a deck out in the yard is not on the house")
	# the overhead service: needs the key, a pole and a meter
	_ok(HouseServiceDrop.plan_for({"plan": dq, "service_drop": {"on": true, "pole": [2.0, 20.0]}}).is_empty(), "no meter, no service drop")
	var wp := HouseServiceDrop.wire_points(Vector3(0, 8, 0), Vector3(0, 4, 15))
	var low_y := INF
	for q3: Vector3 in wp:
		low_y = minf(low_y, q3.y)
	_ok(wp.size() == HouseServiceDrop.SEGS + 1 and wp[0].is_equal_approx(Vector3(0, 8, 0)) and wp[wp.size() - 1].is_equal_approx(Vector3(0, 4, 15))
		and low_y > 3.4, "the service wire runs tie to head with a little sag (lowest %.2f)" % low_y)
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
	# the porch roof's header sits in the roof's underside and meets its posts
	var po2 := HouseOutdoor.find(d2, porch)
	var wt := HouseDoc.wall_top_m(d2)
	var rposts := HouseOutdoor.roof_posts(d2, po2)
	_ok(rposts.size() >= 2, "a roofed porch always has posts under its header (%d)" % rposts.size())
	var q0 := Vector2(2.5, 5.7)
	var ry := HouseOutdoor.porch_roof_y(d2, po2, q0, wt)
	var ht := HouseOutdoorBuilder.header_top(d2, po2, q0, wt, 2.4)
	_ok(not is_nan(ry) and ht < ry and ht > ry - HouseOutdoorBuilder.ROOF_T, "the header's top is inside the roof, not under or through it (%.2f vs %.2f)" % [ht, ry])
	var q1 := Vector2(2.5, 4.4)
	_ok(HouseOutdoorBuilder.header_top(d2, po2, q1, wt, 2.4) > ht, "the header follows the roof's slope toward the house")
	# the user's garage inside the house roof has no piece of its own
	var d3 := _house("straight", 1)
	var dw2 := HouseGarage.PRESETS["double"]
	var g3 := HouseGarage.add_at(d3, Vector2(0.0, 5.0), float(dw2["w"]), float(dw2["d"]))
	var had_go := false
	for pc0: Dictionary in HouseSync.apply_plan(BuildingPresets.cottage(), d3).get("roof_pieces", []):
		had_go = had_go or str(pc0.get("id", "")).begins_with("go_")
	HouseOutdoor.set_keys(d3, g3, {"roof": "none"})
	var has_go := false
	for pc: Dictionary in HouseSync.apply_plan(BuildingPresets.cottage(), d3).get("roof_pieces", []):
		has_go = has_go or str(pc.get("id", "")).begins_with("go_")
	_ok(had_go and not has_go and HouseGarage.pieces(d3, HouseDoc.wall_top_m(d3), 28.0, 0.35).is_empty(), "an attached garage under the house roof adds no roof piece")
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


# --- garages (F-057 phase 11) --------------------------------------------------------

## Reference match pass: a gable porch with its truss, timber frames, a trellis with
## knee braces, garage door looks. A house with none of the new keys builds as before
## (NO_OUTDOOR_PINS and the checks above).
func _test_match_pass() -> void:
	var fs := 0.35
	var d := _house("straight", 1)
	var wt := HouseDoc.wall_top_m(d)
	var pid := HouseOutdoor.add(d, "porch", HouseOutdoor.rect(Vector2(0.5, 4.0), Vector2(4.5, 6.4)))
	var plain := HouseMesh.new()
	HouseOutdoorBuilder.emit(plain, d, fs)
	var skill: Dictionary = HouseOutdoor.porch_pieces(d, wt)[0]
	HouseOutdoor.set_keys(d, pid, {"roof_shape": "gable", "pitch_deg": 26.0, "truss": true})
	var po := HouseOutdoor.find(d, pid)
	var pcs := HouseOutdoor.porch_pieces(d, wt, 28.0)
	_ok(pcs.size() == 1 and str(pcs[0].get("shape", "")) != "skillion" and str(skill["shape"]) == "skillion",
		"a gable porch makes a gable piece where the plain one makes a skillion")
	var pc: Dictionary = pcs[0]
	_ok((pc["ends"] as Array) == ["join", "gable"] and is_equal_approx(float(pc["w"][0]), 2.0),
		"joined to the house at one end, open at the other, half the porch wide each side")
	_ok(is_equal_approx(float(pc["a"][0]), 2.5) and float(pc["a"][1]) < 4.0 and is_equal_approx(float(pc["b"][1]), 6.4),
		"its ridge runs square to the wall from inside the house roof to the porch's outer edge")
	var apex := float(pc["base_y"]) + 2.0 * tan(deg_to_rad(26.0))
	_near(HouseOutdoor.porch_roof_y(d, po, Vector2(2.5, 6.0), wt), apex, 0.001, "the roof is highest on the ridge")
	_near(HouseOutdoor.porch_roof_y(d, po, Vector2(0.5, 6.0), wt), float(pc["base_y"]), 0.001, "and at its eave height over the side edges")
	var model := RoofPieces.model(HouseSync.apply_plan(BuildingPresets.cottage(), d)["roof_pieces"], HouseRoofEdit.eaves_for(d), 0.0)
	_ok(RoofPieces.height_at(model, Vector2(2.5, 6.0)) > RoofPieces.height_at(model, Vector2(0.9, 6.0)) + 0.3,
		"the built roof peaks over the middle of the porch")
	var gm := HouseMesh.new()
	HouseOutdoorBuilder.emit(gm, d, fs)
	_ok(gm.winding_ok("wood") and gm.triangle_count() > 0, "the gable porch's frame is wound clockwise from its normals")
	var top_open := -INF
	for t: Array in gm.triangles("wood"):
		for k in 3:
			top_open = maxf(top_open, (t[k] as Vector3).y)
	_ok(top_open > float(pc["base_y"]) + 0.5 and top_open < apex, "its truss rises to under the ridge (%.2f of %.2f)" % [top_open, apex])
	HouseOutdoor.set_keys(d, pid, {"truss": false})
	var cm := HouseMesh.new()
	HouseOutdoorBuilder.emit(cm, d, fs)
	_ok(cm.winding_ok("wood") and cm.triangle_count() < gm.triangle_count(), "a closed gable has a boarded end and no truss")
	# timber: the frame colour and sizes reach the posts
	HouseOutdoor.set_keys(d, pid, {"truss": true, "frame": "dark", "post_m": 0.2, "header_m": 0.3})
	_ok(HouseOutdoorBuilder.frame_color(po) == HouseOutdoorBuilder.TIMBER_DARK and is_equal_approx(HouseOutdoorBuilder.post_w(po), 0.2)
		and is_equal_approx(HouseOutdoorBuilder.header_h(po), 0.3), "a timber frame has its own colour, post and beam sizes")
	_ok(HouseOutdoorBuilder.frame_color({}) == HouseOutdoorBuilder.PAINT and is_equal_approx(HouseOutdoorBuilder.post_w({}), HouseOutdoorBuilder.POST_W)
		and is_equal_approx(HouseOutdoorBuilder.header_h({}), HouseOutdoorBuilder.HEADER_H), "with none of the keys it is the painted column as before")
	var tm := HouseMesh.new()
	HouseOutdoorBuilder.emit(tm, d, fs)
	var dark := false
	for c: Color in tm._s["wood"]["c"]:
		if c.is_equal_approx(HouseOutdoorBuilder.TIMBER_DARK):
			dark = true
	_ok(dark and tm.winding_ok("wood"), "the posts are drawn in the timber's colour")
	# a trellis: rafters only, knee braces
	var d2 := _house("straight", 1)
	var tid := HouseOutdoor.add(d2, "pergola", HouseOutdoor.rect(Vector2(0.0, 4.0), Vector2(5.0, 4.95)))
	var slats := HouseMesh.new()
	HouseOutdoorBuilder.emit(slats, d2, fs)
	HouseOutdoor.set_keys(d2, tid, {"shade": "rafters"})
	var raf := HouseMesh.new()
	HouseOutdoorBuilder.emit(raf, d2, fs)
	HouseOutdoor.set_keys(d2, tid, {"shade": "none"})
	var none := HouseMesh.new()
	HouseOutdoorBuilder.emit(none, d2, fs)
	_ok(raf.triangle_count() < slats.triangle_count() and raf.triangle_count() > none.triangle_count(),
		"rafters-only is the rafters with their tails and no purlins (%d < %d slats, > %d bare)" % [raf.triangle_count(), slats.triangle_count(), none.triangle_count()])
	HouseOutdoor.set_keys(d2, tid, {"shade": "rafters", "braces": true})
	var br := HouseMesh.new()
	HouseOutdoorBuilder.emit(br, d2, fs)
	var nposts := HouseOutdoor.posts(d2, HouseOutdoor.find(d2, tid)).size()
	_ok(br.triangle_count() > raf.triangle_count() and (br.triangle_count() - raf.triangle_count()) % 12 == 0 and nposts >= 2 and br.winding_ok("wood"),
		"knee braces add a brace at each carried beam end (%d more triangles)" % (br.triangle_count() - raf.triangle_count()))
	# garage door looks
	var o := {"door_w": 16.0 * HouseGarage.FT, "door_h": 7.0 * HouseGarage.FT, "door_style": "sectional"}
	var base := HouseGarage.door_parts(o)
	var same := HouseGarage.door_parts(o.merged({"door_look": ""}))
	_ok(str(base) == str(same) and not (base[0] as Dictionary).has("trim") and str(base[3]["deco"]) == "window",
		"a door with no look has its plain parts")
	for lk: String in ["raised", "glass_row", "carriage"]:
		var okk := true
		var glass := 0
		var n := 0
		for style: String in HouseGarage.STYLES:
			for pd: Dictionary in HouseGarage.door_parts(o.merged({"door_look": lk, "door_style": style})):
				var sz: Vector3 = pd["size"]
				if str(pd["deco"]) != "trim":
					okk = false
				for t: Dictionary in pd["trim"]:
					var r: Rect2 = t["rect"]
					n += 1
					if absf(r.position.x) > sz.x * 0.5 + 0.02 or absf(r.end.x) > sz.x * 0.5 + 0.02 \
							or absf(r.position.y) > sz.y * 0.5 + 0.02 or absf(r.end.y) > sz.y * 0.5 + 0.02:
						okk = false
					if str(t["kind"]) == "glass" and style == "sectional":
						glass += 1
		_ok(okk and n > 0 and (glass > 0) == (lk != "raised"), "the %s look's trim stays on its parts however the door opens (%d pieces)" % [lk, n])
	var top_glass := true
	for t: Dictionary in HouseGarage.look_trim("carriage", 4.88, 2.13):
		if str(t["kind"]) == "glass" and (t["rect"] as Rect2).position.y < 2.13 * 0.7:
			top_glass = false
	_ok(top_glass, "a carriage door's lights are a row across its top")
	var gd := _house("straight", 1)
	var gid := HouseGarage.add_at(gd, Vector2(0.0, 5.0), 6.0, 6.7)
	HouseGarage.set_door(gd, gid, {"look": "carriage"})
	_ok(str(HouseOutdoor.find(gd, gid).get("door_look", "")) == "carriage", "set_door takes a look")
	HouseGarage.set_door(gd, gid, {"look": ""})
	_ok(not HouseOutdoor.find(gd, gid).has("door_look"), "and the plain look takes the key away")


func _test_garage() -> void:
	var fs := 0.35
	var doc := _house("straight", 1)
	var before := HouseInteriorBuilder.build_all(doc, fs)
	# an attached double garage drawn against the south wall
	var dw := HouseGarage.PRESETS["double"]
	var gid := HouseGarage.add_at(doc, Vector2(0.0, 5.0), float(dw["w"]), float(dw["d"]))
	var g := HouseOutdoor.find(doc, gid)
	_ok(gid != "" and bool(g.get("attached", false)), "a double garage drawn against the wall is attached")
	var fr := HouseGarage.frame(g)
	_near((fr["out"] as Vector2).y, 1.0, 0.001, "its door edge faces away from the house")
	_ok(HouseOutdoor.touches_house(doc, g, 2), "its back edge is the house wall")
	_near(float(fr["w"]), 20.0 * HouseGarage.FT, 0.01, "a double garage is 20 ft wide")
	_near(float(fr["depth"]), 22.0 * HouseGarage.FT, 0.01, "and 22 ft deep")
	_near(float(g["door_w"]), 16.0 * HouseGarage.FT, 0.001, "its door is 16 ft wide")
	_near(float(g["door_h"]), 7.0 * HouseGarage.FT, 0.001, "and 7 ft high")
	var plan := HouseDoc.storey(doc, 0)
	var link := str(g.get("link", ""))
	_ok(link != "" and (plan["openings"] as Dictionary).has(link), "the shared wall got a person door")
	if link != "":
		var op: Dictionary = plan["openings"][link]
		_ok(str(op["type"]) == "door" and absf(float(op["w"]) - HouseGarage.LINK_W) < 0.01, "a 0.9 m door")
	_near(HouseGarage.floor_y(g, fs), -HouseGarage.STEP_M, 0.001, "the slab is one step under the house floor")
	_near(HouseGarage.floor_y(g, 0.1), -0.1, 0.001, "never lower than the ground")
	# standard door sizes
	for want: float in [8.0, 9.0, 16.0, 18.0]:
		_near(HouseGarage.snap_door_w(want * HouseGarage.FT + 0.04, 7.0), want * HouseGarage.FT, 0.001, "the %d ft door width is a standard one" % int(want))
	_near(HouseGarage.snap_door_h(2.3, 2.75), 8.0 * HouseGarage.FT, 0.001, "a door height snaps to 8 ft")
	HouseGarage.set_door(doc, gid, {"w": 2.5, "h": 2.4, "style": "carriage"})
	g = HouseOutdoor.find(doc, gid)
	_near(float(g["door_w"]), 8.0 * HouseGarage.FT, 0.001, "a typed door width snaps to a standard one")
	_ok(str(g["door_style"]) == "carriage" and absf(float(g["door_h"]) - 8.0 * HouseGarage.FT) < 0.001, "and the style and 8 ft height are kept")
	HouseGarage.set_door(doc, gid, {"w": 16.0 * HouseGarage.FT, "style": "sectional", "h": 7.0 * HouseGarage.FT})
	g = HouseOutdoor.find(doc, gid)
	# a car fits
	_ok(HouseGarage.car_fits(doc, g), "a car fits a double garage")
	var sgid := HouseGarage.add_at(doc, Vector2(9.0, 9.0), 12.0 * HouseGarage.FT, 20.0 * HouseGarage.FT, {}, false)
	var sg := HouseOutdoor.find(doc, sgid)
	_ok(sgid != "" and not bool(sg.get("attached", false)) and str(sg.get("link", "")) == "", "a detached single garage has no shared door")
	_ok(HouseGarage.car_fits(doc, sg), "a car fits a 12 x 20 ft garage")
	_ok(not HouseGarage.car_fits(doc, sg, Vector3(2.3, 5.8, 1.9)), "a long van does not")
	# its rooms are typed garage, no NPC role
	var rooms := HouseGarage.rooms(doc)
	_ok(rooms.size() == 2 and str(rooms[0]["type"]) == "garage" and not HouseRooms.wants_prop("garage"), "garages are rooms typed garage with no auto-furniture")
	var in_list := false
	for r: Dictionary in HouseRooms.rooms(doc):
		in_list = in_list or str(r["type"]) == "garage"
	_ok(in_list, "HouseRooms lists them")
	# the roof: a piece joined to the house roof, with a valley where they meet
	var top := HouseDoc.wall_top_m(doc)
	var pcs := HouseGarage.pieces(doc, top, 28.0, fs)
	_ok(pcs.size() == 1 and str(pcs[0]["kind"]) == "porch" and (pcs[0]["ends"] as Array).has("join"), "the attached garage gives one joined roof piece")
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), doc)
	var rp: Array = spec.get("roof_pieces", [])
	var has_garage_piece := false
	for pc: Dictionary in rp:
		has_garage_piece = has_garage_piece or str(pc.get("id", "")).begins_with("go_")
	_ok(has_garage_piece, "apply_plan gives the house its roof and the garage's")
	var model := RoofPieces.model(rp, HouseRoofEdit.eaves_for(doc), 0.0)
	var kinds := {}
	for sgm: Dictionary in RoofPieces.crease_segments(model):
		kinds[str(sgm["kind"])] = true
	_ok(kinds.has("valley"), "the garage roof meets the house roof in a valley (%s)" % str(kinds.keys()))
	# meshes: wound clockwise, the doorway open in the collision
	var all := HouseInteriorBuilder.build_all(doc, fs)
	var om: HouseMesh = all["outdoor"]
	_ok(om.vertex_count("wood") > 0 and om.winding_ok("wood") and om.winding_ok("trim"), "the garages are wound clockwise from their normals")
	var cm: HouseMesh = all["collision"]
	var tris := cm.triangles("col")
	var gx := (fr["p0"] as Vector2).x - (float(fr["w"]) * 0.5)
	# the door edge is at z = 4 + depth; walk in through the doorway at the door's middle
	var dz := 4.0 + float(fr["depth"])
	var mid_x := ((fr["p0"] as Vector2).x + (fr["p1"] as Vector2).x) * 0.5
	_ok(_seg(tris, Vector3(mid_x, -0.1, dz + 1.0), Vector3(mid_x, -0.1, dz - 1.0)) < 0.0, "the doorway is open: a body walks straight in")
	_ok(_seg(tris, Vector3(mid_x + float(g["door_w"]) * 0.5 + 0.4, 0.5, dz + 1.0), Vector3(mid_x + float(g["door_w"]) * 0.5 + 0.4, 0.5, dz - 1.0)) >= 0.0, "the wall beside it is solid")
	_ok(gx == gx and _ground_y(tris, mid_x, 6.0, 1.0) > -0.3, "the garage floor is solid, one step under the house floor")
	# detached: moves, saves and deletes with the record
	var spec_a := HouseSync.apply_plan(BuildingPresets.cottage(), doc)
	var doc2: Dictionary = (spec_a["plan"] as Dictionary).duplicate(true)
	_ok(HouseGarage.garages(doc2).size() == 2, "both garages are part of the saved plan")
	var sg0 := HouseOutdoor.find(doc2, sgid)
	var c0 := HouseOutdoor.poly_of(sg0)[0]
	HouseOutdoor.move(doc2, sgid, Vector2(1.5, -0.5))
	_near(HouseOutdoor.poly_of(HouseOutdoor.find(doc2, sgid))[0].x - c0.x, 1.5, 0.001, "a detached garage moves with its record")
	_ok(str(HouseOutdoor.find(doc2, sgid).get("link", "")) == "", "and stays detached")
	# removing the attached one takes its person door out too
	var n_open := (plan["openings"] as Dictionary).size()
	HouseOutdoor.remove(doc, gid)
	_ok((plan["openings"] as Dictionary).size() == n_open - 1, "deleting an attached garage takes the shared door out")
	HouseOutdoor.remove(doc, sgid)
	var after := HouseInteriorBuilder.build_all(doc, fs)
	var same := true
	for i in (before["storeys"] as Array).size():
		same = same and (before["storeys"][i] as HouseMesh).vertex_hash() == (after["storeys"][i] as HouseMesh).vertex_hash()
	_ok(same and (before["collision"] as HouseMesh).vertex_hash() == (after["collision"] as HouseMesh).vertex_hash(), "a house with the garages deleted builds exactly as before")
	# lean-to roof
	var d3 := _house("straight", 1)
	var lid := HouseGarage.add_at(d3, Vector2(0.0, 5.0), 12.0 * HouseGarage.FT, 20.0 * HouseGarage.FT, {"roof": "lean_to"})
	var lp := HouseGarage.pieces(d3, HouseDoc.wall_top_m(d3), 28.0, fs)
	_ok(lid != "" and lp.size() == 1 and str(lp[0].get("shape", "")) == "skillion", "a lean-to garage roof is one sloped piece")
	var lm := HouseMesh.new()
	HouseOutdoorBuilder.emit(lm, d3, fs)
	_ok(lm.winding_ok("wood") and lm.winding_ok("trim"), "the lean-to garage is wound clockwise")
