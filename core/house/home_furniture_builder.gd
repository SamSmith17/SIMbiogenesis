class_name HomeFurnitureBuilder
extends RefCounted

## Draws a HomeFurniture piece at its own size: boxes and lathed rings in one
## HouseMesh (every triangle wound to its normal), opaque surfaces in "Mesh"
## (what a placed prop collides with) and glass / mirror in "Glass" (no
## collision, no shadow). The root carries metas `furniture_kind`, `size`
## (Vector3) and `seat_spots` [{pos, yaw, kind, length_m}] in its own frame:
## yaw turns -Z to the way the person faces, as FlatpackBuilder's.
##
## Frame: origin on the floor under the middle, front +Z, back -Z.

const MODEL_ID := HomeFurniture.MODEL_ID

const SURFACES := ["paint", "wood", "fabric", "ceramic", "metal", "dark", "books"]
const GLASSY := ["glass", "mirror"]

const C_WOOD := Color(0.55, 0.40, 0.27)
const C_DARK := Color(0.13, 0.12, 0.12)
const C_METAL := Color(0.72, 0.73, 0.75)
const C_WHITE := Color(0.94, 0.94, 0.92)
const C_LINEN := Color(0.92, 0.91, 0.87)
const C_GLASS := Color(0.75, 0.85, 0.88)

static var _mats: Dictionary = {}


static func build_node(spec_in: Dictionary, name: String = "HomeFurniture") -> Node3D:
	var spec := HomeFurniture.resolve(spec_in)
	var root := Node3D.new()
	root.name = name
	var m := HouseMesh.new()
	var spots := emit(m, spec)
	var kept: Array = []
	var mesh := m.to_mesh(SURFACES, kept)
	if mesh.get_surface_count() > 0:
		for i in kept.size():
			mesh.surface_set_material(i, _material(str(kept[i])))
		var mi := MeshInstance3D.new()
		mi.name = "Mesh"
		mi.mesh = mesh
		root.add_child(mi)
	var gkept: Array = []
	var gmesh := m.to_mesh(GLASSY, gkept)
	if gmesh.get_surface_count() > 0:
		for i in gkept.size():
			gmesh.surface_set_material(i, _material(str(gkept[i])))
		var gi := MeshInstance3D.new()
		gi.name = "Glass"
		gi.mesh = gmesh
		gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gi.set_meta("skip_prop_collision", true)
		root.add_child(gi)
	root.set_meta("furniture_kind", str(spec["kind"]))
	root.set_meta("size", HomeFurniture.size_of(spec))
	root.set_meta("seat_spots", spots)
	return root


static func _material(surf: String) -> Material:
	if _mats.has(surf):
		return _mats[surf]
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	match surf:
		"fabric":
			mat.roughness = 1.0
		"wood":
			mat.roughness = 0.7
		"ceramic":
			mat.roughness = 0.18
			mat.metallic_specular = 0.6
		"metal":
			mat.metallic = 0.85
			mat.roughness = 0.3
		"dark":
			mat.roughness = 0.5
		"glass":
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.cull_mode = BaseMaterial3D.CULL_DISABLED
			mat.roughness = 0.05
			mat.metallic_specular = 0.9
			mat.albedo_color = Color(1, 1, 1, 0.28)
		"mirror":
			# Light and a little metallic, not a black hole: a studio or a room
			# with no reflection probe has nothing for a true mirror to show.
			mat.metallic = 0.45
			mat.roughness = 0.08
			mat.emission_enabled = true
			mat.emission = Color(0.16, 0.18, 0.2)
		_:
			mat.roughness = 0.6
	_mats[surf] = mat
	return mat


## Every surface of a piece into `m`; returns its seat spots.
static func emit(m: HouseMesh, spec: Dictionary) -> Array:
	var kind := str(spec["kind"])
	var sz := HomeFurniture.size_of(spec)
	var col := HomeFurniture.color_of(spec)
	var look := str(HomeFurniture.row(kind).get("look", "box"))
	match look:
		"toilet":
			return _toilet(m, sz, col)
		"shower":
			return _shower(m, sz, col)
		"tub":
			_tub(m, sz, col)
		"vanity":
			_vanity(m, sz, col)
		"pedestal":
			_pedestal(m, sz, col)
		"bed":
			return _bed(m, sz, col, HomeFurniture.places(spec))
		"bunk":
			return _bunk(m, sz, col)
		"drawers":
			_drawers(m, sz, col, kind == "filing_cabinet")
		"wardrobe":
			_wardrobe(m, sz, col)
		"sofa":
			return _sofa(m, sz, col, HomeFurniture.places(spec), kind == "armchair")
		"table":
			_table(m, sz, col)
		"chair":
			return _chair(m, sz, col)
		"office_chair":
			return _office_chair(m, sz, col)
		"desk":
			_desk(m, sz, col)
		"tv":
			_tv(m, sz, col)
		"shelf":
			_bookshelf(m, sz, col)
		"rack":
			_rack(m, sz, col)
		"rug":
			_rug(m, sz, col)
		"lamp":
			_lamp(m, sz, col)
		"island":
			_island(m, sz, col)
		"dishwasher":
			_dishwasher(m, sz, col)
		"hutch":
			_hutch(m, sz, col)
		"base_cabinet":
			_base_cabinet(m, sz, col)
		"wall_cabinet":
			_wall_cabinet(m, sz, col, HomeFurniture.hang_of(kind))
		_:
			_bx(m, "paint", 0.0, 0.0, 0.0, sz.x, sz.z, sz.y, col)
	return []


# --- primitives -------------------------------------------------------------------

## A box by its floor-middle (x, z), bottom y, width, height, depth.
static func _bx(m: HouseMesh, surf: String, x: float, y: float, z: float, w: float, h: float, d: float, col: Color) -> void:
	if w <= 0.0 or h <= 0.0 or d <= 0.0:
		return
	m.box(surf, Vector3(x, y + h * 0.5, z), Vector3(w, h, d), col)


