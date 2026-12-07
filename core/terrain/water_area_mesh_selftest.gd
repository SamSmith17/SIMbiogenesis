extends SceneTree

## Headless tests for WaterAreaMesh (the grid surface of a water area) and the
## builder around it. Run: godot --headless --path . --script core/terrain/water_area_mesh_selftest.gd
## (--import first so the class_names register).

const EXPECTED_CHECKS := 93

var _failures := 0
var _checks := 0


func _initialize() -> void:
	_test_shapes()
	_test_bank_distance()
	_test_bad_outlines()
	_test_straight_river()
	_test_s_bend()
	_test_horseshoe()
	_test_noisy_ground()
	_test_pit()
	_test_canal()
	_test_outlets()
	_test_rim_and_normals()
	_test_determinism_and_memo()
	_test_cells_and_flat()
	_test_builder()
	_test_mouths()
	_test_speed()
	if EXPECTED_CHECKS > 0 and _checks != EXPECTED_CHECKS:
		_failures += 1
		print("  FAIL: ran %d checks, expected %d (a test function aborted?)" % [_checks, EXPECTED_CHECKS])
	if _failures == 0:
		print("WATER AREA MESH SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("WATER AREA MESH SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _rect(cx: float, cz: float, hw: float, hh: float, deg: float = 0.0) -> PackedVector2Array:
	var out := PackedVector2Array()
	var r := deg_to_rad(deg)
	for c in [Vector2(-hw, -hh), Vector2(hw, -hh), Vector2(hw, hh), Vector2(-hw, hh)]:
		out.append(Vector2(cx, cz) + (c as Vector2).rotated(r))
	return out


## A polyline buffered to a ribbon (left side forward, right side back).
func _ribbon(line: PackedVector2Array, half_w: float) -> PackedVector2Array:
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	for i in line.size():
		var a := line[maxi(i - 1, 0)]
		var b := line[mini(i + 1, line.size() - 1)]
		var t := (b - a).normalized()
		var nrm := Vector2(-t.y, t.x)
		left.append(line[i] + nrm * half_w)
		right.append(line[i] - nrm * half_w)
	right.reverse()
	left.append_array(right)
	return left


func _dist_to_outline(p: Vector2, poly: PackedVector2Array) -> float:
	var best := INF
	for i in poly.size():
		var cp := Geometry2D.get_closest_point_to_segment(p, poly[i], poly[(i + 1) % poly.size()])
		best = minf(best, p.distance_to(cp))
	return best


## Per-triangle checks of an index list over positions: winding (Godot front
## faces are clockwise from above: cross(b - a, c - a).y < 0), area, duplicates.
func _tri_stats(pos: PackedVector3Array, idx: PackedInt32Array) -> Dictionary:
	var area := 0.0
	var wrong := 0
	var degenerate := 0
	var seen := {}
	var dup := 0
	var used := {}
	for t in range(0, idx.size(), 3):
		var a := pos[idx[t]]
		var b := pos[idx[t + 1]]
		var c := pos[idx[t + 2]]
		var cy := (b - a).cross(c - a).y
		if cy >= 0.0:
			wrong += 1
		if absf(cy) < 1e-9:
			degenerate += 1
		area += absf(cy) * 0.5
		var tri := [idx[t], idx[t + 1], idx[t + 2]]
		tri.sort()
		var key := "%d_%d_%d" % [tri[0], tri[1], tri[2]]
		if seen.has(key):
			dup += 1
		seen[key] = true
		used[idx[t]] = true
		used[idx[t + 1]] = true
		used[idx[t + 2]] = true
	return {"area": area, "wrong": wrong, "degenerate": degenerate, "dup": dup, "used": used.size()}


func _angle_deg(a: Vector2, b: Vector2) -> float:
	return rad_to_deg(acos(clampf(a.normalized().dot(b.normalized()), -1.0, 1.0)))


func _node_xz(grid: Dictionary, n: int) -> Vector2:
	var nx := int(grid["nx"])
	var cell := float(grid["cell"])
	return Vector2(float(grid["ox"]) + float(n % nx) * cell, float(grid["oz"]) + float(n / nx) * cell)


# ---------------------------------------------------------------------------
# Lakes: the grid, the bank, the winding
# ---------------------------------------------------------------------------

func _test_shapes() -> void:
	var cases := {
		"square": _rect(10.3, 7.1, 50.0, 30.0),
		"rotated rectangle": _rect(-20.0, 15.0, 60.0, 25.0, 33.0),
	}
	for label in cases:
		var poly: PackedVector2Array = cases[label]
		var want := WaterAreaMesh.ring_area(poly)
		var shape := WaterAreaMesh.solve_lake(poly, 4.0)
		_check("%s: solved" % label, bool(shape.get("ok", false)))
		if not shape.has("pos0"):
			continue
		var pos: PackedVector3Array = shape["pos0"]
		var idx: PackedInt32Array = shape["idx"]
		var st := _tri_stats(pos, idx)
		_check("%s: area within 1 %%" % label, absf(float(st["area"]) - want) < want * 0.01,
			"got %.1f want %.1f" % [st["area"], want])
		_check("%s: every triangle wound clockwise from above" % label, int(st["wrong"]) == 0,
			"%d wrong" % st["wrong"])
		_check("%s: no degenerate or repeated triangles" % label,
			int(st["degenerate"]) == 0 and int(st["dup"]) == 0)
		_check("%s: every vertex is used" % label, int(st["used"]) == pos.size(),
			"%d used of %d" % [st["used"], pos.size()])
		# Edge vertices sit on the outline (but for the corners, which a grid rounds).
		var col: PackedColorArray = shape["color"]
		var worst := 0.0
		var checked := 0
		for v in pos.size():
			if col[v].a > 0.0:
				continue
			var p := Vector2(pos[v].x, pos[v].z)
			var near_corner := false
			for c in poly:
				if p.distance_to(c) < 6.0:
					near_corner = true
			if near_corner:
				continue
			checked += 1
			worst = maxf(worst, _dist_to_outline(p, poly))
		_check("%s: straight banks stay straight (%d edge vertices, worst %.1f mm)" % [label, checked, worst * 1000.0],
			checked > 20 and worst < 0.02)
	# The ear-clipped fallback is wound the same way.
	var flat := WaterAreaMesh.flat_shape(cases["square"])
	var fst := _tri_stats(flat["pos0"], flat["idx"])
	_check("the flat fallback has the same winding", int(fst["wrong"]) == 0 and absf(float(fst["area"]) - 6000.0) < 1.0)
	var rev: PackedVector2Array = (cases["square"] as PackedVector2Array).duplicate()
	rev.reverse()
	var flat2 := WaterAreaMesh.flat_shape(rev)
	_check("whichever way the ring runs", int(_tri_stats(flat2["pos0"], flat2["idx"])["wrong"]) == 0)
	# Several levels from one shape.
	var shape2 := WaterAreaMesh.solve_lake(cases["square"], 4.0)
	var arrays := WaterAreaMesh.still_arrays([{"shape": shape2, "level": 3.0}, {"shape": shape2, "level": -2.0}])
	var apos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var n1: int = int(shape2["verts"])
	_check("one shape serves any level", apos.size() == n1 * 2 and absf(apos[0].y - 3.0) < 1e-5 and absf(apos[n1].y + 2.0) < 1e-5)
	var aidx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var ok_range := true
	for i in aidx:
		if i < 0 or i >= apos.size():
			ok_range = false
	_check("a second body's indices are offset into its own vertices", ok_range and aidx[aidx.size() - 1] >= n1)


func _test_bank_distance() -> void:
	var poly := _rect(0.7, 0.3, 100.0, 20.0)
	var g := WaterAreaMesh.rasterise(poly, 4.0)
	_check("a strip rasterises", g != null and g.count > 100)
	if g == null:
		return
	var worst_near := 0.0
	var worst_far := 0.0
	var neg_ok := true
	var inside_n := 0
	for n in g.nx * g.nz:
		var p := Vector2(g.ox + float(n % g.nx) * g.cell, g.oz + float(n / g.nx) * g.cell)
		var inside := absf(p.x - 0.7) < 100.0 and absf(p.y - 0.3) < 20.0
		if (g.inside[n] == 1) != inside:
			neg_ok = false
		if not inside:
			continue
		inside_n += 1
		var truth := _dist_to_outline(p, poly)
		var err := absf(g.d[n] - truth)
		if truth < 8.0:
			worst_near = maxf(worst_near, err)
		else:
			worst_far = maxf(worst_far, err)
	_check("inside flags match the outline", neg_ok and inside_n == g.count)
	_check("distance to the bank is exact near it (worst %.3f m)" % worst_near, worst_near < 0.01)
	_check("and within a few percent in the middle (worst %.2f m)" % worst_far, worst_far < 1.0)


func _test_bad_outlines() -> void:
	# A bow-tie (self-intersecting) outline, a closed ring with its first point
	# repeated, and a sliver: none may crash; the sliver falls back.
	var bow := PackedVector2Array([Vector2(0, 0), Vector2(60, 60), Vector2(60, 0), Vector2(0, 60)])
	var s1 := WaterAreaMesh.solve_lake(bow, 4.0)
	_check("a bow-tie outline does not crash and gives a mesh or nothing",
		s1.is_empty() or int(s1["verts"]) > 3)
	var closed := _rect(0, 0, 40, 30)
	closed.append(closed[0])
	var s2 := WaterAreaMesh.solve_lake(closed, 4.0)
	_check("a closed ring (first point repeated) is fine", bool(s2.get("ok", false)))
	var thin := _rect(0, 0, 100, 1.2)
	_check("a body thinner than the grid falls back", WaterAreaMesh.solve_lake(thin, 4.0).is_empty())
	_check("rivers too", WaterAreaMesh.solve_river(thin, 4.0, [], func(_x: float, _z: float) -> float: return 0.0).is_empty())
	var line_poly := PackedVector2Array([Vector2(0, 0), Vector2(50, 0), Vector2(100, 0)])
	_check("collinear points give nothing", WaterAreaMesh.solve_lake(line_poly, 4.0).is_empty())
	var fr := WaterAreaMesh.flat_river(thin, func(_x: float, _z: float) -> float: return 2.0)
	_check("the flat river fallback draws the sliver", bool(fr.get("ok", false)) and int(fr["verts"]) == 4)


# ---------------------------------------------------------------------------
# Rivers
# ---------------------------------------------------------------------------

## A river down the +axis direction: ground falls `slope` m per m along it,
## banks rise `bank` m per m across.
func _slope_ground(axis: Vector2, slope: float, bank: float = 0.0) -> Callable:
	return func(x: float, z: float) -> float:
		var p := Vector2(x, z)
		return 10.0 - slope * p.dot(axis) + bank * absf(p.dot(Vector2(-axis.y, axis.x)))


func _test_straight_river() -> void:
	var deg := 17.0
	var axis := Vector2.RIGHT.rotated(deg_to_rad(deg))
	var poly := _rect(0.0, 0.0, 1000.0, 40.0, deg)
	var res := WaterAreaMesh.solve_river(poly, 4.0, [], _slope_ground(axis, 0.001, 0.02), {"debug": true})
	_check("a straight river solves", bool(res.get("ok", false)))
	if res.is_empty():
		return
	var nodes: Dictionary = res["nodes"]
	var grid: Dictionary = res["grid"]
	var inside: PackedByteArray = nodes["inside"]
	var level: PackedFloat32Array = nodes["level"]
	var dir: PackedVector2Array = nodes["dir"]
	var d: PackedFloat32Array = nodes["d"]
	var worst_angle := 0.0
	var centre := []  # [u, level]
	var by_u := {}
	for n in inside.size():
		if inside[n] == 0:
			continue
		var p := _node_xz(grid, n)
		var u := p.dot(axis)
		# The last 60 m at the ends (the end wall) is left out: nothing flows there.
		if absf(u) < 940.0:
			worst_angle = maxf(worst_angle, _angle_deg(dir[n], axis))
		if absf(u) < 900.0 and d[n] > 30.0:
			centre.append([u, level[n]])
		var bucket := roundi(u / 40.0)
		if absf(u) < 900.0:
			var arr: Array = by_u.get(bucket, [])
			arr.append([absf(u - float(bucket) * 40.0), level[n]])
			by_u[bucket] = arr
	_check("flow runs along the river everywhere, banks included (worst %.1f deg)" % worst_angle, worst_angle < 5.0)
	centre.sort_custom(func(a, b) -> bool: return a[0] < b[0])
	var rises := 0
	for i in centre.size() - 1:
		if float(centre[i + 1][1]) > float(centre[i][1]) + 0.002:
			rises += 1
	_check("the level falls downstream along the middle (%d nodes, %d rises)" % [centre.size(), rises],
		centre.size() > 100 and rises == 0)
	var spread := 0.0
	for k in by_u:
		var lo := INF
		var hi := -INF
		for e in by_u[k]:
			if float(e[0]) < 1.0:
				lo = minf(lo, float(e[1]))
				hi = maxf(hi, float(e[1]))
		if hi > lo:
			spread = maxf(spread, hi - lo)
	_check("level across a section within 1.5 cm (worst %.1f mm)" % (spread * 1000.0), spread < 0.015)
	var fall := float(centre[0][1]) - float(centre[centre.size() - 1][1])
	_check("it falls about as much as the ground (%.2f m of 1.6)" % fall, fall > 1.2 and fall < 2.0)
	# Which way: toward the lower end (+axis).
	var mean_dir := Vector2.ZERO
	for n in inside.size():
		if inside[n] == 1:
			mean_dir += dir[n]
	_check("the flow runs toward the lower end", mean_dir.normalized().dot(axis) > 0.99)
	# The mesh: winding, area, and the colours the shader reads.
	var arrays: Array = res["arrays"]
	var st := _tri_stats(arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_INDEX])
	_check("river mesh wound clockwise from above, no repeats",
		int(st["wrong"]) == 0 and int(st["dup"]) == 0 and int(st["degenerate"]) == 0)
	_check("river mesh covers the outline within 1 %", absf(float(st["area"]) - 2000.0 * 80.0) < 2000.0 * 80.0 * 0.01,
		"%.0f" % st["area"])
	var col: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var bad_col := 0
	var vpos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for vi in col.size():
		if absf(Vector2(vpos[vi].x, vpos[vi].z).dot(axis)) >= 940.0:
			continue
		var c := col[vi]
		var cd := Vector2(c.r * 2.0 - 1.0, c.g * 2.0 - 1.0)
		if _angle_deg(cd, axis) > 5.5:
			bad_col += 1
	_check("every vertex carries that direction in COLOR.rg", bad_col == 0, "%d off" % bad_col)


