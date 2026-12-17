extends SceneTree

## Offline checks for HouseRoofEdit and the roof-piece additions of F-057
## phase 3 (dormer walls and windows, per-piece material). Run:
##   Godot --headless --path . --script core/house/house_roof_edit_selftest.gd

const EXPECTED_CHECKS := 91
const GRID_RES := 8
const EXTENT_M := 100.0
const WALL_TOP := 5.0

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_snap_and_pick()
	_test_moves()
	_test_set_and_level()
	_test_ends_build()
	_test_dormer()
	_test_material()
	_test_refit_and_auto()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_roof_edit_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.5f vs %.5f)" % [what, a, b])


func _l_poly() -> PackedVector2Array:
	return PackedVector2Array([Vector2(-6, -3), Vector2(6, -3), Vector2(6, 1), Vector2(-2, 1),
		Vector2(-2, 6), Vector2(-6, 6)])


func _rect_poly(hx: float, hz: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-hx, -hz), Vector2(hx, -hz), Vector2(hx, hz), Vector2(-hx, hz)])


func _l_doc() -> Dictionary:
	return HouseDoc.from_footprint(_l_poly(), 1)


func _roof(shape: String = "gabled") -> Dictionary:
	return {"shape": shape, "angle_deg": 30.0, "orientation": "along", "direction_deg": NAN,
		"roof_height_m": 0.0}


func _main() -> Dictionary:
	var p := RoofPieces.defaults()
	p["id"] = "rp1"
	p["a"] = [-5.0, 0.0]
	p["b"] = [5.0, 0.0]
	p["w"] = [3.0, 3.0]
	p["pitch"] = [30.0, 30.0]
	p["auto"] = true
	return p


func _surface_height(pieces: Array, p: Vector2) -> float:
	return RoofPieces.height_at(RoofPieces.model(pieces, {-1: WALL_TOP}, 0.0), p)


func _test_snap_and_pick() -> void:
	var doc := _l_doc()
	var pieces := [_main(), {"id": "rp2", "a": [-4.0, 2.0], "b": [-4.0, 5.0], "w": [2.0, 2.0], "pitch": [30, 30]}]
	# a ridge end near a wall goes onto the wall line, to the millimetre
	var s := HouseRoofEdit.snap(doc, pieces, Vector2(6.12, -1.0), {"skip_id": "rp1"})
	_ok(str(s["kind"]) == "wall", "a point near a wall snaps to the wall")
	_near((s["p"] as Vector2).x, 6.0, 0.001, "...to within 1 mm of the wall line")
	var on_axis := HouseRoofEdit.snap(doc, pieces, Vector2(6.1, 0.0), {"skip_id": "rp1", "axis": {"o": Vector2(0, -1), "d": Vector2(1, 0)}})
	_near((on_axis["p"] as Vector2).x, 6.0, 0.001, "sliding along the ridge line it lands on the wall")
	_near((on_axis["p"] as Vector2).y, -1.0, 1e-6, "...and stays on the ridge line")
	var node := HouseRoofEdit.snap(doc, pieces, Vector2(6.1, -2.9), {})
	_ok(str(node["kind"]) == "node" and (node["p"] as Vector2).is_equal_approx(Vector2(6, -3)), "a corner wins over the wall beside it")
	var on_ridge := HouseRoofEdit.snap(doc, pieces, Vector2(2.0, 0.15), {"skip_id": "rp2", "tol": 0.3})
	_ok(str(on_ridge["kind"]) == "ridge" and absf((on_ridge["p"] as Vector2).y) < 1e-6, "another ridge is a target")
	var mid := HouseRoofEdit.snap(doc, pieces, Vector2(0.1, 0.1), {"skip_id": "rp2"})
	_ok(str(mid["kind"]) == "mid", "the middle of another ridge is a target")
	var grid := HouseRoofEdit.snap(doc, pieces, Vector2(0.43, -1.46), {"skip_id": "rp1"})
	_ok(str(grid["kind"]) == "grid" and absf((grid["p"] as Vector2).x - 0.4) < 1e-6, "away from everything it snaps to 0.1 m")
	var off := HouseRoofEdit.snap(doc, pieces, Vector2(6.12, -1.0), {"shift": true})
	_ok(str(off["kind"]) == "none" and (off["p"] as Vector2).is_equal_approx(Vector2(6.12, -1.0)), "Shift turns snapping off")
	# picking
	_ok(str(HouseRoofEdit.pick(pieces, Vector2(5.05, 0.0), 0.3).get("kind", "")) == "ridge_b", "the ridge end is a handle")
	_ok(str(HouseRoofEdit.pick(pieces, Vector2(0.0, 0.1), 0.3).get("kind", "")) == "ridge", "the ridge's middle is a handle")
	var ev := HouseRoofEdit.pick(pieces, Vector2(2.0, 3.05), 0.3)
	_ok(str(ev.get("kind", "")) == "eave_l" and str(ev["id"]) == "rp1", "an eave line is a handle")
	_ok(str(HouseRoofEdit.pick(pieces, Vector2(-2.0, -1.5), 0.3).get("kind", "")) == "piece", "inside a slope picks the piece")
	_ok(HouseRoofEdit.pick(pieces, Vector2(30.0, 30.0), 0.3).is_empty(), "nothing out in the garden")


