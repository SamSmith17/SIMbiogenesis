class_name PbrRuntime
extends Node

## A placed photobioreactor, phototron or culture pond (PbrBuilder) in step
## with its graph node, twice a second: the culture's colour follows how far
## the culture is grown (CultureSurface.density_of: a plant's established
## share, else its harvest rate), a phototron's LEDs are lit while its node
## runs (node_state "running"), and a raceway's paddlewheel turns on the
## water clock (stopped while the sim is paused). With no graph node the
## model shows a grown culture with its lamps on.
##
## Graph access is duck-typed through ServiceLocator (naming the view or
## engine classes here would break every --script compile that loads a
## placed prop).

const NODE_NAME := "PbrRuntime"
const POLL_S := 0.5
const PADDLE_RPM := 6.0   # raceway paddlewheels turn ~ 5-10 rpm (Borowitzka 1999)

var _prop: Node = null
var _model: Node3D = null
var _main: Node = null
var _mat: ShaderMaterial = null
var _led: StandardMaterial3D = null
var _lamp: OmniLight3D = null
var _paddle: Node3D = null
var _poll := POLL_S
var _density := 0.85
var _lit := true
var _running := true


static func attach(prop: Node, rec: Dictionary) -> void:
	if prop == null or prop.get_node_or_null(NODE_NAME) != null:
		return
	if not PbrBuilder.is_pbr(str(rec.get("model_id", ""))):
		return
	var r := PbrRuntime.new()
	r.name = NODE_NAME
	prop.add_child(r)


func _ready() -> void:
	_prop = get_parent()
	_main = get_tree().current_scene
	_model = _find_model(_prop)
	if _model != null:
		_mat = _model.get_meta("pbr_culture_mat", null) as ShaderMaterial
		_led = _model.get_meta("pbr_led_mat", null) as StandardMaterial3D
		_lamp = _model.get_node_or_null("GrowLight") as OmniLight3D
		_paddle = _model.get_node_or_null("Paddle") as Node3D


static func _find_model(n: Node) -> Node3D:
	if n == null:
		return null
	if n.has_meta("pbr_model"):
		return n as Node3D
	for c in n.get_children():
		var m := _find_model(c)
		if m != null:
			return m
	return null


func _process(delta: float) -> void:
	if _paddle != null and _running and not SimFxRate.is_paused(_main):
		var rate := SimFxRate.rate_for_cap(_main, 3.0)
		_paddle.rotate_z(-delta * rate * PADDLE_RPM / 60.0 * TAU)
	_poll += delta
	if _poll < POLL_S:
		return
	_poll = 0.0
	refresh()


func _specs() -> Dictionary:
	if _main == null or _prop == null:
		return {}
	var rec := PlacedPropService.get_prop_record(_main, str(_prop.get("prop_id")))
	var gid := str(rec.get("graph_item_id", ""))
	if gid.is_empty():
		return {}
	var view: Node = ServiceLocator.graph()
	var model = view.get("model") if view != null else null
	if model == null:
		return {}
	var it: Dictionary = model.get_item(gid)
	return it.get("specs", {}) if not it.is_empty() else {}


## Re-reads the node and applies it (also what checks call).
func refresh() -> void:
	var sp := _specs()
	if sp.is_empty():
		_density = 0.85
		_lit = true
		_running = true
	else:
		var d := CultureSurface.density_of(sp)
		var state := str(sp.get("node_state", ""))
		_running = state.is_empty() or state == GraphNodeState.RUNNING
		if not sp.has("established_pct") and not sp.has("biomass_kg_h"):
			d = 0.8 if _running else 0.6
		# A culture never looks like clear water once inoculated.
		_density = clampf(maxf(d, 0.3), 0.0, 1.0)
		_lit = _running
		var culture := str(sp.get("culture", ""))
		if not culture.is_empty() and _mat != null:
			_mat.set_shader_parameter("tint", PbrBuilder.culture_tint(culture))
			_mat.set_shader_parameter("mat_kind", PbrBuilder.mat_kind_of(culture))
	apply_look()


func apply_look() -> void:
	if _mat != null:
		_mat.set_shader_parameter("density", _density)
		_mat.set_shader_parameter("lamp", 1.0 if _lit and _lamp != null else 0.0)
	if _led != null:
		_led.emission_enabled = _lit
	if _lamp != null:
		_lamp.visible = _lit


## Checks.
func state() -> Dictionary:
	return {"density": _density, "lit": _lit, "running": _running,
		"has_paddle": _paddle != null, "has_lamp": _lamp != null}
