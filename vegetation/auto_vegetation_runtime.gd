class_name AutoVegetationRuntime
extends RefCounted

## Renders an AutoVegetationLayer under a dedicated "AutoVegetation" terrain child
## (manual vegetation owns "Vegetation"; the two never collide). One
## MultiMeshInstance3D per slot + individual hero scenes — the same draw strategy
## as VegetationRuntime, reusing VegetationCardFactory / HeroTreeCatalog /
## VegetationPaint. Distance LOD is visibility-range cull for now; the impostor
## middle tier is a later phase.

const ROOT_NAME := "AutoVegetation"
const VISIBILITY_BEGIN := 0.0
## Per-chunk draw distance (batches are spatially chunked ~256 m so AABB centers
## stay local — a single site-wide MultiMesh was culled while standing in edge trees).
const VISIBILITY_END := 1200.0

## Maps biome mesh slots to a card-factory species the factory understands.
## Slots with real SPECS entries (incl. Phase 5's palm/cactus families) pass
## through _resolve_species before this table is consulted.
const SLOT_ALIAS := {
	"conifer": "pine",
	"taiga": "pine",
	"broadleaf": "deciduous",
	"scrub": "shrub",
	# Named sub-species / crops keep their SPECS ids when present; biome aliases
	# above map to a base family. Extra aliases for common OSM labels. There is
	# deliberately NO "crop" / "farmland" alias (it used to give a wheat TREE):
	# farmland is its own polygon kind that scatters nothing (F-054 phase 6), and
	# a crop is a FieldCrop node, not a vegetation slot.
	"orchard_tree": "apple",
}

## v3 (Vegetation Overhaul v2): tree families are EXACT-size — the mesh is
## AABB-normalized to <fam>_height_m and species_bulk_scale returns 1.0 for
## trees, so auto records only carry `scale = osm_height / resolved_height`
## and there is nothing to neutralise for trees anymore. Shrub/grass_field
## keep their neutralisation: their generators bake the bulk multiplier into
## each record's scale, so the runtime multiplying it again squared the factor
## (grass_field ×1.5625). grass_lawn is exempt — _build_grass_bulk_batches
## never applies the runtime multiplier to lawn.
const NEUTRAL_BULK := {
	"shrub_bulk_scale": 1.0,
	"grass_field_bulk_scale": 1.0,
}


## Style dict with the per-species bulk multipliers forced neutral (see NEUTRAL_BULK).
static func neutralized_settings(settings: Dictionary) -> Dictionary:
	var s := settings.duplicate()
	s.merge(NEUTRAL_BULK, true)
	return s

static func ensure_root(terrain: Node3D) -> Node3D:
	var root := terrain.get_node_or_null(ROOT_NAME) as Node3D
	if root == null:
		root = Node3D.new()
		root.name = ROOT_NAME
		terrain.add_child(root)
	return root


static func clear(terrain: Node3D) -> void:
	if terrain == null:
		return
	var root := terrain.get_node_or_null(ROOT_NAME)
	if root != null:
		# Detached first: a dying root left in the tree would be the one the
		# next rebuild's get_node_or_null(ROOT_NAME) finds and builds into.
		terrain.remove_child(root)
		root.queue_free()


## Re-registers already-built auto-vegetation batches with
## VegetationEnvironmentSync + VegetationWindDriver, without rebuilding meshes.
##
## Needed because the manual-layer rebuild (VegetationRuntime.rebuild(), driven
## by terrain_loader's deferred _start_manual_veg_rebuild) unconditionally
## clears ALL shader registrations via _clear_shader_registrations() — and on a
## fresh site the manual layer is usually empty, so nothing re-registers after
## it clears. Since that manual rebuild is deliberately deferred until the load
## sequence fully completes (i.e. AFTER auto-vegetation scatter already
## registered its batches), auto-scattered trees/grass would otherwise silently
## stop receiving seasonal (autumn/winter/snow) and wind uniform updates for
## the rest of the session. Call this right after any manual-layer rebuild.
static func reregister_existing(terrain: Node3D) -> void:
	# NOTE: a FREED terrain can't be guarded here — passing it to this typed
	# Node3D parameter throws "previously freed" at the call boundary. Callers
	# that run after an await MUST is_instance_valid(terrain) before calling.
	if terrain == null:
		return
	var root := terrain.get_node_or_null(ROOT_NAME) as Node3D
	if root == null:
		return
	for child in root.get_children():
		if child is MultiMeshInstance3D:
			_register_multimesh(child as MultiMeshInstance3D, _species_for_node(child as MultiMeshInstance3D))


