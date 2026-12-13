class_name SealedAtmosphere
extends RefCounted

## The cabin-air contract, running (F-053 slice 3b; plans/BIOSPHERE_CLOSURE_PLAN.md,
## "Cabin air contract"). A DELEGATE of ResourceFlowEngine: it registers one
## post-node pass and one plant growth modifier and does the gas work itself,
## so the engine's habitat / processor / plant code never learns about seals.
##
## Per step, for every active seal (a compound with specs.sealed_atmosphere.sealed,
## CabinAir.seals_of):
##   members' gases = CabinAir.unit_gases (cached) x CabinAir.basis_of
##       habitat -> occupants, plant -> biomass_kg_h, processor -> run fraction
##   + CabinAir.leak_kgph  ->  the three stores' net_rates (oxygen, carbon_dioxide,
##       cabin_humidity), humidity above saturation condensing to the glazing tank
##       or back to the soil, anything past a store's capacity vented (booked as
##       seal_vented_kgph: neither reliance nor failure)
##   + seal_hypoxic on member habitats (set under the floor, cleared at floor + 0.2 %)
##   + the compound's seal_* telemetry, which ClosureMetrics reads
##   + the CO2 growth factor members' beds are multiplied by.
## Wells (anywhere in the graph) also get specs.live_output_lph, this step's water.
##
## COST. A graph with no seal and no well pays one revision compare per step
## (and per plant for the modifier). With a seal: one cached multiply per member
## per step; CabinAir.unit_gases is solved only when the cache key moves (a model
## revision or a tracked input tank's make-up), never per step. The index is
## rebuilt on struct_rev / user_rev / item count; the view writes sim results
## inside GraphModel.sim_writing, so this does not happen every step (a bare
## selftest that does not bracket its writes rebuilds each step, which is correct
## but slower).
##
## Owner keeps the delegate alive: the engine holds only Callables, which do not
## count as a reference to a RefCounted. Attach with `SealedAtmosphere.attach_to`.

## Largest change of the CO2 growth factor from one step to the next (est). The
## factor is read from the PREVIOUS step's CO2 store (a one-step lag), and the
## slew clamp is what stops a fast-forward tick, where one step is many minutes
## of uptake, from ringing around the equilibrium: the factor can move 5 % per
## step however long the step is, so the loop gain is bounded by the clamp, not
## by dt.
const GROWTH_SLEW_PER_STEP := 0.05
## O2 below the floor sets seal_hypoxic; it clears at the floor + this (pct points).
const HYPOXIA_CLEAR_PCT := 0.2
## Cached unit_gases entries kept (a cap, not a tuning value).
const UNIT_CACHE_MAX := 256

const STORE_KINDS: Array = ["oxygen", "carbon_dioxide", "cabin_humidity"]
const SEAL_PREFIX := "seal_"

var _engine_ref: WeakRef = null
var _model_id := 0
var _k_struct := -1
var _k_user := -1
var _k_items := -1
var _have_index := false
var _active := false

var _seals: Array = []           # one record per active seal (see _build_seal)
var _by_member: Dictionary = {}  # plant / habitat item id -> seal record
var _wells: Array = []
var _watch: Array = []           # members fed from a tracked tank: their make-up is checked each step
var _units: Dictionary = {}      # CabinAir.unit_cache_key -> compiled unit
var _state: Dictionary = {}      # seal id -> {f_abs, f_val, hypoxic}
var _flagged: Dictionary = {}    # habitat id -> true while this delegate holds seal_hypoxic on it

## Counters for the selftests / perf probe.
var stats := {"rebuilds": 0, "unit_solves": 0, "steps": 0, "seal_steps": 0}


static func attach_to(engine: ResourceFlowEngine) -> SealedAtmosphere:
	var d := SealedAtmosphere.new()
	d.attach(engine)
	return d


func attach(engine: ResourceFlowEngine) -> void:
	_engine_ref = weakref(engine)
	engine.register_post_node_pass(_step)
	engine.register_plant_growth_modifier(_growth)


## True while the graph has an active seal (as of the last indexed revision).
func has_seals() -> bool:
	return not _seals.is_empty()


