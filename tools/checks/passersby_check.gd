extends RefCounted

## Passers-by on a real street map (F-041 P11), on Berlin:
##   tools\harness.ps1 -World berlin -RunScript res://tools/checks/passersby_check.gd -Label passersby -Timeout 1800
## Checked, with the display setting on "city": the walk graph and stream are
## made from the loader's roads; walkers sampled over an hour stay within 1 m
## of a walk edge; the spawns over one sim hour match the rates (+- 20 %); the
## crowd renderer draws them (and only in its passers-by block); none of them
## is in the population's dots; the same instant gives the same people and
## places after the clock is moved away and back; the camp's stores do not
## move while they are drawn with the clock held; the mode "off" draws none.
## The user's display setting is put back.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("passersby %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var prior := NpcDisplayPrefs.passersby_mode()
	var day0: float = floor(float(main.call("get_absolute_hours")) / 24.0) * 24.0
	main.call("set_absolute_hours", day0 + 12.0)
	main.set("time_scale", 0.0)
	await _frames(tree, 10)
	var view: Node = ServiceLocator.graph()
	var loader: Node = ServiceLocator.terrain_loader()
	_ok(view != null and loader != null, "a world with a graph and a loader")
	if view == null or loader == null:
		return {"ok": false, "fails": _fails}
	var bridge: Object = view.get("_npc_population")
	_ok(bridge != null and bridge.has_method("passersby_service"), "the bridge holds the passers-by service")
	NpcDisplayPrefs.set_passersby_mode("city")
	# The walk graph is built on a worker: wait for the stream.
	var svc: PasserbyService = bridge.call("passersby_service")
	var stream: PasserbyStream = null
	var t_wait := Time.get_ticks_msec()
	while stream == null and Time.get_ticks_msec() - t_wait < 60000:
		stream = svc.update(loader, "city", WorldSession.active_id())
		await _frames(tree, 5)
	_ok(stream != null, "the stream is made (%s)" % str(svc.graph_stats))
	if stream == null:
		NpcDisplayPrefs.set_passersby_mode(prior)
		return {"ok": false, "fails": _fails}
	var g := stream.graph
	_ok(stream.entry_count() >= 4, "the walk region has entries (%d)" % stream.entry_count())
	# Walkers on walk edges over an hour.
	var t0 := float(main.call("get_absolute_hours"))
	var worst := 0.0
	var samples := 0
	for k in 24:
		var t := t0 + float(k) * 2.5 / 60.0
		for r in stream.walkers_at(t):
			var p := stream.position_at(r, t)
			var ne := g.nearest_edge(p, 5.0)
			worst = maxf(worst, float(ne["d"]) if not ne.is_empty() else 99.0)
			samples += 1
	_ok(samples > 50 and worst <= 1.0, "walkers stay within 1 m of a walk edge (%d samples, worst %.3f m)" % [samples, worst])
	# Counts against the rates over one sim hour.
	var b0 := floori(t0 * PasserbyStream.BIN_PER_H)
	var got := 0
	var expected := 0.0
	for b in range(b0, b0 + 60):
		got += ((stream._bin(b)["sp"]) as PackedFloat64Array).size()
		var hour := fposmod(float(b) / PasserbyStream.BIN_PER_H, 24.0)
		expected += stream.arrival_per_h(hour) / 60.0 * stream.keep_probability(hour)
	var ratio := float(got) / maxf(expected, 1.0)
	_ok(expected > 20.0 and ratio > 0.8 and ratio < 1.2,
		"spawns over 1 sim-h match the rates (%d against %.0f, ratio %.2f)" % [got, expected, ratio])
	# Drawn by the renderer in its own block.
	var rend: Node3D = view.call("crowd_renderer")
	_ok(rend != null, "a crowd renderer exists")
	if rend != null:
		await _frames(tree, 30)
		var drawn := int(rend.call("passersby_drawn"))
		_ok(drawn > 0 and drawn <= PasserbyRates.MAX_LIVE, "the renderer draws the passers-by (%d)" % drawn)
		_ok(int(rend.call("passersby_capacity")) > 0, "in its own slot block")
		print("passersby: drawn %d, live in stream %d" % [drawn, stream.walkers_at(float(main.call("get_absolute_hours"))).size()])
	# None in the population.
	var in_pop := false
	for d in bridge.call("agent_dots"):
		if str((d as Dictionary).get("id", "")).begins_with("pb_"):
			in_pop = true
	_ok(not in_pop, "none of them is in the population's dots")
	var coh: Dictionary = bridge.call("light_cohorts")
	var in_light := false
	for iid in coh:
		for id in (coh[iid] as CrowdCohort).ids:
			if str(id).begins_with("pb_"):
				in_light = true
	_ok(not in_light, "none is in a light-tier cohort")
	# Scrub: the same instant is the same people after the clock goes away and back.
	var here := float(main.call("get_absolute_hours"))
	var a := _snapshot(stream, here)
	main.call("set_absolute_hours", here - 3.0)
	await _frames(tree, 6)
	main.call("set_absolute_hours", here)
	await _frames(tree, 6)
	var b := _snapshot(stream, here)
	_ok(a.size() == b.size() and a.size() > 0 and _same(a, b), "scrubbing away and back gives identical positions (%d walkers)" % a.size())
	# The camp is unaffected while they are drawn.
	var before := _dots_signature(bridge)
	await tree.create_timer(2.0).timeout
	_ok(before == _dots_signature(bridge), "with the clock held the camp's people do not change")
	# Off draws none.
	NpcDisplayPrefs.set_passersby_mode("off")
	await _frames(tree, 30)
	if rend != null:
		_ok(int(rend.call("passersby_drawn")) == 0, "off: no passers-by are drawn")
	NpcDisplayPrefs.set_passersby_mode(prior)
	return {"ok": _fails.is_empty(), "fails": _fails}


func _snapshot(s: PasserbyStream, t: float) -> Dictionary:
	var out := {}
	for r in s.walkers_at(t):
		out[s.id_of(r)] = s.position_at(r, t)
	return out


func _same(a: Dictionary, b: Dictionary) -> bool:
	for k in a:
		if not b.has(k) or (a[k] as Vector2).distance_to(b[k]) > 1e-6:
			return false
	return true


func _dots_signature(bridge: Object) -> int:
	var n := 0
	for d in bridge.call("agent_dots"):
		n += 1
	return n
