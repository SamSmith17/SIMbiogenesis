class_name TowerBuilder
extends RefCounted
## The shapes of transmission towers (F-058 slice 4b). Pure.
##
## One list of members makes both pictures: the mesh seen close up, and the soft
## lines drawn at any distance (WireBuilder.Strip). The lines run inside the bars, so
## close up the bars hide them and no camera ever sees a change-over.

## Legs run on this far down: the ground far from the site is coarse.
const BURIED_M := 6.0
const STEEL := Color(0.30, 0.31, 0.32)
const POLE_STEEL := Color(0.22, 0.20, 0.18)


class Bar:
	var a: Vector3
	var b: Vector3
	var ra: float
	var rb: float
	var sides: int
	var col: Color
	var line: bool      # part of the far picture

	func _init(p: Vector3, q: Vector3, r0: float, r1: float, n: int, c: Color, l: bool) -> void:
		a = p
		b = q
		ra = r0
		rb = r1
		sides = n
		col = c
		line = l


static func members(s: Dictionary) -> Array:
	var out := []
	match str(s["shape"]):
		"lattice":
			_lattice(out, s)
		"flat":
			_flat(out, s)
		"pole":
			_pole(out, s)
		_:
			_frame(out, s)
	# Insulators: strings under the arms, or posts out from a pole.
	for i in (s["ties"] as Array).size():
		var tip: Vector3 = s["tips"][i]
		var tie: Vector3 = s["ties"][i]
		if tip.distance_to(tie) > 0.05:
			out.append(Bar.new(tip, tie, 0.09, 0.09, 6, PoleBuilder.GLASS, false))
	return out


static func _pole(out: Array, s: Dictionary) -> void:
	var h: float = s["h"]
	var col: Color = PoleBuilder.WOOD if s["wood"] else POLE_STEEL
	var r := 0.16 + h * 0.008
	out.append(Bar.new(Vector3(0, -BURIED_M, 0), Vector3(0, h, 0), r, r * 0.5, 10, col, true))
	for arm: Dictionary in s["arms"]:
		for x: float in [arm["x0"], arm["x1"]]:
			if x == 0.0:
				continue
			var y: float = arm["y"]
			var post := int(s["n"]) <= 3
			out.append(Bar.new(Vector3(0, y - (0.25 if post else 0.5), 0), Vector3(x, y, 0), 0.08, 0.06, 6,
				PoleBuilder.GLASS if post else (PoleBuilder.WOOD_PALE if s["wood"] else POLE_STEEL), true))


static func _frame(out: Array, s: Dictionary) -> void:
	var h: float = s["h"]
	var arm: Dictionary = s["arms"][0]
	var x := leg_x(s)
	var y: float = arm["y"]
	var col: Color = PoleBuilder.WOOD if s["wood"] else STEEL
	var r := 0.14 + h * 0.006
	for sg: float in [-1.0, 1.0]:
		out.append(Bar.new(Vector3(x * sg, -BURIED_M, 0), Vector3(x * sg, h, 0), r, r * 0.7, 8, col, true))
	out.append(Bar.new(Vector3(arm["x0"], y, 0), Vector3(arm["x1"], y, 0), 0.13, 0.13, 4,
		PoleBuilder.WOOD_PALE if s["wood"] else STEEL, true))
	if s["shape"] == "hframe":
		out.append(Bar.new(Vector3(-x, y - 6.0, 0), Vector3(x, y - 1.2, 0), 0.07, 0.07, 4, col, true))
		out.append(Bar.new(Vector3(x, y - 6.0, 0), Vector3(-x, y - 1.2, 0), 0.07, 0.07, 4, col, true))


