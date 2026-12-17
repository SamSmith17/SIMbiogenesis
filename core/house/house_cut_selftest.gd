extends SceneTree

## HouseCut (offline): the cutaway rule, its shader mirror, and the per-wall data
## the interior builder writes for it.
##   Godot --headless --path . --script core/house/house_cut_selftest.gd

const EXPECTED_CHECKS := 55

var _n := 0
var _fails := 0


func _check(label: String, cond: bool, detail: String = "") -> void:
	_n += 1
	if not cond:
		_fails += 1
		print("FAIL: %s  %s" % [label, detail])
	else:
		print("  ok  %s" % label)


func _rect(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


## Four rooms: a cross of partitions in a 10 x 8 m house, doors and windows.
func _four_rooms(storeys: int = 1) -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(-4.9, 0), Vector2(4.9, 0), {"t": 0.12})
	for wid: String in plan["walls"].keys():
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		if a.distance_to(b) > 3.0:
			HousePlan.add_opening(plan, wid, a.distance_to(b) * 0.5, 0.9, {"type": "door"})
	if storeys > 1:
		HouseDoc.copy_up(doc, 0)
	return HouseDoc.normalize(doc)


func _kinds(doc: Dictionary) -> Dictionary:
	var plan := HouseDoc.storey(doc, 0)
	var outer_ids := HousePlan.outer_walls(plan)
	var outer := HousePlan.outer_poly(plan)
	var out := {}
	for wid: String in plan["walls"]:
		out[wid] = HouseCut.wall_info(plan, wid, outer_ids, outer)
	return out


func _shader_const(text: String, name: String) -> float:
	var re := RegEx.new()
	re.compile("const\\s+float\\s+%s\\s*=\\s*([0-9.]+)" % name)
	var m := re.search(text)
	return float(m.get_string(1)) if m != null else NAN


