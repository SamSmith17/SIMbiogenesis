extends RefCounted

## F-052 slice 7, the cube render, on a real world (sandbox; WRITTEN, NOT YET RUN: this
## slice was built without a windowed Godot). Bombay Beach is the intended world (open
## ground and a big sky), like the other real-camera checks:
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/realcam_cube_check.gd -Label realcam_cube -Timeout 900
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/realcam_cube_check.gd -Label realcam_cube_720 -UserArgs @("--window-size=1280x720") -Timeout 900
## Shots go under screenshots\realcam_cube\ (the harness shots dir).
##
## What it asserts, through REAL RealCamRenderers on the live Main viewport:
##  - a 120 degree equidistant lens rendered BOTH ways (one overscan, then the cube forced
##    with opts.force_cube) differs by a mean of < 3/255 outside the overlap bands; the
##    overlap bands (any pixel whose cube weights are not a single 1) are measured on their
##    own and logged for seam visibility (gated only at 10/255, a wreck);
##  - the cube's structure: five faces in the lens viewport (six drawn viewports), every
##    face camera sharing ONE CameraAttributes with auto exposure off, the same attributes
##    object on every face, the faces 100 degrees wide;
##  - a 190 degree lens (needs_cube, once refused) now draws: no pixel the lens sees and the
##    faces cover is pure black (< 1 %); a 270 degree lens adds the back face (six) and
##    still has no black where the lens sees;
##  - seams on a sky view (the camera pitched up): the pixel-to-pixel gradient of the cube
##    picture differs from the single overscan's at the same pixels by < 4/255 near every
##    seam (the natural gradient of the sky cancels, a seam does not);
##  - the 150 degree lens at 1920 x 1080 takes the cube by the density trigger; a density that
##    leaves the cap's reach goes back to one overscan and a lens viewport that still draws
##    (set_density rebuilds across the trigger), and back;
##  - mask mode, which has one rectilinear viewport, still refuses a lens that needs the cube;
##  - the export frame time is LOGGED for the single and the cube path (not gated).
## It changes nothing that persists, reads no footage and saves nothing.

const OUT := Vector2i(640, 360)
const OUT_EXPORT := Vector2i(1920, 1080)
const SETTLE := 10
const TIMING_FRAMES := 12
## The gates.
const MEAN_DIFF_MAX := 3.0
const BAND_DIFF_WRECK := 10.0
const SEAM_JUMP_MAX := 4.0
const BLACK_FRACTION_MAX := 0.01

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	# Only a failing check prints a harness failure token.
	print("realcam-cube %s: %s" % ["ok" if cond else "FAIL", what])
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


## A record at `at` with an equidistant lens of `hfov_deg` across `size`, pitched.
func _record(at: Vector3, size: Vector2i, hfov_deg: float, pitch_deg: float = 0.0) -> Dictionary:
	var rec := RealCameraRecord.defaults()
	rec["id"] = RealCameraRecord.new_id()
	rec["name"] = "Cube check"
	rec["pose"]["site"] = [at.x, at.y, at.z]
	rec["pose"]["pitch_deg"] = pitch_deg
	rec["image"] = {"w": size.x, "h": size.y}
	rec["lens"]["f_px"] = (float(size.x) * 0.5) / deg_to_rad(hfov_deg * 0.5)
	rec["lens"]["cx"] = float(size.x - 1) * 0.5
	rec["lens"]["cy"] = float(size.y - 1) * 0.5
	rec["lens"]["fisheye"] = 1.0
	return rec


## Options that make single and cube draw with the SAME exposure: the player's
## Environment and cull mask, and a fixed-exposure CameraAttributes (auto exposure
## off), so neither path meters.
func _opts(player_cam: Camera3D, attrs: CameraAttributes, extra: Dictionary = {}) -> Dictionary:
	var o := {"mode": RealCamRenderer.MODE_INTERACTIVE, "environment": player_cam.environment,
		"attributes": attrs, "cull_mask": player_cam.cull_mask}
	o.merge(extra, true)
	return o


