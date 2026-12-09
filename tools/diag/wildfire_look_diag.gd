extends SceneTree

## Wildfire look studio (F-048 slices 8b and 8c; WINDOWED, not a selftest; point APPDATA at a scratch
## folder). A synthetic fire solved by WildfireSpread on made-up ridged land, the game's own sky over a
## ground drawn with the game's terrain shader reading the fire's ground texture, one
## WildfirePlumeView and the flame cards. Shoots each view on its own and a contact sheet, and the
## photo-view beside the reference photo (--photo=<jpg>).
##   Godot --path . --windowed --resolution 1280x720 --script tools/diag/wildfire_look_diag.gd -- --out=<dir>
##     [--only=far20,photo8,mid2,low_sun,night,flames300,flames50,night_glow,scar] [--cell=960x540]
##     [--gpu] [--tier=2] [--t=<cosmetic s>] [--hours=<since ignition>] [--photo=<jpg>]

const SCENE := "res://scenes/maps/generated_location.tscn"

## name -> {d (m from the plume, south of it), h (eye over the ground), pitch, fov, sun_alt, yaw (deg the
## plume is off the view's middle), look: "plume" | "front" | "down"}
const CASES := {
	"far20": {"d": 20000.0, "h": 400.0, "pitch": 9.0, "fov": 50.0, "sun_alt": 45.0, "yaw": 0.0, "look": "plume"},
	"photo8": {"d": 22000.0, "h": 1200.0, "pitch": 14.0, "fov": 45.0, "sun_alt": 35.0, "yaw": 0.0, "look": "plume"},
	"cap": {"d": 22000.0, "h": 1200.0, "pitch": 15.5, "fov": 24.0, "sun_alt": 35.0, "yaw": 0.0, "look": "plume"},
	"mid2": {"d": 2500.0, "h": 120.0, "pitch": 32.0, "fov": 75.0, "sun_alt": 45.0, "yaw": 0.0, "look": "plume"},
	"low_sun": {"d": 13000.0, "h": 1500.0, "pitch": 19.0, "fov": 55.0, "sun_alt": 5.0, "yaw": 0.0, "look": "plume"},
	"night": {"d": 13000.0, "h": 1500.0, "pitch": 15.0, "fov": 55.0, "sun_alt": -18.0, "yaw": 0.0, "look": "plume"},
	"flames300": {"d": 300.0, "h": 30.0, "pitch": -2.0, "fov": 60.0, "sun_alt": 40.0, "yaw": 0.0, "look": "front"},
	"flames50": {"d": 50.0, "h": 4.0, "pitch": 2.0, "fov": 70.0, "sun_alt": 40.0, "yaw": 0.0, "look": "front"},
	"flames300n": {"d": 300.0, "h": 30.0, "pitch": -2.0, "fov": 60.0, "sun_alt": -15.0, "yaw": 0.0, "look": "front"},
	"night_glow": {"hours": 8.0, "d": 2000.0, "h": 300.0, "pitch": -6.0, "fov": 60.0, "sun_alt": -15.0, "yaw": 0.0, "look": "front"},
	"scar": {"hours": 50.0, "d": 4000.0, "h": 2500.0, "pitch": -28.0, "fov": 60.0, "sun_alt": 50.0, "yaw": 0.0, "look": "plume"},
}

var _out := "user://wildfire_look"
var _only: Array = ["far20", "photo8", "mid2", "low_sun", "night", "flames300", "flames50", "night_glow", "scar"]
var _cell := Vector2i(960, 540)
var _gpu := false
var _tier := 2
var _t_fx := 30.0
var _hours := 3.5
var _photo := ""
var _no_plume := false
var _no_ground := false
var _debug := 0


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(6)
		elif a.begins_with("--only="):
			_only = Array(a.substr(7).split(",", false))
		elif a == "--gpu":
			_gpu = true
		elif a == "--no-plume":
			_no_plume = true
		elif a.begins_with("--debug="):
			_debug = int(a.substr(8))
		elif a == "--no-ground":
			_no_ground = true
		elif a.begins_with("--tier="):
			_tier = int(a.substr(7))
		elif a.begins_with("--t="):
			_t_fx = float(a.substr(4))
		elif a.begins_with("--hours="):
			_hours = float(a.substr(8))
		elif a.begins_with("--photo="):
			_photo = a.substr(8)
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


