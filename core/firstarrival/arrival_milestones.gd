class_name ArrivalMilestones
extends RefCounted

## When a first-arrival world takes a checkpoint (F-041 P5), pure.
##
## Timed milestones, from the world's first_arrival record:
##   dawn_1 .. dawn_7   each morning of the first week, at the ARRIVE hour + a
##                      day each (dawn_1 is the convoy still on its way: a clean
##                      start)
##   arrived            the last vehicle parks (`last_park`)
## Event milestones (no hour known ahead; the runtime takes them when they
## happen): "powered" (the power goal first ticks) and "collapse" (the crew's
## collapse risk first reaches COLLAPSE_RISK).

const DAYS := 7
const COLLAPSE_RISK := 0.5


static func milestone_hours(state: Dictionary) -> Array:
	var out: Array = []
	var dawn := float(state.get("arrive_h", NAN))
	if not is_nan(dawn):
		for k in DAYS:
			out.append({"key": "dawn_%d" % (k + 1), "kind": "dawn",
				"label": "Day %d, dawn" % (k + 1), "at_h": dawn + 24.0 * k})
	var park := float(state.get("last_park", NAN))
	if not is_nan(park):
		out.append({"key": "arrived", "kind": "arrived", "label": "Arrived", "at_h": park})
	return out


static func event_milestone(key: String, at_h: float) -> Dictionary:
	match key:
		"powered":
			return {"key": "powered", "kind": "powered", "label": "Power on", "at_h": at_h}
		"collapse":
			return {"key": "collapse", "kind": "collapse", "label": "Collapse warning", "at_h": at_h}
	return {}


# --- camp growth (F-041 P14) ------------------------------------------------------
## A camp doing well draws people: while its mean morale is at least the peak
## level (NpcPeak.ELIGIBLE_MORALE), nobody sleeps without a bed and its stores
## last GROWTH_MIN_DAYS for everyone plus the newcomers, a vehicle with a few
## new people drives in, at most once every GROWTH_EVERY_H. The opening's
## departure run in reverse. The numbers are estimates.

## Hours between growth arrivals (and from the convoy parking to the first).
const GROWTH_EVERY_H := 72.0
const GROWTH_FIRST_AFTER_H := 24.0
## Growth arrivals in all, and people at most on the site with them.
const GROWTH_MAX := 4
const GROWTH_ROSTER_CAP := 30
## The newcomers' stores must last this many days for everyone.
const GROWTH_MIN_DAYS := 3.0
## When a vehicle is due, it sets off this long after (sim hours): the drive in
## starts off screen, a few blocks away.
const GROWTH_LEAD_H := 2.0 / 60.0


## Is a growth arrival due now? state: the world's first_arrival record
## (state, last_park, growth [{at_h, vehicle_id, k}]). ctx: {now_h, morale,
## roster, free_beds, days_remaining (for roster + k), phase, k (the people the
## vehicle brings)}. Returns {due, k, reason} (reason "" when due).
static func growth_due(state: Dictionary, ctx: Dictionary) -> Dictionary:
	var k := maxi(int(ctx.get("k", 2)), 1)
	var no := func(why: String) -> Dictionary: return {"due": false, "k": k, "reason": why}
	var st := str(state.get("state", ""))
	if not (st in ["running", "done"]):
		return no.call("no opening running")
	var now := float(ctx.get("now_h", NAN))
	var park := float(state.get("last_park", NAN))
	if is_nan(now) or is_nan(park) or now < park + GROWTH_FIRST_AFTER_H:
		return no.call("the crew has only just arrived")
	if str(ctx.get("phase", "ok")) != "ok":
		return no.call("the crew is talking of leaving")
	var growth: Array = state.get("growth", []) if state.get("growth") is Array else []
	if growth.size() >= GROWTH_MAX:
		return no.call("enough have come")
	var last := -INF
	for g in growth:
		last = maxf(last, float((g as Dictionary).get("at_h", -INF)))
	if now < last + GROWTH_EVERY_H:
		return no.call("someone came lately")
	if int(ctx.get("roster", 0)) + k > GROWTH_ROSTER_CAP:
		return no.call("the camp is full")
	if int(ctx.get("free_beds", 0)) < 0:
		return no.call("people sleep without a bed")
	if float(ctx.get("days_remaining", 0.0)) < GROWTH_MIN_DAYS:
		return no.call("stores under %d days" % int(GROWTH_MIN_DAYS))
	if float(ctx.get("morale", 0.0)) < NpcPeak.ELIGIBLE_MORALE:
		return no.call("morale too low")
	return {"due": true, "k": k, "reason": ""}


## The growth arrivals whose vehicle is here by `now` and whose people have
## not been added yet (entries carry `park_h`; `added` once they are in).
static func growth_to_add(state: Dictionary, now: float) -> Array:
	var out: Array = []
	var growth: Array = state.get("growth", []) if state.get("growth") is Array else []
	for i in growth.size():
		var g: Dictionary = growth[i]
		if bool(g.get("added", false)):
			continue
		if now >= float(g.get("park_h", INF)):
			out.append(i)
	return out
