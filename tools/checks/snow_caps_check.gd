extends RefCounted

## Snow on roofs and props (F-051 Phase 4b) on a REAL world (sandbox, windowed, about four minutes):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/snow_caps_check.gd -Label snow_caps -Timeout 900
## Run it on a world with houses and deep snow too (the Iceland world), and once with
## -UserArgs @("--window-size=1280x720"). It needs High or Ultra graphics (caps are not drawn below).
## UI hidden, a clear sky, the realistic style, the clock held on the date with the deepest snow (SCC_DATE=Y-M-D
## names one; with under 0.3 m on every date a blizzard is previewed instead, which lifts a cap 0.35 m at most).
## Stood on open ground near by: a carport, a shipping container (the crate), a table, a chair, a golf cart, and
## a test prop of 300 separate boxes. It asserts:
##   - the cap shader compiles; caps are there, within the tier's count, reach and triangle total;
##   - every cap is one surface, casts no shadow, hangs under Snow/Caps, on no cover-map layer;
##   - the 300-part prop has ONE cap (one draw), and no cap node or source part carries a material_overlay
##     it did not carry before (the fire's char and the graph lens's service colours own that slot);
##   - getting into the vehicle hides its cap at once, and it comes back after standing still;
##   - a part on fire drops its prop's cap and leaves the char overlay alone; restored, the cap comes back;
##   - the "Snow depth drawn" slider reaches the caps and the skin;
##   - the main thread's share of making a cap (reading the meshes, adding the node): the first and the worst;
##   - GPU ms with caps drawn against not drawn, six alternated pairs, median;
##   - the worst frames while walking 60 m, caps on against off;
##   - switched off: no node; in July with the snowline off: asleep, no node.
## Shots under user://screenshots/snow_caps/: a roof (or carport) edge from eye height with caps on and off, the
## props with caps on and off, a house from 30 m, the slider at 0.5.
## Prints one `snow-caps PASS|FAIL: ...` line per assertion.

const SHADER := "res://core/snow/snow_cap.gdshader"
const DATES := ["2024-4-10", "2019-2-26", "2021-2-13", "2022-12-3", "2024-1-14"]
const ROOT_DIR := "user://screenshots/snow_caps"
## One folder a world, so one run does not write over another's pictures.
var DIR := ROOT_DIR
const CLAIM := "snow_caps_check"
## Main-thread script time for one cap, in any one frame.
const MAIN_MAX_MS := 2.0
const FIRST_MAX_MS := 10.0
## Phase 4a and 4b together are allowed 0.5 ms; the caps' own share is measured here.
const GPU_MAX_MS := 0.5
const WALK_M := 60.0
const WALK_MPS := 6.0
const WALK_TAIL_MAX_MS := 8.0

var _fails: Array = []
var _placed: Array = []


func _ok(cond: bool, what: String) -> void:
	print("snow-caps %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _date(main: Node, ds: String) -> void:
	var p := ds.split("-")
	main.set("year", int(p[0]))
	main.set("month", int(p[1]))
	main.set("day", int(p[2]))
	main.set("day_time", 12.5)


func _depth(main: Node, snow: Node, y: float) -> float:
	var bands: Node = snow.get("bands")
	if bands != null and bool(bands.call("on")):
		return float(bands.call("depth_at_y", y))
	return float(main.call("get_snow_depth_m"))


## Until nothing is being made and nothing within reach waits (or `secs` have passed).
func _settle(tree: SceneTree, caps: SnowCaps, secs: float = 40.0) -> bool:
	await _secs(tree, 1.2)
	var t0 := Time.get_ticks_msec()
	while float(Time.get_ticks_msec() - t0) < secs * 1000.0:
		if caps.settled():
			return true
		await tree.process_frame
	return false


func _look(cam: Camera3D, from: Vector3, to: Vector3) -> void:
	cam.global_transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)


func _shot(tree: SceneTree, main: Node, name: String) -> void:
	await _secs(tree, 1.0)
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [DIR, name])


func _gy(loader: Node, p: Vector2) -> float:
	return float(loader.call("ground_height_at", p.x, p.y))


