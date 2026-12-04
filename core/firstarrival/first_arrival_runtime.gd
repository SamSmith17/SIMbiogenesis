class_name FirstArrivalRuntime
extends Node

## What runs beside a first-arrival world (F-041 P3), a child of Main:
##  - the convoy camera (P9, ArrivalCamera): a camera claim `convoy_follow`
##    while the convoy drives in: a chase behind the lead vehicle, a crane up
##    over where it stops, a settle on the unload, then a glide back to the
##    player's camera. It lets go by itself at the end, or the moment the
##    player presses Esc or moves. While it follows, the clock runs no faster
##    than ArrivalCamera.FILM_SPEED_X (a clock claim under the same name,
##    dropped when the player changes the speed);
##  - the "Real rules" chip: shown while this world locks out the computer's
##    testing switches, and a click turns the lock off (and back on);
##  - the record's `done`: once the DEPLOY has finished;
##  - the objective card (P4): four goals read from the world once a second
##    (ArrivalGoals), their ticks kept in the record as `goals` {id: abs h},
##    and one nudge when a need runs short. `dismissed` keeps it hidden;
##  - checkpoints (P5): at each milestone (ArrivalMilestones: the dawns of the
##    first week, the arrival, power on, a collapse warning) the world is saved
##    and copied (WorldCheckpoints) a few MB a frame, never all at once;
##  - camp growth (P14): while the crew thrives (ArrivalMilestones.growth_due)
##    a vehicle with a few new people drives in (FirstArrival.begin_growth);
##    once it is here they join the camp at its door (bridge.camp_grow).
##    Forward only: a scrub back does not take them away again.

const POLL_S := 0.25
const STATE_POLL_S := 2.0
const GOALS_POLL_S := 1.0
const CardScript := preload("res://scenes/ui/hud/arrival_objective_card.gd")
## A restocked crew's vehicles set off this long after the call.
const CALL_BACK_AFTER_H := 2.0 / 60.0

var _main: Node = null
var _loader: Node = null
var _cam: Camera3D = null
var _claimed := false
var _dismissed := false
var _last_tick_h := -INF
var _shot: ArrivalCamera = null
var _film_claimed := false
var _film_base := 0.0
var _accum := 0.0
var _state_accum := 99.0
var _state: Dictionary = {}
var _chip: Button = null
var _holder: Control = null
var _card: PanelContainer = null
var _goals_accum := 99.0
var _goal_ctx: Dictionary = {}
var _cp_job: WorldCheckpoints.CopyJob = null
var _cp_prev_h := NAN
var _cp_taken: Dictionary = {}
var _cp_taken_id := ""
var _cp_queue: Array = []
var _cp_wait := 0
## 0 = idle, 1 = flushed (the snapshot goes on the next pacer frame).
var _cp_phase := 0
var _cp_next: Dictionary = {}
# The collapse scene (P6).
var _warn_chip: Button = null
var _phase := "ok"
var _alarm_set := false
var _sent_home := false
var _outcome_card: ModalFrame = null
# Camp growth (P14).
var _growth_last_h := NAN
## Keys laid over the growth context (checks force a thriving camp).
var growth_override: Dictionary = {}
## The last verdict ({due, k, reason}), for checks and readouts.
var growth_verdict: Dictionary = {}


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
	# The collapse warning: red, above everything else on the top centre.
	_warn_chip = Button.new()
	_warn_chip.name = "arrival_warning_chip"
	_warn_chip.focus_mode = Control.FOCUS_NONE
	_warn_chip.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_warn_chip.add_theme_color_override("font_color", Color(1.0, 0.86, 0.84))
	_warn_chip.add_theme_stylebox_override("normal", UITheme.chip_style(Color(0.42, 0.07, 0.06, 0.96)))
	_warn_chip.add_theme_stylebox_override("hover", UITheme.chip_style(Color(0.52, 0.09, 0.08, 0.98)))
	_warn_chip.add_theme_stylebox_override("pressed", UITheme.chip_style(Color(0.52, 0.09, 0.08, 0.98)))
	_warn_chip.icon = UiIcons.icon("triangle-alert", 16)
	_warn_chip.visible = false
	_warn_chip.pressed.connect(_on_warn_chip_pressed)
	_holder.add_child(_warn_chip)
	HudLayout.register(_warn_chip, "first_arrival_warning", "top_center", {"order": 1, "tuckable": false,
		"title": "Leaving", "size": func() -> Vector2: return _warn_chip.get_combined_minimum_size()})
	_refresh_chip()


func chip() -> Button:
	return _chip


func goals_card() -> PanelContainer:
	return _card


## The last context the goals were read from (for checks).
func goals_context() -> Dictionary:
	return _goal_ctx


func camera() -> Camera3D:
	return _cam


func is_following() -> bool:
	return _claimed


## Hand the view back now, as Esc does; the shot does not start again.
func let_go() -> void:
	if not _claimed:
		return
	_dismissed = true
	if _shot != null and _shot.is_out():
		_exodus_shot_done = true
	_release()


## The shot's phase (ArrivalCamera.PHASE_*), "" while it does not follow.
func camera_phase() -> String:
	return _shot.phase if _claimed and _shot != null else ""


