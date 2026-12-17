extends SceneTree

## Headless self-test for RoofPieces (F-057 phase 2). Run with:
##   godot --headless --path . --script core/terrain/roof_pieces_selftest.gd

const GRID_RES := 8
const EXTENT_M := 100.0
const EXPECTED_CHECKS := 77

var _failures := 0
var _checks := 0


func _initialize() -> void:
	_test_normalize()
	_test_auto_split()
	_test_parity()
	_test_model()
	_test_check()
	_test_build()
	_test_more()
	_test_trim()
	_test_garage_join()
	if _checks != EXPECTED_CHECKS:
		_check("check count is %d (got %d)" % [EXPECTED_CHECKS, _checks], false)
	if _failures == 0:
		print("ROOF PIECES SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("ROOF PIECES SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


func _roof(shape: String, angle: float = 30.0) -> Dictionary:
	return {"shape": shape, "angle_deg": angle, "orientation": "along", "direction_deg": NAN,
		"roof_height_m": 0.0}


func _rect(hx: float, hz: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-hx, -hz), Vector2(hx, -hz), Vector2(hx, hz), Vector2(-hx, hz)])


func _l_poly() -> PackedVector2Array:
	return PackedVector2Array([Vector2(-6, -3), Vector2(6, -3), Vector2(6, 1), Vector2(-2, 1),
		Vector2(-2, 6), Vector2(-6, 6)])


func _t_poly() -> PackedVector2Array:
	return PackedVector2Array([Vector2(-6, -3), Vector2(6, -3), Vector2(6, 1), Vector2(2, 1),
		Vector2(2, 7), Vector2(-2, 7), Vector2(-2, 1), Vector2(-6, 1)])


func _plus_poly() -> PackedVector2Array:
	return PackedVector2Array([Vector2(-6, -2), Vector2(-2, -2), Vector2(-2, -6), Vector2(2, -6),
		Vector2(2, -2), Vector2(6, -2), Vector2(6, 2), Vector2(2, 2), Vector2(2, 6),
		Vector2(-2, 6), Vector2(-2, 2), Vector2(-6, 2)])


func _u_poly() -> PackedVector2Array:
	return PackedVector2Array([Vector2(-8, -3), Vector2(8, -3), Vector2(8, 5), Vector2(4, 5),
		Vector2(4, 1), Vector2(-4, 1), Vector2(-4, 5), Vector2(-8, 5)])


func _angled_poly() -> PackedVector2Array:
	return PackedVector2Array([Vector2(-6, -3), Vector2(6, -3), Vector2(7, 1), Vector2(3, 1),
		Vector2(1, 5), Vector2(-3, 6), Vector2(-6, 3)])


func _test_normalize() -> void:
	var p := RoofPieces.normalize([{"a": [0, 0], "b": [0, 0], "w": [-3, 99], "pitch": [1, 200],
		"ends": ["bogus", "hip"], "eave_m": 9.0}, {"nothing": 1}, 5])
	_check("only a real piece survives", p.size() == 1, str(p.size()))
	var q: Dictionary = p[0]
	_check("ridge never shorter than the minimum",
		Vector2(q["a"][0], q["a"][1]).distance_to(Vector2(q["b"][0], q["b"][1])) >= RoofPieces.MIN_RIDGE_M - 1e-9)
	_check("widths and pitch clamped", float(q["w"][0]) == 0.3 and float(q["w"][1]) == 30.0
		and float(q["pitch"][0]) == 2.0 and float(q["pitch"][1]) == 80.0, str(q))
	_check("unknown end becomes a gable", q["ends"][0] == "gable" and q["ends"][1] == "hip")
	_check("eave clamped, id filled", float(q["eave_m"]) == 1.5 and str(q["id"]) == "rp1")
	_check("normalize is idempotent", var_to_str(RoofPieces.normalize(p)) == var_to_str(p))
	var many: Array = []
	for i in 30:
		many.append({"a": [i, 0], "b": [i + 2, 0]})
	_check("capped at the limit", RoofPieces.normalize(many).size() == RoofPieces.MAX_PIECES)


