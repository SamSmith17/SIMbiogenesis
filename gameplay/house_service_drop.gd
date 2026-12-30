class_name HouseServiceDrop
extends Node3D

## The overhead service to a house: a utility pole with its transformer, the wire down
## to a mast on the wall, and the mast's conduit to the meter. Look only: nothing in the
## energy code reads it. Drawn in the house's PLAN frame (a child of its Interior).
##
## building_spec key `service_drop` = {on, pole [x, z] (plan metres)}. The mast stands
## over the house's meter fixture. Sizes are typical, not from a utility's standard:
## mast 1 m over the eave, wire 12 ft or more over the ground at its lowest (estimates).

const KEY := "service_drop"
const MAST_OVER_M := 1.0           ## the weatherhead over the wall top
const MAST_R := 0.03
const WIRE_R := 0.012
const SEGS := 14
const POLE_MAX_M := 80.0
const WIRE_COL := Color(0.05, 0.05, 0.055)
const MAST_COL := Color(0.52, 0.54, 0.55)

var _pole := Vector2.ZERO
var _meter := Vector3.ZERO         ## the meter's face (plan frame)
var _out := Vector3.FORWARD        ## out of the wall
var _wall_top := 3.0
var _tries := 0
var _ground_y := NAN               ## the pole's foot, plan frame


static func of(spec: Dictionary) -> Dictionary:
	var v: Variant = spec.get(KEY)
	if not v is Dictionary or not bool((v as Dictionary).get("on", false)):
		return {}
	var p: Variant = (v as Dictionary).get("pole")
	if not (p is Array and (p as Array).size() >= 2):
		return {}
	return {"on": true, "pole": Vector2(float(p[0]), float(p[1]))}


## What the node needs, from the spec: {} when there is no drop or no meter to land on.
static func plan_for(spec: Dictionary) -> Dictionary:
	var sd := of(spec)
	if sd.is_empty() or not spec.get("plan") is Dictionary:
		return {}
	var doc: Dictionary = spec["plan"]
	var meters := HouseFixtures.of_kind(doc, "meter")
	if meters.is_empty():
		return {}
	var ps := HouseFixtures.pose(doc, int(meters[0]["storey"]), meters[0]["fx"])
	if ps.is_empty():
		return {}
	var pole: Vector2 = sd["pole"]
	var mp: Vector3 = ps["pos"]
	if Vector2(mp.x, mp.z).distance_to(pole) > POLE_MAX_M:
		return {}
	return {"pole": pole, "meter": mp, "out": ps["n"], "wall_top": float(spec.get("wall_top_m", 3.0))}


## Where the wire lands (plan frame): the weatherhead.
static func head_of(pl: Dictionary) -> Vector3:
	var m: Vector3 = pl["meter"]
	var o: Vector3 = pl["out"]
	return Vector3(m.x, float(pl["wall_top"]) + MAST_OVER_M, m.z) + o * 0.12


## The wire's points from the pole's tie to the weatherhead.
static func wire_points(tie: Vector3, head: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	var ln := Vector2(tie.x, tie.z).distance_to(Vector2(head.x, head.z))
	var sag := WireBuilder.sag_for(ln, true)
	for i in SEGS + 1:
		var t := float(i) / float(SEGS)
		var p := tie.lerp(head, t)
		p.y = WireBuilder.y_at(tie.y, head.y, sag, t)
		out.append(p)
	return out


func configure(pl: Dictionary) -> void:
	_pole = pl["pole"]
	_meter = pl["meter"]
	_out = pl["out"]
	_wall_top = float(pl["wall_top"])


func _ready() -> void:
	_build()
	var t := Timer.new()
	t.wait_time = 1.5
	t.timeout.connect(_retry.bind(t))
	add_child(t)
	t.start()


## The ground under the pole is known only once the terrain is up: look a few times.
func _retry(t: Timer) -> void:
	_tries += 1
	var g := _pole_ground()
	if not is_nan(g) and (is_nan(_ground_y) or absf(g - _ground_y) > 0.05):
		_ground_y = g
		_build()
	if _tries >= 8:
		t.queue_free()


func _pole_ground() -> float:
	if not is_inside_tree():
		return NAN
	var main := get_tree().current_scene
	if main == null:
		return NAN
	var w := global_transform * Vector3(_pole.x, 0.0, _pole.y)
	var gy := TerrainSurfaceQuery.ground_height_at(main, w.x, w.z)
	if is_nan(gy):
		return NAN
	return (global_transform.affine_inverse() * Vector3(w.x, gy, w.z)).y


func pole_foot() -> Vector3:
	return Vector3(_pole.x, _ground_y if not is_nan(_ground_y) else _meter.y - 1.5, _pole.y)


func head() -> Vector3:
	return head_of({"meter": _meter, "out": _out, "wall_top": _wall_top})


func _build() -> void:
	for c in get_children():
		if c is MeshInstance3D:
			remove_child(c)
			c.queue_free()
	var foot := pole_foot()
	var hd := head()
	# the pole faces the house: its secondary rack toward the mast
	var to := Vector2(hd.x - foot.x, hd.z - foot.z)
	var dir := to.normalized() if to.length() > 0.1 else Vector2(0, 1)
	var pxf := PoleBuilder.frame(foot, Vector2(-dir.y, dir.x))
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.85
	for type: String in ["single", "can"]:
		var mi := MeshInstance3D.new()
		mi.name = "Pole_" + type
		mi.mesh = PoleBuilder.mesh(type, true)
		mi.material_override = mat
		mi.transform = pxf
		mi.set_meta("skip_prop_collision", true)
		mi.set_meta("skip_prop_bounds", true)      # a pole 20 m off is not the house's size
		add_child(mi)
	var g := PoleBuilder.Geo.new()
	var tie: Vector3 = pxf * (PoleBuilder.ties("single")["s"] as Vector3)
	var pts := wire_points(tie, hd)
	for i in pts.size() - 1:
		g.bar(pts[i], pts[i + 1], WIRE_R, WIRE_R, 4, WIRE_COL, false, false)
	# the mast: conduit from the meter up through the eave, a weatherhead on top
	var wall_p := Vector3(_meter.x, 0.0, _meter.z) + _out * 0.06
	g.bar(Vector3(wall_p.x, _meter.y + 0.2, wall_p.z), Vector3(wall_p.x, hd.y - 0.05, wall_p.z), MAST_R, MAST_R, 6, MAST_COL, false, true)
	g.bar(Vector3(wall_p.x, hd.y - 0.08, wall_p.z), Vector3(hd.x, hd.y - 0.02, hd.z) + _out * 0.1, MAST_R * 1.7, MAST_R * 1.2, 6, MAST_COL, true, true)
	# the drip loop from the wire's end into the head
	g.bar(hd, hd + _out * 0.1 + Vector3(0, -0.16, 0), WIRE_R, WIRE_R, 4, WIRE_COL, false, false)
	g.bar(hd + _out * 0.1 + Vector3(0, -0.16, 0), Vector3(hd.x, hd.y - 0.05, hd.z) + _out * 0.16, WIRE_R, WIRE_R, 4, WIRE_COL, false, false)
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = g.v
	a[Mesh.ARRAY_NORMAL] = g.n
	a[Mesh.ARRAY_COLOR] = g.c
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	var wi := MeshInstance3D.new()
	wi.name = "Wire"
	wi.mesh = m
	wi.material_override = mat
	wi.set_meta("skip_prop_collision", true)
	wi.set_meta("skip_prop_bounds", true)
	add_child(wi)
