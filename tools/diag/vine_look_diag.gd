extends SceneTree

## Vining crops on their trellises in a plain studio (WINDOWED; APPDATA at a
## scratch folder). One tile per crop x form, held at a share of the season.
##   -- --out=<png> --only=bottle_gourd:tunnel,grape:vineyard --f=0.75
##      --view=side|inside|close --cols=3

func _initialize() -> void:
	call_deferred("_go")


func _go() -> void:
	var out := "user://vine_look.png"
	var only: Array = []
	var f := 0.75
	var view := "side"
	var cols := 3
	var wind := -1.0
	var extra := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--only="):
			only = Array(a.substr(7).split(","))
		elif a.begins_with("--f="):
			f = float(a.substr(4))
		elif a.begins_with("--view="):
			view = a.substr(7)
		elif a.begins_with("--cols="):
			cols = int(a.substr(7))
		elif a.begins_with("--width="):
			extra["width_m"] = float(a.substr(8))
		elif a.begins_with("--height="):
			extra["height_m"] = float(a.substr(9))
		elif a.begins_with("--length="):
			extra["length_m"] = float(a.substr(9))
		elif a.begins_with("--wind="):
			wind = float(a.substr(7))
	var jobs: Array = []
	if only.is_empty():
		for crop in VineCrops.ids():
			jobs.append([crop, str(VineCrops.info(crop)["default_form"])])
	else:
		for o in only:
			var bits := str(o).split(":")
			jobs.append([bits[0], bits[1] if bits.size() > 1 else str(VineCrops.info(bits[0])["default_form"])])
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.58, 0.7, 0.84)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.62, 0.66, 0.72)
	e.ambient_light_energy = 0.55
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, -35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 40.0
	root.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(60, 60)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.42, 0.4, 0.26)
	ground.material_override = gm
	root.add_child(ground)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.fov = 52
	var tiles: Array = []
	for j in jobs:
		var crop: String = j[0]
		var form: String = j[1]
		var tsp := {"crop": crop, "form": form, "seed": 3}
		tsp.merge(extra, true)
		var t := VineTrellis.build_node(tsp)
		root.add_child(t)
		t.set_fixed_f(f)
		if form == "climb":
			# A shed for it to climb (the host in the world).
			var rr := TrellisForms.resolve(t.spec)
			var depth := maxf(float(rr["width_m"]), 1.8)
			var shed := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(float(rr["length_m"]) + 0.6, float(rr["height_m"]), depth)
			shed.mesh = bm
			var sm := StandardMaterial3D.new()
			sm.albedo_color = Color(0.55, 0.5, 0.44)
			shed.material_override = sm
			shed.position = Vector3(0.0, 0.5 * float(rr["height_m"]), -0.5 * depth - 0.02)
			t.add_child(shed)
		if wind >= 0.0:
			# Blowing toward +X (from the west). The wind driver (an autoload)
			# pushes its own wind to every vine, so it is set there.
			var drv := get_root().get_node_or_null("VegetationWindDriver")
			if drv != null:
				drv.call("set_override", {"speed": wind, "gust": 0.0, "from_deg": 270.0})
			t.set_wind(wind, Vector2(1.0, 0.0))
		var st := t.stats()
		print("vine_look_diag: %s on %s: %d plants, %d leaves, %d fruit, %d tris" % [crop, form,
			st["plants"], st["leaves"], st["fruits"], st["tris"]])
		var r := TrellisForms.resolve(t.spec)
		var L := float(r["length_m"])
		var W := float(r["width_m"])
		var H := maxf(float(r["height_m"]), 0.6)
		var c := Vector3(0, H * 0.5, 0)
		match view:
			"inside":
				cam.position = Vector3(-0.45 * L, 1.5, 0.0)
				cam.look_at(Vector3(0.2 * L, H * 0.75, 0.0))
			"close":
				cam.position = Vector3(0.0, H * 0.55, maxf(W, 0.6) * 0.5 + 1.4)
				cam.look_at(Vector3(0.0, H * 0.6, 0.0))
			_:
				var dist := maxf(maxf(L, H) * 1.15, 2.5)
				cam.position = c + Vector3(dist * 0.45, dist * 0.32, dist * 0.85)
				cam.look_at(c)
		for _k in 10:
			await process_frame
		await RenderingServer.frame_post_draw
		tiles.append(get_root().get_texture().get_image())
		root.remove_child(t)
		t.queue_free()
	var tw: int = (tiles[0] as Image).get_width() / 2
	var th: int = (tiles[0] as Image).get_height() / 2
	var rows := int(ceil(float(tiles.size()) / float(cols)))
	var sheet := Image.create(tw * mini(cols, tiles.size()), th * rows, false, Image.FORMAT_RGBA8)
	for ti in tiles.size():
		var im: Image = tiles[ti]
		im.convert(Image.FORMAT_RGBA8)
		im.resize(tw, th)
		sheet.blit_rect(im, Rect2i(0, 0, tw, th), Vector2i((ti % cols) * tw, (ti / cols) * th))
	sheet.save_png(out)
	print("vine_look_diag: wrote ", out)
	quit()
