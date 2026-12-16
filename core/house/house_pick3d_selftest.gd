extends SceneTree

## Offline checks for HousePick3D (F-057 phase 5): what a ray into the 3D tab
## hits in each view, the plane a pick drags on, and that the boxes agree with the
## plan. Run (after --import):
##   Godot --headless --path . --script core/house/house_pick3d_selftest.gd

const EXPECTED_CHECKS := 60

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_views()
	_test_boxes_match_plan()
	_test_floor_and_furniture()
	_test_outdoor_roof()
	_test_drag_planes()
	_test_timing()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_pick3d_selftest: %d passed, %d failed" % [_pass, _fail])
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


## 10 x 8 m, two storeys, a partition each way, a south door, a window, a stair.
func _house() -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, 0), Vector2(4.9, 0), {"t": 0.12})
	var south := _wall_between(plan, Vector2(4.9, 3.9), Vector2(0, 3.9))
	HousePlan.add_opening(plan, south, 2.45, 0.9, {"type": "door"})
	var east := _wall_between(plan, Vector2(4.9, -3.9), Vector2(4.9, 0))
	HousePlan.add_opening(plan, east, 2.0, 1.2, {"type": "window"})
	HousePlan.tag_room(plan, Vector2(-2.5, 2.0), "Living", "living")
	HousePlan.tag_room(plan, Vector2(-2.5, -2.0), "Kitchen", "kitchen")
	HouseDoc.copy_up(doc, 0)
	HouseDoc.add_stair(doc, 0, {"shape": "straight", "at": Vector2(-4.5, -3.0), "yaw_deg": 0.0, "turn": "right"})
	return HouseDoc.normalize(doc)


func _view(doc: Dictionary, mode: int, shown: int = -1, dir: Vector2 = Vector2(0, -1)) -> Dictionary:
	return HousePick3D.view_of(doc, mode, shown, dir)


func _first_box(bs: Array, kind: String, id: String = "") -> Dictionary:
	for b: Dictionary in bs:
		if str(b["kind"]) == kind and (id == "" or str(b["id"]) == id):
			return b
	return {}


func _count(bs: Array, kind: String, storey: int = -1) -> int:
	var n := 0
	for b: Dictionary in bs:
		if str(b["kind"]) == kind and (storey < 0 or int(b["storey"]) == storey):
			n += 1
	return n


func _hit(bs: Array, o: Vector3, d: Vector3) -> Dictionary:
	return HousePick3D.ray(bs, o, d.normalized())


# --- views --------------------------------------------------------------------------

