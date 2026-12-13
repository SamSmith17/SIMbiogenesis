class_name RealCamWorldPick
extends RefCounted

## Where a ray from the camera meets the world (F-052, plan slice 3; slice 4's
## clicked pairs use it too). IMPURE (physics space, the TerrainLoader), so the
## selftests never load it. Once per CLICK, never per frame.
##
## The ladder, nearest answer wins:
##   1. a physics ray (placed props and the coarse terrain collider; the player's
##      own body is excluded). A hit on a PlacedProp is "prop", else "terrain"
##      (its height is then the authoritative walkable footing, as
##      TerrainSurfaceQuery does it);
##   2. TerrainLoader.roof_ray, because OSM buildings have NO collider: a roof is
##      taken when it is nearer than the physics hit (a building in front of the
##      ground behind it), "roof";
##   3. a heightfield march over surface_height_at for the ground the physics
##      space does not cover (a far hill beyond the collider): stride grows with
##      distance, at most MARCH_SAMPLES samples, then BISECT_ITER bisections,
##      "surface".
## pick() returns {ok, X: [x, y, z] (float64 numbers), hit, dist} or {ok: false,
## reason}. X are SITE metres. A ray into the sky (no hit) is not ok.

const MARCH_SAMPLES := 400
const BISECT_ITER := 20
const MARCH_START_M := 0.5
const ROOF_MAX_M := 4000.0


static func pick(main: Node, origin: Vector3, dir: Vector3, max_m: float = 20000.0) -> Dictionary:
	if main == null or not is_instance_valid(main) or not main.is_inside_tree():
		return {"ok": false, "reason": "no_world"}
	var d := dir.normalized()
	if d.length() < 0.5:
		return {"ok": false, "reason": "no_direction"}
	var best_t := INF
	var best_hit := ""
	var best_p := Vector3.ZERO
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)

	# 1. Physics.
	var world: World3D = (main as Node3D).get_world_3d() if main is Node3D else main.get_viewport().find_world_3d()
	var space: PhysicsDirectSpaceState3D = world.direct_space_state if world != null else null
	if space != null:
		var q := PhysicsRayQueryParameters3D.create(origin, origin + d * max_m)
		q.collide_with_areas = false
		q.collide_with_bodies = true
		var player := main.get_node_or_null("Player")
		if player is CollisionObject3D:
			q.exclude = [(player as CollisionObject3D).get_rid()]
		var hit: Dictionary = space.intersect_ray(q)
		if not hit.is_empty():
			var p: Vector3 = hit["position"] as Vector3
			var collider: Variant = hit.get("collider")
			var is_prop := false
			var n: Node = collider as Node
			while n != null:
				if n is PlacedProp:
					is_prop = true
					break
				n = n.get_parent()
			best_hit = "prop" if is_prop else "terrain"
			if not is_prop:
				var gy := TerrainSurfaceQuery.ground_height_at(main, p.x, p.z)
				if not is_nan(gy):
					p.y = gy
			best_p = p
			best_t = origin.distance_to(p)

	# 2. A roof in front of whatever the physics ray found.
	if loader != null and loader.has_method("roof_ray"):
		var reach := minf(minf(best_t, max_m), ROOF_MAX_M)
		var rr: Dictionary = loader.call("roof_ray", origin, d, reach)
		if bool(rr.get("ok", false)):
			var rp: Vector3 = rr.get("position", Vector3.ZERO)
			var rt := origin.distance_to(rp)
			if rt < best_t:
				best_t = rt
				best_p = rp
				best_hit = "roof"

	# 3. The heightfield, only when nothing nearer was found.
	if is_inf(best_t) and loader != null and loader.has_method("surface_height_at"):
		var m := march_heightfield(origin, d, max_m, func(x: float, z: float) -> float:
			return float(loader.call("surface_height_at", x, z)))
		if bool(m.get("ok", false)):
			best_t = float(m["t"])
			best_p = origin + d * best_t
			best_hit = "surface"

	if is_inf(best_t):
		return {"ok": false, "reason": "no_hit"}
	return {"ok": true, "X": [float(best_p.x), float(best_p.y), float(best_p.z)],
		"hit": best_hit, "dist": float(best_t)}


## The ray's first crossing of the surface `height(x, z)`: {ok, t} or {ok: false}.
## The stride grows geometrically so MARCH_SAMPLES samples reach `max_m`
## (fine near the camera, coarse far away), then the bracket is bisected.
## Public (and free of the engine) so a check can drive it with a made-up surface.
static func march_heightfield(origin: Vector3, dir: Vector3, max_m: float, height: Callable) -> Dictionary:
	var g := stride_growth(max_m)
	var dt := MARCH_START_M
	var t_prev := 0.0
	var above_prev := origin.y - float(height.call(origin.x, origin.z)) > 0.0
	var t := 0.0
	for _i in MARCH_SAMPLES:
		t += dt
		if t > max_m:
			t = max_m
		var p := origin + dir * t
		var above := p.y - float(height.call(p.x, p.z)) > 0.0
		if above_prev and not above:
			var lo := t_prev
			var hi := t
			for _b in BISECT_ITER:
				var mid := 0.5 * (lo + hi)
				var pm := origin + dir * mid
				if pm.y - float(height.call(pm.x, pm.z)) > 0.0:
					lo = mid
				else:
					hi = mid
			return {"ok": true, "t": 0.5 * (lo + hi)}
		above_prev = above
		t_prev = t
		if t >= max_m:
			break
		dt *= g
	return {"ok": false}


## The growth factor g with MARCH_START_M * (g^N - 1) / (g - 1) = max_m (by bisection).
static func stride_growth(max_m: float) -> float:
	if max_m <= MARCH_START_M * float(MARCH_SAMPLES):
		return 1.0
	var lo := 1.0
	var hi := 1.2
	for _i in 60:
		var mid := 0.5 * (lo + hi)
		var total := MARCH_START_M * (pow(mid, float(MARCH_SAMPLES)) - 1.0) / (mid - 1.0)
		if total < max_m:
			lo = mid
		else:
			hi = mid
	return 0.5 * (lo + hi)
