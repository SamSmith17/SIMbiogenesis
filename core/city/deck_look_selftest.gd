extends SceneTree

## Offline checks of what bridges look like (F-058 phase 5c): which barrier and which
## material, a barrier along every edge and none across a ramp's mouth, joints, wing
## walls, paving, the shadow's box, and the shader's text. Made-up roads only.
##   Godot --headless --path . --script core/city/deck_look_selftest.gd

const EXPECTED_CHECKS := 42

var _n := 0
var _fail := 0


func _initialize() -> void:
	_test_rules()
	_test_barriers()
	_test_deck()
	_test_motorway()
	_test_ramp_mouth()
	_test_small()
	_test_paving()
	_test_paint()
	_test_shader()
	if _n != EXPECTED_CHECKS:
		_ok(false, "check count %d, expected %d" % [_n, EXPECTED_CHECKS])
	print("deck_look_selftest: %d checks, %d failed -> %s" % [_n, _fail, "PASS" if _fail == 0 else "FAIL"])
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
func _over(c: Vector2, dir: Vector2, h: float, cls: String, more: Dictionary = {}) -> Array:
	var t := {"highway": cls}
	var b := t.duplicate()
	b.merge({"bridge": "yes", "layer": "1"})
	b.merge(more)
	return [_line(c - dir * 300.0, c - dir * h, t), _line(c - dir * h, c + dir * h, b, 1000.0), _line(c + dir * h, c + dir * 300.0, t)]


func _solve(roads: Array, fn: Callable, finished := false) -> Dictionary:
	var gr := StreetGround.make(WaterGroundSampler.from_fn(fn), TerrainEditTiles.new(), TerrainEditTiles.new())
	var net := StreetNet.build(roads, Vector2.ZERO, 600.0)
	DeckProfile.mark(net, [])
	StreetProfile.run(net, gr)
	var dk := DeckProfile.run(net, gr, [])
	var st := DeckBuilder.build(net, dk, gr, [], gr if finished else null)
	return {"net": net, "gr": gr, "decks": dk, "stats": st}


func _flat(_x: float, _z: float) -> float:
	return 10.0


## Triangles whose winding does not match their normal (Godot's front is clockwise).
func _bad(a: Array) -> int:
	var v: PackedVector3Array = a[0]
	var nn: PackedVector3Array = a[1]
	var bad := 0
	for i in range(0, v.size(), 3):
		var x := (v[i + 1] - v[i]).cross(v[i + 2] - v[i])
		if x.length_squared() > 1e-12 and x.dot(nn[i]) >= 0.0:
			bad += 1
	return bad


## Edges of a triangle list that are not shared by exactly two triangles.
func _loose_edges(v: PackedVector3Array) -> int:
	var seen := {}
	for i in range(0, v.size(), 3):
		for k in 3:
			var a := v[i + k].snapped(Vector3(0.001, 0.001, 0.001))
			var b := v[i + (k + 1) % 3].snapped(Vector3(0.001, 0.001, 0.001))
			var key := [a, b] if (a.x < b.x or (a.x == b.x and (a.y < b.y or (a.y == b.y and a.z < b.z)))) else [b, a]
			seen[key] = int(seen.get(key, 0)) + 1
	var loose := 0
	for key: Array in seen:
		if int(seen[key]) != 2:
			loose += 1
	return loose


func _kind(c: Color) -> int:
	return roundi(c.r * 255.0)


## How many vertices of each kind an array has.
func _kinds(a: Array) -> Dictionary:
	var out := {}
	for c: Color in (a[3] as PackedColorArray):
		out[_kind(c)] = int(out.get(_kind(c), 0)) + 1
	return out


## A deck's point `lat` across at index i.
func _at(d: Dictionary, i: int, lat: float) -> Vector3:
	var p: Vector2 = (d["pts"] as PackedVector2Array)[i] + (d["n"][i] as Vector2) * lat
	return Vector3(p.x, float(d["y"][i]) + float(d["t"][i]) * lat, p.y)


