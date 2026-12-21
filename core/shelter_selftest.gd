extends SceneTree

## Shelter (F-007): the gains table, the ray rule, the room box, the roof
## heightfield's snapping and layers, and the ambient sound indoors. Offline.
## Run: Godot --headless --path . --script core/shelter_selftest.gd

const EXPECTED_CHECKS := 66

var _n := 0
var _fail := 0


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_fail += 1
		print("FAIL  ", what)


func _initialize() -> void:
	_test_gains()
	_test_rays()
	_test_box()
	_test_field()
	_test_sound()
	_test_protection()
	_test_class_choice()
	# The probe needs the tree; the root is in it from the first frame.


var _probed := false


func _process(_delta: float) -> bool:
	if _probed:
		return false
	_probed = true
	_test_ruined_roof()
	_finish()
	return false


func _finish() -> void:
	if _n != EXPECTED_CHECKS:
		print("FAIL  ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
		_fail += 1
	print("shelter_selftest: %d checks, %d failures — %s" % [_n, _fail, "PASS" if _fail == 0 else "FAILED"])
	quit(1 if _fail > 0 else 0)


func _test_gains() -> void:
	var open := Shelter.gains(0.0, 0.0)
	var ok := true
	for k in open:
		ok = ok and is_equal_approx(float(open[k]), 1.0)
	_check("outdoors passes everything", ok)
	var roof := Shelter.gains(1.0, 0.0)
	_check("a roof stops the precipitation", is_zero_approx(float(roof["precip"])))
	_check("a roof alone keeps the fog", is_equal_approx(float(roof["fog"]), 1.0))
	_check("a roof alone keeps the rain heard", is_equal_approx(float(roof["rain_sound"]), 1.0))
	var room := Shelter.gains(1.0, 1.0)
	_check("a room clears the fog", is_zero_approx(float(room["fog"])))
	_check("a room muffles the wind", float(room["wind_sound"]) < 0.5)
	_check("a room muffles the rain heard", float(room["rain_sound"]) < float(roof["rain_sound"]))
	_check("a room leaves few grains", float(room["dust"]) < 0.3)
	# Walls with no roof are not a room.
	var walls := Shelter.gains(0.0, 1.0)
	_check("enclosed is capped by covered", is_equal_approx(float(walls["fog"]), 1.0))
	var nan := Shelter.gains(NAN, NAN)
	_check("NaN reads as outdoors", is_equal_approx(float(nan["precip"]), 1.0))
	var mono := true
	var prev := 2.0
	for i in 11:
		var g := Shelter.gains(1.0, float(i) / 10.0)
		mono = mono and float(g["wind_sound"]) <= prev + 1e-6
		prev = float(g["wind_sound"])
	_check("wind falls as the walls close in", mono)


func _test_rays() -> void:
	var open := Shelter.from_rays(false, 8, 8)
	_check("no roof = open, whatever the walls", is_zero_approx(float(open["covered"])) and is_zero_approx(float(open["enclosed"])))
	var carport := Shelter.from_rays(true, 1, 8)
	_check("a carport is covered", is_equal_approx(float(carport["covered"]), 1.0))
	_check("a carport is not a room", is_zero_approx(float(carport["enclosed"])))
	var room := Shelter.from_rays(true, 8, 8)
	_check("walls all round = a room", is_equal_approx(float(room["enclosed"]), 1.0))
	var half := Shelter.from_rays(true, 5, 8)
	_check("an open doorway is part enclosed", float(half["enclosed"]) > 0.0 and float(half["enclosed"]) < 1.0)
	var bld := Shelter.from_rays(false, 0, 0, true)
	_check("inside an OSM building = a room", is_equal_approx(float(bld["enclosed"]), 1.0))


func _test_box() -> void:
	# A 10 x 4 rectangle turned 30 degrees, floor 2 m, roof 5 m.
	var a := deg_to_rad(30.0)
	var u := Vector2(cos(a), sin(a))
	var v := Vector2(-u.y, u.x)
	var c := Vector2(20.0, -7.0)
	var poly := PackedVector2Array([c - u * 5 - v * 2, c + u * 5 - v * 2, c + u * 5 + v * 2, c - u * 5 + v * 2])
	var b := Shelter.footprint_box(poly, 2.0, 5.0)
	var size: Vector3 = b["size"]
	_check("box size along the long edge", absf(size.x - 10.0) < 0.01 and absf(size.z - 4.0) < 0.01)
	_check("box height floor to roof", absf(size.y - 3.0) < 0.01)
	var centre: Vector3 = b["centre"]
	_check("box centre on the footprint", Vector2(centre.x, centre.z).distance_to(c) < 0.01 and absf(centre.y - 3.5) < 0.01)
	var basis: Basis = b["basis"]
	_check("box turned with the building", absf(absf(basis.x.dot(Vector3(u.x, 0, u.y))) - 1.0) < 0.001)
	_check("a sliver footprint makes no box", Shelter.footprint_box(PackedVector2Array([Vector2.ZERO, Vector2.ONE]), 0, 3).is_empty())


func _test_field() -> void:
	var o := PrecipitationVfx.roof_field_origin(Vector3(5.1, 1.7, -2.2))
	_check("field snaps to its grid", o == Vector3(4.0, 0.0, -4.0) or o == Vector3(4.0, 0.0, 0.0))
	var o2 := PrecipitationVfx.roof_field_origin(Vector3(5.6, 1.2, -2.6))
	_check("a small step does not move the field", o2.x == o.x)
	var mask := PrecipitationVfx.ROOF_FIELD_MASK
	_check("the field leaves vegetation out", (mask & VegetationRuntime.VEG_RENDER_LAYER) == 0)
	_check("the field sees the default layer and water", (mask & 1) != 0 and (mask & WaterBuilder.WATER_RENDER_LAYER) != 0)


func _test_sound() -> void:
	var base := {"wind_ms": 10.0, "rain_mmh": 12.0, "stream_v_ms": 1.0, "stream_dist_m": 5.0,
		"sun_sin_alt": 0.4, "forest": 0.8, "volume": 1.0, "first_person": true}
	var out := AmbientMix.levels(base)
	var zero := base.duplicate()
	zero["covered"] = 0.0
	zero["enclosed"] = 0.0
	_check("outdoors the sound is unchanged", AmbientMix.levels(zero) == out)
	var inside := base.duplicate()
	inside["covered"] = 1.0
	inside["enclosed"] = 1.0
	var inn := AmbientMix.levels(inside)
	_check("indoors the wind and rain are quieter",
		float(inn["wind"]) < float(out["wind"]) and float(inn["rain"]) < float(out["rain"]) and float(inn["rain"]) > 0.0)


## One class's seven factors + ground_coupled, pinned by hand.
func _pin(id: String, want: Array, ground: bool) -> void:
	var p := Shelter.protection(id)
	var ok := str(p.get("class", "")) == id and bool(p.get("ground_coupled", not ground)) == ground
	for i in Shelter.FACTORS.size():
		ok = ok and is_equal_approx(float(p.get(Shelter.FACTORS[i], -1.0)), float(want[i]))
	_check("class %s: rain snow wind dust_smoke fog sun thermal %s, ground %s" % [id, str(want), str(ground)], ok)


func _test_protection() -> void:
	# Order: rain, snow, wind, dust_smoke, fog, sun, thermal.
	_pin("open", [1, 1, 1, 1, 1, 1, 1], false)
	_pin("covered", [0, 0, 1, 1, 1, 0, 1], false)
	_pin("enclosed", [0, 0, 0, 0.65, 0, 0, 1], false)
	_pin("sealed", [0, 0, 0, 0.0, 0, 0, 1], false)
	_pin("insulated", [0, 0, 0, 0.65, 0, 0, 0.2], false)
	_pin("earth_sheltered", [0, 0, 0, 0.65, 0, 0, 0], true)
	_pin("greenhouse", [0, 0, 0, 0.65, 0.5, 1, 0.8], false)
	_check("the factor list is the seven", Shelter.FACTORS == ["rain", "snow", "wind", "dust_smoke", "fog", "sun", "thermal"])
	_check("every class id is in the list and answers to itself",
		Shelter.CLASSES.size() == 7 and Shelter.protection(Shelter.CLASSES[3])["class"] == "sealed")
	_check("an unknown class is open", Shelter.protection("moon_base") == Shelter.protection("open"))
	_check("the hyphenated id is the same class", Shelter.protection("earth-sheltered") == Shelter.protection("earth_sheltered"))
	_check("greenhouse lets the sun in", is_equal_approx(float(Shelter.protection("greenhouse")["sun"]), 1.0))
	_check("sealed lets no dust or smoke in", is_zero_approx(float(Shelter.protection("sealed")["dust_smoke"])))
	_check("indoor air is the weather gate's rule, not a copy",
		is_equal_approx(float(Shelter.protection("enclosed")["dust_smoke"]), 1.0 - NpcWeatherGate.AIR_INDOOR_RELIEF))
	# Slice 1 numbers stay put: the visual dust kept indoors is 0.15.
	_check("enclosed visual dust stays 0.15", is_equal_approx(float(Shelter.gains(1.0, 1.0)["dust"]), 0.15))


func _test_class_choice() -> void:
	# Building: the OSM footprint probe result, no world.
	var bld := Shelter.from_rays(false, 0, 0, true)
	bld["source"] = "building"
	_check("an OSM building is enclosed", Shelter.class_from_probe(bld) == "enclosed")
	var roof := Shelter.from_rays(true, 0, 16)
	roof["source"] = "structure"
	_check("roof-only rays are covered", Shelter.class_from_probe(roof) == "covered")
	var carport := Shelter.from_rays(true, 1, 16)
	carport["source"] = "structure"
	_check("a carport with one wall stays covered", Shelter.choose_class(false, "", carport) == "covered")
	var none := Shelter.from_rays(false, 0, 16)
	_check("no hit is open", Shelter.class_from_probe(none) == "open" and Shelter.class_from_probe({}) == "open")
	var room := Shelter.from_rays(true, 16, 16)
	room["source"] = "structure"
	_check("walls under a roof are enclosed", Shelter.class_from_probe(room) == "enclosed")
	var doorway := Shelter.from_rays(true, 10, 16)
	doorway["source"] = "structure"
	_check("a room with an open side is still covered, below the half mark",
		float(doorway["enclosed"]) < 0.5 and Shelter.class_from_probe(doorway) == "covered")
	_check("walls with no roof are open", Shelter.class_from_probe({"covered": 0.0, "enclosed": 1.0}) == "open")
	_check("NaN is open", Shelter.class_from_probe({"covered": NAN, "enclosed": NAN}) == "open")
	# First match wins: the hole, then the declared thing, then the probe.
	_check("inside an earthworks hole is earth-sheltered, whatever the rays say",
		Shelter.choose_class(true, "greenhouse_structure", none) == "earth_sheltered")
	_check("a greenhouse overhead is greenhouse even if the rays see a roof only",
		Shelter.choose_class(false, "greenhouse_structure", roof) == "greenhouse")
	_check("a dome, a shiftpod and a living vehicle are enclosed",
		Shelter.declared_class("domelab_structure") == "enclosed" and Shelter.declared_class("shiftpod") == "enclosed"
		and Shelter.declared_class("vehiclelab_rv") == "enclosed" and Shelter.declared_class("geodesic_dome") == "enclosed")
	_check("an Earthship model is earth-sheltered", Shelter.declared_class("earthshiplab_structure") == "earth_sheltered")
	_check("an undeclared prop leaves it to the probe",
		Shelter.declared_class("space_room") == "" and Shelter.declared_class("pallet_rack") == ""
		and Shelter.choose_class(false, "pallet_rack", roof) == "covered")
	_check("the forklift is not a room", Shelter.declared_class("vehicle_forklift") == "")
	# at() without a world: outdoors, finite, complete.
	var a := Shelter.at(null, Vector3.ZERO)
	var keys_ok := true
	for k in ["class", "rain", "snow", "wind", "dust_smoke", "fog", "sun", "thermal", "ground_coupled", "covered", "enclosed", "source"]:
		keys_ok = keys_ok and a.has(k)
	_check("at() with no world is open and complete", keys_ok and a["class"] == "open" and is_zero_approx(float(a["covered"])))
	var a2 := Shelter.at_probed(null, Vector3.ZERO, bld)
	_check("at_probed on a building: enclosed, fully covered", a2["class"] == "enclosed" and is_equal_approx(float(a2["enclosed"]), 1.0)
		and a2["source"] == "building" and is_zero_approx(float(a2["rain"])))
	# The weather gate's exposure for each class (no chore or morale change).
	var g := NpcWeatherGate
	_check("exposure map: open outdoor, covered sheltered, walled indoor, unknown outdoor",
		g.exposure_for_shelter_class("open") == g.EXPOSURE_OUTDOOR
		and g.exposure_for_shelter_class("covered") == g.EXPOSURE_SHELTERED
		and g.exposure_for_shelter_class("enclosed") == g.EXPOSURE_INDOOR
		and g.exposure_for_shelter_class("sealed") == g.EXPOSURE_INDOOR
		and g.exposure_for_shelter_class("insulated") == g.EXPOSURE_INDOOR
		and g.exposure_for_shelter_class("earth_sheltered") == g.EXPOSURE_INDOOR
		and g.exposure_for_shelter_class("greenhouse") == g.EXPOSURE_INDOOR
		and g.exposure_for_shelter_class("nonsense") == g.EXPOSURE_OUTDOOR)
	var every := true
	for c in Shelter.CLASSES:
		every = every and g.EXPOSURES.has(g.exposure_for_shelter_class(c))
	_check("every class maps to an exposure the gate knows", every)


## A stand-in loader: one mapped house over the origin, 4 m roof, and a switch
## for "its roof has fallen in" (TerrainLoader.ruin_roof_gone, F-045 phase 7).
const FAKE_LOADER := """extends Node
var gone := false
var asked := 0
var with_ruins := true
func roof_surface_at(x: float, z: float) -> Dictionary:
	if absf(x) > 5.0 or absf(z) > 5.0:
		return {"ok": false}
	return {"ok": true, "y": 4.0, "normal": Vector3.UP, "flat": true, "building_idx": 0, "tag": "bldg_0_0"}
func pick_building_at_world(x: float, z: float) -> Dictionary:
	return {"valid": true, "points": PackedVector2Array([Vector2(-5, -5), Vector2(5, -5), Vector2(5, 5), Vector2(-5, 5)])}
func ground_height_at(x: float, z: float) -> float:
	return 0.0
"""
const FAKE_RUIN := """
func ruin_roof_gone(rs: Dictionary) -> bool:
	asked += 1
	return gone
"""


func _fake_loader(with_ruins: bool) -> Node:
	var sc := GDScript.new()
	sc.source_code = FAKE_LOADER + (FAKE_RUIN if with_ruins else "")
	sc.reload()
	var n := Node.new()
	n.set_script(sc)
	n.name = "TerrainLoader"
	return n


func _test_ruined_roof() -> void:
	var main := Node3D.new()
	root.add_child(main)
	var old := _fake_loader(false)
	main.add_child(old)
	var at := Vector3(0.0, 1.5, 0.0)
	var p0 := Shelter.probe(main, at)
	_check("a loader with no ruins: the house shelters as ever", p0["source"] == "building" and is_equal_approx(float(p0["covered"]), 1.0))
	old.free()
	var l := _fake_loader(true)
	main.add_child(l)
	var p1 := Shelter.probe(main, at)
	_check("roof standing: covered and enclosed", p1["source"] == "building" and is_equal_approx(float(p1["covered"]), 1.0)
		and is_equal_approx(float(p1["enclosed"]), 1.0) and int(l.get("asked")) == 1)
	l.set("gone", true)
	var p2 := Shelter.probe(main, at)
	_check("roof fallen in: not covered", is_zero_approx(float(p2["covered"])) and is_zero_approx(float(p2["enclosed"]))
		and p2["source"] != "building")
	_check("roof fallen in: the rain gets through", is_equal_approx(float(Shelter.gains(p2["covered"], p2["enclosed"])["precip"]), 1.0))
	var out := Shelter.probe(main, Vector3(20.0, 1.5, 0.0))
	_check("outside the house the ruin is not asked", is_zero_approx(float(out["covered"])) and int(l.get("asked")) == 2)
	main.free()
