class_name StormOverlay
extends RefCounted
## The site's storms laid over the hourly weather (F-048 slice 2). WeatherService
## asks it for EVERY variable it reads, in one place (_read), so turbines, solar,
## rain, streams, people and the extreme-weather hazards all see the same storm
## through the paths they already use. Why: an hourly 10-30 km weather cell does
## not hold these (Open-Meteo's peak gust for the 2020 Iowa derecho is 12.5 m/s;
## the airport measured 30 and then stopped reporting).
##
## IDENTITY: with no storm at an instant apply() returns the number it was given,
## the same bits. `idle` is true unless a storm is set, and the weather then asks
## nothing. The ExtremeWeather director owns the list: it is set only while
## Extreme weather is on for the world.
##
## Static on purpose (like MicroclimateCorrections): WeatherService must not name
## an autoload, or every --script selftest that compiles it fails.

## Nothing set: the weather skips the overlay altogether.
static var idle := true
## Moves whenever the list or the site point changes (caches key on it).
static var rev := 0
## A storm that makes the sea's surge and waves is set (StormSea).
static var has_sea := false
## Every storm set changes over minutes, not seconds (the hazard memo's step).
static var slow := false

static var _events: Array = []
static var _x := 0.0
static var _z := 0.0
static var _t0 := INF
static var _t1 := -INF
## Each storm's own window, so an hour that is inside the span of the list but outside every storm
## (a world with storms years apart) costs a few comparisons and not a field per storm.
static var _starts := PackedFloat64Array()
static var _ends := PackedFloat64Array()
static var _memo_h := NAN
static var _memo: Dictionary = {}

## Hours from the clock's zero (year 1) to 1970, which WeatherService counts from.
const ABS_H_1970 := 719162.0 * 24.0
## Wind aloft against 10 m over open land: a log profile with a 3 cm roughness
## gives ln(80 / 0.03) / ln(10 / 0.03) = 1.36 and 1.50 at 180 m.
const ALOFT_80 := 1.36
const ALOFT_180 := 1.50
const COVER_VARS := ["cloud_cover", "cloud_cover_low", "shortwave_radiation", "direct_radiation", "diffuse_radiation"]
## A kind may weigh a variable by its own key (default `w`): which key each one reads.
const WEIGHT_KEY := {"precipitation": "rain_w", "temperature_2m": "air_w", "dew_point_2m": "air_w",
	"weather_code": "code_w", "cape": "cape_w", "surface_pressure": "press_w"}
const WEIGHT_KEYS := ["w", "cover_w", "rain_w", "air_w", "code_w", "cape_w", "press_w"]


## `events` through StormEvent.clean; `site` where the weather is asked for.
static func set_events(events: Array, site: Vector2) -> void:
	_events = StormEvent.clean_list(events)
	_x = site.x if is_finite(site.x) else 0.0
	_z = site.y if is_finite(site.y) else 0.0
	_t0 = INF
	_t1 = -INF
	_starts = PackedFloat64Array()
	_ends = PackedFloat64Array()
	for e: Dictionary in _events:
		var a := StormEvent.start_h(e)
		var b := StormEvent.end_h(e)
		_starts.append(a)
		_ends.append(b)
		_t0 = minf(_t0, a)
		_t1 = maxf(_t1, b)
	idle = _events.is_empty()
	has_sea = false
	slow = not _events.is_empty()
	for e: Dictionary in _events:
		has_sea = has_sea or StormEvent.makes_sea(str(e["kind"]))
		slow = slow and StormEvent.is_slow(str(e["kind"]))
	_memo_h = NAN
	_memo = {}
	rev += 1


## The point the weather is asked for.
static func site() -> Vector2:
	return Vector2(_x, _z)


static func clear() -> void:
	if not _events.is_empty():
		set_events([], Vector2.ZERO)


## The storm at the site at an instant (StormEvent.field_at; calm when none).
## Several at once: the one that replaces the most weather speaks.
static func field(abs_h: float) -> Dictionary:
	if idle or abs_h < _t0 or abs_h > _t1:
		return StormEvent.calm()
	if abs_h == _memo_h:
		return _memo
	var best := StormEvent.calm()
	for i in _events.size():
		# Outside its own window a storm is calm (state_at: not active): the same answer, unasked.
		if abs_h < _starts[i] or abs_h > _ends[i]:
			continue
		var f := StormEvent.field_at(_events[i], _x, _z, abs_h)
		if _reach(f) > _reach(best):
			best = f
	_memo_h = abs_h
	_memo = best
	return best


