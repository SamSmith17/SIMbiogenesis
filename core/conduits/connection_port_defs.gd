class_name ConnectionPortDefs
extends RefCounted

## Catalog defaults + per-prop overrides for 3D connection ports on models.
## Ports are local to ModelRoot space and bind to graph handle ids.

const CATALOG_DIR := "user://models/"
const CATALOG_PREFIX := "port_defs_"
const PORT_GROUP := "connection_port"
const ANCHOR_GROUP := "conduit_anchor"
## Default stub length: port → approach waypoint along socket outward.
const DEFAULT_APPROACH_M := 0.45
const MIN_APPROACH_M := 0.05

## What a port's connection is made with, and how much straight run that
## fitting needs before a bend may start (m): a plug and its strain relief,
## a threaded adaptor, a hose barb and clamp, a tri-clamp ferrule and clamp,
## a cable gland, a bolted flange. The run solver adds the run's own bend
## radius on top.
const FITTING_STUB_M: Dictionary = {
	"plug": 0.10, "threaded": 0.15, "barb": 0.12, "triclamp": 0.20,
	"gland": 0.08, "flange": 0.25,
}
const FITTING_LABELS: Dictionary = {
	"plug": "Plug / socket", "threaded": "Threaded", "barb": "Hose barb",
	"triclamp": "Tri-clamp", "gland": "Cable gland", "flange": "Flange",
}


## The port's fitting: its own `fitting`, else a cable gland for power and
## data, else a threaded connection.
static func fitting_of(port: Dictionary) -> String:
	var f := str(port.get("fitting", ""))
	if FITTING_STUB_M.has(f):
		return f
	var pol := str(port.get("polarity", ""))
	if pol in ["resource", ""]:
		return "threaded"
	return "gland"


static func fitting_stub_m(port: Dictionary) -> float:
	return float(FITTING_STUB_M.get(fitting_of(port), 0.15))


static func catalog_path(model_id: String) -> String:
	var safe := model_id.replace("/", "_").replace(":", "_").replace("\\", "_")
	return CATALOG_DIR + CATALOG_PREFIX + safe + ".json"


static func load_catalog_ports(model_id: String) -> Array:
	if model_id.is_empty():
		return []
	var from_file := _load_catalog_file(model_id)
	if not from_file.is_empty():
		return from_file
	return default_ports_for_model(model_id)


## Parsed catalog files by model id. The conduit follow tick resolves every
## drawn run's two ports ten times a second, which used to re-read and
## re-parse this JSON each time. Cleared by save_catalog_ports.
static var _file_cache: Dictionary = {}
## Bumped whenever a port catalog changes.
static var revision: int = 0
static var _service_script: Script = null


static func invalidate_cache() -> void:
	_file_cache.clear()
	revision += 1


static func _load_catalog_file(model_id: String) -> Array:
	if _file_cache.has(model_id):
		return (_file_cache[model_id] as Array).duplicate(true)
	var out: Array = []
	var path := catalog_path(model_id)
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		if f != null:
			var text := f.get_as_text()
			f.close()
			var parsed: Variant = JSON.parse_string(text)
			if parsed is Dictionary:
				out = (parsed.get("ports", []) as Array).duplicate(true)
			elif parsed is Array:
				out = (parsed as Array).duplicate(true)
	_file_cache[model_id] = out
	return out.duplicate(true)


