class_name PlacedPropService
extends RefCounted

## Place imported / user GLB props on any map (TerrainLoader or baked terrain).

const BUNDLE_IMPORTER_SCRIPT := preload("res://core/linkagelab/bundle_importer.gd")
const PLACEMENT_RAY_LEN := 800.0

const GHOST_VALID_COLOR := Color(0.25, 1.0, 0.45, 0.45)
const GHOST_INVALID_COLOR := Color(1.0, 0.3, 0.2, 0.45)

static var _scene_layers: Dictionary = {}
static var _placement_active := false
static var _placement_prop_id := ""
static var _placement_main: Node = null
static var _placement_prep: Dictionary = {}

# Ghost preview state (transient, never persisted, never collides).
static var _ghost_node: Node3D = null
static var _ghost_model_id := ""
static var _ghost_valid := false
static var _ghost_ground_y := 0.0
static var _ghost_yaw_deg := 0.0
## The yaw a solar collector starts at (SolarAim: equator-facing racks,
## north–south tracker axes). A designed array on a pitched roof ignores it:
## there it faces down the slope and only R / Shift+R turn it.
static var _ghost_base_yaw_deg := 0.0
static var _ghost_aim: Dictionary = {}
## A designed solar array's aim (PvSurfaceAim: position, normal, host, the
## pose `xf`) and the mount its spec had when placement began (a pitched
## surface switches the ghost to a roof-flush mount, a level one back).
static var _pv_aim: Dictionary = {}
static var _pv_mount_base := ""
static var _ghost_guides: MeshInstance3D = null


static func is_placement_active() -> bool:
	# Self-heal stale cross-scene state. Placement lives in static vars that survive
	# change_scene_to_file, so importing a bundle and then loading a save / switching
	# maps without confirming would leave _placement_active = true pointing at a freed
	# scene. A freshly loaded Player must never inherit that phantom "placing" state —
	# it would otherwise suppress its normal physics grounding and drop it through the
	# world. If the owning scene is gone, the placement is not real: clear it.
	if _placement_active and not is_instance_valid(_placement_main):
		_clear_placement()
	return _placement_active


static func placement_prop_id() -> String:
	return _placement_prop_id


## Place near the player (or at an offset): the same record + post-placement
## hooks as place_model_at_xz — a bed, dome, firepit or rack placed this way
## is tagged / bound exactly as one placed through the ghost. (It used to
## skip every hook but the StarShade seed, so a harness-placed dome was no
## shelter and a harness-placed rack had no graph array.)
static func place_model(main: Node, model_id: String, near_player: bool = true,
		offset_xz: Vector2 = Vector2.ZERO) -> Dictionary:
	if main == null or model_id.is_empty():
		return {"ok": false, "error": "Missing main or model_id"}
	var xz := TerrainSurfaceQuery.placement_xz(main, near_player, offset_xz)
	return place_model_at_xz(main, model_id, xz.x, xz.y)


static func place_model_at_hit(main: Node, model_id: String, hit: Dictionary) -> Dictionary:
	if hit.is_empty():
		return {"ok": false, "error": "No terrain hit"}
	var pos: Vector3 = hit["position"] as Vector3
	return place_model(main, model_id, false, Vector2(pos.x, pos.z))


## Place a model at an absolute world XZ (grounds Y via TerrainSurfaceQuery).
## Optionally stamps graph_item_id / bound link extras onto the record.
static func place_model_at_xz(main: Node, model_id: String, x: float, z: float,
		extra: Dictionary = {}) -> Dictionary:
	if main == null or model_id.is_empty():
		return {"ok": false, "error": "Missing main or model_id"}
	var gy := TerrainSurfaceQuery.ground_height_at(main, x, z)
	var layer := _layer_for_main(main)
	if layer == null:
		return {"ok": false, "error": "Could not resolve placed-prop layer"}
	var prop_id := layer.add_free_prop(model_id, x, NAN, z, 0.0, 0.0, 0.0, 1.0, gy)
	if prop_id.is_empty():
		return {"ok": false, "error": "Failed to add prop record"}
	if not extra.is_empty():
		layer.update_prop(prop_id, extra.duplicate(true))
		if extra.has(PlacedPropHosts.KEY):
			PlacedPropHosts.invalidate()
	_save_layer(main, layer)
	# Spawn just this prop (the ghost commit's way): a full rebuild freed and
	# rebuilt every placed prop on the map for each one placed (seconds a
	# placement on a busy site, F-041 P15).
	var parent := _props_parent(main)
	if parent != null:
		PlacedPropRuntime.add_one(parent, layer.find_by_id(prop_id), TerrainSurfaceQuery.ground_y_callable(main))
	else:
		_rebuild_scene_props(main, layer)
	_after_place(main, model_id, prop_id, {})
	Callable(PlacedPropService, "apply_catalog_earthworks").call_deferred(main, prop_id)
	PropModelLights.sync_prop(main, prop_id)
	_notify_mp_props_edited()
	SpaceHosts.mount_on_prop(main, prop_id)
	if model_id == SpaceRoomBuilder.MODEL_ID:
		SpaceHosts.mount_missing(main, prop_id)
	return {"ok": true, "prop_id": prop_id, "x": x, "z": z, "ground_y": gy}


## What happens once a prop stands, the same from every way of placing one
## (the ghost's commit, an exact placement, a library row, a designer's own
## Place button): its spaces are tagged and its graph node bound or made.
## A seeder binds the record's `graph_item_id` when it has one and never
## makes a second node. A designed structure with no node of its own gets a
## structure node (plan "One library").
static func _after_place(main: Node, model_id: String, prop_id: String, seed_prep: Dictionary) -> void:
	if ModelCatalog.is_starshade_model(model_id):
		_trigger_starshade_graph_seed(main, seed_prep, prop_id)
	elif model_id == LinkageStructureBuilder.MODEL_ID:
		# Deferred so the prop's global_transform has propagated (azimuth is
		# derived from the world-space panel normal).
		Callable(PlacedPropService, "seed_linkage_graph").call_deferred(main, prop_id)
	elif model_id == PalletRackBuilder.MODEL_ID:
		# A rack with a sloped solar array owns a graph array, like a linkage.
		Callable(PlacedPropService, "seed_pallet_rack_graph").call_deferred(main, prop_id)
	elif model_id == ToroidLabBuilder.MODEL_ID:
		# A toroid's panel ring is a graph array, like a linkage structure's.
		Callable(PlacedPropService, "seed_toroid_graph").call_deferred(main, prop_id)
	elif model_id == PvLabBuilder.MODEL_ID:
		# A designed array is one graph array per MPPT input, its strings inside.
		Callable(PlacedPropService, "seed_pvlab_graph").call_deferred(main, prop_id)
	elif model_id == GantryLabBuilder.MODEL_ID:
		# A designed gantry is a cartesian_machine processor on the graph.
		Callable(PlacedPropService, "seed_gantry_graph").call_deferred(main, prop_id)
	elif model_id == BedBuilder.MODEL_ID:
		_auto_tag_bed_space(main, prop_id)
	elif model_id == FlatpackBuilder.MODEL_ID:
		tag_flatpack_space(main, prop_id)
	elif model_id == HomeFurniture.MODEL_ID:
		tag_home_furniture_space(main, prop_id)
	elif model_id == FirepitBuilder.MODEL_ID:
		_auto_tag_space(main, prop_id, "fire_circle", SpaceRegistry.CAPACITY_AUTO, "Firepit")
	elif model_id == GiftStationBuilder.MODEL_ID:
		# A street gift station: one graph node billing the gifts, one `gift` space.
		Callable(PlacedPropService, "seed_gift_station").call_deferred(main, prop_id)
	elif model_id == ToiletBankBuilder.MODEL_ID:
		_auto_tag_toilet_bank(main, prop_id)
	elif model_id == ShowerHouseBuilder.MODEL_ID:
		_auto_tag_shower_house(main, prop_id)
	elif model_id == CampKitchenBuilder.MODEL_ID:
		if str(get_prop_record(main, prop_id).get("area_for", "")).is_empty():
			_tag_camp_kitchen(main, prop_id)
	elif model_id == SpaceRoomBuilder.MODEL_ID:
		_tag_space_room(main, prop_id)
	elif model_id == WasteBinBuilder.MODEL_ID:
		Callable(PlacedPropService, "seed_waste_bin").call_deferred(main, prop_id)
	elif model_id == DomeLabBuilder.MODEL_ID:
		_auto_tag_dome_space(main, prop_id)
	elif TcBuilder.handles(model_id):
		Callable(PlacedPropService, "seed_tclab").call_deferred(main, prop_id)
	elif EspBuilder.handles(model_id):
		Callable(PlacedPropService, "seed_esplab").call_deferred(main, prop_id)
	elif model_id == DisplayBuilder.MODEL_ID:
		# A screen or projector is one appliance billing its sheet watts x brightness.
		Callable(PlacedPropService, "seed_display").call_deferred(main, prop_id)
	elif model_id == BankBuilder.MODEL_ID:
		Callable(PlacedPropService, "seed_battery_bank").call_deferred(main, prop_id)
	elif model_id == CtrlBuilder.MODEL_ID:
		Callable(PlacedPropService, "seed_controller").call_deferred(main, prop_id)
	elif model_id == NetPlace.DEVICE_MODEL_ID or model_id == NetPlace.CABINET_MODEL_ID:
		Callable(PlacedPropService, "seed_netgear").call_deferred(main, prop_id)
	elif VehicleBuilder.handles(model_id):
		tag_vehicle_spaces(main, prop_id)
	elif model_id == PvArrayBuilder.MODEL_ID:
		# Bind (or create) its graph array — deferred so the record is settled.
		var sgv_pv := _system_graph_view(main)
		if sgv_pv != null and sgv_pv.has_method("bind_pv_array_prop"):
			Callable(sgv_pv, "bind_pv_array_prop").call_deferred(prop_id)
	if not str(DesignerRegistry.for_model(model_id)).is_empty():
		Callable(PlacedPropService, "ensure_structure_node").call_deferred(main, prop_id)


## A placed design whose designer makes a STRUCTURE (dome, toroid, rack,
## flat-pack, building, room, intermodal unit, Linkage frame) and that has no
## graph node yet gets one, bound to the prop. Other kinds make their own.
static func ensure_structure_node(main: Node, prop_id: String) -> void:
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return
	# A room or a piece of equipment that is part of a house is not a structure
	# of its own (HouseSpaces): the house has the node.
	if not str(rec.get("house_room", "")).is_empty() or not str(rec.get("house_module", "")).is_empty():
		return
	var did := DesignerRegistry.for_record(rec)
	if did.is_empty() or DesignerRegistry.kind_of(did) != "structure":
		return
	# Only a design placed as one: a toilet bank a restroom area set down
	# (its spec is the stalls, not a room design) is not a structure node.
	if not (rec.get(str(DesignerRegistry.info(did).get("key", ""))) is Dictionary):
		return
	var sgv := _system_graph_view(main)
	if sgv == null or not sgv.has_method("add_structure_node_for_prop"):
		return
	var gid := str(rec.get("graph_item_id", ""))
	var model = sgv.get("model")
	if not gid.is_empty() and model != null and not (model.call("get_item", gid) as Dictionary).is_empty():
		return
	sgv.call("add_structure_node_for_prop", prop_id, rec, did)


## A catalog model that comes with earthworks (key `earthworks` on its entry:
## a simple form, `fit: true` = the footprint is the model's own outline, `roof_fit`
## = its roof is the model's top) gets them stamped on its record once placed.
## A record that already has its own earthworks keeps them.
static func apply_catalog_earthworks(main: Node, prop_id: String) -> void:
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return
	if str(rec.get("model_id", "")) == EarthshipBuilder.MODEL_ID:
		sync_earthship(main, prop_id)
		return
	if GreenhouseWorld.is_greenhouse(rec):
		GreenhouseWorld.sync(main, prop_id)
		return
	if rec.has(StructureEarthworks.KEY):
		return
	var cat: Variant = ModelCatalog.find(str(rec.get("model_id", ""))).get("earthworks", null)
	if not (cat is Dictionary):
		return
	var sm: Dictionary = (cat as Dictionary).duplicate(true)
	var node := PlacedPropRuntime.find_by_prop_id(main, prop_id)
	if node != null and (bool(sm.get("fit", false)) or bool(sm.get("roof_fit", false))):
		var bb := LightHosts.local_bounds(node)
		var ws := ModelCatalog.resolved_scale(str(rec.get("model_id", "")), float(rec.get("scale", 1.0)))
		if bb.size != Vector3.ZERO:
			if bool(sm.get("fit", false)):
				sm["rect"] = [bb.position.x * ws, bb.position.z * ws, bb.end.x * ws, bb.end.z * ws]
			if bool(sm.get("roof_fit", false)):
				sm["roof_y"] = bb.end.y * ws
	sm.erase("fit")
	sm.erase("roof_fit")
	var patch := {StructureEarthworks.KEY: StructureEarthworks.from_simple(sm)}
	if bool(ModelCatalog.find(str(rec.get("model_id", ""))).get("walk_in", false)):
		patch["walk_in"] = true
	update_prop_record(main, prop_id, patch, true)


## A designed Earthship's record follows its design: the earthworks (sunk,
## bermed, the opening over its rooms) and a sleep space for its beds. Run on
## placement and after the designer's Apply. Keeps a sink or offset the
## player set by hand in the prop editor? No: the design owns its earthworks
## (edit them in the designer).
static func sync_earthship(main: Node, prop_id: String) -> void:
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return
	var spec: Dictionary = rec.get(EarthshipSpec.KEY, {}) if rec.get(EarthshipSpec.KEY, null) is Dictionary else {}
	var d := EarthshipDesign.solve(spec)
	update_prop_record(main, prop_id, {StructureEarthworks.KEY: EarthshipDesign.earthworks(spec),
		"walk_in": true}, true)
	_auto_tag_space(main, prop_id, "sleep", int(d["stats"]["sleeps"]), str(d["spec"]["name"]))
	PropModelLights.sync_prop(main, prop_id)
	# The roof feeds the cisterns behind the berm (an Earthship's water).
	var st: Dictionary = d["stats"]
	_sync_roof_water(main, prop_id, str(d["spec"]["name"]), float(st["roof_m2"]), float(st["cistern_l"]))
	# The roof's solar panels as a graph array (idempotent per prop).
	seed_earthship_pv(main, prop_id)


static func earthship_pv_tag(prop_id: String) -> String:
	return "earthship_%s" % prop_id


## The Earthship's roof panels on the graph: one array tagged by the prop,
## facing the way the glazing faces at the panels' tilt. No panels (or
## packed) removes it.
static func seed_earthship_pv(main: Node, prop_id: String) -> bool:
	var sgv := _system_graph_view(main)
	if sgv == null:
		return false
	var tag := earthship_pv_tag(prop_id)
	var rec := get_prop_record(main, prop_id)
	var spec: Dictionary = rec.get(EarthshipSpec.KEY, {}) if rec.get(EarthshipSpec.KEY, null) is Dictionary else {}
	var d := EarthshipDesign.solve(spec)
	var count := int(d["stats"]["pv_panels"])
	if count <= 0 or bool(rec.get("packed", false)):
		if sgv.has_method("remove_imported_solar_array"):
			sgv.call("remove_imported_solar_array", tag)
		return false
	var tilt := deg_to_rad(float(d["spec"]["pv_tilt"]))
	var n_world := Vector3(0.0, cos(tilt), sin(tilt))
	var prop := _find_prop_node(main, prop_id)
	if prop is Node3D:
		n_world = (prop as Node3D).global_transform.basis * n_world
	var orient: Dictionary = LinkageStructureBuilder.orientation_from_normal(n_world)
	if sgv.has_method("add_imported_solar_panels"):
		sgv.call("add_imported_solar_panels", count, float(d["spec"]["pv_watts"]),
			I18n.f("{name} solar", {"name": str(d["spec"]["name"])}), tag, {"tilt_deg": float(orient.get("tilt_deg", 0.0)),
			"azimuth_deg": float(orient.get("azimuth_deg", 180.0)), "panel_w_m": EarthshipDesign.PV_W,
			"panel_h_m": EarthshipDesign.PV_L, "show_picker": false, "auto_wire": true})
	return true


static func remove_earthship_graph(main: Node, prop_id: String) -> void:
	var sgv := _system_graph_view(main) if main != null else null
	if sgv != null and sgv.has_method("remove_imported_solar_array"):
		sgv.call("remove_imported_solar_array", earthship_pv_tag(prop_id))


## Any structure with earthworks: its roof (the opening's footprint) as a rain
## catchment into a cistern on the graph. Returns false without a graph.
static func add_structure_roof_water(main: Node, prop_id: String, cistern_l: float = 5000.0) -> bool:
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return false
	if str(rec.get("model_id", "")) == EarthshipBuilder.MODEL_ID:
		sync_earthship(main, prop_id)
		return true
	var spec := StructureEarthworks.resolve(StructureEarthworks.spec_for_record(rec))
	var area := BuildingBuilder.footprint_area_m2(StructureEarthworks.local_footprint(spec))
	var name := str(ModelCatalog.find(str(rec.get("model_id", ""))).get("label", "Structure"))
	return _sync_roof_water(main, prop_id, name, area, cistern_l)


