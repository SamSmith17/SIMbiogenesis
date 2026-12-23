class_name ChannelCarver
extends RefCounted

## Carves waterway channels into the procedural channel tile layer — pure and
## worker-thread safe (it reads only a WaterGroundSampler and plain data, and
## RETURNS tile arrays for the main thread to install).
##
## One job does two things:
##   1. Profiles — every feature's bed (ChannelProfile), processed outlets-first
##      so a tributary's bed is floored at the bed of whatever it drains into.
##   2. Rasterisation — each carved segment (two consecutive profile stations on
##      a SURFACE span) is swept as a trapezoid: flat bed `bed_w` wide, banks
##      rising 1 : `bank_slope`. Each tile sample keeps the LOWEST target any
##      segment proposes (channels union), and the delta is
##      min(0, target − base): carving only ever lowers.
##
## Incremental: a feature whose profile (and section/modes) is unchanged keeps
## its footprint. Only tiles inside the old ∪ new footprints of changed features
## are re-rasterised — but ALL features overlapping those tiles are swept into
## them, so a junction tile shared by two rivers stays correct when only one
## moved. Rasterising per segment (not per tile × all segments) keeps a 3 km
## river to well under a second.

const CELL_M := TerrainEditTiles.CELL_M
const TILE_CELLS := TerrainEditTiles.TILE_CELLS
## Channels stop this far inside the hi-res patch edge — the HeightField sinks
## the DetailGround only inside the patch, and the coarse Ground beyond it is
## never carved.
const PATCH_MARGIN_M := 24.0


## Rounding radius (m) of the bank TOE — the crease where the flat bed meets
## the bank. Anything sharper than the 1.5 m edit grid aliases into a sawtooth
## along a diagonal channel; a C1 blend over ±TOE_ROUND_M does not.
const TOE_ROUND_M := 1.5
## Softness (m) of the bank LIP, where the cut meets the untouched ground.
const LIP_SOFT_M := 0.25


# --- Beds and banks of mapped water areas -----------------------------------
# A lake or river area is drawn as a sheet at a level; the height map knows
# nothing of it, so the ground pokes through the sheet in places and the
# waterline follows the height map's own facets. A BED shapes the ground to the
# drawn water: a shelf falling away from the outline inside, a bank rising from
# it outside, so the waterline IS the (rounded) outline.

## The bed falls 1 : BED_RUN from the outline to BED_DEPTH_M.
const BED_RUN := 4.0
const BED_DEPTH_M := 0.6
## The shelf is always cut this far in from the outline (m), then only where
## the ground would show through the water (fading between the two).
const BED_ALWAYS_M := 4.0
const BED_ALWAYS_END_M := 8.0
## Further in, ground closer under the surface than this is cut to BED_DEPTH_M.
const BED_POKE_M := 0.04
## The bank rises 1 : BED_RUN for BANK_LIP_M (the beach), then 1 : BANK_RUN.
const BANK_LIP_M := 1.2
const BANK_RUN := 2.0
## How far outside the outline a bank is shaped (m).
const BANK_REACH_M := 12.0
## Low ground at the waterline is RAISED to the shelf / the beach (the sheet
## would hang in the air over it), fully within these distances of the outline
## and fading to none (m, inside / outside).
const FILL_IN_M := 1.0
const FILL_IN_END_M := 4.0
const FILL_OUT_M := 1.0
const FILL_OUT_END_M := 6.0
## Most a bed raises the ground (m). Ground further below the water than this
## means the level is wrong there; the raise fades out by twice this.
const FILL_MAX_M := 1.5
## Beds fade out over this distance (m) before the edge of the carved patch.
const BED_EDGE_FADE_M := 12.0
## A road that crosses a water area is a bridge: the ground under it (this far
## past the road's edge, m) is never cut, and stands at least BRIDGE_DECK_M over
## the water (the height map often has the river's level there, and the road
## drowned). It fades to the full bed over BRIDGE_FADE_M more, and runs on as
## far as the bank is shaped past each end.
const BRIDGE_MARGIN_M := 1.0
const BRIDGE_FADE_M := 3.0
const BRIDGE_DECK_M := 1.0
## Bump when the bed's shape rules change (it is part of every bed signature).
const BED_VERSION := 1


## Depth of the shelf under the water `d` metres inside the outline.
static func bed_depth(d: float) -> float:
	return minf(d / BED_RUN, BED_DEPTH_M)