## Whether the follow holds the clock at film speed (for checks).
## The vehicle the running shot is on ("" with no shot).
func camera_lead_id() -> String:
	return _shot.lead_id if _claimed and _shot != null else ""


func film_speed_held() -> bool:
	return _film_claimed


func _exit_tree() -> void:
	_release()
	_set_alarm("", "")
	if _holder != null and is_instance_valid(_holder):
		_holder.queue_free()
	if _card != null and is_instance_valid(_card):
		_card.queue_free()
	if _cp_job != null:
		# The copy's worker must not outlive the scene; finish it here.
		_cp_job.wait()
		WorldCheckpoints.finish(_cp_job)
		_cp_job = null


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
		let_go()
	if _claimed:
		_camera_frame(delta)
	_accum += delta
	_state_accum += delta
	_goals_accum += delta
	if _state_accum >= STATE_POLL_S:
		_state_accum = 0.0
		_state = FirstArrival.read_state()
		_refresh_chip()
	if _goals_accum >= GOALS_POLL_S:
		_goals_accum = 0.0
		refresh_goals()
	_step_checkpoint()
	if _accum < POLL_S:
		return
	_accum = 0.0
	_tick()


func _tick() -> void:
	if _main == null or _loader == null or not _loader.has_method("placed_prop_records"):
		return
	var now := float(_main.call("get_absolute_hours"))
	# A scrub back replays the drive: the shot the player let go of may be
	# followed again (at speed the road can be empty for less than a poll).
	if now < _last_tick_h - 1e-4 and not _claimed:
		_dismissed = false
	_last_tick_h = now
	var records: Array = _loader.call("placed_prop_records")
	_sync_arrival_doors(records, now)
	if _begin_exodus_shot(records, now):
		return
	var lead := FirstArrival.lead_driving(records, now)
	if lead.is_empty():
		# Nobody on the road. A shot in its settle or outro ends by itself.
		if not _claimed:
			_dismissed = false   # the next drive-in may be followed again
		_finish_if_done(now)
		return
	if _claimed or _dismissed or float(_main.get("time_scale")) <= 0.0 \
			or str(_state.get("state", "")) != FirstArrival.STATE_RUNNING:
		return
	# The crew's own convoy leaving is the exodus shot's (see below), never the
	# plain chase: _phase refreshes once a second, and at speed the convoy can
	# set off while it still reads "warning".
	# During a collapse no plain chase at all: a LEAVE takes every vehicle on
	# site, and another camp's pulling out first would hold the camera while
	# the crew's convoy leaves unwatched.
	if _phase in ["leaving", "gone"] or _crew_left() or exodus_vehicles().has(str(lead["id"])):
		return
	if not _main.has_method("push_camera_claim"):
		return
	# Over the road: on the vehicle's left where traffic keeps right.
	var left := RoadRules.drives_left(float(_main.get("latitude")), float(_main.get("longitude")))
	_shot = ArrivalCamera.new()
	_shot.begin(_main, records, now, str(lead["id"]), 1.0 if left else -1.0)
	if not _shot.step(_main, _cam, 0.0, now):
		_shot = null
		return
	_claimed = bool(_main.call("push_camera_claim", FirstArrival.CLAIM, {"camera_id": _cam.get_instance_id()}))
	if _claimed:
		_hold_film_speed()
	else:
		_shot = null


## The exodus shot (P10): when the crew gives up, the camera watches them
## board and the convoy go (ArrivalCamera.begin_out). It starts
## ArrivalCamera.BOARD_LEAD_S before the last person boards, once per
## collapse; Esc or movement ends it for good. Other departures (a LEAVE the
## player scheduled, a pack-up) keep the plain chase.
var _exodus_shot_done := false


## The vehicles the crew boarded (from the bridge's walk records), in order.
func exodus_vehicles() -> Array:
	var hab := str(_state.get("hab", ""))
	var sgv := ServiceLocator.graph()
	var bridge: Object = sgv.call("npc_population_bridge") if sgv != null and sgv.has_method("npc_population_bridge") else null
	if hab.is_empty() or bridge == null or not bridge.has_method("leavers"):
		return []
	var out: Array = []
	for r in bridge.call("leavers", hab):
		var vid := str((r as Dictionary).get("vehicle", ""))
		if not vid.is_empty() and not out.has(vid):
			out.append(vid)
	return out


## The crew's camp is empty and its people are boarding or aboard, read from
## the bridge now (the outcome phase lags it by up to a second).
func _crew_left() -> bool:
	var hab := str(_state.get("hab", ""))
	var sgv := ServiceLocator.graph()
	var bridge: Object = sgv.call("npc_population_bridge") if sgv != null and sgv.has_method("npc_population_bridge") else null
	if hab.is_empty() or bridge == null or not bridge.has_method("camp_deserted") or not bridge.has_method("leavers"):
		return false
	return bool(bridge.call("camp_deserted", hab)) and not (bridge.call("leavers", hab) as Array).is_empty()


