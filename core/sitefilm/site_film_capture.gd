class_name SiteFilmCapture
extends ClimelapseCapture
## Films the site report film (SiteFilm): in from space, a year over the house, x-ray, the site's
## numbers, sun and shade month by month, a power cut three ways. Runs like any video export (same
## progress, preview, cancel and hand-back of the world) and changes nothing in the world: the
## clock, the house's look, its lights, the plants and the grid are put back at the end.
## `film_ranges` ([[from, to], ...] film seconds) films only those parts, end to end.
## `film_stills` (seconds) writes only those frames as PNGs, for looking before filming.

const MAX_WAIT_S := 240.0
const SOLAR_SIZE_M := 80.0
const PLACE_W := 5.0
const PLACE_D := 3.0
const ORBIT_DEG_S := 1.35
const FOV := 42.0
const SETTLE_FULL := 8           ## engine frames a blended frame gets; its neighbours ease to and from it
const SETTLE_EASE_S := 0.5
const GROW_S := 3.0
const SCALE_SHARE := 0.7        ## the colours end here: a few bright spots would leave the rest blue
const SOLAR_LEAD_S := 1.2
const CUT_S := 2.8               ## the power fails this far into its chapter
const CUT_HOLD_S := 2.2          ## and the clock dwells there
const CUT_END_S := 5.0           ## the last word stands this long
const NIGHT_EXPOSURE := 1.7
const MOONLIGHT := 0.32         ## the film's own soft light after dark, moon or no moon

var _main: Node
var _loader: Node
var _line: Array = []
var _house_id := ""
var _house_rec: Dictionary = {}
var _house: Node3D
var _look := Vector3.ZERO
var _reach := 12.0            ## the subject's half size, m
var _from := {}               ## chapter id -> Vector2(start bearing, degrees higher); bearings run on from chapter to chapter
var _glass := false           ## the house is shown as glass
var _plants_block := false
var _pace := {}               ## chapter id -> SiteFilmBackup.pace table
var _trim: ShaderMaterial
var _lamps_off: Array = []     ## placed lights the film put out
var _moonlight: DirectionalLight3D
var _eyes: CameraAttributes   ## the camera eyes open at night
var _marker: Node3D
var _box := Rect2()
var _lat := 0.0
var _lon := 0.0
var _comp: SubViewport
var _bg: TextureRect
var _old: TextureRect         ## the solid house while it turns to glass
var _body: Node3D             ## the player's own body, left out of the film
var _hold: TextureRect        ## the last finished frame, over the picture while the next one is made of two
var _tint: ColorRect
var _canvas: SiteFilmCanvas
var _cam: Camera3D
var _sky: ClimelapseSkyDirector
var _rig: ClimelapseCameraRig
var _data := {}
var _runs := {}
var _overlay: SolarAccessOverlay
var _months: Array = []       ## SolarAccessResult by month, then the year's
var _month_shown := ""
var _on_chapter := ""
var _alt: Callable
var _land_t := 14.0
var _veg_hidden := false
var _grid0 := 1.0
var _grid_now := 1.0
var _cold_h := 0.0


func start_capture(loader: Node, opts_in: Dictionary, camera: ClimelapseCameraRig) -> void:
	if _active:
		return
	_opts = opts_in.duplicate(true)
	_opts.merge(SiteFilm.defaults(), false)
	_opts["width"] = int(_opts["width"]) & ~1
	_opts["height"] = int(_opts["height"]) & ~1
	_active = true
	_cancel = false
	_frac = 0.0
	_frames_done = 0
	_frames_total = 0
	_phase = "prepare"
	capture_started.emit()
	call_deferred("_run_film", loader, camera)


func get_preview_texture() -> Texture2D:
	return _comp.get_texture() if is_instance_valid(_comp) else null


# --- the run ------------------------------------------------------------------------------------

func _run_film(loader: Node, camera: ClimelapseCameraRig) -> void:
	_loader = loader
	_main = loader.get("_main")
	_rig = camera
	var tree := get_tree()
	if _main == null or _rig == null or not _rig.is_valid():
		_finish(false, "", I18n.t("No world or camera to film."))
		return
	var stills: Array = _opts.get("film_stills", [])
	var out_mp4 := ClimelapseExportOptions.output_path(_opts)
	DirAccess.make_dir_recursive_absolute(out_mp4.get_base_dir())
	var h0 := float(_main.call("get_absolute_hours"))
	var cc := tree.root.get_node_or_null("CursorController")
	if cc != null:
		cc.call("request_modal", "climelapse_capture")
	var year := int(_opts["film_year"])
	var sky_opts := _opts.duplicate()
	sky_opts.merge({"clouds": false, "star_trails": -1, "analemma": 0, "follow": "", "zoom_in": true, "zoom_seconds": 14.0,
		"start_abs": SiteFilm.year_hour(year, float(_opts["film_start_hour"]), 0.0), "timecode": false}, true)
	sky_opts["end_abs"] = float(sky_opts["start_abs"]) + 365.0 * 24.0
	sky_opts["hours_per_second"] = 24.0
	_sky = ClimelapseSkyDirector.new(sky_opts)
	_sky.begin(_main)
	var prev := {"sky": _sky}
	if not bool(_main.call("push_clock_claim", CLOCK_OWNER, _sky.clock_claim_values(), true)):
		_restore_world(_main, cc, prev)
		_finish(false, "", I18n.t("Something else is holding the clock."))
		return
	_alt = ClimelapseZoomStage.sun_altitude_fn(_main)
	_lat = float(_main.get("latitude"))
	_lon = float(_main.get("longitude"))
	_find_subject()
	_marker = _site_marker()
	_line = SiteFilm.timeline(_opts, _house_id != "")
	var fps := int(_opts["fps"])
	_frames_total = 0
	for k in int(round(SiteFilm.seconds(_line) * fps)):
		_frames_total += 1 if _filmed(float(k) / fps) else 0
	_prepare_words(year)
	var want := {}
	for c: Dictionary in _line:
		want[c["id"]] = false
		for k in int(float(c["dur"]) * 10.0) if stills.is_empty() else 0:
			want[c["id"]] = want[c["id"]] or _filmed(float(c["t0"]) + float(k) / 10.0)
	for sec: float in stills:
		want[_chapter_at(sec)["id"]] = true
	# The slow work first, with the world as it is.
	var why: String = await _prepare(want, year)
	if why != "" and not _cancel:
		push_warning("SiteFilm: " + why)
	var root_vp := tree.root.get_viewport()
	prev["root_disable_3d"] = root_vp.disable_3d
	var reason := ""
	var pipe := ClimelapseFramePipe.new()
	if not _cancel:
		root_vp.disable_3d = true
		_build_stage(root_vp)
		if stills.is_empty():
			reason = pipe.open(ClimelapseVideoEncoder.find_ffmpeg(), _opts, out_mp4)
		_phase = "capture"
		if _marker != null:
			_marker.visible = false
	if not _cancel and reason == "":
		if stills.is_empty():
			reason = await _film(pipe, sky_opts)
		else:
			await _shoot(stills, sky_opts, out_mp4.get_basename())
	var ok := reason == "" and not _cancel
	if stills.is_empty():
		if ok:
			_phase = "encode"
			var res: Dictionary = await pipe.close(tree)
			ok = bool(res.get("ok", false))
			reason = str(res.get("reason", ""))
		else:
			await pipe.abort(tree)
	var cancelled := _cancel
	_leave_chapter()
	_put_back()
	_restore_world(_main, cc, prev)
	_main.call("set_absolute_hours", h0)
	if _loader.has_method("_push_growth_year"):
		_loader.call("_push_growth_year")
	_finish(ok, out_mp4 if ok else "", I18n.t("Export cancelled.") if cancelled else reason)