## Height of the bank over the water `d` metres outside the outline.
static func bank_rise(d: float) -> float:
	if d <= BANK_LIP_M:
		return d / BED_RUN
	return BANK_LIP_M / BED_RUN + (d - BANK_LIP_M) / BANK_RUN


## How much low ground `x` metres under the wanted surface is raised.
static func bed_fill(x: float) -> float:
	if x <= FILL_MAX_M:
		return maxf(x, 0.0)
	return maxf(2.0 * FILL_MAX_M - x, 0.0)


## The change a bed makes to ground at `base`: `d` = metres from the outline
## (+ inside), `surface` = the water's height there. INF = deep inside.
static func bed_delta(d: float, surface: float, base: float) -> float:
	if d >= 0.0:
		var target := surface - bed_depth(d)
		var x := target - base
		# Deep inside: only ground that would show through.
		var poke := x if base > surface - BED_POKE_M else 0.0
		if d >= BED_ALWAYS_END_M:
			return poke
		var w := 1.0 - smoothstep(BED_ALWAYS_M, BED_ALWAYS_END_M, d)
		var wf := 1.0 - smoothstep(FILL_IN_M, FILL_IN_END_M, d)
		var exact := x if x < 0.0 else bed_fill(x)
		return lerpf(poke, lerpf(soft_cut(x), exact, wf), w)
	var od := -d
	if od > BANK_REACH_M:
		return 0.0
	var xo := surface + bank_rise(od) - base
	var wo := 1.0 - smoothstep(FILL_OUT_M, FILL_OUT_END_M, od)
	var exact_o := xo if xo < 0.0 else bed_fill(xo)
	return lerpf(soft_cut(xo), exact_o, wo)


## A bed's id and signature. `area` is an OsmWaterClean area record.
static func bed_id(area: Dictionary) -> String:
	return "area:%d" % hash(area.get("points"))


static func bed_signature(area: Dictionary, half: float) -> int:
	var grid: Dictionary = area.get("grid", {})
	return hash([area.get("points"), area.get("ys"), int(grid.get("sig", 0)),
		snappedf(half, 0.5), BED_VERSION])


static func _bed_rect(area: Dictionary, half: float) -> Rect2:
	var r: Rect2 = (area["rect"] as Rect2).grow(BANK_REACH_M + CELL_M)
	return r.intersection(Rect2(-half, -half, 2.0 * half, 2.0 * half))


## The roads that can cross a bed, for `_bridges_over`: [[bounds, points,
## half width], ...] of those reaching into the carved patch. Tunnels are left out.
static func _roads_in_patch(roads: Array, half: float) -> Array:
	var out: Array = []
	var patch := Rect2(-half, -half, 2.0 * half, 2.0 * half)
	for r_v in roads:
		if not (r_v is Dictionary):
			continue
		var road: Dictionary = r_v
		var pts_v: Variant = road.get("points", null)
		if not (pts_v is PackedVector2Array):
			continue
		var pts: PackedVector2Array = pts_v
		if pts.size() < 2:
			continue
		var tags: Dictionary = road.get("tags", {}) if road.get("tags", {}) is Dictionary else {}
		if str(tags.get("tunnel", "no")) != "no" or str(tags.get("layer", "0")).begins_with("-"):
			continue
		var lo := pts[0]
		var hi := pts[0]
		for p in pts:
			lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
			hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
		var box := Rect2(lo, hi - lo)
		if not box.grow(0.1).intersects(patch):
			continue
		out.append([box, pts, float(road.get("half_width_m", 4.0))])
	return out


## The stretches of road that lie over a bed: [[a, b, keep radius, bounds], ...],
## each run on past both ends as far as a bank is shaped.
static func _bridges_over(area: Dictionary, roads_pre: Array) -> Array:
	var out: Array = []
	var ring: PackedVector2Array = area["points"]
	var box: Rect2 = area["rect"]
	for r_v in roads_pre:
		if not (r_v[0] as Rect2).grow(0.1).intersects(box):
			continue
		var keep := float(r_v[2]) + BRIDGE_MARGIN_M
		for piece_v in Geometry2D.intersect_polyline_with_polygon(r_v[1], ring):
			var piece: PackedVector2Array = piece_v
			var m := piece.size()
			if m < 2:
				continue
			for i in m - 1:
				var a := piece[i]
				var b := piece[i + 1]
				var dir := (b - a).normalized()
				if i == 0:
					a -= dir * BANK_REACH_M
				if i == m - 2:
					b += dir * BANK_REACH_M
				var sb := Rect2(a, Vector2.ZERO).expand(b).grow(keep + BRIDGE_FADE_M)
				out.append([a, b, keep, sb])
	return out


