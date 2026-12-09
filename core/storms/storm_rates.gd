class_name StormRates
extends RefCounted
## How often each kind of storm comes to a place, per year (F-048 slice 11). Pure, static and
## autoload-free: the input is data (a latitude, a longitude and the extreme-weather risk profile),
## so a selftest can feed it.
##
## Where the rate comes from, in this order of trust:
##   "records"   tornadoes and tropical cyclones, counted in StormArchive's index (SPC 1950-2025, NHC
##               HURDAT2 and IBTrACS). A real count, scaled to "passes within NEAR_KM of the site".
##   "warnings"  derechos, cloudbursts, floods, wildfires: the site's own National Weather Service
##               warning history (HazardRiskProfile), each kind taking a SHARE of the matching warnings,
##               because a severe thunderstorm warning is not a derecho.
##   "climate"   the same, with no warning history (outside the US): the risk LEVEL through a small table.
## Nothing known gives per_year 0 and known false, with a plain reason. Never a guess.
##
## EVERY CONSTANT BELOW IS AN ESTIMATE unless it says where it comes from; they are tuning knobs.
##
## Result: {kind -> {per_year, months (12 floats summing to 1), n (records it rests on), source, known,
## why (one plain sentence), radius_km (tornado, hurricane: the circle counted in)}}.

const KINDS := ["tornado", "hurricane", "squall_line", "cloudburst", "flood", "wildfire", "solar_storm"]
## "Its path passes within this of the site" is what a tornado rate means.
const NEAR_KM := 15.0
## The rate is counted in the smallest of these circles that holds RATE_ENOUGH tornadoes. A wide circle
## near a coast or a border is half sea or another country, which have no records, and reads far too low.
const RATE_R_KM := [40.0, 60.0, 80.0, 100.0, 150.0, 200.0]
const RATE_ENOUGH := 12
## The real ones a made tornado may copy come from a circle this wide, widened when they are few.
const TORNADO_R_KM := 100.0
const TORNADO_R_WIDE_KM := 200.0
const TORNADO_FEW := 20
## Weak tornadoes went unreported before the 1970s (Brooks 2003; Verbout et al. 2006: the count of
## EF0 reports climbs until about 1990): count from here. An ESTIMATE of where it levels off.
const TORNADO_FROM_YEAR := 1980
## A tornado record within this of the site means the index covers the place (it is US only).
const TORNADO_COVER_KM := 600.0
## A tropical cyclone counts when its centre passed this near and its wind here was at least this.
const HURRICANE_KM := 300.0
const HURRICANE_MIN_MS := 17.0
## Best tracks are good from the satellite era: the Atlantic and eastern Pacific from the first
## aircraft reconnaissance years, the other basins from the geostationary era (an ESTIMATE of when
## their tracks stop missing storms).
const BASIN_FROM := {"AL": 1950, "EP": 1950, "CP": 1950}
const BASIN_FROM_OTHER := 1970
## How many of the site's warnings of a kind are one real event of ours (ESTIMATES). A severe
## thunderstorm warning is a county box: most are not a derecho (about 1 in 250). A flood-class
## warning is usually a river or small-stream flood (1 in 7); a flash flood warning from a cloudburst
## is rarer (1 in 20). A red-flag or smoke product is a day of fire weather, a fire reaching the site
## is a small share of those (1 in 33).
const SHARE_DERECHO := 0.004
const SHARE_FLOOD := 0.15
const SHARE_CLOUDBURST := 0.05
const SHARE_WILDFIRE := 0.03
## Which hazard's warnings each non-record kind reads.
const HAZARD_OF := {"squall_line": "thunderstorm", "cloudburst": "flooding", "flood": "flooding", "wildfire": "wildfire_smoke"}
const SHARE_OF := {"squall_line": SHARE_DERECHO, "cloudburst": SHARE_CLOUDBURST, "flood": SHARE_FLOOD, "wildfire": SHARE_WILDFIRE}
## Events a year for a risk LEVEL with no warning history: [low, moderate, high, severe].
const LEVEL_PER_YEAR := {
	"squall_line": [0.01, 0.04, 0.10, 0.20],
	"cloudburst": [0.02, 0.06, 0.12, 0.20],
	"flood": [0.05, 0.15, 0.30, 0.50],
	"wildfire": [0.01, 0.03, 0.08, 0.15],
}
const LEVELS := ["low", "moderate", "high", "severe"]
## When in the year, northern hemisphere, January first, when the warnings give no months (shares).
const DEFAULT_MONTHS := {
	"squall_line": [0.0, 0.0, 0.02, 0.06, 0.12, 0.22, 0.26, 0.20, 0.08, 0.03, 0.01, 0.0],
	"cloudburst": [0.0, 0.0, 0.02, 0.05, 0.10, 0.18, 0.22, 0.22, 0.12, 0.05, 0.03, 0.01],
	"flood": [0.10, 0.10, 0.10, 0.08, 0.08, 0.08, 0.06, 0.06, 0.06, 0.08, 0.10, 0.10],
	"wildfire": [0.0, 0.0, 0.01, 0.03, 0.07, 0.15, 0.25, 0.28, 0.15, 0.05, 0.01, 0.0],
}

