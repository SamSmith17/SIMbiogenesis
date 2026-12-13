class_name LibraryCatalog
extends RefCounted

## THE library: one list both the graph sidebar and the U library read
## (plan "One library"). It merges the graph presets (ComponentPresets) with
## every designer's built-ins and the player's saved designs
## (DesignerRegistry).
##
## The catalog is a VIEW: it never edits ComponentPresets. A graph preset a
## designer stands for (controllers, batteries, the network generics, the
## "(designed)" templates) is hidden here and its designer entry carries the
## old label as an alias, so the label still finds it. Callers that look
## presets up by label (simkit designs, tutorial palettes, unlocks,
## GraphWorldInventory) keep reading ComponentPresets and are unchanged.
##
## Entry:
##   id          stable: "cp:<label>", "<designer>:<preset id>",
##               "yours:<designer>:<id>", "comp:<label>"
##   label, detail, category, group, source ("builtin" | "yours" | "component")
##   designer    "" or a DesignerRegistry id (who can edit it)
##   kind        "node" | "system" | "structure" (what adding it makes)
##   preset      the graph preset ({} for a place-first system)
##   design      {designer, entry} for designer entries (entry has the spec)
##   model_id, model_extras   what its 3D model is built from ("" = none)
##   coverage    "designer" | "shipped" | "none"
##   missing     for coverage none: the designer that would make it
##   aliases     old labels that find it
##   hidden      true for abstract nodes (not listed, still resolvable)
##   search      lower-case words for the search box
##
## Static, autoload-free; cached on ComponentPresets' user overrides and the
## designers' library files.

const CATEGORIES: Array = [
	{"id": "energy", "label": "Energy", "icon": "zap"},
	{"id": "loads", "label": "Appliances & loads", "icon": "plug"},
	{"id": "water", "label": "Water", "icon": "droplet"},
	{"id": "stores", "label": "Stores & tanks", "icon": "package"},
	{"id": "food", "label": "Food & growing", "icon": "sprout"},
	{"id": "process", "label": "Process", "icon": "workflow"},
	{"id": "waste", "label": "Waste & recycling", "icon": "refresh-cw"},
	{"id": "electrical", "label": "Electrical", "icon": "zap"},
	{"id": "network", "label": "Network & sensors", "icon": "wifi"},
	{"id": "machines", "label": "Machines & tools", "icon": "wrench"},
	{"id": "structures", "label": "Structures", "icon": "box"},
	{"id": "rooms", "label": "Rooms & furniture", "icon": "house"},
	{"id": "vehicles", "label": "Vehicles & containers", "icon": "truck"},
	{"id": "components", "label": "Components", "icon": "layers"},
]

## Graph presets left out of the library: abstract nodes (they are seeded,
## or made by the loop closer / Provision / Add people) and the templates a
## designer fills in.
const HIDDEN_LABELS: Array[String] = [
	"Sunlight", "Rain", "Wind", "Population", "Population (urine-diverting toilets)",
	"SoI Rain Catchment", "SoI Canopy Bed", "Culvert Outlet (∞)", "Design gap (placeholder)",
	"Grid Import", "Water Truck", "Food Delivery", "Plastic Collection Run",
	"Wind turbine (designed)", "Pelton (designed wheel)", "Solar concentrator (designed)",
	"CNC Gantry (designed)", "FarmBot bed (designed)",
]

## The four generic network presets and the NetCatalog device each stands
## for.
const NETWORK_ALIASES := {
	"Home Assistant Server": "ha_green", "Network Switch (5 port)": "gen_switch",
	"Network Switch (8 port)": "gen_switch", "Wi-Fi Access Point": "gen_ap_wifi6",
}

## Loads the Network Designer draws as one of its devices.
const APPLIANCE_DEVICES := {"Laptop": "gen_laptop", "Desktop PC": "gen_desktop", "12 V Router (DC)": "gen_router"}

## Graph presets drawn by a tri-clamp built-in, one tri-clamp part, or
## another shipped procedural model.
const TC_PRESETS := {"Water Distiller": "pot_still", "Sand Filter + UV": "water_filter_train"}
const TC_PARTS := {"Water Pump": "pump", "Transfer Pump": "pump", "Dosing Pump": "pump",
	"Sump Pump (greywater)": "pump", "Ball Valve": "ball_valve", "Control Valve": "control_valve",
	"Check Valve": "check_valve", "Greywater Valve": "ball_valve", "Woodgas DC Generator": "genset"}
