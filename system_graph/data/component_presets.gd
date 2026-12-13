class_name ComponentPresets
extends RefCounted
## Static catalogue of component presets ported from the LinkageLab webapp.
## All values are in SI units (W, V, A, kWh).  Costs are in USD.
## Node type strings must match GraphCanvas.HANDLES / NODE_SIZES keys.

const _GraphCanvas := preload("res://system_graph/graph_canvas.gd")


## Canonical library-spawn footprint from NODE_SIZES (Phase 4).
## The shipped preset whose specs carry this `turbine_kind` (e.g.
## "powerspout_pelton"), or {}. What the stream→penstock tool seats when no
## turbine stands near the reach.
static func preset_with_turbine_kind(turbine_kind: String) -> Dictionary:
	for cat in CATEGORIES:
		for p in ((cat as Dictionary).get("presets", []) as Array):
			var sp: Dictionary = (p as Dictionary).get("specs", {}) as Dictionary
			if str(sp.get("turbine_kind", "")) == turbine_kind:
				return (p as Dictionary).duplicate(true)
	return {}


## The "Pelton (designed wheel)" preset carrying a design: the wheel's specs
## (PeltonLabDesign.turbine_patch) and its name.
static func designed_pelton_preset(spec: Dictionary) -> Dictionary:
	var p := find_preset_by_label("Pelton (designed wheel)")
	if p.is_empty():
		return {}
	var d := PeltonLabDesign.solve(spec)
	var sp: Dictionary = p["specs"]
	var patch := PeltonLabDesign.turbine_patch(d)
	for k in patch:
		sp[k] = patch[k]
	sp["name"] = str(d["spec"]["name"])
	sp["gross_head_m"] = float(d["spec"]["site"]["gross_head_m"])
	sp["penstock_length_m"] = float(d["spec"]["site"]["pipe_len_m"])
	sp["penstock_diameter_mm"] = float(d["spec"]["site"]["pipe_d_mm"])
	p["specs"] = sp
	return p


## The "Wind turbine (designed)" preset carrying a design: its solved power
## and speed curves and summary (WindLabDesign.graph_patch) and its name.
static func designed_wind_preset(spec: Dictionary) -> Dictionary:
	var p := find_preset_by_label("Wind turbine (designed)")
	if p.is_empty():
		return {}
	var d := WindLabDesign.solve(spec)
	var sp: Dictionary = p["specs"]
	var patch := WindLabDesign.graph_patch(d)
	for k in patch:
		sp[k] = patch[k]
	sp["name"] = str(d["spec"]["name"])
	sp["cost"] = float(WindLabDesign.bom_total(d)["cost"])
	p["specs"] = sp
	p["icon"] = "🌀" if bool(d["vawt"]) else "🌬"
	return p


## The "Solar concentrator (designed)" preset carrying a design from the
## concentrator designer (CspLabDesign.graph_patch) and its name.
static func designed_csp_preset(spec: Dictionary) -> Dictionary:
	var p := find_preset_by_label("Solar concentrator (designed)")
	if p.is_empty():
		return {}
	var d := CspLabDesign.solve(spec)
	var sp: Dictionary = p["specs"]
	var patch := CspLabDesign.graph_patch(d)
	for k in patch:
		sp[k] = patch[k]
	sp["name"] = str(d["spec"]["name"])
	p["specs"] = sp
	return p


## The "FarmBot bed (designed)" preset carrying a design from the FarmBot
## designer: the bed's area, the kit's price, its name.
static func designed_farmbot_preset(spec: Dictionary) -> Dictionary:
	var p := find_preset_by_label("FarmBot bed (designed)")
	if p.is_empty():
		return {}
	var d := FarmBotDesign.solve(spec)
	var sp: Dictionary = p["specs"]
	for k in FarmBotDesign.graph_specs(d):
		sp[k] = FarmBotDesign.graph_specs(d)[k]
	sp["farmbot_spec"] = FarmBotSpec.to_json_safe(d["spec"])
	sp["cost"] = FarmBotSpec.kit_price_usd(d["spec"])
	sp["name"] = str(d["spec"]["name"])
	p["specs"] = sp
	return p


static func spawn_dimensions(preset: Dictionary) -> Vector2:
	var t := str(preset.get("type", ""))
	return Vector2(_GraphCanvas.default_width(t), _GraphCanvas.default_height(t))

# ---------------------------------------------------------------------------
# Solar Panels  (type = "panel")
# ---------------------------------------------------------------------------
const PANELS: Array = [
	{
		"type": "panel", "label": "Generic 250W", "icon": "☀",
		"width": 120.0, "height": 100.0,
		"specs": { "name": "Generic 250W",         "wmp": 250.0, "voc": 37.5, "vmp": 30.5, "isc": 8.80, "imp": 8.20, "cost": 120.0 },
	},
	{
		"type": "panel", "label": "Alrska Flex 100W", "icon": "☀",
		"width": 120.0, "height": 100.0,
		"specs": { "name": "Alrska Flexible 100W", "wmp": 100.0, "voc": 21.6, "vmp": 18.0, "isc": 6.10, "imp": 5.56, "cost":  80.0 },
	},
	{
		"type": "panel", "label": "EcoFlow 400W Rigid", "icon": "☀",
		"width": 120.0, "height": 100.0,
		"specs": { "name": "EcoFlow 400W Rigid",   "wmp": 400.0, "voc": 48.0, "vmp": 41.0, "isc":11.00, "imp": 9.76, "cost": 300.0 },
	},
	# JA Solar JAM60S20-380/MR (120 half-cell mono PERC), STC: Pmax 380 W,
	# Vmp 34.77 V, Imp 10.93 A, Voc 41.62 V, Isc 11.47 A, Voc −0.272 %/°C,
	# Pmax −0.35 %/°C (manufacturer data as listed by sun.store).
	{
		"type": "panel", "label": "JA Solar 380W", "icon": "☀",
		"width": 120.0, "height": 100.0,
		"specs": { "name": "JA Solar JAM60S20 380W", "wmp": 380.0, "voc": 41.62, "vmp": 34.77, "isc": 11.47, "imp": 10.93,
			"voc_temp_coeff_pct": -0.272, "pmax_temp_coeff_pct": -0.35, "cost": 160.0 },
	},
	{
		"type": "panel", "label": "REC Alpha 410W", "icon": "☀",
		"width": 120.0, "height": 100.0,
		"specs": { "name": "REC Alpha Pure 410W",  "wmp": 410.0, "voc": 40.5, "vmp": 34.2, "isc":12.70, "imp":12.00, "cost": 350.0 },
	},
	{
		"type": "panel", "label": "SunPower Maxeon 430W", "icon": "☀",
		"width": 120.0, "height": 100.0,
		"specs": { "name": "SunPower Maxeon 430W", "wmp": 430.0, "voc": 47.6, "vmp": 39.8, "isc":11.50, "imp":10.81, "cost": 450.0 },
	},
	{
		"type": "panel", "label": "BougeRV CIGS 200W", "icon": "☀",
		"width": 120.0, "height": 100.0,
		"specs": { "name": "BougeRV CIGS 200W",    "wmp": 200.0, "voc": 34.0, "vmp": 28.0, "isc": 7.50, "imp": 7.14, "cost": 280.0 },
	},
	# Solar Bootcamp trainer panel — 40 Voc / 300 W so the curriculum's numbers
	# land exactly (4S = 160 V > a 150 V controller; 3S2P of six = 120 Voc).
	{
		"type": "panel", "label": "Trainer 300W", "icon": "🎓",
		"width": 120.0, "height": 100.0,
		"specs": { "name": "Trainer 300W (40 Voc)", "wmp": 300.0, "voc": 40.0, "vmp": 32.0, "isc": 9.90, "imp": 9.40, "cost": 200.0 },
	},
]

# ---------------------------------------------------------------------------
# Batteries  (type = "battery")
# ---------------------------------------------------------------------------
# Each battery below is a Battery Lab design (core/batterylab/batt_presets.gd,
# `battery_preset`) built from its cells: its voltage, Ah, kWh and BMS limits
# (max_charge_a / max_discharge_a / charge_temp_min_c, honoured by SolarUI) come
# from the design. The cost is the market price. "Design this battery…" in the
# inspector opens the design.
const BATTERIES: Array = [
	{
		"type": "battery", "label": "12V 100Ah LiFePO4", "icon": "🔋",
		"width": 110.0, "height": 80.0,
		"specs": { "name": "12V 100Ah LiFePO4", "chemistry": "LFP", "voltage": 12.8, "ah": 105.0, "kwh": 1.344, "soc": 0.80, "cost": 349.0, "max_charge_a": 100.0, "max_discharge_a": 100.0, "charge_temp_min_c": 0.0, "cells_s": 4, "bms_id": "builtin_dropin_100", "round_trip_eff": 0.95, "chem_detail": "LFP", "battery_preset": "dropin_12v_105" },
	},
	{
		"type": "battery", "label": "12V 200Ah LiFePO4", "icon": "🔋",
		"width": 110.0, "height": 80.0,
		"specs": { "name": "12V 200Ah LiFePO4", "chemistry": "LFP", "voltage": 12.8, "ah": 210.0, "kwh": 2.688, "soc": 0.80, "cost": 599.0, "max_charge_a": 100.0, "max_discharge_a": 100.0, "charge_temp_min_c": 0.0, "cells_s": 4, "bms_id": "jbd_4s_100a", "round_trip_eff": 0.95, "chem_detail": "LFP", "battery_preset": "dropin_12v_210" },
	},
	{
		"type": "battery", "label": "12V 100Ah AGM", "icon": "🔋",
		"width": 110.0, "height": 80.0,
		"specs": { "name": "12V 100Ah AGM", "chemistry": "SLA", "voltage": 12.0, "ah": 100.0, "kwh": 1.2, "soc": 0.50, "cost": 249.0, "max_charge_a": 30.0, "max_discharge_a": 100.0, "charge_temp_min_c": -20.0, "cells_s": 6, "bms_id": "", "round_trip_eff": 0.85, "chem_detail": "AGM", "battery_preset": "agm_12v_100" },
	},
	{
		"type": "battery", "label": "48V 50Ah LiFePO4", "icon": "🔋",
		"width": 100.0, "height": 136.0,
		"specs": { "name": "48V 50Ah LiFePO4", "chemistry": "LFP", "voltage": 51.2, "ah": 50.0, "kwh": 2.56, "soc": 0.80, "cost": 549.0, "max_charge_a": 50.0, "max_discharge_a": 100.0, "charge_temp_min_c": 0.0, "cells_s": 16, "bms_id": "builtin_rack_100", "round_trip_eff": 0.95, "chem_detail": "LFP", "battery_preset": "rack_48v_50" },
	},
	{
		"type": "battery", "label": "48V 100Ah LiFePO4", "icon": "🔋",
		"width": 110.0, "height": 80.0,
		"specs": { "name": "48V 100Ah LiFePO4", "chemistry": "LFP",      "voltage": 51.2, "ah": 100.0, "kwh": 5.12, "soc": 0.80, "cost": 1500.0 },
	},
	{
		"type": "battery", "label": "EG4 48V 200Ah", "icon": "🔋",
		"width": 110.0, "height": 80.0,
		"specs": { "name": "EG4 48V 200Ah LiFePO4", "chemistry": "LFP", "voltage": 51.2, "ah": 230.0, "kwh": 11.776, "soc": 0.80, "cost": 2199.0, "max_charge_a": 200.0, "max_discharge_a": 200.0, "charge_temp_min_c": 0.0, "cells_s": 16, "bms_id": "builtin_rack_200", "round_trip_eff": 0.95, "chem_detail": "LFP", "battery_preset": "rack_48v_230" },
	},
	# A 20.8 kWh 48 V LiFePO4 bank (the Mt Vernon site's EG4 bank): 51.2 V
	# nominal (16S LFP) × 406.25 Ah. Model a different total by editing kwh/ah.
	{
		"type": "battery", "label": "EG4 48V 20.8 kWh Bank", "icon": "🔋",
		"width": 110.0, "height": 80.0,
		"specs": { "name": "EG4 48V 20.8 kWh LiFePO4", "chemistry": "LFP", "voltage": 51.2, "ah": 406.25, "kwh": 20.8, "soc": 0.80, "cost": 5200.0 },
	},
	{
		"type": "battery", "label": "Server Rack 48V 100Ah", "icon": "🔋",
		"width": 110.0, "height": 80.0,
		"specs": { "name": "Server Rack 48V 100Ah", "chemistry": "LFP", "voltage": 51.2, "ah": 105.0, "kwh": 5.376, "soc": 0.80, "cost": 1099.0, "max_charge_a": 100.0, "max_discharge_a": 100.0, "charge_temp_min_c": 0.0, "cells_s": 16, "bms_id": "builtin_rack_100", "round_trip_eff": 0.95, "chem_detail": "LFP", "battery_preset": "rack_48v_105" },
	},
]

# ---------------------------------------------------------------------------
# Charge Controllers / Inverters  (type = "controller")
# ---------------------------------------------------------------------------
const CONTROLLERS: Array = [
	{
		"type": "controller", "label": "EcoWorthy SL3500", "icon": "🎛",
		"width": 140.0, "height": 120.0,
		"specs": { "controller_preset": "ecoworthy_sl3500",
			"name": "EcoWorthy SL3500 Hybrid", "max_voc": 450.0, "max_charge_amps": 80.0,
			"max_pv_watts": 3500.0, "cost": 900.0, "overload_watts": 3500.0,
			"overload_duration_s": 10.0, "overload_lockout_s": 30.0,
		},
	},
	{
		"type": "controller", "label": "Generic MPPT 150/50", "icon": "🎛",
		"width": 140.0, "height": 120.0,
		"specs": { "controller_preset": "generic_mppt_150_50", "name": "Generic MPPT 150/50",       "max_voc": 150.0, "max_charge_amps": 50.0, "max_pv_watts": 2400.0, "cost": 250.0 },
	},
	{
		"type": "controller", "label": "Victron 150/35", "icon": "🎛",
		"width": 140.0, "height": 120.0,
		"specs": { "controller_preset": "victron_ss_150_35", "name": "Victron SmartSolar 150/35", "max_voc": 150.0, "max_charge_amps": 35.0, "max_pv_watts": 2000.0, "cost": 207.0 },
	},
	{
		"type": "controller", "label": "Victron 100/20", "icon": "🎛",
		"width": 140.0, "height": 120.0,
		# Load output 20 A (SmartSolar 100/20 has one; its cut-off is set in
		# VictronConnect, so ours is the flagged 20 % / 40 % estimate).
		"specs": { "controller_preset": "victron_ss_100_20", "name": "Victron SmartSolar 100/20", "max_voc": 100.0, "max_charge_amps": 20.0, "max_pv_watts":  580.0, "cost": 100.0,
			"max_load_amps": 20.0 },
	},
	{
		"type": "controller", "label": "Renogy Rover 40A", "icon": "🎛",
		"width": 140.0, "height": 120.0,
		# Load output 20 A (transcribed, not checked against the data sheet).
		"specs": { "controller_preset": "renogy_rover_40", "name": "Renogy Rover 40A MPPT",     "max_voc": 100.0, "max_charge_amps": 40.0, "max_pv_watts": 1040.0, "cost": 160.0,
			"max_load_amps": 20.0 },
	},
	{
		"type": "controller", "label": "PowMR 5000W Hybrid", "icon": "🎛",
		"width": 140.0, "height": 120.0,
		"specs": { "controller_preset": "powmr_5000", "name": "PowMR 5000W Hybrid Inv.",   "max_voc": 500.0, "max_charge_amps": 80.0, "max_pv_watts": 5500.0, "cost": 650.0 },
	},
	{
		"type": "controller", "label": "EcoFlow DELTA Pro", "icon": "🎛",
		"width": 140.0, "height": 120.0,
		"specs": { "controller_preset": "ecoflow_delta_pro", "name": "EcoFlow DELTA Pro",         "max_voc": 150.0, "max_charge_amps": 15.0, "max_pv_watts": 1600.0, "cost":3000.0 },
	},
	# EG4 6000XP — EG4 Electronics data sheet v1.4.4 (2025): DC input 100–480 V,
	# startup 100 V, MPPT operating window 120–385 V (nominal 320 V), 2 MPPTs ×
	# 17 A usable / 25 A short-circuit, 8000 W utilized PV (4000 W per MPPT),
	# battery 48 V nominal (46.4–60 V Li), charge 125 A, discharge 140 A, 6000 W
	# AC out, MPPT 99 %, charge/discharge 93 %, idle ~50 W on battery.
	{
		"type": "controller", "label": "EG4 6000XP", "icon": "🎛",
		"width": 140.0, "height": 120.0,
		"specs": { "controller_preset": "eg4_6000xp", "name": "EG4 6000XP Hybrid", "max_voc": 480.0, "max_charge_amps": 125.0,
			"max_pv_watts": 8000.0, "max_pv_watts_per_mppt": 4000.0, "mppt_count": 2,
			"mppt_min_v": 120.0, "mppt_max_v": 385.0, "startup_v": 100.0,
			"max_input_amps": 17.0, "max_isc_amps": 25.0,
			"overload_watts": 6000.0, "overload_duration_s": 10.0, "overload_lockout_s": 30.0,
			"idle_w": 50.0, "mppt_efficiency": 0.99, "charge_efficiency": 0.93,
			"cost": 1500.0 },
	},
	# Solar Bootcamp trainer controllers. The PWM's 50 V ceiling takes ONE 40 Voc
	# trainer panel but faults on any series pair; 10 A × 12 V bus = the 120 W
	# lesson. The MPPT 150/30 is the curriculum's "30 A, 150 V" reference unit
	# (360 / 720 / 1200 W as the bank climbs 12 → 24 → 48 V).
	# F-021 Phase 2: a DC-DC converter. Its battery side takes the bank, its
	# load output feeds 12 V loads; the battery pays their watts ÷ 87 %
	# (Victron Orion-Tr Smart 12/12-30 data sheet, isolated; 30 A out).
	{
		"type": "controller", "label": "Victron Orion 12/12-30 (DC-DC)", "icon": "🔁",
		"width": 140.0, "height": 120.0,
		"specs": { "controller_preset": "victron_orion_12_12_30", "name": "Victron Orion-Tr Smart 12/12-30",
			"kind": "dc_dc", "system_voltage": 12, "max_charge_amps": 30.0, "max_voc": 0.0, "max_pv_watts": 0.0,
			"conversion_efficiency": 0.87, "cost": 246.0 },
	},
	{
		"type": "controller", "label": "Trainer PWM 10A", "icon": "🎓",
		"width": 140.0, "height": 120.0,
		"specs": { "controller_preset": "trainer_pwm_10", "name": "Trainer PWM 12V 10A",       "max_voc":  50.0, "max_charge_amps": 10.0, "max_pv_watts":  300.0, "cost":  30.0 },
	},
	{
		"type": "controller", "label": "Trainer MPPT 150/30", "icon": "🎓",
		"width": 140.0, "height": 120.0,
		"specs": { "controller_preset": "trainer_mppt_150_30", "name": "Trainer MPPT 150V 30A",     "max_voc": 150.0, "max_charge_amps": 30.0, "max_pv_watts": 2000.0, "cost": 180.0 },
	},
]

# ---------------------------------------------------------------------------
# Appliances & Loads  (type = "appliance")
# ---------------------------------------------------------------------------
const APPLIANCES: Array = [
	{
		"type": "appliance", "label": "Custom Load",     "icon": "⚡",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "Custom Load",         "max_watts": 100.0, "avg_watts":   50.0 },
	},
	# F-021 Phase 2: loads that run on DC. Wire their DC + / − to the battery
	# (or a controller's load output, or a DC-DC converter) and they run off
	# the bank with no inverter in the way.
	{
		"type": "appliance", "label": "12 V Fridge (DC)", "icon": "🧊",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "12 V Compressor Fridge", "max_watts": 60.0, "avg_watts": 20.0,
			"dc_in": true, "dc_v": 12.0 },
	},
	{
		"type": "appliance", "label": "12 V LED Lights (DC)", "icon": "💡",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "12 V LED Lights", "max_watts": 12.0, "avg_watts": 10.0,
			"dc_in": true, "dc_v": 12.0, "signature_family": "steady" },
	},
	{
		"type": "appliance", "label": "12 V Router (DC)", "icon": "📶",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "12 V Router", "max_watts": 15.0, "avg_watts": 10.0,
			"dc_in": true, "dc_v": 12.0, "signature_family": "steady" },
	},
	{
		"type": "appliance", "label": "LED Light",       "icon": "💡",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "LED Light",           "max_watts":  15.0, "avg_watts":   10.0,
			"signature_family": "steady" },
	},
	{
		"type": "appliance", "label": "Laptop",          "icon": "💻",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "Laptop",              "max_watts":  65.0, "avg_watts":   45.0,
			"signature_family": "battery", "capacity_wh": 70.0 },
	},
	{
		"type": "appliance", "label": "Desktop PC",      "icon": "🖥",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "Desktop PC",          "max_watts": 500.0, "avg_watts":  200.0,
			"signature_family": "steady" },
	},
	{
		"type": "appliance", "label": "TV (LED 55\")",   "icon": "📺",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "TV (LED 55\")",       "max_watts": 120.0, "avg_watts":   80.0,
			"signature_family": "steady" },
	},
	{
		"type": "appliance", "label": "Refrigerator",    "icon": "🧊",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "Refrigerator",        "max_watts": 400.0, "avg_watts":  150.0,
			"signature_family": "inductive_cyclic" },
	},
	{
		"type": "appliance", "label": "Space Heater",    "icon": "🔥",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "Space Heater",        "max_watts":1500.0, "avg_watts": 1500.0,
			"signature_family": "resistive_cycle" },
	},
	{
		"type": "appliance", "label": "Window AC",       "icon": "❄",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "Window AC",           "max_watts":1400.0, "avg_watts": 1000.0,
			"signature_family": "inductive_cyclic" },
	},
	{
		"type": "appliance", "label": "EUC/Ebike Charger","icon": "🛴",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "EUC/Ebike Charger",   "max_watts": 300.0, "avg_watts":  250.0,
			"signature_family": "battery", "capacity_wh": 500.0 },
	},
	{
		"type": "appliance", "label": "Phone Charger",   "icon": "📱",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "Phone Charger",       "max_watts":  20.0, "avg_watts":   15.0,
			"signature_family": "battery", "capacity_wh": 15.0 },
	},
	# Wave 8 lights-as-wires: the AC wire INTO these loads renders in 3D as the
	# light string itself (ConduitKinds light kinds — bulbs along a catenary).
	# `light_conduit` auto-sets conduit_type on connect (GraphModel.add_connection);
	# `watts_per_m` scales the draw with the routed 3D length (GraphAcLoad).
	{
		"type": "appliance", "label": "Patio String Lights", "icon": "🌃",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "Patio String Lights", "max_watts": 50.0, "avg_watts": 33.0,
			"watts_per_m": 3.3, "light_conduit": "led_patio", "signature_family": "steady" },
	},
	{
		"type": "appliance", "label": "LED Strip (12 V)", "icon": "🟨",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "LED Strip (12 V)",    "max_watts": 90.0, "avg_watts": 70.0,
			"watts_per_m": 14.0, "light_conduit": "led_strip", "signature_family": "steady" },
	},
	{
		"type": "appliance", "label": "Fairy Lights",     "icon": "✨",
		"width": 160.0, "height": 104.0,
		"specs": { "name": "Fairy Lights",        "max_watts": 12.0, "avg_watts": 6.0,
			"watts_per_m": 0.6, "light_conduit": "led_fairy", "signature_family": "steady" },
	},
]

