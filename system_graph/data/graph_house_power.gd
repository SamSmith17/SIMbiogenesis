class_name GraphHousePower
extends RefCounted
## A house's power on the graph (F-061 P4a): reads a house group's plan and graph into a
## HousePowerModel spec, and maps a HousePowerTimeline sample back onto graph items.
## Pure over a GraphModel and the house plan: no nodes, no autoloads.
##
## A house runs its own power only when its plan's service is on (`doc.service.on`). Then
## its group is a power island of kind "house" (`power_island: true`, `power_island_kind:
## "house"`, stamped by HouseServices.sync) and the site's AC walk stops at its door: the
## house draws from the utility or its backup, never from the site's inverter.
##
## Spec circuits come from the plan's panel (LoadCenter's breakers for poles and backup),
## each with the loads reached from its breaker on the graph. A load counts at its rated
## watts while the player has it on (`requested_state` not "off"): its proxy turns
## `current_state` off when the house cuts its power, so reading that would feed back.

const KIND_HOUSE := "house"


## Whether a group compound is a house's power island.
static func is_house_island(item: Dictionary) -> bool:
	var sp: Dictionary = item.get("specs", {}) as Dictionary
	return bool(sp.get("power_island", false)) and str(sp.get("power_island_kind", "")) == KIND_HOUSE


## Every house island: [{group, house_id, scope}]. [] in a world with none (the fast path).
static func houses(model: GraphModel) -> Array:
	var out: Array = []
	if model == null:
		return out
	for it: Dictionary in model.items:
		if str(it.get("type", "")) != "compound" or not is_house_island(it):
			continue
		var sp: Dictionary = it.get("specs", {}) as Dictionary
		out.append({"group": str(it.get("id", "")), "house_id": str(sp.get(HouseServices.KEY_GROUP, "")),
			"scope": str(it.get("child_scope_id", ""))})
	return out


## Every scope inside a house island -> the group's id. {} with no house (callers test
## `is_empty()` first, so a world with no house pays nothing).
static func house_scopes(model: GraphModel) -> Dictionary:
	var all := GraphSystems.island_scopes(model)
	if all.is_empty():
		return {}
	var out := {}
	for s: String in all:
		var gid := str(all[s])
		if is_house_island(model.get_item(gid)):
			out[s] = gid
	return out


static func _rated_w(specs: Dictionary) -> float:
	for k: String in ["avg_watts", "watts", "rated_watts", "max_watts"]:
		var w := float(specs.get(k, 0.0))
		if w > 0.0:
			return w
	return 0.0


static func _wanted_on(item: Dictionary) -> bool:
	var sp: Dictionary = item.get("specs", {}) as Dictionary
	var is_on_v: Variant = item.get("is_on", null)
	if is_on_v != null and not bool(is_on_v):
		return false
	return str(sp.get("requested_state", "on")).to_lower() != "off"


