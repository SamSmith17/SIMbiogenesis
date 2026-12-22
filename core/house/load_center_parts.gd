class_name LoadCenterParts
extends RefCounted

## The parts of a house panel as built (F-061 P2a), drawn from its LoadCenter record.
## Pure: HouseMesh surfaces and transforms, all in LoadCenter's face frame (metres,
## origin at the middle of the box's front, x right as you face it, y up, z toward you).
## LoadCenterNode turns them into nodes.
##
## What is drawn: the back box (tub), the two bus bars and their stabs, a neutral bar
## and a ground bar, the main lugs and the main breaker, every branch breaker's body,
## the dead front (the inner cover) with a slot for each breaker and a filler plate on
## each empty space, and the door with its latch and directory card. The handles are
## their own parts (`handle_xf`) so a breaker can be switched without remaking the mesh.
##
## Handles move across the column: ON toward the box's side, OFF toward the middle,
## TRIPPED half way (as on a Homeline or most US plug-on breakers).
## Every size not taken from LoadCenter is an estimate.

const STEEL_T := 0.0012            ## sheet steel
const DEADFRONT_Z := 0.002         ## the dead front's face, just proud of the box front
const DOOR_GAP := 0.006            ## door to dead front
const BREAKER_DEPTH := 0.060       ## a breaker's body, front to back
const HANDLE_W := 0.011
const HANDLE_D := 0.014            ## how far a handle stands out of the slot
const HANDLE_TILT := deg_to_rad(28.0)
const SLOT_PAD := 0.002            ## the slot's clearance round a breaker's face
const BUS_W := 0.012
const MAIN_W := 0.10               ## the main breaker's width
const BUS_Z := -0.070
const BAR_W := 0.012               ## a neutral / ground bar
const DOOR_OPEN_DEG := 105.0
const CARD_W := 0.30               ## the directory card's widest
const CARD_ROW_H := 0.019          ## a directory card line (readable at an arm's length)
const CARD_TEXT_H := 0.0115        ## its text, at most
const CARD_TEXT_MIN := 0.0072      ## and at least: a longer name is cut short with "…"
const FACE_SHARE := 0.40           ## the breaker's raised face, a share of its length
const FACE_STEP := 0.012           ## how far the body's shoulders sit behind the face
const WIRE_T := 0.0034             ## a conductor
const SHEATH_W := 0.0085           ## an NM cable's sheath, flat side
const SHEATH_T := 0.0048
const STRIP_M := 0.045             ## the sheath ends this far above the breaker's row

const SURFACES := ["tub", "copper", "breaker", "deadfront", "filler", "door", "card", "wire"]

const COL_STEEL := Color(0.74, 0.75, 0.76)
const COL_TUB := Color(0.58, 0.60, 0.62)
const COL_COPPER := Color(0.78, 0.47, 0.28)
const COL_TIN := Color(0.80, 0.80, 0.78)
const COL_BREAKER := Color(0.12, 0.12, 0.13)
const COL_FACE := Color(0.10, 0.10, 0.11)
const COL_TEST := Color(0.92, 0.90, 0.80)     ## a GFCI / AFCI breaker's test button
const COL_HOT := Color(0.06, 0.06, 0.06)
const COL_HOT2 := Color(0.72, 0.10, 0.08)      ## the second hot of a 240 V circuit
const COL_NEUTRAL := Color(0.90, 0.90, 0.88)
const COL_RULE := Color(0.72, 0.74, 0.80)
const COL_FILLER := Color(0.68, 0.69, 0.71)
const COL_CARD := Color(0.95, 0.94, 0.88)
const COL_HANDLE := Color(0.06, 0.06, 0.07)


