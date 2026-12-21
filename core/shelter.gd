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
	var out := {"covered": 0.0, "enclosed": 0.0, "source": "", "roof_y": NAN, "box": {}, "host_model": ""}
	if owner == null or not owner.is_inside_tree() or not is_finite(pos.x):
		return out
	# OSM buildings: footprint + roof height (no collider).
	var loader := _loader(owner)
	if loader != null and loader.has_method("roof_surface_at"):
		var rs: Dictionary = loader.call("roof_surface_at", pos.x, pos.z)
		# A ruined roof that has fallen in keeps nothing off (F-045 phase 7, opt-in).
		if bool(rs.get("ok", false)) and pos.y < float(rs.get("y", -INF)) \
				and not (loader.has_method("ruin_roof_gone") and bool(loader.call("ruin_roof_gone", rs))):
			var base := _building_base(loader, pos)
			if is_finite(base) and pos.y > base - 1.0:
				out = from_rays(true, 0, 0, true)
				out["source"] = "building"
				out["roof_y"] = float(rs["y"])
				out["host_model"] = ""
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
	out["host_model"] = _host_model(up.get("collider", null))
	if float(out["enclosed"]) > 0.0:
		var x0 := pos.x - near.y
		var x1 := pos.x + near.x
		var z0 := pos.z - near.w
		var z1 := pos.z + near.z
		var y0 := pos.y - 2.0
		out["box"] = {"centre": Vector3((x0 + x1) * 0.5, (y0 + roof_y) * 0.5, (z0 + z1) * 0.5),
			"size": Vector3(x1 - x0, roof_y - y0, z1 - z0), "basis": Basis.IDENTITY}
	return out


# ---------------------------------------------------------------------------
# Protection classes (F-007, slice 2). One answer other systems can ask:
# "what does the outdoors get through to where I stand?" Each class is a full
# set of 0..1 multipliers (1 = the outdoors gets through). Pure table in
# `protection()`; the live answer is `at()`. gains() above stays the sound /
# fog / dust-grain table and is not changed by this.
# ---------------------------------------------------------------------------

const CLASS_OPEN := "open"
const CLASS_COVERED := "covered"
const CLASS_ENCLOSED := "enclosed"
const CLASS_SEALED := "sealed"
const CLASS_INSULATED := "insulated"
const CLASS_EARTH_SHELTERED := "earth_sheltered"
const CLASS_GREENHOUSE := "greenhouse"
const CLASSES: Array = [CLASS_OPEN, CLASS_COVERED, CLASS_ENCLOSED, CLASS_SEALED, CLASS_INSULATED,
		CLASS_EARTH_SHELTERED, CLASS_GREENHOUSE]
## The seven multipliers every class carries.
const FACTORS: Array = ["rain", "snow", "wind", "dust_smoke", "fog", "sun", "thermal"]

## `enclosed` at or above this reads as a room when picking a class.
const ENCLOSED_CLASS_FROM := 0.5

## Classes declared by what a thing IS (placed-prop model id). A small static
## table, not a save field; the first-match rule in `at()` reads it. Doors are
## treated as closed in this slice. An undeclared shed or carport is left to
## the geometric probe.
const MODEL_CLASSES := {
	"greenhouse_structure": CLASS_GREENHOUSE,
	"domelab_structure": CLASS_ENCLOSED,
	"geodesic_dome": CLASS_ENCLOSED,
	"toroidlab_structure": CLASS_ENCLOSED,
	"mud_building": CLASS_ENCLOSED,
	"shiftpod": CLASS_ENCLOSED,
	"cargo_container": CLASS_ENCLOSED,
	"intermodal_unit": CLASS_ENCLOSED,
	"vehicle_camper_van": CLASS_ENCLOSED,
	"vehicle_tool_bus": CLASS_ENCLOSED,
	"earthshiplab_structure": CLASS_EARTH_SHELTERED,
}
## Every "vehiclelab_*" model (a designed living vehicle) is a body you can be inside.
const VEHICLE_PREFIX := "vehiclelab_"


