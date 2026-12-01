class_name CoastSurge
extends RefCounted

## Storm surge and flood thresholds for the coast (F-005 Phase 3) — pure.
##
## SURGE is everything the astronomical tide does not explain. Where a NOAA
## gauge has data it is MEASURED: the observed hourly height minus OUR tide
## prediction (TideHarmonics on the same constituents), so the replayed total
## water level equals the observation exactly. It carries the real storm
## surge, wind setup, seasonal and sea-level-rise offsets and every
## non-tidal wiggle. Elsewhere, and past the data, a SIMPLIFIED surge comes
## from the inverse barometer: −1 cm per hPa above 1013.25 hPa (Pugh 1987,
## Tides, Surges and Mean Sea-Level §7.2; the static response, ~0.99 cm/hPa).
## It misses wind setup, so it underestimates tropical cyclones badly (said
## in the UI).
##
## A year of surge is one hourly series from 1 January 00:00 UTC, NAN where
## nothing is known (TwlModel reads NAN as 0).
##
## FLOOD THRESHOLDS are NOAA's own (CO-OPS flood levels: NWS minor / moderate
## / major where set, else NOS's), on the station datum, turned to metres
## about MSL. Without them: MHHW + 0.3 / 0.6 / 1.0 m (labelled "estimated").

## Inverse barometer (m per hPa) and reference pressure.
const IB_M_PER_HPA := 0.01
const P_REF_HPA := 1013.25
## Fallback flood bands above mean higher-high water (m).
const FALLBACK_MINOR_M := 0.3
const FALLBACK_MODERATE_M := 0.6
const FALLBACK_MAJOR_M := 1.0
## Severity: from this far under minor flooding up to 0.35 at minor, 0.65 at
## moderate, 1.0 at major.
const ONSET_BELOW_MINOR_M := 0.3
## A high water this far over MHHW is called a king tide.
const KING_TIDE_OVER_MHHW_M := 0.25
## Open-Meteo sea-level pressure (keyless): the ERA5 archive for a year and
## the forecast (7 days back, 16 ahead). Sent: the site's coordinates only.
const PRESSURE_ARCHIVE := "https://archive-api.open-meteo.com/v1/archive?latitude=%.4f&longitude=%.4f&start_date=%s&end_date=%s&hourly=pressure_msl&timezone=GMT"
const PRESSURE_FORECAST := "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&hourly=pressure_msl&past_days=7&forecast_days=16&timezone=GMT"


static func is_leap(y: int) -> bool:
	return (y % 4 == 0 and y % 100 != 0) or y % 400 == 0


static func hours_in_year(y: int) -> int:
	return 8784 if is_leap(y) else 8760


## Hours since J2000 (UTC) of 1 January 00:00 of `year`.
static func year_t0(year: int) -> float:
	return MarineApi.iso_to_j2000_h("%04d-01-01T00:00" % year)


## The calendar year (UTC) of hours-since-J2000 t.
static func year_of(t: float) -> int:
	var y := int(floor(2000.0 + (t + 12.0) / 24.0 / 365.2425))
	while year_t0(y) > t:
		y -= 1
	while year_t0(y + 1) <= t:
		y += 1
	return y


## An empty year (all NAN).
static func blank_year(year: int) -> PackedFloat64Array:
	var v := PackedFloat64Array()
	v.resize(hours_in_year(year))
	v.fill(NAN)
	return v


## Put rows of {t: "YYYY-MM-DD HH:MM", v: "…"} (CO-OPS, GMT) on a year's
## hourly slots. Only rows on the whole hour land (6-minute data keeps its
## :00 samples). Returns how many slots were set.
static func put_rows(year_v: PackedFloat64Array, year: int, rows: Array) -> int:
	var t0 := year_t0(year)
	var n := 0
	for r_v in rows:
		if not (r_v is Dictionary):
			continue
		var r: Dictionary = r_v
		var ts := str(r.get("t", ""))
		var vs := str(r.get("v", ""))
		if ts.length() < 16 or vs.is_empty() or not ts.ends_with(":00"):
			continue
		var i := int(round(MarineApi.iso_to_j2000_h(ts) - t0))
		if i < 0 or i >= year_v.size():
			continue
		year_v[i] = float(vs)
		n += 1
	return n


## CO-OPS datagetter rows ({data: [{t, v}]}); [] on an error body.
static func parse_rows(text: String) -> Array:
	var d: Variant = JSON.parse_string(text) if not text.strip_edges().is_empty() else null
	if not (d is Dictionary) or not ((d as Dictionary).get("data", null) is Array):
		return []
	return (d as Dictionary)["data"]


## Observed heights (about MSL) → surge: observed minus the tide predicted
## by `prep` at the same hour. NAN stays NAN.
static func residual(obs: PackedFloat64Array, year: int, prep: Dictionary) -> PackedFloat64Array:
	var out := obs.duplicate()
	var t0 := year_t0(year)
	for i in out.size():
		if not is_nan(out[i]):
			out[i] = out[i] - TideHarmonics.height(prep, t0 + float(i))
	return out


## Sea-level pressure (hPa) → the static inverse-barometer response (m).
static func inverse_barometer(p_hpa: float) -> float:
	if is_nan(p_hpa):
		return NAN
	return -(p_hpa - P_REF_HPA) * IB_M_PER_HPA


