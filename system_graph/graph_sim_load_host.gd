class_name GraphSimLoadHost
extends Node
## Manages GraphSimLoad child nodes for every non-virtual load item in the
## associated GraphModel. Runs on setup() and whenever the model changes,
## so library-spawned appliance / acload / processor items become first-class
## power consumers (enabling SceneNodeAction-based automations to fire).

const GraphSimLoadScript := preload("res://system_graph/graph_sim_load.gd")

const LOAD_TYPES := ["appliance", "acload", "processor", "resource"]

var _model: RefCounted = null
## item_id → GraphSimLoad (Node child of this host).
var _loads: Dictionary = {}
## Reentrancy guard — `_sync_all` mutates the model (device_path / specs),
## which in turn fires model.changed. The guard prevents feedback loops.
var _syncing: bool = false
## While true (sim bulk tick), telemetry `update_item` storms are coalesced
## into one `_sync_existing_loads` at end_bulk_sync() instead of a full
## `_sync_all` per write.
var _bulk_suppress: bool = false
var _pending_telemetry_sync: bool = false
## A living vehicle's loads run off its OWN house battery (the view steps it,
## SystemGraphView._tick_vehicle_power): vehicle scope id -> AC up. A proxy in
## one of these scopes never takes the site inverter's state.
var _vehicle_ac: Dictionary = {}
var _site_ac: bool = true
## F-021 Phase 2: a load wired to the battery on its DC terminals runs off the
## bank, not the inverter: item id -> power up (its controller load terminal
## not cut off). The view sets it (set_dc_power); such a proxy never takes
## the inverter's state.
var _dc_power: Dictionary = {}
## F-061: a house with its own service decides each of its loads' power (its circuit
## live or not): item id -> AC up. Such a proxy never takes the site inverter's state.
var _house_ac: Dictionary = {}


func setup(model: RefCounted) -> void:
	_model = model
	if _model != null and _model.has_signal("changed"):
		if not _model.changed.is_connected(_on_model_changed):
			_model.changed.connect(_on_model_changed)
	_sync_all()
	call_deferred("_hook_ac_bus")


## The AC bus is heard ONCE here and fanned out to every proxy (see
## GraphSimLoad._connect_to_power_system for why).
func _hook_ac_bus() -> void:
	var apb := get_node_or_null("/root/AcPowerBus")
	if apb == null or not apb.has_signal("power_availability_changed"):
		return
	var cb := Callable(self, "fan_ac_available")
	if not apb.power_availability_changed.is_connected(cb):
		apb.power_availability_changed.connect(cb)
	fan_ac_available(bool(apb.get("power_available")))


## Hand every proxy the inverter's state inside ONE bulk write: the owning
## view coalesces the model changes into one telemetry / SolarUI refresh.
func fan_ac_available(available: bool) -> void:
	_site_ac = available
	_fan(func(item_id: String) -> Variant:
		if _dc_power.has(item_id) or _house_ac.has(item_id):
			return null
		return null if _vehicle_scope_of(item_id) != "" else available)


## A house's loads: {item id: AC up}. Only the proxies whose power moved are touched.
func set_house_ac(map: Dictionary) -> void:
	var changed: Array = []
	for id: String in map.keys():
		if not _house_ac.has(id) or bool(_house_ac[id]) != bool(map[id]):
			changed.append(id)
	for id: String in _house_ac.keys():
		if not map.has(id):
			changed.append(id)
	_house_ac = map.duplicate()
	if changed.is_empty():
		return
	_fan(func(item_id: String) -> Variant:
		return ac_for(item_id) if changed.has(item_id) else null)


## The DC loads' power: {item id: up}. Items no longer listed go back to the
## AC they are on; only the proxies whose power moved are touched.
func set_dc_power(map: Dictionary) -> void:
	var changed: Array = []
	for id: String in map.keys():
		if not _dc_power.has(id) or bool(_dc_power[id]) != bool(map[id]):
			changed.append(id)
	for id: String in _dc_power.keys():
		if not map.has(id):
			changed.append(id)
	_dc_power = map.duplicate()
	if changed.is_empty():
		return
	_fan(func(item_id: String) -> Variant:
		return ac_for(item_id) if changed.has(item_id) else null)


