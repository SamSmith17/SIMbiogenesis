extends RefCounted

## What lies under a roof has no snow (F-051 Phase 4a) on a REAL world (sandbox, windowed, about two minutes):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/snow_cover_check.gd -Label snow_cover -Timeout 1200
## Run it on a mountain world too. UI hidden, a clear sky, the realistic style, the clock held on a date with
## snow (SCV_DATE=Y-M-D names one; with none in this world's weather the map is asked for all the same and the
## pictures are left out). A carport 8 x 8 m is stood on open ground near by. It asserts:
##   - both ground shaders compile;
##   - under the carport no open sky, on its roof and 3 m outside open sky, its height right to 0.1 m;
##   - the plain map says the same at every one of those points;
##   - in the picture the ground under it is bare with the map and white without, 6 m outside it is the same;
##   - standing still makes no new map, a step under 8 m none, a longer one exactly one;
##   - the player's camera, the rain's roof field and a sun and shade study read as before;
##   - switched off, every layer is what it was and nothing is published; in July there is no map;
##   - the frames round a new map: the median at most +3 ms, the slowest tenth under +8 ms, here and at the most
##     built-up spot. If only these fail, set SnowCoverMap.GPU_MAP to false.
## Shots under user://screenshots/snow_cover/. Prints one `snow-cover PASS|FAIL: ...` line per assertion.

const Spike := preload("res://tools/diag/snow_cover_spike.gd")
const SHADERS := ["res://core/terrain/terrain_detail.gdshader", "res://core/terrain/terrain_detail_no_sdfgi.gdshader"]
const DATES := ["2024-4-10", "2019-2-26", "2021-2-13", "2022-12-3", "2024-1-14"]
const ROOT_DIR := "user://screenshots/snow_cover"
var DIR := ROOT_DIR
const CLAIM := "snow_cover_check"
const HALF := 4.0
const TURN_DEG := 25.0
const NEAR_FRAMES := 8
const COST_ROUNDS := 40
const MEDIAN_MAX_MS := 3.0
const WORST_MAX_MS := 8.0

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("snow-cover %s: %s" % ["PASS" if cond else "FAIL", what])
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


## Until the map is made and nothing waits (a second first, for it to notice).
func _settle(tree: SceneTree, cover: SnowCoverMap) -> bool:
	await _secs(tree, 1.0)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 25000:
		if cover.settled() and float((cover.state()["rect"] as Vector4).w) > 0.5:
			await _secs(tree, 0.6)
			if cover.settled():
				return true
		await tree.process_frame
	return false


func _worst(tree: SceneTree, frames: int) -> float:
	var w := 0.0
	var last := Time.get_ticks_usec()
	for i in frames:
		await tree.process_frame
		var now := Time.get_ticks_usec()
		w = maxf(w, float(now - last) / 1000.0)
		last = now
	return w


func _layers(main: Node) -> Dictionary:
	var out := {}
	for g: Node in main.get_node("Terrain").find_children("*", "GeometryInstance3D", true, false):
		out[g.get_instance_id()] = (g as GeometryInstance3D).layers
	return out


## Open, level ground with nothing over it: the middle of a 20 m square near `eye`.
## The first level spot; on a hillside the flattest free one (the carport's posts reach 0.5 m into the ground).
func _open_ground(loader: Node, cover: SnowCoverMap, eye: Vector2) -> Vector2:
	var best := Vector2.INF
	var best_fall := 3.0
	for k in range(6, 260):
		var at := eye + Vector2.from_angle(float(k) * 2.39996) * 5.5 * sqrt(float(k))
		var lo := INF
		var hi := -INF
		var free := true
		for i in 25:
			var p := at + Vector2(float(i % 5) - 2.0, float(i / 5) - 2.0) * 4.0
			var y := float(loader.call("ground_height_at", p.x, p.y))
			lo = minf(lo, y)
			hi = maxf(hi, y)
			free = free and cover.top_at(p.x, p.y) <= SnowCoverMap.NONE
		if free and hi - lo < 1.2:
			return at
		if free and hi - lo < best_fall:
			best_fall = hi - lo
			best = at
	if best.is_finite():
		print("snow-cover   no level spot near by: the carport stands where the ground falls %.1f m over 16 m" % best_fall)
	return best


