class_name ArrivalOutcome
extends RefCounted

## How a first arrival is going, and what to say when it fails (F-041 P6),
## pure. FirstArrivalRuntime reads the world into a context dict once a
## second; this decides the phase and the words.
##
## Phases:
##   ok       nothing wrong
##   warning  the crew is talking about leaving (collapse risk at
##            COLLAPSE_RISK or more, or people have started to leave)
##   leaving  nobody is left on the roster; some are still walking to the
##            vehicles or the convoy has not gone yet
##   gone     everyone is aboard and no vehicle is left at the camp
##
## Context keys: people (on the roster), people_start, collapse_risk,
## walking (leavers not yet aboard), aboard, vehicles_here (vehicles still
## parked at the camp), cause (the need that drove most of them out),
## channels (ClosureMetrics), stocks {kind: qty in the crew's stores}.

const COLLAPSE_RISK := 0.5

## Words for what drove them out, by need (NpcAgent.CRITICAL_NEEDS + the rest).
const CAUSE_TEXT := {
	"thirst": "They ran out of drinking water.",
	"hunger": "They ran out of food.",
	"sleep": "They had nowhere to sleep.",
	"bladder": "There was no toilet they could use.",
	"hygiene": "They could not wash.",
	"enrichment": "There was nothing to do and nobody to do it with.",
	"left": "They gave up on the place.",
}

## A supply kind in words.
const KIND_WORD := {"water": "water", "food": "food", "biomass": "firewood"}

## The needs strip's channel for each cause.
const CAUSE_CHANNEL := {
	"thirst": "water", "hunger": "food", "bladder": "waste", "hygiene": "water",
}


static func phase(ctx: Dictionary) -> String:
	var people := int(ctx.get("people", 0))
	var start := int(ctx.get("people_start", 0))
	if start <= 0:
		return "ok"
	if people <= 0:
		if int(ctx.get("walking", 0)) > 0 or int(ctx.get("vehicles_here", 0)) > 0:
			return "leaving"
		return "gone"
	if float(ctx.get("collapse_risk", 0.0)) >= COLLAPSE_RISK or people < start:
		return "warning"
	return "ok"


## The sentence for a cause ("" → the generic one).
static func cause_text(cause: String) -> String:
	return str(CAUSE_TEXT.get(cause, CAUSE_TEXT["left"]))


## Which needs-strip channel to raise for this context: the cause's channel,
## else the tightest store (ArrivalGoals.nudge_for), else "".
static func alarm_channel(ctx: Dictionary) -> String:
	var cause := str(ctx.get("cause", ""))
	if CAUSE_CHANNEL.has(cause):
		return str(CAUSE_CHANNEL[cause])
	var nudge := ArrivalGoals.nudge_for(ctx.get("channels", {}))
	return str(nudge.get("kind", ""))


## The warning line: who is going and why, in words.
static func warning_text(ctx: Dictionary) -> String:
	var people := int(ctx.get("people", 0))
	var start := int(ctx.get("people_start", 0))
	var cause := str(ctx.get("cause", ""))
	var head := I18n.t("The crew is talking about leaving.")
	if start > 0 and people < start:
		head = I18n.f("{n} of {start} have left.", {"n": start - people, "start": start})
	if cause.is_empty():
		var nudge := ArrivalGoals.nudge_for(ctx.get("channels", {}))
		return head + (" " + str(nudge.get("text", "")) if not nudge.is_empty() else "")
	return head + " " + I18n.t(cause_text(cause))


## What a restock brings for `people` for a week, less what the stores hold:
## {kind: {qty, unit}} for each supply kind short of the week's amount.
static func restock(people: int, stocks: Dictionary) -> Dictionary:
	var want := CampProvisioning.supply(maxi(people, 1), "week")
	var out := {}
	for k in CampProvisioning.SUPPLY_KINDS:
		var w := want[k] as Dictionary
		var short := snappedf(maxf(float(w["stock"]) - float(stocks.get(k, 0.0)), 0.0), 0.5)
		if short > 0.0:
			out[k] = {"qty": short, "unit": str(w["unit"])}
	return out


## The restock as one line ("4,375 L water · 131 kg food").
static func restock_text(r: Dictionary) -> String:
	var parts: PackedStringArray = []
	for k in CampProvisioning.SUPPLY_KINDS:
		if not r.has(k):
			continue
		var e := r[k] as Dictionary
		parts.append("%s %s %s" % [UiText.thousands(roundi(float(e["qty"]))), str(e["unit"]),
			I18n.t(str(KIND_WORD.get(k, k)))])
	return I18n.t("The stores are full for a week.") if parts.is_empty() else " · ".join(parts)
