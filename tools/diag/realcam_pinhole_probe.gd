extends RefCounted

## F-052 slice 0: the pinhole edge probe (THROWAWAY, NOT a check; sandbox).
##
## Question it answers (plans/REAL_CAMERA_MATCH_PLAN.md section 6): does a real
## wide-angle photo fit a plain pinhole camera at its edges, or does it need a
## lens model (the Fish-eye slider)? Nothing here is shared code: the maths is an
## inline copy of what slice 4 will do (Horn's rotation + a golden-section fit of
## the focal length), and the world pick is a prototype of the one slice 4 will
## make. Delete it once slice 1 and 4 exist.
##
## Steps, in order:
##   1. Print the player pose (and use --probe-pose to move to another one).
##   2. Put the world clock at frame n of the source video (start + 15 s * n).
##   3. Render the sky and ground from that pose with a 100 degree (horizontal)
##      pinhole, at 2560x1440 ("wide") and at 1920x1080, into the shots folder.
##   4. Grab frame n of the real video with ffmpeg, if a video was given.
##   5. With --probe-pairs: pick the sim pixels onto the world, fit a pinhole and
##      an equidistant model (camera centre fixed at the probe pose) and print the
##      residuals against image radius, the RMS of each, and a one-line decision.
##
##   tools\harness.ps1 -World <world> -RunScript res://tools/diag/realcam_pinhole_probe.gd -Label realcam_probe
##   tools\harness.ps1 -World <world> -RunScript res://tools/diag/realcam_pinhole_probe.gd -Label realcam_probe `
##       -UserArgs @("--probe-pose=<x>,<y>,<z>,<heading_deg>", "--probe-frame=5000", "--probe-pairs=<json>")
##
## User args (all optional):
##   --probe-pose=x,y,z,heading_deg   camera EYE position (world metres) and compass heading
##                                    (0 = north, 90 = east). Default: the player's own camera.
##                                    Pitch and roll are 0. The player is moved there for the run
##                                    (so terrain streams around it) and put back afterwards.
##   --probe-frame=n                  default 5000. Clock = 1774211377 + 15 * n (Unix seconds).
##   --probe-pairs=<json path>        {"photo": [[u, v], ...], "sim": [[u, v], ...]}, same length,
##                                    at least 3 pairs, pixel coordinates with the origin at the
##                                    top left (the centre of the top-left pixel is 0,0).
##                                    "sim" pixels are read off the 1920x1080 render unless
##                                    --probe-sim-image=wide (then off the 2560x1440 one).
##   --probe-photo-size=WxH           size of the photo the "photo" pixels were read off. Default:
##                                    the grabbed frame's size, else 1920x1080.
##   --probe-video-fps=25             source frames per second, to seek to frame n (second n / fps).
##   --realcam-video=<path>           the video, or the REALCAM_TEST_VIDEO environment variable.
##                                    Without one the ffmpeg grab is skipped.
##   --shots-dir=<label>              the harness passes it from -Label.
##
## Returns {ok, rms_pinhole, rms_equidistant, message}. An RMS is -1.0 when it was not computed.
## ASCII-only prints: HarnessReport counts the capture words in the log, so none of the failure
## words appears in a normal line here.

const CLAIM := "realcam_pinhole_probe"
const CLOCK_START_UNIX := 1774211377  # 2026-03-22T20:29:37Z
const CLOCK_INTERVAL_S := 15
const DEFAULT_FRAME := 5000
const HFOV_DEG := 100.0
const WIDE_SIZE := Vector2i(2560, 1440)
const IMG_SIZE := Vector2i(1920, 1080)
const SETTLE_S := 3.0
const WEATHER_WAIT_S := 12.0
const RENDER_SETTLE_FRAMES := 20
const PICK_MAX_M := 20000.0
const ROOF_MAX_M := 3000.0
const MARCH_STEP_M := 5.0
const F_MIN := 150.0
const F_MAX := 12000.0
const MODEL_PINHOLE := 0
const MODEL_EQUIDISTANT := 1
const MODEL_NAMES := ["pinhole", "equidistant"]


func run(main: Node, _harness: Node) -> Dictionary:
	var st := {}
	var res: Dictionary = await _run_inner(main, st)
	_restore(main, st)
	print("realcam probe: %s" % str(res.get("message", "")))
	return res


