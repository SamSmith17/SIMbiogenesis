class_name SnowRaster
extends RefCounted

## The snow's cover map made with plain sums (F-051 Phase 4a): a square of world heights, one a texel, NONE
## where nothing stands. Outlines and boxes are filled at the height of their top, the highest one wins.
## Pure: no scene, so it runs on a worker. It also holds the CPU twins of the two rules the graphics card
## runs: the despeckle (snow_cover_gpu.gd) and the reader (snow_cover.gdshaderinc).
##
## Row 0 is the north edge (the smallest z), column 0 the west (the smallest x).

const NONE := -10000.0
## A texel is kept only when at least this many of its 3 x 3, ITSELF COUNTED, are covered: a post, a wire or
## a single wall is gone, while the corner of a roof (4 of 9) stays.
const KEEP_OF_9 := 4
## Mirrors of core/snow/snow_cover.gdshaderinc.
const LIFT_M := 0.30
const FADE := 0.10

var px := 0
var size_m := 1.0
## The window's smallest x and z, world metres.
var origin := Vector2.ZERO
var top := PackedFloat32Array()


func _init(origin_: Vector2, size_m_: float, px_: int) -> void:
	origin = origin_
	size_m = size_m_
	px = px_
	top.resize(px * px)
	top.fill(NONE)


func cell() -> float:
	return size_m / float(px)


## Every texel whose middle is inside `poly` (world x, z) is at least `y` high.
func fill_poly(poly: PackedVector2Array, y: float) -> void:
	var n := poly.size()
	if n < 3 or not is_finite(y):
		return
	var inv := float(px) / size_m
	var lo := INF
	var hi := -INF
	for p in poly:
		lo = minf(lo, p.y)
		hi = maxf(hi, p.y)
	var r0 := maxi(ceili((lo - origin.y) * inv - 0.5), 0)
	var r1 := mini(floori((hi - origin.y) * inv - 0.5), px - 1)
	for r in range(r0, r1 + 1):
		var z := origin.y + (float(r) + 0.5) / inv
		var cuts := PackedFloat32Array()
		var a := poly[n - 1]
		for b in poly:
			if (a.y <= z) != (b.y <= z):
				cuts.append(a.x + (z - a.y) / (b.y - a.y) * (b.x - a.x))
			a = b
		cuts.sort()
		for k in range(0, cuts.size() - 1, 2):
			var c0 := maxi(ceili((cuts[k] - origin.x) * inv - 0.5), 0)
			var c1 := mini(floori((cuts[k + 1] - origin.x) * inv - 0.5), px - 1)
			for i in range(r * px + c0, r * px + c1 + 1):
				if top[i] < y:
					top[i] = y


## The outline a box throws on the ground, turned and tilted as it stands: [outline, top height].
static func box_outline(xf: Transform3D, box: AABB) -> Array:
	var pts := PackedVector2Array()
	var y := -INF
	for k in 8:
		var p := xf * box.get_endpoint(k)
		pts.append(Vector2(p.x, p.z))
		y = maxf(y, p.y)
	return [Geometry2D.convex_hull(pts), y]


static func despeckle(v: PackedFloat32Array, n: int) -> PackedFloat32Array:
	var out := v.duplicate()
	for r in n:
		for c in n:
			if v[r * n + c] <= NONE:
				continue
			var k := 0
			for dr in range(-1, 2):
				for dc in range(-1, 2):
					var rr := r + dr
					var cc := c + dc
					if rr >= 0 and cc >= 0 and rr < n and cc < n and v[rr * n + cc] > NONE:
						k += 1
			if k < KEEP_OF_9:
				out[r * n + c] = NONE
	return out


## The twin of snm_open: how open the sky is over `at` (world), by a map of n x n heights whose rect is
## (smallest x, smallest z, 1 / size, on).
static func open_share(v: PackedFloat32Array, n: int, rect: Vector4, at: Vector3) -> float:
	if rect.w < 0.5:
		return 1.0
	var ux := (at.x - rect.x) * rect.z
	var uz := (at.z - rect.y) * rect.z
	var rim := minf(minf(ux, 1.0 - ux), minf(uz, 1.0 - uz))
	if rim <= 0.0:
		return 1.0
	var tx := ux * float(n) - 0.5
	var tz := uz * float(n) - 0.5
	var c := floori(tx)
	var r := floori(tz)
	var share := 0.0
	for k in 4:
		var cc := clampi(c + (k & 1), 0, n - 1)
		var rr := clampi(r + (k >> 1), 0, n - 1)
		var wx := tx - float(c) if (k & 1) == 1 else 1.0 - (tx - float(c))
		var wz := tz - float(r) if (k >> 1) == 1 else 1.0 - (tz - float(r))
		if at.y + LIFT_M >= v[rr * n + cc]:
			share += wx * wz
	return lerpf(1.0, share, smoothstep(0.0, FADE, rim))


## The texel over world (x, z): (column, row); outside the window either is out of 0 .. px - 1.
static func texel_of(x: float, z: float, origin_: Vector2, size_m_: float, n: int) -> Vector2i:
	return Vector2i(floori((x - origin_.x) / size_m_ * float(n)), floori((z - origin_.y) / size_m_ * float(n)))


## The middle of a texel in the world (x, z).
static func middle_of(t: Vector2i, origin_: Vector2, size_m_: float, n: int) -> Vector2:
	return origin_ + (Vector2(t) + Vector2(0.5, 0.5)) * (size_m_ / float(n))