## 0 under a bridge, 1 clear of it.
static func _bridge_weight(p: Vector2, bridges: Array) -> float:
	var w := 1.0
	for b_v in bridges:
		if not (b_v[3] as Rect2).has_point(p):
			continue
		var q := Geometry2D.get_closest_point_to_segment(p, b_v[0], b_v[1])
		var keep := float(b_v[2])
		w = minf(w, smoothstep(keep, keep + BRIDGE_FADE_M, p.distance_to(q)))
		if w <= 0.0:
			return 0.0
	return w


static func _rect_keys(r: Rect2) -> Array:
	var keys: Array = []
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return keys
	var span := CELL_M * float(TILE_CELLS)
	for tz in range(floori(r.position.y / span), floori(r.end.y / span) + 1):
		for tx in range(floori(r.position.x / span), floori(r.end.x / span) + 1):
			keys.append(Vector2i(tx, tz))
	return keys


## Work out one bed's change at every sample of the dirty tiles it reaches and
## write it into `out` ({tile key -> Array of deltas, NAN = none}).
static func _rasterise_bed(area: Dictionary, half: float, sampler: WaterGroundSampler,
		dirty: Dictionary, out: Dictionary, e: int, roads_pre: Array = [],
		keep_out: Dictionary = {}) -> void:
	var rect := _bed_rect(area, half)
	if rect.size.x <= 0.0 or rect.size.y <= 0.0 or not _rect_touches_keys(rect, dirty):
		return
	var ring: PackedVector2Array = area["points"]
	var n := ring.size()
	if n < 3:
		return
	var grid: Dictionary = area.get("grid", {})
	var ys: PackedFloat32Array = area.get("ys", PackedFloat32Array())
	var is_grid := not grid.is_empty()
	if not is_grid and ys.size() != 1:
		return
	var gi0 := ceili(rect.position.x / CELL_M)
	var gj0 := ceili(rect.position.y / CELL_M)
	var gi1 := floori(rect.end.x / CELL_M)
	var gj1 := floori(rect.end.y / CELL_M)
	var w := gi1 - gi0 + 1
	var h := gj1 - gj0 + 1
	if w <= 0 or h <= 0:
		return
	# Distance to the outline (and, for a sheet that falls, the nearest outline
	# point) within the band where it matters; INF beyond.
	var reach := maxf(BANK_REACH_M, BED_ALWAYS_END_M) + CELL_M
	var dist := PackedFloat32Array()
	dist.resize(w * h)
	dist.fill(INF)
	var near := PackedVector2Array()
	if is_grid:
		near.resize(w * h)
	# Row crossings for the inside test (half-open rule on z).
	var rows: Array = []
	rows.resize(h)
	for i in n:
		var a := ring[i]
		var b := ring[(i + 1) % n]
		var lo_z := minf(a.y, b.y)
		var hi_z := maxf(a.y, b.y)
		if hi_z > lo_z:
			var r0 := maxi(ceili(lo_z / CELL_M), gj0)
			var r1 := mini(ceili(hi_z / CELL_M) - 1, gj1)
			for gj in range(r0, r1 + 1):
				var z := float(gj) * CELL_M
				var x := a.x + (b.x - a.x) * (z - a.y) / (b.y - a.y)
				# (An Array per row: a packed array held in an Array is a copy.)
				if rows[gj - gj0] == null:
					rows[gj - gj0] = []
				(rows[gj - gj0] as Array).append(x)
		var ei0 := maxi(floori((minf(a.x, b.x) - reach) / CELL_M), gi0)
		var ei1 := mini(ceili((maxf(a.x, b.x) + reach) / CELL_M), gi1)
		var ej0 := maxi(floori((lo_z - reach) / CELL_M), gj0)
		var ej1 := mini(ceili((hi_z + reach) / CELL_M), gj1)
		if ei0 > ei1 or ej0 > ej1:
			continue
		var ab := b - a
		var l2 := ab.length_squared()
		for gj in range(ej0, ej1 + 1):
			var pz := float(gj) * CELL_M
			var row := (gj - gj0) * w
			for gi in range(ei0, ei1 + 1):
				var p := Vector2(float(gi) * CELL_M, pz)
				var t := 0.0 if l2 < 1e-9 else clampf((p - a).dot(ab) / l2, 0.0, 1.0)
				var q := a + ab * t
				var dd := p.distance_to(q)
				var idx := row + gi - gi0
				if dd < dist[idx]:
					dist[idx] = dd
					if is_grid:
						near[idx] = q
	var gcell := float(grid.get("cell", 1.0)) if is_grid else 1.0
	var bridges := _bridges_over(area, roads_pre)
	for gj in range(gj0, gj1 + 1):
		var cross: Array = []
		if rows[gj - gj0] != null:
			cross = rows[gj - gj0]
			cross.sort()
		var pz := float(gj) * CELL_M
		var row := (gj - gj0) * w
		var ci := 0
		var inside := false
		for gi in range(gi0, gi1 + 1):
			var px := float(gi) * CELL_M
			while ci < cross.size() and float(cross[ci]) <= px:
				inside = not inside
				ci += 1
			var idx := row + gi - gi0
			var dd := dist[idx]
			if not inside and dd > BANK_REACH_M:
				continue
			var surface := INF
			if is_grid:
				var p := Vector2(px, pz)
				surface = OsmWaterClean.surface_y(area, p)
				if surface == INF and dd != INF:
					# On the bank, or between the outline and the sheet's first
					# nodes: the water's height at the nearest point of the outline.
					var q := near[idx]
					surface = OsmWaterClean.surface_y(area, q)
					if surface == INF and dd > 1e-3:
						var inward := (q - p) / dd * (1.0 if not inside else -1.0)
						surface = OsmWaterClean.surface_y(area, q + inward * gcell)
						if surface == INF:
							surface = OsmWaterClean.surface_y(area, q + inward * gcell * 2.0)
				if surface == INF:
					continue
			else:
				surface = ys[0]
			var edge := half - maxf(absf(px), absf(pz))
			if edge <= 0.0:
				continue
			var delta := bed_delta(dd if inside else -dd, surface, sampler.base_at(px, pz))
			delta *= clampf(edge / BED_EDGE_FADE_M, 0.0, 1.0)
			var bw := 1.0
			if not bridges.is_empty():
				bw = _bridge_weight(Vector2(px, pz), bridges)
				if bw < 1.0:
					var deck := maxf(surface + BRIDGE_DECK_M - sampler.base_at(px, pz), 0.0)
					delta = lerpf(deck * clampf(edge / BED_EDGE_FADE_M, 0.0, 1.0), delta, bw)
			if absf(delta) < 1e-3 and bw >= 1.0:
				continue
			# Under a bridge its weight (0 = under the deck) goes to `keep_out`, so a
			# stream's channel does not cut the deck (see run()).
			_write_bed(gi, gj, delta, dirty, out, e)
			if bw < 1.0:
				_write_bed(gi, gj, bw, dirty, keep_out, e)


