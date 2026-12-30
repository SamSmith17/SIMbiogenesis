class_name SpaceRoomBuilder
extends RefCounted

## A designed room that is not already a toilet bank, a shower house or a
## camp kitchen: dining and laundry, the floor of a workshop / power / server
## room, and the generated shed any of those can wear. Fixtures are drawn
## from SpaceFixtureCatalog (size + look) at their own pose and merged into
## one mesh per colour. The shed is a floor, four walls with a door gap on
## +Z and a roof, sized round what stands in it (SpaceDesign.room_size).
##
## `cutaway` (a build option, never saved) leaves the roof off and the walls
## low, so the designer can see and edit what is inside.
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
const CUTAWAY_H := 0.9

const WOOD := Color(0.45, 0.32, 0.18)
const WOOD_LIGHT := Color(0.66, 0.52, 0.34)
const CLOTH := Color(0.55, 0.38, 0.22)
const STEEL := Color(0.62, 0.64, 0.66)
const DARK := Color(0.16, 0.16, 0.17)
const WHITE := Color(0.9, 0.9, 0.88)
const WALL := Color(0.72, 0.68, 0.60)
const ROOF := Color(0.42, 0.40, 0.38)
const FLOOR := Color(0.50, 0.44, 0.36)
const TOP := Color(0.74, 0.72, 0.68)


static func build_node(spec: Dictionary = {}, node_name: String = "SpaceRoom") -> Node3D:
	var raw: Dictionary = spec.get("space_spec", spec) if spec.has("space_spec") else spec
	var cutaway := bool(spec.get("cutaway", false)) or bool(raw.get("cutaway", false))
	var s := SpaceDesign.normalize(raw)
	var derived := SpaceDesign.derive(s)
	var root := Node3D.new()
	root.name = node_name
	var buckets := {}
	var ty := str(s["type"])
	for f in s["fixtures"]:
		draw_fixture(buckets, f)
	if str(s["shell"]) == "shed":
		add_shed(root, buckets, false, SpaceDesign.room_size(s), cutaway)
	commit(root, buckets, "RoomMesh")
	var seats: Array = derived.get("seats", [])
	if not seats.is_empty():
		root.set_meta("seat_spots", seats)
	root.set_meta("space_type", ty)
	root.set_meta("shell", str(s["shell"]))
	return root


## ONE MeshInstance3D, a surface per colour bucket, parented on `root`.
static func commit(root: Node3D, buckets: Dictionary, mesh_name: String) -> void:
	if buckets.is_empty():
		return
	var mesh := ArrayMesh.new()
	for key in buckets.keys():
		var b: Dictionary = buckets[key]
		var st: SurfaceTool = b["st"]
		st.commit(mesh)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _mat(b["color"]))
	var mi := MeshInstance3D.new()
	mi.name = mesh_name
	mi.mesh = mesh
	root.add_child(mi)


