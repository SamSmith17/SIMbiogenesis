extends SceneTree

## Offline checks of what bridges are built of (F-058 phase 5b): decks, piers and
## rails, ramps leaving at grade, footbridges and culverts. Made-up roads only.
##   Godot --headless --path . --script core/city/bridge_selftest.gd

const EXPECTED_CHECKS := 72

var _n := 0
var _fail := 0


func _initialize() -> void:
	_test_deck()
	_test_twins()
	_test_ribbon()
	_test_wide_water()
	_test_ramp()
	_test_ramp_off_bridge()
	_test_lean()
	_test_footbridges()
	_test_finished_ground()
	_test_held_down()
	_test_cut()
	_test_culverts()
	_test_standing()
	if _n != EXPECTED_CHECKS:
		_ok(false, "check count %d, expected %d" % [_n, EXPECTED_CHECKS])
	print("bridge_selftest: %d checks, %d failed -> %s" % [_n, _fail, "PASS" if _fail == 0 else "FAIL"])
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
func _over(c: Vector2, dir: Vector2, h: float, cls: String, far: float = 300.0, more: Dictionary = {}) -> Array:
	var t := {"highway": cls}
	t.merge(more)
	var b := t.duplicate()
	b.merge({"bridge": "yes", "layer": "1"})
	return [_line(c - dir * far, c - dir * h, t), _line(c - dir * h, c + dir * h, b, 1000.0), _line(c + dir * h, c + dir * far, t)]


func _solve(roads: Array, fn: Callable, under: Array = []) -> Dictionary:
	var gr := StreetGround.make(WaterGroundSampler.from_fn(fn), TerrainEditTiles.new(), TerrainEditTiles.new())
	var net := StreetNet.build(roads, Vector2.ZERO, 600.0)
	DeckProfile.mark(net, under)
	StreetProfile.run(net, gr)
	var dk := DeckProfile.run(net, gr, under)
	var st := DeckBuilder.build(net, dk, gr, under)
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


## Heights at which an upright line through (x, z) meets a triangle list.
func _hits(v: PackedVector3Array, x: float, z: float) -> Array:
	var out: Array = []
	for i in range(0, v.size(), 3):
		var h: Variant = Geometry3D.ray_intersects_triangle(Vector3(x, 1000, z), Vector3.DOWN, v[i], v[i + 1], v[i + 2])
		if h != null:
			var y: float = (h as Vector3).y
			if out.all(func(q: float) -> bool: return absf(q - y) > 0.001):
				out.append(y)
	out.sort()
	return out


