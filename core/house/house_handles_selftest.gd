extends SceneTree

## Offline checks for HouseHandles (F-057 phase 6): the ray maths of a handle drag and
## what pulling each kind of handle does to the plan. Run (after --import):
##   Godot --headless --path . --script core/house/house_handles_selftest.gd

const EXPECTED_CHECKS := 63

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_axis_drag()
	_test_wall()
	_test_opening()
	_test_outdoor()
	_test_roof()
	_test_furniture()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_handles_selftest: %d passed, %d failed" % [_pass, _fail])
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


func _state(doc: Dictionary, spec: Dictionary = {}, pieces: Array = [], items: Array = []) -> Dictionary:
	return {"doc": doc, "spec": spec, "pieces": pieces, "items": items}


func _test_axis_drag() -> void:
	# a ray from (3, 5, 10) straight at the line x-axis point (3, 0, 0): closest point t = 3
	var t := HouseHandles.axis_drag(Vector3(3, 5, 10), Vector3(0, -0.45, -1).normalized(), Vector3.ZERO, Vector3.RIGHT)
	_near(t, 3.0, 1e-4, "axis_drag: the ray's closest point on the x axis")
	var t2 := HouseHandles.axis_drag(Vector3(2, 0, 0), Vector3(1, 0, 0), Vector3.ZERO, Vector3.RIGHT)
	_ok(t2 == 0.0, "axis_drag: a ray along the axis gives 0, no NaN")
	var t3 := HouseHandles.axis_drag(Vector3(0, 6, 4), Vector3(0, -1, 0), Vector3(0, 0, 1), Vector3(0, 1, 0))
	_near(t3, 0.0, 1e-4, "axis_drag: looking down at a vertical axis foot gives its foot")
	var t4 := HouseHandles.axis_drag(Vector3(1, 2, 5), Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3.UP)
	_near(t4, 2.0, 1e-4, "axis_drag: a ray at a vertical axis reads the height it passes")
	var pd: Variant = HouseHandles.plane_drag(Vector3(0, 4, 0), Vector3(1, -1, 0).normalized(), Vector3(0, 0, 0))
	_ok(pd is Vector2 and absf((pd as Vector2).x - 4.0) < 1e-3, "plane_drag: a 45 degree ray meets the floor 4 m on")
	_ok(HouseHandles.plane_drag(Vector3(0, 4, 0), Vector3(1, 0, 0), Vector3.ZERO) == null, "plane_drag: a level ray never meets it")


func _house() -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	var south := _wall_between(plan, Vector2(4.9, 3.9), Vector2(0, 3.9))
	HousePlan.add_opening(plan, south, 2.45, 0.9, {"type": "door"})
	var east := _wall_between(plan, Vector2(4.9, -3.9), Vector2(4.9, 0))
	if east == "":
		east = _wall_between(plan, Vector2(4.9, -3.9), Vector2(4.9, 3.9))
	HousePlan.add_opening(plan, east, 2.0, 1.2, {"type": "window"})
	return HouseDoc.normalize(doc)


