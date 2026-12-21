class_name LoadCenter
extends RefCounted

## A house's electrical panel as built (F-061 P1): the box, its breaker spaces,
## and which breaker each circuit is on. Pure and autoload-free.
##
## Saved on the panel fixture as `load_center` (HouseFixtures, kind "panel"):
##   {v, source "auto" | "typed" | "sample", make, mount "flush" | "surface",
##    spaces, columns, main_a, bus_a, tandem_ok "all" | "none" | [space, ...],
##    box_mm [w, h, d],
##    breakers: [{space, poles 1 | 2, half "" | "a" | "b", amps, kind, role, circuit,
##                label, backup}]}
## `circuit` is a `panel.circuits[].id`. That list stays the graph's: its order is
## the graph's `circuit_k` handle order and is never changed here. A breaker SPACE
## and a circuit INDEX are two different numbers.
##
## Spaces: odd spaces in the left column, even in the right, top to bottom
## (1 top left, 2 top right, 3 under 1). A 2-pole breaker at space n takes n + 2
## too. A tandem puts two circuits in one space: half "a" above, "b" below. The
## bus stabs alternate leg A / B by row, so a 2-pole breaker takes both legs.
##
## Face frame: metres, origin at the middle of the box's front, x to the right as
## you face the panel, y up, z out of the box toward you (inside the box z < 0).
## A flush box has its front on the wall's face and its back in the stud bay; a
## surface box hangs on the wall's face.
##
## Sizes are a Square D Homeline 100 A, 20 spaces / 40 circuits, 20.90 x 14.25 x
## 3.74 in (531 x 362 x 95 mm, a distributor's listing) and a 1 in (25.4 mm)
## breaker pitch. Everything inside the box (gutters, breaker length, where the
## lug sits) is our estimate.

const VERSION := 1
const PITCH_M := 0.0254
const SPACES_MAX := 60
const KINDS := ["std", "gfci", "afci", "dual"]
const ROLES := ["branch", "gen_in", "spare"]
const SOURCES := ["auto", "typed", "sample"]
const MOUNTS := ["flush", "surface"]

## Inside the box (metres, estimates).
const TOP_GUTTER_M := 0.070    ## box top to the main breaker
const MAIN_H_M := 0.090        ## the main breaker
const MAIN_GAP_M := 0.010
const BOTTOM_M := 0.090        ## under the last row
const BUS_HALF_M := 0.012      ## the middle of the bus to a breaker's inner end
const BREAKER_LEN_M := 0.070   ## a breaker's inner end to its outer end
const LUG_IN_M := 0.010        ## the load lug, in from the breaker's outer end
const GUTTER_IN_M := 0.018     ## the first cable in the gutter, in from the box's side
const CABLE_STEP_M := 0.005    ## the next cable beside it
const CABLE_ROWS := 6          ## cables side by side before the next layer back
const LAYER_STEP_M := 0.008
const TERMINAL_Z_M := -0.045   ## the lugs' depth behind the box front
const EXIT_M := 0.05           ## where a cable meets the wall's middle above the box


static func defaults() -> Dictionary:
	return {"v": VERSION, "source": "auto", "make": "", "mount": "flush", "spaces": 20, "columns": 2,
		"main_a": 100.0, "bus_a": 100.0, "tandem_ok": "all", "box_mm": [362.0, 531.0, 95.0], "breakers": []}


## The panel's description: the one saved on the fixture, else one made from its
## circuits in order (every 240 V circuit a 2-pole breaker). Never writes the fixture.
static func of(panel_fx: Dictionary) -> Dictionary:
	var circuits: Array = panel_fx.get("circuits", []) as Array
	var raw: Variant = panel_fx.get("load_center")
	if raw is Dictionary:
		return normalize(raw as Dictionary, circuits)
	var lc := defaults()
	var need := 0
	for c_v: Variant in circuits:
		need += 2 if _poles_for(c_v as Dictionary) == 2 else 1
	for n: int in [20, 30, 40]:
		lc["spaces"] = n
		if need <= n:
			break
	lc["box_mm"] = box_mm_for(int(lc["spaces"]))
	return sync_breakers(lc, circuits)


