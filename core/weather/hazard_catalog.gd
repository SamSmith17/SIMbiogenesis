class_name HazardCatalog
extends RefCounted

## Extreme-weather hazard definitions, as PURE data.
##
## The whole framework rests on this table: a hazard "exists" when it has a row
## here, and it becomes *simulated* when it also has a resolver in
## HazardEvaluators. Everything else — the settings tab, the risk profile, the
## timeline bands, the capture harness — enumerates this file rather than
## hardcoding a hazard list, so adding the twelfth hazard is a data edit plus one
## resolver, not a new subsystem.
##
## Same precedent as RenderProfile / ComponentPresets: the mapping
## `hazard id -> properties` is a pure function with no engine state, so it is
## pinned by core/weather/extreme_weather_selftest.gd while the *application*
## lives where the nodes are (main.gd for atmosphere, solar_ui for energy,
## npc_weather_gate for people).
##
## NOTE ON VTEC CODES. The codes below are the authority for mapping a National
## Weather Service alert onto a hazard, NOT the English event names.
## `NwsAlertService._vtec_to_event_name()` renders a name for display and does
## not cover every code we care about — HU/TY/TR/SS/HW/EH/WC/ZR/AF all fall
## through it to the bare phenomena string. Matching on the code is both more
## complete and immune to NWS re-wording an event name.

## Stable display/enumeration order. Persisted prefs key off the ID string, not
## this index, so entries may be reordered freely — unlike RenderProfile's
## quality indices.
const HAZARD_IDS: Array[String] = [
	"wildfire_smoke",
	"dust_storm",
	"damaging_winds",
	"heatwave",
	"flooding",
	"blizzard",
	"ice_storm",
	"hailstorm",
	"thunderstorm",
	"cold_snap",
	"storm_surge",
	"geomagnetic_storm",
	"blackout",
]

## Severity floor implied by a VTEC significance code, before the measured
## drivers shape it. A Dust Storm WARNING must outrank a Dust Storm ADVISORY —
## collapsing them would make a genuine haboob read the same as blowing dust on
## a windy afternoon.
##   W = Warning   (occurring / imminent)
##   A = Watch     (conditions favourable)
##   Y = Advisory  (less serious, still hazardous)
##   S = Statement (informational follow-up)
const SIGNIFICANCE_SEVERITY: Dictionary = {
	"W": 0.75,
	"A": 0.35,
	"Y": 0.45,
	"S": 0.20,
}

## How much of the significance's base severity a phenomenon keeps (default
## 1.0, so every existing hazard is untouched). Several phenomena share one
## hazard, and without this a Frost Advisory (FR.Y) would carry the same 0.45 as
## an Extreme Cold advisory, and a Winter Weather Advisory the same as a
## Blizzard Warning. Estimates: only the ORDER is meant (a frost advisory is
## well below a wind chill warning, which is below an extreme cold warning).
const VTEC_WEIGHT: Dictionary = {
	"BZ": 1.0, "WS": 0.8, "HS": 0.7, "WW": 0.5, "LE": 0.6, "SQ": 0.7,
	"IS": 1.0, "ZR": 0.8, "IP": 0.5,
	"EC": 1.0, "WC": 0.8, "CW": 0.5, "HZ": 0.7, "FZ": 0.55, "FR": 0.4,
	"SV": 0.8,
}

## The same weights for a row that carries only an English name (cached rows
## that predate the codes). First phrase found wins, so more specific first.
const NAME_WEIGHT: Array = [
	["blizzard", 1.0], ["winter storm", 0.8], ["heavy snow", 0.7], ["winter weather", 0.5],
	["lake effect", 0.6], ["snow squall", 0.7], ["ice storm", 1.0], ["freezing rain", 0.8],
	["sleet", 0.5], ["extreme cold", 1.0], ["wind chill", 0.8], ["cold weather", 0.5],
	["hard freeze", 0.7], ["freeze", 0.55], ["frost", 0.4], ["thunderstorm", 0.8],
]

## Risk-rank bands, in events per decade, derived from the site's own VTEC
## history. Thresholds are pinned by the selftest so the settings tab's badges
## cannot drift from the numbers beside them.
const RISK_NONE := "none"
const RISK_LOW := "low"
const RISK_MODERATE := "moderate"
const RISK_HIGH := "high"
const RISK_SEVERE := "severe"
const RISK_UNKNOWN := "unknown"

