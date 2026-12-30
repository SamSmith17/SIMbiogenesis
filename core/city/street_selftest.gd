extends SceneTree

## Offline checks of the street pipeline (F-058 phase 3a): rules, network,
## junctions, heights, ribbons, the graded tiles, the tile compose, the broad
## ground's sink and the cache. Made-up roads on made-up ground only.
##   Godot --headless --path . --script core/city/street_selftest.gd

const EXPECTED_CHECKS := 93

var _n := 0
var _fail := 0


func _initialize() -> void:
	_test_rules()
	_test_junction_arms()
	_test_junction_angles()
	_test_merge_and_short()
	_test_dead_end_and_loop()
	_test_clip_and_reach()
	_test_grade_clamp()
	_test_ribbon_winding()
	_test_graded_tiles()
	_test_stream_left_alone()
	_test_bridges()
	_test_compose_matches()
	_test_sink()
	_test_determinism_and_cache()
	_test_scaling()
	_test_plants()
	if _n != EXPECTED_CHECKS:
		_ok(false, "check count %d, expected %d" % [_n, EXPECTED_CHECKS])
	print("street_selftest: %d checks, %d failed -> %s" % [_n, _fail, "PASS" if _fail == 0 else "FAIL"])
	quit(0 if _fail == 0 else 1)


func _ok(c: bool, what: String) -> void:
	_n += 1
	if not c:
		_fail += 1
		print("  FAIL ", what)


func _r(p: Array, tags: Dictionary) -> Dictionary:
	return {"points": PackedVector2Array(p), "tags": tags}


func _line(a: Vector2, b: Vector2, tags: Dictionary, step: float = 20.0) -> Dictionary:
	var n := maxi(1, ceili(a.distance_to(b) / step))
	var pts := PackedVector2Array()
	for k in n + 1:
		pts.append(a.lerp(b, float(k) / float(n)))
	return {"points": pts, "tags": tags}


func _flat(_x: float, _z: float) -> float:
	return 10.0


func _hills(x: float, z: float) -> float:
	return 12.0 * sin(x / 90.0) * cos(z / 70.0) + 1.5 * sin(x / 11.0 + z / 13.0)


func _solve(roads: Array, fn: Callable, reach: float = 600.0, channel: TerrainEditTiles = null) -> Dictionary:
	var gr := StreetGround.make(WaterGroundSampler.from_fn(fn), TerrainEditTiles.new(),
		channel if channel != null else TerrainEditTiles.new())
	var net := StreetNet.build(roads, Vector2.ZERO, reach)
	StreetProfile.run(net, gr)
	var rib := StreetRibbon.build(net)
	var grd := StreetGrader.make(gr, rib, 6.0, Vector2.ZERO)
	var tiles := {}
	for k: Vector2i in grd.keys:
		tiles[k] = grd.tile(k)
	return {"net": net, "rib": rib, "grd": grd, "gr": gr, "tiles": tiles}


func _layer(tiles: Dictionary, field: String) -> TerrainEditTiles:
	var t := TerrainEditTiles.new()
	for k: Vector2i in tiles:
		var a: PackedFloat32Array = tiles[k][field]
		if not a.is_empty():
			t.set_tile_data(k, a)
	return t


# --- rules ----------------------------------------------------------------------------------------------------------