func _test_s_bend() -> void:
	var line := PackedVector2Array()
	for i in 61:
		var x := float(i) * 10.0
		line.append(Vector2(x, 40.0 * sin(x / 95.0)))
	var poly := _ribbon(line, 20.0)
	var ground := func(x: float, z: float) -> float:
		# Falls along the river's x (the bend is across it).
		return 10.0 - 0.002 * x + 0.01 * absf(z - 40.0 * sin(x / 95.0))
	var res := WaterAreaMesh.solve_river(poly, 4.0, [], ground, {"debug": true})
	_check("an S-bend solves", bool(res.get("ok", false)))
	if res.is_empty():
		return
	var nodes: Dictionary = res["nodes"]
	var grid: Dictionary = res["grid"]
	var inside: PackedByteArray = nodes["inside"]
	var dir: PackedVector2Array = nodes["dir"]
	var d: PackedFloat32Array = nodes["d"]
	var worst_mid := 0.0
	var worst_bank := 0.0
	var reversed := 0
	var checked := 0
	var nx := int(grid["nx"])
	for n in inside.size():
		if inside[n] == 0:
			continue
		var p := _node_xz(grid, n)
		if p.x < 70.0 or p.x > 530.0:
			continue
		# The river's own direction here: the tangent of the nearest centreline piece.
		var best := INF
		var tan := Vector2.RIGHT
		for i in line.size() - 1:
			var cp := Geometry2D.get_closest_point_to_segment(p, line[i], line[i + 1])
			var dd := p.distance_to(cp)
			if dd < best:
				best = dd
				tan = (line[i + 1] - line[i]).normalized()
		checked += 1
		var ang := _angle_deg(dir[n], tan)
		if ang > 90.0:
			reversed += 1
		if d[n] > 12.0:
			worst_mid = maxf(worst_mid, ang)
		else:
			# Along the bank: the flow has no part pointing into it.
			# d is signed (negative just outside), so a bank node has a whole stencil.
			var gx := d[n + 1] - d[n - 1]
			var gz := d[n + nx] - d[n - nx]
			var nin := Vector2(gx, gz)
			if nin.length() > 0.5:
				worst_bank = maxf(worst_bank, absf(dir[n].dot(nin.normalized())))
	_check("flow follows the bend (worst %.0f deg over %d nodes)" % [worst_mid, checked], worst_mid < 25.0)
	_check("and is never reversed", reversed == 0)
	_check("near the banks it runs parallel to them (worst into-bank part %.2f)" % worst_bank, worst_bank < 0.35)


