class_name SnowCapMesh
extends RefCounted

## The mesh of ONE snow cap (F-051 Phase 4b): the up-facing faces of a roof or a prop, drawn again as one
## surface that the cap shader (core/snow/snow_cap.gdshader) lifts straight up by the snow's depth.
## Pure and thread safe: SnowCaps runs `build` on a worker. LOOK ONLY.
##
## WHAT IS CHOSEN. Triangles whose normal points at least UP_MIN up (60 degrees of pitch at most), after
## welding by position (WELD_M). Faces smaller than MIN_FACE_M2 all together get no cap. Over MAX_TRIS
## chosen triangles only the largest are kept.
##
## THE SHAPE. An edge used by one chosen triangle is on the OUTLINE. Vertices on the outline rise only
## RIM_WEIGHT of the way and the full height is reached RIM_M further in, so a cap has a rounded shoulder,
## also on a large flat face made of two triangles. From every outline edge a SKIRT hangs down to the
## surface, so the cap is closed from the side.
##
## PER VERTEX. NORMAL: the smooth normal of the surface (a skirt's leans out). CUSTOM0 (4 floats):
##   x  how much of the lift this vertex takes (0 at a skirt's foot, less on steeper faces: 0 at UP_MIN,
##      all from UP_FULL)
##   y  1 on the top, 0 on a skirt
##   z, w  on the outline: the way out of the cap (x and z of a unit vector in the cap's own frame)
## UV.x is the most snow this face can hold, metres (LIFT_PER_WIDTH).
## Winding is Godot's (clockwise from the front), as the source's.

const UP_MIN := 0.5
const UP_FULL := 0.85
const WELD_M := 0.01
const RIM_M := 0.12
const RIM_WEIGHT := 0.35
const MIN_FACE_M2 := 0.04
const MAX_TRIS := 60000
## A face this far under another chosen face, over most of it, lies under a roof: a floor, a shelf, the ledge along a
## wall under the eave. It gets no snow (left to the shader's half-metre cover map alone, scraps of it stood on the ledge).
const UNDER_M := 0.5
const UNDER_CELL_M := 0.25
const UNDER_CELLS := 512
## This many of a triangle's seven spots (middle, corners, edges) must be covered.
const UNDER_OF_7 := 4
## A face holds no more snow than this many times its own width: a beam or a ledge a hand wide has a hand of snow on it,
## not a wall of it. Width = 2 x area / outline (a long strip's own width, half a square's side). An estimate.
const LIFT_PER_WIDTH := 1.2
## Faces this close together, side by side at one height, are one surface: the planks of a deck.
const BRIDGE_M := 0.04
const BRIDGE_FACES := 4000
## Fabric (a tent, a tarp) sheds its snow when pitched over 25 degrees.
const FABRIC_UP := 0.9063
## A value no normal reaches: this surface never gets a cap.
const NEVER := 2.0
## What ImportMaterialFixer.classify calls a surface that holds no cap.
const NO_CAP_CLASSES := ["glass", "mirror", "water", "solar"]
const CUSTOM_FLAGS := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT


## How far up a face of this material must point to hold a cap: UP_MIN as a rule, FABRIC_UP for cloth,
## NEVER for glass, mirrors, water, solar panels and anything see-through.
static func material_min_up(mat_name: String, transparent: bool) -> float:
	if transparent:
		return NEVER
	var cls := ImportMaterialFixer.classify(mat_name)
	if cls in NO_CAP_CLASSES:
		return NEVER
	if cls == "fabric":
		return FABRIC_UP
	return UP_MIN


## The share of the lift a face pointing `up` (the up part of its unit normal) takes.
static func steep_weight(up: float) -> float:
	return smoothstep(UP_MIN, UP_FULL, up)


