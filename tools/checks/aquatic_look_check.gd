extends RefCounted

## Algae and water plants + photobioreactors on a real world (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/aquatic_look_check.gd -Label aquatic -Timeout 1200
##   (also with -UserArgs @("--window-size=1280x720") for the pond drawer)
##
## The world's nearest still water gets each look in turn (clear, green,
## pea soup, blue-green, duckweed, azolla, water lettuce, lily pads,
## blanket weed), shot from the bank and from above; the map's texel there
## is checked. The Pond settings drawer opens with its algae column, a
## slider moved there writes the pond's own record, UiAudit on it. Then
## every reactor preset is placed through the library's own placement path
## (a graph node bound both ways, PbrRuntime attached, the culture shader
## compiled), shot, and removed. The water's records are cleared after.
## Pictures under user://screenshots/aquatic/.

const DIR := "user://screenshots/aquatic"
const TAG := "aquatic_look_check"

var _misses: Array = []
var _cam: Camera3D = null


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


func _shot(main: Node, name: String, keep_ui: bool = false) -> void:
	var hidden: Array = []
	if not keep_ui:
		for n in main.get_tree().root.find_children("*", "CanvasLayer", true, false):
			var cl := n as CanvasLayer
			if cl.visible:
				cl.visible = false
				hidden.append(cl)
		await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [DIR, name])
	for cl in hidden:
		if is_instance_valid(cl):
			cl.visible = true
	_note("shot %s" % name)


func _place_cam(tree: SceneTree, eye: Vector3, at: Vector3) -> void:
	_cam.global_position = eye
	_cam.look_at(at, Vector3.UP)
	await _frames(tree, 24)


func _terrain_xf(main: Node) -> Transform3D:
	var t := main.get_node_or_null("Terrain") as Node3D
	return t.global_transform if t != null else Transform3D.IDENTITY


## The still water nearest the player: [idx, info].
func _pick_water(loader: Node, from: Vector3, xf: Transform3D) -> Array:
	var recs: Array = loader.get("_water_data")
	var best := -1
	var best_d := INF
	for i in recs.size():
		var info: Dictionary = loader.call("get_pond_info", i)
		if not bool(info.get("valid", false)) or float(info.get("area_m2", 0.0)) < 30.0:
			continue
		var poly: PackedVector2Array = info["points"]
		var c := SolarArrayBuilder.centroid(poly)
		var w := xf * Vector3(c.x, 0.0, c.y)
		var d := Vector2(w.x - from.x, w.z - from.z).length()
		if d < best_d:
			best_d = d
			best = i
	if best < 0:
		return []
	return [best, loader.call("get_pond_info", best)]


