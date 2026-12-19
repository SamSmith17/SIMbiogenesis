class_name SiteHydroSurvey
extends RefCounted

## Reads the land round the site for the Site Report: how far it falls, which
## streams cross it and how far each drops on the way, and which ponds and
## lakes stand above it. It only reads (ground heights, the water network, the
## map's water bodies); SitePotential.hydro turns the answer into watts.
##
## Heights are world Y (the map's own frame): only differences are used.

const GRID_N := 41
const PROFILE_N := 56
const MAX_BODIES := 24
## Bodies are looked for this far out (m), or twice the site's radius.
const BODY_REACH_MIN_M := 1000.0
## A body counts as "at elevation" from this much head over the site's low point.
const BODY_MIN_HEAD_M := 1.0
const STREAM_MIN_LEN_M := 8.0


## {known, radius_m, area_m2, centre, centre_y, min_y, max_y, low, high,
##  relief_m, mean_slope_pct, profile (PackedVector2Array of [distance, y] from
##  the high point to the low), profile_from, profile_to, streams, bodies}
static func survey(loader: Node, centre: Vector2, radius_m: float) -> Dictionary:
	if loader == null or not loader.has_method("ground_height_at"):
		return {"known": false}
	var r := maxf(radius_m, 50.0)
	var gy := func(x: float, z: float) -> float: return float(loader.call("ground_height_at", x, z))
	var min_y := INF
	var max_y := -INF
	var low := centre
	var high := centre
	var slope_sum := 0.0
	var slope_n := 0
	var step := 2.0 * r / float(GRID_N - 1)
	var prev_row := PackedFloat32Array()
	for j in GRID_N:
		var row := PackedFloat32Array()
		row.resize(GRID_N)
		for i in GRID_N:
			var p := centre + Vector2(-r + float(i) * step, -r + float(j) * step)
			var y: float = gy.call(p.x, p.y)
			row[i] = y
			if p.distance_to(centre) > r or is_nan(y):
				row[i] = NAN
				continue
			if y < min_y:
				min_y = y
				low = p
			if y > max_y:
				max_y = y
				high = p
			if i > 0 and not is_nan(row[i - 1]):
				slope_sum += absf(y - row[i - 1]) / step
				slope_n += 1
			if j > 0 and not is_nan(prev_row[i]):
				slope_sum += absf(y - prev_row[i]) / step
				slope_n += 1
		prev_row = row
	if not is_finite(min_y) or not is_finite(max_y):
		return {"known": false}
	var prof := PackedVector2Array()
	var span := high.distance_to(low)
	for k in PROFILE_N:
		var t := float(k) / float(PROFILE_N - 1)
		var p2 := high.lerp(low, t)
		prof.append(Vector2(t * span, gy.call(p2.x, p2.y)))
	var out := {"known": true, "radius_m": r, "area_m2": PI * r * r, "centre": centre,
		"centre_y": gy.call(centre.x, centre.y), "min_y": min_y, "max_y": max_y, "low": low, "high": high,
		"relief_m": max_y - min_y, "mean_slope_pct": (slope_sum / float(slope_n) * 100.0) if slope_n > 0 else 0.0,
		"profile": prof, "profile_from": high, "profile_to": low,
		"streams": _streams(loader, centre, r, gy), "bodies": _bodies(loader, centre, r, min_y, gy)}
	return out


