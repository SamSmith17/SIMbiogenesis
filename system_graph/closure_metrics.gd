class_name ClosureMetrics
extends RefCounted

## Rolling-window closure / autonomy scoreboard for the playable puzzle loop.
##
## Per need channel {energy, water, food, waste}:
##   closure_pct = clamp(supply_local / demand, 0, 1)
##   autonomy_days = stock / daily_demand
## Imports (`specs.counts_as_import`) count against closure (not local supply).
##
## Aggregate score (documented constants):
##   score = autonomy_person_days * SCORE_AUTONOMY_WEIGHT
##         + mean_closure_pct * SCORE_CLOSURE_WEIGHT
##
## F-053 phase 3a ("Cabin air contract", plans/BIOSPHERE_CLOSURE_PLAN.md):
## - `opts` = {bad_week, energy_import_allowed, site {area_m2, precip_mm_yr,
##   aridity | aridity_index}, atmosphere {seal_id: {rates, stores}}}.
## - An "atmosphere" channel exists ONLY while an active seal does. The mean
##   and the autonomy minimum skip it; the score is unchanged.
## - Well output above its recharge is drawdown, taken off water's local
##   supply. DORMANT unless a well carries recharge_lph or opts.site has the
##   facts: without them water closure is exactly what it was.
## - endurance_* fields come from EnduranceGrade (endurance_days is INF when
##   indefinite; the score never reads it).

const WINDOW_HOURS := 24.0
const SCORE_AUTONOMY_WEIGHT := 100.0
const SCORE_CLOSURE_WEIGHT := 50.0

## Battery round-trip efficiency: SolarUI CHARGE_EFFICIENCY (0.95) ×
## DISCHARGE_EFFICIENCY (0.95) — keep in sync with scenes/ui/solar_ui.gd:68-69.
## Stored energy arrived via the charge leg and must exit via the discharge leg,
## so usable stock for autonomy = nameplate stock × round trip.
const BATTERY_ROUND_TRIP_EFF := 0.95 * 0.95

const STATUS_OK := "ok"
const STATUS_WARN := "warn"
const STATUS_CRITICAL := "critical"
const STATUS_IDLE := "idle"


static func compute(model: GraphModel, resource_flow: RefCounted,
		energy_timeline: RefCounted, abs_hours: float,
		window_hours: float = WINDOW_HOURS,
		battery_round_trip: float = BATTERY_ROUND_TRIP_EFF,
		opts: Dictionary = {}) -> Dictionary:
	var t1: float = abs_hours
	var t0: float = abs_hours - maxf(window_hours, 0.1)
	var span: float = maxf(t1 - t0, 0.1)

	var occupants := _total_occupants(model)
	var habitat_demand := _habitat_demand_rates(model)

	var energy := _compute_energy(model, energy_timeline, t0, t1, span, battery_round_trip)
	var water := _compute_resource_channel(model, resource_flow, "water",
			float(habitat_demand.get("water", 0.0)), t0, t1, span)
	var food := _compute_resource_channel(model, resource_flow, "food",
			float(habitat_demand.get("food", 0.0)), t0, t1, span)
	var waste := _compute_waste_channel(model, resource_flow, habitat_demand, t0, t1, span)

	var wells := _well_budget(model, opts, span)
	var drawdown := float(wells["drawdown"])
	if drawdown > 0.0:
		water["supply_local"] = maxf(float(water["supply_local"]) - drawdown, 0.0)
		water["closure_pct"] = _closure_of(float(water["demand"]), float(water["supply_local"]),
				float(water["supply_import"]), float(water["stock"]))
	water["supply_drawdown"] = drawdown

	energy["status"] = channel_status(energy)
	water["status"] = channel_status(water)
	food["status"] = channel_status(food)
	waste["status"] = channel_status(waste)

	var channels := {
		"energy": energy,
		"water": water,
		"food": food,
		"waste": waste,
	}
	var seals := CabinAir.seals_of(model)
	var atmos_parts: Array = []
	if not seals.is_empty():
		atmos_parts = _seal_parts(model, seals, opts)
		var atmos := _compute_atmosphere(atmos_parts, span)
		atmos["status"] = channel_status(atmos)
		channels["atmosphere"] = atmos
	var mean_closure := _mean_active_closure(channels)
	var min_autonomy := _min_active_autonomy(channels)
	# Without mouths to feed, autonomy score stays 0 (battery-only must not inflate).
	var autonomy_person_days := 0.0
	if occupants > 0:
		autonomy_person_days = min_autonomy * float(occupants)
	elif min_autonomy < 90.0:
		# Non-habitat free-play: count only finite autonomy (not the 99 d sentinel).
		autonomy_person_days = min_autonomy
	var score := autonomy_person_days * SCORE_AUTONOMY_WEIGHT \
			+ mean_closure * SCORE_CLOSURE_WEIGHT

	var grade := _endurance(channels, wells, atmos_parts, seals, occupants, span, opts, model)

	return {
		"abs_hours": abs_hours,
		"window_hours": span,
		"occupants": occupants,
		"channels": channels,
		"mean_closure_pct": mean_closure,
		"min_autonomy_days": min_autonomy,
		"autonomy_person_days": autonomy_person_days,
		"score": score,
		"any_starved": _any_habitat_starved(model),
		"endurance_days": float(grade["days"]),
		"endurance_person_days": float(grade["person_days"]),
		"endurance_limiting": str(grade["limiting_channel"]),
		"endurance_indefinite": bool(grade["indefinite"]),
		"endurance_est": bool(grade["est"]),
		"endurance_energy_open": bool(grade["energy_import_allowed"]),
		"endurance": grade,
		"supply_drawdown": drawdown,
	}