func _carport(main: Node, loader: Node, at: Vector2) -> Node3D:
	var terrain := main.get_node("Terrain")
	var props := terrain.get_node_or_null("PlacedProps")
	if props == null:
		props = Node3D.new()
		props.name = "PlacedProps"
		terrain.add_child(props)
	var c := Node3D.new()
	c.name = "SnowCheckCarport"
	props.add_child(c)
	c.global_transform = Transform3D(Basis(Vector3.UP, deg_to_rad(TURN_DEG)), Vector3(at.x, float(loader.call("ground_height_at", at.x, at.y)), at.y))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.45, 0.33, 0.24)
	for k in 5:
		var mi := MeshInstance3D.new()
		var b := BoxMesh.new()
		b.size = Vector3(HALF * 2.0, 0.15, HALF * 2.0) if k == 0 else Vector3(0.15, 4.0, 0.15)
		mi.mesh = b
		mi.material_override = mat
		c.add_child(mi)
		mi.position = Vector3(0.0, 3.5, 0.0) if k == 0 else Vector3((HALF - 0.1) * (1.0 if k & 1 else -1.0), 1.5, (HALF - 0.1) * (1.0 if k > 2 else -1.0))
	return c


func _points(loader: Node, port: Node3D) -> Dictionary:
	var out := {"under": [], "roof": [], "outside": []}
	for o: Vector2 in [Vector2.ZERO, Vector2(2, 2), Vector2(-2, 2), Vector2(2, -2), Vector2(-2, -2)]:
		var p := port.global_transform * Vector3(o.x, 0.0, o.y)
		out["under"].append(Vector3(p.x, float(loader.call("ground_height_at", p.x, p.z)), p.z))
		out["roof"].append(port.global_transform * Vector3(o.x, 3.575, o.y))
	for o: Vector2 in [Vector2(7, 0), Vector2(-7, 0), Vector2(0, 7), Vector2(0, -7)]:
		var p := port.global_transform * Vector3(o.x, 0.0, o.y)
		out["outside"].append(Vector3(p.x, float(loader.call("ground_height_at", p.x, p.z)), p.z))
	return out


func _carport_open(cover: SnowCoverMap, pts: Dictionary, how: String) -> void:
	var worst := {"under": 0.0, "roof": 1.0, "outside": 1.0}
	for k: String in pts:
		for p: Vector3 in pts[k]:
			worst[k] = maxf(worst[k], cover.open_at(p)) if k == "under" else minf(worst[k], cover.open_at(p))
	_ok(worst["under"] < 0.1, "%s: under the carport no open sky (%.2f)" % [how, worst["under"]])
	_ok(worst["roof"] > 0.9, "%s: on its roof there is (%.2f)" % [how, worst["roof"]])
	_ok(worst["outside"] > 0.9, "%s: and 3 m outside it (%.2f)" % [how, worst["outside"]])


## Mean brightness of the picture round where a world point is seen, 0..1.
func _luma_at(img: Image, cam: Camera3D, p: Vector3) -> float:
	var v := cam.get_viewport().get_visible_rect().size
	var c := cam.unproject_position(p) / v * Vector2(img.get_size())
	var sum := 0.0
	var n := 0
	for y in range(-12, 13, 3):
		for x in range(-12, 13, 3):
			var q := Vector2i(c) + Vector2i(x, y)
			if q.x >= 0 and q.y >= 0 and q.x < img.get_width() and q.y < img.get_height():
				sum += img.get_pixelv(q).get_luminance()
				n += 1
	return sum / float(maxi(n, 1))


func _shot(tree: SceneTree, main: Node, name: String) -> Image:
	await _secs(tree, 1.2)
	var img := main.get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [DIR, name])
	return img


func _look(cam: Camera3D, from: Vector3, to: Vector3) -> void:
	cam.global_transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)


## The mean energy a small study measures here, NAN when it failed.
func _study(tree: SceneTree, main: Node, at: Vector2) -> float:
	var ov := SolarAccessOverlay.new()
	main.add_child(ov)
	var st := SolarAccessStudy.new()
	main.add_child(st)
	var why := st.start(main, {"size_m": 40.0, "cell_m": 0.5, "period": "day", "clouds": false, "accuracy": 0, "trees": false}, ov, at)
	var t0 := Time.get_ticks_msec()
	while why.is_empty() and st.is_running() and Time.get_ticks_msec() - t0 < 60000:
		await tree.process_frame
	var out := NAN
	if st.result != null:
		out = float(st.result.stats.get("mean", NAN))
	else:
		print("snow-cover   the study did not finish: %s" % why)
	st.cancel()
	st.queue_free()
	ov.queue_free()
	await tree.process_frame
	return out


