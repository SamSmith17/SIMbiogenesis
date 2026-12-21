extends SceneTree

## Offline selftest for Ruins and reclamation (F-045): RuinModel's rules (the
## calendar, channels, presets, records, the CUSTOM1 packing, what travels as
## globals), RuinLayer's file, and the shader mirror as TEXT (nothing headless
## compiles a shader).
##
## Run: Godot.exe.exe --headless --path . --script core/ruins/ruins_selftest.gd
##      (--import first: RuinModel and RuinLayer are class_names)

const EXPECTED_CHECKS := 492

const INC := "res://core/ruins/ruin_look.gdshaderinc"
const CHANNELS := ["grime", "peel", "moss", "rust", "crack", "glass", "roof_loss", "wall_loss",
	"vine", "soot", "flood", "sag"]

var _fails := 0
var _checks := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _near(a: float, b: float, eps: float = 1e-4) -> bool:
	return is_finite(a) and is_finite(b) and absf(a - b) <= eps


func _initialize() -> void:
	_test_calendar()
	_test_pins()
	_test_properties()
	_test_damage()
	_test_presets()
	_test_clean()
	_test_resolve()
	_test_pack()
	_test_shader_mirror()
	_test_shader_wiring()
	_test_runtime_helpers()
	_test_globals()
	_test_layer()
	_test_layer_file()
	_test_materials()
	_test_ground()
	_test_ground_shader()
	_test_succession()
	_test_succession_world()
	_test_succession_wiring()
	_test_hero_mirror()
	_test_hero_pick()
	_test_hero_build()
	_test_hero_wiring()
	_test_damage_fields()
	_test_damage_fragility()
	_test_damage_merge()
	_test_damage_layer()
	_test_damage_wiring()
	_test_consequences()
	_test_house_condition()
	if EXPECTED_CHECKS > 0 and _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d (a test function was cut short?)" % [_checks, EXPECTED_CHECKS])
	print("ruins_selftest: %s (%d checks, %d failures)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)


func _ch(years: float, mat: int, v: float = 1.0, dmg: Dictionary = {}, roof: int = RuinModel.RoofClass.SHINGLE) -> Dictionary:
	return RuinModel.channels(years, v, 1.0, 1.0, mat, 0.5, dmg, roof)


func _test_calendar() -> void:
	for y: int in [2023, 2024, 2000, 1900]:
		var last := 366.0 if RuinModel.is_leap(y) else 365.0
		var a := RuinModel.cal_year(y, last, 23.0)
		var b := RuinModel.cal_year(y + 1, 1.0, 0.0)
		_check("the year rises over New Year %d" % y, b > a and b - a < 0.001, "%f %f" % [a, b])
	_check("leap years", RuinModel.is_leap(2024) and RuinModel.is_leap(2000) and not RuinModel.is_leap(1900) and not RuinModel.is_leap(2023))
	_check("1 January, midnight", _near(RuinModel.cal_year(2026, 1.0, 0.0), 2026.0, 1e-9))
	var rec := {"mode": "date", "abandoned_y": 2000.0}
	_check("years from a date", _near(RuinModel.years_at(rec, 2025.5), 25.5))
	_check("before the date: nothing", RuinModel.years_at(rec, 1999.0) == 0.0)
	_check("a fixed number ignores the clock", RuinModel.years_at({"mode": "years", "years": 40.0}, 1950.0) == 40.0)


func _test_pins() -> void:
	var wood := RuinModel.Mat.WOOD
	var metal := RuinModel.Mat.METAL
	for mat in 4:
		for roof in 5:
			var c := _ch(0.0, mat, 1.0, {}, roof)
			var zero := true
			for k: String in c:
				zero = zero and c[k] == 0.0
			_check("years 0 is nothing (wall %d, roof %d)" % [mat, roof], zero, str(c))
	_check("grime 10", _near(_ch(10, wood)["grime"], 0.9259))
	_check("peel wood 10", _near(_ch(10, wood)["peel"], 0.2393))
	_check("masonry never peels", _ch(400, RuinModel.Mat.MASONRY)["peel"] == 0.0)
	_check("glass 10", _near(_ch(10, wood)["glass"], 0.1883))
	_check("moss 10, green", _near(_ch(10, wood, 1.0)["moss"], 0.0741))
	_check("moss 10, bare", _near(_ch(10, wood, 0.0)["moss"], 0.0185))
	_check("vine 10", _near(_ch(10, wood)["vine"], 0.0741))
	_check("vine 50", _near(_ch(50, wood)["vine"], 1.0))
	_check("rust metal 10", _near(_ch(10, metal)["rust"], 0.0430))
	_check("roof 10", _ch(10, wood)["roof_loss"] == 0.0)
	_check("roof 50", _near(_ch(50, wood)["roof_loss"], 0.3936))
	_check("sag wood 50", _near(_ch(50, wood)["sag"], 0.5576))
	_check("crack masonry 50", _near(_ch(50, RuinModel.Mat.MASONRY)["crack"], 0.3005))
	_check("walls wood 100", _near(_ch(100, wood)["wall_loss"], 0.1983))
	_check("flood mark after 15 years", _near(_ch(0, wood, 1.0, {"flood_m": 1.0, "age": 15.0})["flood"], 0.3679))


func _test_properties() -> void:
	var bounded := true
	var rising := true
	for mat in 4:
		for roof in 5:
			for sd: float in [0.0, 0.31, 1.0]:
				var prev := {}
				for y in range(0, 501, 10):
					var c := RuinModel.channels(float(y), 0.8, 1.7, 0.6, mat, sd, {"fire": 0.4, "quake": 0.8, "wind": 0.6}, roof)
					for k: String in CHANNELS:
						bounded = bounded and c[k] >= 0.0 and c[k] <= 1.0
						if not prev.is_empty():
							rising = rising and c[k] >= prev[k] - 1e-9
					prev = c
	_check("every channel stays in 0..1", bounded)
	_check("no channel falls as years pass", rising)
	var fast := RuinModel.channels(10.0, 1.0, 2.0, 1.0, 0, 0.5)
	_check("pace 2 for 10 years is 20 years", _near(fast["peel"], _ch(20, 0)["peel"]))
	var early: float = RuinModel.channels(20.0, 1.0, 1.0, 1.0, 0, 1.0)["peel"]
	var late: float = RuinModel.channels(20.0, 1.0, 1.0, 1.0, 0, 0.0)["peel"]
	_check("two houses do not age alike", early > late + 0.1)
	_check("a dry place has no moss", RuinModel.channels(50.0, 1.0, 1.0, 0.0, 0, 0.5)["moss"] == 0.0)
	_check("how damp: unknown is half", RuinModel.wetness(NAN) == 0.5 and RuinModel.wetness(-1.0) == 0.5)
	_check("how damp: desert to rain coast", RuinModel.wetness(0.0) == 0.1 and _near(RuinModel.wetness(600.0), 0.5) and RuinModel.wetness(3000.0) == 1.0)


func _test_damage() -> void:
	var wood := RuinModel.Mat.WOOD
	var f := _ch(0, wood, 1.0, {"fire": 1.0})
	_check("a burnt wood house: soot, no glass, no roof", f["soot"] == 1.0 and f["glass"] == 1.0 and f["roof_loss"] == 1.0)
	_check("fire takes 60 % of wood walls", _near(f["wall_loss"], 0.6))
	_check("brick walls outlast a fire", _ch(0, RuinModel.Mat.MASONRY, 1.0, {"fire": 1.0})["wall_loss"] == 0.0)
	_check("soot fades to a floor", _near(_ch(0, wood, 1.0, {"fire": 1.0, "age": 400.0})["soot"], 0.4))
	_check("a flood of 4 cm leaves no mark", _ch(0, wood, 1.0, {"flood_m": 0.04})["flood"] == 0.0)
	_check("the line is the water's height", _ch(0, wood, 1.0, {"flood_m": 1.4})["flood_line_m"] == 1.4)
	var q := _ch(0, RuinModel.Mat.MASONRY, 1.0, {"quake": 1.0})
	_check("a quake cracks and leans", q["crack"] == 1.0 and _near(q["lean_deg"], 3.0))
	_check("a small quake does not lean it", _ch(0, wood, 1.0, {"quake": 0.4})["lean_deg"] == 0.0)
	_check("wind takes the roof", _near(_ch(0, wood, 1.0, {"wind": 1.0})["roof_loss"], 0.8))
	_check("joining never passes 1", RuinModel.join(0.9, 0.9) < 1.0 and _near(RuinModel.join(0.5, 0.5), 0.75))


func _test_presets() -> void:
	var ids := RuinModel.preset_ids()
	_check("nine presets", ids.size() == 9, str(ids))
	var ok := true
	var named := {}
	for id in ids:
		var p := RuinModel.preset(id)
		ok = ok and not p.is_empty() and p["preset"] == id and bool(p["on"]) == (id != "lived_in")
		named[RuinModel.preset_label(id)] = true
	_check("each preset is itself", ok)
	_check("each has its own name", named.size() == 9)
	_check("a bare ruin and a green one", RuinModel.preset("abandoned_bleak")["verdancy"] == 0.05 and RuinModel.preset("abandoned_verdant")["verdancy"] == 0.95)
	_check("25 and 300 years", RuinModel.preset("abandoned_bleak")["years"] == 25.0 and RuinModel.preset("ancient_verdant")["years"] == 300.0)
	_check("an unknown preset is empty", RuinModel.preset("nope").is_empty() and RuinModel.preset("lived_in_bleak").is_empty())


func _test_clean() -> void:
	var c := RuinModel.clean({"years": 9000.0, "verdancy": -3, "pace": 99.0, "flood_m": 40.0, "fire": "x",
		"quake": NAN, "keep": 1, "mode": "sideways", "my_note": "hello"})
	_check("numbers are held in range", c["years"] == 500.0 and c["verdancy"] == 0.0 and c["pace"] == 3.0 and _near(c["flood_m"], 6.2))
	_check("what is not a number is dropped", not c.has("fire") and not c.has("quake") and not c.has("mode"))
	_check("a flag is a flag", c["keep"] is bool and c["keep"])
	_check("a key it does not know is kept", c["my_note"] == "hello")
	var w := RuinModel.clean_world({})
	_check("a blank world is off and complete", not w["on"] and w.size() == RuinModel.WORLD_DEFAULTS.size())
	_check("blank records", RuinModel.is_blank({}) and RuinModel.is_blank({"fire": 0.0, "note": 1}) and RuinModel.is_blank({"keep": false}))
	_check("not blank", not RuinModel.is_blank({"keep": true}) and not RuinModel.is_blank({"years": 0.0}) and not RuinModel.is_blank({"wind": 0.2}))


func _test_resolve() -> void:
	var world := RuinModel.clean_world({"on": true, "years": 40.0, "verdancy": 0.9, "fire": 0.2})
	var e := RuinModel.effective(world, {}, 2026.0)
	_check("a plain house follows the world", e["years"] == 40.0 and e["any"])
	_check("keep stops everything", not RuinModel.effective(world, {"keep": true, "years": 90.0, "fire": 1.0}, 2026.0)["any"])
	e = RuinModel.effective(world, {"years": 3.0}, 2026.0)
	_check("its own years win, the rest is the world's", e["years"] == 3.0 and e["verdancy"] == 0.9)
	e = RuinModel.effective(world, {"abandoned_y": 2016.0}, 2026.0)
	_check("its own year counts from the clock", _near(e["years"], 10.0))
	e = RuinModel.effective(world, {"fire": 0.1}, 2026.0)
	_check("the larger damage wins", _near(e["dmg"]["fire"], 0.2))
	e = RuinModel.effective(world, {"wind": 0.8}, 2026.0)
	_check("damages of two kinds both show", _near(e["dmg"]["wind"], 0.8) and _near(e["dmg"]["fire"], 0.2))
	var off := RuinModel.clean_world({"years": 40.0, "fire": 1.0})
	_check("a world switched off ruins nothing", not RuinModel.effective(off, {}, 2026.0)["any"])
	_check("a house's own record shows in a world that is off", RuinModel.effective(off, {"years": 20.0}, 2026.0)["years"] == 20.0)
	e = RuinModel.effective(off, {"flood_m": 1.0, "damage_y": 2030.0}, 2026.0)
	_check("a flood that has not come yet", not e["any"])
	e = RuinModel.effective(off, {"flood_m": 1.0, "damage_y": 2011.0}, 2026.0)
	_check("a flood 15 years ago", e["any"] and _near(e["dmg"]["age"], 15.0))
	var region := {"years": 60.0, "verdancy": 0.2, "fire": 0.5}
	var m := RuinModel.merge_own(region, {"abandoned_y": 2020.0, "fire": 0.3, "wind": 0.4})
	_check("a house over its region: its own date", not m.has("years") and m["abandoned_y"] == 2020.0)
	_check("a house over its region: the rest is the region's", m["verdancy"] == 0.2 and m["fire"] == 0.5 and m["wind"] == 0.4)
	_check("no region: the house alone", RuinModel.merge_own({}, {"years": 5.0}) == {"years": 5.0})


func _test_pack() -> void:
	_check("no record packs to exactly nothing", RuinModel.pack({}) == Color(0, 0, 0, 0) and RuinModel.unpack(Color(0, 0, 0, 0)).is_empty())
	_check("nor does an empty one", RuinModel.pack({"fire": 0.0}) == Color(0, 0, 0, 0))
	var recs := [
		{"years": 72.5}, {"years": 0.0}, {"abandoned_y": 1987.4}, {"keep": true},
		{"years": 12.0, "verdancy": 0.3, "pace": 2.1}, {"verdancy": 1.0}, {"pace": 0.25},
		{"fire": 1.0, "flood_m": 6.2, "quake": 1.0, "wind": 1.0},
		{"flood_m": 1.4, "damage_y": 2011.5}, {"wind": 0.5, "years": 500.0, "verdancy": 0.0, "pace": 3.0},
	]
	var step := {"verdancy": 1.0 / 62.0, "pace": 2.75 / 62.0, "fire": 1.0 / 62.0, "flood_m": 6.2 / 62.0,
		"quake": 1.0 / 62.0, "wind": 1.0 / 62.0, "years": 0.001, "abandoned_y": 0.001, "damage_y": 0.001}
	for r: Dictionary in recs:
		var back := RuinModel.unpack(_f32(RuinModel.pack(r)))
		var same := true
		for k: String in r:
			if k == "keep":
				same = same and back.get("keep", false)
			else:
				same = same and back.has(k) and absf(float(back[k]) - float(r[k])) <= float(step[k]) + 1e-4
		same = same and back.size() == r.size()
		_check("there and back: %s" % str(r), same, str(back))
	var c := RuinModel.pack({"years": 5.0}, true)
	_check("a house joined to another does not lean", int(floorf(c.g)) & RuinModel.F_NO_LEAN != 0)
	_check("undated damage says so", RuinModel.pack({"fire": 0.5}).a == RuinModel.UNDATED)


## Through the mesh's 32-bit floats.
func _f32(c: Color) -> Color:
	var p := PackedFloat32Array([c.r, c.g, c.b, c.a])
	return Color(p[0], p[1], p[2], p[3])


func _test_globals() -> void:
	var w := RuinModel.clean_world({"on": true, "years": 25.0, "verdancy": 0.95, "flood_m": 1.2, "pace": 1.5})
	var v := RuinModel.world_vecs(w, 2026.5, 0.7, 2, true, true)
	_check("the world's condition", v["ruin_world"].is_equal_approx(Vector4(25.0, 0.95, 26.5, 1.0)))
	_check("the world's damage", v["ruin_damage"].is_equal_approx(Vector4(0.0, 1.2, 0.0, 0.0)))
	_check("how it is drawn", v["ruin_look"].is_equal_approx(Vector4(1.5, 0.7, 2.0, 1.0)))
	var z := RuinModel.world_vecs(w, 2026.5, 0.7, 2, true, false)
	_check("not active: all zero", z["ruin_world"] == Vector4.ZERO and z["ruin_damage"] == Vector4.ZERO and z["ruin_look"] == Vector4.ZERO)
	w["on"] = false
	v = RuinModel.world_vecs(w, 2026.5, 0.7, 2, true, true)
	_check("a world switched off still draws single ruins", v["ruin_world"].x == 0.0 and v["ruin_world"].w == 1.0 and v["ruin_damage"] == Vector4.ZERO)


func _square(x: float, z: float, h: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(x - h, z - h), Vector2(x + h, z - h), Vector2(x + h, z + h), Vector2(x - h, z + h)])