func _fail(why: String) -> Dictionary:
	return {"ok": false, "rms_pinhole": -1.0, "rms_equidistant": -1.0, "message": why}


## Put back what the run moved: the camera claim, the clock, the player.
func _restore(main: Node, st: Dictionary) -> void:
	if not is_instance_valid(main):
		return
	if bool(st.get("claimed", false)) and main.has_method("pop_camera_claim"):
		main.call("pop_camera_claim", CLAIM)
	if st.has("abs_h"):
		main.call("set_absolute_hours", float(st["abs_h"]))
	if st.has("time_scale"):
		main.set("time_scale", st["time_scale"])
	if st.has("player_xf"):
		var player: Variant = main.get("player")
		if player != null and is_instance_valid(player):
			(player as Node3D).global_transform = st["player_xf"]
			player.set("velocity", Vector3.ZERO)


func _parse_args() -> Dictionary:
	var out := {}
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if not s.begins_with("--"):
			continue
		var eq := s.find("=")
		if eq < 0:
			out[s.substr(2)] = "true"
		else:
			out[s.substr(2, eq - 2)] = s.substr(eq + 1)
	return out


func _parse_size(s: String) -> Vector2i:
	var p := s.to_lower().split("x")
	if p.size() == 2 and p[0].is_valid_int() and p[1].is_valid_int():
		return Vector2i(int(p[0]), int(p[1]))
	return Vector2i.ZERO


func _frames(tree: SceneTree, n: int) -> void:
	for i in n:
		await tree.process_frame