# ---------------------------------------------------------------------------
# Processors  (type = "processor")
# Energy via power_in (AC, top port) or energy_in (other kinds, top port).
# Resource I/O on left (in) / right (out).
# ---------------------------------------------------------------------------
const PROCESSORS: Array = [
	# The gap node (resource composition plan Phase 8): a placeholder for a
	# machine nobody has built yet. It takes what its inputs offer, delivers
	# what its outputs ask as far as the elements coming in allow, and meters
	# it into a design brief. Add its inputs and outputs in the inspector.
	{
		"type": "processor", "label": "Design gap (placeholder)", "icon": "❓",
		"width": 150.0, "height": 120.0,
		"specs": {
			"name": "Gap: a machine to design", "role": "design_gap",
			"watts": 0.0, "cost": 0.0, "energy_source": "", "efficiency": 1.0,
			"gap_kwh_per_kg": -1.0, "requested_state": "on",
			"inputs": [], "outputs": [],
		},
	},
	{
		"type": "processor", "label": "Water Pump",    "icon": "💧",
		"width": 130.0, "height": 120.0,
		"specs": {
			"name": "Water Pump", "watts": 500.0, "cost": 80.0, "signature_family": "inductive_start",
			"unit_ops": ["pumping"],
			"energy_source": "ac",
			"efficiency": 0.92, "energy_wh_per_unit": 10.0,
			"inputs": [],
			"outputs": [{"kind": "water", "rate": 50.0, "unit": "L/h"}],
			"output_rate": "50 L/h",
		},
	},
	{
		# Precious Plastic shredder — waste → flake feedstock for printers/extruders.
		"type": "processor", "label": "PP Shredder", "icon": "✂",
		"width": 140.0, "height": 130.0,
		"specs": {
			"name": "PP Shredder", "watts": 600.0, "cost": 450.0, "signature_family": "inductive_start",
			"unit_ops": ["shredding"],
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"kind": "pp_shredder",
			"requested_state": "on",
			"daily_note": "Precious Plastic shredder: plastic waste 5 kg/h + 600 W AC → plastic flake 5 kg/h.",
			"inputs": [{"kind": "plastic_waste", "rate": 5.0, "unit": "kg/h"}],
			"outputs": [{"kind": "plastic_flake", "rate": 5.0, "unit": "kg/h"}],
			"model_id": "pp_shredder",
		},
	},
	{
		# Precious Plastic injection machine (~1.5–2 kW barrel heaters + manual
		# lever). ~150 g parts on a ~5 min heat-inject cycle → 12 parts/h from
		# 1.8 kg/h of flake. io_absolute: parts/h vs kg/h must not min-squash.
		# Closes the plastic loop the shredder starts: waste → flake → parts
		# (the sheet press and beam extruder cover the big-format outputs).
		"type": "processor", "label": "PP Injection Molder", "icon": "🧩",
		"width": 150.0, "height": 140.0,
		"specs": {
			"name": "PP Injection Molder", "watts": 1800.0, "cost": 1400.0,
			"unit_ops": ["molding"],
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 150.0,
			"io_absolute": true,
			"daily_note": "Flake 1.8 kg/h + 1.8 kW → 12 parts/h (~150 g each, ~5 min cycles). Precious Plastic injection workspace.",
			"inputs": [{"kind": "plastic_flake", "rate": 1.8, "unit": "kg/h"}],
			"outputs": [{"kind": "finished_part", "rate": 12.0, "unit": "units/h"}],
		},
	},
	# --- typed packaging-waste recyclers (food/waste realism pass, Phase 4) ---
	{
		# Takes the can stream at scrap metal's own 15/85 alu/steel mix, so
		# the elements close exactly. Both bins must hold stock (the engine's
		# all-or-nothing input gate) — which reads as the real thing: you
		# bale when you have a load, and the bins buffer between unpacks.
		"type": "processor", "label": "Can Crusher & Baler", "icon": "🥫",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Can Crusher & Baler", "watts": 240.0, "cost": 900.0,
			"unit_ops": ["can_crushing"],
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"requested_state": "on",
			"daily_note": "Cans 3 kg/h (alu 0.45 + steel 2.55, scrap metal's own mix) + 240 W → scrap metal 3 kg/h (~0.08 kWh/kg, small-baler class, est).",
			"inputs": [
				{"kind": "alu_waste", "rate": 0.45, "unit": "kg/h"},
				{"kind": "steel_waste", "rate": 2.55, "unit": "kg/h"},
			],
			"outputs": [{"kind": "scrap_metal", "rate": 3.0, "unit": "kg/h"}],
		},
	},
	{
		"type": "processor", "label": "Glass Crusher", "icon": "🫙",
		"width": 140.0, "height": 130.0,
		"specs": {
			"name": "Glass Crusher", "watts": 500.0, "cost": 1200.0,
			"unit_ops": ["glass_crushing"],
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"requested_state": "on",
			"daily_note": "Container glass 10 kg/h + 500 W → cullet 10 kg/h (~0.05 kWh/kg, small jaw/hammer crusher class, est). Cullet packs ~5x tighter than whole bottles.",
			"inputs": [{"kind": "glass_waste", "rate": 10.0, "unit": "kg/h"}],
			"outputs": [{"kind": "cullet", "rate": 10.0, "unit": "kg/h"}],
		},
	},
	{
		# Shredded card and paper leave as the game's one `biomass` kind so
		# the compost bays and the biochar reactor take them unchanged.
		# PresetBalance.EXCEPTIONS carries the N difference (clean fibre has
		# almost none; the shared biomass kind's protein says otherwise).
		"type": "processor", "label": "Cardboard Shredder", "icon": "📦",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Cardboard Shredder", "watts": 300.0, "cost": 650.0,
			"unit_ops": ["card_shredding"],
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"requested_state": "on",
			"daily_note": "Cardboard 4 + paper 1 kg/h + 300 W → shredded fibre 5 kg/h as compost feed (~0.06 kWh/kg, garden-shredder class, est).",
			"inputs": [
				{"kind": "cardboard_waste", "rate": 4.0, "unit": "kg/h"},
				{"kind": "paper_waste", "rate": 1.0, "unit": "kg/h"},
			],
			"outputs": [{"kind": "biomass", "rate": 5.0, "unit": "kg/h"}],
		},
	},
	{
		"type": "processor", "label": "Biochar Reactor", "icon": "🔥",
		"width": 150.0, "height": 140.0,
		"specs": {
			"name": "Biochar Reactor", "watts": 1200.0, "cost": 2200.0,
			"energy_source": "ac",
			"efficiency": 0.88, "energy_wh_per_unit": 240.0,
			"unit_ops": ["pyrolysis"],
			# Sealed and heated by its elements: no air in or out. The rates
			# close carbon, hydrogen and oxygen with the feed's composition
			# (MassBalance; tools/diag/preset_tune.gd): char ~30 % of the dry
			# feed (slow pyrolysis at ~500 °C), the moisture and reaction water
			# leaving as wood vinegar, a little gas. The condenser's cooling
			# water is a closed loop, so it leaves as HEAT (30 L/h warmed
			# 45 K = 1.6 kW), not water made from nothing; optional.
			"daily_note": "Biomass 8 kg/h + 1.2 kW → 2.24 kg/h biochar + 0.5 m³/h gas + 2.5 L/h wood vinegar + 2.5 kg/h tar, and 1.6 kW of warm cooling water.",
			"inputs": [{"kind": "biomass", "rate": 8.0, "unit": "kg/h"}],
			"outputs": [
				{"kind": "biochar", "rate": 2.24, "unit": "kg/h"},
				{"kind": "thermal", "rate": 1.6, "unit": "kW", "optional": true, "label": "Cooling water heat"},
				{"kind": "woodgas", "rate": 0.5, "unit": "m³/h"},
				# The condensers' drains (appended: the first three keep
				# their handles). A lab run's summary (TC Process Lab: Use
				# this run on the graph) replaces these rates with a batch.
				{"kind": "wood_vinegar", "rate": 2.5, "unit": "L/h"},
				{"kind": "tar", "rate": 2.5, "unit": "kg/h"},
			],
			# The tri-clamp designer's reactor (TcPresets.biochar_reactor):
			# its feed, woodgas and warm cooling-water ends are this node's
			# ports in 3D. The static drum GLB stays as "biochar_reactor".
			"model_id": "tclab_biochar_reactor",
		},
	},
	{
		"type": "processor", "label": "Biochar Kiln (scrap lumber)", "icon": "🪵",
		"width": 150.0, "height": 140.0,
		"specs": {
			# Salvaged timber and plywood (resource composition plan Phase 9):
			# a retort kiln, sealed, heated by its own elements. Char ~30 % of
			# the dry wood at ~500 °C (Lehmann & Joseph 2015); the woodgas,
			# wood vinegar and tar rates are solved so C, H and O close against
			# the lumber's make-up (tools/diag/preset_tune.gd).
			"name": "Biochar Kiln (scrap lumber)", "watts": 900.0, "cost": 1400.0,
			"energy_source": "ac",
			"efficiency": 0.88, "energy_wh_per_unit": 150.0,
			# Each port at its own rate (a gas in m³/h must not set the pace).
			"io_absolute": true,
			"unit_ops": ["pyrolysis"],
			"daily_note": "Lumber 6 kg/h + 0.9 kW → 1.6 kg/h biochar + 0.49 m³/h gas + 1.09 L/h wood vinegar + 2.93 kg/h tar.",
			"inputs": [{"kind": "lumber", "rate": 6.0, "unit": "kg/h"}],
			"outputs": [
				{"kind": "biochar", "rate": 1.6, "unit": "kg/h"},
				{"kind": "woodgas", "rate": 0.49, "unit": "m³/h"},
				{"kind": "wood_vinegar", "rate": 1.09, "unit": "L/h"},
				{"kind": "tar", "rate": 2.93, "unit": "kg/h"},
			],
		},
	},
	{
		# The Biochar Reactor with its heating elements swapped for a drip-fed
		# oil burner under a fire jacket: it burns the tar it makes to heat the
		# next charge (a fired retort; the Adam and Exeter retorts burn their
		# pyrolysis vapours under the drum the same way). The electric reactor
		# puts ~1.1–1.2 kW into the charge; a fired jacket passes about half
		# of the fuel's heat (est), so it burns ~2.4 kW of tar at 16 MJ/kg
		# (Bridgwater 2012) = 0.55 kg/h at these rates. A lab batch (10 kg of
		# chips, 4.5 kWh: core/simkit/recipes/biochar_reactor_tarfired.json)
		# burns 2.0 of the 2.6 kg of tar its charge gives back.
		# 90 W runs the blower, the drip pump and the controller. Start it
		# with a few kilograms of tar from an electric run. The flue's CO2 and
		# water close the balance (air "burn").
		"type": "processor", "label": "Biochar Reactor (tar-fired)", "icon": "🔥",
		"width": 150.0, "height": 140.0,
		"specs": {
			"name": "Biochar Reactor (tar-fired)", "watts": 90.0, "cost": 2600.0,
			"energy_source": "ac",
			"efficiency": 0.88,
			"unit_ops": ["pyrolysis", "combustion"],
			"air": "burn",
			"daily_note": "Biomass 8 kg/h + tar 0.55 kg/h + 90 W → 2.24 kg/h biochar + 0.5 m³/h gas + 2.5 L/h wood vinegar + 2.5 kg/h tar. Needs a few kg of tar to light.",
			"inputs": [
				{"kind": "biomass", "rate": 8.0, "unit": "kg/h"},
				{"kind": "tar", "rate": 0.55, "unit": "kg/h", "label": "Burner fuel"},
			],
			"outputs": [
				{"kind": "biochar", "rate": 2.24, "unit": "kg/h"},
				{"kind": "thermal", "rate": 1.6, "unit": "kW", "optional": true, "label": "Cooling water heat"},
				{"kind": "woodgas", "rate": 0.5, "unit": "m³/h"},
				{"kind": "wood_vinegar", "rate": 2.5, "unit": "L/h"},
				{"kind": "tar", "rate": 2.5, "unit": "kg/h"},
			],
			"model_id": "tclab_biochar_reactor",
		},
	},
	{
		# Wood vinegar is ~78 % water. Frozen slowly in a chest freezer, it
		# grows ice that leaves the acetic acid, the methanol and the dissolved
		# tars in the liquid (freeze concentration, as done for fruit juice and
		# table vinegar). Drain the concentrate, let the first melt run back
		# into the next batch, and the rest of the ice melts to water clean
		# enough for the beds: per litre of vinegar 0.62 L of water and 0.38 L
		# of wood acid (~18 % acetic acid). Distilling would not do it: the
		# acid boils off with the water (UnitOps "distillation").
		# Power: 0.62 kg of ice a litre at ~0.08 kWh/kg (a freezer's COP ~1.5
		# in desert heat, est) = 50 Wh/L; a 50 L freezer working through 2 L
		# an hour draws ~110 W.
		"type": "processor", "label": "Wood Vinegar Freeze Concentrator", "icon": "🧊",
		"width": 150.0, "height": 120.0,
		"specs": {
			"name": "Wood Vinegar Freeze Concentrator", "watts": 110.0, "cost": 450.0,
			"energy_source": "ac",
			"efficiency": 1.0,
			"unit_ops": ["freeze_concentration"],
			"daily_note": "Wood vinegar 2 L/h + 110 W → 1.24 L/h clean melt water for the beds + 0.76 L/h wood acid (~18 % acetic).",
			"inputs": [{"kind": "wood_vinegar", "rate": 2.0, "unit": "L/h"}],
			"outputs": [
				{"kind": "irrigation_water", "rate": 1.24, "unit": "L/h", "label": "Ice melt"},
				{"kind": "wood_acid", "rate": 0.762, "unit": "L/h"},
			],
		},
	},
	{
		# What the acid is good for: methane. Acetic acid is what methanogens
		# eat (CH3COOH → CH4 + CO2), and the methanol and sugar tars go the same
		# way (Buswell). Wood vinegar's phenols poison a plain digester; a bed of
		# biochar takes them up and lets it run (Torri & Fabbri 2014,
		# Bioresource Technology 172: biochar enables anaerobic digestion of the
		# aqueous phase of pyrolysis). An insulated 1 m³ tank fed 0.15 L/h of
		# concentrate (~1.7 kg COD per m³ a day): 80 % of the Buswell methane
		# (est), 0.027 m³/h of biogas ≈ 160 W of heat, the spent char back to
		# the char store (the phenols it holds, a few grams an hour, are left
		# to the air side: the char's own make-up does not carry them), the
		# treated water to the beds.
		# No temperature model: keep it in the sun or with the compost.
		"type": "processor", "label": "Wood Acid Digester (1 m³, biochar bed)", "icon": "♻",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Wood Acid Digester", "watts": 0.0, "cost": 900.0,
			"energy_source": "",
			"efficiency": 1.0,
			"unit_ops": ["anaerobic_digestion"],
			"air": "anaerobic",
			"daily_note": "Wood acid 0.15 L/h + biochar 0.02 kg/h → 0.027 m³/h biogas + 0.1 L/h treated water + 0.02 kg/h spent char.",
			"inputs": [
				{"kind": "wood_acid", "rate": 0.15, "unit": "L/h"},
				{"kind": "biochar", "rate": 0.02, "unit": "kg/h", "label": "Char bed top-up"},
			],
			"outputs": [
				{"kind": "biogas", "rate": 0.027, "unit": "m³/h"},
				{"kind": "irrigation_water", "rate": 0.10, "unit": "L/h", "label": "Treated water"},
				{"kind": "biochar", "rate": 0.02, "unit": "kg/h", "label": "Spent char"},
			],
		},
	},
	{
		# The tri-clamp reactor run as a plastic retort (TcPresets.plastic_retort):
		# shredded polyolefin melts, cracks, and the condensers drop oil and wax;
		# the light gas leaves the last column. The rates below are a fixed guess
		# (io_absolute) until a TC Process Lab run is put on the node ("Use this
		# run on the graph"): the lab's default batch is 8 kg of PP on two 600 W
		# elements. Thermal cracking of PP gives mostly liquids and wax with
		# 10-30 % gas (Scheirs & Kaminsky, Feedstock Recycling and Pyrolysis of
		# Waste Plastics, 2006). The oil and wax leave as `plastic_oil` (a
		# hydrocarbon; `tar` is wood bio-oil); the light gas carries its own
		# mix (C3H6-rich, like the lab's runs); the PET and label oxygen
		# leaves as an aqueous condensate; the coke stays in the retort and is
		# scraped out (retain C). Rates close H and O (MassBalance).
		"type": "processor", "label": "Plastic-to-Fuel Retort", "icon": "⛽",
		"width": 150.0, "height": 140.0,
		"specs": {
			"name": "Plastic-to-Fuel Retort", "watts": 1200.0, "cost": 2400.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 1200.0,
			"io_absolute": true,
			"unit_ops": ["pyrolysis"],
			"retain": ["C"],
			"daily_note": "Shredded plastic 1 kg/h + 1.2 kW -> ~0.5 kg/h pyrolysis oil and wax + ~0.15 m³/h of light gas + a little watery condensate; the coke stays in the retort. A TC Process Lab run replaces these rates with its batch.",
			"inputs": [{"kind": "plastic_waste", "rate": 1.0, "unit": "kg/h"}],
			"outputs": [
				{"kind": "plastic_oil", "rate": 0.47, "unit": "kg/h"},
				{"kind": "woodgas", "rate": 0.15, "unit": "m³/h",
					"composition": {"C3H6": 0.6, "CH4": 0.3, "H2": 0.1}},
				{"kind": "wood_vinegar", "rate": 0.13, "unit": "L/h", "optional": true, "label": "Watery condensate"},
			],
			"model_id": "tclab_plastic_retort",
		},
	},
	{
		"type": "processor", "label": "Well Pump",     "icon": "🏗",
		"width": 130.0, "height": 120.0,
		"specs": {
			"name": "Well Pump", "watts": 1500.0, "cost": 350.0, "signature_family": "inductive_start",
			"unit_ops": ["pumping"],
			"energy_source": "ac",
			"efficiency": 0.90, "energy_wh_per_unit": 10.0,
			"inputs": [],
			"outputs": [{"kind": "water", "rate": 150.0, "unit": "L/h"}],
			"output_rate": "150 L/h",
		},
	},
	{
		"type": "processor", "label": "Mini-Split AC", "icon": "❄",
		"width": 130.0, "height": 120.0,
		"specs": {
			"name": "Mini-Split AC", "watts": 900.0, "max_watts": 1400.0, "cost": 700.0,
			"signature_family": "inductive_cyclic",
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 0.1,
			"inputs": [],
			"outputs": [{"kind": "thermal", "rate": 9000.0, "unit": "BTU/h"}],
			"output_rate": "9000 BTU/h",
		},
	},
	{
		"type": "processor", "label": "Water Heater",  "icon": "🔥",
		"width": 130.0, "height": 120.0,
		"specs": {
			"name": "Electric Water Heater", "watts": 4500.0, "cost": 500.0,
			"unit_ops": ["heating"],
			"energy_source": "ac",
			"efficiency": 0.98, "energy_wh_per_unit": 112.5,
			"inputs": [{"kind": "water", "rate": 40.0, "unit": "L/h"}],
			"outputs": [{"kind": "hot_water", "rate": 40.0, "unit": "L/h"}],
			"output_rate": "40 gal",
		},
	},
	{
		"type": "processor", "label": "EV Charger L2",  "icon": "🚗",
		"width": 130.0, "height": 120.0,
		"specs": {
			"name": "EV Charger (Level 2)", "watts": 7200.0, "cost": 500.0,
			"signature_family": "battery", "capacity_wh": 60000.0,
			"energy_source": "ac",
			"efficiency": 0.95, "energy_wh_per_unit": 288.0,
			"inputs": [],
			"outputs": [{"kind": "electric", "rate": 25.0, "unit": "kWh/h"}],
			"output_rate": "25 mi/h",
		},
	},
	{
		"type": "processor", "label": "Greywater Filter", "icon": "🚿",
		"width": 140.0, "height": 130.0,
		"specs": {
			"name": "Greywater Filter", "watts": 40.0, "cost": 180.0,
			"energy_source": "ac",
			"efficiency": 0.85, "energy_wh_per_unit": 0.8,
			"unit_ops": ["filtration"],
			# io_absolute, as the RO Purifier: each port moves its own rate.
			# Proportional, the 3 L/h backwash min-squashed the whole filter
			# to 3 L/h the moment it was wired to a tank.
			"io_absolute": true,
			# 15 % of the feed backwashes the media and carries what it caught;
			# optional: unwired, it drains on site.
			"inputs": [{"kind": "greywater", "rate": 20.0, "unit": "L/h"}],
			"outputs": [
				{"kind": "water", "rate": 17.0, "unit": "L/h"},
				{"kind": "greywater", "rate": 3.0, "unit": "L/h", "optional": true, "label": "Backwash"},
			],
		},
	},
	{
		# Undersink booster-pump reverse osmosis (Aquatec CDP 8800-class pump +
		# 200 GPD TFC membrane). io_absolute: the concentrate port's smaller
		# rate must not min-squash the permeate (mass balances 40 = 30 + 10).
		# Recovery ~75% is the pumped-RO figure; unpumped undersink units run
		# nearer 25%. Specific energy 36 W / 30 L/h = 1.2 Wh/L — inside the
		# 0.5–2.5 kWh/m³ brackish-RO range (Fritzmann et al. 2007, Desalination
		# 216) with small-unit overhead. Concentrate is routed to greywater —
		# it is feed water carrying the rejected solutes, reusable the same way.
		"type": "processor", "label": "RO Purifier", "icon": "💠",
		"width": 140.0, "height": 130.0,
		"specs": {
			"name": "RO Purifier", "watts": 36.0, "cost": 260.0,
			"unit_ops": ["reverse_osmosis"],
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 1.2,
			"energy_curve": "cold_water",
			"io_absolute": true,
			"daily_note": "Feed 40 L/h + 36 W → 30 L/h potable permeate + 10 L/h concentrate (to greywater). Pumped recovery ~75%.",
			"inputs": [{"kind": "water", "rate": 40.0, "unit": "L/h"}],
			"outputs": [
				{"kind": "water", "rate": 30.0, "unit": "L/h"},
				{"kind": "greywater", "rate": 10.0, "unit": "L/h"},
			],
		},
	},
	{
		# Compressor (dew-point) atmospheric water generator. 300 Wh/L is the
		# industry rating point at 26.7 °C / 60% RH (AHAM-style test
		# conditions; Watergen/EcoloBlue home units quote 250–350 Wh/L there).
		# Constant-rate model: real yield collapses below ~30% RH / ~15 °C —
		# noted rather than simulated, matching the catalog's other
		# nameplate-rate machines.
		"type": "processor", "label": "Atmospheric Water Gen", "icon": "🌫",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Atmospheric Water Generator", "watts": 300.0, "cost": 1500.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 300.0,
			"daily_note": "300 W → 1 L/h (~24 L/day) condensed from air at the 26.7 °C / 60% RH rating point. Yield collapses in dry or cold air (not simulated).",
			"unit_ops": ["condensation"],
			"air": "condense",
			"inputs": [],
			"outputs": [{"kind": "water", "rate": 1.0, "unit": "L/h"}],
		},
	},
	{
		# Countertop electric distiller (580 W, ~1 gal per 5.5 h). Distillation
		# treats what the greywater filter cannot (dissolved solids, biologicals)
		# at the cost of the latent heat of vaporization: 2257 kJ/kg = 627 Wh/L
		# is the thermodynamic floor at 100 °C; 580 W / 0.7 L/h ≈ 830 Wh/L
		# includes sensible heat + losses. The 0.1 L/h gap is uncondensed vapor.
		"type": "processor", "label": "Water Distiller", "icon": "⚗",
		"width": 140.0, "height": 130.0,
		"specs": {
			"name": "Water Distiller", "watts": 580.0, "cost": 120.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 830.0,
			"energy_floor_wh_per_unit": 627.0,
			"io_absolute": true,
			"daily_note": "Greywater 0.8 L/h + 580 W → 0.7 L/h distilled. Latent heat alone is 627 Wh/L — distillation is the expensive, treat-anything option.",
			"unit_ops": ["distillation"],
			"air": "evaporate",
			"inputs": [{"kind": "greywater", "rate": 0.8, "unit": "L/h"}],
			"outputs": [{"kind": "water", "rate": 0.7, "unit": "L/h"}],
		},
	},
	{
		# Sunlit greenhouse bed — circulation/irrigation pumps only, no grow
		# lights. Water ~20 L per kg of leafy produce is the hydroponic figure
		# (Barbosa et al. 2015, Int J Env Res Public Health 12: ~20 L/kg vs
		# ~250 L/kg field lettuce); 120 W / 0.1 kg/h = 1.2 kWh/kg is pump-only —
		# fully lit indoor CEA runs ~25 kWh/kg and is deliberately NOT this
		# preset. Complements the seasonal food_forest path with a steady
		# year-round trickle that consumes the compost loop's nutrients.
		"type": "processor", "label": "Greenhouse Grow Bed", "icon": "🥬",
		"width": 150.0, "height": 140.0,
		"specs": {
			"name": "Greenhouse Grow Bed", "watts": 120.0, "cost": 900.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 1200.0,
			"io_absolute": true,
			# kcal per kg of the FRESH leafy and fruiting vegetables it makes (USDA FoodData Central, mixed; est)
			"food_kcal_per_kg": 250.0,
			# Nutrients are kg of N + P + K: vegetables take about 0.6–1 % of
			# their fresh weight (lettuce ~6 g/kg, potato ~9 g/kg; Marschner
			# 2012, Mineral Nutrition of Higher Plants), roots and trimmings
			# included. It was 0.05 kg/h: half the crop's weight in fertilizer.
			# establish_days: a bed built from its kit is planted then and
			# comes up to a steady harvest over about six weeks.
			"establish_days": 45.0,
			"unit_ops": ["growing"],
			"air": "grow",
			"retain": ["P", "K"],
			"daily_note": "Water 2 L/h + nutrients 1 g/h (N+P+K) + 120 W of pumps → 0.1 kg/h food (~2.4 kg/day) once established, about six weeks after planting. Sunlit bed — no grow-light energy modeled.",
			"inputs": [
				{"kind": "water", "rate": 2.0, "unit": "L/h"},
				{"kind": "nutrients", "rate": 0.001, "unit": "kg/h"},
			],
			"outputs": [{"kind": "food", "rate": 0.1, "unit": "kg/h"}],
		},
	},
	{
		# Camp kitchen — the meal loop's producer. Role "kitchen" is
		# deliberately NOT in ResourceFlowEngine's specialized_job list, so it
		# gets the whole ProcessRecipe machinery (the meal_prep builtin) for
		# free: crew-hours steps auto-mint cooking chores at the bound 3D twin
		# via the existing labour merge, ingredients pull from wired tanks,
		# meals/scraps/packaging push out as ordinary graph flows. The
		# constant rates below only drive the recipe-less fallback mode.
		"type": "processor", "label": "Kitchen", "icon": "🍲",
		"width": 160.0, "height": 150.0,
		"specs": {
			"name": "Kitchen", "role": "kitchen", "watts": 1500.0, "cost": 600.0,
			"energy_source": "ac",
			"efficiency": 0.9, "energy_wh_per_unit": 150.0,
			"unit_ops": ["cooking"],
			# Packaging comes off when supplies are unpacked, not at the stove;
			# the peelings come out of the food (4.8 kg buys 4 kg of meals);
			# the water washes up and drains as greywater (optional).
			"daily_note": "meal_prep: 4.8 kg food + 10 L water + 1.5 kWh → 8 meals + 1.4 kg scraps + 9.4 L washing-up water",
			"inputs": [
				{"kind": "food", "rate": 4.8, "unit": "kg/h"},
				{"kind": "water", "rate": 10.0, "unit": "L/h"},
			],
			"outputs": [
				{"kind": "meal", "rate": 8.0, "unit": "meals/h"},
				{"kind": "food_waste", "rate": 1.4, "unit": "L/h"},
				{"kind": "greywater", "rate": 9.4, "unit": "L/h", "optional": true, "label": "Washing-up water"},
			],
		},
	},
	{
		"type": "processor", "label": "Compost Digester", "icon": "🌱",
		"width": 140.0, "height": 130.0,
		"specs": {
			"name": "Compost Digester", "watts": 0.0, "cost": 120.0,
			"energy_source": "",
			"efficiency": 0.70, "energy_wh_per_unit": 0.0,
			"unit_ops": ["composting"],
			# Aerobic: the carbon leaves as CO2, water as vapour, ~30 % of the
			# N as ammonia (Bernal et al. 2009); finished compost carries the
			# rest, P and K whole. It used to make 1.5 kg/h of "nutrients",
			# the old compost-mass meaning of that kind.
			"air": "oxidize_nh3",
			"daily_note": "Biomass 2 kg/h + blackwater 1 L/h → 1.56 kg/h finished compost; carbon to the air as CO2.",
			"inputs": [
				{"kind": "biomass", "rate": 2.0, "unit": "kg/h"},
				{"kind": "blackwater", "rate": 1.0, "unit": "L/h"},
			],
			"outputs": [{"kind": "compost", "rate": 1.56, "unit": "kg/h"}],
		},
	},
	{
		# F-054 slice 4: racks and tarp — fresh_crop → food + biomass. Nominal
		# rates are the fruit case; the live split is FoodPreserve per species.
		"type": "processor", "label": "Crop Preserve", "icon": "🌾",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Crop Preserve", "role": "crop_preserve", "watts": 0.0, "cost": 80.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"io_absolute": false, "preserve_recipe": "",
			"daily_note": "Fresh crop in: fruit dries (food + peel), nuts hull, grain threshs, roots cure. Water from drying is not stored — only food and solid biomass (hulls, chaff, trim).",
			"inputs": [{"kind": "fresh_crop", "rate": 10.0, "unit": "kg/h"}],
			"outputs": [
				{"kind": "food", "rate": 2.0, "unit": "kg/h"},
				{"kind": "biomass", "rate": 0.5, "unit": "kg/h"},
			],
		},
	},
	{
		# F-054 slice 11: one bin, three recipes (InsectBin). Nominal rates are the
		# BSFL case only (Dortmans et al. 2017 band, est). Crew time is a note, not
		# a chore: InsectBin.hours_for(recipe, kg) says how long tending takes.
		"type": "processor", "label": "Insect Bin", "icon": "🪰",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Insect Bin", "role": "insect_bin", "recipe": "bsfl",
			"watts": 0.0, "cost": 60.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"io_absolute": false, "air": "oxidize",
			"daily_note": "Writes food directly, the loss already in the ratio: BSFL turn 1 kg of food waste into 0.15 kg food and 0.25 kg frass (kind compost). Water and CO2 are not stored. Mealworm and cricket recipes eat dry biomass, not food waste. Crew: about 2 h per tonne (BSFL), 8 (mealworm), 10 (cricket).",
			"inputs": [{"kind": "food_waste", "rate": 1.0, "unit": "kg/h"}],
			"outputs": [
				{"kind": "food", "rate": 0.15, "unit": "kg/h"},
				{"kind": "compost", "rate": 0.25, "unit": "kg/h"},
			],
		},
	},
	{
		# F-054 slice 12a: one oyster flush (MushroomBed). Nominal rates are the
		# est ratios. Fresh mass exceeds the dry inlet because the mushrooms
		# take up water; that water is not stored. Crop Preserve dries the flush.
		"type": "processor", "label": "Mushroom Bed", "icon": "🍄",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Mushroom Bed", "role": "mushroom_bed", "species": "oyster",
			"watts": 0.0, "cost": 40.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"io_absolute": false, "air": "oxidize",
			"daily_note": "One oyster flush: 0.70 kg fresh mushrooms and 0.40 kg spent substrate (kind compost) per kg of dry biomass (est, Stamets band). The extra mass is water taken up and is not stored. The flush is fresh_crop, species oyster; Crop Preserve dries it. An unharvested flush becomes biomass after 5 days, not food.",
			"inputs": [{"kind": "biomass", "rate": 1.0, "unit": "kg/h"}],
			"outputs": [
				{"kind": "fresh_crop", "rate": 0.70, "unit": "kg/h"},
				{"kind": "compost", "rate": 0.40, "unit": "kg/h"},
			],
		},
	},
	{
		# Passive mixing bed: charged biochar + finished compost → growing
		# medium. 10% biochar by mass sits inside the IBI soil-amendment
		# guidance band (5–20% by volume; biochar is roughly half compost's
		# bulk density, so 10% by mass ≈ mid-band by volume). Mass-exact:
		# 0.5 + 4.5 = 5.0. Closes the pyrolysis loop — the biochar reactor's
		# main product finally has a consumer, and the output feeds planting.
		"type": "processor", "label": "Soil Blender", "icon": "🪴",
		"width": 140.0, "height": 130.0,
		"specs": {
			"name": "Soil Blender", "watts": 0.0, "cost": 60.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"io_absolute": true,
			"unit_ops": ["mixing"],
			"daily_note": "Biochar 0.5 kg/h + compost 4.5 kg/h → 5 kg/h growing medium (10% char by mass, IBI amendment band).",
			"inputs": [
				{"kind": "biochar", "rate": 0.5, "unit": "kg/h"},
				{"kind": "compost", "rate": 4.5, "unit": "kg/h"},
			],
			"outputs": [{"kind": "soil", "rate": 5.0, "unit": "kg/h"}],
		},
	},
	{
		"type": "processor", "label": "IBC Biodigester", "icon": "♻",
		"width": 160.0, "height": 150.0,
		"specs": {
			"name": "Solar Citi3s IBC Biodigester", "watts": 12.5, "cost": 950.0,
			"energy_source": "ac",
			"efficiency": 0.85, "energy_wh_per_unit": 15.0,
			"processor_template": "ibc_biodigester",
			"unit_ops": ["anaerobic_digestion"],
			# What the listed biogas does not carry vents from the open
			# effluent; P and K settle in the tank as sludge.
			"air": "anaerobic",
			"retain": ["P", "K"],
			"daily_note": "5 gal blackwater + 1 kg scraps + 300 Wh → 5 gal effluent + 1 m³ biogas",
			"inputs": [
				{"kind": "blackwater", "rate": 0.7886, "unit": "L/h"},
				{"kind": "biomass", "rate": 0.04167, "unit": "kg/h"},
			],
			"outputs": [
				{"kind": "liquid_fertilizer", "rate": 0.7886, "unit": "L/h"},
				{"kind": "biogas", "rate": 0.04167, "unit": "m³/h"},
			],
		},
	},
	{
		# HomeBiogas 2.0 — physics-driven (HomeBiogasSource + _tick_graph_biodigester).
		# Rates start at 0 and are rewritten each tick from the daily feed setpoint
		# × temperature derate. io_absolute keeps L/h and m³/h ports numerically
		# correct (ResourceFlowEngine's default min+proportion path would squash
		# the small biogas rate against the larger liquid rates).
		"type": "processor", "label": "HomeBiogas 2.0", "icon": "♻",
		"width": 170.0, "height": 160.0,
		"specs": {
			"name": "HomeBiogas 2.0", "role": "biodigester",
			"kind": "home_biogas_2",
			"processor_template": "home_biogas_2",
			"unit_ops": ["anaerobic_digestion"],
			"air": "anaerobic",
			"retain": ["P", "K"],
			"watts": 0.0, "cost": 1200.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"io_absolute": true,
			"requested_state": "on",
			"feed_mode": "food",
			"daily_feed_l": 6.0,
			"max_food_l_day": 6.0,
			"max_manure_l_day": 15.0,
			"water_l_day_at_max": 6.0,
			"biogas_m3_day_food_min": 0.30, "biogas_m3_day_food_max": 0.40,
			"biogas_m3_day_manure_min": 0.56, "biogas_m3_day_manure_max": 0.70,
			"ch4_fraction": 0.625,
			"temp_full_c": 20.0, "temp_floor_c": 10.0,
			"digester_volume_l": 1200.0,
			"gas_storage_l": 700.0,
			"nominal_pressure_mbar_min": 10.0, "nominal_pressure_mbar_max": 15.0,
			"dim_l_cm": 210.0, "dim_w_cm": 115.0, "dim_h_cm": 130.0,
			# Live telemetry (written by SystemGraphView._tick_graph_biodigester).
			"ambient_temp_c": 20.0, "temp_factor": 1.0, "feed_fraction": 0.0,
			"biogas_m3_h": 0.0, "fertilizer_lph": 0.0, "cooking_hours_day": 0.0,
			"daily_note": "Food 6 L/d + 6 L water → 0.3–0.4 m³ biogas (~2–3 h cooking). Manure 15 L/d → 0.56–0.7 m³. Derates below ~17–20 °C. Gas bag 700 L.",
			"inputs": [
				{"kind": "food_waste", "rate": 0.0, "unit": "L/h"},
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
			],
			"outputs": [
				{"kind": "biogas", "rate": 0.0, "unit": "m³/h"},
				{"kind": "liquid_fertilizer", "rate": 0.0, "unit": "L/h"},
			],
			"model_id": "home_biogas_2",
		},
	},
	{
		# Woodgas/syngas → 48VDC generator: its "dc_electricity" output entry
		# gets a +/- port pair (see graph_port_service.gd) that wires straight
		# into a battery's positive/negative ports, or a controller's
		# pvPositive/pvNegative — no separate controller node needed. DC
		# output is derived each tick from actual fuel throughput ×
		# energy_wh_per_unit × efficiency (ResourceFlowEngine._process_processor),
		# not a flat number — the fuel tank running dry throttles it for real.
		"type": "processor", "label": "Woodgas DC Generator", "icon": "⚡",
		"width": 150.0, "height": 140.0,
		"specs": {
			"name": "Woodgas DC Generator", "watts": 0.0, "cost": 1800.0,
			"energy_source": "",
			"efficiency": 0.85,
			# Wh of DC electricity produced per m³ of woodgas consumed
			# (producer-gas LHV ballpark ~1-1.7 kWh/m³); 1000 Wh/m³ keeps peak
			# output at the default 3.0 m³/h fuel rate (~2.55 kW) matching the
			# old flat-48VDC-generator's 3.0kW*0.85 peak.
			"energy_wh_per_unit": 1000.0,
			"current_output_kw": 0.0,
			"daily_note": "DC output scales with fuel throughput — wire the +/- ports straight to a battery's +/-, or a controller's pvPositive/pvNegative.",
			"unit_ops": ["combustion"],
			"air": "burn",
			"inputs": [{"kind": "woodgas", "rate": 3.0, "unit": "m³/h"}],
			"outputs": [{"kind": "dc_electricity", "rate": 3.0, "unit": "kW"}],
			# Default automation: run only while fuel is connected/available
			# (enforced by the normal empty-input block, not by a condition
			# here) AND the battery needs it.
			"graph_automations": [
				{
					"alias": "On below 20% battery",
					"triggers": [{"kind": "numeric", "entity_id": "sensor.battery_level", "below": 20.0}],
					"conditions": [],
					"actions": [{"kind": "scene_node", "command": "turn_on"}],
				},
				{
					"alias": "Off above 80% battery",
					"triggers": [{"kind": "numeric", "entity_id": "sensor.battery_level", "above": 80.0}],
					"conditions": [],
					"actions": [{"kind": "scene_node", "command": "turn_off"}],
				},
			],
		},
	},
	# --- Closing the nutrient loop --------------------------------------
	# Nutrients are kg of N + P + K (see ResourceKinds "nutrients"). The four
	# routes a settlement has: diverted urine, brownwater digestate, food-
	# scrap digestate (HomeBiogas) and compost.
	{
		# Nitrification then distillation (the Eawag / Vuna "Aurin" process:
		# Udert & Wächter 2012, Water Research 46: 453–464), about 0.1 kWh a
		# litre with vapour compression. Urine carries ~9.5 g N+P+K a litre
		# (Jönsson et al. 2004); ~90 % ends in the concentrate. The salt step
		# is an ESTIMATE: Aurin itself keeps the salt in its fertilizer; here
		# the concentrate is crystallised and the sodium chloride drawn off as
		# brine, so the product can go into a recirculating hydroponic bed,
		# where sodium would otherwise build up. Mass: 1 L in = 0.95 L of
		# distillate + 0.04 L brine + ~9 g of nutrients.
		"type": "processor", "label": "Urine Nutrient Recovery", "icon": "⚗",
		"width": 160.0, "height": 140.0,
		"specs": {
			"name": "Urine Nutrient Recovery", "watts": 100.0, "cost": 4500.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 100.0,
			"io_absolute": true,
			"daily_note": "Urine 1 L/h + 100 W (nitrify, distil, desalt) → 8.5 g/h N+P+K + 0.95 L/h distillate (irrigation) + 0.04 L/h brine.",
			"unit_ops": ["nitrification", "distillation"],
			"air": "oxidize_nh3",
			"inputs": [{"kind": "urine", "rate": 1.0, "unit": "L/h"}],
			"outputs": [
				{"kind": "nutrients", "rate": 0.0085, "unit": "kg/h"},
				{"kind": "irrigation_water", "rate": 0.95, "unit": "L/h"},
				{"kind": "brine", "rate": 0.04, "unit": "L/h"},
			],
		},
	},
	# --- Biosphere closure, slice 1 (F-053): phosphorus and salt stop dead-
	# ending. A struvite settler takes the phosphate out of urine or digestate,
	# a halophyte bed takes some of the brine, a covered solar pan dries the
	# rest into salt. Plan: plans/BIOSPHERE_CLOSURE_PLAN.md, Phase 1.
	{
		# Struvite (MgNH4PO4·6H2O) settling from stored urine: dose magnesia,
		# stir, let the crystals drop (Etter et al. 2011, Water Research 45:
		# 852–862: Mg:P 1.1–1.6 with MgO / MgSO4, > 90 % of urine P recovered).
		# The arithmetic, per litre of urine (the catalog's own 1.02 kg):
		#   P in urine ≈ 0.61 g  = 19.8 mmol (Vinnerås et al. 2006)
		#   Mg:P ≈ 1.3          = 25.7 mmol Mg = 25.7 × 40.30 g/mol = 1.04 g MgO
		#                         (the 1.0 g/h dose below; est within Etter's range)
		#   90 % of the P settles = 17.8 mmol × 245.41 g/mol = 4.4 g struvite,
		#                         carrying 0.25 g N, ~3 % of the urine's N: the
		#                         "few %" UnitOps struvite_precipitation lists.
		# The liquor stays kind `urine`, so it wires straight into Urine
		# Nutrient Recovery. Its static make-up still shows the full urine P
		# (one composition per kind), so PresetBalance lists this machine in
		# EXCEPTIONS the way it does the Brownwater Digester; a tracked tank
		# keeps every element conserved (make_up_selftest holds it to that).
		# Closed vessel (air ""). ~10 W stirrer, est; its Wh/L is that watt
		# draw over the 1 L/h feed (the class's own 0.0005 kWh/kg is the bare
		# mixing floor and ignores the pump and the stirrer's idle).
		"type": "processor", "label": "Struvite Settler (urine)", "icon": "💎",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Struvite Settler (urine)", "watts": 10.0, "cost": 350.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 10.0,
			"io_absolute": true,
			"daily_note": "Urine 1 L/h + magnesia 1 g/h + a 10 W stirrer → 4.4 g/h struvite (a P fertilizer, ~90 % of the urine's phosphorus) + 1 L/h P-depleted liquor that still carries the urine's N and K.",
			"unit_ops": ["struvite_precipitation"],
			"air": "",
			"inputs": [
				{"kind": "urine", "rate": 1.0, "unit": "L/h"},
				{"kind": "magnesia", "rate": 0.001, "unit": "kg/h"},
			],
			"outputs": [
				{"kind": "struvite", "rate": 0.0044, "unit": "kg/h"},
				{"kind": "urine", "rate": 1.0, "unit": "L/h", "label": "P-depleted liquor"},
			],
		},
	},
	{
		# The same machine on brownwater digestate (liquid_fertilizer). The
		# catalog's digestate carries ~0.096 g P/kg, so 4 L/h (4.04 kg) holds
		# 0.39 g P = 12.5 mmol; 90 % settles = 11.3 mmol × 245.41 g/mol =
		# 2.8 g/h struvite. Mg:P 1.3 = 16.3 mmol = 0.66 g/h MgO (est, Etter
		# et al. 2011). NOTE: most of a digester's phosphorus never reaches
		# the digestate. It stays in the Brownwater Digester's retained sludge
		# (retain P, K), so this machine only recovers what dissolved. Getting
		# the sludge's P needs a sludge port, which is out of scope here.
		# Not in PresetBalance EXCEPTIONS: the P it moves is under the audit's
		# floor, so it reads as an estimate (the urine settler needs the entry).
		"type": "processor", "label": "Struvite Settler (digestate)", "icon": "💎",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Struvite Settler (digestate)", "watts": 10.0, "cost": 350.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 2.5,
			"io_absolute": true,
			"daily_note": "Digestate 4 L/h + magnesia 0.65 g/h + a 10 W stirrer → 2.8 g/h struvite + 4 L/h P-depleted digestate. Only the phosphorus that dissolved is recovered; the digester's sludge keeps most of it.",
			"unit_ops": ["struvite_precipitation"],
			"air": "",
			"inputs": [
				{"kind": "liquid_fertilizer", "rate": 4.0, "unit": "L/h"},
				{"kind": "magnesia", "rate": 0.00065, "unit": "kg/h"},
			],
			"outputs": [
				{"kind": "struvite", "rate": 0.0028, "unit": "kg/h"},
				{"kind": "liquid_fertilizer", "rate": 4.0, "unit": "L/h", "label": "P-depleted digestate"},
			],
		},
	},
	{
		# A halophyte bed on urine brine: Salicornia bigelovii, the glasswort
		# eaten as a salad green. A PROCESSOR like Greenhouse Grow Bed because
		# a plant node cannot take brine. Same simplification as that bed: a
		# constant daily-average rate, no sun gating.
		# Yield: 1.7 kg/m²/yr total dry biomass on seawater, six years of field
		# trials at Puerto Peñasco (Glenn et al. 1991, Science 251: 1065–1067;
		# Glenn, Brown & O'Leary 1998, Sci. Am. 279(2): 76–81). 50 m² × 1.7
		# kg/m²/yr = 85 kg/yr = 9.7 g/h dry; about half is the edible tips
		# (est): 4.85 g/h dry tips at the game's `food` (37 % solids) = 13 g/h
		# food, and 4.85 g/h dry stems at `biomass` (80 % solids) = 6.1 g/h.
		# Salt: the ash is ~30–40 % of the dry matter, mostly NaCl (est), so the
		# crop takes up ~3.4 g/h of salt: the salts in ~0.02 L/h of brine
		# (0.02 L × 1.1 kg/L × 0.167 = 3.7 g/h). That is half of one Urine
		# Nutrient Recovery's 0.04 L/h. Na and Cl are minor elements and not
		# judged by MassBalance; the uptake is named by UnitOps halophyte_uptake.
		# Water: the real cost. Brine is ~176 g/L of salts and needs ~5× dilution
		# to reach seawater's 35 g/L, but the bed's water use is its
		# evapotranspiration, not the dilution: the lysimeter trials irrigated
		# 2.3–3.8 m a season for 13.6–23.1 t DM/ha (Glenn et al. 1997, J. Arid
		# Environ. 36: 711–730), and 2.4 m with a sprinkler gave > 1 kg DM/m²
		# (Glenn & O'Leary 1985, J. Arid Environ. 9: 81–91). 50 m² × 2.4 m a
		# year = 120 m³ = 13.7 L/h of reclaimed water, est depth taken from the
		# bottom of that range. Evapotranspired water leaves by the air side
		# (air "grow"), and the CO2 the crop fixes comes in with it.
		# Leaching: seawater beds drain about half their water (Glenn 1997); the
		# `brine` output "Leachate" here is the small salt purge only, and the
		# rest of the drain is assumed to run off untracked. The bed keeps the
		# P and K its crop does not take up (retain).
		# 20 W of pumps, est (the Greenhouse Grow Bed's 120 W is a closed
		# recirculating loop); Wh per kg food = 20 W ÷ 0.013 kg/h.
		"type": "processor", "label": "Salicornia Bed (50 m², brine + reclaimed water)", "icon": "🌿",
		"width": 160.0, "height": 140.0,
		"specs": {
			"name": "Salicornia Bed (brine + reclaimed water)", "watts": 20.0, "cost": 600.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 1540.0,
			"io_absolute": true,
			# kcal per kg of `food` (37 % solids) from the tips: 4.85 g/h of dry tips at ~2,300 kcal/kg (the dry matter is a third ash; est) over 13 g/h
			"food_kcal_per_kg": 860.0,
			# A bed planted from seed comes up over about two months.
			"establish_days": 60.0,
			"unit_ops": ["growing", "halophyte_uptake"],
			"air": "grow",
			"retain": ["P", "K"],
			"daily_note": "Brine 0.02 L/h + reclaimed water 13.7 L/h + 20 W of pumps → 13 g/h edible glasswort tips (food) + 6 g/h stems (biomass), taking ~3.4 g/h of the brine's salt, once established (about two months). A brine bed costs reclaimed water: halophytes drink metres a year, 2.4 m over 50 m² is 13.7 L/h, far more than the 0.1 L/h that only dilutes the brine. Sunlit bed, constant daily-average rate.",
			"inputs": [
				{"kind": "brine", "rate": 0.02, "unit": "L/h"},
				{"kind": "irrigation_water", "rate": 13.7, "unit": "L/h"},
			],
			"outputs": [
				{"kind": "food", "rate": 0.013, "unit": "kg/h"},
				{"kind": "biomass", "rate": 0.0061, "unit": "kg/h"},
				{"kind": "brine", "rate": 0.002, "unit": "L/h", "optional": true, "label": "Leachate"},
			],
		},
	},
	{
		# The same bed on seawater alone, for a coastal site: nothing to dilute,
		# so no brine and no reclaimed water, but the same 13.7 L/h of
		# seawater (2.4 m a year over 50 m², Glenn et al. 1997). Yield, tips and
		# stems as the brine bed above (Glenn et al. 1991: the trials ran on
		# seawater). The leachate is the small salt purge; the rest of the
		# ~50 % drain runs off untracked. P and K retained.
		"type": "processor", "label": "Salicornia Bed (50 m², seawater)", "icon": "🌿",
		"width": 160.0, "height": 140.0,
		"specs": {
			"name": "Salicornia Bed (seawater)", "watts": 20.0, "cost": 600.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 1540.0,
			"io_absolute": true,
			# kcal per kg of `food`, as the brine bed (est)
			"food_kcal_per_kg": 860.0,
			"establish_days": 60.0,
			"unit_ops": ["growing", "halophyte_uptake"],
			"air": "grow",
			"retain": ["P", "K"],
			"daily_note": "Seawater 13.7 L/h + 20 W of pumps → 13 g/h edible glasswort tips (food) + 6 g/h stems (biomass) once established (about two months). 2.4 m of seawater a year over 50 m²; coastal sites only. Sunlit bed, constant daily-average rate.",
			"inputs": [{"kind": "seawater", "rate": 13.7, "unit": "L/h"}],
			"outputs": [
				{"kind": "food", "rate": 0.013, "unit": "kg/h"},
				{"kind": "biomass", "rate": 0.0061, "unit": "kg/h"},
				{"kind": "brine", "rate": 0.01, "unit": "L/h", "optional": true, "label": "Leachate"},
			],
		},
	},
	{
		# An indoor LED culture cabinet ("phototron"): three shelves of 2 L
		# flasks under LED panels behind a glass door, for starter cultures and
		# small batches when there is no sun. 240 W of LEDs at ~2.5 umol/J
		# (current horticultural LEDs; DLC Horticultural QPL) is ~2.2 mol of
		# photons an hour; flasks turn ~0.9 g of dry algae out of a mol
		# (est; Blanken et al. 2013, Algal Res. 2:333 give ~1.5 g/mol at best)
		# = 2 g/h. 60 W more for the fans and the controller (est).
		# Light is bought with power: ~150 kWh a kg, why algae are grown in
		# the sun when they can be. Nutrients 5 % of the dry matter, enough
		# for its P and K (what is left over stays in the medium: retain); its
		# N, CO2 and O2 come and go by the air side (air "grow").
		"type": "processor", "label": "Phototron (LED culture cabinet)", "icon": "🟢",
		"width": 150.0, "height": 140.0,
		"specs": {
			"name": "Phototron", "watts": 300.0, "cost": 2400.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 150000.0,
			"io_absolute": true,
			"establish_days": 10.0,
			"unit_ops": ["growing"],
			"air": "grow",
			"retain": ["P", "K"],
			"culture": "chlorella",
			"model_id": "phototron_cabinet",
			# i18n:extract
			"daily_note": "Water 0.01 L/h + nutrients 0.1 g/h + 300 W of LEDs and fans → 2 g/h of algae (about 50 g a day). Grows a culture with no sun, at about 150 kWh a kilogram: good for starter cultures, not for feeding a camp.",
			"inputs": [
				{"kind": "water", "rate": 0.01, "unit": "L/h"},
				{"kind": "nutrients", "rate": 0.0001, "unit": "kg/h"},
			],
			"outputs": [{"kind": "biomass", "rate": 0.002, "unit": "kg/h"}],
		},
	},
	{
		# A lab rack of six 20 L carboys of Spirulina in front of an LED wall
		# (the usual way to keep and scale up a culture indoors). 360 W of LEDs
		# at ~2.5 umol/J = 3.2 mol/h; carboys are thicker than flasks and
		# self-shade, ~1.5 g/mol (Blanken et al. 2013) = 5 g/h. 60 W of air
		# pumps (est). Nutrients as the cabinet.
		"type": "processor", "label": "Phototron Carboy Rack (6 x 20 L)", "icon": "🟢",
		"width": 150.0, "height": 140.0,
		"specs": {
			"name": "Carboy Rack", "watts": 420.0, "cost": 1500.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 84000.0,
			"io_absolute": true,
			"establish_days": 14.0,
			"unit_ops": ["growing"],
			"air": "grow",
			"retain": ["P", "K"],
			"culture": "spirulina",
			"model_id": "phototron_carboy",
			# i18n:extract
			"daily_note": "Water 0.025 L/h + nutrients 0.25 g/h + 420 W of LEDs and air pumps → 5 g/h of Spirulina (about 120 g a day). The indoor way to keep and scale up a culture before it goes out to a raceway.",
			"inputs": [
				{"kind": "water", "rate": 0.025, "unit": "L/h"},
				{"kind": "nutrients", "rate": 0.00025, "unit": "kg/h"},
			],
			"outputs": [{"kind": "biomass", "rate": 0.005, "unit": "kg/h"}],
		},
	},
	{
		# A covered solar pan for urine brine: the sun evaporates the water, the
		# salt crystallises, and some of the condensate is caught. Basin solar
		# stills give 2–5 L/m²/day at about 30–45 % efficiency (Kabeel & El-
		# Agouz 2011, Desalination 276: 1–12), so ~0.3 m² of pan handles the
		# 0.04 L/h of one Urine Nutrient Recovery. Constant daily average, as
		# the Atmospheric Water Gen notes its own limit.
		# The salt: halite crystallises first from a concentrating brine, so the
		# NaCl share (0.04 L × 1.1 kg/L × 0.113 = 5.0 g/h) comes out. The plan
		# wrote ~5.6 g/h (all of the dissolved salts' NaCl-and-more); salt is
		# 97 % NaCl, so the most this brine can give is 5.0 g NaCl ÷ 0.97 =
		# 5.1 g/h of salt, and the 0.004 L/h bittern carries a tenth of the Na
		# away, so the landed rate is 4.5 g/h (= 88 % of the brine's Na in the
		# salt, 10 % in the bittern; UnitOps evaporative_crystallization lists
		# 95 %, est). Water: 0.044 kg in, 12 g caught as distilled water, 4.4 g
		# of bittern, 4.5 g inside the salt's crystals, the rest (~23 g/h)
		# evaporates (air "evaporate").
		# What stays in the pan: the K, phosphate and organic acids the bittern
		# does not carry crust the basin and are scraped out now and then, so
		# this preset retains C, P and K (retain) rather than losing them.
		"type": "processor", "label": "Solar Crystallizer (covered pan)", "icon": "🧂",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Solar Crystallizer (covered pan)", "watts": 0.0, "cost": 250.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"io_absolute": true,
			"daily_note": "Brine 0.04 L/h + sunshine → 4.5 g/h salt, 0.012 L/h distilled water, 0.004 L/h bittern (K, sulfate, phosphate); the rest evaporates. The salt is from urine brine that was nitrified and distilled: call it salt, not food-grade, until it has been tested. Constant daily-average rate on ~0.3 m² of pan.",
			"unit_ops": ["evaporative_crystallization"],
			"air": "evaporate",
			"retain": ["C", "P", "K"],
			"inputs": [{"kind": "brine", "rate": 0.04, "unit": "L/h"}],
			"outputs": [
				{"kind": "salt", "rate": 0.0045, "unit": "kg/h"},
				{"kind": "distilled_water", "rate": 0.012, "unit": "L/h", "optional": true},
				{"kind": "brine", "rate": 0.004, "unit": "L/h", "optional": true, "label": "Bittern"},
			],
		},
	},
	{
		# A sealed septic digester for the brownwater (faeces + flush) of a
		# urine-diverting camp: ~3 m³, about a month's retention at 10 people.
		# Human excreta give ~0.02–0.04 m³ of biogas a person a day (Kossmann
		# et al., GTZ Biogas Digest vol. I) — 0.004 m³ a litre of brownwater
		# here. Below ~15 °C it slows (not simulated). Passive.
		"type": "processor", "label": "Brownwater Digester (3 m³)", "icon": "♻",
		"width": 160.0, "height": 140.0,
		"specs": {
			"name": "Brownwater Digester", "watts": 0.0, "cost": 1400.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"io_absolute": true,
			"daily_note": "Brownwater 4 L/h → 3.95 L/h digestate + 0.016 m³/h biogas. About a month in the tank; the settled sludge is pumped out every few years.",
			"unit_ops": ["anaerobic_digestion"],
			"air": "anaerobic",
			"retain": ["P", "K"],
			"inputs": [{"kind": "brownwater", "rate": 4.0, "unit": "L/h"}],
			"outputs": [
				{"kind": "liquid_fertilizer", "rate": 3.95, "unit": "L/h"},
				{"kind": "biogas", "rate": 0.016, "unit": "m³/h"},
			],
		},
	},
	{
		# Digestate into a hydroponic nutrient: settle, then an aerated
		# biofilter turns the ammonium into nitrate (the bioponics step), a
		# sand filter and UV lamp take out what pathogens are left. Brownwater
		# digestate carries ~0.7 g N+P+K a litre (excreta at ~3 g a person a
		# day plus the urine that missed the bowl, in ~9 L of flush); food-
		# scrap digestate ~2 g. ~0.6 g a litre recovered. The water is clean
		# enough to irrigate, not to drink.
		# F-053 slice 1: the preset's `air` is now oxidize_nh3, not denitrify.
		# The nitrate is the product, so it is not sent to N2. The aeration
		# that runs ahead of nitrification strips a few % of the nitrogen as
		# ammonia (Udert & Wächter 2012, Water Research 46: 453–464): 5 % here,
		# est, inside the plan's ≤ 10 % cap. The catalog's digestate holds
		# 7.4 g N in 4 L (N 1.8 g/kg), so the nutrients out are what carries
		# 95 % of it: 0.95 × 7.4 g ÷ 0.7505 (the N share of N+P+K, Vinnerås
		# 2006) = 9.4 g/h, found with tools/diag/preset_tune.gd (--free=
		# nutrients --elements=N --air=oxidize_nh3 gives 9.86 g/h for zero
		# loss). It was 2.4 g/h under denitrify, which sent three quarters of
		# the N to the air. P and K stay retained (out < in).
		# Saved nodes keep their own copied specs: a filter placed before this
		# change still carries air "denitrify" and its 2.4 g/h, because
		# MassBalance.air_for prefers the node's own key. No migration.
		"type": "processor", "label": "Digestate Nitrification Filter", "icon": "🧪",
		"width": 160.0, "height": 140.0,
		"specs": {
			"name": "Digestate Nitrification Filter", "watts": 30.0, "cost": 900.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 7.5,
			"io_absolute": true,
			"daily_note": "Digestate 4 L/h + 30 W (aeration, UV) → 9.4 g/h N+P+K (the nitrate is kept; ~5 % of the N strips off as ammonia) + 3.8 L/h reclaimed water.",
			"unit_ops": ["nitrification", "filtration", "disinfection"],
			"air": "oxidize_nh3",
			"retain": ["P", "K"],
			"inputs": [{"kind": "liquid_fertilizer", "rate": 4.0, "unit": "L/h"}],
			"outputs": [
				{"kind": "nutrients", "rate": 0.0094, "unit": "kg/h"},
				{"kind": "irrigation_water", "rate": 3.8, "unit": "L/h"},
			],
		},
	},
	# --- Biosphere closure, slice 2 (F-053): a nutrient solution that carries
	# its own N:P:K. Two machines put the missing elements into `nutrients`
	# (the struvite's phosphorus, the char's potassium); the Nutrient Solution
	# Tank is the tracked store a bed draws from (NutrientMix: a bed grows by
	# its scarcest element). Plan: plans/BIOSPHERE_CLOSURE_PLAN.md, Phase 2.
	{
		# Struvite back into solution: the settlers' crystals dissolved in
		# reclaimed water, so a bed can have the phosphorus. Struvite is
		# barely soluble at neutral pH: 169.2 ± 4.3 mg/L in deionized water at
		# 25 °C (Bhuiyan, Mavinic & Beckie 2007, Environmental Technology 28:
		# 1015–1026; the solubility product pKsp 13.26 is Ohlinger, Young &
		# Schroeder 1998, Water Research 32: 3607–3614). Sized to that: one
		# settler's 4.4 g/h (the Struvite Settler (urine) rate) needs
		# 4.4 g ÷ 0.169 g/L = 26 L/h of water. The pump that circulates it,
		# 5 W, is an estimate.
		# What the machine puts out: struvite is 5.7 % N and 12.6 % P by mass
		# (MgNH4PO4·6H2O, 245.4 g/mol), so 4.4 g/h carries 0.25 g N and
		# 0.555 g P. `nutrients` is N + P + K at the urine ratio, only 6.2 %
		# P, so MakeUp.derive_outputs can only pass on the P that the listed
		# nutrients rate could carry: 0.009 kg/h × 0.0619 = 0.557 g/h, just
		# above the struvite's 0.555 g (worked by hand: tools/diag/preset_tune.gd
		# solves the C, H, O closure and cannot see this carrying limit; the
		# rate is a carrying mass, not the dry weight of the dissolved N and P,
		# which is ~0.8 g/h). The remainder, Mg and the
		# water of crystallization (the leftover Mg, O and H), leaves with the
		# water, whose rate is 26 + 0.0044 - 0.009 so mass closes. The
		# derivation never passes more of an element than came in: P is the
		# struvite's, and the water's own trace nitrate and potassium
		# (~32 mg/L K) travel with the solution.
		"type": "processor", "label": "Struvite Dissolver", "icon": "💧",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Struvite Dissolver", "watts": 5.0, "cost": 120.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 1136.0,
			"io_absolute": true,
			"daily_note": "Struvite 4.4 g/h + reclaimed water 26 L/h + a 5 W pump → nutrients (the struvite's phosphorus and nitrogen; 0.17 g/L is all it dissolves at neutral pH, so 26 L/h of water carries 4.4 g/h) + 26 L/h of water. The way phosphorus gets back into a nutrient solution.",
			"unit_ops": ["mixing"],
			"air": "",
			"inputs": [
				{"kind": "struvite", "rate": 0.0044, "unit": "kg/h"},
				{"kind": "irrigation_water", "rate": 26.0, "unit": "L/h"},
			],
			"outputs": [
				{"kind": "nutrients", "rate": 0.009, "unit": "kg/h"},
				{"kind": "irrigation_water", "rate": 25.9954, "unit": "L/h"},
			],
		},
	},
	{
		# A barrel of biochar rinsed with reclaimed water: char is the library's
		# one place a fire's potassium ends up (the pyrolysis class sends 90 %
		# of the feed's K to the char, Lehmann & Joseph 2015, Biochar for
		# Environmental Management, 2nd ed.; the catalog's char holds 3.2 % K,
		# 1.5 % N, 0.93 % P, est). Most of a char's K is in water-soluble
		# salts; the share that rinses out here, ~60 %, is an ESTIMATE (the
		# book's figure is a range that depends on the feed and the pyrolysis
		# temperature). There is no ash kind in the library, so the leached
		# char goes out as `soil` (the Soil Blender's biochar-and-compost kind).
		# 0.5 kg/h of char (the Soil Blender's biochar rate) carries 15.2 g/h
		# K; with the nutrients rate of 0.1 kg/h MakeUp.derive_outputs passes
		# 9.2 g/h of it (60 %), with the N and P that the fixed N:P:K of the
		# `nutrients` kind takes with it (6.3 g/h N, 2.8 g/h P, est): K is the
		# largest share (about half), so the make-up is K-rich. The wetting
		# water (1 L per kg of char, est) stays in the leached char, which goes
		# out as 0.9 kg/h of soil: mass in = mass out. Not a static balance
		# (PresetBalance.EXCEPTIONS): the shared `soil` kind is compost's
		# make-up, with a fifth of char's carbon and less K. Passive: hand-turned
		# and gravity-drained.
		"type": "processor", "label": "Char Leach Barrel", "icon": "🛢",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Char Leach Barrel", "watts": 0.0, "cost": 80.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"io_absolute": true,
			"daily_note": "Biochar 0.5 kg/h + reclaimed water 0.5 L/h → nutrients (potassium-rich: about 60 % of the char's K rinses out, est) + 0.9 kg/h leached char (soil). A K source for a nutrient solution; passive.",
			"unit_ops": ["mixing"],
			"air": "",
			"inputs": [
				{"kind": "biochar", "rate": 0.5, "unit": "kg/h"},
				{"kind": "irrigation_water", "rate": 0.5, "unit": "L/h"},
			],
			"outputs": [
				{"kind": "nutrients", "rate": 0.1, "unit": "kg/h"},
				{"kind": "soil", "rate": 0.9, "unit": "kg/h", "label": "Leached char"},
			],
		},
	},
	{
		# Thermophilic compost bays for prunings, plate scraps and plot
		# biomass. Mixed garden matter is ~1.6 % N+P+K dry; ~30 % of the
		# nitrogen is lost as ammonia while it heats (Bernal et al. 2009,
		# Bioresource Technology 100: 5444). What the bays give back is the
		# nutrient, extracted as a compost tea for the beds; the carbon goes
		# to the air. Passive (turning it is a chore).
		"type": "processor", "label": "Hot Compost Bays", "icon": "🌱",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Hot Compost Bays", "watts": 0.0, "cost": 300.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"io_absolute": true,
			"daily_note": "Biomass 0.2 kg/h (~5 kg/day) → 2.2 g/h N+P+K as compost tea.",
			"unit_ops": ["composting"],
			# Carbon to the air, ~30 % of the N as ammonia; the P and K the tea
			# does not carry stay in the finished compost in the bays.
			"air": "oxidize_nh3",
			"retain": ["P", "K"],
			"inputs": [{"kind": "biomass", "rate": 0.2, "unit": "kg/h"}],
			"outputs": [{"kind": "nutrients", "rate": 0.0022, "unit": "kg/h"}],
		},
	},
	{
		# Supplies come in packed. Opening them leaves the packaging: about
		# 4 % of the food's weight in plastic and 8 % in card and tin for
		# shelf-stable bulk food (an ESTIMATE from EU households' ~36 kg of
		# plastic packaging a person a year, Eurostat 2021, most of it food's,
		# against ~550 kg of food eaten). Sorted at the bench: plastic for the
		# shredder, card and tin for the haul to town. Passive (hands).
		# v2 (food/waste realism pass): role "unpack" draws WHOLE products
		# FIFO from the supply store's item ledger — real net weights, real
		# kcal density into the pantry, real typed packaging ITEMS into the
		# bins (what the 3D bins draw). A store with no item identity (old
		# saves) unpacks on the v1 bulk split (0.88 / 0.04 / 0.08, Eurostat
		# 2021: ~36 kg plastic packaging per person-year on ~550 kg of food).
		# A typed waste kind lands on its own port, else the legacy umbrella
		# ports at the end. Output rates here are DISPLAY estimates (the
		# shipped catalog basket's rough shares); the engine moves the real
		# per-item masses.
		"type": "processor", "label": "Unpack & Sort Supplies", "icon": "📦",
		"width": 170.0, "height": 130.0,
		"specs": {
			"name": "Unpack & Sort Supplies", "watts": 0.0, "cost": 50.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"io_absolute": true,
			"role": "unpack",
			"unit_ops": ["sorting"],
			"daily_note": "Packaged supplies 3.41 kg/h → food + the packaging sorted by material (per-item masses; bulk split 0.88/0.04/0.08 when the store carries no item list).",
			"inputs": [{"kind": "packaged_food", "rate": 3.41, "unit": "kg/h"}],
			"outputs": [
				{"kind": "food", "rate": 3.0, "unit": "kg/h"},
				{"kind": "pet_waste", "rate": 0.02, "unit": "kg/h"},
				{"kind": "hdpe_waste", "rate": 0.01, "unit": "kg/h"},
				{"kind": "film_waste", "rate": 0.02, "unit": "kg/h"},
				{"kind": "mixed_plastic_waste", "rate": 0.02, "unit": "kg/h"},
				{"kind": "alu_waste", "rate": 0.01, "unit": "kg/h"},
				{"kind": "steel_waste", "rate": 0.06, "unit": "kg/h"},
				{"kind": "glass_waste", "rate": 0.17, "unit": "kg/h"},
				{"kind": "cardboard_waste", "rate": 0.08, "unit": "kg/h"},
				{"kind": "paper_waste", "rate": 0.02, "unit": "kg/h"},
				{"kind": "plastic_waste", "rate": 0.0, "unit": "kg/h"},
				{"kind": "packaging_waste", "rate": 0.0, "unit": "kg/h"},
			],
		},
	},
	{
		# Rain off a ground apron is not drinking water: a slow sand filter
		# (WHO: 90–99 % of bacteria) then a UV-C lamp (40 mJ/cm², the NSF/ANSI
		# 55 Class A dose) before the day tank. 25 W of lamp for 60 L/h.
		"type": "processor", "label": "Sand Filter + UV", "icon": "💧",
		"width": 140.0, "height": 130.0,
		"specs": {
			"name": "Sand Filter + UV", "watts": 25.0, "cost": 700.0,
			"unit_ops": ["filtration", "disinfection"],
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 0.42,
			"io_absolute": true,
			"daily_note": "Raw rainwater 60 L/h + 25 W UV → 60 L/h drinking water.",
			"inputs": [{"kind": "water", "rate": 60.0, "unit": "L/h"}],
			"outputs": [{"kind": "water", "rate": 60.0, "unit": "L/h"}],
		},
	},
	# Boundary imports — infinite supply that counts AGAINST closure score.
	# Earth play allows partial openness; Moon/Mars challenges forbid these.
	{
		# Waste plastic gathered from the town and the shoreline, for a site
		# whose own packaging has dried up. A MATERIAL import (something to
		# make with), not a supply anybody lives on.
		"type": "processor", "label": "Plastic Collection Run", "icon": "🚚",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Plastic Collection Run", "role": "import",
			"counts_as_import": true, "material_import": true,
			"watts": 0.0, "cost": 0.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"daily_note": "Bring in waste plastic, 1 kg/h while running (a run to town or along the shore).",
			"inputs": [],
			"outputs": [{"kind": "plastic_waste", "rate": 1.0, "unit": "kg/h"}],
		},
	},
	{
		"type": "processor", "label": "Grid Import", "icon": "🔌",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Grid Import", "role": "import",
			"counts_as_import": true,
			"watts": 0.0, "cost": 0.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"inputs": [],
			"outputs": [{"kind": "electric", "rate": 5.0, "unit": "kWh/h"}],
		},
	},
	{
		"type": "processor", "label": "Water Truck", "icon": "🚚",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Water Truck", "role": "import",
			"counts_as_import": true,
			"watts": 0.0, "cost": 0.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"inputs": [],
			"outputs": [{"kind": "water", "rate": 200.0, "unit": "L/h"}],
		},
	},
	{
		"type": "processor", "label": "Food Delivery", "icon": "📦",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Food Delivery", "role": "import",
			"counts_as_import": true,
			"watts": 0.0, "cost": 0.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"inputs": [],
			"outputs": [{"kind": "food", "rate": 2.0, "unit": "kg/h"}],
		},
	},
	{
		# The magnesium dose for the struvite settlers (F-053 slice 1): ~1 g of
		# MgO per litre of urine is a real reliance. Bittern or seawater
		# magnesium replacing it is a later idea (out of scope). A MATERIAL
		# import: something to make with, not a supply anybody lives on.
		"type": "processor", "label": "Magnesia Delivery", "icon": "📦",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Magnesia Delivery", "role": "import",
			"counts_as_import": true, "material_import": true,
			"import_kind": "magnesia",
			"watts": 0.0, "cost": 0.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"daily_note": "Bring in magnesia (MgO) for the struvite settlers, 0.01 kg/h while running (a sack is 25 kg).",
			"inputs": [],
			"outputs": [{"kind": "magnesia", "rate": 0.01, "unit": "kg/h"}],
		},
	},
	{
		# F-053 phase 3b: oxygen cylinders for a Sealed Atmosphere. A SUPPLY
		# somebody lives on (not a material import), so it is reliance on the
		# atmosphere channel. 0.1 kg/h while running is est: about four
		# people's breathing (0.8 kg O2 a person-day, NASA BVAD), roughly one
		# 9 kg cylinder (7 m3) every four days.
		"type": "processor", "label": "Bottled Oxygen Delivery", "icon": "📦",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Bottled Oxygen Delivery", "role": "import",
			"counts_as_import": true,
			"import_kind": "oxygen",
			"watts": 0.0, "cost": 0.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"daily_note": "Bring in bottled oxygen for a Sealed Atmosphere, 0.1 kg/h while running (a cylinder is about 9 kg). Wire it to the seal's oxygen in port.",
			"inputs": [],
			"outputs": [{"kind": "oxygen", "rate": 0.1, "unit": "kg/h"}],
		},
	},
	{
		# F-041 P13: the street gift station. Its draw is the GIFTS served
		# (tea: 0.25 L + 0.029 kWh; soup: 0.35 L + 0.12 kg + 0.045 kWh; the
		# P12 constants), stamped on the node by the population bridge each
		# tick (gift_water_lph / gift_food_kgph / gift_watts) and billed here,
		# never to the camp habitat. Wire a water store into the first input
		# and a food store into the second.
		"type": "processor", "label": "Gift station (kettle + urn)", "icon": "🍵",
		"width": 150.0, "height": 120.0,
		"specs": {
			"name": "Gift station", "role": "gift_station", "watts": 1500.0, "cost": 150.0,
			"energy_source": "ac", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"io_absolute": true,
			"requested_state": "on",
			"daily_note": "Tea and soup for people walking past. Water and food are drawn per gift served; the kettle draws only while gifts are being made.",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "food", "rate": 0.0, "unit": "kg/h"}],
			"outputs": [],
			"model_id": "gift_station",
		},
	},
]