const RISK_BANDS: Array = [
	{"level": RISK_SEVERE, "per_decade": 20.0},
	{"level": RISK_HIGH, "per_decade": 8.0},
	{"level": RISK_MODERATE, "per_decade": 2.0},
	{"level": RISK_LOW, "per_decade": 0.5},
]

## The table. Keys:
##   name              player-facing label
##   icon              one glyph for the settings row and timeline band
##   blurb             one sentence, shown in the settings tab
##   category          "air" | "wind" | "thermal" | "water" | "system"
##   simulated         true = has a resolver and renders; false = risk-profile only
##   vtec              NWS VTEC phenomena codes that indicate this hazard
##   drivers           data channels the resolver needs (documentation + the
##                     "why is this greyed out" message when a channel is absent)
##   default_enabled   opt-in state on a fresh install
##   notify_threshold  severity at which a toast fires
##   npc_shelter       (optional, default false) people take cover while this is
##                     the hazard in force (HazardState.shelter_required reaches
##                     the NPC weather gate). Opt-in per row so a hazard that
##                     never asked for it keeps behaving as it did.
##   vtec_weight       (optional) phenomenon code -> 0..1 weight on the alert's
##                     base severity; see VTEC_WEIGHT. Default 1.0.
const HAZARDS: Dictionary = {
	"wildfire_smoke": {
		"name": "Wildfire Smoke",
		"icon": "🔥",
		"blurb": "Smoke plumes cut visibility, turn the sun red and collapse direct solar output.",
		"category": "air",
		"simulated": true,
		# SM = Dense Smoke. FW = Red Flag (fire-weather conditions) — a leading
		# indicator rather than smoke itself, so the resolver weights it lower.
		"vtec": ["SM", "FW"],
		"drivers": ["pm2_5", "aerosol_optical_depth", "us_aqi"],
		"default_enabled": true,
		"notify_threshold": 0.30,
	},
	"dust_storm": {
		"name": "Dust Storm",
		"icon": "🌪",
		"blurb": "Wind-lifted dust forms a glowing wall that blots out the sun and scours everything.",
		"category": "air",
		"simulated": true,
		"vtec": ["DS", "DU"],
		"drivers": ["dust", "pm10", "wind_speed_10m", "precipitation"],
		"default_enabled": true,
		"notify_threshold": 0.30,
	},
	"damaging_winds": {
		"name": "Damaging Winds",
		"icon": "🌀",
		"blurb": "Gales, hurricanes and typhoons — turbines shut down and outdoor work stops.",
		"category": "wind",
		"simulated": true,
		# HW = High Wind, WI = Wind, EW = Extreme Wind, HU = Hurricane,
		# TY = Typhoon, TR = Tropical Storm. NwsAlertService names only WI/EW.
		"vtec": ["HW", "WI", "EW", "HU", "TY", "TR"],
		"drivers": ["wind_speed_10m", "windgusts_10m"],
		"default_enabled": true,
		"notify_threshold": 0.35,
	},
	"heatwave": {
		"name": "Heatwave",
		"icon": "🌡",
		"blurb": "Sustained extreme heat derates panels, drains water and halts labour.",
		"category": "thermal",
		"simulated": true,
		# EH = Excessive Heat, HT = Heat. NwsAlertService names only HT.
		"vtec": ["EH", "HT"],
		"drivers": ["temperature_2m", "relative_humidity_2m"],
		"default_enabled": true,
		"notify_threshold": 0.35,
	},
	"flooding": {
		"name": "Flooding",
		"icon": "🌊",
		"blurb": "Extreme rainfall overwhelms catchments and inundates low ground.",
		"category": "water",
		# Simulated from the world's own flood water (F-048 slice 9, FloodRuntime): no water on the
		# ground, no hazard. An NWS alert alone never raises it.
		"simulated": true,
		# FF = Flash Flood, FA = Areal Flood, FL = Forecast-point Flood.
		"vtec": ["FF", "FA", "FL"],
		"drivers": ["precipitation", "rain_24h"],
		"default_enabled": true,
		"notify_threshold": 0.35,
		"npc_shelter": true,
	},
	"blizzard": {
		"name": "Blizzard",
		"icon": "❄",
		"blurb": "Snow driven by high wind. Whiteout visibility, outdoor work stops and people take shelter.",
		"category": "thermal",
		"simulated": true,
		# BZ = Blizzard, WS = Winter Storm, HS = Heavy Snow, WW = Winter Weather,
		# LE = Lake Effect Snow, SQ = Snow Squall. NwsAlertService names only some.
		"vtec": ["BZ", "WS", "HS", "WW", "LE", "SQ"],
		"drivers": ["snowfall", "wind_speed_10m", "snow_depth", "temperature_2m"],
		"default_enabled": true,
		"notify_threshold": 0.35,
		"npc_shelter": true,
	},
	"ice_storm": {
		"name": "Ice Storm",
		"icon": "🧊",
		"blurb": "Freezing rain glazes every surface. Wind turbines ice up and stop, and outdoor work stops.",
		"category": "thermal",
		"simulated": true,
		# ZR = Freezing Rain, IS = Ice Storm, IP = Sleet.
		"vtec": ["IS", "ZR", "IP"],
		"drivers": ["precipitation", "snowfall", "temperature_2m", "relative_humidity_2m"],
		"default_enabled": true,
		"notify_threshold": 0.35,
		"npc_shelter": true,
	},
	"hailstorm": {
		"name": "Hailstorm",
		"icon": "🌨",
		"blurb": "Hail inside a thunderstorm. Visibility drops and people take cover. Nothing you build is damaged.",
		"category": "water",
		"simulated": true,
		# NO VTEC codes, on purpose. A Severe Thunderstorm Warning (SV) is issued
		# for wind of 58 mph or more AND/OR hail of 1 inch or more, so it cannot
		# say hail by itself (it is the `thunderstorm` row). The IEM rows we read
		# carry no hail size. Hail therefore needs MEASURED evidence (weather
		# code 96/99, or CAPE with a low freezing level and convective rain).
		"vtec": [],
		"drivers": ["weather_code", "cape", "freezing_level_height", "precipitation"],
		"default_enabled": true,
		"notify_threshold": 0.40,
		"npc_shelter": true,
	},
	"thunderstorm": {
		"name": "Severe Thunderstorm",
		"icon": "⛈",
		"blurb": "Heavy rain, strong gusts and lightning. Outdoor work stops and people take cover.",
		"category": "water",
		"simulated": true,
		# SV = Severe Thunderstorm. Tornado warnings (TO) are not handled yet.
		"vtec": ["SV"],
		"drivers": ["weather_code", "cape", "lifted_index", "precipitation", "windgusts_10m"],
		"default_enabled": true,
		"notify_threshold": 0.45,
		"npc_shelter": true,
	},
	"cold_snap": {
		"name": "Cold Snap",
		"icon": "🥶",
		"blurb": "Cold that is dangerous for this site, with the wind chill. Outdoor work stops and people take shelter.",
		"category": "thermal",
		"simulated": true,
		# EC = Extreme Cold, WC = Wind Chill, FZ = Freeze, HZ = Hard Freeze,
		# FR = Frost, CW = Cold Weather (the 2024 name for the wind chill advisory).
		"vtec": ["EC", "WC", "FZ", "HZ", "FR", "CW"],
		"drivers": ["temperature_2m", "wind_speed_10m"],
		"default_enabled": true,
		"notify_threshold": 0.35,
		"npc_shelter": true,
	},
	"storm_surge": {
		"name": "Storm Surge",
		"icon": "🌊",
		"blurb": "Wind-driven sea rise floods coastal sites well beyond the normal tide line.",
		"category": "water",
		# Simulated by the Coast (F-005): the sea's total water level against
		# NOAA's flood thresholds; no sea, no surge.
		"simulated": true,
		"vtec": ["SS"],
		"drivers": ["wind_speed_10m", "coastline"],
		"default_enabled": true,
		"notify_threshold": 0.40,
	},
	"geomagnetic_storm": {
		"name": "Solar Storm",
		"icon": "☀",
		"blurb": "A coronal mass ejection hits the Earth's field: auroras far from the poles, and at the top of the scale the grid can fail.",
		"category": "system",
		# Simulated from the planetary Kp index (F-048 slice 13): the real archive, the forecast, and any
		# solar storm the world holds. No Kp, or only the assumed quiet value, no hazard. Never an alert.
		"simulated": true,
		"vtec": [],
		"drivers": ["kp_index"],
		"default_enabled": true,
		# NOAA G3 (Kp 7-) reads 0.46: the first two levels are not announced.
		"notify_threshold": 0.45,
	},
	"blackout": {
		"name": "Grid Blackout",
		"icon": "⚡",
		"blurb": "The utility connection fails and the town goes dark — the moment an off-grid system justifies itself.",
		"category": "system",
		# Simulated from solar storms (F-048 slice 13): a G5 storm brings the grid down, a G4 sometimes.
		# Its look is the town's windows going dark (the grid_power shader global).
		"simulated": true,
		# No VTEC phenomenon: a blackout is a consequence, not a forecast product.
		# Its risk is derived from the other hazards, never observed directly.
		"vtec": [],
		"drivers": ["kp_index"],
		"default_enabled": true,
		"notify_threshold": 0.10,
	},
}


