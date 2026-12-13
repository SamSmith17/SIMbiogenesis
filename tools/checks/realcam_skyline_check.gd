extends RefCounted

## Skyline refinement, SELF-MATCH on a REAL world (F-052 slice 6, sandbox). WRITTEN, NOT YET RUN
## windowed: nothing here has met a GPU. Run it before trusting the mask render:
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/realcam_skyline_check.gd -Label realcam_skyline -Timeout 900
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/realcam_skyline_check.gd -Label realcam_skyline_720 -UserArgs @("--window-size=1280x720") -Timeout 900
## (w6ad922917357 is the Bombay Beach world; any world with far terrain in view works.)
##
## No real footage and no path to any: the "photo" is the sim itself, rendered through a HIDDEN
## truth record and saved to the sandbox user://. The start camera is the truth turned +1.5° heading
## and -0.7° roll, with a solve block that reads as an accepted one under 10 px (the gate for
## "Refine on skyline" is a camera that is already near). Then, through the workspace:
##   - "Refine on skyline" is enabled, a click runs it (a coroutine on the workspace, the heavy work
##     on WorkerThreadPool, two mask renders at far = the record's and far = FAR_SPLIT_M)
##   - the mask renderer's own pictures are magenta where the sky is and the far-only skyline has
##     directions (n_far > 0)
##   - the result is a skyline result: heading and roll back to the truth within 0.15° (the sim
##     mask is 480 wide, so one mask pixel is ~0.14° at 1280 px)
##   - the masked-out width fraction is PRINTED (the map ends before the real skyline there;
##     for a self-match it should be ~0, nothing is asserted on a large value)
##   - Accept puts the pose on the record in ONE undo step; Ctrl+Z goes back
##   - the mask preview toggles on and the overlay reports it; UiAudit; Esc; every claim given back
## Prints "ok" per check and FAIL only on a real failure. Shots under screenshots\<label>\.

const TRUTH_PNG := "user://realcam_skyline_truth.png"
const IMG_W := 1280
const IMG_H := 720
const D_HEADING := 1.5
const D_ROLL := -0.7
const TOL_DEG := 0.15

var _fails: Array = []
var _n := 0


func _ok(cond: bool, what: String) -> void:
	_n += 1
	if cond:
		print("realcam_skyline ok: %s" % what)
	else:
		print("realcam_skyline FAIL: %s" % what)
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


