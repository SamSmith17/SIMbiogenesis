class_name VehicleDriveRuntime
extends Node

## Puts a living vehicle where its ARRIVAL and DEPARTURE say it is
## (VehicleDrive.pose_for): not on site before it sets off, on the road while
## it drives in, in its spot, on the road again while it drives out, gone
## after. Attached to every living vehicle prop; idle while the record carries
## neither. The record is never written — the pose is a function of the
## clock, so the drive scrubs backwards and survives a reload.
##
## A trailer hitched to an arriving vehicle follows it: its coupler on the
## vehicle's hitch, its axle on the road behind (VehicleDrive.point_behind).
## Crates stowed in either ride along (their nodes, placed by
## VehicleCargo.place_stowed_node; the records already hold the parked slots).
##
## While the vehicle is away or on the road it cannot be got into
## (`META_BUSY` on the prop, read by PlacedVehicle.can_mount).

const NODE_NAME := "VehicleDriveRuntime"
const META_BUSY := "vehicle_driving_in"
const POLL_S := 0.5

var prop_id := ""
var _prop: Node3D = null
var _model: Node3D = null
var _arrival: Dictionary = {}
var _departure: Dictionary = {}
## The tow vehicle's arrival / departure when this is a trailer hitched to one.
var _tow_arrival: Dictionary = {}
var _tow_departure: Dictionary = {}
var _tow_park := Vector2.ZERO
var _tow_park_yaw := 0.0
var _tow_id := ""
var _design: Dictionary = {}
var _tow_design: Dictionary = {}
var _poll := 99.0
var _home_pos := Vector3.ZERO
var _home_yaw := 0.0
var _have_home := false
## How far the parked prop stands above the ground under it.
var _lift := 0.0
var _state := ""
var _cargo_ids: Array = []
var _wheelbase := 3.5
# Headlights and tail lights while it drives in low light (F-041 P9).
var _lights: Node3D = null
var _light_level := 0.0


static func attach(prop: Node3D, model: Node3D, rec: Dictionary) -> void:
	if not VehicleBuilder.handles(str(rec.get("model_id", ""))):
		return
	if prop.get_node_or_null(NODE_NAME) != null:
		return
	var r := VehicleDriveRuntime.new()
	r.name = NODE_NAME
	r.prop_id = str(rec.get("id", ""))
	r._prop = prop
	r._model = model
	prop.add_child(r)


const GROUP := "vehicle_drive_runtimes"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group(GROUP)


## Asleep until a drive is scheduled: the loader's schedule / clear calls
## wake every runtime (`get_tree().call_group(GROUP, "wake")`). A living
## vehicle with nothing scheduled costs nothing a frame.
func wake() -> void:
	_poll = POLL_S
	set_process(true)


func _main() -> Node:
	var t := get_tree()
	return t.current_scene if t != null else null


func _process(delta: float) -> void:
	PerfSpan.begin("vehicle_drive")
	_tick(delta)
	PerfSpan.end("vehicle_drive")


