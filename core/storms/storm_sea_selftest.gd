extends SceneTree

## What a hurricane does to the sea (offline, F-048 slice 7a): wind setup and surge by hand, the
## shelf integral, the waves (SPM 1984) and the way they fade from the land.
##   Godot --headless --path . --script core/storms/storm_sea_selftest.gd

const EXPECTED_CHECKS := 33
const H0 := 17758000.0

var _n := 0
var _fails := 0


func _initialize() -> void:
	_test_shelf()
	_test_setup()
	_test_waves()
	_test_overlay()
	StormOverlay.clear()
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("STORM SEA SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _n])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String, got: Variant = null) -> void:
	_n += 1
	if not cond:
		_fails += 1
		print("FAIL %s%s" % [what, "" if got == null else "  (got %s)" % str(got)])


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(is_finite(a) and absf(a - b) <= tol, what, "%s, want %s" % [a, b])


func _hur(over: Dictionary = {}) -> Dictionary:
	var c := {"kind": "hurricane", "arrives_abs_h": H0, "from_deg": 270.0, "speed_ms": 5.5, "peak_ms": 55.0,
		"radius_m": 30000.0, "rain_mmh": 60.0, "miss_m": 0.0, "lat": 30.0}
	c.merge(over, true)
	return StormPlan.make(c, Vector2.ZERO)


func _test_shelf() -> void:
	_near(StormSea.cd(5.0), 0.0012, 1e-9, "drag under 11 m/s")
	_near(StormSea.cd(20.0), (0.49 + 0.065 * 20.0) * 0.001, 1e-9, "drag at 20 m/s (Large & Pond)")
	_near(StormSea.cd(80.0), 0.0028, 1e-9, "drag is capped")
	var sh := StormSea.shelf_from_profile([], 0.0)
	_ok(float(sh["int"]) > 1450.0 and float(sh["int"]) < 1550.0, "a 1/500 shelf from 5 to 100 m is about 1500", sh["int"])
	_ok(not bool(sh["known"]) and absf(float(sh["slope"]) - 0.002) < 1e-9, "no depths: the estimate, said so")
	var d: Array = []
	for i in 20:
		d.append(5.0 + 2.0 * float(i))
	var k := StormSea.shelf_from_profile(d, 1000.0)
	_ok(bool(k["known"]) and float(k["int"]) > 0.0 and absf(float(k["slope"]) - 0.002) < 2e-4, "a known profile and its slope", k["slope"])
	var deep := StormSea.shelf_from_profile([200.0, 220.0], 1000.0)
	_ok(is_finite(float(deep["int"])) and float(deep["int"]) < 20.0, "deep water adds little", deep["int"])


func _test_setup() -> void:
	var sh := StormSea.shelf_from_profile([], 0.0)
	sh["to_sea"] = Vector2(1.0, 0.0)
	var s_on := StormSea.setup_m(Vector2(-55.0, 0.0), sh)
	_near(s_on, 1.451, 0.06, "setup by hand: 55 m/s onshore over a 1500 shelf")
	_near(StormSea.setup_m(Vector2(55.0, 0.0), sh), -s_on / 3.0, 1e-6, "offshore wind sets it down, by a third")
	_near(StormSea.setup_m(Vector2(0.0, -55.0), sh), 0.0, 1e-9, "wind along the shore: none")
	_near(StormSea.setup_m(Vector2(NAN, 0.0), sh), 0.0, 1e-9, "junk wind: none")
	var f := {"pressure_d_hpa": -74.0, "press_w": 1.0, "w": 1.0, "wind": Vector2(-55.0, 0.0)}
	_near(StormSea.surge_m(f, sh), 0.74 + s_on, 1e-6, "surge = inverse barometer + setup")
	_near(StormSea.surge_m({"pressure_d_hpa": 0.0, "w": 0.0, "wind": Vector2.ZERO}, sh), 0.0, 1e-9, "no storm: no surge")


func _test_waves() -> void:
	var ev := _hur()
	var to_south := Vector2(0.0, 1.0)
	var w := StormSea.waves(ev, 30000.0, 0.0, H0, to_south)
	_near(float(w.get("hs", NAN)), 8.745, 0.25, "SPM wave height at the eyewall, by hand")
	_near(float(w.get("tm", NAN)), 11.4, 0.3, "SPM period at the eyewall, by hand")
	_ok(StormSea.waves(ev, 30000.0, 0.0, H0, Vector2(1.0, -1.0)).is_empty(), "wind and swell both off the land: none")
	# North of the centre the wind blows west: off the land of a west coast, with the storm out at sea.
	var ag := StormSea.waves(ev, 21000.0, -21000.0, H0, Vector2(-1.0, 0.3))
	_ok(float(ag.get("hs", 0.0)) > 3.5, "the swell runs in against an offshore wind", ag.get("hs"))
	var eye := StormSea.waves(ev, 0.0, 0.0, H0, Vector2.ZERO)
	_ok(float(eye.get("hs", 0.0)) >= 5.0, "the seas stay high in the eye", eye.get("hs"))
	var far := StormSea.waves(ev, 400000.0, 0.0, H0, Vector2.ZERO)
	_ok(float(far.get("hs", 0.0)) > 1.5 and float(far.get("hs", 0.0)) < 4.0, "a swell reaches 400 km", far.get("hs"))
	_near(float(far.get("dir_from", NAN)), 270.0, 1.0, "the swell comes from the centre")
	_ok(StormSea.waves(ev, 1.0e6, 0.0, H0, Vector2.ZERO).is_empty(), "no waves 1000 km out")
	_ok(StormSea.waves(_hur({"kind": "windstorm"}), 0.0, 0.0, H0, Vector2.ZERO).is_empty(), "a wind storm makes no waves")
	_ok(StormSea.waves(ev, NAN, 0.0, H0, Vector2.ZERO).is_empty(), "NaN point: none")
	var base := {"hs": 3.0, "tm": 8.0, "dir": 270.0}
	var c := StormSea.combine_waves(base, {"hs": 4.0, "tm": 12.0, "dir_from": 270.0})
	_near(float(c["hs"]), 5.0, 1e-6, "heights add in energy")
	_near(float(c["tm"]), (8.0 * 9.0 + 12.0 * 16.0) / 25.0, 1e-6, "period weighted by energy")
	_near(float(c["dir"]), 270.0, 0.01, "same bearing stays")
	var alone := StormSea.combine_waves({}, {"hs": 4.0, "tm": 12.0, "dir_from": 200.0})
	_ok(absf(float(alone["hs"]) - 4.0) < 1e-6 and absf(float(alone["hs_s"]) - 4.0) < 1e-6, "with no day data it stands alone")
	_ok(StormSea.combine_waves(base, {}) == base, "no storm waves: the day's own")


func _test_overlay() -> void:
	StormOverlay.set_events([_hur()], Vector2.ZERO)
	var sh := StormSea.shelf_from_profile([], 0.0)
	sh["to_sea"] = Vector2(0.0, -1.0)
	var h_wall := H0 + 30000.0 / 5.5 / 3600.0
	var s_eye := StormOverlay.sea_surge(H0, sh)
	var s_wall := StormOverlay.sea_surge(h_wall, sh)
	_near(s_eye, 0.74, 0.1, "surge in the eye is the air pressure's")
	_ok(s_wall > 1.0 and s_wall < 3.2, "surge at the first eyewall, onshore", s_wall)
	_ok(absf(StormOverlay.sea_surge(H0 - 40.0, sh)) < 0.1, "a day out it is nothing", StormOverlay.sea_surge(H0 - 40.0, sh))
	_ok(not StormOverlay.sea_waves(h_wall, Vector2.ZERO).is_empty(), "the overlay finds the storm's waves")
	StormOverlay.clear()
	_ok(StormOverlay.sea_surge(H0, sh) == 0.0 and StormOverlay.sea_waves(H0, Vector2.ZERO).is_empty(), "no storm: nothing")