## A lattice body to a waist, two arms up from it to a level beam: the middle wire hangs
## in the window between them.
static func _flat(out: Array, s: Dictionary) -> void:
	var h: float = s["h"]
	var arm: Dictionary = s["arms"][0]
	var y: float = arm["y"]
	var half: float = arm["x1"]
	var r := 0.05 + h * 0.0022
	var body := {"h": h, "arms": [{"y": y - half * 0.95 - 1.0}]}
	var waist: float = body["arms"][0]["y"]
	_body(out, body, r)
	for sg: float in [-1.0, 1.0]:
		var hx := half * TowerSpec.HEAD_K * sg
		var peak := Vector3(hx, h, 0)
		for z: float in [-1.0, 1.0]:
			var w := _half(body, waist)
			var foot := Vector3(w * sg, waist, w * z)
			var inner := Vector3(hx - 0.7 * sg, y, 0.6 * z)
			var outer := Vector3(hx + 0.7 * sg, y, 0.6 * z)
			out.append(Bar.new(foot, outer, r, r * 0.8, 4, STEEL, z > 0.0))
			out.append(Bar.new(Vector3(-w * sg * 0.1, waist + 1.2, w * z), inner, r * 0.8, r * 0.7, 4, STEEL, z < 0.0))
			out.append(Bar.new(inner, peak, r * 0.6, r * 0.5, 4, STEEL, z > 0.0))
			out.append(Bar.new(outer, peak, r * 0.6, r * 0.5, 4, STEEL, false))
			for t: float in [0.3, 0.6, 0.85]:
				out.append(Bar.new(foot.lerp(outer, t), Vector3(-w * sg * 0.1, waist + 1.2, w * z).lerp(inner, t - 0.12), r * 0.4, r * 0.4, 3, STEEL, false))
			# The beam: a deep middle, its ends drawn to a point.
			out.append(Bar.new(outer, Vector3(half * sg, y, 0), r * 0.6, r * 0.5, 4, STEEL, z > 0.0))
			out.append(Bar.new(outer + Vector3(0, 1.3, 0), Vector3(half * sg, y, 0), r * 0.5, r * 0.5, 4, STEEL, z < 0.0))
	for z: float in [-1.0, 1.0]:
		var a := Vector3(-half * TowerSpec.HEAD_K, y, 0.6 * z)
		var b := Vector3(half * TowerSpec.HEAD_K, y, 0.6 * z)
		var up := Vector3(0, 1.3, 0)
		out.append(Bar.new(a, b, r * 0.7, r * 0.7, 4, STEEL, z > 0.0))
		out.append(Bar.new(a + up, b + up, r * 0.6, r * 0.6, 4, STEEL, z < 0.0))
		for i in 8:
			var t := float(i) / 8.0
			var o := 0.125 if i % 2 == 0 else 0.0
			out.append(Bar.new(a.lerp(b, t + o), a.lerp(b, t + 0.125 - o) + up, r * 0.35, r * 0.35, 3, STEEL, false))


## Half the body's width at height y.
static func _half(s: Dictionary, y: float) -> float:
	var h: float = s["h"]
	var waist: float = s["arms"][0]["y"]
	var top: float = s["arms"][-1]["y"]
	var ww := 0.32 + h * 0.012
	if y <= waist:
		return lerpf(h * 0.09, ww, clampf(y / waist, -0.4, 1.0))
	if y <= top:
		return lerpf(ww, ww * 0.75, (y - waist) / maxf(top - waist, 0.1))
	return lerpf(ww * 0.75, 0.06, clampf((y - top) / maxf(h - top, 0.1), 0.0, 1.0))


static func _corner(s: Dictionary, y: float, k: int) -> Vector3:
	var w := _half(s, y)
	return Vector3(w if k == 0 or k == 3 else -w, y, w if k < 2 else -w)


static func _lattice(out: Array, s: Dictionary) -> void:
	var h: float = s["h"]
	var r := 0.05 + h * 0.0022
	_body(out, s, r)
	for arm: Dictionary in s["arms"]:
		_arm(out, s, arm, r)