func _test_views() -> void:
	var doc := _house()
	var plan := HouseDoc.storey(doc, 0)
	var plan1 := HouseDoc.storey(doc, 1)
	var outer: Array = HousePlan.outer_walls(plan)
	var south := _wall_between(plan, Vector2(4.9, 3.9), Vector2(0, 3.9))
	var sw: Dictionary = plan["walls"][south]
	var sa := HousePlan.pos(plan, str(sw["a"]))
	var sb := HousePlan.pos(plan, str(sw["b"]))
	var sd := (sb - sa).normalized()
	var door_id := str((plan["openings"] as Dictionary).keys()[0])
	for k: String in plan["openings"]:
		if str(plan["openings"][k]["wall"]) == south:
			door_id = k
	var dpt := sa + sd * 2.45
	var out_dir := Vector3(0, 0, 1) if sd.x < 0.0 or true else Vector3(0, 0, -1)
	var up := _view(doc, HouseCut.UP)
	var bs := HousePick3D.boxes(doc, {}, [], up)
	var h := _hit(bs, Vector3(dpt.x, 1.0, dpt.y + 7.0), -out_dir)
	_ok(str(h.get("kind", "")) == "opening" and str(h.get("id", "")) == door_id, "walls up: a ray into the door picks the opening, not the wall (%s)" % str(h))
	# the wall beside the door: the outer wall
	var h2 := _hit(bs, Vector3(sa.x + (sb.x - sa.x) * 0.2, 1.0, sa.y + 7.0), -out_dir)
	_ok(str(h2.get("kind", "")) == "wall" and outer.has(str(h2.get("id", ""))), "walls up: beside the door the ray picks the outer wall (%s)" % str(h2))
	# from the west across the house at the partition's height: the outer west wall, never the partition
	var hw := _hit(bs, Vector3(-9.0, 1.2, 2.0), Vector3(1, 0, 0))
	_ok(str(hw.get("kind", "")) == "wall" and outer.has(str(hw.get("id", ""))), "walls up: from outside, an outer wall first (%s)" % str(hw))
	# straight down onto the house: the roof, or the cap where no piece is
	var hc := _hit(bs, Vector3(-2.5, 12.0, 2.0), Vector3(0, -1, 0))
	_ok(str(hc.get("kind", "")) == "cap", "walls up, no roof pieces: the top of the house is the cap, which selects nothing (%s)" % str(hc))
	# no partition box can be reached from outside: every nearest hit over a sweep is an outer wall, opening, cap or node
	var bad := 0
	for i in 40:
		var z := -3.8 + 7.6 * float(i) / 39.0
		var hh := _hit(bs, Vector3(-9.0, 1.2, z), Vector3(1, 0, 0))
		if not hh.is_empty() and str(hh["kind"]) == "wall" and not outer.has(str(hh["id"])):
			bad += 1
	_ok(bad == 0, "walls up: a sweep of rays never picks a partition")

	# cutaway, storey 1 shown: storey 0 below is whole, storey 1's walls are cut where the view says
	var vdir := Vector2(0, -1)
	var cutv := _view(doc, HouseCut.CUT, 0, vdir)
	var cut: Array = HouseCut.walls_to_cut(doc, 0, cutv["view_dir"], HouseCut.CUT)
	var cbs := HousePick3D.boxes(doc, {}, [], cutv)
	_ok(not cut.is_empty(), "the cutaway view cuts some walls")
	_ok(_count(cbs, "wall", 1) == 0 and _count(cbs, "node", 1) == 0, "storey 0 shown: no storey-2 boxes")
	var cw := ""
	for c: Variant in cut:
		if outer.has(str(c)):
			cw = str(c)
			break
	if cw == "":
		cw = str(cut[0])
	var cbox := _first_box(cbs, "wall", cw)
	_near(float(cbox["half"].y) * 2.0, HouseCut.KNEE_M, 1e-6, "a cut wall stands knee high")
	var cwall: Dictionary = plan["walls"][cw]
	var ca := HousePlan.pos(plan, str(cwall["a"]))
	var cb := HousePlan.pos(plan, str(cwall["b"]))
	var mid := (ca + cb) * 0.5
	var nrm := Vector2(-(cb - ca).y, (cb - ca).x).normalized()
	var inward := -nrm if Geometry2D.is_point_in_polygon(mid - nrm * 0.5, HouseDoc.footprint(doc)) else nrm
	var from := mid - inward * 3.0                     # outside the cut wall
	var over := _hit(cbs, Vector3(from.x, 1.6, from.y), Vector3(inward.x, 0, inward.y))
	_ok(not (str(over.get("kind", "")) == "wall" and str(over.get("id", "")) == cw), "cutaway: a ray at head height goes over the cut wall (%s)" % str(over))
	# onto a table behind it: a furniture item at the room's middle
	var pt := mid + inward * 2.0
	var table := {"uid": "t1", "kind": "module", "module": "battery_bank", "storey": 0, "centre": pt,
		"size": Vector2(0.7, 0.9), "yaw": 0.0, "wall": false}
	var tbs := HousePick3D.boxes(doc, {}, [table], cutv)
	var ht := _hit(tbs, Vector3(from.x, 2.4, from.y), Vector3(pt.x - from.x, 0.7 - 2.4, pt.y - from.y))
	_ok(str(ht.get("kind", "")) == "furn" and str(ht.get("id", "")) == "t1", "cutaway: a ray past a cut wall reaches the piece behind it (%s)" % str(ht))
	# walls down: every wall of the shown storey is at the knee
	var dbs := HousePick3D.boxes(doc, {}, [], _view(doc, HouseCut.DOWN, 0))
	var all_knee := true
	for b: Dictionary in dbs:
		if str(b["kind"]) == "wall" and float(b["half"].y) * 2.0 > HouseCut.KNEE_M + 1e-6:
			all_knee = false
	_ok(all_knee and _count(dbs, "wall") > 0, "walls down: every wall is at knee height")
	# x-ray: no walls, no openings
	var xbs := HousePick3D.boxes(doc, {}, [], _view(doc, HouseCut.XRAY, 1))
	_ok(_count(xbs, "wall") == 0 and _count(xbs, "opening") == 0, "x-ray: no walls or openings are picked")
	_ok(_count(xbs, "cap") == 0 and _count(xbs, "roof") == 0, "x-ray: no cap or roof")
	var xh := _hit(xbs, Vector3(-9.0, 1.2, 2.0), Vector3(1, 0, 0))
	_ok(xh.is_empty() or str(xh["kind"]) != "wall", "x-ray: a ray through the house is not stopped by a wall")
	# storey 1 shown with walls up shows both; with storey 0 only nothing of storey 1
	_ok(_count(bs, "wall", 1) > 0 and _count(bs, "wall", 0) > 0, "walls up: both storeys have walls")
	var s1 := HousePick3D.boxes(doc, {}, [], _view(doc, HouseCut.CUT, 1))
	_ok(_count(s1, "wall", 1) > 0 and _count(s1, "room", 1) > 0 and _count(s1, "room", 0) == 0, "storey 1 shown: its rooms are the floor, storey 0's are not")
	var st1 := _first_box(s1, "wall", "")
	_ok(not st1.is_empty() and plan1["walls"].has(str(st1["id"])), "storey 1 boxes carry storey 1 ids")
	var stair := _first_box(bs, "stair")
	_ok(not stair.is_empty() and int(stair["storey"]) == 0, "the stair is a box on its lower storey")