## The spec a house's timeline runs on, and how its items map to circuits:
## {spec, breaker_of {circuit id: breaker item id}, circuit_of {load item id: circuit id},
##  loads [item ids], key (a hash of everything the timeline depends on)}.
static func build(model: GraphModel, group_id: String, doc: Dictionary, flat: Array = []) -> Dictionary:
	var grp := model.get_item(group_id)
	var house_id := str((grp.get("specs", {}) as Dictionary).get(HouseServices.KEY_GROUP, ""))
	var scope := str(grp.get("child_scope_id", ""))
	var svc := HouseBackupParts.of(doc)
	var idx := HouseServices.index(model, house_id)
	var cc_items: Dictionary = idx["circuits"]
	if flat.is_empty():
		flat = GraphNesting.flat_connections_cached(model)
	# AC edges inside the house, both ways
	var adj := {}
	for c: Dictionary in flat:
		var pol := str(c.get("polarity", ""))
		if not ["ac", "load", "ac_240"].has(pol):
			continue
		var a := str(c.get("source_item_id", ""))
		var b := str(c.get("target_item_id", ""))
		if not adj.has(a):
			adj[a] = []
		adj[a].append(b)
		if not adj.has(b):
			adj[b] = []
		adj[b].append(a)
	var circuits: Array = []
	var breaker_of := {}
	var circuit_of := {}
	var loads: Array = []
	var furnace := {}
	for e: Dictionary in HouseFixtures.of_kind(doc, "panel"):
		var panel: Dictionary = e["fx"]
		var lc := LoadCenter.of(panel)
		var panel_item := str((idx["fixtures"] as Dictionary).get(str(panel["id"]), ""))
		var row_of := {}
		for b: Dictionary in lc.get("breakers", []):
			row_of[str(b.get("circuit", ""))] = b
		for c_v: Variant in panel.get("circuits", []):
			var c: Dictionary = c_v
			var cid := str(c["id"])
			var br: Dictionary = row_of.get(cid, {})
			var amps := float(c.get("amps", br.get("amps", HouseFixtures.DEFAULT_AMPS)))
			var poles := int(br.get("poles", 2 if float(c.get("volts", 120.0)) >= 200.0 else 1))
			var row := {"id": cid, "amps": amps, "poles": poles, "backup": bool(br.get("backup", c.get("backup", false))),
				"loads": []}
			var bid := str(cc_items.get(cid, ""))
			if bid != "":
				breaker_of[cid] = bid
				# loads reached from this breaker, not crossing another breaker or the panel
				var seen := {bid: true}
				var queue: Array = (adj.get(bid, []) as Array).duplicate()
				while not queue.is_empty():
					var nid := str(queue.pop_front())
					if seen.has(nid):
						continue
					seen[nid] = true
					var it := model.get_item(nid)
					if it.is_empty() or str(it.get("scope_id", "")) != scope:
						continue
					var ty := str(it.get("type", ""))
					# another circuit's breaker or the panel ends the circuit; a light switch
					# (an acbreaker with no circuit of its own) passes on
					if nid == panel_item or str((it.get("specs", {}) as Dictionary).get(HouseServices.KEY_CIRCUIT, "")) != "":
						continue
					if GraphAcLoad.LOAD_TYPES.has(ty):
						var isp: Dictionary = it.get("specs", {}) as Dictionary
						if bool(isp.get("house_furnace", false)) and not circuit_of.has(nid):
							# the model runs a furnace by its thermostat; it needs gas too
							circuit_of[nid] = cid
							loads.append(nid)
							if _wanted_on(it) and furnace.is_empty():
								var fsv: Dictionary = svc["furnace"]
								# the service record (the Heat rows) is what the furnace is
								furnace = {"circuit": cid, "item": nid, "input_btuh": float(fsv["input_btuh"]),
									"efficiency": float(fsv["efficiency"]), "run_w": float(fsv["run_w"]),
									"surge_x": float(fsv["surge_x"])}
						elif not circuit_of.has(nid):
							circuit_of[nid] = cid
							loads.append(nid)
							if _wanted_on(it):
								var w := _rated_w(it.get("specs", {}) as Dictionary)
								if w > 0.0:
									(row["loads"] as Array).append({"watts": w, "surge_x": maxf(float((it.get("specs", {}) as Dictionary).get("surge_x", 1.0)), 1.0)})
					if GraphAcLoad.PASS_THROUGH_TYPES.has(ty) or GraphAcLoad.LOAD_TYPES.has(ty):
						for nb: Variant in adj.get(nid, []):
							queue.append(str(nb))
			# typed loads on the circuit row (P1's directory) count too
			for ld: Variant in c.get("loads", []):
				if ld is Dictionary and str((ld as Dictionary).get("item", "")) == "":
					(row["loads"] as Array).append((ld as Dictionary).duplicate(true))
			circuits.append(row)
	var tr: Dictionary = svc["transfer"]
	var g: Dictionary = svc["generator"]
	var alt := str(svc.get("alternate", "generator"))
	if str(tr["kind"]) == "none":
		alt = "none"
	var tr_s := {"kind": str(tr["kind"]), "scope": str(tr.get("scope", "whole")), "amps": float(tr.get("amps", 30.0))}
	for k: String in HouseBackupParts.AUTO_DELAYS:
		tr_s[k] = float(tr.get(k, HouseBackupParts.AUTO_DELAYS[k]))
	if str(tr["kind"]) == "backup_panel":
		tr_s["scope"] = "circuits"
	var spec := {"circuits": circuits,
		"transfer": tr_s,
		"alternate": alt,
		"battery": (svc.get("battery", HouseBackupParts.BATTERY) as Dictionary).duplicate(true),
		"generator": {"run_w": float(g.get("run_w", 7000.0)), "surge_w": float(g.get("surge_w", 8750.0)),
			"fuel": str(g.get("fuel", "gasoline")), "tank_l": float(g.get("tank_l", 25.0))},
		"inlet_w": float(tr.get("amps", 30.0)) * 240.0, "furnace": furnace,
		"thermal": (svc["thermal"] as Dictionary).duplicate(true),
		# no gas comes into the house = a furnace that cannot light
		"gas": str(svc["gas"]) if not HouseFixtures.of_kind(doc, "gas_entry").is_empty() else "none"}
	return {"spec": spec, "breaker_of": breaker_of, "circuit_of": circuit_of, "loads": loads,
		"key": JSON.stringify(spec).hash()}