func _gpu_ms(tree: SceneTree, rid: RID, frames: int) -> float:
	var v: Array = []
	for i in frames:
		await tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	v.sort()
	return float(v[v.size() / 2])


## Level open ground near `eye`, with no roof over it: the middle of a 24 m square.
func _open_ground(loader: Node, cover: SnowCoverMap, eye: Vector2) -> Vector2:
	for k in range(6, 260):
		var at := eye + Vector2.from_angle(float(k) * 2.39996) * 4.0 * sqrt(float(k))
		var lo := INF
		var hi := -INF
		var free := true
		for i in 25:
			var p := at + Vector2(float(i % 5) - 2.0, float(i / 5) - 2.0) * 6.0
			var y := _gy(loader, p)
			lo = minf(lo, y)
			hi = maxf(hi, y)
			if cover != null and float((cover.state()["rect"] as Vector4).w) > 0.5:
				free = free and cover.top_at(p.x, p.y) <= SnowCoverMap.NONE
		if free and hi - lo < 1.5:
			return at
	return eye + Vector2(12.0, 0.0)


func _place(main: Node, model: String, at: Vector2, extra: Dictionary = {}) -> Node3D:
	var res: Dictionary = PlacedPropService.place_model_at_xz(main, model, at.x, at.y, extra)
	if not bool(res.get("ok", false)):
		print("snow-caps   could not place %s: %s" % [model, str(res.get("error", ""))])
		return null
	var pid := str(res["prop_id"])
	_placed.append(pid)
	return PlacedPropRuntime.find_by_prop_id(main, pid) as Node3D


## A prop of 300 separate boxes side by side (a deck of planks): hundreds of surfaces, one cap.
func _many_parts(main: Node, loader: Node, at: Vector2) -> Node3D:
	var props := main.get_node("Terrain").get_node_or_null("PlacedProps")
	if props == null:
		return null
	var root := Node3D.new()
	root.name = "SnowCapsCheckDeck"
	props.add_child(root)
	root.global_position = Vector3(at.x, _gy(loader, at), at.y)
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.45, 0.32, 0.2)
	var box := BoxMesh.new()
	box.size = Vector3(0.2, 0.1, 0.4)
	for i in 300:
		var mi := MeshInstance3D.new()
		mi.mesh = box
		mi.material_override = wood
		root.add_child(mi)
		mi.position = Vector3(float(i % 30) * 0.2 - 3.0, 0.9, float(i / 30) * 0.4 - 2.0)
	return root


func _overlays(nodes: Array) -> Dictionary:
	var out := {}
	for n: Node in nodes:
		if n == null or not is_instance_valid(n):
			continue
		var list: Array = n.find_children("*", "GeometryInstance3D", true, false)
		if n is GeometryInstance3D:
			list.append(n)
		for g: GeometryInstance3D in list:
			out[g.get_instance_id()] = g.material_overlay
	return out


