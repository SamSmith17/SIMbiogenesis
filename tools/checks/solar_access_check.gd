extends RefCounted

## The sun and shade map on a real world, with REAL clicks (sandbox; at 720 too
## with -UserArgs @("--window-size=1280x720")):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/solar_access_check.gd -Label solar_access -Timeout 900
## The sun button opens the options and works nothing out; a click on the ground
## moves the area; Calculate; a roof's points stand at the roof, not under it,
## and get more light than the ground along the shaded wall; leaving buildings,
## trees or clouds out changes the light as it should; Cancel and finishing both
## leave the world as it was; hover, sunniest places, view from above, export,
## Esc. The last finished study is always one click away: after Options, a moved
## area, hidden colours, Cancel, and (from the world's own files) a new dock; its
## numbers, maps and places are in the Site Report. Shots under screenshots\solar_access\.

const NAME := "solaraccess"

var _fails: Array = []
var _n := 0
var _dir := ""
var _main: Node
var _ld: Node
var _tree: SceneTree
var _vp: Viewport
var _dock: Control


func _ok(cond: bool, what: String) -> bool:
	_n += 1
	print("%s %s: %s" % [NAME, "PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)
	return cond


func _frames(k: int) -> void:
	for _i in k:
		await _tree.process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	_vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _audit(where: String) -> void:
	await _frames(20)
	var res := UiAudit.run(_vp)
	var bad: Array = []
	for f in res.get("findings", []):
		if str(f).contains("solar") or str(f).contains("SolarAccess"):
			if str(f.get("severity", "")) == "error":
				bad.append("%s %s" % [f.get("kind"), str(f.get("path", f)).right(90)])
	_ok(bad.is_empty(), "%s: no layout errors in the dock %s" % [where, str(bad.slice(0, 4))])


## Presses a control the way a player does, scrolling it into view first.
func _press(id: String) -> bool:
	var c := _dock.find_child(id, true, false) as Control
	if c == null or not c.is_visible_in_tree():
		return _ok(false, "'%s' is there to click" % id)
	var sc := _dock.find_child("solar_scroll", true, false) as ScrollContainer
	if sc.is_ancestor_of(c):
		sc.ensure_control_visible(c)
		await _frames(3)
	await HarnessInput.click(_vp, HarnessInput.center_of(c))
	await _frames(3)
	return true


## Esc with the pointer off the buttons first: an open tooltip is a window in
## the keys' way.
func _escape() -> void:
	await HarnessInput.mouse_move(_vp, _vp.get_visible_rect().size * Vector2(0.5, 0.4))
	await _frames(4)
	await HarnessInput.key(_vp, KEY_ESCAPE)


func _run_study() -> SolarAccessResult:
	var st: SolarAccessStudy = _dock.call("study")
	var t := Time.get_ticks_msec()
	while st.is_running() and Time.get_ticks_msec() - t < 240000:
		await _tree.process_frame
	await _frames(2)
	while not _dock.call("places_ready"):
		await _tree.process_frame
	await _frames(2)
	return _dock.call("result") if st.result != null else null


## Runs with options laid over the base ones; the world's own state is left to
## the dock and study.
func _study_with(base: Dictionary, over: Dictionary) -> SolarAccessResult:
	for k in base:
		_dock.call("set_option", k, over.get(k, base[k]))
	_dock.call("start_now")
	var r := await _run_study()
	if r != null:
		print("%s: %s -> mean %.3f open %.3f, %d pictures %.1f s" % [NAME, over, r.stats["mean"], r.stats["open_level"],
			_dock.call("study").pictures, _dock.call("study").took_s])
	return r


## What a study touches in the world: render layers, draw distances, the
## seasons pushed to the plants, the player's camera mask.
func _world_print() -> Dictionary:
	var layers := 0
	var ranges := 0.0
	var k := 0
	for g in _main.find_children("*", "GeometryInstance3D", true, false):
		var gi := g as GeometryInstance3D
		if gi is SolarAccessOverlay or gi.get_parent() is SolarAccessOverlay:
			continue
		k += 1
		layers = (layers + int(gi.layers) % 999983) % 1000000007
		ranges += gi.visibility_range_end
	var cam := _vp.get_camera_3d()
	return {"layers": layers, "ranges": snappedf(ranges, 1.0), "count": k, "mask": cam.cull_mask if cam != null else 0}


func _same(a: Dictionary, b: Dictionary) -> bool:
	if a["count"] != b["count"]:
		print("%s: things came or went meanwhile (%d, %d); comparing the camera only" % [NAME, a["count"], b["count"]])
		return a["mask"] == b["mask"]
	return a == b


func _mean_over(r: SolarAccessResult, pts: Array, key: String) -> float:
	var s := 0.0
	var k := 0
	for p in pts:
		var d := r.sample_at(p.x, p.y)
		if not d.is_empty():
			s += float(d[key])
			k += 1
	return s / maxf(k, 1)


func run(main: Node, _harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	_vp = main.get_viewport()
	_ld = TerrainSurfaceQuery.find_terrain_loader(main)
	_dir = ProjectSettings.globalize_path("user://screenshots/solar_access")
	DirAccess.make_dir_recursive_absolute(_dir)
	main.set("day_time", 13.0)

	# The house nearest the marker that has a roof worth the name.
	var site := SiteCentre.xz(main)
	var poly := PackedVector2Array()
	var best := INF
	for b in _ld.call("get_osm_buildings"):
		var pts: PackedVector2Array = b.get("points", PackedVector2Array())
		if pts.size() < 4:
			continue
		var c := _centre(pts)
		if c.distance_to(site) < best:
			best = c.distance_to(site)
			poly = pts
	if not _ok(poly.size() >= 4, "a map building to study"):
		return _done()
	var mid := _centre(poly)
	var body := main.get_node("Player") as Node3D
	body.global_position = Vector3(mid.x, TerrainSurfaceQuery.ground_height_at(main, mid.x, mid.y + 30.0) + 0.3, mid.y + 30.0)
	await _frames(90)

	# --- the options come first
	var btn := main.get_node("UILayer").find_child("SolarShadingBtn", true, false) as Button
	if btn != null and btn.is_visible_in_tree():
		CursorController.call("request_tool_overlay", "check_cursor", Callable())
		await _frames(5)
		await HarnessInput.click(_vp, HarnessInput.center_of(btn))
		CursorController.call("release_tool_overlay", "check_cursor")
	else:
		print("%s: the sun button is folded away at this size; opened through Main" % NAME)
		main.call("open_solar_access")
	await _frames(20)
	_dock = main.get_node_or_null("UILayer/SolarAccessDock")
	if not _ok(_dock != null and _dock.visible, "the sun button opens the dock"):
		return _done()
	var st: SolarAccessStudy = _dock.call("study")
	_ok(not st.is_running() and _dock.get("step") == 0, "nothing is worked out before Calculate")
	_ok((_dock.find_child("sa_estimate", true, false) as Label).text.contains("points"), "the options say how long it will take")
	await _audit("options")
	await _shot("01_options")
	await HarnessInput.click(_vp, Vector2(_vp.get_visible_rect().size.x * 0.3, _vp.get_visible_rect().size.y * 0.6))
	await _frames(3)
	_ok((_dock.get("_pick") as Vector2).is_finite(), "a click on the ground puts the area there")
	await _press("sa_above_setup")
	await _frames(20)
	var spot0: Vector2 = _dock.get("_pick")
	var mid_s := _vp.get_visible_rect().size * Vector2(0.45, 0.5)
	await HarnessInput.drag(_vp, mid_s, mid_s + Vector2(90.0, 40.0))
	await _frames(3)
	_ok(_dock.get("_pick") == spot0, "a drag from above moves the view, not the area")
	await HarnessInput.click(_vp, mid_s)
	await _frames(3)
	_ok(_dock.get("_pick") != spot0, "a click from above moves the area")
	await _shot("01b_from_above")
	await _escape()
	await _frames(10)
	var was: bool = _dock.get("options")["clouds"]
	await _press("sa_clouds")
	_ok(_dock.get("options")["clouds"] != was, "a click on a shadow row switches it")
	await _press("sa_clouds")

	# --- work it out
	var base := {"size_m": 70.0, "cell_m": 0.5, "accuracy": 1, "period": "year", "buildings": true, "trees": true,
		"structures": true, "terrain": true, "clouds": true, "receiver": "surface", "sky": true, "lift_m": 0.0,
		"hour_from": 0, "hour_to": 24, "leaves": "season"}
	for k in base:
		_dock.call("set_option", k, base[k])
	_dock.call("set_spot", mid)
	await _frames(5)
	var before := _world_print()
	await _press("sa_go")
	_ok(st.is_running(), "Calculate starts it")
	while st.is_running() and st.state < SolarAccessStudy.LIGHT:
		await _tree.process_frame
	await _frames(40)
	await _shot("02_running")
	var r := await _run_study()
	if not _ok(r != null, "it finishes (%.1f s, %d pictures)" % [st.took_s, st.pictures]):
		return _done()
	await _frames(5)
	_ok(_same(before, _world_print()), "the world is as it was")
	print("%s: %s, stats %s" % [NAME, st.casters.counts, r.stats])
	await _audit("results")
	await _shot("03_results")

	# --- roofs: the complaint this tool was rebuilt for
	var roof: Array = []
	var off: Array = []
	var inner := Geometry2D.offset_polygon(poly, -1.2)
	var rp: PackedVector2Array = inner[0] if not inner.is_empty() else poly
	for i in r.n * r.n:
		var q := r.point_xz(i)
		if Geometry2D.is_point_in_polygon(q, rp):
			roof.append(q)
			var top := _drawn_top(q)
			if is_finite(top):
				off.append(absf(r.sample_at(q.x, q.y)["y"] - top))
	_ok(roof.size() > 50, "the roof has its own points (%d)" % roof.size())
	off.sort()
	_ok(off.size() > 50 and off[int(off.size() * 0.95)] < 0.1, "they stand on the roof that is drawn (middle %.2f m off, 19 in 20 within %.2f m)" % [
		off[off.size() / 2], off[int(off.size() * 0.95)]])
	# Ground within 2 m of the wall on the side away from the sun.
	var away := -1.0 if float(main.get("latitude")) > 0.0 else 1.0
	var shade: Array = []
	var ring := Geometry2D.offset_polygon(poly, 1.0)
	var ring2 := Geometry2D.offset_polygon(poly, 2.4)
	for i in r.n * r.n:
		var q := r.point_xz(i)
		if Geometry2D.is_point_in_polygon(q, ring2[0]) and not Geometry2D.is_point_in_polygon(q, ring[0]):
			var s := r.sample_at(q.x, q.y)
			# The wall is toward the sun from here.
			if not s.is_empty() and s["over_m"] < 1.0 and Geometry2D.is_point_in_polygon(q + Vector2(0.0, -away * 3.0), poly):
				shade.append(q)
	var lit := _mean_over(r, roof, "energy")
	var dim := _mean_over(r, shade, "energy")
	var open := float(r.stats["open_level"])
	print("%s: roof %.2f, shaded strip %.2f (%d points), open ground %.2f kWh/m2 a day" % [NAME, lit, dim, shade.size(), open])
	_ok(lit > open * 0.6, "the roof is in the sun (%.0f %% of open ground)" % (100.0 * lit / open))
	_ok(shade.size() > 5 and dim < lit * 0.75, "the ground along the shaded wall gets much less")
	_ok(_mean_over(r, shade, "hours") < _mean_over(r, roof, "hours") * 0.6, "and far fewer hours of sun")

	# --- what the dock shows
	var cam := _vp.get_camera_3d()
	await _press("sa_above")
	await _frames(40)
	_ok(_vp.get_camera_3d() != cam, "Look from above moves the view")
	await _shot("04_from_above")
	var mid3 := Vector3(mid.x, r.sample_at(mid.x, mid.y)["y"], mid.y)
	await HarnessInput.mouse_move(_vp, _vp.get_camera_3d().unproject_position(mid3))
	await _frames(30)
	var words := (_dock.find_child("sa_under", true, false) as Label).text
	_ok(words.contains("above the ground"), "pointing at the roof reads the roof (%s)" % words)
	var places: Array = _dock.call("places")
	_ok(not places.is_empty(), "it names the sunniest places")
	for p in places:
		print("%s: place %s" % [NAME, p])
	if not places.is_empty():
		_ok(float(places[0]["energy"]) >= float(r.stats["mean"]), "the first beats the average")
		await _press("sa_look_0")
		await _frames(30)
		await _shot("05_best_place")
	await _press("sa_hide_trees")
	await _frames(30)
	await _shot("06_trees_hidden")
	await _press("sa_hide_trees")
	var d0 := DirAccess.get_directories_at("user://solar_access") if DirAccess.dir_exists_absolute("user://solar_access") else PackedStringArray()
	await _press("sa_export")
	await _frames(10)
	var d1 := DirAccess.get_directories_at("user://solar_access")
	_ok(d1.size() == d0.size() + 1 and DirAccess.get_files_at("user://solar_access/" + d1[-1]).size() >= 5, "Export writes the files")
	await _escape()
	await _frames(10)
	_ok(_dock.visible and _vp.get_camera_3d() == cam, "Esc comes back from above and keeps the dock")

	# --- what is counted matters
	await _press("sa_change")
	_ok(_dock.get("step") == 0 and _dock.call("result") == r, "Options keeps the results")
	await _way_back(r, mid)
	st = _dock.call("study")
	await _press("sa_change")
	var quick := base.duplicate()
	quick["accuracy"] = 0
	var all := await _study_with(quick, {})
	var nb := await _study_with(quick, {"buildings": false})
	var nt := await _study_with(quick, {"trees": false})
	var nc := await _study_with(quick, {"clouds": false})
	if _ok(all != null and nb != null and nt != null and nc != null, "four more studies"):
		_ok(absf(_mean_over(all, roof, "energy") - lit) < lit * 0.08, "Quick agrees with Normal on the roof")
		_ok(_mean_over(nb, shade, "energy") > _mean_over(all, shade, "energy") * 1.3, "without buildings the shaded strip is lit")
		_ok(_mean_over(nb, roof, "over_m") > 2.0, "its roof is still measured, it just casts nothing")
		_ok(float(nt.stats["access_mean"]) >= float(all.stats["access_mean"]) - 0.002, "without trees there is no less light (%.3f, %.3f)" % [
			all.stats["access_mean"], nt.stats["access_mean"]])
		_ok(float(nc.stats["open_level"]) > float(all.stats["open_level"]) * 1.15, "a clear sky every day gives more")

	await _chimney(quick, mid)

	# --- cancel and clear
	before = _world_print()
	await _press("sa_change")
	await _press("sa_go")
	while st.is_running() and st.state < SolarAccessStudy.LIGHT:
		await _tree.process_frame
	await _frames(10)
	await _press("sa_cancel")
	await _frames(10)
	_ok(not st.is_running() and _dock.get("step") == 0, "Cancel goes back to the options")
	_ok(_same(before, _world_print()), "and the world is as it was")
	await _escape()
	await _frames(10)
	_ok(not _dock.visible, "Esc closes the dock")
	_ok(not (_dock.call("overlay") as Node3D).visible, "and the outline goes with it")
	return _done()


## Every way out of the results has a way back, and the Site Report has them.
func _way_back(r: SolarAccessResult, mid: Vector2) -> void:
	await _shot("08_options_with_a_way_back")
	await _audit("options after a study")
	await _press("sa_back")
	_ok(_dock.get("step") == 2 and _dock.call("result") == r, "Back to the last results, from the options")
	await _press("sa_change")
	_dock.call("set_spot", mid + Vector2(60.0, 0.0))
	await _frames(5)
	_ok(_dock.call("result") == r and not _dock.get("_map_on"), "a moved area takes the colours off and keeps the study")
	await _press("sa_back")
	await _frames(5)
	_ok(_dock.get("step") == 2 and _dock.get("_map_on"), "and back it is, colours and all")
	await _press("sa_colours")
	_ok(_dock.get("step") == 2 and not (_dock.call("overlay") as Node3D).visible, "Hide colours stays on the results")
	await _press("sa_colours")
	_ok((_dock.call("overlay") as Node3D).visible, "and shows them again")
	await _press("sa_change")
	await _press("sa_go")
	await _frames(30)
	await _press("sa_cancel")
	await _press("sa_back")
	_ok(_dock.get("step") == 2 and _dock.call("result") == r, "a cancelled study does not cost the last one")
	await _escape()
	await _frames(10)

	# A new session: nothing of the dock is left but the world's files.
	while int(_dock.get("_save_task")) >= 0:
		await _tree.process_frame
	for x in [_dock.call("study"), _dock.call("overlay"), _dock.call("view"), _dock]:
		(x as Node).free()
	_main.set("_solar_access_dock", null)
	await _frames(3)
	var rep: Dictionary = _main.call("solar_access_report")
	_ok(not rep.is_empty() and absf(float(rep["stats"]["mean"]) - float(r.stats["mean"])) < 1e-6, "the study is kept with the world")

	var tl := _main.get_node("UILayer").find_child("TimelineUI", true, false)
	tl.call("_on_site_report_pressed")
	var panel: Control = tl.get("_site_report_panel")
	var t := Time.get_ticks_msec()
	while (panel.get("_data") == null or (panel.get("_progress_overlay") as Control).visible) and Time.get_ticks_msec() - t < 90000:
		await _tree.process_frame
	await _frames(20)
	var card := panel.find_child("SunShadeCard", true, false) as Control
	_ok(card != null and card.is_visible_in_tree(), "the Site Report has the study")
	var pics := true
	for l in SolarAccessResult.LAYERS:
		pics = pics and (panel.find_child("sun_map_%s" % l, true, false) as TextureRect).texture != null
	_ok(pics, "with its three maps")
	var sc := panel.get("_scroll") as ScrollContainer
	sc.scroll_vertical = int(card.position.y)
	await _frames(5)
	var bars := panel.find_child("sun_bands", true, false) as Control
	await HarnessInput.mouse_move(_vp, HarnessInput.center_of(bars))
	await _frames(5)
	_ok(int(panel.call("_hover_of", bars)) >= 4, "pointing at a bar reads it")
	await _shot("09_site_report")
	var bad: Array = []
	for f in UiAudit.run(_vp).get("findings", []):
		if str(f.get("severity", "")) == "error":
			bad.append("%s %s" % [f.get("kind"), str(f.get("path", f)).right(90)])
	_ok(bad.is_empty(), "no layout errors in the report %s" % str(bad.slice(0, 4)))
	var go := panel.find_child("sun_open", true, false) as Control
	sc.ensure_control_visible(go)
	await _frames(3)
	await HarnessInput.click(_vp, HarnessInput.center_of(go))
	await _frames(20)
	_dock = _main.get_node_or_null("UILayer/SolarAccessDock")
	var again: SolarAccessResult = _dock.call("result") if _dock != null else null
	_ok(not panel.visible and _dock != null and _dock.visible and _dock.get("step") == 2, "Show on the site opens the results")
	_ok(again != null and again != r and again.data == r.data, "the same map, read back from the world")
	_ok((_dock.call("places") as Array).size() == (rep["places"] as Array).size() and not (_dock.call("places") as Array).is_empty(), "and the same places")
	await _shot("10_read_back")


## The highest drawn building surface over a point, off the meshes' triangles.
var _tris: Array = []

func _drawn_top(q: Vector2) -> float:
	if _tris.is_empty():
		for m in _ld.get_parent().find_children("*", "MeshInstance3D", true, false) + _main.get_node("Terrain").find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mi.mesh != null and str(_main.get_path_to(mi)).contains("/Buildings") and mi.is_visible_in_tree():
				_tris.append([mi.mesh.generate_triangle_mesh(), mi.global_transform.affine_inverse(), mi.global_transform])
	var top := -INF
	for t in _tris:
		var hit: Dictionary = t[0].intersect_ray(t[1] * Vector3(q.x, 5000.0, q.y), t[1].basis * Vector3.DOWN)
		if not hit.is_empty():
			top = maxf(top, (t[2] * (hit["position"] as Vector3)).y)
	return top


## A chimney on the same roof stands out of it and shades it. `apply_building_style`
## is the house designer's own call; the house is put back after.
func _chimney(base: Dictionary, mid: Vector2) -> void:
	var idx := int((_ld.call("pick_building_at_world", mid.x, mid.y) as Dictionary).get("building_idx", -1))
	var old: Dictionary = (_ld.call("get_building_style", idx) as Dictionary).duplicate(true)
	var o := base.duplicate()
	o["cell_m"] = 0.25
	o["size_m"] = 30.0
	var bare := old.duplicate(true)
	bare["chimney"] = false
	var stack := old.duplicate(true)
	stack["chimney"] = true
	_ld.call("apply_building_style", idx, bare)
	await _frames(20)
	var a := await _study_with(o, {})
	_ld.call("apply_building_style", idx, stack)
	await _frames(20)
	var b := await _study_with(o, {})
	if _ok(a != null and b != null, "the roof with and without a chimney"):
		var up: Array = []
		for i in a.n * a.n:
			if b.data[i * 4 + 3] - a.data[i * 4 + 3] > 0.4:
				up.append(b.point_xz(i))
		_ok(up.size() > 3, "the chimney is a surface of its own (%d points)" % up.size())
		if not up.is_empty():
			var c := _centre(PackedVector2Array(up))
			var lost := 0.0
			for i in a.n * a.n:
				if a.point_xz(i).distance_to(c) < 3.0 and absf(b.data[i * 4 + 3] - a.data[i * 4 + 3]) < 0.02 and b.data[i * 4 + 3] - a.data[i * 4 + 3] > -0.02:
					lost = maxf(lost, (a.data[i * 4] - b.data[i * 4]) / maxf(a.data[i * 4], 0.01))
			_ok(lost > 0.1, "and shades the roof beside it (the worst point loses %.0f %%)" % (lost * 100.0))
			var above := Camera3D.new()
			_main.add_child(above)
			above.look_at_from_position(Vector3(c.x + 9.0, float(b.sample_at(c.x, c.y)["y"]) + 12.0, c.y + 11.0), Vector3(c.x, float(b.sample_at(c.x, c.y)["y"]), c.y))
			_main.call("push_camera_claim", "chimney_look", {"camera_id": above.get_instance_id()}, false)
			await _frames(30)
			await _shot("07_chimney")
			_main.call("pop_camera_claim", "chimney_look")
			above.queue_free()
	_ld.call("apply_building_style", idx, old)
	await _frames(20)
	for k in base:
		_dock.call("set_option", k, base[k])


func _centre(pts: PackedVector2Array) -> Vector2:
	var c := Vector2.ZERO
	for p in pts:
		c += p
	return c / pts.size()


func _done() -> Dictionary:
	for f in _fails:
		print("%s: failed: %s" % [NAME, f])
	return {"ok": _fails.is_empty(), "passed": _n - _fails.size(), "failed": _fails.size()}