func _test_rules() -> void:
	_ok(is_equal_approx(StreetRules.half_width({"width": "8"}, "residential"), 4.0), "a width tag gives half of it")
	_ok(StreetRules.half_width({"lanes": "4"}, "primary") > StreetRules.half_width({"lanes": "2"}, "primary"),
		"more lanes, wider")
	_ok(StreetRules.half_width({}, "motorway") > StreetRules.half_width({}, "service"), "motorway wider than service")
	_ok(StreetRules.grade_limit("motorway") < StreetRules.grade_limit("residential"), "motorways graded flatter")
	var e := StreetRules.edge({"sidewalk": "both"}, "residential", 0.0)
	_ok(e["kerb_l"] and e["kerb_r"], "sidewalk=both gives kerbs both sides")
	e = StreetRules.edge({"sidewalk": "left"}, "residential", 0.0)
	_ok(e["kerb_l"] and not e["kerb_r"], "sidewalk=left gives a left kerb only")
	e = StreetRules.edge({"surface": "gravel", "sidewalk": "both"}, "residential", 0.9)
	_ok(e["dirt"] and not e["kerb_l"] and not e["kerb_r"], "dirt has no kerb")
	e = StreetRules.edge({}, "residential", 0.5)
	_ok(e["kerb_l"] and e["kerb_r"], "a dense town street has kerbs (D10)")
	e = StreetRules.edge({}, "residential", 0.02)
	_ok(not e["kerb_l"] and not e["kerb_r"], "a sparse street has none")
	e = StreetRules.edge({}, "motorway", 0.9)
	_ok(not e["kerb_l"], "a motorway has none")
	e = StreetRules.edge({"sidewalk": "no"}, "residential", 0.9)
	_ok(not e["kerb_l"], "sidewalk=no wins over density")
	_ok(StreetRules.drawn({"highway": "residential", "access": "private"}), "a private driveway is drawn")
	_ok(not StreetRules.drawn({"highway": "footway"}), "a footway is not")
	_ok(not StreetRules.drawn({"highway": "primary", "tunnel": "yes"}), "a tunnel is not")
	var cg := StreetRules.cover_grid([{"points": PackedVector2Array([Vector2(10, 10), Vector2(60, 10), Vector2(60, 60),
		Vector2(10, 60)])}])
	_ok(is_equal_approx(StreetRules.cover_at(cg, Vector2(50, 50)), 0.25), "cover grid share")


# --- network --------------------------------------------------------------------------------------------------------

func _star(n: int, deg: Array, len: float = 120.0) -> Array:
	var roads: Array = []
	for i in n:
		var a := deg_to_rad(float(deg[i]))
		roads.append(_line(Vector2.ZERO, Vector2(cos(a), sin(a)) * len, {"highway": "residential"}))
	return roads


func _test_junction_arms() -> void:
	for n in [3, 4, 5]:
		var deg: Array = []
		for i in n:
			deg.append(360.0 / n * i)
		var s := _solve(_star(n, deg), Callable(self, "_flat"))
		var net: StreetNet = s["net"]
		var cl: Array = net.clusters.filter(func(c: Dictionary) -> bool: return (c["arms"] as Array).size() >= 3)
		_ok(cl.size() == 1 and (cl[0]["arms"] as Array).size() == n, "%d arms meet in one junction" % n)
		_ok(cl.size() == 1 and cl[0].has("poly") and not cl[0].get("fallback", false), "%d arms: shaped, no fallback" % n)
		_ok(int(net.stats.get("fallbacks", 0)) == 0, "%d arms: no fallbacks counted" % n)


func _test_junction_angles() -> void:
	for ang in [15.0, 30.0, 90.0, 175.0]:
		var s := _solve(_star(3, [0.0, ang, 200.0]), Callable(self, "_flat"))
		var net: StreetNet = s["net"]
		var shaped := 0
		for c: Dictionary in net.clusters:
			if c.has("poly"):
				shaped += 1
				_ok(StreetJunctions.is_simple(c["poly"]), "junction at %d deg is a simple polygon" % int(ang))
		_ok(shaped >= 1, "a junction at %d deg is shaped" % int(ang))