## The record the delegate holds for a seal id ({} when none); selftests read it.
func seal_record(seal_id: String) -> Dictionary:
	for rec: Dictionary in _seals:
		if str(rec["id"]) == seal_id:
			return rec
	return {}


## The growth factor the delegate last answered for a seal's beds (1 outside).
func growth_factor_of(seal_id: String) -> float:
	return float((_state.get(seal_id, {}) as Dictionary).get("f_val", 1.0))


# --- index ---------------------------------------------------------------------

## One revision compare. True when there is anything to do (a seal or a well).
func _ensure(model: GraphModel) -> bool:
	if model == null:
		return false
	if _have_index and model.get_instance_id() == _model_id and model.struct_rev == _k_struct \
			and model.user_rev == _k_user and model.items.size() == _k_items:
		return _active
	_rebuild(model)
	return _active


func _engine() -> ResourceFlowEngine:
	return _engine_ref.get_ref() as ResourceFlowEngine if _engine_ref != null else null


func _rebuild(model: GraphModel) -> void:
	stats["rebuilds"] = int(stats["rebuilds"]) + 1
	_model_id = model.get_instance_id()
	_k_struct = model.struct_rev
	_k_user = model.user_rev
	_k_items = model.items.size()
	_have_index = true
	_seals.clear()
	_by_member.clear()
	_wells.clear()
	_watch.clear()
	var found := CabinAir.seals_of(model)
	var wells: Array = []
	for it: Dictionary in model.items_of_type("processor"):
		if EnduranceGrade.is_well(it):
			wells.append(it)
	_active = not found.is_empty() or not wells.is_empty()
	if _units.size() > UNIT_CACHE_MAX:
		_units.clear()
	if not _active:
		_release_flags(model, {})
		_state.clear()
		return
	var idx := _conn_index(model)
	var live_ids := {}
	for s: Dictionary in found:
		var rec := _build_seal(model, s, idx)
		_seals.append(rec)
		live_ids[str(rec["id"])] = true
	for w: Dictionary in wells:
		_wells.append(_build_well(w, idx))
	# A seal that is gone (or unsealed) forgets its state; habitats it flagged
	# and no longer holds are released.
	for sid in _state.keys():
		if not live_ids.has(sid):
			_state.erase(sid)
	var held := {}
	for rec: Dictionary in _seals:
		for h: Dictionary in rec["habitats"]:
			held[str(h.get("id", ""))] = true
	_release_flags(model, held)


## {"to": {item id: [flat conns]}, "from": {item id: [flat conns]}}.
func _conn_index(model: GraphModel) -> Dictionary:
	var to: Dictionary = {}
	var from: Dictionary = {}
	for c_v in GraphNesting.flat_connections_cached(model):
		var c := c_v as Dictionary
		var t := str(c.get("target_item_id", ""))
		var s := str(c.get("source_item_id", ""))
		if not t.is_empty():
			if not to.has(t):
				to[t] = []
			(to[t] as Array).append(c)
		if not s.is_empty():
			if not from.has(s):
				from[s] = []
			(from[s] as Array).append(c)
	return {"to": to, "from": from}


func _build_seal(model: GraphModel, s: Dictionary, idx: Dictionary) -> Dictionary:
	var seal: Dictionary = s["seal"]
	var rec := {
		"id": str(s["id"]), "item": s["item"], "seal": seal,
		"caps": CabinAir.store_caps(seal),
		"store": {}, "glaze": "", "members": [], "habitats": [], "import_conns": [],
		"applied": null,
	}
	var store: Dictionary = rec["store"]
	for m: Dictionary in s["members"]:
		var ty := str(m.get("type", ""))
		var ms: Dictionary = m.get("specs", {}) as Dictionary
		if ty == "resource":
			var kind := ResourceKinds.normalize_kind(str(ms.get("resource_kind", "")))
			if kind in STORE_KINDS and not store.has(kind):
				store[kind] = m
			elif CabinAir.is_glazing_tank(m) and str(rec["glaze"]).is_empty():
				rec["glaze"] = str(m.get("id", ""))
		elif ty == "plant":
			_by_member[str(m.get("id", ""))] = rec
			var mem := _build_member(m, idx)
			if not mem.is_empty():
				(rec["members"] as Array).append(mem)
		elif ty == "processor":
			if str(ms.get("role", "")) == "habitat":
				(rec["habitats"] as Array).append(m)
			var pm := _build_member(m, idx)
			if not pm.is_empty():
				(rec["members"] as Array).append(pm)
	# Imports: processors wired into the seal's oxygen store that count as
	# imports (bottled oxygen). Their live flow is o2_import_kgph.
	if store.has("oxygen"):
		var o2_id := str((store["oxygen"] as Dictionary).get("id", ""))
		for c_v in (idx["to"] as Dictionary).get(o2_id, []):
			var c := c_v as Dictionary
			var src := model.get_item(str(c.get("source_item_id", "")))
			if str(src.get("type", "")) == "processor" \
					and bool((src.get("specs", {}) as Dictionary).get("counts_as_import", false)):
				(rec["import_conns"] as Array).append(str(c.get("id", "")))
	return rec


