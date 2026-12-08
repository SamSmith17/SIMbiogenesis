class_name TwlModel
extends RefCounted

## Total water level at the coast as a PURE FUNCTION OF THE SIM CLOCK — the
## one number every coastal consumer reads (the sea plane and its reach mask,
## the tide lane, later surge hazards, F-006 water damage, F-004 past seas).
##
## A model is an ordered list of TERMS, summed. Each term is a dict
## {id, kind, tier, label, enabled, …}; `eval_term` dispatches on kind:
##   datum    — constant `m`: station MSL → the DEM's datum (MSL − NAVD88 at a
##              CO-OPS station; 0 abroad, where global DEMs sit on EGM ≈ MSL)
##   offset   — constant `m`: the player's calibration
##   trend    — `mm_yr` × (years since `epoch_year`), held from `until_year`
##   scenario — a sea-level-rise curve (`years`, `m`): its change since
##              `from_year`, 0 before it (SeaLevelScenarios)
##   harmonic — TideHarmonics.prep() in `prep`: the tide about MSL
##   series   — values `v` every `step_h` from `t0` (hours since J2000, UTC),
##              linear; outside the series or across a NAN gap it is 0
## Every level is metres in the DEM's own vertical datum (what
## TerrainLoader's heights + centre elevation are in).
##
## Absolute hours are the LOCAL zone clock (CelestialClock: rounded meridian +
## the US daylight rule everywhere — the sun's simplification, so the tide
## jumps an hour at each daylight change like the sun does). `utc_j2000_h`
## undoes that with the clock's own rule; pinned against CelestialClock in the
## selftest. Never hand absolute time to a shader: push metres.

const KINDS := ["datum", "offset", "trend", "scenario", "harmonic", "series"]
## The slow part of the level: what `msl_at` sums and `msl_year` pins.
const MSL_KINDS := ["datum", "offset", "trend", "scenario"]
## Worst-first: a model's tier is its worst enabled term's.
const TIERS := ["schematic", "simplified", "modelled", "estimated", "measured"]
const J2000_ABS_H := 17522868.0

var terms: Array = []
var datum_name := "NAVD88"
var zone_meridian_deg := 0.0
var dst_rule := "us"   # "us" | "none"
## A fixed calendar year for the trend and scenario terms (NAN = the clock's
## year): the sea of 2100 under today's tides.
var msl_year := NAN
## A storm's rise of the sea (F-048 slice 7a): abs_h -> metres, added to the level and shown as its
## own part "storm" ("simplified"). Invalid = nothing: every number is then the same bits as
## without it. It is NOT a term, so the tide's own maths (next_king_tide, the tide lane) never see it.
## `storm_sig` changes whenever the storm's answers do (caches key on the signature).
var storm_fn := Callable()
var storm_sig := ""


## No terms at all: level_at() is NAN (draw no sea).
static func blank() -> TwlModel:
	return TwlModel.new()


func add(term: Dictionary) -> TwlModel:
	var t := term.duplicate()
	if not t.has("enabled"):
		t["enabled"] = true
	terms.append(t)
	return self


func set_enabled(id: String, on: bool) -> void:
	for t_v in terms:
		if str((t_v as Dictionary).get("id", "")) == id:
			(t_v as Dictionary)["enabled"] = on


func term(id: String) -> Dictionary:
	for t_v in terms:
		if str((t_v as Dictionary).get("id", "")) == id:
			return t_v
	return {}


func is_blank() -> bool:
	for t_v in terms:
		if bool((t_v as Dictionary).get("enabled", true)):
			return false
	return true


# --------------------------------------------------------------- term makers

static func term_datum(m: float, tier: String, label: String = "Datum shift") -> Dictionary:
	return {"id": "datum", "kind": "datum", "tier": tier, "label": label, "m": m}


static func term_offset(m: float, label: String = "Calibration") -> Dictionary:
	return {"id": "offset", "kind": "offset", "tier": "measured", "label": label, "m": m}


static func term_trend(mm_yr: float, epoch_year: float, tier: String = "measured",
		until_year: float = INF) -> Dictionary:
	return {"id": "trend", "kind": "trend", "tier": tier, "label": "Sea-level trend",
		"mm_yr": mm_yr, "epoch_year": epoch_year, "until_year": until_year}


## A scenario curve (metres against the year) counted from `from_year`.
static func term_scenario(years: PackedFloat64Array, m: PackedFloat64Array, from_year: float,
		tier: String = "modelled", label: String = "Sea-level scenario") -> Dictionary:
	return {"id": "scenario", "kind": "scenario", "tier": tier, "label": label,
		"years": years, "m": m, "from_year": from_year}


static func term_harmonic(harcon: Array, tier: String, label: String = "Tide") -> Dictionary:
	return {"id": "tide", "kind": "harmonic", "tier": tier, "label": label,
		"prep": TideHarmonics.prep(harcon), "n": harcon.size()}


static func term_series(t0_j2000_h: float, step_h: float, values: PackedFloat64Array,
		id: String = "series", tier: String = "modelled", label: String = "Sea level") -> Dictionary:
	return {"id": id, "kind": "series", "tier": tier, "label": label,
		"t0": t0_j2000_h, "step_h": maxf(step_h, 1e-6), "v": values}