## The box, the bars, the breakers' bodies, the dead front and its fillers.
## opts: {inside: true = leave the dead front off (the "Show inside" view)}.
static func static_mesh(lc: Dictionary, opts: Dictionary = {}) -> HouseMesh:
	var m := HouseMesh.new()
	var bx := LoadCenter.box_size(lc)
	var w := bx.x
	var h := bx.y
	var d := bx.z
	# The tub, open at the front: back, sides, top and bottom, inside faces toward the room.
	m.box("tub", Vector3(0.0, 0.0, -d + STEEL_T * 0.5), Vector3(w, h, STEEL_T), COL_TUB)
	for sx in [-1.0, 1.0]:
		m.box("tub", Vector3(sx * (w - STEEL_T) * 0.5, 0.0, -d * 0.5), Vector3(STEEL_T, h, d), COL_TUB)
	for sy in [-1.0, 1.0]:
		m.box("tub", Vector3(0.0, sy * (h - STEEL_T) * 0.5, -d * 0.5), Vector3(w, STEEL_T, d), COL_TUB)
	# The bus: two bars down the middle, a stab to each row on the bar of its leg.
	var top := LoadCenter.rows_top(lc)
	var rows := int(ceili(float(int(lc.get("spaces", 20))) / 2.0))
	var bottom := top - float(rows) * LoadCenter.PITCH_M
	var bus_h := top - bottom + 0.03
	var bus_c := (top + bottom) * 0.5
	for sx in [-1.0, 1.0]:
		m.box("copper", Vector3(sx * BUS_W * 0.6, bus_c, BUS_Z), Vector3(BUS_W, bus_h, 0.004), COL_COPPER)
	for r in rows:
		var leg_x := -BUS_W * 0.6 if r % 2 == 0 else BUS_W * 0.6
		var y := top - (float(r) + 0.5) * LoadCenter.PITCH_M
		m.box("copper", Vector3(leg_x, y, BUS_Z + 0.006), Vector3(BUS_W * 2.4, 0.008, 0.008), COL_COPPER)
	# Neutral bar down the left gutter, ground bar down the right (tinned).
	var gx := w * 0.5 - 0.030
	for sx in [-1.0, 1.0]:
		var col := COL_TIN
		m.box("copper", Vector3(sx * gx, bus_c, -d + 0.020), Vector3(BAR_W, bus_h * 0.8, 0.010), col)
		var n_screws := int(bus_h * 0.8 / 0.012)
		for k in n_screws:
			var yy := bus_c - bus_h * 0.4 + (float(k) + 0.5) * 0.012
			m.box("copper", Vector3(sx * gx, yy, -d + 0.027), Vector3(0.006, 0.005, 0.004), COL_TIN.darkened(0.2))
	# Main lugs and the main breaker (2-pole, across the bus at the top).
	var main_y := top + LoadCenter.MAIN_GAP_M + LoadCenter.MAIN_H_M * 0.5
	m.box("copper", Vector3(0.0, main_y + LoadCenter.MAIN_H_M * 0.5 + 0.015, LoadCenter.TERMINAL_Z_M), Vector3(0.05, 0.018, 0.02), COL_TIN)
	m.box("breaker", Vector3(0.0, main_y, -BREAKER_DEPTH * 0.5), Vector3(MAIN_W, LoadCenter.MAIN_H_M * 0.92, BREAKER_DEPTH), COL_BREAKER)
	# its handle, thrown on (up), a tie bar across both poles
	m.obox("breaker", Transform3D(Basis(Vector3.RIGHT, -HANDLE_TILT), Vector3(0.0, main_y + 0.008, DEADFRONT_Z + 0.004)),
		Vector3(MAIN_W * 0.6, 0.012, HANDLE_D * 1.2), COL_HANDLE)
	# The breakers' bodies.
	for b: Dictionary in lc.get("breakers", []):
		_breaker(m, lc, b)
	if bool(opts.get("inside", false)):
		_wires(m, lc)
	else:
		_deadfront(m, lc)
	return m