func _chapter_at(sec: float) -> Dictionary:
	for c: Dictionary in _line:
		if sec < float(c["t0"]) + float(c["dur"]):
			return c
	return _line[-1]


func _find_subject() -> void:
	var at := SiteCentre.xz(_main)
	var best := INF
	for rec: Dictionary in _loader.call("placed_prop_records"):
		var bs: Variant = rec.get("building_spec", {})
		if not (bs is Dictionary) or not HouseSync.has_plan(bs) or bool(rec.get("packed", false)):
			continue
		var dist := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0))).distance_to(at)
		if dist < best and dist < 400.0:
			best = dist
			_house_id = str(rec.get("id", ""))
	if _house_id != "":
		_house_rec = (PlacedPropService.get_prop_record(_main, _house_id) as Dictionary).duplicate(true)
		_house = PlacedPropRuntime.find_by_prop_id(_main, _house_id) as Node3D
	var y := float(_loader.call("surface_height_at", at.x, at.y))
	_look = Vector3(at.x, y + 2.0, at.y)
	if _house != null:
		var box := AABB()
		var first := true
		for mi: MeshInstance3D in _house.find_children("*", "MeshInstance3D", true, false):
			if mi.name == "Mesh" or str(mi.name).begins_with("Mesh_S"):
				var b := mi.global_transform * mi.get_aabb()
				box = b if first else box.merge(b)
				first = false
		if not first:
			var c := box.get_center()
			_box = Rect2(box.position.x, box.position.z, box.size.x, box.size.z)
			_look = Vector3(c.x, lerpf(box.position.y, box.end.y, 0.4), c.z)
			_reach = clampf(Vector2(box.size.x, box.size.z).length() * 0.5, 8.0, 40.0)


func _prepare_words(year: int) -> void:
	_data = {"title": str(_opts["film_title"]), "subtitle": str(_opts["film_subtitle"]), "closing": str(_opts["film_closing"]),
		"year": year, "metric": UnitsPref.metric(), "look": _look}
	if str(_data["title"]).strip_edges() == "":
		_data["title"] = I18n.t("Site report")


# --- what is worked out before filming ---------------------------------------------------------------

func _prepare(want: Dictionary, year: int) -> String:
	var t0 := Time.get_ticks_msec()
	ModifierKeys.held_off = true
	if not RenderingServer.frame_pre_draw.is_connected(_clear_day_shadows):
		RenderingServer.frame_pre_draw.connect(_clear_day_shadows)
	_hide_player()
	_choose_side()
	var cut: bool = want.get("outage", false) or want.get("battery", false) or want.get("tandem", false)
	if _house_id != "" and (want.get("xray", false) or cut):
		_prepare_runs()
	if cut:
		_prepare_backup(year)
	if want.get("report", false):
		await _prepare_report()
	var bad := ""
	if want.get("solar", false) and not _cancel:
		bad = await _prepare_solar(year)
	print("SiteFilm: ready in %.1f s, film %.0f s, house %s" % [float(Time.get_ticks_msec() - t0) / 1000.0, SiteFilm.seconds(_line), _house_id != ""])
	return bad


## Where each chapter's slow turn starts and how high it stands. The camera never leaves the
## house: it swings on from the last chapter's bearing, the least it can for a clear look (plants
## and the neighbours' roofs count against). The three power cuts are filmed from one place, so
## only the backup differs.
func _choose_side() -> void:
	var spots: Array = [Vector3.ZERO, Vector3(_reach * 0.45, 0, 0), Vector3(-_reach * 0.45, 0, 0), Vector3(0, 0, _reach * 0.45), Vector3(0, 0, -_reach * 0.45)]
	var last := NAN
	var lift0 := 0.0
	for c: Dictionary in _line:
		var id := str(c["id"])
		if id == "space":
			continue
		var turn := deg_to_rad(ORBIT_DEG_S) * float(c["dur"])
		if id == "battery" or id == "tandem":
			_from[id] = Vector2(last, lift0)
			last += turn
			continue
		var f: Array = FRAMES[id]
		var best := INF
		for lift: float in ([0.0, 8.0, 16.0] if id != "solar" else [0.0]):
			for k in (24 if is_nan(last) else 5):
				var swing := deg_to_rad(15.0 if is_nan(last) else 13.0) * float(k)
				var az := swing if is_nan(last) else last + swing
				var score := lift * 0.12 + (0.0 if is_nan(last) else float(k) * 0.7)
				for j in 6:
					var eye := _orbit(az + maxf(turn, deg_to_rad(ORBIT_DEG_S) * 22.0) * float(j) / 5.0, float(f[0]) + lift, float(f[1]), 0.0, 0.0).origin
					for p: Vector3 in spots:
						if not (_loader.call("veg_block_between", eye, _look + p) as Dictionary).is_empty():
							score += 1.0
						var roof: Dictionary = _loader.call("roof_ray", eye, (_look + p - eye).normalized(), eye.distance_to(_look + p) - _reach * 0.9)
						if bool(roof.get("ok", false)):
							score += 1.0
				if score < best - 0.01:
					best = score
					_from[id] = Vector2(az, lift)
		lift0 = (_from[id] as Vector2).y
		last = (_from[id] as Vector2).x + turn
		print("SiteFilm: %s from %.0f degrees, %.0f higher, score %.1f" % [id, rad_to_deg((_from[id] as Vector2).x), lift0, best])