# ------------------------------------------------------------------- time

## Hours since J2000.0 (UTC) of a local absolute-hours instant, by the clock's
## zone rule. Pure; equals CelestialClock.abs_hours_to_julian_day_utc.
static func utc_j2000_h(abs_h: float, meridian_deg: float, rule: String) -> float:
	var off := meridian_deg / 15.0
	if rule == "us" and _us_dst(abs_h):
		off += 1.0
	return abs_h - off - J2000_ABS_H


func to_utc(abs_h: float) -> float:
	return utc_j2000_h(abs_h, zone_meridian_deg, dst_rule)


## The inverse: the local absolute hours of a UTC instant (the daylight test
## is made on the first guess, which is right except inside the repeated hour).
static func local_abs_h(t_j2000_h: float, meridian_deg: float, rule: String) -> float:
	var guess := t_j2000_h + J2000_ABS_H + meridian_deg / 15.0
	if rule == "us" and _us_dst(guess + 1.0) and _us_dst(guess):
		guess += 1.0
	return guess


static func _days_before_year(y: int) -> int:
	var yy := y - 1
	return 365 * yy + yy / 4 - yy / 100 + yy / 400


static func _is_leap(y: int) -> bool:
	return (y % 4 == 0 and y % 100 != 0) or y % 400 == 0


