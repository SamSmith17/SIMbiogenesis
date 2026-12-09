extends RefCounted

## The tornado you can see (F-048 slice 6b), on a REAL world (sandbox):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/tornado_look_check.gd -Label tornado_look -Timeout 900
## Extreme weather on IN MEMORY, a tornado from the southwest past the site at a July noon. Asserts:
## TornadoVfx is idle with no tornado; no view before it touches down; while on the ground one view
## stands at TornadoLook's x / z on the ground; after it lifts it is gone; scrubbing back brings the
## same view back to the same place; removing the storm puts the node to sleep. Shots from 5 km,
## 1.5 km and 300 m under screenshots\<the -Label>\ (tornado_look with none), and the GPU cost at
## 1.5 km and 300 m.

const CLAIM := "tornado_look_check"
const OUT_DEFAULT := "tornado_look"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("tornado-look %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for i in n:
		await tree.process_frame


func _go(main: Node, drv: Node, h: float, wait_s: float = 1.2) -> void:
	main.call("set_absolute_hours", h)
	await main.get_tree().create_timer(wait_s).timeout
	if drv != null:
		drv.call("push_now")
	await _frames(main.get_tree(), 6)


func _ground(main: Node, x: float, z: float) -> float:
	var loader := main.get_node_or_null("TerrainLoader")
	if loader != null and loader.has_method("_ground_height_at"):
		var y := float(loader.call("_ground_height_at", x, z))
		if is_finite(y):
			return y
	return 0.0


func _layers() -> Array:
	var out: Array = []
	for n in (Engine.get_main_loop() as SceneTree).root.find_children("*", "CanvasLayer", true, false):
		var cl := n as CanvasLayer
		if cl.visible:
			out.append(cl)
	return out


func _cam(main: Node, eye: Vector3, target: Vector3) -> Camera3D:
	var vp := main.get_viewport()
	var pc := vp.get_camera_3d()
	var cam := Camera3D.new()
	cam.far = 20000.0
	cam.fov = 55.0
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	cam.global_position = eye
	cam.look_at(target, Vector3.UP)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	return cam


func _drop_cam(main: Node, cam: Camera3D) -> void:
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()


func _gpu(vp: Viewport, tree: SceneTree, n: int) -> float:
	var vals: Array = []
	for i in n:
		await tree.process_frame
		vals.append(RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()))
	vals.sort()
	return float(vals[vals.size() / 2])


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var xw := main.get_node("/root/ExtremeWeather")
	var gr := main.get_node("/root/GameplayRules")
	var drv: Node = main.get_node_or_null("CloudSky")
	var vfx := main.get_node_or_null("TornadoVfx") as TornadoVfx
	_ok(vfx != null, "Main has its TornadoVfx")
	if vfx == null:
		return {"ok": false, "fails": _fails}
	var OUT := "user://screenshots/" + OUT_DEFAULT
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots-dir=") and a.length() > 12:
			OUT = "user://screenshots/" + a.substr(12).validate_filename()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var was: bool = gr.get("extreme_weather_enabled")
	var kept: Array = xw.call("storm_events")
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var vp := main.get_viewport()
	var taa0 := vp.use_taa
	vp.use_taa = false
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.set("year", 2024)
	main.set("month", 7)
	main.set("day", 10)
	main.set("day_time", 12.0)
	main.call("set_cloud_detail", 2)
	gr.set("extreme_weather_enabled", true)
	xw.call("set_storm_events", [])
	await tree.create_timer(3.0).timeout
	var st: Dictionary = vfx.state()
	_ok(int(st["views"]) == 0 and not bool(st["processing"]), "no tornado: nothing drawn and nothing processing")

	var noon := float(main.call("get_absolute_hours"))
	var site := SiteCentre.xz(main)
	var ev := StormPlan.make({"kind": "tornado", "arrives_abs_h": noon + 1.0, "from_deg": 225.0, "miss_m": -100.0,
		"lat": float(main.get("latitude")), "label": "Look check tornado"}, site)
	_ok(not ev.is_empty(), "StormPlan made a tornado")
	xw.call("add_storm_event", ev)
	var t0 := float(StormPlan.summary(ev, site)["closest_h"])
	var id := str(ev["id"])

	# Before it touches down.
	await _go(main, drv, t0 - 1.0)
	_ok(not bool(TornadoLook.look(ev, t0 - 1.0).get("on", false)), "an hour ahead it is not on the ground")
	_ok(vfx.view_of(id) == null, "and nothing is drawn")

	# On the ground, three minutes before its pass.
	var tm := t0 - 3.0 / 60.0
	await _go(main, drv, tm)
	var lk := TornadoLook.look(ev, tm)
	var v := vfx.view_of(id)
	_ok(bool(lk.get("on", false)) and v != null, "three minutes before its pass it is on the ground and drawn")
	var pos := Vector3.ZERO
	if v != null:
		pos = v.global_position
		var want := Vector3(float(lk["x"]), _ground(main, float(lk["x"]), float(lk["z"])), float(lk["z"]))
		_ok(pos.distance_to(want) < 1.0, "it stands at the look's place on the ground (%.2f m off)" % pos.distance_to(want))
		print("tornado-look: at %s, funnel r0 %.0f m, q %.2f" % [str(pos), float(lk["r0"]), float(lk["q"])])

	# Shots from 5 km, 1.5 km, 300 m (looking from the site's side) and the GPU cost.
	var toward := Vector2(site.x - pos.x, site.y - pos.z)
	toward = toward.normalized() if toward.length() > 1.0 else Vector2(-0.7, 0.7)
	var hidden := _layers()
	for cl in hidden:
		(cl as CanvasLayer).visible = false
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	# The storm's dark base hangs over it in the sky (StormBase, published by the cloud driver).
	var sb: Dictionary = (drv.call("state") as Dictionary).get("storm_base", {}) if drv != null else {}
	_ok(not sb.is_empty() and StormBase.cover_at(sb, pos.x, pos.z) > 0.9, "the storm's dark base is over the tornado in the sky")
	for d: float in [5000.0, 3000.0, 1500.0, 300.0]:
		var ex := pos.x + toward.x * d
		var ez := pos.z + toward.y * d
		# Walton is hilly: the far views stand on a rise so the hills in between do not hide it.
		var eye := Vector3(ex, maxf(_ground(main, ex, ez), pos.y) + float({5000.0: 180.0, 3000.0: 120.0, 1500.0: 60.0}.get(d, 3.0)), ez)
		# From 3 km the view is the reference photo's: the base fills the upper frame.
		var tgt := Vector3(pos.x, pos.y + (d * 0.3 if d == 3000.0 else clampf(d * 0.12, 60.0, 450.0)), pos.z)
		var cam := _cam(main, eye, tgt)
		await _frames(tree, 25)
		var file := "%s/tornado_%dm.png" % [OUT, int(d)]
		vp.get_texture().get_image().save_png(file)
		print("tornado-look shot: %s" % ProjectSettings.globalize_path(file))
		if d < 2000.0 and v != null:
			var on_ms := 0.0
			var off_ms := 0.0
			var ons: Array = []
			var offs: Array = []
			for k in 4:
				v.visible = false
				offs.append(await _gpu(vp, tree, 12))
				v.visible = true
				ons.append(await _gpu(vp, tree, 12))
			ons.sort()
			offs.sort()
			on_ms = (float(ons[1]) + float(ons[2])) * 0.5
			off_ms = (float(offs[1]) + float(offs[2])) * 0.5
			print("tornado-look gpu %dm: on %.3f off %.3f (+%.3f ms)" % [int(d), on_ms, off_ms, on_ms - off_ms])
		_drop_cam(main, cam)
	for cl in hidden:
		if is_instance_valid(cl):
			(cl as CanvasLayer).visible = true

	# After it lifts, then scrubbed back.
	await _go(main, drv, t0 + 1.0)
	_ok(vfx.view_of(id) == null, "an hour after its pass it is gone")
	await _go(main, drv, tm)
	var v2 := vfx.view_of(id)
	_ok(v2 != null and v2.global_position.distance_to(pos) < 0.01, "scrubbed back: drawn at the same place again")

	# Removed: nothing drawn, and the node goes back to sleep.
	_ok(bool(xw.call("remove_storm_event", id)), "removed")
	await tree.create_timer(2.5).timeout
	st = vfx.state()
	_ok(int(st["views"]) == 0 and not bool(st["processing"]), "with it removed nothing is drawn and nothing processes")
	_ok(drv == null or ((drv.call("state") as Dictionary).get("storm_base", {}) as Dictionary).is_empty(), "and the sky has no storm base")

	xw.call("set_storm_events", kept)
	gr.set("extreme_weather_enabled", was)
	RenderStylePrefs.set_style(style0)
	vp.use_taa = taa0
	print("tornado-look done: %s" % ("all PASS" if _fails.is_empty() else "%d FAILURE(S)" % _fails.size()))
	return {"ok": _fails.is_empty(), "fails": _fails}
