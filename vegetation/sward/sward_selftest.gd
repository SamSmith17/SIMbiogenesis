extends SceneTree

## Lawns and meadows (offline): GrassSward (the calendar model: growth, mowing,
## hay cuts, biomass), SwardMesh (coverage mask, meshes) and SwardRuntime on a
## flat test patch. Run --import first.
##   godot --headless --path . --script vegetation/sward/sward_selftest.gd

const EXPECTED_CHECKS := 72

var _failures := 0
var _checks := 0
var _ran := false


func _initialize() -> void:
	pass


func _process(_d: float) -> bool:
	# The root is not in the tree during _initialize (nodes get no _ready).
	if _ran:
		return false
	_ran = true
	_test_calendar()
	_test_lawn()
	_test_meadow()
	_test_hay()
	_test_biomass()
	_test_node()
	_test_mask()
	_test_field_edge()
	_test_meshes()
	_test_runtime()
	_test_shader_text()
	_test_ground_cover()
	if _checks != EXPECTED_CHECKS:
		_failures += 1
		print("  FAIL: ran %d checks, expected %d (a test function aborted?)" % [_checks, EXPECTED_CHECKS])
	if _failures == 0:
		print("SWARD SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("SWARD SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)
	return false


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


## Absolute hours of noon on day-of-year `doy` (0-based) of `year`.
func _h(year: int, doy: int) -> float:
	return float(GrassSward.days_before_year(year) + doy) * 24.0 + 12.0


func _test_calendar() -> void:
	_check("2024 is a leap year", GrassSward.is_leap(2024) and not GrassSward.is_leap(2026))
	var d := GrassSward.days_before_year(2026) + 100
	_check("year of a day", GrassSward.year_of_abs_day(d) == 2026)
	_check("day of year", GrassSward.doy0(d) == 100, str(GrassSward.doy0(d)))
	_check("no growth in a northern January", GrassSward.growth_factor(10, 48.0, 0.3) < 0.1)
	_check("growth in a northern May", GrassSward.growth_factor(135, 48.0, 0.3) > 0.7)
	_check("southern seasons are half a year on",
		GrassSward.growth_factor(135, -40.0, 0.3) < GrassSward.growth_factor(320, -40.0, 0.3))


func _test_lawn() -> void:
	var s := {}
	var lat := 48.0
	var mow := float(GrassSward.DEFAULTS["lawn_mow_height_m"])
	var lo := 9.0
	var hi := 0.0
	var gaps: Array = []
	var cuts := 0
	var winter_cuts := 0
	var last_cut := -1
	for doy in 365:
		var st := GrassSward.state_at("lawn", s, lat, _h(2026, doy))
		var h := float(st["height_m"])
		lo = minf(lo, h)
		hi = maxf(hi, h)
		if float(st["cut_today_kg_m2"]) > 0.0:
			cuts += 1
			if doy < 40 or doy > 340:
				winter_cuts += 1
			if last_cut >= 0 and doy > 110 and doy < 250:
				gaps.append(doy - last_cut)
			last_cut = doy
	_check("lawn never below its mown height", lo >= mow - 0.002, "%.3f" % lo)
	_check("lawn grows between cuts", hi > mow + 0.015 and hi < 0.2, "%.3f" % hi)
	_check("lawn is mown many times a year", cuts >= 10 and cuts <= 40, str(cuts))
	_check("no mowing in midwinter", winter_cuts == 0, str(winter_cuts))
	var gmin := 99
	var gmax := 0
	for g in gaps:
		gmin = mini(gmin, int(g))
		gmax = maxi(gmax, int(g))
	_check("spring and summer cuts 1 to 2 weeks apart", not gaps.is_empty() and gmin >= 5 and gmax <= 21,
		"%d..%d" % [gmin, gmax])
	var weekly := 0
	for doy in 365:
		if float(GrassSward.state_at("lawn", {"lawn_mow_interval_d": 7.0}, lat, _h(2026, doy))["cut_today_kg_m2"]) > 0.0:
			weekly += 1
	_check("a shorter interval mows more often", weekly > cuts, "%d vs %d" % [weekly, cuts])
	var unmown := GrassSward.state_at("lawn", {"lawn_mown": false}, lat, _h(2026, 180))
	_check("an unmown lawn grows long", float(unmown["height_m"]) > 0.12, str(unmown["height_m"]))
	var a := GrassSward.state_at("lawn", s, lat, _h(2026, 150))
	var b := GrassSward.state_at("lawn", s, lat, _h(2026, 150))
	_check("same hour, same lawn", is_equal_approx(float(a["height_m"]), float(b["height_m"])))
	var before := GrassSward.state_at("lawn", s, lat, _h(2026, 364))
	var after := GrassSward.state_at("lawn", s, lat, _h(2027, 0))
	_check("no jump at New Year", absf(float(before["height_m"]) - float(after["height_m"])) < 0.02)


