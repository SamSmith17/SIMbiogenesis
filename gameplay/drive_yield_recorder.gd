class_name DriveYieldRecorder
extends Node

## Writes the stops a driving vehicle makes for people in its way into its
## record (F-041 P7; the rules are DriveYields). One node under the
## TerrainLoader. Twice a second, only while the clock runs FORWARD, for each
## vehicle on the road past its drive's `yield_horizon_h`: a person (either
## population tier, someone walking to a vehicle, the player on foot) or
## another vehicle in the corridor ahead makes it stop, and the stop is held
## while they stay. A scrub back or a replay of recorded hours only reads
## the record, so the drive plays the same every time.
##
## The record is written in memory (the loader saves it a few seconds
## later); nothing here moves a vehicle.

const NODE_NAME := "DriveYieldRecorder"
const TICK_S := 0.5
const CELL_M := 8.0
const SIM_TICK_H := 1.0 / 3600.0
## A fast clock looks every this many sim seconds (at 60x, 20 times a second).
const LOOK_SIM_S := 3.0
const JUMP_H := 10.0 / 3600.0

var _acc := 0.0
var _last_h := -INF
## Sim seconds since the last look (a vehicle covers v × this between looks).
var _step_s := 0.0
var _widths: Dictionary = {}
## How many stops were recorded this session (checks read it).
var stops_recorded := 0
var holds_extended := 0
var dropoff_extended := 0
## A drop-off is never held longer than this (TerrainLoader.DROPOFF_MAX_H).
const DROPOFF_MAX_H := 2.0
## A harness may add obstacles (Vector2 positions) that stand for people.
var test_obstacles: Array = []
## Those of the last people grid who stand on a deck.
var _up: Dictionary = {}
## What the last look saw (checks print it): {drives, ticks, per vehicle …}.
var last_look: Dictionary = {}
var ticks := 0
var last_stop: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _loader() -> Node:
	return get_parent()


func _process(delta: float) -> void:
	_acc += delta
	var main := get_tree().current_scene if get_tree() != null else null
	if main == null or not main.has_method("get_absolute_hours"):
		return
	var now := float(main.call("get_absolute_hours"))
	# Twice a second, or as soon as a few sim seconds have passed (a fast
	# clock would otherwise drive tens of metres between two looks).
	if _acc < TICK_S and absf(now - _last_h) < LOOK_SIM_S / 3600.0:
		return
	_acc = 0.0
	var ld := _loader()
	if ld == null or not ld.has_method("vehicle_arrivals"):
		return
	# A jump forward (a scrub, a time skip, a clock faster than a frame can
	# follow) is not lived: nothing is recorded over it.
	var forward := now > _last_h and now - _last_h <= JUMP_H
	_step_s = clampf((now - _last_h) * 3600.0, 0.0, JUMP_H * 3600.0) if forward else 0.0
	_last_h = now
	ticks += 1
	if not forward:
		return
	var drives: Array = []
	for d in ld.call("vehicle_arrivals"):
		var dd := d as Dictionary
		var on_in := now >= float(dd.get("start_h", INF)) and now < float(dd.get("park_h", -INF))
		var on_out := now >= float(dd.get("leave_h", INF)) and now < float(dd.get("gone_h", INF))
		if on_in or on_out:
			drives.append([str(dd.get("id", "")), "departure" if on_out else "arrival"])
	last_look = {"now": now, "drives": drives.size(), "listed": (ld.call("vehicle_arrivals") as Array).size()}
	if drives.is_empty():
		return
	PerfSpan.begin("drive_yields")
	_record(ld, main, now, drives)
	PerfSpan.end("drive_yields")