## A ring of `segs` sides from y0 (radii r0x, r0z) to y1 (r1x, r1z) about (cx, cz),
## with caps; flat-shaded.
static func _ring(m: HouseMesh, surf: String, cx: float, cz: float, y0: float, y1: float,
		r0x: float, r0z: float, r1x: float, r1z: float, col: Color, segs: int = 18,
		cap_bottom: bool = true, cap_top: bool = true) -> void:
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var p0 := Vector3(cx + cos(a0) * r0x, y0, cz + sin(a0) * r0z)
		var p1 := Vector3(cx + cos(a1) * r0x, y0, cz + sin(a1) * r0z)
		var q0 := Vector3(cx + cos(a0) * r1x, y1, cz + sin(a0) * r1z)
		var q1 := Vector3(cx + cos(a1) * r1x, y1, cz + sin(a1) * r1z)
		var am := (a0 + a1) * 0.5
		var slope := Vector2(maxf(r0x, r0z) - maxf(r1x, r1z), y1 - y0)
		var n := Vector3(cos(am) * slope.y, slope.x, sin(am) * slope.y).normalized()
		if n.length_squared() < 0.5:
			n = Vector3(cos(am), 0, sin(am))
		m.quad(surf, p0, p1, q1, q0, n, col)
		if cap_bottom:
			m.tri(surf, Vector3(cx, y0, cz), p0, p1, Vector3.DOWN, col)
		if cap_top:
			m.tri(surf, Vector3(cx, y1, cz), q0, q1, Vector3.UP, col)


static func _cyl(m: HouseMesh, surf: String, cx: float, cz: float, y0: float, y1: float, r: float,
		col: Color, segs: int = 12) -> void:
	_ring(m, surf, cx, cz, y0, y1, r, r, r, r, col, segs)


## A bar between two points, `t` square.
static func _rod(m: HouseMesh, surf: String, p: Vector3, q: Vector3, t: float, col: Color) -> void:
	var dir := q - p
	var l := dir.length()
	if l < 1e-4:
		return
	var y := dir / l
	var x := y.cross(Vector3.FORWARD if absf(y.dot(Vector3.UP)) > 0.9 else Vector3.UP).normalized()
	var z := x.cross(y)
	m.obox(surf, Transform3D(Basis(x, y, z), (p + q) * 0.5), Vector3(t, l, t), col)


static func _spot(pos: Vector3, kind: String, length: float = 0.0, facing_back: bool = false) -> Dictionary:
	return {"pos": pos, "yaw": 0.0 if facing_back else PI, "kind": kind, "length_m": length}


static func _shade(c: Color, k: float) -> Color:
	return Color(c.r * k, c.g * k, c.b * k)


# --- bathroom ------------------------------------------------------------------------

static func _toilet(m: HouseMesh, s: Vector3, col: Color) -> Array:
	var seat_h := s.z * 0.54
	var tank_d := minf(0.19, s.y * 0.3)
	var zb := -s.y * 0.5
	# the cistern against the wall, its lid and button
	_bx(m, "ceramic", 0.0, seat_h - 0.08, zb + tank_d * 0.5, s.x * 0.96, s.z - seat_h + 0.08, tank_d, col)
	_bx(m, "ceramic", 0.0, s.z, zb + tank_d * 0.5, s.x * 0.99, 0.025, tank_d + 0.02, col)
	_cyl(m, "metal", 0.0, zb + tank_d * 0.5, s.z + 0.025, s.z + 0.035, 0.02, C_METAL)
	# the bowl: a foot that flares into an oval bowl, the seat and the lid up
	var rz := (s.y - tank_d) * 0.5 * 0.96
	var cz := zb + tank_d + rz
	var rx := s.x * 0.5 * 0.92
	_ring(m, "ceramic", cz * 0.0, cz, 0.0, seat_h * 0.45, rx * 0.45, rz * 0.5, rx * 0.62, rz * 0.7, col)
	_ring(m, "ceramic", 0.0, cz, seat_h * 0.45, seat_h - 0.035, rx * 0.62, rz * 0.7, rx, rz, col, 20)
	_ring(m, "paint", 0.0, cz, seat_h - 0.035, seat_h, rx * 1.02, rz * 1.02, rx, rz, _shade(col, 0.97), 20)
	_ring(m, "dark", 0.0, cz + rz * 0.06, seat_h, seat_h + 0.002, rx * 0.62, rz * 0.68, rx * 0.62, rz * 0.68,
		Color(0.55, 0.62, 0.66), 18, false, true)
	var lid_h := minf(rz * 1.7, (s.z - seat_h) * 0.95)
	m.obox("paint", Transform3D(Basis(Vector3.RIGHT, -0.15), Vector3(0.0, seat_h + lid_h * 0.5, zb + tank_d + 0.025)),
		Vector3(rx * 1.9, lid_h, 0.025), _shade(col, 0.97))
	return [_spot(Vector3(0.0, seat_h, cz + 0.03), NpcSeatPose.KIND_TOILET)]


