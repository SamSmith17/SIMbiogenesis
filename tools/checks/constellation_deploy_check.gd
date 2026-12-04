extends RefCounted
## A Constellation deployed and packed up by the crew, hex by hex (sandbox,
## Walton; F-041, LinkageDeploySequence):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/constellation_deploy_check.gd -Label constellation_deploy -Timeout 2400
## A packed Constellation kit on open ground by the festival field, handed to
## the nearest crew. It arrives folded but assembled: five bundles in the
## yard, each carried to a staging spot clear of the array, opened there, and
## walked round the outside and in to its slot beside the last. Checked:
## the site runs the sequence (no pieces), no hex ever overlaps one already
## home (beyond the array's own neighbours touching), hexes only ever go
## home, the real frame stands open at the end exactly where the hexes went,
## and the pack-up runs it backwards to a crate. Shots of a hex opening, a
## hex walked home and the finished array.

var _fails: Array = []
const SHOT_DIR := "user://screenshots/constellation_deploy"
var _cam: Camera3D = null


func _ok(cond: bool, what: String) -> void:
	print("constellation-deploy %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _shot(main: Node, name: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := main.get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SHOT_DIR))
	img.save_png("%s/%s.png" % [SHOT_DIR, name])
	print("constellation-deploy shot: %s" % name)


func _look(main: Node, at: Vector2, r: float) -> void:
	if _cam == null:
		_cam = Camera3D.new()
		_cam.name = "ConstellationCheckCam"
		_cam.fov = 55.0
		main.add_child(_cam)
		main.call("push_camera_claim", "constellation_deploy_check", {"camera_id": _cam.get_instance_id()})
	var gy := TerrainSurfaceQuery.ground_height_at(main, at.x, at.y)
	var target := Vector3(at.x, gy + 1.0, at.y)
	var eye := target + Vector3(r * 0.55, r * 0.75, r * 0.65)
	_cam.global_transform = Transform3D(Basis.looking_at(target - eye, Vector3.UP), eye)


func _free_spot(loader: Node, centre: Vector2, half: float) -> Vector2:
	for r in [0.0, 30.0, 45.0, 60.0, 80.0, 100.0, 130.0, 160.0, 200.0, 250.0, 300.0]:
		for k in 16:
			var a := float(k) * TAU / 16.0
			var c: Vector2 = centre + Vector2(cos(a), sin(a)) * float(r)
			var ok := true
			for dx in [-half, 0.0, half]:
				for dz in [-half, 0.0, half]:
					if ok and not str(loader.call("camp_area_at", c + Vector2(float(dx), float(dz)))).is_empty():
						ok = false
			if ok and loader.has_method("festival_ground_free") and not bool(loader.call("festival_ground_free", c, half)):
				ok = false
			if ok:
				return c
	return Vector2.INF


## A builder's beams in world plan (xz), as a hull.
func _hull(b: LinkageStructureBuilder) -> PackedVector2Array:
	var arr := PackedVector2Array()
	var off := b.frame_offset()
	var xf := b.global_transform
	for bm in b.last_frame().get("beams", []):
		for c in bm["corners"]:
			var v := xf * ((c as Vector3) * 0.0254 + off)
			arr.append(Vector2(v.x, v.z))
	return Geometry2D.convex_hull(arr)


## The real frame's copies in world plan, by slot.
func _copy_hulls(b: LinkageStructureBuilder) -> Dictionary:
	var pts := {}
	var off := b.frame_offset()
	var xf := b.global_transform
	for bm in b.last_frame().get("beams", []):
		var slot := int(bm.get("array_index", 0))
		var arr: PackedVector2Array = pts.get(slot, PackedVector2Array())
		for c in bm["corners"]:
			var v := xf * ((c as Vector3) * 0.0254 + off)
			arr.append(Vector2(v.x, v.z))
		pts[slot] = arr
	var out := {}
	for k in pts:
		out[k] = Geometry2D.convex_hull(pts[k])
	return out


func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return absf(a) * 0.5


func _overlap(a: PackedVector2Array, b: PackedVector2Array) -> float:
	var s := 0.0
	for poly in Geometry2D.intersect_polygons(a, b):
		s += _area(poly)
	return s


func _mid(h: PackedVector2Array) -> Vector2:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for v in h:
		lo = lo.min(v)
		hi = hi.max(v)
	return (lo + hi) * 0.5


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await _settle(tree, 20)
	var sgv := ServiceLocator.graph()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	_ok(sgv != null and loader != null, "graph view + terrain loader are up")
	if sgv == null or loader == null:
		return {"ok": false}
	var sd: SiteDeployDirector = sgv.call("site_deploy")
	sd.clear()
	main.set("time_scale", 0.001)
	var day0: float = floor(float(main.call("get_absolute_hours")) / 24.0) * 24.0
	main.call("set_absolute_hours", day0 + 11.0)
	PopTestPrefs.set_festival_target_people(0)
	main.call("open_festival_mode")
	for _i in 900:
		await tree.process_frame
		if bool(main.call("festival_mode_active")):
			break
	await _settle(tree, 30)
	if loader.has_method("apply_festival_population_target"):
		loader.call("apply_festival_population_target")
	main.set("time_scale", 0.02)
	await tree.create_timer(4.0).timeout
	main.set("time_scale", 0.001)
	var cfg: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://core/linkage/presets/ll_constellation.json"))
	var p := LinkageParams.new()
	p.from_config(cfg as Dictionary)
	var tl0 := LinkageDeploySequence.plan(p, {"crew": 8})
	var half := float(tl0["stage_r"]) + float(tl0["r_max"]) + 4.0
	var at := _free_spot(loader, SiteCentre.xz(main), half)
	_ok(at != Vector2.INF, "open ground for a Constellation and its yard (%.0f m square)" % (half * 2.0))
	if at == Vector2.INF:
		return {"ok": false, "failures": _fails}
	var r: Dictionary = PlacedPropService.place_model_at_xz(main, LinkageStructureBuilder.MODEL_ID, at.x, at.y,
		{"packed": true, "linkage_spec": cfg})
	_ok(bool(r.get("ok", false)), "the packed Constellation kit is placed")
	var pid := str(r.get("prop_id", ""))
	await _settle(tree, 10)
	await _phase(main, tree, sd, pid, at, SiteDeploySchedule.ACTION_DEPLOY)
	await _interact_phase(main, tree, pid, at)
	await _phase(main, tree, sd, pid, at, SiteDeploySchedule.ACTION_PACKUP)
	main.call("pop_camera_claim", "constellation_deploy_check")
	if _cam != null:
		_cam.queue_free()
	loader.call("delete_prop_by_id", pid)
	return {"ok": _fails.is_empty(), "failures": _fails}


## The player's own Interact on the placed array: stow copy by copy (each hex
## walked out to the staging spot, folded, walked back folded), a reverse
## mid-flight, then deploy again; never more overlap than at rest.
func _interact_phase(main: Node, tree: SceneTree, pid: String, at: Vector2) -> void:
	var prop := PlacedPropService._find_prop_node(main, pid)
	var rt: LinkageDeployRuntime = null
	if prop != null:
		for c in prop.get_children():
			if c is LinkageDeployRuntime:
				rt = c
	_ok(rt != null, "interact: the placed frame has its deploy runtime")
	if rt == null:
		return
	var model := prop.get_node("ModelRoot") as LinkageStructureBuilder
	rt.toggle_deploy()
	_ok(rt.is_sequencing() and rt.sequence_hexes().size() == 5 and not model.visible,
		"interact: stowing plays hex by hex (%d hexes, builder hidden %s)" % [rt.sequence_hexes().size(), str(not model.visible)])
	var first := {}
	var last := {}
	var worst := 0.0
	var where := ""
	var shot := false
	var t := 0.0
	while rt.is_sequencing() and t < 60.0:
		await tree.process_frame
		t += tree.root.get_process_delta_time()
		var hexes := rt.sequence_hexes()
		var hulls := {}
		for i in hexes.size():
			if is_instance_valid(hexes[i]):
				hulls[i] = _hull(hexes[i] as LinkageStructureBuilder)
		if first.is_empty():
			first = hulls
		last = hulls
		for i in hulls:
			for j in hulls:
				if int(i) < int(j):
					var o := _overlap(hulls[i], hulls[j])
					if o > worst:
						worst = o
						where = "hex %d vs %d at %.1f s" % [int(i), int(j), t]
		if not shot and t > 2.0:
			shot = true
			_look(main, at, 26.0)
			await tree.create_timer(0.4).timeout
			await _shot(main, "interact_stowing")
	var base := 0.0
	for i in first:
		for j in first:
			if i != j:
				base = maxf(base, _overlap(first[i], first[j]))
				if last.has(j):
					base = maxf(base, _overlap(first[i], last[j]))
	_ok(not rt.is_sequencing(), "interact: the stow finished (%.1f s real)" % t)
	_ok(worst <= base + 0.02, "interact: no hex overlaps another more than at rest (worst %.3f m2 at %s; at rest %.3f)" % [worst, where, base])
	_ok(not bool(PlacedPropService.get_prop_record(main, pid).get("linkage_deployed", true)) and model.visible
		and rt.sequence_hexes().is_empty(), "interact: it ends stowed, the real frame shown again")
	# Reverse mid-flight: open, change your mind, it folds back.
	rt.toggle_deploy()
	await tree.create_timer(3.0).timeout
	var tt := rt.sequence_time()
	rt.toggle_deploy()
	await tree.create_timer(0.5).timeout
	_ok(rt.sequence_time().x < tt.x + 0.01, "interact: a second Interact turns it back (%.0f -> %.0f s)" % [tt.x, rt.sequence_time().x])
	var t2 := 0.0
	while rt.is_sequencing() and t2 < 30.0:
		await tree.create_timer(0.2).timeout
		t2 += 0.2
	_ok(not rt.is_deployed() and model.visible, "interact: turned back, it is stowed again")
	rt.toggle_deploy()
	var t3 := 0.0
	while rt.is_sequencing() and t3 < 60.0:
		await tree.create_timer(0.2).timeout
		t3 += 0.2
	await _settle(tree, 10)
	_ok(rt.is_deployed() and bool(PlacedPropService.get_prop_record(main, pid).get("linkage_deployed", false)),
		"interact: deployed again hex by hex (%.1f s real)" % t3)


func _phase(main: Node, tree: SceneTree, sd: SiteDeployDirector, pid: String, at: Vector2, action: String) -> void:
	var deploy := action == SiteDeploySchedule.ACTION_DEPLOY
	var word := "deploy" if deploy else "pack-up"
	var q: Dictionary = sd.queue_item("prop", pid, action)
	_ok(bool(q.get("ok", false)), "the %s is handed to a crew %s" % [word, str(q.get("error", ""))])
	main.set("time_scale", 0.004)
	var site: PalletRackBuildSite = null
	for _i in 120:
		await tree.create_timer(0.5).timeout
		site = PalletRackBuildSite.site_for(main, pid)
		if site != null and site.is_running():
			break
	_ok(site != null and site.is_sequence(), "%s: the crew site runs it hex by hex (no pieces)" % word)
	if site == null or not site.is_sequence():
		return
	var run: Dictionary = PlacedPropService.get_prop_record(main, pid).get(PalletRackBuildSite.RECORD_KEY, {})
	_ok(bool(run.get("preassembled", false)), "%s: the frame arrives and leaves assembled" % word)
	_ok(site.hex_nodes().size() == 5, "%s: five hexes (%d)" % [word, site.hex_nodes().size()])
	var tl := site.timeline()
	var stage: Vector2 = tl["stage"]
	var model_xf: Transform3D = (PlacedPropService._find_prop_node(main, pid).get_node("ModelRoot") as Node3D).global_transform
	var stage_w := model_xf * Vector3(stage.x, 0.0, stage.y)
	var stats := {"worst": 0.0, "where": "", "back": 0, "last": -1, "opening": false, "walked": false,
		"crew": 0, "max_home": 0, "min_home": 99, "samples": 0}
	main.set("time_scale", 0.06)
	var done := false
	var t := 0.0
	while t < 1800.0:
		await tree.create_timer(0.1).timeout
		t += 0.1
		var rec := PlacedPropService.get_prop_record(main, pid)
		var finished := (not bool(rec.get("packed", false))) if deploy else bool(rec.get("packed", false))
		site = PalletRackBuildSite.site_for(main, pid)
		if site == null or not site.is_running() or not site.is_sequence():
			if finished:
				done = true
				break
			continue
		var st := site.last_state()
		var hs: Array = st.get("hexes", [])
		var nodes := site.hex_nodes()
		var home := 0
		var active := -1
		for i in hs.size():
			var sti := str((hs[i] as Dictionary)["state"])
			if sti == "placed":
				home += 1
			elif sti in ["carried", "opening", "walked", "assembling"]:
				active = i
		stats["samples"] = int(stats["samples"]) + 1
		stats["max_home"] = maxi(int(stats["max_home"]), home)
		stats["min_home"] = mini(int(stats["min_home"]), home)
		if int(stats["last"]) >= 0 and ((deploy and home < int(stats["last"])) or (not deploy and home > int(stats["last"]))):
			stats["back"] = int(stats["back"]) + 1
		stats["last"] = home
		if active >= 0 and active < nodes.size():
			var me := _hull(nodes[active] as LinkageStructureBuilder)
			for j in hs.size():
				if j == active or str((hs[j] as Dictionary)["state"]) != "placed":
					continue
				var o := _overlap(me, _hull(nodes[j] as LinkageStructureBuilder))
				if o > float(stats["worst"]):
					stats["worst"] = o
					stats["where"] = "hex %d %s vs %d" % [active, str((hs[active] as Dictionary)["state"]), j]
			var shown := 0
			for f in site.crew_figures():
				if (f as Node3D).visible:
					shown += 1
			stats["crew"] = maxi(int(stats["crew"]), shown)
			var sa := str((hs[active] as Dictionary)["state"])
			if deploy and sa == "opening" and not bool(stats["opening"]) and home >= 1:
				stats["opening"] = true
				var keep := float(main.get("time_scale"))
				main.set("time_scale", 0.0005)
				_look(main, Vector2(stage_w.x, stage_w.z), 16.0)
				await tree.create_timer(1.2).timeout
				await _shot(main, "hex_opening_at_staging")
				main.set("time_scale", keep)
			if deploy and sa == "walked" and not bool(stats["walked"]) and home >= 2:
				stats["walked"] = true
				var keep2 := float(main.get("time_scale"))
				main.set("time_scale", 0.0005)
				_look(main, at, 22.0)
				await tree.create_timer(1.2).timeout
				await _shot(main, "hex_walked_home")
				main.set("time_scale", keep2)
		if finished and (not deploy or home >= 5):
			done = true
			break
	# The array's own neighbours touch where their outer beams meet: the
	# real frame at its deployed pose is the baseline.
	await _settle(tree, 30)
	var prop := PlacedPropService._find_prop_node(main, pid)
	var model := prop.get_node_or_null("ModelRoot") if prop != null else null
	var base := 0.06
	if deploy and model is LinkageStructureBuilder:
		for _i in 40:
			if bool(PlacedPropService.get_prop_record(main, pid).get("linkage_deployed", false)):
				break
			await tree.create_timer(0.5).timeout
		var copies := _copy_hulls(model as LinkageStructureBuilder)
		var keys := copies.keys()
		var b2 := 0.0
		for i in keys.size():
			for j in range(i + 1, keys.size()):
				b2 = maxf(b2, _overlap(copies[keys[i]], copies[keys[j]]))
		base = b2 + 0.02
		# The hexes went exactly where the real frame's copies stand.
		var tl2 := site.timeline() if site != null else tl
		var worst_mid := 0.0
		var hexes: Array = tl2.get("hexes", [])
		for hx in hexes:
			var home2: Vector2 = (hx as Dictionary)["home"]
			var hw := model_xf * Vector3(home2.x, 0.0, home2.y)
			var slot := int((hx as Dictionary)["slot"])
			if copies.has(slot):
				worst_mid = maxf(worst_mid, _mid(copies[slot]).distance_to(Vector2(hw.x, hw.z)))
		_ok(not hexes.is_empty() and worst_mid < 0.08,
			"deploy: each hex went where the real frame's copy stands (worst %.3f m)" % worst_mid)
		_ok(bool(PlacedPropService.get_prop_record(main, pid).get("linkage_deployed", false)),
			"deploy: the real frame stands open (linkage_deployed)")
		_ok(model.is_visible_in_tree() and not bool(prop.get_meta("under_construction", false)),
			"deploy: the real Constellation stands at the end")
		_look(main, at, 22.0)
		await tree.create_timer(1.0).timeout
		await _shot(main, "constellation_deployed")
	else:
		var rec2 := PlacedPropService.get_prop_record(main, pid)
		_ok(bool(rec2.get("packed", false)), "pack-up: it ends as its crate")
	_ok(done, "%s: finished (%.0f s real)" % [word, t])
	print("constellation-deploy %s stats: %s" % [word, str(stats)])
	_ok(int(stats["samples"]) > 20, "%s: watched (%d samples)" % [word, int(stats["samples"])])
	_ok(float(stats["worst"]) <= base, "%s: no hex overlaps one already home (worst %.3f m2 at %s; the array's own neighbours %.3f)" % [
		word, float(stats["worst"]), str(stats["where"]), base - 0.02])
	_ok(int(stats["back"]) == 0, "%s: hexes only %s" % [word, "go home" if deploy else "leave"])
	if deploy:
		_ok(int(stats["min_home"]) == 0 and int(stats["max_home"]) >= 4,
			"deploy: from none home to all home (%d .. %d)" % [int(stats["min_home"]), int(stats["max_home"])])
		_ok(bool(stats["opening"]) and bool(stats["walked"]), "deploy: a hex seen opening at the staging spot and one walked home")
		_ok(int(stats["crew"]) >= 2, "deploy: the crew is on the hex (%d drawn)" % int(stats["crew"]))
	else:
		_ok(int(stats["max_home"]) >= 4 and int(stats["min_home"]) == 0,
			"pack-up: from all home to none (%d .. %d)" % [int(stats["max_home"]), int(stats["min_home"])])
