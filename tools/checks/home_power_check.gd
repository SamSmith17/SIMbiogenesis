extends RefCounted

## A house's own power with REAL clicks (F-061 P4b, sandbox). The house is the world's own
## placed one with the most things in it, else a demo house:
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_power_check.gd -Label home_power -Timeout 1500
## and at 720 (-UserArgs @("--window-size=1280x720")).
##  1. Services: backup gear placed with an interlock; a click on "Its own utility service"
##     (and on the question, when the site feeds the house); the site's feed marked not in use;
##     the house is a power island; the Home power card shows; UiAudit with it open;
##  2. an outage (test hook): the card says the utility is out and no load has power;
##  3. clicks: Start the generator; Move to generator is refused while the main is on; Main
##     breaker off; Move to generator; each load's AC follows its circuit's;
##  4. in the world: the generator's light is green and the crosshair on it offers Stop;
##  5. scrub back before the outage: the utility, nothing done; forward again: the generator runs;
##  6. a transfer switch in place of the interlock, worked from the world (its prompt, its
##     light); a click turns the service off: the island and the mark go.
## Never prints the house's address, its OSM tags or its building_spec.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")
var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("power %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _click(tree: SceneTree, vp: Viewport, b: Control) -> void:
	var p := b.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(b)
		p = p.get_parent()
	await _frames(tree, 4)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	await _frames(tree, 6)


func _house_of(main: Node) -> String:
	var best := ""
	var n := 2
	for r: Dictionary in PlacedPropService._layer_for_main(main).props:
		if r.get("building_spec") is Dictionary and HouseSync.has_plan(r["building_spec"]):
			var k := HouseSpaces.items(main, str(r["id"]), HouseSpaces.house_doc(main, str(r["id"]))).size()
			if k > n:
				n = k
				best = str(r["id"])
	return best


func _demo(main: Node) -> String:
	var p := (main.get_node("Player") as Node3D).global_position
	var at := HouseCheckSpot.free_spot(main, Vector2(p.x, p.z))
	var d := HouseDemo.doc()
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), d)
	spec["foundation"] = "stem"
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec, "collision_enabled": true}}, at.x, at.y, 0.0)
	await _frames(main.get_tree(), 30)
	return pid


func _go(main: Node, view: Node, h: float) -> void:
	main.call("set_absolute_hours", h)
	view.call("_tick_house_power", h)
	# a long jump is filled a frame budget at a time: tick until the sample is at the hour
	for _i in 200:
		var got := true
		for gid: String in (view.get("_house_power") as Dictionary):
			var smp: Dictionary = ((view.get("_house_power") as Dictionary)[gid] as Dictionary).get("sample", {})
			if not smp.is_empty() and float(smp.get("h", h)) < h - 2.0 / 60.0:
				got = false
		if got:
			break
		view.call("_tick_house_power", h)
	await _frames(main.get_tree(), 3)


func _smp(view: Node, gid: String) -> Dictionary:
	return (view.call("house_power_now", gid) as Dictionary).get("sample", {})