static func _shower(m: HouseMesh, s: Vector3, col: Color) -> Array:
	var tray := 0.08
	var hw := s.x * 0.5
	var hd := s.y * 0.5
	_bx(m, "ceramic", 0.0, 0.0, 0.0, s.x, tray, s.y, C_WHITE)
	_cyl(m, "metal", 0.0, 0.0, tray, tray + 0.003, 0.05, C_METAL)
	# tiled walls at the back and the left, glass to the front and the right
	var tile := _shade(col, 0.98)
	_bx(m, "ceramic", 0.0, tray, -hd + 0.015, s.x, s.z - tray, 0.03, tile)
	_bx(m, "ceramic", -hw + 0.015, tray, 0.0, 0.03, s.z - tray, s.y - 0.03, tile)
	var gh := s.z - tray - 0.12
	m.quad2("glass", Vector3(-hw + 0.03, tray, hd - 0.01), Vector3(hw, tray, hd - 0.01),
		Vector3(hw, tray + gh, hd - 0.01), Vector3(-hw + 0.03, tray + gh, hd - 0.01), Vector3.BACK, C_GLASS)
	m.quad2("glass", Vector3(hw - 0.01, tray, -hd + 0.03), Vector3(hw - 0.01, tray, hd - 0.01),
		Vector3(hw - 0.01, tray + gh, hd - 0.01), Vector3(hw - 0.01, tray + gh, -hd + 0.03), Vector3.RIGHT, C_GLASS)
	_rod(m, "metal", Vector3(-hw + 0.03, tray + gh, hd - 0.01), Vector3(hw, tray + gh, hd - 0.01), 0.02, C_METAL)
	_rod(m, "metal", Vector3(hw - 0.01, tray + gh, -hd + 0.03), Vector3(hw - 0.01, tray + gh, hd - 0.01), 0.02, C_METAL)
	_rod(m, "metal", Vector3(hw - 0.01, tray, hd - 0.01), Vector3(hw - 0.01, tray + gh, hd - 0.01), 0.025, C_METAL)
	# the riser, its arm and the head; the mixer
	var zw := -hd + 0.05
	_rod(m, "metal", Vector3(0.0, 1.0, zw), Vector3(0.0, s.z - 0.12, zw), 0.025, C_METAL)
	_rod(m, "metal", Vector3(0.0, s.z - 0.12, zw), Vector3(0.0, s.z - 0.12, zw + 0.22), 0.02, C_METAL)
	_ring(m, "metal", 0.0, zw + 0.24, s.z - 0.16, s.z - 0.12, 0.09, 0.09, 0.09, 0.09, C_METAL)
	_bx(m, "metal", 0.0, 1.0, zw - 0.01, 0.12, 0.12, 0.04, C_METAL)
	return [_spot(Vector3(0.0, tray, 0.05), NpcSeatPose.KIND_STAND, 0.0, true)]


static func _tub(m: HouseMesh, s: Vector3, col: Color) -> void:
	var t := 0.07
	var hw := s.x * 0.5
	var hd := s.y * 0.5
	_bx(m, "ceramic", 0.0, 0.0, 0.0, s.x, 0.09, s.y, col)
	_bx(m, "ceramic", -hw + t * 0.5, 0.0, 0.0, t, s.z, s.y, col)
	_bx(m, "ceramic", hw - t * 0.5, 0.0, 0.0, t, s.z, s.y, col)
	_bx(m, "ceramic", 0.0, 0.0, -hd + t * 0.5, s.x - 2.0 * t, s.z, t, col)
	_bx(m, "ceramic", 0.0, 0.0, hd - t * 0.5, s.x - 2.0 * t, s.z, t, col)
	_cyl(m, "metal", 0.0, -hd + t + 0.05, 0.09, 0.093, 0.035, C_METAL)
	_rod(m, "metal", Vector3(0.0, s.z, -hd + t * 0.5), Vector3(0.0, s.z + 0.12, -hd + t * 0.5), 0.025, C_METAL)
	_rod(m, "metal", Vector3(0.0, s.z + 0.12, -hd + t * 0.5), Vector3(0.0, s.z + 0.12, -hd + t + 0.12), 0.02, C_METAL)


static func _basin(m: HouseMesh, x: float, z: float, y: float, w: float, d: float) -> void:
	_ring(m, "dark", x, z, y, y + 0.003, w * 0.4, d * 0.38, w * 0.4, d * 0.38, Color(0.82, 0.84, 0.85), 18, false, true)
	_rod(m, "metal", Vector3(x, y, z - d * 0.42), Vector3(x, y + 0.16, z - d * 0.42), 0.022, C_METAL)
	_rod(m, "metal", Vector3(x, y + 0.16, z - d * 0.42), Vector3(x, y + 0.16, z - d * 0.2), 0.018, C_METAL)


static func _mirror(m: HouseMesh, w: float, d: float, y0: float, y1: float) -> void:
	var z := -d * 0.5 + 0.012
	_bx(m, "dark", 0.0, y0 - 0.01, z - 0.004, w + 0.02, y1 - y0 + 0.02, 0.012, C_DARK)
	m.quad("mirror", Vector3(-w * 0.5, y0, z + 0.003), Vector3(w * 0.5, y0, z + 0.003),
		Vector3(w * 0.5, y1, z + 0.003), Vector3(-w * 0.5, y1, z + 0.003), Vector3.BACK, Color(0.85, 0.88, 0.9))


static func _vanity(m: HouseMesh, s: Vector3, col: Color) -> void:
	var top := 0.04
	_bx(m, "paint", 0.0, 0.08, 0.0, s.x, s.z - top - 0.08, s.y - 0.02, col)
	_bx(m, "dark", 0.0, 0.0, -0.03, s.x - 0.06, 0.08, s.y - 0.1, C_DARK)
	_bx(m, "ceramic", 0.0, s.z - top, 0.0, s.x + 0.02, top, s.y, C_WHITE)
	var n := 2 if s.x >= 1.3 else 1
	for i in n:
		var x := -s.x * 0.5 + s.x * (float(i) + 0.5) / float(n)
		_basin(m, x, 0.02, s.z, minf(s.x / float(n), 0.6), s.y)
	# cabinet doors: a gap down the middle of each, and a handle
	var doors := maxi(2, int(round(s.x / 0.4)))
	for i in range(1, doors):
		var gx := -s.x * 0.5 + s.x * float(i) / float(doors)
		_bx(m, "dark", gx, 0.12, s.y * 0.5 - 0.009, 0.006, s.z - top - 0.16, 0.004, C_DARK)
	for i in doors:
		var hx := -s.x * 0.5 + s.x * (float(i) + 0.5) / float(doors)
		_bx(m, "metal", hx + (0.06 if i % 2 == 0 else -0.06), s.z - top - 0.16, s.y * 0.5 - 0.005, 0.015, 0.08, 0.02, C_METAL)
	_mirror(m, minf(s.x * 0.9, 1.8), s.y, s.z + 0.25, minf(s.z + 0.95, 2.0))