static func channel_status(ch: Dictionary) -> String:
	if not bool(ch.get("active", false)):
		return STATUS_IDLE
	if bool(ch.get("starved", false)):
		return STATUS_CRITICAL
	var days: float = float(ch.get("autonomy_days", 0.0))
	var closure: float = float(ch.get("closure_pct", 0.0))
	if days < 0.5 or closure < 0.25:
		return STATUS_CRITICAL
	if days < 2.0 or closure < 0.55:
		return STATUS_WARN
	return STATUS_OK


static func status_color(status: String) -> Color:
	match status:
		STATUS_OK:
			return Color(0.27, 0.90, 0.42)
		STATUS_WARN:
			return Color(0.95, 0.72, 0.20)
		STATUS_CRITICAL:
			return Color(0.90, 0.35, 0.30)
		_:
			return Color(0.55, 0.58, 0.65)


static func status_label(status: String) -> String:
	match status:
		STATUS_OK:
			return "OK"
		STATUS_WARN:
			return "WARN"
		STATUS_CRITICAL:
			return "CRIT"
		_:
			return "—"


static func _compute_energy(model: GraphModel, energy_timeline: RefCounted,
		t0: float, t1: float, span: float,
		battery_round_trip: float = BATTERY_ROUND_TRIP_EFF) -> Dictionary:
	var demand_kwh := 0.0
	var supply_local_kwh := 0.0
	var supply_import_kwh := 0.0
	var stock_kwh := 0.0
	var solar_kwh := 0.0
	var aux_kwh := 0.0

	if energy_timeline != null and energy_timeline.has_method("integrate_channel") \
			and not bool(energy_timeline.call("is_empty")):
		demand_kwh = float(energy_timeline.call("integrate_channel", t0, t1, "load"))
		solar_kwh = float(energy_timeline.call("integrate_channel", t0, t1, "solar"))
		aux_kwh = float(energy_timeline.call("integrate_channel", t0, t1, "aux"))
		supply_local_kwh = solar_kwh + aux_kwh
		if energy_timeline.has_method("soc_at"):
			stock_kwh = maxf(float(energy_timeline.call("soc_at", t1)), 0.0)

	if stock_kwh <= 0.0 and model != null:
		# The site's own batteries: a vehicle's house battery or a camp's is
		# its own system's (GraphSystems), not the site's stock.
		for item: Dictionary in GraphSystems.walk_site_power(model):
			var ty: String = str(item.get("type", ""))
			if ty != "battery" and ty != "smartbattery":
				continue
			var specs: Dictionary = item.get("specs", {}) as Dictionary
			var kwh: float = float(specs.get("kwh", 0.0))
			if kwh <= 0.0:
				var ah: float = float(specs.get("ah", 0.0))
				var v: float = float(specs.get("voltage", 12.0))
				kwh = ah * v / 1000.0
			var soc: float = float(specs.get("soc", specs.get("level", 0.5)))
			if soc > 1.0:
				soc /= 100.0
			stock_kwh += kwh * clampf(soc, 0.0, 1.0)

	supply_import_kwh += _import_rate_sum(model, "electric") * span

	var active := demand_kwh > 0.01 or supply_local_kwh > 0.01 or stock_kwh > 0.01 \
			or supply_import_kwh > 0.01 or _has_energy_hardware(model)

	# Autonomy runs on USABLE stock — nameplate kWh discounted by battery
	# round-trip losses (otherwise autonomy is overstated ~10%).
	var usable_stock_kwh := stock_kwh * clampf(battery_round_trip, 0.0, 1.0)
	var daily_demand := demand_kwh * (24.0 / span) if demand_kwh > 0.0 else 0.0
	var autonomy_days := 0.0
	if daily_demand > 0.01:
		autonomy_days = usable_stock_kwh / daily_demand
	elif stock_kwh > 0.01 and _has_energy_hardware(model):
		autonomy_days = 99.0

	var closure := 0.0
	if demand_kwh > 0.01:
		closure = clampf(supply_local_kwh / demand_kwh, 0.0, 1.0)
	elif supply_import_kwh > 0.01:
		closure = 0.0
	elif supply_local_kwh > 0.01 or stock_kwh > 0.01:
		closure = 1.0

	return {
		"kind": "energy",
		"active": active,
		"demand": demand_kwh,
		"supply_local": supply_local_kwh,
		"supply_import": supply_import_kwh,
		"supply_solar": solar_kwh,
		"supply_aux": aux_kwh,
		"stock": stock_kwh,
		"stock_usable": usable_stock_kwh,
		"closure_pct": closure,
		"autonomy_days": autonomy_days,
		"unit": "kWh",
		"starved": false,
	}


