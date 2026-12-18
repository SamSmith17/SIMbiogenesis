extends Node3D

## Flat farmland (F-054 slices 7a and 8): stalks or haulms as MultiMeshes inside
## TerraceRuntime's near range and terrace-canopy sheets beyond it. Wheat,
## barley and rye stand as clumps of tillers in a cereal_field carpet sheet a
## little lower than the ears, drawn near and far. Fallow and meadows stay
## bare. The cap and the points come from FieldRowVisual. This node does not
## touch hillside terraces.
##
## A field is cut into CELL_M squares: each square has its own clumps and its
## own sheet, so the near / far switch (measured to a node's middle) happens
## square by square and a big field is never bare round the player. Sheets
## follow the ground (a vertex every SHEET_STEP_M) and their walls carry the
## shader's ragged fringe.

const _CANOPY_SHADER := preload("res://core/terrace/terrace_canopy.gdshader")
const _CEREAL_SHADER := preload("res://vegetation/cereal_field.gdshader")
const _CROP_SHADER := preload("res://vegetation/garden_crop.gdshader")

const CELL_M := 32.0
const SHEET_STEP_M := 2.5
## The cereal carpet stops this far inside the field's edge, so the edge
## clumps stand in front of its wall.
const CEREAL_INSET_M := 0.35

var _loader: Node = null
var _sig := ""
var _wait := 0.0
var _canopies: Dictionary = {}
var _crops: Dictionary = {}
var _cereals: Dictionary = {}
var _cereal_crops: Dictionary = {}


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
	_cereal_crops.clear()
	var rows: Array = loader.call("_field_row_records")
	_sig = _sig_of(rows)
	for rec in rows:
		_build_one(rec as Dictionary)
	_push_phase(rows)


func _sig_of(rows: Array) -> String:
	var parts: PackedStringArray = []
	for rec in rows:
		var d: Dictionary = rec
		parts.append("%s:%s:%d" % [str(d["tag"]), str(d["crop"]), int(d["n"])])
	parts.sort()
	return "|".join(parts)


func _process(delta: float) -> void:
	if _loader == null:
		return
	_wait += delta
	if _wait < 1.0:
		return
	_wait = 0.0
	# No ground heights for the once-a-second look: only a rebuild needs them.
	var rows: Array = _loader.call("_field_row_records", false)
	if _sig_of(rows) != _sig:
		rebuild(_loader)
		return
	_push_phase(rows)


func _build_one(rec: Dictionary) -> void:
	var plan: Dictionary = rec["plan"]
	var pic := str(plan.get("picture", "bare"))
	if pic == "bare":
		return
	var mesh_id := str(plan.get("mesh", ""))
	if mesh_id.is_empty():
		return
	var tag := str(rec["tag"])
	var root := Node3D.new()
	root.name = "Field_%s" % tag
	add_child(root)
	var crop_mat := ShaderMaterial.new()
	crop_mat.shader = _CROP_SHADER
	if pic == "cereal":
		_cereal_crops[tag] = crop_mat
		crop_mat.set_shader_parameter("ripen_from", FieldRowVisual.CEREAL_RIPEN_FROM)
		crop_mat.set_shader_parameter("ripe_foliage", _col(plan.get("ripe", [])))
		crop_mat.set_shader_parameter("sway", 0.03)
		_build_cereal_sheets(root, rec, plan)
	else:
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
			var k := 0
			for sheet in _sheet_meshes(rec["points"]):
				var cn := MeshInstance3D.new()
				cn.name = "Canopy_%d" % k
				k += 1
				cn.mesh = sheet
				cn.material_override = canopy_mat
				cn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				cn.visibility_range_begin = TerraceRuntime.CANOPY_FROM_M
				cn.visibility_range_begin_margin = 10.0
				cn.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
				cn.set_meta("skip_prop_collision", true)
				root.add_child(cn)
	_build_tufts(root, rec, plan, mesh_id, crop_mat)


