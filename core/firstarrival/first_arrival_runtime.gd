class_name FirstArrivalRuntime
extends Node

## What runs beside a first-arrival world (F-041 P3), a child of Main:
##  - the convoy camera STUB: a camera claim `convoy_follow` on a fixed high
##    three-quarter view of the lead vehicle while one is on the road (P9 does
##    the look). It lets go when the last vehicle parks, or the moment the
##    player presses Esc or moves;
##  - the "Real rules" chip: shown while this world locks out the computer's
##    testing switches, and a click turns the lock off (and back on);
##  - the record's `done`: once the DEPLOY has finished.

const POLL_S := 0.25
const STATE_POLL_S := 2.0

var _main: Node = null
var _loader: Node = null
var _cam: Camera3D = null
var _claimed := false
var _dismissed := false
var _accum := 0.0
var _state_accum := 99.0
var _state: Dictionary = {}
var _chip: Button = null
var _holder: Control = null


func _ready() -> void:
	_main = get_parent()
	_loader = _main.find_child("TerrainLoader", true, false) if _main != null else null
	_cam = Camera3D.new()
	_cam.name = "ConvoyCam"
	_cam.fov = 55.0
	add_child(_cam)
	_chip = Button.new()
	_chip.name = "real_rules_chip"
	_chip.focus_mode = Control.FOCUS_NONE
	_chip.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_chip.add_theme_stylebox_override("normal", UITheme.chip_style(Color(0.05, 0.13, 0.08, 0.95)))
	_chip.add_theme_stylebox_override("hover", UITheme.chip_style(Color(0.08, 0.18, 0.11, 0.97)))
	_chip.add_theme_stylebox_override("pressed", UITheme.chip_style(Color(0.08, 0.18, 0.11, 0.97)))
	_chip.visible = false
	_chip.pressed.connect(_on_chip_pressed)
	# On the HUD's own canvas layer, in a holder that never takes the mouse.
	_holder = Control.new()
	_holder.name = "FirstArrivalChipHolder"
	_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_holder.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_holder.add_child(_chip)
	var ui := _main.get_node_or_null("UILayer") if _main != null else null
	(ui if ui != null else self).add_child(_holder)
	HudLayout.register(_chip, "first_arrival_rules", "top_center", {"order": 6, "tuckable": true,
		"title": "Real rules", "size": func() -> Vector2: return _chip.get_combined_minimum_size()})
	_refresh_chip()


func chip() -> Button:
	return _chip


func camera() -> Camera3D:
	return _cam


func is_following() -> bool:
	return _claimed


func _exit_tree() -> void:
	_release()
	if _holder != null and is_instance_valid(_holder):
		_holder.queue_free()


func _on_chip_pressed() -> void:
	var locked := PopTestPrefs.real_rules()
	FirstArrival.set_rules("off" if locked else "real")
	_state = FirstArrival.read_state()
	_refresh_chip()


func _refresh_chip() -> void:
	var s := _state
	var shown := str(s.get("state", "")) in [FirstArrival.STATE_RUNNING, FirstArrival.STATE_DONE]
	_chip.visible = shown
	if not shown:
		return
	var locked := PopTestPrefs.real_rules()
	_chip.text = I18n.t("Real rules") if locked else I18n.t("Rules unlocked")
	_chip.add_theme_color_override("font_color", Color(0.55, 0.9, 0.6) if locked else Color(0.95, 0.75, 0.4))
	_chip.tooltip_text = I18n.t(
		"This world ignores this computer's testing switches (ideal supply, no departures ...): it is played on the true rules. Click to unlock it for this world."
		if locked else
		"The testing switches reach this world again. Click to lock the true rules back on.")
	_chip.reset_size()


func _process(delta: float) -> void:
	# The player lets go of the convoy camera at once, polled every frame.
	if _claimed and (Input.is_action_just_pressed("ui_cancel")
			or Input.get_vector("move_left", "move_right", "move_forward", "move_back").length() > 0.1):
		_dismissed = true
		_release()
	_accum += delta
	_state_accum += delta
	if _state_accum >= STATE_POLL_S:
		_state_accum = 0.0
		_state = FirstArrival.read_state()
		_refresh_chip()
	if _accum < POLL_S:
		return
	_accum = 0.0
	_tick()


func _tick() -> void:
	if _main == null or _loader == null or not _loader.has_method("placed_prop_records"):
		return
	var now := float(_main.call("get_absolute_hours"))
	var records: Array = _loader.call("placed_prop_records")
	var lead := FirstArrival.lead_driving(records, now)
	if lead.is_empty():
		_dismissed = false   # the next drive-in may be followed again
		_release()
		_finish_if_done(now)
		return
	if _dismissed or float(_main.get("time_scale")) <= 0.0 \
			or str(_state.get("state", "")) != FirstArrival.STATE_RUNNING:
		return
	var pos: Vector2 = lead["pos"]
	var gy := TerrainSurfaceQuery.ground_height_at(_main, pos.x, pos.y)
	_cam.global_transform = FirstArrival.convoy_pose(pos, float(lead["yaw"]), gy)
	if not _claimed and _main.has_method("push_camera_claim"):
		_claimed = bool(_main.call("push_camera_claim", FirstArrival.CLAIM, {"camera_id": _cam.get_instance_id()}))


func _release() -> void:
	if _claimed and _main != null and is_instance_valid(_main) and _main.has_method("pop_camera_claim"):
		_main.call("pop_camera_claim", FirstArrival.CLAIM)
	_claimed = false


## The record says "done" once the DEPLOY is behind us and no crew work is left.
func _finish_if_done(now: float) -> void:
	if str(_state.get("state", "")) != FirstArrival.STATE_RUNNING:
		return
	if now < float(_state.get("deploy_h", INF)) + 0.1:
		return
	var sgv := ServiceLocator.graph()
	if sgv == null or not sgv.has_method("site_deploy"):
		return
	var dir: Object = sgv.call("site_deploy")
	if dir == null or bool((dir.call("status") as Dictionary).get("active", false)):
		return
	# Read the DEPLOY's own stamp. Never `inventory()`: it heals "stuck"
	# builds as it lists, and a finished StarShade whose site still holds the
	# run (to play its opening sweep) read as stuck and lost the sweep.
	var rec: Dictionary = dir.call("record")
	var deploy_h := float(_state.get("deploy_h", INF))
	var fired_done := false
	for ev in rec.get("events", []):
		var e := ev as Dictionary
		if str(e.get("action", "")) != SiteDeploySchedule.ACTION_DEPLOY \
				or absf(float(e.get("at_h", 0.0)) - deploy_h) > 0.01:
			continue
		fired_done = bool(SiteDeploySchedule.fired_info(rec, str(e.get("id", ""))).get("done", false))
	if not fired_done:
		return
	_state["state"] = FirstArrival.STATE_DONE
	FirstArrival.write_state(_state)