# ---------------------------------------------------------------------------
# Habitats  (type = "processor", specs.role = "habitat")
# Mouths to feed. Rates are per-occupant; ResourceFlowEngine multiplies by
# specs.occupants. Water split: ~80% greywater / ~20% blackwater (WHO/UNEP
# domestic wastewater fractions). Food scraps ~20% of intake as wet biomass.
# ---------------------------------------------------------------------------

## What a kg of the habitat's SCRAPS output holds, for MassBalance only (the
## flow engine credits the biomass tank by HABITAT_FOOD_SCRAP_YIELD and never
## reads this). F-053 phase 3b: the scraps are kitchen waste, ~21 % dry
## matter, not the dry (80 % solids) plant matter the `biomass` kind stands
## for; costing them as the dry kind carried 0.114 kg C a day out of a
## person and left only 0.39 kg O2 / 0.44 kg CO2 a day to breathe (NASA BVAD:
## 0.82 / 1.04). Water 0.787 and C 0.104 kg/kg are the `food_waste` kind's own
## (Zhang et al. 2007, TS 22-31 %; est). N, P and K stay the `biomass` kind's:
## scraps N + the blackwater's N is the food's N (3 % apart), and the nutrient
## loops route those. H and O stay the kind's (MakeUp.embodied replaces only
## water, C, N, P, K). est.
const SCRAPS_MAKE_UP := {"water": 0.787, "C": 0.10397, "N": 0.012, "P": 0.002625, "K": 0.009}

