extends SceneTree

## Site blueprints (F-041 P15), offline: the preset list, the design made
## ready to add (opening parts dropped, prefixed, keeps), the build order,
## categories, the footprint, the world records, the prefixed graph build next
## to a world's own, and the moved layout helpers pinned to their old values.
##   Godot --headless --path . --script core/blueprints/blueprints_selftest.gd

const Builder := preload("res://core/simkit/simkit_builder.gd")
const EXPECTED_CHECKS := 46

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