func _shader_ok(mat: Material) -> bool:
	var sm := mat as ShaderMaterial
	if sm == null or sm.shader == null:
		return false
	return not RenderingServer.get_shader_parameter_list(sm.shader.get_rid()).is_empty()


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.get_node_or_null("TerrainLoader")
	var player := main.get_node_or_null("Player") as Node3D
	_ok(loader != null and player != null, "the world has a terrain loader and a player")
	if loader == null or player == null:
		return _end()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	var hour0 := float(main.get("day_time"))
	var ts0 := float(main.get("time_scale"))
	main.set("time_scale", 0.0)
	main.set("day_time", 12.5)
	# Every water shader compiles with the water life in it (a shader that
	# fails draws nothing, which no picture would tell apart from clear water).
	var bad: Array = []
	for pair in WaterLook.SHADER_PATHS:
		for path in pair:
			var sh: Shader = load(path)
			if sh == null or RenderingServer.get_shader_parameter_list(sh.get_rid()).is_empty():
				bad.append(str(path).get_file())
	_ok(bad.is_empty(), "every water shader compiles %s" % str(bad))
	var aq: AquaticRuntime = loader.call("aquatic")
	_ok(aq != null, "the loader has an Aquatic runtime")
	if aq == null:
		return _end()
	aq.season_override = Vector4(1, 1, 1, 1)
	var xf := _terrain_xf(main)
	var pick := _pick_water(loader, player.global_position, xf)
	_ok(not pick.is_empty(), "the world has still water")
	if pick.is_empty():
		return _end()
	var idx: int = pick[0]
	var info: Dictionary = pick[1]
	var poly: PackedVector2Array = info["points"]
	var c2 := SolarArrayBuilder.centroid(poly)
	var cw := xf * Vector3(c2.x, 0.0, c2.y)
	var level := float(info.get("level_m", 0.0))
	var r := 0.0
	var far := Vector2.ZERO
	for p in poly:
		var w := xf * Vector3(p.x, 0.0, p.y)
		var d := Vector2(w.x - cw.x, w.z - cw.z)
		if d.length() > r:
			r = d.length()
			far = d.normalized()
	_note("water %d '%s' area %.0f m2 r %.1f m level %.2f" % [idx, str(info.get("label", "")),
		float(info["area_m2"]), r, level])
	_cam = Camera3D.new()
	_cam.name = "AquaticCheckCam"
	_cam.fov = 60.0
	_cam.far = 4000.0
	main.add_child(_cam)
	main.call("push_camera_claim", "aquatic_check", {"camera_id": _cam.get_instance_id(), "hide_player_mesh": true})
	var at := Vector3(cw.x, level, cw.z)
	var bank_xz := Vector2(cw.x, cw.z) + far * (r * 0.75 + 4.0)
	var bank := Vector3(bank_xz.x, maxf(level, float(loader.call("ground_height_at", bank_xz.x, bank_xz.y))) + 2.6, bank_xz.y)
	var above := at + Vector3(far.x * r * 0.4, maxf(r * 1.1, 12.0), far.y * r * 0.4)
	var looks := [
		["clear", {}],
		["green", {"algae": 0.5}],
		["pea_soup", {"algae": 1.0}],
		["bluegreen", {"algae": 0.8, "tint": "bluegreen"}],
		["duckweed", {"algae": 0.3, "mat": "duckweed", "cover": 0.7}],
		["azolla", {"algae": 0.3, "mat": "azolla", "cover": 0.75}],
		["water_lettuce", {"algae": 0.2, "mat": "water_lettuce", "cover": 0.5}],
		["lily_pads", {"algae": 0.15, "mat": "lily_pads", "cover": 0.45}],
		["filamentous", {"algae": 0.4, "mat": "filamentous", "cover": 0.6}],
	]
	var map_ok := true
	for lk in looks:
		var name: String = lk[0]
		var rec: Dictionary = lk[1]
		aq.set_body_for_water_index(idx, rec)
		aq.refresh(true)
		if not rec.is_empty():
			var tx := aq.texel_at(cw.x, cw.z)
			var want := AquaticLife.texel(rec)
			if absf(tx.r - want.r) > 0.02 or absf(tx.b - want.b) > 0.02 or tx.a < 0.9:
				map_ok = false
				_note("texel at the centre %s, want %s (%s)" % [str(tx), str(want), name])
		await _place_cam(tree, bank, at)
		await _shot(main, "%s_bank" % name)
		await _place_cam(tree, above, at)
		await _shot(main, "%s_above" % name)
	_ok(map_ok, "the map holds each look at the water's centre")
	_ok(int(aq.state()["bodies"]) >= 1, "the map draws the pond")
	# Season: lily pads gone in a temperate winter.
	aq.season_override = Vector4(-1, -1, -1, -1)
	var winter := AquaticLife.season_vec(15, 45.0)
	_ok(winter.z < 0.05, "lilies die back in a 45N January")
	aq.season_override = Vector4(1, 1, 1, 1)
	# The Pond settings drawer.
	aq.clear_body_for_water_index(idx)
	await _place_cam(tree, bank, at)
	loader.call("open_pond_editor", idx)
	await _frames(tree, 20)
	var ui: Control = loader.get("_pond_edit_ui")
	_ok(ui != null and ui.is_visible_in_tree(), "the Pond settings drawer opens")
	if ui != null:
		var algae := ui.find_child("algae", true, false) as Control
		_ok(algae != null, "the drawer has the algae row")
		var sl: HSlider = null
		for n in ui.find_children("*", "HSlider", true, false):
			if n.get_parent() is FormRow and (n.get_parent() as FormRow).label.text == "Algae":
				sl = n
		_ok(sl != null, "the algae slider is there")
		if sl != null:
			sl.value = 70.0
			await tree.create_timer(0.5).timeout
			_ok(aq.has_own_record(idx), "moving the algae slider gives the pond its own record")
			_near(float(aq.body_for_water_index(idx)["algae"]), 0.7, 0.01, "the record holds 70 %")
		await _frames(tree, 10)
		await _shot(main, "pond_drawer", true)
		var audit := UiAudit.run(main.get_viewport())
		_ok(int(audit.get("errors", 0)) == 0, "UiAudit on the drawer: %d errors" % int(audit.get("errors", 0)))
		if int(audit.get("errors", 0)) > 0:
			for f in audit.get("findings", []):
				if str((f as Dictionary).get("level", "")) == "error":
					_note("audit: %s" % str(f))
		if ui.has_method("close"):
			ui.call("close")
		await _frames(tree, 6)
	aq.clear_body_for_water_index(idx)
	# The reactors, placed the library's way.
	var view: Node = ServiceLocator.graph()
	_ok(view != null, "the graph view is there")
	if view != null:
		await _reactors(main, tree, loader, view, player)
	main.call("pop_camera_claim", "aquatic_check")
	_cam.queue_free()
	aq.season_override = Vector4(-1, -1, -1, -1)
	main.set("day_time", hour0)
	main.set("time_scale", ts0)
	return _end()


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.3f vs %.3f)" % [what, a, b])