func _test_merge_and_short() -> void:
	# A link merging at 12 degrees rides its host, not a junction plate cut across both.
	var main := _line(Vector2(-300, 0), Vector2(300, 0), {"highway": "primary"})
	var link := _line(Vector2(0, 0), Vector2(200, 200.0 * tan(deg_to_rad(12.0))), {"highway": "primary_link"})
	var s := _solve([main, link], Callable(self, "_flat"))
	var net: StreetNet = s["net"]
	var rides := 0
	for c: Dictionary in net.chains:
		if int(c.get("ride_a", -1)) >= 0 or int(c.get("ride_b", -1)) >= 0:
			rides += 1
	_ok(rides >= 1 or int(net.stats.get("merges", 0)) >= 1, "a 12 deg merge rides its host")
	# A cluster of short links between close junctions becomes one junction.
	var roads: Array = [_r([Vector2(-200, 0), Vector2(-100, 0), Vector2(0, 0), Vector2(12, 0), Vector2(100, 0),
			Vector2(200, 0)], {"highway": "residential"}),
		_line(Vector2(0, -200), Vector2(0, 200), {"highway": "residential"}),
		_line(Vector2(12, -200), Vector2(12, 200), {"highway": "residential"})]
	s = _solve(roads, Callable(self, "_flat"))
	net = s["net"]
	var big := 0
	for c: Dictionary in net.clusters:
		if (c["arms"] as Array).size() >= 5:
			big += 1
	_ok(big >= 1, "two crossings 12 m apart merge into one junction")
	_ok(int(net.stats.get("lost", 0)) == 0, "no junction lost")
	# A road shorter than its cut-backs leaves no street of its own and no error.
	roads = [_line(Vector2(-150, 0), Vector2(150, 0), {"highway": "primary"}),
		_line(Vector2(0, 0), Vector2(0, 3), {"highway": "residential"}, 1.0)]
	s = _solve(roads, Callable(self, "_flat"))
	_ok((s["rib"] as StreetRibbon).quads.size() > 0, "a road shorter than its cut-backs leaves the rest drawn")


func _test_dead_end_and_loop() -> void:
	var s := _solve([_line(Vector2(-100, 0), Vector2(100, 0), {"highway": "residential"})], Callable(self, "_flat"))
	var rib: StreetRibbon = s["rib"]
	var reach := 0.0
	for q: Array in rib.quads:
		reach = maxf(reach, maxf(absf((q[0] as Vector2).x), absf((q[1] as Vector2).x)))
	_ok(reach > 95.0, "a dead end runs to its end (%.1f m)" % reach)
	var loop := PackedVector2Array()
	for k in 41:
		var a := TAU * float(k) / 40.0
		loop.append(Vector2(cos(a), sin(a)) * 80.0)
	s = _solve([{"points": loop, "tags": {"highway": "residential"}}], Callable(self, "_flat"))
	_ok((s["rib"] as StreetRibbon).quads.size() > 20, "a closed loop is drawn")


func _test_clip_and_reach() -> void:
	var s := _solve([_line(Vector2(-2000, 5), Vector2(2000, 5), {"highway": "primary"})], Callable(self, "_flat"), 400.0)
	var worst := 0.0
	for q: Array in (s["rib"] as StreetRibbon).quads:
		worst = maxf(worst, absf((q[0] as Vector2).x))
	_ok(worst <= 401.0 and worst > 350.0, "a long road is clipped at the reach (%.0f m)" % worst)
	var many: Array = []
	for i in 61:
		many.append(_line(Vector2(-3000, -3000 + i * 100.0), Vector2(3000, -3000 + i * 100.0), {"highway": "residential"}, 50.0))
	var r := StreetNet.reach_for(many, Vector2.ZERO, 3000.0, 900)
	_ok(r < 3000.0 and r >= 300.0, "a dense town gets a smaller reach (%.0f m)" % r)
	_ok(is_equal_approx(StreetNet.reach_for([many[0]], Vector2.ZERO, 3000.0, 900), 3000.0), "a small town keeps it all")


# --- heights --------------------------------------------------------------------------------------------------------

func _steep(x: float, _z: float) -> float:
	return x * 0.3