func _test_deck() -> void:
	var s := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 40.0, "secondary") + [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"})], _flat)
	var d: Dictionary = s["decks"][0]
	var low: Dictionary = {}
	for c: Dictionary in s["net"].chains:
		if not c["dead"] and absf((c["pts"][0] as Vector2).x) < 0.1 and absf((c["pts"][-1] as Vector2).x) < 0.1:
			low = c
	var piers: Array = d["piers"]
	_ok(piers.size() >= 2, "an 80 m bridge stands on piers (%d)" % piers.size())
	var least := INF
	var deep := true
	var gap := 0.0
	var last := 0.0
	for q: Dictionary in piers:
		for p: Vector2 in q["cols"]:
			least = minf(least, absf(p.x) - float(low["wt"]) - DeckBuilder.PIER_R)
		deep = deep and float(q["foot"]) < 10.0 - 2.0
		gap = maxf(gap, float(q["s"]) - last)
		last = q["s"]
	gap = maxf(gap, float(d["L"]) - last)
	_ok(least >= 1.49, "no pier nearer than 1.5 m to the road below (%.2f)" % least)
	_ok(deep, "they go into the ground")
	_ok(gap <= 45.0, "no span over 45 m (%.0f)" % gap)
	_ok((piers[0]["cols"] as PackedVector2Array).size() >= 2, "a wide deck gets a row of columns")
	_ok(DeckBuilder.columns(1.6).size() == 1 and DeckBuilder.columns(12.0).size() >= 4, "narrow one, broad several")
	_ok(d["ab"] == [true, true] and int(d.get("joint", -1)) == -1, "walls under both its ends")
	var open := 0
	for sd: PackedByteArray in d["open"]:
		for b in sd:
			open += b
	_ok(open == 0, "rails all along both sides (%d open)" % open)
	var con: Array = d["arrays"]["concrete"]
	_ok(_bad(con) == 0, "its concrete is wound to be seen from outside (%d not)" % _bad(con))
	_ok(_bad(d["arrays"]["metal"]) == 0, "its rails too")
	_ok(con[0].size() == con[1].size() and con[0].size() == con[2].size() and con[0].size() < 30000, "whole arrays, not heavy (%d)" % con[0].size())
	var wrong := 0
	var top_off := 0.0
	for x: float in [-33.3, -12.1, 0.4, 21.7]:
		for z: float in [-2.3, 0.15, 2.2]:
			var h := _hits(d["faces"], x, z)
			var ys := (DeckSet.make(s["decks"])).tops(x, z)
			if h.size() < 2 or ys.size() != 1:
				wrong += 1
				continue
			top_off = maxf(top_off, absf(float(h[-1]) - ys[0]))
	_ok(wrong == 0, "solid from below and above everywhere (%d spots not)" % wrong)
	_ok(top_off < 0.02, "what you stand on is where the deck is asked to be (%.3f)" % top_off)
	var rail := 0
	for i in range(0, (d["faces"] as PackedVector3Array).size()):
		var v: Vector3 = d["faces"][i]
		if absf(v.x) < 30.0 and absf(absf(v.z) - (float(d["w"]) - DeckProfile.PARAPET_M)) < 0.01 and v.y > float(d["y"][0]) + 0.5:
			rail += 1
	_ok(rail > 0, "a body is stopped at the rail")
	var short := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 9.0, "secondary") + [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "service"})], _flat)
	_ok(short["decks"].size() == 1 and (short["decks"][0]["piers"] as Array).is_empty(), "a short bridge has none")


func _test_twins() -> void:
	var t := {"oneway": "yes", "lanes": "2"}
	var s := _solve(_over(Vector2(0, -8), Vector2.RIGHT, 30.0, "motorway", 300.0, t) + _over(Vector2(0, 8), Vector2.RIGHT, 30.0, "motorway", 300.0, t)
		+ [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"})], _flat)
	_ok(s["decks"].size() == 2, "twin carriageways stay two decks")
	var closed := true
	for d: Dictionary in s["decks"]:
		for sd: PackedByteArray in d["open"]:
			closed = closed and not sd.has(1)
	_ok(closed, "each keeps both its rails")
	var hit := false
	for d: Dictionary in s["decks"]:
		for q: Dictionary in d["piers"]:
			for p: Vector2 in q["cols"]:
				hit = hit or absf(p.y - float(d["pts"][0].y)) > float(d["w"])
	_ok(not hit, "and its piers under itself")


func _test_ribbon() -> void:
	var s := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 40.0, "secondary", 300.0, {"sidewalk": "both"}) + [_line(Vector2(0, -300), Vector2(0, 300), {"highway": "secondary"})], _flat)
	var d: Dictionary = s["decks"][0]
	var rb := StreetRibbon.build(s["net"])
	_ok(float(rb.stats.get("deck_ribbon_m", 0.0)) > 75.0, "the street is drawn across its bridge")
	_ok(float(rb.stats.get("bridge_left_m", 0.0)) == 0.0, "none is left out")
	var up := 0
	var off := 0.0
	var widest := 0.0
	for k: Variant in rb.blocks:
		for v: Vector3 in rb.blocks[k][0]:
			if absf(v.x) < 30.0 and absf(v.z) < 9.0 and v.y > 13.0:
				up += 1
				widest = maxf(widest, absf(v.z))
				if absf(v.z) < 2.0:
					off = maxf(off, absf(v.y - float(DeckBuilder._along(d, v.x + 40.0)[2])))
	_ok(up > 50 and off < 0.03, "at the deck's own height (%d, %.3f)" % [up, off])
	_ok(widest <= float(d["w"]), "and not past its edge (%.2f of %.2f)" % [widest, d["w"]])
	var g := StreetGrader.make(s["gr"], rb, 6.0, Vector2.ZERO)
	g.set_decks(s["decks"], Vector2.ZERO)
	var worst := 0.0
	var n := 0
	for k: Vector2i in g.keys:
		var t: PackedFloat32Array = g.tile(k)["delta"]
		var e := StreetGrader.N + 1
		for i in t.size():
			var x := float(k.x * StreetGrader.N + i % e) * StreetGrader.CELL
			var z := float(k.y * StreetGrader.N + i / e) * StreetGrader.CELL
			if absf(z) < 6.0 and absf(x) < 25.0:
				n += 1
				worst = maxf(worst, absf(t[i]))
	_ok(n > 50 and worst < 0.35, "the ground below does not rise to it (%.2f over %d)" % [worst, n])


