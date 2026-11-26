class_name Shelter
extends RefCounted

## How sheltered a point is, and what that lets through (F-007, slice 1).
##
## ONE query, `probe(owner, pos)`, answers {covered, enclosed} 0..1:
##   covered  = something is overhead (a roof, a deck, a vehicle's roof, an
##              earth-sheltered room's ceiling): rain and snow stop.
##   enclosed = walls on most sides as well: wind, fog and blowing dust stop
##              too (indoor air is only partly relieved for breathing; that
##              rule stays NpcWeatherGate.AIR_INDOOR_RELIEF).
## `gains(covered, enclosed)` is the ONE table of what passes, read by the
## ambient sound (AmbientMix), the dust grains and the fog clearing.
##
## The falling drops themselves are stopped on the GPU by a heightfield the
## precipitation captures (PrecipitationVfx), so they match the drawn roofs
## exactly; this query is the CPU side for everything that is not drawn per
## drop. OSM buildings have no collider, so they are tested by footprint
## (TerrainLoader.roof_surface_at); everything else by physics rays.

const UP_RAY_M := 60.0
## Horizontal rays for "walls round me": count, length. Sixteen, so a few
## corner posts are not walls.
const SIDE_RAYS := 16
const SIDE_RAY_M := 9.0
## A side ray counts as a wall only under cover, and only this many of them
## make a room (a carport with one wall stays "covered").
const ENCLOSED_FROM := 0.45
const ENCLOSED_FULL := 0.85
## A side hit whose surface faces up more than this is ground, not a wall
## (about 60 degrees of slope).
const WALL_MAX_NORMAL_Y := 0.5
## How far in front of a wall the roof must still be overhead.
const WALL_ROOF_CHECK_M := 0.3


## What gets through at a level of shelter (each a 0..1 multiplier on the
## outdoor value). Pure; covered and enclosed are clamped.
static func gains(covered: float, enclosed: float) -> Dictionary:
	var c := clampf(covered if is_finite(covered) else 0.0, 0.0, 1.0)
	var e := minf(clampf(enclosed if is_finite(enclosed) else 0.0, 0.0, 1.0), c)
	return {
		# Precipitation falling on you: any roof stops it.
		"precip": 1.0 - c,
		# Rain HEARD: a roof drums, walls muffle it.
		"rain_sound": lerpf(1.0, 0.5, e),
		"wind_sound": lerpf(1.0, 0.85, c) * lerpf(1.0, 0.3, e),
		"stream_sound": lerpf(1.0, 0.45, e),
		"bird_sound": lerpf(1.0, 0.35, e),
		# Fog and haze inside the room (1 = as outside).
		"fog": 1.0 - e,
		# Blowing grains drawn indoors.
		"dust": lerpf(1.0, 0.15, e),
	}


## {covered, enclosed} from ray results. Pure.
## `up_hit` = something overhead; `side_hits` of `side_total` horizontal rays
## met a wall; `inside_building` = inside an OSM footprint under its roof.
static func from_rays(up_hit: bool, side_hits: int, side_total: int, inside_building: bool = false) -> Dictionary:
	if inside_building:
		return {"covered": 1.0, "enclosed": 1.0}
	if not up_hit:
		return {"covered": 0.0, "enclosed": 0.0}
	var frac := float(side_hits) / float(maxi(side_total, 1))
	return {"covered": 1.0, "enclosed": smoothstep(ENCLOSED_FROM, ENCLOSED_FULL, frac)}