func _test_layer() -> void:
	var l := RuinLayer.new()
	var log := {"world": 0, "baked": [], "all": 0}
	l.world_changed.connect(func() -> void: log["world"] += 1)
	l.baked_changed.connect(func(tags: PackedStringArray, all: bool) -> void:
		if all:
			log["all"] += 1
		else:
			log["baked"].append_array(Array(tags)))
	_check("a new layer needs no look", not l.needs_look(2026.0) and not l.has_own() and l.bake_sig() == "0")
	_check("the world record moves", l.set_world(RuinModel.preset("abandoned_verdant")) and log["world"] == 1 and l.needs_look(2026.0))
	_check("the same again moves nothing", not l.set_world({"years": 25.0}) and log["world"] == 1)
	_check("the world is not baked", l.bake_sig() == "0")
	var later := RuinLayer.new()
	later.set_world({"on": true, "mode": "date", "abandoned_y": 2030.0})
	_check("a date still ahead draws nothing yet", not later.needs_look(2026.0) and later.needs_look(2031.0))
	_check("one house", l.set_building("bldg_1_2", {"years": 80.0}) and log["baked"] == ["bldg_1_2"])
	var sig := l.bake_sig()
	_check("the signature moves with it", sig != "0")
	_check("the same house again: nothing", not l.set_building("bldg_1_2", {"years": 80.0}) and l.bake_sig() == sig)
	_check("{} takes it back", l.set_building("bldg_1_2", {}) and l.bake_sig() == "0" and not l.set_building("bldg_1_2", {}))
	_check("no tag, no record", not l.set_building("", {"years": 3.0}))
	_check("a region", l.paint_region(_square(0, 0, 50), {"years": 60.0}) and log["all"] == 1)
	_check("a house in it", l.own_for("a", Vector2(10, 10)) == {"years": 60.0} and l.own_for("a", Vector2(90, 10)).is_empty())
	l.paint_region(_square(0, 0, 20), {"years": 5.0})
	_check("a later outline lies over the earlier", l.own_for("a", Vector2(10, 10))["years"] == 5.0 and l.own_for("a", Vector2(40, 10))["years"] == 60.0)
	l.paint_region(_square(0, 0, 8), {})
	_check("erasing", l.own_for("a", Vector2(2, 2)).is_empty() and l.own_for("a", Vector2(10, 10))["years"] == 5.0)
	l.set_building("a", {"wind": 0.5})
	_check("a house's own over its region", l.own_for("a", Vector2(40, 10)) == {"years": 60.0, "wind": 0.5})
	_check("undo a region", l.undo_region() and l.own_for("b", Vector2(2, 2))["years"] == 5.0)
	_check("undo the rest", l.undo_region() and l.undo_region() and l.regions.is_empty() and not l.undo_region())
	_check("too small to be a region", not l.paint_region(_square(0, 0, 0.5), {"years": 5.0}))
	_check("nothing to erase", not l.paint_region(_square(0, 0, 9), {}))
	for i in RuinLayer.MAX_REGIONS + 5:
		l.paint_region(_square(i * 10.0, 0, 4), {"years": 1.0 + i})
	_check("at most %d regions, the newest kept" % RuinLayer.MAX_REGIONS, l.regions.size() == RuinLayer.MAX_REGIONS
		and l.own_for("b", Vector2(2040, 0)).get("years", 0.0) == 205.0)


func _test_layer_file() -> void:
	_check("the file is a world file", RuinLayer.path_for(8.4321, 1.5).contains("ruins"))
	var dir := "user://ruins_selftest"
	DirAccess.make_dir_recursive_absolute(dir)
	var p := dir + "/ruins.json"
	var l := RuinLayer.new()
	l.load_from(p)
	_check("no file: nothing is ruined", not l.needs_look(2026.0))
	l.set_world({"on": true, "years": 70.0, "verdancy": 0.05, "fire": 0.5})
	l.paint_region(_square(100, -40, 30), {"years": 12.0, "pace": 2.0})
	l.paint_region(_square(100, -40, 5), {})
	l.set_building("bldg_7_-3", {"flood_m": 1.25, "damage_y": 2011.0})
	var fv := PackedFloat32Array()
	fv.resize(16)
	fv[5] = 40.0
	l.fields = [RuinDamage.encode("storm:a", "wind", 2030.0, fv, 4, 100.0, Vector2.ZERO), {"cause": "wind"}]
	_check("unsaved work is known", l.dirty)
	l.save()
	_check("saved", not l.dirty and FileAccess.file_exists(p))
	var b := RuinLayer.new()
	b.load_from(p)
	_check("the world comes back", b.world == l.world, str(b.world))
	_check("the regions come back", b.regions.size() == 2 and b.own_for("x", Vector2(120, -40)) == {"years": 12.0, "pace": 2.0}
		and b.own_for("x", Vector2(100, -40)).is_empty())
	_check("the house comes back", b.buildings == l.buildings, str(b.buildings))
	_check("storms' stamps are kept", b.fields.size() == 1 and str(b.fields[0]["id"]) == "storm:a"
		and _near(RuinDamage.decode(b.fields[0])[5], 40.0, 0.2), str(b.fields))
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_string('{"v":9,"future":{"a":1},"world":{"years":"old","on":true,"pace":1e9},"regions":[5,{"poly":[[0,0]],"rec":{}},{"poly":[["x",1],[0,0],[9,0],[9,9]],"rec":{"years":4}}],"buildings":{"a":3,"b":{"years":-4},"c":{}}}')
	f.close()
	var g := RuinLayer.new()
	g.load_from(p)
	_check("a damaged file loads what is good", g.world["years"] == 0.0 and g.world["pace"] == 3.0 and g.regions.size() == 1
		and g.buildings.keys() == ["b"] and g.buildings["b"]["years"] == 0.0, str(g.buildings))
	g.save()
	_check("a newer file's keys are kept", FileAccess.get_file_as_string(p).contains("future"))
	f = FileAccess.open(p, FileAccess.WRITE)
	f.store_string("not json")
	f.close()
	g.load_from(p)
	_check("rubbish: nothing is ruined", not g.needs_look(2026.0) and not g.has_own())
	DirAccess.remove_absolute(p)
	DirAccess.remove_absolute(dir)


func _test_materials() -> void:
	var want := {BuildingBuilder.WallMode.LAP: 0, BuildingBuilder.WallMode.TRAILER: 0, BuildingBuilder.WallMode.CORRUGATED: 3,
		BuildingBuilder.WallMode.PLYWOOD: 0, BuildingBuilder.WallMode.STUCCO: 1, BuildingBuilder.WallMode.BRICK: 2,
		BuildingBuilder.WallMode.BATTEN: 0, BuildingBuilder.WallMode.SHINGLE: 0, BuildingBuilder.WallMode.STONE: 2}
	var ok := true
	for m: int in want:
		ok = ok and RuinModel.wall_mat(m) == want[m]
	_check("what each wall is made of", ok and want.size() == BuildingBuilder.WallMode.size(), str(BuildingBuilder.WallMode))
	var r := BuildingStylePacks.ROOF_MAT_ALPHA
	_check("what each roof is made of", RuinModel.roof_class(r["flat"]) == 0 and RuinModel.roof_class(r["fascia"]) == 1
		and RuinModel.roof_class(r["tile"]) == 2 and RuinModel.roof_class(r["metal"]) == 3 and RuinModel.roof_class(r["shingle"]) == 4)


# ---------------------------------------------------- the shaders, as text ----

func _read(p: String) -> String:
	return FileAccess.get_file_as_string(p)


## The numbers of one RL_ constant, whatever its shape (float, vec2, array).
func _rl(text: String, name: String) -> Array:
	var m := RegEx.create_from_string("const\\s+\\w+\\s+%s(?:\\[\\d\\])?\\s*=\\s*([^;]+);" % name).search(text)
	if m == null:
		return []
	var out: Array = []
	var body := m.get_string(1).replace("vec2", "")
	for n in RegEx.create_from_string("-?\\d+(?:\\.\\d+)?").search_all(body):
		out.append(float(n.get_string()))
	return out


func _test_shader_mirror() -> void:
	var inc := _read(INC)
	_check("the include is there", inc.length() > 2000)
	var want := {
		"YEARS_MAX": RuinModel.YEARS_MAX, "PACE_MIN": RuinModel.PACE_MIN, "PACE_MAX": RuinModel.PACE_MAX,
		"FLOOD_MAX_M": RuinModel.FLOOD_MAX_M, "UNDATED": RuinModel.UNDATED, "GRIME": RuinModel.GRIME,
		"PEEL_K": RuinModel.PEEL_K, "PEEL_A": RuinModel.PEEL_A, "PEEL_B": RuinModel.PEEL_B,
		"MOSS": RuinModel.MOSS, "MOSS_METAL": RuinModel.MOSS_METAL, "RUST": RuinModel.RUST,
		"RUST_OTHER": RuinModel.RUST_OTHER, "CRACK": RuinModel.CRACK, "CRACK_K": RuinModel.CRACK_K,
		"GLASS": RuinModel.GLASS, "GLASS_MAX": RuinModel.GLASS_MAX, "ROOF_A": RuinModel.ROOF_A,
		"ROOF_B": RuinModel.ROOF_B, "SAG": RuinModel.SAG, "SAG_OTHER": RuinModel.SAG_OTHER,
		"WALL_A": RuinModel.WALL_A, "WALL_B": RuinModel.WALL_B, "VINE": RuinModel.VINE,
		"LEAN_MAX_DEG": RuinModel.LEAN_MAX_DEG, "SOOT_TAU_Y": RuinModel.SOOT_TAU_Y,
		"SOOT_MIN": RuinModel.SOOT_MIN, "FLOOD_TAU_Y": RuinModel.FLOOD_TAU_Y,
		"FLOOD_MIN": RuinModel.FLOOD_MIN, "DARK_YEARS": RuinModel.DARK_YEARS}
	for k: String in want:
		var w: Array = want[k] if want[k] is Array else [want[k]]
		var got := _rl(inc, "RL_" + k)
		var same := got.size() == w.size()
		for i in mini(got.size(), w.size()):
			same = same and _near(got[i], float(w[i]))
		_check("shader mirror: RL_%s" % k, same, "%s, want %s" % [got, w])
	_check("shader mirror: every constant is checked",
		RegEx.create_from_string("const\\s+\\w+\\s+RL_").search_all(inc).size() == want.size())
	_check("shader mirror: the glow's own dark-from year",
		_rl(_read("res://core/terrain/building_glow.gdshader"), "RL_DARK_YEARS") == [RuinModel.DARK_YEARS])
	for f: Array in [["& 8)", RuinModel.F_KEEP], ["& 1)", RuinModel.F_YEARS], ["& 2)", RuinModel.F_FIXED],
			["& 4)", RuinModel.F_VERDANCY], ["& 16)", RuinModel.F_PACE]]:
		_check("shader mirror: flag %d" % f[1], inc.contains(f[0]) and str(f[0]) == "& %d)" % f[1])


