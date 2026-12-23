extends "res://tools/checks/city_decks_check.gd"

## Ramps, piers and what bridges are built of on a real junction (F-058 phase 5b, sandbox):
##   tools\harness.ps1 -World w6acadacc41dc -RunScript res://tools/checks/city_ramps_check.gd -Label city_ramps -Timeout 900
## A drive leaves the motorway by a ramp for the town's road: no step in its way and no
## grade over what such a road may have. Every mapped bridge stands or has a reason not
## to, its piers clear of the lanes, solid where it is drawn. A picture of each.
##   $env:CRC_HERE = "1"   keep the world's own marker (Berlin: bridges only, no drive)
##   $env:CRC_GPU = "1"    what they cost the graphics card, shown against hidden

const STEP_M := 0.5
const STEP_MAX := 0.05
const KNOWN_ENDS := 8
const KNOWN_FOOT := 3
const GPU_MS := 0.4


func run(main: Node, harness: Node) -> Dictionary:
	_tree = main.get_tree()
	_dir = "user://screenshots/city_ramps"
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	_loader = main.get_node_or_null("TerrainLoader")
	var player := main.get_node_or_null("Player") as CharacterBody3D
	var here := OS.get_environment("CRC_HERE") == "1"
	main.call("set_absolute_hours", floor(float(main.call("get_absolute_hours")) / 24.0) * 24.0 + 11.0)
	main.set("time_scale", 0.0)
	var rt: CityRuntime = _loader.call("city")
	if rt.streets_on():
		rt.set_streets(false)
		await _wait(1.0)
	if not here:
		_tree.root.get_node("SoiService").call("set_center_xz", SITE.x, SITE.y)
		await _wait(0.5)
	rt.set_streets(true)
	var t0 := Time.get_ticks_msec()
	_ok(await _ready_all(rt), "streets and bridges stand (%.0f s)" % (float(Time.get_ticks_msec() - t0) / 1000.0))
	# The rivers are carved again under the bridges, and the streets there graded again:
	# judge what is left when all of it has settled.
	var wn: Node = _loader.call("water_network")
	var calm := 0
	while calm < 120 and Time.get_ticks_msec() - t0 < 240000:
		calm = calm + 1 if rt.streets().is_settled() and not bool(wn.call("is_busy")) else 0
		await _tree.process_frame
	print("cityramps: settled after %.0f s" % (float(Time.get_ticks_msec() - t0) / 1000.0))
	var ds: DeckSet = _loader.call("city_deck_set")
	if ds == null:
		_ok(false, "there are bridges")
		return _done()
	var st: Dictionary = rt.streets().stats
	print("cityramps: %s %s" % [st, rt.decks().stats])
	for k: String in rt.decks().stats:
		if k.begins_with("worst_"):
			_ok(float(rt.decks().stats[k]) <= ROW5_MS, "%s costs at most 3 ms a frame (%.2f)" % [k, float(rt.decks().stats[k])])
	_on_foot(player)
	_bridges(rt, ds)
	await _solid(ds)
	var cam := Camera3D.new()
	cam.far = 6000.0
	main.add_child(cam)
	cam.make_current()
	await _wait(1.0)
	await _pictures(ds, cam)
	if not here:
		await _ramp(main, cam)
	if OS.get_environment("CRC_GPU") == "1":
		await _gpu(rt, ds, cam)
	cam.queue_free()
	return _done()


