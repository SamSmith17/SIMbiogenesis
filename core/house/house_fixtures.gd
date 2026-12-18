class_name HouseFixtures
extends RefCounted

## The things a house's services start and end at (F-043 Phase 7): outlets,
## switches, lights, the panel, taps, floor drains, the soil stack, vents, data
## jacks and the water entry. Pure and autoload-free.
##
## A fixture lives in its storey's plan: `plan.fixtures` = [{id, kind, ...}].
##   wall kinds    {wall, at, y, side}   `at` metres along the wall from its node
##                 a, `y` metres above the storey's floor, `side` "l" | "r"
##                 (left is Vector2(-d.y, d.x) walking a to b, the plan's rule)
##   ceiling/floor {p: [x, z]}           a light hangs from the ceiling, a drain
##                 sits in the floor
## and every kind may carry `room` (the room tag key it serves) and, for a
## panel, `circuits: [{id, amps, name}]`; a member carries `circuit`.
##
## Frame: house-local metres, y up (the prop's ModelRoot frame), storey 0's floor
## at y = 0. A fixture's SEAT is where its faceplate is; its CAVITY point is
## behind it in the wall (or above a ceiling light, under a floor drain), where a
## run through the structure starts.

const KINDS := {
	"outlet": {"label": "Outlet", "icon": "plug", "mount": "wall", "y": 0.4, "domain": "power",
		"type": "acoutlet", "w": 0.07, "h": 0.115},
	"switch": {"label": "Switch", "icon": "zap", "mount": "wall", "y": 1.2, "domain": "power",
		"type": "acbreaker", "w": 0.07, "h": 0.115},
	"light": {"label": "Light", "icon": "lightbulb", "mount": "ceiling", "y": 0.0, "domain": "power",
		"type": "appliance", "w": 0.3, "h": 0.05},
	"panel": {"label": "Panel", "icon": "gauge", "mount": "wall", "y": 1.4, "domain": "power",
		"type": "breaker_panel", "w": 0.36, "h": 0.55},
	"tap": {"label": "Tap", "icon": "droplet", "mount": "wall", "y": 0.9, "domain": "water",
		"type": "processor", "w": 0.08, "h": 0.1},
	"drain": {"label": "Drain", "icon": "waves", "mount": "floor", "y": 0.0, "domain": "drain",
		"type": "resource", "w": 0.12, "h": 0.12},
	"stack": {"label": "Stack", "icon": "route", "mount": "wall", "y": 0.3, "domain": "drain",
		"type": "resource", "w": 0.11, "h": 0.11},
	"vent": {"label": "Vent", "icon": "wind", "mount": "ceiling", "y": 0.0, "domain": "air",
		"type": "resource", "w": 0.3, "h": 0.15},
	"data": {"label": "Data jack", "icon": "network", "mount": "wall", "y": 0.4, "domain": "data",
		"type": "appliance", "w": 0.07, "h": 0.115},
	"entry": {"label": "Water entry", "icon": "droplet", "mount": "wall", "y": 0.5, "domain": "water",
		"type": "resource", "w": 0.1, "h": 0.1},
}

const ORDER := ["outlet", "switch", "light", "panel", "tap", "drain", "stack", "vent", "data", "entry"]
const SEAT_Y_CAVITY := 0.08    ## a ceiling fixture's cavity point above the ceiling, a drain's below the floor
const STORE_L := 1.0e9
const PANEL_CIRCUITS := 8
const DEFAULT_AMPS := 15.0
const OUTLET_W := 180.0        ## the load a "test load" row puts on an outlet by default

const COL_PLATE := Color(0.92, 0.91, 0.86)
const COL_PANEL := Color(0.55, 0.57, 0.60)
const COL_METAL := Color(0.72, 0.74, 0.77)
const COL_BLUE := Color(0.25, 0.45, 0.80)
const COL_DRAIN := Color(0.30, 0.31, 0.33)
const COL_LIGHT := Color(1.0, 0.96, 0.82)


static func known(kind: String) -> bool:
	return KINDS.has(kind)


static func mount_of(kind: String) -> String:
	return str((KINDS.get(kind, {}) as Dictionary).get("mount", "wall"))


static func label_of(kind: String) -> String:
	return str((KINDS.get(kind, {}) as Dictionary).get("label", kind))


# --- reading ----------------------------------------------------------------------

