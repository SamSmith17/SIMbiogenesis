extends RefCounted

## The SUN TRACK of the real camera match on a REAL world (F-052 slice 5, sandbox), a
## self-match that needs no footage:
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/realcam_sky_check.gd -Label realcam_sky -Timeout 900
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/realcam_sky_check.gd -Label realcam_sky_720 -UserArgs @("--window-size=1280x720") -Timeout 900
## (w6ad922917357 is the Bombay Beach world; any world with a loaded terrain and an open sky works.)
## WRITTEN WITHOUT A WINDOWED GODOT: run it before trusting the workspace section.
##
## What it does, with the pointer pushed through the viewport like a player's:
##   - a hidden TRUTH record (a 1280 x 720 equidistant lens facing the noon sun of 2026-03-22) is
##     rendered through the sim at 30-minute steps for seven hours and saved as a PNG sequence
##     f_0.png ... f_14.png in the sandbox user://, a "timelapse" with a known answer
##   - the START record is the truth turned a few degrees, the focal length 8 % off
##   - the folder is loaded as a VIDEO through RealCamFrameCache's PNG-folder seam (a directory of
##     f_<n>.png, no ffmpeg), the frame time = start + 1800 s x n
##   - a REAL click on "Scan frames": the progress runs, the sun is found in most frames, body
##     items land in the record (one undo step), their detected positions sit on the predicted track
##   - a REAL click on Solve: the truth's heading / pitch / roll within 0.4 degrees, the focal within 3 %
##     (the sim's sun is a disc a few pixels across, so this is looser than the selftest's 0.03)
##   - a camera facing north: the section says the sun never enters the view and hides the scan
##   - UiAudit, Esc closes, every claim given back
## No real footage and no local path is committed: the frames are made here and deleted at the end.
## Prints "ok" per check and FAIL only on a real failure. Shots under screenshots\<label>\.

const FRAMES_DIR := "user://realcam_sky_frames"
const IMG_W := 1280
const IMG_H := 720
const N_FRAMES := 15
const STEP_S := 1800.0
const DAY_START_UNIX := 1774137600.0  # 2026-03-22T00:00:00Z
const NOON_OFFSET_S := 71280.0  # ~19:48 UTC, solar noon near longitude -115.7 (the exact noon does not matter)
const START_D_HEADING := 4.0
const START_D_PITCH := -3.0
const F_TRUTH := 350.0
const F_START_SCALE := 1.08
const ANGLE_TOL_DEG := 0.4
const F_TOL := 0.03
const SCAN_TIMEOUT_FRAMES := 4000

var _fails: Array = []
var _n := 0


func _ok(cond: bool, what: String) -> void:
	_n += 1
	if cond:
		print("realcam_sky ok: %s" % what)
	else:
		print("realcam_sky FAIL: %s" % what)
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


func _angle_gap(a: float, b: float) -> float:
	return absf(wrapf(a - b, -180.0, 180.0))


func _body_of(ws: Control) -> Array:
	return ((ws.call("record") as Dictionary)["solve"] as Dictionary).get("body", [])


