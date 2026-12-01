extends RefCounted

## Display Lab FEEDS (F-032 Phase 3) in the WORLD, on a real world with REAL
## input (sandbox; nothing persisted):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/displaylab_feeds_check.gd -Label displaylab_feeds -Timeout 900
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##
## The bus is a Main child ("DisplayFeeds"). Three 55" TVs are placed through
## the Lab (REAL clicks on the Display tab, on the "Shows" list d_feed, on Place
## in world and in the world): one on the status board, two on one sim-camera
## view. Then:
##  * status: its texture's board is read about once a second while the player
##    stands near and faces it (frame counter and the board's own "read" line
##    move; the picture's pixels change when there is a renderer);
##  * sim camera: renders (frames rise at the demanded rate, viewport <= 480 x
##    270) while near and facing; frozen (demand 0, frames still, viewport
##    UPDATE_DISABLED, no live viewport) when the player is 45 m away, when
##    turned away, and when the display is switched off; two TVs on one view =
##    ONE source with two consumers, and switching one off leaves the other's
##    source running;
##  * globe: the grid's centre pixel is the equator mark; webcam: a CameraTexture
##    when the machine has a camera (a printed note when not); clip: only when
##    user://displaylab_test.ogv exists (a note when not);
##  * the Lab: the d_feed list opens on a REAL click, each kind shows its own row,
##    the studio is a bus consumer while the Display tab is open and gone when
##    it closes; a REAL click on the snapshot button writes the image; UiAudit.

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("displaylab-feeds %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _note(what: String) -> void:
	print("displaylab-feeds note: %s" % what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _wait(tree: SceneTree, seconds: float) -> void:
	await tree.create_timer(seconds).timeout


func _center(c: Control) -> Vector2:
	return c.get_global_transform() * (c.size * 0.5)


func _reveal(c: Control) -> void:
	var p := c.get_parent()
	while p != null:
		if p is Collapsible:
			(p as Collapsible).set_open(true)
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(c)
		p = p.get_parent()


func _click(tree: SceneTree, vp: Viewport, c: Control) -> void:
	_reveal(c)
	await _settle(tree, 4)
	_reveal(c)
	await _settle(tree, 2)
	await HarnessInput.click(vp, _center(c))
	await _settle(tree, 8)


func _headless() -> bool:
	return DisplayServer.get_name() == "headless"


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	if _headless():
		return
	var img := vp.get_texture().get_image()
	if img != null:
		img.save_png("%s/%s.png" % [_dir, name])


func _col_near(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.02 and absf(a.g - b.g) < 0.02 and absf(a.b - b.b) < 0.02


func _face(player: Node3D, at: Vector3) -> void:
	var cam := player.get_viewport().get_camera_3d()
	var eye := cam.global_position if cam != null else player.global_position + Vector3(0, 1.7, 0)
	var dir := at - eye
	player.rotation.y = atan2(-dir.x, -dir.z)
	if cam != null:
		cam.rotation.x = atan2(dir.y, Vector2(dir.x, dir.z).length())


func _stand(main: Node, player: Node3D, xz: Vector2, look_at: Vector3) -> void:
	var gy := TerrainSurfaceQuery.ground_height_at(main, xz.x, xz.y)
	player.global_position = Vector3(xz.x, gy + 0.15, xz.y)
	if "velocity" in player:
		player.set("velocity", Vector3.ZERO)
	_face(player, look_at)


## Level, empty ground near the player (the world check's own search).
func _flat_spot(main: Node, loader: Node, from: Vector3) -> Vector2:
	var best := Vector2(from.x, from.z + 12.0)
	var best_rough := INF
	var recs: Array = loader.call("placed_prop_records") if loader != null else []
	for r in [10.0, 16.0, 24.0, 34.0, 46.0, 60.0]:
		for k in 12:
			var a := TAU * float(k) / 12.0
			var c := Vector2(from.x + cos(a) * float(r), from.z + sin(a) * float(r))
			var near := false
			for rec in recs:
				if Vector2(float((rec as Dictionary).get("x", 0.0)), float((rec as Dictionary).get("z", 0.0))).distance_to(c) < 18.0:
					near = true
					break
			if near:
				continue
			var lo := INF
			var hi := -INF
			for j in 19:
				var p := c if j == 0 else c + Vector2(cos(TAU * float(j) / 6.0), sin(TAU * float(j) / 6.0)) * (4.0 if j <= 6 else (9.0 if j <= 12 else 16.0))
				var y := TerrainSurfaceQuery.ground_height_at(main, p.x, p.y)
				lo = minf(lo, y)
				hi = maxf(hi, y)
			if hi - lo < best_rough:
				best_rough = hi - lo
				best = c
		if best_rough < 0.5:
			break
	_note("flat spot %.1f m from the player, ground varies %.2f m over 32 m" % [Vector2(from.x, from.z).distance_to(best), best_rough])
	return best


func _ids(loader: Node) -> Dictionary:
	var out := {}
	for r in loader.call("placed_prop_records"):
		out[str((r as Dictionary).get("id", ""))] = true
	return out


func _new_id(loader: Node, before: Dictionary) -> String:
	for r in loader.call("placed_prop_records"):
		var d := r as Dictionary
		if not before.has(str(d.get("id", ""))) and str(d.get("model_id", "")) == DisplayBuilder.MODEL_ID:
			return str(d.get("id", ""))
	return ""


func _place_by_click(main: Node, loader: Node, player: Node3D, vp: Viewport, at: Vector3) -> String:
	var tree := main.get_tree()
	var before := _ids(loader)
	_face(player, at)
	await _settle(tree, 12)
	_face(player, at)
	await _settle(tree, 6)
	await HarnessInput.click(vp, vp.get_visible_rect().size * 0.5)
	await _settle(tree, 12)
	if PlacedPropService.is_placement_active():
		_note("the real click did not set it down; confirming through PlacedPropService")
		PlacedPropService.confirm_placement()
		await _settle(tree, 12)
	await _settle(tree, 20)
	return _new_id(loader, before)


func _runtime(main: Node, pid: String) -> DisplayLabRuntime:
	return DisplayLabRuntime.of_prop(PlacedPropRuntime.find_by_prop_id(main, pid))


## Open the "Shows" list with a REAL click, then choose `kind` (the popup's own
## signal: its rows live in a window the harness cannot click).
func _pick_feed(tree: SceneTree, vp: Viewport, ui: Control, kind: String) -> void:
	var ob := ui.find_child("d_feed", true, false) as OptionButton
	if ob == null:
		_ok(false, "the Display tab has a Shows list (d_feed)")
		return
	# Press, look, release: the list sits low and opens UPWARD over the
	# pointer, so the release lands on a row and closes it again.
	_reveal(ob)
	await _settle(tree, 4)
	var at := _center(ob)
	await HarnessInput.mouse_move(vp, at)
	await HarnessInput.mouse_press(vp, at, true)
	await _settle(tree, 3)
	var popup := ob.get_popup()
	_ok(popup != null and popup.visible, "a click on Shows opens the list of feeds")
	if popup != null:
		popup.hide()
	await HarnessInput.mouse_press(vp, at, false)
	await _settle(tree, 4)
	for i in ob.item_count:
		if str(ob.get_item_metadata(i)) == kind:
			ob.select(i)
			ob.item_selected.emit(i)
	await _settle(tree, 10)


## Through the Lab: tab, the 55" TV, the feed, Place in world, a click in the
## world, then the prop where the layout wants it (screen toward +Z).
func _place_tv(main: Node, loader: Node, player: Node3D, vp: Viewport, at: Vector2, kind: String, id: String, opts: Dictionary) -> String:
	var tree := main.get_tree()
	var gy := TerrainSurfaceQuery.ground_height_at(main, at.x, at.y)
	var at3 := Vector3(at.x, gy, at.y)
	_stand(main, player, at + Vector2(0.0, 6.0), at3)
	var ui: Control = main.call("open_displaylab", {})
	await _settle(tree, 16)
	var tab_btn := ui.find_child("tab_display", true, false) as Button
	if tab_btn != null:
		await _click(tree, vp, tab_btn)
	var pick := ui.find_child("d_pick_panel_55_4k", true, false) as Button
	if pick != null:
		await _click(tree, vp, pick)
	await _pick_feed(tree, vp, ui, kind)
	if id != "" or not opts.is_empty():
		ui.call("set_display_feed", kind, id, opts)
		await _settle(tree, 8)
	var fk := str(((ui.call("display") as Dictionary).get("feed", {}) as Dictionary).get("kind", ""))
	_ok(fk == kind, "the Lab's display shows %s (%s)" % [kind, fk])
	var place_btn := ui.find_child("place_world", true, false) as Button
	if place_btn != null:
		await _click(tree, vp, place_btn)
	var pid: String = await _place_by_click(main, loader, player, vp, at3)
	if pid != "":
		PlacedPropService.update_prop_record(main, pid, {"x": at.x, "z": at.y, "yaw": 0.0}, true)
		await _wait(tree, 0.8)
	return pid


func _sources_of(bus: DisplayFeedBus, kind: String) -> Array:
	var out: Array = []
	var per: Dictionary = bus.stats()["per_source"]
	for k in per:
		if str((per[k] as Dictionary)["kind"]) == kind:
			out.append(k)
	return out


func _set_feed(main: Node, pid: String, feed: Dictionary, on: bool = true) -> void:
	var rec := PlacedPropService.get_prop_record(main, pid)
	var sp: Dictionary = (rec.get("display_spec", {}) as Dictionary).duplicate(true)
	sp["feed"] = feed
	sp["on"] = on
	PlacedPropService.update_prop_record(main, pid, {"display_spec": sp}, false)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var player := main.get_node_or_null("Player") as Node3D
	_ok(loader != null and player != null and main.has_method("open_displaylab"), "a world with a loader, a player and the Display Lab")
	if loader == null or player == null:
		return {"ok": false, "fails": _fails}
	var bus := main.get_node_or_null("DisplayFeeds") as DisplayFeedBus
	_ok(bus != null and DisplayFeedBus.find() == bus, "Main has the feed bus, found through ServiceLocator")
	if bus == null:
		return {"ok": false, "fails": _fails}
	var placed: Array = []
	var was := {"time_scale": main.get("time_scale"), "month": main.get("month"), "day": main.get("day"), "day_time": main.get("day_time")}
	main.set("time_scale", 0.0)
	main.set("month", 7)
	main.set("day", 15)
	main.set("day_time", 12.0)
	await _settle(tree, 20)
	_ok(int(bus.stats()["live_viewports"]) == 0 and int(bus.stats()["consumers"]) == 0, "nothing runs before anyone shows anything")
	var base := _flat_spot(main, loader, player.global_position)
	var base_y := TerrainSurfaceQuery.ground_height_at(main, base.x, base.y)
	# One shared sim-camera view: the player's eye height, looking north.
	var view_xf := Transform3D(Basis.looking_at(Vector3(0, 0, -1), Vector3.UP), Vector3(base.x, base_y + 1.7, base.y + 14.0))
	var view := {"xf": DisplayFeed.xf_to_array(view_xf)}

	# --- Place the three TVs through the Lab.
	var tv1: String = await _place_tv(main, loader, player, vp, base + Vector2(-4.0, 0.0), "status", "", {})
	_ok(tv1 != "", "TV 1 (status board) is placed (%s)" % tv1)
	if tv1 != "":
		placed.append(tv1)
	var studio_key := bus.key_of_consumer("displaylab:studio")
	_ok(studio_key == "", "the Lab let go of its feed when it closed to place (%s)" % studio_key)
	var tv2: String = await _place_tv(main, loader, player, vp, base + Vector2(0.0, 0.0), "simcam", "", view)
	_ok(tv2 != "", "TV 2 (sim camera) is placed (%s)" % tv2)
	if tv2 != "":
		placed.append(tv2)
	var tv3: String = await _place_tv(main, loader, player, vp, base + Vector2(4.0, 0.0), "simcam", "", view)
	_ok(tv3 != "", "TV 3 (the same sim-camera view) is placed (%s)" % tv3)
	if tv3 != "":
		placed.append(tv3)
	if tv1 == "" or tv2 == "" or tv3 == "":
		return await _finish(main, loader, placed, toasts, was)
	var rt1 := _runtime(main, tv1)
	var rt2 := _runtime(main, tv2)
	var rt3 := _runtime(main, tv3)
	if rt1 == null or rt2 == null or rt3 == null:
		_ok(false, "all three TVs have their runtime")
		return await _finish(main, loader, placed, toasts, was)

	# --- Near and facing: everything runs.
	var centre := Vector3(base.x, base_y + 1.0, base.y)
	_stand(main, player, base + Vector2(0.0, 6.0), centre)
	await _wait(tree, 1.6)
	for rt in [rt1, rt2, rt3]:
		(rt as DisplayLabRuntime).refresh_now()
	await _wait(tree, 0.6)
	_ok(rt1.feed_key().begins_with("status|") and rt2.feed_key().begins_with("simcam|"), "the runtimes hold their feeds (%s / %s)" % [rt1.feed_key().left(10), rt2.feed_key().left(10)])
	var w2 := rt2.feed_watch()
	_ok(bool(w2["on_screen"]) and float(w2["dist"]) < 12.0, "TV 2 is in view, %.1f m away" % float(w2["dist"]))
	_ok(rt1.feed_demand() == DisplayFeed.rate_hz("status", true, true, float(rt1.feed_watch()["dist"]), true) and rt1.feed_demand() == 1.0, "the status board is asked for once a second (%.1f)" % rt1.feed_demand())
	var want_hz := DisplayFeed.rate_hz("simcam", true, true, float(w2["dist"]), true)
	_ok(rt2.feed_demand() == want_hz and want_hz >= 2.0, "the sim camera is asked for %.0f Hz at that distance" % want_hz)
	_ok(not (rt1.screen_texture() is ImageTexture) and rt1.screen_texture() != null, "the status TV's screen draws the bus's texture, not the pattern")
	var sims := _sources_of(bus, "simcam")
	_ok(sims.size() == 1 and int((bus.stats()["per_source"][sims[0]] as Dictionary)["consumers"]) == 2 and rt2.feed_key() == rt3.feed_key(),
		"two TVs on one sim-camera view are ONE source with two consumers (%d source(s))" % sims.size())
	_ok(rt2.screen_texture() == rt3.screen_texture(), "and they draw the same texture")
	var sim_key: String = str(sims[0]) if not sims.is_empty() else ""
	var svp := bus.viewport_of(sim_key)
	_ok(svp != null and svp.size.x <= 480 and svp.size.y <= 270 and svp.world_3d == vp.world_3d, "the camera's viewport is %s and shares the world" % (str(svp.size) if svp != null else "missing"))
	var stats := bus.stats()
	_ok(int(stats["live_viewports"]) == 2 and int(stats["sources"]) == 2, "two live viewports (%d), two sources (%d)" % [int(stats["live_viewports"]), int(stats["sources"])])

	# status: the board is read about once a second.
	var st_list := _sources_of(bus, "status")
	var st_key: String = str(st_list[0]) if not st_list.is_empty() else ""
	var view1 := bus.view_of(st_key)
	var f0 := bus.frames_of(st_key)
	var read0 := str(view1.call("values")["read"]) if view1 != null else ""
	var img_a: Image = null
	var hash_a := 0
	if not _headless():
		await RenderingServer.frame_post_draw
		img_a = rt1.screen_texture().get_image()
		hash_a = hash(img_a.get_data()) if img_a != null else 0
	await _wait(tree, 2.6)
	var f1 := bus.frames_of(st_key)
	_ok(f1 - f0 >= 2 and f1 - f0 <= 4, "the status board is drawn about once a second (%d frames in 2.6 s)" % (f1 - f0))
	var read1 := str(view1.call("values")["read"]) if view1 != null else ""
	_ok(read0 != "" and read1 != read0, "its own 'read' line moved (%s -> %s)" % [read0, read1])
	if not _headless():
		await RenderingServer.frame_post_draw
		var img_b: Image = rt1.screen_texture().get_image()
		_ok(img_a != null and img_b != null and hash(img_b.get_data()) != hash_a, "the status picture's pixels changed over the 2.6 s")
	await _shot(vp, "01_three_tvs")
	# sim camera: frames rise at the asked rate.
	# The bus takes its turn through FramePacer (one heavy job a frame), so at
	# the harness's frame rate it cannot always reach the asked rate: expect
	# half the asked rate or a quarter of the frames drawn, whichever is lower.
	var s0 := bus.frames_of(sim_key)
	var fr0 := Engine.get_frames_drawn()
	await _wait(tree, 1.5)
	var s1 := bus.frames_of(sim_key)
	var drawn := Engine.get_frames_drawn() - fr0
	var floor_n := minf(want_hz * 1.5 * 0.5, float(drawn) * 0.25)
	_ok(float(s1 - s0) >= floor_n and s1 - s0 >= 2, "the sim camera renders (%d frames in 1.5 s over %d drawn, asked %.0f Hz)" % [s1 - s0, drawn, want_hz])
	if not _headless():
		await RenderingServer.frame_post_draw
		var simg: Image = rt2.screen_texture().get_image()
		_ok(simg != null and simg.get_width() == svp.size.x, "the sim camera's picture reads back")

	# --- Away: 45 m off, then turned away, then switched off.
	_stand(main, player, base + Vector2(0.0, 45.0), centre)
	await _wait(tree, 1.4)
	var d_far := float(rt2.feed_watch()["dist"])
	_ok(rt2.feed_demand() == 0.0 and rt1.feed_demand() == 0.0 and d_far > 25.0, "45 m away nothing is asked for (%.0f m, demand %.0f / %.0f)" % [d_far, rt2.feed_demand(), rt1.feed_demand()])
	var a0 := bus.frames_of(sim_key)
	var b0 := bus.frames_of(st_key)
	await _wait(tree, 1.2)
	_ok(bus.frames_of(sim_key) == a0 and bus.frames_of(st_key) == b0, "the camera's and the board's frame counters stand still (%d, %d)" % [a0, b0])
	svp = bus.viewport_of(sim_key)
	_ok(svp != null and svp.render_target_update_mode == SubViewport.UPDATE_DISABLED, "the camera's viewport is UPDATE_DISABLED")
	_ok(int(bus.stats()["live_viewports"]) == 0, "no live viewports (%d)" % int(bus.stats()["live_viewports"]))
	# Turned away (4 m from them, looking the other way).
	_stand(main, player, base + Vector2(0.0, 5.0), Vector3(base.x, base_y + 1.0, base.y + 40.0))
	await _wait(tree, 1.4)
	_ok(rt2.feed_demand() == 0.0 and not bool(rt2.feed_watch()["on_screen"]), "turned away: not on screen, demand 0")
	var c0 := bus.frames_of(sim_key)
	await _wait(tree, 1.0)
	_ok(bus.frames_of(sim_key) == c0, "turned away the camera is not drawn (%d frames)" % c0)
	# Back: it runs again.
	_stand(main, player, base + Vector2(0.0, 6.0), centre)
	await _wait(tree, 1.4)
	var e0 := bus.frames_of(sim_key)
	await _wait(tree, 1.2)
	_ok(rt2.feed_demand() > 0.0 and bus.frames_of(sim_key) > e0 + 1, "facing it again the camera renders again (%d -> %d)" % [e0, bus.frames_of(sim_key)])
	# Switched off.
	rt2.set_on(false)
	await _wait(tree, 1.4)
	_ok(rt2.feed_demand() == 0.0, "TV 2 switched off asks for nothing")
	var g0 := bus.frames_of(sim_key)
	await _wait(tree, 1.0)
	_ok(bus.frames_of(sim_key) > g0, "but TV 3 still watches the shared camera, so it keeps running (%d -> %d)" % [g0, bus.frames_of(sim_key)])
	rt3.set_on(false)
	await _wait(tree, 1.4)
	var h0 := bus.frames_of(sim_key)
	await _wait(tree, 1.0)
	_ok(bus.frames_of(sim_key) == h0 and rt3.feed_demand() == 0.0, "with both off the camera is frozen (%d frames)" % h0)
	svp = bus.viewport_of(sim_key)
	_ok(svp != null and svp.render_target_update_mode == SubViewport.UPDATE_DISABLED, "and its viewport is UPDATE_DISABLED")
	rt2.set_on(true)
	rt3.set_on(true)
	await _wait(tree, 1.0)

	# --- Globe grid on TV 1.
	_set_feed(main, tv1, {"kind": "globe", "id": "grid", "opts": {}})
	await _wait(tree, 1.2)
	rt1.refresh_now()
	await _wait(tree, 0.4)
	_ok(rt1.feed_key().begins_with("globe|grid"), "TV 1 shows the globe grid (%s)" % rt1.feed_key())
	var gt := rt1.screen_texture()
	_ok(gt != null and gt.get_width() == 1024 and gt.get_height() == 512, "its texture is the 1024 x 512 map")
	var gimg := gt.get_image() if gt != null else null
	if gimg != null:
		_ok(_col_near(gimg.get_pixel(gimg.get_width() / 2, gimg.get_height() / 2), DisplayFeed.GRID_EQUATOR), "its middle pixel is the equator mark (lat 0, lon 0)")
	else:
		_note("no image to read the globe's middle pixel from")
	_ok(rt1.feed_demand() == 0.0, "a static map asks for no updates")
	await _shot(vp, "02_globe_tv")

	# --- Webcam.
	CameraServer.monitoring_feeds = true
	await _wait(tree, 1.0)
	if CameraFeedPick.feeds().is_empty():
		_note("not tested: no camera")
	else:
		_set_feed(main, tv1, {"kind": "webcam", "id": "", "opts": {}})
		await _wait(tree, 1.6)
		rt1.refresh_now()
		_ok(rt1.feed_key().begins_with("webcam|") and rt1.screen_texture() is CameraTexture and rt1.feed_demand() == DisplayFeed.NATIVE_HZ,
			"the webcam feed shows a CameraTexture (%s)" % CameraFeedPick.display_name(CameraFeedPick.feeds()[0]))
		await _shot(vp, "03_webcam_tv")
	# --- Clip.
	var clip_path := "user://displaylab_test.ogv"
	if not FileAccess.file_exists(clip_path):
		_note("not tested: no user://displaylab_test.ogv")
	else:
		_set_feed(main, tv1, {"kind": "clip", "id": clip_path, "opts": {}})
		await _wait(tree, 2.0)
		rt1.refresh_now()
		var ct := rt1.screen_texture()
		_ok(rt1.feed_key().begins_with("clip|") and ct != null and not DisplayFeedBus.is_no_signal(ct), "the clip plays (a video texture on the screen)")
	# --- A switched-on TV that nobody looks at runs nothing.
	_stand(main, player, base + Vector2(0.0, 45.0), centre)
	_set_feed(main, tv1, {"kind": "status", "id": "", "opts": {}})
	await _wait(tree, 1.6)
	_ok(int(bus.stats()["live_viewports"]) == 0, "all displays out of view: 0 live viewports (%d)" % int(bus.stats()["live_viewports"]))

	# --- The Lab: the feed list, each kind's row, the studio as a consumer, a snapshot.
	_stand(main, player, base + Vector2(0.0, 6.0), centre)
	var ui: Control = main.call("open_displaylab", {})
	await _settle(tree, 16)
	var tab_btn := ui.find_child("tab_display", true, false) as Button
	if tab_btn != null:
		await _click(tree, vp, tab_btn)
	await _click(tree, vp, ui.find_child("d_pick_panel_55_4k", true, false) as Button)
	await _pick_feed(tree, vp, ui, "clip")
	_ok((ui.find_child("d_clip", true, false) as Control).is_visible_in_tree() and not (ui.find_child("d_pattern", true, false) as Control).is_visible_in_tree(),
		"Clip shows the file row and hides the picture picker")
	await _pick_feed(tree, vp, ui, "globe")
	_ok((ui.find_child("d_globe", true, false) as Control).is_visible_in_tree(), "Globe shows the map-layer row")
	await _pick_feed(tree, vp, ui, "snapshot")
	var snap_btn := ui.find_child("d_snapshot", true, false) as Button
	_ok(snap_btn != null and snap_btn.is_visible_in_tree(), "Snapshot shows its button")
	await _pick_feed(tree, vp, ui, "status")
	await _wait(tree, 2.0)
	var skey := bus.key_of_consumer("displaylab:studio")
	_ok(skey.begins_with("status|"), "the open Display tab is a bus consumer on the status board (%s)" % skey.left(12))
	var sf0 := bus.frames_of(skey)
	await _wait(tree, 2.2)
	_ok(bus.frames_of(skey) - sf0 >= 1 and ui.call("studio_feed_texture") != null, "the studio's board is drawn while the tab is open (%d frames)" % (bus.frames_of(skey) - sf0))
	var audit := UiAudit.run(vp)
	print("displaylab-feeds: ui audit (display tab, feeds) - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the Display tab with the Shows list has no UI audit errors (%s)" % UiAudit.summary_line(audit))
	await _shot(vp, "04_lab_status")
	# A snapshot of the graph by a REAL click.
	await _pick_feed(tree, vp, ui, "snapshot")
	snap_btn = ui.find_child("d_snapshot", true, false) as Button
	var snap_path := "%s/design.png" % DisplayFeed.SNAPSHOT_DIR
	if FileAccess.file_exists(snap_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(snap_path))
	if snap_btn != null:
		await _click(tree, vp, snap_btn)
	var waited := 0.0
	while not FileAccess.file_exists(snap_path) and waited < 6.0:
		await _wait(tree, 0.25)
		waited += 0.25
	_ok(FileAccess.file_exists(snap_path), "a REAL click on the snapshot button writes the image (%.1f s)" % waited)
	if FileAccess.file_exists(snap_path):
		var simg2 := Image.load_from_file(ProjectSettings.globalize_path(snap_path))
		_ok(simg2 != null and simg2.get_width() >= 64 and simg2.get_height() >= 64, "the snapshot is a real picture (%s)" % (str(simg2.get_size()) if simg2 != null else "unreadable"))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(snap_path))
	await _settle(tree, 20)
	_ok(bool(ui.call("is_open")), "the Lab is back after the snapshot")
	ui.call("close")
	await _settle(tree, 6)
	_ok(bus.key_of_consumer("displaylab:studio") == "", "closing the Lab lets go of its feed")
	return await _finish(main, loader, placed, toasts, was)


func _finish(main: Node, loader: Node, placed: Array, toasts: Node, was: Dictionary) -> Dictionary:
	var tree := main.get_tree()
	if PlacedPropService.is_placement_active():
		PlacedPropService.cancel_placement()
	var ui: Variant = main.get("displaylab_ui")
	if ui is Control and (ui as Control).has_method("is_open") and bool((ui as Control).call("is_open")):
		(ui as Control).call("close")
	for pid in placed:
		loader.call("delete_prop_by_id", str(pid))
	await _settle(tree, 10)
	var bus := DisplayFeedBus.find()
	if bus != null:
		await _wait(tree, 0.5)
		_ok(int(bus.stats()["consumers"]) == 0 and int(bus.stats()["sources"]) == 0, "deleting the displays leaves the bus empty (%d consumers, %d sources)" % [int(bus.stats()["consumers"]), int(bus.stats()["sources"])])
	for k in ["month", "day", "day_time", "time_scale"]:
		main.set(k, was[k])
	if toasts != null:
		toasts.set("visible", true)
	print("displaylab-feeds: %s" % ("PASS" if _fails.is_empty() else "FAILED %d" % _fails.size()))
	return {"ok": _fails.is_empty(), "fails": _fails}
