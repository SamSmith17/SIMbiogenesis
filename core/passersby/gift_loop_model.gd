class_name GiftLoopModel
extends RefCounted

## The gift loop, offline (F-041 P12). Pure and deterministic: no RNG (expected
## values with a fractional accumulator), no autoloads, nothing saved.
##
## The loop: passers-by walk past a gift station (tea, soup), some stop and
## are served, the crew who hang round the station peak (NpcPeak), and a
## peaking crowd draws people in: a stopped walker may join the camp. A joiner
## is one more mouth and one more load, so a camp that does this well strains
## itself. This model answers "how fast, and what does it cost" for a camp that
## runs on a StarShade alone, so the in-game constants (P13) are picked from
## numbers, not guessed.
##
## EVERYTHING HERE THAT IS NOT A PHYSICS CONSTANT IS AN ESTIMATE (portions,
## stop odds, dwell, hold time, the monthly sun tables). Each is a named const
## so P13 and the simkit run share it. The rules that are the game's own are
## called, not copied: NpcPeak.rate_h / mass / ELIGIBLE_MORALE, PasserbyRates,
## CampProvisioning.

# --- gifts (the plan's 5.2 table) --------------------------------------------

## Water: specific heat of liquid water 4.186 kJ/(kg K) (CRC Handbook), 1 L =
## 1 kg. The raise is 15 C tap water to 95 C (80 K): the plan's figure.
const WATER_CP_KJ_KG_K := 4.186
const RAISE_K := 80.0
## An electric kettle's efficiency (typical 0.8-0.9; 0.8 as the plan has it).
const KETTLE_EFF := 0.8
const KJ_PER_KWH := 3600.0
## Portions (estimates). A tea or coffee 0.25 L; a bowl of soup 0.35 L and
## 0.12 kg of food (the solids; stock and water are the 0.35 L).
const TEA_L := 0.25
const SOUP_L := 0.35
const SOUP_FOOD_KG := 0.12
## Keeping the soup pot warm between bowls, kWh per bowl (estimate).
const SOUP_HOLD_KWH := 0.0043
## The share of gifts that are soup (estimate: tea is the bulk).
const SOUP_SHARE := 0.25

# --- the station (estimates) -------------------------------------------------

## Gifts one server hands out in an hour (the plan's mu / server).
const MU_PER_SERVER_H := 40.0
## The chance a walker passing within reach stops, at a mild season. Estimate.
const P_STOP_BASE := 0.06
## Per month, a multiplier on P_STOP_BASE: people want a hot drink in the cold.
const SEASON_STOP := [1.4, 1.4, 1.2, 1.0, 0.9, 0.8, 0.8, 0.8, 0.9, 1.0, 1.2, 1.4]
## Dwell 60-120 s by hash in the game; the mean is what a model needs.
const DWELL_MEAN_S := 90.0
## Open hours (clock). The station is only open while somebody serves.
const OPEN_FROM_H := 10.0
const OPEN_TO_H := 22.0
## The station will not draw the bank below this share (the crew keeps it).
const BANK_RESERVE := 0.3

# --- the camp (estimates) ----------------------------------------------------

const CREW0 := 10
const BEDS0 := 20
## Where the people who were not serving are in the station's 3x3 block of
## NpcPeak.CELL_M cells while it is open: the urn table is the camp's hearth.
const BLOCK_SHARE := 0.5
## From this hour the whole camp is at the hearth (the evening gathering): the
## share is EVENING_SHARE. Estimates; the peak mass is a cliff (mass 0 below 5
## others, 0.27 at 9), so this one number matters and is swept in the probe.
const EVENING_FROM_H := 17.0
const EVENING_SHARE := 1.0
## How long a peak lasts, hours (estimate; NpcPeak holds while 2+ others vibe).
const PEAK_HOLD_H := 0.5
## What the crew itself draws, kWh per person per day: lights (10 W each, 6 h,
## CampPowerModel.LIGHT_W_PER_PERSON) plus phones, a laptop and a fridge share.
const CREW_KWH_PER_DAY := 0.4

