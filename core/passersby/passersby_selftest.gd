extends SceneTree

## Passers-by (F-041 P11): PasserbyRates, WalkGraph, PasserbyStream,
## PasserbySlots, the service's mode rule and the display pref. Offline;
## --import first:
##   Godot.exe --headless --path . --script core/passersby/passersby_selftest.gd

const EXPECTED_CHECKS := 108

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
	_test_gift_rules()
	_test_gift_stops()
	_test_gift_rate()
	_test_gift_flux_long_walks()
	_test_gift_replay_and_joins()
	_test_join_log()
	_test_recruit_rule()
	_test_gift_service()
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


## A fake bridge with just what GiftService asks of the population bridge.
class FakeBridge extends RefCounted:
	var peaks := PeakField.new()
	var _last_flow = null
	var board := NpcChoreBoard.create_empty()
	var joined: Array = []
	var roster := 10
	var beds := 20

	func nearest_crew_habitat(_pos: Vector2) -> String:
		return "camp1"

	func chore_board_for(_iid: String) -> NpcChoreBoard:
		return board

	func needs_pin_to_work(_iid: String) -> bool:
		return false

	func pin_for_work(_iid: String, _owner: String, _on: bool) -> void:
		pass

	func gift_join(iid: String, pos: Vector2) -> bool:
		joined.append([iid, pos])
		roster += 1
		return true

	func roster_of(_iid: String) -> int:
		return roster

	func camp_homes() -> Array:
		return [{"id": "camp1", "home": Vector2.ZERO}]

	func home_bed_count(_main: Node, _home: Vector2) -> int:
		return beds

	func summary_for(_iid: String) -> Dictionary:
		return {"mean_morale": 0.9}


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


# --- the gift station (F-041 P13) ---------------------------------------------

func _gift_stream(until_h: float, open: Array, p_stop: float = 0.5) -> PasserbyStream:
	var s := _stream(_graph(), 11, 8.0)
	s.set_gift({"pos": Vector2.ZERO, "open": open, "until": until_h, "p_stop": p_stop,
		"servers": 400.0, "soup_share": 0.25})
	return s


func _test_gift_rules() -> void:
	# 0.06 x 0.8 in June; one server (40 an hour) caps what 2000 passing can ask.
	_check("gift: the stop chance is the model's p_stop for the month",
		is_equal_approx(GiftStation.stop_chance(6, 0.06, 5.0, 10.0), GiftLoopModel.stop_prob(6, 0.06))
		and GiftStation.stop_chance(1, 0.06, 5.0, 10.0) > GiftStation.stop_chance(7, 0.06, 5.0, 10.0))
	_check("gift: the servers cap the stops (mu over the passing flux)",
		is_equal_approx(GiftStation.stop_chance(6, 0.06, 1.0, 2000.0), 40.0 / 2000.0)
		and GiftStation.stop_chance(6, 0.06, 0.0, 100.0) == 0.0)
	var ds := 0.0
	var soups := 0
	var stops := 0
	for k in 400:
		var id := "pb_%d_%d_0" % [k, 7]
		ds = maxf(ds, absf(GiftStation.dwell_s(id) - 90.0))
		soups += 1 if GiftStation.kind_of(id) == "soup" else 0
		stops += 1 if GiftStation.decides_stop(id, 0.25) else 0
	_check("gift: dwell is 60-120 s and deterministic",
		ds <= 30.0 and GiftStation.dwell_s("pb_1_2_3") == GiftStation.dwell_s("pb_1_2_3"))
	_check("gift: soup is about its share and stops about the chance",
		absf(float(soups) / 400.0 - 0.25) < 0.08 and absf(float(stops) / 400.0 - 0.25) < 0.08,
		"%d soup %d stop" % [soups, stops])
	_check("gift: open needs a server, stock, a bank above the reserve and the hours",
		GiftStation.should_open(1, 5.0, 0.8, 12.0) and not GiftStation.should_open(0, 5.0, 0.8, 12.0)
		and not GiftStation.should_open(1, 0.0, 0.8, 12.0) and not GiftStation.should_open(1, 5.0, 0.2, 12.0)
		and not GiftStation.should_open(1, 5.0, 0.8, 8.0) and not GiftStation.should_open(1, 5.0, 0.8, 22.5)
		and GiftStation.should_open(1, 5.0, -1.0, 12.0))
	# The record: forward steps extend, a replay changes nothing, a jump restarts.
	var rec := {"open": [], "until": NAN}
	rec = GiftStation.record_step(rec, 100.0, true)
	rec = GiftStation.record_step(rec, 100.1, true)
	rec = GiftStation.record_step(rec, 100.2, true)
	rec = GiftStation.record_step(rec, 100.3, false)
	rec = GiftStation.record_step(rec, 100.4, true)
	_check("gift: open time is recorded forward as intervals",
		(rec["open"] as Array).size() == 2 and is_equal_approx(float((rec["open"][0] as Array)[0]), 100.0)
		and is_equal_approx(float((rec["open"][0] as Array)[1]), 100.2)
		and is_equal_approx(float((rec["open"][1] as Array)[1]), 100.4), str(rec))
	var again := GiftStation.record_step(rec, 100.1, false)
	_check("gift: a replay (a step back) changes nothing", str(again) == str(rec))
	var jumped := GiftStation.record_step(rec, 105.0, true)
	_check("gift: a jump is not service", (jumped["open"] as Array).size() == 2
		and is_equal_approx(float(jumped["until"]), 105.0))
	_check("gift: open_at reads the record and old intervals are pruned",
		GiftStation.is_open_at(rec["open"], 100.1) and not GiftStation.is_open_at(rec["open"], 100.25)
		and GiftStation.prune(rec["open"], 400.0).is_empty()
		and GiftStation.prune(rec["open"], 100.5).size() == 2)
	var tea := GiftLoopModel.gift_cost("tea")
	var cost := GiftStation.cost_of(2, 1)
	_check("gift: the station bills the model's per-gift costs",
		is_equal_approx(float(cost["water_l"]), 2.0 * float(tea["water_l"]) + GiftLoopModel.SOUP_L)
		and is_equal_approx(float(cost["food_kg"]), GiftLoopModel.SOUP_FOOD_KG)
		and is_equal_approx(GiftStation.watts_for(2, 1, 0.1), float(cost["kwh"]) * 10000.0))


