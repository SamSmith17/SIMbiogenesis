extends SceneTree

## Algae and water plants (core/aquatic/) + the photobioreactor models.
## Offline:
##   Godot --headless --path . --script core/aquatic/aquatic_selftest.gd
## Pins: the record resolve and its clamps, Carlson's chlorophyll / Secchi
## numbers, the season curves (tropics none, the south half a year on), the
## texel packing round trip, the layer file on a TEMP path, the world-space
## map, culture cover, the shader's constants mirroring AquaticLife, every
## water body include declaring its life, project.godot's five globals, and
## every reactor model: builds, has culture, faces wound clockwise, sits on
## the ground, is in the catalog and packs.

const EXPECTED_CHECKS := 177

var _pass := 0
var _fail := 0


func _ok(c: bool, what: String) -> void:
	if c:
		_pass += 1
	else:
		_fail += 1
		print("  FAIL: ", what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.5f vs %.5f)" % [what, a, b])


func _initialize() -> void:
	_test_resolve()
	_test_carlson()
	_test_season()
	_test_texel()
	_test_layer()
	_test_map()
	_test_culture()
	_test_shader_mirror()
	_test_bodies_and_globals()
	_test_models()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("  FAIL: ran %d checks, expected %d" % [total, EXPECTED_CHECKS])
	print("AQUATIC SELFTEST %s  (%d passed, %d failed)" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)


func _test_resolve() -> void:
	var r := AquaticLife.resolve({})
	_ok(float(r["algae"]) == 0.0 and str(r["mat"]) == "none", "empty record is clear")
	_ok(AquaticLife.is_blank(r), "empty record is blank")
	var c := AquaticLife.resolve({"algae": 3.0, "cover": -1.0, "mat": "nonsense", "tint": "x"})
	_ok(float(c["algae"]) == 1.0, "algae clamps to 1")
	_ok(float(c["cover"]) == 0.0, "cover clamps to 0")
	_ok(str(c["mat"]) == "none", "unknown mat is none")
	_ok(str(c["tint"]) == "green", "unknown tint is green")
	var nan := AquaticLife.resolve({"algae": NAN})
	_ok(float(nan["algae"]) == 0.0, "NAN algae is 0")
	_ok(not AquaticLife.is_blank({"mat": "lily_pads", "cover": 0.4}), "a mat is not blank")
	_ok(bool(AquaticLife.resolve({})["seasonal"]), "seasonal by default")
	_ok(AquaticLife.KINDS.size() == 6, "six kinds")
	for k in AquaticLife.KINDS:
		_ok(AquaticLife.KIND_LABELS.has(k) and AquaticLife.KIND_SEASON.has(k), "kind %s has label + season" % k)
	_ok(AquaticLife.kind_index("lily_pads") == 4, "lily index 4")
	_ok(AquaticLife.kind_of_index(2) == "azolla", "index 2 azolla")


func _test_carlson() -> void:
	_near(AquaticLife.chlorophyll_ugl(0.0), 2.0, 1e-6, "algae 0 = 2 ug/L")
	_near(AquaticLife.chlorophyll_ugl(0.5), 20.0, 1e-4, "algae 0.5 = 20 ug/L")
	_near(AquaticLife.chlorophyll_ugl(1.0), 200.0, 1e-3, "algae 1 = 200 ug/L")
	# Carlson 1977: TSI(chl) = 9.81 ln chl + 30.6; SD = 2^((60 - TSI)/14.41).
	_near(AquaticLife.secchi_m(2.0), 4.8, 0.2, "2 ug/L sees ~4.8 m")
	_near(AquaticLife.secchi_m(20.0), 1.0, 0.1, "20 ug/L sees ~1 m")
	_near(AquaticLife.secchi_m(200.0), 0.21, 0.03, "200 ug/L sees ~0.2 m")
	_ok(AquaticLife.secchi_m(5.0) > AquaticLife.secchi_m(50.0), "more algae, shorter sight")
	_near(AquaticLife.extra_kd(0.0), 0.0, 1e-6, "no extra attenuation at algae 0")
	_ok(AquaticLife.extra_kd(1.0) > 5.0, "a bloom attenuates strongly")
	_ok(AquaticLife.extra_kd(0.6) > AquaticLife.extra_kd(0.3), "extra_kd rises with algae")


