extends SceneTree

## Bare broadleaf trees at Forking / Branch thickness settings, side by side, in
## winter (leaves left out), to judge the two Tune-look sliders. WINDOWED; run
## with APPDATA at a scratch folder.
##   Godot --path . --windowed --resolution 1600x700 --script tools/diag/tree_branch_look_diag.gd -- --out=<png> --species=maple
## Prints each tree's triangle count and how many bark surfaces it has.

var _out := "user://tree_branch_look.png"
var _species := "maple"
var _frames := 0


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(6)
		elif a.begins_with("--species="):
			_species = a.substr(10)
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.78, 0.84, 0.9)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.62, 0.66)
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.8, 0.6, 0.0)
	root.add_child(sun)
	var cases := [[0.0, 1.0], [0.5, 1.0], [1.0, 1.0], [0.5, 2.0], [1.0, 2.2]]
	var base := VegetationStyleConfig.defaults()
	var x := 0.0
	var first_w := -1.0
	for c in cases:
		var s := base.duplicate()
		s["deciduous_branch_forking"] = float(c[0])
		s["deciduous_branch_thickness"] = float(c[1])
		s[VegStyleStore.KEY_USER_FAMILY] = ["deciduous_branch_forking", "deciduous_branch_thickness"]
		var mesh := VegetationCardFactory.mesh_for_canopy_lod(_species, s, VegetationCardFactory.CanopyLodTier.NEAR)
		var mi := MeshInstance3D.new()
		var am := ArrayMesh.new()
		var tris := 0
		var bark := 0
		for i in mesh.get_surface_count():
			var mat := mesh.surface_get_material(i)
			var sh := ""
			if mat is ShaderMaterial and (mat as ShaderMaterial).shader != null:
				sh = (mat as ShaderMaterial).shader.resource_path
			if c == cases[0]:
				print("tree_branch_look surface %d: %s %s" % [i, sh, mat.get_class() if mat != null else "none"])
			if sh.find("bark") < 0 and not (mat is StandardMaterial3D):
				continue
			bark += 1
			var arr := mesh.surface_get_arrays(i)
			am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			var idx: Variant = arr[Mesh.ARRAY_INDEX]
			tris += ((idx as PackedInt32Array).size() if idx != null else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.32, 0.25, 0.2)
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		for i in am.get_surface_count():
			am.surface_set_material(i, m)
		mi.mesh = am
		var aabb := am.get_aabb()
		if first_w < 0.0:
			first_w = aabb.size.x
		mi.position = Vector3(x - aabb.get_center().x, 0, 0)
		x += aabb.size.x + 3.0
		root.add_child(mi)
		print("tree_branch_look forking %.1f thickness %.1f: %d bark surfaces, %d triangles, %.1f m tall" % [c[0], c[1], bark, tris, aabb.size.y])
	var cam := Camera3D.new()
	cam.fov = 40.0
	root.add_child(cam)
	var mid := ((x - 3.0) - first_w) * 0.5
	cam.look_at_from_position(Vector3(mid, 9.0, 62.0), Vector3(mid, 8.0, 0.0))
	cam.current = true


func _process(_d: float) -> bool:
	_frames += 1
	if _frames == 12:
		get_root().get_texture().get_image().save_png(_out)
		print("tree_branch_look wrote ", _out)
		return true
	return false
