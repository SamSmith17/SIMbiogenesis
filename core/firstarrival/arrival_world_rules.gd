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


# --- Open ground in a city (F-041 P8) -----------------------------------------

## A site with this many buildings within URBAN_R_M of its centre is urban:
## the convoy parks on the street and the crew carries the load in.
const URBAN_BUILDINGS := 40
const URBAN_R_M := 150.0
## How far from the marker the opening looks for open ground, and in what steps.
const OPEN_SEARCH_M := 600.0
const OPEN_STEP_M := 10.0
## Kept clear round the camp's layout.
const OPEN_PAD_M := 3.0
## The StarShade's half span when deployed (the structure spot is its middle).
const STRUCTURE_HALF_M := 14.0


## Whether a site is urban, from the building footprints' first points.
static func is_urban(centre: Vector2, footprints: Array) -> bool:
	var n := 0
	for f in footprints:
		var poly: PackedVector2Array = f
		if poly.size() > 0 and poly[0].distance_to(centre) <= URBAN_R_M:
			n += 1
			if n >= URBAN_BUILDINGS:
				return true
	return false


## The camp's layout as a box round the site centre (local metres): its
## spaces, the structure, the power, the shiftpods and the vehicles' spots.
## The gate and the player stand outside it on purpose.
static func layout_rect(tmpl: Dictionary) -> Rect2:
	var w: Dictionary = tmpl.get("world", {})
	var r := Rect2()
	var first := true
	var pts: Array = []
	for sp in tmpl.get("spaces", []):
		var at: Array = (sp as Dictionary).get("at", [0, 0])
		var size: Array = (sp as Dictionary).get("size", [2, 2])
		pts.append(Rect2(float(at[0]) - float(size[0]) * 0.5, float(at[1]) - float(size[1]) * 0.5,
			float(size[0]), float(size[1])))
	var st: Array = (w.get("structure", {}) as Dictionary).get("at", [0, 0])
	pts.append(Rect2(float(st[0]) - STRUCTURE_HALF_M, float(st[1]) - STRUCTURE_HALF_M,
		STRUCTURE_HALF_M * 2.0, STRUCTURE_HALF_M * 2.0))
	var pw: Dictionary = w.get("power", {})
	for k in ["controller_at", "bank_at"]:
		if pw.has(k):
			var p: Array = pw[k]
			pts.append(Rect2(float(p[0]) - 2.0, float(p[1]) - 2.0, 4.0, 6.0))
	for v in w.get("vehicles", []):
		var p2: Array = (v as Dictionary).get("at", [0, 0])
		pts.append(Rect2(float(p2[0]) - 2.0, float(p2[1]) - 6.0, 4.0, 12.0))
	for q in pts:
		if first:
			r = q
			first = false
		else:
			r = r.merge(q)
	return r.grow(OPEN_PAD_M)


## The nearest point to `centre` (on rings OPEN_STEP_M apart, out to
## OPEN_SEARCH_M) where the layout box clears every footprint (buildings,
## road corridors as polygons). `centre` itself when it is clear; INF when
## nothing is.
static func open_centre(centre: Vector2, rect: Rect2, footprints: Array,
		max_r: float = OPEN_SEARCH_M, step: float = OPEN_STEP_M) -> Vector2:
	# A grid of the footprints' boxes, 50 m cells, only within reach.
	var cell := 50.0
	var reach := max_r + rect.size.length()
	var grid := {}
	var boxes: Array = []
	for f in footprints:
		var poly: PackedVector2Array = f
		if poly.size() < 3:
			continue
		var lo := poly[0]
		var hi := poly[0]
		for p in poly:
			lo = lo.min(p)
			hi = hi.max(p)
		if hi.x < centre.x - reach or lo.x > centre.x + reach or hi.y < centre.y - reach or lo.y > centre.y + reach:
			continue
		var bi := boxes.size()
		boxes.append([lo, hi, poly])
		var glo := lo.max(centre - Vector2(reach, reach))
		var ghi := hi.min(centre + Vector2(reach, reach))
		for cx in range(floori(glo.x / cell), floori(ghi.x / cell) + 1):
			for cy in range(floori(glo.y / cell), floori(ghi.y / cell) + 1):
				var k := Vector2i(cx, cy)
				if not grid.has(k):
					grid[k] = PackedInt32Array()
				var arr: PackedInt32Array = grid[k]
				arr.append(bi)
				grid[k] = arr
	var r := 0.0
	while r <= max_r + 1e-6:
		var n := 1 if r < 1e-6 else maxi(int(ceil(TAU * r / step)), 6)
		for i in n:
			var a := TAU * float(i) / float(n)
			var c := centre + Vector2(sin(a), -cos(a)) * r
			if _rect_clear(Rect2(c + rect.position, rect.size), grid, boxes, cell):
				return c
		r += step
	return Vector2.INF


static func _rect_clear(box: Rect2, grid: Dictionary, boxes: Array, cell: float) -> bool:
	var corners := PackedVector2Array([box.position, Vector2(box.end.x, box.position.y), box.end,
		Vector2(box.position.x, box.end.y)])
	var seen := {}
	for cx in range(floori(box.position.x / cell), floori(box.end.x / cell) + 1):
		for cy in range(floori(box.position.y / cell), floori(box.end.y / cell) + 1):
			var k := Vector2i(cx, cy)
			if not grid.has(k):
				continue
			for bi in grid[k] as PackedInt32Array:
				if seen.has(bi):
					continue
				seen[bi] = true
				var b: Array = boxes[bi]
				var lo: Vector2 = b[0]
				var hi: Vector2 = b[1]
				if hi.x < box.position.x or lo.x > box.end.x or hi.y < box.position.y or lo.y > box.end.y:
					continue
				if not Geometry2D.intersect_polygons(corners, b[2] as PackedVector2Array).is_empty():
					return false
	return true


## A road edge's corridor as a polygon (its half width each side).
static func corridor(a: Vector2, b: Vector2, half_w: float) -> PackedVector2Array:
	var d := (b - a).normalized()
	var n := Vector2(-d.y, d.x) * half_w
	return PackedVector2Array([a + n, b + n, b - n, a - n])
