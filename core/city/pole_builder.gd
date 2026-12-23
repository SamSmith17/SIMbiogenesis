class_name PoleBuilder
extends RefCounted
## The shapes of power poles and street lights (F-058 slice 4a). Pure.
##
## A pole's own +Z runs along the line, its crossarm along X; a lamp's +Z points at
## the road it lights. The origin is the ground at its foot. Vertex colour = its
## colour (linear), alpha 1 = the lit lens. One surface a mesh, so one draw a batch.

const BURIED_M := 1.8           # of a 12.2 m (40 ft) pole
const POLE_TOP := 10.4
## Extra length drawn under the ground, so a pole raised for clearance shows no gap.
const SPARE_M := 3.0
const ARM_Y := 10.0
const ARM_HALF := 1.1
const PRIMARY_Y := 10.65        # the pin on top
const PRIMARY_ARM_Y := 10.3     # the crossarm's outer pins
const SECOND_Y := 8.0           # the house wires and the neutral
const SECOND_X := 0.2
const DROP_TOP := 7.6
const DROP_Y := 7.3
const LAMP_ARM_M := 2.4
const LAMP_H := 8.5
const BRACKET_H := 7.5          # a light on a power pole hangs under the house wires
const POST_H := 4.5

const TYPES := ["single", "three", "drop", "can", "arm", "bracket", "post", "head"]
const LAMPS := ["arm", "bracket", "post", "head"]

const WOOD := Color(0.115, 0.082, 0.056)
const WOOD_PALE := Color(0.17, 0.13, 0.095)
const STEEL := Color(0.30, 0.31, 0.32)
const CAN := Color(0.33, 0.35, 0.36)
const GLASS := Color(0.24, 0.15, 0.11)
const LENS := Color(0.75, 0.72, 0.62)


class Geo:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var c := PackedColorArray()

	## Wound clockwise from the side its normal points to (Godot's front face).
	func tri(a: Vector3, b: Vector3, d: Vector3, na: Vector3, nb: Vector3, nd: Vector3, col: Color) -> void:
		if (b - a).cross(d - a).dot(na + nb + nd) > 0.0:
			var t := b
			b = d
			d = t
			t = nb
			nb = nd
			nd = t
		v.append_array([a, b, d])
		n.append_array([na, nb, nd])
		c.append_array([col, col, col])

	## A tapered round bar from a to b; `caps` closes its ends.
	func bar(a: Vector3, b: Vector3, ra: float, rb: float, sides: int, col: Color, cap_a: bool, cap_b: bool) -> void:
		var ax := (b - a).normalized()
		var s := ax.cross(Vector3.RIGHT if absf(ax.x) < 0.8 else Vector3.UP).normalized()
		var t := ax.cross(s)
		for i in sides:
			var a0 := TAU * float(i) / float(sides)
			var a1 := TAU * float(i + 1) / float(sides)
			var n0 := s * cos(a0) + t * sin(a0)
			var n1 := s * cos(a1) + t * sin(a1)
			tri(a + n0 * ra, b + n0 * rb, b + n1 * rb, n0, n0, n1, col)
			tri(a + n0 * ra, b + n1 * rb, a + n1 * ra, n0, n1, n1, col)
			if cap_a:
				tri(a, a + n0 * ra, a + n1 * ra, -ax, -ax, -ax, col)
			if cap_b:
				tri(b, b + n0 * rb, b + n1 * rb, ax, ax, ax, col)

	func box(mid: Vector3, size: Vector3, col: Color, bottom: Color = Color(-1, 0, 0)) -> void:
		var h := size * 0.5
		for ax in 3:
			for sg: float in [-1.0, 1.0]:
				var nn := Vector3.ZERO
				nn[ax] = sg
				var u := Vector3.ZERO
				u[(ax + 1) % 3] = h[(ax + 1) % 3]
				var w := Vector3.ZERO
				w[(ax + 2) % 3] = h[(ax + 2) % 3]
				var o := mid + nn * h[ax]
				var k := bottom if bottom.r >= 0.0 and ax == 1 and sg < 0.0 else col
				tri(o - u - w, o + u - w, o + u + w, nn, nn, nn, k)
				tri(o - u - w, o + u + w, o - u + w, nn, nn, nn, k)


static func _lens() -> Color:
	return Color(LENS.r, LENS.g, LENS.b, 1.0)


static func _k(c: Color) -> Color:
	return Color(c.r, c.g, c.b, 0.0)