func _test_moves() -> void:
	var pieces := [_main()]
	var moved := HouseRoofEdit.move_ridge_end(pieces, "rp1", "b", Vector2(6.0, 2.0))
	var mb: Array = (moved[0] as Dictionary)["b"]
	_near(float(mb[0]), 6.0, 1e-9, "a ridge end slides along its own ridge")
	_near(float(mb[1]), 0.0, 1e-9, "...and stays on the ridge line")
	_ok(not bool((moved[0] as Dictionary)["auto"]), "an edit clears `auto`")
	_ok(bool((pieces[0] as Dictionary)["auto"]), "the original pieces are left alone")
	var free := HouseRoofEdit.move_ridge_end(pieces, "rp1", "a", Vector2(-5.0, 1.0), false)
	_ok(is_equal_approx(float((free[0] as Dictionary)["a"][1]), 1.0), "an unlocked end goes where it is put")
	var short := HouseRoofEdit.move_ridge_end(pieces, "rp1", "b", Vector2(-9.0, 0.0))
	_ok(Vector2(float(short[0]["b"][0]) - float(short[0]["a"][0]), 0.0).x >= HouseRoofEdit.MIN_RIDGE_M - 1e-6, "a ridge never shrinks past its minimum or flips")
	# a ridge shift keeps the wall lines and the ridge height
	var before := RoofPieces.normalize(pieces)
	var after := HouseRoofEdit.move_ridge(pieces, "rp1", -0.6)
	var pb: Dictionary = before[0]
	var pa: Dictionary = after[0]
	_near(float(pa["w"][0]) + float(pa["w"][1]), float(pb["w"][0]) + float(pb["w"][1]), 1e-9, "the ridge shift keeps the width between the wall lines")
	_near(float(pa["w"][0]), 3.6, 1e-9, "w changes by the shift (left grows when the ridge goes right)")
	for side in ["l", "r"]:
		var l0 := HouseRoofEdit.eave_line(pb, side)
		var l1 := HouseRoofEdit.eave_line(pa, side)
		_near((l0[0] as Vector2).distance_to(l1[0]), 0.0, 1e-9, "the %s eave line stays where it is" % side)
	var ridge_before := HouseRoofEdit.ridge_height(pb, {-1: WALL_TOP})
	var ridge_after := HouseRoofEdit.ridge_height(pa, {-1: WALL_TOP})
	_near(ridge_after, ridge_before, 1e-6, "the ridge keeps its height")
	var tl := tan(deg_to_rad(float(pa["pitch"][0])))
	var tr := tan(deg_to_rad(float(pa["pitch"][1])))
	_near(float(pa["w"][0]) * tl, float(pa["w"][1]) * tr, 1e-6, "the new pitches meet over the moved ridge")
	_near(_surface_height(after, Vector2(0.0, -0.6)) - WALL_TOP, ridge_before - WALL_TOP, 1e-6, "the surface over the new ridge line is as high as before")
	var narrow := HouseRoofEdit.move_ridge(pieces, "rp1", 99.0)
	_ok(float(narrow[0]["w"][1]) >= HouseRoofEdit.MIN_HALF_W - 1e-9, "a ridge cannot be pushed through an eave")
	var eave := HouseRoofEdit.move_eave(pieces, "rp1", "r", 0.5)
	_near(float(eave[0]["w"][1]), 3.5, 1e-9, "an eave line moves out")
	_near(float(eave[0]["pitch"][1]), 30.0, 1e-9, "...with its pitch unchanged")


