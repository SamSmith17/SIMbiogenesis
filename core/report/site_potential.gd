class_name SitePotential
extends RefCounted

## What a site could make from sun, wind, falling water and plant growth, with
## nothing built on it. Pure: no scene, no autoload, no terrain.
##
## Each source gets a rating (RATINGS, worst to best) and a 0..1 score from one
## headline number:
##   solar    kWh a year per kWp installed (a reference 1 kWp array)
##   wind     kWh a year per kW rated (a reference small turbine, 20 m hub)
##   hydro    mean continuous watts from the fall of the site's own water
##   biomass  dry matter grown per hectare a year (net primary production)
##
## The rating thresholds are this game's own bands (estimates), written once in
## BANDS. The physics behind each number is cited where it is used.

const RATINGS: Array[String] = ["Poor", "Low", "Moderate", "Good", "Excellent"]
const UNKNOWN := "Unknown"

## Lower edge of Low, Moderate, Good, Excellent for each source's number.
const BANDS := {
	"solar": [800.0, 1100.0, 1400.0, 1700.0],      # kWh/kWp a year
	"wind": [440.0, 1050.0, 1750.0, 2630.0],       # kWh/kW a year (CF 5/12/20/30 %)
	"hydro": [30.0, 200.0, 1000.0, 5000.0],        # W continuous
	"biomass": [3.0, 7.0, 12.0, 18.0],             # t dry matter / ha a year
}
const SOURCES: Array[String] = ["solar", "wind", "hydro", "biomass"]
const SOURCE_WORDS := {"solar": "Solar", "wind": "Wind", "hydro": "Hydro", "biomass": "Biomass"}

const HOURS_PER_YEAR := 8760.0
const SECONDS_PER_YEAR := 31536000.0
const RHO_WATER := 1000.0
const G := 9.80665

## Reference wind turbine: the graph's own default small turbine (1 kW rated at
## 11 m/s, 2.1 m rotor), so a reference number and a placed default turbine
## agree. Open-ground roughness 0.03 m (WMO grass); real sites among trees do
## worse.
const WIND_REF_SPECS := {"rated_w": 1000.0, "rated_ms": 11.0, "cut_in_ms": 3.0, "cut_out_ms": 20.0,
	"rotor_diameter_m": 2.1, "cp_peak": 0.42, "generator_efficiency": 0.90, "surface_roughness_m": 0.03}
const WIND_REF_HUBS: Array[float] = [10.0, 20.0, 30.0]
## The hub height the rating reads (a guyed small-wind tower).
const WIND_RATING_HUB := 1

## Water to wire efficiency of a small hydro set (turbine x generator x drive).
## 50 % is the usual planning figure for micro-hydro (Paish 2002 gives 60-80 %
## for good turbines alone; pipes, generator and part-flow running take the rest).
const HYDRO_EFFICIENCY := 0.5
## Share of a year's rain that runs off open ground: the stream model's own
## rational-method coefficient (StreamHydraulics / WaterNetwork use 0.25).
const RUNOFF_COEFF := 0.25

## Heat in dry plant matter (lower heating value, ~18 MJ/kg = 5 kWh/kg).
const BIOMASS_KWH_PER_KG := 5.0
## Share of each year's growth that can be cut for fuel and still leave the
## land growing as much next year (an estimate: woody share of what grows above
## ground, with litter left for the soil).
const BIOMASS_HARVEST_SHARE := 0.25


# ---------------------------------------------------------------------------
# Ratings
# ---------------------------------------------------------------------------

## 0..4 = RATINGS index; -1 for a number that is not known.
static func rating_index(source: String, value: float) -> int:
	if is_nan(value) or not BANDS.has(source):
		return -1
	var b: Array = BANDS[source]
	var idx := 0
	for i in b.size():
		if value >= float(b[i]):
			idx = i + 1
	return idx


static func rating_word(idx: int) -> String:
	return RATINGS[idx] if idx >= 0 and idx < RATINGS.size() else UNKNOWN


## 0..1 along the whole scale, continuous inside each band (0.2 a band), so a
## gauge moves with the number and not only with the word.
static func score(source: String, value: float) -> float:
	if is_nan(value) or not BANDS.has(source):
		return 0.0
	var b: Array = BANDS[source]
	var edges: Array[float] = [0.0]
	for e in b:
		edges.append(float(e))
	edges.append(float(b[b.size() - 1]) * 1.6)
	var v := maxf(value, 0.0)
	for i in range(edges.size() - 1):
		if v < edges[i + 1]:
			return (float(i) + (v - edges[i]) / maxf(edges[i + 1] - edges[i], 1e-9)) / 5.0
	return 1.0


# ---------------------------------------------------------------------------
# Wind
# ---------------------------------------------------------------------------