static func _sync_roof_water(main: Node, prop_id: String, label: String, roof_m2: float, cistern_l: float) -> bool:
	var rec := get_prop_record(main, prop_id)
	var sgv := ServiceLocator.graph()
	if sgv == null or not sgv.has_method("sync_structure_water") or rec.is_empty():
		return false
	sgv.call("sync_structure_water", prop_id, label, roof_m2, cistern_l,
		Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0))))
	return true


## Read one prop record (works on loader AND baked maps, unlike the
## TerrainLoader-only get_prop_record path).
static func get_prop_record(main: Node, prop_id: String) -> Dictionary:
	if main == null or prop_id.is_empty():
		return {}
	var layer := _layer_for_main(main)
	if layer == null:
		return {}
	return layer.find_by_id(prop_id)


## Patch one prop record and persist. rebuild_prop=true respawns just that
## prop node from the patched record (deep edits like a linkage_spec swap);
## false persists only (cheap state like a fold angle — the live node already
## shows it).
static func update_prop_record(main: Node, prop_id: String, patch: Dictionary,
		rebuild_prop: bool = false) -> bool:
	return _update_prop_record_depth(main, prop_id, patch, 0, rebuild_prop)


static func _update_prop_record_depth(main: Node, prop_id: String, patch: Dictionary, depth: int,
		rebuild_prop: bool = true, save: bool = true) -> bool:
	if main == null or prop_id.is_empty() or patch.is_empty():
		return false
	var layer := _layer_for_main(main)
	if layer == null:
		return false
	# J lights hanging on this prop move with it (LightHosts).
	var light_from: Dictionary = {}
	if LightHosts.patch_moves(patch):
		light_from = layer.find_by_id(prop_id).duplicate(true)
	if not layer.update_prop(prop_id, patch.duplicate(true)):
		return false
	if patch.has(PlacedPropHosts.KEY):
		PlacedPropHosts.invalidate()
	elif depth == 0 and PlacedPropHosts.patch_moves(patch):
		PlacedPropHosts.relink(main, prop_id)
	if not light_from.is_empty():
		PlacedLightService.follow_prop(main, prop_id, light_from, layer.find_by_id(prop_id))
	if rebuild_prop:
		var parent := _props_parent(main)
		var root := parent.get_node_or_null("PlacedProps") if parent != null else null
		if root != null:
			for child in root.get_children():
				if child is PlacedProp and str((child as PlacedProp).prop_id) == prop_id:
					child.free()
					break
		var gy_fn := TerrainSurfaceQuery.ground_y_callable(main)
		PlacedPropRuntime.add_one(parent, layer.find_by_id(prop_id), gy_fn)
	# A gizmo move / turn (or an array respec) must reach the bound graph node:
	# site position, elevation, and a solar array's plane of array.
	for k in ["x", "z", "yaw", "y_offset", "pv_array_spec"]:
		if patch.has(k):
			_notify_graph_prop_moved(main, prop_id)
			break
	# What stands on this prop moves with it; a designed array's plane of
	# array (the graph's tilt / azimuth) follows its own pose.
	for k2 in ["x", "z", "yaw", "pitch", "roll", "y_offset", "scale"]:
		if patch.has(k2):
			# A direct call respawns the children's nodes; a nested one (a
			# child following its host) does what its caller asked.
			PlacedPropHosts.follow(main, prop_id, depth,
				PlacedPropHosts.NODES_REBUILD if (rebuild_prop or depth == 0) else PlacedPropHosts.NODES_NONE)
			if str(layer.find_by_id(prop_id).get("model_id", "")) == PvLabBuilder.MODEL_ID:
				Callable(PlacedPropService, "seed_pvlab_graph").call_deferred(main, prop_id)
			_reseat_cargo(main, layer, prop_id)
			break
	# A drive scheduled or forgotten on a record: the sleeping drive runtimes
	# read their records again.
	if (patch.has("arrival") or patch.has("departure") or patch.has("hitched_to")) and main.is_inside_tree():
		main.get_tree().call_group(VehicleDriveRuntime.GROUP, "wake")
	# One save for the record and everything that moved with it (its cargo,
	# its hosted children — they are written with save=false).
	if save:
		_save_layer(main, layer)
		_notify_mp_props_edited()
	return true


## A cargo host (container, living vehicle) moved or turned by hand: the
## crates stowed in it follow (VehicleCargo's one stowed-crate rule).
static func _reseat_cargo(main: Node, layer: PlacedPropLayer, host_id: String) -> void:
	var hrec := layer.find_by_id(host_id)
	if not VehicleCargo.is_host(hrec):
		return
	var cp := VehicleCargo.reseat_patches(layer.props, hrec)
	if cp.is_empty():
		return
	for cid in cp:
		layer.update_prop(str(cid), cp[cid])
		_reposition_scene_prop(main, layer, str(cid))


## Move an existing prop to a new world XZ and reground.
static func move_prop_xz(main: Node, prop_id: String, x: float, z: float) -> bool:
	return move_prop_at(main, prop_id, x, z, NAN)


## Move prop to world XZ; when `ground_y` is finite, pin that footing (Elevation
## CT drag) instead of resampling terrain under the new XZ. A finite
## `y_offset` also rewrites the record's stack height — a crate hauled out of a
## container stack MUST be put back down on the ground, or it arrives floating
## at the height it rode at, which no XZ-based check would ever catch.
static func move_prop_at(main: Node, prop_id: String, x: float, z: float,
		ground_y: float = NAN, y_offset: float = NAN, glide_s: float = 0.0) -> bool:
	if main == null or prop_id.is_empty():
		return false
	var layer := _layer_for_main(main)
	if layer == null:
		return false
	# `glide_s` > 0: animate the NODE from where it visibly is to its new
	# home instead of teleporting (crew set-downs, brigade stage moves). The
	# RECORD moves instantly either way — the glide is presentation only, and
	# a mid-glide rebuild lands on the true position.
	var glide_from := Vector3.INF
	if glide_s > 0.0:
		var pre := PlacedPropRuntime.find_by_prop_id(main, prop_id)
		if pre != null and is_instance_valid(pre) and pre.is_inside_tree():
			glide_from = pre.global_position
	var gy := ground_y
	if is_nan(gy):
		gy = TerrainSurfaceQuery.ground_height_at(main, x, z)
	# Moving a crate is exactly what un-stows it, whoever moved it — a chore
	# effect or the player dragging it out. One unconditional key covers both.
	var patch := {"x": x, "z": z, "ground_y": gy, "stowed_in": null, "stow_local": null}
	if not is_nan(y_offset):
		patch["y_offset"] = y_offset
	var light_from := layer.find_by_id(prop_id).duplicate(true)
	if not layer.update_prop(prop_id, patch):
		return false
	PlacedLightService.follow_prop(main, prop_id, light_from, layer.find_by_id(prop_id))
	# What stands on it (beds in a greenhouse, an array on a roof) comes along.
	PlacedPropHosts.follow(main, prop_id)
	_save_layer(main, layer)
	_reposition_scene_prop(main, layer, prop_id)
	if glide_from != Vector3.INF:
		var node := PlacedPropRuntime.find_by_prop_id(main, prop_id)
		if node != null and is_instance_valid(node) and node.is_inside_tree():
			var target := node.global_position
			if glide_from.distance_to(target) > 0.05:
				node.global_position = glide_from
				var tw := node.create_tween()
				tw.tween_property(node, "global_position", target, glide_s) \
					.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_notify_graph_prop_moved(main, prop_id)
	_notify_mp_props_edited()
	return true


static func begin_bundle_placement(main: Node, prep: Dictionary,
		near_player: bool = true) -> Dictionary:
	if main == null or not bool(prep.get("ok", false)):
		return prep if prep.has("ok") else {"ok": false, "error": "Invalid prep"}
	var model_id := str(prep.get("model_id", ""))
	var r := begin_placement(main, model_id, prep)
	r["model_id"] = model_id
	r["ibc_attached"] = false
	return r


## Start an interactive ghost-preview placement. A translucent, NON-colliding,
## NON-persisted copy of the model follows the crosshair every frame; nothing is
## written to the layer and the player is never moved. confirm_placement() commits
## the real prop at the ghost's resting spot; cancel_placement() just discards it.
static func begin_placement(main: Node, model_id: String, prep: Dictionary = {}) -> Dictionary:
	if main == null or model_id.is_empty():
		return {"ok": false, "error": "Missing main or model_id"}
	# Tear down any prior placement (e.g. re-entering before confirming).
	_clear_placement()
	# Owning scene set BEFORE the active flag (see is_placement_active guard).
	_placement_main = main
	_placement_active = true
	_placement_prep = prep.duplicate(true)
	_placement_prop_id = ""
	_ghost_model_id = model_id
	_ghost_valid = false
	_seed_solar_aim(main, model_id)
	var ghost := _build_ghost(main, model_id)
	if ghost == null:
		_clear_placement()
		return {"ok": false, "error": "Could not build placement ghost"}
	_ghost_node = ghost
	# Seed the ghost at the current crosshair aim so it appears immediately.
	var cam := _player_camera(main)
	if cam != null:
		update_placement_aim(main, cam)
	var result := {
		"ok": true,
		"placed": true,
		"placement_active": true,
		"prop_id": "",
		"model_id": model_id,
	}
	_hand_to_placement_driver(main, result)
	return result


## The ghost only follows the crosshair and commits on a click while
## PlacedPropsUI is told a placement started (it runs the per-frame aim and the
## click-to-confirm). Callers used to do this hand-off themselves, and a designer
## that forgot it (the intermodal unit designer, the tri-clamp and ESP labs)
## left a green ghost frozen where it was first aimed, deaf to clicks. Doing it
## here covers every caller; the hand-off is idempotent, so callers that still
## notify themselves are harmless.
static func _hand_to_placement_driver(main: Node, result: Dictionary) -> void:
	if main == null:
		return
	var loader := main.get_node_or_null("TerrainLoader")
	if loader != null and loader.has_method("notify_external_placement_started"):
		loader.call("notify_external_placement_started", result)
		return
	var ppui := main.get_node_or_null("UILayer/PlacedPropsUI")
	if ppui != null and ppui.has_method("notify_bundle_imported"):
		ppui.call("notify_bundle_imported", result)


## Start the ghost at the collector's best orientation for this site
## (SolarAim). A yaw the caller put in the record extras (Graph → "Place array
## in 3D" faces the graph array's azimuth) is taken as the start instead and
## dropped from the extras, so turning the ghost with R is what gets placed.
## A designed array is re-stamped with this world's latitude (its row spacing
## and, with "Best tilt" on, its tilt follow it).
static func _seed_solar_aim(main: Node, model_id: String) -> void:
	var lat := site_latitude(main)
	var rx: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
	if model_id == PvLabBuilder.MODEL_ID and rx.get("pvlab_spec") is Dictionary and not is_nan(lat):
		var spec: Dictionary = rx["pvlab_spec"]
		if spec.get("array") is Dictionary:
			(spec["array"] as Dictionary)["site_lat"] = lat
	var spec_for: Dictionary = rx.get("pvlab_spec", {}) if rx.get("pvlab_spec") is Dictionary else {}
	_ghost_aim = SolarAim.for_model(model_id, spec_for, 45.0 if is_nan(lat) else lat)
	_ghost_base_yaw_deg = float(_ghost_aim["yaw_deg"])
	if rx.has("yaw"):
		_ghost_base_yaw_deg = float(rx["yaw"])
		rx.erase("yaw")
	# A rack turns in one number; a designed array keeps R's turn apart from
	# the base so a pitched roof can drop the base.
	_ghost_yaw_deg = _ghost_base_yaw_deg if model_id == PvArrayBuilder.MODEL_ID else 0.0


## The world's latitude (Main.latitude), NAN when there is no Main.
static func site_latitude(main: Node) -> float:
	if main != null and main.get("latitude") != null:
		return float(main.get("latitude"))
	return NAN


static func placement_is_valid() -> bool:
	return _placement_active and _ghost_valid


static func update_placement_aim(main: Node, camera: Camera3D) -> void:
	if not _placement_active or main == null or camera == null:
		return
	if not is_instance_valid(_ghost_node):
		return
	if _ghost_model_id == PvLabBuilder.MODEL_ID:
		_update_pvlab_aim(main, camera)
		return
	var hit := TerrainSurfaceQuery.raycast_ground_at_camera(main, camera)
	if hit.is_empty():
		# No terrain under the crosshair — hide the ghost as clear "can't place" feedback.
		_ghost_valid = false
		_ghost_node.visible = false
		return
	var pos: Vector3 = hit["position"] as Vector3
	# Solar racks snap into rows with the racks around them (PvGridSnap).
	if _ghost_model_id == PvArrayBuilder.MODEL_ID:
		var spec: Dictionary = (_placement_prep.get("record_extra", {}) as Dictionary).get("pv_array_spec", {})
		var res := pv_snap(main, spec, pos.x, pos.z, _ghost_yaw_deg, "", _placement_graph_key(main))
		if bool(res.get("snapped", false)):
			pos.x = float(res["x"])
			pos.z = float(res["z"])
			pos.y = TerrainSurfaceQuery.ground_height_at(main, pos.x, pos.z)
			_ghost_yaw_deg = float(res["yaw"])
		_ghost_node.rotation.y = deg_to_rad(_ghost_yaw_deg)
		_ghost_guides = draw_snap_guides(_ghost_guides, _ghost_node, main, res)
	# Single source of truth for footing (Phase 4): rest the ghost foot on the
	# ray-hit Y directly — no second ground_height_at query that could disagree.
	var foot_y := ModelCatalog.foot_local_y(_ghost_model_id)
	var ws := ModelCatalog.resolved_scale(_ghost_model_id, 1.0)
	_ghost_node.global_position = Vector3(pos.x, pos.y - foot_y * ws, pos.z)
	_ghost_ground_y = pos.y
	_ghost_valid = true
	_ghost_node.visible = true
	_set_ghost_tint(true)


## A designed solar array follows any surface: the ground, a placed prop's
## top, an OSM roof. On a pitched one it lies in the surface facing down the
## slope (the ghost is rebuilt as a roof-flush mount); R turns it.
static func _update_pvlab_aim(main: Node, camera: Camera3D) -> void:
	var aim := PvSurfaceAim.pick(main, camera)
	if not bool(aim.get("valid", false)):
		_ghost_valid = false
		_ghost_node.visible = false
		return
	var rx: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
	var spec: Dictionary = rx.get("pvlab_spec", {}) as Dictionary
	var arr: Dictionary = spec.get("array", {}) as Dictionary
	if _pv_mount_base.is_empty():
		_pv_mount_base = str(arr.get("mount", "ground"))
	var want := _pv_mount_base
	if bool(aim.get("pitched", false)) and not (_pv_mount_base in ["roof_flush", "none"]):
		want = "roof_flush"
	if str(arr.get("mount", "ground")) != want:
		arr["mount"] = want
		spec["array"] = arr
		rx["pvlab_spec"] = spec
		_placement_prep["record_extra"] = rx
		var g := _build_ghost(main, PvLabBuilder.MODEL_ID)
		if g != null:
			_ghost_node = g
	var yaw := _ghost_yaw_deg + (0.0 if bool(aim.get("pitched", false)) else _ghost_base_yaw_deg)
	var xf := PvSurfaceAim.mount_transform(aim, yaw)
	_ghost_node.global_transform = xf
	_pv_aim = aim.duplicate()
	_pv_aim["xf"] = xf
	_ghost_ground_y = xf.origin.y
	_ghost_valid = true
	_ghost_node.visible = true
	_set_ghost_tint(true)


## Turn the placement ghost (degrees). A designed solar array on a roof turns
## about the roof's normal.
static func rotate_placement(delta_deg: float) -> void:
	if not _placement_active:
		return
	_ghost_yaw_deg = fposmod(_ghost_yaw_deg + delta_deg, 360.0)
	if is_instance_valid(_placement_main):
		var cam := _player_camera(_placement_main)
		if cam != null:
			update_placement_aim(_placement_main, cam)


## What the crosshair prompt says while placing this model.
static func placement_hint() -> String:
	var aim_line := _solar_aim_line()
	if _ghost_model_id == PvLabBuilder.MODEL_ID:
		var host := str((_pv_aim.get("host", {}) as Dictionary).get("kind", ""))
		var on := str({"building": "on the roof", "prop": "on the structure", "terrain": "on the ground"}.get(host, ""))
		if bool(_pv_aim.get("pitched", false)):
			aim_line = "faces down the roof"
		return I18n.f("Aim at the ground, a roof or a structure{is_empty}{is_empty_2} — R / Shift+R turn, click to place, Esc to cancel", {"is_empty": (" (%s)" % on) if not str(on).is_empty() else "", "is_empty_2": (" · " + aim_line) if not aim_line.is_empty() else ""})
	if not aim_line.is_empty():
		return I18n.f("Aim at terrain · {aim_line} — Left click to place, Esc to cancel", {"aim_line": aim_line})
	return "Aim at terrain — Left click to place, Esc to cancel"


