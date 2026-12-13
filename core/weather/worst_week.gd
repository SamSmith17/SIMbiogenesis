class_name WorstWeek
extends RefCounted

## Finds the worst-week windows in one year of hourly weather (F-009 slice 1).
## Pure: plain arrays in, no WeatherService, UI, or HTTP. Same series → same windows.
##
## `series` keys (each a full-year hourly PackedFloat32Array, 8760 or 8784):
##   shortwave_radiation  W/m², hourly mean (Open-Meteo); daily sum → Wh/m²
##   wind_speed_10m       km/h (Open-Meteo); daily proxy = Σ (m/s)³ per hour
##   temperature_2m       °C
##   cloud_cover          %, 0–100
## Optional `year` (int) for calendar labels; leap layout is inferred from length.
##
## Solar+wind drought (7 days): per day d,
##   sun_d = Σ hourly shortwave (Wh/m²), wind_d = Σ (wind_kmh/3.6)³.
## Normalize by that year's max daily sun_d and max daily wind_d (≥ 1e-6),
## combined daily resource = sun_d/sun_max + wind_d/wind_max.
## Window score = sum of 7 consecutive daily resources; WORST = minimum score.
##
## Coldest snap (7 days): daily mean = mean of 24 hourly °C; window mean = mean
## of 7 daily means; WORST = lowest window mean (°C).
##
## Longest cloudy run: a day is CLOUDY when its 24 h mean cloud_cover ≥
## CLOUDY_DAILY_MEAN_PCT. WORST = longest consecutive cloudy days; score = length.
## Ties on all three: earliest start (smallest doy0) wins.

const WINDOW_DAYS := 7
const WINDOW_HOURS := WINDOW_DAYS * 24
## Fraction of the sky (0–100 scale) for a day to count as cloudy.
const CLOUDY_DAILY_MEAN_PCT := 70.0
const _EPS := 1e-6
const _WS := preload("res://core/weather_service.gd")


static func rank(series: Dictionary) -> Dictionary:
	var sw: PackedFloat32Array = series.get("shortwave_radiation", PackedFloat32Array())
	var wind: PackedFloat32Array = series.get("wind_speed_10m", PackedFloat32Array())
	var temp: PackedFloat32Array = series.get("temperature_2m", PackedFloat32Array())
	var cloud: PackedFloat32Array = series.get("cloud_cover", PackedFloat32Array())
	var n_days := _series_days(sw, wind, temp, cloud)
	var leap := _leap_from_days(n_days)
	return {
		"solar_wind_drought": _worst_solar_wind_drought(sw, wind, n_days, leap),
		"coldest_snap": _worst_coldest_snap(temp, n_days, leap),
		"longest_cloudy": _longest_cloudy_run(cloud, n_days, leap),
	}


const MONTH_ABBR: Array[String] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
	"Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]


## The Site Report's "Worst weeks" card, as text (F-009 slice 2). Pure: it ranks
## `series` (same keys as rank) and words the three windows. The panel only
## displays these strings. One loaded year, never a long record, and no design
## is run here.
##   {loaded: bool, year: int, heading: String, lines: Array[String]}
## An empty or too-short series gives loaded=false and the not-loaded sentence.
static func scorecard(series: Dictionary) -> Dictionary:
	var r := rank(series)
	var d: Dictionary = r["solar_wind_drought"]
	var c: Dictionary = r["coldest_snap"]
	var cl: Dictionary = r["longest_cloudy"]
	var lines: Array[String] = []
	if d.is_empty() or c.is_empty() or cl.is_empty():
		lines.append(I18n.t("The weather for this site is not loaded yet."))
		return {"loaded": false, "year": 0, "heading": "", "lines": lines}
	var year := int(series.get("year", 0))
	var heading := I18n.t("The loaded weather year — this one year only, not a long record.")
	if year > 0:
		heading = I18n.f("Weather year {year} — this one year only, not a long record.",
			{"year": "%d" % year})
	lines.append(I18n.f("Darkest, calmest week: {days} days from {date}, when sun and wind together were lowest.",
		{"days": "%d" % int(d["length_days"]), "date": _date_text(d)}))
	lines.append(I18n.f("Coldest week: {days} days from {date}, averaging {temp} °C.",
		{"days": "%d" % int(c["length_days"]), "date": _date_text(c),
		"temp": "%.1f" % float(c["score"])}))
	if int(cl["length_days"]) <= 0:
		lines.append(I18n.f("No cloudy stretch: no day averaged {pct}% cloud or more.",
			{"pct": "%d" % int(CLOUDY_DAILY_MEAN_PCT)}))
	else:
		lines.append(I18n.f("Longest cloudy stretch: {days} days from {date} (every day averaging {pct}% cloud or more).",
			{"days": "%d" % int(cl["length_days"]), "date": _date_text(cl),
			"pct": "%d" % int(CLOUDY_DAILY_MEAN_PCT)}))
	return {"loaded": true, "year": year, "heading": heading, "lines": lines}


