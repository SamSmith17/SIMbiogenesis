class_name HouseOutageTest
extends RefCounted
## The outage test (F-061 P8, plans/HOME_BACKUP_POWER_PLAN.md): the same cold week run once
## for each backup choice (nothing, a generator, a battery ...), so the house's question has a
## plain answer: what keeps it warm, for how long, on how much fuel.
##
## Pure: no nodes, no autoloads, no clock, no random numbers. It steps HousePowerModel on a
## copy of the house's spec; the live house is never touched.
##
##   choices_for(spec) -> [{id, label, spec, sample}]        up to MAX_CHOICES
##   run(choice, opts, job) -> result                         one choice over the week
##   run_all(choices, opts, job) -> [result]                   every choice, in order
##   digest(results) -> String                                 a hash of what matters
##
## opts:
##   out_c          PackedFloat32Array, hourly outdoor temperature, >= hours + 1 values
##   hours          length of the run (default WEEK_H)
##   start_h        absolute hour of the run's start (only the hour of the day is read)
##   outage_from_h  hours after the start the grid goes down (default 24)
##   outage_h       how long it stays down (default OUTAGE_H)
##   refuel         "when_low" | "every" | "none" (default "when_low")
##   refuel_every_h for "every" (default 8)
##   react_h        how long after the grid goes (and comes back) someone works a manual
##                  switch or an interlock (default REACT_H)
##   shed           true: on a generator, the person switches off the circuits not marked
##                  for backup (default true; no circuit marked = everything stays on)
##
## The person's part is an assumption, and every result carries it in words (`behaviour`).
## Numbers marked [E] are estimates.

const STEP_H := 1.0 / 60.0
const WEEK_H := 168
const OUTAGE_H := 72.0                 ## a three-day outage [E]
const OUTAGE_FROM_H := 24.0            ## the grid goes on the second day [E]
const REACT_H := 0.25                  ## someone starts and connects a portable in 15 min [E]
const REFUEL_LOW := 0.20               ## refuel when the tank is down to a fifth [E]
const REFUEL_STOP_H := 1.0 / 6.0       ## stop, let it cool, pour: ten minutes without power [E]
const MAX_CHOICES := 5
const L_PER_GAL := 3.785411784
const CANCEL_EVERY := 240              ## steps between looks at the job's cancel flag
const STAYED_ON_SHARE := 0.98          ## fed for this share of the outage = stayed on

## The sample battery and generator the choices fall back to when the house has none.
const SAMPLE_GENERATOR := {"run_w": 7000.0, "surge_w": 8750.0, "fuel": "gasoline", "tank_l": 25.0,
	"burn_lph": [1.136, 2.271, 3.407], "start_s": 6.0}
const SAMPLE_BATTERY := {"kwh": 10.0, "floor": 0.10, "inverter_w": 5000.0, "surge_w": 10000.0,
	"idle_w": 30.0, "charge_w": 3000.0}


## Progress and cancel for a run on a worker thread. The worker writes `done`, the main
## thread reads it and may set `cancelled`.
class Job extends RefCounted:
	var total := 1
	var done := 0
	var cancelled := false
	var finished := false

	func fraction() -> float:
		return clampf(float(done) / float(maxi(total, 1)), 0.0, 1.0)