const PROCESSOR_MODELS := {"Kitchen": "camp_kitchen", "Greenhouse Grow Bed": "grow_bed"}

## Wind presets with no model, drawn as the nearest Wind designer built-in.
const WIND_MODELS := {"Small HAWT 1kW": "hawt_pvc", "VAWT 400W": "darrieus_h"}

## Graph categories with nothing listed any more (their designer lists them).
const DESIGNER_CATEGORIES: Array[String] = ["network_devices", "pbis", "habitats"]

## Graph category → catalog category (processors are split by label below).
const CP_CATEGORY := {
	"my_components": "components", "supernodes": "components", "panels": "energy", "wind": "energy",
	"hydro": "energy", "batteries": "energy", "controllers": "energy", "appliances": "loads",
	"processors": "process", "csp": "energy", "process_control": "water", "network": "network",
	"tools": "machines", "resources": "stores", "catchments": "water", "plants": "food",
	"monitors": "electrical", "spiderbox": "electrical", "breakers": "electrical",
}

## Sub-headings for graph presets.
const CP_GROUP := {
	"panels": "Solar panels", "wind": "Wind", "hydro": "Hydro", "batteries": "Batteries",
	"csp": "Concentrators", "process_control": "Valves & pumps", "catchments": "Rain catchment",
	"plants": "Grow beds", "monitors": "Monitors", "spiderbox": "Distribution", "breakers": "Breakers",
	"tools": "Machines", "supernodes": "Super-nodes", "my_components": "My components",
}

## Processor labels by catalog category (default "process").
const PROCESSOR_CATEGORY := {
	"Water Pump": "water", "Well Pump": "water", "Greywater Filter": "water", "RO Purifier": "water",
	"Atmospheric Water Gen": "water", "Water Distiller": "water", "Sand Filter + UV": "water",
	"Water Heater": "loads", "Mini-Split AC": "loads", "EV Charger L2": "loads",
	"Greenhouse Grow Bed": "food", "Kitchen": "food", "Unpack & Sort Supplies": "food",
	"PP Shredder": "waste", "Can Crusher & Baler": "waste", "Glass Crusher": "waste",
	"Cardboard Shredder": "waste", "PP Injection Molder": "waste", "Compost Digester": "waste",
	"Hot Compost Bays": "waste", "IBC Biodigester": "waste", "HomeBiogas 2.0": "waste",
	"Brownwater Digester (3 m³)": "waste", "Digestate Nitrification Filter": "waste",
	"Urine Nutrient Recovery": "waste", "Soil Blender": "food",
	"Bottled Oxygen Delivery": "process",
	"Struvite Settler (urine)": "waste", "Struvite Settler (digestate)": "waste",
	"Solar Crystallizer (covered pan)": "waste", "Struvite Dissolver": "waste", "Char Leach Barrel": "waste",
	"Salicornia Bed (50 m², brine + reclaimed water)": "food", "Salicornia Bed (50 m², seawater)": "food", "Woodgas DC Generator": "energy",
	"Siphon Hydroturbine": "energy", "Pelton Pond Turbine 500W": "energy", "PowerSpout PLT 1.6kW": "energy",
	"Micro Pelton 500W": "energy", "Pelton 500W": "energy", "Turgo 1kW": "energy", "Run-of-River 300W": "energy",
	"Parabolic Trough CSP": "energy", "Dual-Axis Heliostat": "energy",
}

