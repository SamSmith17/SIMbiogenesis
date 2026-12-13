extends Node3D

## Flat farmland (F-054 slice 7a): one MultiMesh of stalks or haulms inside
## TerraceRuntime's near range, and one terrace-canopy sheet beyond it.
## Wheat, barley and rye are ONE cereal_field sheet on the polygon (slice 8a);
## fallow and meadows stay bare. The cap and the points come from
## FieldRowVisual. This node does not touch hillside terraces.

const _CANOPY_SHADER := preload("res://core/terrace/terrace_canopy.gdshader")
const _CEREAL_SHADER := preload("res://vegetation/cereal_field.gdshader")
const _CROP_SHADER := preload("res://vegetation/garden_crop.gdshader")

var _loader: Node = null
var _sig := ""
var _wait := 0.0
var _canopies: Dictionary = {}
var _crops: Dictionary = {}
var _cereals: Dictionary = {}


func rebuild(loader: Node) -> void:
	_loader = loader
	_wait = 0.0
	# free(), not queue_free(): a crop swap rebuilds under the same node name,
	# and the dying copy would still answer get_node until end of frame.
	for c in get_children():
		c.free()
	_canopies.clear()
	_crops.clear()
	_cereals.clear()
	var rows: Array = loader.call("_field_row_records")
	var parts: PackedStringArray = []
	for rec in rows:
		var d: Dictionary = rec
		parts.append("%s:%s:%d" % [str(d["tag"]), str(d["crop"]), int(d["n"])])
		_build_one(d)
	parts.sort()
	_sig = "|".join(parts)
	_push_phase(rows)


func _process(delta: float) -> void:
	if _loader == null:
		return
	_wait += delta
	if _wait < 1.0:
		return
	_wait = 0.0
	var rows: Array = _loader.call("_field_row_records")
	var parts: PackedStringArray = []
	for rec in rows:
		var d: Dictionary = rec
		parts.append("%s:%s:%d" % [str(d["tag"]), str(d["crop"]), int(d["n"])])
	parts.sort()
	var sig := "|".join(parts)
	if sig != _sig:
		rebuild(_loader)
		return
	_push_phase(rows)


func _build_one(rec: Dictionary) -> void:
	var plan: Dictionary = rec["plan"]
	if str(plan.get("picture", "bare")) == "bare":
		return
	if str(plan.get("picture", "")) == "cereal":
		_build_cereal(rec, plan)
		return
	var mesh_id := str(plan.get("mesh", ""))
	if mesh_id.is_empty():
		return
	var pts: PackedVector2Array = rec["points"]
	var tag := str(rec["tag"])
	var root := Node3D.new()
	root.name = "Field_%s" % tag
	add_child(root)
	var crop_mat := ShaderMaterial.new()
	crop_mat.shader = _CROP_SHADER
	_crops[tag] = crop_mat
	if bool(plan.get("canopy", false)):
		var canopy_mat := ShaderMaterial.new()
		canopy_mat.shader = _CANOPY_SHADER
		canopy_mat.set_shader_parameter("cycle", float(plan.get("cycle", 120.0)))
		canopy_mat.set_shader_parameter("height_m", float(plan.get("height_m", 0.9)))
		canopy_mat.set_shader_parameter("young", _col(plan.get("young", [])))
		canopy_mat.set_shader_parameter("ripe", _col(plan.get("ripe", [])))
		canopy_mat.set_shader_parameter("ripen_from", 0.78 if float(plan.get("food", 0.0)) > 0.0 else 0.9)
		_canopies[tag] = canopy_mat
		var sheet := _canopy_mesh(pts)
		if sheet != null:
			var cn := MeshInstance3D.new()
			cn.name = "Canopy"
			cn.mesh = sheet
			cn.material_override = canopy_mat
			cn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			cn.visibility_range_begin = TerraceRuntime.CANOPY_FROM_M
			cn.visibility_range_begin_margin = 10.0
			cn.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			cn.set_meta("skip_prop_collision", true)
			root.add_child(cn)
	var info := GardenCrops.info(mesh_id)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = GardenCrops.mesh(mesh_id)
	var placed: Array = rec["placed"]
	mm.instance_count = placed.size()
	var cycle := float(plan.get("cycle", 120.0))
	var mature := float(info.get("mature", 0.7))
	var rng := RandomNumberGenerator.new()
	rng.seed = int(rec["seed"])
	for n in placed.size():
		var p: Dictionary = placed[n]
		var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(0.85, 1.12))
		mm.set_instance_transform(n, Transform3D(b, Vector3(float(p["x"]), float(p["y"]), float(p["z"]))))
		mm.set_instance_custom_data(n, Color(0.0, cycle, mature, rng.randf()))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Crop"
	mmi.multimesh = mm
	mmi.material_override = crop_mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if bool(info.get("shadow", false)) \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = TerraceRuntime.CROP_DRAW_M
	mmi.visibility_range_end_margin = 10.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mmi.set_meta("skip_prop_collision", true)
	root.add_child(mmi)


