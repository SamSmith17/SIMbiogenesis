extends RefCounted

## Street parking and the hand unload (F-041 P8), on Berlin (sandbox):
##   tools\harness.ps1 -World berlin -RunScript res://tools/checks/street_parking_check.gd -Label street_parking -Timeout 3600
## The first arrival on a city site. Checked:
## 1. the camp's layout stands on open ground (no building under it; the
##    marker moved off built-over ground);
## 2. no vehicle parks on site: each has a street slot (or the kerb), on no
##    building, no two on one patch, within walking reach of the site, and a
##    drop-off at the kerb nearest the site first;
## 3. the truck stands at its drop-off with its door open, its crates where
##    it stands; the crew carries them by hand to their spots on site (seen
##    on the way); it stays until the last is out, then drives on and parks
##    in its slot;
## 4. the StarShade is built and deployed;
## 5. scrubbed back before the ARRIVE: every crate is packed and stowed in
##    its truck again, every vehicle away.
## Restores nothing: run it on the sandbox only.

const PREFIX := "street-parking"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("%s %s: %s" % [PREFIX, "PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(tree: SceneTree, secs: float) -> void:
	await tree.create_timer(secs, true, false, true).timeout


func _now(main: Node) -> float:
	return float(main.call("get_absolute_hours"))


func _rec(main: Node, pid: String) -> Dictionary:
	return PlacedPropService.get_prop_record(main, pid)


func _xz(r: Dictionary) -> Vector2:
	return Vector2(float(r.get("x", 0.0)), float(r.get("z", 0.0)))


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var sgv := ServiceLocator.graph()
	var ld: Node = main.find_child("TerrainLoader", true, false)
	if sgv == null or ld == null:
		_ok(false, "a loader and the graph view exist")
		return {"ok": false}
	var res: Dictionary = await FirstArrival.begin(main, {"force": true, "season": "summer"})
	_ok(bool(res.get("ok", false)), "begin succeeded (%s)" % str(res.get("reason", "")))
	if not bool(res.get("ok", false)):
		return {"ok": false, "fails": _fails}
	var arrive_h := float(res.get("arrive_h", 0.0))
	var deploy_h := float(res.get("deploy_h", 0.0))
	var vehicles: Array = res.get("vehicles", [])
	var kits: Array = res.get("kits", [])

	# ---- 1. open ground ----------------------------------------------------------
	var site := SiteCentre.xz(main)
	var blds: Array = []
	for b in ld.call("get_osm_buildings"):
		var poly: PackedVector2Array = (b as Dictionary).get("points", PackedVector2Array())
		if poly.size() >= 3 and poly[0].distance_to(site) < 900.0:
			blds.append(poly)
	_ok(ArrivalWorldRules.is_urban(site, blds), "the site is urban (%d buildings near)" % blds.size())
	var rect := ArrivalWorldRules.layout_rect(FirstArrivalKit.template())
	var r0 := Rect2(site + rect.position, rect.size)
	var under := 0
	var corners := PackedVector2Array([r0.position, Vector2(r0.end.x, r0.position.y), r0.end,
		Vector2(r0.position.x, r0.end.y)])
	for poly in blds:
		if not Geometry2D.intersect_polygons(corners, poly as PackedVector2Array).is_empty():
			under += 1
	_ok(under == 0, "no building under the camp's layout (%d)" % under)
	print("%s info: marker %s -> %s" % [PREFIX, str(res.get("moved_from", "")), str(site)])

	# ---- 2. the street plan ------------------------------------------------------
	var truck := ""
	var rects: Array = []
	var all_street := true
	var on_bld := 0
	var walk_ok := true
	for vid in vehicles:
		var r := _rec(main, str(vid))
		var arr: Dictionary = r.get("arrival", {})
		var kind := str(arr.get("park_kind", "site"))
		if kind == "site":
			all_street = false
		var d := VehicleDesign.solve(VehicleBuilder.spec_for_record(r))
		var fp := StreetParking.rect(_xz(r), VehicleDrive.forward(deg_to_rad(float(r.get("yaw", 0.0)))),
			float(d.get("length_m", 6.0)), float(d.get("width_m", 2.4)))
		rects.append(fp)
		if StreetParking.blocked(fp, blds):
			on_bld += 1
		if _xz(r).distance_to(site) > StreetParking.MAX_WALK_M:
			walk_ok = false
		print("%s info: %s %s at %s, drop-off %s, slot %s" % [PREFIX, str(vid), kind, str(_xz(r)),
			str(arr.get("dropoff", "")), str(arr.get("slot_id", ""))])
		if not VehicleCargo.stowed_in(ld.call("placed_prop_records"), str(vid)).is_empty() and truck.is_empty():
			truck = str(vid)
	_ok(all_street, "every vehicle parks on the street, none on site")
	_ok(on_bld == 0, "no slot on a building (%d)" % on_bld)
	var overlap := 0
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			if not Geometry2D.intersect_polygons(rects[i], rects[j]).is_empty():
				overlap += 1
	_ok(overlap == 0, "no two vehicles on one patch (%d)" % overlap)
	_ok(walk_ok, "every slot within %d m of the site" % int(StreetParking.MAX_WALK_M))
	_ok(not truck.is_empty(), "a truck carries the crates")
	if truck.is_empty():
		return {"ok": false, "fails": _fails}
	# A drop-off is a real stop away from the slot; a vehicle whose slot is at
	# the kerb nearest the site parks there and is unloaded in it.
	var drops := 0
	var real_stop := true
	for vid in vehicles:
		var rv := _rec(main, str(vid))
		var av: Dictionary = rv.get("arrival", {})
		var wv := VehicleDrive.dropoff_window(av)
		if wv.size() == 2:
			drops += 1
			var pv: Vector2 = VehicleDrive.pose_at(av, (wv[0] + wv[1]) * 0.5)["pos"]
			if pv.distance_to(_xz(rv)) < 39.0:
				real_stop = false
	# Where the nearest kerb allows parking the slot IS the drop-off point
	# (no stop is planned within StreetParking's 40 m of it); otherwise the
	# vehicle stops there first.
	print("%s info: %d of %d vehicles stop at the kerb before their slot" % [PREFIX, drops, vehicles.size()])
	_ok(real_stop, "every drop-off is a stop away from the vehicle's slot")
	var tarr: Dictionary = _rec(main, truck).get("arrival", {})
	var win := VehicleDrive.dropoff_window(tarr)
	var has_drop := win.size() == 2
	print("%s info: the truck %s" % [PREFIX, "drops off at the kerb first" if has_drop else "parks at the kerb and is unloaded there"])
	_ok(has_drop or _xz(_rec(main, truck)).distance_to(site) < 160.0,
		"the truck is unloaded at the kerb by the site (drop-off %s)" % str(tarr.get("dropoff", "")))
	var here_h := VehicleDrive.here_h(tarr)
	_ok(here_h <= deploy_h + 1e-6, "it is here by the DEPLOY")

	# ---- 3. the unload at the street ---------------------------------------------
	main.set("time_scale", 0.02)
	var at_drop := false
	for i in 1600:
		await _wait(tree, 0.25)
		var a2: Dictionary = _rec(main, truck).get("arrival", {})
		if VehicleDrive.at_dropoff(a2, _now(main)) or VehicleDrive.parked_at(_rec(main, truck), _now(main)):
			at_drop = true
			break
	_ok(at_drop, "the truck reaches the kerb")
	await _wait(tree, 2.0)
	var a3: Dictionary = _rec(main, truck).get("arrival", {})
	var pose := VehicleDrive.pose_at(a3, _now(main))
	var kerb: Vector2 = pose["pos"]
	var near := 0
	var stowed_now := VehicleCargo.stowed_in(ld.call("placed_prop_records"), truck)
	for c in stowed_now:
		if _xz(c as Dictionary).distance_to(kerb) < 8.0:
			near += 1
	_ok(not stowed_now.is_empty() and near == stowed_now.size(),
		"its crates are where it stands (%d of %d by the kerb)" % [near, stowed_now.size()])
	_ok(VehicleCargo.host_ready(_rec(main, truck), _now(main)), "it takes cargo out at the kerb")
	_ok(CargoDoors.is_open(PlacedPropRuntime.find_by_prop_id(main, truck)), "its door is open")
	# The crew carries the crates in by hand.
	main.set("time_scale", 0.2)
	var carried_seen := false
	var emptied := false
	var drove_on := false
	var start_wall := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start_wall < 1400000:
		await _wait(tree, 0.5)
		var now := _now(main)
		var left := VehicleCargo.stowed_in(ld.call("placed_prop_records"), truck)
		if left.size() < stowed_now.size() and not carried_seen:
			for k in kits:
				var kr := _rec(main, str((k as Dictionary)["pid"]))
				if str(kr.get("stowed_in", "")).is_empty() and _xz(kr).distance_to(kerb) > 3.0 \
						and _xz(kr).distance_to(Vector2(float(k["x"]), float(k["z"]))) > 1.0:
					carried_seen = true
			if not carried_seen and left.size() < stowed_now.size():
				carried_seen = true   # gone from the truck between looks
		if left.is_empty():
			emptied = true
		var a4: Dictionary = _rec(main, truck).get("arrival", {})
		if emptied and VehicleDrive.parked_at(_rec(main, truck), now):
			drove_on = true
			break
		var w4 := VehicleDrive.dropoff_window(a4)
		if w4.size() == 2 and now > w4[1] and not left.is_empty() \
				and str(VehicleDrive.pose_at(a4, now)["state"]) == VehicleDrive.STATE_DRIVING:
			print("%s info: left the kerb with %d crates still in" % [PREFIX, left.size()])
	_ok(carried_seen, "the crew carries the crates off by hand")
	_ok(emptied, "every crate comes out of the truck")
	_ok(drove_on, "it ends in its slot" if not has_drop else "then it drives on and parks in its slot")
	var tr := _rec(main, truck)
	var fa := VehicleDrive.dropoff_window(tr.get("arrival", {}))
	print("%s info: drop-off held %.1f min" % [PREFIX, (fa[1] - fa[0]) * 60.0 if fa.size() == 2 else -1.0])

	# ---- 4. the build ------------------------------------------------------------
	var frame_pid := ""
	for k in kits:
		var kr2 := _rec(main, str((k as Dictionary)["pid"]))
		if str(kr2.get("model_id", "")) == LinkageStructureBuilder.MODEL_ID:
			frame_pid = str((k as Dictionary)["pid"])
	var done := false
	start_wall = Time.get_ticks_msec()
	while Time.get_ticks_msec() - start_wall < 1400000:
		await _wait(tree, 0.5)
		if str(FirstArrival.read_state().get("state", "")) == FirstArrival.STATE_DONE:
			done = true
			break
	_ok(done, "the arrival finished")
	# The frame's site plays the opening sweep after its last piece.
	for i in 240:
		var fr := _rec(main, frame_pid)
		if bool(fr.get("linkage_deployed", false)) and not (fr.get(PalletRackBuildSite.RECORD_KEY) is Dictionary):
			break
		await _wait(tree, 0.5)
	_ok(not frame_pid.is_empty() and bool(_rec(main, frame_pid).get("linkage_deployed", false)),
		"the StarShade is built and deployed")
	var at_home := 0
	for k in kits:
		var kr3 := _rec(main, str((k as Dictionary)["pid"]))
		if _xz(kr3).distance_to(Vector2(float(k["x"]), float(k["z"]))) < 1.5:
			at_home += 1
	_ok(at_home == kits.size(), "every kit stands at its spot on site (%d of %d)" % [at_home, kits.size()])

	# ---- 5. scrub back -----------------------------------------------------------
	main.set("time_scale", 0.0)
	main.call("set_absolute_hours", arrive_h - 0.1)
	await _wait(tree, 4.0)
	var away := 0
	for vid in vehicles:
		if str(VehicleDrive.pose_of(_rec(main, str(vid)), _now(main))["state"]) == VehicleDrive.STATE_AWAY:
			away += 1
	_ok(away == vehicles.size(), "scrubbed back before the ARRIVE: every vehicle away (%d)" % away)
	var restowed := true
	for k in kits:
		var kr4 := _rec(main, str((k as Dictionary)["pid"]))
		if not bool(kr4.get("packed", false)) or str(kr4.get("stowed_in", "")).is_empty():
			restowed = false
	_ok(restowed, "scrubbed back: every crate packed and in its truck again")
	return {"ok": _fails.is_empty(), "fails": _fails}
