class_name SolarAccessResult
extends RefCounted

## What a finished sun and shade study found (pure): the light on every point,
## its colours, the best places for something of a given size, and the files.
##
## Arrays are n x n, row 0 = north, column 0 = west, heights in world metres.

const LAYERS := ["energy", "hours", "access"]
const NO_DATA := -1.0
## Points a side when looking for places and totals (the map itself is kept whole).
const SEARCH_N := 512
## Over this much height above the ground a point is on something.
const ON_TOP_M := 1.0

const RAMPS := {
	# Cold to hot: shade blue, sun yellow to red.
	"heat": [[0.0, Color(0.10, 0.16, 0.55)], [0.25, Color(0.12, 0.48, 0.85)], [0.45, Color(0.20, 0.75, 0.62)],
		[0.62, Color(0.66, 0.84, 0.28)], [0.78, Color(0.98, 0.83, 0.18)], [0.90, Color(0.97, 0.52, 0.12)],
		[1.0, Color(0.85, 0.14, 0.10)]],
	# Dark to light in one direction, for colour-blind eyes (after Cividis).
	"cividis": [[0.0, Color(0.0, 0.13, 0.30)], [0.25, Color(0.25, 0.30, 0.42)], [0.5, Color(0.49, 0.49, 0.47)],
		[0.75, Color(0.74, 0.69, 0.42)], [1.0, Color(1.0, 0.92, 0.27)]],
}

var n := 0
var cell := 1.0
var centre := Vector3.ZERO      ## middle of the area, at the height measured from
var opts: Dictionary = {}
var plan: Dictionary = {}       ## SolarAccessPlan's, without the samples
var data := PackedFloat32Array()   ## 4 a point: energy (< 0 = nothing), access, hours, height over centre.y
var ground := PackedFloat32Array() ## bare ground, ground_n x ground_n, world metres
var blocked := PackedByteArray()   ## 1 = water or a road, same grid
var ground_n := 0
var stats: Dictionary = {}
var receiver := Vector3.ZERO


func _index(x: float, z: float) -> int:
	var c := int(floorf((x - centre.x) / cell + float(n) * 0.5))
	var r := int(floorf((z - centre.z) / cell + float(n) * 0.5))
	return -1 if c < 0 or r < 0 or c >= n or r >= n else r * n + c


func point_xz(i: int) -> Vector2:
	return Vector2(centre.x + (float(i % n) + 0.5 - float(n) * 0.5) * cell,
		centre.z + (float(i / n) + 0.5 - float(n) * 0.5) * cell)


## {energy, access, hours, y, over_m} at a place, {} outside the area.
func sample_at(x: float, z: float) -> Dictionary:
	var i := _index(x, z)
	if i < 0 or data.size() < (i + 1) * 4 or data[i * 4] < 0.0:
		return {}
	var y := data[i * 4 + 3] + centre.y
	return {"energy": data[i * 4], "access": data[i * 4 + 1], "hours": data[i * 4 + 2], "y": y,
		"over_m": y - ground_at(x, z)}


func ground_at(x: float, z: float) -> float:
	if ground_n < 2 or ground.size() < ground_n * ground_n:
		return centre.y
	# Between the measured points: on a wide area they are metres apart, and the
	# nearest one alone called a steep slope "on top of something".
	var s := float(n) * cell / float(ground_n)
	var u := clampf((x - centre.x) / s + float(ground_n) * 0.5 - 0.5, 0.0, float(ground_n - 1))
	var v := clampf((z - centre.z) / s + float(ground_n) * 0.5 - 0.5, 0.0, float(ground_n - 1))
	var c := mini(int(u), ground_n - 2)
	var r := mini(int(v), ground_n - 2)
	var k := r * ground_n + c
	return lerpf(lerpf(ground[k], ground[k + 1], u - c), lerpf(ground[k + ground_n], ground[k + ground_n + 1], u - c), v - r)


func blocked_at(x: float, z: float) -> bool:
	var i := _ground_index(x, z)
	return i >= 0 and i < blocked.size() and blocked[i] != 0


func _ground_index(x: float, z: float) -> int:
	if ground_n <= 0:
		return -1
	var s := float(n) * cell / float(ground_n)
	var c := clampi(int((x - centre.x) / s + float(ground_n) * 0.5), 0, ground_n - 1)
	var r := clampi(int((z - centre.z) / s + float(ground_n) * 0.5), 0, ground_n - 1)
	return r * ground_n + c


## Where a ray from the eye first meets the measured surface, INF = nowhere.
func ray_hit(from: Vector3, dir: Vector3) -> Vector3:
	var half := float(n) * cell * 0.5
	var t := 0.0
	var far := from.distance_to(centre) + half * 3.0
	var step := maxf(cell * 0.5, 0.05)
	while t < far:
		var p := from + dir * t
		if absf(p.x - centre.x) < half and absf(p.z - centre.z) < half:
			var i := _index(p.x, p.z)
			if i >= 0 and data[i * 4] >= 0.0:
				var gap := p.y - (data[i * 4 + 3] + centre.y)
				if gap <= 0.0:
					return p if gap > -2.5 else Vector3.INF
				t += maxf(step, gap * 0.2)
				continue
		t += maxf(step, 0.25)
	return Vector3.INF