func _test_boxes_match_plan() -> void:
	var doc := _house()
	var plan := HouseDoc.storey(doc, 0)
	var bs := HousePick3D.boxes(doc, {}, [], _view(doc, HouseCut.UP))
	var wid: String = (plan["walls"] as Dictionary).keys()[0]
	var w: Dictionary = plan["walls"][wid]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	var wb := _first_box(bs, "wall", wid)
	var wbs: Array = []
	for bx: Dictionary in bs:
		if str(bx["kind"]) == "wall" and str(bx["id"]) == wid and int(bx["storey"]) == 0:
			wbs.append(bx)
	wb = wbs[0]
	var c: Vector3 = (wb["xf"] as Transform3D).origin
	_near(c.x, (a.x + b.x) * 0.5, 0.001, "a wall box's middle x is the wall's middle")
	_near(c.z, (a.y + b.y) * 0.5, 0.001, "a wall box's middle z is the wall's middle")
	_near(float(wb["half"].x) * 2.0, a.distance_to(b), 0.001, "a wall box is as long as the wall")
	_near(float(wb["half"].z) * 2.0, float(w["t"]), 0.001, "a wall box is as thick as the wall")
	_near(c.y - float(wb["half"].y), HouseDoc.storey_y(doc, 0), 0.001, "a wall box stands on its floor")
	_near(c.y + float(wb["half"].y), HouseDoc.ceiling_y(doc, 0), 0.001, "a wall box reaches its ceiling")
	var oid := ""
	for k: String in plan["openings"]:
		oid = k
		break
	var o: Dictionary = plan["openings"][oid]
	var ow: Dictionary = plan["walls"][str(o["wall"])]
	var oa := HousePlan.pos(plan, str(ow["a"]))
	var ob := HousePlan.pos(plan, str(ow["b"]))
	var opos := oa + (ob - oa).normalized() * float(o["at"])
	var obx := _first_box(bs, "opening", oid)
	var oc: Vector3 = (obx["xf"] as Transform3D).origin
	_near(oc.x, opos.x, 0.001, "an opening box sits at its position (x)")
	_near(oc.z, opos.y, 0.001, "an opening box sits at its position (z)")
	_near(float(obx["half"].x) * 2.0, float(o["w"]), 0.001, "an opening box is as wide as the opening")
	_near(oc.y - float(obx["half"].y), HouseDoc.storey_y(doc, 0) + float(o["sill"]), 0.001, "an opening box starts at its sill")
	var nid: String = (plan["nodes"] as Dictionary).keys()[0]
	var np := HousePlan.pos(plan, nid)
	var nb := _first_box(bs, "node", nid)
	_near((nb["xf"] as Transform3D).origin.x, np.x, 0.001, "a node box is on its node")
	var rooms := HousePlan.rooms(plan)
	var rb := _first_box(HousePick3D.boxes(doc, {}, [], _view(doc, HouseCut.CUT, 0)), "room", HousePlanEdit.room_key(rooms[0]))
	var bb := HouseGeo.bounds(rooms[0]["poly"])
	_near((rb["xf"] as Transform3D).origin.x, bb.get_center().x, 0.001, "a room slab is centred on the room")