func _walk(tree: SceneTree, loader: Node, cam: Camera3D, from: Vector2, dir: Vector2) -> Array:
	var out: Array = []
	var t0 := Time.get_ticks_usec()
	var last := t0
	while true:
		await tree.process_frame
		var now := Time.get_ticks_usec()
		out.append(float(now - last) / 1000.0)
		last = now
		var s := float(now - t0) / 1e6 * WALK_MPS
		if s >= WALK_M:
			break
		var p := from + dir * s
		_look(cam, Vector3(p.x, _gy(loader, p) + 1.7, p.y), Vector3(p.x + dir.x * 20.0, _gy(loader, p) + 1.2, p.y + dir.y * 20.0))
	out.sort()
	return out


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var snow: Node = loader.call("snow") if loader != null and loader.has_method("snow") else null
	var caps: SnowCaps = snow.get("caps") if snow != null else null
	_ok(caps != null, "this is a TerrainLoader map with snow caps")
	if caps == null:
		return {"ok": false, "fails": _fails}
	var tier := int(main.get("graphics_quality"))
	_ok(int(RenderProfile.snow_profile(tier)["caps_max"]) > 0, "the graphics preset draws caps (High or Ultra; this is level %d)" % tier)
	if int(RenderProfile.snow_profile(tier)["caps_max"]) <= 0:
		return {"ok": false, "fails": _fails}
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--world="):
			DIR = ROOT_DIR + "/" + arg.trim_prefix("--world=")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	var sh := load(SHADER) as Shader
	_ok(sh != null and RenderingServer.get_shader_parameter_list(sh.get_rid()).size() >= 6, "the cap shader compiles")
	_ok(caps.material() != null, "and was compiled while the world loaded")

	var ts0 := float(main.get("time_scale"))
	var style0 := RenderStylePrefs.style()
	var was := "%d-%d-%d" % [int(main.get("year")), int(main.get("month")), int(main.get("day"))]
	var hour := float(main.get("day_time"))
	var scale0 := float(loader.call("snow_depth_scale"))
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var sky: Node = main.find_child("CloudSky", true, false)
	if sky != null:
		sky.call("force_clear")
	main.call("push_clock_claim", CLAIM, {"time_scale": 0.0}, true)
	var src: Camera3D = main.get_viewport().get_camera_3d()
	var eye := src.global_position
	var cam := Camera3D.new()
	cam.fov = 70.0
	cam.far = src.far
	cam.near = src.near
	main.add_child(cam)
	cam.global_transform = src.global_transform
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var vsync := DisplayServer.window_get_vsync_mode()
	var xw: Node = main.get_node_or_null("/root/ExtremeWeather")
	var rid := main.get_viewport().get_viewport_rid()
	var things: Array = []

	await _checks(tree, main, loader, snow, caps, cam, eye, xw, rid, things)

	# Everything back.
	for t: Node in things:
		if is_instance_valid(t):
			t.queue_free()
	for pid: String in _placed:
		loader.call("delete_prop_by_id", pid, false)
	RenderingServer.viewport_set_measure_render_time(rid, false)
	caps.set_shown(true)
	caps.set_enabled(true)
	(snow as SnowRuntime).set_bands_enabled(true)
	loader.call("set_snow_depth_scale", scale0)
	if xw != null:
		xw.call("clear_forced")
	DisplayServer.window_set_vsync_mode(vsync)
	main.call("pop_clock_claim", CLAIM)
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()
	if sky != null:
		sky.call("clear_forced")
	_date(main, was)
	main.set("day_time", hour)
	main.set("time_scale", ts0)
	RenderStylePrefs.set_style(style0)
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	print("snow-caps: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


func _checks(tree: SceneTree, main: Node, loader: Node, snow: Node, caps: SnowCaps, cam: Camera3D, eye: Vector3,
		xw: Node, rid: RID, things: Array) -> void:
	var cover: SnowCoverMap = snow.get("cover")
	var skin: SnowSkin = snow.get("skin")
	var ground_y := _gy(loader, Vector2(eye.x, eye.z))
	_look(cam, Vector3(eye.x, ground_y + 1.7, eye.z), Vector3(eye.x, ground_y + 1.2, eye.z - 20.0))

	# --- the date with the deepest snow here ------------------------------------------------------------------
	var named := OS.get_environment("SCC_DATE")
	var best := ""
	var best_d := 0.0
	for ds: String in ([named] if named != "" else DATES):
		_date(main, ds)
		await _secs(tree, 2.5)
		var d := _depth(main, snow, ground_y + 3.0)
		print("snow-caps   %s: %.2f m of snow at roof height here" % [ds, d])
		if d > best_d:
			best_d = d
			best = ds
		if d >= 0.6:
			break
	if best != "":
		_date(main, best)
	if best_d < 0.3:
		print("snow-caps   under 0.3 m on every date: a blizzard is previewed (a cap lifts 0.35 m at most)")
		if xw != null:
			xw.call("force_hazard", "blizzard", 1.0, 6.0)
	await _secs(tree, 3.0)

	# --- the props --------------------------------------------------------------------------------------------------
	caps.set_enabled(false)
	var at := _open_ground(loader, cover, Vector2(eye.x, eye.z))
	var port := _place(main, "carport", at + Vector2(-7.0, 0.0))
	var crate := _place(main, "cargo_container", at + Vector2(1.0, -6.0), {"yaw": 20.0})
	var table := _place(main, "home_furniture", at + Vector2(0.0, 1.0), {"furniture_spec": {"kind": "dining_table"}})
	var chair := _place(main, "home_furniture", at + Vector2(1.6, 1.4), {"furniture_spec": {"kind": "chair"}})
	var cart := _place(main, "vehicle_appa", at + Vector2(5.0, 2.0))
	var deck := _many_parts(main, loader, at + Vector2(-1.0, 6.0))
	if deck != null:
		things.append(deck)
	var named_props := {"carport": port, "container": crate, "table": table, "chair": chair, "golf cart": cart, "300-part deck": deck}
	var gy := _gy(loader, at)
	var view_from := Vector3(at.x + 3.0, gy + 1.7, at.y + 13.0)
	_look(cam, view_from, Vector3(at.x, gy + 1.0, at.y))
	var before := _overlays(named_props.values())
	await _secs(tree, 6.0)   # placed things count as moved for five seconds

	# --- caps are made: what the main thread pays ---------------------------------------------------------------------
	var frames: Array = []
	caps.set_enabled(true)
	var t0 := Time.get_ticks_usec()
	var last := t0
	while Time.get_ticks_usec() - t0 < 40000000:
		await tree.process_frame
		var now := Time.get_ticks_usec()
		frames.append(float(now - last) / 1000.0)
		last = now
		if now - t0 > 1500000 and caps.settled():
			break
	var st := caps.state()
	print("snow-caps   %s" % str(st))
	var why := PackedStringArray()
	for nm: String in named_props:
		var nd: Node3D = named_props[nm]
		if nd != null and caps.cap_of(nd) == null:
			why.append(nm)
	if not why.is_empty():
		print("snow-caps   no cap yet on: %s (settled: %s)" % [", ".join(why), str(caps.settled())])
	_ok(bool(st["on"]) and int(st["caps"]) > 0, "with snow lying, caps are made (%d, %d triangles, %d shared, %d skipped)" % [
			int(st["caps"]), int(st["tris"]), int(st["shared"]), int(st["skipped"])])
	if not bool(st["on"]) or int(st["caps"]) == 0:
		print("snow-caps   cover %s, skin %s" % [str(cover.state()), str(skin.state())])
		return
	_ok(int(st["caps"]) <= int(st["max"]) and int(st["tris"]) <= SnowCaps.MAX_CAP_TRIS, "within the tier's count (%d of %d) and the triangle total (%d of %d)" % [
			int(st["caps"]), int(st["max"]), int(st["tris"]), SnowCaps.MAX_CAP_TRIS])
	var steps: Array = st["steps"]
	var worst_gather := 0.0
	var worst_publish := 0.0
	var worst_build := 0.0
	for s: Dictionary in steps:
		if int(s.get("cold", 0)) == 0:
			worst_gather = maxf(worst_gather, float(s["gather_worst_ms"]))
		print("snow-caps   made: %s, %d parts (%d only on the graphics card, %d read back), worst frame %.2f ms, %.2f in all, built in %.1f ms" % [
				str(s.get("what", "")), int(s.get("parts", 0)), int(s.get("cold", 0)), int(s.get("reads", 0)), float(s["gather_worst_ms"]), float(s["gather_ms"]), float(s["build_ms"])])
		worst_publish = maxf(worst_publish, float(s["publish_ms"]))
		worst_build = maxf(worst_build, float(s["build_ms"]))
	var first: Dictionary = steps[0] if not steps.is_empty() else {}
	var first_ms := float(first.get("gather_worst_ms", 0.0)) + float(first.get("publish_ms", 0.0))
	frames.sort()
	print("snow-caps   frames while caps were made: median %.1f ms, worst %.1f ms (%d frames); the worker's longest build %.1f ms" % [
			float(frames[frames.size() / 2]), float(frames[-1]), frames.size(), worst_build])
	_ok(first_ms <= FIRST_MAX_MS, "the first cap cost the main thread %.2f ms in its worst frame (%.1f allowed)" % [first_ms, FIRST_MAX_MS])
	_ok(worst_gather <= MAIN_MAX_MS and worst_publish <= MAIN_MAX_MS, "making a cap: at most %.2f ms a frame reading meshes, %.2f ms adding the node (%.1f allowed)" % [
			worst_gather, worst_publish, MAIN_MAX_MS])

	# --- every cap is one thin draw -------------------------------------------------------------------------------------
	var bad := PackedStringArray()
	for c in caps.get_children():
		var mi := c as MeshInstance3D
		if mi == null:
			continue
		if mi.mesh == null or mi.mesh.get_surface_count() != 1 or mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF \
				or mi.material_overlay != null or (mi.layers & (SnowCoverMap.LAYER | SnowCoverMap.STAND_LAYER)) != 0 \
				or mi.visibility_range_end <= 0.0 or mi.material_override != caps.material():
			bad.append(str(mi.name))
	_ok(bad.is_empty(), "every cap: one surface, no shadow, no overlay, one shared material, ends at the reach, on no cover-map layer (%s)" % ", ".join(bad))
	for nm: String in named_props:
		var n: Node3D = named_props[nm]
		if n == null:
			print("snow-caps   no %s on this install (its art is missing): not tested" % nm)
			continue
		_ok(caps.cap_of(n) != null, "the %s has a cap" % nm)
	if deck != null and caps.cap_of(deck) != null:
		_ok(caps.cap_of(deck).mesh.get_surface_count() == 1, "300 separate parts, one cap of one surface")
		var with := 0
		var without := 0
		caps.cap_of(deck).visible = true
		await _secs(tree, 0.3)
		with = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		caps.cap_of(deck).visible = false
		await _secs(tree, 0.3)
		without = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		caps.cap_of(deck).visible = true
		_ok(with - without <= 3, "and it adds one draw (%d draw calls with it, %d without)" % [with, without])
	var after := _overlays(named_props.values())
	var touched := 0
	for id: int in before:
		if after.has(id) and after[id] != before[id]:
			touched += 1
	_ok(touched == 0, "no part of any prop had its material_overlay touched (the lens colours and the fire's char keep the slot)")

	# --- pictures: the props, caps on and off -----------------------------------------------------------------------------
	await _shot(tree, main, "props_caps")
	caps.set_shown(false)
	await _shot(tree, main, "props_no_caps")
	caps.set_shown(true)
	if port != null:
		var edge := port.global_transform * Vector3(0.0, 2.2, 0.0)
		_look(cam, Vector3(edge.x + 5.0, gy + 1.7, edge.z + 5.0), edge)
		await _shot(tree, main, "carport_edge_caps")
		caps.set_shown(false)
		await _shot(tree, main, "carport_edge_no_caps")
		caps.set_shown(true)
	_look(cam, view_from, Vector3(at.x, gy + 1.0, at.y))

	# --- the slider ------------------------------------------------------------------------------------------------------
	var slider: HSlider = null
	for n in main.find_children("snow_depth_scale", "HSlider", true, false):
		slider = n
	_ok(slider != null, "Settings -> Terrain has the \"Snow depth drawn\" slider")
	if slider != null:
		slider.value = 0.5
		await _secs(tree, 0.3)
		_ok(is_equal_approx(caps.depth_scale(), 0.5) and is_equal_approx(float(loader.call("snow_depth_scale")), 0.5),
				"at 0.5 the caps stand half as high, and it is saved")
		await _shot(tree, main, "props_half_depth")
		slider.value = 0.0
		await _shot(tree, main, "props_no_depth")
		slider.value = 1.0
		await _secs(tree, 0.3)
		_ok(is_equal_approx(caps.depth_scale(), 1.0), "and back at 1")

	# --- a vehicle somebody gets into ---------------------------------------------------------------------------------------
	if cart != null and caps.cap_of(cart) != null:
		var pv := cart.get_node_or_null("PlacedVehicle")
		if pv != null:
			# The flag the player's mount sets; nobody is put in the seat.
			pv.set("is_mounted", true)
			await tree.process_frame
			await tree.process_frame
			var gone := caps.cap_of(cart) == null or not caps.cap_of(cart).visible
			_ok(gone, "getting into the golf cart hides its cap at once")
			pv.set("is_mounted", false)
			await _secs(tree, SnowCaps.STILL_S + 1.5)
			_ok(caps.cap_of(cart) != null and caps.cap_of(cart).visible, "and it is back after standing still %d s" % int(SnowCaps.STILL_S))

	# --- fire --------------------------------------------------------------------------------------------------------------
	if crate != null and caps.cap_of(crate) != null:
		var part: MeshInstance3D = null
		for n in crate.find_children("*", "MeshInstance3D", true, false):
			if (n as MeshInstance3D).is_visible_in_tree() and part == null:
				part = n
		if part != null:
			var char_mat := StandardMaterial3D.new()
			char_mat.albedo_color = Color(0.05, 0.05, 0.05, 0.6)
			char_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			var overlay0 := part.material_overlay
			part.material_overlay = char_mat
			part.set_meta("fire_active", true)
			var dropped := false
			for i in 40:
				await _secs(tree, 0.25)
				if caps.cap_of(crate) == null:
					dropped = true
					break
			_ok(dropped, "a part on fire: the container's cap is gone")
			_ok(part.material_overlay == char_mat, "and its char overlay is as the fire left it")
			part.remove_meta("fire_active")
			part.material_overlay = overlay0
			var back := false
			for i in 60:
				await _secs(tree, 0.25)
				if caps.cap_of(crate) != null:
					back = true
					break
			_ok(back, "restored, the cap comes back")

	# --- a house from 30 m ----------------------------------------------------------------------------------------------------
	var roof_at := Vector3.INF
	var buildings := main.get_node("Terrain").get_node_or_null("Buildings")
	# Stand by the nearest mapped house: the player may live far from any.
	var house := Vector2.INF
	var recs: Variant = loader.get("_buildings_data")
	if recs is Array:
		for b: Variant in recs:
			var poly: PackedVector2Array = (b as Dictionary).get("points", PackedVector2Array()) if b is Dictionary else PackedVector2Array()
			if poly.size() >= 3 and poly[0].distance_to(Vector2(eye.x, eye.z)) < house.distance_to(Vector2(eye.x, eye.z)):
				house = poly[0]
	if house.is_finite():
		eye = Vector3(house.x + 8.0, _gy(loader, house) + 1.7, house.y + 8.0)
		_look(cam, eye, Vector3(house.x, eye.y, house.y))
		await _secs(tree, 2.0)
		await _settle(tree, caps, 30.0)
	print("snow-caps   nearest mapped house %s, the player at %s; the street has %d blocks" % [str(house), str(at),
			BuildingBuilder.block_meshes(buildings).size()])
	for u: SnowCaps.Unit in caps._units.values():
		if u.street and u.dist < 200.0:
			print("snow-caps   street block %s: state %d, skip %s, %.0f m away, moving %s, over budget %s" % [
					u.node.name, u.state, u.skip, u.dist, u.moving, u.over_budget])
	for block: MeshInstance3D in BuildingBuilder.block_meshes(buildings):
		var cap := caps.cap_of(block)
		if cap == null:
			continue
		var verts: PackedVector3Array = cap.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for i in range(0, verts.size(), 7):
			var p := cap.global_transform * verts[i]
			if not roof_at.is_finite() or p.distance_squared_to(eye) < roof_at.distance_squared_to(eye):
				roof_at = p
	if house.is_finite() and not BuildingBuilder.block_meshes(buildings).is_empty():
		_ok(roof_at.is_finite(), "the mapped house near by has snow on its roof")
	if roof_at.is_finite():
		var away := Vector3(eye.x - roof_at.x, 0.0, eye.z - roof_at.z)
		away = away.normalized() if away.length() > 0.5 else Vector3(0.0, 0.0, 1.0)
		var from := roof_at + away * 30.0
		from.y = maxf(_gy(loader, Vector2(from.x, from.z)) + 1.7, roof_at.y - 4.0)
		_look(cam, from, roof_at)
		await _settle(tree, caps, 20.0)
		await _shot(tree, main, "house_30m_caps")
		caps.set_shown(false)
		await _shot(tree, main, "house_30m_no_caps")
		caps.set_shown(true)
		var close := roof_at + away * 7.0
		close.y = maxf(_gy(loader, Vector2(close.x, close.z)) + 1.7, roof_at.y - 3.0)
		_look(cam, close, roof_at)
		await _shot(tree, main, "roof_edge_caps")
		caps.set_shown(false)
		await _shot(tree, main, "roof_edge_no_caps")
		caps.set_shown(true)
	else:
		print("snow-caps   no street roof within reach here: no house pictures (run it on a world with houses)")
	_look(cam, view_from, Vector3(at.x, gy + 1.0, at.y))
	await _settle(tree, caps, 20.0)

	# --- GPU: caps drawn against not drawn, in turning order -----------------------------------------------------------------
	RenderingServer.viewport_set_measure_render_time(rid, true)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	await _secs(tree, 1.0)
	var diffs: Array = []
	var on_ms: Array = []
	var off_ms: Array = []
	for k in 6:
		var a := 0.0
		var b := 0.0
		for half in 2:
			var show := (half == 0) == (k % 2 == 0)
			caps.set_shown(show)
			await _gpu_ms(tree, rid, 8)
			var ms: float = await _gpu_ms(tree, rid, 30)
			if show:
				a = ms
			else:
				b = ms
		on_ms.append(a)
		off_ms.append(b)
		diffs.append(a - b)
	caps.set_shown(true)
	diffs.sort()
	on_ms.sort()
	off_ms.sort()
	var gpu := (float(diffs[2]) + float(diffs[3])) * 0.5
	_ok(gpu <= GPU_MAX_MS, "GPU looking at the props: %+.2f ms with caps (median of 6 pairs, %.1f allowed; %.2f on, %.2f off; pairs %+.2f to %+.2f)" % [
			gpu, GPU_MAX_MS, float(on_ms[3]), float(off_ms[3]), float(diffs[0]), float(diffs[-1])])

	# --- walking -----------------------------------------------------------------------------------------------------------------
	var dir := Vector2(0.0, -1.0)
	var start := at + Vector2(0.0, WALK_M * 0.5)
	caps.set_enabled(false)
	await _secs(tree, 1.5)
	var off: Array = await _walk(tree, loader, cam, start, dir)
	caps.set_enabled(true)
	_look(cam, Vector3(start.x, _gy(loader, start) + 1.7, start.y), Vector3(start.x, _gy(loader, start) + 1.2, start.y - 20.0))
	await _settle(tree, caps, 30.0)
	var on: Array = await _walk(tree, loader, cam, start, dir)
	var p99_on := float(on[int(float(on.size()) * 0.99)])
	var p99_off := float(off[int(float(off.size()) * 0.99)])
	print("snow-caps   walking %d m: median %.1f / %.1f ms, 99th %.1f / %.1f ms, worst %.1f / %.1f ms (caps on / off)" % [
			int(WALK_M), float(on[on.size() / 2]), float(off[off.size() / 2]), p99_on, p99_off, float(on[-1]), float(off[-1])])
	_ok(p99_on - p99_off <= WALK_TAIL_MAX_MS, "walking: the slow frames are %+.1f ms with caps (%.1f allowed)" % [p99_on - p99_off, WALK_TAIL_MAX_MS])
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	_look(cam, view_from, Vector3(at.x, gy + 1.0, at.y))

	# --- off -----------------------------------------------------------------------------------------------------------------------
	caps.set_enabled(false)
	await _secs(tree, 1.5)
	var off_st := caps.state()
	_ok(not bool(off_st["on"]) and int(off_st["caps"]) == 0 and caps.get_child_count() == 0 and int(off_st["queued"]) == 0,
			"switched off: no cap, no node, nothing queued")
	caps.set_enabled(true)
	if xw != null:
		xw.call("clear_forced")
	(snow as SnowRuntime).set_bands_enabled(false)
	_date(main, "2024-7-15")
	await _secs(tree, 4.0)
	var july := caps.state()
	if float(main.call("get_snow_depth_m")) < 0.05:
		_ok(not bool(july["on"]) and caps.get_child_count() == 0 and not bool(july["busy"]), "in July, with no snow: asleep, no node, nothing being made")
	else:
		print("snow-caps   snow still lies here in July (%.2f m): the no-snow case is not tested on this world" % float(main.call("get_snow_depth_m")))
	(snow as SnowRuntime).set_bands_enabled(true)