func _run_inner(main: Node, st: Dictionary) -> Dictionary:
	var tree := main.get_tree()
	var args := _parse_args()
	var frame_n := int(str(args.get("probe-frame", str(DEFAULT_FRAME))))

	# The pairs file first: a bad one should end the run before any rendering.
	var pairs: Dictionary = {}
	var pairs_path := str(args.get("probe-pairs", ""))
	if not pairs_path.is_empty():
		pairs = _load_pairs(pairs_path)
		if not bool(pairs["ok"]):
			return _fail("pairs file: %s" % str(pairs["why"]))

	var player_v: Variant = main.get("player")
	if player_v == null or not is_instance_valid(player_v):
		return _fail("no player on Main")
	var player := player_v as Node3D
	var pcam := player.get("camera") as Camera3D

	# 1. The pose.
	var eye := pcam.global_position if pcam != null else player.global_position + Vector3(0.0, 1.6, 0.0)
	var fwd := -(pcam.global_basis.z if pcam != null else player.global_basis.z)
	var heading := fposmod(rad_to_deg(atan2(fwd.x, -fwd.z)), 360.0)
	print("realcam probe: player camera now at %.3f, %.3f, %.3f  heading %.2f deg (yaw %.2f deg)" % [
		eye.x, eye.y, eye.z, heading, -heading])
	var pose_arg := str(args.get("probe-pose", ""))
	if not pose_arg.is_empty():
		var parts := pose_arg.split(",")
		var okp := parts.size() == 4
		for s in parts:
			okp = okp and s.strip_edges().is_valid_float()
		if not okp:
			return _fail("--probe-pose wants x,y,z,heading_deg (four numbers), got '%s'" % pose_arg)
		var eye_up := eye.y - player.global_position.y
		eye = Vector3(float(parts[0]), float(parts[1]), float(parts[2]))
		heading = fposmod(float(parts[3]), 360.0)
		st["player_xf"] = player.global_transform
		player.global_position = Vector3(eye.x, eye.y - eye_up, eye.z)
		player.rotation.y = deg_to_rad(-heading)
		player.set("velocity", Vector3.ZERO)
	print("realcam probe: pose used  --probe-pose=%.3f,%.3f,%.3f,%.2f  (eye height; pitch 0, roll 0)" % [
		eye.x, eye.y, eye.z, heading])
	var pose_xf := Transform3D(Basis.from_euler(Vector3(0.0, deg_to_rad(-heading), 0.0)), eye)

	# 2. The clock: one time base, the site's own (SiteTime over Main's CelestialClock).
	var clock: Object = main.get("clock")
	if clock == null:
		return _fail("Main has no clock")
	var t_unix := float(CLOCK_START_UNIX + CLOCK_INTERVAL_S * frame_n)
	var abs_h := SiteTime.unix_to_site_abs(clock, t_unix)
	if not is_finite(abs_h):
		return _fail("could not convert Unix time %d to site hours" % int(t_unix))
	st["abs_h"] = float(main.call("get_absolute_hours"))
	st["time_scale"] = main.get("time_scale")
	main.set("time_scale", 0.0)
	main.call("set_absolute_hours", abs_h)
	var back := SiteTime.site_abs_to_unix(clock, abs_h)
	print("realcam probe: frame %d  UTC %sZ  site %s (zone %+.2f h)  round trip %.3f s" % [
		frame_n, Time.get_datetime_string_from_unix_time(int(t_unix)), SiteTime.format_abs(clock, abs_h),
		SiteTime.offset_at_local(clock, abs_h), back - t_unix])
	if main.has_method("push_camera_claim"):
		st["claimed"] = bool(main.call("push_camera_claim", CLAIM, {"hide_player_mesh": true}))

	# Wait for the weather of that day, the terrain around the pose and the sky.
	var ws: Node = tree.root.get_node_or_null("WeatherService")
	var waited := 0.0
	if ws != null:
		while waited < WEATHER_WAIT_S and not bool(ws.call("has_data")):
			await tree.create_timer(0.5).timeout
			waited += 0.5
	await tree.create_timer(SETTLE_S).timeout
	var drv: Node = main.get_node_or_null("CloudSky")
	if drv != null:
		drv.call("push_now")
	await _frames(tree, 10)
	print("realcam probe: weather data %s after %.1f s" % ["ready" if ws != null and bool(ws.call("has_data")) else "not ready", waited])

	# 3. The renders.
	var out_dir := "user://screenshots/realcam_probe"
	var label := str(args.get("shots-dir", ""))
	if not label.is_empty():
		out_dir = "user://screenshots/" + label.validate_filename()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	var wide_path := "%s/probe_wide_%dx%d_f%d.png" % [out_dir, WIDE_SIZE.x, WIDE_SIZE.y, frame_n]
	var img_path := "%s/probe_%dx%d_f%d.png" % [out_dir, IMG_SIZE.x, IMG_SIZE.y, frame_n]
	var cam_info := [
		[WIDE_SIZE, wide_path],
		[IMG_SIZE, img_path],
	]
	for ci in cam_info:
		var ci_size: Vector2i = ci[0]
		var ci_path: String = ci[1]
		var saved: bool = await _render(main, tree, pose_xf, ci_size, ci_path)
		print("realcam probe: render %dx%d, %.0f deg horizontal pinhole -> %s%s" % [
			ci_size.x, ci_size.y, HFOV_DEG, ProjectSettings.globalize_path(ci_path),
			"" if saved else "  (could not save)"])

	# 4. The real frame.
	var photo_size := IMG_SIZE
	var video := str(args.get("realcam-video", OS.get_environment("REALCAM_TEST_VIDEO")))
	if video.is_empty():
		print("realcam probe: no video given (--realcam-video or REALCAM_TEST_VIDEO), skipping the ffmpeg grab")
	elif not FileAccess.file_exists(video):
		print("realcam probe: the video file does not exist, skipping the ffmpeg grab")
	else:
		var ffmpeg := ClimelapseVideoEncoder.find_ffmpeg()
		if ffmpeg.is_empty():
			print("realcam probe: ffmpeg not found, skipping the grab")
		else:
			var fps := maxf(float(str(args.get("probe-video-fps", "25"))), 1.0)
			var photo_path := "%s/photo_f%d.png" % [out_dir, frame_n]
			var cmd_out: Array = []
			var code := OS.execute(ffmpeg, ["-y", "-loglevel", "error", "-ss", "%.3f" % (float(frame_n) / fps),
				"-i", video, "-frames:v", "1", ProjectSettings.globalize_path(photo_path)], cmd_out, true)
			if code == 0 and FileAccess.file_exists(photo_path):
				var pimg := Image.load_from_file(ProjectSettings.globalize_path(photo_path))
				if pimg != null:
					photo_size = Vector2i(pimg.get_width(), pimg.get_height())
				print("realcam probe: video frame (%.1f s in, %s) %dx%d -> %s" % [
					float(frame_n) / fps, video.get_file(), photo_size.x, photo_size.y,
					ProjectSettings.globalize_path(photo_path)])
			else:
				print("realcam probe: ffmpeg exit code %d, no frame grabbed" % code)
	var ps_arg := str(args.get("probe-photo-size", ""))
	if not ps_arg.is_empty():
		var ps := _parse_size(ps_arg)
		if ps == Vector2i.ZERO:
			return _fail("--probe-photo-size wants WxH, got '%s'" % ps_arg)
		photo_size = ps

	if pairs.is_empty():
		var msg := "rendered only; no --probe-pairs, so no fit"
		print("realcam probe: next: open the renders, click about 6 matching features in both images, write the JSON, re-run with --probe-pairs")
		return {"ok": true, "rms_pinhole": -1.0, "rms_equidistant": -1.0, "message": msg}

	# 5. Pick the sim pixels, then fit.
	var sim_size := WIDE_SIZE if str(args.get("probe-sim-image", "1080")) == "wide" else IMG_SIZE
	var picked := _pick_all(main, player, eye, pose_xf.basis, sim_size, pairs["sim"] as Array)
	if not bool(picked["ok"]):
		return _fail(str(picked["why"]))
	return _fit_report(pairs["photo"] as Array, picked["dirs"] as Array, photo_size)


