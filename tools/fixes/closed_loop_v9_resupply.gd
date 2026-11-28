extends RefCounted

## "Bombay Beach - Closed Loop Ten v9 (AI design)" (w6af5939e69dd), 2026-11-28.
## Two things keep its camp from living:
##   1. the site deploy is stuck: props mid-build with no crew project
##      behind them, the rest (the Fire Circle among them) still packed, and
##      events years before the clock that never fired;
##   2. it has run out: the drinking-water and food stores are empty and the
##      grey / black water tanks full.
## This runs the Deploy chip's own "Fix stuck builds" and "Deploy everything
## now, no crew", removes unfired events more than a day before the clock,
## then restocks: drinking water and food under 30 % to 80 % / 60 %, and
## grey / black / brown water and urine over 80 % down to 20 % (hauled off).
## Each tank's timeline is set with its specs, or the flow engine undoes it.
##
## Always name the world by id (the alias `closedloop` is Closed Loop Ten):
## Dry run (sandbox): add DH_VERIFY=1 to live a day at 600x and print the roster
##   tools\harness.ps1 -World w6af5939e69dd -RunScript res://tools/fixes/closed_loop_v9_resupply.gd -Timeout 1800
## Keep it: add -Persist (backs up the world first).

const FILL_TO := {"water": 0.8, "food": 0.6, "packaged_food": 0.6, "meals": 0.6}
const DRAIN := ["greywater", "blackwater", "brownwater", "urine"]


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await tree.create_timer(3.0).timeout
	var gv := ServiceLocator.graph()
	var sd: Object = gv.call("site_deploy") if gv != null and gv.has_method("site_deploy") else null
	if sd == null:
		print("v9-fix FAIL: no deploy director")
		return {"ok": false}
	var now := float(main.call("get_absolute_hours"))
	# --- 1. the deploy ---
	var healed := int(sd.call("fix_stuck"))
	print("v9-fix: %d stuck builds healed (%d left)" % [healed, int(sd.call("stuck_count"))])
	var packed0 := _count_packed(main)
	print("v9-fix: %d packed; unpacking one at a time…" % packed0)
	# One at a time with a frame between: "Deploy everything now" in one
	# batch crashed natively (intermittently) on this world; a crash here
	# names the prop it happened on. Stowed crates are left to apply_instant.
	var loader: Node = main.find_child("TerrainLoader", true, false)
	for r in (loader.call("placed_prop_records") as Array).duplicate():
		var rec := r as Dictionary
		if not bool(rec.get("packed", false)) or not str(rec.get("stowed_in", "")).is_empty():
			continue
		print("v9-fix:   unpack %s (%s)" % [str(rec.get("id", "")), str(rec.get("model_id", ""))])
		loader.call("set_prop_packed", str(rec.get("id", "")), false)
		await tree.process_frame
		await tree.process_frame
	print("v9-fix: %d packed after the loop; deploy for the rest…" % _count_packed(main))
	var deployed := int(sd.call("apply_instant", "deploy"))
	await tree.create_timer(1.0).timeout
	print("v9-fix: apply_instant(deploy) -> %d, %d packed after" % [deployed, _count_packed(main)])
	var removed := 0
	for ev in (sd.call("events") as Array).duplicate():
		var e := ev as Dictionary
		var id := str(e.get("id", ""))
		if not bool(sd.call("is_fired", id)) and float(e.get("at_h", 0.0)) < now - 24.0:
			if bool(sd.call("remove_event", id)):
				removed += 1
				print("v9-fix: removed dead event %s %s" % [id, e.get("action")])
	# --- 2. restock ---
	var model: Object = gv.get("model")
	var rf: Object = gv.call("resource_flow") if gv.has_method("resource_flow") else gv.get("_resource_flow")
	var restocked := 0
	for it in model.get("items"):
		var item := it as Dictionary
		if str(item.get("type", "")) != "resource":
			continue
		var sp: Dictionary = item.get("specs", {})
		var kind := str(sp.get("resource_kind", ""))
		var role := str(sp.get("role", ""))
		if role == "pond_storage" or bool(sp.get("unlimited_capacity", false)):
			continue
		var iid := str(item.get("id", ""))
		var tl: Object = rf.call("get_timeline", iid) if rf != null else null
		var lvl := float(tl.call("level_at", now)) if tl != null else float(sp.get("level", 0.0))
		var want := -1.0
		if FILL_TO.has(kind) and lvl < 0.3:
			want = float(FILL_TO[kind])
		elif kind in DRAIN and lvl > 0.8:
			want = 0.2
		if want < 0.0:
			continue
		var ns := sp.duplicate()
		ns["level"] = want
		model.call("update_item", iid, {"specs": ns})
		if tl != null:
			tl.call("set_current_level", now, want)
		restocked += 1
		print("v9-fix: %s (%s) %.0f %% -> %.0f %%" % [str(sp.get("name", iid)), kind, lvl * 100.0, want * 100.0])
	print("v9-fix: %d stores restocked" % restocked)
	var b := ScheduleSources.bridge()
	if b != null:
		for h in b.pop_driven_item_ids():
			for a in (b.roster_for(h) as Array).slice(0, 4):
				print("v9-fix:   %s %s" % [a.display_name, a.status_line()])
	if OS.get_environment("DH_VERIFY") == "1" and b != null:
		main.set("time_scale", 600.0 / 3600.0)
		var h0 := float(main.call("get_absolute_hours"))
		var next := 4.0
		while float(main.call("get_absolute_hours")) - h0 < 26.0:
			await tree.create_timer(1.0).timeout
			var lived := float(main.call("get_absolute_hours")) - h0
			if lived >= next:
				next += 4.0
				var line := "v9-fix verify +%.0f h (%.1f):" % [lived, float(main.get("day_time"))]
				for h in b.pop_driven_item_ids():
					line += " roster %d" % (b.roster_for(h) as Array).size()
				print(line)
		main.set("time_scale", 0.0)
	return {"ok": true, "healed": healed, "deployed": deployed, "removed": removed, "restocked": restocked}


func _count_packed(main: Node) -> int:
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var n := 0
	if loader != null:
		for r in loader.call("placed_prop_records"):
			if bool((r as Dictionary).get("packed", false)):
				n += 1
	return n
