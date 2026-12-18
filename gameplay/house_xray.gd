class_name HouseXray
extends Node

## F-043 Phase 8: hold the x-ray key (action `xray_peek`) to see through a house.
##
## On press it finds the house the player stands in or next to (a placed house
## with a plan, the player inside its footprint or within NEAR_M of it) and:
##   * puts the house's service runs on show through the walls
##     (ConduitManager.set_house_xray, in the service colours, within RADIUS_M);
##   * ghosts the walls and ceilings of the storey the player is on, but
##     only within RADIUS_M (core/house/house_ghost.gdshader: a glassy ghost with a
##     bright rim near the player, the house as built beyond it);
##   * seen from outside, lets the shell go see-through too.
## On release, on losing focus, or when the node leaves the tree, both go back.
##
## INPUT-EVENT DRIVEN ONLY: no _process, no _physics_process. Idle it costs
## nothing, and the selftest asserts is_processing() is false. Materials and the
## overlay change only when the key goes down or up.

const ACTION := "xray_peek"
const RADIUS_M := 6.0
## A house this close (to its footprint) counts as "next to".
const NEAR_M := 3.0
## GeometryInstance3D.transparency of the shell while peeking from outside.
const SHELL_GHOST := 0.7
## Floors stay as built: the runs under them draw over everything anyway, and a
## full-screen see-through floor cost about a millisecond for nothing.
const GHOST_SURFACES := ["walls"]

var _main: Node = null
var _peeking := false
var _house := ""
var _storey := -1
var _ghosted: Array = []        ## [MeshInstance3D, surface (-1 = its transparency), what it had]
var _ghost_mat: ShaderMaterial = null


func _ready() -> void:
	_main = get_parent()
	set_process(false)
	set_physics_process(false)


# --- input ---------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not InputMap.has_action(ACTION):
		return
	if event.is_action_pressed(ACTION) and not event.is_echo():
		if _peeking or InputGuard.blocked(get_viewport()):
			return
		press()
	elif event.is_action_released(ACTION) and _peeking:
		release()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_PREDELETE:
		if _peeking:
			release()


func _exit_tree() -> void:
	if _peeking:
		release()


# --- the peek --------------------------------------------------------------------

func is_peeking() -> bool:
	return _peeking


func house_id() -> String:
	return _house


func storey() -> int:
	return _storey


func ghosted_count() -> int:
	return _ghosted.size()


## Turns the x-ray on at the player's spot. Returns false when no house is near.
func press() -> bool:
	var main := _main if _main != null else get_parent()
	if main == null:
		return false
	var player := main.get_node_or_null("Player") as Node3D
	if player == null:
		return false
	var at := player.global_position
	var hit := find_house(main, at)
	if hit.is_empty():
		return false
	_peeking = true
	_house = str(hit["id"])
	_storey = int(hit["storey"])
	var mgr := main.get_node_or_null("ConduitManager") as ConduitManager
	if mgr != null:
		mgr.set_house_xray(_house, at, RADIUS_M)
	_ghost_interior(hit["node"] as Node3D, _storey, at, bool(hit.get("inside", true)))
	return true


func release() -> void:
	var main := _main if _main != null else get_parent()
	for e: Array in _ghosted:
		var mi := e[0] as MeshInstance3D
		if mi == null or not is_instance_valid(mi):
			continue
		if int(e[1]) < 0:
			mi.transparency = float(e[2])
		else:
			mi.set_surface_override_material(int(e[1]), e[2] as Material)
	_ghosted.clear()
	if main != null and is_instance_valid(main):
		var mgr := main.get_node_or_null("ConduitManager") as ConduitManager
		if mgr != null:
			mgr.set_house_xray("", Vector3.ZERO, 0.0)
	_peeking = false
	_house = ""
	_storey = -1


## The ghost material in use (null until the first peek).
func ghost_material() -> ShaderMaterial:
	return _ghost_mat