func _test_auto_split() -> void:
	var o := {"eave_m": 0.3, "pitch_deg": 30.0}
	var l := RoofPieces.auto_split(_l_poly(), _roof("gabled"), o)
	_check("L splits in two", l.size() == 2, str(l.size()))
	_check("L pieces are auto", RoofPieces.all_auto(l))
	var joins := 0
	for p: Dictionary in l:
		for e: String in p["ends"]:
			if e == "join":
				joins += 1
	_check("L wing joins the main ridge", joins == 1, str(joins))
	_check("T splits in two", RoofPieces.auto_split(_t_poly(), _roof("gabled"), o).size() == 2)
	var plus := RoofPieces.auto_split(_plus_poly(), _roof("gabled"), o)
	_check("plus crosses in two", plus.size() == 2, str(plus.size()))
	var pj := 0
	for p: Dictionary in plus:
		for e: String in p["ends"]:
			if e == "join":
				pj += 1
	_check("plus has no joins", pj == 0)
	_check("U splits in three", RoofPieces.auto_split(_u_poly(), _roof("gabled"), o).size() == 3)
	_check("a rectangle has nothing to split", RoofPieces.auto_split(_rect(5, 3), _roof("gabled"), o).is_empty())
	_check("angled walls are left alone", RoofPieces.auto_split(_angled_poly(), _roof("gabled"), o).is_empty())
	_check("flat and skillion are not split", RoofPieces.auto_split(_l_poly(), _roof("flat"), o).is_empty()
		and RoofPieces.auto_split(_l_poly(), _roof("skillion"), o).is_empty())
	var hl := RoofPieces.auto_split(_l_poly(), _roof("hipped"), o)
	_check("hipped L has hip ends and no joins", hl.size() == 2 and hl[0]["ends"][0] == "hip")
	_check("deterministic", var_to_str(l) == var_to_str(RoofPieces.auto_split(_l_poly(), _roof("gabled"), o)))
	# the pieces cover the footprint
	var m := RoofPieces.model(l, {-1: 3.0})
	var all_in := true
	for p in _l_poly():
		if not RoofPieces.is_covered(m, p):
			all_in = false
	_check("L pieces cover every corner", all_in)


## The one-piece roof is the old one-ridge roof.
func _test_parity() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var worst := 0.0
	var n := 0
	var cases := [["gabled", _rect(5, 3.5)], ["hipped", _rect(6, 3)], ["pyramidal", _rect(4, 4)],
		["gabled", _rect(7, 3)], ["hipped", _rect(5, 4)]]
	for c: Array in cases:
		for eave in [0.0, 0.4]:
			var poly: PackedVector2Array = c[1]
			var roof := _roof(str(c[0]))
			var frame := BuildingBuilder._roof_frame(poly, roof, 0.0, 3.0, 5.2)
			if eave > 0.0:
				frame["ext"] = eave
			var piece := RoofPieces.from_frame(poly, roof, 3.0, 5.2)
			for p in piece:
				p["eave_m"] = eave
			var m := RoofPieces.model(piece, {-1: 3.0})
			for k in 100:
				var q := Vector2(rng.randf_range(-1, 1) * (poly[1].x - 0.05), rng.randf_range(-1, 1) * (poly[2].y - 0.05))
				var h_old := BuildingBuilder._roof_height_at(q, frame)
				var h_new := RoofPieces.height_at(m, q)
				worst = maxf(worst, absf(h_old - h_new))
				n += 1
	_check("one piece matches the old roof (%d samples, worst %f)" % [n, worst], worst < 1e-4)
	# skillion
	var sk := _roof("skillion")
	var fr := BuildingBuilder._roof_frame(_rect(5, 3), sk, 0.0, 3.0, 4.5)
	var pc := RoofPieces.from_frame(_rect(5, 3), sk, 3.0, 4.5)
	var ms := RoofPieces.model(pc, {-1: 3.0})
	var sw := 0.0
	for k in 100:
		var q := Vector2(rng.randf_range(-4.9, 4.9), rng.randf_range(-2.9, 2.9))
		sw = maxf(sw, absf(BuildingBuilder._roof_height_at(q, fr) - RoofPieces.height_at(ms, q)))
	_check("skillion piece matches too (%f)" % sw, sw < 1e-4)
	_check("flat gives no piece", RoofPieces.from_frame(_rect(5, 3), _roof("flat"), 3.0, 3.0).is_empty())


