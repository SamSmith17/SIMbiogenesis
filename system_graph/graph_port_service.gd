class_name GraphPortService
extends RefCounted

## Single place for dynamic port lists (hub angles, processor I/O, catchment).
## Canvas keeps static HANDLES tables; this resolves per-item overrides.


## Power is AC-only for now (inverter-supplied, SolarUI-gated). `thermal`/
## `mechanical` were dropped; `""`/none = passive (no power port). A processor
## that consumes/produces DC power instead uses a `dc_electricity`-kind
## input/output entry (see the pos/neg port split below), not this AC port.
static func processor_energy_port(specs: Dictionary) -> Dictionary:
	var src: String = str(specs.get("energy_source", "ac"))
	if src.is_empty() and float(specs.get("watts", 0.0)) > 0.0:
		src = "ac"
	if src == "ac":
		return {"id": "power_in", "polarity": "ac", "rx": 0.5, "ry": 0.0}
	return {}


## Dynamic port list from item specs. `static_handles` is the canvas HANDLES table.
static func resolved_handles(item: Dictionary, static_handles: Dictionary) -> Array:
	var custom: Array = item.get("handles", []) as Array
	if not custom.is_empty():
		if GraphHubPorts.is_hub_type(str(item.get("type", ""))):
			GraphHubPorts.migrate_handles_array(custom)
			# Older catchments may only have output — ensure input exists for PBI wiring.
			if str(item.get("type", "")) == "catchment":
				var specs_mig: Dictionary = item.get("specs", {}) as Dictionary
				var kind_mig := PbiBiomass.catchment_output_kind(specs_mig)
				GraphHubPorts.ensure_hub_handles(item, kind_mig)
				custom = item.get("handles", []) as Array
		return custom
	var itype: String = str(item.get("type", ""))
	if itype == "structure":
		# A designed structure has no power or flow of its own; a roof that
		# catches rain gives it one water outlet (the structure's rain store).
		var sspecs: Dictionary = item.get("specs", {}) as Dictionary
		if float(sspecs.get("roof_m2", 0.0)) > 0.0:
			return [{"id": "water_out", "polarity": "resource", "resource_kind": "water", "rx": 0.5, "ry": 1.0}]
		return []
	var specs: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
	if itype == "processor":
		ResourceKinds.new().migrate_processor_specs(specs)
		var handles: Array = []
		var energy_port := processor_energy_port(specs)
		var inputs: Array = specs.get("inputs", []) as Array
		var outputs: Array = specs.get("outputs", []) as Array
		
		if energy_port.is_empty() and inputs.is_empty() and outputs.is_empty():
			var fallback = static_handles.get("processor", []) as Array
			if fallback.is_empty():
				fallback = [
					{"id": "power_in", "polarity": "ac", "rx": 0.5, "ry": 0.0},
					{"id": "output", "polarity": "resource", "rx": 0.5, "ry": 1.0},
				]
			return fallback
			
		var top_count := inputs.size()
		if not energy_port.is_empty():
			top_count += 1
		
		var top_idx := 0
		if not energy_port.is_empty():
			energy_port["rx"] = float(top_idx + 1) / float(top_count + 1)
			energy_port["ry"] = 0.0
			handles.append(energy_port)
			top_idx += 1
			
		for i: int in inputs.size():
			var inp: Dictionary = inputs[i] as Dictionary
			var kind_i := str(inp.get("kind", ""))
			var rx: float = float(top_idx + 1) / float(top_count + 1)
			if kind_i == "dc_electricity":
				handles.append({
					"id": "res_in_%d_pos" % i,
					"polarity": "positive",
					"resource_kind": kind_i,
					"rx": rx - 0.035, "ry": 0.0,
				})
				handles.append({
					"id": "res_in_%d_neg" % i,
					"polarity": "negative",
					"resource_kind": kind_i,
					"rx": rx + 0.035, "ry": 0.0,
				})
			else:
				var hin := {
					"id": "res_in_%d" % i,
					"polarity": "resource",
					"resource_kind": kind_i,
					"rx": rx, "ry": 0.0,
				}
				# Siphon-style: water enters through the module body (no 3D tube).
				if bool(inp.get("direct_intake", false)):
					hin["direct_intake"] = true
				handles.append(hin)
			top_idx += 1

		for i: int in outputs.size():
			var outp: Dictionary = outputs[i] as Dictionary
			var kind_o := str(outp.get("kind", ""))
			var n: int = maxi(outputs.size(), 1)
			var rx: float = float(i + 1) / float(n + 1)
			if kind_o == "dc_electricity":
				handles.append({
					"id": "res_out_%d_pos" % i,
					"polarity": "positive",
					"resource_kind": kind_o,
					"rx": rx - 0.035, "ry": 1.0,
				})
				handles.append({
					"id": "res_out_%d_neg" % i,
					"polarity": "negative",
					"resource_kind": kind_o,
					"rx": rx + 0.035, "ry": 1.0,
				})
			else:
				handles.append({
					"id": "res_out_%d" % i,
					"polarity": "resource",
					"resource_kind": kind_o,
					"rx": rx, "ry": 1.0,
				})

		return handles

	if itype == "resource":
		ResourceKinds.new().migrate_resource_specs(specs)
		var kind: String = str(specs.get("resource_kind", "water"))
		return GraphHubPorts.default_resource_handles(kind)
	if itype == "catchment":
		var out_kind := PbiBiomass.catchment_output_kind(specs)
		return GraphHubPorts.default_catchment_handles(out_kind)
	if itype == "pbi":
		var kind: String = str(specs.get("resource_kind", "water"))
		return GraphHubPorts.default_pbi_handles(kind)
	if itype == "plant" and specs.has("terrace_id"):
		# A terraced field (TerraceField): water in at the top, the harvest
		# (food, or biomass for reeds / coppice), its straw, and the overflow
		# off the lowest paddies.
		var food := TerraceField.makes_food(specs)
		var th: Array = [
			{"id": "water_in", "polarity": "resource", "resource_kind": "water", "rx": 0.25, "ry": 0.0},
			{"id": "sunlight_in", "polarity": "resource", "resource_kind": "sunlight", "rx": 0.6, "ry": 0.0},
			{"id": "harvest_out", "polarity": "resource", "resource_kind": "food" if food else "biomass",
				"rx": 0.22, "ry": 1.0},
			{"id": "water_out", "polarity": "resource", "resource_kind": "water", "rx": 0.78, "ry": 1.0},
		]
		if food:
			th.append({"id": "residue_out", "polarity": "resource", "resource_kind": "biomass",
				"rx": 0.5, "ry": 1.0})
		if TerraceField.wants_fuel(specs):
			th.append({"id": "fuel_in", "polarity": "resource", "resource_kind": "diesel",
				"rx": 0.85, "ry": 0.0})
		return th
	if itype == "plant" and specs.has("sward_id"):
		# A lawn or meadow (GrassSward): rain-fed; its clippings or hay leave
		# as biomass.
		return [
			{"id": "sunlight_in", "polarity": "resource", "resource_kind": "sunlight", "rx": 0.5, "ry": 0.0},
			{"id": "residue_out", "polarity": "resource", "resource_kind": "biomass", "rx": 0.5, "ry": 1.0},
		]
	if itype == "plant" and specs.has("field_id"):
		# A crop on a flat field (FieldCrop, F-054 phase 6): optional irrigation
		# and nutrients in, its straw / tops out as biomass. The crop itself is
		# held fresh on the node, so there is no food port and no water_out.
		# F-054 phase 3: `fresh_out` (kind fresh_crop, never food) is where a
		# crew's pick goes.
		return [
			{"id": "water_in", "polarity": "resource", "resource_kind": "water", "rx": 0.22, "ry": 0.0},
			{"id": "sunlight_in", "polarity": "resource", "resource_kind": "sunlight", "rx": 0.5, "ry": 0.0},
			{"id": "nutrients_in", "polarity": "resource", "resource_kind": "nutrients", "rx": 0.78, "ry": 0.0},
			{"id": "residue_out", "polarity": "resource", "resource_kind": "biomass", "rx": 0.5, "ry": 1.0},
			{"id": "fresh_out", "polarity": "resource", "resource_kind": "fresh_crop", "rx": 0.8, "ry": 1.0},
		]
	if itype == "plant" and bool(specs.get("food_forest", false)):
		# A food forest keeps the generic plant ports (its litter and fallen
		# fruit leave on biomass_out) and adds `fresh_out`: the crop a crew
		# picks, as kind fresh_crop (F-054 phase 3). Not food.
		var ff: Array = (static_handles.get("plant", []) as Array).duplicate()
		ff.append({"id": "fresh_out", "polarity": "resource", "resource_kind": "fresh_crop",
			"rx": 0.8, "ry": 1.0})
		return ff
	if itype == "plant" and float(specs.get("food_fraction", 0.0)) > 0.0:
		# A kitchen garden's product is FOOD: its output port takes a food
		# store (ResourceFlowEngine._process_plant credits the edible share).
		var out: Array = []
		for h in (static_handles.get("plant", []) as Array):
			var hd: Dictionary = (h as Dictionary).duplicate()
			if str(hd.get("id", "")) == "biomass_out":
				hd["resource_kind"] = "food"
				hd["rx"] = 0.35
			out.append(hd)
		# What is not eaten (stalks, leaves, vines) leaves as biomass.
		out.append({"id": "residue_out", "polarity": "resource", "resource_kind": "biomass",
			"rx": 0.7, "ry": 1.0})
		return out
	# A network node (switch, access point, server, controller board) has its
	# type's own ports plus its data ports (ScadaNet).
	var net_role := ScadaNet.role_of(item)
	if not net_role.is_empty():
		var with_data: Array = (static_handles.get(itype, []) as Array).duplicate()
		# The type's bottom port would sit under the data ports.
		with_data = with_data.filter(func(h: Variant) -> bool:
			return not (h is Dictionary and is_equal_approx(float((h as Dictionary).get("ry", 0.0)), 1.0)))
		with_data.append_array(ScadaNet.data_handles(net_role, specs))
		if GraphDcLoad.is_dc_capable(item):
			with_data.append_array(GraphDcLoad.dc_handles())
		return with_data
	# A plain controller has a load output only when it is rated for one
	# (a charge controller's load terminal, a DC-DC converter's output).
	if itype == "controller":
		var hs: Array = static_handles.get(itype, []) as Array
		if str(specs.get("kind", "")) == "dc_dc":
			# A DC-DC converter: the bank in, its load output out. No PV, no AC.
			return hs.filter(func(h: Variant) -> bool:
				var hid := str((h as Dictionary).get("id", ""))
				return hid.begins_with("battery") or hid.begins_with("load"))
		if float(specs.get("max_load_amps", 0.0)) > 0.0:
			return hs
		return hs.filter(func(h: Variant) -> bool:
			return not str((h as Dictionary).get("id", "")).begins_with("load"))
	# A load that runs on DC (F-021): its + and − terminals beside the AC input.
	if GraphDcLoad.is_dc_capable(item):
		var with_dc: Array = (static_handles.get(itype, []) as Array).duplicate()
		with_dc.append_array(GraphDcLoad.dc_handles())
		return with_dc
	return static_handles.get(itype, []) as Array


static func format_soc_protection(specs: Dictionary) -> String:
	var shut := float(specs.get("soc_shutdown_pct", 10.0))
	var resume := float(specs.get("soc_resume_pct", 20.0))
	return I18n.f("SOC protect: OFF <= {shut}%, ON >= {resume}%", {"shut": "%.0f" % shut, "resume": "%.0f" % resume})


static func format_overload_protection(specs: Dictionary) -> String:
	var watts := float(specs.get("overload_watts", 3500.0))
	var delay_s := float(specs.get("overload_duration_s", 10.0))
	var lockout_s := float(specs.get("overload_lockout_s", 30.0))
	return I18n.f("Overload: {watts}W for {delay_s}s => {lockout_s}s lockout", {"watts": "%.0f" % watts, "delay_s": "%.0f" % delay_s, "lockout_s": "%.0f" % lockout_s})