## Over one deck's edge segments where `open` is `want`: [those with a barrier standing
## at both ends, those without, those with any of it strictly between their ends].
func _railed(d: Dictionary, want: int) -> Array:
	var mv: PackedVector3Array = d["arrays"]["metal"][0]
	var mc: PackedColorArray = d["arrays"]["metal"][3]
	var tall: Array = []
	for i in mv.size():
		if _kind(mc[i]) != DeckBuilder.K_JOINT:
			tall.append(mv[i])
	var with := 0
	var without := 0
	var inside := 0
	var m := float(d["w"]) - 0.25
	for k in 2:
		var sd := 1.0 if k == 0 else -1.0
		var open: PackedByteArray = d["open"][k]
		for i in open.size():
			if int(open[i]) != want:
				continue
			var a := _at(d, i, m * sd)
			var b := _at(d, i + 1, m * sd)
			var ab := Vector2(b.x - a.x, b.z - a.z)
			var at_a := false
			var at_b := false
			var mid := false
			for v: Vector3 in tall:
				if v.y < minf(a.y, b.y) + 0.3 or v.y > maxf(a.y, b.y) + 1.6:
					continue
				var av := Vector2(v.x - a.x, v.z - a.z)
				var u := av.dot(ab) / maxf(ab.length_squared(), 0.0001)
				if absf(av.cross(ab)) / maxf(ab.length(), 0.01) > 0.6:
					continue
				if absf(u) * ab.length() < 0.6:
					at_a = true
				elif absf(1.0 - u) * ab.length() < 0.6:
					at_b = true
				elif u > 0.0 and u < 1.0:
					mid = true
			if at_a and at_b:
				with += 1
			else:
				without += 1
			if mid:
				inside += 1
	return [with, without, inside]


func _test_rules() -> void:
	_ok(BarrierBuilder.kind_for("motorway") == BarrierBuilder.CONCRETE and BarrierBuilder.kind_for("trunk") == BarrierBuilder.CONCRETE,
		"a motorway's bridge has a concrete barrier")
	_ok(BarrierBuilder.kind_for("motorway_link") == BarrierBuilder.WBEAM and BarrierBuilder.kind_for("primary") == BarrierBuilder.WBEAM
		and BarrierBuilder.kind_for("secondary") == BarrierBuilder.WBEAM, "ramps and main roads a steel beam")
	_ok(BarrierBuilder.kind_for("residential") == BarrierBuilder.PIPE and BarrierBuilder.kind_for("motorway", true) == BarrierBuilder.PIPE,
		"small bridges and footbridges a pipe rail")
	_ok(BarrierBuilder.runs(PackedByteArray([0, 0, 1, 1, 0])) == [[0, 2], [4, 5]] and BarrierBuilder.runs(PackedByteArray([1, 1])).is_empty()
		and BarrierBuilder.runs(PackedByteArray([0, 0, 0])) == [[0, 3]], "a barrier stops for a ramp's mouth and goes on past it")
	_ok(BarrierBuilder.bank_asks(2.5) and not BarrierBuilder.bank_asks(1.2), "a bank over 2 m is guarded, a low one is not")
	_ok(DeckBuilder.made_of("residential", 12.0, {}) == DeckBuilder.STEEL and DeckBuilder.made_of("motorway", 12.0, {}) == DeckBuilder.CONCRETE
		and DeckBuilder.made_of("secondary", 80.0, {}) == DeckBuilder.CONCRETE, "short bridges on small roads are steel, the rest concrete")
	_ok(DeckBuilder.made_of("motorway", 80.0, {"bridge:structure": "truss"}) == DeckBuilder.STEEL
		and DeckBuilder.made_of("residential", 12.0, {"material": "concrete"}) == DeckBuilder.CONCRETE
		and DeckBuilder.made_of("primary", 60.0, {"start_date": "1931-05"}) == DeckBuilder.STEEL
		and DeckBuilder.made_of("footway", 30.0, {}, true) == DeckBuilder.STEEL, "the mapped structure, material and age decide first")
	_ok(float(BarrierBuilder.FAR_M[BarrierBuilder.CONCRETE]) > float(BarrierBuilder.FAR_M[BarrierBuilder.WBEAM])
		and float(BarrierBuilder.FAR_M[BarrierBuilder.WBEAM]) > float(BarrierBuilder.FAR_M[BarrierBuilder.PIPE]), "the thinner the rail, the sooner it is left out")


