extends RefCounted

## The vining-crops designer, vines on a placed thing, and a vine's harvest, on
## a REAL world (sandbox, windowed):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/vine_designer_check.gd -Label vine_designer -Timeout 900
## (also with -UserArgs @("--window-size=1280x720")).
##
## 1. A shipping container is placed on open ground; the prop editor opened on
##    it; a REAL click on "Plant a vine on it…" opens the designer on the face
##    nearest the camera (form climb, the face's length and height).
## 2. A REAL click on the Kiwi design keeps the face; the season slider is
##    moved; a REAL click on "Plant it" plants it: a vine_trellis prop at the
##    face, turned to face out of it, mounted on the container, with a plant
##    node on the graph. UiAudit on the open designer.
## 3. Moving the container carries the vine.
## 4. The designer opened on the placed vine (the prop editor's "Edit in
##    Vining crops…", a REAL click); the crop changed; a REAL click on Apply:
##    the record and the graph node follow (crop, harvest).
## 5. Harvest: a gourd tunnel node wired to a water tank and a food store, its
##    planting hour put so the season is in its picking window: food reaches
##    the store; outside the window the node says so and makes none.
## Everything placed is removed; the clock and the player are put back.

const TAG := "vine_designer_check"
const DIR := "user://screenshots/vine_designer"

var _misses: Array = []


func _ok(cond: bool, what: String) -> void:
	if not cond:
		_misses.append(what)
		print("%s miss: %s" % [TAG, what])
	else:
		print("%s ok: %s" % [TAG, what])


func _note(what: String) -> void:
	print("%s note: %s" % [TAG, what])


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _reveal(c: Control) -> void:
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(c)
		p = p.get_parent()


func _click(tree: SceneTree, vp: Viewport, b: Control) -> void:
	_reveal(b)
	await _frames(tree, 4)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	await _frames(tree, 8)


func _find(root: Node, nm: String) -> Node:
	return root.find_child(nm, true, false) if root != null else null


func _modal(tree: SceneTree) -> Node:
	return tree.root.get_node_or_null("VineLabModal")


func _shot(main: Node, name: String) -> void:
	await RenderingServer.frame_post_draw
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [DIR, name])
	_note("shot %s" % name)


func _rec(main: Node, pid: String) -> Dictionary:
	return PlacedPropService.get_prop_record(main, pid).duplicate(true)


