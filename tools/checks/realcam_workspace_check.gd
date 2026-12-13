extends RefCounted

## The real-camera overlay workspace on a REAL world with REAL input (F-052 slice 3, sandbox):
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/realcam_workspace_check.gd -Label realcam_ws -Timeout 900
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/realcam_workspace_check.gd -Label realcam_ws_720 -UserArgs @("--window-size=1280x720") -Timeout 900
## (w6ad922917357 is the Bombay Beach world; any world with a loaded terrain works.)
## Optional footage, never required:
##   -UserArgs @("--realcam-video=<a video file>")   or the REALCAM_TEST_VIDEO environment variable
## With no file the video step prints "video: not tested (no file given)"; with no camera
## on the machine the live step prints "live: not tested (no camera)".
##
## Opens the workspace through Main and checks, with the pointer and keyboard pushed through
## the viewport like a player's:
##   - the claims (clock, camera, HUD, the 3D toggle, the proxy camera current) and a clean Esc
##     restore of every one of them (the clock hour, the 3D flag, the camera)
##   - a synthetic EXIF JPEG written to the sandbox user:// and loaded: its size, its clock
##     (the sim clock lands on the frame's own time), its focal length guess
##   - the five blend modes by clicking their chips, the opacity slider, the swipe line dragged
##   - an aim DRAG keeps the world direction under the pointer, one undo step, and Ctrl+Z
##     puts the pose back; a Shift-drag rolls the picture the way the pointer sweeps; the wheel
##     zooms the lens about the pointer; Ctrl+wheel zooms the view, not the lens
##   - the match-exposure box, a REAL click, fills the per-frame table
##   - Pick position in world: a REAL click on the button, then on the frozen view; Esc leaves
##     it without closing the workspace
##   - the heightfield march against a made-up surface (RealCamWorldPick, no engine needed)
##   - UiAudit at the size the window has, and the camera autosaved on close and read back
## Shots under screenshots\<label>\.

