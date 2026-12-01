extends RefCounted

## Closed Loop Ten (w6af22bac295d), 2026-11-28: the site deploy is stuck.
## 48 props carry construction state with no crew project behind them, 65
## props (the Fire Circle among them) are still packed, and every person
## waits on a Fire Circle, idles, then walks out. Two events from years
## before the clock (an ARRIVE and a DEPLOY) never fired and never will.
##
## The same three things the Deploy chip's menu does, in order:
##   1. "Fix stuck builds" (SiteDeployDirector.fix_stuck),
##   2. "Deploy everything now, no crew" (apply_instant("deploy")),
##   3. remove unfired events more than a day before the clock.
## A packup far in the future is left alone.
##
## Dry run (sandbox):
##   tools\harness.ps1 -World closedloop -RunScript res://tools/fixes/closed_loop_deploy_heal.gd -Timeout 1500
##   With DH_VERIFY=1 it then lives a day at 600x and prints the roster.
## Keep it: add -Persist (backs up the world first).

func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await tree.create_timer(3.0).timeout
	var gv := ServiceLocator.graph()
	var sd: Object = gv.call("site_deploy") if gv != null and gv.has_method("site_deploy") else null
	if sd == null:
		print("deploy-heal FAIL: no deploy director")
		return {"ok": false}
	var now := float(main.call("get_absolute_hours"))
	var stuck0 := int(sd.call("stuck_count"))
	var healed := int(sd.call("fix_stuck"))
	print("deploy-heal: %d stuck before, %d healed, %d stuck after" % [stuck0, healed, int(sd.call("stuck_count"))])
	var packed0 := _count_packed(main)
	var deployed := int(sd.call("apply_instant", "deploy"))
	await tree.create_timer(1.0).timeout
	print("deploy-heal: %d packed before, apply_instant(deploy) -> %d, %d packed after" % [packed0, deployed, _count_packed(main)])
	var removed := 0
	for ev in (sd.call("events") as Array).duplicate():
		var e := ev as Dictionary
		var id := str(e.get("id", ""))
		if not bool(sd.call("is_fired", id)) and float(e.get("at_h", 0.0)) < now - 24.0:
			if bool(sd.call("remove_event", id)):
				removed += 1
				print("deploy-heal: removed dead event %s %s (%.0f h before the clock)" % [id, e.get("action"), now - float(e.get("at_h", 0.0))])
	print("deploy-heal: %d dead events removed; status %s" % [removed, str(sd.call("status"))])
	var b := ScheduleSources.bridge()
	if b != null:
		for h in b.pop_driven_item_ids():
			for a in (b.roster_for(h) as Array).slice(0, 4):
				print("deploy-heal:   %s %s" % [a.display_name, a.status_line()])
	if OS.get_environment("DH_VERIFY") == "1" and b != null:
		main.set("time_scale", 600.0 / 3600.0)
		var h0 := float(main.call("get_absolute_hours"))
		var next := 2.0
		while float(main.call("get_absolute_hours")) - h0 < 26.0:
			await tree.create_timer(1.0).timeout
			var lived := float(main.call("get_absolute_hours")) - h0
			if lived >= next:
				next += 2.0
				var line := "deploy-heal verify +%.0f h (%.1f):" % [lived, float(main.get("day_time"))]
				for h in b.pop_driven_item_ids():
					line += " roster %d" % (b.roster_for(h) as Array).size()
				print(line)
		main.set("time_scale", 0.0)
		var tu: Dictionary = b.time_use_summary(7, "")
		print("deploy-heal verify time use partial=%s mean=%s" % [tu.get("partial"), str(tu.get("mean"))])
	return {"ok": true, "healed": healed, "deployed": deployed, "removed": removed}


func _count_packed(main: Node) -> int:
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var n := 0
	if loader != null:
		for r in loader.call("placed_prop_records"):
			if bool((r as Dictionary).get("packed", false)):
				n += 1
	return n