## Ridged made-up land under the fire: conifer forest with grassy valley floors.
static func land_height(x: float, z: float) -> float:
	var h := 160.0 * absf(sin(x / 820.0 + 0.4 * sin(z / 1300.0))) + 120.0 * absf(sin(z / 1100.0 + 0.3))
	return h + 60.0 * sin((x + z) / 2300.0)


## The studio's ground as its mesh draws it (GROUND_N quads over GROUND_SPAN, two triangles each).
const GROUND_N := 300
const GROUND_SPAN := 90000.0

static func mesh_height(x: float, z: float) -> float:
	var step := GROUND_SPAN / float(GROUND_N)
	var gx := (x + GROUND_SPAN * 0.5) / step
	var gz := (z + GROUND_SPAN * 0.5) / step
	var x0 := floorf(gx) * step - GROUND_SPAN * 0.5
	var z0 := floorf(gz) * step - GROUND_SPAN * 0.5
	var fx := gx - floorf(gx)
	var fz := gz - floorf(gz)
	var h0 := land_height(x0, z0)
	var h1 := land_height(x0 + step, z0)
	var h2 := land_height(x0 + step, z0 + step)
	var h3 := land_height(x0, z0 + step)
	if fx >= fz:
		return h0 + (h1 - h0) * fx + (h2 - h1) * fz
	return h0 + (h2 - h3) * fx + (h3 - h0) * fz


func _make_fire() -> Array:
	var n := 301
	var cell := 20.0
	var half := 3000.0
	var fuel := PackedByteArray()
	var cover := PackedFloat32Array()
	var height := PackedFloat32Array()
	fuel.resize(n * n)
	cover.resize(n * n)
	height.resize(n * n)
	for j in n:
		for i in n:
			var x := -half + float(i) * cell
			var z := -half + float(j) * cell
			var h := land_height(x, z)
			height[j * n + i] = h
			var k := j * n + i
			if h < 70.0:
				fuel[k] = WildfireSpread.GRASS
				cover[k] = 0.85
			else:
				fuel[k] = WildfireSpread.CONIFER if (i * 7 + j * 3) % 11 != 0 else WildfireSpread.BROAD
				cover[k] = 0.9
	var rows: Array = []
	for hr in 48:
		rows.append([5.0, 250.0, 32.0, 16.0, 0.0])
	var ev := WildfireEvent.clean({"id": "studio", "ignite_h": 1000.0, "x": -2200.0, "z": 200.0, "line_m": 1600.0,
		"hours": 10.0, "dryness": 1.15, "seed": 5, "wx": rows})
	var land := {"n": n, "half": half, "cell": cell, "centre": Vector2.ZERO, "ign": Vector2(-2200.0, 200.0),
		"fuel": fuel, "cover": cover, "height": height}
	var t0 := Time.get_ticks_msec()
	var map := WildfireSpread.solve(ev, land, {"site": Vector2(0.0, 2500.0)})
	print("wildfire_look_diag: solved in %d ms, %d cells burnt, last %.1f h" % [Time.get_ticks_msec() - t0, int(map["burned_n"]), float(map["last_h"])])
	return [ev, map]


func _ground_mesh(map: Dictionary) -> ArrayMesh:
	# A height-mapped grid over 12 km (finer near the fire), drawn with a plain material plus the fire.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := GROUND_N
	var span := GROUND_SPAN
	var step := span / float(n)
	for j in n:
		for i in n:
			var x0 := -span * 0.5 + float(i) * step
			var z0 := -span * 0.5 + float(j) * step
			var pts := [Vector3(x0, 0, z0), Vector3(x0 + step, 0, z0), Vector3(x0 + step, 0, z0 + step), Vector3(x0, 0, z0 + step)]
			for q in 4:
				var p: Vector3 = pts[q]
				p.y = land_height(p.x, p.z)
				pts[q] = p
			for tri: Array in [[0, 1, 2], [0, 2, 3]]:
				var a: Vector3 = pts[tri[0]]
				var b: Vector3 = pts[tri[1]]
				var c: Vector3 = pts[tri[2]]
				var nrm := (c - a).cross(b - a).normalized()
				if nrm.y < 0.0:
					nrm = -nrm
				for v: Vector3 in [a, b, c]:
					st.set_normal(nrm)
					st.add_vertex(v)
	return st.commit()


