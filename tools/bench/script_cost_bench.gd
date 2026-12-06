extends RefCounted

## Sandbox: what each script costs every frame. Every node with _process or
## _physics_process on is called once more by hand, timed and added up by script,
## over SCB_FRAMES (default 40) frames. A tiny delta is passed, so work a
## script does a few times a second shows up only when it happens to fall due:
## this names the steady cost, frame_spike_bench the peaks.
##   tools\harness.ps1 -World <w> -RunScript res://tools/bench/script_cost_bench.gd -Timeout 600

func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var sgv: Node = ServiceLocator.graph()
	if sgv != null and bool(sgv.get("visible")):
		sgv.call("close_graph_view")
	main.set("time_scale", 1.0 / 3600.0)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 25000:
		await tree.process_frame
	var frames := int(OS.get_environment("SCB_FRAMES")) if OS.has_environment("SCB_FRAMES") else 40
	var cost := {}
	for f in frames:
		await tree.process_frame
		for n in _all(tree.root):
			if not is_instance_valid(n) or not (n as Node).can_process():
				continue
			var sc := (n as Node).get_script() as Script
			if sc == null:
				continue
			for pair in [["_process", (n as Node).is_processing(), "P"], ["_physics_process", (n as Node).is_physics_processing(), "X"]]:
				if not pair[1] or not n.has_method(pair[0]):
					continue
				var a := Time.get_ticks_usec()
				n.call(pair[0], 0.00001)
				var us := Time.get_ticks_usec() - a
				var k: String = pair[2] + " " + (sc.resource_path if not sc.resource_path.is_empty() else str(n.name))
				var c: Array = cost.get(k, [0, 0, 0])
				cost[k] = [c[0] + us, c[1] + 1, maxi(c[2], us)]
	var rows: Array = []
	var total := 0.0
	for k in cost:
		var ms := float(cost[k][0]) / 1000.0 / frames
		total += ms
		rows.append([ms, k, float(cost[k][1]) / frames, float(cost[k][2]) / 1000.0])
	rows.sort_custom(func(a, b): return a[0] > b[0])
	print("scripts: %.2f ms a frame in all (P = _process, X = one physics step)" % total)
	for i in mini(rows.size(), 35):
		print("scripts: %7.3f ms  x%-5.0f worst call %6.2f ms  %s" % [rows[i][0], rows[i][2], rows[i][3], rows[i][1]])
	return {"pass": true}


func _all(root: Node) -> Array:
	var out: Array = [root]
	var i := 0
	while i < out.size():
		out.append_array((out[i] as Node).get_children())
		i += 1
	return out
