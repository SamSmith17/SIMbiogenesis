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
##  4. Ctrl+Z / Ctrl+Y; UiAudit with the directory open; shots.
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

	# --- 3. wired onto the breakers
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
	ui.close()
	print("panel: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