static func ids() -> Array[String]:
	return HAZARD_IDS.duplicate()


static func has_id(id: String) -> bool:
	return HAZARDS.has(id)


## Unknown ids return an empty dict rather than pushing an error: the settings
## tab and the risk profile both read persisted ids, and a pref file written by
## a newer build must degrade quietly instead of spamming the log.
static func get_def(id: String) -> Dictionary:
	var d: Variant = HAZARDS.get(id, null)
	return (d as Dictionary) if d is Dictionary else {}


static func display_name(id: String) -> String:
	var d := get_def(id)
	return str(d.get("name", id))


static func icon(id: String) -> String:
	return str(get_def(id).get("icon", "•"))


static func is_simulated(id: String) -> bool:
	return bool(get_def(id).get("simulated", false))


## The subset that actually renders and affects the sim.
static func simulated_ids() -> Array[String]:
	var out: Array[String] = []
	for id: String in HAZARD_IDS:
		if is_simulated(id):
			out.append(id)
	return out


static func default_enabled(id: String) -> bool:
	return bool(get_def(id).get("default_enabled", true))


static func notify_threshold(id: String) -> float:
	return float(get_def(id).get("notify_threshold", 0.35))


## VTEC phenomena code -> hazard id. Built once on first use rather than stored
## as a second const, so the codes cannot drift out of step with HAZARDS.
static var _vtec_map: Dictionary = {}


