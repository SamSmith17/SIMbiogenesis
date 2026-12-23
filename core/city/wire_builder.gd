class_name WireBuilder
extends RefCounted
## The wires between poles and to the houses, as ribbons that turn to the camera
## (F-058 slice 4a). Pure: hand it heights, it gives arrays.

const CLEAR_M := 4.7
const SAG_K := 0.00042          # a parabola: sag = K x span squared (0.7 m on 40 m)
const DROP_SAG_K := 0.0009
const RAISE_MAX_M := 2.5
const SEG_NEAR := 8
const SEG_FAR := 3
## Half widths drawn: the bare primary, the twisted house cable.
const R_PRIMARY := 0.007
const R_SECOND := 0.014
const R_DROP := 0.010
## What a Strip's arrays carry besides the usual: CUSTOM0 = two floats.
const FORMAT := Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT


static func sag_for(ln: float, drop: bool = false) -> float:
	return minf((DROP_SAG_K if drop else SAG_K) * ln * ln, ln * 0.035)


static func y_at(ya: float, yb: float, sag: float, t: float) -> float:
	return lerpf(ya, yb, t) - 4.0 * sag * t * (1.0 - t)


## The lowest wire of a span kept `CLEAR_M` over the ground: first pulled tighter,
## then both poles raised. `g` = ground heights at even steps from a to b.
static func fit_span(ya: float, yb: float, g: PackedFloat32Array, ln: float) -> Dictionary:
	var full := sag_for(ln)
	for k: float in [1.0, 0.75, 0.5, 0.35]:
		var sag := full * k
		if _short(ya, yb, g, sag) <= 0.0:
			return {"sag": sag, "raise": 0.0}
	var tight := full * 0.35
	return {"sag": tight, "raise": minf(_short(ya, yb, g, tight), RAISE_MAX_M)}


## How much the wire is too low by (0 or less = clear).
static func _short(ya: float, yb: float, g: PackedFloat32Array, sag: float) -> float:
	var worst := -INF
	for i in range(1, g.size() - 1):
		worst = maxf(worst, g[i] + CLEAR_M - y_at(ya, yb, sag, float(i) / float(g.size() - 1)))
	return worst


class Strip:
	var v := PackedVector3Array()
	var n := PackedVector3Array()     # along the wire
	var uv := PackedVector2Array()    # which side, half width
	var uv2 := PackedVector2Array()   # how far it may swing, seed + feeder
	var c0 := PackedFloat32Array()    # metres of wire from the feed, share of its power carried
	var ix := PackedInt32Array()

	## `s0` = metres from the feed at a, `dir` 1 when power runs from a to b, -1 the other way.
	func add(a: Vector3, b: Vector3, sag: float, r: float, seed01: float, feeder: int, segs: int,
			s0 := 0.0, dir := 1.0, carry := 0.0) -> void:
		var ln := a.distance_to(b)
		var base := v.size()
		var d := b - a
		for i in segs + 1:
			var t := float(i) / float(segs)
			var p := Vector3(a.x + d.x * t, WireBuilder.y_at(a.y, b.y, sag, t), a.z + d.z * t)
			var tan := Vector3(d.x, d.y - 4.0 * sag * (1.0 - 2.0 * t), d.z).normalized()
			var sw := 4.0 * t * (1.0 - t) * sag
			for s: float in [-1.0, 1.0]:
				v.append(p)
				n.append(tan)
				uv.append(Vector2(s, r))
				uv2.append(Vector2(sw, float(feeder) + seed01 * 0.99))
				c0.append(s0 + dir * ln * t)
				c0.append(carry)
			if i < segs:
				var k := base + i * 2
				ix.append_array([k, k + 1, k + 2, k + 1, k + 3, k + 2])

	func arrays() -> Array:
		if v.is_empty():
			return []
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = v
		a[Mesh.ARRAY_NORMAL] = n
		a[Mesh.ARRAY_TEX_UV] = uv
		a[Mesh.ARRAY_TEX_UV2] = uv2
		a[Mesh.ARRAY_CUSTOM0] = c0
		a[Mesh.ARRAY_INDEX] = ix
		return a


## Every wire of one span, [[a, b, sag, half width]...], from two poles' frames.
static func span_wires(kind: String, ka: String, xa: Transform3D, kb: String, xb: Transform3D, sag: float) -> Array:
	var out := []
	var ta := PoleBuilder.ties(ka)
	var tb := PoleBuilder.ties(kb)
	# Turned round against each other, the crossarms would cross their wires.
	var flip := xa.basis.x.dot(xb.basis.x) < 0.0
	if kind != "drop":
		var pa: Array = ta["p"]
		var pb: Array = tb["p"]
		if kind == "three" and pa.size() == 3 and pb.size() == 3:
			for i in 3:
				out.append([xa * (pa[i] as Vector3), xb * (pb[2 - i if flip else i] as Vector3), sag * 0.85, R_PRIMARY])
		elif not pa.is_empty() and not pb.is_empty():
			out.append([xa * (pa[pa.size() / 2] as Vector3), xb * (pb[pb.size() / 2] as Vector3), sag * 0.85, R_PRIMARY])
	out.append([xa * (ta["s"] as Vector3), xb * (tb["s"] as Vector3), sag, R_SECOND])
	return out
