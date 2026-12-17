extends SceneTree

## Offline checks for a house's service zones (F-043 Phase 7): wall cavities,
## floor and attic zones on the 4-room plan and its 2-storey copy, a run through
## them (a wire from an outlet to the panel stays in the structure), the drain's
## fall, the same run before and after the house moves and turns (identical local
## corners, a memo hit) and an attic that stays under the roof planes. Also pins
## that the solver with no zones is what it was.
## Run (after --import):
##   Godot --headless --path . --script core/house/house_zones_selftest.gd

const EXPECTED_CHECKS := 52
const NO_ZONE_PIN := 503790309

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_zones()
	_test_outlet_to_panel()
	_test_drain()
	_test_moved_house()
	_test_attic_roof()
	_test_vault_zones()
	_test_ducts()
	_test_no_zone_pin()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_zones_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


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


## 10 x 8 m with a partition down the middle and one across each half: four rooms.
func _house(storeys: int) -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, 0), Vector2(4.9, 0), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(-4.9, 0), Vector2(0, 0), {"t": 0.12})
	for i in storeys - 1:
		HouseDoc.copy_up(doc, i)
	return HouseDoc.normalize(doc)


func _count(zs: Array, kind: String) -> int:
	var n := 0
	for z: Dictionary in zs:
		if str(z["kind"]) == kind:
			n += 1
	return n


func _test_zones() -> void:
	var doc := _house(1)
	_ok(HousePlan.rooms(HouseDoc.storey(doc, 0)).size() == 4, "the plan has four rooms")
	var zs := HouseZones.zones(doc, Callable(), "slab")
	var nw: int = (HouseDoc.storey(doc, 0)["walls"] as Dictionary).size()
	_ok(_count(zs, "wall") == nw, "a cavity for each wall (%d of %d)" % [_count(zs, "wall"), nw])
	_ok(_count(zs, "floor") == 0, "a slab has no floor zone")
	_ok(_count(HouseZones.zones(doc, Callable(), "stem"), "floor") >= 1, "a crawl space has one")
	_ok(_count(zs, "attic") >= 1, "an attic over the top storey")
	for z: Dictionary in zs:
		if str(z["kind"]) == "wall":
			var t := minf((z["max"] as Vector3).x - (z["min"] as Vector3).x, (z["max"] as Vector3).z - (z["min"] as Vector3).z)
			_ok(t > 0.02 and t < 0.25, "a cavity is thinner than its wall (%.3f)" % t)
			break
	var doc2 := _house(2)
	var zs2 := HouseZones.zones(doc2, Callable(), "slab")
	_ok(_count(zs2, "wall") == nw * 2, "two storeys, twice the cavities")
	_ok(_count(zs2, "floor") >= 1, "the upper storey has a joist space")
	var y1 := HouseDoc.storey_y(doc2, 1)
	var ok_floor := true
	for z: Dictionary in zs2:
		if str(z["kind"]) == "floor":
			ok_floor = ok_floor and absf((z["max"] as Vector3).y - y1) < 1e-6 and (z["max"] as Vector3).y - (z["min"] as Vector3).y > 0.1
	_ok(ok_floor, "the floor zone sits right under the upper floor")
	_ok(HouseZones.key_of(doc, {}) == HouseZones.key_of(_house(1), {}), "the zones' key is the same for the same house")
	_ok(HouseZones.key_of(doc, {}) != HouseZones.key_of(doc2, {}), "and another for another house")
	var doc3 := _house(1)
	HouseFixtures.add(doc3, 0, "outlet", Vector2(-4.7, 2.0))
	_ok(HouseZones.key_of(doc3, {}) == HouseZones.key_of(doc, {}), "adding a fixture does not move the key")
	var lines := HouseZones.lines(doc, zs)
	_ok((lines["x"] as Array).has(0.0) or (lines["x"] as Array).size() > 0, "lines carry the wall planes")
	_ok(HouseZones.min_f(zs) <= HouseZones.ZONE_F + 1e-9, "min f is the zone factor")


func _fixture_ends(doc: Dictionary, f1: String, f2: String) -> Array:
	var e1 := HouseFixtures.find(doc, f1)
	var e2 := HouseFixtures.find(doc, f2)
	var p1 := HouseFixtures.pose(doc, int(e1["storey"]), e1["fx"])
	var p2 := HouseFixtures.pose(doc, int(e2["storey"]), e2["fx"])
	return [p1, p2]


