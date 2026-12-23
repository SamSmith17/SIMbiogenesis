class_name TowerSpec
extends RefCounted
## What a transmission tower looks like, from its OSM tags and its line's voltage
## (F-058 slice 4b). Pure. A tower's frame is PoleBuilder.frame: +Z along the line,
## its arms along X, the origin at its foot.
##
## Heights are common published ranges (the table in the plan); arm lengths, spacing
## and insulator lengths are estimates that grow with the voltage.

## [up to kV, class, height m]
const CLASSES := [[69, 69, 18.0], [138, 115, 21.0], [161, 161, 25.0], [287, 230, 24.0], [420, 345, 40.0], [100000, 500, 40.0]]
const UNKNOWN_KV := 115
const MAX_CABLES := 12
const PORTAL_H := 14.0
const HEAD_K := 0.55             # where a frame's legs meet its beam, a share of its half width


## The highest voltage in a tag such as "230000;92000", in kV; 0 = not said.
static func kv_of(tag: Variant) -> int:
	var best := 0
	for part: String in str(tag).split(";", false):
		var s := part.strip_edges()
		if s.is_valid_int():
			best = maxi(best, int(roundf(float(s) / 1000.0)))
	return best


static func class_of(kv: int) -> Array:
	var k := kv if kv > 0 else UNKNOWN_KV
	for c: Array in CLASSES:
		if k <= int(c[0]):
			return c
	return CLASSES[-1]


## How many wires a line carries: `cables` ("3;3" = 6), else three a circuit.
static func cables_of(tags: Dictionary) -> int:
	var n := 0
	for part: String in str(tags.get("cables", "")).split(";", false):
		if part.strip_edges().is_valid_int():
			n += int(part.strip_edges())
	if n <= 0:
		var c := str(tags.get("circuits", "")).strip_edges()
		n = 3 * (clampi(int(c), 1, 4) if c.is_valid_int() else 1)
	return clampi(n, 1, MAX_CABLES)


static func _num(tag: Variant) -> float:
	var s := str(tag).strip_edges().trim_suffix("m").strip_edges()
	return float(s) if s.is_valid_float() else 0.0


## lattice | flat (a lattice whose head is a frame, its wires side by side) | pole | hframe | portal
static func shape_of(power: String, tags: Dictionary, kv: int, n: int) -> String:
	var cls := int(class_of(kv)[1])
	if power == "portal":
		return "portal"
	var st := str(tags.get("structure", ""))
	var de := str(tags.get("design", "")).get_slice(";", 0)
	if de in ["portal", "h-frame", "guyed_h-frame"] and n <= 3:
		return "hframe"
	if st == "lattice":
		return _head(de, cls, n)
	if st in ["tubular", "solid"]:
		return "pole"
	if power == "pole" or str(tags.get("material", "")) == "wood":
		return "hframe" if cls >= 230 and n <= 3 else "pole"
	return _head(de, cls, n)


## One circuit at 345 kV and up mostly hangs level, the middle wire in a window.
static func _head(design: String, cls: int, n: int) -> String:
	return "flat" if n == 3 and cls >= 345 and design in ["", "delta"] else "lattice"


## Wires a side at each level, lowest first, as shares of that side.
static func _levels(shape: String, design: String, n: int) -> Array:
	if shape == "pole":
		return [1, 1, 1] if n > 2 else [1]
	match design:
		"one-level":
			return [1]
		"two-level":
			return [1, 1]
		"donau":
			return [2, 1]
		"donau_inverse":
			return [1, 2]
		"three-level", "barrel":
			return [1, 1, 1]
	if n <= 2:
		return [1]
	return [1, 1] if n <= 4 else [1, 1, 1]


## `count` wires shared over the levels by weight, the lowest first.
static func _share(count: int, w: Array) -> Array:
	var out := []
	var total := 0
	for x: int in w:
		out.append(0)
		total += x
	for i in count:
		var best := 0
		var gap := -INF
		for k in w.size():
			var g := float(w[k]) * float(count) / float(total) - float(out[k])
			if g > gap + 0.001:
				gap = g
				best = k
		out[best] = int(out[best]) + 1
	return out


