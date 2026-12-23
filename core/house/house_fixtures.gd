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
	"tap_hot": {"label": "Hot tap", "icon": "droplet", "mount": "wall", "y": 0.9, "domain": "hot",
		"type": "processor", "w": 0.08, "h": 0.1},
	"heater": {"label": "Water heater", "icon": "flame", "mount": "wall", "y": 1.4, "domain": "hot",
		"type": "processor", "w": 0.45, "h": 0.7},
	"gas": {"label": "Gas tap", "icon": "flame", "mount": "wall", "y": 0.2, "domain": "gas",
		"type": "processor", "w": 0.06, "h": 0.08},
	"gas_entry": {"label": "Gas entry", "icon": "flame", "mount": "wall", "y": 0.6, "domain": "gas",
		"type": "resource", "w": 0.16, "h": 0.2},
	"roof_vent": {"label": "Roof vent", "icon": "wind", "mount": "ceiling", "y": 0.0, "domain": "drain",
		"type": "resource", "w": 0.08, "h": 0.08},
	# backup power (F-061 P3a); meter and inlet go on an outside wall,
	# their height set from the ground outside (HouseBackupParts.seat)
	"meter": {"label": "Meter", "icon": "gauge", "mount": "wall", "y": 1.5, "domain": "power",
		"type": "acbreaker", "w": 0.33, "h": 0.43, "outside": true},
	"gen_inlet": {"label": "Generator inlet", "icon": "plug", "mount": "wall", "y": 0.9, "domain": "power",
		"type": "acbreaker", "w": 0.15, "h": 0.2, "outside": true},
	"transfer_switch": {"label": "Transfer switch", "icon": "zap", "mount": "wall", "y": 1.4, "domain": "power",
		"type": "acbreaker", "w": 0.36, "h": 0.48},
	# a home battery and its inverter in one wall unit (F-061 P7): about 30 x 45 x 6 in [E]
	"home_battery": {"label": "Home battery", "icon": "battery-charging", "mount": "wall", "y": 0.9, "domain": "power",
		"type": "acbreaker", "w": 0.75, "h": 1.15},
	# a gas furnace (F-061 P5): wired straight in on a circuit of its own, drawn by the
	# furnace standing there (a Furnish module), so its fixture is only where the cable lands
	"furnace": {"label": "Furnace", "icon": "flame", "mount": "wall", "y": 0.9, "domain": "power",
		"type": "appliance", "w": 0.12, "h": 0.12},
}

const ORDER := ["outlet", "switch", "light", "panel", "tap", "tap_hot", "heater", "drain", "stack", "vent", "data", "entry",
	"gas", "gas_entry"]
const SEAT_Y_CAVITY := 0.08    ## a ceiling fixture's cavity point above the ceiling, a drain's below the floor
const STORE_L := 1.0e9
const PANEL_CIRCUITS := 8
const PANEL_MAX := 40          ## the biggest panel the automatic wiring makes
const DEFAULT_AMPS := 15.0
const OUTLET_W := 180.0        ## the load a "test load" row puts on an outlet by default

const COL_PLATE := Color(0.92, 0.91, 0.86)
const COL_PANEL := Color(0.55, 0.57, 0.60)
const COL_METAL := Color(0.72, 0.74, 0.77)
const COL_METER := Color(0.68, 0.70, 0.66)
const COL_INLET := Color(0.80, 0.80, 0.77)
const COL_SWITCH_BOX := Color(0.62, 0.63, 0.64)
const COL_BATTERY := Color(0.88, 0.88, 0.86)
const COL_CONDUIT := Color(0.58, 0.60, 0.60)
const COL_BLUE := Color(0.25, 0.45, 0.80)
const COL_DRAIN := Color(0.30, 0.31, 0.33)
const COL_HOT := Color(0.78, 0.26, 0.22)
const COL_GAS := Color(0.80, 0.62, 0.22)
const COL_LIGHT := Color(1.0, 0.96, 0.82)


static func known(kind: String) -> bool:
	return KINDS.has(kind)


static func mount_of(kind: String) -> String:
	return str((KINDS.get(kind, {}) as Dictionary).get("mount", "wall"))


