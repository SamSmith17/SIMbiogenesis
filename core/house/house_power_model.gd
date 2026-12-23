class_name HousePowerModel
extends RefCounted
## One step of a whole house's power (F-061 P4a, plans/HOME_BACKUP_POWER_PLAN.md section 3).
## Pure: no nodes, no autoloads, no wall clock, no random numbers. Everything comes in
## through `spec`, `state` and `inp`, and the same call always gives the same answer.
##
##   step(spec, state, inp, dt_h) -> {state, sample}
##   inp = {h (the hour at the END of the step), utility_up, outdoor_c, ops}
##
## `spec` is built by the caller (GraphHousePower reads it from the plan and the graph):
##   {volts 240, main_a 100,
##    transfer {kind, scope, amps, detect_s, warmup_s, retransfer_s, cooldown_s},
##    alternate "none" | "generator" | "battery",
##    generator {run_w, surge_w, fuel, tank_l, burn_lph [none, half, full], start_s},
##    battery {kwh, floor, inverter_w, surge_w, idle_w, charge_w},
##    inlet_w, cord_w (<= 0 = no limit from it),
##    circuits [{id, amps, poles, backup, loads [{watts, surge_x, use, duty, hours}]}],
##    furnace {circuit, input_btuh, efficiency, run_w, surge_x} or {},
##    thermal {ua_w_k, tau_h, setpoint_c, gain_w}, gas "natural_gas" | "propane" | "none"}
##
## A load's `use`: "always" (on), "duty" (watts x duty on average, watts at its peak),
## "hours" ([h0, h1] of the day, may wrap midnight), "thermostat" (the furnace's own).
##
## Breakers use BreakerTrip.step, one state per circuit: instant at 2 x the rating,
## otherwise after TRIP_DELAY_S of overload. On a 1-minute step the first overloaded step
## starts the count and the next one trips it, so an overload trips within two minutes.
##
## Generator limits (section 3.5): running, the sum of mean loads on it must stay at or
## under the lowest of its running watts, the inlet and the cord, or its breaker opens on
## the second step over. Starting (when circuits come onto it, or a motor on it starts),
## the running load plus the start surge must stay at or under its surge watts: a manual
## transfer adds the largest single surge (circuits come on one at a time), an automatic
## whole-panel transfer adds them all.

const STATES_GEN := ["off", "starting", "warming", "running", "cooling", "tripped", "empty"]
const STATES_BAT := ["standby", "discharging", "charging", "empty", "overload"]
const STATES_FURN := ["idle", "heating", "no_power", "no_gas", "off"]

const BAND_C := 0.5                ## thermostat band [E]
const BTUH_W := 0.29307107         ## 1 Btu/h in W
const START_S := 6.0               ## pull or key until it runs [E]
## A battery's efficiency each way, the site battery's own (EnergyTimeline.step_soc). [E]
const BAT_EFF := 0.95
const VOLTS_1P := 120.0
const VOLTS_2P := 240.0


static func default_spec() -> Dictionary:
	return {"volts": 240.0, "main_a": 100.0,
		"transfer": {"kind": "none", "scope": "whole", "amps": 30.0, "detect_s": 10.0, "warmup_s": 15.0,
			"retransfer_s": 300.0, "cooldown_s": 300.0},
		"alternate": "none",
		"generator": {"run_w": 7000.0, "surge_w": 8750.0, "fuel": "gasoline", "tank_l": 25.0,
			"burn_lph": [1.136, 2.271, 3.407], "start_s": START_S},
		"battery": {"kwh": 10.0, "floor": 0.10, "inverter_w": 5000.0, "surge_w": 10000.0, "idle_w": 30.0,
			"charge_w": 3000.0},
		"inlet_w": 7200.0, "cord_w": 0.0, "circuits": [], "furnace": {},
		"thermal": {"ua_w_k": 250.0, "tau_h": 40.0, "setpoint_c": 20.0, "gain_w": 0.0},
		"gas": "natural_gas"}


## A spec filled out with defaults (a copy). Unknown keys are kept.
static func resolve_spec(spec: Dictionary) -> Dictionary:
	var out := default_spec()
	for k: String in spec:
		var v: Variant = spec[k]
		if v is Dictionary and out.get(k) is Dictionary:
			(out[k] as Dictionary).merge((v as Dictionary).duplicate(true), true)
		else:
			out[k] = v.duplicate(true) if (v is Dictionary or v is Array) else v
	var tr: Dictionary = out["transfer"]
	if not HouseTransfer.KINDS.has(str(tr["kind"])):
		tr["kind"] = "none"
	if not HouseTransfer.SCOPES.has(str(tr["scope"])):
		tr["scope"] = "whole"
	if str(out["alternate"]) == "none" and str(tr["kind"]) != "none":
		out["alternate"] = "battery" if str(tr["kind"]) == "backup_panel" else "generator"
	return out