## What the ghost's solar orientation is, for the prompt ("" for anything that
## is not a collector, or once it is turned off the best facing).
static func _solar_aim_line() -> String:
	if _ghost_aim.is_empty() or str(_ghost_aim.get("kind", "")).is_empty():
		return ""
	var lat := site_latitude(_placement_main)
	if is_nan(lat):
		return ""
	var turned := fposmod(_ghost_yaw_deg + (0.0 if _ghost_model_id == PvArrayBuilder.MODEL_ID else _ghost_base_yaw_deg)
		- float(_ghost_aim["yaw_deg"]) + 180.0, 360.0) - 180.0
	var kind := str(_ghost_aim["kind"])
	if absf(turned) > 1.0 and kind in [SolarAim.KIND_FIXED, SolarAim.KIND_TRACKER, SolarAim.KIND_FLUSH]:
		return I18n.f("turned {turned}° off the best facing", {"turned": "%.0f" % turned})
	var tilt_now := NAN
	var rx: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
	if _ghost_model_id == PvArrayBuilder.MODEL_ID:
		tilt_now = float(PvArrayBuilder.resolve_spec(rx.get("pv_array_spec", {}) as Dictionary)["tilt_deg"])
	elif _ghost_model_id == PvLabBuilder.MODEL_ID and rx.get("pvlab_spec") is Dictionary:
		tilt_now = float(PvLabSpec.resolve(rx["pvlab_spec"])["array"]["tilt_deg"])
	return SolarAim.describe(_ghost_aim, lat, tilt_now)


static func confirm_placement() -> bool:
	if not _placement_active or not is_instance_valid(_placement_main):
		_clear_placement()
		return false
	# Invalid aim (no terrain under crosshair): don't place — let the user keep aiming.
	if not _ghost_valid or not is_instance_valid(_ghost_node):
		return false
	var main := _placement_main
	var model_id := _ghost_model_id
	if model_id == PvLabBuilder.MODEL_ID and _pv_aim.has("xf"):
		return not _commit_pvlab(main).is_empty()
	var gpos := _ghost_node.global_position
	# Commit exactly one record at the ghost's resting spot, grounded on the ray-hit
	# Y, then spawn just that one real (colliding) prop — no full scene rebuild.
	var place_yaw := _ghost_yaw_deg if model_id == PvArrayBuilder.MODEL_ID else 0.0
	var prop_id := _commit_prepped(main, model_id, _placement_prep.duplicate(true),
			gpos.x, gpos.z, _ghost_ground_y, place_yaw, true)
	return not prop_id.is_empty()


## The ghost's commit without a ghost: one record at world (x, z) on the
## ground, with the same `prep` (record extras, graph link, hooks)
## `begin_placement` takes. The graph's lens "Place it here" goes through this,
## so a node placed from the Globe binds exactly as one placed by hand.
## Returns the prop id ("" when it could not be placed).
static func place_prepped_at(main: Node, model_id: String, prep: Dictionary,
		x: float, z: float, yaw_deg: float = 0.0) -> String:
	if main == null or model_id.is_empty():
		return ""
	var gy := TerrainSurfaceQuery.ground_height_at(main, x, z)
	return _commit_prepped(main, model_id, prep.duplicate(true), x, z, gy, yaw_deg, false)


## Shared commit of `confirm_placement` and `place_prepped_at`. `from_ghost`
## clears the placement state before the real node spawns (see below).
## A designed solar array at its aimed pose: x / z / y_offset / yaw / pitch /
## roll from the surface, and a link to the prop it stands on (its pose in the
## host's frame) so moving the host carries it.
static func _commit_pvlab(main: Node) -> String:
	var xf: Transform3D = _pv_aim["xf"]
	var pr := PvSurfaceAim.record_patch_for(main, PvLabBuilder.MODEL_ID, xf)
	var prep := _placement_prep.duplicate(true)
	var rx: Dictionary = prep.get("record_extra", {}) as Dictionary
	var host: Dictionary = _pv_aim.get("host", {}) as Dictionary
	var link := {"kind": str(host.get("kind", "terrain")), "id": str(host.get("id", ""))}
	if str(link["kind"]) == "prop" and not str(link["id"]).is_empty():
		var host_rec := get_prop_record(main, str(link["id"]))
		if not host_rec.is_empty():
			link["local"] = _xf_to_array(PvSurfaceAim.record_xf(main, host_rec).affine_inverse() * xf)
	rx["mount_host"] = link
	prep["record_extra"] = rx
	var gy := TerrainSurfaceQuery.ground_height_at(main, float(pr["x"]), float(pr["z"]))
	return _commit_prepped(main, PvLabBuilder.MODEL_ID, prep, float(pr["x"]), float(pr["z"]), gy,
		float(pr["yaw"]), true, float(pr["pitch"]), float(pr["roll"]), float(pr["y_offset"]))


## Kept for callers; the host rule lives in PlacedPropHosts.
static func _xf_to_array(t: Transform3D) -> Array:
	return PlacedPropHosts.xf_to_array(t)


static func _xf_from_array(a: Array) -> Transform3D:
	return PlacedPropHosts.xf_from_array(a)


## Props standing on `host_id` follow it (PlacedPropHosts.follow).
static func _reseat_hosted(main: Node, host_id: String, depth: int = 0) -> void:
	PlacedPropHosts.follow(main, host_id, depth)


## A host is deleted: what stood on it (and is not part of it) comes down to
## the ground under it (PlacedPropHosts.release).
static func release_hosted(main: Node, host_id: String) -> int:
	return PlacedPropHosts.release(main, host_id)


static func _commit_prepped(main: Node, model_id: String, prep: Dictionary,
		x: float, z: float, ground_y: float, yaw_deg: float, from_ghost: bool,
		pitch_deg: float = 0.0, roll_deg: float = 0.0, y_offset: float = NAN) -> String:
	var layer := _layer_for_main(main)
	if layer == null:
		if from_ghost:
			_clear_placement()
		return ""
	var prop_id := layer.add_free_prop(model_id, x, y_offset, z, yaw_deg, pitch_deg, roll_deg, 1.0, ground_y)
	if prop_id.is_empty():
		if from_ghost:
			_clear_placement()
		return ""
	if from_ghost:
		_placement_prop_id = prop_id
	# Merge any placement-time record extras (e.g. VAWT spin binding: kind /
	# turbine_node / wind_specs) BEFORE the prop node is built so the runtime can
	# attach the spin controller as it spawns.
	var record_extra := prep.get("record_extra", {}) as Dictionary
	if not record_extra.is_empty():
		layer.update_prop(prop_id, record_extra.duplicate(true))
		if record_extra.has(PlacedPropHosts.KEY):
			PlacedPropHosts.invalidate()
	# Create + bind the 2D graph node for a linked generator (VAWT), stamping the
	# resulting item id back onto the record so save/reload keeps the link.
	var graph_link := prep.get("graph_link", {}) as Dictionary
	if not graph_link.is_empty():
		# Stamp XY footprint onto the graph specs from mesh metrics × scale.
		var gl_specs: Dictionary = (graph_link.get("specs", {}) as Dictionary).duplicate(true)
		var fp := footprint_from_model(model_id, 1.0)
		if fp.x > 0.0 and fp.y > 0.0:
			gl_specs["footprint_w_m"] = fp.x
			gl_specs["footprint_d_m"] = fp.y
			gl_specs["model_id"] = model_id
			graph_link = graph_link.duplicate(true)
			graph_link["specs"] = gl_specs
		var node_id := _create_bound_graph_node(main, prop_id, graph_link)
		if not node_id.is_empty():
			layer.update_prop(prop_id, {"graph_item_id": node_id})
	_save_layer(main, layer)
	var rec := layer.find_by_id(prop_id)
	var parent := _props_parent(main)
	var gy_fn := TerrainSurfaceQuery.ground_y_callable(main)
	var ibc := prep.get("ibc", {}) as Dictionary
	var seed_prep := prep
	# Clear the placement state BEFORE spawning the real node. _build_prop() checks
	# is_placement_active()/placement_prop_id() to keep an IN-FLIGHT ghost's real
	# record non-colliding, but by this point the placement is already committed —
	# leaving the flags set here made the just-placed prop spawn with collision
	# (and crosshair focus, which requires a physics hit) disabled until some
	# unrelated later rebuild happened to reconstruct it.
	if from_ghost:
		_clear_placement()
	var prop := PlacedPropRuntime.add_one(parent, rec, gy_fn)
	if prop != null and not ibc.is_empty() and main.get_tree() != null:
		BUNDLE_IMPORTER_SCRIPT.attach_ibc_to_imported_canopy(
			main.get_tree(), model_id, ibc)
	_after_place(main, model_id, prop_id, seed_prep)
	Callable(PlacedPropService, "apply_catalog_earthworks").call_deferred(main, prop_id)
	PropModelLights.sync_prop(main, prop_id)
	# Keep any bound graph node's site/elevation coords in sync with the 3D twin.
	_notify_graph_prop_moved(main, prop_id)
	# Generic post-commit hook (crew assembly queues its project here) —
	# deferred so the committed prop node and record are fully settled first.
	var on_committed: Callable = seed_prep.get("on_committed", Callable())
	if on_committed.is_valid():
		on_committed.call_deferred(prop_id)
	if not from_ghost:
		_notify_mp_props_edited()
	SpaceHosts.mount_on_prop(main, prop_id)
	if model_id == SpaceRoomBuilder.MODEL_ID:
		SpaceHosts.mount_missing(main, prop_id)
	return prop_id


## A bed IS a sleeping spot: placing one tags it as a capacity-1 sleep space
## so a sleeper routes to it with no manual tagging step. Registered through
## the population bridge's registry resolution when the graph view is up
## (covers built-in scenes via the scene-keyed fallback registry), else the
## loader's registry directly. Idempotent (the registry upserts by target);
## deleting the prop is cleaned by prune_dangling on the next save.
static func _auto_tag_bed_space(main: Node, prop_id: String) -> void:
	_auto_tag_space(main, prop_id, "sleep", 1, "Bed")


## A placed dome is a shelter: it sleeps one person per ~3.5 m² of floor
## (CampStyles sleeps four in a camp-style geodesic dome), at least one and
## at most a dozen, so a camp's people route to it with no tagging step.
static func dome_sleepers(spec: Variant) -> int:
	var area := 0.0
	if spec is Dictionary:
		area = float((DomeLabDesign.solve(spec as Dictionary).get("stats", {}) as Dictionary).get("floor_area_m2", 0.0))
	return clampi(int(floor(area / 3.5)), 1, 12)


static func _auto_tag_dome_space(main: Node, prop_id: String) -> void:
	var rec := get_prop_record(main, prop_id)
	_auto_tag_space(main, prop_id, "sleep", dome_sleepers(rec.get("domelab_spec", null)), "Dome")


## Flat-pack furniture is a place to be: a daybed set flat is somewhere to
## sleep (one bed per lying spot), anything with seats a quiet place to sit
## (one per seat), a table nothing. People then sit / lie ON it — the bridge
## reads the piece's own seat spots. Re-run after the design changes.
static func tag_flatpack_space(main: Node, prop_id: String) -> void:
	var rec := get_prop_record(main, prop_id)
	var spec: Dictionary = rec.get("flatpack_spec", {}) as Dictionary
	if spec.is_empty():
		return
	var d := FlatpackDesign.solve(spec)
	var lie := 0
	var sit := 0
	for st in FlatpackDesign.seats_in_pose(d, str(d.get("pose", ""))):
		if str(st.get("kind", "")) == "lie":
			lie += 1
		else:
			sit += 1
	var label := str(d.get("name", "Furniture"))
	if lie > 0:
		_auto_tag_space(main, prop_id, "sleep", lie, label)
	elif sit > 0:
		_auto_tag_space(main, prop_id, "quiet", sit, label)
	else:
		_auto_tag_space(main, prop_id, "", 0, label)


## A furniture piece is the space it is for: a bed sleeps its places, a
## toilet is a restroom with one stall, a shower a shower, a sofa or chair a
## quiet seat. Anything else is not a space. Re-run when the piece changes
## (a wider bed sleeps two).
static func tag_home_furniture_space(main: Node, prop_id: String) -> void:
	var rec := get_prop_record(main, prop_id)
	if not (rec.get(HomeFurniture.KEY) is Dictionary):
		return
	var spec := HomeFurniture.resolve(rec[HomeFurniture.KEY] as Dictionary)
	var row := HomeFurniture.row(str(spec["kind"]))
	var label := str(row.get("label", "Furniture"))
	var n := HomeFurniture.places(spec)
	match str(row.get("spots", "")):
		"lie":
			_auto_tag_space(main, prop_id, "sleep", n, label)
		"sit":
			_auto_tag_space(main, prop_id, "quiet", n, label)
		"toilet":
			_auto_tag_space(main, prop_id, "restroom", 1, label)
		"shower":
			_auto_tag_space(main, prop_id, "shower", 1, label)


## Tag a just-placed prop as a space of `space_type` (a bed sleeps one, a
## firepit is a fire circle the evening gathers round). "" removes the tag.
static func _auto_tag_space(main: Node, prop_id: String, space_type: String, capacity: int,
		label: String) -> void:
	_tag_target(main, {"kind": "prop", "prop_id": prop_id}, space_type, capacity, label)


## A camp kitchen is where people come to eat. They gather on the DINERS'
## side of the serving table (in front of the door when the kitchen is in a
## shed), not among the cooks: the space's anchor is that spot in the prop's
## frame. The cooks' stations are the layout's, not this space.
static func _tag_camp_kitchen(main: Node, prop_id: String) -> void:
	var rec := get_prop_record(main, prop_id)
	var z := MealJobPlan.SERVE_TABLE_Z + 1.5
	var x := 0.0
	var spec: Variant = rec.get("space_spec", {})
	if spec is Dictionary and not (spec as Dictionary).is_empty():
		var room := SpaceDesign.normalize(spec)
		var serve: Variant = (SpaceDesign.derive(room)["stations"] as Dictionary).get("serve", null)
		if str(room["shell"]) == "shed":
			z = SpaceDesign.room_size(room).y * 0.5 + 1.5
		elif serve is Dictionary:
			var sp: Vector3 = (serve as Dictionary)["pos"]
			var face: Vector3 = (serve as Dictionary).get("face", sp + Vector3(0, 0, 1))
			var dir := Vector3(face.x - sp.x, 0.0, face.z - sp.z).normalized()
			x = sp.x + dir.x * 2.0
			z = sp.z + dir.z * 2.0
	_tag_target(main, {"kind": "prop", "prop_id": prop_id, "anchor": [x, z]},
		"kitchen", SpaceRegistry.CAPACITY_AUTO, "Camp kitchen")


## A toilet bank is a restroom with one stall per toilet — unless it was
## placed FOR a restroom area (`restroom_for`), which is then the space.
static func _auto_tag_toilet_bank(main: Node, prop_id: String) -> void:
	var rec := get_prop_record(main, prop_id)
	if not str(rec.get("restroom_for", "")).is_empty() or not str(rec.get("area_for", "")).is_empty():
		return
	var spec := ToiletBankBuilder.resolve(rec.get("toilet_spec", {}) as Dictionary)
	_auto_tag_space(main, prop_id, "restroom", int(spec["stalls"]), "Toilets")


## A shower house is a shower space with one stall per shower — unless it was
## placed FOR a shower area (`showers_for`), which is then the space.
static func _auto_tag_shower_house(main: Node, prop_id: String) -> void:
	var rec := get_prop_record(main, prop_id)
	if not str(rec.get("showers_for", "")).is_empty() or not str(rec.get("area_for", "")).is_empty():
		return
	var spec := ShowerHouseBuilder.resolve(rec.get("shower_spec", {}) as Dictionary)
	_auto_tag_space(main, prop_id, "shower", int(spec["stalls"]), "Shower house")


## A dining room is a second target on the prop (role "dining"), capacity
## equal to the chair count. Laundry places furniture and tags nothing.
## A room placed for an area (`area_for`) does not add a second space.
static func _tag_space_room(main: Node, prop_id: String) -> void:
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty() or not str(rec.get("area_for", "")).is_empty():
		return
	var spec: Dictionary = rec.get("space_spec", {})
	if spec.is_empty():
		return
	var ty := str(SpaceDesign.normalize(spec)["type"])
	if ty == "dining":
		var seats: Array = SpaceDesign.derive(spec).get("seats", [])
		_tag_target(main, {"kind": "prop", "prop_id": prop_id, "role": "dining"},
			"dining", maxi(seats.size(), 1), str(spec.get("name", "Dining")))
	elif ty == "kitchen":
		_tag_camp_kitchen(main, prop_id)