## One draped sheet, the cereal shader, no MultiMesh and no terrace canopy.
func _build_cereal(rec: Dictionary, plan: Dictionary) -> void:
	var sheet := _canopy_mesh(rec["points"])
	if sheet == null:
		return
	var tag := str(rec["tag"])
	var root := Node3D.new()
	root.name = "Field_%s" % tag
	add_child(root)
	var mat := ShaderMaterial.new()
	mat.shader = _CEREAL_SHADER
	mat.set_shader_parameter("blade_h", float(plan.get("blade_h", 0.9)))
	mat.set_shader_parameter("cereal_form", float(FieldRowVisual.cereal_form(str(rec.get("crop", "")))))
	mat.set_shader_parameter("young", _col(plan.get("young", [])))
	mat.set_shader_parameter("ripe_color", _col(plan.get("ripe", [])))
	mat.set_shader_parameter("wind_strength", 0.04)
	mat.set_shader_parameter("wind_profile", 3.0)
	mat.set_shader_parameter("sway_frequency", 0.9)
	mat.set_shader_parameter("growth", 0.0)
	mat.set_shader_parameter("ripe", 0.0)
	_cereals[tag] = mat
	var mi := MeshInstance3D.new()
	mi.name = "Cereal"
	mi.mesh = sheet
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta("skip_prop_collision", true)
	root.add_child(mi)
	var driver := get_node_or_null("/root/VegetationWindDriver")
	if driver != null and driver.has_method("register_mesh_instance"):
		driver.call("register_mesh_instance", mi)


func _push_phase(rows: Array) -> void:
	for rec in rows:
		var d: Dictionary = rec
		var tag := str(d["tag"])
		if _cereals.has(tag):
			var ph := FieldRowVisual.cereal_phase(str(d.get("field_stage", "")), float(d["crop_pct"]))
			(_cereals[tag] as ShaderMaterial).set_shader_parameter("growth", float(ph["growth"]))
			(_cereals[tag] as ShaderMaterial).set_shader_parameter("ripe", float(ph["ripe"]))
		var f := FieldRowVisual.fixed_f(float(d["crop_pct"]))
		if _crops.has(tag):
			(_crops[tag] as ShaderMaterial).set_shader_parameter("fixed_f", f)
		if _canopies.has(tag):
			(_canopies[tag] as ShaderMaterial).set_shader_parameter("fixed_f", f)


func _ground(x: float, z: float) -> float:
	if _loader != null and _loader.has_method("ground_height_at"):
		return float(_loader.call("ground_height_at", x, z)) + 0.15
	return 0.15


func _canopy_mesh(poly: PackedVector2Array) -> ArrayMesh:
	var idx := Geometry2D.triangulate_polygon(poly)
	if idx.is_empty():
		return null
	# UV2 matches the terrace canopy: y = 1 on the top (the shader lifts it to
	# the crop height), y = 0 at the floor, x = 1 on the sides. Each corner
	# sits on its own ground, or a slope buries the sheet.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var t := 0
	while t + 2 < idx.size():
		for k in 3:
			var p: Vector2 = poly[idx[t + k]]
			st.set_uv(Vector2(p.x, p.y))
			st.set_uv2(Vector2(0.0, 1.0))
			st.set_color(Color.WHITE)
			st.add_vertex(Vector3(p.x, _ground(p.x, p.y), p.y))
		t += 3
	var n := poly.size()
	for i in n:
		var a: Vector2 = poly[i]
		var e: Vector2 = poly[(i + 1) % n]
		for q in [[a, 0.0], [e, 0.0], [e, 1.0], [a, 0.0], [e, 1.0], [a, 1.0]]:
			var p: Vector2 = q[0]
			st.set_uv(Vector2(p.x, p.y))
			st.set_uv2(Vector2(1.0, float(q[1])))
			st.set_color(Color.WHITE)
			st.add_vertex(Vector3(p.x, _ground(p.x, p.y), p.y))
	st.generate_normals()
	return st.commit()


func _col(raw: Variant) -> Color:
	if raw is Array and (raw as Array).size() >= 3:
		var a: Array = raw
		return Color(float(a[0]), float(a[1]), float(a[2]))
	return Color(0.36, 0.62, 0.2)