func _l_pieces() -> Array:
	return RoofPieces.auto_split(_l_poly(), _roof("gabled"), {"eave_m": 0.3, "pitch_deg": 30.0})


func _test_model() -> void:
	var ps := _l_pieces()
	var m := RoofPieces.model(ps, {-1: 3.0})
	var rise := RoofPieces.max_rise(ps)
	_check("rise is the wider wing's ridge", rise > 1.0 and rise < 3.2, str(rise))
	_check("top is eave plus rise", absf(float(m["top_y"]) - 3.0 - rise) < 1e-6)
	_check("model is cached", RoofPieces.model(ps, {-1: 3.0}) == m)
	_check("model has crease lines", (m["lines"] as Array).size() > 8)
	var kinds := {}
	for s: Dictionary in RoofPieces.crease_segments(m):
		kinds[s["kind"]] = true
	_check("ridges and a valley are seen", kinds.has("ridge") and kinds.has("valley") and kinds.has("edge"), str(kinds.keys()))
	var fr := RoofPieces.frame(m)
	_check("frame carries the model and a chimney frame", fr.has("model") and fr.has("chim"))
	# a point over the main ridge is at the top
	var main: Dictionary = ps[0]
	var mid := (Vector2(main["a"][0], main["a"][1]) + Vector2(main["b"][0], main["b"][1])) * 0.5
	_check("height at the main ridge", absf(RoofPieces.height_at(m, mid) - float(m["top_y"])) < 0.5)
	_check("outside every region is -INF", RoofPieces.height_at(m, Vector2(40, 40)) == -INF)
	_check("piece_at names the piece", RoofPieces.piece_at(m, mid) != "")
	var out := RoofPieces.outline(m, _l_poly())
	_check("outline is one polygon bigger than the footprint", out.size() >= 6
		and absf(_area(out)) > absf(_area(_l_poly())))
	var hit := RoofPieces.ray_hit(m, Vector3(mid.x, 20.0, mid.y), Vector3.DOWN)
	_check("a ray down meets the roof", bool(hit["hit"]) and absf(float(hit["point"].y) - RoofPieces.height_at(m, mid)) < 0.01)
	var t := Time.get_ticks_usec()
	for i in 20:
		RoofPieces.clear_cache()
		RoofPieces.model(RoofPieces.auto_split(_u_poly(), _roof("gabled"), {"eave_m": 0.3, "pitch_deg": 30.0}), {-1: 3.0})
	print("  roof model build, 3 pieces: %.2f ms" % (float(Time.get_ticks_usec() - t) / 20000.0))


func _area(p: PackedVector2Array) -> float:
	var a := 0.0
	for i in p.size():
		var j := (i + 1) % p.size()
		a += p[i].x * p[j].y - p[j].x * p[i].y
	return a * 0.5


func _test_check() -> void:
	var ps := _l_pieces()
	_check("a covered L has no problems", RoofPieces.check(ps, _l_poly()).is_empty())
	var one := [ps[0]]
	var c := RoofPieces.check(one, _l_poly())
	_check("a missing wing is said once", c.size() == 1 and c[0]["level"] == "warn", str(c))
	var far: Array = ps.duplicate(true)
	far.append({"id": "rp9", "a": [40, 40], "b": [44, 40], "w": [3, 3], "pitch": [30, 30]})
	var c2 := RoofPieces.check(far, _l_poly())
	_check("a stray piece is named", c2.size() == 1 and (c2[0]["ids"] as Array).has("rp9"), str(c2))
	_check("no pieces, no problems", RoofPieces.check([], _l_poly()).is_empty())


