extends RefCounted

## The house that wires itself, with REAL clicks on a REAL world (sandbox). The house is the
## world's own placed one with the most things in it, else a demo house furnished here:
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_autowire_check.gd -Label home_autowire -Timeout 1500
## and at 720 (-UserArgs @("--window-size=1280x720")).
##  1. Wire and plumb the house (a click): fixtures, breakers and every planned run on the
##     graph and drawn where the plan says; Ctrl+Z takes it all out, Ctrl+Y puts it back;
##  2. Real pipes and cables, PVC, copper (the pickers): type, colour and material change;
##  3. a new washer, then taking it out: its taps, drain and outlet come and go by themselves;
##  4. power: a load on an automatic outlet reaches its breaker;
##  5. shots: the x-ray view, under the floor, in the world; UiAudit.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")
var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("autowire %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _pick(ui: HomeDesignerModal, tree: SceneTree, key: String, value: String) -> void:
	var o := ui.find_child("svc_opt_%s" % key, true, false) as OptionButton
	if o == null:
		_ok(false, "the palette has a %s picker" % key)
		return
	for i in o.item_count:
		if str(o.get_item_metadata(i)) == value:
			o.select(i)
			o.item_selected.emit(i)
	await _frames(tree, 10)


func _box(doc: Dictionary) -> Rect2:
	var b := Rect2()
	for nd: Variant in (HouseDoc.storey(doc, 0)["nodes"] as Dictionary):
		var p := HousePlan.pos(HouseDoc.storey(doc, 0), str(nd))
		b = Rect2(p, Vector2.ZERO) if b == Rect2() else b.expand(p)
	return b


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
	for e: Dictionary in HouseFixtures.all(d):
		HouseFixtures.remove(d, str((e["fx"] as Dictionary)["id"]))
	HousePlan.tag_room(HouseDoc.storey(d, 0), Vector2(-2.5, -2.0), "Bathroom", "bathroom")
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), d)
	spec["foundation"] = "stem"
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec, "collision_enabled": true}}, at.x, at.y, 0.0)
	await _frames(main.get_tree(), 30)
	var doc := HouseSpaces.house_doc(main, pid)
	HouseSpaces.sync(main, pid, doc)
	for f: Array in [["fridge", Vector2(1.0, -3.5), 0.0], ["stove", Vector2(2.2, -3.5), 0.0], ["sink", Vector2(3.4, -3.5), 0.0]]:
		HouseSpaces.place_fixture(main, pid, doc, f[0], f[1], f[2], 0)
	for f: Array in [["hf_toilet", Vector2(-1.0, -3.4), 0.0], ["hf_vanity", Vector2(-2.2, -3.5), 0.0], ["hf_shower", Vector2(-4.2, -3.3), 0.0]]:
		HouseSpaces.place_module(main, pid, doc, f[0], f[1], f[2], 0)
	await _frames(main.get_tree(), 20)
	return pid


## Stands the player in the house and holds the real x-ray key.
func _peek(main: Node, tree: SceneTree, vp: Viewport, mgr: ConduitManager, pid: String) -> void:
	var xr := main.get_node("HouseXray") as HouseXray
	var player := main.get_node("Player") as Node3D
	var doc := HouseSpaces.house_doc(main, pid)
	var xf: Transform3D = mgr.house_ctx(pid)["xf"]
	var q := _box(doc).get_center()
	for r: Dictionary in HouseRooms.rooms(doc):
		if str(r["type"]) in ["bathroom", "kitchen"] and int(r["storey"]) == 0:
			q = r["point"]
	player.global_position = xf * Vector3(q.x, 0.1, q.y)
	await _frames(tree, 20)
	HarnessInput.action_key("xray_peek", true)
	await _frames(tree, 10)
	var near := 0
	var lit := 0
	var model := HouseServices.model_of(main)
	for c: Dictionary in HouseServices.connections_of(model, pid):
		var mi: Variant = (mgr.get("_instances") as Dictionary).get(str(c["id"]))
		if mi == null or (mi as MeshInstance3D).mesh == null:
			continue
		if (mi as MeshInstance3D).mesh.get_aabb().grow(HouseXray.RADIUS_M - 0.5).has_point(player.global_position):
			near += 1
			if (mi as MeshInstance3D).is_visible_in_tree() and ConduitManager.is_house_xray_overlay((mi as MeshInstance3D).material_overlay):
				lit += 1
	_ok(xr.is_peeking() and near > 5 and lit == near, "holding the x-ray key shows every run near you, 3D wires on or off (%d of %d)" % [lit, near])
	var cam := Camera3D.new()             # the world may have been saved looking through the drone
	main.add_child(cam)
	cam.fov = 75.0
	var was := vp.get_camera_3d()
	cam.make_current()
	var c2 := _box(doc).get_center()
	cam.look_at_from_position(xf * Vector3(q.x, 1.6, q.y), xf * Vector3(c2.x, 0.4, c2.y))
	await _secs(tree, 0.6)
	await _shot(vp, "07_peek")
	if was != null:
		was.make_current()
	cam.queue_free()
	HarnessInput.action_key("xray_peek", false)
	await _frames(tree, 4)