## How one fixture is mounted. A wall kind with no wall (the sink of an island)
## comes up through the floor.
static func mount_for(fx: Dictionary) -> String:
	if str(fx.get("wall", "")) != "":
		return "wall"
	var m := mount_of(str(fx.get("kind", "outlet")))
	return "floor" if m == "wall" else m


## How many circuits a panel holds.
static func panel_slots(fx: Dictionary) -> int:
	return maxi(int(fx.get("slots", PANEL_CIRCUITS)), PANEL_CIRCUITS)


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


## A fixture id no storey has (each plan counts its own ids, and the graph knows a
## fixture by its id alone). `avoid`: more ids that are spoken for.
static func new_id(doc: Dictionary, si: int, avoid: Array = []) -> String:
	var plan := HouseDoc.storey(doc, si)
	var fid := HousePlan._new_id(plan, "f")
	while avoid.has(fid) or not find(doc, fid).is_empty():
		fid = HousePlan._new_id(plan, "f")
	return fid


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
		if bool((KINDS[kind] as Dictionary).get("outside", false)) \
				and HouseBackupParts.outside_side(plan, str(fx["wall"])) != str(fx["side"]):
			return {"ok": false, "id": "", "why": "A %s goes on the outside of an outer wall." % label_of(kind).to_lower()}
	else:
		if not _inside_footprint(doc, si, p):
			return {"ok": false, "id": "", "why": "Put it inside the house."}
		fx["p"] = [snappedf(p.x, 0.01), snappedf(p.y, 0.01)]
	if kind == "panel":
		fx["circuits"] = []
	var fid := new_id(doc, si)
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
				var ak := str((fx_v as Dictionary).get("akey", ""))
				if ak.get_slice(":", 0) in ["wall", "light", "switch"]:
					var sv: Dictionary = doc["services"] if doc.get("services") is Dictionary else {}
					var sk: Array = sv.get("skip", []) as Array
					sk.append(ak)                    # HouseAutowire does not put it back
					sv["skip"] = sk
					doc["services"] = sv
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
		if bool((KINDS[kind] as Dictionary).get("outside", false)) \
				and HouseBackupParts.outside_side(plan, str(hit["wall"])) != str(hit["side"]):
			return {"ok": false, "why": "A %s goes on the outside of an outer wall." % label_of(kind).to_lower()}
		var wlen := HousePlan.wall_len(plan, str(hit["wall"]))
		fx["wall"] = hit["wall"]
		fx["at"] = clampf(float(hit["at"]), 0.15, maxf(wlen - 0.15, 0.15))
		fx["side"] = hit["side"]
		if not fx.has("y"):
			fx["y"] = float((KINDS[kind] as Dictionary)["y"])
		fx.erase("p")
	else:
		if not _inside_footprint(doc, si, p):
			return {"ok": false, "why": "Put it inside the house."}
		fx["p"] = [snappedf(p.x, 0.01), snappedf(p.y, 0.01)]
	fx.erase("auto")                 # moved by hand: the automatic wiring leaves it there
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
	var mount := mount_for(fx)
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
			for i in PANEL_MAX:
				hs.append("circuit_%d" % i)
			return hs
		"tap", "tap_hot", "gas":
			return ["res_in_0", "res_out_0"]
		"heater":
			return ["res_in_0", "res_out_0", "power_in"]
		"drain", "stack", "vent", "entry", "gas_entry", "roof_vent":
			return ["input", "output"]
		"meter", "gen_inlet", "transfer_switch", "home_battery":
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
	var by_id := _ports_of(bs as Dictionary)
	if fid != "":
		return (by_id.get(fid, []) as Array).duplicate(true)
	for id: String in by_id:
		out.append_array((by_id[id] as Array).duplicate(true))
	return out


const PORTS_RECHECK_MS := 250
## [plan dictionary, its hash, the lift, when last checked (ms), {fixture id: ports}, fixtures], newest first.
static var _ports_cache: Array = []


