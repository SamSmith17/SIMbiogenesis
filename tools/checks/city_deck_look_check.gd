extends "res://tools/checks/city_decks_check.gd"

## What bridges look like on a real junction (F-058 phase 5c, sandbox):
##   tools\harness.ps1 -World w6acadacc41dc -RunScript res://tools/checks/city_deck_look_check.gd -Label city_deck_look -Timeout 900
## The deck shader compiled; every deck wears the one material, casts its shadow from
## its box and leaves its barriers out far off. Then pictures of the longest road
## bridge, a short one and a footbridge: from below, on top, from the side and 500 m
## off, at noon, at night, wet, in snow and 60 years ruined.
##   $env:CDL_GPU = "1"    what the look costs the graphics card against the plain look

const GPU_ADD_MS := 0.3
const LOOK_PARAMS := ["deck_noise_tex", "deck_plain", "deck_wet", "deck_white", "deck_bounce"]


func run(main: Node, harness: Node) -> Dictionary:
	_tree = main.get_tree()
	_dir = "user://screenshots/city_deck_look"
	var label := str(harness.get("_shots_label")).strip_edges() if harness != null and harness.get("_shots_label") != null else ""
	if not label.is_empty():
		_dir = "user://screenshots/" + label
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	_loader = main.get_node_or_null("TerrainLoader")
	var noon: float = floorf(float(main.call("get_absolute_hours")) / 24.0) * 24.0 + 11.0
	main.call("set_absolute_hours", noon)
	main.set("time_scale", 0.0)
	var rt: CityRuntime = _loader.call("city")
	if rt.streets_on():
		rt.set_streets(false)
		await _wait(1.0)
	_tree.root.get_node("SoiService").call("set_center_xz", SITE.x, SITE.y)
	await _wait(0.5)
	rt.set_streets(true)
	var t0 := Time.get_ticks_msec()
	_ok(await _ready_all(rt), "streets and bridges stand (%.0f s)" % (float(Time.get_ticks_msec() - t0) / 1000.0))
	var wn: Node = _loader.call("water_network")
	var calm := 0
	while calm < 120 and Time.get_ticks_msec() - t0 < 240000:
		calm = calm + 1 if rt.streets().is_settled() and not bool(wn.call("is_busy")) else 0
		await _tree.process_frame
	var ds: DeckSet = _loader.call("city_deck_set")
	if ds == null:
		_ok(false, "there are bridges")
		return _done()
	print("citydecklook: %s" % [rt.decks().stats])
	for k: String in rt.decks().stats:
		if k.begins_with("worst_"):
			_ok(float(rt.decks().stats[k]) <= ROW5_MS, "%s costs at most 3 ms a frame (%.2f)" % [k, float(rt.decks().stats[k])])

	# ---- the shader and what wears it ------------------------------------------------------
	var mat := CityDecks.warm_material()
	var names: Array = []
	for par in RenderingServer.get_shader_parameter_list(mat.shader.get_rid()):
		names.append(str(par.get("name", "")))
	_ok(not names.is_empty(), "the deck shader compiled (%d parameters)" % names.size())
	var missing: Array = LOOK_PARAMS.filter(func(n: String) -> bool: return not names.has(n))
	_ok(missing.is_empty(), "and has its look parameters (missing %s)" % [missing])
	_ok(RenderingServer.get_shader_parameter_list(CityStreets.warm_material().shader.get_rid()).size() > 0, "the street shader still compiles")
	var root: Node3D = rt.decks().get("_root")
	var other := 0
	var boxed := 0
	var decks := 0
	var cast_wrong := 0
	var far_wrong := 0
	var deck_tris := 0
	var rail_tris := 0
	for c in root.get_children():
		var mi := c as MeshInstance3D
		if mi == null or not str(mi.name).begins_with("Deck_"):
			continue
		decks += 1
		deck_tris += mi.mesh.get_faces().size() / 3
		if mi.material_override != mat:
			other += 1
		var shade := mi.get_node_or_null("Shade") as MeshInstance3D
		if shade != null:
			boxed += 1
			if mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF or shade.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
				cast_wrong += 1
		var more := mi.get_node_or_null("More") as MeshInstance3D
		if more != null:
			rail_tris += more.mesh.get_faces().size() / 3
			if more.material_override != mat:
				other += 1
			if more.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				cast_wrong += 1
			if more.visibility_range_end < 100.0 or more.visibility_range_end > 500.0:
				far_wrong += 1
	print("citydecklook: %d decks, %d with a shadow box, %d deck and %d barrier triangles" % [decks, boxed, deck_tris, rail_tris])
	_ok(decks > 0 and other == 0, "every deck and barrier wears the one material (%d do not)" % other)
	_ok(boxed == decks and cast_wrong == 0, "each casts its shadow from its box alone (%d of %d boxed, %d wrong)" % [boxed, decks, cast_wrong])
	_ok(far_wrong == 0, "barriers are left out far off (%d with no range)" % far_wrong)
	var rails := {}
	var made := {}
	for d: Dictionary in ds.decks:
		rails[str(d.get("rail", "?"))] = int(rails.get(str(d.get("rail", "?")), 0)) + 1
		made[str(d.get("made_of", "?"))] = int(made.get(str(d.get("made_of", "?")), 0)) + 1
	print("citydecklook: barriers %s, built of %s" % [rails, made])
	_ok(not rails.has("?") and not made.has("?"), "every deck knows its barrier and what it is built of")

	# ---- pictures --------------------------------------------------------------------------
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var cam := Camera3D.new()
	cam.far = 6000.0
	main.add_child(cam)
	cam.make_current()
	var st: CityStreets = rt.streets()
	var dry := {"wet": 0.0, "pool": 0.0, "snow": 0.0, "depth": 0.0}
	var long := _pick(ds, func(d: Dictionary) -> bool: return not d.get("foot", false), true)
	var short := _pick(ds, func(d: Dictionary) -> bool: return not d.get("foot", false) and str(d.get("made_of", "")) == DeckBuilder.STEEL, true)
	var foot := _pick(ds, func(d: Dictionary) -> bool: return bool(d.get("foot", false)), true)
	var ramp := _pick(ds, func(d: Dictionary) -> bool: return str(d.get("cls", "")).ends_with("_link"), true)
	st.set_look_override(dry)
	await _wait(1.0)
	await _views("01_noon", long, cam, ["below", "top", "side", "far", "end", "edge"])
	if not short.is_empty():
		await _views("02_steel", short, cam, ["below", "side", "top"])
	if not foot.is_empty():
		await _views("03_foot", foot, cam, ["side", "top"])
	if not ramp.is_empty():
		await _views("04_ramp", ramp, cam, ["side", "top", "end"])
	# The plain look, for the eye and for the cost.
	st.set_look_override({"wet": 0.0, "pool": 0.0, "snow": 0.0, "depth": 0.0, "plain": true})
	await _wait(0.6)
	_ok(CityDecks.look_sent().size() == 3 and float(CityDecks.look_sent()[2]) > 0.5, "the plain switch reaches the decks")
	await _views("05_plain", long, cam, ["below", "side"])
	st.set_look_override({"wet": 1.0, "pool": 0.7, "snow": 0.0, "depth": 0.0})
	await _wait(0.6)
	_ok((CityDecks.look_sent()[0] as Vector2).x > 0.9, "rain reaches the decks")
	await _views("06_wet", long, cam, ["top", "side"])
	st.set_look_override({"wet": 0.0, "pool": 0.0, "snow": 1.0, "depth": 0.3})
	await _wait(0.6)
	_ok((CityDecks.look_sent()[1] as Vector2).x > 0.9, "snow reaches the decks")
	await _views("07_snow", long, cam, ["top", "side", "below", "far"])
	st.set_look_override(dry)
	# Dusk and night: the underside must not be a black hole.
	main.call("set_absolute_hours", noon + 7.5)
	await _wait(1.5)
	await _views("08_dusk", long, cam, ["below", "side"])
	main.call("set_absolute_hours", noon + 12.0)
	await _wait(1.5)
	await _views("09_night", long, cam, ["below", "side", "top"])
	main.call("set_absolute_hours", noon)
	await _wait(1.0)
	# 60 years of ruin.
	var ruins: RuinRuntime = _loader.call("ruins") if _loader.has_method("ruins") else null
	if ruins != null and ruins.layer != null:
		var world0: Dictionary = ruins.layer.world.duplicate(true)
		ruins.layer.set_world({"on": true, "mode": "years", "years": 60.0, "verdancy": 0.6})
		await _wait(3.0)
		await _views("10_ruin_60y", long, cam, ["below", "side", "end", "top"])
		ruins.layer.set_world({"on": true, "mode": "years", "years": 300.0, "verdancy": 0.6})
		await _wait(2.0)
		await _views("11_ruin_300y", long, cam, ["below", "side"])
		ruins.layer.set_world(world0)
		await _wait(1.0)
	else:
		print("citydecklook: no ruins runtime here: the ruin shots are skipped")
	# A junction's plate from low down (its edge was a dark band), and from above (it was blank).
	var plate := _plate_near(st, long)
	if plate != Vector2.INF:
		var e := plate + Vector2(14.0, 9.0)
		cam.look_at_from_position(Vector3(e.x, _ground(e) + 1.2, e.y), Vector3(plate.x, _ground(plate), plate.y))
		await _wait(0.5)
		await _grab("12_plate_low")
		cam.look_at_from_position(Vector3(e.x, _ground(e) + 16.0, e.y), Vector3(plate.x, _ground(plate), plate.y))
		await _wait(0.5)
		await _grab("12_plate_high")
	if OS.get_environment("CDL_GPU") == "1":
		await _gpu(st, long, cam)
	st.set_look_override({})
	cam.queue_free()
	for n: CanvasLayer in hidden:
		if is_instance_valid(n):
			n.visible = true
	RenderStylePrefs.set_style(style0)
	return _done()


