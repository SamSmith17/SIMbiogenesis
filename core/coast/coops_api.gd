class_name CoopsApi
extends RefCounted

## NOAA CO-OPS (Tides & Currents) metadata API, keyless — URL builders and
## parsers only, pure. https://api.tidesandcurrents.noaa.gov/mdapi/prod/
##   stations.json?type=harcon  every station with harmonic constituents
##   stations/<id>/harcon.json  amplitude (m) and phase_GMT (°) per constituent
##   stations/<id>/datums.json  MHHW, MSL, MLLW, NAVD88 … on the station datum
## Data is US Government work, public domain (credited in CREDITS.md).

const BASE := "https://api.tidesandcurrents.noaa.gov/mdapi/prod/webapi"
const STATIONS_URL := BASE + "/stations.json?type=harcon"
## Stations further than this are not used for a site's tide.
const MAX_STATION_KM := 50.0


static func harcon_url(id: String) -> String:
	return "%s/stations/%s/harcon.json?units=metric" % [BASE, id.uri_encode()]


static func datums_url(id: String) -> String:
	return "%s/stations/%s/datums.json?units=metric" % [BASE, id.uri_encode()]


## Derived products (keyless): every long-term gauge's sea-level trend in one
## list, and the NOAA 2022 sea-level-rise scenarios at one gauge.
const DP_BASE := "https://api.tidesandcurrents.noaa.gov/dpapi/prod/webapi/product"
const TRENDS_URL := DP_BASE + "/sealvltrends.json"


static func slr_url(id: String) -> String:
	return "%s/slr_projections.json?station=%s" % [DP_BASE, id.uri_encode()]


## The data API (observed water levels), keyless, at most a year a request.
const DATA_BASE := "https://api.tidesandcurrents.noaa.gov/api/prod/datagetter"


## NOAA flood thresholds (NWS and NOS minor / moderate / major) on the
## station datum.
static func floodlevels_url(id: String) -> String:
	return "%s/stations/%s/floodlevels.json?units=metric" % [BASE, id.uri_encode()]


## Verified hourly heights about MSL (GMT) between two dates "YYYYMMDD".
static func hourly_url(id: String, begin: String, end: String) -> String:
	return "%s?product=hourly_height&begin_date=%s&end_date=%s&datum=MSL&station=%s&time_zone=gmt&units=metric&format=json" % [
		DATA_BASE, begin, end, id.uri_encode()]


## The last 31 days of preliminary 6-minute water levels about MSL (GMT) —
## the weeks the verified hourly heights do not reach yet.
static func recent_url(id: String) -> String:
	return "%s?product=water_level&range=744&datum=MSL&station=%s&time_zone=gmt&units=metric&format=json" % [
		DATA_BASE, id.uri_encode()]


static func _json(text: String) -> Variant:
	if text.strip_edges().is_empty():
		return null
	return JSON.parse_string(text)


## A CO-OPS error body ({"error": {"message": …}} or {"errorMsg": …}) as a
## sentence; "" when the body is not an error.
static func parse_error(text: String) -> String:
	if text.strip_edges().is_empty():
		return "no answer"
	var d: Variant = _json(text)
	if not (d is Dictionary):
		return "not JSON"
	var dd: Dictionary = d
	if dd.get("error", null) is Dictionary:
		return str((dd["error"] as Dictionary).get("message", "error"))
	if dd.has("errorMsg"):
		return str(dd["errorMsg"])
	return ""


## [{id, name, lat, lon}] from stations.json.
static func parse_stations(text: String) -> Array:
	var out: Array = []
	var d: Variant = _json(text)
	if not (d is Dictionary) or not ((d as Dictionary).get("stations", null) is Array):
		return out
	for s_v in (d as Dictionary)["stations"]:
		if not (s_v is Dictionary):
			continue
		var s: Dictionary = s_v
		var la: Variant = s.get("lat", null)
		var lo: Variant = s.get("lng", s.get("lon", null))
		if la == null or lo == null:
			continue
		out.append({"id": str(s.get("id", "")), "name": str(s.get("name", "")),
			"state": str(s.get("state", "")), "lat": float(la), "lon": float(lo)})
	return out


## The nearest station within max_km, with `km` added; {} when none.
static func pick_station(stations: Array, lat: float, lon: float, max_km: float = MAX_STATION_KM) -> Dictionary:
	var best: Dictionary = {}
	var best_km := INF
	for s_v in stations:
		var s: Dictionary = s_v
		var km := LakeGauge.distance_km(lat, lon, float(s["lat"]), float(s["lon"]))
		if km < best_km:
			best_km = km
			best = s
	if best.is_empty() or best_km > max_km:
		return {}
	var out := best.duplicate()
	out["km"] = best_km
	return out


## [{name, amplitude, phase_GMT, speed}] from harcon.json; [] when unusable.
static func parse_harcon(text: String) -> Array:
	var d: Variant = _json(text)
	if not (d is Dictionary) or not ((d as Dictionary).get("HarmonicConstituents", null) is Array):
		return []
	var out: Array = []
	for r_v in (d as Dictionary)["HarmonicConstituents"]:
		if not (r_v is Dictionary):
			continue
		var r: Dictionary = r_v
		out.append({"name": str(r.get("name", "")), "amplitude": float(r.get("amplitude", 0.0)),
			"phase_GMT": float(r.get("phase_GMT", 0.0)), "speed": float(r.get("speed", 0.0))})
	return out


## {ok, values {MHHW, MSL, …} on the station datum, navd88_tied, epoch}.
static func parse_datums(text: String) -> Dictionary:
	var d: Variant = _json(text)
	if not (d is Dictionary) or not ((d as Dictionary).get("datums", null) is Array):
		return {"ok": false}
	var vals := {}
	for r_v in (d as Dictionary)["datums"]:
		if r_v is Dictionary and (r_v as Dictionary).get("value", null) != null:
			vals[str((r_v as Dictionary).get("name", ""))] = float((r_v as Dictionary)["value"])
	return {"ok": vals.has("MSL"), "values": vals, "navd88_tied": vals.has("NAVD88"),
		"epoch": str((d as Dictionary).get("epoch", ""))}


## MSL − NAVD88 (m): what to add to a level about MSL to put it on NAVD88
## (the 3DEP / NED datum). NAN when the station is not tied to NAVD88.
static func datum_shift(datums: Dictionary) -> float:
	var v: Dictionary = datums.get("values", {})
	if not v.has("MSL") or not v.has("NAVD88"):
		return NAN
	return float(v["MSL"]) - float(v["NAVD88"])


## A tidal datum (MHHW, MLLW …) relative to MSL (m); NAN when missing.
static func datum_about_msl(datums: Dictionary, name: String) -> float:
	var v: Dictionary = datums.get("values", {})
	if not v.has("MSL") or not v.has(name):
		return NAN
	return float(v[name]) - float(v["MSL"])
