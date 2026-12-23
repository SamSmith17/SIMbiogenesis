class_name StreetLightRuntime
extends Node3D
## The street lights' real light (F-058 slice 4a), a CityPoles child: a few lamps
## round the camera (`CampLightPool`), lit after dark while the town has power. The
## far ones are glow points and pools of light on the road, drawn by their shaders.

const COLOR := Color(1.0, 0.80, 0.54)
const REACH_M := 150.0
const DARK_YEARS := 2.0
## A lamp on a path or a wall is a smaller light than one over a road: [share, reach m].
const SMALL := {"post": [0.3, 13.0], "head": [0.5, 16.0]}
## How dark (0..1) when they start to come on, and when they are all on: city_lamp() in
## city_power.gdshaderinc has the same numbers.
const ON_FROM := 0.10
const ON_FULL := 0.34

var _loader: Node = null
var _poles: Node = null
var _pool: CampLightPool = null
var _index: Array = []
var _points: Array = []
var _shown := -1
var _t := 0.0
var _quality := -1
var _grid: Node = null       # GridRuntime: which feeders are cut


func setup(poles: Node, loader: Node) -> void:
	_poles = poles
	_loader = loader


func _ready() -> void:
	_pool = CampLightPool.new()
	_pool.name = "Pool"
	_pool.max_lights = 0
	_pool.cull_radius_m = REACH_M
	_pool.full_energy = 18.0
	_pool.light_range_m = 24.0
	_pool.fade_start_frac = 0.55
	_pool.night_fn = level
	_pool.process_mode = Node.PROCESS_MODE_DISABLED
	add_child(_pool)
	set_process(false)


func _main() -> Node:
	return _loader.get("_main") as Node if _loader != null else null


## [{pos, color, feeder}]
func set_points(points: Array, index: Array = []) -> void:
	_points = points
	_index = index
	_fit()
	_pool.setup(points, null, _main(), [], index)
	_pool.process_mode = Node.PROCESS_MODE_INHERIT if not points.is_empty() and _pool.max_lights > 0 else Node.PROCESS_MODE_DISABLED
	set_process(not points.is_empty())
	_apply()


## Make the real lights ahead of the lamps they are for: a step of its own.
func warm() -> void:
	_fit()


## As many lights as the graphics setting allows; the discs start where they end.
func _fit() -> void:
	var main := _main()
	var q := int(main.get("graphics_quality")) if main != null and main.get("graphics_quality") != null else RenderProfile.QUALITY_HIGH
	if q == _quality:
		return
	_quality = q
	_pool.max_lights = int(RenderProfile.city_profile(q).get("lights", 0))
	_pool._ensure_lights()
	CityPoles.materials()["street_light_spill"].set_shader_parameter("fade_in_m",
		Vector2(55.0, 120.0) if _pool.max_lights > 0 else Vector2.ZERO)


## Whether a feeder has power, 0..1: the CPU's half of city_power.gdshaderinc.
func power(feeder: int) -> float:
	var xw := get_node_or_null("/root/ExtremeWeather") if is_inside_tree() else null
	var up := clampf(float(xw.call("grid_power_pushed")), 0.0, 1.0) if xw != null else 1.0
	return up * (float(_grid.call("feeder_power", feeder)) if _grid != null and is_instance_valid(_grid) else 1.0)


## A lamp on a feeder that is cut gives no light (the pool reads each point's share).
func apply_cuts(grid: Node) -> void:
	_grid = grid
	for p: Dictionary in _points:
		if not p.has("share"):
			p["share"] = p.get("energy", 1.0)
		p["energy"] = float(p["share"]) * float(grid.call("feeder_power", int(p["feeder"])))
	redraw_now()


## How lit the street lights are now, 0..1.
func level() -> float:
	var main := _main()
	if main == null:
		return 0.0
	var ruins: Object = _loader.call("ruins") if _loader.has_method("ruins") else null
	if ruins != null:
		var w: Vector4 = (ruins.get("_pushed") as Dictionary).get("ruin_world", Vector4.ZERO)
		if w.x > DARK_YEARS:
			return 0.0
	return smoothstep(ON_FROM, ON_FULL, float(main.get("_npc_night_pushed"))) * power(0)


func lights_in_use() -> int:
	var n := 0
	for l: OmniLight3D in _pool._lights:
		n += 1 if l.visible and l.light_energy > 0.05 else 0
	return n


func pool_size() -> int:
	return _pool.max_lights


## A video's camera (null hands the lights back to the player's).
func set_camera(cam: Camera3D) -> void:
	if _pool.camera == cam:
		return
	_pool.camera = cam
	redraw_now()


func redraw_now() -> void:
	if not _points.is_empty() and _pool.max_lights > 0:
		_pool.snap()
	_apply()


func _process(delta: float) -> void:
	_t += delta
	if _t < 0.2:
		return
	_t = 0.0
	if _loader != null and _main() != null and int(_main().get("graphics_quality")) != _quality:
		set_points(_points, _index)
	_apply()


## The glow points and discs are not drawn at all by day or with the power out.
func _apply() -> void:
	var on := 1 if level() > 0.01 else 0
	if on == _shown or not is_inside_tree():
		return
	_shown = on
	for n: Node in get_tree().get_nodes_in_group("city_light_glow"):
		(n as Node3D).visible = on == 1
