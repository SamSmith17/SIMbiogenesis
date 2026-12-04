class_name GiftStation
extends RefCounted

## The gift station's rules (F-041 P13). Pure: no autoloads, no scene, nothing
## saved here. The same constants as GiftLoopModel (P12), so the in-game
## counts can be held against the model.
##
## A station is OPEN while somebody serves it and its stocks and power allow
## it. Open intervals are RECORDED FORWARD ({open: [[from_h, to_h]], until})
## on the station's prop record (`gift_open`, `gift_open_until`) and READ BACK
## on replay: the stream decides who stops from that record, so a scrub back
## and forth gives the same walkers the same stops.
##
## A walker passing within R_M of the station while it is open stops when a
## hash of its id is under the stop chance (the model's p_stop for the month,
## capped by what the servers can hand out: mu / the passing flux, the "queue
## full" rule), stands for 60-120 s, is handed tea or soup, and may then be
## judged for recruitment (RecruitRule).

const R_M := 8.0
const DWELL_MIN_S := 60.0
const DWELL_SPAN_S := 60.0
const MAX_DWELL_S := DWELL_MIN_S + DWELL_SPAN_S
## A recorded step longer than this is a jump (a scrub / catch-up), not a stretch
## of service: nothing is marked open across it.
const MAX_STEP_H := 0.5
## Open records older than this (hours before now) are pruned.
const RETAIN_H := 96.0
const PROP_KEY := "gift_open"
const PROP_UNTIL_KEY := "gift_open_until"

static var _clk: CelestialClock = null


## The calendar month (1..12) at an absolute hour.
static func month_at(abs_h: float) -> int:
	if _clk == null:
		_clk = CelestialClock.new()
	return int((_clk.abs_hours_to_date(abs_h) as Dictionary).get("month", 6))


## The chance that a walker who passes the station stops. `passing_per_h` is
## the walkers an hour who come within reach (the cap is mu / that).
static func stop_chance(month: int, p_stop_base: float, servers: float, passing_per_h: float) -> float:
	var p := GiftLoopModel.stop_prob(month, p_stop_base)
	var mu := maxf(servers, 0.0) * GiftLoopModel.MU_PER_SERVER_H
	if passing_per_h * p > mu and passing_per_h > 0.0:
		p = mu / passing_per_h
	return clampf(p, 0.0, 1.0)


static func decides_stop(pb_id: String, chance: float) -> bool:
	return NpcHash.unit01(pb_id, "gift") < chance


static func dwell_s(pb_id: String) -> float:
	return DWELL_MIN_S + DWELL_SPAN_S * NpcHash.unit01(pb_id, "dwell")


## "tea" or "soup".
static func kind_of(pb_id: String, soup_share: float = GiftLoopModel.SOUP_SHARE) -> String:
	return "soup" if NpcHash.unit01(pb_id, "soup") < soup_share else "tea"


## May the station serve right now?
static func should_open(staffed: int, water_l: float, soc_frac: float, hour: float,
		open_from: float = GiftLoopModel.OPEN_FROM_H, open_to: float = GiftLoopModel.OPEN_TO_H) -> bool:
	if staffed < 1 or water_l <= 0.0:
		return false
	if soc_frac >= 0.0 and soc_frac <= GiftLoopModel.BANK_RESERVE + GiftLoopModel.BANK_FLOOR:
		return false
	return hour >= open_from and hour < open_to


# --- the open record ---------------------------------------------------------

static func is_open_at(intervals: Array, t_h: float) -> bool:
	for iv in intervals:
		var a := float((iv as Array)[0])
		var b := float((iv as Array)[1])
		if t_h >= a and t_h <= b:
			return true
	return false


## Record one forward step. `rec` = {open: Array, until: float (NAN = nothing
## recorded)}; returns the updated record (a copy). A step back (now <= until:
## a replay) changes nothing: that is what makes the record the truth on replay.
static func record_step(rec: Dictionary, now_h: float, open_now: bool) -> Dictionary:
	var out := {"open": (rec.get("open", []) as Array).duplicate(true),
		"until": float(rec.get("until", NAN))}
	var until := float(out["until"])
	if is_nan(until) or now_h - until > MAX_STEP_H:
		# The first look, or a jump: start from here, closed behind us.
		out["until"] = now_h
		return out
	if now_h <= until:
		return out
	var iv: Array = out["open"]
	if open_now:
		if not iv.is_empty() and float((iv[iv.size() - 1] as Array)[1]) >= until - 1e-9:
			(iv[iv.size() - 1] as Array)[1] = now_h
		else:
			iv.append([until, now_h])
	out["until"] = now_h
	return out


static func prune(intervals: Array, now_h: float, keep_h: float = RETAIN_H) -> Array:
	var out: Array = []
	for iv in intervals:
		if float((iv as Array)[1]) >= now_h - keep_h:
			out.append([float((iv as Array)[0]), float((iv as Array)[1])])
	return out


## Total open hours.
static func open_hours(intervals: Array) -> float:
	var s := 0.0
	for iv in intervals:
		s += maxf(float((iv as Array)[1]) - float((iv as Array)[0]), 0.0)
	return s


# --- what a gift costs -------------------------------------------------------

## Resources for `gifts` served in a step of `dt_h`: {water_l, food_kg, kwh}
## (per-gift costs from GiftLoopModel, tea and soup mixed by `soup_share`).
static func cost_of(n_tea: int, n_soup: int) -> Dictionary:
	var t := GiftLoopModel.gift_cost("tea")
	var s := GiftLoopModel.gift_cost("soup")
	return {"water_l": float(n_tea) * float(t["water_l"]) + float(n_soup) * float(s["water_l"]),
		"food_kg": float(n_tea) * float(t["food_kg"]) + float(n_soup) * float(s["food_kg"]),
		"kwh": float(n_tea) * float(t["kwh"]) + float(n_soup) * float(s["kwh"])}


## Watts the kettle draws averaged over a window in which these gifts started.
static func watts_for(n_tea: int, n_soup: int, window_h: float) -> float:
	if window_h <= 0.0:
		return 0.0
	return float(cost_of(n_tea, n_soup)["kwh"]) * 1000.0 / window_h
