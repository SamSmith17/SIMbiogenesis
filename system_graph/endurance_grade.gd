class_name EnduranceGrade
extends RefCounted

## How long a site runs if every shipment stops, living only on the flows it
## is allowed, starting in a bad week (F-053 phase 3a, "Cabin air contract"
## in plans/BIOSPHERE_CLOSURE_PLAN.md). Pure and O(channels): ClosureMetrics
## builds the inputs, the view (3b) passes the bad week.
##
## Per channel, per DAY:
##   avail    = renewable (+ reliance for energy when energy import is allowed)
##   net_bad  = demand - avail x bad_frac      net_mean = demand - avail
##   S7 = S - 7 net_bad
##   S7 <= 0 (and net_bad > 0)  -> days = S / net_bad
##   else net_mean <= 0         -> indefinite (a flag; days = INF)
##   else                       -> days = 7 + S7 / net_mean
## Reliance and drawdown are never available. The grade is the minimum over
## channels. An open site living on sun, rain, wind and the sky is indefinite.

const RENEWABLE := "renewable"
const RELIANCE := "reliance"
const DRAWDOWN := "drawdown"
const INTERNAL := "internal"
const CLASSES := [RENEWABLE, RELIANCE, DRAWDOWN, INTERNAL]

## Survival channels. Waste is not one. An atmosphere channel exists only for
## a seal; its keys are "atmosphere.o2@<seal id>" / "atmosphere.co2@<seal id>".
const SURVIVAL_CHANNELS := ["energy", "water", "food", "atmosphere"]
const BAD_WEEK_DAYS := 7.0

## The fallback bad week when the view has no weather archive; the grade is
## then marked est. sun 0.35: a week of overcast passes roughly a third of
## clear-sky irradiance as diffuse light (est). rain 0: a week with no rain
## at all, which every climate has (est, conservative). wind 0.3 (est).
const BAD_WEEK_EST := {"sun_frac": 0.35, "rain_frac": 0.0, "wind_frac": 0.3}

## Which weather a channel's renewable supply follows when the caller gives no
## mix: "steady" supply (a well within recharge, recycling) is weather-free.
const DEFAULT_MIX := {"energy": "sun", "water": "rain", "food": "sun", "atmosphere": "sun"}
const MIX_KEYS := ["sun", "rain", "wind", "steady"]

## Well recharge as a share of mean annual precipitation, by UNEP aridity
## class (aridity index AI = P / PET; UNEP 1992 World Atlas of
## Desertification). Arid and semi-arid: Scanlon et al. 2006, Hydrol. Process.
## 20:3335 (area averages 0.1-5 % of precipitation): hyper-arid 0.1 % (the low
## end), arid 1 %, semi-arid 3 % (inside the range). Dry sub-humid 10 % and
## humid 20 %: est (wetter climates commonly recharge 10-30 %).
const RECHARGE_FRACTION := {
	"hyper_arid": 0.001, "arid": 0.01, "semi_arid": 0.03, "dry_subhumid": 0.10, "humid": 0.20,
}
const HOURS_PER_YEAR := 8766.0
const WELL_PRESET_NAME := "Well Pump"


# --- the grade ------------------------------------------------------------------