func _tank_amount(model: Object, tid: String) -> float:
	var sp: Dictionary = (model.call("get_item", tid) as Dictionary).get("specs", {}) as Dictionary
	return float(sp.get("level", 0.0)) * float(sp.get("capacity_qty", 0.0))


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var loader: Node = main.get_node_or_null("TerrainLoader")
	var player := main.get_node_or_null("Player") as CharacterBody3D
	var graph: Node = loader.call("_find_system_graph_view") if loader != null else null
	var edit_ui: Node = main.get_node_or_null("UILayer/PlacedPropEditUI")
	_ok(loader != null and player != null and graph != null and edit_ui != null,
		"the world has a loader, a player, a graph and the prop editor")
	if loader == null or player == null or graph == null or edit_ui == null:
		return _end(main, {})
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	var keep := {"xf": player.global_transform, "hour": float(main.get("day_time")),
		"ts": float(main.get("time_scale")), "month": int(main.get("month")), "day": int(main.get("day"))}
	main.set("time_scale", 0.0)
	main.set("month", 7)
	main.set("day", 20)
	main.set("day_time", 13.0)
	var model: Object = graph.get("model")
	var cleanup := {"props": [], "items": []}

	# --- 1. A container, and the vine button on it.
	var p := player.global_position
	var at := Vector2(p.x + 9.0, p.z - 9.0)
	var excluded: Callable = loader.call("veg_point_excluded_callable")
	for k in 24:
		var c := Vector2(p.x + 9.0 + (k % 6) * 12.0, p.z - 9.0 - (k / 6) * 12.0)
		if not bool(excluded.call(c)) and not bool(excluded.call(c + Vector2(4, 0))):
			at = c
			break
	var res: Dictionary = PlacedPropService.place_model_at_xz(main, "cargo_container", at.x, at.y)
	var host := str(res.get("prop_id", ""))
	_ok(not host.is_empty(), "a shipping container was placed")
	if host.is_empty():
		return _end(main, keep, cleanup)
	(cleanup["props"] as Array).append(host)
	await _frames(tree, 10)
	# Stand off the container's +Z side, looking at it.
	var g := float(loader.call("ground_height_at", at.x, at.y + 9.0))
	player.velocity = Vector3.ZERO
	player.global_position = Vector3(at.x, g + 0.15, at.y + 9.0)
	player.rotation.y = 0.0
	await _frames(tree, 10)
	edit_ui.call("open_for_prop", host)
	await _frames(tree, 10)
	var vb := _find(edit_ui, "plant_vine") as Button
	_ok(vb != null and vb.is_visible_in_tree(), "the prop editor offers Plant a vine on it")
	if vb == null:
		return _end(main, keep, cleanup)
	await _click(tree, vp, vb)
	await _frames(tree, 20)
	var m := _modal(tree)
	_ok(m != null and bool(m.call("is_open")), "a real click opens the vining-crops designer")
	if m == null:
		return _end(main, keep, cleanup)
	var face: Dictionary = m.call("host_info")
	var spec: Dictionary = m.call("current_spec")
	_note("face: %s" % str(face))
	_ok(str(spec["form"]) == "climb", "on a structure the vine climbs (%s)" % spec["form"])
	_ok(absf(float(face.get("yaw", 999.0))) < 1.0, "it takes the face nearest the camera, +Z (yaw %.1f)" % float(face.get("yaw", 999.0)))
	# A 20 ft container: 2.44 m wide, 6.06 long, 2.59 tall (ISO 668); the face
	# runs from the ground at its foot (which may be lower than the container's
	# base on a slope) to its top.
	_ok(absf(float(spec["length_m"]) - float(face.get("length", 0.0))) < 0.05
		and float(spec["length_m"]) > 2.2 and float(spec["length_m"]) < 6.4,
		"the vine runs the face's length (%.2f m)" % float(spec["length_m"]))
	_ok(absf(float(spec["height_m"]) - float(face.get("height", 0.0))) < 0.05 and float(spec["height_m"]) >= 2.4,
		"and up its height (%.2f m)" % float(spec["height_m"]))

	# --- 2. Kiwi, the season, Plant it.
	# Below 1600 px the designs list is folded into a flyout: bring it out.
	var kiwi_btn: Control = m.call("design_button", "kiwi_pergola")
	_ok(kiwi_btn != null, "the designs list has the kiwi")
	if kiwi_btn != null:
		await _frames(tree, 6)
		await _click(tree, vp, kiwi_btn)
	spec = m.call("current_spec")
	_ok(str(spec["crop"]) == "kiwi" and str(spec["form"]) == "climb", "picking a design changes the crop and keeps the face (%s, %s)" % [spec["crop"], spec["form"]])
	var season := _find(m, "season") as HSlider
	if season != null:
		var r := season.get_global_rect()
		await HarnessInput.drag(vp, HarnessInput.center_of(season), Vector2(r.position.x + r.size.x * 0.82, r.get_center().y), 10)
		await _frames(tree, 6)
	_ok(float(m.call("season")) > 0.7, "dragging the season slider moves the season (%.2f)" % float(m.call("season")))
	var vt: VineTrellis = m.call("trellis")
	_ok(vt != null and vt.stats().get("leaves", 0) > 20, "the designer draws the vine")
	var audit := UiAudit.run(vp)
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit finds nothing wrong on the designer (%s)" % UiAudit.summary_line(audit))
	await _shot(main, "01_designer_climb")
	var before := {}
	for rr in loader.call("placed_prop_records"):
		before[str((rr as Dictionary).get("id", ""))] = true
	var plant_btn := _find(m, "place_world") as Button
	_ok(plant_btn != null and plant_btn.text == "Plant it", "the footer offers Plant it")
	if plant_btn != null:
		await _click(tree, vp, plant_btn)
	await _frames(tree, 30)
	var vine := ""
	for rr in loader.call("placed_prop_records"):
		var rd: Dictionary = rr
		if not before.has(str(rd.get("id", ""))) and str(rd.get("model_id", "")) == VineTrellis.MODEL_ID:
			vine = str(rd["id"])
	_ok(not vine.is_empty(), "Plant it places a vine trellis")
	if vine.is_empty():
		return _end(main, keep, cleanup)
	(cleanup["props"] as Array).insert(0, vine)
	var vrec := _rec(main, vine)
	var hrec := _rec(main, host)
	var link: Dictionary = vrec.get("mount_host", {}) if vrec.get("mount_host") is Dictionary else {}
	_ok(str(link.get("id", "")) == host, "it is mounted on the container")
	_ok(str((vrec.get("trellis_spec", {}) as Dictionary).get("form", "")) == "climb", "as a climbing vine")
	_ok(absf(wrapf(float(vrec.get("yaw", 0.0)) - float(face["yaw"]), -180.0, 180.0)) < 1.0, "turned to face out of the face (%.1f)" % float(vrec.get("yaw", 0.0)))
	var fpos: Vector3 = face["pos"]
	_ok(Vector2(float(vrec["x"]) - fpos.x, float(vrec["z"]) - fpos.z).length() < 0.2, "standing at the face")
	var gid := str(vrec.get("graph_item_id", ""))
	var item: Dictionary = model.call("get_item", gid) if not gid.is_empty() else {}
	_ok(str(item.get("type", "")) == "plant" and float((item.get("specs", {}) as Dictionary).get("vine_yield_kg", 0.0)) > 0.0,
		"with a plant node carrying its harvest")
	if not gid.is_empty():
		(cleanup["items"] as Array).append(gid)
	# Look at it.
	var vprop := PlacedPropRuntime.find_by_prop_id(main, vine)
	var vmodel: VineTrellis = null
	if vprop != null:
		for ch in vprop.get_children():
			if ch is VineTrellis:
				vmodel = ch
	if vmodel != null:
		vmodel.set_fixed_f(0.75)
	await _frames(tree, 10)
	await _shot(main, "02_vine_on_container")

	# --- 3. Moving the container carries the vine.
	var x0 := float(vrec["x"])
	PlacedPropService.update_prop_record(main, host, {"x": float(hrec["x"]) + 3.0}, true)
	await _frames(tree, 20)
	_ok(absf(float(_rec(main, vine)["x"]) - (x0 + 3.0)) < 0.05, "moving the container moves the vine (%.2f → %.2f)" % [x0, float(_rec(main, vine)["x"])])

	# --- 4. Edit the placed vine, change its crop, Apply.
	edit_ui.call("open_for_prop", vine)
	await _frames(tree, 10)
	var eb := _find(edit_ui, "edit_in_designer") as Button
	_ok(eb != null and eb.text.contains("Vining"), "a placed vine's editor offers its designer (%s)" % (eb.text if eb != null else "none"))
	if eb != null:
		await _click(tree, vp, eb)
		await _frames(tree, 20)
	m = _modal(tree)
	_ok(m != null and bool(m.call("is_open")), "the designer opens on the placed vine")
	if m != null:
		_ok(str((m.call("current_spec") as Dictionary)["crop"]) == "kiwi", "with its crop")
		m.call("set_field", "crop", "grape")
		await _frames(tree, 6)
		var ab := _find(m, "apply_placed") as Button
		_ok(ab != null and ab.visible, "it offers Apply")
		if ab != null:
			await _click(tree, vp, ab)
			await _frames(tree, 20)
		var vr2 := _rec(main, vine)
		_ok(str((vr2.get("trellis_spec", {}) as Dictionary).get("crop", "")) == "grape", "Apply changes the placed crop")
		var it2: Dictionary = model.call("get_item", gid)
		var s2: Dictionary = it2.get("specs", {})
		_ok(str(s2.get("vine_crop", "")) == "grape" and absf(float(s2.get("vine_yield_kg", 0.0))
			- VineGrower.season_yield_kg(vr2["trellis_spec"])) < 0.05, "and its plant node (%s, %.1f kg)" % [s2.get("vine_crop", ""), float(s2.get("vine_yield_kg", 0.0))])
		_ok(str(PlacedPropHosts.host_of(vr2)) == host, "and it stays on the container")
		m.call("close")
		await _frames(tree, 6)

	# --- 5. Harvest into a food store.
	var preset := ComponentPresets.find_preset_by_label("Gourd Tunnel")
	var bed_id := "vine_check_bed"
	var bsp: Dictionary = (preset.get("specs", {}) as Dictionary).duplicate(true)
	var crop := "bottle_gourd"
	var ts: Dictionary = (bsp.get("trellis_spec", {}) as Dictionary).duplicate(true)
	var w := VineCrops.harvest_window(crop)
	var days := VineCrops.season_hours(crop) / 24.0
	var now_h := float(main.call("get_absolute_hours"))
	ts["plant_abs_h"] = now_h - (0.5 * (w.x + w.y)) * days * 24.0
	bsp["trellis_spec"] = ts
	bsp["vine_yield_kg"] = snappedf(VineGrower.season_yield_kg(ts), 0.01)
	model.call("add_item", {"id": bed_id, "type": "plant", "scope_id": "root", "x": -300.0, "y": 1200.0,
		"width": 160.0, "height": 130.0, "specs": bsp})
	(cleanup["items"] as Array).append(bed_id)
	var tw: String = graph.call("_add_provision_tank", "water", {"capacity": 2000.0, "unit": "L"}, "root", Vector2(-450, 1100), 1.0)
	var tf: String = graph.call("_add_provision_tank", "food", {"capacity": 400.0, "unit": "kg"}, "root", Vector2(-150, 1100), 0.0)
	(cleanup["items"] as Array).append_array([tw, tf])
	model.call("add_connection", {"scope_id": "root", "source_item_id": tw, "source_handle_id": "output",
		"target_item_id": bed_id, "target_handle_id": "water_in", "polarity": "resource", "resource_type": "water"})
	model.call("add_connection", {"scope_id": "root", "source_item_id": bed_id, "source_handle_id": "biomass_out",
		"target_item_id": tf, "target_handle_id": "input", "polarity": "resource", "resource_type": "food"})
	await _frames(tree, 10)
	var f0 := _tank_amount(model, tf)
	main.set("time_scale", 120.0 / 3600.0)
	await tree.create_timer(4.0).timeout
	main.set("time_scale", 0.0)
	await _frames(tree, 4)
	var bed: Dictionary = (model.call("get_item", bed_id) as Dictionary).get("specs", {})
	var f1 := _tank_amount(model, tf)
	var want_kg_h := float(bsp["vine_yield_kg"]) / ((w.y - w.x) * VineCrops.season_hours(crop))
	_note("harvest: season %.3f, %.4f kg/h (yield spread %.4f kg/h), store %.4f → %.4f kg, '%s'" % [
		float(bed.get("vine_season", -1.0)), float(bed.get("food_kg_h", 0.0)), want_kg_h, f0, f1, str(bed.get("display_value", ""))])
	_ok(float(bed.get("vine_season", -1.0)) >= w.x and float(bed.get("vine_season", -1.0)) <= w.y, "the vine is in its picking window")
	_ok(float(bed.get("food_kg_h", 0.0)) > 0.3 * want_kg_h and float(bed.get("food_kg_h", 0.0)) < 1.2 * want_kg_h,
		"it picks at about its season's yield spread over the window")
	_ok(f1 > f0 + 1e-4, "the food reaches the store (%.4f kg)" % (f1 - f0))
	# Just planted: growing, nothing to pick.
	ts["plant_abs_h"] = now_h
	bsp["trellis_spec"] = ts
	model.call("update_item", bed_id, {"specs": bsp.duplicate(true)})
	main.set("time_scale", 30.0 / 3600.0)
	await tree.create_timer(1.5).timeout
	main.set("time_scale", 0.0)
	await _frames(tree, 4)
	bed = (model.call("get_item", bed_id) as Dictionary).get("specs", {})
	_ok(float(bed.get("food_kg_h", 0.0)) == 0.0 and str(bed.get("display_value", "")) == "growing",
		"just planted it grows and picks nothing ('%s')" % str(bed.get("display_value", "")))
	return _end(main, keep, cleanup)


