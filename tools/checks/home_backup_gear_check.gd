extends RefCounted

## A house's backup power gear (F-061 P3a: meter, generator inlet, transfer, pad, generator,
## cord; look only), with REAL clicks (sandbox). The house is the world's own placed one with
## the most things in it, else a demo house:
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_backup_gear_check.gd -Label home_backup -Timeout 1500
## and at 720 (-UserArgs @("--window-size=1280x720")).
##  1. Services → Place for me (a click): a meter and an inlet on the outside face, the inlet
##     0.9 m over the ground, the generator placed, an interlock's 2-pole generator breaker,
##     nothing placed that the rules call bad; one undo step;
##  2. the Generator tool, a click on the plan 2 m out from a window: the 20 ft rule is broken
##     and said; a real drag of the generator out to 9 m clears it; the cord too short is said;
##  3. Wire and plumb the house (a click): the meter's and the inlet's cables run to the panel,
##     on the graph too; UiAudit with the palette open;
##  4. Apply: in the world the house has its pad, generator and cord (HouseBackupNode);
##     a shot from a camera in the yard.
## Never prints the house's address, its OSM tags or its building_spec.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")
var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("backup %s: %s" % ["PASS" if cond else "FAIL", what])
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


## A plan point on the canvas, in viewport pixels.
func _vp_at(cv: Control, p: Vector2) -> Vector2:
	return cv.get_global_transform_with_canvas() * (cv.call("to_screen", p) as Vector2)