## What no current designer can model, by the designer that would
## (plan Phase 8). Matched on the graph label.
const MISSING := {
	"appliances": ["Space Heater", "Window AC", "Mini-Split AC", "Water Heater",
		"EV Charger L2", "EUC/Ebike Charger", "Phone Charger", "Custom Load", "Refrigerator",
		"12 V Fridge (DC)", "LED Light",
		"Patio String Lights", "LED Strip (12 V)", "Fairy Lights", "12 V LED Lights (DC)"],
	"electrical": ["Breaker 15 A (in line)", "Breaker 20 A (in line)", "Fuse 10 A (in line)",
		"Breaker Panel 4-ckt", "Breaker Panel 8-ckt", "Spiderbox 6-way", "Shelly Pro 4PM"],
	"workshop": ["Can Crusher & Baler", "Glass Crusher", "Cardboard Shredder", "PP Injection Molder",
		"Wood Vinegar Freeze Concentrator", "Unpack & Sort Supplies", "Biochar Kiln (scrap lumber)"],
	"water_treatment": ["RO Purifier", "Greywater Filter", "Atmospheric Water Gen",
		"Urine Nutrient Recovery", "Well Pump"],
	"digesters": ["Compost Digester", "Hot Compost Bays", "IBC Biodigester",
		"Brownwater Digester (3 m³)", "Wood Acid Digester (1 m³, biochar bed)",
		"Digestate Nitrification Filter", "Soil Blender"],
	"tanks": ["Propane Tank (100 lb)", "Salt Pan (brine)", "HomeBiogas Gas Bag", "Thermal Storage",
		"Steam Buffer", "Biogas Store"],
	"catchments": ["Roof Catchment (50 m²)", "Ground Catchment (200 m²)"],
}

## The proposed designers, in words.
const MISSING_WORDS := {
	"appliances": "an appliance designer", "electrical": "an electrical distribution designer",
	"workshop": "a workshop machine designer", "water_treatment": "a water treatment designer",
	"digesters": "a digester and compost designer", "tanks": "a tank and store designer",
	"catchments": "a rain catchment designer",
}

static var _cache: Array = []
static var _sig: int = 0


# ---------------------------------------------------------------------------
# Queries
# ---------------------------------------------------------------------------

## Every entry, hidden ones included.
static func entries() -> Array:
	var sig := _signature()
	if _cache.is_empty() or sig != _sig:
		_cache = _build()
		_sig = sig
	return _cache


## Entries the library lists (not hidden).
static func listed() -> Array:
	return entries().filter(func(e): return not bool((e as Dictionary).get("hidden", false)))


static func in_category(cat_id: String) -> Array:
	return listed().filter(func(e): return str((e as Dictionary)["category"]) == cat_id)


static func find(id: String) -> Dictionary:
	for e in entries():
		if str((e as Dictionary)["id"]) == id:
			return e
	return {}


## The entry a label finds: its own label first, then an alias.
static func resolve(label: String) -> Dictionary:
	if label.is_empty():
		return {}
	for e in entries():
		if str((e as Dictionary)["label"]) == label and not bool((e as Dictionary).get("hidden", false)):
			return e
	for e in entries():
		if label in ((e as Dictionary).get("aliases", []) as Array):
			return e
	for e in entries():
		if str((e as Dictionary)["label"]) == label:
			return e
	return {}


## Every word of `q` must be in the entry's search text.
static func matches(e: Dictionary, q: String) -> bool:
	var words := q.to_lower().split(" ", false)
	var hay := str(e.get("search", ""))
	for w in words:
		if not hay.contains(w):
			return false
	return true


static func search(q: String) -> Array:
	if q.strip_edges().is_empty():
		return listed()
	return listed().filter(func(e): return matches(e as Dictionary, q))


static func category_label(cat_id: String) -> String:
	for c in CATEGORIES:
		if str((c as Dictionary)["id"]) == cat_id:
			return str((c as Dictionary)["label"])
	return UiText.from_id(cat_id)


static func category_icon(cat_id: String) -> String:
	for c in CATEGORIES:
		if str((c as Dictionary)["id"]) == cat_id:
			return str((c as Dictionary)["icon"])
	return "workflow"


## {designer: n, shipped: n, none: n, hidden: n}.
static func coverage_counts() -> Dictionary:
	var out := {"designer": 0, "shipped": 0, "none": 0, "hidden": 0}
	for e in entries():
		var d: Dictionary = e
		if bool(d.get("hidden", false)):
			out["hidden"] += 1
		else:
			out[str(d["coverage"])] += 1
	return out


## Drop the cache (after an edit to ComponentPresets' user presets).
static func invalidate() -> void:
	_cache = []
	DesignerRegistry.clear_cache()


