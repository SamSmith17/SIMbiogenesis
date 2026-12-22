class_name HouseBackupMesh
extends RefCounted

## What a house's backup generator looks like (F-061 P3a, look only): its concrete pad,
## the generator on it (a portable on its tube frame and wheels, or a standby unit in
## its enclosure) and, for a portable, the cord lying on the ground to the inlet. In the
## house's plan frame (metres, y over the lower floor). Ground heights come from what the
## designer stored (HouseBackupParts.seat_ground), so it draws the same in the studio as
## in the world. Pure: a HouseMesh.

const SURFACES := ["pad", "frame", "body", "dark", "cord"]

const COL_PAD := Color(0.66, 0.65, 0.62)
const COL_FRAME := Color(0.16, 0.16, 0.17)
const COL_TANK := Color(0.78, 0.22, 0.12)
const COL_ENGINE := Color(0.32, 0.33, 0.34)
const COL_PANEL := Color(0.10, 0.10, 0.11)
const COL_TYRE := Color(0.07, 0.07, 0.07)
const COL_ENCLOSURE := Color(0.79, 0.77, 0.71)
const COL_LOUVRE := Color(0.55, 0.54, 0.50)
const COL_CORD := Color(0.07, 0.07, 0.075)
const COL_PLUG := Color(0.10, 0.10, 0.10)
const COL_COLLAR := Color(0.85, 0.65, 0.12)
const CORD_R := 0.011           ## a 10/4 SJ cord is about 22 mm across
const FRAME_T := 0.025


## The whole of it, or an empty HouseMesh when no generator is placed.
static func build(doc: Dictionary) -> HouseMesh:
	var m := HouseMesh.new()
	var svc := HouseBackupParts.of(doc)
	var g: Dictionary = svc["generator"]
	if not bool(g["placed"]):
		return m
	var gfn := HouseBackupParts.stored_ground_fn(doc)
	var top := _pad(m, svc, gfn)
	var c2 := HouseBackupParts.gen_pos(svc)
	var a := deg_to_rad(HouseBackupParts.gen_yaw(svc))
	var bx := Vector3(cos(a), 0.0, sin(a))
	var bz := Vector3(-sin(a), 0.0, cos(a))
	var basis := Basis(bx, Vector3.UP, bz)
	var size := HouseBackupParts.gen_size(svc)
	var foot := Vector3(c2.x, top, c2.y)
	if str(g["mount"]) == "standby":
		_standby(m, basis, foot, size)
	else:
		_portable(m, basis, foot, size)
		var cd := HouseBackupParts.cord(doc, gfn)
		if bool(cd.get("ok", false)):
			_cord(m, cd["points"] as Array)
	return m


## A level pad, its top at the ground under its middle plus its thickness; its sides run
## down past the lowest corner. Returns the top's height.
static func _pad(m: HouseMesh, svc: Dictionary, gfn: Callable) -> float:
	var pad: Dictionary = svc["pad"]
	var poly := HouseBackupParts.pad_poly(svc)
	var mid := float(gfn.call(HouseBackupParts.gen_pos(svc)))
	var lo := mid
	for q in poly:
		lo = minf(lo, float(gfn.call(q)))
	var t := float((pad["size_m"] as Array)[2])
	var top := mid + t
	if bool(pad.get("placed", false)):
		m.prism("pad", poly, lo - 0.04, top, COL_PAD, false)
	return top


