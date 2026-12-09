class_name StormArchive
extends RefCounted
## Real storms a player can bring into a world (F-048 slice 10). Static, pure and autoload-free: the
## index (core/storms/data/storm_index.dat, built by tools/storms/build_storm_index.py from the SPC
## tornado database, NHC HURDAT2 and IBTrACS) is read once, and every answer is a function of it.
##
## near(lat, lon)      real storms that passed close to a place, the ones that would have brought the
##                     most wind first
## famous()            a hand list of well-known ones (StormFamous), resolved to ids in the index
## make(id, site, ..)  a StormEvent record of one, two ways:
##                       "replay"     the real track at its real place and time
##                       "transplant" the same storm moved so its strongest point near land passes
##                                    over the site at an hour of the player's choice, keeping its
##                                    direction, speed and changes of strength
##
## Ids: "tor:<minute>:<start lat e4>:<start lon e4>" (a tornado), "tc:<best-track id>" (a tropical
## cyclone), "dr:<key>" (a derecho, by hand).
##
## Placement: the real latitude and longitude become site metres (x east, z south). Close to the
## site that is GeoMath's own local frame (what the map is drawn in); far from it, an azimuthal
## equidistant projection about the site, so the distance and bearing of a storm 800 km away are
## right. The two are blended between 30 and 150 km, so there is no step. Latitudes, longitudes and
## hours are 64-bit floats all the way (never a Vector3).
##
## ESTIMATES, each said again in `notes`: a tornado's wind from its rating (the middle of the band's
## gusts); its forward speed when the record has no end time; a straight path between the two ends
## (and, with no end at all, a heading of 60 degrees); the width when it is not recorded; the radius of
## maximum wind of a hurricane when the best track has none (Willoughby et al. 2006); rain.

const PATH := "res://core/storms/data/storm_index.dat"
const R_M := 6371008.8
const KT := 0.514444
const TORNADO_KM := 40.0
const STORM_KM := 300.0
const DERECHO_KM := 150.0
## Gust at the middle of each EF band (NWS: 65-85, 86-110, 111-135, 136-165, 166-200, over 200 mph;
## EF5 taken as 210 mph), m/s. Before 2007 the same table is read for F ratings (an ESTIMATE).
const EF_GUST_MS := [33.5, 43.8, 55.0, 67.3, 81.8, 93.9]
const UNKNOWN_SPEED_MS := 13.0       # a tornado's usual ground speed, ~30 mph (an ESTIMATE)
const UNKNOWN_HEADING_DEG := 60.0    # north-east, the commonest (an ESTIMATE)
const BLEND_FROM_M := 30000.0
const BLEND_TO_M := 150000.0

static var _state := 0               # 0 not tried, 1 loaded, 2 failed
static var _meta: Dictionary = {}
static var _tor := {}                # name -> PackedInt32Array
static var _st := {}
static var _fx := {}
static var _epoch_unix := -631152000
static var _famous_ids := {}         # key -> id ("" = not in the index)


## True when the index is loaded (loads it the first time).
## A famous tornado's path passes within this of the place its entry names.
const FAMOUS_PATH_M := 30000.0


static func available() -> bool:
	if _state == 0:
		_load(FileAccess.get_file_as_bytes(PATH))
	return _state == 1


## Loads an index from its bytes (the shipped file, or a test's own). false when it does not read.
static func _load(bytes: PackedByteArray) -> bool:
	_famous_ids.clear()
	_state = 2
	if bytes.size() < 16:
		return false
	var raw := bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	if raw.size() < 16 or raw.slice(0, 4).get_string_from_ascii() != "SMS1":
		return false
	var n := int(raw.decode_u32(4))
	var j := JSON.new()
	if j.parse(raw.slice(8, 8 + n).get_string_from_utf8()) != OK or not (j.data is Dictionary):
		return false
	_meta = j.data as Dictionary
	_tor = {}
	_st = {}
	_fx = {}
	var off := 8 + n
	for sec in _meta.get("sections", []):
		var name := str((sec as Array)[0])
		var cnt := int((sec as Array)[1])
		if off + 4 * cnt > raw.size():
			return false
		var arr := raw.slice(off, off + 4 * cnt).to_int32_array()
		off += 4 * cnt
		if name.begins_with("tor_"):
			_tor[name.substr(4)] = arr
		elif name.begins_with("st_"):
			_st[name.substr(3)] = arr
		else:
			_fx[name.substr(3)] = arr
	_epoch_unix = int(_meta.get("epoch_unix", -631152000))
	_state = 1
	return true


static func counts() -> Dictionary:
	if not available():
		return {"tornadoes": 0, "storms": 0, "fixes": 0}
	return (_meta.get("counts", {}) as Dictionary).duplicate()


static func meta() -> Dictionary:
	return _meta.duplicate(true) if available() else {}


# ---- geometry -----------------------------------------------------------------

static func _wrap180(d: float) -> float:
	return fposmod(d + 180.0, 360.0) - 180.0


## Great-circle distance in metres.
static func distance_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
	var p1 := deg_to_rad(lat1)
	var p2 := deg_to_rad(lat2)
	var sdp := sin((p2 - p1) * 0.5)
	var sdl := sin(deg_to_rad(_wrap180(lon2 - lon1)) * 0.5)
	var a := sdp * sdp + cos(p1) * cos(p2) * sdl * sdl
	return R_M * 2.0 * atan2(sqrt(a), sqrt(maxf(1.0 - a, 0.0)))


## Azimuthal equidistant projection about (lat0, lon0): x east, z south, metres. The distance from
## the origin and the bearing from it are exact on a sphere.
static func aeqd(lat0: float, lon0: float, lat: float, lon: float) -> Vector2:
	var p1 := deg_to_rad(lat0)
	var p2 := deg_to_rad(lat)
	var dl := deg_to_rad(_wrap180(lon - lon0))
	var c := distance_m(lat0, lon0, lat, lon) / R_M
	var th := atan2(sin(dl) * cos(p2), cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl))
	return Vector2(R_M * c * sin(th), -R_M * c * cos(th))