# ---------------------------------------------------------------- render

func _render(main: Node, tree: SceneTree, xf: Transform3D, size: Vector2i, path: String) -> bool:
	var root_vp := tree.root.get_viewport()
	var svp := SubViewport.new()
	svp.name = "RealcamProbeViewport"
	svp.size = size
	svp.world_3d = root_vp.world_3d
	svp.own_world_3d = false
	svp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	svp.transparent_bg = false
	svp.msaa_3d = root_vp.msaa_3d
	svp.use_taa = root_vp.use_taa
	svp.screen_space_aa = root_vp.screen_space_aa
	svp.use_debanding = root_vp.use_debanding
	svp.positional_shadow_atlas_size = maxi(root_vp.positional_shadow_atlas_size, 4096)
	svp.mesh_lod_threshold = root_vp.mesh_lod_threshold
	var cam := Camera3D.new()
	cam.keep_aspect = Camera3D.KEEP_WIDTH  # fov is the HORIZONTAL angle
	cam.fov = HFOV_DEG
	cam.near = 0.05
	cam.far = 30000.0
	var pc := main.get_viewport().get_camera_3d()
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	svp.add_child(cam)
	main.add_child(svp)
	cam.global_transform = xf
	cam.current = true
	await _frames(tree, RENDER_SETTLE_FRAMES)
	await RenderingServer.frame_post_draw
	var img := svp.get_texture().get_image()
	var saved := img != null and img.save_png(ProjectSettings.globalize_path(path)) == OK
	svp.queue_free()
	return saved


# ---------------------------------------------------------------- pairs and picking

## {ok, why, photo: Array[Vector2], sim: Array[Vector2]}.
func _load_pairs(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "why": "file not found"}
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(path)) != OK:
		return {"ok": false, "why": "bad JSON (line %d: %s)" % [j.get_error_line(), j.get_error_message()]}
	if not (j.data is Dictionary):
		return {"ok": false, "why": "the top level must be {\"photo\": [...], \"sim\": [...]}"}
	var d: Dictionary = j.data
	var photo := _points(d.get("photo", null))
	var sim := _points(d.get("sim", null))
	if photo.is_empty() or sim.is_empty():
		return {"ok": false, "why": "\"photo\" and \"sim\" must each be a list of [u, v] numbers"}
	if photo.size() != sim.size():
		return {"ok": false, "why": "\"photo\" has %d points and \"sim\" has %d" % [photo.size(), sim.size()]}
	if photo.size() < 3:
		return {"ok": false, "why": "need at least 3 pairs (about 6 is better), got %d" % photo.size()}
	return {"ok": true, "why": "", "photo": photo, "sim": sim}


## [[u, v], ...] -> Array of Vector2; empty when the shape is wrong.
func _points(v: Variant) -> Array:
	var out: Array = []
	if not (v is Array):
		return out
	for e in v as Array:
		if not (e is Array) or (e as Array).size() != 2:
			return []
		var a: Variant = (e as Array)[0]
		var b: Variant = (e as Array)[1]
		if not ((a is float or a is int) and (b is float or b is int)):
			return []
		out.append(Vector2(float(a), float(b)))
	return out