## Write a bed's change at global sample (gi, gj) into every dirty tile owning
## it. Where two beds meet the lower ground wins.
static func _write_bed(gi: int, gj: int, delta: float, dirty: Dictionary, out: Dictionary, e: int) -> void:
	var tx := floori(float(gi) / float(TILE_CELLS))
	var tz := floori(float(gj) / float(TILE_CELLS))
	var li := gi - tx * TILE_CELLS
	var lj := gj - tz * TILE_CELLS
	_write_bed_tile(Vector2i(tx, tz), li, lj, delta, dirty, out, e)
	if li == 0:
		_write_bed_tile(Vector2i(tx - 1, tz), TILE_CELLS, lj, delta, dirty, out, e)
	if lj == 0:
		_write_bed_tile(Vector2i(tx, tz - 1), li, TILE_CELLS, delta, dirty, out, e)
	if li == 0 and lj == 0:
		_write_bed_tile(Vector2i(tx - 1, tz - 1), TILE_CELLS, TILE_CELLS, delta, dirty, out, e)


static func _write_bed_tile(key: Vector2i, li: int, lj: int, delta: float, dirty: Dictionary,
		out: Dictionary, e: int) -> void:
	if not dirty.has(key):
		return
	var arr: Array
	if out.has(key):
		arr = out[key]
	else:
		arr = []
		arr.resize(e * e)
		arr.fill(NAN)
		out[key] = arr
	var idx := lj * e + li
	var cur: float = arr[idx]
	if is_nan(cur) or delta < cur:
		arr[idx] = delta