## What gets through in a class (each 0..1, 1 = as outdoors), plus
## `ground_coupled`. Pure: never probes. An unknown id is open. "-" and "_" are
## the same in an id ("earth-sheltered").
static func protection(class_id: String) -> Dictionary:
	var id := class_id.strip_edges().to_lower().replace("-", "_")
	# What indoor air keeps of the outdoor smoke / dust: the one rule
	# (NpcWeatherGate.AIR_INDOOR_RELIEF), read, not copied.
	var air := 1.0 - NpcWeatherGate.AIR_INDOOR_RELIEF
	var f := {"rain": 1.0, "snow": 1.0, "wind": 1.0, "dust_smoke": 1.0, "fog": 1.0, "sun": 1.0, "thermal": 1.0}
	var ground := false
	match id:
		CLASS_COVERED:
			f["rain"] = 0.0
			f["snow"] = 0.0
			f["sun"] = 0.0
		CLASS_ENCLOSED, CLASS_SEALED, CLASS_INSULATED, CLASS_EARTH_SHELTERED:
			f["rain"] = 0.0
			f["snow"] = 0.0
			f["wind"] = 0.0
			f["fog"] = 0.0
			f["sun"] = 0.0
			f["dust_smoke"] = air
			if id == CLASS_SEALED:
				f["dust_smoke"] = 0.0
			elif id == CLASS_INSULATED:
				# Only the factor; no temperature is simulated here.
				f["thermal"] = 0.2
			elif id == CLASS_EARTH_SHELTERED:
				f["thermal"] = 0.0
				ground = true
		CLASS_GREENHOUSE:
			f["rain"] = 0.0
			f["snow"] = 0.0
			f["wind"] = 0.0
			f["fog"] = 0.5
			f["sun"] = 1.0
			f["dust_smoke"] = air
			f["thermal"] = 0.8
		_:
			id = CLASS_OPEN
	f["class"] = id
	f["ground_coupled"] = ground
	return f


## The class a probe result alone gives. Pure: building -> enclosed; else
## enclosed >= 0.5 -> enclosed; else covered (>= 0.5) -> covered; else open.
static func class_from_probe(p: Dictionary) -> String:
	if str(p.get("source", "")) == "building":
		return CLASS_ENCLOSED
	var c := float(p.get("covered", 0.0))
	var e := float(p.get("enclosed", 0.0))
	if not is_finite(c):
		c = 0.0
	if not is_finite(e):
		e = 0.0
	if minf(e, c) >= ENCLOSED_CLASS_FROM:
		return CLASS_ENCLOSED
	if c >= ENCLOSED_CLASS_FROM:
		return CLASS_COVERED
	return CLASS_OPEN


## The class a placed prop's model id declares, or "" (leave it to the probe).
static func declared_class(model_id: String) -> String:
	if MODEL_CLASSES.has(model_id):
		return str(MODEL_CLASSES[model_id])
	if model_id.begins_with(VEHICLE_PREFIX):
		return CLASS_ENCLOSED
	return ""


## First match wins: inside an earthworks hole (earth-sheltered); the declared
## class of the thing overhead; else the probe alone. Pure.
static func choose_class(in_hole: bool, host_model: String, p: Dictionary) -> String:
	if in_hole:
		return CLASS_EARTH_SHELTERED
	var d := declared_class(host_model)
	if d != "":
		return d
	return class_from_probe(p)


## The live answer at `pos`: {class, rain, snow, wind, dust_smoke, fog, sun,
## thermal, ground_coupled, covered, enclosed, source}. Calls probe() (pass
## `exclude` = RIDs to skip, e.g. the player's body); `protection()` does not.
static func at(owner: Node3D, pos: Vector3, exclude: Array = []) -> Dictionary:
	return at_probed(owner, pos, probe(owner, pos, exclude))


## `at()` over a probe result already taken (ShelterFx probes once and reuses it).
static func at_probed(owner: Node3D, pos: Vector3, p: Dictionary) -> Dictionary:
	var in_hole := _in_earthworks_hole(owner, pos)
	var cls := choose_class(in_hole, str(p.get("host_model", "")), p)
	var out := protection(cls)
	var c := float(p.get("covered", 0.0))
	var e := float(p.get("enclosed", 0.0))
	var src := str(p.get("source", ""))
	# A declared class vouches for its own roof and walls.
	if cls != CLASS_OPEN:
		c = 1.0
	if cls != CLASS_OPEN and cls != CLASS_COVERED:
		e = 1.0
	if in_hole:
		src = "earthworks"
	elif declared_class(str(p.get("host_model", ""))) != "":
		src = "prop"
	out["covered"] = c
	out["enclosed"] = e
	out["source"] = src
	return out


## Inside a structure's earthworks opening (a basement, an Earthship's sunken
## room) and below its roof. False without a loader or earthworks.
static func _in_earthworks_hole(owner: Node, pos: Vector3) -> bool:
	if owner == null or not owner.is_inside_tree() or not is_finite(pos.x):
		return false
	var loader := _loader(owner)
	if loader == null or not loader.has_method("earthworks_roofs"):
		return false
	var holes: Array = loader.call("earthworks_roofs")
	if holes.is_empty():
		return false
	var h := StructureEarthworks.hole_at(holes, Vector2(pos.x, pos.z))
	if h.is_empty():
		return false
	return pos.y < float(h.get("roof", INF)) and pos.y > float(h.get("floor", -INF)) - 1.0


## The placed prop a ray hit belongs to: its model id, or "".
static func _host_model(collider: Variant) -> String:
	if not (collider is Node) or not is_instance_valid(collider):
		return ""
	var n: Node = collider
	for _i in 8:
		if n == null:
			break
		if n is PlacedProp:
			return str((n as PlacedProp).model_id)
		n = n.get_parent()
	return ""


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