## kW a reference 1 kW turbine makes at `hub_m` when the 10 m wind is `wind_10m`.
static func wind_ref_kw(wind_10m: float, hub_m: float) -> float:
	if is_nan(wind_10m):
		return 0.0
	var specs := WIND_REF_SPECS.duplicate()
	specs["hub_height_m"] = hub_m
	return WindTurbineSource.power_kw_from_graph_specs(specs, 12.0, maxf(wind_10m, 0.0))


static func capacity_factor(kwh_per_kw: float) -> float:
	return kwh_per_kw / HOURS_PER_YEAR


# ---------------------------------------------------------------------------
# Hydro
# ---------------------------------------------------------------------------

## P = rho g Q H eta (watts), Q in litres a second, H in metres.
static func hydro_power_w(q_lps: float, head_m: float, eta: float = HYDRO_EFFICIENCY) -> float:
	return RHO_WATER * G * maxf(q_lps, 0.0) / 1000.0 * maxf(head_m, 0.0) * eta


## Mean flow (L/s) a catchment sends past a point over a year of `precip_mm`.
static func runoff_lps(area_m2: float, precip_mm: float, coeff: float = RUNOFF_COEFF) -> float:
	return maxf(area_m2, 0.0) * maxf(precip_mm, 0.0) / 1000.0 * coeff / SECONDS_PER_YEAR * 1000.0


## Energy (kWh) in `volume_l` litres held `head_m` above where it would be used.
static func stored_kwh(volume_l: float, head_m: float, eta: float = HYDRO_EFFICIENCY) -> float:
	return maxf(volume_l, 0.0) * G * maxf(head_m, 0.0) * eta / 3.6e6


## Reads a terrain survey (SiteHydroSurvey.survey) and a year's rain into the
## hydro answer. A survey with no terrain gives {known: false}.
##   {known, relief_m, streams [{name, drop_m, q_lps, power_w, kwh_year}],
##    bodies [{label, area_m2, head_m, volume_l, kwh}], stream_w, runoff_w,
##    runoff_kwh_year, stored_kwh, power_w, kwh_year, best}
static func hydro(survey: Dictionary, precip_mm: float) -> Dictionary:
	if survey.is_empty() or not bool(survey.get("known", false)):
		return {"known": false}
	var relief := float(survey.get("relief_m", 0.0))
	var streams: Array = []
	var stream_w := 0.0
	for s_v in survey.get("streams", []):
		var s: Dictionary = s_v
		var q := float(s.get("base_lps", 0.0)) + runoff_lps(float(s.get("catchment_m2", 0.0)), precip_mm)
		var drop := float(s.get("drop_m", 0.0))
		var w := hydro_power_w(q, drop)
		# The best single stream, never the sum: a tributary's water is also
		# in the stream it joins, and one scheme is what gets built.
		stream_w = maxf(stream_w, w)
		streams.append({"name": str(s.get("name", "")), "drop_m": drop, "q_lps": q, "power_w": w,
			"kwh_year": w * HOURS_PER_YEAR / 1000.0, "length_m": float(s.get("length_m", 0.0)),
			"id": str(s.get("id", ""))})
	streams.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["power_w"]) > float(b["power_w"]))
	var bodies: Array = []
	var stored := 0.0
	for b_v in survey.get("bodies", []):
		var b: Dictionary = b_v
		var head := float(b.get("head_m", 0.0))
		var kwh := stored_kwh(float(b.get("volume_l", 0.0)), head)
		stored += kwh
		var row := b.duplicate()
		row["kwh"] = kwh
		bodies.append(row)
	bodies.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["kwh"]) > float(b["kwh"]))
	# Rain on the site itself, falling half the site's relief on its way out:
	# what a pond and a pipe could catch where no stream is mapped.
	var runoff_q := runoff_lps(float(survey.get("area_m2", 0.0)), precip_mm)
	var runoff_w := hydro_power_w(runoff_q, relief * 0.5)
	var power := maxf(stream_w, runoff_w)
	return {"known": true, "relief_m": relief, "streams": streams, "bodies": bodies,
		"stream_w": stream_w, "runoff_w": runoff_w, "runoff_lps": runoff_q,
		"runoff_kwh_year": runoff_w * HOURS_PER_YEAR / 1000.0, "stored_kwh": stored,
		"power_w": power, "kwh_year": power * HOURS_PER_YEAR / 1000.0,
		"best": "stream" if stream_w >= runoff_w and stream_w > 0.0 else "runoff"}


# ---------------------------------------------------------------------------
# Biomass
# ---------------------------------------------------------------------------

## Net primary production, g dry matter per m2 a year: the Miami model (Lieth
## 1975), the smaller of what the warmth and what the rain allow.
static func npp_g_m2(mean_temp_c: float, precip_mm: float) -> float:
	if is_nan(mean_temp_c) or is_nan(precip_mm):
		return NAN
	var by_t := 3000.0 / (1.0 + exp(1.315 - 0.119 * mean_temp_c))
	var by_p := 3000.0 * (1.0 - exp(-0.000664 * maxf(precip_mm, 0.0)))
	return minf(by_t, by_p)