## A plug-on breaker: the body's shoulders, the raised face that shows through the dead
## front's slot, the clip onto its stab at the bus end, the load screw at the outer end,
## and a test button on a GFCI / AFCI breaker. Sizes are estimates of a typical 1" breaker.
static func _breaker(m: HouseMesh, lc: Dictionary, b: Dictionary) -> void:
	var ps := LoadCenter.space_pose(lc, int(b["space"]), int(b.get("poles", 1)), str(b.get("half", "")))
	var c: Vector2 = ps["centre"]
	var sz: Vector2 = ps["size"]
	var sgn := -1.0 if str(ps["side"]) == "left" else 1.0
	var hgt := sz.y - 0.0008
	var face_l := sz.x * FACE_SHARE
	m.box("breaker", Vector3(c.x, c.y, -BREAKER_DEPTH * 0.5 - FACE_STEP * 0.5), Vector3(sz.x, hgt, BREAKER_DEPTH - FACE_STEP), COL_BREAKER)
	m.box("breaker", Vector3(c.x, c.y, -FACE_STEP * 0.5), Vector3(face_l, hgt, FACE_STEP), COL_FACE)
	# the clip that grips the stab, at the bus end
	var inner_x := sgn * LoadCenter.BUS_HALF_M
	m.box("copper", Vector3(inner_x + sgn * 0.004, c.y, BUS_Z + 0.010), Vector3(0.008, minf(hgt, 0.014), 0.010), COL_TIN)
	# the load screw at the outer end, its head facing out
	var t := LoadCenter.terminal(lc, b)
	m.box("copper", Vector3(t.x, t.y, -FACE_STEP - 0.0015), Vector3(0.0065, minf(hgt * 0.6, 0.0065), 0.003), COL_TIN.darkened(0.1))
	if int(b.get("poles", 1)) == 2:
		m.box("copper", Vector3(t.x, t.y - LoadCenter.PITCH_M * 0.5, -FACE_STEP - 0.0015),
			Vector3(0.0065, 0.0065, 0.003), COL_TIN.darkened(0.1))
	var kind := str(b.get("kind", "std"))
	if kind in ["gfci", "afci", "dual"]:
		var tx := c.x + sgn * face_l * 0.30
		m.box("breaker", Vector3(tx, c.y, 0.0012), Vector3(0.006, minf(hgt * 0.45, 0.008), 0.0024), COL_TEST)


## The conductors inside the box, for the cover-off view. Each breaker's cable comes in
## through its own knockout in the top, down its line in the gutter (LoadCenter.landing:
## the same path the house's runs leave by), and loses its sheath STRIP_M above the row:
## the hot (and a 240 V circuit's red) to the breaker's screw, the white and the bare
## copper to the bar on that side (in a main panel the neutral and ground share it).
## Sheath colours follow the NM cable makers' convention: white 14 AWG, yellow 12,
## orange 10, black 8 and 6.
static func _wires(m: HouseMesh, lc: Dictionary) -> void:
	var bx := LoadCenter.box_size(lc)
	var top := bx.y * 0.5
	var d := bx.z
	var bar_x := bx.x * 0.5 - 0.030
	var bar_z := -d + 0.027
	var k := {"left": 0, "right": 0}
	for b: Dictionary in lc.get("breakers", []):
		if str(b.get("circuit", "")) == "" and str(b.get("role", "")) != "gen_in":
			continue
		var pth := LoadCenter.landing(lc, b)
		if pth.size() < 4:
			continue
		var ps := LoadCenter.space_pose(lc, int(b["space"]), int(b.get("poles", 1)), str(b.get("half", "")))
		var side := str(ps["side"])
		var sgn := -1.0 if side == "left" else 1.0
		var g: Vector3 = pth[2]                  # the cable's line in the gutter, at the row
		var strip := Vector3(g.x, g.y + STRIP_M, g.z)
		var kno := Vector3(g.x, top, g.z)
		var amps := float(b.get("amps", 15.0))
		var shc := sheath_color(amps)
		# the clamp in its knockout, the sheath down to where it is stripped
		m.box("copper", kno, Vector3(0.016, 0.006, 0.016), COL_TIN.darkened(0.25))
		m.bar("wire", Vector3(g.x, top + 0.02, g.z), strip, SHEATH_W, SHEATH_T, shc)
		# the hot(s) to the screw
		var t := LoadCenter.terminal(lc, b)
		var screw := Vector3(t.x, t.y, -FACE_STEP - 0.003)
		var two := int(b.get("poles", 1)) == 2
		var hots: Array = [[screw, COL_HOT, 0.0]]
		if two:
			hots.append([Vector3(t.x, t.y - LoadCenter.PITCH_M * 0.5, screw.z), COL_HOT2, 0.002])
		for hv: Array in hots:
			var to: Vector3 = hv[0]
			var o := float(hv[2])
			var a0 := strip + Vector3(-sgn * o, 0.0, 0.0)
			var a1 := Vector3(a0.x, to.y, a0.z)
			_wire(m, [a0, a1, Vector3(to.x, to.y, a1.z), to], hv[1] as Color)
		# white and bare to the bar on this side, a screw each
		var n := int(k[side])
		k[side] = n + 1
		var sy := strip.y - 0.006 - float(n % 18) * 0.012
		sy = clampf(sy, -top + 0.03, top - 0.03)
		var bxs := sgn * bar_x
		var base := strip + Vector3(sgn * 0.002, 0.0, 0.002)
		_wire(m, [base, Vector3(base.x, sy, base.z), Vector3(bxs, sy, base.z), Vector3(bxs, sy, bar_z)], COL_NEUTRAL)
		var gb := strip + Vector3(sgn * 0.004, 0.0, -0.002)
		_wire(m, [gb, Vector3(gb.x, sy - 0.006, gb.z), Vector3(bxs, sy - 0.006, gb.z), Vector3(bxs, sy - 0.006, bar_z)], COL_COPPER)
	# the service: two hots to the main lugs, the neutral to the left bar
	var main_y := LoadCenter.rows_top(lc) + LoadCenter.MAIN_GAP_M + LoadCenter.MAIN_H_M
	var lug_y := main_y + 0.015
	for sx in [-1.0, 1.0]:
		var x: float = sx * 0.016
		m.bar("wire", Vector3(x, top + 0.02, LoadCenter.TERMINAL_Z_M), Vector3(x, lug_y, LoadCenter.TERMINAL_Z_M),
			0.010, 0.010, COL_HOT)
	m.bar("wire", Vector3(-0.045, top + 0.02, LoadCenter.TERMINAL_Z_M - 0.012),
		Vector3(-0.045, lug_y - 0.02, LoadCenter.TERMINAL_Z_M - 0.012), 0.009, 0.009, COL_NEUTRAL.darkened(0.1))
	_wire(m, [Vector3(-0.045, lug_y - 0.02, LoadCenter.TERMINAL_Z_M - 0.012), Vector3(-bar_x, lug_y - 0.02, LoadCenter.TERMINAL_Z_M - 0.012),
		Vector3(-bar_x, lug_y - 0.02, bar_z)], COL_NEUTRAL.darkened(0.1), 0.008)