static func _has_energy_hardware(model: GraphModel) -> bool:
	if model == null:
		return false
	for item: Dictionary in model.items:
		var ty: String = str(item.get("type", ""))
		if ty in ["panel", "battery", "smartbattery", "wind", "hydro", "controller"]:
			return true
	return false


static func _compute_resource_channel(model: GraphModel, resource_flow: RefCounted,
		kind: String, demand_rate_ph: float, t0: float, t1: float, span: float) -> Dictionary:
	var demand := demand_rate_ph * span
	var supply_local := 0.0
	var supply_import := 0.0
	var stock := 0.0

	if model != null:
		for item: Dictionary in model.items:
			var ty: String = str(item.get("type", ""))
			# Read only: a tank's specs get a SHALLOW copy (the migration only
			# fills missing top-level keys); everything else is read in place.
			# This deep-copied every item, a habitat's whole population
			# snapshot included, twice a call (12 ms a second on Walton).
			var specs: Dictionary = item.get("specs", {}) as Dictionary
			if ty == "resource":
				specs = specs.duplicate(false)
				_RK.migrate_resource_specs(specs)
				if ResourceKinds.normalize_kind(str(specs.get("resource_kind", ""))) != kind:
					continue
				var cap: float = float(specs.get("capacity_qty", 0.0))
				var lvl: float = clampf(float(specs.get("level", 0.0)), 0.0, 1.0)
				stock += cap * lvl
				var iid: String = str(item.get("id", ""))
				var tl: RefCounted = _timeline_for(resource_flow, iid)
				if tl != null and tl.has_method("integrate_channel") and not bool(tl.call("is_empty")):
					supply_local += maxf(float(tl.call("integrate_channel", t0, t1, "inflow")), 0.0)
			elif ty == "processor":
				if not bool(specs.get("counts_as_import", false)):
					continue
				var import_kind: String = ResourceKinds.normalize_kind(
						str(specs.get("import_kind", "")))
				if import_kind.is_empty():
					var outs: Array = specs.get("outputs", []) as Array
					if not outs.is_empty() and outs[0] is Dictionary:
						import_kind = ResourceKinds.normalize_kind(
								str((outs[0] as Dictionary).get("kind", "")))
				if import_kind != kind:
					continue
				supply_import += _processor_output_rate(specs, kind) * span

	supply_local = maxf(supply_local - supply_import, 0.0)

	var daily_demand := demand_rate_ph * 24.0
	var autonomy_days := stock / daily_demand if daily_demand > 0.01 else \
			(99.0 if stock > 0.01 else 0.0)

	var closure := _closure_of(demand, supply_local, supply_import, stock)

	var starved := false
	if model != null and demand_rate_ph > 0.0:
		for item: Dictionary in model.items:
			if str(item.get("type", "")) != "processor":
				continue
			var specs2: Dictionary = item.get("specs", {}) as Dictionary
			if str(specs2.get("role", "")) != "habitat":
				continue
			var sk: Array = specs2.get("starved_kinds", []) as Array
			if sk.has(kind):
				starved = true
				break

	var active := demand > 0.01 or stock > 0.01 or supply_local > 0.01 \
			or supply_import > 0.01 or demand_rate_ph > 0.0

	return {
		"kind": kind,
		"active": active,
		"demand": demand,
		"supply_local": supply_local,
		"supply_import": supply_import,
		"stock": stock,
		"closure_pct": closure,
		"autonomy_days": autonomy_days,
		"unit": ResourceKinds.default_unit(kind),
		"starved": starved,
	}


