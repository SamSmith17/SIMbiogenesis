class_name TransmissionLayout
extends RefCounted
## Where the transmission towers stand and which spans hang between them (F-058
## slice 4b). Pure: the `grid` pack in, plain records out.
##
## A tower stands at every mapped tower, pole or portal node of a line. About a third
## of a line's points carry none: a bend there still needs one, a straight point does
## not, and a gap too long for a real span is filled. Those are `src: "derived"`.
## A line stops at a substation's outline (the yard is a later slice) and at the
## edge of the world.

const SPAN_MAX_M := 700.0        # longer than this, towers are missing from the map
const SPAN_DERIVED_M := 300.0
const BEND_DEG := 3.0
const CROWD_M := 35.0            # a guessed tower keeps this far from the last one
const EDGE_IN_M := 30.0

var _nodes: Array = []
var _at := {}                    # rounded place -> index
var _segs := {}                  # Vector2i(a, b) -> segment
var _yards: Array = []


static func _cell(p: Vector2) -> Vector2i:
	return Vector2i((p * 20.0).round())


## `inp`: lines, towers, substations (the pack's), offset, half (m, the world's half side).
static func plan(inp: Dictionary) -> Dictionary:
	return TransmissionLayout.new()._run(inp)


func _run(inp: Dictionary) -> Dictionary:
	var off: Vector2 = inp.get("offset", Vector2.ZERO)
	var half: float = float(inp.get("half", 30000.0)) - EDGE_IN_M
	var mapped := {}
	var tw: Dictionary = inp.get("towers", {})
	var xy: PackedVector2Array = tw.get("xy", PackedVector2Array())
	for i in xy.size():
		mapped[_cell(xy[i])] = i
	for s: Dictionary in inp.get("substations", []):
		var ring: PackedVector2Array = s["points"]
		if ring.size() < 4 or not ring[0].is_equal_approx(ring[-1]) or str(s["tags"].get("location", "")) in ["indoor", "underground"]:
			continue
		var moved := PackedVector2Array()
		var box := Rect2(ring[0] + off, Vector2.ZERO)
		for p in ring:
			moved.append(p + off)
			box = box.expand(p + off)
		_yards.append([box, moved])
	var used := 0
	for l: Dictionary in inp.get("lines", []):
		used += 1 if _line(l, mapped, tw, off, half) else 0
	return _finish(used)


func _yard_at(p: Vector2) -> int:
	for i in _yards.size():
		if (_yards[i][0] as Rect2).has_point(p) and Geometry2D.is_point_in_polygon(p, _yards[i][1]):
			return i
	return -1


