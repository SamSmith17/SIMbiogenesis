class_name LibraryThumbs
extends RefCounted

## The U-menu designer pictures that are not "whatever ModelCatalog builds
## from an empty spec". Each kind returns a Node3D. Optional metas on the
## root (thumb_center, thumb_radius, thumb_yaw, thumb_pitch, thumb_wait)
## tell ThumbRenderer how to frame it.

const KINDS: Array[String] = [
	"building_designer", "batterylab", "ctrllab", "netlab", "mud_building",
	"materials", "linkage_lab", "esplab", "windlab", "peltonlab", "farmbotlab",
	"spaces_dining", "spaces_laundry", "spaces_power", "spaces_server",
]

const SOAK_PRESET := "res://core/linkage/presets/ll_starshade_v1_soak_2026.json"

const _DIAGRAM := preload("res://scenes/ui/esplab_diagram.gd")


static func has(kind: String) -> bool:
	return kind in KINDS


static func build(kind: String) -> Node3D:
	match kind:
		"building_designer":
			return _house()
		"batterylab":
			return BattBuilder.build_node(BattPresets.builtin("rack_48v_105"), "BatteryPack")
		"ctrllab":
			return CtrlBuilder.build_node(CtrlPresets.builtin("eg4_6000xp"), "Controller")
		"netlab":
			return _router()
		"mud_building":
			return _mud()
		"materials":
			return _cube()
		"linkage_lab":
			return _starshade()
		"esplab":
			return _pinout()
		"windlab":
			return _wind()
		"peltonlab":
			return _pelton()
		"farmbotlab":
			return _growbots()
		"spaces_dining":
			return SpaceRoomBuilder.build_node(SpaceDesign.preset("dining_12"), "Dining")
		"spaces_laundry":
			return SpaceRoomBuilder.build_node(SpaceDesign.preset("laundry_pair"), "Laundry")
		"spaces_power":
			return BankBuilder.build_node(BankSpec.of_pack(BattPresets.builtin("rack_48v_105"), 1, 2), "Bank")
		"spaces_server":
			return _router()
	return null


static func _house() -> Node3D:
	var spec := BuildingPresets.cottage()
	var els: Array = spec.get("elements", []) as Array
	for i in els.size():
		if not (els[i] is Dictionary):
			continue
		var el: Dictionary = (els[i] as Dictionary).duplicate(true)
		if el.has("lit"):
			el["lit"] = "on"
		els[i] = el
	spec["elements"] = els
	var house := BuildingBuilder.build_node(spec)
	_glow_windows(house)
	# Edge 0 (door, porch, windows, sconce) faces -Z. Sit the camera there.
	house.set_meta("thumb_yaw", 150.0)
	house.set_meta("thumb_pitch", 14.0)
	return house


static func _glow_windows(n: Node) -> void:
	if n is MeshInstance3D and n.has_meta("bld_lit"):
		var mi := n as MeshInstance3D
		if mi.material_override is StandardMaterial3D:
			var mat := (mi.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
			mat.emission_enabled = true
			mat.emission_energy_multiplier = 1.8
			mi.material_override = mat
	if n is Light3D:
		(n as Light3D).visible = true
	for c in n.get_children():
		_glow_windows(c)


static func _router() -> Node3D:
	var src: Dictionary = NetCatalog.row("gen_router")
	var row: Dictionary = src.duplicate(true)
	row["wifi_bands"] = ["2.4", "5"]
	row["wifi_ap"] = true
	row["size_mm"] = [260.0, 45.0, 160.0]
	var sz := NetPlace.size_of(row)
	var b := NetBuilder.new()
	b.name = "NetThumb"
	b._label_mode = "none"
	b._device("d", {"row": row, "label": "", "powered": true, "state": "ok", "lit": {}},
		Vector3(0.0, sz.y * 0.5, 0.0), sz, false)
	var dev := b.get_node_or_null("Dev_d") as Node3D
	if dev != null:
		# Antenna rods stand at the back corners. The mark sits in the gap
		# between them, just above the case.
		var at := Vector3(0.0, sz.y * 0.5 + 0.055, -sz.z * 0.5 + 0.02)
		dev.add_child(_wifi(at))
	b.set_meta("thumb_center", Vector3(0.0, sz.y * 0.5 + 0.06, -0.02))
	b.set_meta("thumb_radius", 0.16)
	return b


static func _wifi(at: Vector3) -> Node3D:
	var mark := Node3D.new()
	mark.name = "WifiMark"
	mark.position = at
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.35, 0.92, 1.0)
	var dot := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.005
	sph.height = 0.01
	dot.mesh = sph
	dot.material_override = mat
	mark.add_child(dot)
	for i in 3:
		_arc(mark, 0.012 + float(i) * 0.010, mat)
	return mark


static func _arc(parent: Node3D, radius: float, mat: Material) -> void:
	var n := 9
	var a0 := deg_to_rad(42.0)
	var a1 := deg_to_rad(138.0)
	for i in n:
		var t0 := lerpf(a0, a1, float(i) / float(n))
		var t1 := lerpf(a0, a1, float(i + 1) / float(n))
		var mid := (t0 + t1) * 0.5
		var box := BoxMesh.new()
		box.size = Vector3(radius * (t1 - t0) * 1.25, 0.0035, 0.0035)
		var mi := MeshInstance3D.new()
		mi.mesh = box
		mi.material_override = mat
		mi.position = Vector3(cos(mid), sin(mid), 0.0) * radius
		mi.rotation.z = mid + PI * 0.5
		parent.add_child(mi)