## Start the exodus shot when it is due. True = it started (or is running).
func _begin_exodus_shot(records: Array, now: float) -> bool:
	if _phase == "ok":
		_exodus_shot_done = false
	if _phase != "leaving" and not _crew_left():
		return false
	if _claimed:
		return _shot != null and _shot.is_out()
	if _exodus_shot_done or float(_main.get("time_scale")) <= 0.0 or not _main.has_method("push_camera_claim"):
		return false
	var sgv := ServiceLocator.graph()
	var bridge: Object = sgv.call("npc_population_bridge") if sgv != null and sgv.has_method("npc_population_bridge") else null
	if bridge == null or not bridge.has_method("exodus_h"):
		return false
	var last := float(bridge.call("exodus_h", str(_state.get("hab", ""))))
	if last == -INF or now < last - ArrivalCamera.BOARD_LEAD_S / 3600.0:
		return false
	var ids := exodus_vehicles()
	# Only while one of them still stands here or is on the road.
	var here := false
	for r in records:
		var rec: Dictionary = r
		if ids.has(str(rec.get("id", ""))) \
				and str(VehicleDrive.pose_of(rec, now).get("state", "")) != VehicleDrive.STATE_AWAY:
			here = true
			break
	if ids.is_empty() or not here:
		return false
	var left := RoadRules.drives_left(float(_main.get("latitude")), float(_main.get("longitude")))
	_shot = ArrivalCamera.new()
	_shot.begin_out(_main, records, now, ids, 1.0 if left else -1.0)
	if not _shot.step(_main, _cam, 0.0, now):
		_shot = null
		_exodus_shot_done = true
		return false
	_claimed = bool(_main.call("push_camera_claim", FirstArrival.CLAIM, {"camera_id": _cam.get_instance_id()}))
	if _claimed:
		_exodus_shot_done = true
		_exodus_phases = []
		_hold_film_speed()
	else:
		_shot = null
	return _claimed


## The phases the last exodus shot went through, in order (for checks).
func exodus_phases() -> Array:
	if _shot != null and _shot.is_out():
		_exodus_phases = _shot.phases_seen.duplicate()
	return _exodus_phases


var _exodus_phases: Array = []


## The door opening (P9). In the settle, each convoy vehicle that is here with
## crates still aboard opens its cargo door (CargoDoors: the loader's own way,
## which keeps it open through the unload and shuts it after). A door opened
## here shuts again if the clock goes back before the vehicle was here.
func _sync_arrival_doors(records: Array, now: float) -> void:
	for vid: String in _doors_opened.keys():
		if now >= float(_doors_opened[vid]):
			continue
		CargoDoors.set_open(PlacedPropRuntime.find_by_prop_id(_main, vid), {}, false)
		_doors_opened.erase(vid)
	if _shot != null and _shot.is_out():
		return
	if not _claimed or _shot == null \
			or not (_shot.phase in [ArrivalCamera.PHASE_SETTLE, ArrivalCamera.PHASE_OUTRO]):
		return
	for id in _shot.convoy_ids():
		var vid2 := str(id)
		var here := _shot.here_h_of(vid2)
		if _doors_opened.has(vid2) or now < here:
			continue
		if VehicleCargo.stowed_in(records, vid2).is_empty():
			continue
		var prop := PlacedPropRuntime.find_by_prop_id(_main, vid2)
		if prop == null:
			continue
		if not CargoDoors.is_open(prop):
			CargoDoors.set_open(prop, PlacedPropService.get_prop_record(_main, vid2), true)
		_doors_opened[vid2] = here


## Convoy vehicle id -> the hour it was here, for the doors this opened.
var _doors_opened: Dictionary = {}


## One frame of the shot. When it ends by itself the claim is popped, and no
## new shot starts until the road is empty again.
func _camera_frame(delta: float) -> void:
	if _shot == null or _main == null:
		_release()
		return
	# The player picked a speed (or paused): the clock is theirs again.
	if _film_claimed and not is_equal_approx(_base_time_scale(), _film_base):
		_drop_film_speed()
	if _shot.step(_main, _cam, delta, float(_main.call("get_absolute_hours"))):
		if _shot.is_out():
			_exodus_phases = _shot.phases_seen.duplicate()
		return
	if _shot.is_out():
		_exodus_phases = _shot.phases_seen.duplicate()
		if not _exodus_phases.has(ArrivalCamera.PHASE_DONE):
			_exodus_phases.append(ArrivalCamera.PHASE_DONE)
	_dismissed = true
	_release()


## The player's own speed, under any claim.
func _base_time_scale() -> float:
	var clock: Variant = _main.get("clock") if _main != null else null
	if clock != null and (clock as Object).get("base_time_scale") != null:
		return float((clock as Object).get("base_time_scale"))
	return float(_main.get("time_scale")) if _main != null else 0.0


## Slow a fast clock to film speed while the camera follows (never speed a
## slow one up).
func _hold_film_speed() -> void:
	var film := ArrivalCamera.FILM_SPEED_X / 3600.0
	if film <= 0.0 or not _main.has_method("push_clock_claim"):
		return
	_film_base = _base_time_scale()
	if _film_base <= film * 1.01:
		return
	_film_claimed = bool(_main.call("push_clock_claim", FirstArrival.CLAIM, {"time_scale": film}))