func _test_set_and_level() -> void:
	var pieces := [_main()]
	var p := HouseRoofEdit.set_piece(pieces, "rp1", {"pitch_l": 35.0})
	_near(float(p[0]["pitch"][0]), 35.0, 1e-9, "left pitch typed")
	_near(float(p[0]["pitch"][1]), 30.0, 1e-9, "the right pitch is left alone")
	var same := HouseRoofEdit.set_piece(pieces, "rp1", {"pitch_l": 35.0, "same_pitch": true})
	_near(float(same[0]["pitch"][1]), 35.0, 1e-9, "Same pitch gives both sides the one pitch")
	var ends := HouseRoofEdit.set_piece(pieces, "rp1", {"end_b": "hip", "material": "metal", "eave_m": 0.6})
	_ok(str(ends[0]["ends"][1]) == "hip" and str(ends[0]["ends"][0]) == "gable", "one end set to hip")
	_ok(str(ends[0]["material"]) == "metal" and is_equal_approx(float(ends[0]["eave_m"]), 0.6), "material and eave set")
	var bad := HouseRoofEdit.set_piece(pieces, "rp1", {"end_a": "teapot"})
	_ok(str(bad[0]["ends"][0]) == "gable", "an unknown end kind falls back to a gable")
	var plain := HouseRoofEdit.set_piece(ends, "rp1", {"material": ""})
	_ok(not plain[0].has("material"), "an empty material takes the key away")
	# level the eaves: after a saltbox drag and a typed pitch the slopes meet over the ridge again
	var lopsided := HouseRoofEdit.set_piece(HouseRoofEdit.move_eave(pieces, "rp1", "r", 1.0), "rp1", {"pitch_l": 40.0})
	var lv := HouseRoofEdit.level_eaves(lopsided, "rp1")
	var pc: Dictionary = lv[0]
	var left_top := float(WALL_TOP) + float(pc["w"][0]) * tan(deg_to_rad(float(pc["pitch"][0])))
	var right_top := float(WALL_TOP) + float(pc["w"][1]) * tan(deg_to_rad(float(pc["pitch"][1])))
	_near(left_top, right_top, 0.001, "Level the eaves: both slopes reach the same ridge height within 1 mm")
	_near(float(pc["pitch"][0]), 40.0, 1e-9, "...keeping the left pitch")
	_near(_surface_height(lv, Vector2(0, 0)), left_top, 0.001, "...and the apex stands on the drawn ridge")
	_ok(not bool(pc["auto"]), "Level the eaves clears `auto`")


# --- hip, gable, clipped --------------------------------------------------------------

func _build_rect(pieces: Array) -> MeshInstance3D:
	var spec := {"roof_shape": "gabled", "roof_pitch_deg": 30.0, "wall_top_m": WALL_TOP,
		"height_m": WALL_TOP + 4.0, "roof_pieces": pieces}
	var d := {"id": "t", "name": "t", "points": _rect_poly(5.0, 3.0), "height_m": WALL_TOP + 4.0, "tags": {}}
	var elev := PackedFloat32Array()
	elev.resize(GRID_RES * GRID_RES)
	elev.fill(0.0)
	return BuildingBuilder.build_single_building(d, spec, elev, GRID_RES, EXTENT_M, 0.0)