## The view's vehicle power step: each vehicle scope's AC. Only the proxies
## whose AC actually moved are touched, in one bulk write.
func set_vehicle_ac(scope_ac: Dictionary) -> void:
	var changed := false
	for s: String in scope_ac.keys():
		if not _vehicle_ac.has(s) or bool(_vehicle_ac[s]) != bool(scope_ac[s]):
			changed = true
			break
	if not changed:
		for s: String in _vehicle_ac.keys():
			if not scope_ac.has(s):
				changed = true
				break
	_vehicle_ac = scope_ac.duplicate()
	if not changed:
		return
	_fan(func(item_id: String) -> Variant:
		var s := _vehicle_scope_of(item_id)
		return null if s == "" else bool(_vehicle_ac.get(s, true)))


## The AC a proxy runs on: its vehicle's when it is in one, else the site's.
func ac_for(item_id: String) -> bool:
	if _dc_power.has(item_id):
		return bool(_dc_power[item_id])
	if not _house_ac.is_empty() and _house_ac.has(item_id):
		return bool(_house_ac[item_id])
	var s := _vehicle_scope_of(item_id)
	return bool(_vehicle_ac.get(s, true)) if s != "" else _site_ac


func _vehicle_scope_of(item_id: String) -> String:
	if _vehicle_ac.is_empty() or _model == null:
		return ""
	var it: Dictionary = _model.call("get_item", item_id)
	var s := str(it.get("scope_id", "root"))
	if _vehicle_ac.has(s):
		return s
	# A load in a group nested inside the vehicle: its island's top scope.
	if _model is GraphModel:
		var isl := str(GraphSystems.island_scopes(_model as GraphModel).get(s, ""))
		if not isl.is_empty():
			var cs := str((_model as GraphModel).get_item(isl).get("child_scope_id", ""))
			if _vehicle_ac.has(cs):
				return cs
	return ""


## Hand each proxy the AC `pick` gives it (null = leave it) inside ONE bulk
## write: the owning view coalesces the model changes into one refresh.
func _fan(pick: Callable) -> void:
	var view := get_parent()
	var bulk_ok := view != null and "_sim_bulk_update" in view
	var was_bulk := bool(view.get("_sim_bulk_update")) if bulk_ok else false
	if bulk_ok:
		view.set("_sim_bulk_update", true)
	begin_bulk_sync()
	for id_v in _loads.keys():
		var node_v: Variant = _loads[id_v]
		if node_v != null and is_instance_valid(node_v) and (node_v as Node).get_parent() == self and (node_v as Node).has_method("_on_power_availability_changed"):
			var v: Variant = pick.call(str(id_v))
			if v != null:
				(node_v as Node).call("_on_power_availability_changed", bool(v))
	end_bulk_sync()
	if bulk_ok:
		view.set("_sim_bulk_update", was_bulk)
		if not was_bulk and view.has_method("_flush_sim_bulk_update"):
			view.call("_flush_sim_bulk_update")


func teardown() -> void:
	if _model != null and _model.has_signal("changed"):
		if _model.changed.is_connected(_on_model_changed):
			_model.changed.disconnect(_on_model_changed)
	for load_id: String in _loads.keys().duplicate():
		_remove_load(load_id)
	_loads.clear()
	_model = null


func begin_bulk_sync() -> void:
	_bulk_suppress = true


func end_bulk_sync() -> void:
	_bulk_suppress = false
	if _pending_telemetry_sync:
		_pending_telemetry_sync = false
		_sync_existing_loads()


func _on_model_changed(reason: String) -> void:
	if _syncing:
		return
	# Telemetry writes dominate sim ticks — coalesce during bulk, and outside
	# bulk only refresh known proxies (structural add/remove still full sync).
	if reason == "update_item":
		if _bulk_suppress:
			_pending_telemetry_sync = true
			return
		_sync_existing_loads()
		return
	_sync_all()