static func _species_for_node(mi: MultiMeshInstance3D) -> String:
	return VegetationRuntime.species_from_bulk_name(mi.name)


static func _clear_shader_registrations() -> void:
	var tree := Engine.get_main_loop()
	if tree == null or not (tree is SceneTree):
		return
	var root := (tree as SceneTree).root
	var env := root.get_node_or_null("VegetationEnvironmentSync")
	if env != null and env.has_method("clear_registered_materials"):
		env.clear_registered_materials()
	var wind := root.get_node_or_null("VegetationWindDriver")
	if wind != null and wind.has_method("clear_registered_materials"):
		wind.clear_registered_materials()


## Hero scenes are GLB instances (mesh + texture uploads); cap how many we spin up
## per frame in the async path so the load-completion build doesn't spike the GPU.
const HERO_CHUNK := 6


static func rebuild(terrain: Node3D, layer: AutoVegetationLayer,
		ground_y_at: Callable, settings: Dictionary = {},
		exclusions: Array = []) -> void:
	if terrain == null or layer == null:
		return
	_clear_shader_registrations()
	var s := neutralized_settings(settings)
	var root := ensure_root(terrain)
	_clear_children(root)
	for slot in layer.slots():
		_build_bulk_layer(root, str(slot), layer.bulk.get(slot, []), ground_y_at, s)
	_build_hero_layer(root, layer.hero, ground_y_at, s)
	# See VegetationRuntime.rebuild()'s matching comment: _clear_shader_registrations()
	# above wipes the manual layer's registrations too, which this rebuild doesn't touch.
	VegetationRuntime.reregister_existing(terrain)


## Rebuild ONLY the given 256 m chunks (veg overhaul deferral: incremental area
## fill). A fill touches a few chunks out of hundreds; rebuilding the whole
## layer for it re-uploaded every MultiMesh on the map.
##
## Differences from rebuild() that matter:
##  * shader registrations are NOT cleared — the surviving chunks keep theirs,
##    and each newly built batch registers itself. The env sync reaps the freed
##    materials on its own sweep.
##  * the growth map is NOT cleared. New slots attach to the SAME plant entries
##    (the Phase 9 dedupe keys on species + position), and slots pointing at the
##    freed MultiMeshes are dropped lazily on the next growth pass.
##  * heroes are untouched: they are not chunked and a fill never places one.
##
## Returns the number of chunk nodes rebuilt.
static func rebuild_chunks(terrain: Node3D, layer: AutoVegetationLayer,
		ground_y_at: Callable, settings: Dictionary, chunk_keys: Dictionary) -> int:
	if terrain == null or layer == null or chunk_keys.is_empty():
		return 0
	var root := ensure_root(terrain)
	var freed := 0
	for child in root.get_children():
		if not (child is MultiMeshInstance3D):
			continue
		var ck: Variant = VegetationRuntime.chunk_of_batch_node(child.name)
		if ck == null or not chunk_keys.has(ck):
			continue
		root.remove_child(child)
		child.queue_free()
		freed += 1
	var s := neutralized_settings(settings)
	for slot in layer.slots():
		var records: Variant = layer.bulk.get(slot, [])
		if not (records is Array):
			continue
		var subset: Array = []
		for item in records as Array:
			if not (item is Dictionary):
				continue
			var d: Dictionary = item
			if chunk_keys.has(VegetationRuntime.chunk_key_at(
					float(d.get("x", 0.0)), float(d.get("z", 0.0)))):
				subset.append(d)
		if subset.is_empty():
			continue
		# Filtering BEFORE partitioning is what makes this equivalent to a full
		# rebuild for these chunks: batches are grouped by per-record settings,
		# so the same records always land in the same batch either way.
		_build_bulk_layer(root, str(slot), subset, ground_y_at, s)
	return freed