func _test_meadow() -> void:
	var lat := 48.0
	var full := float(GrassSward.DEFAULTS["meadow_height_m"])
	var jan := GrassSward.state_at("meadow", {}, lat, _h(2026, 15))
	var jun := GrassSward.state_at("meadow", {}, lat, _h(2026, 175))
	var sep := GrassSward.state_at("meadow", {}, lat, _h(2026, 260))
	_check("meadow is low in winter", float(jan["height_m"]) < full * 0.6, str(jan["height_m"]))
	_check("meadow reaches its full height by midsummer", float(jun["height_m"]) > full * 0.85, str(jun["height_m"]))
	_check("meadow flowers in early summer", float(jun["flower"]) > 0.4, str(jun["flower"]))
	_check("meadow cures to straw by autumn", float(sep["cure"]) > float(jun["cure"]) + 0.2,
		"%s vs %s" % [sep["cure"], jun["cure"]])
	_check("few flowers in winter", float(jan["flower"]) < 0.1, str(jan["flower"]))
	var prev := -1.0
	var worst := 0.0
	for doy in 365:
		var h := float(GrassSward.state_at("meadow", {}, lat, _h(2026, doy))["height_m"])
		if prev >= 0.0:
			worst = maxf(worst, absf(h - prev))
		prev = h
	_check("an uncut meadow never jumps in height", worst < 0.06, "%.3f" % worst)
	_check("a taller setting gives a taller meadow",
		float(GrassSward.state_at("meadow", {"meadow_height_m": 1.4}, lat, _h(2026, 175))["height_m"]) > float(jun["height_m"]) + 0.3)


func _test_hay() -> void:
	var lat := 48.0
	var cuts := 0
	var total := 0.0
	for doy in 365:
		var c := float(GrassSward.state_at("hay", {}, lat, _h(2026, doy))["cut_today_kg_m2"])
		if c > 0.0:
			cuts += 1
			total += c
	_check("hay is cut twice by default", cuts == 2, str(cuts))
	_check("a hay year is 0.2 to 1.2 kg/m2 of dry matter", total > 0.2 and total < 1.2, "%.2f" % total)
	var one := 0
	for doy in 365:
		if float(GrassSward.state_at("hay", {"hay_cuts": 1.0}, lat, _h(2026, doy))["cut_today_kg_m2"]) > 0.0:
			one += 1
	_check("one cut when asked", one == 1, str(one))


func _test_biomass() -> void:
	var lat := 48.0
	var year := GrassSward.cut_between("lawn", {}, lat, _h(2026, 0), _h(2027, 0))
	_check("a lawn year of clippings is 0.1 to 1 kg/m2", year > 0.1 and year < 1.0, "%.3f" % year)
	var a := GrassSward.cut_between("lawn", {}, lat, _h(2026, 0), _h(2026, 180))
	var b := GrassSward.cut_between("lawn", {}, lat, _h(2026, 180), _h(2027, 0))
	_check("cuts add up over split spans", absf(a + b - year) < 0.001, "%.4f + %.4f vs %.4f" % [a, b, year])
	_check("nothing cut going backwards", GrassSward.cut_between("lawn", {}, lat, _h(2026, 200), _h(2026, 100)) == 0.0)
	_check("a wild meadow is never cut", GrassSward.cut_between("meadow", {}, lat, _h(2026, 0), _h(2027, 0)) == 0.0)
	var st := GrassSward.state_at("meadow", {}, lat, _h(2026, 175))
	_check("standing meadow biomass is counted", float(st["standing_kg_m2"]) > 0.2, str(st["standing_kg_m2"]))
	var sum := GrassSward.year_summary("hay", {}, lat, _h(2026, 100))
	_check("the year summary has the hay", not sum.is_empty())


