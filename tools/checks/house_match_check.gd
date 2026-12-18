extends RefCounted

## Reference match pass (F-057): the player's placed house against its reference pictures.
##   tools\harness.ps1 -World w6b166b14e3d3 -RunScript res://tools/checks/house_match_check.gd -Label house_match -Timeout 900
## Sandbox only (never -Persist). It applies tools/fixes/house_match_reference.gd in memory, checks the
## record it leaves, and shoots the house from the references' angles (a street view, straight down) and
## close up. Env HMC_APPLY=0 shoots the house as saved (the "before" set); HMC_TAG prefixes the shots;
## HMC_VEG=1 keeps the trees in the shots.
## Shots under user://screenshots/<label>/.

const PROP_ID := "prop_1796632519_737605"
const FIX := "res://tools/fixes/house_match_reference.gd"

var _fails: Array = []
var _dir := ""
var _tag := ""


func _ok(cond: bool, what: String) -> void:
	print("housematch %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s%s.png" % [_dir, _tag, name])


func _hide_layers(main: Node, hide: bool, kept: Array) -> void:
	for c in main.find_children("*", "CanvasLayer", true, false):
		var l := c as CanvasLayer
		if hide:
			if l.visible:
				kept.append(l)
				l.visible = false
		else:
			for k in kept:
				if is_instance_valid(k):
					(k as CanvasLayer).visible = true


func _stand_down_focus(main: Node, down: bool) -> void:
	var player := main.get_node_or_null("Player")
	var focus: Node = player.get_node_or_null("InteractionFocus") if player != null else null
	if focus != null:
		focus.set_process(not down)
		focus.set_physics_process(not down)
		if down and focus.has_method("clear_focus"):
			focus.call("clear_focus")