## Solar storms (F-048 slice 13) are planet wide, so they are known everywhere. NOAA's space weather
## scales count, per 11-year solar cycle, G4 "severe" on 60 days (100 three-hour readings) and G5
## "extreme" on 4 days (4 readings). A storm stands over about SOLAR_DAYS_PER_STORM days
## of those (an ESTIMATE: a big storm keeps the Kp at G4 or more for a day or two), so G4-or-more storms
## come about SOLAR_G4_DAYS / SOLAR_DAYS_PER_STORM times a cycle, and SOLAR_G5_DAYS / SOLAR_G4_DAYS of
## those reach G5. Not tied to the solar cycle's phase: the average over it.
const SOLAR_CYCLE_YEARS := 11.0
const SOLAR_G4_DAYS := 60.0
const SOLAR_G5_DAYS := 4.0
const SOLAR_DAYS_PER_STORM := 1.5

## What each kind is called in a sentence.
const NOUNS := {"tornado": "tornadoes", "hurricane": "tropical storms", "squall_line": "derechos",
	"cloudburst": "cloudbursts", "flood": "floods", "wildfire": "wildfires", "solar_storm": "solar storms"}

static var _pool := {}


## Seconds-free month (1..12) of a unix time (UTC; a few hours off the site's own clock changes nothing here).
static func _month_of_unix(u: float) -> int:
	return int(Time.get_datetime_dict_from_unix_time(int(u)).get("month", 1))


static func _norm12(h: Array) -> Array:
	var t := 0.0
	for v: Variant in h:
		t += float(v)
	var out: Array = []
	for i in 12:
		out.append(float(h[i]) / t if t > 0.0 else 1.0 / 12.0)
	return out


## Months for a kind with no records in them: the table, turned half a year in the southern hemisphere.
static func _default_months(kind: String, lat: float) -> Array:
	var d: Array = DEFAULT_MONTHS.get(kind, [])
	if d.is_empty():
		return _norm12([1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1])
	var out: Array = []
	for i in 12:
		out.append(float(d[(i + 6) % 12 if lat < 0.0 else i]))
	return _norm12(out)


static func _blank(kind: String, why: String, lat: float) -> Dictionary:
	return {"per_year": 0.0, "months": _default_months(kind, lat), "n": 0, "source": "none", "known": false,
		"why": why, "radius_km": 0.0}


## What the records near (lat, lon) say, cached for the place (the counting reads thousands of rows).
## kind "tornado" -> {hits (since TORNADO_FROM_YEAR), radius_km, covered}; "hurricane" -> {rows, from, last}.
static func pool(kind: String, lat: float, lon: float) -> Dictionary:
	var key := "%s|%.2f|%.2f" % [kind, lat, lon]
	if _pool.has(key):
		return _pool[key]
	if _pool.size() > 8:
		_pool.clear()
	var out := {}
	if not StormArchive.available():
		out = {"hits": [], "rows": [], "radius_km": 0.0, "covered": false, "from": 0, "last": 0}
	elif kind == "tornado":
		var r := TORNADO_R_KM
		var hits := _since(StormArchive.tornado_hits(lat, lon, r))
		if hits.size() < TORNADO_FEW:
			r = TORNADO_R_WIDE_KM
			hits = _since(StormArchive.tornado_hits(lat, lon, r))
		var covered := not hits.is_empty() or not StormArchive.tornado_hits(lat, lon, TORNADO_COVER_KM).is_empty()
		out = {"hits": hits, "radius_km": r, "covered": covered}
	else:
		out = _storm_pool(lat, lon)
	_pool[key] = out
	return out


static func _since(hits: Array) -> Array:
	return hits.filter(func(h: Dictionary) -> bool: return int(h["year"]) >= TORNADO_FROM_YEAR)


