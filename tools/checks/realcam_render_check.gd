extends RefCounted

## F-052 slice 2, the real camera's render, on a real world (sandbox; WRITTEN, NOT YET
## RUN: slice 2 was built without a windowed Godot). Bombay Beach is the intended
## world (open ground, the sky and a shoreline in view), and Mount Vernon works:
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/realcam_render_check.gd -Label realcam_render -Timeout 900
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/realcam_render_check.gd -Label realcam_render_720 -UserArgs @("--window-size=1280x720") -Timeout 900
## Shots go under screenshots\realcam_render\ (the harness shots dir).
##
## What it asserts, through a REAL RealCamRenderer on the live Main viewport:
##  - a neutral pinhole takes the fast path (one viewport, no shader) and draws;
##  - a lens curve takes the remap (two viewports: the overscan, then the lens)
##    and draws, its centre is not black;
##  - a pinhole forced through the remap (a vignette so faint it changes nothing)
##    matches the fast path's picture within a small mean difference;
##  - vignette darkens the corners against the centre, +1 EV brightens, saturation
##    0 leaves grey, the lens corners past max theta are black;
##  - set_active(false) stops both viewports, set_active(true) restarts them;
##  - a lens wider than ~150 degrees is drawn through the cube (slice 7; mask mode still
##    refuses it, needs_cube, with no texture);
##  - the preview ("Render as camera…"): the root viewport's own 3D is off while
##    it shows, a full-window picture of the renderer is on a canvas layer, the
##    camera claim stands at the record's pose, and end() gives it all back.
## It changes nothing that persists: the record it adds to the world's camera
## document is removed again and save_real_cameras() is never called, and no
## footage path is read or written.