## Waste: demand = produced waste; supply_local = recycled (processor outflows of nutrients/water from waste).
## Closure = recycled / produced. Autonomy = remaining waste tank headroom / daily production.
static func _compute_waste_channel(model: GraphModel, resource_flow: RefCounted,
		habitat_demand: Dictionary, t0: float, t1: float, span: float) -> Dictionary:
	var water_ph: float = float(habitat_demand.get("water", 0.0))
	var food_ph: float = float(habitat_demand.get("food", 0.0))
	var produced_ph: float = water_ph + food_ph * 0.20
	var produced := produced_ph * span

	var recycled := 0.0
	var waste_stock := 0.0
	var waste_capacity := 0.0
	const WASTE_KINDS := ["greywater", "blackwater", "biomass"]

	if model != null:
		for item: Dictionary in model.items:
			var ty: String = str(item.get("type", ""))
			if ty != "resource":
				continue
			var specs: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(false)
			_RK.migrate_resource_specs(specs)
			var rk: String = ResourceKinds.normalize_kind(str(specs.get("resource_kind", "")))
			if not WASTE_KINDS.has(rk):
				continue
			var cap: float = float(specs.get("capacity_qty", 0.0))
			var lvl: float = clampf(float(specs.get("level", 0.0)), 0.0, 1.0)
			waste_stock += cap * lvl
			waste_capacity += cap
			# "Recycled" = waste that ACTUALLY left the waste tanks into downstream
			# recyclers over the window (per-kind, from the reversible timeline) —
			# not a nameplate sum across heterogeneous processor outputs.
			var iid: String = str(item.get("id", ""))
			var tl: RefCounted = _timeline_for(resource_flow, iid)
			if tl != null and tl.has_method("integrate_channel") and not bool(tl.call("is_empty")):
				recycled += maxf(float(tl.call("integrate_channel", t0, t1, "outflow")), 0.0)

	var headroom := maxf(waste_capacity - waste_stock, 0.0)
	var daily_prod := produced_ph * 24.0
	var autonomy_days := headroom / daily_prod if daily_prod > 0.01 else \
			(99.0 if waste_capacity > 0.01 else 0.0)

	var closure := 0.0
	if produced > 0.01:
		closure = clampf(recycled / produced, 0.0, 1.0)
	elif recycled > 0.01:
		closure = 1.0

	var active := produced > 0.01 or waste_capacity > 0.01 or recycled > 0.01
	var starved := waste_capacity > 0.01 and headroom / maxf(waste_capacity, 0.001) < 0.05 \
			and produced_ph > 0.0

	return {
		"kind": "waste",
		"active": active,
		"demand": produced,
		"supply_local": recycled,
		"supply_import": 0.0,
		"stock": headroom,
		"closure_pct": closure,
		"autonomy_days": autonomy_days,
		"unit": "L+kg",
		"starved": starved,
	}


## One ResourceKinds for the migrations (it was made per tank per call).
static var _RK := ResourceKinds.new()


static func _timeline_for(resource_flow: RefCounted, item_id: String) -> RefCounted:
	if resource_flow == null or item_id.is_empty():
		return null
	if resource_flow.has_method("get_timeline"):
		return resource_flow.call("get_timeline", item_id) as RefCounted
	return null


static func _processor_output_rate(specs: Dictionary, kind: String) -> float:
	var outs: Array = specs.get("outputs", []) as Array
	for outp: Variant in outs:
		if outp is Dictionary:
			var od: Dictionary = outp as Dictionary
			if ResourceKinds.normalize_kind(str(od.get("kind", ""))) == kind:
				return float(od.get("rate", 0.0))
	return 0.0


static func _import_rate_sum(model: GraphModel, kind: String) -> float:
	if model == null:
		return 0.0
	var total := 0.0
	for item: Dictionary in model.items:
		if str(item.get("type", "")) != "processor":
			continue
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		if not bool(specs.get("counts_as_import", false)):
			continue
		var import_kind: String = ResourceKinds.normalize_kind(str(specs.get("import_kind", "")))
		if import_kind.is_empty():
			var outs: Array = specs.get("outputs", []) as Array
			if not outs.is_empty() and outs[0] is Dictionary:
				import_kind = ResourceKinds.normalize_kind(
						str((outs[0] as Dictionary).get("kind", "")))
		if import_kind != kind:
			continue
		total += _processor_output_rate(specs, kind)
	return total


static func _total_occupants(model: GraphModel) -> int:
	if model == null:
		return 0
	var n := 0
	for item: Dictionary in model.items:
		if str(item.get("type", "")) != "processor":
			continue
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		if str(specs.get("role", "")) != "habitat":
			continue
		n += maxi(int(specs.get("occupants", 1)), 1)
	return n


static func _habitat_demand_rates(model: GraphModel) -> Dictionary:
	var rates: Dictionary = {}
	if model == null:
		return rates
	for item: Dictionary in model.items:
		if str(item.get("type", "")) != "processor":
			continue
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		if str(specs.get("role", "")) != "habitat":
			continue
		var occ: float = maxf(float(specs.get("occupants", 1.0)), 1.0)
		var inputs: Array = specs.get("inputs", []) as Array
		for inp: Variant in inputs:
			if inp is Dictionary:
				var d: Dictionary = inp as Dictionary
				var kind: String = ResourceKinds.normalize_kind(str(d.get("kind", "")))
				if kind.is_empty():
					continue
				rates[kind] = float(rates.get(kind, 0.0)) + float(d.get("rate", 0.0)) * occ
	return rates


