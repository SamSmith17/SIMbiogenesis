class_name StreetParking
extends RefCounted

## Where a vehicle parks when it cannot reach its spot on site (F-041 P8).
## Pure over a RoadGraph.
##
## Slots come from the ways' OSM parking tags, both schemes:
## `parking:{both,left,right}` (lane / street_side / on_kerb / half_on_kerb /
## shoulder / yes, with `:orientation` and `:restriction`) and the older
## `parking:lane:{both,left,right}` (parallel / diagonal / perpendicular /
## marked …) with `parking:condition:*`. A side tagged no / separate / a
## no_parking or no_stopping restriction, or a way tagged
## `restriction=no_parking|no_stopping`, has no slots. With no tags at all,
## residential / service / unclassified / living_street ways may be parked
## at the kerb (kind "kerb").
##
## A side of an edge is a RUN: a straight kerb line from one end to the other
## (clear of junctions), offset to where the vehicles stand, facing the way
## traffic moves on that side. Vehicles are packed along runs nearest the
## site first by walking distance (the caller's walk function), never two on
## one patch, never across a building or a prop.
##
## The convoy first stops at the kerb nearest the site to drop off
## (`dropoff_point`) and drives on to its slot once the crew has carried the
## load in; `site_reachable` says when that is needed at all.

## Within this walk of the site a slot counts.
const MAX_WALK_M := 400.0
## Kept clear of a junction (a node of degree other than 2).
const END_CLEAR_M := 8.0
## Between two parked vehicles.
const GAP_M := 1.0
## The width a parked vehicle is given when the caller says nothing.
const VEHICLE_W_M := 2.4
## Only cars this short park across a diagonal or perpendicular row.
const SHORT_M := 5.6
## Classes whose untagged kerbs may be parked.
const KERB_CLASSES := ["residential", "service", "unclassified", "living_street"]
const PARK_VALUES := ["lane", "street_side", "on_kerb", "half_on_kerb", "shoulder", "yes",
	"parallel", "diagonal", "perpendicular", "marked", "inline", "orthogonal"]
const BAN_VALUES := ["no", "separate", "no_parking", "no_stopping", "no_standing", "fire_lane",
	"none", "loading_only", "disabled", "private"]
const BAN_RESTRICTIONS := ["no_parking", "no_stopping", "no_standing", "loading_only"]
## The off-road drive from the road to a spot on site, over which the spot
## counts as out of reach for a street vehicle.
const MAX_TAIL_M := 120.0


## What a way allows on one side ("left" / "right" of its drawn direction):
## {state: "ok" | "ban" | "none", kind, orient}.
static func side_rule(park: Dictionary, side: String) -> Dictionary:
	var r := str(park.get("restriction", "")).to_lower()
	if BAN_RESTRICTIONS.has(r):
		return {"state": "ban", "kind": "", "orient": ""}
	# The newer scheme: parking:<side> wins over parking:both.
	var v := _pick(park, "parking:" + side, "parking:both")
	if not v.is_empty():
		if BAN_VALUES.has(v):
			return {"state": "ban", "kind": v, "orient": ""}
		var rs := _pick(park, "parking:%s:restriction" % side, "parking:both:restriction")
		if BAN_RESTRICTIONS.has(rs):
			return {"state": "ban", "kind": v, "orient": ""}
		# Taxi-only and residents-only lanes are not ours.
		var acc := _pick(park, "parking:%s:access" % side, "parking:both:access")
		if acc == "no" or acc == "private":
			return {"state": "ban", "kind": v, "orient": ""}
		var o := _pick(park, "parking:%s:orientation" % side, "parking:both:orientation")
		return {"state": "ok" if PARK_VALUES.has(v) else "none", "kind": v,
			"orient": o if not o.is_empty() else "parallel"}
	# The older scheme.
	var lv := _pick(park, "parking:lane:" + side, "parking:lane:both")
	if not lv.is_empty():
		if BAN_VALUES.has(lv):
			return {"state": "ban", "kind": lv, "orient": ""}
		var cond := _pick(park, "parking:condition:" + side, "parking:condition:both")
		if BAN_RESTRICTIONS.has(cond) or BAN_VALUES.has(cond):
			return {"state": "ban", "kind": lv, "orient": ""}
		var o2 := lv if ["parallel", "diagonal", "perpendicular"].has(lv) else "parallel"
		if lv == "orthogonal":
			o2 = "perpendicular"
		return {"state": "ok" if PARK_VALUES.has(lv) else "none", "kind": "lane", "orient": o2}
	return {"state": "none", "kind": "", "orient": ""}


