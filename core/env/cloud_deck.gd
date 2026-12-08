class_name CloudDeck
extends RefCounted

## What the sky holds, by cloud type: up to three layers plus convective cells,
## resolved from ONE weather sample (F-042, plans/CLOUD_TYPES_PLAN.md Phase 1).
##
## A pure, static, autoload-free sky model on the DaylightModel / HazardState
## pattern, so it compiles under --script and is pinned by
## core/env/cloud_deck_selftest.gd.
##
## THE CLOUDS CHANGE ONLY THE SKY. `cloud_cover` stays the physics input; PV,
## `weather_light_factor`, the challenge bake, the sim pre-render and simkit
## never read a genus, a deck or any of the new weather variables.
##
## Determinism: the deck is a pure function of the sample, the absolute hour
## and the site seed (an explicit integer hash, never randf, never hash() of a
## float). Cells are born, grow, drift and die as pure functions of abs_hour, so
## they scrub both ways and move continuously.
##
## Every output is finite whatever the input: `clampf` does NOT filter NaN and
## the weather arrays carry real null hours, so every number is passed through
## `_fin` / `_num` first.
##
## Heights are metres ABOVE THE SITE'S GROUND. `to_uniforms(deck, ground_y)`
## adds the ground's world Y.

## Ids are mirrored by the sky shader's constants (Phase 3) and pinned by the
## selftest. Never reorder; append only.
enum Genus { NONE, ST, SC, CU, TCU, CB, NS, AC, AS, CS, CI, CC }
## How a layer is drawn: a flat sheet, a field of cells, rolls, streaks, towers,
## waves (undulatus: crests standing across the wind).
enum Org { SHEET, CELLS, ROLLS, STREAKS, TOWERS, WAVES }

## The share of the hours with the best of wave weather in which a genus shows them, and the
## score taken when the upper air is not known. Estimates.
const WAVE_SHARE := {Genus.AC: 0.75, Genus.CC: 0.85, Genus.AS: 0.45, Genus.SC: 0.45}
const WAVE_BLIND := 0.3

const MAX_LAYERS := 3
const MAX_CELLS := 8
const EARTH_R_M := 6371000.0
## Espy (1836): the lifting condensation level rises ~125 m per degree of
## dew-point depression (Lawrence 2005, BAMS 86:225).
const LCL_M_PER_C := 125.0
const LCL_MIN_M := 150.0
const LCL_MAX_M := 4000.0
## A layer thinner than this is not drawn.
const MIN_LAYER_COVER := 0.02
## Never claim a fully closed sky: 1 - prod(1 - c) cannot reach 1 with c < 1.
const MAX_TOTAL := 0.995

## The life of a convective cell, hours, ranges the cell's own seed picks from. It GROWs to its
## full height, stands for HOLD, is eaten away from its base up in FADE; a Cb's anvil starts to spread
## near the end of the growth and outlives the tower, thinning over the last ANVIL_THIN of LIFE.
## After Byers and Braham 1949 (a cell's three stages are about 20-30 min each).
const TCU_GROW_H := Vector2(0.35, 0.5)
const TCU_HOLD_H := Vector2(0.1, 0.25)
const TCU_FADE_H := Vector2(0.25, 0.35)
const CB_GROW_H := Vector2(0.5, 0.75)
const CB_HOLD_H := Vector2(0.4, 0.8)
const CB_FADE_H := Vector2(0.35, 0.5)
const CB_LIFE_H := 2.8
const CB_ANVIL_THIN_H := 0.7
## How deep an anvil is (the shader's CL_ANVIL_DEPTH_KM mirrors it), and how far the updraught's
## dome stands over its flat top while the cell is at its strongest.
const CB_ANVIL_DEPTH_M := 2500.0
const CB_OVERSHOOT_M := 1100.0
## How far an anvil spreads (its radius, m), by the cell's seed and how strong the storms are.
const CB_ANVIL_RADIUS_M := Vector2(9000.0, 24000.0)
## Cells are born in the hour slots [h-3, h].
const CELL_SLOTS_BACK := 3

const GENUS_NAMES := {
	Genus.ST: "stratus", Genus.SC: "stratocumulus", Genus.CU: "cumulus",
	Genus.TCU: "towering cumulus", Genus.CB: "cumulonimbus", Genus.NS: "nimbostratus",
	Genus.AC: "altocumulus", Genus.AS: "altostratus", Genus.CS: "cirrostratus",
	Genus.CI: "cirrus", Genus.CC: "cirrocumulus",
}

const PRESET_NAMES := ["clear", "fair_cu", "sc_overcast", "ns_rain", "tcu", "cb_anvil",
	"ac", "as", "cs_halo", "ci"]

## The 22 degree halo's inner edge: the minimum deviation of a 60 degree ice
## prism at n = 1.31 (Greenler 1980, "Rainbows, Halos, and Glories"; Tape 1994).
## Mirrored by CL_HALO_DEG in core/env/sky_clouds.gdshaderinc.
const HALO_DEG := 21.84

## The halo rule (`ice_halo`). The share of time the crystals are good enough for a ring is
## set by the first two, over a walk that takes about half a day to change; the temperatures
## are where clean plates and columns grow. Estimates: no dataset knows crystal shape.
const HALO_LUCK_FROM := 0.58
const HALO_LUCK_FULL := 0.86
const HALO_COLD_FROM_C := -22.0
const HALO_COLD_FULL_C := -38.0
## Hours between the knots of the slow random walks (`_slow_u`).
const SLOW_U_H := 9.0

const _M32 := 0xFFFFFFFF


# ---------------------------------------------------------------------------
# The identity and the plain helpers
# ---------------------------------------------------------------------------

## The identity element: a clear sky. `to_uniforms(blank())` is all zeros.
static func blank() -> Dictionary:
	return {"layers": [], "cells": [], "source": "none", "inferred": true, "total_cover": 0.0}


## Lifting condensation level, metres above ground (Espy 1836: 125 m per C of
## dew-point depression), clamped to 150-4000 m. An unknown temperature or dew
## point assumes a 6 C depression (750 m).
static func lcl_m(t_c: float, td_c: float) -> float:
	var spread := 6.0
	if is_finite(t_c) and is_finite(td_c):
		spread = maxf(t_c - td_c, 0.0)
	return clampf(LCL_M_PER_C * spread, LCL_MIN_M, LCL_MAX_M)


## Tropopause height, metres: ~16 km in the tropics, ~11 km at mid-latitudes,
## ~9 km at the poles (the standard climatology; linear between 20, 45 and 70
## degrees). Seasonal and day-to-day variation is ignored.
static func tropopause_m(lat_deg: float) -> float:
	var a := absf(_fin(lat_deg, 40.0))
	return _pl(a, 16000.0, 11000.0, 9000.0)


## A stable per-site integer seed. Rounds to 0.01 degree and mixes with an
## explicit integer hash (never hash() of a float: it is not stable and rounds
## nothing). Always positive and below 2^31.
static func site_seed(lat: float, lon: float) -> int:
	var ilat := roundi(_fin(lat, 0.0) * 100.0) + 9000
	var ilon := roundi(_fin(lon, 0.0) * 100.0) + 18000
	return _mix(_mix(ilat, ilon), 0x51ED) & 0x7FFFFFFF


## Piecewise-linear in |lat| through values at 20, 45 and 70 degrees.
static func _pl(alat: float, v20: float, v45: float, v70: float) -> float:
	if alat <= 20.0:
		return v20
	if alat <= 45.0:
		return lerpf(v20, v45, (alat - 20.0) / 25.0)
	if alat <= 70.0:
		return lerpf(v45, v70, (alat - 45.0) / 25.0)
	return v70


## The WMO cloud etages by latitude (International Cloud Atlas): low 0-2 km;
## mid 2-4 / 7 / 8 km; high 3-8 / 5-13 / 6-18 km in polar / temperate / tropical
## regions.
static func etages(lat_deg: float) -> Dictionary:
	var a := absf(_fin(lat_deg, 40.0))
	return {
		"mid_lo": 2000.0,
		"mid_hi": _pl(a, 8000.0, 7000.0, 4000.0),
		"high_lo": _pl(a, 6000.0, 5000.0, 3000.0),
		"high_hi": _pl(a, 18000.0, 13000.0, 8000.0),
	}


static func _fin(x: float, fallback: float) -> float:
	return x if is_finite(x) else fallback


static func _c01(x: float) -> float:
	return clampf(_fin(x, 0.0), 0.0, 1.0)


## A dictionary number, `fallback` when missing, non-numeric or not finite.
static func _num(s: Dictionary, key: String, fallback: float) -> float:
	var v: Variant = s.get(key, null)
	if v is float or v is int:
		var f := float(v)
		if is_finite(f):
			return f
	return fallback


## Overlap total of independent layers: 1 - prod(1 - c).
static func _overlap(covers: Array) -> float:
	var keep := 1.0
	for c in covers:
		keep *= 1.0 - clampf(_fin(float(c), 0.0), 0.0, 1.0)
	return clampf(1.0 - keep, 0.0, 1.0)


# --- the integer hash (lowbias32, 32-bit lanes: no 64-bit overflow quirks) ----