## A living vehicle is a home: its beds are a sleep space (people lie ON them,
## along each bed, at its height — the builder's seat_spots), and its galley,
## shower and toilet are spaces of their own on the same prop (a `role` and a
## local `anchor` on the target, SpaceRegistry.prop_point). Stamps the preset
## spec onto a record placed from the library, so the vehicle keeps its build
## if the preset changes later. Idempotent; re-run after the design changes.
static func tag_vehicle_spaces(main: Node, prop_id: String) -> void:
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return
	var stored: Variant = rec.get("vehicle_spec", {})
	if not (stored is Dictionary) or (stored as Dictionary).is_empty():
		update_prop_record(main, prop_id,
			{"vehicle_spec": VehicleSpec.to_json_safe(VehicleBuilder.spec_for_record(rec))}, false)
		rec = get_prop_record(main, prop_id)
	var d := VehicleDesign.solve(VehicleBuilder.spec_for_record(rec))
	var label := str(d.get("name", "Vehicle"))
	# The vehicle's own power and water node first: its fresh-water tank is
	# what the vehicle's shower and galley draw from.
	var water_tank := sync_vehicle_graph(main, prop_id, d)
	var offered := {}
	for sp in VehicleDesign.spaces(d):
		var sd: Dictionary = sp
		var role := str(sd["role"])
		var target := {"kind": "prop", "prop_id": prop_id}
		if not role.is_empty():
			var a: Vector3 = sd["anchor"]
			target["role"] = role
			target["anchor"] = [snappedf(a.x, 0.001), snappedf(a.z, 0.001)]
		offered[role] = true
		var nice := label if role.is_empty() else "%s %s" % [label, role]
		var bind := water_tank if (role == "shower" or role == "kitchen") else ""
		_tag_target(main, target, str(sd["space_type"]), int(sd["capacity"]), nice, bind)
	for role in ["", "kitchen", "shower", "restroom"]:
		if not offered.has(role):
			var t := {"kind": "prop", "prop_id": prop_id}
			if not role.is_empty():
				t["role"] = role
			_tag_target(main, t, "", 0, "")


## Push a placed living vehicle's power + water system into the graph (one
## super-node, VehicleGraph) and return its fresh-water tank's id ("" without
## one or without a graph). Re-run on Apply; the node follows the prop.
static func sync_vehicle_graph(main: Node, prop_id: String, d: Dictionary = {}) -> String:
	if main == null or prop_id.is_empty():
		return ""
	var sgv := _system_graph_view(main)
	if sgv == null or not sgv.has_method("sync_vehicle_system"):
		return ""
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return ""
	if d.is_empty():
		d = VehicleDesign.solve(VehicleBuilder.spec_for_record(rec))
	var world := Vector3(float(rec.get("x", 0.0)), float(rec.get("y_offset", 0.0)), float(rec.get("z", 0.0)))
	var node := _find_prop_node(main, prop_id)
	if node is Node3D:
		world = (node as Node3D).global_position
	var cid := str(sgv.call("sync_vehicle_system", prop_id, d, world))
	if cid.is_empty():
		return ""
	if str(rec.get("graph_item_id", "")) != cid:
		update_prop_record(main, prop_id, {"graph_item_id": cid}, false)
	return str(sgv.call("vehicle_tank_id", prop_id, "water"))


static func _tag_target(main: Node, target: Dictionary, space_type: String, capacity: int,
		label: String, graph_item_id: String = "") -> void:
	var reg: SpaceRegistry = null
	var sgv := ServiceLocator.graph()
	if sgv != null and sgv.has_method("npc_population_bridge"):
		var bridge: Variant = sgv.call("npc_population_bridge")
		if bridge != null and bridge.has_method("registry_for"):
			reg = bridge.call("registry_for", main)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if reg == null and loader != null:
		reg = loader.get("npc_spaces") as SpaceRegistry
	if reg == null:
		return
	var sid := reg.set_space_type(target, space_type, capacity, label)
	# An upsert keeps the record's old target: carry a moved anchor over.
	if not sid.is_empty() and target.has("anchor"):
		reg.set_space_target(sid, target)
	if not sid.is_empty() and not space_type.is_empty():
		reg.set_space_fields(sid, {"graph_item_id": graph_item_id})
	if loader != null and loader.has_method("save_npc_spaces"):
		loader.call("save_npc_spaces")
	elif main != null and not str(main.scene_file_path).is_empty():
		reg.save_for_scene(str(main.scene_file_path))


## World-metre plan footprint (W×D) from ModelCatalog metrics × resolved_scale.
static func footprint_from_model(model_id: String, user_scale: float = 1.0) -> Vector2:
	if model_id.is_empty():
		return Vector2.ZERO
	var metrics := ModelCatalog.mesh_metrics(model_id)
	var ws := ModelCatalog.resolved_scale(model_id, user_scale)
	return Vector2(
		maxf(float(metrics.get("width", 0.0)) * ws, 0.0),
		maxf(float(metrics.get("depth", 0.0)) * ws, 0.0))


## Ask the SystemGraphView to create a 2D node bound to a just-placed 3D prop
## (e.g. the VAWT). Returns the new node's item id, or "" if the graph is absent.
static func _create_bound_graph_node(main: Node, prop_id: String,
		graph_link: Dictionary) -> String:
	if main == null or graph_link.is_empty():
		return ""
	var sgv := ServiceLocator.graph()
	if sgv == null:
		sgv = main.find_child("SystemGraphView", true, false)
	if sgv == null or not sgv.has_method("create_bound_generator_node"):
		return ""
	return str(sgv.call("create_bound_generator_node", prop_id, graph_link))


static func seed_starshade_graph(main: Node, prep: Dictionary = {}) -> void:
	_trigger_starshade_graph_seed(main, prep)


## Per-prop tag for the graph array this structure owns (idempotent: re-placing
## / re-applying replaces only THIS structure's array node).
static func linkage_array_tag(prop_id: String) -> String:
	return "linkage_%s" % prop_id


## Push a placed linkage structure's deployed panel count / watts / orientation
## into the system graph as an imported solar array, tagged per prop. Derives
## real tilt + compass azimuth from the deployed panel normals rotated into
## world space (improves on the web app's gridRotation heuristic). Idempotent.
## Queue a crew REBUILD of a packed, already-fabricated linkage crate: the
## SiteProject.rebuild_spec_rows plan (raise → re-bolt → re-mount — no
## cutting or drilling, the parts exist) plus the build-site ghost preview
## stamped onto the record, so the faint outline of what is being raised is
## visible from the moment the project is queued. One implementation, called
## by the crate's edit drawer AND the Site Projects panel — the two entry
## points must queue byte-identical projects.
## Returns {ok, error, project_id, site: Vector2}.
static func queue_linkage_rebuild(main: Node, prop_id: String) -> Dictionary:
	var out := {"ok": false, "error": "", "project_id": "", "site": Vector2.ZERO}
	if main == null or prop_id.is_empty():
		out["error"] = "no prop"
		return out
	var sgv := _system_graph_view(main)
	var bridge: Variant = sgv.call("npc_population_bridge") \
		if sgv != null and sgv.has_method("npc_population_bridge") else null
	if bridge == null:
		out["error"] = "no population bridge"
		return out
	var iid := str(bridge.call("first_crewable_habitat"))
	if iid.is_empty():
		out["error"] = "Needs a pop-driven habitat with people on site"
		return out
	var rec: Dictionary = get_prop_record(main, prop_id)
	if rec.is_empty() or not (rec.get("linkage_spec") is Dictionary):
		out["error"] = "not a linkage crate"
		return out
	if not bool(rec.get("packed", false)) \
			or not str(rec.get("stowed_in", "")).is_empty():
		out["error"] = "not a free-standing packed crate"
		return out
	var p := LinkageParams.new()
	p.from_config(rec.get("linkage_spec") as Dictionary)
	var counts := LinkageBom.fab_counts(LinkageBom.compute(p), {})
	var site := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	var rows := SiteProject.rebuild_spec_rows(counts, prop_id)
	var project_id := str(bridge.call("create_site_project", iid,
		SiteProject.KIND_LINKAGE_BUILD, "Rebuild: linkage structure",
		prop_id, site, rows, {"start_h": 7.0, "end_h": 19.0},
		{"kind": "prop", "id": prop_id}, {}))
	if project_id.is_empty():
		out["error"] = "Chore board is full — clear some chores first"
		return out
	# The ghost preview: build_state with `preview` renders the DEPLOYED frame
	# fully ghosted beside the crate, so "what are they building" is
	# answerable from minute one. The erect phase's unpack clears it.
	update_prop_record(main, prop_id,
		{"build_state": {"phase": "", "ghost": 0.14, "preview": true}}, true)
	out["ok"] = true
	out["project_id"] = project_id
	out["site"] = site
	return out


static func seed_linkage_graph(main: Node, prop_id: String) -> bool:
	if main == null or prop_id.is_empty():
		return false
	var prop := _find_prop_node(main, prop_id)
	if prop == null:
		return false
	var builder := prop.get_node_or_null("ModelRoot")
	if builder == null or not builder.has_method("deployed_panel_summary"):
		return false
	var sgv := _system_graph_view(main)
	if sgv == null:
		return false
	var tag := linkage_array_tag(prop_id)
	var summary: Dictionary = builder.call("deployed_panel_summary")
	var count := int(summary.get("count", 0))
	if count <= 0:
		# No panels (or panels removed) — drop any prior array for this prop.
		if sgv.has_method("remove_imported_solar_array"):
			sgv.call("remove_imported_solar_array", tag)
		return false
	# Panel normal is builder-LOCAL; rotate into world so tilt/azimuth reflect
	# the placed prop's actual heading.
	var n_local: Vector3 = summary.get("avg_normal", Vector3.UP)
	var n_world := n_local
	if prop is Node3D:
		n_world = (prop as Node3D).global_transform.basis * n_local
	var orient: Dictionary = LinkageStructureBuilder.orientation_from_normal(n_world)
	var opts := {
		"tilt_deg": float(orient.get("tilt_deg", 0.0)),
		# The azimuth used to be computed and dropped; a deployed structure's
		# real facing now steers the plane of array like a placed rack's does.
		"azimuth_deg": float(orient.get("azimuth_deg", 180.0)),
		"voc": float(summary.get("voc", 0.0)),
		"vmp": float(summary.get("vmp", 0.0)),
		"isc": float(summary.get("isc", 0.0)),
		"imp": float(summary.get("imp", 0.0)),
		"panel_w_m": float(summary.get("panel_w_m", 0.0)),
		"panel_h_m": float(summary.get("panel_h_m", 0.0)),
		"show_picker": false,
		"auto_wire": true,
	}
	# Strip zero specs so add_imported_solar_panels falls back to its defaults.
	for k in ["voc", "vmp", "isc", "imp", "panel_w_m", "panel_h_m"]:
		if float(opts[k]) <= 0.0:
			opts.erase(k)
	var label := "Linkage Structure"
	if sgv.has_method("add_imported_solar_panels"):
		sgv.call("add_imported_solar_panels",
			count, float(summary.get("watts_per_panel", 0.0)), label, tag, opts)
	# Reflect the current deploy state onto the fresh node.
	var deployed := true
	var rt := prop.get_node_or_null("LinkageDeployRuntime")
	if rt != null and rt.has_method("is_deployed"):
		deployed = bool(rt.call("is_deployed"))
	if sgv.has_method("set_imported_array_stowed"):
		sgv.call("set_imported_array_stowed", tag, not deployed)
	return true


## Remove the graph array a deleted linkage structure owned.
static func remove_linkage_graph(main: Node, prop_id: String) -> void:
	if main == null or prop_id.is_empty():
		return
	var sgv := _system_graph_view(main)
	if sgv != null and sgv.has_method("remove_imported_solar_array"):
		sgv.call("remove_imported_solar_array", linkage_array_tag(prop_id))


static func pallet_rack_array_tag(prop_id: String) -> String:
	return "rack_%s" % prop_id


## Push a placed pallet rack's sloped solar modules into the system graph as
## an imported array tagged per prop (idempotent: re-applying replaces only
## this rack's array; no panels left = the array is dropped). Tilt and azimuth
## come from the panel normal rotated into world space.
static func seed_pallet_rack_graph(main: Node, prop_id: String) -> bool:
	if main == null or prop_id.is_empty():
		return false
	var sgv := _system_graph_view(main)
	if sgv == null:
		return false
	var tag := pallet_rack_array_tag(prop_id)
	var rec := get_prop_record(main, prop_id)
	var spec: Dictionary = rec.get("rack_spec", {}) as Dictionary
	var summary := PalletRackBuilder.solar_summary(spec)
	var count := int(summary.get("count", 0))
	if count <= 0:
		if sgv.has_method("remove_imported_solar_array"):
			sgv.call("remove_imported_solar_array", tag)
		return false
	var n_world: Vector3 = summary.get("avg_normal", Vector3.UP)
	var prop := _find_prop_node(main, prop_id)
	if prop is Node3D:
		n_world = (prop as Node3D).global_transform.basis * n_world
	var orient: Dictionary = LinkageStructureBuilder.orientation_from_normal(n_world)
	var opts := {
		"tilt_deg": float(orient.get("tilt_deg", 0.0)),
		"azimuth_deg": float(orient.get("azimuth_deg", 180.0)),
		"panel_w_m": float(summary.get("panel_w_m", 0.0)),
		"panel_h_m": float(summary.get("panel_h_m", 0.0)),
		"show_picker": false,
		"auto_wire": true,
	}
	# The module the player specified in the rack builder (data-sheet numbers).
	for k in ["voc", "vmp", "isc", "imp"]:
		if summary.has(k):
			opts[k] = float(summary[k])
	if sgv.has_method("add_imported_solar_panels"):
		sgv.call("add_imported_solar_panels", count,
			float(summary.get("watts_per_panel", PalletRackBuilder.PV_WATTS)),
			"Pallet Rack Solar", tag, opts)
	return true


## Bind a placed gantry to a fresh cartesian_machine processor built from its
## design (GantryLabDesign.graph_preset), unless the record already carries a
## live graph item. Idempotent: a re-placement of a bound prop keeps its node.
static func seed_gantry_graph(main: Node, prop_id: String) -> bool:
	if main == null or prop_id.is_empty():
		return false
	var sgv := _system_graph_view(main)
	if sgv == null or not sgv.has_method("create_bound_generator_node"):
		return false
	var rec := get_prop_record(main, prop_id)
	var existing := str(rec.get("graph_item_id", ""))
	var model: Variant = sgv.get("model")
	if not existing.is_empty() and model != null and not (model.get_item(existing) as Dictionary).is_empty():
		return true
	var spec: Dictionary = rec.get("gantry_spec", {}) as Dictionary
	var d := GantryLabDesign.solve(spec)
	var preset: Dictionary = d["graph_preset"]
	var graph_link := {
		"node_type": "processor", "label": str(preset["label"]), "icon": str(preset["icon"]),
		"width": float(preset["width"]), "height": float(preset["height"]),
		"specs": (preset["specs"] as Dictionary).duplicate(true),
	}
	var node_id := str(sgv.call("create_bound_generator_node", prop_id, graph_link))
	if node_id.is_empty():
		return false
	update_prop_record(main, prop_id, {"graph_item_id": node_id}, false)
	var prop := _find_prop_node(main, prop_id)
	if prop != null:
		var rt := prop.get_node_or_null("GantryRuntime")
		if rt != null and rt.has_method("configure"):
			rt.call("configure", node_id)
	return true


## A re-designed gantry pushes its new numbers (watts, work volume, tool,
## feedstock) onto the bound processor.
static func sync_gantry_graph(main: Node, prop_id: String) -> void:
	if main == null or prop_id.is_empty():
		return
	var sgv := _system_graph_view(main)
	if sgv == null:
		return
	var model: Variant = sgv.get("model")
	if model == null:
		return
	var rec := get_prop_record(main, prop_id)
	var iid := str(rec.get("graph_item_id", ""))
	var item: Dictionary = {}
	if not iid.is_empty():
		item = model.get_item(iid)
	if item.is_empty():
		seed_gantry_graph(main, prop_id)
		return
	var d := GantryLabDesign.solve(rec.get("gantry_spec", {}) as Dictionary)
	var fresh: Dictionary = (d["graph_preset"]["specs"] as Dictionary)
	var specs: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
	for k in ["name", "machine_role", "print_persist", "cost", "watts", "filament_diameter_mm", "line_width_mm",
			"layer_height_mm", "print_speed_mm_s", "nozzle_diameter_mm", "flake_density_g_cm3",
			"work_x_mm", "work_y_mm", "work_z_mm", "inputs", "job_material_kind", "daily_note", "gantry_spec"]:
		specs[k] = fresh[k]
	model.update_item(iid, {"specs": specs, "label": str(fresh["name"])})


static func remove_pallet_rack_graph(main: Node, prop_id: String) -> void:
	if main == null or prop_id.is_empty():
		return
	var sgv := _system_graph_view(main)
	if sgv != null and sgv.has_method("remove_imported_solar_array"):
		sgv.call("remove_imported_solar_array", pallet_rack_array_tag(prop_id))


static func toroid_array_tag(prop_id: String) -> String:
	return "toroid_%s" % prop_id


