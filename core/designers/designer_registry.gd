class_name DesignerRegistry
extends RefCounted

## One contract over every designer (F-019 slice 1; plan "One library").
##
## No designer is rewritten here: each row below wraps what that designer
## already has (its built-ins, the player's library file, its record key and
## model id, the builder ModelCatalog already dispatches to, the graph numbers
## its seeder already writes). The library catalog, the graph sidebar, the U
## library and the Design… buttons all read this instead of knowing each
## designer by hand.
##
## KIND says what a design becomes in the system:
##   "node"      one graph node (controller, battery, wind turbine …)
##   "system"    placing it makes its own graph nodes (solar arrays,
##               greenhouse, Earthship, living vehicle): place-first
##   "structure" a graph `structure` node (dome, rack, furniture, room …)
##
## Static and autoload-free: selftests load it under --script.

const KIND_NODE := "node"
const KIND_SYSTEM := "system"
const KIND_STRUCTURE := "structure"

## id, label, icon (UiIcons), emoji (graph preset icon), key (record key),
## model (ModelCatalog id), kind, cat (LibraryCatalog category), group
## (sub-heading inside the category).
const DESIGNERS: Array = [
	{"id": "pv_module", "label": "Solar panels", "icon": "sun", "emoji": "☀", "key": "pvlab_spec",
		"model": "pvlab_array", "kind": "node", "cat": "energy", "group": "Solar panels"},
	{"id": "pvlab", "label": "Solar arrays", "icon": "sun", "emoji": "☀", "key": "pvlab_spec",
		"model": "pvlab_array", "kind": "system", "cat": "energy", "group": "Solar arrays"},
	{"id": "batterylab", "label": "Batteries", "icon": "battery", "emoji": "🔋", "key": "battery_bank_spec",
		"model": "batterylab_bank", "kind": "node", "cat": "energy", "group": "Batteries"},
	{"id": "ctrllab", "label": "Controllers & inverters", "icon": "cpu", "emoji": "🎛", "key": "controller_spec",
		"model": "ctrllab_unit", "kind": "node", "cat": "energy", "group": "Controllers & inverters"},
	{"id": "windlab", "label": "Wind turbines", "icon": "wind", "emoji": "🌀", "key": "windlab_spec",
		"model": "windlab_turbine", "kind": "node", "cat": "energy", "group": "Wind"},
	{"id": "peltonlab", "label": "Pelton wheels", "icon": "waves", "emoji": "💦", "key": "pelton_spec",
		"model": "peltonlab_turbine", "kind": "node", "cat": "energy", "group": "Hydro"},
	{"id": "csplab", "label": "Solar concentrators", "icon": "sun", "emoji": "☀", "key": "csplab_spec",
		"model": "csplab_concentrator", "kind": "node", "cat": "energy", "group": "Concentrators"},
	{"id": "tclab", "label": "Tri-clamp assemblies", "icon": "workflow", "emoji": "⚗", "key": "tc_spec",
		"model": "tclab_assembly", "kind": "node", "cat": "process", "group": "Tri-clamp assemblies"},
	{"id": "gantrylab", "label": "CNC gantries", "icon": "cpu", "emoji": "🖨", "key": "gantry_spec",
		"model": "gantry_machine", "kind": "node", "cat": "machines", "group": "CNC gantries"},
	{"id": "esplab", "label": "ESP sensor boards", "icon": "cpu", "emoji": "📟", "key": "esp_spec",
		"model": "esplab_board", "kind": "node", "cat": "network", "group": "Sensor boards"},
	{"id": "netlab", "label": "Network devices", "icon": "wifi", "emoji": "🔀", "key": "net_device_spec",
		"model": "netlab_device", "kind": "node", "cat": "network", "group": "Network devices"},
	{"id": "displaylab", "label": "Screens and projectors", "icon": "monitor", "emoji": "📺", "key": "display_spec",
		"model": "displaylab_display", "kind": "node", "cat": "loads", "group": "Screens and projectors"},
	{"id": "vinelab", "label": "Vining crops", "icon": "sprout", "emoji": "🍇", "key": "trellis_spec",
		"model": "vine_trellis", "kind": "node", "cat": "food", "group": "Vining crops"},
	{"id": "farmbotlab", "label": "GrowBots", "icon": "sprout", "emoji": "🤖", "key": "farmbot_spec",
		"model": "farmbot", "kind": "node", "cat": "food", "group": "GrowBots"},
	{"id": "greenhouse", "label": "Greenhouses", "icon": "sprout", "emoji": "🏡", "key": "greenhouse_spec",
		"model": "greenhouse_structure", "kind": "system", "cat": "food", "group": "Greenhouses"},
	{"id": "earthship", "label": "Earthships", "icon": "house", "emoji": "🏠", "key": "earthship_spec",
		"model": "earthshiplab_structure", "kind": "system", "cat": "structures", "group": "Earthships"},
	{"id": "vehiclelab", "label": "Living vehicles", "icon": "truck", "emoji": "🚐", "key": "vehicle_spec",
		"model": "vehiclelab_vehicle", "kind": "system", "cat": "vehicles", "group": "Living vehicles"},
	{"id": "domelab", "label": "Domes and zomes", "icon": "box", "emoji": "⛺", "key": "domelab_spec",
		"model": "domelab_structure", "kind": "structure", "cat": "structures", "group": "Domes and zomes"},
	{"id": "toroidlab", "label": "Toroids", "icon": "box", "emoji": "⭕", "key": "toroid_spec",
		"model": "toroidlab_structure", "kind": "structure", "cat": "structures", "group": "Toroids"},
	{"id": "pallet_rack", "label": "Pallet rack buildings", "icon": "box", "emoji": "🏗", "key": "rack_spec",
		"model": "pallet_rack", "kind": "structure", "cat": "structures", "group": "Pallet rack buildings"},
	{"id": "linkage", "label": "Linkage structures", "icon": "box", "emoji": "✳", "key": "linkage_spec",
		"model": "linkage_structure", "kind": "structure", "cat": "structures", "group": "Linkage structures"},
	{"id": "building", "label": "Buildings", "icon": "house", "emoji": "🏠", "key": "building_spec",
		"model": "parametric_building", "kind": "structure", "cat": "structures", "group": "Buildings"},
	{"id": "flatpack", "label": "Flat-pack furniture", "icon": "box", "emoji": "🪑", "key": "flatpack_spec",
		"model": "flatpack_furniture", "kind": "structure", "cat": "rooms", "group": "Furniture"},
	{"id": "spaces", "label": "Rooms", "icon": "house", "emoji": "🚪", "key": "space_spec",
		"model": "space_room", "kind": "structure", "cat": "rooms", "group": "Rooms"},
	{"id": "intermodal", "label": "Containers and pallets", "icon": "package", "emoji": "📦", "key": "intermodal_spec",
		"model": "intermodal_unit", "kind": "structure", "cat": "vehicles", "group": "Containers and pallets"},
]