func _test_wall() -> void:
	var doc := _house()
	var plan := HouseDoc.storey(doc, 0)
	var wid := _wall_between(plan, Vector2(0, -3.9), Vector2(0, 3.9))
	_ok(wid != "", "the partition exists")
	var hs := HouseHandles.handles_for({"kind": "wall", "id": wid, "storey": 0}, doc, {}, [])
	_ok(hs.size() == 5, "a wall has two ends, two sides and a top (%d)" % hs.size())
	var len0 := HousePlanEdit.wall_inside_len(plan, wid)
	var ha := HouseHandles.find(hs, "end_a")
	var hb := HouseHandles.find(hs, "end_b")
	var st := _state(doc)
	_ok(HouseHandles.apply(st, hb, 0.5), "pulling an end handle edits")
	_near(HousePlanEdit.wall_inside_len(HouseDoc.storey(doc, 0), wid), len0 + 0.5, 0.001, "the wall's inside length grows by the pull")
	var w: Dictionary = HouseDoc.storey(doc, 0)["walls"][wid]
	var pa := HousePlan.pos(HouseDoc.storey(doc, 0), str(w["a"]))
	var pb := HousePlan.pos(HouseDoc.storey(doc, 0), str(w["b"]))
	_ok(not ha.is_empty() and (pa.distance_to(Vector2(0, -3.9)) < 0.01 or pb.distance_to(Vector2(0, -3.9)) < 0.01), "the other end stays")
	var th0 := float(w["t"])
	var hs2 := HouseHandles.handles_for({"kind": "wall", "id": wid, "storey": 0}, doc, {}, [])
	HouseHandles.apply(st, HouseHandles.find(hs2, "side_p"), 0.04)
	_near(float(HouseDoc.storey(doc, 0)["walls"][wid]["t"]), th0 + 0.08, 0.001, "a side handle thickens by twice the pull")
	var h0 := float(HouseDoc.storey(doc, 0)["walls"][wid]["h"])
	HouseHandles.apply(st, HouseHandles.find(hs2, "top"), 0.3)
	_near(float(HouseDoc.storey(doc, 0)["walls"][wid]["h"]), minf(h0 + 0.3, 6.0), 0.001, "the top handle sets the height")
	# the readout names it
	_ok(HouseHandles.readout(st, HouseHandles.find(hs2, "end_b")).begins_with("Length"), "the readout says what the handle sets")