func _test_wide_water() -> void:
	var sea := PackedVector2Array([Vector2(-60, -200), Vector2(60, -200), Vector2(60, 200), Vector2(-60, 200)])
	var s := _solve(_over(Vector2.ZERO, Vector2.RIGHT, 70.0, "secondary"), _flat, [{"kind": "water", "pts": sea, "area": {"ys": PackedFloat32Array([9.5])}}])
	var d: Dictionary = s["decks"][0]
	_ok((d["piers"] as Array).size() >= 3, "a wide river has piers in it (%d)" % (d["piers"] as Array).size())
	var pond := PackedVector2Array([Vector2(-16, -200), Vector2(16, -200), Vector2(16, 200), Vector2(-16, 200)])
	s = _solve(_over(Vector2.ZERO, Vector2.RIGHT, 21.0, "secondary"), _flat, [{"kind": "water", "pts": pond, "area": {"ys": PackedFloat32Array([9.5])}}])
	var wet := false
	for q: Dictionary in s["decks"][0]["piers"]:
		for p: Vector2 in q["cols"]:
			wet = wet or absf(p.x) < 16.0
	_ok(not wet, "a narrow one is spanned")
	_ok(float(s["decks"][0]["y"][4]) - float(s["decks"][0]["depth"]) > 9.9, "clear of its level")


## The most the ramp's surface and its road's disagree where one lies on the other.
func _nose(net: StreetNet) -> Array:
	var worst := 0.0
	var n := 0
	for c: Dictionary in net.chains:
		if c["dead"] or not str(c["cls"]).ends_with("_link"):
			continue
		var on: Dictionary = c if c.has("hs") else c.get("dk", {})
		for o: Dictionary in net.chains:
			if o["dead"] or not str(o["cls"]) in ["motorway", "primary"]:   # not the road it passes over
				continue
			var oh: Dictionary = o if o.has("hs") else o.get("dk", {})
			for i in (on["hs"] as PackedFloat32Array).size() * 2 - 1:
				var u := float(on["s0"]) + float(on["ds"]) * 0.5 * i
				for lat: float in [-float(c["w"]) + 0.1, 0.0, float(c["w"]) - 0.1]:
					var p := StreetNet.point_at(c, u) + StreetNet.normal_at(c, u) * lat
					var h := StreetNet.nearest(o, p)
					if h[2] or absf(float(h[1])) > float(o["w"]) or float(h[0]) < float(oh["s0"]) \
							or float(h[0]) > float(oh["s0"]) + float(oh["ds"]) * ((oh["hs"] as PackedFloat32Array).size() - 1):
						continue
					n += 1
					worst = maxf(worst, absf(float(StreetProfile.surface(on, u, lat)[0]) - float(StreetProfile.surface(oh, h[0], h[1])[0])))
	return [worst, n]


## A curved ramp leaving the road along x at the origin, bending down and away.
func _ramp(from: Vector2, sign: float) -> Dictionary:
	var pts := PackedVector2Array()
	for k in 16:
		var u := float(k) * 10.0
		pts.append(from + Vector2(u, sign * (u * 0.06 + u * u * 0.0022)))
	return {"points": pts, "tags": {"highway": "motorway_link", "oneway": "yes", "lanes": "1"}}