## Built-in inlet/outlet ports for procedural twins (catalog file may override).
static func default_ports_for_model(model_id: String, dims: Dictionary = {}) -> Array:
	if model_id.is_empty():
		return []
	if model_id == WireAccessory.MODEL_ID:
		var kind := str(dims.get("accessory_kind", "breaker"))
		var ports: Array = []
		for t in WireAccessory.terminals(kind):
			var tip: Vector3 = (t["pos"] as Vector3) * 0.001
			ports.append(make_port(str(t["handle"]), str(t["handle"]), tip, t["dir"],
				str(t["handle"]), "", "", "", 0.12))
		return _normalize_ports(ports)
	var w := maxf(float(dims.get("w_m", 1.0)), 0.2)
	var d := maxf(float(dims.get("d_m", w)), 0.2)
	var h := maxf(float(dims.get("h_m", 1.2)), 0.3)
	if TcBuilder.handles(model_id):
		var tsp: Dictionary = dims.get("tc_spec", {}) as Dictionary
		if tsp.is_empty():
			tsp = TcBuilder.spec_for_model(model_id)
		return _normalize_ports(TcDesign.connection_ports(TcDesign.solve(tsp)))
	if model_id == ModelCatalog.GENERIC_TANK_ID:
		var r := maxf(w, d) * 0.5
		return _normalize_ports([
			make_port("inlet", "Inlet",
				Vector3(0.0, h * 0.82, r * 0.92), Vector3(0, 0, 1), "input"),
			make_port("outlet", "Outlet",
				Vector3(0.0, h * 0.22, -r * 0.92), Vector3(0, 0, -1), "output"),
		])
	if model_id == ModelCatalog.GENERIC_BOX_ID:
		return _normalize_ports([
			make_port("inlet", "Inlet",
				Vector3(0.0, h * 0.7, d * 0.5), Vector3(0, 0, 1), "input"),
			make_port("outlet", "Outlet",
				Vector3(0.0, h * 0.3, -d * 0.5), Vector3(0, 0, -1), "output"),
		])
	# HomeBiogas — approximate plugs; player refines in the Connection Ports modal.
	# Outward = socket into free space (hose attaches from this side).
	if model_id == "home_biogas_2":
		return _normalize_ports([
			make_port("funnel", "Food / waste funnel",
				Vector3(0.0, 1.05, 0.15), Vector3(0, 1, 0), "res_in_0",
				"input", "food_waste", "", DEFAULT_APPROACH_M),
			make_port("water_in", "Water inlet",
				Vector3(-0.25, 0.85, 0.2), Vector3(0, 1, 0), "res_in_1",
				"input", "water", "", DEFAULT_APPROACH_M),
			make_port("biogas_tee", "Biogas outlet tee",
				Vector3(0.35, 0.95, 0.0), Vector3(1, 0, 0), "res_out_0",
				"output", "biogas", "", DEFAULT_APPROACH_M),
			make_port("effluent", "Effluent / overflow",
				Vector3(0.0, 0.35, -0.4), Vector3(0, -1, 0), "res_out_1",
				"output", "liquid_fertilizer", "", 0.5),
		])
	# Stream intake: one water outlet on the collar (+Z), preferring poly
	# penstock so plugging off it continues the run in the same pipe.
	if model_id == StreamIntakeBuilder.MODEL_ID:
		return _normalize_ports([
			make_port("intake_out", "Penstock outlet",
				Vector3(0.0, StreamIntakeBuilder.BODY_H_M * 0.34,
					StreamIntakeBuilder.DEPTH_M * 0.5 + StreamIntakeBuilder.COLLAR_LEN_M),
				Vector3(0, 0.15, 1), "output", "output", "water", "",
				DEFAULT_APPROACH_M, "poly_penstock"),
		])
	# AliExpress micro Pelton: ports MEASURED off the GLB in model-root metres
	# (the generic hydro box below would put the inlet on a face that has no
	# fitting). The penstock inlet IS the hose-barb fitting through the
	# housing wall (+X side, 0.084 m off the shaft = the pitch radius, at the
	# housing's mid height); tailwater falls out of the open housing bottom,
	# clear of the stepper generator hung underneath; DC comes off that
	# generator's flank.
	# A designed Pelton: its first nozzle's inlet, the housing's open bottom,
	# the generator's terminals — from the design itself.
	if model_id == "windlab_turbine":
		var wd := WindLabDesign.solve(dims.get("windlab_spec", {}) as Dictionary)
		var wp: Array = []
		for p in WindLabDesign.ports(wd):
			wp.append(make_port(str(p["id"]), str(p["label"]), p["pos"], p["normal"], str(p["handle"]),
				str(p["role"]), str(p["kind"]), "", DEFAULT_APPROACH_M, str(p["conduit"])))
		return _normalize_ports(wp)
	if model_id == "peltonlab_turbine":
		var pd := PeltonLabDesign.solve(dims.get("pelton_spec", {}) as Dictionary)
		var pp: Array = []
		for p in PeltonLabDesign.ports(pd):
			pp.append(make_port(str(p["id"]), str(p["label"]), p["pos"], p["normal"], str(p["handle"]),
				str(p["role"]), str(p["kind"]), "", DEFAULT_APPROACH_M, str(p["conduit"])))
		return _normalize_ports(pp)
	if model_id == "ali_pelton":
		return _normalize_ports([
			make_port("penstock_in", "Nozzle inlet (1/4\u2033 NPT barb)",
				Vector3(0.130, -0.0356, 0.084), Vector3(1, 0, 0), "res_in_0",
				"input", "water", "", DEFAULT_APPROACH_M, "poly_penstock"),
			make_port("tailrace", "Housing bottom (tailwater)",
				Vector3(-0.07, -0.076, -0.07), Vector3(-0.4, -1, -0.4),
				"res_out_0", "output", "water", "", DEFAULT_APPROACH_M),
			make_port("dc_pos", "DC +",
				Vector3(0.043, -0.12, 0.02), Vector3(1, 0, 0),
				"res_out_1_pos", "positive", "dc_electricity", "", DEFAULT_APPROACH_M),
			make_port("dc_neg", "DC \u2212",
				Vector3(0.043, -0.12, -0.02), Vector3(1, 0, 0),
				"res_out_1_neg", "negative", "dc_electricity", "", DEFAULT_APPROACH_M),
		])
	# Hydro turbines. Without these a placed turbine has NO ports at all until
	# the player authors them in the Connection Ports modal, so there is nothing
	# to attach a penstock to. Handle ids follow the preset's port order:
	# res_in_0 = water in, res_out_0 = tailrace, res_out_1_pos/neg = DC.
	# The inlet advertises poly_penstock so plug-dragging off it produces a
	# penstock rather than the generic water default (garden hose).
	if ModelCatalog.is_hydro_turbine(model_id):
		var box := _hydro_turbine_box(model_id, dims)
		var pw: float = box["w"]
		var pd: float = box["d"]
		var ph: float = box["h"]
		# Ports are anchored off the measured FOOT, not local y=0 — these GLBs
		# put their origin partway up the casing, so a naive h·frac lands above
		# the machine. Approximate plugs; the player refines them in the
		# Connection Ports modal (same contract as home_biogas_2 above).
		var foot: float = box["foot"]
		return _normalize_ports([
			make_port("penstock_in", "Penstock inlet",
				Vector3(0.0, foot + ph * 0.62, pd * 0.46), Vector3(0, 0.3, 1), "res_in_0",
				"input", "water", "", DEFAULT_APPROACH_M, "poly_penstock"),
			make_port("tailrace", "Tailrace outlet",
				Vector3(0.0, foot + ph * 0.12, -pd * 0.46), Vector3(0, -0.4, -1),
				"res_out_0", "output", "water", "", DEFAULT_APPROACH_M),
			make_port("dc_pos", "DC +",
				Vector3(pw * 0.46, foot + ph * 0.78, pd * 0.14), Vector3(1, 0.25, 0),
				"res_out_1_pos", "positive", "dc_electricity", "", DEFAULT_APPROACH_M),
			make_port("dc_neg", "DC −",
				Vector3(pw * 0.46, foot + ph * 0.78, -pd * 0.14), Vector3(1, 0.25, 0),
				"res_out_1_neg", "negative", "dc_electricity", "", DEFAULT_APPROACH_M),
		])
	return []