func _test_floor_and_furniture() -> void:
	var doc := _house()
	var plan := HouseDoc.storey(doc, 0)
	var xr := _view(doc, HouseCut.XRAY, 0)
	var bs := HousePick3D.boxes(doc, {}, [], xr)
	var p := Vector2(-2.5, 2.0)
	var hr := _hit(bs, Vector3(p.x, 3.0, p.y), Vector3(0, -1, 0))
	var want := HousePlanEdit.room_key(HousePlan.room_at(plan, p))
	_ok(str(hr.get("kind", "")) == "room" and str(hr.get("id", "")) == want, "the floor gives the room key of room_at (%s)" % str(hr))
	var fix := SpaceFixtureCatalog.ROWS[0]
	var items := [
		{"uid": "m1", "kind": "module", "module": "battery_bank", "storey": 1, "centre": Vector2(-2.5, 2.0),
			"size": Vector2(0.7, 0.9), "yaw": 30.0, "wall": false},
		{"uid": "f1", "kind": "fixture", "catalog": str(fix["id"]), "storey": 0, "centre": Vector2(2.5, -2.0),
			"size": Vector2(SpaceFixtureCatalog.size_of(str(fix["id"])).x, SpaceFixtureCatalog.size_of(str(fix["id"])).y),
			"yaw": 0.0, "wall": false}]
	var ibs := HousePick3D.boxes(doc, {}, items, _view(doc, HouseCut.XRAY, 1))
	var mb := _first_box(ibs, "furn", "m1")
	var sy := HouseDoc.storey_y(doc, 1)
	var mh := HouseModuleCatalog.height_of("battery_bank")
	_near((mb["xf"] as Transform3D).origin.y - float(mb["half"].y), sy, 0.001, "a storey-2 piece stands on the storey-2 floor")
	_near(float(mb["half"].y) * 2.0, mh, 0.001, "a module box is as tall as the catalog says")
	_near(rad_to_deg((mb["xf"] as Transform3D).basis.get_euler().y), 30.0, 0.01, "a piece's box turns with its yaw")
	var fb := _first_box(ibs, "furn", "f1")
	_near(float(fb["half"].y) * 2.0, maxf(SpaceFixtureCatalog.size_of(str(fix["id"])).z, 0.1), 0.001, "a fixture box is as tall as the catalog says")
	var hm := _hit(ibs, Vector3(-2.5, sy + 6.0, 2.0), Vector3(0, -1, 0))
	_ok(str(hm.get("kind", "")) == "furn" and str(hm.get("id", "")) == "m1", "a ray from above picks the piece (%s)" % str(hm))
	var low := HousePick3D.boxes(doc, {}, items, _view(doc, HouseCut.XRAY, 0))
	_ok(_first_box(low, "furn", "m1").is_empty() and not _first_box(low, "furn", "f1").is_empty(), "storey 0 shown: a storey-2 piece is not there")
	# a wall fixture: a ray along its normal picks it, not the wall behind it
	var d2 := HouseDemo.doc()
	var fid := HouseDemo.fid(d2, "outlet")
	var fe := HouseFixtures.find(d2, fid)
	var pose := HouseFixtures.pose(d2, int(fe["storey"]), fe["fx"])
	var fbs := HousePick3D.boxes(d2, {}, [], _view(d2, HouseCut.CUT, 0, Vector2(0, 1)))
	var pos: Vector3 = pose["pos"]
	var nv: Vector3 = pose["n"]
	var hf := _hit(fbs, pos + nv * 0.8, -nv)
	_ok(str(hf.get("kind", "")) == "fixture" and str(hf.get("id", "")) == fid, "a ray at an outlet picks the outlet (%s)" % str(hf))