## Every fixture's ports of one house, kept while its plan stays the same. A wired house has a
## hundred runs and the wires, the plugs and the crosshair all ask for their ends many times a
## second: working the plan through for each made a frame 200 ms long.
static func _ports_of(bs: Dictionary) -> Dictionary:
	var raw: Dictionary = bs["plan"]
	var now := Time.get_ticks_msec()
	# ports are in the model's frame; a raised house's rooms stand higher in it
	var lift := HouseInteriorBuilder.house_lift_m(bs)
	var h := 0
	for i in _ports_cache.size():
		var e: Array = _ports_cache[i]
		if not is_same(e[0], raw) or float(e[2]) != lift:
			continue
		if now - int(e[3]) < PORTS_RECHECK_MS and int(e[5]) == _count_raw(raw):
			return e[4]
		h = raw.hash()
		if h == int(e[1]):
			e[3] = now
			return e[4]
		_ports_cache.remove_at(i)
		break
	var made := _ports_now(HouseDoc.normalize(raw.duplicate(true)), lift)
	_ports_cache.push_front([raw, h if h != 0 else raw.hash(), lift, now, made, _count_raw(raw)])
	if _ports_cache.size() > 8:
		_ports_cache.pop_back()
	return made


## How many fixtures a plan holds as it stands: an added one is seen at once.
static func _count_raw(raw: Dictionary) -> int:
	var n := (raw.get("fixtures", []) as Array).size()
	for st: Variant in raw.get("storeys", []):
		n += ((st as Dictionary).get("fixtures", []) as Array).size()
	return n


static func _ports_now(doc: Dictionary, lift: float) -> Dictionary:
	var by_id := {}
	for e: Dictionary in all(doc):
		var fx: Dictionary = e["fx"]
		var out: Array = []
		var ps := pose(doc, int(e["storey"]), fx)
		if ps.is_empty():
			continue
		var kind := str(fx["kind"])
		var dom := str((KINDS[kind] as Dictionary)["domain"])
		var pol := "ac" if dom == "power" else ("data" if dom == "data" else "resource")
		var rk := {"power": "electricity", "water": "water", "drain": "greywater", "air": "thermal",
			"data": "data", "hot": "hot_water", "gas": "propane"}.get(dom, "water") as String
		var pos: Vector3 = ps["pos"]
		var n: Vector3 = ps["n"]
		var at := _panel_port_points(fx, ps) if kind == "panel" else {}
		for h: String in port_handles(kind):
			var hp: Vector3 = at.get(h, pos)
			var hn: Vector3 = ps.get("up", Vector3.UP) if at.has(h) else n
			out.append({"id": "hf_%s_%s" % [fx["id"], h], "label": label_of(kind), "handle_id": h,
				"polarity": "ac" if h == "power_in" else pol, "resource_kind": rk, "x": hp.x, "y": hp.y + lift, "z": hp.z,
				"nx": hn.x, "ny": hn.y, "nz": hn.z, "approach_m": 0.05 if at.has(h) else 0.12,
				"preferred_conduit_type": preferred_conduit(kind, h)})
		by_id[str(fx.get("id", ""))] = out
	return by_id


## Where a panel's cables land (F-061 P1): `circuit_k` on the lug of circuit k's breaker,
## `ac_in` on the main lugs at the top of the box. {handle: house point}.
static func _panel_port_points(fx: Dictionary, ps: Dictionary) -> Dictionary:
	var lc := LoadCenter.of(fx)
	if LoadCenter.read_only(lc):
		return {}
	var fr := LoadCenter.frame_of(lc, ps)
	var out := {"ac_in": LoadCenter.to_house(fr, Vector3(0.0, LoadCenter.rows_top(lc) + LoadCenter.MAIN_GAP_M + LoadCenter.MAIN_H_M * 0.5,
		LoadCenter.TERMINAL_Z_M))}
	var k := 0
	for c_v: Variant in fx.get("circuits", []):
		var b := LoadCenter.breaker_of(lc, str((c_v as Dictionary)["id"]))
		if not b.is_empty() and k < PANEL_MAX:
			out["circuit_%d" % k] = LoadCenter.to_house(fr, LoadCenter.terminal(lc, b))
		k += 1
	return out