static func list(doc: Dictionary, si: int) -> Array:
	return (HouseDoc.storey(doc, si)["fixtures"] as Array)


## Every fixture of the house as [{storey, fx}], storey then id order.
static func all(doc: Dictionary) -> Array:
	var out: Array = []
	for si in HouseDoc.count(doc):
		for fx_v: Variant in list(doc, si):
			out.append({"storey": si, "fx": fx_v})
	return out


static func find(doc: Dictionary, fid: String) -> Dictionary:
	for e: Dictionary in all(doc):
		if str((e["fx"] as Dictionary).get("id", "")) == fid:
			return e
	return {}


static func of_kind(doc: Dictionary, kind: String) -> Array:
	var out: Array = []
	for e: Dictionary in all(doc):
		if str((e["fx"] as Dictionary).get("kind", "")) == kind:
			out.append(e)
	return out


# --- placing ------------------------------------------------------------------------

## The wall nearest `p` (plan metres) within `tol`, its distance along it and the
## side `p` is on: {wall, at, side, d} or {}.
static func nearest_wall(plan: Dictionary, p: Vector2, tol: float = 0.45) -> Dictionary:
	var best: Dictionary = {}
	var best_d := tol
	var ids: Array = (plan["walls"] as Dictionary).keys()
	ids.sort()
	for wid: String in ids:
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		var q := Geometry2D.get_closest_point_to_segment(p, a, b)
		var d := q.distance_to(p)
		if d < best_d:
			best_d = d
			var dir := (b - a).normalized()
			var nrm := Vector2(-dir.y, dir.x)
			best = {"wall": wid, "at": a.distance_to(q), "d": d,
				"side": "l" if (p - q).dot(nrm) >= 0.0 else "r"}
	return best


## Adds a fixture; `p` is a plan point. A wall kind snaps to the nearest wall face
## on the side `p` is on; a ceiling or floor kind keeps `p`. Refuses (empty dict
## and `why`) where it cannot stand. -> {ok, id, why}.
static func add(doc: Dictionary, si: int, kind: String, p: Vector2, opts: Dictionary = {}) -> Dictionary:
	if not KINDS.has(kind):
		return {"ok": false, "id": "", "why": "Unknown fixture kind."}
	var plan := HouseDoc.storey(doc, si)
	var fx := {"kind": kind}
	for k: String in ["room", "circuit", "y"]:
		if opts.has(k):
			fx[k] = opts[k]
	var mount := mount_of(kind)
	if mount == "wall":
		var hit := nearest_wall(plan, p)
		if hit.is_empty():
			return {"ok": false, "id": "", "why": "A %s goes on a wall." % label_of(kind).to_lower()}
		var wlen := HousePlan.wall_len(plan, str(hit["wall"]))
		fx["wall"] = hit["wall"]
		fx["at"] = clampf(float(hit["at"]), 0.15, maxf(wlen - 0.15, 0.15))
		fx["side"] = hit["side"]
		if not fx.has("y"):
			fx["y"] = float((KINDS[kind] as Dictionary)["y"])
		for o_v: Variant in list(doc, si):
			var o: Dictionary = o_v
			if str(o.get("wall", "")) == str(fx["wall"]) and str(o.get("side", "")) == str(fx["side"]) \
					and absf(float(o.get("at", 0.0)) - float(fx["at"])) < 0.1 \
					and absf(float(o.get("y", 0.0)) - float(fx["y"])) < 0.1:
				return {"ok": false, "id": "", "why": "Something is already there."}
		if _in_opening(plan, str(fx["wall"]), float(fx["at"])):
			return {"ok": false, "id": "", "why": "That spot is a door or window."}
	else:
		if not _inside_footprint(doc, si, p):
			return {"ok": false, "id": "", "why": "Put it inside the house."}
		fx["p"] = [snappedf(p.x, 0.01), snappedf(p.y, 0.01)]
	if kind == "panel":
		fx["circuits"] = []
	var fid := HousePlan._new_id(plan, "f")
	fx["id"] = fid
	(plan["fixtures"] as Array).append(fx)
	return {"ok": true, "id": fid, "why": ""}


## Whether `add` would put a fixture at `p`, without putting it anywhere: {ok, why}.
static func check(doc: Dictionary, si: int, kind: String, p: Vector2) -> Dictionary:
	var r := add(doc.duplicate(true), si, kind, p)
	return {"ok": bool(r["ok"]), "why": str(r["why"])}


