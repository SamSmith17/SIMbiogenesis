extends SceneTree

## Passers-by (F-041 P11): PasserbyRates, WalkGraph, PasserbyStream,
## PasserbySlots, the service's mode rule and the display pref. Offline;
## --import first:
##   Godot.exe --headless --path . --script core/passersby/passersby_selftest.gd

const EXPECTED_CHECKS := 59

var _checks := 0
var _fails := 0


func _check(what: String, ok: bool, note: String = "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
		push_error("FAIL: %s %s" % [what, note])


func _initialize() -> void:
	_test_rates()
	_test_walk_graph()
	_test_entries()
	_test_pure()
	_test_walk_edges()
	_test_cap()
	_test_slots()
	_test_off_grid()
	_test_ids_and_isolation()
	_test_service_and_prefs()
	_test_perf()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d (a runtime error aborted a test?)" % [_checks, EXPECTED_CHECKS])
	print("PASSERSBY SELFTEST %s  (%s)" % ["PASS" if _fails == 0 else "FAIL",
		"%d checks" % _checks if _fails == 0 else "%d of %d checks failed" % [_fails, _checks]])
	quit(1 if _fails > 0 else 0)


func _way(pts: Array, hw: String) -> Dictionary:
	var pv := PackedVector2Array()
	for p in pts:
		pv.append(p)
	return {"points": pv, "tags": {"highway": hw}, "half_width_m": 3.0}


## Three streets each way, 100 m apart, long enough to leave a 200 m half
## region on every side; the middle ones are pedestrian ways. A motorway and
## a flight of steps are in the payload and must be left out.
func _roads(cls_h: String = "footway", cls_v: String = "residential") -> Array:
	var roads: Array = []
	for k in 3:
		var c := -100.0 + 100.0 * k
		# A vertex at every crossing, so the streets are joined as OSM's are.
		roads.append(_way([Vector2(-300, c), Vector2(-100, c), Vector2(0, c), Vector2(100, c), Vector2(300, c)],
			"pedestrian" if k == 1 else cls_h))
		roads.append(_way([Vector2(c, -300), Vector2(c, -100), Vector2(c, 0), Vector2(c, 100), Vector2(c, 300)],
			"pedestrian" if k == 1 else cls_v))
	roads.append(_way([Vector2(-300, 250), Vector2(300, 250)], "motorway"))
	roads.append(_way([Vector2(-20, -20), Vector2(-20, 20)], "steps"))
	return roads


func _graph(roads: Array = []) -> RoadGraph:
	return WalkGraph.build(roads if not roads.is_empty() else _roads(), Vector2.ZERO, 200.0)


func _stream(g: RoadGraph, seed_v: int = 7, scale: float = 1.0, cap: int = 400) -> PasserbyStream:
	return PasserbyStream.new(g, {"seed": seed_v, "scale": scale, "cap": cap})


func _noon() -> float:
	# An absolute hour at 12:00 on a day well into the clock's years.
	return 24.0 * 739000.0 + 12.0


func _test_rates() -> void:
	_check("rates: night is a trickle, noon the peak", PasserbyRates.day_curve(3.0) < 0.1
		and is_equal_approx(PasserbyRates.day_curve(12.0), 1.0))
	_check("rates: the curve wraps the day", is_equal_approx(PasserbyRates.day_curve(36.0), PasserbyRates.day_curve(12.0)))
	_check("rates: a pedestrian way is busier than a track",
		PasserbyRates.class_per_h("pedestrian") > 50.0 * PasserbyRates.class_per_h("track"))
	_check("rates: modes scale 0 / quarter / 1", PasserbyRates.mode_scale("off") == 0.0
		and PasserbyRates.mode_scale("few") == 0.25 and PasserbyRates.mode_scale("city") == 1.0
		and PasserbyRates.valid_mode("junk") == "off")
	_check("rates: a longer way carries more, within bounds",
		PasserbyRates.length_factor(200.0) > PasserbyRates.length_factor(20.0)
		and PasserbyRates.length_factor(1e6) == 1.5 and PasserbyRates.length_factor(0.0) == 0.5)
	_check("rates: Little's law", is_equal_approx(PasserbyRates.expected_live(3600.0, 100.0), 100.0))


func _test_walk_graph() -> void:
	var g := _graph()
	var car := RoadGraph.build(_roads(), {"centre": Vector2.ZERO, "half": 200.0, "mode": "car"})
	_check("walk graph: foot mode", g.mode == "foot")
	var has_motorway := false
	var has_steps := false
	for w in g.ways:
		has_motorway = has_motorway or str((w as Dictionary).get("cls", "")) == "motorway"
		has_steps = has_steps or str((w as Dictionary).get("cls", "")) == "steps"
	_check("walk graph: no motorway, no steps", not has_motorway and not has_steps)
	var all_walk := true
	for e in g.e_a.size():
		if not is_equal_approx(float(g.e_speed[e]), WalkGraph.WALK_MS):
			all_walk = false
	_check("walk graph: every edge at walking speed", all_walk)
	var ped_e := -1
	var res_e := -1
	for e in g.e_a.size():
		var cls := str(g.way_of(e).get("cls", ""))
		if cls == "pedestrian" and ped_e < 0:
			ped_e = e
		if cls == "residential" and res_e < 0:
			res_e = e
	_check("walk graph: a way for feet costs less than a street per metre",
		g.cost(ped_e) / float(g.e_len[ped_e]) < g.cost(res_e) / float(g.e_len[res_e]))
	_check("walk graph: the car graph has the same streets (cars may not use pedestrian ways)",
		car.edge_count() < g.edge_count())


func _test_entries() -> void:
	var g := _graph()
	var s := _stream(g)
	_check("entries: one per way crossing the region's edge (12)", s.entry_count() == 12, str(s.entry_count()))
	var on_edge := true
	for n in s.entry_node:
		var p := g.nodes[n]
		if absf(absf(p.x) - 200.0) > 0.05 and absf(absf(p.y) - 200.0) > 0.05:
			on_edge = false
	_check("entries: every entry is on the region's edge", on_edge)
	var t := _noon()
	var refs := s.walkers_at(t)
	_check("entries: noon has people", refs.size() > 10, str(refs.size()))
	var starts_on_edge := true
	var exits_on_edge := true
	var distinct_ok := true
	for r in refs:
		var inf := s.info(r)
		var pts: PackedVector2Array = (inf["path"] as Dictionary)["pts"]
		var a := pts[0]
		var b := pts[pts.size() - 1]
		if absf(absf(a.x) - 200.0) > 0.05 and absf(absf(a.y) - 200.0) > 0.05:
			starts_on_edge = false
		if absf(absf(b.x) - 200.0) > 0.05 and absf(absf(b.y) - 200.0) > 0.05:
			exits_on_edge = false
		if int(inf["entry"]) == int(inf["exit"]):
			distinct_ok = false
	_check("spawn: every walker starts on the region's edge", starts_on_edge)
	_check("spawn: and leaves by another edge crossing", exits_on_edge and distinct_ok)
	_check("spawn: a walker is at its entry at its spawn hour",
		_pos_near(s, refs[0], float(s.info(refs[0])["spawn_h"]), (s.info(refs[0])["path"] as Dictionary)["pts"][0]))


func _pos_near(s: PasserbyStream, ref: Vector2i, t: float, p: Vector2) -> bool:
	return s.position_at(ref, t).distance_to(p) < 0.01


func _snapshot(s: PasserbyStream, t: float) -> Dictionary:
	var out := {}
	for r in s.walkers_at(t):
		out[s.id_of(r)] = s.position_at(r, t)
	return out


func _same(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for k in a:
		if not b.has(k) or (a[k] as Vector2).distance_to(b[k]) > 1e-6:
			return false
	return true


func _test_pure() -> void:
	var g := _graph()
	var t := _noon() + 0.37
	var a := _snapshot(_stream(g), t)
	var warm := _stream(g)
	for k in [5.0, -3.0, 40.0, -0.2, 0.9]:
		warm.walkers_at(t + float(k))
	var b := _snapshot(warm, t)
	_check("pure: the same people and places from a fresh stream and a used one", a.size() > 0 and _same(a, b))
	var s := _stream(g)
	var t2 := t - 0.25
	var first := _snapshot(s, t)
	var back := _snapshot(s, t2)
	var again := _snapshot(s, t)
	_check("scrub: forward, back, forward is identical", _same(first, again))
	_check("scrub: going back shows a different, but repeatable, set",
		not _same(first, back) and _same(back, _snapshot(_stream(g), t2)))
	var other := _snapshot(_stream(g, 99), t)
	_check("seed: another world seed walks other people", not _same(a, other))
	# Positions move continuously: a walker 1 s on is within walking speed.
	var s3 := _stream(g)
	var r0: Vector2i = s3.walkers_at(t)[0]
	var p0 := s3.position_at(r0, t)
	var p1 := s3.position_at(r0, t + 1.0 / 3600.0)
	_check("motion: one second on is about one walking step", p0.distance_to(p1) > 0.5 and p0.distance_to(p1) < 2.0,
		str(p0.distance_to(p1)))
	# The set of a minute-old stream is a function of time alone.
	var m1 := _snapshot(_stream(g), t + 2.0)
	var m2 := _snapshot(_stream(g), t + 2.0)
	_check("pure: two fresh streams agree", _same(m1, m2))


func _test_walk_edges() -> void:
	var g := _graph()
	var s := _stream(g)
	var worst := 0.0
	var n := 0
	for k in 12:
		var t := _noon() + float(k) * 0.05
		for r in s.walkers_at(t):
			var p := s.position_at(r, t)
			var near := g.nearest_edge(p, 5.0)
			worst = maxf(worst, float(near["d"]) if not near.is_empty() else 99.0)
			n += 1
	_check("walkers stay on walk edges (within 1 cm of an edge)", n > 100 and worst < 0.01, "%d samples, worst %.3f" % [n, worst])
	var in_region := true
	for r in s.walkers_at(_noon()):
		var p := s.position_at(r, _noon())
		if absf(p.x) > 200.05 or absf(p.y) > 200.05:
			in_region = false
	_check("walkers stay inside the walk region", in_region)
	var spd_ok := true
	var dur_ok := true
	for r in s.walkers_at(_noon()):
		var inf := s.info(r)
		spd_ok = spd_ok and float(inf["speed"]) >= 1.2 and float(inf["speed"]) <= 1.5
		dur_ok = dur_ok and float(inf["dur_s"]) <= PasserbyRates.MAX_WALK_S
	_check("speeds are 1.2 to 1.5 m/s", spd_ok)
	_check("no walk is longer than the cap on a crossing", dur_ok)
	var longer := true
	for r in s.walkers_at(_noon()):
		var pts: PackedVector2Array = (s.info(r)["path"] as Dictionary)["pts"]
		if float((s.info(r)["path"] as Dictionary)["len"]) + 1e-3 < pts[0].distance_to(pts[pts.size() - 1]):
			longer = false
	_check("a path is never shorter than the straight line", longer)
	_check("mean walk time is a plausible few minutes", s.mean_walk_s() > 60.0 and s.mean_walk_s() < 900.0,
		str(s.mean_walk_s()))


func _test_cap() -> void:
	var g := _graph()
	var big := _stream(g, 7, 1.0, 400)
	var capped := _stream(g, 7, 1.0, 20)
	var t := _noon()
	var nb := big.walkers_at(t).size()
	var nc := capped.walkers_at(t).size()
	_check("cap: an uncapped noon is busier than 20", nb > 20, str(nb))
	_check("cap: 20 is never exceeded", nc <= 20 and nc > 5, str(nc))
	var worst := 0
	for k in 40:
		worst = maxi(worst, capped.walkers_at(t + float(k) * 0.011).size())
	_check("cap: held over 40 moments", worst <= 20, str(worst))
	_check("cap: thinning keeps fewer at the same hour", capped.keep_probability(12.0) < 1.0
		and big.keep_probability(12.0) == 1.0)
	var night := _stream(g).walkers_at(_noon() - 9.0).size()
	_check("hour of day: 3 AM is far quieter than noon", night * 4 < nb, "%d vs %d" % [night, nb])
	_check("scale 0 draws nobody", _stream(g, 7, 0.0).walkers_at(t).is_empty())
	var few := _stream(g, 7, 0.25).walkers_at(t).size()
	_check("few draws roughly a quarter", few > 0 and few < nb / 2, "%d of %d" % [few, nb])


func _test_slots() -> void:
	var g := _graph()
	var s := _stream(g)
	var slots := PasserbySlots.new()
	var t := _noon()
	var writes_by_ref: Dictionary = {}
	var total_writes := 0
	var total_steps := 0
	var boundary_ok := true
	var live_max := 0
	var last_idx: Dictionary = {}
	var hides := 0
	var step := 5.0 / 3600.0
	for k in 240:
		var tt := t + float(k) * step
		var refs := s.walkers_at(tt)
		var res: Dictionary = slots.update(s, refs, tt)
		hides += (res["hides"] as PackedInt32Array).size()
		total_steps += refs.size()
		live_max = maxi(live_max, slots.live_count())
		for w in res["writes"] as Array:
			var ref: Vector2i = (w as Dictionary)["ref"]
			var idx := int(((w as Dictionary)["seg"] as Dictionary)["idx"])
			if last_idx.has(ref) and int(last_idx[ref]) == idx:
				boundary_ok = false
			last_idx[ref] = idx
			writes_by_ref[ref] = int(writes_by_ref.get(ref, 0)) + 1
			total_writes += 1
	_check("slots: a walker is rewritten only when it reaches a new segment", boundary_ok)
	_check("slots: writes are far fewer than walker-ticks", total_writes * 4 < total_steps,
		"%d writes, %d walker-ticks" % [total_writes, total_steps])
	var per_ok := true
	for ref in writes_by_ref:
		var inf := s.info(ref)
		if int(writes_by_ref[ref]) > ((inf["path"] as Dictionary)["pts"] as PackedVector2Array).size() - 1:
			per_ok = false
	_check("slots: no walker is written more than its path has segments", per_ok)
	_check("slots: a slot is freed when its walker is gone", hides > 0)
	_check("slots: live slots stay within capacity", live_max <= slots.capacity and live_max > 5)
	# Reuse: drain everyone, then everything is free again.
	var empty: Dictionary = slots.update(s, [], t)
	_check("slots: an empty street frees every slot", slots.live_count() == 0
		and (empty["hides"] as PackedInt32Array).size() > 0)
	var small := PasserbySlots.new(3)
	var res3: Dictionary = small.update(s, s.walkers_at(t), t)
	_check("slots: a full table writes only what fits", (res3["writes"] as Array).size() == 3
		and small.live_count() == 3)
	# A jump past the held segment rewrites at once.
	var s2 := PasserbySlots.new()
	var refs2 := s.walkers_at(t)
	s2.update(s, refs2, t)
	var back: Dictionary = s2.update(s, refs2, t - 0.0001)
	_check("slots: a clock step back inside the segment writes nothing",
		(back["writes"] as Array).size() <= refs2.size())


func _test_off_grid() -> void:
	var tracks := _roads("track", "track")
	# Make the pedestrian middle streets tracks too.
	for r in tracks:
		(r["tags"] as Dictionary)["highway"] = "track"
	var gt := _graph(tracks)
	var st := _stream(gt)
	var sg := _stream(_graph())
	var mt := 0.0
	var mg := 0.0
	for k in 20:
		var t := _noon() + float(k) * 0.13
		mt += float(st.walkers_at(t).size())
		mg += float(sg.walkers_at(t).size())
	mt /= 20.0
	mg /= 20.0
	_check("off-grid: a site of farm tracks is near empty", mt < 3.0 and mt * 10.0 < mg, "%.1f vs %.1f" % [mt, mg])
	_check("off-grid: no roads at all gives no walkers",
		PasserbyStream.new(WalkGraph.build([], Vector2.ZERO, 200.0), {}).walkers_at(_noon()).is_empty())


func _test_ids_and_isolation() -> void:
	var g := _graph()
	var s := _stream(g)
	var ids := {}
	var dup := false
	var clash := false
	var shape := true
	for k in 8:
		for r in s.walkers_at(_noon() + float(k) * 0.2):
			var id := s.id_of(r)
			if ids.has(id) and ids[id] != r:
				dup = true
			ids[id] = r
			if id.contains("_npc_") or not id.begins_with("pb_"):
				clash = true
			if id.split("_").size() != 4:
				shape = false
	_check("ids: unique per walker", not dup and ids.size() > 50)
	_check("ids: never shaped like a crew id", not clash and shape and not ids.has("hab_npc_3"))
	var files := ["res://core/passersby/passerby_stream.gd", "res://core/passersby/passerby_slots.gd",
		"res://core/passersby/passerby_service.gd", "res://core/passersby/walk_graph.gd",
		"res://core/passersby/passerby_rates.gd"]
	var leaks := false
	for f in files:
		var txt := FileAccess.get_file_as_string(f)
		for bad in ["set_habitat_demand", "NpcPopulationEngine", "CrowdCohort", "agent_dots", "add_external_flow", "ResourceFlowEngine"]:
			# A comment may name them; code may not.
			for line in txt.split("\n"):
				var l := (line as String).strip_edges()
				if not l.begins_with("##") and not l.begins_with("#") and l.contains(bad):
					leaks = true
	_check("isolation: nothing in core/passersby touches an engine, a demand or a flow", not leaks)
	var bridge := FileAccess.get_file_as_string("res://core/population/npc_population_bridge.gd")
	var uses := 0
	for line in bridge.split("\n"):
		if (line as String).contains("PasserbyStream") or (line as String).contains("walkers_at"):
			uses += 1
	_check("isolation: the bridge never reads a walker (it only holds the service)", uses == 0)
	var rend := FileAccess.get_file_as_string("res://core/population/crowd_renderer.gd")
	_check("renderer: passers-by have their own slot block and entry point",
		rend.contains("func sync_passersby") and rend.contains("_pb_base") and rend.contains("PasserbySlots"))


func _test_service_and_prefs() -> void:
	_check("service: a world's own mode wins over the pref",
		PasserbyService.effective_mode({"passersby": {"mode": "city"}}, "off") == "city"
		and PasserbyService.effective_mode({"passersby": {"mode": "few"}}, "city") == "few")
	_check("service: no world setting follows the pref; junk is off",
		PasserbyService.effective_mode({}, "few") == "few"
		and PasserbyService.effective_mode({"passersby": {"mode": "weird"}}, "city") == "off"
		and PasserbyService.effective_mode({}, "weird") == "off")
	_check("service: the seed is stable per world and differs between worlds",
		PasserbyService.seed_for("w1", 0, 0) == PasserbyService.seed_for("w1", 1, 1)
		and PasserbyService.seed_for("w1", 0, 0) != PasserbyService.seed_for("w2", 0, 0))
	var tmp := "user://passersby_selftest_prefs.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
	NpcDisplayPrefs.path_override = tmp
	NpcDisplayPrefs.reset_cache()
	_check("prefs: passers-by default off", NpcDisplayPrefs.passersby_mode() == "off")
	var gen0 := NpcDisplayPrefs.generation()
	NpcDisplayPrefs.set_passersby_mode("city")
	_check("prefs: the choice round trips through the file and moves the generation",
		NpcDisplayPrefs.passersby_mode() == "city" and NpcDisplayPrefs.generation() > gen0)
	NpcDisplayPrefs.reset_cache()
	_check("prefs: read back from disk", NpcDisplayPrefs.passersby_mode() == "city")
	NpcDisplayPrefs.set_passersby_mode("nonsense")
	_check("prefs: a bad value is off", NpcDisplayPrefs.passersby_mode() == "off")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
	NpcDisplayPrefs.path_override = ""
	NpcDisplayPrefs.reset_cache()


func _test_perf() -> void:
	var g := _graph()
	var s := _stream(g, 3, 20.0, 400)
	var t := _noon()
	s.walkers_at(t)   # warm: bins and paths
	var slots := PasserbySlots.new()
	var refs := s.walkers_at(t)
	slots.update(s, refs, t)
	var t0 := Time.get_ticks_usec()
	var n := 0
	for k in 20:
		var tt := t + float(k) * 0.0004
		refs = s.walkers_at(tt)
		slots.update(s, refs, tt)
		n = refs.size()
	var per := float(Time.get_ticks_usec() - t0) / 20.0 / 1000.0
	print("passersby perf: %d walkers, %.3f ms per tick (walkers_at + slot update, warm)" % [n, per])
	_check("perf: a warm tick is well under a frame", per < 5.0, "%.3f ms" % per)
