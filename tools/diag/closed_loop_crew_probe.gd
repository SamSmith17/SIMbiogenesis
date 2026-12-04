extends RefCounted

## Why does the crew start no kit on Closed Loop Ten? (sandbox, read-only):
##   $env:SYSDESIGN = "bombay_ten_v12"
##   tools\harness.ps1 -World w6af22bac295d -RunScript res://tools/diag/closed_loop_crew_probe.gd -Label clcrew -Timeout 1500
## Builds the world with the tool, runs the clock past the deploy event and
## prints what the deploy director sees every few sim-hours: each crew's
## roster, board room (free chores / projects), the queue's verdict and the
## board's chores by kind.

const World := preload("res://tools/fixes/closed_loop_world.gd")


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var w := World.new()
	var built: Dictionary = await w.run(main, harness)
	if not bool(built.get("ok", false)):
		print("clcrew: build failed")
		return {"ok": false}
	var sgv: Node = ServiceLocator.graph()
	var sd: Object = sgv.call("site_deploy")
	var bridge: Object = sgv.call("npc_population_bridge")
	var t0 := float(built["t0"])
	var deploy_h := float(built["deploy_h"])
	print("clcrew: t0 %.2f deploy +%.2f" % [t0, deploy_h - t0])
	main.set("time_scale", 300.0 / 3600.0)
	var next_print := -1.0
	for i in 4000:
		await tree.process_frame
		var now := float(main.call("get_absolute_hours"))
		if now - t0 > 8.0:
			break
		if now < next_print:
			continue
		next_print = now + 0.75
		var crews: Array = bridge.call("crew_summary")
		var line := ""
		for c in crews:
			var cd: Dictionary = c
			var iid := str(cd["iid"])
			var board: Object = bridge.call("chore_board_for", iid)
			var kinds := {}
			if board != null:
				for ch in (board.get("chores") as Array):
					var chd: Dictionary = ch
					var k := str(chd.get("chore_key", "")).get_slice("|", 0)
					if k.is_empty():
						k = "standing" if str(chd.get("repeat", "")) != "once" else "once"
					kinds[k] = int(kinds.get(k, 0)) + 1
			line += " %s roster %d board %s free_chores %d free_projects %d all_hands %s kinds %s;" % [
				iid, int(cd["roster"]), str(cd["board"]), int(cd["free_chores"]), int(cd["free_projects"]),
				str(cd["all_hands"]), str(kinds)]
		var st: Dictionary = sd.call("status")
		print("clcrew: +%.2f h status %s |%s" % [now - t0, str(st.get("line", "")), line])
		var view: Array = sd.call("queue_view")
		if not view.is_empty():
			print("clcrew:   queue %d, first %s" % [view.size(), str(view[0])])
	return {"ok": true}
