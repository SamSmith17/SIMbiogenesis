extends SceneTree

## Shelter (F-007): the gains table, the ray rule, the room box, the roof
## heightfield's snapping and layers, and the ambient sound indoors. Offline.
## Run: Godot --headless --path . --script core/shelter_selftest.gd

const EXPECTED_CHECKS := 28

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