func _test_opening() -> void:
	var doc := _house()
	var plan := HouseDoc.storey(doc, 0)
	var win := ""
	var door := ""
	for k: String in plan["openings"]:
		if str(plan["openings"][k]["type"]) == "window":
			win = k
		else:
			door = k
	var hs := HouseHandles.handles_for({"kind": "opening", "id": win, "storey": 0}, doc, {}, [])
	_ok(hs.size() == 9, "a window has a middle, two sides, a head, a sill and four corners (%d)" % hs.size())
	_ok(HouseHandles.handles_for({"kind": "opening", "id": door, "storey": 0}, doc, {}, []).size() == 6, "a door has no sill handle and no bottom corners")
	var o: Dictionary = plan["openings"][win]
	var wall: Dictionary = plan["walls"][str(o["wall"])]
	var a := HousePlan.pos(plan, str(wall["a"]))
	var b := HousePlan.pos(plan, str(wall["b"]))
	var d := (b - a).normalized()
	var left0 := float(o["at"]) - float(o["w"]) * 0.5
	var w0 := float(o["w"])
	var st := _state(doc)
	_ok(HouseHandles.apply(st, HouseHandles.find(hs, "right"), 0.2), "the right handle edits")
	var o2: Dictionary = HouseDoc.storey(doc, 0)["openings"][win]
	_near(float(o2["w"]), w0 + 0.2, 0.001, "the window is 0.2 wider")
	_near(float(o2["at"]) - float(o2["w"]) * 0.5, left0, 0.001, "the left jamb stays within a millimetre")
	_ok(absf(d.length() - 1.0) < 1e-6, "(the wall direction is a unit vector)")
	var sill0 := float(o2["sill"])
	var top0 := float(o2["sill"]) + float(o2["h"])
	var hs2 := HouseHandles.handles_for({"kind": "opening", "id": win, "storey": 0}, doc, {}, [])
	HouseHandles.apply(st, HouseHandles.find(hs2, "bottom"), 0.15)
	var o3: Dictionary = HouseDoc.storey(doc, 0)["openings"][win]
	_ok(float(o3["sill"]) < sill0, "pulling the bottom handle down lowers the sill")
	_near(float(o3["sill"]) + float(o3["h"]), top0, 0.002, "the head stays when the sill moves")
	var h0 := float(o3["h"])
	HouseHandles.apply(st, HouseHandles.find(hs2, "top"), 0.1)
	_ok(float(HouseDoc.storey(doc, 0)["openings"][win]["h"]) > h0, "the head handle raises the head")
	# the middle moves it in the wall's plane, the corners size it
	var hs3 := HouseHandles.handles_for({"kind": "opening", "id": win, "storey": 0}, doc, {}, [])
	var mv := HouseHandles.find(hs3, "move")
	_ok(str(mv.get("mode", "")) == "face", "the middle is a face handle")
	var o4: Dictionary = (HouseDoc.storey(doc, 0)["openings"][win] as Dictionary).duplicate()
	_ok(HouseHandles.apply(st, mv, Vector2(-0.3, 0.2)), "the middle handle edits")
	var o5: Dictionary = (HouseDoc.storey(doc, 0)["openings"][win] as Dictionary).duplicate()
	_near(float(o5["at"]), float(o4["at"]) - 0.3, 0.001, "0.3 m along the wall")
	_near(float(o5["sill"]), float(o4["sill"]) + 0.2, 0.001, "and 0.2 m up")
	_near(float(o5["w"]), float(o4["w"]), 1e-6, "its width is kept")
	_near(float(o5["h"]), float(o4["h"]), 1e-6, "and its height")
	var hs4 := HouseHandles.handles_for({"kind": "opening", "id": win, "storey": 0}, doc, {}, [])
	_ok(HouseHandles.apply(st, HouseHandles.find(hs4, "c_rb"), Vector2(0.2, -0.1)), "a corner handle edits")
	var o6: Dictionary = (HouseDoc.storey(doc, 0)["openings"][win] as Dictionary).duplicate()
	_near(float(o6["w"]), float(o5["w"]) + 0.2, 0.001, "the bottom right corner out and down: 0.2 wider")
	_near(float(o6["at"]) - float(o6["w"]) * 0.5, float(o5["at"]) - float(o5["w"]) * 0.5, 0.001, "the left jamb stays")
	_near(float(o6["sill"]), float(o5["sill"]) - 0.1, 0.001, "the sill 0.1 lower")
	_near(float(o6["sill"]) + float(o6["h"]), float(o5["sill"]) + float(o5["h"]), 0.001, "the head stays")
	var dr0: Dictionary = (HouseDoc.storey(doc, 0)["openings"][door] as Dictionary).duplicate()
	var hd := HouseHandles.handles_for({"kind": "opening", "id": door, "storey": 0}, doc, {}, [])
	HouseHandles.apply(st, HouseHandles.find(hd, "move"), Vector2(0.25, 0.4))
	var dr1: Dictionary = HouseDoc.storey(doc, 0)["openings"][door]
	_near(float(dr1["sill"]), float(dr0["sill"]), 1e-6, "a door slides along its wall and stays on the floor")
	# the drag itself: a ray straight at the wall's plane
	var fa: Vector3 = mv["at"]
	var fu: Vector3 = mv["u"]
	var fn := fu.cross(Vector3.UP)
	var hit: Variant = HouseHandles.face_drag(fa + fu * 0.4 + Vector3.UP * 0.3 + fn * 5.0, -fn, fa, fu)
	_ok(hit is Vector2 and (hit as Vector2).distance_to(Vector2(0.4, 0.3)) < 1e-4, "a ray 0.4 along and 0.3 up reads as that in the wall's plane")
	_ok(HouseHandles.face_drag(fa + fn * 5.0, fu, fa, fu) == null, "a ray along the wall has no answer")