static func _pedestal(m: HouseMesh, s: Vector3, col: Color) -> void:
	_ring(m, "ceramic", 0.0, -s.y * 0.1, 0.0, s.z - 0.16, 0.11, 0.09, 0.07, 0.06, col)
	_ring(m, "ceramic", 0.0, 0.0, s.z - 0.16, s.z, s.x * 0.3, s.y * 0.3, s.x * 0.5, s.y * 0.5, col, 20)
	_basin(m, 0.0, 0.03, s.z, s.x, s.y)
	_mirror(m, minf(s.x * 0.95, 0.8), s.y, s.z + 0.25, minf(s.z + 0.9, 2.0))


# --- bedroom --------------------------------------------------------------------------

static func _bed(m: HouseMesh, s: Vector3, col: Color, sleepers: int) -> Array:
	var hd := s.y * 0.5
	var frame_top := s.z * 0.5
	var head_d := 0.06
	# legs, the frame, the mattress
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			_bx(m, "wood", sx * (s.x * 0.5 - 0.05), 0.0, sz * (hd - 0.08), 0.06, 0.1, 0.06, C_WOOD)
	_bx(m, "wood", 0.0, 0.1, head_d * 0.5, s.x, frame_top - 0.1, s.y - head_d, C_WOOD)
	_bx(m, "fabric", 0.0, frame_top, head_d * 0.5, s.x - 0.03, s.z - frame_top, s.y - head_d - 0.03, C_LINEN)
	# the headboard
	_bx(m, "wood", 0.0, 0.0, -hd + head_d * 0.5, s.x + 0.04, s.z + 0.5, head_d, _shade(C_WOOD, 0.85))
	# pillows and the blanket over the foot two thirds, draped over the end
	var n := maxi(sleepers, 1)
	var pw := minf((s.x - 0.1) / float(n) - 0.06, 0.62)
	for i in n:
		var px := -s.x * 0.5 + s.x * (float(i) + 0.5) / float(n)
		_bx(m, "fabric", px, s.z, -hd + head_d + 0.25, pw, 0.11, 0.36, Color(0.96, 0.96, 0.95))
	var bz0 := -hd + head_d + 0.5
	var bz1 := hd + 0.015
	_bx(m, "fabric", 0.0, s.z - 0.005, (bz0 + bz1) * 0.5, s.x + 0.03, 0.045, bz1 - bz0, col)
	_bx(m, "fabric", 0.0, frame_top - 0.06, hd + 0.005, s.x + 0.03, s.z - frame_top + 0.1, 0.02, col)
	_bx(m, "fabric", -s.x * 0.5 - 0.005, frame_top - 0.06, (bz0 + bz1) * 0.5, 0.02, s.z - frame_top + 0.1, bz1 - bz0, col)
	_bx(m, "fabric", s.x * 0.5 + 0.005, frame_top - 0.06, (bz0 + bz1) * 0.5, 0.02, s.z - frame_top + 0.1, bz1 - bz0, col)
	var spots: Array = []
	for i in n:
		var px2 := -s.x * 0.5 + s.x * (float(i) + 0.5) / float(n)
		spots.append(_spot(Vector3(px2, s.z, 0.12), NpcSeatPose.KIND_LIE, 1.8))
	return spots


static func _bunk(m: HouseMesh, s: Vector3, col: Color) -> Array:
	var hd := s.y * 0.5
	var hw := s.x * 0.5
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			_bx(m, "paint", sx * (hw - 0.04), 0.0, sz * (hd - 0.04), 0.08, s.z, 0.08, col)
	var levels := [0.25, s.z - 0.55]
	for y: float in levels:
		_bx(m, "paint", 0.0, y, 0.0, s.x - 0.04, 0.06, s.y - 0.04, col)
		_bx(m, "fabric", 0.0, y + 0.06, 0.0, s.x - 0.1, 0.15, s.y - 0.1, C_LINEN)
		_bx(m, "fabric", 0.0, y + 0.21, -hd + 0.25, s.x * 0.55, 0.09, 0.32, Color(0.96, 0.96, 0.95))
		_bx(m, "fabric", 0.0, y + 0.2, 0.25, s.x - 0.08, 0.035, s.y - 0.6, Color(0.36, 0.45, 0.58))
	# the top bunk's rail along the open side and the ladder at the foot
	var yt: float = levels[1]
	_bx(m, "paint", 0.0, yt + 0.35, hd - 0.04, s.x - 0.08, 0.05, 0.04, col)
	for sx2: float in [-1.0, 1.0]:
		_bx(m, "paint", sx2 * (hw - 0.04), yt + 0.06, 0.0, 0.04, 0.34, s.y - 0.2, col)
	_bx(m, "paint", 0.0, yt + 0.35, -hd + 0.04, s.x - 0.08, 0.05, 0.04, col)
	var lx := hw - 0.25
	for rail_x: float in [lx - 0.17, lx + 0.17]:
		_bx(m, "paint", rail_x, 0.0, hd + 0.03, 0.04, yt + 0.4, 0.04, col)
	var rungs := maxi(2, int((yt + 0.3) / 0.3))
	for k in rungs:
		_bx(m, "paint", lx, 0.3 + float(k) * 0.3, hd + 0.03, 0.34, 0.03, 0.03, col)
	return [_spot(Vector3(0.0, 0.46, 0.1), NpcSeatPose.KIND_LIE, 1.8),
		_spot(Vector3(0.0, yt + 0.21, 0.1), NpcSeatPose.KIND_LIE, 1.8)]