func _line(l: Dictionary, mapped: Dictionary, tw: Dictionary, off: Vector2, half: float) -> bool:
	var tags: Dictionary = l["tags"]
	if str(tags.get("location", "")) in ["underground", "underwater"] or str(tags.get("power", "line")) != "line":
		return false
	var raw: PackedVector2Array = l["points"]
	var kv := TowerSpec.kv_of(tags.get("voltage", ""))
	var n := TowerSpec.cables_of(tags)
	# What its mapped towers are: the guessed ones follow the most common.
	var tally := {}
	var idx := PackedInt32Array()
	for p in raw:
		var i := int(mapped.get(_cell(p), -1))
		idx.append(i)
		if i >= 0:
			var pw := str((tw["tags"].get(i, {}) as Dictionary).get("power", "tower"))
			tally[pw] = int(tally.get(pw, 0)) + 1
	var like := "pole" if int(TowerSpec.class_of(kv)[1]) <= 161 else "tower"
	if int(tally.get("tower", 0)) + int(tally.get("pole", 0)) > 0:
		like = "tower" if int(tally.get("tower", 0)) >= int(tally.get("pole", 0)) else "pole"
	# The points that carry a tower.
	var keep := []       # [place, mapped index or -1]
	for i in raw.size():
		var p := raw[i] + off
		if idx[i] < 0 and i > 0 and i < raw.size() - 1:
			var turn := absf(rad_to_deg((raw[i] - raw[i - 1]).angle_to(raw[i + 1] - raw[i])))
			if turn < BEND_DEG or p.distance_to(keep[-1][0]) < CROWD_M \
					or (idx[i + 1] >= 0 and raw[i].distance_to(raw[i + 1]) < CROWD_M):
				continue
		keep.append([p, idx[i]])
	var world := Rect2(-half, -half, half * 2.0, half * 2.0)
	var way := int(l["id"])
	var made := 0
	var any := false
	var last := -1
	for i in keep.size():
		var p: Vector2 = keep[i][0]
		var out_here := not world.has_point(p)
		var yard := -1 if out_here else _yard_at(p)
		var here := -1
		if i > 0:
			var q: Vector2 = keep[i - 1][0]
			var q_out := not world.has_point(q)
			var q_yard := -1 if q_out else _yard_at(q)
			# Where the line comes in from outside the world or out of a yard.
			if last < 0 and (q_out or q_yard >= 0) and not out_here and yard < 0:
				var c := _edge(q, p, world) if q_out else _wall(p, q, q_yard)
				if c.distance_to(p) > 5.0:
					last = _node(c, "w%d:c%d" % [way, i], "tower" if q_out else "portal", {}, "derived", kv, n, like if q_out else "")
			if out_here or yard >= 0:
				if last >= 0:
					var c := _edge(p, q, world) if out_here else _wall(q, p, yard)
					if c.distance_to(q) > 5.0:
						here = _node(c, "w%d:d%d" % [way, i], "tower" if out_here else "portal", {}, "derived", kv, n, like if out_here else "")
						made = _span(last, here, way, made, kv, n, like, tags)
						any = true
				last = -1
				continue
		elif out_here or yard >= 0:
			continue
		var m: int = keep[i][1]
		if m >= 0:
			var t: Dictionary = tw["tags"].get(m, {})
			here = _node(p, "n%d" % int(tw["id"][m]), str(t.get("power", "tower")), t, "mapped", kv, n, "")
		else:
			here = _node(p, "w%d:v%d" % [way, i], like, {}, "derived", kv, n, "")
		if last >= 0:
			made = _span(last, here, way, made, kv, n, like, tags)
			any = true
		last = here
	return any


## Where the way from `a` (outside the world) to `b` (inside) comes in.
static func _edge(a: Vector2, b: Vector2, world: Rect2) -> Vector2:
	var lo := 0.0
	var hi := 1.0
	for i in 24:
		var m := (lo + hi) * 0.5
		if world.has_point(a.lerp(b, m)):
			hi = m
		else:
			lo = m
	return a.lerp(b, hi)


## Where the way from `a` (outside) to `b` (in the yard) first meets its outline.
func _wall(a: Vector2, b: Vector2, yard: int) -> Vector2:
	var ring: PackedVector2Array = _yards[yard][1]
	var best := b
	for i in ring.size() - 1:
		var x: Variant = Geometry2D.segment_intersects_segment(a, b, ring[i], ring[i + 1])
		if x != null and a.distance_to(x) < a.distance_to(best):
			best = x
	return best


func _node(p: Vector2, id: String, power: String, tags: Dictionary, src: String, kv: int, n: int, as_kind: String) -> int:
	var c := _cell(p)
	if _at.has(c):
		var o: Dictionary = _nodes[_at[c]]
		o["kv"] = maxi(o["kv"], kv)
		return _at[c]
	_at[c] = _nodes.size()
	_nodes.append({"pos": p, "id": id, "src": src, "power": as_kind if not as_kind.is_empty() else power, "tags": tags,
		"kv": kv, "n": n, "to": []})
	return _nodes.size() - 1


