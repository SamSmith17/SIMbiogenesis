extends SceneTree

## Cloud look studio (WINDOWED, not a selftest; point APPDATA at a scratch
## folder). The game's own sky (the environment and sky material read out of
## scenes/maps/generated_location.tscn, nothing else of the scene) over a flat
## dark ground, with one forced cloud deck per cell: every CloudDeck preset
## from several views, as one contact sheet. A world takes ~100 s to load; this
## takes a few seconds, which is what makes iterating on sky_clouds.gdshaderinc
## possible. It is also the quickest way to see a sky shader COMPILE error
## (they print here; headless has no renderer).
##   Godot --path . --windowed --resolution 1280x720 --script tools/diag/cloud_look_diag.gd -- --out=<png>
##     [--only=fair_cu,ci] [--views=wide,up60,horizon_sun,horizon_anti,sunset,sun,tower,tower_wide,anvil]
##     [--no-layers]  the convective towers alone
##     [--sun-az=0]  the sun's bearing, degrees from south toward west (the presets' storm
##                   cells stand to the north: 0 lights the side you see, 180 backlights them)
##     [--tier=1] [--sun-alt=45] [--cell=640x360] [--drift=0] [--cam-y=1.7]
##     [--shader=<absolute path to another sky .gdshader>]
## The final look is judged in a world (tools/checks/cloud_types_look_check.gd):
## the studio has no haze, terrain or weather light.

const SCENE := "res://scenes/maps/generated_location.tscn"
const PRESETS := ["clear", "fair_cu", "sc_overcast", "ns_rain", "tcu", "cb_anvil", "ac", "as", "cs_halo", "ci"]

var _out := "user://cloud_look.png"
var _only: Array = []
var _views: Array = ["wide", "up60", "horizon_sun", "horizon_anti"]
var _tier := 1
var _sun_alt := 45.0
var _sun_az := 0.0
var _layers := true
var _cell := Vector2i(640, 360)
var _drift := 0.0
var _rays := 1.0
var _storm_km := 48.0
var _storm_age := 0.95
var _rays_out := ""
## --way=<low>[,<mid>,<high>]: the cloud toward the sun 75 to 375 km off, 0..1 (SunPath); four values parted by ":" = the four places.
var _way := ""
## --ridge=<km high>@<km off>: a jagged range across the sun's way.
var _ridge := ""
var _path: SunPath = null
var _cam_y := 1.7
## --flash=cloud|ground:<seed>[:<t>] lights the deck's cells, all but the first two at most, with that flash.
var _flash := ""
var _bolt_nodes: Array = []
var _shader_path := ""


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(6)
		elif a.begins_with("--only="):
			_only = Array(a.substr(7).split(",", false))
		elif a.begins_with("--views="):
			_views = Array(a.substr(8).split(",", false))
		elif a.begins_with("--tier="):
			_tier = int(a.substr(7))
		elif a.begins_with("--sun-alt="):
			_sun_alt = float(a.substr(10))
		elif a == "--no-layers":
			_layers = false
		elif a.begins_with("--sun-az="):
			_sun_az = float(a.substr(9))
		elif a.begins_with("--rays="):
			_rays = float(a.substr(7))
		elif a.begins_with("--way="):
			_way = a.substr(6)
		elif a.begins_with("--ridge="):
			_ridge = a.substr(8)
		elif a.begins_with("--rays-out="):
			_rays_out = a.substr(11)
		elif a.begins_with("--storm-km="):
			_storm_km = float(a.substr(11))
		elif a.begins_with("--storm-age="):
			_storm_age = float(a.substr(12))
		elif a.begins_with("--flash="):
			_flash = a.substr(8)
		elif a.begins_with("--drift="):
			_drift = float(a.substr(8))
		elif a.begins_with("--cam-y="):
			_cam_y = float(a.substr(8))
		elif a.begins_with("--shader="):
			_shader_path = a.substr(9)
		elif a.begins_with("--cell="):
			var wh := a.substr(7).split("x")
			if wh.size() == 2:
				_cell = Vector2i(int(wh[0]), int(wh[1]))
	_run.call_deferred()