## The choices to compare for a house: nothing, a generator, a battery, and the house's own
## setup when it is something else (an automatic standby, say). Each spec is a copy.
static func choices_for(spec_raw: Dictionary) -> Array:
	var spec := HousePowerModel.resolve_spec(spec_raw)
	var out: Array = []
	var own_kind := str((spec["transfer"] as Dictionary)["kind"])
	var own_alt := str(spec["alternate"])
	# 1. nothing: the house as it is with no backup
	var none := spec.duplicate(true)
	(none["transfer"] as Dictionary)["kind"] = "none"
	none["alternate"] = "none"
	out.append({"id": "none", "label": "No backup", "spec": none, "sample": false})
	# 2. a generator: the house's own, else a sample portable on an interlock
	var gen := spec.duplicate(true)
	var gen_sample := own_alt != "generator"
	if gen_sample:
		(gen["transfer"] as Dictionary)["kind"] = "interlock"
		(gen["transfer"] as Dictionary)["scope"] = "whole"
		gen["alternate"] = "generator"
		gen["generator"] = SAMPLE_GENERATOR.duplicate(true)
	var gen_label := "Generator" if not gen_sample else "Generator (sample 7 kW portable)"
	if not gen_sample and HouseTransfer.is_automatic(own_kind):
		gen_label = "Standby generator"
	out.append({"id": "generator", "label": gen_label, "spec": gen, "sample": gen_sample})
	# 3. a battery: the house's own, else a sample 10 kWh one on the circuits marked for it
	var bat := spec.duplicate(true)
	var bat_sample := own_alt != "battery"
	if bat_sample:
		(bat["transfer"] as Dictionary)["kind"] = "backup_panel"
		(bat["transfer"] as Dictionary)["scope"] = "circuits"
		bat["alternate"] = "battery"
		bat["battery"] = SAMPLE_BATTERY.duplicate(true)
	_ensure_backed(bat)
	out.append({"id": "battery", "label": "Home battery" if not bat_sample else "Home battery (sample 10 kWh)",
		"spec": bat, "sample": bat_sample})
	return out.slice(0, MAX_CHOICES)


## A battery carries only the circuits marked for it: with none marked, the furnace's.
static func _ensure_backed(spec: Dictionary) -> void:
	var any := false
	for c: Dictionary in spec["circuits"]:
		any = any or bool(c.get("backup", false))
	if any:
		return
	var fc := str((spec.get("furnace", {}) as Dictionary).get("circuit", ""))
	for c: Dictionary in spec["circuits"]:
		if str(c["id"]) == fc:
			c["backup"] = true


static func _opt(opts: Dictionary, k: String, d: Variant) -> Variant:
	return opts[k] if opts.has(k) else d


## The outdoor temperature at `rel_h` hours into the run (linear between hours).
static func outdoor_at(out_c: PackedFloat32Array, rel_h: float) -> float:
	if out_c.is_empty():
		return 0.0
	var i := clampi(int(floor(rel_h)), 0, out_c.size() - 1)
	var j := mini(i + 1, out_c.size() - 1)
	var f := clampf(rel_h - float(i), 0.0, 1.0)
	return lerpf(float(out_c[i]), float(out_c[j]), f)


