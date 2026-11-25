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
## archive reaches 1940; the same endpoint carries the forecast a week
## ahead). `cell_selection=sea` takes the nearest sea cell, not land.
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