## The game's Environment, read out of the map shell scene without running it.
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
		push_error("cloud_look_diag: no sky material in %s" % SCENE)
		quit(1)
		return
	root.size = _cell
	var env := src.duplicate() as Environment
	env.sky = src.sky.duplicate() as Sky
	var mat := (src.sky.sky_material as ShaderMaterial).duplicate() as ShaderMaterial
	env.sky.sky_material = mat
	if _shader_path != "":
		# Another sky shader's source (an absolute path), e.g. the one before a change.
		var f := FileAccess.open(_shader_path, FileAccess.READ)
		if f == null:
			push_error("cloud_look_diag: cannot read %s" % _shader_path)
			quit(1)
			return
		var sh := Shader.new()
		sh.code = f.get_as_text()
		mat.shader = sh
	env.fog_enabled = false
	env.volumetric_fog_enabled = false
	env.sdfgi_enabled = false
	env.ssao_enabled = false
	env.ssil_enabled = false
	var world := Node3D.new()
	root.add_child(world)
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)

	var sin_alt := sin(deg_to_rad(_sun_alt))
	var sun := DirectionalLight3D.new()
	# The sun stands due south (+Z here), _sun_alt up: the light travels along -Z of its basis.
	var to_sun := Vector3(-sin(deg_to_rad(_sun_az)) * cos(deg_to_rad(_sun_alt)), sin_alt,
		cos(deg_to_rad(_sun_az)) * cos(deg_to_rad(_sun_alt))).normalized()
	world.add_child(sun)
	sun.look_at_from_position(Vector3.ZERO, -to_sun, Vector3.UP if absf(to_sun.y) < 0.99 else Vector3.FORWARD)
	sun.light_color = DaylightModel.direct_color(sin_alt)
	sun.light_energy = clampf(DaylightModel.direct_fraction(sin_alt) * DaylightModel.SUN_ZENITH_GAIN * 2.0, 0.0, 8.0)
	var moon := DirectionalLight3D.new()
	world.add_child(moon)
	moon.look_at_from_position(Vector3.ZERO, Vector3(0.6, -0.5, 0.6), Vector3.UP)
	moon.light_energy = 0.03
	moon.light_color = Color(0.85, 0.9, 1.0)

	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(40000.0, 40000.0)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.16, 0.19, 0.13)
	gm.roughness = 1.0
	ground.material_override = gm
	world.add_child(ground)

	var cam := Camera3D.new()
	cam.far = 30000.0
	world.add_child(cam)
	cam.current = true
	var layer := CanvasLayer.new()
	root.add_child(layer)
	var tag := Label.new()
	tag.position = Vector2(8, 6)
	tag.add_theme_font_size_override("font_size", 16)
	tag.add_theme_color_override("font_outline_color", Color.BLACK)
	tag.add_theme_constant_override("outline_size", 5)
	layer.add_child(tag)

	# The towers' noise volume (the game's CloudSkyDriver makes it on a worker).
	mat.set_shader_parameter("cloud_noise3d", CloudNoise3D.make_texture(CloudNoise3D.build_images()))
	var rays := _make_rays()
	_make_path(to_sun)
	var names: Array = _only if not _only.is_empty() else PRESETS
	var sheet := Image.create(_views.size() * _cell.x, names.size() * _cell.y, false, Image.FORMAT_RGBA8)
	var bearing := Vector3(to_sun.x, 0.0, to_sun.z).normalized()
	var side := bearing.cross(Vector3.UP).normalized()
	var eye := Vector3(0.0, _cam_y, 0.0)
	for r in names.size():
		var pname := str(names[r])
		var deck: Dictionary = _deck_of(pname)
		var total := float(deck.get("total_cover", 0.0))
		var u: Dictionary = CloudDeck.to_uniforms(deck, 0.0)
		for k in u:
			mat.set_shader_parameter(k, u[k])
		if not _layers:
			# The towers alone: the layers are taken out.
			var none := PackedVector4Array()
			none.resize(CloudDeck.MAX_LAYERS)
			mat.set_shader_parameter("cloud_layers_a", none)
		mat.set_shader_parameter("cloud_detail", _tier)
		mat.set_shader_parameter("cloud_ground_y", 0.0)
		mat.set_shader_parameter("cloud_layer_drift_m", PackedVector2Array([
			Vector2(_drift, _drift * 0.3), Vector2(_drift * 1.7, 0.0), Vector2(_drift * 2.5, -_drift)]))
		# The legacy uniforms the rest of the sky still reads, as SolarUI sets them.
		mat.set_shader_parameter("clouds_cutoff", 1.0 - total)
		mat.set_shader_parameter("clouds_weight", 0.5 if pname in ["ns_rain", "cb_anvil"] else 0.0)
		var cirrus := clampf(smoothstep(0.0, 0.55, total) * 0.6, 0.0, 0.6) * (1.0 - smoothstep(0.6, 0.95, total))
		mat.set_shader_parameter("cirrus_amount", cirrus)
		print("cloud-look %s: %s" % [pname, CloudDeck.describe(deck)])
		for c in _views.size():
			var view := str(_views[c])
			var d := side
			var pitch := 60.0
			cam.fov = 75.0
			if view == "horizon_sun":
				d = bearing
				pitch = 8.0
			elif view == "horizon_anti":
				d = -bearing
				pitch = 8.0
			elif view == "wide":
				d = (bearing + side).normalized()
				pitch = 25.0
				cam.fov = 100.0
			elif view.begins_with("tower") or view == "anvil":
				# Toward the first convective cell (north, where the presets put them).
				var cells: Array = deck.get("cells", [])
				var cx := 3000.0
				var cz := -12000.0
				var ctop := 9000.0
				if not cells.is_empty():
					cx = float(cells[0].get("x_m", cx))
					cz = float(cells[0].get("z_m", cz))
					ctop = float(cells[0].get("top_m", ctop))
				d = Vector3(cx, 0.0, cz).normalized()
				var reach := rad_to_deg(atan2(ctop, Vector2(cx, cz).length()))
				pitch = reach * 0.55
				cam.fov = 60.0
				if view == "tower_wide":
					pitch = 24.0
					cam.fov = 100.0
				elif view == "anvil":
					pitch = 62.0
					cam.fov = 90.0
			elif view.begins_with("storm"):
				var vaz := deg_to_rad({"storms": 0.0, "storm_l": -34.0, "storm_m": 0.0, "storm_r": 34.0}.get(view, 0.0))
				d = Vector3(sin(vaz), 0.0, -cos(vaz))
				pitch = 12.0
				cam.fov = 60.0 if view == "storms" else 28.0
				if view != "storms":
					pitch = 8.0
			elif view == "sunset":
				# The sun low in the frame and the cloud deck over it, as a sunset is photographed.
				d = bearing
				pitch = 22.0
				cam.fov = 70.0
			elif view == "sun":
				d = bearing
				pitch = _sun_alt
				cam.fov = 70.0
			var dir := (d * cos(deg_to_rad(pitch)) + Vector3.UP * sin(deg_to_rad(pitch))).normalized()
			cam.global_position = eye
			cam.look_at(eye + dir * 100.0, Vector3.UP if absf(dir.y) < 0.99 else Vector3.FORWARD)
			_draw_path(u, to_sun, eye)
			_draw_rays(rays, u, to_sun, eye, mat)
			if _flash != "":
				_draw_flash(world, deck, eye)
			tag.text = "%s · %s · tier %d · sun %d°" % [pname, view, _tier, int(_sun_alt)]
			for _i in 4:
				await process_frame
			await RenderingServer.frame_post_draw
			if c == 0 and _rays_out != "":
				rays.texture().get_image().save_png("%s_%s_map.png" % [_rays_out, pname.replace("+", "_")])
				rays.cover_texture().get_image().save_png("%s_%s_cover.png" % [_rays_out, pname.replace("+", "_")])
			var img := root.get_texture().get_image()
			img.convert(Image.FORMAT_RGBA8)
			if img.get_size() != _cell:
				img.resize(_cell.x, _cell.y, Image.INTERPOLATE_BILINEAR)
			sheet.blit_rect(img, Rect2i(Vector2i.ZERO, _cell), Vector2i(c * _cell.x, r * _cell.y))
	var err := sheet.save_png(_out)
	print("cloud_look_diag: wrote %s (%d x %d) err %d" % [_out, sheet.get_width(), sheet.get_height(), err])
	quit(0)