## Site metres of a place (see the file header): GeoMath's frame near the origin, aeqd far from it.
static func local_m(lat0: float, lon0: float, lat: float, lon: float) -> Vector2:
	var a := aeqd(lat0, lon0, lat, lon)
	var w := smoothstep(BLEND_FROM_M, BLEND_TO_M, a.length())
	if w >= 1.0:
		return a
	var geo := GeoMath.lonlat_to_local_m(lat, _wrap180(lon - lon0) + lon0, lat0, lon0)
	return geo.lerp(a, w)


# ---- words --------------------------------------------------------------------

static func rating_word(mag: int, year: int) -> String:
	if mag < 0:
		return I18n.t("Unrated")
	return ("EF%d" if year >= 2007 else "F%d") % mini(mag, 5)


static func tornado_gust_ms(mag: int) -> float:
	return float(EF_GUST_MS[clampi(mag, 0, 5)])


static func storm_word(peak_kt: int) -> String:
	return I18n.t(StormPlan.category_word(StormPlan.category(float(peak_kt) * KT)))


static func _title(name: String) -> String:
	return name.substr(0, 1).to_upper() + name.substr(1).to_lower() if not name.is_empty() else ""


static func _clock_for(lon: float, opts: Dictionary) -> CelestialClock:
	var c: Variant = opts.get("clock")
	if c is CelestialClock:
		return c as CelestialClock
	var clk := CelestialClock.new()
	clk.longitude = lon
	return clk


static func _unix_of(minutes: int) -> float:
	return float(_epoch_unix) + float(minutes) * 60.0


static func _year_of(minutes: int) -> int:
	return int(Time.get_datetime_dict_from_unix_time(int(_unix_of(minutes))).get("year", 1950))


static func _minutes_of_date(date: String) -> int:
	return int((Time.get_unix_time_from_datetime_string(date + "T00:00:00") - float(_epoch_unix)) / 60.0)


# ---- tornadoes ----------------------------------------------------------------

## Distance (km) from the origin to the segment a-b (both in km), and how far along it the nearest point is.
static func _seg_dist(ax: float, ay: float, bx: float, by: float) -> Vector2:
	var dx := bx - ax
	var dy := by - ay
	var l2 := dx * dx + dy * dy
	var f := 0.0
	if l2 > 1e-12:
		f = clampf(-(ax * dx + ay * dy) / l2, 0.0, 1.0)
	var px := ax + dx * f
	var py := ay + dy * f
	return Vector2(sqrt(px * px + py * py), f)


static func _tor_row(i: int, d_km: float, f: float, clock: CelestialClock) -> Dictionary:
	var t0: int = (_tor["t"] as PackedInt32Array)[i]
	var mag: int = (_tor["mag"] as PackedInt32Array)[i]
	var wid: int = (_tor["wid"] as PackedInt32Array)[i]
	var dur: int = (_tor["dur"] as PackedInt32Array)[i]
	var year := _year_of(t0)
	var gust := tornado_gust_ms(mag)
	var radius := clampf(_tor_width_m(mag, wid) * 0.5, 25.0, 1300.0)
	var rm := StormEvent.vortex_rm(radius, gust)
	var u0 := _unix_of(t0)
	var uc := u0 + f * float(dur) * 60.0
	var date := SiteTime.format_abs(clock, SiteTime.unix_to_site_abs(clock, uc))
	return {"id": tor_id(i), "kind": "tornado", "name": I18n.f("{r} tornado", {"r": rating_word(mag, year)}),
		"date": date, "year": year, "strength": rating_word(mag, year), "mag": mag,
		"closest_km": d_km, "est_wind_ms": StormEvent.vortex_vt(maxf(d_km * 1000.0, rm), rm, gust),
		"peak_ms": gust, "unix_start": u0, "unix_closest": uc,
		"abs_h": SiteTime.unix_to_site_abs(clock, uc), "length_km": float((_tor["len"] as PackedInt32Array)[i]) / 100.0,
		"fatalities": (_tor["fat"] as PackedInt32Array)[i]}


## Width in metres: the record's, else a guess from the rating (an ESTIMATE).
static func _tor_width_m(mag: int, wid_m: int) -> float:
	return float(wid_m) if wid_m > 0 else 50.0 + 70.0 * float(maxi(mag, 0))


static func tor_id(i: int) -> String:
	return "tor:%d:%d:%d" % [(_tor["t"] as PackedInt32Array)[i], (_tor["slat"] as PackedInt32Array)[i], (_tor["slon"] as PackedInt32Array)[i]]


## The index of a tornado id, -1 when it is not there.
static func tor_index(id: String) -> int:
	if not available() or not id.begins_with("tor:"):
		return -1
	var p := id.split(":")
	if p.size() != 4:
		return -1
	var t := p[1].to_int()
	var sl := p[2].to_int()
	var so := p[3].to_int()
	var ts: PackedInt32Array = _tor["t"]
	var i := ts.bsearch(t)
	while i < ts.size() and ts[i] == t:
		if (_tor["slat"] as PackedInt32Array)[i] == sl and (_tor["slon"] as PackedInt32Array)[i] == so:
			return i
		i += 1
	return -1