static func _any_habitat_starved(model: GraphModel) -> bool:
	if model == null:
		return false
	for item: Dictionary in model.items:
		if str(item.get("type", "")) != "processor":
			continue
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		if str(specs.get("role", "")) != "habitat":
			continue
		if bool(specs.get("is_starved", false)) or bool(specs.get("seal_hypoxic", false)):
			return true
		var sk: Array = specs.get("starved_kinds", []) as Array
		if not sk.is_empty():
			return true
	return false


static func _mean_active_closure(channels: Dictionary) -> float:
	var sum := 0.0
	var n := 0
	for key: String in channels.keys():
		# The air of a seal is a survival store, never a closure average: a
		# sealed site and the same site unsealed score the same mean.
		if key == "atmosphere":
			continue
		var ch: Dictionary = channels[key] as Dictionary
		if not bool(ch.get("active", false)):
			continue
		sum += float(ch.get("closure_pct", 0.0))
		n += 1
	return sum / float(n) if n > 0 else 0.0


static func _min_active_autonomy(channels: Dictionary) -> float:
	var m := INF
	var any := false
	for key: String in ["energy", "water", "food"]:
		if not channels.has(key):
			continue
		var ch: Dictionary = channels[key] as Dictionary
		if not bool(ch.get("active", false)):
			continue
		m = minf(m, float(ch.get("autonomy_days", 0.0)))
		any = true
	return m if any else 0.0


## The closure rule every channel shares (it was inlined in the resource channel).
static func _closure_of(demand: float, supply_local: float, supply_import: float, stock: float) -> float:
	if demand > 0.01:
		return clampf(supply_local / demand, 0.0, 1.0)
	if supply_import > 0.01:
		return 0.0
	if stock > 0.01:
		return 1.0
	return 0.0


# --- F-053 3a: wells, seals, endurance ----------------------------------------------

## Groundwater over the window: {output, recharge, renewable, drawdown} in L
## over `span`, and `active`. A well with recharge_lph uses its own budget.
## Wells without the key share ONE site budget, counted once
## (EnduranceGrade.default_recharge_lph from opts.site), and only when the
## site facts are given; without them they are fully renewable, as before 3a.
## Output is specs.live_output_lph (3b writes it) else the nameplate rate,
## the same convention the import sum uses.
static func _well_budget(model: GraphModel, opts: Dictionary, span: float) -> Dictionary:
	var out := {"active": false, "output": 0.0, "recharge": 0.0, "renewable": 0.0, "drawdown": 0.0}
	if model == null:
		return out
	var keyed_out := 0.0
	var keyed_recharge := 0.0
	var keyless_out := 0.0
	for item: Dictionary in model.items:
		if str(item.get("type", "")) != "processor" or not EnduranceGrade.is_well(item):
			continue
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		var lph := float(specs["live_output_lph"]) if specs.has("live_output_lph") \
				else _processor_output_rate(specs, "water")
		if specs.has("recharge_lph"):
			keyed_out += lph
			keyed_recharge += maxf(float(specs["recharge_lph"]), 0.0)
		else:
			keyless_out += lph
	var site: Dictionary = opts.get("site", {}) as Dictionary
	var has_facts := float(site.get("area_m2", 0.0)) > 0.0 and site.has("precip_mm_yr") \
			and (site.has("aridity") or site.has("aridity_index"))
	var counted := keyed_out
	var recharge := keyed_recharge
	var free_lph := 0.0
	if keyless_out > 0.0:
		if has_facts:
			counted += keyless_out
			recharge += EnduranceGrade.default_recharge_lph(float(site["area_m2"]),
					float(site["precip_mm_yr"]), site.get("aridity", site.get("aridity_index", "")))
		else:
			free_lph = keyless_out
	var split := EnduranceGrade.well_split(counted, recharge)
	out["active"] = counted > 0.0
	out["output"] = (counted + free_lph) * span
	out["recharge"] = recharge * span
	out["renewable"] = (float(split[EnduranceGrade.RENEWABLE]) + free_lph) * span
	out["drawdown"] = float(split[EnduranceGrade.DRAWDOWN]) * span
	return out


## Per-hour gas traffic a seal reports (3b writes them on the compound as
## seal_<key>; opts.atmosphere[seal_id] overrides): O2 used / produced /
## imported (bottled), CO2 produced / taken up, N2 and vented trace (reported).
const SEAL_RATE_KEYS := ["o2_use_kgph", "o2_prod_kgph", "o2_import_kgph",
	"co2_prod_kgph", "co2_uptake_kgph", "n2_kgph", "trace_kgph"]