## The thumbnail key for an entry ("" = no model).
static func thumb_key(e: Dictionary) -> String:
	var mid := str(e.get("model_id", ""))
	if mid.is_empty():
		return ""
	var pre := "module_" if _is_panel_entry(e) else ""
	return "%s%s_%x" % [pre, mid, hash(JSON.stringify(e.get("model_extras", {})))]


## A single solar panel: its thumbnail is the module alone, not the rack
## its one-module array stands on (the racks made every panel look alike).
static func _is_panel_entry(e: Dictionary) -> bool:
	return str(e.get("designer", "")) == "pv_module" and str(e.get("model_id", "")) == PvLabBuilder.MODEL_ID \
		and ((e.get("model_extras", {}) as Dictionary).get("pvlab_spec") is Dictionary)


## The bare module, long side across, tilted back toward the camera.
static func _panel_thumb_node(e: Dictionary) -> Node3D:
	var spec: Dictionary = (e.get("model_extras", {}) as Dictionary)["pvlab_spec"]
	var module: Dictionary = spec.get("module", {}) if spec.get("module") is Dictionary else {}
	var root := Node3D.new()
	root.name = "PanelThumb"
	var mi := MeshInstance3D.new()
	mi.mesh = PvLabBuilder.module_mesh(module, false)
	var m := PvLabModule.resolve(module)
	var w := float(m["dims_mm"]["w"])
	var h := float(m["dims_mm"]["h"])
	# The module's face is +Y, its width along X and its height along Z.
	# Turn the longer side horizontal, then stand it up facing +Z at 70°.
	var spin := Basis(Vector3.UP, PI * 0.5) if h > w else Basis.IDENTITY
	mi.basis = Basis(Vector3.RIGHT, deg_to_rad(70.0)) * spin
	root.add_child(mi)
	root.set_meta("thumb_yaw", -18.0)
	root.set_meta("thumb_pitch", 10.0)
	# Fill the (landscape) picture with the long side, not a sphere round it.
	root.set_meta("thumb_radius", maxf(w, h) * 0.001 * 0.47)
	return root


## A Callable that builds the entry's 3D model (for ThumbRenderer).
static func model_builder(e: Dictionary) -> Callable:
	var mid := str(e.get("model_id", ""))
	if mid.is_empty():
		return Callable()
	if _is_panel_entry(e):
		return func() -> Node3D: return _panel_thumb_node(e)
	var ex: Dictionary = e.get("model_extras", {}) as Dictionary
	return func() -> Node3D: return ModelCatalog.instantiate(mid, ex)


# ---------------------------------------------------------------------------
# Building the list
# ---------------------------------------------------------------------------

## Moves when a designer saves or forgets a design, or a component is saved:
## the views rebuild on it.
static func rev() -> int:
	return _signature()


static func _signature() -> int:
	return hash([DesignerRegistry.library_rev(), _user_presets_mtime()])


static func _user_presets_mtime() -> int:
	var p := "user://user_presets.json"
	return FileAccess.get_modified_time(p) if FileAccess.file_exists(p) else 0


static func _build() -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	# Designer entries first: they own the labels they stand for.
	var designer_alias: Dictionary = {}   # CP label → designer entry id
	for did in DesignerRegistry.ids():
		for pe in DesignerRegistry.presets(str(did)):
			var e := _designer_entry(str(did), pe as Dictionary)
			if e.is_empty() or seen.has(e["id"]):
				continue
			seen[e["id"]] = true
			for a in (e["aliases"] as Array):
				designer_alias[str(a)] = e["id"]
			out.append(e)
	# Network generics stand for catalog devices.
	for lbl in NETWORK_ALIASES:
		var target := "netlab:%s" % NETWORK_ALIASES[lbl]
		for e in out:
			if str((e as Dictionary)["id"]) == target:
				((e as Dictionary)["aliases"] as Array).append(str(lbl))
				designer_alias[str(lbl)] = target
	# Graph presets.
	for cat in ComponentPresets.CATEGORIES:
		var cid := str((cat as Dictionary).get("id", ""))
		var presets: Array = ComponentPresets.presets_for_category(cid)
		for p in presets:
			if not (p is Dictionary):
				continue
			var e := _cp_entry(cid, p as Dictionary, designer_alias)
			if e.is_empty() or seen.has(e["id"]):
				continue
			seen[e["id"]] = true
			out.append(e)
	return _grouped(out)