func _test_shader_wiring() -> void:
	var inc := RegEx.create_from_string("//[^\n]*").sub(_read(INC), "", true)
	var loose: Array = []
	for m in RegEx.create_from_string("\\b(?:float|int|bool|vec2|vec3|vec4)\\s+(\\w+)").search_all(inc):
		var nm := m.get_string(1)
		# Locals of one function cannot clash; file-scope names and whatever the
		# including shaders declare can.
		if RegEx.create_from_string("(?m)^(?:const |uniform |global uniform )?\\w+\\s+%s\\s*[(=\\[:;]" % nm).search(inc) != null \
				and not (nm.begins_with("rl_") or nm.begins_with("RL_") or nm.begins_with("RLK_") or nm.begins_with("ruin_")):
			loose.append(nm)
	_check("every file-scope name in the include is prefixed", loose.is_empty(), str(loose))
	_check("its noise has no sine hash", inc.contains("rl_noise") and not inc.contains("43758") and not inc.contains("sin("))
	_check("no instance uniforms", not inc.contains("instance uniform"))
	var project := _read("res://project.godot")
	for g: String in RuinRuntime.GLOBALS:
		_check("global %s is declared, all zero" % g, project.contains(
			"%s={\n\"type\": \"vec4\",\n\"value\": Vector4(0, 0, 0, 0)\n}" % g) and inc.contains("global uniform vec4 %s;" % g))
	for p: String in ["building_wall", "building_roof"]:
		var src := _read("res://core/terrain/%s.gdshader" % p)
		# One shader for the plain and the ruined street (a second building shader
		# cost 2 ms of GPU on a dense street): no define, the look behind one flat branch.
		_check("%s: the look is in the shader itself, behind the ruined flag" % p, src.contains(INC)
			and not src.contains("RUIN_LOOK") and src.count("if (rl_d.w > 0.5") >= 2)
		var plain := RegEx.create_from_string("//[^\n]*").sub(src, "", true)
		var bare := _discards_outside(plain, "rl_d.w > 0.5")
		_check("%s: nothing is cut away unless the house is ruined" % p, bare == 0 and plain.contains("discard")
			and plain.contains("ruin_look.w > 0.5"), "%d discard(s) outside" % bare)
		# A parameter or file-scope name of the include named like one of the shader's own.
		var clash: Array = []
		for m in RegEx.create_from_string("(?m)^\\s*(?:global\\s+)?(?:uniform|varying|const)\\s+(?:flat\\s+)?\\w+\\s+(\\w+)").search_all(plain):
			if RegEx.create_from_string("\\b%s\\b" % m.get_string(1)).search(inc) != null:
				clash.append(m.get_string(1))
		_check("%s: no name shared with the include" % p, clash.is_empty(), str(clash))
	var wall := BuildingBuilder.make_wall_material() as ShaderMaterial
	var roof := BuildingBuilder.make_roof_material() as ShaderMaterial
	_check("new materials do not take the look", wall.shader == BuildingBuilder.WALL_SHADER
		and roof.shader == BuildingBuilder.ROOF_SHADER and not BuildingBuilder.has_ruin_look(wall))
	wall.set_shader_parameter("snow_amount", 0.4)
	BuildingBuilder.set_ruin_look(wall, true)
	BuildingBuilder.set_ruin_look(roof, true)
	_check("ruined: the same shader, the settings kept", wall.shader == BuildingBuilder.WALL_SHADER
		and roof.shader == BuildingBuilder.ROOF_SHADER and BuildingBuilder.has_ruin_look(wall) and BuildingBuilder.has_ruin_look(roof)
		and wall.get_shader_parameter("snow_amount") == 0.4 and wall.get_shader_parameter("ruin_receive") == 1.0)
	_check("only the wall and roof shaders are building shaders", BuildingBuilder.is_building_shader(BuildingBuilder.WALL_SHADER)
		and BuildingBuilder.is_building_shader(BuildingBuilder.ROOF_SHADER) and not BuildingBuilder.is_building_shader(Shader.new())
		and not BuildingBuilder.is_building_shader(null))
	BuildingBuilder.set_ruin_look(wall, false)
	_check("and back", not BuildingBuilder.has_ruin_look(wall) and wall.get_shader_parameter("ruin_receive") == 0.0)
	var other := ShaderMaterial.new()
	other.shader = Shader.new()
	BuildingBuilder.set_ruin_look(other, true)
	_check("another material is left alone", not BuildingBuilder.has_ruin_look(other))
	var t0 := Time.get_ticks_msec()
	var img := RuinModel.noise_image()
	var took := Time.get_ticks_msec() - t0
	var mean := [0.0, 0.0, 0.0, 0.0]
	var seam := 0.0
	var px := RuinModel.NOISE_PX
	for y in px:
		for x in px:
			var c := img.get_pixel(x, y)
			for k in 4:
				mean[k] += c[k] / float(px * px)
		seam = maxf(seam, absf(img.get_pixel(0, y).r - img.get_pixel(px - 1, y).r))
		seam = maxf(seam, absf(img.get_pixel(y, 0).g - img.get_pixel(y, px - 1).g))
	_check("the look's noise: four fields about 0.5, seamless, the same every time", img.get_data() == RuinModel.noise_image().get_data()
		and mean.all(func(m: float) -> bool: return absf(m - 0.5) < 0.02) and seam < 0.08
		and img.get_pixel(5, 9).r != img.get_pixel(5, 9).g, "means %s seam %.3f, %d ms" % [mean, seam, took])
	_check("shader mirror: the noise's size", _rl(_read(INC), "RLK_TEX_PX") == [float(RuinModel.NOISE_PX)]
		and wall.get_shader_parameter("ruin_noise") == BuildingBuilder.ruin_noise_texture())
	# A sun and shade study must measure whole houses.
	var rt := _read("res://core/ruins/ruin_runtime.gd")
	var study := _read("res://core/solaraccess/solar_access_study.gd")
	_check("a sun and shade study switches the missing parts off", rt.contains("not study_running()")
		and study.contains("add_to_group(\"%s\")" % RuinRuntime.STUDY_GROUP)
		and study.count("call_group(\"%s\", \"refresh\")" % RuinRuntime.GROUP) >= 3)
	var free := RuinModel.world_vecs({"on": true, "years": 300.0}, 2026.0, 0.5, 2, false, true)
	var cut := RuinModel.world_vecs({"on": true, "years": 300.0}, 2026.0, 0.5, 2, true, true)
	_check("the geometry switch is the look's w", (free["ruin_look"] as Vector4).w == 0.0 and (cut["ruin_look"] as Vector4).w == 1.0
		and free["ruin_world"] == cut["ruin_world"])


## How many `discard`s in `src` stand outside every `if (...)` whose condition holds `need`.
func _discards_outside(src: String, need: String) -> int:
	var stack: Array = []
	var last := 0
	var bad := 0
	var i := 0
	while i < src.length():
		var ch := src[i]
		if ch == "{":
			stack.append(src.substr(last, i - last))
			last = i + 1
		elif ch == "}":
			stack.pop_back()
			last = i + 1
		elif ch == ";":
			last = i + 1
		elif src.substr(i, 7) == "discard":
			var ok := false
			for c: String in stack:
				ok = ok or c.contains(need)
			if not ok:
				bad += 1
			i += 6
		i += 1
	return bad


func _test_runtime_helpers() -> void:
	var poly := PackedVector2Array([Vector2(396, 2), Vector2(403.6, 2), Vector2(403.6, 9), Vector2(396, 9)])
	var tag := BuildingBuilder.building_tag(poly)
	var keys := RuinRuntime.blocks_of_tags(PackedStringArray([tag]))
	_check("a house on a block's edge: its block is found", keys.has(BuildingBuilder.block_of(poly)) and keys.size() <= 4, "%s %s" % [tag, keys])
	_check("a house inside a block: that block alone", RuinRuntime.blocks_of_tags(PackedStringArray(["bldg_-120_55"])).keys() == [Vector2i(-1, 0)])


# ---------------------------------------------------------------- ground ----

const GROUND_INC := "res://core/ruins/ruin_ground.gdshaderinc"


func _test_ground() -> void:
	_check("mask size: a small square gets the minimum", RuinGround.px_for(100.0, 2) == RuinGround.MIN_PX)
	_check("mask size: 2 m texels", RuinGround.px_for(1500.0, 2) == 750)
	_check("mask size: Low is capped at 1024, High at 2048",
		RuinGround.px_for(6000.0, 0) == 1024 and RuinGround.px_for(6000.0, 2) == 2048)
	_check("a preset's region record", RuinModel.region_rec("lived_in") == {"keep": true}
		and RuinModel.region_rec("none").is_empty() and RuinModel.region_rec("nope").is_empty())
	var rec := RuinModel.region_rec("long_abandoned_verdant")
	_check("an aged preset's record", _near(float(rec["years"]), 70.0) and _near(float(rec["verdancy"]), 0.95)
		and RuinModel.pack(rec) != Color(0.0, 0.0, 0.0, 0.0))
	# A toy street: 2 m texels over 128 m, a road along x, one house, one far road.
	var road := {"points": PackedVector2Array([Vector2(-40, 0), Vector2(40, 0)]), "half_width_m": 4.0}
	var far := {"points": PackedVector2Array([Vector2(900, 0), Vector2(1000, 0)]), "half_width_m": 4.0}
	var house := PackedVector2Array([Vector2(20, 10), Vector2(30, 10), Vector2(30, 20), Vector2(20, 20)])
	var tag := BuildingBuilder.building_tag(house)
	var rmin := Vector2(-64, -64)
	var res := RuinGround.build([road, far], [{"points": house}], [], {}, rmin, 128.0, 64)
	_check("mask: only what is in the square is drawn", int(res["segments"]) == 1 and int(res["houses"]) == 1)
	_check("mask: the road's middle is paved", RuinGround.sample(res, Vector2(0, 0))["paved"] > 0.95)
	_check("mask: its shoulder is paved up to its half width", RuinGround.sample(res, Vector2(0, 3.0))["paved"] > 0.9)
	_check("mask: beside it, not", RuinGround.sample(res, Vector2(0, 8.0))["paved"] == 0.0)
	_check("mask: past its end, not", RuinGround.sample(res, Vector2(56, 0))["paved"] == 0.0)
	var odd := {"points": PackedVector2Array([Vector2(-40, 0), Vector2(40, 0)]), "half_width_m": 3.3}
	var r_odd := RuinGround.build([odd], [], [], {}, rmin, 128.0, 64)
	var edge := 0.0
	for z in range(-6, 7):
		var v: float = RuinGround.sample(r_odd, Vector2(0.0, float(z) + 0.5))["paved"]
		if v > 0.02 and v < 0.98:
			edge = v
	_check("mask: the road's edge is anti-aliased", edge > 0.0)
	_check("mask: the house's inside is all apron", RuinGround.sample(res, Vector2(25, 15))["apron"] > 0.97)
	var a1: float = RuinGround.sample(res, Vector2(25, 22.5))["apron"]
	var a2: float = RuinGround.sample(res, Vector2(25, 21.0))["apron"]
	_check("mask: the apron fades with distance", a2 > a1 and a1 > 0.0 and a2 < 1.0, "%f %f" % [a1, a2])
	_check("mask: past the apron, nothing", RuinGround.sample(res, Vector2(25, 28.0))["apron"] == 0.0)
	_check("mask: no region, no record anywhere", RuinGround.sample(res, Vector2(25, 15))["id"] == 0 and int(res["rows"]) == 1)
	# A region over the east half, an eraser over a patch of it, and a house record.
	var east := PackedVector2Array([Vector2(0, -60), Vector2(60, -60), Vector2(60, 60), Vector2(0, 60)])
	var patch := PackedVector2Array([Vector2(40, -60), Vector2(60, -60), Vector2(60, 0), Vector2(40, 0)])
	var regions := [{"poly": east, "rec": rec}, {"poly": patch, "rec": {}}]
	var r2 := RuinGround.build([road], [{"points": house}], regions, {}, rmin, 128.0, 64)
	var at_e: Dictionary = RuinGround.sample(r2, Vector2(10, 30))
	_check("mask: a region's ground carries its row", int(at_e["id"]) > 0 and int(at_e["id"]) < r2["rows"])
	_check("mask: the row holds the packed record", (at_e["own"] as Color).is_equal_approx(_f32(RuinModel.pack(rec))))
	_check("mask: outside the region is the world's", RuinGround.sample(r2, Vector2(-10, 30))["id"] == 0)
	_check("mask: an eraser later in the order takes it back", RuinGround.sample(r2, Vector2(50, -30))["id"] == 0)
	_check("mask: the road in the region has its row", RuinGround.sample(r2, Vector2(20, 0))["id"] == at_e["id"])
	_check("mask: the house in the region has its row", RuinGround.sample(r2, Vector2(25, 15))["id"] == at_e["id"])
	var own := {"keep": true}
	var r3 := RuinGround.build([road], [{"points": house}], regions, {tag: own}, rmin, 128.0, 64)
	var at_h: Dictionary = RuinGround.sample(r3, Vector2(25, 15))
	_check("mask: a house's own record gets its own row (and keeps the region's rest)",
		int(at_h["id"]) > 0 and int(at_h["id"]) != int(RuinGround.sample(r3, Vector2(10, 30))["id"])
		and (at_h["own"] as Color).is_equal_approx(_f32(RuinModel.pack(RuinModel.merge_own(rec, own)))))
	var same := RuinGround.build([road], [{"points": house}], regions, {}, rmin, 128.0, 64)
	_check("mask: the same input gives the same bytes", same["tex"] == r2["tex"] and same["table"] == r2["table"])
	# Berlin has ~70,000 roads: those outside the square must cost almost nothing.
	var many: Array = []
	for i in 20000:
		many.append({"points": PackedVector2Array([Vector2(500 + i, 500), Vector2(520 + i, 530)]), "half_width_m": 4.0})
	var t0 := Time.get_ticks_msec()
	var big := RuinGround.build(many, [], [], {}, rmin, 128.0, 64)
	_check("mask: 20,000 roads outside the square are skipped fast", int(big["segments"]) == 0
		and Time.get_ticks_msec() - t0 < 1500, "%d ms" % (Time.get_ticks_msec() - t0))
	var cols := 0
	var recs: Dictionary = {}
	for i in 300:
		recs["bldg_%d_%d" % [i, 0]] = {"years": float(i + 1)}
	var polys: Array = []
	for i in 300:
		polys.append({"points": PackedVector2Array([Vector2(i * 0.2 - 30, 40), Vector2(i * 0.2 - 29, 40), Vector2(i * 0.2 - 29, 41), Vector2(i * 0.2 - 30, 41)])})
	var many_rows := RuinGround.build([], polys, [], recs, rmin, 128.0, 64)
	cols = int(many_rows["rows"])
	_check("mask: the table never has more than 256 columns", cols <= RuinGround.TABLE_W)


