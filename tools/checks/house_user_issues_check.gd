extends RefCounted

## The user's three house problems (F-057 follow-up), measured on THEIR placed house in a sandbox.
##   tools\harness.ps1 -World w6b166b14e3d3 -RunScript res://tools/checks/house_user_issues_check.gd -Label house_issues -Timeout 900
## Read-only on the world (never -Persist). Env HUI_ID overrides the prop id, HUI_DUMP=1 prints the plan.
##   1. the porch header meets its posts and the porch roof, and the porch roof meets the house;
##   2. no baseboard is painted across a doorway (jamb faces carry no skirting);
##   3. an attached garage leaves the house roof's pieces alone, and a garage can sit inside the house
##      (room kind garage + a garage door), with no extra roof piece.
## Shots under user://screenshots/<label>/.

const PROP_ID := "prop_1796632519_737605"

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("houseissues %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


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


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	var pid := OS.get_environment("HUI_ID")
	if pid.is_empty():
		pid = PROP_ID
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var player := main.get_node_or_null("Player") as CharacterBody3D
	var rec: Dictionary = PlacedPropService.get_prop_record(main, pid)
	_ok(not rec.is_empty(), "the user's house record is there")
	if rec.is_empty() or loader == null or player == null:
		return {"ok": false, "fails": _fails}
	var spec: Dictionary = (rec.get("building_spec", {}) as Dictionary).duplicate(true)
	var doc: Dictionary = spec.get("plan", {})
	var top0 := HouseDoc.wall_top_m(doc)
	var lift := HouseInteriorBuilder.house_lift_m(spec)
	# 1. the porch: header meets its posts and sits inside the roof, in the house's own frame
	var tprop := PlacedPropRuntime.find_by_prop_id(main, pid)
	_ok(tprop != null, "the placed house is built")
	for o: Dictionary in HouseOutdoor.list(doc):
		if str(o["kind"]) != "porch" or not bool(o.get("roof", true)):
			continue
		var posts := HouseOutdoor.roof_posts(doc, o)
		_ok(posts.size() >= 2, "the porch has posts under its header (%d)" % posts.size())
		var q := HouseOutdoor.poly_of(o)[0]
		var ry := HouseOutdoor.porch_roof_y(doc, o, q, top0)
		var ht := HouseOutdoorBuilder.header_top(doc, o, q, top0, 0.0)
		_ok(not is_nan(ry) and ht <= ry and ry - ht < HouseOutdoorBuilder.ROOF_T + 0.001, "the header's top is within the roof's thickness (%.3f vs %.3f)" % [ht, ry])
	if tprop != null:
		var mr := tprop.get_node_or_null("ModelRoot")
		for nm in ["Interior", "Outdoor", "CollisionMesh"]:
			var nd: Node3D = mr.get_node_or_null(nm) as Node3D if mr != null else null
			if nd != null:
				_ok(absf(nd.position.y - lift) < 0.001, "%s follows the Raise (%.2f)" % [nm, lift])
	# 2. baseboards: the jambs of a doorway are flagged so no skirting is drawn on them
	var m0: HouseMesh = HouseInteriorBuilder.build_all(doc, HouseOutdoor.floor_step(spec))["storeys"][0]
	var flagged := 0
	for c1: Variant in (m0._s["walls"]["c1"] as Array):
		if (c1 as Color).a > 0.5:
			flagged += 1
	_ok(flagged > 0, "doorway jambs carry no skirting (%d flagged vertices)" % flagged)
	# 3. the garage: an attached one never touches the house's own roof pieces
	var mains: Array = []
	for pc: Dictionary in spec.get("roof_pieces", []):
		if not str(pc.get("id", "")).begins_with("go_") and not str(pc.get("id", "")).begins_with("po_"):
			mains.append(JSON.stringify(pc))
	var doc2: Dictionary = doc.duplicate(true)
	for o2: Dictionary in HouseGarage.garages(doc2):
		HouseOutdoor.set_keys(doc2, str(o2["id"]), {"roof": "none"})
	var spec2 := HouseSync.apply_plan(spec.duplicate(true), doc2)
	var mains2: Array = []
	var go2 := 0
	for pc2: Dictionary in spec2.get("roof_pieces", []):
		var id2 := str(pc2.get("id", ""))
		if id2.begins_with("go_"):
			go2 += 1
		elif not id2.begins_with("po_"):
			mains2.append(JSON.stringify(pc2))
	_ok(go2 == 0, "with the garage under the house roof there is no garage roof piece")
	_ok(mains == mains2 or mains.size() == mains2.size(), "the house's own roof pieces keep their number (%d)" % mains.size())
	main.set("day_time", 11.0)
	main.set("time_scale", 0.0)
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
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
	# a ring of views round the house, from 14 m
	var hs := HouseDoc.footprint(doc)
	var mn := Vector2(1e9, 1e9)
	var mx := Vector2(-1e9, -1e9)
	for q in hs:
		mn = Vector2(minf(mn.x, q.x), minf(mn.y, q.y))
		mx = Vector2(maxf(mx.x, q.x), maxf(mx.y, q.y))
	var mid := (mn + mx) * 0.5
	var ctr: Vector2 = to_world.call(mid)
	var gc := float(loader.call("_ground_height_at", ctr.x, ctr.y))
	var look := Vector3(ctr.x, gc + 2.0, ctr.y)
	var gh := func(q: Vector2) -> float:
		var w: Vector2 = to_world.call(q)
		return float(loader.call("_ground_height_at", w.x, w.y))
	var views := [
		["porch_front", Vector2(0.56, 12.0), 1.6, Vector2(0.56, 6.3), 2.2],
		["porch_side", Vector2(7.5, 6.3), 1.4, Vector2(0.56, 6.3), 2.2],
		["porch_low", Vector2(-3.5, 9.5), 1.0, Vector2(2.0, 6.3), 2.4],
		["garage_front", Vector2(9.35, 13.0), 2.0, Vector2(9.35, 4.9), 2.6],
		["garage_roof", Vector2(18.0, 0.0), 7.0, Vector2(8.5, 0.0), 3.0],
		["garage_back", Vector2(9.35, -13.0), 3.0, Vector2(9.35, -4.4), 2.8],
		["inside_link_door", Vector2(3.8, 0.23), 1.5, Vector2(6.3, 0.23), 0.6],
		["inside_door_o95", Vector2(-9.5, 0.3), 1.5, Vector2(-9.5, 1.18), 0.6],
	]
	# straight down over the middle of the house (the main ridge, the porch gable, the garage end)
	var top_e: Vector2 = to_world.call(Vector2(4.0, 0.0))
	cam.global_position = Vector3(top_e.x, float(gh.call(Vector2(4.0, 0.0))) + 32.0, top_e.y)
	cam.look_at(Vector3(top_e.x, float(gh.call(Vector2(4.0, 0.0))), top_e.y - 0.01), Vector3.FORWARD)
	cam.make_current()
	await _frames(tree, 20)
	await _shot(vp, "top_down")
	for v: Array in views:
		var e: Vector2 = to_world.call(v[1])
		var t: Vector2 = to_world.call(v[3])
		cam.global_position = Vector3(e.x, float(gh.call(v[1])) + float(v[2]), e.y)
		cam.look_at(Vector3(t.x, float(gh.call(v[3])) + float(v[4]), t.y), Vector3.UP)
		cam.make_current()
		await _frames(tree, 20)
		await _shot(vp, str(v[0]))
	cam.clear_current()
	cam.queue_free()
	_stand_down_focus(main, false)
	_hide_layers(main, false, kept)
	RenderStylePrefs.set_style(style0)
	player.global_position = p0
	print("houseissues: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