static func _storm_pool(lat: float, lon: float) -> Dictionary:
	var rows := StormArchive.near(lat, lon, {"kind": "hurricane", "storm_km": HURRICANE_KM, "limit": 100000})
	rows = rows.filter(func(r: Dictionary) -> bool: return float(r["est_wind_ms"]) >= HURRICANE_MIN_MS)
	# The basin that most of them belong to says how far back its records are good.
	var count := {}
	for r: Dictionary in rows:
		var b := str(r.get("basin", ""))
		count[b] = int(count.get(b, 0)) + 1
	var best := ""
	var bn := -1
	for b: String in count:
		if int(count[b]) > bn or (int(count[b]) == bn and b < best):
			bn = int(count[b])
			best = b
	var from := int(BASIN_FROM.get(best, BASIN_FROM_OTHER))
	if rows.is_empty():
		from = BASIN_FROM_OTHER
		# With none near, the nearest basin by the place decides: the Atlantic and east Pacific are
		# the two the index knows best.
		if lon < -30.0 and lon > -180.0 and lat > 0.0 and lat < 50.0:
			from = 1950
	rows = rows.filter(func(r: Dictionary) -> bool: return int(r["year"]) >= from)
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["id"]) < str(b["id"]))
	return {"rows": rows, "from": from, "last": StormArchive.storm_last_year(), "radius_km": HURRICANE_KM}


static func _tornado(lat: float, lon: float) -> Dictionary:
	if not StormArchive.available():
		return _blank("tornado", I18n.t("The storm records are missing from this copy of the game."), lat)
	var p := pool("tornado", lat, lon)
	var hits: Array = p["hits"]
	if not bool(p["covered"]):
		var out := _blank("tornado", I18n.t("The tornado records cover the United States only."), lat)
		out["radius_km"] = float(p["radius_km"])
		return out
	var yrs := StormArchive.tornado_years()
	var years := float(yrs.y - TORNADO_FROM_YEAR + 1)
	var near_by: Array = []
	var big := float(p["radius_km"])
	for r: float in RATE_R_KM:
		if r > float(p["radius_km"]):
			break
		big = r
		near_by = hits.filter(func(h: Dictionary) -> bool: return float(h["d_km"]) <= r)
		if near_by.size() >= RATE_ENOUGH:
			break
	var mean_len := 0.0
	var months := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
	for h: Dictionary in hits:
		mean_len += float(h["length_km"])
		months[_month_of_unix(float(h["unix_closest"])) - 1] += 1.0
	mean_len = mean_len / float(hits.size()) if not hits.is_empty() else 0.0
	# A path of length L passes within r of a point when the point is inside the path swept by a disc of
	# radius r: an area of pi r^2 + 2 r L. So the paths seen within R become the paths within NEAR_KM
	# by the ratio of the two areas, taking L as the mean length of what was found. An ESTIMATE: it
	# takes tornado density as even across the circle.
	var a_big := PI * big * big + 2.0 * big * mean_len
	var a_near := PI * NEAR_KM * NEAR_KM + 2.0 * NEAR_KM * mean_len
	var per_year := float(near_by.size()) / years * a_near / a_big
	var why := I18n.f("Counted from {n} tornadoes since {y} within {r}: about once in {k} years within {d}.",
		{"n": near_by.size(), "y": TORNADO_FROM_YEAR, "r": UnitsPref.dist_m(big * 1000.0), "d": UnitsPref.dist_m(NEAR_KM * 1000.0),
		"k": "%d" % maxi(1, roundi(1.0 / per_year)) if per_year > 0.0 else 0}) if per_year > 0.0 \
		else I18n.f("No tornado has passed within {r} since {y}.", {"r": UnitsPref.dist_m(big * 1000.0), "y": TORNADO_FROM_YEAR})
	return {"per_year": per_year, "months": _norm12(months) if not hits.is_empty() else _default_months("tornado", lat),
		"n": hits.size(), "source": "records", "known": true, "why": why, "radius_km": big}