static func _drawers(m: HouseMesh, s: Vector3, col: Color, steel: bool) -> void:
	var surf := "metal" if steel else "paint"
	_bx(m, surf, 0.0, 0.05, 0.0, s.x, s.z - 0.05, s.y, col)
	_bx(m, "dark", 0.0, 0.0, -0.02, s.x - 0.04, 0.05, s.y - 0.06, C_DARK)
	var rows := clampi(int(round((s.z - 0.05) / (0.3 if steel else 0.22))), 1, 6)
	var cols := 2 if s.x >= 1.0 and not steel else 1
	var fz := s.y * 0.5
	for r in range(1, rows):
		var y := 0.05 + (s.z - 0.05) * float(r) / float(rows)
		_bx(m, "dark", 0.0, y - 0.003, fz - 0.002, s.x - 0.02, 0.006, 0.006, C_DARK)
	if cols == 2:
		_bx(m, "dark", 0.0, 0.07, fz - 0.002, 0.006, s.z - 0.1, 0.006, C_DARK)
	for r in rows:
		var yc := 0.05 + (s.z - 0.05) * (float(r) + 0.6) / float(rows)
		for c in cols:
			var xc := -s.x * 0.5 + s.x * (float(c) + 0.5) / float(cols)
			_bx(m, "metal", xc, yc - 0.012, fz + 0.008, minf(0.14, s.x * 0.3), 0.024, 0.02, C_METAL)


static func _wardrobe(m: HouseMesh, s: Vector3, col: Color) -> void:
	_bx(m, "paint", 0.0, 0.06, 0.0, s.x, s.z - 0.1, s.y, col)
	_bx(m, "dark", 0.0, 0.0, -0.02, s.x - 0.04, 0.06, s.y - 0.06, C_DARK)
	_bx(m, "paint", 0.0, s.z - 0.04, 0.0, s.x + 0.04, 0.04, s.y + 0.03, _shade(col, 0.9))
	var doors := maxi(1, int(round(s.x / 0.5)))
	var fz := s.y * 0.5
	for i in range(1, doors):
		var gx := -s.x * 0.5 + s.x * float(i) / float(doors)
		_bx(m, "dark", gx, 0.08, fz - 0.002, 0.006, s.z - 0.16, 0.006, C_DARK)
	for i in doors:
		var hx := -s.x * 0.5 + s.x * (float(i) + 0.5) / float(doors)
		var side := 1.0 if i % 2 == 0 else -1.0
		if doors == 1:
			side = 1.0
		_bx(m, "metal", hx + side * (s.x / float(doors) * 0.5 - 0.06), s.z * 0.45, fz + 0.008, 0.02, 0.22, 0.02, C_METAL)


# --- kitchen and dining -------------------------------------------------------------

const C_BUTCHER := Color(0.72, 0.52, 0.30)

## A butcher-block top on a base (front +Z): a cupboard at one end, open shelves at the other.
static func _island(m: HouseMesh, s: Vector3, col: Color) -> void:
	var top_t := 0.05
	var bh := s.z - top_t
	_bx(m, "wood", 0.0, bh, 0.0, s.x + 0.06, top_t, s.y + 0.06, C_BUTCHER)
	var bw := s.x - 0.04
	var bd := s.y - 0.04
	var t := 0.04
	# legs / ends, a back panel and a cupboard on the left half
	_bx(m, "paint", -bw * 0.5 + t * 0.5, 0.0, 0.0, t, bh, bd, col)
	_bx(m, "paint", bw * 0.5 - t * 0.5, 0.0, 0.0, t, bh, bd, col)
	_bx(m, "paint", 0.0, 0.0, -bd * 0.5 + t * 0.5, bw, bh, t, _shade(col, 0.9))
	_bx(m, "paint", -bw * 0.25, 0.08, 0.0, bw * 0.5 - t, bh - 0.08, bd - t, col)
	_bx(m, "metal", -bw * 0.25, bh * 0.62, bd * 0.5 + 0.004, 0.14, 0.02, 0.02, C_METAL)
	# open shelves on the right half, with a few things on them
	for k in 2:
		var y := 0.1 + (bh - 0.15) * float(k) / 2.0
		_bx(m, "paint", bw * 0.25, y, 0.0, bw * 0.5, 0.03, bd, _shade(col, 1.15))
		_bx(m, "ceramic", bw * 0.25 - 0.12, y + 0.03, 0.05, 0.2, 0.1, 0.2, Color(0.9, 0.9, 0.88))
		_bx(m, "ceramic", bw * 0.25 + 0.14, y + 0.03, -0.04, 0.16, 0.14, 0.16, Color(0.75, 0.82, 0.86))


## A built-under dishwasher (front +Z): a steel door, a control strip and a bar handle.
static func _dishwasher(m: HouseMesh, s: Vector3, col: Color) -> void:
	_bx(m, "dark", 0.0, 0.0, -0.03, s.x - 0.02, 0.1, s.y - 0.08, C_DARK)
	_bx(m, "paint", 0.0, 0.1, -0.01, s.x, s.z - 0.1, s.y - 0.02, Color(0.86, 0.86, 0.85))
	_bx(m, "ceramic", 0.0, 0.1, s.y * 0.5 - 0.02, s.x - 0.01, s.z - 0.22, 0.02, col)
	_bx(m, "dark", 0.0, s.z - 0.12, s.y * 0.5 - 0.02, s.x - 0.01, 0.1, 0.02, Color(0.12, 0.12, 0.13))
	_bx(m, "metal", 0.0, s.z - 0.2, s.y * 0.5 + 0.02, s.x * 0.8, 0.025, 0.025, C_METAL)