func _run() -> void:
	var src := _game_environment()
	if src == null or src.sky == null or not (src.sky.sky_material is ShaderMaterial):
		push_error("wildfire_look_diag: no sky material")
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
	env.fog_density = 0.00005
	env.fog_sky_affect = 0.0
	env.fog_aerial_perspective = 0.0
	var world := Node3D.new()
	root.add_child(world)
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	world.add_child(sun)
	var fire: Array = _make_fire()
	var ev: Dictionary = fire[0]
	var map: Dictionary = fire[1]
	var ground := MeshInstance3D.new()
	ground.mesh = _ground_mesh(map)
	var gm := ShaderMaterial.new()
	gm.shader = load("res://tools/diag/wildfire_studio_ground.gdshader") as Shader
	ground.material_override = gm
	world.add_child(ground)
	var cam := Camera3D.new()
	cam.far = 60000.0
	cam.near = 0.5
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
	var view := WildfirePlumeView.new()
	world.add_child(view)
	view.set_noise(noise)
	view.material("column").set_shader_parameter("debug", _debug)
	view.visible = not _no_plume
	var flames := WildfireFlames.new()
	world.add_child(flames)
	var abs_h := float(ev["ignite_h"]) + _hours
	var lk := WildfireLook.plume(ev, map, abs_h)
	print("wildfire_look_diag: plume %s" % str(lk))
	if not bool(lk.get("on", false)):
		push_error("wildfire_look_diag: no plume")
		quit(1)
		return
	var px := float(lk["x"])
	var pz := float(lk["z"])
	view.position = Vector3(px, mesh_height(px, pz), pz)
	# The ground texture: the game's globals.
	if not _no_ground:
		WildfireGround.publish(map, abs_h, 0.0)
	var fr := WildfireLook.front(map, abs_h)
	var fx: Vector2 = fr["at"] if int(fr["n"]) > 0 else Vector2(px, pz)
	print("wildfire_look_diag: front n %d at %s half_len %.0f half_w %.0f flaming %.1f ha" % [int(fr["n"]), str(fx), float(fr["half_len"]), float(fr["half_w"]), float(fr["flaming_ha"])])

	if _out.begins_with("user://"):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	else:
		DirAccess.make_dir_recursive_absolute(_out)
	var cols := 3
	var sheet := Image.create(mini(_only.size(), cols) * _cell.x, ceili(_only.size() / float(cols)) * _cell.y, false, Image.FORMAT_RGBA8)
	for i in _only.size():
		var nm := str(_only[i])
		var c: Dictionary = CASES[nm]
		var sun_alt := float(c["sun_alt"])
		# The sun behind the camera's left (the plume's left side lit, as in the photo).
		var to_sun := Vector3(-0.85, 0.0, 0.5).normalized() * cos(deg_to_rad(sun_alt)) + Vector3.UP * sin(deg_to_rad(sun_alt))
		to_sun = to_sun.normalized()
		var sin_alt := sin(deg_to_rad(sun_alt))
		sun.look_at_from_position(Vector3.ZERO, -to_sun, Vector3.UP)
		sun.light_color = DaylightModel.direct_color(sin_alt)
		sun.light_energy = clampf(DaylightModel.direct_fraction(sin_alt) * DaylightModel.SUN_ZENITH_GAIN * 0.6, 0.0, 8.0)
		sun.visible = sin_alt > -0.02
		var sky_light := DaylightModel.sky_light(sin_alt)
		var night := DaylightModel.night_amount(sin_alt)
		var haze := Color(0.62, 0.66, 0.72) * lerpf(0.05, 1.0, sky_light)
		if sun_alt < 8.0 and sun_alt > -2.0:
			haze = Color(0.62, 0.5, 0.45) * lerpf(0.2, 1.0, sky_light)
		env.fog_light_color = haze
		env.ambient_light_energy = lerpf(0.05, 1.0, sky_light)
		WaterLook.push_globals(WaterLook.sky_colors(Color(0.25, 0.45, 0.8), haze, sky_light, 0.0), 0.0, Vector4.ZERO)
		RenderingServer.global_shader_parameter_set("npc_night", night)
		var deck := CloudDeck.preset("clear")
		var u: Dictionary = CloudDeck.to_uniforms(deck, 0.0)
		for k in u:
			mat.set_shader_parameter(k, u[k])
		mat.set_shader_parameter("cloud_detail", _tier)
		mat.set_shader_parameter("clouds_cutoff", 1.0)
		mat.set_shader_parameter("cirrus_amount", 0.0)
		var hl := haze.srgb_to_linear()
		var light := {"sun_dir": to_sun, "sun_col": Vector3(sun.light_color.r, sun.light_color.g, sun.light_color.b) * (sun.light_energy if sun.visible else 0.0),
			"haze_density": env.fog_density, "haze_col": Vector3(hl.r, hl.g, hl.b), "exposure": 1.0,
			"quality": WildfireVfx.QUALITY[clampi(_tier, 0, 3)], "fine": 1.0 if _tier >= 2 else 0.0, "night": night}
		var abs_c := float(ev["ignite_h"]) + float(c.get("hours", _hours))
		var lk_c := WildfireLook.plume(ev, map, abs_c)
		view.visible = bool(lk_c.get("on", false)) and not _no_plume
		if view.visible:
			view.position = Vector3(float(lk_c["x"]), mesh_height(float(lk_c["x"]), float(lk_c["z"])), float(lk_c["z"]))
			view.apply(lk_c, _t_fx, light)
		var look := str(c["look"])
		var d := float(c["d"])
		var target := Vector3(px, 0.0, pz)
		var back := Vector2(0.0, 1.0)
		if look == "front" or look == "down":
			target = Vector3(fx.x, mesh_height(fx.x, fx.y), fx.y)
		if look == "front":
			# The burning cell nearest the fire's middle, seen from the unburnt side.
			var fl := WildfireLook.flames(map, abs_c, fx.x, fx.y, 6000.0, 400)
			var best := Vector2.ZERO
			var bd := INF
			for f: Array in fl:
				var dd := Vector2(float(f[0]) - fx.x, float(f[1]) - (fx.y + 3000.0)).length()
				if dd < bd:
					bd = dd
					best = Vector2(float(f[0]), float(f[1]))
			if is_finite(bd):
				back = (best - fx).normalized() if (best - fx).length() > 1.0 else back
				target = Vector3(best.x, mesh_height(best.x, best.y), best.y)
		var eye := Vector3(target.x + back.x * d, 0.0, target.z + back.y * d)
		if look == "down":
			eye = Vector3(target.x, 0.0, target.z)
		eye.y = mesh_height(eye.x, eye.z) + float(c["h"])
		if look == "front":
			eye.y = maxf(eye.y, target.y + float(c["h"]))
		var yaw := deg_to_rad(float(c["yaw"]))
		var fwd := Vector3(-sin(yaw), 0.0, -cos(yaw))
		if look == "front":
			fwd = Vector3(-back.x, 0.0, -back.y)
		var pitch := deg_to_rad(float(c["pitch"]))
		var dir := (fwd * cos(pitch) + Vector3.UP * sin(pitch)).normalized()
		cam.fov = float(c["fov"])
		cam.global_position = eye
		if look == "down":
			cam.look_at(eye + Vector3.DOWN * 100.0, Vector3(0.0, 0.0, -1.0))
		else:
			cam.look_at(eye + dir * 100.0, Vector3.UP)
		if not _no_ground:
			WildfireGround.publish(map, abs_c, night)
		flames.update_flames(map, abs_c, eye, _t_fx, night, 1.0, func(x: float, z: float) -> float: return mesh_height(x, z))
		RenderingServer.global_shader_parameter_set("fx_time_fire", _t_fx)
		tag.text = "%s · %.1f h · q %.0f ha · top %.1f km · cap %.2f · sun %d°" % [nm, _hours, float(lk["q"]), float(lk["h_top"]) / 1000.0, float(lk["cap"]), int(sun_alt)]
		tag.visible = false
		for _f in 6:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		if img.get_size() != _cell:
			img.resize(_cell.x, _cell.y, Image.INTERPOLATE_BILINEAR)
		img.save_png("%s/%s.png" % [_out, nm])
		sheet.blit_rect(img, Rect2i(Vector2i.ZERO, _cell), Vector2i((i % cols) * _cell.x, (i / cols) * _cell.y))
		if nm == "photo8" and _photo != "":
			_side_by_side(img, "%s/side_by_side.png" % _out)
		if _gpu:
			await _time_gpu(view, flames, nm)
	sheet.save_png("%s/sheet.png" % _out)
	print("wildfire_look_diag: wrote %s/sheet.png" % _out)
	quit(0)