## Each category's entries with every group together, groups in the order
## they first appear (designer entries come before the graph presets of the
## same group, which split "Solar panels" in two).
static func _grouped(list: Array) -> Array:
	var cat_rank := {}
	for i in CATEGORIES.size():
		cat_rank[str((CATEGORIES[i] as Dictionary)["id"])] = i
	var group_rank := {}
	var keyed: Array = []
	for i in list.size():
		var e: Dictionary = list[i]
		var c := str(e.get("category", ""))
		var gk := c + "|" + str(e.get("group", ""))
		if not group_rank.has(gk):
			group_rank[gk] = group_rank.size()
		keyed.append([int(cat_rank.get(c, 999)), int(group_rank[gk]), i, e])
	keyed.sort_custom(func(a: Array, b: Array) -> bool:
		if a[0] != b[0]:
			return a[0] < b[0]
		if a[1] != b[1]:
			return a[1] < b[1]
		return a[2] < b[2])
	var out: Array = []
	for k in keyed:
		out.append(k[3])
	return out


static func _designer_entry(did: String, pe: Dictionary) -> Dictionary:
	var row := DesignerRegistry.info(did)
	if row.is_empty():
		return {}
	var yours := bool(pe.get("yours", false))
	var pid := str(pe.get("id", ""))
	var alias := str(pe.get("alias", ""))
	var label := alias if not alias.is_empty() else str(pe.get("label", pid))
	var kind := str(row["kind"])
	var preset := {} if kind == DesignerRegistry.KIND_SYSTEM else DesignerRegistry.graph_preset(did, pe)
	if not preset.is_empty():
		preset["label"] = label
	var spec: Dictionary = pe.get("spec", {}) as Dictionary
	var mid := DesignerRegistry.model_of(did, pe)
	var e := {
		"id": ("yours:%s:%s" % [did, pid]) if yours else ("%s:%s" % [did, pid]),
		"label": label, "detail": str(pe.get("blurb", "")),
		"category": str(row["cat"]), "group": str(row["group"]),
		"source": "yours" if yours else "builtin",
		"designer": did, "kind": kind, "preset": preset,
		"design": {"designer": did, "entry": pe},
		"model_id": mid, "model_extras": DesignerRegistry.model_extras(did, spec, pe),
		"coverage": "designer" if not mid.is_empty() else "none", "missing": "",
		"aliases": [alias] if not alias.is_empty() else [], "hidden": false,
	}
	e["search"] = _search_text(e, [str(pe.get("label", "")), str(row["label"]), str(row["group"])])
	return e


static func _cp_entry(cid: String, p: Dictionary, designer_alias: Dictionary) -> Dictionary:
	var label := str(p.get("label", ""))
	if label.is_empty():
		return {}
	var specs: Dictionary = p.get("specs", {}) as Dictionary
	var ptype := str(p.get("type", ""))
	var comp := ptype == "component" or p.has("component_tree") or p.has("subgraph")
	var hidden := label in HIDDEN_LABELS or ptype == "pbi" or cid in DESIGNER_CATEGORIES \
		or designer_alias.has(label) or bool(p.get("disabled", false))
	var cat := str(CP_CATEGORY.get(cid, "process"))
	if cid == "processors" or cid == "tools":
		cat = str(PROCESSOR_CATEGORY.get(label, cat))
	elif cid == "resources":
		cat = _resource_category(specs, label)
	var group := str(CP_GROUP.get(cid, ""))
	if group.is_empty():
		group = category_label(cat)
	var mid := str(specs.get("model_id", ""))
	var extras := _extras_from_specs(specs)
	var designer := DesignerRegistry.for_item({"type": ptype, "specs": specs})
	var coverage := "shipped" if not mid.is_empty() else "none"
	# A model a designer can draw for a preset that has none (plan Phase 8).
	if mid.is_empty() and not comp:
		var m := _designer_model_for(ptype, specs, label)
		if not m.is_empty():
			mid = str(m["model"])
			extras = m["extras"]
			if designer.is_empty():
				designer = str(m.get("designer", ""))
			coverage = "designer"
	elif not designer.is_empty():
		coverage = "designer"
	var missing := ""
	if coverage == "none":
		missing = _missing_for(label)
	var e := {
		"id": ("comp:%s" if comp else "cp:%s") % label,
		"label": label, "detail": _cp_detail(ptype, specs),
		"category": "components" if comp else cat, "group": group,
		"source": "yours" if cid == "my_components" else ("component" if comp else "builtin"),
		"designer": designer, "kind": DesignerRegistry.KIND_NODE, "preset": p,
		"design": {}, "model_id": mid, "model_extras": extras,
		"coverage": coverage, "missing": missing, "aliases": [], "hidden": hidden,
	}
	e["search"] = _search_text(e, [ptype, str(specs.get("name", "")), str(specs.get("resource_kind", ""))])
	return e


