class_name SolarAccessPlan
extends RefCounted

## What a sun and shade study works out, before anything is drawn (pure, no
## Node, no autoload): the options and their limits, the grid, which days and
## hours stand for the period, how much light each of those sun positions
## carries (the site's own weather, or a clear sky), the directions the sky
## light is sampled from, and the far hills' skyline.
##
## A study is a list of SAMPLES. Each is one direction toward the light:
##   sun  {kind 0, dir, beam (kWh/m² on a face square to the sun), hours, group}
##   sky  {kind 1, dir, weight (kWh/m² × cos to the face), group}
## SolarAccessStudy draws the world from each direction and adds its light up
## on every point that direction reaches.
##
## A group is a stretch of days that shares one sun path (its light-weighted
## mean direction per hour) and one leaf state. The hour slots of each group
## are shifted against the next one's, so a pole's shadow smears into the soft
## fan it really leaves over a season instead of twelve separate stripes.

const DEFAULTS := {
	"area": "site",            ## site | me
	"size_m": 120.0,           ## side of the square
	"cell_m": 0.5,
	"period": "year",          ## year | spring | summer | autumn | winter | month | day
	"month": 6,
	"hour_from": 0.0,
	"hour_to": 24.0,
	"buildings": true,
	"trees": true,
	"structures": true,
	"terrain": true,
	"clouds": true,
	"sky": true,               ## light from the whole sky, not just the sun
	"leaves": "season",        ## season | now
	"receiver": "surface",     ## surface | level | panel
	"panel_tilt": -1.0,        ## -1 = best for the latitude
	"lift_m": 0.0,
	"tree_reach_m": 200.0,
	"accuracy": 1,             ## 0 quick, 1 normal, 2 fine
}

const SIZE_MIN := 20.0
const SIZE_MAX := 2000.0
## Points a side. 2048² = 4.2 million points.
const GRID_MAX := 2048
const GRID_MIN := 16
const CELLS := [2.0, 1.0, 0.5, 0.25, 0.1]
const ACCURACY_LABELS := ["Quick", "Normal", "Fine"]
const PERIODS := ["year", "spring", "summer", "autumn", "winter", "month", "day"]
const MONTHS := ["January", "February", "March", "April", "May", "June", "July",
	"August", "September", "October", "November", "December"]

## Sun-path groups a year / a season / a month, and hour slots an hour.
const GROUPS_YEAR := [12, 24, 24]
const GROUPS_SEASON := [4, 8, 12]
const GROUPS_MONTH := [2, 4, 6]
const SLOTS_PER_H := [1, 1, 2]
const SLOTS_PER_H_DAY := [2, 4, 6]
const SKY_DIRS := [48, 96, 160]
## WMO sunshine duration: an hour counts as sunny above this direct beam.
const SUNSHINE_DNI := 120.0
## Sun positions carrying less than this share of the strongest are dropped.
const DROP_SHARE := 0.002
const SKY_MIN_Y := 0.02
const HORIZON_N := 72
const EARTH_R_M := 6371000.0


# --------------------------------------------------------------------------
# Options
# --------------------------------------------------------------------------

static func resolve(o: Dictionary) -> Dictionary:
	var r := DEFAULTS.duplicate()
	for k in DEFAULTS:
		if o.has(k) and o[k] != null:
			var d: Variant = DEFAULTS[k]
			var v: Variant = o[k]
			if d is bool:
				r[k] = bool(v)
			elif d is int and (v is int or v is float):
				r[k] = int(v)
			elif d is float and (v is int or v is float) and is_finite(float(v)):
				r[k] = float(v)
			elif d is String and v is String:
				r[k] = v
	r["size_m"] = clampf(r["size_m"], SIZE_MIN, SIZE_MAX)
	r["cell_m"] = clampf(r["cell_m"], 0.05, 5.0)
	r["month"] = clampi(r["month"], 1, 12)
	r["accuracy"] = clampi(r["accuracy"], 0, 2)
	r["lift_m"] = clampf(r["lift_m"], 0.0, 20.0)
	r["tree_reach_m"] = clampf(r["tree_reach_m"], 0.0, 600.0)
	r["panel_tilt"] = clampf(r["panel_tilt"], -1.0, 90.0)
	r["hour_from"] = clampf(r["hour_from"], 0.0, 23.0)
	r["hour_to"] = clampf(r["hour_to"], r["hour_from"] + 1.0, 24.0)
	if not (r["period"] in PERIODS):
		r["period"] = DEFAULTS["period"]
	if not (r["receiver"] in ["surface", "level", "panel"]):
		r["receiver"] = DEFAULTS["receiver"]
	if not (r["leaves"] in ["season", "now"]):
		r["leaves"] = DEFAULTS["leaves"]
	if not (r["area"] in ["site", "me"]):
		r["area"] = DEFAULTS["area"]
	return r