static func _streams(loader: Node, centre: Vector2, r: float, gy: Callable) -> Array:
	var out: Array = []
	if not loader.has_method("water_network"):
		return out
	var wn: Object = loader.call("water_network")
	if wn == null or not wn.has_method("features"):
		return out
	var areas: Dictionary = wn.get("station_area") if wn.get("station_area") is Dictionary else {}
	for f_v in wn.call("features"):
		var f: Dictionary = f_v
		var fid := str(f.get("id", ""))
		var prof: Dictionary = wn.call("profile", fid) if wn.has_method("profile") else {}
		var pts: PackedVector2Array = prof.get("points", f.get("points", PackedVector2Array()))
		var bed: PackedFloat32Array = prof.get("bed", PackedFloat32Array())
		var s: PackedFloat32Array = prof.get("s", PackedFloat32Array())
		var area_arr: Variant = areas.get(fid, null)
		var inside := PackedVector3Array()
		var hi := -INF
		var lo := INF
		var catch_m2 := 0.0
		var length := 0.0
		var last := -1
		for i in pts.size():
			if pts[i].distance_to(centre) > r:
				continue
			var y: float = bed[i] if bed.size() == pts.size() else float(gy.call(pts[i].x, pts[i].y))
			hi = maxf(hi, y)
			lo = minf(lo, y)
			inside.append(Vector3(pts[i].x, float(gy.call(pts[i].x, pts[i].y)), pts[i].y))
			if last >= 0 and i == last + 1:
				length += (s[i] - s[last]) if s.size() == pts.size() else pts[i].distance_to(pts[last])
			last = i
			if area_arr is PackedFloat32Array and i < (area_arr as PackedFloat32Array).size():
				catch_m2 = maxf(catch_m2, (area_arr as PackedFloat32Array)[i])
		if inside.size() < 2 or length < STREAM_MIN_LEN_M:
			continue
		var name := str(f.get("name", ""))
		if name.is_empty():
			name = str(f.get("kind", "stream")).capitalize()
		if name.is_empty() or name == "Stream":
			name = "Stream %d" % (out.size() + 1)
		out.append({"id": fid, "name": name, "base_lps": float(f.get("base_lps", 0.0)),
			"catchment_m2": catch_m2, "drop_m": maxf(hi - lo, 0.0), "length_m": length, "pts": inside})
	return out


static func _bodies(loader: Node, centre: Vector2, r: float, site_low_y: float, gy: Callable) -> Array:
	var out: Array = []
	var data: Variant = loader.get("_water_data")
	if not (data is Array):
		return out
	var reach := maxf(r * 2.0, BODY_REACH_MIN_M)
	var cands: Array = []
	for rec_v in (data as Array):
		if not (rec_v is Dictionary):
			continue
		var rec: Dictionary = rec_v
		if str(rec.get("kind", "water")) in WaterBuilder.FLOWING_KINDS:
			continue
		var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
		if poly.size() < 3:
			continue
		var c := Vector2.ZERO
		for p in poly:
			c += p
		c /= float(poly.size())
		var d := c.distance_to(centre)
		if d > reach:
			continue
		cands.append([d, rec, c, poly])
	cands.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var seen := {}
	for cand in cands:
		if out.size() >= MAX_BODIES:
			break
		var rec2: Dictionary = cand[1]
		var c2: Vector2 = cand[2]
		var key := Vector2i(roundi(c2.x), roundi(c2.y))
		if seen.has(key):
			continue
		seen[key] = true
		var poly2: PackedVector2Array = cand[3]
		var area := absf(_poly_area(poly2))
		var level := TerrainBuilder.variant_to_float(rec2.get("level_m", NAN), NAN)
		if is_nan(level):
			level = float(gy.call(c2.x, c2.y))
		var head := level - site_low_y
		if head < BODY_MIN_HEAD_M:
			continue
		var vol := float(rec2.get("stock_l", 0.0))
		var measured := vol > 0.0
		if not measured:
			var depth := float(loader.call("_pond_mean_depth_m", area)) if loader.has_method("_pond_mean_depth_m") else 1.0
			vol = area * depth * 1000.0
		out.append({"label": str(rec2.get("label", str(rec2.get("kind", "water")).capitalize())),
			"area_m2": area, "level_y": level, "head_m": head, "head_centre_m": level - float(gy.call(centre.x, centre.y)),
			"volume_l": vol, "volume_estimated": not measured, "dist_m": float(cand[0]), "pos": c2,
			"pts": poly2, "user": bool(rec2.get("user", false))})
	return out


static func _poly_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return a * 0.5