## The player's library files, for the change signature (library_rev).
const LIBRARY_FILES: Array[String] = [
	"user://batterylab_library.json", "user://ctrllab_library.json", "user://csplab_library.json",
	"user://domelab_library.json", "user://earthshiplab_library.json", "user://esplab_library.json",
	"user://farmbotlab_library.json", "user://flatpack_library.json", "user://gantrylab_library.json",
	"user://greenhouselab_library.json", "user://peltonlab_library.json", "user://pvlab_library.json",
	"user://tclab_library.json", "user://toroidlab_library.json", "user://vehiclelab_library.json",
	"user://windlab_library.json", "user://intermodal_units.json", "user://spaces_library.json",
	"user://pallet_rack_library.json", "user://displaylab_library.json", "user://vinelab_library.json",
]

const LINKAGE_DIR := "res://core/linkage/presets/"

## Spaces room type → the model a room of that type is drawn with.
const SPACE_MODELS := {"shower": "shower_house", "restroom": "toilet_bank", "kitchen": "camp_kitchen"}

static var _builtin_cache: Dictionary = {}


static func ids() -> Array:
	return DESIGNERS.map(func(r): return str((r as Dictionary)["id"]))


static func info(id: String) -> Dictionary:
	for r in DESIGNERS:
		if str((r as Dictionary)["id"]) == id:
			return r
	return {}


static func kind_of(id: String) -> String:
	return str(info(id).get("kind", ""))


## A cheap signature over the player's library files (size + modified time),
## so the catalog rebuilds when any designer saves or forgets a design.
static func library_rev() -> int:
	var h := 17
	for p in LIBRARY_FILES:
		if FileAccess.file_exists(p):
			h = hash([h, p, FileAccess.get_modified_time(p)])
	return h