func _test_season() -> void:
	var tropics := AquaticLife.season_vec(20, 2.0)
	_near(tropics.x, 1.0, 1e-4, "tropics: algae no season")
	_near(tropics.z, 1.0, 1e-4, "tropics: lilies no season")
	var jan := AquaticLife.season_vec(15, 45.0)
	var jul := AquaticLife.season_vec(200, 45.0)
	_ok(jan.z < 0.05, "45N January: no lily pads")
	_ok(jul.z > 0.9, "45N July: lilies out")
	_ok(jan.x < jul.x, "algae more in summer")
	_ok(jan.y < jul.y, "floating plants more in summer")
	var south := AquaticLife.season_vec(15, -45.0)
	_ok(south.z > 0.9, "45S January is summer")
	_near(AquaticLife.water_warmth(40), 0.0, 1e-4, "coldest water day 40")
	_near(AquaticLife.water_warmth(222), 1.0, 0.01, "warmest water ~day 222")
	var eff := AquaticLife.effective({"algae": 1.0, "mat": "lily_pads", "cover": 1.0}, 15, 45.0)
	_ok(float(eff["cover"]) < 0.05, "effective: lilies gone in winter")
	var fixed := AquaticLife.effective({"algae": 1.0, "seasonal": false}, 15, 45.0)
	_near(float(fixed["algae"]), 1.0, 1e-6, "not seasonal holds through winter")


func _test_texel() -> void:
	for kind in AquaticLife.KINDS:
		for tint in AquaticLife.TINTS:
			for seasonal in [true, false]:
				var rec := {"algae": 0.4, "cover": 0.6, "mat": kind, "tint": tint, "seasonal": seasonal}
				var t := AquaticLife.texel(rec)
				var b := AquaticLife.unpack_b(t.b)
				_ok(int(b[0]) == AquaticLife.kind_index(kind) and int(b[1]) == AquaticLife.tint_index(tint)
					and bool(b[2]) == (not seasonal), "texel round trip %s %s %s" % [kind, tint, seasonal])
	var t2 := AquaticLife.texel({"algae": 0.5, "cover": 0.25, "mat": "duckweed"})
	_near(t2.r, 0.5, 0.01, "texel R = algae")
	_near(t2.g, 0.25, 0.01, "texel G = cover")
	_ok(t2.a > 0.9, "texel A = painted")
	_ok(AquaticLife.default_vec({}).w == 0.0, "blank default is off")
	_ok(AquaticLife.default_vec({"algae": 0.3}).w == 1.0, "a default with algae is on")


func _test_layer() -> void:
	var path := "user://_aquatic_selftest_layer.json"
	var l := AquaticLayer.create_empty()
	var rev0 := l.rev
	l.set_body(AquaticLayer.pond_key("p7"), {"algae": 0.6, "mat": "duckweed", "cover": 0.5})
	l.set_body(AquaticLayer.water_key("osm_water_10_20"), {"mat": "lily_pads", "cover": 0.3})
	l.set_default("still", {"algae": 0.2})
	_ok(l.rev > rev0, "edits move the revision")
	_ok(l.save_to(path), "layer saves")
	var back := AquaticLayer.load_from(path)
	_ok(back.has_body("pond:p7"), "pond record back")
	_near(float(back.body("pond:p7")["algae"]), 0.6, 1e-6, "pond algae back")
	_ok(str(back.body("water:osm_water_10_20")["mat"]) == "lily_pads", "lake mat back")
	_near(float(back.default_of("still")["algae"]), 0.2, 1e-6, "still default back")
	_near(float(back.body("water:none")["algae"]), 0.2, 1e-6, "unknown body reads the still default")
	back.set_body("pond:p7", {})
	_ok(not back.has_body("pond:p7"), "a blank record removes the body")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	_ok(AquaticLayer.load_from("user://_nope_aquatic.json").bodies.is_empty(), "missing file = empty")