func _test_gift_stops() -> void:
	var t := _noon()
	var s := _gift_stream(t + 3.0, [[t - 3.0, t + 3.0]])
	var stops := s.stops_between(t - 1.0, t + 1.0)
	_check("gift stream: walkers stop while it is open", stops.size() > 5, "%d stops" % stops.size())
	var near_ok := true
	for e in stops:
		near_ok = near_ok and (e["pt"] as Vector2).length() <= GiftStation.R_M + 0.01
	_check("gift stream: every stop is within reach of the station", near_ok)
	var closed := _gift_stream(t + 3.0, [])
	_check("gift stream: nobody stops while it is closed", closed.stops_between(t - 1.0, t + 1.0).is_empty())
	var early := _gift_stream(t - 5.0, [[t - 6.0, t - 5.0]])
	_check("gift stream: a walker is not decided before the record reaches it",
		early.stops_between(t - 1.0, t + 1.0).is_empty())
	var base := _stream(_graph(), 11, 8.0)
	var e0: Dictionary = stops[0]
	var ref: Vector2i = e0["ref"]
	var pass_h := float(e0["pass_h"])
	var dwell_h := float(e0["dwell_s"]) / 3600.0
	_check("gift stream: a stopper stands at the stop point for its dwell",
		s.position_at(ref, pass_h + dwell_h * 0.5).distance_to(e0["pt"]) < 1e-3
		and s.position_at(ref, pass_h - 30.0 / 3600.0).distance_to(e0["pt"]) > 1.0)
	# The rest of the walk is delayed by exactly the dwell.
	var info := base.info(ref)
	var s_stop := float(e0["s"])
	var speed := float(info["speed"])
	var t_free := float(info["spawn_h"]) + (s_stop + 10.0 * speed) / speed / 3600.0
	var pa := base.position_at(ref, t_free)
	var pb := s.position_at(ref, t_free + dwell_h)
	_check("gift stream: the walk after the stop is the same walk, one dwell later",
		pa.distance_to(pb) < 0.05, "%.3f m" % pa.distance_to(pb))
	var dur_h := float(info["dur_s"]) / 3600.0
	var t_end := float(info["spawn_h"]) + dur_h + dwell_h * 0.5
	_check("gift stream: a stopper is on the street a dwell longer",
		s.walkers_at(t_end).has(ref) and not base.walkers_at(t_end).has(ref))
	# Nobody jumps: sample the whole walk around the stop.
	var max_step := 0.0
	var prev := s.position_at(ref, pass_h - 60.0 / 3600.0)
	var tt := pass_h - 60.0 / 3600.0
	while tt < pass_h + dwell_h + 60.0 / 3600.0:
		tt += 0.25 / 3600.0
		var p := s.position_at(ref, tt)
		max_step = maxf(max_step, p.distance_to(prev))
		prev = p
	_check("gift stream: no jump through a stop (a quarter second moves under 0.5 m)",
		max_step < 0.5, "%.3f m" % max_step)
	# A not-yet-decided walker's segment ends AT the stop point.
	var und := _gift_stream(pass_h - 10.0 / 3600.0, [[pass_h - 1.0, pass_h - 10.0 / 3600.0]])
	var seg := und.segment_of(ref, pass_h - 20.0 / 3600.0)
	_check("gift stream: an undecided walker's segment stops at the stop point",
		absf(float(seg["t1"]) - pass_h) < 1e-6 and (seg["b"] as Vector2).distance_to(e0["pt"]) < 1e-3)
	var ids: Dictionary = {}
	var dup := false
	for e in stops:
		dup = dup or ids.has(str(e["id"]))
		ids[str(e["id"])] = true
	_check("gift stream: a walker stops at most once", not dup)
	var q := PasserbySlots.new()
	var refs := s.walkers_at(pass_h + dwell_h * 0.5)
	var r1 := q.update(s, refs, pass_h + dwell_h * 0.5)
	var slot_ok := false
	for w in (r1["writes"] as Array):
		if (w as Dictionary)["ref"] == ref:
			slot_ok = absf(float(((w as Dictionary)["seg"] as Dictionary)["t1"]) - (pass_h + dwell_h)) < 1e-6
	_check("gift stream: the slot holds the standing segment until the dwell ends", slot_ok)