## Height of the channel surface above the bed at lateral distance `d` from the
## centreline: flat across the bed half-width `hb`, then rising 1 : `z` — with
## the toe rounded by a quadratic blend (value and slope continuous).
static func section_offset(d: float, hb: float, z: float) -> float:
	var x := d - hb
	var r := minf(TOE_ROUND_M, hb)
	if x <= -r:
		return 0.0
	if x >= r:
		return x / z
	return (x + r) * (x + r) / (4.0 * r) / z


## Soft minimum of 0 and `x` (target − ground): equals x for a deep cut, 0 well
## above the ground, and rounds the lip in between instead of leaving a crease.
static func soft_cut(x: float) -> float:
	var k := LIP_SOFT_M
	if x < -8.0 * k:
		return x
	if x > 8.0 * k:
		return 0.0
	return -k * log(1.0 + exp(-x / k))


## A stable signature of everything a feature's carve depends on.
static func feature_signature(f: Dictionary, profile: Dictionary, carve_on: bool) -> int:
	var bed: PackedFloat32Array = profile.get("bed", PackedFloat32Array())
	return hash([f.get("points"), f.get("modes"), f.get("section"), bool(f.get("carve", true)),
		carve_on, bed, f.get("erosion", PackedFloat32Array())])


## The same without the bed and the erosion: what the channel IS (its line,
## spans, section, switches and the ground under it). Two carves whose
## signatures differ while this matches differ only by erosion (a feature's own
## or the bed of the channel it runs into), and need only the light apply.
static func shape_signature(f: Dictionary, profile: Dictionary, carve_on: bool) -> int:
	var ground: PackedFloat32Array = profile.get("ground", PackedFloat32Array())
	return hash([f.get("points"), f.get("modes"), f.get("section"), bool(f.get("carve", true)),
		carve_on, ground])