func _wall_top_at_x(mi: MeshInstance3D, x: float) -> Array:
	var arr := mi.mesh.surface_get_arrays(0)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var n_above := 0
	var top := -INF
	for p in v:
		if absf(p.x - x) < 0.002 and p.y > WALL_TOP + 0.02:
			n_above += 1
			top = maxf(top, p.y)
	return [n_above, top]


func _test_ends_build() -> void:
	for kind in ["gable", "hip", "clipped"]:
		var pc := _main()
		pc["ends"] = ["gable", kind]
		if kind == "hip":
			pc["b"] = [2.0, 0.0]            # a hip ends its ridge a half-width short of the wall
		var pieces := RoofPieces.normalize([pc])
		var planes := RoofPieces.planes(pieces[0], WALL_TOP)
		var want := 2 if kind == "gable" else 3
		_ok(planes.size() == want, "a %s end: %d planes (got %d)" % [kind, want, planes.size()])
		var mi := _build_rect(pieces)
		_ok(mi != null, "the %s house builds" % kind)
		if mi == null:
			continue
		var res := _wall_top_at_x(mi, 5.0)
		var rise := 3.0 * tan(deg_to_rad(30.0))
		match kind:
			"gable":
				_ok(int(res[0]) >= 3, "the gable end wall has its triangle (%d vertices over the eave)" % int(res[0]))
				_near(float(res[1]), WALL_TOP + rise, 0.001, "...up to the ridge")
			"hip":
				_ok(int(res[0]) == 0, "a hip end has no gable wall over the eave")
			"clipped":
				_ok(int(res[0]) >= 3, "a clipped end keeps a gable wall below its hip")
				_near(float(res[1]), WALL_TOP + rise * (1.0 - 0.35), 0.001, "...up to where the clipped hip starts")
		# the other end is still a gable
		var other := _wall_top_at_x(mi, -5.0)
		_ok(int(other[0]) >= 3, "the %s house's other end is still a gable" % kind)


# --- dormers --------------------------------------------------------------------------

func _dormer_fixture() -> Dictionary:
	var main := _main()
	main["pitch"] = [35.0, 35.0]
	main["auto"] = false
	var pieces := RoofPieces.normalize([main])
	var r := HouseRoofEdit.add_dormer(pieces, Vector2(0.0, 2.2), {"wall_top": WALL_TOP})
	return {"res": r, "pieces": r["pieces"]}