func _test_horseshoe() -> void:
	# A C-shaped river (an island in the middle) open at the top, falling to the
	# south: both arms must flow down and round to the outlet at the bottom.
	var poly := PackedVector2Array()
	var steps := 48
	for i in steps + 1:
		var a := deg_to_rad(-70.0 + 320.0 * float(i) / float(steps))
		poly.append(Vector2(cos(a), sin(a)) * 110.0)
	for i in steps + 1:
		var a2 := deg_to_rad(250.0 - 320.0 * float(i) / float(steps))
		poly.append(Vector2(cos(a2), sin(a2)) * 60.0)
	var ground := func(_x: float, z: float) -> float:
		return 5.0 - 0.01 * z
	var outlet_line := PackedVector2Array([Vector2(-30.0, 80.0), Vector2(0.0, 85.0), Vector2(30.0, 80.0)])
	var res := WaterAreaMesh.solve_river(poly, 4.0, [outlet_line], ground, {"debug": true})
	_check("a horseshoe river solves", bool(res.get("ok", false)))
	if res.is_empty():
		return
	var nodes: Dictionary = res["nodes"]
	var grid: Dictionary = res["grid"]
	var inside: PackedByteArray = nodes["inside"]
	var dir: PackedVector2Array = nodes["dir"]
	var left := Vector2.ZERO
	var right := Vector2.ZERO
	var left_n := 0
	var right_n := 0
	for n in inside.size():
		if inside[n] == 0:
			continue
		var p := _node_xz(grid, n)
		# The arms above the middle (z < 0 is "up").
		if p.y > -20.0 or p.y < -85.0:
			continue
		if p.x < 0.0:
			left += dir[n]
			left_n += 1
		else:
			right += dir[n]
			right_n += 1
	_check("both arms flow down (%d + %d nodes)" % [left_n, right_n],
		left_n > 20 and right_n > 20 and left.normalized().y > 0.9 and right.normalized().y > 0.9,
		"left %s right %s" % [left.normalized(), right.normalized()])
	# The level never rises downstream: each arm is highest at its top.
	var level: PackedFloat32Array = nodes["level"]
	var top_l := -INF
	var bottom := INF
	for n in inside.size():
		if inside[n] == 0:
			continue
		var p2 := _node_xz(grid, n)
		if p2.y < -70.0:
			top_l = maxf(top_l, level[n])
		if p2.y > 70.0:
			bottom = minf(bottom, level[n])
	_check("the arms start above where they join (%.2f over %.2f)" % [top_l, bottom], top_l > bottom + 0.5)