## The state a house starts from: at the setpoint, a full tank, a full battery, the switch on
## the utility, every breaker closed.
static func initial_state(spec: Dictionary, h: float, temp_c: float = NAN) -> Dictionary:
	var th: Dictionary = spec["thermal"]
	var t := float(th["setpoint_c"]) if is_nan(temp_c) else temp_c
	var brk := {}
	for c: Dictionary in spec["circuits"]:
		brk[str(c["id"])] = {"closed": true, "over_since_h": -1.0}
	return {"h": h, "temp_c": t, "fuel_l": float((spec["generator"] as Dictionary)["tank_l"]),
		"soc_kwh": float((spec["battery"] as Dictionary)["kwh"]), "pos": "utility", "gen": "off", "gen_s": 0.0,
		"bat": "standby", "u_last": true, "u_s": 0.0, "brk": brk, "main": {"closed": true, "over_since_h": -1.0},
		"alt_over": 0, "calling": false, "setpoint_c": float(th["setpoint_c"]), "alt_was": {}}


## The burn rate (L/h) at `load_w` on a generator running `run_w`: a straight line between
## the three points (no load, half, full).
static func burn_lph(gen: Dictionary, load_w: float) -> float:
	var pts: Array = gen.get("burn_lph", [1.136, 2.271, 3.407])
	var f := clampf(load_w / maxf(float(gen.get("run_w", 7000.0)), 1.0), 0.0, 1.0)
	if f <= 0.5:
		return lerpf(float(pts[0]), float(pts[1]), f / 0.5)
	return lerpf(float(pts[1]), float(pts[2]), (f - 0.5) / 0.5)


## The lowest limit on what the alternate can carry: [watts, "generator" | "inlet" | "cord" | "battery"].
static func alt_limit(spec: Dictionary) -> Array:
	if str(spec["alternate"]) == "battery":
		return [float((spec["battery"] as Dictionary)["inverter_w"]), "battery"]
	var best := [float((spec["generator"] as Dictionary)["run_w"]), "generator"]
	for k: String in ["inlet", "cord"]:
		var w := float(spec.get(k + "_w", 0.0))
		if w > 0.0 and w < float(best[0]):
			best = [w, k]
	return best


## One load's [mean, peak, surge extra] over a step ending at `h` (hours of the day from h).
static func load_w(ld: Dictionary, h: float, calling: bool) -> Array:
	var w := maxf(float(ld.get("watts", 0.0)), 0.0)
	var sx := maxf(float(ld.get("surge_x", 1.0)), 1.0)
	match str(ld.get("use", "always")):
		"duty":
			var d := clampf(float(ld.get("duty", 1.0)), 0.0, 1.0)
			return [w * d, w, w * (sx - 1.0)]
		"hours":
			var hr: Array = ld.get("hours", [0.0, 24.0])
			var hd := fposmod(h, 24.0)
			var a := float(hr[0])
			var b := float(hr[1])
			var on := (hd >= a and hd < b) if a <= b else (hd >= a or hd < b)
			return [w, w, w * (sx - 1.0)] if on else [0.0, 0.0, 0.0]
		"thermostat":
			return [w, w * sx, w * (sx - 1.0)] if calling else [0.0, 0.0, 0.0]
	return [w, w, w * (sx - 1.0)]


static func _volts(c: Dictionary) -> float:
	return VOLTS_2P if int(c.get("poles", 1)) >= 2 else VOLTS_1P


static func _brk_specs(c: Dictionary, st: Dictionary) -> Dictionary:
	return {"rating_a": float(c.get("amps", 15.0)), "volts": _volts(c), "closed": bool(st.get("closed", true)),
		"over_since_h": float(st.get("over_since_h", -1.0)), "live_amps": float(st.get("live_amps", 0.0))}


## Whether the alternate source can carry load now.
static func alt_ready(spec: Dictionary, s: Dictionary) -> bool:
	match str(spec["alternate"]):
		"generator":
			var g: Dictionary = spec["generator"]
			var warm := float(g.get("start_s", START_S)) + float((spec["transfer"] as Dictionary)["warmup_s"])
			return str(s["gen"]) == "running" and float(s["gen_s"]) >= warm
		"battery":
			var b: Dictionary = spec["battery"]
			return not ["empty", "overload"].has(str(s["bat"])) and float(s["soc_kwh"]) > float(b["kwh"]) * float(b["floor"])
	return false