static func weight(abs_h: float) -> float:
	return float(field(abs_h)["w"])


## How far the storm's cloud and sunlight replace the day's (a storm's anvil comes
## before its wind). Equal to weight() for a kind with no `cover_w`.
static func cover_weight(abs_h: float) -> float:
	return _cover_w(field(abs_h))


## How much of one variable is the storm's: its cloud can be here before its wind.
static func weight_of(var_name: String, abs_h: float) -> float:
	return _wt(field(abs_h), var_name)


static func _wt(f: Dictionary, var_name: String) -> float:
	if COVER_VARS.has(var_name):
		return _cover_w(f)
	return float(f.get(WEIGHT_KEY.get(var_name, "w"), f["w"]))


static func _cover_w(f: Dictionary) -> float:
	return float(f.get("cover_w", f["w"]))


static func _reach(f: Dictionary) -> float:
	var m := maxf(float(f["w"]), _cover_w(f))
	for k: String in WEIGHT_KEYS:
		if f.has(k):
			m = maxf(m, float(f[k]))
	return m


## The storms' own thunderstorm towers (StormEvent.cells_at), the nearest
## CloudDeck.MAX_CELLS to `at`. Several storms share the room.
static func cells(abs_h: float, at: Vector2) -> Array:
	var out: Array = []
	if idle or abs_h < _t0 or abs_h > _t1:
		return out
	for i in _events.size():
		if abs_h < _starts[i] or abs_h > _ends[i]:
			continue
		out.append_array(StormEvent.cells_at(_events[i], abs_h, at))
	if out.size() > CloudDeck.MAX_CELLS:
		out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return Vector2(float(a["x_m"]), float(a["z_m"])).distance_squared_to(at) \
				< Vector2(float(b["x_m"]), float(b["z_m"])).distance_squared_to(at))
		out.resize(CloudDeck.MAX_CELLS)
	return out


## The storm base the sky draws (StormBase): the nearest footprint to `at`, {} with none.
static func base(abs_h: float, at: Vector2) -> Dictionary:
	if idle or abs_h < _t0 or abs_h > _t1:
		return {}
	return StormBase.pick(_events, abs_h, at)


## The sea-making storm nearest the site at an instant: {ev, st, f} (the record, its state and
## its field at the site), or {} when none is on.
static func sea_field(abs_h: float) -> Dictionary:
	if not has_sea or abs_h < _t0 or abs_h > _t1:
		return {}
	var best := {}
	var bd := INF
	for i in _events.size():
		if abs_h < _starts[i] or abs_h > _ends[i]:
			continue
		var e: Dictionary = _events[i]
		if not StormEvent.makes_sea(str(e["kind"])):
			continue
		var st := StormEvent.state_at(e, abs_h)
		if not bool(st["active"]):
			continue
		var d := Vector2(float(st["x"]) - _x, float(st["z"]) - _z).length()
		if d < bd:
			bd = d
			best = {"ev": e, "st": st}
	if best.is_empty():
		return best
	best["f"] = StormEvent.field_at(best["ev"], _x, _z, abs_h)
	return best


## The storm's rise of the sea at the site (m): the air-pressure fall plus wind setup over `shelf`
## (StormSea.shelf_from_profile). 0 with no sea storm on.
static func sea_surge(abs_h: float, shelf: Dictionary) -> float:
	var s := sea_field(abs_h)
	if s.is_empty():
		return 0.0
	return StormSea.surge_m(s["f"], shelf)


## The storm's waves at the site: {hs, tm, dir_from} or {}. `to_sea` = unit vector toward open water.
static func sea_waves(abs_h: float, to_sea: Vector2) -> Dictionary:
	var s := sea_field(abs_h)
	if s.is_empty():
		return {}
	return StormSea.waves(s["ev"], _x, _z, abs_h, to_sea)


## True while a storm's cloud is over the site or one of its cells within `km`.
static func near(abs_h: float, at: Vector2, km: float = 70.0) -> bool:
	if idle or abs_h < _t0 or abs_h > _t1:
		return false
	if cover_weight(abs_h) > 0.0:
		return true
	var lim := km * 1000.0
	for c: Dictionary in cells(abs_h, at):
		if Vector2(float(c["x_m"]), float(c["z_m"])).distance_to(at) < lim:
			return true
	return false