func _clear_frames() -> void:
	var d := DirAccess.open(FRAMES_DIR)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FRAMES_DIR))


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var dir := "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(dir)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	var cam0 := vp.get_camera_3d()
	var disable0 := vp.disable_3d

	var ws: Control = main.call("open_realcam", {})
	await _settle(tree, 30)
	_ok(ws != null and bool(ws.call("is_open")), "the workspace opened")
	if ws == null or not bool(ws.call("is_open")):
		return {"ok": false, "fails": _fails}
	var view: Control = ws.call("view")
	var facts: Dictionary = ws.call("solve_facts")
	var lat := float(facts.get("lat", NAN))
	var lon := float(facts.get("lon", NAN))
	_ok(is_finite(lat) and is_finite(lon), "the world's site is known to the workspace (%.4f, %.4f)" % [lat, lon])
	var clock_obj: Object = ws.get("_clock_obj")
	var t_noon := DAY_START_UNIX + NOON_OFFSET_S
	var t0 := t_noon - STEP_S * float(N_FRAMES / 2)

	# ---- The hidden truth: facing the noon sun, an equidistant 1280 x 720 lens, no solving flags.
	var az_el := RealCamSky.body_azel(RealCamSky.SUN, lat, lon, t_noon)
	var truth: Dictionary = (ws.call("record") as Dictionary).duplicate(true)
	truth = (ws as Object).call("with_image_size", truth, IMG_W, IMG_H)
	truth["pose"]["heading_deg"] = float(az_el["az"])
	truth["pose"]["pitch_deg"] = float(az_el["el"])
	truth["pose"]["roll_deg"] = 0.0
	truth["lens"]["f_px"] = F_TRUTH
	truth["lens"]["fisheye"] = 1.0
	truth["lens"]["k"] = [0.0, 0.0, 0.0, 0.0]
	truth["lens"]["cx"] = (IMG_W - 1) * 0.5
	truth["lens"]["cy"] = (IMG_H - 1) * 0.5
	truth["time"]["source"] = "video"
	truth["time"]["start_utc_unix"] = t0
	truth["time"]["start_is_local"] = false
	truth["time"]["interval_s"] = STEP_S
	truth["time"]["clock_offset_s"] = 0.0
	truth["solve"]["pairs"] = []
	truth["solve"]["horizon"] = []
	truth["solve"]["shadows"] = []
	truth["solve"]["body"] = []
	truth["solve"]["flags"] = {"focal": true, "curve": "off", "principal": false, "position": false, "clock_offset": false}
	ws.call("_commit", truth, "")
	await _settle(tree, 40)
	var rc: Object = ws.call("renderer")
	_ok(rc != null, "the workspace has a renderer for the truth camera")
	if rc == null:
		return {"ok": false, "fails": _fails}

	# ---- The "timelapse": one render per 30 minutes, written as f_<n>.png.
	DirAccess.make_dir_recursive_absolute(FRAMES_DIR)
	var saved := 0
	for n in N_FRAMES:
		var t := t0 + STEP_S * float(n)
		var abs_h := RealCamTime.site_abs(clock_obj, t)
		main.call("set_absolute_hours", abs_h)
		await _settle(tree, 20)
		var tex: Texture2D = rc.call("texture")
		var img: Image = tex.get_image() if tex != null else null
		if img != null and img.get_width() == IMG_W and img.get_height() == IMG_H:
			img.save_png("%s/f_%d.png" % [FRAMES_DIR, n])
			saved += 1
		if n == N_FRAMES / 2 and img != null:
			img.save_png(ProjectSettings.globalize_path("%s/00_truth_noon.png" % dir))
	_ok(saved == N_FRAMES, "%d of %d truth frames rendered at %dx%d and saved" % [saved, N_FRAMES, IMG_W, IMG_H])
	if saved != N_FRAMES:
		_clear_frames()
		return {"ok": false, "fails": _fails}
	_ok(RealCamFrameCache.is_png_folder(ProjectSettings.globalize_path(FRAMES_DIR)) or RealCamFrameCache.is_png_folder(FRAMES_DIR),
		"the folder is a PNG-folder source (no ffmpeg)")

	# ---- The start camera: the truth turned and its focal length off.
	var start := truth.duplicate(true)
	start["pose"]["heading_deg"] = fposmod(float(truth["pose"]["heading_deg"]) + START_D_HEADING, 360.0)
	start["pose"]["pitch_deg"] = float(truth["pose"]["pitch_deg"]) + START_D_PITCH
	start["lens"]["f_px"] = F_TRUTH * F_START_SCALE
	ws.call("_commit", start, "")
	ws.call("set_source_kind", "video")
	ws.call("set_source_path", ProjectSettings.globalize_path(FRAMES_DIR))
	await _settle(tree, 60)
	_ok(bool(view.call("has_real")), "the folder of frames is loaded as the video")
	var sun_box := ws.find_child("sun_moon", true, false)
	_ok(sun_box != null, "the Sun & moon section exists")
	var scan_btn := ws.call("control", "sun_scan") as Button
	_ok(scan_btn != null, "the Scan frames button exists")
	if scan_btn == null:
		_clear_frames()
		return {"ok": false, "fails": _fails}
	# The plan is made on a worker: wait for the button.
	var guard := 0
	while (bool((ws.call("sun_state") as Dictionary).get("planning", false)) or scan_btn.disabled) and guard < 600:
		await _settle(tree, 1)
		guard += 1
	_ok(not scan_btn.disabled and bool((ws.call("sun_state") as Dictionary).get("scan_visible", false)),
		"the camera predicts the sun in view, so the scan is offered")
	view.call("fit_view")
	await _settle(tree, 4)
	_shot(vp, "%s/01_start.png" % dir)

	# ---- Scan, with a REAL click.
	await _click(tree, vp, scan_btn)
	var saw_progress := false
	guard = 0
	while guard < SCAN_TIMEOUT_FRAMES:
		await _settle(tree, 1)
		guard += 1
		var st: Dictionary = ws.call("sun_state")
		if bool(st.get("active", false)):
			saw_progress = true
			var pb := ws.call("control", "sun_progress") as Range
			if pb != null and int(st.get("done", 0)) >= 3 and guard % 30 == 0:
				_shot(vp, "%s/02_scanning.png" % dir)
		elif saw_progress and not bool(st.get("planning", false)):
			break
	await _settle(tree, 10)
	_ok(saw_progress, "the scan ran with progress shown")
	var body := _body_of(ws)
	print("realcam_sky: %d body items from %d frames" % [body.size(), N_FRAMES])
	_ok(body.size() >= N_FRAMES / 2, "the sun was found in at least half of the frames (%d of %d)" % [body.size(), N_FRAMES])
	var tags_ok := not body.is_empty()
	for b in body:
		var bd: Dictionary = b
		tags_ok = tags_ok and str(bd.get("body", "")) == "sun" and bd.has("frame") and is_finite(float(bd.get("t", NAN)))
	_ok(tags_ok, "every body item carries its body, frame and time")
	_shot(vp, "%s/03_scanned.png" % dir)

	# ---- Solve, with a REAL click.
	var sb := ws.call("control", "solve") as Button
	_ok(sb != null and not sb.disabled, "Solve is enabled with %d sun points" % body.size())
	await _click(tree, vp, sb)
	await _settle(tree, 4)
	var res: Dictionary = ws.call("last_result")
	_ok(bool(res.get("ok", false)), "the solve succeeded (%s)" % str(res.get("message", "")))
	if bool(res.get("ok", false)):
		var out: Dictionary = res["rec_out"]
		var hg := _angle_gap(float(out["pose"]["heading_deg"]), float(truth["pose"]["heading_deg"]))
		var pg := absf(float(out["pose"]["pitch_deg"]) - float(truth["pose"]["pitch_deg"]))
		var rg := absf(float(out["pose"]["roll_deg"]) - float(truth["pose"]["roll_deg"]))
		var fg := absf(float(out["lens"]["f_px"]) / F_TRUTH - 1.0)
		print("realcam_sky: heading off %.3f deg, pitch %.3f, roll %.3f, focal %.2f %%, RMS %.3f px, %d points" % [
			hg, pg, rg, fg * 100.0, float(res["rms_px"]), int(res["n"])])
		_ok(hg < ANGLE_TOL_DEG and pg < ANGLE_TOL_DEG and rg < ANGLE_TOL_DEG, "the truth's heading, pitch and roll within %.1f degrees" % ANGLE_TOL_DEG)
		_ok(fg < F_TOL, "the truth's focal length within %.0f %%" % (F_TOL * 100.0))
		_ok(float(res["rms_px"]) < 4.0, "the RMS is under 4 px (%.3f)" % float(res["rms_px"]))
		_ok(int(view.call("arrow_count")) > 0, "residual arrows are drawn for the sun points (%d)" % int(view.call("arrow_count")))
	_shot(vp, "%s/04_solved.png" % dir)

	# ---- Accept: one undo step.
	var before_accept: Dictionary = (ws.call("record") as Dictionary).duplicate(true)
	await _click(tree, vp, ws.call("control", "solve_accept"))
	var acc: Dictionary = ws.call("record")
	_ok(_angle_gap(float(acc["pose"]["heading_deg"]), float(truth["pose"]["heading_deg"])) < ANGLE_TOL_DEG, "Accept writes the solved camera")
	vp.gui_release_focus()
	await HarnessInput.key(vp, KEY_Z, true)
	await _settle(tree, 4)
	_ok(_angle_gap(float((ws.call("record") as Dictionary)["pose"]["heading_deg"]), float(before_accept["pose"]["heading_deg"])) < 1.0e-6,
		"one Ctrl+Z puts the camera back as it was before Accept")

	# ---- A camera facing north never sees the equinox sun.
	var north := (ws.call("record") as Dictionary).duplicate(true)
	north["pose"]["heading_deg"] = 0.0
	north["pose"]["pitch_deg"] = 0.0
	north["lens"]["fisheye"] = 0.0
	north["lens"]["f_px"] = 900.0
	north["solve"]["body"] = []
	ws.call("_commit", north, "")
	guard = 0
	while guard < 600:
		await _settle(tree, 1)
		guard += 1
		var sn: Dictionary = ws.call("sun_state")
		if not bool(sn.get("planning", false)) and str(sn.get("message", "")).find("never enters") >= 0:
			break
	var sn2: Dictionary = ws.call("sun_state")
	_ok(str(sn2.get("message", "")).find("never enters") >= 0 and not bool(sn2.get("scan_visible", true)),
		"a camera facing north: \"The sun never enters this camera's view\" and the scan is hidden (%s)" % str(sn2.get("message", "")))
	_shot(vp, "%s/05_never.png" % dir)

	# ---- UI audit, Esc closes, the claims back, the frames deleted.
	var audit := UiAudit.run(vp)
	print("realcam_sky: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the workspace has no UI audit errors")
	vp.gui_release_focus()
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _settle(tree, 10)
	_ok(not bool(ws.call("is_open")), "Esc closed the workspace")
	_ok(vp.get_camera_3d() == cam0 and vp.disable_3d == disable0, "the player's camera is current again and the 3D flag is back")
	var cl: Dictionary = ws.call("claims")
	_ok(not bool(cl["clock"]) and not bool(cl["camera"]) and not bool(cl["hud"]) and not bool(cl["disable_3d"]) and not bool(cl["renderer"]),
		"every claim was released (%s)" % str(cl))
	_ok(not bool(ws.call("scan_active")), "no scan is left running")
	_clear_frames()
	if toasts != null:
		toasts.set("visible", true)
	if _fails.is_empty():
		print("realcam_sky: all %d checks held" % _n)
	else:
		print("realcam_sky: %d of %d checks FAILED" % [_fails.size(), _n])
	return {"ok": _fails.is_empty(), "fails": _fails}