static func _hurricane(lat: float, lon: float) -> Dictionary:
	if not StormArchive.available():
		return _blank("hurricane", I18n.t("The storm records are missing from this copy of the game."), lat)
	var p := pool("hurricane", lat, lon)
	var rows: Array = p["rows"]
	var years := float(int(p["last"]) - int(p["from"]) + 1)
	var months := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
	for r: Dictionary in rows:
		months[_month_of_unix(float(r["unix_closest"])) - 1] += 1.0
	var per_year := float(rows.size()) / maxf(years, 1.0)
	var why := I18n.f("Counted from {n} tropical storms and hurricanes since {y} whose centre passed within {r} with at least {w} here.",
		{"n": rows.size(), "y": int(p["from"]), "r": UnitsPref.dist_m(HURRICANE_KM * 1000.0), "w": UnitsPref.speed(HURRICANE_MIN_MS)}) \
		if not rows.is_empty() else I18n.f("No tropical storm has come within {r} since {y}.",
		{"y": int(p["from"]), "r": UnitsPref.dist_m(HURRICANE_KM * 1000.0)})
	return {"per_year": per_year, "months": _norm12(months) if not rows.is_empty() else _default_months("hurricane", lat),
		"n": rows.size(), "source": "records", "known": true, "why": why, "radius_km": HURRICANE_KM}


## One of the four kinds rated from the warning history or the climate level.
static func _warned(kind: String, lat: float, profile: Dictionary) -> Dictionary:
	var hz := str(HAZARD_OF[kind])
	var e: Dictionary = profile.get(hz, {})
	var level := str(e.get("level", "unknown"))
	var name := I18n.t(str(NOUNS.get(kind, kind)))
	if e.is_empty():
		return _blank(kind, I18n.f("No weather history is loaded for this place, so {k} cannot be rated.", {"k": name}), lat)
	var src := str(e.get("source", ""))
	if src == "vtec":
		var count := int(e.get("count", 0))
		if count <= 0:
			var z := _blank(kind, I18n.f("The warnings here have no {k} on record.", {"k": name}), lat)
			z["known"] = true
			z["source"] = "warnings"
			return z
		var per_decade := float(e.get("events_per_decade", 0.0))
		var per_year := per_decade / 10.0 * float(SHARE_OF[kind])
		var hist: Array = e.get("month_histogram", [])
		var months: Array = []
		var sum := 0.0
		for i in 12:
			var v := float(hist[i]) if i < hist.size() else 0.0
			months.append(v)
			sum += v
		return {"per_year": per_year, "months": _norm12(months) if sum > 0.0 else _default_months(kind, lat), "n": count,
			"source": "warnings", "known": true, "radius_km": 0.0,
			"why": I18n.f("About {n} warnings in the record: {k} taken as 1 in {s} of them.", {"n": count, "k": name, "s": roundi(1.0 / float(SHARE_OF[kind]))})}
	var li := LEVELS.find(level)
	if li < 0:
		return _blank(kind, I18n.f("Nothing is known about {k} here.", {"k": name}), lat)
	return {"per_year": float((LEVEL_PER_YEAR[kind] as Array)[li]), "months": _default_months(kind, lat), "n": 0,
		"source": "climate", "known": true, "radius_km": 0.0,
		"why": I18n.f("Estimated from the climate ({l} risk): there is no warning history for this place.", {"l": I18n.t(level)})}


## Solar storms of G4 or more: the same at every place, uniform through the year.
static func _solar() -> Dictionary:
	var per_cycle := SOLAR_G4_DAYS / SOLAR_DAYS_PER_STORM
	return {"per_year": per_cycle / SOLAR_CYCLE_YEARS, "months": _norm12([1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1]), "n": 0,
		"source": "scales", "known": true, "radius_km": 0.0, "g5_share": SOLAR_G5_DAYS / SOLAR_G4_DAYS,
		"why": I18n.f("The space weather scales (NOAA): about {n} G4 or stronger storms in each 11-year solar cycle, {g} of them G5. The same everywhere.",
			{"n": roundi(per_cycle), "g": roundi(per_cycle * SOLAR_G5_DAYS / SOLAR_G4_DAYS)})}


## The rate of every kind. `profile` = ExtremeWeather.risk_profile() ({} = none loaded).
static func rates(lat: float, lon: float, profile: Dictionary) -> Dictionary:
	var out := {}
	if not (is_finite(lat) and is_finite(lon)):
		for k: String in KINDS:
			out[k] = _blank(k, I18n.t("The site has no place."), 0.0)
		return out
	out["tornado"] = _tornado(lat, lon)
	out["hurricane"] = _hurricane(lat, lon)
	for k: String in ["squall_line", "cloudburst", "flood", "wildfire"]:
		out[k] = _warned(k, lat, profile)
	out["solar_storm"] = _solar()
	return out