static func _h32(x_in: int) -> int:
	var x := x_in & _M32
	x = ((x ^ (x >> 16)) * 0x7feb352d) & _M32
	x = ((x ^ (x >> 15)) * 0x846ca68b) & _M32
	return (x ^ (x >> 16)) & _M32


static func _mix(a: int, b: int) -> int:
	return _h32(_h32(a) ^ ((_h32(b) * 0x9E3779B1) & _M32) ^ 0x85EBCA6B)


## 0..1 from (seed, key).
static func _u(seed: int, key: int) -> float:
	return float(_mix(seed, key) & 0xFFFFFF) / 16777215.0


## A 0..1 value that WANDERS: the hash at knots SLOW_U_H hours apart, eased between
## them. What an hour's `_u` used to give (a layer's height inside its band, how it is
## organised) is a property of the air mass: re-drawn every hour it made every deck
## jump up and down once an hour.
static func _slow_u(site_seed: int, abs_hour: float, key: int) -> float:
	var x := (abs_hour if is_finite(abs_hour) else 0.0) / SLOW_U_H + float(key) * 0.37
	var k := int(floor(x))
	var f := x - float(k)
	f = f * f * (3.0 - 2.0 * f)
	var s := _mix(site_seed, key)
	return lerpf(_u(s, k), _u(s, k + 1), f)


static func _hour_key(abs_hour: float) -> int:
	return int(floor(abs_hour)) if is_finite(abs_hour) else 0


# ---------------------------------------------------------------------------
# The sample, normalised
# ---------------------------------------------------------------------------

## Fills defaults and clamps. NaN is KEPT for the inputs whose absence means
## something (cape, li, fzl, the cover split, td, wind).
static func _derive(s: Dictionary) -> Dictionary:
	var d := {}
	var t_raw := _num(s, "t_c", NAN)
	var td_raw := _num(s, "td_c", NAN)
	var t := t_raw if is_finite(t_raw) else 15.0
	var td := td_raw if is_finite(td_raw) else t - 6.0
	td = minf(td, t)
	d["t"] = clampf(t, -80.0, 60.0)
	d["td"] = clampf(td, -90.0, 60.0)
	d["has_td"] = is_finite(td_raw) and is_finite(t_raw)
	d["lcl"] = lcl_m(float(d["t"]), float(d["td"]) if bool(d["has_td"]) else NAN)
	d["rh"] = _rh_pct(float(d["t"]), float(d["td"]))
	d["precip"] = maxf(_num(s, "precip_mmh", 0.0), 0.0)
	d["showers"] = maxf(_num(s, "showers_mmh", 0.0), 0.0)
	d["lat"] = clampf(_num(s, "lat_deg", 40.0), -90.0, 90.0)
	d["hour"] = fposmod(_num(s, "local_hour", 12.0), 24.0)
	d["doy"] = clampi(roundi(_num(s, "doy", 172.0)), 1, 366)
	var sa := _num(s, "sun_sin_alt", NAN)
	if not is_finite(sa):
		# No sun supplied: a rough diurnal estimate from the clock hour.
		sa = 0.8 * sin(PI * (float(d["hour"]) - 6.0) / 12.0)
	d["sin_alt"] = clampf(sa, -1.0, 1.0)
	d["cc"] = _opt01(s, "cc")
	d["cc_low"] = _opt01(s, "cc_low")
	d["cc_mid"] = _opt01(s, "cc_mid")
	d["cc_high"] = _opt01(s, "cc_high")
	d["cape"] = _num(s, "cape", NAN)
	d["li"] = _num(s, "li", NAN)
	d["fzl"] = _num(s, "fzl_m", NAN)
	var w := _num(s, "wcode", NAN)
	d["wcode"] = roundi(w) if is_finite(w) else -1
	d["wl"] = _num(s, "wind_low_ms", NAN)
	d["wld"] = _num(s, "wind_low_dir", NAN)
	d["wh"] = _num(s, "wind_high_ms", NAN)
	d["whd"] = _num(s, "wind_high_dir", NAN)
	var air: Variant = s.get("air", [])
	d["air"] = air if air is Array else []
	d["low_delta"] = clampf(_num(s, "low_delta", 0.0), -1.0, 1.0)
	d["has_split"] = is_finite(float(d["cc_low"])) or is_finite(float(d["cc_mid"])) \
		or is_finite(float(d["cc_high"]))
	return d


static func _opt01(s: Dictionary, key: String) -> float:
	var v := _num(s, key, NAN)
	return clampf(v, 0.0, 1.0) if is_finite(v) else NAN


## Relative humidity, percent (Magnus form, Alduchov & Eskridge 1996).
static func _rh_pct(t_c: float, td_c: float) -> float:
	var e := 17.625 * td_c / (243.04 + td_c) - 17.625 * t_c / (243.04 + t_c)
	return clampf(100.0 * exp(e), 0.0, 100.0)


## 1 at the summer solstice of the site's hemisphere, 0 at the winter one; 1
## all year inside the tropics.
static func _warm_season(doy: int, lat: float) -> float:
	if absf(lat) < 20.0:
		return 1.0
	var peak := 172.0 if lat >= 0.0 else 355.0
	return 0.5 + 0.5 * cos(TAU * (float(doy) - peak) / 365.0)


# ---------------------------------------------------------------------------
# The low-layer decision
# ---------------------------------------------------------------------------

## Which low cloud this hour holds, and by which path the decision was made.
## Order of precedence (the rule table in the plan):
##   Cb > Ns > TCu > Cu > St > Sc, with a residual (Sc under a 60 % deck, else
##   Cu by day / Sc by night) so the low cover never vanishes unexplained.
## The CONVECTIVE decision is taken from CAPE / LI / thunder-and-shower codes
## ONLY when those exist (the forecast window). On archive days they do not:
## the ERA5 archive returns CAPE / LI / freezing level as null and its weather
## code never carries shower or thunder codes (measured 2026-12-04: a May 2024
## Oklahoma month with 15.6 mm/h rain shows only 0,1,2,3,51-55,61-65). An
## archive code of 61-65 therefore says nothing about thunder; it is read as a
## cover / precip-intensity hint only, and convection comes from the proxy
## (rain rate, low cover, local hour, temperature, season).
static func _classify_low(d: Dictionary) -> Dictionary:
	var precip := float(d["precip"])
	var showers := float(d["showers"])
	var cape := float(d["cape"])
	var li := float(d["li"])
	var wcode := int(d["wcode"])
	var thunder := wcode == 95 or wcode == 96 or wcode == 99
	var shower_code := wcode >= 80 and wcode <= 82
	var model_conv := is_finite(cape) or is_finite(li) or thunder or (wcode >= 80 and wcode <= 86)
	var sin_alt := float(d["sin_alt"])
	var hour := float(d["hour"])
	var sun_up := sin_alt > 0.05
	var late := hour >= 17.5 or sin_alt < 0.15
	var lcl := float(d["lcl"])
	var cc := float(d["cc"])
	var low := float(d["cc_low"])
	var mid := float(d["cc_mid"])
	if not is_finite(low):
		low = cc if is_finite(cc) else 0.0
	if not is_finite(mid):
		mid = cc if is_finite(cc) else 0.0
	low = clampf(low + float(d["low_delta"]), 0.0, 1.0)
	var spread := float(d["t"]) - float(d["td"])
	var warm := _warm_season(int(d["doy"]), float(d["lat"]))
	# Heating guess when the model gives no instability.
	var proxy_heated := sin_alt > 0.25 and spread >= 4.0 and float(d["t"]) > 8.0
	var stable := false
	if is_finite(cape):
		stable = cape < 50.0 or (is_finite(li) and li > 2.0)
	elif is_finite(li):
		stable = li > 2.0
	else:
		stable = not proxy_heated
	var steady := precip >= 0.5 and showers < 0.25 * precip and not shower_code
	var ns_ok := steady and low > 0.8 and mid > 0.8 \
		and (not is_finite(cape) or cape < 100.0)
	var genus: int = Genus.NONE
	var rule := ""
	if model_conv:
		if thunder or (is_finite(cape) and cape > 1000.0 and (showers > 0.0 or precip > 1.0)):
			genus = Genus.CB
			rule = "cb"
		elif ns_ok:
			genus = Genus.NS
			rule = "ns"
		elif (is_finite(cape) and cape >= 300.0 and sun_up) or (shower_code and not thunder):
			genus = Genus.TCU
			rule = "tcu"
	else:
		var proxy_conv := precip >= 4.0 and (not is_finite(low) or low < 0.9) \
			and hour >= 12.0 and hour < 20.0 and float(d["t"]) > 18.0 and warm >= 0.3
		if ns_ok:
			genus = Genus.NS
			rule = "ns"
		elif proxy_conv:
			genus = Genus.CB if precip >= 6.0 else Genus.TCU
			rule = "proxy_conv"
	if genus == Genus.NONE:
		var cu_ok := false
		if model_conv:
			cu_ok = sun_up and lcl > 500.0 and ((is_finite(cape) and cape > 0.0) or (is_finite(li) and li < 2.0))
		else:
			cu_ok = sun_up and lcl > 500.0 and proxy_heated
		if bool(d["has_td"]) and lcl < 300.0 and float(d["rh"]) >= 95.0 and low > 0.5 and stable \
				and precip < 0.5:
			genus = Genus.ST
			rule = "st"
		elif low > 0.6 and (stable or late or (not model_conv and low > 0.85)):
			genus = Genus.SC
			rule = "sc"
		elif cu_ok:
			genus = Genus.CU
			rule = "cu"
		elif low >= 0.04:
			# Residual low cover: cumulus by day over a warm surface, else a sheet.
			genus = Genus.CU if (sun_up and low <= 0.6) else Genus.SC
			rule = "residual"
	return {"genus": genus, "rule": rule, "model_conv": model_conv, "stable": stable,
		"sun_up": sun_up, "late": late, "thunder": thunder, "low": low}


