extends RefCounted

## The New England forest mix, its floor (leaf litter, rocks, logs) and the
## Hedge tool, on a real world (sandbox), REAL clicks for the hedge:
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/new_england_forest_check.gd -Label new_england -Timeout 900
## Plants the mix over a cleared patch by the player, asserts what stands and
## lies there, shoots it at eye level and from the air in June, September,
## October and January, then draws a hedge. Env NEF_MIX = another preset.

const HarnessInputScript := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _dir := "user://screenshots/new_england"
var _main: Node = null
var _cam: Camera3D = null
var _loader: Node = null


func _ok(cond: bool, what: String) -> void:
	print("new-england %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(n: int) -> void:
	for _i in n:
		await _main.get_tree().process_frame


func _gy(x: float, z: float) -> float:
	return float(_loader.call("ground_height_at", x, z))


func _look(from: Vector2, up: float, at: Vector2, at_up: float) -> void:
	_cam.global_position = Vector3(from.x, _gy(from.x, from.y) + up, from.y)
	_cam.look_at(Vector3(at.x, _gy(at.x, at.y) + at_up, at.y), Vector3.UP)


func _shot(name: String) -> void:
	# Forest shots without the HUD; a tool's own bars stay.
	var hidden: Array = []
	if not name.begins_with("hedge_"):
		for l in _main.get_tree().root.find_children("*", "CanvasLayer", true, false):
			if (l as CanvasLayer).visible:
				(l as CanvasLayer).visible = false
				hidden.append(l)
	await _wait(12)
	_main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])
	for l: CanvasLayer in hidden:
		l.visible = true
	if OS.has_environment("NEF_ONLY"):
		print("new-england shot %s: date %s/%s h %.2f sync autumn %.2f leaf %.2f" % [name, _main.get("month"), _main.get("day"),
			float(_main.get("day_time")), float(VegetationEnvironmentSync.get("_autumn")), float(VegetationEnvironmentSync.get("_leaf_coverage"))])
		var vals := {}
		for n in _main.get_tree().root.find_children("Bulk_*", "MultiMeshInstance3D", true, false):
			var mi := n as MultiMeshInstance3D
			if not mi.visible or mi.multimesh == null or mi.multimesh.mesh == null or mi.multimesh.instance_count == 0:
				continue
			var mats: Array = [mi.material_override]
			for i in mi.multimesh.mesh.get_surface_count():
				mats.append(mi.multimesh.mesh.surface_get_material(i))
			for m: Variant in mats:
				var sm := m as ShaderMaterial
				if sm != null and sm.get_shader_parameter("leaf_coverage") != null:
					var k := "%s %s a%.2f d%.1f" % [mi.get_meta("veg_species", "?"), sm.shader.resource_path.get_file().left(6),
						float(sm.get_shader_parameter("autumn")), float(sm.get_shader_parameter("deciduousness"))]
					vals[k] = int(vals.get(k, 0)) + 1
		print("new-england mats ", vals)


func _gpu() -> float:
	var rid := _main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	await _wait(20)
	var acc := 0.0
	for _i in 40:
		await _wait(1)
		acc += RenderingServer.viewport_get_measured_render_time_gpu(rid)
	return acc / 40.0


func _date(month: int, day: int) -> void:
	_main.set("month", month)
	_main.set("day", day)
	_main.set("day_time", 13.0)
	await _wait(30)
	# The season eases in over seconds: be there at once.
	VegetationEnvironmentSync.apply_now()
	await _wait(6)


## What the trees' materials are told about autumn, a line a species.
func _leaf_state(tag: String) -> void:
	var seen := {}
	for n in _main.get_tree().root.find_children("Bulk_*", "MultiMeshInstance3D", true, false):
		var mi := n as MultiMeshInstance3D
		var sid := str(mi.get_meta("veg_species", ""))
		if sid not in ["red_oak", "sugar_maple", "red_maple", "hickory", "white_pine", "viburnum", "witch_hazel"]:
			continue
		var mats: Array = [mi.material_override] if mi.material_override != null else []
		if mi.multimesh != null and mi.multimesh.mesh != null:
			for i in mi.multimesh.mesh.get_surface_count():
				mats.append(mi.multimesh.mesh.surface_get_material(i))
		for m: Variant in mats:
			var sm := m as ShaderMaterial
			if sm == null or sm.shader == null or sm.get_shader_parameter("leaf_coverage") == null:
				continue
			var key := "%s %s" % [sid, sm.shader.resource_path.get_file()]
			if not seen.has(key):
				seen[key] = "autumn %s decid %s leaf %s warm %s orange %s hot %s" % [sm.get_shader_parameter("autumn"),
					sm.get_shader_parameter("deciduousness"), sm.get_shader_parameter("leaf_coverage"),
					sm.get_shader_parameter("autumn_warm"), sm.get_shader_parameter("autumn_orange"), sm.get_shader_parameter("autumn_hot")]
	for k: String in seen:
		print("new-england leaf %s %s: %s" % [tag, k, seen[k]])