## Every tornado whose path comes within `km` of the place: [[index, closest km, how far along the
## path the closest point is]], in index order.
static func _tor_hits(lat: float, lon: float, km: float) -> Array:
	var out: Array = []
	var slat: PackedInt32Array = _tor["slat"]
	var slon: PackedInt32Array = _tor["slon"]
	var elat: PackedInt32Array = _tor["elat"]
	var elon: PackedInt32Array = _tor["elon"]
	var coslat := maxf(cos(deg_to_rad(lat)), 0.2)
	var dlat := km / 110.0 * 1e4
	var dlon := km / (111.32 * coslat) * 1e4
	var lat_e4 := lat * 1e4
	var lon_e4 := lon * 1e4
	var kx := 111.32 * coslat
	for i in slat.size():
		var a: int = slat[i]
		var b: int = elat[i]
		if a < b:
			if lat_e4 < a - dlat or lat_e4 > b + dlat:
				continue
		elif lat_e4 < b - dlat or lat_e4 > a + dlat:
			continue
		var c: int = slon[i]
		var d: int = elon[i]
		if c < d:
			if lon_e4 < c - dlon or lon_e4 > d + dlon:
				continue
		elif lon_e4 < d - dlon or lon_e4 > c + dlon:
			continue
		var r := _seg_dist((float(c) / 1e4 - lon) * kx, (float(a) / 1e4 - lat) * 110.57,
			(float(d) / 1e4 - lon) * kx, (float(b) / 1e4 - lat) * 110.57)
		if r.x <= km:
			out.append([i, r.x, r.y])
	return out


static func _near_tornadoes(lat: float, lon: float, km: float, clock: CelestialClock, out: Array) -> void:
	for h: Array in _tor_hits(lat, lon, km):
		out.append(_tor_row(int(h[0]), float(h[1]), float(h[2]), clock))


## Light rows of the tornadoes whose path comes within `km` of a place (no dates formatted, so a
## thousand of them cost milliseconds): [{id, i, d_km, f, year, unix_closest, length_km, mag, width_m}].
## For counting (StormRates); a full row of one is tornado_row().
static func tornado_hits(lat: float, lon: float, km: float) -> Array:
	var out: Array = []
	if not available() or not (is_finite(lat) and is_finite(lon)):
		return out
	var ts: PackedInt32Array = _tor["t"]
	var dur: PackedInt32Array = _tor["dur"]
	for h: Array in _tor_hits(lat, lon, km):
		var i := int(h[0])
		out.append({"id": tor_id(i), "i": i, "d_km": float(h[1]), "f": float(h[2]), "year": _year_of(ts[i]),
			"unix_closest": _unix_of(ts[i]) + float(h[2]) * float(dur[i]) * 60.0,
			"length_km": float((_tor["len"] as PackedInt32Array)[i]) / 100.0,
			"mag": (_tor["mag"] as PackedInt32Array)[i], "width_m": (_tor["wid"] as PackedInt32Array)[i]})
	return out


## The full row (what near() gives) of a hit from tornado_hits().
static func tornado_row(hit: Dictionary, clock: CelestialClock) -> Dictionary:
	return _tor_row(int(hit["i"]), float(hit["d_km"]), float(hit["f"]), clock)


## The first and last calendar year the index holds tornadoes for, as Vector2i(first, last).
static func tornado_years() -> Vector2i:
	if not available():
		return Vector2i(0, 0)
	var ts: PackedInt32Array = _tor["t"]
	if ts.is_empty():
		return Vector2i(0, 0)
	return Vector2i(_year_of(ts[0]), _year_of(ts[ts.size() - 1]))


## The last calendar year of any fix of any tropical cyclone in the index.
static func storm_last_year() -> int:
	if not available():
		return 0
	var ft: PackedInt32Array = _fx["t"]
	var best := 0
	for k in (_st["first"] as PackedInt32Array).size():
		var last: int = (_st["first"] as PackedInt32Array)[k] + (_st["n"] as PackedInt32Array)[k] - 1
		best = maxi(best, ft[last])
	return _year_of(best)


# ---- tropical cyclones --------------------------------------------------------

static func storm_id(k: int) -> String:
	return "tc:" + str((_meta["storm_id"] as Array)[k])


static func storm_index(id: String) -> int:
	if not available() or not id.begins_with("tc:"):
		return -1
	return (_meta["storm_id"] as Array).find(id.substr(3))


## A hurricane's wind (m/s) here for the ranking: Holland's profile at the distance, from the
## strongest sustained wind and the radius of maximum wind at the closest fix.
static func _tc_wind_at(d_m: float, kt: float, rm_m: float) -> float:
	var v := maxf(kt * KT, 1.0)
	return StormEvent.hur_vt(maxf(d_m, rm_m), rm_m, v, 1.5)


## Radius of maximum wind, metres: the fix's own (nautical miles), else Willoughby et al. 2006,
## 46.4 exp(-0.0155 V + 0.0169 lat) km with V in m/s (an ESTIMATE).
static func rmw_m(rmw_nmi: int, kt: int, lat: float) -> float:
	if rmw_nmi > 0:
		return float(rmw_nmi) * 1852.0
	return 46400.0 * exp(-0.0155 * float(kt) * KT + 0.0169 * absf(lat))


static func _storm_name(k: int, t0: int) -> String:
	var nm := str((_meta["storm_name"] as Array)[k])
	if nm.is_empty():
		return I18n.f("Unnamed storm of {y}", {"y": _year_of(t0)})
	return _title(nm)


static func _storm_row(k: int, d_km: float, f: float, seg: int, clock: CelestialClock) -> Dictionary:
	var first: int = (_st["first"] as PackedInt32Array)[k]
	var n: int = (_st["n"] as PackedInt32Array)[k]
	var peak: int = (_st["peak"] as PackedInt32Array)[k]
	var ft: PackedInt32Array = _fx["t"]
	var fk: PackedInt32Array = _fx["kt"]
	var fr: PackedInt32Array = _fx["rmw"]
	var fl: PackedInt32Array = _fx["lat"]
	var i0 := first + seg
	var i1 := mini(i0 + 1, first + n - 1)
	var kt_here := lerpf(float(fk[i0]), float(fk[i1]), f)
	var rm := rmw_m(fr[i0], fk[i0], float(fl[i0]) / 100.0)
	var uc := _unix_of(ft[i0]) + f * float(ft[i1] - ft[i0]) * 60.0
	var t0: int = ft[first]
	var date := SiteTime.format_abs(clock, SiteTime.unix_to_site_abs(clock, uc))
	return {"id": storm_id(k), "kind": "hurricane", "name": _storm_name(k, t0), "date": date,
		"year": _year_of(t0), "strength": storm_word(peak), "peak_kt": peak, "closest_km": d_km,
		"est_wind_ms": _tc_wind_at(d_km * 1000.0, kt_here, rm), "peak_ms": float(peak) * KT,
		"unix_start": _unix_of(t0), "unix_closest": uc, "abs_h": SiteTime.unix_to_site_abs(clock, uc),
		"basin": str((_meta["storm_basin"] as Array)[k])}


