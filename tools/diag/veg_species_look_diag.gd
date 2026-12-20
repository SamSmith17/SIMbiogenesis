extends SceneTree

## One picture of any vegetation species side by side in a plain studio: trees,
## shrubs, hedges, ferns. WINDOWED; run with APPDATA at a scratch folder.
##   Godot --path . --windowed --resolution 700x620 --script tools/diag/veg_species_look_diag.gd -- \
##     --ids=blackberry,lilac --out=<png> [--cols=4] [--view=side|close|low] [--autumn=0..1]
##     [--leaf=0..1] [--far | --distant] [--set=shrub_arch:0.4,shrub_stems:2] [--row=3]
## --row = that many copies in a line along X (a hedge). Prints triangles, size and build time.

var _out := "user://veg_species_look.png"
var _ids: PackedStringArray = []
var _cols := 4
var _view := "side"
var _autumn := 0.0
var _leaf := 1.0
var _far := 1.0
var _row := 1
var _set := {}
var _i := -1
var _wait := 0
var _shots: Array[Image] = []
var _holder: Node3D
var _cam: Camera3D
var _person: MeshInstance3D


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var v := a.get_slice("=", 1)
		if a.begins_with("--out="): _out = v
		elif a.begins_with("--ids="): _ids = v.split(",", false)
		elif a.begins_with("--cols="): _cols = int(v)
		elif a.begins_with("--view="): _view = v
		elif a.begins_with("--autumn="): _autumn = float(v)
		elif a.begins_with("--leaf="): _leaf = float(v)
		elif a == "--far": _far = VegShrubBuilder.FAR_DETAIL
		elif a == "--distant": _far = VegShrubBuilder.DISTANT_DETAIL
		elif a.begins_with("--row="): _row = int(v)
		elif a.begins_with("--set="):
			for kv in v.split(",", false):
				var x := kv.get_slice(":", 1)
				_set[kv.get_slice(":", 0)] = float(x) if x.is_valid_float() else x
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.74, 0.82, 0.90)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.62, 0.68, 0.76)
	e.ambient_light_energy = 0.75
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.75, 0.7, 0.0)
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	root.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.36, 0.33, 0.24)
	gm.roughness = 1.0
	ground.material_override = gm
	root.add_child(ground)
	_person = MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.height = 1.75
	cm.radius = 0.22
	_person.mesh = cm
	var ps := StandardMaterial3D.new()
	ps.albedo_color = Color(0.75, 0.35, 0.2)
	_person.material_override = ps
	root.add_child(_person)
	_holder = Node3D.new()
	root.add_child(_holder)
	_cam = Camera3D.new()
	_cam.fov = 34.0
	root.add_child(_cam)
	_cam.current = true
	get_root().msaa_3d = Viewport.MSAA_4X


func _next() -> bool:
	_i += 1
	for c in _holder.get_children():
		c.free()
	if _i >= _ids.size():
		return false
	var id := _ids[_i]
	var s := VegetationStyleConfig.defaults()
	s.merge(_set, true)
	if _far < 1.0:
		s["_shrub_detail"] = _far
	var t0 := Time.get_ticks_usec()
	var mesh := VegetationCardFactory.mesh_for_species(id, s)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var tris := 0
	for k in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(k)
		var idx: Variant = arr[Mesh.ARRAY_INDEX]
		tris += ((idx as PackedInt32Array).size() if idx != null else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
		var m := mesh.surface_get_material(k) as ShaderMaterial
		if m == null:
			m = VegetationCardFactory.material_for_species(id, s)
			mesh.surface_set_material(k, m)
		m.set_shader_parameter("autumn", _autumn)
		m.set_shader_parameter("leaf_coverage", _leaf)
		m.set_shader_parameter("deciduousness", VegSpeciesRegistry.deciduousness_for(id))
		m.set_shader_parameter("veg_fill", 0.25)
		m.set_shader_parameter("veg_haze_mul", 0.0)
	for k in _row:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.position.x = (float(k) - float(_row - 1) * 0.5) * 2.0
		_holder.add_child(mi)
	var b := mesh.get_aabb()
	print("look %-20s %6d tris  %.2f x %.2f x %.2f m  foot %.3f  %.0f ms" % [id, tris, b.size.x, b.size.y, b.size.z, b.position.y, ms])
	var span := maxf(b.size.y, maxf(b.size.x, 2.0 * float(_row) if _row > 1 else 0.0) * 0.9)
	var mid := Vector3(0, b.size.y * 0.48, 0)
	_person.position = Vector3(-b.size.x * 0.5 * (1.0 if _row < 2 else float(_row)) - 0.5, 0.875, -0.6 - span * 0.25)
	match _view:
		"close":
			_cam.look_at_from_position(Vector3(span * 0.25, b.size.y * 0.6, b.size.z * 0.5 + span * 0.55), Vector3(0, b.size.y * 0.6, 0))
		"low":
			_cam.look_at_from_position(Vector3(span * 0.5, 1.7, span * 1.7), mid)
		_:
			_cam.look_at_from_position(Vector3(span * 0.7, b.size.y * 0.75 + span * 0.15, span * 1.85), mid)
	return true


func _process(_d: float) -> bool:
	if _i < 0:
		_next()
		_wait = 10
		return false
	_wait -= 1
	if _wait > 0:
		return false
	var shot := get_root().get_texture().get_image()
	shot.resize(640, int(640.0 * shot.get_height() / shot.get_width()), Image.INTERPOLATE_LANCZOS)
	_shots.append(shot)
	_wait = 5
	if _next():
		return false
	var cw := _shots[0].get_width()
	var ch := _shots[0].get_height()
	var rows := ceili(float(_shots.size()) / float(_cols))
	var sheet := Image.create(cw * mini(_cols, _shots.size()), ch * rows, false, Image.FORMAT_RGB8)
	for k in _shots.size():
		_shots[k].convert(Image.FORMAT_RGB8)
		sheet.blit_rect(_shots[k], Rect2i(0, 0, cw, ch), Vector2i((k % _cols) * cw, (k / _cols) * ch))
	sheet.save_png(_out)
	print("look wrote ", _out)
	return true