func _reactors(main: Node, tree: SceneTree, loader: Node, view: Node, player: Node3D) -> void:
	var presets: Array = []
	for p in ComponentPresets.PLANTS + ComponentPresets.PROCESSORS:
		var sp: Dictionary = p.get("specs", {})
		if PbrBuilder.is_pbr(str(sp.get("model_id", ""))):
			presets.append(p)
	_ok(presets.size() == PbrBuilder.MODEL_IDS.size(), "a preset for every reactor (%d)" % presets.size())
	# Open, level ground near the player: the fewest trees within 16 m.
	var excluded: Callable = loader.call("veg_point_excluded_callable")
	var base := Vector2(player.global_position.x, player.global_position.z)
	var spot := base + Vector2(14.0, 0.0)
	var best_n := 1 << 30
	for ix in range(-10, 11):
		for iz in range(-10, 11):
			var c := base + Vector2(ix * 10.0, iz * 10.0)
			if bool(excluded.call(c)) or _near_prop(loader, c, 16.0):
				continue
			var blocked := false
			for k in 8:
				var a := TAU * float(k) / 8.0
				if bool(excluded.call(c + Vector2(cos(a), sin(a)) * 12.0)):
					blocked = true
			if blocked:
				continue
			var slope := absf(float(loader.call("ground_height_at", c.x, c.y))
				- float(loader.call("ground_height_at", c.x + 4.0, c.y + 4.0)))
			if slope > 0.6:
				continue
			var n := int(loader.call("forest_trees_within", c.x, c.y, 18.0))
			if n < best_n:
				best_n = n
				spot = c
	_note("reactor spot trees=%d" % best_n)
	var model = view.get("model")
	var placed: Array = []
	for p in presets:
		var sp: Dictionary = p["specs"]
		var mid := str(sp["model_id"])
		var gy := float(loader.call("ground_height_at", spot.x, spot.y))
		var before := {}
		for r0 in loader.call("placed_prop_records"):
			before[str((r0 as Dictionary).get("id", ""))] = true
		view.call("_on_lib_place_model_requested", p, "", Vector3(spot.x, gy, spot.y), false)
		var pid := ""
		for r1 in loader.call("placed_prop_records"):
			var rid := str((r1 as Dictionary).get("id", ""))
			if not before.has(rid) and str((r1 as Dictionary).get("model_id", "")) == mid:
				pid = rid
		_ok(not pid.is_empty(), "%s placed (%s)" % [str(p["label"]), mid])
		if pid.is_empty():
			continue
		placed.append(pid)
		await _frames(tree, 12)
		var rec: Dictionary = PlacedPropService.get_prop_record(main, pid)
		_ok(str(rec.get("kind", "")) == "culture", "%s record kind culture" % mid)
		var gid := str(rec.get("graph_item_id", ""))
		var it: Dictionary = model.get_item(gid) if model != null and not gid.is_empty() else {}
		_ok(not it.is_empty(), "%s has its graph node" % mid)
		_ok(str((it.get("specs", {}) as Dictionary).get("bound_prop_id", it.get("bound_prop_id", ""))) == pid
			or str(it.get("bound_prop_id", "")) == pid, "%s node bound to the prop" % mid)
		var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
		var rt: Node = prop.get_node_or_null(PbrRuntime.NODE_NAME) if prop != null else null
		_ok(rt != null, "%s has its PbrRuntime" % mid)
		var model_root: Node3D = PbrRuntime._find_model(prop) if prop != null else null
		var cmat: Material = model_root.get_meta("pbr_culture_mat", null) if model_root != null else null
		_ok(_shader_ok(cmat), "%s culture shader compiles" % mid)
		if rt != null:
			rt.call("refresh")
			var st: Dictionary = rt.call("state")
			_note("%s state %s" % [mid, str(st)])
		var size: Array = PbrBuilder.SIZES[mid]
		var span := maxf(float(size[0]), float(size[2]))
		var at := Vector3(spot.x, gy + float(size[2]) * 0.45, spot.y)
		await _place_cam(tree, at + Vector3(span * 0.75, span * 0.35 + 0.6, span * 1.0), at)
		await _shot(main, "model_%s" % mid)
		if mid in ["pbr_tubular", "phototron_cabinet", "culture_tray"]:
			await _place_cam(tree, at + Vector3(0.2, span * 0.1 + 0.3, span * 0.55), at)
			await _shot(main, "model_%s_close" % mid)
		loader.call("delete_prop_by_id", pid)
		await _frames(tree, 6)
	for pid in placed:
		_ok(PlacedPropService.get_prop_record(main, pid).is_empty(), "%s removed" % pid)


func _near_prop(loader: Node, c: Vector2, r: float) -> bool:
	for rec in loader.call("placed_prop_records"):
		var d := Vector2(float((rec as Dictionary).get("x", 0.0)), float((rec as Dictionary).get("z", 0.0)))
		if d.distance_to(c) < r:
			return true
	return false


func _end() -> Dictionary:
	if _misses.is_empty():
		print("%s PASS" % TAG)
		return {"ok": true}
	print("%s FAIL: %s" % [TAG, "; ".join(PackedStringArray(_misses))])
	return {"ok": false, "misses": _misses}
