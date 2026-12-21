class_name RuinRuntime
extends Node

## Ruins and reclamation in a running world (F-045): a child of TerrainLoader
## ("Ruins", TerrainLoader.ruins()). It holds the world's records (RuinLayer),
## gives the shaders the world's condition as three globals at the clock's date,
## lets the street's materials take the look only while something is ruined, and
## rebuilds only the blocks whose own records changed. While a sun and shade
## study measures the street nothing is missing from it (`ruin_look.w` 0).
##
## Look only: nothing in the simulation reads any of it. Houses the player placed
## are never touched.

const NODE_NAME := "Ruins"
const TICK_S := 0.25
const REBUILD_WAIT_S := 0.4
const SAVE_WAIT_S := 1.0
const GLOBALS := ["ruin_world", "ruin_damage", "ruin_look"]
## SolarAccessStudy joins STUDY_GROUP and calls `refresh` on GROUP when it starts and ends.
const GROUP := "ruin_runtimes"
const STUDY_GROUP := "solar_access_studies"

var layer := RuinLayer.new()

var _loader: Node
var _main: Node
var _acc := 0.0
var _active := false
var _pushed := {}
var _wet := 0.5
var _wet_rev := -1
var _tags := {}
var _everywhere := false
var _rebuild_in := -1.0
var _save_in := -1.0
var _marks_key := ""
var _ground: RuinGroundRuntime
var _succession: RuinSuccessionRuntime
var _heroes: RuinHeroRuntime


## `load_file` false = a fresh start: nothing is read, edits are still kept.
func setup(loader: Node, main: Node, path: String, load_file: bool) -> void:
	_loader = loader
	_main = main
	layer.load_from(path if load_file else "")
	layer.path = path
	layer.world_changed.connect(_on_world_changed)
	layer.baked_changed.connect(_on_baked_changed)
	add_to_group(GROUP)
	_ground = RuinGroundRuntime.new()
	_ground.name = "Ground"
	_ground.setup(self, loader)
	add_child(_ground)
	_succession = RuinSuccessionRuntime.new()
	_succession.name = "Succession"
	_succession.setup(self, loader)
	add_child(_succession)
	_heroes = RuinHeroRuntime.new()
	_heroes.name = "Heroes"
	_heroes.setup(self, loader)
	add_child(_heroes)


func _process(delta: float) -> void:
	if _rebuild_in >= 0.0:
		_rebuild_in -= delta
		if _rebuild_in < 0.0:
			_rebuild()
	if _save_in >= 0.0:
		_save_in -= delta
		if _save_in < 0.0:
			flush()
	_acc += delta
	if _acc >= TICK_S:
		_acc = 0.0
		refresh()


func _exit_tree() -> void:
	flush()
	# Globals outlive the scene.
	for g: String in GLOBALS:
		if _pushed.get(g, Vector4.ZERO) != Vector4.ZERO:
			RenderingServer.global_shader_parameter_set(g, Vector4.ZERO)
	_pushed.clear()


func flush() -> void:
	_save_in = -1.0
	if layer.dirty:
		layer.save()


## The calendar as one number, from the world's own clock.
func now_y() -> float:
	if _main == null or not is_instance_valid(_main) or _main.get("year") == null:
		return 2026.0
	return RuinModel.cal_year(int(_main.get("year")), float(_main.get("day_of_year")), float(_main.get("day_time")))


## Brings the shaders up to the clock and the records. Cheap when nothing moved.
func refresh() -> void:
	var y := now_y()
	var on := layer.needs_look(y)
	if on != _active:
		_active = on
		apply_to_street()
	var tier := 2
	if _main != null and is_instance_valid(_main) and _main.get("graphics_quality") != null:
		tier = int(_main.get("graphics_quality"))
	if on:
		_read_wetness()
	var vecs := RuinModel.world_vecs(layer.world, y, _wet, tier, not study_running(), on)
	for g: String in GLOBALS:
		var v: Vector4 = vecs[g]
		if not v.is_equal_approx(_pushed.get(g, Vector4.ZERO)):
			_pushed[g] = v
			RenderingServer.global_shader_parameter_set(g, v)
	_refresh_lights(y)


## Is the ruined look being drawn?
func is_active() -> bool:
	return _active


## A sun and shade study draws the street from the sun's place and compares
## depths: holes in walls and roofs would change what it measures.
func study_running() -> bool:
	if not is_inside_tree():
		return false
	for n in get_tree().get_nodes_in_group(STUDY_GROUP):
		if n.has_method("is_running") and n.call("is_running"):
			return true
	return false


## What was last given to the shaders (a global cannot be read back).
func pushed() -> Dictionary:
	return _pushed.duplicate()


## What one mapped house is, now (RuinModel.effective).
func condition_of(tag: String, centroid: Vector2) -> Dictionary:
	return RuinModel.effective(layer.world, layer.own_for(tag, centroid), now_y())


## What the street builder asks for each house: its own record, packed. An empty
## Callable while no house has one.
func own_callable() -> Callable:
	return own_color if layer.has_own() else Callable()


func own_color(tag: String, centroid: Vector2) -> Color:
	return RuinModel.pack(layer.own_for(tag, centroid))