## A span, filled with guessed towers when it is longer than real ones are.
func _span(a: int, b: int, way: int, made: int, kv: int, n: int, like: String, tags: Dictionary) -> int:
	var pa: Vector2 = _nodes[a]["pos"]
	var pb: Vector2 = _nodes[b]["pos"]
	var ln := pa.distance_to(pb)
	var from := a
	if ln > SPAN_MAX_M:
		var k := ceili(ln / SPAN_DERIVED_M)
		for i in range(1, k):
			var m := _node(pa.lerp(pb, float(i) / float(k)), "w%d:f%d" % [way, made], like, {}, "derived", kv, n, "")
			made += 1
			_join(from, m, kv, n, tags)
			from = m
	_join(from, b, kv, n, tags)
	return made


func _join(a: int, b: int, kv: int, n: int, tags: Dictionary) -> void:
	if a == b:
		return
	var k := Vector2i(mini(a, b), maxi(a, b))
	if _segs.has(k):
		# Two circuits mapped as two lines on the same towers.
		var s: Dictionary = _segs[k]
		s["n"] = mini(int(s["n"]) + n, TowerSpec.MAX_CABLES)
		s["kv"] = maxi(s["kv"], kv)
		return
	_segs[k] = {"a": a, "b": b, "n": n, "kv": kv, "bundle": str(tags.get("wires", "single")).get_slice(";", 0) in ["double", "triple", "quad", "fivefold", "sixfold", "eightfold"]}
	(_nodes[a]["to"] as Array).append(b)
	(_nodes[b]["to"] as Array).append(a)


func _root(up: PackedInt32Array, i: int) -> int:
	while up[i] != i:
		up[i] = up[up[i]]
		i = up[i]
	return i


func _finish(used: int) -> Dictionary:
	var up := PackedInt32Array(range(_nodes.size()))
	var spans := []
	var km := 0.0
	for k: Vector2i in _segs:
		var s: Dictionary = _segs[k]
		spans.append(s)
		var ra := _root(up, s["a"])
		var rb := _root(up, s["b"])
		up[ra] = rb
		for e: int in [s["a"], s["b"]]:
			_nodes[e]["n"] = maxi(_nodes[e]["n"], s["n"])
			_nodes[e]["kv"] = maxi(_nodes[e]["kv"], s["kv"])
		km += (_nodes[s["a"]]["pos"] as Vector2).distance_to(_nodes[s["b"]]["pos"]) / 1000.0
	var feeders := {}
	var specs := {}
	var cache := {}
	var mapped := 0
	for i in _nodes.size():
		var o: Dictionary = _nodes[i]
		var r := _root(up, i)
		if not feeders.has(r):
			feeders[r] = feeders.size()
		o["feeder"] = feeders[r]
		o["dir"] = _facing(i)
		mapped += 1 if o["src"] == "mapped" else 0
		var ck := [o["power"], o["tags"], TowerSpec.class_of(o["kv"])[1], o["n"]]
		if not cache.has(ck):
			var sp := TowerSpec.make(o["power"], o["tags"], o["kv"], o["n"])
			cache[ck] = sp["key"]
			specs[sp["key"]] = sp
		o["key"] = cache[ck]
	return {"towers": _nodes, "spans": spans, "specs": specs, "stats": {"lines": used, "towers": _nodes.size(),
		"mapped": mapped, "derived": _nodes.size() - mapped, "spans": spans.size(), "km": roundi(km),
		"kinds": specs.size(), "feeders": feeders.size(), "yards": _yards.size()}}


## The way a tower's line runs: straight between two neighbours, the common axis of more.
func _facing(i: int) -> Vector2:
	var at: Vector2 = _nodes[i]["pos"]
	var to: Array = _nodes[i]["to"]
	if to.is_empty():
		return Vector2(0, 1)
	var first := (at - (_nodes[to[0]]["pos"] as Vector2)).normalized()
	if to.size() == 2:
		var d := first + ((_nodes[to[1]]["pos"] as Vector2) - at).normalized()
		return d.normalized() if d.length() > 0.05 else first
	var sum := Vector2.ZERO
	for t: int in to:
		var d := ((_nodes[t]["pos"] as Vector2) - at).normalized()
		sum += Vector2(d.x * d.x - d.y * d.y, 2.0 * d.x * d.y)
	return Vector2.from_angle(sum.angle() * 0.5) if sum.length() > 0.05 else first