## Push a placed toroid's panel ring into the system graph as an imported
## array tagged per prop (idempotent: re-applying replaces only this
## toroid's array; no panels, or packed up = the array is dropped), wired the
## way the design says (series x parallel). The tilt comes from the panels'
## mean normal rotated into world space; a full ring averages to nearly flat.
static func seed_toroid_graph(main: Node, prop_id: String) -> bool:
	if main == null or prop_id.is_empty():
		return false
	var sgv := _system_graph_view(main)
	if sgv == null:
		return false
	var tag := toroid_array_tag(prop_id)
	var rec := get_prop_record(main, prop_id)
	var spec: Dictionary = rec.get("toroid_spec", {}) as Dictionary
	var summary := ToroidLabBuilder.panel_summary(spec)
	var count := int(summary.get("count", 0))
	if count <= 0 or bool(rec.get("packed", false)):
		if sgv.has_method("remove_imported_solar_array"):
			sgv.call("remove_imported_solar_array", tag)
		return false
	var n_world: Vector3 = summary.get("avg_normal", Vector3.UP)
	var prop := _find_prop_node(main, prop_id)
	if prop is Node3D:
		n_world = (prop as Node3D).global_transform.basis * n_world
	var orient: Dictionary = LinkageStructureBuilder.orientation_from_normal(n_world)
	var opts := {
		"tilt_deg": float(orient.get("tilt_deg", 0.0)),
		"azimuth_deg": float(orient.get("azimuth_deg", 180.0)),
		"panel_w_m": float(summary.get("panel_w_m", 0.0)),
		"panel_h_m": float(summary.get("panel_h_m", 0.0)),
		"voc": float(summary.get("voc", 0.0)),
		"vmp": float(summary.get("vmp", 0.0)),
		"isc": float(summary.get("isc", 0.0)),
		"imp": float(summary.get("imp", 0.0)),
		"show_picker": false,
		"auto_wire": true,
	}
	if int(summary.get("series", 0)) > 0 and int(summary.get("parallel", 0)) > 0:
		opts["series"] = int(summary["series"])
		opts["parallel"] = int(summary["parallel"])
	if sgv.has_method("add_imported_solar_panels"):
		sgv.call("add_imported_solar_panels", count, float(summary.get("watts_per_panel", 100.0)),
			I18n.f("{name} solar", {"name": str(spec.get("name", "Toroid"))}), tag, opts)
	return true


## A placed tri-clamp assembly: stamp its design onto the record (a
## catalog id with no tc_spec builds its built-in) and, when the design binds
## a graph preset (spec.binds, e.g. "Biochar Reactor"), make that processor
## bound to the prop — once; a prop placed FROM the graph is already bound.
## A placed ESP board's graph node: an appliance drawing the board's few
## watts (its 5 V budget), bound to the prop, so a dead battery or a switched-
## off node takes the board (and its twin's readings) down. Idempotent: an
## existing node is renamed and re-rated (Apply from the designer).
static func seed_esplab(main: Node, prop_id: String) -> String:
	if main == null or prop_id.is_empty():
		return ""
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return ""
	var spec: Dictionary = rec.get("esp_spec", {}) as Dictionary if rec.get("esp_spec") is Dictionary else {}
	if spec.is_empty():
		spec = EspPresets.builtin("weather_station")
		update_prop_record(main, prop_id, {"esp_spec": spec}, false)
	var name := I18n.f("ESP · {name}", {"name": str(EspSpec.resolve(spec)["name"])})
	var w := EspBuilder.power_w(spec)
	var gid := str(rec.get("graph_item_id", ""))
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if not gid.is_empty() and gmodel != null and not (gmodel.call("get_item", gid) as Dictionary).is_empty():
		var it: Dictionary = gmodel.call("get_item", gid)
		var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate()
		specs["name"] = name
		specs["avg_watts"] = w
		specs["max_watts"] = w * 1.5
		gmodel.call("update_item", gid, {"specs": specs})
		return gid
	var node_id := _create_bound_graph_node(main, prop_id, {
		"node_type": "appliance", "width": 160.0, "height": 104.0,
		"specs": {"name": name, "avg_watts": w, "max_watts": w * 1.5, "model_id": EspBuilder.MODEL_ID,
			"requested_state": "on", "current_state": "on"}})
	if not node_id.is_empty():
		update_prop_record(main, prop_id, {"graph_item_id": node_id}, false)
	return node_id


## A placed Display Lab screen or projector's graph node: ONE appliance bound
## both ways to the prop, billing DisplaySpec.watts_at(spec, brightness) (max =
## full brightness). Its scene_device_path is the DisplayLabRuntime node, so
## GraphAcLoad bills what the runtime says it draws (0 while dark). A record
## that names an existing node binds that one; re-applying (the designer's
## Apply) re-rates it in ONE update_item, so one undo step.
static func seed_display(main: Node, prop_id: String) -> String:
	if main == null or prop_id.is_empty():
		return ""
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return ""
	var spec: Dictionary = DisplaySpec.resolve(rec.get("display_spec", {}) as Dictionary 		if rec.get("display_spec") is Dictionary else {})
	var watts := DisplaySpec.watts_at(spec, float(spec.get("brightness", 1.0)))
	var full := DisplaySpec.watts_at(spec, 1.0)
	var path := display_runtime_path(main, prop_id)
	var gid := str(rec.get("graph_item_id", ""))
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if not gid.is_empty() and gmodel != null and not (gmodel.call("get_item", gid) as Dictionary).is_empty():
		var it: Dictionary = gmodel.call("get_item", gid)
		var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
		specs["name"] = str(spec.get("name", specs.get("name", "Display")))
		specs["avg_watts"] = watts
		specs["max_watts"] = full
		specs["display_spec"] = spec
		specs["model_id"] = DisplayBuilder.MODEL_ID
		specs["bound_prop_id"] = prop_id
		if not path.is_empty():
			specs["scene_device_path"] = path
		gmodel.call("update_item", gid, {"specs": specs})
		return gid
	var gspecs := {"name": str(spec.get("name", "Display")), "avg_watts": watts, "max_watts": full,
		"display_spec": spec, "model_id": DisplayBuilder.MODEL_ID, "requested_state": "on", "current_state": "on",
		"design_ref": {"designer": "displaylab", "preset_id": str(spec.get("preset_id", ""))}}
	if not path.is_empty():
		gspecs["scene_device_path"] = path
	var node_id := _create_bound_graph_node(main, prop_id, {
		"node_type": "appliance", "width": 160.0, "height": 104.0, "specs": gspecs})
	if not node_id.is_empty():
		update_prop_record(main, prop_id, {"graph_item_id": node_id}, false)
	return node_id


## A placed gift station (F-041 P13): ONE "Gift station (kettle + urn)"
## processor bound both ways to the prop (its water and food draw and the
## kettle's watts are stamped on it by the population bridge), and ONE `gift`
## space whose `graph_item_id` is that node and whose crew chore point is
## behind the table. A record that names a node keeps it.
static func seed_gift_station(main: Node, prop_id: String) -> String:
	if main == null or prop_id.is_empty():
		return ""
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return ""
	var gid := str(rec.get("graph_item_id", ""))
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if gid.is_empty() or gmodel == null or (gmodel.call("get_item", gid) as Dictionary).is_empty():
		var preset := ComponentPresets.find_preset_by_label("Gift station (kettle + urn)")
		var specs: Dictionary = (preset.get("specs", {}) as Dictionary).duplicate(true)
		gid = _create_bound_graph_node(main, prop_id, {
			"node_type": "processor", "width": float(preset.get("width", 150.0)),
			"height": float(preset.get("height", 120.0)), "specs": specs})
		if not gid.is_empty():
			update_prop_record(main, prop_id, {"graph_item_id": gid}, false)
	if not gid.is_empty():
		# The crew stand behind the table: the space's anchor is that spot.
		_tag_target(main, {"kind": "prop", "prop_id": prop_id, "anchor": [0.0, GiftStationBuilder.CREW_Z]},
			"gift", SpaceRegistry.CAPACITY_AUTO, "Gift station", gid)
	return gid


## Absolute scene path of a placed display's runtime node ("" when the prop
## is not in the tree): what the graph node's scene_device_path must be.
static func display_runtime_path(main: Node, prop_id: String) -> String:
	var prop := PlacedPropRuntime.find_by_prop_id(main, prop_id)
	if prop == null or not prop.is_inside_tree():
		return ""
	return str(prop.get_path()) + "/" + DisplayLabRuntime.node_name_for(prop_id)


## A placed battery bank (Battery Lab) is one graph battery bound to the
## prop: the bank's voltage, Ah, kWh and its BMS limits (max charge /
## discharge current, coldest charging temperature), which SolarUI and the
## bake honour. Re-applying keeps the battery's state of charge.
## A placed waste bin is one TYPED WASTE STORE on the graph, bound to the
## prop (food/waste realism plan Phase 8) — WasteBinRuntime then draws the
## store's item ledger as the visible pile of bottles and cans. A record
## that already names a store binds that one (the bin was placed FOR it);
## otherwise a new store of the bin's kind is made at the Phase 4 bin
## presets' capacity, empty.
static func seed_waste_bin(main: Node, prop_id: String) -> String:
	if main == null or prop_id.is_empty():
		return ""
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return ""
	var r := WasteBinBuilder.resolve(rec.get("bin_spec", {}) as Dictionary if rec.get("bin_spec") is Dictionary else {})
	var kind := str(r["kind"])
	var gid := str(rec.get("graph_item_id", ""))
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if not gid.is_empty() and gmodel != null and not (gmodel.call("get_item", gid) as Dictionary).is_empty():
		return gid
	var node_id := _create_bound_graph_node(main, prop_id, {
		"node_type": "resource", "width": 90.0, "height": 100.0, "specs": {
			"name": "%s Bin" % ResourceKinds.display_name(kind),
			"resource_kind": kind, "level": 0.0,
			"capacity_qty": float(WasteBinBuilder.KIND_CAPACITY_KG.get(kind, 50.0)),
			"capacity_unit": "kg", "model_id": WasteBinBuilder.MODEL_ID}})
	if not node_id.is_empty():
		update_prop_record(main, prop_id, {"graph_item_id": node_id}, false)
	return node_id


static func seed_battery_bank(main: Node, prop_id: String) -> String:
	if main == null or prop_id.is_empty():
		return ""
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return ""
	var bank: Dictionary = rec.get("battery_bank_spec", {}) as Dictionary if rec.get("battery_bank_spec") is Dictionary else {}
	if bank.is_empty():
		bank = BankSpec.of_pack(BattPresets.builtin("rack_48v_105"), 1, 2)
		update_prop_record(main, prop_id, {"battery_bank_spec": bank}, false)
	var g := BankDesign.graph_specs(BankDesign.solve(bank))
	g["battery_bank_spec"] = BankSpec.resolve(bank)
	g["model_id"] = BankBuilder.MODEL_ID
	var gid := str(rec.get("graph_item_id", ""))
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if not gid.is_empty() and gmodel != null and not (gmodel.call("get_item", gid) as Dictionary).is_empty():
		var it: Dictionary = gmodel.call("get_item", gid)
		var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
		var soc := float(specs.get("soc", 0.8))
		for k in g:
			specs[k] = g[k]
		specs["soc"] = soc
		gmodel.call("update_item", gid, {"specs": specs})
		return gid
	var node_id := _create_bound_graph_node(main, prop_id, {
		"node_type": "battery", "width": 120.0, "height": 92.0, "specs": g})
	if not node_id.is_empty():
		update_prop_record(main, prop_id, {"graph_item_id": node_id}, false)
		wire_bank_to_inverter(main, prop_id)
	return node_id


## A placed Controller Lab unit is one graph controller bound to the prop:
## the design's numbers (Voc, MPPT window, charge current, AC output …), the
## design itself (`controller_spec`) and its terminals as graph handles. A
## record that names a graph controller (`graph_item_id`, set when the Lab
## was opened on one) binds that controller instead of making a new one.
## Then any placed bank whose cables wait for a controller gets them.
static func seed_controller(main: Node, prop_id: String) -> String:
	if main == null or prop_id.is_empty():
		return ""
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return ""
	var spec: Dictionary = rec.get("controller_spec", {}) as Dictionary if rec.get("controller_spec") is Dictionary else {}
	if spec.is_empty():
		spec = CtrlPresets.builtin("generic_mppt_150_50")
		update_prop_record(main, prop_id, {"controller_spec": spec}, false)
	var d := CtrlDesign.solve(spec)
	var g := CtrlDesign.graph_specs(d)
	g["controller_spec"] = CtrlSpec.resolve(spec)
	g["model_id"] = CtrlBuilder.MODEL_ID
	var handles := CtrlDesign.graph_handles(d)
	var gid := str(rec.get("graph_item_id", ""))
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if gmodel == null:
		return ""
	var node_id := ""
	if not gid.is_empty() and not (gmodel.call("get_item", gid) as Dictionary).is_empty():
		var it: Dictionary = gmodel.call("get_item", gid)
		if str((it.get("specs", {}) as Dictionary).get("bound_prop_id", "")) != prop_id:
			_create_bound_graph_node(main, prop_id, {"node_type": "controller", "existing_item_id": gid,
				"specs": {"model_id": CtrlBuilder.MODEL_ID}, "label": str(g["name"])})
			it = gmodel.call("get_item", gid)
		var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
		for k in g:
			specs[k] = g[k]
		gmodel.call("update_item", gid, {"specs": specs, "handles": handles})
		node_id = gid
	else:
		node_id = _create_bound_graph_node(main, prop_id, {
			"node_type": "controller", "width": 140.0, "height": 120.0, "specs": g})
		if not node_id.is_empty():
			gmodel.call("update_item", node_id, {"handles": handles})
	if node_id.is_empty():
		return ""
	if str(rec.get("graph_item_id", "")) != node_id:
		update_prop_record(main, prop_id, {"graph_item_id": node_id}, false)
	_wire_waiting_banks(main)
	return node_id


## Placed network gear (Network Designer, NetPlace): each device the record
## holds (one, or a cabinet's) binds the graph node with its uid in the
## record's design; with none, one is made from the catalog. Indoor gear left
## out in the open is marked `placed_outdoor` (one shelter test, here). Then
## every Ethernet / fiber wire between two placed devices becomes a routed 3D
## cable (`visible_3d`); wires inside one cabinet stay short patch leads.
## Idempotent; returns the graph ids in the record's uid order.
static func seed_netgear(main: Node, prop_id: String) -> Array:
	var out: Array = []
	if main == null or prop_id.is_empty():
		return out
	var rec := get_prop_record(main, prop_id)
	var uids := NetPlace.uids_of(rec)
	if uids.is_empty():
		return out
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if gmodel == null:
		return out
	var cab: Dictionary = rec.get("net_cabinet_spec", {}) as Dictionary if rec.get("net_cabinet_spec") is Dictionary else {}
	var one: Dictionary = rec.get("net_device_spec", {}) as Dictionary if rec.get("net_device_spec") is Dictionary else {}
	var design := str((one if not one.is_empty() else cab).get("design", "net"))
	# -1 = the prop node is not in the tree yet. Leaving the flag alone beats
	# erasing it: a rebuild can free the node between this call and the deferred
	# one, and "not probed" is not "indoors".
	var outdoor := _netgear_outdoors(main, prop_id)
	for u in uids:
		var uid := str(u)
		var model_id := str(one.get("model", "")) if not one.is_empty() else str((cab.get("models", {}) as Dictionary).get(uid, ""))
		var label := str(one.get("label", "")) if not one.is_empty() else str((cab.get("labels", {}) as Dictionary).get(uid, ""))
		var opts: Dictionary = ((one.get("opts", {}) as Dictionary).duplicate(true)) if not one.is_empty() else {}
		var gid := ""
		for it in gmodel.get("items"):
			var sp: Dictionary = (it as Dictionary).get("specs", {}) as Dictionary
			if str(sp.get("net_uid", "")) == uid and str(sp.get("net_design", "")) == design:
				gid = str((it as Dictionary)["id"])
				break
		# A device placed from the library already has its node (the place
		# path made it, bound to this prop): adopt it as this uid's node.
		if gid == "" and cab.is_empty():
			var bound := str(rec.get("graph_item_id", ""))
			var bit: Dictionary = gmodel.call("get_item", bound) if not bound.is_empty() else {}
			if not bit.is_empty():
				var bsp: Dictionary = (bit.get("specs", {}) as Dictionary).duplicate(true)
				bsp["net_uid"] = uid
				bsp["net_design"] = design
				gmodel.call("update_item", bound, {"specs": bsp})
				gid = bound
		var row := NetCatalog.row(model_id)
		# A comms cabinet is a weatherproof box: only a lone device is "outside".
		var probed := outdoor >= 0.0
		var in_open := probed and outdoor > 0.0 and cab.is_empty() and not bool(row.get("outdoor", false))
		if gid == "":
			var mini := NetSpec.empty(label)
			mini["id"] = design
			(mini["devices"] as Array).append({"uid": uid, "model": model_id, "label": label, "opts": opts, "place": {}})
			var d := NetSolve.solve(mini)
			if not (d["devices"] as Dictionary).has(uid):
				continue
			var ns := NetGraph.node_specs(d, uid, design)
			ns["model_id"] = NetPlace.CABINET_MODEL_ID if not cab.is_empty() else NetPlace.DEVICE_MODEL_ID
			ns["current_state"] = "on"
			if in_open:
				(ns["net_opts"] as Dictionary)["placed_outdoor"] = true
			gid = _create_bound_graph_node(main, prop_id, {"node_type": "appliance", "width": 150.0, "height": 96.0,
				"specs": ns, "label": str(ns["name"])})
		else:
			var it2: Dictionary = gmodel.call("get_item", gid)
			if str((it2.get("specs", {}) as Dictionary).get("bound_prop_id", "")) != prop_id:
				_create_bound_graph_node(main, prop_id, {"node_type": "appliance", "existing_item_id": gid,
					"specs": {}, "label": label})
			var sp2: Dictionary = ((gmodel.call("get_item", gid) as Dictionary).get("specs", {}) as Dictionary).duplicate(true)
			if probed:
				var no: Dictionary = (sp2.get("net_opts", {}) as Dictionary).duplicate(true)
				if bool(no.get("placed_outdoor", false)) != in_open:
					if in_open:
						no["placed_outdoor"] = true
					else:
						no.erase("placed_outdoor")
					sp2["net_opts"] = no
					gmodel.call("update_item", gid, {"specs": sp2})
		if gid != "":
			out.append(gid)
	if not out.is_empty() and str(rec.get("graph_item_id", "")) != str(out[0]):
		update_prop_record(main, prop_id, {"graph_item_id": str(out[0])}, false)
	route_netgear_cables(main)
	return out