## A member's compiled unit gases and what scales them, or {} for one that
## exchanges nothing (most machines): it is skipped every step.
func _build_member(m: Dictionary, idx: Dictionary) -> Dictionary:
	var basis := CabinAir.basis_of(m)
	var tracked := _tracked_inputs(m, idx)
	var mus := {}
	var eng := _engine()
	for k in tracked.keys():
		mus[k] = _make_up_of(eng, str(tracked[k]))
	var u := _unit_for(m, mus)
	var mem := {"item": m, "id": str(m.get("id", "")), "basis": basis, "u": u,
		"tracked": tracked, "mus": mus, "ports": []}
	if basis == "run":
		mem["ports"] = _run_ports(m, idx)
	if not tracked.is_empty():
		_watch.append(mem)
	if bool(u["zero"]):
		return {}
	return mem


func _unit_for(m: Dictionary, mus: Dictionary) -> Dictionary:
	var key := CabinAir.unit_cache_key(m, mus)
	var u: Variant = _units.get(key)
	if u == null:
		stats["unit_solves"] = int(stats["unit_solves"]) + 1
		u = _compile(CabinAir.unit_gases(m, mus))
		_units[key] = u
	return u as Dictionary


static func _compile(unit: Dictionary) -> Dictionary:
	var g: Dictionary = unit.get("gases", {}) as Dictionary
	var trace := 0.0
	for v in (g.get("trace", {}) as Dictionary).values():
		trace += absf(float(v))
	var o2 := float(g.get("oxygen", 0.0))
	var co2 := float(g.get("carbon_dioxide", 0.0))
	var h2o := float(g.get("cabin_humidity", 0.0))
	var n2 := absf(float(g.get("n2", 0.0)))
	return {"o2": o2, "co2": co2, "h2o": h2o, "n2": n2, "trace": trace,
		"zero": o2 == 0.0 and co2 == 0.0 and h2o == 0.0 and n2 == 0.0 and trace == 0.0}


## {input kind: tank id} for the member's wired inputs that come from a TRACKED
## tank (their live make-up replaces the kind's default in the balance).
func _tracked_inputs(m: Dictionary, idx: Dictionary) -> Dictionary:
	var out := {}
	var ty := str(m.get("type", ""))
	var specs: Dictionary = m.get("specs", {}) as Dictionary
	var model: GraphModel = null
	var eng := _engine()
	if eng != null:
		model = eng.get("_model") as GraphModel
	if model == null:
		return out
	for c_v in (idx["to"] as Dictionary).get(str(m.get("id", "")), []):
		var c := c_v as Dictionary
		var src := model.get_item(str(c.get("source_item_id", "")))
		if str(src.get("type", "")) != "resource" \
				or not bool((src.get("specs", {}) as Dictionary).get("track_composition", false)):
			continue
		var th := str(c.get("target_handle_id", ""))
		var kind := ""
		if ty == "plant":
			if th == "nutrients_in":
				kind = "nutrients"
			elif th == "water_in":
				kind = "water"
		else:
			var inputs: Array = specs.get("inputs", []) as Array
			var i := -1
			if th.begins_with("res_in_"):
				i = int(th.substr(7))
			elif th == "input":
				i = 0
			if i >= 0 and i < inputs.size():
				kind = str((inputs[i] as Dictionary).get("kind", ""))
		if not kind.is_empty():
			out[kind] = str(src.get("id", ""))
	return out