func _ghost_interior(prop: Node3D, si: int, at: Vector3, inside: bool) -> void:
	if prop == null:
		return
	var root := HouseView.find_root(prop)
	var inner := root.get_node_or_null("Interior") if root != null else null
	if inner == null:
		return
	var mi := inner.get_node_or_null("S%d" % si) as MeshInstance3D
	if mi != null and mi.mesh != null:
		# Only a storey that reaches within RADIUS_M of the player; the shader keeps
		# everything beyond the radius as built.
		var box := mi.global_transform * mi.mesh.get_aabb()
		if box.grow(RADIUS_M).has_point(at):
			if _ghost_mat == null:
				_ghost_mat = ShaderMaterial.new()
				_ghost_mat.shader = load(HouseInteriorBuilder.SHADER_GHOST) as Shader
			_ghost_mat.set_shader_parameter("xray_centre", at)
			_ghost_mat.set_shader_parameter("xray_radius", RADIUS_M)
			var names: Array = mi.get_meta("surfaces", [])
			for s in names.size():
				if str(names[s]) in GHOST_SURFACES:
					_ghosted.append([mi, s, mi.get_surface_override_material(s)])
					mi.set_surface_override_material(s, _ghost_mat)
	if not inside:
		# From outside the shell is in the way of everything: let it go see-through.
		for c: Node in root.get_children():
			if c is MeshInstance3D and str(c.name).begins_with("Mesh"):
				_ghosted.append([c, -1, (c as MeshInstance3D).transparency])
				(c as MeshInstance3D).transparency = SHELL_GHOST


# --- finding the house (the pure half is `locate`) --------------------------------

## The house the player stands in or next to: {id, node, storey, inside, dist} or {}.
static func find_house(main: Node, at: Vector3) -> Dictionary:
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader == null:
		return {}
	var best: Dictionary = {}
	for rec_v: Variant in loader.placed_prop_records():
		var rec := rec_v as Dictionary
		var bs: Variant = rec.get("building_spec")
		if not (bs is Dictionary) or not HouseSync.has_plan(bs as Dictionary):
			continue
		var pid := str(rec.get("id", ""))
		var node := PlacedPropRuntime.find_by_prop_id(main, pid)
		if node == null:
			continue
		var mr := node.get_node_or_null("ModelRoot") as Node3D
		var xf := mr.global_transform if mr != null else node.global_transform
		var doc := HouseDoc.normalize(((bs as Dictionary)["plan"] as Dictionary).duplicate(true))
		var l := locate(doc, HouseInteriorBuilder.plan_xf(xf, bs as Dictionary), at)
		if l.is_empty():
			continue
		if best.is_empty() or float(l["dist"]) < float(best["dist"]):
			best = l
			best["id"] = pid
			best["node"] = node
	return best


## Pure: where `at` (world) is against a house plan standing at `xf`. {} when it
## is not inside the footprint or within NEAR_M of it; else {inside, dist (0 when
## inside), storey (the highest whose floor is under the player's feet)}.
static func locate(doc: Dictionary, xf: Transform3D, at: Vector3) -> Dictionary:
	var poly := HouseDoc.footprint(doc)
	if poly.size() < 3:
		return {}
	var q := HouseNav.local_xz(xf, Vector2(at.x, at.z))
	var inside := Geometry2D.is_point_in_polygon(q, poly)
	var d := 0.0
	if not inside:
		d = INF
		for i in poly.size():
			var a := poly[i]
			var b := poly[(i + 1) % poly.size()]
			d = minf(d, q.distance_to(Geometry2D.get_closest_point_to_segment(q, a, b)))
		if d > NEAR_M:
			return {}
	var ly := (xf.affine_inverse() * at).y
	var si := 0
	for k in HouseDoc.count(doc):
		if HouseDoc.storey_y(doc, k) <= ly + 0.6:
			si = k
	return {"inside": inside, "dist": d, "storey": si}