## A box tall enough for `spaces`: never shorter than the 20-space one.
static func box_mm_for(spaces: int) -> Array:
	var rows := ceili(float(spaces) / 2.0)
	var h := (TOP_GUTTER_M + MAIN_H_M + MAIN_GAP_M + float(rows) * PITCH_M + BOTTOM_M) * 1000.0
	return [362.0, maxf(531.0, ceilf(h)), 95.0]


## A newer record than this build knows: shown, never rewritten.
static func read_only(lc: Dictionary) -> bool:
	return int(lc.get("v", VERSION)) > VERSION


## Defaults filled in and every row cleaned. Rows in bad places are kept, so
## `check` can say what is wrong with them.
static func normalize(lc_in: Dictionary, _circuits: Array = []) -> Dictionary:
	var lc := lc_in.duplicate(true)
	if read_only(lc):
		return lc
	var d := defaults()
	for k: String in d:
		if not lc.has(k) and k != "box_mm":
			lc[k] = d[k] if not (d[k] is Array) else (d[k] as Array).duplicate()
	lc["v"] = VERSION
	var sp := clampi(int(lc["spaces"]), 2, SPACES_MAX)
	lc["spaces"] = sp + (sp % 2)
	lc["columns"] = 2
	lc["main_a"] = maxf(float(lc["main_a"]), 0.0)
	lc["bus_a"] = maxf(float(lc["bus_a"]), 0.0)
	if not str(lc["source"]) in SOURCES:
		lc["source"] = "typed"
	if not str(lc["mount"]) in MOUNTS:
		lc["mount"] = "flush"
	lc["make"] = str(lc["make"])
	var tk: Variant = lc["tandem_ok"]
	if tk is Array:
		var ok: Array = []
		for s: Variant in tk:
			ok.append(int(s))
		lc["tandem_ok"] = ok
	elif str(tk) != "none":
		lc["tandem_ok"] = "all"
	var bx: Variant = lc.get("box_mm")
	var bm := box_mm_for(int(lc["spaces"]))
	if bx is Array and (bx as Array).size() == 3:
		for i in 3:
			bm[i] = maxf(float((bx as Array)[i]), 10.0)
	lc["box_mm"] = bm
	var rows: Array = []
	for b_v: Variant in lc.get("breakers", []):
		if not b_v is Dictionary:
			continue
		var b: Dictionary = b_v
		var space := int(b.get("space", 0))
		if space < 1:
			continue
		var poles := 2 if int(b.get("poles", 1)) == 2 else 1
		var half := str(b.get("half", ""))
		if not half in ["a", "b"]:
			half = ""
		var kind := str(b.get("kind", "std"))
		var role := str(b.get("role", "branch"))
		rows.append({"space": space, "poles": poles, "half": half, "amps": maxf(float(b.get("amps", 15.0)), 0.0),
			"kind": kind if kind in KINDS else "std", "role": role if role in ROLES else "branch",
			"circuit": str(b.get("circuit", "")), "label": str(b.get("label", "")), "backup": bool(b.get("backup", false))})
	lc["breakers"] = rows
	return lc


# --- the circuits' breakers ---------------------------------------------------------

static func _poles_for(c: Dictionary) -> int:
	return 2 if float(c.get("volts", 120.0)) > 200.0 else 1


static func breaker_of(lc: Dictionary, cid: String) -> Dictionary:
	for b: Dictionary in lc.get("breakers", []):
		if str(b.get("circuit", "")) == cid and cid != "":
			return b
	return {}


## {"<space>:a": true, "<space>:b": true} for every half a breaker takes.
static func occupancy(lc: Dictionary, skip: Dictionary = {}) -> Dictionary:
	var occ := {}
	for b: Dictionary in lc.get("breakers", []):
		if is_same(b, skip):
			continue
		for k: String in _halves(b):
			occ[k] = true
	return occ


static func _halves(b: Dictionary) -> Array:
	var out: Array = []
	var s := int(b["space"])
	var spaces: Array = [s, s + 2] if int(b.get("poles", 1)) == 2 else [s]
	for sp: int in spaces:
		var h := str(b.get("half", ""))
		if h == "":
			out.append("%d:a" % sp)
			out.append("%d:b" % sp)
		else:
			out.append("%d:%s" % [sp, h])
	return out