func _test_grade_clamp() -> void:
	var s := _solve([_line(Vector2(-30, 0), Vector2(30, 0), {"highway": "motorway"}, 5.0)], Callable(self, "_steep"))
	var net: StreetNet = s["net"]
	var c: Dictionary = net.chains[0]
	_ok(c.has("hs"), "a street on a steep slope is profiled")
	var hs: PackedFloat32Array = c["hs"]
	var ds := float(c["ds"])
	var worst := 0.0
	for i in range(1, hs.size()):
		worst = maxf(worst, absf(hs[i] - hs[i - 1]) / ds)
	_ok(worst <= 0.3 * 1.2, "where the land is steeper than the limit the grade follows it (%.3f)" % worst)
	s = _solve([_line(Vector2(-200, 0), Vector2(200, 0), {"highway": "motorway"}, 5.0)], Callable(self, "_hills"))
	c = (s["net"] as StreetNet).chains[0]
	hs = c["hs"]
	ds = float(c["ds"])
	worst = 0.0
	for i in range(1, hs.size()):
		worst = maxf(worst, absf(hs[i] - hs[i - 1]) / ds)
	_ok(worst <= StreetRules.grade_limit("motorway") * 1.16 + 1e-3, "a motorway over hills keeps its grade (%.3f)" % worst)
	var ts: PackedFloat32Array = c["ts"]
	var tilt := 0.0
	for t in ts:
		tilt = maxf(tilt, absf(t))
	_ok(tilt <= StreetRules.MAX_TILT + 1e-4, "tilt across is clamped")


# --- ribbons --------------------------------------------------------------------------------------------------------

func _grid_roads() -> Array:
	var roads: Array = []
	for i in 5:
		roads.append(_line(Vector2(-200, i * 80.0 - 160), Vector2(200, i * 80.0 - 160), {"highway": "residential"}))
		roads.append(_line(Vector2(i * 100.0 - 200, -160), Vector2(i * 100.0 - 200, 160), {"highway": "residential"}))
	return roads


func _test_ribbon_winding() -> void:
	var s := _solve(_grid_roads(), Callable(self, "_hills"))
	var rib: StreetRibbon = s["rib"]
	var bad := 0
	var up := 0
	var tris := 0
	for k: Vector2i in rib.blocks:
		var arr: Array = rib.blocks[k]
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		for i in range(0, v.size(), 3):
			tris += 1
			if (v[i + 1] - v[i]).cross(v[i + 2] - v[i]).dot(nn[i]) > 1e-9:
				bad += 1
			if nn[i].y > 0.5:
				up += 1
	_ok(tris > 500, "the grid is drawn (%d triangles)" % tris)
	_ok(bad == 0, "every triangle clockwise from its normal (%d wrong)" % bad)
	_ok(float(up) / float(maxi(tris, 1)) > 0.6, "most of the surface faces up")
	_ok(int((s["net"] as StreetNet).stats.get("fallbacks", 0)) == 0, "the grid's junctions need no fallback")
	_ok(rib.polys.size() >= 20, "the grid has its junction plates (%d)" % rib.polys.size())


# --- graded tiles ---------------------------------------------------------------------------------------------------

## The ribbon's centre-line points: [x, z, height].
func _centre_points(rib: StreetRibbon, count: int) -> Array:
	var out: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 58
	while out.size() < count and not rib.quads.is_empty():
		var q: Array = rib.quads[rng.randi() % rib.quads.size()]
		var t := rng.randf()
		var a: Vector2 = q[0]
		var b: Vector2 = q[1]
		var p := a.lerp(b, t)
		out.append([p.x, p.y, lerpf(float(q[4]), float(q[5]), t)])
	return out


