class_name MarineApi
extends RefCounted

## Open-Meteo Marine `sea_level_height_msl` (hourly, metres about MSL; an
## ocean-model sea level with tide, keyless, past ~3 months + a week ahead)
## for coasts with no NOAA tide station. Pure: URL + parser. Fitting its
## harmonics (TideHarmonics.fit) turns it into a tide for any date.
## Measured off South Beach OR: RMS 0.25 m against NOAA, the phase ~1 h
## early — a "modelled" tide, said so in the UI.

const URL := "https://marine-api.open-meteo.com/v1/marine?latitude=%.4f&longitude=%.4f&hourly=sea_level_height_msl&timezone=GMT&past_days=92&forecast_days=8"


static func url(lat: float, lon: float) -> String:
	return URL % [lat, lon]


## {ok, t0 (hours since J2000 UTC), step_h, v (PackedFloat64Array, NAN gaps),
## lat, lon (the model cell)}.
static func parse(text: String) -> Dictionary:
	var d: Variant = JSON.parse_string(text) if not text.strip_edges().is_empty() else null
	if not (d is Dictionary) or not ((d as Dictionary).get("hourly", null) is Dictionary):
		return {"ok": false, "reason": "no hourly block"}
	var hourly: Dictionary = (d as Dictionary)["hourly"]
	var times: Variant = hourly.get("time", null)
	var vals: Variant = hourly.get("sea_level_height_msl", null)
	if not (times is Array) or not (vals is Array) or (times as Array).size() < 2:
		return {"ok": false, "reason": "no sea_level_height_msl"}
	var t0 := iso_to_j2000_h(str((times as Array)[0]))
	var t1 := iso_to_j2000_h(str((times as Array)[1]))
	var v := PackedFloat64Array()
	var good := 0
	for x in vals:
		if x == null:
			v.append(NAN)
		else:
			v.append(float(x))
			good += 1
	if good < 24:
		return {"ok": false, "reason": "the model has no sea level here (inland or a closed sea)"}
	return {"ok": true, "t0": t0, "step_h": t1 - t0, "v": v,
		"lat": float((d as Dictionary).get("latitude", 0.0)), "lon": float((d as Dictionary).get("longitude", 0.0))}