## What a sample means for the graph: {load item id: AC up}. Every load in the house's
## scope is listed (one not on any circuit runs while the utility is up).
static func item_ac(info: Dictionary, sample: Dictionary, timeline: HousePowerTimeline) -> Dictionary:
	var out := {}
	if sample.is_empty():
		return out
	var live := timeline.live_circuits(sample)
	var cof: Dictionary = info["circuit_of"]
	for lid: String in info["loads"]:
		out[lid] = live.has(str(cof.get(lid, "")))
	return out


# --- P4b: what the player may do, and what the card says ---------------------------------------

## Words for each generator state.
const GEN_WORDS := {"off": "Generator off", "starting": "Generator starting", "warming": "Generator warming up",
	"running": "Generator running", "cooling": "Generator cooling down",
	"tripped": "Generator overloaded: take some load off and reset it", "empty": "Generator out of fuel"}
const GEN_RUNNING := ["starting", "warming", "running", "cooling", "tripped"]


## Why an op cannot be done now ("" = it can). `spec` is the timeline's resolved spec,
## `smp` its sample now. Ops: transfer (arg utility | off | alternate), gen_start,
## gen_stop, refuel, gen_reset, breaker ({id, closed}).
static func check_op(spec: Dictionary, smp: Dictionary, op: String, arg: Variant = null) -> String:
	var kind := str((spec.get("transfer", {}) as Dictionary).get("kind", "none"))
	var alt := str(spec.get("alternate", "none"))
	var gen := str(smp.get("gen", "off"))
	var g: Dictionary = spec.get("generator", {}) as Dictionary
	match op:
		"transfer":
			if kind == "none":
				return "There is no transfer switch or interlock"
			if HouseTransfer.is_automatic(kind):
				return "The automatic switch moves by itself"
			var pos := HouseTransfer.clean_pos(str(arg))
			if pos == str(smp.get("pos", "utility")):
				return ""
			if kind == "interlock" and pos == "alternate" and not bool(smp.get("main_open", false)):
				return "Turn off the main breaker first"
		"gen_start":
			if alt != "generator":
				return "There is no generator"
			if float(smp.get("fuel_l", 0.0)) <= 0.0:
				return "The generator is out of fuel"
			if GEN_RUNNING.has(gen) and gen != "cooling" and gen != "tripped":
				return "The generator is already running"
		"gen_stop":
			if not GEN_RUNNING.has(gen):
				return "The generator is not running"
		"refuel":
			if alt != "generator":
				return "There is no generator"
			if str(g.get("fuel", "gasoline")) == "gasoline" and GEN_RUNNING.has(gen):
				return "Stop the generator before refuelling it with gasoline"
			if float(smp.get("fuel_l", 0.0)) >= float(g.get("tank_l", 25.0)) - 0.05:
				return "The tank is already full"
		"gen_reset":
			if gen != "tripped":
				return "The generator has not tripped"
		"breaker":
			var a: Dictionary = arg if arg is Dictionary else {}
			if str(a.get("id", "")) == "main" and bool(a.get("closed", true)) and kind == "interlock" \
					and str(smp.get("pos", "utility")) == "alternate":
				return "Move the interlock back to the utility first"
	return ""


