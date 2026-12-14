class_name VillageCharter
extends RefCounted

## A village's charter: what it is for, the goals it has set itself, its money
## and the events it has planned (F-056, plans/YEAR_ONE_SLICE_PLAN.md).
##
## Pure and autoload-free. Days count from the run's (or world's) start: day 0
## is the arrival. A goal is measured on a METRIC the simulation computes once a
## day (see METRICS); `evaluate` says whether it is met, on track or behind,
## using the trend of the last FORECAST_WINDOW_D days carried to its date.

const FORECAST_WINDOW_D := 30
const VERSION := 1

## metric id -> {label, unit, cmp: ">=" | "<=", why}
const METRICS := {
	"food_from_site_pct": {"label": "Food from the site", "unit": "%", "cmp": ">=",
		"why": "kcal grown on site over the last 30 days ÷ the kcal everyone needed"},
	"truck_water_m3": {"label": "Water brought in by truck", "unit": "m³", "cmp": "<=",
		"why": "every water delivery since the arrival"},
	"housed_pct": {"label": "People with a house", "unit": "%", "cmp": ">=",
		"why": "beds in finished houses ÷ people living here"},
	"power_ok_pct": {"label": "Hours with power", "unit": "%", "cmp": ">=",
		"why": "share of the last 30 days the AC was on"},
	"people": {"label": "People living here", "unit": "", "cmp": ">=",
		"why": "the camp's headcount"},
	"cash_usd": {"label": "Money in the bank", "unit": "$", "cmp": ">=",
		"why": "cash after every purchase, due and running cost"},
}

const EVENT_KINDS := ["grant", "expense", "income", "join", "note"]


static func defaults() -> Dictionary:
	return {
		"v": VERSION,
		"name": "",
		"vision": "",
		"values": [],
		"goals": [],
		# start_usd: the money the members put in at the start; dues per person
		# per month; fixed running costs per month (internet, insurance, phones).
		"budget": {"start_usd": 0.0, "dues_usd_person_month": 0.0, "fixed_usd_month": 0.0,
			"reserve_months": 2.0},
		"events": [],
		# How many building projects the camp works on at once.
		"crews": 2,
	}


## A clean copy: unknown goal metrics and event kinds are dropped, numbers clamped.
static func resolve(raw: Variant) -> Dictionary:
	var c := defaults()
	if not (raw is Dictionary):
		return c
	var r: Dictionary = raw
	c["name"] = str(r.get("name", ""))
	c["vision"] = str(r.get("vision", ""))
	var vals: Array = []
	for v in (r.get("values", []) if r.get("values", []) is Array else []):
		vals.append(str(v))
	c["values"] = vals
	var goals: Array = []
	var gi := 0
	for g in (r.get("goals", []) if r.get("goals", []) is Array else []):
		if not (g is Dictionary):
			continue
		var gd: Dictionary = g
		var metric := str(gd.get("metric", ""))
		if not METRICS.has(metric):
			continue
		gi += 1
		var m: Dictionary = METRICS[metric]
		goals.append({
			"id": str(gd.get("id", "g%d" % gi)),
			"label": str(gd.get("label", m["label"])),
			"metric": metric,
			"cmp": str(gd.get("cmp", m["cmp"])) if str(gd.get("cmp", m["cmp"])) in [">=", "<="] else str(m["cmp"]),
			"target": float(gd.get("target", 0.0)),
			"by_day": clampi(int(gd.get("by_day", 365)), 1, 36500),
			"priority": clampf(float(gd.get("priority", 1.0)), 0.0, 10.0),
			# "always": the target must hold every day up to by_day (water, cash);
			# "by": it must be reached by by_day.
			"mode": "always" if str(gd.get("mode", "by")) == "always" else "by",
		})
	c["goals"] = goals
	var b: Dictionary = c["budget"]
	var rb: Dictionary = r.get("budget", {}) if r.get("budget", {}) is Dictionary else {}
	for k in b.keys():
		if rb.has(k):
			b[k] = maxf(float(rb[k]), 0.0)
	var evs: Array = []
	for e in (r.get("events", []) if r.get("events", []) is Array else []):
		if not (e is Dictionary):
			continue
		var ed: Dictionary = e
		var kind := str(ed.get("kind", "note"))
		if not EVENT_KINDS.has(kind):
			continue
		evs.append({"day": clampi(int(ed.get("day", 0)), 0, 36500), "kind": kind,
			"label": str(ed.get("label", kind.capitalize())),
			"usd": maxf(float(ed.get("usd", 0.0)), 0.0), "k": clampi(int(ed.get("k", 0)), 0, 50)})
	evs.sort_custom(func(a: Dictionary, bb: Dictionary) -> bool: return int(a["day"]) < int(bb["day"]))
	c["events"] = evs
	c["crews"] = clampi(int(r.get("crews", 2)), 1, 8)
	return c