## A preset, or presets stacked into one deck: "ac+sc_overcast".
## The game's own sun rays (SkyRays), drawn by hand: --rays=<strength>, 1 by default, 0 = none.
func _make_rays() -> SkyRays:
	var r := SkyRays.new()
	root.add_child(r)
	r.set_process(false)
	return r


## The game's own SunPath, drawn by hand: the light past the weather and the mountains toward the sun.
func _make_path(to_sun: Vector3) -> void:
	_path = SunPath.new()
	root.add_child(_path)
	_path.set_process(false)
	if _ridge == "":
		return
	var p := _ridge.split("@")
	var u := Vector2(to_sun.x, to_sun.z).normalized()
	var g := PackedFloat32Array()
	g.resize(FarTerrain.N * FarTerrain.N)
	var rng := FastNoiseLite.new()
	rng.frequency = 0.03
	for r in FarTerrain.N:
		for c in FarTerrain.N:
			var q := Vector2(c + 0.5, r + 0.5) * (2.0 * FarTerrain.HALF_KM / FarTerrain.N) - Vector2.ONE * FarTerrain.HALF_KM
			var off := absf(q.dot(u) - float(p[1]))
			var side := q.dot(Vector2(-u.y, u.x))
			g[r * FarTerrain.N + c] = 1000.0 * float(p[0]) * clampf(1.0 - off / 12.0, 0.0, 1.0) * clampf(0.6 + 1.2 * rng.get_noise_1d(side), 0.05, 1.3)
	_path.far().call("_set_grid", g)