static func _body(out: Array, s: Dictionary, r: float) -> void:
	var h: float = s["h"]
	var waist: float = s["arms"][0]["y"]
	var top: float = s["arms"][-1]["y"]
	# Panels about as tall as they are wide, fitted to end at the lowest arm.
	var ys := [0.0]
	while ys[-1] < waist - 0.01 and ys.size() < 9:
		ys.append(float(ys[-1]) + 2.3 * _half(s, ys[-1]) + 0.35)
	var k0 := waist / float(ys[-1])
	for i in ys.size():
		ys[i] = float(ys[i]) * k0
	var body := ys.size() - 1
	for i in range(1, (s["arms"] as Array).size()):
		ys.append(float(s["arms"][i]["y"]))
	for c in 4:
		out.append(Bar.new(_corner(s, -BURIED_M, c), _corner(s, waist, c), r * 1.25, r, 4, STEEL, true))
		if top > waist + 0.1:
			out.append(Bar.new(_corner(s, waist, c), _corner(s, top, c), r, r * 0.8, 4, STEEL, true))
		if s.has("ties"):
			out.append(Bar.new(_corner(s, top, c), Vector3(0, h, 0), r * 0.8, r * 0.6, 4, STEEL, c % 2 == 0))
	for i in ys.size() - 1:
		for c in 4:
			var d := (c + 1) % 4
			# One brace a face runs on in the far picture, turn about.
			out.append(Bar.new(_corner(s, ys[i], c), _corner(s, ys[i + 1], d), r * 0.5, r * 0.5, 3, STEEL, i < body and c % 2 == i % 2))
			out.append(Bar.new(_corner(s, ys[i], d), _corner(s, ys[i + 1], c), r * 0.5, r * 0.5, 3, STEEL, false))
			out.append(Bar.new(_corner(s, ys[i + 1], c), _corner(s, ys[i + 1], d), r * 0.5, r * 0.5, 3, STEEL, false))


static func _arm(out: Array, s: Dictionary, arm: Dictionary, r: float) -> void:
	var h: float = s["h"]
	var y: float = arm["y"]
	for x: float in [arm["x0"], arm["x1"]]:
		if x == 0.0:
			continue
		var tip := Vector3(x, y, 0)
		var w := _half(s, y)
		var sx := signf(x)
		var rise := minf(0.9 + absf(x) * 0.12, h - y - 0.2)
		var up := _half(s, y + rise)
		for z: float in [-1.0, 1.0]:
			var low := Vector3(w * sx, y, w * z)
			var high := Vector3(up * sx, y + rise, up * z)
			out.append(Bar.new(low, tip, r * 0.7, r * 0.6, 4, STEEL, z > 0.0))
			out.append(Bar.new(high, tip, r * 0.6, r * 0.6, 4, STEEL, z < 0.0))
			for t: float in [0.33, 0.66]:
				out.append(Bar.new(low.lerp(tip, t), high.lerp(tip, t - 0.2), r * 0.35, r * 0.35, 3, STEEL, false))


static func geo(s: Dictionary) -> PoleBuilder.Geo:
	var g := PoleBuilder.Geo.new()
	for m: Bar in members(s):
		g.bar(m.a, m.b, m.ra, m.rb, m.sides, PoleBuilder._k(m.col), false, m.sides >= 6)
	return g


static var _made := {}
static var _lock := Mutex.new()


## The close-up mesh of a kind, made once a session (workers ask for it too).
static func mesh_for(s: Dictionary) -> ArrayMesh:
	_lock.lock()
	if not _made.has(s["key"]):
		_made[s["key"]] = mesh(s)
	var m: ArrayMesh = _made[s["key"]]
	_lock.unlock()
	return m


## Where its legs meet the ground, in its own frame.
static func feet(s: Dictionary) -> Array:
	match str(s["shape"]):
		"lattice", "flat":
			return range(4).map(func(k: int) -> Vector3: return _corner(s, 0.0, k))
		"pole":
			return [Vector3.ZERO]
	var x := leg_x(s)
	return [Vector3(-x, 0, 0), Vector3(x, 0, 0)]


static func leg_x(s: Dictionary) -> float:
	return float(s["arms"][0]["x1"]) * (0.55 if s["shape"] == "hframe" else 0.92)


static func mesh(s: Dictionary) -> ArrayMesh:
	var g := geo(s)
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = g.v
	a[Mesh.ARRAY_NORMAL] = g.n
	a[Mesh.ARRAY_COLOR] = g.c
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return m


## The far picture: [[from, to, half width]...] in the tower's own frame.
static func lines(s: Dictionary) -> Array:
	var out := []
	for m: Bar in members(s):
		if m.line:
			out.append([m.a, m.b, minf(m.ra, m.rb) * (0.6 if m.sides < 6 else 0.9)])
	return out
