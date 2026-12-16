extends SceneTree

## Offline checks for the House designer's look (F-057 slice 1): HouseLook's
## split / with_look / rows_for, that a plan keeps every look key, that a
## look-only spec is what the style layer stores, and that each look key the
## designer exposes changes the build the way its row says.
## Run:
##   Godot --headless --path . --script core/house/house_look_selftest.gd

const EXPECTED_CHECKS := 56

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_split()
	_test_rows()
	_test_plan_keeps_look()
	_test_osm_style()
	_test_exposed_keys()
	_test_style_pick()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_look_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _check(name: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", name, "  ", detail)


func _params(spec: Dictionary) -> Dictionary:
	return BuildingBuilder.resolve_building_params(BuildingFeatures.record_for(spec), spec)


func _test_split() -> void:
	var spec := BuildingPresets.cottage()
	var parts := HouseLook.split(spec)
	var look: Dictionary = parts["look"]
	var massing: Dictionary = parts["massing"]
	var rest: Dictionary = parts["rest"]
	_check("split: roof shape is look", look.has("roof_shape"))
	_check("split: wall colour is look", look.has("wall_color"))
	_check("split: width is massing", massing.has("width_m") and massing.has("height_m"))
	_check("split: elements are rest", rest.has("elements") and not look.has("elements"))
	_check("split: no key is in two parts", _disjoint(look, massing, rest))
	var total := look.size() + massing.size() + rest.size()
	_check("split: every key lands somewhere", total == spec.size(), "%d vs %d" % [total, spec.size()])
	var back := HouseLook.with_look(spec, look)
	_check("with_look: the same look gives the same spec", JSON.stringify(back, "", true) == JSON.stringify(spec, "", true))
	var other := HouseLook.with_look(spec, {"roof_shape": "flat"})
	_check("with_look: a new look replaces the old", str(other["roof_shape"]) == "flat" and not other.has("wall_color"))
	_check("with_look: massing and rest stay", other["width_m"] == spec["width_m"] and other.has("elements"))
	_check("with_look: a non-look key is ignored", not HouseLook.with_look(spec, {"zzz": 1}).has("zzz"))
	_check("equal_look: a spec equals itself", HouseLook.equal_look(spec, spec.duplicate(true)))
	var changed := spec.duplicate(true)
	changed["roof_pitch_deg"] = 12.0
	_check("equal_look: a pitch change differs", not HouseLook.equal_look(spec, changed))
	var moved := spec.duplicate(true)
	moved["width_m"] = 12.0
	_check("equal_look: massing is not look", HouseLook.equal_look(spec, moved))
	var copy := spec.duplicate(true)
	(copy["elements"] as Array).clear()
	_check("split: the original is untouched", not (spec["elements"] as Array).is_empty())


func _disjoint(a: Dictionary, b: Dictionary, c: Dictionary) -> bool:
	for k: Variant in a.keys():
		if b.has(k) or c.has(k):
			return false
	for k: Variant in b.keys():
		if c.has(k):
			return false
	return true


func _test_rows() -> void:
	var prop_plan := HouseLook.rows_for(HouseLook.KIND_PROP, true)
	var prop_none := HouseLook.rows_for(HouseLook.KIND_PROP, false)
	var osm := HouseLook.rows_for(HouseLook.KIND_OSM, false)
	var new_plan := HouseLook.rows_for(HouseLook.KIND_NEW, true)
	_check("rows: every target has the style and roof rows", prop_plan.has("street_style") and prop_plan.has("roof_shape"))
	_check("rows: a planned house has no massing rows", not prop_plan.has("width") and not prop_plan.has("depth"))
	_check("rows: an unplanned house sizes itself", prop_none.has("width") and prop_none.has("depth") and prop_none.has("stories"))
	_check("rows: a new design with a plan has no massing rows", not new_plan.has("width"))
	_check("rows: a street house has height, raise, people and swap",
		osm.has("height") and osm.has("raise") and osm.has("npc_space") and osm.has("swap_model"))
	_check("rows: a street house does not size its own walls", not osm.has("width"))
	_check("rows: a placed house has no raise row", not prop_plan.has("raise") and not prop_none.has("swap_model"))
	_check("rows: the new look rows are listed", prop_plan.has("roof_material") and prop_plan.has("ridge_across")
		and prop_plan.has("skillion_flip") and prop_plan.has("chimney") and prop_plan.has("trim")
		and prop_plan.has("upper_wall_mode") and prop_plan.has("shutters"))


func _test_plan_keeps_look() -> void:
	var spec := BuildingPresets.cottage()
	spec["street_style"] = "farmhouse"
	spec["roof_material"] = "metal"
	spec["ridge_axis"] = "across"
	spec["chimney"] = true
	spec["trim"] = 4
	spec["upper_wall_mode"] = 5
	spec["shutters"] = 2
	spec["wall_texture"] = "brick_a.png"
	spec["wall_tex_w_m"] = 3.0
	spec["basement"] = {"depth_m": 2.4, "entry": "walkout", "edge": 1}
	var doc := HouseDoc.from_footprint(BuildingFeatures.footprint_of(spec), 1)
	var out := HouseSync.apply_plan(spec, doc)
	var before: Dictionary = HouseLook.split(spec)["look"]
	var after: Dictionary = HouseLook.split(out)["look"]
	var kept := true
	for k: Variant in before.keys():
		if not after.has(k) or str(after[k]) != str(before[k]):
			kept = false
			print("  look key lost: ", k)
	_check("apply_plan keeps every look key", kept)
	_check("apply_plan leaves a plan", HouseSync.has_plan(out))
	_check("apply_plan: look equal before and after", HouseLook.equal_look(spec, out))
	var round := HouseLook.with_look(out, before)
	_check("with_look on a planned spec keeps the plan", HouseSync.has_plan(round))


func _test_osm_style() -> void:
	var spec := BuildingPresets.cottage()
	var planned := HouseSync.apply_plan(spec, HouseDoc.from_footprint(BuildingFeatures.footprint_of(spec), 1))
	var style := HouseLook.osm_style(planned)
	_check("osm style: no plan", not style.has("plan"))
	_check("osm style: no footprint", not style.has("footprint"))
	var look_only := HouseLook.with_look({}, HouseLook.split(spec)["look"])
	look_only["_preview_night"] = true
	var pub := BuildingFeatures.public_style(look_only)
	_check("osm style: a look-only spec is its public style", HouseLook.equal_look(pub, look_only)
		and not pub.has("_preview_night") and not pub.has("plan") and not pub.has("footprint"))
	_check("osm style: keeps the look", str(style.get("roof_shape", "")) == str(spec.get("roof_shape", "x")))
	var osm_rows := HouseLook.rows_for(HouseLook.KIND_OSM, false)
	_check("osm rows: street-wide style, people and the swap button", osm_rows.has("street_style_all")
		and osm_rows.has("npc_capacity") and osm_rows.has("swap_do"))
	_check("osm rows: a placed house gets none of them", not HouseLook.rows_for(HouseLook.KIND_PROP, true).has("npc_space")
		and not HouseLook.rows_for(HouseLook.KIND_NEW, true).has("swap_do"))
	_check("osm style: people are not a style key", not style.has("npc_space") and not style.has("npc_capacity"))


func _base() -> Dictionary:
	var s := BuildingPresets.cottage()
	s["roof_shape"] = "gabled"
	return s


func _test_exposed_keys() -> void:
	var base := _base()
	var p0 := _params(base)
	var s := base.duplicate(true)
	s["roof_material"] = "metal"
	_check("roof_material: metal", str(_params(s)["roof_material"]) == "metal")
	s = base.duplicate(true)
	s["roof_material"] = "tile"
	_check("roof_material: tile", str(_params(s)["roof_material"]) == "tile")
	s = base.duplicate(true)
	s["ridge_axis"] = "across"
	var p := _params(s)
	_check("ridge_axis: across", str((p["roof"] as Dictionary).get("orientation", "")) == "across")
	_check("ridge_axis: the default is not across", str((p0["roof"] as Dictionary).get("orientation", "")) != "across")
	s = base.duplicate(true)
	s["roof_shape"] = "skillion"
	s["skillion_flip"] = true
	p = _params(s)
	_check("skillion_flip: flips", bool((p["roof"] as Dictionary).get("skillion_flip", false)))
	s["skillion_flip"] = false
	_check("skillion_flip: off", not bool((_params(s)["roof"] as Dictionary).get("skillion_flip", false)))
	s = base.duplicate(true)
	s["chimney"] = true
	_check("chimney: yes", bool(_params(s)["chimney"]))
	s["chimney"] = false
	_check("chimney: no", not bool(_params(s)["chimney"]))
	for t in [0, 3, 6]:
		s = base.duplicate(true)
		s["trim"] = t
		_check("trim: index %d" % t, int(_params(s)["trim"]) == t)
	s = base.duplicate(true)
	s["upper_wall_mode"] = 5
	_check("upper_wall_mode: brick above", int(_params(s)["upper_wall_mode"]) == 5)
	s["upper_wall_mode"] = -1
	_check("upper_wall_mode: same as the walls", int(_params(s)["upper_wall_mode"]) == -1)
	s = base.duplicate(true)
	s["shutters"] = 3
	_check("shutters: colour 3", int(_params(s)["shutters"]) == 3)
	s["shutters"] = -1
	_check("shutters: none", int(_params(s)["shutters"]) == -1)
	var w: Variant = _params(base)["wall_code"]
	s = base.duplicate(true)
	s["upper_wall_mode"] = 6
	s["shutters"] = 2
	_check("the wall code follows upper mode and shutters", _params(s)["wall_code"] != w)
	s = base.duplicate(true)
	s["foundation"] = "piers"
	_check("foundation: piers", str(_params(s)["foundation"]) == "piers")
	s = base.duplicate(true)
	s["overhang_m"] = 0.9
	_check("overhang: 0.9 m", is_equal_approx(float(_params(s)["overhang_m"]), 0.9))


func _test_style_pick() -> void:
	var spec := BuildingPresets.cottage()
	var out := HouseLook.pick_style(spec, "farmhouse", true)
	_check("pick_style: sets the style", str(out["street_style"]) == "farmhouse")
	_check("pick_style: clears the colours", not out.has("wall_color") and not out.has("roof_color"))
	_check("pick_style: a designed house takes the pack's eaves", out.has("overhang_m") and not out.has("roof_shape"))
	var osm_out := HouseLook.pick_style(spec, "farmhouse", false)
	_check("pick_style: a mapped house keeps its roof to the map", not osm_out.has("roof_shape"))
	_check("pick_style: leaves the original alone", str(spec.get("roof_shape", "")) == "gabled")