## Does `value` satisfy the goal's target?
static func satisfies(goal: Dictionary, value: float) -> bool:
	if not is_finite(value):
		return false
	if str(goal.get("cmp", ">=")) == "<=":
		return value <= float(goal["target"]) + 1e-9
	return value >= float(goal["target"]) - 1e-9


## The goal now. `history` = [[day, value], ...] (one a day, oldest first) of
## the goal's metric. -> {value, met, met_day, failed, forecast, on_track, state,
## words}. state: "met" | "on_track" | "behind" | "missed" | "failed" |
## "slipped" (a by-goal reached once, now more than SLIP_SHARE of its target
## the wrong side of it).
const SLIP_SHARE := 0.2


static func evaluate(goal: Dictionary, history: Array, today: int) -> Dictionary:
	var out := {"value": NAN, "met": false, "met_day": -1, "failed": false,
		"forecast": NAN, "on_track": false, "state": "behind", "words": ""}
	if history.is_empty():
		out["words"] = "no reading yet"
		return out
	var by := int(goal["by_day"])
	var always := str(goal.get("mode", "by")) == "always"
	var last: Array = history[history.size() - 1]
	var v := float(last[1])
	out["value"] = v
	# First day the target was reached (by-goals), or the first day it broke
	# (always-goals).
	for row in history:
		var r: Array = row
		var ok := satisfies(goal, float(r[1]))
		if always and not ok and int(r[0]) <= by:
			out["failed"] = true
			break
		if not always and ok and int(out["met_day"]) < 0 and int(r[0]) <= by:
			out["met_day"] = int(r[0])
	if always:
		out["met"] = not bool(out["failed"]) and today >= by
		out["state"] = "failed" if out["failed"] else ("met" if out["met"] else "on_track")
		out["on_track"] = not bool(out["failed"])
		out["forecast"] = v
	else:
		out["met"] = int(out["met_day"]) >= 0
		var fc := forecast(history, by)
		out["forecast"] = fc
		out["on_track"] = satisfies(goal, fc)
		var slack := SLIP_SHARE * maxf(absf(float(goal["target"])), 1.0)
		var fell := (v < float(goal["target"]) - slack) if str(goal.get("cmp", ">=")) == ">=" \
			else (v > float(goal["target"]) + slack)
		if out["met"] and fell:
			# Reached once (a harvest spike in a 30-day share), fallen well
			# below since: not met. It latched met for good before, and the
			# council never built for food again.
			out["met"] = false
			out["state"] = "slipped"
		elif out["met"]:
			out["state"] = "met"
		elif today > by:
			out["state"] = "missed"
		else:
			out["state"] = "on_track" if out["on_track"] else "behind"
	out["words"] = words(goal, out, today)
	return out


