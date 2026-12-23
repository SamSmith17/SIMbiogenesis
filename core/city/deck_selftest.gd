extends SceneTree

## Offline checks of the second surface (F-058 phase 5a): where bridges' decks lie,
## what they ask of the streets, and every question asked of them. Made-up roads only.
##   Godot --headless --path . --script core/city/deck_selftest.gd

const EXPECTED_CHECKS := 70

var _n := 0
var _fail := 0


func _initialize() -> void:
	_test_embankment()
	_test_dam()
	_test_level_ground()
	_test_three_levels()
	_test_twins()
	_test_stream_and_rail()
	_test_short_approach()
	_test_queries()
	_test_no_bridges()
	_test_slab()
	_test_ground_kept_below()
	_test_people()
	_test_vehicles()
	if _n != EXPECTED_CHECKS:
		_ok(false, "check count %d, expected %d" % [_n, EXPECTED_CHECKS])
	print("deck_selftest: %d checks, %d failed -> %s" % [_n, _fail, "PASS" if _fail == 0 else "FAIL"])
	quit(0 if _fail == 0 else 1)


func _ok(c: bool, what: String) -> void:
	_n += 1
	if not c:
		_fail += 1
		print("  FAIL ", what)


func _line(a: Vector2, b: Vector2, tags: Dictionary, step: float = 20.0) -> Dictionary:
	var n := maxi(1, ceili(a.distance_to(b) / step))
	var pts := PackedVector2Array()
	for k in n + 1:
		pts.append(a.lerp(b, float(k) / float(n)))
	return {"points": pts, "tags": tags}


## A street along `dir` through c with a bridge of half length h in its middle.
func _over(c: Vector2, dir: Vector2, h: float, cls: String, layer: int = 1, far: float = 300.0, more: Dictionary = {}) -> Array:
	var t := {"highway": cls}
	t.merge(more)
	var b := t.duplicate()
	# One piece: a shared vertex would make a junction of the crossing.
	b.merge({"bridge": "yes", "layer": str(layer)})
	return [_line(c - dir * far, c - dir * h, t), _line(c - dir * h, c + dir * h, b, 1000.0), _line(c + dir * h, c + dir * far, t)]


func _solve(roads: Array, fn: Callable, under: Array = []) -> Dictionary:
	var gr := StreetGround.make(WaterGroundSampler.from_fn(fn), TerrainEditTiles.new(), TerrainEditTiles.new())
	var net := StreetNet.build(roads, Vector2.ZERO, 600.0)
	DeckProfile.mark(net, under)
	StreetProfile.run(net, gr)
	var dk := DeckProfile.run(net, gr, under)
	return {"net": net, "gr": gr, "decks": dk, "set": DeckSet.make(dk)}


func _flat(_x: float, _z: float) -> float:
	return 10.0


## The height of the drawn street (not a bridge) at a spot, NAN when none.
func _street(net: StreetNet, p: Vector2) -> float:
	for c: Dictionary in net.chains:
		if c["dead"] or not c.has("hs"):
			continue
		var h := StreetNet.nearest(c, p)
		if not h[2] and absf(h[1]) < 1.0:
			return StreetProfile.surface(c, h[0], h[1])[0]
	return NAN


## Decks meet the streets at both ends.
func _meet(s: Dictionary) -> float:
	var worst := 0.0
	for d: Dictionary in s["decks"]:
		var pts: PackedVector2Array = d["pts"]
		for en in 2:
			var i := 0 if en == 0 else pts.size() - 1
			var out := (pts[i] - pts[1 if en == 0 else i - 1]).normalized()
			var y := _street(s["net"], pts[i] + out * 0.6)
			if not is_nan(y):
				worst = maxf(worst, absf(y - float(d["y"][i])))
	return worst