func _checks_after(main: Node, before: Dictionary) -> void:
	var rec: Dictionary = (PlacedPropService.get_prop_record(main, PROP_ID) as Dictionary).duplicate(true)
	var spec: Dictionary = rec.get("building_spec", {})
	var doc: Dictionary = spec.get("plan", {})
	for k in ["x", "z", "yaw", "y_offset", "scale"]:
		_ok(is_equal_approx(float(rec.get(k, 0.0)), float(before.get(k, 0.0))), "the house keeps its %s" % k)
	var garages := HouseGarage.garages(doc)
	_ok(garages.is_empty(), "no separate garage object is left (the garage is inside the house)")
	var go := 0
	var mains := 0
	var porch_gable := false
	var longest := 0.0
	for pc: Dictionary in spec.get("roof_pieces", []):
		var id := str(pc.get("id", ""))
		if id.begins_with("go_"):
			go += 1
		elif str(pc.get("kind", "")) == "porch":
			if str(pc.get("shape", "")) != "skillion" and str((pc.get("ends", ["", ""]) as Array)[0]) == "join":
				porch_gable = true
		else:
			mains += 1
			var a: Array = pc.get("a", [0, 0])
			var b: Array = pc.get("b", [0, 0])
			longest = maxf(longest, Vector2(float(a[0]) - float(b[0]), float(a[1]) - float(b[1])).length())
	_ok(go == 0, "no garage roof piece: the garage is under the main roof")
	var fp := HouseDoc.footprint(doc)
	var mn := 1e9
	var mx := -1e9
	for q in fp:
		mn = minf(mn, q.x)
		mx = maxf(mx, q.x)
	_ok(longest > (mx - mn) - 0.5, "one main ridge runs the whole length of the house (%.1f of %.1f m)" % [longest, mx - mn])
	_ok(porch_gable, "the porch has a gable roof tied into the main roof")
	var gdoors := 0
	var bays := 0
	var grids := 0
	for st: Dictionary in doc.get("storeys", []):
		for oid: String in (st.get("openings", {}) as Dictionary):
			var o: Dictionary = st["openings"][oid]
			if str(o.get("type", "")) == "door" and str(o.get("style", "")) == "garage":
				gdoors += 1
				_ok(str(o.get("garage_look", "")) == "carriage", "the garage door is a carriage door")
			if str(o.get("type", "")) == "window":
				if str(o.get("grid", "")) != "":
					grids += 1
				if float(o.get("bay_m", 0.0)) > 0.0:
					bays += 1
	_ok(gdoors == 1, "one garage door in the house wall (%d)" % gdoors)
	_ok(grids >= 3, "windows with divided lights (%d)" % grids)
	_ok(bays == 1, "one box bay window (%d)" % bays)
	var pergolas := 0
	for o2: Dictionary in HouseOutdoor.list(doc):
		if str(o2["kind"]) == "pergola" and bool(o2.get("attached", false)):
			pergolas += 1
	_ok(pergolas == 1, "a pergola hangs on the wall over the garage door")
	_ok(str(spec.get("chimney_material", "")) == "stone", "the chimney is stone")
	# idempotent: a second run leaves the same record
	var fix: Object = (load(FIX) as GDScript).new()
	var again: Dictionary = fix.call("patched", rec.duplicate(true))
	_ok(JSON.stringify(again) == JSON.stringify(rec), "running the fix twice gives the same record")
	var tprop := PlacedPropRuntime.find_by_prop_id(main, PROP_ID)
	_ok(tprop != null and tprop.get_node_or_null("ModelRoot") != null, "the patched house is built")


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	_tag = OS.get_environment("HMC_TAG")
	DirAccess.make_dir_recursive_absolute(_dir)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var player := main.get_node_or_null("Player") as CharacterBody3D
	var rec0: Dictionary = (PlacedPropService.get_prop_record(main, PROP_ID) as Dictionary).duplicate(true)
	_ok(not rec0.is_empty(), "the house record is there")
	if rec0.is_empty() or loader == null or player == null:
		return {"ok": false, "fails": _fails}
	if OS.get_environment("HMC_APPLY") != "0":
		var fix: Object = (load(FIX) as GDScript).new()
		var res: Dictionary = await fix.call("apply", main, false)
		_ok(bool(res.get("ok", false)), "the fix applied (%s)" % str(res.get("note", "")))
		await _frames(tree, 30)
		_checks_after(main, rec0)
	var rec: Dictionary = PlacedPropService.get_prop_record(main, PROP_ID)
	var spec: Dictionary = rec.get("building_spec", {})
	var doc: Dictionary = spec.get("plan", {})
	main.set("day_time", 12.5)
	main.set("time_scale", 0.0)
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var veg_hidden := false
	if OS.get_environment("HMC_VEG") != "1" and loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", true)
		veg_hidden = true
	var p0 := player.global_position
	var c := Vector2(float(rec["x"]), float(rec["z"]))
	var yaw := deg_to_rad(float(rec.get("yaw", 0.0)))
	var to_world := func(q: Vector2) -> Vector2: return c + q.rotated(-yaw)
	var kept: Array = []
	_hide_layers(main, true, kept)
	_stand_down_focus(main, true)
	var cam := Camera3D.new()
	cam.fov = 55.0
	cam.far = 600.0
	(main as Node3D).add_child(cam)
	var gh := func(q: Vector2) -> float:
		var w: Vector2 = to_world.call(q)
		return float(loader.call("_ground_height_at", w.x, w.y))
	# plan frame: +x is the garage end, +z the street side
	var g0 := float(gh.call(Vector2(0.0, 0.0)))
	var views := [
		["street", Vector2(15.0, 27.0), 1.7, Vector2(2.0, 4.0), 2.2, 62.0],
		["front", Vector2(0.0, 30.0), 1.7, Vector2(0.0, 4.0), 2.2, 55.0],
		["front_high", Vector2(4.0, 26.0), 9.0, Vector2(0.0, 2.0), 2.0, 55.0],
		["porch", Vector2(-3.0, 15.0), 1.7, Vector2(0.56, 6.3), 2.4, 55.0],
		["porch_gable", Vector2(0.56, 13.5), 1.5, Vector2(0.56, 6.0), 3.2, 50.0],
		["bay", Vector2(5.0, 12.0), 1.7, Vector2(5.0, 5.0), 1.9, 50.0],
		["garage", Vector2(10.5, 14.0), 1.7, Vector2(9.4, 5.0), 1.9, 55.0],
		["garage_close", Vector2(13.5, 10.0), 1.6, Vector2(9.4, 5.2), 2.2, 55.0],
		["chimney", Vector2(8.0, 18.0), 8.0, Vector2(2.5, 1.0), 5.0, 40.0],
		["back", Vector2(-4.0, -26.0), 6.0, Vector2(0.0, -4.0), 2.2, 55.0],
		["garage_end", Vector2(28.0, -2.0), 5.0, Vector2(9.0, -1.0), 2.5, 50.0],
	]
	var top_e: Vector2 = to_world.call(Vector2(0.0, 0.0))
	cam.fov = 50.0
	cam.global_position = Vector3(top_e.x, g0 + 40.0, top_e.y)
	# north up, as an aerial picture is
	cam.look_at(Vector3(top_e.x, g0, top_e.y - 0.01), Vector3.FORWARD)
	cam.make_current()
	await _frames(tree, 30)
	await _shot(vp, "top_down")
	for v: Array in views:
		var e: Vector2 = to_world.call(v[1])
		var t: Vector2 = to_world.call(v[3])
		cam.fov = float(v[5])
		cam.global_position = Vector3(e.x, maxf(float(gh.call(v[1])), g0 - 1.0) + float(v[2]), e.y)
		cam.look_at(Vector3(t.x, g0 + float(v[4]), t.y), Vector3.UP)
		cam.make_current()
		await _frames(tree, 20)
		await _shot(vp, str(v[0]))
	cam.clear_current()
	cam.queue_free()
	if veg_hidden:
		loader.call("set_vegetation_hidden_transient", false)
	_stand_down_focus(main, false)
	_hide_layers(main, false, kept)
	RenderStylePrefs.set_style(style0)
	player.global_position = p0
	print("housematch: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