## Run a carve job. `job`:
##   features       resolved StreamNetwork features
##   sampler        WaterGroundSampler (base ground, no tile layers)
##   carve_enabled  map-wide switch
##   prev_sigs      {feature id -> int} from the previous run
##   prev_footprints{feature id -> Array[Vector2i]}
##   force_all      re-rasterise every footprint (first load / cache miss)
##   beds           OsmWaterClean area records (drawn lakes and river areas)
##                  whose bed and banks are shaped to their water
##   beds_hold      the areas are not known yet (the first carve of a load):
##                  the beds of the previous run are kept as they are
##   roads          OSM roads (a road over a bed is a bridge)
## Returns {profiles, sigs, footprints, tiles: {Vector2i -> PackedFloat32Array},
##          touched: Array[Vector2i]}. A touched key absent from `tiles` must be
##          REMOVED from the channel layer.
static func run(job: Dictionary) -> Dictionary:
	var features: Array = job.get("features", [])
	var sampler: WaterGroundSampler = job.get("sampler")
	var carve_on := bool(job.get("carve_enabled", true))
	var prev_sigs: Dictionary = job.get("prev_sigs", {})
	var prev_fp: Dictionary = job.get("prev_footprints", {})
	var force_all := bool(job.get("force_all", false))
	var ground_fn := Callable(sampler, "base_at")

	# --- 1. Profiles, outlets first --------------------------------------
	var links := StreamNetwork.drainage_links(features)
	var order := StreamNetwork.downstream_first_order(features, links)
	var profiles := {}
	var sigs := {}
	var shape_sigs := {}
	for f_v in order:
		var f: Dictionary = f_v
		var id: String = f["id"]
		var sec: Dictionary = f["section"]
		var floor_y := NAN
		var l: Dictionary = links.get(id, {})
		if not l.is_empty() and profiles.has(l["into"]):
			floor_y = ChannelProfile.bed_at(profiles[l["into"]], float(l["at_s"])).x
		# Banks are checked one metre past the bed edge on both sides.
		var prof := ChannelProfile.compute(f["points"], ground_fn,
			float(sec.get("depth", 0.8)), float(sec.get("max_cut", 6.0)), floor_y,
			ChannelProfile.STEP_M, ChannelProfile.SMOOTH_RADIUS_M,
			float(sec.get("bed_w", 2.0)) * 0.5 + 1.0,
			f.get("erosion", PackedFloat32Array()))
		prof["varc"] = StreamNetwork.vertex_arc(f["points"])
		profiles[id] = prof
		sigs[id] = feature_signature(f, prof, carve_on)
		shape_sigs[id] = shape_signature(f, prof, carve_on)

	# --- 2. Which tiles need re-rasterising -------------------------------
	var footprints := {}
	var dirty := {}
	var segs_by_feature := {}
	for f_v in features:
		var f: Dictionary = f_v
		var id: String = f["id"]
		var segs := _carve_segments(f, profiles[id], carve_on, sampler)
		segs_by_feature[id] = segs
		var fp := _footprint(segs)
		footprints[id] = fp
		var changed := force_all or int(prev_sigs.get(id, 0)) != int(sigs[id])
		if changed:
			for k in fp:
				dirty[k] = true
			for k in prev_fp.get(id, []):
				dirty[k] = true
	# Beds: each is one more entry in the signatures and footprints.
	var beds: Array = job.get("beds", [])
	var bed_half := sampler.detail_half() - PATCH_MARGIN_M
	var live_beds: Array = []
	var roads: Array = job.get("roads", [])
	var gone: Array = []    # bridges that stand on their own
	if not (job.get("bridge_rule", {}) as Dictionary).is_empty() and not beds.is_empty():
		gone = SmallBridges.standing(roads, job["bridge_rule"])
		if not gone.is_empty():
			roads = roads.filter(func(r: Variant) -> bool: return not gone.has(r))
	if carve_on and bed_half > 0.0:
		for a_v in beds:
			var area: Dictionary = a_v
			var keys := _rect_keys(_bed_rect(area, bed_half))
			if keys.is_empty():
				continue
			var bid := bed_id(area)
			if footprints.has(bid):
				continue
			sigs[bid] = bed_signature(area, bed_half)
			var over := SmallBridges.sig_over(gone, area["rect"])
			if over != 0:
				sigs[bid] = hash([sigs[bid], over])
			shape_sigs[bid] = sigs[bid]
			footprints[bid] = keys
			live_beds.append(area)
			if force_all or int(prev_sigs.get(bid, 0)) != int(sigs[bid]):
				for k in keys:
					dirty[k] = true
				for k in prev_fp.get(bid, []):
					dirty[k] = true
	if bool(job.get("beds_hold", false)):
		# Keep what the last run carved, except where a stream's change re-carves
		# a tile under a bed: that bed is done again next time.
		for id in prev_sigs.keys():
			if not str(id).begins_with("area:"):
				continue
			var held := true
			for k in prev_fp.get(id, []):
				if dirty.has(k):
					held = false
					break
			footprints[id] = prev_fp.get(id, [])
			if held:
				sigs[id] = prev_sigs[id]
				shape_sigs[id] = prev_sigs[id]
	# Features that vanished: their old footprint must be cleared.
	for id in prev_fp.keys():
		if not footprints.has(id):
			for k in prev_fp[id]:
				dirty[k] = true

	# --- 3. Rasterise every segment that touches a dirty tile -------------
	var e := TILE_CELLS + 1
	# Vector2i -> Array (REFERENCE type on purpose: a PackedFloat32Array held in
	# a Dictionary is copy-on-write, so every per-sample write would copy the
	# whole 4225-float tile) of the min target per sample (INF = none).
	var target := {}
	for id in segs_by_feature.keys():
		for seg_v in segs_by_feature[id]:
			var seg: Dictionary = seg_v
			var rect: Rect2 = seg["rect"]
			if not _rect_touches_keys(rect, dirty):
				continue
			_rasterise_segment(seg, dirty, target, e)
	var bed_out := {}
	var bed_keep := {}
	if not dirty.is_empty() and not live_beds.is_empty():
		var roads_pre := _roads_in_patch(roads, bed_half)
		for area_v in live_beds:
			_rasterise_bed(area_v, bed_half, sampler, dirty, bed_out, e, roads_pre, bed_keep)
	var tiles := {}
	var tile_keys := target.duplicate()
	for k in bed_out.keys():
		tile_keys[k] = true
	for k in tile_keys.keys():
		var arr: Array = target.get(k, [])
		var barr: Array = bed_out.get(k, [])
		var karr: Array = bed_keep.get(k, [])
		var out := PackedFloat32Array()
		out.resize(e * e)
		var any := false
		var gi0: int = k.x * TILE_CELLS
		var gj0: int = k.y * TILE_CELLS
		for lj in e:
			for li in e:
				var idx := lj * e + li
				var d := 0.0
				var has := false
				if not arr.is_empty():
					var t: float = arr[idx]
					if t != INF:
						var x := float(gi0 + li) * CELL_M
						var z := float(gj0 + lj) * CELL_M
						d = soft_cut(t - sampler.base_at(x, z))
						has = d < -1e-3
						if not has:
							d = 0.0
				if not barr.is_empty():
					var bd: float = barr[idx]
					if not is_nan(bd):
						# A stream's channel through a bed: the lower ground wins,
						# except under a bridge, whose deck stays.
						var low := minf(d, bd) if has else bd
						if not karr.is_empty() and not is_nan(float(karr[idx])):
							low = lerpf(bd, low, float(karr[idx]))
						d = low
						has = absf(d) > 1e-3
				if has:
					out[idx] = d
					any = true
		if any:
			tiles[k] = out
	return {"profiles": profiles, "sigs": sigs, "shape_sigs": shape_sigs,
		"footprints": footprints, "tiles": tiles, "touched": dirty.keys(), "links": links}