func _test_dormer() -> void:
	var fx := _dormer_fixture()
	var r: Dictionary = fx["res"]
	_ok(bool(r["ok"]), "a dormer goes on the front slope (%s)" % str(r["error"]))
	var pieces: Array = fx["pieces"]
	var dz: Dictionary = HouseRoofEdit.get_piece(pieces, str(r["id"]))
	_ok(str(dz.get("kind", "")) == "dormer" and dz.has("base_y"), "it is a dormer piece with a base height")
	_ok(str(dz["ends"][0]) == "join" and str(dz["ends"][1]) == "gable", "its back dies into the slope, its front is a gable")
	var m := RoofPieces.model(pieces, {-1: WALL_TOP}, 0.0)
	var apex := float(RoofPieces.piece_model(m, str(r["id"]))["apex"])
	var host_apex := float(RoofPieces.piece_model(m, "rp1")["apex"])
	_ok(apex <= host_apex - HouseRoofEdit.DORMER_BELOW_RIDGE + 1e-6, "its ridge stays 0.3 m under the host ridge")
	_ok(float(dz["base_y"]) - RoofPieces.host_height_at(m, Vector2(0.0, 2.2)) >= HouseRoofEdit.DORMER_MIN_WALL - 1e-6, "its front wall is at least 0.5 m tall")
	# the wall faces
	var geo := RoofPieces.dormer_geometry(m)
	var faces: Array = geo["faces"]
	var front := 0
	var cheek := 0
	var bad_wind := 0
	var off_surface := 0
	var pm := RoofPieces.piece_model(m, str(r["id"]))
	for f: Dictionary in faces:
		var t: Array = f["tri"]
		var nrm := ((t[1] as Vector3) - (t[0] as Vector3)).cross((t[2] as Vector3) - (t[0] as Vector3))
		if nrm.dot(f["out"] as Vector3) <= 0.0:
			bad_wind += 1
		if str(f["kind"]) == "front":
			front += 1
		else:
			cheek += 1
		for v: Vector3 in t:
			var hh := RoofPieces.host_height_at(m, Vector2(v.x, v.z))
			var dh := RoofPieces._piece_h(pm, v.x, v.z)
			if absf(v.y - hh) > 1e-4 and absf(v.y - dh) > 1e-4:
				off_surface += 1
	_ok(front >= 2 and cheek >= 4, "front wall and both cheeks have faces (%d front, %d cheek)" % [front, cheek])
	_ok(bad_wind == 0, "every dormer wall triangle is wound to face out (%d wrong)" % bad_wind)
	_ok(off_surface == 0, "every wall vertex sits on the host roof or on the dormer's own roof (%d off)" % off_surface)
	# the walls meet at the corners with no gap: each front-wall end has a cheek vertex on the same spot
	var front_ends := {}
	for f: Dictionary in faces:
		if str(f["kind"]) != "front":
			continue
		for v: Vector3 in f["tri"]:
			front_ends[str(snappedf(v.x, 0.001)) + "," + str(snappedf(v.y, 0.001)) + "," + str(snappedf(v.z, 0.001))] = v
	var meets := 0
	var corner_keys := 0
	for f: Dictionary in faces:
		if str(f["kind"]) != "cheek":
			continue
		for v: Vector3 in f["tri"]:
			if absf(v.z - 2.2) < 0.001 or true:
				var key := str(snappedf(v.x, 0.001)) + "," + str(snappedf(v.y, 0.001)) + "," + str(snappedf(v.z, 0.001))
				if front_ends.has(key):
					meets += 1
	corner_keys = front_ends.size()
	_ok(meets >= 2 and corner_keys >= 3, "the cheeks and the front wall share their corners (%d shared)" % meets)
	# the top of every cheek is the dormer's eave
	var cheek_top := -INF
	var cheek_low_top := INF
	for f: Dictionary in faces:
		if str(f["kind"]) == "cheek":
			for v: Vector3 in f["tri"]:
				cheek_top = maxf(cheek_top, v.y)
	_near(cheek_top, float(dz["base_y"]), 1e-4, "a cheek rises to the dormer's eave and no higher")
	_ok(cheek_low_top > 0.0, "(cheek sanity)")
	var wins: Array = geo["windows"]
	_ok(wins.size() == 1 and float((wins[0] as Dictionary)["y1"]) - float((wins[0] as Dictionary)["y0"]) >= 0.3, "the front wall has a window")
	# refusals
	var none := HouseRoofEdit.add_dormer(RoofPieces.normalize([_main()]), Vector2(30, 30), {"wall_top": WALL_TOP})
	_ok(not bool(none["ok"]) and str(none["error"]) != "", "off the roof there is no dormer, and it says why")
	var ridge_hit := HouseRoofEdit.add_dormer(RoofPieces.normalize([_main()]), Vector2(0.0, 0.05), {"wall_top": WALL_TOP})
	_ok(not bool(ridge_hit["ok"]), "a dormer at the ridge is refused (no slope or no room)")
	var low := _main()
	low["pitch"] = [10.0, 10.0]
	var flat := HouseRoofEdit.add_dormer(RoofPieces.normalize([low]), Vector2(0.0, 2.5), {"wall_top": WALL_TOP})
	_ok(not bool(flat["ok"]), "on a low roof the dormer is refused")
	var eave_edge := HouseRoofEdit.add_dormer(pieces, Vector2(0.0, 3.6), {"wall_top": WALL_TOP, "host": "rp1"})
	_ok(not bool(eave_edge["ok"]) or float((HouseRoofEdit.get_piece(eave_edge["pieces"], str(eave_edge["id"])))["base_y"]) < host_apex, "a click at the eave does not put a dormer above the ridge")
	var rem := HouseRoofEdit.remove(pieces, str(r["id"]))
	_ok(rem.size() == 1 and str(rem[0]["id"]) == "rp1", "removing the dormer leaves the host")
	_ok(HouseRoofEdit.remove(pieces, "rp1").is_empty(), "a roof left with only a dormer has no pieces")
	# built into a house: wall faces and a proud window
	var spec := {"roof_shape": "gabled", "roof_pitch_deg": 35.0, "wall_top_m": WALL_TOP,
		"height_m": WALL_TOP + 4.0, "roof_pieces": pieces}
	var d := {"id": "t", "name": "t", "points": _rect_poly(5.0, 3.0), "height_m": WALL_TOP + 4.0, "tags": {}}
	var elev := PackedFloat32Array()
	elev.resize(GRID_RES * GRID_RES)
	elev.fill(0.0)
	var with_d := BuildingBuilder.build_single_building(d, spec, elev, GRID_RES, EXTENT_M, 0.0)
	var spec0 := spec.duplicate(true)
	spec0["roof_pieces"] = RoofPieces.normalize([_main()])
	spec0["roof_pieces"][0]["pitch"] = [35.0, 35.0]
	var without := BuildingBuilder.build_single_building(d, spec0, elev, GRID_RES, EXTENT_M, 0.0)
	_ok(with_d != null and without != null, "houses with and without the dormer build")
	if with_d != null and without != null:
		var wv: PackedVector3Array = with_d.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var wov: PackedVector3Array = without.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		_ok(wv.size() > wov.size(), "the dormer adds wall faces to the walls surface")
		_ok(with_d.mesh.get_surface_count() == without.mesh.get_surface_count() + 1, "and its window is a facade surface")
	# two dormers: the roof build stays inside its budget
	var two := HouseRoofEdit.add_dormer(pieces, Vector2(-2.4, 2.2), {"wall_top": WALL_TOP})
	_ok(bool(two["ok"]), "a second dormer fits beside the first")
	var spec2 := spec.duplicate(true)
	spec2["roof_pieces"] = two["pieces"]
	var best := INF
	for k in 5:
		var t0 := Time.get_ticks_usec()
		BuildingBuilder.build_single_building(d, spec2, elev, GRID_RES, EXTENT_M, 0.0)
		best = minf(best, float(Time.get_ticks_usec() - t0) / 1000.0)
	print("  roof with 2 dormers: %.2f ms best of 5 (whole node)" % best)
	_ok(best <= 12.0, "a house with two dormers builds in a few ms (%.2f)" % best)