## Open-Meteo hourly `pressure_msl` ({hourly: {time, pressure_msl}}, GMT) onto
## a year's slots as the inverse-barometer surge. Returns slots set.
static func put_pressure(year_v: PackedFloat64Array, year: int, text: String, only_gaps: bool = true) -> int:
	var d: Variant = JSON.parse_string(text) if not text.strip_edges().is_empty() else null
	if not (d is Dictionary) or not ((d as Dictionary).get("hourly", null) is Dictionary):
		return 0
	var h: Dictionary = (d as Dictionary)["hourly"]
	var ts: Variant = h.get("time", null)
	var ps: Variant = h.get("pressure_msl", null)
	if not (ts is Array) or not (ps is Array):
		return 0
	var t0 := year_t0(year)
	var n := 0
	for k in (ts as Array).size():
		var pv: Variant = (ps as Array)[k]
		if pv == null:
			continue
		var i := int(round(MarineApi.iso_to_j2000_h(str((ts as Array)[k])) - t0))
		if i < 0 or i >= year_v.size():
			continue
		if only_gaps and not is_nan(year_v[i]):
			continue
		year_v[i] = inverse_barometer(float(pv))
		n += 1
	return n


## CO-OPS flood levels (station datum) → {minor, moderate, major, source}
## about MSL using the station's datums; the fallback from MHHW when absent.
static func flood_levels(levels_text: String, datums: Dictionary) -> Dictionary:
	var d: Variant = JSON.parse_string(levels_text) if not levels_text.strip_edges().is_empty() else null
	var v: Dictionary = datums.get("values", {})
	var msl := float(v.get("MSL", NAN))
	var out := {}
	if d is Dictionary and not is_nan(msl):
		# One agency's set, never a mix (at South Beach NWS has no major and
		# NOS's major sits under NWS's moderate). The fuller set wins; on a tie
		# NOS (Sweet et al. 2018's national thresholds, consistent everywhere).
		var dd: Dictionary = d
		var best := ""
		var best_n := 0
		for ag in ["nos", "nws"]:
			var n := 0
			for band in ["minor", "moderate", "major"]:
				if dd.get(ag + "_" + band, null) != null:
					n += 1
			if n > best_n:
				best = ag
				best_n = n
		if best_n > 0:
			for band in ["minor", "moderate", "major"]:
				var x: Variant = dd.get(best + "_" + band, null)
				if x != null:
					out[band] = float(x) - msl
			out["source"] = best.to_upper()
	var mhhw := float(v.get("MHHW", NAN)) - msl if v.has("MHHW") and not is_nan(msl) else NAN
	return complete(out, mhhw)


## Fill missing bands from MHHW (about MSL), keeping the order minor <
## moderate < major.
static func complete(levels: Dictionary, mhhw_msl: float) -> Dictionary:
	var out := levels.duplicate()
	var base := mhhw_msl if not is_nan(mhhw_msl) else 1.0
	if not out.has("minor"):
		out["minor"] = base + FALLBACK_MINOR_M
		out["source"] = "estimated"
	if not out.has("moderate"):
		out["moderate"] = maxf(float(out["minor"]) + 0.2, base + FALLBACK_MODERATE_M)
	if not out.has("major"):
		out["major"] = maxf(float(out["moderate"]) + 0.3, base + FALLBACK_MAJOR_M)
	if not out.has("source"):
		out["source"] = "estimated"
	return out


## Storm-surge hazard severity 0..1 from a total water level and its bands
## (all in one datum).
static func severity(twl: float, minor: float, moderate: float, major: float) -> float:
	if is_nan(twl) or is_nan(minor):
		return 0.0
	var onset := minor - ONSET_BELOW_MINOR_M
	if twl <= onset:
		return 0.0
	if twl < minor:
		return 0.35 * (twl - onset) / ONSET_BELOW_MINOR_M
	if twl < moderate:
		return 0.35 + 0.30 * (twl - minor) / maxf(moderate - minor, 0.01)
	if twl < major:
		return 0.65 + 0.35 * (twl - moderate) / maxf(major - moderate, 0.01)
	return 1.0


## "minor" | "moderate" | "major" | "" for a level.
static func band(twl: float, minor: float, moderate: float, major: float) -> String:
	if is_nan(twl):
		return ""
	if twl >= major:
		return "major"
	if twl >= moderate:
		return "moderate"
	if twl >= minor:
		return "minor"
	return ""


## Is a predicted high water a king tide? {king, over_mhhw, spring (0..1),
## perigee (0..1)} — high over MHHW by the margin; the readout says why
## (the Moon new or full, and near perigee).
static func king_tide(high_m: float, mhhw_m: float, t_j2000_h: float) -> Dictionary:
	var info := TideHarmonics.moon_phase_info(t_j2000_h)
	var over := high_m - mhhw_m
	var anomaly := float(info["anomaly"])
	var perigee := 0.5 + 0.5 * cos(deg_to_rad(anomaly))
	return {"king": over >= KING_TIDE_OVER_MHHW_M, "over_mhhw": over,
		"spring": maxf(float(info["spring"]), 0.0), "perigee": perigee}