## The value at which the colours reach their hot end, and the unit's words.
func top_of(layer: String) -> float:
	match layer:
		"access":
			return 1.0
		"hours":
			return maxf(float(stats.get("hours_top", 1.0)), 0.1)
	return maxf(float(stats.get("energy_top", 1.0)), 0.01)


static func ramp_color(ramp: String, t: float) -> Color:
	var r: Array = RAMPS.get(ramp, RAMPS["heat"])
	t = clampf(t, 0.0, 1.0)
	for k in range(1, r.size()):
		if t <= float(r[k][0]):
			var a := float(r[k - 1][0])
			return (r[k - 1][1] as Color).lerp(r[k][1], (t - a) / (float(r[k][0]) - a))
	return r[r.size() - 1][1]


static func ramp_texture(ramp: String) -> ImageTexture:
	var im := Image.create_empty(256, 1, false, Image.FORMAT_RGB8)
	for i in 256:
		im.set_pixel(i, 0, ramp_color(ramp, float(i) / 255.0))
	return ImageTexture.create_from_image(im)


# --------------------------------------------------------------------------
# Totals and places (call on a worker: a few seconds on a fine map)
# --------------------------------------------------------------------------

func analyse() -> void:
	var total := n * n
	var st := maxi(1, ceili(float(n) / 1024.0))
	var e := PackedFloat32Array()
	var h := PackedFloat32Array()
	var valid := 0
	var sum := 0.0
	var acc := 0.0
	for r in range(0, n, st):
		for c in range(0, n, st):
			var i := (r * n + c) * 4
			var v := data[i]
			if v < 0.0:
				continue
			valid += 1
			sum += v
			acc += data[i + 1]
			e.append(v)
			h.append(data[i + 2])
	e.sort()
	h.sort()
	var open := float(plan.get("ghi_day", 0.0))
	stats = {"points": total, "valid": valid, "mean": sum / maxf(valid, 1.0), "access_mean": acc / maxf(valid, 1.0),
		"open_level": open, "p5": _pct(e, 0.05), "p95": _pct(e, 0.95),
		# The hot end is what open level ground gets, or better if something
		# here does better: a wood in full shade stays blue from end to end.
		"energy_top": maxf(open, _pct(e, 0.995)), "hours_top": maxf(float(plan.get("sunny_h_day", 0.0)), _pct(h, 0.995))}
	stats["sunny_share"] = _share_over(e, open * 0.8)
	stats["shaded_share"] = 1.0 - _share_over(e, open * 0.4)
	# Share of the area in each tenth of open ground's light, then what gets
	# more than open ground (a face tilted to the sun). 2 % of slack, or a flat
	# open field would split between the last two.
	var bands: Array = []
	var below := 0.0
	for k in 10:
		var under := 1.0 - _share_over(e, open * (float(k + 1) * 0.1 + (0.02 if k == 9 else 0.0)))
		bands.append(under - below)
		below = under
	bands.append(maxf(1.0 - below, 0.0) if not e.is_empty() else 0.0)
	stats["bands"] = bands


static func _pct(sorted_values: PackedFloat32Array, q: float) -> float:
	if sorted_values.is_empty():
		return 0.0
	return sorted_values[clampi(int(q * float(sorted_values.size())), 0, sorted_values.size() - 1)]


static func _share_over(sorted_values: PackedFloat32Array, v: float) -> float:
	if sorted_values.is_empty():
		return 0.0
	return 1.0 - float(sorted_values.bsearch(v)) / float(sorted_values.size())