## A conductor along square legs.
static func _wire(m: HouseMesh, pts: Array, col: Color, thick: float = WIRE_T) -> void:
	for i in range(1, pts.size()):
		var a: Vector3 = pts[i - 1]
		var b: Vector3 = pts[i]
		if a.distance_to(b) < 1e-4:
			continue
		# grown by half a thickness each end so the corners close
		var dir := (b - a).normalized()
		m.bar("wire", a - dir * thick * 0.5, b + dir * thick * 0.5, thick, thick, col)


## An NM cable's sheath colour for a breaker of `amps`.
static func sheath_color(amps: float) -> Color:
	if amps <= 15.0:
		return Color(0.93, 0.93, 0.90)       # 14 AWG, white
	if amps <= 20.0:
		return Color(0.93, 0.80, 0.20)       # 12 AWG, yellow
	if amps <= 30.0:
		return Color(0.93, 0.50, 0.14)       # 10 AWG, orange
	return Color(0.10, 0.10, 0.10)           # 8 and 6 AWG, black


## The numbers stamped beside each space on the dead front: [{text, pos (face x / y)}].
static func space_numbers(lc: Dictionary) -> Array:
	var rows := int(ceili(float(int(lc.get("spaces", 20))) / 2.0))
	var outer := LoadCenter.BUS_HALF_M + LoadCenter.BREAKER_LEN_M
	var out: Array = []
	for s in range(1, rows * 2 + 1):
		var full := LoadCenter.space_pose(lc, s)
		var c: Vector2 = full["centre"]
		var sgn := -1.0 if s % 2 == 1 else 1.0
		out.append({"text": str(s), "pos": Vector2(sgn * (outer + 0.009), c.y)})
	return out


## The rating moulded on a breaker's handle ("20"), a GFCI's "GF", an AFCI's "AF".
static func rating_text(b: Dictionary) -> String:
	return "%d" % int(round(float(b.get("amps", 15.0))))