## Every mapped bridge within reach: a deck, or why not.
func _bridges(rt: CityRuntime, ds: DeckSet) -> void:
	var c := SiteCentre.xz(_loader)
	var reach: float = rt.streets().reach_m
	var why := {}
	var lost: Array = []
	for r: Dictionary in _loader.call("get_osm_roads"):
		var t: Dictionary = r.get("tags", {})
		if str(t.get("bridge", "no")) in ["no", ""]:
			continue
		var p := PackedVector2Array(r["points"])
		var m := p[p.size() / 2] if p.size() > 2 else p[0].lerp(p[-1], 0.5)
		var w := "stands"
		if maxf(absf(m.x - c.x), absf(m.y - c.y)) > reach - 5.0:
			w = "past the streets' reach"
		elif ds.tops(m.x, m.y).is_empty():
			var foot := SmallBridges.is_foot_bridge(t)
			if foot:
				w = "a path over nothing"
			elif not StreetRules.drawn(t):
				w = "a kind of way that is not drawn"
			else:
				w = "drawn as road on the ground"
				if p[0].distance_to(p[-1]) > 25.0:
					lost.append("%s %.0f m" % [t.get("highway"), p[0].distance_to(p[-1])])
		why[w] = int(why.get(w, 0)) + 1
	print("cityramps: mapped bridges %s; long ones on the ground %s" % [why, lost])
	_ok(int(why.get("stands", 0)) > 0, "mapped bridges stand (%d)" % int(why.get("stands", 0)))
	# Piers against the lanes the vehicles use.
	var g: RoadGraph = _loader.call("road_graph")
	var piers := 0
	var hit := 0
	for d: Dictionary in ds.decks:
		for q: Dictionary in d["piers"]:
			piers += 1
			for p: Vector2 in q["cols"]:
				for e in _edges_near(g, p, 1.8):
					if not g.way_of(e).has("bridge"):
						hit += 1
						print("cityramps: a pier of a %s bridge %.1f m high in a %s" % [d["cls"], q["y"] - q["low"], g.way_of(e)["cls"]])
	_ok(hit == 0, "none of %d piers stands in a road" % piers)


## Rays from above and below: solid where the bridge is said to be.
func _solid(ds: DeckSet) -> void:
	await _tree.physics_frame
	await _tree.physics_frame
	var space := (_loader as Node3D).get_world_3d().direct_space_state
	var n := 0
	var bad := 0
	var worst := 0.0
	var lip := 0.0
	var ends := 0
	var feet := 0
	var foot_off := 0
	var foot_worst := 0.0
	var off := 0
	for d: Dictionary in ds.decks:
		# Each end against the road it starts from, at the middle and near both edges.
		for en in 2:
			if d.get("foot", false) or not d["ab"][en]:
				continue
			var q: PackedVector2Array = d["pts"]
			var i := 0 if en == 0 else q.size() - 1
			var out := (q[0] - q[1] if en == 0 else q[-1] - q[-2]).normalized() * 0.4
			var nn: Vector2 = d["n"][i]
			ends += 1
			var mine := 0.0
			for k in [-0.8, 0.0, 0.8]:
				var p := q[i] + nn * float(d["w"]) * float(k)
				var y := float(d["y"][i]) + float(d["t"][i]) * float(d["w"]) * float(k)
				var g := _ground(p + out) - y
				lip = maxf(lip, absf(g))
				if absf(g) > maxf(mine, 0.06):
					mine = absf(g)
					print("cityramps: a lip of %.3f m at the %s end of a %.0f m %s bridge, %.1f across" % [g, "ab"[en], d["L"], d["cls"], k])
			off += 1 if mine > 0.0 else 0
		var pts: PackedVector2Array = d["pts"]
		var under := 0.0
		for i in range(1, pts.size() - 1, 2):
			var y := float(d["y"][i])
			var q := PhysicsRayQueryParameters3D.create(Vector3(pts[i].x, y + 1.0, pts[i].y), Vector3(pts[i].x, y - 1.0, pts[i].y))
			var h := space.intersect_ray(q)
			n += 1
			if h.is_empty():
				bad += 1
			elif d.get("foot", false):
				under = maxf(under, absf((h["position"] as Vector3).y - y))
			elif absf((h["position"] as Vector3).y - y) > worst:
				worst = absf((h["position"] as Vector3).y - y)
				print("cityramps: %.3f m off at %d of %d of a %s bridge (%s)" % [(h["position"] as Vector3).y - y, i, pts.size(), d["cls"], (h["collider"] as Node).name])
		if d.get("foot", false):
			feet += 1
			foot_worst = maxf(foot_worst, under)
			foot_off += 1 if under > 0.12 else 0
	# As mapped in Berlin: a footbridge that forks (its arms lie over each other) and a path along the edge of a road bridge.
	_ok(foot_off <= (KNOWN_FOOT if OS.get_environment("CRC_HERE") == "1" else 0), "footbridges lie clear of the ground and each other (%d of %d do not, worst %.2f m)" % [foot_off, feet, foot_worst])
	# Berlin's crowded station yard has ends no level ground can meet: a lower lane hard
	# against the bridge, junctions drawn over each other. No more than those.
	var known := KNOWN_ENDS if OS.get_environment("CRC_HERE") == "1" else 0
	_ok(off <= known, "bridges start level with their roads, edge to edge (%d of %d ends off, %d known, worst %.3f m)" % [off, ends, known, lip])
	_ok(bad == 0 and worst < 0.12, "solid at %d spots (%d not, worst %.3f m off)" % [n, bad, worst])


