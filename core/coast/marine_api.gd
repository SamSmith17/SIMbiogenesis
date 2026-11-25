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