const HABITATS: Array = [
	{
		"type": "processor", "label": "Population", "icon": "🏠",
		"width": 150.0, "height": 150.0,
		"specs": {
			"name": "Population", "role": "habitat", "occupants": 1,
			# pop_driven: simulate individual NPC agents (needs + wayfinding to
			# tagged spaces) instead of constant per-occupant rates.
			"pop_driven": false,
			"watts": 0.0, "cost": 0.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"inputs": [
				{"kind": "water", "rate": 2.083, "unit": "L/h"},
				{"kind": "food", "rate": 0.0625, "unit": "kg/h"},
				# Prepared meals (Kitchen → Meal Counter → here). Rate 0 →
				# inert in the constant-rate model; the pop sim's MEAL-FIRST
				# eating draws it when the port is wired and supplied, and
				# falls back to raw food otherwise.
				{"kind": "meal", "rate": 0.0, "unit": "meals/h"},
				# Fuel for gathering (fire circles). Rate 0 → inert in the
				# classic constant-rate model; only the NPC population sim
				# draws on it, and only when people gather at a fire.
				{"kind": "biomass", "rate": 0.0, "unit": "kg/h"},
			],
			"outputs": [
				{"kind": "greywater", "rate": 1.666, "unit": "L/h"},
				{"kind": "blackwater", "rate": 0.417, "unit": "L/h"},
				{"kind": "biomass", "rate": 0.0125, "unit": "kg/h", "make_up": SCRAPS_MAKE_UP},
			],
		},
	},
	{
		# The same people with urine-diverting (NoMix) flush toilets: the
		# bowl sends urine to its own port (~1.1 L a person a day caught of
		# 1.42) and only the brownwater (faeces, paper, the urine that missed)
		# leaves by the toilet port, as `brownwater` (2026-11-10; it was
		# blackwater, which carries all the urine's nitrogen). The flush
		# water, and so the water balance, is unchanged
		# (ResourceFlowEngine.HABITAT_URINE_YIELD / _DIVERSION).
		"type": "processor", "label": "Population (urine-diverting toilets)", "icon": "🏠",
		"width": 150.0, "height": 150.0,
		"specs": {
			"name": "Population", "role": "habitat", "occupants": 1,
			"pop_driven": false,
			"sanitation": "urine_diverting",
			"watts": 0.0, "cost": 0.0,
			"energy_source": "",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"inputs": [
				{"kind": "water", "rate": 2.083, "unit": "L/h"},
				{"kind": "food", "rate": 0.0625, "unit": "kg/h"},
				{"kind": "meal", "rate": 0.0, "unit": "meals/h"},
				{"kind": "biomass", "rate": 0.0, "unit": "kg/h"},
			],
			"outputs": [
				{"kind": "greywater", "rate": 1.666, "unit": "L/h"},
				{"kind": "brownwater", "rate": 0.37, "unit": "L/h"},
				{"kind": "biomass", "rate": 0.0125, "unit": "kg/h", "make_up": SCRAPS_MAKE_UP},
				{"kind": "urine", "rate": 0.047, "unit": "L/h"},
			],
		},
	},
]

# ---------------------------------------------------------------------------
# Resource containers  (type = "resource")
# Stores a non-electrical resource; level driven by ResourceFlowEngine timeline.
# Handles: input (resource, left) | output (resource, right)
# ---------------------------------------------------------------------------
const RESOURCES: Array = [
	{
		"type": "resource", "label": "Water Tank (50 gal)",  "icon": "🪣",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Water Tank", "resource_kind": "water",
			"capacity": "50 gal", "capacity_qty": 189.0, "capacity_unit": "L",
			"level": 0.5, "cost": 60.0,
		},
	},
	{
		"type": "resource", "label": "Water Tank (250 gal)", "icon": "🪣",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Water Tank 250", "resource_kind": "water",
			"capacity": "250 gal", "capacity_qty": 946.0, "capacity_unit": "L",
			"level": 0.5, "cost": 200.0,
		},
	},
	{
		"type": "resource", "label": "Waste Plastic Bin", "icon": "♻",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Waste Plastic Bin", "resource_kind": "plastic_waste",
			"capacity": "200 kg", "capacity_qty": 200.0, "capacity_unit": "kg",
			"level": 0.3, "cost": 40.0,
		},
	},
	# --- typed packaging-waste bins (food/waste realism pass, Phase 4) -------
	# One bin per material the unpack and the kitchen sort into. Capacities
	# are a week or two of a small camp's stream; the 3D bin prop (Phase 8)
	# draws the actual bottles and cans these hold.
	{
		"type": "resource", "label": "PET Bin", "icon": "🧴",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "PET Bin", "resource_kind": "pet_waste",
			"capacity": "40 kg", "capacity_qty": 40.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 25.0,
		},
	},
	{
		"type": "resource", "label": "HDPE Bin", "icon": "🧴",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "HDPE Bin", "resource_kind": "hdpe_waste",
			"capacity": "40 kg", "capacity_qty": 40.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 25.0,
		},
	},
	{
		"type": "resource", "label": "Film & Bag Bin", "icon": "🛍",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Film & Bag Bin", "resource_kind": "film_waste",
			"capacity": "25 kg", "capacity_qty": 25.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 25.0,
		},
	},
	{
		"type": "resource", "label": "Mixed Plastic Bin", "icon": "🥡",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Mixed Plastic Bin", "resource_kind": "mixed_plastic_waste",
			"capacity": "50 kg", "capacity_qty": 50.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 25.0,
		},
	},
	{
		"type": "resource", "label": "Aluminium Cans Bin", "icon": "🥫",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Aluminium Cans Bin", "resource_kind": "alu_waste",
			"capacity": "40 kg", "capacity_qty": 40.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 25.0,
		},
	},
	{
		"type": "resource", "label": "Steel Cans Bin", "icon": "🥫",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Steel Cans Bin", "resource_kind": "steel_waste",
			"capacity": "80 kg", "capacity_qty": 80.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 25.0,
		},
	},
	{
		"type": "resource", "label": "Glass Bin", "icon": "🫙",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Glass Bin", "resource_kind": "glass_waste",
			"capacity": "150 kg", "capacity_qty": 150.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 30.0,
		},
	},
	{
		"type": "resource", "label": "Cardboard Bin", "icon": "📦",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Cardboard Bin", "resource_kind": "cardboard_waste",
			"capacity": "60 kg", "capacity_qty": 60.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 25.0,
		},
	},
	{
		"type": "resource", "label": "Paper Bin", "icon": "📄",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Paper Bin", "resource_kind": "paper_waste",
			"capacity": "40 kg", "capacity_qty": 40.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 20.0,
		},
	},
	{
		"type": "resource", "label": "Cullet Store", "icon": "🫙",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Cullet Store", "resource_kind": "cullet",
			"capacity": "300 kg", "capacity_qty": 300.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 60.0,
		},
	},
	{
		# Where the can crusher's bales land (Phase 9). A store for now,
		# like cullet and rubble: haul-away / reuse are future consumers.
		"type": "resource", "label": "Scrap Metal Store", "icon": "🥫",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Scrap Metal Store", "resource_kind": "scrap_metal",
			"capacity": "500 kg", "capacity_qty": 500.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 60.0,
		},
	},
	{
		"type": "resource", "label": "Shredded Plastic", "icon": "✂",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Shredded Plastic Store", "resource_kind": "plastic_shred",
			"capacity": "100 kg", "capacity_qty": 100.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 80.0,
		},
	},
	{
		"type": "resource", "label": "Plastic Flake Store", "icon": "♦",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Plastic Flake Store", "resource_kind": "plastic_flake",
			"capacity": "100 kg", "capacity_qty": 100.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 80.0,
		},
	},
	{
		# The injection molder's output tank — parts count in units, not mass.
		"type": "resource", "label": "Finished Parts Bin", "icon": "🧩",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Finished Parts Bin", "resource_kind": "finished_part",
			"capacity": "200 units", "capacity_qty": 200.0, "capacity_unit": "units",
			"level": 0.0, "cost": 30.0,
		},
	},
	{
		# The Soil Blender's output store; feeds planting/grow beds.
		"type": "resource", "label": "Soil Bin", "icon": "🪴",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Soil Bin", "resource_kind": "soil",
			"capacity": "500 kg", "capacity_qty": 500.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 50.0,
		},
	},
	{
		"type": "resource", "label": "Biomass Store", "icon": "🌿",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Biomass Store", "resource_kind": "biomass",
			"capacity": "500 kg", "capacity_qty": 500.0, "capacity_unit": "kg",
			"level": 0.6, "cost": 120.0,
		},
	},
	{
		"type": "resource", "label": "Biochar Store", "icon": "🔥",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Biochar Store", "resource_kind": "biochar",
			"capacity": "150 kg", "capacity_qty": 150.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 90.0,
		},
	},
	{
		"type": "resource", "label": "Propane Tank (100 lb)","icon": "🛢",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Propane Tank", "resource_kind": "propane",
			"capacity": "100 lb", "capacity_qty": 45.0, "capacity_unit": "kg",
			"level": 0.7, "cost": 120.0,
		},
	},
	# Fuel stores: living vehicles parked within reach fill up from them.
	{
		"type": "resource", "label": "Fuel Store (Gasoline, 55 gal)", "icon": "⛽",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Gasoline", "resource_kind": "gasoline",
			"capacity": "55 gal", "capacity_qty": 208.0, "capacity_unit": "L",
			"level": 1.0, "cost": 180.0,
		},
	},
	{
		"type": "resource", "label": "Fuel Store (Diesel, 275 gal tote)", "icon": "⛽",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Diesel", "resource_kind": "diesel",
			"capacity": "275 gal", "capacity_qty": 1041.0, "capacity_unit": "L",
			"level": 1.0, "cost": 450.0,
		},
	},
	{
		"type": "resource", "label": "Thermal Storage",      "icon": "♨",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Thermal Buffer", "resource_kind": "thermal",
			"capacity": "80 gal", "capacity_qty": 302.0, "capacity_unit": "L",
			"level": 0.5, "cost": 350.0,
		},
	},
	{
		"type": "resource", "label": "Steam Buffer", "icon": "💨",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Steam Buffer", "resource_kind": "steam",
			"capacity": "50 kg", "capacity_qty": 50.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 200.0,
		},
	},
	# Invisible ∞ culvert outlet — credits water without a visible Elevation chip.
	# Siphon Lab / Bind creates one automatically downhill of the turbine.
	{
		"type": "resource", "label": "Culvert Outlet (∞)", "icon": "↘",
		"width": 72.0, "height": 72.0,
		"specs": {
			"name": "Culvert Outlet", "resource_kind": "water",
			"capacity": "∞", "capacity_qty": 1.0e12, "capacity_unit": "L",
			"level": 0.0, "cost": 0.0,
			"unlimited_capacity": true,
			"outlet_sink": true,
			"cumulative_l": 0.0,
			"live_in_lps": 0.0,
		},
	},
	{
		"type": "resource", "label": "Food Store (50 kg)", "icon": "🍎",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Food Store", "resource_kind": "food",
			"capacity": "50 kg", "capacity_qty": 50.0, "capacity_unit": "kg",
			"level": 0.8, "cost": 40.0,
		},
	},
	{
		# F-054 phase 3: where a crew's pick lands (a food forest or a flat
		# field's `fresh_out`). Not a Food Store: kind fresh_crop, empty, and
		# its kcal comes from the lots a pick writes (FreshCrop).
		"type": "resource", "label": "Fresh Crop Store (50 kg)", "icon": "🧺",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Fresh Crop Store", "resource_kind": "fresh_crop",
			"capacity": "50 kg", "capacity_qty": 50.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 40.0,
		},
	},
	{
		# The meal loop's buffer: Kitchen → here → habitat meal input.
		"type": "resource", "label": "Meal Counter (40 meals)", "icon": "🍲",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Meal Counter", "resource_kind": "meal",
			"capacity": "40 meals", "capacity_qty": 40.0, "capacity_unit": "meals",
			"level": 0.0, "cost": 30.0,
		},
	},
	{
		"type": "resource", "label": "Packaging Waste Bin", "icon": "🗑",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Packaging Waste Bin", "resource_kind": "packaging_waste",
			"capacity": "60 kg", "capacity_qty": 60.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 25.0,
		},
	},
	{
		"type": "resource", "label": "Greywater Tank", "icon": "🚿",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Greywater Tank", "resource_kind": "greywater",
			"capacity": "200 L", "capacity_qty": 200.0, "capacity_unit": "L",
			"level": 0.0, "cost": 80.0,
		},
	},
	{
		"type": "resource", "label": "Blackwater Tank", "icon": "🚽",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Blackwater Tank", "resource_kind": "blackwater",
			"capacity": "100 L", "capacity_qty": 100.0, "capacity_unit": "L",
			"level": 0.0, "cost": 90.0,
		},
	},
	{
		"type": "resource", "label": "Nutrient Store", "icon": "🌱",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Nutrient Store", "resource_kind": "nutrients",
			"capacity": "100 kg", "capacity_qty": 100.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 50.0,
		},
	},
	{
		"type": "resource", "label": "Liquid Fertilizer Tank", "icon": "🧪",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Liquid Fertilizer Tank", "resource_kind": "liquid_fertilizer",
			"capacity": "200 L", "capacity_qty": 200.0, "capacity_unit": "L",
			"level": 0.0, "cost": 75.0,
		},
	},
	{
		# A month's urine for ten people (~14 L a day): stored urine sanitises
		# itself in about a month at 20 °C (WHO 2006, Guidelines for the safe
		# use of excreta, vol. 4).
		"type": "resource", "label": "Urine Storage Tank (1000 L)", "icon": "🟡",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Urine Storage Tank", "resource_kind": "urine",
			"capacity": "1000 L", "capacity_qty": 1000.0, "capacity_unit": "L",
			"level": 0.0, "cost": 250.0,
		},
	},
	{
		# Treated greywater and distillate for the plots: never wire it to a
		# drinking tap.
		"type": "resource", "label": "Reclaimed Water Tank", "icon": "🪣",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Reclaimed Water Tank", "resource_kind": "irrigation_water",
			"capacity": "1000 L", "capacity_qty": 1000.0, "capacity_unit": "L",
			"level": 0.0, "cost": 200.0,
		},
	},
	{
		# A lined, shallow pan the brine dries in (in the desert sun, a few
		# litres a day evaporate from a square metre).
		"type": "resource", "label": "Salt Pan (brine)", "icon": "🧂",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Salt Pan", "resource_kind": "brine",
			"capacity": "500 L", "capacity_qty": 500.0, "capacity_unit": "L",
			"level": 0.0, "cost": 60.0,
		},
	},
	# F-053 slice 1 stores. Each names its resource_kind: the name guesser
	# (ResourceKinds.infer_kind_from_name) never decides for these.
	{
		# A bin for the settlers' struvite, a slow-release P fertilizer.
		"type": "resource", "label": "Struvite Store", "icon": "💎",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Struvite Store", "resource_kind": "struvite",
			"capacity": "100 kg", "capacity_qty": 100.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 40.0,
		},
	},
	{
		# F-053 slice 2: the store a bed draws a nutrient solution from, with
		# its own N:P:K. `track_composition` makes the tank keep what the
		# machines feeding it (the Struvite Dissolver, Urine Nutrient Recovery,
		# the Char Leach Barrel, the Nitrification Filter) put in, and a bed
		# wired to it grows by its scarcest element (NutrientMix). The plain
		# Nutrient Store above stays untracked: a bed on it is never limited.
		"type": "resource", "label": "Nutrient Solution Tank (200 L)", "icon": "🌱",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Nutrient Solution Tank", "resource_kind": "nutrients",
			"capacity": "200 L", "capacity_qty": 200.0, "capacity_unit": "L",
			"level": 0.0, "cost": 90.0, "track_composition": true,
		},
	},
	{
		# A covered bin for the crystallizer's salt.
		"type": "resource", "label": "Salt Store (crystal)", "icon": "🧂",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Salt Store", "resource_kind": "salt",
			"capacity": "100 kg", "capacity_qty": 100.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 40.0,
		},
	},
	{
		# Magnesia (MgO) comes in 25 kg sacks.
		"type": "resource", "label": "Magnesia Sacks (25 kg)", "icon": "🛍",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Magnesia Sacks", "resource_kind": "magnesia",
			"capacity": "25 kg", "capacity_qty": 25.0, "capacity_unit": "kg",
			"level": 0.0, "cost": 30.0,
		},
	},
	{
		# A lidded HDPE drum for the Freeze Concentrator's wood acid (~18 %
		# acetic acid: HDPE holds it; keep it out of steel).
		"type": "resource", "label": "Wood Acid Drum (200 L)", "icon": "🛢",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Wood Acid Drum", "resource_kind": "wood_acid",
			"capacity": "200 L", "capacity_qty": 200.0, "capacity_unit": "L",
			"level": 0.0, "cost": 90.0,
		},
	},
	{
		# What a camp brings in to eat while its own food is getting going.
		"type": "resource", "label": "Supply Stores (packaged food)", "icon": "📦",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Supply Stores", "resource_kind": "packaged_food",
			"capacity": "1500 kg", "capacity_qty": 1500.0, "capacity_unit": "kg",
			"level": 1.0, "cost": 0.0,
			# The default STAPLES basket (food/waste realism plan Phase 9):
			# counts are RATIOS — the engine seeds the store's item ledger
			# from this manifest SCALED to the store's own kg, so a freshly
			# placed store unpacks as real products (typed packaging and
			# honest kcal) instead of the bulk split. Shipped-catalog ids;
			# weighted toward dry staples (pasta, canned beans) with drink
			# cartons / bottles, a glass jar and a film snack — ~95 kg gross
			# per basket as written.
			"manifest": {
				"8076802085738": 80,   # pasta 500 g, card box + film
				"5000157024671": 60,   # canned beans 415 g, steel can
				"7394376616501": 15,   # oat drink 1 L, carton
				"5449000054227": 8,    # cola 1 L, PET bottle
				"3017624010701": 15,   # hazelnut spread 400 g, glass jar
				"0028400090896": 40,   # tortilla chips 28 g, film bag
			},
		},
	},
	{
		"type": "resource", "label": "Biogas Store", "icon": "💨",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Biogas Store", "resource_kind": "biogas",
			"capacity": "10 m³", "capacity_qty": 10.0, "capacity_unit": "m³",
			"level": 0.0, "cost": 120.0,
		},
	},
	{
		"type": "resource", "label": "HomeBiogas Gas Bag", "icon": "💨",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "HomeBiogas Gas Bag", "resource_kind": "biogas",
			"capacity": "0.7 m³", "capacity_qty": 0.7, "capacity_unit": "m³",
			"level": 0.0, "cost": 0.0,
		},
	},
	{
		"type": "resource", "label": "Food Waste Bin", "icon": "🗑",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Food Waste Bin", "resource_kind": "food_waste",
			"capacity": "50 L", "capacity_qty": 50.0, "capacity_unit": "L",
			"level": 1.0, "cost": 40.0,
		},
	},
	{
		"type": "resource", "label": "Manure Store", "icon": "🪣",
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Manure Store", "resource_kind": "manure",
			"capacity": "200 L", "capacity_qty": 200.0, "capacity_unit": "L",
			"level": 1.0, "cost": 60.0,
		},
	},
]