## A hutch (front +Z): a deeper cupboard with doors below, a shallower glazed top with dishes.
static func _hutch(m: HouseMesh, s: Vector3, col: Color) -> void:
	var low_h := minf(0.9, s.z * 0.45)
	var fz := s.y * 0.5
	_bx(m, "dark", 0.0, 0.0, -0.02, s.x - 0.04, 0.06, s.y - 0.06, C_DARK)
	_bx(m, "paint", 0.0, 0.06, 0.0, s.x, low_h - 0.06, s.y, col)
	_bx(m, "paint", 0.0, low_h, 0.0, s.x + 0.03, 0.03, s.y + 0.02, _shade(col, 1.2))
	var doors := maxi(2, int(round(s.x / 0.5)))
	for i in range(1, doors):
		var gx := -s.x * 0.5 + s.x * float(i) / float(doors)
		_bx(m, "dark", gx, 0.08, fz - 0.002, 0.006, low_h - 0.12, 0.006, C_DARK)
	for i in doors:
		var hx := -s.x * 0.5 + s.x * (float(i) + 0.5) / float(doors)
		_bx(m, "metal", hx, low_h * 0.7, fz + 0.008, 0.02, 0.1, 0.02, C_METAL)
	# the top: back, sides, shelves with dishes, a cornice
	var ud := s.y * 0.62
	var uz := -s.y * 0.5 + ud * 0.5
	var uh := s.z - low_h - 0.03
	var y0 := low_h + 0.03
	_bx(m, "paint", 0.0, y0, -s.y * 0.5 + 0.015, s.x, uh, 0.03, _shade(col, 0.85))
	_bx(m, "paint", -s.x * 0.5 + 0.02, y0, uz, 0.04, uh, ud, col)
	_bx(m, "paint", s.x * 0.5 - 0.02, y0, uz, 0.04, uh, ud, col)
	_bx(m, "paint", 0.0, s.z - 0.05, uz, s.x + 0.05, 0.05, ud + 0.04, _shade(col, 1.15))
	var shelves := clampi(int(round(uh / 0.36)), 2, 4)
	for k in shelves:
		var y := y0 + 0.14 + (uh - 0.2) * float(k) / float(shelves)
		_bx(m, "paint", 0.0, y, uz, s.x - 0.08, 0.025, ud - 0.03, _shade(col, 1.1))
		var n := maxi(2, int(s.x / 0.3))
		for j in n:
			var x := -s.x * 0.5 + 0.12 + (s.x - 0.24) * (float(j) + 0.5) / float(n)
			var tall := 0.16 if (j + k) % 2 == 0 else 0.08
			_bx(m, "ceramic", x, y + 0.025, uz - 0.02, 0.16, tall, 0.04 if tall > 0.1 else 0.16,
				Color(0.92, 0.91, 0.88) if (j + k) % 3 != 0 else Color(0.62, 0.72, 0.80))


const C_TOP := Color(0.74, 0.72, 0.68)
const DOOR_M := 0.45           ## a cupboard door is about this wide

## A framed door on the plane z = `z` (front +Z): a raised rim round a flat middle, a bar handle.
static func _door(m: HouseMesh, x: float, y: float, z: float, w: float, h: float, col: Color, hx: float, hy: float) -> void:
	var rim := 0.055
	_bx(m, "paint", x, y, z + 0.006, w, h, 0.012, _shade(col, 0.92))
	_bx(m, "paint", x - w * 0.5 + rim * 0.5, y, z + 0.016, rim, h, 0.012, col)
	_bx(m, "paint", x + w * 0.5 - rim * 0.5, y, z + 0.016, rim, h, 0.012, col)
	_bx(m, "paint", x, y, z + 0.016, w - rim * 2.0, rim, 0.012, col)
	_bx(m, "paint", x, y + h - rim, z + 0.016, w - rim * 2.0, rim, 0.012, col)
	_bx(m, "metal", hx, hy, z + 0.032, 0.012, 0.12, 0.02, C_METAL)


## The side of door `i` its handle is on: doors open in pairs, a single one by its right.
static func _handle_x(i: int, doors: int, x: float, w: float) -> float:
	var right := i % 2 == 0
	if doors % 2 == 1 and i == doors - 1:
		right = false if doors > 1 else true
	return x + (w * 0.5 - 0.035) * (1.0 if right else -1.0)


## A counter on cupboards (front +Z): a kick board, a drawer over a door in every bay.
static func _base_cabinet(m: HouseMesh, s: Vector3, col: Color) -> void:
	var top_t := 0.04
	var kick := 0.1
	var bd := s.y - 0.05
	var bz := -0.025
	var fz := bz + bd * 0.5
	_bx(m, "dark", 0.0, 0.0, bz - 0.03, s.x, kick, bd - 0.06, C_DARK)
	_bx(m, "paint", 0.0, kick, bz, s.x, s.z - top_t - kick, bd, _shade(col, 0.6))
	_bx(m, "ceramic", 0.0, s.z - top_t, 0.0, s.x + 0.01, top_t, s.y, C_TOP)
	var n := maxi(1, int(round(s.x / DOOR_M)))
	var bay := s.x / float(n)
	var dh := 0.15
	var y1 := s.z - top_t - 0.012
	for i in n:
		var x := -s.x * 0.5 + bay * (float(i) + 0.5)
		var w := bay - 0.008
		_bx(m, "paint", x, y1 - dh, fz + 0.011, w, dh, 0.022, col)
		_bx(m, "metal", x, y1 - dh * 0.5 - 0.006, fz + 0.032, minf(0.13, w * 0.5), 0.012, 0.02, C_METAL)
		var h := y1 - dh - 0.008 - kick
		_door(m, x, kick, fz, w, h, col, _handle_x(i, n, x, w), kick + h - 0.19)


## Cupboards on the wall from `y0` up to the piece's height (front +Z), nothing under them.
static func _wall_cabinet(m: HouseMesh, s: Vector3, col: Color, y0: float) -> void:
	var bd := s.y - 0.025
	var bz := -0.0125
	var h := s.z - y0
	_bx(m, "paint", 0.0, y0, bz, s.x, h, bd, _shade(col, 0.6))
	var n := maxi(1, int(round(s.x / DOOR_M)))
	var bay := s.x / float(n)
	for i in n:
		var x := -s.x * 0.5 + bay * (float(i) + 0.5)
		var w := bay - 0.008
		_door(m, x, y0 + 0.004, bz + bd * 0.5, w, h - 0.008, col, _handle_x(i, n, x, w), y0 + 0.06)


# --- living room ---------------------------------------------------------------------

