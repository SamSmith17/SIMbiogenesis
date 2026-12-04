extends SceneTree

## Site blueprints (F-041 P15), offline: the preset list, the design made
## ready to add (opening parts dropped, prefixed, keeps), the build order,
## categories, the footprint, the world records, the prefixed graph build next
## to a world's own, and the moved layout helpers pinned to their old values.
##   Godot --headless --path . --script core/blueprints/blueprints_selftest.gd

const Builder := preload("res://core/simkit/simkit_builder.gd")
const EXPECTED_CHECKS := 81

var _pass := 0
var _fail := 0


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL: ", what)


func _initialize() -> void:
	_test_presets()
	_test_design_for_add()
	_test_order_and_categories()
	_test_footprint()
	_test_records()
	_test_moved_helpers()
	_test_prefixed_build()
	_test_layout_generators()
	_test_layout_on_v12()
	_test_turn()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL: ran %d checks, expected %d" % [total, EXPECTED_CHECKS])
	print("blueprints_selftest: %d passed, %d failed — %s" % [_pass, _fail, "PASS" if _fail == 0 else "FAIL"])
	quit(0 if _fail == 0 else 1)


func _test_presets() -> void:
	var ps := SiteBlueprint.presets()
	_ok(ps.size() >= 1, "at least one preset")
	var p := SiteBlueprint.preset("closed_loop_v12")
	_ok(str(p.get("design", "")) == "bombay_ten_v12", "v12 names its design file")
	_ok(SiteBlueprint.preset("nope").is_empty(), "unknown preset is empty")
	var d := SiteBlueprint.load_preset_design("closed_loop_v12")
	_ok(not d.is_empty() and (d.get("nodes", []) as Array).size() > 30, "v12 design loads with its nodes")
	_ok((d.get("world", {}) as Dictionary).has("twins"), "v12 has a world block")


func _test_design_for_add() -> void:
	var d := SiteBlueprint.load_preset_design("closed_loop_v12")
	var a := SiteBlueprint.design_for_add(d, "bp1_", Vector2(40, -20))
	var w: Dictionary = a["world"]
	var opening_left := false
	for k in SiteBlueprint.OPENING_KEYS:
		if w.has(k):
			opening_left = true
	_ok(not opening_left, "vehicles, gate, container, player dropped")
	_ok(not w.has("skip_area_spaces"), "sleep and kitchen areas are tagged when added")
	_ok(str(a["_id_prefix"]) == "bp1_", "prefix set")
	_ok(bool(a["_keep_environment"]) and bool(a["_keep_date"]) and bool(a["_keep_ledger"]), "keeps the world")
	_ok(a["_origin"] == Vector2(40, -20), "origin carried")
	_ok((d["world"] as Dictionary).has("vehicles"), "the source design is not changed")
	_ok(Builder.ids_of(a, "ghb").size() == 15 and str(Builder.ids_of(a, "ghb")[0]) == "bp1_ghb_1",
		"expanded ids carry the prefix")
	_ok(str(Builder.ids_of(a, "hab")[0]) == "bp1_hab", "single id carries the prefix")
	_ok(str(Builder.ids_of(d, "hab")[0]) == "hab", "no prefix leaves ids alone")


func _test_order_and_categories() -> void:
	_ok(SiteBlueprint.twin_category({"node": "ghb", "with_dome": "x"}, "plant", {}) == SiteBlueprint.CAT_FOOD,
		"a domed bed is food")
	_ok(SiteBlueprint.twin_category({"node": "b"}, "battery", {}) == SiteBlueprint.CAT_POWER, "a battery is power")
	_ok(SiteBlueprint.twin_category({"node": "x", "category": "water"}, "processor", {}) == "water",
		"an explicit category wins")
	_ok(SiteBlueprint.prop_category({"model": "ez_up", "space": "kitchen"}) == SiteBlueprint.CAT_FOOD,
		"a kitchen shade is food")
	_ok(SiteBlueprint.prop_category({"model": "ez_up", "space": "shower"}) == SiteBlueprint.CAT_WATER,
		"a shower shade is water")
	var kits := [{"pid": "a", "cat": "food"}, {"pid": "b", "cat": "other"}, {"pid": "c", "cat": "power"},
		{"pid": "d", "cat": "food"}, {"pid": "e", "cat": "power"}, {"pid": "f", "cat": "bogus"}]
	var o := SiteBlueprint.order(kits)
	var ids: Array = []
	for k in o:
		ids.append(str(k["pid"]))
	_ok(ids == ["c", "e", "a", "d", "b", "f"], "power first, placing order kept inside a part")
	_ok(kits.size() == 6 and str(kits[0]["pid"]) == "a", "order does not change its input")