static func preferred_conduit(kind: String, handle: String = "") -> String:
	match kind:
		"outlet", "switch", "light", "panel", "furnace":
			return "romex"
		"meter", "gen_inlet", "transfer_switch", "home_battery":
			return "romex"
		"tap":
			return "pex_blue"
		"entry":
			return "pex_blue"
		"tap_hot", "heater":
			return "pex_red"
		"gas", "gas_entry":
			return "gas_iron"
		"drain", "stack", "roof_vent":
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
		if kind == "roof_vent" or (kind in ["heater", "furnace"] and bool(fx.get("placed", false))):
			continue                     # drawn by its pipe, or by the heater standing there
		match kind:
			"panel":
				if not LoadCenter.read_only(LoadCenter.of(fx)):
					continue             # LoadCenterNode draws it (F-061 P2a)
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
			"tap_hot":
				col = COL_HOT
				depth = 0.06
			"heater":
				depth = 0.24
			"gas":
				col = COL_GAS
				depth = 0.05
			"gas_entry":
				col = COL_GAS
				depth = 0.12
			"meter":
				col = COL_METER
				depth = 0.16
			"gen_inlet":
				col = COL_INLET
				depth = 0.08
			"transfer_switch":
				col = COL_SWITCH_BOX
				depth = 0.1
			"home_battery":
				col = COL_BATTERY
				depth = 0.15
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
		if kind == "light" or kind == "vent" or (kind == "drain" and mount_c == "floor"):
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
		if kind in ["meter", "gen_inlet", "transfer_switch", "home_battery"]:
			_backup_detail(m, kind, xf, w, h, depth, pos.y - float(fx.get("h_ground", kd["y"])))


