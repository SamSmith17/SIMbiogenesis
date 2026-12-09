extends SceneTree

## Tornado look studio (F-048 slice 6b; WINDOWED, not a selftest; point APPDATA at a scratch folder).
## The game's own sky (as cloud_look_diag.gd reads it) over a flat ground, a storm deck with the
## supercell's tower, and one TornadoView. Shoots a set of views as one contact sheet and also each
## view on its own (--each), and can time the GPU with the tornado on and off (--gpu).
##   Godot --path . --windowed --resolution 1280x720 --script tools/diag/tornado_look_diag.gd -- --out=<png>
##     [--only=far8,mid3,near800,near150,rope,wedge,dusk] [--cell=640x360] [--each=<dir>]
##     [--gpu] [--tier=2] [--deck=cb_anvil|ns_rain|sc_overcast] [--t=<cosmetic s>]

const SCENE := "res://scenes/maps/generated_location.tscn"
const STORM_DIR := Vector2(0.3162, -0.9487)

## name -> {q, rm, vmax, d (m from the camera), pitch, fov, sun_alt, yaw (deg the tornado is off the view's middle)}
const CASES := {
	"far8": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 8000.0, "pitch": 3.5, "fov": 55.0, "sun_alt": 40.0, "yaw": -6.0},
	"mid3": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 3000.0, "pitch": 13.0, "fov": 62.0, "sun_alt": 40.0, "yaw": -5.0},
	"far5": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 5000.0, "pitch": 6.0, "fov": 55.0, "sun_alt": 40.0, "yaw": -6.0},
	"mid1500": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 1500.0, "pitch": 18.0, "fov": 68.0, "sun_alt": 40.0, "yaw": -5.0},
	"near300": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 300.0, "pitch": 30.0, "fov": 80.0, "sun_alt": 40.0, "yaw": 6.0},
	"near800": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 800.0, "pitch": 26.0, "fov": 75.0, "sun_alt": 40.0, "yaw": -4.0},
	"near150": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 150.0, "pitch": 30.0, "fov": 80.0, "sun_alt": 40.0, "yaw": 8.0},
	"rope": {"q": 0.9, "rm": 60.0, "vmax": 55.0, "d": 3000.0, "pitch": 13.0, "fov": 62.0, "sun_alt": 40.0, "yaw": -5.0},
	"forming": {"q": 0.04, "rm": 60.0, "vmax": 55.0, "d": 3000.0, "pitch": 13.0, "fov": 62.0, "sun_alt": 40.0, "yaw": -5.0},
	"ef0": {"q": 0.5, "rm": 22.0, "vmax": 32.0, "d": 3000.0, "pitch": 13.0, "fov": 62.0, "sun_alt": 40.0, "yaw": -5.0},
	"wedge": {"q": 0.5, "rm": 230.0, "vmax": 85.0, "d": 3000.0, "pitch": 13.0, "fov": 62.0, "sun_alt": 40.0, "yaw": -5.0},
	"photo": {"q": 0.45, "rm": 45.0, "vmax": 50.0, "d": 2400.0, "pitch": 17.0, "fov": 38.0, "sun_alt": 40.0, "yaw": 3.0},
	"far20": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 20000.0, "pitch": 5.0, "fov": 50.0, "sun_alt": 40.0, "yaw": -4.0, "far": 40000.0},
	"far8w": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 8000.0, "pitch": 9.0, "fov": 62.0, "sun_alt": 40.0, "yaw": -6.0},
	"under": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 1200.0, "pitch": 55.0, "fov": 85.0, "sun_alt": 40.0, "yaw": -4.0},
	"photo_dusk": {"q": 0.45, "rm": 45.0, "vmax": 50.0, "d": 2400.0, "pitch": 17.0, "fov": 38.0, "sun_alt": 5.0, "yaw": 3.0},
	"sq20": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 20000.0, "pitch": 7.0, "fov": 62.0, "sun_alt": 40.0, "yaw": 0.0, "line": true},
	"sq5": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 5000.0, "pitch": 14.0, "fov": 70.0, "sun_alt": 40.0, "yaw": 0.0, "line": true},
	"sq5_dusk": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 5000.0, "pitch": 14.0, "fov": 70.0, "sun_alt": 5.0, "yaw": 0.0, "line": true},
	"sq_in": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": -6000.0, "pitch": 18.0, "fov": 75.0, "sun_alt": 40.0, "yaw": 0.0, "line": true},
	"dusk": {"q": 0.5, "rm": 60.0, "vmax": 55.0, "d": 3000.0, "pitch": 13.0, "fov": 62.0, "sun_alt": 4.0, "yaw": -5.0},
}

