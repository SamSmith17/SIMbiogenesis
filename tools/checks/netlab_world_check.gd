extends RefCounted

## Network gear in the world (Network Designer Phase 3), on a REAL world
## (sandbox; nothing persisted):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/netlab_world_check.gd -Label netlab_world -Timeout 900
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
## A design (router, PoE switch, server, an access point on a mast) opened in
## the designer; a REAL click on "Place a cabinet" puts the indoor gear in one
## comms cabinet (the ghost and the record carry the cabinet); the AP is placed
## from its card's "Place in world"; the Ethernet run between them is routed
## in 3D; moving the AP 140 m away makes the routed run fail the 100 m check
## in the designer; the site's load rises by the network's watts; switching
## the PoE switch off makes the AP's label say "No power"; the prop editor
## opens the designer on a placed device; UiAudit; delete takes it all away.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("netlab-world %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _reveal(c: Control) -> void:
	var p := c.get_parent()
	while p != null:
		if p is Collapsible:
			(p as Collapsible).set_open(true)
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(c)
		p = p.get_parent()


func _click(tree: SceneTree, vp: Viewport, b: Button) -> void:
	_reveal(b)
	await _settle(tree, 4)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	await _settle(tree, 8)


func _spec() -> Dictionary:
	var s := NetSpec.empty("Placed network")
	var r := NetSpec.add_device(s, "ui_ucg_ultra", "Router")
	var sw := NetSpec.add_device(s, "ui_usw_lite_8_poe", "Main switch")
	var srv := NetSpec.add_device(s, "gen_mini_pc_n100", "HA server")
	var ap := NetSpec.add_device(s, "ui_u6_mesh", "Field AP", {"mount": "mast"})
	NetSpec.connect_devices(s, r, sw, "ethernet")
	NetSpec.connect_devices(s, sw, srv, "ethernet")
	var l := NetSpec.connect_devices(s, sw, ap, "ethernet")
	var lk := NetSpec.link(s, str(l.get("uid", "")))
	if not lk.is_empty():
		lk["length_m"] = 25.0
	return s


func _gid_of(model: GraphModel, uid: String) -> String:
	for it in model.items:
		var sp: Dictionary = (it as Dictionary).get("specs", {}) as Dictionary
		if str(sp.get("net_uid", "")) == uid and str(sp.get("net_design", "")) == "net":
			return str((it as Dictionary)["id"])
	return ""