static func geo(type: String, near: bool) -> Geo:
	var g := Geo.new()
	var sides := 8 if near else 3
	match type:
		"single", "three":
			g.bar(Vector3(0, -SPARE_M, 0), Vector3(0, POLE_TOP, 0), 0.17, 0.10, sides, _k(WOOD), false, near)
			if type == "three":
				g.box(Vector3(0, ARM_Y, 0.13), Vector3(ARM_HALF * 2.0 + 0.25, 0.12, 0.1), _k(WOOD_PALE))
			if near:
				_pin(g, Vector3(0, POLE_TOP, 0), PRIMARY_Y)
				if type == "three":
					for x: float in [-ARM_HALF, ARM_HALF]:
						_pin(g, Vector3(x, ARM_Y + 0.06, 0.13), PRIMARY_ARM_Y)
						g.bar(Vector3(x * 0.6, ARM_Y - 0.05, 0.1), Vector3(0.06 * signf(x), ARM_Y - 0.75, 0.08), 0.018, 0.018, 3, _k(STEEL), false, false)
				# The rack the house wires hang on, and the ground wire's guard.
				g.box(Vector3(SECOND_X - 0.05, SECOND_Y, 0), Vector3(0.1, 0.22, 0.08), _k(STEEL))
				g.box(Vector3(-0.17, 1.2, 0), Vector3(0.04, 2.4, 0.05), _k(STEEL))
		"drop":
			g.bar(Vector3(0, -SPARE_M, 0), Vector3(0, DROP_TOP, 0), 0.12, 0.08, sides - 2 if near else 3, _k(WOOD), false, near)
		"can":
			var cs := 10 if near else 4
			g.bar(Vector3(-0.44, 8.5, 0), Vector3(-0.44, 9.5, 0), 0.27, 0.27, cs, _k(CAN), true, true)
			if near:
				g.box(Vector3(-0.17, 9.0, 0), Vector3(0.14, 0.7, 0.12), _k(STEEL))
				g.bar(Vector3(-0.44, 9.5, 0.1), Vector3(-0.44, 9.85, 0.12), 0.05, 0.03, 5, _k(GLASS), false, true)
		"arm":
			g.bar(Vector3(0, -SPARE_M * 0.3, 0), Vector3(0, LAMP_H - 0.5, 0), 0.10, 0.06, sides, _k(STEEL), false, near)
			_arm(g, LAMP_H, 0.0, near)
			if near:
				g.box(Vector3(0, 0.1, 0), Vector3(0.36, 0.2, 0.36), _k(STEEL))
		"bracket":
			_arm(g, BRACKET_H, 0.12, near)
		"post":
			g.bar(Vector3(0, -SPARE_M * 0.3, 0), Vector3(0, POST_H - 0.35, 0), 0.06, 0.045, sides - 2 if near else 3, _k(STEEL), false, false)
			g.bar(Vector3(0, POST_H - 0.35, 0), Vector3(0, POST_H - 0.02, 0), 0.10, 0.17, sides if near else 4, _lens(), true, false)
			g.bar(Vector3(0, POST_H - 0.02, 0), Vector3(0, POST_H + 0.1, 0), 0.22, 0.05, sides if near else 4, _k(STEEL), true, true)
		"head":
			_head(g, Vector3(0, 0, 0.25), near)
	return g


static func _pin(g: Geo, foot: Vector3, top: float) -> void:
	g.bar(foot, Vector3(foot.x, top - 0.12, foot.z), 0.02, 0.02, 3, _k(STEEL), false, false)
	g.bar(Vector3(foot.x, top - 0.14, foot.z), Vector3(foot.x, top, foot.z), 0.06, 0.04, 6, _k(GLASS), true, true)


## The arm out over the road and the head at its end, `h` over the ground.
static func _arm(g: Geo, h: float, from: float, near: bool) -> void:
	var a := Vector3(0, h - 0.55, from)
	var m := Vector3(0, h - 0.1, from + LAMP_ARM_M * 0.45)
	var b := Vector3(0, h + 0.05, LAMP_ARM_M - 0.3)
	if near:
		g.bar(a, m, 0.035, 0.032, 5, _k(STEEL), false, false)
		g.bar(m, b, 0.032, 0.03, 5, _k(STEEL), false, false)
	else:
		g.bar(a, b, 0.035, 0.03, 3, _k(STEEL), false, false)
	_head(g, Vector3(0, h, LAMP_ARM_M), near)


## A flat street light head: a housing with its lens underneath.
static func _head(g: Geo, at: Vector3, near: bool) -> void:
	g.box(at + Vector3(0, 0.06, 0), Vector3(0.26, 0.12, 0.62), _k(STEEL), _lens())
	if near:
		g.box(at + Vector3(0, -0.015, 0.06), Vector3(0.2, 0.03, 0.4), _lens(), _lens())


static func mesh(type: String, near: bool) -> ArrayMesh:
	var g := geo(type, near)
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = g.v
	a[Mesh.ARRAY_NORMAL] = g.n
	a[Mesh.ARRAY_COLOR] = g.c
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return m


## Where a pole's wires are tied, in its own frame: {"p": [primary...], "s": house wires}.
static func ties(kind: String) -> Dictionary:
	match kind:
		"three":
			return {"p": [Vector3(-ARM_HALF, PRIMARY_ARM_Y, 0.13), Vector3(0, PRIMARY_Y, 0), Vector3(ARM_HALF, PRIMARY_ARM_Y, 0.13)],
				"s": Vector3(SECOND_X, SECOND_Y, 0)}
		"drop":
			return {"p": [], "s": Vector3(0, DROP_Y, 0)}
	return {"p": [Vector3(0, PRIMARY_Y, 0)], "s": Vector3(SECOND_X, SECOND_Y, 0)}


## A thing's frame: +Z along `dir`, upright, `s` its height scale.
static func frame(at: Vector3, dir: Vector2, s: float = 1.0) -> Transform3D:
	var z := Vector3(dir.x, 0, dir.y).normalized()
	return Transform3D(Basis(Vector3.UP.cross(z), Vector3.UP * s, z), at)


## Where a lamp's light comes from, in the world.
static func lamp_at(l: Dictionary, foot: Vector3) -> Vector3:
	var d: Vector2 = l["dir"]
	var out := LAMP_ARM_M if l["kind"] == "arm" else (0.25 if l["kind"] == "head" else 0.0)
	return foot + Vector3(d.x * out, float(l["h"]) - (0.2 if l["kind"] == "post" else 0.08), d.y * out)
