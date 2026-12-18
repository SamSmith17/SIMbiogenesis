extends SceneTree

## The three cereal clumps on the garden crop shader at fixed_f 0.6 / 1.0, in a
## plain studio (WINDOWED; APPDATA at a scratch folder). -- --out=<png>

func _initialize() -> void:
	call_deferred("_go")


func _go() -> void:
	var out := "user://cereal_clumps.png"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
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
	root.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(6, 4)
	ground.mesh = pm
	root.add_child(ground)
	var sh := load("res://vegetation/garden_crop.gdshader")
	var i := 0
	for crop in ["wheat", "barley", "rye"]:
		for f in [0.6, 1.0]:
			var mat := ShaderMaterial.new()
			mat.shader = sh
			mat.set_shader_parameter("fixed_f", f)
			mat.set_shader_parameter("ripen_from", 0.78)
			mat.set_shader_parameter("ripe_foliage", Color(0.86, 0.7, 0.3))
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_custom_data = true
			mm.mesh = GardenCrops.mesh(crop)
			mm.instance_count = 9
			for n in 9:
				mm.set_instance_transform(n, Transform3D(Basis(Vector3.UP, n * 1.3), Vector3((n % 3) * 0.18, 0, (n / 3) * 0.18)))
				mm.set_instance_custom_data(n, Color(0, 120, 0.75, n / 9.0))
			var mi := MultiMeshInstance3D.new()
			mi.multimesh = mm
			mi.material_override = mat
			mi.position = Vector3(-2.2 + i * 0.85, 0, -0.2)
			root.add_child(mi)
			i += 1
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0, 1.0, 2.2)
	cam.look_at(Vector3(0, 0.6, 0))
	cam.fov = 55
	for _k in 30:
		await process_frame
	await RenderingServer.frame_post_draw
	get_root().get_texture().get_image().save_png(out)
	print("cereal_clump_look_diag: wrote ", out)
	quit()
