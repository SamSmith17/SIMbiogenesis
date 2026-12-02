class_name FirstArrivalKit
extends RefCounted

## What the first arrival's convoy carries (F-041 P3): the Constellation
## StarShade's frame and panels as one crate, the power cabinet (an EG4
## inverter, four 2.56 kWh battery modules) and three shiftpods, and how that
## load is packed into as many cargo trucks as it needs. Pure and offline (the
## selftest drives it); the world half is FirstArrival / SiteBlueprintApplier.
##
## Decisions the plan left open, pinned by first_arrival_selftest:
##  - The frame is ONE prop, so it is ONE crate: the Constellation folds into 5
##    radial bundles (~200 kg each) and carries 60 flexible panels. The crate's
##    envelope is those bundles stacked `bundles_across` x `bundles_high` (an
##    honest block, not one bundle) and its mass is the bundles + the panels.
##    It is far over the 60 kg a team can carry (PackKitter.HANDLING), so it is
##    a forklift / crew-of-many load; every other crate is hand-carryable.
##  - The truck is a 26 ft box on a Freightliner M2: the 16 ft NPR box is 4.7 m
##    long and the frame block is 2.5 m x 1.7 m x 2.3 m at 2 t, which needs the
##    taller, longer box. More trucks are added (plan_trucks) when a load does
##    not fit one, never a trailer or a hex fallback.
##  - The panels travel inside the frame crate, not as 30 stack props.

const TEMPLATE_PATH := "res://core/firstarrival/first_arrival_template.json"
const FRAME_MODEL := "linkage_structure"
const CONTROLLER_MODEL := "ctrllab_unit"
const BATTERY_MODEL := "batterylab_bank"
const SHIFTPOD_MODEL := "shiftpod"
const MAX_TRUCKS := 4

static var _template_cache: Dictionary = {}
static var _units_cache: Array = []
static var _pack_units_cache: Array = []


static func template() -> Dictionary:
	if _template_cache.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(TEMPLATE_PATH))
		_template_cache = parsed if parsed is Dictionary else {}
	return _template_cache.duplicate(true)


## The Constellation (or whatever the template names) as params.
static func frame_params(kit: Dictionary = {}) -> LinkageParams:
	var k: Dictionary = kit if not kit.is_empty() else (template().get("kit", {}) as Dictionary)
	var preset := str((k.get("frame", {}) as Dictionary).get("preset", "ll_constellation"))
	var cfg: Variant = JSON.parse_string(FileAccess.get_file_as_string(
		"res://core/linkage/presets/%s.json" % preset))
	var p := LinkageParams.new()
	if cfg is Dictionary:
		p.from_config(cfg as Dictionary)
	return p


static func frame_config(kit: Dictionary = {}) -> Dictionary:
	return frame_params(kit).to_config()


## The frame crate's packed spec: the radial bundles stacked, plus the panels.
static func frame_spec(kit: Dictionary = {}) -> Dictionary:
	var k: Dictionary = kit if not kit.is_empty() else (template().get("kit", {}) as Dictionary)
	var fr: Dictionary = k.get("frame", {}) as Dictionary
	var p := frame_params(k)
	var one := LinkageStructureBuilder.packed_spec_for(p)
	if one.is_empty():
		return {}
	var n := maxi(int(one.get("count", 1)), 1)
	var across := maxi(int(fr.get("bundles_across", 2)), 1)
	var high := maxi(int(fr.get("bundles_high", 3)), 1)
	var deep := int(ceil(float(n) / float(across * high)))
	var panels := 0
	var panel_kg := 0.0
	if bool((p.solar_panels as Dictionary).get("enabled", false)):
		var top: Dictionary = (p.solar_panels as Dictionary).get("top_panels", {}) as Dictionary
		if bool(top.get("enabled", false)):
			panels = _panel_count(p)
			panel_kg = LinkageBom.panel_mass_kg(top)
	var mass := float(one["mass_kg"]) * float(n) + panel_kg * float(panels)
	return PackedSpec.normalize({
		"w_m": float(one["w_m"]) * float(deep),
		"d_m": float(one["d_m"]) * float(across),
		"h_m": float(one["h_m"]) * float(high),
		"mass_kg": mass, "form": "folded", "source": "computed",
		"this_side_up": true, "stackable": false, "count": 1,
		"materials": {"lumber": float((one.get("materials", {}) as Dictionary).get("lumber", 0.0)) * float(n),
			"steel": float((one.get("materials", {}) as Dictionary).get("steel", 0.0)) * float(n) + panel_kg * float(panels)},
	})