## The metric carried to `day` by a least-squares line through the last
## FORECAST_WINDOW_D readings (flat with fewer than 3).
static func forecast(history: Array, day: int) -> float:
	var n := history.size()
	if n == 0:
		return NAN
	var from := maxi(n - FORECAST_WINDOW_D, 0)
	var pts := history.slice(from)
	if pts.size() < 3:
		return float((history[n - 1] as Array)[1])
	var sx := 0.0
	var sy := 0.0
	var sxx := 0.0
	var sxy := 0.0
	for p in pts:
		var x := float((p as Array)[0])
		var y := float((p as Array)[1])
		sx += x
		sy += y
		sxx += x * x
		sxy += x * y
	var k := float(pts.size())
	var den := k * sxx - sx * sx
	if absf(den) < 1e-9:
		return sy / k
	var slope := (k * sxy - sx * sy) / den
	var icpt := (sy - slope * sx) / k
	return icpt + slope * float(day)


## How far a goal is behind, 0 (fine) .. 1 (far behind and soon due): what the
## council uses to pick which goal gets the next project.
static func urgency(goal: Dictionary, ev: Dictionary, today: int) -> float:
	# A broken "always" goal cannot be mended (what happened, happened).
	if bool(ev.get("met", false)) or str(ev.get("state", "")) == "failed":
		return 0.0
	# A goal MISSED (its day passed) still pulls: the camp keeps working toward
	# it, by how far it is from it, with no deadline pressure. At 0 the council
	# stopped ordering anything for it, so a camp that missed "half our food by
	# day 365" never built another greenhouse.
	var late := str(ev.get("state", "")) in ["missed", "slipped"]
	var target := float(goal["target"])
	var v := float(ev.get("value", NAN))
	var fc := float(ev.get("forecast", NAN))
	var gap := 0.0
	var scale := maxf(absf(target), 1.0)
	if str(goal.get("cmp", ">=")) == ">=":
		gap = (target - (fc if is_finite(fc) else v)) / scale
	else:
		gap = ((fc if is_finite(fc) else v) - target) / scale
	if not is_finite(gap) or gap <= 0.0:
		# On track: a little pull still, so the camp works ahead.
		gap = 0.05 if str(goal.get("mode", "by")) == "by" else 0.0
	var days_left := maxf(float(int(goal["by_day"]) - today), 1.0)
	var time_pull := 1.0 if late else clampf(60.0 / days_left, 0.2, 3.0)
	if late and gap <= 0.05:
		return 0.0
	return clampf(gap, 0.0, 1.0) * time_pull * float(goal.get("priority", 1.0))


static func fmt(metric: String, v: float) -> String:
	if not is_finite(v):
		return "—"
	var unit := str((METRICS.get(metric, {}) as Dictionary).get("unit", ""))
	match unit:
		"%":
			return "%d %%" % roundi(v)
		"$":
			return "$%s" % UiText.thousands(roundi(v))
		"m³":
			return "%.1f m³" % v
		_:
			return "%d" % roundi(v)


static func words(goal: Dictionary, ev: Dictionary, today: int) -> String:
	var metric := str(goal["metric"])
	var now := fmt(metric, float(ev.get("value", NAN)))
	var tgt := fmt(metric, float(goal["target"]))
	match str(ev.get("state", "")):
		"met":
			if str(goal.get("mode", "by")) == "always":
				return "held all the way (%s)" % now
			return "reached on day %d (now %s)" % [int(ev["met_day"]), now]
		"failed":
			return "broken (now %s, target %s)" % [now, tgt]
		"missed":
			return "missed: %s against %s by day %d" % [now, tgt, int(goal["by_day"])]
		"slipped":
			return "slipped: reached on day %d, now %s against %s" % [int(ev["met_day"]), now, tgt]
		"on_track":
			if str(goal.get("mode", "by")) == "always":
				return "holding (%s)" % now
			return "on track: %s now, about %s by day %d" % [now, fmt(metric, float(ev["forecast"])), int(goal["by_day"])]
		_:
			return "behind: %s now, about %s by day %d against %s" % [now,
				fmt(metric, float(ev.get("forecast", NAN))), int(goal["by_day"]), tgt]
