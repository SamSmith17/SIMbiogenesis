extends RefCounted

## Waves on a real world (sandbox; F-005 Phase 2): the 27 December 2022 storm
## at South Beach OR (7.7 m seas at 18:00 UTC = 10:00 PST) and a calm July
## morning (0.5 m). The marine year is read, the sea state matches the model,
## the wave ring stands under the camera with components, the surf clock
## stands still while the game is paused and moves at 1×, wave power by the
## formula, the wave lane has bins, the panel says it, UiAudit has no errors
## with Terrain options open; the GPU cost with the waves on and off; shots
## of the storm and the calm from the beach and from the air under
## screenshots\coast_waves\.
##
##   tools\harness.ps1 -World newport -RunScript res://tools/checks/coast_waves_check.gd -Label coast_waves -Timeout 1500

const STORM_HS := 7.66   # Open-Meteo marine, 2022-12-27 18:00 UTC

var _dir := "user://screenshots/coast_waves"
var _pass := 0
var _fail := 0


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
		print("coast-waves: PASS ", what)
	else:
		_fail += 1
		print("coast-waves: FAIL ", what)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var loader := main.get_node_or_null("TerrainLoader")
	if loader == null:
		_ok(false, "a TerrainLoader")
		return {"ok": false}
	main.set("time_scale", 0.0)
	var clock: Object = main.get("clock")
	var storm_h := _abs_h(2022, 12, 27, 10.0)
	var calm_h := _abs_h(2022, 7, 10, 8.0)   # PDT: 15:00 UTC
	clock.call("set_absolute_hours", storm_h)
	var svc: SeaLevelService = loader.call("coast")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 240000:
		var st0 := svc.status()
		var w0: Dictionary = st0["waves"]
		if bool(st0["active"]) and bool(st0["spill_ready"]) and bool(w0.get("ring", false)):
			break
		await tree.process_frame
	var st := svc.status()
	var w: Dictionary = st["waves"]
	print("coast-waves: status ", JSON.stringify(w))
	_ok(bool(st["active"]), "the sea is drawn")
	_ok((w["years"] as Array).has(2022), "2022's sea state is read")
	_ok(absf(float(w["hs"]) - STORM_HS) < 0.3, "the storm's sea is the model's (%.2f vs %.2f m)" % [float(w["hs"]), STORM_HS])
	_ok(bool(w["ring"]) and int(w["components"]) >= 6, "the wave ring stands with %d components" % int(w["components"]))
	var by_hand := 1025.0 * 9.80665 * 9.80665 * pow(float(w["hs"]), 2.0) * float(w["tm"]) / (64.0 * PI) / 1000.0
	_ok(absf(float(w["power_kw_m"]) - by_hand) < 0.01, "wave power by the formula (%.0f kW/m)" % float(w["power_kw_m"]))

	# The ring under the camera.
	var ring := svc.get("_ring") as Node3D
	var cam := Camera3D.new()
	cam.far = 40000.0
	main.add_child(cam)
	cam.make_current()
	var edge := _wet_edge(svc, NAN)
	var gy := float(loader.call("_ground_height_at", edge + 40.0, 0.0))
	cam.global_position = Vector3(edge + 40.0, gy + 1.7, 0.0)
	cam.look_at(Vector3(edge - 400.0, gy, 0.0), Vector3.UP)
	await _settle(tree)
	var vcam := main.get_viewport().get_camera_3d()
	print("coast-waves: ring at %s, camera %s, viewport camera is ours %s" % [
		str(ring.global_position if ring != null else Vector3.INF), str(cam.global_position), str(vcam == cam)])
	_ok(ring != null and Vector2(ring.global_position.x - cam.global_position.x, ring.global_position.z - cam.global_position.z).length() < 3.0,
		"the ring follows the camera")

	# The surf clock: still while paused, moving at 1×.
	var wt0 := float(svc.get("_wave_t"))
	await _settle(tree)
	_ok(absf(float(svc.get("_wave_t")) - wt0) < 1e-6, "the surf stands still while the game is paused")
	main.set("time_scale", 1.0 / 3600.0)
	# The cosmetic clock eases to a new rate over ~0.3 s: let it settle.
	var t_ease := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_ease < 2000:
		await tree.process_frame
	var wt1 := float(svc.get("_wave_t"))
	var r0 := Time.get_ticks_msec()
	await _settle(tree)
	while Time.get_ticks_msec() - r0 < 1500:
		await tree.process_frame
	var real_s := float(Time.get_ticks_msec() - r0) / 1000.0
	var moved := float(svc.get("_wave_t")) - wt1
	_ok(moved > 0.5 * real_s and moved < 1.5 * real_s, "at 1× the surf keeps real time (%.2f s in %.2f s)" % [moved, real_s])
	main.set("time_scale", 0.0)
	clock.call("set_absolute_hours", storm_h)

	# The lane and the panel.
	var b := TimelineSeaChannels.bins_exact("sea_hs", svc.model(), 1.0, int(floor(storm_h)) - 12, 24, svc)
	var finite := 0
	for v in (b["mean"] as PackedFloat32Array):
		if is_finite(v):
			finite += 1
	_ok(finite == 24, "a day of wave-height bins")
	var panel := main.find_child("CoastPanel", true, false)
	if panel != null:
		panel.call("bind", loader)
		panel.call("_refresh_labels")
		var txt := str((panel.get("_waves_lbl") as Label).text)
		print("coast-waves: panel says: ", txt)
		_ok(txt.find("Waves now") >= 0 and txt.find("kW") >= 0, "the panel reads the sea state and its power")
	else:
		_ok(false, "the Sea and tides panel")

	# GPU: waves on and off, same view.
	var gpu_on := await _gpu_ms(tree)
	svc.set_waves(false)
	await _settle(tree)
	var gpu_off := await _gpu_ms(tree)
	svc.set_waves(true)
	var t2 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t2 < 5000 and not bool((svc.status()["waves"] as Dictionary).get("ring", false)):
		await tree.process_frame
	print("coast-waves: GPU %.2f ms with waves, %.2f ms without (+%.2f ms)" % [gpu_on, gpu_off, gpu_on - gpu_off])
	_ok(gpu_on - gpu_off < 3.0, "the waves cost under 3 ms of GPU (%.2f ms)" % (gpu_on - gpu_off))

	# Shots, with the microclimate's coastal fog off (in memory) so the surf shows.
	var mc := tree.root.get_node_or_null("Microclimate")
	var mc_was := bool(mc.get("enabled")) if mc != null else true
	if mc != null:
		mc.call("set_enabled", false)
	var ui := main.get_node_or_null("UILayer")
	for pair in [["storm", storm_h], ["calm", calm_h]]:
		clock.call("set_absolute_hours", float(pair[1]))
		var t3 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t3 < 3000:
			await tree.process_frame
		var ws := svc.wave_state_at(float(pair[1]))
		print("coast-waves: %s Hs %.2f m, Tm %.1f s, from %.0f°" % [str(pair[0]), float(ws.get("hs", NAN)),
			float(ws.get("tm", NAN)), float(ws.get("dir", NAN))])
		var ex := _wet_edge(svc, NAN)
		var g2 := float(loader.call("_ground_height_at", ex + 40.0, 0.0))
		if ui is CanvasLayer:
			(ui as CanvasLayer).visible = false
		var gb := float(loader.call("_ground_height_at", ex + 12.0, 0.0))
		for view in [["beach", Vector3(ex + 12.0, gb + 4.0, 0.0), Vector3(ex - 300.0, gb - 2.0, 0.0)],
				["low", Vector3(ex - 150.0, svc.level_now() - float(loader.get("_built_center_elev")) + 6.0, 40.0), Vector3(ex - 600.0, g2 - 2.0, -60.0)],
				["aerial", Vector3(ex + 400.0, g2 + 220.0, 300.0), Vector3(ex - 400.0, g2 - 5.0, -100.0)]]:
			cam.global_position = view[1]
			cam.look_at(view[2], Vector3.UP)
			for _f in 20:
				await tree.process_frame
			main.get_viewport().get_texture().get_image().save_png("%s/%s_%s.png" % [_dir, str(pair[0]), str(view[0])])
		if ui is CanvasLayer:
			(ui as CanvasLayer).visible = true
	if mc != null:
		mc.call("set_enabled", mc_was)
	var calm := svc.wave_state_at(calm_h)
	_ok(float(calm.get("hs", 9.0)) < 1.0, "the July morning is calm (%.2f m)" % float(calm.get("hs", NAN)))

	# UiAudit with Terrain options open.
	clock.call("set_absolute_hours", storm_h)
	var topt := main.find_child("TerrainOptionsUI", true, false)
	var tl_node := main.find_child("TimelineUI", true, false)
	var tl_settings: Variant = tl_node.get("_settings_panel") if tl_node != null else null
	if tl_settings is Node and (tl_settings as Node).has_method("open_page"):
		(tl_settings as Node).call("open")
		(tl_settings as Node).call("open_page", "Terrain")
	await _settle(tree)
	await _settle(tree)
	await _settle(tree)
	var tb := main.find_child("TimelineBarBg", true, false) as Control
	if topt is Control:
		print("coast-waves: terrain options rect %s min %s; timeline bar %s" % [str((topt as Control).get_global_rect()),
			str((topt as Control).get_combined_minimum_size()), str(tb.get_global_rect() if tb != null else Rect2())])
	var hl := main.get_node_or_null("HudLayout")
	if hl != null and hl.has_method("snapshot"):
		print("coast-waves: hud ", JSON.stringify(hl.call("snapshot")))
	var au := UiAudit.run(main.get_viewport())
	print("coast-waves: UiAudit ", UiAudit.summary_line(au))
	for f_v in au.get("findings", []):
		var f: Dictionary = f_v
		if str(f.get("severity", "")) == "error":
			print("coast-waves: UiAudit error %s %s / %s" % [str(f.get("kind", "")), str(f.get("path", "")), str(f.get("other", ""))])
	_ok(int(au.get("errors", 0)) == 0, "UiAudit: no errors")
	cam.queue_free()
	print("coast-waves: %d passed, %d failed — %s" % [_pass, _fail, "PASS" if _fail == 0 else "FAIL"])
	return {"ok": _fail == 0}


func _gpu_ms(tree: SceneTree) -> float:
	var rid := tree.root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var v: Array = []
	for i in 60:
		await tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	v.sort()
	return float(v[v.size() / 2])


func _settle(tree: SceneTree) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 600:
		await tree.process_frame


## The first x going west from the site along z = 0 where the sea stands now.
func _wet_edge(svc: SeaLevelService, _l: float) -> float:
	var x := 0.0
	while x > -6000.0:
		if svc.wet_at(x, 0.0):
			return x
		x -= 5.0
	return -1500.0


func _abs_h(y: int, m: int, d: int, hour: float) -> float:
	var dim := [31, 29 if (y % 4 == 0 and y % 100 != 0) or y % 400 == 0 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	var doy := d
	for k in m - 1:
		doy += int(dim[k])
	var yy := y - 1
	var days := 365 * yy + yy / 4 - yy / 100 + yy / 400 + doy - 1
	return float(days) * 24.0 + hour