## The parts of a backup-power fixture past its box (F-061 P3a/b): a meter's socket with its
## glass dome, ring and the conduit down into the ground (`ground_y`, plan frame); an
## inlet's weatherproof box with its flip lid held open and the round twist-lock socket;
## a transfer switch's grey box with its window over the meters and its handle.
static func _backup_detail(m: HouseMesh, kind: String, xf: Transform3D, w: float, h: float, depth: float,
		ground_y: float = NAN) -> void:
	var b := xf.basis
	var face := xf.origin + b.z * depth * 0.5
	match kind:
		"meter":
			var c := face + b.y * h * 0.08
			cylinder(m, "fixtures", c, b.z, b.x, 0.088, 0.11, Color(0.84, 0.88, 0.90))
			cylinder(m, "fixtures", c, b.z, b.x, 0.097, 0.018, Color(0.55, 0.57, 0.58))
			# the dial behind the glass
			cylinder(m, "fixtures", c + b.z * 0.02, b.z, b.x, 0.07, 0.004, Color(0.95, 0.95, 0.92))
			# a lock seal at the ring's foot
			m.obox("fixtures", Transform3D(b, c - b.y * 0.1 + b.z * 0.01), Vector3(0.018, 0.012, 0.02), Color(0.75, 0.15, 0.1))
			# conduit from the socket's foot down the wall into the ground
			var top := xf.origin - b.y * h * 0.5
			var bot_y := ground_y - 0.3 if not is_nan(ground_y) else top.y - 1.2
			if top.y - bot_y > 0.1:
				var cp := top + b.z * 0.0
				cylinder(m, "fixtures", Vector3(cp.x, bot_y, cp.z), Vector3.UP, b.x, 0.03, top.y - bot_y, COL_CONDUIT)
				for k in 2:                 # straps holding it to the wall
					var sy := lerpf(top.y, bot_y + 0.3, 0.3 + 0.4 * float(k))
					m.obox("fixtures", Transform3D(b, Vector3(cp.x, sy, cp.z)), Vector3(0.09, 0.02, 0.07), COL_CONDUIT.darkened(0.2))
		"gen_inlet":
			# the recess round the socket, the socket and its three blades' slots
			var c := face + b.y * h * (-0.06)
			cylinder(m, "fixtures", c, b.z, b.x, 0.052, 0.006, Color(0.2, 0.2, 0.2))
			cylinder(m, "fixtures", c, b.z, b.x, 0.044, 0.022, Color(0.12, 0.12, 0.12))
			for k in 4:
				var ang := TAU * float(k) / 4.0 + 0.4
				var sp := c + b.z * 0.023 + (b.x * cos(ang) + b.y * sin(ang)) * 0.024
				m.obox("fixtures", Transform3D(b.rotated(b.z, ang), sp), Vector3(0.012, 0.004, 0.002), Color(0.55, 0.48, 0.30))
			# the hinge at the top and the lid held open, out and up
			var hinge := face + b.y * h * 0.46
			m.obox("fixtures", Transform3D(b, hinge), Vector3(w * 0.9, 0.012, 0.012), COL_INLET.darkened(0.25))
			var lid_b := b.rotated(b.x, -1.15)
			m.obox("fixtures", Transform3D(lid_b, hinge + lid_b.y * h * 0.48 + lid_b.z * 0.006),
				Vector3(w * 0.92, h * 0.92, 0.012), COL_INLET.darkened(0.08))
			# the rating plate under the socket
			m.obox("fixtures", Transform3D(b, face + b.y * (-h * 0.38) + b.z * 0.002), Vector3(w * 0.6, 0.02, 0.003), Color(0.25, 0.25, 0.25))
		"transfer_switch":
			# a manual transfer switch: a row of small circuit switches behind a clear window in the
			# lower half, a rating plate above, the throw lever down the right side, a conduit
			# nipple at the top
			m.obox("fixtures", Transform3D(b, face + b.y * h * 0.26 + b.z * 0.003), Vector3(w * 0.62, h * 0.14, 0.004),
				Color(0.86, 0.86, 0.82))
			m.obox("fixtures", Transform3D(b, face - b.y * h * 0.12 + b.z * 0.004), Vector3(w * 0.74, h * 0.3, 0.006),
				Color(0.20, 0.23, 0.25))
			for k in 6:
				var sx := lerpf(-w * 0.29, w * 0.29, float(k) / 5.0)
				m.obox("fixtures", Transform3D(b, face - b.y * h * 0.12 + b.x * sx + b.z * 0.012),
					Vector3(0.022, 0.05, 0.012), Color(0.12, 0.12, 0.12))
			var lever := xf.origin + b.x * (w * 0.5 + 0.02) + b.z * (depth * 0.1)
			m.obox("fixtures", Transform3D(b, lever), Vector3(0.025, 0.06, 0.05), Color(0.35, 0.35, 0.36))
			m.obox("fixtures", Transform3D(b.rotated(b.x, -0.5), lever + b.y * 0.07 + b.z * 0.03),
				Vector3(0.02, 0.15, 0.02), Color(0.15, 0.15, 0.15))
			cylinder(m, "fixtures", xf.origin + b.y * h * 0.5, b.y, b.x, 0.022, 0.06, COL_CONDUIT)
		"home_battery":
			# a smooth cabinet: a recessed seam a hand's width in, a thin status strip near the
			# top, the conduit and its disconnect switch out of the bottom right
			var seam := Color(0.70, 0.70, 0.68)
			m.obox("fixtures", Transform3D(b, face + b.z * 0.001 + b.x * (-w * 0.5 + 0.12)), Vector3(0.006, h * 0.9, 0.002), seam)
			m.obox("fixtures", Transform3D(b, face + b.y * h * 0.36 + b.z * 0.003), Vector3(w * 0.36, 0.012, 0.004),
				Color(0.20, 0.62, 0.95))
			m.obox("fixtures", Transform3D(b, face + b.y * (-h * 0.42) + b.z * 0.002), Vector3(w * 0.34, 0.03, 0.003),
				Color(0.50, 0.50, 0.50))
			var box_c := xf.origin + b.x * (w * 0.5 + 0.1) - b.y * (h * 0.3)
			m.obox("fixtures", Transform3D(b, box_c), Vector3(0.14, 0.22, 0.1), COL_SWITCH_BOX)
			m.obox("fixtures", Transform3D(b, box_c + b.z * 0.06), Vector3(0.03, 0.08, 0.03), Color(0.75, 0.16, 0.14))
			cylinder(m, "fixtures", xf.origin - b.y * h * 0.5 + b.x * (w * 0.3), -b.y, b.x, 0.02, 0.08, COL_CONDUIT)