static func _sofa(m: HouseMesh, s: Vector3, col: Color, seats: int, single: bool) -> Array:
	var seat_h := s.z * 0.52
	var arm_w := 0.14 if single else minf(0.2, s.x * 0.1)
	var back_d := minf(0.22, s.y * 0.28)
	var hd := s.y * 0.5
	var inner_w := s.x - 2.0 * arm_w
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			_bx(m, "dark", sx * (s.x * 0.5 - 0.06), 0.0, sz * (hd - 0.06), 0.05, 0.08, 0.05, C_DARK)
	_bx(m, "fabric", 0.0, 0.08, 0.0, s.x, seat_h - 0.08 - 0.14, s.y, col)
	_bx(m, "fabric", 0.0, 0.08, -hd + back_d * 0.5, s.x, s.z - 0.08, back_d, col)
	for sx2: float in [-1.0, 1.0]:
		_bx(m, "fabric", sx2 * (s.x * 0.5 - arm_w * 0.5), 0.08, 0.0, arm_w, seat_h + 0.12 - 0.08, s.y, _shade(col, 0.95))
	var n := maxi(seats, 1)
	var cw := inner_w / float(n)
	var spots: Array = []
	for i in n:
		var cx := -inner_w * 0.5 + cw * (float(i) + 0.5)
		_bx(m, "fabric", cx, seat_h - 0.14, back_d * 0.5, cw - 0.015, 0.14, s.y - back_d - 0.01, _shade(col, 1.06))
		_bx(m, "fabric", cx, seat_h, -hd + back_d + 0.07, cw - 0.03, s.z - seat_h - 0.04, 0.14, _shade(col, 1.03))
		spots.append(_spot(Vector3(cx, seat_h, back_d * 0.5 + 0.05), NpcSeatPose.KIND_SIT))
	return spots


static func _table(m: HouseMesh, s: Vector3, col: Color) -> void:
	var top := 0.04 if s.z > 0.5 else 0.05
	var leg := 0.06 if s.z > 0.5 else 0.07
	_bx(m, "wood", 0.0, s.z - top, 0.0, s.x, top, s.y, col)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			_bx(m, "wood", sx * (s.x * 0.5 - leg), 0.0, sz * (s.y * 0.5 - leg), leg, s.z - top, leg, _shade(col, 0.9))
	if s.z < 0.5:
		_bx(m, "wood", 0.0, 0.1, 0.0, s.x - leg * 2.0, 0.02, s.y - leg * 2.0, _shade(col, 0.9))


static func _chair(m: HouseMesh, s: Vector3, col: Color) -> Array:
	var seat_h := s.z * 0.5
	var hd := s.y * 0.5
	var leg := 0.035
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var lh := s.z if sz < 0.0 else seat_h - 0.03
			_bx(m, "wood", sx * (s.x * 0.5 - leg), 0.0, sz * (hd - leg), leg, lh, leg, col)
	_bx(m, "wood", 0.0, seat_h - 0.03, 0.0, s.x, 0.03, s.y, col)
	for k in 3:
		_bx(m, "wood", 0.0, seat_h + 0.12 + float(k) * (s.z - seat_h - 0.18) / 2.0, -hd + leg, s.x - leg * 2.0, 0.05, 0.02, col)
	return [_spot(Vector3(0.0, seat_h, 0.04), NpcSeatPose.KIND_SIT)]


static func _office_chair(m: HouseMesh, s: Vector3, col: Color) -> Array:
	var seat_h := s.z * 0.48
	var r := s.x * 0.45
	for k in 5:
		var a := TAU * float(k) / 5.0
		var tip := Vector3(cos(a) * r, 0.06, sin(a) * r)
		_rod(m, "dark", Vector3(0.0, 0.08, 0.0), tip, 0.035, C_DARK)
		_cyl(m, "dark", tip.x, tip.z, 0.0, 0.05, 0.025, C_DARK, 8)
	_rod(m, "metal", Vector3(0.0, 0.08, 0.0), Vector3(0.0, seat_h - 0.07, 0.0), 0.05, C_METAL)
	_bx(m, "fabric", 0.0, seat_h - 0.08, 0.02, s.x * 0.85, 0.08, s.y * 0.8, col)
	m.obox("fabric", Transform3D(Basis(Vector3.RIGHT, -0.12), Vector3(0.0, seat_h + (s.z - seat_h) * 0.55, -s.y * 0.36)),
		Vector3(s.x * 0.8, s.z - seat_h - 0.08, 0.07), col)
	_rod(m, "dark", Vector3(0.0, seat_h - 0.05, -s.y * 0.3), Vector3(0.0, seat_h + 0.1, -s.y * 0.36), 0.04, C_DARK)
	return [_spot(Vector3(0.0, seat_h, 0.04), NpcSeatPose.KIND_SIT)]


static func _desk(m: HouseMesh, s: Vector3, col: Color) -> void:
	var top := 0.035
	_bx(m, "wood", 0.0, s.z - top, 0.0, s.x, top, s.y, col)
	var bw := minf(0.42, s.x * 0.35)
	_bx(m, "wood", s.x * 0.5 - bw * 0.5 - 0.02, 0.0, 0.0, bw, s.z - top, s.y - 0.06, _shade(col, 0.92))
	for r in range(1, 3):
		var y := (s.z - top) * float(r) / 3.0
		_bx(m, "dark", s.x * 0.5 - bw * 0.5 - 0.02, y - 0.003, s.y * 0.5 - 0.03, bw - 0.02, 0.006, 0.006, C_DARK)
	for r in 3:
		var yc := (s.z - top) * (float(r) + 0.6) / 3.0
		_bx(m, "metal", s.x * 0.5 - bw * 0.5 - 0.02, yc, s.y * 0.5 - 0.022, 0.12, 0.02, 0.02, C_METAL)
	_bx(m, "wood", -s.x * 0.5 + 0.03, 0.0, 0.0, 0.04, s.z - top, s.y - 0.06, _shade(col, 0.92))
	_bx(m, "wood", 0.0, s.z * 0.45, -s.y * 0.5 + 0.04, s.x - bw - 0.06, s.z * 0.4, 0.02, _shade(col, 0.92))


