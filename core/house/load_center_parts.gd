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
const CARD_W := 0.20
const CARD_ROW_H := 0.0105         ## a directory card line

const SURFACES := ["tub", "copper", "breaker", "deadfront", "filler", "door", "card"]

const COL_STEEL := Color(0.62, 0.64, 0.66)
const COL_TUB := Color(0.50, 0.52, 0.54)
const COL_COPPER := Color(0.78, 0.47, 0.28)
const COL_TIN := Color(0.80, 0.80, 0.78)
const COL_BREAKER := Color(0.08, 0.08, 0.09)
const COL_FILLER := Color(0.58, 0.60, 0.62)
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
		var ps := LoadCenter.space_pose(lc, int(b["space"]), int(b.get("poles", 1)), str(b.get("half", "")))
		var c: Vector2 = ps["centre"]
		var sz: Vector2 = ps["size"]
		m.box("breaker", Vector3(c.x, c.y, -BREAKER_DEPTH * 0.5), Vector3(sz.x, sz.y - 0.0008, BREAKER_DEPTH), COL_BREAKER)
	if not bool(opts.get("inside", false)):
		_deadfront(m, lc)
	return m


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
	# the directory card on the inside, upper half
	var card := card_rect(lc)
	var cc := card.get_center()
	m.box("card", Vector3(cc.x, cc.y, -0.0006), Vector3(card.size.x, card.size.y, 0.0006), COL_CARD)
	return m


## The directory card on the door's inside face (door frame x / y).
static func card_rect(lc: Dictionary) -> Rect2:
	var ds := door_size(lc)
	var rows := int(ceili(float(int(lc.get("spaces", 20))) / 2.0))
	var hgt := minf(ds.y * 0.78, float(rows) * CARD_ROW_H + 0.03)
	var wid := minf(CARD_W, ds.x - 0.04)
	return Rect2(Vector2((ds.x - wid) * 0.5, ds.y * 0.5 - 0.02 - hgt), Vector2(wid, hgt))


## The directory's lines as the card shows them: [{text, pos (door frame, on the card), size}].
## Two columns (odd spaces left), one line a space, like the label in a panel door.
static func card_lines(lc: Dictionary, circuits: Array) -> Array:
	var names := {}
	for c_v: Variant in circuits:
		names[str((c_v as Dictionary).get("id", ""))] = str((c_v as Dictionary).get("name", ""))
	var by_space := {}
	for b: Dictionary in lc.get("breakers", []):
		var s := int(b["space"])
		var nm := str(names.get(str(b.get("circuit", "")), str(b.get("label", ""))))
		if nm == "":
			nm = "spare" if str(b.get("role", "")) == "spare" else ""
		if str(b.get("role", "")) == "gen_in":
			nm = "GENERATOR"
		var txt := "%s %d A" % [nm, int(float(b.get("amps", 15.0)))] if nm != "" else ""
		var prev := str(by_space.get(s, ""))
		by_space[s] = (prev + " / " + txt) if prev != "" else txt
	var r := card_rect(lc)
	var rows := int(ceili(float(int(lc.get("spaces", 20))) / 2.0))
	var line_h := minf(CARD_ROW_H, (r.size.y - 0.02) / float(maxi(rows, 1)))
	var out: Array = []
	var head := "%s  %d A" % [str(lc.get("make", "")) if str(lc.get("make", "")) != "" else "Panel", int(float(lc.get("main_a", 100.0)))]
	out.append({"text": head, "pos": Vector2(r.get_center().x, r.end.y - 0.008),
		"size": fit_size(head, line_h * 0.9, r.size.x - 0.01), "align": "centre"})
	var col_w := r.size.x * 0.5 - 0.010
	for s in range(1, rows * 2 + 1):
		var row := (s - 1) / 2
		var x := r.position.x + 0.006 if s % 2 == 1 else r.get_center().x + 0.004
		var y := r.end.y - 0.02 - (float(row) + 0.5) * line_h
		var txt := "%d %s" % [s, str(by_space.get(s, ""))]
		out.append({"text": txt, "pos": Vector2(x, y), "size": fit_size(txt, line_h * 0.78, col_w),
			"align": "left", "space": s})
	return out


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