## --- the sun (a StarShade only) ---
## Mean daily global horizontal irradiation, kWh/m2/day, by month (Jan..Dec).
## Berlin (52.5 N): the PVGIS-style long-term means (about 1000 kWh/m2/yr).
## Walton, 48.4 N, a marine west-coast climate: summer-dry, winter-gloomy
## (about 1130 kWh/m2/yr). Both are typical-year tables written from memory of
## the public PVGIS / NREL means, NOT a fetch: stated assumptions.
const GHI_BERLIN := [0.6, 1.2, 2.3, 3.7, 4.9, 5.2, 5.0, 4.3, 3.0, 1.7, 0.8, 0.5]
const GHI_WALTON := [0.8, 1.5, 2.8, 4.1, 5.3, 5.8, 6.4, 5.3, 3.8, 2.1, 1.0, 0.6]
## The StarShade (the Constellation, ~60 flexible panels at ~100 W). Check
## against FirstArrivalKit.frame_panels() in game.
const KWP := 6.0
## Flexible panels laid in a frame (a mixed tilt, no tracking, wiring, mppt,
## temperature): array watts out per watt of irradiance in, an estimate.
const PERFORMANCE_RATIO := 0.7
## Four 2.56 kWh modules.
const BANK_KWH := 10.24
const BANK_FLOOR := 0.10
const CHARGE_EFF := 0.95

# --- sites ------------------------------------------------------------------

## Each site is the walk entries a stand sees (PasserbyRates classes and
## lengths), the share of a walker stream whose path passes within 8 m of the
## stand, the flux scale (PasserbyRates.mode_scale), and the latitude.
const SITES := {
	"berlin": {"entries": [["pedestrian", 100.0], ["pedestrian", 100.0], ["pedestrian", 100.0],
		["pedestrian", 100.0]], "pass_share": 0.25, "scale": 1.0, "lat": 52.5, "ghi": "berlin"},
	"walton": {"entries": [["residential", 150.0], ["track", 300.0]], "pass_share": 0.25,
		"scale": 0.25, "lat": 48.4, "ghi": "walton"},
}

# --- recruitment (the plan's 5.3; the chosen values are in plans/FIRST_ARRIVAL_PLAN.md) ---

const JOIN_BASE := 1.0
const JOINS_PER_DAY := 1
## A rolling 7-day cap. NEW in P12 (the plan had only the daily cap): the peak
## mass is a cliff, so once a crew is past ~14 a daily cap of 2 still lets 10 in
## a week. Three a week is what keeps a well-run camp's growth at 1-3/week.
const JOINS_PER_WEEK := 3
const ROSTER_CAP := 40
const MIN_DAYS_REMAINING := 3.0
## Whether passers-by stopped at the stand count as vibing bodies in the
## peak mass. The measured answer is in the plan (P12 result).
const MASS_RULE_DEFAULT := false


# ---------------------------------------------------------------------------

## Per-gift resources. kind "tea" | "soup" -> {water_l, kwh, food_kg}.
static func gift_cost(kind: String) -> Dictionary:
	var heat_per_l := WATER_CP_KJ_KG_K * RAISE_K / KJ_PER_KWH / KETTLE_EFF
	if kind == "soup":
		return {"water_l": SOUP_L, "kwh": SOUP_L * heat_per_l + SOUP_HOLD_KWH, "food_kg": SOUP_FOOD_KG}
	return {"water_l": TEA_L, "kwh": TEA_L * heat_per_l, "food_kg": 0.0}


## The mean cost of a gift at a soup share.
static func mean_gift_cost(soup_share: float) -> Dictionary:
	var s := clampf(soup_share, 0.0, 1.0)
	var t := gift_cost("tea")
	var o := gift_cost("soup")
	var out := {}
	for k in t:
		out[k] = float(t[k]) * (1.0 - s) + float(o[k]) * s
	return out


static func stop_prob(month: int, p_stop_base: float = P_STOP_BASE) -> float:
	return clampf(p_stop_base * float(SEASON_STOP[clampi(month, 1, 12) - 1]), 0.0, 1.0)


## Walkers an hour passing within reach of the stand, at a clock hour.
static func passing_per_h(site: Dictionary, hour: float) -> float:
	var total := 0.0
	for e in (site.get("entries", []) as Array):
		total += PasserbyRates.entry_peak_per_h(str(e[0]), float(e[1]))
	return total * PasserbyRates.day_curve(hour) * float(site.get("scale", 1.0)) \
		* float(site.get("pass_share", 0.25))


## The peak flux (day curve at 1) a site presents.
static func site_peak_per_h(site: Dictionary) -> float:
	return passing_per_h(site, 12.0)


static func site(id: String) -> Dictionary:
	return (SITES.get(id, SITES["berlin"]) as Dictionary).duplicate(true)