static func tandem_allowed(lc: Dictionary, space: int) -> bool:
	var tk: Variant = lc.get("tandem_ok", "all")
	if tk is Array:
		return (tk as Array).has(space)
	return str(tk) == "all"


## Puts circuit `cid` in the first free place: a free space, else (1-pole, where
## tandems are allowed) the free half of a tandem, else a full 1-pole breaker made
## into a tandem with it. Writes `lc` and returns the breaker, {} when the box is full.
static func assign_free(lc: Dictionary, cid: String, poles: int = 1, amps: float = 15.0, label: String = "") -> Dictionary:
	if read_only(lc):
		return {}
	var spaces := int(lc["spaces"])
	var occ := occupancy(lc)
	var row := {"space": 0, "poles": 2 if poles == 2 else 1, "half": "", "amps": amps, "kind": "std",
		"role": "branch", "circuit": cid, "label": label, "backup": false}
	for s in range(1, spaces + 1):
		if occ.has("%d:a" % s) or occ.has("%d:b" % s):
			continue
		if poles == 2:
			if s + 2 > spaces or occ.has("%d:a" % (s + 2)) or occ.has("%d:b" % (s + 2)):
				continue
		row["space"] = s
		(lc["breakers"] as Array).append(row)
		return row
	if poles == 2:
		return {}
	for s in range(1, spaces + 1):
		if not tandem_allowed(lc, s):
			continue
		for h: String in ["a", "b"]:
			if occ.has("%d:%s" % [s, h]):
				continue
			var other := "b" if h == "a" else "a"
			if not occ.has("%d:%s" % [s, other]):
				continue
			# the other half is taken: only by a tandem half, or this space is a full breaker
			var by_half := false
			for b: Dictionary in lc["breakers"]:
				if int(b["space"]) == s and str(b.get("half", "")) == other:
					by_half = true
			if not by_half:
				continue
			row["space"] = s
			row["half"] = h
			(lc["breakers"] as Array).append(row)
			return row
	for b: Dictionary in lc["breakers"]:
		var s := int(b["space"])
		if int(b.get("poles", 1)) != 1 or str(b.get("half", "")) != "" or str(b.get("role", "")) == "gen_in" \
				or s > spaces or not tandem_allowed(lc, s):
			continue
		b["half"] = "a"
		row["space"] = s
		row["half"] = "b"
		(lc["breakers"] as Array).append(row)
		return row
	return {}


## Every circuit gets a breaker, and branch breakers of circuits that are gone go.
## `prefer` = {circuit id: space} tried first (a circuit keeping its old place).
## Writes and returns `lc`.
static func sync_breakers(lc: Dictionary, circuits: Array, prefer: Dictionary = {}) -> Dictionary:
	if read_only(lc):
		return lc
	var ids := {}
	var by_id := {}
	for c_v: Variant in circuits:
		ids[str((c_v as Dictionary)["id"])] = true
		by_id[str((c_v as Dictionary)["id"])] = c_v
	var keep: Array = []
	var seen := {}
	for b: Dictionary in lc.get("breakers", []):
		var cid := str(b.get("circuit", ""))
		if str(b.get("role", "branch")) == "branch" and (not ids.has(cid) or seen.has(cid)):
			continue
		if cid != "":
			seen[cid] = true
		keep.append(b)
	lc["breakers"] = keep
	for c_v: Variant in circuits:
		var c: Dictionary = c_v
		var cid := str(c["id"])
		if seen.has(cid):
			var b := breaker_of(lc, cid)
			if not b.is_empty() and str(b.get("label", "")) == "":
				b["label"] = str(c.get("name", ""))
			continue
		var poles := _poles_for(c)
		var amps := float(c.get("amps", 15.0))
		var placed := {}
		if prefer.has(cid):
			placed = place_at(lc, cid, int(prefer[cid]), poles, amps, str(c.get("name", "")))
		if placed.is_empty():
			assign_free(lc, cid, poles, amps, str(c.get("name", "")))
	return lc