static func _pick(park: Dictionary, k1: String, k2: String) -> String:
	if park.has(k1):
		return str(park[k1]).to_lower().strip_edges()
	if park.has(k2):
		return str(park[k2]).to_lower().strip_edges()
	return ""


## Where a parked vehicle's middle stands off the way's centre line.
static func offset_for(kind: String, half_w: float, veh_w: float) -> float:
	match kind:
		"half_on_kerb":
			return half_w
		"on_kerb", "street_side", "shoulder":
			return half_w + veh_w * 0.5 + 0.2
		_:
			return maxf(half_w - veh_w * 0.5, veh_w * 0.5)


## The kerb runs within `max_r` of `centre`: [{id, e, side (+1 right of the
## edge, -1 left), a, b (Vector2: the run's ends, in the facing direction),
## dir (Vector2 the parked vehicles face), kind "street" | "kerb", orient,
## len}]. opts: left (drives on the left), veh_w, kerb (false: tagged slots
## only).
static func runs(g: RoadGraph, centre: Vector2, max_r: float, opts: Dictionary = {}) -> Array:
	var out: Array = []
	if g == null:
		return out
	var left := bool(opts.get("left", false))
	var veh_w := float(opts.get("veh_w", VEHICLE_W_M))
	var allow_kerb := bool(opts.get("kerb", true))
	for e in g.e_a.size():
		var na := g.e_a[e]
		var nb := g.e_b[e]
		var a := g.nodes[na]
		var b := g.nodes[nb]
		if Geometry2D.get_closest_point_to_segment(centre, a, b).distance_to(centre) > max_r:
			continue
		var w := g.way_of(e)
		if bool(w.get("festival", false)):
			continue
		var ab := b - a
		var L := ab.length()
		if L < 1.0:
			continue
		var d := ab / L
		var ca := END_CLEAR_M if g.degree(na) != 2 else 0.5
		var cb := END_CLEAR_M if g.degree(nb) != 2 else 0.5
		if L - ca - cb < 5.0:
			continue
		var park: Dictionary = w.get("park", {})
		var ow := int(w.get("ow", 0))
		for side in [1, -1]:
			var rule := side_rule(park, "right" if side == 1 else "left")
			var kind := "street"
			if str(rule["state"]) == "ban":
				continue
			if str(rule["state"]) == "none":
				if not allow_kerb or not KERB_CLASSES.has(str(w.get("cls", ""))):
					continue
				kind = "kerb"
			# The way traffic moves on this side: along the edge on the right
			# (left-hand countries: on the left); a one-way street both sides.
			var facing := d
			if ow == -1:
				facing = -d
			elif ow == 0 and ((side == 1) == left):
				facing = -d
			var off := offset_for(str(rule["kind"]) if kind == "street" else "kerb",
				float(g.e_half[e]), veh_w)
			var right := Vector2(-d.y, d.x)
			var o := right * off * float(side)
			var p0 := a + d * ca + o
			var p1 := b - d * cb + o
			var ra := p0 if facing.dot(d) > 0.0 else p1
			var rb := p1 if facing.dot(d) > 0.0 else p0
			out.append({"id": "e%d:%s" % [e, "r" if side == 1 else "l"], "e": e, "side": side,
				"a": ra, "b": rb, "dir": facing, "kind": kind,
				"orient": str(rule.get("orient", "")) if not str(rule.get("orient", "")).is_empty() else "parallel",
				"len": ra.distance_to(rb)})
	return out


## A parked vehicle's footprint: four corners.
static func rect(pos: Vector2, dir: Vector2, length: float, width: float) -> PackedVector2Array:
	var f := dir.normalized() * length * 0.5
	var s := Vector2(-dir.y, dir.x).normalized() * width * 0.5
	return PackedVector2Array([pos + f + s, pos + f - s, pos - f - s, pos - f + s])