func _test_graded_tiles() -> void:
	var s := _solve(_grid_roads(), Callable(self, "_hills"))
	var rib: StreetRibbon = s["rib"]
	var tiles: Dictionary = s["tiles"]
	var gr: StreetGround = s["gr"]
	var city := _layer(tiles, "delta")
	var drop := _layer(tiles, "drop")
	_ok(tiles.size() > 4, "the grid stands on graded tiles (%d)" % tiles.size())
	var worst := 0.0
	var pokes := 0
	var sunk_in_query := 0
	for pt: Array in _centre_points(rib, 3000):
		var x := float(pt[0])
		var z := float(pt[1])
		var g := gr.under(x, z) + city.sample_delta(x, z)
		worst = maxf(worst, absf(g - float(pt[2])))
		if g - drop.sample_delta(x, z) > float(pt[2]) + 0.005:
			pokes += 1
		if drop.sample_delta(x, z) < 0.0:
			sunk_in_query += 1
	_ok(worst < 0.12, "the graded ground meets the street's middle (worst %.3f m)" % worst)
	_ok(pokes == 0, "the drawn ground never pokes through the street (%d)" % pokes)
	_ok(sunk_in_query == 0, "drops are only ever downward")
	# Past the side slopes the land is left alone.
	var far := 0
	var x := 0.0
	while x < 80.0:
		if absf(city.sample_delta(-150.0 + x * 0.1, -120.0)) > 0.01:
			far += 1
		x += 1.0
	_ok(far == 0, "the land between streets 40 m off is left alone")
	var ghost := 0
	for k: Vector2i in tiles:
		var a: PackedFloat32Array = tiles[k]["delta"]
		if a.size() == 65 * 65:
			ghost += 1
	_ok(ghost == tiles.size(), "every street tile is a full tile")
	# The drop belongs to the drawn mesh only: the delta layer alone is what queries read.
	var key: Vector2i = tiles.keys()[0]
	var md := TerrainHeightField.make_tile_data(city, key, Callable(gr.sampler, "base_at"), 0.001, 0.5, tiles[key]["drop"])
	var md0 := TerrainHeightField.make_tile_data(city, key, Callable(gr.sampler, "base_at"), 0.001, 0.5)
	var hm: PackedFloat32Array = md["heightmap"]
	var hm0: PackedFloat32Array = md0["heightmap"]
	_ok(hm == hm0, "the collider never sees the drop (D5)")
	var v: PackedVector3Array = md["arrays"][Mesh.ARRAY_VERTEX]
	var v0: PackedVector3Array = md0["arrays"][Mesh.ARRAY_VERTEX]
	var lower := true
	for i in mini(v.size(), v0.size()):
		if v[i].y > v0[i].y + 1e-6:
			lower = false
	_ok(lower, "the drawn mesh only goes down")


func _test_stream_left_alone() -> void:
	# A carved stream across the street's side slopes keeps its bed.
	var ch := TerrainEditTiles.new()
	var arr := PackedFloat32Array()
	arr.resize(65 * 65)
	for j in 65:
		for i in 65:
			arr[j * 65 + i] = -1.5 if i >= 30 and i <= 33 else 0.0
	ch.set_tile_data(Vector2i(0, 0), arr)
	var s := _solve([_line(Vector2(-40, 20), Vector2(140, 20), {"highway": "residential"}, 5.0)], Callable(self, "_flat"), 600.0, ch)
	var city := _layer(s["tiles"], "delta")
	var x := 31.0 * TerrainEditTiles.CELL_M
	var bed := city.sample_delta(x, 20.0 + 9.0)   # on the side slope, 9 m from the middle
	_ok(absf(bed) < 0.05, "the side slope leaves the stream's bed alone (%.3f)" % bed)
	_ok(city.sample_delta(x, 20.0) > 1.0, "the street itself crosses the stream level")


func _ditch(x: float, _z: float) -> float:
	return 10.0 - (6.0 if absf(x) < 8.0 else 0.0)


func _low_ditch(x: float, _z: float) -> float:
	return 10.0 - (0.6 if absf(x) < 3.0 else 0.0)


