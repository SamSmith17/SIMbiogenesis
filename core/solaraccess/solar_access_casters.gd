class_name SolarAccessCasters
extends RefCounted

## Which of the world's drawn things a sun and shade study sees, and the
## way back to how they were.
##
## The study's cameras draw two render layers of their own:
##   SURFACE  what can be lit: the ground and everything standing on it that
##            the player would call a surface (roofs, chimneys, decks, racks);
##   CASTER   what stops the light.
## A thing the player leaves out ("don't count trees") is simply never put on
## the CASTER layer. Trees are never a surface: light is measured on what is
## under them. Things put on a layer keep their own layers as well, so the
## game's picture does not change.
##
## Trees are drawn near the player as meshes and far away as flat pictures
## that turn to face the camera, which is no use from the sun. So each near
## mesh batch within reach of the area gets a stand-in here: the same
## MultiMesh and material, with no distance limit, on the CASTER layer only.

const SURFACE := 1 << 12
const CASTER := 1 << 13
const BITS := SURFACE | CASTER

const TERRAIN_NODES := ["Ground", "DetailGround", "HeightField", "Terraces", "FieldRows"]
const BUILDING_NODES := ["Buildings", "BuildingsCustom"]
const STRUCTURE_NODES := ["PlacedProps", "SolarArrays", "PaintedCamps", "PrintedObjects", "WaterCulvertMouths"]
const TREE_NODES := ["Vegetation", "AutoVegetation", "Deadwood"]
## Never a surface and never a shade: people, the sky's own effects, markers.
const SKIP_WORDS := ["player", "npc", "crowd", "ripple", "beacon", "soi", "pondlevel", "conduit", "uilayer",
	"vfx", "fog", "overlay", "highlight", "marker", "preview", "gizmo", "peak", "flood", "wildfire",
	"tornado", "storm", "sky", "drone", "light", "effect", "fx", "interest", "water", "sea", "glow"]

var counts := {"terrain": 0, "buildings": 0, "structures": 0, "trees": 0}

var _layers: Dictionary = {}     # instance id -> layers as found
var _ranges: Dictionary = {}     # instance id -> visibility_range_end as found
var _cams: Dictionary = {}       # camera id -> cull mask as found
var _proxy_root: Node3D
var _opts: Dictionary
var _box := Rect2()


## Puts the world on the study's layers. `area` = the square in world metres.
func tag(main: Node, opts: Dictionary, area: Rect2) -> void:
	_opts = opts
	_box = area.grow(float(opts["tree_reach_m"]))
	_proxy_root = Node3D.new()
	_proxy_root.name = "SolarAccessTrees"
	main.add_child(_proxy_root)
	var terrain := main.get_node_or_null("Terrain")
	if terrain != null and TerrainSurfaceQuery.find_terrain_loader(main) != null:
		for c in terrain.get_children():
			var nm := str(c.name)
			if nm in TERRAIN_NODES:
				_add_all(c, "terrain")
			elif nm in BUILDING_NODES:
				_add_all(c, "buildings")
			elif nm in TREE_NODES:
				_add_trees(c)
			elif nm == "PlacedProps":
				_add_props(main, c)
			elif nm in STRUCTURE_NODES or nm.begins_with("Camps"):
				_add_all(c, "structures")
	else:
		_add_scene(main)


## A map scene with no TerrainLoader: everything drawn but the obvious extras.
func _add_scene(root: Node) -> void:
	for c in root.get_children():
		var low := str(c.name).to_lower()
		var skip := false
		for w in SKIP_WORDS:
			if low.contains(w):
				skip = true
				break
		if skip or c is CanvasLayer or c is Viewport or c == _proxy_root:
			continue
		if low == "placedprops":
			_add_props(root, c)
		elif low.contains("vegetation") or low.contains("tree"):
			_add_trees(c)
		else:
			_add_all(c, "terrain" if low.contains("terrain") or low.contains("ground") else "structures")