# ---------------------------------------------------------------------------
# Planetary Basic Income (type = "pbi") — fundamental SoI sources.
# Always present on the graph; locked / non-removable.
# ---------------------------------------------------------------------------
const PBIS: Array = [
	{
		"type": "pbi", "label": "Sunlight", "icon": "☀",
		"width": 128.0, "height": 128.0, "locked": true,
		"specs": {
			"name": "Sunlight", "resource_kind": "sunlight",
			"fundamental": true, "locked": true,
		},
	},
	{
		"type": "pbi", "label": "Rain", "icon": "🌧",
		"width": 128.0, "height": 128.0, "locked": true,
		"specs": {
			"name": "Rain", "resource_kind": "water",
			"fundamental": true, "locked": true,
		},
	},
	{
		"type": "pbi", "label": "Wind", "icon": "🌬",
		"width": 128.0, "height": 128.0, "locked": true,
		"specs": {
			"name": "Wind", "resource_kind": "wind",
			"fundamental": true, "locked": true,
		},
	},
]

# ---------------------------------------------------------------------------
# Rain catchment sources  (type = "catchment")
# Credits captured rainwater into connected water tanks via ResourceFlowEngine.
# ---------------------------------------------------------------------------
const CATCHMENTS: Array = [
	{
		"type": "catchment", "label": "SoI Rain Catchment", "icon": "🌧",
		"width": 110.0, "height": 90.0,
		"specs": {
			"name": "SoI Rain Catchment", "catchment_kind": "rain",
			"use_soi_area": true, "area_m2": 50.0, "runoff_coeff": 0.75, "cost": 0.0,
		},
	},
	{
		"type": "catchment", "label": "Roof Catchment (50 m²)", "icon": "🌧",
		"width": 110.0, "height": 90.0,
		"specs": {
			"name": "Roof Catchment", "area_m2": 50.0, "runoff_coeff": 0.85, "cost": 0.0,
		},
	},
	{
		"type": "catchment", "label": "Ground Catchment (200 m²)", "icon": "🌧",
		"width": 110.0, "height": 90.0,
		"specs": {
			"name": "Ground Catchment", "area_m2": 200.0, "runoff_coeff": 0.70, "cost": 0.0,
		},
	},
]

# ---------------------------------------------------------------------------
# Grow beds / plants  (type = "plant")
# Monteith LUE: ambient PAR × area × LUE → biomass; water required, nutrients
# optional. Sunlight is non-blocking (no radiant wire needed).
# ---------------------------------------------------------------------------
const PLANTS: Array = [
	{
		"type": "plant", "label": "Grow Bed (10 m²)", "icon": "🌱",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Grow Bed", "area_m2": 10.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 200.0,
			# 3D link: Place in world → procedural grow bed + bound graph node.
			"model_id": "grow_bed",
		},
	},
	{
		"type": "plant", "label": "Garden Plot (50 m²)", "icon": "🌱",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Garden Plot", "area_m2": 50.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 500.0,
			"model_id": "grow_bed",
		},
	},
	{
		"type": "plant", "label": "Vegetable Bed (10 m²)", "icon": "🥕",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Vegetable Bed", "area_m2": 10.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 250.0,
			# The edible share of the dry biomass the bed grows (a vegetable
			# crop's harvest index, ~0.5–0.7: Hay & Porter, The Physiology of
			# Crop Yield, 2006). With it the bed's output port is FOOD and the
			# flow engine credits a food store, not the firewood pile.
			"food_fraction": 0.6,
			# kcal per kg of the edible DRY MATTER this bed credits as food (vegetables run 3,000-3,600 kcal per kg of dry matter: USDA FoodData Central fresh values / dry share; est)
			"food_kcal_per_kg": 3200.0,
			"model_id": "grow_bed",
		},
	},
	{
		"type": "plant", "label": "Market Garden (50 m²)", "icon": "🥕",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Market Garden", "area_m2": 50.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 600.0,
			"food_fraction": 0.6,
			# kcal per kg of the edible DRY MATTER this bed credits as food (vegetables run 3,000-3,600 kcal per kg of dry matter: USDA FoodData Central fresh values / dry share; est)
			"food_kcal_per_kg": 3200.0,
			"model_id": "grow_bed",
		},
	},
	{
		# The beds of one 20 m greenhouse dome (DomeLabPresets "greenhouse_20m"):
		# five concentric ring beds 1.2 m wide with 0.6 m paths, a keyhole slot
		# from the door to a compost basket in the middle. 192.5 m² of soil.
		"type": "plant", "label": "Greenhouse Keyhole Beds (20 m dome)", "icon": "🥬",
		"width": 170.0, "height": 140.0,
		"specs": {
			"name": "Greenhouse Beds", "area_m2": 192.5, "use_soi_area": false,
			"lue_g_per_mj": 2.0,
			# Net of the water a closed dome condenses back out of its air and
			# returns to the drip line (a closed greenhouse recovers most of what
			# its plants transpire; vented, it would be several times this).
			"water_l_per_kg": 40.0,
			# N + P + K taken up per kg of whole-plant dry matter (vegetables run
			# 1.5-3 %; the low end, for beds fed on compost and urine).
			"nutrient_kg_per_kg": 0.015,
			# Twin-wall polycarbonate passes about 80 % of the light.
			"sunlight_factor": 0.8,
			# Protected cropping: the dome keeps the winter cold and (with shade
			# cloth and its vents) the summer heat off, so growth follows the light
			# all year (PlantGrowth.season_for_specs).
			"protected_season": 0.9,
			"food_fraction": 0.6,
			# kcal per kg of the edible DRY MATTER this bed credits as food (vegetables run 3,000-3,600 kcal per kg of dry matter: USDA FoodData Central fresh values / dry share; est)
			"food_kcal_per_kg": 3200.0,
			# Sown section by section when the beds are built; a full harvest about
			# two months on.
			"establish_days": 60.0,
			"cost": 4800.0,
			"daily_note": "192.5 m² of mixed vegetables under polycarbonate: twelve domes make about 15 kg of food a day at Bombay Beach once established, more in spring and summer, less in winter. Stalks, leaves and vines leave on the residue port for compost.",
			"model_id": "grow_bed",
			"grow_bed_spec": {"layout": "keyhole", "crops": "garden"},
		},
	},
	{
		# A garden robot's bed from the FarmBot designer (core/farmbotlab/):
		# the bed's area grows food like any vegetable bed; the robot sows,
		# waters, weeds and photographs it (its days in FarmBotJobs). Open
		# "Edit FarmBot…" on its prop to change the bed, crops or schedule.
		"type": "plant", "label": "FarmBot bed (designed)", "icon": "🤖",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "FarmBot bed", "area_m2": 18.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "food_fraction": 0.6, "establish_days": 45.0,
			# kcal per kg of the edible DRY MATTER this bed credits as food (vegetables run 3,000-3,600 kcal per kg of dry matter: USDA FoodData Central fresh values / dry share; est)
			"food_kcal_per_kg": 3200.0,
			"cost": 4500.0, "farmbot_spec": {},
			"daily_note": "A raised bed tended by a gantry robot: it sows, waters, weeds and photographs the bed on its own schedule.",
			"model_id": "farmbot",
		},
	},
	{
		"type": "plant", "label": "SoI Canopy Bed", "icon": "🌳",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "SoI Canopy Bed", "area_m2": 100.0, "use_soi_area": true,
			"lue_g_per_mj": 1.5, "water_l_per_kg": 40.0, "nutrient_kg_per_kg": 0.015,
			"sunlight_factor": 1.0, "cost": 0.0,
		},
	},
	# ----- F-053 slice 4 (plans/BIOSPHERE_CLOSURE_PLAN.md, Phase 4) -----------------
	# Sunlit microalgae panels and two N2-fixing beds. All four are ordinary
	# `plant` presets: the LUE / PAR path, establishment and the sealed-air CO2
	# growth modifier (slice 3b) apply with no engine change.
	#
	# Microalgae on the LUE model: culture density and temperature are NOT
	# modelled (a real culture crashes when it is too dense, too hot or too cold,
	# and a panel is only as good as its operator). The rate here is the sunlit,
	# well-run figure; it is an upper bound, not a forecast.
	{
		# Chlorella in a flat-plate photobioreactor behind glass.
		# LUE ~2 g DM per MJ of PAR: outdoor flat panels convert about 1.5-3 % of TOTAL
		# sunlight (about 3-6 % of PAR) into biomass (Tredici 2010, Biofuels 1(1):143),
		# at ~21 MJ/kg of algal dry matter (est): 2 g/MJ x 21 kJ/g = 4.2 % of PAR,
		# 1.9 % of total sunlight (PAR is 45 % of it), inside both bands.
		"type": "plant", "label": "Chlorella Photobioreactor Panel (10 m²)", "icon": "🟢",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Chlorella Panel", "area_m2": 10.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0,
			# Picture only (CultureSurface): the tint and the flat surface. No rate.
			"culture": "chlorella", "culture_surface": true,
			# Placed in the world as a flat-panel reactor (PbrBuilder).
			"model_id": "pbr_flat_panel",
			# Closed culture: only the water that leaves with the harvested paste is
			# made up (about 5 L per kg dry matter; est). Not the 50 L/kg of a soil bed.
			"water_l_per_kg": 5.0,
			# N ~7 % (Chisti 2007, Biotechnol. Adv. 25:294: CH1.83 O0.48 N0.11 = 6.7 % N),
			# P ~1 % (est), K 2.25 % (est). N-heavy, 0.1025 kg per kg in all. K is above the
			# ~1 % first guessed: MassBalance.plant_io sizes the inputs per kg of FOOD out,
			# and with food_fraction 0.3 each kg of food comes with 2.3 kg of residue
			# carrying its own K (the biomass / food kinds' make-ups), so the balance
			# only closes (no K "made") at about this K. The engine draws per kg of the
			# whole crop, so the bag is asked for 2.25 % K of what grows.
			"nutrient_kg_per_kg": 0.1025,
			"npk_demand": {"N": 0.07, "P": 0.01, "K": 0.0225},
			# Glass passes about 90 % of PAR (est).
			"sunlight_factor": 0.9,
			# The edible share (est). The rest leaves on the residue port, to compost or
			# the digester, like any food crop's.
			"food_fraction": 0.3,
			# kcal per kg of algal dry matter (dried spirulina 2,900 kcal/kg, USDA FoodData Central; chlorella est the same)
			"food_kcal_per_kg": 3000.0,
			"cost": 3000.0,
			# i18n:extract
			"daily_note": "A sunlit flat-panel Chlorella culture: dry matter from CO2, water and N-heavy nutrients, giving off oxygen. Large amounts of chlorella in the diet made people ill in BIOS-3, so send most of the harvest to compost or fodder and eat only a little.",
		},
	},
	{
		# Spirulina (Arthrospira) in a covered raceway. Same pattern as the Chlorella
		# panel; a raceway is shallower in light use than a flat panel, so a little
		# less: 1.8 g DM/MJ PAR x 21 kJ/g = 3.8 % of PAR, 1.7 % of total sunlight
		# (Tredici 2010, Biofuels 1(1):143, band 1.5-3 %).
		"type": "plant", "label": "Spirulina Raceway Panel (10 m²)", "icon": "🟢",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Spirulina Raceway", "area_m2": 10.0, "use_soi_area": false,
			"lue_g_per_mj": 1.8,
			# Picture only (CultureSurface): the tint and the flat surface. No rate.
			"culture": "spirulina", "culture_surface": true,
			# Placed in the world as an open raceway with a paddlewheel (PbrBuilder).
			"model_id": "culture_raceway",
			"water_l_per_kg": 5.0,
			# Protein ~60 % of dry matter (Habib et al. 2008, FAO Fisheries and Aquaculture
			# Circular 1034: 60-71 %; the low end) = 9.6 % N at 6.25; P ~1 %, K 2.25 % (est;
			# K as for the Chlorella panel, so the per-kg-of-food balance closes).
			"nutrient_kg_per_kg": 0.1285,
			"npk_demand": {"N": 0.096, "P": 0.01, "K": 0.0225},
			"sunlight_factor": 0.9,
			"food_fraction": 0.3,
			# kcal per kg of algal dry matter (dried spirulina 2,900 kcal/kg, USDA FoodData Central; chlorella est the same)
			"food_kcal_per_kg": 3000.0,
			"cost": 1800.0,
			# i18n:extract
			"daily_note": "A sunlit Spirulina raceway: about 60 % protein by dry weight, the most N-hungry of the beds. Algae have limits as a staple (BIOS-3 crews fell ill on large amounts of chlorella), so send most of the harvest to compost or fodder.",
		},
	},
	{
		# A forage legume ley. LUE, water, nutrient rate and light match the Garden Plot.
		# food_fraction 0: it makes green manure and fodder biomass, not a meal.
		# n_fixed_share 0.75: perennial forage legumes take 60-90 % of their N from the
		# air (Carlsson & Huss-Danell 2003, Plant Soil 253:353). NutrientMix.demand_of
		# takes that share off the N the bed asks of the nutrient bag; the bag withdrawal
		# itself is unchanged (the bed draws a well-mixed solution), and the element
		# balance shows the rest arriving as N2 from the air.
		"type": "plant", "label": "Clover Ley (50 m²)", "icon": "☘",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Clover Ley", "area_m2": 50.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 150.0,
			"food_fraction": 0.0,
			"n_fixed_share": 0.75,
			"model_id": "grow_bed",
			# i18n:extract
			"daily_note": "Clover and grass ley: green manure and fodder, not food. About three quarters of its nitrogen comes from the air, so it asks the nutrient store for much less N.",
		},
	},
	{
		# A floating mat of Azolla (with its Anabaena partner) on a shallow pond. Phase 7's
		# rice-azolla-tilapia paddy will reuse this preset; that paddy is not built here.
		# n_fixed_share 0.9; about 1.1 kg N per hectare per day from the air (Wagner 1997,
		# Bot. Rev. 63:1). LUE 0.45 g/MJ (est; about 1 % of PAR) is set so a pond makes
		# about 3 g of dry matter per m² per day at a temperate site's mean PAR
		# (resource_flow_selftest measures it), which at ~3.7 % N in the dry matter (est)
		# is 0.11 g N m⁻² d⁻¹ = 1.1 kg N ha⁻¹ d⁻¹. Water-heavy: a mat loses about
		# 3 L m⁻² d⁻¹ (est) for 3 g of dry matter, ~1000 L per kg.
		"type": "plant", "label": "Azolla Pond (10 m²)", "icon": "🌿",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Azolla Pond", "area_m2": 10.0, "use_soi_area": false,
			"lue_g_per_mj": 0.45, "water_l_per_kg": 1000.0,
			# Picture only (CultureSurface): the tint and the flat surface. No rate.
			"culture": "azolla", "culture_surface": true,
			# Placed in the world as a lined tray (PbrBuilder); wired from a pond
			# tank, the mat is drawn on that pond (AquaticRuntime).
			"model_id": "culture_tray",
			# P ~0.5 % and K ~2 % of the dry matter (est); its N is nearly all fixed.
			"nutrient_kg_per_kg": 0.065,
			"npk_demand": {"N": 0.04, "P": 0.005, "K": 0.02},
			"n_fixed_share": 0.9,
			"sunlight_factor": 1.0,
			"food_fraction": 0.0,
			"cost": 200.0,
			# i18n:extract
			"daily_note": "A floating Azolla mat that fixes nitrogen from the air: about 1.1 kg of N per hectare per day. Green manure and fodder, not food. It drinks a lot of water.",
		},
	},
	# More closed photobioreactors (the algae pass, 2026-12-13). Each grows a
	# Chlorella culture as the flat panel does (the same N, P and K per kg, the
	# same edible share and the same water made up with the harvest); they
	# differ in how well they use light, how much light reaches the culture
	# and what they cost. `area_m2` is the ground they light.
	{
		# A fence-type tubular reactor: 50 mm glass tubes in a serpentine on a
		# frame, a degassing column and a pump. Tubular reactors reach ~3-5 % of
		# PAR as biomass outdoors (Acién et al. 2012, Biotechnol. Adv. 30:1344;
		# Tredici 2010): 2.4 g DM/MJ PAR x 21 kJ/g = 5 % of PAR (high side, est).
		# Glass and the frame pass about 85 % of the light (est). Cost: a pilot
		# fence of ~0.4 m³ (est).
		"type": "plant", "label": "Tubular Photobioreactor (8 m²)", "icon": "🟢",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Tubular Photobioreactor", "area_m2": 8.0, "use_soi_area": false,
			"lue_g_per_mj": 2.4,
			"culture": "chlorella", "culture_surface": true,
			"model_id": "pbr_tubular",
			"water_l_per_kg": 5.0,
			"nutrient_kg_per_kg": 0.1025,
			"npk_demand": {"N": 0.07, "P": 0.01, "K": 0.0225},
			"sunlight_factor": 0.85,
			"food_fraction": 0.3,
			# kcal per kg of algal dry matter (dried spirulina 2,900 kcal/kg, USDA FoodData Central; chlorella est the same)
			"food_kcal_per_kg": 3000.0,
			"cost": 9000.0,
			# i18n:extract
			"daily_note": "A sunlit tubular Chlorella reactor: glass tubes in a fence, a pump and a degassing column. The densest outdoor culture, and the dearest. Send most of the harvest to compost or fodder and eat only a little.",
		},
	},
	{
		# Six bubble columns, 0.25 m across and 2.2 m tall, aerated from the
		# bottom (Sánchez Mirón et al. 1999, J. Biotechnol. 70:249). Light
		# comes in round the sides, so a small footprint lights ~3 m² (est);
		# columns shade each other: 1.6 g DM/MJ PAR (est).
		"type": "plant", "label": "Bubble-Column Photobioreactor (6 columns)", "icon": "🟢",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Bubble Columns", "area_m2": 3.0, "use_soi_area": false,
			"lue_g_per_mj": 1.6,
			"culture": "chlorella", "culture_surface": true,
			"model_id": "pbr_column",
			"water_l_per_kg": 5.0,
			"nutrient_kg_per_kg": 0.1025,
			"npk_demand": {"N": 0.07, "P": 0.01, "K": 0.0225},
			"sunlight_factor": 0.85,
			"food_fraction": 0.3,
			# kcal per kg of algal dry matter (dried spirulina 2,900 kcal/kg, USDA FoodData Central; chlorella est the same)
			"food_kcal_per_kg": 3000.0,
			"cost": 2200.0,
			# i18n:extract
			"daily_note": "Six glass bubble columns of Chlorella, aerated from below. Small and easy to clean; the columns shade each other.",
		},
	},
	{
		# Polyethylene bags hung on a frame, aerated from the top: the cheap
		# hatchery reactor. The film scatters and fouls: 80 % of the light and
		# 1.4 g DM/MJ PAR (est). The bags are replaced every few months.
		"type": "plant", "label": "Hanging-Bag Photobioreactor (7 bags)", "icon": "🟢",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Hanging Bags", "area_m2": 4.0, "use_soi_area": false,
			"lue_g_per_mj": 1.4,
			"culture": "chlorella", "culture_surface": true,
			"model_id": "pbr_bag",
			"water_l_per_kg": 5.0,
			"nutrient_kg_per_kg": 0.1025,
			"npk_demand": {"N": 0.07, "P": 0.01, "K": 0.0225},
			"sunlight_factor": 0.8,
			"food_fraction": 0.3,
			# kcal per kg of algal dry matter (dried spirulina 2,900 kcal/kg, USDA FoodData Central; chlorella est the same)
			"food_kcal_per_kg": 3000.0,
			"cost": 450.0,
			# i18n:extract
			"daily_note": "Seven film bags of Chlorella hung on a frame and bubbled with air: the cheapest closed reactor. The film clouds over and the bags are changed every few months.",
		},
	},
	# Vining crops on a trellis (VineTrellis, record key trellis_spec). The
	# area is the bed under the structure; growth uses the Garden Plot's light
	# use efficiency, water and nutrient rates (estimates). food_fraction is
	# the edible share of the dry matter (estimates; hops are a flavouring).
	{
		"type": "plant", "label": "Gourd Tunnel", "icon": "🥒",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Gourd Tunnel", "area_m2": 9.6, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 150.0,
			"food_fraction": 0.50,
			"vine_crop": "bottle_gourd",
			"model_id": "vine_trellis",
			"trellis_spec": {"crop": "bottle_gourd", "form": "tunnel"},
		},
	},
	{
		"type": "plant", "label": "Hop Yard Row", "icon": "🌿",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Hop Yard Row", "area_m2": 6.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0,
			# Per kg of cones: the bines are 85 % of the crop, so the uptake is
			# high. ~150 kg N and ~150 kg K/ha for 1.5-2 t of dry cones/ha
			# (hop fertiliser guides, est).
			"nutrient_kg_per_kg": 0.172,
			"npk_demand": {"N": 0.08, "P": 0.012, "K": 0.08},
			"sunlight_factor": 1.0, "cost": 150.0,
			"food_fraction": 0.15,
			"vine_crop": "hops",
			"model_id": "vine_trellis",
			"trellis_spec": {"crop": "hops", "form": "hop_yard"},
		},
	},
	{
		"type": "plant", "label": "Grape Row", "icon": "🍇",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Grape Row", "area_m2": 7.2, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 150.0,
			"food_fraction": 0.60,
			"vine_crop": "grape",
			"model_id": "vine_trellis",
			"trellis_spec": {"crop": "grape", "form": "vineyard"},
		},
	},
	{
		"type": "plant", "label": "Kiwi Pergola", "icon": "🥝",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Kiwi Pergola", "area_m2": 9.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 150.0,
			"food_fraction": 0.55,
			"vine_crop": "kiwi",
			"model_id": "vine_trellis",
			"trellis_spec": {"crop": "kiwi", "form": "pergola"},
		},
	},
	{
		"type": "plant", "label": "Bean Teepee", "icon": "🫘",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Bean Teepee", "area_m2": 2.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 150.0,
			"food_fraction": 0.45,
			"vine_crop": "pole_bean",
			"model_id": "vine_trellis",
			"trellis_spec": {"crop": "pole_bean", "form": "teepee"},
		},
	},
	{
		"type": "plant", "label": "Pea Fence", "icon": "🫛",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Pea Fence", "area_m2": 3.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 150.0,
			"food_fraction": 0.45,
			"vine_crop": "pea",
			"model_id": "vine_trellis",
			"trellis_spec": {"crop": "pea", "form": "pea_fence"},
		},
	},
	{
		"type": "plant", "label": "Cucumber A-frame", "icon": "🥒",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Cucumber A-frame", "area_m2": 3.6, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 150.0,
			"food_fraction": 0.50,
			"vine_crop": "cucumber",
			"model_id": "vine_trellis",
			"trellis_spec": {"crop": "cucumber", "form": "a_frame"},
		},
	},
	{
		"type": "plant", "label": "Squash Patch", "icon": "🎃",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Squash Patch", "area_m2": 9.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 150.0,
			"food_fraction": 0.50,
			"vine_crop": "squash_vine",
			"model_id": "vine_trellis",
			"trellis_spec": {"crop": "squash_vine", "form": "ground"},
		},
	},
	{
		"type": "plant", "label": "Pumpkin Patch", "icon": "🎃",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Pumpkin Patch", "area_m2": 12.0, "use_soi_area": false,
			"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
			"sunlight_factor": 1.0, "cost": 150.0,
			"food_fraction": 0.50,
			"vine_crop": "pumpkin",
			"model_id": "vine_trellis",
			"trellis_spec": {"crop": "pumpkin", "form": "ground"},
		},
	},
	# Flat field crops (FieldCrop, F-054 phase 6) as library nodes, for a site
	# with no mapped farmland: the same node a map field makes (terrace yield,
	# labour and water, no steps), on a 0.1 ha plot. The harvest is FRESH crop
	# on fresh_out (Fresh Crop Store, then Crop Preserve makes it food), the
	# straw / haulm biomass on residue_out. The builder (and the world) sets
	# field_id and the climate factor for the site.
	{
		"type": "plant", "label": "Wheat Field (0.1 ha)", "icon": "🌾",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Wheat Field", "area_m2": 1000.0, "use_soi_area": false,
			"field_id": "fld_lib", "crop": "wheat", "labour": "free",
			"fresh_held_kg": 0.0, "cost": 400.0,
		},
	},
	{
		"type": "plant", "label": "Barley Field (0.1 ha)", "icon": "🌾",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Barley Field", "area_m2": 1000.0, "use_soi_area": false,
			"field_id": "fld_lib", "crop": "barley", "labour": "free",
			"fresh_held_kg": 0.0, "cost": 400.0,
		},
	},
	{
		"type": "plant", "label": "Maize Field (0.1 ha)", "icon": "🌽",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Maize Field", "area_m2": 1000.0, "use_soi_area": false,
			"field_id": "fld_lib", "crop": "maize", "labour": "free",
			"fresh_held_kg": 0.0, "cost": 400.0,
		},
	},
	{
		"type": "plant", "label": "Sorghum Field (0.1 ha)", "icon": "🌾",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Sorghum Field", "area_m2": 1000.0, "use_soi_area": false,
			"field_id": "fld_lib", "crop": "sorghum", "labour": "free",
			"fresh_held_kg": 0.0, "cost": 400.0,
		},
	},
	{
		"type": "plant", "label": "Beans Field (0.1 ha)", "icon": "🫘",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Beans Field", "area_m2": 1000.0, "use_soi_area": false,
			"field_id": "fld_lib", "crop": "beans", "labour": "free",
			"fresh_held_kg": 0.0, "cost": 400.0,
		},
	},
	{
		"type": "plant", "label": "Potato Field (0.1 ha)", "icon": "🥔",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Potato Field", "area_m2": 1000.0, "use_soi_area": false,
			"field_id": "fld_lib", "crop": "potato", "labour": "free",
			"fresh_held_kg": 0.0, "cost": 400.0,
		},
	},
	{
		"type": "plant", "label": "Sweet Potato Field (0.1 ha)", "icon": "🍠",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Sweet Potato Field", "area_m2": 1000.0, "use_soi_area": false,
			"field_id": "fld_lib", "crop": "sweet_potato", "labour": "free",
			"fresh_held_kg": 0.0, "cost": 400.0,
		},
	},
	{
		"type": "plant", "label": "Cassava Field (0.1 ha)", "icon": "🥔",
		"width": 160.0, "height": 130.0,
		"specs": {
			"name": "Cassava Field", "area_m2": 1000.0, "use_soi_area": false,
			"field_id": "fld_lib", "crop": "cassava", "labour": "free",
			"fresh_held_kg": 0.0, "cost": 400.0,
		},
	},
]