## Every number one choice gives over the week.
static func run(choice: Dictionary, opts: Dictionary, job: Job = null) -> Dictionary:
	var spec := HousePowerModel.resolve_spec(choice.get("spec", {}) as Dictionary)
	var out_c: PackedFloat32Array = _opt(opts, "out_c", PackedFloat32Array())
	var hours := float(_opt(opts, "hours", WEEK_H))
	var t0 := float(_opt(opts, "start_h", 0.0))
	var o_from := float(_opt(opts, "outage_from_h", OUTAGE_FROM_H))
	var o_to := o_from + float(_opt(opts, "outage_h", OUTAGE_H))
	var refuel := str(_opt(opts, "refuel", "when_low"))
	var every_h := maxf(float(_opt(opts, "refuel_every_h", 8.0)), 1.0)
	var react := maxf(float(_opt(opts, "react_h", REACT_H)), 0.0)
	var shed := bool(_opt(opts, "shed", true))
	var kind := str((spec["transfer"] as Dictionary)["kind"])
	var alt := str(spec["alternate"])
	var manual := ["interlock", "manual"].has(kind) and alt == "generator"
	var g: Dictionary = spec["generator"]
	var piped := alt == "generator" and str(g.get("fuel", "gasoline")) == "natural_gas"
	var tank := float(g["tank_l"])
	var th := HouseThermal.resolve(spec["thermal"])
	var sp := float(th["setpoint_c"])
	var start_c := outdoor_at(out_c, 0.0)
	var st := HousePowerModel.initial_state(spec, t0)
	# the circuits the person turns off on a generator (only when some are marked)
	var shed_ids: Array = []
	var any_backed := false
	for c: Dictionary in spec["circuits"]:
		any_backed = any_backed or bool(c.get("backup", false))
	if shed and manual and any_backed:
		for c: Dictionary in spec["circuits"]:
			if not bool(c.get("backup", false)):
				shed_ids.append(str(c["id"]))
	var n := int(round(hours / STEP_H))
	var temps := PackedFloat32Array()
	temps.resize(int(hours) + 1)
	temps[0] = float(st["temp_c"])
	var can_heat := PackedByteArray()
	can_heat.resize(n)
	var heat_out := 0.0
	var furn: Dictionary = spec.get("furnace", {})
	var furn_i := -1
	var ci := 0
	for c: Dictionary in spec["circuits"]:
		if str(c["id"]) == str(furn.get("circuit", "")):
			furn_i = ci
		ci += 1
	var gas_ok := str(spec.get("gas", "natural_gas")) != "none"
	if not furn.is_empty():
		heat_out = float(furn.get("input_btuh", 60000.0)) * HousePowerModel.BTUH_W * float(furn.get("efficiency", 0.8))
	var r := {"id": str(choice.get("id", "")), "label": str(choice.get("label", "")), "sample": bool(choice.get("sample", false)),
		"kind": kind, "alternate": alt, "min_c": float(st["temp_c"]), "min_h": 0.0, "below15_h": 0.0, "below10_h": 0.0,
		"no_heat_h": 0.0, "fuel_l": 0.0, "refuels": 0, "peak_w": 0.0, "peak_limit_w": 0.0, "peak_circuit": "",
		"peak_by": "", "overloads": [], "trips": 0, "stayed_on": [], "lost": [], "gas_kwh": 0.0, "min_soc_kwh": INF,
		"empty_h": 0.0, "dry_at_h": -1.0, "battery_empty_at_h": -1.0, "cancelled": false}
	var fed_n := {}
	for c: Dictionary in spec["circuits"]:
		fed_n[str(c["id"])] = 0
	var outage_steps := 0
	var run_no_heat := 0.0
	var last_fuel := float(st["fuel_l"])
	var next_refuel_h := o_from + every_h
	var refuel_pending_h := -1.0
	var was_gen := str(st["gen"])
	var was_bat := str(st["bat"])
	var was_open := {}
	var did_connect := false
	var did_return := false
	for k in n:
		if job != null and k % CANCEL_EVERY == 0 and job.cancelled:
			r["cancelled"] = true
			break
		var rel := float(k + 1) * STEP_H
		var rel0 := rel - STEP_H
		var h := t0 + rel
		var up := not (rel0 >= o_from - 1e-9 and rel0 < o_to - 1e-9)
		var ops: Array = []
		# the person: a manual switch or an interlock is worked by hand
		if manual and not up and not did_connect and rel >= o_from + react - 1e-9:
			did_connect = true
			ops.append({"h": h - STEP_H * 0.9, "op": "gen_start"})
			ops.append({"h": h - STEP_H * 0.8, "op": "transfer", "arg": "alternate"})
			for id: String in shed_ids:
				ops.append({"h": h - STEP_H * 0.7, "op": "breaker", "arg": {"id": id, "closed": false}})
		if manual and up and did_connect and not did_return and rel >= o_to + react - 1e-9:
			did_return = true
			ops.append({"h": h - STEP_H * 0.9, "op": "transfer", "arg": "utility"})
			ops.append({"h": h - STEP_H * 0.8, "op": "gen_stop"})
			for id: String in shed_ids:
				ops.append({"h": h - STEP_H * 0.7, "op": "breaker", "arg": {"id": id, "closed": true}})
		# refuelling, only while it is needed (the outage, or a manual hookup still on it)
		var on_gen := alt == "generator" and (not up or (manual and did_connect and not did_return))
		if piped:
			st["fuel_l"] = tank
		elif on_gen and refuel != "none" and refuel_pending_h < 0.0:
			var low := float(st["fuel_l"]) <= tank * REFUEL_LOW
			var due := refuel == "when_low" and low or refuel == "every" and rel >= next_refuel_h and float(st["fuel_l"]) < tank - 0.5
			if due or (str(st["gen"]) == "empty" and refuel != "none"):
				refuel_pending_h = rel + REFUEL_STOP_H
				ops.append({"h": h - STEP_H * 0.6, "op": "gen_stop"})
				next_refuel_h = rel + every_h
		if refuel_pending_h >= 0.0 and rel >= refuel_pending_h - 1e-9:
			refuel_pending_h = -1.0
			ops.append({"h": h - STEP_H * 0.5, "op": "refuel"})
			r["refuels"] = int(r["refuels"]) + 1
			if on_gen:
				ops.append({"h": h - STEP_H * 0.4, "op": "gen_start"})
		var inp := {"h": h, "utility_up": up, "outdoor_c": outdoor_at(out_c, rel), "ops": ops}
		var res := HousePowerModel.step(spec, st, inp, STEP_H, false)
		var smp: Dictionary = res["sample"]
		# fuel burned (refuels add, so count only the drops)
		var f := float(st["fuel_l"])
		if f < last_fuel:
			r["fuel_l"] = float(r["fuel_l"]) + (last_fuel - f)
		last_fuel = f
		if alt == "generator" and str(st["gen"]) == "empty" and float(r["dry_at_h"]) < 0.0:
			r["dry_at_h"] = rel
		var t := float(smp["temp_c"])
		if t < float(r["min_c"]):
			r["min_c"] = t
			r["min_h"] = rel
		if t < 15.0:
			r["below15_h"] = float(r["below15_h"]) + STEP_H
		if t < 10.0:
			r["below10_h"] = float(r["below10_h"]) + STEP_H
		r["gas_kwh"] = float(r["gas_kwh"]) + float(smp["gas_kwh"])
		# could the furnace run if the thermostat asked? (power on its circuit, gas)
		var src_f := str(smp["src"])
		var powered := furn_i >= 0 and furn_i < src_f.length() and src_f[furn_i] != "n" and not (smp["open"] as Array).has(str(furn.get("circuit", "")))
		var heat_ok := not furn.is_empty() and powered and gas_ok
		can_heat[k] = 1 if heat_ok else 0
		if not heat_ok:
			run_no_heat += STEP_H
			r["no_heat_h"] = maxf(float(r["no_heat_h"]), run_no_heat)
		else:
			run_no_heat = 0.0
		if alt == "battery":
			var soc := float(smp["soc_kwh"])
			r["min_soc_kwh"] = minf(float(r["min_soc_kwh"]), soc)
			if str(smp["bat"]) == "empty":
				r["empty_h"] = float(r["empty_h"]) + STEP_H
				if float(r["battery_empty_at_h"]) < 0.0:
					r["battery_empty_at_h"] = rel
		# the highest load against the source's limit, and what drew it
		var aw := float(smp["alt_w"])
		var lim := float(smp["limit_w"])
		if aw > 0.0 and lim > 0.0 and aw / lim > float(r["peak_w"]) / maxf(float(r["peak_limit_w"]), 1.0):
			r["peak_w"] = aw
			r["peak_limit_w"] = lim
			r["peak_by"] = str(smp["limit_by"])
			var best := ""
			var best_w := -1.0
			var lw: Dictionary = smp["load_w"]
			for id: String in lw:
				if float(lw[id]) > best_w:
					best_w = float(lw[id])
					best = id
			r["peak_circuit"] = best
		# overloads and trips, counted when they happen
		var gs := str(st["gen"])
		if gs == "tripped" and was_gen != "tripped":
			(r["overloads"] as Array).append({"h": rel, "what": "generator", "note": str(smp["note"])})
		was_gen = gs
		var bs := str(st["bat"])
		if bs == "overload" and was_bat != "overload":
			(r["overloads"] as Array).append({"h": rel, "what": "battery", "note": str(smp["note"])})
		was_bat = bs
		for id: Variant in smp["open"]:
			var sid := str(id)
			if not was_open.has(sid):
				r["trips"] = int(r["trips"]) + 1
		was_open = {}
		for id: Variant in smp["open"]:
			was_open[str(id)] = true
		# what stayed on through the outage
		if not up:
			outage_steps += 1
			var src_s := str(smp["src"])
			var i := 0
			for c: Dictionary in spec["circuits"]:
				if i < src_s.length() and src_s[i] != "n":
					fed_n[str(c["id"])] = int(fed_n[str(c["id"])]) + 1
				i += 1
		if (k + 1) % 60 == 0:
			var hi := int((k + 1) / 60.0)
			if hi < temps.size():
				temps[hi] = t
		if job != null:
			job.done += 1
	for c: Dictionary in spec["circuits"]:
		var id := str(c["id"])
		if outage_steps > 0 and float(fed_n[id]) >= float(outage_steps) * STAYED_ON_SHARE:
			(r["stayed_on"] as Array).append(id)
		else:
			(r["lost"] as Array).append(id)
	if is_inf(float(r["min_soc_kwh"])):
		r["min_soc_kwh"] = -1.0
	r["fuel_gal"] = float(r["fuel_l"]) / L_PER_GAL
	r["temps"] = temps
	r["min_range"] = _min_range(th, can_heat, heat_out, out_c, float(temps[0]), sp)
	r["behaviour"] = behaviour_words(r, opts)
	r["limits"] = limit_words(r, spec, opts)
	return r