func _test_embankment() -> void:
	# The road stands on its bank; the map's ground has the gap it crosses.
	var fn := func(x: float, z: float) -> float:
		return 10.0 + 6.0 * smoothstep(10.0, 18.0, absf(x)) * (1.0 - smoothstep(9.0, 22.0, absf(z)))
	var s := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 20.0, "primary") + [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"})], fn)
	_ok(s["decks"].size() == 1, "one deck over the gap")
	var y := (s["set"] as DeckSet).tops(0, 0)
	_ok(y.size() == 1 and y[0] > 14.9 and y[0] < 17.0, "it crosses at the bank's height (%s)" % [y])
	var low := _street(s["net"], Vector2(0, 0.1))
	_ok(absf(low - 10.0) < 0.3, "the road below keeps its ground (%.2f)" % low)
	_ok(y.size() == 1 and y[0] - float(s["decks"][0]["depth"]) - low >= 4.25, "a lorry goes under")
	_ok(int(s["net"].stats["decks_short"]) == 0, "none too low")
	_ok(_meet(s) < 0.12, "it meets the streets at its ends (%.3f)" % _meet(s))


func _test_dam() -> void:
	# The map's ground has the bridge baked in: the road below would climb over it.
	var fn := func(_x: float, z: float) -> float:
		return 10.0 + 6.0 * (1.0 - smoothstep(9.0, 22.0, absf(z)))
	var s := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 20.0, "primary") + [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"})], fn)
	_ok(int(s["net"].stats.get("dams_cut", 0)) == 1, "the baked-in bridge is found")
	var low := _street(s["net"], Vector2(0, 0.1))
	_ok(low < 10.8, "the road below runs through it (%.2f)" % low)
	var y := (s["set"] as DeckSet).tops(0, 0)
	_ok(y.size() == 1 and y[0] - low > 5.0, "the deck stays up (%s)" % [y])
	_ok(int(s["net"].stats["decks_short"]) == 0, "none too low")


func _test_level_ground() -> void:
	var s := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 25.0, "secondary") + [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"})], _flat)
	var y := (s["set"] as DeckSet).tops(0, 0)
	_ok(y.size() == 1 and y[0] >= 10.0 + 4.3 + float(s["decks"][0]["depth"]) - 0.1, "the deck is lifted clear (%s)" % [y])
	_ok(y.size() == 1 and y[0] < 17.5, "and no higher than it needs")
	_ok(absf(_street(s["net"], Vector2(-299, 0)) - 10.0) < 0.1 and absf(_street(s["net"], Vector2(299, 0)) - 10.0) < 0.1, "the approaches come back to the ground")
	_ok(_street(s["net"], Vector2(-40, 0)) > 12.0, "they climb to it")
	_ok(absf(_street(s["net"], Vector2(0, 40)) - 10.0) < 0.05, "the road below does not move")
	_ok(float(s["net"].stats["approach_grade"]) < 0.1, "no steeper than 10 %% (%.3f)" % s["net"].stats["approach_grade"])
	_ok(_meet(s) < 0.12, "it meets the streets at its ends (%.3f)" % _meet(s))
	_ok(int(s["net"].stats["decks_short"]) == 0, "none too low")


func _test_three_levels() -> void:
	var d2 := Vector2(1, 1).normalized()
	var s := _solve([_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"})]
		+ _over(Vector2.ZERO, Vector2.RIGHT, 25.0, "secondary", 1) + _over(Vector2.ZERO, d2, 40.0, "secondary", 2), _flat)
	var ds: DeckSet = s["set"]
	var y := ds.tops(0, 0)
	_ok(y.size() == 2, "two decks over one spot (%s)" % [y])
	if y.size() != 2:
		_n += 5
		return
	_ok(y[0] < y[1], "lowest first")
	_ok(y[1] - y[0] >= 4.3 + 0.8 - 0.1, "the upper clears the lower (%.2f)" % (y[1] - y[0]))
	_ok(ds.surface_near(10.0, 0, 0, 10.0) == 10.0, "on the road: the ground")
	_ok(ds.surface_near(10.0, 0, 0, y[0]) == y[0], "on the first deck: that one")
	_ok(ds.surface_near(10.0, 0, 0, y[1]) == y[1], "on the second: that one")


func _test_twins() -> void:
	var s := _solve([_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"})]
		+ _over(Vector2(0, -7.5), Vector2.RIGHT, 25.0, "motorway", 1, 300.0, {"oneway": "yes", "lanes": "2"})
		+ _over(Vector2(0, 7.5), Vector2.LEFT, 25.0, "motorway", 1, 300.0, {"oneway": "yes", "lanes": "2"}), _flat)
	var ds: DeckSet = s["set"]
	_ok(s["decks"].size() == 2, "two decks side by side")
	_ok(ds.over(0, -7.5).size() == 1 and ds.over(0, 7.5).size() == 1, "each spot has its own")
	_ok(ds.over(0, 0).is_empty(), "nothing between them")
	_ok(absf(ds.tops(0, -7.5)[0] - ds.tops(0, 7.5)[0]) < 0.6, "at about one height")


func _test_stream_and_rail() -> void:
	var fn := func(x: float, _z: float) -> float:
		return 10.0 - 4.0 * (1.0 - smoothstep(6.0, 14.0, absf(x)))
	var cut := [{"kind": "water", "pts": PackedVector2Array([Vector2(0, -100), Vector2(0, 100)])}]
	var s := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 20.0, "residential"), fn, cut)
	var y := (s["set"] as DeckSet).tops(0, 0)
	_ok(y.size() == 1 and y[0] > 9.6 and y[0] < 10.8, "a bridge over a stream stays level with its street (%s)" % [y])
	_ok(absf(_street(s["net"], Vector2(-60, 0)) - 10.0) < 0.3, "which does not climb for it")
	var rail := [{"kind": "rail", "pts": PackedVector2Array([Vector2(0, -100), Vector2(0, 100)])}]
	var r := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 20.0, "residential"), _flat, rail)
	var yr := (r["set"] as DeckSet).tops(0, 0)
	_ok(yr.size() == 1 and yr[0] >= 10.0 + 7.0 + 0.7, "a railway below asks for 7 m (%s)" % [yr])