## The Home power card's numbers and words from a sample:
## {utility, switch, generator, use, fuel, hours (NAN when not burning), on_alt, use_w,
##  avail_w, circuits [{id, on, src}]}.
static func status(spec: Dictionary, smp: Dictionary, live: Dictionary) -> Dictionary:
	var out := {}
	if smp.is_empty():
		return out
	var kind := str((spec.get("transfer", {}) as Dictionary).get("kind", "none"))
	var alt := str(spec.get("alternate", "none"))
	var pos := str(smp.get("pos", "utility"))
	var u := bool(smp.get("u", true))
	out["utility"] = "Utility power: on" if u else "Utility power: out"
	var alt_word := "battery" if alt == "battery" else "generator"
	if kind == "none":
		out["switch"] = "No transfer switch"
	else:
		var where := {"utility": "on the utility", "off": "off", "alternate": "on the " + alt_word}
		var what := str({"interlock": "Interlock", "automatic": "Automatic transfer switch",
			"backup_panel": "Backup panel"}.get(kind, "Transfer switch"))
		out["switch"] = "%s: %s" % [what, str(where.get(pos, pos))]
	if bool(smp.get("main_open", false)):
		out["switch"] = str(out["switch"]) + ", main breaker off"
	var gen := str(smp.get("gen", "off"))
	out["generator"] = str(GEN_WORDS.get(gen, gen)) if alt == "generator" else ""
	var util_w := float(smp.get("util_w", 0.0))
	var alt_w := float(smp.get("alt_w", 0.0))
	var on_alt := pos == "alternate" and alt_w > 0.0
	var avail := float(HousePowerModel.alt_limit(spec)[0])
	out["on_alt"] = on_alt
	out["use_w"] = util_w + alt_w
	out["avail_w"] = avail
	if on_alt:
		out["use"] = "Using %s W of %s W" % [UiText.thousands(int(roundf(alt_w))), UiText.thousands(int(roundf(avail)))]
	elif u:
		out["use"] = "Using %s W from the utility" % UiText.thousands(int(roundf(util_w)))
	else:
		out["use"] = "No power in the house"
	var fuel := float(smp.get("fuel_l", 0.0))
	var tank := float((spec.get("generator", {}) as Dictionary).get("tank_l", 25.0))
	out["hours"] = NAN
	if alt == "generator":
		var t := "Fuel %.1f of %.0f L" % [fuel, tank]
		if GEN_RUNNING.has(gen) and fuel > 0.0:
			var lph := HousePowerModel.burn_lph(spec["generator"], alt_w)
			if lph > 0.0:
				out["hours"] = fuel / lph
				t += ", about %.1f h at this rate" % (fuel / lph)
		out["fuel"] = t
	elif alt == "battery":
		# the battery's charge: kWh above its floor, and how long that lasts at this draw
		var b: Dictionary = spec.get("battery", HouseBackupParts.BATTERY)
		var cap := float(b.get("kwh", 10.0))
		var flo := cap * float(b.get("floor", 0.1))
		var soc := float(smp.get("soc_kwh", cap))
		var pct := int(roundf(100.0 * soc / maxf(cap, 0.001)))
		var bat := str(smp.get("bat", "standby"))
		var t := "Battery %d %% (%.1f of %.1f kWh)" % [pct, soc, cap]
		match bat:
			"charging":
				t += ", charging"
			"empty":
				t += ", empty: it keeps the last %.1f kWh back" % flo
			"overload":
				t += ", off: more than its inverter can carry"
		var draw := alt_w + float(b.get("idle_w", 0.0))
		if bat == "discharging" and draw > 0.0:
			var hrs := (soc - flo) * HousePowerModel.BAT_EFF * 1000.0 / draw
			out["hours"] = hrs
			t += ", about %.1f h at this rate" % hrs
		out["fuel"] = t
	else:
		out["fuel"] = ""
	var rows: Array = []
	for c: Dictionary in spec.get("circuits", []):
		var cid := str(c["id"])
		rows.append({"id": cid, "on": live.has(cid), "src": str(live.get(cid, ""))})
	out["circuits"] = rows
	_heat_status(out, spec, smp)
	return out


const FURN_WORDS := {"idle": "Furnace: ready, not calling for heat", "heating": "Furnace: heating",
	"no_power": "Furnace: no heat, its blower has no power", "no_gas": "Furnace: no heat, no gas",
	"off": "Furnace: switched off"}
const COLD_C := 10.0    ## where the readout counts down to: a cold house, not yet a frozen one [E]