func _drop_film_speed() -> void:
	if _film_claimed and _main != null and is_instance_valid(_main) and _main.has_method("pop_clock_claim"):
		_main.call("pop_clock_claim", FirstArrival.CLAIM)
	_film_claimed = false


func _release() -> void:
	_drop_film_speed()
	if _claimed and _main != null and is_instance_valid(_main) and _main.has_method("pop_camera_claim"):
		_main.call("pop_camera_claim", FirstArrival.CLAIM)
	_claimed = false
	_shot = null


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


# --- the objective card (P4) -------------------------------------------------------

## Read the world, tick what is met, redraw the card. Public so a check can
## run it at once.
func refresh_goals() -> void:
	var st := str(_state.get("state", ""))
	if not (st in [FirstArrival.STATE_RUNNING, FirstArrival.STATE_DONE]):
		if _card != null and is_instance_valid(_card):
			_card.queue_free()
		_card = null
		return
	if _main == null or _loader == null or not _loader.has_method("placed_prop_records"):
		return
	_ensure_card()
	var ctx := gather_goal_context()
	_goal_ctx = ctx
	var now := float(ctx.get("now_h", 0.0))
	var done: Dictionary = (_state.get("goals", {}) as Dictionary).duplicate()
	var merged := ArrivalGoals.merge_done(done, ArrivalGoals.evaluate(ctx), now)
	if merged != done:
		_state["goals"] = merged
		FirstArrival.set_state_field("goals", merged)
	var rows: Array = []
	for id in ArrivalGoals.ORDER:
		var d := ArrivalGoals.is_done(merged, id, now)
		rows.append({"id": id, "title": ArrivalGoals.title(id), "done": d,
			"line": ArrivalGoals.progress(id, ctx, d)})
	_queue_checkpoints(ctx)
	_refresh_outcome(ctx)
	_step_growth(ctx)
	var nudge := {}
	if st == FirstArrival.STATE_RUNNING and now >= float(ctx.get("arrive_h", INF)):
		nudge = ArrivalGoals.nudge_for(ctx.get("channels", {}))
	_card.call("set_view", {"rows": rows, "done_n": ArrivalGoals.done_count(merged, now),
		"total": ArrivalGoals.ORDER.size(), "nudge": nudge})


func _ensure_card() -> void:
	if _card != null and is_instance_valid(_card):
		return
	_card = CardScript.new()
	# Its own layer just above the panels: opened over its column (a short
	# screen), it must not be under the panels it covers (the settlement
	# view's festival panel took its clicks).
	var layer := get_node_or_null("ArrivalGoalsLayer") as CanvasLayer
	if layer == null:
		layer = CanvasLayer.new()
		layer.name = "ArrivalGoalsLayer"
		layer.layer = UITheme.LAYER_PANEL + 1
		add_child(layer)
	layer.add_child(_card)
	_card.call("set_hidden", bool(_state.get("dismissed", false)))
	_card.connect("hidden_changed", func(on: bool) -> void:
		_state["dismissed"] = on
		FirstArrival.set_state_field("dismissed", on))