func _test_footprint() -> void:
	var d := SiteBlueprint.load_preset_design("closed_loop_v12")
	var r := SiteBlueprint.footprint(d)
	_ok(r.size.x > 100.0 and r.size.y > 60.0, "v12 footprint is a site, not a point")
	_ok(r.size.x < 400.0 and r.size.y < 400.0, "v12 footprint is not absurd")
	_ok(r.has_point(Vector2(-16, -34)) and r.has_point(Vector2(16, -34)), "the arrays are inside it")
	_ok(SiteBlueprint.footprint({}).size == Vector2.ZERO, "empty design, empty footprint")
	var n := SiteBlueprint.kit_count(d)
	# 15 beds each with a dome, 17 plots, reactor + biogas + shredder (the
	# retort entry names no node), 2 racks, 3 props.
	_ok(n == 15 * 2 + 4 + 1 + 12 + 3 + 2 + 3, "v12 kit count %d" % n)


func _test_records() -> void:
	_ok(SiteBlueprint.prefix_for([]) == "bp1_", "first prefix")
	_ok(SiteBlueprint.prefix_for([{"prefix": "bp1_"}, {"prefix": "bp3_"}]) == "bp2_", "the first free prefix")
	var r := SiteBlueprint.record("bp1", "closed_loop_v12", Vector2(3, 4), "crew", "bp1_", ["x"], ["p"], 10.0)
	for k in SiteBlueprint.RECORD_KEYS:
		if not r.has(k):
			_ok(false, "record key %s" % k)
	_ok(r["origin"] == [3.0, 4.0], "origin as an array")
	var parsed: Variant = JSON.parse_string(JSON.stringify({"v": 1, "blueprints": [r, {"id": "", "preset": "x"},
		{"id": "z", "preset": "nope"}, "junk", {"id": "q", "preset": "closed_loop_v12", "mode": "weird"}]}))
	var n := SiteBlueprint.normalize_records(parsed)
	_ok(n.size() == 2, "bad records dropped")
	_ok(str(n[1]["mode"]) == SiteBlueprint.MODE_CREW, "an unknown mode reads as crew")
	_ok((n[0]["item_ids"] as Array) == ["x"] and (n[0]["prop_ids"] as Array) == ["p"], "ids round trip")
	var path := OS.get_user_data_dir().path_join("blueprints_selftest_tmp.json")
	_ok(SiteBlueprint.save_records(path, [r]), "save")
	var back := SiteBlueprint.load_records(path)
	_ok(back.size() == 1 and str(back[0]["preset"]) == "closed_loop_v12", "load back")
	DirAccess.remove_absolute(path)
	_ok(SiteBlueprint.load_records(path).is_empty(), "missing file reads empty")


## The layout helpers moved from tools/fixes/closed_loop_world.gd: same values.
func _test_moved_helpers() -> void:
	var tw := {"at": [30, 2], "step": [8.5, 8.5], "cols": 4}
	_ok(SiteBlueprintApplier.twin_offset(tw, 0) == [30.0, 2.0], "twin 0")
	_ok(SiteBlueprintApplier.twin_offset(tw, 5) == [38.5, 10.5], "twin 5 on the grid")
	_ok(SiteBlueprintApplier.twin_offset({"positions": [[1, 2]], "at": [9, 9]}, 0) == [1, 2], "positions win")
	_ok(SiteBlueprintApplier.twin_offset({"at": [0, 0]}, 2) == [0.0, 12.0], "default step and one column")
	var bed := SiteBlueprintApplier.bed_spec_patch({"grow_bed_spec": {"seed": 7, "layout": "bed"}}, {"layout": "keyhole"})
	_ok(int(bed["seed"]) == 7 and str(bed["layout"]) == "keyhole", "bed patch keeps the seed")
	var re := SiteBlueprintApplier.chore_label_pattern("Tend greenhouse {n} (east)")
	_ok(re.search("Tend greenhouse 12 (east)") != null and re.search("Tend greenhouse x (east)") == null,
		"chore label pattern")