# ---------------------------------------------------------------------------
# Smart Circuit Monitors / AC distribution  (shelly4pm, spiderbox, breaker_panel)
#
# AC passthrough model (used by GraphAcLoad):
#   AC feed → ac_in → N switched circuit_* outlets.
#   When channel cN_on is false, loads wired to circuit_N are unreachable and
#   draw 0 W (they do not contribute to the AC bus balance).
# ---------------------------------------------------------------------------
const SHELLY4PM: Array = [
	{
		"type": "shelly4pm", "label": "Shelly Pro 4PM", "icon": "📊",
		"width": 164.0, "height": 130.0,
		"specs": {
			"name": "Shelly Pro 4PM",
			"passthrough": true,
			"channel_count": 4,
			"max_amps_per_circuit": 16.0,
			# Start ON in SIM so wired loads energize until the player toggles.
			"c0_name": "Circuit 0", "c0_power_w": 0.0, "c0_on": true,
			"c1_name": "Circuit 1", "c1_power_w": 0.0, "c1_on": true,
			"c2_name": "Circuit 2", "c2_power_w": 0.0, "c2_on": true,
			"c3_name": "Circuit 3", "c3_power_w": 0.0, "c3_on": true,
			# Live links: Live links → Presets → "Shelly Pro 4PM" finds your device.
		},
	},
]

## Network nodes (ScadaNet): loads with data ports. A controller board's
## readings are heard only while it has a live path to a server, once the
## graph has a server at all.
const NETWORK: Array = [
	{
		"type": "appliance", "label": "Home Assistant Server", "icon": "🖥",
		"width": 200.0, "height": 128.0,
		"specs": {"name": "Home Assistant Server", "net_role": "server", "signature_family": "steady", "avg_watts": 15.0,
			"rated_watts": 15.0, "max_watts": 25.0, "requested_state": "on", "cost": 120.0},
	},
	{
		"type": "appliance", "label": "Network Switch (5 port)", "icon": "🔀",
		"width": 200.0, "height": 128.0,
		"specs": {"name": "Network Switch", "net_role": "switch", "ports": 5, "signature_family": "steady", "avg_watts": 4.0,
			"rated_watts": 4.0, "max_watts": 6.0, "requested_state": "on", "cost": 20.0},
	},
	{
		"type": "appliance", "label": "Network Switch (8 port)", "icon": "🔀",
		"width": 200.0, "height": 128.0,
		"specs": {"name": "Network Switch 8", "net_role": "switch", "ports": 8, "signature_family": "steady", "avg_watts": 6.0,
			"rated_watts": 6.0, "max_watts": 9.0, "requested_state": "on", "cost": 35.0},
	},
	{
		"type": "appliance", "label": "Wi-Fi Access Point", "icon": "📶",
		"width": 200.0, "height": 128.0,
		"specs": {"name": "Wi-Fi Access Point", "net_role": "ap", "signature_family": "steady", "avg_watts": 8.0,
			"rated_watts": 8.0, "max_watts": 12.0, "requested_state": "on", "cost": 60.0},
	},
]

const SPIDERBOX: Array = [
	{
		"type": "spiderbox", "label": "Spiderbox 6-way", "icon": "🕷",
		"width": 180.0, "height": 140.0,
		"specs": {
			"name": "Spiderbox 6-way",
			"passthrough": true,
			"channel_count": 6,
			"max_amps_per_circuit": 20.0,
			"c0_name": "Outlet A", "c0_power_w": 0.0, "c0_on": true,
			"c1_name": "Outlet B", "c1_power_w": 0.0, "c1_on": true,
			"c2_name": "Outlet C", "c2_power_w": 0.0, "c2_on": true,
			"c3_name": "Outlet D", "c3_power_w": 0.0, "c3_on": true,
			"c4_name": "Outlet E", "c4_power_w": 0.0, "c4_on": true,
			"c5_name": "Outlet F", "c5_power_w": 0.0, "c5_on": true,
			"cost": 180.0,
		},
	},
]

const BREAKER_PANELS: Array = [
	{
		"type": "acbreaker", "label": "Breaker 15 A (in line)", "icon": "🔌",
		"width": 80.0, "height": 90.0,
		"specs": {"name": "Breaker 15 A", "rating_a": 15.0, "volts": 120.0, "closed": true, "tripped": false, "cost": 8.0},
	},
	{
		"type": "acbreaker", "label": "Breaker 20 A (in line)", "icon": "🔌",
		"width": 80.0, "height": 90.0,
		"specs": {"name": "Breaker 20 A", "rating_a": 20.0, "volts": 120.0, "closed": true, "tripped": false, "cost": 9.0},
	},
	{
		"type": "acbreaker", "label": "Fuse 10 A (in line)", "icon": "🔌",
		"width": 80.0, "height": 90.0,
		"specs": {"name": "Fuse 10 A", "rating_a": 10.0, "volts": 120.0, "closed": true, "tripped": false, "fuse": true, "cost": 2.0},
	},
	{
		"type": "breaker_panel", "label": "Breaker Panel 4-ckt", "icon": "🔌",
		"width": 170.0, "height": 150.0,
		"specs": {
			"name": "Breaker Panel",
			"passthrough": true,
			"channel_count": 4,
			"main_on": true,
			"main_amps": 100.0,
			"max_amps_per_circuit": 20.0,
			"c0_name": "Branch 1", "c0_power_w": 0.0, "c0_on": true,
			"c1_name": "Branch 2", "c1_power_w": 0.0, "c1_on": true,
			"c2_name": "Branch 3", "c2_power_w": 0.0, "c2_on": true,
			"c3_name": "Branch 4", "c3_power_w": 0.0, "c3_on": true,
			"cost": 320.0,
		},
	},
	{
		"type": "breaker_panel", "label": "Breaker Panel 8-ckt", "icon": "🔌",
		"width": 190.0, "height": 170.0,
		"specs": {
			"name": "Breaker Panel 8",
			"passthrough": true,
			"channel_count": 8,
			"main_on": true,
			"main_amps": 200.0,
			"max_amps_per_circuit": 20.0,
			"c0_name": "Branch 1", "c0_on": true, "c0_power_w": 0.0,
			"c1_name": "Branch 2", "c1_on": true, "c1_power_w": 0.0,
			"c2_name": "Branch 3", "c2_on": true, "c2_power_w": 0.0,
			"c3_name": "Branch 4", "c3_on": true, "c3_power_w": 0.0,
			"c4_name": "Branch 5", "c4_on": true, "c4_power_w": 0.0,
			"c5_name": "Branch 6", "c5_on": true, "c5_power_w": 0.0,
			"c6_name": "Branch 7", "c6_on": true, "c6_power_w": 0.0,
			"c7_name": "Branch 8", "c7_on": true, "c7_power_w": 0.0,
			"cost": 480.0,
		},
	},
]

# ---------------------------------------------------------------------------
# Wind Turbines  (type = "wind")
# Physics: power_kw_from_graph_specs in wind_turbine_source.gd
# (P = ½ρACpv³, Betz cap, log-law shear; see that file for references).
# All parameters below are editable per-item in the inspector.
# ---------------------------------------------------------------------------
const WIND_TURBINES: Array = [
	{
		"type": "wind", "label": "Small HAWT 1kW", "icon": "🌬",
		"width": 124.0, "height": 112.0,
		"specs": {
			"name": "Small HAWT 1kW", "kind": "hawt",
			"rated_w": 1000.0, "rotor_diameter_m": 2.1, "cp_peak": 0.42,
			"cut_in_ms": 3.0, "rated_ms": 11.0, "cut_out_ms": 20.0,
			"hub_height_m": 10.0, "anemometer_height_m": 10.0,
			"surface_roughness_m": 0.03, "site_altitude_m": 0.0,
			"site_mean_wind_ms": 6.0, "generator_efficiency": 0.90,
			"current_output_kw": 0.0, "cost": 1800.0,
		},
	},
	{
		"type": "wind", "label": "VAWT 400W", "icon": "🌪",
		"width": 124.0, "height": 112.0,
		"specs": {
			"name": "VAWT 400W", "kind": "vawt",
			"rated_w": 400.0, "rotor_diameter_m": 1.4, "cp_peak": 0.32,
			"cut_in_ms": 3.5, "rated_ms": 12.0, "cut_out_ms": 25.0,
			"hub_height_m": 6.0, "anemometer_height_m": 10.0,
			"surface_roughness_m": 0.03, "site_altitude_m": 0.0,
			"site_mean_wind_ms": 6.0, "generator_efficiency": 0.90,
			"current_output_kw": 0.0, "cost": 900.0,
		},
	},
	# 3D-linked VAWT: has a `model_id` so the library shows a "Place Model" button
	# that drops the GLB into the world (ghost placement) and binds this node to it.
	# Geometry matches the shipped VAWT.glb (rotor ≈ 2 m dia × 5 m tall on a 6.4 m
	# mast → ~9 m hub). Rotor swept area ≈ D·H drives a ~1.2 kW class output.
	{
		"type": "wind", "label": "VAWT 1.2kW (3D)", "icon": "🌀",
		"width": 124.0, "height": 112.0,
		"specs": {
			"name": "VAWT 1.2kW", "kind": "vawt",
			"rated_w": 1200.0, "rotor_diameter_m": 2.0, "cp_peak": 0.35,
			"cut_in_ms": 3.0, "rated_ms": 12.0, "cut_out_ms": 25.0,
			"hub_height_m": 9.0, "anemometer_height_m": 10.0,
			"surface_roughness_m": 0.03, "site_altitude_m": 0.0,
			"site_mean_wind_ms": 6.0, "generator_efficiency": 0.90,
			"current_output_kw": 0.0, "cost": 1500.0,
			# 3D link: placed via ModelCatalog + WindTurbineSpin animation.
			"model_id": "vawt", "turbine_node": "Component#2",
			"tip_speed_ratio": 2.6, "rotor_radius_m": 1.0,
		},
	},
	# A turbine from the wind turbine designer: its specs are written by
	# designed_wind_preset() / SystemGraphView.apply_wind_design — the solved
	# power curve (power_curve_w) the wind source reads directly, the rotor's
	# speed curve the 3D spin follows. These defaults are the default design's
	# summary so a bare drop from the library still makes sense.
	{
		"type": "wind", "label": "Wind turbine (designed)", "icon": "🌀",
		"width": 124.0, "height": 112.0,
		"specs": {
			"name": "Designed turbine", "kind": "vawt",
			"rated_w": 40.0, "rotor_diameter_m": 0.6, "cp_peak": 0.29,
			"cut_in_ms": 4.5, "rated_ms": 10.0, "cut_out_ms": 10.0,
			"hub_height_m": 3.0, "anemometer_height_m": 10.0,
			"surface_roughness_m": 0.03, "site_altitude_m": 0.0,
			"site_mean_wind_ms": 4.5, "generator_efficiency": 0.7,
			"current_output_kw": 0.0, "cost": 130.0,
			"daily_note": "Designed in the wind turbine designer: press Design wind turbine… in the inspector to change the rotor, gearing and generator. DC +/- → a controller or battery.",
			"windlab_spec": {},
			"model_id": "windlab_turbine",
		},
	},
	# 3D-linked small HAWT: manufacturer specs for a Primus-style "Air 30"
	# class turbine (500 W nominal). Swept area 1.07 m² ≈ π·(1.17/2)² checks
	# out against the datasheet's rotor diameter (1.17 m); rated_ms sits at
	# the middle of the datasheet's "optimal wind speed range" (11-15 m/s);
	# cut_out_ms is the top of its "operating wind speed range" (22 m/s);
	# cut_in_ms is the datasheet cut-in (3.58 m/s / 8 mph). cp_peak=0.40 (a
	# realistic small-HAWT value) makes the ½ρACp·v³ cubic ramp land on
	# ~500 W right around rated speed — see WindTurbineSource's docs for the
	# shared Cp-shape physics. hub_height_m = 10 m per the task's assumed
	# mounting height. The GLB has two independently-driven sub-nodes:
	# "turbine vane assembly" yaws horizontally to face the wind direction,
	# and its child "Nosecone and Blades" spins about the horizontal rotor
	# axis at a rate set by wind speed (see gameplay/hawt_tracker.gd).
	{
		"type": "wind", "label": "Small HAWT 500W (3D)", "icon": "🌬",
		"width": 124.0, "height": 112.0,
		"specs": {
			"name": "Small HAWT 500W", "kind": "hawt",
			"rated_w": 500.0, "rotor_diameter_m": 1.17, "cp_peak": 0.40,
			"cut_in_ms": 3.58, "rated_ms": 13.0, "cut_out_ms": 22.0,
			"hub_height_m": 10.0, "anemometer_height_m": 10.0,
			"surface_roughness_m": 0.03, "site_altitude_m": 0.0,
			"site_mean_wind_ms": 6.0, "generator_efficiency": 0.90,
			"current_output_kw": 0.0, "cost": 800.0,
			# 3D link: placed via ModelCatalog + HawtTracker (yaw + blade spin).
			"model_id": "small_hawt", "tip_speed_ratio": 4.0, "rotor_radius_m": 0.585,
		},
	},
]

# ---------------------------------------------------------------------------
# Hydro Turbines  (type = "hydro")
# Physics: power_kw_from_graph_specs in hydro_source.gd
# (P = ρgQh_netη with Darcy-Weisbach penstock losses; see references there).
# Flow in L/s and pipe sizes in mm for inspector friendliness.
# ---------------------------------------------------------------------------
const HYDRO_TURBINES: Array = [
	# Siphon micro-hydro: processor so water in/out + dc_electricity ports appear.
	# Primes at siphon_start_m; breaks below siphon_break_m. Tune in Siphon Lab.
	{
		"type": "processor", "label": "Siphon Hydroturbine", "icon": "🌀",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Siphon Hydroturbine", "role": "siphon_hydro",
			"kind": "siphon_hydro", "turbine_kind": "siphon", "cost": 450.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"intake_diameter_mm": 203.0,
			"outlet_diameter_mm": 203.0,
			# The siphon's own geometry (SiphonTurbinePhysics): the dip tube
			# hangs this far below the turbine (its mouth = the break level);
			# the pond primes it by rising to the crest. The bind seeds the
			# length from the pond's depth when a pond is near.
			"dip_tube_length_m": 1.0,
			"siphon_prime_mode": "overflow",
			# Levels unset until placed / Siphon Lab (seed from pond + module elev).
			"barrel_length_m": 20.0,
			"manning_n": 0.012,
			# 0 = uncapped DC (η·PE). Set a nameplate in the inspector to clamp.
			"max_power_w": 0.0,
			"hydraulic_efficiency": 0.6,
			"generator_efficiency": 0.7,
			"siphon_primed": false,
			"live_q_lps": 0.0,
			"live_head_m": 0.0,
			"live_pe_w": 0.0,
			"live_rpm": 0.0,
			"current_output_kw": 0.0,
			"daily_note": "Open Hydro Lab to set module height + start/break. Bind pond → water in; Ensure ∞ outlet adds downhill culvert_pipe sink. DC +/- → 48V battery.",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
			"model_id": "hydroturbine",
		},
	},
	# Pond turbine: same pond→turbine→culvert reach as the siphon, but a
	# pressurized penstock feeds a Pelton runner (higher head → higher power).
	# Drains a bound pond through HydroReach's penstock conveyance; tune in the
	# Hydro Lab (turbine-kind selector + Penstock section).
	{
		"type": "processor", "label": "Pelton Pond Turbine 500W", "icon": "💧",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Pelton Pond Turbine", "role": "siphon_hydro",
			"kind": "siphon_hydro", "turbine_kind": "pelton", "cost": 1200.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"intake_diameter_mm": 90.0,
			"outlet_diameter_mm": 90.0,
			"penstock_length_m": 60.0, "penstock_diameter_mm": 63.0,
			"pipe_roughness_mm": 0.0015, "design_flow_lps": 5.0,
			"turbine_efficiency": 0.0, "generator_efficiency": 0.85,
			"max_power_w": 500.0,
			"siphon_primed": false, "live_q_lps": 0.0, "live_head_m": 0.0,
			"live_pe_w": 0.0, "live_rpm": 0.0, "current_output_kw": 0.0,
			"daily_note": "Open Hydro Lab to set the penstock + design flow. Bind pond → water in; the culvert outlet is the turbine tailrace. DC +/- → 48V battery.",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
			"model_id": "hydroturbine",
		},
	},
	# PowerSpout PLT-class pico Pelton: nozzle-governed (flow = jet velocity ×
	# nozzle area at the PeltonPhysics operating point — no design-flow knob),
	# published 3–130 m head range, 1.6 kW max continuous. Penstock defaults
	# model 100 m of 1.5″ SDR-9 poly (37.5 mm ID); routing a real poly_penstock
	# conduit overrides length/Ø/outlet invert with the measured run.
	{
		"type": "processor", "label": "PowerSpout PLT 1.6kW", "icon": "💦",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "PowerSpout PLT", "role": "siphon_hydro",
			"kind": "siphon_hydro", "turbine_kind": "powerspout_pelton",
			"cost": 1900.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"gross_head_m": 20.0,
			"penstock_length_m": 100.0, "penstock_diameter_mm": 37.5,
			"pipe_roughness_mm": 0.0015,
			"intake_diameter_mm": 48.0, "outlet_diameter_mm": 48.0,
			"nozzle_count": 1, "nozzle_diameter_mm": 10.0,
			"design_flow_lps": 0.0,
			"turbine_efficiency": 0.0, "generator_efficiency": 0.85,
			"max_power_w": 1600.0,
			"siphon_primed": false, "live_q_lps": 0.0, "live_head_m": 0.0,
			"live_pe_w": 0.0, "live_rpm": 0.0, "current_output_kw": 0.0,
			"daily_note": "Route a Poly Penstock to an uphill pond (measured run + drop drive output), or set Gross head for an estimate. Nozzle Ø tunes flow. DC +/- → 48V battery.",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
			"model_id": "powerspout_plt",
		},
	},
	# AliExpress-class micro Pelton (turbine_kind "micro_pelton"): the same
	# nozzle-governed physics as the PowerSpout on a smaller vertical-shaft
	# runner (PCD 0.168 m, 8 mm nozzle, ~500 W ceiling). Wears ali_pelton.glb.
	{
		"type": "processor", "label": "Micro Pelton 500W", "icon": "💦",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Micro Pelton", "role": "siphon_hydro",
			"kind": "siphon_hydro", "turbine_kind": "micro_pelton",
			"cost": 350.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"gross_head_m": 15.0,
			"penstock_length_m": 60.0, "penstock_diameter_mm": 37.5,
			"pipe_roughness_mm": 0.0015,
			"intake_diameter_mm": 48.0, "outlet_diameter_mm": 48.0,
			"nozzle_count": 1, "nozzle_diameter_mm": 8.0,
			"design_flow_lps": 0.0,
			"turbine_efficiency": 0.0, "generator_efficiency": 0.80,
			"max_power_w": 500.0,
			"siphon_primed": false, "live_q_lps": 0.0, "live_head_m": 0.0,
			"live_pe_w": 0.0, "live_rpm": 0.0, "current_output_kw": 0.0,
			"daily_note": "Vertical-shaft 8\u2033 Pelton with a stepper generator. Route a Poly Penstock uphill or tap a stream; the Turbine close-up's jet view shows where the jet lands on the cups. DC +/- → battery.",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
			"model_id": "ali_pelton",
		},
	},
	# A Pelton wheel designed in the wheel designer (turbine_kind
	# "designed_pelton"): the shipped cup round a wheel the player sizes, with
	# its own bearings, drive and generator. The specs here are the classic
	# 350 mm wheel's; designed_pelton_preset() stamps a real design onto them,
	# and the Hydro Lab's "Design Pelton wheel…" edits it in place.
	{
		"type": "processor", "label": "Pelton (designed wheel)", "icon": "💦",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Pelton wheel", "role": "siphon_hydro",
			"kind": "siphon_hydro", "turbine_kind": "designed_pelton",
			"cost": 650.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"gross_head_m": 15.0,
			"penstock_length_m": 80.0, "penstock_diameter_mm": 63.0,
			"pipe_roughness_mm": 0.0015,
			"intake_diameter_mm": 63.0, "outlet_diameter_mm": 110.0,
			"nozzle_count": 1, "nozzle_diameter_mm": 22.0,
			"design_flow_lps": 0.0, "runner_pcd_m": 0.280,
			"turbine_efficiency": 0.78, "generator_efficiency": 0.70,
			"max_power_w": 400.0,
			"siphon_primed": false, "live_q_lps": 0.0, "live_head_m": 0.0,
			"live_pe_w": 0.0, "live_rpm": 0.0, "current_output_kw": 0.0,
			"daily_note": "A Pelton you size yourself: open the Hydro Lab and press Design Pelton wheel… to change the cups, wheel, hub, housing, drive and generator. Route a Poly Penstock uphill or tap a stream; DC +/- → battery.",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
			"pelton_spec": {},
			"model_id": "peltonlab_turbine",
		},
	},
	# Estimator-style turbines, unified onto the same processor node (Phase B of
	# the Hydro Lab overhaul). With no pond bound they run SPEC-DRIVEN — output
	# from gross_head_m / design_flow_lps via HydroSource.power_kw_from_graph_specs
	# (the old type=="hydro" estimator, now computed in the flow engine's ambient
	# tick) — and binding a pond upgrades them to the full HydroReach simulation.
	{
		"type": "processor", "label": "Pelton 500W", "icon": "💧",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Pelton 500W", "role": "siphon_hydro",
			"kind": "siphon_hydro", "turbine_kind": "pelton", "cost": 1200.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"gross_head_m": 25.0, "design_flow_lps": 3.0,
			"penstock_length_m": 60.0, "penstock_diameter_mm": 63.0,
			"pipe_roughness_mm": 0.0015,
			"intake_diameter_mm": 63.0, "outlet_diameter_mm": 63.0,
			"turbine_efficiency": 0.0, "generator_efficiency": 0.85,
			"max_power_w": 500.0,
			"siphon_primed": false, "live_q_lps": 0.0, "live_head_m": 0.0,
			"live_pe_w": 0.0, "live_rpm": 0.0, "current_output_kw": 0.0,
			"daily_note": "Runs from Gross head + Design flow until a pond is bound. Open Hydro Lab to route the penstock. DC +/- → 48V battery.",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
			"model_id": "hydroturbine",
		},
	},
	{
		"type": "processor", "label": "Turgo 1kW", "icon": "💧",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Turgo 1kW", "role": "siphon_hydro",
			"kind": "siphon_hydro", "turbine_kind": "turgo", "cost": 2200.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"gross_head_m": 15.0, "design_flow_lps": 10.0,
			"penstock_length_m": 40.0, "penstock_diameter_mm": 90.0,
			"pipe_roughness_mm": 0.0015,
			"intake_diameter_mm": 90.0, "outlet_diameter_mm": 90.0,
			"turbine_efficiency": 0.0, "generator_efficiency": 0.85,
			"max_power_w": 1000.0,
			"siphon_primed": false, "live_q_lps": 0.0, "live_head_m": 0.0,
			"live_pe_w": 0.0, "live_rpm": 0.0, "current_output_kw": 0.0,
			"daily_note": "Runs from Gross head + Design flow until a pond is bound. Open Hydro Lab to route the penstock. DC +/- → 48V battery.",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
			"model_id": "hydroturbine",
		},
	},
	{
		"type": "processor", "label": "Run-of-River 300W", "icon": "🌊",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Run-of-River 300W", "role": "siphon_hydro",
			"kind": "siphon_hydro", "turbine_kind": "run_of_river", "cost": 800.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"gross_head_m": 3.0, "design_flow_lps": 20.0,
			"penstock_length_m": 10.0, "penstock_diameter_mm": 160.0,
			"pipe_roughness_mm": 0.0015,
			"intake_diameter_mm": 160.0, "outlet_diameter_mm": 160.0,
			"turbine_efficiency": 0.0, "generator_efficiency": 0.85,
			"max_power_w": 300.0,
			"siphon_primed": false, "live_q_lps": 0.0, "live_head_m": 0.0,
			"live_pe_w": 0.0, "live_rpm": 0.0, "current_output_kw": 0.0,
			"daily_note": "Streams at Design flow (no pond drawdown). Set Gross head; DC +/- → 48V battery.",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
			"model_id": "hydroturbine",
		},
	},
]

# ---------------------------------------------------------------------------
# Solar Concentrators (type = "processor", specs.role = "csp_concentrator")
# Physics: power_system/sources/csp_trough_source.gd (single-axis N-S
# horizontal tracking, Duffie & Beckman end losses, water→steam boil-off).
# `model_id` gives the library a "Place Model" button (see library_panel.gd)
# that drops the linked GLB and binds this node to it — same VAWT pattern.
# ---------------------------------------------------------------------------
const CSP_CONCENTRATORS: Array = [
	# Designed in the solar concentrator designer (core/csplab/): any lens or
	# mirror type, traced ray by ray. Its own tick (_tick_graph_csplab) turns
	# the site's DIRECT beam into heat through the design's efficiency at the
	# sun's angle and boils feedwater into steam like the trough.
	{
		"type": "processor", "label": "Solar concentrator (designed)", "icon": "☀",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Designed concentrator", "role": "csplab", "kind": "csplab", "cost": 0.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"csplab_spec": {}, "aperture_m2": 0.0, "concentration_x": 0.0,
			"rated_thermal_kw": 0.0, "optical_efficiency": 0.0, "op_temp_c": 250.0,
			"dni_wm2": 0.0, "thermal_output_kw": 0.0, "steam_kg_h": 0.0,
			"daily_note": "Water in -> steam out, from the direct beam only (DNI): open Design concentrator… on its prop to change the optic, receiver or structure.",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h"}],
			"outputs": [{"kind": "steam", "rate": 0.0, "unit": "kg/h"}],
			"model_id": "csplab_concentrator",
		},
	},
	{
		"type": "processor", "label": "Parabolic Trough CSP", "icon": "🛰",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Parabolic Trough CSP", "role": "csp_concentrator",
			"kind": "csp_trough", "cost": 4500.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"aperture_width_m": 5.0, "module_length_m": 12.0,
			"focal_length_m": 1.7, "optical_efficiency": 0.75,
			"thermal_efficiency": 0.85, "feedwater_temp_c": 20.0,
			"max_tracking_angle_deg": 110.0,
			"tracking_angle_deg": 0.0, "dni_wm2": 0.0, "cos_incidence": 0.0,
			"end_loss_frac": 0.0, "thermal_output_kw": 0.0, "steam_kg_h": 0.0,
			"daily_note": "Water in -> steam out; thermal output scales with live DNI x tracking cosine x aperture area, minus end losses.",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h"}],
			"outputs": [{"kind": "steam", "rate": 0.0, "unit": "kg/h"}],
			# 3D link: placed via ModelCatalog + CspTroughTracker (auto south
			# alignment + live sun tracking; see gameplay/csp_trough_tracker.gd).
			"model_id": "csp_trough",
			"csp_base_node": "Component#452", "csp_concentrator_node": "Component#453",
		},
	},
	{
		"type": "processor", "label": "Dual-Axis Heliostat", "icon": "🔆",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Dual-Axis Heliostat", "role": "heliostat",
			"kind": "heliostat", "cost": 6800.0,
			"energy_source": "", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			# Optics + receiver. mirror_area_m2 is the manufacturer dish area;
			# focal_box_size_m is the receiver "concentrator box" edge (≈0.5 m in
			# the model) → aperture = size², concentration = mirror_area/aperture.
			"mirror_area_m2": 19.36, "focal_box_size_m": 0.5,
			"optical_efficiency": 0.80, "receiver_absorptivity": 0.95,
			"receiver_emissivity": 0.90, "conv_coeff_w_m2k": 10.0,
			"operating_temp_c": 250.0, "thermal_efficiency": 0.85,
			"feedwater_temp_c": 20.0,
			# Live telemetry (recomputed by SystemGraphView._tick_graph_heliostat).
			"cos_incidence": 0.0, "dni_wm2": 0.0, "incident_kw": 0.0,
			"absorbed_kw": 0.0, "concentration_ratio": 0.0, "focal_flux_kw_m2": 0.0,
			"focal_temp_c": 0.0, "thermal_output_kw": 0.0, "steam_kg_h": 0.0,
			"daily_note": "Two-axis dish tracks the sun perfectly; the whole mirror area concentrates onto the focal box, reaching solar-furnace focal temperatures. Water in -> steam out.",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h"}],
			"outputs": [{"kind": "steam", "rate": 0.0, "unit": "kg/h"}],
			# 3D link: placed via ModelCatalog + HeliostatTracker (perfect
			# dual-axis sun tracking + focal glow; see gameplay/heliostat_tracker.gd).
			"model_id": "heliostat",
			"helio_base_node": "fixed base",
			"helio_azimuth_node": "horizontal rotating assembly",
			"helio_altitude_node": "Vertical Rotating Assembly",
			"helio_mirror_node": "Mirror array",
			"helio_focal_node": "solar collector area",
		},
	},
]