func _grade(c: Dictionary) -> float:
	var hs: PackedFloat32Array = c["hs"]
	var g := 0.0
	for i in range(1, hs.size()):
		g = maxf(g, absf(hs[i] - hs[i - 1]) / float(c["ds"]))
	return g


func _test_ramp() -> void:
	var t := {"highway": "motorway", "oneway": "yes", "lanes": "2"}
	# The land falls away beside the road.
	var fn := func(x: float, z: float) -> float:
		return 10.0 + 0.02 * x - 5.0 * smoothstep(12.0, 70.0, z)
	var s := _solve([_line(Vector2(-300, 0), Vector2.ZERO, t), _line(Vector2.ZERO, Vector2(300, 0), t), _ramp(Vector2.ZERO, 1.0)], fn)
	var q := _nose(s["net"])
	_ok(int(q[1]) > 20, "the ramp lies on its road at first (%d spots)" % q[1])
	_ok(float(q[0]) < 0.03, "and is one surface with it (%.3f m)" % q[0])
	var r: Dictionary = {}
	for c: Dictionary in s["net"].chains:
		if not c["dead"] and str(c["cls"]) == "motorway_link":
			r = c
	_ok(_grade(r) <= StreetRules.grade_limit("motorway_link", r["tags"]) * 1.05, "no steeper than a ramp may be (%.3f)" % _grade(r))
	var step := 0.0
	var hs: PackedFloat32Array = r["hs"]
	for i in range(2, hs.size()):
		step = maxf(step, absf(hs[i] - 2.0 * hs[i - 1] + hs[i - 2]) / float(r["ds"]))
	_ok(step < 0.05, "and no kink in it (%.3f)" % step)
	_ok(int(s["net"].stats.get("fallbacks", 0)) == 0, "the fork is shaped")
	var lean := 0.0
	for v in r["ts"]:
		lean = maxf(lean, absf(v))
	_ok(lean <= RampJoin.LEAN + 0.021, "it leans no more than it may (%.3f)" % lean)
	# An end mapped a metre beside the road it joins.
	var away := _ramp(Vector2(0, 1.2), 1.0)
	s = _solve([_line(Vector2(-300, 0), Vector2(300, 0), t), away], _flat)
	_ok(int(s["net"].stats.get("ramps_snapped", 0)) == 1, "an end just beside its road is joined to it")


func _test_ramp_off_bridge() -> void:
	# The fork is on the bridge itself: ramp and road both stand in the air.
	var t := {"highway": "primary", "oneway": "yes", "lanes": "2"}
	var b := t.duplicate()
	b.merge({"bridge": "yes", "layer": "1"})
	var r := _ramp(Vector2(-20, 0), 1.0)
	var rp: PackedVector2Array = r["points"]
	var rt: Dictionary = r["tags"].duplicate()
	rt.merge({"bridge": "yes", "layer": "1"})
	var s := _solve([_line(Vector2(-300, 0), Vector2(-60, 0), t), _line(Vector2(-60, 0), Vector2(-20, 0), b), _line(Vector2(-20, 0), Vector2(60, 0), b, 1000.0),
		_line(Vector2(60, 0), Vector2(300, 0), t), {"points": rp.slice(0, 7), "tags": rt}, {"points": rp.slice(6), "tags": r["tags"]},
		_line(Vector2(20, -300), Vector2(20, 300), {"highway": "secondary"})], _flat)
	_ok(s["decks"].size() == 2, "the ramp has a deck of its own (%d)" % s["decks"].size())
	var q := _nose(s["net"])
	_ok(float(q[0]) < 0.05 and int(q[1]) > 5, "it leaves the bridge at its height (%.3f, %d)" % q)
	var open := 0
	var shut := 0
	for d: Dictionary in s["decks"]:
		for sd: PackedByteArray in d["open"]:
			for v in sd:
				open += v
				shut += 1 - v
	_ok(open > 0, "the rail stops for it")
	_ok(shut > open, "and goes on past it (%d open, %d with a rail)" % [open, shut])
	var free := 0
	for d: Dictionary in s["decks"]:
		free += (d["ab"] as Array).count(false)
	_ok(free == 1, "no wall stands where the ramp meets the bridge in the air (%d)" % free)
	var bad := 0
	for d: Dictionary in s["decks"]:
		bad += _bad(d["arrays"]["concrete"]) + _bad(d["arrays"]["metal"])
	_ok(bad == 0, "its faces are right (%d not)" % bad)