static func _near_storms(lat: float, lon: float, km: float, clock: CelestialClock, out: Array) -> void:
	var latmin: PackedInt32Array = _st["latmin"]
	var latmax: PackedInt32Array = _st["latmax"]
	var lonmin: PackedInt32Array = _st["lonmin"]
	var lonmax: PackedInt32Array = _st["lonmax"]
	var first_a: PackedInt32Array = _st["first"]
	var n_a: PackedInt32Array = _st["n"]
	var coslat := maxf(cos(deg_to_rad(lat)), 0.2)
	var dlat := km / 110.0 * 100.0
	var dlon := km / (111.32 * coslat)
	var lat_e2 := lat * 100.0
	var fl: PackedInt32Array = _fx["lat"]
	var fo: PackedInt32Array = _fx["lon"]
	for k in latmin.size():
		if lat_e2 < latmin[k] - dlat or lat_e2 > latmax[k] + dlat:
			continue
		var mid := 0.5 * float(lonmin[k] + lonmax[k]) / 100.0
		var hw := 0.5 * float(lonmax[k] - lonmin[k]) / 100.0
		if absf(_wrap180(mid - lon)) > hw + dlon:
			continue
		var first: int = first_a[k]
		var n: int = n_a[k]
		var best := INF
		var best_f := 0.0
		var best_seg := 0
		var prev := aeqd(lat, lon, float(fl[first]) / 100.0, float(fo[first]) / 100.0)
		if n == 1:
			best = prev.length()
		for s in n - 1:
			var cur := aeqd(lat, lon, float(fl[first + s + 1]) / 100.0, float(fo[first + s + 1]) / 100.0)
			var r := _seg_dist(prev.x * 0.001, prev.y * 0.001, cur.x * 0.001, cur.y * 0.001)
			if r.x < best:
				best = r.x
				best_f = r.y
				best_seg = s
			prev = cur
		if best <= km:
			out.append(_storm_row(k, best, best_f, best_seg, clock))


# ---- derechos (by hand) -------------------------------------------------------

static func _derecho_points(key: String, clock: CelestialClock) -> Array:
	var d: Dictionary = StormFamous.DERECHOS.get(key, {})
	var out: Array = []
	for p in d.get("points", []):
		var u := Time.get_unix_time_from_datetime_string(str((p as Array)[0]) + ":00")
		out.append([SiteTime.unix_to_site_abs(clock, u), float((p as Array)[1]), float((p as Array)[2]), u])
	return out


static func _near_derechos(lat: float, lon: float, km: float, clock: CelestialClock, out: Array) -> void:
	for e: Dictionary in StormFamous.LIST:
		if str(e["kind"]) != "derecho":
			continue
		var key := str(e["key"])
		var pts := _derecho_points(key, clock)
		var best := INF
		var bf := 0.0
		var bs := 0
		for s in pts.size() - 1:
			var a := aeqd(lat, lon, float((pts[s] as Array)[1]), float((pts[s] as Array)[2]))
			var b := aeqd(lat, lon, float((pts[s + 1] as Array)[1]), float((pts[s + 1] as Array)[2]))
			var r := _seg_dist(a.x * 0.001, a.y * 0.001, b.x * 0.001, b.y * 0.001)
			if r.x < best:
				best = r.x
				bf = r.y
				bs = s
		if best <= km:
			var d: Dictionary = StormFamous.DERECHOS[key]
			var uc := lerpf(float((pts[bs] as Array)[3]), float((pts[bs + 1] as Array)[3]), bf)
			out.append({"id": "dr:" + key, "kind": "derecho", "name": str(e["name"]),
				"date": SiteTime.format_abs(clock, SiteTime.unix_to_site_abs(clock, uc)),
				"year": int(Time.get_datetime_dict_from_unix_time(int(uc)).get("year", 2000)),
				"strength": I18n.f("Gusts to {g}", {"g": UnitsPref.speed(float(d["gust_ms"]))}),
				"closest_km": best, "est_wind_ms": float(d["peak_ms"]) * clampf(1.2 - best / km, 0.1, 1.0),
				"peak_ms": float(d["peak_ms"]), "unix_start": float((pts[0] as Array)[3]), "unix_closest": uc,
				"abs_h": SiteTime.unix_to_site_abs(clock, uc)})


## Real storms that passed near (lat, lon), the ones that would have brought the most wind first:
## [{id, kind, name, date (the site's own clock), year, strength, closest_km, est_wind_ms, peak_ms,
## unix_start, unix_closest, abs_h}]. opts: tornado_km 40, storm_km 300, limit 60, kind ("" = all),
## clock (a CelestialClock; else one for the site's longitude).
static func near(lat: float, lon: float, opts: Dictionary = {}) -> Array:
	var out: Array = []
	if not available() or not (is_finite(lat) and is_finite(lon)):
		return out
	var clock := _clock_for(lon, opts)
	var kind := str(opts.get("kind", ""))
	if kind.is_empty() or kind == "tornado":
		_near_tornadoes(lat, lon, float(opts.get("tornado_km", TORNADO_KM)), clock, out)
	if kind.is_empty() or kind == "hurricane":
		_near_storms(lat, lon, float(opts.get("storm_km", STORM_KM)), clock, out)
	if kind.is_empty() or kind == "derecho":
		_near_derechos(lat, lon, float(opts.get("derecho_km", DERECHO_KM)), clock, out)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if absf(float(a["est_wind_ms"]) - float(b["est_wind_ms"])) > 0.05:
			return float(a["est_wind_ms"]) > float(b["est_wind_ms"])
		return float(a["closest_km"]) < float(b["closest_km"]))
	var lim := int(opts.get("limit", 60))
	if out.size() > lim:
		out.resize(lim)
	return out


