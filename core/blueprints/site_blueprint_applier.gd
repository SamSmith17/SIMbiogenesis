class_name SiteBlueprintApplier
extends RefCounted

## The minimal first cut of the site blueprint (F-041 P3): the parts of a
## "design + world block" that put a camp's vehicles, gate, cargo container,
## kits and arrive -> deploy schedule INTO a loaded world. They lived in
## tools/fixes/closed_loop_world.gd, which is dev-only (tools/ is not in a
## release); the first arrival needs them in the shipped game, so they are
## here once and closed_loop_world.gd calls them. P15 adds the twins, PV, props
## and chores on top.
##
## Positions in the world block are metres east / south of the site marker.
## Every prop it places carries `tag` (a record key = true) and `extra`'s keys,
## so a rebuild can find and remove them.

const Site := preload("res://core/simkit/simkit_site.gd")

var main: Node
var sgv: Node
var loader: Node
var model: GraphModel
var centre := Vector2.ZERO
var tag := "sysdesign"
## Extra record keys stamped on every prop placed (the first arrival marks its
## props `first_arrival: true`).
var extra: Dictionary = {}
var ids := {}
var notes: Array = []
## [{pid, x, z, yaw, stow, [truck]}]: what the crew builds; each starts as a kit.
var kits: Array = []


func setup(p_main: Node, p_tag: String = "sysdesign", p_extra: Dictionary = {}) -> bool:
	main = p_main
	tag = p_tag
	extra = p_extra.duplicate(true)
	sgv = ServiceLocator.graph()
	loader = main.find_child("TerrainLoader", true, false) if main != null else null
	if sgv == null or loader == null:
		return false
	model = sgv.get("model")
	centre = SiteCentre.xz(main)
	return model != null


func frames(n: int) -> void:
	for i in n:
		await main.get_tree().process_frame


func at(a: Variant) -> Vector2:
	var arr: Array = a
	return centre + Vector2(float(arr[0]), float(arr[1]))


## The record keys a placed prop of this blueprint carries.
func stamp(more: Dictionary = {}) -> Dictionary:
	var out := {tag: true}
	out.merge(extra, true)
	out.merge(more, true)
	return out


## Remove what an earlier run of this tag placed (and the gate, and every
## tagged space): a clean slate for a rebuild.
func remove_earlier_build() -> int:
	var gone := 0
	for r in (loader.call("placed_prop_records") as Array).duplicate():
		var rec: Dictionary = r
		if bool(rec.get(tag, false)) or str(rec.get("model_id", "")) == SiteGateBuilder.MODEL_ID:
			if bool(loader.call("delete_prop_by_id", str(rec.get("id", "")))):
				gone += 1
	var reg: Object = loader.get("npc_spaces")
	if reg != null:
		for s in (reg.get("spaces") as Array).duplicate():
			reg.call("remove_space", str((s as Dictionary).get("id", "")))
	return gone


## The site gate (world.gate: {at, yaw}).
func place_gate(world: Dictionary) -> void:
	var gate: Dictionary = world.get("gate", {})
	var g := at(gate.get("at", [0, 110]))
	loader.call("set_site_gate_here", g.x, g.y, float(gate.get("yaw", 0.0)))


## The vehicles (world.vehicles: [{preset | spec, at, yaw}]); `spec` is a
## ready vehicle spec (a cargo truck), `preset` a VehiclePresets id. Returns
## their prop ids in order ("" for one that was not placed).
func place_vehicles(world: Dictionary) -> Array:
	var out: Array = []
	for v: Dictionary in (world.get("vehicles", []) as Array):
		var p := at(v.get("at", [0, 0]))
		var spec: Dictionary = (v["spec"] as Dictionary).duplicate(true) if v.get("spec") is Dictionary \
			else VehicleSpec.to_json_safe(VehiclePresets.builtin(str(v.get("preset", "van"))))
		var vid := PlacedPropService.place_prepped_at(main, VehicleBuilder.MODEL_ID, {"record_extra":
			stamp({"vehicle_spec": spec, "collision_enabled": true})}, p.x, p.y, float(v.get("yaw", 0.0)))
		if vid.is_empty():
			notes.append("vehicle %s was not placed" % str(v.get("preset", v.get("name", ""))))
		out.append(vid)
		await frames(3)
	return out


