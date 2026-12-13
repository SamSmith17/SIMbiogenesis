extends RefCounted

## The real-camera SOLVE on a REAL world with REAL input (F-052 slice 4, sandbox):
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/realcam_solve_check.gd -Label realcam_solve -Timeout 900
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/realcam_solve_check.gd -Label realcam_solve_720 -UserArgs @("--window-size=1280x720") -Timeout 900
## (w6ad922917357 is the Bombay Beach world; any world with a loaded terrain works.)
##
## No real footage and no committed pairs: the "photo" is the sim itself, rendered through a
## HIDDEN truth record (the start camera turned +3° heading, -1.5° pitch, +1° roll, focal ×1.05)
## and saved to the sandbox user://. The world points are found through that truth camera, so
## the right answer is known. Optional, never defaulted:
##   -UserArgs @("--realcam-pairs=<a pairs JSON>")   [{"u": [x, y], "X": [x, y, z]}, ...] in site
##   metres: solved on the same camera and its RMS printed; nothing asserted on it.
##
## With the pointer and keyboard pushed through the viewport like a player's:
##   - the Pair chip, a click on the photo (the view switches to the render alone), a click on
##     the same point in the render: one pair per click pair, its world point where the truth's is
##   - Esc after the first click drops the half pair and brings the overlay back
##   - Solve (a click): the truth's heading / pitch / roll within 0.1°, focal within 1 %, the RMS
##     under 2 px, one residual arrow per pair; Arrows ×10 scales them
##   - Accept: the record takes the solved camera in ONE undo step (Ctrl+Z / Ctrl+Y)
##   - a deliberately wrong pair is flagged an outlier; "Drop outliers and solve again" switches it off
##   - the Horizon and Shadow tools add their items (the shadow with its ground height and time),
##     each row's delete button removes it
##   - UiAudit, Discard, Esc closes, every claim given back
## Prints "ok" per check and FAIL only on a real failure. Shots under screenshots\<label>\.

const TRUTH_PNG := "user://realcam_solve_truth.png"
const IMG_W := 1280
const IMG_H := 720
const D_HEADING := 3.0
const D_PITCH := -1.5
const D_ROLL := 1.0
const F_SCALE := 1.05
const START_PITCH := -8.0
const MAX_DIST_M := 1500.0

var _fails: Array = []
var _n := 0


func _ok(cond: bool, what: String) -> void:
	_n += 1
	if cond:
		print("realcam_solve ok: %s" % what)
	else:
		print("realcam_solve FAIL: %s" % what)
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


func _gpos(view: Control, img_pt: Vector2) -> Vector2:
	return view.get_global_transform() * (view.call("image_to_view", img_pt) as Vector2)


func _angle_gap(a: float, b: float) -> float:
	return absf(wrapf(a - b, -180.0, 180.0))


func _pairs_of(ws: Control) -> Array:
	return ((ws.call("record") as Dictionary)["solve"] as Dictionary)["pairs"]


func _list_of(ws: Control, key: String) -> Array:
	return ((ws.call("record") as Dictionary)["solve"] as Dictionary)[key]


func _pairs_arg() -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--realcam-pairs="):
			return a.substr("--realcam-pairs=".length())
	return ""


## The world point under a picture pixel through a record's own camera.
func _pick_through(main: Node, rec: Dictionary, px: Vector2) -> Dictionary:
	var ray := RealCameraRecord.lens_of(rec).unproject(px.x, px.y)
	if ray[3] < 0.5:
		return {"ok": false}
	var xf := RealCamRenderer.xform_of(rec)
	return RealCamWorldPick.pick(main, xf.origin, (xf.basis * Vector3(ray[0], ray[1], ray[2])).normalized(), MAX_DIST_M)


func _project(rec: Dictionary, x: Array) -> Vector2:
	var st := RealCamSolver.state_of_record(RealCameraRecord.from_dict(rec))
	var q := RealCamResiduals.project_world(st, float(x[0]), float(x[1]), float(x[2]))
	if q[2] < 0.5:
		return Vector2(NAN, NAN)
	return Vector2(q[0], q[1])


func _inside(p: Vector2) -> bool:
	return is_finite(p.x) and is_finite(p.y) and p.x > 8.0 and p.y > 8.0 and p.x < IMG_W - 8.0 and p.y < IMG_H - 8.0