# ---- the famous list ----------------------------------------------------------

## The index id of a famous entry, "" when the index does not hold it.
static func resolve(entry: Dictionary) -> String:
	var key := str(entry.get("key", ""))
	if _famous_ids.has(key):
		return str(_famous_ids[key])
	var id := ""
	match str(entry.get("kind", "")):
		"derecho":
			id = "dr:" + key if StormFamous.DERECHOS.has(key) else ""
		"tornado":
			id = _find_tornado(str(entry["date"]), float(entry["lat"]), float(entry["lon"]))
		"hurricane":
			id = _find_storm(str(entry["storm"]), int(entry["year"]))
	if available():
		_famous_ids[key] = id
	return id


## The strongest, then longest, tornado of the UTC day (+-1) with its start within 250 km of a point.
static func _find_tornado(date: String, lat: float, lon: float) -> String:
	if not available():
		return ""
	var m0 := _minutes_of_date(date)
	var ts: PackedInt32Array = _tor["t"]
	var i := ts.bsearch(m0 - 1440)
	var best := -1
	var best_key := -1.0
	while i < ts.size() and ts[i] <= m0 + 2880:
		var la := float((_tor["slat"] as PackedInt32Array)[i]) / 1e4
		var lo := float((_tor["slon"] as PackedInt32Array)[i]) / 1e4
		# Its path has to come by the place: a big outbreak has several strong ones the same day.
		var s0 := local_m(lat, lon, la, lo)
		var e0 := local_m(lat, lon, float((_tor["elat"] as PackedInt32Array)[i]) / 1e4, float((_tor["elon"] as PackedInt32Array)[i]) / 1e4)
		if _seg_dist(s0.x, s0.y, e0.x, e0.y).x <= FAMOUS_PATH_M:
			var key := float((_tor["mag"] as PackedInt32Array)[i]) * 1000.0 + float((_tor["len"] as PackedInt32Array)[i]) / 100.0
			if key > best_key:
				best_key = key
				best = i
		i += 1
	return tor_id(best) if best >= 0 else ""


static func _find_storm(name: String, year: int) -> String:
	if not available():
		return ""
	var names: Array = _meta["storm_name"]
	var first_a: PackedInt32Array = _st["first"]
	var peaks: PackedInt32Array = _st["peak"]
	var ft: PackedInt32Array = _fx["t"]
	var best := -1
	var best_key := -1
	for k in names.size():
		if str(names[k]) != name:
			continue
		var y := _year_of(ft[first_a[k]])
		if y != year and y != year - 1:
			continue
		# The year it is named for first, then the strongest.
		var key := (100000 if y == year else 0) + peaks[k]
		if key > best_key:
			best_key = key
			best = k
	return storm_id(best) if best >= 0 else ""


## The hand list as rows: {id ("" = not in the index), key, kind, name, blurb, found, and for a found
## one date (UTC day on the site's clock is not known without a site: this is the UTC date), strength,
## peak_ms}.
static func famous(opts: Dictionary = {}) -> Array:
	var out: Array = []
	var clock := _clock_for(float(opts.get("lon", 0.0)), opts)
	for e: Dictionary in StormFamous.LIST:
		var id := resolve(e)
		var row := {"id": id, "key": str(e["key"]), "kind": str(e["kind"]), "name": I18n.t(str(e["name"])),
			"blurb": I18n.t(str(e["blurb"])), "found": not id.is_empty(), "date": "", "strength": "", "peak_ms": 0.0,
			"est_wind_ms": 0.0, "closest_km": INF}
		if not id.is_empty():
			var s := summary_of(id, clock)
			for k: String in ["date", "strength", "peak_ms", "year"]:
				if s.has(k):
					row[k] = s[k]
		out.append(row)
	if not str(opts.get("search", "")).strip_edges().is_empty():
		var q := str(opts["search"]).to_lower()
		out = out.filter(func(r: Dictionary) -> bool: return (str(r["name"]) + " " + str(r["blurb"])).to_lower().contains(q))
	return out


## A storm's own row (no place involved): {id, kind, name, date, year, strength, peak_ms, unix_start}.
static func summary_of(id: String, clock: CelestialClock) -> Dictionary:
	if not available():
		return {}
	if id.begins_with("tor:"):
		var i := tor_index(id)
		return _tor_row(i, 0.0, 0.0, clock) if i >= 0 else {}
	if id.begins_with("tc:"):
		var k := storm_index(id)
		# Dated by its strongest landfall, the day people remember, not the day it formed at sea.
		return _storm_row(k, 0.0, 0.0, _anchor_fix(k) - int((_st["first"] as PackedInt32Array)[k]), clock) if k >= 0 else {}
	if id.begins_with("dr:"):
		var key := id.substr(3)
		for e: Dictionary in StormFamous.LIST:
			if str(e["key"]) == key and str(e["kind"]) == "derecho":
				var d: Dictionary = StormFamous.DERECHOS[key]
				var pts := _derecho_points(key, clock)
				return {"id": id, "kind": "derecho", "name": str(e["name"]),
					"date": SiteTime.format_abs(clock, float((pts[0] as Array)[0])), "year": 0,
					"strength": I18n.f("Gusts to {g}", {"g": UnitsPref.speed(float(d["gust_ms"]))}),
					"peak_ms": float(d["peak_ms"]), "unix_start": float((pts[0] as Array)[3])}
	return {}


# ---- records ------------------------------------------------------------------