## The longest (or shortest) deck that `want` accepts; {} when there is none.
func _pick(ds: DeckSet, want: Callable, longest: bool) -> Dictionary:
	var best := {}
	for d: Dictionary in ds.decks:
		if not want.call(d):
			continue
		if best.is_empty() or (float(d["L"]) > float(best["L"])) == longest:
			best = d
	return best


func _views(tag: String, d: Dictionary, cam: Camera3D, which: Array) -> void:
	var pts: PackedVector2Array = d["pts"]
	var mi := pts.size() / 2
	var m := pts[mi]
	var along := (pts[-1] - pts[0]).normalized()
	var side := along.orthogonal()
	var y := float(d["y"][mi])
	var w := float(d["w"])
	for v: String in which:
		var eye := Vector3.ZERO
		var look := Vector3(m.x, y, m.y)
		match v:
			"below":   # standing under it, a little to one side, looking up along the beams
				var p := m + side * (w * 0.4) - along * minf(float(d["L"]) * 0.3, 14.0)
				eye = Vector3(p.x, _under(p) + 1.7, p.y)
				look = Vector3(m.x + along.x * 12.0, y - 0.6, m.y + along.y * 12.0)
			"top":     # a driver's eye on the deck
				var p := pts[0] + along * 3.0 + side * (w * 0.35)
				eye = Vector3(p.x, float(d["y"][0]) + 1.5, p.y)
				look = Vector3(m.x, y + 0.6, m.y)
			"side":
				var far := clampf(float(d["L"]) * 0.55, 14.0, 45.0)
				var p := m + side * far - along * far * 0.5
				eye = Vector3(p.x, _under(p) + 2.4, p.y)
				look = Vector3(m.x, y - 1.0, m.y)
			"far":     # 500 m off: barriers gone, the shape still reads
				var p := m + side * 480.0 - along * 140.0
				eye = Vector3(p.x, maxf(_under(p) + 6.0, y + 12.0), p.y)
			"end":     # the end wall, its wings, the paving and the joint
				var p := pts[0] + side * (w + 11.0) + along * 9.0
				eye = Vector3(p.x, _under(p) + 1.8, p.y)
				look = Vector3(pts[0].x, float(d["y"][0]) - 1.5, pts[0].y)
			"edge":    # close under the deck's edge: where the shadow was a sawtooth
				var p := m + side * (w + 3.0)
				eye = Vector3(p.x, _under(p) + 1.7, p.y)
				look = Vector3(m.x + along.x * 4.0, _under(m), m.y + along.y * 4.0)
		cam.look_at_from_position(eye, look)
		await _wait(0.5)
		await _grab("%s_%s" % [tag, v])


