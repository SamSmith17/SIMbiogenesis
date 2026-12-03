extends SceneTree

## Leaving by vehicle (F-041 P6): NpcBoarding's doors, seats and walks, and
## ArrivalOutcome's phases and restock. Offline; --import first:
##   Godot.exe --headless --path . --script core/population/npc_boarding_selftest.gd

const EXPECTED_CHECKS := 53

var _checks := 0
var _fails := 0


func _check(what: String, ok: bool, note: String = "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
		push_error("FAIL: %s %s" % [what, note])


func _initialize() -> void:
	_test_doors()
	_test_assign()
	_test_walk()
	_test_plan()
	_test_look()
	_test_outcome()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d (a runtime error aborted a test?)" % [_checks, EXPECTED_CHECKS])
	print("NPC BOARDING SELFTEST %s  (%s)" % ["PASS" if _fails == 0 else "FAIL",
		"%d checks" % _checks if _fails == 0 else "%d of %d checks failed" % [_fails, _checks]])
	quit(1 if _fails > 0 else 0)


func _bus(id: String, x: float, z: float, yaw: float = 0.0) -> Dictionary:
	return {"id": id, "model_id": "vehiclelab_magic_tool_bus", "x": x, "z": z, "yaw": yaw}


func _test_doors() -> void:
	var d := NpcBoarding.door_for_record(_bus("b1", 10.0, 20.0))
	_check("door: a bus has a passenger door", not d.is_empty())
	_check("door: it names the vehicle", str(d.get("vehicle", "")) == "b1")
	_check("door: seats from the design", int(d.get("seats", 0)) >= 2, str(d.get("seats", 0)))
	var p: Vector2 = d.get("door", Vector2.ZERO)
	_check("door: beside the vehicle (within 8 m of its middle)", p.distance_to(Vector2(10, 20)) < 8.0,
		str(p))
	var d2 := NpcBoarding.door_for_record(_bus("b2", 10.0, 20.0, 180.0))
	var p2: Vector2 = d2.get("door", Vector2.ZERO)
	_check("door: turns with the vehicle", (p - Vector2(10, 20)).dot(p2 - Vector2(10, 20)) < 0.0)
	_check("door: none for a thing that is not a living vehicle",
		NpcBoarding.door_for_record({"id": "x", "model_id": "firepit"}).is_empty())


func _test_assign() -> void:
	var doors := [{"vehicle": "a", "door": Vector2(0, 0), "seats": 2},
		{"vehicle": "b", "door": Vector2(50, 0), "seats": 3}]
	var leavers: Array = []
	for i in 6:
		leavers.append({"id": "p_%d" % i, "pos": Vector2(2.0 + float(i), 0.0)})
	var taken := {}
	var seat := NpcBoarding.assign_doors(leavers, doors, taken)
	_check("assign: five seated (two + three)", seat.size() == 5, str(seat.size()))
	_check("assign: never over a vehicle's seats", int(taken.get("a", 0)) <= 2 and int(taken.get("b", 0)) <= 3)
	var taken2 := {}
	var seat2 := NpcBoarding.assign_doors(leavers.duplicate(), doors, taken2)
	_check("assign: deterministic", seat == seat2)
	var shuffled := leavers.duplicate()
	shuffled.reverse()
	_check("assign: the same whatever order they come in",
		NpcBoarding.assign_doors(shuffled, doors, {}) == seat)
	var far := NpcBoarding.assign_doors([{"id": "far", "pos": Vector2(5000, 0)}], doors, {})
	_check("assign: a door out of reach is not theirs", far.is_empty())
	var full := NpcBoarding.assign_doors([{"id": "late", "pos": Vector2(1, 0)}], doors,
		{"a": 2, "b": 3})
	_check("assign: no free seat, no door", full.is_empty())


func _test_walk() -> void:
	var t0 := 1000.0
	var h := NpcBoarding.board_h(Vector2.ZERO, Vector2(13, 0), t0)
	_check("walk: 13 m at 1.3 m/s is 10 s", is_equal_approx((h - t0) * 3600.0, 10.0), str((h - t0) * 3600.0))
	var h3 := NpcBoarding.board_h(Vector2.ZERO, Vector2(13, 0), t0, 3)
	_check("walk: the fourth at a door waits three staggers", is_equal_approx((h3 - h) * 3600.0,
		3.0 * NpcBoarding.STAGGER_S))
	var rec := {"from": [0.0, 0.0], "door": [13.0, 0.0], "depart_h": t0, "board_h": h}
	_check("walk: before they leave, where they stood",
		str(NpcBoarding.state_at(rec, t0 - 1.0)["state"]) == "waiting")
	var mid := NpcBoarding.state_at(rec, (t0 + h) * 0.5)
	_check("walk: halfway, halfway there", str(mid["state"]) == "walking"
		and (mid["pos"] as Vector2).distance_to(Vector2(6.5, 0)) < 0.01)
	_check("walk: aboard at the board hour", str(NpcBoarding.state_at(rec, h)["state"]) == "boarded")
	var yaw := float(mid["yaw"])
	var fwd := Vector2(-sin(yaw), -cos(yaw))
	_check("walk: facing the door (forward -Z)", fwd.dot(Vector2(1, 0)) > 0.99, str(fwd))
	_check("walk: a pure function of the clock (twice the same)",
		NpcBoarding.state_at(rec, t0 + 0.001) == NpcBoarding.state_at(rec, t0 + 0.001))


func _test_plan() -> void:
	var doors := [{"vehicle": "a", "door": Vector2(0, 0), "seats": 4}]
	var taken := {}
	var queue := {}
	var recs := NpcBoarding.plan([{"id": "p1", "name": "One", "why": "thirst", "pos": Vector2(10, 0)},
		{"id": "p2", "name": "Two", "why": "thirst", "pos": Vector2(10, 0)}], 500.0, doors, taken, queue)
	_check("plan: a record each", recs.size() == 2)
	var hs: Array = recs.map(func(r): return float(r["board_h"]))
	hs.sort()
	_check("plan: two at one door from one spot arrive a stagger apart",
		is_equal_approx((float(hs[1]) - float(hs[0])) * 3600.0, NpcBoarding.STAGGER_S))
	_check("plan: the records keep the cause and the vehicle",
		str(recs[0]["why"]) == "thirst" and str(recs[0]["vehicle"]) == "a")
	var later := NpcBoarding.plan([{"id": "p3", "pos": Vector2(10, 0)}], 500.0, doors, taken, queue)
	_check("plan: a later leaver queues behind the first two",
		float(later[0]["board_h"]) > float(hs[1]))
	_check("plan: last_board_h", is_equal_approx(NpcBoarding.last_board_h(recs + later),
		float(later[0]["board_h"])))


## The look of boarding (P10): the step into the doorway, the door's open
## window, the bag walk's codes. None of it moves a boarding hour.
func _test_look() -> void:
	var d := NpcBoarding.door_for_record(_bus("b1", 10.0, 20.0))
	var door: Vector2 = d["door"]
	var inside: Vector2 = d.get("inside", Vector2.INF)
	_check("look: the door record names its leaf, sill and a spot inside",
		int(d.get("gap", -1)) >= 0 and float(d.get("sill", 0.0)) > 0.2 and inside != Vector2.INF)
	_check("look: the spot inside is nearer the vehicle's middle than the door spot",
		inside.distance_to(Vector2(10, 20)) < door.distance_to(Vector2(10, 20))
		and absf(inside.distance_to(door) - (NpcBoarding.WALK_OUT_M + NpcBoarding.STEP_IN_M)) < 1e-3)
	var t0 := 1000.0
	var from := door + Vector2(26.0, 0.0)
	var h := NpcBoarding.board_h(from, door, t0)
	var rec := {"id": "p", "vehicle": "b1", "from": [from.x, from.y], "door": [door.x, door.y],
		"depart_h": t0, "board_h": h}
	var step_h := NpcBoarding.STEP_IN_S / 3600.0
	var early := NpcBoarding.view_at(rec, h - step_h * 2.0, d)
	_check("look: before the last steps it is the plain walk, on the ground",
		(early["pos"] as Vector2).distance_to(NpcBoarding.state_at(rec, h - step_h * 2.0)["pos"]) < 1e-6
		and float(early["elev"]) == 0.0 and float(early["step"]) == 0.0)
	var a := NpcBoarding.view_at(rec, h - step_h - 1e-7, d)
	var b := NpcBoarding.view_at(rec, h - step_h + 1e-7, d)
	_check("look: the step starts where the walk was (no jump)",
		(a["pos"] as Vector2).distance_to(b["pos"]) < 0.01 and absf(float(b["elev"])) < 0.01)
	var last := NpcBoarding.view_at(rec, h - 1e-7, d)
	_check("look: it ends inside the doorway, up on the sill",
		(last["pos"] as Vector2).distance_to(inside) < 0.01 and absf(float(last["elev"]) - float(d["sill"])) < 1e-3)
	var rising := true
	var prev := -1.0
	for i in 11:
		var e := float(NpcBoarding.view_at(rec, h - step_h * (1.0 - float(i) / 11.0), d)["elev"])
		if e < prev - 1e-9:
			rising = false
		prev = e
	_check("look: the figure only rises through the step", rising)
	_check("look: aboard at the same hour as before (the step moves no time)",
		str(NpcBoarding.view_at(rec, h, d)["state"]) == "boarded" and str(NpcBoarding.state_at(rec, h)["state"]) == "boarded")
	_check("look: with no door look it is the plain walk",
		(NpcBoarding.view_at(rec, h - step_h * 0.5)["pos"] as Vector2).distance_to(
			NpcBoarding.state_at(rec, h - step_h * 0.5)["pos"]) < 1e-9)
	# The door: open a little before each boarding, shut a little after the last.
	var rec2 := rec.duplicate()
	rec2["id"] = "q"
	rec2["board_h"] = h + 40.0 / 3600.0
	var recs := [rec, rec2, {"id": "z", "vehicle": "other", "board_h": h + 0.5}]
	var lead := NpcBoarding.DOOR_LEAD_S / 3600.0
	var lag := NpcBoarding.DOOR_LAG_S / 3600.0
	_check("door: shut while the walker is still far off", not NpcBoarding.door_open_at(recs, "b1", h - lead * 2.0))
	_check("door: open as they come up and as they step in",
		NpcBoarding.door_open_at(recs, "b1", h - lead * 0.5) and NpcBoarding.door_open_at(recs, "b1", h))
	_check("door: shut between two boardings far apart, open again for the second",
		not NpcBoarding.door_open_at(recs, "b1", h + lag * 2.0)
		and NpcBoarding.door_open_at(recs, "b1", float(rec2["board_h"]) - lead * 0.5))
	_check("door: shut after the last one is in", not NpcBoarding.door_open_at(recs, "b1", float(rec2["board_h"]) + lag * 1.01))
	var w := NpcBoarding.door_window(recs, "b1")
	_check("door: its window runs from the first opening to the last shutting",
		w.size() == 2 and absf(float(w[0]) - (h - lead)) < 1e-9 and absf(float(w[1]) - (float(rec2["board_h"]) + lag)) < 1e-9
		and NpcBoarding.door_window(recs, "nobody").is_empty())
	_check("door: a pure function of the clock (a scrub back opens it again)",
		NpcBoarding.door_open_at(recs, "b1", h) == NpcBoarding.door_open_at(recs, "b1", h))
	_check("door: the step is shorter than the stagger and the door's lead",
		NpcBoarding.STEP_IN_S < NpcBoarding.STAGGER_S and NpcBoarding.STEP_IN_S < NpcBoarding.DOOR_LEAD_S)
	# The bag walk: a pose input, a logical clip and a crowd code, the same
	# for both bodies.
	var pm := NpcPoseMachine.new()
	pm.set_catalog({NpcRig.CLIP_WALK: {"len": 1.0, "loops": true}, NpcRig.CLIP_IDLE: {"len": 2.0, "loops": true}})
	for i in 40:
		pm.step(0.1, {"in_transit": true, "activity": "leave", "leaving": true, "morale": 0.1})
	_check("bag: a leaver's gait is the bag walk", pm.clip() == NpcRig.CLIP_WALK_BAG, pm.clip())
	_check("bag: the rigged body plays its plain walk for it",
		NpcPoseMachine._clip_file_for(NpcRig.CLIP_WALK_BAG) == NpcRig.CLIP_WALK)
	var pm2 := NpcPoseMachine.new()
	pm2.set_catalog({NpcRig.CLIP_WALK: {"len": 1.0, "loops": true}, NpcRig.CLIP_IDLE: {"len": 2.0, "loops": true}})
	for i in 40:
		pm2.step(0.1, {"in_transit": true, "activity": "leave", "morale": 0.9})
	_check("bag: nobody else walks with one", pm2.clip() != NpcRig.CLIP_WALK_BAG, pm2.clip())
	_check("bag: the crowd code is 20, after the squat", CrowdCohort.POSE_BAG == 20 and CrowdCohort.POSE_SQUAT == 19)
	_check("bag: the host draws a walking leaver with it, anyone else walking plainly",
		CrowdCohort.walk_pose(true) == CrowdCohort.POSE_BAG and CrowdCohort.walk_pose(false) == CrowdCohort.POSE_WALK)
	var sh := FileAccess.get_file_as_string("res://core/population/crowd_figure.gdshader")
	_check("bag: the crowd shader carries the same code", sh.contains("const float POSE_BAG = 20.0;"))
	var bag := FabToolCatalog.build(NpcBoarding.BAG_TOOL, false)
	_check("bag: the bag is a tool with a grip above its body", bag != null
		and (bag.get_meta("sockets", {}) as Dictionary).get("grip") is Transform3D
		and ((bag.get_meta("sockets", {}) as Dictionary)["grip"] as Transform3D).origin.y > 0.3)
	if bag != null:
		bag.free()


func _test_outcome() -> void:
	_check("outcome: all here and calm is ok", ArrivalOutcome.phase(
		{"people": 10, "people_start": 10, "collapse_risk": 0.1}) == "ok")
	_check("outcome: risk past the line is a warning", ArrivalOutcome.phase(
		{"people": 10, "people_start": 10, "collapse_risk": 0.6}) == "warning")
	_check("outcome: someone gone is a warning", ArrivalOutcome.phase(
		{"people": 7, "people_start": 10}) == "warning")
	_check("outcome: nobody left, some walking, is leaving", ArrivalOutcome.phase(
		{"people": 0, "people_start": 10, "walking": 3}) == "leaving")
	_check("outcome: nobody left, nobody walking, no vehicle here, is gone", ArrivalOutcome.phase(
		{"people": 0, "people_start": 10, "walking": 0, "vehicles_here": 0}) == "gone")
	var week := CampProvisioning.supply(10, "week")
	var r := ArrivalOutcome.restock(10, {"water": 1000.0, "food": float((week["food"] as Dictionary)["stock"]) + 5.0})
	_check("restock: the week's water less what the tank holds", is_equal_approx(float((r["water"] as Dictionary)["qty"]),
		snappedf(float((week["water"] as Dictionary)["stock"]) - 1000.0, 0.5)))
	_check("restock: nothing for a store that is full", not r.has("food") and r.has("biomass"))