## Public entry-point used by SystemGraphView after deserialize/restore so we
## immediately recreate sim-loads for every persisted library item.
func refresh() -> void:
	_sync_all()


## Cheap path for telemetry ticks: push watts/state into already-tracked
## proxies without scanning the whole model for new load items.
func _sync_existing_loads() -> void:
	if _model == null or not ("items" in _model):
		return
	_syncing = true
	for iid: String in _loads.keys().duplicate():
		var item: Dictionary = {}
		if _model.has_method("get_item"):
			item = _model.call("get_item", iid) as Dictionary
		if item.is_empty():
			_remove_load(iid)
			continue
		if not is_load_item(item):
			_remove_load(iid)
			continue
		_ensure_load(iid, item)
	_syncing = false


## A load proxy is a CONSUMER switch. Generators (hydro turbines — processors
## with role siphon_hydro) make power and must not get one: it stamped
## "current_state: off" onto a running turbine and made the node look
## scene-linked to a plain proxy node.
static func is_load_item(item: Dictionary) -> bool:
	if item.is_empty() or bool(item.get("is_virtual", false)):
		return false
	var itype := str(item.get("type", ""))
	if not LOAD_TYPES.has(itype):
		return false
	if itype == "processor" \
			and str((item.get("specs", {}) as Dictionary).get("role", "")) == "siphon_hydro":
		return false
	return true


func is_load_on(item_id: String) -> bool:
	var node = _loads.get(item_id, null)
	if node == null or not is_instance_valid(node):
		return false
	if node.get("is_on") != null:
		return bool(node.is_on)
	return false


## The load proxy of a graph item (null = none): what a rule or a tag command
## switches.
func proxy_for(item_id: String) -> Node:
	# Untyped: assigning a freed proxy to a Node variable is itself an error.
	var node = _loads.get(item_id, null)
	return node as Node if node != null and is_instance_valid(node) else null


func has_sim_load(item_id: String) -> bool:
	var node = _loads.get(item_id, null)
	return node != null and is_instance_valid(node)


func _sync_all() -> void:
	if _model == null or not ("items" in _model):
		return
	_syncing = true
	var active_ids: Dictionary = {}
	for it: Dictionary in (_model.items as Array):
		var iid: String = str(it.get("id", ""))
		if iid.is_empty():
			continue
		if not is_load_item(it):
			continue
		active_ids[iid] = true
		_ensure_load(iid, it)
	for existing_id: String in _loads.keys().duplicate():
		if not active_ids.has(existing_id):
			_remove_load(existing_id)
	_syncing = false


