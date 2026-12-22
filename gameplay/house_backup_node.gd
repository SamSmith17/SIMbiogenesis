class_name HouseBackupNode
extends Node3D

## A house's backup generator, its pad and its cord in the world (F-061 P3a, look only):
## HouseBackupMesh drawn in the house's plan frame, beside the rooms. Made by
## HouseInteriorBuilder after the house is built (attach_all); rebuilt with the house.

const NAME := "BackupPower"
const FAR_M := 120.0

static var _mats: Dictionary = {}

const TAG_TICK_S := 0.25
const TAG_FADE_PER_S := 5.0

var _tags: Array = []
var _tick := 0.0
var _want: Dictionary = {}       ## tag name -> shown


## Which tags the camera looks at, four times a second; each fades in and out.
func _process(delta: float) -> void:
	if _tags.is_empty():
		set_process(false)
		return
	_tick -= delta
	if _tick <= 0.0:
		_tick = TAG_TICK_S
		var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
		for lb_v: Variant in _tags:
			var lb := lb_v as Label3D
			if lb == null:
				continue
			var on := false
			if cam != null:
				var n_w := (global_transform.basis * (lb.get_meta("tag_n", Vector3.ZERO) as Vector3))
				on = HouseBackupParts.tag_looked_at(cam.global_position, -cam.global_transform.basis.z,
					lb.global_position, n_w.normalized() if n_w.length() > 1e-4 else Vector3.ZERO)
			_want[lb.name] = on
	for lb_v: Variant in _tags:
		var lb := lb_v as Label3D
		if lb == null:
			continue
		var a := lb.modulate.a
		var to := 1.0 if bool(_want.get(lb.name, false)) else 0.0
		if is_equal_approx(a, to):
			continue
		a = move_toward(a, to, delta * TAG_FADE_PER_S)
		lb.modulate.a = a
		lb.outline_modulate = Color(0, 0, 0, a * 0.85)
		lb.visible = a > 0.01


## The tag looked at now, "" when none (checks).
func shown_tags() -> PackedStringArray:
	var out := PackedStringArray()
	for lb_v: Variant in _tags:
		var lb := lb_v as Label3D
		if lb != null and lb.visible and lb.modulate.a > 0.5:
			out.append(lb.text)
	return out


## Adds the node under `inner` (the rooms' frame) when the plan has a generator.
static func attach_all(inner: Node3D, spec: Dictionary) -> void:
	var plan_v: Variant = spec.get("plan")
	if inner == null or not (plan_v is Dictionary):
		return
	var doc := HouseDoc.normalize((plan_v as Dictionary).duplicate(true))
	var tag_list := HouseBackupParts.tags(doc)
	var placed := bool((HouseBackupParts.of(doc)["generator"] as Dictionary)["placed"])
	if not placed and tag_list.is_empty():
		return
	var n := HouseBackupNode.new()
	n.name = NAME
	if placed:
		var hm := HouseBackupMesh.build(doc)
		var kept: Array = []
		var mesh := hm.to_mesh(HouseBackupMesh.SURFACES, kept)
		var mi := MeshInstance3D.new()
		mi.name = "Mesh"
		mi.mesh = mesh
		for s in kept.size():
			mi.set_surface_override_material(s, mat(str(kept[s])))
		mi.visibility_range_end = FAR_M
		mi.visibility_range_end_margin = 4.0
		mi.set_meta("skip_prop_collision", true)
		n.add_child(mi)
	var tags_root := Node3D.new()
	tags_root.name = "Tags"
	n.add_child(tags_root)
	for t: Dictionary in tag_list:
		var lb := Label3D.new()
		lb.name = "Tag_" + str(t["id"])
		lb.text = str(t["text"])
		lb.position = t["pos"]
		lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lb.pixel_size = 0.0011
		lb.font_size = 40
		lb.outline_size = 10
		lb.modulate = Color(1, 1, 1, 0)
		lb.outline_modulate = Color(0, 0, 0, 0)
		lb.visible = false
		lb.set_meta("tag_n", t["n"])
		lb.font = UITheme.font("semibold")
		tags_root.add_child(lb)
	n._tags = tags_root.get_children()
	n.set_meta("skip_prop_collision", true)
	n.set_meta("storey", 0)
	inner.add_child(n)


static func mat(kind: String) -> StandardMaterial3D:
	if _mats.has(kind):
		return _mats[kind]
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	match kind:
		"pad":
			m.roughness = 0.95
		"frame":
			m.roughness = 0.45
			m.metallic = 0.3
		"body":
			m.roughness = 0.4
			m.metallic_specular = 0.5
		"dark":
			m.roughness = 0.7
		"cord":
			m.roughness = 0.55
	_mats[kind] = m
	return m
