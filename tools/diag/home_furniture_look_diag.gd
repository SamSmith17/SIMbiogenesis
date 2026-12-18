extends SceneTree

## Every HomeFurniture piece at its default size in rows, three-quarter view.
## WINDOWED; run with APPDATA at a scratch folder.
##   Godot --path . --windowed --resolution 1600x900 --script tools/diag/home_furniture_look_diag.gd -- --out=<png> [--group=bath]

var _out := "user://home_furniture_look.png"
var _group := ""
var _frames := 0


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(6)
		elif a.begins_with("--group="):
			_group = a.substr(8)
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.86, 0.87, 0.88)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.56, 0.6)
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.9, 0.5, 0.0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(40, 30)
	floor_mi.mesh = pm
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.7, 0.66, 0.6)
	floor_mi.material_override = fm
	root.add_child(floor_mi)
	var kinds: Array = []
	for r in HomeFurniture.ROWS:
		if _group == "" or str(r["group"]) == _group:
			kinds.append(str(r["id"]))
	var cols := 6
	for i in kinds.size():
		var n := HomeFurnitureBuilder.build_node({"kind": kinds[i]})
		n.position = Vector3(float(i % cols) * 2.6 - 6.5, 0.0, float(i / cols) * 2.8 - 4.0)
		root.add_child(n)
		var lbl := Label3D.new()
		lbl.text = str(kinds[i])
		lbl.pixel_size = 0.004
		lbl.modulate = Color(0.1, 0.1, 0.1)
		lbl.position = n.position + Vector3(0, 0.02, 1.25)
		lbl.rotation = Vector3(-PI * 0.5, 0, 0)
		root.add_child(lbl)
	var cam := Camera3D.new()
	cam.fov = 45.0
	root.add_child(cam)
	cam.look_at_from_position(Vector3(-0.5, 9.5, 12.0), Vector3(-0.5, 0.3, 0.0))
	cam.current = true


func _process(_d: float) -> bool:
	_frames += 1
	if _frames == 14:
		get_root().get_texture().get_image().save_png(_out)
		print("home_furniture_look wrote ", _out)
		return true
	return false