## Body box (w/d/h + foot offset, metres) for default hydro port placement.
## `dims` only counts when the caller actually supplied a key — the w/d/h locals
## above carry generic 1.0/1.2 fallbacks that would otherwise masquerade as a
## real measurement and scatter ports a half-metre off a 0.35 m machine.
static func _hydro_turbine_box(model_id: String, dims: Dictionary) -> Dictionary:
	if dims.has("w_m") and dims.has("d_m") and dims.has("h_m"):
		return {
			"w": maxf(float(dims["w_m"]), 0.2),
			"d": maxf(float(dims["d_m"]), 0.2),
			"h": maxf(float(dims["h_m"]), 0.3),
			"foot": float(dims.get("foot_local_y", 0.0)),
		}
	var m := ModelCatalog.mesh_metrics(model_id)
	return {
		"w": maxf(float(m.get("width", 0.4)), 0.2),
		"d": maxf(float(m.get("depth", 0.6)), 0.2),
		"h": maxf(float(m.get("unit_height", 0.4)), 0.3),
		"foot": float(m.get("foot_local_y", 0.0)),
	}


static func save_catalog_ports(model_id: String, ports: Array) -> bool:
	if model_id.is_empty():
		return false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CATALOG_DIR))
	var path := catalog_path(model_id)
	var payload := {"version": 2, "model_id": model_id, "ports": _normalize_ports(ports)}
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(payload, "\t"))
	f.close()
	invalidate_cache()
	return true