## One flag a triangle of `pa` (corners in threes): 1 = under another of them (UNDER_M). `up` is a unit vector.
static func covered(pa: PackedVector3Array, up: Vector3) -> PackedByteArray:
	var n := pa.size() / 3
	var out := PackedByteArray()
	out.resize(n)
	if n < 2:
		return out
	var ex := up.cross(Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
	var ez := ex.cross(up)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	var flat := PackedVector2Array()
	var high := PackedFloat32Array()
	flat.resize(pa.size())
	high.resize(pa.size())
	for i in pa.size():
		var p := Vector2(pa[i].dot(ex), pa[i].dot(ez))
		flat[i] = p
		high[i] = pa[i].dot(up)
		lo = lo.min(p)
		hi = hi.max(p)
	var cell := maxf(UNDER_CELL_M, maxf(hi.x - lo.x, hi.y - lo.y) / float(UNDER_CELLS - 1))
	var w := int((hi.x - lo.x) / cell) + 1
	var h := int((hi.y - lo.y) / cell) + 1
	var top := PackedFloat32Array()
	top.resize(w * h)
	top.fill(-INF)
	for t in n:
		var a := (flat[t * 3] - lo) / cell
		var b := (flat[t * 3 + 1] - lo) / cell
		var c := (flat[t * 3 + 2] - lo) / cell
		var den := (b - a).cross(c - a)
		if absf(den) < 1e-6:
			continue
		var x0 := maxi(int(floorf(minf(a.x, minf(b.x, c.x)))), 0)
		var x1 := mini(int(maxf(a.x, maxf(b.x, c.x))), w - 1)
		var z0 := maxi(int(floorf(minf(a.y, minf(b.y, c.y)))), 0)
		var z1 := mini(int(maxf(a.y, maxf(b.y, c.y))), h - 1)
		for z in range(z0, z1 + 1):
			for x in range(x0, x1 + 1):
				var q := Vector2(float(x) + 0.5, float(z) + 0.5) - a
				var v := q.cross(c - a) / den
				var u := (b - a).cross(q) / den
				if v < 0.0 or u < 0.0 or u + v > 1.0:
					continue
				var y := high[t * 3] + (high[t * 3 + 1] - high[t * 3]) * v + (high[t * 3 + 2] - high[t * 3]) * u
				if y > top[z * w + x]:
					top[z * w + x] = y
	for t in n:
		var i := t * 3
		var mid := (flat[i] + flat[i + 1] + flat[i + 2]) / 3.0
		var mid_h := (high[i] + high[i + 1] + high[i + 2]) / 3.0
		var under := 0
		for k in 7:
			var p := mid
			var y := mid_h
			if k > 0:
				var j := (k - 1) % 3
				p = flat[i + j]
				y = high[i + j]
				if k > 3:
					p = (p + flat[i + (j + 1) % 3]) * 0.5
					y = (y + high[i + (j + 1) % 3]) * 0.5
				p = p.lerp(mid, 0.15)
				y = lerpf(y, mid_h, 0.15)
			var g := (p - lo) / cell
			if top[clampi(int(g.y), 0, h - 1) * w + clampi(int(g.x), 0, w - 1)] >= y + UNDER_M:
				under += 1
		out[t] = 1 if under >= UNDER_OF_7 else 0
	return out


## A box's twelve triangles, wound as the engine winds them. A BoxMesh lives on the graphics card only.
static func box_faces(size: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	var h := size * 0.5
	for axis in 3:
		for side: float in [1.0, -1.0]:
			var n := Vector3.ZERO
			n[axis] = side
			var u := Vector3.ZERO
			u[(axis + 1) % 3] = 1.0
			var v := n.cross(u)
			var a := (n - u - v) * h
			var b := (n + u - v) * h
			var c := (n + u + v) * h
			var d := (n - u + v) * h
			out.append_array(PackedVector3Array([a, c, b, a, d, c]))
	return out


## `surfaces`: [{verts: PackedVector3Array, indices: PackedInt32Array (may be empty), xf: Transform3D into
## the cap's frame (metres), min_up: float, norms: PackedVector3Array (optional)}]. With `norms`, a triangle faces the way
## its corners' normals do, whatever its winding: the mapped houses' roofs are drawn on both sides and wound backwards. `up_local`: straight up, in the cap's frame.
## `opts`: {max_tris, min_face_m2, rim_m, weld_m, cancel: Callable -> bool}.
## Returns Mesh arrays for ONE surface (add with CUSTOM_FLAGS), or [] when nothing holds snow.
static func build(surfaces: Array, up_local: Vector3, opts: Dictionary = {}) -> Array:
	var up := up_local.normalized() if up_local.length_squared() > 1e-9 else Vector3.UP
	var max_tris := int(opts.get("max_tris", MAX_TRIS))
	var min_face := float(opts.get("min_face_m2", MIN_FACE_M2))
	var rim := float(opts.get("rim_m", RIM_M))
	var weld := maxf(float(opts.get("weld_m", WELD_M)), 1e-5)
	var cancel: Callable = opts.get("cancel", Callable())

	# 1. The triangles that face up.
	var pa := PackedVector3Array()
	var areas := PackedFloat32Array()
	var ups := PackedFloat32Array()
	for sv: Variant in surfaces:
		var s: Dictionary = sv
		var verts: PackedVector3Array = s.get("verts", PackedVector3Array())
		var idx: PackedInt32Array = s.get("indices", PackedInt32Array())
		var xf: Transform3D = s.get("xf", Transform3D())
		var need := maxf(float(s.get("min_up", UP_MIN)), UP_MIN)
		if need > 1.0 or verts.size() < 3:
			continue
		var norms: PackedVector3Array = s.get("norms", PackedVector3Array())
		var by_norm := norms.size() == verts.size()
		var nb := xf.basis.inverse().transposed() if by_norm else Basis()
		var flip := xf.basis.determinant() < 0.0
		var n := idx.size() / 3 if not idx.is_empty() else verts.size() / 3
		for t in n:
			var a: Vector3
			var b: Vector3
			var c: Vector3
			if idx.is_empty():
				a = verts[t * 3]
				b = verts[t * 3 + 1]
				c = verts[t * 3 + 2]
			else:
				a = verts[idx[t * 3]]
				b = verts[idx[t * 3 + 1]]
				c = verts[idx[t * 3 + 2]]
			a = xf * a
			b = xf * b
			c = xf * c
			if flip:
				var sw := b
				b = c
				c = sw
			# Godot's front face is clockwise: the normal is (c - a) x (b - a).
			var nn := (c - a).cross(b - a)
			var nl := nn.length()
			if nl < 1e-9:
				continue
			if by_norm:
				var i0 := t * 3 if idx.is_empty() else idx[t * 3]
				var i1 := t * 3 + 1 if idx.is_empty() else idx[t * 3 + 1]
				var i2 := t * 3 + 2 if idx.is_empty() else idx[t * 3 + 2]
				if nn.dot(nb * (norms[i0] + norms[i1] + norms[i2])) < 0.0:
					var sw := b
					b = c
					c = sw
					nn = -nn
			var u := nn.dot(up) / nl
			if u < need:
				continue
			pa.append(a)
			pa.append(b)
			pa.append(c)
			areas.append(nl * 0.5)
			ups.append(u)
		if cancel.is_valid() and bool(cancel.call()):
			return []
	var count := areas.size()
	if count == 0:
		return []
	var hidden := covered(pa, up)
	if hidden.has(1):
		var keep_p := PackedVector3Array()
		var keep_a := PackedFloat32Array()
		var keep_u := PackedFloat32Array()
		for t in count:
			if hidden[t] == 0:
				keep_p.append(pa[t * 3])
				keep_p.append(pa[t * 3 + 1])
				keep_p.append(pa[t * 3 + 2])
				keep_a.append(areas[t])
				keep_u.append(ups[t])
		pa = keep_p
		areas = keep_a
		ups = keep_u
		count = areas.size()

	# 2. Too many: the largest only.
	var order := PackedInt32Array()
	order.resize(count)
	for i in count:
		order[i] = i
	if count > max_tris:
		var by_area: Array = []
		by_area.resize(count)
		for i in count:
			by_area[i] = Vector2(-areas[i], float(i))
		by_area.sort()
		order.resize(max_tris)
		for i in max_tris:
			order[i] = int((by_area[i] as Vector2).y)
		order.sort()
		count = max_tris

	# 3. Weld by position.
	var ids := {}
	var vpos := PackedVector3Array()
	var tri := PackedInt32Array()
	var tri_area := PackedFloat32Array()
	var tri_up := PackedFloat32Array()
	var inv := 1.0 / weld
	for oi in count:
		var t := order[oi]
		var v3 := [0, 0, 0]
		for k in 3:
			var p := pa[t * 3 + k]
			var key := Vector3i(roundi(p.x * inv), roundi(p.y * inv), roundi(p.z * inv))
			var id: int = ids.get(key, -1)
			if id < 0:
				id = vpos.size()
				ids[key] = id
				vpos.append(p)
			v3[k] = id
		if v3[0] == v3[1] or v3[1] == v3[2] or v3[0] == v3[2]:
			continue
		tri.append(v3[0])
		tri.append(v3[1])
		tri.append(v3[2])
		tri_area.append(areas[t])
		tri_up.append(ups[t])
	ids.clear()
	var tn := tri_area.size()
	if tn == 0:
		return []
	if cancel.is_valid() and bool(cancel.call()):
		return []

	# 4. Faces: triangles joined by a shared edge. Small faces go.
	var parent := PackedInt32Array()
	parent.resize(tn)
	for i in tn:
		parent[i] = i
	var edge_first := {}
	var edge_count := {}
	for t in tn:
		for k in 3:
			var e := _edge_key(tri[t * 3 + k], tri[t * 3 + (k + 1) % 3])
			if edge_first.has(e):
				edge_count[e] = int(edge_count[e]) + 1
				_union(parent, t, int(edge_first[e]))
			else:
				edge_first[e] = t
				edge_count[e] = 1
	var face_area := {}
	for t in tn:
		var r := _find(parent, t)
		face_area[r] = float(face_area.get(r, 0.0)) + tri_area[t]
	var keep := PackedByteArray()
	keep.resize(tn)
	var kept := 0
	for t in tn:
		keep[t] = 1 if float(face_area[_find(parent, t)]) >= min_face else 0
		kept += keep[t]
	if kept == 0:
		return []

	var lift := _face_lifts(vpos, tri, tri_area, parent, keep, edge_count, face_area, up)
	if cancel.is_valid() and bool(cancel.call()):
		return []

	# 5. Per vertex: the smooth normal, how steep, whether on the outline and which way is out.
	var vn := PackedVector3Array()
	vn.resize(vpos.size())
	var vup := PackedFloat32Array()
	vup.resize(vpos.size())
	var vw := PackedFloat32Array()
	vw.resize(vpos.size())
	var vout := PackedVector3Array()
	vout.resize(vpos.size())
	var on_rim := PackedByteArray()
	on_rim.resize(vpos.size())
	# The (up to two) outline neighbours of each outline vertex.
	var nb := PackedInt32Array()
	nb.resize(vpos.size() * 2)
	nb.fill(-1)
	for t in tn:
		if keep[t] == 0:
			continue
		var a := vpos[tri[t * 3]]
		var b := vpos[tri[t * 3 + 1]]
		var c := vpos[tri[t * 3 + 2]]
		var nn := (c - a).cross(b - a)
		for k in 3:
			var id := tri[t * 3 + k]
			vn[id] += nn
			vup[id] += tri_up[t] * tri_area[t]
			vw[id] += tri_area[t]
		for k in 3:
			var i0 := tri[t * 3 + k]
			var i1 := tri[t * 3 + (k + 1) % 3]
			if int(edge_count[_edge_key(i0, i1)]) != 1:
				continue
			var o := _out_of(vpos[i0], vpos[i1], vpos[tri[t * 3 + (k + 2) % 3]])
			on_rim[i0] = 1
			on_rim[i1] = 1
			nb[i0 * 2 + (0 if nb[i0 * 2] < 0 else 1)] = i1
			nb[i1 * 2 + (0 if nb[i1 * 2] < 0 else 1)] = i0
			vout[i0] += o
			vout[i1] += o
	for i in vpos.size():
		if vw[i] > 0.0:
			vup[i] = steep_weight(vup[i] / vw[i])
		vn[i] = vn[i].normalized() if vn[i].length_squared() > 1e-18 else up
		if on_rim[i] == 1:
			vout[i] = vout[i].normalized() if vout[i].length_squared() > 1e-12 else Vector3.ZERO
	if cancel.is_valid() and bool(cancel.call()):
		return []

	# 6. The top, each triangle cut so that the shoulder is RIM_M wide, and the skirts.
	var out := _Out.new()
	out.up = up
	for t in tn:
		if keep[t] == 0:
			continue
		out.lift = float(lift[_find(parent, t)])
		var i3 := [tri[t * 3], tri[t * 3 + 1], tri[t * 3 + 2]]
		var rim_edge := [false, false, false]
		for k in 3:
			rim_edge[k] = int(edge_count[_edge_key(i3[k], i3[(k + 1) % 3])]) == 1
		_emit_top(out, i3, rim_edge, vpos, vn, vup, vout, on_rim, nb, rim)
		for k in 3:
			if rim_edge[k]:
				_emit_skirt(out, i3[k], i3[(k + 1) % 3], i3[(k + 2) % 3], vpos, vup, vout, up)
		if (t & 2047) == 0 and cancel.is_valid() and bool(cancel.call()):
			return []
	if out.pos.is_empty():
		return []
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = out.pos
	arrays[Mesh.ARRAY_NORMAL] = out.nrm
	arrays[Mesh.ARRAY_CUSTOM0] = out.cus
	arrays[Mesh.ARRAY_TEX_UV] = out.most
	return arrays


## {face: the most snow it can hold, metres}. A face's width is its own, or that of the row of faces it lies in.
static func _face_lifts(vpos: PackedVector3Array, tri: PackedInt32Array, tri_area: PackedFloat32Array, parent: PackedInt32Array,
		keep: PackedByteArray, edge_count: Dictionary, face_area: Dictionary, up: Vector3) -> Dictionary:
	var ex := up.cross(Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
	var ez := ex.cross(up)
	var ids := {}
	var roots := PackedInt32Array()
	var outline := PackedFloat32Array()
	var lo: Array[Vector3] = []
	var hi: Array[Vector3] = []
	for t in tri_area.size():
		if keep[t] == 0:
			continue
		var r := _find(parent, t)
		var f: int = ids.get(r, -1)
		if f < 0:
			f = roots.size()
			ids[r] = f
			roots.append(r)
			outline.append(0.0)
			lo.append(Vector3(INF, INF, INF))
			hi.append(Vector3(-INF, -INF, -INF))
		for k in 3:
			var i0 := tri[t * 3 + k]
			var i1 := tri[t * 3 + (k + 1) % 3]
			var p := vpos[i0]
			var q := Vector3(p.dot(ex), p.dot(up), p.dot(ez))
			lo[f] = lo[f].min(q)
			hi[f] = hi[f].max(q)
			if int(edge_count[_edge_key(i0, i1)]) == 1:
				outline[f] += p.distance_to(vpos[i1])
	var n := roots.size()
	# Planks side by side make one surface.
	var row := PackedInt32Array()
	row.resize(n)
	for f in n:
		row[f] = f
	if n > 1 and n <= BRIDGE_FACES:
		var by_x := range(n)
		by_x.sort_custom(func(a: int, b: int) -> bool: return lo[a].x < lo[b].x)
		for i in n:
			var a: int = by_x[i]
			for j in range(i + 1, n):
				var b: int = by_x[j]
				if lo[b].x > hi[a].x + BRIDGE_M:
					break
				if lo[b].z <= hi[a].z + BRIDGE_M and lo[a].z <= hi[b].z + BRIDGE_M \
						and absf(lo[a].y - lo[b].y) <= BRIDGE_M and absf(hi[a].y - hi[b].y) <= BRIDGE_M:
					_union(row, a, b)
	var row_area := {}
	var row_lo := {}
	var row_hi := {}
	for f in n:
		var g := _find(row, f)
		row_area[g] = float(row_area.get(g, 0.0)) + float(face_area[roots[f]])
		row_lo[g] = (row_lo[g] as Vector3).min(lo[f]) if row_lo.has(g) else lo[f]
		row_hi[g] = (row_hi[g] as Vector3).max(hi[f]) if row_hi.has(g) else hi[f]
	var out := {}
	for f in n:
		var g := _find(row, f)
		var box: Vector3 = (row_hi[g] as Vector3) - (row_lo[g] as Vector3)
		var width := maxf(2.0 * float(face_area[roots[f]]) / maxf(outline[f], 0.001), float(row_area[g]) / maxf(box.x + box.z, 0.001))
		out[roots[f]] = width * LIFT_PER_WIDTH
	return out


## {tris, top, skirt, aabb} of what `build` made.
static func info(arrays: Array) -> Dictionary:
	if arrays.size() < Mesh.ARRAY_MAX or arrays[Mesh.ARRAY_VERTEX] == null:
		return {"tris": 0, "top": 0, "skirt": 0, "aabb": AABB()}
	var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var cus: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	var top := 0
	var box := AABB(pos[0], Vector3.ZERO) if not pos.is_empty() else AABB()
	for i in pos.size():
		box = box.expand(pos[i])
	for t in pos.size() / 3:
		if cus[t * 12 + 1] > 0.5:
			top += 1
	return {"tris": pos.size() / 3, "top": top, "skirt": pos.size() / 3 - top, "aabb": box}


# --- inside ---------------------------------------------------------------------------------------------------------

class _Out extends RefCounted:
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	var cus := PackedFloat32Array()
	var most := PackedVector2Array()
	var lift := 0.0
	var up := Vector3.UP

	func vert(p: Vector3, n: Vector3, w: float, kind: float, o: Vector3) -> void:
		pos.append(p)
		nrm.append(n)
		most.append(Vector2(lift, 0.0))
		cus.append(w)
		cus.append(kind)
		cus.append(o.x)
		cus.append(o.z)


## One point of a cut triangle: where, its normal, its share of the lift, the way out (ZERO inside).
class _Pt extends RefCounted:
	var p := Vector3.ZERO
	var n := Vector3.UP
	var w := 0.0
	var o := Vector3.ZERO

	static func make(p_: Vector3, n_: Vector3, w_: float, o_: Vector3 = Vector3.ZERO) -> _Pt:
		var q := _Pt.new()
		q.p = p_
		q.n = n_
		q.w = w_
		q.o = o_
		return q


static func _edge_key(a: int, b: int) -> int:
	return (mini(a, b) << 24) | maxi(a, b) if maxi(a, b) < (1 << 24) else mini(a, b) * 2147483647 + maxi(a, b)


static func _find(parent: PackedInt32Array, i: int) -> int:
	while parent[i] != i:
		parent[i] = parent[parent[i]]
		i = parent[i]
	return i


static func _union(parent: PackedInt32Array, a: int, b: int) -> void:
	var ra := _find(parent, a)
	var rb := _find(parent, b)
	if ra != rb:
		parent[ra] = rb


## The unit vector across edge a-b, in the triangle's plane, pointing away from its third corner c.
static func _out_of(a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var e := b - a
	var el := e.length()
	if el < 1e-9:
		return Vector3.ZERO
	e /= el
	var o := (a + b) * 0.5 - c
	o -= e * o.dot(e)
	return o.normalized() if o.length_squared() > 1e-18 else Vector3.ZERO


static func _tri(out: _Out, a: _Pt, b: _Pt, c: _Pt) -> void:
	if (c.p - a.p).cross(b.p - a.p).length_squared() < 1e-14:
		return
	out.vert(a.p, a.n, a.w, 1.0, a.o)
	out.vert(b.p, b.n, b.w, 1.0, b.o)
	out.vert(c.p, c.n, c.w, 1.0, c.o)


## A point on the inside edge x-y, `rim` deep in from the outline at x (never past 0.3 of the edge): the
## same point for both triangles that share the edge, since it is worked out from the edge and x's own
## outline neighbours only.
static func _split(x: int, y: int, vpos: PackedVector3Array, vn: PackedVector3Array, vup: PackedFloat32Array,
		nb: PackedInt32Array, rim: float) -> _Pt:
	var d := vpos[y] - vpos[x]
	var dl := d.length()
	var dir := d / maxf(dl, 1e-9)
	var sin_min := 1.0
	for k in 2:
		var o := nb[x * 2 + k]
		if o >= 0 and o != y:
			var e := vpos[o] - vpos[x]
			if e.length_squared() > 1e-12:
				sin_min = minf(sin_min, dir.cross(e.normalized()).length())
	var f := minf(rim / maxf(sin_min, 0.3), dl * 0.3) / maxf(dl, 1e-9)
	return _Pt.make(vpos[x] + d * f, vn[x].lerp(vn[y], f).normalized(), lerpf(vup[x], vup[y], f))


static func _emit_top(out: _Out, i3: Array, rim_edge: Array, vpos: PackedVector3Array, vn: PackedVector3Array,
		vup: PackedFloat32Array, vout: PackedVector3Array, on_rim: PackedByteArray, nb: PackedInt32Array, rim: float) -> void:
	var corner: Array = [null, null, null]
	var any := false
	for k in 3:
		var id: int = i3[k]
		var r := on_rim[id] == 1
		any = any or r
		corner[k] = _Pt.make(vpos[id], vn[id], vup[id] * (RIM_WEIGHT if r else 1.0), vout[id] if r else Vector3.ZERO)
	if not any:
		_tri(out, corner[0], corner[1], corner[2])
		return
	var a: Vector3 = vpos[i3[0]]
	var b: Vector3 = vpos[i3[1]]
	var c: Vector3 = vpos[i3[2]]
	var area2 := (c - a).cross(b - a).length()
	var inradius := area2 / maxf(a.distance_to(b) + b.distance_to(c) + c.distance_to(a), 1e-9)
	# The inner points of each corner, in the triangle's own order: [toward the edge before, toward the edge after].
	var first: Array = [null, null, null]
	var last: Array = [null, null, null]
	var inner: Array = []
	for k in 3:
		var id: int = i3[k]
		var nx: int = i3[(k + 1) % 3]
		var pv: int = i3[(k + 2) % 3]
		var e_next: bool = rim_edge[k]
		var e_prev: bool = rim_edge[(k + 2) % 3]
		if on_rim[id] == 0:
			first[k] = corner[k]
			last[k] = corner[k]
			inner.append(corner[k])
		elif e_next and e_prev:
			# A corner of the outline: one point in from both edges.
			var u1 := (vpos[nx] - vpos[id]).normalized()
			var u2 := (vpos[pv] - vpos[id]).normalized()
			var sin_t := u1.cross(u2).length()
			var r := minf(rim, inradius * 0.5)
			var reach := minf(r / maxf(sin_t, 0.05), 0.3 * minf(vpos[id].distance_to(vpos[nx]), vpos[id].distance_to(vpos[pv])))
			var q := _Pt.make(vpos[id] + (u1 + u2) * reach, vn[id], vup[id])
			first[k] = q
			last[k] = q
			inner.append(q)
		elif e_prev:
			var q := _split(id, nx, vpos, vn, vup, nb, rim)
			first[k] = q
			last[k] = q
			inner.append(q)
		elif e_next:
			var q := _split(id, pv, vpos, vn, vup, nb, rim)
			first[k] = q
			last[k] = q
			inner.append(q)
		else:
			# The outline only touches this corner: cut the corner off.
			var qp := _split(id, pv, vpos, vn, vup, nb, rim)
			var qn := _split(id, nx, vpos, vn, vup, nb, rim)
			first[k] = qp
			last[k] = qn
			inner.append(qp)
			inner.append(qn)
			_tri(out, corner[k], qn, qp)
	# The shoulder along each outline edge.
	for k in 3:
		if rim_edge[k]:
			var k1 := (k + 1) % 3
			_tri(out, corner[k], corner[k1], first[k1])
			_tri(out, corner[k], first[k1], last[k])
	# The inside, at full height.
	for i in range(1, inner.size() - 1):
		_tri(out, inner[0], inner[i], inner[i + 1])


## The skirt under outline edge i0-i1 (i2 = the triangle's third corner): from the lifted edge down to
## the surface, facing out.
static func _emit_skirt(out: _Out, i0: int, i1: int, i2: int, vpos: PackedVector3Array, vup: PackedFloat32Array,
		vout: PackedVector3Array, up: Vector3) -> void:
	var a := vpos[i0]
	var b := vpos[i1]
	var o := _out_of(a, b, vpos[i2])
	var na := (vout[i0] * 0.85 + up * 0.5).normalized()
	var nb := (vout[i1] * 0.85 + up * 0.5).normalized()
	var wa := vup[i0] * RIM_WEIGHT
	var wb := vup[i1] * RIM_WEIGHT
	# Seen from outside, front faces run clockwise: (b - a) x up must point out, else the other way round.
	if (b - a).cross(up).dot(o) >= 0.0:
		out.vert(a, na, wa, 0.0, Vector3.ZERO)
		out.vert(b, nb, wb, 0.0, Vector3.ZERO)
		out.vert(b, nb, 0.0, 0.0, Vector3.ZERO)
		out.vert(a, na, wa, 0.0, Vector3.ZERO)
		out.vert(b, nb, 0.0, 0.0, Vector3.ZERO)
		out.vert(a, na, 0.0, 0.0, Vector3.ZERO)
	else:
		out.vert(b, nb, wb, 0.0, Vector3.ZERO)
		out.vert(a, na, wa, 0.0, Vector3.ZERO)
		out.vert(a, na, 0.0, 0.0, Vector3.ZERO)
		out.vert(b, nb, wb, 0.0, Vector3.ZERO)
		out.vert(a, na, 0.0, 0.0, Vector3.ZERO)
		out.vert(b, nb, 0.0, 0.0, Vector3.ZERO)
