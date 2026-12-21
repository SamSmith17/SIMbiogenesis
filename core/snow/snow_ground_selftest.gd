extends SceneTree

## Offline deterministic selftest for the snow skin (F-051 Phase 3): the pure half (SnowGround: the window's
## place, the lift, the drawn ground read on its mesh's own triangles and over edited tiles, the mask, a whole
## window) and the files that must agree, read as text because nothing headless compiles a shader or draws.
##
## Run: Godot.exe.exe --headless --path . --script core/snow/snow_ground_selftest.gd
## (after --import once, so the class_names register).
##
## Carries EXPECTED_CHECKS: a Godot runtime error aborts the enclosing test function while the suite still
## prints PASS.

const EXPECTED_CHECKS := 205

const P_BODY := "res://core/snow/snow_skin_body.gdshaderinc"
const P_TERRAIN := "res://core/terrain/terrain_detail_body.gdshaderinc"
const P_MAP := "res://core/snow/snow_map.gdshaderinc"
const P_SKIN := "res://core/snow/snow_skin.gd"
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
	_test_rule()
	_test_triangles()
	_test_drawn()
	_test_mask()
	_test_build()
	_test_node()
	_test_files()
	_test_drift()
	_test_bank()
	_test_drift_files()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		printerr("FAIL: ran %d checks, expected %d" % [_checks, EXPECTED_CHECKS])
	print("snow_ground_selftest: %s (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)


# --- the window's place, the lift, when it is made again ----------------------------------------------------

func _test_rule() -> void:
	_check(G.origin_for(Vector2(5.0, 5.0)) == Vector2(-120.0, -120.0), "a camera near the origin: the window's corner is (-120, -120)")
	_check(G.origin_for(Vector2(7.0, -7.0)) == Vector2(-108.0, -132.0), "it moves in whole 12 m steps")
	var o := G.origin_for(Vector2(431.7, -1290.2))
	_check(G.origin_for(o + Vector2.ONE * G.SPAN_M * 0.5) == o, "placing it again from its own middle changes nothing")
	_check(is_equal_approx(fmod(absf(o.x), G.STEP_M), 0.0) and is_equal_approx(fmod(absf(o.y), G.STEP_M), 0.0)
			and is_equal_approx(fmod(G.SNAP_M, G.STEP_M), 0.0), "its vertices stay on the edit tiles' samples")
	_check(G.STEP_M == TerrainEditTiles.CELL_M and G.TILE_CELLS == TerrainEditTiles.TILE_CELLS, "which are the tiles' own size")
	_check(is_equal_approx(float(G.CELLS) * G.STEP_M, G.SPAN_M) and is_equal_approx(float(G.CLEAR_PX) * G.CLEAR_M, G.SPAN_M), "mesh and mask span the window")

	_near(G.lift_m(0.0), 0.0, 1e-9, "no snow, no lift")
	_near(G.lift_m(0.3), 0.3, 1e-9, "under half a metre the lift is the depth")
	_near(G.lift_m(0.5 + 1e-6), G.lift_m(0.5), 1e-5, "no step at half a metre")
	_near(G.lift_m(1.1), 0.5 + 0.4 * (1.0 - exp(-1.0)), 1e-6, "1.1 m of snow by hand")
	var rising := true
	var last := -1.0
	for k in 500:
		var v := G.lift_m(float(k) * 0.01)
		rising = rising and v > last - 1e-9
		last = v
	_check(rising, "the lift never falls as the snow deepens")
	_check(G.lift_m(50.0) <= G.LIFT_MAX_M and G.lift_m(50.0) > G.LIFT_MAX_M - 0.01, "and levels off at 0.9 m")
	_check(G.alt_fade(0.0) == 1.0 and G.alt_fade(G.ALT_TO_M) == 0.0 and G.alt_fade(110.0) > 0.0 and G.alt_fade(110.0) < 1.0, "whole near the ground, gone from 140 m up")

	var a := {"t": 10.0, "origin": Vector2.ZERO, "sig": 1, "on": true}
	_check(not G.needs_update({}, {"t": 0.0, "origin": Vector2.ZERO, "sig": 1, "on": false}), "no snow: no window")
	_check(G.needs_update({}, a), "the first one is made")
	_check(not G.needs_update(a, {"t": 10.2, "origin": Vector2(12.0, 0.0), "sig": 1, "on": true}), "not twice inside half a second")
	_check(G.needs_update(a, {"t": 11.0, "origin": Vector2(12.0, 0.0), "sig": 1, "on": true}), "a step of the camera makes one")
	_check(not G.needs_update(a, {"t": 99.0, "origin": Vector2.ZERO, "sig": 1, "on": true}), "standing still makes none")
	_check(G.needs_update(a, {"t": 11.0, "origin": Vector2.ZERO, "sig": 2, "on": true}), "changed ground makes one")
	var keys := G.tile_keys(Vector2(-120.0, -120.0))
	_check(keys.size() == 16 and keys.has(Vector2i(-2, -2)) and keys.has(Vector2i(1, 1)), "the tiles a window touches (%d)" % keys.size())


# --- the mesh's own triangles ------------------------------------------------------------------------------------

## The same height from the three corners' plane, worked out another way.
func _plane_height(grid: PackedFloat32Array, res: int, extent: float, x: float, z: float) -> float:
	var cell := extent / float(res - 1)
	var half := extent * 0.5
	var i := clampi(int((x + half) / cell), 0, res - 2)
	var j := clampi(int((z + half) / cell), 0, res - 2)
	var p00 := Vector3(-half + float(i) * cell, grid[j * res + i], -half + float(j) * cell)
	var p10 := Vector3(p00.x + cell, grid[j * res + i + 1], p00.z)
	var p01 := Vector3(p00.x, grid[(j + 1) * res + i], p00.z + cell)
	var p11 := Vector3(p00.x + cell, grid[(j + 1) * res + i + 1], p00.z + cell)
	var upper := (x - p00.x) + (z - p00.z) <= cell
	var pl := Plane(p00, p10, p01) if upper else Plane(p10, p11, p01)
	var hit: Variant = pl.intersects_ray(Vector3(x, 10000.0, z), Vector3.DOWN)
	return (hit as Vector3).y if hit != null else NAN


func _test_triangles() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 51
	var res := 9
	var grid := PackedFloat32Array()
	for k in res * res:
		grid.append(rng.randf_range(-20.0, 20.0))
	var worst := 0.0
	for k in 200:
		var x := rng.randf_range(-39.9, 39.9)
		var z := rng.randf_range(-39.9, 39.9)
		worst = maxf(worst, absf(G.grid_height(grid, res, 80.0, x, z) - _plane_height(grid, res, 80.0, x, z)))
	_check(worst < 2e-3, "200 points lie on their triangle's plane (worst %.5f m)" % worst)
	_near(G.grid_height(grid, res, 80.0, -40.0, -40.0), grid[0], 1e-5, "a corner is its own value")
	_near(G.grid_height(grid, res, 80.0, 40.0, 40.0), grid[res * res - 1], 1e-5, "the last corner too")
	# One twisted square: three corners at 0, the fourth at 4.
	var twist := PackedFloat32Array([0.0, 0.0, 0.0, 4.0])
	_near(G.grid_height(twist, 2, 10.0, 0.0, 0.0), 0.0, 1e-6, "the middle of a twisted square is on the diagonal (bilinear says 1)")
	_near(G.grid_height(twist, 2, 10.0, 2.5, 2.5), 2.0, 1e-6, "three quarters across it, on the second triangle")
	_near(G.grid_height(twist, 2, 10.0, -2.5, -2.5), 0.0, 1e-6, "one quarter across it, on the first")
	_check(is_nan(G.grid_height(twist, 2, 10.0, 5.1, 0.0)), "outside the grid there is no height")
	_check(is_nan(G.grid_height(PackedFloat32Array(), 0, 10.0, 0.0, 0.0)), "nor with no grid")


# --- the ground as drawn --------------------------------------------------------------------------------------------

func _flat(res: int, v: float) -> PackedFloat32Array:
	var g := PackedFloat32Array()
	g.resize(res * res)
	g.fill(v)
	return g


func _test_drawn() -> void:
	var center := 100.0
	var coarse := {"grid": _flat(3, center + 9.0), "res": 3, "extent_m": 4000.0}
	var inp := {"center": center, "coarse": coarse, "detail": {"grid": _flat(5, center + 3.0), "res": 5, "extent_m": 400.0}}
	_near(G.drawn_height(inp, 10.0, -20.0), 3.0, 1e-5, "inside the hi-res patch: its grid, less the centre")
	_near(G.drawn_height(inp, 900.0, 0.0), 9.0, 1e-5, "outside it: the whole map's grid")
	_near(G.drawn_height(inp, 5000.0, 5000.0), 9.0, 1e-5, "past the map's edge: its edge")
	_near(G.drawn_height({"center": center, "coarse": coarse}, 10.0, -20.0), 9.0, 1e-5, "with no hi-res patch: the whole map's grid")

	# An edited tile over ground sunk 60 m under it.
	var arr := PackedFloat32Array()
	arr.resize(G.TILE_EDGE * G.TILE_EDGE)
	arr[4 * G.TILE_EDGE + 4] = 2.0
	arr[4 * G.TILE_EDGE + G.TILE_CELLS] = 1.5
	var base := func(x: float, _z: float) -> float: return 5.0 + 0.1 * x
	var sunk := {"center": center, "coarse": coarse, "tiles": {Vector2i(0, 0): arr}, "base": base,
			"detail": {"grid": _flat(5, center + 5.0 - 60.0), "res": 5, "extent_m": 400.0}}
	_near(G.drawn_height(sunk, 6.0, 6.0), 5.6 + 2.0, 1e-3, "on a tile's sample: the footing plus its delta, to a millimetre")
	_near(G.drawn_height(sunk, 6.75, 6.0), 5.675 + 1.0, 1e-3, "between two samples: half way")
	var never := true
	for k in 60:
		never = never and G.drawn_height(sunk, 1.0 + float(k) * 1.5, 30.0) > -1.0
	_check(never, "over a sunk square the skin never takes the sunk height")
	_near(G.drawn_height(sunk, 96.0, 6.0), 5.0 + 9.6 + 1.5, 1e-3, "a sample on the tile's far edge belongs to it")
	_near(G.drawn_height(sunk, 150.0, 150.0), -55.0, 1e-4, "where no tile is drawn: the grid")
	var high := sunk.duplicate()
	high["detail"] = {"grid": _flat(5, center + 20.0), "res": 5, "extent_m": 400.0}
	_near(G.drawn_height(high, 6.0, 6.0), 20.0, 1e-5, "the higher of the grid and the tile is what shows")
	var no_base := sunk.duplicate()
	no_base.erase("base")
	_near(G.drawn_height(no_base, 6.0, 6.0), -55.0, 1e-4, "a tile with no footing to stand on is left out")
	_check(is_nan(G.tile_surface(inp, 6.0, 6.0)) and is_nan(G.tile_surface(sunk, -3.0, 6.0)), "no tile: no tile surface")


# --- the mask -------------------------------------------------------------------------------------------------------

func _square(at: Vector2, half: float, turn_deg: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for c: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		out.append(at + (c * half).rotated(deg_to_rad(turn_deg)))
	return out


func _test_mask() -> void:
	var o := Vector2(-120.0, -120.0)
	var at := Vector2(10.0, 20.0)
	var house := _square(at, 5.0, 30.0)
	var road := PackedVector2Array([Vector2(-100.0, -62.0), Vector2(100.0, -62.0), Vector2(100.0, -58.0), Vector2(-100.0, -58.0)])
	var crowns := PackedFloat32Array([-50.0, 50.0, 3.0])
	var mask := G.build_clear({"blocked": [house], "ploughed": [road], "crowns": crowns}, o)
	_check(mask.size() == G.CLEAR_PX * G.CLEAR_PX * 2, "two bytes a texel")
	_near(G.allowed_at(mask, o, at.x, at.y), 0.0, 1e-6, "no snow skin in the middle of a house")
	var inside := 0.0
	var outside := 1.0
	for k in 4:
		var n := Vector2.RIGHT.rotated(deg_to_rad(30.0 + 90.0 * float(k)))
		var p_in := at + n * 4.4
		var p_out := at + n * 5.6
		inside = maxf(inside, G.allowed_at(mask, o, p_in.x, p_in.y))
		outside = minf(outside, G.allowed_at(mask, o, p_out.x, p_out.y))
	_near(inside, 0.0, 1e-6, "nor a texel inside each wall of a turned house")
	_near(outside, 1.0, 1e-6, "a texel outside each wall it is whole")
	var zero := 0
	for k in G.CLEAR_PX * G.CLEAR_PX:
		zero += 1 if mask[k * 2] == 0 else 0
	_check(absi(zero - 400) <= 20, "the house's 100 square metres are 400 texels (%d)" % zero)
	_near(G.allowed_at(mask, o, 0.0, -60.0), G.PLOUGHED, 0.005, "a road keeps a thin skin")
	_near(G.allowed_at(mask, o, 0.0, -57.7), 1.0, 1e-6, "beside the road it is whole")
	_near(G.allowed_at(mask, o, -50.0, 50.0, 1), G.EVERGREEN, 0.005, "under an evergreen less snow reaches the ground")
	_near(G.allowed_at(mask, o, -50.0, 50.0, 0), 1.0, 1e-6, "but the skin is allowed there")
	_near(G.allowed_at(mask, o, -50.0, 54.0, 1), 1.0, 1e-6, "a metre past the crown the sky is open")
	_near(G.allowed_at(mask, o, 500.0, 0.0), 1.0, 1e-6, "outside the window nothing is said")
	# A house standing on the road: the house wins. One outside the window touches nothing; one across its
	# edge fills only what is inside.
	var m2 := G.build_clear({"blocked": [_square(Vector2(0.0, -60.0), 1.0, 0.0), _square(Vector2(400.0, 0.0), 5.0, 0.0),
			_square(Vector2(120.0, 0.0), 5.0, 0.0)], "ploughed": [road]}, o)
	_near(G.allowed_at(m2, o, 0.0, -60.0), 0.0, 1e-6, "a house on a road is a house")
	_near(G.allowed_at(m2, o, 119.7, 0.0), 0.0, 1e-6, "a house across the window's edge: its inside part")
	var touched := 0
	for k in G.CLEAR_PX * G.CLEAR_PX:
		touched += 1 if m2[k * 2] == 0 else 0
	_check(absi(touched - (16 + 200)) <= 14, "and nothing else (%d texels)" % touched)
	var empty := G.build_clear({}, o)
	_check(empty.count(255) == empty.size(), "nothing standing: snow may lie everywhere")


# --- a whole window ---------------------------------------------------------------------------------------------------

func _test_build() -> void:
	var center := 40.0
	var res := 5
	var slope := PackedFloat32Array()
	for j in res:
		for i in res:
			slope.append(center + 0.1 * (-200.0 + float(i) * 100.0))
	var house := _square(Vector2(30.0, 30.0), 10.0, 0.0)
	var inp := {"center": center, "coarse": {"grid": _flat(3, center), "res": 3, "extent_m": 4000.0},
			"detail": {"grid": slope, "res": res, "extent_m": 400.0}, "blocked": [house]}
	var o := G.origin_for(Vector2.ZERO)
	var t0 := Time.get_ticks_msec()
	var out := G.build(inp, o)
	print("snow_ground_selftest: one window worked out in %d ms" % (Time.get_ticks_msec() - t0))
	var ground: PackedFloat32Array = out["ground"]
	_check(ground.size() == G.VERTS * G.VERTS * 4 and (out["clear"] as PackedByteArray).size() == G.CLEAR_PX * G.CLEAR_PX * 2, "a window's two tables have their sizes")
	_check(out["origin"] == o, "and its place")
	_near(G.ground_at(ground, o, 0.0, 0.0), 0.0, 1e-4, "the ground under the middle vertex")
	_near(G.ground_at(ground, o, 30.0, -45.0), 3.0, 1e-4, "and 30 m up the slope")
	_check(is_nan(G.ground_at(ground, o, 121.0, 0.0)), "outside the window no ground is kept")
	_near(float(out["y_min"]), -12.0, 1e-3, "its lowest ground")
	_near(float(out["y_max"]), 12.0, 1e-3, "its highest")
	var mid := (80 * G.VERTS + 80) * 4
	var n := Vector3(-0.1, 1.0, 0.0).normalized()
	_near(ground[mid + 2], n.x, 1e-4, "the ground normal leans down the slope")
	_near(ground[mid + 3], 0.0, 1e-5, "and not across it")
	_near(ground[mid + 1], 1.0, 1e-6, "open ground: all the snow")
	var in_house := (100 * G.VERTS + 100) * 4
	_near(ground[in_house + 1], 0.0, 1e-6, "a vertex inside the house: none")
	var on_wall := ground[(100 * G.VERTS + 107) * 4 + 1]
	_check(on_wall > 0.2 and on_wall < 0.8, "the vertex at the wall: part of it (%.2f)" % on_wall)
	var past := ground[((100 * G.VERTS) + int((43.0 + 120.0) / G.STEP_M)) * 4 + 1]
	_near(past, 1.0, 1e-6, "3 m outside the wall it is whole again")
	_check(G.build(inp, o).hash() == out.hash(), "the same window twice is the same")
	_check(G.build(inp, o, func() -> bool: return true).is_empty(), "a build told to stop gives nothing")

	var arrays := G.mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	_check(verts.size() == G.VERTS * G.VERTS and idx.size() == G.CELLS * G.CELLS * 6, "the mesh: 161 x 161 vertices, two triangles a square")
	var up := true
	var in_range := true
	for k in range(0, idx.size(), 3):
		in_range = in_range and idx[k] < verts.size() and idx[k + 1] < verts.size() and idx[k + 2] < verts.size()
		if k < 600:
			up = up and (verts[idx[k + 1]] - verts[idx[k]]).cross(verts[idx[k + 2]] - verts[idx[k]]).y < 0.0
	_check(in_range, "every index names a vertex")
	_check(up, "wound so its upper side is the front (clockwise from above)")
	_check(verts[verts.size() - 1] == Vector3(G.SPAN_M, 0.0, G.SPAN_M), "and spans the window")


# --- the node, with nothing to draw on ----------------------------------------------------------------------------

func _test_node() -> void:
	var skin := SnowSkin.new()
	root.add_child(skin)
	var st := skin.state()
	_check(not bool(st["on"]) and int(st["builds"]) == 0 and (st["rect"] as Vector4).w == 0.0, "headless the skin is off and publishes nothing")
	_check(skin.mesh_instance() == null and skin.get_child_count() == 0, "no snow, no mesh")
	_check(skin.settled() and skin.ground().is_empty(), "and nothing waits")
	skin.free()


# --- the files that must agree -------------------------------------------------------------------------------------

func _const_of(code: String, name: String) -> float:
	var rx := RegEx.create_from_string("const (?:float|int) %s = ([-0-9.]+);" % name)
	var m := rx.search(code)
	return float(m.get_string(1)) if m != null else NAN


func _params(code: String, ret: String, name: String) -> int:
	var rx := RegEx.create_from_string("(?m)^%s %s\\(([^)]*)\\)" % [ret, name])
	var m := rx.search(code)
	if m == null:
		return -1
	return 0 if m.get_string(1).strip_edges() == "" else m.get_string(1).split(",").size()


func _files(dir: String, exts: Array, out: Array) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f in d.get_files():
		if f.get_extension() in exts:
			out.append(dir.path_join(f))
	for sub in d.get_directories():
		if not sub.begins_with("."):
			_files(dir.path_join(sub), exts, out)


func _test_files() -> void:
	var body := _code(P_BODY)
	# The constants the shader mirrors.
	var pairs := {"SSK_STEP_M": G.STEP_M, "SSK_SPAN_M": G.SPAN_M, "SSK_VERTS": float(G.VERTS), "SSK_BLOCK_AT": G.BLOCK_AT,
			"SSK_LIFT_KNEE_M": G.LIFT_KNEE_M, "SSK_LIFT_MORE_M": G.LIFT_MORE_M, "SSK_LIFT_FALL_M": G.LIFT_FALL_M,
			"SSK_LIFT_MAX_M": G.LIFT_MAX_M, "SSK_PREVIEW_MAX_M": G.PREVIEW_MAX_M, "SSK_MIN_T_M": G.MIN_T_M,
			"SSK_THIN_FROM_M": G.THIN_FROM_M, "SSK_THIN_TO_M": G.THIN_TO_M, "SSK_SLOPE_FROM": G.SLOPE_FROM,
			"SSK_SLOPE_TO": G.SLOPE_TO, "SSK_HOLD_BAND": G.HOLD_BAND,
			"SSK_RIM_FROM_M": G.RIM_FROM_M, "SSK_RIM_TO_M": G.RIM_TO_M, "SSK_EDGE_M": G.EDGE_M,
			"SSK_EYE_NEAR_M": G.EYE_NEAR_M, "SSK_EYE_FAR_M": G.EYE_FAR_M, "SSK_EYE_UNDER_M": G.EYE_UNDER_M}
	for name: String in pairs:
		_near(_const_of(body, name), float(pairs[name]), 1e-6, "the shader's %s" % name)
	_check(G.RIM_TO_M + G.SNAP_M * 0.5 + G.EDGE_M <= G.SPAN_M * 0.5, "the rim round the eye ends inside the window, a half step and the edge fade to spare")
	_check(G.THIN_TO_M >= 0.25 and G.PREVIEW_MAX_M >= G.THIN_TO_M, "the skin starts where the ground's snow hides the ground")

	# What a shader here may not do.
	_check(not body.contains("CAMERA_POSITION_WORLD"), "the eye is a uniform, never the camera drawing")
	_check(not RegEx.create_from_string("\\bTIME\\b").search(body), "no TIME")
	_check(not body.contains("instance uniform"), "no instance uniforms")
	_check(not RegEx.create_from_string("\\b(dFdx|dFdy|fwidth)\\b").search(body), "no derivatives")
	var frag := body.substr(body.find("void fragment()"))
	_check(not RegEx.create_from_string("\\breturn\\b").search(frag), "fragment() never returns")
	_check(frag.contains("soi_clip_fragment(v_world_pos);") and frag.contains("discard;"), "it is cut by the sphere of influence, and leaves out what is not skin")
	_check(body.contains("texelFetch(snow_ground_tex") and body.contains("snow_skin_rect") and body.contains("snow_clear_tex"), "it reads the window's three globals")

	# Its snow is the ground's: the same files in the same order, the same calls.
	var terrain := _read(P_TERRAIN)
	var order_ok := true
	var at_a := -1
	var at_b := -1
	for inc: String in ["soi_clip.gdshaderinc", "cloud_shadow.gdshaderinc", "winter_look.gdshaderinc", "snow_band.gdshaderinc",
			"snow_map.gdshaderinc", "snow_cover.gdshaderinc", "fire_ground.gdshaderinc"]:
		var a := body.find(inc)
		var b := terrain.find(inc)
		order_ok = order_ok and a > at_a and b > at_b
		at_a = a
		at_b = b
	_check(order_ok, "the ground's includes, in the ground's order")
	var map := _code(P_MAP)
	var sigs := [["float", "snm_footprint_m", 4], ["vec4", "snm_hold_at", 2], ["float", "snm_hold", 3], ["float", "snm_look_hold", 3],
			["vec3", "snm_broad", 2], ["vec3", "snm_decide", 3], ["vec3", "snm_snow", 6], ["float", "snm_snow_rough", 4]]
	for s: Array in sigs:
		_check(_params(map, s[0], s[1]) == int(s[2]) and body.contains("%s(" % s[1]),
				"%s is called as snow_map declares it (%d arguments)" % [s[1], _params(map, s[0], s[1])])
	_check(map.contains("const float SNM_BIG_HOLLOW") and body.contains("SNM_BIG_HOLLOW"), "and its hollow constant")
	_check(_params(_code("res://core/snow/snow_cover.gdshaderinc"), "float", "snm_open") == 1 and body.contains("snm_open(ssk_gp)"), "what lies under a roof has no skin")
	_check(_code("res://core/snow/snow_band.gdshaderinc").contains("void snm_local(vec3 snm_pos, vec3 snm_n, inout float snm_sa, inout float snm_sd)")
			and body.count("snm_local(ssk_gp, ssk_gn, ssk_sa, ssk_sd);") == 2, "the depth by height, in both stages")
	_check(terrain.contains("vec3 pack_col = mix(snow_color, vec3(0.96, 0.98, 1.0), depth_t * slope_hold * 0.35);")
			and body.contains("mix(snow_color, vec3(0.96, 0.98, 1.0), ssk_depth_t * ssk_slope * 0.35);"), "the pack's colour is the ground's")
	_check(terrain.contains("float snow_rough = mix(0.72, 0.88, depth_t);") and body.contains("mix(0.72, 0.88, ssk_depth_t);"), "and its roughness")
	_check(body.contains("wxl_surface(") and body.contains("fire_ground_mark(") and body.contains("cloud_light_at(v_world_pos)"), "hail and rime, char, cloud shadows: as on the ground")
	var shared := true
	for u: String in ["snow_amount", "snow_depth_m", "snow_color", "snow_slope_min", "snow_slope_max", "ground_sky_fill"]:
		shared = shared and RegEx.create_from_string("(?m)^uniform [a-z0-9]+ %s\\b" % u).search(terrain) != null \
				and RegEx.create_from_string("(?m)^uniform [a-z0-9]+ %s\\b" % u).search(body) != null
	_check(shared, "the uniforms it shares with the ground have the ground's names")
	var own := true
	for m in RegEx.create_from_string("(?m)^(?:global )?uniform [a-zA-Z0-9]+ ([a-z_0-9]+)").search_all(body):
		var name := m.get_string(1)
		own = own and (name.begins_with("ssk_") or name.begins_with("snow_") or name in ["terrain_sky_ambient", "veg_sky_fill", "ground_sky_fill"])
	_check(own, "every other uniform of its own starts ssk_")
	var clash: Array = []
	for inc: String in ["res://core/soi/shaders/soi_clip.gdshaderinc", "res://core/env/cloud_shadow.gdshaderinc",
			"res://core/weather/winter_look.gdshaderinc", "res://core/snow/snow_band.gdshaderinc", P_MAP,
			"res://core/snow/snow_cover.gdshaderinc", "res://core/wildfire/fire_ground.gdshaderinc"]:
		var text := _code(inc)
		if text.contains("ssk_") or text.contains("SSK_") or text == "":
			clash.append(inc.get_file())
	_check(clash.is_empty(), "no include names anything like them (%s)" % str(clash))

	# The two shaders.
	var a_sh := _code("res://core/snow/snow_skin.gdshader")
	var b_sh := _code("res://core/snow/snow_skin_no_sdfgi.gdshader")
	_check(a_sh.contains("snow_skin_body.gdshaderinc") and b_sh.contains("snow_skin_body.gdshaderinc"), "both shaders are the one body")
	_check(a_sh.contains("cull_back") and b_sh.contains("cull_back") and a_sh.contains("specular_disabled") and b_sh.contains("specular_disabled"), "only the upper side, lit like the ground")
	_check(b_sh.contains("ambient_light_disabled") and b_sh.contains("#define TERRAIN_CUSTOM_AMBIENT 1") and not a_sh.contains("TERRAIN_CUSTOM_AMBIENT"), "the second takes the ground's own sky light")
	_check(b_sh.find("#define") < b_sh.find("#include"), "said before the body is read")

	# The globals, and who reads them.
	var proj := _read("res://project.godot")
	_check(proj.contains("snow_ground_tex={\n\"type\": \"sampler2D\",\n\"value\": \"\"\n}"), "the ground table is declared")
	_check(proj.contains("snow_clear_tex={\n\"type\": \"sampler2D\",\n\"value\": \"\"\n}"), "the mask")
	_check(proj.contains("snow_skin_rect={\n\"type\": \"vec4\",\n\"value\": Vector4(0, 0, 1, 0)\n}"), "and the window's place, off")
	var shaders: Array = []
	var scripts: Array = []
	for d: String in ["res://core", "res://gameplay", "res://scenes", "res://vegetation", "res://system_graph", "res://power_system", "res://crisis_events"]:
		_files(d, ["gdshader", "gdshaderinc"], shaders)
		_files(d, ["gd"], scripts)
	var readers: Array = []
	for f: String in shaders:
		var text := _read(f)
		if text.contains("snow_ground_tex") or text.contains("snow_clear_tex") or text.contains("snow_skin_rect"):
			readers.append(f.get_file())
	_check(readers == ["snow_skin_body.gdshaderinc"], "only the skin's shader reads them (%s)" % str(readers))
	var users: Array = []
	for f: String in scripts:
		if f.contains("/snow/"):
			continue
		var text := _read(f)
		if text.contains("SnowSkin") or text.contains("snow_ground_tex") or text.contains("snow_skin_rect") or text.contains(".skin."):
			users.append(f.get_file())
	_check(users.is_empty(), "look only: no script outside core/snow reads the skin (%s)" % str(users))

	# The node.
	var src := _read(P_SKIN)
	_check(src.contains("FramePacer.claim(\"snow_skin\", _waited)"), "a new window takes its turn")
	_check(src.contains("WorkerThreadPool.add_task(_work.bind(_job)") and src.contains("static func _work(job: Dictionary)"), "worked out on a worker, from its own job")
	_check(src.contains("func _exit_tree() -> void:\n\t_cancel_job()\n\t_join()\n\t_push(OFF)"), "joined on the way out, and nothing left published")
	_check(src.contains("func _sleep() -> void:") and src.contains("_drop_mesh()") and src.contains("_mi.queue_free()"), "no snow: the mesh goes")
	_check(src.contains("_ground_tex.update(job[\"ground_img\"])") and src.find("_clear_tex.update") < src.find("_push(Vector4(o.x, o.y"), "textures and place go out together")
	_check(src.contains("SHADOW_CASTING_SETTING_OFF") and src.contains("GI_MODE_DISABLED") and not src.contains("StaticBody3D") and not src.contains("CollisionShape3D"), "it casts no shadow and stops nothing")
	var rt := _read("res://core/snow/snow_runtime.gd")
	_check(rt.contains("skin = SnowSkin.new()") and rt.contains("skin.set_camera(cam)"), "SnowRuntime owns it and hands it a video's camera")
	var loader := _read("res://core/terrain/terrain_loader.gd")
	_check(loader.contains("_detail_drawn_grid = mesh_grid") and loader.contains("func snow_ground_inputs(origin: Vector2) -> Dictionary:")
			and loader.contains("func snow_sources() -> Dictionary:"), "the loader keeps the ground as drawn, and says what stands on it")


# --- Phase 5: drifts, the swept strip, the ploughed bank -------------------------------------------------

## A wall 2 m high standing on flat ground at height 10: from x = 0 to 0.4, z = -4 .. 4.
func _wall_top(x: float, z: float) -> float:
	return 12.0 if x >= 0.0 and x <= 0.4 and absf(z) <= 4.0 else -10000.0


func _test_drift() -> void:
	_check(G.lee_extra_m(0.3, 1.0) == 0.0 and G.lee_extra_m(0.0, 0.5) == 0.0 and G.lee_extra_m(-10010.0, 0.5) == 0.0, "nothing low makes a drift")
	_near(G.lee_extra_m(1.0, 0.0), 0.5, 1e-6, "right behind something 1 m high: half its height")
	_near(G.lee_extra_m(3.0, 0.0), G.DRIFT_MAX_M, 1e-6, "never more than 0.6 m")
	_near(G.lee_extra_m(1.0, 3.0), 0.25, 1e-6, "it fades over six heights (half way at three)")
	_check(G.lee_extra_m(1.0, 6.0) == 0.0 and G.lee_extra_m(1.0, 9.0) == 0.0, "and is gone at six")
	_near(G.lee_extra_m(3.0, 3.75), 0.3, 1e-6, "behind something tall it ends a little past the last look upwind")
	_check(G.DRIFT_STEPS == 6 and G.drift_step_m(0) == 0.5 and G.drift_step_m(3) == 2.0 and G.drift_step_m(4) == 3.5
			and G.drift_step_m(5) == 6.0 and G.drift_step_m(5) < G.DRIFT_REACH_M, "six looks upwind: 0.5, 1, 1.5, 2, 3.5 and 6 m")

	var top := Callable(self, "_wall_top")
	var west := Vector2(1.0, 0.0)		# a west wind blows toward +x
	_check(G.drift_at(top, 2.0, 0.0, 10.0, Vector2.ZERO) == Vector2.ZERO, "no wind: no drift")
	_check(G.drift_at(Callable(), 2.0, 0.0, 10.0, west) == Vector2.ZERO, "no cover map: no drift")
	_check(G.drift_at(func(_x: float, _z: float) -> float: return -10000.0, 2.0, 0.0, 10.0, west) == Vector2.ZERO, "nothing standing: no drift")
	var east := G.drift_at(top, 1.0, 0.0, 10.0, west)
	_check(east.x > 0.4 and east.y == 0.0, "a west wind puts the drift on the east side: %s" % east)
	var w := G.drift_at(top, -1.0, 0.0, 10.0, west)
	_check(w.x == 0.0 and w.y == 1.0, "and sweeps a strip on the west side: %s" % w)
	_check(G.drift_at(top, -2.5, 0.0, 10.0, west) == Vector2.ZERO, "the swept strip is about a metre wide")
	var e2 := G.drift_at(top, 2.3, 0.0, 10.0, west)
	_check(e2.x > 0.0 and east.x > e2.x, "the drift tails off downwind: %.3f %.3f" % [east.x, e2.x])
	_check(G.drift_at(top, 4.0, 0.0, 10.0, west) == Vector2.ZERO, "a thin wall's drift is short (the far looks step over it)")
	# Something deep (a house 6 m through, 3 m high, x = -6 .. 0) has the long one.
	var house := func(x: float, z: float) -> float: return 13.0 if x >= -6.0 and x <= 0.0 and absf(z) <= 5.0 else -10000.0
	var h1 := G.drift_at(house, 1.0, 0.0, 10.0, west)
	var h3 := G.drift_at(house, 3.0, 0.0, 10.0, west)
	var h5 := G.drift_at(house, 5.5, 0.0, 10.0, west)
	_check(h1.x > h3.x and h3.x > h5.x and h5.x > 0.0 and h1.x <= G.DRIFT_MAX_M, "behind a house it reaches further: %.3f %.3f %.3f" % [h1.x, h3.x, h5.x])
	_check(G.drift_at(house, 8.0, 0.0, 10.0, west) == Vector2.ZERO, "and ends within eight metres")
	_check(G.drift_at(top, 1.0, 6.0, 10.0, west) == Vector2.ZERO, "beside the wall's end there is none")
	var turned := G.drift_at(top, -1.0, 0.0, 10.0, Vector2(-1.0, 0.0))
	_check(turned.x > 0.4 and G.drift_at(top, 1.0, 0.0, 10.0, Vector2(-1.0, 0.0)).y == 1.0, "an east wind: the other way round")
	var half := G.drift_at(top, 1.0, 0.0, 10.0, west * 0.5)
	_near(half.x, east.x * 0.5, 1e-6, "half the strength: half the drift")
	_near(G.drift_at(top, 1.0, 0.0, 10.0, west * 3.0).x, east.x, 1e-6, "and never more than the full one")
	_check(G.drift_at(top, 1.0, 0.0, 12.0, west) == Vector2.ZERO, "ground as high as the wall's top has none")
	var a := G.drift_at(top, 3.3, 1.2, 10.0, Vector2(0.8, 0.3))
	G.drift_at(top, -7.0, 2.0, 10.0, Vector2(-0.4, 0.9))
	_check(a == G.drift_at(top, 3.3, 1.2, 10.0, Vector2(0.8, 0.3)), "the same answer whenever it is asked")
	# With the lift's cap the skin still never stands over LIFT_MAX_M.
	_check(G.lift_m(1.5 + G.DRIFT_MAX_M) <= G.LIFT_MAX_M + 1e-6, "a full drift on deep snow stays under the lift's cap")


func _bank_mask() -> PackedByteArray:
	var m := PackedByteArray()
	m.resize(G.CLEAR_PX * G.CLEAR_PX * 2)
	m.fill(255)
	# A ploughed road 4 m wide along z at x = 100 .. 104 (texels 200 .. 207), and a house at x = 150 .. 160.
	for r in G.CLEAR_PX:
		for c in range(200, 208):
			m[(r * G.CLEAR_PX + c) * 2] = int(round(G.PLOUGHED * 255.0))
		for c in range(300, 320):
			m[(r * G.CLEAR_PX + c) * 2] = 0
	return m


func _test_bank() -> void:
	var m := _bank_mask()
	var o := Vector2.ZERO
	_check(G.bank_at(m, o, 99.25, 60.0) >= 0.99 and G.bank_at(m, o, 104.75, 60.0) >= 0.99, "open snow beside a ploughed road carries the bank, on both sides")
	_check(G.bank_at(m, o, 102.0, 60.0) == 0.0, "the road itself has none")
	_check(G.bank_at(m, o, 97.0, 60.0) == 0.0 and G.bank_at(m, o, 60.0, 60.0) == 0.0, "two metres off there is none")
	_check(G.bank_at(m, o, 149.25, 60.0) == 0.0, "a house is not a ploughed road")
	_check(G.bank_at(PackedByteArray(), o, 99.25, 60.0) == 0.0, "no mask: no bank")
	_check(G.bank_at(m, o, 99.25, 0.1) > 0.0 and G.bank_at(m, o, 99.25, 239.9) > 0.0, "the window's edge is read without error")
	_near(G.bank_m(1.0), G.BANK_M, 1e-6, "the bank is a quarter metre in deep snow")
	_near(G.bank_m(0.2), 0.12, 1e-6, "and a share of thin snow")
	_check(G.bank_m(0.0) == 0.0 and G.bank_m(-1.0) == 0.0, "no snow: no bank")
	_check(G.ROAD_MAX > G.PLOUGHED and G.BLOCK_AT < G.PLOUGHED and G.BANK_OWN > G.EVERGREEN, "ploughed ground is told from houses and from trees")


func _test_drift_files() -> void:
	var body := _code(P_BODY)
	var pairs := {"SSK_DRIFT_STEPS": float(G.DRIFT_STEPS), "SSK_DRIFT_NEAR_N": float(G.DRIFT_NEAR_N),
			"SSK_DRIFT_NEAR_STEP_M": G.DRIFT_NEAR_STEP_M, "SSK_DRIFT_FAR_FROM_M": G.DRIFT_FAR_FROM_M, "SSK_DRIFT_FAR_STEP_M": G.DRIFT_FAR_STEP_M,
			"SSK_DRIFT_REACH_M": G.DRIFT_REACH_M, "SSK_DRIFT_MIN_H_M": G.DRIFT_MIN_H_M, "SSK_DRIFT_SHARE": G.DRIFT_SHARE,
			"SSK_DRIFT_MAX_M": G.DRIFT_MAX_M, "SSK_DRIFT_REACH_H": G.DRIFT_REACH_H, "SSK_SWEEP_M": G.SWEEP_M,
			"SSK_SWEEP_LOSS": G.SWEEP_LOSS, "SSK_BANK_M": G.BANK_M, "SSK_BANK_SHARE": G.BANK_SHARE,
			"SSK_BANK_RING_M": G.BANK_RING_M, "SSK_BANK_FULL": G.BANK_FULL, "SSK_BANK_OWN": G.BANK_OWN,
			"SSK_ROAD_MAX": G.ROAD_MAX, "SSK_CLEAR_PX": float(G.CLEAR_PX)}
	for name: String in pairs:
		_near(_const_of(body, name), float(pairs[name]), 1e-6, "the shader's %s" % name)
	var vert := body.substr(body.find("void vertex()"), body.find("void fragment()") - body.find("void vertex()"))
	var frag := body.substr(body.find("void fragment()"))
	_check(vert.contains("snm_cover_top(") and vert.contains("ssk_ploughed(") and vert.count("snm_wet_drift(") == 1
			and not frag.contains("snm_cover_top(") and not frag.contains("ssk_ploughed(") and not frag.contains("snm_wet_drift("),
			"the drift, the bank and the wetness are worked out per vertex, never per pixel")
	_check(vert.contains("? SSK_DRIFT_NEAR_STEP_M * float(ssk_i + 1)") and vert.contains(": SSK_DRIFT_FAR_FROM_M + SSK_DRIFT_FAR_STEP_M * float(ssk_i - SSK_DRIFT_NEAR_N);"),
			"the looks upwind are made where SnowGround makes them")
	_check(vert.contains("if (ssk_wl > 0.01 && snow_cover_rect.w > 0.5 && snow_cover_rect.w < 1.5) {"),
			"no wind, no cover map or the plain one: the walk upwind is not made")
	_check(vert.contains("float ssk_t = ssk_lift(ssk_sd * ssk_drift * (1.0 - SSK_SWEEP_LOSS * ssk_swept) + ssk_lee);")
			and vert.find("ssk_t = min(ssk_t, SSK_LIFT_MAX_M)") > vert.find("ssk_lift(ssk_sd * ssk_drift"),
			"the drift goes through the lift and under its cap")
	_check(vert.find("ssk_t += ssk_bank * min(SSK_BANK_M, SSK_BANK_SHARE * ssk_sd);") > 0
			and vert.find("ssk_t += ssk_bank") < vert.find("ssk_t *= snm_open(ssk_gp);"), "the bank is under the roofs' rule too")
	var cover := _code("res://core/snow/snow_cover.gdshaderinc")
	var top := cover.substr(cover.find("float snm_cover_top(vec2 snm_xz)"))
	_check(top.contains("if (snow_cover_rect.w < 0.5 || snow_cover_rect.w > 1.5) {\n\t\treturn -10000.0;")
			and top.find("return -10000.0;") < top.find("texelFetch("), "a top is read only from the map drawn from above")
	_check(body.count("snm_lean(") == 2 and frag.contains("ssk_m.z *= snm_lean(ssk_gn, v_ssk_drift);"), "the far map's scour leans to the windward side in both stages")
	_check(frag.contains("ssk_col = snm_wet_snow(ssk_col, v_ssk_wet);") and frag.contains("ssk_rough = snm_wet_rough(ssk_rough, v_ssk_wet);"),
			"wet snow on the skin is the ground's wet snow")
	_check(frag.contains("(1.0 - smoothstep(SSK_ROAD_MAX, 0.6, ssk_allow))") and frag.find("ssk_slush") > frag.find("discard;"),
			"slush is wet snow on ploughed ground, from the mask already read")
	_check(body.count("textureLod(snow_clear_tex") == 3 and frag.count("snow_clear_tex") == 1, "the pixel still reads the clear mask once")
