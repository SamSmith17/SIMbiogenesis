extends RefCounted

## F-022 Phase 0: the Closed Loop Ten FULL-detail pin.
##
## flow_step_bench and dc_energy_pin run on Mount Vernon, which has no
## greenhouse, so neither would notice a change to the greenhouse climate or
## the flow step on a world that has them. This pin does: 24 h of
## ResourceFlowEngine.render_step at 1-minute steps from a fixed clock
## (2026-07-15 10:00, as the other pins), hashed over every tank, wire,
## processor telemetry (flow_step_bench's digest), every greenhouse compound's
## gh_* telemetry and the engine's greenhouse state.
##
## It runs the 24 h TWICE in one process from the same restored start and
## checks the hashes match (determinism). The flow engine only: people are not
## ticked (render_step bills pop-driven habitats from their last demand), so
## the hash does not depend on the NPC tiers.
##
## Env FIDPIN_TIER is reserved for Phase 1 (other tiers' baselines).
## Sandbox only:
##   tools\harness.ps1 -World w6af22bac295d -RunScript res://tools/bench/fidelity_pin.gd -Label fidpin
## Prints `fidpin …` lines.

const BenchScript := preload("res://tools/bench/flow_step_bench.gd")
const PIN_STEPS := 1440
const PIN_STEP_H := 1.0 / 60.0


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await tree.process_frame
	var gv: Node = main.find_child("SystemGraphView", true, false)
	if gv == null:
		return {"ok": false, "why": "no graph view"}
	if bool(gv.get("visible")) and gv.has_method("close_graph_view"):
		gv.call("close_graph_view")
	main.set("time_scale", 0.0)
	await tree.create_timer(1.0, true, false, true).timeout
	var model: Object = gv.get("model")
	var flow: Object = gv.call("resource_flow_engine")
	var bench: RefCounted = BenchScript.new()
	var tier := OS.get_environment("FIDPIN_TIER")
	if tier == "":
		tier = "full"
	var start_abs := float(bench.call("_pin_start_abs", main))
	gv.call("set_ambient_flow_suspended", true)
	var was_suppress: bool = bool(gv.get("_history_suppress"))
	var was_bulk: bool = bool(gv.get("_sim_bulk_update"))
	gv.set("_history_suppress", true)
	gv.set("_sim_bulk_update", true)
	# The start: every item's specs and the engine's between-step state.
	var specs0 := {}
	for it in model.get("items") as Array:
		specs0[str((it as Dictionary).get("id", ""))] = ((it as Dictionary).get("specs", {}) as Dictionary).duplicate(true)
	var internal0: Dictionary = flow.call("internal_state_snapshot") if flow.has_method("internal_state_snapshot") else {}
	var n_gh := 0
	for it in model.get("items") as Array:
		if ((it as Dictionary).get("specs", {}) as Dictionary).get("gh_spec", null) is Dictionary:
			n_gh += 1
	print("fidpin: tier %s · %d items · %d greenhouses · 24 h @ 1 min from abs %.2f" % [
		tier, (model.get("items") as Array).size(), n_gh, start_abs])
	var hashes: Array = []
	for pass_i in 2:
		for iid in specs0:
			if not (model.call("get_item", str(iid)) as Dictionary).is_empty():
				model.call("update_item", str(iid), {"specs": (specs0[iid] as Dictionary).duplicate(true)})
		if flow.has_method("restore_internal_state"):
			flow.call("restore_internal_state", internal0.duplicate(true))
		main.call("set_absolute_hours", start_abs)
		if flow.has_method("clear_timelines"):
			flow.call("clear_timelines")
		var us0 := Time.get_ticks_usec()
		var t := start_abs
		for i in PIN_STEPS:
			t += PIN_STEP_H
			flow.call("render_step", t, PIN_STEP_H, true)
		var ms := (Time.get_ticks_usec() - us0) / 1000.0
		var d: Dictionary = bench.call("_state_digest", model)
		var gh := _gh_digest(model, flow)
		var h := (str(d["hash"]) + "|" + str(gh["hash"])).sha256_text().substr(0, 16)
		hashes.append(h)
		print("fidpin pass %d: %.0f ms (%.2f ms/step) · flow hash %s over %d · greenhouse hash %s over %d · pin %s" % [
			pass_i + 1, ms, ms / PIN_STEPS, str(d["hash"]), int(d["n"]), str(gh["hash"]), int(gh["n"]), h])
	gv.set("_history_suppress", was_suppress)
	gv.set("_sim_bulk_update", was_bulk)
	gv.call("set_ambient_flow_suspended", false)
	var same: bool = hashes[0] == hashes[1]
	print("fidpin %s: %s (pass 1 %s, pass 2 %s)" % [tier,
		"PASS deterministic" if same else "FAIL the two passes differ", hashes[0], hashes[1]])
	return {"ok": same, "pin": hashes[0], "tier": tier}


## Every greenhouse compound's gh_* telemetry + the engine's own greenhouse
## state (masses, controller), floats at 4 dp.
func _gh_digest(model: Object, flow: Object) -> Dictionary:
	var parts: Array = []
	var items: Array = (model.get("items") as Array).duplicate()
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("id", "")) < str(b.get("id", "")))
	for it in items:
		var sp: Dictionary = (it as Dictionary).get("specs", {}) as Dictionary
		if not (sp.get("gh_spec", null) is Dictionary):
			continue
		var row: Array = [str((it as Dictionary).get("id", ""))]
		var keys: Array = []
		for k in sp.keys():
			if str(k).begins_with("gh_") and str(k) != "gh_spec":
				keys.append(str(k))
		keys.sort()
		for k in keys:
			row.append("%s=%s" % [k, _fmt(sp[k])])
		parts.append(row)
	var st_v: Variant = flow.get("_gh_state")
	if st_v is Dictionary:
		var st: Dictionary = st_v
		var ids: Array = st.keys()
		ids.sort()
		for cid in ids:
			var s: Dictionary = st[cid]
			var ks: Array = s.keys()
			ks.sort()
			var row2: Array = ["state", str(cid)]
			for k in ks:
				row2.append("%s=%s" % [str(k), _fmt(s[k])])
			parts.append(row2)
	return {"hash": JSON.stringify(parts).sha256_text().substr(0, 16), "n": parts.size()}


func _fmt(v: Variant) -> String:
	if v is float:
		return "%.4f" % float(v)
	return str(v)
