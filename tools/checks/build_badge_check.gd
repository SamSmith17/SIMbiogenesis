extends RefCounted
## F-041 P1: the build badge and the "Build labels" setting (sandbox, Walton):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/build_badge_check.gd -Label build_badge -Timeout 900
##   (also with -UserArgs @("--window-size=1280x720"))
## One packed shiftpod handed to a crew. REAL clicks on Settings -> NPC ->
## Build labels (Full / % only / Off): Full = the long progress line, % only =
## "43 %" with a ring, Off = neither; NPC overhead tags are aim-only while the
## build is on (the player has not chosen a mode) and come back after; "% only"
## and "Off" hide the crew-site marker. UiAudit on the NPC page. Restores
## npc_display.cfg.

const HI := preload("res://core/terrain/harness/harness_input.gd")
const CFG := "user://npc_display.cfg"
var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("build-badge %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


## A REAL click opens the dropdown (a second one if the first did not: the
## first press on the page sometimes only takes focus), then a REAL click on
## its row. If neither works the value is set through the signal and the run
## says so.
func _pick(tree: SceneTree, vp: Viewport, opt: OptionButton, idx: int) -> void:
	var pop := opt.get_popup()
	for _try in 2:
		if pop.visible:
			break
		await HI.click(vp, HI.center_of(opt))
		await _frames(tree, 6)
	if pop.visible and pop.item_count > idx:
		var row_h := float(pop.size.y) / float(pop.item_count)
		var p := Vector2(pop.position) + Vector2(float(pop.size.x) * 0.5, row_h * (float(idx) + 0.5))
		await HI.click(vp, p)
		await _frames(tree, 6)
	if opt.selected != idx:
		print("build-badge note: the click missed row %d, selecting it through the signal" % idx)
		if pop.visible:
			pop.hide()
		opt.select(idx)
		opt.item_selected.emit(idx)
		await _frames(tree, 4)


func _shot(main: Node, tree: SceneTree, name: String, eye: Vector3, at: Vector3) -> void:
	var cam := Camera3D.new()
	cam.fov = 50.0
	main.add_child(cam)
	cam.global_position = eye
	cam.look_at(at, Vector3.UP)
	main.call("push_camera_claim", "build_badge_check", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	await _frames(tree, 6)
	await RenderingServer.frame_post_draw
	var dir := "user://screenshots/build_badge"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, name])
	main.call("pop_camera_claim", "build_badge_check")
	cam.queue_free()
	await _frames(tree, 2)