## The cargo container (world.container: {at, yaw}); "" when there is none.
func place_container(world: Dictionary) -> String:
	var container_id := ""
	if world.has("container"):
		var c: Dictionary = world["container"]
		var cp := at(c.get("at", [0, 0]))
		var cr := PlacedPropService.place_model_at_xz(main, "cargo_container", cp.x, cp.y,
			stamp({"yaw": float(c.get("yaw", 0.0))}))
		container_id = str(cr.get("prop_id", ""))
	await frames(5)
	return container_id


## Everything the crew builds starts as a kit: packed where it will stand, or
## stowed in a host (the container, a truck) with its home remembered. A kit
## with a `truck` index stows in hosts[truck]; else in `container_id`.
## Returns how many were stowed.
func pack_and_stow_kits(container_id: String, hosts: Array = []) -> int:
	var stowed := 0
	for k: Dictionary in kits:
		var pid := str(k["pid"])
		# A linkage frame folds first (its stow sweep is the packing): wait for
		# the record to say so (a coroutine reached through call() is not awaited).
		loader.call("set_prop_packed", pid, true)
		if str(PlacedPropService.get_prop_record(main, pid).get("model_id", "")) == LinkageStructureBuilder.MODEL_ID:
			for i in 600:
				if bool(PlacedPropService.get_prop_record(main, pid).get("packed", false)):
					break
				await main.get_tree().process_frame
		PlacedPropService.update_prop_record(main, pid, {"deploy_home": {
			"x": float(k["x"]), "z": float(k["z"]), "yaw": float(k["yaw"]), "y_offset": 0.0}}, false)
		if bool(k.get("stow", false)):
			var host := container_id
			if k.has("truck") and int(k["truck"]) >= 0 and int(k["truck"]) < hosts.size():
				host = str(hosts[int(k["truck"])])
			if not host.is_empty():
				if bool(loader.call("stow_prop_in", pid, host)):
					stowed += 1
				else:
					notes.append("%s did not fit its truck: it waits at its place" % pid)
	await frames(10)
	return stowed


## Tag the people's area spaces from the design's `spaces` list (bridge needed).
func tag_spaces(bridge: Object, design: Dictionary, skip_types: Array = []) -> int:
	var d := {"spaces": []}
	for s: Dictionary in (design.get("spaces", []) as Array):
		if not (str(s.get("type", "")) in skip_types):
			(d["spaces"] as Array).append(s)
	var n := Site.tag_spaces(main, bridge, d, ids) if bridge != null else 0
	loader.call("save_npc_spaces")
	return n


## ARRIVE at `arrive_h`, DEPLOY `gap_h` after the last vehicle parks. Returns
## {arrive_h, last_park, deploy_h}. The vehicles must be placed.
func schedule_arrive_deploy(vehicle_ids: Array, arrive_h: float, gap_h: float = 0.25,
		spacing_h: float = 0.0) -> Dictionary:
	var sd: Object = sgv.call("site_deploy")
	sd.call("add_event", SiteDeploySchedule.ACTION_ARRIVE, arrive_h)
	# A convoy: the vehicles set off `spacing_h` apart (0 = the default gap).
	if spacing_h > 0.0 and sd.has_method("set_drive_spacing"):
		sd.call("set_drive_spacing", SiteDeploySchedule.ACTION_ARRIVE, spacing_h)
	# The director writes each vehicle's arrival on its own tick: wait for them
	# all (a handful of frames; at most ~1.5 s) before reading the park hours.
	for i in 90:
		await main.get_tree().process_frame
		var all_set := true
		for vid in vehicle_ids:
			if str(vid).is_empty():
				continue
			if not (PlacedPropService.get_prop_record(main, str(vid)).get("arrival") is Dictionary):
				all_set = false
				break
		if all_set and i >= 4:
			break
	var last_park := arrive_h
	for vid in vehicle_ids:
		var rec := PlacedPropService.get_prop_record(main, str(vid))
		if rec.get("arrival") is Dictionary:
			# The crew is here (a street vehicle at its drop-off, still loaded):
			# the DEPLOY's carry rows take the crates from where it stands.
			last_park = maxf(last_park, float(VehicleDrive.here_h(rec["arrival"])))
	var deploy_h := last_park + gap_h
	sd.call("add_event", SiteDeploySchedule.ACTION_DEPLOY, deploy_h)
	return {"arrive_h": arrive_h, "last_park": last_park, "deploy_h": deploy_h}


## Labour is the crew's (the ledger is only the meter), saved with the world.
func set_crew_labour() -> void:
	var ledger: Object = loader.call("get_chore_ledger")
	if ledger == null:
		return
	ledger.set("infinite_labor", false)
	ledger.set("chore_hours_available", 0.0)
	loader.call("save_chore_ledger")