func _test_barriers() -> void:
	var line := PackedVector3Array()
	var out := PackedVector3Array()
	for i in 11:
		line.append(Vector3(i * 4.0, 5.0, 0.0))
		out.append(Vector3(0, 0, 1))
	var bad := 0
	var tops := {}
	var tris := {}
	for kind: String in [BarrierBuilder.CONCRETE, BarrierBuilder.WBEAM, BarrierBuilder.PIPE]:
		var g := DeckBuilder.Geo.new()
		BarrierBuilder.emit(g, kind, line, out, 0.4)
		var a := g.arrays()
		bad += _bad(a)
		var top := -INF
		for v: Vector3 in (a[0] as PackedVector3Array):
			top = maxf(top, v.y - 5.0)
		tops[kind] = top
		tris[kind] = (a[0] as PackedVector3Array).size() / 3
		if (a[3] as PackedColorArray).size() != (a[0] as PackedVector3Array).size():
			bad += 1000
	_ok(bad == 0, "every barrier is wound to be seen from outside, a colour a vertex (%d not)" % bad)
	_ok(absf(float(tops[BarrierBuilder.CONCRETE]) - 0.81) < 0.01 and absf(float(tops[BarrierBuilder.WBEAM]) - 0.75) < 0.05
		and absf(float(tops[BarrierBuilder.PIPE]) - 1.08) < 0.05, "each as high as it is built (%s)" % [tops])
	_ok(int(tris[BarrierBuilder.CONCRETE]) <= 110 and int(tris[BarrierBuilder.WBEAM]) <= 260 and int(tris[BarrierBuilder.PIPE]) <= 520,
		"40 m of barrier is a few hundred triangles (%s)" % [tris])
	_ok(BarrierBuilder.posts(line, 3.8).size() == 12 and BarrierBuilder.posts(line, 2.0).size() == 21, "posts at their spacing, one at each end")
	var short := DeckBuilder.Geo.new()
	BarrierBuilder.emit(short, BarrierBuilder.WBEAM, PackedVector3Array([Vector3.ZERO]), PackedVector3Array([Vector3.BACK]), 0.0)
	_ok(short.v.is_empty(), "a single point is no barrier")


