class_name OsmWaterClean
extends RefCounted

## Pure clean-up of OSM water areas, in three places:
##   1. cache read: drop polygons that are copies of another (an old parser bug
##      saved thousands of them), and islands that came back as water with the
##      lake's own tags (`drop_copies_raw`, `drop_inner_same_tags`);
##   2. the draw list: union bodies of one kind that overlap, then rank by size
##      and nearness before the body cap (`draw_list`);
##   3. the stream strip: which of its stations lie inside a drawn area
##      (`mask_inside_areas`).
## Waterway lines (anything with a centreline) are never dropped or merged.
## Nothing here changes identity: ponds bind by the centroid of their polygon,
## so only the list handed to the builder is ever merged, never the live data.

## Smallest overlap (m²) worth merging two bodies for.
const MERGE_MIN_OVERLAP_M2 := 10.0
## A body this covered by another is "inside" it, not overlapping.
const CONTAINED_SHARE := 0.98
## Still bodies merge only when their banks sit at levels this close (m).
const MERGE_LEVEL_TOL_M := 0.5
## Too many bodies to test every pair: leave them as they are.
const MERGE_MAX_BODIES := 1500
## Distance (m) at which a body's rank has halved twice over (see _score).
const NEAR_SCALE_M := 400.0
## Containment tests compare against at most this many bigger bodies.
const MAX_CONTAINERS := 1500
## Copy keys round to centimetres.
const KEY_ROUND := 100.0
## Stations a stream's strip runs on into a river area.
const RIVER_RUN_ON := 3
const KEY_OFFSET := 1 << 30


# ---------------------------------------------------------------------------
# Cache read
# ---------------------------------------------------------------------------

## True for a raw cache item that is a waterway line (drawn by the stream
## network): it carries a centreline, or derives one from its tags.
static func is_line_raw(d: Dictionary) -> bool:
	if d.has("centerline"):
		return true
	var tags: Variant = d.get("tags", {})
	return tags is Dictionary and OsmWaterParser.is_waterway_line_tags(tags as Dictionary)


## Raw cache items (points as [x, y] pairs) without the copies. The first of a
## set of copies keeps its place. A copy is the same corners (in any order or
## direction, to a centimetre), the same kind and the same tags.
static func drop_copies_raw(items: Array) -> Array:
	var seen := {}
	var out: Array = []
	for it in items:
		if not (it is Dictionary):
			out.append(it)
			continue
		var d: Dictionary = it
		var pts: Variant = d.get("points", [])
		if is_line_raw(d) or not (pts is Array) or (pts as Array).size() < 3:
			out.append(it)
			continue
		var key := _group_key(str(d.get("kind", "")), d.get("tags", {})) + "|" + _raw_points_key(pts as Array)
		if seen.has(key):
			continue
		seen[key] = true
		out.append(it)
	return out


## The same for parsed items (points as PackedVector2Array).
static func drop_copies(items: Array) -> Array:
	var seen := {}
	var out: Array = []
	for it in items:
		if not (it is Dictionary):
			out.append(it)
			continue
		var d: Dictionary = it
		var pts: PackedVector2Array = d.get("points", PackedVector2Array())
		if d.has("centerline") or pts.size() < 3 or _tags_say_line(d):
			out.append(it)
			continue
		var key := _group_key(str(d.get("kind", "")), d.get("tags", {})) + "|" + _points_key(pts)
		if seen.has(key):
			continue
		seen[key] = true
		out.append(it)
	return out