## The dead front: a plate over the box face with the breaker field cut into slots
## (one per used space) and a filler plate on every empty space.
static func _deadfront(m: HouseMesh, lc: Dictionary) -> void:
	var bx := LoadCenter.box_size(lc)
	var w := bx.x + 0.012
	var h := bx.y + 0.012
	var top := LoadCenter.rows_top(lc)
	var rows := int(ceili(float(int(lc.get("spaces", 20))) / 2.0))
	var bottom := top - float(rows) * LoadCenter.PITCH_M
	var inner := LoadCenter.BUS_HALF_M
	var outer := LoadCenter.BUS_HALF_M + LoadCenter.BREAKER_LEN_M
	var z := DEADFRONT_Z
	# around the field: the top band with the main breaker's window, bottom band, side bands,
	# centre strip
	var mw := MAIN_W * 0.5 + SLOT_PAD
	var my0 := top + LoadCenter.MAIN_GAP_M
	var my1 := my0 + LoadCenter.MAIN_H_M
	_plate(m, "deadfront", Rect2(-w * 0.5, top, w, my0 - top), z)
	_plate(m, "deadfront", Rect2(-w * 0.5, my1, w, h * 0.5 - my1), z)
	_plate(m, "deadfront", Rect2(-w * 0.5, my0, w * 0.5 - mw, my1 - my0), z)
	_plate(m, "deadfront", Rect2(mw, my0, w * 0.5 - mw, my1 - my0), z)
	_plate(m, "deadfront", Rect2(-w * 0.5, -h * 0.5, w, bottom + h * 0.5), z)
	_plate(m, "deadfront", Rect2(-w * 0.5, bottom, w * 0.5 - outer, top - bottom), z)
	_plate(m, "deadfront", Rect2(outer, bottom, w * 0.5 - outer, top - bottom), z)
	_plate(m, "deadfront", Rect2(-inner, bottom, inner * 2.0, top - bottom), z)
	# each space: a slot round its breaker's face, or a filler
	var occ := LoadCenter.occupancy(lc)
	for s in range(1, rows * 2 + 1):
		var full := LoadCenter.space_pose(lc, s)
		var c: Vector2 = full["centre"]
		var sz: Vector2 = full["size"]
		var r := Rect2(c - sz * 0.5, sz)
		var used := occ.has("%d:a" % s) or occ.has("%d:b" % s)
		if not used:
			_plate(m, "filler", r, z)
			continue
		# the slot: plate either side of the breaker's face along the column
		var face_x := LoadCenter.BREAKER_LEN_M * 0.40
		var fx0 := c.x - face_x * 0.5 - SLOT_PAD
		var fx1 := c.x + face_x * 0.5 + SLOT_PAD
		_plate(m, "deadfront", Rect2(r.position.x, r.position.y, fx0 - r.position.x, r.size.y), z)
		_plate(m, "deadfront", Rect2(fx1, r.position.y, r.end.x - fx1, r.size.y), z)


## A thin plate over `r` (face x / y) with its front at z, back a sheet's thickness behind.
static func _plate(m: HouseMesh, surface: String, r: Rect2, z: float) -> void:
	if r.size.x <= 1e-5 or r.size.y <= 1e-5:
		return
	var col := COL_FILLER if surface == "filler" else COL_STEEL
	var c := r.get_center()
	m.box(surface, Vector3(c.x, c.y, z - STEEL_T * 0.5), Vector3(r.size.x, r.size.y, STEEL_T), col)


## The slots cut in the dead front (one per used space) and the fillers (one per empty).
static func slot_counts(lc: Dictionary) -> Dictionary:
	var occ := LoadCenter.occupancy(lc)
	var rows := int(ceili(float(int(lc.get("spaces", 20))) / 2.0))
	var slots := 0
	var fillers := 0
	for s in range(1, rows * 2 + 1):
		if occ.has("%d:a" % s) or occ.has("%d:b" % s):
			slots += 1
		else:
			fillers += 1
	return {"slots": slots, "fillers": fillers}


## The handle of breaker `b`: its box (face frame) and where it stands for `state`
## "on" | "off" | "tripped". Tandem halves each have their own; a 2-pole breaker has one
## handle across both spaces (a tie bar).
static func handle_size(lc: Dictionary, b: Dictionary) -> Vector3:
	var ps := LoadCenter.space_pose(lc, int(b["space"]), int(b.get("poles", 1)), str(b.get("half", "")))
	var sz: Vector2 = ps["size"]
	return Vector3(HANDLE_W, sz.y * 0.62, HANDLE_D)


