extends SceneTree

## Offline: the rounded outlines of mapped water (WaterOutline) and the beds
## and banks the carver shapes to drawn water areas (ChannelCarver beds).
##   Godot --headless --path . --script core/water/water_beds_selftest.gd

const EXPECTED_CHECKS := 41

var _fails := 0
var _checks := 0


func _check(what: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
		push_error("FAIL: %s  %s" % [what, detail])


func _initialize() -> void:
	_test_outline()
	_test_bed_profile()
	_test_lake_bed()
	_test_river_bed()
	_test_bridge()
	_test_incremental()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d" % [_checks, EXPECTED_CHECKS])
	print("WATER BEDS SELFTEST %s  (%d checks%s)" % ["PASS" if _fails == 0 else "FAIL", _checks,
		"" if _fails == 0 else ", %d failed" % _fails])
	quit(0 if _fails == 0 else 1)


static func _max_turn_deg(ring: PackedVector2Array) -> float:
	var worst := 0.0
	var n := ring.size()
	for i in n:
		var a := (ring[i] - ring[(i + n - 1) % n]).normalized()
		var b := (ring[(i + 1) % n] - ring[i]).normalized()
		worst = maxf(worst, rad_to_deg(acos(clampf(a.dot(b), -1.0, 1.0))))
	return worst


static func _octagon(r: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in 8:
		out.append(Vector2.from_angle(TAU * float(k) / 8.0) * r)
	return out


func _test_outline() -> void:
	var oct := _octagon(40.0)
	var sm := WaterOutline.smooth_ring(oct, "pond")
	_check("an octagon gets more points", sm.size() > oct.size() * 3)
	_check("no turn left over 12 degrees", _max_turn_deg(sm) < 12.0, "%.1f" % _max_turn_deg(sm))
	var far := 0.0
	var out_of := 0
	for p in sm:
		far = maxf(far, OsmWaterClean.distance_to_ring(oct, p))
		if not Geometry2D.is_point_in_polygon(p * 0.999, oct):
			out_of += 1
	_check("the curve stays inside the mapped outline", out_of == 0 and far < 0.01)
	var area0 := WaterAreaMesh.ring_area(oct)
	_check("and keeps nearly all of its area", WaterAreaMesh.ring_area(sm) > 0.93 * area0)
	# A rectangle (a reflecting pool) keeps its corners.
	var rect := PackedVector2Array([Vector2(0, 0), Vector2(60, 0), Vector2(60, 20), Vector2(0, 20)])
	_check("a rectangle is left alone", WaterOutline.smooth_ring(rect, "reflecting_pool") == rect
		and WaterOutline.smooth_ring(rect, "pond") == rect)
	# A long straight bank with one gentle bend: only the bend moves.
	var canal := PackedVector2Array([Vector2(0, 0), Vector2(300, 0), Vector2(600, 60),
		Vector2(600, 90), Vector2(300, 30), Vector2(0, 30)])
	var sc := WaterOutline.smooth_ring(canal, "river")
	var moved_far := false
	for p in sc:
		if OsmWaterClean.distance_to_ring(canal, p) > 0.01 and p.distance_to(Vector2(300, 0)) > WaterOutline.REACH_M + 0.5 \
				and p.distance_to(Vector2(300, 30)) > WaterOutline.REACH_M + 0.5:
			moved_far = true
	_check("a long edge stays straight away from its bend", not moved_far)
	var worst_bend := 0.0
	for p in sc:
		worst_bend = maxf(worst_bend, OsmWaterClean.distance_to_ring(canal, p))
	_check("the bend moves the bank by under a metre", worst_bend < 1.0, "%.2f" % worst_bend)
	# A vertex two areas share stays where it is.
	var a := PackedVector2Array([Vector2(0, 0), Vector2(50, 10), Vector2(100, 0), Vector2(100, 40), Vector2(50, 50), Vector2(0, 40)])
	var b := PackedVector2Array([Vector2(100, 0), Vector2(150, -10), Vector2(200, 0), Vector2(200, 40), Vector2(150, 30), Vector2(100, 40)])
	var shared := WaterOutline.shared_points([a, b])
	var sa := WaterOutline.smooth_ring(a, "river", shared)
	var has_a := false
	var has_b := false
	for p in sa:
		if p.distance_to(Vector2(100, 0)) < 1e-3:
			has_a = true
		if p.distance_to(Vector2(100, 40)) < 1e-3:
			has_b = true
	_check("shared vertices are kept", has_a and has_b)
	_check("a triangle is left alone", WaterOutline.smooth_ring(PackedVector2Array(
		[Vector2(0, 0), Vector2(10, 0), Vector2(5, 8)]), "pond").size() == 3)


func _test_bed_profile() -> void:
	_check("the shelf starts at the waterline", is_zero_approx(ChannelCarver.bed_depth(0.0)))
	_check("and stops at its depth", is_equal_approx(ChannelCarver.bed_depth(50.0), ChannelCarver.BED_DEPTH_M))
	_check("the bank starts at the waterline", is_zero_approx(ChannelCarver.bank_rise(0.0)))
	var step := ChannelCarver.bank_rise(ChannelCarver.BANK_LIP_M + 1e-4) - ChannelCarver.bank_rise(ChannelCarver.BANK_LIP_M - 1e-4)
	_check("the bank is continuous at the lip", absf(step) < 1e-3)
	# Ground above the water at the outline is cut to the water exactly.
	_check("ground over the waterline is cut to it",
		is_equal_approx(ChannelCarver.bed_delta(0.0, 10.0, 12.0), -2.0))
	_check("ground a little under it is raised to it",
		is_equal_approx(ChannelCarver.bed_delta(0.0, 10.0, 9.6), 0.4))
	_check("ground far under it is left", is_zero_approx(ChannelCarver.bed_delta(0.0, 10.0, 6.0)))
	_check("deep inside, ground under the water is left",
		is_zero_approx(ChannelCarver.bed_delta(INF, 10.0, 9.9)))
	_check("deep inside, ground over the water is cut under it",
		is_equal_approx(ChannelCarver.bed_delta(INF, 10.0, 11.0), -1.0 - ChannelCarver.BED_DEPTH_M))
	_check("far outside nothing changes",
		is_zero_approx(ChannelCarver.bed_delta(-(ChannelCarver.BANK_REACH_M + 1.0), 10.0, 30.0)))


## A sampler over `fn` with a 600 m carved patch.
static func _sampler(fn: Callable) -> WaterGroundSampler:
	var s := WaterGroundSampler.from_fn(fn)
	s.patch_half_m = 300.0 + ChannelCarver.PATCH_MARGIN_M
	return s


static func _delta_at(tiles: Dictionary, x: float, z: float) -> float:
	var t := TerrainEditTiles.new()
	for k in tiles.keys():
		t.set_tile_data(k, tiles[k])
	return t.sample_delta(x, z)


static func _layer(tiles: Dictionary) -> TerrainEditTiles:
	var t := TerrainEditTiles.new()
	for k in tiles.keys():
		t.set_tile_data(k, tiles[k])
	return t


func _test_lake_bed() -> void:
	# A slope: the lake's level sits half-way up it, so one bank is cut and the
	# other is under the water.
	var ground := func(x: float, _z: float) -> float: return 10.0 + x * 0.015
	var ring := WaterOutline.smooth_ring(_octagon(45.0), "pond")
	var level := 10.0
	var area := OsmWaterClean.area_record(ring, PackedFloat32Array([level]))
	var res := ChannelCarver.run({"features": [], "sampler": _sampler(ground), "carve_enabled": true,
		"prev_sigs": {}, "prev_footprints": {}, "force_all": true, "beds": [area]})
	var tiles: Dictionary = res["tiles"]
	_check("a bed carves tiles", not tiles.is_empty())
	var layer := _layer(tiles)
	var bid := ChannelCarver.bed_id(area)
	_check("the bed has a signature and a footprint", (res["sigs"] as Dictionary).has(bid)
		and not ((res["footprints"] as Dictionary)[bid] as Array).is_empty())
	# Nowhere inside does the ground stand over the water, and the waterline
	# lies on the outline all the way round: wet a little inside it, dry a
	# little outside it.
	var poke := 0
	var off_line := 0
	for k in 64:
		var dir := Vector2.from_angle(TAU * float(k) / 64.0)
		var rim := 0.0
		for step in 700:
			if not Geometry2D.is_point_in_polygon(dir * (float(step) * 0.1), ring):
				break
			rim = float(step) * 0.1
		var p_in := dir * (rim - 1.5)
		var p_out := dir * (rim + 1.5)
		if float(ground.call(p_in.x, p_in.y)) + layer.sample_delta(p_in.x, p_in.y) > level - 0.1:
			off_line += 1
		if float(ground.call(p_out.x, p_out.y)) + layer.sample_delta(p_out.x, p_out.y) < level + 0.1:
			off_line += 1
		for r in [5.0, 15.0, 30.0]:
			var q: Vector2 = dir * float(r)
			if float(ground.call(q.x, q.y)) + layer.sample_delta(q.x, q.y) > level - 0.02:
				poke += 1
	_check("no ground shows through the lake", poke == 0, "%d" % poke)
	_check("the waterline follows the outline all the way round", off_line == 0, "%d" % off_line)
	# The low bank (x < 0) is raised, the high bank (x > 0) is cut.
	_check("the low bank is raised to the water", layer.sample_delta(-41.5, 0.0) > 0.3)
	_check("the high bank is cut", layer.sample_delta(41.5, 0.0) < -0.3)
	_check("far from the lake nothing moves", is_zero_approx(layer.sample_delta(120.0, 0.0))
		and is_zero_approx(layer.sample_delta(0.0, 150.0)))
	# Beds off: nothing.
	var off := ChannelCarver.run({"features": [], "sampler": _sampler(ground), "carve_enabled": false,
		"prev_sigs": {}, "prev_footprints": {}, "force_all": true, "beds": [area]})
	_check("carving off makes no bed", (off["tiles"] as Dictionary).is_empty())


static func _inside_dist(ring: PackedVector2Array, p: Vector2) -> float:
	var best := INF
	for i in ring.size():
		var q := Geometry2D.get_closest_point_to_segment(p, ring[i], ring[(i + 1) % ring.size()])
		best = minf(best, p.distance_to(q))
	return best


func _test_river_bed() -> void:
	# A river sheet that falls along x, on bumpy ground.
	var ground := func(x: float, z: float) -> float:
		return 20.0 - x * 0.01 + 0.8 * sin(x * 0.2) * cos(z * 0.23)
	var ring := PackedVector2Array([Vector2(-150, -15), Vector2(150, -15), Vector2(150, 15), Vector2(-150, 15)])
	var cell := 3.0
	var nx := 110
	var nz := 20
	var ys := PackedFloat32Array()
	ys.resize(nx * nz)
	for j in nz:
		for i in nx:
			var p := Vector2(-165.0 + float(i) * cell, -30.0 + float(j) * cell)
			ys[j * nx + i] = (20.0 - p.x * 0.01) if Geometry2D.is_point_in_polygon(p, ring) else NAN
	var grid := {"ox": -165.0, "oz": -30.0, "cell": cell, "nx": nx, "nz": nz, "ys": ys, "sig": hash(ys)}
	var area := OsmWaterClean.area_record(ring, PackedFloat32Array(), grid)
	var res := ChannelCarver.run({"features": [], "sampler": _sampler(ground), "carve_enabled": true,
		"prev_sigs": {}, "prev_footprints": {}, "force_all": true, "beds": [area]})
	var layer := _layer(res["tiles"])
	var poke := 0
	var seen := 0
	for xi in range(-140, 141, 7):
		for zi in [-10, -4, 0, 5, 11]:
			var s := 20.0 - float(xi) * 0.01
			seen += 1
			if float(ground.call(float(xi), float(zi))) + layer.sample_delta(float(xi), float(zi)) > s - 0.02:
				poke += 1
	_check("no ground shows through the river", poke == 0 and seen > 100, "%d of %d" % [poke, seen])
	# On the bank the surface is the river's beside it: the bank top 6 m out is
	# never under the water there.
	var low := 0
	for xi in range(-140, 141, 10):
		var s2 := 20.0 - float(xi) * 0.01
		for z in [-17.0, 17.0]:
			if float(ground.call(float(xi), z)) + layer.sample_delta(float(xi), z) < s2 - 0.05:
				low += 1
	_check("the banks stand over the water", low == 0, "%d" % low)


func _test_bridge() -> void:
	var ground := func(_x: float, _z: float) -> float: return 12.0
	var ring := PackedVector2Array([Vector2(-100, -20), Vector2(100, -20), Vector2(100, 20), Vector2(-100, 20)])
	var area := OsmWaterClean.area_record(ring, PackedFloat32Array([10.0]))
	var road := {"points": PackedVector2Array([Vector2(0, -80), Vector2(0, 80)]), "half_width_m": 4.0, "tags": {}}
	var tunnel := {"points": PackedVector2Array([Vector2(50, -80), Vector2(50, 80)]), "half_width_m": 4.0,
		"tags": {"tunnel": "yes"}}
	var res := ChannelCarver.run({"features": [], "sampler": _sampler(ground), "carve_enabled": true,
		"prev_sigs": {}, "prev_footprints": {}, "force_all": true, "beds": [area], "roads": [road, tunnel]})
	var layer := _layer(res["tiles"])
	_check("the river is cut away from the bridge", layer.sample_delta(-50.0, 0.0) < -2.0)
	_check("the ground under a bridge is kept", is_zero_approx(layer.sample_delta(0.0, 0.0))
		and is_zero_approx(layer.sample_delta(3.0, -15.0)) and is_zero_approx(layer.sample_delta(0.0, 24.0)))
	_check("a tunnel is no bridge", layer.sample_delta(50.0, 0.0) < -2.0)
	# Where the height map has the river's level under the road, the road is
	# raised clear of the water.
	var low := func(_x: float, _z: float) -> float: return 9.7
	var res2 := ChannelCarver.run({"features": [], "sampler": _sampler(low), "carve_enabled": true,
		"prev_sigs": {}, "prev_footprints": {}, "force_all": true, "beds": [area], "roads": [road]})
	var layer2 := _layer(res2["tiles"])
	_check("a drowned bridge is raised over the water",
		9.7 + layer2.sample_delta(0.0, 0.0) > 10.0 + ChannelCarver.BRIDGE_DECK_M - 0.05
		and 9.7 + layer2.sample_delta(2.0, 10.0) > 10.9)
	_check("and the water beside it is left", absf(layer2.sample_delta(-40.0, 0.0)) < 0.01)
	# A stream's channel carved along the river does not cut the deck.
	var stream := {"id": "s1", "points": PackedVector2Array([Vector2(-90, 0), Vector2(90, 0)]),
		"modes": ["surface"], "section": {"bed_w": 30.0, "depth": 2.0, "bank_slope": 1.5, "max_cut": 6.0},
		"carve": true}
	var res3 := ChannelCarver.run({"features": [stream], "sampler": _sampler(low), "carve_enabled": true,
		"prev_sigs": {}, "prev_footprints": {}, "force_all": true, "beds": [area], "roads": [road]})
	var layer3 := _layer(res3["tiles"])
	_check("a channel along the river is carved", layer3.sample_delta(-40.0, 0.0) < -1.0)
	_check("but not through the bridge", 9.7 + layer3.sample_delta(0.0, 0.0) > 10.9)
	# The first carve of a load keeps the cached beds.
	var held := ChannelCarver.run({"features": [], "sampler": _sampler(ground), "carve_enabled": true,
		"prev_sigs": res["sigs"], "prev_footprints": res["footprints"], "force_all": false,
		"beds": [], "beds_hold": true})
	_check("held beds are neither cleared nor carved", (held["touched"] as Array).is_empty()
		and (held["sigs"] as Dictionary).has(ChannelCarver.bed_id(area)))


func _test_incremental() -> void:
	var ground := func(x: float, _z: float) -> float: return 10.0 + x * 0.02
	var a1 := OsmWaterClean.area_record(WaterOutline.smooth_ring(_octagon(30.0), "pond"), PackedFloat32Array([10.0]))
	var far_ring := PackedVector2Array()
	for p in _octagon(25.0):
		far_ring.append(p + Vector2(180.0, 150.0))
	var a2 := OsmWaterClean.area_record(far_ring, PackedFloat32Array([13.5]))
	var s := _sampler(ground)
	var first := ChannelCarver.run({"features": [], "sampler": s, "carve_enabled": true,
		"prev_sigs": {}, "prev_footprints": {}, "force_all": true, "beds": [a1, a2]})
	var again := ChannelCarver.run({"features": [], "sampler": s, "carve_enabled": true,
		"prev_sigs": first["sigs"], "prev_footprints": first["footprints"], "force_all": false,
		"beds": [a1, a2]})
	_check("an unchanged bed is not carved again", (again["touched"] as Array).is_empty())
	var a2b := OsmWaterClean.area_record(far_ring, PackedFloat32Array([13.8]))
	var moved := ChannelCarver.run({"features": [], "sampler": s, "carve_enabled": true,
		"prev_sigs": first["sigs"], "prev_footprints": first["footprints"], "force_all": false,
		"beds": [a1, a2b]})
	var touched: Array = moved["touched"]
	var fp1: Array = (first["footprints"] as Dictionary)[ChannelCarver.bed_id(a1)]
	var hit_first := false
	for k in touched:
		if k in fp1:
			hit_first = true
	_check("a new level re-carves that bed only", not touched.is_empty() and not hit_first)
	var gone := ChannelCarver.run({"features": [], "sampler": s, "carve_enabled": true,
		"prev_sigs": first["sigs"], "prev_footprints": first["footprints"], "force_all": false,
		"beds": [a1]})
	_check("a bed that went is cleared", not (gone["touched"] as Array).is_empty()
		and (gone["tiles"] as Dictionary).is_empty())
	# Deterministic.
	var twice := ChannelCarver.run({"features": [], "sampler": s, "carve_enabled": true,
		"prev_sigs": {}, "prev_footprints": {}, "force_all": true, "beds": [a1, a2]})
	_check("two runs carve the same tiles", hash(first["tiles"]) == hash(twice["tiles"]))