## {n, cell}: points a side, and the spacing that gives over `size_m`.
static func grid_for(size_m: float, cell_m: float) -> Dictionary:
	var n := clampi(ceili(size_m / maxf(cell_m, 0.01) - 1e-6), GRID_MIN, GRID_MAX)
	return {"n": n, "cell": size_m / float(n)}


## Roughly how many pictures of the world a study takes, for the panel.
static func estimate_samples(o: Dictionary, day_len_h: float = 12.0) -> int:
	var r := resolve(o)
	var a: int = r["accuracy"]
	var span := minf(day_len_h, float(r["hour_to"]) - float(r["hour_from"]))
	var per_h: int = SLOTS_PER_H_DAY[a] if r["period"] == "day" else SLOTS_PER_H[a]
	var sun := ceili(float(group_count(r)) * span * float(per_h))
	return sun + (int(SKY_DIRS[a]) if r["sky"] else 0)


static func group_count(r: Dictionary) -> int:
	var a: int = r["accuracy"]
	match str(r["period"]):
		"year":
			return GROUPS_YEAR[a]
		"month":
			return GROUPS_MONTH[a]
		"day":
			return 1
	return GROUPS_SEASON[a]


## The direction a face looks: up for a level one, toward the equator at the
## tilt for a panel. ZERO = the surface's own.
static func receiver_normal(r: Dictionary, lat: float) -> Vector3:
	match str(r["receiver"]):
		"level":
			return Vector3.UP
		"panel":
			var t := panel_tilt(r, lat)
			return SolarPosition.direction_from_horizon(180.0 if lat >= 0.0 else 0.0, 90.0 - t)
	return Vector3.ZERO


static func panel_tilt(r: Dictionary, lat: float) -> float:
	var t := float(r.get("panel_tilt", -1.0))
	return t if t >= 0.0 else clampf(absf(lat) * 0.76 + 3.1, 5.0, 60.0)


# --------------------------------------------------------------------------
# Days
# --------------------------------------------------------------------------

static func is_leap(y: int) -> bool:
	return (y % 4 == 0 and y % 100 != 0) or y % 400 == 0


static func month_len(m: int, y: int) -> int:
	if m == 2:
		return 29 if is_leap(y) else 28
	return 30 if m in [4, 6, 9, 11] else 31


## The months of a season, where the site is.
static func season_months(period: String, lat: float) -> Array:
	var north := {"winter": [12, 1, 2], "spring": [3, 4, 5], "summer": [6, 7, 8], "autumn": [9, 10, 11]}
	var other := {"winter": "summer", "summer": "winter", "spring": "autumn", "autumn": "spring"}
	return north[period if lat >= 0.0 else other[period]]


## The days studied, in order, as [month, day, day of year (from 1)].
static func days_of(r: Dictionary, year: int, lat: float, today_month: int, today_day: int) -> Array:
	var months: Array = []
	match str(r["period"]):
		"year":
			months = range(1, 13)
		"month":
			months = [int(r["month"])]
		"day":
			return [[today_month, today_day, _doy(today_month, today_day, year)]]
		_:
			months = season_months(str(r["period"]), lat)
	var out: Array = []
	for m in months:
		for d in month_len(int(m), year):
			out.append([int(m), d + 1, _doy(int(m), d + 1, year)])
	return out


static func _doy(m: int, d: int, y: int) -> int:
	var n := d
	for k in range(1, m):
		n += month_len(k, y)
	return n