## What ArrivalGoals reads, from the world as it stands.
func gather_goal_context() -> Dictionary:
	var now := float(_main.call("get_absolute_hours"))
	var ctx := {"now_h": now, "started_h": float(_state.get("started_abs_h", INF)),
		"arrive_h": float(_state.get("arrive_h", INF)), "crates": 0, "crates_stowed": 0,
		"frame_up": false, "frame_pct": -1.0, "ac_on": false, "people": 0, "people_start": 0,
		"greenhouses": 0, "channels": {}, "walking": 0, "aboard": 0, "vehicles_here": 0,
		"cause": "", "stocks": {}}
	var sgv := ServiceLocator.graph()
	var bridge: Object = sgv.call("npc_population_bridge") if sgv != null and sgv.has_method("npc_population_bridge") else null
	# The kit crates are the props begin() recorded (`deploy_home` goes once
	# they are unpacked); an older record falls back to the tag + deploy_home.
	var kit_ids := {}
	for k in _state.get("kits", []):
		kit_ids[str(k)] = true
	for r in _loader.call("placed_prop_records"):
		var rec: Dictionary = r
		if rec.has(GreenhouseSpec.KEY):
			ctx["greenhouses"] = int(ctx["greenhouses"]) + 1
		var is_kit := (bool(rec.get(FirstArrival.PROP_TAG, false)) and rec.has("deploy_home"))
		if not kit_ids.is_empty():
			is_kit = kit_ids.has(str(rec.get("id", "")))
		if is_kit:
			ctx["crates"] = int(ctx["crates"]) + 1
			if not str(rec.get("stowed_in", "")).is_empty():
				ctx["crates_stowed"] = int(ctx["crates_stowed"]) + 1
		if not is_kit and not bool(rec.get(FirstArrival.PROP_TAG, false)):
			continue
		if str(rec.get("model_id", "")) == FirstArrivalKit.FRAME_MODEL:
			var run: Dictionary = rec.get("build_run") if rec.get("build_run") is Dictionary else {}
			ctx["frame_up"] = not bool(rec.get("packed", false)) and bool(rec.get("linkage_deployed", false)) \
				and run.is_empty()
			if bridge != null and not run.is_empty() and bridge.has_method("linkage_build_status"):
				var bs: Dictionary = bridge.call("linkage_build_status", str(run.get("iid", "")),
					str(run.get("project_id", "")), Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0))), 1.0)
				if bool(bs.get("found", false)):
					ctx["frame_pct"] = clampf(float(bs.get("progress", 0.0)), 0.0, 1.0)
	var solar := _main.get_node_or_null("UILayer/SolarUI")
	if solar != null and solar.has_method("is_ac_output_enabled"):
		ctx["ac_on"] = bool(solar.call("is_ac_output_enabled"))
	if sgv != null:
		var model: GraphModel = sgv.get("model")
		if model != null:
			# The arrival's own crew (begin() records its habitat); an older
			# record counts every simulated camp.
			var hab := str(_state.get("hab", ""))
			for it in model.items:
				var specs: Dictionary = (it as Dictionary).get("specs", {})
				if str(specs.get("role", "")) != "habitat" or not bool(specs.get("pop_driven", false)):
					continue
				if not hab.is_empty() and str((it as Dictionary).get("id", "")) != hab:
					continue
				ctx["people"] = int(ctx["people"]) + int(specs.get("pop_present", specs.get("occupants", 0)))
				ctx["collapse_risk"] = maxf(float(ctx.get("collapse_risk", 0.0)), float(specs.get("pop_collapse_risk", 0.0)))
				ctx["people_start"] = int(ctx["people_start"]) + int(specs.get("occupants", 0))
		if sgv.has_method("compute_closure_metrics"):
			ctx["channels"] = (sgv.call("compute_closure_metrics") as Dictionary).get("channels", {})
		if model != null:
			# The crew's own stores: what is wired to its habitat, or to a
			# machine wired to it (the kitchen's pantry), never the rest of
			# the site (a festival's camps).
			var kinds: Dictionary = CampLedger.compute(model, "root", {},
				_near_items(model, str(_state.get("hab", "")), 2)).get("kinds", {})
			var stocks := {}
			for k in CampProvisioning.SUPPLY_KINDS:
				stocks[k] = float((kinds.get(k, {}) as Dictionary).get("stock", 0.0))
			ctx["stocks"] = stocks
	# Who is leaving and how far they have got (NpcBoarding, the bridge's).
	var hab_id := str(_state.get("hab", ""))
	if bridge != null and not hab_id.is_empty() and bridge.has_method("boarded_count"):
		var bc: Vector2i = bridge.call("boarded_count", hab_id, now)
		ctx["aboard"] = bc.x
		ctx["walking"] = bc.y - bc.x
		ctx["vehicles_here"] = (bridge.call("camp_doors", hab_id, now) as Array).size()
		var sm: Dictionary = bridge.call("summary_for", hab_id)
		ctx["cause"] = str(sm.get("departure_cause", ""))
		# Live, not the habitat's saved pop_present / pop_collapse_risk (written
		# at most twice a sim-hour): the warning must show as people go.
		if sm.has("count") and not bool(bridge.call("is_away", hab_id)):
			ctx["people"] = int(sm["count"])
			ctx["collapse_risk"] = float(sm.get("collapse_risk", ctx.get("collapse_risk", 0.0)))
	return ctx


## The items within `hops` wires of `iid` (both ways), `iid` included.
static func _near_items(model: GraphModel, iid: String, hops: int) -> Array:
	if iid.is_empty():
		return []
	var seen := {iid: true}
	var front := [iid]
	for _h in hops:
		var nxt: Array = []
		for c in model.connections:
			var cd := c as Dictionary
			var a := str(cd.get("source_item_id", ""))
			var b := str(cd.get("target_item_id", ""))
			for pair in [[a, b], [b, a]]:
				if front.has(pair[0]) and not seen.has(pair[1]):
					seen[pair[1]] = true
					nxt.append(pair[1])
		front = nxt
	var out: Array = []
	for id in seen:
		var it: Dictionary = model.get_item(str(id))
		if not it.is_empty():
			out.append(it)
	return out


# --- camp growth (P14) -------------------------------------------------------------

## What growth_due reads for the crew's camp now.
func growth_context(ctx: Dictionary) -> Dictionary:
	var hab := str(_state.get("hab", ""))
	var now := float(ctx.get("now_h", 0.0))
	var gw: Dictionary = ((FirstArrivalKit.template().get("world", {}) as Dictionary).get("growth", {}) as Dictionary)
	var k := int(gw.get("k", 2))
	var out := {"now_h": now, "k": k, "phase": _phase, "morale": 0.0, "roster": 0, "free_beds": 0,
		"days_remaining": 0.0}
	var sgv := ServiceLocator.graph()
	var bridge: Object = sgv.call("npc_population_bridge") if sgv != null and sgv.has_method("npc_population_bridge") else null
	if bridge != null and not hab.is_empty():
		var roster := int(bridge.call("roster_of", hab))
		out["roster"] = roster
		out["morale"] = float((bridge.call("summary_for", hab) as Dictionary).get("mean_morale", 0.0))
		for c in (bridge.call("camp_homes") as Array):
			if str((c as Dictionary).get("id", "")) == hab:
				out["free_beds"] = int(bridge.call("home_bed_count", _main, (c as Dictionary).get("home", Vector2.ZERO))) - roster
				break
		var stocks: Dictionary = ctx.get("stocks", {})
		if not stocks.is_empty():
			out["days_remaining"] = CampProvisioning.days_remaining(stocks, maxi(roster + k, 1))
	for key in growth_override:
		out[key] = growth_override[key]
	return out