# ---------------------------------------------------------------------------
# Presets: built-in and the player's, as one shape
# ---------------------------------------------------------------------------

## [{id, label, blurb, spec, model?, alias?}] for a designer's built-ins.
## `model` overrides the designer's model id (a Spaces shower is a shower
## house); `alias` is the old graph-library label that entry replaces.
static func builtins(id: String) -> Array:
	if _builtin_cache.has(id):
		return _builtin_cache[id]
	var out: Array = []
	match id:
		"batterylab":
			for b in BattPresets.builtins():
				var bd: Dictionary = b
				out.append({"id": str(bd["id"]), "label": str(bd["label"]), "blurb": str(bd.get("blurb", "")),
					"spec": BankSpec.of_pack(bd["spec"] as Dictionary, 1, 1, str(bd["label"])),
					"alias": str(bd.get("library_label", "")), "price_usd": float(bd.get("price_usd", 0.0))})
		"ctrllab":
			for s in CtrlPresets.builtins():
				var sd: Dictionary = s
				out.append({"id": str(sd["id"]), "label": str(sd.get("name", sd["id"])),
					"blurb": CtrlPresets.size_line(sd), "spec": sd, "alias": str(sd.get("library", ""))})
		"pv_module":
			for e in PvLabCatalog.all():
				var ed: Dictionary = e
				out.append({"id": str(ed["id"]), "label": PvLabCatalog.label(ed), "blurb": PvLabCatalog.shop_line(ed),
					"spec": _one_module_array(PvLabCatalog.module_spec(ed), PvLabCatalog.label(ed))})
		"pvlab":
			out = _norm(PvLabPresets.builtins())
		"windlab":
			out = _norm(WindLabPresets.builtins())
		"peltonlab":
			out = _norm(PeltonLabPresets.builtins())
		"csplab":
			out = _norm(CspLabPresets.builtins())
		"tclab":
			out = _norm(TcPresets.builtins())
		"gantrylab":
			out = _norm(GantryLabPresets.builtins())
		"esplab":
			out = _norm(EspPresets.builtins())
		"netlab":
			for r in NetCatalog.all():
				var rd: Dictionary = r
				if str(rd.get("id", "")) == "this_computer" or str(rd.get("class", "")) == "board" \
						or bool(rd.get("antenna_only", false)):
					continue
				var nspec := NetSpec.empty()
				var uid := NetSpec.add_device(nspec, str(rd["id"]))
				out.append({"id": str(rd["id"]), "label": str(rd.get("name", rd["id"])),
					"blurb": "%s %s" % [str(rd.get("brand", "")), str(rd.get("class", ""))],
					"spec": NetPlace.device_record(nspec, uid)})
		"displaylab":
			# Screens and projectors; the rigs are studies, not library entries.
			for r in DisplayCatalog.all():
				var dr: Dictionary = r
				if str(dr["id"]) == "proj_ref_030":
					continue
				var dspec := DisplaySpec.resolve(dr["spec"] as Dictionary)
				out.append({"id": str(dr["id"]), "label": str(dr["name"]),
					"blurb": "%s · %s W (estimated)" % [str(dr.get("group", "")), UiText.thousands(roundi(float(dspec.get("sheet_w", 0.0))))],
					"spec": dspec, "alias": str(dr.get("alias", ""))})
		"vinelab":
			# The library's vining-crop plant presets: each is a design here.
			for p in ComponentPresets.PLANTS:
				var vp: Dictionary = (p as Dictionary).get("specs", {}) as Dictionary
				if not vp.has("vine_crop") or not (vp.get("trellis_spec") is Dictionary):
					continue
				var vts: Dictionary = vp["trellis_spec"]
				var vlbl := str((p as Dictionary).get("label", ""))
				out.append({"id": "%s_%s" % [str(vts.get("crop", "")), str(vts.get("form", ""))], "label": vlbl,
					"blurb": "%s on a %s" % [VineCrops.label(str(vts.get("crop", ""))),
						str(TrellisForms.LABELS.get(str(vts.get("form", "")), "")).to_lower()],
					"spec": vts.duplicate(true), "alias": vlbl})
		"farmbotlab":
			var fb: Dictionary = FarmBotPresets.builtins()
			for k in fb:
				out.append({"id": str(k), "label": str((fb[k] as Dictionary).get("name", UiText.from_id(str(k)))),
					"blurb": "", "spec": fb[k]})
		"greenhouse":
			out = _norm(GreenhousePresets.builtins())
		"earthship":
			out = _norm(EarthshipPresets.builtins())
		"vehiclelab":
			out = _norm(VehiclePresets.builtins())
		"domelab":
			out = _norm(DomeLabPresets.builtins())
		"toroidlab":
			out = _norm(ToroidLabPresets.builtins())
		"pallet_rack":
			out = _norm(PalletRackBuilder.design_presets())
		"building":
			out = _norm(BuildingPresets.builtins())
		"flatpack":
			out = _norm(FlatpackPresets.builtins())
		"intermodal":
			for t in IntermodalUnits.templates():
				var td: Dictionary = t
				out.append({"id": str(td["id"]), "label": str(td.get("label", td["id"])),
					"blurb": str(td.get("notes", "")),
					"spec": {"template": str(td["id"]), "params": IntermodalUnits.defaults(str(td["id"]))}})
		"spaces":
			for ty in SpaceDesign.GALLERY_BY_TYPE:
				for pid in (SpaceDesign.GALLERY_BY_TYPE[ty] as Array):
					var sp := SpaceDesign.preset(str(pid))
					if sp.is_empty():
						continue
					out.append({"id": str(pid), "label": str(sp.get("name", UiText.from_id(str(pid)))),
						"blurb": UiText.from_id(str(ty)), "spec": sp,
						"model": str(SPACE_MODELS.get(str(ty), "space_room"))})
		"linkage":
			for f in _linkage_files():
				var cfg := _read_json(LINKAGE_DIR + f)
				if cfg.is_empty():
					continue
				var nm := str(cfg.get("name", cfg.get("designName", "")))
				if nm.is_empty():
					nm = UiText.from_id(f.get_basename())
				out.append({"id": f.get_basename(), "label": nm, "blurb": "", "spec": cfg})
	_builtin_cache[id] = out
	return out