static func _in_opening(plan: Dictionary, wid: String, at: float) -> bool:
	for oid: String in HousePlan.openings_on(plan, wid):
		var o: Dictionary = plan["openings"][oid]
		if absf(float(o["at"]) - at) < float(o["w"]) * 0.5 + 0.05:
			return true
	return false


static func _inside_footprint(doc: Dictionary, si: int, p: Vector2) -> bool:
	var fp := HouseDoc.storey_footprint(doc, si)
	return fp.size() >= 3 and Geometry2D.is_point_in_polygon(p, fp)


static func remove(doc: Dictionary, fid: String) -> bool:
	for si in HouseDoc.count(doc):
		var plan := HouseDoc.storey(doc, si)
		var keep: Array = []
		var hit := false
		for fx_v: Variant in plan["fixtures"]:
			if str((fx_v as Dictionary).get("id", "")) == fid:
				hit = true
				continue
			keep.append(fx_v)
		if hit:
			plan["fixtures"] = keep
			# A panel's circuits go with it; its members forget them.
			for o_v: Variant in keep:
				var o: Dictionary = o_v
				if str(o.get("circuit", "")).begins_with(fid + "."):
					o.erase("circuit")
			return true
	return false


## Moves a fixture to plan point `p` (the same rules as `add`). Keeps its id.
static func move(doc: Dictionary, fid: String, p: Vector2) -> Dictionary:
	var e := find(doc, fid)
	if e.is_empty():
		return {"ok": false, "why": "No such fixture."}
	var si := int(e["storey"])
	var fx: Dictionary = e["fx"]
	var kind := str(fx["kind"])
	var plan := HouseDoc.storey(doc, si)
	if mount_of(kind) == "wall":
		var hit := nearest_wall(plan, p)
		if hit.is_empty():
			return {"ok": false, "why": "A %s goes on a wall." % label_of(kind).to_lower()}
		var wlen := HousePlan.wall_len(plan, str(hit["wall"]))
		fx["wall"] = hit["wall"]
		fx["at"] = clampf(float(hit["at"]), 0.15, maxf(wlen - 0.15, 0.15))
		fx["side"] = hit["side"]
	else:
		if not _inside_footprint(doc, si, p):
			return {"ok": false, "why": "Put it inside the house."}
		fx["p"] = [snappedf(p.x, 0.01), snappedf(p.y, 0.01)]
	return {"ok": true, "why": ""}


## Which fixture, if any, is within `tol` of plan point `p` on storey `si`.
static func pick(doc: Dictionary, si: int, p: Vector2, tol: float = 0.3) -> String:
	var best := ""
	var best_d := tol
	for fx_v: Variant in list(doc, si):
		var fx: Dictionary = fx_v
		var q := plan_point(doc, si, fx)
		var d := q.distance_to(p)
		if d < best_d:
			best_d = d
			best = str(fx["id"])
	return best


# --- geometry ---------------------------------------------------------------------

## A fixture's place in the plan (x, z metres).
static func plan_point(doc: Dictionary, si: int, fx: Dictionary) -> Vector2:
	if str(fx.get("wall", "")) == "" or not fx.has("at"):
		var a: Array = fx.get("p", [0.0, 0.0])
		return Vector2(float(a[0]), float(a[1]))
	var plan := HouseDoc.storey(doc, si)
	var wid := str(fx["wall"])
	if not (plan["walls"] as Dictionary).has(wid):
		return Vector2.ZERO
	var w: Dictionary = plan["walls"][wid]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	var dir := (b - a).normalized()
	var nrm := Vector2(-dir.y, dir.x) * (1.0 if str(fx.get("side", "l")) == "l" else -1.0)
	return a + dir * float(fx["at"]) + nrm * float(w["t"]) * 0.5