func _test_short_approach() -> void:
	var s := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 15.0, "residential", 1, 45.0)
		+ [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"}),
		_line(Vector2(-45, -100), Vector2(-45, 100), {"highway": "residential"}), _line(Vector2(45, -100), Vector2(45, 100), {"highway": "residential"})], _flat)
	_ok(s["decks"].size() == 1, "a bridge with no room to climb still stands")
	_ok(int(s["net"].stats["decks_short"]) == 0 or float(s["net"].stats["deck_short_m"]) > 0.15, "what it could not reach is counted")
	_ok(s["net"].stats.has("approach_grade") and float(s["net"].stats["approach_grade"]) > 0.05, "and how steep it got")


## A made-up deck: along +x at height y, climbing by g, layer l.
func _deck(z: float, y: float, g: float, l: int, half: float = 30.0, w: float = 5.0, dir: Vector2 = Vector2.RIGHT) -> Dictionary:
	var n := 13
	var pts := PackedVector2Array()
	var nn := PackedVector2Array()
	var ys := PackedFloat32Array()
	var ts := PackedFloat32Array()
	var side := Vector2(-dir.y, dir.x)
	for i in n:
		var u := lerpf(-half, half, float(i) / float(n - 1))
		pts.append(side * z + dir * u)
		nn.append(side)
		ys.append(y + g * (u + half))
		ts.append(0.0)
	return {"pts": pts, "n": nn, "y": ys, "t": ts, "w": w, "depth": 1.0, "cls": "secondary", "layer": l, "L": half * 2.0, "ds": half * 2.0 / float(n - 1)}


func _test_queries() -> void:
	var s := DeckSet.make([_deck(0, 16.0, 0.05, 1), _deck(0, 24.0, 0.0, 2, 30.0, 5.0, Vector2(0, 1))])
	_ok(absf(s.tops(-10, 2)[0] - 17.0) < 0.001, "height along a climbing deck")
	_ok(s.over(-10, 5.4).is_empty() and s.over(-31, 0).is_empty(), "nothing past its edge and its end")
	_ok(s.over(-10, 4.9).size() == 1, "still there at its edge")
	_ok(s.surface_near(10.0, -10, 0, 10.0) == 10.0, "from below: the ground")
	_ok(absf(s.surface_near(10.0, -10, 0, 16.2) - 17.0) < 0.001, "a step up is allowed")
	_ok(s.surface_near(10.0, -10, 0, 15.5) == 10.0, "more is not")
	_ok(absf(s.surface_near(10.0, -10, 0, 60.0) - 17.0) < 0.001, "falling from above: the deck")
	_ok(s.surface_near(18.0, -10, 0, 60.0) == 18.0, "a deck under the ground is not a surface")
	_ok(s.deck_at(-10, 0, 10.0).is_empty(), "not on it from the road below")
	var d := s.deck_at(-10, 0, 17.05)
	_ok(not d.is_empty() and d["layer"] == 1 and absf(float(d["along"]) - 20.0) < 0.01, "on it: which one and how far along")
	_ok(not d.is_empty() and (d["normal"] as Vector3).y > 0.99 and (d["normal"] as Vector3).x < 0.0, "its slope")
	_ok(s.deck_at(-10, 0, 20.0).is_empty(), "three metres over it is not on it")
	_ok(absf(s.road_y(0, 0, Vector2.RIGHT, 1) - 17.5) < 0.01, "a street east takes its own deck")
	_ok(absf(s.road_y(0, 0, Vector2(0, -1), 2) - 24.0) < 0.01, "one north takes the other")
	_ok(is_nan(s.road_y(100, 0, Vector2.RIGHT, 1)), "off every deck: no answer")


