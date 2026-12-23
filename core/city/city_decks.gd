class_name CityDecks
extends Node

## The bridges' decks standing in the world (F-058 phase 5a), owned by CityRuntime.
## `ground_height_at` stays the ground; whoever wants to know what stands over it
## asks here (or TerrainLoader.surface_near). What a deck is built of comes ready made
## from the streets' worker (DeckBuilder, phase 5b); one is stood up a frame. The
## culverts of the whole town are one more mesh, stood up last. Everything wears ONE
## material (deck.gdshader, phase 5c); barriers are not drawn far off and cast no shadow.

const NODE_NAME := "CityDecks"
const ROOT_NAME := "CityDecks"
const COLOR := Color(0.52, 0.52, 0.5)
const RAIL_COLOR := Color(0.33, 0.35, 0.36)
const DARK_COLOR := Color(0.05, 0.05, 0.05)
const RAIL_FAR_M := 160.0
const SHADER_PATH := "res://core/city/deck.gdshader"

signal changed
## Every deck of the set stands and is solid.
signal built

var deck_set := DeckSet.new()
var rev := 0
var stats := {}

var _loader: Node = null
var _root: Node3D = null
var _next := 0
var _rest := Callable()    # what is left of the deck being built
var _sig := 0
var _culverts := {}
var _want := 0    # decks, and one more when there are culverts
static var _mats := {}
static var _deck_mat: ShaderMaterial = null
static var _look_sent: Array = []


func setup(_runtime: Node, loader: Node) -> void:
	_loader = loader


func _ready() -> void:
	set_process(false)


## The decks of the last streets solve; the same ones again change nothing.
func take(decks: Array, culverts: Dictionary = {}, sig: int = 0) -> void:
	var h := sig if sig != 0 else hash(decks)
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
	_rest = Callable()
	_culverts = culverts
	_want = decks.size() + (1 if not (culverts.get("faces", PackedVector3Array()) as PackedVector3Array).is_empty() else 0)
	set_process(_want > 0)
	if decks.is_empty() and not had:
		return
	rev += 1
	changed.emit()


func clear() -> void:
	_sig = 0
	take([])
	set_process(false)


func is_ready() -> bool:
	return _next >= _want


func _process(_dt: float) -> void:
	if _next >= _want:
		set_process(false)
		return
	var t0 := Time.get_ticks_usec()
	var part := "mesh"
	if _root == null or not is_instance_valid(_root):
		var terrain: Node = _loader.call("city_terrain_root") if _loader != null and _loader.has_method("city_terrain_root") else null
		if terrain == null:
			return
		_root = Node3D.new()
		_root.name = ROOT_NAME
		terrain.add_child(_root)
	if _rest.is_valid():    # the shadow box, the rails, the collider: each a frame after the last
		var step := _rest
		part = str(step.get_method())
		_rest = Callable()
		step.call()
	elif _next < deck_set.decks.size():
		_build(deck_set.decks[_next], _next)
	else:
		_stand("Culverts", _culverts["concrete"], "dark", _culverts["dark"], _culverts["faces"], [], 0.0)
	if not _rest.is_valid():
		_next += 1
		if _next == deck_set.decks.size():
			built.emit()
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	stats["worst_deck"] = maxf(float(stats.get("worst_deck", 0.0)), ms)
	if ms > float(stats.get("ms_" + part, [0.0])[0]):
		stats["ms_" + part] = [snappedf(ms, 0.01), _next]    # the longest of each step, and at which bridge


func _build(d: Dictionary, i: int) -> void:
	if not d.has("arrays"):    # a bare record (a check's): its plain slab
		var va := DeckSet.slab(d)
		_stand("Deck_%d" % i, [va[0], va[1], PackedVector2Array()], "", [], va[0], [], 0.0)
		return
	_stand("Deck_%d" % i, d["arrays"]["concrete"], "deck", d["arrays"]["metal"], d["faces"], d["arrays"].get("shadow", []),
		float(BarrierBuilder.FAR_M.get(str(d.get("rail", "")), RAIL_FAR_M)))


## One solid thing: what is seen of it, what casts its shadow, a second mesh that is not
## drawn past `far` m (barriers and joints, or a culvert's dark inside), and its collider.
func _stand(what: String, main: Array, kind: String, more: Array, faces: PackedVector3Array, shade: Array, far: float) -> void:
	var mi := _mesh(main, "deck")
	mi.name = what
	# Its top is the street's own surface, which casts no shadow, and its thin edges
	# shadowed themselves in steps: a plain box inside it casts the shadow instead.
	var boxed := not shade.is_empty() and not (shade[0] as PackedVector3Array).is_empty()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if boxed else GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
	_root.add_child(mi)
	_rest = _box.bind(mi, shade, kind, more, faces, far) if boxed else _dress.bind(mi, kind, more, faces, far)


