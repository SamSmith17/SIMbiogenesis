class_name GrassSward
extends RefCounted

## Lawns and meadows as a SWARD: what stands on the ground is a pure function
## of the calendar (the vegetation growth rule: nothing ticks, it scrubs).
##
## KINDS. "lawn" (mown every 1-2 weeks while it grows), "meadow" (a wild field:
## tall grass and wildflowers, never cut) and "hay" (a meadow cut once or twice
## a year). One GRASS YEAR runs from the coldest part of the winter to the next
## (15 January north of the equator, 15 July south of it); `year_run` walks it a
## day at a time from a known start, so any day's height, colour and cut are
## the same whenever and however often they are asked for.
##
## WHO READS IT. SwardRuntime (the look: height, curing, flowering, mow
## stripes), the Tune look preview, and the graph's sward plant node
## (`step`: clippings and hay as biomass, standing mass as telemetry).
##
## Every rate below is an estimate (est) unless a source is named.

const KINDS: Array[String] = ["lawn", "meadow", "hay"]
const LABELS := {"lawn": "Lawn", "meadow": "Wild meadow", "hay": "Hay meadow"}

## The day changes at this hour: a lawn is mown mid-morning, not at midnight.
const DAY_STARTS_H := 10.0

## Style keys (the vegetation style dict) and what they default to.
const DEFAULTS := {
	"lawn_mow_height_m": 0.06,
	"lawn_mow_interval_d": 10.0,
	"lawn_mown": true,
	"lawn_density": 1.0,
	"lawn_blade_width_mm": 7.0,
	"lawn_stripes": 0.6,
	"lawn_color_var": 0.5,
	"lawn_shag": 0.65,
	"meadow_height_m": 0.85,
	"meadow_density": 1.0,
	"meadow_blade_width_mm": 12.0,
	"meadow_flowers": 0.5,
	"meadow_color_var": 0.6,
	"meadow_edge_m": 3.0,
	"hay_cuts": 2.0,
	"sward_summer_dry": 0.35,
	"sward_blade_reach": 1.0,
}

## --- Growth ------------------------------------------------------------------
## Cool-season grass shoot growth against the day's mean air temperature:
## nothing under 4 C, best from 16 to 24 C, falling off in heat
## (Beard, Turfgrass: Science and Culture, 1973: optimum 15-24 C).
const T_BASE_C := 3.0
const T_OPT_LO_C := 14.0
const T_OPT_HI_C := 24.0
const T_MAX_C := 36.0
## A lawn's leaf growth at the best of spring, cm a day (est: 3 cm a week).
const LAWN_CM_PER_DAY := 0.45
## An unmown lawn stops here (it has gone to seed).
const LAWN_MAX_M := 0.24
## A scheduled mowing is skipped unless this much has grown (the one-third rule).
const MOW_MIN_CLIP_M := 0.012
## No mowing while growth is under this share of its best.
const MOW_MIN_GROWTH := 0.18
## Growth-factor days a meadow needs to reach full height (est: ~10 weeks of
## good spring growth).
const MEADOW_GROW_DAYS := 55.0
## A meadow's winter height as a share of its full height (lodged, matted).
const MEADOW_WINTER_SHARE := 0.3
## Days from full height to fully cured (gold).
const MEADOW_CURE_DAYS := 85.0
## Hay: the stubble left, the wait after full height before the cut, and how
## tall the regrowth gets against the first growth.
const HAY_STUBBLE_M := 0.08
const HAY_WAIT_DAYS := 8.0
const HAY_REGROWTH_SHARE := 0.6

## --- Mass (dry matter) -------------------------------------------------------
## Clippings per m2 per cm of lawn cut (est: 2-7 t/ha a year of clippings off
## ~65 cm of yearly growth).
const LAWN_DM_KG_M2_CM := 0.006
## What stands under the mowing height (stubble and thatch), kg/m2 (est).
const LAWN_BASE_KG_M2 := 0.15
## Meadow dry matter per m2 per cm of height (est: a 4 t/ha first hay cut at
## ~0.85 m).
const MEADOW_DM_KG_M2_CM := 0.005

static var _growth_cache: Dictionary = {}
static var _year_cache: Dictionary = {}
const _YEAR_CACHE_MAX := 24


# ---------------------------------------------------------------------------
# Calendar (pure; the clock's own day count: day 0 = 0001-01-01)
# ---------------------------------------------------------------------------

static func is_leap(y: int) -> bool:
	return (y % 4 == 0 and y % 100 != 0) or y % 400 == 0