func _test_deck() -> void:
	var s := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 40.0, "secondary") + [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"})], _flat)
	var d: Dictionary = s["decks"][0]
	_ok(str(d["rail"]) == BarrierBuilder.WBEAM and str(d["made_of"]) == DeckBuilder.CONCRETE, "an 80 m secondary bridge: concrete, steel beams along it")
	var r := _railed(d, 0)
	_ok(int(r[0]) > 10 and int(r[1]) == 0, "a barrier along every edge with a drop (%d with, %d without)" % [int(r[0]), int(r[1])])
	var arr: Dictionary = d["arrays"]
	_ok(_bad(arr["concrete"]) == 0 and _bad(arr["metal"]) == 0 and _bad(arr["shadow"]) == 0, "concrete, barriers and shadow all wound right")
	var kc := _kinds(arr["concrete"])
	var km := _kinds(arr["metal"])
	_ok(kc.has(DeckBuilder.K_OPEN) and kc.has(DeckBuilder.K_UNDER) and kc.has(DeckBuilder.K_SHELTER) and not kc.has(DeckBuilder.K_GIRDER)
		and km.has(DeckBuilder.K_GALV) and int(km.get(DeckBuilder.K_JOINT, 0)) == 12, "every face says what it is; a joint at each end (%s, %s)" % [kc, km])
	var shade: PackedVector3Array = arr["shadow"][0]
	_ok(_loose_edges(shade) == 0 and shade.size() * 3 < (arr["concrete"][0] as PackedVector3Array).size(),
		"the shadow is cast by a closed box a third the size (%d loose, %d of %d)" % [_loose_edges(shade), shade.size(), (arr["concrete"][0] as PackedVector3Array).size()])
	var out := 0
	var w := float(d["w"])
	for v: Vector3 in shade:
		var h := StreetNet.nearest({"pts": d["pts"], "cum": _cum(d["pts"])}, Vector2(v.x, v.z))
		if absf(float(h[1])) > w - DeckBuilder.SHADE_INSET + 0.02:
			out += 1
	_ok(out == 0, "and it lies inside the deck's sides, so the edges do not shadow themselves (%d out)" % out)
	var top := -INF
	for v: Vector3 in (d["faces"] as PackedVector3Array):
		top = maxf(top, v.y)
	var deck_top := -INF
	for y: float in d["y"]:
		deck_top = maxf(deck_top, y)
	_ok(top <= deck_top + DeckBuilder.RAIL_H + 0.3, "the collider is the deck's own: nothing of the barrier's shape in it")
	# Rust at the bearings, water from the joints.
	var cv: PackedVector3Array = arr["concrete"][0]
	var cc: PackedColorArray = arr["concrete"][3]
	var rust_at_rest := 0.0
	var rust_mid := 0.0
	var run_top := 0.0
	var rests := [0.0, float(d["L"])]
	for q: Dictionary in d["piers"]:
		rests.append(float(q["s"]))
	for i in cv.size():
		if _kind(cc[i]) == DeckBuilder.K_UNDER:
			var sx := cv[i].x + 40.0
			var near := INF
			for rr: float in rests:
				near = minf(near, absf(sx - rr))
			if near < 0.5:
				rust_at_rest = maxf(rust_at_rest, cc[i].a)
			elif near > DeckBuilder.BEARING_M + 2.5:
				rust_mid = maxf(rust_mid, cc[i].a)
		elif _kind(cc[i]) == DeckBuilder.K_SHELTER:
			run_top = maxf(run_top, cc[i].b)
	_ok(rust_at_rest > 0.4 and rust_mid < 0.01, "beams rust where they rest, not between (%.2f, %.2f)" % [rust_at_rest, rust_mid])
	_ok(run_top > 0.9, "the end walls are marked for what runs down from the joint")
	var wing := 0
	for i in cv.size():
		if _kind(cc[i]) == DeckBuilder.K_OPEN and absf(cv[i].x) > 42.0:
			wing += 1
	_ok(wing >= 48, "wing walls beside both end walls (%d vertices past the ends)" % wing)
	var past := 0
	for v: Vector3 in (arr["metal"][0] as PackedVector3Array):
		if absf(v.x) > 46.0:
			past += 1
	_ok(past > 100, "the beams run on along the high banks it is reached by (%d vertices)" % past)
	_ok(int(s["stats"]["rail_tris"]) > 0 and int(s["stats"]["deck_tris"]) < 10000, "counted, and not heavy (%d deck, %d rail triangles)" % [int(s["stats"]["deck_tris"]), int(s["stats"]["rail_tris"])])


func _cum(pts: PackedVector2Array) -> PackedFloat32Array:
	var out := PackedFloat32Array([0.0])
	for i in range(1, pts.size()):
		out.append(out[i - 1] + pts[i - 1].distance_to(pts[i]))
	return out


func _test_motorway() -> void:
	var s := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 40.0, "motorway", {"oneway": "yes", "lanes": "2"}) + [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"})], _flat)
	var d: Dictionary = s["decks"][0]
	_ok(str(d["rail"]) == BarrierBuilder.CONCRETE, "a motorway bridge has the concrete barrier")
	var r := _railed(d, 0)
	var km := _kinds(d["arrays"]["metal"])
	_ok(int(r[1]) == 0 and km.has(DeckBuilder.K_OPEN), "all along both sides, of concrete (%d without)" % int(r[1]))
	var up := 0
	var cv: PackedVector3Array = d["arrays"]["concrete"][0]
	var deck_top := -INF
	for y: float in d["y"]:
		deck_top = maxf(deck_top, y)
	for v: Vector3 in cv:
		if absf(v.x) < 39.0 and v.y > deck_top + 0.05:
			up += 1
	_ok(up == 0, "it stands on the slab itself: no kerb under it (%d vertices)" % up)


func _test_ramp_mouth() -> void:
	# The fork is on the bridge itself: ramp and road both stand in the air.
	var t := {"highway": "primary", "oneway": "yes", "lanes": "2"}
	var b := t.duplicate()
	b.merge({"bridge": "yes", "layer": "1"})
	var rp := PackedVector2Array()
	for k in 16:
		var u := float(k) * 10.0
		rp.append(Vector2(-20, 0) + Vector2(u, u * 0.06 + u * u * 0.0022))
	var rt := {"highway": "motorway_link", "oneway": "yes", "lanes": "1"}
	var rb := rt.duplicate()
	rb.merge({"bridge": "yes", "layer": "1"})
	var s := _solve([_line(Vector2(-300, 0), Vector2(-60, 0), t), _line(Vector2(-60, 0), Vector2(-20, 0), b), _line(Vector2(-20, 0), Vector2(60, 0), b, 1000.0),
		_line(Vector2(60, 0), Vector2(300, 0), t), {"points": rp.slice(0, 7), "tags": rb}, {"points": rp.slice(6), "tags": rt},
		_line(Vector2(20, -300), Vector2(20, 300), {"highway": "secondary"})], _flat)
	var open := 0
	var across := 0
	var shut_without := 0
	for d: Dictionary in s["decks"]:
		for sd: PackedByteArray in d["open"]:
			for v in sd:
				open += v
		across += int(_railed(d, 1)[2])
		shut_without += int(_railed(d, 0)[1])
	_ok(open > 0 and across == 0, "no barrier across the mouth of a ramp (%d open, %d barred)" % [open, across])
	_ok(shut_without == 0, "and one everywhere else (%d without)" % shut_without)


func _test_small() -> void:
	var s := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 7.0, "residential") + [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "service"})], _flat)
	if s["decks"].is_empty():
		_ok(false, "a short bridge is built")
		_ok(false, "(skipped)")
		return
	var d: Dictionary = s["decks"][0]
	var kc := _kinds(d["arrays"]["concrete"])
	_ok(str(d["made_of"]) == DeckBuilder.STEEL and kc.has(DeckBuilder.K_GIRDER) and str(d["rail"]) == BarrierBuilder.PIPE,
		"a short bridge on a small street: steel girders and a pipe rail")
	_ok(_bad(d["arrays"]["concrete"]) == 0 and _bad(d["arrays"]["metal"]) == 0 and int(_railed(d, 0)[1]) == 0, "built right, railed all along")