static func date_of_abs_h(h: float) -> Dictionary:
	var days := int(floor(h / 24.0))
	var y := int(floor(float(days) / 365.2425)) + 1
	while _days_before_year(y) > days:
		y -= 1
	while _days_before_year(y + 1) <= days:
		y += 1
	var doy := days - _days_before_year(y) + 1
	var dim := [31, 29 if _is_leap(y) else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	var m := 1
	for k in 12:
		if doy <= int(dim[k]):
			m = k + 1
			break
		doy -= int(dim[k])
	return {"year": y, "month": m, "day": doy, "hour": h - float(days) * 24.0}


## US rule (CelestialClock._calculate_dst_for_date): 2nd Sunday of March 2:00
## to the 1st Sunday of November 2:00, on the local clock.
static func _us_dst(abs_h: float) -> bool:
	var d := date_of_abs_h(abs_h)
	var m := int(d["month"])
	if m < 3 or m > 11:
		return false
	if m > 3 and m < 11:
		return true
	var y := int(d["year"])
	var day := int(d["day"])
	var hr := float(d["hour"])
	if m == 3:
		var s2 := _nth_sunday(y, 3, 2)
		return day > s2 or (day == s2 and hr >= 2.0)
	var s1 := _nth_sunday(y, 11, 1)
	return day < s1 or (day == s1 and hr < 2.0)


static func _nth_sunday(y: int, m: int, n: int) -> int:
	var a := (14 - m) / 12
	var yy := y - a
	var mm := m + 12 * a - 2
	var dow := (1 + yy + yy / 4 - yy / 100 + yy / 400 + (31 * mm) / 12) % 7
	return 1 + (7 - dow) % 7 + (n - 1) * 7


# ------------------------------------------------------------------- level

## One term's contribution (m) at UTC hours since J2000. `year` (finite)
## replaces the instant's year for the trend and scenario terms.
static func eval_term(t: Dictionary, tu: float, year: float = NAN) -> float:
	match str(t.get("kind", "")):
		"datum", "offset":
			return float(t.get("m", 0.0))
		"trend":
			var y := year if is_finite(year) else tu / 24.0 / 365.2425 + 2000.0
			y = minf(y, float(t.get("until_year", INF)))
			return float(t.get("mm_yr", 0.0)) * 0.001 * (y - float(t.get("epoch_year", 1992.0)))
		"scenario":
			var ys := year if is_finite(year) else tu / 24.0 / 365.2425 + 2000.0
			var y0 := float(t.get("from_year", 2020.0))
			if ys <= y0:
				return 0.0
			var yy: PackedFloat64Array = t.get("years", PackedFloat64Array())
			var mm: PackedFloat64Array = t.get("m", PackedFloat64Array())
			return SeaLevelScenarios.value_at(yy, mm, ys) - SeaLevelScenarios.value_at(yy, mm, y0)
		"harmonic":
			return TideHarmonics.height(t.get("prep", {}), tu)
		"series":
			var v: PackedFloat64Array = t.get("v", PackedFloat64Array())
			if v.is_empty():
				return 0.0
			var f := (tu - float(t["t0"])) / float(t["step_h"])
			if f < 0.0 or f > float(v.size() - 1):
				return 0.0
			if f >= float(v.size() - 1):
				return 0.0 if is_nan(v[-1]) else v[-1]
			var i := mini(int(floor(f)), v.size() - 2) if v.size() > 1 else 0
			if v.size() == 1:
				return 0.0 if is_nan(v[0]) else v[0]
			var a := v[i]
			var b := v[i + 1]
			if is_nan(a) or is_nan(b):
				return 0.0
			return lerpf(a, b, f - float(i))
	return 0.0


## Level (m, DEM datum) at a local absolute-hours instant; NAN when blank.
func level_at(abs_h: float) -> float:
	if is_blank():
		return NAN
	var tu := to_utc(abs_h)
	var s := 0.0
	for t_v in terms:
		var t: Dictionary = t_v
		if bool(t.get("enabled", true)):
			s += eval_term(t, tu, msl_year)
	if storm_fn.is_valid():
		s += storm_at(abs_h)
	return s


## The storm's part (m) at a local instant; 0 when none is set or it has no answer.
func storm_at(abs_h: float) -> float:
	if not storm_fn.is_valid():
		return 0.0
	var v := float(storm_fn.call(abs_h))
	return v if is_finite(v) else 0.0


## The slow part only (datum, calibration, trend, scenario): mean sea level
## at an instant, no tide or surge. NAN when blank.
func msl_at(abs_h: float) -> float:
	if is_blank():
		return NAN
	return msl_at_utc(to_utc(abs_h))


## The trend + scenario part alone at UTC hours `tu` and the calendar year
## `year` (NAN = tu's own year, never `msl_year`): what a gauge's reading at
## that hour already contains, so a measured surge hour can be counted
## without it.
func rise_at_utc(tu: float, year: float = NAN) -> float:
	var s := 0.0
	for t_v in terms:
		var t: Dictionary = t_v
		var k := str(t.get("kind", ""))
		if bool(t.get("enabled", true)) and (k == "trend" or k == "scenario"):
			s += eval_term(t, tu, year)
	return s


func msl_at_utc(tu: float) -> float:
	var s := 0.0
	for t_v in terms:
		var t: Dictionary = t_v
		if bool(t.get("enabled", true)) and str(t.get("kind", "")) in MSL_KINDS:
			s += eval_term(t, tu, msl_year)
	return s


## Every term's part plus the total and the worst tier.
func breakdown_at(abs_h: float) -> Dictionary:
	var out := {"total": NAN, "tier": tier(), "datum": datum_name, "parts": {}}
	if is_blank():
		return out
	var tu := to_utc(abs_h)
	var s := 0.0
	var parts := {}
	for t_v in terms:
		var t: Dictionary = t_v
		if not bool(t.get("enabled", true)):
			continue
		var v := eval_term(t, tu, msl_year)
		parts[str(t.get("id", ""))] = v
		s += v
	if storm_fn.is_valid():
		var sv := storm_at(abs_h)
		parts["storm"] = sv
		s += sv
		out["tier"] = _worse_tier(str(out["tier"]), "simplified")
	out["total"] = s
	out["parts"] = parts
	return out


## The highest level between t0 and t1 (local absolute hours).
func max_between(t0: float, t1: float, step_h: float = 0.1) -> float:
	if is_blank():
		return NAN
	var best := -INF
	var t := t0
	while t <= t1:
		best = maxf(best, level_at(t))
		t += maxf(step_h, 0.01)
	return maxf(best, level_at(t1))


static func _worse_tier(a: String, b: String) -> String:
	return a if TIERS.find(a) < TIERS.find(b) else b


## The worst tier among the enabled terms (and a set storm's "simplified").
func tier() -> String:
	var worst := TIERS.size() - 1
	var any := false
	for t_v in terms:
		var t: Dictionary = t_v
		if not bool(t.get("enabled", true)):
			continue
		any = true
		worst = mini(worst, maxi(TIERS.find(str(t.get("tier", "schematic"))), 0))
	if not any:
		return "none"
	if storm_fn.is_valid():
		worst = mini(worst, TIERS.find("simplified"))
	return str(TIERS[worst])


## Changes whenever the level any instant would show changes.
func signature() -> String:
	var parts: PackedStringArray = [datum_name, "%.2f" % zone_meridian_deg, dst_rule,
		"y%.3f" % msl_year if is_finite(msl_year) else "y-"]
	for t_v in terms:
		var t: Dictionary = t_v
		var k := str(t.get("kind", ""))
		var s := "%s:%s:%s" % [str(t.get("id", "")), k, "1" if bool(t.get("enabled", true)) else "0"]
		match k:
			"datum", "offset":
				s += ":%.4f" % float(t.get("m", 0.0))
			"trend":
				s += ":%.3f:%.2f:%s" % [float(t.get("mm_yr", 0.0)), float(t.get("epoch_year", 0.0)),
					str(t.get("until_year", INF))]
			"scenario":
				s += ":%.2f:%d:%d" % [float(t.get("from_year", 0.0)), hash(t.get("years", [])), hash(t.get("m", []))]
			"harmonic":
				var acc := 0.0
				for r_v in (t.get("prep", {}) as Dictionary).get("rows", []):
					var r: Dictionary = r_v
					acc += float(r["H"]) * 1000.0 + float(r["k"])
				s += ":%d:%.3f" % [int(t.get("n", 0)), acc]
			"series":
				var v: PackedFloat64Array = t.get("v", PackedFloat64Array())
				s += ":%.3f:%d:%d" % [float(t.get("t0", 0.0)), v.size(), hash(v)]
		parts.append(s)
	if storm_fn.is_valid():
		parts.append("storm:" + storm_sig)
	return "|".join(parts)