func _pictures(ds: DeckSet, cam: Camera3D) -> void:
	var list: Array = ds.decks.duplicate()
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["L"]) > float(b["L"]))
	var roads: Array = list.filter(func(d: Dictionary) -> bool: return not d.get("foot", false))
	var feet: Array = list.filter(func(d: Dictionary) -> bool: return d.get("foot", false))
	var k := 0
	for d: Dictionary in roads.slice(0, 10) + feet.slice(0, 4):
		var pts: PackedVector2Array = d["pts"]
		var m := pts[pts.size() / 2]
		var along := (pts[-1] - pts[0]).normalized()
		var side := along.orthogonal()
		var y := float(d["y"][pts.size() / 2])
		var far := clampf(float(d["L"]) * 0.55, 14.0, 45.0)
		var eye := m + side * far - along * far * 0.5
		var ey := maxf(float(_loader.call("water_height_at", eye.x, eye.y)) if _loader.has_method("water_height_at") else _ground(eye), _ground(eye)) + 2.4
		cam.look_at_from_position(Vector3(eye.x, ey, eye.y), Vector3(m.x, y - 1.0, m.y))
		await _wait(0.5)
		await _grab("b%02d_side_%s" % [k, d["cls"]])
		if k < 6 or d.get("foot", false):
			var e := pts[0] - along * 9.0
			cam.look_at_from_position(Vector3(e.x, float(d["y"][0]) + 2.2, e.y), Vector3(m.x, y + 0.4, m.y))
			await _wait(0.4)
			await _grab("b%02d_along" % k)
		k += 1


