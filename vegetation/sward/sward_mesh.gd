class_name SwardMesh
extends RefCounted
## Geometry for lawns and meadows (SwardRuntime): blade tufts, a wildflower,
## the per-chunk coverage mask and the ground carpet. Pure and static: no
## nodes, no autoloads, so the selftest runs it headless.
##
## Blade tufts are modelled in UNIT-HEIGHT space (a sward 1 m tall) and the
## blade shader sets the real height, so growing and mowing rebuild nothing.
## See sward_blade.gdshader for the vertex contract.

const BLADE_SHADER_PATH := "res://vegetation/sward/sward_blade.gdshader"
const FLOWER_SHADER_PATH := "res://vegetation/sward/sward_flower.gdshader"
const CARPET_SHADER_PATH := "res://vegetation/sward/sward_carpet.gdshader"

## A chunk of ground and its mask. 0.5 m texels with a 2 m apron all round, so
## a linear read (and the blur of painted grass) at the chunk's edge agrees
## with the neighbour's.
const CHUNK_M := 48.0
const TEXEL_M := 0.5
const APRON_PX := 4
const MASK_PX := 104
const INNER_PX := 96
## Sub-rows per texel row of an outline fill (its edge is anti-aliased).
const FILL_SUB := 4
## The carpet's grid.
const CARPET_CELL_M := 1.5
const CARPET_N := 33

## Mask channels.
const CH_LAWN := 0
const CH_MEADOW := 1
const CH_HAY := 2
## A painted ground cover (gravel, paving ...); its kind is in the kind map.
const CH_COVER := 3
## fill_polygon: clears the grass (a building, a road, a pond).
const CH_HOLE := -1

const FLOWER_H := 0.6
const FLOWER_HEAD_R := 0.032

## Tuft profiles. `r` = the patch a tuft covers, `segs` = quads up a blade,
## `h` = blade heights against the sward's, `bend` = how far tips arch over
## (share of the height), `seeds` = straight stems that carry a seed head.
const PROFILES := {
	"lawn": {"blades": 12, "segs": 2, "r": 0.15, "h": [0.62, 1.15], "bend": [0.05, 0.4], "seeds": 0, "seed": 11},
	"lawn_far": {"blades": 8, "segs": 1, "r": 0.24, "h": [0.7, 1.15], "bend": [0.05, 0.35], "seeds": 0, "seed": 13},
	"meadow": {"blades": 10, "segs": 3, "r": 0.3, "h": [0.42, 1.0], "bend": [0.12, 0.75], "seeds": 3, "seed": 23},
	"meadow_far": {"blades": 6, "segs": 2, "r": 0.5, "h": [0.6, 1.0], "bend": [0.15, 0.6], "seeds": 2, "seed": 37},
}

static var _mesh_cache: Dictionary = {}


