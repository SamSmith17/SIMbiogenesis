extends SceneTree

## Offline deterministic selftest for snow on roofs and props (F-051 Phase 4b): the pure half (SnowCapMesh:
## which faces hold a cap, the shoulder, the skirts, the limits), the tier table, the node's rules that need
## no world, and the files that must agree, read as text because nothing headless compiles a shader or draws.
##
## Run: Godot.exe.exe --headless --path . --script core/snow/snow_caps_selftest.gd
## (after --import once, so the class_names register).
##
## Carries EXPECTED_CHECKS: a Godot runtime error aborts the enclosing test function while the suite still
## prints PASS.

const EXPECTED_CHECKS := 147

const P_SHADER := "res://core/snow/snow_cap.gdshader"
const P_CAPS := "res://core/snow/snow_caps.gd"
const P_MESH := "res://core/snow/snow_cap_mesh.gd"
const P_RUNTIME := "res://core/snow/snow_runtime.gd"
const M := preload("res://core/snow/snow_cap_mesh.gd")
const G := preload("res://core/snow/snow_ground.gd")

var _fails := 0
var _checks := 0


func _check(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		printerr("FAIL: %s" % what)


func _near(a: float, b: float, eps: float, what: String) -> void:
	_check(absf(a - b) <= eps, "%s: %.5f, wanted %.5f" % [what, a, b])


func _read(path: String) -> String:
	return FileAccess.get_file_as_string(path).replace("\r\n", "\n")


## Shader text with its // comments taken out.
func _code(path: String) -> String:
	var out := PackedStringArray()
	for line in _read(path).split("\n"):
		var at := line.find("//")
		while at > 0 and line[at - 1] == ":":
			at = line.find("//", at + 2)
		out.append(line.substr(0, at) if at >= 0 else line)
	return "\n".join(out)


func _initialize() -> void:
	await process_frame
	_test_cube()
	_test_table()
	_test_under_roof()
	_test_steep()
	_test_outline()
	_test_merge()
	_test_materials()
	_test_limits()
	_test_frames()
	_test_tiers()
	_test_node()
	_test_files()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		printerr("FAIL: ran %d checks, expected %d" % [_checks, EXPECTED_CHECKS])
	print("snow_caps_selftest: %s (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)


# --- shapes to cap ------------------------------------------------------------------------------------------------

## A quad of two triangles facing `n` (Godot's winding: clockwise from the front), appended to `v`.
func _quad(v: PackedVector3Array, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, n: Vector3) -> void:
	for t: Array in [[p0, p1, p2], [p0, p2, p3]]:
		var a: Vector3 = t[0]
		var b: Vector3 = t[1]
		var c: Vector3 = t[2]
		if (c - a).cross(b - a).dot(n) < 0.0:
			var s := b
			b = c
			c = s
		v.append(a)
		v.append(b)
		v.append(c)


func _box(v: PackedVector3Array, lo: Vector3, hi: Vector3) -> void:
	var c := [Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, lo.y, hi.z), Vector3(lo.x, lo.y, hi.z),
			Vector3(lo.x, hi.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z)]
	_quad(v, c[4], c[5], c[6], c[7], Vector3.UP)
	_quad(v, c[0], c[1], c[2], c[3], Vector3.DOWN)
	_quad(v, c[0], c[1], c[5], c[4], Vector3.FORWARD)
	_quad(v, c[3], c[2], c[6], c[7], Vector3.BACK)
	_quad(v, c[0], c[3], c[7], c[4], Vector3.LEFT)
	_quad(v, c[1], c[2], c[6], c[5], Vector3.RIGHT)


func _surf(v: PackedVector3Array, min_up: float = M.UP_MIN, xf: Transform3D = Transform3D()) -> Dictionary:
	return {"verts": v, "indices": PackedInt32Array(), "xf": xf, "min_up": min_up}


## A flat quad in the xz plane at height y, tilted `deg` about the x axis.
func _slab(x0: float, x1: float, z0: float, z1: float, y: float, deg: float = 0.0) -> PackedVector3Array:
	var v := PackedVector3Array()
	_quad(v, Vector3(x0, y, z0), Vector3(x1, y, z0), Vector3(x1, y, z1), Vector3(x0, y, z1), Vector3.UP)
	if deg != 0.0:
		var b := Basis(Vector3.RIGHT, deg_to_rad(deg))
		for i in v.size():
			v[i] = b * v[i]
	return v


class Read extends RefCounted:
	var pos: PackedVector3Array
	var nrm: PackedVector3Array
	var cus: PackedFloat32Array
	var n := 0

	func w(i: int) -> float:
		return cus[i * 4]

	func top(i: int) -> bool:
		return cus[i * 4 + 1] > 0.5


func _open(arrays: Array) -> Read:
	var r := Read.new()
	if arrays.is_empty():
		return r
	r.pos = arrays[Mesh.ARRAY_VERTEX]
	r.nrm = arrays[Mesh.ARRAY_NORMAL]
	r.cus = arrays[Mesh.ARRAY_CUSTOM0]
	r.n = r.pos.size()
	return r


## Every edge of a closed cap is used by two triangles, bar the skirts' feet (both ends at weight 0), used
## by one. A crack or a T-joint leaves an edge used once. Returns the count of edges that break the rule.
func _bad_edges(r: Read) -> int:
	var uses := {}
	var foot := {}
	for t in r.n / 3:
		for k in 3:
			var i := t * 3 + k
			var j := t * 3 + (k + 1) % 3
			var a := "%s|%.3f" % [r.pos[i].snapped(Vector3.ONE * 0.0005), r.w(i)]
			var b := "%s|%.3f" % [r.pos[j].snapped(Vector3.ONE * 0.0005), r.w(j)]
			var key := a + "~" + b if a < b else b + "~" + a
			uses[key] = int(uses.get(key, 0)) + 1
			foot[key] = r.w(i) <= 0.0 and r.w(j) <= 0.0
	var bad := 0
	for key: String in uses:
		if int(uses[key]) != (1 if bool(foot[key]) else 2):
			bad += 1
	return bad


func _test_cube() -> void:
	var v := PackedVector3Array()
	_box(v, Vector3(-1.0, 0.0, -1.0), Vector3(1.0, 2.0, 1.0))
	var arrays := M.build([_surf(v)], Vector3.UP)
	var r := _open(arrays)
	_check(arrays.size() == Mesh.ARRAY_MAX and r.n > 0, "a cube gets a cap")
	_check(r.cus.size() == r.n * 4 and r.nrm.size() == r.n, "four custom floats and a normal a vertex")
	var info := M.info(arrays)
	_check(int(info["skirt"]) == 8, "four skirts, two triangles each (%d)" % int(info["skirt"]))
	_check(int(info["top"]) > 2 and int(info["tris"]) == int(info["top"]) + int(info["skirt"]), "and a top cut for its shoulder (%d)" % int(info["top"]))
	var on_top := true
	var up_ok := true
	var out_ok := true
	var w_ok := true
	var inner_min := INF
	for t in r.n / 3:
		var a := r.pos[t * 3]
		var b := r.pos[t * 3 + 1]
		var c := r.pos[t * 3 + 2]
		if r.top(t * 3):
			on_top = on_top and is_equal_approx(a.y, 2.0) and is_equal_approx(b.y, 2.0) and is_equal_approx(c.y, 2.0)
			up_ok = up_ok and (c - a).cross(b - a).y > 0.0
		else:
			# A skirt has no area until the shader lifts it: lift it here.
			a += Vector3.UP * r.w(t * 3)
			b += Vector3.UP * r.w(t * 3 + 1)
			c += Vector3.UP * r.w(t * 3 + 2)
			var n := (c - a).cross(b - a)
			var mid := (a + b + c) / 3.0
			out_ok = out_ok and n.dot(Vector3(mid.x, 0.0, mid.z)) > 0.0 and absf(n.y) < 1e-6
	for i in r.n:
		var edge := minf(1.0 - absf(r.pos[i].x), 1.0 - absf(r.pos[i].z))
		if r.top(i):
			if edge < 1e-4:
				w_ok = w_ok and is_equal_approx(r.w(i), M.RIM_WEIGHT)
			else:
				w_ok = w_ok and is_equal_approx(r.w(i), 1.0)
				inner_min = minf(inner_min, edge)
		else:
			w_ok = w_ok and (is_equal_approx(r.w(i), M.RIM_WEIGHT) or r.w(i) == 0.0) and edge < 1e-4
	_check(on_top, "the top lies on the cube's top face only")
	_check(up_ok, "every top triangle faces up (Godot's winding)")
	_check(out_ok, "every skirt faces out")
	_check(w_ok, "the outline takes %.2f of the lift, the inside all of it, a skirt's foot none" % M.RIM_WEIGHT)
	_near(inner_min, M.RIM_M, 0.002, "the shoulder is as wide as RIM_M")
	_check(_bad_edges(r) == 0, "the cap is closed: no crack, no T-joint (%d bad edges)" % _bad_edges(r))
	var box: AABB = info["aabb"]
	_check(box.size.is_equal_approx(Vector3(2.0, 0.0, 2.0)), "its box is the top face")
	# The same cube seen in a frame where up is +x.
	var side := _open(M.build([_surf(v)], Vector3.RIGHT))
	var all_x := side.n > 0
	for i in side.n:
		all_x = all_x and is_equal_approx(side.pos[i].x, 1.0)
	_check(all_x, "up is the caller's: with up along +x the cap is on the +x face")
	# Mirrored into place: still a cap, still facing up.
	var mir := _open(M.build([_surf(v, M.UP_MIN, Transform3D(Basis.from_scale(Vector3(-1.0, 1.0, 1.0)), Vector3.ZERO))], Vector3.UP))
	var mir_up := mir.n > 0
	for t in mir.n / 3:
		if mir.top(t * 3):
			mir_up = mir_up and (mir.pos[t * 3 + 2] - mir.pos[t * 3]).cross(mir.pos[t * 3 + 1] - mir.pos[t * 3]).y > 0.0
	_check(mir_up, "a mirrored part keeps its cap the right way up")
	_check(M.build([_surf(v)], Vector3.UP, {"cancel": func() -> bool: return true}).is_empty(), "a cancelled build gives nothing")


func _test_table() -> void:
	# A closed table: a top slab on four legs. Only the slab's upper side is capped.
	var v := PackedVector3Array()
	_box(v, Vector3(-0.8, 0.70, -0.4), Vector3(0.8, 0.75, 0.4))
	for sx: float in [-0.7, 0.7]:
		for sz: float in [-0.3, 0.3]:
			_box(v, Vector3(sx - 0.03, 0.0, sz - 0.03), Vector3(sx + 0.03, 0.70, sz + 0.03))
	var r := _open(M.build([_surf(v)], Vector3.UP))
	var only_top := r.n > 0
	for i in r.n:
		only_top = only_top and is_equal_approx(r.pos[i].y, 0.75)
	_check(only_top, "a table is capped on its top only: not underneath, not on its legs' hidden tops")
	_check(int(M.info(M.build([_surf(v)], Vector3.UP))["skirt"]) == 8, "with one skirt round the top")
	# A chair-sized seat still counts; a 15 cm block does not.
	_check(not M.build([_surf(_slab(0.0, 0.45, 0.0, 0.45, 0.45))], Vector3.UP).is_empty(), "a chair's seat (0.2 m2) holds a cap")
	_check(M.build([_surf(_slab(0.0, 0.15, 0.0, 0.15, 0.3))], Vector3.UP).is_empty(), "a face under %.2f m2 holds none" % M.MIN_FACE_M2)


## A house of one mesh: a roof over a floor and a shelf, and a porch step outside.
func _test_under_roof() -> void:
	var v := PackedVector3Array()
	_box(v, Vector3(-4.0, 3.0, -3.0), Vector3(4.0, 3.1, 3.0))      # the roof
	_box(v, Vector3(-3.8, 0.1, -2.8), Vector3(3.8, 0.2, 2.8))      # the floor
	_box(v, Vector3(-3.0, 1.0, -2.5), Vector3(-2.0, 1.1, -1.5))    # a shelf
	_box(v, Vector3(5.0, 0.1, -1.0), Vector3(6.5, 0.3, 1.0))       # a step in the open
	var r := _open(M.build([_surf(v)], Vector3.UP))
	var roof := 0
	var inside := 0
	var step := 0
	for i in r.n:
		var p: Vector3 = r.pos[i]
		roof += 1 if p.y > 2.9 else 0
		step += 1 if p.x > 4.9 else 0
		inside += 1 if p.y < 2.9 and p.x < 4.9 else 0
	_check(roof > 0 and step > 0, "the roof and the step outside hold snow")
	_check(inside == 0, "the floor and the shelf under the roof hold none (%d vertices)" % inside)
	# A floor that reaches out from under the roof keeps its snow (the shader cuts the covered part).
	var pa := PackedVector3Array([Vector3(-4, 3, -3), Vector3(4, 3, -3), Vector3(4, 3, 3),
			Vector3(-4, 0, -3), Vector3(20, 0, -3), Vector3(20, 0, 3)])
	_check(M.covered(pa, Vector3.UP) == PackedByteArray([0, 0]), "a deck reaching out from under a roof is kept")
	# Two skins of one roof, 10 cm apart, are not a floor under a roof.
	pa = PackedVector3Array([Vector3(-4, 3, -3), Vector3(4, 3, -3), Vector3(4, 3, 3),
			Vector3(-4, 2.9, -3), Vector3(4, 2.9, -3), Vector3(4, 2.9, 3)])
	_check(M.covered(pa, Vector3.UP) == PackedByteArray([0, 0]), "layers closer than %.1f m are left alone" % M.UNDER_M)
	# The ledge along a wall, its outer edge just past the eave: nearly all of it is under, so none of it holds snow.
	v = PackedVector3Array()
	_box(v, Vector3(-4.0, 3.0, -3.0), Vector3(4.0, 3.1, 3.0))
	_box(v, Vector3(-3.0, 0.1, 2.0), Vector3(3.0, 0.2, 3.1))
	r = _open(M.build([_surf(v)], Vector3.UP))
	inside = 0
	for i in r.n:
		inside += 1 if r.pos[i].y < 2.9 else 0
	_check(r.n > 0 and inside == 0, "a ledge under the eave holds none (%d vertices)" % inside)
	# A box worked out here is the engine's own box: every face the same way out, the same size.
	var bm := BoxMesh.new()
	bm.size = Vector3(1.0, 2.0, 3.0)
	var mine := _face_areas(M.box_faces(bm.size))
	var theirs := _face_areas(bm.get_faces())
	_check(theirs.size() == 6, "the engine's box has six ways out (%d)" % theirs.size())
	_check(mine == theirs, "a box worked out here faces as the engine's does (%s, %s)" % [str(mine), str(theirs)])
	# The same in a frame that is not upright.
	var turn := Basis.from_euler(Vector3(0.7, 0.4, -0.3))
	pa = PackedVector3Array([Vector3(-4, 3, -3), Vector3(4, 3, -3), Vector3(4, 3, 3),
			Vector3(-1, 0, -2), Vector3(2, 0, -2), Vector3(2, 0, 0)])
	for i in pa.size():
		pa[i] = turn * pa[i]
	_check(M.covered(pa, (turn * Vector3.UP).normalized()) == PackedByteArray([0, 1]), "a tilted frame gives the same answer")


## {direction: area} over the triangles of `v`, by the winding (Godot's front is clockwise).
func _face_areas(v: PackedVector3Array) -> Dictionary:
	var out := {}
	for i in range(0, v.size(), 3):
		var c := (v[i + 2] - v[i]).cross(v[i + 1] - v[i])
		var k := str(Vector3i((c.normalized() * 1.001).round()))
		out[k] = snappedf(float(out.get(k, 0.0)) + c.length() * 0.5, 0.001)
	var keys := out.keys()
	keys.sort()
	var sorted_out := {}
	for k: String in keys:
		sorted_out[k] = out[k]
	return sorted_out


## The most snow each top corner may hold, metres: [least, most].
func _most(arrays: Array) -> Vector2:
	var out := Vector2(INF, -INF)
	if arrays.is_empty():
		return Vector2.ZERO
	for m: Vector2 in arrays[Mesh.ARRAY_TEX_UV]:
		out = Vector2(minf(out.x, m.x), maxf(out.y, m.x))
	return out


func _test_steep() -> void:
	_test_width()
	_test_street()
	_check(M.build([_surf(_slab(-2.0, 2.0, -2.0, 2.0, 1.0, 65.0))], Vector3.UP).is_empty(), "a face pitched 65 degrees holds no cap")
	_check(M.build([_surf(_slab(-2.0, 2.0, -2.0, 2.0, 1.0, 180.0))], Vector3.UP).is_empty(), "nor does one facing down")
	var r := _open(M.build([_surf(_slab(-2.0, 2.0, -2.0, 2.0, 1.0, 45.0))], Vector3.UP))
	var most := 0.0
	for i in r.n:
		most = maxf(most, r.w(i))
	_near(most, M.steep_weight(cos(deg_to_rad(45.0))), 1e-4, "a 45 degree roof takes part of the lift")
	_check(most > 0.1 and most < 0.9, "between none and all (%.2f)" % most)
	_near(M.steep_weight(M.UP_MIN), 0.0, 1e-9, "no lift at the steepest face that is chosen")
	_near(M.steep_weight(M.UP_FULL), 1.0, 1e-9, "all of it from UP_FULL")
	var flat := _open(M.build([_surf(_slab(-2.0, 2.0, -2.0, 2.0, 1.0, 20.0))], Vector3.UP))
	var full := 0.0
	for i in flat.n:
		full = maxf(full, flat.w(i))
	_near(full, 1.0, 1e-6, "a 20 degree roof takes all of it")


func _test_outline() -> void:
	# An L of three 2 m squares: eight outline edges, each with a skirt quad.
	var v := PackedVector3Array()
	v.append_array(_slab(0.0, 2.0, 0.0, 2.0, 1.0))
	v.append_array(_slab(2.0, 4.0, 0.0, 2.0, 1.0))
	v.append_array(_slab(0.0, 2.0, 2.0, 4.0, 1.0))
	var arrays := M.build([_surf(v)], Vector3.UP)
	var r := _open(arrays)
	_check(int(M.info(arrays)["skirt"]) == 16, "an L of three squares: 8 outline edges, 16 skirt triangles (%d)" % int(M.info(arrays)["skirt"]))
	_check(_bad_edges(r) == 0, "closed, with no crack along its inside edges (%d bad)" % _bad_edges(r))
	var area := 0.0
	for t in r.n / 3:
		if r.top(t * 3):
			area += (r.pos[t * 3 + 2] - r.pos[t * 3]).cross(r.pos[t * 3 + 1] - r.pos[t * 3]).length() * 0.5
	_near(area, 12.0, 0.001, "the cut top still covers the whole face")
	# Each skirt quad runs from the lifted edge to the surface: two weights over one place.
	var pairs := true
	for t in r.n / 3:
		if not r.top(t * 3):
			var lifted := 0
			for k in 3:
				lifted += 1 if r.w(t * 3 + k) > 0.0 else 0
			pairs = pairs and (lifted == 1 or lifted == 2)
	_check(pairs, "every skirt triangle joins the lifted edge to its foot")
	# Indexed input reads the same as a plain list.
	var idx := PackedInt32Array()
	for i in v.size():
		idx.append(i)
	var same := M.build([{"verts": v, "indices": idx, "xf": Transform3D(), "min_up": M.UP_MIN}], Vector3.UP)
	_check(same[Mesh.ARRAY_VERTEX] == arrays[Mesh.ARRAY_VERTEX], "an indexed surface gives the same cap")
	# The same build twice is the same cap.
	_check(M.build([_surf(v)], Vector3.UP)[Mesh.ARRAY_CUSTOM0] == arrays[Mesh.ARRAY_CUSTOM0], "and the same input the same cap, every time")


func _test_merge() -> void:
	# Two surfaces (two materials) that meet along an edge: one cap, no skirt between them.
	var a := _slab(0.0, 2.0, 0.0, 2.0, 1.0)
	var b := _slab(2.0, 4.0, 0.0, 2.0, 1.0)
	var arrays := M.build([_surf(a), _surf(b)], Vector3.UP)
	_check(arrays.size() == Mesh.ARRAY_MAX, "two surfaces merge into one surface")
	_check(int(M.info(arrays)["skirt"]) == 12, "one outline round both: 6 edges, 12 skirt triangles (%d)" % int(M.info(arrays)["skirt"]))
	# Welded to a centimetre: a 4 mm gap is no gap.
	var c := _slab(2.004, 4.0, 0.0, 2.0, 1.0)
	_check(int(M.info(M.build([_surf(a), _surf(c)], Vector3.UP))["skirt"]) == 12, "parts 4 mm apart are welded")
	# Moved into place by its own transform.
	var moved := M.build([_surf(a), _surf(a, M.UP_MIN, Transform3D(Basis(), Vector3(2.0, 0.0, 0.0)))], Vector3.UP)
	_check(int(M.info(moved)["skirt"]) == 12, "each surface is read through its own transform")
	# Apart: two caps in the one surface.
	var apart := M.build([_surf(a), _surf(_slab(5.0, 7.0, 0.0, 2.0, 1.0))], Vector3.UP)
	_check(int(M.info(apart)["skirt"]) == 16, "two faces apart: two outlines, still one surface")


func _test_materials() -> void:
	for nm: String in ["Glass_Clear", "window glass", "Mirror", "Water_Pool", "Solar Panel Blue"]:
		_check(M.material_min_up(nm, false) > 1.0, "no cap on \"%s\"" % nm)
	_check(M.material_min_up("Wood_Cherry", true) > 1.0, "nor on anything see-through, whatever its name")
	_check(M.material_min_up("Wood_Cherry", false) == M.UP_MIN, "wood holds one")
	_check(M.material_min_up("", false) == M.UP_MIN, "and a material with no name")
	_check(M.material_min_up("Canvas_Tent", false) == M.FABRIC_UP, "cloth holds one only when it lies flat")
	_near(M.FABRIC_UP, cos(deg_to_rad(25.0)), 1e-3, "flat = within 25 degrees")
	var roof := _slab(-2.0, 2.0, -2.0, 2.0, 1.0)
	_check(M.build([_surf(roof, M.material_min_up("Glass", false))], Vector3.UP).is_empty(), "a glass roof gets no cap")
	_check(M.build([_surf(_slab(-2.0, 2.0, -2.0, 2.0, 1.0, 30.0), M.FABRIC_UP)], Vector3.UP).is_empty(), "a tent side pitched 30 degrees sheds its snow")
	_check(not M.build([_surf(_slab(-2.0, 2.0, -2.0, 2.0, 1.0, 15.0), M.FABRIC_UP)], Vector3.UP).is_empty(), "a tarp pitched 15 degrees keeps it")
	# A glass pane beside a wooden deck: the deck's cap ends at the glass.
	var both := M.build([_surf(_slab(0.0, 2.0, 0.0, 2.0, 1.0)), _surf(_slab(2.0, 4.0, 0.0, 2.0, 1.0), M.NEVER)], Vector3.UP)
	_check((M.info(both)["aabb"] as AABB).size.is_equal_approx(Vector3(2.0, 0.0, 2.0)), "a cap stops where the glass begins")


func _test_limits() -> void:
	# Three faces; room for two triangles: the largest face is kept.
	var s := [_surf(_slab(0.0, 1.0, 0.0, 1.0, 1.0)), _surf(_slab(10.0, 16.0, 0.0, 6.0, 1.0)), _surf(_slab(20.0, 22.0, 0.0, 2.0, 1.0))]
	var kept := M.build(s, Vector3.UP, {"max_tris": 2})
	var box: AABB = M.info(kept)["aabb"]
	_check(is_equal_approx(box.position.x, 10.0) and is_equal_approx(box.size.x, 6.0), "over the triangle cap only the largest faces are kept")
	var four := M.build(s, Vector3.UP, {"max_tris": 4})
	var b4: AABB = M.info(four)["aabb"]
	_check(is_equal_approx(b4.position.x, 10.0) and is_equal_approx(b4.end.x, 22.0), "then the next largest")
	_check(M.MAX_TRIS == 60000, "60 000 source triangles a prop")
	_check(M.build([], Vector3.UP).is_empty() and M.build([_surf(PackedVector3Array())], Vector3.UP).is_empty(), "nothing in, nothing out")
	_check(int(M.info([])["tris"]) == 0, "and nothing to count")
	# A larger roof, for time: 100 x 100 squares.
	var big := PackedVector3Array()
	for i in 100:
		for j in 100:
			big.append_array(_slab(float(i), float(i + 1), float(j), float(j + 1), 3.0))
	var t0 := Time.get_ticks_msec()
	var cap := M.build([_surf(big)], Vector3.UP)
	var ms := Time.get_ticks_msec() - t0
	print("  a 20 000 triangle roof: %d cap triangles in %d ms" % [int(M.info(cap)["tris"]), ms])
	_check(int(M.info(cap)["skirt"]) == 800, "a 100 m roof of 20 000 triangles: 400 outline edges")
	_check(ms < 5000, "built in under five seconds on a worker (%d ms)" % ms)


func _test_frames() -> void:
	var yaw := Transform3D(Basis(Vector3.UP, 1.1), Vector3(3.0, 1.0, -2.0))
	var scaled := Transform3D(Basis(Vector3.UP, 1.1).scaled(Vector3(0.0254, 0.0254, 0.0254)), Vector3(3.0, 1.0, -2.0))
	_check(SnowCaps._frame_of(scaled).is_equal_approx(yaw), "a cap's frame is its prop's place and turn, with no scale")
	_check(SnowCaps._tilt_of(yaw) == Vector3.UP and SnowCaps._tilt_of(SnowCaps._frame_of(Transform3D(Basis(Vector3.UP, 2.9), Vector3.ZERO))) == Vector3.UP,
			"a prop turned about the vertical stands at the same tilt")
	var tipped := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(8.0)), Vector3.ZERO)
	_check(SnowCaps._tilt_of(tipped) != Vector3.UP, "one tipped 8 degrees does not")
	var shape := PackedInt32Array([36, 0])
	var poses := [SnowCaps._rounded(Transform3D())]
	_check(SnowCaps.key_for("crate", Vector3.UP, shape, poses) == SnowCaps.key_for("crate", Vector3.UP, shape, [SnowCaps._rounded(Transform3D())]),
			"equal models at one tilt share a cap")
	_check(SnowCaps.key_for("crate", Vector3.UP, shape, poses) != SnowCaps.key_for("crate", SnowCaps._tilt_of(tipped), shape, poses), "a tipped copy gets its own")
	_check(SnowCaps.key_for("crate", Vector3.UP, shape, poses) != SnowCaps.key_for("table", Vector3.UP, shape, poses), "another model its own")
	_check(SnowCaps.key_for("crate", Vector3.UP, shape, poses) != SnowCaps.key_for("crate", Vector3.UP, PackedInt32Array([48, 0]), poses),
			"and the same model built another way its own")
	_check(SnowCaps._rounded(Transform3D(Basis(), Vector3(1.00004, 0.0, 0.0))) == SnowCaps._rounded(Transform3D(Basis(), Vector3(1.0, 0.0, 0.0))),
			"a part's place is compared to the millimetre")