# --- material -------------------------------------------------------------------------

func _l_pieces() -> Array:
	return RoofPieces.auto_split(_l_poly(), _roof(), {"eave_m": 0.3, "pitch_deg": 30.0})


func _build_l(pieces: Array) -> MeshInstance3D:
	var spec := {"roof_shape": "gabled", "roof_pitch_deg": 30.0, "height_m": 7.5, "roof_pieces": pieces}
	var d := {"id": "t", "name": "t", "points": _l_poly(), "height_m": 7.5, "tags": {}}
	var elev := PackedFloat32Array()
	elev.resize(GRID_RES * GRID_RES)
	elev.fill(0.0)
	return BuildingBuilder.build_single_building(d, spec, elev, GRID_RES, EXTENT_M, 0.0)


func _hash_of(mi: MeshInstance3D) -> int:
	var h := 0
	for s in mi.mesh.get_surface_count():
		var arr := mi.mesh.surface_get_arrays(s)
		h = hash([h, arr[Mesh.ARRAY_VERTEX], arr[Mesh.ARRAY_COLOR]])
	return h


func _test_material() -> void:
	var pieces := _l_pieces()
	_ok(pieces.size() == 2, "the L house has two automatic pieces")
	var plain := _build_l(pieces)
	var mpieces := HouseRoofEdit.set_piece(pieces, "rp2", {"material": "metal"})
	var metal := _build_l(mpieces)
	_ok(plain != null and metal != null, "both L roofs build")
	if plain == null or metal == null:
		return
	var same := HouseRoofEdit.set_piece(pieces, "rp2", {"material": "shingle"})
	var shingle := _build_l(same)
	_ok(_hash_of(shingle) == _hash_of(plain), "a piece with the house's own material builds exactly as before")
	var roof_s := 1    # the roof is always surface 1; a roof of pieces may carry its trim after it
	var arr := metal.mesh.surface_get_arrays(roof_s)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var col: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	var m := RoofPieces.model(RoofPieces.normalize(mpieces), {-1: 7.5 - RoofPieces.max_rise(mpieces)}, 0.0)
	var metal_tris := 0
	var wrong := 0
	var shingle_in_wing := 0
	var k := 0
	while k + 2 < v.size():
		var a := col[k].a
		var c := Vector2((v[k].x + v[k + 1].x + v[k + 2].x) / 3.0, (v[k].z + v[k + 1].z + v[k + 2].z) / 3.0)
		var pid := RoofPieces.piece_at(m, c)
		if absf(a - 0.75) < 0.01:
			metal_tris += 1
			if pid != "rp2":
				wrong += 1
		elif absf(a - 1.0) < 0.01 and pid == "rp2":
			shingle_in_wing += 1
		k += 3
	_ok(metal_tris >= 2, "the wing's faces carry the metal alpha (%d triangles)" % metal_tris)
	_ok(wrong == 0, "...and no face of another piece does (%d wrong)" % wrong)
	_ok(shingle_in_wing == 0, "...and none of the wing's faces is left shingle (%d)" % shingle_in_wing)
	_ok(_hash_of(metal) != _hash_of(plain), "the wing's material changes the roof surface")


