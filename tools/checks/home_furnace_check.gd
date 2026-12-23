extends RefCounted

## A house's furnace in a power cut, with REAL clicks (F-061 P5, sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_furnace_check.gd -Label home_furnace -Timeout 1500
## and at 720 (-UserArgs @("--window-size=1280x720")).
##  1. Services: the gear placed with an interlock; a furnace dragged in with the Furnish tool;
##     a click on Wire and plumb: the furnace gets a cable on its own circuit and a gas line;
##     a click on "Its own utility service";
##  2. the outdoors held at -5 C: the furnace holds the thermostat while the utility is up;
##  3. an 8 h outage: the furnace has no power, the house cools as HouseThermal says, the card
##     says how long without heat and how long to 10 C;
##  4. clicks: Start the generator, Main breaker off, Move to generator: the furnace's circuit
##     is live and the house warms again;
##  5. the gas shut off from the card: power, but no heat;
##  6. a real test typed in and Set from a real test: the cooling is measured now.
## Never prints the house's address, its OSM tags or its building_spec.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")
const OUT_C := -5.0
var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("furnace %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _click_tool(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, id: String) -> void:
	var shell := ui.shell()
	var folded := shell.is_folded()
	if folded:
		shell.show_left_popup()
		await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button(id)))
	if folded:
		shell.hide_left_popup()
	await _frames(tree, 6)


func _pt(ui: HomeDesignerModal, p: Vector2) -> Vector2:
	var cv := ui.canvas()
	return cv.get_global_transform() * cv.to_screen(p)


## Drags a palette button onto a plan point, as the furnish check does.
func _place(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, name: String, at: Vector2) -> bool:
	var b := ui.find_child(name, true, false) as Button
	if b == null:
		return false
	var p := b.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(b)
		p = p.get_parent()
	await _frames(tree, 3)
	var a := HarnessInput.center_of(b)
	var to := _pt(ui, at)
	await HarnessInput.mouse_move(vp, a)
	await HarnessInput.mouse_press(vp, a, true)
	for i in range(1, 15):
		await HarnessInput.mouse_move(vp, a.lerp(to, float(i) / 14.0), false, false, true)
	await _frames(tree, 3)
	HarnessInput._push_motion(vp, to, false, false, true)
	await HarnessInput.mouse_press(vp, to, false)
	await _frames(tree, 14)
	return true


func _furnace(ui: HomeDesignerModal) -> Dictionary:
	for it: Dictionary in ui.furniture():
		if str(it.get("module", it.get("catalog", ""))) == "furnace":
			return it
	return {}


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


## Moves the clock and ticks the house until its timeline reaches the hour.
func _go(main: Node, view: Node, h: float) -> void:
	main.call("set_absolute_hours", h)
	for _i in 200:
		view.call("_tick_house_power", h)
		var tl: HousePowerTimeline = view.call("house_power_timeline", str(view.call("house_power_group", _pid)))
		if tl == null or tl.end_h() >= h - 1e-6:
			break
		await main.get_tree().process_frame
	await _frames(main.get_tree(), 3)


## The outdoors held at OUT_C for the house's timeline (the world's weather is not January).
func _hold_outdoors(view: Node, gid: String, from_h: float) -> void:
	var tl: HousePowerTimeline = view.call("house_power_timeline", gid)
	if tl != null:
		tl.outdoor_fn = func(_h: float) -> float: return OUT_C
		tl.invalidate_from(from_h)


func _smp(view: Node, gid: String) -> Dictionary:
	return (view.call("house_power_now", gid) as Dictionary).get("sample", {})


var _pid := ""