func _test_bridges() -> void:
	var deep := _solve([_line(Vector2(-60, 0), Vector2(60, 0), {"highway": "residential", "bridge": "yes"}, 4.0)],
		Callable(self, "_ditch"))
	_ok((deep["rib"] as StreetRibbon).quads.is_empty(), "a bridge over a 6 m gully waits for phase 5b")
	_ok(int((deep["net"] as StreetNet).stats.get("bridges_left", 0)) == 1, "and is counted")
	var low := _solve([_line(Vector2(-60, 0), Vector2(60, 0), {"highway": "residential", "bridge": "yes"}, 4.0)],
		Callable(self, "_low_ditch"))
	_ok(not (low["rib"] as StreetRibbon).quads.is_empty(), "a bridge over a ditch is drawn as a street")


# --- the loader side ------------------------------------------------------------------------------------------------

func _rand_tile(seed: int, amp: float) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var a := PackedFloat32Array()
	a.resize(65 * 65)
	for i in a.size():
		a[i] = rng.randf_range(-amp, amp)
	return a


func _test_compose_matches() -> void:
	var layers: Array = []
	for i in 5:
		var t := TerrainEditTiles.new()
		if i != 3:
			t.set_tile_data(Vector2i(2, 1), _rand_tile(i + 1, 0.7))
		layers.append(t)
	# channel, edit, city, structure, terrace: TerrainLoader.composed_layers()'s order.
	var store := TerrainEditTiles.new()
	store.compose_from(layers, [Vector2i(2, 1)])
	var mine := CityStreets.compose(Vector2i(2, 1), (layers[2] as TerrainEditTiles).tile_data(Vector2i(2, 1)),
		[layers[0], layers[1]], [layers[3], layers[4]])
	_ok(mine == store.tile_data(Vector2i(2, 1)), "a worker's compose is the loader's, bit for bit")
	var none := CityStreets.compose(Vector2i(9, 9), PackedFloat32Array(), [layers[0], layers[1]], [layers[3], layers[4]])
	_ok(none.is_empty(), "nothing to compose gives no tile")


func _test_sink() -> void:
	var res := 65
	var ext := 960.0
	var grid := PackedFloat32Array()
	grid.resize(res * res)
	grid.fill(5.0)
	var tiles := TerrainEditTiles.new()
	var a := PackedFloat32Array()
	a.resize(65 * 65)
	a.fill(0.0015)
	tiles.set_tile_data(Vector2i(0, 0), a)
	tiles.set_tile_data(Vector2i(1, 0), a)
	var out := TerrainSink.sink_grid(grid, res, ext, tiles, 60.0)
	var cell := ext / float(res - 1)
	var c := int(roundf((96.0 + 480.0) / cell))
	var r := int(roundf((48.0 + 480.0) / cell))
	_ok(out[r * res + c] < -50.0, "the broad ground is sunk under the inside of the tiles")
	_ok(is_equal_approx(out[0], 5.0), "and left alone far from them")
	_ok(TerrainSink.sink_grid(grid, res, ext, TerrainEditTiles.new(), 60.0) == grid, "no tiles, no change")