## The convective call alone, for callers that need "is this hour a thunderstorm"
## without a whole deck (the extreme-weather evaluators: one decision for the sky
## and the hazard). Same input keys as `resolve`; only the low-layer rule runs.
## Returns {genus, cb (a thunderstorm), rule, model_conv, thunder, level}, where
## `level` is `thunder_level` (0 unless the genus is Cb).
static func convective_call(s: Dictionary) -> Dictionary:
	var d := _derive(s)
	var cls := _classify_low(d)
	var genus: int = int(cls["genus"])
	return {"genus": genus, "cb": genus == Genus.CB, "rule": str(cls["rule"]),
		"model_conv": bool(cls["model_conv"]), "thunder": bool(cls["thunder"]),
		"level": thunder_level(d, genus)}


# ---------------------------------------------------------------------------
# Resolving a deck
# ---------------------------------------------------------------------------

## Turns one weather sample into a deck. Input keys, any of which may be NAN or
## missing: t_c, td_c, precip_mmh, showers_mmh, cc (the live sky cover, 0..1),
## cc_low, cc_mid, cc_high, cape, li, fzl_m, wcode, sun_sin_alt, local_hour,
## air (UpperAir.column_at: the wave clouds), doy, lat_deg, wind_low_ms, wind_low_dir, wind_high_ms, wind_high_dir and
## low_delta (Microclimate's cloud_delta: it changes the SKY only, as today).
##
## Returns {layers:[{genus, base_m, top_m, cover, org, seed}], cells:[...],
## source: "model" | "proxy" | "total_only" | "forced" | "metar", inferred,
## total_cover}. Layers are sorted by base, at most MAX_LAYERS.
static func resolve(s: Dictionary, abs_hour: float, site_seed: int) -> Dictionary:
	var d := _derive(s)
	var cc := float(d["cc"])
	var has_split := bool(d["has_split"])
	if not has_split and not is_finite(cc):
		return blank()
	var hour_seed := _mix(site_seed, _hour_key(abs_hour))
	var cls := _classify_low(d)
	var genus_low: int = int(cls["genus"])
	var etg := etages(float(d["lat"]))
	var lat := float(d["lat"])
	var source := "total_only"
	if has_split:
		source = "model" if bool(cls["model_conv"]) else "proxy"

	# --- raw cover per étage -------------------------------------------------
	var raw_low := 0.0
	var raw_mid := 0.0
	var raw_high := 0.0
	if has_split:
		raw_low = float(d["cc_low"]) if is_finite(float(d["cc_low"])) else 0.0
		raw_low = clampf(raw_low + float(d["low_delta"]), 0.0, 1.0)
		raw_mid = float(d["cc_mid"]) if is_finite(float(d["cc_mid"])) else 0.0
		raw_high = float(d["cc_high"]) if is_finite(float(d["cc_high"])) else 0.0
	if not has_split or (raw_low + raw_mid + raw_high) < 0.02:
		if is_finite(cc) and cc >= 0.02:
			# Only the total is known: split it by a time-of-day / season prior.
			var heat := clampf(float(d["sin_alt"]), 0.0, 1.0) * _warm_season(int(d["doy"]), lat)
			raw_low = 0.45 + 0.30 * heat
			raw_mid = 0.30 - 0.10 * heat
			raw_high = 0.25 - 0.20 * heat
			source = "total_only"
		else:
			var out0 := blank()
			out0["source"] = source
			return out0
	# A convective class implies cloud even where the model shows little low cover.
	if (genus_low == Genus.CB or genus_low == Genus.TCU) and raw_low < 0.3:
		raw_low = 0.3
	if genus_low == Genus.NONE:
		raw_low = 0.0

	# --- the layer stubs -----------------------------------------------------
	var stubs: Array = []   # {genus, raw, base, top, org, k}
	var u_low := _slow_u(site_seed, abs_hour, 11)
	var u_mid := _slow_u(site_seed, abs_hour, 12)
	var u_high := _slow_u(site_seed, abs_hour, 13)
	var u_alt := _slow_u(site_seed, abs_hour, 14)
	var lcl := float(d["lcl"])
	var precip := float(d["precip"])
	var trop := tropopause_m(lat)
	var ns_mid_taken := false
	if genus_low != Genus.NONE:
		var st := _low_stub(genus_low, d, raw_low, raw_mid, lcl, trop, u_low, u_alt)
		stubs.append(st)
		ns_mid_taken = genus_low == Genus.NS
	if not ns_mid_taken and raw_mid >= MIN_LAYER_COVER:
		var mid_hi := float(etg["mid_hi"])
		var mid_lo := float(etg["mid_lo"])
		if raw_mid > 0.7:
			# Altostratus: a thick grey sheet, 2-4 km deep.
			var base_as := mid_lo + 300.0 + 900.0 * u_mid
			stubs.append({"genus": Genus.AS, "raw": raw_mid, "base": base_as,
				"top": minf(mid_hi, base_as + 2000.0 + 1500.0 * u_mid), "org": Org.SHEET, "k": 2})
		else:
			# Altocumulus; castellanus (turrets, Org.TOWERS) when LI < 0 at night.
			var span := maxf(mid_hi - mid_lo - 1500.0, 500.0)
			var base_ac := mid_lo + 500.0 + span * (0.2 + 0.5 * u_mid)
			var castel := is_finite(float(d["li"])) and float(d["li"]) < 0.0 \
				and float(d["sin_alt"]) < 0.0
			stubs.append({"genus": Genus.AC, "raw": raw_mid, "base": base_ac,
				"top": minf(mid_hi, base_ac + 500.0 + 300.0 * u_mid),
				"org": Org.TOWERS if castel else Org.CELLS, "k": 2})
	if raw_high >= MIN_LAYER_COVER:
		var hi_lo := float(etg["high_lo"])
		var hi_hi := float(etg["high_hi"])
		var base_h := hi_lo + (0.3 + 0.3 * u_high) * (hi_hi - hi_lo)
		if raw_high > 0.75:
			stubs.append({"genus": Genus.CS, "raw": raw_high, "base": base_h,
				"top": minf(hi_hi, base_h + 1500.0), "org": Org.SHEET, "k": 3})
		elif raw_high >= 0.15 and raw_high <= 0.7 and _slow_u(site_seed, abs_hour, 15) < 0.3 and precip < 0.5:
			# A rippled high deck (cirrocumulus) in place of streaks.
			stubs.append({"genus": Genus.CC, "raw": raw_high, "base": base_h,
				"top": minf(hi_hi, base_h + 600.0), "org": Org.CELLS, "k": 3})
		else:
			stubs.append({"genus": Genus.CI, "raw": raw_high, "base": base_h,
				"top": minf(hi_hi, base_h + 600.0 + 1400.0 * u_high), "org": Org.STREAKS, "k": 3})

	# --- covers: scaled so the random-overlap total is the live sky cover ----
	var raws: Array = []
	for st2 in stubs:
		raws.append(float(st2["raw"]))
	var target := _overlap(raws)
	if is_finite(cc):
		target = clampf(cc, 0.0, MAX_TOTAL)
	var scaled := _scale_covers(raws, target)
	var layers: Array = []
	for i in stubs.size():
		var c := float(scaled[i])
		if c < MIN_LAYER_COVER:
			continue
		var st3: Dictionary = stubs[i]
		var base := maxf(_fin(float(st3["base"]), 500.0), 0.0)
		var top := maxf(_fin(float(st3["top"]), base + 300.0), base + 100.0)
		var org := int(st3["org"])
		if waves(site_seed, abs_hour, int(st3["genus"]), org, base, d["air"]):
			org = Org.WAVES
		var ld := {
			"genus": int(st3["genus"]), "base_m": base, "top_m": top, "cover": c,
			"org": org,
			"seed": _mix(hour_seed, int(st3["genus"])) & 0x7FFFFFFF,
		}
		if etage_of(int(st3["genus"])) == 2:
			ld["ice"] = ice_halo(site_seed, abs_hour, base, float(d["fzl"]), float(d["t"]), maxf(raw_low, raw_mid))
		layers.append(ld)
	layers.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["base_m"]) < float(b["base_m"]))
	while layers.size() > MAX_LAYERS:
		layers.pop_back()
	var covers: Array = []
	for l in layers:
		covers.append(float(l["cover"]))
	var deck := {
		"layers": layers, "cells": [], "source": source, "inferred": true,
		"total_cover": _overlap(covers),
	}
	if genus_low == Genus.TCU or genus_low == Genus.CB:
		# Cells need cover to live in.
		if not layers.is_empty():
			deck["cells"] = _cells(d, abs_hour, site_seed, genus_low)
	return deck