func _test_outdoor_roof() -> void:
	var doc := _house()
	var id := HouseOutdoor.add(doc, "deck", PackedVector2Array([Vector2(5.4, -2.0), Vector2(8.4, -2.0), Vector2(8.4, 2.0), Vector2(5.4, 2.0)]),
		{"top_m": 0.2})
	_ok(id != "", "a deck is added beside the house")
	var spec := {"foundation": "slab"}
	var bs := HousePick3D.boxes(doc, spec, [], _view(doc, HouseCut.UP))
	var h := _hit(bs, Vector3(6.9, 6.0, 0.0), Vector3(0, -1, 0))
	_ok(str(h.get("kind", "")) == "outdoor" and str(h.get("id", "")) == id, "a ray from above picks the deck (%s)" % str(h))
	var top := HouseOutdoor.top_y(HouseOutdoor.find(doc, id), HouseOutdoor.floor_step(spec))
	_near(float(h["point"].y), top, 0.001, "the deck is hit at its top")
	var plane := HousePick3D.drag_plane(h, doc, [], spec)
	_near(float(plane["point"].y), top, 0.001, "the deck drags on its own top plane")
	# a roof
	var pieces := HouseRoofEdit.add_piece([], Rect2(-5.2, -4.2, 10.4, 8.4), {"kind": "main", "pitch": 30.0})
	_ok(not pieces.is_empty(), "a roof piece is added")
	var rspec := {"foundation": "slab", "roof_pieces": pieces}
	var rbs := HousePick3D.boxes(doc, rspec, [], _view(doc, HouseCut.UP))
	var hr := _hit(rbs, Vector3(-2.5, 14.0, 0.5), Vector3(0, -1, 0))
	_ok(str(hr.get("kind", "")) == "roof" and str(hr.get("id", "")) != "", "walls up: a ray from above picks a roof piece (%s)" % str(hr))
	var t0 := Time.get_ticks_usec()
	for i in 50:
		HousePick3D.ray(rbs, Vector3(-4.0 + float(i) * 0.15, 14.0, 0.5), Vector3(0, -1, 0))
	print("house_pick3d timing: a ray onto the roof costs %.1f us" % (float(Time.get_ticks_usec() - t0) / 50.0))
	var cbs := HousePick3D.boxes(doc, rspec, [], _view(doc, HouseCut.CUT, 0))
	_ok(_count(cbs, "roof") == 0 and _count(cbs, "cap") == 0, "cutaway with a lower storey shown: no roof, no cap")


