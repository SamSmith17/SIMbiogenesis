class_name GarageDoors
extends Node3D

## The garage doors of a placed house (F-057 phase 11): open and shut, animated, worked
## by Interact on the door under the crosshair.
##
## HouseInteriorBuilder.attach adds one of these to the house's root when the plan has a
## garage. It speaks VehicleWalkIn's duck-typed door API (group "vehicle_walk_in":
## door_at / prompt_for / toggle), so InteractionFocus needs nothing of its own.
## The static collision leaves every garage doorway open; this node puts a BLOCKER in a
## doorway while its door is shut. The panels' poses are HouseGarage.part_xf (pure), the
## open state is shared with the people's nav through HouseGarage.set_open.

const GROUP := "vehicle_walk_in"
const NODE_NAME := "GarageDoors"
const OPEN_S := 1.4                ## seconds a door takes to open or shut
const REACH_M := 4.2               ## how far away a door can be worked from (camera to door)

var _doc: Dictionary = {}
var _fs := 0.35
var _doors: Array = []             ## [{id, o, xf, node, parts, body, shape}]
var _want: Dictionary = {}         ## garage id -> open wanted
var _t: Dictionary = {}            ## garage id -> 0..1 drawn
var _prop_id := ""


static func attach(root: Node3D, spec: Dictionary) -> void:
	if root == null or root.get_node_or_null(NODE_NAME) != null:
		return
	var plan_v: Variant = spec.get("plan")
	if not (plan_v is Dictionary):
		return
	var doc := HouseDoc.normalize((plan_v as Dictionary).duplicate(true))
	if HouseGarage.all_doors(doc).is_empty():
		return
	var n := GarageDoors.new()
	n.name = NODE_NAME
	n._doc = doc
	n._fs = HouseInteriorBuilder.floor_step_m(spec)
	root.add_child(n)


func _ready() -> void:
	add_to_group(GROUP)
	_prop_id = _find_prop_id()
	var body := StaticBody3D.new()
	body.name = "GarageDoorBody"
	body.collision_layer = 1
	body.collision_mask = 1
	add_child(body)
	for o: Dictionary in HouseGarage.all_doors(_doc):
		var id := str(o["id"])
		var xf: Transform3D = o["xf"] if o.has("xf") else HouseGarage.door_xf(o, _fs)
		var pivot := Node3D.new()
		pivot.name = "Door_" + id
		pivot.transform = xf
		add_child(pivot)
		var parts: Array = []
		for pd: Dictionary in HouseGarage.door_parts(o):
			var mi := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = pd["size"]
			mi.mesh = bm
			mi.name = "P%d" % int(pd["id"])
			mi.material_override = _mat(pd["colour"], 0.55)
			mi.set_meta("skip_prop_collision", true)
			pivot.add_child(mi)
			_dress(mi, pd, o)
			parts.append(mi)
		var ob := HouseGarage.opening_box(o)
		var shape := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = ob["size"]
		shape.shape = bs
		shape.transform = xf * Transform3D(Basis.IDENTITY, ob["centre"])
		body.add_child(shape)
		_doors.append({"id": id, "o": o, "xf": xf, "node": pivot, "parts": parts, "shape": shape})
		_want[id] = false
		_t[id] = 0.0
		_pose(_doors.size() - 1)
	set_process(false)


func _exit_tree() -> void:
	if _prop_id != "":
		HouseGarage.clear_open(_prop_id)


func _find_prop_id() -> String:
	var n: Node = get_parent()
	while n != null:
		var v: Variant = n.get("prop_id")
		if v != null and str(v) != "":
			return str(v)
		n = n.get_parent()
	return ""