## Each sim pixel -> a world point -> the world direction from the camera centre.
## {ok, why, dirs: Array[Vector3]}.
func _pick_all(main: Node, player: Node3D, centre: Vector3, basis: Basis, size: Vector2i, sim: Array) -> Dictionary:
	var space := main.get_viewport().world_3d.direct_space_state
	var loader := main.get_node_or_null("TerrainLoader")
	var exclude: Array[RID] = []
	if player is CollisionObject3D:
		exclude.append((player as CollisionObject3D).get_rid())
	var f_render := (float(size.x) * 0.5) / tan(deg_to_rad(HFOV_DEG) * 0.5)
	var dirs: Array = []
	var missed: Array = []
	for i in sim.size():
		var p: Vector2 = sim[i]
		var local := Vector3((p.x - (size.x - 1) * 0.5) / f_render, -(p.y - (size.y - 1) * 0.5) / f_render, -1.0)
		var d := (basis * local).normalized()
		var hit := _pick(space, loader, exclude, centre, d)
		if not bool(hit["ok"]):
			missed.append(i)
			print("realcam probe: sim pair %d at (%.1f, %.1f) hit nothing (sky, or off the map?)" % [i, p.x, p.y])
			continue
		var pos: Vector3 = hit["pos"]
		print("realcam probe: sim pair %d (%.1f, %.1f) -> %.1f m via %s at %.2f, %.2f, %.2f" % [
			i, p.x, p.y, centre.distance_to(pos), str(hit["via"]), pos.x, pos.y, pos.z])
		dirs.append((pos - centre).normalized())
	if not missed.is_empty():
		return {"ok": false, "why": "%d of %d sim pixels hit nothing (pairs %s); move those points onto ground or a structure" % [
			missed.size(), sim.size(), str(missed)]}
	return {"ok": true, "why": "", "dirs": dirs}


## The nearest of: the physics ray and the OSM roof march; if neither, a march along the
## heightfield (TerrainLoader.surface_height_at). {ok, pos, via}.
func _pick(space: PhysicsDirectSpaceState3D, loader: Node, exclude: Array[RID], origin: Vector3, dir: Vector3) -> Dictionary:
	var best_t := INF
	var pos := Vector3.ZERO
	var via := ""
	var q := PhysicsRayQueryParameters3D.create(origin, origin + dir * PICK_MAX_M)
	q.exclude = exclude
	var h := space.intersect_ray(q)
	if not h.is_empty():
		pos = h["position"]
		best_t = origin.distance_to(pos)
		via = "physics"
	if loader != null and loader.has_method("roof_ray"):
		var r: Variant = loader.call("roof_ray", origin, dir, ROOF_MAX_M)
		if r is Dictionary and bool((r as Dictionary).get("ok", false)) and (r as Dictionary).has("position"):
			var rp: Vector3 = (r as Dictionary)["position"]
			var rt := origin.distance_to(rp)
			if rt < best_t:
				best_t = rt
				pos = rp
				via = "roof"
	if is_finite(best_t):
		return {"ok": true, "pos": pos, "via": via}
	if loader != null and loader.has_method("surface_height_at"):
		var prev_t := 0.0
		var t := MARCH_STEP_M
		var prev_above := true
		while t <= PICK_MAX_M:
			var q3 := origin + dir * t
			var gy := float(loader.call("surface_height_at", q3.x, q3.z))
			if is_finite(gy):
				var above := q3.y >= gy
				if prev_above and not above:
					var lo := prev_t
					var hi := t
					for _i in 30:
						var mid := (lo + hi) * 0.5
						var qm := origin + dir * mid
						var gm := float(loader.call("surface_height_at", qm.x, qm.z))
						if qm.y >= gm:
							lo = mid
						else:
							hi = mid
					return {"ok": true, "pos": origin + dir * hi, "via": "heightfield"}
				prev_above = above
			prev_t = t
			t += MARCH_STEP_M
	return {"ok": false, "pos": Vector3.ZERO, "via": ""}


# ---------------------------------------------------------------- the fit