## Puts a circuit's breaker at `space` when it is free there. {} otherwise.
static func place_at(lc: Dictionary, cid: String, space: int, poles: int, amps: float, label: String = "") -> Dictionary:
	var spaces := int(lc["spaces"])
	if space < 1 or space > spaces or (poles == 2 and space + 2 > spaces):
		return {}
	var occ := occupancy(lc)
	for s: int in ([space, space + 2] if poles == 2 else [space]):
		if occ.has("%d:a" % s) or occ.has("%d:b" % s):
			return {}
	var row := {"space": space, "poles": 2 if poles == 2 else 1, "half": "", "amps": amps, "kind": "std",
		"role": "branch", "circuit": cid, "label": label, "backup": false}
	(lc["breakers"] as Array).append(row)
	return row


static func leg_of(_lc: Dictionary, space: int) -> String:
	return "A" if ((space - 1) / 2) % 2 == 0 else "B"


# --- geometry (face frame, metres) ---------------------------------------------------

static func box_size(lc: Dictionary) -> Vector3:
	var b: Array = lc.get("box_mm", [362.0, 531.0, 95.0]) as Array
	return Vector3(float(b[0]), float(b[1]), float(b[2])) * 0.001


## The top of the first row of breakers.
static func rows_top(lc: Dictionary) -> float:
	return box_size(lc).y * 0.5 - TOP_GUTTER_M - MAIN_H_M - MAIN_GAP_M


## Where a breaker sits on the face: {centre: Vector2, size: Vector2, side "left" | "right",
## row (its top row)}. A tandem half is the upper or lower half of its space.
static func space_pose(lc: Dictionary, space: int, poles: int = 1, half: String = "") -> Dictionary:
	var row := (maxi(space, 1) - 1) / 2
	var left := space % 2 == 1
	var sgn := -1.0 if left else 1.0
	var top := rows_top(lc) - float(row) * PITCH_M
	var h := PITCH_M * (2.0 if poles == 2 else 1.0)
	var cy := top - h * 0.5
	if half == "a":
		cy = top - PITCH_M * 0.25
		h = PITCH_M * 0.5
	elif half == "b":
		cy = top - PITCH_M * 0.75
		h = PITCH_M * 0.5
	return {"centre": Vector2(sgn * (BUS_HALF_M + BREAKER_LEN_M * 0.5), cy), "size": Vector2(BREAKER_LEN_M, h),
		"side": "left" if left else "right", "row": row}


## A breaker's load lug, where its cable lands (face frame).
static func terminal(lc: Dictionary, b: Dictionary) -> Vector3:
	var ps := space_pose(lc, int(b["space"]), int(b.get("poles", 1)), str(b.get("half", "")))
	var c: Vector2 = ps["centre"]
	var sgn := -1.0 if str(ps["side"]) == "left" else 1.0
	return Vector3(sgn * (BUS_HALF_M + BREAKER_LEN_M - LUG_IN_M), c.y, TERMINAL_Z_M)


## A breaker's cable inside the box, lug first: across to the gutter, up the gutter,
## out through the top, to the wall's middle `wall_z` (face frame z of the wall's
## centre line) above the box. Each breaker's cable has its own line in the gutter.
static func landing(lc: Dictionary, b: Dictionary, wall_z: float = TERMINAL_Z_M) -> PackedVector3Array:
	var t := terminal(lc, b)
	var bx := box_size(lc)
	var ps := space_pose(lc, int(b["space"]), int(b.get("poles", 1)), str(b.get("half", "")))
	var sgn := -1.0 if str(ps["side"]) == "left" else 1.0
	var slot := int(ps["row"]) * 2 + (1 if str(b.get("half", "")) == "b" else 0)
	var gx := sgn * (bx.x * 0.5 - GUTTER_IN_M - float(slot % CABLE_ROWS) * CABLE_STEP_M)
	var gz := TERMINAL_Z_M + float((slot / CABLE_ROWS) % 4) * LAYER_STEP_M    # the next layer nearer the front
	var top := bx.y * 0.5
	# square legs only: across to the gutter, forward to its layer, up out of the box, back into the wall
	var pts := PackedVector3Array([t, Vector3(gx, t.y, t.z), Vector3(gx, t.y, gz), Vector3(gx, top + EXIT_M, gz),
		Vector3(gx, top + EXIT_M, wall_z)])
	var out := PackedVector3Array([pts[0]])
	for i in range(1, pts.size()):
		if pts[i].distance_to(out[out.size() - 1]) > 1e-5:
			out.append(pts[i])
	return out


