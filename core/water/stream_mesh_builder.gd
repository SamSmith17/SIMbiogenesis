class_name StreamMeshBuilder
extends RefCounted

## The water SURFACE of every flowing feature, as ONE static strip per stream
## plus a small float texture the vertex shader reads — pure except for the
## ground callables bank_refs / drape_refs are handed (main-thread).
##
## The old strip was rebuilt whenever a stream's flow moved (a shower re-meshed
## every stream it touched). Now what changes with the flow (level, half width,
## speed, white water per station) is `station_flow`, 4 floats a station that
## go into one shared atlas texture; the strip itself is built only when the
## stations change (a carve, an edit, a mask or display change):
##   * a station every ~2 m along the arc, ACROSS_VERTS across it. Where the
##     channel is CARVED the water is LEVEL across the station at bed + normal
##     depth, built a touch wider than the water so its edge tucks under the
##     bank. Where it is not carved each vertex drapes onto the ground the
##     terrain draws (a static per-station texture, DRAPE_STEPS offsets) plus
##     a small lift.
##   * culvert / pipe spans emit no strip; a dry station is drawn with half
##     width 0 and the shader drops every triangle that touches it.
##
## Vertex data (stream_water.gdshaderinc):
##   VERTEX    (centre x, 0, centre z)
##   CUSTOM0   (global station index, across x, across z, 0)
##   UV2       (lateral -1..1, arc length m)
## The mirror of the vertex shader is vertex_at, for CPU readers.

const ACROSS_VERTS := 7
## Extra width (fraction of the half width) on carved stations so the water's
## edge dives under the bank instead of meeting it exactly.
const EDGE_TUCK := 0.12
const DRAPE_LIFT_M := 0.10
## Velocity at which COLOR.b saturates.
const SPEED_FULL_MS := 2.5
## Below this depth a station is dry (no surface drawn).
const DRY_DEPTH_M := 0.002
## A wet station is drawn at least this deep: a 25 L/s brook really is a few
## centimetres deep, but a 2 cm sheet over a carved bed reads as a damp ditch.
const MIN_RENDER_DEPTH_M := 0.06
## Width used where a station is dry but neighbours are wet (a thin film so the
## strip does not tear) — and the minimum visible stream width.
const MIN_WIDTH_M := 0.4


## The flow texture is one row-major atlas of ATLAS_W texels a row; every
## stream owns a run of station indices (WaterNetwork). Station g's flow texel
## is (g % ATLAS_W, g / ATLAS_W); its two drape texels are texels 2g and 2g+1.
const ATLAS_W := 1024
## Level written for a wet station that drapes onto the ground instead.
const DRAPE_MARK := -1.0e9
const FLOW_FLOATS := 4
const DRAPE_FLOATS := 8


## The static strip of one stream: {arrays, first, n, base, rect}. `base` is
## the stream's first station index in the atlas. Stations the mask closes get
## no vertices (and break the run); {} when nothing is drawn. The strip knows
## nothing of the flow: wet or dry, a station's triangles stay in the mesh.
static func static_strip(pts: PackedVector2Array, s: PackedFloat32Array,
		mask: PackedByteArray, base: int) -> Dictionary:
	var n := pts.size()
	if n < 2 or s.size() != n or mask.size() != n:
		return {}
	var verts := PackedVector3Array()
	var uv2s := PackedVector2Array()
	var cus := PackedFloat32Array()
	var idx := PackedInt32Array()
	var first := PackedInt32Array()
	first.resize(n)
	var vtx := 0
	var rect := Rect2()
	var any := false
	for i in n:
		first[i] = -1
		if mask[i] != 1:
			continue
		var tan := _tangent(pts, i)
		var across := Vector2(-tan.y, tan.x)
		first[i] = vtx
		for k in ACROSS_VERTS:
			verts.append(Vector3(pts[i].x, 0.0, pts[i].y))
			uv2s.append(Vector2(lateral_of(k), s[i]))
			cus.append(float(base + i))
			cus.append(across.x)
			cus.append(across.y)
			cus.append(0.0)
		if i > 0 and first[i - 1] >= 0:
			var a0 := first[i - 1]
			var b0 := vtx
			for k in ACROSS_VERTS - 1:
				idx.append(a0 + k)
				idx.append(b0 + k)
				idx.append(a0 + k + 1)
				idx.append(a0 + k + 1)
				idx.append(b0 + k)
				idx.append(b0 + k + 1)
		vtx += ACROSS_VERTS
		rect = Rect2(pts[i], Vector2.ZERO) if not any else rect.expand(pts[i])
		any = true
	if idx.is_empty():
		return {}
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_TEX_UV2] = uv2s
	arr[Mesh.ARRAY_CUSTOM0] = cus
	arr[Mesh.ARRAY_INDEX] = idx
	return {"arrays": arr, "first": first, "n": n, "base": base, "rect": rect}


static func lateral_of(k: int) -> float:
	return -1.0 + 2.0 * float(k) / float(ACROSS_VERTS - 1)