func _codes(d: Dictionary) -> Array:
	var out: Array = []
	for c in d.get("checks", []) as Array:
		out.append(str((c as Dictionary)["code"]))
	return out


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var dir := "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(dir)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	main.set("time_scale", 0.0)
	var gv: Node = ServiceLocator.graph()
	var model: GraphModel = gv.get("model")
	var solar: Node = main.get_node_or_null("UILayer/SolarUI")
	var load0 := float(solar.get("current_load_kw")) * 1000.0 if solar != null else 0.0
	var spec := _spec()
	var uids: Array = []
	for d in spec["devices"]:
		uids.append(str(d["uid"]))
	var ap_uid := str(uids[3])
	var sw_uid := str(uids[1])
	# --- The designer; a REAL click on "Place a cabinet".
	var ui: Control = main.call("open_netlab", {"spec": spec})
	await _settle(tree, 16)
	_ok(ui != null and bool(ui.call("is_open")), "the designer opened")
	var audit := UiAudit.run(vp)
	_ok(int(audit.get("errors", 0)) == 0, "the designer has no UI audit errors (%s)" % UiAudit.summary_line(audit))
	_ok((ui.call("cabinet_uids") as Array).size() == 3, "three indoor devices wait for a cabinet")
	var cb := ui.find_child("place_cabinet", true, false) as Button
	await _click(tree, vp, cb)
	_ok(not bool(ui.call("is_open")), "Place a cabinet closes the designer and starts placing")
	var ghost := main.find_child("GhostModel", true, false)
	_ok(ghost != null and ghost is NetBuilder and (ghost as Node).get_node_or_null("CabBack") != null,
		"the ghost is the cabinet, not a default box")
	await _settle(tree, 10)
	var placed := PlacedPropService.confirm_placement()
	await _settle(tree, 30)
	_ok(placed, "the cabinet is placed")
	var sw_gid := _gid_of(model, sw_uid)
	var sw_item := model.get_item(sw_gid)
	var cab_pid := str((sw_item.get("specs", {}) as Dictionary).get("bound_prop_id", ""))
	var cab_rec := PlacedPropService.get_prop_record(main, cab_pid)
	_ok(cab_rec.get("net_cabinet_spec") is Dictionary and ((cab_rec["net_cabinet_spec"] as Dictionary)["uids"] as Array).size() == 3,
		"the cabinet's record holds the three devices (%s)" % cab_pid)
	var bound := 0
	for u in uids.slice(0, 3):
		if str((model.get_item(_gid_of(model, str(u))).get("specs", {}) as Dictionary).get("bound_prop_id", "")) == cab_pid:
			bound += 1
	_ok(bound == 3, "all three graph nodes are bound to the cabinet (%d)" % bound)
	var prop := PlacedPropRuntime.find_by_prop_id(main, cab_pid)
	_ok(prop != null and prop.get_node_or_null("NetLabDeviceRuntime") != null, "the cabinet has its runtime")
	# --- The AP from its card's Place in world, put 20 m away.
	var player := main.get_node_or_null("Player") as Node3D
	var base := prop.global_position if prop != null else Vector3.ZERO
	var ap_at := base + Vector3(20.0, 0.0, 0.0)
	var rap: Dictionary = PlacedPropService.place_model_at_xz(main, NetPlace.DEVICE_MODEL_ID, ap_at.x, ap_at.z,
		{"net_device_spec": NetPlace.device_record(spec, ap_uid), "collision_enabled": true})
	_ok(bool(rap.get("ok", false)), "the AP is placed")
	var ap_pid := str(rap.get("prop_id", ""))
	await _settle(tree, 30)
	var ap_gid := _gid_of(model, ap_uid)
	_ok(str((model.get_item(ap_gid).get("specs", {}) as Dictionary).get("bound_prop_id", "")) == ap_pid, "the AP node is bound to its mast")
	var ap_prop := PlacedPropRuntime.find_by_prop_id(main, ap_pid)
	_ok(ap_prop != null and ap_prop.find_child("Mast", true, false) != null, "the AP stands on a mast")
	# --- The Ethernet run between them is routed in 3D.
	var run_id := ""
	var patch := 0
	for c in model.connections:
		var cd := c as Dictionary
		if not ScadaNet.is_data(cd):
			continue
		var ends := [str(cd.get("source_item_id", "")), str(cd.get("target_item_id", ""))]
		if ap_gid in ends and sw_gid in ends:
			run_id = str(cd["id"])
		elif ends[0] != ap_gid and ends[1] != ap_gid and not bool(cd.get("visible_3d", false)):
			patch += 1
	var run := model.get_connection(run_id)
	_ok(run_id != "" and bool(run.get("visible_3d", false)), "the switch → AP cable is a routed 3D cable")
	_ok(patch >= 2, "the cabinet's own leads stay patch leads (%d)" % patch)
	var mgr: Node = gv.call("_get_conduit_manager")
	if mgr != null:
		mgr.call("force_remesh", run_id)
	await _settle(tree, 20)
	var l1 := float(model.get_connection(run_id).get("route_length_m", -1.0))
	_ok(l1 > 15.0 and l1 < 60.0, "the routed run is measured (%.1f m)" % l1)
	if player != null:
		player.global_position = base + Vector3(-4.0, 1.0, 6.0)
		player.look_at(base + Vector3(10.0, 1.5, 0.0), Vector3.UP)
	await _settle(tree, 10)
	vp.get_texture().get_image().save_png("%s/placed.png" % dir)
	# --- The site's load follows.
	var net_w := 0.0
	for u in uids:
		net_w += float((model.get_item(_gid_of(model, str(u))).get("specs", {}) as Dictionary).get("avg_watts", 0.0))
	await _settle(tree, 40)
	var load1 := float(solar.get("current_load_kw")) * 1000.0 if solar != null else 0.0
	_ok(absf((load1 - load0) - net_w) < maxf(2.0, net_w * 0.05), "the site's load rises by the network (%.1f W → %.1f W, network %.1f W)" % [load0, load1, net_w])
	# --- Stretch it past 100 m: the designer's check says so.
	PlacedPropService.update_prop_record(main, ap_pid, {"x": base.x + 140.0, "z": base.z}, true)
	await _settle(tree, 20)
	if mgr != null:
		mgr.call("force_remesh", run_id)
	await _settle(tree, 30)
	var l2 := float(model.get_connection(run_id).get("route_length_m", -1.0))
	_ok(l2 > 100.0, "moving the AP stretches the routed run (%.1f m)" % l2)
	ui = main.call("open_netlab", {})
	await _settle(tree, 12)
	var dsg: Dictionary = ui.call("design")
	_ok("ethernet_100m" in _codes(dsg), "the designer's checks flag the run past 100 m (%s)" % str(_codes(dsg)))
	ui.call("close")
	await _settle(tree, 4)
	# --- The PoE switch off: the AP has no power.
	var sp: Dictionary = (model.get_item(sw_gid).get("specs", {}) as Dictionary).duplicate(true)
	sp["requested_state"] = "off"
	sp["current_state"] = "off"
	model.update_item(sw_gid, {"specs": sp})
	var hub: Node = gv.call("scada_hub")
	await _settle(tree, 90)
	ap_prop = PlacedPropRuntime.find_by_prop_id(main, ap_pid)
	var rt: Node = ap_prop.get_node_or_null("NetLabDeviceRuntime") if ap_prop != null else null
	print("netlab-world: AP power %s" % str((hub.call("net_reach") as Dictionary).get("power", {}).get(ap_gid, {})))
	if rt != null:
		rt.call("_refresh")
	var txt := str(rt.call("label_text")) if rt != null else ""
	_ok(txt.to_lower().contains("no power"), "the AP's label says it has no power (%s)" % txt)
	sp["requested_state"] = "on"
	sp["current_state"] = "on"
	model.update_item(sw_gid, {"specs": sp})
	# --- The prop editor opens the designer on it.
	ui = main.call("open_netlab", {"prop_id": ap_pid})
	await _settle(tree, 12)
	_ok(str(ui.call("selected_device")) == ap_uid, "opening on a placed device selects it")
	var show := ui.find_child("card_show", true, false)
	_ok(show != null, "its card offers Show in world")
	vp.get_texture().get_image().save_png("%s/designer_on_ap.png" % dir)
	ui.call("close")
	await _settle(tree, 4)
	# --- Delete takes the gear and its nodes away.
	var loader: Node = main.find_child("TerrainLoader", true, false)
	if loader != null and loader.has_method("delete_prop_by_id"):
		loader.call("delete_prop_by_id", ap_pid)
		loader.call("delete_prop_by_id", cab_pid)
	await _settle(tree, 10)
	var left := 0
	for u in uids:
		if _gid_of(model, str(u)) != "":
			left += 1
	_ok(left == 0, "deleting the props removes their graph nodes (%d left)" % left)
	if toasts != null:
		toasts.set("visible", true)
	return {"ok": _fails.is_empty(), "fails": _fails}
