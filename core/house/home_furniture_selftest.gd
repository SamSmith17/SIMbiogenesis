extends SceneTree

## Offline checks for HomeFurniture + HomeFurnitureBuilder: every kind builds at
## its default, smallest and largest size inside its own box, wound to its
## normals, standing on the floor; seat spots sit on the piece; sizes clamp;
## the house module rows and the resize ranges agree.
##   Godot --headless --path . --script core/house/home_furniture_selftest.gd

const EXPECTED_CHECKS := 672  ## a runtime error aborts a test function while PASS prints

var _n := 0
var _fail := 0


func _ok(c: bool, what: String) -> void:
	_n += 1
	if not c:
		_fail += 1
		print("FAIL ", what)


func _initialize() -> void:
	_test_kinds()
	_test_cabinets()
	_test_clamp_and_resolve()
	_test_places()
	_test_module_rows()
	_test_spots()
	_ok(_n + 1 == EXPECTED_CHECKS, "ran %d of %d checks" % [_n + 1, EXPECTED_CHECKS])
	print("home_furniture_selftest: %d checks, %d failed" % [_n, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(0 if _fail == 0 else 1)


func _bounds(m: HouseMesh) -> AABB:
	var first := true
	var bb := AABB()
	for surf in HomeFurnitureBuilder.SURFACES + HomeFurnitureBuilder.GLASSY:
		for t in m.triangles(str(surf)):
			for p in t:
				if first:
					bb = AABB(p, Vector3.ZERO)
					first = false
				else:
					bb = bb.expand(p)
	return bb


func _test_kinds() -> void:
	for kind in HomeFurniture.kinds():
		var r := HomeFurniture.row(str(kind))
		for which in ["size", "min", "max"]:
			var a: Array = r[which]
			var spec := HomeFurniture.resolve({"kind": kind, "size": a})
			var sz := HomeFurniture.size_of(spec)
			var m := HouseMesh.new()
			HomeFurnitureBuilder.emit(m, spec)
			_ok(m.triangle_count() > 0, "%s %s draws something" % [kind, which])
			var wound := true
			for surf in HomeFurnitureBuilder.SURFACES + HomeFurnitureBuilder.GLASSY:
				if not m.winding_ok(str(surf)):
					wound = false
			_ok(wound, "%s %s every triangle wound to its normal" % [kind, which])
			var bb := _bounds(m)
			_ok(bb.position.y > -0.002, "%s %s nothing under the floor (%.3f)" % [kind, which, bb.position.y])
			# A piece may reach a little past its box (a tap, a blanket's drape, a
			# mirror over a vanity, a bunk ladder) but not by much.
			var slack := 0.12
			_ok(bb.size.x <= sz.x + slack and bb.size.z <= sz.y + slack,
				"%s %s footprint %.2f x %.2f inside %.2f x %.2f" % [kind, which, bb.size.x, bb.size.z, sz.x, sz.y])
			var top_slack := 1.3 if str(r["look"]) in ["vanity", "pedestal", "tv", "bed"] else 0.15
			_ok(bb.end.y <= sz.z + top_slack, "%s %s top %.2f under %.2f" % [kind, which, bb.end.y, sz.z])
		var node := HomeFurnitureBuilder.build_node({"kind": kind})
		_ok(node.get_node_or_null("Mesh") is MeshInstance3D, "%s has a Mesh node" % kind)
		_ok(str(node.get_meta("furniture_kind", "")) == str(kind), "%s meta kind" % kind)
		node.free()


func _test_cabinets() -> void:
	var m := HouseMesh.new()
	HomeFurnitureBuilder.emit(m, HomeFurniture.resolve({"kind": "wall_cabinet"}))
	var bb := _bounds(m)
	_ok(absf(bb.position.y - 1.40) < 0.001 and absf(bb.end.y - 2.20) < 0.001, "a wall cabinet hangs from 1.40 to its height")
	_ok(bb.position.z > -0.166 and bb.end.z < 0.22, "its back is on the wall, its doors at its front")
	var at := Vector2(2.0, 2.0)
	var up := HouseRooms.module_item("up", "hf_wall_cabinet", "x", 0, at, 0.0, false)
	var low := HouseRooms.module_item("low", "hf_base_cabinet", "x", 0, at, 0.0, false)
	var boxes: Array = []
	HousePick3D._item_boxes(boxes, {"storeys": [{}]}, [up, low], 0)
	var hi := HousePick3D.ray(boxes, Vector3(2.0, 1.8, 5.0), Vector3(0, 0, -1))
	var lo := HousePick3D.ray(boxes, Vector3(2.0, 0.5, 5.0), Vector3(0, 0, -1))
	_ok(str(hi.get("id", "")) == "up" and str(lo.get("id", "")) == "low", "the counter under it can still be clicked")
	var poly := HouseRooms.item_poly(at, Vector2(1.0, 0.33), 0.0)
	_ok(not HouseDrop._hits_items(poly, [low], 0, true) and HouseDrop._hits_items(poly, [up], 0, true),
		"a wall cabinet fits over a counter, not over another one")
	_ok(HouseDrop._hits_items(poly, [low], 0) and not HouseDrop._hits_items(poly, [up], 0), "a floor piece fits under it")
	# a room's counter with cupboard doors stays inside the plain one's box, give or take a handle
	for cat in ["counter_prep", "sink", "stove"]:
		var ab: Array = []
		for st in ["", "cabinet"]:
			var n := SpaceRoomBuilder.build_node({"type": "kitchen", "shell": "host",
				"fixtures": [{"id": "f", "catalog": cat, "x": 0.0, "z": 0.0, "params": {"style": st}}]})
			ab.append((n.get_child(0) as MeshInstance3D).mesh.get_aabb())
			n.free()
		_ok((ab[0] as AABB).grow(0.05).encloses(ab[1]) and (ab[1] as AABB).grow(0.05).encloses(ab[0]), "%s with doors is the same size" % cat)


func _test_clamp_and_resolve() -> void:
	var s := HomeFurniture.resolve({"kind": "bed", "size": [9.0, 0.1, 0.4]})
	var sz := HomeFurniture.size_of(s)
	_ok(is_equal_approx(sz.x, 2.10) and is_equal_approx(sz.y, 1.80), "a bed clamps to its range")
	_ok(str(HomeFurniture.resolve({"kind": "nonsense"})["kind"]) == "sofa", "an unknown kind is a sofa")
	var c := HomeFurniture.resolve({"kind": "sofa", "color": [2.0, -1.0, 0.5]})
	_ok(float(c["color"][0]) == 1.0 and float(c["color"][1]) == 0.0, "colour clamped")
	_ok(HomeFurniture.ranges("rug").has("w") and not HomeFurniture.ranges("rug").has("h"), "a rug keeps its thickness")
	_ok(HomeFurniture.preset_of("bed", Vector3(1.93, 2.03, 0.55)) == "King", "a king is a king")
	_ok(HomeFurniture.preset_of("bed", Vector3(1.7, 2.03, 0.55)) == "", "an odd size is no preset")


func _test_places() -> void:
	_ok(HomeFurniture.places({"kind": "bed", "size": [0.97, 1.91, 0.5]}) == 1, "a twin sleeps one")
	_ok(HomeFurniture.places({"kind": "bed", "size": [1.52, 2.03, 0.5]}) == 2, "a queen sleeps two")
	_ok(HomeFurniture.places({"kind": "bunk_bed"}) == 2, "a bunk sleeps two")
	_ok(HomeFurniture.places({"kind": "sofa", "size": [2.0, 0.9, 0.85]}) == 2, "a 2 m sofa seats two")
	_ok(HomeFurniture.places({"kind": "sofa", "size": [3.2, 0.9, 0.85]}) == 4, "a 3.2 m sofa seats four")
	_ok(HomeFurniture.places({"kind": "toilet"}) == 1, "a toilet is one place")
	_ok(HomeFurniture.places({"kind": "desk"}) == 0, "a desk is not a place")


func _test_module_rows() -> void:
	for kind in HomeFurniture.kinds():
		var mid := HomeFurniture.module_id(str(kind))
		var row := HouseModuleCatalog.row(mid)
		_ok(not row.is_empty(), "%s is a house module" % mid)
		_ok(str(row.get("model_id", "")) == HomeFurniture.MODEL_ID, "%s model id" % mid)
		var ex := HouseModuleCatalog.record_extra(mid)
		_ok(ex.get(HomeFurniture.KEY) is Dictionary and str(ex[HomeFurniture.KEY]["kind"]) == str(kind), "%s record keys" % mid)
		var it := HouseRooms.module_item("p1", mid, "x", 0, Vector2.ZERO, 0.0, false, Vector3(1.0, 0.8, 0.6))
		_ok((it["size"] as Vector2).is_equal_approx(Vector2(1.0, 0.8)) and is_equal_approx(float(it["height"]), 0.6),
			"%s item carries its own size" % mid)
		_ok(HouseHandles.item_ranges(it).hash() == HomeFurniture.ranges(str(kind)).hash(), "%s handle ranges" % mid)
	_ok(HouseModuleCatalog.ids().has("hf_toilet"), "ids lists the furniture")
	var n_all := HouseModuleCatalog.all_rows().size()
	_ok(n_all >= HouseModuleCatalog.ROWS.size() + HomeFurniture.ROWS.size(), "all_rows has every piece")
	var m := ModelCatalog.instantiate(HomeFurniture.MODEL_ID, {HomeFurniture.KEY: {"kind": "toilet"}})
	_ok(m != null and str(m.get_meta("furniture_kind", "")) == "toilet", "ModelCatalog builds a toilet")
	if m != null:
		m.free()
	_ok(PackedSpec.DYNAMIC_MODELS.has(HomeFurniture.MODEL_ID), "packing knows home furniture")
	# A fixture appliance resizes, its height too.
	var spec := SpaceDesign.normalize({"type": "kitchen", "fixtures": [{"id": "f1", "catalog": "fridge", "x": 0.0, "z": 0.0}]})
	spec = SpaceDesign.set_item_size(spec, "f1", Vector3(0.9, 0.7, 2.0))
	var got := SpaceFixtureCatalog.size_for(SpaceDesign.item_by_id(spec, "f1"))
	_ok(is_equal_approx(got.x, 0.9) and is_equal_approx(got.z, 2.0), "a fridge resizes, height included")
	spec = SpaceDesign.set_item_size(spec, "f1", Vector2(0.6, 0.7))
	got = SpaceFixtureCatalog.size_for(SpaceDesign.item_by_id(spec, "f1"))
	_ok(is_equal_approx(got.x, 0.6) and is_equal_approx(got.z, 2.0), "a width-only edit keeps the height")


func _test_spots() -> void:
	var bed := HomeFurnitureBuilder.build_node({"kind": "bed", "size": [1.52, 2.03, 0.55]})
	var spots: Array = bed.get_meta("seat_spots", [])
	_ok(spots.size() == 2, "a queen bed has two places to lie")
	var all_lie := true
	for sp in spots:
		var p: Vector3 = sp["pos"]
		if str(sp["kind"]) != NpcSeatPose.KIND_LIE or absf(p.y - 0.55) > 0.01 or absf(p.x) > 0.76:
			all_lie = false
	_ok(all_lie, "bed spots lie on the mattress")
	bed.free()
	var t := HomeFurnitureBuilder.build_node({"kind": "toilet"})
	var ts: Array = t.get_meta("seat_spots", [])
	_ok(ts.size() == 1 and str(ts[0]["kind"]) == NpcSeatPose.KIND_TOILET and float((ts[0]["pos"] as Vector3).y) > 0.3,
		"a toilet has one seat at seat height")
	t.free()
	var sofa := HomeFurnitureBuilder.build_node({"kind": "sofa", "size": [3.2, 0.9, 0.85]})
	_ok((sofa.get_meta("seat_spots", []) as Array).size() == 4, "a long sofa has four seats")
	sofa.free()
	var sh := HomeFurnitureBuilder.build_node({"kind": "shower"})
	_ok(sh.get_node_or_null("Glass") is MeshInstance3D, "a shower has glass")
	_ok(bool((sh.get_node("Glass") as Node).get_meta("skip_prop_collision", false)), "glass takes no collision")
	sh.free()