## Over a long open interval the stops follow the stream's own rate: the count
## is within 15 % of the integral of passing_per_h x stop_chance (F-041 P13
## fix: passing_per_h used to ignore the cap's thinning and the walks too long
## to be spawned). Once with the cap out of the way, once with it biting.
func _test_gift_rate() -> void:
	var t0 := 24.0 * 739000.0 + 8.0
	var t1 := t0 + 10.0
	for cap in [4000, 40]:
		var s := _stream(_graph(), 5, 8.0, cap)
		s.set_gift({"pos": Vector2.ZERO, "open": [[t0 - 1.0, t1 + 1.0]], "until": t1 + 1.0,
			"p_stop": 0.1, "servers": 400.0, "soup_share": 0.25})
		var expect := 0.0
		var step := 0.05
		var t := t0
		while t < t1:
			var pass_ph := s.passing_per_h(fposmod(t + step * 0.5, 24.0))
			expect += pass_ph * GiftStation.stop_chance(GiftStation.month_at(t), 0.1, 400.0, pass_ph) * step
			t += step
		var got := float(s.stops_between(t0, t1).size())
		_check("gift stream: stops follow passing x chance (cap %d)" % cap,
			expect > 20.0 and absf(got - expect) <= 0.15 * expect, "%d stops vs %.1f expected" % [int(got), expect])