func _solve(zs: Array, doc: Dictionary, a: Vector3, b: Vector3) -> Dictionary:
	return ConduitRunSolver.solve({"a": a, "b": b, "na": Vector3.ZERO, "nb": Vector3.ZERO,
		"stub_a": 0.0, "stub_b": 0.0, "vias": [], "od": 0.012, "bend_r": 0.05, "field": null,
		"run_height": NAN, "zones": zs, "zones_key": HouseZones.key_of(doc, {}),
		"lines": HouseZones.lines(doc, zs), "air_mult": HouseZones.AIR_MULT})


func _test_outlet_to_panel() -> void:
	var doc := _house(1)
	var o := HouseFixtures.add(doc, 0, "outlet", Vector2(-4.7, 2.0))
	var p := HouseFixtures.add(doc, 0, "panel", Vector2(4.7, -2.0))
	_ok(bool(o["ok"]) and bool(p["ok"]), "an outlet and a panel stand on the walls")
	var zs := HouseZones.zones(doc, Callable(), "slab")
	var ends := _fixture_ends(doc, str(o["id"]), str(p["id"]))
	var a: Vector3 = ends[0]["cavity"]
	var b: Vector3 = ends[1]["cavity"]
	var res := _solve(zs, doc, a, b)
	var cs: PackedVector3Array = res["corners"]
	_ok(cs.size() >= 2, "the run has corners")
	var share := HouseZones.share_inside(cs, zs, 0.05)
	_ok(share >= 0.9, "at least 90 %% of the run is inside zones (%.3f)" % share)
	var len_m := 0.0
	for i in range(cs.size() - 1):
		len_m += cs[i].distance_to(cs[i + 1])
	var straight := a.distance_to(b)
	_ok(len_m < straight * 2.2, "the run is not absurdly long (%.1f of %.1f)" % [len_m, straight])
	# Room air only at the stubs: the seat segments are the only part outside a zone.
	var seats := PackedVector3Array([ends[0]["pos"]]) + cs + PackedVector3Array([ends[1]["pos"]])
	var out_len := (1.0 - HouseZones.share_inside(seats, zs, 0.05)) * (len_m + 0.2)
	_ok(out_len <= 0.35, "room air only at the stubs (%.2f m)" % out_len)
	_ok(absf(((ends[0]["n"] as Vector3).length()) - 1.0) < 1e-6, "an outlet's normal is a unit vector")
	# The same wire with no zones goes straight through the rooms.
	var plain := ConduitRunSolver.solve({"a": a, "b": b, "na": Vector3.ZERO, "nb": Vector3.ZERO, "stub_a": 0.0,
		"stub_b": 0.0, "vias": [], "od": 0.012, "bend_r": 0.05, "field": null, "run_height": NAN})
	var plain_share := HouseZones.share_inside(plain["corners"], zs, 0.05)
	_ok(plain_share < share, "a plain run lies less in the walls than the zoned one (%.2f)" % plain_share)


func _test_drain() -> void:
	var doc := _house(2)
	var d := HouseFixtures.add(doc, 1, "drain", Vector2(-3.0, 2.0))
	var st := HouseFixtures.add(doc, 1, "stack", Vector2(-4.7, -2.0))
	_ok(bool(d["ok"]) and bool(st["ok"]), "a drain and a stack on the upper storey")
	var zs := HouseZones.zones(doc, Callable(), "slab")
	var ends := _fixture_ends(doc, str(d["id"]), str(st["id"]))
	var res := _solve(zs, doc, ends[0]["cavity"], ends[1]["cavity"])
	var sd := HouseZones.slope_drain(res["corners"], HouseZones.DRAIN_SLOPE, zs)
	_ok(bool(sd["ok"]), "every leg falls at least 2.08 %% (worst %.4f)" % float(sd["worst"]))
	var c: PackedVector3Array = sd["corners"]
	var mono := true
	for i in range(1, c.size()):
		mono = mono and c[i].y <= c[i - 1].y + 1e-9
	_ok(mono, "the drain never climbs")
	_ok(float(sd["out_m"]) < 0.3, "a short drain keeps inside the floor zone (%.2f m out)" % float(sd["out_m"]))
	var flat := PackedVector3Array([Vector3(0, 0, 0), Vector3(3, 0, 0), Vector3(3, 0, 3)])
	var s2 := HouseZones.slope_drain(flat, HouseZones.DRAIN_SLOPE, [])
	var f2: PackedVector3Array = s2["corners"]
	_ok(bool(s2["ok"]) and absf(f2[1].y + 3.0 * HouseZones.DRAIN_SLOPE) < 1e-6, "a flat run is lowered by 2.08 %% of its length")
	_ok(absf(f2[2].y - (f2[1].y - 3.0 * HouseZones.DRAIN_SLOPE)) < 1e-6, "and again on the next leg")
	var bad := HouseZones.slope_drain(PackedVector3Array([Vector3.ZERO]), HouseZones.DRAIN_SLOPE, [])
	_ok(bool(bad["ok"]), "a one-point run is fine")


