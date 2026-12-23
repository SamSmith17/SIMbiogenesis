class_name CityDecks
extends Node

## The bridges' decks standing in the world (F-058 phase 5a), owned by CityRuntime.
## `ground_height_at` stays the ground; whoever wants to know what stands over it
## asks here (or TerrainLoader.surface_near). Plain grey slabs with a solid collider
## for now; the built look is phase 5b. A deck is made a frame, on the main thread.

const NODE_NAME := "CityDecks"
const ROOT_NAME := "CityDecks"
const COLOR := Color(0.52, 0.52, 0.5)

signal changed
## Every deck of the set stands and is solid.
signal built

var deck_set := DeckSet.new()
var rev := 0
var stats := {}

var _loader: Node = null
var _root: Node3D = null
var _next := 0
var _sig := 0
static var _mat: StandardMaterial3D = null


func setup(_runtime: Node, loader: Node) -> void:
	_loader = loader


func _ready() -> void:
	set_process(false)


## The decks of the last streets solve; the same ones again change nothing.
func take(decks: Array) -> void:
	var h := hash(decks)
	if h == _sig and _root != null and is_instance_valid(_root):
		return
	_sig = h
	var had := not deck_set.is_empty()
	if _root != null and is_instance_valid(_root):
		_root.queue_free()
	_root = null
	deck_set = DeckSet.make(decks)
	stats["decks"] = decks.size()
	_next = 0
	set_process(not decks.is_empty())
	if decks.is_empty() and not had:
		return
	rev += 1
	changed.emit()


func clear() -> void:
	_sig = 0
	take([])
	set_process(false)


func is_ready() -> bool:
	return _next >= deck_set.decks.size()


func _process(_dt: float) -> void:
	if _next >= deck_set.decks.size():
		set_process(false)
		return
	var t0 := Time.get_ticks_usec()
	if _root == null or not is_instance_valid(_root):
		var terrain: Node = _loader.call("city_terrain_root") if _loader != null and _loader.has_method("city_terrain_root") else null
		if terrain == null:
			return
		_root = Node3D.new()
		_root.name = ROOT_NAME
		terrain.add_child(_root)
	_build(deck_set.decks[_next], _next)
	_next += 1
	if _next >= deck_set.decks.size():
		built.emit()
	stats["worst_deck"] = maxf(float(stats.get("worst_deck", 0.0)), float(Time.get_ticks_usec() - t0) / 1000.0)


func _build(d: Dictionary, i: int) -> void:
	var va := DeckSet.slab(d)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = va[0]
	arr[Mesh.ARRAY_NORMAL] = va[1]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.name = "Deck_%d" % i
	mi.mesh = mesh
	mi.material_override = _material()
	var body := StaticBody3D.new()
	body.name = "Body"
	var cs := CollisionShape3D.new()
	var sh := ConcavePolygonShape3D.new()
	sh.backface_collision = true
	sh.set_faces(va[0])
	cs.shape = sh
	body.add_child(cs)
	mi.add_child(body)
	_root.add_child(mi)


static func _material() -> StandardMaterial3D:
	if _mat == null:
		_mat = StandardMaterial3D.new()
		_mat.albedo_color = COLOR
		_mat.roughness = 0.9
	return _mat
