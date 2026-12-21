extends SceneTree

## Offline deterministic selftest for the snow's cover map (F-051 Phase 4a): when it is made again, which
## parts count, the plain map's fill, the despeckle, the CPU twin of `snm_open`, a real structure put
## through the collector, and the files that must agree, read as text because nothing headless compiles a
## shader or draws.
##
## Run: Godot.exe.exe --headless --path . --script core/snow/snow_cover_selftest.gd
## (after --import once, so the class_names register).
##
## Carries EXPECTED_CHECKS: a Godot runtime error aborts the enclosing test function while the suite still
## prints PASS.

const EXPECTED_CHECKS := 129

const P_COVER := "res://core/snow/snow_cover.gdshaderinc"
const P_BODY := "res://core/terrain/terrain_detail_body.gdshaderinc"
const P_MAP := "res://core/snow/snow_cover_map.gd"
const NONE := SnowRaster.NONE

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


func _initialize() -> void:
	await process_frame
	_test_rule()
	_test_texels()
	_test_fill()
	_test_despeckle()
	_test_open()
	_test_parts_rule()
	_test_collect()
	_test_world_free()
	await _test_run()
	_test_files()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		printerr("FAIL: ran %d checks, expected %d" % [_checks, EXPECTED_CHECKS])
	print("snow_cover_selftest: %s (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)


# --- when it is made again ------------------------------------------------------------------------------

func _test_rule() -> void:
	var o := SnowCoverMap.origin_for(Vector2(3.0, -5.0))
	_check(o == Vector2(-128.0, -128.0), "a camera near the middle has the window round it: %s" % str(o))
	_check(SnowCoverMap.origin_for(Vector2(7.9, 0.0)) == o, "7.9 m on, the window has not moved")
	_check(SnowCoverMap.origin_for(Vector2(8.1, 0.0)) == o + Vector2(16.0, 0.0), "8.1 m on it moved one whole step")
	_check(SnowCoverMap.origin_for(Vector2(-1001.0, 505.0)) == Vector2(-1008.0 - 128.0, 512.0 - 128.0), "steps far from the origin")
	var worst := 0.0
	for i in 200:
		var p := Vector2(float(i) * 3.37 - 300.0, 200.0 - float(i) * 1.91)
		var c := SnowCoverMap.origin_for(p) + Vector2.ONE * SnowCoverMap.WINDOW_M * 0.5
		worst = maxf(worst, maxf(absf(c.x - p.x), absf(c.y - p.y)))
	_check(worst <= SnowCoverMap.SNAP_M * 0.5 + 0.001, "the camera is never over half a step from the middle (%.2f)" % worst)

	var a := {"t": 10.0, "origin": o, "sig": 7, "mode": "gpu", "snow": true}
	_check(SnowCoverMap.needs_update({}, a), "the first map is wanted")
	_check(not SnowCoverMap.needs_update(a, _with(a, {"t": 100.0})), "standing still wants none, however long")
	_check(SnowCoverMap.needs_update(a, _with(a, {"t": 11.0, "origin": o + Vector2(16.0, 0.0)})), "a step wants one")
	_check(SnowCoverMap.needs_update(a, _with(a, {"t": 11.0, "sig": 8})), "a changed structure wants one")
	_check(SnowCoverMap.needs_update(a, _with(a, {"t": 11.0, "mode": "cpu"})), "another way of making it wants one")
	_check(not SnowCoverMap.needs_update(a, _with(a, {"t": 10.3, "sig": 8})), "not twice within half a second")
	_check(SnowCoverMap.needs_update(a, _with(a, {"t": 10.5, "sig": 8})), "half a second later it is")
	_check(not SnowCoverMap.needs_update({}, _with(a, {"snow": false})), "no snow: never, not even the first")
	_check(not SnowCoverMap.needs_update(a, _with(a, {"t": 99.0, "sig": 8, "snow": false})), "no snow: not for a change")
	_check(not SnowCoverMap.needs_update({}, _with(a, {"mode": "off"})), "off: never")
	_check(SnowCoverMap.mode_for(0, true) == "off", "the lowest tier has no map")
	_check(SnowCoverMap.mode_for(1, true) == "cpu", "Medium has the plain one")
	for t in [2, 3]:
		_check(SnowCoverMap.mode_for(t, false) == "cpu", "tier %d with no compute has the plain one" % t)
		_check(SnowCoverMap.mode_for(t, true) == ("gpu" if SnowCoverMap.GPU_MAP else "cpu"), "tier %d follows GPU_MAP" % t)


func _with(d: Dictionary, over: Dictionary) -> Dictionary:
	var out := d.duplicate()
	out.merge(over, true)
	return out


# --- world and texel ----------------------------------------------------------------------------------------

func _test_texels() -> void:
	var o := Vector2(-128.0, -128.0)
	_check(SnowRaster.texel_of(-127.9, -127.9, o, 256.0, 512) == Vector2i(0, 0), "row 0, column 0 is the north-west corner")
	_check(SnowRaster.texel_of(0.1, -127.9, o, 256.0, 512) == Vector2i(256, 0), "the smallest z is row 0 (north up)")
	_check(SnowRaster.texel_of(-127.9, 127.9, o, 256.0, 512) == Vector2i(0, 511), "south is the last row")
	var off := 0
	for i in 60:
		var t := Vector2i((i * 37) % 512, (i * 101) % 512)
		var p := SnowRaster.middle_of(t, o, 256.0, 512)
		off += 0 if SnowRaster.texel_of(p.x, p.y, o, 256.0, 512) == t else 1
	_check(off == 0, "a texel's middle lands in that texel (%d missed)" % off)
	_check(SnowRaster.texel_of(200.0, 0.0, o, 256.0, 512).x >= 512, "outside is out of range")


# --- the plain map -----------------------------------------------------------------------------------------------

func _count(v: PackedFloat32Array) -> int:
	var n := 0
	for h in v:
		n += 1 if h > NONE else 0
	return n


func _test_fill() -> void:
	var r := SnowRaster.new(Vector2(-16.0, -16.0), 32.0, 64)
	_near(r.cell(), 0.5, 1e-6, "half a metre a texel")
	r.fill_poly(PackedVector2Array([Vector2(-3, -2), Vector2(3, -2), Vector2(3, 2), Vector2(-3, 2)]), 4.0)
	_check(_count(r.top) == 12 * 8, "a 6 x 4 m rectangle fills 96 texels, got %d" % _count(r.top))
	var t := SnowRaster.texel_of(0.0, 0.0, r.origin, 32.0, 64)
	_near(r.top[t.y * 64 + t.x], 4.0, 1e-6, "at its height")
	r.fill_poly(PackedVector2Array([Vector2(0, 0), Vector2(5, 0), Vector2(5, 5), Vector2(0, 5)]), 2.0)
	_near(r.top[t.y * 64 + t.x], 4.0, 1e-6, "the higher one stays where two overlap")
	var t2 := SnowRaster.texel_of(4.5, 4.5, r.origin, 32.0, 64)
	_near(r.top[t2.y * 64 + t2.x], 2.0, 1e-6, "the lower one shows where it stands alone")

	# A box turned 30 degrees: every texel is right against the box's own sides.
	var xf := Transform3D(Basis(Vector3.UP, deg_to_rad(30.0)), Vector3(1.0, 3.0, -2.0))
	var shape := SnowRaster.box_outline(xf, AABB(Vector3(-4, 0, -1.5), Vector3(8, 0.5, 3)))
	_near(float(shape[1]), 3.5, 1e-5, "a box's height is its top")
	var b := SnowRaster.new(Vector2(-16.0, -16.0), 32.0, 64)
	b.fill_poly(shape[0], float(shape[1]))
	var wrong := 0
	for row in 64:
		for col in 64:
			var m := SnowRaster.middle_of(Vector2i(col, row), b.origin, 32.0, 64)
			var l := xf.affine_inverse() * Vector3(m.x, 3.0, m.y)
			var inside := absf(l.x) <= 4.0 and absf(l.z) <= 1.5
			wrong += 0 if inside == (b.top[row * 64 + col] > NONE) else 1
	_check(wrong == 0, "a turned box: %d texels disagree with its own sides" % wrong)
	_check(absi(_count(b.top) - 96) <= 4, "and it covers 8 x 3 m (%d texels, 96 wanted)" % _count(b.top))
	var tilt := SnowRaster.box_outline(Transform3D(Basis(Vector3.RIGHT, deg_to_rad(45.0)), Vector3.ZERO), AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2)))
	_near(float(tilt[1]), sqrt(2.0), 1e-5, "a tilted box: the height of its highest corner")
	# An L, and a shape that runs off the window.
	var l_shape := SnowRaster.new(Vector2(-16.0, -16.0), 32.0, 64)
	l_shape.fill_poly(PackedVector2Array([Vector2(0, 0), Vector2(4, 0), Vector2(4, 1), Vector2(1, 1), Vector2(1, 4), Vector2(0, 4)]), 1.0)
	_check(_count(l_shape.top) == (4 + 3) * 4, "an L keeps its notch open (%d)" % _count(l_shape.top))
	var edge := SnowRaster.new(Vector2(-16.0, -16.0), 32.0, 64)
	edge.fill_poly(PackedVector2Array([Vector2(-40, -40), Vector2(40, -40), Vector2(40, 40), Vector2(-40, 40)]), 1.0)
	_check(_count(edge.top) == 64 * 64, "one bigger than the window fills it and nothing else")
	edge.fill_poly(PackedVector2Array([Vector2(0, 0), Vector2(1, 0)]), 9.0)
	edge.fill_poly(PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1)]), NAN)
	_near(edge.top[32 * 64 + 32], 1.0, 1e-6, "a line and a height that is no number draw nothing")