func _test_lean() -> void:
	var hs := PackedFloat32Array([0, 3, 3, 3, 3, 3, 0])
	RampJoin.hold_grade(hs, 0, 6, 10.0, 0.06)
	_ok(hs[0] == 0.0 and hs[6] == 0.0, "both ends stay")
	var g := 0.0
	for i in 6:
		g = maxf(g, absf(hs[i + 1] - hs[i]) / 10.0)
	_ok(g <= 0.0601, "the grade is held (%.3f)" % g)
	var ch := [{"ride_a": 1, "ride_b": -1, "dead": false}, {"ride_a": 2, "ride_b": -1, "dead": false}, {"ride_a": -1, "ride_b": -1, "dead": false}]
	_ok(RampJoin.hosts_first(ch, [0, 1, 2]) == [2, 1, 0], "a road gets its height before what rides on it")
	ch[2]["ride_a"] = 0
	_ok(RampJoin.hosts_first(ch, [0, 1, 2]).size() == 3, "a ring of them does not hang")


func _test_footbridges() -> void:
	var gully := func(_x: float, z: float) -> float:
		return 10.0 - 4.0 * (1.0 - smoothstep(4.0, 9.0, absf(z)))
	var foot := {"highway": "footway", "bridge": "yes", "layer": "1"}
	var road := _line(Vector2(-300, 60), Vector2(300, 60), {"highway": "residential"})
	var s := _solve([road], gully)
	var st := {}
	var got := SmallBridges.footbridges([_line(Vector2(0, -11), Vector2(0, 2), foot), _line(Vector2(0, 2), Vector2(0, 11), foot)], Vector2.ZERO, 600.0, s["net"], s["gr"], [], st)
	_ok(got.size() == 1 and int(st["foot_mapped"]) == 1, "two pieces of one footbridge are one")
	var d: Dictionary = got[0]
	_ok(absf(float(d["y"][0]) - 10.0) < 0.06 and absf(float(d["y"][-1]) - 10.0) < 0.06, "it lands on the ground at both ends")
	_ok(float(d["w"]) < 1.6, "a narrow one")
	DeckBuilder.build(s["net"], got, s["gr"])
	_ok(_bad(d["arrays"]["concrete"]) == 0 and _bad(d["arrays"]["metal"]) == 0, "built and wound right")
	var h := _hits(d["arrays"]["concrete"][0], 0.05, 0.1)
	_ok(not h.is_empty() and absf(float(h[-1]) - 10.0) < 0.1, "it draws its own top")
	_ok(SmallBridges.footbridges([_line(Vector2(0, 20), Vector2(0, 40), foot)], Vector2.ZERO, 600.0, s["net"], s["gr"], [], {}).is_empty(), "over nothing it stays a path")
	_ok(not SmallBridges.is_foot_bridge({"highway": "footway"}) and not SmallBridges.is_foot_bridge({"highway": "residential", "bridge": "yes"}), "only footways' bridges")
	# Over a street on level ground: high enough for a lorry, steps down at both ends.
	s = _solve([_line(Vector2(-300, 0), Vector2(300, 0), {"highway": "residential"})], _flat)
	got = SmallBridges.footbridges([_line(Vector2(0, -12), Vector2(0, 12), foot)], Vector2.ZERO, 600.0, s["net"], s["gr"], [], {})
	d = got[0]
	var ds := DeckSet.make(got)
	var y := ds.tops(0, 0)
	_ok(y.size() == 1 and y[0] - float(d["depth"]) - 10.0 >= 4.2, "a lorry goes under (%s)" % [y])
	_ok(float(d["L"]) > 26.0 and absf(float(d["y"][0]) - 10.0) < 0.06 and absf(float(d["y"][-1]) - 10.0) < 0.06, "steps lead down at both ends (%.0f m)" % d["L"])
	_ok(is_nan(ds.road_y(0, 0, Vector2.DOWN, 1)), "no vehicle takes it")
	var g := StreetGrader.make(s["gr"], StreetRibbon.build(s["net"]), 6.0, Vector2.ZERO)
	var k0 := g.keys.size()
	g.set_decks(got, Vector2.ZERO)
	_ok(g.keys.size() == k0, "and the ground is left alone")