## The StarShade's mean daily energy, kWh, in a month at a site.
static func solar_kwh_day(site_d: Dictionary, month: int, kwp: float = KWP) -> float:
	var table: Array = GHI_WALTON if str(site_d.get("ghi", "berlin")) == "walton" else GHI_BERLIN
	return float(table[clampi(month, 1, 12) - 1]) * kwp * PERFORMANCE_RATIO


## Hour-of-day weights of the day's solar energy (sum 1): a sine bell between
## sunrise and sunset (day length from the latitude and the month's mid-day
## declination, Cooper 1969).
static func solar_shape(lat_deg: float, month: int) -> PackedFloat32Array:
	var mid_doy := 15.0 + 30.4 * float(clampi(month, 1, 12) - 1)
	var dec := deg_to_rad(23.45) * sin(TAU * (284.0 + mid_doy) / 365.0)
	var x := clampf(-tan(deg_to_rad(lat_deg)) * tan(dec), -1.0, 1.0)
	var day_len := 24.0 / PI * acos(x)
	var out := PackedFloat32Array()
	out.resize(24)
	var sum := 0.0
	for h in 24:
		var mid := float(h) + 0.5
		var u := (mid - 12.0 + day_len * 0.5) / maxf(day_len, 0.1)
		var w := maxf(sin(PI * u), 0.0) if u > 0.0 and u < 1.0 else 0.0
		out[h] = w
		sum += w
	if sum > 0.0:
		for h in 24:
			out[h] = out[h] / sum
	return out


## The real NpcPeak onset rate (per person per hour), interpolated over its
## integer arguments so a fractional expected crowd gives a smooth answer.
static func peak_rate_h(others: float, peakers: float, boost: float = 1.0, contagion: float = 1.0) -> float:
	var o0 := maxi(int(floor(others)), 0)
	var p0 := maxi(int(floor(peakers)), 0)
	var fo := clampf(others - float(o0), 0.0, 1.0) if others > 0.0 else 0.0
	var fp := clampf(peakers - float(p0), 0.0, 1.0) if peakers > 0.0 else 0.0
	var r00 := NpcPeak.rate_h(o0, p0, boost, contagion)
	var r10 := NpcPeak.rate_h(o0 + 1, p0, boost, contagion)
	var r01 := NpcPeak.rate_h(o0, p0 + 1, boost, contagion)
	var r11 := NpcPeak.rate_h(o0 + 1, p0 + 1, boost, contagion)
	return lerpf(lerpf(r00, r10, fo), lerpf(r01, r11, fo), fp)


## Expected crew peaking at the stand: the steady state of onset rate r per
## person per hour against a hold of PEAK_HOLD_H, with the crowd's own
## contagion fed back (a fixed point, a handful of passes).
static func expected_peakers(at_block: float, stopped: float, morale: float, boost: float = 1.0) -> float:
	if at_block < 1.0 or morale < NpcPeak.ELIGIBLE_MORALE:
		return 0.0
	var others := maxf(at_block - 1.0, 0.0) + stopped
	var peakers := 0.0
	for i in 8:
		var r := peak_rate_h(others, peakers, boost)
		var f := r * PEAK_HOLD_H / (1.0 + r * PEAK_HOLD_H)
		peakers = f * at_block
	return peakers


## The chance one served walker joins, given the crew peakers in the block:
## the plan's roll (JOIN_BASE x min(peakers, 4) / 4), gated on there being
## at least one (the expected count read as a Poisson mean).
static func join_chance(peakers: float, join_base: float) -> float:
	if peakers <= 0.0:
		return 0.0
	return (1.0 - exp(-peakers)) * join_base * minf(peakers, 4.0) / 4.0


## The camp's mean morale from its state (estimates).
static func morale_of(days_remaining: float, brownout: bool, crew: int, beds: int) -> float:
	var m := 0.82
	if days_remaining < MIN_DAYS_REMAINING:
		m -= 0.25
	if brownout:
		m -= 0.2
	m -= 0.03 * float(maxi(crew - beds, 0))
	return clampf(m, 0.0, 1.0)


## May a join happen now (the plan's caps)?
static func caps_allow(crew: int, beds: int, days_remaining: float, joins_today: int, morale: float,
		joins_week: int = 0) -> bool:
	return beds - crew >= 1 and days_remaining >= MIN_DAYS_REMAINING \
		and joins_today < JOINS_PER_DAY and joins_week < JOINS_PER_WEEK and crew < ROSTER_CAP and morale >= NpcPeak.ELIGIBLE_MORALE