## Drops an area that lies wholly inside a larger area with the same kind and
## tags. The old parser returned a lake AND each of its islands as separate
## polygons with the lake's own tags; a pond on an island has tags of its own
## and is kept. Only relation areas (tag type=multipolygon) can have been such
## an island, so a closed way inside another way is never dropped.
static func drop_inner_same_tags(items: Array) -> Array:
	var cands: Array = []
	for i in items.size():
		var it: Variant = items[i]
		if not (it is Dictionary):
			continue
		var d: Dictionary = it
		var pts: PackedVector2Array = d.get("points", PackedVector2Array())
		if d.has("centerline") or pts.size() < 3 or _tags_say_line(d) or _is_pinned(d):
			continue
		var tg: Variant = d.get("tags", {})
		if not (tg is Dictionary) or str((tg as Dictionary).get("type", "")) != "multipolygon":
			continue
		cands.append({"i": i, "pts": pts, "rect": _rect_of(pts), "area": _area(pts),
			"group": _group_key(str(d.get("kind", "")), d.get("tags", {}))})
	if cands.size() < 2:
		return items
	cands.sort_custom(func(a, b) -> bool:
		return float(a["area"]) > float(b["area"]) or (float(a["area"]) == float(b["area"]) and int(a["i"]) < int(b["i"])))
	var kept: Dictionary = {}
	var dropped: Dictionary = {}
	for c_v in cands:
		var c: Dictionary = c_v
		var g: Array = kept.get(c["group"], [])
		var inner := false
		for j in mini(g.size(), MAX_CONTAINERS):
			var b: Dictionary = g[j]
			if not (b["rect"] as Rect2).encloses(c["rect"]):
				continue
			if _all_inside(c["pts"], b["pts"]):
				inner = true
				break
		if inner:
			dropped[int(c["i"])] = true
		else:
			g.append(c)
			kept[c["group"]] = g
	if dropped.is_empty():
		return items
	var out: Array = []
	for i in items.size():
		if not dropped.has(i):
			out.append(items[i])
	return out


## What a freshly read payload's water goes through (after the raw copies are
## gone): islands first, then any copies left in parsed form.
static func clean_parsed(items: Array) -> Array:
	return drop_inner_same_tags(drop_copies(items))


# ---------------------------------------------------------------------------
# The draw list
# ---------------------------------------------------------------------------

## What WaterBuilder draws, in file order: bodies that really overlap are
## merged into one, then, if there are more than `max_bodies`, the ones that
## matter most stay. Bodies the simulation drives (a level of their own, a
## player pond, a pond on the graph) and waterway ribbons are never merged and
## always stay. Others rank by area / (1 + (d / 400 m)²), d = how far the
## nearest part of the outline is from `focus` (0 inside): a big river past the
## site and a small pond beside it both outrank a faraway puddle.
## `level_fn` (optional): Callable(points) -> the level a still body would sit
## at; two still bodies merge only when theirs agree within 0.5 m.
static func draw_list(items: Array, focus: Vector2, max_bodies: int,
		level_fn: Callable = Callable()) -> Array:
	var bodies: Array = []
	for idx in items.size():
		var it: Variant = items[idx]
		if not (it is Dictionary):
			continue
		var d: Dictionary = it
		var pts := _open_ring(d.get("points", PackedVector2Array()))
		if pts.size() < 3 or _area(pts) < WaterBuilder.MIN_AREA_M2:
			continue
		if bool(d.get("covered", false)) or bool(d.get("culvert", false)):
			continue
		var kind := str(d.get("kind", "water"))
		var is_line := d.has("centerline")
		bodies.append({"idx": idx, "item": d, "pts": pts, "rect": _rect_of(pts),
			"area": _area(pts), "pinned": _is_pinned(d),
			"flowing": kind in WaterBuilder.FLOWING_KINDS, "line": is_line, "merged": false})
	bodies = _merge_overlapping(bodies, level_fn)
	if bodies.size() > max_bodies:
		bodies = _rank(bodies, focus, max_bodies)
	bodies.sort_custom(func(a, b) -> bool: return int(a["idx"]) < int(b["idx"]))
	var out: Array = []
	for b_v in bodies:
		var b: Dictionary = b_v
		if bool(b["merged"]):
			var m: Dictionary = (b["item"] as Dictionary).duplicate()
			m["points"] = b["pts"]
			out.append(m)
		else:
			out.append(b["item"])
	return out


## Pinned = a body the world drives or the player owns.
static func _is_pinned(d: Dictionary) -> bool:
	if bool(d.get("user", false)):
		return true
	if not is_nan(TerrainBuilder.variant_to_float(d.get("level_m", NAN), NAN)):
		return true
	return not str(d.get("tag", "")).is_empty()


