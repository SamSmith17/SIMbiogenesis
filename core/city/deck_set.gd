class_name DeckSet
extends RefCounted

## The bridges' decks as something to ask (F-058 phase 5a), pure. The ground stays
## the ground; this answers what stands over it. Segments sit in a 32 m hash, so a
## spot with no bridge near costs one lookup.

const CELL_M := 32.0
## How much higher than your feet a surface may be and still be the one you are on.
const STEP_UP := 1.1
## A deck less than this over the ground is the ground to somebody walking.
const LEVEL_M := 0.35
const HEAD_M := 1.9

var decks: Array = []   # DeckProfile.run's records
var _grid := {}         # Vector2i -> PackedInt32Array of deck * SEG + segment
const SEG := 4096


static func make(list: Array) -> DeckSet:
	var d := DeckSet.new()
	d.decks = list
	for di in list.size():
		var pts: PackedVector2Array = list[di]["pts"]
		var w := float(list[di]["w"])
		for i in pts.size() - 1:
			var bb := Rect2(pts[i], Vector2.ZERO).expand(pts[i + 1]).grow(w)
			for x in range(floori(bb.position.x / CELL_M), floori(bb.end.x / CELL_M) + 1):
				for z in range(floori(bb.position.y / CELL_M), floori(bb.end.y / CELL_M) + 1):
					var k := Vector2i(x, z)
					var l: PackedInt32Array = d._grid.get(k, PackedInt32Array())
					l.append(di * SEG + i)
					d._grid[k] = l
	return d


func is_empty() -> bool:
	return decks.is_empty()


func near(x: float, z: float) -> bool:
	return _grid.has(Vector2i(floori(x / CELL_M), floori(z / CELL_M)))


## Every deck over a spot: [[deck, along (m), across (m), height, segment]], lowest first.
func over(x: float, z: float) -> Array:
	var out: Array = []
	var list: Variant = _grid.get(Vector2i(floori(x / CELL_M), floori(z / CELL_M)))
	if list == null:
		return out
	var p := Vector2(x, z)
	var last := -1
	for v: int in (list as PackedInt32Array):
		var di := v / SEG
		if di == last:
			continue
		var i := v % SEG
		var d: Dictionary = decks[di]
		var pts: PackedVector2Array = d["pts"]
		var e := pts[i + 1] - pts[i]
		# Bounded by the lines across it at both ends, so a bend leaves no gap.
		var n0: Vector2 = d["n"][i]
		var n1: Vector2 = d["n"][i + 1]
		var a := (p - pts[i]).dot(Vector2(n0.y, -n0.x))
		var b := (pts[i + 1] - p).dot(Vector2(n1.y, -n1.x))
		if e.dot(Vector2(n0.y, -n0.x)) < 0.0:
			a = -a
			b = -b
		if a < -0.001 or b < -0.001:
			continue
		var t := a / maxf(a + b, 0.0001)
		var lat := (p - pts[i].lerp(pts[i + 1], t)).dot(n0.lerp(n1, t).normalized())
		if absf(lat) > float(d["w"]):
			continue
		last = di
		var y := lerpf(d["y"][i], d["y"][i + 1], t) + lerpf(d["t"][i], d["t"][i + 1], t) * lat
		out.append([di, (float(i) + t) * float(d["ds"]), lat, y, i])
	if out.size() > 1:
		out.sort_custom(func(q: Array, r: Array) -> bool: return q[3] < r[3])
	return out


