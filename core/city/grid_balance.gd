class_name GridBalance
extends RefCounted
## The town's power hour by hour (F-058 slice 6, pure): what the buildings and street
## lights ask for, what is lost on the way, and what makes it.
##
## A balance to look at and learn from. No voltages, no single houses, and nothing in the
## energy, water or people simulation reads it. The parts that are estimates say so.

## Electricity a square metre of floor uses in a year.
## Homes: 10,791 kWh a year a US home (EIA, 2022) over about 170 m2 of floor [estimate].
const HOME_KWH_M2 := 64.0
## Shops, offices, schools: 12.6 kWh a square foot (EIA CBECS 2018, table C14).
const WORK_KWH_M2 := 135.6
## Homes elsewhere use about half of a US home's [estimate].
const HOME_ELSEWHERE := 0.5
const LIGHT_KW := 0.07     # an LED street light [estimate]
## About 5 % is lost between plant and customer (EIA, 2018 to 2022). The split between
## high-voltage lines and the town's own wires is an estimate.
const LOSS_LINES := 0.02
const LOSS_TOWN := 0.03
## The sun and the wind over a year, on the scale `sun` and `wind` are given in [estimates].
const SUN_MEAN := 0.2
## How far hydro and coal can turn down, as a share of their yearly mean [estimates].
const STEADY := {"nuclear": 1.0, "other": 1.0, "hydro": 0.6, "coal": 0.6}

## A day of a home and of a workplace, 0:00 to 23:00, against its mean [estimates].
const HOME_DAY: Array[float] = [0.72, 0.64, 0.60, 0.58, 0.59, 0.66, 0.82, 0.95, 0.93, 0.90, 0.90, 0.92,
	0.95, 0.97, 1.00, 1.07, 1.18, 1.33, 1.45, 1.50, 1.46, 1.34, 1.13, 0.90]
const WORK_DAY: Array[float] = [0.62, 0.60, 0.59, 0.59, 0.62, 0.70, 0.85, 1.02, 1.20, 1.32, 1.38, 1.41,
	1.42, 1.42, 1.41, 1.36, 1.26, 1.12, 1.00, 0.92, 0.84, 0.76, 0.70, 0.65]

const HOMES: Array[String] = ["house", "detached", "semidetached_house", "terrace", "residential", "apartments",
	"bungalow", "cabin", "farm", "static_caravan", "dormitory", "yes", "hut", "ger", "houseboat"]
const NO_POWER: Array[String] = ["garage", "garages", "shed", "carport", "roof", "barn", "greenhouse", "ruins",
	"farm_auxiliary", "stable", "cowshed", "sty", "tank", "silo", "construction", "bunker", "wall", "no"]

## Power a line is built to carry well, MW by its voltage in kV: the usual surge
## impedance loadings, rounded. What a line really carries now nobody publishes.
const LINE_MW := [[69, 12.0], [115, 34.0], [138, 50.0], [161, 70.0], [230, 140.0], [345, 420.0], [400, 550.0],
	[500, 1000.0], [765, 2280.0]]


## [floor m2 of homes, floor m2 of workplaces] of a mapped building.
static func floors(tags: Dictionary, area: float, storeys: float) -> Vector2:
	var kind := str(tags.get("building", "yes"))
	if kind in NO_POWER or area < 12.0:
		return Vector2.ZERO
	var m2 := area * maxf(storeys, 1.0) * 0.85   # walls, stairs and halls take the rest [estimate]
	if kind in HOMES and not (tags.has("shop") or tags.has("office") or tags.has("amenity")):
		return Vector2(m2, 0)
	return Vector2(0, m2)


static func day_value(day: Array[float], h: float) -> float:
	var x := fposmod(h, 24.0)
	var i := int(x)
	var s := 0.0
	for v in day:
		s += v
	return lerpf(day[i % 24], day[(i + 1) % 24], x - i) * 24.0 / s


## Heating and cooling: more on hot and on cold days, unchanged in between [estimate].
static func weather_factor(temp_c: float) -> float:
	if not is_finite(temp_c):
		return 1.0
	return 1.0 + 0.03 * clampf(temp_c - 20.0, 0.0, 20.0) + 0.012 * clampf(10.0 - temp_c, 0.0, 30.0)


## A feeder {home, work (floor m2), lights} at an hour {h, temp, night 0..1}, in kW.
static func feeder_kw(f: Dictionary, at: Dictionary, us: bool) -> float:
	var h := float(at["h"])
	var home := float(f.get("home", 0.0)) * HOME_KWH_M2 * (1.0 if us else HOME_ELSEWHERE) / 8760.0
	var work := float(f.get("work", 0.0)) * WORK_KWH_M2 / 8760.0
	return (home * day_value(HOME_DAY, h) + work * day_value(WORK_DAY, h)) * weather_factor(float(at.get("temp", NAN))) \
		+ float(f.get("lights", 0)) * LIGHT_KW * clampf(float(at.get("night", 0.0)), 0.0, 1.0)


