class_name SunwardSky
extends RefCounted

## The clouds a low sun's light has to pass on its way here (F-047 slice 5): low, mid and high cover at
## four places 75 to 375 km off toward the sunrise and four toward the sunset. What makes an evening burn
## or stay grey is mostly there, not overhead. Pure; SunwardSkyService fetches, SunPath uses it.
## THE SIM NEVER READS THIS, only the sky.

enum Side { MORNING, EVENING }

const DIST_KM := [75.0, 150.0, 250.0, 375.0]
const LIVE_URL := "https://api.open-meteo.com/v1/forecast"
const PAST_URL := "https://archive-api.open-meteo.com/v1/archive"
const VARS := ["cloud_cover_low", "cloud_cover_mid", "cloud_cover_high"]
const LIVE_PAST_DAYS := 14
const LIVE_AHEAD_DAYS := 10
const FIRST_YEAR := 1940
## The reanalysis runs about this far behind today.
const PAST_LAG_DAYS := 2
const EARTH_R_KM := 6371.0


## The bearing (degrees from north, clockwise) at which the sun stands on the horizon on this day.
static func horizon_bearing_deg(lat_deg: float, day_of_year: float, side: int) -> float:
	var dec := deg_to_rad(23.44) * sin(TAU * (284.0 + day_of_year) / 365.0)
	var c := sin(dec) / maxf(cos(deg_to_rad(clampf(lat_deg, -89.0, 89.0))), 0.01)
	var rise := rad_to_deg(acos(clampf(c, -1.0, 1.0)))
	return rise if side == Side.MORNING else 360.0 - rise


## The place `km` off along a bearing, rounded to a quarter of a degree: [lat, lon].
static func place_at(lat_deg: float, lon_deg: float, bearing_deg: float, km: float) -> PackedFloat64Array:
	var la := deg_to_rad(lat_deg)
	var b := deg_to_rad(bearing_deg)
	var d := km / EARTH_R_KM
	var la2 := asin(clampf(sin(la) * cos(d) + cos(la) * sin(d) * cos(b), -1.0, 1.0))
	var lo2 := deg_to_rad(lon_deg) + atan2(sin(b) * sin(d) * cos(la), cos(d) - sin(la) * sin(la2))
	return PackedFloat64Array([snappedf(rad_to_deg(la2), 0.25), snappedf(wrapf(rad_to_deg(lo2), -180.0, 180.0), 0.25)])


## The eight places of a date: the four of the morning, then the four of the evening, nearest first.
static func places(lat_deg: float, lon_deg: float, day_of_year: float) -> Array:
	var out := []
	for side in [Side.MORNING, Side.EVENING]:
		var b := horizon_bearing_deg(lat_deg, day_of_year, side)
		for km in DIST_KM:
			out.append(place_at(lat_deg, lon_deg, b, float(km)))
	return out


static func _query(pts: Array) -> String:
	var la: PackedStringArray = []
	var lo: PackedStringArray = []
	for p: PackedFloat64Array in pts:
		la.append("%.2f" % p[0])
		lo.append("%.2f" % p[1])
	return "latitude=%s&longitude=%s&hourly=%s&timezone=GMT&timeformat=unixtime" % [",".join(la), ",".join(lo), ",".join(VARS)]


static func live_url(pts: Array) -> String:
	return "%s?%s&past_days=%d&forecast_days=%d" % [LIVE_URL, _query(pts), LIVE_PAST_DAYS, LIVE_AHEAD_DAYS]


## A whole month, or as much of it as there is by `now_unix`.
static func month_url(pts: Array, year: int, month: int, now_unix: float) -> String:
	var last := Time.get_date_dict_from_unix_time(int(now_unix) - PAST_LAG_DAYS * 86400)
	var d1 := UpperAir.days_in(year, month)
	if int(last["year"]) == year and int(last["month"]) == month:
		d1 = mini(d1, int(last["day"]))
	return "%s?%s&start_date=%04d-%02d-01&end_date=%04d-%02d-%02d" % [PAST_URL, _query(pts), year, month, year, month, d1]


## A response -> {t0, n, pts: [[low, mid, high] packed 0..1, NAN unknown] x 8}, or {}.
static func parse(text: String) -> Dictionary:
	var js := JSON.new()
	if js.parse(text) != OK or not (js.data is Array) or (js.data as Array).size() != DIST_KM.size() * 2:
		return {}
	var t0 := NAN
	var n := 0
	var pts := []
	for e in js.data:
		var hv: Variant = (e as Dictionary).get("hourly", null) if e is Dictionary else null
		if not (hv is Dictionary):
			return {}
		var times: Variant = (hv as Dictionary).get("time", null)
		if not (times is Array) or (times as Array).is_empty() or not ((times as Array)[0] is float or (times as Array)[0] is int):
			return {}
		if pts.is_empty():
			t0 = float((times as Array)[0])
			n = (times as Array).size()
		elif float((times as Array)[0]) != t0 or (times as Array).size() != n:
			return {}
		var rows := []
		for v in VARS:
			var raw: Variant = (hv as Dictionary).get(v, null)
			var arr := PackedFloat32Array()
			arr.resize(n)
			arr.fill(NAN)
			if raw is Array:
				for i in mini(n, (raw as Array).size()):
					var x: Variant = (raw as Array)[i]
					if x is float or x is int:
						arr[i] = clampf(float(x) * 0.01, 0.0, 1.0)
			rows.append(arr)
		pts.append(rows)
	return {"t0": t0, "n": n, "pts": pts}


## The way to the sun at `unix`: [Vector4(km, low, mid, high)] x 4, nearest first, or [] when any of it is unknown.
static func way_at(series: Dictionary, unix: float, side: int) -> Array:
	if series.is_empty() or not is_finite(unix):
		return []
	var f := (unix - float(series["t0"])) / 3600.0
	var i := int(floor(f))
	if i < 0 or i >= int(series["n"]):
		return []
	var j := mini(i + 1, int(series["n"]) - 1)
	var out := []
	for k in DIST_KM.size():
		var rows: Array = (series["pts"] as Array)[k + (0 if side == Side.MORNING else DIST_KM.size())]
		var c := Vector4(float(DIST_KM[k]), 0.0, 0.0, 0.0)
		for v in 3:
			var a: PackedFloat32Array = rows[v]
			var x := lerpf(a[i], a[j], f - i) if is_finite(a[j]) else a[i]
			if not is_finite(x):
				return []
			c[v + 1] = x
		out.append(c)
	return out