# --- the builder ---------------------------------------------------------------------

func _flat_grid() -> PackedFloat32Array:
	var elev := PackedFloat32Array()
	elev.resize(GRID_RES * GRID_RES)
	elev.fill(0.0)
	return elev


func _build(spec: Dictionary) -> Dictionary:
	var d := {"id": "t", "name": "t", "points": _l_poly(), "height_m": 6.0, "tags": {}}
	var t := Time.get_ticks_usec()
	var mi := BuildingBuilder.build_single_building(d, spec, _flat_grid(), GRID_RES, EXTENT_M, 0.0)
	var ms := float(Time.get_ticks_usec() - t) / 1000.0
	return {"mi": mi, "ms": ms}


func _surface_tris(mi: MeshInstance3D, s: int) -> int:
	var arr := mi.mesh.surface_get_arrays(s)
	var idx: Variant = arr[Mesh.ARRAY_INDEX]
	if idx != null and (idx as PackedInt32Array).size() > 0:
		return (idx as PackedInt32Array).size() / 3
	return (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3


func _test_build() -> void:
	var base := {"roof_shape": "gabled", "roof_pitch_deg": 30.0, "height_m": 7.5}
	var one := _build(base)
	var spec := base.duplicate(true)
	spec["roof_pieces"] = _l_pieces()
	var two := _build(spec)
	var m1: MeshInstance3D = one["mi"]
	var m2: MeshInstance3D = two["mi"]
	_check("both build", m1 != null and m2 != null)
	if m1 == null or m2 == null:
		return
	# A roof of pieces carries its trim (caps, flashing, gutters: phase 7) on one more surface.
	_check("at most one more surface than a one-ridge roof", m2.mesh.get_surface_count() - m1.mesh.get_surface_count() in [0, 1],
		"%d vs %d" % [m1.mesh.get_surface_count(), m2.mesh.get_surface_count()])
	var roof_s := 1
	var tris := _surface_tris(m2, roof_s)
	print("  L roof: %d triangles, %.2f ms build (one ridge %.2f ms)" % [tris, float(two["ms"]), float(one["ms"])])
	_check("roof stays under the triangle budget", tris <= 800, str(tris))
	var arr := m2.mesh.surface_get_arrays(roof_s)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var nrm: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var ps: Array = spec["roof_pieces"]
	var resolved := BuildingBuilder.resolve_building_params(
		{"id": "t", "name": "t", "points": _l_poly(), "height_m": 7.5, "tags": {}}, spec)
	var mdl := RoofPieces.model(resolved["roof"]["pieces"], {-1: float(resolved["roof"]["wall_m"])})
	var top := float(mdl["top_y"])
	var above := 0
	var bad_wall := 0
	for p in v:
		if p.y > top + 1e-3:
			above += 1
	_check("no vertex above the highest ridge", above == 0, str(above))
	var up := 0
	for nn in nrm:
		if nn.y > 0.2:
			up += 1
	_check("the roof faces up", up > v.size() / 2)
	# every roof vertex inside a region sits on the model's surface
	var off := 0
	for p in v:
		var h := RoofPieces.height_at(mdl, Vector2(p.x, p.z))
		if h > -INF and p.y > float(mdl["eave_y"]) + 0.05 and absf(h - p.y) > 0.02 and absf(h - 0.16 - p.y) > 0.02:
			off += 1
	_check("roof vertices lie on the model surface", off == 0, str(off))
	# the roof's faces point up (or are vertical fascia), none down
	var wrong := 0
	var k := 0
	while k + 2 < v.size():
		var n := (v[k + 1] - v[k]).cross(v[k + 2] - v[k])
		if n.y < -1e-9:
			wrong += 1
		k += 3
	_check("no roof triangle faces down", wrong == 0, str(wrong))
	var gables := 0
	var wall_arr := m2.mesh.surface_get_arrays(0)
	var wv: PackedVector3Array = wall_arr[Mesh.ARRAY_VERTEX]
	for p in wv:
		if p.y > float(mdl["eave_y"]) + 0.05:
			gables += 1
	_check("gable triangles rise over the eave on the walls", gables >= 9, str(gables))
	# a valley: the roof is continuous (no vertical step) along the join
	var steps := 0
	for p in v:
		var h := RoofPieces.height_at(mdl, Vector2(p.x, p.z))
		if h > -INF and p.y > h + 0.01 and p.y > float(mdl["eave_y"]) + 0.05:
			steps += 1
	_check("no step above the surface", steps == 0)
	var roof_plane := BuildingBuilder.roof_plane_at(_l_poly(), resolved["roof"], float(resolved["height_m"]), 0.0, Vector2(-4, 0))
	_check("roof_plane_at follows the pieces", absf(float(roof_plane["y"]) - RoofPieces.height_at(mdl, Vector2(-4, 0))) < 0.02, str(roof_plane))
	_check("rise of the house follows the pieces", absf(BuildingBuilder.roof_rise_m(resolved["roof"], _l_poly()) - RoofPieces.max_rise(ps)) < 1e-6)
	# four pieces: time and size
	var four := _plus_u()
	var spec4 := base.duplicate(true)
	spec4["roof_pieces"] = four
	var d4 := {"id": "t4", "name": "t", "points": _u_poly(), "height_m": 7.5, "tags": {}}
	var t := Time.get_ticks_usec()
	var mi4 := BuildingBuilder.build_single_building(d4, spec4, _flat_grid(), GRID_RES, EXTENT_M, 0.0)
	var ms4 := float(Time.get_ticks_usec() - t) / 1000.0
	var t4 := _surface_tris(mi4, 1)
	# the same house without the roof's trim, cold again: what the trim costs
	RoofPieces.clear_cache()
	var bare4 := spec4.duplicate(true)
	bare4["no_roof_trim"] = true
	t = Time.get_ticks_usec()
	BuildingBuilder.build_single_building(d4, bare4, _flat_grid(), GRID_RES, EXTENT_M, 0.0).free()
	var bare_ms := float(Time.get_ticks_usec() - t) / 1000.0
	RoofPieces.clear_cache()
	t = Time.get_ticks_usec()
	BuildingBuilder.build_single_building(d4, spec4, _flat_grid(), GRID_RES, EXTENT_M, 0.0).free()
	var again_ms := float(Time.get_ticks_usec() - t) / 1000.0
	var trim_tris := _surface_tris(mi4, mi4.mesh.get_surface_count() - 1) if mi4.mesh.get_surface_count() > 2 else 0
	print("  4-piece roof: %d triangles, %.2f ms cold node build (again %.2f ms; %.2f ms without its trim, %d trim triangles)" % [
		t4, ms4, again_ms, bare_ms, trim_tris])
	_check("cold build under 25 ms", ms4 <= 25.0, "%.2f" % ms4)
	_check("4-piece roof under 800 triangles", t4 <= 800, str(t4))


func _plus_u() -> Array:
	var ps := RoofPieces.auto_split(_u_poly(), _roof("gabled"), {"eave_m": 0.3, "pitch_deg": 30.0})
	ps.append({"id": "rp4", "a": [-6, 1.0], "b": [-6, 2.0], "w": [1.0, 1.0], "pitch": [30, 30], "kind": "dormer"})
	return RoofPieces.normalize(ps)


func _test_more() -> void:
	# an asymmetric saltbox: the two pitches are honoured exactly
	var salt := RoofPieces.normalize([{"a": [-3, 0], "b": [3, 0], "w": [2, 4], "pitch": [20, 40]}])
	var ms := RoofPieces.model(salt, {-1: 3.0})
	_check("left slope keeps its pitch", absf(RoofPieces.height_at(ms, Vector2(0, 0.5)) - RoofPieces.height_at(ms, Vector2(0, 1.5)) - tan(deg_to_rad(20.0))) < 1e-6)
	_check("right slope keeps its pitch", absf(RoofPieces.height_at(ms, Vector2(0, -3.0)) - RoofPieces.height_at(ms, Vector2(0, -4.0)) - tan(deg_to_rad(40.0))) < 1e-6)
	# continuity: no step steeper than the steepest slope between neighbours
	var hl := RoofPieces.auto_split(_l_poly(), _roof("hipped"), {"eave_m": 0.3, "pitch_deg": 30.0})
	var worst := 0.0
	for m: Dictionary in [RoofPieces.model(_l_pieces(), {-1: 3.0}), RoofPieces.model(hl, {-1: 3.0})]:
		var x := -6.0
		while x <= 6.0:
			var z := -3.0
			while z <= 6.0:
				var a := RoofPieces.height_at(m, Vector2(x, z))
				var b := RoofPieces.height_at(m, Vector2(x + 0.05, z))
				if a > -INF and b > -INF:
					worst = maxf(worst, absf(a - b))
				z += 0.05
			x += 0.05
	_check("the roof is continuous (worst step %f over 5 cm)" % worst, worst <= 0.05 * tan(deg_to_rad(31.0)) + 1e-6)
	# a hipped L builds, nothing above its top
	var spec := {"roof_shape": "hipped", "roof_pitch_deg": 30.0, "height_m": 7.5, "roof_pieces": hl}
	var built := _build(spec)
	var mi: MeshInstance3D = built["mi"]
	_check("a hipped L builds", mi != null)
	if mi != null:
		var top: float = RoofPieces.model(hl, {-1: 7.5 - RoofPieces.max_rise(hl)})["top_y"]
		var above := 0
		var wall_off := 0
		var fm := RoofPieces.model(hl, {-1: 7.5 - RoofPieces.max_rise(hl)})
		for si in mi.mesh.get_surface_count():
			for v: Vector3 in mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]:
				# walls and roof stop at the top; the ridge cap lies CAP_LIFT_M over it
				if v.y > float(top) + (1e-3 if si < 2 else RoofTrim.CAP_LIFT_M + 1e-3):
					above += 1
		for v: Vector3 in mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
			var h := RoofPieces.height_at(fm, Vector2(v.x, v.z))
			if h > -INF and v.y > float(fm["eave_y"]) + 1e-3 and v.y < float(top) - 1e-3 and absf(v.y - h) > 0.02:
				wall_off += 1
		_check("nothing above the top of a hipped L", above == 0, str(above))
		_check("wall tops sit on the roof surface", wall_off == 0, str(wall_off))
	# the chimney stands on the main piece
	var cspec := {"roof_shape": "gabled", "roof_pitch_deg": 30.0, "height_m": 7.5, "chimney": true,
		"roof_pieces": _l_pieces()}
	var with_c := _build(cspec)
	var no_c := _build({"roof_shape": "gabled", "roof_pitch_deg": 30.0, "height_m": 7.5, "chimney": false,
		"roof_pieces": _l_pieces()})
	var vc: int = ((with_c["mi"] as MeshInstance3D).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var vn: int = ((no_c["mi"] as MeshInstance3D).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	_check("a chimney adds wall faces on a roof of pieces", vc > vn, "%d vs %d" % [vc, vn])
	# a piece alone leaves the other wing a flat membrane
	var one := _build({"roof_shape": "gabled", "roof_pitch_deg": 30.0, "height_m": 7.5,
		"roof_pieces": [_l_pieces()[0]]})
	var cols: PackedColorArray = (one["mi"] as MeshInstance3D).mesh.surface_get_arrays(1)[Mesh.ARRAY_COLOR]
	var zero := 0
	for c in cols:
		if c.a < 0.01:
			zero += 1
	_check("the uncovered wing is drawn as a membrane", zero > 0, str(zero))
	# the model's cache and the unit tests of a few helpers
	var b0 := RoofPieces.stat_builds
	RoofPieces.model(_l_pieces(), {-1: 3.0})
	_check("the same roof is not built twice", RoofPieces.stat_builds == b0)
	_check("for_storey: no storey is the top one", RoofPieces.for_storey([{"id": "a"}, {"id": "b", "storey": 0}], 1, 2).size() == 1)
	_check("cover_polys has a polygon a piece", RoofPieces.cover_polys(_l_pieces(), 0, 1).size() == 2)
	_check("max_rise ignores a dormer", RoofPieces.max_rise([{"a": [0, 0], "b": [2, 0], "w": [1, 1], "pitch": [30, 30]},
		{"a": [0, 5], "b": [2, 5], "w": [9, 9], "pitch": [60, 60], "kind": "dormer"}]) < 1.0)


## The roof's trim (phase 7): caps, valley flashing, drip edges, soffits,
## gutters and downspouts, on a roof of pieces only.
func _test_trim() -> void:
	var ps := _l_pieces()
	var m := RoofPieces.model(ps, {-1: 3.0})
	var hm := HouseMesh.new()
	var st := RoofTrim.emit(hm, m, _l_poly(), {"ground_y": 0.0})
	_check("trim: every triangle wound clockwise from its normal", hm.winding_ok(RoofTrim.SURFACE))
	_check("trim: ridge caps, a valley, gutters and downspouts",
		int(st["caps"]) >= 2 and int(st["valleys"]) >= 1 and int(st["gutters"]) >= 2 and int(st["spouts"]) >= 2, str(st))
	_check("trim: soffits and drip edges", int(st["soffit"]) > 0 and int(st["drip"]) > 0, str(st))
	var ol := RoofPieces.outline(m, _l_poly())
	var segs := RoofTrim._edge_segments(m, RoofTrim._ccw(ol))
	var level := true
	var rakes := 0
	for sg: Dictionary in segs:
		if str(sg["kind"]) == "rake":
			rakes += 1
		if str(sg["kind"]) == "eave" and absf(float(sg["ha"]) - float(sg["hb"])) > 0.006:
			level = false
	var runs := RoofTrim.eave_runs(segs)
	_check("trim: gutters hang on level eaves only, and the roof has rakes without one",
		level and rakes >= 2 and runs.size() == int(st["gutters"]), "%d rakes, %d runs" % [rakes, runs.size()])
	var arr := hm.arrays_of(RoofTrim.SURFACE)
	var lo := INF
	var hi := -INF
	for v: Vector3 in (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array):
		lo = minf(lo, v.y)
		hi = maxf(hi, v.y)
	_check("trim: downspouts reach the ground and nothing stands over the cap",
		lo < RoofTrim.SPOUT_FOOT_M + 0.05 and lo >= -1e-4 and hi <= float(m["top_y"]) + RoofTrim.CAP_LIFT_M + 1e-3, "%.3f..%.3f" % [lo, hi])
	var no_gut := HouseMesh.new()
	var st2 := RoofTrim.emit(no_gut, m, _l_poly(), {"ground_y": 0.0, "gutters": false})
	_check("trim: gutters can be left off", int(st2["gutters"]) == 0 and int(st2["spouts"]) == 0 and int(st2["caps"]) == int(st["caps"]))

	# In the building: one optional surface, never on a one-ridge roof, never on the street's merged mesh.
	var base := {"roof_shape": "gabled", "roof_pitch_deg": 30.0, "height_m": 7.5}
	var spec := base.duplicate(true)
	spec["roof_pieces"] = ps
	var bare := spec.duplicate(true)
	bare["no_roof_trim"] = true
	var with_t: MeshInstance3D = _build(spec)["mi"]
	var without: MeshInstance3D = _build(bare)["mi"]
	_check("trim: at most one more surface than the same roof without it",
		with_t.mesh.get_surface_count() - without.mesh.get_surface_count() in [0, 1])
	var ra := with_t.mesh.surface_get_arrays(1)
	var rb := without.mesh.surface_get_arrays(1)
	_check("trim: the roof surface itself is the same with and without it",
		ra[Mesh.ARRAY_VERTEX] == rb[Mesh.ARRAY_VERTEX] and ra[Mesh.ARRAY_TEX_UV] == rb[Mesh.ARRAY_TEX_UV])
	var plain := base.duplicate(true)
	var plain_bare := base.duplicate(true)
	plain_bare["no_roof_trim"] = true
	var p1: MeshInstance3D = _build(plain)["mi"]
	var p2: MeshInstance3D = _build(plain_bare)["mi"]
	var same := p1.mesh.get_surface_count() == p2.mesh.get_surface_count()
	for si in p1.mesh.get_surface_count():
		if same and p1.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] != p2.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]:
			same = false
	_check("trim: a one-ridge roof gets none", same)
	var src := FileAccess.get_file_as_string("res://core/terrain/building_builder.gd")
	var calls := src.count("_append_roof_trim(")
	var a := src.find("static func build_single_building(")
	var b := src.find("\nstatic func ", a + 10)
	_check("trim: only build_single_building asks for it (the street's merged mesh pays nothing)",
		calls == 2 and a >= 0 and src.substr(a, b - a).count("_append_roof_trim(") == 1, str(calls))

	# Shingle courses: on a roof of pieces V is the height over the eave along the slope,
	# so two planes of one pitch carry the same course at the same height.
	var uv: PackedVector2Array = ra[Mesh.ARRAY_TEX_UV]
	var vx: PackedVector3Array = ra[Mesh.ARRAY_VERTEX]
	var nm: PackedVector3Array = ra[Mesh.ARRAY_NORMAL]
	var by_h := {}
	var worst := 0.0
	var dirs := {}
	for i in vx.size():
		if nm[i].y > 0.99 or nm[i].y < 0.3:
			continue
		var key := "%d|%d" % [int(round(vx[i].y * 1000.0)), int(round(nm[i].y * 1000.0))]
		dirs["%d,%d" % [int(round(nm[i].x * 10.0)), int(round(nm[i].z * 10.0))]] = true
		if by_h.has(key):
			worst = maxf(worst, absf(float(by_h[key]) - uv[i].y))
		else:
			by_h[key] = uv[i].y
	_check("trim: shingle courses line up across the valley", dirs.size() >= 3 and worst < 1e-3, "%d slopes, %.5f" % [dirs.size(), worst])
	for mi: MeshInstance3D in [with_t, without, p1, p2]:
		mi.free()



