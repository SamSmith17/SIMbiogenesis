extends SceneTree

## Every Network Designer catalog device in one picture (WINDOWED, not a
## selftest): each row drawn by NetBuilder as it looks in the studio and the
## world, in a grid with its name over it, seen from the front-right and
## above. How the 3D look is reviewed. Run with APPDATA at a scratch folder.
##   godot --path . --windowed --resolution 1600x1000 --script tools/diag/netlab_look_diag.gd -- --out=<png> [--only=a,b] [--cols=8] [--cell=0.7]

var _out := "user://netlab_look.png"
var _frames := 0
var _cam: Camera3D


func _initialize() -> void:
	var only: Array = []
	var cols := 8
	var cell := 0.7
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(6)
		elif a.begins_with("--only="):
			only = Array(a.substr(7).split(",", false))
		elif a.begins_with("--cols="):
			cols = int(a.substr(7))
		elif a.begins_with("--cell="):
			cell = float(a.substr(7))
	var root3 := Node3D.new()
	root.add_child(root3)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.17, 0.19, 0.23)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.75, 0.78, 0.85)
	e.ambient_light_energy = 0.55
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.glow_enabled = true
	e.glow_intensity = 0.5
	env.environment = e
	root3.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	root3.add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-20, -140, 0)
	fill.light_energy = 0.35
	root3.add_child(fill)
	var b := NetBuilder.new()
	root3.add_child(b)
	var floor_m := StandardMaterial3D.new()
	floor_m.albedo_color = Color(0.32, 0.34, 0.37)
	var rows: Array = []
	for r in NetCatalog.all():
		var id := str((r as Dictionary)["id"])
		if only.is_empty() or id in only:
			rows.append(r)
	var nrows := ceili(float(rows.size()) / float(cols))
	for i in rows.size():
		var r: Dictionary = NetCatalog.resolve(str(rows[i]["id"]))
		var cx := (float(i % cols) - float(cols - 1) * 0.5) * cell
		var cz := (float(i / cols) - float(nrows - 1) * 0.5) * cell * 1.15
		var sz := NetPlace.size_of(r)
		var scale_ := minf(1.0, (cell * 0.75) / maxf(maxf(sz.x, sz.y), maxf(sz.z, 0.001)))
		var holder := Node3D.new()
		holder.position = Vector3(cx, 0, cz)
		holder.scale = Vector3.ONE * scale_
		b.add_child(holder)
		var pad := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(cell * 0.92, 0.01, cell * 0.92) / scale_
		pad.mesh = pm
		pad.material_override = floor_m
		pad.position = Vector3(0, -0.005 / scale_, 0)
		holder.add_child(pad)
		var sub := NetBuilder.new()
		holder.add_child(sub)
		var lit := {}
		var ports: Array = r.get("ports", []) as Array
		for k in ports.size():
			if k % 2 == 0:
				lit[str((ports[k] as Dictionary)["id"])] = true
		sub._device(str(r["id"]), {"row": r, "label": str(r.get("name", "")), "powered": true, "state": "ok", "lit": lit},
			Vector3(0, sz.y * 0.5, 0), sz, false)
		var lbl := Label3D.new()
		lbl.text = "%s\n%s" % [str(r.get("model", "")), NetLook.of(r)["shape"]]
		lbl.font_size = 26
		lbl.pixel_size = 0.0016 / scale_
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lbl.no_depth_test = true
		lbl.outline_size = 8
		lbl.position = Vector3(0, 0.02 / scale_, cell * 0.42 / scale_)
		holder.add_child(lbl)
		sub.set_label_mode("none")
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = maxf(float(nrows) * cell * 1.15 * 0.95, float(cols) * cell * 0.6)
	root3.add_child(_cam)
	_cam.transform = Transform3D(Basis.looking_at(-Vector3(2.5, 4.0, 9.0).normalized(), Vector3.UP), Vector3(2.5, 4.0, 9.0))


func _process(_d: float) -> bool:
	_frames += 1
	if _frames == 30:
		var img := root.get_texture().get_image()
		img.save_png(_out)
		print("netlab-look: wrote %s (%dx%d)" % [_out, img.get_width(), img.get_height()])
		return true
	return false