static func _mud() -> Node3D:
	var spec := MudBuildingSpec.new()
	spec.loops = [PackedVector2Array([
		Vector2(0, 0), Vector2(4000, 0), Vector2(4000, 2800), Vector2(0, 2800),
	])]
	spec.height_mm = 2400.0
	spec.layer_height_mm = 80.0
	spec.openings = [{"loop_index": 0, "t0": 0.08, "t1": 0.16, "lintel_mm": 1600.0}]
	var root := Node3D.new()
	root.name = "MudThumb"
	var walls := MudBuildingStructureBuilder.build_node(spec.to_dict())
	root.add_child(walls)
	var printer := ModelCatalog.instantiate("mud_printer")
	if printer != null:
		printer.name = "Printer"
		var bb := DesignGallery.model_aabb(printer)
		var wbb := DesignGallery.model_aabb(walls)
		if bb.size.length() > 0.05:
			var center := bb.get_center()
			var want_x := wbb.position.x + wbb.size.x + 0.6 + bb.size.x * 0.5
			printer.position = Vector3(want_x - center.x, -bb.position.y, -center.z)
		root.add_child(printer)
	return root


static func _cube() -> Node3D:
	var root := Node3D.new()
	root.name = "MaterialCube"
	_face(root, Vector3(1, 0, 0), "copper")
	_face(root, Vector3(-1, 0, 0), "stainless")
	_face(root, Vector3(0, 1, 0), "glass")
	_face(root, Vector3(0, -1, 0), "concrete")
	_face(root, Vector3(0, 0, 1), "plywood")
	_face(root, Vector3(0, 0, -1), "lumber")
	# Corner toward the camera: copper, glass and plywood.
	root.set_meta("thumb_yaw", 45.0)
	root.set_meta("thumb_pitch", 32.0)
	return root


static func _face(parent: Node3D, normal: Vector3, mat_id: String) -> void:
	var s := 0.5
	var y := normal.normalized()
	var ref := Vector3.FORWARD if absf(y.dot(Vector3.UP)) > 0.9 else Vector3.UP
	var x := ref.cross(y).normalized()
	var z := x.cross(y).normalized()
	var plane := PlaneMesh.new()
	plane.size = Vector2(s, s)
	var mi := MeshInstance3D.new()
	mi.name = mat_id
	mi.mesh = plane
	mi.material_override = ParametricMaterialLibrary.make(mat_id)
	mi.transform = Transform3D(Basis(x, y, z), y * (s * 0.5))
	parent.add_child(mi)


static func _starshade() -> Node3D:
	var parsed: Variant = {}
	var f := FileAccess.open(SOAK_PRESET, FileAccess.READ)
	if f != null:
		parsed = JSON.parse_string(f.get_as_text())
	var spec: Dictionary = parsed if parsed is Dictionary else {}
	var node := LinkageStructureBuilder.build_node(spec, "StarShade")
	node.set_meta("thumb_label", str(spec.get("name", "")))
	return node


static func _pinout() -> Node3D:
	var spec := {"board": EspSpec.DEFAULT_BOARD}
	var d := EspDesign.solve(spec)
	var vp := SubViewport.new()
	vp.name = "PinoutView"
	vp.size = Vector2i(640, 400)
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var diag := _DIAGRAM.new() as Control
	diag.size = Vector2(640, 400)
	diag.set_design(d, spec)
	diag.fit()
	vp.add_child(diag)
	var root := Node3D.new()
	root.name = "EspPinout"
	root.add_child(vp)
	var plane := PlaneMesh.new()
	plane.size = Vector2(1.6, 1.0)
	var mi := MeshInstance3D.new()
	mi.name = "Pinout"
	mi.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = vp.get_texture()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	# PlaneMesh faces +Y. Stand it up so the normal is +Z (the camera sits on +Z).
	mi.transform = Transform3D(Basis(Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, -1, 0)), Vector3.ZERO)
	root.add_child(mi)
	root.set_meta("thumb_yaw", 0.0)
	root.set_meta("thumb_pitch", 0.0)
	root.set_meta("thumb_wait", 8)
	return root


static func _wind() -> Node3D:
	var node := WindLabBuilder.build_node(WindLabPresets.air30_spec(), "WindThumb")
	var rotor := (node as WindLabBuilder).rotor()
	if rotor != null:
		var c := _origin_in(node, rotor)
		node.set_meta("thumb_center", c)
		node.set_meta("thumb_radius", 0.95)
	return node


static func _pelton() -> Node3D:
	# The housing's window looks at the wheel edge-on. Hide the case and
	# look along the shaft (the runner spins about +X) so the cups face us.
	var node := PeltonLabBuilder.build_node({}, "PeltonThumb", {"housing_view": "hidden"})
	var runner := (node as PeltonLabBuilder).runner()
	var c := Vector3.ZERO
	var radius := 0.22
	if runner != null:
		c = _origin_in(node, runner)
		var bb := DesignGallery.model_aabb(runner)
		radius = maxf(bb.size.length() * 0.42, 0.12)
	node.set_meta("thumb_center", c)
	node.set_meta("thumb_radius", radius)
	# From the cup side of the shaft, so the generator sits behind the wheel.
	node.set_meta("thumb_yaw", 258.0)
	node.set_meta("thumb_pitch", 14.0)
	return node


static func _growbots() -> Node3D:
	var node := FarmBotBuilder.build_node({}, "GrowBots")
	# Default crops mature by ~150 days. Past that the bed is full, not fallow.
	node.set_days(400.0)
	return node


static func _origin_in(root: Node3D, n: Node3D) -> Vector3:
	var p := Vector3.ZERO
	var cur: Node = n
	while cur is Node3D and cur != root:
		p = (cur as Node3D).transform * p
		cur = cur.get_parent()
	return p