## The player's own designs, in the same shape (newest file first is not
## known; library order).
static func library(id: String) -> Array:
	var out: Array = []
	var raw: Variant = null
	match id:
		"batterylab":
			var lib: Dictionary = BattPresets.load_library()
			for k in lib:
				out.append({"id": str(k), "label": str((lib[k] as Dictionary).get("name", k)),
					"blurb": "", "spec": BankSpec.of_pack(lib[k] as Dictionary, 1, 1)})
			return out
		"ctrllab":
			raw = CtrlPresets.load_library()
		"pvlab":
			raw = PvLabPresets.load_library().get("designs", PvLabPresets.load_library())
		"windlab":
			raw = WindLabPresets.load_library()
		"peltonlab":
			raw = PeltonLabPresets.load_library()
		"csplab":
			raw = CspLabPresets.load_library()
		"tclab":
			raw = TcPresets.load_library()
		"gantrylab":
			raw = GantryLabPresets.load_library()
		"esplab":
			raw = EspPresets.load_library()
		"displaylab":
			var dlib := _read_json("user://displaylab_library.json")
			for de in dlib.get("designs", []) as Array:
				if de is Dictionary and str((de as Dictionary).get("kind", "")) == "display" \
						and (de as Dictionary).get("spec") is Dictionary:
					var dd: Dictionary = de
					out.append({"id": str(dd.get("id", "")), "label": str(dd.get("name", dd.get("id", ""))),
						"blurb": "", "spec": DisplaySpec.resolve(dd["spec"] as Dictionary)})
			return out
		"vinelab":
			for ve in VineTrellis.load_library():
				var vd: Dictionary = ve
				out.append({"id": str(vd.get("id", "")), "label": str(vd.get("name", vd.get("id", ""))),
					"blurb": "", "spec": vd.get("spec", {})})
			return out
		"farmbotlab":
			raw = FarmBotPresets.load_library()
		"greenhouse":
			raw = GreenhousePresets.load_library()
		"earthship":
			raw = EarthshipPresets.load_library()
		"vehiclelab":
			raw = VehiclePresets.load_library()
		"domelab":
			raw = DomeLabPresets.load_library()
		"toroidlab":
			raw = ToroidLabPresets.load_library()
		"flatpack":
			raw = FlatpackPresets.load_library()
		"intermodal":
			for u in IntermodalUnits.load_library():
				var ud: Dictionary = u
				out.append({"id": str(ud.get("id", "")), "label": str(ud.get("label", "")), "blurb": "",
					"spec": {"unit_id": str(ud.get("id", "")), "template": str(ud.get("template", "")),
						"params": ud.get("params", {}), "label": str(ud.get("label", ""))}})
			return out
	return _norm_any(raw)