## Draw one fixture record into the buckets, at its pose. Local frame: the
## fixture's middle on the floor, its user on +Z facing -Z (a serving table
## is used from -Z, facing the diners).
static func draw_fixture(buckets: Dictionary, fix: Dictionary) -> void:
	var cat := str(fix.get("catalog", ""))
	var row := SpaceFixtureCatalog.row(cat)
	if row.is_empty():
		return
	var size := SpaceFixtureCatalog.size_for(fix)
	var w := size.x
	var d := size.y
	var h := size.z
	var yaw := deg_to_rad(float(fix.get("yaw_deg", 0.0)))
	var xf := Transform3D(Basis(Vector3.UP, yaw), SpaceFixtureCatalog.body_centre(fix))
	match str(row.get("look", "")):
		"chair":
			_box(buckets, xf, CLOTH, Vector3(w, 0.05, d), Vector3(0, SEAT_H, 0))
			_box(buckets, xf, WOOD, Vector3(w, 0.46, 0.04), Vector3(0, SEAT_H + 0.25, d * 0.5 - 0.02))
			for lx in [-1.0, 1.0]:
				for lz in [-1.0, 1.0]:
					_box(buckets, xf, WOOD, Vector3(0.04, SEAT_H - 0.03, 0.04),
						Vector3(lx * (w * 0.5 - 0.03), (SEAT_H - 0.03) * 0.5, lz * (d * 0.5 - 0.03)))
		"bench":
			_box(buckets, xf, WOOD_LIGHT, Vector3(w, 0.05, d), Vector3(0, SEAT_H, 0))
			for lx in [-1.0, 1.0]:
				_box(buckets, xf, WOOD, Vector3(0.06, SEAT_H - 0.03, d * 0.9),
					Vector3(lx * (w * 0.5 - 0.2), (SEAT_H - 0.03) * 0.5, 0))
		"table" when str((fix.get("params", {}) as Dictionary).get("style", "")) == "island":
			# A kitchen island: a butcher-block top on a dark base, a cupboard at one end
			# and open shelves at the other.
			var ih := maxf(h, 0.92)
			var base := Color(0.20, 0.17, 0.15)
			_box(buckets, xf, Color(0.72, 0.52, 0.30), Vector3(w + 0.06, 0.05, d + 0.06), Vector3(0, ih - 0.025, 0))
			for lx in [-1.0, 1.0]:
				_box(buckets, xf, base, Vector3(0.04, ih - 0.05, d - 0.04), Vector3(lx * (w * 0.5 - 0.04), (ih - 0.05) * 0.5, 0))
			_box(buckets, xf, base, Vector3(w * 0.5 - 0.06, ih - 0.13, d - 0.06), Vector3(-w * 0.25, 0.08 + (ih - 0.13) * 0.5, 0))
			_box(buckets, xf, STEEL, Vector3(0.14, 0.02, 0.02), Vector3(-w * 0.25, ih * 0.62, d * 0.5 - 0.02))
			_box(buckets, xf, STEEL, Vector3(0.14, 0.02, 0.02), Vector3(-w * 0.25, ih * 0.62, -d * 0.5 + 0.02))
			for k in 2:
				var sy := 0.1 + (ih - 0.2) * float(k) / 2.0
				_box(buckets, xf, base.lightened(0.12), Vector3(w * 0.5 - 0.04, 0.03, d - 0.06), Vector3(w * 0.25 - 0.02, sy, 0))
				_box(buckets, xf, WHITE, Vector3(0.22, 0.1, 0.22), Vector3(w * 0.25 - 0.14, sy + 0.065, 0.04))
		"table":
			_box(buckets, xf, WOOD_LIGHT, Vector3(w, 0.05, d), Vector3(0, h - 0.025, 0))
			for lx in [-1.0, 1.0]:
				for lz in [-1.0, 1.0]:
					_box(buckets, xf, WOOD, Vector3(0.07, h - 0.05, 0.07),
						Vector3(lx * (w * 0.5 - 0.1), (h - 0.05) * 0.5, lz * (d * 0.5 - 0.1)))
		"washer", "dryer":
			_box(buckets, xf, WHITE if str(row["look"]) == "washer" else STEEL, Vector3(w, h, d), Vector3(0, h * 0.5, 0))
			_box(buckets, xf, DARK, Vector3(0.34, 0.34, 0.02), Vector3(0, h * 0.55, d * 0.5 + 0.01))
			_box(buckets, xf, DARK, Vector3(w * 0.8, 0.05, 0.02), Vector3(0, h - 0.07, d * 0.5 + 0.01))
		"line":
			for lx in [-1.0, 1.0]:
				_box(buckets, xf, WOOD, Vector3(0.06, h, 0.06), Vector3(lx * w * 0.5, h * 0.5, 0))
				_box(buckets, xf, WOOD, Vector3(0.06, 0.06, 0.5), Vector3(lx * w * 0.5, h - 0.03, 0))
			for lz in [-0.2, 0.0, 0.2]:
				_box(buckets, xf, WHITE, Vector3(w, 0.012, 0.012), Vector3(0, h - 0.04, lz))
			_box(buckets, xf, CLOTH, Vector3(0.7, 0.9, 0.02), Vector3(-0.5, h - 0.5, 0.2))
			_box(buckets, xf, WHITE, Vector3(0.5, 0.6, 0.02), Vector3(0.45, h - 0.35, -0.2))
		"heater":
			# A tank: a white drum on a dark foot, a pipe stub on top.
			_box(buckets, xf, DARK, Vector3(w * 0.9, 0.08, d * 0.9), Vector3(0, 0.04, 0))
			_box(buckets, xf, WHITE, Vector3(w, h - 0.18, d), Vector3(0, 0.08 + (h - 0.18) * 0.5, 0))
			_box(buckets, xf, STEEL, Vector3(0.1, 0.1, 0.1), Vector3(-w * 0.2, h - 0.05, 0))
			_box(buckets, xf, STEEL, Vector3(0.1, 0.1, 0.1), Vector3(w * 0.2, h - 0.05, 0))
			_box(buckets, xf, DARK, Vector3(0.2, 0.12, 0.02), Vector3(0, h * 0.6, d * 0.5 + 0.01))
		"furnace":
			# An upflow gas furnace (F-061 P5): a grey cabinet, a burner door over a blower
			# door, a louvred grille, the flue up out of the top, a gas valve's pipe and the
			# service switch on the side.
			var fc := Color(0.78, 0.78, 0.76)
			_box(buckets, xf, DARK, Vector3(w * 0.96, 0.04, d * 0.96), Vector3(0, 0.02, 0))
			_box(buckets, xf, fc, Vector3(w, h - 0.04, d), Vector3(0, 0.04 + (h - 0.04) * 0.5, 0))
			_box(buckets, xf, fc.darkened(0.08), Vector3(w * 0.92, h * 0.44, 0.02), Vector3(0, h * 0.73, d * 0.5 + 0.01))
			_box(buckets, xf, fc.darkened(0.12), Vector3(w * 0.92, h * 0.42, 0.02), Vector3(0, h * 0.25, d * 0.5 + 0.01))
			for k in 5:
				_box(buckets, xf, DARK, Vector3(w * 0.6, 0.012, 0.012), Vector3(0, h * 0.62 + float(k) * 0.035, d * 0.5 + 0.022))
			_box(buckets, xf, DARK, Vector3(0.1, 0.03, 0.01), Vector3(0, h * 0.25, d * 0.5 + 0.022))
			_box(buckets, xf, STEEL, Vector3(0.11, 0.3, 0.11), Vector3(-w * 0.18, h + 0.15, -d * 0.1))
			_box(buckets, xf, STEEL, Vector3(w * 0.8, 0.06, d * 0.8), Vector3(0, h + 0.03, 0))
			_box(buckets, xf, Color(0.70, 0.62, 0.15), Vector3(0.03, 0.03, 0.22), Vector3(w * 0.5 + 0.02, h * 0.62, 0))
			_box(buckets, xf, DARK, Vector3(0.05, 0.06, 0.06), Vector3(w * 0.5 + 0.04, h * 0.62, 0.12))
			_box(buckets, xf, Color(0.86, 0.86, 0.82), Vector3(0.03, 0.12, 0.08), Vector3(w * 0.5 + 0.015, h * 0.88, -d * 0.2))
		"fridge":
			_box(buckets, xf, WHITE, Vector3(w, h, d), Vector3(0, h * 0.5, 0))
			_box(buckets, xf, STEEL, Vector3(0.03, 0.5, 0.03), Vector3(w * 0.5 - 0.08, h * 0.6, d * 0.5 + 0.02))
		_:
			# Kitchen counters: a cabinet with a top, and what marks its job.
			var look := str(row.get("look", "counter"))
			if str((fix.get("params", {}) as Dictionary).get("style", "")) == "cabinet":
				_cabinet_fronts(buckets, xf, w, d, h, look)
			else:
				_box(buckets, xf, WOOD, Vector3(w, h - 0.04, d - 0.05), Vector3(0, (h - 0.04) * 0.5, 0))
			_box(buckets, xf, TOP, Vector3(w + 0.04, 0.04, d + 0.02), Vector3(0, h - 0.02, 0))
			if look == "stove":
				_box(buckets, xf, DARK, Vector3(w * 0.75, 0.06, d * 0.7), Vector3(0, h + 0.03, 0))
				for lx in [-1.0, 1.0]:
					_box(buckets, xf, STEEL, Vector3(0.24, 0.02, 0.24), Vector3(lx * w * 0.2, h + 0.07, 0))
			elif look == "sink":
				_box(buckets, xf, STEEL, Vector3(w * 0.55, 0.05, d * 0.6), Vector3(0, h + 0.005, 0))
				_box(buckets, xf, STEEL, Vector3(0.03, 0.26, 0.03), Vector3(0, h + 0.13, -d * 0.3))
				_box(buckets, xf, STEEL, Vector3(0.03, 0.03, 0.18), Vector3(0, h + 0.25, -d * 0.3 + 0.08))
			elif look == "store":
				for lx in [-1.0, 1.0]:
					_box(buckets, xf, WOOD_LIGHT, Vector3(0.36, 0.24, 0.3), Vector3(lx * 0.24, h + 0.12, 0))
				_box(buckets, xf, WOOD, Vector3(w, 0.5, 0.04), Vector3(0, h + 0.25, -d * 0.5 + 0.02))
			elif look == "appliance":
				_box(buckets, xf, STEEL, Vector3(0.26, 0.24, 0.26), Vector3(0, h + 0.12, 0))
				_box(buckets, xf, DARK, Vector3(0.18, 0.1, 0.02), Vector3(0, h + 0.12, 0.14))