static func _rng(seed_i: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = seed_i
	return r


## One tuft: a handful of curved, tapering blades. Triangles per tuft =
## blades x (2 x segs - 1).
static func tuft_mesh(profile: String) -> ArrayMesh:
	if _mesh_cache.has(profile):
		return _mesh_cache[profile]
	var p: Dictionary = PROFILES.get(profile, PROFILES["lawn"])
	var rng := _rng(int(p["seed"]))
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var n_blades := int(p["blades"])
	var n_seeds := int(p["seeds"])
	var segs := int(p["segs"])
	var hr: Array = p["h"]
	var br: Array = p["bend"]
	for b in n_blades + n_seeds:
		var is_seed := b >= n_blades
		var ang := rng.randf() * TAU
		var rad := sqrt(rng.randf()) * float(p["r"])
		var root := Vector2(cos(ang), sin(ang)) * rad
		var hgt := lerpf(float(hr[0]), float(hr[1]), rng.randf())
		var bend := lerpf(float(br[0]), float(br[1]), rng.randf() * rng.randf())
		if is_seed:
			hgt = lerpf(1.0, 1.18, rng.randf())
			bend = lerpf(0.03, 0.16, rng.randf())
		# Blades lean outward from the tuft's middle, more or less.
		var lean_a := ang + rng.randf_range(-1.1, 1.1)
		var lean := Vector2(cos(lean_a), sin(lean_a))
		var across_a := lean_a + PI * 0.5 + rng.randf_range(-0.6, 0.6)
		var across := Vector2(cos(across_a), sin(across_a))
		var rnd := rng.randf()
		var col := Color(rnd, 1.0 if is_seed else 0.0, across.x * 0.5 + 0.5, across.y * 0.5 + 0.5)
		var base_i := verts.size()
		var s_n := segs + (1 if is_seed else 0)
		for s in s_n + 1:
			var t := float(s) / float(s_n)
			var y := hgt * t * (1.0 - 0.28 * bend * t)
			var out := lean * (bend * hgt * 0.6 * t * t)
			var pos := Vector3(root.x + out.x, y, root.y + out.y)
			# Up-biased normals: a sward is lit like the ground it covers.
			var tangent := Vector3(lean.x * bend * 1.2 * t, 1.0, lean.y * bend * 1.2 * t).normalized()
			var face := Vector3(across.x, 0.0, across.y).cross(tangent).normalized()
			var nrm := (Vector3.UP * 0.75 + face * 0.35).normalized()
			var taper := lerpf(1.0, 0.3, pow(t, 1.4))
			if is_seed:
				taper = 0.45
			if s == s_n:
				verts.append(pos)
				norms.append(nrm)
				uvs.append(Vector2(0.0, 1.0))
				uv2s.append(root)
				cols.append(col)
			else:
				for side in [-1.0, 1.0]:
					verts.append(pos)
					norms.append(nrm)
					uvs.append(Vector2(side * taper, t))
					uv2s.append(root)
					cols.append(col)
		for s in s_n - 1:
			var a := base_i + s * 2
			idx.append_array(PackedInt32Array([a, a + 2, a + 1, a + 1, a + 2, a + 3]))
		var last := base_i + (s_n - 1) * 2
		idx.append_array(PackedInt32Array([last, last + 2, last + 1]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	# The blades' width and the wind move vertices outside the centre lines.
	mesh.custom_aabb = AABB(Vector3(-1.2, -0.6, -1.2), Vector3(2.4, 2.4, 2.4))
	_mesh_cache[profile] = mesh
	return mesh


static func tuft_triangles(profile: String) -> int:
	var p: Dictionary = PROFILES.get(profile, PROFILES["lawn"])
	var segs := int(p["segs"])
	return int(p["blades"]) * (2 * segs - 1) + int(p["seeds"]) * (2 * segs + 1)


## A wildflower: a thin stem and two crossed head cards (so it shows from the
## side and from above). The shader draws the petals.
static func flower_mesh() -> ArrayMesh:
	if _mesh_cache.has("flower"):
		return _mesh_cache["flower"]
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var stem_w := 0.004
	var stem_c := Color(0.0, 0.0, 0.0, 1.0)
	for q in [[Vector3(-stem_w, 0, 0), Vector3(stem_w, 0, 0)], [Vector3(0, 0, -stem_w), Vector3(0, 0, stem_w)]]:
		var b := verts.size()
		verts.append_array(PackedVector3Array([q[0], q[1], q[0] + Vector3(0, FLOWER_H, 0), q[1] + Vector3(0, FLOWER_H, 0)]))
		for i in 4:
			norms.append(Vector3.UP)
			uvs.append(Vector2.ZERO)
			cols.append(stem_c)
		idx.append_array(PackedInt32Array([b, b + 2, b + 1, b + 1, b + 2, b + 3]))
	var head_c := Color(1.0, 0.0, 0.0, 1.0)
	var r := FLOWER_HEAD_R
	var top := Vector3(0, FLOWER_H, 0)
	# One card tilted toward the sky, one upright across it.
	var cards := [
		[Vector3(1, 0.35, 0).normalized(), Vector3(0, 0, 1)],
		[Vector3(0, 1, 0), Vector3(0, 0, 1).rotated(Vector3.UP, PI * 0.5)],
	]
	for c in cards:
		var ax: Vector3 = c[0]
		var ay: Vector3 = c[1]
		var b := verts.size()
		for corner in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
			verts.append(top + ax * corner.x * r + ay * corner.y * r)
			norms.append(Vector3.UP)
			uvs.append(corner)
			cols.append(head_c)
		idx.append_array(PackedInt32Array([b, b + 2, b + 1, b + 1, b + 2, b + 3]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(Vector3(-0.6, -0.6, -0.6), Vector3(1.2, 2.6, 1.2))
	_mesh_cache["flower"] = mesh
	return mesh


# ---------------------------------------------------------------- the mask

static func chunk_key(x: float, z: float) -> Vector2i:
	return Vector2i(floori(x / CHUNK_M), floori(z / CHUNK_M))


static func chunk_origin(key: Vector2i) -> Vector2:
	return Vector2(key.x * CHUNK_M, key.y * CHUNK_M)


## World (x, z) to mask pixel coordinates (pixel centres at +0.5).
static func to_px(origin: Vector2, pt: Vector2) -> Vector2:
	return (pt - origin) / TEXEL_M + Vector2(APRON_PX, APRON_PX)


static func new_mask() -> PackedByteArray:
	var m := PackedByteArray()
	m.resize(MASK_PX * MASK_PX * 4)
	return m


## Adds a soft disc (a painted or scattered grass record) to one channel.
static func stamp_disc(mask: PackedByteArray, c_px: Vector2, r_px: float, channel: int) -> void:
	var r_out := r_px * 1.3
	var r_in := r_px * 0.6
	var x0 := maxi(int(floor(c_px.x - r_out)), 0)
	var x1 := mini(int(ceil(c_px.x + r_out)), MASK_PX - 1)
	var y0 := maxi(int(floor(c_px.y - r_out)), 0)
	var y1 := mini(int(ceil(c_px.y + r_out)), MASK_PX - 1)
	for y in range(y0, y1 + 1):
		var dy := float(y) + 0.5 - c_px.y
		for x in range(x0, x1 + 1):
			var dx := float(x) + 0.5 - c_px.x
			var d := sqrt(dx * dx + dy * dy)
			if d >= r_out:
				continue
			var v := 1.0 - smoothstep(r_in, r_out, d)
			var at := (y * MASK_PX + x) * 4 + channel
			mask[at] = mini(int(mask[at]) + int(v * 255.0), 255)


## Even-odd coverage of a polygon given in mask pixels: one 0..1 number per
## texel of the rows it touches, anti-aliased (FILL_SUB sub-rows, exact along
## x). Returns {y0, y1, cov: PackedFloat32Array of (y1 - y0 + 1) x MASK_PX}, or
## {} when it misses the mask.
static func polygon_coverage(poly_px: PackedVector2Array) -> Dictionary:
	var n := poly_px.size()
	if n < 3:
		return {}
	var min_y := INF
	var max_y := -INF
	var min_x := INF
	var max_x := -INF
	for p in poly_px:
		min_y = minf(min_y, p.y)
		max_y = maxf(max_y, p.y)
		min_x = minf(min_x, p.x)
		max_x = maxf(max_x, p.x)
	if max_y <= 0.0 or min_y >= float(MASK_PX) or max_x <= 0.0 or min_x >= float(MASK_PX):
		return {}
	var y0 := maxi(int(floor(min_y)), 0)
	var y1 := mini(int(floor(max_y)), MASK_PX - 1)
	# Only the edges that cross the mask's rows are walked per sub-row.
	var ex := PackedFloat32Array()
	var j := n - 1
	for i in n:
		var a := poly_px[i]
		var b := poly_px[j]
		j = i
		if a.y == b.y or maxf(a.y, b.y) <= float(y0) or minf(a.y, b.y) >= float(y1 + 1):
			continue
		ex.append_array(PackedFloat32Array([a.x, a.y, b.x, b.y]))
	var cov := PackedFloat32Array()
	cov.resize((y1 - y0 + 1) * MASK_PX)
	if ex.is_empty():
		return {}
	var en := ex.size() / 4
	var xs := PackedFloat32Array()
	var w := 1.0 / float(FILL_SUB)
	var top := float(MASK_PX)
	for y in range(y0, y1 + 1):
		var row := (y - y0) * MASK_PX
		for sub in FILL_SUB:
			var sy := float(y) + (float(sub) + 0.5) * w
			xs.clear()
			for e in en:
				var ay := ex[e * 4 + 1]
				var by := ex[e * 4 + 3]
				if (ay > sy) != (by > sy):
					var ax := ex[e * 4]
					xs.append(ax + (sy - ay) / (by - ay) * (ex[e * 4 + 2] - ax))
			if xs.size() < 2:
				continue
			xs.sort()
			var k := 0
			while k + 1 < xs.size():
				var xa := clampf(xs[k], 0.0, top)
				var xb := clampf(xs[k + 1], 0.0, top)
				k += 2
				if xb <= xa:
					continue
				var ia := int(xa)
				var ib := mini(int(xb), MASK_PX - 1)
				if ia == ib:
					cov[row + ia] += (xb - xa) * w
					continue
				cov[row + ia] += (float(ia + 1) - xa) * w
				for x in range(ia + 1, ib):
					cov[row + x] += w
				cov[row + ib] += (xb - float(ib)) * w
	return {"y0": y0, "y1": y1, "cov": cov}


## Lays a polygon (mask pixels) into the mask, its edge anti-aliased.
##   channel 0..2  that grass; the other grasses give way
##   CH_HOLE       no grass (a building, a road, a pond)
##   CH_COVER      a ground cover of `kind` (1..255) into `kinds`; kind 0
##                 takes covers away (the eraser)
static func fill_polygon(mask: PackedByteArray, poly_px: PackedVector2Array, channel: int,
		kinds: PackedByteArray = PackedByteArray(), kind: int = 0) -> void:
	var pc := polygon_coverage(poly_px)
	if pc.is_empty():
		return
	var cov: PackedFloat32Array = pc["cov"]
	var y0 := int(pc["y0"])
	var with_kinds := kinds.size() == MASK_PX * MASK_PX
	for i in cov.size():
		var c := cov[i]
		if c <= 0.002:
			continue
		c = minf(c, 1.0)
		var px := y0 * MASK_PX + i
		var at := px * 4
		if channel == CH_COVER:
			var old := int(mask[at + 3])
			if kind <= 0:
				var left := int(float(old) * (1.0 - c))
				mask[at + 3] = left
				if left == 0 and with_kinds:
					kinds[px] = 0
			else:
				mask[at + 3] = old + int(float(255 - old) * c)
				if with_kinds and (c >= 0.5 or float(old) < c * 255.0 or kinds[px] == 0):
					kinds[px] = kind
			continue
		var keep := 1.0 - c
		for ch in 3:
			if ch == channel:
				var v := int(mask[at + ch])
				mask[at + ch] = v + int(ceil(float(255 - v) * c))
			else:
				mask[at + ch] = int(float(mask[at + ch]) * keep)


## A mapped field's outline laid in with a soft, uneven edge: the cover falls
## from full to none over `width_m` round the outline, and the outline itself
## wanders a little (a field ends where the mower turned, not on a survey
## line). Worked out on a 1 m grid that every chunk shares, so it meets at
## chunk borders.
static func fill_field(mask: PackedByteArray, poly: PackedVector2Array, origin: Vector2, channel: int, width_m: float) -> void:
	const CELL := 2
	var n := MASK_PX / CELL + 1
	var corner := origin - Vector2(APRON_PX, APRON_PX) * TEXEL_M
	var cell_m := float(CELL) * TEXEL_M
	var span := float(n - 1) * cell_m
	var wander := width_m * 0.45
	var reach := width_m * 0.5 + wander * 1.6 + cell_m
	var near_box := Rect2(corner, Vector2(span, span)).grow(reach)
	# Only the sides that pass near this chunk can soften it.
	var sides := PackedVector2Array()
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		if near_box.intersects(Rect2(a, Vector2.ZERO).expand(b).grow(0.01)):
			sides.append(a)
			sides.append(b)
	var grid := PackedFloat32Array()
	grid.resize(n * n)
	for j in n:
		for i in n:
			var p := corner + Vector2(i, j) * cell_m
			var d2 := reach * reach
			for s in range(0, sides.size(), 2):
				d2 = minf(d2, p.distance_squared_to(Geometry2D.get_closest_point_to_segment(p, sides[s], sides[s + 1])))
			var sd := sqrt(d2)
			if not Geometry2D.is_point_in_polygon(p, poly):
				sd = -sd
			if absf(sd) < reach - 0.001:
				sd += (_wander(p / 7.0, 71) * 0.65 + _wander(p / 2.6, 72) * 0.35) * 3.2 * wander
			grid[j * n + i] = clampf(0.5 + sd / width_m, 0.0, 1.0)
	for y in MASK_PX:
		var gy := (float(y) + 0.5) / float(CELL)
		var j0 := int(gy)
		var fy := gy - float(j0)
		for x in MASK_PX:
			var gx := (float(x) + 0.5) / float(CELL)
			var i0 := int(gx)
			var fx := gx - float(i0)
			var g0 := j0 * n + i0
			var c := lerpf(lerpf(grid[g0], grid[g0 + 1], fx), lerpf(grid[g0 + n], grid[g0 + n + 1], fx), fy)
			if c <= 0.002:
				continue
			var at := (y * MASK_PX + x) * 4
			for ch in 3:
				if ch == channel:
					var v := int(mask[at + ch])
					mask[at + ch] = v + int(ceil(float(255 - v) * c))
				else:
					mask[at + ch] = int(float(mask[at + ch]) * (1.0 - c))


## Smooth value noise, -0.5 .. 0.5.
static func _wander(p: Vector2, salt: int) -> float:
	var x0 := int(floor(p.x))
	var y0 := int(floor(p.y))
	var fx := smoothstep(0.0, 1.0, p.x - float(x0))
	var fy := smoothstep(0.0, 1.0, p.y - float(y0))
	return lerpf(lerpf(hash01(x0, y0, salt), hash01(x0 + 1, y0, salt), fx),
		lerpf(hash01(x0, y0 + 1, salt), hash01(x0 + 1, y0 + 1, salt), fx), fy) - 0.5


## Rounds off the scalloped edge that a scatter of grass records leaves (call
## before the outlines are laid in: those are exact already). A blur of about
## a metre, then the edge is made firm again.
static func soften_records(mask: PackedByteArray) -> void:
	var img := Image.create_from_data(MASK_PX, MASK_PX, false, Image.FORMAT_RGBA8, mask)
	img.resize(MASK_PX / 2, MASK_PX / 2, Image.INTERPOLATE_BILINEAR)
	img.resize(MASK_PX, MASK_PX, Image.INTERPOLATE_CUBIC)
	var soft := img.get_data()
	for i in MASK_PX * MASK_PX:
		var at := i * 4
		for ch in 3:
			var v := soft[at + ch]
			if v == 0 and mask[at + ch] == 0:
				continue
			# 0.5 stays 0.5 (the outline does not move), the ramp is twice as
			# steep. The middle of every record stays, so one tuft standing
			# alone is still there.
			var core := (int(mask[at + ch]) - 204) * 5
			mask[at + ch] = clampi(maxi((int(v) - 128) * 2 + 128, core), 0, 255)


## Grass gives way to a ground cover: RGB x (1 - A).
static func covers_over_grass(mask: PackedByteArray) -> void:
	for i in MASK_PX * MASK_PX:
		var at := i * 4
		var a := int(mask[at + 3])
		if a == 0:
			continue
		for ch in 3:
			mask[at + ch] = int(mask[at + ch]) * (255 - a) / 255


static func new_kinds() -> PackedByteArray:
	var k := PackedByteArray()
	k.resize(MASK_PX * MASK_PX)
	return k


static func kinds_image(kinds: PackedByteArray) -> Image:
	return Image.create_from_data(MASK_PX, MASK_PX, false, Image.FORMAT_R8, kinds)


## The cover kind at a world point (0 = none).
static func kind_at(mask: PackedByteArray, kinds: PackedByteArray, origin: Vector2, pt: Vector2) -> int:
	var p := to_px(origin, pt)
	var x := clampi(int(floor(p.x)), 0, MASK_PX - 1)
	var y := clampi(int(floor(p.y)), 0, MASK_PX - 1)
	if mask[(y * MASK_PX + x) * 4 + 3] < 128:
		return 0
	return int(kinds[y * MASK_PX + x])


## Where two kinds were stamped on one spot the stronger keeps it.
static func settle(mask: PackedByteArray) -> void:
	var px := MASK_PX * MASK_PX
	for i in px:
		var at := i * 4
		var l := mask[at]
		var m := mask[at + 1]
		var h := mask[at + 2]
		if int(l > 0) + int(m > 0) + int(h > 0) < 2:
			continue
		var top := maxi(l, maxi(m, h))
		mask[at] = l if l == top else 0
		mask[at + 1] = m if (m == top and l != top) else 0
		mask[at + 2] = h if (h == top and l != top and m != top) else 0


## Which channels have anything in the mask: bit 0 lawn, 1 meadow, 2 hay,
## 3 a ground cover.
static func mask_bits(mask: PackedByteArray) -> int:
	var bits := 0
	var px := MASK_PX * MASK_PX
	for i in px:
		var at := i * 4
		if mask[at] > 0:
			bits |= 1
		if mask[at + 1] > 0:
			bits |= 2
		if mask[at + 2] > 0:
			bits |= 4
		if mask[at + 3] > 0:
			bits |= 8
		if bits == 15:
			break
	return bits


static func mask_image(mask: PackedByteArray) -> Image:
	return Image.create_from_data(MASK_PX, MASK_PX, false, Image.FORMAT_RGBA8, mask)


## Coverage 0..1 of one channel at a world point (nearest texel).
static func cover_at(mask: PackedByteArray, origin: Vector2, pt: Vector2, channel: int) -> float:
	var p := to_px(origin, pt)
	var x := clampi(int(floor(p.x)), 0, MASK_PX - 1)
	var y := clampi(int(floor(p.y)), 0, MASK_PX - 1)
	return float(mask[(y * MASK_PX + x) * 4 + channel]) / 255.0


## Does the square [x0, x0 + size) x [z0, z0 + size) hold any of the channel?
static func square_has(mask: PackedByteArray, origin: Vector2, x0: float, z0: float, size: float, channel: int) -> bool:
	var a := to_px(origin, Vector2(x0, z0))
	var b := to_px(origin, Vector2(x0 + size, z0 + size))
	var xa := clampi(int(floor(a.x)), 0, MASK_PX - 1)
	var xb := clampi(int(ceil(b.x)), 0, MASK_PX - 1)
	var ya := clampi(int(floor(a.y)), 0, MASK_PX - 1)
	var yb := clampi(int(ceil(b.y)), 0, MASK_PX - 1)
	for y in range(ya, yb + 1):
		for x in range(xa, xb + 1):
			if mask[(y * MASK_PX + x) * 4 + channel] > (100 if channel == CH_LAWN else 30):
				return true
	return false


# -------------------------------------------------------------- the carpet

## The ground sheet of one chunk. `heights` = CARPET_N x CARPET_N world heights
## (row by row along z), `base_y` is taken off them (the node stands there).
## Quads with no grass anywhere near are left out (`with_lawn` false: no TALL
## grass; the terrain draws a lawn itself). Null when the chunk is bare.
static func carpet_mesh(heights: PackedFloat32Array, base_y: float, mask: PackedByteArray, with_lawn: bool = true) -> ArrayMesh:
	var n := CARPET_N
	if heights.size() != n * n:
		return null
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	verts.resize(n * n)
	norms.resize(n * n)
	uvs.resize(n * n)
	var uv_span := float(MASK_PX) * TEXEL_M
	var apron_m := float(APRON_PX) * TEXEL_M
	for j in n:
		for i in n:
			var at := j * n + i
			var x := float(i) * CARPET_CELL_M
			var z := float(j) * CARPET_CELL_M
			verts[at] = Vector3(x, heights[at] - base_y, z)
			uvs[at] = Vector2((x + apron_m) / uv_span, (z + apron_m) / uv_span)
			var hl := heights[j * n + maxi(i - 1, 0)]
			var hr := heights[j * n + mini(i + 1, n - 1)]
			var hd := heights[maxi(j - 1, 0) * n + i]
			var hu := heights[mini(j + 1, n - 1) * n + i]
			norms[at] = Vector3(hl - hr, 2.0 * CARPET_CELL_M, hd - hu).normalized()
	var idx := PackedInt32Array()
	var cell_px := int(CARPET_CELL_M / TEXEL_M)
	for j in n - 1:
		for i in n - 1:
			# Any grass in this quad or a texel round it?
			var px0 := maxi(APRON_PX + i * cell_px - 2, 0)
			var px1 := mini(APRON_PX + (i + 1) * cell_px + 1, MASK_PX - 1)
			var py0 := maxi(APRON_PX + j * cell_px - 2, 0)
			var py1 := mini(APRON_PX + (j + 1) * cell_px + 1, MASK_PX - 1)
			var any := false
			for py in range(py0, py1 + 1):
				for px in range(px0, px1 + 1):
					var m := (py * MASK_PX + px) * 4
					if (with_lawn and mask[m] > 0) or mask[m + 1] > 0 or mask[m + 2] > 0:
						any = true
						break
				if any:
					break
			if not any:
				continue
			var a := j * n + i
			var b := a + 1
			var c := a + n
			var d := c + 1
			# Split along the flatter diagonal; clockwise seen from above.
			if absf(heights[a] - heights[d]) <= absf(heights[b] - heights[c]):
				idx.append_array(PackedInt32Array([a, b, d, a, d, c]))
			else:
				idx.append_array(PackedInt32Array([a, b, c, b, d, c]))
	if idx.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var aabb := mesh.get_aabb()
	aabb.size.y += 2.5
	mesh.custom_aabb = aabb
	return mesh


# -------------------------------------------------------------- materials

static func shader_material(path: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(path) as Shader
	return m


## A deterministic 0..1 number from two integers and a salt.
static func hash01(a: int, b: int, salt: int) -> float:
	var h := (a * 73856093) ^ (b * 19349663) ^ (salt * 83492791)
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(h & 0xFFFFFF) / float(0x1000000)