## Add the people of a growth vehicle that is here; send the next when due.
## Forward only: a step back of the clock does nothing.
func _step_growth(ctx: Dictionary) -> void:
	var st := str(_state.get("state", ""))
	if not (st in [FirstArrival.STATE_RUNNING, FirstArrival.STATE_DONE]):
		return
	var now := float(ctx.get("now_h", 0.0))
	var prev := _growth_last_h
	_growth_last_h = now
	if is_nan(prev) or now <= prev:
		return
	var hab := str(_state.get("hab", ""))
	var sgv := ServiceLocator.graph()
	var bridge: Object = sgv.call("npc_population_bridge") if sgv != null and sgv.has_method("npc_population_bridge") else null
	var growth: Array = (_state.get("growth", []) as Array).duplicate(true) if _state.get("growth") is Array else []
	var changed := false
	for i in ArrivalMilestones.growth_to_add({"growth": growth}, now):
		var g: Dictionary = growth[i]
		var rec := PlacedPropService.get_prop_record(_main, str(g.get("vehicle_id", "")))
		var door := NpcBoarding.door_for_record(rec) if not rec.is_empty() else {}
		var at := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
		if not door.is_empty():
			at = door["door"]
		var n := 0
		if bridge != null and not hab.is_empty():
			n = int(bridge.call("camp_grow", hab, int(g.get("k", 1)), at))
		g["added"] = true
		g["added_n"] = n
		growth[i] = g
		changed = true
		if n > 0:
			_toast("%s arrived to join the camp." % UiText.count(n, "new person", "new people"))
	if changed:
		_state["growth"] = growth
		FirstArrival.set_state_field("growth", growth)
	for g2 in growth:
		if not bool((g2 as Dictionary).get("added", false)):
			return   # one on its way already
	var gctx := growth_context(ctx)
	growth_verdict = ArrivalMilestones.growth_due(_state, gctx)
	if not bool(growth_verdict.get("due", false)):
		return
	var entry := FirstArrival.begin_growth(_main, int(gctx.get("k", 2)))
	if entry.is_empty():
		growth_verdict = {"due": false, "k": int(gctx.get("k", 2)), "reason": "no free spot for a vehicle"}
		return
	_state = FirstArrival.read_state()
	_toast("Word got out: a van with %s is on its way." % UiText.count(int(entry.get("k", 2)), "person", "people"))


func _toast(text: String) -> void:
	if _main != null and _main.has_method("show_toast"):
		_main.call("show_toast", text)
	else:
		print("first_arrival: ", text)


# --- the collapse scene (P6) --------------------------------------------------------

## The phase (ArrivalOutcome) and what it shows: the red chip and the needs
## strip's alarm while they talk of leaving and while they leave; the card
## once they have gone. At the collapse floor the rest give up too.
func _refresh_outcome(ctx: Dictionary) -> void:
	var st := str(_state.get("state", ""))
	var ph := ArrivalOutcome.phase(ctx) if st in [FirstArrival.STATE_RUNNING, FirstArrival.STATE_DONE] else "ok"
	var start := int(ctx.get("people_start", 0))
	var people := int(ctx.get("people", 0))
	var hab := str(_state.get("hab", ""))
	# The collapse floor: too few left to run the place; the rest go too.
	if people > 0 and start > 0 and people <= int(ceil(float(start) * NpcPopulationEngine.COLLAPSE_FLOOR_FRAC)) \
			and not _sent_home and not hab.is_empty():
		var sgv := ServiceLocator.graph()
		var bridge: Object = sgv.call("npc_population_bridge") if sgv != null and sgv.has_method("npc_population_bridge") else null
		if bridge != null and bridge.has_method("everyone_leaves"):
			bridge.call("everyone_leaves", hab)
			_sent_home = true
	if people > start * 0.5:
		_sent_home = false
	_phase = ph
	match ph:
		"warning":
			_show_warn(ArrivalOutcome.warning_text(ctx), I18n.t("The crew is unravelling"))
			_set_alarm(ArrivalOutcome.alarm_channel(ctx), ArrivalOutcome.warning_text(ctx))
		"leaving":
			_write_collapse_leave(hab)
			var walking := int(ctx.get("walking", 0))
			var text := I18n.tn("{n} is walking to the vehicles.", "{n} are walking to the vehicles.", walking) \
				if walking > 0 else I18n.t("The convoy is leaving.")
			_show_warn(I18n.t(ArrivalOutcome.cause_text(str(ctx.get("cause", "")))) + " " + text,
				I18n.t("The crew is leaving"))
			_set_alarm(ArrivalOutcome.alarm_channel(ctx), I18n.t(ArrivalOutcome.cause_text(str(ctx.get("cause", "")))))
		"gone":
			_show_warn(I18n.t("Click to restock and call them back, or go back to a checkpoint."),
				I18n.t("Everyone has left"))
			_set_alarm(ArrivalOutcome.alarm_channel(ctx), I18n.t(ArrivalOutcome.cause_text(str(ctx.get("cause", "")))))
			var oc: Dictionary = _state.get("outcome", {}) if _state.get("outcome") is Dictionary else {}
			if not bool(oc.get("shown", false)):
				oc = {"shown": true, "at_h": float(ctx.get("now_h", 0.0)), "cause": str(ctx.get("cause", "")),
					"left": start}
				_state["outcome"] = oc
				FirstArrival.set_state_field("outcome", oc)
				open_outcome_card()
		_:
			_warn_chip.visible = false
			_set_alarm("", "")
	_outcome_ctx = ctx