static func _panel_count(p: LinkageParams) -> int:
	var b := LinkageStructureBuilder.new()
	b.set_params(p)
	var n := int(b.deployed_panel_summary().get("count", 0))
	b.free()
	return n


## How many panels the frame carries, and the array's rated watts.
static func frame_panels(kit: Dictionary = {}) -> Dictionary:
	var p := frame_params(kit)
	var b := LinkageStructureBuilder.new()
	b.set_params(p)
	var s := b.deployed_panel_summary()
	b.free()
	return {"count": int(s.get("count", 0)), "watts": float(s.get("watts", 0.0))}


static func controller_preset(kit: Dictionary = {}) -> Dictionary:
	var k: Dictionary = kit if not kit.is_empty() else (template().get("kit", {}) as Dictionary)
	return CtrlPresets.builtin(str(k.get("controller", "eg4_6000xp")))


static func battery_bank(kit: Dictionary = {}) -> Dictionary:
	var k: Dictionary = kit if not kit.is_empty() else (template().get("kit", {}) as Dictionary)
	var pack_id := str((k.get("battery", {}) as Dictionary).get("pack", "rack_48v_50"))
	return BankSpec.of_pack(BattPresets.builtin(pack_id), 1, 1)


## The units of the kit: [{id, label, model_id, count, spec, record, hand_carry}].
## `spec` is the packed envelope the truck solver uses; `record` holds the
## keys the placed prop carries (design, packed-spec override). `count` of a
## unit is how many identical props the kit holds.
static func units(kit: Dictionary = {}) -> Array:
	if kit.is_empty() and not _units_cache.is_empty():
		return _units_cache.duplicate(true)
	var out := _units_of(kit)
	if kit.is_empty():
		_units_cache = out.duplicate(true)
	return out


## The kit as PackDefs units ({label, qty, spec}), cached (the frame's envelope
## solves a Linkage design).
static func pack_units() -> Array:
	if _pack_units_cache.is_empty():
		for u in units():
			if not (u["spec"] as Dictionary).is_empty():
				_pack_units_cache.append({"label": str(u["label"]), "qty": int(u["count"]),
					"spec": (u["spec"] as Dictionary).duplicate(true)})
	return _pack_units_cache.duplicate(true)


static func _units_of(kit: Dictionary) -> Array:
	var k: Dictionary = kit if not kit.is_empty() else (template().get("kit", {}) as Dictionary)
	var out: Array = []
	var fs := frame_spec(k)
	out.append({"id": "frame", "label": "StarShade frame + panels", "model_id": FRAME_MODEL,
		"count": 1, "spec": fs,
		"record": {"linkage_spec": frame_config(k), "packed_spec_override": fs}})
	var cp := controller_preset(k)
	out.append({"id": "controller", "label": "Inverter / charge controller",
		"model_id": CONTROLLER_MODEL, "count": 1,
		"spec": CtrlDesign.packed_spec(CtrlDesign.solve(cp)),
		"record": {"controller_spec": cp}})
	var bank := battery_bank(k)
	out.append({"id": "battery", "label": "Battery module (2.56 kWh)", "model_id": BATTERY_MODEL,
		"count": maxi(int((k.get("battery", {}) as Dictionary).get("modules", 4)), 1),
		"spec": BankDesign.packed_spec(BankDesign.solve(bank)),
		"record": {"battery_bank_spec": bank}})
	out.append({"id": "shiftpod", "label": "Shiftpod", "model_id": SHIFTPOD_MODEL,
		"count": maxi(int(k.get("shiftpods", 3)), 0), "spec": PackedSpec.for_model(SHIFTPOD_MODEL),
		"record": {}})
	for u in out:
		var sp: Dictionary = (u as Dictionary)["spec"]
		(u as Dictionary)["hand_carry"] = not sp.is_empty() \
			and float(sp.get("mass_kg", 0.0)) <= float((PackKitter.HANDLING["team"] as Dictionary).get("max_kg", 60.0))
	return out