func _runs_seen(mgr: ConduitManager, model: GraphModel, pid: String, doc: Dictionary) -> Dictionary:
	var wired := {}
	for c: Dictionary in HouseServices.connections_of(model, pid):
		wired[str(c.get("house_wire", ""))] = c
	var out := {"missing": [], "off": [], "undrawn": []}
	var xf: Transform3D = mgr.house_ctx(pid)["xf"]
	for r: Dictionary in doc.get("runs", []):
		if not wired.has(str(r["key"])):
			out["missing"].append(r["key"])
			continue
		var cid := str((wired[str(r["key"])] as Dictionary)["id"])
		var want := HouseAutowire.path_of(r)
		var got := mgr.run_corners(cid)
		if got.size() != want.size() or got[0].distance_to(xf * want[0]) > 0.01 or got[got.size() - 1].distance_to(xf * want[want.size() - 1]) > 0.01:
			out["off"].append(r["key"])
		var inst: Variant = (mgr.get("_instances") as Dictionary).get(cid)
		if inst == null or not is_instance_valid(inst) or (inst as MeshInstance3D).mesh == null or (inst as MeshInstance3D).mesh.get_surface_count() == 0:
			out["undrawn"].append(r["key"])
	return out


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
	var mgr := main.get_node("ConduitManager") as ConduitManager
	var model := HouseServices.model_of(main)
	var pid := _house_of(main)
	if pid == "":
		pid = await _demo(main)
	var before := HouseSpaces.house_doc(main, pid)
	print("autowire: house %s, %d things, %d fixtures" % [pid, HouseSpaces.items(main, pid, before).size(), HouseFixtures.all(before).size()])
	DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 30)
	var ui := main.get_node_or_null("UILayer/HomeDesignerLayer/HomeDesignerModal") as HomeDesignerModal
	_ok(ui != null and ui.is_open(), "the house designer opens on the house")
	if ui == null:
		return {"ok": false, "fails": _fails}
	if ui.shell().is_folded():
		ui.shell().show_left_popup()
		await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button("services")))
	ui.shell().hide_left_popup()
	await _frames(tree, 10)

	# --- 1. one click
	var b := ui.find_child("svc_auto", true, false) as Button
	_ok(b != null and not b.disabled, "Services has Wire and plumb the house")
	var rev := int(model.user_rev)
	var t0 := Time.get_ticks_msec()
	await _click(tree, vp, b)
	var ms: Array = []
	for _k in 25:
		var f0 := Time.get_ticks_msec()
		await tree.process_frame
		ms.append(Time.get_ticks_msec() - f0)
	print("autowire: the click took %d ms with its frames; the next frames %s" % [Time.get_ticks_msec() - t0, ms])
	await _secs(tree, 1.5)
	var doc := ui.doc()
	print("autowire: %s" % JSON.stringify(HouseAutowire.stats(doc)))
	_ok((doc.get("runs", []) as Array).size() > 10, "it laid %d wires and pipes" % (doc.get("runs", []) as Array).size())
	_ok(int(model.user_rev) != rev, "the graph has them")
	var seen := _runs_seen(mgr, model, pid, doc)
	_ok((seen["missing"] as Array).is_empty(), "each has its wire on the graph %s" % [seen["missing"]])
	_ok((seen["off"] as Array).is_empty(), "each lies where the plan put it %s" % [seen["off"]])
	_ok((seen["undrawn"] as Array).is_empty(), "and each is drawn %s" % [seen["undrawn"]])
	var idx := HouseServices.index(model, pid)
	_ok((idx["circuits"] as Dictionary).size() == int(HouseAutowire.stats(doc)["circuits"]), "a breaker a circuit (%d)" % (idx["circuits"] as Dictionary).size())
	var bad: Array = []
	for ch: Dictionary in ProcessChecks.run(model.items, model.connections):
		for id in ch.get("ids", []):
			if HouseServices.connections_of(model, pid).any(func(c: Dictionary) -> bool: return str(c["id"]) == str(id)):
				bad.append(ch["text"])
	_ok(bad.is_empty(), "the process checks find nothing wrong with them %s" % [bad.slice(0, 4)])
	await _shot(vp, "01_plan_service")
	var audit := UiAudit.run(vp)
	print("autowire: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "no UI audit errors")
	var n_runs := (doc["runs"] as Array).size()
	var svc: Object = ui.get("_svc")
	for what: String in ["clear_auto", "wire_house"]:
		for fn: String in ([what] if what == "clear_auto" else [what, "_replan", "sync", "changed"]):
			var t1u := Time.get_ticks_usec()
			svc.call(fn)
			print("autowire: %s took %d ms" % [fn, (Time.get_ticks_usec() - t1u) / 1000])
	await _secs(tree, 1.5)
	for _k in 2:
		await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 10)
	_ok((ui.doc()["runs"] as Array).size() == n_runs, "taking them out and putting them in again gives the same")
	await HarnessInput.key(vp, KEY_Z, true)
	await _secs(tree, 1.2)
	_ok((ui.doc().get("runs", []) as Array).size() == (before.get("runs", []) as Array).size() and (before.has("runs") or HouseServices.connections_of(model, pid).size() < n_runs / 2),
		"Ctrl+Z takes it all out (%d wires left)" % HouseServices.connections_of(model, pid).size())
	await HarnessInput.key(vp, KEY_Y, true)
	await _secs(tree, 1.2)
	_ok((ui.doc().get("runs", []) as Array).size() == n_runs, "Ctrl+Y puts it back")

	# --- 2. the real thing
	await _pick(ui, tree, "look", "real")
	var types := func() -> Dictionary:
		var t := {}
		for c: Dictionary in HouseServices.connections_of(model, pid):
			if str((c.get("conduit_style", {}) as Dictionary).get("plan_run", "")) != "":
				t[str(c["conduit_type"])] = int(t.get(str(c["conduit_type"]), 0)) + 1
		return t
	var t1: Dictionary = types.call()
	_ok(t1.has("romex") and t1.has("abs_dwv") and t1.has("pex_red") and t1.has("pex_blue"), "they are Romex, ABS and PEX: %s" % [t1])
	ui.set_tab(1)
	await _secs(tree, 1.0)
	ui.set_view_mode(HouseCut.XRAY)
	await _secs(tree, 0.8)
	await _shot(vp, "02_xray_real")
	var xr := ui.find_child("XrayRuns", true, false) as MeshInstance3D
	_ok(xr != null and xr.mesh.get_surface_count() == 1, "the x-ray view draws them")
	await _pick(ui, tree, "drain", "pvc")
	await _pick(ui, tree, "water", "copper")
	await _secs(tree, 0.8)
	var t2: Dictionary = types.call()
	_ok(t2.has("pvc_pipe") and t2.has("copper_type_l") and not t2.has("abs_dwv"), "then PVC and copper: %s" % [t2])
	await _shot(vp, "03_xray_pvc_copper")
	await _pick(ui, tree, "drain", "abs")
	await _pick(ui, tree, "water", "pex")

	# --- 3. it keeps up
	ui.set_tab(0)
	await _frames(tree, 6)
	var serves := func(uid: String) -> int: return HouseFixtures.all(ui.doc()).filter(func(e: Dictionary) -> bool: return uid != "" and str((e["fx"] as Dictionary).get("serves", "")).begins_with(uid)).size()
	var had := ui.furniture().map(func(i: Dictionary) -> String: return str(i["uid"]))
	var mid := ""
	for r: Dictionary in HouseRooms.rooms(ui.doc()):
		if int(r["storey"]) == 0 and float(r["area"]) > 6.0 and mid == "":
			var q: Vector2 = r["point"]
			ui._on_furnish_place("module:hf_vanity", q, 0.0, 0)
			await _frames(tree, 4)
			for i: Dictionary in ui.furniture():
				if not had.has(str(i["uid"])):
					mid = str(i["uid"])
	await _secs(tree, 4.0)
	_ok(mid != "" and serves.call(mid) >= 3, "a new vanity gets its water, drain and outlet (%d)" % serves.call(mid))
	seen = _runs_seen(mgr, model, pid, ui.doc())
	_ok((seen["missing"] as Array).is_empty() and (seen["off"] as Array).is_empty(), "wired in the world too %s" % [seen])
	ui._on_furnish_remove(mid)
	await _secs(tree, 2.0)
	_ok(serves.call(mid) == 0, "and taking it out takes them out")

	# --- 4. power through it
	var outlet := ""
	for r2: Dictionary in ui.doc()["runs"]:
		if str(r2["svc"]) == "power" and str(r2["from"]) != "" and str(HouseAutowire.choices_of(ui.doc())["auto"]) == "true":
			var e2 := HouseFixtures.find(ui.doc(), str(r2["to"]))
			if str((e2["fx"] as Dictionary)["kind"]) == "outlet":
				outlet = str(r2["to"])
	var grp := HouseServices.group_of(model, pid)
	var ctrl := ""
	for it: Dictionary in model.items:
		if str(it.get("type", "")) == "controller" and str(it.get("scope_id", "root")) == "root" and ctrl == "":
			ctrl = str(it["id"])
	if ctrl != "" and outlet != "" and PlacedLightPower.ac_available(main):
		model.add_connection({"polarity": "ac", "scope_id": "root", "source_item_id": ctrl, "source_handle_id": "acOutput",
			"target_item_id": str(grp["id"]), "target_handle_id": "ac_in"})
		HouseServices.set_test_load(main, pid, outlet, 500.0)
		await _secs(tree, 1.5)
		var bi := str((HouseServices.index(model, pid)["circuits"] as Dictionary).get(str((HouseFixtures.find(ui.doc(), outlet)["fx"] as Dictionary)["circuit"]), ""))
		var w := 0.0
		var ix: Dictionary = GraphAcLoad.delivered_index(model, tree)
		for c: Dictionary in model.connections:
			if str(c.get("target_item_id", "")) == bi:
				w += GraphAcLoad.delivered_watts_indexed(model, ix, c)
		_ok(w > 400.0, "500 W on an outlet at the far end of a circuit comes through its breaker (%.0f W)" % w)
		HouseServices.set_test_load(main, pid, outlet, 0.0)
	else:
		print("autowire: no site AC here: the power leg is skipped")

	# --- 5. in the world: the x-ray key held, with the 3D wires switched off
	ui.close()
	mgr.set_global_visibility(false)
	await _secs(tree, 1.5)
	await _peek(main, tree, vp, mgr, pid)
	mgr.set_global_visibility(true)
	(main.get_node("UILayer") as CanvasLayer).visible = false
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	var root := HouseView.find_root(prop)
	var xf: Transform3D = mgr.house_ctx(pid)["xf"]
	var cam := Camera3D.new()
	main.add_child(cam)
	cam.fov = 60.0
	cam.make_current()
	var fit := _box(HouseSpaces.house_doc(main, pid))
	var mid2 := fit.get_center()
	cam.look_at_from_position(xf * Vector3(mid2.x, 13.0, mid2.y + 9.0), xf * Vector3(mid2.x, 0.0, mid2.y))
	var v := HouseView.set_mode(root, HouseCut.XRAY, 0)
	if v != null:
		v.update_from_camera(cam)
	mgr.set_house_xray(pid, xf.origin, 60.0)
	await _secs(tree, 0.8)
	await _shot(vp, "04_world_xray")
	mgr.set_house_xray("", Vector3.ZERO, 0.0)
	prop.visible = false
	await _secs(tree, 0.5)
	await _shot(vp, "05_world_bare")
	cam.look_at_from_position(xf * Vector3(mid2.x, 0.9, mid2.y), xf * Vector3(mid2.x + 2.0, -0.2, mid2.y + 2.0))
	await _secs(tree, 0.3)
	await _shot(vp, "06_world_close")
	prop.visible = true
	HouseView.clear(root)
	cam.queue_free()
	(main.get_node("UILayer") as CanvasLayer).visible = true
	# --- 6. the same after the world is left and opened again
	if OS.get_cmdline_user_args().has("--autowire-reload"):
		var prev := tree.current_scene.get_instance_id()
		WorldSession.save_now(main)
		var why := WorldSession.launch(WorldSession.active_record())
		print("autowire: launch said '%s'" % [why])
		var main2: Node = await harness.call("_await_world_scene", prev)
		_ok(main2 != null, "the world opens again")
		if main2 != null:
			await _secs(tree, 6.0)
			main2.set("time_scale", 0.0)
			main2.set("day_time", 12.0)
			var mgr2 := main2.get_node("ConduitManager") as ConduitManager
			var seen2 := _runs_seen(mgr2, HouseServices.model_of(main2), pid, HouseSpaces.house_doc(main2, pid))
			_ok((seen2["missing"] as Array).is_empty() and (seen2["off"] as Array).is_empty() and (seen2["undrawn"] as Array).is_empty(), "every run is drawn again %s" % [seen2])
			await _peek(main2, tree, vp, mgr2, pid)
	print("autowire: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