func _test_outdoor() -> void:
	var doc := _house()
	var id := HouseOutdoor.add(doc, "deck", PackedVector2Array([Vector2(5.4, -2.0), Vector2(8.4, -2.0), Vector2(8.4, 2.0), Vector2(5.4, 2.0)]), {"top_m": 0.2})
	var hs := HouseHandles.handles_for({"kind": "outdoor", "id": id, "storey": 0}, doc, {"foundation": "slab"}, [])
	_ok(hs.size() == 9, "a four-corner deck has 4 corners, 4 sides and a top (%d)" % hs.size())
	var st := _state(doc, {"foundation": "slab"})
	var c := HouseHandles.find(hs, "v1")
	_ok(str(c["mode"]) == "plane", "a corner is a plane handle")
	_ok(HouseHandles.apply(st, c, Vector2(0.5, 0.0)), "pulling a corner edits")
	var poly := HouseOutdoor.poly_of(HouseOutdoor.find(doc, id))
	_near(poly[1].x, 8.9, 0.001, "the corner moved 0.5 m")
	var hs2 := HouseHandles.handles_for({"kind": "outdoor", "id": id, "storey": 0}, doc, {"foundation": "slab"}, [])
	var area0 := absf(_area(HouseOutdoor.poly_of(HouseOutdoor.find(doc, id))))
	HouseHandles.apply(st, HouseHandles.find(hs2, "e1"), 0.5)
	_ok(absf(_area(HouseOutdoor.poly_of(HouseOutdoor.find(doc, id)))) > area0, "a side handle pulls the edge outward")
	var t0 := float(HouseOutdoor.find(doc, id)["top_m"])
	HouseHandles.apply(st, HouseHandles.find(hs2, "top"), 0.1)
	_ok(float(HouseOutdoor.find(doc, id)["top_m"]) > t0, "the top handle raises the deck")


func _area(p: PackedVector2Array) -> float:
	var s := 0.0
	for i in p.size():
		var q := p[(i + 1) % p.size()]
		s += p[i].x * q.y - q.x * p[i].y
	return s * 0.5


func _test_roof() -> void:
	var doc := _house()
	var pieces := HouseRoofEdit.add_piece([], Rect2(-5.2, -4.2, 10.4, 8.4), {"kind": "main", "pitch": 30.0})
	var pid := str((pieces[0] as Dictionary)["id"])
	var hs := HouseHandles.roof_handles_of(doc, pieces, pid)
	_ok(hs.size() == 5, "a roof piece has 2 ridge ends, a height and 2 eave handles (%d)" % hs.size())
	var rh0 := HouseRoofEdit.ridge_height(HouseRoofEdit.get_piece(pieces, pid), HouseRoofEdit.eaves_for(doc))
	var st := _state(doc, {}, pieces)
	_ok(HouseHandles.apply(st, HouseHandles.find(hs, "ridge_h"), 0.5), "the ridge-height handle edits")
	var pc2 := HouseRoofEdit.get_piece(st["pieces"], pid)
	var rh1 := HouseRoofEdit.ridge_height(pc2, HouseRoofEdit.eaves_for(doc))
	_near(rh1 - rh0, 0.5, 0.06, "the ridge is half a metre higher")
	_ok(float(pc2["pitch"][0]) > 30.0, "the pitch grew")
	_ok(HouseHandles.readout(st, HouseHandles.find(hs, "ridge_h")).begins_with("Ridge"), "the readout gives the ridge and pitch")
	var e0 := HouseRoofEdit.eave_line(HouseRoofEdit.get_piece(pieces, pid), "l")
	var st2 := _state(doc, {}, pieces)
	HouseHandles.apply(st2, HouseHandles.find(hs, "eave_l"), 0.4)
	var e1 := HouseRoofEdit.eave_line(HouseRoofEdit.get_piece(st2["pieces"], pid), "l")
	_ok(((e1[0] as Vector2) - (e0[0] as Vector2)).length() > 0.2, "an eave handle moves that eave")
	var a0 := Vector2(float(HouseRoofEdit.get_piece(pieces, pid)["b"][0]), float(HouseRoofEdit.get_piece(pieces, pid)["b"][1]))
	var st3 := _state(doc, {}, pieces)
	HouseHandles.apply(st3, HouseHandles.find(hs, "ridge_b"), 0.5)
	var pb := HouseRoofEdit.get_piece(st3["pieces"], pid)
	_ok(Vector2(float(pb["b"][0]), float(pb["b"][1])).distance_to(a0) > 0.1, "a ridge end handle moves the ridge end")