var _outcome_ctx: Dictionary = {}


## The crew's camp is empty and everyone is aboard: the convoy leaves a
## minute later (a LEAVE event by "collapse"). Written once per collapse.
func _write_collapse_leave(hab: String) -> void:
	var oc: Dictionary = _state.get("outcome", {}) if _state.get("outcome") is Dictionary else {}
	if oc.has("leave_h") or hab.is_empty():
		return
	var sgv := ServiceLocator.graph()
	var bridge: Object = sgv.call("npc_population_bridge") if sgv != null and sgv.has_method("npc_population_bridge") else null
	if bridge == null or not bridge.has_method("exodus_h"):
		return
	var e := float(bridge.call("exodus_h", hab))
	if e == -INF:
		return
	var sd: Variant = sgv.call("site_deploy") if sgv.has_method("site_deploy") else null
	if sd == null:
		return
	var at := e + NpcPopulationBridge.EXODUS_AFTER_H
	sd.call("add_event", SiteDeploySchedule.ACTION_LEAVE, at, "collapse")
	# They leave as a convoy (P10), not four minutes apart.
	if sd.has_method("set_drive_spacing"):
		sd.call("set_drive_spacing", SiteDeploySchedule.ACTION_LEAVE, FirstArrival.CONVOY_HEADWAY_H)
	oc["leave_h"] = at
	_state["outcome"] = oc
	FirstArrival.set_state_field("outcome", oc)


func _show_warn(text: String, title: String) -> void:
	_warn_chip.tooltip_text = text
	# A share of the screen, not a fixed width: the top-centre row also holds
	# the peak score, the rules chip and the optimizer (the whole sentence is
	# the tooltip).
	var max_w := clampf(_warn_chip.get_viewport_rect().size.x * 0.28, 260.0, 640.0)
	var t := UiText.fit(_warn_chip.get_theme_font("font"), title + " — " + text, UITheme.FONT_SM, max_w,
		"arrival_warning_chip")
	if _warn_chip.text != t:
		_warn_chip.text = t
		_warn_chip.reset_size()
	_warn_chip.visible = true


func _set_alarm(kind: String, why: String) -> void:
	var tl := _main.get_node_or_null("UILayer/TimelineUI") if _main != null and is_instance_valid(_main) else null
	if tl == null or not tl.has_method("set_needs_alarm"):
		return
	if kind.is_empty():
		if _alarm_set:
			tl.call("set_needs_alarm", "", "")
			_alarm_set = false
		return
	var cur: Dictionary = tl.call("needs_alarm")
	if cur.size() != 1 or str(cur.get(kind, "")) != why:
		tl.call("set_needs_alarm", "", "")
		tl.call("set_needs_alarm", kind, why)
	_alarm_set = true


func _on_warn_chip_pressed() -> void:
	if _phase == "gone":
		open_outcome_card()


## The phase the collapse scene is in (for checks).
func outcome_phase() -> String:
	return _phase


func outcome_card() -> ModalFrame:
	return _outcome_card if _outcome_card != null and is_instance_valid(_outcome_card) else null


## Open the card (Restock / Go back / Keep watching).
func open_outcome_card() -> ModalFrame:
	if outcome_card() != null:
		return _outcome_card
	var ctx := _outcome_ctx
	var start := int(ctx.get("people_start", 0))
	var r := ArrivalOutcome.restock(start, ctx.get("stocks", {}))
	var oc: Dictionary = _state.get("outcome", {}) if _state.get("outcome") is Dictionary else {}
	var when := ""
	if oc.has("at_h"):
		var d := CelestialClock.new().abs_hours_to_date(float(oc["at_h"]))
		var hh := float(d.get("day_time", 0.0))
		var started := float(_state.get("arrive_h", float(oc["at_h"])))
		when = I18n.f("They left on day {day}, at {hh}:{mm}.", {
			"day": int(floor((float(oc["at_h"]) - started) / 24.0)) + 1,
			"hh": "%02d" % int(hh), "mm": "%02d" % int(fmod(hh, 1.0) * 60.0)})
	var host: Node = _main.get_node_or_null("UILayer") if _main != null else null
	_outcome_card = ArrivalOutcomeCard.open(host if host != null else self, {
		"start": start, "cause_line": I18n.t(ArrivalOutcome.cause_text(str(oc.get("cause", ctx.get("cause", ""))))),
		"restock_line": ArrivalOutcome.restock_text(r), "when": when,
		"checkpoints": WorldCheckpoints.list(WorldSession.active_id()).size()},
		restock_and_call_back, go_back_to_checkpoint)
	return _outcome_card


