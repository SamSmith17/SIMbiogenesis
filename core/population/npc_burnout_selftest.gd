extends SceneTree

## NpcBurnout (F-041 P17a), offline: the bands at their edges, the
## hysteresis, the same band from the full tier's and the light tier's own
## inputs, the slot packing round trip, and the shader mirror constants.
##   Godot --headless --path . --script core/population/npc_burnout_selftest.gd

const EXPECTED_CHECKS := 34

var _pass := 0
var _fail := 0


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL: ", what)


func _initialize() -> void:
	_test_bands()
	_test_hysteresis()
	_test_both_tiers()
	_test_packing()
	_test_shader_mirror()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL: ran %d checks, expected %d" % [total, EXPECTED_CHECKS])
	print("npc_burnout_selftest: %d passed, %d failed — %s" % [_pass, _fail, "PASS" if _fail == 0 else "FAIL"])
	quit(0 if _fail == 0 else 1)


func _test_bands() -> void:
	var B := NpcBurnout.Band
	_ok(NpcBurnout.band_at(0.8, 0.2, false) == B.OK, "a happy rested person is fine")
	_ok(NpcBurnout.band_at(0.55, 0.9, false) == B.TIRED, "short of sleep is tired")
	_ok(NpcBurnout.band_at(0.45, 0.1, false) == B.TIRED, "Fuck Me is tired")
	_ok(NpcBurnout.band_at(0.45, 0.1, true) == B.ANGRY, "Fuck It with a need nobody meets is angry")
	_ok(NpcBurnout.band_at(0.6, 0.1, true) == B.OK, "a blocked need on good morale is not yet anger")
	_ok(NpcBurnout.band_at(0.25, 0.1, false) == B.ANGRY, "Fuck You is angry")
	_ok(NpcBurnout.band_at(0.08, 0.1, false) == B.BURNT, "under the quit threshold is burnt out")
	_ok(NpcBurnout.BURNT_BELOW == NpcMorale.QUIT_THRESHOLD, "burnt out starts where quitting starts")
	_ok(NpcBurnout.band_at(0.12, 0.0, false) == B.ANGRY and NpcBurnout.band_at(0.1199, 0.0, false) == B.BURNT,
		"the burnt edge is the quit threshold exactly")
	_ok(NpcBurnout.is_sad(B.TIRED) and not NpcBurnout.is_sad(B.OK), "dejected from tired on")
	_ok(NpcBurnout.gait(B.TIRED) < 1.0 and NpcBurnout.gait(B.BURNT) < NpcBurnout.gait(B.TIRED)
		and NpcBurnout.gait(B.ANGRY) > 1.0 and NpcBurnout.gait(B.OK) == 1.0,
		"tired drags, burnt drags more, angry stomps")


func _test_hysteresis() -> void:
	var B := NpcBurnout.Band
	_ok(NpcBurnout.band(0.47, 0.1, false, B.OK) == B.TIRED, "worse at once")
	_ok(NpcBurnout.band(0.52, 0.1, false, B.TIRED) == B.TIRED, "just over the edge stays tired")
	_ok(NpcBurnout.band(0.56, 0.1, false, B.TIRED) == B.OK, "clear of the margin lifts it")
	_ok(NpcBurnout.band(0.32, 0.1, false, B.ANGRY) == B.ANGRY, "anger lingers just over its edge")
	_ok(NpcBurnout.band(0.36, 0.1, false, B.ANGRY) == B.TIRED, "anger lifts one band, to tired")
	_ok(NpcBurnout.band(0.8, 0.8, false, B.TIRED) == B.TIRED, "sleepy stays tired until rested past the margin")
	_ok(NpcBurnout.band(0.8, 0.7, false, B.TIRED) == B.OK, "rested past the margin is fine")
	# A morale wobbling across 0.50 holds one gait.
	var prev := -1
	var flips := 0
	for k in 40:
		var m := 0.5 + 0.02 * sin(float(k))
		var b := NpcBurnout.band(m, 0.1, false, prev)
		if prev >= 0 and b != prev:
			flips += 1
		prev = b
	_ok(flips <= 1, "a wobble across an edge does not flicker (%d flips)" % flips)