# --------------------------------------------------------------------------
# Light at an instant
# --------------------------------------------------------------------------

## Splits the light on level ground into the direct beam (square to the sun)
## and the sky's own light, both W/m². `ghi` / `dhi` NAN = not measured: a
## clear sky, dimmed by `cloud` (0..1; Kasten & Czeplak 1980) when known.
## The beam never passes 1.15 x a clear sky's (near the horizon the division
## by the sine blows up); what is cut goes to the sky, so the sum is kept.
static func split_light(el_deg: float, ghi: float, dhi: float, cloud: float) -> Dictionary:
	if el_deg <= 0.0:
		return {"dni": 0.0, "dhi": maxf(dhi, 0.0) if is_finite(dhi) else 0.0, "real": false}
	var s := sin(deg_to_rad(el_deg))
	var clear := SolarIrradiance.dni_clear_sky_wm2(el_deg)
	if not is_finite(ghi):
		var cd := SolarIrradiance.dhi_clear_sky_wm2(el_deg, clear)
		var total := clear * s + cd
		if not is_finite(cloud) or cloud <= 0.0:
			return {"dni": clear, "dhi": cd, "real": false}
		ghi = total * (1.0 - 0.75 * pow(clampf(cloud, 0.0, 1.0), 3.4))
		return _split(ghi, ghi * erbs(ghi, s), s, clear, false)
	ghi = maxf(ghi, 0.0)
	var diff := clampf(dhi, 0.0, ghi) if is_finite(dhi) else ghi * erbs(ghi, s)
	return _split(ghi, diff, s, clear, true)


static func _split(ghi: float, diff: float, s: float, clear: float, real: bool) -> Dictionary:
	var dni := (ghi - diff) / maxf(s, 0.02)
	var cap := clear * 1.15
	if dni > cap:
		dni = cap
		diff = maxf(ghi - dni * s, 0.0)
	return {"dni": maxf(dni, 0.0), "dhi": maxf(diff, 0.0), "real": real}


## The sky's share of measured light (Erbs, Klein & Duffie 1982).
static func erbs(ghi: float, sin_el: float) -> float:
	var kt := clampf(ghi / maxf(SolarIrradiance.SOLAR_CONSTANT * sin_el, 1.0), 0.0, 1.0)
	if kt <= 0.22:
		return 1.0 - 0.09 * kt
	if kt <= 0.80:
		return 0.9511 - 0.1604 * kt + 4.388 * kt * kt - 16.638 * pow(kt, 3) + 12.336 * pow(kt, 4)
	return 0.165


# --------------------------------------------------------------------------
# Building the samples, a few days at a time
# --------------------------------------------------------------------------