## The box front's frame in the house: {o (the front's middle), right, up, out}. `ps` is
## HouseFixtures.pose of the panel.
static func frame_of(lc: Dictionary, ps: Dictionary) -> Dictionary:
	var n: Vector3 = ps["n"]
	var up: Vector3 = ps.get("up", Vector3.UP)
	var right := up.cross(n)
	if right.length() < 0.5:
		right = Vector3.RIGHT
		up = n.cross(right).normalized() if n.cross(right).length() > 0.5 else Vector3.UP
	right = right.normalized()
	var o: Vector3 = ps["pos"]
	if str(lc.get("mount", "flush")) == "surface":
		o += n * box_size(lc).z
	return {"o": o, "right": right, "up": up, "out": n}


static func to_house(fr: Dictionary, p: Vector3) -> Vector3:
	return (fr["o"] as Vector3) + (fr["right"] as Vector3) * p.x + (fr["up"] as Vector3) * p.y + (fr["out"] as Vector3) * p.z


# --- checks --------------------------------------------------------------------------

## What is wrong with the description: [{level "bad" | "warn", key, args, text}].
## `circuits` (the panel's list) adds the checks between breakers and circuits.
static func check(lc: Dictionary, circuits: Array = []) -> Array:
	var out: Array = []
	var spaces := int(lc.get("spaces", 20))
	var taken := {}       # half key -> breaker
	var ids := {}
	for c_v: Variant in circuits:
		ids[str((c_v as Dictionary)["id"])] = c_v
	if circuits.size() > HouseFixtures.PANEL_MAX:
		out.append(_msg("bad", "too_many", [circuits.size(), HouseFixtures.PANEL_MAX],
			I18n.f("{n} circuits: the most a panel here holds is {max}", {"n": circuits.size(), "max": HouseFixtures.PANEL_MAX})))
	var on_breaker := {}
	for b: Dictionary in lc.get("breakers", []):
		var s := int(b["space"])
		var poles := int(b.get("poles", 1))
		var half := str(b.get("half", ""))
		var what := str(b.get("label", "")) if str(b.get("label", "")) != "" else I18n.f("space {s}", {"s": s})
		if s > spaces or (poles == 2 and s + 2 > spaces):
			out.append(_msg("bad", "out_of_range", [s], I18n.f("{what}: space {s} is past the bottom of a {n}-space panel", {"what": what, "s": s if s > spaces else s + 2, "n": spaces})))
			continue
		if poles == 2 and half != "":
			out.append(_msg("bad", "tandem_2p", [s], I18n.f("{what}: a 2-pole breaker cannot be a tandem half", {"what": what})))
		if half != "" and not tandem_allowed(lc, s):
			out.append(_msg("bad", "tandem_not_ok", [s], I18n.f("{what}: this panel takes no tandem breaker in space {s}", {"what": what, "s": s})))
		for k: String in _halves(b):
			if taken.has(k):
				out.append(_msg("bad", "overlap", [s], I18n.f("{a} and {b} share space {s}", {"a": what, "b": str(taken[k]), "s": k.get_slice(":", 0)})))
				break
			taken[k] = what
		var cid := str(b.get("circuit", ""))
		if str(b.get("role", "branch")) == "branch":
			if cid == "":
				out.append(_msg("warn", "no_circuit", [s], I18n.f("{what}: a breaker with no circuit (mark it spare)", {"what": what})))
			elif not circuits.is_empty() and not ids.has(cid):
				out.append(_msg("warn", "gone_circuit", [s], I18n.f("{what}: its circuit is gone", {"what": what})))
			if cid != "":
				on_breaker[cid] = true
			var c: Dictionary = ids.get(cid, {}) as Dictionary
			if not c.is_empty() and _poles_for(c) == 2 and poles != 2:
				out.append(_msg("warn", "volts_poles", [s], I18n.f("{what} is a 240 V circuit on a 1-pole breaker", {"what": what})))
	for c_v: Variant in circuits:
		var c: Dictionary = c_v
		if not on_breaker.has(str(c["id"])):
			out.append(_msg("warn", "no_breaker", [str(c["id"])], I18n.f("{what} has no breaker", {"what": str(c.get("name", c["id"]))})))
	return out


static func _msg(level: String, key: String, args: Array, text: String) -> Dictionary:
	return {"level": level, "key": key, "args": args, "text": text}