var _out := "user://tornado_look.png"
var _only: Array = ["far8", "mid3", "near800", "near150", "rope", "forming", "ef0", "wedge", "dusk"]
var _cell := Vector2i(640, 360)
var _each := ""
var _gpu := false
var _tier := 2
var _deck_name := "storm"
var _t_fx := 12.0
## --solo=<funnel|wall|debris>: only that part, drawn 4x bright (where it is).
var _solo := ""
## --base=0: without the storm's dark base in the sky (StormBase).
var _base := true
## --gpu-base: times the sky with the storm's base on and off (12 alternations at 1920x1080).
var _gpu_base := false


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(6)
		elif a.begins_with("--only="):
			_only = Array(a.substr(7).split(",", false))
		elif a.begins_with("--each="):
			_each = a.substr(7)
		elif a == "--gpu":
			_gpu = true
		elif a.begins_with("--tier="):
			_tier = int(a.substr(7))
		elif a.begins_with("--deck="):
			_deck_name = a.substr(7)
		elif a == "--gpu-base":
			_gpu_base = true
		elif a.begins_with("--base="):
			_base = a.substr(7) != "0"
		elif a.begins_with("--solo="):
			_solo = a.substr(7)
		elif a.begins_with("--t="):
			_t_fx = float(a.substr(4))
		elif a.begins_with("--cell="):
			var wh := a.substr(7).split("x")
			if wh.size() == 2:
				_cell = Vector2i(int(wh[0]), int(wh[1]))
	_run.call_deferred()


func _game_environment() -> Environment:
	var ps := load(SCENE) as PackedScene
	if ps == null:
		return null
	var st := ps.get_state()
	for i in st.get_node_count():
		if str(st.get_node_type(i)) != "WorldEnvironment":
			continue
		for j in st.get_node_property_count(i):
			if str(st.get_node_property_name(i, j)) == "environment":
				return st.get_node_property_value(i, j) as Environment
	return null


