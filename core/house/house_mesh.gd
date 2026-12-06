class_name HouseMesh
extends RefCounted

## Triangles gathered per named surface for the house's interior (F-043
## Phase 3). Pure: arrays in, an ArrayMesh out. Every triangle goes through
## `tri`, which puts its corners in Godot's front-face order (clockwise seen
## from the side the normal points to) whatever order it is given, and every
## normal is written by hand, never generate_normals() (its smooth groups
## round flat panels). Frame: house-local metres, y up.

var _s: Dictionary = {}     ## name -> {v: Array of Vector3, n: Array, c: Array of Color} (Arrays:
## a Packed array fetched from a Dictionary is a copy, appending to it would add nothing)
var order: Array[String] = []
var tags: Dictionary = {}   ## free area totals the selftest reads (tag -> m2)

## Per-triangle data the interior's shader reads (F-043 Phase 4), written with
## every triangle until changed:
##   c0 = (wall normal x, wall normal z, HouseCut kind, HouseCut role)
##   c1 = (storey floor y, storey ceiling y, floor pattern id, spare)
## Left at zero a triangle is plain: never cut, no pattern.
var c0 := Color(0, 0, 0, 0)
var c1 := Color(0, 0, 0, 0)


func _surf(name: String) -> Dictionary:
	if not _s.has(name):
		_s[name] = {"v": [], "n": [], "c": [], "c0": [], "c1": []}
		order.append(name)
	return _s[name]


func has_surface(name: String) -> bool:
	return _s.has(name) and (_s[name]["v"] as Array).size() > 0


func vertex_count(name: String = "") -> int:
	if name != "":
		return (_s[name]["v"] as Array).size() if _s.has(name) else 0
	var t := 0
	for k: String in _s:
		t += (_s[k]["v"] as Array).size()
	return t


func triangle_count() -> int:
	return vertex_count() / 3


func add_tag_area(tag: String, a: float) -> void:
	tags[tag] = float(tags.get(tag, 0.0)) + a


## One triangle, wound clockwise seen from where `n` points. Skips a sliver.
func tri(surface: String, a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color) -> void:
	var cr := (b - a).cross(c - a)
	if cr.length_squared() < 1e-12:
		return
	if cr.dot(n) > 0.0:
		var tmp := b
		b = c
		c = tmp
	var s := _surf(surface)
	(s["v"] as Array).append_array([a, b, c])
	(s["n"] as Array).append_array([n, n, n])
	(s["c"] as Array).append_array([col, col, col])
	(s["c0"] as Array).append_array([c0, c0, c0])
	(s["c1"] as Array).append_array([c1, c1, c1])


## A quad whose corners go round in order; normal n.
func quad(surface: String, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color) -> void:
	tri(surface, a, b, c, n, col)
	tri(surface, a, c, d, n, col)


## Both sides (thin things: glass, a banner).
func quad2(surface: String, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color) -> void:
	quad(surface, a, b, c, d, n, col)
	quad(surface, a, b, c, d, -n, col)


## A closed box in its own frame: xf places it, size is x, y, z.
func obox(surface: String, xf: Transform3D, size: Vector3, col: Color) -> void:
	var h := size * 0.5
	var corners: Array[Vector3] = []
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				corners.append(xf * Vector3(h.x * sx, h.y * sy, h.z * sz))
	# corner index = ((sx > 0) << 2) | ((sy > 0) << 1) | (sz > 0)
	var faces := [
		[[0, 1, 3, 2], Vector3(-1, 0, 0)], [[4, 6, 7, 5], Vector3(1, 0, 0)],
		[[0, 4, 5, 1], Vector3(0, -1, 0)], [[2, 3, 7, 6], Vector3(0, 1, 0)],
		[[0, 2, 6, 4], Vector3(0, 0, -1)], [[1, 5, 7, 3], Vector3(0, 0, 1)]]
	for f: Array in faces:
		var q: Array = f[0]
		var n := (xf.basis * (f[1] as Vector3)).normalized()
		quad(surface, corners[q[0]], corners[q[1]], corners[q[2]], corners[q[3]], n, col)


func box(surface: String, centre: Vector3, size: Vector3, col: Color) -> void:
	obox(surface, Transform3D(Basis.IDENTITY, centre), size, col)


## A box from p to q (its axis along p→q), `w` wide across and `t` tall
## across the other way, w horizontal where it can be. For rails and boards.
func bar(surface: String, p: Vector3, q: Vector3, w: float, t: float, col: Color) -> void:
	var d := q - p
	if d.length() < 1e-5:
		return
	var x := d.normalized()
	var side := Vector3.UP.cross(x)
	if side.length_squared() < 1e-6:
		side = Vector3.RIGHT
	side = side.normalized()
	var up := x.cross(side).normalized()
	obox(surface, Transform3D(Basis(x, up, side), (p + q) * 0.5), Vector3(d.length(), t, w), col)