## {pos: faceplate seat, n: outward normal (into the room), cavity: the point behind
## it where a run through the structure starts, up: the faceplate's up}.
static func pose(doc: Dictionary, si: int, fx: Dictionary) -> Dictionary:
	var kind := str(fx.get("kind", "outlet"))
	var y0 := HouseDoc.storey_y(doc, si)
	var mount := mount_of(kind)
	if mount == "wall":
		var plan := HouseDoc.storey(doc, si)
		var wid := str(fx.get("wall", ""))
		if not (plan["walls"] as Dictionary).has(wid):
			return {}
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		var dir := (b - a).normalized()
		var nrm := Vector2(-dir.y, dir.x) * (1.0 if str(fx.get("side", "l")) == "l" else -1.0)
		var c := a + dir * float(fx.get("at", 0.0))
		var y := y0 + float(fx.get("y", float((KINDS[kind] as Dictionary)["y"])))
		var half := float(w["t"]) * 0.5
		return {"pos": Vector3(c.x + nrm.x * half, y, c.y + nrm.y * half), "n": Vector3(nrm.x, 0.0, nrm.y),
			"cavity": Vector3(c.x, y, c.y), "up": Vector3.UP, "mount": "wall"}
	var pt: Array = fx.get("p", [0.0, 0.0])
	var x := float(pt[0])
	var z := float(pt[1])
	if mount == "ceiling":
		var cy := HouseDoc.ceiling_y(doc, si)
		return {"pos": Vector3(x, cy, z), "n": Vector3.DOWN, "cavity": Vector3(x, cy + SEAT_Y_CAVITY, z),
			"up": Vector3(0.0, 0.0, 1.0), "mount": "ceiling"}
	return {"pos": Vector3(x, y0, z), "n": Vector3.UP, "cavity": Vector3(x, y0 - SEAT_Y_CAVITY, z),
		"up": Vector3(0.0, 0.0, 1.0), "mount": "floor"}


# --- ports --------------------------------------------------------------------------

## The handle ids a fixture's graph item exposes where a run lands on it.
static func port_handles(kind: String) -> Array:
	match kind:
		"outlet", "data":
			return ["input"]
		"switch":
			return ["input", "output"]
		"light":
			return ["input"]
		"panel":
			# Its breakers are bound to it too: every handle lands on the panel's face.
			var hs: Array = ["ac_in", "input", "output"]
			for i in PANEL_CIRCUITS:
				hs.append("circuit_%d" % i)
			return hs
		"tap":
			return ["res_in_0", "res_out_0"]
		"drain", "stack", "vent", "entry":
			return ["input", "output"]
	return ["input"]


## ConnectionPortDefs-shaped ports in the model frame for one fixture of the
## house record `rec` (`rec.building_spec.plan`), or all of them when `fid` is "".
## The normal is the wall's face normal (out of the wall, into the room).
static func connection_ports(rec: Dictionary, fid: String = "") -> Array:
	var out: Array = []
	var bs: Variant = rec.get("building_spec")
	if not (bs is Dictionary) or not ((bs as Dictionary).get("plan") is Dictionary):
		return out
	var doc := HouseDoc.normalize(((bs as Dictionary)["plan"] as Dictionary).duplicate(true))
	# ports are in the model's frame; a raised house's rooms stand higher in it
	var lift := HouseInteriorBuilder.house_lift_m(bs as Dictionary)
	for e: Dictionary in all(doc):
		var fx: Dictionary = e["fx"]
		if fid != "" and str(fx.get("id", "")) != fid:
			continue
		var ps := pose(doc, int(e["storey"]), fx)
		if ps.is_empty():
			continue
		var kind := str(fx["kind"])
		var dom := str((KINDS[kind] as Dictionary)["domain"])
		var pol := "ac" if dom == "power" else ("data" if dom == "data" else "resource")
		var rk := {"power": "electricity", "water": "water", "drain": "greywater", "air": "thermal",
			"data": "data"}.get(dom, "water") as String
		var pos: Vector3 = ps["pos"]
		var n: Vector3 = ps["n"]
		for h: String in port_handles(kind):
			out.append({"id": "hf_%s_%s" % [fx["id"], h], "label": label_of(kind), "handle_id": h,
				"polarity": pol, "resource_kind": rk, "x": pos.x, "y": pos.y + lift, "z": pos.z,
				"nx": n.x, "ny": n.y, "nz": n.z, "approach_m": 0.12,
				"preferred_conduit_type": preferred_conduit(kind, h)})
	return out


static func preferred_conduit(kind: String, handle: String = "") -> String:
	match kind:
		"outlet", "switch", "light", "panel":
			return "romex"
		"tap":
			return "pex_blue"
		"entry":
			return "pex_blue"
		"drain", "stack":
			return "abs_dwv"
		"vent":
			return "ducting"
		"data":
			return "ethernet"
	return ""


# --- meshes ------------------------------------------------------------------------