## One record per active seal: its spec, stores, rates and leak. Stores come
## from opts / the seal's oxygen and carbon_dioxide tanks, else the volume at
## outside air. The leak is CabinAir.leak_kgph unless given (o2_leak_kgph /
## co2_leak_kgph, + = out).
static func _seal_parts(model: GraphModel, seals: Array, opts: Dictionary) -> Array:
	var parts: Array = []
	var given: Dictionary = opts.get("atmosphere", {}) as Dictionary
	for s: Dictionary in seals:
		var sid := str(s["id"])
		var seal: Dictionary = s["seal"]
		var cspecs: Dictionary = (s["item"] as Dictionary).get("specs", {}) as Dictionary
		var src: Dictionary = given.get(sid, {}) as Dictionary
		var p := {"id": sid, "seal": seal, "hypoxic": false}
		for k: String in SEAL_RATE_KEYS:
			p[k] = maxf(float(src.get(k, cspecs.get("seal_" + k, 0.0))), 0.0)
		var o2_kg := -1.0
		var co2_kg := -1.0
		for m: Dictionary in s["members"]:
			var ms: Dictionary = m.get("specs", {}) as Dictionary
			var ty := str(m.get("type", ""))
			if ty == "resource":
				var kind := str(ms.get("resource_kind", ""))
				var q := float(ms.get("capacity_qty", 0.0)) * clampf(float(ms.get("level", 0.0)), 0.0, 1.0)
				if kind == "oxygen":
					o2_kg = maxf(o2_kg, 0.0) + q
				elif kind == "carbon_dioxide":
					co2_kg = maxf(co2_kg, 0.0) + q
			elif ty == "processor" and bool(ms.get("seal_hypoxic", false)):
				p["hypoxic"] = true
		if src.has("o2_kg"):
			o2_kg = float(src["o2_kg"])
		if src.has("co2_kg"):
			co2_kg = float(src["co2_kg"])
		p["o2_kg"] = o2_kg if o2_kg >= 0.0 else CabinAir.outside_kg(seal, "O2")
		p["co2_kg"] = co2_kg if co2_kg >= 0.0 else CabinAir.outside_kg(seal, "CO2")
		p["o2_leak_kgph"] = float(src["o2_leak_kgph"]) if src.has("o2_leak_kgph") \
				else CabinAir.leak_kgph(float(p["o2_kg"]), "O2", seal)
		p["co2_leak_kgph"] = float(src["co2_leak_kgph"]) if src.has("co2_leak_kgph") \
				else CabinAir.leak_kgph(float(p["co2_kg"]), "CO2", seal)
		var vol := float(seal["volume_m3"])
		var t := float(seal["t_c"])
		p["o2_pct"] = CabinAir.o2_pct(float(p["o2_kg"]), vol, t)
		p["co2_ppm"] = CabinAir.co2_ppm(float(p["co2_kg"]), vol, t)
		p["o2_stock"] = CabinAir.o2_above_floor(float(p["o2_kg"]), seal)
		p["co2_headroom"] = CabinAir.co2_headroom(float(p["co2_kg"]), seal)
		var o2_day := float(p["o2_use_kgph"]) * 24.0
		var co2_day := float(p["co2_prod_kgph"]) * 24.0
		var a_o2 := float(p["o2_stock"]) / o2_day if o2_day > 0.0 else 99.0
		var a_co2 := float(p["co2_headroom"]) / co2_day if co2_day > 0.0 else 99.0
		p["autonomy_days"] = minf(a_o2, a_co2)
		parts.append(p)
	return parts


## The atmosphere channel over every active seal: demand = O2 used, local =
## O2 produced, import = bottled O2 + leak-in, stock = O2 above the floor,
## autonomy = the worst seal's min(O2 to floor, CO2 to ceiling).
static func _compute_atmosphere(parts: Array, span: float) -> Dictionary:
	var demand := 0.0
	var local := 0.0
	var imported := 0.0
	var stock := 0.0
	var n2 := 0.0
	var trace := 0.0
	var leak_out := 0.0
	var starved := false
	var worst: Dictionary = {}
	var ids: Array = []
	for p: Dictionary in parts:
		var leak := CabinAir.leak_split(float(p["o2_leak_kgph"]))
		demand += float(p["o2_use_kgph"]) * span
		local += float(p["o2_prod_kgph"]) * span
		imported += (float(p["o2_import_kgph"]) + float(leak["in"])) * span
		leak_out += float(leak["out"]) * span
		stock += float(p["o2_stock"])
		n2 += float(p["n2_kgph"]) * span
		trace += float(p["trace_kgph"]) * span
		var seal: Dictionary = p["seal"]
		if bool(p["hypoxic"]) or float(p["o2_pct"]) < float(seal["o2_floor_pct"]) \
				or float(p["co2_ppm"]) > float(seal["co2_ceiling_ppm"]):
			starved = true
		if worst.is_empty() or float(p["autonomy_days"]) < float(worst["autonomy_days"]):
			worst = p
		ids.append(str(p["id"]))
	return {
		"kind": "atmosphere",
		"active": not parts.is_empty(),
		"demand": demand,
		"supply_local": local,
		"supply_import": imported,
		"leak_out": leak_out,
		"stock": stock,
		"closure_pct": _closure_of(demand, local, imported, stock),
		"autonomy_days": float(worst.get("autonomy_days", 0.0)),
		"o2_pct": float(worst.get("o2_pct", 0.0)),
		"co2_ppm": float(worst.get("co2_ppm", 0.0)),
		"limiting_seal": str(worst.get("id", "")),
		"seals": ids,
		"n2_kg": n2,
		"trace_kg": trace,
		"unit": "kg O2",
		"starved": starved,
	}