## A polygon (plan points) filled flat at height y, facing up or down, with holes.
func fill(surface: String, outer: PackedVector2Array, holes: Array, y: float, up: bool, col: Color,
		tag: String = "") -> void:
	var tris := HouseGeo.triangulate(outer, holes)
	var n := Vector3.UP if up else Vector3.DOWN
	for i in range(0, tris.size(), 3):
		var a := tris[i]
		var b := tris[i + 1]
		var c := tris[i + 2]
		tri(surface, Vector3(a.x, y, a.y), Vector3(b.x, y, b.y), Vector3(c.x, y, c.y), n, col)
		if tag != "":
			add_tag_area(tag, absf((b - a).cross(c - a)) * 0.5)


## A polygon extruded from y0 up to y1: top, bottom and sides.
func prism(surface: String, poly: PackedVector2Array, y0: float, y1: float, col: Color,
		bottom: bool = true) -> void:
	var p := HouseGeo.ccw(poly)
	fill(surface, p, [], y1, true, col)
	if bottom:
		fill(surface, p, [], y0, false, col)
	var n := p.size()
	for i in n:
		var a := p[i]
		var b := p[(i + 1) % n]
		var d := (b - a)
		if d.length() < 1e-6:
			continue
		d = d.normalized()
		var nrm := Vector3(d.y, 0.0, -d.x)   # right of travel = outward for CCW
		quad(surface, Vector3(a.x, y0, a.y), Vector3(b.x, y0, b.y), Vector3(b.x, y1, b.y),
			Vector3(a.x, y1, a.y), nrm, col)


## A vertical face standing on the plan line a→b from y0 to y1, facing n.
func wall_quad(surface: String, a: Vector2, b: Vector2, y0: float, y1: float, n: Vector2,
		col: Color) -> void:
	if y1 - y0 < 1e-6 or a.distance_to(b) < 1e-6:
		return
	quad(surface, Vector3(a.x, y0, a.y), Vector3(b.x, y0, b.y), Vector3(b.x, y1, b.y),
		Vector3(a.x, y1, a.y), Vector3(n.x, 0.0, n.y), col)


# --- output ------------------------------------------------------------------

func arrays_of(surface: String) -> Array:
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	var s: Dictionary = _s[surface]
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array(s["v"])
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array(s["n"])
	arr[Mesh.ARRAY_COLOR] = PackedColorArray(s["c"])
	arr[Mesh.ARRAY_CUSTOM0] = _floats(s["c0"])
	arr[Mesh.ARRAY_CUSTOM1] = _floats(s["c1"])
	return arr


static func _floats(cols: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(cols.size() * 4)
	var i := 0
	for c: Color in cols:
		out[i] = c.r
		out[i + 1] = c.g
		out[i + 2] = c.b
		out[i + 3] = c.a
		i += 4
	return out


## The mesh format flags that go with `arrays_of` (two float RGBA custom channels).
const CUSTOM_FLAGS := (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) 	| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)


## The surfaces as an ArrayMesh, in `names` order (missing ones left out).
## Returns the mesh; `kept` gets the names that made it in, surface by surface.
func to_mesh(names: Array, kept: Array = []) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	for nm: String in names:
		if not has_surface(nm):
			continue
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays_of(nm), [], {}, CUSTOM_FLAGS)
		kept.append(nm)
	return mesh


## Every triangle of a surface wound clockwise seen from its normal?
func winding_ok(surface: String) -> bool:
	if not _s.has(surface):
		return true
	var v: Array = _s[surface]["v"]
	var n: Array = _s[surface]["n"]
	for i in range(0, v.size(), 3):
		if ((v[i + 1] as Vector3) - (v[i] as Vector3)).cross((v[i + 2] as Vector3) - (v[i] as Vector3)).dot(n[i]) >= 0.0:
			return false
	return true


func vertex_hash() -> int:
	var h := 17
	for k: String in order:
		for p: Vector3 in (_s[k]["v"] as Array):
			h = (h * 31 + roundi(p.x * 1000.0) * 7 + roundi(p.y * 1000.0) * 13 + roundi(p.z * 1000.0) * 17) & 0x7fffffff
	return h


## Triangle corners of a surface: Array of [a, b, c] (the collision tests).
func triangles(surface: String) -> Array:
	var out: Array = []
	if not _s.has(surface):
		return out
	var v: Array = _s[surface]["v"]
	for i in range(0, v.size(), 3):
		out.append([v[i], v[i + 1], v[i + 2]])
	return out


## The per-triangle c0 of a surface, one per triangle (the cut selftest).
func triangle_c0(surface: String) -> Array:
	var out: Array = []
	if not _s.has(surface):
		return out
	var c: Array = _s[surface]["c0"]
	for i in range(0, c.size(), 3):
		out.append(c[i])
	return out
