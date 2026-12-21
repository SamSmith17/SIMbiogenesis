class_name SnowCoverParts
extends RefCounted

## Which drawn parts of ONE structure keep snow off the ground (F-051 Phase 4a), and how many draws they
## are. SnowCoverMap collects each house block, prop, camp and solar array once through this, a slice a
## frame; the spike (tools/diag/snow_cover_spike.gd) asks the same questions.
##
## A redraw of the map costs what its DRAWS cost, not its pixels, and an imported model is hundreds of small
## surfaces. At half a metre a texel most cannot show, so they are left out:
##   - a part under MIN_M in both directions of its plan (bolts, lamps, chairs);
##   - a part thinner than THIN_M in plan, however long: a line one texel wide is dropped by the despeckle
##     anyway (posts, rails, wall panels on edge);
##   - a part the game stops drawing close by (END_M: furniture inside a house, plants);
##   - glass and glow cards (drawn without a shadow), the sun study's own rule.
## A roof MADE of small pieces still counts: when what was left out would cover more than what was kept,
## the pieces of at least PIECE_M2 are taken back.
## Where a model has a cheap mesh for far away ("Mesh" / "MeshFar", "Class_x_MM" / "Class_x_Far_MM") the far
## one stands in for the near one (`stands`).

const MIN_M := 1.0
const THIN_M := 0.25
const END_M := 100.0
const PIECE_M2 := 0.1
## Drawn nodes under Terrain that hold structures; each child of them is one unit.
const ROOTS := ["Buildings", "BuildingsCustom", "PlacedProps", "SolarArrays", "PaintedCamps"]
const STREET := ["Buildings", "BuildingsCustom"]
const GLASS_WORDS := ["glass", "glazing", "glow", "pane", "light", "water", "label"]

## What goes on the cover layer, and the far meshes that need a stand-in node instead of the near ones.
var parts: Array[GeometryInstance3D] = []
var stands: Array[GeometryInstance3D] = []
## Surfaces drawn for `parts` + `stands`, and surfaces left out (for the report).
var draws := 0
var left_draws := 0
## Everything that identifies this content: other parts, or pieces shown and hidden, give another number.
var sig := 0
## The box round everything kept.
var box := AABB()

var _filter := true
var _shadowless_ok := false
var _todo: Array = []
var _at := 0
var _small: Array[GeometryInstance3D] = []
var _small_m2 := 0.0
var _kept_m2 := 0.0
var _far_of: Dictionary = {}
var _boxes: Array[AABB] = []


## The structures of the map, every one a unit: [node, root name].
static func units(terrain: Node) -> Array:
	var out: Array = []
	if terrain == null:
		return out
	for c in terrain.get_children():
		var nm := str(c.name)
		if nm in ROOTS or nm.begins_with("Camps"):
			for u in c.get_children():
				if u is Node3D:
					out.append([u, nm])
	return out


## The size of an oriented box in plan, whatever way it is turned: x and z are its two sides seen from above
## (along the node's own axis that lies flattest), y its height.
static func plan_size(xf: Transform3D, size: Vector3) -> Vector3:
	var b := xf.basis
	var ax := Vector2(b.x.x, b.x.z)
	var az := Vector2(b.z.x, b.z.z)
	var d := ax if ax.length_squared() * size.x * size.x >= az.length_squared() * size.z * size.z else az
	if d.length_squared() < 1e-12:
		d = Vector2(b.y.x, b.y.z)
	d = d.normalized() if d.length_squared() > 1e-12 else Vector2(1.0, 0.0)
	var side := Vector2(-d.y, d.x)
	var along := 0.0
	var across := 0.0
	var up := 0.0
	for k in 3:
		var v := b[k] * size[k]
		along += absf(v.x * d.x + v.z * d.y)
		across += absf(v.x * side.x + v.z * side.y)
		up += absf(v.y)
	return Vector3(along, up, across)


## Can a part of this plan size show at half a metre a texel?
static func matters(plan: Vector3) -> bool:
	return maxf(plan.x, plan.z) >= MIN_M and minf(plan.x, plan.z) >= THIN_M