func _noise(x: float, z: float, seed_v: float) -> float:
	# Smooth, deterministic, about +-1.
	return 0.6 * sin(x * 0.21 + seed_v) * cos(z * 0.17 - seed_v * 0.7) + 0.4 * sin((x + z) * 0.53 + seed_v * 2.0)


func _test_noisy_ground() -> void:
	var poly := _rect(0.0, 0.0, 600.0, 40.0)
	var slope := 0.003
	var ground := func(x: float, z: float) -> float:
		var white := fposmod(sin(x * 12.9898 + z * 78.233) * 43758.5453, 1.0) - 0.5
		return 10.0 - slope * x + 0.5 * _noise(x, z, 1.3) + 0.3 * white
	var res := WaterAreaMesh.solve_river(poly, 4.0, [], ground, {"debug": true})
	_check("a river on a noisy DEM (+-0.5 m) solves", bool(res.get("ok", false)))
	if res.is_empty():
		return
	var nodes: Dictionary = res["nodes"]
	var grid: Dictionary = res["grid"]
	var inside: PackedByteArray = nodes["inside"]
	var level: PackedFloat32Array = nodes["level"]
	var y: PackedFloat32Array = nodes["y"]
	var gnd: PackedFloat32Array = nodes["ground"]
	var d: PackedFloat32Array = nodes["d"]
	var row := []
	var under := 0
	var worst := 0.0
	for n in inside.size():
		if inside[n] == 0:
			continue
		var p := _node_xz(grid, n)
		if absf(p.y) < 2.0:
			row.append([p.x, level[n]])
		if d[n] > 2.0 * float(grid["cell"]):
			if gnd[n] > y[n] + 1e-4:
				under += 1
				worst = maxf(worst, gnd[n] - y[n])
	row.sort_custom(func(a, b) -> bool: return a[0] < b[0])
	var rises := 0
	for i in row.size() - 1:
		if float(row[i + 1][1]) > float(row[i][1]) + 0.02:
			rises += 1
	_check("the fitted level is monotone along the middle within 2 cm (%d nodes)" % row.size(),
		row.size() > 100 and rises == 0, "%d rises" % rises)
	_check("no ground stands over the water in the middle (%d nodes, worst %.2f m)" % [under, worst], under == 0)


