class_name StormSwathOverlay
extends MeshInstance3D
## The peak-wind map painted on the ground round the site (F-048 slice 6a): Main child
## "StormSwathOverlay", one at a time. Built on a worker task that is always waited on.

const HALF_M := 2000.0
const GRID := 128
const SHADER := preload("res://core/storms/storm_swath.gdshader")

var storm_id := ""
var _task := -1
var _result: Dictionary = {}
var _ev: Dictionary = {}


static func find(main: Node) -> StormSwathOverlay:
	return main.get_node_or_null("StormSwathOverlay") as StormSwathOverlay if main != null else null


## Puts the map of `ev` up (replacing another). Returns the overlay.
static func show_for(main: Node, ev: Dictionary, site: Vector2) -> StormSwathOverlay:
	var old := find(main)
	if old != null:
		old.discard()
	var o := StormSwathOverlay.new()
	main.add_child(o)
	o.name = "StormSwathOverlay"
	o.begin(ev, site)
	return o


static func hide_for(main: Node) -> void:
	var old := find(main)
	if old != null:
		old.discard()


func discard() -> void:
	_wait()
	get_parent().remove_child(self)
	queue_free()


func begin(ev: Dictionary, site: Vector2) -> void:
	storm_id = str(ev.get("id", ""))
	_ev = ev.duplicate(true)
	visible = false
	var q := QuadMesh.new()
	q.size = Vector2(2.0, 2.0)
	mesh = q
	custom_aabb = AABB(Vector3(-1e5, -1e5, -1e5), Vector3(2e5, 2e5, 2e5))
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.render_priority = 4
	m.set_shader_parameter("map_centre", site)
	m.set_shader_parameter("map_half_m", HALF_M)
	material_override = m
	_task = WorkerThreadPool.add_task(_work.bind(site))


func _work(site: Vector2) -> void:
	_result = StormSwath.build(_ev, site, HALF_M, GRID)


func _process(_d: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_wait()
		if not _result.is_empty():
			(material_override as ShaderMaterial).set_shader_parameter("map_tex",
				ImageTexture.create_from_image(StormSwath.image(_result)))
			visible = true


func ready_map() -> bool:
	return _task < 0 and not _result.is_empty()


func map() -> Dictionary:
	return _result


func _wait() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _exit_tree() -> void:
	_wait()