func _test_node() -> void:
	var specs := GrassSward.node_specs("lawn", "osm_veg_1_2", 48.4321, {"lawn_mow_interval_d": 7.0})
	_check("node carries its kind and place", str(specs.get("sward_kind", "")) == "lawn"
		and specs.has("sward_id") and is_equal_approx(float(specs.get("site_lat", 0.0)), 48.4321))
	_check("node keeps the mowing setting", is_equal_approx(float(specs.get("lawn_mow_interval_d", 0.0)), 7.0))
	_check("node labels", GrassSward.node_label("hay") != GrassSward.node_label("lawn"))


func _test_mask() -> void:
	var m := SwardMesh.new_mask()
	_check("an empty mask has no grass", SwardMesh.mask_bits(m) == 0)
	var origin := SwardMesh.chunk_origin(Vector2i(0, 0))
	var sq := PackedVector2Array([Vector2(10, 10), Vector2(30, 10), Vector2(30, 30), Vector2(10, 30)])
	var px := PackedVector2Array()
	for p in sq:
		px.append(SwardMesh.to_px(origin, p))
	SwardMesh.fill_polygon(m, px, SwardMesh.CH_MEADOW)
	_check("inside the outline is meadow", SwardMesh.cover_at(m, origin, Vector2(20, 20), SwardMesh.CH_MEADOW) > 0.9)
	_check("outside is not", SwardMesh.cover_at(m, origin, Vector2(40, 40), SwardMesh.CH_MEADOW) < 0.05)
	_check("and it is not lawn", SwardMesh.cover_at(m, origin, Vector2(20, 20), SwardMesh.CH_LAWN) < 0.05)
	var hole := PackedVector2Array()
	for p in [Vector2(18, 18), Vector2(22, 18), Vector2(22, 22), Vector2(18, 22)]:
		hole.append(SwardMesh.to_px(origin, p))
	SwardMesh.fill_polygon(m, hole, -1)
	_check("a hole clears the grass", SwardMesh.cover_at(m, origin, Vector2(20, 20), SwardMesh.CH_MEADOW) < 0.05)
	SwardMesh.stamp_disc(m, SwardMesh.to_px(origin, Vector2(40, 40)), 3.0, SwardMesh.CH_LAWN)
	_check("a painted record stamps lawn", SwardMesh.cover_at(m, origin, Vector2(40, 40), SwardMesh.CH_LAWN) > 0.8)
	_check("the square test finds it", SwardMesh.square_has(m, origin, 38.0, 38.0, 4.0, SwardMesh.CH_LAWN)
		and not SwardMesh.square_has(m, origin, 2.0, 2.0, 4.0, SwardMesh.CH_LAWN))


## A mapped field's soft edge (fill_field).
func _test_field_edge() -> void:
	var field := PackedVector2Array([Vector2(10, 10), Vector2(90, 10), Vector2(90, 90), Vector2(10, 90)])
	var o0 := SwardMesh.chunk_origin(Vector2i(0, 0))
	var o1 := SwardMesh.chunk_origin(Vector2i(1, 0))
	var a := SwardMesh.new_mask()
	var b := SwardMesh.new_mask()
	var t0 := Time.get_ticks_usec()
	SwardMesh.fill_field(a, field, o0, SwardMesh.CH_MEADOW, 3.0)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	SwardMesh.fill_field(b, field, o1, SwardMesh.CH_MEADOW, 3.0)
	print("  fill_field: %.1f ms a chunk" % ms)
	var inside := true
	var outside := true
	var part := 0
	var lo := 1.0
	var hi := 0.0
	for i in range(14, 46):
		inside = inside and SwardMesh.cover_at(a, o0, Vector2(i, 14.5), SwardMesh.CH_MEADOW) > 0.95
		outside = outside and SwardMesh.cover_at(a, o0, Vector2(i, 6.0), SwardMesh.CH_MEADOW) < 0.05
		var on := SwardMesh.cover_at(a, o0, Vector2(i, 10.0), SwardMesh.CH_MEADOW)
		lo = minf(lo, on)
		hi = maxf(hi, on)
		if on > 0.05 and on < 0.95:
			part += 1
	_check("the field is full well inside", inside)
	_check("nothing well outside", outside)
	_check("its cover is partial along the outline", part > 20, str(part))
	_check("and the edge wanders", hi - lo > 0.3, "%.2f..%.2f" % [lo, hi])
	# The two chunks' aprons hold the same ground.
	var worst := 0.0
	for j in range(2, 46):
		for x in [47.25, 47.75, 48.25, 48.75]:
			var p := Vector2(x, float(j) + 0.25)
			worst = maxf(worst, absf(SwardMesh.cover_at(a, o0, p, SwardMesh.CH_MEADOW) - SwardMesh.cover_at(b, o1, p, SwardMesh.CH_MEADOW)))
	_check("two chunks agree on their shared strip", worst < 0.02, str(worst))
	_check("a lawn's outline is still exact", SwardMesh.cover_at(a, o0, Vector2(20, 20), SwardMesh.CH_LAWN) == 0.0)