## The record keys a preset's specs carry that its model reads.
static func _extras_from_specs(specs: Dictionary) -> Dictionary:
	var ex := {}
	for r in DesignerRegistry.DESIGNERS:
		var key := str((r as Dictionary)["key"])
		if specs.get(key) is Dictionary:
			ex[key] = specs[key]
	for k in ["controller_preset", "grow_bed_spec", "bin_spec", "box_spec", "tank_spec"]:
		if specs.has(k):
			ex[k] = specs[k]
	return ex


## A designer-drawn model for a graph preset with none: {model, extras,
## designer} or {}. Display only: the preset's own numbers are kept.
static func _designer_model_for(ptype: String, specs: Dictionary, label: String) -> Dictionary:
	match ptype:
		"panel":
			var mod := PvLabModule.from_graph_specs(specs)
			var arr := DesignerRegistry._one_module_array(mod, label)
			return {"model": PvLabBuilder.MODEL_ID, "extras": {"pvlab_spec": arr}, "designer": "pv_module"}
		"battery":
			var bp: Dictionary = BattPresets.for_library_label(label)
			var par := 1
			if bp.is_empty():
				var m2 := _nearest_pack(float(specs.get("voltage", 0.0)), float(specs.get("kwh", 0.0)))
				bp = m2.get("pack", {}) as Dictionary
				par = int(m2.get("parallel", 1))
			if not bp.is_empty():
				return {"model": BankBuilder.MODEL_ID,
					"extras": {"battery_bank_spec": BankSpec.of_pack(bp["spec"] as Dictionary, 1, par, label)},
					"designer": "batterylab"}
		"controller":
			var cs := CtrlPresets.for_library_label(label)
			if cs.is_empty():
				cs = CtrlPresets.builtin(str(specs.get("controller_preset", "")))
			if not cs.is_empty():
				return {"model": CtrlBuilder.MODEL_ID, "extras": {"controller_spec": cs}, "designer": "ctrllab"}
		"resource":
			return _tank_model(specs, label)
		"wind":
			var wid := str(WIND_MODELS.get(label, ""))
			if not wid.is_empty():
				return {"model": WindLabBuilder.MODEL_ID,
					"extras": {"windlab_spec": WindLabPresets.builtins().filter(
						func(b): return str(b["id"]) == wid)[0]["spec"]}, "designer": "windlab"}
		"processor":
			var tc := str(TC_PRESETS.get(label, ""))
			if not tc.is_empty():
				return {"model": "tclab_" + tc, "extras": {}, "designer": "tclab"}
			var part := str(TC_PARTS.get(label, ""))
			if not part.is_empty():
				return {"model": TcBuilder.MODEL_ID, "extras": {"tc_spec": _one_tc_part(part)}, "designer": "tclab"}
			var mm := str(PROCESSOR_MODELS.get(label, ""))
			if not mm.is_empty():
				return {"model": mm, "extras": {}, "designer": ""}
		"appliance":
			var dev := str(APPLIANCE_DEVICES.get(label, ""))
			if not dev.is_empty():
				var nspec := NetSpec.empty()
				var uid := NetSpec.add_device(nspec, dev)
				return {"model": NetPlace.DEVICE_MODEL_ID,
					"extras": {"net_device_spec": NetPlace.device_record(nspec, uid)}, "designer": "netlab"}
	return {}


