extends RefCounted

## Ruins and reclamation (F-045) on a real world (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/ruins_look_check.gd -Label ruins_look -Timeout 900
## and the same with -UserArgs @("--window-size=1280x720"), and on berlin.
##   - nothing ruined: the street's materials do not take the look and every ruin
##     global is 0 (the look is part of the wall and roof shaders, behind that);
##   - the years move without a mesh being built: the same block meshes, another
##     picture each time, and at 0 years the first picture again;
##   - one house with a record of its own rebuilds only the block it stands in;
##   - a painted region rebuilds the street, Undo puts it back;
##   - "from a date" follows the clock, also backwards;
##   - a town left long ago is dark at night;
##   - the world's file is written and read back the same;
##   - the Ruins block in Settings -> Terrain with REAL clicks and a real drag;
##   - what the ruined street costs on the GPU, at 60 and at 300 years;
##   - the look itself: street, close and air at 0 / 20 / 60 / 150 / 300 years,
##     bleak and verdant, after a fire and a flood, two at night (m_*.png), a
##     roof painted from the aerial photo and a wall with a photo on it;
##   - a sun and shade study gives the same numbers at 300 years as at 0.
## Shots under screenshots\ruins_look\. Env RLC_SKIP=matrix,study,panel leaves parts out.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _dir := "user://screenshots/ruins_look"
var _tree: SceneTree
var _main: Node
var _cam: Camera3D