func _tick(delta: float) -> void:
	if _prop == null or not is_instance_valid(_prop):
		return
	var main := _main()
	if main == null or not main.has_method("get_absolute_hours"):
		return
	_poll += delta
	var polled := _poll >= POLL_S
	if polled:
		_poll = 0.0
		_refresh(main)
	var trailer := not _tow_id.is_empty() and (not _tow_arrival.is_empty() or not _tow_departure.is_empty())
	var arr := _tow_arrival if trailer else _arrival
	var dep := _tow_departure if trailer else _departure
	if arr.is_empty() and dep.is_empty():
		_settle(STATE_IDLE)
		set_process(false)
		return
	# Standing in its spot: the pose is asked only on the poll (a scrub back
	# shows within half a second), not every frame.
	if not polled and (_state == STATE_IDLE or _state == ""):
		return
	var veh := _prop.get_node_or_null("PlacedVehicle")
	if veh != null and bool(veh.get("is_mounted")):
		_settle(STATE_IDLE)
		return
	var now := float(main.call("get_absolute_hours"))
	var pose := VehicleDrive.pose_for(arr, dep, now, _tow_park, _tow_park_yaw)
	# The leg it is on (the departure once it has set off).
	var leg := dep if not dep.is_empty() and now >= float(dep.get("start_h", INF)) else arr
	var st := str(pose["state"])
	if st == VehicleDrive.STATE_PARKED:
		_settle(STATE_IDLE)
		return
	if st == VehicleDrive.STATE_AWAY:
		_set_state(VehicleDrive.STATE_AWAY)
		_prop.visible = false
		_set_lights(0.0)
		_move_cargo(main, false)
		return
	_set_state(VehicleDrive.STATE_DRIVING)
	_prop.visible = true
	if polled:
		_set_lights(_dark_level(main))
	var pos: Vector2 = pose["pos"]
	var yaw := float(pose["yaw"])
	if trailer:
		# A trailer: coupler on the tow vehicle's hitch, axle on the road.
		var hitch := VehicleTow.world_xz(_tow_design.get("hitch", Vector3.ZERO), pos, yaw)
		var axle := VehicleDrive.point_behind(leg, hitch, float(pose["s"]), VehicleTow.tongue_m(_design))
		var tp := VehicleTow.trailer_pose(_design, hitch, axle)
		pos = tp["origin"]
		yaw = float(tp["yaw"])
	var gy := NAN
	var layer := VehicleDrive.bridge_layer(leg, float(pose["s"]))
	if layer > 0:
		gy = _deck_on_road(main, pos, yaw, layer)
	if is_nan(gy):
		gy = _ground_on_road(main, pos)
	var y := (gy if not is_nan(gy) else _home_pos.y) + _lift
	_prop.global_position = Vector3(pos.x, y, pos.y)
	if _model != null:
		_model.rotation.y = yaw
		# The wheels: rolled the route's arc length, steering into its bends
		# (a trailer's turn with it, unsteered).
		var s_now := float(pose["s"])
		var ahead := VehicleDrive.pose_at(leg, now + 1.0 / 3600.0)
		var ds := float(ahead.get("s", s_now)) - s_now
		var steer := VehicleBuilder.steer_for(_wheelbase,
			angle_difference(float(pose["yaw"]), float(ahead["yaw"])), ds) if not trailer else 0.0
		VehicleBuilder.spin_wheels(_model, s_now, steer)
	_move_cargo(main, true)


const STATE_IDLE := "idle"


func _set_state(st: String) -> void:
	if st == _state:
		return
	_gy_cache.clear()
	if _state == STATE_IDLE or _state == "":
		_capture_home()
	_state = st
	_prop.set_meta(META_BUSY, true)
	if _prop.has_method("set_collision_enabled"):
		_prop.call("set_collision_enabled", false)


## Back in its spot: the pose it was built at, collision as the record says.
func _settle(st: String) -> void:
	if _state == st:
		return
	var was := _state
	_state = st
	_set_lights(0.0)
	if was == "" or was == STATE_IDLE:
		return
	_prop.visible = not bool(_record().get("hidden_3d", false))
	if _have_home:
		_prop.global_position = _home_pos
		if _model != null:
			_model.rotation.y = _home_yaw
	if _prop.has_meta(META_BUSY):
		_prop.remove_meta(META_BUSY)
	if _prop.has_method("set_collision_enabled"):
		_prop.call("set_collision_enabled", bool(_record().get("collision_enabled", true)))
	var main := _main()
	if main != null:
		_move_cargo(main, true)


## How much the lights are needed: 1 at night and at dawn, 0 in daylight.
func _dark_level(main: Node) -> float:
	var clock: Variant = main.get("clock")
	if clock == null or not (clock as Object).has_method("get_sun_direction"):
		return 0.0
	return VehicleDriveLights.level_for(((clock as Object).call("get_sun_direction") as Vector3).y)


func _set_lights(level: float) -> void:
	if level <= 0.02 and _lights == null:
		return
	if is_equal_approx(level, _light_level) and _lights != null:
		return
	if _lights == null or not is_instance_valid(_lights):
		if _model == null or _design.is_empty():
			return
		_lights = VehicleDriveLights.ensure(_model, _design)
	_light_level = level
	VehicleDriveLights.set_level(_lights, level)


func _capture_home() -> void:
	_home_pos = _prop.global_position
	_home_yaw = _model.rotation.y if _model != null else 0.0
	_have_home = true
	var main := _main()
	if main == null:
		return
	_lift = _home_pos.y - _ground(main, _home_pos.x, _home_pos.z)


func _record() -> Dictionary:
	var main := _main()
	return PlacedPropService.get_prop_record(main, prop_id) if main != null else {}