const OUT := Vector2i(640, 360)
const SETTLE := 8

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	# Only a failing check prints a harness failure token.
	print("realcam-render %s: %s" % ["ok" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _shot(name: String, img: Image) -> void:
	if img == null:
		return
	DirAccess.make_dir_recursive_absolute(_dir)
	img.save_png("%s/%s.png" % [_dir, name])


## Mean 0..255 luminance of a rectangle (fractions of the image).
func _lum(img: Image, x0: float, y0: float, x1: float, y1: float) -> float:
	var w := img.get_width()
	var h := img.get_height()
	var sum := 0.0
	var n := 0
	for y in range(int(y0 * h), maxi(int(y1 * h), int(y0 * h) + 1)):
		for x in range(int(x0 * w), maxi(int(x1 * w), int(x0 * w) + 1)):
			var c := img.get_pixel(clampi(x, 0, w - 1), clampi(y, 0, h - 1))
			sum += (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) * 255.0
			n += 1
	return sum / float(maxi(n, 1))


func _mean_abs_diff(a: Image, b: Image) -> float:
	if a.get_size() != b.get_size():
		return 999.0
	var sum := 0.0
	var n := 0
	for y in range(0, a.get_height(), 3):
		for x in range(0, a.get_width(), 3):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			sum += (absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b)) / 3.0 * 255.0
			n += 1
	return sum / float(maxi(n, 1))


## A record standing where the player's camera is, looking where it was
## asked, with a lens of `fisheye` and `f_px` at OUT.
func _record(at: Vector3, fisheye: float, f_px: float) -> Dictionary:
	var rec := RealCameraRecord.defaults()
	rec["id"] = RealCameraRecord.new_id()
	rec["name"] = "Render check"
	rec["pose"]["site"] = [at.x, at.y, at.z]
	rec["image"] = {"w": OUT.x, "h": OUT.y}
	rec["lens"]["f_px"] = f_px
	rec["lens"]["cx"] = float(OUT.x - 1) * 0.5
	rec["lens"]["cy"] = float(OUT.y - 1) * 0.5
	rec["lens"]["fisheye"] = fisheye
	return rec


func _grab(rc: RealCamRenderer, tree: SceneTree) -> Image:
	await _settle(tree, SETTLE)
	var tex := rc.texture()
	return tex.get_image() if tex != null else null


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	await _settle(tree, 30)
	var root_vp: Viewport = main.get_viewport()
	var player_cam := root_vp.get_camera_3d()
	_ok(player_cam != null, "the player's camera exists")
	if player_cam == null:
		return {"ok": false, "fails": _fails}
	var at := player_cam.global_position

	# ---- the fast path: a neutral pinhole -------------------------------------
	var rc := RealCamRenderer.new()
	rc.name = "RealCamRenderCheck"
	main.add_child(rc)
	var pin := _record(at, 0.0, 400.0)
	_ok(rc.setup(root_vp, player_cam, pin, OUT, {"mode": RealCamRenderer.MODE_INTERACTIVE}), "a neutral pinhole sets up")
	_ok(not rc.uses_remap(), "a neutral pinhole takes the fast path (no shader)")
	_ok(int(rc.stats()["live"]) == 1, "the fast path draws ONE viewport")
	var img_pin := await _grab(rc, tree)
	_ok(img_pin != null and img_pin.get_size() == OUT, "the pinhole picture is the output size")
	if img_pin != null:
		_shot("pinhole_fast", img_pin)
		_ok(_lum(img_pin, 0.0, 0.0, 1.0, 1.0) > 2.0, "the pinhole picture is not black (%.1f)" % _lum(img_pin, 0.0, 0.0, 1.0, 1.0))

	# ---- the same pinhole through the remap -------------------------------------
	var faint := pin.duplicate(true)
	faint["vignette"]["v"] = [0.0001, 0.0, 0.0]
	rc.set_record(faint)
	_ok(rc.uses_remap(), "a pinhole with a vignette goes through the remap")
	_ok(int(rc.stats()["live"]) == 2, "the remap draws TWO viewports (the overscan, then the lens)")
	var img_remap := await _grab(rc, tree)
	if img_remap != null and img_pin != null:
		_shot("pinhole_remap", img_remap)
		var d := _mean_abs_diff(img_pin, img_remap)
		_ok(d < 8.0, "the remap of a pinhole matches the frustum render (mean difference %.2f of 255)" % d)

	# ---- vignette, exposure, saturation -----------------------------------------
	var neutral_remap := pin.duplicate(true)
	neutral_remap["lens"]["fisheye"] = 0.001
	rc.set_record(neutral_remap)
	var img_n := await _grab(rc, tree)
	var vig := neutral_remap.duplicate(true)
	vig["vignette"]["v"] = [-0.8, 0.0, 0.0]
	rc.set_record(vig)
	var img_v := await _grab(rc, tree)
	if img_n != null and img_v != null:
		_shot("vignette", img_v)
		var corner_n := _lum(img_n, 0.0, 0.0, 0.1, 0.1)
		var corner_v := _lum(img_v, 0.0, 0.0, 0.1, 0.1)
		var mid_n := _lum(img_n, 0.45, 0.45, 0.55, 0.55)
		var mid_v := _lum(img_v, 0.45, 0.45, 0.55, 0.55)
		_ok(corner_v < corner_n * 0.8 + 0.5, "the vignette darkens the corners (%.1f -> %.1f)" % [corner_n, corner_v])
		_ok(absf(mid_v - mid_n) <= maxf(mid_n * 0.05, 2.0), "and leaves the middle alone (%.1f -> %.1f)" % [mid_n, mid_v])
	var bright := neutral_remap.duplicate(true)
	bright["color"]["exposure_ev"] = 1.0
	rc.set_record(bright)
	var img_b := await _grab(rc, tree)
	if img_n != null and img_b != null:
		_shot("exposure_plus1", img_b)
		_ok(_lum(img_b, 0.0, 0.0, 1.0, 1.0) >= _lum(img_n, 0.0, 0.0, 1.0, 1.0), "+1 EV is not darker")
	var grey := neutral_remap.duplicate(true)
	grey["color"]["saturation"] = 0.0
	rc.set_record(grey)
	var img_g := await _grab(rc, tree)
	if img_g != null:
		_shot("saturation0", img_g)
		var worst := 0.0
		for sy in range(0, OUT.y, 40):
			for sx in range(0, OUT.x, 40):
				var c := img_g.get_pixel(sx, sy)
				worst = maxf(worst, maxf(absf(c.r - c.g), absf(c.g - c.b)) * 255.0)
		_ok(worst <= 3.0, "saturation 0 leaves grey (largest channel gap %.1f of 255)" % worst)

	# ---- a fisheye, its black edge ------------------------------------------------
	var fish := _record(at, 1.0, 320.0 / deg_to_rad(60.0))
	fish["lens"]["fisheye"] = 1.0
	rc.set_record(fish)
	_ok(rc.uses_remap() and rc.refusal() == "", "a 120 degree equidistant lens takes the remap")
	var img_f := await _grab(rc, tree)
	if img_f != null:
		_shot("fisheye_120", img_f)
		_ok(_lum(img_f, 0.45, 0.45, 0.55, 0.55) > 2.0, "the fisheye's centre draws")
	var narrow := _record(at, 1.0, 120.0)   # r_d reaches pi/2 inside the frame: black corners
	narrow["lens"]["fisheye"] = 1.0
	rc.set_record(narrow)
	var img_c := await _grab(rc, tree)
	if img_c != null:
		_shot("fisheye_black_corner", img_c)
		_ok(_lum(img_c, 0.0, 0.0, 0.03, 0.04) < 1.0, "a corner past 90 degrees is black")

	# ---- active / paused -------------------------------------------------------------
	rc.set_active(false)
	_ok(int(rc.stats()["live"]) == 0, "set_active(false) stops both viewports")
	rc.set_active(true)
	_ok(int(rc.stats()["live"]) >= 1, "set_active(true) restarts them")

	# ---- too wide ---------------------------------------------------------------------
	var wide := _record(at, 1.0, 320.0 / deg_to_rad(90.0))
	wide["lens"]["fisheye"] = 1.0
	var rw := RealCamRenderer.new()
	main.add_child(rw)
	var wide_ok := rw.setup(root_vp, player_cam, wide, OUT, {})
	# Slice 7: the cube draws it (realcam_cube_check.gd measures the picture).
	_ok(wide_ok and rw.refusal() == "" and rw.uses_cube() and rw.texture() != null, "a 180 degree lens is drawn through the cube, with a texture")
	var rwm := RealCamRenderer.new()
	main.add_child(rwm)
	var mask_ok := rwm.setup(root_vp, player_cam, wide, OUT, {"mode": RealCamRenderer.MODE_MASK})
	_ok(not mask_ok and rwm.refusal() == "needs_cube" and rwm.texture() == null, "mask mode still refuses a 180 degree lens (needs_cube), with no texture")
	rwm.queue_free()
	rw.queue_free()
	rc.queue_free()
	await _settle(tree, 3)

	# ---- the preview -----------------------------------------------------------------
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	_ok(loader != null and loader.has_method("real_cameras_doc"), "the loader has the world's real cameras")
	if loader != null and loader.has_method("real_cameras_doc"):
		var doc: Dictionary = loader.call("real_cameras_doc")
		var prec := _record(at, 1.0, 320.0 / deg_to_rad(60.0))
		prec["lens"]["fisheye"] = 1.0
		RealCameraStore.upsert(doc, prec)
		var h0 := float(main.call("get_absolute_hours"))
		var opts := ClimelapseExportOptions.normalize({
			"real_camera_id": str(prec["id"]), "start_abs": h0, "end_abs": h0 + 2.0,
			"hours_per_second": 2.0, "fps": 30})
		var was_3d_off := root_vp.disable_3d
		var started := bool(loader.call("start_climelapse_preview", opts, NAN, true))
		_ok(started, "the preview starts through a real camera")
		await _settle(tree, 20)
		_ok(bool(loader.call("is_climelapse_previewing")), "the preview is running")
		_ok(root_vp.disable_3d, "the root viewport's own 3D is off while it shows")
		var view := tree.root.find_child("RealCamView", true, false) as TextureRect
		_ok(view != null and view.texture != null, "a full-window picture of the renderer is on a canvas layer")
		var pcam := root_vp.get_camera_3d()
		_ok(pcam != null and pcam.global_position.distance_to(at) < 0.05, "the camera claim stands at the record's pose")
		_shot("preview_window", root_vp.get_texture().get_image())
		loader.call("stop_climelapse_preview")
		await _settle(tree, 10)
		_ok(root_vp.disable_3d == was_3d_off, "end() gives the root viewport its 3D back")
		_ok(tree.root.find_child("RealCamView", true, false) == null, "the picture is gone")
		_ok(not bool(loader.call("is_climelapse_previewing")), "the preview has ended")
		RealCameraStore.remove(doc, str(prec["id"]))
		_ok(RealCameraStore.find(doc, str(prec["id"])).is_empty(), "the check's camera is out of the world's document again (never saved)")
	return {"ok": _fails.is_empty(), "fails": _fails}
