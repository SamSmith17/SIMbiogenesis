class_name StormWatch
extends Node
## "Watch it" (F-048 slice 3): the clock jumps to just before a storm reaches the
## site and runs at a speed that makes the passage last under a minute on screen,
## through a clock claim so the player's own speed is handed back at the end.
##
## It ends when the passage is over, when the player picks another speed, when
## the clock is scrubbed or when asked to (stop). It never keeps the claim past
## that: a stuck clock is the failure to avoid.

signal finished(reason: String)

const OWNER := "storm_watch"
const NODE_NAME := "StormWatch"

var _main: Node = null
var _plan: Dictionary = {}
var _running := false
var _last_h := 0.0
var _base_scale := 0.0
var _label := ""


static func find(main: Node) -> StormWatch:
	return main.get_node_or_null(NODE_NAME) as StormWatch if main != null else null


## Starts watching `ev` from `site`. "" on success, else the reason in words.
static func start(main: Node, ev: Dictionary, site: Vector2) -> String:
	var plan := StormPlan.watch(ev, site)
	if plan.is_empty():
		return "That storm never gets near enough to watch."
	return start_plan(main, plan, str(ev.get("label", "")))


## Watches a ready-made plan {start_h, end_h, time_scale} (a wildfire's too). "" or the reason.
static func start_plan(main: Node, plan: Dictionary, label: String) -> String:
	if main == null or not main.has_method("push_clock_claim"):
		return "No world is running."
	if plan.is_empty():
		return "There is nothing to watch yet."
	var w := find(main)
	if w == null:
		w = StormWatch.new()
		w.name = NODE_NAME
		main.add_child(w)
	return w._begin(main, plan, label)


func is_running() -> bool:
	return _running


func state() -> Dictionary:
	return {"running": _running, "plan": _plan.duplicate(), "label": _label}


func _begin(main: Node, plan: Dictionary, label: String) -> String:
	if _running:
		stop("restarted")
	_main = main
	if not bool(main.call("push_clock_claim", OWNER, {"time_scale": float(plan["time_scale"])}, false)):
		var who := ""
		if main.has_method("clock_hold_owner"):
			who = str(main.call("clock_hold_owner"))
		return I18n.f("Another part of the game has the clock{who}.",
			{"who": "" if who.is_empty() else " (%s)" % who})
	_plan = plan
	_label = label
	_base_scale = float(main.get("clock").get("base_time_scale"))
	main.call("set_absolute_hours", float(plan["start_h"]))
	_last_h = float(main.call("get_absolute_hours"))
	_running = true
	set_process(true)
	return ""


func _ready() -> void:
	set_process(false)


func _process(delta: float) -> void:
	if not _running:
		return
	if _main == null or not is_instance_valid(_main):
		_running = false
		set_process(false)
		return
	var h := float(_main.call("get_absolute_hours"))
	var step := h - _last_h
	# Further than the claimed speed can carry it in this frame (with room for a
	# hitch), or backwards: the player moved the clock.
	if step < -1e-6 or step > delta * float(_plan["time_scale"]) * 4.0 + 0.02:
		stop("scrubbed")
		return
	if float(_main.get("clock").get("base_time_scale")) != _base_scale:
		stop("speed changed")
		return
	_last_h = h
	if h >= float(_plan["end_h"]):
		stop("done")


## Hands the clock back. Safe to call at any time, any number of times.
func stop(reason: String = "stopped") -> void:
	if _main != null and is_instance_valid(_main) and _main.has_method("pop_clock_claim"):
		_main.call("pop_clock_claim", OWNER)
	var was := _running
	_running = false
	set_process(false)
	if was:
		finished.emit(reason)


func _exit_tree() -> void:
	stop("closed")