static func handle_xf(lc: Dictionary, b: Dictionary, state: String) -> Transform3D:
	var ps := LoadCenter.space_pose(lc, int(b["space"]), int(b.get("poles", 1)), str(b.get("half", "")))
	var c: Vector2 = ps["centre"]
	var outward := -1.0 if str(ps["side"]) == "left" else 1.0
	var tilt := 0.0
	match state:
		"on":
			tilt = HANDLE_TILT
		"off":
			tilt = -HANDLE_TILT
	# pivot just behind the dead front; the handle leans toward the side it is thrown to
	var pivot := Vector3(c.x, c.y, DEADFRONT_Z - 0.006)
	var basis := Basis(Vector3.UP, tilt * outward)
	return Transform3D(basis, pivot) * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, HANDLE_D * 0.5 + 0.004))


## The door: a hinge on the box's left edge, the door in its own frame (x along the door
## from the hinge, y up, z toward you when shut). `t` 0 shut .. 1 open.
static func door_size(lc: Dictionary) -> Vector3:
	var bx := LoadCenter.box_size(lc)
	return Vector3(bx.x + 0.020, bx.y + 0.020, STEEL_T * 1.4)


static func door_xf(lc: Dictionary, t: float) -> Transform3D:
	var ds := door_size(lc)
	var a := -deg_to_rad(DOOR_OPEN_DEG) * clampf(t, 0.0, 1.0)
	return Transform3D(Basis(Vector3.UP, a), Vector3(-ds.x * 0.5, 0.0, DEADFRONT_Z + DOOR_GAP))


static func door_mesh(lc: Dictionary) -> HouseMesh:
	var m := HouseMesh.new()
	var ds := door_size(lc)
	m.box("door", Vector3(ds.x * 0.5, 0.0, ds.z * 0.5), ds, COL_STEEL)
	# a rolled edge round the door, the latch on the right
	for sy in [-1.0, 1.0]:
		m.box("door", Vector3(ds.x * 0.5, sy * (ds.y * 0.5 - 0.003), -0.004), Vector3(ds.x, 0.006, 0.008), COL_STEEL.darkened(0.06))
	m.box("door", Vector3(ds.x - 0.022, 0.0, ds.z + 0.004), Vector3(0.014, 0.05, 0.008), COL_STEEL.darkened(0.35))
	# hinge knuckles on the left edge
	for ky in [-0.35, 0.0, 0.35]:
		m.box("door", Vector3(-0.002, ky * ds.y, ds.z * 0.5), Vector3(0.006, 0.030, 0.006), COL_STEEL.darkened(0.2))
	# the directory card on the inside, upper half
	var card := card_rect(lc)
	var cc := card.get_center()
	m.box("card", Vector3(cc.x, cc.y, -0.0006), Vector3(card.size.x, card.size.y, 0.0006), COL_CARD)
	# ruled lines between the rows, and down the middle between the columns
	var rows := int(ceili(float(int(lc.get("spaces", 20))) / 2.0))
	var lh := card_line_h(lc)
	var y0 := card.end.y - 0.024
	for r in rows + 1:
		var y := y0 - float(r) * lh
		m.box("card", Vector3(cc.x, y, -0.0013), Vector3(card.size.x - 0.01, 0.0006, 0.0002), COL_RULE)
	m.box("card", Vector3(cc.x, y0 - float(rows) * lh * 0.5, -0.0013), Vector3(0.0006, float(rows) * lh, 0.0002), COL_RULE)
	return m


## The directory card on the door's inside face (door frame x / y).
static func card_rect(lc: Dictionary) -> Rect2:
	var ds := door_size(lc)
	var rows := int(ceili(float(int(lc.get("spaces", 20))) / 2.0))
	var hgt := minf(ds.y * 0.86, float(rows) * CARD_ROW_H + 0.034)
	var wid := minf(CARD_W, ds.x - 0.03)
	return Rect2(Vector2((ds.x - wid) * 0.5, ds.y * 0.5 - 0.015 - hgt), Vector2(wid, hgt))


## A card row's height: CARD_ROW_H, or less when a big panel's rows do not fit the door.
static func card_line_h(lc: Dictionary) -> float:
	var r := card_rect(lc)
	var rows := int(ceili(float(int(lc.get("spaces", 20))) / 2.0))
	return minf(CARD_ROW_H, (r.size.y - 0.034) / float(maxi(rows, 1)))


