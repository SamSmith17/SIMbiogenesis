class_name RecruitRule
extends RefCounted

## Who may join the camp from the gift station (F-041 P13). Pure. The values
## are P12's CHOSEN ones (GiftLoopModel): JOIN_BASE 1.0, 1 a day, 3 a week,
## roster 40, days of stores >= 3, mean morale >= NpcPeak.ELIGIBLE_MORALE.
##
## The rule is checked once, live and forward, at the end of a walker's gift
## dwell. The roll is a hash of the walker's id, so it never changes; and a
## join is written to the JoinLog first thing, so a replay checks the log and
## never rolls again.

const JOIN_BASE := GiftLoopModel.JOIN_BASE
const JOINS_PER_DAY := GiftLoopModel.JOINS_PER_DAY
const JOINS_PER_WEEK := GiftLoopModel.JOINS_PER_WEEK
const ROSTER_CAP := GiftLoopModel.ROSTER_CAP
const MIN_DAYS_REMAINING := GiftLoopModel.MIN_DAYS_REMAINING


## The roll: success when hash(pb_id, "join") < join_base x min(peakers, 4) / 4.
static func roll(pb_id: String, peakers: int, join_base: float = JOIN_BASE) -> bool:
	if peakers < 1:
		return false
	return NpcHash.unit01(pb_id, "join") < join_base * minf(float(peakers), 4.0) / 4.0


## The caps. ctx: {free_beds, days_remaining, joins_today, joins_week, roster,
## morale}. Returns {ok, reason} (reason "" when ok).
static func caps(ctx: Dictionary) -> Dictionary:
	if int(ctx.get("free_beds", 0)) < 1:
		return {"ok": false, "reason": "no free bed"}
	if float(ctx.get("days_remaining", 0.0)) < MIN_DAYS_REMAINING:
		return {"ok": false, "reason": "stores under %d days" % int(MIN_DAYS_REMAINING)}
	if int(ctx.get("joins_today", 0)) >= JOINS_PER_DAY:
		return {"ok": false, "reason": "a join today already"}
	if int(ctx.get("joins_week", 0)) >= JOINS_PER_WEEK:
		return {"ok": false, "reason": "joins this week at the cap"}
	if int(ctx.get("roster", 0)) >= ROSTER_CAP:
		return {"ok": false, "reason": "camp at its roster cap"}
	if float(ctx.get("morale", 0.0)) < NpcPeak.ELIGIBLE_MORALE:
		return {"ok": false, "reason": "morale too low"}
	return {"ok": true, "reason": ""}


## One walker's verdict. `peakers` = crew peaking in the station's block.
## Returns {join, reason}: reason is "no peakers" / "roll" / a cap's words / "".
static func evaluate(pb_id: String, peakers: int, ctx: Dictionary, join_base: float = JOIN_BASE) -> Dictionary:
	if peakers < 1:
		return {"join": false, "reason": "no peakers"}
	var c := caps(ctx)
	if not bool(c["ok"]):
		return {"join": false, "reason": str(c["reason"])}
	if not roll(pb_id, peakers, join_base):
		return {"join": false, "reason": "roll"}
	return {"join": true, "reason": ""}