## The sunniest places that hold a w x d metre thing lying flat on one
## surface. `where`: "any" | "ground" | "top" (roofs, decks and the like).
## -> [{x, z, y, energy, access, hours, on_top, over_m, slope_deg}] best first.
func best_places(w: float, d: float, where: String = "any", count: int = 5) -> Array:
	var st := maxi(1, ceili(float(n) / float(SEARCH_N)))
	var m := n / st
	var cs := cell * float(st)
	var pw := maxi(1, roundi(w / cs))
	var pd := maxi(1, roundi(d / cs))
	if pw >= m or pd >= m:
		return []
	# Running sums over the square, one row and column wider.
	var s := m + 1
	var se := PackedFloat64Array()
	var sb := PackedInt32Array()
	se.resize(s * s)
	sb.resize(s * s)
	# A step: a neighbour this much higher or lower is another surface.
	var jump := maxf(0.25, cs * 1.0)
	for r in m:
		var re := 0.0
		var rb := 0
		for c in m:
			var i := ((r * st) * n + c * st) * 4
			var v := data[i]
			var bad := v < 0.0
			if not bad:
				re += v
				if c + 1 < m and absf(data[i + 3] - data[i + st * 4 + 3]) > jump:
					bad = true
				elif r + 1 < m and absf(data[i + 3] - data[i + st * n * 4 + 3]) > jump:
					bad = true
			if bad:
				rb += 1
			var k := (r + 1) * s + c + 1
			se[k] = se[k - s] + re
			sb[k] = sb[k - s] + rb
	var cand := PackedVector2Array()
	var area := float(pw * pd)
	for r in m - pd:
		for c in m - pw:
			var a := r * s + c
			var b := a + pd * s
			if sb[b + pw] - sb[a + pw] - sb[b] + sb[a] != 0:
				continue
			cand.append(Vector2((se[b + pw] - se[a + pw] - se[b] + se[a]) / area, r * m + c))
	cand.sort()
	var out: Array = []
	var gap := maxf(maxf(w, d) * 1.5, 4.0 * cs)
	for k in range(cand.size() - 1, -1, -1):
		var id := int(cand[k].y)
		var ci := (id / m + pd / 2) * st * n + (id % m + pw / 2) * st
		var p := point_xz(ci)
		var near := false
		for o in out:
			if Vector2(o["x"], o["z"]).distance_to(p) < gap:
				near = true
				break
		if near:
			continue
		var y := data[ci * 4 + 3] + centre.y
		var over := y - ground_at(p.x, p.y)
		var top := over > ON_TOP_M
		if (where == "ground" and top) or (where == "top" and not top):
			continue
		if not top and blocked_at(p.x, p.y):
			continue
		out.append({"x": p.x, "z": p.y, "y": y, "energy": cand[k].x, "access": data[ci * 4 + 1],
			"hours": data[ci * 4 + 2], "on_top": top, "over_m": over, "slope_deg": face_at(ci)["slope"], "bearing": face_at(ci)["bearing"]})
		if out.size() >= count:
			break
	return out


## How the surface lies at point i: {slope (degrees), bearing (the way it faces)}.
func face_at(i: int) -> Dictionary:
	var c := clampi(i % n, 1, n - 2)
	var r := clampi(i / n, 1, n - 2)
	var k := r * n + c
	var gx := _rise(k, 1) / cell
	var gz := _rise(k, n) / cell
	return {"slope": rad_to_deg(atan(sqrt(gx * gx + gz * gz))),
		"bearing": fposmod(rad_to_deg(atan2(-gx, gz)), 360.0)}


## Height change a point along, taken on the gentler side (the other may be
## off an edge).
func _rise(k: int, d: int) -> float:
	var a := data[k * 4 + 3] - data[(k - d) * 4 + 3]
	var b := data[(k + d) * 4 + 3] - data[k * 4 + 3]
	return a if absf(a) < absf(b) else b


# --------------------------------------------------------------------------
# Files
# --------------------------------------------------------------------------

func value(i: int, layer: String) -> float:
	return data[i * 4 + [0, 2, 1][LAYERS.find(layer)]]


func image(layer: String, ramp: String) -> Image:
	var bytes := PackedByteArray()
	bytes.resize(n * n * 4)
	var lut := PackedInt32Array()
	for i in 256:
		lut.append(ramp_color(ramp, float(i) / 255.0).to_abgr32())
	var top := top_of(layer)
	var off: int = [0, 2, 1][LAYERS.find(layer)]
	for i in n * n:
		if data[i * 4] >= 0.0:
			bytes.encode_s32(i * 4, lut[clampi(int(data[i * 4 + off] / top * 255.0), 0, 255)])
	return Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, bytes)


func summary() -> Dictionary:
	var o := opts.duplicate()
	return {"options": o, "points_a_side": n, "spacing_m": cell, "days": plan.get("days", 0),
		"open_level_kwh_m2_day": stats.get("open_level", 0.0), "mean_kwh_m2_day": stats.get("mean", 0.0),
		"measured_weather_share": plan.get("real_share", 0.0)}


## Pictures of the three layers, every point as a table, and what was asked.
## No place on Earth in any of them. -> the folder, "" = could not write.
func write(folder: String, ramp: String) -> String:
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return ""
	for l in LAYERS:
		image(l, ramp).save_png(folder.path_join("%s.png" % l))
	var f := FileAccess.open(folder.path_join("points.csv"), FileAccess.WRITE)
	if f == null:
		return ""
	f.store_line("east_m,south_m,height_m,kwh_per_m2_day,sun_hours_per_day,share_of_open_light")
	# A spreadsheet stops at a million rows.
	var st := maxi(1, ceili(float(n) / 1000.0))
	for r in range(0, n, st):
		for c in range(0, n, st):
			var i := r * n + c
			if data[i * 4] >= 0.0:
				var p := point_xz(i)
				f.store_line("%.2f,%.2f,%.2f,%.3f,%.2f,%.3f" % [p.x - centre.x, p.y - centre.z,
					data[i * 4 + 3], data[i * 4], data[i * 4 + 2], data[i * 4 + 1]])
	f.close()
	var j := FileAccess.open(folder.path_join("study.json"), FileAccess.WRITE)
	if j != null:
		j.store_string(JSON.stringify(summary(), "  "))
		j.close()
	return folder