func _angle_gap(a: float, b: float) -> float:
	return absf(wrapf(a - b, -180.0, 180.0))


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

	# ---- The hidden truth: the player's spot, level, a 1280 x 720 pinhole, rendered once as the "photo".
	var truth: Dictionary = (ws.call("record") as Dictionary).duplicate(true)
	truth = (ws as Object).call("with_image_size", truth, IMG_W, IMG_H)
	truth["pose"]["pitch_deg"] = 2.0
	truth["pose"]["roll_deg"] = 0.0
	truth["lens"]["fisheye"] = 0.0
	truth["lens"]["k"] = [0.0, 0.0, 0.0, 0.0]
	truth["lens"]["cx"] = (IMG_W - 1) * 0.5
	truth["lens"]["cy"] = (IMG_H - 1) * 0.5
	truth["solve"]["pairs"] = []
	truth["solve"]["horizon"] = []
	truth["solve"]["shadows"] = []
	truth["solve"]["flags"] = {"focal": false, "curve": "off", "principal": false, "position": false}
	ws.call("_commit", truth, "")
	await _settle(tree, 40)
	var rc: Object = ws.call("renderer")
	var tex: Texture2D = rc.call("texture") if rc != null else null
	var timg: Image = tex.get_image() if tex != null else null
	_ok(timg != null and timg.get_width() == IMG_W and timg.get_height() == IMG_H, "the truth camera's render is %dx%d" % [IMG_W, IMG_H])
	if timg == null:
		return {"ok": false, "fails": _fails}
	timg.save_png(TRUTH_PNG)

	# ---- The start: the truth, turned. Its solve block reads as an accepted solve under 10 px.
	var start := truth.duplicate(true)
	start["pose"]["heading_deg"] = fposmod(float(truth["pose"]["heading_deg"]) + D_HEADING, 360.0)
	start["pose"]["roll_deg"] = float(truth["pose"]["roll_deg"]) + D_ROLL
	start["solve"]["last"] = {"rms_px": 4.0, "n": 6, "at": "2026-01-01T00:00:00Z", "sigma": {}, "params": [], "unsolved": [], "outliers": [], "dropped": []}
	ws.call("_commit", start, "")
	ws.call("set_source_kind", "photo")
	ws.call("set_source_path", TRUTH_PNG)
	await _settle(tree, 20)
	var view: Control = ws.call("view")
	_ok(bool(view.call("has_real")), "the truth render is loaded as the photo")
	view.call("fit_view")
	await _settle(tree, 4)
	_shot(vp, "%s/01_start.png" % dir)

	# ---- The gate, then the button.
	var btn: Button = ws.call("control", "skyline_refine")
	_reveal(btn)
	await _settle(tree, 4)
	_ok(btn != null and not btn.disabled and str(ws.call("skyline_blocked")) == "",
		"Refine on skyline is enabled (picture loaded, an accepted solve under 10 px): %s" % str(ws.call("skyline_blocked")))

	await HarnessInput.click(vp, _center(btn))
	# The refine is a coroutine: wait for the busy flag to drop (the cap is the harness watchdog).
	var waited := 0
	await _settle(tree, 4)
	while bool((ws.call("skyline_state") as Dictionary).get("busy", false)) and waited < 1800:
		await _settle(tree, 10)
		waited += 10
	var st: Dictionary = ws.call("skyline_state")
	var res: Dictionary = ws.call("last_result")
	print("realcam_skyline: state %s" % str(st))
	_ok(not bool(st.get("busy", true)), "the refine finished (%d frames)" % waited)
	_ok(int(st.get("n_far", 0)) > 20, "the far-only skyline gave directions (n_far %d)" % int(st.get("n_far", 0)))
	_ok(bool(res.get("ok", false)) and str(res.get("kind", "")) == "skyline",
		"the result is a skyline result (%s)" % str(res.get("message", "")))
	print("realcam_skyline: the map ends before the real skyline in %.1f %% of the width (n_far %d of %d columns), %d render round(s), rotation moved %.2f deg" % [
		float(res.get("masked_out_frac", st.get("masked_out_frac", 0.0))) * 100.0, int(res.get("n_far", 0)), int(res.get("n_cols", 0)),
		int(res.get("rounds", 0)), float(res.get("rot_moved_deg", 0.0))])
	_shot(vp, "%s/02_refined.png" % dir)

	# ---- Back to the truth.
	if bool(res.get("ok", false)):
		var out: Dictionary = res["rec_out"]
		var dh := _angle_gap(float(out["pose"]["heading_deg"]), float(truth["pose"]["heading_deg"]))
		var dr := absf(float(out["pose"]["roll_deg"]) - float(truth["pose"]["roll_deg"]))
		var dp := absf(float(out["pose"]["pitch_deg"]) - float(truth["pose"]["pitch_deg"]))
		print("realcam_skyline: heading err %.3f, roll err %.3f, pitch err %.3f deg" % [dh, dr, dp])
		_ok(dh < TOL_DEG, "heading is within %.2f deg of the truth (started %.1f off)" % [TOL_DEG, D_HEADING])
		_ok(dr < TOL_DEG, "roll is within %.2f deg of the truth (started %.1f off)" % [TOL_DEG, absf(D_ROLL)])
		_ok(dp < TOL_DEG, "pitch stayed within %.2f deg" % TOL_DEG)
		_ok(str((out["solve"] as Dictionary)["last"].get("source", "")) == "skyline", "the record's last solve says it came from the skyline")
		_ok(RealCamRenderer.xform_of(out).origin.distance_to(RealCamRenderer.xform_of(truth).origin) < 1e-4,
			"position was never moved by a skyline solve")

		# ---- Accept = ONE undo step.
		var before := (ws.call("record") as Dictionary).duplicate(true)
		await HarnessInput.click(vp, _center(ws.call("control", "solve_accept")))
		await _settle(tree, 10)
		var after: Dictionary = ws.call("record")
		_ok(_angle_gap(float(after["pose"]["heading_deg"]), float(truth["pose"]["heading_deg"])) < TOL_DEG, "Accept put the refined heading on the record")
		vp.gui_release_focus()
		await HarnessInput.key(vp, KEY_Z, true)
		await _settle(tree, 10)
		var undone: Dictionary = ws.call("record")
		_ok(_angle_gap(float(undone["pose"]["heading_deg"]), float(before["pose"]["heading_deg"])) < 0.01, "ONE Ctrl+Z puts the pose back")
	# ---- The mask preview.
	var chk: CheckBox = ws.call("control", "skyline_mask_preview")
	_reveal(chk)
	await _settle(tree, 4)
	await HarnessInput.click(vp, _center(chk))
	await _settle(tree, 30)
	_ok(bool(ws.call("skyline_preview_on")) and bool(view.call("has_skyline_preview")), "the mask preview is on and the overlay draws it")
	_shot(vp, "%s/03_mask_preview.png" % dir)
	await HarnessInput.click(vp, _center(chk))
	await _settle(tree, 6)
	_ok(not bool(ws.call("skyline_preview_on")) and not bool(view.call("has_skyline_preview")), "switching it off clears the overlay")

	# ---- UI audit, Esc, the claims back.
	var audit := UiAudit.run(vp)
	print("realcam_skyline: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the workspace has no UI audit errors")
	_shot(vp, "%s/04_final.png" % dir)
	vp.gui_release_focus()
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _settle(tree, 10)
	_ok(not bool(ws.call("is_open")), "Esc closed the workspace")
	_ok(vp.get_camera_3d() == cam0 and vp.disable_3d == disable0, "the player's camera is current again and the 3D flag is back")
	var cl: Dictionary = ws.call("claims")
	_ok(not bool(cl["clock"]) and not bool(cl["camera"]) and not bool(cl["hud"]) and not bool(cl["disable_3d"]) and not bool(cl["renderer"]),
		"every claim was released (%s)" % str(cl))

	if FileAccess.file_exists(TRUTH_PNG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TRUTH_PNG))
	if toasts != null:
		toasts.set("visible", true)
	if _fails.is_empty():
		print("realcam_skyline: all %d checks held" % _n)
	else:
		print("realcam_skyline: %d of %d checks FAILED" % [_fails.size(), _n])
	return {"ok": _fails.is_empty(), "fails": _fails}
