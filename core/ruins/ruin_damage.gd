class_name RuinDamage
extends RefCounted

## Disasters and marks (F-045 phase 6): a damage FIELD is a square grid of
## one cause in physical units (wind: the strongest 3 s gust, m/s; fire:
## exposure 0..1; flood: the deepest water, m; quake: intensity on the
## Modified Mercalli scale 0..12), saved with the world's ruin records and
## keyed by the event it came from. At bake time every mapped house samples
## the fields the clock has passed and FRAGILITY turns the units into the
## ruin look's 0..1 damage by wall material, so retuning it needs no new
## stamp. Pure: no node, no autoload, no randf (the coins are hashes).
##
## LOOK ONLY. Damage is a rough illustration, not a prediction: every window
## below is an ESTIMATE chosen for the look (EF-scale gust bands for wind,
## a log-distance MMI falloff for quakes), not an engineering model.
##
## Field (as saved): {id, cause, at_y, label, authored, src, n, half_m, cx, cz,
## max, data}. A byte is value / max; data = base64 of the n*n bytes, zstd.
## Cells: row j (south, +z) x column i (east, +x), centres at
## c + ((i + 0.5) / n - 0.5) * 2 half_m, as StormSwath.

const CAUSES := ["wind", "fire", "flood", "quake"]
## Which RuinModel damage key each cause drives.
const KEY_OF := {"wind": "wind", "fire": "fire", "flood": "flood_m", "quake": "quake"}
const UNITS := {"wind": "m/s", "fire": "", "flood": "m", "quake": "MMI"}
## Physical ceilings (a stamp is clamped to these).
const UNIT_MAX := {"wind": 140.0, "fire": 1.0, "flood": RuinModel.FLOOD_MAX_M, "quake": 12.0}
const N := 128
const N_MIN := 2
const N_MAX := 512
const HALF_MIN := 10.0
const HALF_MAX := 10000.0
const MAX_FIELDS := 16
const LABEL_MAX := 60
## A fire is fuel round a house, not under it: sample this far out.
const FIRE_RING_M := 30.0

# ---- fragility, per RuinModel.Mat (WOOD, STUCCO, MASONRY, METAL) ----
## Wind: roofs start to go at A m/s and are gone at B (EF0 starts at 29 m/s).
const WIND_A := [30.0, 33.0, 38.0, 29.0]
const WIND_B := [62.0, 68.0, 78.0, 58.0]
## A house's own coin moves both by up to this share either way.
const WIND_COIN := 0.12
## Fire: exposure to damage, and how much each material takes.
const FIRE_A := 0.05
const FIRE_B := 0.55
const FIRE_K := [1.0, 0.8, 0.65, 0.75]
## A house the coin says burns is burnt out; the rest are scorched by this share.
const FIRE_SCORCH := 0.45
## Quake: MMI where cracks start and where it is at its worst.
const QUAKE_A := [7.0, 6.0, 5.5, 7.5]
const QUAKE_B := [10.5, 9.5, 9.0, 11.0]
const QUAKE_COIN_MMI := 0.5
## Intensity falls by FALL_K per decade of (1 + r / FALL_R0).
const QUAKE_FALL_K := 2.7
const QUAKE_FALL_R0 := 2000.0
const FLOOD_MIN_M := 0.05

# ---- authored events ----
const TORNADO_LEN_M := 4000.0
const QUAKE_HALF_M := 4000.0
const FIRE_EDGE_M := 60.0