## The v12 graph built prefixed next to a world's own items.
func _test_prefixed_build() -> void:
	var model := GraphModel.new()
	model.add_item({"id": "hab", "type": "habitat", "x": 0.0, "y": 0.0, "specs": {"name": "World camp"}})
	model.add_item({"id": "ctl_world", "type": "controller", "x": 0.0, "y": 200.0, "specs": {"name": "World inverter"}})
	var d := SiteBlueprint.design_for_add(SiteBlueprint.load_preset_design("closed_loop_v12"), "bp1_", Vector2.ZERO)
	var before := model.items.size()
	var res := Builder.build(model, d, null)
	_ok(bool(res.get("ok", false)), "prefixed build ok: %s" % str(res.get("errors", [])))
	_ok(model.items.size() > before + 30, "the blueprint's items were added")
	_ok(not model.get_item("hab").is_empty() and str((model.get_item("hab")["specs"] as Dictionary).get("name", "")) == "World camp",
		"the world's own habitat is untouched")
	var clash := false
	for k in (res["ids"] as Dictionary):
		for iid in (res["ids"][k] as Array):
			if not str(iid).is_empty() and not str(iid).begins_with("bp1_") and not str(iid).begins_with("sysd_"):
				clash = true
	_ok(not clash, "every node id the build made is prefixed")
	var into_world := false
	for c: Dictionary in model.connections:
		var a := str(c.get("source", c.get("from", "")))
		var b := str(c.get("target", c.get("to", "")))
		if a == "ctl_world" or b == "ctl_world":
			into_world = true
	_ok(not into_world, "no blueprint load is wired to the world's inverter")