## The longest of the few frames round a redraw against the longest of as many frames with none, in turns.
## The world has hitches of its own, so the slowest tenth is compared, not the one worst frame.
func _cost(tree: SceneTree, cover: SnowCoverMap, name: String) -> void:
	var made: Array = []
	var idle: Array = []
	for i in COST_ROUNDS + 1:
		var none := await _worst(tree, NEAR_FRAMES)
		await _secs(tree, 0.15)
		cover.redraw_now()
		var one := await _worst(tree, NEAR_FRAMES)
		await _secs(tree, 0.15)
		if i > 0:
			made.append(one)
			idle.append(none)
	made.sort()
	idle.sort()
	var st := cover.state()
	print("snow-cover   %s: %d structures, %d parts + %d stand-ins, %d surfaces drawn, %d left out" % [name, st["units"], st["parts"], st["stands"], st["draws"], st["left_out"]])
	var mid := made.size() / 2
	var slow := int(float(made.size()) * 0.9)
	var med := float(made[mid]) - float(idle[mid])
	var tail := float(made[slow]) - float(idle[slow])
	_ok(med <= MEDIAN_MAX_MS and tail < WORST_MAX_MS, "%s: the frames round a new map cost %+.2f ms (median, %.0f allowed), %+.2f in the slowest tenth (under %.0f); worst seen %.1f with a new map, %.1f without; %d rounds" % [
			name, med, MEDIAN_MAX_MS, tail, WORST_MAX_MS, made[-1], idle[-1], made.size()])


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var snow: Node = loader.call("snow") if loader != null and loader.has_method("snow") else null
	var cover: SnowCoverMap = snow.get("cover") if snow != null else null
	_ok(cover != null, "this is a TerrainLoader map with a cover map")
	if cover == null:
		return {"ok": false, "fails": _fails}
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--world="):
			DIR = ROOT_DIR + "/" + arg.trim_prefix("--world=")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	var broken: Array = []
	for path: String in SHADERS:
		var s := load(path) as Shader
		if s == null or RenderingServer.get_shader_parameter_list(s.get_rid()).size() < 6:
			broken.append(path.get_file())
	_ok(broken.is_empty(), "both ground shaders compile (%s)" % str(broken))

	var ts0 := float(main.get("time_scale"))
	var style0 := RenderStylePrefs.style()
	var was := "%d-%d-%d" % [int(main.get("year")), int(main.get("month")), int(main.get("day"))]
	var hour := float(main.get("day_time"))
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
	var src_was := [src.global_transform, src.cull_mask, src.fov]
	var cam := Camera3D.new()
	cam.fov = 70.0
	cam.far = src.far
	cam.near = src.near
	main.add_child(cam)
	cam.global_position = eye
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var vsync := DisplayServer.window_get_vsync_mode()

	await _checks(tree, main, loader, snow, cover, cam, eye)

	_ok(src.global_transform == src_was[0] and src.cull_mask == src_was[1] and src.fov == src_was[2], "the player's camera is as it was")
	cover.mode_override = ""
	cover.filter_on = true
	cover.set_enabled(true)
	snow.set("force_on", false)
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
	print("snow-cover: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


func _checks(tree: SceneTree, main: Node, loader: Node, snow: Node, cover: SnowCoverMap, cam: Camera3D, eye: Vector3) -> void:
	# --- a date with snow, and what the layers are with no map ------------------------------------------------
	cover.set_enabled(false)
	var named := OS.get_environment("SCV_DATE")
	var snowy := ""
	for ds: String in ([named] if named != "" else DATES):
		_date(main, ds)
		var tw := Time.get_ticks_msec()
		while float(main.call("get_snow_depth_m")) < 0.05 and Time.get_ticks_msec() - tw < 9000:
			await _secs(tree, 0.4)
		if float(main.call("get_snow_depth_m")) >= 0.05:
			snowy = ds
			break
	print("snow-cover   %s" % ("%s, %.2f m of snow" % [snowy, float(main.call("get_snow_depth_m"))] if snowy != "" else "no snow on any of the dates: the map is asked for, the pictures left out"))
	snow.set("force_on", snowy == "")
	await _secs(tree, 1.0)
	var bare := _layers(main)
	var held := 0
	for id: int in bare:
		held += 1 if (int(bare[id]) & SnowCoverMap.LAYER) != 0 else 0
	_ok(held == 0 and (cover.state()["rect"] as Vector4).w == 0.0, "switched off, nothing is on the cover layer and nothing is published")

	# --- the drawn map ---------------------------------------------------------------------------------------------
	var gpu := SnowCoverGpu.available()
	cover.mode_override = "gpu" if gpu else "cpu"
	cover.set_enabled(true)
	var made := await _settle(tree, cover)
	var st := cover.state()
	print("snow-cover   %s" % str(st))
	_ok(made and str(st["error"]) == "" and st["mode"] == cover.mode_override, "the map is made (%s)" % st["mode"])
	if not made:
		return
	var at := _open_ground(loader, cover, Vector2(eye.x, eye.z))
	_ok(at.is_finite(), "open ground for the carport near by")
	if not at.is_finite():
		return
	var port := _carport(main, loader, at)
	var gy := port.global_position.y
	cam.global_position = Vector3(at.x, gy + 3.0, at.y) + port.global_basis * Vector3(0.0, 0.0, 9.0)
	await _settle(tree, cover)
	var pts := _points(loader, port)
	_carport_open(cover, pts, "drawn from above" if gpu else "plain")
	var top := cover.top_at(at.x, at.y)
	_ok(absf(top - (gy + 3.575)) < 0.1, "its height reads %.2f m over the ground (3.58)" % (top - gy))

	# --- standing still, a small step, a long one --------------------------------------------------------------------
	var o := SnowCoverMap.origin_for(Vector2(cam.global_position.x, cam.global_position.z)) + Vector2.ONE * SnowCoverMap.WINDOW_M * 0.5
	cam.global_position = Vector3(o.x, gy + 3.0, o.y)
	await _settle(tree, cover)
	var r0 := int(cover.state()["renders"])
	await _secs(tree, 4.0)
	_ok(int(cover.state()["renders"]) == r0, "standing still 4 s makes no new map (%d)" % (int(cover.state()["renders"]) - r0))
	cam.global_position += Vector3(6.0, 0.0, 0.0)
	await _secs(tree, 2.0)
	_ok(int(cover.state()["renders"]) == r0, "nor does a step of 6 m (%d)" % (int(cover.state()["renders"]) - r0))
	cam.global_position += Vector3(6.0, 0.0, 0.0)
	await _settle(tree, cover)
	var more := int(cover.state()["renders"]) - r0
	_ok(more >= 1 and more <= 2, "12 m does: %d (a second one when a structure came into the window)" % more)

	# --- the pictures ---------------------------------------------------------------------------------------------------
	if snowy != "":
		# A tree between the eye and the spot would be measured in its place.
		loader.call("set_vegetation_hidden_transient", true)
		var under: Vector3 = pts["under"][0]
		var out: Vector3 = port.global_transform * Vector3(0.0, 0.0, 9.0)
		out.y = float(loader.call("ground_height_at", out.x, out.z))
		var from := port.global_transform * Vector3(2.0, 0.0, 14.0)
		from.y = maxf(float(loader.call("ground_height_at", from.x, from.z)), gy) + 1.7
		_look(cam, from, under.lerp(out, 0.4))
		await _settle(tree, cover)
		var on: Image = await _shot(tree, main, "carport_map")
		cover.set_enabled(false)
		var off: Image = await _shot(tree, main, "carport_no_map")
		cover.set_enabled(true)
		await _settle(tree, cover)
		var a := [_luma_at(on, cam, under), _luma_at(off, cam, under), _luma_at(on, cam, out), _luma_at(off, cam, out)]
		_ok(a[0] < a[1] - 0.04, "in the picture the ground under it is bare: %.2f with the map, %.2f without" % [a[0], a[1]])
		_ok(absf(a[2] - a[3]) < 0.03, "and 5 m outside it is the same (%.2f, %.2f)" % [a[2], a[3]])
		_look(cam, Vector3(at.x + 25.0, gy + 30.0, at.y + 25.0), Vector3(at.x, gy, at.y))
		await _settle(tree, cover)
		await _shot(tree, main, "from_above")
		loader.call("set_vegetation_hidden_transient", false)

	# --- the plain map says the same -----------------------------------------------------------------------------------
	if gpu:
		await _settle(tree, cover)
		var drawn := cover.heights()
		var rect_a: Vector4 = cover.state()["rect"]
		cover.mode_override = "cpu"
		await _settle(tree, cover)
		_ok((cover.state()["rect"] as Vector4).w == 2.0, "the plain map takes over (w 2)")
		_carport_open(cover, pts, "plain")
		var plain := cover.heights()
		if (cover.state()["rect"] as Vector4).x == rect_a.x and plain.size() == drawn.size():
			var both := 0
			var one := 0
			for i in drawn.size():
				var da := drawn[i] > SnowCoverMap.NONE
				var pa := plain[i] > SnowCoverMap.NONE
				both += 1 if da and pa else 0
				one += 1 if da != pa else 0
			print("snow-cover   the two maps over the whole window: %d texels in both, %d in one of them (shapes against boxes)" % [both, one])
		cover.mode_override = "gpu"
		await _settle(tree, cover)

	# --- what else looks down here ------------------------------------------------------------------------------------------
	var field: Node = null
	for n in main.find_children("RoofField", "", true, false):
		field = n
	if field != null:
		_ok(int(field.get("cull_mask")) == PrecipitationVfx.ROOF_FIELD_MASK, "the rain's roof field looks at the layers it did")
	r0 = int(cover.state()["renders"])
	var e_on: float = await _study(tree, main, at)
	_ok(cover.state()["mode"] != "off" and int(cover.state()["renders"]) == r0, "no new map while a sun study runs (%d)" % (int(cover.state()["renders"]) - r0))
	cover.set_enabled(false)
	await _secs(tree, 1.0)
	var after := _layers(main)
	var changed := 0
	for id: int in bare:
		if after.has(id) and after[id] != bare[id]:
			changed += 1
	_ok(changed == 0, "switched off, every part has the layers it had (%d of %d differ)" % [changed, bare.size()])
	var e_off: float = await _study(tree, main, at)
	_ok(is_finite(e_on) and absf(e_on - e_off) <= maxf(absf(e_off) * 0.005, 0.001), "a sun and shade study reads the same with the map and without (%.4f, %.4f)" % [e_on, e_off])

	# --- what a new map costs -----------------------------------------------------------------------------------------------------
	cover.set_enabled(true)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	cam.global_position = eye
	await _settle(tree, cover)
	await _secs(tree, 2.0)
	await _cost(tree, cover, "where the player stands")
	var d: Vector2 = Spike.dense_spot(main, Vector2(eye.x, eye.z))
	cam.global_position = Vector3(d.x, float(loader.call("ground_height_at", d.x, d.y)) + 2.0, d.y)
	await _settle(tree, cover)
	await _secs(tree, 2.0)
	await _cost(tree, cover, "the most built-up spot")
	# The same place with every part, to see what leaving the small ones out saves.
	cover.set_enabled(false)
	await _secs(tree, 0.7)
	cover.filter_on = false
	cover.set_enabled(true)
	await _settle(tree, cover)
	print("snow-cover   the same with every part: %d surfaces" % int(cover.state()["draws"]))
	cover.set_enabled(false)
	await _secs(tree, 0.7)
	cover.filter_on = true

	# --- midsummer --------------------------------------------------------------------------------------------------------------------
	snow.set("force_on", false)
	cover.set_enabled(true)
	_date(main, "2024-7-15")
	cam.global_position = eye
	await _secs(tree, 4.0)
	var bands: Node = snow.get("bands")
	if float(main.call("get_snow_depth_m")) > 0.0 or bands != null and bool(bands.call("on")) and float(bands.call("depth_at_y", eye.y + 40.0)) > 0.0:
		print("snow-cover   there is snow here in July too: that part is left out")
	else:
		st = cover.state()
		_ok(st["mode"] == "off" and (st["rect"] as Vector4).w == 0.0 and int(st["units"]) == 0, "in July there is no map and nothing on its layer")
	port.queue_free()