const PHOTO := "user://realcam_check_photo.jpg"
const PHOTO_W := 192
const PHOTO_H := 108

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("realcam_ws %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _shot(v: Viewport, path: String) -> void:
	var tex := v.get_texture()
	var img := tex.get_image() if tex != null else null
	if img != null:
		img.save_png(path)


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
	await _settle(tree, 6)


## A point of the picture (image pixels) as a screen position.
func _gpos(view: Control, img_pt: Vector2) -> Vector2:
	return view.get_global_transform() * (view.call("image_to_view", img_pt) as Vector2)


## The picture point under a screen position.
func _img_at(view: Control, g: Vector2) -> Vector2:
	return view.call("view_to_image", view.get_global_transform().affine_inverse() * g) as Vector2


func _dir_under(rec: Dictionary, px: Vector2) -> PackedFloat64Array:
	var lens := RealCameraRecord.lens_of(rec)
	var pose: Dictionary = rec["pose"]
	var c := lens.unproject(px.x, px.y)
	return RealCamPose.cam_to_world(Transform3D(RealCamPose.basis_of(float(pose["heading_deg"]),
		float(pose["pitch_deg"]), float(pose["roll_deg"])), Vector3.ZERO), [c[0], c[1], c[2]])


func _gap(a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	return maxf(absf(a[0] - b[0]), maxf(absf(a[1] - b[1]), absf(a[2] - b[2])))


func _angle_gap(a: float, b: float) -> float:
	return absf(wrapf(a - b, -180.0, 180.0))


# -- A JPEG with EXIF, little-endian, made in memory ---------------------------------------------------

func _put16(a: PackedByteArray, v: int) -> void:
	a.append(v & 0xFF)
	a.append((v >> 8) & 0xFF)


func _put32(a: PackedByteArray, v: int) -> void:
	for i in 4:
		a.append((v >> (8 * i)) & 0xFF)


func _v16(v: int) -> PackedByteArray:
	var a := PackedByteArray()
	_put16(a, v)
	return a


func _v32(v: int) -> PackedByteArray:
	var a := PackedByteArray()
	_put32(a, v)
	return a


func _ascii(s: String) -> PackedByteArray:
	var a := s.to_ascii_buffer()
	a.append(0)
	return a


## entries: [tag, type, bytes]; values over 4 bytes go after the IFD (which starts at TIFF offset `base`).
func _ifd(entries: Array, base: int) -> PackedByteArray:
	var units := {1: 1, 2: 1, 3: 2, 4: 4, 5: 8}
	var head := PackedByteArray()
	_put16(head, entries.size())
	var data := PackedByteArray()
	var data_start := base + 2 + entries.size() * 12 + 4
	for e in entries:
		var val: PackedByteArray = e[2]
		_put16(head, int(e[0]))
		_put16(head, int(e[1]))
		_put32(head, val.size() / int(units[int(e[1])]))
		if val.size() <= 4:
			head.append_array(val)
			for _i in 4 - val.size():
				head.append(0)
		else:
			_put32(head, data_start + data.size())
			data.append_array(val)
	_put32(head, 0)
	head.append_array(data)
	return head


## A small sky-and-ground picture with an EXIF block: taken 2026-03-22 13:29:37 at -07:00
## (= 20:29:37 UTC), 24 mm (35 mm equivalent). Made up; no real place or camera.
func _make_exif_jpeg() -> PackedByteArray:
	var img := Image.create(PHOTO_W, PHOTO_H, false, Image.FORMAT_RGB8)
	img.fill(Color(0.45, 0.62, 0.85))
	img.fill_rect(Rect2i(0, 60, PHOTO_W, PHOTO_H - 60), Color(0.45, 0.38, 0.28))
	var jpg := img.save_jpg_to_buffer(0.9)
	var e0 := [[0x010F, 2, _ascii("TestCam")], [0x8769, 4, _v32(0)]]
	var len0 := _ifd(e0, 8).size()
	e0[1][2] = _v32(8 + len0)
	var ifd0 := _ifd(e0, 8)
	var ex := [
		[0x9003, 2, _ascii("2026:03:22 13:29:37")],
		[0x9011, 2, _ascii("-07:00")],
		[0xA405, 3, _v16(24)],
	]
	var exif_ifd := _ifd(ex, 8 + len0)
	var tiff := PackedByteArray([0x49, 0x49])
	_put16(tiff, 42)
	_put32(tiff, 8)
	tiff.append_array(ifd0)
	tiff.append_array(exif_ifd)
	var app1 := PackedByteArray([0xFF, 0xE1])
	var seg := 2 + 6 + tiff.size()
	app1.append((seg >> 8) & 0xFF)
	app1.append(seg & 0xFF)
	app1.append_array(PackedByteArray([0x45, 0x78, 0x69, 0x66, 0, 0]))
	app1.append_array(tiff)
	var out := jpg.slice(0, 2)
	out.append_array(app1)
	out.append_array(jpg.slice(2))
	return out


func _video_arg() -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--realcam-video="):
			return a.substr("--realcam-video=".length())
	return OS.get_environment("REALCAM_TEST_VIDEO")


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var dir := "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(dir)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)

	# ---- Before: what Esc must give back.
	var abs0 := float(main.call("get_absolute_hours"))
	var cam0 := vp.get_camera_3d()
	var disable0 := vp.disable_3d
	_ok(main.has_method("open_realcam"), "Main hosts the real camera workspace")

	# ---- Open: the claims.
	var ws: Control = main.call("open_realcam", {})
	await _settle(tree, 30)
	_ok(ws != null and bool(ws.call("is_open")), "the workspace opened")
	if ws == null:
		return {"ok": false, "fails": _fails}
	var cl: Dictionary = ws.call("claims")
	_ok(bool(cl["clock"]) and bool(cl["camera"]) and bool(cl["hud"]) and bool(cl["disable_3d"]) and bool(cl["renderer"]),
		"it holds the clock, camera and HUD claims, switched the 3D off and built its renderer (%s)" % str(cl))
	_ok(vp.get_camera_3d() == ws.call("proxy_camera") and vp.disable_3d, "the proxy camera is current and the root's 3D is off")
	var shell: DesignerShell = ws.call("shell")
	_ok(shell != null and shell.is_open(), "its shell is open (the cursor modal)")
	var view: Control = ws.call("view")
	var id := str((ws.call("record") as Dictionary).get("id", ""))
	_ok(view != null and RealCameraRecord.is_valid_id(id), "the overlay view exists and the camera has an id")

	# ---- The photo (a synthetic EXIF JPEG in the sandbox).
	var fw := FileAccess.open(PHOTO, FileAccess.WRITE)
	_ok(fw != null, "the sandbox photo can be written")
	if fw != null:
		fw.store_buffer(_make_exif_jpeg())
		fw.close()
	ws.call("set_source_kind", "photo")
	ws.call("set_source_path", PHOTO)
	await _settle(tree, 20)
	var rec: Dictionary = ws.call("record")
	var want_t := RealCamTime.parse_iso_utc("2026-03-22T20:29:37Z")
	_ok(int(rec["image"]["w"]) == PHOTO_W and int(rec["image"]["h"]) == PHOTO_H, "the record takes the photo's size (%dx%d)" % [int(rec["image"]["w"]), int(rec["image"]["h"])])
	_ok(absf(float(rec["time"]["start_utc_unix"]) - want_t) < 1.0e-6, "the EXIF time (13:29:37 at -07:00) is stored as 20:29:37 UTC")
	var want_f := JpegExif.f_px_guess(24.0, float(PHOTO_W), float(PHOTO_H))
	_ok(want_f > 0.0 and absf(float(rec["lens"]["f_px"]) - want_f) < 0.5, "the 24 mm (35 mm equivalent) lens guess is used (%.1f px)" % float(rec["lens"]["f_px"]))
	_ok(bool(view.call("has_real")), "the overlay has the real picture")
	var clock_obj: Variant = ws.get("_clock_obj")
	var want_abs := RealCamTime.site_abs(clock_obj, float(ws.call("current_unix")))
	_ok(not is_nan(want_abs) and absf(float(main.call("get_absolute_hours")) - want_abs) < 1.0e-6, "the sim clock sits on the frame's own time (%.4f h)" % want_abs)
	var readout := ws.call("control", "time_readout") as Label
	_ok(readout != null and readout.text.contains("20:29"), "the time readout shows the UTC time")
	_shot(vp, "%s/01_photo.png" % dir)

	# ---- Blend modes by REAL clicks.
	var modes: Array = RealCamOverlayView.MODES
	for i in modes.size():
		var chip := ws.call("control", "mode_" + str(modes[i])) as Button
		if chip == null:
			_ok(false, "there is a chip for %s" % str(modes[i]))
			continue
		await _click(tree, vp, chip)
		_ok(int((view.call("shader_state") as Dictionary)["mode"]) == i, "a click on %s sets mode %d" % [str(modes[i]), i])
		_shot(vp, "%s/02_mode_%s.png" % [dir, str(modes[i])])
	await _click(tree, vp, ws.call("control", "mode_opacity"))
	var sl := ws.call("control", "opacity") as HSlider
	_reveal(sl)
	await _settle(tree, 4)
	await HarnessInput.click(vp, sl.get_global_transform() * Vector2(sl.size.x * 0.8, sl.size.y * 0.5))
	await _settle(tree, 4)
	var op := float((view.call("shader_state") as Dictionary)["opacity"])
	_ok(op > 0.65 and op < 0.95, "a click at 80 %% of the opacity slider sets about 0.8 (%.2f)" % op)
	view.call("hold_flicker", 0.25)
	_ok(absf(float((view.call("shader_state") as Dictionary)["flicker_phase"]) - 0.25) < 1.0e-6, "the flicker can be held on one picture")
	view.call("hold_flicker", -1.0)
	await _click(tree, vp, ws.call("control", "mode_swipe"))
	var rect: Rect2 = view.call("image_rect")
	var sx0 := float((view.call("shader_state") as Dictionary)["swipe_x"])
	var line_g := view.get_global_transform() * Vector2(rect.position.x + sx0 * rect.size.x, rect.position.y + rect.size.y * 0.5)
	var to_g := view.get_global_transform() * Vector2(rect.position.x + 0.25 * rect.size.x, rect.position.y + rect.size.y * 0.5)
	await HarnessInput.drag(vp, line_g, to_g, 8)
	var sx1 := float((view.call("shader_state") as Dictionary)["swipe_x"])
	_ok(absf(sx1 - 0.25) < 0.05, "dragging the swipe line moves it to a quarter of the way (%.2f)" % sx1)
	await _click(tree, vp, ws.call("control", "mode_opacity"))

	# ---- The pointer: aim, roll, wheel, Ctrl+wheel, undo.
	view.call("fit_view")
	await _settle(tree, 4)
	var w := float(PHOTO_W)
	var h := float(PHOTO_H)
	var rec_a: Dictionary = (ws.call("record") as Dictionary).duplicate(true)
	var pa := Vector2(w * 0.36, h * 0.55)
	var pb := Vector2(w * 0.58, h * 0.40)
	var ga := _gpos(view, pa)
	var gb := _gpos(view, pb)
	var a_img := _img_at(view, ga)
	var b_img := _img_at(view, gb)
	await HarnessInput.mouse_move(vp, ga)
	await HarnessInput.mouse_press(vp, ga, true)
	await HarnessInput.mouse_move(vp, ga.lerp(gb, 0.5), false, false, true)
	_ok(absf(float(ws.call("density")) - 0.5) < 1.0e-6, "while dragging the render runs at half density")
	await HarnessInput.mouse_move(vp, gb, false, false, true)
	await HarnessInput.mouse_press(vp, gb, false)
	var rec_b: Dictionary = (ws.call("record") as Dictionary).duplicate(true)
	_ok(_gap(_dir_under(rec_a, a_img), _dir_under(rec_b, b_img)) < 1.0e-4,
		"an aim drag keeps the world direction under the pointer (gap %.7f)" % _gap(_dir_under(rec_a, a_img), _dir_under(rec_b, b_img)))
	_ok(float(rec_b["pose"]["heading_deg"]) != float(rec_a["pose"]["heading_deg"]) and wrapf(float(rec_b["pose"]["heading_deg"]) - float(rec_a["pose"]["heading_deg"]), -180.0, 180.0) < 0.0,
		"dragging right turns the camera left (heading went down)")
	await _settle(tree, 40)
	_ok(float(ws.call("density")) > 0.99, "the full density comes back after the drag (%.2f)" % float(ws.call("density")))
	_ok(bool(ws.call("can_undo")), "the drag is an undo step")
	await HarnessInput.key(vp, KEY_Z, true)
	await _settle(tree, 4)
	var rec_u: Dictionary = ws.call("record")
	_ok(_angle_gap(float(rec_u["pose"]["heading_deg"]), float(rec_a["pose"]["heading_deg"])) < 1.0e-6 and absf(float(rec_u["pose"]["pitch_deg"]) - float(rec_a["pose"]["pitch_deg"])) < 1.0e-6,
		"Ctrl+Z puts the pose back")
	await HarnessInput.key(vp, KEY_Y, true)
	await _settle(tree, 4)
	_ok(_angle_gap(float((ws.call("record") as Dictionary)["pose"]["heading_deg"]), float(rec_b["pose"]["heading_deg"])) < 1.0e-6, "Ctrl+Y does it again")
	_shot(vp, "%s/03_aimed.png" % dir)

	# Shift-drag: a clockwise sweep round the principal point rolls the picture clockwise (roll down).
	var rec_r0: Dictionary = (ws.call("record") as Dictionary).duplicate(true)
	var c_img := Vector2(float(rec_r0["lens"]["cx"]), float(rec_r0["lens"]["cy"]))
	await HarnessInput.drag(vp, _gpos(view, c_img + Vector2(30, 0)), _gpos(view, c_img + Vector2(0, 30)), 10, false, true)
	var roll_d := wrapf(float((ws.call("record") as Dictionary)["pose"]["roll_deg"]) - float(rec_r0["pose"]["roll_deg"]), -180.0, 180.0)
	_ok(absf(roll_d + 90.0) < 1.0, "a Shift-drag a quarter turn clockwise rolls -90 degrees (%.2f)" % roll_d)
	await HarnessInput.key(vp, KEY_Z, true)
	await _settle(tree, 4)

	# Wheel: the lens zooms about the pointer.
	var rec_w0: Dictionary = (ws.call("record") as Dictionary).duplicate(true)
	var pw := Vector2(w * 0.7, h * 0.35)
	var gw := _gpos(view, pw)
	var w_img := _img_at(view, gw)
	await HarnessInput.mouse_move(vp, gw)
	for _i in 5:
		await HarnessInput.mouse_press(vp, gw, true, false, false, false, MOUSE_BUTTON_WHEEL_UP)
	await _settle(tree, 6)
	var rec_w1: Dictionary = (ws.call("record") as Dictionary).duplicate(true)
	var f_ratio := float(rec_w1["lens"]["f_px"]) / float(rec_w0["lens"]["f_px"])
	_ok(absf(f_ratio - pow(1.03, 5.0)) < 0.01, "five wheel notches multiply the focal length by 1.03^5 (%.4f)" % f_ratio)
	_ok(_gap(_dir_under(rec_w0, w_img), _dir_under(rec_w1, w_img)) < 1.0e-4, "the pixel under the cursor keeps its world direction through the zoom")
	var undone := 0
	for i in 8:
		if absf(float((ws.call("record") as Dictionary)["lens"]["f_px"]) - float(rec_w0["lens"]["f_px"])) < 1.0e-9:
			break
		await HarnessInput.key(vp, KEY_Z, true)
		await _settle(tree, 3)
		undone += 1
	_ok(undone >= 1 and undone <= 5 and absf(float((ws.call("record") as Dictionary)["lens"]["f_px"]) - float(rec_w0["lens"]["f_px"])) < 1.0e-9,
		"Ctrl+Z brings the focal length back (%d step(s))" % undone)

	# Ctrl+wheel zooms the VIEW only.
	var f_before := float((ws.call("record") as Dictionary)["lens"]["f_px"])
	var z0 := float(view.call("zoom"))
	await HarnessInput.mouse_press(vp, gw, true, false, true, false, MOUSE_BUTTON_WHEEL_UP)
	await _settle(tree, 3)
	_ok(float(view.call("zoom")) > z0 * 1.1 and absf(float((ws.call("record") as Dictionary)["lens"]["f_px"]) - f_before) < 1.0e-9 and not bool(view.call("is_fitting")),
		"Ctrl+wheel zooms the picture on screen and leaves the lens alone")
	await _click(tree, vp, ws.call("control", "view_fit"))
	_ok(bool(view.call("is_fitting")), "Fit brings the whole picture back")

	# A typed field reaches the renderer's pose.
	var hd := ws.call("control", "heading") as SpinBox
	_reveal(hd)
	hd.value = 123.0
	await _settle(tree, 4)
	_ok(absf(float((ws.call("record") as Dictionary)["pose"]["heading_deg"]) - 123.0) < 1.0e-6, "the Heading field edits the record")

	# ---- Match exposure: a REAL click on the box fills the per-frame table.
	await _click(tree, vp, ws.call("control", "match_exposure"))
	_ok(RealCamExposure.enabled(ws.call("record")), "the match-exposure box turns the match on")
	await _settle(tree, 40)
	var tab: Dictionary = (ws.call("record") as Dictionary)["color"]["ev_by_frame"]
	_ok(tab.has("0") and is_finite(float(tab["0"])), "frame 0's EV was measured (%s)" % str(tab))
	_ok(is_finite(float(ws.call("frame_ev"))), "the workspace reads the frame's EV back")

	# ---- The heightfield march on a made-up surface (no engine).
	var flat := func(_x: float, _z: float) -> float: return 0.0
	var hit: Dictionary = RealCamWorldPick.march_heightfield(Vector3(0, 10, 0), Vector3(0, -1, 1).normalized(), 5000.0, flat)
	var hp: float = float(hit.get("t", 0.0)) / sqrt(2.0)
	_ok(bool(hit.get("ok", false)) and absf(hp - 10.0) < 0.01, "a ray down at 45 degrees from 10 m meets flat ground 10 m out (%.3f)" % hp)
	var ramp := func(_x: float, z: float) -> float: return 0.1 * z
	var hit2: Dictionary = RealCamWorldPick.march_heightfield(Vector3(0, 10, 0), Vector3(0, 0, 1), 5000.0, ramp)
	_ok(bool(hit2.get("ok", false)) and absf(float(hit2["t"]) - 100.0) < 0.05, "a level ray meets a 10 %% slope 100 m out (%.3f)" % float(hit2.get("t", -1.0)))
	var sky := RealCamWorldPick.march_heightfield(Vector3(0, 10, 0), Vector3(0, 1, 0), 5000.0, flat)
	_ok(not bool(sky.get("ok", true)), "a ray at the sky hits nothing")

	# ---- Pick position in world: REAL clicks, Esc leaves the pick only.
	var pick_btn := ws.call("control", "pick_position") as Button
	await _click(tree, vp, pick_btn)
	_ok(bool(ws.call("is_picking")), "a click on Pick position in world starts the pick")
	var pv := ws.find_child("pick_view", true, false) as Control
	await _settle(tree, 10)
	if pv != null and pv.is_visible_in_tree():
		_shot(vp, "%s/04_pick.png" % dir)
		var pos_before: Array = ((ws.call("record") as Dictionary)["pose"]["site"] as Array).duplicate()
		await HarnessInput.click(vp, pv.get_global_transform() * Vector2(pv.size.x * 0.5, pv.size.y * 0.85))
		await _settle(tree, 10)
		var pos_after: Array = (ws.call("record") as Dictionary)["pose"]["site"]
		var moved := false
		for k in 3:
			moved = moved or absf(float(pos_after[k]) - float(pos_before[k])) > 1.0e-6
		_ok(moved and not bool(ws.call("is_picking")), "a click on the ground moves the camera there and ends the pick")
		await HarnessInput.key(vp, KEY_Z, true)
		await _settle(tree, 4)
	else:
		_ok(false, "the pick view is on screen")
	if bool(ws.call("is_picking")):
		await HarnessInput.key(vp, KEY_ESCAPE)
		await _settle(tree, 6)
	_ok(bool(ws.call("is_open")), "Esc during a pick leaves the pick, not the workspace")
	await _click(tree, vp, pick_btn)
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _settle(tree, 6)
	_ok(bool(ws.call("is_open")) and not bool(ws.call("is_picking")), "Esc inside a fresh pick also only leaves the pick")

	# ---- Footage and the live camera (optional).
	var vid := _video_arg()
	if vid.is_empty():
		print("realcam_ws: video: not tested (no file given)")
	elif not FileAccess.file_exists(vid):
		print("realcam_ws: video: not tested (the given file is not there)")
	else:
		ws.call("set_source_kind", "video")
		ws.call("set_source_path", vid)
		var waited := 0
		while int((ws.call("record") as Dictionary)["time"]["frame_count"]) <= 1 and waited < 1200:
			await _settle(tree, 1)
			waited += 1
		var vrec: Dictionary = ws.call("record")
		print("realcam_ws: video: %s read as %dx%d, %d frames at %.2f fps" % [vid.get_file(), int(vrec["image"]["w"]),
			int(vrec["image"]["h"]), int(vrec["time"]["frame_count"]), float(vrec["time"]["fps"])])
		_ok(int(vrec["time"]["frame_count"]) > 1, "the video was probed")
		if int(vrec["time"]["frame_count"]) > 10:
			ws.call("set_frame", 10)
			var got := false
			for _i in 600:
				await _settle(tree, 1)
				if bool(view.call("has_real")) and int(ws.call("frame")) == 10:
					got = true
					break
			_ok(got, "frame 10 shows")
		ws.call("set_source_kind", "photo")
		await _settle(tree, 10)
	if CameraServer.feeds().is_empty():
		print("realcam_ws: live: not tested (no camera)")
	else:
		ws.call("set_source_kind", "live")
		await _settle(tree, 120)
		_ok(bool((ws.call("claims") as Dictionary)["live"]), "the live feed was started")
		ws.call("set_source_kind", "photo")
		await _settle(tree, 10)
		_ok(not bool((ws.call("claims") as Dictionary)["live"]), "and stopped again")

	# ---- UI audit at the size the window has.
	await _click(tree, vp, ws.call("control", "mode_opacity"))
	var audit := UiAudit.run(vp)
	print("realcam_ws: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the workspace has no UI audit errors")
	_shot(vp, "%s/05_final.png" % dir)

	# ---- Esc: autosave, then every claim given back.
	var rec_end: Dictionary = (ws.call("record") as Dictionary).duplicate(true)
	vp.gui_release_focus()
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _settle(tree, 10)
	_ok(not bool(ws.call("is_open")), "Esc closed the workspace")
	_ok(vp.get_camera_3d() == cam0 and vp.disable_3d == disable0, "the player's camera is current again and the 3D flag is back")
	_ok(absf(float(main.call("get_absolute_hours")) - abs0) < 1.0e-6, "the clock hour is where it was (%.4f vs %.4f)" % [float(main.call("get_absolute_hours")), abs0])
	var cl2: Dictionary = ws.call("claims")
	_ok(not bool(cl2["clock"]) and not bool(cl2["camera"]) and not bool(cl2["hud"]) and not bool(cl2["disable_3d"]) and not bool(cl2["renderer"]),
		"every claim was released and the renderer freed (%s)" % str(cl2))
	# The clock must run again: the exclusive claim is gone, so a new one is accepted and popped.
	_ok(bool(main.call("push_clock_claim", "realcam_check_probe", {"time_scale": 0.0}, true)), "the exclusive clock claim is free again")
	main.call("pop_clock_claim", "realcam_check_probe")

	# ---- The camera was autosaved: open it again.
	var ws2: Control = main.call("open_realcam", {"camera_id": id})
	await _settle(tree, 30)
	_ok(ws2 != null and bool(ws2.call("is_open")), "the workspace opens again on the same camera")
	if ws2 != null and bool(ws2.call("is_open")):
		var rec2: Dictionary = ws2.call("record")
		_ok(str(rec2["id"]) == id and _angle_gap(float(rec2["pose"]["heading_deg"]), float(rec_end["pose"]["heading_deg"])) < 1.0e-6
			and absf(float(rec2["lens"]["f_px"]) - float(rec_end["lens"]["f_px"])) < 1.0e-6 and bool(rec2["color"]["match_exposure"]),
			"Close autosaved: the pose, the lens and the exposure box read back")
		var close_btn := ws2.find_child("close", true, false) as Button
		if close_btn != null:
			await _click(tree, vp, close_btn)
		else:
			await HarnessInput.key(vp, KEY_ESCAPE)
		await _settle(tree, 10)
		_ok(not bool(ws2.call("is_open")), "the Close button closes it")
		_ok(vp.get_camera_3d() == cam0 and vp.disable_3d == disable0, "and gives the camera back")

	# ---- Housekeeping.
	if FileAccess.file_exists(PHOTO):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PHOTO))
	if toasts != null:
		toasts.set("visible", true)
	print("realcam_ws: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
