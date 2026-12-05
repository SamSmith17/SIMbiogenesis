class_name MetarStations
extends RefCounted

## The bundled station table (assets/weather/metar_stations.dat, made by
## tools/metar_stations_fetch.py from the IEM's network lists) and the nearest-
## station rule for F-042 slice 5. Pure, static, autoload-free. Coordinates are
## 64-bit floats, never a Vector2 / Vector3 (a float32 longitude is ~1 m off).

const TABLE_PATH := "res://assets/weather/metar_stations.dat"
## A station this close observes the site's sky; past FADE_END_KM it says nothing.
const FULL_KM := 25.0
const FADE_END_KM := 60.0
## Never look further than this for a station (a table in the middle of the
## ocean is not a weather report).
const MAX_KM := 200.0

static var _table: Array = []
static var _table_loaded := false


## {icao, lat, lon, elev_m, network, iem_id} rows from the CSV text. Bad rows are skipped.
static func parse_table(text: String) -> Array:
	var rows: Array = []
	var first := true
	for line_v in text.split("\n", false):
		var line := str(line_v).strip_edges()
		if line.is_empty():
			continue
		if first:
			first = false
			if line.begins_with("icao"):
				continue
		var p := line.split(",")
		if p.size() < 6:
			continue
		var la := float(p[1])
		var lo := float(p[2])
		if not is_finite(la) or not is_finite(lo) or not p[1].is_valid_float() or not p[2].is_valid_float():
			continue
		rows.append({"icao": p[0].to_upper(), "lat": la, "lon": lo, "elev_m": float(p[3]),
			"network": p[4], "iem_id": p[5].to_upper()})
	return rows


## The shipped table, read once.
static func table() -> Array:
	if not _table_loaded:
		_table_loaded = true
		var f := FileAccess.open(TABLE_PATH, FileAccess.READ)
		if f != null:
			_table = parse_table(f.get_as_text())
	return _table


## Great-circle distance in km (haversine, 64-bit).
static func distance_km(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
	var r := 6371.0088
	var p1 := deg_to_rad(lat1)
	var p2 := deg_to_rad(lat2)
	var dp := p2 - p1
	var dl := deg_to_rad(lon2 - lon1)
	var a := sin(dp * 0.5) * sin(dp * 0.5) + cos(p1) * cos(p2) * sin(dl * 0.5) * sin(dl * 0.5)
	return 2.0 * r * asin(minf(1.0, sqrt(a)))


## The row nearest (lat, lon) in `rows`, with `dist_km`; {} when none is within MAX_KM.
static func nearest(lat: float, lon: float, rows: Array) -> Dictionary:
	if not is_finite(lat) or not is_finite(lon):
		return {}
	var best := {}
	var best_d := INF
	for r in rows:
		var rr: Dictionary = r
		var d := distance_km(lat, lon, float(rr["lat"]), float(rr["lon"]))
		if d < best_d:
			best_d = d
			best = rr
	if best.is_empty() or best_d > MAX_KM:
		return {}
	var out := (best as Dictionary).duplicate()
	out["dist_km"] = best_d
	return out


## The row with this ICAO or IEM id, else {}.
static func by_icao(icao: String, rows: Array) -> Dictionary:
	var k := icao.strip_edges().to_upper()
	if k.is_empty():
		return {}
	for r in rows:
		if str((r as Dictionary)["icao"]) == k or str((r as Dictionary)["iem_id"]) == k:
			return r
	return {}


## How far to trust a report from a station `dist_km` away: 1 within 25 km,
## fading linearly to 0 at 60 km.
static func spatial_weight(dist_km: float) -> float:
	if not is_finite(dist_km):
		return 0.0
	return clampf((FADE_END_KM - dist_km) / (FADE_END_KM - FULL_KM), 0.0, 1.0)