func _clear(from: Vector3) -> bool:
	return (_loader.call("veg_block_between", from, _look) as Dictionary).is_empty()


func _prepare_runs() -> void:
	var doc := HouseSpaces.house_doc(_main, _house_id)
	var spec: Dictionary = _house_rec["building_spec"]
	var est := (doc.get("runs", []) as Array).is_empty()
	if est:
		doc = HouseServices.plan_auto(_main, _house_id, doc.duplicate(true), spec.duplicate(true))["doc"]
	_runs = SiteFilmRuns.build(doc)
	var node: Node3D = _runs["node"]
	node.visible = false
	_main.add_child(node)
	node.global_transform = HouseSpaces.house_frame(_main, _house_rec)
	_data["runs"] = _runs["rows"]
	_data["run_stats"] = _runs["stats"]
	_data["runs_estimated"] = est
	var inner := HouseView.find_root(_house)
	var drop := inner.get_node_or_null("Interior/ServiceDrop") as HouseServiceDrop if inner != null else null
	if drop != null:
		SiteFilmRuns.add_service(_runs, spec, doc, drop.pole_foot())


func _prepare_backup(year: int) -> void:
	var ws := get_node_or_null("/root/WeatherService")
	var wk := {}
	if ws != null and bool(ws.call("has_full_year", _lat, _lon)):
		var series: Dictionary = ws.call("loaded_year_series")
		var temps: Variant = series.get("temperature_2m", null)
		if temps != null:
			wk = HouseOutageTest.coldest_week(PackedFloat32Array(temps))
	var out_c: PackedFloat32Array = wk.get("out_c", HouseOutageTest.estimate_week())
	var own := {}
	var gv := ServiceLocator.graph()
	var gid := str(_house_rec.get("power_group_id", ""))
	if gv != null and gid != "" and gv.has_method("house_power_now"):
		own = (gv.call("house_power_now", gid) as Dictionary).get("spec", {})
	_data["backup"] = SiteFilmBackup.run(own, out_c)
	_data["backup_note"] = ("Simulated on the coldest week on record here, with a sample house. Estimates." if not wk.is_empty()
		else "Simulated on a cold week, with a sample house. Estimates.") if own.is_empty() else "Simulated on this house's circuits and coldest week. Estimates."
	_cold_h = SiteFilm.month_hour(year, int(wk.get("month", 1)), 0.0, 0.0, 0.0) + (float(int(wk.get("day", 15)) - 15)) * 24.0


func _prepare_report() -> void:
	var ws := get_node_or_null("/root/WeatherService")
	var solar := _main.get_node_or_null("UILayer/SolarUI")
	var gv := ServiceLocator.graph()
	if ws == null or solar == null or gv == null:
		return
	var model: Object = gv.get("model")
	var clock: Object = _main.get("clock")
	var yr := int(clock.get("year"))
	var t0 := Time.get_ticks_msec()
	if not bool(ws.call("has_full_year", _lat, _lon)):
		ws.call("request_weather", _lat, _lon, int(ws.call("effective_year", yr)))
		while not _cancel and not bool(ws.call("has_full_year", _lat, _lon)) and Time.get_ticks_msec() - t0 < 60000:
			await get_tree().process_frame
	var covers := bool(ws.call("has_full_year", _lat, _lon))
	var sig := SiteReportBuilder.signature_for(_main, solar, model, yr, covers, bool(ws.call("is_generated_year", int(ws.call("effective_year", yr)))))
	var rep := SiteReportBuilder.load_cached(_lat, _lon, yr, sig)
	if rep == null:
		var b := SiteReportBuilder.new()
		add_child(b)
		var got: Array = []
		b.report_ready.connect(func(r: SiteReportData) -> void: got.append(r))
		b.start(_main, solar, model, yr, "", 0.0, 0.0)
		while got.is_empty() and not _cancel and Time.get_ticks_msec() - t0 < int(MAX_WAIT_S * 1000.0):
			await get_tree().process_frame
		if got.is_empty():
			b.cancel()
		else:
			rep = got[0]
		b.queue_free()
	if rep == null:
		return
	var c := SiteCentre.xz(_main)
	var soi := get_node_or_null("/root/SoiService")
	var radius := clampf(float(soi.call("radius_m")), 120.0, 1500.0) if soi != null else 300.0
	var sv := SiteHydroSurvey.survey(_loader, c, radius)
	_data["report"] = rep
	_data["ratings"] = SitePotential.assess(rep, SitePotential.hydro(sv, rep.precip_annual_mm), _loader.call("forest_census_within", c.x, c.y, radius))
	_data["sun_paths"] = _sun_paths()


func _sun_paths() -> Array:
	var out: Array = []
	var clock: Object = _main.get("clock")
	var r := _reach * 0.95
	var foot := Vector3(_look.x, _look.y - 1.0, _look.z)
	var south := _lat < 0.0
	for m: int in ([12, 3, 6] if south else [6, 3, 12]):
		var pts := PackedVector3Array()
		var h0 := SiteFilm.month_hour(int(_opts["film_year"]), m, 0.0, 0.0, 0.0) + 6.0 * 24.0
		for k in 289:
			var p: Dictionary = SolarPosition.get_position(_lat, _lon, float(clock.call("abs_hours_to_julian_day_utc", h0 + float(k) / 12.0)))
			if float(p["elevation_deg"]) > 0.0:
				pts.append(foot + SolarPosition.direction_from_horizon(float(p["azimuth_deg"]), float(p["elevation_deg"])) * r)
		out.append(pts)
	return out