func _test_determinism_and_cache() -> void:
	var a := _solve(_grid_roads(), Callable(self, "_hills"))
	var b := _solve(_grid_roads(), Callable(self, "_hills"))
	var same := (a["tiles"] as Dictionary).size() == (b["tiles"] as Dictionary).size()
	for k: Vector2i in a["tiles"]:
		if not (b["tiles"] as Dictionary).has(k) or a["tiles"][k]["delta"] != b["tiles"][k]["delta"] \
				or a["tiles"][k]["drop"] != b["tiles"][k]["drop"]:
			same = false
	_ok(same, "two runs give the same tiles, byte for byte")
	_ok((a["grd"] as StreetGrader).keys == (b["grd"] as StreetGrader).keys, "and the same order")
	var k0: Vector2i = (a["grd"] as StreetGrader).keys[0]
	var c0 := (Vector2(k0) + Vector2(0.5, 0.5)) * 96.0
	var nearest := true
	for k: Vector2i in (a["grd"] as StreetGrader).keys:
		if ((Vector2(k) + Vector2(0.5, 0.5)) * 96.0).length() < c0.length() - 0.01:
			nearest = false
	_ok(nearest, "tiles land nearest the site first")
	var path := "user://street_selftest_tmp/cache.bin"
	var d := {"hash": "abc", "reach": 600.0, "deltas": {Vector2i(1, 2): _rand_tile(4, 1.0)}}
	CityStreets.write_cache(path, d)
	var back := CityStreets.read_cache(path, "abc")
	_ok(not back.is_empty() and back["deltas"][Vector2i(1, 2)] == d["deltas"][Vector2i(1, 2)], "the cache reads back")
	_ok(CityStreets.read_cache(path, "other").is_empty(), "another hash is not read")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://street_selftest_tmp"))
	var s := WaterGroundSampler.new()
	s.detail = PackedFloat32Array([1.0, 2.0, 3.0, 4.0])
	var e1 := TerrainEditTiles.new()
	var e2 := TerrainEditTiles.new()
	e2.set_tile_data(Vector2i(0, 0), _rand_tile(2, 1.0))
	var roads := _grid_roads()
	_ok(CityStreets.inputs_hash(roads, Vector2.ZERO, s, e1, e1) == CityStreets.inputs_hash(roads, Vector2.ZERO, s, e1, e1),
		"the inputs hash is stable")
	_ok(CityStreets.inputs_hash(roads, Vector2.ZERO, s, e2, e1) != CityStreets.inputs_hash(roads, Vector2.ZERO, s, e1, e1),
		"an edit changes it")


func _test_scaling() -> void:
	var times: Array = []
	for n in [5000, 50000]:
		var pts := PackedVector2Array()
		for k in n:
			var t := float(k) / float(n - 1)
			pts.append(Vector2(-500.0 + 1000.0 * t, 60.0 * sin(t * 40.0)))
		var t0 := Time.get_ticks_usec()
		var net := StreetNet.build([{"points": pts, "tags": {"highway": "residential"}}], Vector2.ZERO, 600.0)
		StreetProfile.run(net, StreetGround.from_fn(Callable(self, "_flat")))
		StreetRibbon.build(net)
		times.append(float(Time.get_ticks_usec() - t0))
	_ok(float(times[1]) < float(times[0]) * 25.0, "ten times the points cost at most 25 times as long (%.1fx)"
		% (float(times[1]) / maxf(float(times[0]), 1.0)))


