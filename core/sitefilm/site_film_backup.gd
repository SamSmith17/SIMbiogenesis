class_name SiteFilmBackup
extends RefCounted
## The site report film's power cut, three ways: nothing, a portable battery behind a transfer
## switch, and the same battery with a generator. Pure. The house is stepped by HousePowerModel;
## the battery + generator pair is worked out here, on the same loads (the model knows only one
## backup source at a time). Every number that is not the site's own is an estimate.

const HOURS := 78.0
const OUT_FROM := 6.0             ## the grid goes at hour 6 of the run
const OUT_H := 72.0
const STEP_H := 1.0 / 60.0
const EVERY := 5                  ## one kept sample per this many steps
const L_PER_GAL := 3.785411784
const START_HOD := 12.0           ## the run starts at noon: the power fails at 6 pm

## The portable battery (a large home power station, a sample).
const BATTERY := {"kwh": 6.0, "floor": 0.10, "idle_w": 40.0, "charge_w": 1800.0, "eff": 0.95}
const START_AT := 0.20            ## the generator is started each time the battery is down to this
const STOP_AT := 0.95             ## and stopped when it is back up to this
const CHARGE_SLOW := 3.0          ## film: a charging hour lasts this many times another hour

## A sample house's backed-up circuits (watts are typical nameplate figures).
const CIRCUITS := [
	{"id": "furnace", "amps": 15.0, "poles": 1, "backup": true, "loads": []},
	{"id": "fridge", "amps": 20.0, "poles": 1, "backup": true,
		"loads": [{"watts": 150.0, "surge_x": 4.0, "use": "duty", "duty": 0.4}]},
	{"id": "lights", "amps": 15.0, "poles": 1, "backup": true,
		"loads": [{"watts": 180.0, "surge_x": 1.0, "use": "hours", "hours": [16.5, 23.0]},
			{"watts": 120.0, "surge_x": 1.0, "use": "hours", "hours": [6.5, 8.5]}]},
	{"id": "internet", "amps": 15.0, "poles": 1, "backup": true,
		"loads": [{"watts": 60.0, "surge_x": 1.0, "use": "always"}]},
]


static func sample_spec() -> Dictionary:
	var s := HousePowerModel.default_spec()
	s["circuits"] = CIRCUITS.duplicate(true)
	s["furnace"] = {"circuit": "furnace", "input_btuh": 60000.0, "efficiency": 0.8, "run_w": 500.0, "surge_x": 3.0}
	return HousePowerModel.resolve_spec(s)


## The house's own spec when it has a furnace and circuits, else the sample.
static func spec_or_sample(own: Dictionary) -> Dictionary:
	if own.is_empty() or (own.get("circuits", []) as Array).is_empty() or (own.get("furnace", {}) as Dictionary).is_empty():
		return sample_spec()
	var s := HousePowerModel.resolve_spec(own)
	HouseOutageTest._ensure_backed(s)
	return s


static func grid_up(h: float) -> bool:
	return h < OUT_FROM or h >= OUT_FROM + OUT_H


## {none, battery, tandem}, each {temp, on, gen, fuel_l (used so far), soc, load_w} packed per
## sample of STEP_H * EVERY hours, plus gen_h, fuel_used_l, min_c, starts.
static func run(own_spec: Dictionary, out_c: PackedFloat32Array) -> Dictionary:
	var spec := spec_or_sample(own_spec)
	var none := spec.duplicate(true)
	(none["transfer"] as Dictionary)["kind"] = "none"
	none["alternate"] = "none"
	var bat := spec.duplicate(true)
	(bat["transfer"] as Dictionary).merge({"kind": "backup_panel", "scope": "circuits"}, true)
	bat["alternate"] = "battery"
	bat["battery"] = {"kwh": BATTERY["kwh"], "floor": BATTERY["floor"], "inverter_w": 7000.0, "surge_w": 14000.0,
		"idle_w": BATTERY["idle_w"], "charge_w": BATTERY["charge_w"]}
	# the pair: the house only ever sees a battery that is never empty; _pair says how it stays so
	var pair := spec.duplicate(true)
	(pair["transfer"] as Dictionary).merge({"kind": "backup_panel", "scope": "circuits"}, true)
	pair["alternate"] = "battery"
	pair["battery"] = {"kwh": 1.0e6, "floor": 0.1, "inverter_w": 7000.0, "surge_w": 14000.0, "idle_w": 0.0, "charge_w": 0.0}
	pair["inlet_w"] = 0.0
	var out := {"none": _drive(none, out_c), "battery": _drive(bat, out_c)}
	out["battery"]["cap_kwh"] = float(BATTERY["kwh"])
	out["tandem"] = _pair(_drive(pair, out_c), HouseOutageTest.SAMPLE_GENERATOR)
	out["out_c"] = out_c
	return out