## Whether a footprint overlaps any polygon of `footprints` (Arrays of
## PackedVector2Array).
static func blocked(r: PackedVector2Array, footprints: Array) -> bool:
	var lo := r[0]
	var hi := r[0]
	for p in r:
		lo = lo.min(p)
		hi = hi.max(p)
	for f in footprints:
		var poly: PackedVector2Array = f
		if poly.size() < 3:
			continue
		var plo := poly[0]
		var phi := poly[0]
		for q in poly:
			plo = plo.min(q)
			phi = phi.max(q)
		if phi.x < lo.x or plo.x > hi.x or phi.y < lo.y or plo.y > hi.y:
			continue
		if not Geometry2D.intersect_polygons(r, poly).is_empty():
			return true
	return false


## The convoy's slots: {need id: {pos [x, z], yaw_deg, run, kind, walk_m}}.
## needs: [{id, len, w}] in order (the first gets the best slot). walk_fn:
## Vector2 -> metres to the site (INF = out of reach). footprints: polygons
## a vehicle may not stand on. A need with no slot is left out.
static func allocate(run_list: Array, needs: Array, walk_fn: Callable, footprints: Array = [],
		max_walk: float = MAX_WALK_M) -> Dictionary:
	var out := {}
	# Each run is filled from both ends toward the middle; a cursor is the
	# arc length used from that end.
	var use_a := {}
	var use_b := {}
	var runs_sorted := run_list.duplicate()
	runs_sorted.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return str(p["id"]) < str(q["id"]))
	# Every slot handed out stands in the way of the next: two runs can share
	# one kerb (a festival road laid over an OSM road, ways mapped twice), and
	# the cursors only keep vehicles apart within one run.
	var taken := footprints.duplicate()
	for nd in needs:
		var need: Dictionary = nd
		var ln := float(need.get("len", 6.0))
		var wd := float(need.get("w", VEHICLE_W_M))
		var best := {}
		var best_c := INF
		for r in runs_sorted:
			var run: Dictionary = r
			var rid := str(run["id"])
			var orient := str(run.get("orient", "parallel"))
			var across := orient != "parallel"
			if across and ln > SHORT_M:
				continue
			var a: Vector2 = run["a"]
			var dirv: Vector2 = run["dir"]
			var rl := float(run["len"])
			var along := wd if across else ln
			var ua := float(use_a.get(rid, 0.0))
			var ub := float(use_b.get(rid, 0.0))
			for from_end in [0, 1]:
				# Step past whatever stands in the way, a metre at a time.
				var cur := ua if from_end == 0 else ub
				var tries := 0
				while cur + along <= rl - (ub if from_end == 0 else ua) + 1e-6 and tries < 40:
					var s_mid := cur + along * 0.5 if from_end == 0 else rl - cur - along * 0.5
					var pos := a + dirv * s_mid
					var face := dirv
					if across:
						face = Vector2(-dirv.y, dirv.x) * float(run.get("side", 1))
						if orient == "diagonal":
							face = (face + dirv).normalized()
						pos += face * (ln * 0.5 - wd * 0.5)
					var fp := rect(pos, face, ln, wd)
					if blocked(fp, taken):
						cur += 1.0
						tries += 1
						continue
					var c := float(walk_fn.call(pos))
					if c <= max_walk and (c < best_c - 1e-6):
						best_c = c
						best = {"run": rid, "end": from_end, "cur": cur, "along": along,
							"pos": pos, "face": face, "kind": str(run["kind"])}
					break
		if best.is_empty():
			continue
		var rid2 := str(best["run"])
		var used := float(best["cur"]) + float(best["along"]) + GAP_M
		if int(best["end"]) == 0:
			use_a[rid2] = used
		else:
			use_b[rid2] = used
		taken.append(rect(best["pos"], best["face"], ln + GAP_M, wd + GAP_M * 0.5))
		var p: Vector2 = best["pos"]
		out[str(need["id"])] = {"pos": [snappedf(p.x, 0.01), snappedf(p.y, 0.01)],
			"yaw_deg": snappedf(rad_to_deg(VehicleDrive.yaw_for(best["face"] as Vector2)), 0.01),
			"run": rid2, "kind": str(best["kind"]), "walk_m": snappedf(best_c, 0.1)}
	return out