func _grab(rc: RealCamRenderer, tree: SceneTree) -> Image:
	await _settle(tree, SETTLE)
	var tex := rc.texture()
	return tex.get_image() if tex != null else null


func _luma255(c: Color) -> float:
	return (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) * 255.0


## The cube weights of the output pixel (x, y) of `lens`: [seen, max_weight, covered].
func _pixel_weights(lens: CameraLens, x: int, y: int, back: bool) -> Array:
	var r := lens.unproject(float(x), float(y))
	if r[3] < 0.5:
		return [false, 1.0, false]
	# The Godot camera frame (forward -Z) to the cube's view frame (forward +Z).
	var d := PackedFloat64Array([r[0], r[1], -r[2]])
	var w := RealCamCube.weights(d, back)
	var mx := 0.0
	for v in w:
		mx = maxf(mx, v)
	return [true, mx, RealCamCube.covered(d, back)]


func _is_black(c: Color) -> bool:
	return maxf(c.r, maxf(c.g, c.b)) * 255.0 < 0.5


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
	var fixed := CameraAttributesPractical.new()
	fixed.auto_exposure_enabled = false

	# ---- a 120 degree lens, both ways ----------------------------------------------------
	var rec120 := _record(at, OUT, 120.0)
	var single := RealCamRenderer.new()
	single.name = "RealCamCubeCheckSingle"
	main.add_child(single)
	_ok(single.setup(root_vp, null, rec120, OUT, _opts(player_cam, fixed)), "the 120 degree lens sets up (one overscan)")
	_ok(not single.uses_cube() and single.refusal() == "", "a 120 degree equidistant lens does not take the cube by itself")
	var cube := RealCamRenderer.new()
	cube.name = "RealCamCubeCheckCube"
	main.add_child(cube)
	_ok(cube.setup(root_vp, null, rec120, OUT, _opts(player_cam, fixed, {"force_cube": true})), "the same lens sets up through the cube (force_cube)")
	_ok(cube.uses_cube() and cube.uses_remap(), "force_cube draws through the cube shader")
	var st := cube.stats()
	_ok(int(st["faces"]) == 5 and int(st["live"]) == 6, "five faces, so six viewports draw (the lens and the faces): %s" % str(st))
	var cams := cube.face_cameras()
	var shared := cube.cube_attributes()
	var same_attrs := shared != null and cams.size() == 5 and not shared.auto_exposure_enabled
	for c in cams:
		same_attrs = same_attrs and (c as Camera3D).attributes == shared
	_ok(same_attrs, "every face camera shares ONE CameraAttributes with auto exposure off")
	var fov_ok := cams.size() == 5
	for c in cams:
		fov_ok = fov_ok and absf((c as Camera3D).fov - 100.0) < 1.0e-6
	_ok(fov_ok, "each face camera is 90 + 2 x 5 = 100 degrees wide")
	var img_s := await _grab(single, tree)
	var img_c := await _grab(cube, tree)
	_ok(img_s != null and img_c != null and img_s.get_size() == OUT and img_c.get_size() == OUT, "both pictures are the output size")
	if img_s != null and img_c != null:
		_shot("lens120_single", img_s)
		_shot("lens120_cube", img_c)
		var lens := cube.lens()
		var plan := cube.plan()
		var back := bool(plan["back_face"])
		var sum_in := 0.0
		var n_in := 0
		var sum_band := 0.0
		var n_band := 0
		for y in OUT.y:
			for x in OUT.x:
				var pw := _pixel_weights(lens, x, y, back)
				if not bool(pw[0]):
					continue
				var a := img_s.get_pixel(x, y)
				var b := img_c.get_pixel(x, y)
				var dv := (absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)) / 3.0 * 255.0
				if float(pw[1]) < 1.0 - 1.0e-6:
					sum_band += dv
					n_band += 1
				else:
					sum_in += dv
					n_in += 1
		var mean_in := sum_in / float(maxi(n_in, 1))
		var mean_band := sum_band / float(maxi(n_band, 1))
		print("realcam-cube measure: 120 degree lens, single vs cube: mean diff outside the bands %.3f/255 over %d px, inside the overlap bands %.3f/255 over %d px" % [mean_in, n_in, mean_band, n_band])
		_ok(n_in > 1000, "the outside-the-band sample is big enough (%d px)" % n_in)
		_ok(mean_in < MEAN_DIFF_MAX, "the cube matches the single overscan outside the overlap bands (mean %.3f of 255, gate %.1f)" % [mean_in, MEAN_DIFF_MAX])
		_ok(n_band == 0 or mean_band < BAND_DIFF_WRECK, "the overlap bands are not wrecked (mean %.3f of 255 over %d px; logged for seam visibility)" % [mean_band, n_band])

	# ---- seams on a sky view ---------------------------------------------------------------
	var sky_rec := _record(at, OUT, 120.0, 70.0)
	single.set_record(sky_rec)
	cube.set_record(sky_rec)
	single.set_pose(RealCamRenderer.xform_of(sky_rec))
	cube.set_pose(RealCamRenderer.xform_of(sky_rec))
	var sky_s := await _grab(single, tree)
	var sky_c := await _grab(cube, tree)
	if sky_s != null and sky_c != null:
		_shot("sky_single", sky_s)
		_shot("sky_cube", sky_c)
		var lens := cube.lens()
		var worst := 0.0
		var seam_px := 0
		for y in range(0, OUT.y, 4):
			for x in range(1, OUT.x - 1):
				# a seam pixel: its neighbourhood (x - 2 .. x + 2) has a weight that is not a lone 1
				var near_seam := false
				for dx in range(-2, 3):
					var pw := _pixel_weights(lens, clampi(x + dx, 0, OUT.x - 1), y, false)
					if bool(pw[0]) and float(pw[1]) < 1.0 - 1.0e-6:
						near_seam = true
						break
				if not near_seam:
					continue
				seam_px += 1
				var gs := absf(_luma255(sky_s.get_pixel(x + 1, y)) - _luma255(sky_s.get_pixel(x, y)))
				var gc := absf(_luma255(sky_c.get_pixel(x + 1, y)) - _luma255(sky_c.get_pixel(x, y)))
				worst = maxf(worst, absf(gc - gs))
		print("realcam-cube measure: sky seams: %d pixels near a seam, largest gradient jump against the single overscan %.3f/255" % [seam_px, worst])
		_ok(seam_px > 100, "the sky view crosses seams (%d px)" % seam_px)
		_ok(worst < SEAM_JUMP_MAX, "no gradient jump at a seam on the sky (%.3f of 255, gate %.1f)" % [worst, SEAM_JUMP_MAX])
	single.queue_free()
	cube.queue_free()
	await _settle(tree, 3)

	# ---- a 190 degree lens, once refused --------------------------------------------------
	var rec190 := _record(at, OUT, 190.0)
	var r190 := RealCamRenderer.new()
	main.add_child(r190)
	var ok190 := r190.setup(root_vp, null, rec190, OUT, _opts(player_cam, fixed))
	_ok(ok190 and r190.uses_cube() and r190.refusal() == "" and bool(r190.plan()["needs_cube"]), "a 190 degree lens is drawn through the cube (it was refused as needs_cube)")
	_ok(int(r190.stats()["faces"]) == 5, "and takes five faces (its corners are inside 130 degrees)")
	var img190 := await _grab(r190, tree)
	_ok(img190 != null and img190.get_size() == OUT, "the 190 degree picture is the output size")
	if img190 != null:
		_shot("lens190_cube", img190)
		_black_check(r190, img190, "190 degree")
	r190.queue_free()

	# ---- a 270 degree lens: the back face --------------------------------------------------
	var rec270 := _record(at, OUT, 270.0)
	var r270 := RealCamRenderer.new()
	main.add_child(r270)
	var ok270 := r270.setup(root_vp, null, rec270, OUT, _opts(player_cam, fixed))
	_ok(ok270 and r270.uses_cube() and bool(r270.plan()["back_face"]) and int(r270.stats()["faces"]) == 6, "a 270 degree lens adds the back face (six faces)")
	var img270 := await _grab(r270, tree)
	if img270 != null:
		_shot("lens270_cube", img270)
		_black_check(r270, img270, "270 degree")
	r270.queue_free()
	await _settle(tree, 3)

	# ---- the density trigger, and set_density across it -------------------------------------
	var rec150 := _record(at, OUT_EXPORT, 150.0)
	var r150 := RealCamRenderer.new()
	main.add_child(r150)
	var ok150 := r150.setup(root_vp, null, rec150, OUT_EXPORT, _opts(player_cam, fixed, {"mode": RealCamRenderer.MODE_EXPORT}))
	var p150 := r150.plan()
	_ok(ok150 and not bool(p150["needs_cube"]) and bool(p150["use_cube"]) and str(p150["cube_reason"]) == "density" and r150.uses_cube(),
		"the 150 degree lens at 1920 x 1080 takes the cube by the density trigger (centre density %.3f)" % float(p150["centre_density"]))
	var frame_cube := await _frame_ms(tree)
	r150.set_density(0.25)
	await _settle(tree, 4)
	_ok(not r150.uses_cube() and r150.texture() != null and int(r150.stats()["live"]) == 2, "a density that the cap leaves alone goes back to one overscan, still drawing")
	var frame_single := await _frame_ms(tree)
	r150.set_density(1.0)
	await _settle(tree, 4)
	_ok(r150.uses_cube() and r150.texture() != null and int(r150.stats()["live"]) == 6, "and back to the cube at density 1")
	print("realcam-cube timing: export frame (1920 x 1080, 150 degree lens): single overscan at density 0.25 %.1f ms, cube at density 1 %.1f ms (logged, not gated)" % [frame_single, frame_cube])
	r150.set_active(false)
	_ok(int(r150.stats()["live"]) == 0, "set_active(false) stops the lens viewport and every face")
	r150.set_active(true)
	r150.queue_free()
	await _settle(tree, 3)

	# ---- mask mode still refuses ----------------------------------------------------------------
	var rm := RealCamRenderer.new()
	main.add_child(rm)
	var mask_ok := rm.setup(root_vp, null, _record(at, OUT, 190.0), OUT, {"mode": RealCamRenderer.MODE_MASK})
	_ok(not mask_ok and rm.refusal() == "needs_cube" and rm.texture() == null, "mask mode, which has one rectilinear viewport, still refuses a lens that needs the cube")
	rm.queue_free()
	await _settle(tree, 3)
	return {"ok": _fails.is_empty(), "fails": _fails}