## "2026-06-01T00:00" (UTC) → hours since J2000.0.
static func iso_to_j2000_h(s: String) -> float:
	var p := s.replace("T", " ").replace("Z", "").split(" ")
	var ymd := p[0].split("-")
	var hm := p[1].split(":") if p.size() > 1 else PackedStringArray(["0", "0"])
	var y := int(ymd[0])
	var m := int(ymd[1])
	var dd := int(ymd[2])
	var dim := [31, 29 if TwlModel._is_leap(y) else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	var doy := dd
	for k in m - 1:
		doy += int(dim[k])
	var days := TwlModel._days_before_year(y) + doy - 1
	var hours := float(days) * 24.0 + float(int(hm[0])) + float(int(hm[1])) / 60.0
	return hours - TwlModel.J2000_ABS_H


# ------------------------------------------------------------------- waves

## The sea state (F-005 Phase 2): swell and wind sea, height (m), mean period
## (s) and the direction they come FROM (°), hourly, for a date range (the
## default model starts 2021-10-01, see WAVE_MODEL_YEAR; the same endpoint
## carries the forecast a week ahead). `cell_selection=sea` takes the nearest
## sea cell, not land.
const WAVES_URL := "https://marine-api.open-meteo.com/v1/marine?latitude=%.4f&longitude=%.4f&hourly=wave_height,wave_period,wave_direction,swell_wave_height,swell_wave_period,swell_wave_direction,wind_wave_height,wind_wave_period,wind_wave_direction&timezone=GMT&start_date=%s&end_date=%s&cell_selection=sea"
const WAVE_VARS := {"hs": "wave_height", "tm": "wave_period", "dir": "wave_direction",
	"hs_s": "swell_wave_height", "tm_s": "swell_wave_period", "dir_s": "swell_wave_direction",
	"hs_w": "wind_wave_height", "tm_w": "wind_wave_period", "dir_w": "wind_wave_direction"}


static func waves_url(lat: float, lon: float, start: String, end: String) -> String:
	return WAVES_URL % [lat, lon, start, end]


## {ok, t0 (hours since J2000 UTC), v: {hs, tm, dir, hs_s, …} PackedFloat32Array
## (NAN for a missing hour), lat, lon (the sea cell used)}.
static func parse_waves(text: String) -> Dictionary:
	var d: Variant = JSON.parse_string(text) if not text.strip_edges().is_empty() else null
	if not (d is Dictionary) or not ((d as Dictionary).get("hourly", null) is Dictionary):
		return {"ok": false, "reason": "no hourly block"}
	var hourly: Dictionary = (d as Dictionary)["hourly"]
	var times: Variant = hourly.get("time", null)
	if not (times is Array) or (times as Array).is_empty():
		return {"ok": false, "reason": "no times"}
	var n := (times as Array).size()
	var v := {}
	var good := 0
	for key in WAVE_VARS:
		var src: Variant = hourly.get(WAVE_VARS[key], null)
		var arr := PackedFloat32Array()
		arr.resize(n)
		for i in n:
			var x: Variant = (src as Array)[i] if src is Array and i < (src as Array).size() else null
			arr[i] = NAN if x == null else float(x)
			if key == "hs" and x != null:
				good += 1
		v[key] = arr
	if good < 24:
		return {"ok": false, "reason": "the wave model has no sea here"}
	return {"ok": true, "t0": iso_to_j2000_h(str((times as Array)[0])), "v": v,
		"lat": float((d as Dictionary).get("latitude", 0.0)), "lon": float((d as Dictionary).get("longitude", 0.0))}


# ------------------------------------------------- waves before October 2021

## The default wave model has no hour before 2021-10-01T03:00 UTC (measured
## 2026-12-21), so 2021 is half empty and earlier years are empty. ERA5's wave
## record (ECMWF, 0.5°) has every hour from 1950 on, but only the total sea:
## height, mean period, direction. `from_era5` splits it with the wind.
const WAVE_MODEL_YEAR := 2021
const WAVE_FIRST_YEAR := 1950
const WAVES_ERA5_URL := "https://marine-api.open-meteo.com/v1/marine?latitude=%.4f&longitude=%.4f&hourly=wave_height,wave_period,wave_direction&models=era5_ocean&timezone=GMT&start_date=%s&end_date=%s&cell_selection=sea"
const WAVE_WIND_URL := "https://archive-api.open-meteo.com/v1/archive?latitude=%.4f&longitude=%.4f&hourly=wind_speed_10m,wind_direction_10m&models=era5&wind_speed_unit=ms&timezone=GMT&start_date=%s&end_date=%s&cell_selection=sea"

## The split, an ESTIMATE fitted to the default model's own swell and wind sea
## over 2023 at four places (Newport OR, 32 N 145 W, 45 N 160 W, the Gulf of
## Mexico at 28.5 N 88.5 W), each also checked with itself left out of the
## fit: wind sea height r 0.92 to 0.98, mean error 0.12 to 0.25 m. The wind is
## ERA5's own (the archive's default took 30 s a year and fitted no better).
##   wind sea height = 0.010 U^2.2, at most 0.8 of the total height; U (m/s)
##     is the wind of the last hours (a running vector mean, 3 h)
##   its mean period = 3.9 sqrt(height) (3.86 to 3.90 at all four)
##   the swell is the rest of the energy; its period 0.93 of the total's
const WIND_SEA_C := 0.010
const WIND_SEA_P := 2.2
const WIND_SEA_MAX_SHARE := 0.8
const WIND_SEA_TAU_H := 3.0
const WIND_SEA_PERIOD_K := 3.9
const SWELL_PERIOD_SHARE := 0.93


static func waves_era5_url(lat: float, lon: float, start: String, end: String) -> String:
	return WAVES_ERA5_URL % [lat, lon, start, end]


static func wave_wind_url(lat: float, lon: float, start: String, end: String) -> String:
	return WAVE_WIND_URL % [lat, lon, start, end]


## {ok, t0, speed, dir (PackedFloat32Array, NAN gaps)}: m/s and the bearing the
## wind blows FROM.
static func parse_wave_wind(text: String) -> Dictionary:
	var d: Variant = JSON.parse_string(text) if not text.strip_edges().is_empty() else null
	if not (d is Dictionary) or not ((d as Dictionary).get("hourly", null) is Dictionary):
		return {"ok": false, "reason": "no hourly block"}
	var hourly: Dictionary = (d as Dictionary)["hourly"]
	var times: Variant = hourly.get("time", null)
	var sp: Variant = hourly.get("wind_speed_10m", null)
	var di: Variant = hourly.get("wind_direction_10m", null)
	if not (times is Array) or (times as Array).is_empty() or not (sp is Array) or not (di is Array):
		return {"ok": false, "reason": "no wind"}
	var n := mini((times as Array).size(), mini((sp as Array).size(), (di as Array).size()))
	var speed := PackedFloat32Array()
	var dir := PackedFloat32Array()
	speed.resize(n)
	dir.resize(n)
	for i in n:
		speed[i] = NAN if sp[i] == null else float(sp[i])
		dir[i] = NAN if di[i] == null else float(di[i])
	return {"ok": true, "t0": iso_to_j2000_h(str((times as Array)[0])), "speed": speed, "dir": dir}


## One hour of ERA5's total sea (hs m, tm s, dir ° from) cut into swell and wind
## sea by the wind u (m/s, blowing from wind_dir °). Keeps the energy:
## hs_s² + hs_w² = hs².
static func split_sea(hs: float, tm: float, dir: float, u: float, wind_dir: float) -> Dictionary:
	var hw := minf(WIND_SEA_C * pow(maxf(u, 0.0), WIND_SEA_P), WIND_SEA_MAX_SHARE * hs)
	var e_s := hs * hs - hw * hw
	# The total's direction is the energy-weighted mean of the two.
	var a := deg_to_rad(dir)
	var b := deg_to_rad(wind_dir)
	var x := hs * hs * sin(a) - hw * hw * sin(b)
	var y := hs * hs * cos(a) - hw * hw * cos(b)
	return {"hs_s": sqrt(maxf(e_s, 0.0)), "tm_s": SWELL_PERIOD_SHARE * tm,
		"dir_s": fposmod(rad_to_deg(atan2(x, y)), 360.0) if absf(x) + absf(y) > 1e-6 else dir,
		"hs_w": hw, "tm_w": minf(WIND_SEA_PERIOD_K * sqrt(hw), tm), "dir_w": wind_dir}


## A parsed ERA5 year (parse_waves of WAVES_ERA5_URL) with its swell and wind
## sea filled in from `wind` (parse_wave_wind). An hour with no wind keeps only
## the total, which is drawn as swell.
static func from_era5(waves: Dictionary, wind: Dictionary) -> Dictionary:
	if not bool(waves.get("ok", false)) or not bool(wind.get("ok", false)):
		return waves
	var v: Dictionary = waves["v"]
	var hs: PackedFloat32Array = v["hs"]
	var tm: PackedFloat32Array = v["tm"]
	var dir: PackedFloat32Array = v["dir"]
	var speed: PackedFloat32Array = wind["speed"]
	var wdir: PackedFloat32Array = wind["dir"]
	var shift := int(round(float(waves["t0"]) - float(wind["t0"])))
	var parts := {}
	for key in ["hs_s", "tm_s", "dir_s", "hs_w", "tm_w", "dir_w"]:
		var arr := PackedFloat32Array()
		arr.resize(hs.size())
		arr.fill(NAN)
		parts[key] = arr
	var hs_s: PackedFloat32Array = parts["hs_s"]
	var tm_s: PackedFloat32Array = parts["tm_s"]
	var dir_s: PackedFloat32Array = parts["dir_s"]
	var hs_w: PackedFloat32Array = parts["hs_w"]
	var tm_w: PackedFloat32Array = parts["tm_w"]
	var dir_w: PackedFloat32Array = parts["dir_w"]
	var keep := exp(-1.0 / WIND_SEA_TAU_H)
	var wx := 0.0
	var wy := 0.0
	var started := false
	for i in hs.size():
		var j := i + shift
		if j < 0 or j >= speed.size() or is_nan(speed[j]) or is_nan(wdir[j]):
			continue
		var r := deg_to_rad(wdir[j])
		var x := speed[j] * sin(r)
		var y := speed[j] * cos(r)
		wx = keep * wx + (1.0 - keep) * x if started else x
		wy = keep * wy + (1.0 - keep) * y if started else y
		started = true
		if is_nan(hs[i]) or is_nan(tm[i]) or is_nan(dir[i]):
			continue
		var s := split_sea(hs[i], tm[i], dir[i], sqrt(wx * wx + wy * wy), fposmod(rad_to_deg(atan2(wx, wy)), 360.0))
		hs_s[i] = s["hs_s"]
		tm_s[i] = s["tm_s"]
		dir_s[i] = s["dir_s"]
		hs_w[i] = s["hs_w"]
		tm_w[i] = s["tm_w"]
		dir_w[i] = s["dir_w"]
	var out := waves.duplicate()
	out["v"] = {"hs": hs, "tm": tm, "dir": dir, "hs_s": hs_s, "tm_s": tm_s, "dir_s": dir_s,
		"hs_w": hs_w, "tm_w": tm_w, "dir_w": dir_w}
	return out


## `first` with every hour it has no height for taken whole from `older` (the
## same hours, both hourly). Either may be not ok.
static func fill_waves(first: Dictionary, older: Dictionary) -> Dictionary:
	if not bool(first.get("ok", false)):
		return older
	if not bool(older.get("ok", false)):
		return first
	var hs: PackedFloat32Array = first["v"]["hs"]
	var shift := int(round(float(first["t0"]) - float(older["t0"])))
	var n_old := (older["v"]["hs"] as PackedFloat32Array).size()
	var out := first.duplicate()
	var v := {}
	for key in WAVE_VARS:
		var a: PackedFloat32Array = (first["v"][key] as PackedFloat32Array).duplicate()
		var b: PackedFloat32Array = older["v"][key]
		for i in a.size():
			var j := i + shift
			if is_nan(hs[i]) and j >= 0 and j < n_old:
				a[i] = b[j]
		v[key] = a
	out["v"] = v
	return out


## The hours with a wave height.
static func wave_hours(waves: Dictionary) -> int:
	var n := 0
	if bool(waves.get("ok", false)):
		for x in (waves["v"]["hs"] as PackedFloat32Array):
			if not is_nan(x):
				n += 1
	return n
