class_name SpaceRoomBuilder
extends RefCounted

## A designed room that is not already a toilet bank, a shower house or a
## camp kitchen: dining and laundry, and the generated shed any of those
## can wear. Fixtures merge to a handful of meshes. The shed is four walls
## with a door gap on +Z and a roof, two materials.
##
## Moving an area polygon does not move a prop standing in it (the prop is
## not parented to the area). A later pass can parent it.

const MODEL_ID := "space_room"

const SEAT_H := 0.45
const SHED_W := 5.0
const SHED_D := 4.0
const SHED_H := 2.6
const WALL_T := 0.08
const DOOR_W := 0.9
const DOOR_H := 2.05

const WOOD := Color(0.45, 0.32, 0.18)
const CLOTH := Color(0.55, 0.38, 0.22)
const STEEL := Color(0.62, 0.64, 0.66)
const WHITE := Color(0.9, 0.9, 0.88)
const WALL := Color(0.72, 0.68, 0.60)
const ROOF := Color(0.42, 0.40, 0.38)


static func build_node(spec: Dictionary = {}, node_name: String = "SpaceRoom") -> Node3D:
	var s := SpaceDesign.normalize(spec.get("space_spec", spec) if spec.has("space_spec") else spec)
	var derived := SpaceDesign.derive(s)
	var root := Node3D.new()
	root.name = node_name
	var buckets := {}
	var ty := str(s["type"])
	if ty == "dining":
		_add_box(buckets, WOOD, Vector3(1.4, 0.04, 0.8), Vector3(0, 0.74, 0))
		_add_box(buckets, WOOD, Vector3(0.08, 0.72, 0.08), Vector3(0, 0.36, 0))
		for seat in derived["seats"]:
			var p: Vector3 = (seat as Dictionary)["pos"]
			_add_box(buckets, CLOTH, Vector3(0.42, 0.05, 0.42), Vector3(p.x, SEAT_H, p.z))
			_add_box(buckets, WOOD, Vector3(0.42, 0.4, 0.04), Vector3(p.x, SEAT_H + 0.28, p.z))
	elif ty == "laundry":
		for f in s["fixtures"]:
			var fd: Dictionary = f
			var at := Vector3(float(fd["x"]), 0.0, float(fd["z"]))
			var cat := str(fd["catalog"])
			if cat == "folding_table":
				_add_box(buckets, WOOD, Vector3(1.2, 0.04, 0.6), at + Vector3(0, 0.75, 0))
			elif cat == "dryer":
				_add_box(buckets, STEEL, Vector3(0.6, 0.85, 0.62), at + Vector3(0, 0.45, 0))
			else:
				_add_box(buckets, WHITE, Vector3(0.6, 0.85, 0.62), at + Vector3(0, 0.45, 0))
	if str(s["shell"]) == "shed":
		add_shed(root, buckets, false)
	for key in buckets.keys():
		var b: Dictionary = buckets[key]
		var st: SurfaceTool = b["st"]
		var mi := MeshInstance3D.new()
		mi.name = "RoomMesh"
		mi.mesh = st.commit()
		mi.material_override = _mat(b["color"])
		root.add_child(mi)
	var seats: Array = derived.get("seats", [])
	if not seats.is_empty():
		root.set_meta("seat_spots", seats)
	root.set_meta("space_type", ty)
	root.set_meta("shell", str(s["shell"]))
	return root


## Walls and a roof parented on `root`, drawn into `buckets` when given so
## they share the room's merge. `commit` writes the meshes here (a camp
## kitchen that already merged its counters). A room builder passes false
## and commits the shared buckets itself, including an empty room.
static func add_shed(root: Node3D, buckets: Dictionary = {}, commit: bool = true) -> void:
	for piece in _shed_pieces():
		var pd: Dictionary = piece
		_add_box(buckets, pd["color"], pd["size"], pd["at"])
	root.set_meta("door_axis", "+Z")
	root.set_meta("door_gap", _door_gap())
	if not commit:
		return
	for key in buckets.keys():
		var b: Dictionary = buckets[key]
		var st: SurfaceTool = b["st"]
		var mi := MeshInstance3D.new()
		mi.name = "Shed"
		mi.mesh = st.commit()
		mi.material_override = _mat(b["color"])
		root.add_child(mi)


## The standing gap on +Z is not inside a wall or the lintel. A merged
## mesh's bounding box covers the gap, so this uses the wall pieces.
static func door_gap_clear(root: Node3D) -> bool:
	if root == null or str(root.get_meta("door_axis", "")) != "+Z":
		return false
	var gap := _door_gap()
	for piece in _shed_pieces():
		var pd: Dictionary = piece
		var size: Vector3 = pd["size"]
		var at: Vector3 = pd["at"]
		var box := AABB(at - size * 0.5, size)
		if box.has_point(gap):
			return false
	return true


static func _door_gap() -> Vector3:
	return Vector3(0.0, 1.0, SHED_D * 0.5)


static func _shed_pieces() -> Array:
	var half_w := SHED_W * 0.5
	var half_d := SHED_D * 0.5
	var h := SHED_H
	var side_w := (SHED_W - DOOR_W) * 0.5
	var side_x := DOOR_W * 0.5 + side_w * 0.5
	var lintel_h := h - DOOR_H
	return [
		{"color": WALL, "size": Vector3(WALL_T, h, SHED_D), "at": Vector3(-half_w, h * 0.5, 0)},
		{"color": WALL, "size": Vector3(WALL_T, h, SHED_D), "at": Vector3(half_w, h * 0.5, 0)},
		{"color": WALL, "size": Vector3(SHED_W, h, WALL_T), "at": Vector3(0, h * 0.5, -half_d)},
		{"color": WALL, "size": Vector3(side_w, h, WALL_T), "at": Vector3(-side_x, h * 0.5, half_d)},
		{"color": WALL, "size": Vector3(side_w, h, WALL_T), "at": Vector3(side_x, h * 0.5, half_d)},
		{"color": WALL, "size": Vector3(DOOR_W, lintel_h, WALL_T), "at": Vector3(0, DOOR_H + lintel_h * 0.5, half_d)},
		{"color": ROOF, "size": Vector3(SHED_W + 0.2, 0.06, SHED_D + 0.2), "at": Vector3(0, h, 0)},
	]


static func merged_aabb(root: Node3D) -> AABB:
	var box := AABB()
	var any := false
	for c in root.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null:
			continue
		var one: AABB = mi.transform * mi.mesh.get_aabb()
		box = one if not any else box.merge(one)
		any = true
	return box


static func _bucket(buckets: Dictionary, color: Color) -> SurfaceTool:
	var key := color.to_html()
	if not buckets.has(key):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		buckets[key] = {"st": st, "color": color}
	return (buckets[key] as Dictionary)["st"]


static func _add_box(buckets: Dictionary, color: Color, size: Vector3, at: Vector3) -> void:
	var box := BoxMesh.new()
	box.size = size
	_bucket(buckets, color).append_from(box, 0, Transform3D(Basis(), at))


static func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.85
	return m
