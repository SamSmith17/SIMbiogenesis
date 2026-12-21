extends SceneTree

## Offline selftest for Ruins and reclamation (F-045): RuinModel's rules (the
## calendar, channels, presets, records, the CUSTOM1 packing, what travels as
## globals), RuinLayer's file, and the shader mirror as TEXT (nothing headless
## compiles a shader).
##
## Run: Godot.exe.exe --headless --path . --script core/ruins/ruins_selftest.gd
##      (--import first: RuinModel and RuinLayer are class_names)

const EXPECTED_CHECKS := 252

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
	l.fields = [{"cause": "wind"}]
	_check("unsaved work is known", l.dirty)
	l.save()
	_check("saved", not l.dirty and FileAccess.file_exists(p))
	var b := RuinLayer.new()
	b.load_from(p)
	_check("the world comes back", b.world == l.world, str(b.world))
	_check("the regions come back", b.regions.size() == 2 and b.own_for("x", Vector2(120, -40)) == {"years": 12.0, "pace": 2.0}
		and b.own_for("x", Vector2(100, -40)).is_empty())
	_check("the house comes back", b.buildings == l.buildings, str(b.buildings))
	_check("storms' stamps are kept", b.fields.size() == 1)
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