func _initialize() -> void:
	var doc := _four_rooms()
	var plan := HouseDoc.storey(doc, 0)
	var info := _kinds(doc)
	var outer_n := 0
	var part_n := 0
	var out_ok := true
	for wid: String in info:
		var k := int(info[wid]["kind"])
		if k == HouseCut.KIND_OUTER:
			outer_n += 1
			# an outer wall's normal points away from the middle of the house
			var w: Dictionary = plan["walls"][wid]
			var mid := (HousePlan.pos(plan, str(w["a"])) + HousePlan.pos(plan, str(w["b"]))) * 0.5
			out_ok = out_ok and (info[wid]["n"] as Vector2).dot(mid) > 0.0
		elif k == HouseCut.KIND_PARTITION:
			part_n += 1
	_check("the plan has outer walls and partitions", outer_n >= 4 and part_n >= 2, "%d / %d" % [outer_n, part_n])
	_check("every outer wall's normal points OUT", out_ok)

	# --- sectors
	_check("8 sectors", HouseCut.SECTORS == 8)
	var snap_ok := true
	for s in 8:
		var d := HouseCut.sector_dir(s)
		snap_ok = snap_ok and HouseCut.sector_of(d) == s and HouseCut.snap_view(d.rotated(0.3)).is_equal_approx(d) \
			and not HouseCut.snap_view(d.rotated(0.45)).is_equal_approx(d)
	_check("a view snaps to its sector (22.5 degrees either side)", snap_ok)

	# --- the cut set for each of the 8 sectors
	var total := (plan["walls"] as Dictionary).size()
	for s in 8:
		var v := HouseCut.sector_dir(s)
		var cut := HouseCut.walls_to_cut(doc, 0, v, HouseCut.CUT)
		var ok := true
		var near_outer := 0
		for wid: String in info:
			var k := int(info[wid]["kind"])
			var n: Vector2 = info[wid]["n"]
			var want := false
			if k == HouseCut.KIND_OUTER:
				want = n.dot(v) < -0.5         # its outside faces the camera
				if want:
					near_outer += 1
			elif k == HouseCut.KIND_PARTITION:
				want = absf(n.dot(v)) > 0.5    # it stands across the view
			ok = ok and (cut.has(wid) == want)
		var diagonal := s % 2 == 1
		_check("sector %d: the near outer walls and the partitions across the view are cut (%d of %d)" % [s, cut.size(), total],
			ok and cut.size() > 0 and cut.size() < total)
		_check("sector %d: %s" % [s, "both near sides drop from a corner" if diagonal else "one side drops from straight on"],
			near_outer >= (2 if diagonal else 1) and near_outer < outer_n)
		# the far outer walls always stand
		var far_ok := true
		for wid: String in info:
			if int(info[wid]["kind"]) == HouseCut.KIND_OUTER and (info[wid]["n"] as Vector2).dot(v) > 0.5:
				far_ok = far_ok and not cut.has(wid)
		_check("sector %d: the far outer walls stand" % s, far_ok)

	_check("walls down cuts every wall", HouseCut.walls_to_cut(doc, 0, Vector2(1, 0), HouseCut.DOWN).size() == total)
	_check("walls up and x-ray cut none", HouseCut.walls_to_cut(doc, 0, Vector2(1, 0), HouseCut.UP).is_empty()
		and HouseCut.walls_to_cut(doc, 0, Vector2(1, 0), HouseCut.XRAY).is_empty())
	_check("a cut wall is cut the same from within its sector",
		HouseCut.walls_to_cut(doc, 0, Vector2(1, 0).rotated(0.3), HouseCut.CUT) == HouseCut.walls_to_cut(doc, 0, Vector2(1, 0), HouseCut.CUT))

	# --- storeys and the shell
	_check("the storey above the shown one is hidden", HouseCut.storey_mode(HouseCut.CUT, 1, 0, 1) == -1)
	_check("the shown storey is cut, the one below stands as built",
		HouseCut.storey_mode(HouseCut.CUT, 1, 1, 1) == HouseCut.SH_CUT and HouseCut.storey_mode(HouseCut.CUT, 0, 1, 1) == HouseCut.SH_NONE)
	_check("walls up on a lower storey only takes its ceiling off", HouseCut.storey_mode(HouseCut.UP, 0, 0, 1) == HouseCut.SH_OPEN
		and HouseCut.storey_mode(HouseCut.UP, 1, 1, 1) == HouseCut.SH_NONE)
	_check("the shell (and roof) shows only with walls up on the top storey, or in x-ray",
		HouseCut.shell_shown(HouseCut.UP, 1, 1) and not HouseCut.shell_shown(HouseCut.UP, 0, 1)
		and not HouseCut.shell_shown(HouseCut.CUT, 1, 1) and not HouseCut.shell_shown(HouseCut.DOWN, 1, 1)
		and HouseCut.shell_shown(HouseCut.XRAY, 0, 1))

	# --- the view in the house's frame
	var xf := Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(40, 3, -7))
	var v_local := HouseCut.view_in_house(xf, xf.basis * Vector3(1, -0.5, 0))
	_check("a camera's forward is read in the house's own plan frame", v_local.is_equal_approx(Vector2(1, 0)), str(v_local))

	# --- the shader mirrors the two constants
	var f := FileAccess.open("res://core/house/house_surface.gdshaderinc", FileAccess.READ)
	var text := f.get_as_text() if f != null else ""
	_check("the shader's knee height is HouseCut.KNEE_M", is_equal_approx(_shader_const(text, "HOUSE_KNEE_M"), HouseCut.KNEE_M))
	_check("the shader's cut cosine is HouseCut.COS_CUT", is_equal_approx(_shader_const(text, "HOUSE_COS_CUT"), HouseCut.COS_CUT))

	# --- what the builder writes: a wall, its liner and its skin carry the same data
	var all := HouseInteriorBuilder.build_all(doc)
	var m: HouseMesh = all["storeys"][0]
	_check("the storey has a skin for the cutaway", m.has_surface(HouseInteriorBuilder.SKIN) and m.winding_ok(HouseInteriorBuilder.SKIN))
	_check("walls stay wound to their normals", m.winding_ok("walls") and m.winding_ok("floors"))
	var liner := {}      # "nx,nz" -> true for outer walls' inside faces
	var roles := {}
	for c: Color in m.triangle_c0("walls"):
		roles[int(c.a + 0.5)] = true
		if int(c.b + 0.5) == HouseCut.KIND_OUTER and int(c.a + 0.5) == HouseCut.ROLE_WALL:
			liner["%d,%d" % [roundi(c.r * 100.0), roundi(c.g * 100.0)]] = true
	var skin := {}
	for c: Color in m.triangle_c0(HouseInteriorBuilder.SKIN):
		if int(c.b + 0.5) == HouseCut.KIND_OUTER:
			skin["%d,%d" % [roundi(c.r * 100.0), roundi(c.g * 100.0)]] = true
	_check("each outer wall's liner and skin carry the same normal: they are cut together",
		liner.size() == 4 and skin.size() == 4 and liner.keys().all(func(k: String) -> bool: return skin.has(k)),
		"%s vs %s" % [liner.keys(), skin.keys()])
	_check("the walls surface holds wall faces, things that go with a wall, and the ceiling",
		roles.has(HouseCut.ROLE_WALL) and roles.has(HouseCut.ROLE_WITH_WALL) and roles.has(HouseCut.ROLE_CEILING))
	var floors_plain := true
	for c: Color in m.triangle_c0("floors"):
		floors_plain = floors_plain and int(c.b + 0.5) == HouseCut.KIND_NONE and int(c.a + 0.5) == 0
	_check("floors are never cut", floors_plain and m.vertex_count("floors") > 0)
	_check("the collision is not part of it (no skin, no cut data needed)", not (all["collision"] as HouseMesh).has_surface(HouseInteriorBuilder.SKIN))

	_test_joints(doc)
	_test_vault_cut()

	print("")
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [_n, EXPECTED_CHECKS])
	print("HOUSE CUT SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAILED", _n])
	quit(0 if _fails == 0 else 1)