## Heights of the decks over a spot, lowest first.
func tops(x: float, z: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for h: Array in over(x, z):
		out.append(h[3])
	return out


## The decks a person can walk on at a spot, lowest first: not where one lies on the ground.
func walk_tops(x: float, z: float, ground: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for h: Array in over(x, z):
		if float(h[3]) > ground + LEVEL_M:
			out.append(h[3])
	return out


## What people's walking map needs: each deck a place with something above the ground,
## and the ground below it closed where there is no room to stand.
func nav_entries(ground_fn: Callable, structure: int, blocked: int) -> Array:
	var out: Array = []
	for d: Dictionary in decks:
		out.append({"poly": outline(d), "flags": structure})
		var pts: PackedVector2Array = d["pts"]
		var w := float(d["w"])
		for i in pts.size() - 1:
			var m := (pts[i] + pts[i + 1]) * 0.5
			var g := float(ground_fn.call(m.x, m.y))
			var y := (float(d["y"][i]) + float(d["y"][i + 1])) * 0.5
			if y > g + LEVEL_M and y - float(d["depth"]) < g + HEAD_M:
				var a: Vector2 = d["n"][i] * w
				var b: Vector2 = d["n"][i + 1] * w
				out.append({"poly": PackedVector2Array([pts[i] + a, pts[i + 1] + b, pts[i + 1] - b, pts[i] - a]),
					"flags": structure | blocked})
	return out


## The highest surface at or below y + step_up, the ground being `ground`.
func surface_near(ground: float, x: float, z: float, y: float, step_up := STEP_UP) -> float:
	if _grid.is_empty() or not _grid.has(Vector2i(floori(x / CELL_M), floori(z / CELL_M))):
		return ground
	var out := ground
	for h: Array in over(x, z):
		if float(h[3]) <= y + step_up:
			out = maxf(out, h[3])
	return out


## The deck you are on at y (feet within `slack` above it, or STEP_UP under it): {} or
## {deck, along, across, y, normal, cls, layer}.
func deck_at(x: float, z: float, y: float, slack := 1.5) -> Dictionary:
	var best := {}
	for h: Array in over(x, z):
		if float(h[3]) <= y + STEP_UP and y - float(h[3]) <= slack:
			var d: Dictionary = decks[h[0]]
			var i := int(h[4])
			var pts: PackedVector2Array = d["pts"]
			var al := (pts[i + 1] - pts[i]).normalized()
			var up := Vector3(al.x, (float(d["y"][i + 1]) - float(d["y"][i])) / float(d["ds"]), al.y)
			var ac := Vector3(d["n"][i].x, d["t"][i], d["n"][i].y)
			var nr := up.cross(ac).normalized()
			best = {"deck": h[0], "along": h[1], "across": h[2], "y": h[3], "normal": nr if nr.y > 0.0 else -nr,
				"cls": d["cls"], "layer": d["layer"]}
	return best


## The deck a street that is a bridge there runs on, by the way it heads and its
## layer (never by height); NAN when none.
func road_y(x: float, z: float, dir: Vector2, layer: int) -> float:
	var best := NAN
	var score := 0.8
	for h: Array in over(x, z):
		var d: Dictionary = decks[h[0]]
		if bool(d.get("foot", false)):
			continue
		var i := int(h[4])
		var al: Vector2 = ((d["pts"][i + 1] as Vector2) - d["pts"][i]).normalized()
		var f := absf(al.dot(dir)) + (0.5 if int(d["layer"]) == layer else 0.0)
		if f > score:
			score = f
			best = h[3]
	return best


## Outline of a deck in plan.
static func outline(d: Dictionary, grow := 0.0) -> PackedVector2Array:
	var pts: PackedVector2Array = d["pts"]
	var out := PackedVector2Array()
	var w := float(d["w"]) + grow
	for i in pts.size():
		out.append(pts[i] + (d["n"][i] as Vector2) * w)
	for i in range(pts.size() - 1, -1, -1):
		out.append(pts[i] - (d["n"][i] as Vector2) * w)
	return out


## A deck as a plain solid slab: [vertices, normals], triangles wound clockwise from outside.
static func slab(d: Dictionary) -> Array:
	var v := PackedVector3Array()
	var nn := PackedVector3Array()
	var pts: PackedVector2Array = d["pts"]
	var w := float(d["w"])
	var rings: Array = []
	for i in pts.size():
		var n: Vector2 = d["n"][i]
		var y := float(d["y"][i])
		var t := float(d["t"][i]) * w
		var r := pts[i] + n * w
		var l := pts[i] - n * w
		var dp := float(d["depth"])
		rings.append([Vector3(l.x, y - t, l.y), Vector3(r.x, y + t, r.y), Vector3(r.x, y + t - dp, r.y), Vector3(l.x, y - t - dp, l.y)])
	for i in rings.size() - 1:
		var a: Array = rings[i]
		var b: Array = rings[i + 1]
		var mid: Vector3 = (a[0] + a[2] + b[0] + b[2]) * 0.25
		for s in 4:
			_quad(v, nn, a[s], a[(s + 1) % 4], b[(s + 1) % 4], b[s], mid)
	var m0: Vector3 = (rings[1][0] + rings[1][2]) * 0.5
	_quad(v, nn, rings[0][0], rings[0][1], rings[0][2], rings[0][3], m0)
	var z: Array = rings[-1]
	var m1: Vector3 = (rings[-2][0] + rings[-2][2]) * 0.5
	_quad(v, nn, z[0], z[1], z[2], z[3], m1)
	return [v, nn]


static func _quad(v: PackedVector3Array, nn: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3, inside: Vector3) -> void:
	var n := (b - a).cross(c - a).normalized()
	var out := n.dot((a + c) * 0.5 - inside) > 0.0
	# Godot's front face is clockwise: cross(b - a, c - a) points away from the viewer.
	if out:
		v.append_array([a, c, b, a, d, c])
		for i in 6:
			nn.append(n)
	else:
		v.append_array([a, b, c, a, c, d])
		for i in 6:
			nn.append(-n)