## Built-in and library entries for one designer; library entries carry
## `yours: true`.
static func presets(id: String) -> Array:
	var out: Array = builtins(id).duplicate()
	for e in library(id):
		var d: Dictionary = (e as Dictionary).duplicate()
		d["yours"] = true
		out.append(d)
	return out


static func clear_cache() -> void:
	_builtin_cache.clear()


# ---------------------------------------------------------------------------
# What a design becomes
# ---------------------------------------------------------------------------

## The model id a preset entry is drawn with.
static func model_of(id: String, entry: Dictionary = {}) -> String:
	var m := str(entry.get("model", ""))
	return m if not m.is_empty() else str(info(id).get("model", ""))


## The record / instantiate extras for a design: {record key: spec} plus the
## few designers whose model reads a second key.
static func model_extras(id: String, spec: Dictionary, entry: Dictionary = {}) -> Dictionary:
	var key := str(info(id).get("key", ""))
	if key.is_empty():
		return {}
	var ex := {key: spec}
	if id == "spaces":
		var ty := str(spec.get("type", ""))
		if ty == "shower":
			ex["shower_spec"] = SpaceDesign.builder_spec(spec)
		elif ty == "restroom":
			ex["toilet_spec"] = SpaceDesign.builder_spec(spec)
	return ex


## The 3D model of a design (ModelCatalog's own dispatch).
static func build(id: String, spec: Dictionary, entry: Dictionary = {}) -> Node3D:
	return ModelCatalog.instantiate(model_of(id, entry), model_extras(id, spec, entry))


## The graph preset a design adds ({type, label, icon, specs}), or {} for a
## place-first system. Specs always carry model_id, the record key and
## design_ref {designer, preset_id}.
static func graph_preset(id: String, entry: Dictionary) -> Dictionary:
	var spec: Dictionary = entry.get("spec", {}) as Dictionary
	var label := str(entry.get("label", ""))
	var row := info(id)
	var p := {}
	match id:
		"ctrllab":
			var d := CtrlDesign.solve(spec)
			var g := CtrlDesign.graph_specs(d)
			g["controller_spec"] = CtrlSpec.resolve(spec)
			g["controller_preset"] = str(spec.get("id", entry.get("id", "")))
			p = {"type": "controller", "specs": g, "handles": CtrlDesign.graph_handles(d)}
		"batterylab":
			var bd := BankDesign.solve(spec)
			var g2 := BankDesign.graph_specs(bd)
			# One pack: what the pack costs, not a bank's fuse and cables.
			if int(bd.get("series", 1)) * int(bd.get("parallel", 1)) == 1:
				var pg := BattDesign.graph_specs(bd["pack"] as Dictionary)
				g2["cost"] = float(entry.get("price_usd", pg.get("cost", g2.get("cost", 0.0))))
			g2["battery_bank_spec"] = BankSpec.resolve(spec)
			g2["battery_preset"] = str(entry.get("id", ""))
			p = {"type": "battery", "specs": g2}
		"pv_module":
			var arr: Dictionary = spec
			var g3 := PvLabModule.graph_specs(arr.get("module", {}) as Dictionary)
			g3["pvlab_spec"] = arr
			p = {"type": "panel", "specs": g3}
		"windlab":
			p = ComponentPresets.designed_wind_preset(spec)
		"peltonlab":
			p = ComponentPresets.designed_pelton_preset(spec)
		"csplab":
			p = ComponentPresets.designed_csp_preset(spec)
		"farmbotlab":
			p = ComponentPresets.designed_farmbot_preset(spec)
		"gantrylab":
			var gd := GantryLabDesign.solve(spec)
			var gp: Dictionary = gd.get("graph_preset", {}) as Dictionary
			if not gp.is_empty():
				p = gp.duplicate(true)
				(p["specs"] as Dictionary)["gantry_spec"] = GantryLabSpec.to_json_safe(spec)
		"tclab":
			var binds := str(TcSpec.resolve(spec).get("binds", ""))
			if not binds.is_empty():
				var bp := ComponentPresets.find_preset_by_label(binds)
				if not bp.is_empty():
					p = bp.duplicate(true)
					(p["specs"] as Dictionary)["tc_spec"] = spec
			if p.is_empty():
				p = _structure_preset(id, entry)
		"esplab":
			var w := EspBuilder.power_w(spec)
			p = {"type": "appliance", "specs": {"name": str(EspSpec.resolve(spec).get("name", label)),
				"avg_watts": w, "max_watts": w * 1.5, "esp_spec": spec,
				"requested_state": "on", "current_state": "on"}}
		"displaylab":
			var ds := DisplaySpec.resolve(spec)
			var br := float(ds.get("brightness", 1.0))
			p = {"type": "appliance", "specs": {"name": str(ds.get("name", label)),
				"avg_watts": DisplaySpec.watts_at(ds, br), "max_watts": DisplaySpec.watts_at(ds, 1.0),
				"display_spec": ds, "requested_state": "on", "current_state": "on"}}
		"vinelab":
			var vsp := spec.duplicate(true)
			if not label.is_empty():
				vsp["name"] = label
			p = VineTrellis.graph_preset(vsp)
		"netlab":
			p = NetGraph.preset(str(entry.get("id", "")))
			if not p.is_empty():
				(p["specs"] as Dictionary)["net_device_spec"] = spec
		_:
			if str(row.get("kind", "")) == KIND_STRUCTURE:
				p = _structure_preset(id, entry)
	if p.is_empty():
		return {}
	p = p.duplicate(true)
	var sp: Dictionary = p.get("specs", {}) as Dictionary
	if not label.is_empty():
		p["label"] = label
		if str(sp.get("name", "")).is_empty() or id in ["ctrllab", "batterylab", "pv_module", "netlab", "displaylab"]:
			sp["name"] = label
	if str(p.get("icon", "")).is_empty():
		p["icon"] = str(row.get("emoji", "⚙"))
	var mid := model_of(id, entry)
	if not mid.is_empty():
		sp["model_id"] = mid
	sp["design_ref"] = {"designer": id, "preset_id": str(entry.get("id", ""))}
	p["specs"] = sp
	return p