func _fit_report(photo: Array, dirs_w: Array, size: Vector2i) -> Dictionary:
	var chk := _horn_selfcheck()
	print("realcam probe: Horn self-check, largest angle error %.6f deg" % chk)
	if chk > 0.001:
		return _fail("the inline Horn solver is wrong (self-check %.4f deg); this is a bug in the probe" % chk)
	var cx := (size.x - 1) * 0.5
	var cy := (size.y - 1) * 0.5
	var corner_r := Vector2(cx, cy).length()
	print("realcam probe: fitting %d pairs on a %dx%d photo, principal point %.1f, %.1f" % [photo.size(), size.x, size.y, cx, cy])
	var fits: Array = []
	for m in 2:
		fits.append(_fit_model(m, photo, dirs_w, size))
	var order: Array = range(photo.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		return (photo[a] as Vector2).distance_to(Vector2(cx, cy)) < (photo[b] as Vector2).distance_to(Vector2(cx, cy)))
	for m in 2:
		var fit: Dictionary = fits[m]
		var f := float(fit["f"])
		var hfov := 0.0
		if m == MODEL_PINHOLE:
			hfov = rad_to_deg(2.0 * atan((size.x * 0.5) / f))
		else:
			hfov = rad_to_deg(2.0 * (size.x * 0.5) / f)
		var basis: Basis = fit["rot"]
		var ang := basis.get_euler(EULER_ORDER_YXZ)
		print("realcam probe: %s  f %.1f px  (horizontal fov %.1f deg)  RMS %.2f px  camera heading %.2f deg, pitch %.2f deg, roll %.2f deg" % [
			MODEL_NAMES[m], f, hfov, float(fit["rms"]), fposmod(-rad_to_deg(ang.y), 360.0), rad_to_deg(ang.x), -rad_to_deg(ang.z)])
	print("realcam probe: pair  photo u,v        radius px  pinhole err px (dx, dy)       equidistant err px (dx, dy)")
	for i in order:
		var p: Vector2 = photo[i]
		var pe: Vector2 = (fits[0]["res"] as Array)[i]
		var ee: Vector2 = (fits[1]["res"] as Array)[i]
		print("realcam probe: %3d  %7.1f,%7.1f  %8.1f  %8.2f (%7.2f,%7.2f)   %8.2f (%7.2f,%7.2f)" % [
			i, p.x, p.y, p.distance_to(Vector2(cx, cy)), pe.length(), pe.x, pe.y, ee.length(), ee.x, ee.y])
	# Centre = inside 35 % of the corner radius, edge = outside 65 %.
	var groups: Array = []
	for m in 2:
		var res: Array = fits[m]["res"]
		var sc := 0.0
		var nc := 0
		var se := 0.0
		var ne := 0
		for i in photo.size():
			var r := (photo[i] as Vector2).distance_to(Vector2(cx, cy))
			var e2 := (res[i] as Vector2).length_squared()
			if r <= 0.35 * corner_r:
				sc += e2
				nc += 1
			elif r >= 0.65 * corner_r:
				se += e2
				ne += 1
		groups.append({"centre": sqrt(sc / nc) if nc > 0 else -1.0, "edge": sqrt(se / ne) if ne > 0 else -1.0, "nc": nc, "ne": ne})
	var g0: Dictionary = groups[0]
	var g1: Dictionary = groups[1]
	var rms_p := float(fits[0]["rms"])
	var rms_e := float(fits[1]["rms"])
	print("realcam probe: pinhole RMS centre %.2f px (%d pairs), edge %.2f px (%d pairs); equidistant centre %.2f, edge %.2f" % [
		float(g0["centre"]), int(g0["nc"]), float(g0["edge"]), int(g0["ne"]), float(g1["centre"]), float(g1["edge"])])
	var msg := ""
	if int(g0["nc"]) == 0 or int(g0["ne"]) == 0:
		msg = "cannot decide: need pairs near the centre (within %.0f px) and near the edges (beyond %.0f px); pinhole RMS %.2f px, equidistant RMS %.2f px" % [
			0.35 * corner_r, 0.65 * corner_r, rms_p, rms_e]
	elif float(g0["edge"]) > 10.0 and float(g0["centre"]) < 2.0 and float(g1["edge"]) < 0.5 * float(g0["edge"]):
		msg = "decision: the lens model is justified (pinhole edge %.1f px against centre %.1f px, equidistant flattens the edge to %.1f px)" % [
			float(g0["edge"]), float(g0["centre"]), float(g1["edge"])]
	elif rms_p < 3.0 and float(g0["edge"]) < 4.0:
		msg = "decision: pinhole is enough (RMS %.2f px, edge %.2f px)" % [rms_p, float(g0["edge"])]
	else:
		msg = "decision: not clear-cut (pinhole RMS %.2f px with edge %.2f px and centre %.2f px; equidistant RMS %.2f px with edge %.2f px); check the pairs and the pose, then add pairs" % [
			rms_p, float(g0["edge"]), float(g0["centre"]), rms_e, float(g1["edge"])]
	print("realcam probe: %s" % msg)
	return {"ok": true, "rms_pinhole": rms_p, "rms_equidistant": rms_e, "message": msg,
		"f_pinhole": float(fits[0]["f"]), "f_equidistant": float(fits[1]["f"])}