## Adds the faceplates, ceiling lights, panel, taps and drains of storey `si` to
## `m` as one "fixtures" surface.
static func emit(m: HouseMesh, doc: Dictionary, si: int) -> void:
	var plan_c := HouseDoc.storey(doc, si)
	var outer_ids_c: Array = HousePlan.outer_walls(plan_c) if not plan_c.is_empty() else []
	var outer_c: PackedVector2Array = HousePlan.outer_poly(plan_c) if not plan_c.is_empty() else PackedVector2Array()
	var fy_c := HouseDoc.storey_y(doc, si)
	for fx_v: Variant in list(doc, si):
		var fx: Dictionary = fx_v
		var ps := pose(doc, si, fx)
		if ps.is_empty():
			continue
		var kind := str(fx["kind"])
		var kd: Dictionary = KINDS[kind]
		var pos: Vector3 = ps["pos"]
		var n: Vector3 = ps["n"]
		var up: Vector3 = ps["up"]
		var side := n.cross(up).normalized()
		var w := float(kd["w"])
		var h := float(kd["h"])
		var col := COL_PLATE
		var depth := 0.012
		match kind:
			"panel":
				col = COL_PANEL
				depth = 0.09
			"tap":
				col = COL_METAL
				depth = 0.06
			"drain":
				col = COL_DRAIN
				depth = 0.006
			"light":
				col = COL_LIGHT
				depth = 0.06
			"vent":
				col = COL_METAL
				depth = 0.03
			"stack":
				col = COL_DRAIN
			"entry":
				col = COL_BLUE
				depth = 0.05
		# What a cutaway does with it (HouseCut): a ceiling fixture goes with the
		# ceiling, a wall fixture above the knee goes with its wall.
		m.c0 = Color(0, 0, 0, 0)
		var mount_c := str(ps.get("mount", ""))
		if mount_c == "ceiling":
			m.c0 = Color(0, 0, 0, float(HouseCut.ROLE_CEILING))
		elif mount_c == "wall" and pos.y - fy_c + h * 0.5 > HouseCut.KNEE_M:
			var info_c := HouseCut.wall_info(plan_c, str(fx.get("wall", "")), outer_ids_c, outer_c)
			var wn_c: Vector2 = info_c["n"]
			m.c0 = Color(wn_c.x, wn_c.y, float(info_c["kind"]), float(HouseCut.ROLE_WITH_WALL))
		var centre := pos + n * depth * 0.5
		var xf := Transform3D(Basis(side, up, n), centre)
		if kind == "light" or kind == "drain" or kind == "vent":
			# Round fixtures lie in the ceiling / floor plane: a flat plate.
			xf = Transform3D(Basis(Vector3.RIGHT, Vector3.UP, Vector3.BACK), centre)
			var r := w * 0.5
			var ang := PackedVector3Array()
			for i in 12:
				var t := TAU * float(i) / 12.0
				ang.append(pos + Vector3(cos(t) * r, 0.0, sin(t) * r) + n * (depth if kind == "light" else 0.004))
			for i in 12:
				m.tri("fixtures", pos + n * (depth if kind == "light" else 0.004), ang[i], ang[(i + 1) % 12], n, col)
			continue
		m.obox("fixtures", xf, Vector3(w, h, depth), col)


# --- rooms ---------------------------------------------------------------------------

## A plan point just inside the room a fixture serves (a wall fixture's face point
## moved into the room).
static func room_point(doc: Dictionary, si: int, fx: Dictionary) -> Vector2:
	var ps := pose(doc, si, fx)
	if ps.is_empty():
		return Vector2.ZERO
	var pos: Vector3 = ps["pos"]
	var n: Vector3 = ps["n"]
	return Vector2(pos.x + n.x * 0.25, pos.z + n.z * 0.25)


## A stable key for the room holding plan point `p`: its node ids, sorted, or "".
static func room_key(plan: Dictionary, p: Vector2) -> String:
	var r := HousePlan.room_at(plan, p)
	if r.is_empty():
		return ""
	var ids: Array = (r["nodes"] as Array).duplicate()
	ids.sort()
	return ",".join(PackedStringArray(ids))


static func room_of(doc: Dictionary, si: int, fx: Dictionary) -> Dictionary:
	return HousePlan.room_at(HouseDoc.storey(doc, si), room_point(doc, si, fx))


# --- circuits ------------------------------------------------------------------------

