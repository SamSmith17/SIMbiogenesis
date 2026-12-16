## A clear spot for a house check's test house: no placed prop, no map
## building, no tree and no more than MAX_RISE_M of ground rise within the
## house's square (a tree there is drawn standing in the rooms). The checks used to place at a fixed
## offset from the player, which on Mount Vernon now lands in a cargo container.
## Used as `const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")`.
extends RefCounted

## Clearance kept round a placed prop's middle, on top of the house's own half
## size (records hold only a centre; most props are under 6 m across).
const PROP_CLEAR_M := 7.0
## Most the ground may rise across the house's square: past it a bank of
## terrain shows through the floor and walls of a test house.
const MAX_RISE_M := 0.6


## The nearest clear spot to `from` (world x, z), for a house `half_m` across
## from its middle. Searches rings outward; falls back to `from` + 60 m.
static func free_spot(main: Node, from: Vector2, half_m: float = 9.0) -> Vector2:
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var recs: Array = []
	if loader != null and loader.has_method("placed_prop_records"):
		recs = loader.call("placed_prop_records")
	# Level, treeless ground first; then steeper, then (last) among trees.
	for tier in [[MAX_RISE_M, true], [1.5, true], [3.0, true], [MAX_RISE_M, false], [3.0, false]]:
		var rise := float(tier[0])
		var no_trees := bool(tier[1])
		for ring in [16.0, 24.0, 32.0, 44.0, 58.0, 75.0, 95.0, 120.0, 150.0, 190.0, 240.0]:
			for k in 16:
				var a := TAU * float(k) / 16.0
				var c := from + Vector2(cos(a), sin(a)) * float(ring)
				if _clear(loader, recs, c, half_m, rise, no_trees):
					print("housespot: %.0f m out, ground rise under %.1f m, trees %s" % [ring, rise, "kept clear" if no_trees else "allowed"])
					return c
	print("housespot: no clear spot found; using 60 m south")
	return from + Vector2(0.0, 60.0)


static func _clear(loader: Node, recs: Array, c: Vector2, half_m: float, max_rise: float, no_trees: bool) -> bool:
	for r in recs:
		var p := Vector2(float(r.get("x", 0.0)), float(r.get("z", 0.0)))
		if p.distance_to(c) < half_m + PROP_CLEAR_M:
			return false
	if loader != null and loader.has_method("pick_building_at_world"):
		var e := half_m + 2.0
		for dx in [-e, 0.0, e]:
			for dz in [-e, 0.0, e]:
				var hit = loader.call("pick_building_at_world", c.x + float(dx), c.y + float(dz))
				if hit is Dictionary and bool((hit as Dictionary).get("valid", true)) and not (hit as Dictionary).is_empty():
					return false
	if no_trees and loader != null and loader.has_method("forest_trees_within"):
		if int(loader.call("forest_trees_within", c.x, c.y, half_m * 1.45 + 2.0)) > 0:
			return false
	if loader != null and loader.has_method("ground_height_at"):
		var lo := INF
		var hi := -INF
		var h := half_m + 1.0
		for dx in [-h, 0.0, h]:
			for dz in [-h, 0.0, h]:
				var y := float(loader.call("ground_height_at", c.x + float(dx), c.y + float(dz)))
				if is_nan(y):
					return false
				lo = minf(lo, y)
				hi = maxf(hi, y)
		if hi - lo > max_rise:
			return false
	return true