func _add_props(main: Node, root: Node) -> void:
	var by_id := {}
	var layer := PlacedPropService._layer_for_main(main)
	if layer != null:
		for r in layer.props:
			by_id[str((r as Dictionary).get("id", ""))] = r
	for p in root.get_children():
		var rec: Dictionary = by_id.get(str(p.name).trim_prefix("PlacedProp_"), {})
		var model := str(rec.get("model_id", ""))
		if rec.has("building_spec") or model == "parametric_building":
			_add_all(p, "buildings")
		elif not model.is_empty() and _is_plant(main, model):
			_add_all(p, "trees")
		else:
			_add_all(p, "structures")


static func _is_plant(main: Node, model: String) -> bool:
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	return loader != null and bool(loader.call("prop_is_plant", model))


func _add_all(root: Node, kind: String) -> void:
	_one(root, kind)
	for v in root.find_children("*", "GeometryInstance3D", true, false):
		_one(v, kind)


func _one(node: Node, kind: String) -> void:
	if not (node is MeshInstance3D or node is MultiMeshInstance3D or node is CSGShape3D):
		return
	var g := node as GeometryInstance3D
	if not g.is_visible_in_tree():
		return
	if kind != "terrain":
		# What the game draws without a shadow is glass, glow cards, lamps'
		# beams and the like. (The ground is its own rule: its shadow is off on
		# big maps for speed only.)
		if g.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			return
		if g.visibility_range_begin > 0.0:
			return
	var bits := 0
	if kind != "trees":
		bits |= SURFACE
	if bool(_opts.get(kind, true)):
		bits |= CASTER
	if bits == 0:
		return
	counts[kind] += 1
	var id := g.get_instance_id()
	if not _layers.has(id):
		_layers[id] = g.layers
	g.layers |= bits
	if g.visibility_range_end > 0.0:
		_ranges[id] = g.visibility_range_end
		g.visibility_range_end = 0.0


func _add_trees(root: Node) -> void:
	if not bool(_opts.get("trees", true)):
		return
	for v in root.find_children("*", "GeometryInstance3D", true, false):
		var g := v as GeometryInstance3D
		if not g.is_visible_in_tree() or not _near_area(g):
			continue
		var mm := g as MultiMeshInstance3D
		if mm == null or not mm.is_in_group(VegetationShadowPolicy.GROUP):
			if g is MeshInstance3D or (mm != null and root.name == "Deadwood"):
				_one(g, "trees")
			continue
		if mm.visibility_range_begin > 0.0 or mm.multimesh == null:
			continue
		var p := MultiMeshInstance3D.new()
		p.multimesh = mm.multimesh
		p.material_override = mm.material_override
		p.custom_aabb = mm.custom_aabb
		p.extra_cull_margin = mm.extra_cull_margin
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.layers = CASTER
		_proxy_root.add_child(p)
		p.global_transform = mm.global_transform
		counts["trees"] += 1


func _near_area(g: GeometryInstance3D) -> bool:
	var b := g.global_transform * g.get_aabb()
	return Rect2(b.position.x, b.position.z, b.size.x, b.size.z).intersects(_box, true)


## The player's camera must not draw the stand-in trees. Call it every frame:
## the camera can change while a study runs.
func hide_from(cam: Camera3D) -> void:
	if cam == null or cam.cull_mask & BITS == 0:
		return
	var id := cam.get_instance_id()
	if not _cams.has(id):
		_cams[id] = cam.cull_mask
	cam.cull_mask &= ~BITS


func restore() -> void:
	for id in _layers:
		var g := instance_from_id(id) as GeometryInstance3D
		if is_instance_valid(g):
			g.layers = _layers[id]
	for id in _ranges:
		var g := instance_from_id(id) as GeometryInstance3D
		if is_instance_valid(g):
			g.visibility_range_end = _ranges[id]
	for id in _cams:
		var c := instance_from_id(id) as Camera3D
		if is_instance_valid(c):
			c.cull_mask = _cams[id]
	_layers.clear()
	_ranges.clear()
	_cams.clear()
	if is_instance_valid(_proxy_root):
		_proxy_root.queue_free()
	_proxy_root = null