const DOOR_BAY := 0.45

## A counter's body as fitted cupboards (params.style "cabinet"), as HomeFurniture's base
## cabinet: a kick board, a drawer over a framed door in every bay. A sink has a false
## drawer front, a stove an oven door.
static func _cabinet_fronts(buckets: Dictionary, xf: Transform3D, w: float, d: float, h: float, look: String) -> void:
	var kick := 0.1
	var bd := d - 0.05
	var top := h - 0.04
	var fz := bd * 0.5
	var back := WOOD.darkened(0.4)
	_box(buckets, xf, DARK, Vector3(w, kick, bd - 0.1), Vector3(0, kick * 0.5, -0.05))
	_box(buckets, xf, back, Vector3(w, top - kick, bd), Vector3(0, (top + kick) * 0.5, 0))
	if look == "stove":
		var oh := top - kick - 0.13
		_box(buckets, xf, STEEL, Vector3(w - 0.008, 0.11, 0.022), Vector3(0, top - 0.067, fz + 0.011))
		_box(buckets, xf, STEEL, Vector3(w - 0.008, oh, 0.022), Vector3(0, kick + oh * 0.5, fz + 0.011))
		_box(buckets, xf, DARK, Vector3(w * 0.7, oh * 0.5, 0.004), Vector3(0, kick + oh * 0.48, fz + 0.024))
		_box(buckets, xf, DARK, Vector3(w * 0.8, 0.02, 0.025), Vector3(0, kick + oh - 0.05, fz + 0.04))
		for k in 5:
			_box(buckets, xf, DARK, Vector3(0.035, 0.035, 0.025), Vector3(w * 0.16 * (float(k) - 2.0), top - 0.067, fz + 0.034))
		return
	var n := maxi(1, int(round(w / DOOR_BAY)))
	var bay := w / float(n)
	var dh := 0.15
	var y1 := top - 0.012
	var door_h := y1 - dh - 0.008 - kick
	var yc := kick + door_h * 0.5
	const RIM := 0.055
	for i in n:
		var x := -w * 0.5 + bay * (float(i) + 0.5)
		var bw := bay - 0.008
		_box(buckets, xf, WOOD, Vector3(bw, dh, 0.022), Vector3(x, y1 - dh * 0.5, fz + 0.011))
		if look != "sink":
			_box(buckets, xf, STEEL, Vector3(minf(0.13, bw * 0.5), 0.012, 0.02), Vector3(x, y1 - dh * 0.5, fz + 0.032))
		_box(buckets, xf, WOOD.darkened(0.08), Vector3(bw, door_h, 0.012), Vector3(x, yc, fz + 0.006))
		for sx: float in [-1.0, 1.0]:
			_box(buckets, xf, WOOD, Vector3(RIM, door_h, 0.012), Vector3(x + sx * (bw - RIM) * 0.5, yc, fz + 0.016))
			_box(buckets, xf, WOOD, Vector3(bw - RIM * 2.0, RIM, 0.012), Vector3(x, yc + sx * (door_h - RIM) * 0.5, fz + 0.016))
		var right := i % 2 == 0 and not (n > 1 and n % 2 == 1 and i == n - 1)
		_box(buckets, xf, STEEL, Vector3(0.012, 0.12, 0.02),
			Vector3(x + (bw * 0.5 - 0.035) * (1.0 if right else -1.0), kick + door_h - 0.13, fz + 0.032))