func _bad(issues: Array, rule: String) -> bool:
	for i: Dictionary in issues:
		if str(i["rule"]) == rule and str(i["level"]) == "bad":
			return true
	return false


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
	var pid := _house_of(main)
	if pid == "":
		pid = await _demo(main)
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
	var svc_panel: HouseServicesPanel = ui.get("_svc")
	var cv := ui.get("_canvas") as HousePlanCanvas
	var gfn: Callable = svc_panel.ground_fn()
	_ok(not is_nan(float(gfn.call(Vector2.ZERO))), "the designer reads the ground under the house")

	# --- 1. Place for me
	var auto := ui.find_child("svc_backup_auto", true, false) as Button
	_ok(auto != null, "Services has Place for me")
	if auto == null:
		return {"ok": false, "fails": _fails}
	var undo_before := (ui.get("_undo") as Array).size()
	await _click(tree, vp, auto)
	await _secs(tree, 1.0)
	var doc := ui.doc()
	var meters := HouseFixtures.of_kind(doc, "meter")
	var inlets := HouseFixtures.of_kind(doc, "gen_inlet")
	_ok(meters.size() == 1 and inlets.size() == 1, "a meter and an inlet are placed (%d, %d)" % [meters.size(), inlets.size()])
	if meters.is_empty() or inlets.is_empty():
		return {"ok": false, "fails": _fails}
	var outside := true
	for e: Dictionary in meters + inlets:
		var fx: Dictionary = e["fx"]
		outside = outside and HouseBackupParts.outside_side(HouseDoc.storey(doc, int(e["storey"])), str(fx["wall"])) == str(fx["side"])
	_ok(outside, "both on the outside face of an outer wall")
	var ifx: Dictionary = inlets[0]["fx"]
	var hg := HouseBackupParts.height_over_ground(doc, ifx, gfn)
	_ok(absf(hg - 0.9) < 0.05, "the inlet 0.9 m over the ground (%.2f)" % hg)
	var svc := HouseBackupParts.of(doc)
	_ok(bool((svc["generator"] as Dictionary)["placed"]), "the generator is put down on its pad")
	var lc := LoadCenter.of(HouseFixtures.of_kind(doc, "panel")[0]["fx"]) if not HouseFixtures.of_kind(doc, "panel").is_empty() else {}
	var gen_in := 0
	for b: Dictionary in lc.get("breakers", []):
		if str(b.get("role", "")) == "gen_in" and int(b.get("poles", 1)) == 2:
			gen_in += 1
	_ok(gen_in == 1, "the interlock's 2-pole generator breaker is in the panel")
	var issues := svc_panel.backup_issues()
	var bad := issues.filter(func(i: Dictionary) -> bool: return str(i["level"]) == "bad")
	_ok(bad.is_empty(), "nothing it placed is bad %s" % [bad.map(func(i: Dictionary) -> String: return str(i["text"]))])
	_ok((ui.get("_undo") as Array).size() == undo_before + 1, "Place for me is one undo step")
	var checks_box := ui.find_child("svc_backup_checks", true, false)
	_ok(checks_box != null and checks_box.get_child_count() > 0, "the checks are listed under the gear")
	await _shot(vp, "01_placed_for_me")

	# --- 2. the 20 ft rule: a click 2 m out from a window, then a real drag away
	var ops := HouseBackupParts.openings(doc)
	var n_all := 0
	for si in HouseDoc.count(doc):
		n_all += (HouseDoc.storey(doc, si).get("openings", {}) as Dictionary).size()
	print("backup: %d storeys, %d openings in the plan, %d on outer walls %s" % [HouseDoc.count(doc), n_all, ops.size(),
		ops.map(func(o: Dictionary) -> String: return "%s@%d" % [o["kind"], int(o["storey"])])])
	var win: Dictionary = {}
	for want: String in ["window", "door"]:
		for o: Dictionary in ops:
			if win.is_empty() and int(o.get("storey", 0)) == 0 and str(o.get("kind", "")) == want:
				win = o
	if win.is_empty():
		# no opening drawn in the plan: the rule measures from the wall, so the check does too
		var fp0 := HouseDoc.storey_footprint(doc, 0)
		var best := -1.0
		for i in fp0.size():
			var a0 := fp0[i]
			var b0 := fp0[(i + 1) % fp0.size()]
			if a0.distance_to(b0) > best:
				best = a0.distance_to(b0)
				win = {"kind": "wall", "a": a0, "b": b0, "storey": 0, "id": ""}
		print("backup: note: the plan has no doors or windows; using the longest wall")
	_ok(not win.is_empty(), "the house has a ground-floor window, door or wall to measure from")
	var wword := str(win.get("kind", "window"))
	if not win.is_empty():
		var a: Vector2 = win["a"]
		var b: Vector2 = win["b"]
		var mid := (a + b) * 0.5
		var dir := (b - a).normalized()
		var out_n := Vector2(-dir.y, dir.x)
		var fp := HouseDoc.storey_footprint(doc, 0)
		if Geometry2D.is_point_in_polygon(mid + out_n * 0.5, fp):
			out_n = -out_n
		var near_p := mid + out_n * 2.0
		cv.frame_points(PackedVector2Array([mid, mid + out_n * 10.0, a, b]))
		await _frames(tree, 6)
		var gb := ui.find_child("svc_generator", true, false) as Button
		_ok(gb != null, "Services has the Generator tool")
		if gb != null:
			await _click(tree, vp, gb)
			await _frames(tree, 4)
			await HarnessInput.click(vp, _vp_at(cv, near_p))
			await _secs(tree, 0.8)
			var at := HouseBackupParts.gen_pos(HouseBackupParts.of(ui.doc()))
			_ok(at.distance_to(near_p) < 0.4, "a click puts the generator there (%.2f m off)" % at.distance_to(near_p))
			issues = svc_panel.backup_issues()
			_ok(_bad(issues, "openings"), "2 m from a %s breaks the 20 ft rule, and it is said" % wword)
			_ok(cv.backup_level == "bad", "the generator is drawn as bad on the plan")
			await _shot(vp, "02_near_window")
			var far_p := mid + out_n * 9.0
			await HarnessInput.drag(vp, _vp_at(cv, at), _vp_at(cv, far_p), 16)
			await _secs(tree, 0.8)
			var at2 := HouseBackupParts.gen_pos(HouseBackupParts.of(ui.doc()))
			_ok(at2.distance_to(far_p) < 0.4, "a real drag moves it (%.2f m off)" % at2.distance_to(far_p))
			var gap := HouseBackupParts.poly_seg_dist(HouseBackupParts.gen_poly(HouseBackupParts.of(ui.doc())), win["a"], win["b"])
			_ok(gap >= 6.1, "9 m out, it is %.1f m from that %s: past 20 ft" % [gap, wword])
			svc_panel.call("_on_cord", 6.1)
			await _frames(tree, 6)
			var cd := HouseBackupParts.cord(ui.doc(), gfn)
			if bool(cd.get("ok", false)) and not bool(cd["reaches"]):
				_ok(_bad(svc_panel.backup_issues(), "cord"), "a 20 ft cord that does not reach is said")
			svc_panel.call("_on_cord", HouseBackupParts.CORD_DEFAULT_M)
			svc_panel.place_for_me()
			await _secs(tree, 1.0)
			var left := svc_panel.backup_issues().filter(func(i: Dictionary) -> bool: return str(i["level"]) == "bad")
			_ok(left.is_empty(), "with a 30 ft cord, Place for me leaves nothing bad %s" % [left.map(func(i: Dictionary) -> String: return str(i["text"]))])
			await _shot(vp, "03_dragged_away")

	# --- 3. wired: the meter's and the inlet's cables
	var wire := ui.find_child("svc_auto", true, false) as Button
	_ok(wire != null and not wire.disabled, "Wire and plumb the house is there")
	if wire != null:
		await _click(tree, vp, wire)
		await _secs(tree, 2.0)
	doc = ui.doc()
	var runs := (doc.get("runs", []) as Array).filter(func(r: Dictionary) -> bool: return bool(r.get("backup", false)))
	var mid_ := str((HouseFixtures.of_kind(doc, "meter")[0]["fx"] as Dictionary)["id"])
	var iid := str((HouseFixtures.of_kind(doc, "gen_inlet")[0]["fx"] as Dictionary)["id"])
	var froms := runs.map(func(r: Dictionary) -> String: return str(r["from"]))
	_ok(froms.has(mid_) and froms.has(iid), "the meter's and the inlet's cables are laid (%d)" % runs.size())
	var wired := 0
	for c: Dictionary in HouseServices.connections_of(model, pid):
		if str(c.get("house_wire", "")).begins_with("backup:"):
			wired += 1
	_ok(wired >= 2, "and wired on the graph (%d)" % wired)
	var audit := UiAudit.run(vp)
	print("backup: ui audit (services) - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "no UI audit errors with the Services palette open")
	await _shot(vp, "04_wired")

	# a transfer switch, so the garage wall has one to show
	svc_panel.call("_on_transfer", "manual")
	await _frames(tree, 4)
	_ok(not HouseFixtures.of_kind(ui.doc(), "transfer_switch").is_empty(), "choosing a transfer switch puts one beside the panel")

	# --- 4. in the world
	ui.apply()
	await _secs(tree, 2.0)
	ui.close()
	await _frames(tree, 30)
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	var node: Node3D = prop.find_child(HouseBackupNode.NAME, true, false) as Node3D if prop != null else null
	_ok(node != null, "the placed house has its pad, generator and cord")
	if node != null:
		var mi := node.get_node_or_null("Mesh") as MeshInstance3D
		_ok(mi != null and mi.mesh != null and mi.mesh.get_surface_count() >= 4, "drawn: %d surfaces" % (mi.mesh.get_surface_count() if mi != null and mi.mesh != null else 0))
		var player := main.get_node_or_null("Player") as CharacterBody3D
		if player != null and bool(player.get("is_fpv_drone_mode")) and player.has_method("toggle_remote_drone_view"):
			player.call("toggle_remote_drone_view")
			await _frames(tree, 20)
		# the camera looks at the generator from the yard, away from the house's middle
		var svc_w := HouseBackupParts.of(ui.doc())
		var gp := HouseBackupParts.gen_pos(svc_w)
		var top := float(HouseBackupParts.stored_ground_fn(ui.doc()).call(gp)) + 0.4
		var c := node.global_transform * Vector3(gp.x, top, gp.y)
		var fpw := HouseDoc.storey_footprint(ui.doc(), 0)
		var mid_p := Vector2.ZERO
		for q in fpw:
			mid_p += q / float(fpw.size())
		var hx := node.global_transform * Vector3(mid_p.x, top, mid_p.y)
		var away := Vector3(c.x - hx.x, 0.0, c.z - hx.z).normalized()
		if away.length() < 0.1:
			away = Vector3.BACK
		var cam := Camera3D.new()
		cam.fov = 55.0
		main.add_child(cam)
		cam.global_position = c + away * 4.0 + Vector3(0, 2.0, 0) + away.cross(Vector3.UP) * 1.5
		cam.look_at(c, Vector3.UP)
		var hidden: Array = []
		for n: Node in main.find_children("*", "CanvasLayer", true, false):
			if n is StyleLabelOverlay:
				continue                 # a painted style draws the world's labels here
			if (n as CanvasLayer).visible:
				(n as CanvasLayer).visible = false
				hidden.append(n)
		var pcam := vp.get_camera_3d()
		cam.make_current()
		if player != null:
			player.global_position += Vector3(0, 0, 40)
		await _frames(tree, 20)
		await _shot(vp, "05_world_generator")
		# the three review shots: the outside wall, the pad with its cord, the garage wall, each with
		# its tag shown because the camera looks at it
		var bnode := node as HouseBackupNode
		var tl := HouseBackupParts.tags(ui.doc())
		for want: Array in [["gen_inlet", "06_outside_wall", 2.4], ["generator", "07_pad_and_cord", 3.6],
				["transfer_switch", "08_garage_wall", 1.9]]:
			var hit: Array = tl.filter(func(t: Dictionary) -> bool: return str(t["kind"]) == str(want[0]))
			if hit.is_empty():
				_ok(false, "a %s tag exists" % want[0])
				continue
			var t: Dictionary = hit[0]
			var tp: Vector3 = node.global_transform * (t["pos"] as Vector3)
			var tn: Vector3 = (node.global_transform.basis * (t["n"] as Vector3))
			var look := tp - Vector3(0, 0.25, 0)
			if tn.length() > 1e-4:
				tn = tn.normalized()
				cam.global_position = look + tn * float(want[2]) + Vector3(0, 0.35, 0) + tn.cross(Vector3.UP) * 0.6
			else:
				cam.global_position = look + away * float(want[2]) + Vector3(0, 1.2, 0) + away.cross(Vector3.UP) * 1.4
			cam.look_at(look, Vector3.UP)
			await _secs(tree, 1.2)
			var shown := bnode.shown_tags() if bnode != null else PackedStringArray()
			_ok(shown.has(str(t["text"])), "looking at the %s shows its tag \"%s\" (%s)" % [want[0], t["text"], shown])
			await _shot(vp, str(want[1]))
		# looking up at the sky, no tag shows
		cam.look_at(cam.global_position + Vector3(0.1, 1.0, 0.0), Vector3.FORWARD)
		await _secs(tree, 1.0)
		_ok(bnode == null or bnode.shown_tags().is_empty(), "looking away, no tag shows")
		if pcam != null and is_instance_valid(pcam):
			pcam.make_current()
		for n: Node in hidden:
			(n as CanvasLayer).visible = true
		if player != null:
			player.global_position -= Vector3(0, 0, 40)
		cam.queue_free()
	print("backup: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