func _test_despeckle() -> void:
	var n := 9
	var v := PackedFloat32Array()
	v.resize(n * n)
	v.fill(NONE)
	v[1 * n + 1] = 5.0 # alone
	for r in range(4, 7):
		for c in range(4, 7):
			v[r * n + c] = 3.0 # a small roof
	for c in 9:
		v[8 * n + c] = 2.0 if c < 3 else NONE # a rail along the edge
	var out := SnowRaster.despeckle(v, n)
	_check(out[1 * n + 1] == NONE, "a lone texel goes")
	var kept := 0
	for r in range(4, 7):
		for c in range(4, 7):
			kept += 1 if out[r * n + c] == 3.0 else 0
	_check(kept == 9, "a 3 x 3 roof stays whole, corners too (%d of 9)" % kept)
	_check(out[8 * n + 0] == NONE and out[8 * n + 1] == NONE, "a line one texel wide goes")
	_check(_count(out) == 9, "nothing is added")
	v.fill(NONE)
	for k in 4:
		v[(3 + (k >> 1)) * n + 3 + (k & 1)] = 1.0
	_check(_count(SnowRaster.despeckle(v, n)) == 4, "a 2 x 2 (a metre square) stays")


# --- the reader --------------------------------------------------------------------------------------------------------

func _test_open() -> void:
	# A 12 x 12 m flat roof 5 m up in the middle of the real window.
	var r := SnowRaster.new(Vector2(-128.0, -128.0), 256.0, 512)
	r.fill_poly(PackedVector2Array([Vector2(-6, -6), Vector2(6, -6), Vector2(6, 6), Vector2(-6, 6)]), 5.0)
	var rect := Vector4(-128.0, -128.0, 1.0 / 256.0, 1.0)
	var f := func(x: float, y: float, z: float) -> float: return SnowRaster.open_share(r.top, 512, rect, Vector3(x, y, z))
	_near(f.call(0.0, 1.0, 0.0), 0.0, 1e-6, "under the roof there is no open sky")
	_near(f.call(0.0, 5.0, 0.0), 1.0, 1e-6, "on the roof there is")
	_near(f.call(0.0, 4.71, 0.0), 1.0, 1e-6, "and just under its skin (the 0.30 m)")
	_near(f.call(0.0, 4.6, 0.0), 0.0, 1e-6, "but not 0.4 m under it")
	_near(f.call(9.0, 1.0, 0.0), 1.0, 1e-6, "3 m outside is open")
	_near(f.call(6.0, 1.0, 0.0), 0.5, 0.01, "right at the eave it is half")
	_check(f.call(5.8, 1.0, 0.0) < f.call(6.2, 1.0, 0.0), "and it opens outward")
	var step := 0.0
	var last: float = f.call(4.0, 1.0, 0.3)
	for i in range(1, 80):
		var now: float = f.call(4.0 + float(i) * 0.05, 1.0, 0.3)
		step = maxf(step, absf(now - last))
		last = now
	_check(step <= 0.11, "smooth across the eave (largest 5 cm step %.3f)" % step)
	_near(f.call(0.0, 6.5, 0.0), 1.0, 1e-6, "above everything it is open")
	_near(SnowRaster.open_share(r.top, 512, Vector4(-128, -128, 1.0 / 256.0, 0.0), Vector3(0, 1, 0)), 1.0, 1e-6, "with the map off everything is open")
	_near(SnowRaster.open_share(r.top, 512, Vector4(-128, -128, 1.0 / 256.0, 2.0), Vector3(0, 1, 0)), 0.0, 1e-6, "the plain map reads the same")
	_near(f.call(500.0, 1.0, 0.0), 1.0, 1e-6, "outside the window it is open")
	# A window full of roof: it fades to open over the last tenth.
	var full := PackedFloat32Array()
	full.resize(64 * 64)
	full.fill(9.0)
	var fr := Vector4(0.0, 0.0, 1.0 / 32.0, 1.0)
	_near(SnowRaster.open_share(full, 64, fr, Vector3(16, 0, 16)), 0.0, 1e-6, "the middle of the window is certain")
	_near(SnowRaster.open_share(full, 64, fr, Vector3(1.6, 0, 16)), 0.5, 1e-4, "half way through the rim it is half")
	_near(SnowRaster.open_share(full, 64, fr, Vector3(0.01, 0, 16)), 1.0, 0.001, "at its edge the map has gone")