func _test_tiers() -> void:
	_check(int(RenderProfile.snow_profile(RenderProfile.QUALITY_LOW)["caps_max"]) == 0, "Low draws no caps")
	_check(int(RenderProfile.snow_profile(RenderProfile.QUALITY_MEDIUM)["caps_max"]) == 0, "nor does Medium")
	var high := RenderProfile.snow_profile(RenderProfile.QUALITY_HIGH)
	_check(int(high["caps_max"]) == 80 and is_equal_approx(float(high["caps_reach_m"]), 80.0), "High: 80 caps within 80 m")
	var ultra := RenderProfile.snow_profile(RenderProfile.QUALITY_ULTRA)
	_check(int(ultra["caps_max"]) == 120 and is_equal_approx(float(ultra["caps_reach_m"]), 120.0), "Ultra: 120 within 120 m")
	_check(RenderProfile.snow_profile(99) == high, "an unknown level is High")
	_check(SnowCaps.MAX_CAP_TRIS == 300000, "300 000 cap triangles in all")
	_check(is_equal_approx(SnowCaps.STILL_S, SnowCoverMap.VEHICLE_STILL_S), "a moved prop waits as long as the cover map makes a vehicle wait")


func _test_node() -> void:
	var caps := SnowCaps.new()
	caps.setup(null, null, null)
	root.add_child(caps)
	var st := caps.state()
	_check(not bool(st["on"]) and int(st["caps"]) == 0 and int(st["draws"]) == 0 and int(st["tris"]) == 0 and int(st["queued"]) == 0
			and int(st["skipped"]) == 0, "asleep: no caps, no draws, nothing queued")
	_check(caps.settled() and caps.material() == null and caps.get_child_count() == 0, "and nothing made (headless compiles no shader)")
	caps.set_depth_scale(1.5)
	_near(caps.depth_scale(), 1.0, 1e-9, "\"Snow depth drawn\" is held to 0..1")
	caps.set_depth_scale(-1.0)
	_near(caps.depth_scale(), 0.0, 1e-9, "at both ends")
	caps.set_enabled(false)
	_check(not caps.enabled(), "it can be switched off")
	_check(caps.cap_of(null) == null and caps.cap_of(root) == null, "and asked for a cap that is not there")
	caps.queue_free()
	# The parent's own switch reaches both the skin and the caps.
	var rt := SnowRuntime.new()
	rt.setup(null, null)
	root.add_child(rt)
	_check(rt.caps != null and rt.caps.name == "Caps" and rt.caps.get_parent() == rt, "SnowRuntime makes it, as a child named Caps")
	rt.set_depth_scale(0.4)
	_near(rt.caps.depth_scale(), 0.4, 1e-9, "its depth scale reaches the caps")
	rt.queue_free()


