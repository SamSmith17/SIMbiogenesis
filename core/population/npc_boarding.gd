class_name NpcBoarding
extends RefCounted

## Leaving by vehicle (F-041 P6): people who leave the roster walk to their
## camp's vehicles and board. Pure and static: the SAME rule for both tiers.
##
## A person leaves the roster exactly as before (NpcPopulationEngine /
## CrowdCohort `_process_departures`): what they consumed and when they left
## do not change, so the tier-equivalence pins hold. The walk is then a pure
## function of the clock, drawn from a record kept by the bridge:
##   {id, name, why, from: [x, z], depart_h, vehicle, door: [x, z], board_h}
## Before depart_h they stand where they left from; between depart_h and
## board_h they walk to the door; after board_h they are aboard (away: not
## drawn, nothing billed; they were never billed after leaving).
##
## Doors: a living vehicle's passenger door (a side door that is not a cargo
## door, else the first door), WALK_OUT_M outside the wall, with the
## vehicle's seats. A person takes the nearest door with a free seat, in a
## hashed order so two leavers in the same tick are seated the same way in
## either tier; nobody is seated over capacity. A person with no seat left
## has no door (no walk: they leave as before).
## Several people at one door arrive STAGGER_S apart (the door is one spot).

const WALK_OUT_M := 0.8
const STAGGER_S := 2.0
## A door further than this from where someone stands is not theirs.
const REACH_M := 600.0

# The look of boarding (P10). Display only: nothing here moves depart_h or
# board_h, so what both tiers simulate is untouched.
## The last sim seconds of a walk are the step up into the doorway.
const STEP_IN_S := 1.8
## How far inside the wall the step ends.
const STEP_IN_M := 0.35
## A vehicle's door opens this long before someone boards it ...
const DOOR_LEAD_S := 6.0
## ... and stays open this long after.
const DOOR_LAG_S := 1.5
## What a leaver carries (FabToolCatalog).
const BAG_TOOL := "bag"


## The passenger door of one living-vehicle record: {vehicle, door: Vector2,
## seats}, {} when it has none.
static func door_for_record(rec: Dictionary) -> Dictionary:
	if not VehicleBuilder.handles(str(rec.get("model_id", ""))):
		return {}
	var d := VehicleDesign.solve(VehicleBuilder.spec_for_record(rec))
	var seats := int(d.get("seats", 0))
	if seats <= 0:
		return {}
	var gaps := VehicleBuilder.door_gaps(d)
	if gaps.is_empty():
		return {}
	var pick: Dictionary = gaps[0]
	for g in gaps:
		var gd := g as Dictionary
		if str(gd["where"]) == "side" and not str(gd["kind"]).contains("cargo") \
				and not str(gd["kind"]).contains("roll"):
			pick = gd
			break
	var mid := (float(pick["a"]) + float(pick["b"])) * 0.5
	var local := Vector3(float(pick["plane"]) + WALK_OUT_M, 0.0, mid) if str(pick["where"]) == "side" \
		else Vector3(mid, 0.0, float(pick["plane"]) + WALK_OUT_M)
	var p := VehicleCargo.local_to_world_xz(rec, local)
	# For the look (P10): the leaf to open, the sill to step up to, and a spot
	# just inside the doorway.
	var inside_l := Vector3(mid, 0.0, float(pick["plane"]) - STEP_IN_M)
	if str(pick["where"]) == "side":
		inside_l = Vector3(float(pick["plane"]) - STEP_IN_M, 0.0, mid)
	return {"vehicle": str(rec.get("id", "")), "door": p, "seats": seats,
		"gap": int(pick.get("door", -1)), "sill": float(pick.get("sill", 0.0)),
		"inside": VehicleCargo.local_to_world_xz(rec, inside_l)}


## Seat each leaver: [{id, pos: Vector2}] over doors [{vehicle, door, seats}],
## `taken` = {vehicle id: seats already used} (updated). Returns
## {id: index into doors}; a leaver with no free seat in reach is left out.
## Deterministic: leavers in hashed order, nearest door first, ties by index.
static func assign_doors(leavers: Array, doors: Array, taken: Dictionary) -> Dictionary:
	var order := leavers.duplicate()
	order.sort_custom(func(x, y) -> bool:
		var hx := NpcHash.unit01(str((x as Dictionary)["id"]), "board")
		var hy := NpcHash.unit01(str((y as Dictionary)["id"]), "board")
		if hx == hy:
			return str((x as Dictionary)["id"]) < str((y as Dictionary)["id"])
		return hx < hy)
	var out := {}
	for l in order:
		var ld := l as Dictionary
		var at: Vector2 = ld["pos"]
		var best := -1
		var best_d := REACH_M
		for k in doors.size():
			var dd := doors[k] as Dictionary
			var vid := str(dd["vehicle"])
			if int(taken.get(vid, 0)) >= int(dd["seats"]):
				continue
			var dist := at.distance_to(dd["door"] as Vector2)
			if dist < best_d:
				best_d = dist
				best = k
		if best < 0:
			continue
		var bv := str((doors[best] as Dictionary)["vehicle"])
		taken[bv] = int(taken.get(bv, 0)) + 1
		out[str(ld["id"])] = best
	return out


## When someone who leaves at `depart_h` from `from` reaches `door`, the
## `k`-th to that door (0 first): the walk at the speed both tiers walk at,
## plus STAGGER_S per person ahead of them.
static func board_h(from: Vector2, door: Vector2, depart_h: float, k: int = 0) -> float:
	var walk_s := from.distance_to(door) / NpcNav.WALK_SPEED_MPS
	return depart_h + (walk_s + STAGGER_S * float(maxi(k, 0))) / 3600.0


