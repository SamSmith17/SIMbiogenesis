extends RefCounted
## Why the first arrival's crates do not go into the truck (F-041 P3).
## RunScript, sandbox only:
##   tools\harness.ps1 -World walton -RunScript res://tools/diag/first_arrival_stow_probe.gd -Label fa_stow
## Runs FirstArrival.begin, then for every kit prints the host it was meant
## for, the host's bay, host_ready, the crate's packed spec and what
## VehicleCargo.restow_patches says about it alone.


func _wait(tree: SceneTree, secs: float) -> void:
	await tree.create_timer(secs, true, false, true).timeout


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var t0 := Time.get_ticks_msec()
	while not bool(loader.get("load_completed")) and Time.get_ticks_msec() - t0 < 600000:
		await _wait(tree, 1.0)
	var res: Dictionary = await FirstArrival.begin(main, {"season": "spring", "force": true})
	print("fastow: begin ok=%s stowed=%s trucks=%s" % [str(res.get("ok")), str(res.get("stowed")), str(res.get("trucks"))])
	var now := float(main.call("get_absolute_hours"))
	for vid in res.get("vehicles", []):
		var v := PlacedPropService.get_prop_record(main, str(vid))
		var spec: Variant = v.get("vehicle_spec", {})
		var body := str((spec as Dictionary).get("body_id", "")) if spec is Dictionary else "?"
		var chassis := str((spec as Dictionary).get("chassis_id", "")) if spec is Dictionary else "?"
		var bay := VehicleCargo.host_bay(v)
		print("fastow: vehicle %s %s/%s packed=%s arrival=%s ready(now)=%s ready(nan)=%s bay=%s" % [str(vid),
			chassis, body, str(v.get("packed", false)), str(v.has("arrival")),
			str(VehicleCargo.host_ready(v, now)), str(VehicleCargo.host_ready(v)),
			str(bay.get("interior", bay)).left(160)])
	for k in res.get("kits", []):
		var kd := k as Dictionary
		var rec := PlacedPropService.get_prop_record(main, str(kd["pid"]))
		var ps: Dictionary = PlacedPropRuntime.packed_spec_for_record(rec)
		var hosts: Array = res.get("vehicles", [])
		var ti := int(kd.get("truck", -1))
		print("fastow: kit %s model %s truck_idx %d packed=%s stowed_in=%s spec dims=%s kg=%s" % [str(kd["pid"]),
			str(rec.get("model_id", "")), ti, str(rec.get("packed", false)), str(rec.get("stowed_in", "")),
			str(ps.get("dims_m", ps.get("dims", "?"))), str(ps.get("mass_kg", "?"))])
		for vid in hosts:
			var hrec := PlacedPropService.get_prop_record(main, str(vid))
			var r := VehicleCargo.restow_patches(hrec, [{"id": str(kd["pid"]), "spec": ps}])
			print("fastow:   into %s alone: left=%s" % [str(vid), str(r.get("left", []))])
	# The frame: what its record and its fold runtime say, then pack it again
	# and watch.
	var fid := ""
	for k in res.get("kits", []):
		var r0 := PlacedPropService.get_prop_record(main, str((k as Dictionary)["pid"]))
		if str(r0.get("model_id", "")) == LinkageStructureBuilder.MODEL_ID:
			fid = str(r0.get("id", ""))
	if not fid.is_empty():
		for i in 40:
			var rf := PlacedPropService.get_prop_record(main, fid)
			var prop := PlacedPropRuntime.find_by_prop_id(main, fid)
			var dep: Node = prop.get_node_or_null("LinkageDeployRuntime") if prop != null else null
			print("fastow: frame t=%.1f packed=%s deployed=%s fold=%s build_state=%s run=%s dep=%s animating=%s is_deployed=%s" % [
				i * 0.5, str(rf.get("packed", false)), str(rf.get("linkage_deployed", "?")),
				str(rf.get("linkage_fold_deg", "?")), str(rf.has("build_state")), str(rf.has("build_run")),
				str(dep != null), str(dep.call("is_animating")) if dep != null else "-",
				str(dep.call("is_deployed")) if dep != null else "-"])
			if i == 2:
				loader.call("set_prop_packed", fid, true)
			await _wait(tree, 0.5)
	return {"ok": true}