## Whether a layer is drawn in waves now (undulatus). The upper air says how likely it is
## (UpperAir.wave_score); which hours of a likely day is a slow draw, for the weather models do not
## resolve the waves. With no upper air it is a small chance.
static func waves(site_seed: int, abs_hour: float, genus: int, org: int, base_m: float, air: Array) -> bool:
	if org == Org.TOWERS or not WAVE_SHARE.has(genus):
		return false
	var score := UpperAir.wave_score(air, base_m)
	var share := float(WAVE_SHARE[genus]) * (score if is_finite(score) else WAVE_BLIND)
	return _slow_u(site_seed, abs_hour, 16 + etage_of(genus)) < share


## The low-layer stub for a genus.
static func _low_stub(genus: int, d: Dictionary, raw_low: float, raw_mid: float, lcl: float,
		trop: float, u: float, u2: float) -> Dictionary:
	var base := lcl
	var top := lcl + 600.0
	var org: int = Org.CELLS
	var raw := raw_low
	match genus:
		Genus.CB:
			# Base at the LCL; the cloud tops out at the tropopause (the anvil).
			base = lcl
			top = maxf(trop * 0.95, base + 3000.0)
			org = Org.TOWERS
		Genus.TCU:
			base = lcl
			var cape := float(d["cape"])
			var top_agl := 4000.0 + 3000.0 * (clampf((cape - 300.0) / 700.0, 0.0, 1.0) \
				if is_finite(cape) else 0.35 + 0.4 * u2)
			top = maxf(top_agl, base + 1500.0)
			org = Org.TOWERS
		Genus.NS:
			# Base 500-1500 m; top at the freezing level + 2 km.
			base = clampf(lcl + 300.0, 500.0, 1500.0)
			var fzl := float(d["fzl"])
			if not is_finite(fzl):
				fzl = maxf(float(d["t"]), 0.0) / 0.0065   # 6.5 K/km lapse from the surface
			top = clampf(maxf(fzl + 2000.0, base + 1500.0), base + 1500.0, 9000.0)
			org = Org.SHEET
			raw = maxf(raw_low, raw_mid)
		Genus.ST:
			base = clampf(lcl, 50.0, 300.0)
			top = base + 300.0 + 200.0 * u
			org = Org.SHEET
		Genus.SC:
			base = clampf(lcl, 400.0, 1800.0)
			top = base + 400.0 + 400.0 * u
			org = Org.SHEET if raw_low > 0.8 else (Org.ROLLS if u2 < 0.3 else Org.CELLS)
		_:
			# Cumulus (also the residual): base at the LCL.
			base = clampf(lcl, 500.0 if genus == Genus.CU else 300.0, LCL_MAX_M)
			top = base + 600.0 + 1400.0 * u * clampf(raw_low + 0.3, 0.3, 1.0)
			org = Org.CELLS
	return {"genus": genus, "raw": raw, "base": base, "top": top, "org": org, "k": 1}


## Scales raw covers by one factor k (each capped at 1) so that the overlap
## total equals `target`; bisection on k, since the overlap is monotone in k.
static func _scale_covers(raw: Array, target: float) -> Array:
	var out: Array = []
	var n := raw.size()
	for i in n:
		out.append(0.0)
	if n == 0 or target <= 0.0:
		return out
	var lo := 0.0
	var hi := 60.0
	for _i in 30:
		var mid := 0.5 * (lo + hi)
		var tmp: Array = []
		for r in raw:
			tmp.append(clampf(float(r) * mid, 0.0, 1.0))
		if _overlap(tmp) < target:
			lo = mid
		else:
			hi = mid
	for i in n:
		out[i] = clampf(float(raw[i]) * hi, 0.0, 1.0)
	return out


# ---------------------------------------------------------------------------
# Blending two hourly decks
# ---------------------------------------------------------------------------

## Cross-fades deck `a` into deck `b`. f <= 0 is `a`, f >= 1 is `b`. A layer of
## the same genus on both sides lerps its numbers; a layer on one side only
## fades its cover. Cells are NOT blended: they are a function of abs_hour
## already, so the nearer deck's list is taken.
static func blend(a: Dictionary, b: Dictionary, f: float) -> Dictionary:
	var t := clampf(_fin(f, 0.0), 0.0, 1.0)
	if t <= 0.0:
		return a.duplicate(true)
	if t >= 1.0:
		return b.duplicate(true)
	var la: Array = a.get("layers", [])
	var lb: Array = b.get("layers", [])
	var used_b: Array = []
	for i in lb.size():
		used_b.append(false)
	var out: Array = []
	for x in la:
		var xa: Dictionary = x
		var mate := -1
		for j in lb.size():
			if not used_b[j] and int((lb[j] as Dictionary)["genus"]) == int(xa["genus"]):
				mate = j
				break
		if mate >= 0:
			used_b[mate] = true
			var xb: Dictionary = lb[mate]
			out.append({
				"genus": int(xa["genus"]),
				"base_m": lerpf(float(xa["base_m"]), float(xb["base_m"]), t),
				"top_m": lerpf(float(xa["top_m"]), float(xb["top_m"]), t),
				"cover": lerpf(float(xa["cover"]), float(xb["cover"]), t),
				"org": int(xa["org"]) if t < 0.5 else int(xb["org"]),
				"seed": int(xa["seed"]),
				"ice": lerpf(float(xa.get("ice", 1.0)), float(xb.get("ice", 1.0)), t),
			})
		else:
			var ca := xa.duplicate()
			ca["cover"] = float(xa["cover"]) * (1.0 - t)
			out.append(ca)
	for j in lb.size():
		if not used_b[j]:
			var cb: Dictionary = (lb[j] as Dictionary).duplicate()
			cb["cover"] = float(cb["cover"]) * t
			out.append(cb)
	var kept: Array = []
	for l in out:
		if float((l as Dictionary)["cover"]) >= 0.005:
			kept.append(l)
	# Keep the three most covering, then order by base.
	kept.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return float(p["cover"]) > float(q["cover"]))
	while kept.size() > MAX_LAYERS:
		kept.pop_back()
	kept.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return float(p["base_m"]) < float(q["base_m"]))
	var covers: Array = []
	for l in kept:
		covers.append(float((l as Dictionary)["cover"]))
	var near: Dictionary = a if t < 0.5 else b
	return {
		"layers": kept,
		"cells": (near.get("cells", []) as Array).duplicate(true),
		"source": str(near.get("source", "none")),
		"inferred": bool(a.get("inferred", true)) or bool(b.get("inferred", true)),
		"total_cover": _overlap(covers),
	}


## Deck `a` on its way to deck `b`, ONE layer a height band (étage): what the driver
## shows between two whole hours. Unlike `blend`, two types that follow each other in a
## band are one layer whose height, depth and cover go from one to the other; its type
## is the nearer hour's, and CloudDeckEase turns one into the other. So a change of
## type never needs two of the sky's three layer slots, and nothing is cut to fit.
## A band that only one deck fills fades. Cells are taken from the nearer deck.
static func blend_etages(a: Dictionary, b: Dictionary, f: float) -> Dictionary:
	var t := clampf(_fin(f, 0.0), 0.0, 1.0)
	var near: Dictionary = a if t < 0.5 else b
	var out: Array = []
	var covers: Array = []
	for e in 3:
		var xa := _etage_layer(a, e)
		var xb := _etage_layer(b, e)
		if xa.is_empty() and xb.is_empty():
			continue
		var l: Dictionary
		if xa.is_empty():
			l = xb.duplicate()
			l["cover"] = float(xb["cover"]) * t
		elif xb.is_empty():
			l = xa.duplicate()
			l["cover"] = float(xa["cover"]) * (1.0 - t)
		else:
			l = (xa if t < 0.5 else xb).duplicate()
			for k in ["base_m", "top_m", "cover"]:
				l[k] = lerpf(float(xa[k]), float(xb[k]), t)
			if xa.has("ice") or xb.has("ice"):
				l["ice"] = lerpf(float(xa.get("ice", 1.0)), float(xb.get("ice", 1.0)), t)
		if float(l["cover"]) >= 0.005:
			out.append(l)
			covers.append(float(l["cover"]))
	out.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return float(p["base_m"]) < float(q["base_m"]))
	return {
		"layers": out,
		"cells": (near.get("cells", []) as Array).duplicate(true),
		"source": str(near.get("source", "none")),
		"inferred": bool(a.get("inferred", true)) or bool(b.get("inferred", true)),
		"total_cover": _overlap(covers),
	}


## The most covering layer of an étage, {} when it has none.
static func _etage_layer(deck: Dictionary, etage: int) -> Dictionary:
	var best := {}
	for l in deck.get("layers", []):
		var ld: Dictionary = l
		if etage_of(int(ld.get("genus", 0))) == etage \
				and (best.is_empty() or float(ld["cover"]) > float(best["cover"])):
			best = ld
	return best