## {key, shape, h, n, cls, wood, arms: [{y, x0, x1}], ties: [Vector3], tips: [Vector3],
##  shields: [Vector3], ins, low}
static func make(power: String, tags: Dictionary, kv: int, n: int) -> Dictionary:
	var c := class_of(kv)
	var cls := float(c[1])
	n = clampi(n, 1, MAX_CABLES)
	var shape := shape_of(power, tags, kv, n)
	var design := str(tags.get("design", "")).get_slice(";", 0)
	var h := _num(tags.get("height", ""))
	if h < 8.0:
		h = PORTAL_H if shape == "portal" else float(c[2])
	h = clampf(roundf(h / 3.0) * 3.0, 9.0, 150.0)
	var a := 1.5 + cls * 0.0145      # how far out the first wire hangs
	var v := 1.2 + cls * 0.0135      # between levels
	var ins := 0.5 + cls * 0.0075
	var wood := shape in ["pole", "hframe"] and cls <= 230.0 and str(tags.get("material", "")) != "steel"
	var arms := []
	var tips := []
	var ties := []
	var shields := []
	if shape in ["hframe", "portal", "flat"]:
		var y: float = h - {"hframe": 1.8, "portal": 0.6, "flat": 3.6}[shape]
		var half := a if n <= 3 else a * float(n - 1) * 0.5
		arms.append({"y": y, "x0": -half - 0.4, "x1": half + 0.4})
		for i in n:
			var x := 0.0 if n == 1 else lerpf(-half, half, float(i) / float(n - 1))
			tips.append(Vector3(x, y, 0))
			ties.append(Vector3(x, y - ins, 0))
		if shape != "portal":
			shields = [Vector3(-half * HEAD_K, h, 0), Vector3(half * HEAD_K, h, 0)]
	else:
		var w := _levels(shape, design, n)
		var right := n / 2
		var sides := [_share(n - right, w), _share(right, w)]
		if shape == "pole" and n == 3:
			sides = [[0, 1, 0], [1, 0, 1]]     # staggered, one on the far side
		var peak := 1.2 + cls * 0.008
		var top := h - peak
		for k in w.size():
			var y := top - v * float(w.size() - 1 - k)
			# Of three levels the middle arm is the longest.
			var bulge := 1.18 if w.size() == 3 and k == 1 else 1.0
			var reach := a * (0.45 if shape == "pole" and n <= 3 else (0.8 if shape == "pole" else 1.0)) * bulge
			var ends := [0.0, 0.0]
			for s in 2:
				for j in int(sides[s][k]):
					var x := (reach + float(j) * a * 0.95) * (-1.0 if s == 0 else 1.0)
					ends[s] = x
					tips.append(Vector3(x, y, 0))
					ties.append(Vector3(x, y - (0.0 if shape == "pole" and n <= 3 else ins), 0))
			arms.append({"y": y, "x0": ends[0], "x1": ends[1]})
		if cls > 69.0:
			shields = [Vector3(0, h, 0)]
	var low := INF
	for t: Vector3 in ties:
		low = minf(low, t.y)
	return {"key": "%s|%d|%d|%d|%s|%d" % [shape, int(h), n, int(cls), design if shape == "lattice" else "", int(wood)],
		"shape": shape, "h": h, "n": n, "cls": int(cls), "wood": wood, "arms": arms, "tips": tips, "ties": ties,
		"shields": shields, "ins": ins, "low": low}


## How far a wire must stay over the ground, m (grows with the voltage; estimate).
static func clearance(kv: int) -> float:
	return 6.0 + float(class_of(kv)[1]) * 0.006


## Which tie of `b` each of the first `n` ties of `a` runs to, never two to one.
## `turned`: b's arms point the other way. Returns [[index in a, index in b]...].
static func match_ties(a: Array, b: Array, n: int, turned: bool) -> Array:
	var out := []
	var ma := _reach(a)
	var mb := _reach(b)
	# A line with fewer wires than its tower carries hangs on the nearer side's.
	var from := range(a.size())
	var used := {}
	var m := mini(n, mini(a.size(), b.size()))
	if m <= 0:
		return out
	var pairs := []
	for i: int in from:
		for j in b.size():
			var p: Vector3 = a[i]
			var q: Vector3 = b[j]
			var qx := -q.x if turned else q.x
			var d := Vector2(p.x / ma.x - qx / mb.x, (p.y - ma.z) / ma.y - (q.y - mb.z) / mb.y).length()
			pairs.append([d + 0.0001 * float(i * b.size() + j), i, j])
	pairs.sort()
	var ua := {}
	for p: Array in pairs:
		if ua.has(p[1]) or used.has(p[2]):
			continue
		ua[p[1]] = true
		used[p[2]] = true
		out.append([p[1], p[2]])
		if out.size() >= m:
			break
	return out


static func _reach(t: Array) -> Vector3:
	var x := 0.1
	var lo := INF
	var hi := -INF
	for p: Vector3 in t:
		x = maxf(x, absf(p.x))
		lo = minf(lo, p.y)
		hi = maxf(hi, p.y)
	return Vector3(x, maxf(hi - lo, 1.0), lo)