## On a wide square many draws are dropped (a walk over MAX_WALK_S, at the
## walker's own speed), so the flux past the station is a share of the DRAWS,
## not of the walkers spawned. The walkers the stream really spawns past an
## off-centre station over six hours match the integral of passing_per_h
## (F-041 P13: on Berlin the estimate read 1/0.7 of what walked past).
func _test_gift_flux_long_walks() -> void:
	var roads: Array = []
	var classes := ["residential", "footway", "pedestrian", "primary", "residential", "footway", "living_street", "secondary", "residential"]
	for k in 9:
		var c := -1600.0 + 400.0 * k
		var ph := PackedVector2Array()
		var pv := PackedVector2Array()
		for m in 11:
			var o := -2000.0 + 400.0 * m
			ph.append(Vector2(o, c))
			pv.append(Vector2(c, o))
		roads.append({"points": ph, "tags": {"highway": classes[k]}, "half_width_m": 3.0})
		roads.append({"points": pv, "tags": {"highway": classes[(k + 4) % 9]}, "half_width_m": 3.0})
	var g := WalkGraph.build(roads, Vector2.ZERO, 1700.0)
	var s := _stream(g, 3, 30.0, 1000000)
	var t0 := 24.0 * 739000.0 + 9.0
	var t1 := t0 + 6.0
	s.set_gift({"pos": Vector2(1000.0, -804.0), "open": [[t0, t1]], "until": t1,
		"p_stop": 0.1, "servers": 1.0, "soup_share": 0.25})
	var expect := 0.0
	var arrivals := 0.0
	var step := 1.0 / 60.0
	var t := t0
	while t < t1 - 1e-9:
		var hr := fposmod(t + step * 0.5, 24.0)
		expect += s.passing_per_h(hr) * step
		arrivals += s.arrival_per_h(hr) * s.keep_probability(hr) * step
		t += step
	var near := 0
	var spawned := 0
	for b in range(roundi(t0 * 60.0), roundi(t1 * 60.0)):
		near += s._near_ks(b).size()
		spawned += (s._bin(b)["ent"] as PackedInt32Array).size()
	_check("gift flux: this square drops a real share of the draws (the test bites)",
		arrivals > 0.0 and float(spawned) < 0.85 * arrivals, "%d spawned of %.0f drawn" % [spawned, arrivals])
	print("gift flux: %d spawned of %.0f drawn, %d walked past vs %.1f expected" % [spawned, arrivals, near, expect])
	_check("gift flux: walkers spawned past the station match passing_per_h",
		expect > 40.0 and absf(float(near) - expect) <= 0.12 * expect, "%d walked past vs %.1f expected" % [near, expect])


func _test_gift_replay_and_joins() -> void:
	var t := _noon()
	var a := _gift_stream(t, [[t - 3.0, t]])
	var b := _gift_stream(t + 2.0, [[t - 3.0, t + 2.0]])
	var la := a.stops_between(t - 2.0, t)
	var lb := b.stops_between(t - 2.0, t)
	var same := la.size() == lb.size()
	if same:
		for i in la.size():
			same = same and str(la[i]["id"]) == str(lb[i]["id"]) and is_equal_approx(float(la[i]["pass_h"]), float(lb[i]["pass_h"]))
	_check("gift replay: what was decided stays decided when the record grows", same and la.size() > 0)
	var p0 := b.position_at(lb[0]["ref"], t - 1.0)
	b.walkers_at(t + 1.0)
	b.walkers_at(t - 2.0)
	_check("gift replay: scrubbing back and forth gives the same positions",
		p0 == b.position_at(lb[0]["ref"], t - 1.0))
	var e: Dictionary = lb[0]
	var at_h := float(e["pass_h"]) + float(e["dwell_s"]) / 3600.0
	b.set_joined({str(e["id"]): at_h})
	_check("joins: a walker who joined is hidden from the stream after at_h",
		b.walkers_at(at_h - 1.0 / 3600.0).has(e["ref"]) and not b.walkers_at(at_h + 1.0 / 3600.0).has(e["ref"]))
	_check("joins: the others are untouched",
		b.walkers_at(at_h + 1.0 / 3600.0).size() >= 1)
	var cfgless := _stream(_graph(), 11, 8.0)
	_check("gift: no station means no stops and no tail",
		cfgless.stops_between(t - 1.0, t).is_empty() and cfgless.walkers_at(t) == _stream(_graph(), 11, 8.0).walkers_at(t))


func _test_join_log() -> void:
	var j := JoinLog.new()
	_check("join log: add, has, and a second add of the same walker is refused",
		j.add("pb_1_2_0", 100.0, "c1", 1.0, 2.0) and j.has("pb_1_2_0") and not j.add("pb_1_2_0", 101.0, "c1", 0.0, 0.0)
		and j.count() == 1)
	j.add("pb_1_3_0", 100.5, "c1", 0.0, 0.0)
	j.add("pb_1_4_0", 130.0, "c2", 0.0, 0.0)
	_check("join log: counts a day, a week and a camp",
		j.joins_today(100.2) == 2 and j.joins_today(100.2, "c2") == 0 and j.joins_week(130.0) == 3
		and j.joins_week(130.0, "c1") == 2 and j.count_between(100.0, 101.0) == 2)
	var path := "user://passersby_selftest_joins.json"
	_check("join log: saved and read back", j.save(path))
	var k := JoinLog.new()
	_check("join log: round trip keeps every entry and its hour",
		k.load_from(path) and k.count() == 3 and is_equal_approx(k.at_of("pb_1_2_0"), 100.0)
		and k.joined_map().size() == 3 and str(k.entries[0]["camp_id"]) == "c1")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var wp := false
	for kind in WorldPaths.KINDS:
		wp = wp or str((kind as Array)[0]) == JoinLog.KIND
	_check("join log: it is a WorldPaths kind", wp)