## The clumps, one MultiMesh per CELL_M square, each drawn to CROP_DRAW_M.
func _build_tufts(root: Node3D, rec: Dictionary, plan: Dictionary, mesh_id: String, mat: ShaderMaterial) -> void:
	var placed: Array = rec["placed"]
	if placed.is_empty():
		return
	var info := GardenCrops.info(mesh_id)
	var cycle := float(plan.get("cycle", 120.0))
	var mature := float(info.get("mature", 0.7))
	var mesh := GardenCrops.mesh(mesh_id)
	var cells: Dictionary = {}
	for p in placed:
		var d: Dictionary = p
		var key := Vector2i(floori(float(d["x"]) / CELL_M), floori(float(d["z"]) / CELL_M))
		if not cells.has(key):
			cells[key] = []
		(cells[key] as Array).append(d)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(rec["seed"])
	var keys := cells.keys()
	keys.sort()
	var shadow := bool(info.get("shadow", false))
	for ci in keys.size():
		var pts: Array = cells[keys[ci]]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = mesh
		mm.instance_count = pts.size()
		for n in pts.size():
			var p: Dictionary = pts[n]
			var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(0.85, 1.12))
			mm.set_instance_transform(n, Transform3D(b, Vector3(float(p["x"]), float(p["y"]), float(p["z"]))))
			mm.set_instance_custom_data(n, Color(0.0, cycle, mature, rng.randf()))
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Crop_%d" % ci
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow \
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = TerraceRuntime.CROP_DRAW_M
		mmi.visibility_range_end_margin = 10.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		mmi.set_meta("skip_prop_collision", true)
		root.add_child(mmi)


## The cereal carpet: the cereal shader on sheets inset from the edge, always
## drawn, its top at CEREAL_SHEET_FRAC of the blade height.
func _build_cereal_sheets(root: Node3D, rec: Dictionary, plan: Dictionary) -> void:
	var tag := str(rec["tag"])
	var mat := ShaderMaterial.new()
	mat.shader = _CEREAL_SHADER
	mat.set_shader_parameter("blade_h", float(plan.get("blade_h", 0.9)) * FieldRowVisual.CEREAL_SHEET_FRAC)
	mat.set_shader_parameter("cereal_form", float(FieldRowVisual.cereal_form(str(rec.get("crop", "")))))
	mat.set_shader_parameter("young", _col(plan.get("young", [])))
	mat.set_shader_parameter("ripe_color", _col(plan.get("ripe", [])))
	mat.set_shader_parameter("wind_strength", 0.04)
	mat.set_shader_parameter("wind_profile", 3.0)
	mat.set_shader_parameter("sway_frequency", 0.9)
	mat.set_shader_parameter("growth", 0.0)
	mat.set_shader_parameter("ripe", 0.0)
	_cereals[tag] = mat
	var poly: PackedVector2Array = rec["points"]
	var inset := Geometry2D.offset_polygon(poly, -CEREAL_INSET_M)
	var driver := get_node_or_null("/root/VegetationWindDriver")
	var k := 0
	for piece in inset:
		var pp: PackedVector2Array = piece
		if Geometry2D.is_polygon_clockwise(pp) != Geometry2D.is_polygon_clockwise(poly):
			continue
		for sheet in _sheet_meshes(pp):
			var mi := MeshInstance3D.new()
			mi.name = "Cereal_%d" % k
			k += 1
			mi.mesh = sheet
			mi.material_override = mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.set_meta("skip_prop_collision", true)
			root.add_child(mi)
			if driver != null and driver.has_method("register_mesh_instance"):
				driver.call("register_mesh_instance", mi)


func _push_phase(rows: Array) -> void:
	for rec in rows:
		var d: Dictionary = rec
		var tag := str(d["tag"])
		if _cereals.has(tag):
			var ph := FieldRowVisual.cereal_phase(str(d.get("field_stage", "")), float(d["crop_pct"]))
			var g := float(ph["growth"])
			(_cereals[tag] as ShaderMaterial).set_shader_parameter("growth", g)
			(_cereals[tag] as ShaderMaterial).set_shader_parameter("ripe", float(ph["ripe"]))
			if _cereal_crops.has(tag):
				# The clumps follow the same phase: nothing standing below 0.04.
				(_cereal_crops[tag] as ShaderMaterial).set_shader_parameter("fixed_f", g if g >= 0.04 else 0.0)
			continue
		var f := FieldRowVisual.fixed_f(float(d["crop_pct"]))
		if _crops.has(tag):
			(_crops[tag] as ShaderMaterial).set_shader_parameter("fixed_f", f)
		if _canopies.has(tag):
			(_canopies[tag] as ShaderMaterial).set_shader_parameter("fixed_f", f)


func _ground(x: float, z: float) -> float:
	if _loader != null and _loader.has_method("ground_height_at"):
		return float(_loader.call("ground_height_at", x, z)) + 0.15
	return 0.15