func _record(ld: Node, main: Node, now: float, drives: Array) -> void:
	var grid := _people_grid(main)
	# Every vehicle on the road now, so the convoy does not drive through itself.
	var on_road: Dictionary = {}
	for dv in drives:
		var rec: Dictionary = ld.call("get_prop_record", str(dv[0]))
		var leg: Variant = rec.get(str(dv[1]))
		if leg is Dictionary:
			var pose := VehicleDrive.pose_at(leg as Dictionary, now)
			if str(pose["state"]) == VehicleDrive.STATE_DRIVING:
				on_road[str(dv[0])] = pose["pos"]
				if VehicleDrive.bridge_layer(leg as Dictionary, float(pose["s"]), 0.0) > 0:
					_up[pose["pos"]] = true
	for dv in drives:
		var id := str(dv[0])
		var key := str(dv[1])
		var rec2: Dictionary = ld.call("get_prop_record", id)
		var lv: Variant = rec2.get(key)
		if not (lv is Dictionary):
			continue
		var leg2: Dictionary = (lv as Dictionary).duplicate(true)
		if now <= float(leg2.get("yield_horizon_h", -INF)):
			continue  # these hours were recorded already: a replay
		var pose2 := VehicleDrive.pose_at(leg2, now)
		if str(pose2["state"]) != VehicleDrive.STATE_DRIVING:
			continue
		# Standing at its drop-off (F-041 P8): held on while the crew is still
		# carrying crates out, never past the drop-off's longest hold.
		var dw := VehicleDrive.dropoff_window(leg2)
		if dw.size() == 2 and now >= dw[0] and now <= dw[1] + DriveYields.HOLD_SLACK_H:
			var dpv: Array = (leg2["dropoff"] as Array).duplicate()
			if ld.has_method("dropoff_busy") and bool(ld.call("dropoff_busy", id)):
				var want := clampf(now + maxf(SIM_TICK_H, _step_s * 1.5 / 3600.0) - dw[0],
					float(dpv[1]), DROPOFF_MAX_H)
				if want > float(dpv[1]) + 1e-7:
					dpv[1] = want
					leg2["dropoff"] = dpv
					dropoff_extended += 1
			leg2["yield_horizon_h"] = now
			ld.call("set_drive_leg", id, key, leg2)
			continue
		var pl := VehicleDrive.plan(leg2)
		var pts: PackedVector2Array = pl["pts"]
		var ss: PackedFloat64Array = pl["s"]
		var total := float(pl["length"])
		var s_now := float(pose2["s"])
		var v_now := float(pose2["speed"])
		var size := _half_size(rec2)
		var half_w := size.x + DriveYields.SIDE_MARGIN_M
		# Two looks' worth of driving on top: the next look comes that much later.
		var look := DriveYields.look_ahead_m(v_now, VehicleDrive.DECEL_MS2, size.y) \
			+ v_now * maxf(_step_s, TICK_S) * 2.0
		var obs := _near(grid, pose2["pos"], look + half_w + 4.0)
		for oid in on_road:
			if oid != id and str(rec2.get("hitched_to", "")) != oid:
				obs.append(on_road[oid])
		obs = _same_level(ld, obs, VehicleDrive.bridge_layer(leg2, s_now, look) > 0)
		for o in test_obstacles:
			obs.append(o)
		var yl := DriveYields.clean(leg2.get("yields", []))
		var changed := false
		last_look[id] = {"s": s_now, "v": v_now, "look": look, "obs": obs.size(),
			"block": DriveYields.first_block(pts, ss, s_now, look, half_w, obs), "total": total}
		if DriveYields.holding(yl, now):
			var last: Array = yl[yl.size() - 1]
			if DriveYields.first_block(pts, ss, float(last[0]), look, half_w, obs) >= 0.0:
				# Long enough that the next look finds it still standing.
				yl = DriveYields.extend_last(yl, now + maxf(SIM_TICK_H, _step_s * 1.5 / 3600.0))
				holds_extended += 1
				changed = true
		else:
			var sb := DriveYields.first_block(pts, ss, s_now, look, half_w, obs)
			if sb >= 0.0:
				var s_stop := DriveYields.stop_s(s_now, v_now, sb, VehicleDrive.DECEL_MS2, size.y)
				if DriveYields.may_stop(yl, s_stop, total, bool(leg2.get("out", false))):
					var trial := leg2.duplicate(true)
					trial["yields"] = DriveYields.add(yl, s_stop, 0.0)
					# The hour it gets there, with the stop's braking in.
					var reach := VehicleDrive.hour_at_s(trial, s_stop)
					last_stop = {"s_now": s_now, "v": v_now, "block": sb, "s_stop": s_stop,
						"half_len": size.y, "reach": reach, "now": now}
					if not is_nan(reach) and reach >= now - 1e-6:
						yl = DriveYields.add(yl, s_stop, reach,
							(DriveYields.MIN_HOLD_S + _step_s * 1.5) / 3600.0)
						stops_recorded += 1
						changed = true
		var patch := {"yield_horizon_h": now}
		if changed:
			patch["yields"] = yl
		leg2.merge(patch, true)
		ld.call("set_drive_leg", id, key, leg2)