## An open-frame portable: tube cradle, fuel tank on top, engine at one end, the
## alternator at the other, the control panel and outlets facing +z (the house), two
## wheels and two feet.
static func _portable(m: HouseMesh, b: Basis, foot: Vector3, s: Vector3) -> void:
	var hx := s.x * 0.5
	var hz := s.z * 0.5
	var y0 := 0.06
	var y1 := s.y - 0.02
	var at := func(x: float, y: float, z: float) -> Vector3: return foot + b * Vector3(x, y, z)
	# the cradle: two rectangles, front and back, joined across
	for z in [-hz + FRAME_T, hz - FRAME_T]:
		var p0: Vector3 = at.call(-hx, y0, z)
		var p1: Vector3 = at.call(hx, y0, z)
		var p2: Vector3 = at.call(hx, y1, z)
		var p3: Vector3 = at.call(-hx, y1, z)
		m.bar("frame", p0, p1, FRAME_T, FRAME_T, COL_FRAME)
		m.bar("frame", p1, p2, FRAME_T, FRAME_T, COL_FRAME)
		m.bar("frame", p2, p3, FRAME_T, FRAME_T, COL_FRAME)
		m.bar("frame", p3, p0, FRAME_T, FRAME_T, COL_FRAME)
	for x in [-hx, hx]:
		for y in [y0, y1]:
			m.bar("frame", at.call(x, y, -hz + FRAME_T), at.call(x, y, hz - FRAME_T), FRAME_T, FRAME_T, COL_FRAME)
	# the tank, the engine, the alternator
	m.obox("body", Transform3D(b, at.call(0.0, y1 - 0.06, 0.0)), Vector3(s.x * 0.62, 0.14, s.z * 0.62), COL_TANK)
	m.obox("body", Transform3D(b, at.call(0.0, y1 + 0.02, 0.0)), Vector3(0.07, 0.03, 0.07), COL_FRAME)
	m.obox("dark", Transform3D(b, at.call(-hx * 0.42, y0 + 0.15, 0.0)), Vector3(s.x * 0.36, 0.22, s.z * 0.55), COL_ENGINE)
	m.obox("dark", Transform3D(b, at.call(hx * 0.45, y0 + 0.13, 0.0)), Vector3(s.x * 0.30, 0.2, s.z * 0.46), COL_ENGINE.darkened(0.2))
	m.obox("dark", Transform3D(b, at.call(hx * 0.18, y0 + 0.16, hz - 0.04)), Vector3(s.x * 0.42, 0.2, 0.02), COL_PANEL)
	for i in 3:
		m.obox("frame", Transform3D(b, at.call(hx * 0.02 + float(i) * 0.07, y0 + 0.16, hz - 0.028)),
			Vector3(0.04, 0.04, 0.008), Color(0.78, 0.78, 0.76))
	# the fuel cap and gauge on the tank, the muffler behind the engine, the pull-start grip
	HouseFixtures.cylinder(m, "frame", at.call(-s.x * 0.12, y1 + 0.01, -s.z * 0.12), b.y, b.x, 0.03, 0.03, COL_FRAME)
	HouseFixtures.cylinder(m, "frame", at.call(s.x * 0.14, y1 + 0.01, -s.z * 0.1), b.y, b.x, 0.022, 0.012,
		Color(0.85, 0.85, 0.82))
	HouseFixtures.cylinder(m, "frame", at.call(-hx * 0.42, y0 + 0.2, -hz + 0.06), b.x, b.z, 0.045, s.x * 0.3,
		Color(0.32, 0.32, 0.33))
	m.obox("dark", Transform3D(b, at.call(-hx * 0.42, y0 + 0.2, -hz + 0.015)), Vector3(0.05, 0.05, 0.01), Color(0.05, 0.05, 0.05))
	m.obox("dark", Transform3D(b, at.call(-hx + 0.02, y0 + 0.24, hz * 0.2)), Vector3(0.03, 0.025, 0.07), COL_TYRE)
	# the handle at the wheel end, to tip it onto its wheels and roll it
	for z in [-hz + FRAME_T, hz - FRAME_T]:
		m.bar("frame", at.call(hx, y1, z), at.call(hx + 0.16, y1 + 0.05, z), FRAME_T * 0.8, FRAME_T * 0.8, COL_FRAME)
	m.bar("frame", at.call(hx + 0.16, y1 + 0.05, -hz + FRAME_T), at.call(hx + 0.16, y1 + 0.05, hz - FRAME_T),
		FRAME_T, FRAME_T, COL_TYRE)
	# wheels at the alternator end, feet at the engine end
	for z in [-hz - 0.03, hz + 0.03]:
		var wc: Vector3 = at.call(hx * 0.7, 0.09, z)
		HouseFixtures.cylinder(m, "dark", wc - b.z * 0.03 * signf(z), b.z * signf(z), b.x, 0.09, 0.06, COL_TYRE)
	for z in [-hz + 0.05, hz - 0.05]:
		m.obox("frame", Transform3D(b, at.call(-hx * 0.85, 0.03, z)), Vector3(0.05, 0.06, 0.05), COL_FRAME)