func _test_map() -> void:
	var pond := PackedVector2Array([Vector2(0, 0), Vector2(20, 0), Vector2(20, 10), Vector2(0, 10)])
	var col := AquaticLife.texel({"algae": 0.8, "mat": "azolla", "cover": 0.5})
	var m := AquaticMap.build([{"poly": pond, "color": col}])
	_ok(not m.is_empty(), "map built")
	_ok(int(m["filled"]) > 0, "texels filled")
	var inside := AquaticMap.sample(m, 10.0, 5.0)
	_near(inside.r, 0.8, 0.01, "inside the pond: its algae")
	_ok(inside.a > 0.9, "inside the pond: painted")
	_ok(AquaticMap.sample(m, 60.0, 60.0).a < 0.01, "far outside: not painted")
	_ok(float(m["texel_m"]) >= AquaticMap.MIN_TEXEL_M, "texel no finer than the floor")
	var big := PackedVector2Array([Vector2(0, 0), Vector2(5000, 0), Vector2(5000, 3000), Vector2(0, 3000)])
	var m2 := AquaticMap.build([{"poly": big, "color": col}])
	_ok(int((m2["size"] as Vector2i).x) <= AquaticMap.MAX_PX, "big water capped at MAX_PX")
	_ok(AquaticMap.build([]).is_empty(), "nothing to draw = empty map")


func _test_culture() -> void:
	_ok(AquaticLife.culture_kind("azolla") == "azolla", "azolla culture is an azolla mat")
	_ok(AquaticLife.culture_kind("lemna") == "duckweed", "lemna is duckweed")
	_ok(AquaticLife.culture_kind("chlorella") == "", "chlorella floats nothing")
	_near(AquaticLife.culture_cover(1.0, 10.0, 100.0), 0.1, 1e-6, "10 m2 of grown azolla on 100 m2")
	_near(AquaticLife.culture_cover(1.0, 10.0, 5.0), 1.0, 1e-6, "cover capped at 1")
	_near(AquaticLife.culture_cover(0.5, 10.0, 100.0), 0.05, 1e-6, "half grown, half cover")
	var w := AquaticLife.with_culture({"algae": 0.3}, "duckweed", 0.4)
	_ok(str(w["mat"]) == "duckweed" and float(w["cover"]) >= 0.4, "culture lays its mat")
	_near(float(w["algae"]), 0.3, 1e-6, "culture keeps the water's algae")


func _test_shader_mirror() -> void:
	var f := FileAccess.open("res://core/water/water_life.gdshaderinc", FileAccess.READ)
	_ok(f != null, "water_life include readable")
	if f == null:
		return
	var txt := f.get_as_text()
	var consts := {"WLF_CHL_MIN": AquaticLife.CHL_MIN_UGL, "WLF_CHL_SPAN": AquaticLife.CHL_SPAN,
		"WLF_POOLE": AquaticLife.POOLE_ATKINS, "WLF_KIND_SLOTS": float(AquaticLife.KIND_SLOTS),
		"WLF_B_SLOTS": float(AquaticLife.B_SLOTS)}
	for name in consts:
		var re := RegEx.create_from_string("const float %s = ([0-9.]+);" % name)
		var mt := re.search(txt)
		_ok(mt != null and absf(float(mt.get_string(1)) - float(consts[name])) < 1e-6, "shader %s mirrors" % name)
	var kinds := {"WLF_DUCKWEED": "duckweed", "WLF_AZOLLA": "azolla", "WLF_LETTUCE": "water_lettuce",
		"WLF_LILY": "lily_pads", "WLF_FILAMENT": "filamentous"}
	for name in kinds:
		var re2 := RegEx.create_from_string("const int %s = ([0-9]+);" % name)
		var mt2 := re2.search(txt)
		_ok(mt2 != null and int(mt2.get_string(1)) == AquaticLife.kind_index(kinds[name]), "shader %s index" % name)


