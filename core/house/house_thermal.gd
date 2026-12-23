class_name HouseThermal
extends RefCounted
## How warm a house stays (F-061 P5, plans/HOME_BACKUP_POWER_PLAN.md). Pure: no nodes, no
## autoloads, no clock. One lumped mass, one heat-loss coefficient:
##   C dT/dt = Q - UA (T - T_out),  tau = C / UA
## so over a step with a steady outdoor temperature and heat the temperature is exact:
##   T1 = Te + (T0 - Te) exp(-dt / tau),  Te = T_out + Q / UA.
## HousePowerModel steps the same equation; this file has the readouts and the fit.
##
## Numbers marked [E] are estimates; [S] has its source beside it.

const BTUH_W := 0.29307107                ## 1 Btu/h in W
const BTU_PER_CUFT := 1036.0              ## natural gas, US average [S] EIA, "Heat content of natural gas"
const KWH_PER_CUFT := BTU_PER_CUFT * 0.00029307107
const TAU_LO_K := 0.7                     ## an estimated tau may be this much shorter [E]
const TAU_HI_K := 1.5                     ## or longer [E]
const TEST_MIN_H := 3.0                   ## a real cooling test must be this long [E]
const TEST_MIN_DROP_C := 1.0              ## and drop at least this much [E]
const PIPES_NOTE := "Pipes in outside walls can freeze sooner than the room reads."

## Defaults for a house nobody has measured (a 2,000 sq ft wood-frame house, about 1990s
## insulation) [E]: UA ~250 W/K, a day and a half to fall two thirds of the way.
const DEFAULT := {"ua_w_k": 250.0, "tau_h": 40.0, "setpoint_c": 20.0, "gain_w": 0.0, "source": "estimate"}


## The temperature after `dt_h` hours from `t0`, outdoor `out_c`, with `heat_w` going in.
static func temp_after(t0: float, out_c: float, heat_w: float, ua: float, tau_h: float, dt_h: float) -> float:
	var te := out_c + heat_w / maxf(ua, 1e-6)
	return te + (t0 - te) * exp(-maxf(dt_h, 0.0) / maxf(tau_h, 1e-6))


## Hours from `t0` down (or up) to `target` with `heat_w` going in; INF if it never gets there.
static func hours_to(t0: float, target: float, out_c: float, heat_w: float, ua: float, tau_h: float) -> float:
	var te := out_c + heat_w / maxf(ua, 1e-6)
	var a := t0 - te
	var b := target - te
	if absf(a) < 1e-9:
		return 0.0 if absf(b) < 1e-9 else INF
	var r := b / a
	if r <= 0.0 or r > 1.0:
		return 0.0 if is_equal_approx(r, 1.0) else INF
	return -maxf(tau_h, 1e-6) * log(r)


## Heat (W) that holds `setpoint_c` against `out_c`.
static func hold_w(setpoint_c: float, out_c: float, ua: float, gain_w: float = 0.0) -> float:
	return maxf(ua * (setpoint_c - out_c) - gain_w, 0.0)


## A furnace's heat into the house (W) from its input rating and efficiency.
static func furnace_out_w(input_btuh: float, efficiency: float) -> float:
	return maxf(input_btuh, 0.0) * BTUH_W * clampf(efficiency, 0.0, 1.0)


## The share of the time a furnace runs to hold the house (0..1; 1 = it cannot keep up).
static func duty(hold: float, out_w: float) -> float:
	if out_w <= 0.0:
		return 1.0 if hold > 0.0 else 0.0
	return clampf(hold / out_w, 0.0, 1.0)


## The blower's average draw (W) at that duty, and its energy a day (kWh).
static func blower_avg_w(run_w: float, d: float) -> float:
	return maxf(run_w, 0.0) * clampf(d, 0.0, 1.0)


static func blower_kwh_day(run_w: float, d: float) -> float:
	return blower_avg_w(run_w, d) * 24.0 / 1000.0


## Natural gas a day (cubic feet) for a furnace of `input_btuh` running `d` of the time.
static func gas_cuft_day(input_btuh: float, d: float) -> float:
	return maxf(input_btuh, 0.0) * clampf(d, 0.0, 1.0) * 24.0 / BTU_PER_CUFT


## A gas meter's cubic feet from the furnace's gas energy (kWh of input).
static func cuft_of_kwh(kwh: float) -> float:
	return maxf(kwh, 0.0) / KWH_PER_CUFT


## tau from a real test: the inside temperature at the start and end of a night with the
## heat off, the outdoor average and the hours. {ok, tau_h, why}.
static func tau_from_test(t_start: float, t_end: float, out_c: float, hours: float) -> Dictionary:
	if is_nan(t_start) or is_nan(t_end) or is_nan(out_c) or is_nan(hours):
		return {"ok": false, "tau_h": NAN, "why": "Fill in all four numbers"}
	if hours < TEST_MIN_H:
		return {"ok": false, "tau_h": NAN, "why": "The test must be at least %d hours" % int(TEST_MIN_H)}
	if t_start - t_end < TEST_MIN_DROP_C:
		return {"ok": false, "tau_h": NAN, "why": "The house must cool at least %d °C" % int(TEST_MIN_DROP_C)}
	if t_end <= out_c:
		return {"ok": false, "tau_h": NAN, "why": "The end temperature must be above the outdoor average"}
	var r := (t_end - out_c) / (t_start - out_c)
	if r <= 0.0 or r >= 1.0:
		return {"ok": false, "tau_h": NAN, "why": "The numbers do not make a cooling curve"}
	return {"ok": true, "tau_h": -hours / log(r), "why": ""}


## A thermal record filled out with defaults (a copy).
static func resolve(th: Variant) -> Dictionary:
	var out := DEFAULT.duplicate(true)
	if th is Dictionary:
		for k: String in th:
			out[k] = (th as Dictionary)[k]
	out["ua_w_k"] = clampf(float(out["ua_w_k"]), 20.0, 3000.0)
	out["tau_h"] = clampf(float(out["tau_h"]), 2.0, 400.0)
	out["setpoint_c"] = clampf(float(out["setpoint_c"]), 5.0, 30.0)
	return out


## Hours to `target` as a range when tau is an estimate: [lo, mid, hi]; all three the same
## when tau comes from a real test.
static func hours_range(t0: float, target: float, out_c: float, heat_w: float, th: Dictionary) -> Array:
	var ua := float(th.get("ua_w_k", 250.0))
	var tau := float(th.get("tau_h", 40.0))
	var mid := hours_to(t0, target, out_c, heat_w, ua, tau)
	if str(th.get("source", "estimate")) == "test":
		return [mid, mid, mid]
	return [hours_to(t0, target, out_c, heat_w, ua, tau * TAU_LO_K), mid,
		hours_to(t0, target, out_c, heat_w, ua, tau * TAU_HI_K)]


## "about 12 to 25 h" / "about 18 h" / "not tonight" for a range from hours_range.
static func range_words(r: Array) -> String:
	var lo := float(r[0])
	var hi := float(r[2])
	if is_inf(lo) and is_inf(hi):
		return "it will not get that cold at this outdoor temperature"
	if is_inf(hi):
		return "at least %s h" % _h(lo)
	if absf(hi - lo) < 0.5:
		return "about %s h" % _h(float(r[1]))
	return "about %s to %s h" % [_h(lo), _h(hi)]


static func _h(h: float) -> String:
	return str(int(round(h))) if h >= 3.0 else ("%.1f" % h)