# --- the files that must agree ----------------------------------------------------------------------------------------

func _const(code: String, name: String) -> float:
	var re := RegEx.new()
	re.compile("const\\s+float\\s+" + name + "\\s*=\\s*([0-9.eE+-]+)\\s*;")
	var m := re.search(code)
	return float(m.get_string(1)) if m != null else NAN


func _test_files() -> void:
	var sh := _code(P_SHADER)
	_check(sh.length() > 1000, "the cap shader is there")
	# The lift is SnowGround's.
	for pair: Array in [["SNM_CAP_LIFT_KNEE_M", G.LIFT_KNEE_M], ["SNM_CAP_LIFT_MORE_M", G.LIFT_MORE_M], ["SNM_CAP_LIFT_FALL_M", G.LIFT_FALL_M],
			["SNM_CAP_LIFT_MAX_M", G.LIFT_MAX_M], ["SNM_CAP_PREVIEW_MAX_M", G.PREVIEW_MAX_M], ["SNM_CAP_MIN_T_M", G.MIN_T_M],
			["SNM_CAP_THIN_FROM_M", G.THIN_FROM_M], ["SNM_CAP_THIN_TO_M", G.THIN_TO_M]]:
		_near(_const(sh, str(pair[0])), float(pair[1]), 1e-9, "%s mirrors SnowGround" % str(pair[0]))
	_check(sh.contains("render_mode cull_back") and not sh.contains("instance uniform"), "back faces culled, no instance uniform")
	for inc: String in ["soi_clip", "cloud_shadow", "winter_look", "snow_band", "snow_map", "snow_cover"]:
		_check(sh.contains("/%s.gdshaderinc\"" % inc), "it includes %s" % inc)
	for call: String in ["wxl_snow_amount(snow_amount)", "wxl_snow_depth(snow_depth_m)", "snm_local(", "snm_open(", "snm_snow(", "snm_snow_rough(",
			"wxl_surface(", "cloud_light_at(", "soi_clip_fragment("]:
		_check(sh.contains(call), "it calls %s" % call)
	_check(sh.count("snm_local(") == 2, "the depth is read at the vertex (the lift) and at the pixel (the colour)")
	_check(not sh.contains("CAMERA_POSITION_WORLD"), "the eye is a uniform, never the built-in (a lens and a video draw through other cameras)")
	var frag := sh.substr(sh.find("void fragment()"))
	_check(frag.length() > 200 and not frag.contains("return"), "fragment() never returns")
	_check(frag.contains("discard"), "what is not drawn is discarded")
	# Every name of its own starts snm_cap_ / SNM_CAP_ / v_snm_cap_, so none can be a uniform's of an include.
	var re := RegEx.new()
	re.compile("(?m)^\\s*(?:const\\s+|varying\\s+)?(?:float|vec2|vec3|vec4|bool|int|mat3)\\s+([A-Za-z_][A-Za-z0-9_]*)")
	var stray := PackedStringArray()
	for m in re.search_all(sh):
		var nm := m.get_string(1)
		if not (nm.begins_with("snm_cap_") or nm.begins_with("SNM_CAP_") or nm.begins_with("v_snm_cap_")):
			stray.append(nm)
	_check(stray.is_empty(), "every local, constant and varying is named snm_cap_ (%s)" % ", ".join(stray))
	re.compile("(?m)^uniform\\s+\\w+\\s+(\\w+)")
	var uni := PackedStringArray()
	for m in re.search_all(sh):
		uni.append(m.get_string(1))
	uni.sort()
	_check(uni == PackedStringArray(["snm_cap_eye", "snm_cap_reach", "snm_cap_scale", "snow_amount", "snow_color", "snow_depth_m"]),
			"its own uniforms: the roof's three and three of its own (%s)" % ", ".join(uni))
	# The roof's own colour, so a cap matches the roof it lies on.
	var roof := _code("res://core/terrain/building_roof.gdshader")
	_check(roof.contains("vec3(0.97, 0.99, 1.0)") and sh.contains("mix(snow_color, vec3(0.97, 0.99, 1.0), snm_cap_depth_t * 0.4)"),
			"the roof shader's snow colour, by the same rule")

	var caps := _read(P_CAPS)
	_check(not caps.contains("PerfMonitor") and caps.contains("PerfSpan.begin(\"snow_caps\")"), "the node times itself through PerfSpan (no bare autoload)")
	_check(not caps.contains("wx_look") and not caps.contains("WinterLook."), "it reads no weather look (the shader does)")
	_check(caps.contains("SHADOW_CASTING_SETTING_OFF") and caps.contains("visibility_range_end"), "caps cast no shadow and end at the reach")
	_check(caps.contains("RenderingServer.get_shader_parameter_list") and caps.contains("func _warm()"), "the shader is compiled while the world loads")
	_check(caps.contains("func _exit_tree() -> void:\n\t_cancel_job()\n\t_join()"), "its worker is joined on exit")
	_check(caps.contains("WorkerThreadPool.wait_for_task_completion(_task)"), "by waiting for it")
	_check(caps.contains("FramePacer.claim(\"snow_caps\""), "a finished cap waits for a frame of its own")
	_check(not caps.contains(".layers") and caps.contains("add_child(mi)"), "caps hang under the node on the default layer: the cover map never sees them")
	_check(not ("Snow" in SnowCoverParts.ROOTS), "and the cover map lists no snow node")
	_check(caps.contains("\"under_construction\"") and caps.contains("fire_active") and caps.contains("fire_burned") and caps.contains("is_starshade_model")
			and caps.contains("prop_is_plant") and caps.contains("\"firepit\""), "ghosts, fires, StarShades, plants and firepits get none")
	_check(_read(P_RUNTIME).contains("caps = SnowCaps.new()") and _read(P_RUNTIME).contains("caps.set_camera(cam)"), "SnowRuntime makes it and hands it the camera")
	# Nothing in core/snow sets a material overlay: the fire's char and the lens colours own that slot.
	var writers := PackedStringArray()
	re.compile("material_overlay\\s*=[^=]|\"material_overlay\"")
	var dir := DirAccess.open("res://core/snow")
	for f in dir.get_files():
		if f.ends_with(".gd") and not f.ends_with("_selftest.gd"):
			if re.search(_read("res://core/snow/" + f)) != null:
				writers.append(f)
	_check(writers.is_empty(), "nothing in core/snow writes material_overlay (%s)" % ", ".join(writers))
	var ui := _read("res://scenes/ui/terrain_options_ui.gd")
	_check(ui.contains("\"Snow depth drawn\"") and ui.contains("_snow_depth_slider.max_value = 1.0") and ui.contains("\"set_snow_depth_scale\""),
			"Settings -> Terrain has the \"Snow depth drawn\" slider, 0 to 1")