# ---------------------------------------------------------------------------
# A layer on its way from one type to another
# ---------------------------------------------------------------------------

## The covers of the two types of a layer that is `m` (0..1) of the way from one to the
## other: the old one thins by its own cover rule (cumulus shrink, a sheet fades), the
## new one grows, and together they always close `cover` of the sky.
## Mirrored by cl_morph_covers in core/env/sky_clouds_cover.gdshaderinc.
static func morph_covers(cover: float, m: float) -> Vector2:
	var c := clampf(_fin(cover, 0.0), 0.0, 0.999)
	var ca := c * (1.0 - clampf(_fin(m, 0.0), 0.0, 1.0))
	return Vector2(ca, maxf(1.0 - (1.0 - c) / (1.0 - ca), 0.0))


## The layers `to_uniforms` packed, one entry for each TYPE in the sky: {genus, org, base,
## top (as packed), cover, towers}. A layer between two types gives two entries. Takes the
## uniform dictionary (arrays of Vector4; without cloud_layers_b a deck with cells has
## towers). For the readers that judge a deck by type: HorizonModel, CloudShadowMath.
static func unpack_layers(uniforms: Dictionary) -> Array:
	var out: Array = []
	var la = uniforms.get("cloud_layers_a", [])
	var lb = uniforms.get("cloud_layers_b", [])
	if not (la is Array or la is PackedVector4Array):
		return out
	var has_b: bool = (lb is Array or lb is PackedVector4Array) and lb.size() == la.size()
	var tw_def := 1.0 if int(uniforms.get("cloud_cell_count", 0)) > 0 else 0.0
	for i in la.size():
		if not (la[i] is Vector4):
			continue
		var v: Vector4 = la[i]
		var w := Vector4(0.0, tw_def, 0.0, 0.0)
		if has_b and lb[i] is Vector4:
			w = lb[i]
		var cv := Vector2(clampf(_fin(v.w, 0.0), 0.0, 1.0), 0.0)
		if w.w > 0.003:
			cv = morph_covers(v.w, w.w)
		out.append({"genus": int(round(v.x)), "org": int(round(w.x)), "base": v.y, "top": v.z,
			"cover": cv.x, "towers": w.y})
		if w.w > 0.003:
			var zb := int(round(w.z))
			out.append({"genus": zb % 16, "org": zb >> 4, "base": v.y, "top": v.z,
				"cover": cv.y, "towers": w.y})
	return out


# ---------------------------------------------------------------------------
# Observed layers (slice 5: METARs)
# ---------------------------------------------------------------------------

## Where the observed layers take over: below this (an automated station's
## ceiling, FAA ASOS User's Guide: nothing above 12,000 ft) the inferred low and
## mid layers are replaced, above it the inferred layers stand.
const OBS_CEILING_M := 3657.6
## Cover at which a layer reads as a sheet (BKN 6/8 and up is 0.75; OVC 8/8).
const OBS_SHEET_COVER := 0.85


## The genus a reported layer is drawn as: a CB / TCU flag first, then the base
## height (below 2 km low, to 6 km mid, above high) and how much of the sky it
## closes.
static func _obs_genus(base_m: float, cover: float, cb: bool, tcu: bool) -> int:
	if cb:
		return Genus.CB
	if tcu:
		return Genus.TCU
	if base_m < 2000.0:
		if base_m < 450.0 and cover >= OBS_SHEET_COVER:
			return Genus.ST
		return Genus.SC if cover >= 0.5 else Genus.CU
	if base_m < 6000.0:
		return Genus.AS if cover >= OBS_SHEET_COVER else Genus.AC
	return Genus.CS if cover >= OBS_SHEET_COVER else Genus.CI


## Lays what a station reported over an inferred deck. `obs` is a MetarParse
## dict ({auto, layers [{cover_oktas, base_m, cb, tcu}], vv_m, clear}) plus the
## keys the service adds: `station` (ICAO), `obs_unix`. `weight` 0..1 is how much to
## trust it (MetarStations.spatial_weight x the time weight).
##
## - weight 0 or no report: `inferred` back, unchanged.
## - Reported layers replace the inferred LOW and MID layers (base under
##   OBS_CEILING_M): inferred covers there times (1 - weight), reported times weight.
## - Above the ceiling the inferred layers stand, whatever an automated station
##   says: it cannot see up there, so CLR does not remove cirrus. A report that
##   does hold a high layer (a staffed station) replaces them.
## - CB / TCU forces that genus at the reported base; the deck then gets convective
##   cells at that base (when `ctx` carries `sample`, `abs_hour`, `site_seed`).
## - A thunderstorm in the present weather (TS, VCTS) makes the lowest reported layer
##   a CB. An AUTOMATED station cannot name a cloud type, so when it reports low
##   cloud without CB / TCU and the inferred deck is convective (it has cells), the
##   lowest reported low layer takes the inferred convective genus and the towers
##   stay, at the reported base.
## - VV (vertical visibility, an obscured sky) forces a stratus / fog layer.
## - A reported layer's amount is the sky closed up to that layer, so its own
##   cover is what it adds beyond the layers below it.
## Output: source "metar", `station`, `obs_unix`; at most MAX_LAYERS layers.
static func merge_observed(inferred: Dictionary, obs: Dictionary, weight: float,
		ctx: Dictionary = {}) -> Dictionary:
	var w := clampf(_fin(weight, 0.0), 0.0, 1.0)
	if obs.is_empty() or w <= 0.0:
		return inferred
	var seed_base := int(ctx.get("site_seed", 0))
	var hour_key := _hour_key(float(ctx.get("abs_hour", 0.0))) if ctx.has("abs_hour") else 0
	var hseed := _mix(seed_base, hour_key)
	# A thunderstorm reported as weather; and the inferred deck's own convective genus
	# ( only an automated station's silence about cloud type is filled in from it ).
	var storm := false
	for x in obs.get("wx", []):
		if str(x).contains("TS"):
			storm = true
	var inf_conv := -1
	if bool(obs.get("auto", false)) and not (inferred.get("cells", []) as Array).is_empty():
		for l in inferred.get("layers", []):
			var ig := int((l as Dictionary).get("genus", -1))
			if ig == Genus.CB or (ig == Genus.TCU and inf_conv != Genus.CB):
				inf_conv = ig
	var named := false
	for l in obs.get("layers", []):
		if bool((l as Dictionary).get("cb", false)) or bool((l as Dictionary).get("tcu", false)):
			named = true
	# Nobody reports waves: a reported layer has them where the inferred one did.
	var wavy := {}
	for l in inferred.get("layers", []):
		if int((l as Dictionary).get("org", -1)) == Org.WAVES:
			wavy[etage_of(int((l as Dictionary).get("genus", 0)))] = true
	# 1. The reported layers as deck layers.
	var rep: Array = []
	var cum_prev := 0.0
	var first := true
	for l in obs.get("layers", []):
		var ld: Dictionary = l
		var base := maxf(_fin(float(ld.get("base_m", 0.0)), 0.0), 0.0)
		var cum := clampf(_fin(float(ld.get("cover_oktas", 0.0)), 0.0) / 8.0, 0.0, MAX_TOTAL)
		cum = maxf(cum, cum_prev)
		var own := cum if cum_prev <= 0.0 else 1.0 - (1.0 - cum) / (1.0 - cum_prev)
		cum_prev = cum
		if own < MIN_LAYER_COVER:
			continue
		var cb := bool(ld.get("cb", false))
		var tcu := bool(ld.get("tcu", false))
		if first and not named:
			if storm:
				cb = true
			elif inf_conv >= 0 and base < 2000.0:
				cb = inf_conv == Genus.CB
				tcu = inf_conv == Genus.TCU
		first = false
		var g := _obs_genus(base, own, cb, tcu)
		var top: float
		var org: int = Org.CELLS
		match g:
			Genus.CB:
				top = maxf(tropopause_m(float(ctx.get("lat_deg", 45.0))) * 0.95, base + 3000.0)
				org = Org.TOWERS
			Genus.TCU:
				top = base + 3500.0
				org = Org.TOWERS
			Genus.ST:
				top = base + 300.0
				org = Org.SHEET
			Genus.SC:
				top = base + 600.0
				org = Org.SHEET if own > 0.8 else Org.CELLS
			Genus.CU:
				top = base + 900.0
			Genus.AS:
				top = base + 2500.0
				org = Org.SHEET
			Genus.AC:
				top = base + 600.0
			Genus.CS:
				top = base + 1500.0
				org = Org.SHEET
			_:
				top = base + 1200.0
				org = Org.STREAKS
		if wavy.has(etage_of(g)) and WAVE_SHARE.has(g):
			org = Org.WAVES
		rep.append({"genus": g, "base_m": base, "top_m": maxf(top, base + 100.0),
			"cover": own, "org": org, "seed": _mix(hseed, g) & 0x7FFFFFFF})
	var vv := _fin(float(obs.get("vv_m", -1.0)), -1.0)
	if vv >= 0.0:
		var vb := maxf(vv, 30.0)
		rep.append({"genus": Genus.ST, "base_m": vb, "top_m": vb + 200.0, "cover": 0.98,
			"org": Org.SHEET, "seed": _mix(hseed, Genus.ST) & 0x7FFFFFFF})
	# 2. Which reported layers may replace inferred ones: the low and mid ones
	# always; a high one (a staffed station) too.
	var rep_high := false
	for r in rep:
		if float((r as Dictionary)["base_m"]) >= OBS_CEILING_M:
			rep_high = true
	# 3. The deck: inferred layers above the ceiling stand (unless replaced), inferred
	# low / mid fade out by `w`, reported layers come in by `w`.
	var out: Array = []
	for l in inferred.get("layers", []):
		var il: Dictionary = (l as Dictionary).duplicate()
		var high := float(il.get("base_m", 0.0)) >= OBS_CEILING_M
		if high and not rep_high:
			out.append(il)
			continue
		il["cover"] = float(il["cover"]) * (1.0 - w)
		out.append(il)
	for r in rep:
		var rl: Dictionary = (r as Dictionary).duplicate()
		rl["cover"] = float(rl["cover"]) * w
		out.append(rl)
	var kept: Array = []
	for l in out:
		if float((l as Dictionary)["cover"]) >= 0.005:
			kept.append(l)
	kept.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return float(p["cover"]) > float(q["cover"]))
	while kept.size() > MAX_LAYERS:
		kept.pop_back()
	kept.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return float(p["base_m"]) < float(q["base_m"]))
	var covers: Array = []
	for l in kept:
		covers.append(float((l as Dictionary)["cover"]))
	var deck := {
		"layers": kept, "cells": [], "source": "metar", "inferred": false,
		"total_cover": _overlap(covers), "station": str(obs.get("station", "")),
		"obs_unix": _fin(float(obs.get("obs_unix", 0.0)), 0.0),
	}
	# 4. Cells for a convective layer, at the reported base.
	var conv := -1
	var conv_base := 0.0
	for l in kept:
		var g2 := int((l as Dictionary)["genus"])
		if g2 == Genus.CB or (g2 == Genus.TCU and conv != Genus.CB):
			conv = g2
			conv_base = float((l as Dictionary)["base_m"])
	if conv >= 0 and ctx.has("sample") and ctx.has("abs_hour"):
		var d := _derive(ctx["sample"])
		d["lcl"] = conv_base
		if storm:
			d["wcode"] = 95
		deck["cells"] = _cells(d, float(ctx.get("cell_hour", ctx["abs_hour"])), seed_base, conv)
	return deck