## A structure node's preset: what the site counts about a built thing.
static func _structure_preset(id: String, entry: Dictionary) -> Dictionary:
	var spec: Dictionary = entry.get("spec", {}) as Dictionary
	var sp := {"name": str(entry.get("label", "")), "structure_kind": id}
	for k in model_extras(id, spec, entry):
		sp[k] = model_extras(id, spec, entry)[k]
	var packed := PackedSpec.for_model(model_of(id, entry))
	if packed is Dictionary and not (packed as Dictionary).is_empty():
		sp["packed_mass_kg"] = float((packed as Dictionary).get("mass_kg", -1.0))
	if id == "domelab":
		sp["sleeps"] = PlacedPropService.dome_sleepers(spec)
	return {"type": "structure", "specs": sp}


# ---------------------------------------------------------------------------
# Which designer owns a thing
# ---------------------------------------------------------------------------

## The designer for a graph node's specs ("" = none).
static func for_specs(specs: Dictionary) -> String:
	var ref: Variant = specs.get("design_ref", null)
	if ref is Dictionary and info(str((ref as Dictionary).get("designer", ""))).size() > 0:
		return str((ref as Dictionary)["designer"])
	for r in DESIGNERS:
		var rd: Dictionary = r
		var key := str(rd["key"])
		if specs.get(key) is Dictionary and not (specs[key] as Dictionary).is_empty():
			if str(rd["id"]) == "pvlab" or str(rd["id"]) == "pv_module":
				return "pvlab"
			return str(rd["id"])
	if not str(specs.get("controller_preset", "")).is_empty():
		return "ctrllab"
	if not str(specs.get("battery_preset", "")).is_empty():
		return "batterylab"
	return for_model(str(specs.get("model_id", "")))


## A designer modal's script file → its designer (DesignerShell's "Find in
## library" asks which designer it is framing).
const MODALS := {
	"batterylab_modal.gd": "batterylab", "building_builder_modal.gd": "building", "home_designer_modal.gd": "building",
	"csplab_modal.gd": "csplab", "ctrllab_modal.gd": "ctrllab", "domelab_modal.gd": "domelab",
	"earthshiplab_modal.gd": "earthship", "esplab_modal.gd": "esplab",
	"farmbotlab_modal.gd": "farmbotlab", "flatpack_designer_modal.gd": "flatpack",
	"gantrylab_modal.gd": "gantrylab", "greenhouselab_modal.gd": "greenhouse",
	"intermodal_unit_modal.gd": "intermodal", "netlab_modal.gd": "netlab",
		"displaylab_modal.gd": "displaylab", "vinelab_modal.gd": "vinelab",
	"pallet_rack_builder_modal.gd": "pallet_rack", "peltonlab_modal.gd": "peltonlab",
	"pvlab_modal.gd": "pvlab", "shower_house_modal.gd": "spaces", "spaces_modal.gd": "spaces",
	"tclab_modal.gd": "tclab", "toroidlab_modal.gd": "toroidlab", "vehiclelab_modal.gd": "vehiclelab",
	"windlab_modal.gd": "windlab", "linkage_lab_modal.gd": "linkage",
}


