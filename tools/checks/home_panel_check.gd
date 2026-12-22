extends RefCounted

## The house panel as built (F-061 P1), with REAL clicks (sandbox). The house is the world's
## own placed one with the most things in it, else a demo house furnished here:
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_panel_check.gd -Label home_panel -Timeout 1500
## and at 720 (-UserArgs @("--window-size=1280x720")).
##  1. Wire and plumb the house (a click), then the panel's card: Panel directory… (a click);
##  2. the directory: Fill with a sample (a click), a name typed into a free space with real
##     keys, Apply (a click): the panel's circuits and load_center, one undo step;
##  3. wire again: every circuit with something on it has its home run, and each home run
##     starts on ITS breaker's lug (within 5 mm), in the plan and drawn in the world; no two
##     circuits share a lug; breakers on the graph carry the directory's names;
##  4. Ctrl+Z / Ctrl+Y; UiAudit with the directory open; shots;
##  5. in the world (P2a): the 3D panel stands where the fixture is; the player walks up and the
##     crosshair takes the panel; the real Interact key opens its door; with the door open the
##     crosshair names a breaker, Interact turns it off (the graph breaker opens, a light on that
##     circuit loses power) and on again; Show inside; shots with the door shut, open, cover off.
## Never prints the house's address, its OSM tags or its building_spec.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")
var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("panel %s: %s" % ["PASS" if cond else "FAIL", what])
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
	var doc := HouseSpaces.house_doc(main, pid)
	HouseSpaces.sync(main, pid, doc)
	await _frames(main.get_tree(), 20)
	return pid


func _panel(doc: Dictionary) -> Dictionary:
	var ps := HouseFixtures.of_kind(doc, "panel")
	return ps[0] if not ps.is_empty() else {}