func _test_pit() -> void:
	var poly := _rect(0.0, 0.0, 400.0, 40.0)
	var base := func(x: float, _z: float) -> float:
		return 10.0 - 0.004 * x
	var pit := func(x: float, z: float) -> float:
		var g := 10.0 - 0.004 * x
		if absf(x) < 7.0 and absf(z) < 7.0:
			g -= 8.0
		return g
	var a := WaterAreaMesh.solve_river(poly, 4.0, [], base, {"debug": true})
	var b := WaterAreaMesh.solve_river(poly, 4.0, [], pit, {"debug": true})
	if a.is_empty() or b.is_empty():
		_check("pit rivers solve", false)
		return
	var grid: Dictionary = a["grid"]
	var la: PackedFloat32Array = (a["nodes"] as Dictionary)["level"]
	var lb: PackedFloat32Array = (b["nodes"] as Dictionary)["level"]
	var inside: PackedByteArray = (a["nodes"] as Dictionary)["inside"]
	var far := 0.0
	var at_pit := 0.0
	for n in inside.size():
		if inside[n] == 0:
			continue
		var p := _node_xz(grid, n)
		var diff := absf(la[n] - lb[n])
		if p.length() > 45.0:
			far = maxf(far, diff)
		elif p.length() < 10.0:
			at_pit = maxf(at_pit, diff)
	_check("one deep pit does not move the level 45 m away (worst %.1f mm)" % (far * 1000.0), far < 0.05)
	_check("nor dig a pit in the water (%.1f mm at it)" % (at_pit * 1000.0), at_pit < 0.3)


func _test_canal() -> void:
	var poly := _rect(0.0, 0.0, 300.0, 25.0, 40.0)
	var ground := func(x: float, z: float) -> float:
		return 5.0 + 0.02 * _noise(x, z, 2.1)
	var res := WaterAreaMesh.solve_river(poly, 4.0, [], ground, {"debug": true})
	_check("a flat canal solves", bool(res.get("ok", false)))
	if res.is_empty():
		return
	var nodes: Dictionary = res["nodes"]
	var inside: PackedByteArray = nodes["inside"]
	var level: PackedFloat32Array = nodes["level"]
	var speed: PackedFloat32Array = nodes["speed"]
	var lo := INF
	var hi := -INF
	var fast := 0.0
	for n in inside.size():
		if inside[n] == 1:
			lo = minf(lo, level[n])
			hi = maxf(hi, level[n])
			fast = maxf(fast, speed[n])
	_check("the level is constant (spread %.1f cm)" % ((hi - lo) * 100.0), hi - lo < 0.06)
	_check("and the speed is the minimum (%.3f)" % fast, fast < WaterAreaMesh.SPEED_MIN + 0.1)


func _test_outlets() -> void:
	var poly := _rect(0.0, 0.0, 200.0, 30.0)
	var west_low := func(x: float, _z: float) -> float:
		return 5.0 + 0.004 * x
	var east_low := func(x: float, _z: float) -> float:
		return 5.0 - 0.004 * x
	var w := WaterAreaMesh.solve_river(poly, 4.0, [], west_low, {"debug": true})
	var e := WaterAreaMesh.solve_river(poly, 4.0, [], east_low, {"debug": true})
	var mean_w := _mean_dir(w)
	var mean_e := _mean_dir(e)
	_check("with no line the water leaves by the lower end (west)", mean_w.x < -0.95, str(mean_w))
	_check("(east)", mean_e.x > 0.95, str(mean_e))
	# A waterway line says where it leaves: west, whatever the ground says.
	var line := PackedVector2Array([Vector2(300.0, 0.0), Vector2(100.0, 0.0), Vector2(-100.0, 0.0), Vector2(-250.0, 0.0)])
	var by_line := WaterAreaMesh.solve_river(poly, 4.0, [line], east_low, {"debug": true})
	_check("a line through it sets the outlet (the last point inside)", _mean_dir(by_line).x < -0.95, str(_mean_dir(by_line)))
	var elsewhere := PackedVector2Array([Vector2(0.0, 500.0), Vector2(0.0, 600.0)])
	var ignored := WaterAreaMesh.solve_river(poly, 4.0, [elsewhere], east_low, {"debug": true})
	_check("a line that does not touch it is ignored", _mean_dir(ignored).x > 0.95)


func _mean_dir(res: Dictionary) -> Vector2:
	if res.is_empty():
		return Vector2.ZERO
	var nodes: Dictionary = res["nodes"]
	var inside: PackedByteArray = nodes["inside"]
	var dir: PackedVector2Array = nodes["dir"]
	var sum := Vector2.ZERO
	for n in inside.size():
		if inside[n] == 1:
			sum += dir[n]
	return sum.normalized()