# ---------------------------------------------------------------------------
# Convective cells
# ---------------------------------------------------------------------------

## Convective cells alive at `abs_hour`. Each hour slot k in [h-3, h] spawns its
## cells from hash(site_seed, k, i); a cell has a birth time, a life, a growth
## curve (maturity 0 -> 1 -> 0) and drifts with the steering wind x age. A pure
## function of abs_hour: it scrubs both ways and moves continuously (the
## selftest pins a step of one 36 s tick to the wind's own travel).
## `convective` false gives no cells. The genus (Cb or TCu) comes from the same
## rule `resolve` uses; a caller that forces `convective` on a non-convective
## sample gets towering cumulus.
static func cells_at(s: Dictionary, abs_hour: float, site_seed: int, convective: bool) -> Array:
	if not convective:
		return []
	var d := _derive(s)
	var cls := _classify_low(d)
	var genus: int = Genus.CB if int(cls["genus"]) == Genus.CB else Genus.TCU
	return _cells(d, abs_hour, site_seed, genus)


static func _cells(d: Dictionary, abs_hour: float, site_seed: int, genus: int) -> Array:
	var out: Array = []
	if not is_finite(abs_hour):
		return out
	var cape := float(d["cape"])
	var intensity := clampf(cape / 2000.0 if is_finite(cape) else float(d["precip"]) / 12.0, 0.0, 1.0)
	var lcl := clampf(float(d["lcl"]), 300.0, LCL_MAX_M)
	var trop := tropopause_m(float(d["lat"]))
	var vel := _steer(d)   # (east, north) m/s
	var h0 := int(floor(abs_hour))
	var wet := float(d["precip"]) if is_finite(float(d["precip"])) else 0.0
	var bolts := thunder_level(d, genus)
	for k in range(h0 - CELL_SLOTS_BACK, h0 + 1):
		var n := 2
		if genus == Genus.CB:
			n = 1 + (1 if _u(site_seed, k * 64 + 63) < intensity else 0)
		for i in n:
			var key := (k * 64 + i) * 16
			var birth := float(k) + (float(i) + 0.4 * _u(site_seed, key + 1)) / float(n)
			var age := abs_hour - birth
			if age < 0.0:
				continue
			var c := storm_cell(genus, age, site_seed, key, lcl, trop, intensity)
			if c.is_empty():
				continue
			# A storm that rains here is over us; the others stand anywhere out to where the
			# whole cloud can be seen.
			var ang := TAU * _u(site_seed, key + 6)
			var far := 1.0 if i > 0 or wet < 0.5 else 0.0
			var dist := lerpf(3000.0 + 11000.0 * sqrt(_u(site_seed, key + 7)), 9000.0 + 52000.0 * sqrt(_u(site_seed, key + 7)), far)
			if genus != Genus.CB:
				dist = 4000.0 + 24000.0 * sqrt(_u(site_seed, key + 7))
			var age_s := age * 3600.0
			c["x_m"] = dist * sin(ang) + vel.x * age_s
			c["z_m"] = -dist * cos(ang) - vel.y * age_s
			c["vx_ms"] = vel.x
			c["vz_ms"] = -vel.y
			c["thunder"] = bolts
			out.append(c)
	while out.size() > MAX_CELLS:
		out.pop_front()
	return out


## One convective cell at `age` hours, without its place: its size and stage of life, a pure function of
## the age and the seed (`site_seed`, `key`). {} once it is gone.
##   growth    0 -> 1 while it builds (its top, its width and its turrets follow), then 1;
##   decay     0 while it lives, 0 -> 1 as the tower is eaten away, 1 -> 2 as the anvil thins;
##   maturity  how strong the storm is now, 0..1: rain and lightning follow it.
static func storm_cell(genus: int, age: float, site_seed: int, key: int, lcl: float, trop: float, intensity: float) -> Dictionary:
	var cb := genus == Genus.CB
	var grow_h := _pick(CB_GROW_H if cb else TCU_GROW_H, _u(site_seed, key + 2))
	var hold_h := _pick(CB_HOLD_H if cb else TCU_HOLD_H, _u(site_seed, key + 8))
	var fade_h := _pick(CB_FADE_H if cb else TCU_FADE_H, _u(site_seed, key + 9))
	var t_fade := grow_h + hold_h
	var life := maxf(CB_LIFE_H, t_fade + fade_h + CB_ANVIL_THIN_H) if cb else t_fade + fade_h
	if age < 0.0 or age >= life:
		return {}
	var growth := smoothstep(0.0, grow_h, age)
	var decay := smoothstep(t_fade, t_fade + fade_h, age)
	var top_full: float
	var radius_full: float
	var anvil_base := 0.0
	var anvil_r := 0.0
	var top: float
	if cb:
		# The anvil's flat top lies at the tropopause or a little under; the dome goes over it.
		var flat := trop * (0.86 + 0.12 * _u(site_seed, key + 3))
		top_full = flat + CB_OVERSHOOT_M * (0.4 + 0.6 * intensity)
		radius_full = 2800.0 + 3000.0 * _u(site_seed, key + 4)
		anvil_base = flat - CB_ANVIL_DEPTH_M
		# Out from the tower's head, fast at first; it goes on creeping out after the tower.
		var full := _pick(CB_ANVIL_RADIUS_M, _u(site_seed, key + 5) * (0.5 + 0.5 * intensity))
		anvil_r = full * (1.0 - exp(-maxf(age - 0.7 * grow_h, 0.0) / 0.45)) * smoothstep(0.7 * grow_h, 0.95 * grow_h, age)
		decay += smoothstep(life - CB_ANVIL_THIN_H, life, age)
		# As the updraught weakens its dome sinks back into the anvil.
		top = lerpf(lcl, top_full, growth) - (top_full - flat) * smoothstep(t_fade - 0.1, t_fade + 0.5 * fade_h, age)
	else:
		var span := 0.35 + 0.65 * _u(site_seed, key + 3)
		top_full = maxf(4000.0 + 3000.0 * span * (0.5 + 0.5 * intensity), lcl + 1500.0)
		radius_full = 1500.0 + 1500.0 * _u(site_seed, key + 4)
		top = lerpf(lcl, top_full, growth)
	return {
		"x_m": 0.0, "z_m": 0.0, "base_m": lcl, "top_m": top,
		"radius_m": radius_full * (0.3 + 0.7 * growth),
		"anvil_base_m": anvil_base, "anvil_radius_m": anvil_r,
		"maturity": clampf(growth * growth * (1.0 - minf(decay, 1.0)), 0.0, 1.0),
		"growth": growth, "decay": decay,
		"genus": genus,
		"id": _mix(site_seed, key) & 0x7FFFFFFF,
	}