## The full tier (NpcAgent) and the light tier (CrowdCohort) give the same band
## from the same morale, sleep need and blocked needs.
func _test_both_tiers() -> void:
	var cases := [
		[0.8, 0.2, ""], [0.55, 0.9, ""], [0.45, 0.1, "thirst"], [0.45, 0.1, "hygiene"],
		[0.25, 0.1, ""], [0.05, 0.3, "hunger"],
	]
	var c := CrowdCohort.new()
	c.resize(cases.size())
	var same := true
	for i in cases.size():
		var row: Array = cases[i]
		var a := NpcAgent.new()
		a.morale = float(row[0])
		a.needs["sleep"] = float(row[1])
		if not str(row[2]).is_empty():
			a.blocked[str(row[2])] = true
		var fb := a.refresh_burnout()
		c.morale[i] = float(row[0])
		c.needs[i * 6 + NpcAgent.NEEDS.find("sleep")] = float(row[1])
		c.blocked[i] = 0
		if not str(row[2]).is_empty():
			c.blocked[i] = 1 << NpcAgent.NEEDS.find(str(row[2]))
		var lb := c.refresh_burnout(i)
		if fb != lb or lb != c.burnout_of(i):
			same = false
			print("  tiers differ on %s: full %d light %d" % [str(row), fb, lb])
	_ok(same, "both tiers give the same band from the same inputs")
	_ok(NpcBurnout.blocked_critical({"thirst": true}) and not NpcBurnout.blocked_critical({"hygiene": true}),
		"only critical needs count as blocked (dict)")
	_ok(NpcBurnout.blocked_critical_mask(1 << NpcAgent.NEEDS.find("sleep"))
		and not NpcBurnout.blocked_critical_mask(1 << NpcAgent.NEEDS.find("enrichment")),
		"only critical needs count as blocked (mask)")
	var marked := c.take_dirty()
	_ok(not (marked["indices"] as PackedInt32Array).is_empty() or bool(marked["all"]), "a band change marks the person's slot")
	_ok(c.burn.size() == c.morale.size(), "the band array follows the roster")
	c.resize(cases.size() + 3)
	_ok(c.burn.size() == cases.size() + 3 and c.burnout_of(cases.size() + 1) == 0, "new people start fine")


func _test_packing() -> void:
	var ok := true
	for b in 4:
		for seed in [0.0, 0.123, 0.5, 0.999, 1.0]:
			var v := NpcBurnout.pack_seed(seed, b)
			var u := NpcBurnout.unpack_seed(v)
			if int(u["band"]) != b or absf(float(u["seed"]) - seed) > 1e-6:
				ok = false
	_ok(ok, "band and seed round trip through the slot")
	_ok(int(NpcBurnout.unpack_seed(NpcHash.unit01("x", "pose"))["band"]) == 0, "a plain seed (passers-by) reads as fine")
	_ok(int(NpcBurnout.unpack_seed(NpcBurnout.pack_seed(0.4, 9))["band"]) == NpcBurnout.Band.BURNT, "an out-of-range band is clamped")
	# float32 (what the GPU stores): the band and seed survive.
	var v32 := PackedFloat32Array([NpcBurnout.pack_seed(0.731, 3)])[0]
	_ok(int(NpcBurnout.unpack_seed(v32)["band"]) == 3 and absf(float(NpcBurnout.unpack_seed(v32)["seed"]) - 0.731) < 1e-5,
		"the packing survives float32")


func _test_shader_mirror() -> void:
	var src := FileAccess.get_file_as_string("res://core/population/crowd_figure.gdshader")
	_ok(_shader_const(src, "BURN_SEED_STRIDE") == NpcBurnout.SEED_STRIDE, "the figure shader's seed stride")
	var gait_ok := true
	for i in 4:
		if absf(_shader_const(src, "BURN_GAIT_%d" % i) - float(NpcBurnout.GAIT[i])) > 1e-6:
			gait_ok = false
	_ok(gait_ok, "the figure shader's gait per band")
	_ok(src.contains("burn_gait * 6.283"), "the walk cadence uses the band's gait")
	var card := FileAccess.get_file_as_string("res://core/population/crowd_card.gdshader")
	_ok(card.contains("seed_raw - 2.0 * floor(seed_raw / 2.0)") and NpcBurnout.SEED_STRIDE == 2.0,
		"the card shader takes the band back out of the seed")
	_ok(src.contains("v_burn = burn;"), "the figure shader hands the band to the fragment stage")


func _shader_const(src: String, name: String) -> float:
	var re := RegEx.new()
	re.compile("const float %s\\s*=\\s*([-0-9.]+);" % name)
	var m := re.search(src)
	return float(m.get_string(1)) if m != null else NAN