## A floor, walls and a roof parented on `root`, drawn into `buckets` when
## given so they share the room's merge. `commit_now` writes the meshes here
## (a camp kitchen that already merged its counters). `size` is the floor's
## width and depth. `cutaway` leaves the roof and the lintel off and keeps
## the walls knee high.
static func add_shed(root: Node3D, buckets: Dictionary = {}, commit_now: bool = true,
		size: Vector2 = Vector2(SHED_W, SHED_D), cutaway: bool = false) -> void:
	for piece in _shed_pieces(size, cutaway):
		var pd: Dictionary = piece
		_box(buckets, Transform3D.IDENTITY, pd["color"], pd["size"], pd["at"])
	root.set_meta("door_axis", "+Z")
	root.set_meta("door_gap", _door_gap(size))
	root.set_meta("shed_size", size)
	if commit_now:
		commit(root, buckets, "Shed")


## The standing gap on +Z is not inside a wall or the lintel. A merged
## mesh's bounding box covers the gap, so this uses the wall pieces.
static func door_gap_clear(root: Node3D) -> bool:
	if root == null or str(root.get_meta("door_axis", "")) != "+Z":
		return false
	var size: Vector2 = root.get_meta("shed_size", Vector2(SHED_W, SHED_D))
	var gap := _door_gap(size)
	for piece in _shed_pieces(size, false):
		var pd: Dictionary = piece
		if str(pd.get("part", "")) == "floor":
			continue
		var psize: Vector3 = pd["size"]
		var at: Vector3 = pd["at"]
		var box := AABB(at - psize * 0.5, psize)
		if box.has_point(gap):
			return false
	return true