## D(theta): the radius, in focal lengths, a ray `theta` off the axis lands at.
func _dfun(model: int, theta: float) -> float:
	if model == MODEL_PINHOLE:
		return tan(minf(theta, 1.5607))
	return theta


func _theta_of(model: int, r: float) -> float:
	if model == MODEL_PINHOLE:
		return atan(r)
	return r


## Photo pixel offset from the principal point -> unit direction in the GODOT camera frame
## (forward -Z, up +Y); built in the OpenCV frame (forward +Z, y down) and flipped.
func _unproject(model: int, f: float, du: float, dv: float) -> Vector3:
	var rho := sqrt(du * du + dv * dv)
	if rho < 1e-9:
		return Vector3(0.0, 0.0, -1.0)
	var th := _theta_of(model, rho / f)
	var s := sin(th)
	var x_cv := s * du / rho
	var y_cv := s * dv / rho
	var z_cv := cos(th)
	return Vector3(x_cv, -y_cv, -z_cv)


## OpenCV-frame direction -> pixel offset from the principal point.
func _project(model: int, f: float, cv: Vector3) -> Vector2:
	var rho := sqrt(cv.x * cv.x + cv.y * cv.y)
	if rho < 1e-12:
		return Vector2.ZERO
	var th := atan2(rho, cv.z)
	var k := f * _dfun(model, th) / rho
	return Vector2(cv.x * k, cv.y * k)


## Rotation + sum of squared pixel errors for one focal length.
func _eval(model: int, f: float, photo: Array, dirs_w: Array, size: Vector2i) -> Dictionary:
	var cx := (size.x - 1) * 0.5
	var cy := (size.y - 1) * 0.5
	var cams: Array = []
	for p: Vector2 in photo:
		cams.append(_unproject(model, f, p.x - cx, p.y - cy))
	var rot := _horn(cams, dirs_w)
	var inv := rot.inverse()
	var res: Array = []
	var cost := 0.0
	for i in photo.size():
		var v: Vector3 = inv * (dirs_w[i] as Vector3)
		var off := _project(model, f, Vector3(v.x, -v.y, -v.z))
		var e := Vector2(off.x + cx, off.y + cy) - (photo[i] as Vector2)
		res.append(e)
		cost += e.length_squared()
	return {"cost": cost, "rot": rot, "res": res}


## A coarse log scan for the bracket, then a golden-section search inside it.
func _fit_model(model: int, photo: Array, dirs_w: Array, size: Vector2i) -> Dictionary:
	var n_scan := 90
	var lo := log(F_MIN)
	var hi := log(F_MAX)
	var fs: Array = []
	var best_i := 0
	var best_c := INF
	for i in n_scan + 1:
		var f := exp(lo + (hi - lo) * float(i) / float(n_scan))
		fs.append(f)
		var c := float(_eval(model, f, photo, dirs_w, size)["cost"])
		if c < best_c:
			best_c = c
			best_i = i
	var a: float = fs[maxi(best_i - 1, 0)]
	var b: float = fs[mini(best_i + 1, n_scan)]
	var gr := (sqrt(5.0) - 1.0) * 0.5
	var c1 := b - gr * (b - a)
	var c2 := a + gr * (b - a)
	var f1 := float(_eval(model, c1, photo, dirs_w, size)["cost"])
	var f2 := float(_eval(model, c2, photo, dirs_w, size)["cost"])
	for _i in 100:
		if b - a < 1e-4:
			break
		if f1 < f2:
			b = c2
			c2 = c1
			f2 = f1
			c1 = b - gr * (b - a)
			f1 = float(_eval(model, c1, photo, dirs_w, size)["cost"])
		else:
			a = c1
			c1 = c2
			f1 = f2
			c2 = a + gr * (b - a)
			f2 = float(_eval(model, c2, photo, dirs_w, size)["cost"])
	var f_best := (a + b) * 0.5
	var fin := _eval(model, f_best, photo, dirs_w, size)
	fin["f"] = f_best
	fin["rms"] = sqrt(float(fin["cost"]) / float(photo.size()))
	return fin