## One pair by REAL clicks: the photo pixel, then the render pixel. Returns the pair count after.
func _click_pair(tree: SceneTree, vp: Viewport, ws: Control, view: Control, u_photo: Vector2, u_render: Vector2) -> int:
	await HarnessInput.click(vp, _gpos(view, u_photo))
	await _settle(tree, 4)
	await HarnessInput.click(vp, _gpos(view, u_render))
	await _settle(tree, 6)
	return _pairs_of(ws).size()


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

	# ---- The start camera: the player's spot, looking a little down, a 1280 × 720 picture, no curve.
	var start: Dictionary = (ws.call("record") as Dictionary).duplicate(true)
	start = (ws as Object).call("with_image_size", start, IMG_W, IMG_H)
	start["pose"]["pitch_deg"] = START_PITCH
	start["pose"]["roll_deg"] = 0.0
	start["lens"]["fisheye"] = 0.0
	start["lens"]["k"] = [0.0, 0.0, 0.0, 0.0]
	start["lens"]["cx"] = (IMG_W - 1) * 0.5
	start["lens"]["cy"] = (IMG_H - 1) * 0.5
	start["solve"]["pairs"] = []
	start["solve"]["horizon"] = []
	start["solve"]["shadows"] = []
	start["solve"]["flags"] = {"focal": true, "curve": "off", "principal": false, "position": false}

	# ---- The hidden truth: rendered once and saved as the "photo".
	var truth := start.duplicate(true)
	truth["pose"]["heading_deg"] = fposmod(float(start["pose"]["heading_deg"]) + D_HEADING, 360.0)
	truth["pose"]["pitch_deg"] = START_PITCH + D_PITCH
	truth["pose"]["roll_deg"] = D_ROLL
	truth["lens"]["f_px"] = float(start["lens"]["f_px"]) * F_SCALE
	ws.call("_commit", truth, "")
	await _settle(tree, 40)
	var rc: Object = ws.call("renderer")
	var tex: Texture2D = rc.call("texture") if rc != null else null
	var timg: Image = tex.get_image() if tex != null else null
	_ok(timg != null and timg.get_width() == IMG_W and timg.get_height() == IMG_H, "the truth camera's render is %dx%d" % [IMG_W, IMG_H])
	if timg == null:
		return {"ok": false, "fails": _fails}
	timg.save_png(TRUTH_PNG)
	ws.call("_commit", start, "")
	ws.call("set_source_kind", "photo")
	ws.call("set_source_path", TRUTH_PNG)
	await _settle(tree, 20)
	_ok(bool(view.call("has_real")), "the truth render is loaded as the photo")
	view.call("fit_view")
	await _settle(tree, 4)
	_shot(vp, "%s/01_start.png" % dir)

	# ---- Ten world points through the truth camera, spread over the lower picture.
	var targets: Array = []
	for j in 4:
		for i in 5:
			var px := Vector2(IMG_W * (0.12 + 0.19 * i), IMG_H * (0.38 + 0.17 * j))
			var hit := _pick_through(main, truth, px)
			if not bool(hit.get("ok", false)):
				continue
			var x: Array = hit["X"]
			var pr := _project(start, x)
			if _inside(pr):
				targets.append({"u": px, "X": x, "render": pr})
	print("realcam_solve: %d usable world points of 20" % targets.size())
	_ok(targets.size() >= 6, "at least 6 of the 20 truth pixels land on the world inside the start view")
	while targets.size() > 10:
		targets.remove_at(targets.size() >> 1)

	# ---- Pairs by REAL clicks.
	await _click(tree, vp, ws.call("control", "tool_pair"))
	_ok(str(ws.call("tool")) == "pair" and str(view.get("tool")) == "pair", "a click on Pair starts the pair tool")
	var t0: Dictionary = targets[0]
	await HarnessInput.click(vp, _gpos(view, t0["u"]))
	await _settle(tree, 4)
	_ok(not (ws.call("pending") as Dictionary).is_empty() and bool(view.call("is_sim_only")),
		"after the photo click the half pair waits and the view shows the render alone")
	_shot(vp, "%s/02_half_pair.png" % dir)
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _settle(tree, 4)
	_ok((ws.call("pending") as Dictionary).is_empty() and not bool(view.call("is_sim_only")) and _pairs_of(ws).is_empty()
		and bool(ws.call("is_open")) and str(ws.call("tool")) == "pair",
		"Esc drops the half pair, brings the overlay back, keeps the tool and the workspace")
	var worst_x := 0.0
	for t in targets:
		var before := _pairs_of(ws).size()
		var after: int = await _click_pair(tree, vp, ws, view, t["u"], t["render"])
		if after == before + 1:
			var got: Array = (_pairs_of(ws)[after - 1] as Dictionary)["X"]
			var want: Array = t["X"]
			var d := Vector3(float(got[0]) - float(want[0]), float(got[1]) - float(want[1]), float(got[2]) - float(want[2])).length()
			var dist := (Vector3(float(want[0]), float(want[1]), float(want[2])) - RealCamRenderer.xform_of(start).origin).length()
			worst_x = maxf(worst_x, d / maxf(dist, 1.0))
	_ok(_pairs_of(ws).size() == targets.size(), "every click pair made one pair (%d)" % _pairs_of(ws).size())
	_ok(worst_x < 0.01, "each pair's world point is the truth's within 1 %% of its distance (worst %.4f)" % worst_x)
	_shot(vp, "%s/03_pairs.png" % dir)

	# ---- The focal box takes a REAL click (twice: back where it was).
	var fc := ws.call("control", "solve_focal") as CheckBox
	await _click(tree, vp, fc)
	_ok(not bool(((ws.call("record") as Dictionary)["solve"]["flags"] as Dictionary).get("focal", true)), "a click on Solve focal turns it off")
	await _click(tree, vp, fc)
	_ok(bool(((ws.call("record") as Dictionary)["solve"]["flags"] as Dictionary).get("focal", false)), "and a second click on again")

	# ---- Solve.
	var sb := ws.call("control", "solve") as Button
	_ok(sb != null and not sb.disabled, "Solve is enabled with %d pairs" % _pairs_of(ws).size())
	await _click(tree, vp, sb)
	await _settle(tree, 4)
	var res: Dictionary = ws.call("last_result")
	_ok(bool(res.get("ok", false)), "the solve succeeded (%s)" % str(res.get("message", "")))
	if bool(res.get("ok", false)):
		var out: Dictionary = res["rec_out"]
		var hg := _angle_gap(float(out["pose"]["heading_deg"]), float(truth["pose"]["heading_deg"]))
		var pg := absf(float(out["pose"]["pitch_deg"]) - float(truth["pose"]["pitch_deg"]))
		var rg := absf(float(out["pose"]["roll_deg"]) - float(truth["pose"]["roll_deg"]))
		var fg := absf(float(out["lens"]["f_px"]) / float(truth["lens"]["f_px"]) - 1.0)
		print("realcam_solve: heading off %.4f°, pitch %.4f°, roll %.4f°, focal %.3f %%, RMS %.3f px, %d steps, %.1f ms" % [
			hg, pg, rg, fg * 100.0, float(res["rms_px"]), int(res["iterations"]), float(res["ms"])])
		_ok(hg < 0.1 and pg < 0.1 and rg < 0.1, "the truth's heading, pitch and roll within 0.1°")
		_ok(fg < 0.01, "the truth's focal length within 1 %")
		_ok(float(res["rms_px"]) < 2.0, "the RMS is under 2 px (%.3f)" % float(res["rms_px"]))
	await _settle(tree, 2)
	_ok(int(view.call("arrow_count")) == _pairs_of(ws).size(), "one residual arrow per pair (%d)" % int(view.call("arrow_count")))
	_shot(vp, "%s/04_solved.png" % dir)
	await _click(tree, vp, ws.call("control", "arrows_x10"))
	_ok(bool(view.get("arrows_x10")), "Arrows ×10 scales the arrows")
	_shot(vp, "%s/05_arrows_x10.png" % dir)

	# ---- Accept: one undo step.
	var before_accept: Dictionary = (ws.call("record") as Dictionary).duplicate(true)
	await _click(tree, vp, ws.call("control", "solve_accept"))
	var acc: Dictionary = ws.call("record")
	_ok(_angle_gap(float(acc["pose"]["heading_deg"]), float(truth["pose"]["heading_deg"])) < 0.1
		and float(acc["solve"]["last"]["rms_px"]) < 2.0 and not str(acc["solve"]["last"]["at"]).is_empty(),
		"Accept writes the solved pose and solve.last")
	vp.gui_release_focus()
	await HarnessInput.key(vp, KEY_Z, true)
	await _settle(tree, 4)
	_ok(_angle_gap(float((ws.call("record") as Dictionary)["pose"]["heading_deg"]), float(before_accept["pose"]["heading_deg"])) < 1.0e-6,
		"one Ctrl+Z puts the camera back as it was before Accept")
	await HarnessInput.key(vp, KEY_Y, true)
	await _settle(tree, 4)
	_ok(_angle_gap(float((ws.call("record") as Dictionary)["pose"]["heading_deg"]), float(truth["pose"]["heading_deg"])) < 0.1, "Ctrl+Y accepts it again")

	# ---- An outlier: a pair whose render click is 60 px off.
	var tb: Dictionary = targets[targets.size() - 1]
	var acc_rec: Dictionary = ws.call("record")
	var off := _project(acc_rec, tb["X"]) + Vector2(60.0, -40.0)
	var off_hit := _pick_through(main, acc_rec, off)
	if bool(off_hit.get("ok", false)) and _inside(off):
		await _click_pair(tree, vp, ws, view, tb["u"], off)
		await _click(tree, vp, ws.call("control", "solve"))
		var r2: Dictionary = ws.call("last_result")
		var bad_id := str((_pairs_of(ws)[_pairs_of(ws).size() - 1] as Dictionary)["id"])
		var flagged := false
		for e in r2.get("residuals", []):
			if str((e as Dictionary)["id"]) == bad_id:
				flagged = bool((e as Dictionary).get("outlier", false))
		_ok(flagged, "the wrong pair %s is flagged an outlier" % bad_id)
		_shot(vp, "%s/06_outlier.png" % dir)
		await _click(tree, vp, ws.call("control", "solve_drop"))
		var off_now := false
		for it in _pairs_of(ws):
			if str((it as Dictionary)["id"]) == bad_id:
				off_now = not bool((it as Dictionary).get("on", true))
		var r3: Dictionary = ws.call("last_result")
		_ok(off_now and bool(r3.get("ok", false)) and float(r3.get("rms_px", 99.0)) < 2.0,
			"Drop outliers switches it off and the solve is clean again (%.3f px)" % float(r3.get("rms_px", NAN)))
	else:
		print("realcam_solve: outlier step not tested (no ground 60 px beside the last point)")

	# ---- Horizon and shadow tools add items; each row's delete removes it.
	await _click(tree, vp, ws.call("control", "tool_horizon"))
	await HarnessInput.click(vp, _gpos(view, Vector2(IMG_W * 0.5, IMG_H * 0.3)))
	await _settle(tree, 6)
	var hz := _list_of(ws, "horizon")
	_ok(hz.size() == 1, "a click with the Horizon tool adds one horizon point")
	await _click(tree, vp, ws.call("control", "tool_shadow"))
	var ta: Dictionary = targets[0]
	await HarnessInput.click(vp, _gpos(view, ta["u"]))
	await _settle(tree, 4)
	await HarnessInput.click(vp, _gpos(view, (ta["u"] as Vector2) + Vector2(40.0, 10.0)))
	await _settle(tree, 6)
	var shs := _list_of(ws, "shadows")
	_ok(shs.size() == 1 and is_finite(float((shs[0] as Dictionary).get("ground_y", NAN))) and (shs[0] as Dictionary).has("unix"),
		"two clicks with the Shadow tool add a shadow with its ground height and time")
	var facts: Dictionary = ws.call("solve_facts")
	_ok((facts["sun_az_by_frame"] as Dictionary).size() == 1, "the sun's bearing is worked out for the shadow's frame")
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _settle(tree, 4)
	_ok(str(ws.call("tool")) == "" and bool(ws.call("is_open")), "Esc with no half item stops the tool, not the workspace")
	for key in ["horizon", "shadows"]:
		var id := str((_list_of(ws, key)[0] as Dictionary)["id"])
		var row := ws.find_child("item_" + id, true, false)
		var del: Control = row.find_child("delete", true, false) if row != null else null
		if del != null:
			await _click(tree, vp, del)
		_ok(_list_of(ws, key).is_empty(), "the %s row's delete button removes it" % key)

	# ---- The optional pairs file (never defaulted).
	var pf := _pairs_arg()
	if pf.is_empty():
		print("realcam_solve: pairs file: not tested (no file given)")
	elif not FileAccess.file_exists(pf):
		print("realcam_solve: pairs file: not tested (the given file is not there)")
	else:
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(pf))
		if data is Array:
			var items := RealCamSolver.items_of(ws.call("record"))
			items["pairs"] = data
			var rf := RealCamSolver.solve(ws.call("record"), items)
			print("realcam_solve: pairs file: %d pairs, %s, RMS %.2f px" % [(data as Array).size(), str(rf.get("message", "")), float(rf.get("rms_px", NAN))])
		else:
			print("realcam_solve: pairs file: not read (not a JSON list)")

	# ---- UI audit, Discard, Esc closes, the claims back.
	var audit := UiAudit.run(vp)
	print("realcam_solve: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the workspace has no UI audit errors")
	_shot(vp, "%s/07_final.png" % dir)
	await _click(tree, vp, ws.call("control", "solve_discard"))
	_ok((ws.call("last_result") as Dictionary).is_empty() and int(view.call("arrow_count")) == 0, "Discard clears the result and the arrows")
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
		print("realcam_solve: all %d checks held" % _n)
	else:
		print("realcam_solve: %d of %d checks FAILED" % [_fails.size(), _n])
	return {"ok": _fails.is_empty(), "fails": _fails}
