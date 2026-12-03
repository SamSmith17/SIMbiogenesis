extends RefCounted

## What a world save costs, piece by piece (F-041 P5: a checkpoint saves the
## world before it copies it). Sandbox only, read-only past the save itself:
##   tools\harness.ps1 -World walton -RunScript res://tools/diag/checkpoint_save_cost_probe.gd


func _ms(t0: int) -> float:
	return float(Time.get_ticks_usec() - t0) / 1000.0


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	main.set("time_scale", 0.0)
	for i in 30:
		await tree.process_frame
	for round in 3:
		for n in tree.get_nodes_in_group(WorldSession.PERSIST_GROUP):
			var t0 := Time.get_ticks_usec()
			n.call("flush_world_state")
			print("savecost: flush %s %.1f ms" % [n.name, _ms(t0)])
		var t1 := Time.get_ticks_usec()
		PlacedLightService.save(main)
		print("savecost: lights %.1f ms" % _ms(t1))
		var t2 := Time.get_ticks_usec()
		var snap: Dictionary = main.call("build_save_snapshot")
		print("savecost: main.build_save_snapshot %.1f ms (%d keys)" % [_ms(t2), snap.size()])
		for k in snap:
			var tk := Time.get_ticks_usec()
			var _s := JSON.stringify(snap[k])
			print("savecost:   key %s %.1f ms to stringify" % [k, _ms(tk)])
		var t3 := Time.get_ticks_usec()
		var full := WorldSession.build_snapshot(main)
		print("savecost: WorldSession.build_snapshot %.1f ms" % _ms(t3))
		var t4 := Time.get_ticks_usec()
		var sm := WorldSession.summary(main)
		print("savecost: summary %.1f ms" % _ms(t4))
		var t5 := Time.get_ticks_usec()
		WorldStore.record_save(WorldSession.active_id(), full, sm)
		print("savecost: record_save %.1f ms" % _ms(t5))
		for i in 10:
			await tree.process_frame
	return {"ok": true}
