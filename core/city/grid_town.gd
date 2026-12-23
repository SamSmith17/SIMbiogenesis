class_name GridTown
extends RefCounted
## What hangs on each of a town's feeders (F-058 slice 6, pure, for a worker): floor space
## of homes and of workplaces, street lights, and how much of the feeder's power each
## stretch of wire carries. A building with no pole near it is on feeder 0: its power
## comes underground, where nothing is drawn.

const NEAR_M := 70.0
const CELL := 70.0


## `plan` = PoleLayout.plan's {poles, spans, drops, lights}, `blds` the map's buildings.
## Writes "along" on poles, "s0" / "dir" / "carry" (0..1) on spans and drops, and gives
## {feeders {id: {home, work, homes, works, lights, at}}, of (building -> feeder)}.
static func assign(plan: Dictionary, blds: Array, centre: Vector2, reach: float, source: Vector2) -> Dictionary:
	var poles: Array = plan.get("poles", [])
	var spans: Array = plan.get("spans", [])
	GridFlow.orient(poles, spans, source)
	var grid := {}
	for i in poles.size():
		var k := _cell(poles[i]["pos"])
		if not grid.has(k):
			grid[k] = []
		(grid[k] as Array).append(i)
	var by_drop := {}
	for d: Dictionary in plan.get("drops", []):
		by_drop[int(d["bld"])] = d
	var at_pole := PackedFloat32Array()   # yearly mean kW hung on each pole
	at_pole.resize(poles.size())
	var fs := {0: _blank(centre)}
	var of := PackedInt32Array()
	of.resize(blds.size())
	of.fill(-1)
	for i in blds.size():
		var b: Variant = blds[i]
		if not (b is Dictionary) or not ((b as Dictionary).get("points") is PackedVector2Array):
			continue
		var poly: PackedVector2Array = b["points"]
		if poly.size() < 3:
			continue
		var c := _middle(poly)
		if maxf(absf(c.x - centre.x), absf(c.y - centre.y)) > reach:
			continue
		var tags: Dictionary = b.get("tags", {})
		var fl := GridBalance.floors(tags, _area(poly), storeys(tags, poly))
		if fl == Vector2.ZERO:
			continue
		var p := int(by_drop[i]["pole"]) if by_drop.has(i) else _nearest(grid, poles, c)
		var f := int(poles[p]["feeder"]) if p >= 0 else 0
		if not fs.has(f):
			fs[f] = _blank(poles[p]["pos"])
		of[i] = f
		fs[f]["home"] += fl.x
		fs[f]["work"] += fl.y
		fs[f]["homes" if fl.x > 0.0 else "works"] += 1
		var kw := (fl.x * GridBalance.HOME_KWH_M2 + fl.y * GridBalance.WORK_KWH_M2) / 8760.0
		if p >= 0:
			at_pole[p] += kw
		if by_drop.has(i):
			by_drop[i]["kw"] = kw
	for l: Dictionary in plan.get("lights", []):
		var f := int(l["feeder"])
		if not fs.has(f):
			fs[f] = _blank(l["pos"])
		fs[f]["lights"] += 1
		if int(l["pole"]) >= 0:
			at_pole[int(l["pole"])] += GridBalance.LIGHT_KW
	_carry(poles, spans, at_pole)
	for d: Dictionary in plan.get("drops", []):
		d["s0"] = float(poles[d["pole"]]["along"])
		d["dir"] = 1.0
		d["carry"] = 0.25 if float(d.get("kw", 0.0)) > 0.0 else 0.0
	return {"feeders": fs, "of": of}


static func _blank(at: Vector2) -> Dictionary:
	return {"home": 0.0, "work": 0.0, "homes": 0, "works": 0, "lights": 0, "at": at}


static func _cell(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / CELL), floori(p.y / CELL))


static func _nearest(grid: Dictionary, poles: Array, p: Vector2) -> int:
	var k := _cell(p)
	var best := -1
	var bd := NEAR_M * NEAR_M
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			for i: int in grid.get(k + Vector2i(dx, dy), []):
				var d := (poles[i]["pos"] as Vector2).distance_squared_to(p)
				if d < bd:
					bd = d
					best = i
	return best


static func _middle(poly: PackedVector2Array) -> Vector2:
	var s := Vector2.ZERO
	for p in poly:
		s += p
	return s / float(poly.size())


static func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	var o := poly[0]    # from its own corner: float32 loses a small house far out
	for i in poly.size():
		a += (poly[i] - o).cross(poly[(i + 1) % poly.size()] - o)
	return absf(a) * 0.5


