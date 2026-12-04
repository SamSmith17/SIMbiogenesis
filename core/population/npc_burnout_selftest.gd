extends SceneTree

## NpcBurnout (F-041 P17a), offline: the bands at their edges, the
## hysteresis, the same band from the full tier's and the light tier's own
## inputs, the slot packing round trip, and the shader mirror constants.
##   Godot --headless --path . --script core/population/npc_burnout_selftest.gd

const EXPECTED_CHECKS := 56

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
	_test_shout_pairs()
	_test_look_mirror()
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


## P17b: who argues with whom (the same rule for both tiers).
func _test_shout_pairs() -> void:
	var B := NpcBurnout.Band
	# Walk a camp's line: partners are each other's, inside one friend group,
	# and an odd group's last member has nobody.
	var seed := "shout_test_camp"
	var symmetric := true
	var same_group := true
	var lone := 0
	for i in 60:
		var id := "%s_npc_%d" % [seed, i]
		var pid := NpcBurnout.partner_id(id)
		if pid.is_empty():
			lone += 1
			continue
		if NpcBurnout.partner_id(pid) != id:
			symmetric = false
		if NpcFriends.key_of(pid) != NpcFriends.key_of(id):
			same_group = false
	_ok(symmetric, "a shouting partner's partner is the person")
	_ok(same_group, "partners are in one friend group")
	_ok(lone > 0 and lone < 30, "an odd group's last member has nobody (%d lone of 60)" % lone)
	_ok(NpcBurnout.partner_id("not_an_npc_id").is_empty(), "a malformed id has no partner")
	# Find a pair that does argue, and one that does not (the share is a hash).
	var on_a := ""
	var on_b := ""
	var off_pair := 0
	var pairs := 0
	for i in 200:
		var id := "%s_npc_%d" % [seed, i]
		var pid := NpcBurnout.partner_id(id)
		if pid.is_empty() or id > pid:
			continue
		pairs += 1
		if NpcBurnout.pair_shouts(id, pid):
			if on_a.is_empty():
				on_a = id
				on_b = pid
		else:
			off_pair += 1
	_ok(not on_a.is_empty() and off_pair > 0, "some pairs argue and some do not")
	var share := 1.0 - float(off_pair) / float(maxi(pairs, 1))
	_ok(absf(share - NpcBurnout.SHOUT_SHARE) < 0.15, "about SHOUT_SHARE of pairs argue (%.2f)" % share)
	_ok(NpcBurnout.pair_shouts(on_a, on_b) == NpcBurnout.pair_shouts(on_b, on_a), "the pair hash is the same both ways")
	var st := CrowdCohort.POSE_STAND
	var pa := Vector2(0, 0)
	var pb := Vector2(2, 0)
	var sa := NpcBurnout.shout_side(on_a, B.ANGRY, st, pa, on_b, B.ANGRY, st, pb)
	var sb := NpcBurnout.shout_side(on_b, B.ANGRY, st, pb, on_a, B.ANGRY, st, pa)
	_ok(sa > 0 and sb > 0 and sa != sb, "two angry standing friends argue, one side each (%d, %d)" % [sa, sb])
	_ok(NpcBurnout.shout_side(on_a, B.TIRED, st, pa, on_b, B.ANGRY, st, pb) == 0, "only when both are angry")
	_ok(NpcBurnout.shout_side(on_a, B.ANGRY, CrowdCohort.POSE_WALK, pa, on_b, B.ANGRY, st, pb) == 0,
		"not while either walks")
	_ok(NpcBurnout.shout_side(on_a, B.ANGRY, CrowdCohort.POSE_TALK, pa, on_b, B.ANGRY, CrowdCohort.POSE_QUEUE, pb) > 0,
		"talking and queueing count as standing")
	_ok(NpcBurnout.shout_side(on_a, B.ANGRY, st, pa, on_b, B.ANGRY, st,
		Vector2(NpcBurnout.SHOUT_RANGE_M + 0.5, 0)) == 0, "not from across the camp")
	_ok(NpcBurnout.shout_side(on_a, B.ANGRY, st, pa, "%s_npc_199" % seed, B.ANGRY, st, pb) == 0
		or NpcBurnout.partner_id(on_a) == "%s_npc_199" % seed, "only with their own partner")
	# Turns: the answering side speaks while the starting side listens.
	var anti := true
	for k in 40:
		var t := float(k) * 0.37
		var t1 := NpcBurnout.shout_turn(t, 1)
		var t2 := NpcBurnout.shout_turn(t, 2)
		if t1 > 0.9 and t2 > 0.1 or t2 > 0.9 and t1 > 0.1:
			anti = false
	_ok(anti, "the two sides take turns")
	# The light tier on the same rule: a cohort pair made angry and standing.
	var c := CrowdCohort.new()
	c.configure(40, seed, Vector2.ZERO)
	var ia := int(on_a.substr(on_a.rfind("_npc_") + 5))
	var ib := int(on_b.substr(on_b.rfind("_npc_") + 5))
	for i in [ia, ib]:
		c.state[i] = CrowdCohort.S_DOING
		c.act[i] = CrowdCohort.A_MINGLE
		c.vpose[i] = CrowdCohort.VPOSE_STAND
		c.burn[i] = B.ANGRY
	c.bx[ia] = 10.0
	c.bz[ia] = 10.0
	c.bx[ib] = 12.0
	c.bz[ib] = 10.0
	var pc_a := c.pose_code(ia)
	var pc_b := c.pose_code(ib)
	_ok((pc_a == CrowdCohort.POSE_SHOUT or pc_a == CrowdCohort.POSE_SHOUT_B) and pc_a != pc_b,
		"the light tier draws the pair shouting, one side each (%d, %d)" % [pc_a, pc_b])
	_ok(absf(angle_difference(c.face_yaw(ia), PI * 0.5)) < 0.01 and absf(angle_difference(c.face_yaw(ib), -PI * 0.5)) < 0.01,
		"the light tier faces them at each other")
	var angry := [
		{"id": on_a, "pose": CrowdCohort.POSE_TALK, "pos": Vector2(10, 10)},
		{"id": on_b, "pose": CrowdCohort.POSE_STAND, "pos": Vector2(12, 10)}]
	var pairs_full: Dictionary = NpcBurnout.shout_pairs(angry)
	_ok(pairs_full.has(on_a) and pairs_full.has(on_b)
		and int(pairs_full[on_a][0]) == (1 if pc_a == CrowdCohort.POSE_SHOUT else 2),
		"the full tier pairs the same people, on the same sides")
	c.burn[ib] = B.TIRED
	_ok(c.pose_code(ia) != CrowdCohort.POSE_SHOUT and c.pose_code(ia) != CrowdCohort.POSE_SHOUT_B,
		"one calming down ends it")
	c.burn[ib] = B.ANGRY
	c._dirty = {}
	c._all_dirty = false
	c._dirty[ia] = true
	var d := c.take_dirty()
	_ok((d["indices"] as PackedInt32Array).has(ib), "a shouter's change redraws their partner too")


## P17b: the shader's shout constants are the cohort's and NpcBurnout's.
func _test_look_mirror() -> void:
	var src := FileAccess.get_file_as_string("res://core/population/crowd_figure.gdshader")
	_ok(int(_shader_const(src, "POSE_SHOUT")) == CrowdCohort.POSE_SHOUT
		and int(_shader_const(src, "POSE_SHOUT_B")) == CrowdCohort.POSE_SHOUT_B, "the shader's shout pose codes")
	_ok(absf(_shader_const(src, "BURN_SHOUT_RATE") - NpcBurnout.SHOUT_TURN_RATE) < 1e-6, "the shader's turn rate")
	_ok(NpcRig.BURNOUT_CLIPS.size() == 7, "every burnout clip is listed for the avatar's catalog")


func _shader_const(src: String, name: String) -> float:
	var re := RegEx.new()
	re.compile("const float %s\\s*=\\s*([-0-9.]+);" % name)
	var m := re.search(src)
	return float(m.get_string(1)) if m != null else NAN