## How much a face can hold goes with how wide it is.
func _test_width() -> void:
	var beam := PackedVector3Array()
	_box(beam, Vector3(0.0, 2.0, 0.0), Vector3(4.0, 2.1, 0.1))
	var b := _most(M.build([_surf(beam)], Vector3.UP))
	_check(b.y > 0.08 and b.y < 0.16, "a beam 0.1 m wide holds about its width (%.2f m)" % b.y)
	var roof := PackedVector3Array()
	_box(roof, Vector3(0.0, 2.0, 0.0), Vector3(6.0, 2.1, 2.4))
	var r := _most(M.build([_surf(roof)], Vector3.UP))
	_check(r.x >= 0.9, "a container's roof is not held back (%.2f m)" % r.x)
	# A deck of planks 5 mm apart is one surface; the same planks half a metre apart are beams.
	var deck := PackedVector3Array()
	var slats := PackedVector3Array()
	for i in 20:
		_box(deck, Vector3(i * 0.145, 0.0, 0.0), Vector3(i * 0.145 + 0.14, 0.04, 3.0))
		_box(slats, Vector3(i * 0.64, 0.0, 0.0), Vector3(i * 0.64 + 0.14, 0.04, 3.0))
	var d := _most(M.build([_surf(deck)], Vector3.UP))
	var s := _most(M.build([_surf(slats)], Vector3.UP))
	_check(d.x >= 0.9, "a deck of planks holds snow as one floor (%.2f m)" % d.x)
	_check(s.y < 0.25, "planks half a metre apart hold a plank's worth each (%.2f m)" % s.y)
	# A rail beside a floor, half a metre lower, is still a rail.
	var both := roof.duplicate()
	_box(both, Vector3(0.0, 1.5, 2.41), Vector3(6.0, 1.6, 2.5))
	var m := _most(M.build([_surf(both)], Vector3.UP))
	_check(m.x < 0.16 and m.y >= 0.9, "a ledge beside a roof stays a ledge (%.2f and %.2f m)" % [m.x, m.y])
	var shader := FileAccess.get_file_as_string("res://core/snow/snow_cap.gdshader")
	_check(shader.contains("min(UV.x, SNM_CAP_LIFT_MAX_M)"), "the shader holds the lift to it")