func _end(main: Node, keep: Dictionary, cleanup: Dictionary = {}) -> Dictionary:
	var tree := main.get_tree()
	var m := _modal(tree)
	if m != null and bool(m.call("is_open")):
		m.call("close")
	var edit_ui: Node = main.get_node_or_null("UILayer/PlacedPropEditUI")
	if edit_ui != null and edit_ui.has_method("close"):
		edit_ui.call("close")
	var loader: Node = main.get_node_or_null("TerrainLoader")
	var graph: Node = loader.call("_find_system_graph_view") if loader != null else null
	var model: Object = graph.get("model") if graph != null else null
	for iid in cleanup.get("items", []):
		if model != null and not (model.call("get_item", str(iid)) as Dictionary).is_empty():
			model.call("remove_item", str(iid))
	for pid in cleanup.get("props", []):
		if loader != null:
			loader.call("delete_prop_by_id", str(pid))
	var player := main.get_node_or_null("Player") as CharacterBody3D
	if not keep.is_empty() and player != null:
		player.velocity = Vector3.ZERO
		player.global_transform = keep["xf"]
		main.set("month", keep["month"])
		main.set("day", keep["day"])
		main.set("day_time", keep["hour"])
		main.set("time_scale", keep["ts"])
	if _misses.is_empty():
		print("%s PASS" % TAG)
		return {"ok": true}
	print("%s FAIL: %s" % [TAG, "; ".join(PackedStringArray(_misses))])
	return {"ok": false, "misses": _misses}