## CityPlants: plants go with the ground, and leave the roadway while a street is there.
func _test_plants() -> void:
	var e := TerrainEditTiles.TILE_CELLS + 1
	var flat := PackedFloat32Array()
	flat.resize(e * e)
	var slope := flat.duplicate()
	for j in e:
		for i in e:
			slope[j * e + i] = -0.02 * i
	var ch := {Vector2i(-1, 0): [[1, PackedFloat32Array(), slope]], Vector2i(0, 0): [[2, slope, flat], [3, flat, PackedFloat32Array()]]}
	var x := -96.0 + 30.0
	_ok(is_equal_approx(CityPlants.shift_at(ch, x, 40.0, 0, 9), -0.4), "a plant goes down with the cut")
	_ok(is_equal_approx(CityPlants.shift_at(ch, x + 0.75, 40.4, 0, 9), -0.41), "between the grid's points too")
	_ok(CityPlants.shift_at(ch, x, 40.0, 1, 9) == 0.0, "not twice")
	_ok(CityPlants.shift_at(ch, 500.0, 40.0, 0, 9) == 0.0, "elsewhere nothing moves")
	_ok(is_equal_approx(CityPlants.shift_at(ch, 30.0, 40.0, 0, 9), 0.4), "it comes back when the tile goes")
	_ok(absf(CityPlants.shift_at(ch, 95.999, 95.999, 0, 9) - 1.28) < 0.01, "the tile's far corner")
	# The same answer the ground itself gives.
	var tiles := TerrainEditTiles.new()
	tiles.set_tile_data(Vector2i(-1, 0), slope)
	_ok(absf(tiles.sample_delta(-41.3, 17.9) - CityPlants.shift_at(ch, -41.3, 17.9, 0, 9)) < 1e-5, "as the ground says")
	# A boulder's foot: level ground cut into a bank, then back.
	var cut := PackedFloat64Array([-1.0, -2.0, -0.2, -1.0, -1.0])
	var none := PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0])
	_ok(is_equal_approx(CityPlants.low_shift(PackedFloat64Array([4.0, 3.0, 4.8, 4.0, 4.0]), cut, none), -2.0), "a boulder sinks to the low side of a new bank")
	var back := PackedFloat64Array([1.0, 2.0, 0.2, 1.0, 1.0])
	_ok(is_equal_approx(CityPlants.low_shift(PackedFloat64Array([5.0, 5.0, 5.0, 5.0, 5.0]), back, none), 2.0), "and comes all the way back")
	_ok(is_zero_approx(CityPlants.low_shift(PackedFloat64Array([4.0, 3.0, 4.8, 4.0, 4.0]), cut, cut)), "a change it is not to follow yet moves nothing")
	# A log is laid as the game itself lays one, on any ground, and so comes back exactly.
	var rec := {"x": 3.0, "z": 1.0, "length": 5.0, "radius": 0.3, "yaw": 0.4}
	var hump := func(x: float, z: float) -> float: return 2.0 + 0.2 * x - 0.12 * (x - 3.0) * (x - 3.0) + 0.1 * z
	var level := func(_x: float, _z: float) -> float: return 1.0
	var log: Transform3D = VegDeadwood.log_transform(rec, hump)
	var over: Transform3D = VegDeadwood.log_transform(rec, level)
	var lay := func(t: Transform3D, g: Callable) -> Transform3D:
		var h := Vector2(t.basis.x.x, t.basis.x.z).normalized() * t.basis.x.length() * 0.5
		return CityPlants.lay_log(t, g.call(3.0 - h.x, 1.0 - h.y), g.call(3.0 + h.x, 1.0 + h.y), g.call(3.0, 1.0))
	_ok((lay.call(log, level) as Transform3D).is_equal_approx(over), "a log goes down onto a graded bank")
	_ok((lay.call(lay.call(log, level), hump) as Transform3D).is_equal_approx(log), "and exactly back over its hump")
	# [a, b, ra, rb, ha, hb, whole half width, .., paved half width]
	var q := [Vector2(0.0, 10.0), Vector2(80.0, 10.0), 0, 0, 0.0, 0.0, 5.0, false, false, 0.0, 0.0, 0, 0.0, 0, 0, 3.0]
	var plate := PackedVector2Array([Vector2(80.0, 0.0), Vector2(95.0, 0.0), Vector2(95.0, 20.0), Vector2(80.0, 20.0)])
	var g := StreetGrader.make_from(null, [q], [[plate, null]], 20.0, Vector2.ZERO)
	var mask := CityPlants.RoadMask.make(g.quads, g.polys).index(g.tq, g.tp)
	_ok(mask.covers(Vector2(40.0, 12.9)) and mask.covers(Vector2(40.0, 7.1)), "a tree in the roadway is found")
	_ok(not mask.covers(Vector2(40.0, 13.5)) and not mask.covers(Vector2(40.0, 5.5)), "one on the sidewalk is left alone")
	_ok(mask.covers(Vector2(88.0, 10.0)) and not mask.covers(Vector2(94.5, 19.5)), "a junction's middle, not its corners")
	_ok(not mask.covers(Vector2(-3.0, 10.0)) and not mask.covers(Vector2(4000.0, 10.0)), "nothing past the street")
	var t := CityPlants.shrunk(log)
	_ok(t.origin == log.origin and t.basis.x.length() < 0.01 and t.basis.determinant() != 0.0, "a hidden plant keeps its place and a size over 0")