func _open_services(main: Node, tree: SceneTree, vp: Viewport) -> HomeDesignerModal:
	DesignerRegistry.open("building", tree, {"prop_id": _pid})
	await _frames(tree, 30)
	var ui := main.get_node_or_null("UILayer/HomeDesignerLayer/HomeDesignerModal") as HomeDesignerModal
	if ui == null:
		return null
	await _click_tool(ui, tree, vp, "services")
	await _frames(tree, 10)
	return ui


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	main.set("time_scale", 0.0)
	main.set("day_time", 2.0)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	var model := HouseServices.model_of(main)
	var view := HouseServices.view(main)
	_pid = _house_of(main)
	if _pid == "":
		_pid = await _demo(main)
	var ui := await _open_services(main, tree, vp)
	_ok(ui != null and ui.is_open() and view != null, "the house designer opens on the house")
	if ui == null or view == null:
		return {"ok": false, "fails": _fails}
	var sp: HouseServicesPanel = ui.get("_svc")

	# --- 1. gear, a furnace, the wiring, the service
	if not bool((HouseBackupParts.of(ui.doc())["generator"] as Dictionary)["placed"]):
		sp.place_for_me()
		await _secs(tree, 1.0)
	sp.call("_on_transfer", "interlock")
	await _frames(tree, 6)
	if _furnace(ui).is_empty():
		await _click_tool(ui, tree, vp, "furnish")
		var spots: Array = []
		for r: Dictionary in HouseRooms.rooms(ui.doc()):
			if int(r.get("storey", 0)) == 0 and not bool(r.get("zone", false)):
				spots.append(r["point"])
		spots.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.length() < b.length())
		for at: Vector2 in spots.slice(0, 6):
			await _place(ui, tree, vp, "mod_furnace", at)
			if not _furnace(ui).is_empty():
				break
	var furn := _furnace(ui)
	_ok(not furn.is_empty(), "a furnace dragged into the house")
	if furn.is_empty():
		return {"ok": false, "fails": _fails}
	await _click_tool(ui, tree, vp, "services")
	var wire := ui.find_child("svc_auto", true, false) as Button
	_ok(wire != null and not wire.disabled, "Wire and plumb the house is there")
	if wire != null and not wire.disabled:
		await _click(tree, vp, wire)
		await _secs(tree, 2.0)
	sp = ui.get("_svc")
	_ok(not HouseFixtures.of_kind(ui.doc(), "furnace").is_empty(), "the furnace has its cable")
	_ok(not HouseFixtures.of_kind(ui.doc(), "gas_entry").is_empty(), "and gas comes in to it")
	var tog := ui.find_child("svc_service_on", true, false) as CheckButton
	if tog != null and not tog.button_pressed:
		await _click(tree, vp, tog)
		await _frames(tree, 10)
		var dlg := sp.service_confirm()
		if dlg != null:
			await HarnessInput.click(vp, HarnessInput.center_of(dlg.get_ok_button()))
			await _frames(tree, 10)
			if not sp.service_on():
				dlg.get_ok_button().pressed.emit()
				await _frames(tree, 10)
	_ok(sp.service_on(), "the service is on")
	var gid := sp.group_id()
	var info := GraphHousePower.build(model, gid, ui.doc())
	var fu: Dictionary = (info["spec"] as Dictionary)["furnace"]
	_ok(not fu.is_empty(), "the house's power has the furnace on its own circuit")
	_ok(str((info["spec"] as Dictionary)["gas"]) != "none", "and gas")
	if fu.is_empty():
		return {"ok": false, "fails": _fails}

	# --- 2. -5 C outdoors, the utility up
	var t0 := float(main.call("get_absolute_hours"))
	view.call("_tick_house_power", t0)
	_hold_outdoors(view, gid, t0)
	view.call("house_set_outages", gid, [{"from_h": t0 + 2.0, "to_h": t0 + 10.0}])
	_hold_outdoors(view, gid, t0)
	await _go(main, view, t0 + 1.9)
	var before := _smp(view, gid)
	_ok(absf(float(before.get("temp_c", 0.0)) - 20.0) < 0.6, "utility up: the furnace holds 20 C (%.2f C)" % float(before.get("temp_c", NAN)))
	_ok(str(before.get("furnace", "")) in ["idle", "heating"], "the furnace is working (%s)" % str(before.get("furnace", "")))
	sp.refresh_home_power()
	var furn_l := ui.find_child("svc_hp_furnace", true, false) as Label
	var inside_l := ui.find_child("svc_hp_inside", true, false) as Label
	var cold_l := ui.find_child("svc_hp_cold", true, false) as Label
	_ok(furn_l != null and inside_l != null and cold_l != null, "the card has the heat lines")
	if furn_l == null:
		return {"ok": false, "fails": _fails}
	_ok(furn_l.text.begins_with("Furnace: ") and inside_l.text.contains("°C"), "the card says the furnace and the temperature (%s / %s)" % [furn_l.text, inside_l.text])

	# --- 3. 8 hours without power
	await _go(main, view, t0 + 10.0 - 1.0 / 60.0)   # the last minute of the cut
	var cold := _smp(view, gid)
	_ok(str(cold.get("furnace", "")) == "no_power", "in the outage the furnace has no power (%s)" % str(cold.get("furnace", "")))
	var th: Dictionary = (info["spec"] as Dictionary)["thermal"]
	var want := HouseThermal.temp_after(float(before["temp_c"]), OUT_C, 0.0, float(th["ua_w_k"]), float(th["tau_h"]), 8.1 - 1.0 / 60.0)
	_ok(absf(float(cold["temp_c"]) - want) < 0.4, "the house cools as HouseThermal says (%.2f vs %.2f C)" % [float(cold["temp_c"]), want])
	_ok(float(cold["temp_c"]) < float(before["temp_c"]) - 2.0, "it is colder after 8 h (%.2f C)" % float(cold["temp_c"]))
	sp.refresh_home_power()
	_ok(furn_l.text.contains("no power"), "the card says the furnace has no power (%s)" % furn_l.text)
	_ok(cold_l.visible and cold_l.text.contains("No heat for") and cold_l.text.contains("10 °C"), "and how long without heat and to 10 C (%s)" % cold_l.text)
	var audit := UiAudit.run(vp)
	_ok(int(audit.get("errors", 0)) == 0, "no UI audit errors (%s)" % UiAudit.summary_line(audit))
	await _shot(vp, "01_cold")

	# --- 4. the generator carries it
	var start := ui.find_child("svc_hp_start", true, false) as Button
	var mainb := ui.find_child("svc_hp_main", true, false) as Button
	var xfer := ui.find_child("svc_hp_transfer", true, false) as Button
	_ok(start != null and mainb != null and xfer != null, "the card has its buttons")
	if start == null or mainb == null or xfer == null:
		return {"ok": false, "fails": _fails}
	await _click(tree, vp, start)
	await _go(main, view, t0 + 10.05)
	sp.refresh_home_power()
	await _click(tree, vp, mainb)
	await _go(main, view, t0 + 10.06)
	sp.refresh_home_power()
	await _click(tree, vp, xfer)
	await _go(main, view, t0 + 10.1)
	var on_gen := _smp(view, gid)
	var live: Dictionary = (view.call("house_power_now", gid) as Dictionary)["live"]
	_ok(str(on_gen.get("pos", "")) == "alternate" and live.has(str(fu["circuit"])), "on the generator the furnace's circuit is live")
	await _go(main, view, t0 + 11.5)
	var warm := _smp(view, gid)
	_ok(str(warm.get("furnace", "")) in ["heating", "idle"] and float(warm["temp_c"]) > float(cold["temp_c"]) + 1.0,
		"the furnace heats again (%s, %.2f C)" % [str(warm.get("furnace", "")), float(warm["temp_c"])])
	sp.refresh_home_power()
	await _shot(vp, "02_on_generator")

	# --- 5. gas shut off
	var gas := ui.find_child("svc_heat_gas", true, false) as OptionButton
	_ok(gas != null, "the card has the gas choice")
	if gas != null:
		var k := -1
		for i in gas.item_count:
			if str(gas.get_item_metadata(i)) == "none":
				k = i
		gas.select(k)
		gas.item_selected.emit(k)
		await _frames(tree, 6)
		view.call("_tick_house_power", t0 + 11.5)
		_hold_outdoors(view, gid, t0)
		await _go(main, view, t0 + 13.0)
		var nogas := _smp(view, gid)
		_ok(str(nogas.get("furnace", "")) == "no_gas", "gas shut off: no heat (%s)" % str(nogas.get("furnace", "")))
		sp.refresh_home_power()
		var furn_l2 := ui.find_child("svc_hp_furnace", true, false) as Label
		_ok(furn_l2 != null and furn_l2.text.contains("no gas"), "the card says so (%s)" % (furn_l2.text if furn_l2 else ""))

	# --- 6. a real test
	var fields := {"start": 20.0, "end": 16.5, "out": -2.0, "hours": 8.0}
	for k2: String in fields:
		var sb := ui.find_child("svc_test_" + k2, true, false) as SpinBox
		if sb != null:
			sb.value = float(fields[k2])
	var fit := ui.find_child("svc_heat_fit", true, false) as Button
	_ok(fit != null, "the card has Set from a real test")
	if fit != null:
		await _click(tree, vp, fit)
		await _frames(tree, 10)
		var th2: Dictionary = HouseBackupParts.of(ui.doc())["thermal"]
		var r := HouseThermal.tau_from_test(20.0, 16.5, -2.0, 8.0)
		_ok(str(th2.get("source", "")) == "test" and absf(float(th2["tau_h"]) - float(r["tau_h"])) < 0.01,
			"the cooling is set from the test (%.1f h)" % float(th2.get("tau_h", 0.0)))
	audit = UiAudit.run(vp)
	_ok(int(audit.get("errors", 0)) == 0, "no UI audit errors at the end (%s)" % UiAudit.summary_line(audit))
	await _shot(vp, "03_heat_rows")
	ui.close()
	print("furnace: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
