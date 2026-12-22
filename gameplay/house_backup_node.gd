class_name HouseBackupNode
extends Node3D

## A house's backup generator, its pad and its cord in the world (F-061 P3a, look only):
## HouseBackupMesh drawn in the house's plan frame, beside the rooms. Made by
## HouseInteriorBuilder after the house is built (attach_all); rebuilt with the house.

const NAME := "BackupPower"
const FAR_M := 120.0

static var _mats: Dictionary = {}


## Adds the node under `inner` (the rooms' frame) when the plan has a generator.
static func attach_all(inner: Node3D, spec: Dictionary) -> void:
	var plan_v: Variant = spec.get("plan")
	if inner == null or not (plan_v is Dictionary):
		return
	var doc := HouseDoc.normalize((plan_v as Dictionary).duplicate(true))
	if not bool((HouseBackupParts.of(doc)["generator"] as Dictionary)["placed"]):
		return
	var hm := HouseBackupMesh.build(doc)
	var n := HouseBackupNode.new()
	n.name = NAME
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
