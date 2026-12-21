extends RefCounted

## Ruins phase 6, disasters and marks (F-045) on a real world (sandbox):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/ruins_damage_check.gd -Label ruins_damage -Timeout 1800
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/ruins_damage_check.gd -Label ruins_damage_mv -Timeout 1800
##   - a tornado, a fire and a flood added through the Ruins panel's "Add a past
##     disaster" (its own add_past, the buttons' path), dated a year ahead;
##   - before that year the houses are whole and nothing is built; after it the
##     houses on the track carry its damage, and only the blocks they stand in
##     are built again; scrubbing back makes them whole again;
##   - the world's file is written and read back with its fields (a reload);
##   - turning extreme weather off keeps the marks;
##   - with "Disasters leave marks" on, a tornado event the clock has passed is
##     recorded by itself as a field keyed by its id, and goes with the event;
##   - placed builds are untouched; the worst frame the runtime caused, GPU cost;
##   - pictures before / after (street and air) under screenshots\<label>\.

var _fails: Array = []
var _dir := "user://screenshots/ruins_damage"
var _tree: SceneTree
var _main: Node
var _cam: Camera3D
var _frame_max := 0.0


func _ok(cond: bool, what: String) -> void:
	print("ruins-damage %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func run(main: Node, harness: Node) -> Dictionary:
	_tree = main.get_tree()
	_main = main
	if harness != null and "shots_dir" in harness and not str(harness.get("shots_dir")).is_empty():
		var sd := str(harness.get("shots_dir"))
		_dir = sd if sd.begins_with("user://") else "user://screenshots/%s" % sd
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var loader: Node = main.get_node_or_null("TerrainLoader")
	if loader == null:
		_ok(false, "TerrainLoader is up")
		return {"ok": false, "failures": _fails}
	main.set("time_scale", 0.0)
	main.set("day_time", 13.0)
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	for n in main.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	var player := main.get_node_or_null("Player") as Node3D
	if player != null:
		player.process_mode = Node.PROCESS_MODE_DISABLED
	_cam = Camera3D.new()
	_cam.far = 6000.0
	_cam.fov = 60.0
	main.add_child(_cam)
	main.call("push_camera_claim", "ruins_damage", {"camera_id": _cam.get_instance_id(), "hide_player_mesh": true})
	loader.call("set_vegetation_hidden_transient", true)

	var ruins: RuinRuntime = loader.call("ruins")
	var layer := ruins.layer
	var saved0 := layer.serialize()
	layer.replace_with({"world": {}})
	await _settle(ruins)
	var props0 := _props_sig(loader)
	var house := _house(loader)
	_ok(not house.is_empty(), "found a street (%s)" % house.get("tag", "none"))
	if house.is_empty():
		return {"ok": false, "failures": _fails}
	var c: Vector2 = house["block_c"]
	var h0 := float(main.call("get_absolute_hours"))
	var y0 := floorf(ruins.now_y())

	# ---- the panel, as its buttons use it ------------------------------------
	var panel: VBoxContainer = load("res://scenes/ui/ruins_panel.gd").new()
	main.add_child(panel)
	panel.call("bind", loader)
	panel.visible = false
	var kind: OptionButton = panel.find_child("ruins_past_kind", true, false)
	var year: SpinBox = panel.find_child("ruins_past_year", true, false)
	var note: Label = panel.find_child("ruins_past_note", true, false)
	_ok(kind != null and year != null and note != null and note.text.contains("Damage is a rough illustration, not a prediction."),
		"the panel has Add a past disaster and its line")
	year.value = y0 + 1.0
	(panel.find_child("ruins_past_width", true, false) as SpinBox).value = 220.0
	(panel.find_child("ruins_past_heading", true, false) as SpinBox).value = 90.0
	(panel.find_child("ruins_past_strength", true, false) as HSlider).value = 0.8
	_frame_max = 0.0
	await _wait(3.0)
	print("ruins-damage: three idle seconds (the world alone), worst frame %.1f ms" % _frame_max)
	_frame_max = 0.0
	var t_id := str(panel.call("add_past", "tornado", c))
	await _settle(ruins)
	_ok(not t_id.is_empty() and not layer.field_of(t_id).is_empty(), "a tornado was added (%s)" % t_id)
	var hit := ruins.field_hits(t_id)
	_ok(hit.size() > 0, "houses on the track were found (%d)" % hit.size())
	_ok(layer.field_recs.is_empty(), "before its year nothing is marked")
	print("ruins-damage: adding the tornado and finding its houses, worst frame %.1f ms" % _frame_max)
	var tag := _hit_tag(hit, house)
	_aim(c, house)
	await _wait(2.0)
	var before := await _grab("01_before")
	await _air(c, "01b_before_air")
	var ids0 := _ids(loader)
	var nb0 := ruins.blocks_rebuilt

	# ---- after its year -------------------------------------------------------
	main.call("set_absolute_hours", h0 + 731.0 * 24.0)
	await _settle(ruins)
	print("ruins-damage: two years on (the world's own catch-up included), worst frame %.1f ms" % _frame_max)
	_frame_max = 0.0
	ruins.worst_step_ms = 0.0
	main.call("set_absolute_hours", h0 + 731.0 * 24.0 + 1.0)
	await _settle(ruins)
	print("ruins-damage: an hour on (no marks change), worst frame %.1f ms" % _frame_max)
	_ok(layer.field_recs.size() == hit.size(), "after its year every struck house is marked (%d)" % layer.field_recs.size())
	var own := layer.own_for(tag, _centre_of(tag))
	_ok(float(own.get("wind", 0.0)) > 0.4 and _near(float(own.get("damage_y", 0.0)), y0 + 1.0, 0.01), "a house on the track: %s" % str(own))
	var ids1 := _ids(loader)
	var rebuilt := 0
	var kept := 0
	for k: String in ids1:
		if ids0.get(k, -1) != ids1[k]:
			rebuilt += 1
		else:
			kept += 1
	_ok(rebuilt > 0 and (kept > 0 or ids1.size() <= rebuilt), "only the blocks they stand in were built again (%d of %d; queue built %d)" % [
		rebuilt, ids1.size(), ruins.blocks_rebuilt - nb0])
	_ok(ruins.is_active(), "the street takes the look")
	_aim(c, house)
	await _wait(1.5)
	var after := await _grab("02_after_tornado")
	await _air(c, "02b_after_tornado_air")
	_ok(_diff(before, after) > 0.4, "the street looks different after the tornado (%.2f)" % _diff(before, after))

	# ---- back before it --------------------------------------------------------
	main.call("set_absolute_hours", h0)
	await _settle(ruins)
	_ok(layer.field_recs.is_empty(), "scrubbed back before it: no marks")
	_aim(c, house)
	await _wait(1.5)
	var back := await _grab("03_back_before")
	_ok(_diff(before, back) < _diff(before, after) * 0.5, "and the street as it was (%.2f vs %.2f)" % [_diff(before, back), _diff(before, after)])

	# ---- a fire and a flood -----------------------------------------------------
	kind.select(2)
	(panel.find_child("ruins_past_radius", true, false) as SpinBox).value = 120.0
	year.value = y0 + 1.0
	var f_id := str(panel.call("add_past", "fire", c + Vector2(-60.0, 80.0)))
	(panel.find_child("ruins_past_level", true, false) as SpinBox).value = 1.6
	var w_id := str(panel.call("add_past", "flood", c + Vector2(70.0, -70.0)))
	await _settle(ruins)
	_ok(not layer.field_of(f_id).is_empty() and not layer.field_of(w_id).is_empty(), "a fire and a flood were added")
	_ok(ruins.field_hits(f_id).size() > 0, "the fire reached houses (%d)" % ruins.field_hits(f_id).size())
	_ok(ruins.field_hits(w_id).size() > 0, "the flood reached houses (%d)" % ruins.field_hits(w_id).size())
	main.call("set_absolute_hours", h0 + 731.0 * 24.0)
	await _settle(ruins)
	var burnt := 0
	for t: String in layer.field_recs:
		if float((layer.field_recs[t] as Dictionary).get("fire", 0.0)) >= 0.99:
			burnt += 1
	_ok(burnt > 0, "some houses burnt out (%d)" % burnt)
	var fl := 0
	for t: String in layer.field_recs:
		if float((layer.field_recs[t] as Dictionary).get("flood_m", 0.0)) > 0.2:
			fl += 1
	_ok(fl > 0, "some houses have a silt line (%d)" % fl)
	_aim(c, house)
	await _wait(1.5)
	await _grab("04_after_all")
	await _air(c, "04b_after_all_air")
	var fh := _hit_tag(ruins.field_hits(f_id), {"c": c + Vector2(-60.0, 80.0)})
	await _close(_centre_of(fh), "05_fire_close")
	var wh := _hit_tag(ruins.field_hits(w_id), {"c": c + Vector2(70.0, -70.0)})
	await _close(_centre_of(wh), "06_flood_close")
	var th := _hit_tag(ruins.field_hits(t_id), house)
	await _close(_centre_of(th), "07_tornado_close")

	# ---- GPU cost ---------------------------------------------------------------
	_aim(c, house)
	await _wait(0.5)
	var cost: Array = []
	for i in 3:
		main.call("set_absolute_hours", h0 + 731.0 * 24.0)
		await _settle(ruins)
		var on_ms := await _gpu_ms()
		main.call("set_absolute_hours", h0)
		await _settle(ruins)
		cost.append(on_ms - await _gpu_ms())
	cost.sort()
	print("ruins-damage: GPU with marks less without, three pairs: %s ms" % str(cost.map(func(v: float) -> float: return snappedf(v, 0.01))))

	# ---- a reload ---------------------------------------------------------------
	main.call("set_absolute_hours", h0 + 731.0 * 24.0)
	await _settle(ruins)
	var n_recs := layer.field_recs.size()
	ruins.flush()
	var reread := RuinLayer.new()
	reread.load_from(layer.path)
	_ok(reread.fields.size() == 3 and not reread.field_of(t_id).is_empty(), "the file holds the three fields (%d)" % reread.fields.size())
	var dec_same := RuinDamage.decode(reread.field_of(t_id)) == RuinDamage.decode(layer.field_of(t_id))
	_ok(dec_same, "the tornado's field reads back the same")
	layer.replace_with(reread.serialize())
	await _settle(ruins)
	_ok(layer.field_recs.size() == n_recs, "after a reload the same houses are marked (%d / %d)" % [layer.field_recs.size(), n_recs])

	# ---- extreme weather off keeps them -----------------------------------------
	var rules := main.get_node_or_null("/root/GameplayRules")
	var ew0 := bool(rules.get("extreme_weather_enabled")) if rules != null else false
	if rules != null:
		rules.set("extreme_weather_enabled", false)
	await _wait(2.5)
	await _settle(ruins)
	_ok(layer.fields.size() == 3 and layer.field_recs.size() == n_recs, "extreme weather off: the marks stay")

	# ---- a recorded tornado ------------------------------------------------------
	var ew := main.get_node_or_null("/root/ExtremeWeather")
	var storm_id := ""
	if rules != null and ew != null:
		rules.set("extreme_weather_enabled", true)
		if ew.has_method("invalidate"):
			ew.call("invalidate")
		await _wait(0.5)
		layer.set_world({"marks": true})
		var now_h := float(main.call("get_absolute_hours"))
		var site := SiteCentre.xz(loader)
		var plan := StormPlan.make({"kind": "tornado", "arrives_abs_h": now_h - 3.0, "from_deg": 225.0,
			"miss_m": -(c - site).length() * 0.0 - 80.0, "lat": float(main.get("latitude")), "label": "Check tornado"}, site)
		var ev: Dictionary = ew.call("add_storm_event", plan)
		storm_id = str(ev.get("id", ""))
		_ok(not storm_id.is_empty(), "a tornado event was added (%s)" % storm_id)
		var t_end := Time.get_ticks_msec() + 30000
		while layer.field_of("storm:%s" % storm_id).is_empty() and Time.get_ticks_msec() < t_end:
			await _frame()
		var rec := layer.field_of("storm:%s" % storm_id)
		var sw := StormSwath.build(ev, SiteCentre.xz(loader), 2000.0, 64)
		var gmax := 0.0
		for gv: float in sw["gust"]:
			gmax = maxf(gmax, gv)
		print("ruins-damage: storm %s swath max %.1f m/s, checked %s, state %s, event %s" % [storm_id, gmax,
			layer.checked.has("storm:%s" % storm_id), str(ruins.damage_state()), JSON.stringify(ev).left(300)])
		_ok(not rec.is_empty() and str(rec["cause"]) == "wind" and float(rec["max"]) > 40.0,
			"the clock had passed it: recorded as a field keyed by its id (max %.0f m/s)" % float(rec.get("max", 0.0)))
		await _settle(ruins)
		_ok(ruins.field_hits("storm:%s" % storm_id).size() > 0, "and it marked houses (%d)" % ruins.field_hits("storm:%s" % storm_id).size())
		await _air(c, "08_recorded_tornado_air")
		ew.call("remove_storm_event", storm_id)
		var t2 := Time.get_ticks_msec() + 6000
		while not layer.field_of("storm:%s" % storm_id).is_empty() and Time.get_ticks_msec() < t2:
			await _frame()
		_ok(layer.field_of("storm:%s" % storm_id).is_empty(), "deleting the event took its marks")
		rules.set("extreme_weather_enabled", ew0)

	# ---- placed builds, frames -----------------------------------------------------
	_ok(_props_sig(loader) == props0, "placed builds are untouched")
	var placed_tags := {}
	for r: Dictionary in loader.call("placed_prop_records"):
		placed_tags[str(r.get("id", ""))] = true
	var stray := 0
	for t: String in layer.field_recs:
		if not t.begins_with("bldg_"):
			stray += 1
	_ok(stray == 0, "only mapped houses carry marks")
	print("ruins-damage: worst runtime step %.1f ms, worst frame seen %.1f ms, hits worker %d ms" % [
		ruins.worst_step_ms, _frame_max, int(ruins.damage_state()["hits_ms"])])
	_ok(ruins.worst_step_ms < 50.0, "no step of the runtime over 50 ms (%.1f)" % ruins.worst_step_ms)

	panel.queue_free()
	main.call("set_absolute_hours", h0)
	loader.call("set_vegetation_hidden_transient", false)
	layer.replace_with(saved0)
	await _settle(ruins)
	ruins.flush()
	RenderStylePrefs.set_style(style0)
	main.call("pop_camera_claim", "ruins_damage")
	_cam.queue_free()
	return {"ok": _fails.is_empty(), "failures": _fails}


func _near(a: float, b: float, eps: float) -> bool:
	return absf(a - b) <= eps


func _props_sig(loader: Node) -> int:
	var recs: Array = loader.call("placed_prop_records")
	return hash(JSON.stringify(recs))


func _hit_tag(hit: Dictionary, house: Dictionary) -> String:
	var best := ""
	var bd := INF
	var best_v := -1.0
	for t: String in hit:
		var d := _centre_of(t).distance_to(house["c"])
		var v := float(hit[t])
		if v > best_v + 0.2 or (absf(v - best_v) <= 0.2 and d < bd):
			best = t
			bd = d
			best_v = maxf(best_v, v)
	return best


func _centre_of(tag: String) -> Vector2:
	var p := tag.split("_")
	return Vector2(float(p[1]), float(p[2])) if p.size() == 3 else Vector2.ZERO


func _frame() -> void:
	var t0 := Time.get_ticks_usec()
	await _tree.process_frame
	_frame_max = maxf(_frame_max, float(Time.get_ticks_usec() - t0) / 1000.0)


func _wait(s: float) -> void:
	var t_end := Time.get_ticks_msec() + int(s * 1000.0)
	while Time.get_ticks_msec() < t_end:
		await _frame()


func _settle(ruins: RuinRuntime) -> void:
	await _wait(0.4)
	var t_end := Time.get_ticks_msec() + 60000
	while ruins.is_busy() and Time.get_ticks_msec() < t_end:
		await _frame()
	await _wait(0.5)


func _ids(loader: Node) -> Dictionary:
	var out := {}
	for b in BuildingBuilder.block_meshes(loader.get("_buildings_root")):
		out[str(b.name)] = b.mesh.get_instance_id()
	return out


func _house(loader: Node) -> Dictionary:
	var cells := {}
	var styled: Dictionary = loader.call("_styled_building_indices")
	var idx := -1
	for d: Variant in loader.get("_buildings_data"):
		idx += 1
		var pts: Variant = (d as Dictionary).get("points") if d is Dictionary else null
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 4:
			continue
		var area := BuildingBuilder.footprint_area_m2(pts)
		var cc := BuildingBuilder.poly_centroid(pts)
		if area < 50.0 or area > 600.0 or cc.length() > 1300.0 or styled.has(idx):
			continue
		var h := {"c": cc, "tag": BuildingBuilder.building_tag(pts), "r": sqrt(area)}
		var key := Vector2i(floori(cc.x / 120.0), floori(cc.y / 120.0))
		if not cells.has(key):
			cells[key] = []
		(cells[key] as Array).append(h)
	var best: Array = []
	for k: Vector2i in cells:
		if (cells[k] as Array).size() > best.size():
			best = cells[k]
	if best.is_empty():
		return {}
	var mid := Vector2.ZERO
	for h: Dictionary in best:
		mid += h["c"]
	mid /= float(best.size())
	var pick: Dictionary = best[0]
	for h: Dictionary in best:
		if (h["c"] as Vector2).distance_to(mid) < (pick["c"] as Vector2).distance_to(mid):
			pick = h
	pick["block_c"] = mid
	return pick


func _aim(_c: Vector2, house: Dictionary) -> void:
	var h: Vector2 = house["c"]
	var gy := TerrainSurfaceQuery.ground_height_at(_main, h.x, h.y)
	var at := h + Vector2(16.0, 30.0)
	_cam.global_position = Vector3(at.x, maxf(gy, TerrainSurfaceQuery.ground_height_at(_main, at.x, at.y)) + 13.0, at.y)
	_cam.look_at(Vector3(h.x, gy + 2.5, h.y), Vector3.UP)


func _close(h: Vector2, name: String) -> void:
	if h == Vector2.ZERO:
		return
	var gy := TerrainSurfaceQuery.ground_height_at(_main, h.x, h.y)
	var at := h + Vector2(14.0, 20.0)
	_cam.global_position = Vector3(at.x, maxf(gy, TerrainSurfaceQuery.ground_height_at(_main, at.x, at.y)) + 7.0, at.y)
	_cam.look_at(Vector3(h.x, gy + 2.5, h.y), Vector3.UP)
	await _wait(1.2)
	await _grab(name)


func _air(c: Vector2, name: String) -> void:
	var gy := TerrainSurfaceQuery.ground_height_at(_main, c.x, c.y)
	_cam.global_position = Vector3(c.x + 130.0, gy + 120.0, c.y + 170.0)
	_cam.look_at(Vector3(c.x, gy, c.y), Vector3.UP)
	await _wait(1.2)
	await _grab(name)


func _grab(name: String) -> Image:
	await _frame()
	await _frame()
	var img := _main.get_viewport().get_texture().get_image()
	if name != "":
		img.save_png("%s/%s.png" % [_dir, name])
	return img


func _diff(a: Image, b: Image) -> float:
	var p := a.duplicate() as Image
	var q := b.duplicate() as Image
	p.resize(320, 180, Image.INTERPOLATE_BILINEAR)
	q.resize(320, 180, Image.INTERPOLATE_BILINEAR)
	var s := 0.0
	for y in 180:
		for x in 320:
			var u := p.get_pixel(x, y)
			var v := q.get_pixel(x, y)
			s += absf(u.r - v.r) + absf(u.g - v.g) + absf(u.b - v.b)
	return s / (320.0 * 180.0 * 3.0) * 255.0


func _gpu_ms() -> float:
	var vp := _main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	for i in 15:
		await _frame()
	var all: Array = []
	for i in 40:
		await _frame()
		all.append(RenderingServer.viewport_get_measured_render_time_gpu(vp))
	all.sort()
	return all[20]
