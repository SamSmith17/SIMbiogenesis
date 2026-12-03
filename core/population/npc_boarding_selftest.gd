extends SceneTree

## Leaving by vehicle (F-041 P6): NpcBoarding's doors, seats and walks, and
## ArrivalOutcome's phases and restock. Offline; --import first:
##   Godot.exe --headless --path . --script core/population/npc_boarding_selftest.gd

const EXPECTED_CHECKS := 31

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