## Every house load's AC against its circuit's: [loads checked, loads that disagree].
func _ac_agrees(view: Node, model: GraphModel, gid: String, doc: Dictionary) -> Array:
	var info := GraphHousePower.build(model, gid, doc)
	var now: Dictionary = view.call("house_power_now", gid)
	var live: Dictionary = now.get("live", {})
	var host: Object = view.get("_sim_load_host")
	var bad := 0
	var n := 0
	if host == null:
		return [0, -1]
	for lid: String in info["loads"]:
		n += 1
		var want := live.has(str((info["circuit_of"] as Dictionary).get(lid, "")))
		if bool(host.call("ac_for", lid)) != want:
			bad += 1
	return [n, bad]


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	main.set("time_scale", 0.0)
	main.set("day_time", 12.0)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	var model := HouseServices.model_of(main)
	var view := HouseServices.view(main)
	var pid := _house_of(main)
	if pid == "":
		pid = await _demo(main)
	DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 30)
	var ui := main.get_node_or_null("UILayer/HomeDesignerLayer/HomeDesignerModal") as HomeDesignerModal
	_ok(ui != null and ui.is_open() and view != null, "the house designer opens on the house")
	if ui == null or view == null:
		return {"ok": false, "fails": _fails}
	if ui.shell().is_folded():
		ui.shell().show_left_popup()
		await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button("services")))
	ui.shell().hide_left_popup()
	await _frames(tree, 10)
	var sp: HouseServicesPanel = ui.get("_svc")

	# --- 1. the gear, an interlock, the service on
	if not bool((HouseBackupParts.of(ui.doc())["generator"] as Dictionary)["placed"]):
		sp.place_for_me()
		await _secs(tree, 1.0)
	sp.call("_on_transfer", "interlock")
	await _frames(tree, 6)
	_ok(str((HouseBackupParts.of(ui.doc())["transfer"] as Dictionary)["kind"]) == "interlock", "an interlock is fitted")
	var wire := ui.find_child("svc_auto", true, false) as Button
	if wire != null and not wire.disabled:
		await _click(tree, vp, wire)
		await _secs(tree, 2.0)
	var circ := GraphHousePower.build(model, sp.group_id(), ui.doc()) if sp.group_id() != "" else {}
	_ok(not circ.is_empty() and ((circ["spec"] as Dictionary)["circuits"] as Array).size() > 0,
		"the house is wired: its panel has circuits (%d)" % (((circ.get("spec", {}) as Dictionary).get("circuits", []) as Array).size()))
	var gid0 := sp.group_id()
	var site := GraphHousePower.site_wires(model, gid0) if gid0 != "" else []
	print("power: the site feeds the house through %d wire(s)" % site.size())
	var tog := ui.find_child("svc_service_on", true, false) as CheckButton
	_ok(tog != null and not tog.button_pressed, "Services has Its own utility service, off")
	if tog == null:
		return {"ok": false, "fails": _fails}
	await _click(tree, vp, tog)
	await _frames(tree, 10)
	var dlg := sp.service_confirm()
	if not site.is_empty():
		_ok(dlg != null, "turning it on asks first, because the site feeds the house")
		if dlg != null:
			await HarnessInput.click(vp, HarnessInput.center_of(dlg.get_ok_button()))
			await _frames(tree, 10)
			if sp.service_on() == false and dlg.visible:
				_ok(false, "a real click on the question's OK takes")
				dlg.get_ok_button().pressed.emit()
				await _frames(tree, 10)
	else:
		_ok(dlg == null, "no site feed, no question")
	_ok(sp.service_on(), "the service is on")
	await _frames(tree, 10)
	var gid := sp.group_id()
	_ok(gid != "" and GraphHousePower.is_house_island(model.get_item(gid)), "the house is its own power system")
	for cid: String in site:
		_ok(bool(model.get_connection(cid).get("not_in_use", false)), "the site's feed is marked not in use")
	view.call("_tick_house_power", float(main.call("get_absolute_hours")))
	await _frames(tree, 4)
	_ok(str(view.call("house_power_group", pid)) == gid, "the view knows the house's power")
	sp.refresh_home_power()
	var card := ui.find_child("svc_home_power", true, false) as Control
	var util_l := ui.find_child("svc_hp_utility", true, false) as Label
	_ok(card != null and util_l != null and util_l.text == "Utility power: on", "the Home power card says the utility is on")
	if util_l == null:
		return {"ok": false, "fails": _fails}
	var audit := UiAudit.run(vp)
	print("power: ui audit (card) - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "no UI audit errors with the card open")
	await _shot(vp, "01_card")

	# --- 2. an outage, no backup running
	var t0 := float(main.call("get_absolute_hours"))
	view.call("house_set_outages", gid, [{"from_h": t0 + 0.02, "to_h": t0 + 3.0}])
	await _go(main, view, t0 + 0.08)
	sp.refresh_home_power()
	_ok(util_l.text == "Utility power: out", "an outage: the card says the utility is out")
	var ag := _ac_agrees(view, model, gid, ui.doc())
	_ok(int(ag[0]) > 0 and int(ag[1]) == 0, "every load's power follows its circuit (%d loads, %d off)" % [ag[0], ag[1]])
	_ok((_smp(view, gid).get("open", []) as Array).size() >= 0 and (view.call("house_power_now", gid) as Dictionary)["live"].is_empty(),
		"no backup running: no circuit has power")

	# --- 3. the generator, the interlock, the main breaker
	var start := ui.find_child("svc_hp_start", true, false) as Button
	var xfer := ui.find_child("svc_hp_transfer", true, false) as Button
	var mainb := ui.find_child("svc_hp_main", true, false) as Button
	_ok(start != null and xfer != null and mainb != null, "the card has its buttons")
	if start == null or xfer == null or mainb == null:
		return {"ok": false, "fails": _fails}
	_ok(start.text == "Start the generator", "the card offers to start the generator")
	await _click(tree, vp, start)
	await _go(main, view, t0 + 0.13)
	sp.refresh_home_power()
	_ok(str(_smp(view, gid).get("gen", "")) == "running", "the generator runs (%s)" % str(_smp(view, gid).get("gen", "")))
	_ok(start.text == "Stop the generator", "the button now stops it")
	var status := ui.get("_status") as Label
	await _click(tree, vp, xfer)
	_ok(status != null and status.text == "Turn off the main breaker first", "Move to generator is refused with the main on (%s)" % (status.text if status else ""))
	_ok(str(_smp(view, gid).get("pos", "")) == "utility", "... and the interlock stays on the utility")
	await _click(tree, vp, mainb)
	await _go(main, view, t0 + 0.14)
	_ok(bool(_smp(view, gid).get("main_open", false)), "Main breaker off opens the main")
	sp.refresh_home_power()
	await _click(tree, vp, xfer)
	await _go(main, view, t0 + 0.17)
	sp.refresh_home_power()
	var smp := _smp(view, gid)
	_ok(str(smp.get("pos", "")) == "alternate", "the interlock moves to the generator")
	var live: Dictionary = (view.call("house_power_now", gid) as Dictionary)["live"]
	_ok(not live.is_empty() or str(smp.get("gen", "")) == "tripped", "the generator carries circuits (%d live, generator %s)" % [live.size(), smp.get("gen", "")])
	ag = _ac_agrees(view, model, gid, ui.doc())
	_ok(int(ag[1]) == 0, "on the generator every load's power follows its circuit (%d loads)" % ag[0])
	var fuel_l := ui.find_child("svc_hp_fuel", true, false) as Label
	_ok(fuel_l != null and fuel_l.text.contains("at this rate"), "the card says the fuel's hours (%s)" % (fuel_l.text if fuel_l else ""))
	audit = UiAudit.run(vp)
	_ok(int(audit.get("errors", 0)) == 0, "no UI audit errors on the generator (%s)" % UiAudit.summary_line(audit))
	await _shot(vp, "02_on_generator")
	var after_h := t0 + 0.17

	# --- 4. in the world
	ui.apply()
	await _secs(tree, 2.0)
	ui.close()
	await _frames(tree, 30)
	gid = str(view.call("house_power_group", pid))
	await _go(main, view, after_h + 0.01)
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	var node := prop.find_child(HouseBackupNode.NAME, true, false) as HouseBackupNode if prop != null else null
	_ok(node != null and node.pick_index("generator") >= 0, "the generator can be worked in the world")
	if node != null:
		node.refresh_lamps()
		_ok(node.lamp_color("generator") == "green", "the generator's light is green (%s)" % node.lamp_color("generator"))
		var gat := node.pick_world("generator")
		var gfrom := gat + Vector3(0, 1.6, 0) + (gat - node.global_position).normalized() * 1.0
		var gi := node.door_at(gfrom, (gat - gfrom).normalized())
		_ok(gi == node.pick_index("generator") and node.prompt_for(gi) == "Stop the generator",
			"the crosshair on the generator offers Stop the generator (%s)" % (node.prompt_for(gi) if gi >= 0 else "nothing"))

	# --- 5. scrub back, then forward
	await _go(main, view, t0 + 0.01)
	smp = _smp(view, gid)
	_ok(bool(smp.get("u", false)) and str(smp.get("gen", "")) == "off" and str(smp.get("pos", "")) == "utility",
		"scrubbed back before the outage: the utility, nothing done (%s, %s)" % [smp.get("gen", ""), smp.get("pos", "")])
	await _go(main, view, after_h + 0.02)
	smp = _smp(view, gid)
	_ok(str(smp.get("gen", "")) == "running" and str(smp.get("pos", "")) == "alternate", "forward again: the generator and the interlock as they were")

	# --- 6. the service off
	DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 30)
	ui = main.get_node_or_null("UILayer/HomeDesignerLayer/HomeDesignerModal") as HomeDesignerModal
	if ui != null:
		if ui.shell().is_folded():
			ui.shell().show_left_popup()
			await _frames(tree, 6)
		await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button("services")))
		ui.shell().hide_left_popup()
		await _frames(tree, 10)
		# a transfer switch in place of the interlock, worked from the world
		(ui.get("_svc") as HouseServicesPanel).call("_on_transfer", "manual")
		await _frames(tree, 6)
		ui.apply()
		await _secs(tree, 2.0)
		ui.close()
		await _frames(tree, 30)
		gid = str(view.call("house_power_group", pid))
		await _go(main, view, after_h + 0.03)
		prop = PlacedPropRuntime.find_by_prop_id(main, pid)
		node = prop.find_child(HouseBackupNode.NAME, true, false) as HouseBackupNode if prop != null else null
		_ok(node != null and node.pick_index("transfer") >= 0, "a transfer switch can be worked in the world")
		if node != null and node.pick_index("transfer") >= 0:
			var at := node.pick_world("transfer")
			var bx: Dictionary = HouseBackupParts.pick_boxes(HouseSpaces.house_doc(main, pid)).filter(
				func(p: Dictionary) -> bool: return str(p["id"]) == "transfer")[0]
			var n_w := (node.global_transform.basis * (bx["box"] as Transform3D).basis.z).normalized()
			var from := at + n_w * 1.2
			var idx := node.door_at(from, (at - from).normalized())
			_ok(idx == node.pick_index("transfer"), "the crosshair finds the switch from in front of it")
			var was := str(_smp(view, gid).get("pos", ""))
			var want := "Move to utility" if was == "alternate" else "Move to generator"
			_ok(node.prompt_for(idx) == want, "... and offers %s (%s)" % [want, node.prompt_for(idx)])
			node.toggle(idx)
			await _go(main, view, after_h + 0.05)
			var now_pos := str(_smp(view, gid).get("pos", ""))
			_ok(now_pos != was, "working it moves the switch (%s to %s)" % [was, now_pos])
			node.refresh_lamps()
			_ok(node.lamp_color("transfer") == ("amber" if now_pos == "alternate" else "red"),
				"the switch's light follows (%s, utility out)" % node.lamp_color("transfer"))
		# --- 5b. P7: a home battery, then a standby generator on an automatic switch
		await _battery_and_standby(main, tree, vp, view, model, pid, t0 + 20.0)
		ui = main.get_node_or_null("UILayer/HomeDesignerLayer/HomeDesignerModal") as HomeDesignerModal
		DesignerRegistry.open("building", tree, {"prop_id": pid})
		await _frames(tree, 30)
		if ui.shell().is_folded():
			ui.shell().show_left_popup()
			await _frames(tree, 6)
		await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button("services")))
		ui.shell().hide_left_popup()
		await _frames(tree, 10)
		tog = ui.find_child("svc_service_on", true, false) as CheckButton
		if tog != null:
			await _click(tree, vp, tog)
			await _frames(tree, 10)
		var gid2 := (ui.get("_svc") as HouseServicesPanel).group_id()
		_ok(gid2 != "" and not GraphHousePower.is_house_island(model.get_item(gid2)), "a click turns the service off: the island goes")
		for cid: String in site:
			_ok(not model.get_connection(cid).has("not_in_use"), "... and the site's feed is in use again")
		ui.close()
	print("power: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


## Opens the house's Services, picks a transfer kind on the real dropdown (an item-selected
## from the control itself) and returns the panel.
func _services(main: Node, tree: SceneTree, vp: Viewport, pid: String) -> HouseServicesPanel:
	DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 30)
	var ui := main.get_node_or_null("UILayer/HomeDesignerLayer/HomeDesignerModal") as HomeDesignerModal
	if ui == null:
		return null
	if ui.shell().is_folded():
		ui.shell().show_left_popup()
		await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button("services")))
	ui.shell().hide_left_popup()
	await _frames(tree, 10)
	return ui.get("_svc") as HouseServicesPanel