## BlueprintLayout's generators (F-041 P16): rings, rows, clusters, the world
## in the way.
func _test_layout_generators() -> void:
	var r := BlueprintLayout.ring_radius(12, 24.0)
	_ok(absf(2.0 * r * sin(PI / 12.0) - 24.0) < 0.001, "ring radius puts neighbours one spacing apart")
	var ring := BlueprintLayout.radial(12, r, Vector2(5, -3), 30.0)
	_ok(ring.size() == 12, "12 spots on the ring")
	var on_ring := true
	var facing := true
	for p in ring:
		var pd: Dictionary = p
		var pos: Vector2 = pd["pos"]
		if absf(pos.distance_to(Vector2(5, -3)) - r) > 0.001:
			on_ring = false
		var fwd := BlueprintLayout.rotate(Vector2(0, 1), float(pd["yaw"]))
		if fwd.dot((Vector2(5, -3) - pos).normalized()) < 0.999:
			facing = false
	_ok(on_ring, "every spot is on the ring")
	_ok(facing, "every spot faces the hub")
	_ok(BlueprintLayout.overlaps(ring, 24.0) == 0, "no two ring spots overlap")
	var first: Vector2 = (ring[0] as Dictionary)["pos"]
	_ok(first.is_equal_approx(Vector2(5, -3) + BlueprintLayout.rotate(Vector2(0, r), 30.0)), "the ring starts at start_deg")
	# A wall across the south of the ring: those spots push outward and clear it.
	var wall := func(p: Vector2, _reach: float) -> bool: return p.y > 20.0 and p.y < 40.0 and absf(p.x) < 30.0
	var pushed := BlueprintLayout.radial(8, 30.0, Vector2.ZERO, 0.0, wall, 0.0)
	var south: Vector2 = (pushed[0] as Dictionary)["pos"]
	_ok(south.y >= 40.0 and not bool((pushed[0] as Dictionary)["blocked"]), "a blocked ring spot moves out past the wall (%s)" % str(south))
	_ok(((pushed[4] as Dictionary)["pos"] as Vector2).distance_to(Vector2.ZERO) < 30.001, "an unblocked spot stays on the ring")
	var all_in := func(_p: Vector2, _reach: float) -> bool: return true
	var stuck := BlueprintLayout.radial(3, 10.0, Vector2.ZERO, 0.0, all_in)
	_ok(bool((stuck[0] as Dictionary)["blocked"]), "a spot that never clears is marked blocked")
	var grid := BlueprintLayout.rows(7, 3, Vector2(24, 24), Vector2(-24, 40))
	_ok(grid.size() == 7 and BlueprintLayout.overlaps(grid, 24.0) == 0, "rows: 7 spots, none overlapping")
	_ok(((grid[3] as Dictionary)["pos"] as Vector2).is_equal_approx(Vector2(-24, 64)), "rows: the fourth starts the second row")
	var hole := func(p: Vector2, _reach: float) -> bool: return p.is_equal_approx(Vector2(0, 40))
	var skipped := BlueprintLayout.rows(3, 3, Vector2(24, 24), Vector2(-24, 40), Vector2.ZERO, hole)
	_ok(((skipped[1] as Dictionary)["pos"] as Vector2).is_equal_approx(Vector2(24, 40)), "rows: a blocked cell is skipped")
	var cl := BlueprintLayout.cluster(15, 24.0, 7, Vector2(0, 80))
	var cl2 := BlueprintLayout.cluster(15, 24.0, 7, Vector2(0, 80))
	_ok(cl.size() == 15 and BlueprintLayout.overlaps(cl, 24.0) == 0, "cluster: 15 spots, none closer than the spacing")
	var same := true
	for i in cl.size():
		if not ((cl[i] as Dictionary)["pos"] as Vector2).is_equal_approx((cl2[i] as Dictionary)["pos"]):
			same = false
	_ok(same, "cluster: the same seed gives the same spots")
	var cl3 := BlueprintLayout.cluster(15, 24.0, 8, Vector2(0, 80))
	_ok(not ((cl3[3] as Dictionary)["pos"] as Vector2).is_equal_approx((cl[3] as Dictionary)["pos"]), "cluster: another seed moves them")
	var no_left := func(p: Vector2, _reach: float) -> bool: return p.x < 0.0
	var cl4 := BlueprintLayout.cluster(6, 24.0, 7, Vector2(0, 80), Vector2.ZERO, no_left)
	var right_only := true
	for p in cl4:
		if ((p as Dictionary)["pos"] as Vector2).x < 0.0:
			right_only = false
	_ok(cl4.size() == 6 and right_only, "cluster: blocked ground is never used")
	_ok(BlueprintLayout.resolve("as_designed")["kind"] == BlueprintLayout.KIND_DESIGN, "an old string layout reads as the design's own")
	_ok(BlueprintLayout.resolve({"kind": "nope"})["kind"] == BlueprintLayout.KIND_DESIGN, "an unknown kind reads as the design's own")


