extends RefCounted

## Reference match pass 2 (F-057): the player's hillside house against its pictures.
##   tools\harness.ps1 -World w6b24f99c4545 -RunScript res://tools/checks/house_hillside_check.gd -Label house_hillside -Timeout 900
## Sandbox only (never -Persist). It applies tools/fixes/house_match_hillside.gd in memory, checks the
## record it leaves, and shoots the house from the references' angles (a street view, straight down) and
## close up. Env HMC_APPLY=0 shoots the house as saved (the "before" set); HMC_TAG prefixes the shots;
## HMC_VEG=1 keeps the trees in the shots.
## Shots under user://screenshots/<label>/.

const PROP_ID := "prop_1797585446_344624"
const FIX := "res://tools/fixes/house_match_hillside.gd"
const FIX2 := "res://tools/fixes/house_hillside_pass2.gd"

var _fails: Array = []
var _dir := ""
var _tag := ""


func _ok(cond: bool, what: String) -> void:
	print("hillside %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _checks_after(main: Node, before: Dictionary, loader: Node) -> void:
	var rec: Dictionary = (PlacedPropService.get_prop_record(main, PROP_ID) as Dictionary).duplicate(true)
	var spec: Dictionary = rec.get("building_spec", {})
	var doc: Dictionary = spec.get("plan", {})
	for k in ["x", "z", "yaw", "scale"]:
		_ok(is_equal_approx(float(rec.get(k, 0.0)), float(before.get(k, 0.0))), "the house keeps its %s" % k)
	_ok(HouseSite.has_hillside(spec), "the house is on a hillside lot (uphill %s, sunk %.2f m)" % [
		str(HouseSite.resolve(spec.get(HouseSite.KEY))["uphill"]), float(HouseSite.resolve(spec.get(HouseSite.KEY))["sink_m"])])
	var kinds := {}
	for pc: Dictionary in spec.get("roof_pieces", []):
		kinds[str(pc.get("kind", ""))] = int(kinds.get(str(pc.get("kind", "")), 0)) + 1
	_ok(int(kinds.get("main", 0)) == 1 and int(kinds.get("wing", 0)) == 0, "one main roof, no cross gable (%s)" % str(kinds))
	_ok(int(kinds.get("shed", 0)) == 1, "the window box is under a shed piece that follows the main roof")
	_ok(int(kinds.get("clerestory", 0)) == 1, "a clerestory on the long slope")
	var decks := 0
	var pools := 0
	for o: Dictionary in HouseOutdoor.list(doc):
		if str(o["kind"]) == "deck" and int(o.get("storey", 0)) == 1:
			decks += 1
		if HouseOutdoor.is_pool(o):
			pools += 1
	_ok(decks == 2, "two decks at the upper floor (%d)" % decks)
	_ok(pools == 1, "one swimming pool")
	var ew := StructureEarthworks.spec_for_record(rec)
	_ok(not ew.is_empty() and (ew.get("pits", []) as Array).size() == 1 and (ew.get("pads", []) as Array).size() == 2,
		"the earthworks: the pool's pit, its paving pad and the uphill pad")
	var tprop := PlacedPropRuntime.find_by_prop_id(main, PROP_ID)
	_ok(tprop != null and tprop.find_child("PoolWater", true, false) != null, "the pool has water")
	# the ground against the floors
	var xf := HouseSpaces.house_frame(main, rec)
	var o2 := Vector2(float(rec["x"]), float(rec["z"]))
	var yaw := float(rec.get("yaw", 0.0))
	var fp := BuildingFeatures.footprint_of(spec)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for q in fp:
		lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
		hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	var up := HouseDoc.storey_y(doc, 1)
	var gd := func(p: Vector2) -> float:
		var w := StructureEarthworks.to_world(p, o2, yaw)
		return float(loader.call("_ground_height_at", w.x, w.y)) - xf.origin.y
	var down := float(gd.call(Vector2(0.0, hi.y + 1.5)))
	var upg := float(gd.call(Vector2(0.0, lo.y - 1.5)))
	_ok(absf(down) < 0.25, "the lower floor meets the ground on the downhill side (ground %.2f m over the floor)" % down)
	_ok(absf(upg - up) < 0.25, "the upper floor meets the ground on the uphill side (ground %.2f m, floor %.2f m)" % [upg, up])
	var pool: Dictionary = {}
	for o: Dictionary in HouseOutdoor.list(doc):
		if HouseOutdoor.is_pool(o):
			pool = o
	if not pool.is_empty():
		var pc := HouseGeo.bounds(HouseOutdoor.poly_of(pool)).get_center()
		var bed := float(gd.call(pc))
		_ok(bed < float(pool["top_m"]) - HouseOutdoor.pool_depth(pool) + 0.3, "the ground is dug out under the pool (%.2f m, rim %.2f m)" % [bed, float(pool["top_m"])])
		var side := float(gd.call(Vector2(HouseGeo.bounds(HouseOutdoor.poly_of(pool)).end.x + 1.0, pc.y)))
		_ok(absf(side - float(pool["top_m"])) < 0.25, "the ground round the pool is level with its rim (%.2f m)" % side)
	# the solar array lies on the roof
	var arrays: Array = loader.get("_solar_arrays")
	var found := false
	for i in arrays.size():
		var a: Dictionary = arrays[i]
		if SolarArrayBuilder.centroid(a["poly"]).distance_to(o2) > 25.0:
			continue
		found = true
		var info: Dictionary = loader.call("get_solar_array_info", i)
		_ok(bool(info.get("on_roof", false)), "the solar array lies on the roof")
		_ok(int(info.get("panel_count", 0)) == 43 and int(info.get("drawn_count", 0)) == 43, "43 modules, 43 drawn (%d, %d)" % [
			int(info.get("panel_count", 0)), int(info.get("drawn_count", 0))])
		_ok(is_equal_approx(float(info.get("watts", 0.0)), 360.0), "360 W modules")
		# the long slope faces house-local +z: its compass bearing from the house's turn
		var n := StructureEarthworks.to_world(Vector2(0, 1), Vector2.ZERO, yaw)
		var want := fposmod(rad_to_deg(atan2(n.x, -n.y)), 360.0)
		var az := fposmod(float(info.get("azimuth", 0.0)), 360.0)
		_ok(absf(angle_difference(deg_to_rad(az), deg_to_rad(want))) < deg_to_rad(8.0), "the modules face the way the roof does (%.0f, roof %.0f)" % [az, want])
		_ok(absf(float(info.get("tilt", 0.0)) - 18.0) < 3.0, "the modules have the roof's tilt (%.1f)" % float(info.get("tilt", 0.0)))
	_ok(found, "the mapped solar array is on the house")
	# idempotent
	var fix: Object = (load(FIX) as GDScript).new()
	var again: Dictionary = fix.call("patched", rec.duplicate(true), fix.call("ground_fn", main, rec))
	_ok(JSON.stringify(again) == JSON.stringify(rec), "running the fix twice gives the same record")


## The house as saved: the vaulted rooms under the clerestory, and its roof solar.
func _checks_saved(main: Node, loader: Node, spec: Dictionary, doc: Dictionary) -> void:
	var pieces := HouseVault.pieces_for(spec)
	var open_n := 0
	for p: Variant in HouseVault.mark_open(doc, pieces):
		if p is Dictionary and bool((p as Dictionary).get("open", false)):
			open_n += 1
	_ok(open_n == 1, "the clerestory over the vaulted room is open to it (%d)" % open_n)
	var ctx := HouseVault.context(doc, pieces)
	_ok((ctx.get("wins", []) as Array).size() >= 1, "its panes are holes in the room's ceiling step (%d)" % (ctx.get("wins", []) as Array).size())
	var model: Dictionary = ctx.get("model", {})
	var top: int = HouseDoc.count(doc) - 1
	var m: HouseMesh = HouseInteriorBuilder.build_all(doc, -1.0, pieces)["storeys"][top]
	var worst := -INF
	for t: Array in m.triangles("walls"):
		for v: Vector3 in t:
			worst = maxf(worst, v.y - RoofPieces.height_at(model, Vector2(v.x, v.z)))
	_ok(worst < 0.03, "no ceiling or wall of the upper storey stands above the roof (%.3f m)" % worst)
	var on: Array = loader.call("solar_arrays_on_house", PROP_ID)
	_ok(on.size() >= 1, "the designer finds the solar array on this roof (%d)" % on.size())
	if not on.is_empty():
		var was := bool(loader.call("is_solar_array_added", int(on[0])))
		var added := was or bool(loader.call("add_solar_array_to_graph", int(on[0]), {"show_picker": false}))
		_ok(was or added, "it goes onto the system graph")
		_ok(bool(loader.call("is_solar_array_added", int(on[0]))), "and is marked as on the graph")


## Pass 6: the garage on its own ground, one opening round the stair, the array carried by the house.
func _checks_pass6(main: Node, loader: Node, fix6: Object) -> void:
	var rec: Dictionary = PlacedPropService.get_prop_record(main, PROP_ID)
	var spec: Dictionary = rec.get("building_spec", {})
	var doc: Dictionary = spec.get("plan", {})
	for o: Dictionary in HouseGarage.garages(doc):
		var fr := HouseGarage.frame(o)
		var at: Vector2 = ((fr["p0"] as Vector2) + (fr["p1"] as Vector2)) * 0.5 + (fr["out"] as Vector2) * 0.6
		var g := float(fix6.call("ground_over_floor", loader, rec, spec, at))
		var fy := HouseGarage.floor_y(o, HouseOutdoor.floor_step(spec))
		_ok(HouseGarage.has_own_floor(o) and absf(fy - g) < 0.25, "the garage floor is at the ground before its door (floor %.2f, ground %.2f)" % [fy, g])
		# the drawn ground under the garage is level with its floor
		var c := HouseGeo.bounds(HouseOutdoor.poly_of(o)).get_center()
		var wc := StructureEarthworks.to_world(c, Vector2(float(rec["x"]), float(rec["z"])), float(rec["yaw"]))
		var w0 := StructureEarthworks.to_world(at, Vector2(float(rec["x"]), float(rec["z"])), float(rec["yaw"]))
		var dy := float(loader.call("surface_height_at", wc.x, wc.y)) - float(loader.call("surface_height_at", w0.x, w0.y))
		_ok(absf(dy) < 0.35, "the ground under the garage is level with the ground at its door (%.2f m apart)" % dy)
	var vs: Array = HouseDoc.voids(doc, 1)
	_ok(vs.size() == 1, "the stairwell and the open area round it are one opening (%d)" % vs.size())
	var shell := HouseShell.stepped_bodies(spec, doc)
	var under := 0.0
	for mi: Node in shell:
		if int(mi.get_meta("storey", -1)) == 0 and (mi as MeshInstance3D).mesh != null and (mi as MeshInstance3D).mesh.get_surface_count() > 1:
			var arr: Array = (mi as MeshInstance3D).mesh.surface_get_arrays(1)
			var vv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var ix: Variant = arr[Mesh.ARRAY_INDEX]
			var n := (ix as PackedInt32Array).size() if ix is PackedInt32Array and not (ix as PackedInt32Array).is_empty() else vv.size()
			for t in range(0, n - 2, 3):
				var a := vv[(ix as PackedInt32Array)[t]] if ix is PackedInt32Array and not (ix as PackedInt32Array).is_empty() else vv[t]
				var b := vv[(ix as PackedInt32Array)[t + 1]] if ix is PackedInt32Array and not (ix as PackedInt32Array).is_empty() else vv[t + 1]
				var c2 := vv[(ix as PackedInt32Array)[t + 2]] if ix is PackedInt32Array and not (ix as PackedInt32Array).is_empty() else vv[t + 2]
				var cen := (a + b + c2) / 3.0
				if Geometry2D.is_point_in_polygon(Vector2(cen.x, cen.z), vs[0] if not vs.is_empty() else PackedVector2Array()):
					under += (b - a).cross(c2 - a).length() * 0.5
		mi.free()
	_ok(under < 0.05, "nothing of the lower storey's shell is drawn across the opening (%.2f m2)" % under)
	# the array goes with the house: move it 6 m and a quarter turn, then back
	var on: Array = loader.call("solar_arrays_on_house", PROP_ID)
	if on.is_empty():
		_ok(false, "the array is on the roof before the move")
		return
	var x0 := float(rec["x"])
	var z0 := float(rec["z"])
	var yaw0 := float(rec["yaw"])
	PlacedPropService.update_prop_record(main, PROP_ID, {"x": x0 + 6.0, "z": z0 - 4.0, "yaw": yaw0 + 90.0}, true)
	loader.call("_apply_solar_arrays")
	var on2: Array = loader.call("solar_arrays_on_house", PROP_ID)
	var info: Dictionary = loader.call("get_solar_array_info", int(on2[0])) if not on2.is_empty() else {}
	_ok(not on2.is_empty() and int(info.get("drawn_count", 0)) == 43 and bool(info.get("on_roof", false)),
		"moved and turned, the array is still on this roof with its 43 panels (%s drawn)" % str(info.get("drawn_count", 0)))
	PlacedPropService.update_prop_record(main, PROP_ID, {"x": x0, "z": z0, "yaw": yaw0}, true)
	loader.call("_apply_solar_arrays")
	var on3: Array = loader.call("solar_arrays_on_house", PROP_ID)
	_ok(not on3.is_empty(), "back where it stood, the array is on the roof again")


func _checks_pass2(main: Node, before: Dictionary, loader: Node, fix2: Object) -> void:
	var rec: Dictionary = (PlacedPropService.get_prop_record(main, PROP_ID) as Dictionary).duplicate(true)
	var spec: Dictionary = rec.get("building_spec", {})
	var doc: Dictionary = spec.get("plan", {})
	_ok(JSON.stringify((before["building_spec"] as Dictionary)["plan"].get("storeys")) == JSON.stringify(doc.get("storeys")),
		"the player's floor plan is untouched")
	var cl: Dictionary = {}
	var ids: Array = []
	for pc: Dictionary in spec.get("roof_pieces", []):
		ids.append(str(pc.get("id", "")))
		if str(pc.get("kind", "")) == "clerestory":
			cl = pc
	_ok(ids.has("rp1") and ids.has("rp2") and ids.has("rpe"), "their two ridges stay and the east wing has its own (%s)" % str(ids))
	_ok(not cl.is_empty() and str(cl.get("band", "")) == "high", "a clerestory with its windows under the high edge")
	var m := HouseVault.model_of(doc, HouseVault.pieces_for(spec))
	var wins: Array = RoofPieces.dormer_geometry(m)["windows"]
	var north := not wins.is_empty()
	for w: Dictionary in wins:
		if (w["out"] as Vector2).y > -0.9:
			north = false
	_ok(north, "its windows look uphill (%d panes)" % wins.size())
	# no part of the upper storey is left without a roof
	var bare := 0
	var ufp := HouseDoc.storey_footprint(doc, HouseDoc.count(doc) - 1)
	var bb := HouseGeo.bounds(ufp)
	var x := bb.position.x + 0.3
	while x < bb.end.x:
		var z := bb.position.y + 0.3
		while z < bb.end.y:
			if Geometry2D.is_point_in_polygon(Vector2(x, z), ufp) and RoofPieces.height_at(m, Vector2(x, z)) == -INF:
				bare += 1
			z += 0.5
		x += 0.5
	_ok(bare == 0, "every part of the upper storey is under a roof piece (%d bare spots)" % bare)
	for o: Dictionary in HouseOutdoor.list(doc):
		for st: Dictionary in o.get("stairs", []):
			var f := HouseOutdoor.edge_frame(o, int(st["edge"]))
			_ok(float(f["len"]) < 2.5, "the deck's stair is on a short end (%.2f m, stair %.2f m wide)" % [float(f["len"]), float(st["w"])])
	var o2 := Vector2(float(rec["x"]), float(rec["z"]))
	var arrays: Array = loader.get("_solar_arrays")
	for i in arrays.size():
		if SolarArrayBuilder.centroid((arrays[i] as Dictionary)["poly"]).distance_to(o2) > 25.0:
			continue
		var info: Dictionary = loader.call("get_solar_array_info", i)
		_ok(bool(info.get("on_roof", false)) and int(info.get("drawn_count", 0)) == 43, "43 modules on the roof (%d drawn)" % int(info.get("drawn_count", 0)))
		_ok(((loader.call("get_solar_array_override", i) as Dictionary).get("parts", []) as Array).size() == 5, "in five groups")
	var again: Dictionary = fix2.call("patched", rec.duplicate(true), Callable())
	_ok(JSON.stringify(again) == JSON.stringify(rec), "running the pass twice gives the same record")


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
	if OS.get_environment("HMC_APPLY") == "2":
		# the pass over the player's own edits
		var fix2: Object = (load(FIX2) as GDScript).new()
		var res2: Dictionary = await fix2.call("apply", main, false)
		_ok(bool(res2.get("ok", false)), "pass 2 applied (%s)" % str(res2.get("note", "")))
		await _frames(tree, 30)
		_checks_pass2(main, rec0, loader, fix2)
	elif OS.get_environment("HMC_APPLY") == "6":
		var fix6: Object = (load("res://tools/fixes/house_hillside_pass6.gd") as GDScript).new()
		var res6: Dictionary = await fix6.call("apply", main, false)
		_ok(bool(res6.get("ok", false)), "pass 6 applied (%s)" % str(res6.get("note", "")))
		await _frames(tree, 90)
		_checks_pass6(main, loader, fix6)
	elif OS.get_environment("HMC_APPLY") != "0":
		var fix: Object = (load(FIX) as GDScript).new()
		var res: Dictionary = await fix.call("apply", main, false)
		_ok(bool(res.get("ok", false)), "the fix applied (%s)" % str(res.get("note", "")))
		await _frames(tree, 30)
		_checks_after(main, rec0, loader)
	var rec: Dictionary = PlacedPropService.get_prop_record(main, PROP_ID)
	var spec: Dictionary = rec.get("building_spec", {})
	var doc: Dictionary = spec.get("plan", {})
	if OS.get_environment("HMC_APPLY") in ["0", "6"]:
		_checks_saved(main, loader, spec, doc)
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
	# plan frame: +z is the downhill (lawn) side, +x the pool end, -z uphill
	var g0 := float(gh.call(Vector2(0.0, 0.0)))
	var views := [
		["lawn_west", Vector2(-20.0, 26.0), 1.7, Vector2(0.0, 3.0), 3.0, 60.0],
		["lawn", Vector2(2.0, 34.0), 1.7, Vector2(2.0, 4.0), 3.0, 55.0],
		["photo_west", Vector2(-24.0, 22.0), 1.7, Vector2(-2.0, 5.0), 3.2, 50.0],
		["garage", Vector2(2.0, -24.0), 7.5, Vector2(18.0, -15.0), 4.0, 60.0],
		["garage_door", Vector2(3.0, -14.0), 4.6, Vector2(13.0, -15.0), 3.8, 60.0],
		["stair_open", Vector2(1.8, -0.9), 5.3, Vector2(-1.4, -3.3), 2.3, 75.0],
		["stair_below", Vector2(1.6, -0.6), 1.6, Vector2(-1.4, -3.3), 2.3, 75.0],
		["stair_top", Vector2(-1.2, -2.6), 5.0, Vector2(-1.4, -3.3), 1.5, 95.0],
		["stair_west", Vector2(-2.9, -1.0), 4.6, Vector2(-1.6, -3.6), 2.6, 80.0],
		["meadow", Vector2(26.0, 34.0), 1.7, Vector2(6.0, 2.0), 3.0, 55.0],
		["window_box", Vector2(3.5, 15.0), 1.7, Vector2(3.5, 5.5), 4.0, 50.0],
		["box_side", Vector2(10.5, 9.5), 6.2, Vector2(3.5, 5.9), 5.6, 45.0],
		["box_above", Vector2(3.5, 11.0), 9.5, Vector2(3.5, 5.6), 5.6, 40.0],
		["roof", Vector2(6.0, 24.0), 14.0, Vector2(3.0, 1.0), 6.0, 45.0],
		["clerestory", Vector2(7.0, 12.0), 10.0, Vector2(7.0, -0.5), 6.5, 40.0],
		["deck", Vector2(22.0, 16.0), 4.5, Vector2(11.0, 5.0), 3.2, 55.0],
		["pool", Vector2(27.0, 13.0), 3.0, Vector2(17.5, 4.5), 0.3, 55.0],
		["pool_high", Vector2(24.0, 4.5), 10.0, Vector2(17.5, 4.5), 0.0, 50.0],
		["clerestory_north", Vector2(1.0, -11.0), 9.0, Vector2(4.2, -1.5), 7.3, 40.0],
		["clerestory_side", Vector2(14.0, -6.0), 9.5, Vector2(4.2, -0.5), 7.3, 40.0],
		["clerestory_east", Vector2(11.5, 1.5), 8.6, Vector2(6.0, -0.3), 7.4, 35.0],
		["clerestory_se", Vector2(10.0, 7.0), 9.5, Vector2(5.0, 0.0), 7.3, 40.0],
		["junction", Vector2(11.0, 6.0), 5.6, Vector2(8.0, 1.5), 6.6, 60.0],
		["junction_low", Vector2(9.5, 5.2), 5.0, Vector2(8.0, 2.0), 6.6, 70.0],
		["junction_east", Vector2(16.0, 1.5), 8.0, Vector2(8.0, 1.0), 6.6, 45.0],
		["box_under", Vector2(-2.0, 9.5), 1.7, Vector2(3.5, 5.6), 3.2, 60.0],
		["junction_deck", Vector2(9.6, 6.6), 4.7, Vector2(7.2, 3.2), 6.2, 75.0],
		["junction_top", Vector2(10.5, 6.0), 9.5, Vector2(7.2, 2.5), 6.0, 45.0],
		["junction_north", Vector2(10.0, -1.0), 9.0, Vector2(7.2, 2.5), 6.2, 50.0],
		["east_apex", Vector2(17.0, -1.0), 7.2, Vector2(12.5, -1.0), 6.8, 35.0],
		["uphill", Vector2(-3.0, -26.0), 4.0, Vector2(0.0, -4.0), 3.5, 55.0],
		["uphill_door", Vector2(0.0, -14.0), 4.4, Vector2(0.0, -5.0), 4.0, 55.0],
		["west_end", Vector2(-30.0, 2.0), 3.0, Vector2(-10.0, 0.0), 3.0, 50.0],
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
		cam.global_position = Vector3(e.x, float(gh.call(v[1])) + float(v[2]), e.y)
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
	print("hillside: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