## The lowest temperature as [lo, mid, hi] when the house's cooling is an estimate: the week's
## heat replayed with tau x TAU_LO_K and x TAU_HI_K (the furnace's own on/off kept, only how fast
## the house falls changes). All three the same when tau came from a real test.
static func _min_range(th: Dictionary, can_heat: PackedByteArray, heat_w: float, out_c: PackedFloat32Array,
		t_start: float, sp: float) -> Array:
	var ua := maxf(float(th["ua_w_k"]), 1.0)
	var tau := float(th["tau_h"])
	var gain := float(th.get("gain_w", 0.0))
	var mins: Array = []
	var ks: Array = [HouseThermal.TAU_LO_K, 1.0, HouseThermal.TAU_HI_K]
	if str(th.get("source", "estimate")) == "test":
		ks = [1.0, 1.0, 1.0]
	for kx: float in ks:
		var t := t_start
		var lo := t
		var calling := false
		for k in can_heat.size():
			if t < sp - HousePowerModel.BAND_C * 0.5:
				calling = true
			elif t > sp + HousePowerModel.BAND_C * 0.5:
				calling = false
			var q := heat_w if (calling and can_heat[k] == 1) else 0.0
			var oc := outdoor_at(out_c, float(k + 1) * STEP_H)
			var te := oc + (q + gain) / ua
			t = te + (t - te) * exp(-STEP_H / (tau * kx))
			lo = minf(lo, t)
		mins.append(lo)
	return mins