## F-057 phase 10: a vaulted room's ceiling goes with the ceilings, and its gable walls drop like any wall.
func _test_vault_cut() -> void:
	var doc := _four_rooms()
	var plan := HouseDoc.storey(doc, 0)
	var tid := HousePlan.tag_room(plan, Vector2(-2.5, 2.0), "Living", "living")
	doc = HouseDoc.normalize(doc)
	HousePlanEdit.set_room(HouseDoc.storey(doc, 0), tid, {"ceiling": HouseVault.make("vaulted", 0.25, 3.2, true)})
	var pieces := [{"id": "rp1", "a": [-5.0, 0.0], "b": [5.0, 0.0], "w": [4.2, 4.2], "pitch": [30.0, 30.0],
		"ends": ["gable", "gable"], "eave_m": 0.3}]
	var m: HouseMesh = HouseInteriorBuilder.build_all(doc, -1.0, pieces)["storeys"][0]
	var cy := HouseDoc.ceiling_y(doc, 0)
	var high := false
	for t: Array in _cut_tris(m, HouseCut.SH_NONE, Vector2(0, -1)):
		for v: Vector3 in t:
			high = high or v.y > cy + 1.0
	_check("as built, the vault stands over the flat ceiling", high)
	var over_open := false
	for t: Array in _cut_tris(m, HouseCut.SH_OPEN, Vector2(0, -1)):
		for v: Vector3 in t:
			over_open = over_open or (v.y > cy + 0.05)
	_check("opened from above, the sloped ceiling is gone but the walls stay up to the roof", over_open)
	var worst := 0.0
	for t: Array in _cut_tris(m, HouseCut.SH_DOWN, Vector2(0, -1), false):
		for v: Vector3 in t:
			worst = maxf(worst, v.y - (m.c1.r + HouseCut.KNEE_M))
	_check("walls down: the gable walls drop to the knee with the rest (%.3f over)" % worst, worst < 0.005)


## The storey's wall triangles as the shader leaves them in `sh` looking along
## `view` (house_cut_vertex), [a, b, c] each; `joints` false leaves the joints out.
func _cut_tris(m: HouseMesh, sh: int, view: Vector2, joints: bool = true) -> Array:
	var out: Array = []
	var tris: Array = m.triangles("walls")
	var c0: Array = m.triangle_c0("walls")
	for i in tris.size():
		var c: Color = c0[i]
		var role := int(c.a + 0.5)
		if role == HouseCut.ROLE_CEILING and sh != HouseCut.SH_NONE:
			continue
		if role == HouseCut.ROLE_JOINT and (sh == HouseCut.SH_NONE or not joints):
			continue
		var t: Array = (tris[i] as Array).slice(0, 3)
		if HouseCut.wall_cut(int(c.b + 0.5), Vector2(c.r, c.g), view, sh):
			if role == HouseCut.ROLE_WITH_WALL:
				continue
			for k in 3:
				t[k] = Vector3(t[k].x, minf(t[k].y, m.c1.r + HouseCut.KNEE_M), t[k].z)
		out.append(t)
	return out


## Does a ray meet the FRONT of a triangle within `reach`? (The material culls backs.)
func _front_hit(tris: Array, o: Vector3, d: Vector3, reach: float) -> bool:
	for t: Array in tris:
		# Godot's front is clockwise: the normal is -(b - a) x (c - a)
		if -((t[1] - t[0]) as Vector3).cross(t[2] - t[0]).dot(d) >= 0.0:
			continue
		var h: Variant = Geometry3D.ray_intersects_triangle(o, d, t[0], t[1], t[2])
		if h != null and o.distance_to(h) <= reach:
			return true
	return false