static func storeys(tags: Dictionary, poly: PackedVector2Array) -> float:
	var n := BuildingBuilder.auto_storeys(tags, poly)
	if n > 0:
		return float(n)
	var h := str(tags.get("height", tags.get("building:height", ""))).to_float()
	return clampf(roundf(h / 3.2), 1.0, 80.0) if h > 3.0 else 2.0


## Everything further out than a span runs through it, along the shortest way: each pole
## hands what it needs to the pole it is fed from, the furthest first.
static func _carry(poles: Array, spans: Array, at_pole: PackedFloat32Array) -> void:
	var up := PackedInt32Array()    # the span each pole is fed by
	up.resize(poles.size())
	up.fill(-1)
	for si in spans.size():
		var s: Dictionary = spans[si]
		s["carry"] = 0.0
		var far := int(s["b"]) if float(s["dir"]) > 0.0 else int(s["a"])
		var near := int(s["a"]) if far == int(s["b"]) else int(s["b"])
		var ln := (poles[far]["pos"] as Vector2).distance_to(poles[near]["pos"])
		if absf(float(poles[far]["along"]) - float(poles[near]["along"]) - ln) < 0.05 and up[far] < 0 and far != near:
			up[far] = si
	var order := range(poles.size())
	order.sort_custom(func(a: int, b: int) -> bool: return float(poles[a]["along"]) > float(poles[b]["along"]))
	var sum := at_pole.duplicate()
	var head := {}
	for i: int in order:
		var si := up[i]
		if si < 0:
			head[int(poles[i]["feeder"])] = maxf(float(head.get(int(poles[i]["feeder"]), 0.0)), sum[i])
			continue
		var s: Dictionary = spans[si]
		s["carry"] = sum[i]
		sum[int(s["a"]) if int(s["b"]) == i else int(s["b"])] += sum[i]
	for s: Dictionary in spans:
		var h := float(head.get(int(poles[s["a"]]["feeder"]), 0.0))
		s["carry"] = clampf(float(s["carry"]) / h, 0.0, 1.0) if h > 0.0 else 0.0


## The part of the map whose windows are dark: one texel a cell, 0 = no power, only the
## buildings on a feeder that is cut. {} when nothing is.
static func dark_map(blds: Array, of: PackedInt32Array, cut: Dictionary, texel: float = 3.0) -> Dictionary:
	if cut.is_empty():
		return {}
	var mine: Array = []
	var box := Rect2()
	for i in mini(blds.size(), of.size()):
		if of[i] > 0 and cut.has(of[i]):
			var r := Rect2(blds[i]["points"][0], Vector2.ZERO)
			for p: Vector2 in blds[i]["points"]:
				r = r.expand(p)
			box = r if mine.is_empty() else box.merge(r)
			mine.append(blds[i]["points"])
	if mine.is_empty():
		return {}
	box = box.grow(6.0)
	texel = maxf(texel, maxf(box.size.x, box.size.y) / 1024.0)
	var side := ceili(maxf(box.size.x, box.size.y) / texel)
	var data := PackedByteArray()
	data.resize(side * side)
	data.fill(255)
	for poly: PackedVector2Array in mine:
		var wide: Array = Geometry2D.offset_polygon(poly, texel * 1.5)   # a wall stands on the outline
		for q: PackedVector2Array in (wide if not wide.is_empty() else [poly]):
			_fill(data, side, q, box.position, texel)
	return {"image": Image.create_from_data(side, side, false, Image.FORMAT_R8, data),
		"rect": Vector4(box.position.x, box.position.y, side * texel, 1.0)}


static func _fill(data: PackedByteArray, side: int, q: PackedVector2Array, o: Vector2, texel: float) -> void:
	var lo := INF
	var hi := -INF
	for p in q:
		lo = minf(lo, p.y)
		hi = maxf(hi, p.y)
	for j in range(maxi(0, floori((lo - o.y) / texel)), mini(side - 1, ceili((hi - o.y) / texel)) + 1):
		var y := o.y + (float(j) + 0.5) * texel
		var xs := PackedFloat32Array()
		for i in q.size():
			var a := q[i]
			var b := q[(i + 1) % q.size()]
			if (a.y > y) != (b.y > y):
				xs.append(a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y))
		xs.sort()
		for i in range(0, xs.size() - 1, 2):
			for k in range(maxi(0, roundi((xs[i] - o.x) / texel - 0.5)), mini(side - 1, roundi((xs[i + 1] - o.x) / texel - 0.5)) + 1):
				data[j * side + k] = 0