func _box(mi: MeshInstance3D, shade: Array, kind: String, more: Array, faces: PackedVector3Array, far: float) -> void:
	if not is_instance_valid(mi):
		return
	var sm := _mesh(shade, "shade")
	sm.name = "Shade"
	sm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	mi.add_child(sm)
	_rest = _dress.bind(mi, kind, more, faces, far)


func _dress(mi: MeshInstance3D, kind: String, more: Array, faces: PackedVector3Array, far: float) -> void:
	if not is_instance_valid(mi):
		return
	if not more.is_empty() and not (more[0] as PackedVector3Array).is_empty():
		var m2 := _mesh(more, kind)
		m2.name = "More"
		m2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if far > 0.0:
			m2.visibility_range_end = far
		mi.add_child(m2)
	_rest = _solid.bind(mi, faces)


func _solid(mi: MeshInstance3D, faces: PackedVector3Array) -> void:
	if not is_instance_valid(mi):
		return
	var body := StaticBody3D.new()
	body.name = "Body"
	var cs := CollisionShape3D.new()
	var sh := ConcavePolygonShape3D.new()
	sh.backface_collision = true
	sh.set_faces(faces)
	cs.shape = sh
	body.add_child(cs)
	mi.add_child(body)


## `a` = [vertices, normals, uv, colours]; without colours (a culvert, a bare slab) it is
## all sheltered concrete.
static func _mesh(a: Array, kind: String) -> MeshInstance3D:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	var n := (a[0] as PackedVector3Array).size()
	arr[Mesh.ARRAY_VERTEX] = a[0]
	arr[Mesh.ARRAY_NORMAL] = a[1]
	if (a[2] as PackedVector2Array).size() == n:
		arr[Mesh.ARRAY_TEX_UV] = a[2]
	if kind == "deck":
		if a.size() > 3 and (a[3] as PackedColorArray).size() == n:
			arr[Mesh.ARRAY_COLOR] = a[3]
		else:
			var plain := PackedColorArray()
			plain.resize(n)
			plain.fill(DeckBuilder.tint(DeckBuilder.K_SHELTER, 0.3))
			arr[Mesh.ARRAY_COLOR] = plain
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = warm_material() if kind == "deck" else _material(kind)
	return mi


## The one material of every deck, pier and barrier (deck.gdshader). The streets warm it
## with their own behind the loading screen (CityStreets.warm_material) and hand it their
## noise texture.
static func warm_material(noise: Texture2D = null) -> ShaderMaterial:
	if _deck_mat == null:
		_deck_mat = ShaderMaterial.new()
		_deck_mat.shader = load(SHADER_PATH)
		# A plain material compiles too (28 ms), and only when somebody asks for its RID.
		for kind: String in ["shade", "dark"]:
			_material(kind).get_rid()
	if noise != null:
		_deck_mat.set_shader_parameter("deck_noise_tex", noise)
	elif _deck_mat.get_shader_parameter("deck_noise_tex") == null:
		_deck_mat.set_shader_parameter("deck_noise_tex", ImageTexture.create_from_image(StreetLook.noise_image()))
	return _deck_mat


## The weather on the bridges, from the streets' own look state ({wet, pool, snow, depth,
## plain}): written only when it changes.
static func set_look(st: Dictionary) -> void:
	if _deck_mat == null:
		return
	var look := [Vector2(float(st.get("wet", 0.0)), float(st.get("pool", 0.0))),
		Vector2(float(st.get("snow", 0.0)), float(st.get("depth", 0.0))), 1.0 if float(st.get("plain", 0.0)) > 0.5 else 0.0]
	if look == _look_sent:
		return
	_look_sent = look
	_deck_mat.set_shader_parameter("deck_wet", look[0])
	_deck_mat.set_shader_parameter("deck_white", look[1])
	_deck_mat.set_shader_parameter("deck_plain", look[2])


## What was last sent, for checks: [wet, white, plain].
static func look_sent() -> Array:
	return _look_sent


static func _material(kind: String) -> StandardMaterial3D:
	if not _mats.has(kind):
		var m := StandardMaterial3D.new()
		m.albedo_color = DARK_COLOR if kind == "dark" else COLOR
		m.roughness = 0.9
		if kind == "shade":
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mats[kind] = m
	return _mats[kind]
