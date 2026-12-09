class_name WildfirePlan
extends RefCounted
## What a player's choices make of a wildfire, and what it does to the site (F-048 slice 8a).
## Pure, like StormPlan: the panel, the timeline band and "Watch" read the same numbers.

## Red-flag weather (ESTIMATE): hot, dry and windy; the night eases to 40 % of the wind and RH 40.
const RED_TEMP_DAY_C := 35.0
const RED_TEMP_NIGHT_C := 24.0
const RED_RH_DAY := 12.0
const RED_RH_NIGHT := 40.0
const RED_NIGHT_WIND := 0.4
const WATCH_SECONDS := 60.0
const WATCH_LEAD_H := 0.3
const WATCH_TAIL_H := 1.0
const FRONT_NEAR_M := 1500.0


static func defaults() -> Dictionary:
	return {"dist_m": 2000.0, "bearing_deg": -1.0, "in_h": 2.0, "cond": "red_flag", "wind_ms": 12.0,
		"dryness": 1.0, "hours": 24.0, "line_m": 0.0, "now_h": 0.0, "rows": []}


## The record the choices describe. `site` is x east, z south. cond "weather" uses `rows` (the
## world's own hours, from weather_rows) and falls back to a mild day with none; "red_flag" makes
## the hot, dry, windy hours. The start is `dist_m` from the site along `bearing_deg` (seen from the
## site; -1 = upwind: where the weather's wind comes from).
static func make(c: Dictionary, site: Vector2) -> Dictionary:
	var d := defaults()
	d.merge(c, true)
	var dist := clampf(float(d["dist_m"]), 500.0, 4000.0)
	var hours := clampf(float(d["hours"]), WildfireEvent.HOURS_MIN, WildfireEvent.HOURS_MAX)
	var ign_h := float(d["now_h"]) + float(d["in_h"])
	var rows: Array = []
	var weather_rows_in: Array = d["rows"] if d["rows"] is Array else []
	var b := float(d["bearing_deg"])
	if b < 0.0:
		b = float((weather_rows_in[0] as Array)[1]) if (str(d["cond"]) == "weather" and not weather_rows_in.is_empty()) else 270.0
	b = fposmod(b, 360.0)
	if str(d["cond"]) == "weather":
		if weather_rows_in.is_empty():
			for i in int(ceilf(hours)) + 1:
				rows.append([4.0, b, 24.0, 35.0, 0.0])
		else:
			rows = weather_rows_in.duplicate(true)
	else:
		var wind := clampf(float(d["wind_ms"]), 5.0, 25.0)
		for i in int(ceilf(hours)) + 1:
			var tod := fposmod(ign_h + float(i), 24.0)
			var night := tod >= 21.0 or tod < 6.0
			rows.append([wind * (RED_NIGHT_WIND if night else 1.0), b,
				RED_TEMP_NIGHT_C if night else RED_TEMP_DAY_C,
				RED_RH_NIGHT if night else RED_RH_DAY, 0.0])
	var at := site + Vector2(sin(deg_to_rad(b)), -cos(deg_to_rad(b))) * dist
	return WildfireEvent.clean({
		"label": I18n.f("Wildfire, {t}", {"t": StormPlan.clock_text(ign_h)}),
		"source": "directed", "ignite_h": ign_h, "x": at.x, "z": at.y, "line_m": float(d["line_m"]),
		"hours": hours, "dryness": float(d["dryness"]), "seed": int(hash([ign_h, at.x, at.y]) & 0x7fffffff),
		"wx": rows})


## The world's own weather, one row an hour from `ignite_h` ([wind_ms, from_deg, temp_c, rh_pct,
## rain_mm]); a missing reading is a mild default. `ws` = WeatherService.
static func weather_rows(ws: Object, clock: CelestialClock, ignite_h: float, hours: float) -> Array:
	var rows: Array = []
	for i in int(ceilf(hours)) + 1:
		var dd: Dictionary = clock.abs_hours_to_date(ignite_h + float(i))
		var m := int(dd.get("month", 6))
		var day := int(dd.get("day", 15))
		var hr := float(dd.get("day_time", 12.0))
		var y := int(dd.get("year", 0))
		var vals := [float(ws.call("wind_speed_ms", m, day, hr, y)), float(ws.call("wind_direction_deg", m, day, hr, y)),
			float(ws.call("temperature_c", m, day, hr, y)), float(ws.call("humidity_pct", m, day, hr, y)),
			float(ws.call("rain_rate_mmh", m, day, hr, y))]
		var dflt := [4.0, 270.0, 22.0, 40.0, 0.0]
		for k in 5:
			if not is_finite(float(vals[k])):
				vals[k] = dflt[k]
		rows.append(vals)
	return rows