## A place on this house or in its own yard, never on a neighbour's roof.
func _ours(p: Dictionary) -> bool:
	var at := Vector2(float(p["x"]) - _look.x, float(p["z"]) - _look.z)
	if _house == null:
		return true
	if bool(p["on_top"]):
		return _box.grow(1.5).has_point(Vector2(p["x"], p["z"]))
	return at.length() < _reach * 1.05


func _prepare_solar(year: int) -> String:
	_overlay = SolarAccessOverlay.new()
	_overlay.name = "SiteFilmSolar"
	_overlay.visible = false
	_main.add_child(_overlay)
	var at := Vector2(_look.x, _look.z)
	var size_m := clampf(_reach * 4.5, 60.0, 120.0)
	_overlay.set_area(Vector3(at.x, _look.y, at.y), size_m)
	var means := PackedFloat32Array()
	var top := 0.0
	for m in 13:
		_phase = "solar"
		var st := SolarAccessStudy.new()
		add_child(st)
		var got: Array = []
		st.finished.connect(func(r: SolarAccessResult) -> void: got.append(r))
		st.failed.connect(func(w: String) -> void: got.append(w))
		_main.call("set_absolute_hours", SiteFilm.month_hour(year, mini(m + 1, 12), 12.0, 12.0, 0.0))
		var o := {"period": "year" if m == 12 else "month", "month": mini(m + 1, 12), "size_m": size_m, "cell_m": 0.25 if size_m < 90.0 else 0.5,
			"accuracy": 1 if m == 12 else 0}
		var bad := st.start(_main, o, _overlay, at)
		var t0 := Time.get_ticks_msec()
		while bad == "" and got.is_empty() and not _cancel and Time.get_ticks_msec() - t0 < int(MAX_WAIT_S * 1000.0):
			await get_tree().process_frame
		if got.is_empty() or not (got[0] is SolarAccessResult):
			st.cancel()
			st.queue_free()
			return "the sun and shade study stopped: %s" % (bad if got.is_empty() else str(got[0]))
		st.queue_free()
		var r: SolarAccessResult = got[0]
		_months.append(r)
		if m == 12:
			break
		var sum := 0.0
		var cnt := 0
		for i in range(0, r.data.size(), 4):
			if r.data[i] >= 0.0:
				sum += r.data[i]
				cnt += 1
		means.append(sum / maxf(float(cnt), 1.0))
		top = maxf(top, r.top_of("energy"))
		print("SiteFilm: month %d, %.2f kWh/m2 a day on average, top %.1f, plan days %s" % [m + 1, means[-1], r.top_of("energy"), r.plan.get("days")])
	var y: SolarAccessResult = _months[12]
	var places: Array = []
	var days := float(SiteFilm.days_in(year))   # the study counts an average day
	for p: Dictionary in y.best_places(PLACE_W, PLACE_D, "any", 24):
		if places.size() == 3:
			break
		if not _ours(p):
			continue
		places.append({"energy": float(p["energy"]) * days, "access": p["access"], "roof": p["on_top"], "pos": Vector3(p["x"], p["y"], p["z"])})
	_data["solar"] = {"means": means, "top": top, "day_top": top * SCALE_SHARE, "year_scale": y.top_of("energy") * 0.92, "year_top": y.top_of("energy") * 0.92 * days, "places": places}
	_overlay.clear_data()
	return ""


# --- the picture ----------------------------------------------------------------------------------------

func _build_stage(root_vp: Viewport) -> void:
	var size := Vector2i(int(_opts["width"]), int(_opts["height"]))
	_comp = SubViewport.new()
	_comp.name = "SiteFilmPicture"
	_comp.size = size
	_comp.disable_3d = true
	_comp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_comp.msaa_2d = Viewport.MSAA_4X
	add_child(_comp)
	# drawn before the picture it is part of
	_svp = _make_viewport(root_vp, _opts)
	_svp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_comp.add_child(_svp)
	_cam = _rig.spawn_lock_camera(_svp)
	_cam.fov = FOV
	_bg = _picture()
	_old = _picture()
	_old.visible = false
	_tint = ColorRect.new()
	_tint.color = Color(SiteFilmCanvas.NIGHT, 0.0)
	_comp.add_child(_tint)
	_tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas = SiteFilmCanvas.new()
	_canvas.d = _data
	_comp.add_child(_canvas)
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_hold = _picture()
	_hold.visible = false
	_bg.texture = _svp.get_texture()


func _picture() -> TextureRect:
	var t := TextureRect.new()
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_SCALE
	_comp.add_child(t)
	t.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return t


## The camera `dist` subject sizes from the house, `el` degrees up, the house moved `aside` of
## half a picture to the left.
func _orbit(az: float, el: float, dist: float, aside: float, lower: float) -> Transform3D:
	var e := deg_to_rad(el)
	var r := dist * _reach
	var dir := Vector3(sin(az) * cos(e), sin(e), cos(az) * cos(e))
	var eye := _look + dir * r
	var floor_y := float(_loader.call("surface_height_at", eye.x, eye.z)) + 2.0
	eye.y = maxf(eye.y, floor_y)
	var right := Vector3.UP.cross(dir).normalized()
	var look := _look + right * (aside * r * tan(deg_to_rad(FOV) * 0.5) * 16.0 / 9.0) - Vector3.UP * (lower * r * tan(deg_to_rad(FOV) * 0.5))
	return Transform3D(Basis.IDENTITY, eye).looking_at(look, Vector3.UP)


## Where the camera is at film second `ft`: one slow turn through the whole film.
## [degrees up, distance in subject sizes, subject to the left, subject up].
const FRAMES := {"year": [33.0, 2.9, 0.0, 0.0], "xray": [38.0, 2.4, -0.26, 0.0], "report": [30.0, 3.2, 0.42, 0.0],
	"solar": [56.0, 3.35, 0.30, 0.24], "outage": [24.0, 3.3, 0.48, 0.30], "battery": [24.0, 3.3, 0.48, 0.30], "tandem": [24.0, 3.3, 0.48, 0.30], "end": [27.0, 3.2, 0.0, 0.0]}


