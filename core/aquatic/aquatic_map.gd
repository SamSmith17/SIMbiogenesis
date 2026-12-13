class_name AquaticMap
extends RefCounted

## The world-space map every water shader reads for algae and floating plants
## (global `water_life_tex` over `water_life_rect`; water_life.gdshaderinc).
## One RGBA8 texel per `texel_m` metres over the bodies that have a record of
## their own; everywhere else the shader uses the site-wide defaults. A texel
## is AquaticLife.texel(rec) (A = 1 painted).
##
## Each body's outline is grown by one texel before it is filled, so a pond a
## few texels across is still covered to its edge under linear filtering.
## Later bodies overwrite earlier ones where they overlap.
##
## Pure: Image + PackedByteArray only (loads under --script).

const MAX_PX := 1024
const MIN_TEXEL_M := 0.5
const MARGIN_M := 4.0


## bodies: [{poly: PackedVector2Array (world x, z), color: Color}].
## Returns {} when there is nothing to paint, else
## {image: Image, rect: Vector4(x0, z0, 1 / width_m, 1 / depth_m), texel_m,
##  size: Vector2i, filled: texels written}.
static func build(bodies: Array, max_px: int = MAX_PX, min_texel_m: float = MIN_TEXEL_M) -> Dictionary:
	var box := Rect2()
	var have := false
	for b_v in bodies:
		var poly: PackedVector2Array = (b_v as Dictionary).get("poly", PackedVector2Array())
		if poly.size() < 3:
			continue
		var r := _bounds(poly)
		box = r if not have else box.merge(r)
		have = true
	if not have:
		return {}
	box = box.grow(MARGIN_M)
	var span := maxf(box.size.x, box.size.y)
	var texel := maxf(min_texel_m, span / float(maxi(max_px, 8)))
	var w := clampi(int(ceil(box.size.x / texel)), 2, maxi(max_px, 8))
	var h := clampi(int(ceil(box.size.y / texel)), 2, maxi(max_px, 8))
	var bytes := PackedByteArray()
	bytes.resize(w * h * 4)
	bytes.fill(0)
	var filled := 0
	for b_v in bodies:
		var bd: Dictionary = b_v
		var poly: PackedVector2Array = bd.get("poly", PackedVector2Array())
		if poly.size() < 3:
			continue
		var col: Color = bd.get("color", Color(0, 0, 0, 1))
		var px := PackedByteArray([_byte(col.r), _byte(col.g), _byte(col.b), _byte(col.a)])
		# Growing a simple outline gives one ring; take the largest if more.
		var rings := Geometry2D.offset_polygon(poly, texel)
		var ring := poly
		var best := -1.0
		for ring_v in rings:
			var rr: PackedVector2Array = ring_v
			var a := absf(_area(rr))
			if rr.size() >= 3 and a > best:
				best = a
				ring = rr
		filled += _fill(bytes, w, h, box.position, texel, ring, px)
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, bytes)
	return {"image": img, "size": Vector2i(w, h), "texel_m": texel, "filled": filled,
		"rect": Vector4(box.position.x, box.position.y, 1.0 / (float(w) * texel), 1.0 / (float(h) * texel))}


## The texel at a world point of a built map (selftests): Color, or
## Color(0,0,0,0) outside.
static func sample(m: Dictionary, x: float, z: float) -> Color:
	if m.is_empty():
		return Color(0, 0, 0, 0)
	var rect: Vector4 = m["rect"]
	var sz: Vector2i = m["size"]
	var u := (x - rect.x) * rect.z
	var v := (z - rect.y) * rect.w
	if u < 0.0 or v < 0.0 or u >= 1.0 or v >= 1.0:
		return Color(0, 0, 0, 0)
	return (m["image"] as Image).get_pixel(int(u * sz.x), int(v * sz.y))


static func _area(p: PackedVector2Array) -> float:
	var a := 0.0
	for i in p.size():
		var q := p[(i + 1) % p.size()]
		a += p[i].x * q.y - q.x * p[i].y
	return 0.5 * a


static func _byte(f: float) -> int:
	return clampi(int(round(clampf(f, 0.0, 1.0) * 255.0)), 0, 255)


static func _bounds(poly: PackedVector2Array) -> Rect2:
	var lo := poly[0]
	var hi := poly[0]
	for p in poly:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	return Rect2(lo, hi - lo)


## Scanline fill of one ring (texel centres inside it). Returns texels written.
static func _fill(bytes: PackedByteArray, w: int, h: int, origin: Vector2, texel: float,
		ring: PackedVector2Array, px: PackedByteArray) -> int:
	var r := _bounds(ring)
	var j0 := clampi(int(floor((r.position.y - origin.y) / texel)), 0, h - 1)
	var j1 := clampi(int(ceil((r.end.y - origin.y) / texel)), 0, h - 1)
	var n := ring.size()
	var count := 0
	var xs := PackedFloat32Array()
	for j in range(j0, j1 + 1):
		var z := origin.y + (float(j) + 0.5) * texel
		xs.clear()
		for i in n:
			var a := ring[i]
			var b := ring[(i + 1) % n]
			if (a.y <= z) != (b.y <= z):
				xs.append(a.x + (z - a.y) * (b.x - a.x) / (b.y - a.y))
		if xs.size() < 2:
			continue
		xs.sort()
		var k := 0
		while k + 1 < xs.size():
			var i0 := clampi(int(ceil((xs[k] - origin.x) / texel - 0.5)), 0, w)
			var i1 := clampi(int(floor((xs[k + 1] - origin.x) / texel - 0.5)), -1, w - 1)
			for i in range(i0, i1 + 1):
				var o := (j * w + i) * 4
				bytes[o] = px[0]
				bytes[o + 1] = px[1]
				bytes[o + 2] = px[2]
				bytes[o + 3] = px[3]
				count += 1
			k += 2
	return count