## The strip as a mesh (one surface). CUSTOM0 is four floats a vertex.
static func mesh_from_strip(strip: Dictionary) -> ArrayMesh:
	if strip.is_empty():
		return null
	var mesh := ArrayMesh.new()
	var flags := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, strip["arrays"], [], {}, flags)
	return mesh


## What the flow decides at every station, 4 floats each: (level, half width,
## speed 0..1, white water 0..1). Level is the water's height (world y) on a
## carved station, DRAPE_MARK on an uncarved one (the shader drapes it). A
## station that is closed by the mask, or dry, has half width 0 and the bed as
## its level, where it can do no harm. `states` = StreamHydraulics.state per
## station. `bank_ref` (optional): the ground just outside the channel top —
## the overbank test uses it in place of a live ground query.
static func station_flow(sec: Dictionary, bed: PackedFloat32Array, states: Array,
		carved: PackedByteArray, mask: PackedByteArray,
		bank_ref: PackedFloat32Array = PackedFloat32Array()) -> PackedFloat32Array:
	var n := states.size()
	var out := PackedFloat32Array()
	out.resize(n * FLOW_FLOATS)
	var bank_z := maxf(float(sec.get("bank_slope", 1.5)), 0.05)
	var bed_half := float(sec.get("bed_w", 2.0)) * 0.5
	var has_ref := bank_ref.size() == n
	for i in n:
		var o := i * FLOW_FLOATS
		var stt: Dictionary = states[i]
		var depth := float(stt.get("depth_m", 0.0))
		var bed_i := bed[i] if i < bed.size() else 0.0
		if i >= mask.size() or mask[i] != 1 or depth < DRY_DEPTH_M:
			out[o] = bed_i
			continue
		var top_w := maxf(float(stt.get("top_w_m", 0.0)), MIN_WIDTH_M)
		var is_carved := i < carved.size() and carved[i] == 1
		var half := top_w * 0.5
		var level := DRAPE_MARK
		if is_carved:
			level = bed_i + maxf(depth, MIN_RENDER_DEPTH_M)
			# Inside the channel the ground a metre past the water's edge is
			# always above the water, so only a level over the ground at the
			# channel's own top needs the bank sample.
			var bank_y := bank_ref[i] if has_ref else INF
			if not has_ref or level > bank_ref[i] - 0.05:
				if level > bank_y:
					level = bank_y - 0.02
					half = maxf(half, bed_half + (level - bed_i) * bank_z)
			if half > bed_half:
				half *= 1.0 + EDGE_TUCK
		out[o] = level
		out[o + 1] = half
		out[o + 2] = clampf(float(stt.get("velocity_ms", 0.0)) / SPEED_FULL_MS, 0.0, 1.0)
		out[o + 3] = clampf((float(stt.get("froude", 0.0)) - 1.0) / 1.2, 0.0, 1.0) \
			* clampf(depth / 0.25, 0.0, 1.0)
	return out


## How far the drawn surface can reach: {half, y0, y1} = the widest half width
## and the lowest / highest level of the wet stations. `drape_y` = Vector2(min,
## max) of the stream's drape heights (drape_range), used where it drapes.
static func flow_bounds(flow: PackedFloat32Array, drape_y: Vector2) -> Dictionary:
	var half := 0.0
	var y0 := INF
	var y1 := -INF
	var any := false
	var i := 0
	while i + 3 < flow.size():
		if flow[i + 1] > 0.0:
			any = true
			half = maxf(half, flow[i + 1])
			if flow[i] <= DRAPE_MARK * 0.5:
				y0 = minf(y0, drape_y.x + DRAPE_LIFT_M)
				y1 = maxf(y1, drape_y.y + DRAPE_LIFT_M)
			else:
				y0 = minf(y0, flow[i])
				y1 = maxf(y1, flow[i])
		i += FLOW_FLOATS
	return {"wet": any, "half": half, "y0": y0 if any else 0.0, "y1": y1 if any else 0.0}


## Where texel `t` of an atlas texture sits (the shader's atlas_px).
static func atlas_px(t: int) -> Vector2i:
	return Vector2i(t % ATLAS_W, t / ATLAS_W)


## A box that holds every vertex the shader can place, from the strip's centre
## rect and flow_bounds. Pad: the widest half width plus room.
static func bounds_aabb(rect: Rect2, bounds: Dictionary) -> AABB:
	var pad := float(bounds["half"]) + 2.0
	var y0 := float(bounds["y0"]) - 1.0
	var y1 := float(bounds["y1"]) + 1.0
	return AABB(Vector3(rect.position.x - pad, y0, rect.position.y - pad),
		Vector3(rect.size.x + 2.0 * pad, y1 - y0, rect.size.y + 2.0 * pad))