## The directory's lines as the card shows them: [{text, pos (door frame, on the card), size}].
## Two columns (odd spaces left), one line a space, like the label in a panel door.
static func card_lines(lc: Dictionary, circuits: Array) -> Array:
	var names := {}
	for c_v: Variant in circuits:
		names[str((c_v as Dictionary).get("id", ""))] = str((c_v as Dictionary).get("name", ""))
	var by_space := {}        # space -> [[half, text]...], a tandem's two halves upper first
	for b: Dictionary in lc.get("breakers", []):
		var s := int(b["space"])
		var nm := str(names.get(str(b.get("circuit", "")), str(b.get("label", ""))))
		if nm == "":
			nm = "spare" if str(b.get("role", "")) == "spare" else ""
		if str(b.get("role", "")) == "gen_in":
			nm = "GENERATOR"
		var txt := "%s %d A" % [nm, int(float(b.get("amps", 15.0)))] if nm != "" else ""
		if txt == "":
			continue
		if not by_space.has(s):
			by_space[s] = []
		(by_space[s] as Array).append([str(b.get("half", "")), txt])
	var r := card_rect(lc)
	var rows := int(ceili(float(int(lc.get("spaces", 20))) / 2.0))
	var line_h := card_line_h(lc)
	var most := minf(CARD_TEXT_H, line_h * 0.62)
	var least := minf(CARD_TEXT_MIN, most)
	var out: Array = []
	var head := "CIRCUIT DIRECTORY   %s %d A" % [str(lc.get("make", "")) if str(lc.get("make", "")) != "" else "Main", int(float(lc.get("main_a", 100.0)))]
	out.append({"text": head, "pos": Vector2(r.get_center().x, r.end.y - 0.011),
		"size": fit_size(head, most * 0.9, r.size.x - 0.012), "align": "centre", "width": r.size.x - 0.012})
	var col_w := r.size.x * 0.5
	var num_w := 0.020
	for s in range(1, rows * 2 + 1):
		var row := (s - 1) / 2
		var x0 := r.position.x + (0.0 if s % 2 == 1 else col_w)
		var y := r.end.y - 0.024 - (float(row) + 0.5) * line_h
		out.append({"text": str(s), "pos": Vector2(x0 + 0.004, y), "size": most * 0.85, "align": "left",
			"space": s, "role": "number", "width": num_w})
		var parts: Array = by_space.get(s, [])
		if parts.is_empty():
			continue
		var w := col_w - num_w - 0.008
		if parts.size() == 1:
			var t1 := str((parts[0] as Array)[1])
			var sz1 := maxf(fit_size(t1, most, w), least)
			out.append({"text": cut_to_fit(t1, sz1, w), "pos": Vector2(x0 + 0.004 + num_w, y), "size": sz1,
				"align": "left", "space": s, "role": "name", "width": w, "full": t1})
			continue
		# a tandem: its two circuits on two half-lines, the upper half's first
		parts.sort_custom(func(a: Array, c: Array) -> bool: return str(a[0]) < str(c[0]))
		var half_most := minf(most, line_h * 0.44)
		for k in mini(parts.size(), 2):
			var th := str((parts[k] as Array)[1])
			var szh := maxf(fit_size(th, half_most, w), minf(least, half_most))
			var yh := y + line_h * (0.24 if k == 0 else -0.24)
			out.append({"text": cut_to_fit(th, szh, w), "pos": Vector2(x0 + 0.004 + num_w, yh), "size": szh,
				"align": "left", "space": s, "role": "name", "width": w, "full": th})
	return out


## `text` cut short with "…" so it fits `width` at height `size` (fit_size's estimate).
static func cut_to_fit(text: String, size: float, width: float) -> String:
	var most_chars := int(floor(width / maxf(0.56 * size, 1e-6)))
	if text.length() <= most_chars:
		return text
	return text.substr(0, maxi(most_chars - 1, 1)).strip_edges() + "…"


## A text's height (m) so it fits `width` (Inter's average character is about 0.56 of its
## height), never taller than `most`.
static func fit_size(text: String, most: float, width: float) -> float:
	return minf(most, width / maxf(0.56 * float(text.length()), 1.0))


## The box's plain stand-in, drawn past the detail distance: a grey box on the wall.
static func far_mesh(lc: Dictionary) -> HouseMesh:
	var m := HouseMesh.new()
	var bx := LoadCenter.box_size(lc)
	var proud := 0.02 if str(lc.get("mount", "flush")) == "flush" else bx.z
	m.box("door", Vector3(0.0, 0.0, proud * 0.5), Vector3(bx.x + 0.02, bx.y + 0.02, proud), COL_STEEL)
	return m