## A footbridge beside a street on a bank: it lands on the bank, not on the land under it.
func _test_finished_ground() -> void:
	var gully := func(_x: float, z: float) -> float:
		return 10.0 - 4.0 * (1.0 - smoothstep(4.0, 9.0, absf(z)))
	var s := _solve([_line(Vector2(-300, 16), Vector2(300, 16), {"highway": "residential"})], gully)
	for c: Dictionary in (s["net"] as StreetNet).chains:
		if c.has("hs"):
			var hs: PackedFloat32Array = c["hs"]
			for i in hs.size():
				hs[i] += 2.0
			c["hs"] = hs
	var g := StreetGrader.make(s["gr"], StreetRibbon.build(s["net"]), 6.0, Vector2.ZERO)
	var f := g.finished()
	var a := f.at(0.0, 11.0)
	_ok(a > 10.5, "the finished ground has the bank in it (%.2f)" % a)
	var t := g.tile(Vector2i(0, 0))
	_ok(absf((t["delta"] as PackedFloat32Array)[8 * (StreetGrader.N + 1)] - (f.at(0.0, 12.0) - s["gr"].under(0.0, 12.0))) < 0.001, "and is what the tiles hold")
	var got := SmallBridges.footbridges([_line(Vector2(0, -11), Vector2(0, 11), {"highway": "footway", "bridge": "yes"})], Vector2.ZERO, 600.0, s["net"], f, [], {})
	var low := INF
	for i in (got[0]["y"] as PackedFloat32Array).size():
		var p: Vector2 = got[0]["pts"][i]
		low = minf(low, float(got[0]["y"][i]) - f.at(p.x, p.y))
	_ok(low > -0.03, "no part of it is under the ground (%.2f)" % low)


## The edge of the drawn streets runs through a bridge: none of its pieces stands.
## The ground may not come up through a footbridge once it is laid: a river's bank is
## raised by the water network after the streets.
func _test_held_down() -> void:
	var g := StreetGrader.new()
	var pts := PackedVector2Array([Vector2(0, 0), Vector2(0, 10), Vector2(0, 20)])
	var d := {"pts": pts, "y": PackedFloat32Array([5.0, 6.0, 5.0]), "t": PackedFloat32Array([0, 0, 0]), "w": 1.3, "depth": 0.3, "ds": 10.0, "foot": true}
	g.set_decks([d], Vector2.ZERO)
	var all := PackedInt32Array(range(g.caps.size()))
	_ok(g.keys.size() > 0 and absf(g._cap(all, Vector2(0, 10)) - 5.97) < 0.02, "ground is held just under a footbridge")
	_ok(absf(g._cap(all, Vector2(1.2, 5)) - 5.47) < 0.05, "across its whole width")
	_ok(is_inf(g._cap(all, Vector2(60, 10))), "and free away from it")


func _test_cut() -> void:
	var t := {"highway": "primary"}
	var b := {"highway": "primary", "bridge": "yes", "layer": "1"}
	var s := _solve([_line(Vector2(0, -600), Vector2(0, 600), {"highway": "residential"}),
		_line(Vector2(300, 0), Vector2(560, 0), t), _line(Vector2(560, 0), Vector2(590, 0), b, 100.0), _line(Vector2(590, 0), Vector2(640, 0), b, 100.0)]
		+ _over(Vector2(0, 0), Vector2.RIGHT, 20.0, "primary", 290.0), _flat)
	_ok(s["decks"].size() == 1 and absf(float(s["decks"][0]["L"]) - 40.0) < 1.0, "only the whole bridge stands (%d)" % s["decks"].size())