# --- which parts count ---------------------------------------------------------------------------------------------------

func _plan(turn: Basis, size: Vector3) -> Vector3:
	return SnowCoverParts.plan_size(Transform3D(turn, Vector3.ZERO), size)


func _test_parts_rule() -> void:
	for deg: float in [0.0, 30.0, 45.0, 90.0, 137.0]:
		var p := _plan(Basis(Vector3.UP, deg_to_rad(deg)), Vector3(6.0, 2.5, 0.1))
		_check(absf(maxf(p.x, p.z) - 6.0) < 0.001 and absf(minf(p.x, p.z) - 0.1) < 0.001, "a wall turned %.0f degrees is still 6 x 0.1 m: %s" % [deg, str(p)])
	_near(_plan(Basis(), Vector3(6.0, 2.5, 0.1)).y, 2.5, 1e-5, "and 2.5 m high")
	var lying := _plan(Basis(Vector3.RIGHT, deg_to_rad(90.0)), Vector3(2.0, 0.05, 3.0))
	_check(minf(lying.x, lying.z) < 0.06, "a sheet stood on end is thin in plan")
	var scaled := _plan(Basis().scaled(Vector3(0.0254, 0.0254, 0.0254)), Vector3(120.0, 1.0, 80.0))
	_near(scaled.x, 3.048, 0.001, "a model in inches is measured in metres")
	_check(SnowCoverParts.matters(Vector3(1.2, 0.1, 2.4)), "a 4 x 8 sheet counts")
	_check(SnowCoverParts.matters(Vector3(1.0, 0.1, 0.3)), "a metre by 0.3 counts")
	_check(not SnowCoverParts.matters(Vector3(0.9, 3.0, 0.9)), "a barrel does not")
	_check(not SnowCoverParts.matters(Vector3(9.0, 2.0, 0.2)), "a long thin wall does not")