func _side_by_side(img: Image, path: String) -> void:
	var ph := Image.load_from_file(_photo)
	if ph == null:
		return
	ph.convert(Image.FORMAT_RGBA8)
	var h := img.get_height()
	var w := int(float(ph.get_width()) * float(h) / float(ph.get_height()))
	ph.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var out := Image.create(w + img.get_width(), h, false, Image.FORMAT_RGBA8)
	out.blit_rect(ph, Rect2i(Vector2i.ZERO, ph.get_size()), Vector2i.ZERO)
	out.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i(w, 0))
	out.save_png(path)
	print("wildfire_look_diag: wrote %s" % path)


func _time_gpu(view: Node3D, flames: Node3D, nm: String) -> void:
	var rid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var old := root.size
	root.size = Vector2i(1920, 1080)
	var res := {}
	var cap_was := (view.get_node("Cap") as Node3D).visible
	for what in ["plume", "haze", "cap", "column", "ground"]:
		var on_ms: Array = []
		var off_ms: Array = []
		for rep in 6:
			for st in [true, false]:
				if what == "plume":
					view.visible = st
				elif what == "haze":
					view.visible = true
					(view.get_node("Haze") as Node3D).visible = st
				elif what == "cap":
					(view.get_node("Haze") as Node3D).visible = true
					(view.get_node("Cap") as Node3D).visible = st and cap_was
				elif what == "column":
					(view.get_node("Cap") as Node3D).visible = cap_was
					(view.get_node("Column") as Node3D).visible = st
				else:
					(view.get_node("Column") as Node3D).visible = true
					flames.visible = st
					WildfireGround.set_enabled(st)
				for _f in 8:
					await process_frame
				var acc := 0.0
				for _f in 12:
					await process_frame
					acc += RenderingServer.viewport_get_measured_render_time_gpu(rid)
				(on_ms if st else off_ms).append(acc / 12.0)
		on_ms.sort()
		off_ms.sort()
		res[what] = [on_ms[3], off_ms[3]]
	view.visible = not _no_plume
	(view.get_node("Haze") as Node3D).visible = true
	flames.visible = true
	print("wildfire-gpu %s: haze layer +%.3f ms, cap +%.3f ms, column +%.3f ms" % [nm, float(res["haze"][0]) - float(res["haze"][1]),
		float(res["cap"][0]) - float(res["cap"][1]), float(res["column"][0]) - float(res["column"][1])])
	print("wildfire-gpu %s: plume on %.3f off %.3f (+%.3f) ms; flames+ground on %.3f off %.3f (+%.3f) ms (medians of 6, 1920x1080)" % [nm,
		float(res["plume"][0]), float(res["plume"][1]), float(res["plume"][0]) - float(res["plume"][1]),
		float(res["ground"][0]), float(res["ground"][1]), float(res["ground"][0]) - float(res["ground"][1])])
	root.size = old