## Every home run against its breaker: {checked, off [names], shared, missing [names]}.
func _landings(mgr: ConduitManager, model: GraphModel, pid: String, doc: Dictionary) -> Dictionary:
	var pe := _panel(doc)
	var out := {"checked": 0, "off": [], "shared": false, "missing": [], "drawn_off": []}
	if pe.is_empty():
		return out
	var fx: Dictionary = pe["fx"]
	var lc := LoadCenter.of(fx)
	var fr := LoadCenter.frame_of(lc, HouseFixtures.pose(doc, int(pe["storey"]), fx))
	var wired := {}
	for c: Dictionary in HouseServices.connections_of(model, pid):
		wired[str(c.get("house_wire", ""))] = str(c["id"])
	var xf: Transform3D = mgr.house_ctx(pid)["xf"]
	var lugs := {}
	var with_members := {}
	for e: Dictionary in HouseFixtures.all(doc):
		var on := str((e["fx"] as Dictionary).get("circuit", ""))
		if on != "":
			with_members[on] = true
	var homes := {}          # circuit -> its first cable that starts inside the box
	var box_o: Vector3 = fr["o"]
	for r: Dictionary in doc.get("runs", []):
		var pth := HouseAutowire.path_of(r)
		if str(r.get("svc", "")) == "power" and not pth.is_empty() and pth[0].distance_to(box_o) < 0.4 \
				and not homes.has(str(r["circuit"])):
			homes[str(r["circuit"])] = r
	for c_v: Variant in fx.get("circuits", []):
		var c: Dictionary = c_v
		var cid := str(c["id"])
		var name := str(c.get("name", cid))
		if not with_members.has(cid):
			continue
		var b := LoadCenter.breaker_of(lc, cid)
		if b.is_empty() and not lc.is_empty() and not _room_for(lc, LoadCenter._poles_for(c)):
			print("panel: note: no room on the full panel for %s (said in the notes)" % name)
			continue
		if not homes.has(cid) or b.is_empty():
			(out["missing"] as Array).append(name)
			continue
		var lug := LoadCenter.to_house(fr, LoadCenter.terminal(lc, b))
		var k := "%.3f,%.3f,%.3f" % [lug.x, lug.y, lug.z]
		if lugs.has(k):
			out["shared"] = true
		lugs[k] = true
		var path := HouseAutowire.path_of(homes[cid])
		out["checked"] = int(out["checked"]) + 1
		if path.is_empty() or path[0].distance_to(lug) > 0.005:
			(out["off"] as Array).append(name)
		var conn := str(wired.get(str((homes[cid] as Dictionary)["key"]), ""))
		var got := mgr.run_corners(conn) if conn != "" else PackedVector3Array()
		if got.is_empty() or got[0].distance_to(xf * lug) > 0.005:
			(out["drawn_off"] as Array).append(name)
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
	print("panel: house %s, %d things, %d fixtures" % [pid, HouseSpaces.items(main, pid, before).size(), HouseFixtures.all(before).size()])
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

	# --- 1. wired, then the panel's card
	var auto := ui.find_child("svc_auto", true, false) as Button
	_ok(auto != null and not auto.disabled, "Services has Wire and plumb the house")
	if auto == null:
		return {"ok": false, "fails": _fails}
	await _click(tree, vp, auto)
	await _secs(tree, 1.5)
	var pe := _panel(ui.doc())
	_ok(not pe.is_empty(), "the house has a panel")
	if pe.is_empty():
		return {"ok": false, "fails": _fails}
	var panel_id := str((pe["fx"] as Dictionary)["id"])
	ui.select({"kind": "fixture", "id": panel_id, "storey": int(pe["storey"])})
	await _frames(tree, 10)
	var dir_btn := ui.find_child("svc_directory", true, false) as Button
	_ok(dir_btn != null, "the panel's card has Panel directory…")
	if dir_btn == null:
		return {"ok": false, "fails": _fails}
	await _click(tree, vp, dir_btn)
	await _frames(tree, 10)
	var ed := ui.find_child("HouseDirectoryEditor", true, false)
	_ok(ed != null, "the directory opens")
	if ed == null:
		return {"ok": false, "fails": _fails}
	await _shot(vp, "01_directory_as_wired")

	# --- 2. a sample, a typed name, Apply
	var smp := HarnessInput.find_button(ed, "Fill with a sample")
	_ok(smp != null, "the directory has Fill with a sample")
	if smp != null:
		await _click(tree, vp, smp)
		await _frames(tree, 10)
	var rows: Array = ed.call("rows")
	_ok(rows.size() >= 15, "the sample fills the panel (%d rows)" % rows.size())
	var free_name := ed.find_child("dir_name_20", true, false) as LineEdit
	_ok(free_name != null, "space 20 is free to type in")
	if free_name != null:
		await _click(tree, vp, free_name)
		for ch: String in "Workshop":
			var ev := InputEventKey.new()
			ev.pressed = true
			ev.unicode = ch.unicode_at(0)
			ev.keycode = OS.find_keycode_from_string(ch.to_upper())
			vp.push_input(ev, true)
			await tree.process_frame
			var up := ev.duplicate() as InputEventKey
			up.pressed = false
			vp.push_input(up, true)
			await tree.process_frame
		_ok(free_name.text == "Workshop", "a name typed with real keys lands in the field ('%s')" % free_name.text)
	var audit := UiAudit.run(vp)
	print("panel: ui audit (directory open) - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "no UI audit errors with the directory open")
	await _shot(vp, "02_directory_sample")
	await _drawn_panel(tree, vp, ed)
	var issues: Array = ed.call("issues")
	var bad := issues.filter(func(i: Dictionary) -> bool: return str(i["level"]) == "bad")
	_ok(bad.is_empty(), "the sample has nothing wrong %s" % [bad.map(func(i: Dictionary) -> String: return str(i["text"]))])
	var undo_before := (ui.get("_undo") as Array).size() if ui.get("_undo") is Array else -1
	var ap := HarnessInput.find_button(ed, "Apply")
	await _click(tree, vp, ap)
	await _secs(tree, 1.0)
	var fx: Dictionary = _panel(ui.doc()).get("fx", {})
	var lc: Variant = fx.get("load_center")
	_ok(lc is Dictionary and str((lc as Dictionary).get("source", "")) == "typed", "Apply writes the panel as built (source typed after typing)")
	var names := (fx.get("circuits", []) as Array).map(func(c: Dictionary) -> String: return str(c.get("name", "")))
	_ok(names.has("Furnace") and names.has("Workshop"), "the directory's circuits are the panel's: %s" % [names.slice(0, 6)])
	if undo_before >= 0:
		_ok((ui.get("_undo") as Array).size() == undo_before + 1, "Apply is one undo step")

	# --- 3. wired onto the breakers (the palette was built again by Apply)
	auto = ui.find_child("svc_auto", true, false) as Button
	_ok(auto != null, "Wire and plumb the house is still there after Apply")
	if auto == null:
		return {"ok": false, "fails": _fails}
	await _click(tree, vp, auto)
	await _secs(tree, 2.0)
	var doc := ui.doc()
	var land := _landings(mgr, model, pid, doc)
	print("panel: %d home runs checked" % int(land["checked"]))
	_ok(int(land["checked"]) > 0, "home runs to check (%d)" % int(land["checked"]))
	_ok((land["missing"] as Array).is_empty(), "every circuit with something on it has its home run %s" % [land["missing"]])
	_ok((land["off"] as Array).is_empty(), "each home run starts on its own breaker's lug %s" % [land["off"]])
	_ok((land["drawn_off"] as Array).is_empty(), "and is drawn from there in the world %s" % [land["drawn_off"]])
	_ok(not bool(land["shared"]), "no two circuits share a lug")
	var idx := HouseServices.index(model, pid)
	var breaker_names: Array = []
	for cid: String in idx["circuits"]:
		breaker_names.append(str((model.get_item(str(idx["circuits"][cid])).get("specs", {}) as Dictionary).get("name", "")))
	_ok(breaker_names.has("Furnace · 15 A"), "the breakers carry the directory's names: %s" % [breaker_names.slice(0, 5)])
	var notes: Variant = ui.get("_svc").get("_notes") if ui.get("_svc") != null else []
	print("panel: notes %s" % [notes])
	await _shot(vp, "03_plan_wired")
	ui.set_tab(1)
	await _secs(tree, 1.0)
	ui.set_view_mode(HouseCut.XRAY)
	await _secs(tree, 0.8)
	await _shot(vp, "04_xray")
	ui.set_tab(0)
	await _frames(tree, 6)

	# --- 4. undo / redo
	var n_c := (fx.get("circuits", []) as Array).size()
	await HarnessInput.key(vp, KEY_Z, true)       # the second wiring
	await HarnessInput.key(vp, KEY_Z, true)       # the directory
	await _secs(tree, 1.2)
	var fx0: Dictionary = _panel(ui.doc()).get("fx", {})
	_ok(not (fx0.get("load_center") is Dictionary and str((fx0["load_center"] as Dictionary).get("source", "")) == "typed"),
		"Ctrl+Z takes the directory out")
	await HarnessInput.key(vp, KEY_Y, true)
	await _secs(tree, 1.2)
	var fx1: Dictionary = _panel(ui.doc()).get("fx", {})
	_ok((fx1.get("circuits", []) as Array).size() == n_c, "Ctrl+Y puts it back")
	ui.apply()
	await _secs(tree, 1.5)
	ui.close()
	await _frames(tree, 20)

	# --- 5. the panel in 3D (F-061 P2a): walk up, open it, switch a breaker off and on
	await _world_panel(main, tree, vp, model, pid)
	print("panel: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


func _face(player: CharacterBody3D, at: Vector3) -> void:
	var cam := player.get_viewport().get_camera_3d()
	var eye := cam.global_position if cam != null else player.global_position + Vector3(0, 1.7, 0)
	var dir := at - eye
	player.rotation.y = atan2(-dir.x, -dir.z)
	if cam != null:
		cam.rotation.x = atan2(dir.y, Vector2(dir.x, dir.z).length())


## Aims at `at` until the crosshair's door focus is `node` at index `want` (-1 = any).
func _aim(tree: SceneTree, player: CharacterBody3D, focus: Node, node: Node, at: Vector3, want: int) -> bool:
	for _try in 90:
		_face(player, at)
		await tree.physics_frame
		if _try > 8 and bool(focus.call("has_door_focus")) and focus.get("_door_focus") == node \
				and (want < 0 or int(focus.get("_door_focus_idx")) == want):
			return true
	return false


func _prompt(main: Node) -> String:
	var ch := main.get_node_or_null("UILayer/CrosshairUI")
	return str(ch.call("get_prompt_text")) if ch != null and ch.has_method("get_prompt_text") else ""


func _world_panel(main: Node, tree: SceneTree, vp: Viewport, model: GraphModel, pid: String) -> void:
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	var lcn: LoadCenterNode = null
	if prop != null:
		for n: Node in tree.get_nodes_in_group("vehicle_walk_in"):
			if n is LoadCenterNode and prop.is_ancestor_of(n):
				lcn = n
				break
	_ok(lcn != null, "the placed house has its panel in 3D")
	if lcn == null:
		return
	var doc := HouseSpaces.house_doc(main, pid)
	var pe := _panel(doc)
	var fx: Dictionary = pe.get("fx", {})
	_ok(lcn.panel_id == str(fx.get("id", "")) and lcn.breaker_count() == (LoadCenter.of(fx)["breakers"] as Array).size(),
		"the 3D panel is the fixture's, with a handle for each breaker (%d)" % lcn.breaker_count())
	var player := main.get_node_or_null("Player") as CharacterBody3D
	var focus: Node = player.get_node_or_null("InteractionFocus") if player != null else null
	_ok(player != null and focus != null, "a player with a crosshair")
	if player == null or focus == null:
		return
	var p0 := player.global_position
	# a world saved with the drone up looks through the drone's camera: land it
	if bool(player.get("is_fpv_drone_mode")) and player.has_method("toggle_remote_drone_view"):
		player.call("toggle_remote_drone_view")
		await _frames(tree, 20)
	var out := lcn.global_transform.basis.z.normalized()
	var flat := Vector3(out.x, 0.0, out.z).normalized()
	var centre := lcn.global_position
	var feet_y := centre.y - float((HouseFixtures.KINDS["panel"] as Dictionary)["y"])
	player.global_position = Vector3(centre.x, feet_y + 0.05, centre.z) + flat * 0.95
	player.velocity = Vector3.ZERO
	await _frames(tree, 10)
	var got := await _aim(tree, player, focus, lcn, centre, 0)
	_ok(got, "the crosshair takes the panel, not a door beside it")
	_ok(_prompt(main).contains("Open the panel"), "the prompt offers to open it (\"%s\")" % _prompt(main))
	await _shot(vp, "05_panel_shut")
	await HarnessInput.press_action("interact")
	await _frames(tree, 60)
	_ok(lcn.is_open() and lcn.open_fraction() > 0.95, "Interact opens the panel door")
	await _shot(vp, "06_panel_open")
	# a breaker with a light on its circuit, else the first with a graph twin
	var lights := {}
	for e: Dictionary in HouseFixtures.of_kind(doc, "light"):
		lights[str((e["fx"] as Dictionary).get("circuit", ""))] = str((e["fx"] as Dictionary).get("id", ""))
	var idx := HouseServices.index(model, pid)
	var pick := -1
	for i in lcn.breaker_count():
		var c_id := str(lcn.breaker_at(i).get("circuit", ""))
		if not (idx["circuits"] as Dictionary).has(c_id):
			continue
		if pick < 0 or lights.has(c_id):
			pick = i
			if lights.has(c_id):
				break
	_ok(pick >= 0, "a breaker with a graph twin to switch")
	if pick < 0:
		player.global_position = p0
		return
	var b := lcn.breaker_at(pick)
	var cid := str(b["circuit"])
	var bid := str((idx["circuits"] as Dictionary)[cid])
	var ps := LoadCenter.space_pose(lcn._lc, int(b["space"]), int(b.get("poles", 1)), str(b.get("half", "")))
	var sc: Vector2 = ps["centre"]
	var at := lcn.global_transform * Vector3(sc.x, sc.y, 0.0)
	got = await _aim(tree, player, focus, lcn, at, pick + 1)
	_ok(got, "with the door open the crosshair takes breaker %d" % int(b["space"]))
	var pr := _prompt(main)
	_ok(pr.contains("Turn off %d:" % int(b["space"])), "the prompt names it (\"%s\")" % pr)
	var light_id := str((HouseServices.index(model, pid)["fixtures"] as Dictionary).get(str(lights.get(cid, "")), ""))
	var lit_before := light_id != "" and GraphAcLoad._reachable_ac_load_ids(model).has(light_id)
	var hx0 := lcn.handle_node(pick).transform
	await HarnessInput.press_action("interact")
	await _frames(tree, 12)
	var bsp: Dictionary = model.get_item(bid).get("specs", {}) as Dictionary
	_ok(not BreakerTrip.is_closed(bsp), "Interact turns the breaker off on the graph")
	_ok(not lcn.handle_node(pick).transform.is_equal_approx(hx0), "the handle moves to off")
	if lit_before:
		_ok(not GraphAcLoad._reachable_ac_load_ids(model).has(light_id), "the light on that circuit loses power")
	else:
		print("panel: note: no powered light on breaker %d to watch (the house has no supply wired)" % int(b["space"]))
	await _shot(vp, "07_breaker_off")
	got = await _aim(tree, player, focus, lcn, at, pick + 1)
	_ok(_prompt(main).contains("Turn on %d:" % int(b["space"])), "now it offers to turn it on (\"%s\")" % _prompt(main))
	await HarnessInput.press_action("interact")
	await _frames(tree, 12)
	_ok(BreakerTrip.is_closed(model.get_item(bid).get("specs", {}) as Dictionary), "Interact turns it on again")
	if lit_before:
		_ok(GraphAcLoad._reachable_ac_load_ids(model).has(light_id), "and the light has power again")
	lcn.set_show_inside(true)
	await _frames(tree, 6)
	_ok(lcn.show_inside() and lcn.is_open() and lcn.breaker_count() > 0, "Show inside takes the cover off and keeps the breakers")
	await _shot(vp, "08_cover_off")
	lcn.set_show_inside(false)
	var ab: Variant = main.get("ambient_energy_mult")
	if ab != null:
		main.set("ambient_energy_mult", 0.02)
		await _frames(tree, 10)
		await _shot(vp, "09_panel_dark")
		main.set("ambient_energy_mult", ab)
	await _review_shots(main, tree, vp, lcn, player)
	await _card_click(main, tree, vp, lcn, player, focus, pid)
	player.global_position = p0
	player.velocity = Vector3.ZERO


## F-061 P2b: the four shots the look is reviewed by, from one fixed camera 0.9 m in front
## of the panel and a little to its right: door shut, door open, cover off; then the
## x-ray from the room behind the panel's wall.
func _review_shots(main: Node, tree: SceneTree, vp: Viewport, lcn: LoadCenterNode, player: CharacterBody3D) -> void:
	var xf := lcn.global_transform
	var cam := Camera3D.new()
	cam.name = "PanelReviewCam"
	cam.fov = 50.0
	main.add_child(cam)
	cam.global_position = xf * Vector3(0.22, 0.10, 0.90)
	cam.look_at(xf * Vector3(0.0, 0.0, 0.0), xf.basis.y.normalized())
	# every HUD layer off for the review shots, put back after
	var hidden: Array = []
	for n: Node in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var pcam0 := vp.get_camera_3d()
	cam.make_current()
	# the player out of the review camera's view
	var p_back := player.global_position
	player.global_position = p_back + xf.basis.x.normalized() * 3.0
	player.velocity = Vector3.ZERO
	lcn.snap_open(false)
	lcn.set_show_inside(false)
	await _frames(tree, 20)
	await _shot(vp, "10_review_shut")
	lcn.snap_open(true)
	await _frames(tree, 12)
	await _shot(vp, "11_review_open")
	lcn.set_show_inside(true)
	await _frames(tree, 12)
	_ok(lcn.get_node_or_null("Detail") != null and lcn.show_inside(), "the cover-off view is drawn")
	await _shot(vp, "12_review_cover_off")
	lcn.set_show_inside(false)
	lcn.snap_open(false)
	if pcam0 != null and is_instance_valid(pcam0):
		pcam0.make_current()
	cam.queue_free()
	# the room behind the wall: stand 1.6 m back, face the panel, hold the x-ray key
	var out := xf.basis.z.normalized()
	var flat := Vector3(out.x, 0.0, out.z).normalized()
	var feet_y := xf.origin.y - float((HouseFixtures.KINDS["panel"] as Dictionary)["y"])
	player.global_position = Vector3(xf.origin.x, feet_y + 0.05, xf.origin.z) - flat * 1.6
	player.velocity = Vector3.ZERO
	await _frames(tree, 10)
	_face(player, xf.origin)
	var pcam := player.get_node_or_null("CameraArm/Camera3D") as Camera3D
	if pcam != null:
		var aim := xf.origin - pcam.global_position
		pcam.rotation.x = atan2(aim.y, Vector2(aim.x, aim.z).length())
	await _frames(tree, 10)
	var down := HarnessInput.action_key("xray_peek", true)
	await _frames(tree, 14)
	var xr := main.get_node_or_null("HouseXray")
	_ok(down and (xr == null or bool(xr.call("is_peeking"))), "holding the x-ray key from the next room")
	var look_from := player.get_viewport().get_camera_3d().global_position
	_ok(lcn.door_at(look_from, (xf.origin - look_from).normalized()) < 0,
		"from behind the wall the crosshair cannot open the panel")
	await _shot(vp, "13_review_xray")
	HarnessInput.action_key("xray_peek", false)
	await _frames(tree, 6)
	for n: Variant in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true


## The editor is laid out as the panel: odd spaces' fields left of the drawn box, even
## spaces' right, each beside its breaker; a REAL click on a drawn breaker names it.
func _drawn_panel(tree: SceneTree, vp: Viewport, ed: Node) -> void:
	var sl := ed.find_child("dir_box_2", true, false) as Control        # spaces 5 and 6
	var n5 := ed.find_child("dir_name_5", true, false) as Control
	var n6 := ed.find_child("dir_name_6", true, false) as Control
	_ok(sl != null and n5 != null and n6 != null, "the editor draws the panel, row by row, with the spaces' fields")
	if sl == null or n5 == null or n6 == null:
		return
	var p := sl.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(sl)
		p = p.get_parent()
	await _frames(tree, 6)
	var rs := sl.get_global_rect()
	var r5 := n5.get_global_rect()
	var r6 := n6.get_global_rect()
	var mid5 := r5.get_center().y
	_ok(r5.end.x <= rs.position.x + 1.0 and r6.position.x >= rs.end.x - 1.0,
		"space 5's fields are left of the drawn panel, space 6's right of it")
	_ok(mid5 >= rs.position.y - 1.0 and mid5 <= rs.end.y + 1.0 and absf(r6.get_center().y - mid5) < 2.0,
		"space 5 and 6 sit beside their own row of the panel")
	# a click on the drawn breaker of space 5, then 6
	var bw: float = float(sl.get("BRK_W")) if sl.get("BRK_W") != null else 76.0
	var busw: float = 14.0
	var lx := sl.size.x * 0.5 - busw * 0.5 - 2.0 - bw * 0.5
	var rx := sl.size.x * 0.5 + busw * 0.5 + 2.0 + bw * 0.5
	await HarnessInput.click(vp, sl.get_global_transform() * Vector2(lx, sl.size.y * 0.5))
	await _frames(tree, 6)
	_ok(n5.has_focus(), "a click on space 5's breaker puts the cursor in its name")
	await HarnessInput.click(vp, sl.get_global_transform() * Vector2(rx, sl.size.y * 0.5))
	await _frames(tree, 6)
	_ok(n6.has_focus(), "a click on space 6's breaker puts the cursor in its name")
	await _shot(vp, "02b_directory_drawn_panel")


## In the house: the card on the open door, aimed at, lights and offers to be edited; a
## REAL left click opens the directory over the Home designer, and Apply closes both.
func _card_click(main: Node, tree: SceneTree, vp: Viewport, lcn: LoadCenterNode, player: CharacterBody3D,
		focus: Node, pid: String) -> void:
	var xf := lcn.global_transform
	var out := xf.basis.z.normalized()
	var flat := Vector3(out.x, 0.0, out.z).normalized()
	var feet_y := xf.origin.y - float((HouseFixtures.KINDS["panel"] as Dictionary)["y"])
	player.global_position = Vector3(xf.origin.x, feet_y + 0.05, xf.origin.z) + flat * 0.95
	player.velocity = Vector3.ZERO
	lcn.snap_open(true)
	await _frames(tree, 10)
	var cc := LoadCenterParts.card_rect(lcn._lc).get_center()
	var card_w := xf * (LoadCenterParts.door_xf(lcn._lc, 1.0) * Vector3(cc.x, cc.y, -0.0016))
	var got := await _aim(tree, player, focus, lcn, card_w, LoadCenterNode.CARD_IDX)
	var cam0 := vp.get_camera_3d()
	if cam0 != null:
		var eye := cam0.global_position
		var dr := (card_w - eye).normalized()
		for n: Node in tree.get_nodes_in_group("vehicle_walk_in"):
			var i := int(n.call("door_at", eye, dr))
			if i >= 0:
				print("panel: card aim: %s idx %d dist %.3f (card at %.3f)" % [n.name, i, float(n.call("door_dist", i)) if n.has_method("door_dist") else -1.0, eye.distance_to(card_w)])
	_ok(got, "the crosshair takes the directory card on the open door")
	_ok(_prompt(main).contains("Edit the circuit directory"), "it offers to edit the directory (\"%s\")" % _prompt(main))
	var glow := lcn.get_node_or_null("Door/Card/CardGlow") as Node3D
	_ok(glow != null and glow.visible, "the card lights while it is aimed at")
	await _shot(vp, "14_card_aimed")
	if not got:
		return
	var centre := vp.get_visible_rect().size * 0.5
	await HarnessInput.mouse_press(vp, centre, true)
	await _frames(tree, 2)
	await HarnessInput.mouse_press(vp, centre, false)
	await _frames(tree, 20)
	var ui := main.find_child("HomeDesignerModal", true, false)
	var ed: Node = ui.find_child("HouseDirectoryEditor", true, false) if ui != null else null
	_ok(ui != null and bool(ui.call("is_open")) and ed != null and bool(ed.get("_from_world")),
		"a click on the card opens the directory over the house's designer")
	if ed == null:
		return
	await _shot(vp, "15_card_opened_directory")
	var ap := HarnessInput.find_button(ed, "Apply")
	if ap != null:
		await _click(tree, vp, ap)
		await _secs(tree, 1.5)
	_ok(not bool(ui.call("is_open")) and (not is_instance_valid(ed) or ed.is_queued_for_deletion()),
		"Apply closes the directory and the designer")
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	var again := false
	if prop != null:
		for n: Node in tree.get_nodes_in_group("vehicle_walk_in"):
			if n is LoadCenterNode and prop.is_ancestor_of(n):
				again = true
	_ok(again, "the house still has its panel after Apply")


## Whether the panel has room left for a breaker of `poles` (a 2-pole takes n and n + 2).
func _room_for(lc: Dictionary, poles: int) -> bool:
	var occ := LoadCenter.occupancy(lc)
	var free := func(n: int) -> bool:
		return n <= int(lc.get("spaces", 20)) and not occ.has("%d:a" % n) and not occ.has("%d:b" % n)
	for n in range(1, int(lc.get("spaces", 20)) + 1):
		if free.call(n) and (poles < 2 or free.call(n + 2)):
			return true
	return false