func _test_rim_and_normals() -> void:
	# Banks lower than the water would float the edge: it comes down to them.
	var poly := _rect(0.0, 0.0, 200.0, 40.0)
	var ground := func(x: float, z: float) -> float:
		return 5.0 - 0.001 * x - 0.02 * absf(z)   # a ridge down the middle
	var res := WaterAreaMesh.solve_river(poly, 4.0, [], ground)
	var arrays: Array = res["arrays"]
	var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var col: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var worst := -INF
	var rim_n := 0
	for v in pos.size():
		if col[v].a > 0.0:
			continue
		rim_n += 1
		var gy: float = ground.call(pos[v].x, pos[v].z)
		worst = maxf(worst, pos[v].y - (gy + WaterAreaMesh.RIM_GROUND_M))
	_check("rim vertices never float over the bank (%d, worst +%.1f mm)" % [rim_n, worst * 1000.0], rim_n > 50 and worst < 0.002)
	# Flat water has UP normals; a steep reach tilts them.
	var nrm: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var min_up := 1.0
	for v in nrm.size():
		min_up = minf(min_up, nrm[v].y)
	_check("a gentle river has near-UP normals (min y %.3f)" % min_up, min_up > 0.97)
	var steep := WaterAreaMesh.solve_river(_rect(0.0, 0.0, 200.0, 20.0), 4.0, [],
		func(x: float, _z: float) -> float: return 50.0 - 0.15 * x)
	var snrm: PackedVector3Array = steep["arrays"][Mesh.ARRAY_NORMAL]
	var tilt := 1.0
	for v in snrm.size():
		tilt = minf(tilt, snrm[v].y)
	_check("a steep reach tilts them (%.3f)" % tilt, tilt < 0.99 and tilt > 0.9)


func _test_determinism_and_memo() -> void:
	var poly := _rect(5.0, 9.0, 150.0, 30.0, 12.0)
	var ground := func(x: float, z: float) -> float:
		return 8.0 - 0.002 * x + 0.3 * _noise(x, z, 0.4)
	var a := WaterAreaMesh.solve_river(poly, 4.0, [], ground)
	var b := WaterAreaMesh.solve_river(poly, 4.0, [], ground)
	_check("the same inputs give the same river", a["arrays"][Mesh.ARRAY_VERTEX] == b["arrays"][Mesh.ARRAY_VERTEX]
		and a["arrays"][Mesh.ARRAY_COLOR] == b["arrays"][Mesh.ARRAY_COLOR]
		and a["arrays"][Mesh.ARRAY_INDEX] == b["arrays"][Mesh.ARRAY_INDEX])
	WaterAreaMesh.memo_clear()
	var key := WaterAreaMesh.key_for("river", poly, 4.0)
	_check("the memo is empty to start", WaterAreaMesh.memo_get(key) == null)
	WaterAreaMesh.memo_put(key, a)
	var hit: Variant = WaterAreaMesh.memo_get(key)
	_check("and returns what was put in", hit is Dictionary and (hit as Dictionary)["arrays"] == a["arrays"])
	_check("a different cell is a different key", key != WaterAreaMesh.key_for("river", poly, 5.0))
	var fp1 := WaterAreaMesh.ground_fingerprint(poly, ground)
	var fp2 := WaterAreaMesh.ground_fingerprint(poly, func(x: float, z: float) -> float: return 8.0 - 0.002 * x + 0.3 * _noise(x, z, 0.4) + 0.5)
	_check("the ground fingerprint moves with the ground", fp1 != fp2 and fp1 == WaterAreaMesh.ground_fingerprint(poly, ground))
	# The memo is bounded.
	for i in 80:
		WaterAreaMesh.memo_put("k%d" % i, {"verts": 10})
	_check("the memo keeps to its entry cap", int(WaterAreaMesh.memo_stats()["entries"]) <= WaterAreaMesh.MEMO_MAX_ENTRIES)
	WaterAreaMesh.memo_clear()


func _test_cells_and_flat() -> void:
	var river := _rect(0.0, 0.0, 400.0, 40.0)
	var near := WaterAreaMesh.cell_for(river, true, Vector2.ZERO)
	var far := WaterAreaMesh.cell_for(river, true, Vector2(3000.0, 0.0))
	_check("a river near the site is on ~4 m cells (%.1f)" % near, near >= 4.0 and near <= 5.0)
	_check("one far away is coarser (%.1f)" % far, far > near * 1.5)
	var creek := _rect(0.0, 0.0, 100.0, 4.0)
	var cfar := WaterAreaMesh.cell_for(creek, true, Vector2(3000.0, 0.0))
	_check("an 8 m reach gets cells of a quarter of its width, even far away (%.1f)" % cfar, cfar <= 2.0 and cfar >= 1.5)
	_check("so it is a real grid", bool(WaterAreaMesh.solve_river(creek, cfar, [], _slope_ground(Vector2.RIGHT, 0.004)).get("ok", false)))
	# A height map that does not know the river: a 12 m hill across its middle.
	# The water goes over it, neither under the ground nor hanging over the plain.
	var hill := func(x: float, _z: float) -> float:
		return 10.0 - 0.002 * x + 12.0 * exp(-pow(x / 120.0, 2.0))
	var hr := WaterAreaMesh.solve_river(river, 4.0, [], hill, {"debug": true})
	var hn: Dictionary = hr["nodes"]
	var under := 0
	var hung := 0
	var all_n := 0
	for k in (hn["inside"] as PackedByteArray).size():
		if hn["inside"][k] == 1 and hn["d"][k] > 8.0:
			all_n += 1
			var ov: float = hn["y"][k] - hn["ground"][k]
			under += 1 if ov < 0.0 else 0
			hung += 1 if ov > 3.0 else 0
	_check("a river the height map does not know stays over the ground (%d of %d under)" % [under, all_n], under * 20 < all_n)
	_check("and does not hang over it (%d)" % hung, hung * 20 < all_n)
	# The far terrain as drawn: compare with the mesh's own triangles.
	var el := PackedFloat32Array([0.0, 8.0, 3.0, 9.0, 1.0, 12.0, 2.0, 7.0, 5.0])
	var tm := TerrainBuilder.build_mesh(el, 3, 200.0, 2.0).generate_triangle_mesh()
	var off := 0.0
	for q in [Vector2(-70, -80), Vector2(-20, -10), Vector2(33, -61), Vector2(80, 90), Vector2(12, 71)]:
		var hit: Dictionary = tm.intersect_ray(Vector3(q.x, 100.0, q.y), Vector3.DOWN)
		off = maxf(off, absf((hit["position"] as Vector3).y - WaterBuilder.mesh_height(el, 3, 200.0, 2.0, q.x, q.y)))
	_check("a far river is fitted to the triangles that are drawn (off by %.3f m)" % off, off < 0.01)
	# A sliver lies on the ground, not at one level.
	var sl := WaterAreaMesh.flat_river(_rect(0.0, 0.0, 100.0, 0.5), _slope_ground(Vector2.RIGHT, 0.02))
	var sly := true
	for v in (sl["arrays"] as Array)[Mesh.ARRAY_VERTEX]:
		sly = sly and absf(v.y - (10.0 - 0.02 * v.x + WaterAreaMesh.RIM_GROUND_M)) < 0.01
	_check("a sliver is laid on the ground", sly)
	var lake := _rect(0.0, 0.0, 500.0, 500.0)
	_check("a lake near the site gets more cells than one far away",
		WaterAreaMesh.cell_for(lake, false, Vector2.ZERO) < WaterAreaMesh.cell_for(lake, false, Vector2(5000.0, 0.0)))
	_check("a pond is on small cells", WaterAreaMesh.cell_for(_rect(0.0, 0.0, 12.0, 12.0), false) <= 3.5)