# ---------------------------------------------------------------------------
# Tools (type = "processor", specs.role = "cartesian_machine")
# Cartesian CNC machines (CNC router/mill, flake FDM 3D printer). One generalized
# X/Y/Z kinematics engine animates each placed model (gameplay/cnc_machine_
# runtime.gd) via a user-taggable CartesianMachineProfile; the player uploads a
# real G-code/STL job and the machine simulates it (energy + material + print
# time in simulated time), then credits fabricated parts to the inventory for the
# crafting mechanic. `model_id` gives the library a "Place Model" button (same
# pattern as the CSP/heliostat). Physics/accounting: cartesian_machine_source.gd;
# job scheduling: SystemGraphView._tick_graph_tools.
# ---------------------------------------------------------------------------
const TOOLS: Array = [
	{
		"type": "processor", "label": "PP Shredder", "icon": "✂",
		"width": 140.0, "height": 130.0,
		"specs": {
			"name": "PP Shredder", "watts": 600.0, "cost": 450.0, "signature_family": "inductive_start",
			"unit_ops": ["shredding"],
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"kind": "pp_shredder",
			"requested_state": "on",
			"daily_note": "Precious Plastic shredder: plastic waste 5 kg/h + 600 W AC → plastic flake 5 kg/h. Place Model to drop the 3D machine.",
			"inputs": [{"kind": "plastic_waste", "rate": 5.0, "unit": "kg/h"}],
			"outputs": [{"kind": "plastic_flake", "rate": 5.0, "unit": "kg/h"}],
			"model_id": "pp_shredder",
		},
	},
	{
		# Continuous flake → cut beams. Length grows while RUNNING; each cut
		# credits a part to PartInventory (see _tick_graph_pp_extruder +
		# PpBeamExtruderRuntime for the 3D grow/cut animation).
		"type": "processor", "label": "PP Beam Extruder", "icon": "▬",
		"width": 160.0, "height": 140.0,
		"specs": {
			"name": "PP Beam Extruder",
			"role": "pp_beam_extruder",
			"kind": "pp_beam_extruder",
			"watts": 1200.0, "cost": 2800.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"requested_state": "on",
			"flake_kg_h": 5.0,
			"kg_per_m": 1.17,
			# Default cut long enough for either 2V strut (CNC finishes the profile).
			"cut_length_m": 1.48,
			"extruded_length_m": 0.0,
			"extrude_last_abs_hours": -1.0,
			"beams_cut_total": 0,
			"beam_mesh_name": "Recycled Plastic Beam",
			"job_part_id": "pp_beam",
			"job_part_label": "Recycled Plastic Beam",
			"job_part_count": 1,
			"daily_note": "Precious Plastic extruder: flake → beam feedstock. Cut ~1.48 m (or longer); mill finished A/B dome struts on the CNC router (Cut Dome Strut presets).",
			"inputs": [{"kind": "plastic_flake", "rate": 5.0, "unit": "kg/h"}],
			"outputs": [],
			"model_id": "pp_beam_extruder",
		},
	},
	{
		# Batch flake → 1 m² recycled sheet. Thickness sets mass (ρ_PP) + melt/cool
		# cycle; Z-axis compresses during melt; sheet mesh reveals on complete
		# and credits PartInventory (see _tick_graph_pp_sheet_press).
		"type": "processor", "label": "PP Sheet Press", "icon": "▭",
		"width": 160.0, "height": 150.0,
		"specs": {
			"name": "PP Sheet Press",
			"role": "pp_sheet_press",
			"kind": "pp_sheet_press",
			"watts": 5000.0, "peak_watts": 5000.0, "cost": 4200.0,
			"energy_source": "ac",
			"efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"requested_state": "on",
			"sheet_thickness_mm": 8.0,
			"sheet_area_m2": 1.0,
			"auto_cycle": true,
			"job_active": false, "job_completed": false,
			"job_start_abs_hours": 0.0, "job_duration_hr": 0.0,
			"job_melt_hr": 0.0, "job_cool_hr": 0.0,
			"job_material_qty": 0.0, "job_avg_kwh_per_h": 4.0,
			"job_energy_kwh": 0.0, "job_progress": 0.0,
			"job_phase": "idle",
			"job_part_id": "pp_sheet_8mm",
			"job_part_label": "Recycled Plastic Sheet (1 m² × 8 mm)",
			"job_part_count": 1,
			"sheets_pressed_total": 0,
			"z_stroke_m": 0.12,
			"daily_note": "Precious Plastic sheet press: flake → 1 m² sheet. 8 mm ≈ 7.2 kg / ~55 min; 15 mm ≈ 13.5 kg / ~1.75 h. Heaters 3–5 kWh/h (peak warm-up, then cycle). Place Model for Z-axis + sheet reveal.",
			"inputs": [{"kind": "plastic_flake", "rate": 0.0, "unit": "kg/h"}],
			"outputs": [],
			"model_id": "pp_sheet_press",
		},
	},
	{
		"type": "processor", "label": "Trash Printer (flake FDM)", "icon": "🖨",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Trash Printer", "role": "cartesian_machine",
			"kind": "cartesian_machine", "machine_role": "fdm_printer",
			"machine_kind": "trash", "print_persist": false,
			"bed_lowering": true,
			"cost": 3200.0,
			"energy_source": "ac", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"watts": 900.0, "speed_factor": 1.0,
			# Motion limits for the planner: NEMA 23 belt axes carrying a 4.5 kg
			# flake extruder (PrintJob.LIMIT_DEFAULTS has the same numbers).
			"max_feed_mm_s": 60.0, "accel_mm_s2": 400.0, "junction_mm_s": 6.0,
			# 6 mm flake nozzle; practical layer band 0.3–1.5 mm (default 0.8).
			"filament_diameter_mm": 6.0, "line_width_mm": 6.0,
			"layer_height_mm": 0.8, "print_speed_mm_s": 40.0,
			"print_mode": "solid", "flake_density_g_cm3": 0.95,
			"work_x_mm": 600.0, "work_y_mm": 600.0, "work_z_mm": 600.0,
			# Plastic "wet/dry" colors for the STL reveal sim.
			"wet_color": [0.85, 0.55, 0.20], "dry_color": [0.35, 0.55, 0.65],
			"job_active": false, "job_completed": false, "job_name": "",
			"job_id": "", "job_start_abs_hours": 0.0, "job_duration_hr": 0.0,
			"job_material_kind": "plastic_flake", "job_material_qty": 0.0,
			"job_energy_kwh": 0.0, "job_progress": 0.0,
			"job_part_id": "", "job_part_label": "", "job_part_count": 1,
			"print_mesh_path": "", "print_offset_x": 0.0, "print_offset_z": 0.0,
			"print_scale": 1.0,
			"daily_note": "Flake FDM (6 mm nozzle, 0.3–1.5 mm layers, lowering Z-bed). Aim + Interact opens Print Setup — pick a dome hub/strut or Load STL, preview on the bed, Start print. Finished parts credit inventory (no G-code export).",
			"inputs": [{"kind": "plastic_flake", "rate": 0.0, "unit": "kg/h"}],
			"outputs": [{"kind": "finished_part", "rate": 0.0, "unit": "units/h"}],
			"model_id": "trash_printer",
		},
	},
	{
		"type": "processor", "label": "Mud Printer (gantry FDM)", "icon": "🏗",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Mud Printer", "role": "cartesian_machine",
			"kind": "cartesian_machine", "machine_role": "fdm_printer",
			"machine_kind": "mud", "print_persist": true,
			"bed_lowering": false,
			"cost": 9000.0,
			"energy_source": "ac", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"watts": 2400.0, "speed_factor": 1.0,
			# Motion limits for the planner: the real GRBL settings (7200 mm/min)
			# and a heavy gantry's acceleration.
			"max_feed_mm_s": 120.0, "accel_mm_s2": 150.0, "junction_mm_s": 4.0,
			# 3" (76.2 mm) nozzle; mud/clay/concrete bulk density ~1.8 g/cm3.
			"line_width_mm": 76.2, "layer_height_mm": 50.0, "print_speed_mm_s": 120.0,
			"filament_diameter_mm": 76.2, "flake_density_g_cm3": 1.8,
			# ~10' cube print volume inside a 12'×12' gantry.
			"work_x_mm": 3048.0, "work_y_mm": 3048.0, "work_z_mm": 3048.0,
			# Wet/dry colors (RGB 0..1) the reveal shader lerps between; the player
			# can override per print in the in-world Print modal.
			"wet_color": [0.36, 0.26, 0.17], "dry_color": [0.68, 0.56, 0.42],
			# Live job state (owned by _tick_graph_tools; scrub-safe via clock).
			"job_active": false, "job_completed": false, "job_name": "",
			"job_id": "", "job_start_abs_hours": 0.0, "job_duration_hr": 0.0,
			"job_material_kind": "mud", "job_material_qty": 0.0,
			"job_energy_kwh": 0.0, "job_progress": 0.0,
			"job_part_id": "", "job_part_label": "", "job_part_count": 1,
			# Print-object placement/scale (set by the in-world Print modal).
			"print_mesh_path": "", "print_offset_x": 0.0, "print_offset_z": 0.0,
			"print_scale": 1.0,
			"daily_note": "Large-format gantry printer for mud/clay/concrete. Aim + Interact to load an STL, or Design building… for rooms/open walls/bezier (camber, sine/gyroid fill, doorways). Export GRBL… = volumetric-E .gcode; Place in world skips the printer. Prints rise layer-by-layer, then dry in place.",
			"inputs": [{"kind": "mud", "rate": 0.0, "unit": "L/h"}],
			"outputs": [],
			"model_id": "mud_printer",
		},
	},
	{
		"type": "processor", "label": "CNC Router (4x5 Gantry)", "icon": "🛠",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "CNC Router", "role": "cartesian_machine",
			"kind": "cartesian_machine", "machine_role": "cnc_router",
			"cost": 5400.0,
			"energy_source": "ac", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"watts": 1800.0, "speed_factor": 1.0,
			"max_feed_mm_s": 80.0, "accel_mm_s2": 600.0, "junction_mm_s": 5.0,
			"work_x_mm": 1220.0, "work_y_mm": 1524.0, "work_z_mm": 150.0,
			"job_active": false, "job_completed": false, "job_name": "",
			"job_id": "", "job_start_abs_hours": 0.0, "job_duration_hr": 0.0,
			"job_material_kind": "", "job_material_qty": 0.0,
			"job_energy_kwh": 0.0, "job_progress": 0.0,
			"job_part_id": "", "job_part_label": "", "job_part_count": 1,
			"daily_note": "Subtractive router — mills stock into parts. Built-in presets cut recycled-plastic beams into dome A/B struts (rounded ends + bolt holes). Or load your own G-code/STL.",
			"inputs": [],
			"outputs": [{"kind": "finished_part", "rate": 0.0, "unit": "units/h"}],
			"model_id": "cnc_router",
		},
	},
	# A CNC gantry from the gantry lab (Library → Structures → CNC gantry
	# designer…): the default 220 mm bed-slinger with a 0.4 mm hotend. The
	# design rides specs.gantry_spec; placing it builds the designed machine
	# and binds it here. GantryLabDesign.graph_preset makes the real one.
	{
		"type": "processor", "label": "CNC Gantry (designed)", "icon": "🖨",
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "CNC Gantry", "role": "cartesian_machine",
			"kind": "gantry_machine", "machine_role": "fdm_printer",
			"machine_kind": "gantry", "print_persist": false, "bed_lowering": false,
			"cost": 450.0, "energy_source": "ac", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
			"watts": 380.0, "speed_factor": 1.0,
			"filament_diameter_mm": 1.75, "line_width_mm": 0.4,
			"layer_height_mm": 0.2, "print_speed_mm_s": 100.0,
			"nozzle_diameter_mm": 0.4, "print_mode": "solid", "flake_density_g_cm3": 1.24,
			"work_x_mm": 220.0, "work_y_mm": 220.0, "work_z_mm": 250.0,
			"wet_color": [0.85, 0.55, 0.20], "dry_color": [0.35, 0.55, 0.65],
			"job_active": false, "job_completed": false, "job_name": "",
			"job_id": "", "job_start_abs_hours": 0.0, "job_duration_hr": 0.0,
			"job_material_kind": "filament", "job_material_qty": 0.0,
			"job_energy_kwh": 0.0, "job_progress": 0.0,
			"job_part_id": "", "job_part_label": "", "job_part_count": 1,
			"print_mesh_path": "", "print_offset_x": 0.0, "print_offset_z": 0.0,
			"print_scale": 1.0,
			"daily_note": "A gantry from the designer. Click the placed machine to redesign it, simulate G-code and send a job; or load G-code here.",
			"inputs": [{"kind": "filament", "rate": 0.0, "unit": "kg/h"}],
			"outputs": [{"kind": "finished_part", "rate": 0.0, "unit": "units/h"}],
			"model_id": "gantry_machine",
			"gantry_spec": {},
		},
	},
]

# ---------------------------------------------------------------------------
# Super-nodes (subgraph templates) — spawn a pre-wired nested compound.
# A preset with a `subgraph` block instantiates a generic compound + child scope
# with fresh ids (see SystemGraphView._spawn_subgraph_preset). Item positions are
# child-scope offsets (dx/dy); exposed_ports use local_ids resolved on spawn.
# ---------------------------------------------------------------------------
const COMPOUNDS: Array = [
	{
		"type": "compound", "label": "Hybrid Inverter", "icon": "🔌",
		"width": 200.0, "height": 132.0,
		"specs": {"name": "Hybrid Inverter", "compound_kind": "",
			"summary": "MPPT charge controller + inverter"},
		"subgraph": {
			"items": [
				{"local_id": "cc", "type": "controller", "dx": -70.0, "dy": -110.0,
					"specs": {"name": "MPPT Charge Controller", "max_voc": 150.0,
						"max_charge_amps": 60.0, "system_voltage": 48.0, "cost": 350.0}},
				{"local_id": "inv", "type": "controller", "dx": -70.0, "dy": 90.0,
					"specs": {"name": "Inverter", "max_load_amps": 50.0,
						"system_voltage": 48.0, "cost": 550.0}},
			],
			"connections": [
				{"source": "cc", "source_handle": "batteryPositive",
					"target": "inv", "target_handle": "batteryPositive", "polarity": "positive"},
				{"source": "cc", "source_handle": "batteryNegative",
					"target": "inv", "target_handle": "batteryNegative", "polarity": "negative"},
			],
			"exposed_ports": [
				{"handle_id": "pv_pos", "child": "cc", "child_handle": "pvPositive",
					"direction": "in", "polarity": "positive", "label": "PV +"},
				{"handle_id": "pv_neg", "child": "cc", "child_handle": "pvNegative",
					"direction": "in", "polarity": "negative", "label": "PV −"},
				{"handle_id": "batt_pos", "child": "cc", "child_handle": "batteryPositive",
					"direction": "in", "polarity": "positive", "label": "Batt +"},
				{"handle_id": "batt_neg", "child": "cc", "child_handle": "batteryNegative",
					"direction": "in", "polarity": "negative", "label": "Batt −"},
				{"handle_id": "ac_out", "child": "inv", "child_handle": "acOutput",
					"direction": "out", "polarity": "ac", "label": "AC out"},
			],
		},
	},
	{
		"type": "compound", "label": "All-in-one Solar Generator", "icon": "🔋",
		"width": 210.0, "height": 138.0,
		"specs": {"name": "Solar Generator", "compound_kind": "",
			"summary": "Controller + battery + inverter"},
		"subgraph": {
			"items": [
				{"local_id": "cc", "type": "controller", "dx": -70.0, "dy": -160.0,
					"specs": {"name": "Charge Controller", "max_voc": 150.0,
						"max_charge_amps": 60.0, "system_voltage": 48.0, "cost": 300.0}},
				{"local_id": "inv", "type": "controller", "dx": -70.0, "dy": 60.0,
					"specs": {"name": "Inverter", "max_load_amps": 50.0,
						"system_voltage": 48.0, "cost": 550.0}},
				{"local_id": "bat", "type": "battery", "dx": 160.0, "dy": -50.0,
					"specs": {"name": "48V 100Ah LiFePO4", "voltage": 48.0, "ah": 100.0,
						"kwh": 4.8, "soc": 0.8, "cost": 1400.0}},
			],
			"connections": [
				{"source": "cc", "source_handle": "batteryPositive",
					"target": "bat", "target_handle": "positive", "polarity": "positive"},
				{"source": "cc", "source_handle": "batteryNegative",
					"target": "bat", "target_handle": "negative", "polarity": "negative"},
				{"source": "bat", "source_handle": "positive",
					"target": "inv", "target_handle": "batteryPositive", "polarity": "positive"},
				{"source": "bat", "source_handle": "negative",
					"target": "inv", "target_handle": "batteryNegative", "polarity": "negative"},
			],
			"exposed_ports": [
				{"handle_id": "pv_pos", "child": "cc", "child_handle": "pvPositive",
					"direction": "in", "polarity": "positive", "label": "PV +"},
				{"handle_id": "pv_neg", "child": "cc", "child_handle": "pvNegative",
					"direction": "in", "polarity": "negative", "label": "PV −"},
				{"handle_id": "ac_out", "child": "inv", "child_handle": "acOutput",
					"direction": "out", "polarity": "ac", "label": "AC out"},
			],
		},
	},
	{
		# F-053 phase 3b ("Cabin air contract", plans/BIOSPHERE_CLOSURE_PLAN.md):
		# the air of a sealed room. Drag habitats and beds INTO it; they then
		# breathe into its three stores instead of the sky. The numbers are
		# CabinAir's for the default seal (1000 m3, 20 C): store_caps and
		# initial_kg (outside air, RH 0.5), pinned by graph_components_selftest.
		# Levels are fractions of capacity: O2 at 20.946 % of a 30 % store,
		# CO2 at 420 ppm of a 5 % store, vapour at half saturation.
		"type": "compound", "label": "Sealed Atmosphere", "icon": "🫧",
		"width": 220.0, "height": 150.0,
		"specs": {"name": "Sealed Atmosphere", "compound_kind": "",
			"summary": "A sealed room's air: oxygen, CO2 and humidity stores",
			"sealed_atmosphere": {"sealed": true, "volume_m3": 1000.0, "leak_frac_per_year": 0.10,
				"energy_open": true, "t_c": 20.0, "o2_floor_pct": 19.5, "co2_ceiling_ppm": 5000.0}},
		"subgraph": {
			"items": [
				{"local_id": "o2", "type": "resource", "dx": -160.0, "dy": -60.0,
					"specs": {"name": "Cabin oxygen", "resource_kind": "oxygen",
						"capacity": "399 kg", "capacity_qty": 399.068524730076, "capacity_unit": "kg",
						"level": 0.6982, "cost": 0.0}},
				{"local_id": "co2", "type": "resource", "dx": 0.0, "dy": -60.0,
					"specs": {"name": "Cabin carbon dioxide", "resource_kind": "carbon_dioxide",
						"capacity": "91 kg", "capacity_qty": 91.476379526254, "capacity_unit": "kg",
						"level": 0.0084, "cost": 0.0}},
				{"local_id": "rh", "type": "resource", "dx": 160.0, "dy": -60.0,
					"specs": {"name": "Cabin humidity", "resource_kind": "cabin_humidity",
						"capacity": "17 kg", "capacity_qty": 17.275400925853, "capacity_unit": "kg",
						"level": 0.5, "cost": 0.0}},
			],
			"connections": [],
			"exposed_ports": [
				{"handle_id": "o2_in", "child": "o2", "child_handle": "input",
					"direction": "in", "polarity": "resource", "kind": "oxygen", "label": "Oxygen in (bottled)"},
				{"handle_id": "o2_out", "child": "o2", "child_handle": "output",
					"direction": "out", "polarity": "resource", "kind": "oxygen", "label": "Oxygen out"},
				{"handle_id": "co2_in", "child": "co2", "child_handle": "input",
					"direction": "in", "polarity": "resource", "kind": "carbon_dioxide", "label": "CO2 in"},
				{"handle_id": "co2_out", "child": "co2", "child_handle": "output",
					"direction": "out", "polarity": "resource", "kind": "carbon_dioxide", "label": "CO2 out"},
				{"handle_id": "humidity_out", "child": "rh", "child_handle": "output",
					"direction": "out", "polarity": "resource", "kind": "cabin_humidity", "label": "Humidity out"},
			],
		},
	},
]


# ---------------------------------------------------------------------------
# Built-in COMPONENT DEFINITIONS (SketchUp-style linked components).
# Unlike COMPOUNDS (one-off subgraph stamps), these spawn as INSTANCES bound to a
# shared definition; editing any instance's interior propagates to all siblings.
# Definitions may reference OTHER definitions by id (arbitrary nesting) — the
# StarShade below is a 3-level tree (array / hybrid inverter / battery bank ->
# panels / CC+inverter circuits / batteries). Built at runtime (not const) so the
# 18-panel array can be generated. See system_graph/data/graph_component_defs.gd.
# ---------------------------------------------------------------------------

## Return a freshly-built built-in definition by id, or {} if unknown.
static func builtin_definition(def_id: String) -> Dictionary:
	match def_id:
		"hybrid_inverter":          return _def_hybrid_inverter()
		"solar_generator":          return _def_solar_generator()
		"starshade_solar_array":    return _def_starshade_solar_array()
		"starshade_hybrid_inverter":return _def_starshade_hybrid_inverter()
		"starshade_battery_bank":   return _def_starshade_battery_bank()
		"starshade":                return _def_starshade()
		_:                          return {}


## Gather a definition plus every definition it (transitively) references, keyed
## by id — the full tree the model must register before realizing an instance.
static func builtin_component_tree(def_id: String) -> Dictionary:
	var out: Dictionary = {}
	_gather_builtin_tree(def_id, out)
	return out


## The StarShade tree with its PV array resized to `panel_count` × `panel_watts`.
## Same shape as builtin_component_tree("starshade"); only the array definition
## differs, so a caller can register the whole tree and realize an instance whose
## array matches what the player/import asked for (see StarShadeGraphSeeder).
static func starshade_component_tree(panel_count: int, panel_watts: float) -> Dictionary:
	var tree := builtin_component_tree("starshade")
	tree["starshade_solar_array"] = _def_starshade_solar_array(panel_count, panel_watts)
	return tree


static func _gather_builtin_tree(def_id: String, out: Dictionary) -> void:
	if def_id.is_empty() or out.has(def_id):
		return
	var def := builtin_definition(def_id)
	if def.is_empty():
		return
	out[def_id] = def
	for it_v in ((def.get("subgraph", {}) as Dictionary).get("items", []) as Array):
		var nested := str((it_v as Dictionary).get("definition_id", ""))
		if not nested.is_empty():
			_gather_builtin_tree(nested, out)


## Library entries (for the Super-nodes category) that spawn LINKED instances.
static func component_preset_entries() -> Array:
	var entries: Array = []
	for spec in [
		{"def_id": "hybrid_inverter", "label": "Hybrid Inverter", "icon": "🔌"},
		{"def_id": "solar_generator", "label": "All-in-one Solar Generator", "icon": "🔋"},
		{"def_id": "starshade", "label": "StarShade", "icon": "✨"},
	]:
		entries.append({
			"type": "component", "label": str(spec["label"]), "icon": str(spec["icon"]),
			"def_id": str(spec["def_id"]),
			"defs": builtin_component_tree(str(spec["def_id"])),
		})
	return entries


static func _def_hybrid_inverter() -> Dictionary:
	return {
		"id": "hybrid_inverter", "name": "Hybrid Inverter", "icon": "🔌", "rev": 1,
		"width": 200.0, "height": 132.0,
		"subgraph": {
			"items": [
				{"local_id": "cc", "type": "controller", "dx": -70.0, "dy": -110.0,
					"specs": {"name": "MPPT Charge Controller", "max_voc": 150.0,
						"max_charge_amps": 60.0, "system_voltage": 48.0, "cost": 350.0}},
				{"local_id": "inv", "type": "controller", "dx": -70.0, "dy": 90.0,
					"specs": {"name": "Inverter", "max_load_amps": 50.0,
						"system_voltage": 48.0, "cost": 550.0}},
			],
			"connections": [
				{"source": "cc", "source_handle": "batteryPositive",
					"target": "inv", "target_handle": "batteryPositive", "polarity": "positive"},
				{"source": "cc", "source_handle": "batteryNegative",
					"target": "inv", "target_handle": "batteryNegative", "polarity": "negative"},
			],
			"exposed_ports": [
				{"handle_id": "pv_pos", "child": "cc", "child_handle": "pvPositive",
					"direction": "in", "polarity": "positive", "label": "PV +"},
				{"handle_id": "pv_neg", "child": "cc", "child_handle": "pvNegative",
					"direction": "in", "polarity": "negative", "label": "PV −"},
				{"handle_id": "batt_pos", "child": "cc", "child_handle": "batteryPositive",
					"direction": "in", "polarity": "positive", "label": "Batt +"},
				{"handle_id": "batt_neg", "child": "cc", "child_handle": "batteryNegative",
					"direction": "in", "polarity": "negative", "label": "Batt −"},
				{"handle_id": "ac_out", "child": "inv", "child_handle": "acOutput",
					"direction": "out", "polarity": "ac", "label": "AC out"},
			],
		},
	}


static func _def_solar_generator() -> Dictionary:
	return {
		"id": "solar_generator", "name": "Solar Generator", "icon": "🔋", "rev": 1,
		"width": 210.0, "height": 138.0,
		"subgraph": {
			"items": [
				{"local_id": "cc", "type": "controller", "dx": -70.0, "dy": -160.0,
					"specs": {"name": "Charge Controller", "max_voc": 150.0,
						"max_charge_amps": 60.0, "system_voltage": 48.0, "cost": 300.0}},
				{"local_id": "inv", "type": "controller", "dx": -70.0, "dy": 60.0,
					"specs": {"name": "Inverter", "max_load_amps": 50.0,
						"system_voltage": 48.0, "cost": 550.0}},
				{"local_id": "bat", "type": "battery", "dx": 160.0, "dy": -50.0,
					"specs": {"name": "48V 100Ah LiFePO4", "voltage": 48.0, "ah": 100.0,
						"kwh": 4.8, "soc": 0.8, "cost": 1400.0}},
			],
			"connections": [
				{"source": "cc", "source_handle": "batteryPositive",
					"target": "bat", "target_handle": "positive", "polarity": "positive"},
				{"source": "cc", "source_handle": "batteryNegative",
					"target": "bat", "target_handle": "negative", "polarity": "negative"},
				{"source": "bat", "source_handle": "positive",
					"target": "inv", "target_handle": "batteryPositive", "polarity": "positive"},
				{"source": "bat", "source_handle": "negative",
					"target": "inv", "target_handle": "batteryNegative", "polarity": "negative"},
			],
			"exposed_ports": [
				{"handle_id": "pv_pos", "child": "cc", "child_handle": "pvPositive",
					"direction": "in", "polarity": "positive", "label": "PV +"},
				{"handle_id": "pv_neg", "child": "cc", "child_handle": "pvNegative",
					"direction": "in", "polarity": "negative", "label": "PV −"},
				{"handle_id": "ac_out", "child": "inv", "child_handle": "acOutput",
					"direction": "out", "polarity": "ac", "label": "AC out"},
			],
		},
	}


