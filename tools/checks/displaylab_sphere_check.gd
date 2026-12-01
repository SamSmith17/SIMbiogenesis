extends RefCounted

## The Display Lab's sphere warp (F-032 Phase 4) on a REAL world with REAL
## input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/displaylab_sphere_check.gd -Label displaylab_sphere -Timeout 900
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##
## Opens the Display Lab, clicks the tetrahedral four-projector rig and the
## Sphere tab's mode chips, and holds three independent things to each other:
##   1. each projector's preview frame as the GPU drew it (the warp shader in
##      its bare SubViewport) against DisplayWarp.frame_image, the CPU mirror,
##      at the same size and spin;
##   2. the warp shader with no blend against a Camera3D standing at the lens
##      with the projector's KEEP_WIDTH frustum, looking at an unshaded globe
##      mesh (no warp shader involved);
##   3. the studio sphere in Difference mode (audience minus lasers), black
##      where the surface is squarely lit.
## The same is repeated on the placeholder rig (ultra-short-throw lenses with a
## big lens offset) with the map's axis tilted. Then Play / Pause by clicks,
## the 20 Hz cap, the previews stopping (UPDATE_DISABLED, counter frozen) on
## the Flat wall tab and when the lab closes, Render full frame by a click,
## the UI audit, and shots.
##
## The map for the comparisons is DisplayWarp.test_equirect: rgb = 0.5 + 0.4 n,
## smooth everywhere, so a wrong latitude, longitude, tilt or spin shows as a
## colour error and texture filtering cannot hide or fake one.
##
## THRESHOLDS (per channel, 0..1), from the CPU mirror's own sensitivity:
##   FRAME_TOL 0.006 (1.5 / 255). Two 8-bit roundings cost up to ~0.002. The
##     same frame with the map turned 5 degrees differs by 0.011-0.014 on these
##     rigs (20 degrees: 0.044-0.058), so half of a 5 degree error fails; the
##     check also measures that 5 degree control on the spot.
##   DIFF_TOL 0.08 on the DISPLAYED Difference picture. The display curve
##     multiplies small linear errors by ~13 near black, so the previews' 8-bit
##     steps, summed over overlapping frames (0.002 linear), show as ~0.03. A
##     20 degree disagreement shows as ~0.34: the check sets one and asks for
##     more than 0.2.
##   Pixels are compared only where the surface is squarely lit
##     (DisplayWarp.squareness >= 0.5): next to a projector's grazing cut-off a
##     384-pixel preview goes from full to nothing inside one pixel.