## The timeline band: {hits, first_h, peak_h, last_h}. Ignition to a few hours after it reaches
## the site (or after the last burning).
static func band(ev: Dictionary, map: Dictionary) -> Dictionary:
	var a := WildfireEvent.start_h(ev)
	var hours := float(ev.get("hours", 24.0))
	if map.is_empty():
		return {"hits": true, "first_h": a, "peak_h": a, "last_h": a + minf(hours, 24.0)}
	var arr := float(map.get("site_arrival", NAN))
	if is_finite(arr):
		return {"hits": true, "first_h": a, "peak_h": a + arr, "last_h": a + minf(arr + 3.0, hours)}
	return {"hits": true, "first_h": a, "peak_h": a, "last_h": a + minf(float(map["last_h"]) + 1.0, hours)}


## {ready, arrives (bool), arrive_abs_h (NAN never), after_h, front_kmh, flame_m, area_ha,
## area_at ("midnight" | "the end"), area_at_h, closest_m, closest_dir_deg}.
static func summary(ev: Dictionary, map: Dictionary, _site: Vector2 = Vector2.ZERO) -> Dictionary:
	var out := {"ready": false, "arrives": false, "arrive_abs_h": NAN, "after_h": NAN, "front_kmh": 0.0,
		"flame_m": 0.0, "area_ha": 0.0, "area_at": "the end", "area_at_h": WildfireEvent.end_h(ev),
		"closest_m": INF, "closest_dir_deg": NAN}
	if map.is_empty() or ev.is_empty():
		return out
	out["ready"] = true
	var ign_h := WildfireEvent.start_h(ev)
	var hours := float(ev.get("hours", 24.0))
	var mid := ceilf((ign_h + 0.01) / 24.0) * 24.0
	if mid - ign_h <= hours:
		out["area_at"] = "midnight"
		out["area_at_h"] = mid
	out["area_ha"] = WildfireSpread.area_ha_abs(map, float(out["area_at_h"]))
	var arr := float(map.get("site_arrival", NAN))
	if is_finite(arr):
		out["arrives"] = true
		out["arrive_abs_h"] = ign_h + arr
		out["after_h"] = arr
		out["front_kmh"] = float(map.get("site_rate_kmh", 0.0))
		out["flame_m"] = float(map.get("site_flame_m", 0.0))
	else:
		var cm := float(map.get("closest_m", INF))
		out["closest_m"] = cm
		if is_finite(cm):
			var s: Vector2 = map["site"]
			var at: Vector2 = map["closest_at"]
			out["closest_dir_deg"] = fposmod(rad_to_deg(atan2(at.x - s.x, -(at.y - s.y))), 360.0)
	return out


static func words(ev: Dictionary, map: Dictionary, site: Vector2 = Vector2.ZERO) -> String:
	if ev.is_empty():
		return ""
	var s := summary(ev, map, site)
	if not bool(s["ready"]):
		return I18n.t("Working out how it spreads...")
	var area := UnitsPref.area_ha(float(s["area_ha"]))
	var when := I18n.t(str(s["area_at"]))
	if bool(s["arrives"]):
		return I18n.f("It reaches the site about {t}, {after} after it starts, with {flame} flames. {area} by {when}.",
			{"t": StormPlan.clock_text(float(s["arrive_abs_h"])), "after": UiText.duration(float(s["after_h"])),
			"flame": UnitsPref.len_small(float(s["flame_m"])), "area": area, "when": when})
	if is_finite(float(s["closest_m"])):
		return I18n.f("It dies out {dist} {dir} of the site. {area} by {when}.",
			{"dist": UnitsPref.dist_short(float(s["closest_m"])),
			"dir": "to the " + I18n.t(StormPlan.compass_word(float(s["closest_dir_deg"]))), "area": area, "when": when})
	return I18n.f("It never gets near the site. {area} by {when}.", {"area": area, "when": when})


## "Watch": {start_h, end_h, time_scale}: from 0.3 h before ignition to 1 h after it reaches the site
## (or the end), about 60 s on screen. {} while the map is not worked out.
static func watch(ev: Dictionary, map: Dictionary) -> Dictionary:
	if ev.is_empty() or map.is_empty():
		return {}
	var a := WildfireEvent.start_h(ev) - WATCH_LEAD_H
	var arr := float(map.get("site_arrival", NAN))
	var b := WildfireEvent.start_h(ev) + (arr if is_finite(arr) else float(map["last_h"])) + WATCH_TAIL_H
	b = minf(b, WildfireEvent.end_h(ev) + WATCH_TAIL_H)
	var scale := clampf((b - a) / WATCH_SECONDS, StormPlan.WATCH_MIN_SCALE, StormPlan.WATCH_MAX_SCALE)
	return {"start_h": a, "end_h": b, "time_scale": scale}
