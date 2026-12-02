class_name ArrivalGoals
extends RefCounted

## What the first arrival asks of the player (F-041 P4), as pure predicates
## over a context dict the runtime gathers once a second. Nothing here reads
## the scene, so the selftest feeds it fixtures.
##
## Goals, in order:
##   unload      every kit crate is out of the trucks
##   power       the StarShade stands open and the AC is on
##   week        a week has passed since the dawn start with people still here
##   greenhouse  a greenhouse stands on the site
##
## Context keys (missing = not known yet, read as false / zero):
##   now_h, started_h, arrive_h      absolute hours
##   crates, crates_stowed           kit crates and how many are still in a truck
##   frame_up                        the StarShade frame stands open (not packed)
##   frame_pct                       how far the crew has built it, 0..1 (-1 = no build)
##   ac_on                           the inverter's output is on
##   people, people_start            people here now and at the start
##   greenhouses                     placed greenhouses
##
## Ticks are kept as {goal id: abs hour it was first met} (world.json
## first_arrival.goals). A goal shows ticked only once the clock is past that
## hour, so scrubbing back before it shows it open again.

const UNLOAD := "unload"
const POWER := "power"
const WEEK := "week"
const GREENHOUSE := "greenhouse"
const ORDER := [UNLOAD, POWER, WEEK, GREENHOUSE]

const TITLES := {
	UNLOAD: "Watch them unload",
	POWER: "See your power",
	WEEK: "Keep them fed a week",
	GREENHOUSE: "Build a greenhouse",
}

const WEEK_H := 168.0
## A need nudges once its stores cover less than this many days.
const NUDGE_DAYS := 2.0
const NUDGE_KINDS := ["water", "food", "energy", "waste"]
## Small tolerance on "the clock is past the tick".
const EPS_H := 1e-4


static func title(id: String) -> String:
	return str(TITLES.get(id, id))


## Every goal's predicate: {id: bool}.
static func evaluate(ctx: Dictionary) -> Dictionary:
	return {
		UNLOAD: _unloaded(ctx),
		POWER: bool(ctx.get("frame_up", false)) and bool(ctx.get("ac_on", false)),
		WEEK: _elapsed_h(ctx) >= WEEK_H and int(ctx.get("people", 0)) > 0,
		GREENHOUSE: int(ctx.get("greenhouses", 0)) > 0,
	}


static func _unloaded(ctx: Dictionary) -> bool:
	if int(ctx.get("crates", 0)) <= 0:
		return false
	if float(ctx.get("now_h", 0.0)) < float(ctx.get("arrive_h", INF)):
		return false
	return int(ctx.get("crates_stowed", 0)) <= 0


static func _elapsed_h(ctx: Dictionary) -> float:
	var s := float(ctx.get("started_h", INF))
	if is_inf(s) or is_nan(s):
		return 0.0
	return maxf(float(ctx.get("now_h", 0.0)) - s, 0.0)


## Fold this second's predicates into the kept ticks: a goal met now and not
## yet recorded (or recorded LATER than now: the clock went back and it is met
## earlier) records now. Returns a new dict.
static func merge_done(done: Dictionary, ticks: Dictionary, now_h: float) -> Dictionary:
	var out := done.duplicate()
	for id in ORDER:
		if not bool(ticks.get(id, false)):
			continue
		if not out.has(id) or float(out[id]) > now_h + EPS_H:
			out[id] = now_h
	return out


## Ticked at this hour: recorded, and the clock is past the record.
static func is_done(done: Dictionary, id: String, now_h: float) -> bool:
	return done.has(id) and float(done[id]) <= now_h + EPS_H


static func done_count(done: Dictionary, now_h: float) -> int:
	var n := 0
	for id in ORDER:
		if is_done(done, id, now_h):
			n += 1
	return n


## One line under a goal saying where it stands, in plain words.
static func progress(id: String, ctx: Dictionary, done: bool) -> String:
	match id:
		UNLOAD:
			var n := int(ctx.get("crates", 0))
			if done:
				return "All %s out of the trucks" % UiText.count(n, "crate")
			if float(ctx.get("now_h", 0.0)) < float(ctx.get("arrive_h", INF)):
				return "The convoy is on its way"
			var out := n - int(ctx.get("crates_stowed", 0))
			return "%d of %s out" % [out, UiText.count(n, "crate")]
		POWER:
			if done:
				return "The StarShade is up and the power is on"
			if bool(ctx.get("frame_up", false)):
				return "The StarShade is up; the inverter is off"
			var pct := float(ctx.get("frame_pct", -1.0))
			if pct >= 0.0:
				return "The crew is building the StarShade: %d %%" % int(round(pct * 100.0))
			return "The crew builds the StarShade after unloading"
		WEEK:
			var people := int(ctx.get("people", 0))
			var start := int(ctx.get("people_start", people))
			if done:
				return "A week, with %s still here" % UiText.count(people, "person", "people")
			var day := mini(int(floor(_elapsed_h(ctx) / 24.0)) + 1, 7)
			if people <= 0 and _elapsed_h(ctx) > 1.0:
				return "Everyone has left"
			return "Day %d of 7 · %d of %s here" % [day, people, UiText.count(start, "person", "people")]
		GREENHOUSE:
			if done:
				return "A greenhouse stands on the site"
			return "Library → Designers → Greenhouses"
	return ""


## The worst need running short, as a nudge, or {} while every need has at
## least NUDGE_DAYS of stores. `channels` is ClosureMetrics' channels dict:
## {kind: {active, starved, autonomy_days, status}}. Returns {kind, days, text,
## level: "warn" | "critical"}.
static func nudge_for(channels: Dictionary) -> Dictionary:
	var best := {}
	var best_days := INF
	for kind in NUDGE_KINDS:
		var ch: Dictionary = channels.get(kind, {})
		if not bool(ch.get("active", false)):
			continue
		var days := 0.0 if bool(ch.get("starved", false)) else float(ch.get("autonomy_days", INF))
		if is_nan(days) or days >= NUDGE_DAYS or days >= best_days:
			continue
		best_days = days
		best = {"kind": kind, "days": days, "level": "critical" if days < 0.5 else "warn",
			"text": nudge_text(kind, days)}
	return best


static func nudge_text(kind: String, days: float) -> String:
	var left := "has run out" if days <= 0.0 else "lasts about %s" % UiText.duration(days * 24.0)
	match kind:
		"water":
			return "Water %s. Catch rain off a roof into a tank, or bring water in." % left
		"food":
			return "Food %s. Restock the stores, or start a greenhouse." % left
		"energy":
			return "The battery %s. Switch off what you can, or add panels." % (
				"is flat" if days <= 0.0 else "covers about %s" % UiText.duration(days * 24.0))
		"waste":
			return "The waste tanks %s. Empty them, or add a composting toilet." % (
				"are full" if days <= 0.0 else "fill in about %s" % UiText.duration(days * 24.0))
	return ""