func _pose(ft: float, c: Dictionary) -> Transform3D:
	var v := _view(ft, c)
	var i := _line.find(c)
	var run := ft - float(c["t0"])
	if i > 1 and run < SiteFilm.TRAVEL_S:   # still on the way from the last chapter's view, which turns on
		var was := _view(ft, _line[i - 1])
		var u := SiteFilm.ease5(run / SiteFilm.TRAVEL_S)
		for k in v.size():
			v[k] = lerpf(was[k], v[k], u)
	return _orbit(v[0], v[1], v[2], v[3], v[4])


## Chapter `c`'s own view at film second `ft`: [bearing, degrees up, distance, aside, lower].
func _view(ft: float, c: Dictionary) -> Array:
	var a: Array = FRAMES[c["id"]]
	var from: Vector2 = _from.get(c["id"], Vector2.ZERO)
	var run := maxf(ft - float(c["t0"]), 0.0)
	var turned := run
	if _line.find(c) == 1:  # the zoom comes to rest here, so the turn starts from still
		turned = run - 2.0 * (1.0 - exp(-run / 2.0))
	# a slow drift in keeps the held shots alive
	var near := 1.0 - 0.06 * SiteFilm.ramp(run, 0.0, float(c["dur"]))
	return [from.x + deg_to_rad(ORBIT_DEG_S) * turned, float(a[0]) + from.y, float(a[1]) * near, float(a[2]), float(a[3])]


# --- filming -----------------------------------------------------------------------------------------------

func _film(pipe: ClimelapseFramePipe, sky_opts: Dictionary) -> String:
	var fps := float(_opts["fps"])
	var settle := clampi(int(_opts.get("settle_frames", 2)), 2, 8)
	var i := 0
	for c: Dictionary in _line:
		var n := int(round(float(c["dur"]) * fps))
		if c["id"] == "space" and _filmed(0.0):
			var bad: String = await _space(c, n, fps, pipe, i, sky_opts)
			if bad != "" or _cancel:
				return bad
			i += n
			continue
		var any := false
		for k in n:
			any = any or _filmed(float(c["t0"]) + float(k) / fps)
		if not any:
			continue
		await _enter_chapter(c)
		var fresh := true
		for k in n:
			var ft := float(c["t0"]) + float(k) / fps
			if not _filmed(ft):
				fresh = true
				continue
			# the light needs a few engine frames to come to rest, and a step in how many is a step in the picture
			var came := clampf(float(k) / fps / SETTLE_EASE_S, 0.0, 1.0)
			var glass: bool = c["id"] == "xray"
			var rest := int(round(lerpf(settle, SETTLE_FULL, came if glass else (1.0 - came if _line.find(c) > 1 else 0.0))))
			await _show(ft, c, rest + (12 if fresh and (k > 0 or i == 0 or _line.find(c) <= 1) else 0))
			fresh = false
			if _cancel:
				return ""
			var bad2: String = await _take_frame(_comp.get_texture(), pipe, i)
			if bad2 != "":
				return bad2
			i += 1
			if i % 300 == 0:
				print("SiteFilm: %d of %d frames" % [i, _frames_total])
		_leave_chapter()
	return ""


## Is film second `ft` wanted?
func _filmed(ft: float) -> bool:
	var parts: Array = _opts.get("film_ranges", [])
	for p: Array in parts:
		if ft >= float(p[0]) - 0.0001 and ft < float(p[1]) - 0.0001:
			return true
	return parts.is_empty()


## One frame of the film, drawn. While the house turns to glass (or back) the same instant is
## drawn both ways and the one laid over the other.
func _show(ft: float, c: Dictionary, settle: int) -> void:
	var t := ft - float(c["t0"])
	var u := 0.0
	if c["id"] == "xray":
		u = SiteFilm.ramp(t, 0.5, 0.5 + SiteFilm.SWAP_S) * (1.0 - SiteFilm.ramp(t, float(c["dur"]) - SiteFilm.SWAP_S, float(c["dur"])))
	if u > 0.001 and u < 0.999:
		# whoever watches the export must not see the two halves flash past in turn
		_hold.texture = ImageTexture.create_from_image(_comp.get_texture().get_image())
		_hold.visible = true
		_old.visible = false
		_set_glass(false)
		_set_frame(ft, c)
		await _wait(SETTLE_FULL)
		_old.texture = ImageTexture.create_from_image(_svp.get_texture().get_image())
		_set_glass(true)
		_old.modulate.a = 1.0 - u
		_set_frame(ft, c)
		await _wait(SETTLE_FULL)
		_old.visible = true
		_hold.visible = false
		await _wait(1)
		return
	_old.visible = false
	_set_glass(u >= 0.5)
	_set_frame(ft, c)
	await _wait(settle)