func _draw_path(deck_u: Dictionary, sun: Vector3, eye: Vector3) -> void:
	var way := []
	if _way != "":
		var four := _way.split(":")
		for k in 4:
			var v := four[mini(k, four.size() - 1)].split(",")
			way.append(Vector4(float(SunwardSky.DIST_KM[k]), float(v[0]), float(v[1]) if v.size() > 1 else 0.0, float(v[2]) if v.size() > 2 else 0.0))
	var la: PackedVector4Array = deck_u["cloud_layers_a"]
	_path.draw({"alt": _sun_alt, "u": Vector2(sun.x, sun.z).normalized(), "cam": eye, "ground": 0.0, "terrain": _ridge != "",
		"h": Vector3(la[0].y, la[1].y, la[2].y) * 0.001, "way": way, "known": 1.0 if _way != "" else 0.0}, SunPathMath.weight(_sun_alt))


func _draw_rays(r: SkyRays, deck_u: Dictionary, sun: Vector3, eye: Vector3, mat: ShaderMaterial) -> void:
	var dk := deck_u.duplicate()
	dk["cloud_ground_y"] = 0.0
	if not _layers:
		dk["cloud_layers_a"] = mat.get_shader_parameter("cloud_layers_a")
	var w: Variant = mat.get_shader_parameter("cirrus_direction")
	var sky_tex: Texture2D = null
	if _ridge != "":
		var sk := FarTerrain.skyline_of(eye, 0.0, PackedFloat32Array(), 0, 0.0, _path.far().grid())
		sky_tex = ImageTexture.create_from_image(Image.create_from_data(FarTerrain.SKY_N, 1, false, Image.FORMAT_RF, sk.to_byte_array()))
	r.draw({"skyline": sky_tex, "deck": dk, "sun": sun, "cam": eye, "drift": mat.get_shader_parameter("cloud_layer_drift_m")},
		float(w) if w != null else 0.2, Vector2.ONE,
		_rays * SkyRayMath.strength(_sun_alt, _tier, false, 0.5, 1.0))


