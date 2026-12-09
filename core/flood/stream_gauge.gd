class_name StreamGauge
extends RefCounted
## A river's real stage from a USGS stream gauge (F-048 slice 9): pure URL builders and parsers (the
## HTTP is StreamGaugeFetch). NWIS instantaneous values, parameter 00065 "gage height, ft":
##   https://waterservices.usgs.gov/nwis/iv/?sites=<id>&parameterCd=00065&startDT=&endDT=&format=json
## The record only reaches back to 2007 for most gauges, and only the United States has them.
##
## A flood made from a gauge keeps the window's readings as hourly metres over the window's MEDIAN
## (the stand-in for "the normal level": a flood week's median is a little high, so the flood reads a
## little low; ESTIMATE). Pure, no network.

const FT_TO_M := 0.3048
const PARAM := "00065"
const IV_URL := "https://waterservices.usgs.gov/nwis/iv/?sites=%s&parameterCd=%s&startDT=%s&endDT=%s&format=json"
const SITE_URL := "https://waterservices.usgs.gov/nwis/site/?format=rdb&bBox=%.4f,%.4f,%.4f,%.4f&siteType=ST&outputDataTypeCd=iv&parameterCd=00065&seriesCatalogOutput=true"
const SEARCH_RADIUS_KM := 40.0
const NO_DATA := -999999.0
const MAX_ROWS := 360


static func site_search_url(lat: float, lon: float) -> String:
	var dlat := SEARCH_RADIUS_KM / 111.0
	var dlon := dlat / maxf(cos(deg_to_rad(lat)), 0.2)
	return SITE_URL % [lon - dlon, lat - dlat, lon + dlon, lat + dlat]


## `start` / `end` are "YYYY-MM-DD".
static func iv_url(site_id: String, start: String, end: String) -> String:
	return IV_URL % [site_id, PARAM, start + "T00:00", end + "T23:59"]


## [{id, name, lat, lon, begin, end, count}] of stream gauges with gage height, from an RDB reply.
static func parse_sites(body: String) -> Array:
	var header: PackedStringArray = []
	var saw_header := false
	var skipped := false
	var by_site := {}
	for raw in body.split("\n"):
		var line := raw.strip_edges(false, true)
		if line.is_empty() or line.begins_with("#"):
			continue
		var cols := line.split("\t")
		if not saw_header:
			header = cols
			saw_header = true
			continue
		if not skipped:
			skipped = true
			continue
		var r := {}
		for i in mini(cols.size(), header.size()):
			r[header[i]] = cols[i]
		if str(r.get("parm_cd", PARAM)) != PARAM or str(r.get("data_type_cd", "uv")) not in ["uv", "iv"]:
			continue
		var id := str(r.get("site_no", ""))
		if id.is_empty():
			continue
		var lat := str(r.get("dec_lat_va", "")).to_float()
		var lon := str(r.get("dec_long_va", "")).to_float()
		if lat == 0.0 and lon == 0.0:
			continue
		by_site[id] = {"id": id, "name": str(r.get("station_nm", "")), "lat": lat, "lon": lon,
			"begin": str(r.get("begin_date", "")), "end": str(r.get("end_date", "")),
			"count": str(r.get("count_nu", "0")).to_int()}
	return by_site.values()