## A closed cylinder from `base` out along `axis` (`len`), radius `r`; `side` any vector
## across the axis. 16 sides.
static func cylinder(m: HouseMesh, surface: String, base: Vector3, axis: Vector3, side: Vector3, r: float,
		len: float, col: Color) -> void:
	var ax := axis.normalized()
	var u := (side - ax * side.dot(ax)).normalized()
	var v := ax.cross(u)
	var top := base + ax * len
	var n_s := 16
	for i in n_s:
		var t0 := TAU * float(i) / float(n_s)
		var t1 := TAU * float(i + 1) / float(n_s)
		var d0 := u * cos(t0) + v * sin(t0)
		var d1 := u * cos(t1) + v * sin(t1)
		var mid := (d0 + d1).normalized()
		m.quad(surface, base + d0 * r, base + d1 * r, top + d1 * r, top + d0 * r, mid, col)
		m.tri(surface, top, top + d0 * r, top + d1 * r, ax, col)
		m.tri(surface, base, base + d1 * r, base + d0 * r, -ax, col)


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
	var typed_lc: Variant = panel.get("load_center")
	if cs.size() >= (PANEL_MAX if typed_lc is Dictionary else panel_slots(panel)):
		return ""
	var n := 1
	for c_v: Variant in cs:
		n = maxi(n, int(str((c_v as Dictionary)["id"]).get_slice(".", 1)) + 1)
	var cid := "%s.%d" % [panel_id, n]
	var cname := "Circuit %d" % (cs.size() + 1)
	if typed_lc is Dictionary:          # a panel as built: only where a breaker fits
		var lc := LoadCenter.normalize(typed_lc as Dictionary)
		if LoadCenter.read_only(lc) or LoadCenter.assign_free(lc, cid, 1, amps, cname).is_empty():
			return ""
		panel["load_center"] = lc
	cs.append({"id": cid, "amps": amps, "name": cname})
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
	var was_auto := false
	for c_v: Variant in panel.get("circuits", []):
		if str((c_v as Dictionary)["id"]) == cid:
			hit = true
			was_auto = bool((c_v as Dictionary).get("auto", false))
		else:
			keep.append(c_v)
	panel["circuits"] = keep
	# an automatic circuit is taken out only to be made again: its breaker keeps its space
	if hit and not was_auto and panel.get("load_center") is Dictionary:
		panel["load_center"] = LoadCenter.sync_breakers(LoadCenter.normalize(panel["load_center"] as Dictionary), keep)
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
	var planned: Array = []
	for r_v: Variant in doc.get("runs", []):          # HouseAutowire's own cables, box to box
		var r: Dictionary = r_v
		if str(r.get("circuit", "")) == cid:
			planned.append({"from": str(r["from"]) if str(r["from"]) != "" else "panel", "to": str(r["to"])})
	if not planned.is_empty():
		return planned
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
		if str(fx["kind"]) == "light" and members.has(str(fx.get("switch", ""))):
			src = str(fx["switch"])
		elif str(fx["kind"]) == "light":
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
	var what := str(fx.get("name", ""))
	var nm := "%s · %s" % [label_of(kind), what if what != "" else str(fx.get("id", ""))]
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
		"furnace":
			# the blower and igniter; the house's power model (HousePowerModel) runs it by the
			# thermostat, so on the site's graph it bills about its winter average [E]
			var run_w := float(fx.get("run_w", 600.0))
			specs.merge({"max_watts": run_w, "avg_watts": run_w * 0.45, "run_w": run_w,
				"surge_x": float(fx.get("surge_x", 3.0)), "input_btuh": float(fx.get("input_btuh", 60000.0)),
				"efficiency": float(fx.get("efficiency", 0.8)), "house_furnace": true, "use": "thermostat",
				"current_state": "on", "requested_state": "on", "cost": 3200.0})
			size = Vector2(120, 100)
		"switch":
			specs.merge(BreakerTrip.make_specs(nm, 30.0))
			specs["house_switch"] = true
			size = Vector2(80, 90)
		"panel":
			specs.merge(panel_specs(fx))
			size = Vector2(170, 150)
		"tap", "tap_hot", "gas":
			var res: String = {"tap": "water", "tap_hot": "hot_water", "gas": "propane"}[kind]
			var rate := 600.0 if kind != "gas" else 2.0
			var unit := "L/h" if kind != "gas" else "kg/h"
			specs.merge({"role": "flowctl", "ctl_kind": "valve", "ctl_resource": res, "max_rate": rate,
				"open": 1.0, "requested_state": "off", "efficiency": 1.0, "unit_ops": [], "watts": 0.0,
				"energy_source": "", "throttle": false, "cost": 18.0,
				"inputs": [{"kind": res, "rate": rate, "unit": unit}],
				"outputs": [{"kind": res, "rate": rate, "unit": unit}]})
			size = Vector2(130, 110)
		"heater":
			# the library's Water Heater, switched off: a house with no tanks on its taps makes nothing
			specs.merge({"watts": 4500.0, "cost": 500.0, "unit_ops": ["heating"], "energy_source": "ac",
				"efficiency": 0.98, "energy_wh_per_unit": 112.5, "requested_state": "off",
				"inputs": [{"kind": "water", "rate": 40.0, "unit": "L/h"}],
				"outputs": [{"kind": "hot_water", "rate": 40.0, "unit": "L/h"}]})
			size = Vector2(130, 120)
		"gas_entry":
			specs.merge({"resource_kind": "propane", "capacity_qty": STORE_L, "capacity_unit": "kg", "level": 1.0,
				"unlimited_capacity": true, "allow_negative": true, "cost": 0.0})
			size = Vector2(90, 100)
		"roof_vent":
			specs.merge({"resource_kind": "greywater", "capacity_qty": 1.0, "capacity_unit": "L", "level": 0.0,
				"cost": 0.0})
			size = Vector2(90, 100)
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
		"meter", "gen_inlet", "transfer_switch", "home_battery":
			# they stand open on the graph: the house's timeline (F-061 P4) decides who has power
			var amps: float = {"meter": 100.0, "gen_inlet": 30.0, "transfer_switch": 30.0, "home_battery": 30.0}[kind]
			specs.merge(BreakerTrip.make_specs(nm, amps, false,
				{"meter": 0.0, "gen_inlet": 90.0, "transfer_switch": 450.0, "home_battery": 9000.0}[kind]))
			specs["volts"] = 240.0
			specs["house_backup"] = kind
			if kind != "meter":
				specs["closed"] = false
			size = Vector2(90, 100)
	return {"type": type, "width": size.x, "height": size.y, "specs": specs}


