class_name UpperAir
extends RefCounted

## The air well above the ground, for the wave clouds (F-047 slice 3): temperature, wind and
## height at four pressure levels, from Open-Meteo's forecast models (the ERA5 archive has none).
## Pure; UpperAirService fetches. THE SIM NEVER READS THIS, only the sky.

const LEVELS := [850, 700, 500, 300]
const VARS := ["temperature", "wind_speed", "wind_direction", "geopotential_height"]
const LIVE_URL := "https://api.open-meteo.com/v1/forecast"
const PAST_URL := "https://historical-forecast-api.open-meteo.com/v1/forecast"
## The live feed's window, and the first whole month the past one has every level for.
const LIVE_PAST_DAYS := 14
const LIVE_AHEAD_DAYS := 10
const FIRST_YEAR := 2022
const G := 9.80665


static func hourly_vars() -> String:
	var out: PackedStringArray = []
	for p in LEVELS:
		for v in VARS:
			out.append("%s_%dhPa" % [v, p])
	return ",".join(out)


## Rounded to 0.01 degrees, as the weather caches are.
static func live_url(lat: float, lon: float) -> String:
	return "%s?latitude=%.2f&longitude=%.2f&hourly=%s&past_days=%d&forecast_days=%d&wind_speed_unit=ms&timezone=GMT&timeformat=unixtime" \
		% [LIVE_URL, lat, lon, hourly_vars(), LIVE_PAST_DAYS, LIVE_AHEAD_DAYS]


static func month_url(lat: float, lon: float, year: int, month: int) -> String:
	return "%s?latitude=%.2f&longitude=%.2f&hourly=%s&start_date=%04d-%02d-01&end_date=%04d-%02d-%02d&wind_speed_unit=ms&timezone=GMT&timeformat=unixtime" \
		% [PAST_URL, lat, lon, hourly_vars(), year, month, year, month, days_in(year, month)]


static func days_in(year: int, month: int) -> int:
	if month == 2:
		return 29 if (year % 4 == 0 and year % 100 != 0) or year % 400 == 0 else 28
	return 30 if month in [4, 6, 9, 11] else 31


## A response -> {t0: unix seconds of the first hour, n, lv: [{t, ws, wd, z} packed arrays]}, or {}.
## A null hour is NAN.
static func parse(text: String) -> Dictionary:
	var js := JSON.new()
	if js.parse(text) != OK or not (js.data is Dictionary):
		return {}
	var hv: Variant = (js.data as Dictionary).get("hourly", null)
	if not (hv is Dictionary):
		return {}
	var h: Dictionary = hv
	var times: Variant = h.get("time", null)
	if not (times is Array) or (times as Array).is_empty() or not ((times as Array)[0] is float or (times as Array)[0] is int):
		return {}
	var lv: Array = []
	var any := false
	for p in LEVELS:
		var d := {}
		for v in VARS:
			var raw: Variant = h.get("%s_%dhPa" % [v, p], null)
			var arr := PackedFloat32Array()
			if raw is Array:
				arr.resize((raw as Array).size())
				for i in arr.size():
					var x: Variant = (raw as Array)[i]
					arr[i] = float(x) if (x is float or x is int) else NAN
					any = any or is_finite(arr[i])
			d[v] = arr
		lv.append(d)
	return {"t0": float((times as Array)[0]), "n": (times as Array).size(), "lv": lv} if any else {}


## The air column at `unix`: [{z_m (above the site's ground), theta, u, v}] from the ground up, or
## [] outside the series. Linear between two hours, the wind as a vector.
static func column_at(series: Dictionary, unix: float, ground_asl_m: float = 0.0) -> Array:
	if series.is_empty() or not is_finite(unix):
		return []
	var x := (unix - float(series["t0"])) / 3600.0
	if x < 0.0 or x > float(int(series["n"]) - 1):
		return []
	var i := mini(int(floor(x)), int(series["n"]) - 2) if int(series["n"]) > 1 else 0
	var f := x - float(i)
	var g := ground_asl_m if is_finite(ground_asl_m) else 0.0
	var out: Array = []
	for k in LEVELS.size():
		var a := _level(series["lv"][k], i, float(LEVELS[k]))
		var b := _level(series["lv"][k], mini(i + 1, int(series["n"]) - 1), float(LEVELS[k]))
		if a.is_empty():
			a = b
		if b.is_empty():
			b = a
		if a.is_empty():
			continue
		out.append({"z_m": lerpf(a["z"], b["z"], f) - g, "theta": lerpf(a["theta"], b["theta"], f),
			"u": lerpf(a["u"], b["u"], f), "v": lerpf(a["v"], b["v"], f)})
	out.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return float(p["z_m"]) < float(q["z_m"]))
	return out


static func _level(d: Dictionary, i: int, p_hpa: float) -> Dictionary:
	var v := PackedFloat32Array()
	for k in VARS:
		var arr: PackedFloat32Array = d[k]
		if i < 0 or i >= arr.size() or not is_finite(arr[i]):
			return {}
		v.append(arr[i])
	var to := deg_to_rad(v[2])
	return {"z": v[3], "theta": (v[0] + 273.15) * pow(1000.0 / p_hpa, 0.286),
		"u": -v[1] * sin(to), "v": -v[1] * cos(to)}


## {n2 (1/s2), wind_ms, ri} of the air round a height above the ground, from the two levels that
## hold it (the nearest pair beyond them), or {}.
static func layer_at(col: Array, h_m: float) -> Dictionary:
	if col.size() < 2 or not is_finite(h_m):
		return {}
	var i := 0
	while i < col.size() - 2 and h_m > float((col[i + 1] as Dictionary).get("z_m", INF)):
		i += 1
	var a: Dictionary = col[i]
	var b: Dictionary = col[i + 1]
	var dz := float(b.get("z_m", NAN)) - float(a.get("z_m", NAN))
	if not is_finite(dz) or dz < 50.0:
		return {}
	var th := 0.5 * (float(a["theta"]) + float(b["theta"]))
	if not is_finite(th) or th <= 0.0:
		return {}
	var n2 := G / th * (float(b["theta"]) - float(a["theta"])) / dz
	var ua := Vector2(float(a["u"]), float(a["v"]))
	var ub := Vector2(float(b["u"]), float(b["v"]))
	var s2 := (ub - ua).length_squared() / (dz * dz)
	var wind := ua.lerp(ub, clampf((h_m - float(a["z_m"])) / dz, 0.0, 1.0)).length()
	if not is_finite(n2) or not is_finite(wind) or not is_finite(s2):
		return {}
	return {"n2": n2, "wind_ms": wind, "ri": n2 / maxf(s2, 1e-9)}


## How well the air round a cloud layer carries waves, 0..1; NAN when it is not known. Waves need
## a wind to make them, and either stable air for them to run in (the Brunt-Vaisala frequency) or
## enough shear for it to curl over (a low Richardson number). Over layers kilometres deep both
## are blurred, so the limits are set on a year of real columns (2024, the Salton Sea): the lower
## and upper quartiles of cloudy hours, not the textbook 0.25.
static func wave_score(col: Array, h_m: float) -> float:
	var l := layer_at(col, h_m)
	if l.is_empty():
		return NAN
	var windy := smoothstep(6.0, 20.0, float(l["wind_ms"]))
	var stable := smoothstep(0.8e-4, 1.5e-4, float(l["n2"]))
	var sheared := 0.9 * (1.0 - smoothstep(2.0, 9.0, float(l["ri"])))
	return windy * maxf(stable, sheared)