static func distance_km(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
	var p1 := deg_to_rad(lat1)
	var p2 := deg_to_rad(lat2)
	var dp := p2 - p1
	var dl := deg_to_rad(lon2 - lon1)
	var a := sin(dp * 0.5) * sin(dp * 0.5) + cos(p1) * cos(p2) * sin(dl * 0.5) * sin(dl * 0.5)
	return 6371.0088 * 2.0 * atan2(sqrt(a), sqrt(1.0 - a))


## The nearest gauge within SEARCH_RADIUS_KM ({} none), with `distance_km`. With dates ("YYYY-MM-DD"),
## only one whose record covers them.
static func pick(sites: Array, lat: float, lon: float, start: String = "", end: String = "") -> Dictionary:
	var best := {}
	var best_d := INF
	for s_v in sites:
		if not (s_v is Dictionary):
			continue
		var s: Dictionary = s_v
		var b := str(s.get("begin", ""))
		var e := str(s.get("end", ""))
		if (not start.is_empty() and b > start) or (not end.is_empty() and not e.is_empty() and e < start):
			continue
		var d := distance_km(lat, lon, float(s.get("lat", 0.0)), float(s.get("lon", 0.0)))
		if d <= SEARCH_RADIUS_KM and d < best_d:
			best_d = d
			best = s.duplicate()
	if not best.is_empty():
		best["distance_km"] = best_d
	return best


## Unix seconds (UTC) of "2024-01-01T00:00:00.000-08:00"; NAN when it does not read.
static func parse_iso(text: String) -> float:
	var s := text.strip_edges()
	if s.length() < 16 or s[10] != "T":
		return NAN
	var y := s.substr(0, 4).to_int()
	var mo := s.substr(5, 2).to_int()
	var d := s.substr(8, 2).to_int()
	var h := s.substr(11, 2).to_int()
	var mi := s.substr(14, 2).to_int()
	var sec := s.substr(17, 2).to_int() if s.length() >= 19 and s[16] == ":" else 0
	if y < 1900 or mo < 1 or mo > 12 or d < 1 or d > 31:
		return NAN
	var u := float(Time.get_unix_time_from_datetime_dict({"year": y, "month": mo, "day": d, "hour": h,
		"minute": mi, "second": sec}))
	var off := 0.0
	var tail := s.substr(16)
	var sign_at := maxi(tail.rfind("-"), tail.rfind("+"))
	if sign_at >= 0 and tail.length() >= sign_at + 6:
		var sg := -1.0 if tail[sign_at] == "-" else 1.0
		off = sg * (tail.substr(sign_at + 1, 2).to_float() * 3600.0 + tail.substr(sign_at + 4, 2).to_float() * 60.0)
	return u - off


## [[unix_s, gage_height_ft], ...] in time order from an NWIS iv JSON reply; missing values
## (-999999, blanks) are left out. [] for anything that is not one.
static func parse_iv(body: String) -> Array:
	var out: Array = []
	var parser := JSON.new()
	if parser.parse(body) != OK:
		return out
	var j: Variant = parser.data
	if not (j is Dictionary):
		return out
	var v: Variant = (j as Dictionary).get("value")
	if not (v is Dictionary):
		return out
	var ts: Variant = (v as Dictionary).get("timeSeries")
	if not (ts is Array) or (ts as Array).is_empty():
		return out
	for series_v in ts as Array:
		if not (series_v is Dictionary):
			continue
		var vals: Variant = (series_v as Dictionary).get("values")
		if not (vals is Array) or (vals as Array).is_empty():
			continue
		var first: Variant = (vals as Array)[0]
		if not (first is Dictionary):
			continue
		var rows: Variant = (first as Dictionary).get("value")
		if not (rows is Array):
			continue
		for r in rows as Array:
			if not (r is Dictionary):
				continue
			var txt := str((r as Dictionary).get("value", "")).strip_edges()
			if txt.is_empty() or not (txt.is_valid_float()):
				continue
			var ft := txt.to_float()
			if not is_finite(ft) or ft <= NO_DATA + 1.0:
				continue
			var u := parse_iso(str((r as Dictionary).get("dateTime", "")))
			if not is_finite(u):
				continue
			out.append([u, ft])
		if not out.is_empty():
			break
	out.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	return out


## The readings as a flood's rows: hourly metres over the median, from the first reading.
## {ok, normal_ft, stage [[hours, m]], peak_m, start_unix, hours}. {ok: false} with fewer than 6 readings.
static func stage_rows(readings: Array) -> Dictionary:
	if readings.size() < 6:
		return {"ok": false}
	var vals := PackedFloat64Array()
	for r in readings:
		vals.append(float((r as Array)[1]))
	var sorted := vals.duplicate()
	sorted.sort()
	var normal := float(sorted[sorted.size() / 2])
	var t0 := float((readings[0] as Array)[0])
	var span_h := int(floor((float((readings.back() as Array)[0]) - t0) / 3600.0))
	var nh := mini(span_h + 1, MAX_ROWS)
	if nh < 4:
		return {"ok": false}
	var sums := PackedFloat64Array()
	sums.resize(nh)
	var cnt := PackedInt32Array()
	cnt.resize(nh)
	for r in readings:
		var k := int(floor((float((r as Array)[0]) - t0) / 3600.0))
		if k >= 0 and k < nh:
			sums[k] += float((r as Array)[1])
			cnt[k] += 1
	var hourly := PackedFloat64Array()
	hourly.resize(nh)
	var have := PackedByteArray()
	have.resize(nh)
	for k in nh:
		if cnt[k] > 0:
			hourly[k] = sums[k] / float(cnt[k])
			have[k] = 1
	for k in nh:
		if have[k] == 1:
			continue
		# A gap: a straight line between the readings either side.
		var a := k - 1
		while a >= 0 and have[a] == 0:
			a -= 1
		var b := k + 1
		while b < nh and have[b] == 0:
			b += 1
		if a >= 0 and b < nh:
			hourly[k] = lerpf(hourly[a], hourly[b], float(k - a) / float(b - a))
		elif a >= 0:
			hourly[k] = hourly[a]
		elif b < nh:
			hourly[k] = hourly[b]
	var stage: Array = []
	var peak := 0.0
	for k in nh:
		var m := maxf((hourly[k] - normal) * FT_TO_M, 0.0)
		stage.append([float(k), snappedf(m, 0.01)])
		peak = maxf(peak, m)
	return {"ok": true, "normal_ft": normal, "stage": stage, "peak_m": peak, "start_unix": t0, "hours": float(nh)}