## Applies one op to the state. Returns a note ("" = done quietly).
static func apply_op(spec: Dictionary, s: Dictionary, op: Dictionary) -> String:
	var arg: Variant = op.get("arg")
	match str(op.get("op", "")):
		"transfer":
			var kind := str((spec["transfer"] as Dictionary)["kind"])
			if kind == "none":
				return "There is no transfer switch or interlock"
			s["pos"] = HouseTransfer.clean_pos(str(arg))
		"breaker":
			if arg is Dictionary:
				var id := str((arg as Dictionary).get("id", ""))
				var closed := bool((arg as Dictionary).get("closed", true))
				var tgt: Variant = s["main"] if id == "main" else (s["brk"] as Dictionary).get(id)
				if tgt is Dictionary:
					(tgt as Dictionary)["closed"] = closed
					(tgt as Dictionary)["over_since_h"] = -1.0
					(tgt as Dictionary).erase("tripped")
		"gen_start":
			if str(spec["alternate"]) != "generator":
				return "There is no generator"
			if float(s["fuel_l"]) <= 0.0:
				s["gen"] = "empty"
				return "The generator is out of fuel"
			if ["off", "cooling", "tripped"].has(str(s["gen"])):
				s["gen"] = "starting"
				s["gen_s"] = 0.0
				s["alt_over"] = 0
				s["auto_gen"] = false   # started by hand: the automatic switch does not stop it
		"gen_stop":
			if str(s["gen"]) != "empty":
				s["gen"] = "off"
				s["gen_s"] = 0.0
		"gen_reset", "alt_reset":
			if str(s["gen"]) == "tripped":
				s["gen"] = "running"
				s["alt_over"] = 0
			if str(s["bat"]) == "overload":
				s["bat"] = "standby"
				s["alt_over"] = 0
		"refuel":
			var g: Dictionary = spec["generator"]
			if str(g.get("fuel", "gasoline")) == "gasoline" and ["starting", "warming", "running", "cooling", "tripped"].has(str(s["gen"])):
				return "Stop the generator before refuelling it with gasoline"
			var add := float(g["tank_l"]) if arg == null else float(arg)
			s["fuel_l"] = clampf(float(s["fuel_l"]) + add, 0.0, float(g["tank_l"]))
			if str(s["gen"]) == "empty" and float(s["fuel_l"]) > 0.0:
				s["gen"] = "off"
		"setpoint":
			s["setpoint_c"] = clampf(float(arg), 5.0, 30.0)
	return ""


## The automatic switch: detect, start, warm, transfer, return, cool down. `dt_s` seconds.
static func _automatic(spec: Dictionary, s: Dictionary, utility_up: bool, dt_s: float) -> void:
	var tr: Dictionary = spec["transfer"]
	var alt := str(spec["alternate"])
	if alt == "battery":
		# a battery's backup panel moves at once (an inverter detects in milliseconds)
		if not utility_up and str(s["pos"]) == "utility":
			s["pos"] = "alternate"
		elif utility_up and str(s["pos"]) == "alternate" and float(s["u_s"]) >= float(tr["retransfer_s"]):
			s["pos"] = "utility"
		return
	if alt != "generator":
		return
	if not utility_up:
		if float(s["u_s"]) >= float(tr["detect_s"]) and ["off", "cooling"].has(str(s["gen"])) and float(s["fuel_l"]) > 0.0:
			s["gen"] = "starting"
			s["auto_gen"] = true
			# started detect_s after the utility went, part-way into this step: _advance_gen then
			# adds the whole step, so the clock ends at the seconds it has really run
			s["gen_s"] = clampf(float(s["u_s"]) - float(tr["detect_s"]) - dt_s, -dt_s, 0.0)
		if alt_ready(spec, s):
			s["pos"] = "alternate"
	else:
		if str(s["pos"]) == "alternate" and float(s["u_s"]) >= float(tr["retransfer_s"]):
			s["pos"] = "utility"
			if str(s["gen"]) == "running":
				s["gen"] = "cooling"
				s["gen_s"] = 0.0
		elif str(s["pos"]) == "utility" and bool(s.get("auto_gen", false)) and ["starting", "running"].has(str(s["gen"])):
			# the utility back before the switch moved: do not transfer, cool down and stop
			s["gen"] = "cooling"
			s["gen_s"] = 0.0
		if str(s["gen"]) == "cooling" and float(s["gen_s"]) >= float(tr["cooldown_s"]):
			s["gen"] = "off"
			s["gen_s"] = 0.0
			s["auto_gen"] = false