static func _tv(m: HouseMesh, s: Vector3, col: Color) -> void:
	_bx(m, "paint", 0.0, 0.05, 0.0, s.x, s.z - 0.05, s.y, col)
	_bx(m, "dark", 0.0, 0.0, 0.0, s.x - 0.06, 0.05, s.y - 0.06, C_DARK)
	var doors := maxi(2, int(round(s.x / 0.5)))
	for i in range(1, doors):
		var gx := -s.x * 0.5 + s.x * float(i) / float(doors)
		_bx(m, "dark", gx, 0.08, s.y * 0.5 - 0.002, 0.006, s.z - 0.12, 0.006, C_DARK)
	var tw := s.x * 0.8
	var th := tw * 9.0 / 16.0
	_bx(m, "dark", 0.0, s.z, -s.y * 0.15, 0.25, 0.03, 0.18, C_DARK)
	_bx(m, "dark", 0.0, s.z + 0.03, -s.y * 0.15, 0.05, 0.08, 0.04, C_DARK)
	_bx(m, "dark", 0.0, s.z + 0.08, -s.y * 0.15, tw, th, 0.04, Color(0.06, 0.06, 0.07))
	m.quad("mirror", Vector3(-tw * 0.48, s.z + 0.1, -s.y * 0.15 + 0.021), Vector3(tw * 0.48, s.z + 0.1, -s.y * 0.15 + 0.021),
		Vector3(tw * 0.48, s.z + 0.06 + th, -s.y * 0.15 + 0.021), Vector3(-tw * 0.48, s.z + 0.06 + th, -s.y * 0.15 + 0.021),
		Vector3.BACK, Color(0.08, 0.1, 0.12))


## Book colours, picked by a hash of the shelf and the slot, so a shelf always
## shows the same books.
const BOOKS := [Color(0.55, 0.15, 0.13), Color(0.16, 0.28, 0.45), Color(0.78, 0.70, 0.52),
	Color(0.22, 0.38, 0.25), Color(0.30, 0.22, 0.30), Color(0.85, 0.82, 0.76), Color(0.12, 0.12, 0.14)]


static func _bookshelf(m: HouseMesh, s: Vector3, col: Color) -> void:
	var t := 0.02
	var hd := s.y * 0.5
	_bx(m, "wood", -s.x * 0.5 + t * 0.5, 0.0, 0.0, t, s.z, s.y, col)
	_bx(m, "wood", s.x * 0.5 - t * 0.5, 0.0, 0.0, t, s.z, s.y, col)
	_bx(m, "wood", 0.0, s.z - t, 0.0, s.x, t, s.y, col)
	_bx(m, "wood", 0.0, 0.0, 0.0, s.x, 0.06, s.y, col)
	_bx(m, "wood", 0.0, 0.0, -hd + 0.005, s.x, s.z, 0.01, _shade(col, 0.8))
	var shelves := maxi(1, int(round((s.z - 0.06) / 0.34)))
	var gap := (s.z - 0.06 - t) / float(shelves)
	for k in shelves:
		var y := 0.06 + gap * float(k)
		if k > 0:
			_bx(m, "wood", 0.0, y - t, 0.0, s.x - 2.0 * t, t, s.y - 0.01, col)
		var x := -s.x * 0.5 + t + 0.01
		var slot := 0
		while x < s.x * 0.5 - t - 0.05:
			var hsh := absi(hash([k, slot]))
			var bw := 0.025 + float(hsh % 23) * 0.002
			var bh := gap * (0.6 + float((hsh / 23) % 30) * 0.01)
			if (hsh / 7) % 9 == 0:
				x += 0.05
				slot += 1
				continue
			_bx(m, "books", x + bw * 0.5, y, 0.0, bw, minf(bh, gap - 0.03), s.y * 0.75, BOOKS[hsh % BOOKS.size()])
			x += bw + 0.002
			slot += 1


static func _rack(m: HouseMesh, s: Vector3, col: Color) -> void:
	var post := 0.035
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			_bx(m, "metal", sx * (s.x * 0.5 - post * 0.5), 0.0, sz * (s.y * 0.5 - post * 0.5), post, s.z, post, col)
	var shelves := maxi(2, int(round(s.z / 0.45)))
	for k in shelves:
		var y := 0.1 + (s.z - 0.12) * float(k) / float(shelves - 1)
		_bx(m, "metal", 0.0, y, 0.0, s.x, 0.025, s.y, _shade(col, 0.95))
		if k == shelves - 1:
			continue
		var x := -s.x * 0.5 + 0.05
		var slot := 0
		while x < s.x * 0.5 - 0.3:
			var hsh := absi(hash(["rack", k, slot]))
			var bw := 0.25 + float(hsh % 15) * 0.012
			var bh := minf(0.18 + float((hsh / 15) % 10) * 0.02, s.z / float(shelves) - 0.06)
			if hsh % 5 != 0:
				_bx(m, "paint", x + bw * 0.5, y + 0.025, 0.0, bw, bh, s.y * 0.8, Color(0.66, 0.52, 0.36))
			x += bw + 0.03
			slot += 1


static func _rug(m: HouseMesh, s: Vector3, col: Color) -> void:
	_bx(m, "fabric", 0.0, 0.0, 0.0, s.x, s.z, s.y, _shade(col, 0.78))
	_bx(m, "fabric", 0.0, s.z, 0.0, s.x - 0.16, 0.001, s.y - 0.16, col)


static func _lamp(m: HouseMesh, s: Vector3, col: Color) -> void:
	_cyl(m, "metal", 0.0, 0.0, 0.0, 0.025, s.x * 0.42, C_DARK, 16)
	_rod(m, "metal", Vector3(0.0, 0.025, 0.0), Vector3(0.0, s.z - 0.25, 0.0), 0.02, C_METAL)
	_ring(m, "fabric", 0.0, 0.0, s.z - 0.32, s.z, s.x * 0.5, s.y * 0.5, s.x * 0.36, s.y * 0.36, col, 18, false, false)