## Same as rebuild() but spreads the multimesh builds and hero-scene instantiation
## across separate idle frames. Used during the initial load so
## the whole vegetation layer doesn't upload to the GPU on one frame (a spike that
## can exit the process with no error on a weaker GPU). Falls back to the
## synchronous path when no SceneTree is available (e.g. headless tools).
static func rebuild_async(terrain: Node3D, layer: AutoVegetationLayer,
		ground_y_at: Callable, settings: Dictionary = {},
		exclusions: Array = []) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		rebuild(terrain, layer, ground_y_at, settings, exclusions)
		return
	if terrain == null or layer == null:
		return
	_clear_shader_registrations()
	var s := neutralized_settings(settings)
	var root := ensure_root(terrain)
	_clear_children(root)
	for slot in layer.slots():
		if not is_instance_valid(root):
			return
		_build_bulk_layer(root, str(slot), layer.bulk.get(slot, []), ground_y_at, s)
		await tree.process_frame
	if not is_instance_valid(root):
		return
	await _build_hero_layer_async(root, layer.hero, ground_y_at, s, tree)
	# The hero build awaits across frames; the terrain may have been torn down
	# meanwhile (seasonal reground / rebuild during fast-forwarded plant growth).
	if not is_instance_valid(terrain) or not is_instance_valid(root):
		return
	VegetationRuntime.reregister_existing(terrain)


## Re-sample ground Y under each instance (called after a heightfield rebuild).
## Thread the live settings AND growth map — see VegetationRuntime.reground()'s
## comment for the bug a bare rebuild causes.
static func reground(terrain: Node3D, layer: AutoVegetationLayer,
		ground_y_at: Callable, settings: Dictionary = {}) -> void:
	rebuild(terrain, layer, ground_y_at, settings, [])


static func _resolve_species(slot: String) -> String:
	if VegetationCardFactory.SPECS.has(slot):
		return slot
	if slot in VegetationLayer.ALL_SPECIES:
		return slot
	return str(SLOT_ALIAS.get(slot, "deciduous"))


static func _clear_children(root: Node3D) -> void:
	for child in root.get_children():
		root.remove_child(child)   # see VegetationRuntime._clear_children
		child.queue_free()


static func _build_bulk_layer(root: Node3D, slot: String, records: Array,
		ground_y_at: Callable, settings: Dictionary) -> void:
	if records.is_empty():
		return
	var species := _resolve_species(slot)
	var batches := _partition_bulk_batches(records, settings)
	for batch in batches:
		var chunks := VegetationRuntime._partition_spatial_chunks(batch["records"] as Array)
		for chunk in chunks:
			_build_bulk_batch(root, slot, species, chunk["records"], ground_y_at,
				batch["settings"], int(chunk["cx"]), int(chunk["cz"]))


static func _partition_bulk_batches(records: Array, base_settings: Dictionary) -> Array:
	var groups: Dictionary = {}
	var look_n := 0
	for item in records:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var s := base_settings.duplicate()
		if d.has("vert_off"):
			s["vertical_offset_m"] = float(d["vert_off"])
		var card: Variant = d.get("card_settings", {})
		var has_card := card is Dictionary and not (card as Dictionary).is_empty()
		if has_card:
			s.merge(VegetationLayer.coerce_card_colors(card as Dictionary), true)
		var key := _batch_settings_key(s)
		if key not in groups:
			# A group with its own look (a brush snapshot, one tree tuned in
			# Tune look) is drawn by its own batches in the SAME chunk as its
			# species-mates: tag it, or the node names collide and Godot
			# renames one "@MultiMeshInstance3D@N" — which every by-name
			# lookup (chunk rebuilds, leaf fall) then silently misses.
			if has_card:
				look_n += 1
				s[VegetationRuntime.KEY_LOOK_TAG] = "l%d" % look_n
			groups[key] = {"settings": s, "records": []}
		(groups[key]["records"] as Array).append(d)
	var out: Array = []
	for key in groups:
		out.append(groups[key])
	return out


## Batch by the FULL settings content (matches VegetationRuntime._partition_bulk_batches).
## The old partial key hashed only tint/wind keys, so records carrying per-instance
## card_settings (shape, LOD, leaf density) were merged into a batch built from a
## DIFFERENT record's settings — some trees then rendered with the wrong mesh/LOD
## (e.g. billboards instead of leaf canopy) and ignored their own edits. Hashing the
## whole dict keeps identical settings in one batch while giving each distinct
## look its own correctly-built MultiMesh.
static func _batch_settings_key(settings: Dictionary) -> int:
	return hash(settings)