## A StormEvent record of a real storm, and what to tell the player about it. site = {lat, lon};
## opts = {mode "replay" | "transplant" (default replay), arrives_abs_h (transplant: the hour the
## strongest point is over the site), site_xz (Vector2, the site's place on the map, default 0, 0),
## clock (CelestialClock), name (what to call a moved tornado), anchor {lat, lon} (transplant: the point that goes over the site)}.
## Returns {ok, error, record, notes (plain sentences), row}.
static func make(id: String, site: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var fail := func(msg: String) -> Dictionary: return {"ok": false, "error": msg, "record": {}, "notes": [], "row": {}}
	if not available():
		return fail.call(I18n.t("The storm index is missing."))
	if not (is_finite(float(site.get("lat", NAN))) and is_finite(float(site.get("lon", NAN)))):
		return fail.call(I18n.t("The site has no place."))
	var mode := str(opts.get("mode", "replay"))
	if mode != "replay" and mode != "transplant" and mode != "analog":
		return fail.call(I18n.t("Unknown way to place it."))
	if mode == "transplant" and not is_finite(float(opts.get("arrives_abs_h", NAN))):
		return fail.call(I18n.t("Say when it should arrive."))
	var clock := _clock_for(float(site["lon"]), opts)
	var res: Dictionary
	if mode == "analog":
		# A generated storm (StormGenerator): the real one's own shape, moved in time and a little in place.
		# Made by the same two functions as a replay and a transplant, then shifted.
		if id.begins_with("tor:"):
			var o := opts.duplicate()
			o["arrives_abs_h"] = 0.0
			res = _make_tornado(id, site, "transplant", o, clock)
		elif id.begins_with("tc:"):
			res = _make_storm(id, site, "replay", opts, clock)
		else:
			return fail.call(I18n.t("Only a tornado or a tropical storm can be moved like that."))
		if not res.is_empty():
			_to_analog(res, id, opts, clock)
	elif id.begins_with("tor:"):
		res = _make_tornado(id, site, mode, opts, clock)
	elif id.begins_with("tc:"):
		res = _make_storm(id, site, mode, opts, clock)
	elif id.begins_with("dr:"):
		res = _make_derecho(id, site, mode, opts, clock)
	else:
		return fail.call(I18n.t("That is not a storm in the index."))
	if res.is_empty():
		return fail.call(I18n.t("That storm is not in the index."))
	var rec := StormEvent.clean(res["record"])
	if rec.is_empty():
		return fail.call(I18n.t("That storm could not be made into a record."))
	res["record"] = rec
	res["ok"] = true
	res["error"] = ""
	return res


## Turns a record made by _make_tornado (transplant, arrives at hour 0) or _make_storm (replay) into a
## GENERATED one. opts: shift_h (hours added to the REAL time of the event: a tornado's start, a
## storm's own hours), miss_m (a tornado: how far to the right of its direction of travel its path
## runs from the site, negative = left), offset (a storm: Vector2 metres added to every point), id,
## label. A tornado's path direction, length, width, rating and speed stay the real one's.
static func _to_analog(res: Dictionary, id: String, opts: Dictionary, clock: CelestialClock) -> void:
	var rec: Dictionary = res["record"]
	var tr: Array = rec["track"]
	var dt := float(opts.get("shift_h", 0.0))
	var d := Vector2.ZERO
	if id.begins_with("tor:"):
		var i := tor_index(id)
		var real_start := SiteTime.unix_to_site_abs(clock, _unix_of((_tor["t"] as PackedInt32Array)[i]))
		dt = real_start + dt - float((tr[1] as Array)[0])
		var along := Vector2(float((tr[2] as Array)[1]) - float((tr[1] as Array)[1]),
			float((tr[2] as Array)[2]) - float((tr[1] as Array)[2])).normalized()
		d = Vector2(-along.y, along.x) * float(opts.get("miss_m", 0.0))
	else:
		d = opts.get("offset", Vector2.ZERO)
	for p: Array in tr:
		p[0] = float(p[0]) + dt
		p[1] = float(p[1]) + d.x
		p[2] = float(p[2]) + d.y
	for p: Array in rec.get("life", []):
		p[0] = float(p[0]) + dt
	rec["source"] = "generated"
	if opts.has("id"):
		rec["id"] = str(opts["id"])
	if opts.has("label"):
		rec["label"] = str(opts["label"])
	res["notes"] = [I18n.t("Based on a real storm of the records: its size, speed and path are its own.")]


## Just the record ({} when it cannot be made).
static func record(id: String, site: Dictionary, opts: Dictionary = {}) -> Dictionary:
	return make(id, site, opts)["record"]


static func _origin(site: Dictionary, mode: String, anchor_lat: float, anchor_lon: float) -> Vector2:
	return Vector2(anchor_lat if mode == "transplant" else float(site["lat"]),
		anchor_lon if mode == "transplant" else float(site["lon"]))


## Where the record's hours go: replay = the real instant on the site's clock; transplant = shifted
## so `real_anchor_h` becomes the hour the player asked for.
static func _hour(real_h: float, mode: String, real_anchor_h: float, opts: Dictionary) -> float:
	if mode == "transplant":
		return real_h - real_anchor_h + float(opts["arrives_abs_h"])
	return real_h


static func _seed_of(id: String) -> int:
	return absi(hash(id)) % 100000


static func _make_tornado(id: String, site: Dictionary, mode: String, opts: Dictionary, clock: CelestialClock) -> Dictionary:
	var i := tor_index(id)
	if i < 0:
		return {}
	var slat := float((_tor["slat"] as PackedInt32Array)[i]) / 1e4
	var slon := float((_tor["slon"] as PackedInt32Array)[i]) / 1e4
	var elat := float((_tor["elat"] as PackedInt32Array)[i]) / 1e4
	var elon := float((_tor["elon"] as PackedInt32Array)[i]) / 1e4
	var mag: int = (_tor["mag"] as PackedInt32Array)[i]
	var len_m := float((_tor["len"] as PackedInt32Array)[i]) * 10.0
	var wid: int = (_tor["wid"] as PackedInt32Array)[i]
	var dur: int = (_tor["dur"] as PackedInt32Array)[i]
	var t0: int = (_tor["t"] as PackedInt32Array)[i]
	var notes: Array = []
	var year := _year_of(t0)
	var gust := tornado_gust_ms(mag)
	notes.append(I18n.f("Rated {r}; its wind is taken as {w}, the middle of that rating.", {"r": rating_word(mag, year), "w": UnitsPref.speed(gust)}) if mag >= 0
		else I18n.f("It was never rated; its wind is taken as {w}, an EF0.", {"w": UnitsPref.speed(gust)}))
	if wid <= 0:
		notes.append(I18n.t("Its width was not recorded; it is guessed from its rating."))
	var have_end := elat != slat or elon != slon
	var org := _origin(site, mode, (slat + elat) * 0.5, (slon + elon) * 0.5)
	var xz0: Vector2 = opts.get("site_xz", Vector2.ZERO)
	var s := local_m(org.x, org.y, slat, slon)
	var e := local_m(org.x, org.y, elat, elon)
	if not have_end:
		var hd := deg_to_rad(UNKNOWN_HEADING_DEG)
		e = s + Vector2(sin(hd), -cos(hd)) * maxf(len_m, 500.0)
		notes.append(I18n.t("Its end point was not recorded; it is drawn heading north-east for its recorded length."))
	var chord := (e - s).length()
	var dir := ((e - s) / chord) if chord > 1.0 else Vector2(1.0, 0.0)
	chord = maxf(chord, 500.0)
	e = s + dir * chord
	var v := UNKNOWN_SPEED_MS
	if dur > 0:
		v = clampf(chord / (float(dur) * 60.0), 3.0, 30.0)
	else:
		notes.append(I18n.f("Its end time was not recorded; it is taken to move at {v}.", {"v": UnitsPref.speed(v)}))
	var h0 := SiteTime.unix_to_site_abs(clock, _unix_of(t0))
	var h1 := h0 + chord / v / 3600.0
	var mid_h := 0.5 * (h0 + h1)
	var shift := Vector2.ZERO
	if mode == "transplant":
		shift = -(s + e) * 0.5
		notes.append(I18n.t("Moved here: the middle of its path goes over the site."))
	var reach := float((StormEvent.KINDS["tornado"] as Dictionary)["reach_m"])
	var dr := reach / v / 3600.0
	var tr: Array = []
	var pts: Array = [[h0 - dr, s - dir * reach], [h0, s], [h1, e], [h1 + dr, e + dir * reach]]
	for p in pts:
		var q: Vector2 = (p[1] as Vector2) + shift + xz0
		tr.append([_hour(float(p[0]), mode, mid_h, opts), q.x, q.y])
	var rec := {"kind": "tornado", "source": mode, "track": tr, "radius_m": _tor_width_m(mag, wid) * 0.5,
		"peak_ms": gust, "path_m": clampf(chord, 500.0, 200000.0), "seed": _seed_of(id),
		"south": float(site["lat"]) < 0.0,
		"id": "%s#%s" % [id, "r" if mode == "replay" else "t%d" % int(floorf(float(opts["arrives_abs_h"])))],
		"label": I18n.f("{r} tornado, {d}", {"r": rating_word(mag, year),
			"d": SiteTime.format_abs(clock, h0).substr(0, 10)}) if mode == "replay"
			else I18n.f("{n} (moved here)", {"n": str(opts.get("name", I18n.f("{r} tornado", {"r": rating_word(mag, year)})))})}
	_merge_record_defaults(rec, "tornado")
	notes.append(I18n.t("The rain is a guess."))
	return {"record": rec, "notes": notes, "row": _tor_row(i, 0.0, 0.0, clock)}


static func _merge_record_defaults(rec: Dictionary, kind: String) -> void:
	var d: Dictionary = (StormEvent.KINDS[kind] as Dictionary).get("record", {})
	for k: String in d:
		if not rec.has(k):
			rec[k] = float(d[k])


## The fix that goes over the site when a storm is moved: its strongest landfall, else its strongest.
static func _anchor_fix(k: int) -> int:
	var first: int = (_st["first"] as PackedInt32Array)[k]
	var n: int = (_st["n"] as PackedInt32Array)[k]
	var fk: PackedInt32Array = _fx["kt"]
	var fd: PackedInt32Array = _fx["land"]
	var land_i := -1
	var any_i := first
	for j in range(first, first + n):
		if fd[j] == 1 and (land_i < 0 or fk[j] > fk[land_i]):
			land_i = j
		if fk[j] > fk[any_i]:
			any_i = j
	return land_i if land_i >= 0 else any_i


static func _make_storm(id: String, site: Dictionary, mode: String, opts: Dictionary, clock: CelestialClock) -> Dictionary:
	var k := storm_index(id)
	if k < 0:
		return {}
	var first: int = (_st["first"] as PackedInt32Array)[k]
	var n: int = (_st["n"] as PackedInt32Array)[k]
	var ft: PackedInt32Array = _fx["t"]
	var fl: PackedInt32Array = _fx["lat"]
	var fo: PackedInt32Array = _fx["lon"]
	var fk: PackedInt32Array = _fx["kt"]
	var fr: PackedInt32Array = _fx["rmw"]
	var notes: Array = []
	var anchor_i := _anchor_fix(k)
	var anchor: Dictionary = opts.get("anchor", {})
	if anchor.has("lat") and mode == "transplant":
		# A chosen point: the nearest fix to it goes over the site.
		var bd := INF
		for j in range(first, first + n):
			var dd := distance_m(float(anchor["lat"]), float(anchor["lon"]), float(fl[j]) / 100.0, float(fo[j]) / 100.0)
			if dd < bd:
				bd = dd
				anchor_i = j
	var org := _origin(site, mode, float(fl[anchor_i]) / 100.0, float(fo[anchor_i]) / 100.0)
	var xz0: Vector2 = opts.get("site_xz", Vector2.ZERO)
	var anchor_h := SiteTime.unix_to_site_abs(clock, _unix_of(ft[anchor_i]))
	var tr: Array = []
	var life: Array = []
	var peak := 0.0
	var peak_rad := 0.0
	var sum_lat := 0.0
	for j in range(first, first + n):
		var la := float(fl[j]) / 100.0
		var lo := float(fo[j]) / 100.0
		var h := _hour(SiteTime.unix_to_site_abs(clock, _unix_of(ft[j])), mode, anchor_h, opts)
		var q := local_m(org.x, org.y, la, lo) + xz0
		tr.append([h, q.x, q.y])
		var v := float(fk[j]) * KT
		var rad := rmw_m(fr[j], fk[j], la)
		life.append([h, v, rad])
		sum_lat += la
		if v > peak:
			peak = v
			peak_rad = rad
	if tr.size() > StormEvent.MAX_TRACK:
		return {}
	var t0: int = ft[first]
	var name := str(opts.get("name", _storm_name(k, t0)))
	var peak_kt := (_st["peak"] as PackedInt32Array)[k]
	notes.append(I18n.f("Strongest wind {w} ({c}).",
		{"w": UnitsPref.speed(float(peak_kt) * KT), "c": I18n.t(StormPlan.category_word(StormPlan.category(float(peak_kt) * KT)))}))
	var no_rmw := 0
	for j in range(first, first + n):
		if fr[j] <= 0:
			no_rmw += 1
	if no_rmw > 0:
		notes.append(I18n.t("The size of its eyewall is worked out where it was not recorded."))
	notes.append(I18n.t("The rain is a guess."))
	if mode == "transplant":
		notes.append(I18n.t("Moved here: its strongest landfall goes over the site.") if (_fx["land"] as PackedInt32Array)[anchor_i] == 1
			else I18n.t("Moved here: its strongest point goes over the site."))
	var rec := {"kind": "hurricane", "source": mode, "track": tr, "life": life, "radius_m": peak_rad,
		"peak_ms": peak, "rain_mmh": clampf(15.0 + (peak - 18.0), 20.0, 90.0), "ramp_h": 3.0, "seed": _seed_of(id),
		"south": sum_lat / float(n) < 0.0,
		"id": "%s#%s" % [id, "r" if mode == "replay" else "t%d" % int(floorf(float(opts["arrives_abs_h"])))],
		"label": name if mode == "replay" else I18n.f("{n} (moved here)", {"n": name})}
	_merge_record_defaults(rec, "hurricane")
	rec["ramp_h"] = 3.0
	return {"record": rec, "notes": notes, "row": _storm_row(k, 0.0, 0.0, 0, clock)}


static func _make_derecho(id: String, site: Dictionary, mode: String, opts: Dictionary, clock: CelestialClock) -> Dictionary:
	var key := id.substr(3)
	if not StormFamous.DERECHOS.has(key):
		return {}
	var d: Dictionary = StormFamous.DERECHOS[key]
	var pts := _derecho_points(key, clock)
	var ai := int(d["anchor"])
	var a_lat := float((pts[ai] as Array)[1])
	var a_lon := float((pts[ai] as Array)[2])
	var org := _origin(site, mode, a_lat, a_lon)
	var xz0: Vector2 = opts.get("site_xz", Vector2.ZERO)
	var anchor_h := float((pts[ai] as Array)[0])
	var tr: Array = []
	for p in pts:
		var q := local_m(org.x, org.y, float((p as Array)[1]), float((p as Array)[2])) + xz0
		tr.append([_hour(float((p as Array)[0]), mode, anchor_h, opts), q.x, q.y])
	# Run the line on past both ends at its own speed, so its cloud never begins over the site.
	var ext := 150000.0
	var first_p: Array = tr[0]
	var second_p: Array = tr[1]
	var last_p: Array = tr[tr.size() - 1]
	var prev_p: Array = tr[tr.size() - 2]
	var d0 := Vector2(float(first_p[1]) - float(second_p[1]), float(first_p[2]) - float(second_p[2]))
	var s0 := d0.length() / maxf((float(second_p[0]) - float(first_p[0])) * 3600.0, 1.0)
	var d1 := Vector2(float(last_p[1]) - float(prev_p[1]), float(last_p[2]) - float(prev_p[2]))
	var s1 := d1.length() / maxf((float(last_p[0]) - float(prev_p[0])) * 3600.0, 1.0)
	var u0 := d0.normalized()
	var u1 := d1.normalized()
	var pre: Array = [float(first_p[0]) - ext / maxf(s0, 5.0) / 3600.0, float(first_p[1]) + u0.x * ext, float(first_p[2]) + u0.y * ext]
	var post: Array = [float(last_p[0]) + ext / maxf(s1, 5.0) / 3600.0, float(last_p[1]) + u1.x * ext, float(last_p[2]) + u1.y * ext]
	tr.insert(0, pre)
	tr.append(post)
	var notes: Array = [I18n.t(str(d["note"])),
		I18n.t("Its path and times are good to about half an hour and a few tens of km.")]
	if mode == "transplant":
		notes.append(I18n.t("Moved here: the middle of its strongest stretch goes over the site."))
	var title := ""
	for e: Dictionary in StormFamous.LIST:
		if str(e["key"]) == key:
			title = I18n.t(str(e["name"]))
	var rec := {"kind": "squall_line", "source": mode, "track": tr, "radius_m": float(d["half_len_m"]),
		"peak_ms": float(d["peak_ms"]), "rain_mmh": float(d["rain_mmh"]), "gust_ratio": float(d["gust_ms"]) / float(d["peak_ms"]),
		"ramp_h": 0.5, "seed": _seed_of(id),
		"id": "%s#%s" % [id, "r" if mode == "replay" else "t%d" % int(floorf(float(opts["arrives_abs_h"])))],
		"label": title if mode == "replay" else I18n.f("{n} (moved here)", {"n": title})}
	_merge_record_defaults(rec, "squall_line")
	return {"record": rec, "notes": notes, "row": summary_of(id, clock)}


## Where a record's numbers come from, one short line for the panel.
static func provenance(row: Dictionary) -> String:
	match str(row.get("kind", "")):
		"tornado":
			return I18n.t("Source: the Storm Prediction Center's tornado records.")
		"hurricane":
			return I18n.t("Source: best-track records (National Hurricane Center, IBTrACS).")
		"derecho":
			return I18n.t("Source: written by hand from weather service summaries.")
	return ""
