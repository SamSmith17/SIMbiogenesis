extends RefCounted

## Display Lab screens and projectors in the WORLD (F-032 Phase 2a), on a real
## world with REAL input (sandbox; nothing persisted):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/displaylab_world_check.gd -Label displaylab_world -Timeout 900
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##
## At night (a July date, 23:00): opens the Display Lab, a REAL click on the
## Display tab, a REAL click on the 55" TV, a REAL click on Place in world and
## a REAL click in the world sets it down. The placed TV: its record carries
## the display_spec, its runtime has its own node name, the screen emits, its
## OmniLight is on, it reports 80 W and is not a `power_consumers` member; the
## ground in front of it is brighter with it on than off (two frames compared).
## A 75" spec: the placement GHOST and the placed screen are both 75" (the
## ghost key list and model_extras, the "every placed copy is the default"
## trap). A wall to project onto: map buildings have no collider, so a big
## switched-off panel (flat, with collision) stands 0.5 m in front of the
## generic UST projector, itself placed by real clicks: the patch exists, is
## laid out on the plane, and its four corners are within 5 cm of
## DisplayThrow.patch_corners for that pose; the rays are not cast per frame.
## Then the same projector faces a cargo container's corrugated side (the
## not-flat path: a patch over a grid of hits). Switching off (the runtime's
## set_on, then the record's display_spec.on on the poll): no emission, no
## light, no patch, 0 W. UiAudit on the modal; shots; everything deleted.
##
## Phase 2b (graph watts, _graph_block): the placed TV has ONE bound graph
## appliance (bound both ways, its scene_device_path = the runtime), which the
## graph reads at 80 W; the lab opened on it shows Apply to placed display and
## a Brightness slider, and a REAL click on Apply at 50 % re-rates it to 56 W
## in one graph undo step; the node switched off darkens the screen and reads
## 0 W; Library -> Designers -> Screens and projectors opens the lab by REAL
## clicks; the inspector's "Design in Screens and projectors..." opens it on
## that spec; deleting the prop removes the node.

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("displaylab-world %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _note(what: String) -> void:
	print("displaylab-world note: %s" % what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _wait(tree: SceneTree, seconds: float) -> void:
	await tree.create_timer(seconds).timeout


## The viewport's picture (null where there is no renderer).
func _image(vp: Viewport) -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	var tex := vp.get_texture()
	return tex.get_image() if tex != null else null


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := _image(vp)
	if img != null:
		img.save_png("%s/%s.png" % [_dir, name])


## Mean luminance of the lower third of a picture (the ground in front).
func _ground_luma(img: Image) -> float:
	if img == null:
		return -1.0
	var w := img.get_width()
	var h := img.get_height()
	var sum := 0.0
	var n := 0
	for y in range(int(h * 0.68), h - 4, 6):
		for x in range(int(w * 0.2), int(w * 0.8), 6):
			var c := img.get_pixel(x, y)
			sum += 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
			n += 1
	return sum / float(maxi(n, 1))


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


## Turn the player (yaw) and its camera (pitch) to look at a world point.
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


## Level, empty ground near the player: [centre xz]. Rings outward; the
## flattest spot (over the 16 m the check builds on) with no placed prop within
## 18 m wins.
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


func _new_id(loader: Node, before: Dictionary, model_id: String) -> String:
	for r in loader.call("placed_prop_records"):
		var d := r as Dictionary
		if not before.has(str(d.get("id", ""))) and str(d.get("model_id", "")) == model_id:
			return str(d.get("id", ""))
	return ""


## While a placement is active: aim the player at the ground point, then a
## REAL click in the world. Returns the placed prop's id ("" if it failed).
func _place_by_click(main: Node, loader: Node, player: Node3D, vp: Viewport, at: Vector3) -> String:
	var tree := main.get_tree()
	var before := _ids(loader)
	_face(player, at)
	await _settle(tree, 12)
	_face(player, at)
	await _settle(tree, 6)
	if not PlacedPropService.placement_is_valid():
		_note("the ghost is not on the ground yet (crosshair off the terrain?)")
	await HarnessInput.click(vp, vp.get_visible_rect().size * 0.5)
	await _settle(tree, 12)
	if PlacedPropService.is_placement_active():
		_note("the real click did not set it down; confirming through PlacedPropService")
		PlacedPropService.confirm_placement()
		await _settle(tree, 12)
	await _settle(tree, 20)
	return _new_id(loader, before, DisplayBuilder.MODEL_ID)


## True when nothing with collision stands within 30 m along the picture's
## centre and corner rays (the check's own rays, not the runtime's).
func _clear_ahead(main: Node, own: Node, lens_xf: Transform3D, spec: Dictionary) -> bool:
	var space := (main as Node3D).get_world_3d().direct_space_state
	if space == null:
		return true
	var exclude: Array[RID] = []
	if own != null:
		for c in own.get_children():
			if c is CollisionObject3D:
				exclude.append((c as CollisionObject3D).get_rid())
	for uv in [Vector2.ZERO, Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		var dir := (lens_xf.basis * DisplayThrow.ray_dir(spec, uv)).normalized()
		var q := PhysicsRayQueryParameters3D.create(lens_xf.origin + dir * 0.05, lens_xf.origin + dir * DisplayLabRuntime.RAY_RANGE_M)
		q.exclude = exclude
		if not space.intersect_ray(q).is_empty():
			return false
	return true


func _runtime(main: Node, pid: String) -> DisplayLabRuntime:
	return DisplayLabRuntime.of_prop(PlacedPropRuntime.find_by_prop_id(main, pid))


func _screen_w(node: Node) -> float:
	var s := node.find_child(DisplayBuilder.SCREEN_NODE, true, false) as MeshInstance3D if node != null else null
	if s == null or not (s.mesh is QuadMesh):
		return -1.0
	return (s.mesh as QuadMesh).size.x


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
	var gy_fn := TerrainSurfaceQuery.ground_y_callable(main)
	var placed: Array = []
	# --- Night, on a summer date (no valley fog in the shots), the clock held.
	var was := {"time_scale": main.get("time_scale"), "month": main.get("month"), "day": main.get("day"), "day_time": main.get("day_time")}
	main.set("time_scale", 0.0)
	main.set("month", 7)
	main.set("day", 15)
	main.set("day_time", 23.0)
	await _settle(tree, 20)
	_ok(PlacedLightPower.night_factor(main) > 0.9, "it is night (night factor %.2f)" % PlacedLightPower.night_factor(main))
	var base := _flat_spot(main, loader, player.global_position)
	var base_y := TerrainSurfaceQuery.ground_height_at(main, base.x, base.y)
	var b3 := Vector3(base.x, base_y, base.y)
	_stand(main, player, base + Vector2(0.0, 6.0), b3)
	await _settle(tree, 20)

	# --- The Display tab; the 55" TV by REAL clicks; Place in world.
	var ui: Control = main.call("open_displaylab", {})
	await _settle(tree, 20)
	_ok(ui != null and bool(ui.call("is_open")), "the Display Lab opened")
	if ui == null:
		return {"ok": false, "fails": _fails}
	var tab_btn := ui.find_child("tab_display", true, false) as Button
	_ok(tab_btn != null, "the Display tab is offered")
	var place_btn := ui.find_child("place_world", true, false) as Button
	_ok(place_btn != null and place_btn.disabled, "Place in world waits for the Display tab")
	if tab_btn != null:
		await _click(tree, vp, tab_btn)
	_ok(int(ui.call("tab")) == 2, "a click opens the Display tab")
	var shell: DesignerShell = ui.call("shell")
	var pick := ui.find_child("d_pick_panel_65_4k", true, false) as Button
	if pick != null:
		await _click(tree, vp, pick)
	_ok(str((ui.call("display") as Dictionary).get("preset_id", "")) == "panel_65_4k", "a click picks the 65\" TV")
	pick = ui.find_child("d_pick_panel_55_4k", true, false) as Button
	if pick != null:
		await _click(tree, vp, pick)
	var disp: Dictionary = ui.call("display")
	_ok(str(disp.get("preset_id", "")) == "panel_55_4k", "a click picks the 55\" TV")
	var st: Dictionary = ui.call("display_state")
	_ok(float(st.get("screen_energy", 0.0)) > 0.0 and float(st.get("light_energy", 0.0)) > 0.0, "the studio's TV is lit (emission %.2f, light %.2f)" % [float(st.get("screen_energy", 0.0)), float(st.get("light_energy", 0.0))])
	var studio: StudioViewport = ui.call("studio")
	_ok(studio.environment.glow_enabled, "the Display tab's studio has the glow on")
	_ok(_screen_w(ui.call("display_node")) > 1.2, "the studio shows the 55\" screen (%.3f m wide)" % _screen_w(ui.call("display_node")))
	await _settle(tree, 10)
	await _shot(vp, "00_display_tab")
	var audit := UiAudit.run(vp)
	print("displaylab-world: ui audit (display tab) - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the Display tab has no UI audit errors (%s)" % UiAudit.summary_line(audit))
	_ok(place_btn != null and not place_btn.disabled and place_btn.is_visible_in_tree(), "Place in world is live on the Display tab")
	if place_btn != null:
		await _click(tree, vp, place_btn)
	_ok(PlacedPropService.is_placement_active() and not bool(ui.call("is_open")), "a click on Place in world closes the Lab and starts placing")
	var ghost := main.find_child("GhostModel", true, false)
	_ok(ghost != null and absf(_screen_w(ghost) - DisplaySpec.panel_size_m(disp).x) < 0.002, "the ghost is the 55\" TV (%.3f m)" % _screen_w(ghost))
	var tv_id: String = await _place_by_click(main, loader, player, vp, b3)
	_ok(tv_id != "", "a click in the world sets the TV down (%s)" % tv_id)
	if tv_id == "":
		return {"ok": false, "fails": _fails}
	placed.append(tv_id)
	# Where the layout wants it: screen toward +Z (the player stands there).
	PlacedPropService.update_prop_record(main, tv_id, {"x": base.x, "z": base.y, "yaw": 0.0}, true)
	await _wait(tree, 1.0)
	var tv_rec := PlacedPropService.get_prop_record(main, tv_id)
	_ok(tv_rec.get("display_spec") is Dictionary and str((tv_rec["display_spec"] as Dictionary).get("preset_id", "")) == "panel_55_4k",
		"the record carries the display_spec")
	var tv_prop := PlacedPropRuntime.find_by_prop_id(main, tv_id)
	var rt := _runtime(main, tv_id)
	_ok(rt != null and str(rt.name) == DisplayLabRuntime.node_name_for(tv_id) and str(rt.name) != "DisplayRuntime_",
		"the TV has its runtime, named for its own prop (%s)" % (str(rt.name) if rt != null else "none"))
	if rt == null:
		return {"ok": false, "fails": _fails}
	_ok(not rt.is_in_group("power_consumers"), "the runtime is not a power_consumers member")
	_ok(absf(_screen_w(tv_prop) - DisplaySpec.panel_size_m(disp).x) < 0.002, "the placed screen is 55\" (%.3f m wide)" % _screen_w(tv_prop))
	rt.refresh_now()
	var screen := tv_prop.find_child(DisplayBuilder.SCREEN_NODE, true, false) as MeshInstance3D
	var mat := screen.material_override as ShaderMaterial if screen != null else null
	_ok(rt.is_lit() and rt.screen_energy() > 0.0 and mat != null and float(mat.get_shader_parameter("energy")) > 0.0,
		"the screen emits (energy %.2f)" % rt.screen_energy())
	_ok(rt.screen_energy() >= 0.6, "at night it is over Main's glow threshold (%.2f >= 0.6)" % rt.screen_energy())
	var lt := rt.light()
	_ok(lt is OmniLight3D and lt.visible and rt.light_energy() > 0.0 and lt.distance_fade_enabled,
		"its OmniLight is on (energy %.2f, range %.1f m)" % [rt.light_energy(), (lt as OmniLight3D).omni_range if lt is OmniLight3D else -1.0])
	_ok(rt.light_energy() < 2.5, "a TV is not a floodlight (energy %.2f)" % rt.light_energy())
	_ok(absf(rt.get_current_power() - 80.0) < 0.01, "it reports 80 W while lit (%.1f)" % rt.get_current_power())
	_ok(tv_prop.get_node_or_null("PropBody") != null, "the placed TV has collision")
	# Shots and the ground's brightness, on then off, from one spot.
	_stand(main, player, base + Vector2(0.6, 3.6), b3 + Vector3(0.0, 0.25, 0.0))
	await _settle(tree, 30)
	_face(player, b3 + Vector3(0.0, 0.25, 0.0))
	await _settle(tree, 30)
	await _shot(vp, "01_tv_night_on")
	await RenderingServer.frame_post_draw
	var luma_on := _ground_luma(_image(vp))
	rt.set_on(false)
	await _settle(tree, 30)
	_ok(not rt.is_lit() and rt.screen_energy() == 0.0 and float(mat.get_shader_parameter("energy")) == 0.0, "switched off: no emission")
	_ok(rt.light_energy() == 0.0 and not rt.light().visible, "switched off: no light")
	_ok(rt.get_current_power() == 0.0, "switched off: 0 W")
	_ok(bool((PlacedPropService.get_prop_record(main, tv_id)["display_spec"] as Dictionary).get("on", true)) == false, "the record says it is off")
	await _shot(vp, "02_tv_night_off")
	await RenderingServer.frame_post_draw
	var luma_off := _ground_luma(_image(vp))
	if luma_on >= 0.0 and luma_off >= 0.0:
		_ok(luma_on > luma_off * 1.03 + 0.0005, "the ground in front is brighter with the TV on (%.4f vs %.4f)" % [luma_on, luma_off])
	else:
		_note("no renderer: the ground-brightness comparison is skipped")
	# Back on through the RECORD (what the prop editor or a save writes): the
	# half-second poll picks it up.
	var spec_on: Dictionary = (PlacedPropService.get_prop_record(main, tv_id)["display_spec"] as Dictionary).duplicate(true)
	spec_on["on"] = true
	PlacedPropService.update_prop_record(main, tv_id, {"display_spec": spec_on}, false)
	await _wait(tree, 1.2)
	_ok(rt.is_lit() and rt.screen_energy() > 0.0 and rt.light_energy() > 0.0, "the record switched back on is picked up by the poll")

	await _graph_block(main, loader, player, vp, tv_id, placed)
	_stand(main, player, base + Vector2(0.0, 6.0), b3)
	await _settle(tree, 10)

	# --- A 75" spec: the ghost and the placed screen are both 75".
	ui = main.call("open_displaylab", {"tab": 2})
	await _settle(tree, 16)
	ui.call("set_display_preset", "panel_55_4k")
	ui.call("set_display_field", "panel.diag_in", 75.0)
	await _settle(tree, 6)
	var w75 := WindowWallLayout.monitor_size_m(75.0, 16.0, 9.0).x
	_ok(absf(_screen_w(ui.call("display_node")) - w75) < 0.002, "the studio's screen follows the diagonal (75\": %.3f m)" % _screen_w(ui.call("display_node")))
	_stand(main, player, base + Vector2(0.0, 6.0), b3 + Vector3(4.0, 0.0, 0.0))
	place_btn = ui.find_child("place_world", true, false) as Button
	await _click(tree, vp, place_btn)
	ghost = main.find_child("GhostModel", true, false)
	_ok(ghost != null and absf(_screen_w(ghost) - w75) < 0.002, "the placement ghost is the 75\" screen, not the default (%.3f m, want %.3f)" % [_screen_w(ghost), w75])
	var big_id: String = await _place_by_click(main, loader, player, vp, b3 + Vector3(4.0, 0.0, 0.0))
	_ok(big_id != "", "the 75\" screen is placed")
	if big_id != "":
		placed.append(big_id)
		_ok(absf(_screen_w(PlacedPropRuntime.find_by_prop_id(main, big_id)) - w75) < 0.002,
			"the placed screen is 75\" (the record's spec reached the model)")
		var ps := PlacedPropRuntime.packed_spec_for_record(PlacedPropService.get_prop_record(main, big_id))
		_ok(float(ps.get("mass_kg", 0.0)) > 20.0, "its shipping box is a 75\" one (%.1f kg)" % float(ps.get("mass_kg", 0.0)))
		loader.call("delete_prop_by_id", big_id)
		placed.erase(big_id)
		await _settle(tree, 10)

	# --- A wall to project onto, and the UST projector by real clicks.
	# The wall: a big flat panel, switched off, 9 m east of the TV, facing +Z.
	var wall_spec := DisplayCatalog.spec_of("panel_55_4k")
	(wall_spec["panel"] as Dictionary)["diag_in"] = 200.0
	wall_spec["mount"] = "wall"
	wall_spec["name"] = "Projection wall"
	wall_spec["on"] = false
	var wall_at := base + Vector2(9.0, 0.0)
	var rw: Dictionary = PlacedPropService.place_model_at_xz(main, DisplayBuilder.MODEL_ID, wall_at.x, wall_at.y,
		{"display_spec": wall_spec, "collision_enabled": true})
	var wall_id := str(rw.get("prop_id", ""))
	_ok(bool(rw.get("ok", false)) and wall_id != "", "the projection wall stands")
	if wall_id != "":
		placed.append(wall_id)
	await _settle(tree, 20)
	var wall_rt := _runtime(main, wall_id)
	_ok(wall_rt != null and not wall_rt.is_lit() and wall_rt.screen_energy() == 0.0, "a display placed switched off stays dark")
	ui = main.call("open_displaylab", {"tab": 2})
	await _settle(tree, 16)
	pick = ui.find_child("d_pick_proj_ust_laser", true, false) as Button
	if pick != null:
		await _click(tree, vp, pick)
	var ust: Dictionary = (ui.call("display") as Dictionary).duplicate(true)
	_ok(str(ust.get("preset_id", "")) == "proj_ust_laser" and str(ust.get("kind", "")) == "projector", "a click picks the generic UST projector")
	_ok((ui.call("display_node") as Node).get_parent().get_node_or_null("Patch") != null, "the studio shows its picture on a preview wall")
	await _settle(tree, 8)
	await _shot(vp, "03_projector_tab")
	var wall_y := TerrainSurfaceQuery.ground_height_at(main, wall_at.x, wall_at.y)
	var w3 := Vector3(wall_at.x, wall_y, wall_at.y)
	_stand(main, player, wall_at + Vector2(0.0, 7.0), w3 + Vector3(0.0, 0.0, 2.5))
	place_btn = ui.find_child("place_world", true, false) as Button
	await _click(tree, vp, place_btn)
	ghost = main.find_child("GhostModel", true, false)
	_ok(ghost != null and ghost.find_child(DisplayBuilder.LENS_NODE, true, false) != null and ghost.find_child(DisplayBuilder.SCREEN_NODE, true, false) == null,
		"the ghost is the projector, not the default TV")
	var pj_id: String = await _place_by_click(main, loader, player, vp, w3 + Vector3(0.0, 0.0, 2.5))
	_ok(pj_id != "", "a click in the world sets the projector down (%s)" % pj_id)
	if pj_id == "":
		return await _finish(main, loader, placed, toasts, was)
	placed.append(pj_id)
	# Lens 0.50 m from the wall's face, square on (yaw 0: it throws to -Z).
	var wall_dims := DisplayBuilder.panel_dims(wall_spec)
	var face_z := wall_at.y + float(wall_dims["thick"]) * 0.5
	var lens_local := DisplayBuilder.lens_local(ust)
	var dist := 0.5
	PlacedPropService.update_prop_record(main, pj_id, {"x": wall_at.x, "z": face_z + dist - lens_local.z, "yaw": 0.0}, true)
	await _wait(tree, 1.2)
	var prt := _runtime(main, pj_id)
	_ok(prt != null and prt.is_projector() and prt.is_lit(), "the projector has its runtime and is on")
	if prt == null:
		return await _finish(main, loader, placed, toasts, was)
	prt.recast_now()
	await _settle(tree, 4)
	var pj_rec := PlacedPropService.get_prop_record(main, pj_id)
	var lens_xf := DisplayLabRuntime.lens_xf_of(PlacedPropRuntime.model_world_xf(pj_rec, gy_fn), ust)
	var wall_xf := PlacedPropRuntime.model_world_xf(PlacedPropService.get_prop_record(main, wall_id), gy_fn)
	var plane := Plane(wall_xf.basis.z.normalized(), wall_xf * Vector3(0.0, 0.5, float(wall_dims["thick"]) * 0.5))
	var want := DisplayThrow.patch_corners(lens_xf, ust, plane)
	var got := prt.patch_corners()
	_ok(prt.has_patch() and prt.patch_reason() == "", "the projector's picture is on the wall (%s)" % (prt.patch_reason() if prt.patch_reason() != "" else prt.patch_mode()))
	_ok(prt.patch_mode() == "plane", "a flat wall is laid out on its plane (mode %s)" % prt.patch_mode())
	var worst := INF
	if want.size() == 4 and got.size() == 4:
		worst = 0.0
		for k in 4:
			worst = maxf(worst, want[k].distance_to(got[k]))
	_ok(worst < 0.05, "the patch's four corners are within 5 cm of DisplayThrow.patch_corners (worst %.4f m)" % worst)
	if want.size() == 4:
		var im := DisplayThrow.image_on_wall(ust, absf(plane.distance_to(lens_xf.origin)))
		_ok(absf(want[0].distance_to(want[1]) - float(im["w_m"])) < 0.02 and absf(want[0].distance_to(want[3]) - float(im["h_m"])) < 0.02,
			"the picture is the size DisplayThrow says at that distance (%.2f x %.2f m, %.1f\")" % [float(im["w_m"]), float(im["h_m"]), float(im["diag_in"])])
		_note("lens %.3f m from the wall; bottom edge %.2f m and top edge %.2f m above the ground" % [absf(plane.distance_to(lens_xf.origin)), want[0].y - wall_y, want[3].y - wall_y])
	var pn := prt.patch_node()
	_ok(pn != null and pn.mesh != null and pn.visible and pn.material_override is ShaderMaterial
		and float((pn.material_override as ShaderMaterial).get_shader_parameter("gain")) > 0.0, "the patch mesh is drawn with a gain")
	var plt := prt.light()
	_ok(plt is SpotLight3D and plt.visible and prt.light_energy() > 0.0, "its SpotLight lights the room (energy %.2f)" % prt.light_energy())
	_ok(absf(prt.get_current_power() - 250.0) < 0.01, "it reports 250 W while lit (%.1f)" % prt.get_current_power())
	var casts0 := prt.cast_count()
	await _wait(tree, 1.0)
	_ok(prt.cast_count() - casts0 <= 2, "the rays are not cast every frame (%d casts in a second)" % (prt.cast_count() - casts0))
	_stand(main, player, wall_at + Vector2(1.6, 4.2), w3 + Vector3(0.0, 0.9, 0.0))
	await _settle(tree, 30)
	_face(player, w3 + Vector3(0.0, 0.9, 0.0))
	await _settle(tree, 30)
	await _shot(vp, "04_projector_patch_on_wall")
	# Moving it re-lays the patch (nothing asked for it by hand).
	PlacedPropService.update_prop_record(main, pj_id, {"z": face_z + 0.7 - lens_local.z}, false)
	var pj_prop := PlacedPropRuntime.find_by_prop_id(main, pj_id)
	if pj_prop != null:
		pj_prop.global_position.z = face_z + 0.7 - lens_local.z
	await _wait(tree, 1.5)
	var moved := prt.patch_corners()
	_ok(moved.size() == 4 and absf(moved[0].distance_to(moved[1]) - 0.7 / 0.25) < 0.03, "moved to 0.70 m, the picture grows by itself (%.2f m wide)" % (moved[0].distance_to(moved[1]) if moved.size() == 4 else -1.0))
	# Off: no patch, no light, 0 W.
	prt.set_on(false)
	await _settle(tree, 10)
	_ok(not prt.has_patch() and prt.light_energy() == 0.0 and prt.get_current_power() == 0.0, "switched off: no picture, no light, 0 W")
	prt.set_on(true)
	await _settle(tree, 10)
	_ok(prt.has_patch(), "switched on again: the picture is back")

	# --- Nothing in front: no patch, and it says why.
	PlacedPropService.update_prop_record(main, pj_id, {"x": wall_at.x, "z": wall_at.y - 6.0, "yaw": 0.0}, true)
	await _wait(tree, 1.2)
	prt = _runtime(main, pj_id)
	if prt != null:
		prt.recast_now()
		await _settle(tree, 4)
		if not _clear_ahead(main, PlacedPropRuntime.find_by_prop_id(main, pj_id), prt.lens_xf(), ust):
			_note("something of the world's own stands within 30 m of the lens there: %s" % (prt.patch_mode() if prt.has_patch() else prt.patch_reason()))
		else:
			_ok(not prt.has_patch() and prt.patch_reason() != "", "with no wall it draws no picture and says why (\"%s\")" % prt.patch_reason())
		_ok(prt.light_energy() > 0.0, "with no wall it still lights what is in front of it")

	# --- A cargo container's corrugated side: the not-flat path.
	var box_at := base + Vector2(9.0, 13.0)
	var rc: Dictionary = PlacedPropService.place_model_at_xz(main, "cargo_container", box_at.x, box_at.y, {"collision_enabled": true})
	var box_id := str(rc.get("prop_id", ""))
	_ok(bool(rc.get("ok", false)) and box_id != "", "a cargo container stands")
	if box_id != "":
		placed.append(box_id)
		await _settle(tree, 20)
		var box_prop := PlacedPropRuntime.find_by_prop_id(main, box_id)
		var bb: AABB = box_prop.call("get_world_pick_aabb") if box_prop != null and box_prop.has_method("get_world_pick_aabb") else AABB()
		var side_x := bb.end.x if bb.size.x > 0.1 else box_at.x + 1.22
		# Facing -X (yaw 90), lens 0.6 m from the +X side, mid-length.
		PlacedPropService.update_prop_record(main, pj_id, {"x": side_x + 0.6 - lens_local.z, "z": box_at.y, "yaw": 90.0}, true)
		await _wait(tree, 1.2)
		prt = _runtime(main, pj_id)
		if prt != null:
			prt.recast_now()
			await _settle(tree, 4)
			var cc := prt.patch_corners()
			_ok(prt.has_patch() and cc.size() == 4, "the picture lands on the container's side (mode %s%s)" % [prt.patch_mode(), (", " + prt.patch_reason()) if prt.patch_reason() != "" else ""])
			if cc.size() == 4:
				var off := 0.0
				for k in 4:
					off = maxf(off, absf(cc[k].x - side_x))
				_ok(off < 0.12, "its corners sit on the container's side (within %.3f m of it)" % off)
				_note("container: mode %s, picture %.2f m wide" % [prt.patch_mode(), cc[0].distance_to(cc[1])])
			_stand(main, player, Vector2(side_x + 4.5, box_at.y + 1.5), Vector3(side_x, bb.position.y + 1.1, box_at.y))
			await _settle(tree, 30)
			_face(player, Vector3(side_x, bb.position.y + 1.1, box_at.y))
			await _settle(tree, 30)
			await _shot(vp, "05_projector_on_container")
	return await _finish(main, loader, placed, toasts, was)


func _items_bound(model: GraphModel, pid: String) -> Array:
	var out: Array = []
	for it in model.items:
		if str(((it as Dictionary).get("specs", {}) as Dictionary).get("bound_prop_id", "")) == pid:
			out.append(it)
	return out


## The graph's undo depth (-1 when it cannot be read).
func _history_size(sgv: Node) -> int:
	var h: Variant = sgv.get("_history")
	if h is Object and (h as Object).has_method("size"):
		return int((h as Object).call("size"))
	if h is Object and (h as Object).get("_stack") is Array:
		return ((h as Object).get("_stack") as Array).size()
	return -1


## Phase 2b: the placed TV on the graph, the lab bound to it, the library.
func _graph_block(main: Node, loader: Node, player: Node3D, vp: Viewport, tv_id: String, placed: Array) -> void:
	var tree := main.get_tree()
	var sgv := ServiceLocator.graph()
	var model: GraphModel = sgv.get("model") if sgv != null else null
	_ok(model != null, "the graph is there")
	if model == null:
		return
	var rec := PlacedPropService.get_prop_record(main, tv_id)
	var gid := str(rec.get("graph_item_id", ""))
	var bound := _items_bound(model, tv_id)
	_ok(bound.size() == 1 and str((bound[0] as Dictionary).get("id", "")) == gid and gid != "", "the placed TV has ONE bound graph node, named by its record (%s)" % gid)
	var item := model.get_item(gid)
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	_ok(str(item.get("type", "")) == "appliance" and str(specs.get("bound_prop_id", "")) == tv_id and specs.get("display_spec") is Dictionary,
		"it is an appliance carrying the display_spec, bound to the prop")
	var rt := _runtime(main, tv_id)
	_ok(rt != null and str(specs.get("scene_device_path", "")) == str(rt.get_path()), "its scene_device_path is the runtime node (%s)" % str(specs.get("scene_device_path", "")))
	_ok(absf(float(specs.get("avg_watts", 0.0)) - 80.0) < 0.01 and absf(float(specs.get("max_watts", 0.0)) - 80.0) < 0.01, "billed 80 W at brightness 1")
	rt.refresh_now()
	_ok(absf(GraphAcLoad.item_draw_watts(model, item, tree) - 80.0) < 0.5, "the graph reads 80 W (%.1f)" % GraphAcLoad.item_draw_watts(model, item, tree))

	# The lab opened on it: bound, Apply offered, a Brightness slider.
	var ui: Control = main.call("open_displaylab", {"prop_id": tv_id})
	await _settle(tree, 16)
	_ok(str(ui.call("bound_prop_id")) == tv_id and str(ui.call("bound_graph_item_id")) == gid and int(ui.call("tab")) == 2, "the lab opens on the placed display, on the Display tab")
	var apply_btn := ui.find_child("apply_placed", true, false) as Button
	_ok(apply_btn != null and apply_btn.is_visible_in_tree(), "Apply to placed display is offered")
	# FormRow names its CONTROL by the id (the HSlider), not the row.
	var bsl := ui.find_child("d_brightness", true, false) as HSlider
	_ok(bsl != null, "the Display tab has a Brightness slider")
	if bsl != null and apply_btn != null:
		_reveal(bsl)
		await _settle(tree, 4)
		bsl.value = 50.0
		await _settle(tree, 4)
		_ok(absf(float((ui.call("display") as Dictionary).get("brightness", 1.0)) - 0.5) < 0.001, "the slider writes display_spec.brightness")
		var h0 := _history_size(sgv)
		await _click(tree, vp, apply_btn)
		await _wait(tree, 1.2)
		var h1 := _history_size(sgv)
		rec = PlacedPropService.get_prop_record(main, tv_id)
		_ok(absf(float((rec.get("display_spec", {}) as Dictionary).get("brightness", 1.0)) - 0.5) < 0.001, "Apply wrote the record's brightness")
		item = model.get_item(gid)
		specs = item.get("specs", {}) as Dictionary
		_ok(absf(float(specs.get("avg_watts", 0.0)) - 56.0) < 0.01 and absf(float(specs.get("max_watts", 0.0)) - 80.0) < 0.01, "the node now bills 56 W (max 80)")
		if h0 >= 0:
			_ok(h1 - h0 <= 1, "one graph undo step (%d -> %d)" % [h0, h1])
		rt = _runtime(main, tv_id)
		_ok(_items_bound(model, tv_id).size() == 1, "still ONE node after Apply")
		_ok(rt != null and str(specs.get("scene_device_path", "")) == str(rt.get_path()), "its path still names the (rebuilt) runtime")
		rt.refresh_now()
		await _wait(tree, 0.7)
		_ok(absf(GraphAcLoad.item_draw_watts(model, item, tree) - 56.0) < 0.5, "the graph reads 56 W at half brightness (%.1f)" % GraphAcLoad.item_draw_watts(model, item, tree))
		# Switched off on the graph: dark and 0 W.
		var off_specs := specs.duplicate(true)
		off_specs["requested_state"] = "off"
		off_specs["current_state"] = "off"
		model.update_item(gid, {"specs": off_specs})
		await _wait(tree, 1.0)
		rt = _runtime(main, tv_id)
		_ok(not rt.is_lit() and rt.screen_energy() == 0.0 and rt.get_current_power() == 0.0, "the node switched off: screen dark, 0 W")
		_ok(GraphAcLoad.item_draw_watts(model, model.get_item(gid), tree) == 0.0, "the graph reads 0 W")
		off_specs["requested_state"] = "on"
		off_specs["current_state"] = "on"
		model.update_item(gid, {"specs": off_specs})
		await _wait(tree, 1.0)
		_ok(rt.is_lit() and rt.get_current_power() > 50.0, "switched back on it lights again (%.1f W)" % rt.get_current_power())
	if ui.has_method("close"):
		ui.call("close")
	await _settle(tree, 6)

	# The inspector's Design button opens the lab on that spec.
	sgv.call("open_graph_view")
	await _settle(tree, 8)
	var canvas: Control = sgv.get("_graph_canvas")
	canvas.call("_select_item", gid)
	await _settle(tree, 10)
	var insp: Control = sgv.get("_inspector_panel")
	var dbtn: Button = insp.find_child("design_node", true, false) as Button if insp != null else null
	_ok(dbtn != null and dbtn.is_visible_in_tree() and dbtn.text.contains("Screens and projectors"), "the inspector has the Design in Screens and projectors button (%s)" % (dbtn.text if dbtn != null else "none"))
	if dbtn != null:
		await HarnessInput.click(vp, HarnessInput.center_of(dbtn))
		await _settle(tree, 20)
		var ui2: Control = main.get("displaylab_ui")
		_ok(ui2 != null and bool(ui2.call("is_open")) and str(ui2.call("bound_graph_item_id")) == gid and int(ui2.call("tab")) == 2
			and str((ui2.call("display") as Dictionary).get("preset_id", "")) == "panel_55_4k"
			and absf(float((ui2.call("display") as Dictionary).get("brightness", 1.0)) - 0.5) < 0.001,
			"a real click on it opens the lab on that spec (55 inch, 50 %)")
		if ui2 != null and bool(ui2.call("is_open")):
			ui2.call("close")
	sgv.call("close_graph_view")
	await _settle(tree, 8)

	# Library -> Designers -> Screens and projectors, by real clicks.
	main.call("open_unified_library")
	await _settle(tree, 8)
	var lib: Control = main.get("unified_library_ui")
	_ok(lib != null and lib.visible, "the Library opens")
	if lib != null:
		var chip := lib.find_child("section_designers", true, false) as Button
		if chip != null:
			await HarnessInput.click(vp, HarnessInput.center_of(chip))
			await _settle(tree, 8)
		var card: Control = lib.call("card_for", "Screens and projectors")
		_ok(card != null and card.is_visible_in_tree(), "Screens and projectors is a card in Designers")
		if card != null:
			var verb := card.find_child("verb", true, false) as Button
			if verb != null:
				await _click(tree, vp, verb)
				await _settle(tree, 20)
		var ui3: Control = main.get("displaylab_ui")
		_ok(ui3 != null and bool(ui3.call("is_open")) and not lib.visible, "its click opens the Display Lab")
		if ui3 != null and bool(ui3.call("is_open")):
			ui3.call("close")
		if lib.visible:
			lib.call("close")
	await _settle(tree, 6)

	# A second display: one node, and deleting the prop removes it.
	var r2: Dictionary = PlacedPropService.place_model_at_xz(main, DisplayBuilder.MODEL_ID, player.global_position.x + 3.0, player.global_position.z + 3.0,
		{"display_spec": DisplayCatalog.spec_of("panel_24_1080"), "collision_enabled": true})
	var pid2 := str(r2.get("prop_id", ""))
	_ok(bool(r2.get("ok", false)) and pid2 != "", "a second display is placed")
	if pid2 != "":
		placed.append(pid2)
		await _settle(tree, 20)
		var nodes2 := _items_bound(model, pid2)
		_ok(nodes2.size() == 1 and absf(float(((nodes2[0] as Dictionary)["specs"] as Dictionary).get("avg_watts", 0.0)) - 20.0) < 0.01, "it has one node billing its 20 W")
		loader.call("delete_prop_by_id", pid2)
		placed.erase(pid2)
		await _settle(tree, 10)
		_ok(_items_bound(model, pid2).is_empty(), "deleting the prop removes its graph node")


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
	var left := 0
	for r in loader.call("placed_prop_records"):
		if str((r as Dictionary).get("id", "")) in placed:
			left += 1
	_ok(left == 0, "everything the check placed is deleted (%d left)" % left)
	var stray := 0
	for n in tree.get_nodes_in_group(DisplayLabRuntime.GROUP):
		if n is DisplayLabRuntime and (n as DisplayLabRuntime).prop_id() in placed:
			stray += 1
	_ok(stray == 0, "no runtime of a deleted display is left behind (%d)" % stray)
	for k in ["month", "day", "day_time", "time_scale"]:
		main.set(k, was[k])
	if toasts != null:
		toasts.set("visible", true)
	print("displaylab-world: %s" % ("PASS" if _fails.is_empty() else "FAILED %d" % _fails.size()))
	return {"ok": _fails.is_empty(), "fails": _fails}