func _test_paving() -> void:
	# A valley 14 m deep: the banks fall away from both end walls.
	var valley := func(x: float, _z: float) -> float:
		return 10.0 - 14.0 * (1.0 - smoothstep(20.0, 48.0, absf(x)))
	var roads := _over(Vector2.ZERO, Vector2.RIGHT, 45.0, "secondary")
	var with := _solve(roads, valley, true)
	var without := _solve(roads, valley, false)
	var kp := _kinds(with["decks"][0]["arrays"]["concrete"])
	_ok(int(kp.get(DeckBuilder.K_PAVING, 0)) >= 12 and not _kinds(without["decks"][0]["arrays"]["concrete"]).has(DeckBuilder.K_PAVING),
		"slabs on the bank under an end where the finished ground falls away (%d vertices)" % int(kp.get(DeckBuilder.K_PAVING, 0)))
	var flat := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 40.0, "secondary") + [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"})], _flat, true)
	_ok(not _kinds(flat["decks"][0]["arrays"]["concrete"]).has(DeckBuilder.K_PAVING) and _bad(with["decks"][0]["arrays"]["concrete"]) == 0,
		"none on level ground, and what is laid faces up")


func _test_paint() -> void:
	var a := StreetLook.SURF_ASPHALT
	_ok((StreetLook.deck_paint(0, a, 2.0) & StreetLook.PAINT_EDGE) != 0 and StreetLook.deck_paint(StreetLook.PAINT_EDGE + 1, a, 3.5) == StreetLook.PAINT_EDGE + 1
		and StreetLook.deck_paint(0, StreetLook.SURF_DIRT, 2.0) == 0 and StreetLook.deck_paint(0, a, 1.0) == 0,
		"on a bridge the edge is lined, on paved streets wide enough for a car")
	var s := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 40.0, "tertiary") + [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"})], _flat)
	var rib := StreetRibbon.build(s["net"], {})
	var on := 0
	var edged := 0
	for key: Vector2i in rib.blocks:
		var arr: Array = rib.blocks[key]
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var col: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		for i in v.size():
			if absf(v[i].x) < 30.0 and absf(v[i].z) < 1.0 and v[i].y > 12.0:
				on += 1
				if (int(StreetLook.unpack_flags(col[i])["paint"]) & StreetLook.PAINT_EDGE) != 0:
					edged += 1
	_ok(on > 0 and edged == on, "the street drawn across a tertiary bridge carries edge lines (%d of %d vertices)" % [edged, on])
	_ok(StreetRibbon.SKIRT_LEAN > 0.2 and StreetRibbon.SKIRT_LEAN < 1.5, "a junction plate's skirt is lit as the ground it falls into")


func _test_shader() -> void:
	var sh := FileAccess.get_file_as_string("res://core/city/deck.gdshader")
	var want := {"DK_OPEN": DeckBuilder.K_OPEN, "DK_UNDER": DeckBuilder.K_UNDER, "DK_GIRDER": DeckBuilder.K_GIRDER, "DK_GALV": DeckBuilder.K_GALV,
		"DK_JOINT": DeckBuilder.K_JOINT, "DK_PAVING": DeckBuilder.K_PAVING, "DK_FLOOR": DeckBuilder.K_FLOOR, "DK_SHELTER": DeckBuilder.K_SHELTER}
	var wrong := 0
	for k: String in want:
		if not sh.contains("const int %s = %d;" % [k, int(want[k])]):
			wrong += 1
	_ok(wrong == 0, "the shader's kinds are the builder's (%d differ)" % wrong)
	var frag := sh.substr(sh.find("void fragment()"))
	_ok(sh.count("shader_type spatial;") == 1 and not sh.contains("instance uniform") and not frag.contains("return") and not sh.contains("TIME")
		and not sh.contains("sin(") and not sh.contains("sin ("), "one plain spatial shader: no instance uniform, no early return, no sine hash, no clock")
	var first_if := frag.find("if (")
	_ok(frag.count("texture( deck_noise_tex") == 3 and frag.rfind("fwidth") < first_if and first_if > 0 and not sh.contains("dFdx"),
		"three reads of one noise, every derivative before the first branch")
	_ok(not sh.contains("snow_amount") and not sh.contains("snm_local") and sh.contains("uniform vec2 deck_white")
		and sh.contains("global uniform float veg_sky_fill;") and sh.contains("deck_bounce * dk_down * water_sky_zenith.a"),
		"snow comes in through its own uniform; the underside is lit by the ground's bounce and the sky's share")
	var cd := FileAccess.get_file_as_string("res://core/city/city_decks.gd")
	_ok(cd.contains("SHADOW_CASTING_SETTING_SHADOWS_ONLY") and cd.contains("m2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF")
		and cd.contains("m2.visibility_range_end = far") and cd.count("ShaderMaterial.new()") == 1,
		"one material; the shadow from a box; barriers cast none and are left out far off")