static func days_before_year(y: int) -> int:
	var p := y - 1
	@warning_ignore("integer_division")
	return 365 * p + p / 4 - p / 100 + p / 400


static func year_of_abs_day(day: int) -> int:
	var y := maxi(1, int(float(day) / 365.2425) + 1)
	while days_before_year(y) > day:
		y -= 1
	while days_before_year(y + 1) <= day:
		y += 1
	return y


## The sward's day for an absolute hour (it rolls over at DAY_STARTS_H).
static func sward_day(abs_h: float) -> int:
	return int(floor((abs_h - DAY_STARTS_H) / 24.0))


## Day of the year, 0-based, of an absolute day.
static func doy0(day: int) -> int:
	return day - days_before_year(year_of_abs_day(day))


## The first day of the grass year `day` is in.
static func grass_year_start(day: int, lat: float) -> int:
	var y := year_of_abs_day(day)
	var anchor := 14 if lat >= 0.0 else 195
	var start := days_before_year(y) + anchor
	if day < start:
		start = days_before_year(y - 1) + anchor
	return start


# ---------------------------------------------------------------------------
# Growth factor (pure)
# ---------------------------------------------------------------------------

static func temp_factor(t_c: float) -> float:
	if t_c <= T_BASE_C or t_c >= T_MAX_C:
		return 0.0
	if t_c < T_OPT_LO_C:
		return (t_c - T_BASE_C) / (T_OPT_LO_C - T_BASE_C)
	if t_c <= T_OPT_HI_C:
		return 1.0
	return maxf(0.0, 1.0 - 0.85 * (t_c - T_OPT_HI_C) / (T_MAX_C - T_OPT_HI_C))


## How fast grass grows on this day of the year at this latitude, 0..1:
## temperature (the site's climate, not today's weather), the height of the
## noon sun, and a midsummer slow-down for unwatered grass (`summer_dry` 0..1).
static func growth_factor(doy: int, lat: float, summer_dry: float) -> float:
	var key := "%d|%d|%d" % [roundi(lat * 2.0), doy, roundi(summer_dry * 20.0)]
	if _growth_cache.has(key):
		return float(_growth_cache[key])
	var t := 0.0
	for h in [9.0, 12.0, 15.0, 18.0]:  # grass grows by day
		t += SiteClimate.temp_c(lat, doy, float(h))
	t *= 0.25
	var decl := -23.44 * cos(TAU * (float(doy) + 10.0) / 365.0)
	var noon := clampf(sin(deg_to_rad(90.0 - absf(lat - decl))), 0.0, 1.0)
	var light := 0.35 + 0.65 * noon
	var nh := SeasonModel.to_nh_doy(doy, lat)
	var bump := exp(-pow((nh - 215.0) / 38.0, 2.0)) * SeasonModel.seasonality_strength(lat)
	var g := clampf(temp_factor(t) * light * (1.0 - clampf(summer_dry, 0.0, 1.0) * bump), 0.0, 1.0)
	if _growth_cache.size() > 6000:
		_growth_cache.clear()
	_growth_cache[key] = g
	return g


# ---------------------------------------------------------------------------
# Options
# ---------------------------------------------------------------------------

static func opt(settings: Dictionary, key: String) -> Variant:
	return settings.get(key, DEFAULTS.get(key))


## What the year's run depends on, from a style / settings dict.
static func run_opts(kind: String, settings: Dictionary) -> Dictionary:
	return {
		"kind": kind if kind in KINDS else "lawn",
		"mow_h": clampf(float(opt(settings, "lawn_mow_height_m")), 0.02, 0.15),
		"mow_every": clampi(int(round(float(opt(settings, "lawn_mow_interval_d")))), 3, 30),
		"mown": bool(opt(settings, "lawn_mown")),
		"full_h": clampf(float(opt(settings, "meadow_height_m")), 0.25, 1.8),
		"cuts": clampi(int(round(float(opt(settings, "hay_cuts")))), 1, 3),
		"dry": clampf(float(opt(settings, "sward_summer_dry")), 0.0, 1.0),
	}


# ---------------------------------------------------------------------------
# One grass year (pure, cached)
# ---------------------------------------------------------------------------