## Rebuild-time height truth for NOMINAL-table species (palm/cactus — their
## scatter still bakes scale = height_m / NOMINAL_CARD_H and their builders
## are not exact-size). Tree families return 1.0: v3 meshes are AABB-normalized
## to <fam>_height_m and the scatter bakes osm_height / resolved_height, so
## there is no drift left to correct. Shrub/scrub records never encoded a
## nominal (plain RNG scale); the manual painted layer never routes here.
static func height_norm_factor(species: String, settings: Dictionary) -> float:
	if species == "shrub" or species == "scrub":
		return 1.0
	var family := VegetationCardFactory.mesh_family(species)
	if family == "shrub" or family.begins_with("grass_") or family == "deciduous" or family == "pine":
		return 1.0
	var nominal := float(AutoVegetationGenerator.NOMINAL_CARD_H.get(species, 8.0))
	var mesh := VegetationCardFactory.mesh_for_species(species, settings)
	if mesh == null:
		return 1.0
	var actual := mesh.get_aabb().size.y
	if actual <= 0.05:
		return 1.0
	return nominal / actual


static func _build_bulk_batch(root: Node3D, slot: String, species: String, records: Array,
		ground_y_at: Callable, settings: Dictionary,
		chunk_x: int = 0, chunk_z: int = 0) -> void:
	if records.is_empty():
		return
	var family := VegetationCardFactory.mesh_family(species)
	var batch_settings := VegSpeciesCatalog.settings_with_variant(
		species, settings, VegetationCardFactory.SPECS)
	if family in VegetationLayer.GRASS_SPECIES or family.begins_with("grass_"):
		# Grass builder keys on family id (lawn/field); variant dims live in settings.
		VegetationRuntime._build_grass_bulk_batches(root, family, records, ground_y_at,
			batch_settings, chunk_x, chunk_z)
		return
	if family == "deciduous" or family == "pine":
		var tree_end := float(batch_settings.get("auto_visibility_end_m", VISIBILITY_END))
		# v3: meshes are exact-size; records carry osm_height/resolved_height.
		# LOD dispatch (NEAR mesh within the detail range, impostor beyond)
		# lives inside _build_canopy_lod_bulk_batches.
		VegetationRuntime._build_canopy_lod_bulk_batches(root, species, records, ground_y_at,
			false, batch_settings, tree_end, chunk_x, chunk_z)
		return
	if family == "shrub" and VegetationCardFactory.shrub_builder_on(batch_settings):
		VegetationRuntime.build_shrub_bands(root, species, records, ground_y_at, false,
			batch_settings, float(settings.get("auto_visibility_end_m", VISIBILITY_END)),
			chunk_x, chunk_z)
		return
	var mesh := VegetationCardFactory.mesh_for_species(species, batch_settings)
	var use_surface_mats := VegetationCardFactory.mesh_has_surface_materials(species)
	var mat: ShaderMaterial = null
	if not use_surface_mats:
		mat = VegetationCardFactory.material_for_species(species, batch_settings)
	# species_bulk_scale ignores palm/cactus families, so the height fix
	# multiplies the effective scale directly on this generic path.
	var species_scale := VegetationCardFactory.species_bulk_scale(species, batch_settings) \
		* height_norm_factor(species, batch_settings)
	var foot_y := VegetationCardFactory.foot_local_y(species, batch_settings)
	var vert_off := VegetationLayer.vertical_offset_for(family, batch_settings)
	VegetationRuntime.stamp_growth_pivot(mesh, mat, foot_y)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	# Growth rides the instance, not the transform: the shader scales each
	# plant from its birth year (veg_growth.gdshaderinc). Must be set while
	# instance_count is still 0.
	mm.use_custom_data = true
	var growth_bp := VegetationGrowth.batch_params(species, settings)
	mm.mesh = mesh
	mm.instance_count = records.size()
	var i := 0
	for item in records:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var x := float(d.get("x", 0.0))
		var z := float(d.get("z", 0.0))
		var yaw := float(d.get("yaw", 0.0))
		var scale := float(d.get("scale", 1.0)) * species_scale
		var record_vert := float(d.get("vert_off", vert_off))
		var gy: float = float(ground_y_at.call(x, z))
		mm.set_instance_transform(i, VegetationPaint.build_transform(
			x, gy, z, yaw, scale, false, Vector3.UP, record_vert, foot_y))
		mm.set_instance_custom_data(i, VegetationGrowth.custom_for(growth_bp, d))
		i += 1
	mm.instance_count = i
	if i == 0:
		return
	var mi := MultiMeshInstance3D.new()
	mi.name = "Bulk_%s_%d_%d" % [VegetationRuntime._batch_species_tag(slot, settings), chunk_x, chunk_z]
	mi.set_meta(&"veg_species", species)  # Select-tool species glow (TerrainLoader.set_veg_species_glow)
	mi.multimesh = mm
	# A regrown generation stands up to a metre off the original spot
	# (veg_growth.gdshaderinc), outside the AABB the transforms imply.
	mi.extra_cull_margin = 2.0 + VegWindLook.cull_margin_for(mm)
	if use_surface_mats:
		mi.material_override = null
	else:
		mi.material_override = mat
	# Shadow casting is gated globally (off by default — big GPU win in play,
	# toggled on for solar analysis). Grass never casts.
	VegetationShadowPolicy.apply(mi, species)
	var vis_end := float(settings.get("grass_visibility_end_m",
		VegetationRuntime.GRASS_VISIBILITY_END)) if species in VegetationLayer.GRASS_SPECIES \
		else float(settings.get("auto_visibility_end_m", VISIBILITY_END))
	VegetationRuntime.tag_vegetation(mi)
	VegetationRuntime.apply_visibility_range(mi, VISIBILITY_BEGIN, vis_end)
	root.add_child(mi)
	_register_multimesh(mi, species)