func _test_drag_planes() -> void:
	var doc := _house()
	var plan := HouseDoc.storey(doc, 0)
	var south := _wall_between(plan, Vector2(4.9, 3.9), Vector2(0, 3.9))
	var oid := ""
	for k: String in plan["openings"]:
		if str(plan["openings"][k]["wall"]) == south:
			oid = k
	var sw: Dictionary = plan["walls"][south]
	var sa := HousePlan.pos(plan, str(sw["a"]))
	var sb := HousePlan.pos(plan, str(sw["b"]))
	var sd := (sb - sa).normalized()
	var pk := {"kind": "opening", "id": oid, "storey": 0, "point": Vector3(sa.x + sd.x * 2.45, 1.0, sa.y + sd.y * 2.45 + 0.05)}
	var pl := HousePick3D.drag_plane(pk, doc)
	_ok(str(pl.get("mode", "")) == "wall", "an opening drags on its wall's plane")
	var ax: Vector3 = pl["axis"]
	_near(absf(ax.dot(Vector3(sd.x, 0, sd.y))), 1.0, 1e-4, "the opening moves along its wall")
	_near((pl["normal"] as Vector3).dot(ax), 0.0, 1e-4, "the wall plane stands across the axis")
	# moving the pointer along the wall by 0.8 m gives a delta of 0.8 along it
	var o := Vector3(0.5, 1.0, 12.0)
	var from: Variant = HousePick3D.plane_hit(pl, o, (pk["point"] - o).normalized())
	var to_pt: Vector3 = (pk["point"] as Vector3) + Vector3(sd.x, 0, sd.y) * 0.8
	var to: Variant = HousePick3D.plane_hit(pl, o, (to_pt - o).normalized())
	_ok(from != null and to != null, "the wall plane is hit by the pointer ray")
	var d := HousePick3D.plan_delta(pl, from, to)
	_near(d.length(), 0.8, 0.02, "a 0.8 m pointer move along the wall is a 0.8 m opening move")
	_near(absf(d.normalized().dot(sd)), 1.0, 1e-3, "and it is along the wall")
	var wp := HousePick3D.drag_plane({"kind": "wall", "id": south, "storey": 0, "point": Vector3(0, 1, 3.9)}, doc)
	var wn := Vector2(-sd.y, sd.x)
	_near(absf((wp["axis"] as Vector3).dot(Vector3(wn.x, 0, wn.y))), 1.0, 1e-4, "a wall drags across itself")
	var fl := HousePick3D.drag_plane({"kind": "furn", "id": "x", "storey": 1, "point": Vector3(1, 3.5, 1)}, doc, [{"uid": "x", "storey": 1}])
	_ok(str(fl["mode"]) == "floor" and (fl["normal"] as Vector3) == Vector3.UP, "a piece drags on a floor plane")
	_near(float(fl["point"].y), HouseDoc.storey_y(doc, 1), 0.001, "at its storey's floor height")
	var nodeid: String = (plan["nodes"] as Dictionary).keys()[0]
	_ok(str(HousePick3D.drag_plane({"kind": "node", "id": nodeid, "storey": 0, "point": Vector3(0, 1, 0)}, doc)["mode"]) == "floor", "a corner drags on the floor")
	_ok(HousePick3D.drag_plane({"kind": "room", "id": "a", "storey": 0, "point": Vector3.ZERO}, doc).is_empty(), "a room does not drag")
	_ok(HousePick3D.drag_plane({}, doc).is_empty(), "nothing does not drag")
	_ok(HousePick3D.plane_hit(pl, Vector3(0, 1, 5), (pl["normal"] as Vector3).cross(Vector3.UP).normalized()) == null, "a ray along the plane does not hit it")


func _test_timing() -> void:
	var doc := HouseDemo.doc()
	HouseDoc.copy_up(doc, 0)
	var items: Array = []
	for i in 12:
		items.append({"uid": "i%d" % i, "kind": "module", "module": "battery_bank", "storey": 0,
			"centre": Vector2(-4.0 + float(i) * 0.6, 1.0), "size": Vector2(0.7, 0.9), "yaw": 0.0, "wall": false})
	var view := _view(doc, HouseCut.CUT, 0)
	var t0 := Time.get_ticks_usec()
	var bs := HousePick3D.boxes(doc, {}, items, view)
	var t_boxes := Time.get_ticks_usec() - t0
	var n := 200
	t0 = Time.get_ticks_usec()
	for i in n:
		HousePick3D.ray(bs, Vector3(-9.0 + float(i % 7), 1.5, -3.0 + float(i % 11) * 0.5), Vector3(1, -0.1, 0.2).normalized())
	var per := float(Time.get_ticks_usec() - t0) / float(n)
	print("house_pick3d timing: %d boxes built in %.2f ms, a ray costs %.1f us" % [bs.size(), t_boxes / 1000.0, per])
	_ok(per < 2000.0, "a pick costs under 2 ms (%.1f us)" % per)
	_ok(bs.size() > 20, "the demo house has boxes")