func _test_bodies_and_globals() -> void:
	for p in ["res://core/terrain/terrain_water.gdshaderinc", "res://core/terrain/terrain_river.gdshaderinc",
			"res://core/water/stream_water.gdshaderinc", "res://core/water/flood_water.gdshaderinc"]:
		var f := FileAccess.open(p, FileAccess.READ)
		var t := f.get_as_text() if f != null else ""
		_ok(t.contains("wl_set_life(") or t.contains("wl_no_life("), "%s declares its life" % p.get_file())
	# A parameter or local named like a uniform of a shader that includes the
	# file does not compile ("Redefinition"), and nothing headless sees it.
	var unis := {}
	var ure := RegEx.create_from_string("(?m)^\\s*(?:global\\s+)?uniform\\s+\\w+\\s+(\\w+)")
	for p in WaterLook.BODIES + [WaterLook.LOOK_INCLUDE, "res://core/aquatic/pbr_culture.gdshader"]:
		var ft := FileAccess.open(p, FileAccess.READ)
		if ft == null:
			continue
		for mt in ure.search_all(ft.get_as_text()):
			unis[mt.get_string(1)] = true
	var life_txt := FileAccess.open("res://core/water/water_life.gdshaderinc", FileAccess.READ).get_as_text()
	var look_txt := FileAccess.open("res://core/water/water_look.gdshaderinc", FileAccess.READ).get_as_text()
	var fn_start := look_txt.find("void wl_set_life(")
	var mine := life_txt + "\n" + (look_txt.substr(fn_start, 1200) if fn_start >= 0 else "")
	var sre := RegEx.create_from_string("struct\\s+\\w+\\s*\\{[^}]*\\};")
	mine = sre.sub(mine, "", true)
	var dre := RegEx.create_from_string("\\b(?:float|int|bool|vec2|vec3|vec4|WlLife|WlMat)\\s+(\\w+)\\s*[=;,)]")
	var clash: Array = []
	for mt in dre.search_all(mine):
		var nm := mt.get_string(1)
		if unis.has(nm) and not nm.begins_with("water_") and not nm.begins_with("fx_"):
			clash.append(nm)
	_ok(clash.is_empty(), "no water-life local named like an includer's uniform %s" % str(clash))
	var look := FileAccess.open("res://core/water/water_look.gdshaderinc", FileAccess.READ).get_as_text()
	_ok(look.contains("#include \"res://core/water/water_life.gdshaderinc\""), "water look includes water life")
	var proj := FileAccess.open("res://project.godot", FileAccess.READ).get_as_text()
	for g in ["water_life_tex", "water_life_rect", "water_life_still", "water_life_flowing", "water_life_season"]:
		_ok(proj.contains("%s={" % g), "project declares %s" % g)
	_ok(WorldPaths.KINDS.any(func(k): return k is Array and str(k[0]) == "aquatic") \
		or str(WorldPaths.KINDS).contains("aquatic"), "WorldPaths has the aquatic kind")


func _test_models() -> void:
	for id in PbrBuilder.MODEL_IDS:
		var n := PbrBuilder.build_node(id)
		_ok(n != null and n.get_child_count() > 0, "%s builds" % id)
		var has_culture := false
		var bad := 0
		var low := INF
		var high := -INF
		for c in n.get_children():
			var mi := c as MeshInstance3D
			if mi == null:
				continue
			if mi.name == "Mesh_culture":
				has_culture = true
			var arr := mi.mesh.surface_get_arrays(0)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var nn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
			for i in range(0, v.size(), 3):
				var fn := (v[i + 1] - v[i]).cross(v[i + 2] - v[i])
				if fn.length() > 1e-9 and fn.dot(nn[i] + nn[i + 1] + nn[i + 2]) > 0.0:
					bad += 1
			for p in v:
				low = minf(low, p.y)
				high = maxf(high, p.y)
		_ok(has_culture, "%s has a culture" % id)
		_ok(bad == 0, "%s wound clockwise (%d bad)" % [id, bad])
		_ok(low > -0.02, "%s nothing under the ground (%.3f)" % [id, low])
		var size: Array = PbrBuilder.SIZES[id]
		_ok(high <= float(size[2]) + 0.1, "%s no taller than its size (%.2f)" % [id, high])
		_ok(not ModelCatalog.find(id).is_empty(), "%s in the model catalog" % id)
		_ok(PackedSpec.model_packing_known(id), "%s has a packing decision" % id)
		n.free()
	var cab := PbrBuilder.build_node("phototron_cabinet")
	_ok(cab.get_node_or_null("GrowLight") != null, "cabinet has its grow light")
	cab.free()
	var rw := PbrBuilder.build_node("culture_raceway")
	_ok(rw.get_node_or_null("Paddle") != null, "raceway has its paddle")
	rw.free()
	_ok(PbrBuilder.culture_tint("spirulina") == 1.0 and PbrBuilder.culture_tint("chlorella") == 0.0, "spirulina blue-green")
	_ok(PbrBuilder.mat_kind_of("duckweed") == 1 and PbrBuilder.mat_kind_of("azolla") == 2, "tray mat kinds")
	var labels := {}
	for p in ComponentPresets.PLANTS + ComponentPresets.PROCESSORS:
		var mid := str((p.get("specs", {}) as Dictionary).get("model_id", ""))
		if PbrBuilder.is_pbr(mid):
			labels[mid] = true
	_ok(labels.size() == PbrBuilder.MODEL_IDS.size(), "every reactor model has a library preset (%d)" % labels.size())