## The carved segments of one feature: consecutive profile stations whose arc
## midpoint lies on a SURFACE span, inside the patch. Each carries the trapezoid
## parameters and its reach (how far the banks run before meeting the ground).
static func _carve_segments(f: Dictionary, prof: Dictionary, carve_on: bool,
		sampler: WaterGroundSampler) -> Array:
	var out: Array = []
	if not carve_on or not bool(f.get("carve", true)):
		return out
	var pts: PackedVector2Array = prof["points"]
	var s: PackedFloat32Array = prof["s"]
	var bed: PackedFloat32Array = prof["bed"]
	var ground: PackedFloat32Array = prof["ground"]
	var varc: PackedFloat32Array = prof["varc"]
	var sec: Dictionary = f["section"]
	var hb := maxf(float(sec.get("bed_w", 2.0)) * 0.5, 0.2)
	var z := maxf(float(sec.get("bank_slope", 1.5)), 0.05)
	var half := sampler.detail_half() - PATCH_MARGIN_M
	if half <= 0.0:
		return out
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		if maxf(maxf(absf(a.x), absf(a.y)), maxf(absf(b.x), absf(b.y))) > half:
			continue
		var mid_s := 0.5 * (s[i] + s[i + 1])
		if StreamNetwork.mode_at(f, mid_s, varc) != "surface":
			continue
		var cut := maxf(ground[i] - bed[i], ground[i + 1] - bed[i + 1])
		var reach := hb + z * (maxf(cut, 0.0) + 0.5) + CELL_M
		var rect := Rect2(a, Vector2.ZERO).expand(b).grow(reach)
		out.append({"a": a, "b": b, "ya": bed[i], "yb": bed[i + 1], "hb": hb,
			"z": z, "reach": reach, "rect": rect, "i": i})
	# Link consecutive segments so a joint is swept ONCE: a round end-cap that
	# reaches back over the neighbouring segment carries the wrong bed (on a
	# 20 % reach the next station is 0.4 m lower, and its cap dug a terrace
	# into every upstream station). Caps survive only in the outer-bend wedge.
	for k in out.size():
		var sk: Dictionary = out[k]
		if k > 0 and int((out[k - 1] as Dictionary)["i"]) == int(sk["i"]) - 1:
			sk["prev_a"] = (out[k - 1] as Dictionary)["a"]
		if k + 1 < out.size() and int((out[k + 1] as Dictionary)["i"]) == int(sk["i"]) + 1:
			sk["next_b"] = (out[k + 1] as Dictionary)["b"]
	return out


static func _footprint(segs: Array) -> Array:
	var keys := {}
	var span := CELL_M * float(TILE_CELLS)
	for seg_v in segs:
		var r: Rect2 = (seg_v as Dictionary)["rect"]
		var tx0 := floori(r.position.x / span)
		var tz0 := floori(r.position.y / span)
		var tx1 := floori(r.end.x / span)
		var tz1 := floori(r.end.y / span)
		for tz in range(tz0, tz1 + 1):
			for tx in range(tx0, tx1 + 1):
				keys[Vector2i(tx, tz)] = true
	return keys.keys()


