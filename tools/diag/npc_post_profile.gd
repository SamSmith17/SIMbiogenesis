extends RefCounted
## What the population tick's per-camp bookkeeping costs, piece by piece (NOT a
## check): each step of `npc_full_post` called on its own a few times, every
## finished one-off chore whose world effect has not fired (it is tried again
## each tick), and the nav grid's bake steps.
##   tools\harness.ps1 -World <w> -RunScript res://tools/diag/npc_post_profile.gd -Timeout 600


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var gv := ServiceLocator.graph()
	var br = gv.get("_npc_population")
	var g = br.get("_nav_grid")
	if g != null and not g.is_ready():
		print("post: nav %dx%d layers %d obstacles %d phase %s" % [g.nx, g.nz, g.layers, g._obstacles.size(), g._phase])
		var worst := {}
		while not g.is_ready():
			var ph: int = g._phase
			var oi: int = g._obstacle_i
			var t0 := Time.get_ticks_usec()
			g.bake_step(br.NAV_BAKE_CHUNK)
			var ms := (Time.get_ticks_usec() - t0) / 1000.0
			var w: Array = worst.get(ph, [0, 0.0, 0.0])
			worst[ph] = [w[0] + 1, w[1] + ms, maxf(w[2], ms)]
			if ms > 20.0:
				print("post: nav phase %d step %.0f ms obstacle %d..%d %s" % [ph, ms, oi, g._obstacle_i, str(g._obstacles[oi]).left(150) if oi < g._obstacles.size() else ""])
		print("post: nav phases {phase: [steps, total ms, worst]} ", worst)
		var t1 := Time.get_ticks_usec()
		br.get("_nav_query").setup(g)
		print("post: nav query setup %.1f ms" % ((Time.get_ticks_usec() - t1) / 1000.0))
	for i in 300:
		await tree.process_frame
	var flow = gv.get("_resource_flow")
	var model = gv.get("model")
	var h := float(main.call("get_absolute_hours"))
	var engines: Dictionary = br.get("_engines")
	for iid in engines:
		var e = engines[iid]
		var board = e.chore_board
		print("post: camp %s people %d chores %d" % [iid, e.agents.size(), board.chores.size()])
		_time("set_habitat_demand", func(): flow.set_habitat_demand(iid, {}))
		_time("dispatch_effects", func(): br._dispatch_chore_effects(e, main))
		_time("alarms", func(): br._service_alarms(iid, e, h))
		_time("machine_chores", func(): br._service_machine_chores(iid, e, model, main, h))
		_time("oncall", func(): br._service_oncall(iid, e, model, h))
		_time("duty_roster", func(): br._service_duty_roster(iid, e, h))
		var store = br.get("_project_stores").get(iid)
		if store != null:
			print("post: projects ", store.projects.size())
			_time("store_sync", func(): store.sync(board, h))
			_time("build_progress", func(): br._push_build_progress(store, board, main))
		for c in board.chores:
			if str(c.get("repeat", "daily")) != "once":
				continue
			var eff: Dictionary = c.get("effect", {})
			var due: Array = Array(SiteProject.due_stage_effects(c))
			if (int(c.get("done_day", -1)) >= 0 and not eff.is_empty() and not bool(c.get("effect_done", false))) or not due.is_empty():
				var t0 := Time.get_ticks_usec()
				var ok = SiteProjectEffects.execute(main, eff)
				print("post: UNFIRED %s -> %s in %.1f ms: %s" % [str(c.get("label")), str(ok), (Time.get_ticks_usec() - t0) / 1000.0, str(eff).left(160)])
	return {"pass": true}


func _time(tag: String, f: Callable) -> void:
	var v: Array = []
	for i in 5:
		var t0 := Time.get_ticks_usec()
		f.call()
		v.append((Time.get_ticks_usec() - t0) / 1000.0)
	print("post: %-20s %s ms" % [tag, str(v.map(func(x): return snappedf(x, 0.01)))])
