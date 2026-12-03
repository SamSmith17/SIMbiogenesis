class_name FirstArrivalRuntime
extends Node

## What runs beside a first-arrival world (F-041 P3), a child of Main:
##  - the convoy camera STUB: a camera claim `convoy_follow` on a fixed high
##    three-quarter view of the lead vehicle while one is on the road (P9 does
##    the look). It lets go when the last vehicle parks, or the moment the
##    player presses Esc or moves;
##  - the "Real rules" chip: shown while this world locks out the computer's
##    testing switches, and a click turns the lock off (and back on);
##  - the record's `done`: once the DEPLOY has finished;
##  - the objective card (P4): four goals read from the world once a second
##    (ArrivalGoals), their ticks kept in the record as `goals` {id: abs h},
##    and one nudge when a need runs short. `dismissed` keeps it hidden;
##  - checkpoints (P5): at each milestone (ArrivalMilestones: the dawns of the
##    first week, the arrival, power on, a collapse warning) the world is saved
##    and copied (WorldCheckpoints) a few MB a frame, never all at once.

const POLL_S := 0.25
const STATE_POLL_S := 2.0
const GOALS_POLL_S := 1.0
const CardScript := preload("res://scenes/ui/hud/arrival_objective_card.gd")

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


func goals_card() -> PanelContainer:
	return _card


## The last context the goals were read from (for checks).
func goals_context() -> Dictionary:
	return _goal_ctx


func camera() -> Camera3D:
	return _cam


func is_following() -> bool:
	return _claimed


func _exit_tree() -> void:
	_release()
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
		_dismissed = true
		_release()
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
	var nudge := {}
	if st == FirstArrival.STATE_RUNNING and now >= float(ctx.get("arrive_h", INF)):
		nudge = ArrivalGoals.nudge_for(ctx.get("channels", {}))
	_card.call("set_view", {"rows": rows, "done_n": ArrivalGoals.done_count(merged, now),
		"total": ArrivalGoals.ORDER.size(), "nudge": nudge})


func _ensure_card() -> void:
	if _card != null and is_instance_valid(_card):
		return
	_card = CardScript.new()
	var ui := _main.get_node_or_null("UILayer") if _main != null else null
	(ui if ui != null else self).add_child(_card)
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
		"greenhouses": 0, "channels": {}}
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
	return ctx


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