func _wait(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw


func _open_zoom(c: Dictionary, sky_opts: Dictionary) -> bool:
	_land_t = float(c["t0"]) + float(c["dur"])
	var first_h := float(sky_opts["start_abs"])
	_sky.place_at(_main, first_h, 0.0)
	_stage = ClimelapseZoomStage.new()
	_stage.name = "ClimelapseZoomStage"
	_stage.set_clock(_main, sky_opts, first_h)
	_comp.add_child(_stage)
	_comp.move_child(_stage, 0)
	var y: Dictionary = _line[mini(_line.find(c) + 1, _line.size() - 1)]
	return _stage.setup(_main, _loader, _rig, {"xform": _pose(_land_t, y), "fov": FOV}, _svp.size, sky_opts, _svp, _cam)


func _space(c: Dictionary, n: int, fps: float, pipe: ClimelapseFramePipe, i0: int, sky_opts: Dictionary) -> String:
	if not _open_zoom(c, sky_opts):
		return I18n.t("The zoom from the globe could not be set up.")
	var warm := false
	for k in n:
		await _space_frame(float(k) / fps, fps, 2 if k > 0 else 16)
		if _stage.world_showing() and not warm:
			warm = true
			await _wait(16)
		if _cancel:
			return ""
		var bad: String = await _take_frame(_comp.get_texture(), pipe, i0 + k)
		if bad != "":
			return bad
	_close_zoom()
	return ""


func _space_frame(sec: float, fps: float, waits: int) -> void:
	var z: float = _stage.progress_at(sec)
	_sky.place_at(_main, _stage.hour_at(sec), sec - 14.0)
	if z < 1.0:
		_stage.pose(z)
	else:
		_stage.land()
		_cam.global_transform = _pose(_land_t, _line[1])
		_cam.fov = FOV
	_bg.texture = _stage.texture()
	if _stage.world_showing():
		_loader.call("_push_growth_year")
		_sky.place_shadows(_main, _cam)
		_sky.place_people(_main, _cam)
	_canvas.show_frame({"id": "space", "t": sec, "dur": 14.0, "film_t": sec, "zoom": z, "cam": _cam})
	var t0 := Time.get_ticks_msec()
	await get_tree().process_frame
	while not _cancel and Time.get_ticks_msec() - t0 < (GROUND_WAIT_MS if _stage.ground_loading() else ZOOM_WAIT_MS):
		await get_tree().process_frame
		if _stage.settled():
			break
	await _wait(waits)


func _close_zoom() -> void:
	if not is_instance_valid(_stage):
		return
	_stage.land()
	# the world's picture outlives the stage that filmed the way down
	_svp.get_parent().remove_child(_svp)
	_comp.add_child(_svp)
	_comp.move_child(_svp, 0)
	_svp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_bg.texture = _svp.get_texture()
	_stage.end()
	_stage.queue_free()
	_stage = null
	_cam.current = true
	_rig_camera()


func _rig_camera() -> void:
	_cam.near = _rig.near_plane
	_cam.far = _rig.far_plane
	_cam.environment = _rig.environment
	_cam.fov = FOV


func _shoot(stills: Array, sky_opts: Dictionary, base: String) -> void:
	_frames_total = stills.size()
	var k := 0
	for sec: float in stills:
		if _cancel:
			return
		var c := _chapter_at(sec)
		if c["id"] == "space":
			if not is_instance_valid(_stage):
				_leave_chapter()
				if not _open_zoom(c, sky_opts):
					return
			await _space_frame(sec - float(c["t0"]), 30.0, 24)
		else:
			_close_zoom()
			if _on_chapter != str(c["id"]):
				_leave_chapter()
				await _enter_chapter(c)
			await _show(sec, c, 50)
		_comp.get_texture().get_image().save_png("%s_%05.1f.png" % [base, sec])
		k += 1
		_frames_done = k
		_frac = float(k) / float(stills.size())
		capture_progress.emit(_frac)
	_close_zoom()


# --- chapters -----------------------------------------------------------------------------------------------

func _enter_chapter(c: Dictionary) -> void:
	_on_chapter = str(c["id"])
	match _on_chapter:
		"xray":
			_plants_block = false
			for j in 5:
				if not _clear(_pose(float(c["t0"]) + float(c["dur"]) * j / 4.0, c).origin):
					_plants_block = true
		"solar":
			_overlay.visible = _months.size() == 13
			_overlay.set_strength(0.0)
			_month_shown = ""
		"outage", "battery", "tandem":
			_grid0 = 1.0
	await get_tree().process_frame


func _leave_chapter() -> void:
	match _on_chapter:
		"xray":
			_set_glass(false)
			_show_runs(false)
		"solar":
			if is_instance_valid(_overlay):
				_overlay.visible = false
		"outage", "battery", "tandem":
			_grid(1.0)
			_house_dark(false)
			_show_runs(false)
	_on_chapter = ""


func _show_runs(on: bool) -> void:
	if _runs.has("node") and is_instance_valid(_runs["node"]):
		(_runs["node"] as Node3D).visible = on


## The house as glass with its insides showing, or as built. The rafters and beams under a
## vaulted ceiling would lie across everything, so what is higher than a door is left out.
func _set_glass(on: bool) -> void:
	if on == _glass or not is_instance_valid(_house):
		return
	_glass = on
	if on:
		HouseView.set_mode(_house, HouseCut.XRAY, -1)
		var root := HouseView.find_root(_house)
		if _trim == null:
			_trim = ShaderMaterial.new()
			_trim.shader = load("res://core/sitefilm/site_film_trim.gdshader")
		for mi: Node in root.get_node("Interior").get_children() if root != null else []:
			var names: Array = mi.get_meta("surfaces", [])
			if mi is MeshInstance3D and names.has("trim"):
				(mi as MeshInstance3D).set_surface_override_material(names.find("trim"), _trim)
	else:
		HouseView.clear(_house)
	_hide_plants(on and _plants_block)


func _hide_plants(on: bool) -> void:
	if on != _veg_hidden:
		_veg_hidden = on
		_loader.call("set_vegetation_hidden_transient", on)


func _grid(v: float) -> void:
	_grid_now = v
	RenderingServer.global_shader_parameter_set("grid_power", v)


func _house_dark(on: bool) -> void:
	if not is_instance_valid(_house):
		return
	if on:
		_house.set_meta(BuildingLightRig.POWER_DARK, true)
	elif _house.has_meta(BuildingLightRig.POWER_DARK):
		_house.remove_meta(BuildingLightRig.POWER_DARK)
	# the lights hung on and round the house go with it
	if on and _lamps_off.is_empty():
		var root := _main.get_node_or_null("PlacedLights")
		for n: Node in root.get_children() if root != null else []:
			if n is Node3D and (n as Node3D).visible and _near_house(n as Node3D):
				(n as Node3D).visible = false
				_lamps_off.append(n)
	elif not on:
		for n: Variant in _lamps_off:
			if is_instance_valid(n):
				(n as Node3D).visible = true
		_lamps_off.clear()


func _near_house(n: Node3D) -> bool:
	var spots: Array = [n]
	spots.append_array(n.find_children("*", "Light3D", true, false))
	for s: Node3D in spots:
		if Vector2(s.global_position.x - _look.x, s.global_position.z - _look.z).length() < _reach + 6.0:
			return true
	return false


func _set_frame(ft: float, c: Dictionary) -> void:
	var t := ft - float(c["t0"])
	var dur := float(c["dur"])
	var id := str(c["id"])
	var year := int(_opts["film_year"])
	var st := {"id": id, "t": t, "dur": dur, "film_t": ft, "cam": _cam}
	var h := _hour(id, t, dur, year)
	match id:
		"year":
			st["daylight"] = _daylight(h)
			st["date"] = (_main.get("clock") as Object).call("abs_hours_to_date", h)
		"xray":
			_xray_frame(t, dur, ft, st)
		"solar":
			_solar_frame(t, dur, st)
		"outage", "battery", "tandem":
			_backup_frame(id, t, dur, ft, st)
	st["abs_h"] = h
	var i := _line.find(c)
	if i > 1 and t < SiteFilm.GLIDE_S:       # the clock runs over from where the last chapter left it
		var p: Dictionary = _line[i - 1]
		h = SiteFilm.glide_hour(_hour(str(p["id"]), float(p["dur"]), float(p["dur"]), year), h, SiteFilm.smooth01(t / SiteFilm.GLIDE_S))
	_cam.global_transform = _pose(ft, c)
	_cam.fov = FOV
	_open_eyes(float(_alt.call(h)))
	_sky.place_at(_main, h, ft)
	_loader.call("_push_growth_year")
	_sky.place_shadows(_main, _cam)
	_sky.place_people(_main, _cam)
	if is_instance_valid(_body):
		_body.visible = false      # a camera change elsewhere shows it again
	_canvas.show_frame(st)


## The world's hour at second `t` of a chapter.
func _hour(id: String, t: float, dur: float, year: int) -> float:
	var end_of_year := SiteFilm.year_hour(year, float(_opts["film_start_hour"]), 1.0)
	match id:
		"year":
			return SiteFilm.year_hour(year, float(_opts["film_start_hour"]), t / dur)
		"xray":            # the year's last day goes on
			return end_of_year + 1.5 * t / dur
		"report":
			return SiteFilm.month_hour(year, 6, 9.0, 17.5, t / dur) + 6.0 * 24.0
		"solar":
			var x := (t - SOLAR_LEAD_S) / SiteFilm.SOLAR_MONTH_S
			if x < 12.0:
				return SiteFilm.solar_hour(year, x)
			return SiteFilm.glide_hour(SiteFilm.solar_hour(year, 12.0), SiteFilm.month_hour(year, 6, 12.5, 12.5, 0.0), SiteFilm.ramp(x, 12.0, 13.2))
		"outage", "battery", "tandem":
			return _cold_h + SiteFilmBackup.START_HOD + _run_hour(id, t, dur)
	var cut: Dictionary = {}
	for c: Dictionary in _line:
		if KINDS.has(str(c["id"])):
			cut = c
	if not cut.is_empty():     # dusk of the power cut's last day
		return _hour(str(cut["id"]), float(cut["dur"]), float(cut["dur"]), year) + 0.7 * t / dur
	return SiteFilm.month_hour(year, 12, 16.2, 17.0, t / dur) + 9.0 * 24.0


## A camera lets in more light after dark, as eyes do: the house stays readable at 3 am.
func _open_eyes(sun_deg: float) -> void:
	if _eyes == null:
		_eyes = _rig.attributes.duplicate() if _rig.attributes != null else CameraAttributesPractical.new()
		_cam.attributes = _eyes
	if _moonlight == null:
		_moonlight = DirectionalLight3D.new()
		_moonlight.name = "SiteFilmMoonlight"
		_moonlight.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
		_moonlight.light_color = Color(0.62, 0.74, 1.0)
		_moonlight.light_specular = 0.2
		_moonlight.shadow_enabled = false
		_moonlight.rotation_degrees = Vector3(-58.0, 35.0, 0.0)
		add_child(_moonlight)
	var dark := SiteFilm.ramp(-sun_deg, 1.0, 11.0)
	_moonlight.light_energy = MOONLIGHT * dark
	_moonlight.visible = dark > 0.0
	_eyes.exposure_multiplier = lerpf(1.0, NIGHT_EXPOSURE, dark) * (_rig.attributes.exposure_multiplier if _rig.attributes != null else 1.0)


## Sunrise and sunset (clock hours) on the day of `h`.
func _daylight(h: float) -> Vector2:
	var d0 := floorf(h / 24.0) * 24.0
	var up := 6.0
	var down := 18.0
	var was := float(_alt.call(d0)) > 0.0
	for k in range(1, 145):
		var x := float(k) / 6.0
		var now := float(_alt.call(d0 + x)) > 0.0
		if now and not was:
			up = x
		elif was and not now:
			down = x
		was = now
	return Vector2(up, down)


func _xray_frame(t: float, dur: float, ft: float, st: Dictionary) -> void:
	_show_runs(true)
	var rows: Array = _runs["rows"]
	var starts: Array = []
	var room := (dur - 9.5 - GROW_S) / maxf(float(rows.size() - 1), 1.0)
	var gone := 1.0 - SiteFilm.ramp(t, dur - 1.0, dur - 0.1)
	for i in rows.size():
		var at := 2.4 + minf(room, 3.0) * float(i)
		starts.append(at)
		# what has grown steps back while the next service grows, then all stand together, the wiring last
		var back := 0.0
		if i < rows.size() - 1:
			back = SiteFilm.ramp(t, at + GROW_S, at + GROW_S + 0.6) * lerpf(0.72, 0.0 if i > 0 else 0.35, SiteFilm.ramp(t, dur - 6.5, dur - 5.0))
		_run_look(str(rows[i]["id"]), SiteFilm.ramp(t, at, at + GROW_S), (1.0 - back) * gone, ft, 1.0, 1.0)
	_run_look("service", SiteFilm.ramp(t, 1.4, 2.8), gone, ft, 1.0, 1.0)
	st["starts"] = starts
	st["grow"] = GROW_S


func _run_look(id: String, reveal: float, strength: float, ft: float, flow: float, other: float) -> void:
	var m: ShaderMaterial = (_runs.get("mats", {}) as Dictionary).get(id)
	if m == null:
		return
	m.set_shader_parameter("reveal", reveal)
	m.set_shader_parameter("strength", strength)
	m.set_shader_parameter("film_t", ft)
	m.set_shader_parameter("flow", flow)
	m.set_shader_parameter("flow_other", other)


func _solar_frame(t: float, dur: float, st: Dictionary) -> void:
	var lead := SOLAR_LEAD_S
	var total_at := lead + 12.0 * SiteFilm.SOLAR_MONTH_S
	st["total_at"] = total_at
	st["total"] = t >= total_at
	var m := clampi(int((t - lead) / SiteFilm.SOLAR_MONTH_S), 0, 11)
	var mt := lead + float(m) * SiteFilm.SOLAR_MONTH_S
	st["month"] = m + 1
	st["month_t0"] = mt
	if _months.size() == 13:
		var fade := 1.0 - SiteFilm.ramp(t, dur - 0.7, dur)
		if t >= total_at:
			_show_months(11, 12, SiteFilm.ramp(t, total_at, total_at + 0.8))
		else:
			_show_months(maxi(m - 1, 0), m, SiteFilm.ramp(t, mt, mt + 0.5))
		_overlay.set_strength(0.80 * SiteFilm.ramp(t, 0.5, 1.8) * fade)


## Month `b`'s light on the ground, coming in over month `a`'s. Kept on one scale through the
## year; the year's own map (index 12) has its own.
func _show_months(a: int, b: int, u: float) -> void:
	var key := "%d>%d@%.3f" % [a, b, u]
	if key == _month_shown:
		return
	_month_shown = key
	var ra: SolarAccessResult = _months[a]
	var rb: SolarAccessResult = _months[b]
	var ta := float(_data["solar"]["day_top"])
	var tb := ta if b < 12 else float(_data["solar"]["year_scale"])
	var out := rb.data
	if u < 1.0 and a != b and ra.data.size() == rb.data.size():
		out = rb.data.duplicate()
		var ka := tb / ta * (1.0 - u)
		for i in range(0, out.size(), 4):
			if out[i] >= 0.0 and ra.data[i] >= 0.0:
				out[i] = ra.data[i] * ka + out[i] * u
	var tex := ImageTexture.create_from_image(Image.create_from_data(rb.n, rb.n, false, Image.FORMAT_RGBAF, out.to_byte_array()))
	_overlay._put(tex, rb.n, 0, tb)


## The hour of the power cut's run at second `t` of its chapter.
func _run_hour(id: String, t: float, dur: float) -> float:
	var out := SiteFilmBackup.OUT_FROM
	if t < CUT_S:
		return lerpf(4.2, out, SiteFilm.smooth01(t / CUT_S))
	if t < CUT_S + CUT_HOLD_S:
		return lerpf(out, out + 0.7, (t - CUT_S) / CUT_HOLD_S)
	var u := clampf((t - CUT_S - CUT_HOLD_S) / (dur - CUT_S - CUT_HOLD_S - CUT_END_S), 0.0, 1.0)
	if not _pace.has(id):
		_pace[id] = SiteFilmBackup.pace(_data["backup"][KINDS[id]]["gen"], out + 0.7, 77.0)
	return SiteFilmBackup.paced_hour(_pace[id], out + 0.7, 77.0, u)


const KINDS := {"outage": "none", "battery": "battery", "tandem": "tandem"}


func _backup_frame(id: String, t: float, dur: float, ft: float, st: Dictionary) -> void:
	var h := _run_hour(id, t, dur)
	st["run_h"] = h
	var up := SiteFilmBackup.grid_up(h)
	var lit := SiteFilmBackup.flag(_data["backup"][KINDS[id]]["on"], h)
	_grid(1.0 if up else 0.0)
	_house_dark(not lit)
	# the current in the real wires: from the pole while the grid is up, then only what is fed
	_show_runs(true)
	for g: String in (_runs.get("mats", {}) as Dictionary):
		_run_look(g, 0.0, 0.0, ft, 0.0, 0.0)
	var i := _line.find(_chapter_at(ft))
	var first := i < 1 or not KINDS.has(str(_line[i - 1]["id"]))
	var after := i >= _line.size() - 1 or not KINDS.has(str(_line[i + 1]["id"]))
	var s := (SiteFilm.ramp(t, 0.8, 2.0) if first else 1.0) * (1.0 - SiteFilm.ramp(t, dur - 0.9, dur) if after else 1.0)
	_run_look("service", 1.0, s, ft, 1.0 if up else 0.0, 0.0)
	_run_look("power", 1.0, s, ft, 1.0 if up or lit else 0.0, 1.0 if up else 0.0)


## The glowing post at the site's centre is a tool of the game, not a part of the place.
func _site_marker() -> Node3D:
	var soi := get_node_or_null("/root/SoiService")
	var m: Variant = soi.get("_marker") if soi != null else null
	if m is Node3D and is_instance_valid(m) and (m as Node3D).visible:
		return m
	return null


## The sky is held clear for the film, so the shadows are a clear day's too. SolarUI writes them from
## each day's own weather, and where the clock runs through days they flickered from frame to frame.
func _clear_day_shadows() -> void:
	var sun: Variant = _main.get("sun") if is_instance_valid(_main) else null
	if sun is DirectionalLight3D and is_instance_valid(sun):
		(sun as DirectionalLight3D).shadow_opacity = 1.0
		(sun as DirectionalLight3D).shadow_blur = 1.0


func _hide_player() -> void:
	var p := _main.get_node_or_null("Player")
	var b: Variant = p.get("character_model") if p != null else null
	if b is Node3D and (b as Node3D).visible:
		_body = b
		_body.visible = false


func _put_back() -> void:
	if RenderingServer.frame_pre_draw.is_connected(_clear_day_shadows):
		RenderingServer.frame_pre_draw.disconnect(_clear_day_shadows)
	ModifierKeys.held_off = false
	if is_instance_valid(_body):
		_body.visible = true
	_body = null
	if is_instance_valid(_marker):
		_marker.visible = true
	_hide_plants(false)
	if _runs.has("node") and is_instance_valid(_runs["node"]):
		(_runs["node"] as Node).queue_free()
	if is_instance_valid(_overlay):
		_overlay.queue_free()
	if is_instance_valid(_stage):
		_stage.end()
	_stage = null
	if is_instance_valid(_comp):
		_comp.queue_free()
	_comp = null
	_svp = null
	_months.clear()
	_pace.clear()
	_runs = {}
	_data = {}


func _exit_tree() -> void:
	if _active and _main != null and is_instance_valid(_main):
		_leave_chapter()
