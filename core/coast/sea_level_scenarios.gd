class_name SeaLevelScenarios
extends RefCounted

## Sea-level rise for the coast (F-005 Phase 5): the measured trend at a
## gauge and future scenarios, as curves of metres against the year. Pure.
##
## Sources:
## - NOAA CO-OPS sea-level trends (`sealvltrends`, every long-term US gauge,
##   inches/decade, linear over the gauge's record). US government work.
## - NOAA 2022 Sea Level Rise Technical Report scenarios per gauge
##   (`slr_projections`: Low … High, relative sea level in cm relative to
##   2005, so land motion is included). US government work.
## - IPCC AR6 WG1 Table 9.9: global mean sea level relative to 1995–2014
##   (centred on 2005), median and likely range, processes of at least medium
##   confidence, plus the low-confidence SSP5-8.5 row (17–83 %). Fox-Kemper et
##   al. 2021, CC BY 4.0. GLOBAL MEAN: no land motion, no regional ocean
##   effects — said wherever it is shown.
##
## A scenario only moves the sea AFTER `HANDOFF_YEAR`: up to then the
## measured trend does (NOAA's own scenarios are anchored on observations to
## 2020), so the two meet without a step.

const BASE_YEAR := 2005.0
const HANDOFF_YEAR := 2020.0
const TREND_EPOCH := 1992.0     # the 1983–2001 tidal datum epoch's middle
const MM_PER_IN_PER_DECADE := 2.54

const NOAA_NAMES := ["Low", "Intermediate-Low", "Intermediate", "Intermediate-High", "High"]

## AR6 Table 9.9 (m, relative to 1995–2014): years, median, likely low, high.
const AR6_YEARS := [2005.0, 2030.0, 2050.0, 2090.0, 2100.0, 2150.0]
const AR6 := {
	"ssp119": {"label": "SSP1-1.9 (very low emissions)",
		"med": [0.0, 0.09, 0.18, 0.35, 0.38, 0.57], "lo": [0.0, 0.08, 0.15, 0.26, 0.28, 0.37],
		"hi": [0.0, 0.12, 0.23, 0.49, 0.55, 0.86]},
	"ssp126": {"label": "SSP1-2.6 (low)",
		"med": [0.0, 0.09, 0.19, 0.39, 0.44, 0.68], "lo": [0.0, 0.08, 0.16, 0.30, 0.32, 0.46],
		"hi": [0.0, 0.12, 0.25, 0.54, 0.62, 0.99]},
	"ssp245": {"label": "SSP2-4.5 (intermediate)",
		"med": [0.0, 0.09, 0.20, 0.48, 0.56, 0.92], "lo": [0.0, 0.08, 0.17, 0.38, 0.44, 0.66],
		"hi": [0.0, 0.12, 0.26, 0.65, 0.76, 1.33]},
	"ssp370": {"label": "SSP3-7.0 (high)",
		"med": [0.0, 0.10, 0.22, 0.56, 0.68, 1.19], "lo": [0.0, 0.08, 0.18, 0.46, 0.55, 0.89],
		"hi": [0.0, 0.12, 0.27, 0.74, 0.90, 1.65]},
	"ssp585": {"label": "SSP5-8.5 (very high)",
		"med": [0.0, 0.10, 0.23, 0.63, 0.77, 1.32], "lo": [0.0, 0.09, 0.20, 0.52, 0.63, 0.98],
		"hi": [0.0, 0.12, 0.29, 0.83, 1.01, 1.88]},
	"ssp585_lc": {"label": "SSP5-8.5 with ice-sheet collapse (low confidence)",
		"med": [0.0, 0.10, 0.24, 0.71, 0.88, 1.98], "lo": [0.0, 0.09, 0.20, 0.52, 0.63, 0.98],
		"hi": [0.0, 0.15, 0.40, 1.30, 1.60, 4.82]},
}
const AR6_ORDER := ["ssp119", "ssp126", "ssp245", "ssp370", "ssp585", "ssp585_lc"]


## The choices for a site: NOAA's five at a US gauge (relative sea level),
## AR6's everywhere (global mean). [{id, label, source}]; "" = none.
static func options(noaa: Dictionary) -> Array:
	var out: Array = [{"id": "", "label": "None (the measured trend only)", "source": ""}]
	var sc: Dictionary = noaa.get("scenarios", {})
	for n in NOAA_NAMES:
		if sc.has(n):
			out.append({"id": "noaa:" + n, "label": "NOAA 2022 " + n + " (this gauge)", "source": "noaa"})
	for k in AR6_ORDER:
		out.append({"id": "ar6:" + k, "label": "IPCC AR6 " + str(AR6[k]["label"]) + ", global mean",
			"source": "ar6"})
	return out