## How much lightning the weather gives its storms, 0..1 (StormLightning). 1 where a model or a station reports
## a thunderstorm; else from the instability; on an archive day, which has neither, from how hard it rains.
static func thunder_level(d: Dictionary, genus: int) -> float:
	if genus != Genus.CB:
		return 0.0
	if int(d.get("wcode", -1)) in [95, 96, 99]:
		return 1.0
	var cape := float(d.get("cape", NAN))
	if is_finite(cape):
		return clampf(0.25 + cape / 3500.0, 0.25, 0.95)
	var precip := float(d.get("precip", NAN))
	return clampf(0.25 + (precip / 25.0 if is_finite(precip) else 0.0), 0.25, 0.8)


static func _pick(span: Vector2, u: float) -> float:
	return lerpf(span.x, span.y, u)


## The steering wind of a storm (east, north), m/s: 0.6 low-level + 0.4
## upper-level wind (a rough 0-6 km mean), blowing TOWARD the opposite of the
## meteorological "from" direction. 6 m/s from 270 degrees with no data.
static func _steer(d: Dictionary) -> Vector2:
	var wl := float(d["wl"])
	var wh := float(d["wh"])
	var speed := 6.0
	if is_finite(wl) and is_finite(wh):
		speed = 0.6 * wl + 0.4 * wh
	elif is_finite(wl):
		speed = wl
	elif is_finite(wh):
		speed = wh
	speed = clampf(speed, 0.0, 80.0)
	var from_deg := 270.0
	if is_finite(float(d["wld"])):
		from_deg = float(d["wld"])
	elif is_finite(float(d["whd"])):
		from_deg = float(d["whd"])
	var to := deg_to_rad(from_deg + 180.0)
	return Vector2(sin(to) * speed, cos(to) * speed)


# ---------------------------------------------------------------------------
# Presets, uniforms, words
# ---------------------------------------------------------------------------

static func _layer(genus: int, base: float, top: float, cover: float, org: int, seed: int) -> Dictionary:
	return {"genus": genus, "base_m": base, "top_m": top, "cover": cover, "org": org, "seed": seed}


## A forced deck for the look check and the tour. Unknown names give blank().
## Names: clear, fair_cu, sc_overcast, ns_rain, tcu, cb_anvil, ac, as, cs_halo, ci,
## ac_waves, sc_waves, cc_waves.
static func preset(name: String) -> Dictionary:
	var layers: Array = []
	var cells: Array = []
	match name:
		"clear":
			pass
		"fair_cu":
			layers.append(_layer(Genus.CU, 1300.0, 2300.0, 0.35, Org.CELLS, 101))
		"sc_overcast":
			layers.append(_layer(Genus.SC, 900.0, 1500.0, 0.9, Org.SHEET, 102))
		"ns_rain":
			layers.append(_layer(Genus.NS, 600.0, 5500.0, 0.97, Org.SHEET, 103))
		"tcu":
			layers.append(_layer(Genus.TCU, 1500.0, 5500.0, 0.45, Org.TOWERS, 104))
			cells.append(_cell(Genus.TCU, 6000.0, -9000.0, 1500.0, 5200.0, 2200.0, 0.0, 0.0, 0.9))
			cells.append(_cell(Genus.TCU, -8000.0, -14000.0, 1500.0, 4200.0, 1800.0, 0.0, 0.0, 0.6))
		"cb_anvil":
			layers.append(_layer(Genus.CB, 1200.0, 10500.0, 0.55, Org.TOWERS, 105))
			cells.append(_cell(Genus.CB, 3000.0, -12000.0, 1200.0, 11800.0, 5000.0, 8500.0, 22000.0, 0.95))
			cells.append(_cell(Genus.TCU, -9000.0, -9000.0, 1200.0, 5500.0, 2400.0, 0.0, 0.0, 0.7))
		"ac":
			layers.append(_layer(Genus.AC, 4200.0, 4800.0, 0.5, Org.CELLS, 106))
		"ac_waves":
			layers.append(_layer(Genus.AC, 4200.0, 4800.0, 0.62, Org.WAVES, 110))
		"sc_waves":
			layers.append(_layer(Genus.SC, 1300.0, 1800.0, 0.65, Org.WAVES, 111))
		"cc_waves":
			layers.append(_layer(Genus.CC, 8500.0, 9000.0, 0.45, Org.WAVES, 112))
		"as":
			layers.append(_layer(Genus.AS, 3000.0, 5500.0, 0.9, Org.SHEET, 107))
		"cs_halo":
			layers.append(_layer(Genus.CS, 8000.0, 9500.0, 0.85, Org.SHEET, 108))
		"ci":
			layers.append(_layer(Genus.CI, 9000.0, 10000.0, 0.4, Org.STREAKS, 109))
		_:
			return blank()
	var covers: Array = []
	for l in layers:
		covers.append(float((l as Dictionary)["cover"]))
	return {"layers": layers, "cells": cells, "source": "forced", "inferred": false,
		"total_cover": _overlap(covers)}


static func _cell(genus: int, x: float, z: float, base: float, top: float, radius: float,
		anvil_base: float, anvil_radius: float, maturity: float) -> Dictionary:
	return {"x_m": x, "z_m": z, "base_m": base, "top_m": top, "radius_m": radius,
		"anvil_base_m": anvil_base, "anvil_radius_m": anvil_radius, "maturity": maturity,
		"genus": genus, "id": 0, "growth": 1.0, "decay": 0.0, "thunder": 0.8 if genus == Genus.CB else 0.0}


## How good a ring a high layer's ice makes, 0..1. A 22 degree halo needs clean plates and
## columns a few tens of microns across, turning as they fall, in a THIN cloud:
##   - cold at the layer's base (from the freezing level and 6.5 K/km; with no freezing level
##     from the surface, held to 30 C, since a hot afternoon does not reach the cloud). This is
##     what makes winter the season for it in the subtropics;
##   - little cloud under it: a sheet over a thick middle deck is too deep for a ring;
##   - luck. Most cirrostratus makes none, and no weather data says which.
## The sun's or moon's height is the sky shader's part (cl_halo_up).
static func ice_halo(site_seed: int, abs_hour: float, base_m: float, fzl_m: float, t_c: float,
		below: float) -> float:
	var fz := fzl_m if is_finite(fzl_m) else maxf(minf(_fin(t_c, 15.0), 30.0), 0.0) / 0.0065
	var t_ice := clampf(-0.0065 * (base_m - fz), -70.0, 0.0)
	var cold := smoothstep(HALO_COLD_FROM_C, HALO_COLD_FULL_C, t_ice)
	var thin := 1.0 - smoothstep(0.2, 0.6, _c01(below))
	var luck := smoothstep(HALO_LUCK_FROM, HALO_LUCK_FULL, _slow_u(site_seed, abs_hour, 16))
	return cold * thin * luck


## Strength of the 22 degree halo: only a high sheet of ice carries one, and only when its ice
## is good (`ice` on the layer, 1 when a deck does not say: a preset).
static func halo_of(deck: Dictionary) -> float:
	var h := 0.0
	for l in deck.get("layers", []):
		var g := int((l as Dictionary).get("genus", 0))
		var c := _c01(float((l as Dictionary).get("cover", 0.0)))
		var m := _c01(float((l as Dictionary).get("morph", 0.0)))
		var hl := _halo_of_type(g, c)
		if m > 0.0:
			hl = lerpf(hl, _halo_of_type(int((l as Dictionary).get("genus_b", 0)), c), m)
		h = maxf(h, hl * _c01(float((l as Dictionary).get("ice", 1.0))))
	return clampf(h, 0.0, 1.0)


static func _halo_of_type(genus: int, cover: float) -> float:
	if genus == Genus.CS:
		return clampf(cover / 0.6, 0.0, 1.0)
	return 0.3 * cover if genus == Genus.CI else 0.0


## The étage (height band) of a genus: 0 low (St, Sc, Cu, TCu, Cb, Ns), 1 mid
## (Ac, As), 2 high (Cs, Ci, Cc). The sky's per-layer drift is kept per étage
## (`cloud_layer_drift_m[0..2]` = low, mid, high wind), and the shader picks
## its slot with this.
static func etage_of(genus: int) -> int:
	match genus:
		Genus.AC, Genus.AS:
			return 1
		Genus.CS, Genus.CI, Genus.CC:
			return 2
	return 0


## How many degrees the sun may stand BELOW the horizon while a cloud `h_m`
## above the ground is still in direct sunlight: arccos(R / (R + h)), the dip
## of the horizon seen from the cloud. 3.2 degrees at 10 km, 1.76 at 3 km, so
## cirrus glows after the low deck has gone grey. Mirrored by
## cl_sunlit_depression_deg in core/env/sky_clouds.gdshaderinc (written there
## as the equal arctangent, which keeps its digits in float32).
static func sunlit_depression_deg(h_m: float) -> float:
	var h := maxf(_fin(h_m, 0.0), 0.0)
	return rad_to_deg(acos(EARTH_R_M / (EARTH_R_M + h)))


