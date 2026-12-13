class_name ArchiveClimate
extends RefCounted

## Facts about a site read off its loaded weather archive (F-053 slice 3b). Pure:
## the caller hands over the hourly series (WeatherService.climate_series()), so
## this loads under --script and invents nothing. Every answer is {} when the
## archive does not hold a full year of what it needs, and the callers then leave
## the matching ClosureMetrics option out (the grade stays an estimate; wells
## stay fully renewable, as before 3a). Not SiteClimate, which is the no-data
## temperature stand-in.
##
## bad_week(series): the share of an ordinary week's renewable supply that the
##   worst 7-day window of the year still delivers, per weather the endurance
##   grade follows:
##     rain_frac  driest week's precipitation / the mean week's
##     sun_frac   darkest week's shortwave radiation / the mean week's
##     wind_frac  calmest week's v^3 (a turbine's power) / the mean week's
##   It is the same scan the challenge's use_driest_week and the dashboard's
##   Driest week button make (a sliding 7-day minimum), extended to sun and wind.
##   A weather variable the archive lacks takes EnduranceGrade.BAD_WEEK_EST and
##   marks the result est.
## site_facts(series, area_m2): {area_m2, precip_mm_yr, aridity_index, pet_mm_yr}.
##   Aridity index = P / PET (UNEP 1992). PET is the project's own daily
##   reference evapotranspiration (TerraceField.et0_mm_day, Blaney & Criddle
##   1950 from the day's mean temperature), summed over the year: coarse,
##   floored at 0.5 mm/day, which overstates PET in cold climates (est).

const WEEK_H := 168
const YEAR_H := 8760


## {sun_frac, rain_frac, wind_frac, est} or {} when no variable has a year.
static func bad_week(series: Dictionary) -> Dictionary:
	var est_bw: Dictionary = EnduranceGrade.BAD_WEEK_EST
	var out := {"sun_frac": float(est_bw["sun_frac"]), "rain_frac": float(est_bw["rain_frac"]),
		"wind_frac": float(est_bw["wind_frac"])}
	var have := 0
	var rain := _frac(series.get("precipitation", null), false)
	if rain >= 0.0:
		out["rain_frac"] = rain
		have += 1
	var sun := _frac(series.get("shortwave_radiation", null), false)
	if sun >= 0.0:
		out["sun_frac"] = sun
		have += 1
	var wind := _frac(series.get("wind_speed_10m", null), true)
	if wind >= 0.0:
		out["wind_frac"] = wind
		have += 1
	if have == 0:
		return {}
	out["est"] = have < 3
	return out


## Worst 7-day window / mean 7-day window of one hourly variable (cubed for
## wind), or -1 when it has no full year. A missing sample counts as 0 (the
## rule WeatherService.driest_week uses).
static func _frac(v: Variant, cube: bool) -> float:
	if not (v is PackedFloat32Array):
		return -1.0
	var arr := v as PackedFloat32Array
	var n := arr.size()
	if n < YEAR_H:
		return -1.0
	var run := 0.0
	var total := 0.0
	var best := INF
	for i in n:
		var x := _hour_value(float(arr[i]), cube)
		total += x
		run += x
		if i >= WEEK_H:
			run -= _hour_value(float(arr[i - WEEK_H]), cube)
		if i >= WEEK_H - 1:
			best = minf(best, run)
	var mean_week := total / float(n) * float(WEEK_H)
	if mean_week <= 0.0:
		return 0.0
	return clampf(maxf(best, 0.0) / mean_week, 0.0, 1.0)


static func _hour_value(x: float, cube: bool) -> float:
	if not is_finite(x):
		return 0.0
	x = maxf(x, 0.0)
	return x * x * x if cube else x


## {area_m2, precip_mm_yr, aridity_index, pet_mm_yr}, or {} without a full
## year of precipitation and temperature, or without a positive area.
static func site_facts(series: Dictionary, area_m2: float) -> Dictionary:
	if not (area_m2 > 0.0):
		return {}
	var p: Variant = series.get("precipitation", null)
	var t: Variant = series.get("temperature_2m", null)
	if not (p is PackedFloat32Array) or not (t is PackedFloat32Array):
		return {}
	var pa := p as PackedFloat32Array
	var ta := t as PackedFloat32Array
	if pa.size() < YEAR_H or ta.size() < YEAR_H:
		return {}
	var p_sum := 0.0
	for i in pa.size():
		var x := float(pa[i])
		if is_finite(x):
			p_sum += maxf(x, 0.0)
	var year_scale := 8766.0 / float(pa.size())
	var days := ta.size() / 24
	var pet := 0.0
	for d in days:
		var s := 0.0
		var k := 0
		for h in 24:
			var x := float(ta[d * 24 + h])
			if is_finite(x):
				s += x
				k += 1
		if k > 0:
			pet += TerraceField.et0_mm_day(s / float(k))
	pet *= 365.25 / float(days)
	if not (pet > 0.0):
		return {}
	var precip := p_sum * year_scale
	return {"area_m2": area_m2, "precip_mm_yr": precip, "aridity_index": precip / pet, "pet_mm_yr": pet}