static func _merge_overlapping(bodies: Array, level_fn: Callable) -> Array:
	var mergeable := 0
	for b_v in bodies:
		var b: Dictionary = b_v
		if not bool(b["pinned"]) and not bool(b["line"]):
			mergeable += 1
	if mergeable < 2 or mergeable > MERGE_MAX_BODIES:
		return bodies
	var order: Array = bodies.duplicate()
	order.sort_custom(func(a, b) -> bool:
		return float(a["area"]) > float(b["area"]) or (float(a["area"]) == float(b["area"]) and int(a["idx"]) < int(b["idx"])))
	var kept: Array = []
	for c_v in order:
		var c: Dictionary = c_v
		if bool(c["pinned"]) or bool(c["line"]):
			kept.append(c)
			continue
		var absorbed := false
		for b_v in kept:
			var b: Dictionary = b_v
			if bool(b["pinned"]) or bool(b["line"]) or bool(b["flowing"]) != bool(c["flowing"]):
				continue
			if not (b["rect"] as Rect2).intersects(c["rect"]):
				continue
			var merged := _try_merge(b, c, level_fn)
			if merged.is_empty():
				continue
			b["pts"] = merged
			b["rect"] = _rect_of(merged)
			b["area"] = _area(merged)
			b["idx"] = mini(int(b["idx"]), int(c["idx"]))
			b["merged"] = true
			absorbed = true
			break
		if not absorbed:
			kept.append(c)
	return kept


## The union of body `b` and the smaller `c`, or an empty ring when they
## should stay apart: barely touching, still bodies at different levels, or a
## union that is not one outer ring. A `c` inside `b` at its level is simply
## `b` (drawn twice, the two surfaces would fight).
static func _try_merge(b: Dictionary, c: Dictionary, level_fn: Callable) -> PackedVector2Array:
	var overlap := 0.0
	for p in Geometry2D.intersect_polygons(b["pts"], c["pts"]):
		overlap += _area(p)
	if overlap < MERGE_MIN_OVERLAP_M2:
		return PackedVector2Array()
	var contained := overlap >= CONTAINED_SHARE * float(c["area"])
	# Inside a still body, only a known equal level says it is the same water
	# (a pond on an island is not).
	if contained and not bool(c["flowing"]) and not level_fn.is_valid():
		return PackedVector2Array()
	if not bool(c["flowing"]) and level_fn.is_valid():
		if not b.has("level"):
			b["level"] = float(level_fn.call(b["pts"]))
		if not c.has("level"):
			c["level"] = float(level_fn.call(c["pts"]))
		if absf(float(b["level"]) - float(c["level"])) > MERGE_LEVEL_TOL_M:
			return PackedVector2Array()
	if contained:
		return b["pts"]
	var u := Geometry2D.merge_polygons(b["pts"], c["pts"])
	if u.size() != 1:
		return PackedVector2Array()
	var ring: PackedVector2Array = u[0]
	if ring.size() < 3 or _area(ring) < float(b["area"]):
		return PackedVector2Array()
	return ring


## The `keep` bodies that matter most: every pinned body, then the best scores.
static func _rank(bodies: Array, focus: Vector2, keep: int) -> Array:
	var pinned: Array = []
	var rest: Array = []
	for b_v in bodies:
		var b: Dictionary = b_v
		if bool(b["pinned"]):
			pinned.append(b)
		else:
			b["score"] = _score(b, focus)
			rest.append(b)
	var room := maxi(keep - pinned.size(), 0)
	rest.sort_custom(func(a, b) -> bool:
		return float(a["score"]) > float(b["score"]) or (float(a["score"]) == float(b["score"]) and int(a["idx"]) < int(b["idx"])))
	var out: Array = pinned
	for i in mini(room, rest.size()):
		out.append(rest[i])
	return out


static func _score(b: Dictionary, focus: Vector2) -> float:
	var d := distance_to_ring(b["pts"], focus)
	var k := d / NEAR_SCALE_M
	return float(b["area"]) / (1.0 + k * k)