## Adds up the light of every day of the period. `light_fn(month, day, hour)`
## -> {ghi, dhi, cloud} (NAN where unknown). step() until it returns true.
class Builder extends RefCounted:
	var r: Dictionary
	var year := 2025
	var lat := 0.0
	var lon := 0.0
	var light_fn := Callable()
	var days: Array = []
	var groups := 1
	var slots := 24
	var dt := 1.0
	var real_hours := 0
	var lit_hours := 0
	var _clock := CelestialClock.new()
	var _at := 0
	var _beam: Array = []
	var _hours: Array = []
	var _dir: Array = []
	var _dhi := PackedFloat64Array()
	var _ghi := 0.0
	var _sunny := 0.0

	func _init(opts: Dictionary, y: int, lat_deg: float, lon_deg: float, today_m: int, today_d: int,
			fn: Callable, auto_dst: bool = true, manual_dst: bool = false) -> void:
		r = SolarAccessPlan.resolve(opts)
		year = y
		lat = lat_deg
		lon = lon_deg
		light_fn = fn
		_clock.latitude = lat
		_clock.longitude = lon
		_clock.year = y
		_clock.auto_dst = auto_dst
		_clock.manual_dst = manual_dst
		days = SolarAccessPlan.days_of(r, y, lat, today_m, today_d)
		groups = mini(SolarAccessPlan.group_count(r), days.size())
		var a: int = r["accuracy"]
		var per_h: int = SolarAccessPlan.SLOTS_PER_H_DAY[a] if r["period"] == "day" else SolarAccessPlan.SLOTS_PER_H[a]
		slots = 24 * per_h
		dt = 1.0 / float(per_h)
		for g in groups:
			var b := PackedFloat64Array()
			b.resize(slots)
			_beam.append(b)
			_hours.append(b.duplicate())
			var v := PackedVector3Array()
			v.resize(slots)
			_dir.append(v)
		_dhi.resize(groups)

	func group_of(i: int) -> int:
		return mini(i * groups / maxi(days.size(), 1), groups - 1)

	## The middle day of a group, [month, day, day of year].
	func group_day(g: int) -> Array:
		var a := ceili(float(g * days.size()) / float(groups))
		var b := ceili(float((g + 1) * days.size()) / float(groups)) - 1
		return days[clampi((a + b) / 2, 0, days.size() - 1)]

	func slot_hour(g: int, k: int) -> float:
		var f := fposmod(0.5 + float(g) * 0.6180339887, 1.0) if groups > 1 else 0.5
		return (float(k) + f) * dt

	func progress() -> float:
		return float(_at) / float(maxi(days.size(), 1))

	func step(budget_us: int) -> bool:
		var t0 := Time.get_ticks_usec()
		while _at < days.size():
			_day(_at)
			_at += 1
			if Time.get_ticks_usec() - t0 > budget_us:
				break
		return _at >= days.size()

	func _day(i: int) -> void:
		var d: Array = days[i]
		var g := group_of(i)
		var beam: PackedFloat64Array = _beam[g]
		var hrs: PackedFloat64Array = _hours[g]
		var dirs: PackedVector3Array = _dir[g]
		for k in slots:
			var h := slot_hour(g, k)
			if h < float(r["hour_from"]) or h >= float(r["hour_to"]):
				continue
			var sp := SolarPosition.get_position(lat, lon, _clock._julian_day_utc_for(year, d[0], d[1], h))
			var el := float(sp["elevation_deg"])
			if el <= 0.0:
				continue
			var w: Dictionary = light_fn.call(d[0], d[1], h) if light_fn.is_valid() else {}
			var s := SolarAccessPlan.split_light(el, float(w.get("ghi", NAN)), float(w.get("dhi", NAN)),
				float(w.get("cloud", NAN)))
			lit_hours += 1
			if bool(s["real"]):
				real_hours += 1
			var dni := float(s["dni"])
			var dhi := float(s["dhi"])
			var dir := SolarPosition.direction_from_horizon(float(sp["azimuth_deg"]), el)
			beam[k] += dni * dt * 0.001
			if dni > SolarAccessPlan.SUNSHINE_DNI:
				hrs[k] += dt
				_sunny += dt
			dirs[k] += dir * maxf(dni, 0.001)
			_dhi[g] += dhi * dt * 0.001
			_ghi += (dni * dir.y + dhi) * dt * 0.001
		_beam[g] = beam
		_hours[g] = hrs
		_dir[g] = dirs

	## The finished plan:
	##   samples, days, groups [{month, day, doy}], ghi_day (kWh/m² a day on
	##   open level ground), sunny_h_day (there too), real_share (hours with
	##   measured light).
	## `horizon` = the far skyline (SolarAccessPlan.horizon_profile), may be empty.
	func finish(horizon: PackedFloat32Array = PackedFloat32Array()) -> Dictionary:
		var top := 0.0
		for g in groups:
			for k in slots:
				top = maxf(top, _beam[g][k])
		var out: Array = []
		var blocked := 0.0
		var beam_sum := 0.0
		for g in groups:
			for k in slots:
				var b: float = _beam[g][k]
				beam_sum += b
				if b <= top * SolarAccessPlan.DROP_SHARE:
					continue
				var dir: Vector3 = (_dir[g][k] as Vector3).normalized()
				if SolarAccessPlan.below_horizon(dir, horizon):
					blocked += b
					continue
				out.append({"kind": 0, "dir": dir, "beam": b, "hours": _hours[g][k], "group": g})
		if r["sky"]:
			var dhi_sum := 0.0
			for g in groups:
				dhi_sum += _dhi[g]
			var total: int = SolarAccessPlan.SKY_DIRS[r["accuracy"]]
			var per: int = maxi(1, total / groups)
			for g in groups:
				# 2/n: directions even over the half sky, so a level face sums to 1.
				for j in per:
					var dir := SolarAccessPlan.sky_dir(g * per + j)
					if SolarAccessPlan.below_horizon(dir, horizon):
						continue
					out.append({"kind": 1, "dir": dir, "weight": _dhi[g] * 2.0 / float(per), "group": g})
			out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["group"]) < int(b["group"]))
		var gd: Array = []
		for g in groups:
			gd.append(group_day(g))
		return {"samples": out, "days": days.size(), "groups": gd,
			"ghi_day": _ghi / float(maxi(days.size(), 1)),
			"sunny_h_day": _sunny / float(maxi(days.size(), 1)),
			"real_share": float(real_hours) / float(maxi(lit_hours, 1)),
			"far_hill_share": blocked / beam_sum if beam_sum > 0.0 else 0.0}