func _test_culverts() -> void:
	var fn := func(x: float, _z: float) -> float:
		return 10.0 - 1.8 * (1.0 - smoothstep(1.75, 3.5, absf(x)))
	var road := _line(Vector2(-300, 0), Vector2(300, 0), {"highway": "residential"})
	var s := _solve([road], fn)
	var line := PackedVector2Array([Vector2(0, -80), Vector2(0, -3), Vector2(0, 80)])
	var st := {}
	var got := SmallBridges.culverts(s["net"], s["gr"], [{"pts": line, "w": 7.0, "bed": 3.5}], st)
	_ok(int(st["culverts"]) == 1 and got.size() == 2, "a stream under a street gets two walls (%d)" % got.size())
	var w := 0.0
	for c: Dictionary in s["net"].chains:
		w = float(c["wt"])
	var clear := true
	var facing := true
	for e: Dictionary in got:
		clear = clear and absf((e["p"] as Vector2).y) > w + 1.0
		facing = facing and (e["dir"] as Vector2).dot(e["p"]) > 0.0
	_ok(clear and facing, "past the street's edge, facing out")
	_ok(got.all(func(e: Dictionary) -> bool: return e["pipe"] and float(e["d"]) <= float(e["top"]) - float(e["bed"]) - 0.4), "pipes, under the road")
	var m := SmallBridges.culvert_mesh(got)
	_ok(_bad(m["concrete"]) == 0 and _bad(m["dark"]) == 0 and not (m["faces"] as PackedVector3Array).is_empty(), "wound right, and solid (%d, %d)" % [_bad(m["concrete"]), _bad(m["dark"])])
	var hole := 0
	for i in range(0, (m["concrete"][0] as PackedVector3Array).size(), 3):
		var v: PackedVector3Array = m["concrete"][0]
		var e: Dictionary = got[0]
		var o := Vector3(e["p"].x, float(e["bed"]) + float(e["d"]) * 0.5, e["p"].y)
		var dir := Vector3(e["dir"].x, 0.0, e["dir"].y)
		var mid := (float(int(e["n"]) - 1) * 0.5) * (float(e["d"]) + 0.5)
		o += Vector3(-dir.z, 0.0, dir.x) * -mid + dir * 3.0
		var h: Variant = Geometry3D.ray_intersects_triangle(o, -dir, v[i], v[i + 1], v[i + 2])
		if h != null and (h as Vector3).distance_to(o) < 3.0:
			hole += 1
	_ok(hole == 0, "the pipe's mouth is open")
	got = SmallBridges.culverts(s["net"], s["gr"], [{"pts": line, "w": 11.0, "bed": 6.0}], {})
	_ok(got.size() == 2 and not got[0]["pipe"] and int(got[0]["n"]) == 2, "a bed over 4 m gets box openings")
	_ok(_bad(SmallBridges.culvert_mesh(got)["concrete"]) == 0, "wound right too")
	st = {}
	var flat := _solve([road], _flat)
	_ok(SmallBridges.culverts(flat["net"], flat["gr"], [{"pts": line, "w": 7.0, "bed": 3.5}], st).is_empty() and int(st["culvert_flat"]) == 2, "none where the stream has no bed")


func _test_standing() -> void:
	var foot := _line(Vector2(0, 50), Vector2(0, 80), {"highway": "footway", "bridge": "yes"})
	var far := _line(Vector2(900, 0), Vector2(1300, 0), {"highway": "secondary", "bridge": "yes"})
	var list := SmallBridges.standing(_over(Vector2.ZERO, Vector2.RIGHT, 20.0, "secondary") + [foot, far], {"centre": Vector2.ZERO, "max_m": 600.0, "max_tiles": 500})
	_ok(list.size() == 2 and not list.has(far), "bridges within reach stand by themselves (%d)" % list.size())
	_ok(SmallBridges.sig_over(list, Rect2(-10, -10, 20, 20)) != 0, "a bed under one knows of it")
	_ok(SmallBridges.sig_over(list, Rect2(200, 200, 20, 20)) == 0, "another does not")