## The designer a node belongs to by its script (walks up its parents).
static func for_modal_node(n: Node) -> String:
	var cur := n
	while cur != null:
		var sc: Script = cur.get_script() as Script
		if sc != null:
			var f := sc.resource_path.get_file()
			if MODALS.has(f):
				return str(MODALS[f])
		cur = cur.get_parent()
	return ""


## The designer for a graph item (specs + type).
static func for_item(item: Dictionary) -> String:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var id := for_specs(specs)
	if not id.is_empty():
		return id
	match str(item.get("type", "")):
		"controller":
			return "ctrllab"
		"battery":
			return "batterylab"
		"wind":
			return "windlab"
	return ""


## The designer for a placed-prop record.
static func for_record(rec: Dictionary) -> String:
	return for_specs(rec)


static func for_model(model_id: String) -> String:
	if model_id.is_empty():
		return ""
	if model_id.begins_with("tclab_"):
		return "tclab"
	if model_id.begins_with("vehiclelab_"):
		return "vehiclelab"
	for r in DESIGNERS:
		var rd: Dictionary = r
		if str(rd["model"]) == model_id and str(rd["id"]) != "pv_module":
			return str(rd["id"])
	if model_id in SPACE_MODELS.values():
		return "spaces"
	return ""


# ---------------------------------------------------------------------------
# Opening a designer
# ---------------------------------------------------------------------------

## Open a designer. ctx: {spec, prop_id, graph_item_id}. Returns "" when it
## opened, else the reason in words.
static func open(id: String, tree: SceneTree, ctx: Dictionary = {}) -> String:
	if tree == null:
		return "No world"
	var main := tree.current_scene
	var loader: Node = main.find_child("TerrainLoader", true, false) if main != null else null
	var spec: Dictionary = ctx.get("spec", {}) as Dictionary
	var prop_id := str(ctx.get("prop_id", ""))
	match id:
		"pvlab", "pv_module":
			return _loader_call(loader, "open_pvlab", spec, prop_id)
		"domelab":
			return _loader_call(loader, "open_domelab", spec, prop_id)
		"toroidlab":
			return _loader_call(loader, "open_toroidlab", spec, prop_id)
		"gantrylab":
			return _loader_call(loader, "open_gantrylab", spec, prop_id)
		"flatpack":
			return _loader_call(loader, "open_flatpack_designer", spec, prop_id)
		"vehiclelab":
			return _loader_call(loader, "open_vehiclelab", spec, prop_id)
		"pallet_rack":
			if loader == null:
				return "The pallet rack builder needs a location map."
			if not prop_id.is_empty() and loader.has_method("open_pallet_rack_builder_for_prop"):
				loader.call("open_pallet_rack_builder_for_prop", prop_id)
			else:
				loader.call("open_pallet_rack_builder")
			return ""
		"building":
			# A house that has a floor plan opens the home designer (F-043 D7);
			# its "Exterior look…" is the Building Builder.
			if not prop_id.is_empty() and main != null:
				var brec := PlacedPropService.get_prop_record(main, prop_id)
				if HouseSync.has_plan(brec.get("building_spec", {}) as Dictionary if brec.get("building_spec") is Dictionary else {}):
					load("res://scenes/ui/house/home_designer_modal.gd").call("open_for", tree, {"prop_id": prop_id, "loader": loader})
					return ""
			if loader == null:
				return "The building designer needs a location map."
			if not prop_id.is_empty() and loader.has_method("open_building_builder_for_prop"):
				loader.call("open_building_builder_for_prop", prop_id)
			else:
				loader.call("open_building_builder", -1)
			return ""
		"linkage":
			if main == null or not main.has_method("open_linkage_lab"):
				return "Linkage Lab is not on this scene."
			if not prop_id.is_empty() and main.has_method("open_linkage_lab_for_prop"):
				main.call("open_linkage_lab_for_prop", prop_id)
			else:
				main.call("open_linkage_lab", spec)
			return ""
		"greenhouse":
			load("res://scenes/ui/greenhouselab_modal.gd").call("open", tree, ctx)
			return ""
		"earthship":
			load("res://scenes/ui/earthshiplab_modal.gd").call("open", tree, ctx)
			return ""
		"vinelab":
			load("res://scenes/ui/vinelab_modal.gd").call("open", tree, ctx)
			return ""
		"spaces":
			var opts := ctx.duplicate()
			if not spec.is_empty():
				opts["type"] = str(spec.get("type", "kitchen"))
			load("res://scenes/ui/spaces_modal.gd").call("open", tree, opts)
			return ""
		"intermodal":
			load("res://scenes/ui/intermodal_unit_modal.gd").call("open", tree, str(spec.get("template", "")))
			return ""
	var fn := {"windlab": "open_windlab", "tclab": "open_tclab", "esplab": "open_esplab",
		"netlab": "open_netlab", "batterylab": "open_batterylab", "ctrllab": "open_ctrllab",
		"farmbotlab": "open_farmbotlab", "csplab": "open_csplab", "peltonlab": "open_peltonlab",
		"displaylab": "open_displaylab"}
	if fn.has(id):
		if main == null or not main.has_method(str(fn[id])):
			return "This designer needs a world."
		var opts2 := {}
		for k in ["spec", "prop_id", "graph_item_id"]:
			if ctx.has(k) and not str(ctx[k]).is_empty():
				opts2[k] = ctx[k]
		if id == "batterylab" and opts2.has("spec"):
			opts2["bank"] = opts2["spec"]
			opts2["spec"] = (opts2["spec"] as Dictionary).get("pack", {})
		main.call(str(fn[id]), opts2)
		return ""
	return "Unknown designer"