## F-053 3b supply classes. The energy timeline has ONE aux channel (wind, hydro and
## graph DC together). When the graph's aux sources report their live output
## (specs.current_output_kw > 0), the kWh of aux is split by those outputs:
## wind keeps the wind weather, hydro and a generator on its own fuel are steady,
## and a generator whose fuel comes from an import moves to RELIANCE (bought
## power, counted only where energy import is allowed). With no source that
## reports, nothing changes (the old all-wind-weather mix).
static func _refine_energy_supply(sup: Dictionary, en: Dictionary, model: GraphModel, sc: float) -> void:
	var aux_raw := float(en.get("supply_aux", 0.0))
	if model == null or not (aux_raw > 0.0):
		return
	var w := _aux_weights(model)
	var total := float(w["wind"]) + float(w["steady"]) + float(w["reliance"])
	if not (total > 0.0):
		return
	var rel_raw := aux_raw * float(w["reliance"]) / total
	sup[EnduranceGrade.RENEWABLE] = maxf(float(sup[EnduranceGrade.RENEWABLE]) - rel_raw * sc, 0.0)
	sup[EnduranceGrade.RELIANCE] = float(sup[EnduranceGrade.RELIANCE]) + rel_raw * sc
	sup["mix"] = {"sun": float(en.get("supply_solar", 0.0)),
		"wind": aux_raw * float(w["wind"]) / total,
		"steady": aux_raw * float(w["steady"]) / total}


## {wind, steady, reliance}: live kW by class over the graph's aux sources.
static func _aux_weights(model: GraphModel) -> Dictionary:
	var w := {"wind": 0.0, "steady": 0.0, "reliance": 0.0}
	for item: Dictionary in model.items:
		var ty := str(item.get("type", ""))
		if ty != "wind" and ty != "hydro" and ty != "processor":
			continue
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		var kw := maxf(float(specs.get("current_output_kw", 0.0)), 0.0)
		if not (kw > 0.0) or bool(specs.get("destroyed", false)):
			continue
		if ty == "wind":
			w["wind"] = float(w["wind"]) + kw
		elif ty == "hydro":
			w["steady"] = float(w["steady"]) + kw
		elif _makes_dc(specs):
			var key := "reliance" if _fuel_imported(model, str(item.get("id", ""))) else "steady"
			w[key] = float(w[key]) + kw
	return w


static func _makes_dc(specs: Dictionary) -> bool:
	for o in specs.get("outputs", []) as Array:
		if o is Dictionary and str((o as Dictionary).get("kind", "")) == "dc_electricity":
			return true
	return false


## True when an import (a processor with counts_as_import, or an unlimited /
## negative-allowed store) feeds the item, directly or through up to three
## stores in a row. The graph's own tanks are followed back to what fills them.
static func _fuel_imported(model: GraphModel, item_id: String) -> bool:
	var frontier: Array = [item_id]
	var seen := {item_id: true}
	for _depth in 4:
		var next: Array = []
		for c: Dictionary in model.connections:
			if not frontier.has(str(c.get("target_item_id", ""))):
				continue
			var sid := str(c.get("source_item_id", ""))
			if seen.has(sid):
				continue
			seen[sid] = true
			var src := model.get_item(sid)
			if src.is_empty():
				continue
			if EnduranceGrade.supply_class_of(src) == EnduranceGrade.RELIANCE:
				return true
			if str(src.get("type", "")) == "resource":
				next.append(sid)
		if next.is_empty():
			break
		frontier = next
	return false