func _ensure_load(iid: String, item: Dictionary) -> void:
	var specs: Dictionary = item.get("specs", {}) as Dictionary

	# Items created from the "Scene Devices" library entry mirror a scene node
	# that already contributes to the power_consumers group directly.  No proxy
	# is needed here; just keep device_path pointing at the scene node so that
	# SceneNodeAction automations can target it.
	var scene_dev_path: String = str(specs.get("scene_device_path", ""))
	if not scene_dev_path.is_empty():
		if str(item.get("device_path", "")) != scene_dev_path:
			if _model.has_method("update_item"):
				_model.call("update_item", iid, {"device_path": scene_dev_path})
		return

	var rated_w: float = float(specs.get("max_watts", specs.get("watts", 200.0)))
	var avg_w: float = float(specs.get("avg_watts", rated_w))
	# Items that have automations must start OFF so the automation manages state.
	# Restoring a stale "on" from a save would cause the load to reappear every
	# day when power becomes available, even after the user deletes the node.
	# Manually-controlled items (no automations) still restore their saved state.
	var autos: Array = specs.get("graph_automations", []) as Array
	var target_on: bool
	if not autos.is_empty():
		target_on = false
	else:
		# A load that never had a state (freshly placed) is ON — the same
		# default GraphAcLoad.demand_watts and the challenge bake use. This
		# said "off", so a newly wired appliance drew in the bake and the
		# demand sum while its own card read "○ OFF · 0 W" (bootcamp L9).
		var req_s: String = str(specs.get("requested_state", specs.get("current_state", "on"))).to_lower()
		target_on = (req_s == "on")

	# Read as Variant and validate BEFORE the typed assignment: assigning a
	# freed instance to a `Node`-typed var throws "Trying to assign invalid
	# previously freed instance" on the assignment itself, so the guard that
	# used to sit on the next line was unreachable for exactly the case it
	# existed to handle.
	var node: Node = null
	var node_v: Variant = _loads.get(iid, null)
	if node_v != null and is_instance_valid(node_v):
		node = node_v as Node
	else:
		_loads.erase(iid)

	# Side-by-side V1/V2 parity: if another host in the scene already owns a
	# sim-load for this item id, defer to it (prevents double-counting the
	# same graph-only load in solar_ui's power_consumers sum). We still keep
	# our own weak reference so teardown/refresh bookkeeping stays consistent.
	if node == null:
		var shared: Node = _find_foreign_sim_load(iid)
		if shared != null:
			_loads[iid] = shared
			var shared_path: String = str(shared.get_path())
			if str(item.get("device_path", "")) != shared_path:
				if _model.has_method("update_item"):
					_model.call("update_item", iid, {"device_path": shared_path})
			if shared.has_method("sync_from_model"):
				# Preserve runtime state for existing automation-managed nodes.
				# Only force off for newly adopted nodes (no prior state).
				var shared_target: bool = target_on
				if not autos.is_empty():
					var v: Variant = shared.get("_requested_on")
					shared_target = v != null and bool(v)
				var in_valve: bool = bool(specs.get("input_valve_open", true))
				var out_valve: bool = bool(specs.get("output_valve_open", true))
				shared.call("sync_from_model", shared_target, rated_w, avg_w, in_valve, out_valve)
			return

	var is_new_node: bool = (node == null)
	if node == null:
		node = GraphSimLoadScript.new()
		node.name = "SimLoad_%s" % iid
		node.set("item_id", iid)
		node.set("model_ref", _model)
		add_child(node)
		_loads[iid] = node

	# Always (re)set device_path on the item — NodePaths can change across
	# scene reloads, and only this host knows the current runtime path.
	var dev_path: String = str(node.get_path())
	if str(item.get("device_path", "")) != dev_path:
		if _model.has_method("update_item"):
			_model.call("update_item", iid, {"device_path": dev_path})

	# Sync live specs + state without triggering state_changed feedback.
	# New nodes with automations start OFF (automation controls the first turn-on).
	# Existing nodes with automations preserve their runtime _requested_on so that
	# an automation firing turn_on() is not immediately undone by model.changed
	# triggering _sync_all() again via _apply_state_to_model().
	if node.has_method("sync_from_model"):
		var effective_target: bool = target_on
		if not is_new_node and not autos.is_empty():
			var v: Variant = node.get("_requested_on")
			effective_target = v != null and bool(v)
		var in_valve: bool = bool(specs.get("input_valve_open", true))
		var out_valve: bool = bool(specs.get("output_valve_open", true))
		node.call("sync_from_model", effective_target, rated_w, avg_w, in_valve, out_valve)


## Look for an existing GraphSimLoad (from a sibling view / host) that already
## represents `iid`. Returns null if none exists. Walks the "power_consumers"
## group so we don't rely on a specific parent layout.
func _find_foreign_sim_load(iid: String) -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	for n: Node in tree.get_nodes_in_group("power_consumers"):
		if n == null or not is_instance_valid(n):
			continue
		if not (n.has_meta("graph_sim_load") and bool(n.get_meta("graph_sim_load"))):
			continue
		if str(n.get("item_id")) == iid:
			return n
	return null


func _remove_load(iid: String) -> void:
	if not _loads.has(iid):
		return
	var node = _loads[iid]
	_loads.erase(iid)
	# Only free sim-loads we actually own. Shared/foreign proxies (tracked for
	# device_path sync only) are freed by their owning host.
	if is_instance_valid(node) and node.get_parent() == self:
		node.queue_free()