func _ok(cond: bool, what: String) -> void:
	print("ruins-check %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func run(main: Node, harness: Node) -> Dictionary:
	_tree = main.get_tree()
	_main = main
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var loader: Node = main.get_node_or_null("TerrainLoader")
	if loader == null:
		_ok(false, "TerrainLoader is up")
		return {"ok": false, "failures": _fails}
	main.set("time_scale", 0.0)
	main.set("day_time", 13.0)
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var player := main.get_node_or_null("Player") as Node3D
	if player != null:
		player.process_mode = Node.PROCESS_MODE_DISABLED
	_cam = Camera3D.new()
	_cam.far = 6000.0
	_cam.fov = 60.0
	main.add_child(_cam)
	main.call("push_camera_claim", "ruins_check", {"camera_id": _cam.get_instance_id(), "hide_player_mesh": true})
	loader.call("set_vegetation_hidden_transient", true)

	var ruins: RuinRuntime = loader.call("ruins")
	var layer := ruins.layer
	var world0 := layer.serialize()
	layer.replace_with({"world": {}})
	await _settle(ruins)
	var house := _house(loader)
	_ok(not house.is_empty(), "found a street to look at (%s)" % house.get("tag", "none"))
	if house.is_empty():
		return {"ok": false, "failures": _fails}
	var c: Vector2 = house["block_c"]

	# ---- nothing ruined --------------------------------------------------------
	_ok(_shaders(loader) == [true, true], "nothing ruined: the street runs the plain wall and roof shaders")
	_ok(_all_zero(ruins), "nothing ruined: every ruin global is 0")
	_aim(c, house)
	await _wait(2.5)
	var first := await _grab("01_years_0")
	var noise := _diff(first, await _grab(""))

	# ---- the years, with no mesh built -----------------------------------------
	var ids := _ids(loader)
	var last := first
	for y: float in [5.0, 20.0, 60.0, 150.0, 300.0]:
		layer.set_world({"on": true, "mode": "years", "years": y, "verdancy": 1.0})
		await _wait(0.6)
		var img := await _grab("02_years_%d" % int(y))
		var moved := _diff(last, img)
		if true:
			_ok(moved > noise * 2.0 + 0.2, "%d years look different from the step before (%.2f, two grabs alike %.2f)" % [int(y), moved, noise])
		last = img
	_ok(_ids(loader) == ids, "no mesh was built for any of it (%d blocks)" % ids.size())
	_ok(_shaders(loader) == [false, false], "the street's materials take the look")
	var w: Vector4 = ruins.pushed()["ruin_world"]
	_ok(w.x == 300.0 and w.w == 1.0, "the shaders were given 300 years (%s)" % w)
	_ok((ruins.pushed()["ruin_look"] as Vector4).w == 1.0, "and may leave fallen parts out")
	await _air(c, "03_air_years_300")
	_aim(c, house)
	await _wait(0.5)
	for yrs: float in [60.0, 300.0]:
		var cost: Array = []
		for i in 5:   # alternated: the scene's own cost drifts by milliseconds over a minute
			layer.set_world({"on": true, "years": yrs, "verdancy": 1.0})
			await _wait(0.4)
			var on_ms := await _gpu_ms()
			layer.set_world({"on": false, "years": 0.0})
			await _wait(0.4)
			cost.append(on_ms - await _gpu_ms())
		cost.sort()
		print("ruins-check: GPU at %d years, ruined less whole, five pairs: %s ms" % [int(yrs), str(cost.map(func(v: float) -> float: return snappedf(v, 0.01)))])
		_ok(cost[2] < COST_MAX_MS, "the street at %d years costs under %.1f ms of GPU (%+.2f)" % [int(yrs), COST_MAX_MS, cost[2]])
	layer.set_world({"on": false, "years": 0.0, "verdancy": 0.0})
	await _wait(0.8)
	var back := await _grab("04_back_to_0")
	_ok(_shaders(loader) == [true, true] and _all_zero(ruins), "back at 0 years: plain materials and zeros again")
	# Minutes lie between the first picture and this one (light and haze drift).
	_ok(_diff(first, back) < 1.0, "and near enough the first picture again (%.2f)" % _diff(first, back))
	# Back to back: materials that take the look draw a sound street as it was.
	var mats0 := _mats(loader)
	var p0 := await _grab("")
	for m: Material in mats0:
		BuildingBuilder.set_ruin_look(m, true)
	await _wait(0.3)
	var p1 := await _grab("")
	for m: Material in mats0:
		BuildingBuilder.set_ruin_look(m, false)
	await _wait(0.3)
	var p2 := await _grab("")
	_ok(_diff(p0, p1) <= maxf(_diff(p0, p2), noise) * 1.5 + 0.02,
		"at 0 years a material that takes the look draws the plain picture (%.3f, plain to plain %.3f)" % [_diff(p0, p1), _diff(p0, p2)])

	# ---- what each kind of damage does -------------------------------------------
	for d: Array in [["fire", 0.8], ["flood_m", 1.6]]:
		layer.set_world({"on": true, "years": 3.0, "fire": 0.0, "flood_m": 0.0, d[0]: d[1]})
		await _wait(0.6)
		var dimg := await _grab("05_%s" % d[0])
		_ok(_diff(first, dimg) > noise * 2.0 + 0.2, "%s shows (%.2f)" % [d[0], _diff(first, dimg)])
	layer.set_world({"on": false, "years": 0.0, "fire": 0.0, "flood_m": 0.0})
	var skip := OS.get_environment("RLC_SKIP").split(",", false)
	if not ("matrix" in skip):
		await _matrix(layer, loader, house, noise)
		await _photo_wall(layer, loader, house, noise)
		_aim(c, house)
		await _wait(0.5)

	# ---- one house of its own ------------------------------------------------------
	await _settle(ruins)
	ids = _ids(loader)
	var mats := _mats(loader)
	var t0 := Time.get_ticks_usec()
	layer.set_building(house["tag"], {"years": 120.0, "verdancy": 1.0})
	await _settle(ruins)
	var ids2 := _ids(loader)
	var changed: Array = []
	for k: String in ids:
		if ids2.get(k, 0) != ids[k]:
			changed.append(k)
	var may := RuinRuntime.blocks_of_tags(PackedStringArray([house["tag"]]))
	var names: Array = []
	for k: Vector2i in may:
		names.append(BuildingBuilder.block_name(k))
	_ok(ids2.size() == ids.size() and not changed.is_empty() and changed.all(func(k: String) -> bool: return k in names),
		"one house's record rebuilds its block alone (%s of %d)" % [changed, ids.size()])
	_ok(_mats(loader) == mats, "the rebuilt block wears the street's own materials")
	_ok(_shaders(loader) == [false, false], "and the street's materials take the look")
	print("ruins-check: one house took %.2f s from the edit, with the 0.4 s wait" % ((Time.get_ticks_usec() - t0) / 1e6))
	await _wait(0.5)
	var one := await _grab("06_one_house")
	_ok(_diff(first, one) > noise + 0.05, "that house shows it (%.2f)" % _diff(first, one))
	layer.set_building(house["tag"], {})
	await _settle(ruins)
	_ok(_shaders(loader) == [true, true], "cleared: plain materials again")

	# ---- a region --------------------------------------------------------------------
	var poly := PackedVector2Array([c + Vector2(-80, -80), c + Vector2(80, -80), c + Vector2(80, 80), c + Vector2(-80, 80)])
	_ok(layer.paint_region(poly, {"years": 80.0, "verdancy": 0.8}), "a region is painted")
	await _settle(ruins)
	await _air(c, "07_region_air")
	_ok(layer.own_for(house["tag"], house["c"]).get("years", 0.0) == 80.0, "the house in it has the region's years")

	# ---- the file --------------------------------------------------------------------
	layer.set_world({"on": true, "mode": "years", "years": 12.0, "quake": 0.3})
	ruins.flush()
	var read := RuinLayer.new()
	read.load_from(layer.path)
	_ok(JSON.stringify(read.serialize()) == JSON.stringify(layer.serialize()) and read.world["years"] == 12.0 and read.regions.size() == 1,
		"the world's file reads back the same")
	layer.undo_region()
	layer.set_world({"on": false, "years": 0.0, "quake": 0.0})
	await _settle(ruins)
	_ok(not layer.has_own() and _shaders(loader) == [true, true], "Undo takes the region away")

	# ---- by date ----------------------------------------------------------------------
	_aim(c, house)
	var year0 := int(main.get("year"))
	layer.set_world({"on": true, "mode": "date", "abandoned_y": float(year0 - 30), "verdancy": 0.8})
	await _wait(0.6)
	_ok(absf((ruins.pushed()["ruin_world"] as Vector4).x - (ruins.now_y() - float(year0 - 30))) < 0.01,
		"left 30 years ago: the years come off the clock (%.2f)" % (ruins.pushed()["ruin_world"] as Vector4).x)
	main.set("year", year0 - 40)
	await _wait(0.6)
	_ok(not ruins.is_active() and _shaders(loader) == [true, true], "scrubbed to before that year the street is whole")
	main.set("year", year0)
	await _wait(0.6)
	_ok(ruins.is_active(), "and back it is ruined again")

	# ---- the night ----------------------------------------------------------------------
	main.set("day_time", 22.5)
	layer.set_world({"on": false, "mode": "years", "years": 0.0})
	await _wait(2.5)
	var lit := _warm(await _grab("08_night_lived_in"))
	layer.set_world({"on": true, "years": 40.0})
	await _wait(1.0)
	var dark := _warm(await _grab("09_night_ruined"))
	_ok(dark < lit * 0.5, "no lit windows in a town left 40 years ago (warm pixels %d, lived in %d)" % [dark, lit])
	main.set("day_time", 13.0)
	layer.set_world({"on": false, "years": 0.0, "verdancy": 0.0})
	await _wait(0.5)

	# ---- the settings, by hand ------------------------------------------------------------
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	if not ("study" in skip):
		await _study_same(layer, ruins, house)
	if not ("panel" in skip):
		await _panel(layer)

	loader.call("set_vegetation_hidden_transient", false)
	layer.replace_with(world0)
	await _settle(ruins)
	RenderStylePrefs.set_style(style0)
	main.call("pop_camera_claim", "ruins_check")
	_cam.queue_free()
	return {"ok": _fails.is_empty(), "failures": _fails}


const COST_MAX_MS := 1.5
const MATRIX := [
	["y20", {"years": 20.0, "verdancy": 0.6}],
	["y60_bleak", {"years": 60.0, "verdancy": 0.05}],
	["y60_verdant", {"years": 60.0, "verdancy": 0.95}],
	["y150_bleak", {"years": 150.0, "verdancy": 0.05}],
	["y150_verdant", {"years": 150.0, "verdancy": 0.95}],
	["y300_bleak", {"years": 300.0, "verdancy": 0.05}],
	["y300_verdant", {"years": 300.0, "verdancy": 0.95}],
	["fire", {"years": 4.0, "verdancy": 0.3, "fire": 0.85}],
	["flood", {"years": 4.0, "verdancy": 0.3, "flood_m": 1.8}],
]


func _view(view: String, house: Dictionary) -> void:
	var h: Vector2 = house["c"]
	var c: Vector2 = house["block_c"]
	var gy := TerrainSurfaceQuery.ground_height_at(_main, h.x, h.y)
	match view:
		"street":
			_aim(c, house)
		"close":
			var r := float(house["r"])
			_cam.global_position = Vector3(h.x + r * 0.5 + 7.0, gy + 2.2, h.y + r * 0.5 + 9.0)
			_cam.look_at(Vector3(h.x, gy + 3.2, h.y), Vector3.UP)
		_:
			var cy := TerrainSurfaceQuery.ground_height_at(_main, c.x, c.y)
			_cam.global_position = Vector3(c.x + 70.0, cy + 60.0, c.y + 90.0)
			_cam.look_at(Vector3(c.x, cy, c.y), Vector3.UP)


## The look, condition by condition, from three views; every one must show.
func _matrix(layer: RuinLayer, loader: Node, house: Dictionary, noise: float) -> void:
	var off := {"on": false, "mode": "years", "years": 0.0, "verdancy": 0.5, "fire": 0.0, "flood_m": 0.0}
	for view: String in ["street", "close", "air"]:
		_view(view, house)
		layer.set_world(off)
		await _wait(1.2)
		var plain := await _grab("m_%s_y0" % view)
		var weak: Array = []
		var prev := plain
		for cond: Array in MATRIX:
			var w := off.duplicate()
			w.merge(cond[1], true)
			w["on"] = true
			layer.set_world(w)
			await _wait(0.6)
			var img := await _grab("m_%s_%s" % [view, cond[0]])
			if _diff(plain, img) < noise * 2.0 + 0.2 or _diff(prev, img) < noise + 0.05:
				weak.append("%s %.2f" % [cond[0], _diff(plain, img)])
			prev = img
		_ok(weak.is_empty(), "%s view: all %d conditions show, each unlike the one before %s" % [view, MATRIX.size(), str(weak)])
		if view == "air":
			var roof := (BuildingBuilder.block_meshes(loader.get("_buildings_root"))[0] as MeshInstance3D).get_surface_override_material(1) as ShaderMaterial
			if bool(roof.get_shader_parameter("use_ortho")):
				layer.set_world({"on": true, "years": 60.0, "verdancy": 0.95, "fire": 0.0, "flood_m": 0.0})
				await _wait(0.6)
				var aged := await _grab("")
				_ok(_diff(plain, aged) > noise * 2.0 + 0.2, "roofs painted from the aerial photo age too (%.2f)" % _diff(plain, aged))
			else:
				print("ruins-check: not tested - no roof here is painted from the aerial photo")
	# Two at night: an old town has no lit windows and still reads as broken.
	_view("street", house)
	_main.set("day_time", 22.5)
	layer.set_world(off)
	await _wait(2.5)
	var n0 := await _grab("m_night_y0")
	layer.set_world({"on": true, "years": 150.0, "verdancy": 0.95, "fire": 0.0, "flood_m": 0.0})
	await _wait(1.0)
	var n1 := await _grab("m_night_y150_verdant")
	_ok(_warm(n1) < maxi(_warm(n0), 1) and _diff(n0, n1) > 0.05, "at night the old town is dark and still another picture (warm %d of %d, %.2f)" % [_warm(n1), _warm(n0), _diff(n0, n1)])
	_main.set("day_time", 13.0)
	layer.set_world(off)
	await _wait(2.0)


## A wall with a photo on it (a styled house's facade strip) ages like any other.
func _photo_wall(layer: RuinLayer, loader: Node, house: Dictionary, noise: float) -> void:
	var img := Image.create(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		for x in 64:
			img.set_pixel(x, y, Color(0.75, 0.62, 0.42) if (x / 16 + y / 16) % 2 == 0 else Color(0.62, 0.70, 0.78))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	var walls: Array = []
	for b in BuildingBuilder.block_meshes(loader.get("_buildings_root")):
		var m := b.get_surface_override_material(0) as ShaderMaterial
		if not walls.has(m):
			walls.append(m)
	for m: ShaderMaterial in walls:
		m.set_shader_parameter("use_wall_tex", true)
		m.set_shader_parameter("wall_tex", tex)
	_view("close", house)
	layer.set_world({"on": false, "years": 0.0})
	await _wait(1.0)
	var plain := await _grab("m_photo_wall_y0")
	layer.set_world({"on": true, "years": 60.0, "verdancy": 0.3})
	await _wait(0.6)
	var aged := await _grab("m_photo_wall_y60")
	_ok(_diff(plain, aged) > noise * 2.0 + 0.5, "a wall with a photo on it ages too (%.2f)" % _diff(plain, aged))
	for m: ShaderMaterial in walls:
		m.set_shader_parameter("use_wall_tex", false)
		m.set_shader_parameter("wall_tex", null)
	layer.set_world({"on": false, "years": 0.0})
	await _wait(0.5)


## A sun and shade study must not see a hole: the same numbers at 300 years as at 0.
func _study_same(layer: RuinLayer, ruins: RuinRuntime, house: Dictionary) -> void:
	if not SolarAccessGpu.available():
		print("ruins-check: not tested - sun and shade needs Forward+")
		return
	_main.call("toggle_solar_access")
	await _wait(0.6)
	var dock := _main.get_node_or_null("UILayer/SolarAccessDock")
	_ok(dock != null, "the sun and shade dock opens")
	if dock == null:
		return
	dock.call("set_temporary", true)
	for kv: Array in [["size_m", 60.0], ["cell_m", 1.0], ["period", "day"], ["accuracy", 0], ["clouds", false], ["trees", false]]:
		dock.call("set_option", kv[0], kv[1])
	dock.set("_pick", house["c"])
	var got: Array = []
	var whole := true
	for yrs: float in [300.0, 0.0]:
		layer.set_world({"on": yrs > 0.0, "mode": "years", "years": yrs, "verdancy": 0.9})
		await _wait(0.8)
		if yrs > 0.0:
			_ok((ruins.pushed()["ruin_look"] as Vector4).w == 1.0, "before the study the street has its holes")
		dock.call("start_now")
		var st: SolarAccessStudy = dock.call("study")
		var t := Time.get_ticks_msec()
		while st.is_running() and Time.get_ticks_msec() - t < 240000:
			if yrs > 0.0 and (ruins.pushed()["ruin_look"] as Vector4).w != 0.0:
				whole = false
			await _tree.process_frame
		await _wait(0.5)
		got.append((st.result.data as PackedFloat32Array).duplicate() if st.result != null else PackedFloat32Array())
		if yrs > 0.0:
			ruins.refresh()
			_ok(whole and (ruins.pushed()["ruin_look"] as Vector4).w == 1.0, "while it measured nothing was cut away, and after it the holes are back")
	var a: PackedFloat32Array = got[0]
	var b: PackedFloat32Array = got[1]
	var worst := 0.0
	for i in mini(a.size(), b.size()):
		worst = maxf(worst, absf(a[i] - b[i]))
	_ok(a.size() > 0 and a.size() == b.size() and worst == 0.0, "the study at 300 years equals the study at 0 years (%d values, largest difference %.6f)" % [a.size(), worst])
	dock.call("set_temporary", false)
	dock.call("close")
	layer.set_world({"on": false, "years": 0.0})
	await _wait(0.5)


func _panel(layer: RuinLayer) -> void:
	var vp := _main.get_viewport()
	if is_instance_valid(CursorController):
		CursorController.set_paused(true)
	_main.call("open_settings_page", "Terrain")
	await _wait(0.6)
	var settings: Node = null
	for n in _main.find_children("*", "", true, false):
		if n.has_method("reveal_control") and n.has_method("open_page"):
			settings = n
			break
	var panel := _main.find_child("RuinsPanel", true, false) as Control
	_ok(panel != null and settings != null, "the Ruins block is on the Terrain page")
	if panel == null or settings == null:
		return
	var years := panel.find_child("ruins_years", true, false) as HSlider
	await settings.call("reveal_control", years)
	await _wait(0.5)
	_ok(panel.is_visible_in_tree() and years.size.x >= 60.0, "its sliders have room (%.0f px)" % years.size.x)
	var r := years.get_global_transform()
	await HI.drag(vp, r * Vector2(2.0, years.size.y * 0.5), r * Vector2(years.size.x * 0.5, years.size.y * 0.5))
	await _wait(0.5)
	var y := float(layer.world["years"])
	_ok(bool(layer.world["on"]) and y > 60.0 and y < 190.0, "half of the years slider is about 125 years (%.0f)" % y)
	await _grab("10_panel")
	var chk := panel.find_child("ruins_from_date", true, false) as CheckBox
	await settings.call("reveal_control", chk)
	await _wait(0.2)
	await HI.click(vp, HI.center_of(chk))
	await _wait(0.4)
	var date := panel.find_child("ruins_date", true, false) as SpinBox
	_ok(str(layer.world["mode"]) == "date" and date.is_visible_in_tree() and not years.editable,
		"From a date: its year shows and the years slider rests")
	await HI.click(vp, HI.center_of(chk))
	await _wait(0.3)
	var preset := panel.find_child("ruins_preset", true, false) as OptionButton
	_ok(str(preset.get_selected_metadata()) == "custom", "moved by hand: the condition reads Your own")
	var fire := panel.find_child("ruins_fire", true, false) as HSlider
	await settings.call("reveal_control", fire)
	await _wait(0.4)
	var f := fire.get_global_transform()
	await HI.drag(vp, f * Vector2(2.0, fire.size.y * 0.5), f * Vector2(fire.size.x * 0.8, fire.size.y * 0.5))
	await _wait(0.4)
	_ok(float(layer.world["fire"]) > 0.5, "the Fire slider under Damage (%.2f)" % float(layer.world["fire"]))
	await _grab("11_panel_damage")
	var audit := UiAudit.run(vp)
	print("ruins-check: %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the page passes the layout audit")
	for i in preset.item_count:
		if str(preset.get_item_metadata(i)) == "lived_in":
			preset.select(i)
			preset.item_selected.emit(i)
	await _wait(0.5)
	_ok(not layer.needs_look(2026.0), "Lived in puts everything back")
	HI.key(vp, KEY_ESCAPE)
	await _wait(0.4)


# ---------------------------------------------------------------- helpers ----

func _wait(s: float) -> void:
	await _tree.create_timer(s).timeout


func _settle(ruins: RuinRuntime) -> void:
	await _wait(0.15)
	while ruins.is_busy():
		await _tree.process_frame
	await _wait(0.4)


func _ids(loader: Node) -> Dictionary:
	var out := {}
	for b in BuildingBuilder.block_meshes(loader.get("_buildings_root")):
		out[str(b.name)] = b.mesh.get_instance_id()
	return out


func _mats(loader: Node) -> Array:
	var out: Array = []
	for b in BuildingBuilder.block_meshes(loader.get("_buildings_root")):
		for s in 2:
			var m := b.get_surface_override_material(s)
			if not out.has(m):
				out.append(m)
	return out


## [walls plain, roofs plain] over every block: plain = the material does not take the look.
func _shaders(loader: Node) -> Array:
	var wall := true
	var roof := true
	for b in BuildingBuilder.block_meshes(loader.get("_buildings_root")):
		wall = wall and not BuildingBuilder.has_ruin_look(b.get_surface_override_material(0))
		roof = roof and not BuildingBuilder.has_ruin_look(b.get_surface_override_material(1))
	return [wall, roof]


func _all_zero(ruins: RuinRuntime) -> bool:
	for v: Vector4 in ruins.pushed().values():
		if v != Vector4.ZERO:
			return false
	return true


## The 120 m cell with the most houses, and the house nearest its middle.
func _house(loader: Node) -> Dictionary:
	var cells := {}
	var all: Array = []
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
		all.append(h)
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


## From the south, over the gardens, down on the house in the middle.
func _aim(_c: Vector2, house: Dictionary) -> void:
	var h: Vector2 = house["c"]
	var gy := TerrainSurfaceQuery.ground_height_at(_main, h.x, h.y)
	var at := h + Vector2(16.0, 30.0)
	_cam.global_position = Vector3(at.x, maxf(gy, TerrainSurfaceQuery.ground_height_at(_main, at.x, at.y)) + 13.0, at.y)
	_cam.look_at(Vector3(h.x, gy + 2.5, h.y), Vector3.UP)


func _air(c: Vector2, name: String) -> void:
	var gy := TerrainSurfaceQuery.ground_height_at(_main, c.x, c.y)
	_cam.global_position = Vector3(c.x + 130.0, gy + 90.0, c.y + 150.0)
	_cam.look_at(Vector3(c.x, gy, c.y), Vector3.UP)
	await _wait(1.0)
	await _grab(name)


func _grab(name: String) -> Image:
	await _tree.process_frame
	await _tree.process_frame
	var img := _main.get_viewport().get_texture().get_image()
	if name != "":
		img.save_png("%s/%s.png" % [_dir, name])
	return img


## Mean difference of two pictures, in levels of 255.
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


func _warm(img: Image) -> int:
	var p := img.duplicate() as Image
	p.resize(960, 540, Image.INTERPOLATE_NEAREST)
	var n := 0
	for y in 540:
		for x in 960:
			var c := p.get_pixel(x, y)
			if c.r > 0.35 and c.r > c.b * 1.5:
				n += 1
	return n


func _gpu_ms() -> float:
	var vp := _main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	for i in 15:
		await _tree.process_frame
	var all: Array = []
	for i in 50:
		await _tree.process_frame
		all.append(RenderingServer.viewport_get_measured_render_time_gpu(vp))
	all.sort()
	return all[25]