## Every Ethernet / fiber wire between two placed network props drawn as a
## routed 3D cable; a cabinet's own patch leads stay schematic.
static func route_netgear_cables(main: Node) -> int:
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if gmodel == null:
		return 0
	var prop_of := func(iid: String) -> String:
		var it: Dictionary = gmodel.call("get_item", iid)
		var sp: Dictionary = it.get("specs", {}) as Dictionary
		var mid := str(sp.get("model_id", ""))
		if mid != NetPlace.DEVICE_MODEL_ID and mid != NetPlace.CABINET_MODEL_ID and str(sp.get("net_uid", "")) == "":
			return ""
		return str(sp.get("bound_prop_id", ""))
	var w := NetPlace.wires_to_route(gmodel.get("connections"), prop_of)
	var n := 0
	for cid in w["route"]:
		var c: Dictionary = gmodel.call("get_connection", str(cid))
		if not bool(c.get("visible_3d", false)):
			gmodel.call("update_connection", str(cid), {"visible_3d": true, "conduit_type": "ethernet"})
			n += 1
	for cid in w["patch"]:
		var c2: Dictionary = gmodel.call("get_connection", str(cid))
		if bool(c2.get("visible_3d", false)) or float(c2.get("net_length_m", 0.0)) != NetPlace.PATCH_M:
			gmodel.call("update_connection", str(cid), {"visible_3d": false, "net_length_m": NetPlace.PATCH_M})
	return n


## 1 when the prop stands in the open, 0 when a roof covers it, -1 when the
## node is not in the tree yet (the caller leaves the flag alone).
static func _netgear_outdoors(main: Node, prop_id: String) -> float:
	var node := PlacedPropRuntime.find_by_prop_id(main, prop_id) as Node3D
	if node == null or not node.is_inside_tree():
		return -1.0
	var ex: Array = []
	var body := node.get_node_or_null("PropBody") as CollisionObject3D
	if body != null:
		ex.append(body.get_rid())
	# The room's generated body is the shed mesh. A shed is not shelter — the
	# cabinet is what makes network gear weatherproof — so those bodies are
	# skipped. A house roof still counts.
	var props := node.get_parent()
	if props != null:
		for c in props.get_children():
			if not (c is PlacedProp):
				continue
			if str((c as PlacedProp).model_id) != SpaceRoomBuilder.MODEL_ID:
				continue
			var shed := c.get_node_or_null("PropBody") as CollisionObject3D
			if shed != null:
				ex.append(shed.get_rid())
	# Shelter is looked up by path so this file still compiles without it.
	const SHELTER_PATH := "res://core/shelter.gd"
	if not ResourceLoader.exists(SHELTER_PATH):
		return -1.0
	var probe: Dictionary = load(SHELTER_PATH).call("probe", node,
		node.global_position + Vector3(0.0, 1.0, 0.0), ex)
	return 0.0 if float(probe.get("covered", 0.0)) >= 0.5 else 1.0


## Every placed bank whose graph battery is wired to no controller gets its
## main cables now (a bank placed before any controller stood waiting).
static func _wire_waiting_banks(main: Node) -> void:
	var layer := _layer_for_main(main)
	if layer == null:
		return
	for r: Dictionary in layer.props:
		if str(r.get("model_id", "")) == BankBuilder.MODEL_ID and not str(r.get("graph_item_id", "")).is_empty():
			wire_bank_to_inverter(main, str(r.get("id", "")))


## A placed bank's main cables, routed in 3D: the + (red) and − (black)
## from the bank's graph battery to the nearest inverter / charge controller
## on the site (the controller's battery terminals). The conduit system routes
## and measures them; BatteryBankRuntime writes the measured length back as
## the bank's `main_routed_m`, so the cable sizing and drop use the real run.
## Does nothing when the battery is already wired to a controller, or the
## site has none. Returns the controller's id ("" when none was wired).
static func wire_bank_to_inverter(main: Node, prop_id: String) -> String:
	var rec := get_prop_record(main, prop_id)
	var gid := str(rec.get("graph_item_id", ""))
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if gid.is_empty() or gmodel == null:
		return ""
	var conns: Array = gmodel.get("connections")
	var items: Array = gmodel.get("items")
	var ctl_ids := {}
	for it: Dictionary in items:
		if str(it.get("type", "")) == "controller" and not bool(it.get("is_virtual", false)):
			ctl_ids[str(it["id"])] = it
	if ctl_ids.is_empty():
		return ""
	for c: Dictionary in conns:
		var a := str(c.get("source_item_id", ""))
		var b := str(c.get("target_item_id", ""))
		if (a == gid and ctl_ids.has(b)) or (b == gid and ctl_ids.has(a)):
			return ""
	# The nearest controller with a place in the world, else the first.
	var here := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	var best := ""
	var best_d := INF
	for cid in ctl_ids:
		var cit: Dictionary = ctl_ids[cid]
		var pid := str((cit.get("specs", {}) as Dictionary).get("bound_prop_id", cit.get("bound_prop_id", "")))
		var crec := get_prop_record(main, pid) if not pid.is_empty() else {}
		var dist := INF
		if not crec.is_empty():
			dist = here.distance_to(Vector2(float(crec.get("x", 0.0)), float(crec.get("z", 0.0))))
		elif bool(gmodel.call("item_has_3d_anchor", cit)):
			dist = 1e6  # in the world, but not as a placed prop: after the props
		else:
			dist = 1e9  # graph-only: the cables can't be routed in 3D
		if best.is_empty() or dist < best_d:
			best = str(cid)
			best_d = dist
	var mgr: Node = sgv.call("_get_conduit_manager") if sgv.has_method("_get_conduit_manager") else null
	for pole in [["positive", "batteryPositive", "battery_cable_pos"], ["negative", "batteryNegative", "battery_cable_neg"]]:
		var conn := {
			"scope_id": str(((gmodel.call("get_item", gid) as Dictionary)).get("scope_id", "root")),
			"polarity": pole[0], "source_item_id": best, "source_handle_id": pole[1],
			"target_item_id": gid, "target_handle_id": pole[0],
			"waypoints": [], "line_style": "bezier", "curve_tension": 1.0, "corner_radius": 28.0,
			"visible_3d": true, "conduit_type": pole[2], "bank_main": prop_id,
		}
		gmodel.call("add_connection", conn)
		# Built now even with the world's 3D wires off: the build is what
		# measures the run.
		if mgr != null and mgr.has_method("force_remesh"):
			mgr.call_deferred("force_remesh", str(conn.get("id", "")))
	return best


## The routed length (m) of a placed bank's main cables, -1 when they are not
## routed (the longer of the + and −).
static func bank_main_routed_m(main: Node, prop_id: String) -> float:
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if gmodel == null:
		return -1.0
	var best := -1.0
	for c: Dictionary in (gmodel.get("connections") as Array):
		if str(c.get("bank_main", "")) == prop_id:
			best = maxf(best, float(c.get("route_length_m", 0.0)))
	return best if best > 0.0 else -1.0


static func seed_tclab(main: Node, prop_id: String) -> String:
	if main == null or prop_id.is_empty():
		return ""
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return ""
	var mid := str(rec.get("model_id", ""))
	var spec: Dictionary = rec.get("tc_spec", {}) as Dictionary if rec.get("tc_spec") is Dictionary else {}
	if spec.is_empty():
		spec = TcBuilder.spec_for_model(mid)
		if spec.is_empty():
			return ""
		update_prop_record(main, prop_id, {"tc_spec": spec}, false)
	var gid := str(rec.get("graph_item_id", ""))
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if not gid.is_empty() and gmodel != null and not (gmodel.call("get_item", gid) as Dictionary).is_empty():
		_seed_tc_units(main, prop_id, spec, gid)
		return gid
	var preset := TcDesign.bound_preset(spec)
	if preset.is_empty():
		return ""
	var specs: Dictionary = (preset.get("specs", {}) as Dictionary).duplicate(true)
	specs["model_id"] = mid
	specs["name"] = str(spec.get("name", specs.get("name", "Assembly")))
	_stamp_tc_recipe(specs, spec)
	var node_id := _create_bound_graph_node(main, prop_id, {
		"node_type": str(preset.get("type", "processor")), "specs": specs,
		"width": float(preset.get("width", 150.0)), "height": float(preset.get("height", 140.0)),
		"label": str(preset.get("label", ""))})
	if not node_id.is_empty():
		update_prop_record(main, prop_id, {"graph_item_id": node_id}, false)
		_seed_tc_units(main, prop_id, spec, node_id)
	return node_id


## Phase 8: a chain's process units each get their own node beside the main
## one (a gas holder → a woodgas tank, a genset → a generator), all bound to
## the same prop, wired in flow order by the kind they carry (the reactor's
## woodgas → the holder → the genset). Idempotent per part
## (`graph_item_ids` on the record).
static func _seed_tc_units(main: Node, prop_id: String, spec: Dictionary, main_gid: String) -> void:
	var pb: Array = spec.get("part_binds", [])
	if pb.is_empty():
		return
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if gmodel == null:
		return
	var rec := get_prop_record(main, prop_id)
	var ids: Dictionary = (rec.get("graph_item_ids", {}) as Dictionary).duplicate()
	var d := TcDesign.solve(spec)
	var chain: Array = [main_gid]
	var made := false
	for e in pb:
		var pid := str(e[0])
		var have := str(ids.get(pid, ""))
		if not have.is_empty() and not (gmodel.call("get_item", have) as Dictionary).is_empty():
			chain.append(have)
			continue
		var node := TcDesign.unit_node(d, pid, str(e[1]))
		if node.is_empty():
			continue
		var nid := _create_bound_graph_node(main, prop_id, node)
		if nid.is_empty():
			continue
		ids[pid] = nid
		chain.append(nid)
		made = true
	if not made:
		return
	update_prop_record(main, prop_id, {"graph_item_ids": ids}, false)
	# Lay them out in a row after the main node and wire neighbours by kind.
	var m0: Dictionary = gmodel.call("get_item", main_gid)
	var x := float(m0.get("x", 0.0)) + float(m0.get("width", 150.0)) + 70.0
	for k in range(1, chain.size()):
		var it: Dictionary = gmodel.call("get_item", str(chain[k]))
		gmodel.call("update_item", str(chain[k]), {"x": x, "y": float(m0.get("y", 0.0))})
		x += float(it.get("width", 120.0)) + 70.0
	for k2 in range(chain.size() - 1):
		_wire_by_kind(gmodel, str(chain[k2]), str(chain[k2 + 1]))


## The first resource kind node a puts out that node b takes in, wired.
static func _wire_by_kind(gmodel: Object, a: String, b: String) -> void:
	var ia: Dictionary = gmodel.call("get_item", a)
	var ib: Dictionary = gmodel.call("get_item", b)
	if ia.is_empty() or ib.is_empty():
		return
	var outs := _io_handles(ia, false)
	var ins := _io_handles(ib, true)
	for o in outs:
		for i in ins:
			if ResourceKinds.normalize_kind(str(o[1])) == ResourceKinds.normalize_kind(str(i[1])):
				gmodel.call("add_connection", {"polarity": "resource", "resource_type": str(o[1]),
					"source_item_id": a, "source_handle_id": str(o[0]),
					"target_item_id": b, "target_handle_id": str(i[0])})
				return


## [[handle, kind]] of a node's resource ins or outs (a tank: input / output).
static func _io_handles(item: Dictionary, inputs: bool) -> Array:
	var sp: Dictionary = item.get("specs", {})
	if str(item.get("type", "")) == "resource":
		return [["input" if inputs else "output", str(sp.get("resource_kind", ""))]]
	var out: Array = []
	var arr: Array = sp.get("inputs" if inputs else "outputs", [])
	for i in arr.size():
		out.append(["%s_%d" % ["res_in" if inputs else "res_out", i], str((arr[i] as Dictionary).get("kind", ""))])
	return out


## A design's lab-run recipe (TC Process Lab → Use this run on the graph)
## onto its node's specs, with the rules the world can run as they are.
## Returns whether there was one.
static func _stamp_tc_recipe(specs: Dictionary, spec: Dictionary) -> bool:
	var proc: Dictionary = spec.get("process", {}) as Dictionary if spec.get("process") is Dictionary else {}
	var recipe: Dictionary = proc.get("recipe", {}) as Dictionary if proc.get("recipe") is Dictionary else {}
	if recipe.is_empty():
		return false
	TcProcSummary.apply_to_specs(specs, recipe)
	var wa := TcProcSummary.world_automations(proc.get("automations", []) as Array)
	var keep: Array = []
	for a in specs.get("graph_automations", []):
		if not str((a as Dictionary).get("id", "")).begins_with("tc_"):
			keep.append(a)
	keep.append_array(wa["world"])
	specs["graph_automations"] = keep
	specs["tc_lab_only_rules"] = wa["lab_only"]
	return true


## Re-stamp a placed assembly's node from its design's recipe. Returns the
## node's name ("" when there is no node or no recipe).
static func apply_tclab_recipe(main: Node, prop_id: String) -> String:
	var rec := get_prop_record(main, prop_id)
	if rec.is_empty():
		return ""
	var gid := str(rec.get("graph_item_id", ""))
	if gid.is_empty():
		gid = seed_tclab(main, prop_id)
		rec = get_prop_record(main, prop_id)
	var sgv := _system_graph_view(main)
	var gmodel: Variant = sgv.get("model") if sgv != null else null
	if gmodel == null or gid.is_empty():
		return ""
	var item: Dictionary = gmodel.call("get_item", gid)
	if item.is_empty():
		return ""
	var specs: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
	if not _stamp_tc_recipe(specs, rec.get("tc_spec", {}) as Dictionary):
		return ""
	gmodel.call("update_item", gid, {"specs": specs})
	return str(specs.get("name", "the reactor"))


## Remove the graph array a deleted toroid owned.
static func remove_toroid_graph(main: Node, prop_id: String) -> void:
	if main == null or prop_id.is_empty():
		return
	var sgv := _system_graph_view(main)
	if sgv != null and sgv.has_method("remove_imported_solar_array"):
		sgv.call("remove_imported_solar_array", toroid_array_tag(prop_id))


static func pvlab_array_tag(prop_id: String) -> String:
	return "pvlab_%s" % prop_id


## Push a placed designed solar array into the system graph: one compound
## per MPPT input with its strings of panels inside (GraphPvLabArrays),
## re-seeded in place on Apply so the wires outside survive. The plane is the
## modules' normal in world space (the prop's yaw, pitch and roll on a roof);
## a tracker carries its axis and limits instead. Packed = removed.
static func seed_pvlab_graph(main: Node, prop_id: String) -> bool:
	if main == null or prop_id.is_empty():
		return false
	var sgv := _system_graph_view(main)
	if sgv == null or not sgv.has_method("add_designed_solar_array"):
		return false
	var tag := pvlab_array_tag(prop_id)
	var rec := get_prop_record(main, prop_id)
	# One panel placed from the library: its panel node is the graph side
	# (bound by the place path); no designed array is made beside it.
	var bound := str(rec.get("graph_item_id", ""))
	var gm: Variant = sgv.get("model")
	if not bound.is_empty() and gm != null:
		var bit: Dictionary = gm.call("get_item", bound)
		if str(bit.get("type", "")) == "panel":
			return true
	var spec: Variant = rec.get("pvlab_spec")
	if not (spec is Dictionary) or bool(rec.get("packed", false)):
		sgv.call("remove_designed_solar_array", tag)
		return false
	var opts := pvlab_plane(main, rec)
	opts["prop_id"] = prop_id
	sgv.call("add_designed_solar_array", spec, tag, opts)
	return true