## A panel's specs for the circuits it carries: {channel_count, c0_name, ...}.
static func panel_specs(fx: Dictionary) -> Dictionary:
	var n := panel_slots(fx)
	var out := {"passthrough": true, "channel_count": n, "main_on": true, "main_amps": 100.0 if n <= 8 else 200.0,
		"max_amps_per_circuit": 20.0 if n <= 8 else 50.0, "cost": 320.0}
	var cs: Array = fx.get("circuits", []) as Array
	for i in n:
		out["c%d_name" % i] = str((cs[i] as Dictionary).get("name", "Circuit %d" % (i + 1))) if i < cs.size() else "Circuit %d" % (i + 1)
		out["c%d_power_w" % i] = 0.0
		out["c%d_on" % i] = true
	return out


## The graph handles of a panel with more circuits than the stock breaker panel's
## eight ([] = the stock ones).
static func panel_handles(fx: Dictionary) -> Array:
	var n := panel_slots(fx)
	if n <= PANEL_CIRCUITS:
		return []
	var out: Array = [{"id": "ac_in", "polarity": "ac", "rx": 0.5, "ry": 0.0}]
	for i in n:
		out.append({"id": "circuit_%d" % i, "polarity": "ac", "rx": 0.05 + 0.9 * float(i) / float(n - 1), "ry": 1.0})
	return out


## The conduit type and graph polarity a run between two fixture kinds uses, or {}
## when the pair is not a service ("outlet" to "outlet" is nothing).
static func run_kind(a_kind: String, b_kind: String) -> Dictionary:
	var pair := [a_kind, b_kind]
	if pair.has("entry") and pair.has("tap"):
		return {"conduit": "pex_blue", "polarity": "resource", "resource": "water", "service": "water"}
	if pair.has("heater") and pair.has("tap_hot"):
		return {"conduit": "pex_red", "polarity": "resource", "resource": "hot_water", "service": "hot"}
	if pair.has("entry") and pair.has("heater"):
		return {"conduit": "pex_blue", "polarity": "resource", "resource": "water", "service": "water"}
	if pair.has("gas_entry") and pair.has("gas"):
		return {"conduit": "gas_iron", "polarity": "resource", "resource": "propane", "service": "gas"}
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