func _make_up_of(eng: ResourceFlowEngine, tank_id: String) -> Dictionary:
	return eng.tank_make_up(tank_id) if eng != null else {}


## A processor's resource ports with their nameplate rates (per unit of run):
## [{ids: [flat conn ids], rate}]. Run fraction = the busiest port's live flow
## over its nameplate (the engine's own portion = rate x throughput x occupants).
func _run_ports(m: Dictionary, idx: Dictionary) -> Array:
	var ports: Array = []
	var specs: Dictionary = m.get("specs", {}) as Dictionary
	var inputs: Array = specs.get("inputs", []) as Array
	var outputs: Array = specs.get("outputs", []) as Array
	var mid := str(m.get("id", ""))
	var to_c: Array = (idx["to"] as Dictionary).get(mid, [])
	var from_c: Array = (idx["from"] as Dictionary).get(mid, [])
	var first_in := -1
	for i in inputs.size():
		var inp := inputs[i] as Dictionary
		if str(inp.get("kind", "")) in ["electric", "dc_electricity"] or float(inp.get("rate", 0.0)) <= 0.0:
			continue
		if first_in < 0:
			first_in = i
		var ids: Array = []
		for c_v in to_c:
			var th := str((c_v as Dictionary).get("target_handle_id", ""))
			if th == "res_in_%d" % i or (th == "input" and i == first_in):
				ids.append(str((c_v as Dictionary).get("id", "")))
		if not ids.is_empty():
			ports.append({"ids": ids, "rate": float(inp.get("rate", 0.0))})
	for j in outputs.size():
		var outp := outputs[j] as Dictionary
		if str(outp.get("kind", "")) == "dc_electricity" or float(outp.get("rate", 0.0)) <= 0.0:
			continue
		var ids2: Array = []
		for c_v in from_c:
			var sh := str((c_v as Dictionary).get("source_handle_id", ""))
			if sh == "res_out_%d" % j or (sh == "output" and j == 0 and outputs.size() == 1):
				ids2.append(str((c_v as Dictionary).get("id", "")))
		if not ids2.is_empty():
			ports.append({"ids": ids2, "rate": float(outp.get("rate", 0.0))})
	return ports


func _build_well(w: Dictionary, idx: Dictionary) -> Dictionary:
	var ports: Array = []
	var specs: Dictionary = w.get("specs", {}) as Dictionary
	var outputs: Array = specs.get("outputs", []) as Array
	var from_c: Array = (idx["from"] as Dictionary).get(str(w.get("id", "")), [])
	for j in outputs.size():
		var outp := outputs[j] as Dictionary
		if ResourceKinds.normalize_kind(str(outp.get("kind", ""))) != "water":
			continue
		var ids: Array = []
		for c_v in from_c:
			var sh := str((c_v as Dictionary).get("source_handle_id", ""))
			if sh == "res_out_%d" % j or (sh == "output" and j == 0 and outputs.size() == 1):
				ids.append(str((c_v as Dictionary).get("id", "")))
		ports.append(ids)
	return {"item": w, "id": str(w.get("id", "")), "ports": ports}


## Take seal_hypoxic off habitats this delegate flagged that no seal holds now.
func _release_flags(model: GraphModel, held: Dictionary) -> void:
	for hid in _flagged.keys():
		if held.has(hid):
			continue
		var it := model.get_item(str(hid))
		if not it.is_empty():
			var specs: Dictionary = it.get("specs", {}) as Dictionary
			if specs.has("seal_hypoxic"):
				specs.erase("seal_hypoxic")
				_commit(model, str(hid), specs)
		_flagged.erase(hid)


# --- the step --------------------------------------------------------------------

func _step(model: GraphModel, conn_flow: Dictionary, net_rates: Dictionary,
		dt_hours: float, abs_hours: float) -> void:
	if not _ensure(model) or dt_hours <= 1.0e-9:
		return
	stats["steps"] = int(stats["steps"]) + 1
	var eng := _engine()
	if eng == null:
		return
	if not _watch.is_empty():
		_refresh_make_ups(eng)
	for rec: Dictionary in _seals:
		_step_seal(model, eng, rec, conn_flow, net_rates, dt_hours, abs_hours)
	for w: Dictionary in _wells:
		_step_well(model, w, conn_flow)


