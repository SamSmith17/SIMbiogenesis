extends RefCounted

## Which frames stall in the first ALF_SECONDS (60) after a world has loaded,
## and what they spent (the water network's drainage, late OSM data, the veg
## scatter and the nav bake all land then). Read-only.
## tools\harness.ps1 -World <w> -RunScript res://tools/diag/after_load_frames_probe.gd

func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var pm := tree.root.get_node_or_null("PerfMonitor")
	if pm != null:
		pm.call("set_enabled", true)
	var span_s := 60.0
	if OS.has_environment("ALF_SECONDS"):
		span_s = float(OS.get_environment("ALF_SECONDS"))
	var t0 := Time.get_ticks_usec()
	var last := t0
	var over := 0
	var worst := 0.0
	while float(last - t0) / 1e6 < span_s:
		await tree.process_frame
		var now := Time.get_ticks_usec()
		var ms := float(now - last) / 1000.0
		last = now
		worst = maxf(worst, ms)
		if ms < 150.0:
			continue
		over += 1
		# PerfMonitor closes a frame in its own _process: look one frame on.
		await tree.process_frame
		last = Time.get_ticks_usec()
		var parts := PackedStringArray()
		var lf: Dictionary = pm.get("last_frame") if pm != null and "last_frame" in pm else {}
		var keys := lf.keys()
		keys.sort_custom(func(a, b): return float(lf[a]) > float(lf[b]))
		for k in keys.slice(0, 8):
			parts.append("%s %.0f" % [k, float(lf[k])])
		print("afterload: +%.1f s frame %.0f ms = %s" % [float(now - t0) / 1e6, ms, ", ".join(parts)])
	print("afterload PASS: %d frames over 150 ms in %.0f s, worst %.0f ms" % [over, span_s, worst])
	return {"ok": true, "worst_ms": worst}