## Joins in the six days before day `d` (the rolling week, today counted by
## the caller).
static func joins_prior_week(hist: Array, d: int) -> int:
	var n := 0
	for i in range(maxi(d - 6, 0), d):
		n += int(hist[i])
	return n


static func defaults() -> Dictionary:
	return {"site": "berlin", "month": 6, "days": 28, "gifts_on": true,
		"join_base": JOIN_BASE, "mass_rule": MASS_RULE_DEFAULT, "servers": 1,
		"p_stop": P_STOP_BASE, "soup_share": SOUP_SHARE, "crew": CREW0, "beds": BEDS0,
		"kwp": KWP, "boost": 1.0, "block_share": BLOCK_SHARE, "evening_share": EVENING_SHARE, "follow_crew": true, "dwell_s": DWELL_MEAN_S, "bank_kwh": BANK_KWH, "uncapped": false, "supply_people": CREW0,
		"open_from": OPEN_FROM_H, "open_to": OPEN_TO_H, "traffic_scale": 1.0}


## Run the model. Returns {rows: [per day], summary}.
## A row: {day, gifts, joins, crew, kwh_gift, l_gift, kg_gift, soc_pct, water_l, food_kg,
##   brownout_h, morale, open_h, peakers}. summary: gifts_per_day, joins_per_week, crew_end,
##   kwh/l/kg per day (gift use), collapse_day (-1 = none), brownout_days.
static func simulate(params: Dictionary) -> Dictionary:
	var p := defaults()
	for k in params:
		p[k] = params[k]
	var site_d := site(str(p["site"]))
	# A stand with more or less foot traffic than the site's own (a check
	# comparing a real stand's walkers against the model).
	site_d["scale"] = float(site_d.get("scale", 1.0)) * maxf(float(p["traffic_scale"]), 0.0)
	var month := int(p["month"])
	var days := int(p["days"])
	var crew := int(p["crew"])
	var beds := int(p["beds"])
	var uncapped := bool(p["uncapped"])
	var cost := mean_gift_cost(float(p["soup_share"]))
	var stop := stop_prob(month, float(p["p_stop"]))
	var mu := float(p["servers"]) * MU_PER_SERVER_H
	var shape := solar_shape(float(site_d["lat"]), month)
	var solar_day := solar_kwh_day(site_d, month, float(p["kwp"]))
	var bank := float(p["bank_kwh"])
	var soc := bank * 0.8
	var floor_kwh := bank * BANK_FLOOR
	# One week of supplies for the arrival crew, topped up each morning by the
	# same crew's daily need (a "well-run" camp: supply sized once, never grown).
	var cap := CampProvisioning.supply(int(p["supply_people"]), "week")
	var cap_water := float(cap["water"]["capacity"])
	var cap_food := float(cap["food"]["capacity"])
	var water := cap_water
	var food := cap_food
	var resupply := CampProvisioning.rates_per_day(int(p["supply_people"]))
	var rows: Array = []
	var acc := 0.0
	var gifts_tot := 0.0
	var joins_tot := 0
	var joins_w1 := 0
	var kwh_g := 0.0
	var l_g := 0.0
	var kg_g := 0.0
	var collapse := -1
	var brown_days := 0
	var brown_run := 0
	var gifts_prev := 0.0
	var hist: Array = []
	for d in days:
		var gifts_d := 0.0
		var joins_d := 0
		var brown_h := 0
		var open_h := 0
		var peak_sum := 0.0
		var morale := 1.0
		# A well-run camp orders for the people it has; an unchecked one keeps
		# the supply run it was sized for at the start.
		var sup := CampProvisioning.rates_per_day(crew) if bool(p["follow_crew"]) else resupply.duplicate()
		if bool(p["follow_crew"]):
			# ...and for yesterday's gifts too.
			sup["water"] = float(sup["water"]) + gifts_prev * float(cost["water_l"])
			sup["food"] = float(sup["food"]) + gifts_prev * float(cost["food_kg"])
		water = minf(water + float(sup["water"]), cap_water * float(crew) / float(p["supply_people"]) if bool(p["follow_crew"]) else cap_water)
		food = minf(food + float(sup["food"]), cap_food * float(crew) / float(p["supply_people"]) if bool(p["follow_crew"]) else cap_food)
		for h in 24:
			var hr := float(h) + 0.5
			var rate := CampProvisioning.rates_per_hour(crew)
			var dr := CampProvisioning.days_remaining({"water": water, "food": food}, crew)
			var brownout_now := soc <= floor_kwh + 1e-6 and brown_h > 0
			morale = morale_of(dr, brownout_now, crew, beds)
			var gifts_h := 0.0
			var gifts_open := bool(p["gifts_on"]) and hr >= float(p["open_from"]) and hr < float(p["open_to"]) \
				and water > 0.0 and soc > bank * BANK_RESERVE + floor_kwh
			if gifts_open:
				var demand := passing_per_h(site_d, hr) * stop
				gifts_h = minf(demand, mu)
				# What the bank above the reserve can heat.
				var room := (soc - bank * BANK_RESERVE) * CHARGE_EFF / maxf(float(cost["kwh"]), 1e-9)
				gifts_h = minf(gifts_h, maxf(room, 0.0))
				gifts_h = minf(gifts_h, water / maxf(float(cost["water_l"]), 1e-9))
			if gifts_h > 0.0:
				open_h += 1
				var share := float(p["evening_share"]) if hr >= EVENING_FROM_H else float(p["block_share"])
				var at_block := float(crew) * share
				var stopped := gifts_h * float(p["dwell_s"]) / 3600.0 if bool(p["mass_rule"]) else 0.0
				var peakers := expected_peakers(at_block, stopped, morale, float(p["boost"]))
				peak_sum += peakers
				# A join is rolled once per served walker. A refused roll (a cap)
				# is lost: the game does not bank it.
				if uncapped or caps_allow(crew, beds, dr, joins_d, morale, joins_d + joins_prior_week(hist, d)):
					acc += gifts_h * join_chance(peakers, float(p["join_base"]))
					while acc >= 1.0 and (uncapped or caps_allow(crew, beds, dr, joins_d, morale, joins_d + joins_prior_week(hist, d))):
						crew += 1
						joins_d += 1
						acc -= 1.0
				else:
					acc = 0.0
			# --- stocks over the hour
			var gift_kwh := gifts_h * float(cost["kwh"])
			var load := float(crew) * CREW_KWH_PER_DAY / 24.0 + gift_kwh
			var made := solar_day * float(shape[h])
			var before := soc
			soc = clampf(soc + made * CHARGE_EFF - load / CHARGE_EFF, floor_kwh, bank)
			if soc <= floor_kwh + 1e-6 and before + made * CHARGE_EFF - load / CHARGE_EFF < floor_kwh:
				brown_h += 1
			water -= float(rate["water"]) + gifts_h * float(cost["water_l"])
			food -= float(rate["food"]) + gifts_h * float(cost["food_kg"])
			water = maxf(water, 0.0)
			food = maxf(food, 0.0)
			gifts_d += gifts_h
			kwh_g += gift_kwh
			l_g += gifts_h * float(cost["water_l"])
			kg_g += gifts_h * float(cost["food_kg"])
			if collapse < 0 and (water <= 0.0 or food <= 0.0):
				collapse = d
		gifts_prev = gifts_d
		hist.append(joins_d)
		joins_tot += joins_d
		if d < 7:
			joins_w1 += joins_d
		gifts_tot += gifts_d
		if brown_h > 0:
			brown_days += 1
			brown_run += 1
			if brown_run >= 3 and collapse < 0:
				collapse = d
		else:
			brown_run = 0
		rows.append({"day": d, "gifts": gifts_d, "joins": joins_d, "crew": crew,
			"soc_pct": 100.0 * soc / bank, "water_l": water, "food_kg": food,
			"brownout_h": brown_h, "morale": morale, "open_h": open_h,
			"peakers": peak_sum / maxf(float(open_h), 1.0)})
	var dd := maxf(float(days), 1.0)
	return {"rows": rows, "summary": {
		"gifts_per_day": gifts_tot / dd, "joins_per_week": float(joins_tot) * 7.0 / dd,
		"joins": joins_tot, "joins_week1": joins_w1, "crew_end": crew, "kwh_per_day": kwh_g / dd, "l_per_day": l_g / dd,
		"kg_per_day": kg_g / dd, "collapse_day": collapse, "brownout_days": brown_days,
		"solar_kwh_day": solar_day, "stop_prob": stop}}
