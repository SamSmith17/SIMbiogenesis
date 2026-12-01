extends Button

## The optimizer's pill on the first-person HUD (top centre, HudLayout):
## "Optimizer · round 41 · best +6.2 % · 2 ideas waiting", or just
## "Optimizer" while idle. It is the way in (a click opens the dock), so it
## shows whenever the world has a power system, hidden only while the dock
## is open. (A button on the timeline's left cluster crashed the engine
## during load on 4.7.1, every time: see plans/perf_logs/optimizer_phase1.md.)

var _loop: Node = null
var _main: Node = null
var _acc := 0.0


func setup(loop: Node, main: Node) -> void:
	_loop = loop
	_main = main
	UITheme.style_button(self)
	add_theme_font_size_override("font_size", UITheme.FONT_SM)
	tooltip_text = "Open the optimizer"
	focus_mode = Control.FOCUS_NONE
	visible = false
	pressed.connect(func() -> void:
		if _main != null and _main.has_method("open_optimizer"):
			_main.call("open_optimizer"))
	HudLayout.register(self, "optimizer_pill", "top_center", {"order": 40, "priority": 2, "tuckable": true,
		"title": "Optimizer", "icon": "sparkles",
		"compact": func() -> String: return _short()})
	if _loop != null and _loop.has_signal("changed"):
		_loop.connect("changed", _update)


func _exit_tree() -> void:
	HudLayout.unregister("optimizer_pill")


func _process(delta: float) -> void:
	_acc += delta
	if _acc >= 0.5:
		_acc = 0.0
		_update()


func _short() -> String:
	if _loop == null:
		return "Optimizer"
	var w := (_loop.call("ideas_waiting") as Array).size()
	return "Optimizer · %d" % w if w > 0 else "Optimizer"


func _update() -> void:
	if _loop == null:
		return
	var dock: Variant = _main.get("_optimizer_dock") if _main != null else null
	var dock_open := dock != null and is_instance_valid(dock) and (dock as Control).visible
	var has_world := ServiceLocator.graph() != null and ServiceLocator.solar_ui() != null
	var want := has_world and not dock_open
	var t := str(_loop.call("compact_text"))
	if text != t:
		text = t
	if visible != want:
		visible = want
