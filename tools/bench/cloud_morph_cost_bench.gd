extends RefCounted

## What a sky of three layers costs on the GPU (sandbox, read-only), held still and with every
## layer between two types at once (the second type is drawn only while it lasts):
##   tools\harness.ps1 -World walton -RunScript res://tools/bench/cloud_morph_cost_bench.gd -Timeout 900 -UserArgs @("--window-size=1920x1080")
##   "--cloud-baseline-shader=res://..." adds another sky shader (an older one with its own copy
##   of the includes), drawn with the same deck.
## 60 degrees up, cloud detail 2. Six alternations. Prints `morphbench` lines.

const CLAIM := "cloud_morph_bench"


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	for _i in 240:
		await tree.process_frame
	var mat := main.call("_sky_material") as ShaderMaterial
	var drv: Node = main.get_node_or_null("CloudSky")
	if mat == null or drv == null:
		return {"ok": false, "why": "no sky"}
	var ship := mat.shader
	var old: Shader = null
	for a in OS.get_cmdline_user_args():
		if str(a).begins_with("--cloud-baseline-shader="):
			old = load(str(a).trim_prefix("--cloud-baseline-shader=")) as Shader
	var vp := main.get_viewport()
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	var ts0 := float(main.get("time_scale"))
	var h0 := float(main.call("get_absolute_hours"))
	main.set("time_scale", 0.0)
	main.call("set_absolute_hours", floorf(h0 / 24.0) * 24.0 + 13.0)
	var det0 := int(main.get("cloud_detail"))
	var follow0 := bool(main.get("cloud_detail_follows_preset"))
	main.call("set_cloud_detail", 2)
	var pc := vp.get_camera_3d()
	var cam := Camera3D.new()
	cam.fov = 75.0
	cam.environment = pc.environment
	cam.attributes = pc.attributes
	cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	cam.global_position = pc.global_position
	cam.look_at(cam.global_position + Vector3(0.5, 0.866, 0.02) * 100.0, Vector3.UP)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id()})
	var G := CloudDeck.Genus
	var O := CloudDeck.Org
	var still := {"layers": [_l(G.SC, 900.0, 0.5, O.SHEET), _l(G.AC, 4200.0, 0.4, O.CELLS), _l(G.CI, 9000.0, 0.4, O.STREAKS)],
		"cells": [], "source": "forced", "inferred": false, "total_cover": 0.82}
	var moving := still.duplicate(true)
	for k in 3:
		(moving["layers"][k] as Dictionary).merge({"genus_b": [G.CU, G.AS, G.CS][k], "org_b": [O.CELLS, O.SHEET, O.SHEET][k], "morph": 0.5, "towers": 0.0})
	var rows := {}
	for rep in 6:
		for key in ["old", "still", "morph"]:
			if key == "old" and old == null:
				continue
			mat.shader = old if key == "old" else ship
			drv.call("force_deck", moving if key == "morph" else still)
			await tree.create_timer(1.0).timeout
			var v: Array = []
			var t := Time.get_ticks_msec()
			while Time.get_ticks_msec() - t < 2500:
				await tree.process_frame
				v.append(RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()))
			v.sort()
			rows.get_or_add(key, []).append(float(v[v.size() / 2]))
	mat.shader = ship
	drv.call("clear_forced")
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()
	main.call("set_absolute_hours", h0)
	main.set("time_scale", ts0)
	main.call("set_cloud_detail", det0)
	if follow0:
		main.call("set_cloud_detail_follows_preset", true)
	for key in rows:
		var r: Array = rows[key]
		var s := 0.0
		for x in r:
			s += float(x)
		print("morphbench %-6s GPU %.2f ms (%s)" % [key, s / r.size(), ", ".join(r.map(func(x): return "%.2f" % x))])
	return {"ok": true}


func _l(genus: int, base: float, cover: float, org: int) -> Dictionary:
	return {"genus": genus, "base_m": base, "top_m": base + 600.0, "cover": cover, "org": org, "seed": 1}
