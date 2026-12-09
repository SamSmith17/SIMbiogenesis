class_name FloodPlan
extends RefCounted
## What a player's choices make of a flood, and what it does to the site (F-048 slice 9). Pure, like
## StormPlan and WildfirePlan: the panel, the timeline band and "Watch" read the same numbers.

const WATCH_SECONDS := 60.0
const WATCH_LEAD_H := 0.5
const WATCH_TAIL_H := 2.0
## Hours of a river flood: how much is rise, hold and fall (ESTIMATE: a lowland river rises quicker than
## it falls).
const RISE_SHARE := 0.30
const HOLD_SHARE := 0.15
const FALL_SHARE := 0.55
const DAYS := ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]


static func defaults() -> Dictionary:
	return {"kind": "river", "rise_m": 2.5, "hours": 48.0, "rain_mm": 100.0, "rain_h": 12.0, "soak": 0.3,
		"in_h": 2.0, "now_h": 0.0, "rows": [], "stage": [], "source": "directed", "weather": false}


## The record the choices describe. kind "river" | "rain" | "gauge". For "rain": `weather` true uses
## `rows` (the world's own hourly rain from weather_rows), else `rain_mm` spread evenly over `rain_h`
## hours. For "gauge": `stage` = [[hours, m]] from StreamGauge.stage_rows. {} when it cannot be a flood.
static func make(c: Dictionary) -> Dictionary:
	var d := defaults()
	d.merge(c, true)
	var kind := str(d["kind"])
	var start := float(d["now_h"]) + float(d["in_h"])
	var rec := {"kind": kind, "start_h": start, "source": str(d["source"]),
		"seed": int(hash([kind, snappedf(start, 0.01)]) & 0x7fffffff)}
	match kind:
		"river":
			var hours := clampf(float(d["hours"]), 6.0, 200.0)
			rec["rise_m"] = float(d["rise_m"])
			rec["rise_h"] = hours * RISE_SHARE
			rec["hold_h"] = hours * HOLD_SHARE
			rec["fall_h"] = hours * FALL_SHARE
			rec["label"] = I18n.f("River flood, {t}", {"t": StormPlan.clock_text(start)})
		"rain":
			var rows: Array = []
			if bool(d["weather"]):
				rows = (d["rows"] as Array).duplicate()
			else:
				var h := clampi(int(round(float(d["rain_h"]))), 1, FloodEvent.MAX_ROWS - 24)
				for i in h:
					rows.append(float(d["rain_mm"]) / float(h))
			rec["rain"] = rows
			rec["soak"] = float(d["soak"])
			rec["label"] = I18n.f("Rain flood, {t}", {"t": StormPlan.clock_text(start)})
		"gauge":
			rec["stage"] = (d["stage"] as Array).duplicate(true)
			rec["label"] = I18n.f("Gauge flood, {t}", {"t": StormPlan.clock_text(start)})
		_:
			return {}
	return FloodEvent.clean(rec)


## The world's own rain, one row (mm/h) an hour from `start_h`; a missing reading is 0. `ws` =
## WeatherService (it already holds any storm placed in the world: StormOverlay sits inside it).
static func weather_rows(ws: Object, clock: CelestialClock, start_h: float, hours: float) -> Array:
	var rows: Array = []
	for i in int(ceilf(hours)):
		var dd: Dictionary = clock.abs_hours_to_date(start_h + float(i) + 0.5)
		var v := float(ws.call("rain_rate_mmh", int(dd.get("month", 6)), int(dd.get("day", 15)),
			float(dd.get("day_time", 12.0)), int(dd.get("year", 0))))
		rows.append(v if is_finite(v) else 0.0)
	return rows


## Total rain (mm) of a record's rows.
static func rain_total_mm(ev: Dictionary) -> float:
	var t := 0.0
	for v: Variant in ev.get("rain", []):
		t += float(v)
	return t


static func day_word(abs_h: float) -> String:
	return I18n.t(str(DAYS[int(floor(abs_h / 24.0)) % 7]))


## The timeline band: {hits, first_h, peak_h, last_h}. The site's wet hours when it floods, else the
## time the flood lasts.
static func band(ev: Dictionary, map: Dictionary) -> Dictionary:
	var a := FloodEvent.start_h(ev)
	var b := FloodEvent.end_h(ev)
	if map.is_empty():
		return {"hits": true, "first_h": a, "peak_h": a, "last_h": b}
	var s := FloodStage.summary(map)
	if not bool(s["dry"]):
		return {"hits": true, "first_h": float(s["first_h"]), "peak_h": float(s["peak_h"]), "last_h": float(s["last_h"])}
	return {"hits": true, "first_h": a, "peak_h": a, "last_h": minf(float(s["gone_h"]), b)}


## {ready, dry, first_h, peak_h, peak_depth, area_ha, gone_h, closest_m, closest_dir_deg, ...}
static func summary(_ev: Dictionary, map: Dictionary) -> Dictionary:
	return FloodStage.summary(map)


static func words(ev: Dictionary, map: Dictionary) -> String:
	if ev.is_empty():
		return ""
	var s := FloodStage.summary(map)
	if not bool(s["ready"]):
		return I18n.t("Working out where the water goes...")
	if str(ev.get("kind", "")) == "rain" and rain_total_mm(ev) < 1.0:
		return I18n.t("There is almost no rain in it: nothing floods.")
	var area := UnitsPref.area_ha(float(s["area_ha"]))
	var gone := I18n.f("Gone by {d} {t}.", {"d": day_word(float(s["gone_h"])), "t": StormPlan.clock_text(float(s["gone_h"]))})
	if float(s["area_ha"]) < 0.1:
		return I18n.t("The water stays in its channel. Nothing floods.")
	if not bool(s["dry"]):
		return I18n.f("The water reaches the site about {t} and stands {d} deep at {p}. {area} under water. {gone}",
			{"t": StormPlan.clock_text(float(s["first_h"])), "d": UnitsPref.len_small(float(s["peak_depth"])),
			"p": StormPlan.clock_text(float(s["peak_h"])), "area": area, "gone": gone})
	if is_finite(float(s["closest_m"])):
		return I18n.f("The site stays dry. The water comes within {d}. {area} under water. {gone}",
			{"d": UnitsPref.dist_short(float(s["closest_m"])), "area": area, "gone": gone})
	return I18n.f("The site stays dry. {area} under water. {gone}", {"area": area, "gone": gone})


## "Watch": {start_h, end_h, time_scale}: from half an hour before the flood to two after the water
## has gone, about 60 s on screen. {} while the map is not worked out.
static func watch(ev: Dictionary, map: Dictionary) -> Dictionary:
	if ev.is_empty() or map.is_empty():
		return {}
	var s := FloodStage.summary(map)
	var a := FloodEvent.start_h(ev) - WATCH_LEAD_H
	var b := minf(float(s["gone_h"]), FloodEvent.end_h(ev)) + WATCH_TAIL_H
	var scale := clampf((b - a) / WATCH_SECONDS, StormPlan.WATCH_MIN_SCALE, StormPlan.WATCH_MAX_SCALE)
	return {"start_h": a, "end_h": b, "time_scale": scale}