static func s(a: float, b: float, x: float) -> float:
	var t := clampf((x - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## A stable coin 0..1 for a house and an event (never randf).
static func coin(tag: String, id: String) -> float:
	var h := hash("%s|%s" % [tag, id]) & 0x7FFFFFFF
	h = int((h ^ (h >> 15)) * 2246822519) & 0x7FFFFFFF
	h = int((h ^ (h >> 13)) * 3266489917) & 0x7FFFFFFF
	return float(h % 100003) / 100003.0


# ---------------------------------------------------------------- fields ----

## Packs a grid of values into a field. Values are clamped to the cause's
## ceiling; an all-zero grid packs with max 0 and no data.
static func encode(id: String, cause: String, at_y: float, vals: PackedFloat32Array, n: int,
		half_m: float, centre: Vector2, opts: Dictionary = {}) -> Dictionary:
	var c := cause if CAUSES.has(cause) else "wind"
	var top := float(UNIT_MAX[c])
	var mx := 0.0
	for v in vals:
		if is_finite(v):
			mx = maxf(mx, minf(v, top))
	var out := {"id": id, "cause": c, "at_y": clampf(at_y, RuinModel.YEAR_MIN, RuinModel.YEAR_MAX),
		"label": str(opts.get("label", "")).left(LABEL_MAX), "authored": bool(opts.get("authored", false)),
		"src": str(opts.get("src", "")).left(16), "n": n, "half_m": half_m, "cx": centre.x, "cz": centre.y,
		"max": mx, "data": ""}
	if mx <= 0.0 or vals.size() != n * n:
		out["max"] = 0.0
		return out
	var bytes := PackedByteArray()
	bytes.resize(n * n)
	for i in n * n:
		var v := vals[i]
		bytes[i] = clampi(roundi((minf(v, top) / mx) * 255.0), 0, 255) if is_finite(v) and v > 0.0 else 0
	out["data"] = Marshalls.raw_to_base64(bytes.compress(FileAccess.COMPRESSION_ZSTD))
	return out


## The grid back (values in the cause's units). Empty for a broken field.
static func decode(f: Dictionary) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var n := int(f.get("n", 0))
	var mx := float(f.get("max", 0.0))
	var data := str(f.get("data", ""))
	if n < N_MIN or n > N_MAX:
		return out
	out.resize(n * n)
	if mx <= 0.0 or data.is_empty():
		return out
	var raw := Marshalls.base64_to_raw(data)
	# zstd's frame magic: anything else is not ours (decompress would print).
	if raw.size() < 4 or raw[0] != 0x28 or raw[1] != 0xB5 or raw[2] != 0x2F or raw[3] != 0xFD:
		return PackedFloat32Array()
	var bytes := raw.decompress(n * n, FileAccess.COMPRESSION_ZSTD)
	if bytes.size() != n * n:
		return PackedFloat32Array()
	for i in n * n:
		out[i] = float(bytes[i]) / 255.0 * mx
	return out


## Checks a saved field: known cause, sane size, finite numbers. {} = refused.
static func clean_field(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var d: Dictionary = raw
	var cause := str(d.get("cause", ""))
	var id := str(d.get("id", ""))
	if not CAUSES.has(cause) or id.is_empty():
		return {}
	var nums := {}
	for k: String in ["at_y", "n", "half_m", "cx", "cz", "max"]:
		var v: Variant = d.get(k)
		if not (v is float or v is int) or not is_finite(float(v)):
			return {}
		nums[k] = float(v)
	var n := int(nums["n"])
	if n < N_MIN or n > N_MAX or nums["half_m"] < HALF_MIN or nums["half_m"] > HALF_MAX or nums["max"] < 0.0:
		return {}
	return {"id": id.left(80), "cause": cause,
		"at_y": clampf(nums["at_y"], RuinModel.YEAR_MIN, RuinModel.YEAR_MAX),
		"label": str(d.get("label", "")).left(LABEL_MAX), "authored": bool(d.get("authored", false)),
		"src": str(d.get("src", "")).left(16), "n": n, "half_m": nums["half_m"], "cx": nums["cx"], "cz": nums["cz"],
		"max": minf(nums["max"], float(UNIT_MAX[cause])), "data": str(d.get("data", ""))}


## A field made ready to sample: {id, cause, at_y, n, half, c, vals, box}.
static func prepare(f: Dictionary) -> Dictionary:
	var half := float(f.get("half_m", 0.0))
	var c := Vector2(float(f.get("cx", 0.0)), float(f.get("cz", 0.0)))
	return {"id": str(f.get("id", "")), "cause": str(f.get("cause", "")), "at_y": float(f.get("at_y", 0.0)),
		"n": int(f.get("n", 0)), "half": half, "c": c, "vals": decode(f),
		"box": Rect2(c - Vector2(half, half), Vector2(half, half) * 2.0)}


## The value at a point: bilinear between cell centres, 0 outside the square.
static func sample(pf: Dictionary, x: float, z: float) -> float:
	var n := int(pf["n"])
	var vals: PackedFloat32Array = pf["vals"]
	if vals.size() != n * n or n < N_MIN:
		return 0.0
	var half := float(pf["half"])
	var c: Vector2 = pf["c"]
	var fx := (x - c.x + half) / (2.0 * half) * float(n) - 0.5
	var fz := (z - c.y + half) / (2.0 * half) * float(n) - 0.5
	if fx < -0.5 or fz < -0.5 or fx > float(n) - 0.5 or fz > float(n) - 0.5:
		return 0.0
	var i0 := clampi(int(floor(fx)), 0, n - 1)
	var j0 := clampi(int(floor(fz)), 0, n - 1)
	var i1 := mini(i0 + 1, n - 1)
	var j1 := mini(j0 + 1, n - 1)
	var tx := clampf(fx - float(i0), 0.0, 1.0)
	var tz := clampf(fz - float(j0), 0.0, 1.0)
	return lerpf(lerpf(vals[j0 * n + i0], vals[j0 * n + i1], tx), lerpf(vals[j1 * n + i0], vals[j1 * n + i1], tx), tz)


## The cell centre (i, j) of a grid.
static func cell_xz(n: int, half: float, c: Vector2, i: int, j: int) -> Vector2:
	return c + Vector2(((float(i) + 0.5) / float(n) - 0.5) * 2.0 * half, ((float(j) + 0.5) / float(n) - 0.5) * 2.0 * half)


## What one house feels from a field: the centre (wind, quake), the walls
## (flood), or the land round it (fire).
static func sample_house(pf: Dictionary, poly: PackedVector2Array) -> float:
	var c := BuildingBuilder.poly_centroid(poly)
	var best := sample(pf, c.x, c.y)
	var cause := str(pf["cause"])
	if cause == "flood":
		for p in poly:
			best = maxf(best, sample(pf, p.x, p.y))
	elif cause == "fire":
		var r := 0.0
		for p in poly:
			r = maxf(r, p.distance_to(c))
		for k in 8:
			var a := TAU * float(k) / 8.0
			var q := c + Vector2(cos(a), sin(a)) * (r + FIRE_RING_M)
			best = maxf(best, sample(pf, q.x, q.y))
		for p in poly:
			var d := p - c
			var q2 := p + (d.normalized() * FIRE_RING_M if d.length() > 0.01 else Vector2.ZERO)
			best = maxf(best, sample(pf, q2.x, q2.y))
	return best


# ------------------------------------------------------------- fragility ----

## The ruin look's damage from a physical value: 0..1, or metres for a flood.
static func fragility(cause: String, value: float, mat: int, coin_v: float = 0.5) -> float:
	var m := clampi(mat, 0, 3)
	if not is_finite(value) or value <= 0.0:
		return 0.0
	match cause:
		"wind":
			var k := 1.0 - WIND_COIN + 2.0 * WIND_COIN * clampf(coin_v, 0.0, 1.0)
			return s(float(WIND_A[m]) * k, float(WIND_B[m]) * k, value)
		"fire":
			var d := s(FIRE_A, FIRE_B, value) * float(FIRE_K[m])
			if d <= 0.0:
				return 0.0
			return 1.0 if clampf(coin_v, 0.0, 1.0) < d else FIRE_SCORCH * d
		"flood":
			return clampf(value, 0.0, RuinModel.FLOOD_MAX_M) if value >= FLOOD_MIN_M else 0.0
		"quake":
			var sh := (clampf(coin_v, 0.0, 1.0) - 0.5) * 2.0 * QUAKE_COIN_MMI
			return s(float(QUAKE_A[m]) + sh, float(QUAKE_B[m]) + sh, value)
	return 0.0


## Intensity at a distance from the epicentre (MMI; i0 at the epicentre).
static func quake_mmi(i0: float, r_m: float) -> float:
	return maxf(0.0, i0 - QUAKE_FALL_K * log(1.0 + maxf(r_m, 0.0) / QUAKE_FALL_R0) / log(10.0))


## The fields one house has felt by `now_y`, merged into one record:
## {fire, flood_m, quake, wind, damage_y} (each cause the worst; the date the
## latest that touched it). {} when none touched it.
static func damage_for(tag: String, poly: PackedVector2Array, mat: int, prepared: Array, now_y: float) -> Dictionary:
	var hits := {}
	for pf: Dictionary in prepared:
		var c := BuildingBuilder.poly_centroid(poly)
		if not (pf["box"] as Rect2).grow(FIRE_RING_M * 2.0).has_point(c):
			continue
		var v := fragility(str(pf["cause"]), sample_house(pf, poly), mat, coin(tag, str(pf["id"])))
		if v > 0.0:
			hits[str(pf["id"])] = v
	return merge(hits_by_field_one(hits), meta_of(prepared), now_y).get("_", {})


static func hits_by_field_one(hits: Dictionary) -> Dictionary:
	var out := {}
	for id: String in hits:
		out[id] = {"_": hits[id]}
	return out


## {id: {cause, at_y}} of prepared or saved fields.
static func meta_of(fields: Array) -> Dictionary:
	var out := {}
	for f: Dictionary in fields:
		out[str(f["id"])] = {"cause": str(f["cause"]), "at_y": float(f["at_y"])}
	return out


## Every house's record at `now_y` from per-field hits {id: {tag: value}} and
## the fields' {id: {cause, at_y}}: only fields at or before now_y count.
static func merge(hits: Dictionary, meta: Dictionary, now_y: float) -> Dictionary:
	var out := {}
	for id: String in hits:
		if not meta.has(id):
			continue
		var at_y := float(meta[id]["at_y"])
		if at_y > now_y:
			continue
		var key: String = KEY_OF.get(str(meta[id]["cause"]), "")
		if key.is_empty():
			continue
		var per: Dictionary = hits[id]
		for tag: String in per:
			var v := float(per[tag])
			if v <= 0.0:
				continue
			if not out.has(tag):
				out[tag] = {}
			var rec: Dictionary = out[tag]
			rec[key] = maxf(float(rec.get(key, 0.0)), v)
			rec["damage_y"] = maxf(float(rec.get("damage_y", RuinModel.YEAR_MIN)), at_y)
	return out


## The ids of the fields the clock has passed, in a stable order.
static func passed(meta: Dictionary, now_y: float) -> PackedStringArray:
	var out := PackedStringArray()
	for id: String in meta:
		if float(meta[id]["at_y"]) <= now_y:
			out.append(id)
	out.sort()
	return out


## Fields list after adding `f` (same id replaced). At MAX_FIELDS the oldest
## automatic one goes; authored ones never do (refused when nothing can go).
static func add_to(fields: Array, f: Dictionary) -> Array:
	var out: Array = []
	for g: Dictionary in fields:
		if str(g["id"]) != str(f["id"]):
			out.append(g)
	out.append(f)
	while out.size() > MAX_FIELDS:
		var drop := -1
		for i in out.size():
			if bool(out[i].get("authored", false)) or out[i] == f:
				continue
			if drop < 0 or float(out[i]["at_y"]) < float(out[drop]["at_y"]):
				drop = i
		if drop < 0:
			return fields.duplicate()
		out.remove_at(drop)
	return out


# --------------------------------------------------------- authored events ----

## A tornado's strongest gust: a track of `width_m` through `p` heading
## `heading_deg` (compass the storm moves TOWARD: 0 north = -z, 90 east = +x),
## TORNADO_LEN_M long, peak_ms in the core, a little uneven along the way.
static func tornado_vals(p: Vector2, heading_deg: float, width_m: float, peak_ms: float,
		half: float, n: int, seed_v: int = 0) -> PackedFloat32Array:
	var a := deg_to_rad(heading_deg)
	var u := Vector2(sin(a), -cos(a))
	var w := maxf(width_m, 10.0)
	var out := PackedFloat32Array()
	out.resize(n * n)
	var ph := float(seed_v % 997) * 0.37
	for j in n:
		for i in n:
			var q := cell_xz(n, half, p, i, j) - p
			var along := q.dot(u)
			var across := absf(q.cross(u))
			var len_k := 1.0 - s(TORNADO_LEN_M * 0.4, TORNADO_LEN_M * 0.5, absf(along))
			if len_k <= 0.0:
				continue
			var over := maxf(0.0, across - w * 0.5)
			var g := peak_ms * exp(-pow(over / (w * 0.6), 2.0))
			var wobble := 0.82 + 0.18 * sin(along / 230.0 + ph) * sin(along / 97.0 + ph * 1.7)
			out[j * n + i] = g * wobble * len_k
	return out


## An earthquake's intensity round its epicentre.
static func quake_vals(p: Vector2, i0: float, half: float, n: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n * n)
	for j in n:
		for i in n:
			out[j * n + i] = quake_mmi(i0, cell_xz(n, half, p, i, j).distance_to(p))
	return out


## A fire's exposure: burnt inside `radius_m`, gone FIRE_EDGE_M beyond, the
## edge ragged.
static func fire_vals(p: Vector2, radius_m: float, half: float, n: int, seed_v: int = 0) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n * n)
	var ph := float(seed_v % 991) * 0.53
	for j in n:
		for i in n:
			var q := cell_xz(n, half, p, i, j) - p
			var ang := atan2(q.y, q.x)
			var rag := radius_m * (1.0 + 0.18 * sin(ang * 3.0 + ph) + 0.09 * sin(ang * 7.0 + ph * 2.3))
			out[j * n + i] = 1.0 - s(rag, rag + FIRE_EDGE_M, q.length())
	return out


## A flood's depth from the ground heights of the grid and the water's level.
static func flood_vals(ground: PackedFloat32Array, level_y: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(ground.size())
	for i in ground.size():
		var g := ground[i]
		out[i] = clampf(level_y - g, 0.0, RuinModel.FLOOD_MAX_M) if is_finite(g) else 0.0
	return out


# --------------------------------------------------------- recorded events ----

## A storm's peak-wind map (StormSwath) as a field's grid.
static func from_swath(map: Dictionary) -> PackedFloat32Array:
	return (map.get("gust", PackedFloat32Array()) as PackedFloat32Array).duplicate()


## A wildfire's arrival map (WildfireSpread) resampled to n: 1 where any cell
## inside burnt. Returns {vals, half, centre}.
static func from_fire_map(map: Dictionary, n: int) -> Dictionary:
	var src_n := int(map.get("n", 0))
	var half := float(map.get("half", 0.0))
	var c: Vector2 = map.get("centre", Vector2.ZERO)
	var arr: PackedFloat32Array = map.get("arrival", PackedFloat32Array())
	var out := PackedFloat32Array()
	out.resize(n * n)
	if src_n <= 0 or arr.size() != src_n * src_n:
		return {"vals": out, "half": maxf(half, HALF_MIN), "centre": c}
	for sj in src_n:
		for si in src_n:
			if arr[sj * src_n + si] >= 1.0e8:
				continue
			var i := clampi(int(float(si) / float(src_n) * float(n)), 0, n - 1)
			var j := clampi(int(float(sj) / float(src_n) * float(n)), 0, n - 1)
			out[j * n + i] = 1.0
	return {"vals": out, "half": maxf(half, HALF_MIN), "centre": c}


## A flood's deepest-water map (FloodStage peak over FloodLand's grid, centred
## on the origin) resampled to n by the deepest cell. {vals, half, centre}.
static func from_flood_map(peak: PackedFloat32Array, land_n: int, land_cell: float, n: int) -> Dictionary:
	var out := PackedFloat32Array()
	out.resize(n * n)
	var half := float(land_n) * land_cell * 0.5
	if land_n <= 0 or peak.size() != land_n * land_n:
		return {"vals": out, "half": maxf(half, HALF_MIN), "centre": Vector2.ZERO}
	for r in land_n:
		for col in land_n:
			var d := peak[r * land_n + col]
			if d <= 0.0:
				continue
			var i := clampi(int(float(col) / float(land_n) * float(n)), 0, n - 1)
			var j := clampi(int(float(r) / float(land_n) * float(n)), 0, n - 1)
			out[j * n + i] = maxf(out[j * n + i], d)
	return {"vals": out, "half": maxf(half, HALF_MIN), "centre": Vector2.ZERO}


# ------------------------------------------------------------ the calendar ----

## Absolute hours (the clock's epoch) to the calendar year as one number,
## using `date_of` = CelestialClock.abs_hours_to_date's dict {year, month, day, day_time}.
static func cal_year_of_date(date_of: Dictionary) -> float:
	var y := int(date_of.get("year", 2026))
	var mo := int(date_of.get("month", 1))
	var dd := int(date_of.get("day", 1))
	var dim := [31, 29 if RuinModel.is_leap(y) else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	var doy := dd
	for m in range(1, clampi(mo, 1, 12)):
		doy += int(dim[m - 1])
	return RuinModel.cal_year(y, float(doy), float(date_of.get("day_time", 0.0)))
