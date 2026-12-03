class_name PasserbyRates
extends RefCounted

## How many passers-by walk in (F-041 P11). Pure.
##
## ALL OF THESE ARE ESTIMATES. There is no pedestrian-count source in the
## repo; the figures are chosen so a pedestrian plaza in a tourist hub (the
## Berlin demo) is busy, a residential street has a person every few minutes
## and a farm track has nearly nobody. P12 tunes them against the gift loop.
##
## A rate is people per hour entering the walk region at ONE entry (a place
## where a walkable way crosses the region's edge), at the peak of the day
## curve, for a way of that class.

const PER_H := {
	"pedestrian": 150.0, "footway": 60.0, "path": 20.0, "steps": 10.0,
	"cycleway": 15.0, "living_street": 40.0, "residential": 25.0,
	"unclassified": 10.0, "road": 15.0, "service": 8.0,
	"tertiary": 30.0, "secondary": 40.0, "primary": 40.0, "trunk": 10.0,
	"track": 1.0, "bridleway": 1.0, "busway": 0.0, "festival": 5.0,
}
const DEFAULT_PER_H := 5.0

## [hour, factor] — near nothing at night, a morning ramp, flat through the
## day, an evening fall. Estimates.
const DAY_CURVE := [[0.0, 0.04], [5.0, 0.04], [7.0, 0.35], [9.0, 0.8], [11.0, 1.0],
	[18.0, 1.0], [20.0, 0.7], [22.0, 0.3], [24.0, 0.04]]

const MODE_OFF := "off"
const MODE_FEW := "few"
const MODE_CITY := "city"
const MODES: Array = [MODE_OFF, MODE_FEW, MODE_CITY]

## The most walkers alive at once.
const MAX_LIVE := 400
## A walker who would need longer than this to cross is not made (a path
## winding through the whole region).
const MAX_WALK_S := 1800.0
const SPEED_MIN := 1.2
const SPEED_SPAN := 0.3


static func mode_scale(mode: String) -> float:
	match mode:
		MODE_FEW:
			return 0.25
		MODE_CITY:
			return 1.0
	return 0.0


static func valid_mode(mode: String) -> String:
	return mode if MODES.has(mode) else MODE_OFF


## The day curve at a clock hour (0..24, wraps).
static func day_curve(hour: float) -> float:
	var h := fposmod(hour, 24.0)
	for i in range(1, DAY_CURVE.size()):
		var a: Array = DAY_CURVE[i - 1]
		var b: Array = DAY_CURVE[i]
		if h <= float(b[0]):
			var u := (h - float(a[0])) / maxf(float(b[0]) - float(a[0]), 1e-9)
			return lerpf(float(a[1]), float(b[1]), clampf(u, 0.0, 1.0))
	return float(DAY_CURVE[DAY_CURVE.size() - 1][1])


static func class_per_h(cls: String) -> float:
	return float(PER_H.get(cls, DEFAULT_PER_H))


## Longer ways carry more (a way is a street of that length, cut at the edge
## of the region): sqrt of its length in the region, clamped.
static func length_factor(len_m: float) -> float:
	return clampf(sqrt(maxf(len_m, 0.0) / 50.0), 0.5, 1.5)


## People per hour at one entry (class + the length of the way where it
## enters), at the peak of the day curve and scale 1.
static func entry_peak_per_h(cls: String, len_m: float) -> float:
	return class_per_h(cls) * length_factor(len_m)


## People per hour at an entry at a clock hour, for a mode's scale.
static func entry_rate_per_h(peak_per_h: float, hour: float, scale: float) -> float:
	return peak_per_h * day_curve(hour) * scale


## The mean number alive at once for a total arrival rate (people per hour)
## and a mean walk of `mean_s` seconds (Little's law).
static func expected_live(total_per_h: float, mean_s: float) -> float:
	return total_per_h / 3600.0 * mean_s