## Metres from `p` to the nearest part of a ring's outline; 0 when inside it.
static func distance_to_ring(ring: PackedVector2Array, p: Vector2) -> float:
	var n := ring.size()
	if n < 2:
		return INF
	var rect := _rect_of(ring)
	if rect.has_point(p) and n >= 3 and Geometry2D.is_point_in_polygon(p, ring):
		return 0.0
	var best := INF
	for i in n:
		var a := ring[i]
		var b := ring[(i + 1) % n]
		var cp := Geometry2D.get_closest_point_to_segment(p, a, b)
		best = minf(best, p.distance_to(cp))
	return best


# ---------------------------------------------------------------------------
# The stream strip
# ---------------------------------------------------------------------------

## Area records for the strip mask: {points, rect, ys, grid}. `ys` is one height
## for a level body (a lake). A river is a grid sheet: `grid` = {ox, oz, cell,
## nx, nz, ys (nx * nz heights, NAN outside the water), sig}. Neither = unknown
## (the area counts as drawn everywhere inside).
static func area_record(points: PackedVector2Array,
		ys: PackedFloat32Array = PackedFloat32Array(), grid: Dictionary = {}) -> Dictionary:
	var ring := _open_ring(points)
	return {"points": ring, "rect": _rect_of(ring), "ys": ys, "grid": grid}


## Height of an area's drawn surface at `p`; INF when it is not known.
static func surface_y(a: Dictionary, p: Vector2) -> float:
	var grid: Dictionary = a.get("grid", {})
	if not grid.is_empty():
		return _grid_y(grid, p)
	var ys: PackedFloat32Array = a.get("ys", PackedFloat32Array())
	if ys.size() == 1:
		return ys[0]
	return INF


## Bilinear height of a grid surface at `p` over the nodes that have water
## (the others are NAN); INF when none of the four has.
static func _grid_y(grid: Dictionary, p: Vector2) -> float:
	var cell := float(grid["cell"])
	var nx := int(grid["nx"])
	var nz := int(grid["nz"])
	var fx := (p.x - float(grid["ox"])) / cell
	var fz := (p.y - float(grid["oz"])) / cell
	var i0 := floori(fx)
	var j0 := floori(fz)
	if i0 < 0 or j0 < 0 or i0 + 1 >= nx or j0 + 1 >= nz:
		return INF
	var tx := fx - float(i0)
	var tz := fz - float(j0)
	var ys: PackedFloat32Array = grid["ys"]
	var base := j0 * nx + i0
	var sum := 0.0
	var wsum := 0.0
	for k in 4:
		var w := (tx if (k & 1) == 1 else 1.0 - tx) * (tz if (k & 2) == 2 else 1.0 - tz)
		var v := ys[base + (k & 1) + (k >> 1) * nx]
		if is_nan(v) or w <= 0.0:
			continue
		sum += v * w
		wsum += w
	if wsum < 1e-6:
		return INF
	return sum / wsum


## A cheap signature of a list of area records (count, corners and sizes).
static func areas_signature(areas: Array) -> int:
	var parts := PackedFloat32Array()
	for a_v in areas:
		var a: Dictionary = a_v
		var r: Rect2 = a["rect"]
		parts.append(r.position.x)
		parts.append(r.position.y)
		parts.append(r.size.x)
		parts.append(r.size.y)
		parts.append(float((a["points"] as PackedVector2Array).size()))
		var grid: Dictionary = a.get("grid", {})
		if grid.is_empty():
			parts.append(float(hash(a.get("ys", PackedFloat32Array())) % 1000003))
		else:
			parts.append(float(int(grid.get("sig", 0)) % 1000003))
	return hash([areas.size(), parts])