## Half the vehicle's width and half its length (m).
func _half_size(rec: Dictionary) -> Vector2:
	var id := str(rec.get("id", ""))
	if _widths.has(id):
		return _widths[id]
	var d := VehicleDesign.solve(VehicleBuilder.spec_for_record(rec))
	var hs := Vector2(float(d.get("width_m", 2.3)) * 0.5, float(d.get("length_m", 6.0)) * 0.5)
	_widths[id] = hs
	return hs


## Who is on another level is no obstacle: under the bridge you are on, or on the
## bridge you drive under. (Someone on the deck and someone below it share an x, z.)
func _same_level(ld: Node, obs: Array, on_bridge: bool) -> Array:
	var s: DeckSet = ld.call("city_deck_set") if ld.has_method("city_deck_set") else null
	if s == null:
		return obs
	var out: Array = []
	for p: Vector2 in obs:
		var t := s.tops(p.x, p.y) if s.near(p.x, p.y) else PackedFloat32Array()
		if t.is_empty() or t[-1] - float(ld.call("ground_height_at", p.x, p.y)) < 2.5 or _up.has(p) == on_bridge:
			out.append(p)
	return out


## People as a coarse grid: {Vector2i cell: [Vector2]}.
func _people_grid(main: Node) -> Dictionary:
	var grid: Dictionary = {}
	var sgv := ServiceLocator.graph()
	var br: Variant = sgv.call("npc_population_bridge") if sgv != null and sgv.has_method("npc_population_bridge") else null
	var pts: Array = []
	_up.clear()
	if br != null and (br as Object).has_method("agent_dots"):
		for d in (br as Object).call("agent_dots"):
			var p: Variant = (d as Dictionary).get("pos")
			if p is Vector2:
				pts.append(p)
				if float((d as Dictionary).get("elev", 0.0)) > 2.0:
					_up[p] = true
			elif p is Array and (p as Array).size() >= 2:
				pts.append(Vector2(float(p[0]), float(p[1])))
	var pl: Variant = main.get("player")
	if pl is Node3D and is_instance_valid(pl):
		var pp := (pl as Node3D).global_position
		pts.append(Vector2(pp.x, pp.z))
		var dl := main.get_node_or_null("TerrainLoader")
		if dl != null and dl.has_method("deck_at") and not (dl.call("deck_at", pp.x, pp.z, pp.y) as Dictionary).is_empty():
			_up[pts[-1]] = true
	for p in pts:
		var c := Vector2i(floori((p as Vector2).x / CELL_M), floori((p as Vector2).y / CELL_M))
		if not grid.has(c):
			grid[c] = []
		(grid[c] as Array).append(p)
	return grid


func _near(grid: Dictionary, at: Vector2, r: float) -> Array:
	var out: Array = []
	var c0 := Vector2i(floori((at.x - r) / CELL_M), floori((at.y - r) / CELL_M))
	var c1 := Vector2i(floori((at.x + r) / CELL_M), floori((at.y + r) / CELL_M))
	for cx in range(c0.x, c1.x + 1):
		for cy in range(c0.y, c1.y + 1):
			var k := Vector2i(cx, cy)
			if grid.has(k):
				out.append_array(grid[k])
	return out
