extends Node

## The camera for looking over a sun and shade study from above (the dock's
## "Look from above"): drag to move, right-drag to turn and tilt, wheel to go
## nearer. The player's own camera and body wait where they are.

const CLAIM := "solar_access_view"
const DIST_MIN := 8.0

var cam := Camera3D.new()
var active := false

var _main: Node
var _focus := Vector3.ZERO
var _dist := 100.0
var _max := 4000.0
var _yaw := 0.0
var _pitch := deg_to_rad(-62.0)
var _drag := 0
var _last := Vector2.ZERO
var _player_mode := Node.PROCESS_MODE_INHERIT
var _side_px := 0.0


func _init() -> void:
	cam.fov = 45.0
	cam.near = 0.3
	cam.far = 30000.0
	add_child(cam)


## `side_px` = how much of the window's right side the dock covers.
func open(main: Node, centre: Vector3, size_m: float, side_px: float) -> void:
	_main = main
	_side_px = side_px
	_focus = centre
	_max = maxf(size_m * 6.0, 200.0)
	_dist = size_m * 1.5
	_yaw = 0.0
	_pitch = deg_to_rad(-62.0)
	_put()
	if active:
		return
	active = true
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "shadow_max_distance": 500.0}, false)
	var body := main.get_node_or_null("Player")
	if body != null:
		_player_mode = body.process_mode
		body.process_mode = Node.PROCESS_MODE_DISABLED


func close() -> void:
	if not active:
		return
	active = false
	_drag = 0
	if not is_instance_valid(_main):
		return
	_main.call("pop_camera_claim", CLAIM)
	var body := _main.get_node_or_null("Player")
	if body != null:
		body.process_mode = _player_mode


func look_at_place(p: Vector3, dist: float) -> void:
	_focus = p
	_dist = clampf(dist, DIST_MIN, _max)
	_pitch = deg_to_rad(-48.0)
	_put()


func _put() -> void:
	var b := Basis.from_euler(Vector3(_pitch, _yaw, 0.0))
	cam.global_transform = Transform3D(b, _focus + b.z * _dist)
	var vp := cam.get_viewport()
	var w := vp.get_visible_rect().size if vp != null else Vector2(1920, 1080)
	# The middle of what the dock leaves free.
	cam.h_offset = _dist * tan(deg_to_rad(cam.fov * 0.5)) * _side_px / maxf(w.y, 1.0)


## True when the event was the camera's.
func handle(event: InputEvent) -> bool:
	if not active:
		return false
	if event is InputEventMouseButton:
		var b := event as InputEventMouseButton
		if b.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			if b.pressed:
				_dist = clampf(_dist * (0.88 if b.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 0.88), DIST_MIN, _max)
				_put()
			return true
		if b.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			_drag = b.button_index if b.pressed else 0
			_last = b.position
			return true
	if event is InputEventMouseMotion and _drag != 0:
		var at := (event as InputEventMouseMotion).position
		var r := at - _last
		_last = at
		if _drag == MOUSE_BUTTON_RIGHT:
			_yaw -= r.x * 0.006
			_pitch = clampf(_pitch - r.y * 0.006, deg_to_rad(-89.0), deg_to_rad(-12.0))
		else:
			var h := cam.get_viewport().get_visible_rect().size.y
			var m := 2.0 * _dist * tan(deg_to_rad(cam.fov * 0.5)) / maxf(h, 1.0)
			var right := Vector3(cos(_yaw), 0.0, -sin(_yaw))
			var fwd := Vector3(-sin(_yaw), 0.0, -cos(_yaw))
			_focus += -right * r.x * m + fwd * r.y * m / maxf(sin(-_pitch), 0.3)
		_put()
		return true
	return false


func _exit_tree() -> void:
	close()