func _test_meshes() -> void:
	for prof in ["lawn", "meadow", "meadow_far"]:
		var mesh := SwardMesh.tuft_mesh(prof)
		_check("%s tuft has triangles" % prof, mesh != null and mesh.get_surface_count() == 1
			and SwardMesh.tuft_triangles(prof) > 4)
	var fm := SwardMesh.flower_mesh()
	_check("flower mesh", fm != null and fm.get_surface_count() == 1)


func _test_runtime() -> void:
	var poly := PackedVector2Array([Vector2(-12, -12), Vector2(12, -12), Vector2(12, 12), Vector2(-12, 12)])
	var src := {"records": {"lawn": [{"x": 30.0, "z": 30.0, "yaw": 0.0, "scale": 1.0}], "meadow": []},
		"areas": [{"kind": "meadow", "poly": poly}],
		"holes": [PackedVector2Array([Vector2(-2, -2), Vector2(2, -2), Vector2(2, 2), Vector2(-2, 2)])],
		"settings": {}, "lat": 48.0}
	var rt := SwardRuntime.new()
	rt.external_env = true
	rt.camera_override = Vector3(6.0, 1.7, 6.0)
	rt.hour_override = _h(2026, 175)
	root.add_child(rt)
	rt.setup(func(_x: float, _z: float) -> float: return 0.0, func() -> Dictionary: return src,
		func() -> float: return _h(2026, 175))
	rt.build_all_now()
	_check("the runtime has grass", rt.has_grass())
	_check("meadow where it was marked", rt.cover_at(8.0, 8.0, "meadow") > 0.9, str(rt.cover_at(8.0, 8.0, "meadow")))
	_check("none in the hole", rt.cover_at(0.0, 0.0, "meadow") < 0.05)
	_check("lawn where it was painted", rt.cover_at(30.0, 30.0, "lawn") > 0.5, str(rt.cover_at(30.0, 30.0, "lawn")))
	var st := rt.state()
	_check("blades were built near the camera", int(st.get("tufts", 0)) > 100, str(st))
	rt.queue_free()


func _test_shader_text() -> void:
	# Nothing headless compiles a shader: at least no uniform is redefined by
	# an include, and none is an instance uniform.
	var ok := true
	var why := ""
	for path in [SwardMesh.BLADE_SHADER_PATH, SwardMesh.FLOWER_SHADER_PATH, SwardMesh.CARPET_SHADER_PATH]:
		var txt := FileAccess.get_file_as_string(path)
		if txt.is_empty() or txt.contains("instance uniform"):
			ok = false
			why = path
	_check("sward shaders exist and use no instance uniforms", ok, why)


func _sq(c: Vector2, h: float) -> PackedVector2Array:
	return PackedVector2Array([c + Vector2(-h, -h), c + Vector2(h, -h), c + Vector2(h, h), c + Vector2(-h, h)])