## Holes found looking out at every standing outer wall, over the knee, every 2 cm.
func _slits(doc: Dictionary, m: HouseMesh, tris: Array, view: Vector2) -> int:
	var plan := HouseDoc.storey(doc, 0)
	var y := m.c1.r + 2.5          # over the knee and over the doors
	var missed := 0
	var info := _kinds(doc)
	for wid: String in info:
		var n: Vector2 = info[wid]["n"]
		if int(info[wid]["kind"]) != HouseCut.KIND_OUTER or HouseCut.wall_cut(HouseCut.KIND_OUTER, n, view, HouseCut.SH_CUT):
			continue
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		for i in int(a.distance_to(b) / 0.02) + 1:
			var p := a + (b - a).normalized() * (float(i) * 0.02)
			if absf(p.x) > 4.7 and absf(p.y) > 3.7:
				continue               # inside the next wall round the corner
			var o := p - n * 0.5
			if not _front_hit(tris, Vector3(o.x, y, o.y), Vector3(n.x, 0.0, n.y), 0.7):
				missed += 1
	return missed


func _test_joints(doc: Dictionary) -> void:
	var m: HouseMesh = HouseInteriorBuilder.build_all(doc)["storeys"][0]
	var plan := HouseDoc.storey(doc, 0)
	m.c1 = Color(HouseDoc.storey_y(doc, 0), HouseDoc.ceiling_y(doc, 0), 0, 0)
	var slits := 0
	var before := 0
	for s in 8:
		var v := HouseCut.sector_dir(s)
		slits += _slits(doc, m, _cut_tris(m, HouseCut.SH_CUT, v), v)
		before += _slits(doc, m, _cut_tris(m, HouseCut.SH_CUT, v, false), v)
	_check("no hole in a standing outer wall where a partition dropped", slits == 0, "%d rays through" % slits)
	_check("(and the joints are what closes it)", before > 0)
	# the dark cut tops run on across every joint
	var tops := true
	var bare := false
	var joints := 0
	var down := _cut_tris(m, HouseCut.SH_DOWN, Vector2(1, 0))
	var down_bare := _cut_tris(m, HouseCut.SH_DOWN, Vector2(1, 0), false)
	for nid: String in plan["nodes"]:
		var j := HousePlan.joint(plan, nid)
		if j.size() < 3:
			continue
		joints += 1
		var c := HouseGeo.inner_point(j)
		var o := Vector3(c.x, m.c1.r + 3.0, c.y)
		tops = tops and _front_hit(down, o, Vector3.DOWN, 3.0 - HouseCut.KNEE_M + 0.001)
		bare = bare or not _front_hit(down_bare, o, Vector3.DOWN, 3.0 - HouseCut.KNEE_M + 0.001)
	_check("four T joints and a crossing", joints == 5, str(joints))
	_check("the cut tops have no hole at a joint", tops and bare)
	# a crossing: with one pair dropped the other runs through it with no notch
	var y := m.c1.r + 2.5
	var across := _cut_tris(m, HouseCut.SH_CUT, Vector2(0, 1))      # the wall along z stands
	_check("a partition standing through a crossing has no notch in it, from either side",
		_front_hit(across, Vector3(0.5, y, 0.0), Vector3.LEFT, 0.6) and _front_hit(across, Vector3(-0.5, y, 0.0), Vector3.RIGHT, 0.6))
	# a partition standing against a dropped outer wall is closed at its end
	_check("and its end over the dropped outer wall is closed", _front_hit(across, Vector3(0.0, y, -5.0), Vector3.BACK, 1.3))
	# as built nothing of it is drawn
	var shown := _cut_tris(m, HouseCut.SH_NONE, Vector2(1, 0)).size()
	var all_n: int = m.triangles("walls").size()
	var jn := 0
	for c: Color in m.triangle_c0("walls"):
		jn += 1 if int(c.a + 0.5) == HouseCut.ROLE_JOINT else 0
	_check("as built no joint is drawn", jn > 0 and shown == all_n - jn)
	# a wall that stops in the open has an end, as built
	var d2 := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	HousePlan.add_wall(HouseDoc.storey(d2, 0), Vector2(0, -3.9), Vector2(0, 0), {"t": 0.12})
	var m2: HouseMesh = HouseInteriorBuilder.build_all(d2)["storeys"][0]
	m2.c1 = m.c1
	_check("a wall that stops in the middle of a room has an end",
		_front_hit(_cut_tris(m2, HouseCut.SH_NONE, Vector2(1, 0)), Vector3(0.0, m2.c1.r + 1.5, 1.0), Vector3.FORWARD, 1.1))