static func _register_multimesh(mi: MultiMeshInstance3D, species: String = "") -> void:
	var tree := Engine.get_main_loop()
	if tree == null or not (tree is SceneTree):
		return
	var env := (tree as SceneTree).root.get_node_or_null("VegetationEnvironmentSync")
	if env != null and env.has_method("register_multimesh_instance"):
		env.register_multimesh_instance(mi, species)


static func _build_hero_layer(root: Node3D, records: Array,
		ground_y_at: Callable, settings: Dictionary) -> void:
	if records.is_empty():
		return
	var heroes := Node3D.new()
	heroes.name = "HeroTrees"
	root.add_child(heroes)
	var vert_off := float(settings.get("vertical_offset_m", 0.0))
	var idx := 0
	for item in records:
		_build_hero_instance(heroes, item, ground_y_at, vert_off, idx)
		idx += 1


## Frame-budgeted hero instantiation: HERO_CHUNK GLB scenes per idle frame.
static func _build_hero_layer_async(root: Node3D, records: Array,
		ground_y_at: Callable, settings: Dictionary, tree: SceneTree) -> void:
	if records.is_empty():
		return
	var heroes := Node3D.new()
	heroes.name = "HeroTrees"
	root.add_child(heroes)
	var vert_off := float(settings.get("vertical_offset_m", 0.0))
	var idx := 0
	for item in records:
		if not is_instance_valid(heroes):
			return
		_build_hero_instance(heroes, item, ground_y_at, vert_off, idx)
		idx += 1
		if tree != null and idx % HERO_CHUNK == 0:
			await tree.process_frame


static func _build_hero_instance(heroes: Node3D, item: Variant,
		ground_y_at: Callable, vert_off: float, idx: int) -> void:
	if not (item is Dictionary):
		return
	var d: Dictionary = item
	var preset := str(d.get("preset", "pine_1"))
	var scene := HeroTreeCatalog.load_scene(preset)
	if scene == null:
		return
	var inst: Node3D = scene.instantiate() as Node3D
	if inst == null:
		return
	var x := float(d.get("x", 0.0))
	var z := float(d.get("z", 0.0))
	var yaw := float(d.get("yaw", 0.0))
	var user_scale := float(d.get("scale", 1.0))
	var gy: float = float(d.get("ground_y", ground_y_at.call(x, z)))
	var world_scale := HeroTreeCatalog.resolved_hero_scale(preset, user_scale)
	var foot_y := HeroTreeCatalog.foot_local_y(preset)
	var hero_vert := float(d.get("vert_off", vert_off))
	inst.name = "Hero_%d" % idx
	inst.set_meta("hero_gy", gy)   # CityPlants moves it when a street changes the ground
	heroes.add_child(inst)
	HeroTreeCatalog.strip_night_glow(inst)
	inst.scale = Vector3.ONE * world_scale
	inst.rotation = Vector3(0.0, yaw, 0.0)
	inst.position = Vector3(
		x,
		gy + hero_vert - foot_y * world_scale - VegetationPaint.GROUND_SINK_M,
		z)