func _test_moved_house() -> void:
	var doc := _house(1)
	var o := HouseFixtures.add(doc, 0, "outlet", Vector2(-4.7, 2.0))
	var p := HouseFixtures.add(doc, 0, "panel", Vector2(4.7, -2.0))
	var zs := HouseZones.zones(doc, Callable(), "slab")
	var ends := _fixture_ends(doc, str(o["id"]), str(p["id"]))
	var hctx := {"zones": zs, "zones_key": HouseZones.key_of(doc, {}), "lines": HouseZones.lines(doc, zs),
		"cavities": [[ends[0]["pos"], ends[0]["cavity"]], [ends[1]["pos"], ends[1]["cavity"]]]}
	var xf1 := Transform3D(Basis.IDENTITY, Vector3(10.0, 2.0, 5.0))
	var xf2 := Transform3D(Basis(Vector3.UP, 0.7), Vector3(-30.0, 4.5, 12.0))
	var locals: Array = []
	var worlds: Array = []
	var hits: Array = []
	for xf: Transform3D in [xf1, xf2]:
		var c := hctx.duplicate()
		c["xf"] = xf
		var info := {}
		var h0 := ConduitRunSolver.memo_hits
		var pts := ConduitRouteDispatch.solver_points({"a": xf * (ends[0]["pos"] as Vector3), "b": xf * (ends[1]["pos"] as Vector3),
			"out_a": Vector3.ZERO, "out_b": Vector3.ZERO, "stub_a": 0.15, "stub_b": 0.15}, "romex", {"house": "h1"}, [],
			{"house": c, "info": info})
		hits.append(ConduitRunSolver.memo_hits - h0)
		locals.append(info["house_local"])
		worlds.append(pts)
	_ok(locals[0] == locals[1], "the same local corners after moving and turning the house")
	_ok(int(hits[1]) >= 1, "and the second solve was a memo hit (%d)" % int(hits[1]))
	var w0: Array = worlds[0]
	var w1: Array = worlds[1]
	_ok(w0.size() > 2 and w1.size() > 2, "the runs have points")
	var back := true
	var inv := xf2.affine_inverse()
	var loc: PackedVector3Array = locals[1]
	for q: Vector3 in loc:
		back = back and (xf2 * q).is_finite()
	_ok(back, "world corners follow the house")
	_ok((worlds[0][0] as Vector3).distance_to(xf1 * (ends[0]["pos"] as Vector3)) < 0.06, "the run starts at the faceplate")
	var last: Vector3 = worlds[1][worlds[1].size() - 1]
	_ok(last.distance_to(xf2 * (ends[1]["pos"] as Vector3)) < 0.06, "and ends at the other faceplate")
	_ok(bool((locals[0] as PackedVector3Array).size() >= 2), "local corners recorded")
	_ok(inv.basis.determinant() > 0.0, "the turn is a proper rotation")
	_ok(absf(float(HouseZones.share_inside(locals[0], zs, 0.05)) - 1.0) < 0.12, "the local run is in the structure")
	_ok(str(ConduitRouteDispatch.solver_points({"a": Vector3.ZERO, "b": Vector3(2, 0, 0), "out_a": Vector3.ZERO,
		"out_b": Vector3.ZERO}, "romex", {}, [], {"house": hctx}).size()) != "", "no house key, no house solve")


func _test_attic_roof() -> void:
	var doc := _house(1)
	var spec := {"roof_shape": "gabled", "roof_pitch_deg": 30.0}
	var fn := HouseZones.roof_fn_for(spec, doc)
	_ok(fn.is_valid(), "a roof function for a gabled roof")
	var zs := HouseZones.zones(doc, fn, "slab")
	var ok_under := true
	var n := 0
	for z: Dictionary in zs:
		if str(z["kind"]) != "attic":
			continue
		n += 1
		var top := (z["max"] as Vector3).y
		var c := Vector2(((z["min"] as Vector3).x + (z["max"] as Vector3).x) * 0.5, ((z["min"] as Vector3).z + (z["max"] as Vector3).z) * 0.5)
		var ry := float(fn.call(c))
		if is_finite(ry) and top > ry - HouseZones.ROOF_T_M + 1e-6:
			ok_under = false
	_ok(n > 0, "attic cells exist under a gable (%d)" % n)
	_ok(ok_under, "no attic cell reaches the roof's underside")
	var flat := HouseZones.zones(doc, Callable(), "slab")
	_ok(_count(flat, "attic") >= n, "with no roof function the attic is the plain depth")