func _test_furniture() -> void:
	var doc := _house()
	var items := [
		{"uid": "t1", "id": "t1", "kind": "fixture", "catalog": "table", "storey": 0, "centre": Vector2(1.0, 1.0),
			"size": Vector2(1.2, 0.8), "yaw": 0.0, "wall": false},
		{"uid": "f1", "id": "f1", "kind": "fixture", "catalog": "chair", "storey": 0, "centre": Vector2(2.0, 1.0),
			"size": Vector2(0.44, 0.44), "yaw": 0.0, "wall": false},
		{"uid": "z1", "id": "z1", "kind": "fixture", "catalog": "fridge", "storey": 0, "centre": Vector2(3.0, 1.0),
			"size": Vector2(0.7, 0.7), "height": 1.8, "yaw": 0.0, "wall": false},
		{"uid": "b1", "id": "b1", "kind": "module", "module": "hf_bed", "furniture_kind": "bed", "storey": 0,
			"centre": Vector2(4.0, 3.0), "size": Vector2(1.52, 2.03), "height": 0.55, "yaw": 0.0, "wall": false}]
	_ok(HouseHandles.handles_for({"kind": "furn", "id": "f1", "storey": 0}, doc, {}, items).is_empty(), "a chair has no size handles")
	var fz := HouseHandles.handles_for({"kind": "furn", "id": "z1", "storey": 0}, doc, {}, items)
	_ok(fz.size() == 9, "a fridge has sides, corners and a top (%d)" % fz.size())
	var bh := HouseHandles.handles_for({"kind": "furn", "id": "b1", "storey": 0}, doc, {}, items)
	_ok(bh.size() == 9, "a bed has sides, corners and a top (%d)" % bh.size())
	var sth := {"doc": doc, "items": items.duplicate(true)}
	var top := HouseHandles.find(bh, "h_p")
	_ok(HouseHandles.apply(sth, top, 0.1) and is_equal_approx(float(sth["furn"]["height"]), 0.65), "the top handle raises the bed")
	var st2 := {"doc": doc, "items": items.duplicate(true)}
	_ok(HouseHandles.apply(st2, HouseHandles.find(bh, "w_p"), 5.0) and is_equal_approx((st2["furn"]["size"] as Vector2).x, 2.10),
		"a bed widens only to a king's")
	var hs := HouseHandles.handles_for({"kind": "furn", "id": "t1", "storey": 0}, doc, {}, items)
	_ok(hs.size() == 8, "a table has four sides and four corners (%d)" % hs.size())
	var st := _state(doc, {}, [], items)
	_ok(HouseHandles.apply(st, HouseHandles.find(hs, "w_p"), 0.4), "the +x side handle edits")
	var it: Dictionary = items[0]
	_near((it["size"] as Vector2).x, 1.6, 0.001, "the table is 0.4 wider")
	_near((it["centre"] as Vector2).x, 1.2, 0.001, "the far side stays: the centre moved half the pull")
	_ok(st.has("furn") and Vector2(st["furn"]["size"]).is_equal_approx(it["size"]), "state carries what to write back")
	var max_w: float = float(SpaceFixtureCatalog.resizable_of("table")["w"][1])
	HouseHandles.apply(st, HouseHandles.find(hs, "w_p"), 10.0)
	_near((it["size"] as Vector2).x, max_w, 0.001, "pulled past the maximum the size clamps")
	HouseHandles.apply(st, HouseHandles.find(hs, "c_pp"), Vector2(0.0, 0.2))
	_near((it["size"] as Vector2).y, 1.0, 0.001, "a corner pulls both sides: depth +0.2")
	var st4 := _state(doc, {}, [], items)
	_ok(not HouseHandles.apply(st4, HouseHandles.find(HouseHandles.handles_for({"kind": "furn", "id": "t1", "storey": 0}, doc, {}, items), "w_n"), 0.0), "no pull, no edit")