func _test_ground_shader() -> void:
	var raw := _read(GROUND_INC)
	var inc := RegEx.create_from_string("//[^\n]*").sub(raw, "", true)
	_check("ground include is there", raw.length() > 3000)
	var shared := {"YEARS_MAX": RuinModel.YEARS_MAX, "PACE_MIN": RuinModel.PACE_MIN, "PACE_MAX": RuinModel.PACE_MAX,
		"FLOOD_MAX_M": RuinModel.FLOOD_MAX_M, "UNDATED": RuinModel.UNDATED, "GRIME": RuinModel.GRIME,
		"MOSS": RuinModel.MOSS, "VINE": RuinModel.VINE, "SOOT_TAU_Y": RuinModel.SOOT_TAU_Y,
		"SOOT_MIN": RuinModel.SOOT_MIN, "FLOOD_TAU_Y": RuinModel.FLOOD_TAU_Y, "FLOOD_MIN": RuinModel.FLOOD_MIN}
	for k: String in shared:
		var w: Array = shared[k] if shared[k] is Array else [shared[k]]
		var got := _rl(raw, "RG_" + k)
		var ok := got.size() == w.size()
		for i in mini(got.size(), w.size()):
			ok = ok and _near(got[i], float(w[i]))
		_check("ground mirror: RG_%s" % k, ok, "%s want %s" % [got, w])
	for f: Array in [["& 8)", RuinModel.F_KEEP], ["& 1)", RuinModel.F_YEARS], ["& 2)", RuinModel.F_FIXED],
			["& 4)", RuinModel.F_VERDANCY], ["& 16)", RuinModel.F_PACE]]:
		_check("ground mirror: flag %d" % f[1], inc.contains(f[0]) and str(f[0]) == "& %d)" % f[1])
	_check("ground: the table's width is the mask's", inc.contains("texelFetch(ruin_table_tex") and RuinGround.TABLE_W == 256)
	var loose: Array = []
	for m in RegEx.create_from_string("(?m)^(?:const |global uniform |uniform )?(?:float|int|bool|vec2|vec3|vec4|sampler2D|void)\\s+(\\w+)").search_all(inc):
		var nm := m.get_string(1)
		if not (nm.begins_with("rg_") or nm.begins_with("RG_") or nm.begins_with("ruin_")):
			loose.append(nm)
	_check("ground: every file-scope name is prefixed", loose.is_empty(), str(loose))
	_check("ground: no mask, no ruin, no receive means no change",
		inc.contains("ruin_ground_rect.w < 0.5 || ruin_ground_receive < 0.5 || ruin_world.w < 0.5"))
	_check("ground: no sine hash", not inc.contains("sin("))
	_check("ground: world years come from the global, the mask holds no years",
		inc.contains("ruin_world.x") and not inc.contains("texelFetch(ruin_ground_tex, ti, 0).r"))
	var body := _read("res://core/terrain/terrain_detail_body.gdshaderinc")
	var i_ffl := body.find("ffl_apply(col")
	var i_rg := body.find("rg_apply(col")
	var i_moss := body.find("moss_strength > 0.001 && moss_rect")
	_check("terrain: the ground ruin is laid after the forest floor and before the moss",
		i_ffl > 0 and i_rg > i_ffl and i_moss > i_rg and body.contains("ruin_ground.gdshaderinc"))
	var proj := _read("res://project.godot")
	_check("project: the three ground globals are declared",
		proj.contains("ruin_ground_rect={") and proj.contains("ruin_ground_tex={") and proj.contains("ruin_table_tex={"))
	var sh := load("res://core/terrain/terrain_detail.gdshader") as Shader
	_check("the terrain shader parses with the ruin ground in it",
		sh != null and sh.get_shader_uniform_list().size() > 10 and not sh.get_shader_uniform_list().is_empty())
	var sh2 := load("res://core/terrain/terrain_detail_no_sdfgi.gdshader") as Shader
	_check("so does the no-SDFGI one", sh2 != null and sh2.get_shader_uniform_list().size() > 10)

# ------------------------------------------------------- Phase 4b: plants ----

func _street_input(world: Dictionary, regions: Array = [], recs: Dictionary = {}, caps: Dictionary = {}) -> Dictionary:
	var houses: Array = []
	for i in 6:
		for j in 3:
			var o := Vector2(float(i) * 22.0, 14.0 + float(j) * 22.0)
			houses.append({"points": PackedVector2Array([o, o + Vector2(12, 0), o + Vector2(12, 10), o + Vector2(0, 10)])})
	var roads := [{"points": PackedVector2Array([Vector2(-20, 4), Vector2(150, 4)]), "half_width_m": 4.0}]
	return {"houses": houses, "roads": roads, "regions": regions, "recs": recs, "world": world, "now_y": 2026.0,
		"centre": Vector2(60, 30), "radius": 200.0, "seed": 5, "caps": caps if not caps.is_empty() else {"woody": 6000, "grass": 20000, "rubble": 4000},
		"trees": PackedStringArray(["birch", "alder"]), "shrubs": PackedStringArray(["blackberry"])}


func _test_succession() -> void:
	var a := RuinSuccession.h01(3, 4, 5)
	_check("the hash is steady and 0..1", a == RuinSuccession.h01(3, 4, 5) and a >= 0.0 and a < 1.0 and a != RuinSuccession.h01(3, 4, 6))
	var lo := 1.0
	var hi := 0.0
	for i in 400:
		var v := RuinSuccession.h01(i, i * 7, 1)
		lo = minf(lo, v)
		hi = maxf(hi, v)
	_check("the hash spreads over 0..1", lo < 0.05 and hi > 0.95, "%f %f" % [lo, hi])
	_check("verdancy in four steps", RuinSuccession.verdancy_step(0.0) == 0 and RuinSuccession.verdancy_step(0.34) == 1 \
		and RuinSuccession.verdancy_step(0.7) == 2 and RuinSuccession.verdancy_step(1.0) == 3)
	_check("more verdancy keeps more", RuinSuccession.keep_share(0) < RuinSuccession.keep_share(1) \
		and RuinSuccession.keep_share(2) < RuinSuccession.keep_share(3) and RuinSuccession.keep_share(3) == 1.0)
	for r: float in [0.0, 0.5, 0.999]:
		var g := RuinSuccession.delay_for(RuinSuccession.KIND_GRASS, RuinSuccession.WHERE_RIM, r)
		var sh := RuinSuccession.delay_for(RuinSuccession.KIND_SHRUB, RuinSuccession.WHERE_RIM, r)
		var t := RuinSuccession.delay_for(RuinSuccession.KIND_TREE, RuinSuccession.WHERE_RIM, r)
		_check("delays by kind %.2f" % r, g >= 1.0 and g <= 4.0 and sh >= 4.0 and sh <= 12.0 and t >= 8.0 and t <= 25.0, "%f %f %f" % [g, sh, t])
		for k in 3:
			_check("inside a footprint nothing before 40 years (%d, %.2f)" % [k, r],
				RuinSuccession.delay_for(k, RuinSuccession.WHERE_INSIDE, r) >= 40.0)
		_check("a road's middle is slower than its edge", RuinSuccession.delay_for(0, RuinSuccession.WHERE_ROAD_MIDDLE, r) \
			> RuinSuccession.delay_for(0, RuinSuccession.WHERE_ROAD_EDGE, r))
	var births := PackedFloat32Array([0.5, 1.0, 1.0, 2.5, 9.0])
	_check("born_count: none before the first", RuinSuccession.born_count(births, 0.2) == 0)
	_check("born_count: ties count", RuinSuccession.born_count(births, 1.0) == 3)
	_check("born_count: all after the last", RuinSuccession.born_count(births, 99.0) == 5)
	_check("born_count: empty", RuinSuccession.born_count(PackedFloat32Array(), 5.0) == 0)
	_check("ascending test", RuinSuccession.is_ascending(births) and not RuinSuccession.is_ascending(PackedFloat32Array([2.0, 1.0])))
	var y1 := RuinSuccession.rubble_year(0.3, RuinModel.Mat.WOOD)
	var y2 := RuinSuccession.rubble_year(0.8, RuinModel.Mat.WOOD)
	_check("rubble comes with the loss, later for more", y1 > 0.0 and y2 > y1, "%f %f" % [y1, y2])
	_check("masonry holds longer than wood", RuinSuccession.rubble_year(1.1, RuinModel.Mat.MASONRY) > RuinSuccession.rubble_year(1.1, RuinModel.Mat.WOOD))
	for v in 2:
		var mesh := RuinSuccession.rubble_mesh(v)
		var arr := mesh.surface_get_arrays(0)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var bad := 0
		for t in ix.size() / 3:
			var n := (vs[ix[t * 3 + 1]] - vs[ix[t * 3]]).cross(vs[ix[t * 3 + 2]] - vs[ix[t * 3]])
			if n.dot(ns[ix[t * 3]]) >= 0.0:
				bad += 1
		_check("rubble shape %d: every triangle clockwise from outside" % v, bad == 0 and ix.size() >= 36, "%d bad" % bad)
	_check("rubble shapes differ", RuinSuccession.rubble_mesh(0).get_aabb() != RuinSuccession.rubble_mesh(1).get_aabb())