static func mean_kw(feeders: Dictionary, us: bool) -> float:
	var s := 0.0
	for k: Variant in feeders:
		var f: Dictionary = feeders[k]
		s += float(f.get("home", 0.0)) * HOME_KWH_M2 * (1.0 if us else HOME_ELSEWHERE) / 8760.0
		s += float(f.get("work", 0.0)) * WORK_KWH_M2 / 8760.0 + float(f.get("lights", 0)) * LIGHT_KW * 0.5
	return s


## One hour. `feeders` {id: {home, work, lights, on}}, `at` {h, temp, night, sun 0..1,
## wind (1 = an ordinary day)}, `mix` {fuel: share of the year}. All in kW:
## {load, lost_lines, lost_town, need, by {fuel: kW}, held_back, feeders {id: kW}}.
## need = load + losses = the sum of `by`.
static func hour(feeders: Dictionary, at: Dictionary, mix: Dictionary, us: bool, mean: float = -1.0) -> Dictionary:
	if mean < 0.0:
		mean = mean_kw(feeders, us)
	var fk := {}
	var load := 0.0
	for k: Variant in feeders:
		var kw := feeder_kw(feeders[k], at, us) if bool(feeders[k].get("on", true)) else 0.0
		fk[k] = kw
		load += kw
	# Losses in a wire grow with the square of what it carries.
	var lost_town := LOSS_TOWN * load * (load / mean if mean > 0.0 else 0.0)
	var lost_lines := LOSS_LINES * (load + lost_town)
	var need := load + lost_town + lost_lines
	var by := supply(need, mean * (1.0 + LOSS_LINES + LOSS_TOWN), at, mix)
	var held := float(by["held_back"])
	by.erase("held_back")
	return {"load": load, "lost_lines": lost_lines, "lost_town": lost_town, "need": need, "by": by,
		"held_back": held, "feeders": fk}


## Who makes `need` kW: each source's share of the year, moved by the hour. Nuclear and
## the rest run flat, hydro and coal turn down part of the way, sun and wind come as
## they come, and what is left goes to gas, oil, hydro and coal. With more sun and wind
## than anyone asks for, the extra is held back (batteries are left out).
static func supply(need: float, mean: float, at: Dictionary, mix: Dictionary) -> Dictionary:
	var by := {}
	var fixed := 0.0
	for f in GridMix.FUELS:
		by[f] = 0.0
	for f: String in STEADY:
		by[f] = float(mix.get(f, 0.0)) * mean * float(STEADY[f])
		fixed += float(by[f])
	by["solar"] = float(mix.get("solar", 0.0)) * mean * clampf(float(at.get("sun", 0.0)), 0.0, 1.0) / SUN_MEAN
	by["wind"] = float(mix.get("wind", 0.0)) * mean * clampf(float(at.get("wind", 1.0)), 0.0, 2.5)
	by["held_back"] = 0.0
	var green := float(by["solar"]) + float(by["wind"])
	var room := need - fixed - green
	if room >= 0.0:
		var w := {}
		var sum := 0.0
		for f: String in ["gas", "oil", "hydro", "coal"]:
			w[f] = float(mix.get(f, 0.0)) * (1.0 - float(STEADY.get(f, 0.0)))
			sum += float(w[f])
		if sum <= 0.0:   # nothing here can follow: all of it does, a little
			for f: String in STEADY:
				w[f] = float(mix.get(f, 0.0))
				sum += float(w[f])
		if sum <= 0.0:
			w = {"other": 1.0}
			sum = 1.0
		for f: String in w:
			by[f] = float(by[f]) + room * float(w[f]) / sum
	elif green > 0.0 and need >= fixed:
		var keep := (need - fixed) / green
		by["held_back"] = green * (1.0 - keep)
		by["solar"] = float(by["solar"]) * keep
		by["wind"] = float(by["wind"]) * keep
	else:   # not even the steady ones are wanted (most of the town is cut off)
		by["held_back"] = green
		by["solar"] = 0.0
		by["wind"] = 0.0
		for f: String in STEADY:
			by[f] = float(by[f]) * (need / fixed if fixed > 0.0 else 0.0)
	return by


## A line's usual load in MW at this voltage; the town's hour against its mean moves it.
static func line_mw(kv: float) -> float:
	if kv <= float(LINE_MW[0][0]):
		return float(LINE_MW[0][1]) * maxf(kv, 0.0) / float(LINE_MW[0][0])
	for i in range(1, LINE_MW.size()):
		if kv <= float(LINE_MW[i][0]):
			var a: Array = LINE_MW[i - 1]
			var b: Array = LINE_MW[i]
			return lerpf(float(a[1]), float(b[1]), (kv - float(a[0])) / (float(b[0]) - float(a[0])))
	return float(LINE_MW[-1][1])