## A tracked input tank's make-up moved: the member's gases are looked up again
## under the new cache key (solved only if that key is new).
func _refresh_make_ups(eng: ResourceFlowEngine) -> void:
	for mem: Dictionary in _watch:
		var tracked: Dictionary = mem["tracked"]
		var mus: Dictionary = mem["mus"]
		var changed := false
		for k in tracked.keys():
			var now := _make_up_of(eng, str(tracked[k]))
			if now != mus.get(k, {}):
				mus[k] = now
				changed = true
		if changed:
			mem["u"] = _unit_for(mem["item"] as Dictionary, mus)


func _scale_of(mem: Dictionary, conn_flow: Dictionary) -> float:
	var item: Dictionary = mem["item"]
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	match str(mem["basis"]):
		"occupant":
			return maxf(float(specs.get("occupants", 0.0)), 0.0)
		"kg_crop":
			return maxf(float(specs.get("biomass_kg_h", 0.0)), 0.0)
	# run: the machine must be running; then its busiest port against nameplate.
	if str(specs.get("node_state", "")) != GraphNodeState.RUNNING:
		return 0.0
	var run := 0.0
	for p: Dictionary in mem["ports"]:
		var rate := float(p["rate"])
		for cid in p["ids"]:
			var e: Variant = conn_flow.get(cid)
			if e is Dictionary:
				run = maxf(run, float((e as Dictionary).get("rate", 0.0)) / rate)
	return run


func _kg_of(eng: ResourceFlowEngine, store: Dictionary, abs_h: float) -> float:
	if store.is_empty():
		return -1.0
	var specs: Dictionary = store.get("specs", {}) as Dictionary
	var tl: ResourceTimeline = eng.get_timeline(str(store.get("id", "")))
	var lvl := float(specs.get("level", 0.0))
	if tl != null and not tl.is_empty():
		lvl = tl.level_at(abs_h)
	return clampf(lvl, 0.0, 1.0) * float(specs.get("capacity_qty", 0.0))