## Horn's absolute orientation (quaternion form): the rotation that takes the unit vectors
## `a` onto `b` in the least-squares sense. Returned as a Basis.
func _horn(a: Array, b: Array) -> Basis:
	var sxx := 0.0
	var sxy := 0.0
	var sxz := 0.0
	var syx := 0.0
	var syy := 0.0
	var syz := 0.0
	var szx := 0.0
	var szy := 0.0
	var szz := 0.0
	for i in a.size():
		var p: Vector3 = a[i]
		var q: Vector3 = b[i]
		sxx += p.x * q.x
		sxy += p.x * q.y
		sxz += p.x * q.z
		syx += p.y * q.x
		syy += p.y * q.y
		syz += p.y * q.z
		szx += p.z * q.x
		szy += p.z * q.y
		szz += p.z * q.z
	var n: Array = [
		[sxx + syy + szz, syz - szy, szx - sxz, sxy - syx],
		[syz - szy, sxx - syy - szz, sxy + syx, szx + sxz],
		[szx - sxz, sxy + syx, -sxx + syy - szz, syz + szy],
		[sxy - syx, szx + sxz, syz + szy, -sxx - syy + szz],
	]
	var qv := _max_eigenvector(n)  # w, x, y, z
	var quat := Quaternion(qv[1], qv[2], qv[3], qv[0]).normalized()
	return Basis(quat)


## The eigenvector of the largest eigenvalue of a symmetric 4x4 (Jacobi rotations).
func _max_eigenvector(m: Array) -> Array:
	var a: Array = []
	var v: Array = []
	for i in 4:
		a.append((m[i] as Array).duplicate())
		var row: Array = [0.0, 0.0, 0.0, 0.0]
		row[i] = 1.0
		v.append(row)
	for _sweep in 60:
		var off := 0.0
		for p in 3:
			for q in range(p + 1, 4):
				off += float(a[p][q]) * float(a[p][q])
		if off < 1e-26:
			break
		for p in 3:
			for q in range(p + 1, 4):
				var apq := float(a[p][q])
				if absf(apq) < 1e-300:
					continue
				var theta := (float(a[q][q]) - float(a[p][p])) / (2.0 * apq)
				var t := (1.0 if theta >= 0.0 else -1.0) / (absf(theta) + sqrt(theta * theta + 1.0))
				var c := 1.0 / sqrt(t * t + 1.0)
				var s := t * c
				for k in 4:
					var akp := float(a[k][p])
					var akq := float(a[k][q])
					a[k][p] = c * akp - s * akq
					a[k][q] = s * akp + c * akq
				for k in 4:
					var apk := float(a[p][k])
					var aqk := float(a[q][k])
					a[p][k] = c * apk - s * aqk
					a[q][k] = s * apk + c * aqk
				for k in 4:
					var vkp := float(v[k][p])
					var vkq := float(v[k][q])
					v[k][p] = c * vkp - s * vkq
					v[k][q] = s * vkp + c * vkq
	var best := 0
	for i in range(1, 4):
		if float(a[i][i]) > float(a[best][best]):
			best = i
	return [float(v[0][best]), float(v[1][best]), float(v[2][best]), float(v[3][best])]


## Recover a known rotation from noiseless directions; returns the largest angle error (deg).
func _horn_selfcheck() -> float:
	var truth := Basis(Vector3(0.3, -0.5, 0.8).normalized(), 1.1)
	var rng := RandomNumberGenerator.new()
	rng.seed = 52
	var a: Array = []
	var b: Array = []
	for i in 8:
		var d := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)).normalized()
		a.append(d)
		b.append(truth * d)
	var got := _horn(a, b)
	var worst := 0.0
	for d: Vector3 in a:
		worst = maxf(worst, rad_to_deg((got * d).angle_to(truth * d)))
	return worst