static func _drive(spec: Dictionary, out_c: PackedFloat32Array) -> Dictionary:
	var st := HousePowerModel.initial_state(spec, START_HOD)
	var temp := PackedFloat32Array()
	var on := PackedByteArray()
	var genr := PackedByteArray()
	var socs := PackedFloat32Array()
	var load_w := PackedFloat32Array()
	var heat_h := 0.0                 # hours of the cut with the furnace fed
	var min_c := 99.0
	var furn := str((spec["furnace"] as Dictionary).get("circuit", ""))
	var fi := 0
	for i in (spec["circuits"] as Array).size():
		if str(spec["circuits"][i]["id"]) == furn:
			fi = i
	var sum_w := 0.0
	for k in int(round(HOURS / STEP_H)):
		var rel := float(k + 1) * STEP_H
		var h := START_HOD + rel
		var up := grid_up(rel - STEP_H * 0.5)
		var smp: Dictionary = HousePowerModel.step(spec, st, {"h": h, "utility_up": up,
			"outdoor_c": HouseOutageTest.outdoor_at(out_c, rel), "ops": []}, STEP_H, false)["sample"]
		var fed := str(smp["src"]).substr(fi, 1) != "n"
		heat_h += STEP_H if fed and not up else 0.0
		min_c = minf(min_c, float(smp["temp_c"]))
		sum_w += float(smp["total_w"])
		if k % EVERY == EVERY - 1:
			temp.append(float(smp["temp_c"]))
			on.append(1 if fed else 0)
			genr.append(0)
			socs.append(float(smp["soc_kwh"]))
			load_w.append(sum_w / float(EVERY))
			sum_w = 0.0
	return {"temp": temp, "on": on, "gen": genr, "soc": socs, "load_w": load_w, "heat_h": heat_h, "min_c": min_c}


## The battery carries the house silently. The generator is started each time the battery is
## down to START_AT and runs until it is up to STOP_AT, feeding the house and the charger. The
## charger takes what a wall socket gives, so a charge takes a few hours.
static func _pair(base: Dictionary, g: Dictionary) -> Dictionary:
	var dt := STEP_H * float(EVERY)
	var cap := float(BATTERY["kwh"])
	var soc := cap
	var run_g := false
	var genr := PackedByteArray()
	var fuel := PackedFloat32Array()
	var socs := PackedFloat32Array()
	var began := PackedFloat32Array()     # charge (0..1) at every start
	var ended := PackedFloat32Array()     # and at every stop
	var used := 0.0
	var gen_h := 0.0
	var lw: PackedFloat32Array = base["load_w"]
	var lowest := cap
	for i in lw.size():
		var rel := (float(i) + 0.5) * dt
		var up := grid_up(rel)
		var out_kw := 0.0 if up else (lw[i] + float(BATTERY["idle_w"])) / 1000.0
		if up:
			run_g = false
		elif not run_g and soc <= cap * START_AT:
			run_g = true
			began.append(soc / cap)
		elif run_g and soc >= cap * STOP_AT:
			run_g = false
			ended.append(soc / cap)
		if run_g:
			var ch := float(BATTERY["charge_w"])
			soc = minf(soc + ch / 1000.0 * dt * float(BATTERY["eff"]), cap)
			used += HousePowerModel.burn_lph(g, lw[i] + ch) * dt
			gen_h += dt
		else:
			soc = maxf(soc - out_kw / float(BATTERY["eff"]) * dt, 0.0)
		lowest = minf(lowest, soc)
		genr.append(1 if run_g else 0)
		fuel.append(used)
		socs.append(soc)
	var r := base.duplicate()
	r.merge({"gen": genr, "fuel_l": fuel, "soc": socs, "gen_h": gen_h, "fuel_used_l": used, "began": began, "ended": ended,
		"starts": began.size(), "min_soc_kwh": lowest, "cap_kwh": cap}, true)
	return r


## The run's hours against film time, 0..1 to 0..1: steady, but slower while the generator
## charges the battery, so a charge can be watched. `gen` = the run's own flags.
static func pace(gen: PackedByteArray, from_h: float, to_h: float) -> PackedFloat32Array:
	var dt := STEP_H * float(EVERY)
	var n := maxi(int(round((to_h - from_h) / dt)), 1)
	var acc := PackedFloat32Array([0.0])
	for k in n:
		var i := int((from_h + (float(k) + 0.5) * dt) / dt)
		# eased over half an hour either side
		var near := 0.0
		for j in range(-6, 7):
			near += float(gen[clampi(i + j, 0, gen.size() - 1)]) / 13.0
		acc.append(acc[k] + 1.0 + (CHARGE_SLOW - 1.0) * near)
	for k in acc.size():
		acc[k] /= acc[-1] if k < acc.size() - 1 else 1.0
	acc[-1] = 1.0
	return acc


## The hour at film share `u` (0..1) of a pace() table.
static func paced_hour(table: PackedFloat32Array, from_h: float, to_h: float, u: float) -> float:
	var i := clampi(table.bsearch(clampf(u, 0.0, 1.0)), 1, table.size() - 1)
	var w := (clampf(u, 0.0, 1.0) - table[i - 1]) / maxf(table[i] - table[i - 1], 1e-9)
	return lerpf(from_h, to_h, (float(i - 1) + clampf(w, 0.0, 1.0)) / float(table.size() - 1))


## A packed series read at hour `h` of the run (straight between samples).
static func at(series: PackedFloat32Array, h: float) -> float:
	if series.is_empty():
		return 0.0
	var x := clampf(h / (STEP_H * float(EVERY)) - 1.0, 0.0, float(series.size() - 1))
	var i := int(x)
	return lerpf(series[i], series[mini(i + 1, series.size() - 1)], x - float(i))


static func flag(series: PackedByteArray, h: float) -> bool:
	return not series.is_empty() and series[clampi(int(h / (STEP_H * float(EVERY))), 0, series.size() - 1)] > 0