## Mapped houses' roofs are wound backwards and drawn on both sides: the cap goes by their normals.
func _test_street() -> void:
	var flat := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	for shape: String in ["gabled", "hipped", "flat"]:
		var house := {"idx": 0, "points": PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]),
				"height_m": 8.0, "tags": {"building": "house", "roof:shape": shape}}
		var root := BuildingBuilder.build_buildings_node([house], flat, 2, 500.0, 0.0, null)
		for mi: MeshInstance3D in BuildingBuilder.block_meshes(root):
			var r: Array = mi.mesh.get_meta(BuildingBuilder.META_ROOF, [])
			_check(r.size() == 3 and (r[2] as PackedVector3Array).size() == (r[0] as PackedVector3Array).size(), "a %s street roof keeps its normals" % shape)
			var arrays := M.build([{"verts": r[0], "indices": r[1], "norms": r[2], "xf": Transform3D(), "min_up": M.UP_MIN}], Vector3.UP)
			var o := _open(arrays)
			var lo := Vector2(INF, INF)
			var hi := Vector2(-INF, -INF)
			for p in o.pos:
				lo = lo.min(Vector2(p.x, p.z))
				hi = hi.max(Vector2(p.x, p.z))
			_check(o.n > 0 and hi.x - lo.x > 9.8 and hi.y - lo.y > 7.8, "and holds a cap over the whole of it (%s)" % str(hi - lo))
		root.free()
	var v := _slab(-2.0, 2.0, -2.0, 2.0, 1.0)
	var down := PackedVector3Array()
	down.resize(v.size())
	down.fill(Vector3.DOWN)
	_check(M.build([{"verts": v, "xf": Transform3D(), "min_up": M.UP_MIN, "norms": down}], Vector3.UP).is_empty(), "a soffit holds none, however it is wound")
	_check(not M.build([{"verts": v, "xf": Transform3D(), "min_up": M.UP_MIN, "norms": PackedVector3Array()}], Vector3.UP).is_empty(), "with no normals the winding decides")