func _test_no_bridges() -> void:
	var s := DeckSet.make([])
	var far := DeckSet.make([_deck(0, 16.0, 0.0, 1)])
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var bad := 0
	for i in 5000:
		var x := rng.randf_range(-900, 900)
		var z := rng.randf_range(100, 900)
		var g := rng.randf_range(-50, 50)
		if s.surface_near(g, x, z, g) != g or far.surface_near(g, x, z, g + 500.0) != g or not s.tops(x, z).is_empty():
			bad += 1
	_ok(bad == 0, "with no bridge the surface is the ground, to the bit")
	var t0 := Time.get_ticks_usec()
	for i in 100000:
		far.surface_near(1.0, 500.0, 500.0, 1.0)
	var us := float(Time.get_ticks_usec() - t0) / 100000.0
	print("  surface_near with no deck near: %.2f us" % us)
	_ok(us < 2.0, "and costs under 2 us (%.2f)" % us)


func _test_slab() -> void:
	var va := DeckSet.slab(_deck(0, 16.0, 0.05, 1))
	var v: PackedVector3Array = va[0]
	var nn: PackedVector3Array = va[1]
	_ok(v.size() == (12 * 4 + 2) * 6 and nn.size() == v.size(), "a closed box a segment")
	var bad := 0
	var out := 0
	var up := false
	for i in range(0, v.size(), 3):
		var c := (v[i + 1] - v[i]).cross(v[i + 2] - v[i])
		if c.dot(nn[i]) >= 0.0:
			bad += 1
		var m := (v[i] + v[i + 1] + v[i + 2]) / 3.0
		var mid := Vector3(m.x, 16.0 + 0.05 * (m.x + 30.0) - 0.5, 0.0)
		if absf(m.x) < 29.9 and nn[i].dot(m - mid) <= 0.0:
			out += 1
		up = up or (nn[i].y > 0.9 and absf(m.y - (mid.y + 0.5)) < 0.05)
	_ok(bad == 0, "every face is wound to be seen from outside (%d not)" % bad)
	_ok(out == 0, "every normal points out (%d do not)" % out)
	_ok(up, "its top is at the deck's height")


func _test_ground_kept_below() -> void:
	# A hill where the deck is: the graded ground must stay under it.
	var fn := func(x: float, z: float) -> float:
		return 15.8 if absf(x) < 45.0 else 10.0 + 0.0 * z
	var gr := StreetGround.make(WaterGroundSampler.from_fn(fn), TerrainEditTiles.new(), TerrainEditTiles.new())
	var net := StreetNet.build([_line(Vector2(0, 200), Vector2(300, 200), {"highway": "residential"})], Vector2.ZERO, 600.0)
	StreetProfile.run(net, gr)
	var g := StreetGrader.make(gr, StreetRibbon.build(net), 6.0, Vector2.ZERO)
	var k0 := g.keys.size()
	g.set_decks([_deck(0, 16.0, 0.0, 1)], Vector2.ZERO)
	_ok(g.keys.size() > k0, "the ground under a deck is graded too")
	var worst := -INF
	for k: Vector2i in g.keys:
		var d: PackedFloat32Array = g.tile(k)["delta"]
		var e := StreetGrader.N + 1
		for i in d.size():
			var x := float(k.x * StreetGrader.N + i % e) * StreetGrader.CELL
			var z := float(k.y * StreetGrader.N + i / e) * StreetGrader.CELL
			if absf(z) < 4.0 and absf(x) < 14.0:
				worst = maxf(worst, fn.call(x, z) + d[i])
	_ok(worst < 14.7 and worst > 0.0, "and stays under it (highest %.2f under a deck at 16)" % worst)