## `mask` (1 = draw this station) with the stations deep inside a drawn area
## taken out. A station goes only when it and its neighbours lie inside, so the
## strip runs one station into a lake and RIVER_RUN_ON into a river (whose
## surface comes down to the stream there) and never leaves a gap at the bank.
## `ground` (optional, (x, z) -> height): where the area's surface is under the
## ground there is no water to see, so the strip stays.
static func mask_inside_areas(mask: PackedByteArray, pts: PackedVector2Array,
		areas: Array, ground: Callable = Callable()) -> PackedByteArray:
	var n := mini(mask.size(), pts.size())
	if n == 0 or areas.is_empty():
		return mask
	var fbox := _rect_of(pts)
	var near: Array = []
	for a_v in areas:
		var a: Dictionary = a_v
		if (a["rect"] as Rect2).intersects(fbox):
			near.append(a)
	if near.is_empty():
		return mask
	var inside := PackedByteArray()
	inside.resize(n)
	var any := false
	for i in n:
		var p := pts[i]
		for a_v in near:
			var a: Dictionary = a_v
			if (a["rect"] as Rect2).has_point(p) and Geometry2D.is_point_in_polygon(p, a["points"]):
				inside[i] = 1
				if ground.is_valid():
					var over := surface_y(a, p) - float(ground.call(p.x, p.y))
					if over < 0.0:
						inside[i] = 0
						continue
					if not (a.get("grid", {}) as Dictionary).is_empty():
						inside[i] = 2
				any = true
				break
	if not any:
		return mask
	var out := mask.duplicate()
	for i in n:
		if inside[i] == 0:
			continue
		var run := RIVER_RUN_ON if inside[i] == 2 else 1
		var deep := true
		for k in range(maxi(i - run, 0), mini(i + run, n - 1) + 1):
			if inside[k] == 0:
				deep = false
				break
		if deep:
			out[i] = 0
	return out


# ---------------------------------------------------------------------------
# Geometry and keys
# ---------------------------------------------------------------------------

static func _tags_say_line(d: Dictionary) -> bool:
	var tags: Variant = d.get("tags", {})
	return tags is Dictionary and OsmWaterParser.is_waterway_line_tags(tags as Dictionary)


static func _group_key(kind: String, tags: Variant) -> String:
	return kind + "|" + (JSON.stringify(tags, "", true) if tags is Dictionary else str(tags))


## Corner set as a string, the same for any start vertex and either direction.
static func _points_key(pts: PackedVector2Array) -> String:
	var n := pts.size()
	if n > 1 and pts[0].distance_squared_to(pts[n - 1]) < 1e-4:
		n -= 1
	var ks := PackedInt64Array()
	ks.resize(n)
	for i in n:
		ks[i] = _corner_key(pts[i].x, pts[i].y)
	ks.sort()
	return ks.to_byte_array().hex_encode()


static func _raw_points_key(pts: Array) -> String:
	var xs := PackedFloat64Array()
	var ys := PackedFloat64Array()
	for pair in pts:
		if pair is Array and (pair as Array).size() >= 2:
			xs.append(float(pair[0]))
			ys.append(float(pair[1]))
	var n := xs.size()
	if n > 1 and (xs[0] - xs[n - 1]) * (xs[0] - xs[n - 1]) + (ys[0] - ys[n - 1]) * (ys[0] - ys[n - 1]) < 1e-4:
		n -= 1
	var ks := PackedInt64Array()
	ks.resize(n)
	for i in n:
		ks[i] = _corner_key(xs[i], ys[i])
	ks.sort()
	return ks.to_byte_array().hex_encode()


static func _corner_key(x: float, y: float) -> int:
	return ((roundi(x * KEY_ROUND) + KEY_OFFSET) << 32) | (roundi(y * KEY_ROUND) + KEY_OFFSET)


static func _open_ring(points: Variant) -> PackedVector2Array:
	var pts: PackedVector2Array = points if points is PackedVector2Array else PackedVector2Array()
	var n := pts.size()
	if n >= 3 and pts[0].distance_squared_to(pts[n - 1]) < 0.01:
		return pts.slice(0, n - 1)
	return pts


static func _rect_of(pts: PackedVector2Array) -> Rect2:
	if pts.is_empty():
		return Rect2()
	var lo := pts[0]
	var hi := pts[0]
	for p in pts:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	return Rect2(lo, hi - lo)


static func _area(pts: PackedVector2Array) -> float:
	var n := pts.size()
	if n < 3:
		return 0.0
	var a := 0.0
	for i in n:
		var j := (i + 1) % n
		a += pts[i].x * pts[j].y - pts[j].x * pts[i].y
	return absf(a) * 0.5


static func _all_inside(pts: PackedVector2Array, ring: PackedVector2Array) -> bool:
	for p in pts:
		if not Geometry2D.is_point_in_polygon(p, ring):
			return false
	return true