static func vtec_map() -> Dictionary:
	if _vtec_map.is_empty():
		for id: String in HAZARD_IDS:
			for code: String in (get_def(id).get("vtec", []) as Array):
				_vtec_map[code] = id
	return _vtec_map


## Resolve an alert to a hazard id, preferring the VTEC code and falling back to
## the rendered event name. "" when the alert is not one of ours (most of them
## are not — Marine, Dense Fog, Tornado and Special Statements all land here).
static func id_for_alert(phenomena: String, event_name: String = "") -> String:
	var code := phenomena.strip_edges().to_upper()
	if not code.is_empty():
		var hit: String = str(vtec_map().get(code, ""))
		if not hit.is_empty():
			return hit
	return id_for_event_name(event_name)


## Name-based fallback, for cached IEM rows that predate the service carrying
## VTEC codes through. Deliberately conservative: it matches the distinctive
## noun only, so "Dense Smoke Advisory" hits and "Special Weather Statement"
## does not.
static func id_for_event_name(event_name: String) -> String:
	var s := event_name.strip_edges().to_lower()
	if s.is_empty():
		return ""
	# Whole words, never substrings: "ice" is inside "Service" and "Notice".
	var n := _norm(s)
	if s.contains("smoke"):
		return "wildfire_smoke"
	if s.contains("red flag") or s.contains("fire weather"):
		return "wildfire_smoke"
	if s.contains("dust"):
		return "dust_storm"
	if s.contains("hurricane") or s.contains("typhoon") or s.contains("tropical storm"):
		return "damaging_winds"
	if s.contains("wind") and not s.contains("chill"):
		return "damaging_winds"
	if s.contains("heat"):
		return "heatwave"
	if s.contains("surge"):
		return "storm_surge"
	if s.contains("flood"):
		return "flooding"
	# Tornado products are not ours yet (F-048 slice 6a); say so before anything
	# below can read a word in them.
	if _has_word(n, "tornado"):
		return ""
	# A Severe Thunderstorm Warning means wind OR hail, so it is the thunderstorm.
	# Hail is its own row only when a name says "hail" without a thunderstorm.
	if _has_word(n, "thunderstorm"):
		return "thunderstorm"
	if _has_word(n, "hail"):
		return "hailstorm"
	if _has_word(n, "blizzard") or _has_word(n, "snow") or _has_word(n, "winter"):
		return "blizzard"
	if _has_phrase(n, "ice storm") or _has_phrase(n, "freezing rain") \
			or _has_phrase(n, "freezing drizzle") or _has_word(n, "sleet") \
			or (_has_word(n, "ice") and not _has_word(n, "jam")):
		return "ice_storm"
	if _has_word(n, "cold") or _has_word(n, "freeze") or _has_word(n, "frost") \
			or _has_word(n, "chill"):
		return "cold_snap"
	return ""