## channels: {key: {demand}} or {key: demand}, per day.
## stocks: {key: usable stock above its floor} (same unit as demand x day).
## supply_by_class: {key: {renewable, reliance, drawdown, internal, mix
##   {sun, rain, wind, steady: weights}}}, per day.
## bad_week: {sun_frac, rain_frac, wind_frac}; empty -> BAD_WEEK_EST (est).
## opts: energy_import_allowed (bool), occupants (int).
## Returns {days, person_days, limiting_channel (base name), limiting_key,
## per_channel {key: {...}}, indefinite, est}. days is INF when indefinite;
## persist through record_fields(), never raw.
static func compute(channels: Dictionary, stocks: Dictionary, supply_by_class: Dictionary,
		bad_week: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var est := bad_week.is_empty() or bool(bad_week.get("est", false))
	var bw: Dictionary = BAD_WEEK_EST if bad_week.is_empty() else bad_week
	var energy_open := bool(opts.get("energy_import_allowed", false))
	var per: Dictionary = {}
	var best := INF
	var best_key := ""
	for key_v in channels.keys():
		var key := str(key_v)
		var cv: Variant = channels[key_v]
		var demand := float((cv as Dictionary).get("demand", 0.0)) if cv is Dictionary else float(cv)
		if not (demand > 0.0):
			continue
		var sup: Dictionary = supply_by_class.get(key, {}) as Dictionary
		var base := base_channel(key)
		var renewable := maxf(float(sup.get(RENEWABLE, 0.0)), 0.0)
		var reliance := maxf(float(sup.get(RELIANCE, 0.0)), 0.0)
		var mix: Dictionary = sup.get("mix", {}) as Dictionary
		if mix.is_empty():
			mix = {str(DEFAULT_MIX.get(base, "steady")): 1.0}
		var frac := bad_week_frac(mix, bw)
		var avail := renewable
		var bad_avail := renewable * frac
		if base == "energy" and energy_open:
			# Bought power does not care about the weather.
			avail += reliance
			bad_avail += reliance
		var stock := maxf(float(stocks.get(key, 0.0)), 0.0)
		var r := channel_days(demand, avail, bad_avail, stock)
		r["demand"] = demand
		r["stock"] = stock
		r["renewable"] = renewable
		r["bad_frac"] = frac
		r["excluded"] = (0.0 if base == "energy" and energy_open else reliance) \
				+ maxf(float(sup.get(DRAWDOWN, 0.0)), 0.0)
		per[key] = r
		if float(r["days"]) < best:
			best = float(r["days"])
			best_key = key
	var occ := int(opts.get("occupants", 0))
	var indefinite := best == INF
	return {
		"days": best,
		"person_days": best * float(occ) if occ > 0 else best,
		"limiting_channel": base_channel(best_key) if not indefinite else "",
		"limiting_key": best_key if not indefinite else "",
		"per_channel": per,
		"indefinite": indefinite,
		"est": est,
	}


## One channel's days from per-day demand, the renewable available on a mean
## day and in the bad week, and its stock. {days, indefinite, net_bad, net_mean}.
static func channel_days(demand: float, avail_mean: float, avail_bad: float, stock: float) -> Dictionary:
	var net_bad := demand - avail_bad
	var net_mean := demand - avail_mean
	var s := maxf(stock, 0.0)
	var s7 := s - BAD_WEEK_DAYS * net_bad
	var days := INF
	if s7 <= 0.0 and net_bad > 0.0:
		days = s / net_bad
	elif net_mean > 0.0:
		days = BAD_WEEK_DAYS + maxf(s7, 0.0) / net_mean
	return {"days": days, "indefinite": days == INF, "net_bad": net_bad, "net_mean": net_mean}


## The share of a channel's renewable that survives the bad week: the mix's
## weights against {sun_frac, rain_frac, wind_frac}; "steady" keeps 1.
static func bad_week_frac(mix: Dictionary, bad_week: Dictionary) -> float:
	var total := 0.0
	var kept := 0.0
	for k_v in mix.keys():
		var w := maxf(float(mix[k_v]), 0.0)
		if w <= 0.0:
			continue
		total += w
		var f := 1.0
		match str(k_v):
			"sun":
				f = float(bad_week.get("sun_frac", 1.0))
			"rain":
				f = float(bad_week.get("rain_frac", 1.0))
			"wind":
				f = float(bad_week.get("wind_frac", 1.0))
		kept += w * clampf(f, 0.0, 1.0)
	return kept / total if total > 0.0 else 1.0


## "atmosphere.o2@seal1" -> "atmosphere".
static func base_channel(key: String) -> String:
	return key.get_slice("@", 0).get_slice(".", 0)


# --- supply classes -------------------------------------------------------------

## A supply's class, derived (never saved). A user node may override with a
## valid `specs.supply_class`. ctx: {sealed} (the item is inside an active
## seal). The class is a FACT: grid is reliance even where energy import is
## allowed; EnduranceGrade.compute's energy_import_allowed is the policy that
## lets reliance count for the energy channel.
## A well is RENEWABLE up to its recharge (well_split gives the drawdown).
## A seal's leak-in is reliance, but it is not an item: ClosureMetrics puts
## it on the atmosphere channel's reliance.
static func supply_class_of(item: Dictionary, ctx: Dictionary = {}) -> String:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var own := str(specs.get("supply_class", ""))
	if CLASSES.has(own):
		return own
	var ty := str(item.get("type", ""))
	match ty:
		"catchment", "pbi", "plant", "panel", "wind", "hydro":
			return RENEWABLE
		"resource":
			if bool(specs.get("allow_negative", false)) or bool(specs.get("unlimited", false)):
				return RELIANCE
			if bool(specs.get("mined", false)):
				return DRAWDOWN
			return INTERNAL
		"processor":
			if bool(specs.get("counts_as_import", false)) or bool(specs.get("material_import", false)):
				return RELIANCE
			if is_well(item):
				return RENEWABLE
			if str(specs.get("air", "")) == "condense" and not bool(ctx.get("sealed", false)):
				# An atmospheric water generator draws on the open sky.
				return RENEWABLE
			return INTERNAL
	return INTERNAL


## A groundwater well: has `recharge_lph`, or is named "Well Pump" (copy
## number ignored), or pumps water out of nothing (no inputs, a water output,
## no air mode: an atmospheric water generator condenses the sky, not ground).
static func is_well(item: Dictionary) -> bool:
	if str(item.get("type", "")) != "processor":
		return false
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	if specs.has("recharge_lph"):
		return true
	var nm := str(specs.get("name", item.get("label", "")))
	var re := RegEx.new()
	re.compile("\\s+\\d+$")
	if re.sub(nm, "") == WELL_PRESET_NAME:
		return true
	if bool(specs.get("counts_as_import", false)) or str(MassBalance.air_for(item)) != "":
		return false
	if not (specs.get("inputs", []) as Array).is_empty():
		return false
	for o in specs.get("outputs", []) as Array:
		if o is Dictionary and ResourceKinds.normalize_kind(str((o as Dictionary).get("kind", ""))) == "water":
			return true
	return false


## The UNEP class of an aridity index (P / PET).
static func aridity_class(ai: float) -> String:
	if ai < 0.05:
		return "hyper_arid"
	if ai < 0.20:
		return "arid"
	if ai < 0.50:
		return "semi_arid"
	if ai < 0.65:
		return "dry_subhumid"
	return "humid"


## A class name or an aridity index -> the recharge fraction.
static func recharge_fraction(aridity: Variant) -> float:
	var cls := aridity_class(float(aridity)) if (aridity is float or aridity is int) else str(aridity)
	return float(RECHARGE_FRACTION.get(cls, RECHARGE_FRACTION["semi_arid"]))


## The default recharge budget, L/h: area x mean annual precipitation x the
## recharge fraction / 8766 h (1 mm over 1 m2 is 1 L).
static func default_recharge_lph(area_m2: float, precip_mm_per_year: float, aridity: Variant) -> float:
	return maxf(area_m2, 0.0) * maxf(precip_mm_per_year, 0.0) * recharge_fraction(aridity) / HOURS_PER_YEAR


## A well's output split: up to the recharge is renewable, the excess drawdown.
static func well_split(output_lph: float, recharge_lph: float) -> Dictionary:
	var out := maxf(output_lph, 0.0)
	var rech := maxf(recharge_lph, 0.0)
	return {RENEWABLE: minf(out, rech), DRAWDOWN: maxf(out - rech, 0.0)}


# --- records ----------------------------------------------------------------------

## The endurance fields a high-score record keeps: {} when the metrics carry
## no grade; never INF (JSON has none): an indefinite grade stores the flag only.
static func record_fields(metrics: Dictionary) -> Dictionary:
	if not metrics.has("endurance_indefinite"):
		return {}
	if bool(metrics["endurance_indefinite"]):
		return {"endurance_indefinite": true}
	return {"endurance_indefinite": false,
		"endurance_days": float(metrics.get("endurance_days", 0.0)),
		"endurance_limiting": str(metrics.get("endurance_limiting", ""))}


## A stored record read back: {present, indefinite, days}. A record from
## before endurance existed is ABSENT (shown as a dash), never zero.
static func from_record(entry: Dictionary) -> Dictionary:
	if not entry.has("endurance_indefinite"):
		return {"present": false, "indefinite": false, "days": 0.0}
	var ind := bool(entry["endurance_indefinite"])
	return {"present": true, "indefinite": ind,
		"days": INF if ind else float(entry.get("endurance_days", 0.0))}