## The unit named `kit_unit` (a UnpackScenario "kit_unit" key), {} if none.
static func unit_named(kit_unit: String) -> Dictionary:
	for u in units():
		if str((u as Dictionary)["id"]) == kit_unit:
			return u
	return {}


static func unit_spec(kit_unit: String) -> Dictionary:
	return (unit_named(kit_unit).get("spec", {}) as Dictionary).duplicate(true)


static func unit_record(kit_unit: String) -> Dictionary:
	return (unit_named(kit_unit).get("record", {}) as Dictionary).duplicate(true)


## The cargo truck spec (a vehicle design spec, JSON-safe): the dry box on a
## heavy chassis, longer and taller than the 16 ft one, with nothing inside.
static func truck_spec(kit: Dictionary = {}, index: int = 0) -> Dictionary:
	var k: Dictionary = kit if not kit.is_empty() else (template().get("kit", {}) as Dictionary)
	var t: Dictionary = k.get("truck", {}) as Dictionary
	var s := VehicleSpec.default_spec("box_truck")
	s["chassis_id"] = str(t.get("chassis", "freightliner_m2"))
	s["body"] = {"length_m": float(t.get("length_m", 7.93)), "height_m": float(t.get("height_m", 3.7))}
	var nm := str(t.get("name", "Cargo truck (26 ft)"))
	s["name"] = nm if index == 0 else "%s %d" % [nm, index + 1]
	return VehicleSpec.to_json_safe(s)


## Pack the kit into as many trucks as it needs. Returns {ok, trucks: [{spec,
## bay, unit_ids: ["frame#0", "battery#2", ...], payload_ok}], overflow: []}.
## An instance id is "<unit id>#<k>". Items go in largest first, each truck
## taking what fits, the rest to the next.
static func plan_trucks(kit: Dictionary = {}) -> Dictionary:
	var items: Array = []
	for u in units(kit):
		var uu: Dictionary = u
		var sp: Dictionary = uu["spec"]
		if sp.is_empty():
			continue
		for k in int(uu["count"]):
			var it: Dictionary = sp.duplicate(true)
			it["this_side_up"] = true
			it["label"] = str(uu["label"])
			it["instance"] = "%s#%d" % [str(uu["id"]), k]
			items.append(it)
	var left: Array = items
	var trucks: Array = []
	var out := {"ok": false, "trucks": trucks, "overflow": []}
	for ti in MAX_TRUCKS:
		if left.is_empty():
			break
		var spec := truck_spec(kit, ti)
		var bay := VehicleCargo.bay(VehicleDesign.solve(spec))
		if bay.is_empty():
			break
		var solved := PackSolver.solve(bay, left)
		var placed_ids: Array = []
		var placed_idx := {}
		for pl in (solved.get("placements", []) as Array):
			var i := int((pl as Dictionary)["item_index"])
			placed_idx[i] = true
			placed_ids.append(str((left[i] as Dictionary)["instance"]))
		if placed_ids.is_empty():
			break
		var rest: Array = []
		for i in left.size():
			if not placed_idx.has(i):
				rest.append(left[i])
		trucks.append({"spec": spec, "bay": bay, "unit_ids": placed_ids,
			"payload_ok": bool(solved.get("payload_ok", true))})
		left = rest
	for it in left:
		(out["overflow"] as Array).append(str((it as Dictionary)["instance"]))
	out["ok"] = left.is_empty() and not trucks.is_empty()
	return out


## Sleeping places the convoy brings: the vehicles' own beds plus 2 a shiftpod.
static func beds(preset_ids: Array, shiftpods: int) -> int:
	var n := shiftpods * int(CampStyles.SHELTER_SLEEPS.get("shift_pod", 2))
	for id in preset_ids:
		n += int(VehicleDesign.solve(VehiclePresets.builtin(str(id))).get("sleeps", 0))
	return n