## A placed array's plane for the energy model: {tilt_deg, azimuth_deg} for a
## fixed one, {tracker, axis_az, gcr} for a tracker — from the built node's
## world basis when it is in the tree, else the record's yaw / pitch / roll.
static func pvlab_plane(main: Node, rec: Dictionary) -> Dictionary:
	var d := PvLabDesign.solve(rec.get("pvlab_spec", {}) as Dictionary)
	var lay: Dictionary = d["layout"]
	var basis := Basis.from_euler(Vector3(float(rec.get("pitch", 0.0)), float(rec.get("yaw", 0.0)),
		float(rec.get("roll", 0.0))))
	var prop := _find_prop_node(main, str(rec.get("id", "")))
	if prop is Node3D and (prop as Node3D).is_inside_tree():
		var stack: Array = [prop]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			if n is Node3D and n.has_meta("pvlab_spec"):
				basis = (n as Node3D).global_transform.basis.orthonormalized()
				break
			for c in n.get_children():
				stack.append(c)
	if str(lay["mount"]) == "tracker":
		var z := basis * Vector3(0, 0, 1)
		var axis_az := fposmod(rad_to_deg(atan2(z.x, -z.z)), 360.0) if Vector2(z.x, z.z).length() > 1e-5 else 180.0
		return {"tracker": (d["spec"]["tracker"] as Dictionary).duplicate(), "axis_az": axis_az,
			"gcr": float(lay["gcr"])}
	var n_local := Vector3.UP
	if not (lay["panels"] as Array).is_empty():
		n_local = ((lay["panels"] as Array)[0]["xf"] as Transform3D).basis * Vector3.UP
	var o := PvLabTracker.orientation_of(basis * n_local)
	return {"tilt_deg": float(o["tilt_deg"]), "azimuth_deg": float(o["azimuth_deg"])}


## Turn a placed "pv_array" rack into a designed array: its module from the
## graph array it is bound to (PvLabModule.from_graph_specs), its rows and
## tilt from the rack. The old graph array is replaced by the designed one's
## strings. Returns false when the prop is not a pv_array.
static func convert_pv_array_to_pvlab(main: Node, prop_id: String) -> bool:
	var rec := get_prop_record(main, prop_id)
	if str(rec.get("model_id", "")) != PvArrayBuilder.MODEL_ID:
		return false
	var pv := PvArrayBuilder.resolve_spec(rec.get("pv_array_spec", {}) as Dictionary)
	var gs := {"wmp": float(pv.get("wmp", 380.0)), "voc": float(pv.get("voc", 41.62)), "vmp": float(pv.get("vmp", 34.77)),
		"isc": float(pv.get("isc", 11.47)), "imp": float(pv.get("imp", 10.93)),
		"panel_w_m": float(pv["panel_w_m"]), "panel_h_m": float(pv["panel_h_m"]), "name": "Module"}
	var sgv := _system_graph_view(main)
	var gid := str(rec.get("graph_item_id", ""))
	if sgv != null and not gid.is_empty():
		var model: Variant = sgv.get("model")
		if model is GraphModel:
			var it := (model as GraphModel).get_item(gid)
			var sp: Dictionary = it.get("specs", {}) as Dictionary
			for k in ["wmp", "voc", "vmp", "isc", "imp", "voc_temp_coeff_pct", "pmax_temp_coeff_pct"]:
				if float(sp.get(k, 0.0)) != 0.0:
					gs[k] = float(sp[k])
			if not it.is_empty():
				(model as GraphModel).remove_item(gid)
	var spec := PvLabSpec.resolve({"name": "Solar array", "module": PvLabModule.from_graph_specs(gs),
		"array": {"mount": "ground", "rows": int(pv["rows"]), "cols": int(pv["cols"]), "stack": 1,
			"tilt_deg": float(pv["tilt_deg"]), "clearance_m": 0.5},
		"rack": {"material": "alu_rail_light"}})
	update_prop_record(main, prop_id, {"model_id": PvLabBuilder.MODEL_ID, "pvlab_spec": PvLabSpec.to_json_safe(spec),
		"pv_array_spec": null, "graph_item_id": null}, true)
	Callable(PlacedPropService, "seed_pvlab_graph").call_deferred(main, prop_id)
	return true


static func remove_pvlab_graph(main: Node, prop_id: String) -> void:
	if main == null or prop_id.is_empty():
		return
	var sgv := _system_graph_view(main)
	if sgv != null and sgv.has_method("remove_designed_solar_array"):
		sgv.call("remove_designed_solar_array", pvlab_array_tag(prop_id))


static func _system_graph_view(main: Node) -> Node:
	var sgv := ServiceLocator.graph()
	if sgv == null:
		sgv = main.find_child("SystemGraphView", true, false)
	return sgv


## Push a placed/moved prop's world position into any bound graph node so
## Site/Elevation views track the 3D twin (D: 2D↔3D position sync). Deferred so
## the prop's global_transform has propagated before we read it.
static func _notify_graph_prop_moved(main: Node, prop_id: String) -> void:
	if main == null or prop_id.is_empty():
		return
	var sgv := _system_graph_view(main)
	if sgv != null and sgv.has_method("sync_site_from_prop"):
		Callable(sgv, "sync_site_from_prop").call_deferred(prop_id)


static func _find_prop_node(main: Node, prop_id: String) -> Node:
	var parent := _props_parent(main)
	if parent == null:
		return null
	var root := parent.get_node_or_null("PlacedProps")
	if root == null:
		return null
	for child in root.get_children():
		if child is PlacedProp and str((child as PlacedProp).prop_id) == prop_id:
			return child
	return null


static func _trigger_starshade_graph_seed(main: Node, prep: Dictionary = {},
		prop_id: String = "") -> void:
	if main == null:
		return
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if StarShadeGraphSeeder.try_seed_from_main(main, loader, prop_id):
		_stamp_starshade_graph_item_on_prop(main, prop_id)
		return
	var solar: Dictionary = prep.get("solar", {}) as Dictionary
	var panel_count := int(solar.get("panelCount", 0))
	if panel_count <= 0:
		return
	var sgv := ServiceLocator.graph()
	if sgv == null:
		sgv = main.find_child("SystemGraphView", true, false)
	if sgv == null or not sgv.has_method("seed_starshade_system"):
		return
	var model: GraphModel = sgv.get("model") as GraphModel
	if model == null:
		return
	if bool(sgv.call("seed_starshade_system",
			panel_count, float(solar.get("panelWatts", 220.0)), "linkagelab_import")):
		if not prop_id.is_empty():
			StarShadeGraphSeeder.bind_starshade_prop(model, prop_id)
			_stamp_starshade_graph_item_on_prop(main, prop_id)
		if sgv.has_method("_sync_solar_ui_from_graph"):
			sgv.call("_sync_solar_ui_from_graph")
		if sgv.has_method("_schedule_graph_autosave"):
			sgv.call("_schedule_graph_autosave")


static func _stamp_starshade_graph_item_on_prop(main: Node, prop_id: String) -> void:
	if main == null or prop_id.is_empty():
		return
	var layer := _layer_for_main(main)
	if layer == null:
		return
	var sgv := ServiceLocator.graph()
	if sgv == null:
		sgv = main.find_child("SystemGraphView", true, false)
	if sgv == null:
		return
	var model: GraphModel = sgv.get("model") as GraphModel
	if model == null:
		return
	for item: Dictionary in model.items:
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		if str(specs.get("bound_prop_id", "")) == prop_id:
			layer.update_prop(prop_id, {"graph_item_id": str(item.get("id", ""))})
			_save_layer(main, layer)
			return


static func cancel_placement() -> void:
	# Ghost-based: nothing was ever written to the layer, so just discard it.
	_clear_placement()


# ==================== GHOST PREVIEW ====================

static func _build_ghost(main: Node, model_id: String) -> Node3D:
	var parent := _props_parent(main)
	if parent == null:
		return null
	var existing := parent.get_node_or_null("PlacementGhost")
	if existing != null:
		existing.free()
	var extras: Dictionary = {}
	if model_id == PalletRackBuilder.MODEL_ID:
		var rec_extra: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra.has("rack_spec"):
			extras["rack_spec"] = rec_extra["rack_spec"]
		elif _placement_prep.has("rack_spec"):
			extras["rack_spec"] = _placement_prep["rack_spec"]
	elif model_id == LinkageStructureBuilder.MODEL_ID:
		var rec_extra3: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra3.has("linkage_spec"):
			extras["linkage_spec"] = rec_extra3["linkage_spec"]
		elif _placement_prep.has("linkage_spec"):
			extras["linkage_spec"] = _placement_prep["linkage_spec"]
	elif model_id == ScadPartBuilder.MODEL_ID:
		var rec_extra_scad: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra_scad.has("scad_spec"):
			extras["scad_spec"] = rec_extra_scad["scad_spec"]
		elif _placement_prep.has("scad_spec"):
			extras["scad_spec"] = _placement_prep["scad_spec"]
	elif model_id == GrowBed.MODEL_ID:
		var rec_extra2: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra2.has("grow_bed_spec"):
			extras["grow_bed_spec"] = rec_extra2["grow_bed_spec"]
		elif rec_extra2.has("plant_abs_h"):
			extras["grow_bed_spec"] = {"plant_abs_h": rec_extra2["plant_abs_h"]}
	elif model_id == VineTrellis.MODEL_ID:
		var rec_extra_vt: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra_vt.has("trellis_spec"):
			extras["trellis_spec"] = rec_extra_vt["trellis_spec"]
	elif model_id == FlatpackBuilder.MODEL_ID:
		var rec_extra_fp: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra_fp.has("flatpack_spec"):
			extras["flatpack_spec"] = rec_extra_fp["flatpack_spec"]
	elif model_id == HomeFurniture.MODEL_ID:
		var rec_extra_hf: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra_hf.has(HomeFurniture.KEY):
			extras[HomeFurniture.KEY] = rec_extra_hf[HomeFurniture.KEY]
	elif model_id == IntermodalUnitBuilder.MODEL_ID:
		var rec_extra_iu: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra_iu.has("intermodal_spec"):
			extras["intermodal_spec"] = rec_extra_iu["intermodal_spec"]
	elif model_id == DomeLabBuilder.MODEL_ID:
		var rec_extra_dl: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra_dl.has("domelab_spec"):
			extras["domelab_spec"] = rec_extra_dl["domelab_spec"]
		extras["ghost_highlight"] = true
	elif model_id == PvLabBuilder.MODEL_ID:
		var rec_extra_pl: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra_pl.has("pvlab_spec"):
			extras["pvlab_spec"] = rec_extra_pl["pvlab_spec"]
		extras["ghost_highlight"] = true
	elif model_id == ToroidLabBuilder.MODEL_ID:
		var rec_extra_tl: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra_tl.has("toroid_spec"):
			extras["toroid_spec"] = rec_extra_tl["toroid_spec"]
		extras["ghost_highlight"] = true
	elif model_id == GantryLabBuilder.MODEL_ID:
		var rec_extra_gl: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra_gl.has("gantry_spec"):
			extras["gantry_spec"] = rec_extra_gl["gantry_spec"]
		extras["ghost_highlight"] = true
	elif VehicleBuilder.handles(model_id):
		var rec_extra_vl: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra_vl.has("vehicle_spec"):
			extras["vehicle_spec"] = rec_extra_vl["vehicle_spec"]
	elif model_id == PvArrayBuilder.MODEL_ID:
		var rec_extra_pv: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra_pv.has("pv_array_spec"):
			extras["pv_array_spec"] = rec_extra_pv["pv_array_spec"]
		elif _placement_prep.has("pv_array_spec"):
			extras["pv_array_spec"] = _placement_prep["pv_array_spec"]
	elif model_id == ModelCatalog.GENERIC_BOX_ID:
		var rec_extra4: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
		if rec_extra4.has("box_spec"):
			extras["box_spec"] = rec_extra4["box_spec"]
		elif _placement_prep.has("box_spec"):
			extras["box_spec"] = _placement_prep["box_spec"]
	elif model_id == GeodesicDomeBuilder.MODEL_ID:
		var dome_spec: Dictionary = {}
		if _placement_prep.has("dome_spec"):
			dome_spec = (_placement_prep["dome_spec"] as Dictionary).duplicate(true)
		else:
			var rec_extra5: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
			if rec_extra5.has("dome_spec"):
				dome_spec = (rec_extra5["dome_spec"] as Dictionary).duplicate(true)
		if dome_spec.is_empty():
			dome_spec = {"radius_m": DomeParts.TARGET_RADIUS_M, "ghost_highlight": true}
		else:
			dome_spec["ghost_highlight"] = bool(dome_spec.get("ghost_highlight", true))
		extras["dome_spec"] = dome_spec
	elif model_id == MudBuildingStructureBuilder.MODEL_ID:
		var mud_spec: Dictionary = {}
		if _placement_prep.has("mud_spec"):
			mud_spec = (_placement_prep["mud_spec"] as Dictionary).duplicate(true)
		else:
			var rec_extra6: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
			if rec_extra6.has("mud_spec"):
				mud_spec = (rec_extra6["mud_spec"] as Dictionary).duplicate(true)
		mud_spec["ghost_highlight"] = true
		extras["mud_spec"] = mud_spec
	# Designed machines carry their design in the record extras; the ghost
	# must build THAT design, not the builder's default (a concentrator's
	# ghost was always the default dish).
	var rec_extra_d: Dictionary = _placement_prep.get("record_extra", {}) as Dictionary
	for dk in ["display_spec", "net_device_spec", "net_cabinet_spec", "battery_bank_spec", "controller_spec", "csplab_spec", "windlab_spec", "pelton_spec", "tc_spec", "esp_spec", "farmbot_spec", "earthship_spec", "building_spec", "greenhouse_spec", "light_rack_spec", "grow_bed_spec", "trellis_spec", "space_spec", "kitchen_spec", "shower_spec", "toilet_spec"]:
		if rec_extra_d.has(dk) and not extras.has(dk):
			extras[dk] = rec_extra_d[dk]
	var model := ModelCatalog.instantiate(model_id, extras)
	if model == null:
		return null
	var ghost := Node3D.new()
	ghost.name = "PlacementGhost"
	parent.add_child(ghost)
	ghost.add_child(model)
	model.name = "GhostModel"
	ghost.scale = Vector3.ONE * ModelCatalog.resolved_scale(model_id, 1.0)
	# Some models (e.g. the CSP trough) declare a fixed yaw that aligns their
	# mesh axes to world cardinals; apply it to the ghost too so the preview
	# already shows the same orientation PlacedPropRuntime will force on
	# confirm — otherwise the model visibly snaps/rotates the instant it's placed.
	var forced_yaw := ModelCatalog.forced_yaw_deg(model_id)
	if absf(forced_yaw) > 0.0001:
		model.rotation.y = deg_to_rad(forced_yaw)
	_disable_node_physics(model)
	_apply_ghost_tint_to(ghost, GHOST_VALID_COLOR)
	ghost.visible = false
	return ghost


static func _set_ghost_tint(valid: bool) -> void:
	if not is_instance_valid(_ghost_node):
		return
	_apply_ghost_tint_to(_ghost_node, GHOST_VALID_COLOR if valid else GHOST_INVALID_COLOR)


static func _apply_ghost_tint_to(ghost: Node3D, color: Color) -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = color
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	for node in ghost.find_children("*", "MeshInstance3D", true, false):
		(node as MeshInstance3D).material_override = mat
	# Procedural MultiMesh models (linkage structures) tint the same way.
	for node in ghost.find_children("*", "MultiMeshInstance3D", true, false):
		(node as MultiMeshInstance3D).material_override = mat


static func _disable_node_physics(model: Node3D) -> void:
	for node in model.find_children("*", "CollisionObject3D", true, false):
		var co := node as CollisionObject3D
		co.collision_layer = 0
		co.collision_mask = 0


static func _destroy_ghost() -> void:
	if is_instance_valid(_ghost_node):
		_ghost_node.queue_free()
	_ghost_node = null
	_ghost_model_id = ""
	_ghost_valid = false
	_ghost_ground_y = 0.0


static func _player_camera(main: Node) -> Camera3D:
	if main == null:
		return null
	var player := main.get_node_or_null("Player")
	if player == null:
		return null
	return player.get_node_or_null("CameraArm/Camera3D") as Camera3D


static func _clear_placement() -> void:
	_destroy_ghost()
	_ghost_yaw_deg = 0.0
	_ghost_base_yaw_deg = 0.0
	_ghost_aim = {}
	_pv_aim = {}
	_pv_mount_base = ""
	if _ghost_guides != null and is_instance_valid(_ghost_guides):
		_ghost_guides.queue_free()
	_ghost_guides = null
	_placement_active = false
	_placement_prop_id = ""
	_placement_main = null
	_placement_prep = {}