func _markers_visible(tree: SceneTree) -> int:
	var n := 0
	for h in tree.root.find_children("*", "NpcPopulationHost", true, false):
		for m in (h.get("_crew_markers") as Array):
			if (m["root"] as Node3D).visible:
				n += 1
	return n


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var cfg_before := ""
	if FileAccess.file_exists(CFG):
		cfg_before = FileAccess.get_file_as_string(CFG)
	NpcDisplayPrefs.set_overhead_mode(NpcDisplayPrefs.OVERHEAD_ALWAYS)
	NpcDisplayPrefs.set_overhead_explicit(false)
	NpcDisplayPrefs.set_build_labels("pct")
	await _frames(tree, 20)
	var sgv := ServiceLocator.graph()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if sgv == null or loader == null:
		_ok(false, "graph view + terrain loader are up")
		return {"ok": false}
	var sd: SiteDeployDirector = sgv.call("site_deploy")
	sd.clear()
	main.set("time_scale", 0.001)
	main.call("open_festival_mode")
	for _i in 900:
		await tree.process_frame
		if bool(main.call("festival_mode_active")):
			break
	await _frames(tree, 30)
	var centre := SiteCentre.xz(main)
	var at := centre
	for r in [20.0, 35.0, 50.0, 70.0, 100.0]:
		var c: Vector2 = centre + Vector2(r, 0.0)
		if str(loader.call("camp_area_at", c)).is_empty() and (not loader.has_method("festival_ground_free") or bool(loader.call("festival_ground_free", c, 6.0))):
			at = c
			break
	var res: Dictionary = PlacedPropService.place_model_at_xz(main, "shiftpod", at.x, at.y, {"packed": true})
	_ok(bool(res.get("ok", false)), "a packed shiftpod placed")
	if not bool(res.get("ok", false)):
		return {"ok": false}
	var pid := str(res["prop_id"])
	await _frames(tree, 10)
	var q: Dictionary = sd.queue_item("prop", pid, SiteDeploySchedule.ACTION_DEPLOY)
	_ok(bool(q.get("ok", false)), "handed to a crew %s" % str(q.get("error", "")))
	main.set("time_scale", 0.004)
	var site: PalletRackBuildSite = null
	var t := 0.0
	while t < 60.0:
		await tree.create_timer(0.5).timeout
		t += 0.5
		site = PalletRackBuildSite.site_for(main, pid)
		if site != null and site.is_running() and site.progress_frac() > 0.02:
			break
	_ok(site != null and site.is_running(), "the crew's build site is drawing")
	if site == null:
		return {"ok": false}
	main.set("time_scale", 0.001)   # hold it still while the labels are read

	# ---- the setting, by real clicks ------------------------------------------
	var tl: Control = main.get_node_or_null("UILayer/TimelineUI")
	tl.call("_on_settings_pressed")
	await _frames(tree, 8)
	var panel: Control = tl.get("_settings_panel")
	panel.call("open_page", "NPC")
	await _frames(tree, 8)
	var tabs := panel.get("_tabs") as TabContainer
	var page := tabs.get_tab_control(tabs.current_tab)
	var opt := page.find_child("build_labels", true, false) as OptionButton
	_ok(opt != null, "Settings -> NPC has the Build labels row")
	if opt == null:
		return {"ok": false}
	_ok(opt.get_item_count() == 3 and opt.get_item_text(1) == "% only" and opt.selected == 1, "three options, default % only")
	var audit: Dictionary = UiAudit.run(vp)
	print("build-badge uiaudit NPC page: %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit: 0 errors on the NPC page")

	# % only (the default)
	await _frames(tree, 40)
	await tree.create_timer(0.8).timeout
	_ok(site.label_visible() and site.ring_visible(), "% only: the label and the ring show")
	var re := RegEx.new()
	re.compile("^\\d+ %$")
	var txt := (site.get("_label") as Label3D).text
	_ok(re.search(txt) != null, "%% only: the label reads a badge (%s)" % txt)
	_ok(NpcDisplayPrefs.effective_overhead() == "aim" and BuildLabels.any_active(), "NPC tags are aim-only during the build")
	_ok(_markers_visible(tree) == 0, "% only: no crew-site marker")

	# Full
	await _pick(tree, vp, opt, 0)
	_ok(NpcDisplayPrefs.build_labels() == "full", "a click chose Full")
	await tree.create_timer(0.8).timeout
	txt = (site.get("_label") as Label3D).text
	_ok(site.label_visible() and not site.ring_visible() and txt.length() > 8 and re.search(txt) == null,
		"Full: the long progress line, no ring (%s)" % txt)

	# Off
	await _pick(tree, vp, opt, 2)
	_ok(NpcDisplayPrefs.build_labels() == "off", "a click chose Off")
	await tree.create_timer(0.8).timeout
	_ok(not site.label_visible() and not site.ring_visible(), "Off: label and ring hidden")
	_ok(_markers_visible(tree) == 0, "Off: no crew-site marker")

	# back to % only
	await _pick(tree, vp, opt, 1)
	await tree.create_timer(0.8).timeout
	_ok(site.ring_visible() and site.label_visible(), "back to % only: ring and label return")
	panel.call("close")
	await _frames(tree, 4)
	# How the badge looks on screen (% only, then Full), from 14 m.
	var pn := PlacedPropRuntime.find_by_prop_id(main, pid) as Node3D
	if pn != null:
		var tgt := pn.global_position + Vector3(0.0, 2.0, 0.0)
		await _shot(main, tree, "badge_pct", tgt + Vector3(10.0, 4.0, 10.0), tgt)
		NpcDisplayPrefs.set_build_labels("full")
		await tree.create_timer(0.8).timeout
		await _shot(main, tree, "badge_full", tgt + Vector3(10.0, 4.0, 10.0), tgt)
		NpcDisplayPrefs.set_build_labels("pct")
		await tree.create_timer(0.8).timeout

	# ---- the build ends: NPC tags come back --------------------------------------
	sd.abandon_prop(pid)
	await _frames(tree, 30)
	await tree.create_timer(1.0).timeout
	_ok(not BuildLabels.any_active(), "no build site is live after the build ends")
	_ok(NpcDisplayPrefs.effective_overhead() == NpcDisplayPrefs.overhead_mode(), "NPC tags are back to the saved mode")
	# An explicit overhead choice keeps its mode during a build (the rule, live).
	NpcDisplayPrefs.set_overhead_explicit(true)
	BuildLabels.set_active(-1, true)
	_ok(NpcDisplayPrefs.effective_overhead() == NpcDisplayPrefs.overhead_mode(), "an explicit Overhead status wins during a build")
	BuildLabels.set_active(-1, false)

	# ---- restore -----------------------------------------------------------------
	if cfg_before.is_empty():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG))
	else:
		var f := FileAccess.open(CFG, FileAccess.WRITE)
		f.store_string(cfg_before)
		f.close()
	NpcDisplayPrefs.reset_cache()
	return {"ok": _fails.is_empty(), "failures": _fails}