## Direction i of an even spread over the half sky (Roberts' R2 sequence: any
## run of it is spread out too, so each group gets its own fair share).
static func sky_dir(i: int) -> Vector3:
	var y := maxf(fposmod(0.5 + float(i) * 0.7548776662466927, 1.0), SKY_MIN_Y)
	var a := TAU * fposmod(0.5 + float(i) * 0.5698402909980532, 1.0)
	var c := sqrt(1.0 - y * y)
	return Vector3(c * cos(a), y, c * sin(a))


# --------------------------------------------------------------------------
# The far hills
# --------------------------------------------------------------------------

## The skyline by bearing (degrees over level, from north, clockwise), looking
## only at ground further than `from_m`: the nearer ground is drawn.
## `height_fn(x, z)` -> metres in the world's own height, NAN = unknown.
static func horizon_profile(eye: Vector3, from_m: float, to_m: float, height_fn: Callable) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(HORIZON_N)
	for k in HORIZON_N:
		var b := TAU * float(k) / float(HORIZON_N)
		var best := -0.02
		var d := from_m
		while d < to_m:
			var h := float(height_fn.call(eye.x + sin(b) * d, eye.z - cos(b) * d))
			if is_finite(h):
				best = maxf(best, (h - eye.y) / d - d / (2.0 * EARTH_R_M))
			d += maxf(d * 0.05, 40.0)
		out[k] = rad_to_deg(atan(best))
	return out


static func below_horizon(dir: Vector3, horizon: PackedFloat32Array) -> bool:
	if horizon.is_empty():
		return false
	var b := fposmod(atan2(dir.x, -dir.z) / TAU, 1.0) * float(horizon.size())
	var i := int(b) % horizon.size()
	var j := (i + 1) % horizon.size()
	return rad_to_deg(asin(clampf(dir.y, -1.0, 1.0))) < lerpf(horizon[i], horizon[j], b - floorf(b))


# --------------------------------------------------------------------------
# The light's camera
# --------------------------------------------------------------------------

## A camera looking down a direction, its picture's up as near north as it
## can be: the square study area then stays square in the picture for a high
## sun, so no picture is wasted on its corners.
static func light_basis(dir: Vector3) -> Basis:
	var z := dir.normalized()
	var north := Vector3(0.0, 0.0, -1.0)
	var up := north - z * north.dot(z)
	if up.length() < 0.15:
		up = Vector3.RIGHT - z * z.x
	up = up.normalized()
	return Basis(up.cross(z).normalized(), up, z)


## The picture that holds the whole area: {size (m), centre (world)}.
static func light_frame(b: Basis, centre: Vector3, half_m: float, y_min: float, y_max: float) -> Dictionary:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	var mid := Vector3(centre.x, (y_min + y_max) * 0.5, centre.z)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			for y in [y_min, y_max]:
				var p := Vector3(sx * half_m, float(y) - mid.y, sz * half_m)
				var q := Vector2(p.dot(b.x), p.dot(b.y))
				lo = lo.min(q)
				hi = hi.max(q)
	var c := (lo + hi) * 0.5
	var size := maxf(hi.x - lo.x, hi.y - lo.y) * 1.01 + 0.5
	return {"size": size, "centre": mid + b.x * c.x + b.y * c.y}