static func surfaces_of(g: GeometryInstance3D) -> int:
	var m: Mesh = null
	if g is MeshInstance3D:
		m = (g as MeshInstance3D).mesh
	elif g is MultiMeshInstance3D and (g as MultiMeshInstance3D).multimesh != null:
		m = (g as MultiMeshInstance3D).multimesh.mesh
	return m.get_surface_count() if m != null else (1 if g is CSGShape3D else 0)


## `filter` false keeps every part (the spike compares). `shadows_off` = the player switched the houses'
## shadows off, so a missing shadow says nothing about glass here.
func start(unit: Node, filter: bool = true, shadows_off: bool = false) -> void:
	_filter = filter
	_shadowless_ok = shadows_off
	_todo = unit.find_children("*", "GeometryInstance3D", true, false)
	if unit is GeometryInstance3D:
		_todo.push_front(unit)
	for n: Node in _todo:
		var g := n as GeometryInstance3D
		if g.visibility_range_begin > 0.0 and filter:
			var nm := str(g.name)
			var near := nm.replace("_Far", "") if nm.contains("_Far") else nm.trim_suffix("Far")
			if near != nm and g.get_parent().has_node(NodePath(near)):
				_far_of[g.get_parent().get_node(NodePath(near)).get_instance_id()] = g


## A slice of the work; true when it is finished.
func step(budget_usec: int) -> bool:
	var t0 := Time.get_ticks_usec()
	while _at < _todo.size():
		var g: Variant = _todo[_at]
		_at += 1
		if is_instance_valid(g):
			_one(g as GeometryInstance3D)
		if Time.get_ticks_usec() - t0 >= budget_usec:
			return false
	_finish()
	return true


func _one(g: GeometryInstance3D) -> void:
	if not (g is MeshInstance3D or g is MultiMeshInstance3D or g is CSGShape3D) or not g.is_visible_in_tree():
		return
	if g.visibility_range_begin > 0.0 or not _solid(g):
		return
	var local := g.get_aabb()
	if local.size == Vector3.ZERO:
		return
	var far: GeometryInstance3D = _far_of.get(g.get_instance_id())
	if far != null:
		stands.append(far)
		_keep(far, local)
		return
	if not _filter:
		parts.append(g)
		_keep(g, local)
		return
	if g.visibility_range_end > 0.0 and g.visibility_range_end < END_M:
		left_draws += surfaces_of(g)
		return
	var plan := plan_size(g.global_transform, local.size)
	if matters(plan):
		parts.append(g)
		_kept_m2 += plan.x * plan.z
		_keep(g, local)
	else:
		left_draws += surfaces_of(g)
		var m2 := plan.x * plan.z
		_small_m2 += m2
		if m2 >= PIECE_M2:
			_small.append(g)


func _solid(g: GeometryInstance3D) -> bool:
	if g.has_meta("_shadow_full"):
		return true
	var cast := int(g.get_meta("_perf_shadow_orig")) if g.has_meta("_perf_shadow_orig") else int(g.cast_shadow)
	if cast == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY or g.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		return false
	if cast != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
		return true
	if not _shadowless_ok:
		return false
	var low := str(g.name).to_lower()
	for w: String in GLASS_WORDS:
		if low.contains(w):
			return false
	return true


func _keep(g: GeometryInstance3D, local: AABB) -> void:
	draws += surfaces_of(g)
	var b := g.global_transform * local
	box = b if _boxes.is_empty() else box.merge(b)
	_boxes.append(b)


func _finish() -> void:
	if _small_m2 > _kept_m2:
		for v: Variant in _small:
			if is_instance_valid(v):
				var g := v as GeometryInstance3D
				parts.append(g)
				left_draws -= surfaces_of(g)
				_keep(g, g.get_aabb())
	# The work took several frames: something may be gone by now.
	parts.assign(parts.filter(func(v: Variant) -> bool: return is_instance_valid(v)))
	stands.assign(stands.filter(func(v: Variant) -> bool: return is_instance_valid(v)))
	var ids: Array = []
	for g in parts + stands:
		ids.append(g.get_instance_id())
		if g is MultiMeshInstance3D and (g as MultiMeshInstance3D).multimesh != null:
			ids.append((g as MultiMeshInstance3D).multimesh.visible_instance_count)
	sig = hash(ids)
	_todo.clear()
	_small.clear()
	_boxes.clear()
	_far_of.clear()