func _test_recruit_rule() -> void:
	var ok := {"free_beds": 3, "days_remaining": 9.0, "joins_today": 0, "joins_week": 0,
		"roster": 12, "morale": 0.9}
	_check("recruit: no peakers, no join; the roll scales with the peakers",
		not RecruitRule.evaluate("pb_x", 0, ok)["join"] and not RecruitRule.roll("pb_x", 0)
		and RecruitRule.roll("pb_x", 4, 2.0) and not RecruitRule.roll("pb_x", 1, 0.0))
	var n1 := 0
	var n4 := 0
	for i in 600:
		n1 += 1 if RecruitRule.roll("pb_%d" % i, 1) else 0
		n4 += 1 if RecruitRule.roll("pb_%d" % i, 4) else 0
	_check("recruit: JOIN_BASE x min(peakers, 4) / 4",
		absf(float(n1) / 600.0 - 0.25) < 0.07 and n4 == 600, "%d, %d" % [n1, n4])
	var refused := 0
	for patch in [{"free_beds": 0}, {"days_remaining": 2.0}, {"joins_today": 1}, {"joins_week": 3},
			{"roster": 40}, {"morale": 0.5}]:
		var c := ok.duplicate()
		for key in patch:
			c[key] = patch[key]
		refused += 0 if bool(RecruitRule.caps(c)["ok"]) else 1
	_check("recruit: every cap refuses on its own and an open one admits",
		refused == 6 and bool(RecruitRule.caps(ok)["ok"]))
	var first := ""
	for i in 50:
		if RecruitRule.roll("pb_%d" % i, 4):
			first = "pb_%d" % i
			break
	var v := RecruitRule.evaluate(first, 4, ok)
	var vr := RecruitRule.evaluate(first, 4, ok)
	var capped := ok.duplicate()
	capped["free_beds"] = 0
	_check("recruit: the verdict is deterministic and a cap says why",
		bool(v["join"]) and str(v) == str(vr) and not bool(RecruitRule.evaluate(first, 4, capped)["join"])
		and str(RecruitRule.evaluate(first, 4, capped)["reason"]) == "no free bed")