## A whole grass year from `start` (an absolute day), a value per day:
## {h: height m, cure: 0 green .. 1 straw, flower: 0..1, since: days since the
## last cut (999 = none this year), cut: kg/m2 dry matter cut that day,
## grow: growth factor}.
static func year_run(o: Dictionary, lat: float, start: int) -> Dictionary:
	var key := "%s|%d|%d|%.3f|%d|%s|%.2f|%d|%.2f" % [str(o["kind"]), roundi(lat * 2.0), start,
		float(o["mow_h"]), int(o["mow_every"]), str(o["mown"]), float(o["full_h"]), int(o["cuts"]),
		float(o["dry"])]
	if _year_cache.has(key):
		return _year_cache[key]
	var n := 367
	var hs := PackedFloat32Array()
	var cure := PackedFloat32Array()
	var flower := PackedFloat32Array()
	var since := PackedFloat32Array()
	var cut := PackedFloat32Array()
	var grow := PackedFloat32Array()
	hs.resize(n)
	cure.resize(n)
	flower.resize(n)
	since.resize(n)
	cut.resize(n)
	grow.resize(n)
	var kind := str(o["kind"])
	var dry := float(o["dry"])
	var seasonal := SeasonModel.seasonality_strength(lat)
	if kind == "lawn":
		var mow_h := float(o["mow_h"])
		var h := mow_h
		var last := 999.0
		for i in n:
			var d := start + i
			var doy := doy0(d)
			# A lawn is watered or at least kept: it slows less in a dry summer.
			var g := growth_factor(doy, lat, dry * 0.4)
			h = minf(h + LAWN_CM_PER_DAY * 0.01 * g, LAWN_MAX_M)
			last = minf(last + 1.0, 999.0)
			var c := 0.0
			if bool(o["mown"]) and d % int(o["mow_every"]) == 0 and g >= MOW_MIN_GROWTH \
					and h >= mow_h + MOW_MIN_CLIP_M:
				c = (h - mow_h) * 100.0 * LAWN_DM_KG_M2_CM
				h = mow_h
				last = 0.0
			hs[i] = h
			cut[i] = c
			since[i] = last
			grow[i] = g
			# Dormant turf yellows a little in deep winter and in a dry midsummer.
			var nh := SeasonModel.to_nh_doy(doy, lat)
			var winter := exp(-pow((fposmod(nh + 182.0, 365.0) - 197.0) / 40.0, 2.0)) * seasonal
			var summer := exp(-pow((nh - 215.0) / 30.0, 2.0)) * seasonal * dry
			cure[i] = clampf(0.45 * winter * (1.0 - g) + 0.5 * summer, 0.0, 0.7)
			# Unmown, it heads like a meadow.
			flower[i] = clampf((h - 0.15) / 0.08, 0.0, 1.0) * (1.0 - cure[i])
	else:
		var full := float(o["full_h"])
		var low := full * MEADOW_WINTER_SHARE
		var is_hay := kind == "hay"
		var acc := 0.0          # growth-factor days since the start or the last cut
		var top := full         # what this growth can reach
		var base := low         # what it started from
		var full_days := 0.0    # days spent at full height
		var cuts_left := int(o["cuts"]) if is_hay else 0
		var last := 999.0
		for i in n:
			var d := start + i
			var doy := doy0(d)
			var g := growth_factor(doy, lat, dry)
			acc += g
			last = minf(last + 1.0, 999.0)
			var need := MEADOW_GROW_DAYS * (top / maxf(full, 0.01))
			var f := clampf(acc / maxf(need, 1.0), 0.0, 1.0)
			# A smooth start and finish: slow shoots, a fast middle, the heads last.
			var h := lerpf(base, top, f * f * (3.0 - 2.0 * f))
			if f >= 1.0:
				full_days += 1.0
			var c := 0.0
			if is_hay and cuts_left > 0 and f >= 1.0 and full_days >= HAY_WAIT_DAYS and g >= 0.1:
				c = maxf(h - HAY_STUBBLE_M, 0.0) * 100.0 * MEADOW_DM_KG_M2_CM
				cuts_left -= 1
				acc = 0.0
				full_days = 0.0
				base = HAY_STUBBLE_M
				top = full * HAY_REGROWTH_SHARE
				h = HAY_STUBBLE_M
				last = 0.0
			# How far a standing meadow cures in summer depends on how dry the
			# summer is: in a damp climate it stays half green under its gold
			# seed heads until the frosts (est).
			var cu := minf(clampf(full_days / MEADOW_CURE_DAYS, 0.0, 1.0), clampf(0.12 + dry, 0.12, 1.0))
			var nh_doy := SeasonModel.to_nh_doy(doy, lat)
			cu = maxf(cu, smoothstep(288.0, 335.0, float(nh_doy)) * seasonal * (1.0 if f >= 0.5 else 0.0))
			# Late in the year the standing straw lodges back toward its winter mat.
			var lodge := smoothstep(285.0, 345.0, float(i)) * seasonal
			h = lerpf(h, minf(h, low), lodge)
			# The winter mat is straw; new shoots green it from below.
			var young := 1.0 - f
			var winter_straw := (young * 0.9 * seasonal) if base >= low - 0.001 else 0.0
			hs[i] = h
			cut[i] = c
			since[i] = last
			grow[i] = g
			cure[i] = clampf(maxf(cu, winter_straw), 0.0, 1.0)
			# In flower from most of the way up until it starts to cure.
			flower[i] = smoothstep(0.7, 1.0, f) * (1.0 - smoothstep(0.25, 0.9, cu))
	var out := {"start": start, "h": hs, "cure": cure, "flower": flower, "since": since,
		"cut": cut, "grow": grow}
	if _year_cache.size() >= _YEAR_CACHE_MAX:
		_year_cache.clear()
	_year_cache[key] = out
	return out