## Every choice, in order. The job's total is set for all of them.
static func run_all(choices: Array, opts: Dictionary, job: Job = null) -> Array:
	var hours := float(_opt(opts, "hours", WEEK_H))
	if job != null:
		job.total = int(round(hours / STEP_H)) * maxi(choices.size(), 1)
		job.done = 0
	var out: Array = []
	for ch: Dictionary in choices:
		var r := run(ch, opts, job)
		out.append(r)
		if bool(r.get("cancelled", false)):
			break
	if job != null:
		job.finished = true
	return out


## The person's part, in words, beside the result.
static func behaviour_words(r: Dictionary, opts: Dictionary) -> String:
	var parts: Array = []
	var kind := str(r["kind"])
	var alt := str(r["alternate"])
	var react := maxf(float(_opt(opts, "react_h", REACT_H)), 0.0)
	if alt == "generator" and ["interlock", "manual"].has(kind):
		parts.append("someone starts the generator and switches the house over %d min after the power goes, and back %d min after it returns"
			% [int(round(react * 60.0)), int(round(react * 60.0))])
		if bool(_opt(opts, "shed", true)):
			parts.append("they switch off the circuits not marked for backup")
	elif alt == "generator":
		parts.append("the switch starts the generator and moves the house over by itself")
	elif alt == "battery":
		parts.append("the battery carries its circuits the moment the power goes")
	if alt == "generator":
		match str(_opt(opts, "refuel", "when_low")):
			"when_low":
				parts.append("they refuel when the tank is down to %d %%" % int(round(REFUEL_LOW * 100.0)))
			"every":
				parts.append("they refuel every %d h" % int(round(float(_opt(opts, "refuel_every_h", 8.0)))))
			"none":
				parts.append("nobody refuels")
	if parts.is_empty():
		return "Nobody does anything: there is no backup."
	var s := "; ".join(parts)
	return s.substr(0, 1).to_upper() + s.substr(1) + "."