func _refresh(main: Node) -> void:
	var rec := PlacedPropService.get_prop_record(main, prop_id)
	var a: Variant = rec.get("arrival", {})
	_arrival = a if a is Dictionary else {}
	var dp: Variant = rec.get("departure", {})
	_departure = dp if dp is Dictionary else {}
	if _design.is_empty():
		_design = VehicleDesign.solve(VehicleBuilder.spec_for_record(rec))
		_wheelbase = VehicleBuilder.wheelbase_of(_design)
	_tow_arrival = {}
	_tow_departure = {}
	_tow_id = str(rec.get("hitched_to", ""))
	if not _tow_id.is_empty():
		var trec := PlacedPropService.get_prop_record(main, _tow_id)
		var ta: Variant = trec.get("arrival", {})
		var td: Variant = trec.get("departure", {})
		if ta is Dictionary:
			_tow_arrival = ta
		if td is Dictionary:
			_tow_departure = td
		_tow_park = Vector2(float(trec.get("x", 0.0)), float(trec.get("z", 0.0)))
		_tow_park_yaw = deg_to_rad(float(trec.get("yaw", 0.0)))
		if _tow_design.is_empty() and not (_tow_arrival.is_empty() and _tow_departure.is_empty()):
			_tow_design = VehicleDesign.solve(VehicleBuilder.spec_for_record(trec))
	if _state == STATE_IDLE or _state == "":
		_cargo_ids.clear()
		var layer := PlacedPropService._layer_for_main(main)
		if layer != null:
			for r in layer.props:
				var cr: Dictionary = r
				if str(cr.get("stowed_in", "")) == prop_id:
					_cargo_ids.append(str(cr.get("id", "")))
		_capture_home()


## The ground under the road, from a 1 m grid of heights asked once each
## (a vehicle on a long routed drive passes the same ground every frame of a
## replay), blended between the four around the point.
var _gy_cache: Dictionary = {}
const GY_CACHE_MAX := 8192


## The ground moved under the roads (F-058: the streets were graded): ask again.
func forget_ground() -> void:
	_gy_cache.clear()


func _ground_on_road(main: Node, p: Vector2) -> float:
	var x0 := floori(p.x)
	var z0 := floori(p.y)
	var fx := p.x - float(x0)
	var fz := p.y - float(z0)
	var h00 := _gy(main, x0, z0)
	var h10 := _gy(main, x0 + 1, z0)
	var h01 := _gy(main, x0, z0 + 1)
	var h11 := _gy(main, x0 + 1, z0 + 1)
	if is_nan(h00) or is_nan(h10) or is_nan(h01) or is_nan(h11):
		return TerrainSurfaceQuery.ground_height_at(main, p.x, p.y)
	return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz)


## The deck of the bridge its road is on there: by the road's heading and layer,
## never by height (NAN = not on it yet).
func _deck_on_road(main: Node, p: Vector2, yaw: float, layer: int) -> float:
	var ld := TerrainSurfaceQuery.find_terrain_loader(main)
	var s: DeckSet = ld.call("city_deck_set") if ld != null and ld.has_method("city_deck_set") else null
	return NAN if s == null else s.road_y(p.x, p.y, Vector2(sin(yaw), cos(yaw)), layer)


func _gy(main: Node, x: int, z: int) -> float:
	var k := Vector2i(x, z)
	if _gy_cache.has(k):
		return float(_gy_cache[k])
	if _gy_cache.size() >= GY_CACHE_MAX:
		_gy_cache.clear()
	var g := TerrainSurfaceQuery.ground_height_at(main, float(x), float(z))
	_gy_cache[k] = g
	return g


func _ground(main: Node, x: float, z: float) -> float:
	var g := TerrainSurfaceQuery.ground_height_at(main, x, z)
	return g if not is_nan(g) else _home_pos.y


## Stowed crates ride in the vehicle: hidden while it is away, carried at
## their place in it while it drives and when it parks (VehicleCargo's one
## stowed-crate rule, off the prop's ground point and the model's yaw).
func _move_cargo(main: Node, shown: bool) -> void:
	var ground := _prop.global_position - Vector3(0.0, _lift, 0.0)
	var yaw := _model.rotation.y if _model != null else 0.0
	for cid in _cargo_ids:
		var node := PlacedPropRuntime.find_by_prop_id(main, str(cid)) as Node3D
		if node == null:
			continue
		var crec := PlacedPropService.get_prop_record(main, str(cid))
		# A crate the crew has carried out is no longer the vehicle's.
		if str(crec.get("stowed_in", "")) != prop_id:
			continue
		node.visible = shown and not bool(crec.get("hidden_3d", false))
		if shown:
			VehicleCargo.place_stowed_node(node, ground, yaw, crec)