static func _date_text(w: Dictionary) -> String:
	var m := clampi(int(w.get("month", 1)), 1, 12)
	return "%s %d" % [MONTH_ABBR[m - 1], int(w.get("day", 1))]


static func _series_days(sw: PackedFloat32Array, wind: PackedFloat32Array,
		temp: PackedFloat32Array, cloud: PackedFloat32Array) -> int:
	var hrs := -1
	for arr in [sw, wind, temp, cloud]:
		if not (arr as PackedFloat32Array).is_empty():
			var sz := (arr as PackedFloat32Array).size()
			hrs = sz if hrs < 0 else mini(hrs, sz)
	if hrs <= 0:
		return 0
	return hrs / 24


static func _leap_from_days(n_days: int) -> bool:
	return n_days >= 366


static func _window_start_dict(doy0: int, length_days: int, score: float, leap: bool) -> Dictionary:
	var md: Vector2i = _WS.month_day_from_doy0(doy0, leap)
	return {
		"month": md.x,
		"day": md.y,
		"doy0": doy0,
		"length_days": length_days,
		"score": score,
	}


static func _worst_solar_wind_drought(sw: PackedFloat32Array, wind: PackedFloat32Array,
		n_days: int, leap: bool) -> Dictionary:
	if n_days < WINDOW_DAYS or sw.is_empty() or wind.is_empty():
		return {}
	var daily_sun := PackedFloat32Array()
	var daily_wind := PackedFloat32Array()
	daily_sun.resize(n_days)
	daily_wind.resize(n_days)
	var sun_max := 0.0
	var wind_max := 0.0
	for d in n_days:
		var s := 0.0
		var w := 0.0
		var base := d * 24
		for h in 24:
			var i := base + h
			if i < sw.size():
				var v := float(sw[i])
				if is_finite(v):
					s += maxf(v, 0.0)
			if i < wind.size():
				var kmh := float(wind[i])
				if is_finite(kmh):
					var ms := maxf(kmh, 0.0) / 3.6
					w += ms * ms * ms
		daily_sun[d] = s
		daily_wind[d] = w
		sun_max = maxf(sun_max, s)
		wind_max = maxf(wind_max, w)
	sun_max = maxf(sun_max, _EPS)
	wind_max = maxf(wind_max, _EPS)
	var daily_res := PackedFloat32Array()
	daily_res.resize(n_days)
	for d in n_days:
		daily_res[d] = daily_sun[d] / sun_max + daily_wind[d] / wind_max
	var best_score := INF
	var best_doy := 0
	for start in n_days - WINDOW_DAYS + 1:
		var run := 0.0
		for k in WINDOW_DAYS:
			run += daily_res[start + k]
		if run < best_score - 1e-9 or (is_equal_approx(run, best_score) and start < best_doy):
			best_score = run
			best_doy = start
	return _window_start_dict(best_doy, WINDOW_DAYS, best_score, leap)


static func _worst_coldest_snap(temp: PackedFloat32Array, n_days: int, leap: bool) -> Dictionary:
	if n_days < WINDOW_DAYS or temp.is_empty():
		return {}
	var daily_mean := PackedFloat32Array()
	daily_mean.resize(n_days)
	for d in n_days:
		var sum := 0.0
		var n := 0
		var base := d * 24
		for h in 24:
			var i := base + h
			if i < temp.size():
				var v := float(temp[i])
				if is_finite(v):
					sum += v
					n += 1
		daily_mean[d] = sum / float(maxi(n, 1))
	var best_mean := INF
	var best_doy := 0
	for start in n_days - WINDOW_DAYS + 1:
		var run := 0.0
		for k in WINDOW_DAYS:
			run += daily_mean[start + k]
		var mean7 := run / float(WINDOW_DAYS)
		if mean7 < best_mean - 1e-9 or (is_equal_approx(mean7, best_mean) and start < best_doy):
			best_mean = mean7
			best_doy = start
	return _window_start_dict(best_doy, WINDOW_DAYS, best_mean, leap)


static func _longest_cloudy_run(cloud: PackedFloat32Array, n_days: int, leap: bool) -> Dictionary:
	if n_days <= 0 or cloud.is_empty():
		return {}
	var best_len := 0
	var best_doy := 0
	var cur_len := 0
	var cur_start := 0
	for d in n_days:
		var sum := 0.0
		var n := 0
		var base := d * 24
		for h in 24:
			var i := base + h
			if i < cloud.size():
				var v := float(cloud[i])
				if is_finite(v):
					sum += v
					n += 1
		var mean := sum / float(maxi(n, 1))
		if mean >= CLOUDY_DAILY_MEAN_PCT:
			if cur_len == 0:
				cur_start = d
			cur_len += 1
		else:
			if cur_len > best_len or (cur_len == best_len and cur_len > 0 and cur_start < best_doy):
				best_len = cur_len
				best_doy = cur_start
			cur_len = 0
	if cur_len > best_len or (cur_len == best_len and cur_len > 0 and cur_start < best_doy):
		best_len = cur_len
		best_doy = cur_start
	return _window_start_dict(best_doy, best_len, float(best_len), leap)