## One leaver record at `t`: {state "waiting" | "walking" | "boarded",
## pos: Vector2, yaw (facing the door, the avatar's convention: forward -Z)}.
static func state_at(rec: Dictionary, t: float) -> Dictionary:
	var from := as_v2(rec.get("from", []))
	var door := as_v2(rec.get("door", []))
	var d0 := float(rec.get("depart_h", 0.0))
	var d1 := float(rec.get("board_h", d0))
	var dir := door - from
	var yaw := atan2(-dir.x, -dir.y) if dir.length() > 0.01 else 0.0
	if t >= d1:
		return {"state": "boarded", "pos": door, "yaw": yaw}
	if t < d0:
		return {"state": "waiting", "pos": from, "yaw": yaw}
	var u := clampf((t - d0) / maxf(d1 - d0, 1e-9), 0.0, 1.0)
	return {"state": "walking", "pos": from.lerp(door, u), "yaw": yaw}


## What is drawn of one leaver at `t` (P10): state_at plus the step into the
## doorway. `door_info` = door_for_record's {inside: Vector2, sill} ({} = no
## step: the plain walk). Over the last STEP_IN_S before board_h the figure
## goes from where the walk had it to `inside`, rising to the sill.
## -> {state, pos, yaw, elev, step (0..1)}. Continuous where the step starts.
static func view_at(rec: Dictionary, t: float, door_info: Dictionary = {}) -> Dictionary:
	var st := state_at(rec, t)
	st["elev"] = 0.0
	st["step"] = 0.0
	if str(st["state"]) != "walking" or not door_info.has("inside"):
		return st
	var d0 := float(rec.get("depart_h", 0.0))
	var d1 := float(rec.get("board_h", d0))
	var t0 := maxf(d0, d1 - STEP_IN_S / 3600.0)
	if t < t0 or d1 - t0 <= 1e-9:
		return st
	var k := clampf((t - t0) / (d1 - t0), 0.0, 1.0)
	var at0: Vector2 = state_at(rec, t0)["pos"]
	var inside: Vector2 = door_info["inside"]
	var dir := inside - as_v2(rec.get("door", []))
	st["pos"] = at0.lerp(inside, k)
	st["elev"] = float(door_info.get("sill", 0.0)) * smoothstep(0.0, 0.7, k)
	st["step"] = k
	if dir.length() > 0.01:
		st["yaw"] = lerp_angle(float(st["yaw"]), atan2(-dir.x, -dir.y), smoothstep(0.0, 0.5, k))
	return st


## Whether `vehicle`'s passenger door stands open at `t` (P10): someone is
## about to board it (within DOOR_LEAD_S) or has just boarded (DOOR_LAG_S).
## A pure function of the records and the clock, so it scrubs.
static func door_open_at(records: Array, vehicle: String, t: float) -> bool:
	for r in records:
		var rec := r as Dictionary
		if str(rec.get("vehicle", "")) != vehicle:
			continue
		var b := float(rec.get("board_h", -INF))
		if t >= b - DOOR_LEAD_S / 3600.0 and t < b + DOOR_LAG_S / 3600.0:
			return true
	return false


## The first hour `vehicle`'s door opens and the last hour it shuts:
## [open_h, shut_h], [] when nobody boards it.
static func door_window(records: Array, vehicle: String) -> Array:
	var a := INF
	var b := -INF
	for r in records:
		var rec := r as Dictionary
		if str(rec.get("vehicle", "")) != vehicle:
			continue
		var bh := float(rec.get("board_h", -INF))
		a = minf(a, bh - DOOR_LEAD_S / 3600.0)
		b = maxf(b, bh + DOOR_LAG_S / 3600.0)
	return [a, b] if b > -INF else []


## Build the records for people who just left: `leavers` [{id, name, why, pos}],
## `depart_h`, `doors`, `taken` (seats used so far, updated), `queue` = {vehicle
## id: people already sent to its door} (updated, for the stagger). Leavers
## with no door get no record.
static func plan(leavers: Array, depart_h: float, doors: Array, taken: Dictionary,
		queue: Dictionary) -> Array:
	var seat := assign_doors(leavers, doors, taken)
	var out: Array = []
	var by_id := {}
	for l in leavers:
		by_id[str((l as Dictionary)["id"])] = l
	var ids := seat.keys()
	ids.sort_custom(func(a, b) -> bool:
		return NpcHash.unit01(str(a), "board") < NpcHash.unit01(str(b), "board"))
	for id in ids:
		var ld: Dictionary = by_id[id]
		var k := int(seat[id])
		var dd: Dictionary = doors[k]
		var vid := str(dd["vehicle"])
		var n := int(queue.get(vid, 0))
		queue[vid] = n + 1
		var from: Vector2 = ld["pos"]
		var door: Vector2 = dd["door"]
		out.append({"id": str(id), "name": str(ld.get("name", "")), "why": str(ld.get("why", "")),
			"from": [from.x, from.y], "depart_h": depart_h, "vehicle": str(dd["vehicle"]),
			"door": [door.x, door.y], "board_h": board_h(from, door, depart_h, n)})
	return out


## The last boarding hour among records, -INF with none.
static func last_board_h(records: Array) -> float:
	var t := -INF
	for r in records:
		t = maxf(t, float((r as Dictionary).get("board_h", -INF)))
	return t


static func as_v2(v: Variant) -> Vector2:
	if v is Vector2:
		return v
	if v is Array and (v as Array).size() >= 2:
		return Vector2(float(v[0]), float(v[1]))
	return Vector2.ZERO