func _slab(root: Node3D, nm: String, size: Vector3, at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	var m := BoxMesh.new()
	m.size = size
	mi.mesh = m
	root.add_child(mi)
	mi.position = at
	return mi


func _collected(u: Node, filter: bool = true, off: bool = false) -> SnowCoverParts:
	var p := SnowCoverParts.new()
	p.start(u, filter, off)
	while not p.step(50):
		pass
	return p


func _names(a: Array) -> Array:
	var out: Array = []
	for g: Node in a:
		out.append(str(g.name))
	out.sort()
	return out


func _test_collect() -> void:
	var shed := Node3D.new()
	root.add_child(shed)
	_slab(shed, "Roof", Vector3(4, 0.1, 6), Vector3(0, 3, 0))
	_slab(shed, "Wall", Vector3(0.1, 3, 6), Vector3(2, 1.5, 0))
	for i in 30:
		_slab(shed, "Bolt%d" % i, Vector3(0.05, 0.05, 0.05), Vector3(0, 3, float(i) * 0.1))
	_slab(shed, "Pane", Vector3(2, 0.1, 2), Vector3(5, 3, 0)).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_slab(shed, "Rug", Vector3(2, 0.1, 2), Vector3(0, 0, 0)).visibility_range_end = 60.0
	_slab(shed, "Hidden", Vector3(2, 0.1, 2), Vector3(0, 0, 0)).visible = false
	var p := _collected(shed)
	_check(_names(p.parts) == ["Roof"], "of a shed only the roof is needed: %s" % str(_names(p.parts)))
	_check(p.draws == 1 and p.left_draws == 32, "1 draw, 32 left out (%d, %d)" % [p.draws, p.left_draws])
	_near(p.box.end.y, 3.05, 1e-4, "its box is the kept part's")
	var all := _collected(shed, false)
	_check(all.parts.size() == 33 and all.draws == 33, "with the filter off all 33 are there (%d)" % all.parts.size())
	_check(_collected(shed).sig == p.sig, "the same structure has the same number")
	(shed.get_node("Hidden") as Node3D).visible = true
	_check(_collected(shed).sig != p.sig, "another once a piece appears")
	shed.queue_free()

	# A roof of shingles: every piece small, together a roof.
	var shingled := Node3D.new()
	root.add_child(shingled)
	for i in 36:
		_slab(shingled, "Shingle%d" % i, Vector3(0.5, 0.02, 0.5), Vector3(float(i % 6) * 0.5, 3, float(i / 6) * 0.5))
	_slab(shingled, "Post", Vector3(0.1, 3, 0.1), Vector3.ZERO)
	var s := _collected(shingled)
	_check(s.parts.size() == 36, "a roof made of small pieces is taken whole, its post not (%d)" % s.parts.size())
	shingled.queue_free()

	# A model with a mesh for far away, a rack whose shade is a stand-in of its own, and houses with their
	# shadows switched off.
	var far := Node3D.new()
	root.add_child(far)
	_slab(far, "Mesh", Vector3(2, 2, 2), Vector3.ZERO).visibility_range_end = 40.0
	var fm := _slab(far, "MeshFar", Vector3(2, 2, 2), Vector3.ZERO)
	fm.visibility_range_begin = 40.0
	fm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var fp := _collected(far)
	_check(fp.parts.is_empty() and _names(fp.stands) == ["MeshFar"], "the far mesh stands in for the near one")
	far.queue_free()
	var rack := Node3D.new()
	root.add_child(rack)
	var full := _slab(rack, "RackMesh", Vector3(4, 3, 4), Vector3.ZERO)
	full.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	full.set_meta("_shadow_full", true)
	_slab(rack, "Proxy", Vector3(4, 0.1, 4), Vector3.ZERO).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	_check(_names(_collected(rack).parts) == ["RackMesh"], "a rack is its own mesh, not its shadow's (no camera draws that one)")
	rack.queue_free()
	var house := Node3D.new()
	root.add_child(house)
	for nm: String in ["Mesh", "WindowGlass"]:
		_slab(house, nm, Vector3(8, 5, 8), Vector3.ZERO).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_check(_collected(house).parts.is_empty(), "with no shadow a mesh is taken for glass")
	_check(_names(_collected(house, true, true).parts) == ["Mesh"], "unless the houses' shadows are switched off: then its name tells")
	house.queue_free()

	var terrain := Node3D.new()
	for nm: String in ["PlacedProps", "Vegetation", "Ground", "Buildings"]:
		var c := Node3D.new()
		c.name = nm
		c.add_child(Node3D.new())
		terrain.add_child(c)
	var roots: Array = []
	for e: Array in SnowCoverParts.units(terrain):
		roots.append(e[1])
	_check(roots == ["PlacedProps", "Buildings"], "structures only: no plants, no ground (%s)" % str(roots))
	terrain.free()


## The node in a tree with no world and no renderer: nothing made, nothing left behind.
func _test_world_free() -> void:
	var m := SnowCoverMap.new()
	var fake := Node.new()
	m.setup(fake, fake, null)
	root.add_child(m)
	m._process(1.0)
	var st := m.state()
	_check(st["mode"] == "off" and int(st["renders"]) == 0 and (st["rect"] as Vector4).w == 0.0, "headless it stays off")
	_check(m.top_at(0.0, 0.0) == NONE and m.open_at(Vector3.ZERO) == 1.0, "and everything is open")
	_check(m.settled() and m.viewport() == null, "with nothing waiting and no viewport made")
	# The worker's own sum, by hand.
	var job := {"origin": Vector2(-128.0, -128.0), "shapes": [[PackedVector2Array([Vector2(-6, -6), Vector2(6, -6), Vector2(6, 6), Vector2(-6, 6)]), 5.0]]}
	SnowCoverMap._raster(job)
	var img: Image = job["image"]
	_check(img.get_size() == Vector2i(SnowCoverMap.PX, SnowCoverMap.PX) and img.get_format() == Image.FORMAT_RF, "the plain map is one channel of floats")
	_near(img.get_pixel(256, 256).r, 5.0, 1e-6, "the roof is in its middle")
	_near(img.get_pixel(20, 20).r, NONE, 1e-6, "and nothing in its corner")
	m.free()
	fake.free()


class FakeLoader extends Node:
	var load_completed := true
	var _buildings_built_sig := "a"
	var _camp_area_runtime: Node = null
	var houses: Array = []
	var records := {}
	func get_osm_buildings() -> Array: return houses
	func is_building_replaced(_i: int) -> bool: return false
	func get_building_style_for(_d: Dictionary) -> Dictionary: return {}
	func get_street_style() -> String: return "auto"
	func ground_height_at(_x: float, _z: float) -> float: return 10.0
	func prop_is_plant(m: String) -> bool: return m == "tree"
	func get_prop_record(id: String) -> Dictionary: return records.get(id, {})


class FakeMain extends Node3D:
	var graphics_quality := 2
	var depth := 0.3
	func get_snow_amount() -> float: return depth
	func get_snow_depth_m() -> float: return depth
	func get_building_shadows_enabled() -> bool: return true


class FakeProp extends Node3D:
	var prop_id := ""
	var model_id := "shed"


class FakeStudy extends Node:
	var on := true
	func is_running() -> bool: return on


func _spin(m: SnowCoverMap, frames: int, dt: float = 0.3) -> void:
	for i in frames:
		m._process(dt)
		await process_frame


func _on_layer(n: Node) -> int:
	var c := 0
	for g: Node in n.find_children("*", "GeometryInstance3D", true, false):
		c += 1 if ((g as GeometryInstance3D).layers & SnowCoverMap.LAYER) != 0 else 0
	return c


## The whole tick with a pretend map: the plain way to its end, the drawn way up to the drawing.
func _test_run() -> void:
	var main := FakeMain.new()
	root.add_child(main)
	var terrain := Node3D.new()
	terrain.name = "Terrain"
	main.add_child(terrain)
	var props := Node3D.new()
	props.name = "PlacedProps"
	terrain.add_child(props)
	var shed := FakeProp.new()
	shed.prop_id = "s"
	props.add_child(shed)
	_slab(shed, "Roof", Vector3(6, 0.2, 6), Vector3(0, 13, 0))
	_slab(shed, "Post", Vector3(0.1, 3, 0.1), Vector3(2, 11.5, 0))
	var tree := FakeProp.new()
	tree.model_id = "tree"
	props.add_child(tree)
	_slab(tree, "Crown", Vector3(4, 4, 4), Vector3(20, 14, 0))
	var bed := FakeProp.new()
	bed.prop_id = "bed"
	props.add_child(bed)
	_slab(bed, "Bed", Vector3(2, 1, 2), Vector3(0, 10, 0))
	var loader := FakeLoader.new()
	loader.records = {"bed": {"house_module": "hf_bed"}}
	loader.houses = [{"idx": 0, "points": PackedVector2Array([Vector2(30, 30), Vector2(42, 30), Vector2(42, 38), Vector2(30, 38)]), "tags": {}, "kind": "house", "type": "house", "height_m": 6.0}]
	main.add_child(loader)
	var cam := Camera3D.new()
	main.add_child(cam)
	cam.current = true
	var m := SnowCoverMap.new()
	m.setup(loader, main, null)
	main.add_child(m)
	m._headless = false
	m.mode_override = "cpu"
	await _spin(m, 40)
	var st := m.state()
	_check(st["mode"] == "cpu" and (st["rect"] as Vector4).w == 2.0 and int(st["renders"]) == 1, "the plain map is made once: %s" % str(st))
	_near(m.top_at(0.0, 0.0), 13.1, 1e-3, "the shed's roof is in it")
	_check(m.top_at(20.0, 0.0) == NONE, "the tree is not")
	_check(m.top_at(36.0, 34.0) > 12.0, "the mapped house is (%.1f)" % m.top_at(36.0, 34.0))
	_near(m.open_at(Vector3(0, 10, 0)), 0.0, 1e-5, "no open sky under the shed")
	_check(_on_layer(terrain) == 0, "and it takes no layer")
	await _spin(m, 20)
	_check(int(m.state()["renders"]) == 1, "standing still makes no more")
	cam.position.x = 7.0
	await _spin(m, 20)
	_check(int(m.state()["renders"]) == 1, "nor does a step of 7 m")
	cam.position.x = 17.0
	await create_timer(0.55).timeout
	await _spin(m, 20)
	_check(int(m.state()["renders"]) == 2 and is_equal_approx((m.state()["origin"] as Vector2).x, -112.0), "17 m does, and the window has moved")
	shed.position.x = 5.0
	for i in 60:
		shed.position.x = 5.0 + float(i) * 0.001
		await _spin(m, 1)
		await create_timer(0.02).timeout
	_check(m.top_at(0.0, 0.0) == NONE and m.top_at(5.0, 0.0) == NONE, "while the shed is being moved it is no cover")
	await create_timer(1.0).timeout
	await _spin(m, 30)
	_check(m.top_at(-2.0, 0.0) == NONE and m.top_at(7.5, 0.0) > NONE, "once it stands it is where it stands")

	# The drawn way: only what it does before the graphics card is asked.
	m.mode_override = "gpu"
	await _spin(m, 20)
	st = m.state()
	_check(st["mode"] == "gpu" and _on_layer(terrain) == 1 and int(st["parts"]) == 1, "only the roof goes on the layer (%d)" % _on_layer(terrain))
	_check((shed.get_node("Roof") as MeshInstance3D).layers == (1 | SnowCoverMap.LAYER), "beside its own")
	_check(m.viewport() != null and m.viewport().render_target_update_mode != SubViewport.UPDATE_ALWAYS, "the viewport is a bare one that does not run by itself")
	var study := FakeStudy.new()
	study.add_to_group(SnowCoverMap.STUDY_GROUP)
	root.add_child(study)
	main.depth = 0.0
	await _spin(m, 10)
	_check(_on_layer(terrain) == 1, "while a sun study runs no layer is touched")
	study.on = false
	await _spin(m, 10)
	st = m.state()
	_check(st["mode"] == "off" and _on_layer(terrain) == 0 and (st["rect"] as Vector4).w == 0.0 and int(st["units"]) == 0, "with no snow every layer is put back and nothing is published")
	study.free()
	main.depth = 0.3
	await _spin(m, 20)
	_check(_on_layer(terrain) == 1, "snow again: on the layer again")
	main.remove_child(m)
	_check(_on_layer(terrain) == 0, "leaving the scene puts the layers back")
	m.free()
	main.free()
	await process_frame


# --- the files --------------------------------------------------------------------------------------------------------------

func _files(dir: String, ends: Array, out: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.get_extension() in ends:
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		if not d.begins_with("."):
			_files(dir.path_join(d), ends, out)


func _float_of(src: String, nm: String) -> float:
	var rx := RegEx.create_from_string("const float %s = ([0-9.]+);" % nm)
	var hit := rx.search(src)
	return float(hit.get_string(1)) if hit != null else NAN


func _test_files() -> void:
	var inc := _read(P_COVER)
	_near(_float_of(inc, "SNM_COVER_LIFT_M"), SnowRaster.LIFT_M, 1e-6, "the shader's lift is the twin's")
	_near(_float_of(inc, "SNM_COVER_FADE"), SnowRaster.FADE, 1e-6, "and its fade")
	var code := ""
	for line in inc.split("\n"):
		code += line.get_slice("//", 0) + "\n"
	for word: String in ["TIME", "dFdx", "dFdy", "fwidth", "instance uniform", "discard"]:
		_check(not code.contains(word), "the include has no %s" % word)
	var stray: Array = []
	var rx := RegEx.create_from_string("\\b(float|vec2|vec3|vec4|int|ivec2|bool)\\s+([A-Za-z_][A-Za-z0-9_]*)")
	for hit in rx.search_all(code):
		var nm := hit.get_string(2)
		if not (nm.begins_with("snm_") or nm.begins_with("SNM_") or nm.begins_with("snow_cover_")):
			stray.append(nm)
	_check(stray.is_empty(), "every name in it starts snm_ (%s)" % str(stray))
	var body := _read(P_BODY)
	_check(body.count("#include \"%s\"" % P_COVER) == 1, "the ground includes it once")
	var factor := "cover *= mix(1.0, snm_open(v_world_pos), step(0.5, snow_map_receive));"
	_check(body.count(factor) == 1 and body.count("snm_open(") == 1, "and takes one factor from it")
	_check(body.find(factor) < body.find("col = mix(col, pack_col, cover);") and body.find(factor) > body.find("cover = clamp(snm_op"), "after the look, before the paint")
	_check(body.find("snow_map.gdshaderinc") < body.find("snow_cover.gdshaderinc"), "after the switch it uses is declared")
	var walls := _read("res://core/terrain/building_roof.gdshader") + _read("res://core/terrain/building_wall.gdshader")
	_check(not walls.contains("snm_open"), "the street's own roofs and walls do not read it")
	var proj := _read("res://project.godot")
	_check(proj.contains("snow_cover_tex={\n\"type\": \"sampler2D\",\n\"value\": \"\"\n}"), "the map is declared")
	_check(proj.contains("snow_cover_rect={\n\"type\": \"vec4\",\n\"value\": Vector4(0, 0, 1, 0)\n}"), "and its place, off")

	# The two layers are nobody else's. Layers are written as 1 << n here.
	var scripts: Array = []
	for d: String in ["res://core", "res://gameplay", "res://scenes", "res://vegetation", "res://system_graph", "res://power_system"]:
		_files(d, ["gd"], scripts)
	var ours := ["snow_cover_map.gd", "snow_cover_selftest.gd"]
	var clash: Array = []
	var lx := RegEx.create_from_string("(?i)(layer|mask|bit)[^\\n]*1 << (14|24)\\b")
	for f: String in scripts:
		if not (f.get_file() in ours) and lx.search(_read(f)) != null:
			clash.append(f.get_file())
	_check(clash.is_empty(), "render layers 1 << 14 and 1 << 24 are the cover map's alone (%s)" % str(clash))
	_check(SnowCoverMap.LAYER != SolarAccessCasters.SURFACE and SnowCoverMap.LAYER != SolarAccessCasters.CASTER, "not the sun study's")
	_check(SnowCoverMap.STAND_LAYER > 0xFFFFF, "the stand-ins' layer is past what a camera draws by itself")
	var src := _read(P_MAP)
	_check(src.contains("FramePacer.claim(\"snow_cover\", _waited)"), "a new map takes its turn")
	_check(src.contains("UPDATE_ONCE") and src.contains("UPDATE_DISABLED"), "drawn once, then asleep")
	_check(not src.contains("SubViewportContainer.new"), "in a bare viewport")
	# Look only: nothing that counts reads it.
	var readers: Array = []
	for f: String in scripts:
		if not f.contains("/snow/") and (_read(f).contains("SnowCoverMap") or _read(f).contains("snow_cover_tex") or _read(f).contains("snow_cover_rect")):
			readers.append(f.get_file())
	_check(readers.is_empty(), "no script outside core/snow reads the map (%s)" % str(readers))