const FRAME_TOL := 0.006
const DIFF_TOL := 0.08
const DIFF_CONTROL := 0.2
const SQUARE_MIN := 0.5
const TETRA := "Four-projector sphere (tetrahedral)"
const PLACEHOLDER := "Three-laser globe (placeholder)"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("displaylab sphere %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


## A PNG of a viewport (nothing is saved where there is no renderer).
func _shot(v: Viewport, path: String) -> void:
	var tex := v.get_texture()
	var img := tex.get_image() if tex != null else null
	if img != null:
		img.save_png(path)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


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
	await HarnessInput.click(vp, _center(c))
	await _settle(tree, 8)


func _click_named(ui: Control, tree: SceneTree, vp: Viewport, name: String) -> bool:
	var c := ui.find_child(name, true, false) as Control
	if c == null or not c.is_visible_in_tree():
		return false
	await _click(tree, vp, c)
	return true


func _pick_rig(ui: Control, tree: SceneTree, vp: Viewport, name: String) -> bool:
	var entries: Array = ui.get("_entries")
	var idx := -1
	for i in entries.size():
		if str((entries[i] as Dictionary)["name"]) == name:
			idx = i
	if idx < 0:
		return false
	var shell: DesignerShell = ui.call("shell")
	if shell.is_folded() and not shell.left_popup_shown():
		shell.show_left_popup()
		await _settle(tree, 4)
	var gal: DesignGallery = ui.call("gallery")
	await HarnessInput.click(vp, _center(gal.row_button(idx)))
	await _settle(tree, 10)
	if shell.left_popup_shown():
		shell.hide_left_popup()
		await _settle(tree, 4)
	return true


func _frames(ui: Control) -> int:
	return int((ui.call("warp_stats") as Dictionary)["frames"])


func _live(ui: Control) -> int:
	return int((ui.call("warp_stats") as Dictionary)["live"])


## Redraw the previews now and let the GPU finish.
func _redraw(ui: Control, tree: SceneTree) -> void:
	ui.call("redraw_frames_now")
	await _settle(tree, 4)


## Every projector's preview against the CPU mirror, and the shader with no
## blend against the camera render. `tag` names the rig in the lines.
func _compare_frames(ui: Control, tree: SceneTree, tag: String, dir: String) -> void:
	var rig: Dictionary = ui.call("rig")
	var p := DisplayWarp.prep(rig)
	var eq_img: Image = ui.call("sphere_equirect_image")
	_ok(eq_img != null and not eq_img.is_empty(), "%s: the map on the sphere can be read back" % tag)
	if eq_img == null or eq_img.is_empty():
		return
	var ed := DisplayWarp.image_data(eq_img)
	var spin := float(ui.call("spin_deg"))
	await _redraw(ui, tree)
	for i in int(p["n"]):
		var sz := DisplayWarp.preview_size(p, i)
		var gpu: Image = ui.call("laser_frame_image", i)
		if gpu == null or gpu.is_empty():
			_ok(false, "%s P%d: the preview frame can be read" % [tag, i + 1])
			continue
		_ok(gpu.get_size() == sz, "%s P%d: the preview is %d x %d (%s)" % [tag, i + 1, sz.x, sz.y, str(gpu.get_size())])
		var cpu := DisplayWarp.frame_image(p, i, ed, sz.x, sz.y, spin)
		var c := DisplayWarp.compare(gpu, cpu)
		var lit_a := int(c["lit_a"])
		var lit_b := int(c["lit_b"])
		_ok(int(c["n"]) > 500 and float(c["mean"]) <= FRAME_TOL,
			"%s P%d: the shader's frame is the CPU mirror's (mean diff %.4f over %d lit pixels, limit %.3f)" % [tag, i + 1, float(c["mean"]), int(c["n"]), FRAME_TOL])
		_ok(absi(lit_a - lit_b) <= int(0.03 * float(maxi(lit_a, lit_b))) + 20,
			"%s P%d: both light the same pixels (%d vs %d)" % [tag, i + 1, lit_a, lit_b])
		if i == 0:
			# The control: the same frame with the map 5 degrees on must fail.
			var off := DisplayWarp.compare(gpu, DisplayWarp.frame_image(p, i, ed, sz.x, sz.y, spin + 5.0))
			_ok(float(off["mean"]) > FRAME_TOL * 1.5, "%s P1: a map 5 degrees off would be caught (%.4f)" % [tag, float(off["mean"])])
			gpu.save_png("%s/%s_p1_frame.png" % [dir, tag])
			cpu.save_png("%s/%s_p1_frame_cpu.png" % [dir, tag])
		# Method 2: no warp shader at all.
		var ray: Image = await ui.call("debug_ray_frame", i, false)
		var cam: Image = await ui.call("debug_camera_frame", i)
		if ray == null or cam == null or ray.is_empty() or cam.is_empty():
			_ok(false, "%s P%d: the camera render and the plain shader frame can be read" % [tag, i + 1])
			continue
		var cc := DisplayWarp.compare(ray, cam)
		var both := int(cc["both"])
		var most := maxi(int(cc["lit_a"]), int(cc["lit_b"]))
		_ok(int(cc["n"]) > 500 and float(cc["mean"]) <= FRAME_TOL,
			"%s P%d: a camera at the lens sees what the warp shader computes (mean diff %.4f over %d pixels, limit %.3f)" % [tag, i + 1, float(cc["mean"]), int(cc["n"]), FRAME_TOL])
		_ok(most > 0 and float(both) >= 0.95 * float(most), "%s P%d: and the same silhouette (%d of %d pixels shared)" % [tag, i + 1, both, most])
		if i == 0:
			ray.save_png("%s/%s_p1_plain_shader.png" % [dir, tag])
			cam.save_png("%s/%s_p1_camera.png" % [dir, tag])
			var wrong := DisplayWarp.compare(cam, DisplayWarp.frame_image(p, i, ed, sz.x, sz.y, spin + 5.0, false))
			_ok(float(wrong["mean"]) > FRAME_TOL * 1.5, "%s P1: the camera render is at this spin, not 5 degrees off (%.4f)" % [tag, float(wrong["mean"])])


## The studio's picture over the squarely lit part of the sphere:
## {n, mean (of the brightest channel), img}.
func _sphere_pixels(ui: Control, studio: StudioViewport) -> Dictionary:
	var img := studio.image()
	if img == null or img.is_empty():
		return {"n": 0, "mean": 1.0, "img": null, "pts": []}
	var p := DisplayWarp.prep(ui.call("rig") as Dictionary)
	var pts: Array = []
	var sum := 0.0
	for y in range(2, img.get_height() - 2, 3):
		for x in range(2, img.get_width() - 2, 3):
			var at: Vector3 = ui.call("sphere_point_at_pixel", Vector2(float(x) + 0.5, float(y) + 0.5))
			if at == Vector3.INF or DisplayWarp.squareness(p, at) < SQUARE_MIN:
				continue
			var c := img.get_pixel(x, y)
			sum += maxf(c.r, maxf(c.g, c.b))
			pts.append(Vector2i(x, y))
	return {"n": pts.size(), "mean": sum / float(maxi(pts.size(), 1)), "img": img, "pts": pts}


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var dir := "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(dir)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	main.set("time_scale", 0.0)
	# The plain studio for the pixel checks: on the site the game's own
	# exposure, glow and weather would be in the picture.
	var on_site_before := StudioSite.wanted()
	StudioSite.set_wanted(false)
	var ui: Control = main.call("open_displaylab", {})
	await _settle(tree, 20)
	_ok(ui != null and bool(ui.call("is_open")), "the Display Lab opened")
	if ui == null:
		return {"ok": false, "fails": _fails}
	var studio: StudioViewport = ui.call("studio")

	# --- The tetrahedral rig by a REAL click; the Sphere tab opens on Coverage.
	_ok(await _pick_rig(ui, tree, vp, TETRA), "the list holds the tetrahedral rig")
	_ok(str((ui.call("rig") as Dictionary)["name"]) == TETRA, "a click loads it")
	ui.call("solve_now")
	await _settle(tree, 6)
	_ok(str(ui.call("sphere_mode")) == "coverage", "the Sphere tab opens on the coverage map")
	var row := ui.find_child("laser_frames", true, false) as Control
	_ok(row != null and not row.is_visible_in_tree(), "with no frames row")
	_ok(_live(ui) == 0 and _frames(ui) == 0, "and no preview has been drawn (%s)" % str(ui.call("warp_stats")))
	var chips_ok := true
	for nm in ["sphere_mode_coverage", "sphere_mode_audience", "sphere_mode_lasers", "sphere_mode_difference"]:
		var b := ui.find_child(nm, true, false) as Button
		if b == null or not b.is_visible_in_tree():
			chips_ok = false
	_ok(chips_ok, "the four mode chips are over the studio")
	_ok(not (ui.find_child("sphere_play", true, false) as Control).is_visible_in_tree(), "the spin controls wait for a globe mode")

	# --- Audience by a REAL click.
	_ok(await _click_named(ui, tree, vp, "sphere_mode_audience"), "a click on Audience")
	_ok(str(ui.call("sphere_mode")) == "audience" and row.is_visible_in_tree(), "the sphere carries the map and the frames row shows")
	await _settle(tree, 12)
	var shown := 0
	for i in 4:
		var tr := ui.find_child("laser_frame_%d" % i, true, false) as TextureRect
		if tr != null and tr.is_visible_in_tree() and tr.texture != null:
			shown += 1
	_ok(shown == 4 and int((ui.call("warp_stats") as Dictionary)["viewports"]) == 4, "one frame per projector (%d shown, %s)" % [shown, str(ui.call("warp_stats"))])
	_ok(_frames(ui) >= 1, "and they have been drawn")
	for nm in ["sphere_play", "sphere_spin", "sphere_layer", "sphere_full_frame"]:
		var c := ui.find_child(nm, true, false) as Control
		_ok(c != null and c.is_visible_in_tree(), "%s is there" % nm)
	var layer_img: Image = ui.call("sphere_equirect_image")
	_ok(layer_img != null and layer_img.get_width() == 2 * layer_img.get_height(), "the grid layer is a 2:1 equirect (%s)" % (str(layer_img.get_size()) if layer_img != null else "-"))
	_shot(studio.viewport, "%s/01_audience_grid.png" % dir)

	# --- The smooth test map, a fixed spin, and the three-way comparison.
	ui.call("debug_set_equirect", DisplayWarp.test_equirect(512, 256))
	ui.call("set_spin_deg", 37.0)
	await _settle(tree, 6)
	await _compare_frames(ui, tree, "tetra", dir)
	_shot(studio.viewport, "%s/02_audience.png" % dir)
	_shot(vp, "%s/02_audience_ui.png" % dir)

	# --- Through the lasers and Difference by REAL clicks.
	for n3 in ["_proj_root", "_lines_mi", "_dark_mi", "_dark_lbl"]:
		var nd := ui.get(n3) as Node3D
		if nd != null:
			nd.visible = false
	if studio.person != null:
		studio.person.visible = false
	var c0 := DisplayRig.sphere_centre(ui.call("rig") as Dictionary)
	var r0 := DisplayRig.sphere_radius(ui.call("rig") as Dictionary)
	studio.frame_sphere(c0, r0 * 1.15, 1.2)
	await _settle(tree, 6)
	var aud := _sphere_pixels(ui, studio)
	_ok(int(aud["n"]) > 300 and float(aud["mean"]) > 0.3, "the audience sphere is a bright map (%d squarely lit pixels, mean %.3f)" % [int(aud["n"]), float(aud["mean"])])
	_ok(await _click_named(ui, tree, vp, "sphere_mode_lasers"), "a click on Through the lasers")
	_ok(str(ui.call("sphere_mode")) == "lasers", "the sphere is drawn from the projectors' frames")
	await _redraw(ui, tree)
	await _settle(tree, 4)
	var las := _sphere_pixels(ui, studio)
	if aud["img"] != null and las["img"] != null:
		var d_sum := 0.0
		var pts: Array = aud["pts"]
		for q in pts:
			var a := (aud["img"] as Image).get_pixel((q as Vector2i).x, (q as Vector2i).y)
			var b := (las["img"] as Image).get_pixel((q as Vector2i).x, (q as Vector2i).y)
			d_sum += maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))
		var d_mean := d_sum / float(maxi(pts.size(), 1))
		_ok(d_mean <= 0.04, "through the lasers, the squarely lit sphere looks like the audience view (mean diff %.4f)" % d_mean)
	_shot(studio.viewport, "%s/03_lasers.png" % dir)
	_ok(await _click_named(ui, tree, vp, "sphere_mode_difference"), "a click on Difference")
	_ok(str(ui.call("sphere_mode")) == "difference", "the sphere shows audience minus lasers")
	await _redraw(ui, tree)
	await _settle(tree, 4)
	var dif := _sphere_pixels(ui, studio)
	_ok(int(dif["n"]) > 300 and float(dif["mean"]) <= DIFF_TOL,
		"Difference is black where the sphere is squarely lit (mean %.4f over %d pixels, limit %.2f)" % [float(dif["mean"]), int(dif["n"]), DIFF_TOL])
	_shot(studio.viewport, "%s/04_difference.png" % dir)
	ui.call("debug_set_view_spin_offset", 20.0)
	await _settle(tree, 6)
	var dif20 := _sphere_pixels(ui, studio)
	_ok(float(dif20["mean"]) >= DIFF_CONTROL, "and lights up when the two disagree by 20 degrees (mean %.3f)" % float(dif20["mean"]))
	_shot(studio.viewport, "%s/04_difference_20deg_control.png" % dir)
	ui.call("debug_set_view_spin_offset", 0.0)
	for n3 in ["_proj_root", "_lines_mi"]:
		var nd2 := ui.get(n3) as Node3D
		if nd2 != null:
			nd2.visible = true
	if studio.person != null:
		studio.person.visible = true
	(ui.find_child("fit", true, false) as Button).pressed.emit()
	await _settle(tree, 4)

	# --- The lasers view with the frames row, and the UI audit.
	await _click_named(ui, tree, vp, "sphere_mode_lasers")
	await _redraw(ui, tree)
	await _settle(tree, 6)
	_shot(vp, "%s/05_lasers_ui.png" % dir)
	var audit := UiAudit.run(vp)
	print("displaylab sphere: ui audit (lasers) - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the Sphere tab with the frames row has no UI audit errors")

	# --- Play and Pause by REAL clicks; the previews redraw at most 20 a second.
	var f0 := _frames(ui)
	var s0 := float(ui.call("spin_deg"))
	var t0 := Time.get_ticks_msec()
	_ok(await _click_named(ui, tree, vp, "sphere_play"), "a click on Play")
	_ok(bool(ui.call("spin_playing")), "the map spins")
	await tree.create_timer(1.0).timeout
	var f1 := _frames(ui)
	var s1 := float(ui.call("spin_deg"))
	var secs := float(Time.get_ticks_msec() - t0) / 1000.0
	_ok(absf(s1 - s0) > 2.0, "the spin angle moves (%.1f to %.1f degrees in %.1f s)" % [s0, s1, secs])
	_ok(f1 - f0 >= 3 and float(f1 - f0) <= secs * 20.0 + 3.0, "the previews follow, at most 20 times a second (%d redraws in %.1f s)" % [f1 - f0, secs])
	_ok(await _click_named(ui, tree, vp, "sphere_play"), "a click on Pause")
	_ok(not bool(ui.call("spin_playing")), "the map stops")
	await tree.create_timer(0.3).timeout
	var f2 := _frames(ui)
	var s2 := float(ui.call("spin_deg"))
	await tree.create_timer(0.5).timeout
	_ok(_frames(ui) == f2 and absf(float(ui.call("spin_deg")) - s2) < 1e-9 and _live(ui) == 0,
		"paused: no redraw, the angle holds, every preview is UPDATE_DISABLED (%s)" % str(ui.call("warp_stats")))

	# --- The previews stop with the tab.
	await _click_named(ui, tree, vp, "sphere_play")
	await tree.create_timer(0.3).timeout
	_ok(bool(ui.call("spin_playing")), "spinning again")
	_ok(await _click_named(ui, tree, vp, "tab_wall"), "a click on Flat wall")
	await _settle(tree, 4)
	var f3 := _frames(ui)
	await tree.create_timer(0.5).timeout
	var all_off := true
	for i in 4:
		var lv: SubViewport = ui.call("laser_viewport", i)
		if lv != null and lv.render_target_update_mode != SubViewport.UPDATE_DISABLED:
			all_off = false
	_ok(int(ui.call("tab")) == 1 and not bool(ui.call("spin_playing")) and _frames(ui) == f3 and all_off and _live(ui) == 0,
		"on the Flat wall tab the spin pauses and the previews are off (%s)" % str(ui.call("warp_stats")))
	_ok(await _click_named(ui, tree, vp, "tab_sphere"), "a click back on Sphere")
	await _settle(tree, 10)
	_ok(str(ui.call("sphere_mode")) == "lasers" and row.is_visible_in_tree() and not bool(ui.call("spin_playing")),
		"the Sphere tab comes back in the same mode, still paused")

	# --- The layer, the spin speed and the blend are the rig's (undoable).
	vp.gui_release_focus()
	_ok(bool(ui.call("set_sphere_layer", "pvout")) and str(((ui.call("rig") as Dictionary)["globe"] as Dictionary)["layer"]) == "pvout", "the map layer is saved in the rig")
	var lo := ui.find_child("sphere_layer", true, false) as OptionButton
	_ok(lo != null and str(lo.get_item_metadata(lo.selected)) == "pvout", "and the picker follows")
	await HarnessInput.key(vp, KEY_Z, true)
	await _settle(tree, 6)
	_ok(str(((ui.call("rig") as Dictionary)["globe"] as Dictionary)["layer"]) == "grid", "Ctrl+Z puts the grid back")
	var sb := ui.find_child("sphere_spin", true, false) as SpinBox
	sb.value = 24.0
	await _settle(tree, 4)
	_ok(absf(float(((ui.call("rig") as Dictionary)["globe"] as Dictionary)["spin_deg_per_s"]) - 24.0) < 1e-6, "the spin box sets the rig's speed")

	# --- The placeholder rig: ultra-short-throw lenses with a lens offset, the
	# map's axis tilted, a wider ramp. The same three-way comparison.
	_ok(await _pick_rig(ui, tree, vp, PLACEHOLDER), "the list holds the placeholder rig")
	ui.call("set_field", "sphere.tilt_deg", 23.4)
	ui.call("set_field", "blend.ramp", 0.3)
	ui.call("set_spin_deg", 211.0)
	await _settle(tree, 10)
	_ok(str(ui.call("sphere_mode")) == "lasers", "a new rig keeps the mode")
	await _compare_frames(ui, tree, "placeholder", dir)
	await _settle(tree, 6)
	_shot(studio.viewport, "%s/06_placeholder_lasers.png" % dir)
	var unused := float(ui.call("warp_unused_frac"))
	var unc := float((ui.call("solve_now") as Dictionary)["uncovered_frac"])
	_ok(unused >= unc - 0.01 and unused < unc + 0.25, "the blend uses a little less than the projectors light (%.3f unused, %.3f unlit)" % [unused, unc])

	# --- Render full frame by a REAL click: one 1920 x 1080 PNG, then freed.
	var path := "user://displaylab_designs/%s/laser_1.png" % str((ui.call("rig") as Dictionary)["name"]).to_lower().strip_edges().replace(" ", "_").validate_filename()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var sel0 := ui.find_child("sel_p0", true, false) as Button
	if sel0 != null:
		await _click(tree, vp, sel0)
	_ok(await _click_named(ui, tree, vp, "sphere_full_frame"), "a click on Render full frame")
	for _w in 60:
		if FileAccess.file_exists(path) and not bool((ui.call("warp_stats") as Dictionary)["full_busy"]):
			break
		await tree.process_frame
	var full := Image.load_from_file(ProjectSettings.globalize_path(path)) if FileAccess.file_exists(path) else null
	_ok(full != null and full.get_size() == Vector2i(1920, 1080), "it writes laser_1.png at 1920 x 1080 (%s)" % (str(full.get_size()) if full != null else "no file"))
	if full != null:
		var small := full.duplicate() as Image
		var psz := DisplayWarp.preview_size(ui.call("rig") as Dictionary, 0)
		small.resize(psz.x, psz.y, Image.INTERPOLATE_BILINEAR)
		var fc := DisplayWarp.compare(small, ui.call("laser_frame_image", 0) as Image)
		_ok(int(fc["n"]) > 500 and float(fc["mean"]) < 0.03, "the full frame is the preview's picture, sharper (mean diff %.4f)" % float(fc["mean"]))
	_ok(ui.find_child("LaserOneOff", true, false) == null and not bool((ui.call("warp_stats") as Dictionary)["full_busy"]), "the full-size viewport is gone again")

	# --- On the site (the game's own light): the previews still follow.
	StudioSite.set_wanted(true)
	await _settle(tree, 12)
	var f4 := _frames(ui)
	ui.call("set_spin_deg", 250.0)
	await tree.create_timer(0.4).timeout
	_ok(_frames(ui) > f4, "with the studio standing on the site the previews still redraw")
	_shot(studio.viewport, "%s/07_lasers_on_site.png" % dir)
	StudioSite.set_wanted(false)
	await _settle(tree, 8)

	# --- Esc closes it; everything stops.
	await _click_named(ui, tree, vp, "sphere_play")
	vp.gui_release_focus()
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _settle(tree, 6)
	var f5 := _frames(ui)
	await tree.create_timer(0.4).timeout
	_ok(not bool(ui.call("is_open")), "Esc closed the Display Lab")
	_ok(_frames(ui) == f5 and _live(ui) == 0 and not bool(ui.call("spin_playing")), "closed: the previews are off and the spin has stopped (%s)" % str(ui.call("warp_stats")))
	StudioSite.set_wanted(on_site_before)
	if toasts != null:
		toasts.set("visible", true)
	print("displaylab sphere: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