## Resolve ports for a placed prop: instance overrides win, else catalog defaults.
## `prop_record` optional — pass when available to avoid service lookups.
static func resolve_ports_for_prop(main: Node, prop_id: String, model_id: String = "",
		prop_record: Dictionary = {}) -> Array:
	var mid := model_id
	var rec: Dictionary = prop_record
	if rec.is_empty() and not prop_id.is_empty() and main != null:
		rec = _read_prop_record(main, prop_id)
	var dims: Dictionary = {}
	if not rec.is_empty():
		if mid.is_empty():
			mid = str(rec.get("model_id", ""))
		var inst: Array = rec.get("connection_ports", []) as Array
		if not inst.is_empty():
			return _normalize_ports(inst)
		# A tri-clamp assembly's ports ARE its labelled open ends.
		if TcBuilder.handles(mid):
			var tsp: Dictionary = rec.get("tc_spec", {}) as Dictionary if rec.get("tc_spec") is Dictionary else {}
			if tsp.is_empty():
				tsp = TcBuilder.spec_for_model(mid)
			return _normalize_ports(TcDesign.connection_ports(TcDesign.solve(tsp)))
		# A Controller Lab unit's ports are its terminals, one per graph handle.
		if rec.get("controller_spec") is Dictionary:
			return _normalize_ports(CtrlDesign.connection_ports(CtrlDesign.solve(rec["controller_spec"] as Dictionary)))
		# Network gear: a jack per catalog port (a cabinet: every device's).
		if rec.get("net_device_spec") is Dictionary or rec.get("net_cabinet_spec") is Dictionary:
			return _normalize_ports(NetPlace.connection_ports(rec))
		if rec.has("pelton_spec"):
			dims = {"pelton_spec": rec.get("pelton_spec", {})}
		elif rec.has("windlab_spec"):
			dims = {"windlab_spec": rec.get("windlab_spec", {})}
		elif rec.has("box_spec"):
			dims = rec.get("box_spec", {}) as Dictionary
		elif rec.has("tank_spec"):
			dims = rec.get("tank_spec", {}) as Dictionary
	var from_file := _load_catalog_file(mid)
	if not from_file.is_empty():
		return _normalize_ports(from_file)
	return default_ports_for_model(mid, dims)


## Ports for a graph item (bound prop → instance/catalog, else catalog by model_id).
static func resolve_ports_for_item(item: Dictionary, main: Node) -> Array:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var prop_id := str(specs.get("bound_prop_id", ""))
	var model_id := str(specs.get("model_id", ""))
	if not prop_id.is_empty():
		# A comms cabinet holds several graph nodes: each lands on its own jacks.
		# A house's fixtures (outlets, the panel, taps...) land on their faceplates.
		if str(specs.get("house_fixture", "")) != "":
			var hrec := _read_prop_record(main, prop_id)
			if hrec.get("building_spec") is Dictionary:
				return _normalize_ports(HouseFixtures.connection_ports(hrec, str(specs["house_fixture"])))
		if str(specs.get("net_uid", "")) != "":
			var rec := _read_prop_record(main, prop_id)
			if rec.get("net_cabinet_spec") is Dictionary:
				return _normalize_ports(NetPlace.connection_ports(rec, str(specs["net_uid"])))
		return resolve_ports_for_prop(main, prop_id, model_id)
	return _normalize_ports(load_catalog_ports(model_id))


