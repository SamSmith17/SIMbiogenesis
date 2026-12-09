extends RefCounted

## A flood over a REAL world (sandbox; F-048 slice 9).
##   tools\harness.ps1 -World walton   -RunScript res://tools/checks/flood_check.gd -Label flood_walton -Timeout 900
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/flood_check.gd -Label flood -Timeout 900
## Extreme weather is switched on IN MEMORY, the clock held on an August 2024 afternoon, and a river flood
## (the panel's defaults, started so that its top is at noon) is added through the Storms panel's Flood block. Prints the land and solve
## seconds, the worst frame while they build, the area and the deepest water. Asserts: the surface node
## exists and its drawn level equals FloodStage.level_at; the biggest river segment rises; people's wet
## test is true in the flood and false on high ground; the hazard where the site is wet (or the words
## say it stays dry); scrubbing back gives the same hazard; Show map; removal gives the day back. Shots
## under screenshots\flood\ from above over the widest deep water near the site (from the map) before, at the peak and after, one oblique low, and the map.

const CLAIM := "flood_check"
const OUT := "user://screenshots/flood"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("flood-check %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for i in n:
		await tree.process_frame


func _layers() -> Array:
	var out: Array = []
	for n in (Engine.get_main_loop() as SceneTree).root.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			out.append(n)
	return out


func _go(main: Node, h: float, wait_s: float = 1.0) -> void:
	main.call("set_absolute_hours", h)
	await main.get_tree().create_timer(wait_s).timeout
	await _frames(main.get_tree(), 4)


func _shoot(main: Node, vp: Viewport, eye: Vector3, target: Vector3, up: Vector3, file: String) -> void:
	var pc := vp.get_camera_3d()
	var cam := Camera3D.new()
	cam.far = maxf(pc.far if pc != null else 4000.0, 6000.0)
	cam.fov = 70.0
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	cam.global_position = eye
	cam.look_at(target, up)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var hidden := _layers()
	for cl in hidden:
		(cl as CanvasLayer).visible = false
	await _frames(main.get_tree(), 20)
	var path := "%s/%s.png" % [OUT, file]
	vp.get_texture().get_image().save_png(path)
	print("flood-check shot: %s" % ProjectSettings.globalize_path(path))
	for cl in hidden:
		if is_instance_valid(cl):
			(cl as CanvasLayer).visible = true
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var xw := main.get_node("/root/ExtremeWeather")
	var gr := main.get_node("/root/GameplayRules")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var was: bool = gr.get("extreme_weather_enabled")
	var kept: Array = xw.call("floods")
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var vp := main.get_viewport()
	var taa0 := vp.use_taa
	vp.use_taa = false
	main.set("time_scale", 0.0)
	main.set("year", 2024)
	main.set("month", 8)
	main.set("day", 14)
	main.set("day_time", 13.0)
	await tree.create_timer(3.0).timeout
	var noon := float(main.call("get_absolute_hours"))
	gr.set("extreme_weather_enabled", true)
	xw.call("set_floods", [])
	await tree.create_timer(1.0).timeout
	var site := SiteCentre.xz(main)
	var probe_h := noon + 3.0
	var day_state: Dictionary = xw.call("resolve_at", probe_h)
	_ok(FloodRuntime.find(main) == null or (FloodRuntime.find(main) as FloodRuntime).ids().is_empty(), "no flood to start with")

	var panel := (load("res://scenes/ui/storm_panel.gd") as GDScript).new() as Control
	var ui := CanvasLayer.new()
	main.add_child(ui)
	ui.add_child(panel)
	await _frames(tree, 3)
	var fp: Node = panel.find_child("FloodPanel", true, false)
	_ok(fp != null, "the Storms panel has a Flood block")
	if fp == null:
		return {"ok": false, "fails": _fails}
	for nm in ["fl_kind", "fl_rise", "fl_hours", "fl_rain", "fl_rain_h", "fl_soak", "fl_in", "fl_summary", "fl_add", "fl_add_watch", "fl_list"]:
		_ok(fp.find_child(nm, true, false) != null, "control " + nm)
	print("flood-check: %s" % str(fp.call("summary_text")))
	# The default flood is at its top 14.4 to 21.6 h after it starts.
	main.set("day_time", 16.0)
	await _frames(tree, 3)
	(fp.find_child("fl_add", true, false) as Button).pressed.emit()
	await _frames(tree, 3)
	var ids: Array = fp.call("flood_ids")
	_ok(ids.size() == 1, "Add made one flood")
	var id := str(ids[0]) if not ids.is_empty() else ""
	var ev: Dictionary = (xw.call("floods") as Array)[0] if not ids.is_empty() else {}
	var rt := FloodRuntime.find(main)
	_ok(rt != null, "the runtime is a Main child")
	if rt == null or ev.is_empty():
		return {"ok": false, "fails": _fails}
	var t0 := Time.get_ticks_msec()
	var worst := 0
	var worst_in := ""
	var last := Time.get_ticks_msec()
	var st: Dictionary = rt.state(id)
	while str(st["status"]) not in ["ready", "no_streams"] and Time.get_ticks_msec() - t0 < 120000:
		await tree.process_frame
		var now := Time.get_ticks_msec()
		if now - last > worst:
			worst = now - last
			worst_in = str(st["status"])
		last = now
		st = rt.state(id)
	print("flood-check: status %s, land %.2f s, solve %.2f s, worst frame while building %d ms, %d segments, river mapped %s" % [
		str(st["status"]), float(st.get("land_s", 0.0)), float(st.get("solve_s", 0.0)), worst, int(st.get("segments", 0)), str(st.get("river_mapped", false))])
	print("flood-check: worst frame in '%s'; main thread: hand-over %.1f ms, surface %.1f ms" % [worst_in, rt.prep_ms, rt.surf_ms])
	if str(st["status"]) == "no_streams":
		_ok(true, "this world has no streams the grid finds: nothing to flood")
		return {"ok": _fails.is_empty(), "fails": _fails}
	_ok(str(st["status"]) == "ready", "the flood map is worked out")
	var map := rt.map_of(id)
	if map.is_empty():
		return {"ok": false, "fails": _fails}
	var start_h := FloodEvent.start_h(ev)
	var land: Dictionary = map["land"]
	var sm := FloodStage.summary(map)
	print("flood-check: %s" % FloodPlan.words(ev, map))
	print("flood-check: area %.1f ha, deepest %.2f m, site first %.1f peak %.1f" % [float(sm["area_ha"]), float(sm["peak_depth"]),
		float(sm["first_h"]) - start_h, float(sm["peak_h"]) - start_h])
	_ok(float(sm["area_ha"]) > 0.0, "some ground goes under water")

	var big := 0
	var best := 0.0
	for s in int(land["ns"]):
		var a: float = (land["s_acc"] as PackedFloat32Array)[s]
		if a > best:
			best = a
			big = s
	var top_h := start_h + float(ev["rise_h"]) + 1.0
	_ok(FloodStage.seg_stage(map, big, top_h) > FloodStage.seg_stage(map, big, start_h - 1.0) + 0.3, "the biggest river segment rises")

	# The deepest flooded ground, from the map (not the site).
	var peak: PackedFloat32Array = map["peak"]
	var n: int = land["n"]
	var cell: float = land["cell"]
	var half: float = land["half"]
	var bi := 0
	var bs := -1.0
	var rr := int(60.0 / cell)
	for r in range(rr, n - rr, 4):
		for c in range(rr, n - rr, 4):
			if peak[r * n + c] < 0.3:
				continue
			var sum := 0.0
			for dr in range(-rr, rr + 1, 3):
				for dc in range(-rr, rr + 1, 3):
					sum += minf(peak[(r + dr) * n + c + dc], 1.5)
			var d := Vector2(-half + float(c) * cell, -half + float(r) * cell).distance_to(site)
			var score := sum / (1.0 + d / 1500.0)
			if score > bs:
				bs = score
				bi = r * n + c
	var deep := Vector2(-half + float(bi % n) * cell, -half + float(bi / n) * cell)
	print("flood-check: the widest water at %.0f, %.0f (%.2f m), %.0f m from the site" % [deep.x, deep.y, peak[bi], deep.distance_to(site)])

	await _go(main, top_h, 1.0)
	var sf := rt.surface_of(id)
	_ok(sf != null and sf.chunk_count() > 0, "the surface node exists with chunks")
	if sf != null:
		var gl := sf.drawn_level_at(deep.x, deep.y)
		var cl := FloodStage.level_at(map, deep.x, deep.y, top_h)
		_ok(is_finite(gl) and absf(gl - cl) < 0.05, "its drawn level equals level_at (%.2f, %.2f)" % [gl, cl])
		_ok(sf.visible, "it is shown while the flood is on")

	var hand: PackedFloat32Array = land["hand"]
	var dry_pt := Vector2(site.x + 3000.0, site.y)
	var hi := 0.0
	for i in n * n:
		if hand[i] > hi:
			hi = hand[i]
			dry_pt = Vector2(-half + float(i % n) * cell, -half + float(i / n) * cell)
	_ok(rt.wet_now(deep.x, deep.y) and not rt.wet_now(dry_pt.x, dry_pt.y), "people stop in the flood water and not on high ground")

	var hz_h := float(sm["peak_h"]) if is_finite(float(sm["peak_h"])) else top_h
	if not bool(sm["dry"]):
		await _go(main, hz_h)
		var hz: Dictionary = xw.call("resolve_at", hz_h)
		_ok(str(hz.get("id", "")) == "flooding", "the site is wet at the peak: flooding (%s)" % str(hz.get("id", "")))
	else:
		_ok(FloodPlan.words(ev, map).contains("stays dry"), "the site stays dry and the words say so")

	var marks := [start_h + 1.0, start_h + 10.0, start_h + 30.0]
	var fwd: Array = []
	for h: float in marks:
		fwd.append(hash(xw.call("resolve_at", h)))
	var bwd: Array = []
	for h: float in [marks[2], marks[1], marks[0]]:
		bwd.append(hash(xw.call("resolve_at", h)))
	bwd.reverse()
	_ok(fwd == bwd, "scrubbing back gives the same hazard")

	fp.call("toggle_map", id, true)
	_ok(FloodOverlay.find(main) != null and str(fp.call("map_shown")) == id, "Show map puts the overlay up")
	var base_y := (land["ground"] as PackedFloat32Array)[bi]
	var topv := Vector3(deep.x, base_y + 650.0, deep.y)
	FloodOverlay.hide_for(main)
	var after_h := minf(float(sm["gone_h"]), FloodEvent.end_h(ev)) + 2.0
	for sh: Array in [[start_h - 1.0, "flood_a_before"], [top_h, "flood_b_peak"], [after_h, "flood_c_after"]]:
		await _go(main, float(sh[0]), 1.5)
		await _shoot(main, vp, topv, Vector3(deep.x, base_y, deep.y), Vector3(0.0, 0.0, -1.0), str(sh[1]))
	await _go(main, top_h, 1.5)
	await _shoot(main, vp, Vector3(deep.x - 90.0, base_y + 22.0, deep.y - 90.0), Vector3(deep.x, base_y, deep.y), Vector3.UP, "flood_d_oblique")
	fp.call("toggle_map", id, true)
	await _go(main, top_h, 1.0)
	await _shoot(main, vp, topv, Vector3(deep.x, base_y, deep.y), Vector3(0.0, 0.0, -1.0), "flood_e_map")

	fp.call("remove", id)
	await _frames(tree, 3)
	await tree.create_timer(1.0).timeout
	_ok(FloodOverlay.find(main) == null and (xw.call("floods") as Array).is_empty(), "removing it takes the overlay down and empties the list")
	await _go(main, probe_h)
	_ok(hash(xw.call("resolve_at", probe_h)) == hash(day_state), "with it gone the hazard is the day's own again")

	ui.queue_free()
	xw.call("set_floods", kept)
	gr.set("extreme_weather_enabled", was)
	RenderStylePrefs.set_style(style0)
	vp.use_taa = taa0
	print("flood-check done: %s" % ("all PASS" if _fails.is_empty() else "%d FAILURE(S)" % _fails.size()))
	return {"ok": _fails.is_empty(), "fails": _fails}
