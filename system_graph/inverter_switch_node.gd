extends Node

## The site inverter as something an automation can switch (F-021 D4).
## A controller's WHEN / IF / THEN rules point their device_path here
## (InspectorPanel._sync_engine_from_specs), and SceneNodeAction calls
## turn_on / turn_off / toggle, which flip SolarUI's "Inverter on" switch —
## the same one Settings → Solar shows. The site has one inverter switch, so
## every AC controller's rules drive it.

const NODE_NAME := "InverterSwitch"


func _solar_ui() -> Node:
	if not is_inside_tree():
		return null
	var scene := get_tree().current_scene
	var su := scene.get_node_or_null("UILayer/SolarUI") if scene != null else null
	if su == null:
		su = get_tree().root.get_node_or_null("Main/UILayer/SolarUI")
	return su


func is_on() -> bool:
	var su := _solar_ui()
	return su == null or bool(su.get("inverter_switched_on"))


func turn_on() -> void:
	_switch(true)


func turn_off() -> void:
	_switch(false)


func toggle() -> void:
	_switch(not is_on())


func _switch(on: bool) -> void:
	var su := _solar_ui()
	if su != null and su.has_method("set_inverter_switched_on"):
		su.call("set_inverter_switched_on", on)