## The ground or the water there, whichever is higher.
func _under(p: Vector2) -> float:
	var g := _ground(p)
	return maxf(g, float(_loader.call("water_height_at", p.x, p.y))) if _loader.has_method("water_height_at") else g


## The middle of the junction plate nearest a deck's start (at least 8 m across);
## Vector2.INF when the streets hold none.
func _plate_near(st: CityStreets, d: Dictionary) -> Vector2:
	var grader: Variant = st.get("_grader")
	if grader == null:
		return Vector2.INF
	var from: Vector2 = (d["pts"] as PackedVector2Array)[0]
	var best := Vector2.INF
	for e: Array in grader.polys:
		var poly: PackedVector2Array = e[0]
		var c := Vector2.ZERO
		var box := Rect2(poly[0], Vector2.ZERO)
		for q in poly:
			c += q
			box = box.expand(q)
		c /= float(poly.size())
		if minf(box.size.x, box.size.y) < 8.0:
			continue
		if best == Vector2.INF or c.distance_to(from) < best.distance_to(from):
			best = c
	return best


## What the look costs: the same view with the look on and plain, by turns. Then the
## whole of the bridges against hidden, as 5b measured it.
func _gpu(st: CityStreets, d: Dictionary, cam: Camera3D) -> void:
	var pts: PackedVector2Array = d["pts"]
	var m := pts[pts.size() / 2]
	var side := (pts[-1] - pts[0]).normalized().orthogonal() * 26.0
	var y := float(d["y"][pts.size() / 2])
	var vp := _tree.root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	var mat := CityDecks.warm_material()
	var root: Node3D = (_loader.call("city") as CityRuntime).decks().get("_root")
	var views := {
		"beside": [Vector3(m.x + side.x, _under(m + side) + 2.0, m.y + side.y), Vector3(m.x, y, m.y)],
		"below": [Vector3(m.x, _under(m) + 1.7, m.y), Vector3(m.x + side.y * 0.5, y - 0.4, m.y - side.x * 0.5)],
	}
	for name: String in views:
		cam.look_at_from_position(views[name][0], views[name][1])
		await _wait(2.0)
		var look: Array = []
		var whole: Array = []
		for k in 8:
			mat.set_shader_parameter("deck_plain", 0.0)
			var a := await _ms(vp)
			mat.set_shader_parameter("deck_plain", 1.0)
			look.append(a - await _ms(vp))
			mat.set_shader_parameter("deck_plain", 0.0)
			a = await _ms(vp)
			root.visible = false
			whole.append(a - await _ms(vp))
			root.visible = true
		look.sort()
		whole.sort()
		print("citydecklook: gpu %s: the look over plain %s, bridges over hidden %s" % [name, look, whole])
		_ok(float(look[4]) <= GPU_ADD_MS, "the look adds at most %.1f ms %s (%.2f); all of the bridges %.2f" % [GPU_ADD_MS, name, float(look[4]), float(whole[4])])
	st.set_look_override({"wet": 0.0, "pool": 0.0, "snow": 0.0, "depth": 0.0})


func _ms(vp: RID) -> float:
	for i in 12:
		await _tree.process_frame
	var all: Array = []
	for i in 40:
		await _tree.process_frame
		all.append(RenderingServer.viewport_get_measured_render_time_gpu(vp))
	all.sort()
	return all[all.size() / 2]