func _run() -> void:
	var src := _game_environment()
	if src == null or src.sky == null or not (src.sky.sky_material is ShaderMaterial):
		push_error("tornado_look_diag: no sky material")
		quit(1)
		return
	root.size = _cell
	var env := src.duplicate() as Environment
	env.sky = src.sky.duplicate() as Sky
	var mat := (src.sky.sky_material as ShaderMaterial).duplicate() as ShaderMaterial
	env.sky.sky_material = mat
	env.volumetric_fog_enabled = false
	env.sdfgi_enabled = false
	env.ssao_enabled = false
	env.ssil_enabled = false
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.00007
	env.fog_sky_affect = 0.0
	env.fog_aerial_perspective = 0.0
	var world := Node3D.new()
	root.add_child(world)
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var sun := DirectionalLight3D.new()
	world.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(60000.0, 60000.0)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.20, 0.23, 0.15)
	gm.roughness = 1.0
	ground.material_override = gm
	world.add_child(ground)
	_trees(world)
	var cam := Camera3D.new()
	cam.far = 20000.0
	world.add_child(cam)
	cam.current = true
	var layer := CanvasLayer.new()
	root.add_child(layer)
	var tag := Label.new()
	tag.position = Vector2(8, 6)
	tag.add_theme_font_size_override("font_size", 15)
	tag.add_theme_color_override("font_outline_color", Color.BLACK)
	tag.add_theme_constant_override("outline_size", 5)
	layer.add_child(tag)

	var noise := CloudNoise3D.make_texture(CloudNoise3D.build_images())
	mat.set_shader_parameter("cloud_noise3d", noise)
	var view := TornadoView.new()
	world.add_child(view)
	view.set_noise(noise)

	var sheet := Image.create(_only.size() * _cell.x if _only.size() <= 3 else 3 * _cell.x,
		ceili(_only.size() / 3.0) * _cell.y if _only.size() > 3 else _cell.y, false, Image.FORMAT_RGBA8)
	if _each != "":
		DirAccess.make_dir_recursive_absolute(_each)
	for i in _only.size():
		var nm := str(_only[i])
		var c: Dictionary = CASES[nm]
		var sun_alt := float(c["sun_alt"])
		# The sun behind and to the left of the camera, as in the photo (the funnel's left side lit).
		var to_sun := Vector3(-0.55, 0.0, 0.83).normalized() * cos(deg_to_rad(sun_alt)) + Vector3.UP * sin(deg_to_rad(sun_alt))
		to_sun = to_sun.normalized()
		var sin_alt := sin(deg_to_rad(sun_alt))
		sun.look_at_from_position(Vector3.ZERO, -to_sun, Vector3.UP)
		sun.light_color = DaylightModel.direct_color(sin_alt)
		sun.light_energy = clampf(DaylightModel.direct_fraction(sin_alt) * DaylightModel.SUN_ZENITH_GAIN * 0.6, 0.0, 8.0)
		var sky_light := DaylightModel.sky_light(sin_alt)
		var haze := Color(0.6, 0.64, 0.7) * lerpf(0.35, 1.0, sky_light)
		if sun_alt < 8.0:
			haze = Color(0.5, 0.45, 0.47) * lerpf(0.35, 1.0, sky_light)
		env.fog_light_color = haze
		WaterLook.push_globals(WaterLook.sky_colors(Color(0.32, 0.5, 0.78), haze, sky_light, 0.8), 0.0, Vector4.ZERO)
		var d := float(c["d"])
		var at := Vector3(0.0, 0.0, -d)
		view.position = at
		# The sky: the deck and the supercell's tower over the tornado, ahead and to its left.
		var deck := _deck(at)
		var u: Dictionary = CloudDeck.to_uniforms(deck, 0.0)
		for k in u:
			mat.set_shader_parameter(k, u[k])
		mat.set_shader_parameter("cloud_detail", _tier)
		mat.set_shader_parameter("cloud_ground_y", 0.0)
		var total := float(deck.get("total_cover", 0.0))
		mat.set_shader_parameter("clouds_cutoff", 1.0 - total)
		mat.set_shader_parameter("clouds_weight", 0.5)
		mat.set_shader_parameter("cirrus_amount", 0.0)
		# The storm's dark base: the supercell moves away and a little to the right; a line comes at us.
		var is_line := bool(c.get("line", false))
		var fp := {}
		if _base:
			fp = StormBase.line_fp(Vector2(0.0, at.z), Vector2(0.0, 1.0), 100000.0, 1.0) if is_line 				else StormBase.round_fp(Vector2(at.x, at.z), STORM_DIR, false, 1.0)
		_set_base(fp)
		view.visible = not is_line
		cam.far = float(c.get("far", 20000.0))
		var lk := TornadoLook.shape(float(c["q"]), float(c["rm"]), float(c["vmax"]), Vector2(8.0, -10.0), 7)
		var light := {"sun_dir": to_sun, "sun_col": Vector3(sun.light_color.r, sun.light_color.g, sun.light_color.b) * sun.light_energy,
			"sun_vis": 0.15 if sun_alt > 8.0 else 0.5, "haze_density": env.fog_density,
			"haze_col": Vector3(haze.srgb_to_linear().r, haze.srgb_to_linear().g, haze.srgb_to_linear().b), "exposure": 1.0, "quality": [0.5, 0.75, 1.0, 1.4][clampi(_tier, 0, 3)],
			"min_px_r": 1.2 * 2.0 * tan(deg_to_rad(float(c["fov"])) * 0.5) / float(_cell.y)}
		view.apply(lk, _t_fx, light)
		if _solo != "":
			for k2: String in TornadoView.PARTS:
				(view.get_node(k2.capitalize()) as Node3D).visible = k2 == _solo
			view.material(_solo).set_shader_parameter("exposure", 4.0)
		var eye := Vector3(0.0, 1.7, 0.0)
		var yaw := deg_to_rad(float(c["yaw"]))
		var fwd := Vector3(-sin(yaw), 0.0, -cos(yaw))
		var pitch := deg_to_rad(float(c["pitch"]))
		var dir := (fwd * cos(pitch) + Vector3.UP * sin(pitch)).normalized()
		cam.fov = float(c["fov"])
		cam.global_position = eye
		cam.look_at(eye + dir * 100.0, Vector3.UP)
		tag.text = "%s · q %.2f · r0 %d m · %d m · sun %d°" % [nm, float(c["q"]), int(lk["r0"]), int(d), int(sun_alt)]
		for _f in 5:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		if img.get_size() != _cell:
			img.resize(_cell.x, _cell.y, Image.INTERPOLATE_BILINEAR)
		if _each != "":
			img.save_png("%s/%s.png" % [_each, nm])
		sheet.blit_rect(img, Rect2i(Vector2i.ZERO, _cell), Vector2i((i % 3) * _cell.x, (i / 3) * _cell.y))
		if _gpu:
			await _time_gpu(view, nm, tag)
		if _gpu_base and not fp.is_empty():
			await _time_gpu_base(fp, nm, tag)
	sheet.save_png(_out)
	print("tornado_look_diag: wrote %s" % _out)
	quit(0)