static func _mat(c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m


## Trim on the outside of a panel: a row of lights, or the cross-bracing of a carriage door.
func _dress(mi: MeshInstance3D, pd: Dictionary, o: Dictionary) -> void:
	var sz: Vector3 = pd["size"]
	var dark := _mat(Color(0.18, 0.22, 0.27), 0.2)
	match str(pd.get("deco", "")):
		"trim":
			_dress_trim(mi, pd)
		"window":
			var w := MeshInstance3D.new()
			var b := BoxMesh.new()
			b.size = Vector3(sz.x * 0.82, sz.y * 0.4, 0.012)
			w.mesh = b
			w.position = Vector3(0.0, 0.0, -sz.z * 0.5 - 0.004)
			w.material_override = dark
			w.set_meta("skip_prop_collision", true)
			mi.add_child(w)
		"x":
			var ang := atan2(sz.y, sz.x)
			for s in [-1.0, 1.0]:
				var bar := MeshInstance3D.new()
				var b2 := BoxMesh.new()
				b2.size = Vector3(sqrt(sz.x * sz.x + sz.y * sz.y) * 0.96, 0.05, 0.02)
				bar.mesh = b2
				bar.rotation = Vector3(0.0, 0.0, ang * s)
				bar.position = Vector3(0.0, 0.0, -sz.z * 0.5 - 0.008)
				bar.material_override = _mat(HouseGarage.DOOR_COL.darkened(0.12), 0.6)
				bar.set_meta("skip_prop_collision", true)
				mi.add_child(bar)


## A look's trim on the outside of a panel (HouseGarage.look_trim, cut to this part): one
## mesh, a surface per kind.
func _dress_trim(mi: MeshInstance3D, pd: Dictionary) -> void:
	var sz: Vector3 = pd["size"]
	var base: Color = pd["colour"]
	var cols := {"glass": HouseGarage.GLASS_COL, "board": base.lightened(0.04), "groove": base.darkened(0.22),
		"hardware": HouseGarage.HARDWARE_COL}
	var hm := HouseMesh.new()
	for t: Dictionary in pd.get("trim", []):
		var r: Rect2 = t["rect"]
		var proud := float(t["proud"])
		var c := r.get_center()
		hm.box(str(t["kind"]), Vector3(c.x, c.y, -sz.z * 0.5 - proud * 0.5), Vector3(r.size.x, r.size.y, proud),
			cols.get(str(t["kind"]), base))
	var kept: Array = []
	var mesh := hm.to_mesh(["board", "groove", "glass", "hardware"], kept)
	if kept.is_empty():
		return
	var n := MeshInstance3D.new()
	n.name = "Trim"
	n.mesh = mesh
	for si in kept.size():
		var kind := str(kept[si])
		var m := _mat(cols[kind], 0.15 if kind == "glass" else (0.35 if kind == "hardware" else 0.6))
		if kind == "hardware":
			m.metallic = 0.6
		n.set_surface_override_material(si, m)
	n.set_meta("skip_prop_collision", true)
	mi.add_child(n)


func _pose(i: int) -> void:
	var d: Dictionary = _doors[i]
	var t := float(_t[str(d["id"])])
	var parts: Array = d["parts"]
	for k in parts.size():
		(parts[k] as Node3D).transform = HouseGarage.part_xf(d["o"], k, t)


# --- the door API InteractionFocus asks (VehicleWalkIn's) --------------------------------

var _last_t := INF


## How far the last door_at hit was (InteractionFocus takes the nearest door).
func door_dist(_door: int) -> float:
	return _last_t


func door_at(origin: Vector3, dir: Vector3) -> int:
	_last_t = INF
	var best := -1
	var best_t := REACH_M
	for i in _doors.size():
		var d: Dictionary = _doors[i]
		var inv := (global_transform * (d["xf"] as Transform3D)).affine_inverse()
		var o := inv * origin
		var dv := inv.basis * dir
		var ob := HouseGarage.opening_box(d["o"])
		var c: Vector3 = ob["centre"]
		var sz: Vector3 = ob["size"]
		var box := AABB(c - sz * 0.5, sz).grow(0.12)
		var hit: Variant = box.intersects_ray(o, dv)
		if hit == null and not box.has_point(o):
			continue
		var t := 0.0
		# the distance is to the opening itself; the margin only makes the doorway easy to aim at
		var exact: Variant = AABB(c - sz * 0.5, sz).intersects_ray(o, dv)
		if exact != null:
			hit = exact
		if hit != null:
			t = ((global_transform * (d["xf"] as Transform3D)) * (hit as Vector3)).distance_to(origin)
		else:
			# standing in the doorway's box: count the distance to where the ray leaves it, so a
			# thing beside the doorway that the crosshair is really on (a house panel) is nearer
			var far := o + dv.normalized() * (REACH_M * 4.0)
			var out: Variant = box.intersects_segment(far, o)
			if out != null:
				t = ((global_transform * (d["xf"] as Transform3D)) * (out as Vector3)).distance_to(origin)
		if t < best_t:
			best_t = t
			best = i
	if best >= 0:
		_last_t = best_t
	return best


func prompt_for(door: int) -> String:
	return I18n.f("{door} the garage door", {"door": "Shut" if is_open(door) else "Open"})


func toggle(door: int) -> void:
	set_open(door, not is_open(door))


func is_open(door: int) -> bool:
	if door < 0 or door >= _doors.size():
		return false
	return bool(_want[str((_doors[door] as Dictionary)["id"])])


func open_fraction(door: int) -> float:
	if door < 0 or door >= _doors.size():
		return 0.0
	return float(_t[str((_doors[door] as Dictionary)["id"])])


func door_count() -> int:
	return _doors.size()


func garage_id(door: int) -> String:
	return str((_doors[door] as Dictionary)["id"]) if door >= 0 and door < _doors.size() else ""


func set_open(door: int, open: bool) -> void:
	if door < 0 or door >= _doors.size():
		return
	var id := str((_doors[door] as Dictionary)["id"])
	if bool(_want[id]) == open:
		return
	if not open and _someone_in_doorway(door):
		return
	_want[id] = open
	if open:
		_block(door, false)         # walkable at once; a shut door blocks only when it has closed
	HouseGarage.set_open(_prop_id, id, open)
	set_process(true)


## Opens or shuts every garage door at once, drawn finished (checks and loads).
func snap_all(open: bool) -> void:
	for i in _doors.size():
		var id := str((_doors[i] as Dictionary)["id"])
		_want[id] = open
		_t[id] = 1.0 if open else 0.0
		_pose(i)
		_block(i, not open)
		HouseGarage.set_open(_prop_id, id, open)


func _block(door: int, on: bool) -> void:
	var sh := (_doors[door] as Dictionary)["shape"] as CollisionShape3D
	if sh != null and is_instance_valid(sh):
		sh.set_deferred("disabled", not on)


func _someone_in_doorway(door: int) -> bool:
	var d: Dictionary = _doors[door]
	var inv := (global_transform * (d["xf"] as Transform3D)).affine_inverse()
	var hw := float((d["o"] as Dictionary).get("door_w", 2.4)) * 0.5 + 0.25
	for p in get_tree().get_nodes_in_group("player"):
		if not (p is Node3D):
			continue
		var l: Vector3 = inv * (p as Node3D).global_position
		if absf(l.x) < hw and absf(l.z) < 0.8 and l.y > -0.5 and l.y < 2.6:
			return true
	return false


func _process(delta: float) -> void:
	var moving := false
	for i in _doors.size():
		var id := str((_doors[i] as Dictionary)["id"])
		var want := 1.0 if bool(_want[id]) else 0.0
		var cur := float(_t[id])
		if is_equal_approx(cur, want):
			continue
		cur = move_toward(cur, want, delta / OPEN_S)
		_t[id] = cur
		_pose(i)
		if is_equal_approx(cur, want):
			if want == 0.0:
				_block(i, true)
		else:
			moving = true
	if not moving:
		set_process(false)