## The loader calls this whenever it has made or re-dressed the street: new
## materials start plain (ruin_receive 0).
func apply_to_street() -> void:
	if _loader == null or not is_instance_valid(_loader):
		return
	var blocks := BuildingBuilder.block_meshes(_loader.get("_buildings_root"))
	var done := {}
	for mi in blocks:
		_dress(mi, done)
	for mi in _custom_houses():
		_dress(mi, done)
	_marks_key = ""


func _dress(mi: MeshInstance3D, done: Dictionary) -> void:
	for i in mini(mi.get_surface_override_material_count(), 2):
		var m := mi.get_surface_override_material(i)
		if m != null and not done.has(m):
			done[m] = true
			BuildingBuilder.set_ruin_look(m, _active)


func _custom_houses() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var root: Variant = _loader.get("_custom_buildings_root")
	if is_instance_valid(root) and root is Node:
		for c in (root as Node).get_children():
			if c is MeshInstance3D:
				out.append(c)
	return out


# ---------------------------------------------------------------- lights ----

## Nobody lives in a house left two years ago. The street's own points follow
## the world by themselves (building_glow.gdshader); houses with a record of
## their own are marked here, and styled houses are told to stay dark.
func _refresh_lights(y: float) -> void:
	var key := "%s|%d|%s" % [layer.bake_sig(), floori(y * 4.0), hash(layer.world)] if _active else "off"
	if key == _marks_key or _loader == null or not is_instance_valid(_loader):
		return
	var root: Variant = _loader.get("_buildings_root")
	if not is_instance_valid(root):
		return
	_marks_key = key
	var glow := (root as Node).get_node_or_null("BuildingGlow") as MultiMeshInstance3D
	BuildingBuilder.mark_glow(glow, _chip_rule)
	for mi in _custom_houses():
		var dark := false
		if _active:
			var tag := str(mi.name).trim_prefix("B_")
			dark = float(condition_of(tag, _centre_of_tag(tag))["years"]) >= RuinModel.DARK_YEARS
		mi.set_meta("ruin_dark", dark)


func _chip_rule(tag: String, centroid: Vector2) -> float:
	if not layer.has_own():
		return BuildingBuilder.CHIP_WORLD
	var own := layer.own_for(tag, centroid)
	if RuinModel.is_blank(own):
		return BuildingBuilder.CHIP_WORLD
	var dark := float(RuinModel.effective(layer.world, own, now_y())["years"]) >= RuinModel.DARK_YEARS
	return BuildingBuilder.CHIP_DARK if dark else BuildingBuilder.CHIP_LIT


## The rounded middle a tag carries ("bldg_<x>_<z>").
static func _centre_of_tag(tag: String) -> Vector2:
	var p := tag.split("_")
	return Vector2(float(p[1]), float(p[2])) if p.size() == 3 else Vector2.ZERO


# ---------------------------------------------------------------- changes ----

func _on_world_changed() -> void:
	_save_in = SAVE_WAIT_S
	refresh()


func _on_baked_changed(tags: PackedStringArray, everywhere: bool) -> void:
	_save_in = SAVE_WAIT_S
	for t in tags:
		_tags[t] = true
	_everywhere = _everywhere or everywhere
	_rebuild_in = REBUILD_WAIT_S


func _rebuild() -> void:
	_rebuild_in = -1.0
	if _loader == null or not is_instance_valid(_loader):
		return
	var tags := PackedStringArray(_tags.keys())
	var all := _everywhere
	_tags.clear()
	_everywhere = false
	_loader.call("rebuild_street_for_ruins", tags, all)
	refresh()


## The plants and rubble's keeper (checks read it).
## The hero ruins near the site centre (Phase 5).
func heroes() -> RuinHeroRuntime:
	return _heroes


func succession() -> RuinSuccessionRuntime:
	return _succession


## The ground mask's keeper (checks read it).
func ground() -> RuinGroundRuntime:
	return _ground


## Rebuild pending or not (checks wait on it).
func is_busy() -> bool:
	return _rebuild_in >= 0.0


## The street blocks a house can be in: its tag holds its middle to the metre.
static func blocks_of_tags(tags: PackedStringArray) -> Dictionary:
	var out := {}
	for t in tags:
		var c := _centre_of_tag(t)
		for dx: float in [-0.51, 0.51]:
			for dz: float in [-0.51, 0.51]:
				out[Vector2i(floori((c.x + dx) / BuildingBuilder.BLOCK_M), floori((c.y + dz) / BuildingBuilder.BLOCK_M))] = true
	return out


# ---------------------------------------------------------------- weather ----

func _read_wetness() -> void:
	var ws := get_node_or_null("/root/WeatherService")
	if ws == null or not ws.has_method("monthly_precip_mm"):
		return
	var rev := int(ws.get("data_rev")) if ws.get("data_rev") != null else 0
	if rev == _wet_rev:
		return
	_wet_rev = rev
	var months: Array = ws.call("monthly_precip_mm")
	var total := NAN if months.is_empty() else 0.0
	for mm: float in months:
		total += mm
	_wet = RuinModel.wetness(total)