## Puts `members` (outlets, lights, switches) on a new circuit of panel `panel_id`.
## -> the circuit id ("f7.1"), "" when the panel is full or not a panel.
static func add_circuit(doc: Dictionary, panel_id: String, members: Array, amps: float = DEFAULT_AMPS) -> String:
	var pe := find(doc, panel_id)
	if pe.is_empty() or str((pe["fx"] as Dictionary).get("kind", "")) != "panel":
		return ""
	var panel: Dictionary = pe["fx"]
	var cs: Array = panel.get("circuits", []) as Array
	if cs.size() >= PANEL_CIRCUITS:
		return ""
	var n := 1
	for c_v: Variant in cs:
		n = maxi(n, int(str((c_v as Dictionary)["id"]).get_slice(".", 1)) + 1)
	var cid := "%s.%d" % [panel_id, n]
	cs.append({"id": cid, "amps": amps, "name": "Circuit %d" % (cs.size() + 1)})
	panel["circuits"] = cs
	for m_v: Variant in members:
		var me := find(doc, str(m_v))
		if me.is_empty():
			continue
		var kind := str((me["fx"] as Dictionary).get("kind", ""))
		if kind in ["outlet", "light", "switch"]:
			(me["fx"] as Dictionary)["circuit"] = cid
	return cid


static func remove_circuit(doc: Dictionary, cid: String) -> bool:
	var pid := cid.get_slice(".", 0)
	var pe := find(doc, pid)
	if pe.is_empty():
		return false
	var panel: Dictionary = pe["fx"]
	var keep: Array = []
	var hit := false
	for c_v: Variant in panel.get("circuits", []):
		if str((c_v as Dictionary)["id"]) == cid:
			hit = true
		else:
			keep.append(c_v)
	panel["circuits"] = keep
	for e: Dictionary in all(doc):
		if str((e["fx"] as Dictionary).get("circuit", "")) == cid:
			(e["fx"] as Dictionary).erase("circuit")
	return hit


static func circuit_members(doc: Dictionary, cid: String) -> Array:
	var out: Array = []
	for e: Dictionary in all(doc):
		if str((e["fx"] as Dictionary).get("circuit", "")) == cid:
			out.append(str((e["fx"] as Dictionary)["id"]))
	return out


## The circuit a fixture is on and its panel: {circuit, panel, amps, index} or {}.
static func circuit_of(doc: Dictionary, fid: String) -> Dictionary:
	var e := find(doc, fid)
	if e.is_empty():
		return {}
	var cid := str((e["fx"] as Dictionary).get("circuit", ""))
	if cid == "":
		return {}
	var pe := find(doc, cid.get_slice(".", 0))
	if pe.is_empty():
		return {}
	var i := 0
	for c_v: Variant in (pe["fx"] as Dictionary).get("circuits", []):
		if str((c_v as Dictionary)["id"]) == cid:
			return {"circuit": cid, "panel": str(cid.get_slice(".", 0)), "amps": float((c_v as Dictionary)["amps"]),
				"index": i, "name": str((c_v as Dictionary).get("name", ""))}
		i += 1
	return {}


## How a circuit is wired: [{from, to}] with `from` = "panel" | a switch's fixture id.
## A light with a switch of its room on the same circuit hangs off that switch.
static func circuit_wiring(doc: Dictionary, cid: String) -> Array:
	var members := circuit_members(doc, cid)
	var switches: Dictionary = {}   # room key -> switch id
	for fid: String in members:
		var e := find(doc, fid)
		var fx: Dictionary = e["fx"]
		if str(fx["kind"]) == "switch":
			var plan := HouseDoc.storey(doc, int(e["storey"]))
			var k := room_key(plan, room_point(doc, int(e["storey"]), fx))
			if k != "" and not switches.has(k):
				switches[k] = fid
	var out: Array = []
	for fid: String in members:
		var e := find(doc, fid)
		var fx: Dictionary = e["fx"]
		var src := "panel"
		if str(fx["kind"]) == "light":
			var plan := HouseDoc.storey(doc, int(e["storey"]))
			var k := room_key(plan, room_point(doc, int(e["storey"]), fx))
			if k != "" and switches.has(k):
				src = str(switches[k])
		out.append({"from": src, "to": fid})
	return out


# --- graph items ---------------------------------------------------------------------

