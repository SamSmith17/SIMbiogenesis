extends SceneTree
## Offline check of StormLightning: only a grown cumulonimbus flashes and only as much as the weather gives it, the
## waits, the share of bolts, the shape of a flash and of a bolt, the light on the land, the thunder; CloudDeck's
## thunder_level; and, parsed from the files, that the sky, the project's globals, Main, the settings and the video
## are wired to it (nothing headless compiles a shader).
##   Godot --headless --path . --script core/env/storm_lightning_selftest.gd

const EXPECTED_CHECKS := 43

var _checks := 0
var _fails := 0


func _initialize() -> void:
	_test_storms()
	_test_waits()
	_test_flash()
	_test_bolt()
	_test_light_and_sound()
	_test_weather()
	_test_wiring()
	_check("expected check count", _checks + 1 == EXPECTED_CHECKS, "ran %d" % (_checks + 1))
	print("storm lightning selftest: %d checks, %d failure(s) -> %s" % [_checks, _fails, "PASS" if _fails == 0 else "FAIL"])
	quit(0 if _fails == 0 else 1)


func _check(what: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
		push_error("FAIL: %s  %s" % [what, detail])


func _cell(over: Dictionary = {}) -> Dictionary:
	var c := {"genus": CloudDeck.Genus.CB, "x_m": 12000.0, "z_m": -5000.0, "base_m": 1200.0, "top_m": 12000.0, "radius_m": 4000.0,
		"anvil_base_m": 9000.0, "anvil_radius_m": 15000.0, "maturity": 1.0, "growth": 1.0, "decay": 0.0, "thunder": 1.0}
	c.merge(over, true)
	return c


func _test_storms() -> void:
	var full := StormLightning.cell_strength(_cell())
	_check("a full-grown storm under a thunderstorm report is at full strength", absf(full - 1.0) < 1e-6, str(full))
	_check("a towering cumulus never flashes", StormLightning.cell_strength(_cell({"genus": CloudDeck.Genus.TCU})) == 0.0)
	_check("no thunder in the weather, no lightning", StormLightning.cell_strength(_cell({"thunder": 0.0})) == 0.0)
	_check("a young tower with no anvil does not flash", StormLightning.cell_strength(_cell({"maturity": 0.2, "growth": 0.45, "anvil_radius_m": 0.0})) == 0.0)
	var dying := StormLightning.cell_strength(_cell({"maturity": 0.0, "decay": 0.8}))
	_check("a dying storm still flashes now and then in its anvil, a left-over anvil does not",
		dying > 0.02 and dying < 0.2 and StormLightning.cell_strength(_cell({"maturity": 0.0, "decay": 1.3})) == 0.0, str(dying))
	# Along a real life: nothing, then a burst, then nothing, without a jump.
	var prev := -1.0
	var jump := 0.0
	var top := 0.0
	var first := -1.0
	var t := 0.0
	while t < 4.0:
		var c := CloudDeck.storm_cell(CloudDeck.Genus.CB, t, 5, 32, 1200.0, 12000.0, 0.8)
		if c.is_empty():
			break
		c["thunder"] = 1.0
		var s := StormLightning.cell_strength(c)
		if prev >= 0.0:
			jump = maxf(jump, absf(s - prev))
		if first < 0.0 and s > 0.01:
			first = t
		top = maxf(top, s)
		prev = s
		t += 0.01
	_check("over a storm's life it starts after it has grown for a while, peaks and ends smoothly",
		first > 0.25 and first < 0.9 and top > 0.7 and prev < 0.01 and jump < 0.12, "first %.2f top %.2f last %.3f jump %.3f" % [first, top, prev, jump])
	_check("garbage in is 0, not NaN", is_finite(StormLightning.cell_strength({"genus": CloudDeck.Genus.CB, "maturity": NAN, "thunder": INF, "anvil_radius_m": -INF})))


func _test_waits() -> void:
	_check("one full storm: seven flashes a minute", absf(StormLightning.rate_hz([_cell()]) * 60.0 - StormLightning.CELL_PER_MIN) < 1e-4)
	_check("storms add up", absf(StormLightning.rate_hz([_cell(), _cell()]) - 2.0 * StormLightning.rate_hz([_cell()])) < 1e-6)
	_check("no storm or a held clock: never", StormLightning.next_wait_s(0.0, 0.5, 1.0) == INF and StormLightning.next_wait_s(0.2, 0.5, 0.0) == INF)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var sum := 0.0
	var least := INF
	for i in 4000:
		var w := StormLightning.next_wait_s(0.1, rng.randf(), 1.0)
		sum += w
		least = minf(least, w)
	_check("the waits average what the rate says (10 s), never two flashes on top of each other",
		absf(sum / 4000.0 - 10.0) < 0.6 and least >= StormLightning.MIN_GAP_S, "%.2f" % (sum / 4000.0))
	var fast := StormLightning.next_wait_s(5.0, 0.3, 10000.0)
	_check("a fast clock is no strobe", fast >= StormLightning.MIN_GAP_S)
	var hits := [0, 0]
	for i in 2000:
		hits[StormLightning.pick_cell([_cell(), _cell({"thunder": 0.25})], rng.randf())] += 1
	_check("the stronger storm flashes more", hits[0] > 3 * hits[1] and hits[1] > 200, str(hits))
	_check("no storm, no cell", StormLightning.pick_cell([_cell({"thunder": 0.0})], 0.4) == -1 and StormLightning.pick_cell([], 0.4) == -1)


func _test_flash() -> void:
	var ground := 0
	var ok_place := true
	var ok_dur := true
	var ok_lvl := true
	var gaps := 0
	for i in 1500:
		var f := StormLightning.make_flash(_cell(), 100.0, i)
		var p: Vector3 = f["pos"]
		var is_g := int(f["kind"]) == StormLightning.Kind.GROUND
		ground += 1 if is_g else 0
		ok_place = ok_place and p.y > 1300.0 - 1.0 and p.y < 12200.0 and Vector2(p.x - 12000.0, p.z + 5000.0).length() < 4001.0
		if is_g:
			var foot: Vector3 = f["foot"]
			ok_place = ok_place and foot.y == 100.0 and Vector2(foot.x - 12000.0, foot.z + 5000.0).length() < 1.4 * 4000.0
			var st: Array = f["strokes"]
			if st.size() > 1 and float(st[1][0]) - float(st[0][0]) < 0.02:
				gaps += 1
		ok_dur = ok_dur and float(f["dur"]) > 0.15 and float(f["dur"]) < 2.0
		var peak := 0.0
		var t := 0.0
		while t < float(f["dur"]):
			peak = maxf(peak, StormLightning.level(f, t))
			t += 0.004
		ok_lvl = ok_lvl and peak > 0.08 and peak < 1.31 and StormLightning.level(f, float(f["dur"]) + 0.6) < 0.06
	_check("about a quarter of flashes go to the ground", absf(float(ground) / 1500.0 - StormLightning.GROUND_SHARE) < 0.04, str(ground))
	_check("a flash is inside its storm, a bolt lands under it or just outside", ok_place)
	_check("a flash lasts a fraction of a second, two at most", ok_dur)
	_check("it lights up and goes out", ok_lvl)
	_check("a bolt's strokes are apart", gaps == 0)
	var a := StormLightning.make_flash(_cell(), 0.0, 77)
	_check("the same seed is the same flash", var_to_str(a) == var_to_str(StormLightning.make_flash(_cell(), 0.0, 77)))
	var g := StormLightning.make_flash(_cell(), 0.0, 5, StormLightning.Kind.GROUND)
	_check("the leader comes first: no light before the first stroke", StormLightning.level(g, StormLightning.LEADER_S * 0.5) == 0.0 and StormLightning.level(g, StormLightning.LEADER_S + 0.002) > 0.3)
	_check("a slow frame does not miss a stroke", StormLightning.level_over(g, StormLightning.LEADER_S + 0.05, 0.06) > 0.7 * StormLightning.level(g, StormLightning.LEADER_S + 0.001))


func _test_bolt() -> void:
	var top := Vector3(100, 1500, 200)
	var foot := Vector3(400, 20, -100)
	var segs := StormLightning.bolt(top, foot, 9)
	_check("the main channel runs from the cloud to the ground", (segs[0][0] as Vector3) == top and (segs[63][1] as Vector3).is_equal_approx(foot))
	var joined := true
	for i in range(1, 64):
		joined = joined and (segs[i][0] as Vector3) == (segs[i - 1][1] as Vector3)
	_check("with no gap in it", joined)
	var length := 0.0
	for i in 64:
		length += (segs[i][0] as Vector3).distance_to(segs[i][1])
	var straight := top.distance_to(foot)
	_check("it is crooked: longer than a straight line, not a scribble", length > 1.12 * straight and length < 3.0 * straight, "%.2f" % (length / straight))
	var branches := segs.size() - 64
	var ok := branches > 50
	for s in segs:
		ok = ok and float(s[2]) > 0.0 and float(s[2]) <= 1.0 and float(s[3]) >= 0.0 and float(s[3]) <= 1.0 and float(s[4]) >= 0.0 and float(s[4]) <= 1.0
	_check("it branches, the branches thinner and dimmer", ok, "%d segments" % segs.size())
	_check("two bolts differ", var_to_str(StormLightning.bolt(top, foot, 10)) != var_to_str(segs))
	var m := LightningVfx.bolt_mesh(segs)
	_check("the mesh is a quad a segment", m.get_surface_count() == 1 and m.surface_get_array_len(0) == segs.size() * 4 and m.surface_get_array_index_len(0) == segs.size() * 6)


func _test_light_and_sound() -> void:
	var near := StormLightning.ground_energy(1000.0, 1.0)
	_check("a near flash lights the land, a far one hardly", near > 1.5 and StormLightning.ground_energy(10000.0, 1.0) < 0.12 and StormLightning.ground_energy(40000.0, 1.0) < 0.01)
	var n := StormLightning.thunder(1000.0, StormLightning.Kind.GROUND, 1.0)
	var f := StormLightning.thunder(15000.0, StormLightning.Kind.GROUND, 1.0)
	_check("thunder comes three seconds a kilometre later", absf(float(n["delay_s"]) - 2.915) < 0.01 and absf(float(f["delay_s"]) - 43.73) < 0.1)
	_check("far thunder is quieter, lower and duller", float(f["db"]) < float(n["db"]) - 12.0 and float(f["pitch"]) < float(n["pitch"]) and float(f["cutoff_hz"]) < 0.25 * float(n["cutoff_hz"]))
	_check("heat lightning is silent", StormLightning.thunder(30000.0, StormLightning.Kind.GROUND, 1.0).is_empty() and StormLightning.thunder(18000.0, StormLightning.Kind.CLOUD, 1.0).is_empty())
	_check("a storm 50 km off stands 196 m lower", absf(StormLightning.drop_m(50000.0) - 196.2) < 0.5)


func _test_weather() -> void:
	var CB := CloudDeck.Genus.CB
	_check("a reported thunderstorm is full lightning", CloudDeck.thunder_level({"wcode": 95, "cape": 100.0}, CB) == 1.0)
	_check("more instability, more lightning", CloudDeck.thunder_level({"wcode": 3, "cape": 2500.0}, CB) > CloudDeck.thunder_level({"wcode": 3, "cape": 1000.0}, CB) + 0.3)
	_check("an archive day goes by its rain", CloudDeck.thunder_level({"wcode": 63, "cape": NAN, "precip": 12.0}, CB) > CloudDeck.thunder_level({"wcode": 63, "cape": NAN, "precip": 4.0}, CB)
		and CloudDeck.thunder_level({"wcode": 63, "cape": NAN, "precip": NAN}, CB) > 0.0)
	_check("a towering cumulus has none", CloudDeck.thunder_level({"wcode": 95}, CloudDeck.Genus.TCU) == 0.0)
	# From the weather to the storms on screen.
	var deck := CloudDeck.resolve({"cc": 0.8, "cc_low": 0.6, "cc_mid": 0.5, "cc_high": 0.4, "cape": 1800.0, "wcode": 95, "precip": 6.0, "showers": 5.0,
		"t": 27.0, "td": 19.0, "sin_alt": 0.6, "hour": 16.0, "doy": 190, "lat": 40.0}, 17000.5, 12345)
	var shown := CloudDeckEase.new().snap(deck)
	var bolts := 0
	for c in shown.get("cells", []):
		bolts += 1 if float(c.get("thunder", 0.0)) == 1.0 else 0
	_check("a thunderstorm hour's storms carry it to the sky", bolts > 0 and bolts == (shown["cells"] as Array).size(), "%d of %d" % [bolts, (shown["cells"] as Array).size()])


func _test_wiring() -> void:
	var t := func(p: String) -> String: return FileAccess.get_file_as_string("res://" + p)
	var sky: String = t.call("core/env/sky.gdshader")
	var inc: String = t.call("core/env/sky_clouds.gdshaderinc")
	var proj: String = t.call("project.godot")
	_check("the two lights in the clouds are globals the sky reads", proj.contains("sky_flash_a={") and proj.contains("sky_flash_b={")
		and sky.contains("global uniform vec4 sky_flash_a") and sky.contains("global uniform vec4 sky_flash_b") and inc.contains("float cl_flash("))
	_check("towers and decks are both lit by them", inc.count("cl_flash( cam_pos, eye,") == 2 and sky.contains("cl_flash( POSITION, EYEDIR,"))
	var panel: String = t.call("scenes/ui/timeline_settings_panel.gd")
	_check("the player can turn it down, and it is saved", panel.contains("_sky_cb(\"lightning_amount\")") and str(t.call("scenes/ui/sim_settings_controller.gd")).contains("\"lightning_amount\"")
		and str(t.call("scenes/maps/main.gd")).contains("func set_lightning_amount("))
	_check("a video steps it by its own frames", str(t.call("core/climelapse/climelapse_sky_director.gd")).contains("\"video_frame\", _step_s"))