## Probe the live world at `pos`. `owner` is any node in the world (its
## World3D and the TerrainLoader under Main are used); `exclude` = RIDs the
## rays skip (the player's body). Returns {covered, enclosed, source,
## roof_y, box} — `box` = {centre, size, basis} of the room when enclosed
## (for clearing fog inside), else {}.
static func probe(owner: Node3D, pos: Vector3, exclude: Array = []) -> Dictionary:
	var out := {"covered": 0.0, "enclosed": 0.0, "source": "", "roof_y": NAN, "box": {}}
	if owner == null or not owner.is_inside_tree() or not is_finite(pos.x):
		return out
	# OSM buildings: footprint + roof height (no collider).
	var loader := _loader(owner)
	if loader != null and loader.has_method("roof_surface_at"):
		var rs: Dictionary = loader.call("roof_surface_at", pos.x, pos.z)
		if bool(rs.get("ok", false)) and pos.y < float(rs.get("y", -INF)):
			var base := _building_base(loader, pos)
			if is_finite(base) and pos.y > base - 1.0:
				out = from_rays(true, 0, 0, true)
				out["source"] = "building"
				out["roof_y"] = float(rs["y"])
				out["box"] = _building_box(loader, pos, rs, base)
				return out
	var w := owner.get_world_3d()
	if w == null:
		return out
	var space := w.direct_space_state
	if space == null:
		return out
	var q := PhysicsRayQueryParameters3D.create(pos, pos + Vector3.UP * UP_RAY_M)
	q.exclude = exclude
	var up := space.intersect_ray(q)
	if up.is_empty():
		return out
	var roof_y := (up["position"] as Vector3).y
	var hits := 0
	var near := Vector4(SIDE_RAY_M, SIDE_RAY_M, SIDE_RAY_M, SIDE_RAY_M)  # +x, -x, +z, -z
	for i in SIDE_RAYS:
		var a := TAU * float(i) / float(SIDE_RAYS)
		var d := Vector3(cos(a), 0.0, sin(a))
		var sq := PhysicsRayQueryParameters3D.create(pos, pos + d * SIDE_RAY_M)
		sq.exclude = exclude
		var hit := space.intersect_ray(sq)
		# Ground and slopes are not walls (a carport on a hillside is not a room).
		if hit.is_empty() or (hit["normal"] as Vector3).y > WALL_MAX_NORMAL_Y:
			continue
		var dist := pos.distance_to(hit["position"])
		# A wall encloses you only if the roof reaches it: a neighbour's wall
		# past the edge of a carport is not this room's.
		var inner := pos + d * maxf(dist - WALL_ROOF_CHECK_M, 0.0)
		var uq := PhysicsRayQueryParameters3D.create(inner, inner + Vector3.UP * UP_RAY_M)
		uq.exclude = exclude
		if space.intersect_ray(uq).is_empty():
			continue
		hits += 1
		if absf(d.x) > 0.7:
			if d.x > 0.0:
				near.x = minf(near.x, dist)
			else:
				near.y = minf(near.y, dist)
		if absf(d.z) > 0.7:
			if d.z > 0.0:
				near.z = minf(near.z, dist)
			else:
				near.w = minf(near.w, dist)
	out = from_rays(true, hits, SIDE_RAYS, false)
	out["source"] = "structure"
	out["roof_y"] = roof_y
	out["box"] = {}
	if float(out["enclosed"]) > 0.0:
		var x0 := pos.x - near.y
		var x1 := pos.x + near.x
		var z0 := pos.z - near.w
		var z1 := pos.z + near.z
		var y0 := pos.y - 2.0
		out["box"] = {"centre": Vector3((x0 + x1) * 0.5, (y0 + roof_y) * 0.5, (z0 + z1) * 0.5),
			"size": Vector3(x1 - x0, roof_y - y0, z1 - z0), "basis": Basis.IDENTITY}
	return out


static func _loader(owner: Node) -> Node:
	var n: Node = owner
	while n != null:
		var l := n.get_node_or_null("TerrainLoader")
		if l != null:
			return l
		n = n.get_parent()
	return null


## The building's floor: its footprint's lowest ground (the mesh is seated on
## the highest corner; the inside starts at the lowest).
static func _building_base(loader: Node, pos: Vector3) -> float:
	if not loader.has_method("pick_building_at_world"):
		return NAN
	var info: Dictionary = loader.call("pick_building_at_world", pos.x, pos.z)
	var poly: Variant = info.get("points", null)
	if not (poly is PackedVector2Array) or (poly as PackedVector2Array).size() < 3 \
			or not loader.has_method("ground_height_at"):
		return pos.y - 1.5
	var lo := INF
	for p in (poly as PackedVector2Array):
		lo = minf(lo, float(loader.call("ground_height_at", p.x, p.y)))
	return lo if is_finite(lo) else pos.y - 1.5


## The building's room as an oriented box: aligned to the footprint's longest
## edge, from its floor to its roof.
static func _building_box(loader: Node, pos: Vector3, rs: Dictionary, base: float) -> Dictionary:
	var info: Dictionary = loader.call("pick_building_at_world", pos.x, pos.z)
	var poly: Variant = info.get("points", null)
	if not (poly is PackedVector2Array):
		return {}
	return footprint_box(poly, base, float(rs.get("y", base + 3.0)))


## An oriented box round a footprint: x along its longest edge. Pure.
static func footprint_box(poly: PackedVector2Array, y0: float, y1: float) -> Dictionary:
	if poly.size() < 3:
		return {}
	var best := Vector2.RIGHT
	var best_l := -1.0
	for i in poly.size():
		var e := poly[(i + 1) % poly.size()] - poly[i]
		if e.length() > best_l:
			best_l = e.length()
			best = e.normalized()
	var u := best
	var v := Vector2(-u.y, u.x)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in poly:
		var a := Vector2(p.dot(u), p.dot(v))
		lo = Vector2(minf(lo.x, a.x), minf(lo.y, a.y))
		hi = Vector2(maxf(hi.x, a.x), maxf(hi.y, a.y))
	var mid := (lo + hi) * 0.5
	var c2 := u * mid.x + v * mid.y
	var top := maxf(y1, y0 + 1.0)
	var basis := Basis(Vector3(u.x, 0.0, u.y), Vector3.UP, Vector3(v.x, 0.0, v.y))
	return {"centre": Vector3(c2.x, (y0 + top) * 0.5, c2.y), "size": Vector3(hi.x - lo.x, top - y0, hi.y - lo.y),
		"basis": basis}