## A scenario's curve: {id, label, source, years, med, lo, hi} (PackedFloat64,
## metres relative to BASE_YEAR); {} when unknown here.
static func curve(id: String, noaa: Dictionary) -> Dictionary:
	if id.begins_with("ar6:"):
		var k := id.substr(4)
		if not AR6.has(k):
			return {}
		var a: Dictionary = AR6[k]
		return {"id": id, "label": "IPCC AR6 " + str(a["label"]), "source": "ar6",
			"years": PackedFloat64Array(AR6_YEARS), "med": PackedFloat64Array(a["med"]),
			"lo": PackedFloat64Array(a["lo"]), "hi": PackedFloat64Array(a["hi"])}
	if id.begins_with("noaa:"):
		var n := id.substr(5)
		var s: Dictionary = (noaa.get("scenarios", {}) as Dictionary).get(n, {})
		if s.is_empty():
			return {}
		var c := s.duplicate()
		c["id"] = id
		c["label"] = "NOAA 2022 " + n
		c["source"] = "noaa"
		return c
	return {}


## Linear between the curve's years; 0 at and before the first, held after
## the last.
static func value_at(years: PackedFloat64Array, vals: PackedFloat64Array, y: float) -> float:
	var n := mini(years.size(), vals.size())
	if n == 0 or is_nan(y):
		return 0.0
	if y <= years[0]:
		return vals[0]
	if y >= years[n - 1]:
		return vals[n - 1]
	var i := 0
	while i < n - 2 and years[i + 1] < y:
		i += 1
	var f := (y - years[i]) / maxf(years[i + 1] - years[i], 1e-9)
	return lerpf(vals[i], vals[i + 1], f)


## The rise a scenario adds on top of the trend in year `y`: the curve's
## change since HANDOFF_YEAR (0 before it).
static func rise_after_handoff(c: Dictionary, y: float, band: String = "med") -> float:
	if c.is_empty() or is_nan(y) or y <= HANDOFF_YEAR:
		return 0.0
	var ys: PackedFloat64Array = c["years"]
	var v: PackedFloat64Array = c.get(band, c["med"])
	return value_at(ys, v, y) - value_at(ys, v, HANDOFF_YEAR)


## NOAA `slr_projections` JSON → {ok, station, name, scenarios: {name:
## {years, med, lo, hi}}} in metres relative to 2005.
static func parse_noaa(text: String) -> Dictionary:
	var d: Variant = JSON.parse_string(text) if not text.strip_edges().is_empty() else null
	if not (d is Dictionary) or not ((d as Dictionary).get("SlrProjections", null) is Array):
		return {"ok": false}
	var by: Dictionary = {}
	var st := ""
	var nm := ""
	for r_v in (d as Dictionary)["SlrProjections"]:
		if not (r_v is Dictionary):
			continue
		var r: Dictionary = r_v
		var sc := str(r.get("scenario", ""))
		if not sc in NOAA_NAMES or r.get("projectionRsl", null) == null:
			continue
		var k := 0.01 if str(r.get("units", "cm")) == "cm" else 1.0
		st = str(r.get("stationId", st))
		nm = str(r.get("stationName", nm))
		if not by.has(sc):
			by[sc] = []
		(by[sc] as Array).append([float(r["projectionYear"]), float(r["projectionRsl"]) * k,
			float(r.get("projectionCiLow", r["projectionRsl"])) * k,
			float(r.get("projectionCiHigh", r["projectionRsl"])) * k])
	var out := {}
	for sc in by:
		var rows: Array = by[sc]
		rows.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
		# Packed arrays fetched from a Dictionary are copies: fill locals.
		var yy := PackedFloat64Array()
		var me := PackedFloat64Array()
		var lo := PackedFloat64Array()
		var hi := PackedFloat64Array()
		for row in rows:
			yy.append(row[0])
			me.append(row[1])
			lo.append(row[2])
			hi.append(row[3])
		out[sc] = {"years": yy, "med": me, "lo": lo, "hi": hi}
	return {"ok": not out.is_empty(), "station": st, "name": nm, "scenarios": out}


## NOAA `sealvltrends` JSON (every gauge) → {station id: {mm_yr, err_mm_yr,
## start_year, end_year, name}}.
static func parse_trends(text: String) -> Dictionary:
	var d: Variant = JSON.parse_string(text) if not text.strip_edges().is_empty() else null
	if not (d is Dictionary) or not ((d as Dictionary).get("SeaLvlTrends", null) is Array):
		return {}
	var out := {}
	for r_v in (d as Dictionary)["SeaLvlTrends"]:
		if not (r_v is Dictionary):
			continue
		var r: Dictionary = r_v
		if r.get("trend", null) == null:
			continue
		var k := MM_PER_IN_PER_DECADE if str(r.get("trendUnits", "")).begins_with("inches") else 1.0
		out[str(r.get("stationId", ""))] = {"mm_yr": float(r["trend"]) * k,
			"err_mm_yr": float(r.get("trendError", 0.0) if r.get("trendError", null) != null else 0.0) * k,
			"start_year": _year_of_mdy(str(r.get("startDate", ""))),
			"end_year": _year_of_mdy(str(r.get("endDate", ""))),
			"name": str(r.get("stationName", ""))}
	return out


static func _year_of_mdy(s: String) -> int:
	var p := s.split("/")
	return int(p[2]) if p.size() == 3 else 0


## Fractional calendar year of hours since J2000 (UTC): TwlModel's rule.
static func year_of_j2000_h(tu: float) -> float:
	return tu / 24.0 / 365.2425 + 2000.0