static func _loader_call(loader: Node, fn: String, spec: Dictionary, prop_id: String) -> String:
	if loader == null:
		return "This designer needs a location map."
	if not prop_id.is_empty() and loader.has_method(fn + "_for_prop"):
		loader.call(fn + "_for_prop", prop_id)
	elif loader.has_method(fn):
		loader.call(fn, spec)
	else:
		return "This designer is not on this scene."
	return ""


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

## A single module on a 1 × 1 array: what a solar panel row draws.
static func _one_module_array(module: Dictionary, label: String) -> Dictionary:
	var s := PvLabSpec.default_spec()
	s["name"] = label
	s["module"] = module
	var a: Dictionary = (s.get("array", {}) as Dictionary).duplicate(true)
	a["rows"] = 1
	a["cols"] = 1
	a["stack"] = 1
	s["array"] = a
	return s


static func _norm(arr: Array) -> Array:
	var out: Array = []
	for e in arr:
		if not (e is Dictionary):
			continue
		var d: Dictionary = e
		var spec: Dictionary = d.get("spec", {}) as Dictionary
		var lbl := str(d.get("label", d.get("name", spec.get("name", ""))))
		if lbl.is_empty():
			lbl = UiText.from_id(str(d.get("id", "")))
		out.append({"id": str(d.get("id", "")), "label": lbl, "blurb": str(d.get("blurb", "")), "spec": spec})
	return out


## A library file's contents, whichever of the shapes it uses: an Array of
## {id, name|label, spec}, or a Dictionary id → spec.
static func _norm_any(raw: Variant) -> Array:
	if raw is Array:
		return _norm(raw as Array)
	var out: Array = []
	if raw is Dictionary:
		for k in (raw as Dictionary):
			var v: Variant = (raw as Dictionary)[k]
			if not (v is Dictionary):
				continue
			var vd: Dictionary = v
			var spec: Dictionary = vd.get("spec", vd) as Dictionary if vd.get("spec") is Dictionary else vd
			out.append({"id": str(k), "label": str(vd.get("name", vd.get("label", spec.get("name", k)))),
				"blurb": "", "spec": spec})
	return out


static func _linkage_files() -> Array:
	var out: Array = []
	var dir := DirAccess.open(LINKAGE_DIR)
	if dir == null:
		return out
	for f in dir.get_files():
		var n := str(f).trim_suffix(".remap").trim_suffix(".import")
		if n.ends_with(".json") and not out.has(n):
			out.append(n)
	out.sort()
	return out


static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return v if v is Dictionary else {}
