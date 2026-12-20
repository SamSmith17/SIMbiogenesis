extends SceneTree

## Offline: ExposureAdapt (exposure follows the light) and HouseRoomLights' pure rules.
##   Godot --headless --path . --script core/env/exposure_adapt_selftest.gd

const EXPECTED_CHECKS := 22

var _n := 0
var _fail := 0


func _check(what: String, ok: bool, detail: String = "") -> void:
	_n += 1
	if not ok:
		_fail += 1
		print("  FAIL: %s %s" % [what, detail])


func _initialize() -> void:
	# A clear noon and a clear mid-morning are left alone.
	_check("clear noon is 1", is_equal_approx(ExposureAdapt.gain(1.5, 0.9, 1.0, 0.0), 1.0))
	_check("clear mid-morning is 1", is_equal_approx(ExposureAdapt.gain(1.45, 0.65, 1.0, 0.0), 1.0))
	# Overcast noon: the sun's energy is a fifth; exposure rises, less than the light fell.
	var oc := ExposureAdapt.gain(0.3, 0.9, 1.0, 0.0)
	_check("overcast noon is exposed up", oc > 1.25 and oc < 1.8, "%.3f" % oc)
	var l_clear := ExposureAdapt.scene_light(1.5, 0.9, 1.0)
	var l_oc := ExposureAdapt.scene_light(0.3, 0.9, 1.0)
	_check("a partial correction: overcast still reads dimmer", oc * l_oc < l_clear)
	# Sunset: capped.
	var dusk := ExposureAdapt.gain(0.2, 0.03, 0.6, 0.1)
	_check("sunset reaches the cap", is_equal_approx(dusk, ExposureAdapt.MAX_GAIN), "%.3f" % dusk)
	# Night is left alone.
	_check("night is 1", is_equal_approx(ExposureAdapt.gain(0.0, 0.0, 0.0, 1.0), 1.0))
	_check("deep twilight is nearly 1", ExposureAdapt.gain(0.0, 0.0, 0.05, 0.95) < 1.02)
	# Strength.
	_check("strength 0 is off", is_equal_approx(ExposureAdapt.gain(0.3, 0.9, 1.0, 0.0, 0.0), 1.0))
	var half := ExposureAdapt.gain(0.3, 0.9, 1.0, 0.0, 0.5)
	_check("strength 0.5 is half way", is_equal_approx(half, lerpf(1.0, oc, 0.5)))
	# Monotone: less light never lowers the exposure; continuous (no step over 0.05 per 1 % of sun).
	var prev := 1.0
	var mono := true
	var step_max := 0.0
	for i in 101:
		var e := 1.5 * (1.0 - float(i) / 100.0)
		var g := ExposureAdapt.gain(e, 0.8, 1.0, 0.0)
		if g < prev - 1e-6:
			mono = false
		step_max = maxf(step_max, absf(g - prev))
		prev = g
	_check("monotone in the sun's energy", mono)
	_check("continuous", step_max < 0.05, "%.4f" % step_max)
	# Garbage in: finite out.
	var junk := ExposureAdapt.gain(NAN, INF, -3.0, NAN, NAN)
	_check("finite under junk", is_finite(junk) and junk >= 1.0 and junk <= ExposureAdapt.MAX_GAIN, str(junk))
	# Easing: exact for any step, never overshoots.
	var a := ExposureAdapt.ease(1.0, 2.0, 0.1)
	var b := ExposureAdapt.ease(ExposureAdapt.ease(1.0, 2.0, 0.05), 2.0, 0.05)
	_check("ease moves toward the target", a > 1.0 and a < 2.0)
	_check("ease is the same in one step or two", absf(a - b) < 1e-5, "%.6f %.6f" % [a, b])
	_check("a long step lands", absf(ExposureAdapt.ease(1.0, 2.0, 60.0) - 2.0) < 1e-4)
	_check("no time, no move", is_equal_approx(ExposureAdapt.ease(1.3, 2.0, 0.0), 1.3))

	# Room lights: off by day, on by night, off at bedtime, staggered between rooms.
	var hab := HouseRoomLights.habits(1234, 0)
	_check("off on a bright day", not HouseRoomLights.wanted(hab, 0.0, 13.0, 1.0))
	var on_evening := 0
	var on_small_hours := 0
	var thresholds := {}
	for i in 24:
		var h := HouseRoomLights.habits(1234, i)
		thresholds[snappedf(h[0], 0.001)] = true
		if HouseRoomLights.wanted(h, 1.0, 20.5, 1.0):
			on_evening += 1
		if HouseRoomLights.wanted(h, 1.0, 3.0, 1.0):
			on_small_hours += 1
	_check("every room lit in the evening", on_evening == 24, str(on_evening))
	_check("most rooms dark at 3 am", on_small_hours <= 8, str(on_small_hours))
	_check("rooms switch on at different moments of dusk", thresholds.size() >= 12, str(thresholds.size()))
	var part := 0
	for i in 24:
		if HouseRoomLights.wanted(HouseRoomLights.habits(1234, i), 0.4, 20.0, 1.0):
			part += 1
	_check("part way through dusk only some are on", part > 2 and part < 22, str(part))
	_check("the same house, the same habits", HouseRoomLights.habits(1234, 5) == HouseRoomLights.habits(1234, 5))

	if _n != EXPECTED_CHECKS:
		_fail += 1
		print("  FAIL: ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("exposure_adapt_selftest: %s (%d checks)" % ["PASS" if _fail == 0 else "FAILED %d" % _fail, _n])
	quit(0 if _fail == 0 else 1)