## Deliver a week of supplies, a fresh crew, and drive them back in: the
## habitat restocked (`provision_habitat` "week"), its roster rebuilt
## (`reset_population`), the collapse LEAVE removed and the ARRIVE moved to a
## few minutes from now, so the vehicles drive in through the gate again.
func restock_and_call_back() -> bool:
	var hab := str(_state.get("hab", ""))
	var sgv := ServiceLocator.graph()
	if hab.is_empty() or sgv == null or _main == null:
		return false
	if sgv.has_method("provision_habitat"):
		sgv.call("provision_habitat", hab, "week")
	var bridge: Object = sgv.call("npc_population_bridge") if sgv.has_method("npc_population_bridge") else null
	var model: GraphModel = sgv.get("model")
	if bridge != null and bridge.has_method("reset_population"):
		bridge.call("reset_population", hab, model, _main)
	var now := float(_main.call("get_absolute_hours"))
	var sd: Variant = sgv.call("site_deploy") if sgv.has_method("site_deploy") else null
	if sd != null:
		var lv: Dictionary = sd.call("event_of", SiteDeploySchedule.ACTION_LEAVE)
		if not lv.is_empty():
			sd.call("remove_event", str(lv.get("id", "")))
		sd.call("add_event", SiteDeploySchedule.ACTION_ARRIVE, now + CALL_BACK_AFTER_H)
	_state["outcome"] = {}
	FirstArrival.set_state_field("outcome", {})
	_sent_home = false
	_warn_chip.visible = false
	_set_alarm("", "")
	return true


## Open the world's checkpoints (Go back lives there).
func go_back_to_checkpoint() -> void:
	var host: Node = _main.get_node_or_null("UILayer") if _main != null else null
	CheckpointsWindow.open(host if host != null else self, WorldSession.active_id())


# --- checkpoints (P5) ----------------------------------------------------------------

## A checkpoint is being written (for checks).
func checkpoint_busy() -> bool:
	return _cp_job != null or not _cp_queue.is_empty() or _cp_phase != 0


## Queue the milestones the clock just crossed (timed ones from the record,
## event ones from the goals and the crew). Called once a second.
func _queue_checkpoints(ctx: Dictionary) -> void:
	var wid := WorldSession.active_id()
	if wid.is_empty():
		return
	if wid != _cp_taken_id:
		_cp_taken_id = wid
		_cp_taken = WorldCheckpoints.taken_keys(wid)
	var now := float(ctx.get("now_h", 0.0))
	var prev := _cp_prev_h
	_cp_prev_h = now
	if is_nan(prev):
		return
	var queued := {}
	for q in _cp_queue:
		queued[str((q as Dictionary).get("key", ""))] = true
	var skip := _cp_taken.duplicate()
	skip.merge(queued)
	var ms := ArrivalMilestones.milestone_hours(_state)
	var goals: Dictionary = _state.get("goals", {})
	if goals.has(ArrivalGoals.POWER):
		ms.append(ArrivalMilestones.event_milestone("powered", float(goals[ArrivalGoals.POWER])))
	if float(ctx.get("collapse_risk", 0.0)) >= ArrivalMilestones.COLLAPSE_RISK:
		ms.append(ArrivalMilestones.event_milestone("collapse", now))
	for m in WorldCheckpoints.due(ms, prev, now, skip):
		_cp_queue.append(m)


## One frame of checkpoint work: start the next queued one (saving the world
## takes a FramePacer turn), or copy a few MB of the one being written.
func _step_checkpoint() -> void:
	if _cp_job != null:
		if _cp_job.poll():
			var entry := WorldCheckpoints.finish(_cp_job)
			_cp_job = null
			if not entry.is_empty():
				_cp_taken[str(entry.get("key", ""))] = true
				print("first_arrival: checkpoint %s (%s) %d bytes" % [str(entry.get("label", "")),
					str(entry.get("id", "")), int(entry.get("bytes", 0))])
				if _main != null and _main.has_method("show_toast"):
					_main.call("show_toast", "Checkpoint saved: %s" % str(entry.get("label", "")))
		return
	if _cp_queue.is_empty() and _cp_phase == 0:
		return
	if not FramePacer.claim("checkpoint", _cp_wait):
		_cp_wait += 1
		return
	_cp_wait = 0
	var wid := WorldSession.active_id()
	if wid.is_empty():
		_cp_phase = 0
		return
	# The save on two pacer frames (the flush is the heavy half), then the copy.
	if _cp_phase == 0:
		_cp_next = _cp_queue.pop_front()
		WorldSession.flush(_main)
		_cp_phase = 1
		return
	_cp_phase = 0
	var m := _cp_next
	if not WorldSession.save_snapshot_now(_main):
		return
	_cp_job = WorldCheckpoints.begin_copy(wid, {"key": str(m.get("key", "")), "kind": str(m.get("kind", "")),
		"label": str(m.get("label", "")), "at_abs_h": float(m.get("at_h", 0.0))})
	if _cp_job != null:
		_cp_job.start_async()