func _test_people() -> void:
	var s := DeckSet.make([_deck(0, 10.2, 0.1, 1)])
	_ok(s.walk_tops(-29, 0, 10.0).is_empty(), "where it lies on the ground it is the ground")
	_ok(s.walk_tops(20, 0, 10.0).size() == 1, "above that it is a place of its own")
	var e := s.nav_entries(_flat, 4, 1)
	_ok(e.size() > 1 and int(e[0]["flags"]) == 4, "the walking map is told where to look")
	var shut := 0
	for i in range(1, e.size()):
		var m := Vector2.ZERO
		for p: Vector2 in e[i]["poly"]:
			m += p * 0.25
		var y := 10.2 + 0.1 * (m.x + 30.0)
		if y - 1.0 < 11.9:
			shut += 1
	_ok(shut == e.size() - 1, "the ground is shut only where nobody could stand up (%d)" % shut)
	# The map itself: a person walks over by the deck and another passes below.
	var ds := DeckSet.make([_deck(0, 10.0, 0.0, 1, 30.0)])
	var ys: PackedFloat32Array = ds.decks[0]["y"]
	for i in ys.size():
		ys[i] = 10.0 + 5.0 * sin(PI * float(i) / float(ys.size() - 1))
	ds.decks[0]["y"] = ys
	var grid := NpcNavGrid.new()
	_ok(grid.configure_for_points(PackedVector2Array([Vector2(-40, 0), Vector2(40, 0), Vector2(0, -40), Vector2(0, 40)])), "a walking map round the bridge")
	var things := ds.nav_entries(_flat, NpcNavGrid.F_STRUCTURE, NpcNavGrid.F_BLOCKED)
	things.append({"poly": PackedVector2Array([Vector2(-4, -90), Vector2(4, -90), Vector2(4, 90), Vector2(-4, 90)]), "flags": NpcNavGrid.F_BLOCKED})   # a river
	grid.begin_bake(_flat, things, "t",
		func(x: float, z: float) -> PackedFloat32Array: return ds.walk_tops(x, z, 10.0))
	var guard := 0
	while not grid.is_ready() and guard < 5000:
		grid.bake_step(4000)
		guard += 1
	_ok(grid.is_ready(), "it is made")
	var q := NpcNavQuery.new()
	q.setup(grid)
	q.strict_lines = true
	var over := q.find_path(Vector2(-36, 0), Vector2(36, 0))
	var h := 0.0
	var top := 0.0
	var prev := Vector2(-36, 0)
	for p: Vector2 in over:
		for j in 40:
			h = grid.surface_elev(prev.lerp(p, float(j + 1) / 40.0), h)
			top = maxf(top, h)
		prev = p
	_ok(top > 4.0 and h < 0.5, "along the street a person crosses the river on the bridge (%.1f m up, %d corners)" % [top, over.size()])
	h = 0.0
	top = 0.0
	for j in 161:
		h = grid.surface_elev(Vector2(8, -40.0 + 0.5 * j), h)
		top = maxf(top, h)
	_ok(top == 0.0, "across it, below, they stay on the ground")


func _test_vehicles() -> void:
	var roads := _over(Vector2.ZERO, Vector2.RIGHT, 25.0, "secondary", 2)
	var g := RoadGraph.build(roads, {"half": 600.0})
	var a := g.nearest_node(Vector2(-300, 0), 5.0)
	var b := g.nearest_node(Vector2(300, 0), 5.0)
	var r := RoadRouter.route(g, a, b, {})
	var dl := RoadLanes.drive_line(RoadRouter.path_polyline(g, r), false)
	var route: Array = []
	for p: Vector2 in dl["pts"]:
		route.append([p.x, p.y])
	var br := RoadRoutes.bridges_on(g, r, route)
	_ok(br.size() == 1 and int(br[0][2]) == 2, "a route remembers its bridge and its level (%s)" % [br])
	_ok(br.size() == 1 and absf(float(br[0][0]) - 275.0) < 3.0 and absf(float(br[0][1]) - 325.0) < 3.0, "and where on the way it is")
	var leg := {"bridge": br}
	_ok(VehicleDrive.bridge_layer(leg, 300.0) == 2 and VehicleDrive.bridge_layer(leg, 100.0) == 0 and VehicleDrive.bridge_layer({}, 300.0) == 0, "asked by the metre")
	var off := RoadRoutes.with_dropoff({"route": [[0, 0], [100, 0]], "route_v": [5, 5]}, {"route": [[100, 0], [500, 0]], "route_v": [5, 5], "bridge": [[50.0, 80.0, 1]]}, Vector2(500, 0), 0.0, 0.1)
	_ok(off.get("bridge", []) == [[150.0, 180.0, 1]], "a second leg's bridge is moved along (%s)" % [off.get("bridge", [])])
	var plain := RoadGraph.build([_line(Vector2(-300, 0), Vector2(300, 0), {"highway": "secondary"})], {"half": 600.0})
	var r2 := RoadRouter.route(plain, plain.nearest_node(Vector2(-300, 0), 5.0), plain.nearest_node(Vector2(300, 0), 5.0), {})
	_ok(RoadRoutes.bridges_on(plain, r2, route).is_empty(), "a street with none has none")