## The distance, in metres, from a viewer on the ground to the shell `h_m` up
## (a sphere of radius R + h round the Earth's centre) along a ray `elev_deg`
## above the horizontal: h straight up, sqrt(2 R h + h^2) at the horizon.
## Mirrored by cl_shell_t in core/env/sky_clouds.gdshaderinc (in km, and from
## a camera at any height under the shell). 0 for a shell at or under the ground.
static func shell_distance_m(elev_deg: float, h_m: float) -> float:
	var h := _fin(h_m, 0.0)
	if h <= 0.0:
		return 0.0
	var b := EARTH_R_M * sin(deg_to_rad(clampf(_fin(elev_deg, 90.0), -90.0, 90.0)))
	var c := h * (2.0 * EARTH_R_M + h)
	var root := sqrt(b * b + c)
	# The same root either way; this form never subtracts two large numbers.
	return c / (b + root) if b >= 0.0 else root - b


## The largest layer cover in each étage, as (low, mid, high). Cells count as
## low cloud. Main wraps an étage's drift only while its entry is under 0.01.
static func etage_covers(deck: Dictionary) -> Vector3:
	var out := [0.0, 0.0, 0.0]
	for l in deck.get("layers", []):
		var e := etage_of(int((l as Dictionary).get("genus", 0)))
		out[e] = maxf(float(out[e]), _c01(float((l as Dictionary).get("cover", 0.0))))
	return Vector3(float(out[0]), float(out[1]), float(out[2]))


## A copy of `deck` whose layer covers are scaled so that their random-overlap
## total is `target` (the live sky cover: SolarUI's cloud cover plus
## Microclimate's change). A deck with no layers is returned as it is (there is
## nothing to scale); a deck already within 0.005 of the target too. Layers that
## fall under 0.005 are dropped, and cells go with the last layer.
static func rescale_cover(deck: Dictionary, target: float) -> Dictionary:
	var layers: Array = deck.get("layers", [])
	if layers.is_empty():
		return deck
	var t := clampf(_fin(target, 0.0), 0.0, MAX_TOTAL)
	if absf(_fin(float(deck.get("total_cover", 0.0)), 0.0) - t) < 0.005:
		return deck
	var raw: Array = []
	for l in layers:
		raw.append(float((l as Dictionary).get("cover", 0.0)))
	return _with_covers(deck, _scale_covers(raw, t))


## A copy of `deck` with every HIGH layer's (Cs, Ci, Cc) cover times `k`
## (Main's cirrus_user_scale, 0..2), each capped at 1. k = 1 returns the deck.
static func scale_high_cover(deck: Dictionary, k: float) -> Dictionary:
	var kk := clampf(_fin(k, 1.0), 0.0, 2.0)
	if kk == 1.0:
		return deck
	var layers: Array = deck.get("layers", [])
	var covers: Array = []
	var any := false
	for l in layers:
		var c := float((l as Dictionary).get("cover", 0.0))
		if etage_of(int((l as Dictionary).get("genus", 0))) == 2:
			c = clampf(c * kk, 0.0, 1.0)
			any = true
		covers.append(c)
	if not any:
		return deck
	return _with_covers(deck, covers)


static func _with_covers(deck: Dictionary, covers: Array) -> Dictionary:
	var out: Array = []
	var kept: Array = []
	var layers: Array = deck.get("layers", [])
	for i in layers.size():
		var c := float(covers[i])
		if c < 0.005:
			continue
		var l: Dictionary = (layers[i] as Dictionary).duplicate()
		l["cover"] = c
		out.append(l)
		kept.append(c)
	var d := deck.duplicate()
	d["layers"] = out
	d["total_cover"] = _overlap(kept)
	if out.is_empty():
		d["cells"] = []
	return d


## Packs a deck into fixed-size arrays for the sky shader (Phase 3): the
## layers as two vec4 slots each, the cells as three. Slots not used stay zero,
## so `to_uniforms(blank(), y)` is all zeros. Heights are shifted by `ground_y`
## (the world Y of the site's ground). Every value is finite.
##   cloud_layers_a[i] = (genus, base, top, cover)
##   cloud_layers_b[i] = (org, towers 0..1, genus_b + 16 x org_b, morph 0..1)
## `towers` is how far a TCu / Cb deck has given way to its separate towers (1 as soon as
## the deck has cells, unless the layer says otherwise); `morph` is how far the layer is on
## its way to the type (genus_b, org_b), 0 = not changing. CloudDeckEase sets all three.
##   cloud_cells_a[i]  = (x, z, base, top)
##   cloud_cells_b[i]  = (radius, anvil_base, anvil_radius, maturity)
##   cloud_cells_c[i]  = (genus, seed 0..1 from the cell's id, decay 0..2, growth 0..1)
static func to_uniforms(deck: Dictionary, ground_y: float) -> Dictionary:
	var gy := _fin(ground_y, 0.0)
	var la := PackedVector4Array()
	var lb := PackedVector4Array()
	la.resize(MAX_LAYERS)
	lb.resize(MAX_LAYERS)
	var layers: Array = deck.get("layers", [])
	var tw_def := 0.0 if (deck.get("cells", []) as Array).is_empty() else 1.0
	for i in mini(layers.size(), MAX_LAYERS):
		var l: Dictionary = layers[i]
		la[i] = Vector4(float(int(l.get("genus", 0))),
			gy + _fin(float(l.get("base_m", 0.0)), 0.0),
			gy + _fin(float(l.get("top_m", 0.0)), 0.0),
			_c01(float(l.get("cover", 0.0))))
		var m := _c01(float(l.get("morph", 0.0)))
		lb[i] = Vector4(float(int(l.get("org", 0))), _c01(float(l.get("towers", tw_def))),
			float(int(l.get("genus_b", 0)) + 16 * int(l.get("org_b", 0))) if m > 0.0 else 0.0, m)
	var ca := PackedVector4Array()
	var cb := PackedVector4Array()
	var cc := PackedVector4Array()
	ca.resize(MAX_CELLS)
	cb.resize(MAX_CELLS)
	cc.resize(MAX_CELLS)
	var cells: Array = deck.get("cells", [])
	var n := mini(cells.size(), MAX_CELLS)
	for i in n:
		var c: Dictionary = cells[i]
		var ab := _fin(float(c.get("anvil_base_m", 0.0)), 0.0)
		ca[i] = Vector4(_fin(float(c.get("x_m", 0.0)), 0.0), _fin(float(c.get("z_m", 0.0)), 0.0),
			gy + _fin(float(c.get("base_m", 0.0)), 0.0), gy + _fin(float(c.get("top_m", 0.0)), 0.0))
		cb[i] = Vector4(maxf(_fin(float(c.get("radius_m", 0.0)), 0.0), 0.0),
			gy + ab if ab > 0.0 else 0.0,
			maxf(_fin(float(c.get("anvil_radius_m", 0.0)), 0.0), 0.0),
			_c01(float(c.get("maturity", 0.0))))
		cc[i] = Vector4(float(int(c.get("genus", 0))), float(int(c.get("id", 0)) & 0xFFFF) / 65535.0,
			clampf(_fin(float(c.get("decay", 0.0)), 0.0), 0.0, 2.0), _c01(float(c.get("growth", 1.0))))
	return {
		"cloud_layers_a": la, "cloud_layers_b": lb,
		"cloud_cells_a": ca, "cloud_cells_b": cb, "cloud_cells_c": cc,
		"cloud_cell_count": n,
		"cloud_halo": halo_of(deck),
	}


## The plain readout: "Cumulus at 1.2 km, cirrus at 9 km. Types inferred from
## cloud cover by height, instability and rain."
static func describe(deck: Dictionary) -> String:
	var layers: Array = deck.get("layers", [])
	if layers.is_empty():
		return "Clear sky."
	var sorted := layers.duplicate()
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["base_m"]) < float(b["base_m"]))
	var parts: PackedStringArray = []
	for i in sorted.size():
		var l: Dictionary = sorted[i]
		var nm: String = GENUS_NAMES.get(int(l["genus"]), "cloud")
		if i == 0:
			nm = nm.substr(0, 1).to_upper() + nm.substr(1)
		if int(l.get("org", -1)) == Org.WAVES:
			nm += " in waves"
		parts.append("%s at %.1f km" % [nm, float(l["base_m"]) / 1000.0])
	var text := ", ".join(parts) + "."
	for c in deck.get("cells", []):
		if float((c as Dictionary).get("anvil_radius_m", 0.0)) > 0.0:
			text += " An anvil is spreading."
			break
	match str(deck.get("source", "none")):
		"model":
			text += " Types from the forecast model's cloud layers, instability and rain."
		"proxy":
			text += " Types inferred from cloud cover by height, instability and rain."
		"total_only":
			text += " Types guessed from the total cloud cover and the time of day."
		"metar":
			var stn := str(deck.get("station", ""))
			if stn.is_empty():
				text += " Layers reported by the nearest airport."
			else:
				var ou := float(deck.get("obs_unix", 0.0))
				var dt := Time.get_datetime_dict_from_unix_time(int(ou))
				text += " Observed at %s %02d:%02d UTC." % [stn, int(dt["hour"]), int(dt["minute"])]
		"forced":
			text += " A preset sky."
	return text