## The heat lines of the Home power card: furnace, inside temperature, how long without heat
## and until COLD_C. `lost_h` = HousePowerTimeline.heat_lost_since (NAN while it can heat).
static func _heat_status(out: Dictionary, spec: Dictionary, smp: Dictionary, lost_h: float = NAN) -> void:
	var furn: Dictionary = spec.get("furnace", {})
	var temp := float(smp.get("temp_c", NAN))
	var outc := float(smp.get("out_c", NAN))
	out["temp_c"] = temp
	if furn.is_empty():
		out["furnace"] = "No furnace in the house"
		out["inside"] = ""
		out["cold"] = ""
		return
	var st := str(smp.get("furnace", "idle"))
	out["furnace"] = str(FURN_WORDS.get(st, st))
	out["inside"] = "Inside %.1f °C, outside %.1f °C" % [temp, outc] if not is_nan(temp) else ""
	out["cold"] = ""
	out["no_heat"] = st in ["no_power", "no_gas"]
	if not bool(out["no_heat"]) or is_nan(temp) or is_nan(outc):
		return
	var th: Dictionary = spec.get("thermal", HouseThermal.DEFAULT)
	var since := ""
	if not is_nan(lost_h):
		since = "No heat for %s. " % UiText.duration(maxf(float(smp.get("h", lost_h)) - lost_h, 0.0))
	if temp <= COLD_C:
		out["cold"] = since + "Below %d °C. %s" % [int(COLD_C), HouseThermal.PIPES_NOTE]
		return
	var r := HouseThermal.hours_range(temp, COLD_C, outc, 0.0, th)
	out["cold"] = since + "Down to %d °C in %s. %s" % [int(COLD_C), HouseThermal.range_words(r), HouseThermal.PIPES_NOTE]


## status() with the timeline at hand, so the card can say how long the house has gone
## without heat.
static func status_of(spec: Dictionary, smp: Dictionary, live: Dictionary, tl: HousePowerTimeline) -> Dictionary:
	var out := status(spec, smp, live)
	if tl != null and not smp.is_empty():
		var h := float(smp.get("h", 0.0))
		_heat_status(out, spec, smp, tl.heat_lost_since(h))
		if not (spec.get("furnace", {}) as Dictionary).is_empty() and str(spec.get("gas", "none")) != "none":
			var kwh := tl.gas_kwh_between(maxf(h - 24.0, tl.t0), h)
			var span := minf(24.0, h - tl.t0)
			if span >= 1.0:
				out["inside"] = str(out.get("inside", "")) + ". Gas over the last %s: %s cu ft" % [
					UiText.duration(span), UiText.thousands(int(roundf(HouseThermal.cuft_of_kwh(kwh))))]
	return out


## The AC wires that join a house's group to anything outside it (the site's feed).
static func site_wires(model: GraphModel, group_id: String) -> Array:
	var out: Array = []
	if model == null:
		return out
	var grp := model.get_item(group_id)
	var scope := str(grp.get("child_scope_id", ""))
	for c: Dictionary in model.connections_for_item(group_id):
		var pol := str(c.get("polarity", ""))
		if not ["ac", "load", "ac_240"].has(pol):
			continue
		var other := str(c.get("target_item_id", "")) if str(c.get("source_item_id", "")) == group_id \
			else str(c.get("source_item_id", ""))
		if str(model.get_item(other).get("scope_id", "")) == scope:
			continue
		out.append(str(c.get("id", "")))
	return out


## A house's state carried onto a changed spec (a load switched, a circuit added): the
## generator, fuel, switch and temperature go on; each circuit keeps its breaker if it had one.
static func carry_state(st: Dictionary, spec_raw: Dictionary, h: float, old_spec: Dictionary = {}) -> Dictionary:
	var spec := HousePowerModel.resolve_spec(spec_raw)
	var fresh := HousePowerModel.initial_state(spec, h)
	if st.is_empty():
		return fresh
	var out := st.duplicate(true)
	# other gear (an interlock swapped for an automatic switch, a battery for a generator): the
	# switch, the generator and their timers start afresh; the house's warmth, the fuel left,
	# the battery's charge and the breakers carry on
	if not old_spec.is_empty() and (str((old_spec.get("transfer", {}) as Dictionary).get("kind", "")) \
			!= str((spec["transfer"] as Dictionary)["kind"]) or str(old_spec.get("alternate", "")) != str(spec["alternate"])):
		var keep := {}
		for k: String in ["temp_c", "fuel_l", "soc_kwh", "brk", "main", "calling", "setpoint_c"]:
			if out.has(k):
				keep[k] = out[k]
		out = fresh.duplicate(true)
		out.merge(keep, true)
	var old_brk: Dictionary = st.get("brk", {}) as Dictionary
	var brk := {}
	for c: Dictionary in spec["circuits"]:
		var cid := str(c["id"])
		brk[cid] = (old_brk[cid] as Dictionary).duplicate(true) if old_brk.get(cid) is Dictionary else (fresh["brk"] as Dictionary)[cid]
	out["brk"] = brk
	var tank := float((spec["generator"] as Dictionary)["tank_l"])
	out["fuel_l"] = clampf(float(out.get("fuel_l", tank)), 0.0, tank)
	out["h"] = h
	return out