func _set_base(fp: Dictionary) -> void:
	var g := StormBase.to_globals(fp)
	RenderingServer.global_shader_parameter_set(&"storm_base_a", g[0])
	RenderingServer.global_shader_parameter_set(&"storm_base_b", g[1])
	RenderingServer.global_shader_parameter_set(&"storm_base_c", g[2])


## The deck the game shows near a tornado: a low dark base and the supercell's tower.
func _deck(at: Vector3) -> Dictionary:
	var deck := CloudDeck.preset(_deck_name)
	if _deck_name == "storm":
		deck = {"layers": [CloudDeck._layer(CloudDeck.Genus.CB, 1000.0, 10500.0, 0.85, CloudDeck.Org.TOWERS, 105)],
			"source": "forced", "inferred": false, "total_cover": 0.85}
	var cells: Array = []
	var cell := CloudDeck.storm_cell(CloudDeck.Genus.CB, 1.0, 7, 4096, 1000.0, 11500.0, 1.0)
	if not cell.is_empty():
		var right := Vector2(-STORM_DIR.y, STORM_DIR.x)
		var cp := Vector2(at.x, at.z) + STORM_DIR * 3000.0 - right * 3000.0
		cell["x_m"] = cp.x
		cell["z_m"] = cp.y
		cells.append(cell)
	deck["cells"] = cells
	for l: Dictionary in deck.get("layers", []):
		l["base_m"] = minf(float(l["base_m"]), 1000.0)
	return deck