## A standby unit: an enclosure on the pad, louvres along its sides, a sloped lid.
static func _standby(m: HouseMesh, b: Basis, foot: Vector3, s: Vector3) -> void:
	var at := func(x: float, y: float, z: float) -> Vector3: return foot + b * Vector3(x, y, z)
	var body_h := s.y - 0.08
	m.obox("body", Transform3D(b, at.call(0.0, body_h * 0.5, 0.0)), Vector3(s.x, body_h, s.z), COL_ENCLOSURE)
	m.obox("body", Transform3D(b.rotated(b.x, 0.08), at.call(0.0, body_h + 0.04, 0.0)),
		Vector3(s.x + 0.03, 0.05, s.z + 0.05), COL_ENCLOSURE.lightened(0.06))
	for side in [-1.0, 1.0]:
		for i in 7:
			var y := 0.12 + float(i) * (body_h - 0.24) / 6.0
			m.obox("dark", Transform3D(b, at.call(s.x * 0.15, y, side * (s.z * 0.5 + 0.003))),
				Vector3(s.x * 0.5, 0.012, 0.006), COL_LOUVRE)
	m.obox("dark", Transform3D(b, at.call(-s.x * 0.38, body_h * 0.55, s.z * 0.5 + 0.004)), Vector3(0.16, 0.12, 0.008), COL_PANEL)
	# a base rail round the foot, the lid's latch, and the exhaust grille at the end
	m.obox("dark", Transform3D(b, at.call(0.0, 0.03, 0.0)), Vector3(s.x + 0.02, 0.06, s.z + 0.02), COL_LOUVRE)
	m.obox("frame", Transform3D(b, at.call(s.x * 0.42, body_h - 0.05, s.z * 0.5 + 0.006)), Vector3(0.05, 0.03, 0.01), COL_FRAME)
	for i in 5:
		m.obox("dark", Transform3D(b, at.call(s.x * 0.5 + 0.003, 0.2 + float(i) * 0.08, 0.0)),
			Vector3(0.006, 0.02, s.z * 0.55), COL_LOUVRE)


## The cord along its points: a round black 4-wire cord, a molded twist-lock plug where it
## leaves the generator's outlet and a molded connector on the inlet, each with its strain
## relief. Only the round tube between: 8 sides, the bends closed by the overlap.
static func _cord(m: HouseMesh, pts: Array) -> void:
	for i in range(1, pts.size()):
		var a: Vector3 = pts[i - 1]
		var c: Vector3 = pts[i]
		if a.distance_to(c) < 1e-4:
			continue
		var d := (c - a).normalized()
		var side := Vector3.UP.cross(d)
		if side.length_squared() < 1e-6:
			side = Vector3.RIGHT
		HouseFixtures.cylinder(m, "cord", a - d * CORD_R, d, side, CORD_R, a.distance_to(c) + CORD_R * 2.0, COL_CORD)
	if pts.size() >= 2:
		_molded_end(m, pts[0], pts[1])
		_molded_end(m, pts[pts.size() - 1], pts[pts.size() - 2])


## A molded end at `tip`, the cord leaving it toward `toward`: the body with its collar and
## a tapered strain relief.
static func _molded_end(m: HouseMesh, tip: Vector3, toward: Vector3) -> void:
	var d := (toward - tip).normalized()
	var side := Vector3.UP.cross(d)
	if side.length_squared() < 1e-6:
		side = Vector3.RIGHT
	HouseFixtures.cylinder(m, "cord", tip, d, side, 0.028, 0.075, COL_PLUG)
	HouseFixtures.cylinder(m, "cord", tip + d * 0.004, d, side, 0.031, 0.012, COL_COLLAR)
	HouseFixtures.cylinder(m, "cord", tip + d * 0.075, d, side, 0.018, 0.04, COL_PLUG)
	HouseFixtures.cylinder(m, "cord", tip + d * 0.115, d, side, 0.014, 0.03, COL_PLUG)