func _pick_transfer(ui: HomeDesignerModal, kind: String) -> bool:
	var row := ui.find_child("svc_transfer", true, false)
	var ob: OptionButton = null
	if row is OptionButton:
		ob = row
	elif row != null:
		ob = row.find_child("*", true, false) as OptionButton
		if ob == null:
			for c: Node in row.find_children("*", "OptionButton", true, false):
				ob = c as OptionButton
				break
	if ob == null:
		return false
	for i in ob.item_count:
		if str(ob.get_item_metadata(i)) == kind:
			ob.select(i)
			ob.item_selected.emit(i)
			return true
	return false


func _battery_and_standby(main: Node, tree: SceneTree, vp: Viewport, view: Node, model: GraphModel, pid: String,
		t1: float) -> void:
	var sp := await _services(main, tree, vp, pid)
	var ui := main.get_node_or_null("UILayer/HomeDesignerLayer/HomeDesignerModal") as HomeDesignerModal
	if sp == null or ui == null:
		_ok(false, "the designer opens again on the house")
		return
	_ok(_pick_transfer(ui, "backup_panel"), "Services offers Home battery")
	await _frames(tree, 10)
	_ok(not HouseFixtures.of_kind(ui.doc(), "home_battery").is_empty(), "a home battery goes on the panel's wall")
	_ok(ui.find_child("svc_bat_kwh", true, false) != null and ui.find_child("svc_bat_inv", true, false) != null,
		"its size and inverter can be set")
	# nothing named for the battery yet: the first circuit goes on it
	var pe: Array = HouseFixtures.of_kind(ui.doc(), "panel")
	var marked := 0
	if not pe.is_empty():
		var lc := LoadCenter.of(pe[0]["fx"])
		for b: Dictionary in lc.get("breakers", []):
			marked += 1 if bool(b.get("backup", false)) else 0
		if marked == 0:
			for b: Dictionary in lc.get("breakers", []):
				if str(b.get("role", "")) == "branch" and str(b.get("circuit", "")) != "":
					b["backup"] = true
					marked = 1
					break
			(pe[0]["fx"] as Dictionary)["load_center"] = lc
	print("power: %d circuit(s) on the battery" % marked)
	ui.apply()
	await _secs(tree, 2.0)
	ui.close()
	await _frames(tree, 30)
	var gid := str(view.call("house_power_group", pid))
	view.call("house_set_outages", gid, [{"from_h": t1, "to_h": t1 + 2.0}])
	await _go(main, view, t1 + 0.5)
	var smp := _smp(view, gid)
	var live: Dictionary = (view.call("house_power_now", gid) as Dictionary).get("live", {})
	print("power: battery sample %s" % _brief(smp))
	_ok(str(smp.get("pos", "")) == "alternate" and str(smp.get("bat", "")) == "discharging",
		"an outage: the battery carries the house at once (%s, %s)" % [smp.get("pos", ""), smp.get("bat", "")])
	_ok(not live.is_empty(), "the circuits on the battery have power (%d)" % live.size())
	var spec: Dictionary = GraphHousePower.build(model, gid, HouseSpaces.house_doc(main, pid))["spec"]
	var all_on := true
	for c: Dictionary in spec["circuits"]:
		all_on = all_on and (live.has(str(c["id"])) == bool(c.get("backup", false)))
	_ok(all_on, "only the circuits on the battery have power")
	var ag := _ac_agrees(view, model, gid, HouseSpaces.house_doc(main, pid))
	_ok(int(ag[1]) == 0, "every load's power follows its circuit on the battery (%d loads)" % ag[0])
	_ok(float(smp.get("soc_kwh", 99.0)) < 10.0, "it runs down (%.2f kWh)" % float(smp.get("soc_kwh", 0.0)))
	sp = await _services(main, tree, vp, pid)
	ui = main.get_node_or_null("UILayer/HomeDesignerLayer/HomeDesignerModal") as HomeDesignerModal
	if sp != null:
		await _go(main, view, t1 + 0.6)
		sp.refresh_home_power()
		var fl := ui.find_child("svc_hp_fuel", true, false) as Label
		_ok(fl != null and fl.text.begins_with("Battery") and fl.text.contains("at this rate"),
			"the card gives the battery's charge and hours (%s)" % (fl.text if fl else ""))
		var audit := UiAudit.run(vp)
		_ok(int(audit.get("errors", 0)) == 0, "no UI audit errors on the battery (%s)" % UiAudit.summary_line(audit))
		await _shot(vp, "05_on_battery")
	await _go(main, view, t1 + 2.5)
	_ok(str(_smp(view, gid).get("pos", "")) == "utility" and float(_smp(view, gid).get("soc_kwh", 0.0)) > 9.99,
		"the grid back: on the utility, the battery charged again (%s, %.2f kWh)" % [str(_smp(view, gid).get("bat", "")),
			float(_smp(view, gid).get("soc_kwh", 0.0))])
	# a standby unit on an automatic switch. The generator started by hand earlier is stopped
	# first: a hand start is the owner's, and an automatic switch leaves it running.
	view.call("house_power_op", gid, "gen_stop")
	await _go(main, view, t1 + 2.6)
	if ui != null:
		_ok(_pick_transfer(ui, "automatic"), "Services offers Automatic transfer switch")
		await _frames(tree, 10)
		sp.call("_on_mount", "standby")
		await _frames(tree, 10)
		_ok(ui.find_child("svc_auto_warmup", true, false) != null, "its delays can be set")
		ui.apply()
		await _secs(tree, 2.0)
		ui.close()
		await _frames(tree, 30)
	gid = str(view.call("house_power_group", pid))
	var dsv := HouseBackupParts.of(HouseSpaces.house_doc(main, pid))
	var tspec: Dictionary = ((view.get("_house_power") as Dictionary).get(gid, {}) as Dictionary).get("tl").spec \
		if ((view.get("_house_power") as Dictionary).get(gid, {}) as Dictionary).get("tl") != null else {}
	print("power: standby record %s / %s %s, timeline %s / %s" % [str((dsv["transfer"] as Dictionary)["kind"]),
		str(dsv["alternate"]), str((dsv["generator"] as Dictionary)["mount"]),
		str((tspec.get("transfer", {}) as Dictionary).get("kind", "")), str(tspec.get("alternate", ""))])
	var t2 := t1 + 6.0
	view.call("house_set_outages", gid, [{"from_h": t2, "to_h": t2 + 1.0}])
	await _go(main, view, t2 + 0.005)
	smp = _smp(view, gid)
	print("power: standby sample %s" % _brief(smp))
	_ok(GraphHousePower.GEN_RUNNING.has(str(smp.get("gen", ""))),
		"the outage starts the standby unit by itself (%s, %s)" % [smp.get("pos", ""), smp.get("gen", "")])
	await _go(main, view, t2 + 0.2)
	smp = _smp(view, gid)
	live = (view.call("house_power_now", gid) as Dictionary).get("live", {})
	_ok(str(smp.get("gen", "")) == "running" and str(smp.get("pos", "")) == "alternate" and not live.is_empty(),
		"then it moves the house over by itself (%s, %s, %d live)" % [smp.get("gen", ""), smp.get("pos", ""), live.size()])
	await _go(main, view, t2 + 1.3)
	smp = _smp(view, gid)
	_ok(str(smp.get("pos", "")) == "utility" and str(smp.get("gen", "")) == "off",
		"the grid back: it goes back, cools down and stops (%s, %s)" % [smp.get("pos", ""), smp.get("gen", "")])
	view.call("house_set_outages", gid, [])


func _brief(smp: Dictionary) -> String:
	var out := {}
	for k: String in ["h", "u", "pos", "gen", "bat", "fuel_l", "soc_kwh", "main_open", "open", "alt_w", "load_w", "limit_by", "note"]:
		out[k] = smp.get(k)
	return str(out)