## Where the convoy stops to drop off: the kerb nearest `site` on a road a
## vehicle may drive, standing in the lane on the site's side, the k-th
## vehicle a length plus a gap behind the one before. {pos, yaw_deg, e, d} or
## {}. lengths: each vehicle's length, in convoy order.
static func dropoff_points(g: RoadGraph, site: Vector2, lengths: Array, opts: Dictionary = {}) -> Array:
	var out: Array = []
	if g == null or g.e_a.is_empty():
		return out
	var left := bool(opts.get("left", false))
	var veh_w := float(opts.get("veh_w", VEHICLE_W_M))
	var near := g.nearest_edge(site, float(opts.get("max_m", RoadRoutes.ACCESS_M)), -1)
	var tries := 0
	var skip := {}
	while not near.is_empty() and tries < 8 and bool(g.way_of(int(near["e"])).get("festival", false)):
		skip[int(near["e"])] = true
		tries += 1
		near = _nearest_non(g, site, skip, float(opts.get("max_m", RoadRoutes.ACCESS_M)))
	if near.is_empty():
		return out
	var e := int(near["e"])
	var a := g.nodes[g.e_a[e]]
	var b := g.nodes[g.e_b[e]]
	var d := (b - a).normalized()
	var right := Vector2(-d.y, d.x)
	# The side the site is on; the vehicle drives the way that puts its kerb
	# there (one-way streets: their own way).
	var side := 1.0 if (site - (near["p"] as Vector2)).dot(right) >= 0.0 else -1.0
	var ow := int(g.way_of(e).get("ow", 0))
	var facing := d
	if ow == -1:
		facing = -d
	elif ow == 0 and ((side > 0.0) == left):
		facing = -d
	var off := offset_for("lane", float(g.e_half[e]), veh_w)
	var base: Vector2 = (near["p"] as Vector2) + right * off * side
	var back := 0.0
	for i in lengths.size():
		var ln := float(lengths[i])
		var pos := base - facing * (back + ln * 0.5)
		back += ln + GAP_M * 2.0
		out.append({"pos": pos, "yaw_deg": rad_to_deg(VehicleDrive.yaw_for(facing)), "e": e,
			"d": float(near["d"])})
	return out


static func _nearest_non(g: RoadGraph, p: Vector2, skip: Dictionary, max_d: float) -> Dictionary:
	var best := {}
	var bd := max_d
	for e in g.e_a.size():
		if skip.has(e) or bool(g.way_of(e).get("festival", false)):
			continue
		var a := g.nodes[g.e_a[e]]
		var b := g.nodes[g.e_b[e]]
		var q := Geometry2D.get_closest_point_to_segment(p, a, b)
		var dd := q.distance_to(p)
		if dd <= bd:
			bd = dd
			best = {"e": e, "p": q, "d": dd}
	return best


## Whether a vehicle can drive from the road to its spot on site: the road is
## within MAX_TAIL_M of the spot's approach, the straight drive from it to
## the approach and on to the spot crosses no footprint (buildings, props;
## the vehicle's width counted), and the spot itself stands clear of them.
static func site_reachable(g: RoadGraph, park_xz: Vector2, park_yaw_deg: float,
		footprints: Array, veh_len: float = 6.0, veh_w: float = VEHICLE_W_M) -> bool:
	if g == null or g.node_count() == 0:
		return true   # no streets: the old way in through the gate
	var appr := VehicleDrive.approach_point(park_xz, park_yaw_deg)
	var near := g.nearest_edge(appr, MAX_TAIL_M)
	if near.is_empty():
		return false
	var from: Vector2 = near["p"]
	var dirp := VehicleDrive.forward(deg_to_rad(park_yaw_deg))
	if blocked(rect(park_xz, dirp, veh_len, veh_w), footprints):
		return false
	for seg in [[from, appr], [appr, park_xz]]:
		var p0: Vector2 = seg[0]
		var p1: Vector2 = seg[1]
		if p0.distance_to(p1) < 0.5:
			continue
		var mid := (p0 + p1) * 0.5
		var dd := (p1 - p0).normalized()
		# A drawn rectangle along the leg, the vehicle's width wide.
		if blocked(rect(mid, dd, p0.distance_to(p1), veh_w), footprints):
			return false
	return true
