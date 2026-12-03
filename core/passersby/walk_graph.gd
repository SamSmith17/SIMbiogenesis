class_name WalkGraph
extends RefCounted

## The streets as a graph people walk (F-041 P11): a RoadGraph in "foot"
## mode (RoadRules.allowed: footway, pedestrian, path, living_street and the
## carriageways, never motorways) clipped to a walk region, with steps left
## out (the walkers are steps-free) and walking speeds and preferences laid
## over the car numbers: everyone walks at one speed, and a carriageway costs
## more than a way made for feet (so a route prefers the pavement side of
## things). OSM sidewalk tags are not kept by RoadGraph, so a carriageway is
## walked along its centre line.

const REGION_HALF_M := 500.0
const WALK_MS := 1.35
## Travel-time multiplier by class: ways for feet 1, a street a little more,
## a road for traffic more again. Estimates.
const PREFER := {
	"pedestrian": 1.0, "footway": 1.0, "path": 1.1, "living_street": 1.0,
	"cycleway": 1.2, "residential": 1.3, "unclassified": 1.4, "service": 1.5,
	"tertiary": 1.6, "secondary": 1.8, "primary": 2.0, "trunk": 3.0,
	"track": 1.5, "festival": 1.2,
}


## `roads`: the loader's OSM road dicts. opts: centre (Vector2), half.
static func build(roads: Array, centre: Vector2, half: float = REGION_HALF_M) -> RoadGraph:
	var kept: Array = []
	for r in roads:
		if r is Dictionary:
			var tags: Variant = (r as Dictionary).get("tags", {})
			if tags is Dictionary and str((tags as Dictionary).get("highway", "")) == "steps":
				continue
			kept.append(r)
	var g := RoadGraph.build(kept, {"centre": centre, "half": half, "mode": "foot"})
	for e in g.e_a.size():
		g.e_speed[e] = WALK_MS
		var cls := str(g.way_of(e).get("cls", "residential"))
		g.e_mul[e] = float(PREFER.get(cls, 1.5))
	g.vmax = WALK_MS
	return g


## The class of the best (most walked) way at a node.
static func node_class(g: RoadGraph, n: int) -> String:
	var best := ""
	var best_rate := -1.0
	for e in g.adj[n] as PackedInt32Array:
		var cls := str(g.way_of(e).get("cls", "residential"))
		var r := PasserbyRates.class_per_h(cls)
		if r > best_rate:
			best_rate = r
			best = cls
	return best


## The longest edge at a node (metres), for the entry's length factor.
static func node_edge_len(g: RoadGraph, n: int) -> float:
	var best := 0.0
	for e in g.adj[n] as PackedInt32Array:
		best = maxf(best, float(g.e_len[e]))
	return best