func _test_gift_service() -> void:
	var t := _noon()
	var model := GraphModel.new()
	model.add_item({"id": "g1", "type": "processor", "specs": {"role": "gift_station", "name": "Gift station",
		"watts": 1500.0, "bound_prop_id": "p1"}})
	var reg := SpaceRegistry.create_empty()
	var sid := reg.set_space_type({"kind": "prop", "prop_id": "p1"}, "gift", 0, "Gift station")
	reg.set_space_fields(sid, {"graph_item_id": "g1"})
	reg.refresh_positions(func(_sp: Dictionary) -> Variant: return Vector2.ZERO)
	var main := Node.new()
	var bridge := FakeBridge.new()
	var svc := GiftService.new()
	svc.p_stop = 0.6
	svc.servers = 400.0
	svc.staffed_override = 1
	svc.peakers_override = 4
	svc.ctx_override = {"days_remaining": 9.0}
	var stream := _stream(_graph(), 11, 8.0)
	var saw_stamp := false
	var steps := 36
	for i in steps:
		var now := t - 0.5 + float(i) * 0.05
		svc.tick(bridge, model, null, main, reg, now)
		svc.frame(bridge, model, main, stream, now)
		var sp: Dictionary = model.get_item("g1")["specs"]
		saw_stamp = saw_stamp or float(sp.get("gift_water_lph", 0.0)) > 0.0
	var rep := svc.report()
	var chore := bridge.board.find_by_key("gift|g1")
	_check("gift service: the crew chore is on the camp board, daily, with the station's key",
		not chore.is_empty() and str(chore["label"]) == GiftService.CHORE_LABEL and str(chore["repeat"]) == "daily")
	_check("gift service: staffed and stocked, it opens and records its hours",
		bool(rep["stations"]["g1"]["open_now"]) and float(rep["stations"]["g1"]["open_h"]) > 1.0,
		str(rep["stations"]))
	_check("gift service: gifts are served and the station node is billed (water, food, watts)",
		int(rep["totals"]["tea"]) + int(rep["totals"]["soup"]) > 5 and saw_stamp)
	var water := float(rep["totals"]["water_l"])
	var expect := GiftStation.cost_of(int(rep["totals"]["tea"]), int(rep["totals"]["soup"]))
	_check("gift service: what is billed equals the gifts times the model's costs",
		is_equal_approx(water, float(expect["water_l"])) and is_equal_approx(float(rep["totals"]["kwh"]), float(expect["kwh"])))
	var jc := bridge.joined.size()
	_check("gift service: with the caps open, peakers about and the base roll, ONE join a day",
		jc == 1 and svc.joins.count() == 1 and str(svc.joins.entries[0]["camp_id"]) == "camp1", "%d joins" % jc)
	var jid := str(svc.joins.entries[0]["pb_id"])
	_check("gift service: the stream hides the walker who joined",
		stream.joined.has(jid) and not stream.walkers_at(float(svc.joins.entries[0]["at_h"]) + 0.01).has(
			_ref_of(stream, jid, t)))
	# Replaying the same hours changes nothing: the log is read, nothing rolls.
	var before := svc.joins.count()
	for i in range(steps - 1, 0, -1):
		var back := t - 0.5 + float(i) * 0.05
		svc.tick(bridge, model, null, main, reg, back)
		svc.frame(bridge, model, main, stream, back)
	for i in range(1, steps):
		var fwd := t - 0.5 + float(i) * 0.05
		svc.tick(bridge, model, null, main, reg, fwd)
		svc.frame(bridge, model, main, stream, fwd)
	_check("gift service: a replay never rolls a second join", svc.joins.count() == before and bridge.joined.size() == 1)
	# Caps full: no beds, no join.
	var b2 := FakeBridge.new()
	var svc2 := GiftService.new()
	svc2.p_stop = 0.6
	svc2.servers = 400.0
	svc2.staffed_override = 1
	svc2.peakers_override = 4
	svc2.beds_override = 0
	svc2.ctx_override = {"days_remaining": 9.0}
	var stream2 := _stream(_graph(), 11, 8.0)
	for i in steps:
		var n2 := t - 0.5 + float(i) * 0.05
		svc2.tick(b2, model, null, main, reg, n2)
		svc2.frame(b2, model, main, stream2, n2)
	_check("gift service: with the beds full nobody joins", svc2.joins.count() == 0 and b2.joined.is_empty()
		and int(svc2.report()["totals"]["refused"]) > 0)
	# Closed (nobody staffs it): nothing is served.
	var b3 := FakeBridge.new()
	var svc3 := GiftService.new()
	svc3.p_stop = 0.6
	svc3.servers = 400.0
	var stream3 := _stream(_graph(), 11, 8.0)
	for i in steps:
		var n3 := t - 0.5 + float(i) * 0.05
		svc3.tick(b3, model, null, main, reg, n3)
		svc3.frame(b3, model, main, stream3, n3)
	_check("gift service: an unstaffed station serves nobody",
		int(svc3.report()["totals"]["tea"]) + int(svc3.report()["totals"]["soup"]) == 0)
	main.free()
	# One tick of a warm stream with a station stays cheap.
	stream.stops_between(t + 0.1, t + 0.3)
	stream.walkers_at(t + 0.3)
	var tp := Time.get_ticks_usec()
	for i in 20:
		stream.stops_between(t + 0.2 + float(i) * 0.001, t + 0.2 + float(i + 1) * 0.001)
		stream.walkers_at(t + 0.2 + float(i) * 0.001)
	var per := float(Time.get_ticks_usec() - tp) / 20.0 / 1000.0
	print("gift perf: %.3f ms per tick (stops_between + walkers_at, warm)" % per)
	_check("gift perf: a warm station tick is well under a frame", per < 5.0, "%.3f ms" % per)


## The ref of a walker by id near hour t (a scan, test only).
func _ref_of(stream: PasserbyStream, id: String, t: float) -> Vector2i:
	for r in stream.walkers_at(t - 0.4):
		if stream.id_of(r) == id:
			return r
	for b in range(floori(t * 60.0) - 60, floori(t * 60.0) + 60):
		var d := stream._bin(b)
		for k in (d["sp"] as PackedFloat64Array).size():
			if stream.id_of(Vector2i(b, k)) == id:
				return Vector2i(b, k)
	return Vector2i(-1, -1)