## The graph item a fixture becomes: {type, width, height, specs}. `house_name`
## prefixes its name; `bound_prop_id` binds it to the house.
static func item_for(fx: Dictionary, house_id: String, label: String) -> Dictionary:
	var kind := str(fx.get("kind", "outlet"))
	var nm := "%s · %s" % [label_of(kind), str(fx.get("id", ""))]
	var specs := {"name": nm, "bound_prop_id": house_id, "house_fixture": str(fx.get("id", "")),
		"house_kind": kind}
	var type := str((KINDS[kind] as Dictionary)["type"])
	var size := Vector2(110, 80)
	match kind:
		"outlet":
			specs.merge({"max_watts": 0.0, "avg_watts": 0.0, "current_state": "on", "requested_state": "on"})
		"light":
			specs.merge({"max_watts": 12.0, "avg_watts": 10.0, "current_state": "on", "requested_state": "on",
				"signature_family": "steady"})
		"switch":
			specs.merge(BreakerTrip.make_specs(nm, 30.0))
			specs["house_switch"] = true
			size = Vector2(80, 90)
		"panel":
			specs.merge({"passthrough": true, "channel_count": PANEL_CIRCUITS, "main_on": true,
				"main_amps": 100.0, "max_amps_per_circuit": 20.0, "cost": 320.0})
			for i in PANEL_CIRCUITS:
				specs["c%d_name" % i] = "Circuit %d" % (i + 1)
				specs["c%d_power_w" % i] = 0.0
				specs["c%d_on" % i] = true
			size = Vector2(170, 150)
		"tap":
			specs.merge({"role": "flowctl", "ctl_kind": "valve", "ctl_resource": "water", "max_rate": 600.0,
				"open": 1.0, "requested_state": "off", "efficiency": 1.0, "unit_ops": [], "watts": 0.0,
				"energy_source": "", "throttle": false, "cost": 18.0,
				"inputs": [{"kind": "water", "rate": 600.0, "unit": "L/h"}],
				"outputs": [{"kind": "water", "rate": 600.0, "unit": "L/h"}]})
			size = Vector2(130, 110)
		"entry":
			specs.merge({"resource_kind": "water", "capacity_qty": STORE_L, "capacity_unit": "L", "level": 1.0,
				"unlimited_capacity": true, "allow_negative": true, "cost": 0.0})
			size = Vector2(90, 100)
		"drain":
			specs.merge({"resource_kind": "greywater", "capacity_qty": 5.0, "capacity_unit": "L", "level": 0.0,
				"cost": 0.0})
			size = Vector2(90, 100)
		"stack":
			specs.merge({"resource_kind": "greywater", "capacity_qty": STORE_L, "capacity_unit": "L", "level": 0.0,
				"unlimited_capacity": true, "outlet_sink": true, "cost": 0.0})
			size = Vector2(90, 100)
		"vent":
			specs.merge({"resource_kind": "thermal", "capacity_qty": 100.0, "capacity_unit": "kWh", "level": 0.0,
				"cost": 0.0})
			size = Vector2(90, 100)
		"data":
			specs.merge({"max_watts": 0.0, "avg_watts": 0.0, "net_role": "client", "current_state": "on",
				"requested_state": "on"})
	return {"type": type, "width": size.x, "height": size.y, "specs": specs}


## The conduit type and graph polarity a run between two fixture kinds uses, or {}
## when the pair is not a service ("outlet" to "outlet" is nothing).
static func run_kind(a_kind: String, b_kind: String) -> Dictionary:
	var pair := [a_kind, b_kind]
	if pair.has("entry") and pair.has("tap"):
		return {"conduit": "pex_blue", "polarity": "resource", "resource": "water", "service": "water"}
	if pair.has("drain") and pair.has("stack"):
		return {"conduit": "abs_dwv", "polarity": "resource", "resource": "greywater", "service": "drain"}
	if a_kind == "vent" and b_kind == "vent":
		return {"conduit": "ducting", "polarity": "resource", "resource": "thermal", "service": "duct"}
	if a_kind == "data" and b_kind == "data":
		return {"conduit": "ethernet", "polarity": "data", "resource": "", "service": "data"}
	return {}


## A room's rule-of-thumb duct: {cfm, size_in, registers, note}.
static func duct_for_room(room_m2: float) -> Dictionary:
	var cfm := HouseZones.duct_cfm(room_m2)
	return {"cfm": snappedf(cfm, 1.0), "size_in": HouseZones.duct_size_in(cfm),
		"registers": HouseZones.duct_registers(cfm), "note": HouseZones.DUCT_NOTE}