## Water: with the site's mean annual precipitation known (opts.site), the
## renewable that is not the wells' steady supply is split into what the
## catchments catch (rain: area x runoff x mm/yr / 8766 h per L) and the rest,
## which is the loop's own recycling (steady). Without site facts the old
## "everything that is not a well is rain" mix stands.
static func _refine_water_mix(model: GraphModel, opts: Dictionary, renew: float,
		steady: float, mix: Dictionary) -> Dictionary:
	var site: Dictionary = opts.get("site", {}) as Dictionary
	var area := float(site.get("area_m2", 0.0))
	if model == null or not (area > 0.0) or not site.has("precip_mm_yr"):
		return mix
	var rain_lph := 0.0
	var any := false
	for item: Dictionary in model.items:
		if str(item.get("type", "")) != "catchment" \
				or EnduranceGrade.supply_class_of(item) != EnduranceGrade.RENEWABLE:
			continue
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		if PbiBiomass.catchment_output_kind(specs) != "rainwater":
			continue
		var a := PbiBiomass.effective_area_m2(specs, area)
		rain_lph += a * float(specs.get("runoff_coeff", 0.85)) * float(site["precip_mm_yr"]) \
				/ EnduranceGrade.HOURS_PER_YEAR
		any = true
	if not any:
		return mix
	var rest := maxf(renew - steady, 0.0)
	var rain := minf(rain_lph * 24.0, rest)
	var steady_all := steady + (rest - rain)
	if steady_all <= 0.0 and rain <= 0.0:
		return mix
	return {"steady": steady_all, "rain": rain}


## The EnduranceGrade inputs from the channels, per day. Waste is not a
## survival channel. Energy import counts when opts says so, or when every
## active seal is energy_open (the Biosphere 2 case; default true).
static func _endurance(channels: Dictionary, wells: Dictionary, parts: Array, seals: Array,
		occupants: int, span: float, opts: Dictionary, model: GraphModel = null) -> Dictionary:
	var sc := 24.0 / span
	var demand: Dictionary = {}
	var stocks: Dictionary = {}
	var sup: Dictionary = {}
	var energy_allowed := bool(opts.get("energy_import_allowed", false))
	if not energy_allowed and not seals.is_empty():
		energy_allowed = true
		for s: Dictionary in seals:
			if not bool((s["seal"] as Dictionary)["energy_open"]):
				energy_allowed = false
	var en: Dictionary = channels["energy"]
	if bool(en.get("active", false)):
		demand["energy"] = float(en["demand"]) * sc
		stocks["energy"] = float(en.get("stock_usable", en["stock"]))
		sup["energy"] = {EnduranceGrade.RENEWABLE: float(en["supply_local"]) * sc,
			EnduranceGrade.RELIANCE: float(en["supply_import"]) * sc,
			"mix": {"sun": float(en.get("supply_solar", 0.0)), "wind": float(en.get("supply_aux", 0.0))}}
		_refine_energy_supply(sup["energy"], en, model, sc)
	for key: String in ["water", "food"]:
		var ch: Dictionary = channels[key]
		if not bool(ch.get("active", false)):
			continue
		var renew := float(ch["supply_local"]) * sc
		demand[key] = float(ch["demand"]) * sc
		stocks[key] = float(ch["stock"])
		var mix := {"sun": 1.0}
		var drawn := 0.0
		if key == "water":
			drawn = float(ch.get("supply_drawdown", 0.0)) * sc
			var steady := minf(float(wells["renewable"]) * sc, renew)
			mix = {"steady": steady, "rain": renew - steady} if renew > 0.0 else {"rain": 1.0}
			if renew > 0.0:
				mix = _refine_water_mix(model, opts, renew, steady, mix)
		sup[key] = {EnduranceGrade.RENEWABLE: renew,
			EnduranceGrade.RELIANCE: float(ch["supply_import"]) * sc,
			EnduranceGrade.DRAWDOWN: drawn, "mix": mix}
	for p: Dictionary in parts:
		var sid := str(p["id"])
		var o2l := CabinAir.leak_split(float(p["o2_leak_kgph"]))
		var co2l := CabinAir.leak_split(float(p["co2_leak_kgph"]))
		var ko := "atmosphere.o2@" + sid
		demand[ko] = (float(p["o2_use_kgph"]) + float(o2l["out"])) * 24.0
		stocks[ko] = float(p["o2_stock"])
		sup[ko] = {EnduranceGrade.RENEWABLE: float(p["o2_prod_kgph"]) * 24.0,
			EnduranceGrade.RELIANCE: (float(p["o2_import_kgph"]) + float(o2l["in"])) * 24.0}
		var kc := "atmosphere.co2@" + sid
		demand[kc] = (float(p["co2_prod_kgph"]) + float(co2l["in"])) * 24.0
		stocks[kc] = float(p["co2_headroom"])
		sup[kc] = {EnduranceGrade.RENEWABLE: float(p["co2_uptake_kgph"]) * 24.0,
			EnduranceGrade.RELIANCE: float(co2l["out"]) * 24.0}
	var grade := EnduranceGrade.compute(demand, stocks, sup, opts.get("bad_week", {}) as Dictionary,
			{"energy_import_allowed": energy_allowed, "occupants": occupants})
	grade["energy_import_allowed"] = energy_allowed
	return grade