## StarShade PV array — `panel_count` × `panel_watts` panels wired into
## 3-panel series strings, every FULL string paralleled onto string 0's ends;
## that pair is the exposed PV bus. A documentary (non-blocking) sunlight_in is
## exposed on string 0's bottom panel. Defaults are the real StarShade build:
## 18 × 220 W = 3S × 6P (byte-identical to the original hardcoded definition).
##
## The array is parameterised because panel count/watts are player-facing: the
## StarShade edit modal's spinboxes (scenes/ui/starshade_edit_modal.gd) and an
## imported LinkageLab bundle's `solar.panelCount` / `solar.panelWatts` both feed
## StarShadeGraphSeeder.reseed_graph. A trailing PARTIAL string (panel_count not
## a multiple of 3) is laid out but deliberately left off the parallel bus — a
## short string sits at a lower Voc than the 3S strings it would parallel onto,
## which is exactly what the legacy flat seeder's `_wire_panel_array` did when it
## skipped incomplete strings.
static func _def_starshade_solar_array(
		panel_count := GraphVirtualIds.ARRAY_PANEL_COUNT,
		panel_watts := 220.0) -> Dictionary:
	var items: Array = []
	var conns: Array = []
	var series := GraphVirtualIds.ARRAY_SERIES_PER_STRING
	var count := maxi(1, panel_count)
	var watts := maxf(1.0, panel_watts)
	var strings := int(ceil(float(count) / float(series)))
	# Panel electricals scale off the reference 220 W cell: same silicon (Voc/Vmp
	# unchanged), more/less current. At the 220 W default this reproduces the
	# original literals exactly (isc 8.7, imp 220/30).
	var vmp := 30.0
	var isc := 8.7 * (watts / 220.0)
	# Grid step must clear the panel node size (210×128) so the array reads as a
	# clean, non-overlapping matrix; centered symmetrically on the origin.
	var step_x := 212.0
	var step_y := 140.0
	var off_x := (float(strings) - 1.0) * 0.5 * step_x
	var off_y := (float(series) - 1.0) * 0.5 * step_y
	# Panels present in string 0 (the bus string) — a sub-3-panel array has only
	# a partial string 0, and its ends are still the bus.
	var s0_len := mini(series, count)
	for s in strings:
		var s_len := mini(series, count - s * series)
		for r in s_len:
			var lid := "p_%d_%d" % [s, r]
			items.append({"local_id": lid, "type": "panel",
				"dx": float(s) * step_x - off_x, "dy": float(r) * step_y - off_y,
				"specs": {"name": "StarShade PV", "wmp": watts, "voc": 37.5,
					"vmp": vmp, "isc": isc, "imp": watts / vmp, "cost": 150.0}})
			if r > 0:
				conns.append({"source": "p_%d_%d" % [s, r - 1], "source_handle": "positive",
					"target": lid, "target_handle": "negative", "polarity": "positive"})
		# Parallel this string onto string 0 (shared PV bus at panel terminals).
		# Full strings only — see the partial-string note above.
		if s > 0 and s_len == series and s0_len == series:
			conns.append({"source": "p_%d_%d" % [s, series - 1], "source_handle": "positive",
				"target": "p_0_%d" % (series - 1), "target_handle": "positive", "polarity": "positive"})
			conns.append({"source": "p_%d_0" % s, "source_handle": "negative",
				"target": "p_0_0", "target_handle": "negative", "polarity": "negative"})
	var eps: Array = [
		{"handle_id": "pv_pos", "child": "p_0_%d" % (s0_len - 1), "child_handle": "positive",
			"direction": "out", "polarity": "positive", "label": "PV +"},
		{"handle_id": "pv_neg", "child": "p_0_0", "child_handle": "negative",
			"direction": "out", "polarity": "negative", "label": "PV −"},
		{"handle_id": "sunlight_in", "child": "p_0_0", "child_handle": "sunlight_in",
			"direction": "in", "polarity": "resource", "kind": "sunlight", "label": "Sunlight"},
	]
	return {
		"id": "starshade_solar_array", "name": "StarShade Solar Array", "icon": "☀", "rev": 1,
		"width": 200.0, "height": 132.0,
		"subgraph": {"items": items, "connections": conns, "exposed_ports": eps},
	}


## StarShade hybrid inverter — EcoWorthy SL3500: a charge-controller circuit
## (DC in / DC out) and an inverter circuit (DC in / AC out) on a shared DC bus.
static func _def_starshade_hybrid_inverter() -> Dictionary:
	return {
		"id": "starshade_hybrid_inverter", "name": "EcoWorthy SL3500 Hybrid", "icon": "🔌", "rev": 1,
		"width": 200.0, "height": 132.0,
		"subgraph": {
			"items": [
				# Charge controller above the inverter, both centered on x=0 and
				# vertically aligned (controller node is 190×160).
				{"local_id": "cc", "type": "controller", "dx": 0.0, "dy": -110.0,
					"specs": {"name": "SL3500 Charge Controller", "max_voc": 450.0,
						"max_charge_amps": 80.0, "max_pv_watts": 3500.0,
						"system_voltage": 48.0, "cost": 900.0}},
				{"local_id": "inv", "type": "controller", "dx": 0.0, "dy": 110.0,
					"specs": {"name": "SL3500 Inverter", "max_load_amps": 70.0,
						"overload_watts": 3500.0, "system_voltage": 48.0, "cost": 0.0}},
			],
			"connections": [
				{"source": "cc", "source_handle": "batteryPositive",
					"target": "inv", "target_handle": "batteryPositive", "polarity": "positive"},
				{"source": "cc", "source_handle": "batteryNegative",
					"target": "inv", "target_handle": "batteryNegative", "polarity": "negative"},
			],
			"exposed_ports": [
				{"handle_id": "pv_pos", "child": "cc", "child_handle": "pvPositive",
					"direction": "in", "polarity": "positive", "label": "PV +"},
				{"handle_id": "pv_neg", "child": "cc", "child_handle": "pvNegative",
					"direction": "in", "polarity": "negative", "label": "PV −"},
				{"handle_id": "batt_pos", "child": "cc", "child_handle": "batteryPositive",
					"direction": "in", "polarity": "positive", "label": "Batt +"},
				{"handle_id": "batt_neg", "child": "cc", "child_handle": "batteryNegative",
					"direction": "in", "polarity": "negative", "label": "Batt −"},
				{"handle_id": "ac_out", "child": "inv", "child_handle": "acOutput",
					"direction": "out", "polarity": "ac", "label": "AC out"},
			],
		},
	}


## StarShade battery bank — 2 × 48 V 50 Ah LiFePO4 in parallel (≈51.2 V bus,
## summed Ah/kWh). Collapsed node draws as one tall battery (SOC fill), not a
## generic supernode miniature — see graph_canvas_v2 `_compound_displays_as_battery`.
static func _def_starshade_battery_bank() -> Dictionary:
	return {
		"id": "starshade_battery_bank", "name": "48V Battery Bank", "icon": "🔋", "rev": 2,
		# Match leaf battery NODE_SIZES [128, 172] so the bank reads as one cell.
		"width": 128.0, "height": 172.0,
		"specs": {
			"display_as_battery": true,
			"compound_kind": "",
			"summary": "2× 48V 50Ah parallel · 5.12 kWh",
			"voltage": 51.2, "ah": 100.0, "kwh": 5.12, "soc": 0.8,
		},
		"subgraph": {
			"items": [
				# Two batteries (128×172) stacked for the expanded interior view.
				{"local_id": "bat_a", "type": "battery", "dx": 0.0, "dy": -100.0,
					"specs": {"name": "48V 50Ah LiFePO4", "voltage": 51.2, "ah": 50.0,
						"kwh": 2.56, "soc": 0.8, "cost": 1400.0}},
				{"local_id": "bat_b", "type": "battery", "dx": 0.0, "dy": 100.0,
					"specs": {"name": "48V 50Ah LiFePO4", "voltage": 51.2, "ah": 50.0,
						"kwh": 2.56, "soc": 0.8, "cost": 1400.0}},
			],
			"connections": [
				# Parallel bus: +→+ and −→− (keeps the bank at 48 V / 51.2 V nominal).
				{"source": "bat_a", "source_handle": "positive",
					"target": "bat_b", "target_handle": "positive", "polarity": "positive"},
				{"source": "bat_a", "source_handle": "negative",
					"target": "bat_b", "target_handle": "negative", "polarity": "negative"},
			],
			"exposed_ports": [
				{"handle_id": "batt_pos", "child": "bat_a", "child_handle": "positive",
					"direction": "out", "polarity": "positive", "label": "Batt +"},
				{"handle_id": "batt_neg", "child": "bat_a", "child_handle": "negative",
					"direction": "out", "polarity": "negative", "label": "Batt −"},
			],
		},
	}


## Top-level StarShade — solar array -> hybrid inverter -> battery bank; the whole
## structure reads as sunlight in / AC electricity out.
static func _def_starshade() -> Dictionary:
	return {
		"id": "starshade", "name": "StarShade", "icon": "✨", "rev": 2,
		"width": 220.0, "height": 150.0,
		# Banner: render the 3D StarShade GLB as the node's 2D image (like a
		# processor card) instead of the child-graph miniature. `model_id` is an
		# instance-only spec so it rides on every instance but never captures back.
		"specs": {"model_id": "starshade", "node_banner": true,
			"icon_replaces_frame": false,
			"summary": "Sunlight → AC · self-contained solar node"},
		"subgraph": {
			# Symmetric starting layout: the large PV array centered up top, the
			# inverter + battery bank side by side below it. The seeder re-runs a
			# layout pass per scope after realizing, so these are just a tidy seed.
			"items": [
				{"local_id": "array", "definition_id": "starshade_solar_array",
					"dx": 0.0, "dy": -360.0},
				{"local_id": "hinv", "definition_id": "starshade_hybrid_inverter",
					"dx": -160.0, "dy": 120.0},
				{"local_id": "bank", "definition_id": "starshade_battery_bank",
					"dx": 160.0, "dy": 120.0},
			],
			"connections": [
				{"source": "array", "source_handle": "pv_pos",
					"target": "hinv", "target_handle": "pv_pos", "polarity": "positive"},
				{"source": "array", "source_handle": "pv_neg",
					"target": "hinv", "target_handle": "pv_neg", "polarity": "negative"},
				{"source": "hinv", "source_handle": "batt_pos",
					"target": "bank", "target_handle": "batt_pos", "polarity": "positive"},
				{"source": "hinv", "source_handle": "batt_neg",
					"target": "bank", "target_handle": "batt_neg", "polarity": "negative"},
			],
			"exposed_ports": [
				{"handle_id": "sunlight_in", "child": "array", "child_handle": "sunlight_in",
					"direction": "in", "polarity": "resource", "kind": "sunlight", "label": "Sunlight"},
				{"handle_id": "ac_out", "child": "hinv", "child_handle": "ac_out",
					"direction": "out", "polarity": "ac", "label": "AC out"},
				# rev 2: the bank's DC terminals surface on the shell so external
				# DC sources (wind/hydro) can charge the bank directly. They
				# tunnel starshade/batt_* → bank/batt_* → bat_a.positive/negative
				# (both hops transparent), landing in the SAME union-find net as
				# the inverter's battery wires — GraphDcElectrical then applies
				# its ordinary short/overvoltage/mismatch physics. Faced
				# left/right so they don't pile onto the bottom edge with AC out.
				{"handle_id": "batt_pos", "child": "bank", "child_handle": "batt_pos",
					"direction": "out", "polarity": "positive", "label": "Battery +",
					"face": "right"},
				{"handle_id": "batt_neg", "child": "bank", "child_handle": "batt_neg",
					"direction": "out", "polarity": "negative", "label": "Battery −",
					"face": "left"},
			],
		},
	}


# ---------------------------------------------------------------------------
# Process control: valves and pumps that stand IN LINE between two stores
# (FlowCtl, system_graph/data/flow_ctl.gd). rate = max_rate × open; a valve
# flows downhill only; a pump needs AC and lifts up to max_lift_m. Rates are
# typical product figures (a 1 in ball valve on a gravity line, a 12 V
# transfer pump, a peristaltic dosing pump, a 1/3 hp sump pump): estimates.
# ---------------------------------------------------------------------------
const FLOW_CONTROLS: Array = [
	{
		"type": "processor", "label": "Ball Valve", "icon": "🚰",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Ball Valve", "role": "flowctl", "ctl_kind": "valve", "ctl_resource": "water",
			"max_rate": 1200.0, "open": 1.0, "requested_state": "on", "efficiency": 1.0,
			"unit_ops": [],
			"watts": 0.0, "energy_source": "", "throttle": false, "cost": 18.0,
			"inputs": [{"kind": "water", "rate": 1200.0, "unit": "L/h"}],
			"outputs": [{"kind": "water", "rate": 1200.0, "unit": "L/h"}],
		},
	},
	{
		"type": "processor", "label": "Control Valve", "icon": "🎚",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Control Valve", "role": "flowctl", "ctl_kind": "valve", "ctl_resource": "water",
			"max_rate": 1200.0, "open": 1.0, "requested_state": "on", "efficiency": 1.0,
			"unit_ops": [],
			"watts": 0.0, "energy_source": "", "throttle": true, "cost": 140.0,
			"inputs": [{"kind": "water", "rate": 1200.0, "unit": "L/h"}],
			"outputs": [{"kind": "water", "rate": 1200.0, "unit": "L/h"}],
		},
	},
	{
		"type": "processor", "label": "Check Valve", "icon": "➡",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Check Valve", "role": "flowctl", "ctl_kind": "check", "ctl_resource": "water",
			"max_rate": 1200.0, "open": 1.0, "requested_state": "on", "efficiency": 1.0,
			"unit_ops": [],
			"watts": 0.0, "energy_source": "", "throttle": false, "cost": 14.0,
			"inputs": [{"kind": "water", "rate": 1200.0, "unit": "L/h"}],
			"outputs": [{"kind": "water", "rate": 1200.0, "unit": "L/h"}],
		},
	},
	{
		"type": "processor", "label": "Transfer Pump", "icon": "⛽",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Transfer Pump", "role": "flowctl", "ctl_kind": "pump", "ctl_resource": "water",
			"signature_family": "inductive_start",
			"max_rate": 900.0, "open": 1.0, "requested_state": "on", "efficiency": 1.0,
			"unit_ops": [],
			"watts": 120.0, "energy_source": "ac", "max_lift_m": 12.0, "throttle": false, "cost": 95.0,
			"inputs": [{"kind": "water", "rate": 900.0, "unit": "L/h"}],
			"outputs": [{"kind": "water", "rate": 900.0, "unit": "L/h"}],
		},
	},
	{
		"type": "processor", "label": "Dosing Pump", "icon": "💉",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Dosing Pump", "role": "flowctl", "ctl_kind": "pump", "ctl_resource": "water",
			"signature_family": "inductive_start",
			"max_rate": 6.0, "open": 1.0, "requested_state": "on", "efficiency": 1.0,
			"unit_ops": [],
			"watts": 15.0, "energy_source": "ac", "max_lift_m": 5.0, "throttle": false, "cost": 60.0,
			"inputs": [{"kind": "water", "rate": 6.0, "unit": "L/h"}],
			"outputs": [{"kind": "water", "rate": 6.0, "unit": "L/h"}],
		},
	},
	{
		"type": "processor", "label": "Sump Pump (greywater)", "icon": "🌀",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Sump Pump (greywater)", "role": "flowctl", "ctl_kind": "pump", "ctl_resource": "greywater",
			"signature_family": "inductive_start",
			"max_rate": 4000.0, "open": 1.0, "requested_state": "on", "efficiency": 1.0,
			"unit_ops": [],
			"watts": 250.0, "energy_source": "ac", "max_lift_m": 6.0, "throttle": false, "cost": 130.0,
			"inputs": [{"kind": "greywater", "rate": 4000.0, "unit": "L/h"}],
			"outputs": [{"kind": "greywater", "rate": 4000.0, "unit": "L/h"}],
		},
	},
	{
		"type": "processor", "label": "Greywater Valve", "icon": "🚰",
		"width": 130.0, "height": 110.0,
		"specs": {
			"name": "Greywater Valve", "role": "flowctl", "ctl_kind": "valve", "ctl_resource": "greywater",
			"max_rate": 1200.0, "open": 1.0, "requested_state": "on", "efficiency": 1.0,
			"unit_ops": [],
			"watts": 0.0, "energy_source": "", "throttle": false, "cost": 18.0,
			"inputs": [{"kind": "greywater", "rate": 1200.0, "unit": "L/h"}],
			"outputs": [{"kind": "greywater", "rate": 1200.0, "unit": "L/h"}],
		},
	},
]


# ---------------------------------------------------------------------------
# Category list consumed by LibraryPanel to build the UI
# ---------------------------------------------------------------------------
const CATEGORIES: Array = [
	{ "id": "pbis",        "label": "Planetary Basic Income", "icon": "🌍", "presets": PBIS },
	{ "id": "my_components", "label": "My Components",       "icon": "🧩", "presets": [] },
	{ "id": "supernodes",  "label": "Super-nodes",          "icon": "🧩", "presets": []          },
	{ "id": "panels",      "label": "Solar Panels",         "icon": "☀",  "presets": PANELS      },
	{ "id": "wind",        "label": "Wind Turbines",        "icon": "🌬", "presets": WIND_TURBINES },
	{ "id": "hydro",       "label": "Hydro Turbines",       "icon": "💧", "presets": HYDRO_TURBINES },
	{ "id": "batteries",   "label": "Batteries",            "icon": "🔋", "presets": BATTERIES   },
	{ "id": "controllers", "label": "Controllers",          "icon": "🎛", "presets": CONTROLLERS },
	{ "id": "appliances",  "label": "Appliances & Loads",   "icon": "🏠", "presets": APPLIANCES  },
	{ "id": "habitats",    "label": "Population",             "icon": "🏠", "presets": HABITATS    },
	{ "id": "processors",  "label": "Processors",           "icon": "🌀", "presets": PROCESSORS  },
	{ "id": "csp",         "label": "Solar Concentrators",  "icon": "🛰", "presets": CSP_CONCENTRATORS },
	{ "id": "process_control", "label": "Valves & Pumps",   "icon": "🚰", "presets": FLOW_CONTROLS },
	{ "id": "network",     "label": "Network",              "icon": "🔀", "presets": NETWORK },
	{ "id": "network_devices", "label": "Network devices",  "icon": "📡", "presets": [] },
	{ "id": "tools",       "label": "Tools",                "icon": "🛠", "presets": TOOLS },
	{ "id": "resources",   "label": "Resource Containers",  "icon": "🪣", "presets": RESOURCES   },
	{ "id": "catchments",  "label": "Rain Catchment",       "icon": "🌧", "presets": CATCHMENTS  },
	{ "id": "plants",      "label": "Grow Beds",            "icon": "🌱", "presets": PLANTS      },
	{ "id": "monitors",    "label": "Circuit Monitors",     "icon": "📊", "presets": SHELLY4PM   },
	{ "id": "spiderbox",   "label": "Spiderbox",            "icon": "🕷", "presets": SPIDERBOX },
	{ "id": "breakers",    "label": "Breaker Panels",       "icon": "🔌", "presets": BREAKER_PANELS },
]


## User-authored/edited presets, keyed by category id. Kept OUT of CATEGORIES
## (whose "presets" arrays are `const` literals — Godot marks those read-only
## at runtime, so mutating them in place throws "Array is in read-only state").
## presets_for_category() merges this on top of the built-ins for display.
static var _user_overrides: Dictionary = {}


static func load_user_presets() -> void:
	_user_overrides.clear()
	if not FileAccess.file_exists("user://user_presets.json"):
		return
	var file := FileAccess.open("user://user_presets.json", FileAccess.READ)
	if file == null:
		return
	var text := file.get_as_text()
	file.close()
	var json = JSON.new()
	if json.parse(text) != OK:
		return
	var data = json.get_data()
	if not (data is Dictionary):
		return

	for cat_id: String in data.keys():
		if data[cat_id] is Array:
			_user_overrides[cat_id] = (data[cat_id] as Array).duplicate(true)


## First built-in preset whose label matches, swept across every category —
## crew-assembly recipes name the graph node their structure binds into by
## preset LABEL (RecipeCatalog.graph_preset), the same key the tutorial's
## unlock gating uses.
## Nameplate specific energy at 25 °C. Colder feed costs 3 % per degree,
## clamped to 0.7–2.2×, and never under a physical floor (Wh per unit).
static func specific_energy_at_temp(nameplate_wh: float, temp_c: float, floor_wh: float = 0.0) -> float:
	var factor := clampf(1.0 + 0.03 * (25.0 - temp_c), 0.7, 2.2)
	var wh := nameplate_wh * factor
	if floor_wh > 0.0:
		wh = maxf(wh, floor_wh)
	return wh


static func find_preset_by_label(label: String) -> Dictionary:
	if label.is_empty():
		return {}
	for cat in CATEGORIES:
		for p in (cat.get("presets", []) as Array):
			if p is Dictionary and str((p as Dictionary).get("label", "")) == label:
				return (p as Dictionary).duplicate(true)
	return {}


## Built-in presets for a category with any user overrides/additions merged
## on top (matched by label). Always returns a fresh, mutable Array.
static func presets_for_category(cat_id: String) -> Array:
	var out: Array = []
	for cat in CATEGORIES:
		if cat.get("id", "") == cat_id:
			out = (cat.get("presets", []) as Array).duplicate(true)
			break
	# Built-in linked components live in the Super-nodes category (generated at
	# runtime because e.g. the StarShade array is built programmatically).
	if cat_id == "supernodes":
		for e in component_preset_entries():
			out.append(e)
	# The Network Designer's catalog (NetCatalog), one preset a device.
	if cat_id == "network_devices":
		out.append_array(NetGraph.library_presets())
	var overrides: Array = _user_overrides.get(cat_id, []) as Array
	for up: Variant in overrides:
		if not (up is Dictionary):
			continue
		var up_dict := up as Dictionary
		var label: String = up_dict.get("label", "")
		var found_idx := -1
		for pi in out.size():
			if (out[pi] as Dictionary).get("label", "") == label:
				found_idx = pi
				break
		if found_idx >= 0:
			out[found_idx] = up_dict
		else:
			out.append(up_dict)
	return out


static func save_user_preset(cat_id: String, preset: Dictionary) -> void:
	var data := {}
	if FileAccess.file_exists("user://user_presets.json"):
		var file := FileAccess.open("user://user_presets.json", FileAccess.READ)
		if file != null:
			var text := file.get_as_text()
			file.close()
			var json = JSON.new()
			if json.parse(text) == OK:
				var parsed = json.get_data()
				if parsed is Dictionary:
					data = parsed
	
	if not data.has(cat_id):
		data[cat_id] = []
	var list: Array = data[cat_id] as Array
	
	var label: String = preset.get("label", "")
	var found_idx := -1
	for i in list.size():
		var p = list[i]
		if p is Dictionary and p.get("label", "") == label:
			found_idx = i
			break
	if found_idx >= 0:
		list[found_idx] = preset
	else:
		list.append(preset)
	
	var file_w := FileAccess.open("user://user_presets.json", FileAccess.WRITE)
	if file_w != null:
		file_w.store_string(JSON.stringify(data, "\t"))
		file_w.close()

	if not _user_overrides.has(cat_id):
		_user_overrides[cat_id] = []
	var mem_list: Array = _user_overrides[cat_id] as Array
	var mem_idx := -1
	for pi in mem_list.size():
		if (mem_list[pi] as Dictionary).get("label", "") == label:
			mem_idx = pi
			break
	if mem_idx >= 0:
		mem_list[mem_idx] = preset
	else:
		mem_list.append(preset)


## Remove a user preset (by label) from a category — both on disk and in memory.
static func remove_user_preset(cat_id: String, label: String) -> void:
	var data := {}
	if FileAccess.file_exists("user://user_presets.json"):
		var file := FileAccess.open("user://user_presets.json", FileAccess.READ)
		if file != null:
			var text := file.get_as_text()
			file.close()
			var json = JSON.new()
			if json.parse(text) == OK and json.get_data() is Dictionary:
				data = json.get_data()
	if data.has(cat_id):
		var list: Array = data[cat_id] as Array
		for i in range(list.size() - 1, -1, -1):
			if (list[i] as Dictionary).get("label", "") == label:
				list.remove_at(i)
		var file_w := FileAccess.open("user://user_presets.json", FileAccess.WRITE)
		if file_w != null:
			file_w.store_string(JSON.stringify(data, "\t"))
			file_w.close()
	if _user_overrides.has(cat_id):
		var mem: Array = _user_overrides[cat_id] as Array
		for i in range(mem.size() - 1, -1, -1):
			if (mem[i] as Dictionary).get("label", "") == label:
				mem.remove_at(i)


static func create_default_preset(itype: String, name_val: String) -> Dictionary:
	var preset := {
		"type": itype,
		"label": name_val,
		"icon": _preset_icon_for_type(itype),
		"width": 120.0,
		"height": 100.0,
		"specs": {
			"name": name_val,
			"cost": 100.0
		}
	}
	
	match itype:
		"panel":
			preset.specs.merge({
				"wmp": 250.0, "voc": 37.5, "vmp": 30.5, "isc": 8.80, "imp": 8.20
			})
		"wind":
			preset.specs.merge({
				"kind": "hawt", "rated_w": 1000.0, "rotor_diameter_m": 2.1,
				"cp_peak": 0.42, "generator_efficiency": 0.90,
				"cut_in_ms": 3.0, "rated_ms": 11.0, "cut_out_ms": 20.0,
				"hub_height_m": 10.0, "site_mean_wind_ms": 6.0,
				"surface_roughness_m": 0.03, "site_altitude_m": 0.0
			})
		"hydro":
			preset.specs.merge({
				"kind": "pelton", "turbine_efficiency": 0.0, "generator_efficiency": 0.85,
				"gross_head_m": 25.0, "design_flow_lps": 3.0,
				"penstock_length_m": 60.0, "penstock_diameter_mm": 63.0,
				"pipe_roughness_mm": 0.0015
			})
		"battery", "smartbattery":
			preset.specs.merge({
				"voltage": 12.0, "ah": 100.0, "kwh": 1.2, "soc": 0.8,
				"soc_shutdown_pct": 10.0, "soc_resume_pct": 20.0, "alert_threshold_pct": 95.0
			})
		"controller":
			preset.specs.merge({
				"max_charge_amps": 30.0, "max_load_amps": 30.0, "system_voltage": 12.0
			})
		"appliance", "acload":
			preset.specs.merge({
				"avg_watts": 100.0, "max_watts": 120.0, "pf": 0.95
			})
		"population", "habitat":
			preset.type = "habitat"
			preset.specs.merge({
				"population": 1.0,
				"inputs": [{"kind": "water", "rate": 5.0, "unit": "L/d/p"}, {"kind": "oxygen", "rate": 840.0, "unit": "g/d/p"}],
				"outputs": [{"kind": "co2", "rate": 1000.0, "unit": "g/d/p"}, {"kind": "urine", "rate": 1.5, "unit": "L/d/p"}]
			})
		"processor":
			preset.specs.merge({
				"watts": 500.0, "efficiency": 0.90, "energy_source": "ac",
				"inputs": [{"kind": "water", "rate": 10.0, "unit": "L/h"}],
				"outputs": [{"kind": "urine", "rate": 5.0, "unit": "L/h"}]
			})
		"resource":
			preset.specs.merge({
				"resource_kind": "water", "capacity_qty": 100.0, "capacity_unit": "L", "level": 0.5, "alert_threshold_pct": 95.0
			})
		"catchment":
			preset.specs.merge({
				"catchment_kind": "rain", "use_soi_area": false, "area_m2": 10.0, "runoff_coeff": 0.85
			})
		"plant":
			preset.specs.merge({
				"area_m2": 10.0, "use_soi_area": false,
				"lue_g_per_mj": 2.0, "water_l_per_kg": 50.0, "nutrient_kg_per_kg": 0.02,
				"sunlight_factor": 1.0,
			})
		"shelly4pm":
			preset.specs.merge({
				"passthrough": true, "channel_count": 4,
				"max_amps_per_circuit": 16.0,
				"c0_name": "Circuit 0", "c0_on": true,
				"c1_name": "Circuit 1", "c1_on": true,
				"c2_name": "Circuit 2", "c2_on": true,
				"c3_name": "Circuit 3", "c3_on": true,
			})
		"spiderbox":
			preset.specs.merge({
				"passthrough": true, "channel_count": 6,
				"max_amps_per_circuit": 20.0,
				"c0_name": "Outlet A", "c0_on": true,
				"c1_name": "Outlet B", "c1_on": true,
				"c2_name": "Outlet C", "c2_on": true,
				"c3_name": "Outlet D", "c3_on": true,
				"c4_name": "Outlet E", "c4_on": true,
				"c5_name": "Outlet F", "c5_on": true,
			})
		"breaker_panel":
			preset.specs.merge({
				"passthrough": true, "channel_count": 4, "main_on": true,
				"main_amps": 100.0, "max_amps_per_circuit": 20.0,
				"c0_name": "Branch 1", "c0_on": true,
				"c1_name": "Branch 2", "c1_on": true,
				"c2_name": "Branch 3", "c2_on": true,
				"c3_name": "Branch 4", "c3_on": true,
			})
			
	return preset


static func _preset_icon_for_type(itype: String) -> String:
	match itype:
		"panel": return "☀"
		"wind": return "🌬"
		"hydro": return "💧"
		"battery", "smartbattery": return "🔋"
		"controller": return "🎛"
		"appliance", "acload": return "🏠"
		"population", "habitat": return "🏠"
		"processor": return "🌀"
		"resource": return "🪣"
		"catchment": return "🌧"
		"plant": return "🌱"
		"shelly4pm": return "📊"
		"spiderbox": return "🕷"
		"breaker_panel": return "🔌"
		_: return "📦"


static func _category_id_for_type_static(itype: String) -> String:
	match itype:
		"panel": return "panels"
		"wind": return "wind"
		"hydro": return "hydro"
		"battery", "smartbattery": return "batteries"
		"controller": return "controllers"
		"appliance", "acload": return "appliances"
		"population", "habitat": return "habitats"
		"processor": return "processors"
		"resource": return "resources"
		"catchment": return "catchments"
		"plant": return "plants"
		"shelly4pm": return "monitors"
		"spiderbox": return "spiderbox"
		"breaker_panel": return "breakers"
		_: return ""