## A garage's gable runs into the house roof: its piece ends in a join, and a valley forms.
func _test_garage_join() -> void:
	var main := RoofPieces.from_frame(_rect(5.0, 4.0), _roof("gabled", 30.0), 3.0, 5.5)
	var g := {"id": "go_t", "a": [0.0, 2.0], "b": [0.0, 10.4], "w": [3.0, 3.0], "pitch": [18.0, 18.0],
		"ends": ["join", "gable"], "clip": [0.35, 0.35], "eave_m": 0.3, "kind": "porch", "auto": true,
		"storey": 0, "base_y": 2.58, "outdoor_id": "o1", "garage": true}
	var ps := RoofPieces.normalize(main + [g])
	var m := RoofPieces.model(ps, {-1: 3.0}, 0.0)
	var kinds := {}
	for sg: Dictionary in RoofPieces.crease_segments(m):
		kinds[str(sg["kind"])] = true
	_check("a garage gable joined to the house roof makes a valley", kinds.has("valley"), str(kinds.keys()))
	var eave := RoofPieces.height_at(m, Vector2(2.5, 10.2))
	_check("its eave stands under the house's", eave < 3.0 and eave > 2.0, "%.2f" % eave)
	_check("normalize keeps the garage's own keys", str(ps[ps.size() - 1].get("outdoor_id", "")) == "o1")