## Painted ground covers: the layer (paint order, erase, prune, undo, file),
## the mask's cover channel, and the kinds the shader mirrors.
func _test_ground_cover() -> void:
	var L := GroundCoverLayer.new()
	_check("a cover is laid", L.paint(_sq(Vector2(10, 10), 4.0), "gravel") and L.kind_at(Vector2(10, 10)) == "gravel")
	_check("a later one lies over it", L.paint(_sq(Vector2(12, 10), 1.0), "asphalt")
		and L.kind_at(Vector2(12, 10)) == "asphalt" and L.kind_at(Vector2(8, 10)) == "gravel")
	_check("erase takes it away there", L.paint(_sq(Vector2(8, 10), 1.0), "none") and L.kind_at(Vector2(8, 10)) == ""
		and L.kind_at(Vector2(10, 13)) == "gravel")
	_check("erasing nothing changes nothing", not L.paint(_sq(Vector2(80, 80), 2.0), "none"))
	_check("too small is refused, and an unknown kind", not L.paint(_sq(Vector2(40, 40), 0.1), "sand") and not L.paint(_sq(Vector2(40, 40), 3.0), "lava"))
	var n_before := L.areas.size()
	_check("an outline that covers older ones replaces them", L.paint(_sq(Vector2(10, 10), 9.0), "sand")
		and L.areas.size() == 1 and n_before == 3, "%d -> %d" % [n_before, L.areas.size()])
	_check("undo brings them back", L.undo() and L.areas.size() == 3 and L.kind_at(Vector2(12, 10)) == "asphalt")
	var path := "user://_sward_selftest_ground_cover.json"
	L.path = path
	L.save()
	var L2 := GroundCoverLayer.new()
	L2.load_from(path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	_check("the file round trip keeps order and kinds", L2.areas.size() == 3 and L2.kind_at(Vector2(12, 10)) == "asphalt"
		and L2.kind_at(Vector2(8, 10)) == "" and L2.kind_at(Vector2(10, 13)) == "gravel")
	_check("sources carry kind ids in paint order", (L.sources() as Array).size() == 3
		and int(L.sources()[0]["kind"]) == GroundCoverLayer.kind_id("gravel") and int(L.sources()[2]["kind"]) == 0)
	# The mask.
	var origin := Vector2.ZERO
	var mask := SwardMesh.new_mask()
	var kinds := SwardMesh.new_kinds()
	var lawn := PackedVector2Array()
	for q in _sq(Vector2(24, 24), 10.0):
		lawn.append(SwardMesh.to_px(origin, q))
	SwardMesh.fill_polygon(mask, lawn, 0)
	var cover := PackedVector2Array()
	for q in _sq(Vector2(24, 24), 3.0):
		cover.append(SwardMesh.to_px(origin, q))
	SwardMesh.fill_polygon(mask, cover, SwardMesh.CH_COVER, kinds, 4)
	SwardMesh.covers_over_grass(mask)
	_check("the mask holds the cover's kind", SwardMesh.kind_at(mask, kinds, origin, Vector2(24, 24)) == 4
		and SwardMesh.kind_at(mask, kinds, origin, Vector2(30, 24)) == 0)
	_check("no grass under a cover, grass beside it", SwardMesh.cover_at(mask, origin, Vector2(24, 24), 0) < 0.05
		and SwardMesh.cover_at(mask, origin, Vector2(30, 24), 0) > 0.9)
	_check("the mask reports a cover", (SwardMesh.mask_bits(mask) & 8) != 0 and (SwardMesh.mask_bits(mask) & 1) != 0)
	# A slanted edge is anti-aliased: some texels are partly covered.
	var m2 := SwardMesh.new_mask()
	var tri := PackedVector2Array([Vector2(20, 20), Vector2(80, 31), Vector2(26, 70)])
	SwardMesh.fill_polygon(m2, tri, 1)
	var partial := 0
	for i in SwardMesh.MASK_PX * SwardMesh.MASK_PX:
		var v := int(m2[i * 4 + 1])
		if v > 20 and v < 235:
			partial += 1
	_check("slanted outlines have soft texels", partial > 40, str(partial))
	# The shader's ids are the layer's indices.
	var txt := FileAccess.get_file_as_string("res://core/terrain/ground_cover.gdshaderinc")
	var ok := true
	for k in GroundCoverLayer.KINDS:
		if k == "none":
			continue
		if not txt.contains("const int GCV_%s = %d;" % [k.to_upper(), GroundCoverLayer.kind_id(k)]):
			ok = false
	_check("the shader's kind ids are the layer's", ok)
	var pg := FileAccess.get_file_as_string("res://project.godot")
	var all_g := true
	for g in ["ground_cover_tex", "ground_cover_kind_tex", "ground_cover_rect", "ground_cover_fade", "sward_ground_a", "sward_ground_b", "sward_ground_c", "sward_ground_d"]:
		if not pg.contains(g + "={"):
			all_g = false
	_check("project.godot declares the ground globals", all_g)