## The sward on one absolute hour.
## {height_m, cure, flower, since_cut_d, growth, cut_today_kg_m2, standing_kg_m2}.
static func state_at(kind: String, settings: Dictionary, lat: float, abs_h: float) -> Dictionary:
	var o := run_opts(kind, settings)
	var day := sward_day(abs_h)
	var start := grass_year_start(day, lat)
	var run := year_run(o, lat, start)
	var i := clampi(day - start, 0, 366)
	var h := float((run["h"] as PackedFloat32Array)[i])
	return {
		"height_m": h,
		"cure": float((run["cure"] as PackedFloat32Array)[i]),
		"flower": float((run["flower"] as PackedFloat32Array)[i]),
		"since_cut_d": float((run["since"] as PackedFloat32Array)[i]),
		"growth": float((run["grow"] as PackedFloat32Array)[i]),
		"cut_today_kg_m2": float((run["cut"] as PackedFloat32Array)[i]),
		"standing_kg_m2": standing_kg_m2(str(o["kind"]), o, h),
	}


## Dry matter standing on a square metre at height `h`.
static func standing_kg_m2(kind: String, o: Dictionary, h: float) -> float:
	if kind == "lawn":
		return LAWN_BASE_KG_M2 + maxf(h - float(o["mow_h"]), 0.0) * 100.0 * LAWN_DM_KG_M2_CM
	return h * 100.0 * MEADOW_DM_KG_M2_CM


## Dry matter cut per m2 on the sward days after `from_h` up to and including
## `to_h`'s (clippings, hay). At most 400 days are walked.
static func cut_between(kind: String, settings: Dictionary, lat: float, from_h: float, to_h: float) -> float:
	var d0 := sward_day(from_h)
	var d1 := sward_day(to_h)
	if d1 <= d0:
		return 0.0
	d0 = maxi(d0, d1 - 400)
	var o := run_opts(kind, settings)
	var total := 0.0
	var d := d0 + 1
	while d <= d1:
		var start := grass_year_start(d, lat)
		var run := year_run(o, lat, start)
		total += float((run["cut"] as PackedFloat32Array)[clampi(d - start, 0, 366)])
		d += 1
	return total


## A whole year's cut and growth per m2 (the year `abs_h` is in):
## {cut_kg_m2, cuts, peak_h}.
static func year_summary(kind: String, settings: Dictionary, lat: float, abs_h: float) -> Dictionary:
	var o := run_opts(kind, settings)
	var start := grass_year_start(sward_day(abs_h), lat)
	var run := year_run(o, lat, start)
	var total := 0.0
	var cuts := 0
	var peak := 0.0
	for i in 365:
		var c := float((run["cut"] as PackedFloat32Array)[i])
		if c > 0.0:
			total += c
			cuts += 1
		peak = maxf(peak, float((run["h"] as PackedFloat32Array)[i]))
	return {"cut_kg_m2": total, "cuts": cuts, "peak_h": peak}


# ---------------------------------------------------------------------------
# The graph node
# ---------------------------------------------------------------------------

## What a sward adds to its plant node. `tag` names the area ("" for painted
## grass), `kind` lawn | meadow | hay.
static func node_specs(kind: String, tag: String, lat: float, settings: Dictionary) -> Dictionary:
	var k := kind if kind in KINDS else "lawn"
	var out := {
		"sward_id": "swd_%s_%s" % [k, tag],
		"sward_kind": k,
		"site_lat": lat,
		"veg_kind": "grass_lawn" if k == "lawn" else "grass_field",
		"clippings_left_kg": 0.0,
	}
	for key in DEFAULTS:
		if settings.has(key):
			out[key] = settings[key]
	return out


static func node_label(kind: String) -> String:
	return I18n.t(str(LABELS.get(kind, "Lawn")))