## " lower case words separated by single spaces ".
static func _norm(s: String) -> String:
	var out := " "
	var word := ""
	for i in s.length():
		var c := s.substr(i, 1)
		if c >= "a" and c <= "z":
			word += c
		else:
			if not word.is_empty():
				out += word + " "
				word = ""
	if not word.is_empty():
		out += word + " "
	return out


static func _has_word(norm: String, w: String) -> bool:
	return norm.contains(" " + w + " ")


static func _has_phrase(norm: String, p: String) -> bool:
	return norm.contains(" " + p + " ")


## The phenomenon's weight on its alert's base severity (VTEC_WEIGHT; else by
## name; else 1.0).
static func alert_weight(phenomena: String, event_name: String = "") -> float:
	var code := phenomena.strip_edges().to_upper()
	if not code.is_empty() and VTEC_WEIGHT.has(code):
		return float(VTEC_WEIGHT[code])
	if code.is_empty() and not event_name.is_empty():
		var n := _norm(event_name.strip_edges().to_lower())
		for row: Array in NAME_WEIGHT:
			if _has_phrase(n, str(row[0])):
				return float(row[1])
	return 1.0


## Base severity of an alert span: its significance, times its phenomenon's weight.
static func alert_base(phenomena: String, significance: String, event_name: String = "") -> float:
	return severity_for_significance(significance) * alert_weight(phenomena, event_name)


## True when people take cover while this hazard is the one in force.
static func shelters_people(id: String) -> bool:
	return bool(get_def(id).get("npc_shelter", false))


## Base severity for an alert of this significance, before measured drivers
## shape it into an hourly curve.
static func severity_for_significance(significance: String) -> float:
	return float(SIGNIFICANCE_SEVERITY.get(significance.strip_edges().to_upper(), 0.45))


## Events-per-decade -> risk band. Monotonic by construction (RISK_BANDS is
## ordered descending), which the selftest pins.
static func risk_level_for_rate(events_per_decade: float) -> String:
	if not is_finite(events_per_decade) or events_per_decade <= 0.0:
		return RISK_NONE
	for band: Dictionary in RISK_BANDS:
		if events_per_decade >= float(band["per_decade"]):
			return str(band["level"])
	return RISK_NONE


static func risk_label(level: String) -> String:
	match level:
		RISK_SEVERE: return "SEVERE"
		RISK_HIGH: return "HIGH"
		RISK_MODERATE: return "MODERATE"
		RISK_LOW: return "LOW"
		RISK_UNKNOWN: return "UNKNOWN"
	return "NOT OBSERVED"


## 0..1 fill for the settings tab's risk bar. RISK_UNKNOWN returns 0 — the row
## renders the bar empty and says so in text rather than implying "safe".
static func risk_fill(level: String) -> float:
	match level:
		RISK_SEVERE: return 1.0
		RISK_HIGH: return 0.75
		RISK_MODERATE: return 0.5
		RISK_LOW: return 0.25
	return 0.0