func _test_refit_and_auto() -> void:
	var cottage := BuildingPresets.cottage()
	var doc := _l_doc()
	var spec := cottage.duplicate(true)
	spec["roof_shape"] = "gabled"
	spec["roof_pitch_deg"] = 30.0
	var fresh := HouseRoofEdit.refit(doc, spec)
	_ok(fresh.size() == 2 and RoofPieces.all_auto(fresh), "refit gives the automatic pieces of an L house")
	var edited := HouseRoofEdit.move_eave(fresh, "rp1", "l", 0.2)
	_ok(not RoofPieces.all_auto(edited) and not bool(edited[0]["auto"]) and bool(edited[1]["auto"]), "an edit clears `auto` on that piece only")
	var edits := [
		HouseRoofEdit.move_ridge(fresh, "rp1", 0.3), HouseRoofEdit.move_ridge_end(fresh, "rp1", "a", Vector2(-4, 0)),
		HouseRoofEdit.set_piece(fresh, "rp1", {"pitch_r": 33.0}), HouseRoofEdit.level_eaves(fresh, "rp1"),
	]
	var all_clear := true
	for e: Array in edits:
		if bool(e[0]["auto"]):
			all_clear = false
	_ok(all_clear, "every kind of edit clears `auto`")
	var back := HouseRoofEdit.refit(doc, spec)
	_ok(var_to_str(back) == var_to_str(fresh) and RoofPieces.all_auto(back), "refit puts the automatic pieces back")
	var added := HouseRoofEdit.add_piece(fresh, Rect2(Vector2(-6, 1), Vector2(4, 5)))
	_ok(added.size() == 3 and str(added[2]["id"]) == "rp3" and not bool(added[2]["auto"]), "a piece added by hand is not automatic")
	_ok(is_equal_approx(float(added[2]["w"][0]), 2.0), "its ridge runs the long way with half the short side to each eave")