## The v12 greenhouses laid out: all 15 get a spot (the design drew 12), on a
## ring clear of the rest of the camp.
func _test_layout_on_v12() -> void:
	var d := SiteBlueprint.load_preset_design("closed_loop_v12")
	var n_ghb := 0
	for nd: Dictionary in (d["nodes"] as Array):
		if str(nd.get("id", "")) == "ghb":
			n_ghb = int(nd.get("count", 1))
	var drawn: Array = []
	for tw: Dictionary in (d["world"]["twins"] as Array):
		if str(tw.get("node", "")) == "ghb":
			drawn = tw.get("positions", [])
	_ok(n_ghb == 15 and drawn.size() == 12, "v12 has 15 beds but draws 12 spots (%d / %d)" % [n_ghb, drawn.size()])
	var res := BlueprintLayout.apply(d, {"kind": "radial"})
	var lay: Dictionary = res["design"]
	var pos: Array = []
	for tw: Dictionary in (lay["world"]["twins"] as Array):
		if str(tw.get("node", "")) == "ghb":
			pos = tw.get("positions", [])
			_ok(bool(tw.get("face_centre", false)), "ring beds face the hub")
	_ok(pos.size() == 15, "the ring gives all 15 beds a spot")
	var r := float(res["radius"])
	var on := true
	for p in pos:
		if absf(Vector2(float(p[0]), float(p[1])).length() - r) > 0.05:
			on = false
	_ok(on, "every bed is on the ring (r %.1f m)" % r)
	_ok(BlueprintLayout.overlaps(res["poses"], 2.0 * BlueprintLayout.DOME_REACH_M) == 0, "no two domes overlap")
	var clear := true
	for s in BlueprintLayout.shapes(lay, false):
		var sd: Dictionary = s
		for p2 in pos:
			if (sd["at"] as Vector2).distance_to(Vector2(float(p2[0]), float(p2[1]))) < float(sd["reach"]) + BlueprintLayout.DOME_REACH_M:
				clear = false
	_ok(clear, "the ring clears everything else of the camp")
	_ok(SiteBlueprint.kit_count(lay) == SiteBlueprint.kit_count(d), "the layout keeps the kit count (%d)" % SiteBlueprint.kit_count(lay))
	_ok((d["world"]["twins"][0] as Dictionary)["positions"].size() == 12, "the design itself is not changed")
	for kind in [BlueprintLayout.KIND_ROWS, BlueprintLayout.KIND_CLUSTER]:
		var r2 := BlueprintLayout.apply(d, {"kind": kind})
		var core := BlueprintLayout.core_rect(r2["design"])
		var outside := true
		for p3 in (r2["poses"] as Array):
			var v: Vector2 = (p3 as Dictionary)["pos"]
			if core.grow(BlueprintLayout.DOME_REACH_M - 0.01).has_point(v):
				outside = false
		_ok((r2["poses"] as Array).size() == 15 and BlueprintLayout.overlaps(r2["poses"], 24.0) == 0 and outside,
			"%s: 15 domes, apart, outside the camp" % kind)
	var as_drawn := BlueprintLayout.apply(d, {"kind": "design"})
	_ok((as_drawn["design"]["world"]["twins"][0] as Dictionary)["positions"].size() == 12, "As drawn keeps the design's spots")
	var a := SiteBlueprint.design_for_add(d, "bp1_", Vector2.ZERO, {"layout": {"kind": "radial"}, "turn_deg": 90.0})
	_ok(((a["world"]["twins"][0] as Dictionary)["positions"] as Array).size() == 15 and float(a["_turn_deg"]) == 90.0,
		"design_for_add takes the layout and the turn")
	var rec := SiteBlueprint.record("bp1", "closed_loop_v12", Vector2.ZERO, "crew", "bp1_", [], [], 0.0, 90.0, {"kind": "radial"})
	var back := SiteBlueprint.normalize_records([rec])
	_ok(float(back[0]["yaw"]) == 90.0 and str((back[0]["layout"] as Dictionary)["kind"]) == "radial", "the record keeps the turn and the layout")


## Turning: an offset turns the way a prop's yaw turns its model.
func _test_turn() -> void:
	var v := BlueprintLayout.rotate(Vector2(3, 4), 37.0)
	var b := Basis(Vector3.UP, deg_to_rad(37.0)) * Vector3(3, 0, 4)
	_ok(v.is_equal_approx(Vector2(b.x, b.z)), "rotate matches Godot's turn about +Y")
	_ok(BlueprintLayout.rotate(Vector2(0, 1), BlueprintLayout.yaw_toward(Vector2(1, -1))).is_equal_approx(Vector2(1, -1).normalized()),
		"yaw_toward turns +Z onto the direction")
	_ok(BlueprintLayout.rotate(BlueprintLayout.rotate(Vector2(5, 2), 50.0), -50.0).is_equal_approx(Vector2(5, 2)), "turn and back")
	var fp := SiteBlueprintApplier.offset_blocked_fn(func(p: Vector2, _r: float) -> bool: return p.is_equal_approx(Vector2(10, 0)),
		Vector2(10, 5), 90.0)
	_ok(bool(fp.call(BlueprintLayout.rotate(Vector2(0, -5), -90.0), 0.0)), "the offset test turns back into the world")