## No pixel the lens sees and the faces cover is pure black (a seam hole, a face
## that did not draw). Pixels past max_theta are black by design and not counted.
func _black_check(rc: RealCamRenderer, img: Image, label: String) -> void:
	var lens := rc.lens()
	var back := bool(rc.plan()["back_face"])
	var seen := 0
	var black := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			var pw := _pixel_weights(lens, x, y, back)
			if not bool(pw[0]) or not bool(pw[2]):
				continue
			seen += 1
			if _is_black(img.get_pixel(x, y)):
				black += 1
	var frac := float(black) / float(maxi(seen, 1))
	print("realcam-cube measure: %s lens: %d of %d seen pixels are pure black (%.3f %%)" % [label, black, seen, frac * 100.0])
	_ok(seen > 1000, "the %s lens sees a real number of pixels (%d)" % [label, seen])
	_ok(frac < BLACK_FRACTION_MAX, "the %s lens has no black where max_theta allows (%.3f %% of %d seen pixels)" % [label, frac * 100.0, seen])


## Mean milliseconds per frame over a few frames (the harness window's own pace;
## logged only).
func _frame_ms(tree: SceneTree) -> float:
	await _settle(tree, 4)
	var t0 := Time.get_ticks_usec()
	for _i in TIMING_FRAMES:
		await RenderingServer.frame_post_draw
	return float(Time.get_ticks_usec() - t0) / 1000.0 / float(TIMING_FRAMES)