## What limits this choice, in words. No score: what happened and why.
static func limit_words(r: Dictionary, spec: Dictionary, opts: Dictionary) -> String:
	var alt := str(r["alternate"])
	var o_h := float(_opt(opts, "outage_h", OUTAGE_H))
	match alt:
		"none":
			return "With no power the furnace cannot run: the house cools for the whole %d h outage." % int(round(o_h))
		"generator":
			if float(r["dry_at_h"]) >= 0.0:
				return "The generator ran dry %d h into the week; with nobody to refuel, the heat stops then." % int(round(float(r["dry_at_h"])))
			if not (r["overloads"] as Array).is_empty():
				return "The load was more than the generator could carry (%d times); its breaker opened." % (r["overloads"] as Array).size()
			return "It kept up for the whole outage on %.1f L of fuel (%d refuels)." % [float(r["fuel_l"]), int(r["refuels"])]
		"battery":
			if float(r["battery_empty_at_h"]) >= 0.0:
				var from := float(_opt(opts, "outage_from_h", OUTAGE_FROM_H))
				return "The battery ran down %d h into the outage; its circuits went dark after that." % int(round(float(r["battery_empty_at_h"]) - from))
			if not (r["overloads"] as Array).is_empty():
				return "The load was more than the battery's inverter could carry (%d times)." % (r["overloads"] as Array).size()
			var kwh := float((spec["battery"] as Dictionary)["kwh"])
			return "It lasted the whole outage, down to %.1f of %.1f kWh." % [float(r["min_soc_kwh"]), kwh]
	return ""


## The week to run: the site's coldest seven days (WorstWeek's coldest snap) as an hourly series,
## with one more hour on the end. `year_c` is the year's hourly temperature (8760 or 8784).
## {out_c, doy0, month, day, mean_c} or {} with too little data.
static func coldest_week(year_c: PackedFloat32Array) -> Dictionary:
	var w := WorstWeek.rank({"temperature_2m": year_c}).get("coldest_snap", {}) as Dictionary
	if w.is_empty():
		return {}
	var h0 := int(w["doy0"]) * 24
	var out := PackedFloat32Array()
	for i in WEEK_H + 1:
		out.append(float(year_c[mini(h0 + i, year_c.size() - 1)]))
	return {"out_c": out, "doy0": int(w["doy0"]), "month": int(w["month"]), "day": int(w["day"]),
		"mean_c": float(w["score"])}


## A cold week when there is no weather: -5 C, 3 C warmer by mid-afternoon. An estimate.
static func estimate_week() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for i in WEEK_H + 1:
		out.append(-5.0 + 3.0 * maxf(0.0, sin((float(i % 24) - 8.0) / 12.0 * PI)))
	return out


## A hash of every number the results show (for "three runs in any order give the same").
static func digest(results: Array) -> String:
	var rows: Array = []
	for r: Dictionary in results:
		var t: Array = []
		for v: float in (r.get("temps", PackedFloat32Array()) as PackedFloat32Array):
			t.append(snappedf(v, 0.001))
		rows.append([r["id"], snappedf(float(r["min_c"]), 0.0001), snappedf(float(r["below15_h"]), 0.001),
			snappedf(float(r["no_heat_h"]), 0.001), snappedf(float(r["fuel_l"]), 0.001), int(r["refuels"]),
			snappedf(float(r["peak_w"]), 0.1), (r["overloads"] as Array).size(), int(r["trips"]), r["stayed_on"], t])
	return str(JSON.stringify(rows).hash())