## One weather variable (Open-Meteo name and unit) with the storm in it. `base`
## takes a variable name and gives the weather's own value at the same instant
## (a bearing needs its speed, sunlight needs its cloud).
static func apply(var_name: String, v: float, abs_h: float, base: Callable) -> float:
	var f := field(abs_h)
	var w := float(f["w"])
	var cw := _cover_w(f)
	# Each variable follows its own weight (cloud and sunlight the cover's, the rest the wind's
	# unless the kind names another): none of it is the storm's yet = the weather's own bits.
	var ws := _wt(f, var_name)
	if ws <= 0.0:
		return v
	match var_name:
		"wind_speed_10m", "wind_direction_10m":
			return _wind(var_name, v, f, w, 1.0, "wind_speed_10m", "wind_direction_10m", base)
		"wind_speed_80m", "wind_direction_80m":
			return _wind(var_name, v, f, w, ALOFT_80, "wind_speed_80m", "wind_direction_80m", base)
		"wind_speed_180m", "wind_direction_180m":
			return _wind(var_name, v, f, w, ALOFT_180, "wind_speed_180m", "wind_direction_180m", base)
		"windgusts_10m":
			return _mix(v, float(f["gust_ms"]) * 3.6, w)
		"precipitation":
			return _mix(v, float(f["rain_mmh"]), ws)
		"temperature_2m", "dew_point_2m":
			return v + float(f["temp_d_c"]) * ws
		"surface_pressure":
			return v + float(f["pressure_d_hpa"]) * ws
		"cloud_cover", "cloud_cover_low":
			return _mix(v, float(f["cover"]) * 100.0, cw)
		"shortwave_radiation", "direct_radiation", "diffuse_radiation":
			return _sun(var_name, v, f, cw, base)
		"weather_code":
			return float(f["wcode"]) if int(f["wcode"]) >= 0 and ws >= 0.5 else v
		"cape":
			return _mix(v, float(f["cape"]), ws) if is_finite(float(f["cape"])) else v
	return v


## Unknown weather takes the storm's number once the storm is most of it.
static func _mix(v: float, storm: float, w: float) -> float:
	if not is_finite(v):
		return storm if w >= 0.5 else v
	return lerpf(v, storm, w)


## Speed and bearing are blended as ONE vector: averaged apart, a south wind
## meeting a north storm would turn through the west at full strength.
static func _wind(var_name: String, v: float, f: Dictionary, w: float, aloft: float,
		speed_var: String, dir_var: String, base: Callable) -> float:
	# A height the dataset does not carry stays unknown: the weather's own
	# fallback then asks for the 10 m wind, which has the storm in it.
	if not is_finite(v) and aloft > 1.0:
		return v
	var kmh := v if var_name == speed_var else float(base.call(speed_var))
	var from := v if var_name == dir_var else float(base.call(dir_var))
	var storm: Vector2 = (f["wind"] as Vector2) * 3.6 * aloft
	var mine := storm
	if is_finite(kmh) and is_finite(from):
		mine = WindMath.downwind_xz(from) * kmh
	elif w < 0.5:
		return v
	var out := mine.lerp(storm, w)
	if var_name == speed_var:
		return out.length()
	return WindMath.from_deg_of(out) if out.length() > 0.001 else v


## Sunlight follows the cloud the storm brings or opens, against the cloud the
## day already had (Kasten & Czeplak 1980: 1 - 0.75 N^3.4), so an overcast day is
## not dimmed twice. Under the storm's own cloud what is left is all diffuse.
static func _sun(var_name: String, v: float, f: Dictionary, w: float, base: Callable) -> float:
	if not is_finite(v):
		return v
	var c0 := float(base.call("cloud_cover")) / 100.0
	if not is_finite(c0):
		c0 = 0.0
	c0 = clampf(c0, 0.0, 1.0)
	var c1 := lerpf(c0, clampf(float(f["cover"]), 0.0, 1.0), w)
	var ratio := cloud_light(c1) / cloud_light(c0)
	if var_name == "shortwave_radiation":
		return v * ratio
	var closed := clampf(w * float(f["cover"]), 0.0, 1.0)
	if var_name == "direct_radiation":
		return v * ratio * (1.0 - closed)
	var all := float(base.call("shortwave_radiation"))
	return lerpf(v * ratio, (all if is_finite(all) else v) * ratio, closed)


static func cloud_light(cover: float) -> float:
	return 1.0 - 0.75 * pow(clampf(cover, 0.0, 1.0), 3.4)