## Off the motorway by a ramp: the way's own heights, then a van on it.
func _ramp(main: Node, cam: Camera3D) -> void:
	var g: RoadGraph = _loader.call("road_graph", true)
	var from: Array = []
	var to: Array = []
	for e in g.edge_count():
		if g.nodes[g.e_a[e]].distance_to(SITE) > 900.0:
			continue
		var cls := str(g.way_of(e)["cls"])
		if cls == "motorway":
			from.append(g.e_a[e] if g.e_dir[e] >= 0 else g.e_b[e])
		elif cls in ["tertiary", "secondary"]:
			to.append(g.e_a[e])
	var best := {}
	var score := 0.0
	var ends: Array = []
	print("cityramps: %d places on the motorway, %d on the town's road, %d nodes" % [from.size(), to.size(), g.node_count()])
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in (1500 if not from.is_empty() and not to.is_empty() else 0):
		for j in 1:
			var a: int = from[rng.randi() % from.size()]
			var b: int = to[rng.randi() % to.size()]
			var r := RoadRouter.route(g, a, b)
			if not r.get("ok", false) or (r["nodes"] as PackedInt32Array).size() < 4:
				continue
			var link := 0.0
			var total := 0.0
			var way := {}
			for e: int in r["edges"]:
				var l := g.nodes[g.e_a[e]].distance_to(g.nodes[g.e_b[e]])
				total += l
				var cls := str(g.way_of(e)["cls"])
				way[cls] = float(way.get(cls, 0.0)) + l
				if cls.ends_with("_link"):
					link += l
				if g.way_of(e).has("bridge"):
					link += 100.0
			if link > score and total < 2200.0 and float(way.get("motorway", 0.0)) > 60.0:
				score = link
				best = way
				ends = [a, b]
	_ok(not ends.is_empty(), "a way off the motorway by a ramp %s" % best)
	if ends.is_empty():
		return
	var leg := _leg(g, ends[0], ends[1], float(main.call("get_absolute_hours")))
	var ds: DeckSet = _loader.call("city_deck_set")
	var pts := PackedVector2Array()
	for q: Array in leg["route"]:
		pts.append(Vector2(q[0], q[1]))
	var fine := PackedVector2Array()
	var ss := PackedFloat32Array()
	var s := 0.0
	var road_s := INF
	for i in pts.size() - 1:
		if i > 0 and road_s == INF and (pts[i + 1] - pts[i]).dot(pts[i] - pts[i - 1]) < 0.0:
			road_s = s - 1.0    # the van turns round to park
		var l := pts[i].distance_to(pts[i + 1])
		var n := maxi(1, ceili(l / STEP_M))
		for j in n:
			fine.append(pts[i].lerp(pts[i + 1], float(j) / float(n)))
			ss.append(s + l * float(j) / float(n))
		s += l
	var ys := PackedFloat32Array()
	var up := 0
	for i in fine.size():
		var y := _ground(fine[i])
		var lay := VehicleDrive.bridge_layer(leg, ss[i])
		if lay > 0:
			var dir := (fine[mini(i + 1, fine.size() - 1)] - fine[maxi(i - 1, 0)]).normalized()
			var dy := ds.road_y(fine[i].x, fine[i].y, dir, lay)
			if not is_nan(dy):
				y = dy
				up += 1
		ys.append(y)
	var step := 0.0
	var at := 0.0
	var c0 := 0
	var steep := 0.0
	var steep_at := 0.0
	for i in range(2, ys.size()):
		var d := absf(ys[i] - 2.0 * ys[i - 1] + ys[i - 2])   # a step, whatever the grade
		if d > step:
			step = d
			at = ss[i]
			c0 = i
	var w := int(10.0 / STEP_M)
	for i in range(w, ys.size()):
		var d := absf(ys[i] - ys[i - w]) / maxf(ss[i] - ss[i - w], 1.0)
		if d > steep:
			steep = d
			steep_at = ss[i]
	print("cityramps: the worst step is on layers %s" % [range(maxi(c0 - 4, 0), mini(c0 + 3, ss.size())).map(func(i: int) -> int: return VehicleDrive.bridge_layer(leg, ss[i]))])
	var gr: StreetGrader = (_loader.call("city") as CityRuntime).streets().get("_grader")
	for i in range(maxi(c0 - 3, 0), mini(c0 + 2, fine.size())):
		var p := fine[i]
		var l := ""
		for q: Array in gr.quads:
			var a: Vector2 = q[0]
			var d: Vector2 = q[1] - a
			var t := (p - a).dot(d) / maxf(d.length_squared(), 0.001)
			var lat := (p - a).dot(Vector2(d.y, -d.x).normalized())
			if t >= -0.2 and t <= 1.2 and absf(lat) < float(q[6]) + 2.2:
				l += " street %d t %.2f lat %.1f of %.1f h %.3f;" % [q[11], t, lat, q[6], lerpf(q[4], q[5], t) + lerpf(q[9], q[10], t) * lat - ys[i]]
		for q: Array in gr.polys:
			if Geometry2D.is_point_in_polygon(p, q[0]):
				l += " plate h %.3f;" % (StreetProfile.plane_h(q[1], p) - ys[i])
		print("cityramps:   ", l)
	print("cityramps: heights round the worst step %s" % [Array(ys.slice(maxi(0, c0 - 14), c0 + 14)).map(func(y: float) -> float: return snappedf(y - ys[c0], 0.01))])
	print("cityramps: %.0f m, %.0f m of it on bridges, from %.1f to %.1f m" % [s, up * STEP_M, ys[0], ys[-1]])
	# The road itself, by rays: heights asked for between the ground's 1.5 m grid points
	# still carry the bare land's own bumps (up to 8 cm, slice 3a), the surface does not.
	var space: PhysicsDirectSpaceState3D = _tree.root.world_3d.direct_space_state
	var hit := PackedFloat32Array()
	var none := 0
	for i in fine.size():
		var rq := PhysicsRayQueryParameters3D.create(Vector3(fine[i].x, ys[i] + 1.0, fine[i].y), Vector3(fine[i].x, ys[i] - 1.0, fine[i].y))
		var h := space.intersect_ray(rq)
		none += 1 if h.is_empty() else 0
		hit.append((h["position"] as Vector3).y if not h.is_empty() else ys[i])
	var rstep := 0.0
	var rat := 0
	for i in range(2, hit.size()):
		var d := absf(hit[i] - 2.0 * hit[i - 1] + hit[i - 2])
		if d > rstep and ss[i] <= road_s:
			rstep = d
			rat = i
	print("cityramps: the way there, metres from its end %s" % [Array(fine.slice(maxi(0, rat - 8), rat + 8)).map(func(p: Vector2) -> Vector2: return (p - fine[-1]).snappedf(0.01))])
	print("cityramps: the surface round its worst step %s" % [Array(hit.slice(maxi(0, rat - 8), rat + 8)).map(func(y: float) -> float: return snappedf(y - hit[rat], 0.01))])
	# A step stays as high however short the looks are; a change of slope does not. Look
	# again every 5 cm round every place that stood out.
	var lip := 0.0
	var lip_at := 0.0
	for i in range(2, hit.size()):
		if ss[i] > road_s or absf(hit[i] - 2.0 * hit[i - 1] + hit[i - 2]) < 0.02:
			continue
		var before := INF
		for k in 21:
			var p := fine[i - 2].lerp(fine[i], float(k) / 20.0)
			var rq := PhysicsRayQueryParameters3D.create(Vector3(p.x, hit[i] + 1.0, p.y), Vector3(p.x, hit[i] - 1.0, p.y))
			var h := space.intersect_ray(rq)
			var y := (h["position"] as Vector3).y if not h.is_empty() else hit[i]
			if before != INF and absf(y - before) > lip:
				lip = absf(y - before)
				lip_at = ss[i]
			before = y
	print("cityramps: sharpest change of slope %.0f %% at %.0f m, highest step %.3f m at %.0f m" % [rstep / STEP_M * 100.0, ss[rat], lip, lip_at])
	_ok(rstep / STEP_M <= 0.15, "no change of slope over 15 %% (%.0f %%)" % (rstep / STEP_M * 100.0))
	rstep = lip
	_ok(none == 0 and rstep <= STEP_MAX, "the road has no step over 5 cm (%.3f at %.0f of %.0f m, %d places with nothing under them)" % [rstep, lip_at, s, none])
	_ok(step <= 0.08, "nor do the heights a vehicle asks for, within 8 cm (%.3f at %.0f m)" % [step, at])
	_ok(steep <= 0.10, "no grade over what the roads may have (%.3f at %.0f m)" % [steep, steep_at])
	# Where the ramp leaves, the bends and the end.
	var bridge_s: float = float((leg["bridge"] as Array)[0][0]) if leg.has("bridge") else s * 0.8
	for q: Array in [["r0_leaving", 0.12], ["r1_bend", 0.45], ["r2_bridge", bridge_s / s - 0.02], ["r3_end", 0.93], ["r4_step", at / s - 0.02], ["r5_steep", steep_at / s - 0.02]]:
		var i := clampi(int(float(q[1]) * fine.size()), 1, fine.size() - 2)
		var dir := (fine[mini(i + 12, fine.size() - 1)] - fine[i]).normalized()
		var e := fine[i] - dir * 8.0
		cam.look_at_from_position(Vector3(e.x, ys[i] + 3.0, e.y), Vector3(fine[i].x, ys[i], fine[i].y) + Vector3(dir.x, 0, dir.y) * 14.0)
		await _wait(0.5)
		await _grab(str(q[0]))
	var mid := fine[fine.size() / 2]
	cam.look_at_from_position(Vector3(mid.x - 90.0, ys[ys.size() / 2] + 110.0, mid.y + 90.0), Vector3(mid.x, ys[ys.size() / 2], mid.y))
	await _wait(0.8)
	await _grab("r6_from_above")
	_loader.call("clear_vehicle_arrivals")
	_loader.call("clear_vehicle_departures")
	var end: Array = leg["park"]
	var vid := PlacedPropService.place_prepped_at(main, VehicleBuilder.MODEL_ID,
		{"record_extra": {"vehicle_spec": VehicleSpec.to_json_safe(VehiclePresets.builtin("van")), "collision_enabled": true}}, end[0], end[1], end[2])
	await _wait(0.4)
	var spot := fine[clampi(int(bridge_s / s * fine.size()) + 30, 0, fine.size() - 1)]
	var eye := spot + Vector2(24.0, 18.0)
	cam.look_at_from_position(Vector3(eye.x, _ground(eye) + 9.0, eye.y), Vector3(spot.x, ys[int(bridge_s / s * (ys.size() - 1))], spot.y))
	var r := await _drive(main, vid, leg, spot, "r7_van")
	_ok(r["n"] > 40 and r["worst"] < 0.08, "a van drives it with its wheels on the road (%d looks, worst %.3f m at %.0f m)" % [r["n"], r["worst"], r["where"]])
	_loader.call("delete_prop_by_id", vid)