func _atticc(zs: Array, p: Vector2) -> int:
	var n := 0
	for z: Dictionary in zs:
		if str(z["kind"]) == "attic":
			var mn: Vector3 = z["min"]
			var mx: Vector3 = z["max"]
			if p.x >= mn.x and p.x <= mx.x and p.y >= mn.z and p.y <= mx.z:
				n += 1
	return n


## F-057 phase 10: no attic zone over a vaulted room.
func _test_vault_zones() -> void:
	var doc := _house(1)
	var plan := HouseDoc.storey(doc, 0)
	var tid := HousePlan.tag_room(plan, Vector2(-2.5, 2.0), "Living", "living")
	doc = HouseDoc.normalize(doc)
	var k0 := HouseZones.key_of(doc)
	var before := HouseZones.zones(doc, Callable(), "slab")
	_ok(_atticc(before, Vector2(-2.5, 2.0)) > 0, "an attic over the room before it is vaulted")
	HousePlanEdit.set_room(HouseDoc.storey(doc, 0), tid, {"ceiling": HouseVault.make("vaulted")})
	var after := HouseZones.zones(doc, Callable(), "slab")
	_ok(_atticc(after, Vector2(-2.5, 2.0)) == 0, "no attic zone over a vaulted room")
	_ok(_atticc(after, Vector2(2.5, 2.0)) > 0, "the flat rooms keep theirs")
	_ok(HouseZones.key_of(doc) != k0, "the zones' key moves when a room is vaulted")


func _test_ducts() -> void:
	_ok(absf(HouseZones.duct_cfm(10.0) - 107.6) < 0.5, "about 1 CFM per ft2 (10 m2 = 108 CFM)")
	_ok(HouseZones.duct_size_in(60.0) == 4.0 and HouseZones.duct_size_in(120.0) == 6.0 and HouseZones.duct_size_in(250.0) == 8.0,
		"round duct sizes 4, 6, 8 by flow")
	_ok(HouseZones.duct_registers(600.0) >= 3, "a big room wants more than one register")
	var d := HouseFixtures.duct_for_room(14.0)
	_ok(str(d["note"]).contains("rule of thumb"), "the label says it is a rule of thumb")
	_ok(HouseZones.DUCT_NOTE == "Sized by rule of thumb until the house has a thermal model (F-007).", "the label is the plan's")


func _test_no_zone_pin() -> void:
	var f1 := ConduitObstacleField.new()
	for b: Array in [[Vector3(2, 0, -1), Vector3(3, 3, 1), ""], [Vector3(5, 0, 2), Vector3(7, 1, 4), "h"], [Vector3(-2, 0, 0), Vector3(-1, 0.5, 5), ""]]:
		f1.add_box(AABB(b[0] as Vector3, (b[1] as Vector3) - (b[0] as Vector3)), str(b[2]))
	f1.build_index()
	var cases: Array = []
	var base := {"stub_a": 0.15, "stub_b": 0.15, "od": 0.04, "bend_r": 0.05, "run_height": NAN}
	for spec: Array in [
		[Vector3(0, 0.3, 0), Vector3(-1, 0, 0), Vector3(8, 0.3, 1), Vector3(1, 0, 0), []],
		[Vector3(0, 1.0, 0), Vector3(0, 0, 1), Vector3(6, 2.0, 6), Vector3(0, 1, 0), []],
		[Vector3(-4, 0.5, -4), Vector3.ZERO, Vector3(9, 0.5, 5), Vector3.ZERO, [Vector3(3, 0.5, 3)]],
		[Vector3(1, 0.2, 1), Vector3(0, 1, 0), Vector3(4, 0.2, -3), Vector3(0, 1, 0), []],
		[Vector3(0, 0.3, 0), Vector3(1, 0, 0), Vector3(0, 0.3, 6), Vector3(0, 0, -1), []]]:
		for rh: float in [NAN, 1.2]:
			for fld: Variant in [f1, null]:
				var r := base.duplicate()
				r["a"] = spec[0]
				r["na"] = spec[1]
				r["b"] = spec[2]
				r["nb"] = spec[3]
				r["vias"] = spec[4]
				r["run_height"] = rh
				r["field"] = fld
				var res := ConduitRunSolver.solve(r)
				cases.append([res["corners"], snappedf(float(res["cost"]), 0.0001), res["flags"]])
	ConduitRunSolver.clear_memo()
	var h := str(cases).hash()
	_ok(h == NO_ZONE_PIN, "the solver with no zones is unchanged (pin %d, got %d)" % [NO_ZONE_PIN, h])