## A few trees for scale, as in the photo.
func _trees(world: Node3D) -> void:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.07, 0.09, 0.06)
	for p: Vector3 in [Vector3(-240.0, 0.0, -900.0), Vector3(380.0, 0.0, -1400.0), Vector3(-60.0, 0.0, -2200.0)]:
		var crown := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 7.0
		sm.height = 10.0
		crown.mesh = sm
		crown.material_override = m
		crown.position = p + Vector3(0, 9.0, 0)
		world.add_child(crown)
		var trunk := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.5
		cm.bottom_radius = 0.7
		cm.height = 6.0
		trunk.mesh = cm
		trunk.material_override = m
		trunk.position = p + Vector3(0, 3.0, 0)
		world.add_child(trunk)


func _time_gpu(view: TornadoView, nm: String, tag: Label) -> void:
	var rid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var old := root.size
	root.size = Vector2i(1920, 1080)
	tag.visible = false
	var on_ms: Array = []
	var off_ms: Array = []
	for rep in 6:
		for state in [true, false]:
			view.visible = state
			for _f in 8:
				await process_frame
			var acc := 0.0
			for _f in 12:
				await process_frame
				acc += RenderingServer.viewport_get_measured_render_time_gpu(rid)
			(on_ms if state else off_ms).append(acc / 12.0)
	view.visible = true
	on_ms.sort()
	off_ms.sort()
	var diffs: Array = []
	for k in on_ms.size():
		diffs.append(float(on_ms[k]) - float(off_ms[k]))
	print("tornado-gpu %s: on %.3f ms off %.3f ms (+%.3f, medians of 6 at 1920x1080; sorted pairs differ %+.3f .. %+.3f)" % [nm, on_ms[3], off_ms[3], float(on_ms[3]) - float(off_ms[3]), diffs.min(), diffs.max()])
	# Each part alone (which one costs what).
	var parts := {}
	for key: String in TornadoView.PARTS:
		for k2: String in TornadoView.PARTS:
			(view.get_node(k2.capitalize()) as Node3D).set_meta("was", (view.get_node(k2.capitalize()) as Node3D).visible)
		for k2: String in TornadoView.PARTS:
			(view.get_node(k2.capitalize()) as Node3D).visible = (k2 == key) and bool((view.get_node(k2.capitalize()) as Node3D).get_meta("was"))
		var acc := 0.0
		for _f in 8:
			await process_frame
		for _f in 16:
			await process_frame
			acc += RenderingServer.viewport_get_measured_render_time_gpu(rid)
		parts[key] = acc / 16.0 - float(off_ms[3])
		for k2: String in TornadoView.PARTS:
			(view.get_node(k2.capitalize()) as Node3D).visible = bool((view.get_node(k2.capitalize()) as Node3D).get_meta("was"))
	print("tornado-gpu %s parts: funnel %+.3f wall %+.3f debris %+.3f ms" % [nm, parts["funnel"], parts["wall"], parts["debris"]])
	root.size = old
	tag.visible = true


func _time_gpu_base(fp: Dictionary, nm: String, tag: Label) -> void:
	var rid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var old := root.size
	root.size = Vector2i(1920, 1080)
	tag.visible = false
	var on_ms: Array = []
	var off_ms: Array = []
	for rep in 12:
		for state in [true, false]:
			_set_base(fp if state else {})
			for _f in 8:
				await process_frame
			var acc := 0.0
			for _f in 12:
				await process_frame
				acc += RenderingServer.viewport_get_measured_render_time_gpu(rid)
			(on_ms if state else off_ms).append(acc / 12.0)
	_set_base(fp)
	var diffs: Array = []
	for k in on_ms.size():
		diffs.append(float(on_ms[k]) - float(off_ms[k]))
	diffs.sort()
	on_ms.sort()
	off_ms.sort()
	print("storm-base-gpu %s tier %d: on %.3f ms off %.3f ms; paired difference median %+.3f (%+.3f .. %+.3f), 12 alternations at 1920x1080" % [
		nm, _tier, on_ms[6], off_ms[6], (float(diffs[5]) + float(diffs[6])) * 0.5, diffs[1], diffs[10]])
	root.size = old
	tag.visible = true