func _gpu(rt: CityRuntime, ds: DeckSet, cam: Camera3D) -> void:
	var d: Dictionary = ds.decks[0]
	for q: Dictionary in ds.decks:
		if not q.get("foot", false) and float(q["L"]) > float(d["L"]):
			d = q
	var pts: PackedVector2Array = d["pts"]
	var m := pts[pts.size() / 2]
	var side := (pts[-1] - pts[0]).normalized().orthogonal() * 26.0
	cam.look_at_from_position(Vector3(m.x + side.x, _ground(m + side) + 2.0, m.y + side.y), Vector3(m.x, float(d["y"][pts.size() / 2]), m.y))
	var vp := _tree.root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	await _wait(2.0)
	var root: Node = rt.decks().get("_root")
	var diffs: Array = []
	for k in 8:
		var a := await _ms(vp, root, true)
		var b := await _ms(vp, root, false)
		diffs.append(a - b)
	(root as Node3D).visible = true
	diffs.sort()
	print("cityramps: gpu differences %s" % [diffs])
	# What it is made of: shadows, then rails.
	var all: Array = root.find_children("*", "MeshInstance3D", true, false)
	var cast := all.map(func(q: MeshInstance3D) -> int: return q.cast_shadow)
	var rails := all.filter(func(q: MeshInstance3D) -> bool: return q.name == "More")
	var sh: Array = []
	var ra: Array = []
	for k in 6:
		var full := await _ms(vp, root, true)
		for q: MeshInstance3D in all:
			q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sh.append(full - await _ms(vp, root, true))
		for i in all.size():
			(all[i] as MeshInstance3D).cast_shadow = cast[i]
		full = await _ms(vp, root, true)
		for q: MeshInstance3D in rails:
			q.visible = false
		ra.append(full - await _ms(vp, root, true))
		for q: MeshInstance3D in rails:
			q.visible = true
	sh.sort()
	ra.sort()
	print("cityramps: gpu of the shadows %.2f, of the rails %.2f, whole frame %.2f" % [sh[3], ra[3], await _ms(vp, root, true)])
	# From where a person stands on the road that goes over it.
	var a := pts[0] - (pts[1] - pts[0]).normalized() * 30.0
	cam.look_at_from_position(Vector3(a.x, _ground(a) + 1.8, a.y), Vector3(m.x, float(d["y"][pts.size() / 2]) + 1.0, m.y))
	await _wait(1.0)
	var over: Array = []
	for k in 6:
		var x := await _ms(vp, root, true)
		over.append(x - await _ms(vp, root, false))
	(root as Node3D).visible = true
	over.sort()
	print("cityramps: gpu driving over it %.2f" % over[3])
	_ok(float(diffs[diffs.size() / 2]) <= GPU_MS, "bridges cost at most %.1f ms of GPU beside one (%.2f)" % [GPU_MS, float(diffs[diffs.size() / 2])])


func _ms(vp: RID, root: Node, on: bool) -> float:
	(root as Node3D).visible = on
	for i in 12:
		await _tree.process_frame
	var all: Array = []
	for i in 40:
		await _tree.process_frame
		all.append(RenderingServer.viewport_get_measured_render_time_gpu(vp))
	all.sort()
	return all[all.size() / 2]