func _test_succession_world() -> void:
	var world := {"on": true, "mode": "years", "years": 100.0, "verdancy": 1.0, "pace": 1.0, "overgrowth": true, "rubble": true}
	var r1 := RuinSuccession.generate(_street_input(world))
	var r2 := RuinSuccession.generate(_street_input(world))
	_check("the same input gives the same plants", (r1["woody"] as Array).size() == (r2["woody"] as Array).size() \
		and (r1["woody"] as Array).size() > 20 and str((r1["woody"] as Array)[3]) == str((r2["woody"] as Array)[3]))
	_check("and the same rubble and grass", str((r1["rubble"] as Array)[1]) == str((r2["rubble"] as Array)[1]) \
		and (r1["grass"] as Array).size() == (r2["grass"] as Array).size() and (r1["grass"] as Array).size() > 50)
	_check("every house stands in it", int(r1["n_houses"]) == 18)
	var ok_sorted := true
	for k: String in ["woody", "grass", "rubble"]:
		var arr: Array = r1[k]
		for i in range(1, arr.size()):
			ok_sorted = ok_sorted and float(arr[i]["birth"]) >= float(arr[i - 1]["birth"])
	_check("records are sorted by birth", ok_sorted)
	var min_grass := 99.0
	var min_shrub := 99.0
	var min_tree := 99.0
	var inside_ok := true
	for rec: Dictionary in r1["woody"]:
		if int(rec["kind"]) == RuinSuccession.KIND_SHRUB:
			min_shrub = minf(min_shrub, float(rec["birth"]))
		else:
			min_tree = minf(min_tree, float(rec["birth"]))
	for rec: Dictionary in r1["grass"]:
		min_grass = minf(min_grass, float(rec["birth"]))
	_check("no plant before its delay (grass 1, shrubs 4, trees 8)", min_grass >= 1.0 and min_shrub >= 4.0 and min_tree >= 8.0, "%f %f %f" % [min_grass, min_shrub, min_tree])
	_check("the species are the ones given", (r1["woody"] as Array).all(func(rec: Dictionary) -> bool: return str(rec["sp"]) in ["birch", "alder", "blackberry"]))
	_check("trees and shrubs and grass all stand", min_shrub < 99.0 and min_tree < 99.0 and min_grass < 99.0)
	_check("a few years in only grass and a little else is born",
		RuinSuccession.born_count(_births(r1["grass"]), 5.0) > 0 and RuinSuccession.born_count(_births(r1["woody"]), 3.0) == 0)
	_check("at year 0 not one plant and not one rubble clump",
		RuinSuccession.born_count(_births(r1["grass"]), 0.0) == 0 and RuinSuccession.born_count(_births(r1["woody"]), 0.0) == 0 \
		and RuinSuccession.born_count(_births(r1["rubble"]), 0.0) == 0)
	_check("rubble waits for the roof and walls (nothing in the first years)", (r1["rubble"] as Array).size() > 20 \
		and float((r1["rubble"] as Array)[0]["birth"]) > 5.0)
	_check("more of everything stands later", RuinSuccession.born_count(_births(r1["woody"]), 300.0) > RuinSuccession.born_count(_births(r1["woody"]), 30.0))
	# Caps, nearest first.
	var capped := RuinSuccession.generate(_street_input(world, [], {}, {"woody": 30, "grass": 50, "rubble": 10}))
	_check("caps are kept", (capped["woody"] as Array).size() <= 30 and (capped["grass"] as Array).size() <= 50 and (capped["rubble"] as Array).size() <= 10)
	_check("a cap keeps records, still sorted", (capped["woody"] as Array).size() == 30 and RuinSuccession.is_ascending(_births(capped["woody"])))
	var none := RuinSuccession.generate(_street_input(world, [], {}, {"woody": 0, "grass": 0, "rubble": 0}))
	_check("a cap of 0 draws nothing (Low has no grass)", (none["grass"] as Array).is_empty() and (none["woody"] as Array).is_empty())
	var low := RenderProfile.ruin_profile(RenderProfile.QUALITY_LOW)
	var med := RenderProfile.ruin_profile(RenderProfile.QUALITY_MEDIUM)
	var high := RenderProfile.ruin_profile(RenderProfile.QUALITY_HIGH)
	_check("the tiers: High 6000 / 20000, Medium half, Low a quarter and no grass",
		int(high["woody"]) == 6000 and int(high["grass"]) == 20000 and int(med["woody"]) == 3000 and int(med["grass"]) == 10000 \
		and int(low["woody"]) == 1500 and int(low["grass"]) == 0)
	# Verdancy only adds.
	var lean := RuinSuccession.generate(_street_input({"on": true, "mode": "years", "years": 100.0, "verdancy": 0.0, "overgrowth": true, "rubble": true}))
	_check("a bleak world has fewer plants than a lush one", (lean["woody"] as Array).size() + (lean["grass"] as Array).size() \
		< ((r1["woody"] as Array).size() + (r1["grass"] as Array).size()) * 0.5)
	# Switches.
	var no_plants := RuinSuccession.generate(_street_input({"on": true, "mode": "years", "years": 50.0, "overgrowth": false, "rubble": true}))
	_check("overgrowth off: no plants, rubble stays", (no_plants["woody"] as Array).is_empty() and (no_plants["grass"] as Array).is_empty() and not (no_plants["rubble"] as Array).is_empty())
	var no_rub := RuinSuccession.generate(_street_input({"on": true, "mode": "years", "years": 50.0, "overgrowth": true, "rubble": false}))
	_check("rubble off: no rubble", (no_rub["rubble"] as Array).is_empty() and not (no_rub["woody"] as Array).is_empty())
	var off := RuinSuccession.generate(_street_input({"on": false}))
	_check("a lived-in world has nothing", (off["woody"] as Array).is_empty() and (off["grass"] as Array).is_empty() and (off["rubble"] as Array).is_empty())
	# The own group: a dated house follows the calendar.
	var poly := PackedVector2Array([Vector2(-5, -5), Vector2(300, -5), Vector2(300, 100), Vector2(-5, 100)])
	var own := RuinSuccession.generate(_street_input({"on": false}, [{"poly": poly, "rec": {"mode": "date", "abandoned_y": 1990.0, "verdancy": 0.9}}]))
	var own_g := (own["grass"] as Array).filter(func(rec: Dictionary) -> bool: return int(rec["group"]) == RuinSuccession.GROUP_OWN)
	_check("a region has its own group with births from the year it was left", own_g.size() > 10 \
		and float(own_g[0]["birth"]) >= -10.0 + 1.0 and float(own_g[0]["birth"]) < 0.0, "%d" % own_g.size())
	_check("and the world group is empty while the world is lived in", (own["grass"] as Array).all(func(rec: Dictionary) -> bool: return int(rec["group"]) == RuinSuccession.GROUP_OWN))
	_check("the own group's age is the calendar, the world's the ruin's years",
		_near(RuinSuccession.age_for(RuinSuccession.GROUP_OWN, world, 2026.5), 26.5) \
		and _near(RuinSuccession.age_for(RuinSuccession.GROUP_WORLD, world, 2026.5), 100.0) \
		and RuinSuccession.age_for(RuinSuccession.GROUP_WORLD, {"on": false}, 2026.5) == 0.0)
	var kept := RuinSuccession.generate(_street_input({"on": false}, [{"poly": poly, "rec": {"keep": true}}]))
	_check("a kept house grows nothing", (kept["woody"] as Array).is_empty() and (kept["grass"] as Array).is_empty())