## One sheet per CELL_M square of `poly`, see sheet_mesh.
func _sheet_meshes(poly: PackedVector2Array) -> Array:
	var out: Array = []
	if poly.size() < 3:
		return out
	var lo := poly[0]
	var hi := poly[0]
	for p in poly:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	for cx in range(floori(lo.x / CELL_M), floori(hi.x / CELL_M) + 1):
		for cz in range(floori(lo.y / CELL_M), floori(hi.y / CELL_M) + 1):
			var x0 := float(cx) * CELL_M
			var z0 := float(cz) * CELL_M
			var cell := PackedVector2Array([Vector2(x0, z0), Vector2(x0 + CELL_M, z0),
				Vector2(x0 + CELL_M, z0 + CELL_M), Vector2(x0, z0 + CELL_M)])
			for piece in Geometry2D.intersect_polygons(poly, cell):
				var pp: PackedVector2Array = piece
				if pp.size() < 3 or Geometry2D.is_polygon_clockwise(pp) != Geometry2D.is_polygon_clockwise(poly):
					continue
				var m := sheet_mesh(pp, Callable(self, "_ground"))
				if m != null:
					out.append(m)
	return out


## A crop sheet over `piece`: a top that follows the ground (boundary split
## every SHEET_STEP_M, a world-anchored grid inside, Delaunay), and a wall round
## the edge. UV = world XZ; UV2.y = 1 on the top and at a wall's top, 0 at its
## foot; UV2.x = 1 on the walls (the terrace canopy's contract).
static func sheet_mesh(piece: PackedVector2Array, ground: Callable) -> ArrayMesh:
	var ring := PackedVector2Array()
	for i in piece.size():
		var a := piece[i]
		var b := piece[(i + 1) % piece.size()]
		var n := maxi(1, ceili(a.distance_to(b) / SHEET_STEP_M))
		for k in n:
			ring.append(a.lerp(b, float(k) / float(n)))
	var pts := ring.duplicate()
	var lo := piece[0]
	var hi := piece[0]
	for p in piece:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	var gx := ceilf(lo.x / SHEET_STEP_M) * SHEET_STEP_M
	while gx < hi.x:
		var gz := ceilf(lo.y / SHEET_STEP_M) * SHEET_STEP_M
		while gz < hi.y:
			var q := Vector2(gx, gz)
			if Geometry2D.is_point_in_polygon(q, piece) and _far_from(q, ring, SHEET_STEP_M * 0.35):
				pts.append(q)
			gz += SHEET_STEP_M
		gx += SHEET_STEP_M
	var tris := Geometry2D.triangulate_delaunay(pts)
	if tris.is_empty():
		return null
	var hy := PackedFloat32Array()
	hy.resize(pts.size())
	for i in pts.size():
		hy[i] = float(ground.call(pts[i].x, pts[i].y))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var t := 0
	var any := false
	while t + 2 < tris.size():
		var ia := tris[t]
		var ib := tris[t + 1]
		var ic := tris[t + 2]
		t += 3
		var cen := (pts[ia] + pts[ib] + pts[ic]) / 3.0
		if not Geometry2D.is_point_in_polygon(cen, piece):
			continue
		any = true
		# Clockwise from above (Godot's front face is clockwise).
		var cr := (pts[ib] - pts[ia]).cross(pts[ic] - pts[ia])
		var order := [ia, ic, ib] if cr < 0.0 else [ia, ib, ic]
		for idx in order:
			var p: Vector2 = pts[idx]
			st.set_uv(p)
			st.set_uv2(Vector2(0.0, 1.0))
			st.set_color(Color.WHITE)
			st.add_vertex(Vector3(p.x, hy[idx], p.y))
	if not any:
		return null
	for i in ring.size():
		var a: Vector2 = ring[i]
		var e: Vector2 = ring[(i + 1) % ring.size()]
		var ya := hy[i]
		var ye := hy[(i + 1) % ring.size()]
		for q in [[a, ya, 0.0], [e, ye, 0.0], [e, ye, 1.0], [a, ya, 0.0], [e, ye, 1.0], [a, ya, 1.0]]:
			var p: Vector2 = q[0]
			st.set_uv(p)
			st.set_uv2(Vector2(1.0, float(q[2])))
			st.set_color(Color.WHITE)
			st.add_vertex(Vector3(p.x, float(q[1]), p.y))
	st.generate_normals()
	return st.commit()


static func _far_from(q: Vector2, ring: PackedVector2Array, r: float) -> bool:
	var r2 := r * r
	for p in ring:
		if q.distance_squared_to(p) < r2:
			return false
	return true


func _col(raw: Variant) -> Color:
	if raw is Array and (raw as Array).size() >= 3:
		var a: Array = raw
		return Color(float(a[0]), float(a[1]), float(a[2]))
	return Color(0.36, 0.62, 0.2)
