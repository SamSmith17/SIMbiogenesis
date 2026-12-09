extends RefCounted

## A wildfire over a REAL world (sandbox; F-048 slice 8a). WRITTEN, not yet run:
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/wildfire_check.gd -Label wildfire -Timeout 900
##   tools\harness.ps1 -World walton   -RunScript res://tools/checks/wildfire_check.gd -Label wildfire_walton -Timeout 900
## Extreme weather is switched on IN MEMORY, the clock held on an August 2024 afternoon, and a red-flag
## fire (the panel's own defaults: 2000 m upwind) is added through the Storms panel's Wildfire block
## (its Add button's `pressed`, then the API). Prints the land and solve seconds, the worst frame while
## they are built, and the share of each fuel. Asserts: a map arrives; the fire's smoke raises
## wildfire_smoke when the plume is here, take_cover when the front is within 1500 m; scrubbing back
## gives the same hazard; removing it gives the day's numbers back; the overlay comes up and follows the
## clock. Shots under screenshots\wildfire\: from 900 m up over the site at 0.5 h, half way, the arrival
## and 6 h after (the overlay on), and one oblique at the arrival.

const CLAIM := "wildfire_check"
const OUT := "user://screenshots/wildfire"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("wildfire-check %s: %s" % ["PASS" if cond else "FAIL", what])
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
	print("wildfire-check shot: %s" % ProjectSettings.globalize_path(path))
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
	var kept: Array = xw.call("wildfires")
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
	xw.call("set_wildfires", [])
	await tree.create_timer(1.0).timeout
	var site := SiteCentre.xz(main)

	# The day as it is, to compare with after the fire is gone.
	var probe_h := noon + 3.0
	var day_state: Dictionary = xw.call("resolve_at", probe_h)
	_ok(WildfireRuntime.find(main) == null or (WildfireRuntime.find(main) as WildfireRuntime).ids().is_empty(), "no fire to start with")

	# The panel's Wildfire block.
	var panel := (load("res://scenes/ui/storm_panel.gd") as GDScript).new() as Control
	var ui := CanvasLayer.new()
	main.add_child(ui)
	ui.add_child(panel)
	await _frames(tree, 3)
	var wf: Node = panel.find_child("WildfirePanel", true, false)
	_ok(wf != null, "the Storms panel has a Wildfire block")
	if wf == null:
		return {"ok": false, "fails": _fails}
	var add_btn := wf.find_child("wf_add", true, false) as Button
	_ok(add_btn != null and wf.find_child("wf_dist", true, false) != null and wf.find_child("wf_list", true, false) != null,
		"it has its named controls")
	print("wildfire-check: %s" % str(wf.call("summary_text")))
	add_btn.pressed.emit()
	await _frames(tree, 3)
	var ids: Array = wf.call("fire_ids")
	_ok(ids.size() == 1, "Add made one fire")
	var id := str(ids[0]) if not ids.is_empty() else ""
	var ev: Dictionary = (xw.call("wildfires") as Array)[0] if not ids.is_empty() else {}
	var rt := WildfireRuntime.find(main)
	_ok(rt != null, "the runtime is a Main child")
	if rt == null or ev.is_empty():
		return {"ok": false, "fails": _fails}
	var ign_h := WildfireEvent.start_h(ev)

	# Building it: the land in slices, then the solve on a worker. The worst frame is the cost.
	var t0 := Time.get_ticks_msec()
	var worst := 0
	var last := Time.get_ticks_msec()
	var st: Dictionary = rt.state(id)
	while str(st["status"]) != "ready" and Time.get_ticks_msec() - t0 < 120000:
		await tree.process_frame
		var now := Time.get_ticks_msec()
		worst = maxi(worst, now - last)
		last = now
		st = rt.state(id)
	_ok(str(st["status"]) == "ready", "the arrival map is worked out")
	print("wildfire-check: land %.2f s, solve %.2f s, worst frame while building %d ms" % [
		float(st.get("land_s", 0.0)), float(st.get("solve_s", 0.0)), worst])
	var map := rt.map_of(id)
	if map.is_empty():
		return {"ok": false, "fails": _fails}
	var fuel: PackedByteArray = map["fuel"]
	var cnt := [0, 0, 0, 0, 0]
	for v in fuel:
		cnt[int(v)] += 1
	var tot := float(fuel.size())
	print("wildfire-check: fuels none %.0f %%, grass %.0f %%, shrub %.0f %%, broadleaf %.0f %%, conifer %.0f %%" % [
		100.0 * cnt[0] / tot, 100.0 * cnt[1] / tot, 100.0 * cnt[2] / tot, 100.0 * cnt[3] / tot, 100.0 * cnt[4] / tot])
	_ok(tot > 0.0 and cnt[0] < fuel.size(), "there is fuel on the map")
	_ok(int(map["burned_n"]) > 5, "the fire burns somewhere (%d cells)" % int(map["burned_n"]))
	var words := WildfirePlan.words(ev, map, site)
	print("wildfire-check: %s" % words)
	var arr := float(map.get("site_arrival", NAN))
	var smoke_ok := false

	# Smoke and shelter.
	var peak_smoke := 0.0
	var peak_h := ign_h
	for k in 120:
		var h := ign_h + float(k) * 0.1
		var s := WildfireSpread.smoke_at(map, ev, site.x, site.y, h)
		if s > peak_smoke:
			peak_smoke = s
			peak_h = h
	print("wildfire-check: smoke at the site peaks at %.2f, %.1f h after ignition" % [peak_smoke, peak_h - ign_h])
	if peak_smoke > 0.03:
		await _go(main, peak_h)
		var hz: Dictionary = xw.call("resolve_at", peak_h)
		smoke_ok = str(hz.get("id", "")) == "wildfire_smoke"
		_ok(smoke_ok, "the hazard where the plume is: wildfire_smoke (%s)" % str(hz.get("id", "")))
	else:
		_ok(true, "no plume reaches the site (%.2f): nothing to assert about the hazard" % peak_smoke)
	var near_h := NAN
	for k in 400:
		var h := ign_h + float(k) * 0.05
		if WildfireSpread.near_front_site_m(map, h) < WildfirePlan.FRONT_NEAR_M:
			near_h = h
			break
	if is_finite(near_h):
		var hz2: Dictionary = xw.call("resolve_at", near_h)
		_ok(bool(hz2.get("take_cover", false)) and str(hz2.get("id", "")) == "wildfire_smoke",
			"the front within 1500 m: people take cover (%s)" % str(hz2.get("id", "")))
	else:
		_ok(true, "the front never comes within 1500 m of the site")

	# Scrubbing back gives what going forward gave.
	var marks := [ign_h + 0.5, ign_h + 2.0, ign_h + 8.0]
	var fwd: Array = []
	for h: float in marks:
		fwd.append(hash(xw.call("resolve_at", h)))
	var bwd: Array = []
	for h: float in [marks[2], marks[1], marks[0]]:
		bwd.append(hash(xw.call("resolve_at", h)))
	bwd.reverse()
	_ok(fwd == bwd, "scrubbing back gives the same hazard")

	# The overlay follows the clock.
	wf.call("toggle_map", id, true)
	var ov := WildfireOverlay.find(main)
	_ok(ov != null and ov.fire_id == id and str(wf.call("map_shown")) == id, "Show map puts the overlay up")
	if ov != null:
		await _go(main, ign_h + 1.0, 0.5)
		var m1 := float((ov.get("_mat") as ShaderMaterial).get_shader_parameter("now_h"))
		await _go(main, ign_h + 3.0, 0.5)
		var m2 := float((ov.get("_mat") as ShaderMaterial).get_shader_parameter("now_h"))
		_ok(absf(m1 - 1.0) < 0.05 and absf(m2 - 3.0) < 0.05, "its clock is hours since ignition (%.2f, %.2f)" % [m1, m2])

	# Shots.
	var pc := vp.get_camera_3d()
	var base_y := (pc.global_position.y if pc != null else 0.0)
	# Over the middle between the start and the site, high enough to hold both.
	var mid := (site + Vector2(float(ev["x"]), float(ev["z"]))) * 0.5
	var top := Vector3(mid.x, base_y + 1700.0, mid.y)
	var half_h := ign_h + (arr * 0.5 if is_finite(arr) else 1.0)
	var arr_h := ign_h + (arr if is_finite(arr) else 2.0)
	var shots := [[ign_h + 0.5, "fire_a_0_5h"], [half_h, "fire_b_half"], [arr_h, "fire_c_arrival"], [arr_h + 6.0, "fire_d_plus6h"]]
	for sh: Array in shots:
		await _go(main, float(sh[0]), 1.5)
		await _shoot(main, vp, top, Vector3(mid.x, base_y, mid.y), Vector3(0.0, 0.0, -1.0), str(sh[1]))
	await _go(main, arr_h, 1.5)
	var toward := Vector2(float(ev["x"]) - site.x, float(ev["z"]) - site.y).normalized()
	var eye := Vector3(site.x - toward.x * 500.0, base_y + 260.0, site.y - toward.y * 500.0)
	await _shoot(main, vp, eye, Vector3(site.x + toward.x * 1200.0, base_y, site.y + toward.y * 1200.0), Vector3.UP, "fire_e_oblique")

	# Taking it away gives the day back.
	wf.call("remove", id)
	await _frames(tree, 3)
	await tree.create_timer(1.0).timeout
	_ok(WildfireOverlay.find(main) == null, "removing the fire takes the overlay down")
	_ok(xw.call("wildfires").is_empty(), "and the list is empty")
	await _go(main, probe_h)
	var after: Dictionary = xw.call("resolve_at", probe_h)
	_ok(hash(after) == hash(day_state), "with it gone the hazard is the day's own again")

	ui.queue_free()
	xw.call("set_wildfires", kept)
	gr.set("extreme_weather_enabled", was)
	RenderStylePrefs.set_style(style0)
	vp.use_taa = taa0
	print("wildfire-check done: %s" % ("all PASS" if _fails.is_empty() else "%d FAILURE(S)" % _fails.size()))
	return {"ok": _fails.is_empty(), "fails": _fails}