## The vertex shader's maths, for CPU readers: where lateral `lat` of a station
## sits. `flow` = that station's 4 floats, `drape` = its 8 drape floats.
## Returns the point (x, y, z); a dry station gives its centre.
static func vertex_at(centre: Vector2, across: Vector2, lat: float,
		flow: PackedFloat32Array, drape: PackedFloat32Array) -> Vector3:
	var half := flow[1]
	var p := centre + across * (lat * half)
	var y := flow[0]
	if half > 0.0 and flow[0] <= DRAPE_MARK * 0.5:
		var r := drape[DRAPE_FLOATS - 1]
		if r > 0.0:
			var o := clampf(lat * half, -r, r)
			var t := (o + r) / (2.0 * r) * float(DRAPE_STEPS - 1)
			var j := mini(int(t), DRAPE_STEPS - 2)
			y = lerpf(drape[j], drape[j + 1], t - float(j)) + DRAPE_LIFT_M
		else:
			y = 0.0
	return Vector3(p.x, y, p.y)


## The across direction of station i (what CUSTOM0.yz holds).
static func across_of(pts: PackedVector2Array, i: int) -> Vector2:
	var t := _tangent(pts, i)
	return Vector2(-t.y, t.x)


## Whether the shader draws a triangle of three stations' vertices: it drops
## the fragments whose interpolated wet value is under 1, so one dry corner
## spoils the triangle.
static func triangle_drawn(flow: PackedFloat32Array, ia: int, ib: int, ic: int) -> bool:
	return flow[ia * FLOW_FLOATS + 1] > 0.0 and flow[ib * FLOW_FLOATS + 1] > 0.0 \
		and flow[ic * FLOW_FLOATS + 1] > 0.0


## How many triangles of the strip the flow draws.
static func drawn_triangles(strip: Dictionary, flow: PackedFloat32Array) -> int:
	if strip.is_empty():
		return 0
	var first: PackedInt32Array = strip["first"]
	var n := first.size()
	var count := 0
	for i in range(1, n):
		if first[i] >= 0 and first[i - 1] >= 0 and flow[i * FLOW_FLOATS + 1] > 0.0 \
				and flow[(i - 1) * FLOW_FLOATS + 1] > 0.0:
			count += 2 * (ACROSS_VERTS - 1)
	return count


## The ground just outside each station's channel top (for station_flow).
static func bank_refs(f: Dictionary, prof: Dictionary, ground_fn: Callable) -> PackedFloat32Array:
	var pts: PackedVector2Array = prof.get("points", PackedVector2Array())
	var sec: Dictionary = f["section"]
	var top_half := float(sec.get("bed_w", 2.0)) * 0.5 \
		+ float(sec.get("bank_slope", 1.5)) * float(sec.get("depth", 0.8))
	var out := PackedFloat32Array()
	out.resize(pts.size())
	for i in pts.size():
		var across := _tangent(pts, i)
		across = Vector2(-across.y, across.x)
		var a := pts[i] + across * (top_half + 1.0)
		var b := pts[i] - across * (top_half + 1.0)
		out[i] = minf(float(ground_fn.call(a.x, a.y)), float(ground_fn.call(b.x, b.y)))
	return out


## The ground under every UNCARVED station at DRAPE_STEPS lateral offsets
## across ±(channel top + 1 m) — what the strip drapes onto. Carved stations
## are level water and need none (left 0). `z` is already the drape texture's
## texels: DRAPE_FLOATS floats a station, the DRAPE_STEPS heights then the
## reach r they span; {y0, y1} = the lowest and highest height sampled.
const DRAPE_STEPS := 7


static func drape_refs(f: Dictionary, prof: Dictionary, carved: PackedByteArray,
		ground_fn: Callable) -> Dictionary:
	var pts: PackedVector2Array = prof.get("points", PackedVector2Array())
	var sec: Dictionary = f["section"]
	var r := float(sec.get("bed_w", 2.0)) * 0.5 		+ float(sec.get("bank_slope", 1.5)) * float(sec.get("depth", 0.8)) + 1.0
	var m := DRAPE_STEPS
	var z := PackedFloat32Array()
	z.resize(pts.size() * DRAPE_FLOATS)
	var y0 := INF
	var y1 := -INF
	for i in pts.size():
		z[i * DRAPE_FLOATS + DRAPE_FLOATS - 1] = r
		if i < carved.size() and carved[i] == 1:
			continue
		var t := _tangent(pts, i)
		var across := Vector2(-t.y, t.x)
		for j in m:
			var p := pts[i] + across * (-r + 2.0 * r * float(j) / float(m - 1))
			var g := float(ground_fn.call(p.x, p.y))
			z[i * DRAPE_FLOATS + j] = g
			y0 = minf(y0, g)
			y1 = maxf(y1, g)
	return {"z": z, "m": m, "stride": DRAPE_FLOATS, "r": r,
		"y0": y0 if y0 <= y1 else 0.0, "y1": y1 if y0 <= y1 else 0.0}


## Downstream unit tangent at station i (central difference).
static func _tangent(pts: PackedVector2Array, i: int) -> Vector2:
	var n := pts.size()
	var a := pts[maxi(i - 1, 0)]
	var b := pts[mini(i + 1, n - 1)]
	var d := b - a
	if d.length_squared() < 1e-9:
		return Vector2(1, 0)
	return d.normalized()