func _test_builder() -> void:
	WaterAreaMesh.memo_clear()
	var elev := PackedFloat32Array([5.0, 5.0, 5.0, 5.0])
	var lake := {"points": _rect(-300.0, -300.0, 80.0, 60.0), "kind": "lake", "tags": {"natural": "water"}}
	var river := {"points": _rect(0.0, 0.0, 400.0, 30.0), "kind": "riverbank", "tags": {"waterway": "riverbank"}}
	var line := PackedVector2Array([Vector2(-500.0, 0.0), Vector2(0.0, 0.0), Vector2(500.0, 0.0)])
	var fall := func(x: float, _z: float) -> float:
		return 5.0 - 0.003 * x
	# Synchronous: everything is there at once.
	var node := WaterBuilder.build_water_node([lake, river], elev, 2, 4000.0, 5.0,
		PackedFloat32Array(), 0, 0.0, 0.0, Vector2.ZERO, {"lines": [line], "height_fn": fall})
	_check("a lake and a river build", node != null)
	if node == null:
		return
	var rv := node.get_node_or_null("RiverSurface") as MeshInstance3D
	_check("the river is its own mesh", rv != null and rv.mesh != null and rv.mesh.get_surface_count() == 1)
	_check("both areas are recorded (the river with a grid)", WaterBuilder.last_drawn_areas.size() == 2)
	var grid_rec: Dictionary = {}
	for a_v in WaterBuilder.last_drawn_areas:
		if not (a_v as Dictionary)["grid"].is_empty():
			grid_rec = a_v
	_check("the river's record gives its surface height", not grid_rec.is_empty()
		and OsmWaterClean.surface_y(grid_rec, Vector2(-200.0, 0.0)) > OsmWaterClean.surface_y(grid_rec, Vector2(200.0, 0.0)) + 0.8)
	# The line says east to west... the first line point is the upstream end,
	# so the river leaves at +x: the surface is lowest there.
	var lv := node.get_node_or_null("WaterSurface") as MeshInstance3D
	_check("and the lake is a mesh with more than its corners", lv != null and (lv.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX].size() > 40)
	node.free()
	# Async: the lake is flat at first, the river waits for the worker.
	WaterAreaMesh.memo_clear()
	var anode := WaterBuilder.build_water_node([lake, river], elev, 2, 4000.0, 5.0,
		PackedFloat32Array(), 0, 0.0, 0.0, Vector2.ZERO, {"async": true, "lines": [line], "height_fn": fall, "layers": []})
	var job: Variant = anode.get_meta("area_job", null)
	_check("an async build hands back a job", job is WaterBuilder.AreaJob)
	_check("the lake is there at once, as the flat outline", anode.get_node_or_null("WaterSurface") != null
		and (anode.get_node("WaterSurface") as MeshInstance3D).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX].size() == 4)
	_check("the river is not yet", anode.get_node_or_null("RiverSurface") == null or (job as WaterBuilder.AreaJob).is_done())
	var areas := WaterBuilder.finish_job(anode, job as WaterBuilder.AreaJob)
	_check("after the job: the grid lake replaces the flat one",
		(anode.get_node("WaterSurface") as MeshInstance3D).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX].size() > 40)
	_check("and the river is drawn", anode.get_node_or_null("RiverSurface") != null and areas.size() == 2)
	_check("the job is spent", not anode.has_meta("area_job"))
	anode.free()
	# A second build of the same water finds everything in the memo: no job.
	var bnode := WaterBuilder.build_water_node([lake, river], elev, 2, 4000.0, 5.0,
		PackedFloat32Array(), 0, 0.0, 0.0, Vector2.ZERO, {"async": true, "lines": [line], "height_fn": fall, "layers": []})
	_check("the same water again needs no solving", not bnode.has_meta("area_job")
		and bnode.get_node_or_null("RiverSurface") != null and WaterBuilder.last_drawn_areas.size() == 2)
	bnode.free()
	# A level-driven pond keeps its own mesh and its tag.
	var pond := {"points": _rect(100.0, 100.0, 25.0, 25.0), "kind": "pond", "level_m": 4.0, "tag": "osm_water_1_1"}
	var pnode := WaterBuilder.build_water_node([pond], elev, 2, 4000.0, 5.0)
	var pmi := pnode.get_node_or_null("PondSurface") as MeshInstance3D
	_check("a pond with a level of its own is its own mesh", pmi != null and str(pmi.get_meta("pond_tag", "")) == "osm_water_1_1"
		and absf(float(pmi.get_meta("built_level_m", 0.0)) - 4.0) < 1e-5)
	pnode.free()
	WaterAreaMesh.memo_clear()