## A flash held at one instant in two of the deck's storms, as LightningVfx sends it.
func _draw_flash(world: Node, deck: Dictionary, eye: Vector3) -> void:
	for n in _bolt_nodes:
		(n as Node).queue_free()
	_bolt_nodes.clear()
	var p := _flash.split(":")
	var seed := int(p[1]) if p.size() > 1 else 1
	var kind := StormLightning.Kind.GROUND if p[0] == "ground" else StormLightning.Kind.CLOUD
	var sent: Array = []
	for c in deck.get("cells", []):
		if sent.size() >= 2 or StormLightning.cell_strength(c) < 0.1:
			continue
		var f := StormLightning.make_flash(c, 0.0, seed + sent.size(), kind)
		var t := float(p[2]) if p.size() > 2 else float(f["strokes"][0][0]) + 0.005
		var lvl := StormLightning.level(f, t)
		var at := StormLightning.light_pos(f, t)
		var d := Vector2(at.x - eye.x, at.z - eye.z).length()
		at.y -= StormLightning.drop_m(d)
		sent.append(Vector4(at.x * 0.001, at.y * 0.001, at.z * 0.001, lvl * (1.0 if kind == StormLightning.Kind.GROUND else 1.7)))
		if kind == StormLightning.Kind.GROUND:
			var down := Vector3(0, StormLightning.drop_m(d), 0)
			var mi := MeshInstance3D.new()
			mi.mesh = LightningVfx.bolt_mesh(StormLightning.bolt((f["pos"] as Vector3) - down, (f["foot"] as Vector3) - down, seed))
			mi.custom_aabb = AABB(Vector3(-2e5, -2e5, -2e5), Vector3(4e5, 4e5, 4e5))
			var m := ShaderMaterial.new()
			m.shader = load("res://core/lightning_bolt.gdshader")
			m.set_shader_parameter("strength", lvl)
			m.set_shader_parameter("haze", exp(-d / 26000.0))
			mi.material_override = m
			world.add_child(mi)
			_bolt_nodes.append(mi)
	RenderingServer.global_shader_parameter_set("sky_flash_a", sent[0] if sent.size() > 0 else Vector4.ZERO)
	RenderingServer.global_shader_parameter_set("sky_flash_b", sent[1] if sent.size() > 1 else Vector4.ZERO)


## Storms seen from afar (views "storms", "storm_l", "storm_m", "storm_r"): "life" = one cell at six ages, "kinds" = six cells of one
## age, "kinds_tcu" the same for towering cumulus. --storm-km= how far off, --storm-age= the age of the kinds.
func _storms(kind: String) -> Dictionary:
	var ages := [0.2, 0.4, 0.62, 1.0, 1.55, 2.3]
	var genus := CloudDeck.Genus.TCU if kind == "kinds_tcu" else CloudDeck.Genus.CB
	var cells: Array = []
	for i in 6:
		var key := (4711 + (0 if kind == "life" else i * 13)) * 16
		var c := CloudDeck.storm_cell(genus, float(ages[i]) if kind == "life" else _storm_age, 99, key, 1300.0, 12000.0, 0.7)
		if c.is_empty():
			continue
		var az := deg_to_rad(-42.5 + 17.0 * i)
		c["thunder"] = 0.8
		c["x_m"] = sin(az) * _storm_km * 1000.0
		c["z_m"] = -cos(az) * _storm_km * 1000.0
		cells.append(c)
	return {"layers": [], "cells": cells, "source": "forced", "inferred": false, "total_cover": 0.2}


func _deck_of(pname: String) -> Dictionary:
	if pname in ["life", "kinds", "kinds_tcu"]:
		return _storms(pname)
	if not pname.contains("+"):
		return CloudDeck.preset(pname)
	var deck: Dictionary = {}
	for part in pname.split("+", false):
		var d: Dictionary = CloudDeck.preset(part)
		if deck.is_empty():
			deck = d.duplicate(true)
		else:
			(deck["layers"] as Array).append_array((d["layers"] as Array).duplicate(true))
	var layers: Array = deck["layers"]
	layers.sort_custom(func(a, b): return float(a["base_m"]) < float(b["base_m"]))
	layers.resize(mini(layers.size(), CloudDeck.MAX_LAYERS))
	return deck
