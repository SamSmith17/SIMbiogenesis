class_name GiftStationBuilder
extends RefCounted

## The GIFT STATION as a prop (F-041 P13): a trestle table with a big urn, an
## electric kettle, a stack of cups and a pot, under a small awning. The
## crew hands out tea and soup from it to people who walk past (GiftStation,
## PasserbyStream). Built from Godot primitive meshes (no hand-wound
## triangles). Placing one binds it to a "Gift station (kettle + urn)" graph
## node (PlacedPropService.seed_gift_station) and tags a `gift` space.
##
## Frame: origin on the ground under the table's middle; the crew stand on the
## -Z side behind the table, the walkers come to +Z.

const MODEL_ID := "gift_station"
const TABLE_W := 1.8
const TABLE_D := 0.7
const TABLE_H := 0.9
## Where the walkers stand (the stop point is wherever their path passes; this
## is only where the crew's chore goes: behind the table).
const CREW_Z := -0.9

const WOOD := Color(0.42, 0.30, 0.18)
const STEEL := Color(0.62, 0.64, 0.66)
const CLOTH := Color(0.78, 0.30, 0.22)


static func build_node(_spec: Dictionary = {}, node_name: String = "GiftStation") -> Node3D:
	var root := Node3D.new()
	root.name = node_name
	# The table top and four legs.
	root.add_child(_box("Top", Vector3(TABLE_W, 0.05, TABLE_D), Vector3(0.0, TABLE_H - 0.025, 0.0), WOOD, 0.8, 0.0))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			root.add_child(_box("Leg", Vector3(0.05, TABLE_H - 0.05, 0.05),
				Vector3(sx * (TABLE_W * 0.5 - 0.06), (TABLE_H - 0.05) * 0.5, sz * (TABLE_D * 0.5 - 0.06)), WOOD, 0.8, 0.0))
	# The urn: a tall steel cylinder with a spigot.
	var urn := MeshInstance3D.new()
	urn.name = "Urn"
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.17
	cyl.bottom_radius = 0.17
	cyl.height = 0.5
	cyl.radial_segments = 20
	urn.mesh = cyl
	urn.position = Vector3(-0.55, TABLE_H + 0.25, 0.0)
	urn.material_override = _mat(STEEL, 0.3, 0.8)
	root.add_child(urn)
	root.add_child(_box("Spigot", Vector3(0.05, 0.05, 0.12), Vector3(-0.55, TABLE_H + 0.12, 0.2), Color(0.1, 0.1, 0.1), 0.5, 0.2))
	# The kettle (a smaller cylinder) and the soup pot.
	var kettle := MeshInstance3D.new()
	kettle.name = "Kettle"
	var kc := CylinderMesh.new()
	kc.top_radius = 0.09
	kc.bottom_radius = 0.12
	kc.height = 0.24
	kc.radial_segments = 16
	kettle.mesh = kc
	kettle.position = Vector3(0.0, TABLE_H + 0.12, 0.0)
	kettle.material_override = _mat(Color(0.8, 0.8, 0.82), 0.25, 0.85)
	root.add_child(kettle)
	var pot := MeshInstance3D.new()
	pot.name = "Pot"
	var pc := CylinderMesh.new()
	pc.top_radius = 0.2
	pc.bottom_radius = 0.2
	pc.height = 0.26
	pc.radial_segments = 20
	pot.mesh = pc
	pot.position = Vector3(0.55, TABLE_H + 0.13, 0.0)
	pot.material_override = _mat(Color(0.2, 0.2, 0.22), 0.5, 0.6)
	root.add_child(pot)
	# A stack of cups.
	root.add_child(_box("Cups", Vector3(0.08, 0.2, 0.08), Vector3(0.2, TABLE_H + 0.1, 0.22), Color(0.92, 0.9, 0.85), 0.9, 0.0))
	# An awning on two poles.
	for sx in [-1.0, 1.0]:
		root.add_child(_box("Pole", Vector3(0.04, 2.2, 0.04), Vector3(sx * (TABLE_W * 0.5 + 0.1), 1.1, -0.45), WOOD, 0.8, 0.0))
	var awn := _box("Awning", Vector3(TABLE_W + 0.4, 0.04, 1.3), Vector3(0.0, 2.2, -0.05), CLOTH, 0.9, 0.0)
	awn.rotation_degrees = Vector3(-6.0, 0.0, 0.0)
	root.add_child(awn)
	return root


static func _box(n: String, size: Vector3, pos: Vector3, c: Color, rough: float, metal: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = n
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = _mat(c, rough, metal)
	return mi


static func _mat(c: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m