## A stream channel carved through an area: the surface comes down to it where
## it leaves the water, not where the next polygon of the same river begins.
func _test_mouths() -> void:
	WaterAreaMesh.memo_clear()
	var elev := PackedFloat32Array([5.0, 5.0, 5.0, 5.0])
	var a := {"points": _rect(0.0, 0.0, 50.0, 5.0), "kind": "stream", "tags": {"waterway": "stream"}}
	var b := {"points": _rect(100.0, 0.0, 50.0, 5.0), "kind": "riverbank", "tags": {"waterway": "riverbank"}}
	var line := PackedVector2Array([Vector2(-200.0, 0.0), Vector2(300.0, 0.0)])
	var base := func(_x: float, _z: float) -> float:
		return 5.0
	# A 4 m wide trench, 1 m deep, along the line.
	WaterBuilder.ground_delta_fn = func(_x: float, z: float) -> float:
		return -1.0 if absf(z) < 2.0 else 0.0
	var node := WaterBuilder.build_water_node([a, b], elev, 2, 4000.0, 5.0,
		PackedFloat32Array(), 0, 0.0, 0.0, Vector2.ZERO, {"lines": [line], "height_fn": base})
	WaterBuilder.ground_delta_fn = Callable()
	var at := func(x: float) -> float:
		for rec in WaterBuilder.last_drawn_areas:
			if Geometry2D.is_point_in_polygon(Vector2(x, 0.3), rec["points"]):
				return OsmWaterClean.surface_y(rec, Vector2(x, 0.3))
		return INF
	var up: float = at.call(-49.0)
	var mid: float = at.call(0.0)
	var joint: float = at.call(49.0)
	var down: float = at.call(149.0)
	_check("the surface comes down to the stream at both ends (%.2f, %.2f)" % [up, down],
		absf(up - 4.2) < 0.25 and absf(down - 4.2) < 0.25)
	_check("and stands at the river's level between (%.2f)" % mid, absf(mid - 5.12) < 0.05)
	_check("two polygons of one river meet without a notch (%.2f)" % joint, absf(joint - 5.12) < 0.05)
	if node != null:
		node.free()
	# A reach too narrow for the grid is left to the strip when there is one.
	var thin := {"points": _rect(0.0, 0.0, 100.0, 0.6), "kind": "stream", "tags": {"waterway": "stream"}}
	var n1 := WaterBuilder.build_water_node([thin], elev, 2, 4000.0, 5.0,
		PackedFloat32Array(), 0, 0.0, 0.0, Vector2.ZERO, {"lines": [line], "height_fn": base})
	_check("a sliver with a drawn stream in it is left to the stream",
		n1.get_node_or_null("RiverSurface") == null and WaterBuilder.last_drawn_areas.is_empty())
	n1.free()
	var n2 := WaterBuilder.build_water_node([thin], elev, 2, 4000.0, 5.0,
		PackedFloat32Array(), 0, 0.0, 0.0, Vector2.ZERO, {"lines": [line], "strip_lines": [], "height_fn": base})
	_check("and drawn when nothing else draws it", n2.get_node_or_null("RiverSurface") != null)
	n2.free()
	WaterAreaMesh.memo_clear()


func _test_speed() -> void:
	# Timing: a 20 km x 80 m river, on its real cell size.
	var poly := _rect(0.0, 0.0, 10000.0, 40.0, 25.0)
	var axis := Vector2.RIGHT.rotated(deg_to_rad(25.0))
	var ground := _slope_ground(axis, 0.0008, 0.02)
	var cell := WaterAreaMesh.fit_cell(poly, WaterAreaMesh.cell_for(poly, true, Vector2.ZERO))
	var t0 := Time.get_ticks_msec()
	var res := WaterAreaMesh.solve_river(poly, cell, [], ground)
	var ms := Time.get_ticks_msec() - t0
	print("  20 km x 80 m river: cell %.1f m, %d vertices, %d ms" % [cell, int(res.get("verts", 0)), ms])
	_check("a 20 km river solves (%d ms)" % ms, bool(res.get("ok", false)) and ms < 60000)
	var small := _rect(0.0, 0.0, 150.0, 40.0, 10.0)
	var t1 := Time.get_ticks_msec()
	var s2 := WaterAreaMesh.solve_river(small, 4.0, [], ground)
	print("  300 m x 80 m river: %d vertices, %d ms" % [int(s2.get("verts", 0)), Time.get_ticks_msec() - t1])
	_check("a city reach solves", bool(s2.get("ok", false)))