static func _rect_touches_keys(r: Rect2, keys: Dictionary) -> bool:
	var span := CELL_M * float(TILE_CELLS)
	var tx0 := floori(r.position.x / span)
	var tz0 := floori(r.position.y / span)
	var tx1 := floori(r.end.x / span)
	var tz1 := floori(r.end.y / span)
	for tz in range(tz0, tz1 + 1):
		for tx in range(tx0, tx1 + 1):
			if keys.has(Vector2i(tx, tz)):
				return true
	return false


## Sweep one segment's trapezoid over the global sample grid inside its rect,
## writing the min target into every owning tile that is dirty.
static func _rasterise_segment(seg: Dictionary, dirty: Dictionary, target: Dictionary, e: int) -> void:
	var a: Vector2 = seg["a"]
	var b: Vector2 = seg["b"]
	var ya := float(seg["ya"])
	var yb := float(seg["yb"])
	var hb := float(seg["hb"])
	var z := float(seg["z"])
	var reach := float(seg["reach"])
	var rect: Rect2 = seg["rect"]
	var ab := b - a
	var l2 := ab.length_squared()
	var has_prev := seg.has("prev_a")
	var has_next := seg.has("next_b")
	var prev_a: Vector2 = seg.get("prev_a", a)
	var next_b: Vector2 = seg.get("next_b", b)
	var pa := a - prev_a
	var pa2 := pa.length_squared()
	var nb := next_b - b
	var nb2 := nb.length_squared()
	var gi0 := floori(rect.position.x / CELL_M)
	var gj0 := floori(rect.position.y / CELL_M)
	var gi1 := ceili(rect.end.x / CELL_M)
	var gj1 := ceili(rect.end.y / CELL_M)
	for gj in range(gj0, gj1 + 1):
		var pz := float(gj) * CELL_M
		for gi in range(gi0, gi1 + 1):
			var p := Vector2(float(gi) * CELL_M, pz)
			var traw := 0.0 if l2 < 1e-9 else (p - a).dot(ab) / l2
			# Behind the start / past the end: an interior joint's cap is kept
			# ONLY in the outer-bend wedge (past the previous segment's end, or
			# before the next one's start). Anywhere else upstream/downstream
			# segments own the point and carry the right bed.
			if traw < 0.0 and has_prev and pa2 > 1e-9:
				if (p - prev_a).dot(pa) / pa2 <= 1.0:
					continue
			elif traw > 1.0 and has_next and nb2 > 1e-9:
				if (p - b).dot(nb) / nb2 >= 0.0:
					continue
			var t := clampf(traw, 0.0, 1.0)
			var d := p.distance_to(a + ab * t)
			if d > reach:
				continue
			var y := lerpf(ya, yb, t) + section_offset(d, hb, z)
			_write_min(gi, gj, y, dirty, target, e)


## Write `y` as a candidate minimum at global sample (gi, gj) into every tile
## owning it (a sample on a tile edge belongs to two or four tiles — the
## TerrainEditTiles overlap convention), dirty tiles only.
static func _write_min(gi: int, gj: int, y: float, dirty: Dictionary, target: Dictionary, e: int) -> void:
	var tx := floori(float(gi) / float(TILE_CELLS))
	var tz := floori(float(gj) / float(TILE_CELLS))
	var li := gi - tx * TILE_CELLS
	var lj := gj - tz * TILE_CELLS
	_write_min_tile(Vector2i(tx, tz), li, lj, y, dirty, target, e)
	if li == 0:
		_write_min_tile(Vector2i(tx - 1, tz), TILE_CELLS, lj, y, dirty, target, e)
	if lj == 0:
		_write_min_tile(Vector2i(tx, tz - 1), li, TILE_CELLS, y, dirty, target, e)
	if li == 0 and lj == 0:
		_write_min_tile(Vector2i(tx - 1, tz - 1), TILE_CELLS, TILE_CELLS, y, dirty, target, e)


static func _write_min_tile(key: Vector2i, li: int, lj: int, y: float, dirty: Dictionary,
		target: Dictionary, e: int) -> void:
	if not dirty.has(key):
		return
	var arr: Array
	if target.has(key):
		arr = target[key]
	else:
		arr = []
		arr.resize(e * e)
		arr.fill(INF)
		target[key] = arr
	var idx := lj * e + li
	if y < float(arr[idx]):
		arr[idx] = y
