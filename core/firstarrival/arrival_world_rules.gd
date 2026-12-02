class_name ArrivalWorldRules
extends RefCounted

## The pure rules of the first arrival (F-041 P3): what counts as an empty
## world, which day a season opens on, when dawn is there, and whether a world
## ignores this computer's testing switches. No scene access: the selftest
## drives all of it offline.

## Graph item types that are the SITE, not something built on it. A world made
## from a map carries the PBI sources (and the SoI's rain catchment); Berlin's
## 29 nodes are of these kinds.
const ENVIRONMENT_TYPES := ["pbi", "catchment"]
## Props a world may carry and still be "empty": the site gate only.
const ALLOWED_PROP_MODELS := ["site_gate"]

const SEASONS := ["spring", "summer", "autumn", "winter"]

## The date each season opens on (northern hemisphere; the southern one is the
## same day six months on) and what the player is told about it. The numbers
## are estimates until P3's simkit measurement is written into the plan.
const SEASON_INFO := {
	"spring": {"label": "Spring", "month": 4, "day": 20, "difficulty": "easy",
		"note": "Easy. Long days and mild nights: the array has plenty to give."},
	"summer": {"label": "Summer", "month": 6, "day": 20, "difficulty": "easy",
		"note": "Easy. The most sun of the year; the nights are short."},
	"autumn": {"label": "Autumn", "month": 10, "day": 15, "difficulty": "harder",
		"note": "Harder. The days are shortening and the first cold nights are coming."},
	"winter": {"label": "Winter", "month": 12, "day": 15, "difficulty": "hard",
		"note": "Hard. Short days and low sun: the array makes a fraction of its summer yield."},
}

const DEFAULT_SEASON := "spring"


static func season_label(season: String) -> String:
	return str((SEASON_INFO.get(season, {}) as Dictionary).get("label", season.capitalize()))


## "Spring - easy" for the picker, with the note as its tooltip.
static func season_choice_text(season: String) -> String:
	var info: Dictionary = SEASON_INFO.get(season, {})
	return "%s (%s)" % [str(info.get("label", season)), str(info.get("difficulty", ""))]


## The calendar day a season opens on at this latitude.
static func season_date(season: String, lat: float, year: int) -> Dictionary:
	var info: Dictionary = SEASON_INFO.get(season, SEASON_INFO[DEFAULT_SEASON])
	var month := int(info["month"])
	if lat < 0.0:
		month = ((month - 1 + 6) % 12) + 1
	return {"year": year, "month": month, "day": int(info["day"])}


## Sunrise on a date as absolute hours (the clock's own axis): the clock's
## sunrise_hour (its zone, daylight rule and equation of time) on that day.
## At a polar latitude with no sunrise it is the clock's 0 h or noon.
static func dawn_abs_h(year: int, month: int, day: int, lat: float, lon: float) -> float:
	var c := CelestialClock.new()
	c.latitude = lat
	c.longitude = lon
	c.year = year
	c.month = month
	c.day = day
	c.day_time = 12.0
	var sunrise := c.sunrise_hour
	c.day_time = clampf(sunrise, 0.0, 23.99)
	return c.get_absolute_hours()


## The abs hour the opening starts at: dawn on the season's day.
static func start_abs_h(season: String, lat: float, lon: float, year: int) -> float:
	var d := season_date(season, lat, year)
	return dawn_abs_h(int(d["year"]), int(d["month"]), int(d["day"]), lat, lon)


## An empty world: nothing on its graph but the site's environment nodes, no
## StarShade content, no habitat, and no placed prop but the gate. `items` is
## GraphModel.items, `props` the placed prop records.
static func is_empty_world(items: Array, props: Array) -> bool:
	for it in items:
		var item: Dictionary = it
		var specs: Dictionary = item.get("specs", {}) if item.get("specs", {}) is Dictionary else {}
		if str(specs.get("source", "")) == StarShadeGraphSeeder.STARSHADE_SOURCE \
				or str(specs.get("starshade_tag", "")).begins_with("starshade"):
			return false
		var ty := str(item.get("type", ""))
		if ENVIRONMENT_TYPES.has(ty):
			continue
		return false
	for p in props:
		if not ALLOWED_PROP_MODELS.has(str((p as Dictionary).get("model_id", ""))):
			return false
	return true


## What a world's rules say about the testing switches. A first-arrival world
## runs on "real" rules: this computer's PopTestPrefs guardrails (ideal supply,
## no departures, ...) do not reach it, unless the player turned the lock off
## for that world ("off"). Returns {real: bool}.
static func effective_test_prefs(rules: String) -> Dictionary:
	return {"real": rules == "real"}


## True when the world's saved first_arrival record locks the testing switches.
static func rules_lock(state: Dictionary) -> bool:
	if state.is_empty():
		return false
	if str(state.get("state", "")) in ["declined", "offered", ""]:
		return false
	return bool(effective_test_prefs(str(state.get("rules", "real")))["real"])