## The built-in pack nearest a battery's voltage, and how many of it in
## parallel make its energy: {pack, parallel} or {}.
static func _nearest_pack(v: float, kwh: float) -> Dictionary:
	if v <= 0.0:
		return {}
	var best := {}
	var best_err := INF
	for b in BattPresets.builtins():
		var bd: Dictionary = b
		var g := BattDesign.graph_specs(BattDesign.solve(bd["spec"] as Dictionary))
		var bv := float(g.get("voltage", 0.0))
		if absf(bv - v) > 0.12 * v:
			continue
		var bk := maxf(float(g.get("kwh", 0.0)), 0.01)
		var par := clampi(roundi(kwh / bk), 1, 8) if kwh > 0.0 else 1
		var err := absf(par * bk - kwh)
		if err < best_err:
			best_err = err
			best = {"pack": bd, "parallel": par}
	return best


## A store drawn as the intermodal unit or bin it would really be.
static func _tank_model(specs: Dictionary, label: String) -> Dictionary:
	var kind := str(specs.get("resource_kind", ""))
	if WasteBinBuilder.KIND_CAPACITY_KG.has(kind) or label.ends_with(" Bin"):
		var bk := kind if WasteBinBuilder.KIND_CAPACITY_KG.has(kind) else "mixed_plastic_waste"
		return {"model": WasteBinBuilder.MODEL_ID, "extras": {"bin_spec": {"kind": bk}}, "designer": ""}
	if label in (MISSING["tanks"] as Array) or bool(specs.get("unlimited_capacity", false)):
		return {}
	var unit := str(specs.get("capacity_unit", "L"))
	var cap := float(specs.get("capacity_qty", specs.get("capacity_l", 0.0)))
	var tid := ""
	if unit == "kg" or unit == "meals":
		tid = "gaylord_48"
	elif cap > 0.0 and cap <= 250.0:
		tid = "drum_55_hdpe"
	elif cap > 0.0:
		tid = "ibc_1000"
	if tid.is_empty():
		return {}
	return {"model": IntermodalUnitBuilder.MODEL_ID,
		"extras": {"intermodal_spec": {"template": tid, "params": IntermodalUnits.defaults(tid)}},
		"designer": "intermodal"}


## A tri-clamp design of one part standing on its own.
static func _one_tc_part(type: String) -> Dictionary:
	var size := "1.5" if type != "genset" else "2"
	var r: Array = TcAssembly.add_part(TcSpec.empty(UiText.from_id(type)), type, size, {},
		Transform3D(Basis.IDENTITY, Vector3(0, 300, 0)))
	return TcSpec.resolve(r[0])


static func _resource_category(specs: Dictionary, label: String) -> String:
	var k := str(specs.get("resource_kind", "")).to_lower()
	var l := label.to_lower()
	if k.contains("waste") or l.ends_with(" bin") or k in ["cullet", "scrap_metal", "shredded_plastic", "plastic_flake"]:
		return "waste"
	if k.contains("water") or k in ["urine", "brine", "blackwater", "greywater"]:
		return "water"
	if k.contains("food") or k in ["meals", "packaged_food", "nutrients", "soil", "liquid_fertilizer"]:
		return "food"
	return "stores"


static func _missing_for(label: String) -> String:
	for k in MISSING:
		if label in (MISSING[k] as Array):
			return str(k)
	return ""


static func _cp_detail(ptype: String, specs: Dictionary) -> String:
	match ptype:
		"panel":
			return "%s W" % str(int(float(specs.get("wmp", specs.get("watts", 0.0)))))
		"battery":
			return "%.0f V · %.0f Ah" % [float(specs.get("voltage", 0.0)), float(specs.get("ah", 0.0))]
		"appliance", "acload":
			return "%s W average" % str(int(float(specs.get("avg_watts", 0.0))))
		"resource":
			return "%s %s" % [str(int(float(specs.get("capacity_qty", 0.0)))), str(specs.get("capacity_unit", ""))]
	return ""


static func _search_text(e: Dictionary, more: Array) -> String:
	var bits: PackedStringArray = [str(e["label"]), str(e["detail"]), str(e["group"]),
		category_label(str(e["category"])), str(e["designer"]), str(e["model_id"])]
	for a in (e["aliases"] as Array):
		bits.append(str(a))
	for m in more:
		bits.append(str(m))
	return " ".join(bits).to_lower()