## The nearest open, fairly level 70 m circle.
func _open_flat(from: Vector2) -> Vector2:
	var best := from + Vector2(0.0, -90.0)
	var best_s := INF
	for ring in range(2, 9):
		for k in 12:
			var q := from + Vector2(cos(TAU * k / 12.0), sin(TAU * k / 12.0)) * float(ring) * 60.0
			var lo := INF
			var hi := -INF
			for j in 16:
				var p := q + Vector2(cos(TAU * j / 16.0), sin(TAU * j / 16.0)) * (70.0 if j % 2 == 0 else 35.0)
				lo = minf(lo, _gy(p.x, p.y))
				hi = maxf(hi, _gy(p.x, p.y))
			var plants := int(_loader.call("count_all_bulk_in_polygon", VegetationPaint.circle_polygon(q, 100.0, 24)))
			var sc := (hi - lo) + float(plants) * 0.1 + float(ring) * 0.5
			if sc < best_s:
				best_s = sc
				best = q
	return best


func _count_nodes(root: Node, prefix: String) -> int:
	var n := 0
	for c in root.get_children():
		if str(c.name).begins_with(prefix):
			n += (c as MultiMeshInstance3D).multimesh.instance_count if c is MultiMeshInstance3D else 1
	return n


func run(main: Node, harness: Node) -> Dictionary:
	_main = main
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	_loader = main.find_child("TerrainLoader", true, false)
	var tb: Control = main.find_child("EditToolbarUI", true, false)
	var layer: Object = _loader.get("_vegetation_layer") if _loader != null else null
	_ok(_loader != null and tb != null and layer != null, "loader, toolbar and painted plants")
	if not _fails.is_empty():
		return {"ok": false, "failures": _fails}
	main.set("time_scale", 0.0)
	# Judged in the plain look, whatever style the player has on.
	RenderStylePrefs.use_path_for_test("user://new_england_style.cfg")
	var player := main.get_node("Player") as Node3D
	var c := _open_flat(Vector2(player.global_position.x, player.global_position.z))
	print("new-england at %s" % c)
	_cam = Camera3D.new()
	_cam.far = 3000.0
	_cam.fov = 62.0
	main.add_child(_cam)
	main.call("push_camera_claim", "new_england_check", {"camera_id": _cam.get_instance_id()})

	# --- The mix -------------------------------------------------------------
	var patch := VegetationPaint.circle_polygon(c, 62.0, 40)
	_loader.call("clear_vegetation_in_polygon", patch)
	var mix_id := OS.get_environment("NEF_MIX") if OS.has_environment("NEF_MIX") else "new_england"
	var mix := VegMix.preset(mix_id)
	var t0 := Time.get_ticks_msec()
	# Replace the map's moss: this is another forest's floor.
	_loader.call("set_paint_mix", mix)
	var planted := int(_loader.call("populate_vegetation", patch, {"mix": mix, "seed": 11, "density": 1.0}))
	print("new-england planted %d in %d ms" % [planted, Time.get_ticks_msec() - t0])
	await _wait(120)
	var kinds := {}
	var conifer := 0
	var broad := 0
	var bulk: Dictionary = layer.get("bulk")
	for sid: String in bulk:
		for r: Dictionary in (bulk[sid] as Array):
			if Vector2(float(r["x"]), float(r["z"])).distance_to(c) < 62.0:
				kinds[sid] = int(kinds.get(sid, 0)) + 1
				match VegSpeciesCatalog.mesh_family(sid):
					"pine": conifer += 1
					"deciduous": broad += 1
	print("new-england stand: ", kinds)
	for sid: String in (mix["trees"] as Dictionary):
		if float(mix["trees"][sid]) >= 0.06:
			_ok(int(kinds.get(sid, 0)) > 0, "%s stands in it (%d)" % [sid, int(kinds.get(sid, 0))])
	_ok(conifer > 10 and broad > 20, "conifers and broadleaves mixed (%d, %d)" % [conifer, broad])
	var dead: Node = main.find_child("Deadwood", true, false)
	_ok(dead != null, "a deadwood root")
	if dead != null:
		print("new-england rocks %d logs %d stumps %d" % [_count_nodes(dead, "Rocks"), _count_nodes(dead, "Logs"), _count_nodes(dead, "Stumps")])
		_ok(_count_nodes(dead, "Rocks") > 0, "rocks on the floor")
	var ff: Dictionary = _loader.get("_forest_floor")
	_ok(not ff.is_empty() and float(_loader.call("_forest_floor_effective")) > 0.5, "leaf litter is on")
	for path in ["res://vegetation/forest_rock.gdshader", "res://core/terrain/terrain_detail.gdshader", "res://vegetation/foliage.gdshader"]:
		var sh := load(path) as Shader
		_ok(RenderingServer.get_shader_parameter_list(sh.get_rid()).size() > 0, "%s compiles" % path.get_file())

	# Stand where no trunk is within 3 m.
	var eye := c + Vector2(0.0, 24.0)
	for k in 110:
		var q := c + Vector2(cos(float(k) * 2.4), sin(float(k) * 2.4)) * (4.0 + float(k) * 0.4)
		var free := true
		for sid: String in bulk:
			if VegSpeciesCatalog.mesh_family(sid) in ["pine", "deciduous", "shrub"]:
				for r: Dictionary in (bulk[sid] as Array):
					if Vector2(float(r["x"]), float(r["z"])).distance_to(q) < (6.5 if VegSpeciesCatalog.mesh_family(sid) == "pine" else 3.5):
						free = false
						break
			if not free:
				break
		if free:
			eye = q
			break
	# A planted horse chestnut by the edge: brown weeks before the wood turns.
	var hc := c + Vector2(22.0, 76.0)
	_ok(bool(_loader.call("place_single_vegetation", "horse_chestnut", hc.x, hc.y, {"seed": 3})), "a horse chestnut is planted")
	for stop: Array in [[6, 20, "june"], [9, 5, "september"], [10, 14, "october"], [1, 20, "january"]]:
		if OS.has_environment("NEF_ONLY") and str(stop[2]) not in OS.get_environment("NEF_ONLY").split(","):
			continue
		await _date(int(stop[0]), int(stop[1]))
		var tag := str(stop[2])
		if tag != "june":
			_leaf_state(tag)
		_look(eye, 1.7, eye + Vector2(-9.0, -14.0), 1.0)
		await _shot(tag + "_eye")
		if tag == "june" or tag == "october":
			_look(eye, 1.7, eye + Vector2(0.6, -2.4), 0.0)
			await _shot(tag + "_floor")
			_look(eye, 1.7, eye + Vector2(10.0, 12.0), 0.6)
			await _shot(tag + "_eye2")
		if tag == "september":
			_look(hc + Vector2(6.0, 28.0), 1.7, hc, 9.0)
			await _shot("september_chestnut")
		_look(c + Vector2(0.0, 105.0), 9.0, c, 9.0)
		await _shot(tag + "_edge")
	if OS.has_environment("NEF_ONLY"):
		main.call("pop_camera_claim", "new_england_check")
		return {"ok": _fails.is_empty(), "failures": _fails}
	await _date(6, 20)
	dead = main.find_child("Deadwood", true, false)
	if dead != null:
		for ch in dead.get_children():
			if str(ch.name).begins_with("Rocks"):
				var mm := (ch as MultiMeshInstance3D).multimesh
				var big := 0
				for i in mm.instance_count:
					if mm.get_instance_transform(i).basis.x.length() > mm.get_instance_transform(big).basis.x.length():
						big = i
				var o := mm.get_instance_transform(big).origin
				_look(Vector2(o.x + 2.6, o.z + 2.2), 1.5, Vector2(o.x, o.z), 0.3)
				await _shot("rock")
				break
	_look(eye, 1.7, eye + Vector2(-9.0, -14.0), -2.0)
	var on_ms := await _gpu()
	var keep: float = float(_loader.get("_forest_floor_strength"))
	_loader.set("_forest_floor_strength", 0.0)
	_loader.call("_push_floor_moss")
	var off_ms := await _gpu()
	_loader.set("_forest_floor_strength", keep)
	_loader.call("_push_floor_moss")
	var on2 := await _gpu()
	print("new-england litter GPU: on %.2f / off %.2f / on %.2f ms" % [on_ms, off_ms, on2])

	# --- The Hedge tool, real clicks ------------------------------------------
	_loader.call("clear_vegetation_in_polygon", patch)
	await _wait(10)
	_look(c + Vector2(0.0, 24.0), 22.0, c, 0.0)
	await _wait(10)
	var vp := main.get_viewport()
	var size := vp.get_visible_rect().size
	tb.call("open_with_section", "veg")
	await _wait(4)
	tb.call("_set_active_tool", "veg_hedge")
	tb.call("set_hedge_kind", "hedge_yew")
	await _wait(4)
	var pts := [Vector2(0.36, 0.62), Vector2(0.55, 0.60), Vector2(0.62, 0.45)]
	var world: PackedVector2Array = []
	for p: Vector2 in pts:
		var w: Variant = tb.call("_pick_at", p * size)
		_ok(w is Vector3, "the hedge point is on the ground")
		if w is Vector3:
			world.append(Vector2((w as Vector3).x, (w as Vector3).z))
		await HarnessInputScript.click(vp, p * size)
		await _wait(4)
	await _shot("hedge_drawing")
	await HarnessInputScript.key(vp, KEY_ENTER)
	await _wait(40)
	var recs: Array = (layer.get("bulk") as Dictionary).get("hedge_yew", [])
	var want := VegHedge.length_m(world, false) / VegShrubBuilder.HEDGE_SECTION_M
	_ok(recs.size() > 0 and absf(float(recs.size()) - want) < 3.0,
		"Enter plants the hedge along the line (%d sections for %.1f)" % [recs.size(), want])
	var worst := 0.0
	for r: Dictionary in recs:
		var q := Vector2(float(r["x"]), float(r["z"]))
		var best := INF
		for i in world.size() - 1:
			best = minf(best, q.distance_to(Geometry2D.get_closest_point_to_segment(q, world[i], world[i + 1])))
		worst = maxf(worst, best)
	_ok(worst < 0.3, "every section is on the line (worst %.2f m off)" % worst)
	await _shot("hedge_planted")
	print("new-england ", UiAudit.summary_line(UiAudit.run(main.get_viewport())))
	await HarnessInputScript.key(vp, KEY_Z, true)
	await _wait(10)
	_ok(((layer.get("bulk") as Dictionary).get("hedge_yew", []) as Array).is_empty(), "Ctrl+Z takes the hedge back")
	# The seven hedges and a row of shrubs, for the eye.
	tb.call("_exit_mode")
	var z := c.y - 8.0
	for hid: String in VegSpeciesCatalog.HEDGE_IDS:
		_loader.call("plant_hedge", PackedVector2Array([Vector2(c.x - 9.0, z), Vector2(c.x + 1.0, z)]), false, hid, {})
		z += 3.4
	z = c.y - 10.0
	var i := 0
	for sid: String in VegSpeciesCatalog.SHRUB_IDS + ["blackberry", "salal"]:
		_loader.call("place_single_vegetation", sid, c.x + 5.0 + float(i % 4) * 3.4, z + float(i / 4) * 4.4, {"seed": 5})
		i += 1
	await _wait(60)
	_look(c + Vector2(2.0, 27.0), 5.0, c + Vector2(2.0, 0.0), 0.0)
	await _shot("shrubs_and_hedges")
	_look(c + Vector2(13.0, 17.0), 1.7, c + Vector2(8.0, 0.0), 0.6)
	await _shot("shrubs_eye")
	print("new-england hedge ground: camera %.1f, front hedge %.1f, back %.1f" % [_gy(c.x - 3.0, c.y + 22.0),
		_gy(c.x - 4.0, c.y + 12.4), _gy(c.x - 4.0, c.y - 8.0)])
	_look(c + Vector2(5.0, 19.0), 2.2, c + Vector2(-4.0, 4.0), 0.8)
	await _shot("hedges_eye")
	main.call("pop_camera_claim", "new_england_check")
	_cam.queue_free()
	print("new-england: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "failures": _fails}