static func _door_gap(size: Vector2 = Vector2(SHED_W, SHED_D)) -> Vector3:
	return Vector3(0.0, 1.0, size.y * 0.5)


static func _shed_pieces(size: Vector2 = Vector2(SHED_W, SHED_D), cutaway: bool = false) -> Array:
	var half_w := size.x * 0.5
	var half_d := size.y * 0.5
	var h := CUTAWAY_H if cutaway else SHED_H
	var side_w := (size.x - DOOR_W) * 0.5
	var side_x := DOOR_W * 0.5 + side_w * 0.5
	var out: Array = [
		{"part": "floor", "color": FLOOR, "size": Vector3(size.x, 0.04, size.y), "at": Vector3(0, 0.02, 0)},
		{"color": WALL, "size": Vector3(WALL_T, h, size.y), "at": Vector3(-half_w, h * 0.5, 0)},
		{"color": WALL, "size": Vector3(WALL_T, h, size.y), "at": Vector3(half_w, h * 0.5, 0)},
		{"color": WALL, "size": Vector3(size.x, h, WALL_T), "at": Vector3(0, h * 0.5, -half_d)},
		{"color": WALL, "size": Vector3(side_w, h, WALL_T), "at": Vector3(-side_x, h * 0.5, half_d)},
		{"color": WALL, "size": Vector3(side_w, h, WALL_T), "at": Vector3(side_x, h * 0.5, half_d)},
	]
	if cutaway:
		return out
	var lintel_h := SHED_H - DOOR_H
	out.append({"color": WALL, "size": Vector3(DOOR_W, lintel_h, WALL_T), "at": Vector3(0, DOOR_H + lintel_h * 0.5, half_d)})
	# Door frame, so the way in reads from across a camp.
	for sx in [-1.0, 1.0]:
		out.append({"color": WOOD, "size": Vector3(0.07, DOOR_H, WALL_T + 0.04),
			"at": Vector3(sx * (DOOR_W * 0.5 + 0.035), DOOR_H * 0.5, half_d)})
	out.append({"color": ROOF, "size": Vector3(size.x + 0.5, 0.06, size.y + 0.5), "at": Vector3(0, SHED_H + 0.03, 0)})
	return out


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


## A box of `size` whose middle is `at` in the frame `xf`.
static func _box(buckets: Dictionary, xf: Transform3D, color: Color, size: Vector3, at: Vector3) -> void:
	var box := BoxMesh.new()
	box.size = size
	_bucket(buckets, color).append_from(box, 0, xf * Transform3D(Basis(), at))


static func _add_box(buckets: Dictionary, color: Color, size: Vector3, at: Vector3) -> void:
	_box(buckets, Transform3D.IDENTITY, color, size, at)


static func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.85
	return m