static func _layer_for_main(main: Node) -> PlacedPropLayer:
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader != null and loader.get("_placed_prop_layer") != null:
		return loader.get("_placed_prop_layer") as PlacedPropLayer
	# Prefer the map lat/lon file when a TerrainLoader exists but has not
	# attached its layer yet — NEVER invent an empty scene-keyed layer that
	# _save_layer would then write over placed_props_<lat>_<lon>.json.
	if loader != null and "_lat" in loader and "_lon" in loader:
		var lat := float(loader.get("_lat"))
		var lon := float(loader.get("_lon"))
		if not (is_nan(lat) or is_nan(lon)):
			var map_layer := PlacedPropLayer.create_empty()
			map_layer.load_for_map(lat, lon)
			loader.set("_placed_prop_layer", map_layer)
			return map_layer
	var key := _layer_key(main)
	# Cache by the RESOLVED file, not the scene key: two worlds on the same
	# built-in scene share a key but not a file, and this cache is static (it
	# survives change_scene_to_file).
	var cache_key := WorldPaths.scene_file("placed_props", key)
	if _scene_layers.has(cache_key):
		return _scene_layers[cache_key] as PlacedPropLayer
	var layer := PlacedPropLayer.create_empty()
	layer.load_for_scene(key)
	_scene_layers[cache_key] = layer
	return layer


## If in-memory props look like a wholesale replacement of the on-disk set
## (zero shared ids — e.g. Site-twin bootstrap on an empty layer), union the
## disk props back in. Normal edits/deletes share ids with disk and are left
## alone so intentional removes still persist.
static func _merge_disk_props_if_disjoint(layer: PlacedPropLayer, lat: float, lon: float) -> void:
	if layer == null or is_nan(lat) or is_nan(lon):
		return
	# The file is still the one we last wrote (same modified time): its ids are
	# known without reading and parsing it again. Only an overlap of zero needs
	# the props themselves, and then it is read as before.
	var path := WorldPaths.site_file("placed_props", lat, lon)
	var w: Variant = _written.get(path)
	if w is Dictionary and FileAccess.file_exists(path) \
			and FileAccess.get_modified_time(path) == int((w as Dictionary)["mtime"]):
		var ids: Dictionary = (w as Dictionary)["ids"]
		if ids.is_empty():
			return
		for item in layer.props:
			if item is Dictionary and ids.has(str((item as Dictionary).get("id", ""))):
				return
	var disk := PlacedPropLayer.create_empty()
	if not disk.load_for_map(lat, lon) or disk.props.is_empty():
		return
	var mem_ids: Dictionary = {}
	for item in layer.props:
		if item is Dictionary:
			var mid := str((item as Dictionary).get("id", ""))
			if not mid.is_empty():
				mem_ids[mid] = true
	var overlap := 0
	for item2 in disk.props:
		if not (item2 is Dictionary):
			continue
		var did := str((item2 as Dictionary).get("id", ""))
		if not did.is_empty() and mem_ids.has(did):
			overlap += 1
	if overlap > 0:
		return
	for item3 in disk.props:
		if item3 is Dictionary:
			layer.props.append(item3)


## What this process last wrote to each props file: {path: {mtime, ids}}.
## Lets the disjoint-wipe guard skip re-reading a file nobody else changed.
static var _written: Dictionary = {}

## Batched saves: between begin_batch() and the matching end_batch() a save
## only marks its layer; end_batch writes each marked layer once. A deploy
## changing forty props wrote (and re-read) the whole props file forty times.
static var _batch_depth := 0
static var _batch_pending: Array = []   # [[main, layer]]


static func begin_batch() -> void:
	_batch_depth += 1


static func end_batch() -> void:
	_batch_depth = maxi(_batch_depth - 1, 0)
	if _batch_depth > 0:
		return
	var pending := _batch_pending
	_batch_pending = []
	for pair in pending:
		var m: Node = pair[0]
		if is_instance_valid(m):
			_save_layer(m, pair[1] as PlacedPropLayer)


static func _save_layer(main: Node, layer: PlacedPropLayer) -> void:
	if _batch_depth > 0:
		for pair in _batch_pending:
			if is_same(pair[1], layer):
				return
		_batch_pending.append([main, layer])
		return
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader != null and "_lat" in loader and "_lon" in loader:
		var lat := float(loader.get("_lat"))
		var lon := float(loader.get("_lon"))
		# Fresh/no-cache: memory starts empty — always merge disk first.
		if bool(loader.get("_user_overlays_ephemeral")):
			_merge_disk_props_if_disjoint(layer, lat, lon)
			# Also pull disk when memory is empty but ids aren't "disjoint"
			# in the overlap sense (both empty overlap=0 already handled).
			if layer.props.is_empty():
				var disk := PlacedPropLayer.create_empty()
				if disk.load_for_map(lat, lon):
					layer.props = disk.props
			if loader.get("_user_overlays_ephemeral") != null:
				loader.set("_user_overlays_ephemeral", false)
		else:
			# Guard against Site-twin / fallback-layer wipes (disjoint sets).
			_merge_disk_props_if_disjoint(layer, lat, lon)
		var path := WorldPaths.site_file("placed_props", lat, lon)
		if not layer.save(lat, lon):
			# Not written: what is on disk is not what memory holds.
			_written.erase(path)
			return
		var ids: Dictionary = {}
		for item in layer.props:
			if item is Dictionary:
				var pid := str((item as Dictionary).get("id", ""))
				if not pid.is_empty():
					ids[pid] = true
		_written[path] = {"mtime": FileAccess.get_modified_time(path), "ids": ids}
		return
	layer.save_for_scene(_layer_key(main))


static func _rebuild_scene_props(main: Node, layer: PlacedPropLayer) -> void:
	var parent := _props_parent(main)
	if parent == null:
		return
	var gy_fn := TerrainSurfaceQuery.ground_y_callable(main)
	PlacedPropRuntime.rebuild(parent, layer, gy_fn)


## Reposition just the ONE moved prop's live scene node instead of freeing and
## rebuilding every placed prop. Two reasons: (1) cost — a Site Plan drag can
## fire this every frame-ish, and a full free+rebuild of every prop for a
## single XZ change is wasteful; (2) correctness — Godot's node delete queue
## (queue_free) and its deferred-call queue (call_deferred) are DIFFERENT
## queues with no guaranteed relative flush order. _notify_graph_prop_moved
## schedules a call_deferred read of this prop's world position (to sync the
## 2D graph node); with a full rebuild, that deferred read could run BEFORE
## the old (stale, pre-move) node instance was actually freed, find it first
## in props_parent's children, and write the OLD position back onto the graph
## node — the 2D node "snapping back" right after a correct 3D move. Updating
## the existing node in place has no such race: there is only ever one node.
static func _reposition_scene_prop(main: Node, layer: PlacedPropLayer, prop_id: String) -> void:
	var rec := layer.find_by_id(prop_id)
	if rec.is_empty():
		return
	var gy_fn := TerrainSurfaceQuery.ground_y_callable(main)
	var prop := PlacedPropRuntime.find_by_prop_id(main, prop_id)
	if prop != null and is_instance_valid(prop):
		PlacedPropRuntime.apply_record_to_prop(prop, rec, gy_fn)
		return
	# No live node yet (e.g. moved before the scene finished attaching) — spawn it.
	var parent := _props_parent(main)
	if parent != null:
		PlacedPropRuntime.add_one(parent, rec, gy_fn)


## --- multiplayer: one record at a time ---------------------------------------
## The shared-design sync applies props as single-record ops (MpChangeSet):
## upsert = this exact record, remove = this id. A pose-only change slides the
## live node there (it is the same object, still in place); anything else
## respawns that ONE node. Returns true when the record is an OSM building
## replacement, which only a full rebuild re-attaches (mp_finish).

## Every record on the layer (live dicts — duplicate before keeping).
static func mp_records(main: Node) -> Array:
	var layer := _layer_for_main(main)
	return layer.props if layer != null else []


static func mp_upsert_record(main: Node, rec: Dictionary, glide_s: float = 0.25) -> bool:
	if main == null or rec.is_empty():
		return false
	var layer := _layer_for_main(main)
	if layer == null:
		return false
	var id := str(rec.get("id", ""))
	if id.is_empty():
		return false
	var live := layer.find_by_id(id)
	var pose_only := false
	PlacedPropHosts.invalidate()
	if live.is_empty():
		layer.props.append(rec.duplicate(true))
	else:
		pose_only = MpChangeSet.is_pose_only(live, rec)
		live.clear()
		live.merge(rec.duplicate(true))
	if str(rec.get("type", "")) == "osm":
		return true
	var node := PlacedPropRuntime.find_by_prop_id(main, id)
	if pose_only and node != null and is_instance_valid(node) and node.is_inside_tree():
		var from := node.global_position
		_reposition_scene_prop(main, layer, id)
		var to := node.global_position
		if glide_s > 0.0 and from.distance_to(to) > 0.05:
			node.global_position = from
			var tw := node.create_tween()
			tw.tween_property(node, "global_position", to, glide_s) \
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		return false
	_mp_free_node(main, id)
	var parent := _props_parent(main)
	if parent != null:
		PlacedPropRuntime.add_one(parent, layer.find_by_id(id), TerrainSurfaceQuery.ground_y_callable(main))
	return false


static func mp_remove_record(main: Node, prop_id: String) -> bool:
	var layer := _layer_for_main(main)
	if layer == null or prop_id.is_empty():
		return false
	var rec := layer.find_by_id(prop_id)
	if rec.is_empty():
		return false
	var osm := str(rec.get("type", "")) == "osm"
	layer.remove_prop(prop_id)
	_mp_free_node(main, prop_id)
	return osm


## The whole layer at once (a guest receiving the host's world on join).
static func mp_replace_all(main: Node, props: Array) -> void:
	var layer := _layer_for_main(main)
	if layer == null:
		return
	layer.props = props.duplicate(true)
	mp_finish(main, true)


## Persist once after a batch of ops; `full` re-attaches buildings and
## rebuilds every prop (an OSM replacement was touched).
static func mp_finish(main: Node, full: bool) -> void:
	var layer := _layer_for_main(main)
	if layer == null:
		return
	_save_layer(main, layer)
	if not full:
		return
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader != null and loader.has_method("_rebuild_placed_props"):
		if loader.has_method("_attach_buildings"):
			loader.call("_attach_buildings")
		loader.call("_rebuild_placed_props")
	else:
		_rebuild_scene_props(main, layer)


static func _mp_free_node(main: Node, prop_id: String) -> void:
	var node := PlacedPropRuntime.find_by_prop_id(main, prop_id)
	if node == null or not is_instance_valid(node):
		return
	# Drop crosshair / grab references first — the next `is PlacedProp` test on
	# a freed node is a runtime error (the loader's full rebuild does the same).
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader != null and loader.has_method("_clear_placed_prop_focus"):
		loader.call("_clear_placed_prop_focus")
	node.get_parent().remove_child(node)
	node.queue_free()


static func _notify_mp_props_edited() -> void:
	# Soft lookup — keeps this class compilable in headless --script selftests
	# that pull PlacedPropService via ConduitManager without MP autoloads.
	var loop := Engine.get_main_loop()
	if not (loop is SceneTree):
		return
	var mp: Node = (loop as SceneTree).root.get_node_or_null("/root/MultiplayerSession")
	if mp == null or not mp.has_method("notify_props_edited"):
		return
	if mp.has_method("is_active") and not bool(mp.call("is_active")):
		return
	mp.call("notify_props_edited")


## Where placed props hang: the Terrain node, or Main on a scene with no
## TerrainLoader. Null while a generated map is still loading: its ground is not
## built yet, so anything drawn now would stand hundreds of metres up, and the
## loader builds every prop from the records once it is.
static func _props_parent(main: Node) -> Node3D:
	var terrain := main.get_node_or_null("Terrain") as Node3D
	if terrain != null:
		return terrain
	if TerrainSurfaceQuery.find_terrain_loader(main) != null:
		return null
	return main as Node3D


static func _layer_key(main: Node) -> String:
	if main == null:
		return "unknown"
	return main.scene_file_path if not main.scene_file_path.is_empty() else main.name



# ---------------------------------------------------------------------------
# Solar grid snap for placed racks (PvGridSnap)
# ---------------------------------------------------------------------------

## The array (controller) key of the graph node a placement will bind to.
static func _placement_graph_key(main: Node) -> String:
	var gid := str((_placement_prep.get("graph_link", {}) as Dictionary).get("existing_item_id", ""))
	if gid.is_empty():
		gid = str((_placement_prep.get("record_extra", {}) as Dictionary).get("graph_item_id", ""))
	return pv_array_key(main, gid)


## The controller a graph array feeds ("" if none / no graph).
static func pv_array_key(main: Node, graph_item_id: String) -> String:
	if graph_item_id.is_empty():
		return ""
	var sgv := _system_graph_view(main)
	if sgv == null:
		return ""
	var model: Variant = sgv.get("model")
	if not (model is GraphModel):
		return ""
	return str(GraphPvWiring.array_keys(model as GraphModel, "root").get(graph_item_id, ""))


## Every placed solar rack as a PvGridSnap rect (except `exclude_id`).
static func pv_rack_rects(main: Node, exclude_id: String = "") -> Array:
	var out: Array = []
	var layer := _layer_for_main(main)
	if layer == null:
		return out
	for rec in layer.props:
		var r: Dictionary = rec
		if str(r.get("model_id", "")) != PvArrayBuilder.MODEL_ID:
			continue
		var pid := str(r.get("id", ""))
		if pid == exclude_id:
			continue
		out.append(PvGridSnap.rect_for_pv_spec(r.get("pv_array_spec", {}),
			float(r.get("x", 0.0)), float(r.get("z", 0.0)), float(r.get("yaw", 0.0)),
			pid, pv_array_key(main, str(r.get("graph_item_id", "")))))
	return out


## Snap a rack (spec at x, z, yaw) against the placed racks. Alt bypasses.
static func pv_snap(main: Node, spec: Dictionary, x: float, z: float, yaw_deg: float,
		exclude_id: String = "", key: String = "") -> Dictionary:
	var none := {"snapped": false, "x": x, "z": z, "yaw": yaw_deg, "guides": []}
	if not PvGridSnap.enabled() or Input.is_key_pressed(KEY_ALT):
		return none
	var moving := PvGridSnap.rect_for_pv_spec(spec, x, z, yaw_deg, exclude_id, key)
	var lat := float(main.get("latitude")) if main.get("latitude") != null else NAN
	return PvGridSnap.snap(moving, pv_rack_rects(main, exclude_id), PvGridSnap.world_opts(lat))


## Amber guide lines on the ground for a snap result (world xz segments),
## drawn into `mi` (made under `parent` when null). Hidden when not snapped.
static func draw_snap_guides(mi: MeshInstance3D, parent: Node, main: Node, res: Dictionary) -> MeshInstance3D:
	if parent == null:
		return mi
	if mi == null or not is_instance_valid(mi):
		mi = MeshInstance3D.new()
		mi.name = "PvSnapGuides"
		mi.top_level = true
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(UITheme.C_AMBER, 0.95)
		mat.no_depth_test = true
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mi.material_override = mat
		mi.mesh = ImmediateMesh.new()
		parent.add_child(mi)
	var im := mi.mesh as ImmediateMesh
	im.clear_surfaces()
	var guides: Array = res.get("guides", [])
	mi.visible = bool(res.get("snapped", false)) and not guides.is_empty()
	if not mi.visible:
		return mi
	mi.global_transform = Transform3D.IDENTITY
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for g in guides:
		var a: Vector2 = g[0]
		var b: Vector2 = g[1]
		var n := maxi(2, int(a.distance_to(b) / 0.5))
		for i in n:
			var p0 := a.lerp(b, float(i) / float(n))
			var p1 := a.lerp(b, float(i + 1) / float(n))
			im.surface_add_vertex(Vector3(p0.x, TerrainSurfaceQuery.ground_height_at(main, p0.x, p0.y) + 0.06, p0.y))
			im.surface_add_vertex(Vector3(p1.x, TerrainSurfaceQuery.ground_height_at(main, p1.x, p1.y) + 0.06, p1.y))
	im.surface_end()
	return mi


## "Line up this array": every rack feeding the same controller as `prop_id`
## goes into a grid anchored on `prop_id` (which keeps its place and yaw).
## Returns how many racks moved.
static func line_up_pv_array(main: Node, prop_id: String) -> int:
	var anchor_rec := get_prop_record(main, prop_id)
	if anchor_rec.is_empty():
		return 0
	var key := pv_array_key(main, str(anchor_rec.get("graph_item_id", "")))
	var anchor := PvGridSnap.rect_for_pv_spec(anchor_rec.get("pv_array_spec", {}),
		float(anchor_rec.get("x", 0.0)), float(anchor_rec.get("z", 0.0)),
		float(anchor_rec.get("yaw", 0.0)), prop_id, key)
	var members: Array = []
	for r in pv_rack_rects(main, prop_id):
		var rd: Dictionary = r
		if not key.is_empty() and str(rd.get("key", "")) == key:
			members.append(rd)
	if members.is_empty():
		return 0
	var lat := float(main.get("latitude")) if main.get("latitude") != null else NAN
	var lay := PvGridSnap.grid_layout(anchor, members, PvGridSnap.world_opts(lat))
	var moved := 0
	for pid in lay:
		if str(pid) == prop_id:
			continue
		var t: Dictionary = lay[pid]
		update_prop_record(main, str(pid), {"x": float(t["x"]), "z": float(t["z"]),
			"yaw": float(t["yaw"])}, true)
		moved += 1
	return moved
