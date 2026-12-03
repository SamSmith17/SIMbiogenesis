class_name GiftSimRun
extends RefCounted

## A gift station inside a simkit run (F-041 P12). OFF unless the design has a
## `gifts` block, so existing simkit results do not move. It is
## GiftLoopModel's rules stepped over the kernel's own clock and tanks:
## the station draws energy (added to the AC demand), water and food (booked
## to the design's tanks) and, subject to the caps, adds people.
##
## The design block (every key optional):
##   {"site": "berlin" | "walton", "servers": 1, "p_stop": 0.06, "soup_share": 0.25,
##    "join_base": 1.0, "open_from": 10, "open_to": 22, "beds": 20,
##    "uncapped": false, "water_tank": "<design node id>", "food_tank": "<id>",
##    "habitat": "<design node id of the people>"}
## Only `habitat` is needed for joins; the tanks only for water / food draw.
## Pure over what is handed in: no autoloads, no RNG (expected values with a
## fractional accumulator, like the model).

var cfg: Dictionary = {}
var site_d: Dictionary = {}
var cost: Dictionary = {}
var water_tank := ""
var food_tank := ""
var habitat := ""
var _acc := 0.0
var _day := -1
var _joins_today := 0
var _hist: Array = []
var _day_gifts := 0.0

var total := {"gifts": 0.0, "joins": 0, "kwh": 0.0, "water_l": 0.0, "food_kg": 0.0,
	"open_h": 0.0, "peakers_h": 0.0, "refused_h": 0.0}
var by_day: Array = []


static func from_data(block: Variant, ids: Dictionary = {}) -> GiftSimRun:
	if not (block is Dictionary) or (block as Dictionary).is_empty():
		return null
	var g := GiftSimRun.new()
	var d := GiftLoopModel.defaults()
	for k in (block as Dictionary):
		d[k] = (block as Dictionary)[k]
	g.cfg = d
	g.site_d = GiftLoopModel.site(str(d.get("site", "berlin")))
	g.cost = GiftLoopModel.mean_gift_cost(float(d["soup_share"]))
	g.water_tank = str(ids.get(str(d.get("water_tank", "")), d.get("water_tank", "")))
	g.food_tank = str(ids.get(str(d.get("food_tank", "")), d.get("food_tank", "")))
	g.habitat = str(ids.get(str(d.get("habitat", "")), d.get("habitat", "")))
	return g


## One step. ctx: {t0, dt (h), month (1..12), hour (0..24), soc_frac (0..1),
## bank_kwh, crew, days_remaining, morale, brownout, water_l (stock, -1 =
## unknown)}. Returns {gifts, kwh, water_l, food_kg, joins}.
func step(ctx: Dictionary) -> Dictionary:
	var dt := float(ctx["dt"])
	var hour := float(ctx["hour"])
	var crew := int(ctx["crew"])
	var out := {"gifts": 0.0, "kwh": 0.0, "water_l": 0.0, "food_kg": 0.0, "joins": 0}
	var day := int(floor(float(ctx["t0"]) / 24.0))
	if day != _day:
		_close_day()
		_day = day
		_joins_today = 0
		_day_gifts = 0.0
	var open := hour >= float(cfg["open_from"]) and hour < float(cfg["open_to"]) \
		and float(ctx["soc_frac"]) > GiftLoopModel.BANK_RESERVE + GiftLoopModel.BANK_FLOOR
	var wl := float(ctx.get("water_l", -1.0))
	if wl >= 0.0 and wl <= 0.0:
		open = false
	if not open:
		return out
	var month := int(ctx["month"])
	var stop := GiftLoopModel.stop_prob(month, float(cfg["p_stop"]))
	var mu := float(cfg["servers"]) * GiftLoopModel.MU_PER_SERVER_H
	var gifts_h := minf(GiftLoopModel.passing_per_h(site_d, hour) * stop, mu)
	var g := gifts_h * dt
	if g <= 0.0:
		return out
	out["gifts"] = g
	out["kwh"] = g * float(cost["kwh"])
	out["water_l"] = g * float(cost["water_l"])
	out["food_kg"] = g * float(cost["food_kg"])
	_day_gifts += g
	total["gifts"] += g
	total["kwh"] += float(out["kwh"])
	total["water_l"] += float(out["water_l"])
	total["food_kg"] += float(out["food_kg"])
	total["open_h"] += dt
	# Recruitment (the model's rule, expected value).
	var share := GiftLoopModel.EVENING_SHARE if hour >= GiftLoopModel.EVENING_FROM_H \
		else GiftLoopModel.BLOCK_SHARE
	var at_block := float(crew) * share
	var morale := float(ctx["morale"])
	var peakers := GiftLoopModel.expected_peakers(at_block, 0.0, morale, float(cfg.get("boost", 1.0)))
	total["peakers_h"] += peakers * dt
	var beds := int(cfg["beds"])
	var unc := bool(cfg["uncapped"])
	var wk := _joins_today + _prior_week()
	if unc or GiftLoopModel.caps_allow(crew, beds, float(ctx["days_remaining"]), _joins_today, morale, wk):
		_acc += g * GiftLoopModel.join_chance(peakers, float(cfg["join_base"]))
		if _acc >= 1.0:
			_acc -= 1.0
			_joins_today += 1
			total["joins"] = int(total["joins"]) + 1
			out["joins"] = 1
	else:
		_acc = 0.0
		total["refused_h"] += dt
	return out


func _prior_week() -> int:
	var n := 0
	for i in range(maxi(_hist.size() - 6, 0), _hist.size()):
		n += int((_hist[i] as Dictionary).get("joins", 0))
	return n


func _close_day() -> void:
	if _day < 0:
		return
	var j := _joins_today
	_hist.append({"day": _day, "gifts": _day_gifts, "joins": j})


## Rows for the compact report: [what, value].
func summary(days: float) -> Dictionary:
	_close_day()
	_day = -1
	_day_gifts = 0.0
	_joins_today = 0
	var dd := maxf(days, 1.0)
	return {"gifts": snappedf(float(total["gifts"]), 0.1),
		"gifts_per_day": snappedf(float(total["gifts"]) / dd, 0.1),
		"joins": int(total["joins"]),
		"joins_per_week": snappedf(float(total["joins"]) * 7.0 / dd, 0.01),
		"kwh": snappedf(float(total["kwh"]), 0.1), "water_l": snappedf(float(total["water_l"]), 0.1),
		"food_kg": snappedf(float(total["food_kg"]), 0.01),
		"open_h": snappedf(float(total["open_h"]), 0.1),
		"joins_refused_by_caps_h": snappedf(float(total["refused_h"]), 0.1)}