## ResourceFlowEngine._process_plant's ONE call for a node with `sward_id`.
## The sward grows by the calendar; what the engine does is carry the cut
## (clippings, hay) to the biomass store on `residue_out`, or leave it on the
## ground when nothing is wired, and write the telemetry. A scrub back holds.
static func step(eng: Object, item: Dictionary, specs: Dictionary, net_rates: Dictionary,
		dt_hours: float, abs_h: float) -> void:
	var iid := str(item.get("id", ""))
	var states: Dictionary = eng.get("_terrace_state")
	var st: Dictionary = states.get(iid, {"last_h": -1.0, "pend_kg": 0.0})
	var last_h := float(st.get("last_h", -1.0))
	if dt_hours <= 0.0 or (last_h >= 0.0 and abs_h < last_h - 1e-6):
		st["last_h"] = abs_h
		states[iid] = st
		return
	var kind := str(specs.get("sward_kind", "lawn"))
	var lat := float(specs.get("site_lat", 45.0))
	var area := maxf(float(specs.get("area_m2", 0.0)), 0.0)
	var pend := float(st.get("pend_kg", 0.0))
	if last_h >= 0.0:
		pend += cut_between(kind, specs, lat, last_h, abs_h) * area
	var left := float(specs.get("clippings_left_kg", 0.0))
	var put := 0.0
	if pend > 0.001:
		put = float(eng.call("_terrace_deliver", iid, "residue_out", "biomass", pend, net_rates,
				dt_hours, abs_h))
		pend -= put
		if str(eng.call("_tank_at_port", iid, "residue_out", false)).is_empty():
			left += pend
			pend = 0.0
	st["pend_kg"] = pend
	st["last_h"] = abs_h
	states[iid] = st
	var s := state_at(kind, specs, lat, abs_h)
	var o := run_opts(kind, specs)
	var grow_m_day := 0.0
	if kind == "lawn":
		grow_m_day = LAWN_CM_PER_DAY * 0.01 * float(s["growth"])
	else:
		grow_m_day = float(o["full_h"]) * (1.0 - MEADOW_WINTER_SHARE) * float(s["growth"]) / MEADOW_GROW_DAYS
	var density := LAWN_DM_KG_M2_CM if kind == "lawn" else MEADOW_DM_KG_M2_CM
	var grown_h := grow_m_day * 100.0 * density * area / 24.0
	specs["sward_height_m"] = snappedf(float(s["height_m"]), 0.001)
	specs["standing_kg"] = snappedf(float(s["standing_kg_m2"]) * area, 0.1)
	specs["biomass_kg_h"] = snappedf(grown_h, 0.0001)
	specs["food_kg_h"] = 0.0
	specs["residue_kg_h"] = snappedf(put / dt_hours, 0.0001)
	specs["residue_waiting_kg"] = snappedf(pend, 0.001)
	specs["clippings_left_kg"] = snappedf(left, 0.001)
	specs["display_value"] = display_text(kind, s, pend, left)
	eng.call("_write_if_changed", iid, item, specs, ["sward_height_m", "standing_kg", "biomass_kg_h",
		"food_kg_h", "residue_kg_h", "residue_waiting_kg", "clippings_left_kg", "display_value"])
	eng.call("_write_node_state", iid, specs,
			GraphNodeState.RUNNING if float(s["growth"]) > 0.02 else GraphNodeState.IDLE)
	var by_source: Dictionary = eng.get("_resource_conns_by_source_item")
	for conn: Dictionary in (by_source.get(iid, []) as Array):
		if str(conn.get("source_handle_id", conn.get("source_handle", ""))) == "residue_out":
			eng.call("_cache_conn_flow", str(conn.get("id", "")), put / dt_hours, "biomass")


static func display_text(kind: String, s: Dictionary, waiting_kg: float, left_kg: float) -> String:
	var cm := "%d" % int(roundf(float(s["height_m"]) * 100.0))
	var since := float(s["since_cut_d"])
	var text := I18n.f("{label} {cm} cm", {"label": node_label(kind), "cm": cm})
	if since < 60.0:
		var word := I18n.t("mown") if kind == "lawn" else I18n.t("cut")
		text += I18n.f(" · {word} {d} d ago", {"word": word, "d": "%d" % int(since)})
	elif kind != "lawn" and float(s["flower"]) > 0.4:
		text += I18n.t(" · in flower")
	if waiting_kg > 0.05:
		text += I18n.f(" · {kg} kg waiting", {"kg": "%.1f" % waiting_kg})
	elif left_kg > 0.05:
		text += I18n.f(" · {kg} kg left on the ground", {"kg": "%.0f" % left_kg})
	return text