func _births(arr: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for rec: Dictionary in arr:
		out.append(float(rec["birth"]))
	return out


func _test_succession_wiring() -> void:
	var env := FileAccess.get_file_as_string("res://vegetation/vegetation_environment_sync.gd")
	_check("the env sync has the year override and reads it in all three pushes",
		env.contains("func set_growth_override") and env.contains("func clear_growth_override") \
		and env.count("_growth_override.get(") == 3)
	_check("the override is dropped with the registrations", env.contains("\t_growth_override.clear()"))
	_check("the tuft shader is a registered grass shader", env.contains("ruin_tuft.gdshader"))
	var sh := FileAccess.get_file_as_string("res://vegetation/ruins/ruin_tuft.gdshader")
	_check("the tuft shader grows from its birth by the group's year", sh.contains("growth_year - INSTANCE_CUSTOM.x") and sh.contains("uniform float growth_year"))
	var loader := FileAccess.get_file_as_string("res://core/terrain/terrain_loader.gd")
	_check("both roots are hidden with Show vegetation", loader.contains("RuinSuccession.ROOT_NAME, RuinSuccession.RUBBLE_ROOT"))
	var veg := FileAccess.get_file_as_string("res://vegetation/vegetation_runtime.gd")
	_check("a vegetation rebuild registers the plants again", veg.contains("RuinSuccession.reregister_existing(terrain)"))
	var rt := FileAccess.get_file_as_string("res://core/ruins/ruin_succession_runtime.gd")
	_check("the runtime builds under a frame claim and detaches before freeing", rt.contains("FramePacer.claim") and rt.contains("remove_child(gn)"))
	_check("no year goes into the settings (only a private group key)", not rt.contains("KEY_NOW") and RuinSuccession.settings_for({}, "birch", 0, false)["ruin_group"] == "world" \
		and RuinSuccession.settings_for({}, "birch", 1, false)["ruin_group"] == "own" \
		and not RuinSuccession.settings_for({"growth_year": 5.0}, "birch", 0, false).has("growth_year"))
	_check("the pioneer species have their own years and long lives", float(RuinSuccession.settings_for({}, "birch", 0, false)["birch_growth_years"]) > 0.0 \
		and float(RuinSuccession.settings_for({}, "birch", 0, false)["birch_lifespan_years"]) >= 300.0)



# ------------------------------------------------------------ Phase 5: heroes ----

func _hero_house(w: float, d: float, eave: float, smat: int, flat: bool, roof_loss: float, wall_loss: float,
		vine: float, verd: float) -> Dictionary:
	var poly := PackedVector2Array([Vector2(100, 200), Vector2(100 + w, 200), Vector2(100 + w, 200 + d), Vector2(100, 200 + d)])
	return {"tag": "t", "poly": poly, "base_y": 3.0, "eave": eave, "top": eave + 2.0, "flat": flat, "seed": 0.37,
		"smat": smat, "wall_col": Color(0.7, 0.6, 0.5), "roof_loss": roof_loss, "wall_loss": wall_loss,
		"vine": vine, "verd": verd, "tier": 2}


func _test_hero_mirror() -> void:
	var inc := FileAccess.get_file_as_string(INC)
	_check("hero mirror: RLK_FALL_FROM", inc.contains("RLK_FALL_FROM = %.1f" % RuinHero.FALL_FROM))
	_check("hero mirror: RLK_FALL_GAIN", inc.contains("RLK_FALL_GAIN = %.2f" % RuinHero.FALL_GAIN))
	_check("hero mirror: RLK_FALL_M", inc.contains("RLK_FALL_M = %.1f" % RuinHero.FALL_M))
	_check("hero mirror: the shader's fall field is the one mirrored",
		inc.contains("fract(along / (2.0 * RLK_FALL_M) + seed * 5.0)") and inc.contains("across / 4.3 + seed * 3.0")
		and inc.contains("(along * 0.6 + across) / 1.7"))
	_check("hero mirror: the wall only opens under a fallen roof",
		inc.contains("rl_fall_edge(fall, b.z) > %.2f" % RuinHero.WALL_OPEN_EDGE))
	_check("hero mirror: the wall top's noise line", inc.contains("vec2(u / 9.0, seed * 5.3)"))
	_check("hero mirror: wall_low", inc.contains("(eave + 3.0) * (1.0 - b.w * 1.98) - 2.6 * min(1.0, b.w * 6.0)"))
	var noise := RuinModel.noise_image().get_data()
	# Five pinned points (world xz, seed): the collapse field, then a wall top.
	var pins := [[Vector2(0, 0), 0.25], [Vector2(12.5, -40.0), 0.37], [Vector2(-310.0, 95.5), 0.81],
		[Vector2(1500.0, 2200.0), 0.5], [Vector2(-7.25, 3.5), 0.062]]
	var want := PINS_FALL
	for i in pins.size():
		var f := RuinHero.fall(pins[i][0], pins[i][1])
		_check("hero mirror: pinned fall %d" % i, _near(f, want[i], 2e-5), "%.6f" % f)
	_check("hero mirror: fall stays in its range", RuinHero.fall(Vector2(33, 77), 0.4) > -0.11 and RuinHero.fall(Vector2(33, 77), 0.4) < 1.11)
	_check("hero mirror: a whole roof has no edge", RuinHero.fall_edge(0.0, 0.0) == 1.0)
	_check("hero mirror: edge by hand", _near(RuinHero.fall_edge(0.5, 0.4), 0.5 - (-0.1 + 1.25 * 0.4)))
	_check("hero mirror: wall_low by hand", _near(RuinHero.wall_low(6.0, 0.25), 9.0 * (1.0 - 0.495) - 2.6))
	_check("hero mirror: a sound wall is whole", RuinHero.wall_top(noise, 0.0, 3.0, 6.0, 0.3, 2, 0.8, 0.0, 2) == 1000.0)
	_check("hero mirror: a wall under a standing roof is whole", RuinHero.wall_top(noise, 0.95, 3.0, 6.0, 0.3, 2, 0.5, 0.5, 2) == 1000.0)
	var wt := RuinHero.wall_top(noise, 0.2, 4.2, 6.0, 0.37, 2, 0.8, 0.4, 2)
	_check("hero mirror: pinned wall top (masonry)", _near(wt, PIN_WALL_TOP[0], 1e-4), "%.6f" % wt)
	var wt2 := RuinHero.wall_top(noise, 0.2, 4.2, 6.0, 0.37, 0, 0.8, 0.4, 2)
	_check("hero mirror: pinned wall top (wood)", _near(wt2, PIN_WALL_TOP[1], 1e-4), "%.6f" % wt2)
	_check("hero mirror: masonry breaks in courses", _near(fmod(absf((9.0 - 0.4 * 9.0 * (0.3 + 1.3 * 0.55)) - wt) + 1e-6, 0.075), 0.0, 1e-4)
		or _near(fmod(absf((9.0 - 0.4 * 9.0 * (0.3 + 1.3 * 0.55)) - wt) + 1e-6, 0.075), 0.075, 1e-4))
	_check("hero mirror: hash in 0..1 and no sine", RuinHero.hash2(3.0, 7.0) >= 0.0 and RuinHero.hash2(3.0, 7.0) < 1.0
		and not FileAccess.get_file_as_string("res://core/ruins/ruin_hero.gdshader").contains("43758"))
	_check("hero mirror: the noise is read bilinear and wraps",
		RuinHero.noise_rg(noise, 0.25, 0.5).is_equal_approx(RuinHero.noise_rg(noise, 1.25, -0.5)))


const PINS_FALL := [0.512500, 0.335814, 0.293740, 0.736892, 0.433294]
const PIN_WALL_TOP := [4.446000, 4.656232]


func _test_hero_pick() -> void:
	var houses: Array = []
	for i in 40:
		var x := float(i % 8) * 30.0 - 100.0
		var z := float(i / 8) * 30.0 - 60.0
		houses.append({"idx": i, "points": PackedVector2Array([Vector2(x, z), Vector2(x + 8, z), Vector2(x + 8, z + 6), Vector2(x, z + 6)])})
	houses.append({"idx": 99, "points": PackedVector2Array([Vector2(1, 1), Vector2(3, 1), Vector2(3, 3), Vector2(1, 3)])})
	var centre := Vector2(20.0, 10.0)
	var p12 := RuinHero.pick(houses, centre, 12)
	_check("hero pick: as many as asked", p12.size() == 12)
	var worst := 0.0
	var tags := {}
	for p: Dictionary in p12:
		worst = maxf(worst, float(p["d2"]))
		tags[str(p["tag"])] = true
	var closer := 0
	for c: Dictionary in RuinHero.candidates(houses):
		if not tags.has(str(c["tag"])) and (c["c"] as Vector2).distance_squared_to(centre) < worst - 1e-6:
			closer += 1
	_check("hero pick: none left out is nearer the site centre", closer == 0)
	var asc := true
	for i in range(1, p12.size()):
		asc = asc and float(p12[i]["d2"]) >= float(p12[i - 1]["d2"])
	_check("hero pick: nearest first", asc)
	_check("hero pick: a shed too small for the street is never one", not tags.has(BuildingBuilder.tag_at(Vector2(2, 2))))
	_check("hero pick: the same on every run", str(RuinHero.pick(houses, centre, 12)) == str(p12))
	var p6 := RuinHero.pick(houses, centre, 6)
	_check("hero pick: a lower tier keeps the nearest of the higher one's", p6.size() == 6 and str(p6) == str(p12.slice(0, 6)))
	_check("hero pick: tier Low has none", RuinHero.pick(houses, centre, 0).is_empty())
	var skip := {int(p12[0]["idx"]): true}
	var ps := RuinHero.pick(houses, centre, 12, skip)
	var has_skipped := false
	for p: Dictionary in ps:
		has_skipped = has_skipped or int(p["idx"]) == int(p12[0]["idx"])
	_check("hero pick: a styled or replaced house is left alone", not has_skipped and ps.size() == 12)
	_check("hero pick: only houses the street draws", RuinHero.pick(houses, centre, 40, {}, 50.0).size() < 40)
	_check("hero pick: not by the camera (the marker moved = another set)",
		str(RuinHero.pick(houses, Vector2(-90, 60), 6)) != str(p6))
	_check("hero tiers: 0 / 6 / 12 / 12", int(RenderProfile.ruin_profile(RenderProfile.QUALITY_LOW)["heroes"]) == 0
		and int(RenderProfile.ruin_profile(RenderProfile.QUALITY_MEDIUM)["heroes"]) == 6
		and int(RenderProfile.ruin_profile(RenderProfile.QUALITY_HIGH)["heroes"]) == 12
		and int(RenderProfile.ruin_profile(RenderProfile.QUALITY_ULTRA)["heroes"]) == 12)
	# Picked again only when the marker moves, the street changes or the count does.
	var s0 := RuinHero.pick_sig(centre, 12, "street1", 41)
	_check("hero re-pick: nothing moved = the same signature", s0 == RuinHero.pick_sig(centre + Vector2(0.2, -0.2), 12, "street1", 41))
	_check("hero re-pick: the marker moved", s0 != RuinHero.pick_sig(centre + Vector2(5, 0), 12, "street1", 41))
	_check("hero re-pick: a building edited (the street's signature)", s0 != RuinHero.pick_sig(centre, 12, "street2", 41))
	_check("hero re-pick: the tier", s0 != RuinHero.pick_sig(centre, 6, "street1", 41))
	var src := FileAccess.get_file_as_string("res://core/ruins/ruin_hero_runtime.gd")
	_check("hero re-pick: by the site centre and the world's record, never the camera",
		src.contains("SiteCentre.xz(_loader)") and src.contains("RuinHero.pick_sig(centre, n, street_sig, houses.size())")
		and src.contains("_buildings_built_sig") and not src.contains("get_camera_3d"))
	var c1 := {"roof_loss": 0.40, "wall_loss": 0.1, "vine": 0.5, "verd": 0.5, "tier": 2}
	var c2 := c1.duplicate()
	c2["roof_loss"] = 0.404
	_check("hero rebuild: a year that moves no hole builds nothing", RuinHero.cond_key(c1) == RuinHero.cond_key(c2))
	c2["roof_loss"] = 0.46
	_check("hero rebuild: holes moved", RuinHero.cond_key(c1) != RuinHero.cond_key(c2))
	_check("hero: a sound house with no plants gets nothing", not RuinHero.wanted({"roof_loss": 0.0, "vine": 0.0})
		and RuinHero.wanted({"roof_loss": 0.2, "vine": 0.0}) and RuinHero.wanted({"roof_loss": 0.0, "vine": 0.3}))


func _wound(arr: Dictionary) -> int:
	var v: PackedVector3Array = arr["v"]
	var n: PackedVector3Array = arr["n"]
	var bad := 0
	for i in range(0, v.size(), 3):
		# Godot's front face is clockwise: (c - a) x (b - a) points the normal's way.
		if (v[i + 2] - v[i]).cross(v[i + 1] - v[i]).dot(n[i]) <= 0.0:
			bad += 1
	return bad


func _test_hero_build() -> void:
	var noise := RuinModel.noise_image().get_data()
	var h := _hero_house(14.0, 10.0, 6.0, RuinModel.Mat.MASONRY, false, 0.7, 0.3, 0.9, 1.0)
	var a := RuinHero.build(h, noise)
	var st: Dictionary = a["stats"]
	_check("hero build: floors, rubble and plants stand in it", int(st["cells"]) > 10 and int(st["mounds"]) > 0
		and int(st["plants"]) > 5 and int(st["struct_tris"]) > 300, str(st))
	_check("hero build: the same every time", str(RuinHero.build(h, noise)["stats"]) == str(st)
		and (RuinHero.build(h, noise)["struct"]["v"] as PackedVector3Array) == (a["struct"]["v"] as PackedVector3Array))
	_check("hero build: structure wound clockwise from its normals", _wound(a["struct"]) == 0, str(_wound(a["struct"])))
	_check("hero build: plants wound clockwise from their normals", _wound(a["plants"]) == 0, str(_wound(a["plants"])))
	var open: Array = a["open"]
	var in_hole := 0
	for p: Vector3 in open:
		if RuinHero.fall_edge(RuinHero.fall(Vector2(p.x, p.z), 0.37), 0.7) < 0.0:
			in_hole += 1
	_check("hero build: every open floor is where the shader cut the roof away", open.size() > 3 and in_hole == open.size())
	var sv: PackedVector3Array = a["struct"]["v"]
	var out_of := 0
	for p in sv:
		if absf(p.x) > 7.0 + 6.0 or absf(p.z) > 5.0 + 6.0 or p.y > 6.0 + 1.6 or p.y < -0.8:
			out_of += 1
	_check("hero build: nothing far outside the house or over its walls", out_of == 0, str(out_of))
	var later := RuinHero.build(_hero_house(14.0, 10.0, 6.0, RuinModel.Mat.MASONRY, false, 0.95, 0.6, 0.9, 1.0), noise)
	_check("hero build: years on, the open floors moved with the holes", (later["open"] as Array).size() != open.size()
		or str(later["open"]) != str(open))
	var whole := RuinHero.build(_hero_house(14.0, 10.0, 6.0, RuinModel.Mat.MASONRY, false, 0.0, 0.0, 0.5, 0.6), noise)
	_check("hero build: a whole roof has no floors or rubble, only creepers",
		int(whole["stats"]["struct_tris"]) == 0 and (whole["vines"] as Array).size() > 0)
	var bleak := RuinHero.build(_hero_house(14.0, 10.0, 6.0, RuinModel.Mat.MASONRY, false, 0.7, 0.3, 0.0, 0.0), noise)
	_check("hero build: bleak = a few dead stalks", int(bleak["stats"]["plant_tris"]) < int(st["plant_tris"]) / 4
		and int(bleak["stats"]["plant_tris"]) > 0)
	_check("hero build: bleak keeps bare creeper stems", (bleak["vines"] as Array).size() > 0
		and not bool(RuinHero.vine_params(0.0, 0.0, 0.7)["alive"]) and float(RuinHero.vine_params(0.0, 0.0, 0.7)["drop_at"]) < 0.6)
	var vp := RuinHero.vine_params(0.5, 0.8, 0.3)
	_check("hero vines: further up the wall as they grow, with no rebuild",
		float(RuinHero.vine_params(0.9, 0.8, 0.3)["mature"]) < float(vp["mature"]) and bool(vp["alive"]))
	var va := RuinHero.vine_arrays(a["vines"])
	_check("hero vines: built as arrays in the hero's frame", int(va["tris"]) > 200
		and (va["v"] as PackedVector3Array).size() * 4 == (va["cus"] as PackedFloat32Array).size() * 1)
	var off_wall := 0
	for p in (va["v"] as PackedVector3Array):
		if absf(p.x) > 8.6 or absf(p.z) > 6.6 or p.y < -0.2 or p.y > 7.5:
			off_wall += 1
	_check("hero vines: on the walls", off_wall == 0, str(off_wall))
	# The budget: 12 heroes, 150k triangles.
	var worst := 0
	for sh: Array in [[12.0, 9.0, 3.2, 0, false], [40.0, 22.0, 18.0, 2, true], [60.0, 40.0, 22.0, 1, true]]:
		for cd: Array in [[0.7, 0.3, 0.9, 1.0], [0.95, 0.7, 1.0, 1.0]]:
			var r := RuinHero.build(_hero_house(sh[0], sh[1], sh[2], sh[3], sh[4], cd[0], cd[1], cd[2], cd[3]), noise)
			worst = maxi(worst, int(r["stats"]["struct_tris"]) + int(r["stats"]["plant_tris"]) + int(RuinHero.vine_arrays(r["vines"])["tris"]))
	_check("hero budget: a hero is under 12,500 triangles", worst <= 12500, str(worst))


func _test_hero_wiring() -> void:
	var rt := FileAccess.get_file_as_string("res://core/ruins/ruin_hero_runtime.gd")
	_check("hero wiring: meshes one a frame behind the pacer", rt.contains("FramePacer.claim(\"ruin_hero_mesh\""))
	_check("hero wiring: arrays on a worker", rt.contains("WorkerThreadPool.add_task(_work.bind"))
	_check("hero wiring: ranges set where the mesh is made only", rt.count("visibility_range_end =") == 3 and not rt.contains("visibility_range_begin"))
	_check("hero wiring: the creepers are nobody's crop", rt.contains("\"pick_at\", 0.0") and not rt.contains("register_material")
		and not rt.contains("VineTrellis"))
	var ld := FileAccess.get_file_as_string("res://core/terrain/terrain_loader.gd")
	_check("hero wiring: plants hide with Show vegetation", ld.contains("RuinHero.PLANT_ROOT, VegDeadwood.ROOT_NAME"))
	var sh := FileAccess.get_file_as_string("res://core/ruins/ruin_hero.gdshader")
	_check("hero wiring: the structure shader never asks FRONT_FACING", not sh.contains("FRONT_FACING)") and not sh.contains("FRONT_FACING ?")
		and sh.contains("cull_back"))
	var vg := FileAccess.get_file_as_string("res://vegetation/vines/vine_grower.gd")
	_check("hero wiring: a wild vine sets no fruit", vg.contains("not k.no_fruit") and vg.contains("k.no_fruit = true"))
	_check("hero wiring: the simulation does not read it", not FileAccess.get_file_as_string("res://system_graph/resource_flow_engine.gd").contains("RuinHero"))



# ---------------------------------------------------- phase 6: marks ----

func _grid(n: int, f: Callable) -> PackedFloat32Array:
	var v := PackedFloat32Array()
	v.resize(n * n)
	for j in n:
		for i in n:
			v[j * n + i] = float(f.call(i, j))
	return v


func _test_damage_fields() -> void:
	var n := 16
	var vals := _grid(n, func(i: int, j: int) -> float: return float(i + j * 2))
	var f := RuinDamage.encode("e1", "wind", 2031.5, vals, n, 400.0, Vector2(100, -50), {"label": "x", "authored": true})
	_check("field: the keys of 2.7", f.has_all(["id", "cause", "at_y", "label", "authored", "n", "half_m", "cx", "cz", "max", "data"]))
	_check("field: max is the largest value", _near(float(f["max"]), 45.0))
	var back := RuinDamage.decode(f)
	var worst := 0.0
	for i in n * n:
		worst = maxf(worst, absf(back[i] - vals[i]))
	_check("field: decode within a byte step", back.size() == n * n and worst <= 45.0 / 255.0 + 1e-4, str(worst))
	_check("field: zstd, not raw", Marshalls.base64_to_raw(str(f["data"])).size() < n * n)
	var pf := RuinDamage.prepare(f)
	var c00 := RuinDamage.cell_xz(n, 400.0, Vector2(100, -50), 0, 0)
	_check("field: a cell centre", _near(c00.x, 100.0 - 400.0 + 25.0) and _near(c00.y, -50.0 - 400.0 + 25.0))
	_check("field: sample at a cell centre", _near(RuinDamage.sample(pf, c00.x, c00.y), back[0], 1e-3))
	var c32 := RuinDamage.cell_xz(n, 400.0, Vector2(100, -50), 3, 2)
	_check("field: sample is that cell", _near(RuinDamage.sample(pf, c32.x, c32.y), back[2 * n + 3], 1e-3))
	var mid := (RuinDamage.cell_xz(n, 400.0, Vector2(100, -50), 3, 2) + RuinDamage.cell_xz(n, 400.0, Vector2(100, -50), 4, 2)) * 0.5
	_check("field: bilinear between cells", _near(RuinDamage.sample(pf, mid.x, mid.y), (back[2 * n + 3] + back[2 * n + 4]) * 0.5, 1e-3))
	_check("field: 0 outside the square", RuinDamage.sample(pf, 100.0 + 500.0, -50.0) == 0.0 and RuinDamage.sample(pf, 100.0, -50.0 - 450.0) == 0.0)
	var zero := RuinDamage.encode("z", "fire", 2000.0, PackedFloat32Array([0.0, 0.0, 0.0, 0.0]), 2, 50.0, Vector2.ZERO)
	_check("field: all-zero packs with no data", float(zero["max"]) == 0.0 and str(zero["data"]).is_empty())
	var zpf := RuinDamage.prepare(zero)
	_check("field: all-zero samples 0 everywhere", RuinDamage.sample(zpf, 0, 0) == 0.0 and RuinDamage.sample(zpf, 20, -20) == 0.0)
	_check("field: all-zero hurts nobody", RuinDamage.damage_for("bldg_0_0", _square(0, 0, 5), 0, [zpf], 2100.0).is_empty())
	_check("field: clean refuses garbage", RuinDamage.clean_field({"cause": "wind"}).is_empty() and RuinDamage.clean_field(5).is_empty()
		and RuinDamage.clean_field({"id": "a", "cause": "lava", "at_y": 2000, "n": 4, "half_m": 50, "cx": 0, "cz": 0, "max": 1}).is_empty()
		and RuinDamage.clean_field({"id": "a", "cause": "wind", "at_y": NAN, "n": 4, "half_m": 50, "cx": 0, "cz": 0, "max": 1}).is_empty())
	_check("field: clean keeps a good one", RuinDamage.clean_field(f).get("label") == "x" and bool(RuinDamage.clean_field(f)["authored"]))
	var bad := f.duplicate()
	bad["data"] = Marshalls.raw_to_base64(PackedByteArray([1, 2, 3, 4, 5]))
	_check("field: a broken payload decodes to nothing, quietly", RuinDamage.decode(bad).is_empty())
	_check("field: values past the cause's ceiling are clamped",
		float(RuinDamage.encode("c", "fire", 2000.0, PackedFloat32Array([5.0, 0.0, 0.0, 0.0]), 2, 50.0, Vector2.ZERO)["max"]) == 1.0)


func _test_damage_fragility() -> void:
	var W := RuinModel.Mat.WOOD
	var M := RuinModel.Mat.MASONRY
	# Wind pins (EF0 starts at 29 m/s).
	_check("wind: nothing at 25 m/s, any wall", RuinDamage.fragility("wind", 25.0, W) == 0.0 and RuinDamage.fragility("wind", 25.0, M) == 0.0)
	_check("wind: wood mid-way at 46 m/s", _near(RuinDamage.fragility("wind", 46.0, W), 0.5))
	_check("wind: wood gone at 62 m/s", _near(RuinDamage.fragility("wind", 62.0, W), 1.0))
	_check("wind: masonry stands up better", RuinDamage.fragility("wind", 50.0, M) < RuinDamage.fragility("wind", 50.0, W))
	var mono := true
	for m in 4:
		var prev := 0.0
		for g in range(0, 140, 2):
			var v := RuinDamage.fragility("wind", float(g), m)
			mono = mono and v >= prev - 1e-9 and v <= 1.0
			prev = v
	_check("wind: rises with the gust, never past 1", mono)
	_check("wind: a weak house's coin tears it sooner", RuinDamage.fragility("wind", 40.0, W, 0.0) > RuinDamage.fragility("wind", 40.0, W, 1.0))
	# Fire.
	_check("fire: no exposure no damage", RuinDamage.fragility("fire", 0.0, W) == 0.0 and RuinDamage.fragility("fire", 0.04, W) == 0.0)
	_check("fire: full exposure burns a wooden house out (coin under)", RuinDamage.fragility("fire", 1.0, W, 0.3) == 1.0)
	_check("fire: masonry may stand scorched", _near(RuinDamage.fragility("fire", 1.0, M, 0.9), RuinDamage.FIRE_SCORCH * 0.65))
	# Flood is the depth.
	_check("flood: the depth in metres", _near(RuinDamage.fragility("flood", 1.7, W), 1.7) and RuinDamage.fragility("flood", 0.02, W) == 0.0
		and RuinDamage.fragility("flood", 40.0, W) == RuinModel.FLOOD_MAX_M)
	# Quake falloff + fragility.
	_check("quake: full intensity at the epicentre", _near(RuinDamage.quake_mmi(9.0, 0.0), 9.0))
	_check("quake: one decade away", _near(RuinDamage.quake_mmi(9.0, 18000.0), 9.0 - 2.7))
	_check("quake: 2 km", _near(RuinDamage.quake_mmi(9.0, 2000.0), 9.0 - 2.7 * log(2.0) / log(10.0)))
	var qm := true
	for r in range(0, 50000, 500):
		qm = qm and RuinDamage.quake_mmi(9.0, float(r)) >= RuinDamage.quake_mmi(9.0, float(r + 500)) and RuinDamage.quake_mmi(9.0, float(r)) >= 0.0
	_check("quake: falls with distance, never under 0", qm)
	_check("quake: masonry cracks before wood", RuinDamage.fragility("quake", 7.5, M) > RuinDamage.fragility("quake", 7.5, W))
	_check("quake: nothing at MMI 4", RuinDamage.fragility("quake", 4.0, M) == 0.0)
	# Coins.
	var c1 := RuinDamage.coin("bldg_12_-40", "storm:a")
	_check("coins: the same every time", c1 == RuinDamage.coin("bldg_12_-40", "storm:a"))
	_check("coins: other houses, other coins", c1 != RuinDamage.coin("bldg_13_-40", "storm:a") and c1 != RuinDamage.coin("bldg_12_-40", "storm:b"))
	var lo := 0
	var sum := 0.0
	for i in 400:
		var cv := RuinDamage.coin("bldg_%d_%d" % [i, i * 3], "f")
		sum += cv
		if cv < 0.5:
			lo += 1
	_check("coins: spread over 0..1", lo > 160 and lo < 240 and absf(sum / 400.0 - 0.5) < 0.06, "%d %f" % [lo, sum / 400.0])


func _test_damage_merge() -> void:
	var tor := RuinDamage.tornado_vals(Vector2.ZERO, 90.0, 200.0, 80.0, 1200.0, 64)
	var tf := RuinDamage.prepare(RuinDamage.encode("t", "wind", 2030.0, tor, 64, 1200.0, Vector2.ZERO))
	_check("tornado: strong on the track", RuinDamage.sample(tf, 300.0, 0.0) > 55.0, str(RuinDamage.sample(tf, 300.0, 0.0)))
	_check("tornado: calm far off the track", RuinDamage.sample(tf, 0.0, 600.0) < 1.0)
	_check("tornado: heading 90 runs east-west", RuinDamage.sample(tf, -400.0, 0.0) > 50.0 and RuinDamage.sample(tf, 0.0, -400.0) < 1.0)
	var on := RuinDamage.damage_for("bldg_300_0", _square(300, 0, 6), 0, [tf], 2031.0)
	_check("damage_for: a house on the track loses its roof", float(on.get("wind", 0.0)) > 0.9 and _near(float(on["damage_y"]), 2030.0), str(on))
	_check("damage_for: before the event nothing", RuinDamage.damage_for("bldg_300_0", _square(300, 0, 6), 0, [tf], 2029.9).is_empty())
	_check("damage_for: off the track nothing", RuinDamage.damage_for("bldg_0_600", _square(0, 600, 6), 0, [tf], 2031.0).is_empty())
	var fire := RuinDamage.fire_vals(Vector2(0, 0), 80.0, 400.0, 64)
	var ff := RuinDamage.prepare(RuinDamage.encode("f", "fire", 2035.0, fire, 64, 400.0, Vector2.ZERO))
	_check("fire field: burnt in the middle, nothing far off", RuinDamage.sample(ff, 0, 0) > 0.99 and RuinDamage.sample(ff, 300, 0) == 0.0)
	# A house just past the fire's reach still feels the land round it.
	var edge := RuinDamage.sample_house(ff, _square(110, 0, 5))
	_check("fire: the ring round a house is sampled", edge > RuinDamage.sample(ff, 110, 0), "%f" % edge)
	var hits := {"t": {"bldg_1_1": 0.8, "bldg_2_2": 0.3}, "f": {"bldg_1_1": 1.0}}
	var meta := {"t": {"cause": "wind", "at_y": 2030.0}, "f": {"cause": "fire", "at_y": 2035.0}}
	var m1 := RuinDamage.merge(hits, meta, 2032.0)
	_check("merge: only passed fields", m1.size() == 2 and not m1["bldg_1_1"].has("fire") and _near(float(m1["bldg_1_1"]["damage_y"]), 2030.0))
	var m2 := RuinDamage.merge(hits, meta, 2040.0)
	_check("merge: two marks, the later date", _near(float(m2["bldg_1_1"]["wind"]), 0.8) and _near(float(m2["bldg_1_1"]["fire"]), 1.0)
		and _near(float(m2["bldg_1_1"]["damage_y"]), 2035.0))
	_check("merge: before all nothing", RuinDamage.merge(hits, meta, 2000.0).is_empty())
	_check("merge: a field gone from the list counts for nothing", RuinDamage.merge(hits, {"t": meta["t"]}, 2040.0)["bldg_1_1"].keys().size() == 2)
	_check("passed: sorted ids", RuinDamage.passed(meta, 2040.0) == PackedStringArray(["f", "t"]) and RuinDamage.passed(meta, 2031.0) == PackedStringArray(["t"]))
	# A record from the fields packs and shows only from its date.
	var own: Dictionary = RuinModel.clean(m2["bldg_1_1"])
	var eff := RuinModel.effective(RuinModel.clean_world({}), own, 2041.0)
	_check("a field record draws (world off)", bool(eff["any"]) and float(eff["dmg"]["fire"]) == 1.0)
	_check("a field record packs and comes back", _near(float(RuinModel.unpack(RuinModel.pack(own)).get("damage_y", 0.0)), 2035.0, 0.01))
	var q := RuinDamage.quake_vals(Vector2.ZERO, 9.5, 4000.0, 32)
	var qf := RuinDamage.prepare(RuinDamage.encode("q", "quake", 2001.0, q, 32, 4000.0, Vector2.ZERO))
	var qa := RuinDamage.damage_for("bldg_100_0", _square(100, 0, 5), RuinModel.Mat.MASONRY, [qf], 2002.0)
	var qb := RuinDamage.damage_for("bldg_3500_0", _square(3500, 0, 5), RuinModel.Mat.MASONRY, [qf], 2002.0)
	_check("quake: worse near the epicentre", float(qa.get("quake", 0.0)) > float(qb.get("quake", 0.0)), "%s %s" % [qa, qb])
	var g := PackedFloat32Array([10.0, 11.0, 12.0, 9.0])
	var fl := RuinDamage.flood_vals(g, 11.5)
	_check("flood: depth from the ground", _near(fl[0], 1.5) and _near(fl[1], 0.5) and fl[2] == 0.0 and _near(fl[3], 2.5))
	var at := RuinDamage.cal_year_of_date({"year": 2031, "month": 7, "day": 2, "day_time": 12.0})
	_check("the date of an event as a year", _near(at, RuinModel.cal_year(2031, 183.0, 12.0)))


func _test_damage_layer() -> void:
	var l := RuinLayer.new()
	var got := []
	l.baked_changed.connect(func(tags: PackedStringArray, all: bool) -> void: got.append([tags, all]))
	var v := PackedFloat32Array([50.0, 0.0, 0.0, 0.0])
	_check("layer: a field is added", l.add_field(RuinDamage.encode("a", "wind", 2030.0, v, 2, 50.0, Vector2.ZERO)) and l.fields.size() == 1)
	_check("layer: the same id replaces", l.add_field(RuinDamage.encode("a", "wind", 2031.0, v, 2, 50.0, Vector2.ZERO))
		and l.fields.size() == 1 and float(l.fields[0]["at_y"]) == 2031.0)
	for i in RuinDamage.MAX_FIELDS - 1:
		l.add_field(RuinDamage.encode("p%d" % i, "fire", 2000.0 + i, v, 2, 50.0, Vector2.ZERO, {"authored": i % 2 == 0}))
	_check("layer: %d fields at most" % RuinDamage.MAX_FIELDS, l.fields.size() == RuinDamage.MAX_FIELDS)
	l.add_field(RuinDamage.encode("new", "flood", 2050.0, v, 2, 50.0, Vector2.ZERO))
	_check("layer: at the cap the oldest automatic one goes", l.fields.size() == RuinDamage.MAX_FIELDS
		and l.field_of("p1").is_empty() and not l.field_of("p0").is_empty() and not l.field_of("new").is_empty())
	_check("layer: remove", l.remove_field("new") and l.field_of("new").is_empty() and not l.remove_field("new"))
	l.set_field_recs({"bldg_5_5": {"wind": 0.9, "damage_y": 2031.0}})
	_check("layer: field records make the look", l.has_own() and l.needs_look(2026.0))
	_check("layer: field records name their houses", got.size() == 1 and got[0][0] == PackedStringArray(["bldg_5_5"]) and not got[0][1])
	_check("layer: own_for carries the field's damage", _near(float(l.own_for("bldg_5_5", Vector2(5, 5)).get("wind", 0.0)), 0.9))
	l.set_building("bldg_5_5", {"wind": 0.3, "years": 4.0})
	_check("layer: the house's own record, the worse damage", _near(float(l.own_for("bldg_5_5", Vector2(5, 5))["wind"]), 0.9)
		and float(l.own_for("bldg_5_5", Vector2(5, 5))["years"]) == 4.0)
	got.clear()
	l.set_field_recs({"bldg_5_5": {"wind": 0.9, "damage_y": 2031.0}})
	_check("layer: the same records move nothing", got.is_empty())
	l.set_field_recs({})
	_check("layer: cleared records name what changed", got.size() == 1 and got[0][0] == PackedStringArray(["bldg_5_5"]))
	_check("layer: field records are never saved", not JSON.stringify(l.serialize()).contains("field_recs"))


func _test_damage_wiring() -> void:
	var rt := FileAccess.get_file_as_string("res://core/ruins/ruin_runtime.gd")
	_check("marks: houses sampled on a worker", rt.contains("WorkerThreadPool.add_task(_hits_work.bind"))
	_check("marks: blocks rebuilt a few a frame", rt.contains("REBUILD_BUDGET_MS") and rt.contains("_step_rebuild_queue"))
	_check("marks: recorded only with the setting on", rt.contains("layer.world.get(\"marks\", false)"))
	var gr := FileAccess.get_file_as_string("res://core/ruins/ruin_ground_runtime.gd")
	var su := FileAccess.get_file_as_string("res://core/ruins/ruin_succession_runtime.gd")
	_check("marks: the ground and the rubble read them", gr.contains("recs_all()") and su.contains("recs_all()"))
	var pa := FileAccess.get_file_as_string("res://scenes/ui/ruins_panel.gd")
	_check("marks: the panel's line", pa.contains("Damage is a rough illustration, not a prediction."))
	_check("marks: the simulation does not read it",
		not FileAccess.get_file_as_string("res://system_graph/resource_flow_engine.gd").contains("RuinDamage")
		and not FileAccess.get_file_as_string("res://core/population/npc_population_bridge.gd").contains("RuinDamage"))
	_check("marks: off by default", RuinModel.clean_world({})["marks"] == false)


## Phase 7: the one CPU question (state_at), its cache, and the shelter
## consequence behind its switch.
func _test_consequences() -> void:
	var l := RuinLayer.new()
	var st := l.state_at("bldg_3_4", 2026.0)
	_check("state_at: nothing at all = intact", bool(st["intact"]) and not bool(st["roof_gone"]) and float(st["roof_loss"]) == 0.0)
	_check("consequences: every one off by default", not l.consequence_on("shelter") and not l.consequence_on("sleep")
		and not l.consequence_on("nav") and not l.consequence_on("pv"))
	l.set_world({"verdancy": 0.9})
	_check("state_at: the world off and no record = intact", bool(l.state_at("bldg_3_4", 2026.0)["intact"]))
	var facts := {"mat": RuinModel.Mat.WOOD, "seed": 0.5, "roof_class": RuinModel.RoofClass.SHINGLE}
	l.set_building("bldg_3_4", {"years": 300.0})
	var own := l.state_at("bldg_3_4", 2026.0, Vector2(3, 4), facts)
	_check("state_at: an own record of 300 years has no roof", not bool(own["intact"]) and bool(own["roof_gone"])
		and float(own["roof_loss"]) > RuinLayer.ROOF_GONE, str(own))
	_check("state_at: its channels are RuinModel's", _near(float(own["roof_loss"]),
		float(RuinModel.channels(300.0, 0.9, 1.0, 0.5, RuinModel.Mat.WOOD, 0.5, {}, RuinModel.RoofClass.SHINGLE)["roof_loss"])))
	_check("state_at: a neighbour without a record is intact", bool(l.state_at("bldg_9_9", 2026.0, Vector2(9, 9), facts)["intact"]))
	l.set_building("bldg_3_4", {"years": 8.0})
	_check("state_at: 8 years still has its roof", not bool(l.state_at("bldg_3_4", 2026.0, Vector2(3, 4), facts)["roof_gone"]))
	l.set_building("bldg_3_4", {})
	l.paint_region(_square(200, 0, 20), {"years": 300.0})
	_check("state_at: a region's record reaches the houses in it", bool(l.state_at("bldg_200_0", 2026.0, Vector2(200, 0), facts)["roof_gone"]))
	_check("state_at: a house outside the region is intact", bool(l.state_at("bldg_3_4", 2026.0, Vector2(3, 4), facts)["intact"]))
	_check("state_at: the tag's own middle finds the region", bool(l.state_at("bldg_205_3", 2026.0)["roof_gone"]))
	l.undo_region()
	l.set_field_recs({"bldg_50_50": {"wind": 0.95, "damage_y": 2020.0}})
	var hit := l.state_at("bldg_50_50", 2026.0, Vector2(50, 50), facts)
	_check("state_at: a passed disaster field strips the roof", bool(hit["roof_gone"]), str(hit))
	_check("state_at: before the disaster's year it stood", not bool(l.state_at("bldg_50_50", 2019.0, Vector2(50, 50), facts)["roof_gone"]))
	var a := l.state_at("bldg_50_50", 2026.0, Vector2(50, 50), facts)
	_check("cache: the same question gives the same answer", is_same(a, l.state_at("bldg_50_50", 2026.0, Vector2(50, 50), facts)))
	_check("cache: within a year step too", is_same(l.state_at("bldg_50_50", 2026.001, Vector2(50, 50), facts),
		l.state_at("bldg_50_50", 2026.004, Vector2(50, 50), facts)))
	l.set_field_recs({})
	_check("cache: a record change is seen", bool(l.state_at("bldg_50_50", 2026.0, Vector2(50, 50), facts)["intact"]))
	l.set_world({"on": true, "mode": "date", "abandoned_y": 1900.0})
	_check("cache: a world change is seen, by date", bool(l.state_at("bldg_1_1", 2200.0, Vector2(1, 1), facts)["roof_gone"])
		and not bool(l.state_at("bldg_1_1", 1901.0, Vector2(1, 1), facts)["roof_gone"]))
	var t0 := Time.get_ticks_usec()
	for i in 500:
		l.state_at("bldg_1_1", 2200.0, Vector2(1, 1), facts)
	_check("cache: 500 asks cost under 15 ms", Time.get_ticks_usec() - t0 < 15000, "%d us" % (Time.get_ticks_usec() - t0))
	# The switch and its file.
	_check("consequence: an unknown name is refused", not l.set_consequence("weather", true))
	_check("consequence: off to off moves nothing", not l.set_consequence("shelter", false))
	var ser := l.serialize()
	_check("consequence: saved all off", ser.get("consequences") is Dictionary and not bool(ser["consequences"]["shelter"])
		and (ser["consequences"] as Dictionary).size() == RuinLayer.CONSEQUENCES.size())
	_check("consequence: shelter on", l.set_consequence("shelter", true) and l.consequence_on("shelter") and l.dirty)
	var b := RuinLayer.new()
	b.replace_with(l.serialize())
	_check("consequence: the switch comes back from the file", b.consequence_on("shelter") and not b.consequence_on("nav"))
	var old := RuinLayer.new()
	old.replace_with({"v": 1, "world": {}})
	_check("consequence: a file from before has them all off", not old.consequence_on("shelter"))
	# The runtime's shelter test: off = never, on = a roofless house.
	var rt := RuinRuntime.new()
	rt.layer.set_building("bldg_3_4", {"years": 300.0})
	_check("shelter off: a roofless house still shelters", not rt.roof_gone("bldg_3_4", Vector2(3, 4), facts))
	rt.layer.set_consequence("shelter", true)
	_check("shelter on: a roofless house does not", rt.roof_gone("bldg_3_4", Vector2(3, 4), facts))
	_check("shelter on: an intact house still does", not rt.roof_gone("bldg_8_8", Vector2(8, 8), facts))
	rt.free()
	# Wiring, read as text.
	var sh := FileAccess.get_file_as_string("res://core/shelter.gd")
	var ld := FileAccess.get_file_as_string("res://core/terrain/terrain_loader.gd")
	var pn := FileAccess.get_file_as_string("res://scenes/ui/ruins_panel.gd")
	_check("wiring: the probe asks the loader, the loader asks the switch first, the panel has the box",
		sh.contains("ruin_roof_gone") and ld.contains("func ruin_roof_gone") and ld.contains('consequence_on("shelter")')
		and pn.contains("ruins_shelter") and pn.contains('set_consequence("shelter"'))


## Phase 8: the House designer's Condition rows write a house's own record.
func _test_house_condition() -> void:
	_check("blank = same as the area", RuinModel.house_choice({}) == RuinModel.HOUSE_SAME)
	_check("keep = kept as lived in", RuinModel.house_choice({"keep": true}) == RuinModel.HOUSE_KEEP)
	_check("'' makes no record", RuinModel.house_rec_for_choice("", {"years": 5.0}).is_empty())
	var kept := RuinModel.house_rec_for_choice("keep", {"years": 70.0, "fire": 0.5})
	_check("keep is only keep", kept == {"keep": true}, str(kept))
	_check("keep is not blank (it pins the house at 0 years)", not RuinModel.is_blank(kept))
	_check("keep draws nothing", not bool(RuinModel.effective({"on": true, "years": 300.0}, kept, 2026.0)["any"]))
	var p := RuinModel.house_rec_for_choice("abandoned_verdant", {"fire": 0.4})
	_check("a preset sets years and plants", is_equal_approx(float(p["years"]), 25.0)
		and is_equal_approx(float(p["verdancy"]), 0.95), str(p))
	_check("a preset keeps the house's damage", is_equal_approx(float(p.get("fire", 0.0)), 0.4))
	_check("a preset record reads back as that preset", RuinModel.house_choice(p) == "abandoned_verdant")
	var y := RuinModel.house_rec_with(p, "years", 40.0)
	_check("moving years makes it the house's own", RuinModel.house_choice(y) == RuinModel.HOUSE_OWN
		and is_equal_approx(float(y["years"]), 40.0))
	var z := RuinModel.house_rec_with(y, "fire", 0.0)
	_check("a damage of 0 is erased", not z.has("fire"))
	var f := RuinModel.house_rec_with({}, "quake", 0.6)
	_check("damage alone sets no years", not f.has("years") and is_equal_approx(float(f["quake"]), 0.6))
	var v := RuinModel.house_rec_with({"keep": true}, "verdancy", 0.2)
	_check("plants on a kept house start it ageing", not v.has("keep") and v.has("years"), str(v))
	var w := {"on": true, "mode": "years", "years": 70.0, "verdancy": 0.05}
	var b := RuinModel.house_baked(w, {}, 2026.0)
	_check("baked: the area's years as the house's own", is_equal_approx(float(b["years"]), 70.0)
		and is_equal_approx(float(b["verdancy"]), 0.05) and str(b["mode"]) == "years")
	_check("baked: nothing ruined = keep", RuinModel.house_baked({"on": false}, {}, 2026.0) == {"keep": true})
	var o := RuinModel.house_baked(w, {"years": 300.0, "verdancy": 0.95}, 2026.0)
	_check("baked: the house's own record wins", is_equal_approx(float(o["years"]), 300.0))
