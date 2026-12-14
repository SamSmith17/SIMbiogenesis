extends Button

## The village's pill on the first-person HUD (top centre, HudLayout):
## "Radial Ten · day 41 · 1 goal behind". Shown only in a world with a
## charter; a click opens the charter window. (Not a timeline button: one
## more button in the timeline's left cluster crashed world loads, see the
## optimizer pill.)

var _rt: Node = null
var _main: Node = null
var _acc := 0.0


func setup(rt: Node, main: Node) -> void:
	_rt = rt
	_main = main
	UITheme.style_button(self)
	add_theme_font_size_override("font_size", UITheme.FONT_SM)
	tooltip_text = "Open the village's charter: goals, the agenda, money"
	focus_mode = Control.FOCUS_NONE
	visible = false
	pressed.connect(func() -> void:
		if _main != null and _main.has_method("open_village_charter"):
			_main.call("open_village_charter"))
	HudLayout.register(self, "village_pill", "top_center", {"order": 38, "priority": 2, "tuckable": true,
		"title": "Village", "icon": "sprout",
		"compact": func() -> String: return "Village"})
	if _rt != null and _rt.has_signal("changed"):
		_rt.connect("changed", _update)


func _exit_tree() -> void:
	HudLayout.unregister("village_pill")


func _process(delta: float) -> void:
	_acc += delta
	if _acc >= 1.0:
		_acc = 0.0
		_update()


func _update() -> void:
	if _rt == null:
		return
	var want := bool(_rt.call("active"))
	var t := str(_rt.call("pill_text")) if want else ""
	if text != t:
		text = t
	if visible != want:
		visible = want