static func _advance_gen(spec: Dictionary, s: Dictionary, dt_s: float) -> void:
	var g: Dictionary = spec["generator"]
	match str(s["gen"]):
		"starting":
			s["gen_s"] = float(s["gen_s"]) + dt_s
			if float(s["gen_s"]) >= float(g.get("start_s", START_S)):
				s["gen"] = "running"
		"running", "cooling", "tripped":
			s["gen_s"] = float(s["gen_s"]) + dt_s


## One step. `dt_h` is the step's length; inp.h the hour at its end.
## `copy` false steps `state` in place (the timeline, which owns its state).
static func step(spec: Dictionary, state: Dictionary, inp: Dictionary, dt_h: float, copy: bool = true) -> Dictionary:
	var s := state.duplicate(true) if copy else state
	var dt_s := dt_h * 3600.0
	var h := float(inp.get("h", float(s["h"]) + dt_h))
	var h0 := h - dt_h
	var notes: Array = []
	var tr: Dictionary = spec["transfer"]
	var kind := str(tr["kind"])
	var scope := str(tr["scope"])
	# 1. ops dated inside this step, in time order
	var ops: Array = inp.get("ops", [])
	if ops.size() > 1:
		ops = ops.duplicate()
		ops.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["h"]) < float(b["h"]))
	for op: Dictionary in ops:
		var oh := float(op.get("h", h))
		if oh > h0 - 1e-9 and oh <= h + 1e-9:
			var n := apply_op(spec, s, op)
			if n != "":
				notes.append(n)
	# 2. inputs
	var u := bool(inp.get("utility_up", true))
	var out_c := float(inp.get("outdoor_c", 10.0))
	if u != bool(s["u_last"]):
		s["u_last"] = u
		s["u_s"] = 0.0
	s["u_s"] = float(s["u_s"]) + dt_s
	# 3. thermostat, from the temperature at the start of the step
	var sp := float(s["setpoint_c"])
	var t0 := float(s["temp_c"])
	if t0 < sp - BAND_C * 0.5:
		s["calling"] = true
	elif t0 > sp + BAND_C * 0.5:
		s["calling"] = false
	var calling := bool(s["calling"])
	# 4. automatic equipment, then the generator's own clock
	if HouseTransfer.is_automatic(kind):
		_automatic(spec, s, u, dt_s)
	_advance_gen(spec, s, dt_s)
	if HouseTransfer.is_automatic(kind) and str(spec["alternate"]) == "generator" and not u and alt_ready(spec, s):
		s["pos"] = "alternate"
	var ready := alt_ready(spec, s)
	# 5. a source for each circuit
	var pos := str(s["pos"])
	var main_off := HouseTransfer.main_open(kind, scope, pos)
	var src := {}
	for c: Dictionary in spec["circuits"]:
		src[str(c["id"])] = HouseTransfer.source_for(kind, scope, pos, u, ready, bool(c.get("backup", false)))
	# 6-7. breakers and loads
	var furn: Dictionary = spec.get("furnace", {})
	var furn_c := str(furn.get("circuit", ""))
	var gas_ok := str(spec.get("gas", "natural_gas")) != "none"
	var loads := {}
	var util_w := 0.0
	var util_peak := 0.0
	var alt_w := 0.0
	var alt_running_w := 0.0
	var new_on_alt: Array = []
	var open: Array = []
	var was: Dictionary = s.get("alt_was", {})
	var now_alt := {}
	var brk: Dictionary = s["brk"]
	var furnace_powered := false
	var fedm := {}
	for c: Dictionary in spec["circuits"]:
		var id := str(c["id"])
		var bs: Dictionary = brk.get(id, {"closed": true, "over_since_h": -1.0})
		brk[id] = bs
		var source: StringName = src[id]
		var mean := 0.0
		var peak := 0.0
		var surge := 0.0
		var biggest := 0.0
		var lds: Array = c.get("loads", [])
		var has_furn := id == furn_c and not furn.is_empty()
		var furn_on := calling and gas_ok
		for ld: Dictionary in lds:
			var r := load_w(ld, h, furn_on)
			mean += float(r[0])
			peak += float(r[1])
			surge += float(r[2])
			biggest = maxf(biggest, float(r[2]))
		if has_furn:
			var fl := {"watts": float(furn.get("run_w", 600.0)), "surge_x": float(furn.get("surge_x", 3.0)), "use": "thermostat"}
			var r := load_w(fl, h, furn_on)
			mean += float(r[0])
			peak += float(r[1])
			surge += float(r[2])
			biggest = maxf(biggest, float(r[2]))
		var fed := source != HouseTransfer.SRC_NONE and bool(bs.get("closed", true))
		if source == HouseTransfer.SRC_UTILITY and not bool((s["main"] as Dictionary).get("closed", true)):
			fed = false
		if main_off and source == HouseTransfer.SRC_UTILITY:
			fed = false
		if not fed:
			mean = 0.0
			peak = 0.0
		# the common case, well under the rating: only the reading moves (BreakerTrip.step's
		# own answer there), so the dict it needs is not built
		var rate := float(c.get("amps", 15.0))
		var vv := _volts(c)
		if bool(bs.get("closed", true)) and mean / vv <= rate and peak / vv < rate * BreakerTrip.INSTANT_X \
				and float(bs.get("over_since_h", -1.0)) < 0.0:
			bs["live_amps"] = snappedf(maxf(mean, peak) / vv, 0.01)
		else:
			var patch := BreakerTrip.step(_brk_specs(c, bs), mean, h, peak)
			for k: String in patch:
				bs[k] = patch[k]
		if not bool(bs.get("closed", true)):
			open.append(id)
			mean = 0.0
			fed = false
		loads[id] = mean
		fedm[id] = fed
		if fed and has_furn and furn_on:
			furnace_powered = true
		if fed and source == HouseTransfer.SRC_UTILITY:
			util_w += mean
			util_peak += peak
		elif fed and source == HouseTransfer.SRC_ALTERNATE:
			alt_w += mean
			now_alt[id] = true
			if bool(was.get(id, false)):
				alt_running_w += mean
			else:
				new_on_alt.append([mean, surge, biggest])
	s["alt_was"] = now_alt
	# 8. the main breaker (on the utility load, both legs at 240 V)
	var mp := BreakerTrip.step({"rating_a": float(spec.get("main_a", 100.0)), "volts": float(spec.get("volts", 240.0)),
		"closed": bool((s["main"] as Dictionary).get("closed", true)),
		"over_since_h": float((s["main"] as Dictionary).get("over_since_h", -1.0))}, util_w, h, util_peak)
	for k: String in mp:
		(s["main"] as Dictionary)[k] = mp[k]
	# 9. the alternate's limits
	var lim := alt_limit(spec)
	var limit_w := float(lim[0])
	if alt_w > 0.0:
		var start_w := alt_running_w
		var extra := 0.0
		for e: Array in new_on_alt:
			start_w += float(e[0])
			if HouseTransfer.is_automatic(kind) and scope == "whole":
				extra += float(e[1])
			else:
				extra = maxf(extra, float(e[2]))
		var surge_lim := float((spec["generator"] as Dictionary)["surge_w"]) if str(spec["alternate"]) == "generator" \
			else float((spec["battery"] as Dictionary)["surge_w"])
		var overload := false
		if not new_on_alt.is_empty() and start_w + extra > surge_lim + 1e-6:
			overload = true
			notes.append("The start surge (%d W) is more than the %s can give (%d W)" % [int(start_w + extra), str(lim[1]), int(surge_lim)])
		if alt_w > limit_w + 1e-6:
			s["alt_over"] = int(s["alt_over"]) + 1
			if int(s["alt_over"]) >= 2:
				overload = true
				notes.append("%d W is more than the %s can carry (%d W)" % [int(alt_w), str(lim[1]), int(limit_w)])
		else:
			s["alt_over"] = 0
		if overload:
			if str(spec["alternate"]) == "generator":
				s["gen"] = "tripped"
			else:
				s["bat"] = "overload"
			for id: String in now_alt:
				loads[id] = 0.0
				fedm[id] = false
			alt_w = 0.0
			s["alt_was"] = {}
			furnace_powered = furnace_powered and src.get(furn_c, HouseTransfer.SRC_NONE) != HouseTransfer.SRC_ALTERNATE
	else:
		s["alt_over"] = 0
	# 10. fuel, charge, gas. A generator that became ready part-way through this step carried
	# the circuits for only the seconds after that (alt_s); a battery's inverter at once.
	var alt_s := dt_s
	if str(spec["alternate"]) == "generator" and alt_w > 0.0:
		var warm := float((spec["generator"] as Dictionary).get("start_s", START_S)) + float(tr["warmup_s"])
		alt_s = clampf(float(s["gen_s"]) - warm, 0.0, dt_s)
	alt_w *= alt_s / maxf(dt_s, 1e-9)
	var g: Dictionary = spec["generator"]
	if str(spec["alternate"]) == "generator" and ["starting", "running", "cooling", "tripped"].has(str(s["gen"])):
		var lw := alt_w if str(s["gen"]) == "running" else 0.0
		s["fuel_l"] = maxf(float(s["fuel_l"]) - burn_lph(g, lw) * dt_h, 0.0)
		if float(s["fuel_l"]) <= 0.0:
			s["gen"] = "empty"
			s["gen_s"] = 0.0
			notes.append("The generator ran out of fuel")
	if str(spec["alternate"]) == "battery":
		var b: Dictionary = spec["battery"]
		var cap := float(b["kwh"])
		var floor_kwh := cap * float(b["floor"])
		# with the house moved onto it and the grid out, the inverter is on: it draws its idle
		# even when nothing on the battery's circuits is running
		if alt_w > 0.0 or (str(s["pos"]) == "alternate" and not u and str(s["bat"]) != "overload"):
			s["bat"] = "discharging"
			# the inverter's idle draw on top while it carries the house; 95 % out (step_soc)
			s["soc_kwh"] = EnergyTimeline.step_soc(float(s["soc_kwh"]), 0.0, 0.0, (alt_w + float(b["idle_w"])) / 1000.0,
				dt_h, cap, BAT_EFF, BAT_EFF, floor_kwh)
			if float(s["soc_kwh"]) <= floor_kwh + 1e-9:
				s["bat"] = "empty"
		elif u and str(s["bat"]) != "overload" and float(s["soc_kwh"]) < cap - 1e-9:
			s["bat"] = "charging"
			s["soc_kwh"] = EnergyTimeline.step_soc(float(s["soc_kwh"]), float(b["charge_w"]) / 1000.0, 0.0, 0.0,
				dt_h, cap, BAT_EFF, BAT_EFF, floor_kwh)
			util_w += float(b["charge_w"])
		elif str(s["bat"]) != "overload":
			s["bat"] = "standby" if float(s["soc_kwh"]) > floor_kwh else "empty"
	# 11. the furnace's heat, then the house's temperature
	var furn_state := "off"
	var heat_w := 0.0
	var gas_kwh := 0.0
	if not furn.is_empty():
		if not calling:
			furn_state = "idle"
		elif not gas_ok:
			furn_state = "no_gas"
		elif not furnace_powered:
			furn_state = "no_power"
		else:
			furn_state = "heating"
			var input_w := float(furn.get("input_btuh", 60000.0)) * BTUH_W
			heat_w = input_w * float(furn.get("efficiency", 0.8))
			gas_kwh = input_w * dt_h / 1000.0
	var th: Dictionary = spec["thermal"]
	var ua := maxf(float(th["ua_w_k"]), 1.0)
	var tau := maxf(float(th["tau_h"]), 0.1)
	var t_eq := out_c + (heat_w + float(th.get("gain_w", 0.0))) / ua
	s["temp_c"] = t_eq + (t0 - t_eq) * exp(-dt_h / tau)
	s["h"] = h
	# 12. the sample
	var src_s := ""
	for c: Dictionary in spec["circuits"]:
		var id := str(c["id"])
		var so: StringName = src[id]
		if not bool(fedm.get(id, false)):
			src_s += "n"
		else:
			src_s += "u" if so == HouseTransfer.SRC_UTILITY else "a"
	var sample := {"h": h, "u": u, "pos": str(s["pos"]), "gen": str(s["gen"]), "bat": str(s["bat"]),
		"temp_c": float(s["temp_c"]), "out_c": out_c, "fuel_l": float(s["fuel_l"]), "soc_kwh": float(s["soc_kwh"]),
		"furnace": furn_state, "heat_w": heat_w, "gas_kwh": gas_kwh, "util_w": util_w, "alt_w": alt_w,
		"total_w": util_w + alt_w, "alt_s": alt_s if alt_w > 0.0 else 0.0, "src": src_s, "open": open, "load_w": loads, "limit_w": limit_w,
		"limit_by": str(lim[1]), "main_open": main_off or not bool((s["main"] as Dictionary).get("closed", true)),
		"note": " ".join(notes)}
	return {"state": s, "sample": sample}
