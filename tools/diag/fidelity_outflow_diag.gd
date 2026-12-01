extends RefCounted

## F-022: what draws a store at Full vs a coarse tier in a pre-render
## (NOT a selftest). Renders FOD_SPAN_H (12) hours from the clock at each
## tier in FOD_TIERS (full,sketch) and sums, per wire touching FOD_TANK
## (potable), what the flow engine moved; plus the store's level drop and the
## habitat demand the people set. Read-only (renders restore the world).
##   tools\harness.ps1 -World w6af22bac295d -RunScript res://tools/diag/fidelity_outflow_diag.gd -Timeout 2400


func _frames(tree: SceneTree, n: int) -> void:
	for i in n:
		await tree.process_frame


func _restrooms(main: Node, bridge: Object, tag: String) -> void:
	if bridge == null:
		return
	var reg: Object = bridge.call("_find_registry", main)
	if reg == null:
		print("fod %s: no registry" % tag)
		return
	var seats: Dictionary = bridge.get("_seat_spots")
	for sp in reg.get("spaces"):
		var d: Dictionary = sp
		if str(d.get("space_type", "")) != "restroom":
			continue
		var sid := str(d.get("id", ""))
		var tgt: Dictionary = d.get("target", {})
		print("fod %s: restroom %s target %s/%s bank %s seats %d stalls %s cap %s" % [tag, sid, str(tgt.get("kind", "")),
			str(tgt.get("prop_id", "")), str(d.get("bank_prop", "")), (seats.get(sid, []) as Array).size(),
			str(reg.call("has_stalls", sid)), str(d.get("capacity", "?"))])


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await _frames(tree, 30)
	var gv: Node = main.find_child("SystemGraphView", true, false)
	var model: Object = gv.get("model")
	var flow: Object = gv.call("resource_flow_engine")
	var tank := OS.get_environment("FOD_TANK") if not OS.get_environment("FOD_TANK").is_empty() else "potable"
	var span := float(OS.get_environment("FOD_SPAN_H")) if not OS.get_environment("FOD_SPAN_H").is_empty() else 12.0
	var tiers := (OS.get_environment("FOD_TIERS") if not OS.get_environment("FOD_TIERS").is_empty() else "full,sketch").split(",")
	main.set("time_scale", 0.0)
	if OS.get_environment("FOD_RESET_PREFS") == "1":
		PopTestPrefs.reset_defaults()
		print("fod: PopTestPrefs reset to the defaults (ideal supply %s)" % str(PopTestPrefs.ideal_supply()))
	else:
		print("fod: PopTestPrefs as saved (ideal supply %s)" % str(PopTestPrefs.ideal_supply()))
	var t0 := float(main.call("get_absolute_hours"))
	var names := {}
	for it in model.get("items"):
		names[str((it as Dictionary)["id"])] = str(((it as Dictionary).get("specs", {}) as Dictionary).get("name", (it as Dictionary)["id"]))
	var conns := {}
	for c in model.get("connections"):
		var cd: Dictionary = c
		if str(cd.get("source_item_id", "")) == tank or str(cd.get("target_item_id", "")) == tank:
			conns[str(cd["id"])] = cd
	var seats_every := OS.get_environment("FOD_SEATS_EVERY") == "1"
	print("fod: seat spots resolved %s" % ("every people tick" if seats_every else "once a real second (as shipped)"))
	var results := {}
	for tier in tiers:
		gv.call("set_sim_fidelity", str(tier))
		main.call("set_absolute_hours", t0)
		await _frames(tree, 2)
		var r: Node = gv.call("sim_renderer")
		r.call("invalidate_all")
		var acc := {}
		var dem := {}
		var states := {}
		var hourly := {}
		var starv := {}
		var acts := {}
		var tickdem := [0.0]
		var byact := {}
		var flushes := {}
		var bridge: Object = gv.get("_npc_population")
		if bridge != null:
			print("fod %s: hab tier %s, %d agents" % [tier, str(bridge.call("tier_of", "hab")), int((bridge.call("summary_for", "hab") as Dictionary).get("present", -1)) if bridge.has_method("summary_for") else -1])
		_restrooms(main, bridge, str(tier) + " start")
		var ok: Dictionary = r.call("start", t0 + span)
		if not bool(ok.get("ok", false)):
			print("fod %s: render refused %s" % [tier, str(ok)])
			continue
		var hooked := false
		while bool(r.call("is_active")):
			var stp: Object = r.get("_stepper")
			if stp != null and not hooked:
				stp.set("on_step", func(cursor: float, sh: float) -> void:
					var cf: Dictionary = flow.get("_conn_flow")
					for cid in conns:
						if cf.has(cid):
							acc[cid] = float(acc.get(cid, 0.0)) + float((cf[cid] as Dictionary).get("rate", 0.0)) * sh
					var hd: Dictionary = flow.get("_habitat_demand")
					for iid in hd:
						var w := float((hd[iid] as Dictionary).get("water", 0.0))
						dem[iid] = float(dem.get(iid, 0.0)) + w * sh
						var hk := int(floor(cursor - t0 - 1e-6))
						var sk := str(((model.call("get_item", str(iid)) as Dictionary).get("specs", {}) as Dictionary).get("starved_kinds", []))
						starv[sk] = float(starv.get(sk, 0.0)) + sh
						var engs: Dictionary = bridge.get("_engines") if bridge != null else {}
						var eng: Object = engs.get(str(iid), null)
						if eng != null:
							for ag in eng.get("agents"):
								var key2 := "%s/%s" % [str(ag.get("activity")), str(ag.get("state"))]
								acts[key2] = float(acts.get(key2, 0.0)) + sh
						hourly[hk] = float(hourly.get(hk, 0.0)) + w * sh
					for cid in conns:
						var other := str(conns[cid]["source_item_id"]) if str(conns[cid]["target_item_id"]) == tank else str(conns[cid]["target_item_id"])
						var st := str(((model.call("get_item", other) as Dictionary).get("specs", {}) as Dictionary).get("current_state", ""))
						var key := other + ":" + st
						states[key] = float(states.get(key, 0.0)) + sh)
				stp.set("on_people_tick", func(_t: float, sub: float) -> void:
					if seats_every and bridge != null:
						bridge.set("_seat_spots_at_ms", -100000)
					var hd2: Dictionary = flow.get("_habitat_demand")
					for iid2 in hd2:
						tickdem[0] += float((hd2[iid2] as Dictionary).get("water", 0.0)) * sub
					var engs2: Dictionary = bridge.get("_engines") if bridge != null else {}
					for e2 in engs2.values():
						for ag in e2.get("agents"):
							var c: Dictionary = ag.call("current_consumption", {})
							var act := str(ag.get("activity"))
							byact[act] = float(byact.get(act, 0.0)) + float(c.get("water", 0.0)) * sub
							if act == "bladder" and int(ag.get("state")) == 2:
								var fk := "%s@%s" % [str(ag.get("seat_flush")), str(ag.get("target_space_id"))]
								flushes[fk] = int(flushes.get(fk, 0)) + 1)
				hooked = true
			await tree.process_frame
		_restrooms(main, bridge, str(tier) + " end")
		var tl: Object = flow.call("get_timeline", tank)
		var out_l := float(tl.call("integrate_channel", t0, t0 + span, "outflow")) if tl != null else -1.0
		var in_l := float(tl.call("integrate_channel", t0, t0 + span, "inflow")) if tl != null else -1.0
		results[tier] = {"acc": acc, "dem": dem, "out": out_l, "in": in_l, "states": states}
		print("fod %s: timeline in %.1f L out %.1f L · sum of per-tick demand %.1f L" % [tier, in_l, out_l, float(tickdem[0])])
		for cid in acc:
			var cd: Dictionary = conns[cid]
			print("fod %s:   wire %s %s -> %s: %.1f" % [tier, cid, names.get(str(cd["source_item_id"]), "?"), names.get(str(cd["target_item_id"]), "?"), float(acc[cid])])
		for iid in dem:
			print("fod %s:   habitat %s water demand %.1f L" % [tier, names.get(str(iid), iid), float(dem[iid])])
		var hl := ""
		for h in 13:
			hl += " %d:%.0f" % [h, float(hourly.get(h, 0.0))]
		print("fod %s: water by hour%s" % [tier, hl])
		for k in byact:
			print("fod %s: water by activity %s %.1f L (instantaneous)" % [tier, k, float(byact[k])])
		print("fod %s: bladder seat_flush values %s" % [tier, str(flushes)])
		var ak: Array = acts.keys()
		ak.sort()
		for k in ak:
			print("fod %s: act %s %.1f person-h" % [tier, k, float(acts[k])])
		for k in starv:
			print("fod %s: starved %s for %.2f h" % [tier, k, float(starv[k])])
		var ks: Array = states.keys()
		ks.sort()
		for k in ks:
			print("fod %s:   state %s %.2f h" % [tier, k, float(states[k])])
	gv.call("set_sim_fidelity", SimFidelity.FULL)
	main.call("set_absolute_hours", t0)
	return {"ok": true}