func _step_seal(model: GraphModel, eng: ResourceFlowEngine, rec: Dictionary, conn_flow: Dictionary,
		net_rates: Dictionary, dt: float, abs_h: float) -> void:
	var store: Dictionary = rec["store"]
	if not store.has("oxygen") or not store.has("carbon_dioxide"):
		return   # a seal whose stores were deleted has no air to run
	stats["seal_steps"] = int(stats["seal_steps"]) + 1
	var seal: Dictionary = rec["seal"]
	var caps: Dictionary = rec["caps"]
	var vol := float(seal["volume_m3"])
	var tc := float(seal["t_c"])
	var o2_item: Dictionary = store["oxygen"]
	var co2_item: Dictionary = store["carbon_dioxide"]
	var rh_item: Dictionary = store.get("cabin_humidity", {}) as Dictionary
	var o2_kg := _kg_of(eng, o2_item, abs_h)
	var co2_kg := _kg_of(eng, co2_item, abs_h)
	var rh_kg := _kg_of(eng, rh_item, abs_h)

	# Members: this step's gases.
	var o2_use := 0.0
	var o2_prod := 0.0
	var co2_prod := 0.0
	var co2_up := 0.0
	var h2o := 0.0
	var n2 := 0.0
	var trace := 0.0
	for mem: Dictionary in rec["members"]:
		var scale := _scale_of(mem, conn_flow)
		if scale <= 0.0:
			continue
		var u: Dictionary = mem["u"]
		var o2 := float(u["o2"]) * scale
		if o2 < 0.0:
			o2_use -= o2
		else:
			o2_prod += o2
		var co2 := float(u["co2"]) * scale
		if co2 < 0.0:
			co2_up -= co2
		else:
			co2_prod += co2
		h2o += float(u["h2o"]) * scale
		n2 += float(u["n2"]) * scale
		trace += float(u["trace"]) * scale
	var o2_import := 0.0
	for cid in rec["import_conns"]:
		var e: Variant = conn_flow.get(cid)
		if e is Dictionary:
			o2_import += float((e as Dictionary).get("rate", 0.0))

	var leak_o2 := CabinAir.leak_kgph(o2_kg, "O2", seal)
	var leak_co2 := CabinAir.leak_kgph(co2_kg, "CO2", seal)

	# O2 and CO2: members + leak, anything past the store's capacity vented.
	var vent_o2 := _book(net_rates, str(o2_item.get("id", "")), o2_prod - o2_use - leak_o2,
			o2_kg, float(caps["oxygen"]), dt)
	var vent_co2 := _book(net_rates, str(co2_item.get("id", "")), co2_prod - co2_up - leak_co2,
			co2_kg, float(caps["carbon_dioxide"]), dt)

	# Humidity: above saturation it condenses (glazing tank, else the soil).
	var condensed_kgph := 0.0
	var leak_h2o := 0.0
	if not rh_item.is_empty():
		var rh_id := str(rh_item.get("id", ""))
		leak_h2o = CabinAir.leak_kgph(rh_kg, "H2O", seal)
		var net_h := float(net_rates.get(rh_id, 0.0)) + h2o - leak_h2o
		var over := CabinAir.humidity_overflow(rh_kg + net_h * dt, seal, not str(rec["glaze"]).is_empty())
		net_h = (float(over["kept"]) - rh_kg) / dt
		net_rates[rh_id] = net_h
		var cond := float(over["condensed"])
		if cond > 0.0:
			condensed_kgph = cond / dt
			if str(over["to"]) == CabinAir.CONDENSATE_TO_TANK:
				var gid := str(rec["glaze"])
				net_rates[gid] = float(net_rates.get(gid, 0.0)) + condensed_kgph

	# O2 below the floor flags the member habitats (hysteresis).
	var st := _state_of(str(rec["id"]))
	var o2_pct := CabinAir.o2_pct(o2_kg, vol, tc)
	var floor_pct := float(seal["o2_floor_pct"])
	if not bool(st["hypoxic"]) and o2_pct < floor_pct:
		st["hypoxic"] = true
	elif bool(st["hypoxic"]) and o2_pct >= floor_pct + HYPOXIA_CLEAR_PCT:
		st["hypoxic"] = false
	if rec["applied"] == null or bool(rec["applied"]) != bool(st["hypoxic"]):
		_flag_habitats(model, rec, bool(st["hypoxic"]))
		rec["applied"] = bool(st["hypoxic"])

	# Telemetry on the compound (what ClosureMetrics and the inspector read).
	var co2_ppm := CabinAir.co2_ppm(co2_kg, vol, tc)
	var rh := CabinAir.rh(rh_kg, vol, tc) if not rh_item.is_empty() else 0.0
	var seal_item: Dictionary = rec["item"]
	var specs: Dictionary = seal_item.get("specs", {}) as Dictionary
	var upd := {
		"seal_o2_pct": snappedf(o2_pct, 0.001),
		"seal_co2_ppm": snappedf(co2_ppm, 0.1),
		"seal_rh": snappedf(rh, 0.001),
		"seal_leak_o2_kgph": snappedf(leak_o2, 1.0e-6),
		"seal_leak_co2_kgph": snappedf(leak_co2, 1.0e-6),
		"seal_o2_use_kgph": snappedf(o2_use, 1.0e-6),
		"seal_o2_prod_kgph": snappedf(o2_prod, 1.0e-6),
		"seal_o2_import_kgph": snappedf(o2_import, 1.0e-6),
		"seal_co2_prod_kgph": snappedf(co2_prod, 1.0e-6),
		"seal_co2_uptake_kgph": snappedf(co2_up, 1.0e-6),
		"seal_n2_kgph": snappedf(n2, 1.0e-6),
		"seal_trace_kgph": snappedf(trace, 1.0e-6),
		"seal_vented_kgph": snappedf(vent_o2 + vent_co2, 1.0e-6),
		"seal_condensate_kgph": snappedf(condensed_kgph, 1.0e-6),
		"seal_hypoxic": bool(st["hypoxic"]),
		"seal_growth_factor": snappedf(float(st.get("f_val", 1.0)), 0.001),
		"display_value": I18n.f("{o2} % O2 · {co2} ppm CO2 · {rh} % RH", {
			"o2": "%.2f" % o2_pct, "co2": "%.0f" % co2_ppm, "rh": "%.0f" % (rh * 100.0)}),
	}
	var dirty := false
	for k in upd.keys():
		if not specs.has(k) or specs[k] != upd[k]:
			specs[k] = upd[k]
			dirty = true
	if dirty:
		_commit(model, str(rec["id"]), specs)