## {known, npp_t_ha, limit "warmth"|"rain", fuel_t_ha, heat_mwh_ha}
static func biomass(mean_temp_c: float, precip_mm: float) -> Dictionary:
	var npp := npp_g_m2(mean_temp_c, precip_mm)
	if is_nan(npp):
		return {"known": false}
	var by_t := 3000.0 / (1.0 + exp(1.315 - 0.119 * mean_temp_c))
	var t_ha := npp / 100.0
	var fuel := t_ha * BIOMASS_HARVEST_SHARE
	return {"known": true, "npp_t_ha": t_ha, "limit": "warmth" if by_t <= npp + 1e-6 else "rain",
		"fuel_t_ha": fuel, "heat_mwh_ha": fuel * 1000.0 * BIOMASS_KWH_PER_KG / 1000.0}


# ---------------------------------------------------------------------------
# The four answers
# ---------------------------------------------------------------------------

## One row per source: {id, name, known, value, unit, rating, word, score, line}.
## `d` is a SiteReportData; `hydro_res` is hydro()'s answer; `forest` is
## {trees, area_m2} of what stands on the site now (may be empty).
static func assess(d: SiteReportData, hydro_res: Dictionary, forest: Dictionary = {}) -> Array:
	var out: Array = []
	# Solar.
	var sol := d.solar_kwh_per_kwp if d.has_weather or d.solar_kwh_per_kwp > 0.0 else NAN
	out.append(_row("solar", sol, "kWh/kWp a year", "%.0f",
		"Panels at the best fixed tilt. %.1f sun hours a day on level ground." % d.solar_peak_sun_hours))
	# Wind.
	var wv := NAN
	if d.has_weather and d.wind_ref_kwh_per_kw.size() > WIND_RATING_HUB:
		wv = d.wind_ref_kwh_per_kw[WIND_RATING_HUB]
	out.append(_row("wind", wv, "kWh/kW a year", "%.0f",
		("Mean wind %.1f m/s at 10 m; a small turbine on a %d m tower runs at %.0f %% of its rating." % [
			d.wind_mean_speed_ms, int(WIND_REF_HUBS[WIND_RATING_HUB]), capacity_factor(wv) * 100.0])
		if not is_nan(wv) else "No wind record for this site yet."))
	# Hydro.
	var hv := float(hydro_res.get("power_w", NAN)) if bool(hydro_res.get("known", false)) else NAN
	var hline := "No terrain to read here."
	if not is_nan(hv):
		var n_s := (hydro_res.get("streams", []) as Array).size()
		if str(hydro_res.get("best", "")) == "stream":
			var top: Dictionary = (hydro_res["streams"] as Array)[0]
			hline = "The best of %s falls %s m through the site at about %.0f L/s." % [
				("%d streams" % n_s) if n_s != 1 else "one stream", ("%.0f" if float(top.get("drop_m", 0.0)) >= 2.0 else "%.1f") % float(top.get("drop_m", 0.0)), float(top.get("q_lps", 0.0))]
		else:
			hline = "No stream with a useful fall; rain on the site drops %.0f m across it." % float(hydro_res.get("relief_m", 0.0))
	var hrow := _row("hydro", hv, "W all year", "%.0f", hline)
	if not is_nan(hv) and hv >= 1000.0:
		hrow["shown"] = "%.1f" % (hv / 1000.0)
		hrow["unit"] = "kW all year"
	out.append(hrow)
	# Biomass.
	var bio := biomass(d.temp_annual_mean_c, d.precip_annual_mm) if d.has_weather else {"known": false}
	var bv := float(bio.get("npp_t_ha", NAN)) if bool(bio.get("known", false)) else NAN
	var bline := "No climate record for this site yet."
	if not is_nan(bv):
		bline = "Growth is held back by %s. About %.1f MWh of fuel heat a hectare a year." % [
			str(bio["limit"]), float(bio["heat_mwh_ha"])]
		if int(forest.get("trees", 0)) > 0:
			bline += " %d trees stand on the site now." % int(forest["trees"])
	out.append(_row("biomass", bv, "t/ha a year", "%.1f", bline))
	return out


static func _row(id: String, value: float, unit: String, fmt: String, line: String) -> Dictionary:
	var idx := rating_index(id, value)
	return {"id": id, "name": SOURCE_WORDS[id], "known": idx >= 0, "value": value, "unit": unit,
		"shown": (fmt % value) if idx >= 0 else "?", "rating": idx, "word": rating_word(idx),
		"score": score(id, value), "line": line}


## Colour for a rating index (-1 unknown): red, amber, gold, green, cyan.
static func rating_color(idx: int) -> Color:
	match idx:
		0: return Color(0.937, 0.267, 0.267)
		1: return Color(0.961, 0.620, 0.043)
		2: return Color(1.000, 0.816, 0.310)
		3: return Color(0.149, 0.902, 0.467)
		4: return Color(0.133, 0.827, 0.933)
	return Color(0.392, 0.447, 0.545)