## Soft lookup so this class_name stays compilable in headless selftests
## (PlacedPropService references MultiplayerSession autoload).
static func _read_prop_record(main: Node, prop_id: String) -> Dictionary:
	if main == null or prop_id.is_empty():
		return {}
	if _service_script == null:
		_service_script = load("res://core/placed_models/placed_prop_service.gd") as Script
	if _service_script == null:
		return {}
	return _service_script.call("get_prop_record", main, prop_id) as Dictionary


static func find_port_for_handle(ports: Array, handle_id: String) -> Dictionary:
	if handle_id.is_empty():
		return {}
	for p: Variant in ports:
		if p is Dictionary and str((p as Dictionary).get("handle_id", "")) == handle_id:
			return (p as Dictionary).duplicate(true)
	return {}


static func port_local_transform(port: Dictionary) -> Transform3D:
	var pos := Vector3(
		float(port.get("x", 0.0)),
		float(port.get("y", 0.0)),
		float(port.get("z", 0.0)))
	var n := Vector3(
		float(port.get("nx", 0.0)),
		float(port.get("ny", 1.0)),
		float(port.get("nz", 0.0)))
	if n.length_squared() < 1e-8:
		n = Vector3.UP
	else:
		n = n.normalized()
	var basis := Basis.looking_at(n, Vector3.UP if absf(n.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT)
	return Transform3D(basis, pos)


static func world_pos_for_port(port: Dictionary, model_root: Node3D) -> Vector3:
	if model_root == null or port.is_empty():
		return Vector3.INF
	var local := Vector3(
		float(port.get("x", 0.0)),
		float(port.get("y", 0.0)),
		float(port.get("z", 0.0)))
	var xf := _node_xform(model_root)
	return xf * local


static func world_normal_for_port(port: Dictionary, model_root: Node3D) -> Vector3:
	return world_outward_for_port(port, model_root)


## Socket outward in world space (into free space along the nozzle).
static func world_outward_for_port(port: Dictionary, model_root: Node3D) -> Vector3:
	if model_root == null or port.is_empty():
		return Vector3.UP
	var n := local_outward(port)
	return (_node_xform(model_root).basis * n).normalized()


static func local_outward(port: Dictionary) -> Vector3:
	var n := Vector3(
		float(port.get("nx", 0.0)),
		float(port.get("ny", 1.0)),
		float(port.get("nz", 0.0)))
	if n.length_squared() < 1e-8:
		return Vector3.UP
	return n.normalized()


static func approach_m_for_port(port: Dictionary) -> float:
	var m := float(port.get("approach_m", DEFAULT_APPROACH_M))
	if m < MIN_APPROACH_M:
		return 0.0
	return clampf(m, MIN_APPROACH_M, 2.0)


## Near-port waypoint: port + outward * approach_m (pipe arrives along −outward).
static func world_approach_point(port: Dictionary, model_root: Node3D) -> Vector3:
	var pos := world_pos_for_port(port, model_root)
	if not is_finite(pos.x):
		return Vector3.INF
	var m := approach_m_for_port(port)
	if m < MIN_APPROACH_M:
		return pos
	return pos + world_outward_for_port(port, model_root) * m


## Prefer global_transform when in-tree; otherwise compose local transforms.
static func _node_xform(node: Node3D) -> Transform3D:
	if node == null:
		return Transform3D.IDENTITY
	if node.is_inside_tree():
		return node.global_transform
	var xf := node.transform
	var p := node.get_parent()
	while p is Node3D:
		xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf


static func make_port(id: String, label: String, local_pos: Vector3, local_normal: Vector3,
		handle_id: String = "", polarity: String = "", resource_kind: String = "",
		node_path: String = "", approach_m: float = DEFAULT_APPROACH_M,
		preferred_conduit_type: String = "",
		preferred_conduit_style: Dictionary = {}) -> Dictionary:
	var n := local_normal
	if n.length_squared() < 1e-8:
		n = Vector3.UP
	else:
		n = n.normalized()
	var am := approach_m if approach_m >= MIN_APPROACH_M else DEFAULT_APPROACH_M
	var out := {
		"id": id if not id.is_empty() else _new_port_id(),
		"label": label,
		"handle_id": handle_id,
		"polarity": polarity,
		"resource_kind": resource_kind,
		"node_path": node_path,
		"x": local_pos.x,
		"y": local_pos.y,
		"z": local_pos.z,
		"nx": n.x,
		"ny": n.y,
		"nz": n.z,
		"approach_m": clampf(am, MIN_APPROACH_M, 2.0),
	}
	if not preferred_conduit_type.is_empty():
		out["preferred_conduit_type"] = preferred_conduit_type
	if not preferred_conduit_style.is_empty():
		out["preferred_conduit_style"] = preferred_conduit_style.duplicate(true)
	return out


static func normalize_ports(ports: Array) -> Array:
	return _normalize_ports(ports)


static func _normalize_ports(ports: Array) -> Array:
	var out: Array = []
	for p: Variant in ports:
		if not (p is Dictionary):
			continue
		var d: Dictionary = p as Dictionary
		var id := str(d.get("id", ""))
		if id.is_empty():
			id = _new_port_id()
		var style: Dictionary = {}
		if d.get("preferred_conduit_style", null) is Dictionary:
			style = (d.get("preferred_conduit_style", {}) as Dictionary).duplicate(true)
		var port := make_port(
			id,
			str(d.get("label", "Port")),
			Vector3(float(d.get("x", 0.0)), float(d.get("y", 0.0)), float(d.get("z", 0.0))),
			Vector3(float(d.get("nx", 0.0)), float(d.get("ny", 1.0)), float(d.get("nz", 0.0))),
			str(d.get("handle_id", "")),
			str(d.get("polarity", "")),
			str(d.get("resource_kind", "")),
			str(d.get("node_path", "")),
			float(d.get("approach_m", DEFAULT_APPROACH_M)),
			str(d.get("preferred_conduit_type", "")),
			style,
		)
		out.append(port)
	return out



static func _new_port_id() -> String:
	return "port_%d" % Time.get_ticks_usec()


## Spawn / refresh Marker3D children under a prop for each port (conduit_anchor group).
static func sync_port_markers(prop: Node3D, ports: Array) -> void:
	if prop == null:
		return
	var model := prop.get_node_or_null("ModelRoot") as Node3D
	var parent: Node3D = model if model != null else prop
	# Clear previous markers.
	for child in parent.get_children():
		if child is Node3D and (child as Node3D).is_in_group(PORT_GROUP):
			child.queue_free()
	for p: Variant in ports:
		if not (p is Dictionary):
			continue
		var d: Dictionary = p as Dictionary
		var marker := Marker3D.new()
		marker.name = "ConnPort_%s" % str(d.get("id", "x"))
		marker.add_to_group(PORT_GROUP)
		marker.add_to_group(ANCHOR_GROUP)
		marker.set_meta("port_id", str(d.get("id", "")))
		marker.set_meta("handle_id", str(d.get("handle_id", "")))
		marker.position = Vector3(
			float(d.get("x", 0.0)),
			float(d.get("y", 0.0)),
			float(d.get("z", 0.0)))
		parent.add_child(marker)


## Look up a port marker under a node by handle_id (or first port marker / conduit_anchor).
static func find_anchor_node(node: Node, handle_id: String = "") -> Node3D:
	if node == null:
		return null
	var model := node.get_node_or_null("ModelRoot") if node is Node3D else null
	var roots: Array = []
	if model != null:
		roots.append(model)
	roots.append(node)
	if not handle_id.is_empty():
		for root: Node in roots:
			for child in root.get_children():
				if child is Node3D and (child as Node3D).is_in_group(PORT_GROUP):
					if str(child.get_meta("handle_id", "")) == handle_id:
						return child as Node3D
	for root2: Node in roots:
		for child2 in root2.get_children():
			if child2 is Node3D and (child2 as Node3D).is_in_group(PORT_GROUP):
				return child2 as Node3D
	for root3: Node in roots:
		for child3 in root3.get_children():
			if child3 is Node3D and (child3 as Node3D).is_in_group(ANCHOR_GROUP):
				return child3 as Node3D
	return null
