extends SceneTree

## Garden crop meshes in a plain studio on the garden crop shader at full
## growth: a 3 x 3 patch of each, side by side (WINDOWED; APPDATA at a scratch
## folder). -- --out=<png> --crops=carrot,taro,... --f=1.0 --cam=near|far

func _initialize() -> void:
	call_deferred("_go")


func _go() -> void:
	var out := "user://crop_meshes.png"
	var crops := ["carrot", "taro", "cassava", "sweet_potato", "potato", "beet"]
	var f := 1.0
	var far := false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--crops="):
			crops = Array(a.substr(8).split(","))
		elif a.begins_with("--f="):
			f = float(a.substr(4))
		elif a == "--cam=far":
			far = true
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.55, 0.68, 0.82)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.65, 0.7)
	e.ambient_light_energy = 0.6
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(40, 20)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.45, 0.36, 0.26)
	ground.material_override = gm
	root.add_child(ground)
	var sh := load("res://vegetation/garden_crop.gdshader")
	var x := 0.0
	var mids: Array = []
	for crop: String in crops:
		var sp := GardenCrops.spacing(crop)
		var mat := ShaderMaterial.new()
		mat.shader = sh
		mat.set_shader_parameter("fixed_f", f)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = GardenCrops.mesh(crop)
		var n := 3
		mm.instance_count = n * n
		for i in n * n:
			mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, i * 1.3),
				Vector3((i % n) * sp, 0, (i / n) * sp)))
			mm.set_instance_custom_data(i, Color(0, 120, 0.75, float(i) / float(n * n)))
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.material_override = mat
		mi.position = Vector3(x, 0, -sp)
		root.add_child(mi)
		mids.append(x + sp)
		x += maxf(sp * float(n) + 0.6, 6.0)
		print("crop_mesh_look_diag: %s %d triangles" % [crop, GardenCrops.triangle_count(crop)])
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.fov = 50
	var tiles: Array = []
	for ci in crops.size():
		var crop: String = crops[ci]
		var sp := GardenCrops.spacing(crop)
		var h := float(GardenCrops.info(crop).get("height", 0.5))
		var c := Vector3(float(mids[ci]), h * 0.45, 0.0)
		var dist := maxf(h * 1.7, sp * 4.2) * (2.5 if far else 1.0)
		cam.position = c + Vector3(dist * 0.35, dist * (0.45 if not far else 0.6), dist)
		cam.look_at(c)
		for _k in 12:
			await process_frame
		await RenderingServer.frame_post_draw
		tiles.append(get_root().get_texture().get_image())
	var tw: int = (tiles[0] as Image).get_width() / 2
	var th: int = (tiles[0] as Image).get_height() / 2
	var cols := 3
	var sheet := Image.create(tw * cols, th * int(ceil(float(tiles.size()) / cols)), false, Image.FORMAT_RGBA8)
	for ti in tiles.size():
		var im: Image = tiles[ti]
		im.convert(Image.FORMAT_RGBA8)
		im.resize(tw, th)
		sheet.blit_rect(im, Rect2i(0, 0, tw, th), Vector2i((ti % cols) * tw, (ti / cols) * th))
	sheet.save_png(out)
	print("crop_mesh_look_diag: wrote ", out)
	quit()