## Add `mine` to a store's net rate, vent what a full store cannot take (qty/h
## returned), and leave the net the engine will integrate.
func _book(net_rates: Dictionary, id: String, mine: float, kg: float, cap: float, dt: float) -> float:
	var net := float(net_rates.get(id, 0.0)) + mine
	var headroom := maxf(cap - kg, 0.0) / dt
	var vented := 0.0
	if net > headroom:
		vented = net - headroom
		net = headroom
	net_rates[id] = net
	return vented


func _state_of(seal_id: String) -> Dictionary:
	var st: Variant = _state.get(seal_id)
	if st == null:
		st = {"f_abs": -1.0, "f_val": 1.0, "hypoxic": false}
		_state[seal_id] = st
	return st as Dictionary


func _flag_habitats(model: GraphModel, rec: Dictionary, on: bool) -> void:
	for h: Dictionary in rec["habitats"]:
		var hid := str(h.get("id", ""))
		var specs: Dictionary = h.get("specs", {}) as Dictionary
		if on:
			if not bool(specs.get("seal_hypoxic", false)):
				specs["seal_hypoxic"] = true
				_commit(model, hid, specs)
			_flagged[hid] = true
		else:
			if specs.has("seal_hypoxic"):
				specs.erase("seal_hypoxic")
				_commit(model, hid, specs)
			_flagged.erase(hid)


## This step's water out of a well (L/h), for the well budget: the busiest wire
## on each water output while the pump runs, else 0.
func _step_well(model: GraphModel, w: Dictionary, conn_flow: Dictionary) -> void:
	var item: Dictionary = w["item"]
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var lph := 0.0
	if str(specs.get("node_state", "")) == GraphNodeState.RUNNING:
		for ids: Array in w["ports"]:
			var best := 0.0
			for cid in ids:
				var e: Variant = conn_flow.get(cid)
				if e is Dictionary:
					best = maxf(best, float((e as Dictionary).get("rate", 0.0)))
			lph += best
	lph = snappedf(lph, 0.001)
	if not specs.has("live_output_lph") or float(specs["live_output_lph"]) != lph:
		specs["live_output_lph"] = lph
		_commit(model, str(w["id"]), specs)


## Write an item's (already edited) specs back as simulation output: it never
## counts as a player edit.
func _commit(model: GraphModel, id: String, specs: Dictionary) -> void:
	var was := model.sim_writing
	model.sim_writing = true
	model.update_item(id, {"specs": specs})
	model.sim_writing = was


# --- the growth modifier -----------------------------------------------------------

## Multiplier on a bed's growth: 1 outside a seal; inside, the CO2 factor from
## the PREVIOUS step's store, its change per step clamped.
func _growth(item: Dictionary, abs_h: float) -> float:
	var eng := _engine()
	if eng == null:
		return 1.0
	var model := eng.get("_model") as GraphModel
	if not _ensure(model) or _seals.is_empty():
		return 1.0
	var rec: Variant = _by_member.get(str(item.get("id", "")))
	if rec == null:
		return 1.0
	var r := rec as Dictionary
	var store: Dictionary = r["store"]
	if not store.has("carbon_dioxide"):
		return 1.0
	var st := _state_of(str(r["id"]))
	if float(st["f_abs"]) == abs_h:
		return float(st["f_val"])
	var seal: Dictionary = r["seal"]
	var ppm := CabinAir.co2_ppm(_kg_of(eng, store["carbon_dioxide"], abs_h),
			float(seal["volume_m3"]), float(seal["t_c"]))
	var target := CabinAir.co2_growth_factor(ppm)
	var f := target
	if float(st["f_abs"]) >= 0.0 and abs_h > float(st["f_abs"]):
		f = clampf(target, float(st["f_val"]) - GROWTH_SLEW_PER_STEP,
				float(st["f_val"]) + GROWTH_SLEW_PER_STEP)
	st["f_abs"] = abs_h
	st["f_val"] = f
	return f
