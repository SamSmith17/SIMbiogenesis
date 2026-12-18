class_name PlacedPropRuntime
extends RefCounted

## Builds PlacedProp nodes under Terrain/PlacedProps.


static func ensure_root(terrain: Node3D) -> Node3D:
	var root := terrain.get_node_or_null("PlacedProps") as Node3D
	if root == null:
		root = Node3D.new()
		root.name = "PlacedProps"
		terrain.add_child(root)
	return root


static func rebuild(terrain: Node3D, layer: PlacedPropLayer,
		ground_y_at: Callable) -> void:
	if terrain == null or layer == null:
		return
	var root := ensure_root(terrain)
	_clear_children(root)
	for item in layer.props:
		if not (item is Dictionary):
			continue
		var prop := _build_prop(item as Dictionary, ground_y_at)
		if prop != null:
			root.add_child(prop)


static func reground(terrain: Node3D, layer: PlacedPropLayer,
		ground_y_at: Callable) -> void:
	rebuild(terrain, layer, ground_y_at)


## Spawn a single prop node from one record without disturbing existing props.
## Used by the ghost-placement commit so confirming a placement doesn't free and
## rebuild every other prop in the scene.
static func add_one(terrain: Node3D, rec: Dictionary,
		ground_y_at: Callable) -> PlacedProp:
	if terrain == null or rec.is_empty():
		return null
	var root := ensure_root(terrain)
	var prop := _build_prop(rec, ground_y_at)
	if prop != null:
		root.add_child(prop)
	return prop


static func find_by_prop_id(main: Node, prop_id: String) -> PlacedProp:
	if main == null or prop_id.is_empty():
		return null
	# Same parent rule as PlacedPropService._props_parent: under Terrain on a
	# generated map, under Main on the built-in scenes (which have no Terrain —
	# returning null there made every move spawn a DUPLICATE node).
	var terrain := main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		terrain = main as Node3D
	if terrain == null:
		return null
	var root := terrain.get_node_or_null("PlacedProps")
	if root == null:
		return null
	# id -> node, re-validated on every hit (freed, moved, or a rebuilt prop
	# with the same id). A miss rebuilds the whole index in one pass, at most
	# once a frame: cargo followers and the forklift ask for every crate every
	# frame, and a scan of every placed prop each was the cost.
	var hit: Variant = _node_index.get(prop_id)
	if hit != null and is_instance_valid(hit) and (hit as Node).get_parent() == root \
			and str((hit as PlacedProp).prop_id) == prop_id:
		return hit as PlacedProp
	var f := Engine.get_process_frames()
	if f == _node_index_frame and _node_index_root == root:
		# Rebuilt this frame already: a prop added since is found by a plain
		# scan (the old way), without rebuilding again.
		for child in root.get_children():
			if child is PlacedProp and str((child as PlacedProp).prop_id) == prop_id \
					and not child.is_queued_for_deletion():
				_node_index[prop_id] = child
				return child as PlacedProp
		return null
	_node_index_frame = f
	_node_index_root = root
	_node_index = {}
	for child in root.get_children():
		if child is PlacedProp and not child.is_queued_for_deletion():
			_node_index[str((child as PlacedProp).prop_id)] = child
	hit = _node_index.get(prop_id)
	return hit as PlacedProp if hit != null else null


## The ground with no structure earthworks (TerrainLoader sets it). A
## structure that shapes the terrain round itself (record key `earthworks`)
## seats on THIS, at its grade minus its sink, never on the live ground —
## its own opening reads as the floor and would pull it down into itself.
static var earthworks_grade_fn: Callable = Callable()


## Where a record's model y = 0 sits when it carries earthworks (NAN when it
## does not, or no grade source is bound).
static func earthworks_y0(rec: Dictionary) -> float:
	if not StructureEarthworks.is_on(rec) or bool(rec.get("packed", false)) \
			or not earthworks_grade_fn.is_valid():
		return NAN
	var e := StructureEarthworks.spec_for_record(rec)
	var g := float(earthworks_grade_fn.call(float(rec.get("x", 0.0)), float(rec.get("z", 0.0))))
	return g - float(e.get("sink_m", 0.0)) + float(rec.get("y_offset", 0.0))


static var _node_index: Dictionary = {}
static var _node_index_frame := -1
static var _node_index_root: Node = null


static func _build_prop(rec: Dictionary, ground_y_at: Callable) -> PlacedProp:
	var model_id := str(rec.get("model_id", ""))
	if model_id.is_empty():
		return null
	# PACKED state (PACKING_PLAN.md Phase 5): render the honest packed form
	# instead of the deployed model. Non-packable records fall through and
	# deploy normally (the flag is meaningless for them).
	# A packed record with a build_state is UNDER CONSTRUCTION (Site Projects
	# / the site deployment schedule): the record stays packed:true the whole
	# time — the finishing phase's unpack effect is what deploys it.
	var bs0: Variant = rec.get("build_state")
	var constructing := bs0 is Dictionary and not (bs0 as Dictionary).is_empty()
	# The site deployment schedule's crew builds EVERY structure piece by
	# piece on the shared build site (PalletRackBuildSite over
	# StructureUnits), a linkage frame included; the coarse ghost reveal is
	# only the Site Projects / Lab path's now.
	var run0: Variant = rec.get("build_run")
	var scheduled := run0 is Dictionary and PalletRackBuildSite.is_schedule_run(run0 as Dictionary)
	if bool(rec.get("packed", false)):
		# A linkage renders its own ghost frame growing part by part beside
		# the crate.
		if constructing and rec.get("linkage_spec") is Dictionary and not scheduled:
			return _build_construction_prop(rec, bs0 as Dictionary, ground_y_at)
		var pspec := packed_spec_for_record(rec)
		# Anything else under construction falls through to its REAL model,
		# drawn as a ghost that firms with the crew's phases (the generic
		# branch below), the kit crate standing beside it; a pallet rack's
		# labour-mode build site then stages its units off that model.
		if not pspec.is_empty() and not constructing:
			return _build_packed_prop(rec, pspec, ground_y_at)
	var extras := model_extras(rec)
	var model := ModelCatalog.instantiate(model_id, extras)
	if model == null:
		return null
	if model is GrowBed:
		(model as GrowBed).configure_from_record(rec)
	elif model is VineTrellis:
		(model as VineTrellis).configure_from_record(rec)
	var prop := PlacedProp.new()
	prop.name = "PlacedProp_%s" % str(rec.get("id", "unknown"))
	prop.prop_id = str(rec.get("id", ""))
	prop.model_id = model_id
	prop.is_osm_replacement = str(rec.get("type", "")) == "osm"
	prop.building_idx = int(rec.get("building_idx", -1))
	if ModelCatalog.is_starshade_model(model_id):
		prop.prompt = "Edit StarShade (Interact)"
	elif model_id == LinkageStructureBuilder.MODEL_ID:
		prop.prompt = "Deploy structure (Interact) / Edit (click)"
	elif model_id == PalletRackBuilder.MODEL_ID:
		prop.prompt = "Edit prop (click) / Move (drag)"
	elif model_id == FlatpackBuilder.MODEL_ID or model_id == HomeFurniture.MODEL_ID:
		prop.prompt = "Edit furniture (click) / Move (drag)"
	elif model_id == DomeLabBuilder.MODEL_ID:
		prop.prompt = "Edit dome (click) / Move (drag)"
	elif model_id == ToroidLabBuilder.MODEL_ID:
		prop.prompt = "Edit toroid (click) / Move (drag)"
	elif model_id == PvLabBuilder.MODEL_ID:
		prop.prompt = "Edit solar array (click) / Move (drag)"
	elif model_id == GantryLabBuilder.MODEL_ID:
		prop.prompt = "Edit gantry (click) / Move (drag)"
	elif model_id == PeltonLabBuilder.MODEL_ID:
		prop.prompt = "Edit Pelton turbine (click) / Move (drag)"
	elif model_id == GrowBed.MODEL_ID:
		prop.prompt = "Edit grow bed (click) / Move (drag)"
	elif model_id == VineTrellis.MODEL_ID:
		prop.prompt = "Edit trellis (click) / Move (drag)"
	elif model_id == MudBuildingStructureBuilder.MODEL_ID:
		prop.prompt = "Inspect mud building · Move (drag)"
	elif not PlacedVehicle.profile_for_model(model_id).is_empty():
		prop.prompt = "Drive (Interact) / Edit (click)"
	else:
		prop.prompt = "Edit prop (click) / Move (drag)"
	prop.add_child(model)
	model.name = "ModelRoot"
	_disable_embedded_physics(model)
	_apply_transform(prop, model, rec, ground_y_at)
	prop.setup_collision()
	# Size-scaled distance culling + shadow policy (Tier 2 perf). setup_collision
	# has populated the pick AABB, so its diagonal gives the prop's size class.
	# Use the LOCAL radius — the prop is not in the tree yet (no global_transform).
	prop.set_meta("shadow_mode", str(rec.get("shadow_mode", "")))
	PropRenderTuning.apply_to_prop(prop, prop.get_local_pick_radius())
	# UNDER CONSTRUCTION (crew assembly): a non-linkage, non-packed prop with
	# build_state renders its normal model as a translucent ghost that firms
	# up as the project's phases complete (set_build_phase effects rebuild it
	# at each new alpha; finalize_assembly clears the state). No behavior
	# runtimes — a ghost turbine must not spin — and no connection ports
	# until it is real. Linkage construction has its own richer branch above.
	var bs_any: Variant = rec.get("build_state")
	var packed_build := bool(rec.get("packed", false)) and constructing
	var under_construction := bs_any is Dictionary \
		and not (bs_any as Dictionary).is_empty() \
		and (not bool(rec.get("packed", false)) or packed_build) \
		and (scheduled or not (rec.get("linkage_spec") is Dictionary))
	if under_construction:
		_apply_generic_ghost(model,
			clampf(float((bs_any as Dictionary).get("ghost", 0.2)), 0.05, 1.0))
		prop.prompt = "Under construction — see the crew's project"
		prop.set_meta("under_construction", true)
		if packed_build:
			# The crew builds FROM the crate: it stands beside the ghost (the
			# linkage construction prop does the same), nothing solid yet.
			prop.set_meta("packed", true)
			prop.set_collision_enabled(false)
			var pspec2 := packed_spec_for_record(rec)
			if not pspec2.is_empty():
				var crate := PackedFormBuilder.build_node(pspec2)
				crate.name = "KitCrate"
				var off := maxf(prop.get_local_pick_radius(), 1.0) + float(pspec2.get("w_m", 1.0)) * 0.5 + 1.5
				crate.position = Vector3(off, 0.0, 0.0)
				prop.add_child(crate)
		# The crew's build site draws it piece by piece (and hides this
		# model, the ghost, while it does): a rack's own units, anything
		# else cut into its real pieces. A record whose run the shared site
		# does not take (an old per-part run) keeps the per-part staging.
		PalletRackBuildSite.attach(prop, rec)
		if prop.get_node_or_null(PalletRackBuildSite.NODE_NAME) == null:
			AssemblyBuildSite.attach(prop, rec)
	else:
		_maybe_attach_wind_spin(prop, rec)
		_maybe_attach_hawt_tracker(prop, rec)
		_maybe_attach_csp_tracker(prop, rec)
		_maybe_attach_heliostat_tracker(prop, rec)
		_maybe_attach_siphon_spin(prop, rec)
		_maybe_attach_siphon_dip_tube(prop, rec)
		_maybe_attach_siphon_state_ring(prop, rec)
		_maybe_attach_cnc_runtime(prop, rec)
		_maybe_attach_gantry_runtime(prop, rec)
		_maybe_attach_pp_beam_extruder(prop, rec)
		_maybe_attach_pp_sheet_press(prop, rec)
		_maybe_attach_linkage_deploy(prop, rec)
		_maybe_attach_pv_tracker(prop, rec)
		WindLabRuntime.attach(prop, rec)
		CspLabRuntime.attach(prop, rec)
		FarmBotRuntime.attach(prop, rec)
		GreenhouseRuntime.attach(prop, rec)
		EspLabRuntime.attach(prop, rec)
		BatteryBankRuntime.attach(prop, rec)
		CtrlRuntime.attach(prop, rec)
		NetLabDeviceRuntime.attach(prop, rec)
		DisplayLabRuntime.attach(prop, rec)
		PalletRackBuildSite.attach(prop, rec)
		_maybe_attach_stream_intake_flow(prop, rec)
		_maybe_attach_firepit_fire(prop, rec)
		_maybe_attach_toilet_bank(prop, rec)
		_maybe_attach_shower_house(prop, rec)
		KitchenSite.attach(prop, rec)
		WasteBinRuntime.attach(prop, rec)
		PbrRuntime.attach(prop, rec)
		_maybe_attach_vehicle(prop, model, rec)
		VehicleDriveRuntime.attach(prop, model, rec)
		VehicleWalkIn.attach(prop, model, rec)
	prop.set_burnable(bool(rec.get("burnable", false)))
	var prop_id := str(rec.get("id", ""))
	# Spawn ConnectionPort markers so ConduitManager can snap conduits to tagged plugs.
	var ports: Array = rec.get("connection_ports", []) as Array
	if ports.is_empty():
		var dims: Dictionary = {}
		if rec.has("box_spec"):
			dims = rec.get("box_spec", {}) as Dictionary
		elif rec.has("tank_spec"):
			dims = rec.get("tank_spec", {}) as Dictionary
		ports = ConnectionPortDefs.default_ports_for_model(model_id, dims)
		if ports.is_empty():
			ports = ConnectionPortDefs.load_catalog_ports(model_id)
	if not ports.is_empty() and not under_construction:
		ConnectionPortDefs.sync_port_markers(prop, ports)
	if PlacedPropService.is_placement_active() and prop_id == PlacedPropService.placement_prop_id():
		prop.set_collision_enabled(false)
	elif not bool(rec.get("collision_enabled", true)):
		prop.set_collision_enabled(false)
	# "Hide from 3D world": conceptual/placeholder twins the player doesn't want
	# rendered. Hides the whole prop (mesh + ports) and drops collision, while the
	# record + bound graph node stay intact (unlike delete). The Site Plan disc
	# renders this same node, so it disappears there too — matched by the 2D ring
	# gate in graph_canvas (a hidden twin shows no ring).
	if bool(rec.get("hidden_3d", false)):
		prop.visible = false
		prop.set_collision_enabled(false)
	return prop


## Translucent override for a whole model subtree — the crew-assembly ghost.
## Materials are DUPLICATES (the originals are shared library resources), and
## depth pre-pass rather than plain alpha: closed meshes otherwise stack every
## internal face into a milky slab (the linkage ghost's own lesson).
## A node with a material_override gets its override ghosted, never surface
## overrides: those are not drawn under an override, and freeing such a node
## made the renderer log "Parameter material is null" twice per surface (the
## battery bank: 92 errors every time a crew finished it).
static func _apply_generic_ghost(model: Node, alpha: float) -> void:
	if model == null:
		return
	for gi in model.find_children("*", "GeometryInstance3D", true, false):
		var o := (gi as GeometryInstance3D).material_override
		if o is BaseMaterial3D:
			var go := (o as BaseMaterial3D).duplicate() as BaseMaterial3D
			go.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
			go.albedo_color = Color(go.albedo_color, alpha)
			(gi as GeometryInstance3D).material_override = go
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m == null or m.mesh == null or m.material_override != null:
			continue
		for s in m.mesh.get_surface_count():
			var base := m.get_active_material(s)
			if base is BaseMaterial3D:
				var g := (base as BaseMaterial3D).duplicate() as BaseMaterial3D
				g.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
				g.albedo_color = Color(g.albedo_color, alpha)
				m.set_surface_override_material(s, g)


## Resolve a record's packed spec — same precedence as the edit drawer:
## live linkage design > container variant > model catalog entry.
static func packed_spec_for_record(rec: Dictionary) -> Dictionary:
	# A record that carries its own crate (the first arrival's frame: five folded
	# bundles and their panels as one block) wins over what its design says.
	if rec.get("packed_spec_override") is Dictionary and not (rec["packed_spec_override"] as Dictionary).is_empty():
		return PackedSpec.normalize((rec["packed_spec_override"] as Dictionary).duplicate(true))
	if rec.get("battery_bank_spec") is Dictionary:
		return BankDesign.packed_spec(BankDesign.solve(rec.get("battery_bank_spec") as Dictionary))
	if rec.get("controller_spec") is Dictionary:
		return CtrlDesign.packed_spec(CtrlDesign.solve(rec.get("controller_spec") as Dictionary))
	if rec.get("display_spec") is Dictionary:
		return PackedSpec.normalize(DisplayBuilder.packed_spec(rec.get("display_spec") as Dictionary))
	if rec.get("net_device_spec") is Dictionary or rec.get("net_cabinet_spec") is Dictionary:
		return PackedSpec.normalize(NetPlace.packed_spec(rec))
	if rec.get("linkage_spec") is Dictionary:
		var p := LinkageParams.new()
		p.from_config(rec.get("linkage_spec") as Dictionary)
		var s := LinkageStructureBuilder.packed_spec_for(p)
		if not s.is_empty():
			return s
	if rec.get(HomeFurniture.KEY) is Dictionary:
		var hs := HomeFurniture.size_of(rec[HomeFurniture.KEY] as Dictionary)
		return PackedSpec.normalize({"w_m": hs.x, "d_m": hs.y, "h_m": maxf(hs.z, 0.05),
			"mass_kg": maxf(hs.x * hs.y * hs.z * 60.0, 2.0), "form": "crate", "source": "estimated"})
	if rec.get("flatpack_spec") is Dictionary:
		var fp := FlatpackDesign.packed_spec(FlatpackDesign.solve(rec.get("flatpack_spec") as Dictionary))
		if not fp.is_empty():
			return fp
	if str(rec.get("model_id", "")) == VineTrellis.MODEL_ID and rec.get("trellis_spec") is Dictionary:
		return PackedSpec.normalize(VineTrellis.packed_spec(rec.get("trellis_spec") as Dictionary))
	if str(rec.get("model_id", "")) == GrowBed.MODEL_ID and rec.get("grow_bed_spec") is Dictionary 			and (rec.get("grow_bed_spec") as Dictionary).has("layout"):
		return PackedSpec.normalize(GrowBed.packed_spec(rec.get("grow_bed_spec") as Dictionary))
	if rec.get("domelab_spec") is Dictionary:
		var dl := DomeLabDesign.packed_spec(DomeLabDesign.solve(rec.get("domelab_spec") as Dictionary))
		if not dl.is_empty():
			return dl
	if rec.get("pvlab_spec") is Dictionary:
		var pl := PvLabDesign.packed_spec(PvLabDesign.solve(rec.get("pvlab_spec") as Dictionary))
		if not pl.is_empty():
			return pl
	if rec.get("toroid_spec") is Dictionary:
		var tl := ToroidLabDesign.packed_spec(ToroidLabDesign.solve(rec.get("toroid_spec") as Dictionary))
		if not tl.is_empty():
			return tl
	if rec.get("pelton_spec") is Dictionary:
		var pe := PeltonLabDesign.packed_spec(PeltonLabDesign.solve(rec.get("pelton_spec") as Dictionary))
		if not pe.is_empty():
			return pe
	if rec.get("windlab_spec") is Dictionary:
		var we := WindLabDesign.packed_spec(WindLabDesign.solve(rec.get("windlab_spec") as Dictionary))
		if not we.is_empty():
			return we
	if rec.get("gantry_spec") is Dictionary:
		var gl := GantryLabDesign.packed_spec(GantryLabDesign.solve(rec.get("gantry_spec") as Dictionary))
		if not gl.is_empty():
			return gl
	if rec.get("tc_spec") is Dictionary or TcBuilder.handles(str(rec.get("model_id", ""))):
		var tsp: Dictionary = rec.get("tc_spec", {}) as Dictionary if rec.get("tc_spec") is Dictionary else {}
		if tsp.is_empty():
			tsp = TcBuilder.spec_for_model(str(rec.get("model_id", "")))
		if not tsp.is_empty():
			var tc := TcDesign.packed_spec(TcDesign.solve(tsp))
			if not tc.is_empty():
				return tc
	if rec.get("rack_spec") is Dictionary:
		var rk := PalletRackBuilder.packed_spec_for(rec.get("rack_spec") as Dictionary)
		if not rk.is_empty():
			return rk
	if rec.get("container_spec") is Dictionary:
		var c := ContainerCatalog.packed_spec_for(
			str((rec.get("container_spec") as Dictionary).get("container_id", "")))
		if not c.is_empty():
			return c
	if rec.get("intermodal_spec") is Dictionary:
		var iu := IntermodalUnits.packed_spec_for(
			IntermodalUnitBuilder.entry_for_spec(rec.get("intermodal_spec") as Dictionary))
		if not iu.is_empty():
			return iu
	return PackedSpec.for_model(str(rec.get("model_id", "")))


## One human line for "what is inside this packed thing" — the crosshair
## focus label and the edit drawer both use it, so the two can't drift. A
## packed crate is visually anonymous (a box is a box); this is the answer to
## "what IS that" without opening a modal. Cheap by design: no solver runs —
## a folded linkage design is described from its params, everything else from
## the model catalog + the honest shipping envelope, with the delivery kit
## named when the crate arrived in one.
static func packed_contents_label(rec: Dictionary, main: Node = null) -> String:
	if rec.get("linkage_spec") is Dictionary:
		var p := LinkageParams.new()
		p.from_config(rec.get("linkage_spec") as Dictionary)
		var txt := I18n.f("Folded structure — {modules}", {"modules": UiText.count(p.modules, "module")})
		if bool((p.solar_panels as Dictionary).get("enabled", false)):
			txt += " + solar panels"
		return txt
	var entry := ModelCatalog.find(str(rec.get("model_id", "")))
	var label := str(entry.get("label", ""))
	if label.is_empty():
		label = str(rec.get("model_id", "packed item")).capitalize()
	var spec := packed_spec_for_record(rec)
	if not spec.is_empty():
		label += " · %s" % PackedSpec.format_dims_short(spec)
	# Delivery context: which kit drop this crate came off, resolved through
	# the container it arrived in.
	var did := str(rec.get("delivery_id", ""))
	if not did.is_empty() and main != null:
		var container := PlacedPropService.get_prop_record(main, did)
		var scen := UnpackScenario.find(str(
			(container.get("delivery", {}) as Dictionary).get("scenario_id", "")))
		var kit_label := str(scen.get("label", ""))
		if not kit_label.is_empty():
			label += " (%s)" % kit_label
	return label


## The PACKED build: a PackedFormBuilder crate at the record's spot. Yaw-only
## transform at USER scale (the crate is authored in real metres — the
## catalog's GLB unit-compensation scale must NOT apply), no behavior
## runtimes (trackers/spinners animate deployed geometry that doesn't
## exist), no connection ports (plugs live on the deployed model).
static func _build_packed_prop(rec: Dictionary, pspec: Dictionary,
		ground_y_at: Callable) -> PlacedProp:
	var model := PackedFormBuilder.build_node(pspec)
	var prop := PlacedProp.new()
	prop.name = "PlacedProp_%s" % str(rec.get("id", "unknown"))
	prop.prop_id = str(rec.get("id", ""))
	prop.model_id = str(rec.get("model_id", ""))
	prop.is_osm_replacement = str(rec.get("type", "")) == "osm"
	prop.building_idx = int(rec.get("building_idx", -1))
	if not str(rec.get("stowed_in", "")).is_empty():
		prop.prompt = "Stowed — unload the delivery first"
	elif rec.get("linkage_spec") is Dictionary:
		# A folded structure: both roads back up are named, or the player who
		# watched the crew fold it stands at a mute crate wondering how.
		prop.prompt = "Unpack (Interact) / Crew rebuild (click)"
	else:
		prop.prompt = "Unpack (Interact) / Edit (click)"
	prop.add_child(model)
	model.name = "ModelRoot"
	var x := float(rec.get("x", 0.0))
	var z := float(rec.get("z", 0.0))
	model.rotation = Vector3(0.0, deg_to_rad(float(rec.get("yaw", 0.0))), 0.0)
	model.scale = Vector3.ONE * float(rec.get("scale", 1.0))
	var gy: float = float(ground_y_at.call(x, z)) if ground_y_at.is_valid() \
		else float(rec.get("ground_y", 0.0))
	prop.position = Vector3(x, gy, z)
	if rec.has("y_offset"):
		prop.position.y += float(rec["y_offset"])
	prop.setup_collision()
	prop.set_meta("shadow_mode", str(rec.get("shadow_mode", "")))
	prop.set_meta("packed", true)
	PropRenderTuning.apply_to_prop(prop, prop.get_local_pick_radius())
	prop.set_burnable(bool(rec.get("burnable", false)))
	if not bool(rec.get("collision_enabled", true)):
		prop.set_collision_enabled(false)
	if bool(rec.get("hidden_3d", false)):
		prop.visible = false
		prop.set_collision_enabled(false)
	return prop


## The UNDER-CONSTRUCTION build (Site Projects): the ghost linkage structure
## at its STOWED fold, revealed element class by element class as the crew's
## real labour progresses. Coarse fractions come from the record's
## build_state (stamped by the set_build_phase chore effects, so a fresh
## load renders roughly right); NpcPopulationBridge refines them live each
## population tick. No deploy runtime (the raise IS the erect phase's unpack
## effect), no connection ports, no graph presence.
static func _build_construction_prop(rec: Dictionary, build_state: Dictionary,
		ground_y_at: Callable) -> PlacedProp:
	var params := LinkageParams.new()
	params.from_config(rec.get("linkage_spec") as Dictionary)
	var preview := bool(build_state.get("preview", false))
	if not preview:
		params.fold_angle = maxf(LinkageKinematics.effective_min_fold_angle(params),
			LinkageKinematics.MIN_FOLD_ANGLE)
	var builder := LinkageStructureBuilder.new()
	builder.name = "ModelRoot"
	builder.collision_mesh_enabled = false   # walk-through while it grows
	builder.centre_fixed = true              # as the placed structure stands
	builder.set_params(params)
	if preview:
		# A queued REBUILD: the parts exist, so the promise is the whole
		# DEPLOYED structure, ghosted — not a folded frame growing piece by
		# piece. ({} = every element visible; the low alpha is the "not yet".)
		builder.set_build_progress({})
		builder.set_ghost_alpha(clampf(float(build_state.get("ghost", 0.14)),
			0.05, 1.0))
	else:
		var fr := SiteProject.phase_fractions(str(build_state.get("phase", "")))
		builder.set_build_progress(fr)
		builder.set_ghost_alpha(clampf(float(build_state.get("ghost",
			float(fr.get("ghost", 0.2)))), 0.05, 1.0))
	# The kit crate stays standing beside the growing frame — early phases
	# (cut/drill) reveal no geometry at all, and a build site with nothing on
	# it reads as a bug, not as a work in progress. It vanishes with the whole
	# prop rebuild when the erect phase unpacks.
	var pspec := packed_spec_for_record(rec)
	if not pspec.is_empty():
		var crate := PackedFormBuilder.build_node(pspec)
		crate.name = "KitCrate"
		crate.position = Vector3(float(pspec.get("w_m", 1.0)) * 0.5 + 2.0, 0.0, 0.0)
		builder.add_child(crate)
	var prop := PlacedProp.new()
	prop.name = "PlacedProp_%s" % str(rec.get("id", "unknown"))
	prop.prop_id = str(rec.get("id", ""))
	prop.model_id = str(rec.get("model_id", ""))
	prop.prompt = "Under construction — see the crew's project"
	prop.add_child(builder)
	var x := float(rec.get("x", 0.0))
	var z := float(rec.get("z", 0.0))
	builder.rotation = Vector3(0.0, deg_to_rad(float(rec.get("yaw", 0.0))), 0.0)
	var gy: float = float(ground_y_at.call(x, z)) if ground_y_at.is_valid() \
		else float(rec.get("ground_y", 0.0))
	prop.position = Vector3(x, gy, z)
	prop.setup_collision()
	prop.set_meta("shadow_mode", str(rec.get("shadow_mode", "")))
	prop.set_meta("packed", true)
	prop.set_meta("under_construction", true)
	PropRenderTuning.apply_to_prop(prop, prop.get_local_pick_radius())
	prop.set_collision_enabled(false)
	if bool(rec.get("hidden_3d", false)):
		prop.visible = false
	# A crew build carries a labour-mode build_run: the crew build site draws
	# it piece by piece (PalletRackBuildSite), not the coarse reveal.
	PalletRackBuildSite.attach(prop, rec)
	return prop


## Attach the live fold controller for a placed Linkage Lab structure.
## Keyed on model_id (not record kind) so every placement path — designer
## modal, library catalog, save reload — gets a foldable prop.
static func _maybe_attach_linkage_deploy(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("model_id", "")) != LinkageStructureBuilder.MODEL_ID:
		return
	var deploy := LinkageDeployRuntime.new()
	deploy.name = "LinkageDeployRuntime"
	deploy.configure(rec)
	prop.add_child(deploy)


## Attach the rotor-spin controller for a placed VAWT (record kind == "vawt").
static func _maybe_attach_wind_spin(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("kind", "")) != "vawt" or str(rec.get("model_id", "")) == WindLabBuilder.MODEL_ID:
		return
	var specs: Dictionary = rec.get("wind_specs", {}) as Dictionary
	if specs.is_empty():
		return
	var spin := WindTurbineSpin.new()
	spin.name = "WindTurbineSpin"
	spin.configure(specs, str(rec.get("turbine_node", "")),
		str(rec.get("graph_item_id", "")))
	prop.add_child(spin)


## Attach runner spin for a placed hydro turbine (siphon hydroturbine,
## PowerSpout PLT, …).
## Water arriving at a placed stream/spring intake. Without it a dry spring and
## one in full spate are indistinguishable in the world, even though the whole
## penstock loop downstream is driven by the difference.
static func _maybe_attach_stream_intake_flow(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("model_id", "")) != StreamIntakeBuilder.MODEL_ID:
		return
	if prop.get_node_or_null("StreamIntakeFlow") != null:
		return
	var flow := StreamIntakeFlow.new()
	flow.name = "StreamIntakeFlow"
	flow.configure(str(rec.get("graph_item_id", "")))
	prop.add_child(flow)


## A driveable vehicle (catalog entry with a `vehicle` profile): Interact gets
## in and drives it; it parks where you leave it.
static func _maybe_attach_vehicle(prop: PlacedProp, model: Node3D, rec: Dictionary) -> void:
	var pid := PlacedVehicle.profile_for_model(str(rec.get("model_id", "")))
	if pid.is_empty() or prop.get_node_or_null("PlacedVehicle") != null:
		return
	# A living vehicle drives on its design's profile; a trailer has none.
	if pid == PlacedVehicle.LIVING and PlacedVehicle.living_profile(rec).is_empty():
		return
	var v := PlacedVehicle.new()
	v.name = "PlacedVehicle"
	v.setup(prop, model, rec, pid)
	prop.add_child(v)
	if pid == "forklift":
		var rig := ForkliftRig.new()
		rig.name = "ForkliftRig"
		rig.configure(v, model)
		prop.add_child(rig)


## A toilet bank's doors and occupied flags follow who is in each stall.
static func _maybe_attach_toilet_bank(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("model_id", "")) != ToiletBankBuilder.MODEL_ID:
		return
	var model := prop.get_node_or_null("ModelRoot")
	if model == null or model.get_node_or_null("ToiletBankRuntime") != null:
		return
	var rt := ToiletBankRuntime.new()
	rt.name = "ToiletBankRuntime"
	rt.configure(str(rec.get("id", "")))
	model.add_child(rt)


## A shower house's curtains and water follow who is in each stall.
static func _maybe_attach_shower_house(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("model_id", "")) != ShowerHouseBuilder.MODEL_ID:
		return
	var model := prop.get_node_or_null("ModelRoot")
	if model == null or model.get_node_or_null("ShowerHouseRuntime") != null:
		return
	var rt := ShowerHouseRuntime.new()
	rt.name = "ShowerHouseRuntime"
	rt.configure(str(rec.get("id", "")))
	model.add_child(rt)


## The firepit's own small fire (FirepitFire): lit at night when it is cold.
static func _maybe_attach_firepit_fire(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("model_id", "")) != FirepitBuilder.MODEL_ID:
		return
	var model := prop.get_node_or_null("ModelRoot")
	if model == null or model.get_node_or_null("FirepitFire") != null:
		return
	var fire := FirepitFire.new()
	fire.name = "FirepitFire"
	fire.configure(str(rec.get("id", "")))
	# Under ModelRoot so it finds the ash bed it glows (and scales with it).
	model.add_child(fire)


static func _maybe_attach_siphon_spin(prop: PlacedProp, rec: Dictionary) -> void:
	var kind := str(rec.get("kind", ""))
	var model_id := str(rec.get("model_id", ""))
	if kind != "siphon_hydro" and kind != "siphon_hoverboard" \
			and not ModelCatalog.is_hydro_turbine(model_id):
		return
	if prop.get_node_or_null("SiphonTurbineSpin") != null:
		return
	var spin := SiphonTurbineSpin.new()
	spin.name = "SiphonTurbineSpin"
	# Runner node + axis come from THIS model's catalog entry. The record's
	# stamped `turbine_node` wins (a model swap patches it), but the fallback
	# must key off model_id — reading the hydroturbine entry unconditionally
	# handed every other hydro model an empty node name.
	var node_name := str(rec.get("turbine_node", ""))
	if node_name.is_empty():
		node_name = ModelCatalog.turbine_node_for(model_id)
	spin.configure(str(rec.get("graph_item_id", "")), node_name,
			str(rec.get("spin_axis", ModelCatalog.spin_axis_for(model_id))))
	prop.add_child(spin)


## What the turbine is doing, from across the pond (gameplay/siphon_state_ring.gd):
## an emissive state ring, a status label and air bubbles at the dip mouth.
static func _maybe_attach_siphon_state_ring(prop: PlacedProp, rec: Dictionary) -> void:
	var kind := str(rec.get("kind", ""))
	var model_id := str(rec.get("model_id", ""))
	if kind != "siphon_hydro" and not ModelCatalog.is_hydro_turbine(model_id):
		return
	if prop.get_node_or_null("SiphonStateRing") != null:
		return
	var ring := SiphonStateRing.new()
	ring.name = "SiphonStateRing"
	var runner_name := str(rec.get("turbine_node", ""))
	if runner_name.is_empty():
		runner_name = ModelCatalog.turbine_node_for(model_id)
	ring.configure(str(rec.get("graph_item_id", "")), model_id, runner_name)
	prop.add_child(ring)


## The siphon's dip tube (gameplay/siphon_dip_tube.gd): the length of 6″ PVC
## hanging from the inlet port into the pond. Siphon-kind turbines only; the
## runtime itself hides when the graph item is a penstock kind.
static func _maybe_attach_siphon_dip_tube(prop: PlacedProp, rec: Dictionary) -> void:
	var kind := str(rec.get("kind", ""))
	var model_id := str(rec.get("model_id", ""))
	if kind != "siphon_hydro" and not ModelCatalog.is_hydro_turbine(model_id):
		return
	if prop.get_node_or_null("SiphonDipTube") != null:
		return
	var tube := SiphonDipTube.new()
	tube.name = "SiphonDipTube"
	var runner_name := str(rec.get("turbine_node", ""))
	if runner_name.is_empty():
		runner_name = ModelCatalog.turbine_node_for(model_id)
	tube.configure(str(rec.get("graph_item_id", "")), model_id, runner_name)
	prop.add_child(tube)


## Attach the dual-axis (yaw + blade spin) controller for a placed small HAWT
## (record kind == "hawt"). See hawt_tracker.gd for the yaw-to-wind-direction
## + blade-RPM-from-wind-speed physics.
static func _maybe_attach_hawt_tracker(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("kind", "")) != "hawt" or str(rec.get("model_id", "")) == WindLabBuilder.MODEL_ID:
		return
	var specs: Dictionary = rec.get("wind_specs", {}) as Dictionary
	if specs.is_empty():
		return
	var tracker := HawtTracker.new()
	tracker.name = "HawtTracker"
	tracker.configure(specs, str(rec.get("hawt_yaw_node", "turbine vane assembly")),
		str(rec.get("hawt_blade_node", "Nosecone and Blades")),
		str(rec.get("graph_item_id", "")))
	prop.add_child(tracker)


## Attach the sun-tracking controller for a placed parabolic-trough CSP
## (record kind == "csp_trough"). Purely visual — the 2D graph node's live
## thermal/steam telemetry is computed centrally by
## SystemGraphView._tick_graph_csp so it stays correct even if this prop's
## script hasn't bound yet.
## A designed solar array on a single-axis tracker turns its heads to follow
## the sun (gameplay/pv_tracker_runtime.gd). Visual: the energy model works
## out the same angle for itself.
static func _maybe_attach_pv_tracker(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("model_id", "")) != PvLabBuilder.MODEL_ID:
		return
	PvTrackerRuntime.attach(prop, rec)


static func _maybe_attach_csp_tracker(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("kind", "")) != "csp_trough":
		return
	var specs: Dictionary = rec.get("csp_specs", {}) as Dictionary
	var tracker := CspTroughTracker.new()
	tracker.name = "CspTroughTracker"
	tracker.configure(specs, str(rec.get("csp_base_node", "Component#452")),
		str(rec.get("csp_concentrator_node", "Component#453")))
	prop.add_child(tracker)


## Attach the dual-axis sun-tracking controller for a placed dish heliostat
## (record kind == "heliostat"). Purely visual — the 2D graph node's live focal
## temperature / thermal / steam telemetry is computed centrally by
## SystemGraphView._tick_graph_heliostat. See gameplay/heliostat_tracker.gd.
static func _maybe_attach_heliostat_tracker(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("kind", "")) != "heliostat":
		return
	var specs: Dictionary = rec.get("helio_specs", {}) as Dictionary
	var tracker := HeliostatTracker.new()
	tracker.name = "HeliostatTracker"
	tracker.configure(specs,
		str(rec.get("helio_base_node", "fixed base")),
		str(rec.get("helio_azimuth_node", "horizontal rotating assembly")),
		str(rec.get("helio_altitude_node", "Vertical Rotating Assembly")),
		str(rec.get("helio_mirror_node", "Mirror array")),
		str(rec.get("helio_focal_node", "solar collector area")))
	prop.add_child(tracker)


## Attach the generalized Cartesian X/Y/Z motion driver for a placed CNC machine
## (record kind == "cartesian_machine"). Purely visual — the 2D graph node's
## live job progress / energy / material telemetry is computed centrally by
## SystemGraphView._tick_graph_tools, and this reads that progress back to trace
## the toolpath. See gameplay/cnc_machine_runtime.gd.
static func _maybe_attach_cnc_runtime(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("kind", "")) != "cartesian_machine":
		return
	var runtime := CncMachineRuntime.new()
	runtime.name = "CncMachineRuntime"
	runtime.configure(str(rec.get("model_id", "")),
		rec.get("machine_profile", {}) as Dictionary,
		str(rec.get("graph_item_id", "")))
	prop.add_child(runtime)


## A designed gantry (GantryLabBuilder) runs its graph job through its own
## runtime, in true millimetres on the drivers the builder exposes. Keyed on
## the MODEL, and its record kind is "gantry_machine", so the shared CNC
## runtime above never attaches to it. See gameplay/gantry_runtime.gd.
static func _maybe_attach_gantry_runtime(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("model_id", "")) != GantryLabBuilder.MODEL_ID:
		return
	var runtime := GantryRuntime.new()
	runtime.name = "GantryRuntime"
	runtime.configure(str(rec.get("graph_item_id", "")))
	prop.add_child(runtime)


## Attach the grow/cut beam animation for a Precious Plastic beam extruder
## (record kind == "pp_beam_extruder"). Length comes from
## SystemGraphView._tick_graph_pp_extruder; see gameplay/pp_beam_extruder_runtime.gd.
static func _maybe_attach_pp_beam_extruder(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("kind", "")) != "pp_beam_extruder" \
			and str(rec.get("model_id", "")) != "pp_beam_extruder":
		return
	var runtime := PpBeamExtruderRuntime.new()
	runtime.name = "PpBeamExtruderRuntime"
	# Plastic stick only — mold (`beam#1`) must stay visible at rest.
	var names := PackedStringArray()
	names.append(str(rec.get("beam_mesh_name",
		ModelCatalog.find("pp_beam_extruder").get("beam_mesh_name", "Recycled Plastic Beam"))))
	runtime.configure(str(rec.get("graph_item_id", "")), names)
	prop.add_child(runtime)


## Attach Z-axis compression + sheet-reveal for a Precious Plastic sheet press.
static func _maybe_attach_pp_sheet_press(prop: PlacedProp, rec: Dictionary) -> void:
	if str(rec.get("kind", "")) != "pp_sheet_press" \
			and str(rec.get("model_id", "")) != "pp_sheet_press":
		return
	var runtime := PpSheetPressRuntime.new()
	runtime.name = "PpSheetPressRuntime"
	var stroke := float(rec.get("z_stroke_m",
		ModelCatalog.find("pp_sheet_press").get("z_stroke_m", 0.12)))
	runtime.configure(str(rec.get("graph_item_id", "")), stroke)
	prop.add_child(runtime)


static func apply_record_to_prop(prop: PlacedProp, rec: Dictionary,
		ground_y_at: Callable) -> void:
	var model := prop.get_node_or_null("ModelRoot") as Node3D
	if model == null:
		return
	if bool(rec.get("packed", false)):
		# A crate is authored in real metres, so it must be repositioned the
		# way _build_packed_prop places it — yaw only, USER scale, no catalog
		# unit-compensation or foot offset. Running the deployed path here
		# would rescale the crate by the model's GLB compensation factor.
		_apply_packed_transform(prop, model, rec, ground_y_at)
	else:
		_apply_transform(prop, model, rec, ground_y_at)
	prop.setup_collision()
	prop.set_burnable(bool(rec.get("burnable", false)))
	if not bool(rec.get("collision_enabled", true)):
		prop.set_collision_enabled(false)
	# Hide-from-3D toggle (see _build_prop) — live-apply so the inspector/edit-UI
	# checkbox takes effect without a full rebuild.
	var hide := bool(rec.get("hidden_3d", false))
	prop.visible = not hide
	if hide:
		prop.set_collision_enabled(false)


## Packed-crate placement, matching _build_packed_prop exactly (the two must
## never drift — one builds, the other moves).
static func _apply_packed_transform(prop: PlacedProp, model: Node3D,
		rec: Dictionary, ground_y_at: Callable) -> void:
	var x := float(rec.get("x", 0.0))
	var z := float(rec.get("z", 0.0))
	model.rotation = Vector3(0.0, deg_to_rad(float(rec.get("yaw", 0.0))), 0.0)
	model.scale = Vector3.ONE * float(rec.get("scale", 1.0))
	var gy: float = float(ground_y_at.call(x, z)) if ground_y_at.is_valid() \
		else float(rec.get("ground_y", 0.0))
	prop.position = Vector3(x, gy, z)
	if rec.has("y_offset"):
		prop.position.y += float(rec["y_offset"])


static func _apply_transform(_prop: PlacedProp, model: Node3D, rec: Dictionary,
		ground_y_at: Callable) -> void:
	var x := float(rec.get("x", 0.0))
	var z := float(rec.get("z", 0.0))
	var yaw := deg_to_rad(float(rec.get("yaw", 0.0)))
	var pitch := deg_to_rad(float(rec.get("pitch", 0.0)))
	var roll := deg_to_rad(float(rec.get("roll", 0.0)))
	var user_scale := float(rec.get("scale", 1.0))
	var world_scale := ModelCatalog.resolved_scale(str(rec.get("model_id", "")), user_scale)
	var foot_y := ModelCatalog.foot_local_y(str(rec.get("model_id", "")))
	# Prefer live footing so reload after DEM/mean-elev changes doesn't float.
	var gy: float
	if ground_y_at.is_valid():
		gy = float(ground_y_at.call(x, z))
	else:
		gy = float(rec.get("ground_y", 0.0))
	model.scale = Vector3.ONE * world_scale
	model.rotation = Vector3(pitch, yaw, roll)
	var grounded_y := gy - foot_y * world_scale
	_prop.position = Vector3(x, grounded_y, z)
	var ew_y := earthworks_y0(rec)
	if not is_nan(ew_y):
		_prop.position.y = ew_y
	elif rec.has("y_offset"):
		_prop.position.y += float(rec["y_offset"])
	elif rec.has("y") and not rec.has("ground_y"):
		# Legacy absolute y — only when no ground_y was ever recorded.
		_prop.position.y = float(rec["y"])


## Where a record puts its ModelRoot in the world (rotation and scale
## included): the same maths as _apply_transform / _apply_packed_transform,
## without a node. The frame J lights attached to a prop move with
## (LightHosts).
static func model_world_xf(rec: Dictionary, ground_y_at: Callable) -> Transform3D:
	var x := float(rec.get("x", 0.0))
	var z := float(rec.get("z", 0.0))
	var gy: float = float(ground_y_at.call(x, z)) if ground_y_at.is_valid() \
		else float(rec.get("ground_y", 0.0))
	if bool(rec.get("packed", false)):
		var b0 := Basis.from_euler(Vector3(0.0, deg_to_rad(float(rec.get("yaw", 0.0))), 0.0)) \
			.scaled(Vector3.ONE * float(rec.get("scale", 1.0)))
		return Transform3D(b0, Vector3(x, gy + float(rec.get("y_offset", 0.0)), z))
	var mid := str(rec.get("model_id", ""))
	var ws := ModelCatalog.resolved_scale(mid, float(rec.get("scale", 1.0)))
	var b := Basis.from_euler(Vector3(deg_to_rad(float(rec.get("pitch", 0.0))),
		deg_to_rad(float(rec.get("yaw", 0.0))), deg_to_rad(float(rec.get("roll", 0.0))))) \
		.scaled(Vector3.ONE * ws)
	var y := gy - ModelCatalog.foot_local_y(mid) * ws
	var ew_y := earthworks_y0(rec)
	if not is_nan(ew_y):
		y = ew_y
	elif rec.has("y_offset"):
		y += float(rec["y_offset"])
	elif rec.has("y") and not rec.has("ground_y"):
		y = float(rec["y"])
	return Transform3D(b, Vector3(x, y, z))


static func _clear_children(root: Node3D) -> void:
	for child in root.get_children():
		child.queue_free()




## The ModelCatalog extras a record's model is instantiated with (every
## designer spec the record carries, the grow bed's planting, the dome's
## and mud building's ghost flags). ONE place: the deployed build and the
## staging site's own copy (AssemblyBuildSite) must build the same model.
static func model_extras(rec: Dictionary) -> Dictionary:
	var model_id := str(rec.get("model_id", ""))
	var extras: Dictionary = {}
	if rec.has("rack_spec"):
		extras["rack_spec"] = rec.get("rack_spec", {})
	if rec.has("linkage_spec"):
		extras["linkage_spec"] = rec.get("linkage_spec", {})
	if rec.has("flatpack_spec"):
		extras["flatpack_spec"] = rec.get("flatpack_spec", {})
	if rec.has(HomeFurniture.KEY):
		extras[HomeFurniture.KEY] = rec.get(HomeFurniture.KEY, {})
	if rec.has("domelab_spec"):
		extras["domelab_spec"] = rec.get("domelab_spec", {})
	if rec.has("earthship_spec"):
		extras["earthship_spec"] = rec.get("earthship_spec", {})
	if rec.has(GreenhouseSpec.KEY):
		extras[GreenhouseSpec.KEY] = rec.get(GreenhouseSpec.KEY, {})
	if rec.has(GrowLightRack.KEY):
		extras[GrowLightRack.KEY] = rec.get(GrowLightRack.KEY, {})
	# Without this every placed parametric building drew the default cottage
	# (and none had its basement).
	if rec.has("building_spec"):
		extras["building_spec"] = rec.get("building_spec", {})
	if rec.has("gantry_spec"):
		extras["gantry_spec"] = rec.get("gantry_spec", {})
	if rec.has("toroid_spec"):
		extras["toroid_spec"] = rec.get("toroid_spec", {})
	if rec.has("pvlab_spec"):
		extras["pvlab_spec"] = rec.get("pvlab_spec", {})
	if rec.has("box_spec"):
		extras["box_spec"] = rec.get("box_spec", {})
	# Without these a placed 8-stall toilet bank (or a festival's shower
	# house) built the default four — and a typed waste bin the default PET
	# wheelie (the Phase 8 silent-default trap, named in the plan).
	for key in ["toilet_spec", "shower_spec", "kitchen_spec", "bin_spec", "space_spec"]:
		if rec.has(key):
			extras[key] = rec.get(key, {})
	if rec.has("tank_spec"):
		extras["tank_spec"] = rec.get("tank_spec", {})
	# Without this a placed container ALWAYS renders as the 20' default,
	# whatever its container_id says — and a stow plan solved against a 40'
	# interior would then put crates through the walls.
	if rec.has("container_spec"):
		extras["container_spec"] = rec.get("container_spec", {})
	if rec.has("intermodal_spec"):
		extras["intermodal_spec"] = rec.get("intermodal_spec", {})
	if rec.has("pv_array_spec"):
		extras["pv_array_spec"] = rec.get("pv_array_spec", {})
	if rec.has("pelton_spec"):
		extras["pelton_spec"] = rec.get("pelton_spec", {})
	if rec.has("windlab_spec"):
		extras["windlab_spec"] = rec.get("windlab_spec", {})
	# Without this every placed concentrator was built from an empty spec —
	# the default dish — whatever type the designer placed or applied.
	if rec.has("csplab_spec"):
		extras["csplab_spec"] = rec.get("csplab_spec", {})
	if rec.has("farmbot_spec"):
		extras["farmbot_spec"] = rec.get("farmbot_spec", {})
	if rec.has("tc_spec"):
		extras["tc_spec"] = rec.get("tc_spec", {})
	if rec.has("esp_spec"):
		extras["esp_spec"] = rec.get("esp_spec", {})
	if rec.has("battery_bank_spec"):
		extras["battery_bank_spec"] = rec.get("battery_bank_spec", {})
	if rec.has("controller_spec"):
		extras["controller_spec"] = rec.get("controller_spec", {})
	# Without this every placed screen was the default 55" TV, whatever was
	# picked in the Display Lab.
	if rec.has("display_spec"):
		extras["display_spec"] = rec.get("display_spec", {})
	if rec.has("net_device_spec"):
		extras["net_device_spec"] = rec.get("net_device_spec", {})
	if rec.has("net_cabinet_spec"):
		extras["net_cabinet_spec"] = rec.get("net_cabinet_spec", {})
	if rec.has("vehicle_spec"):
		extras["vehicle_spec"] = rec.get("vehicle_spec", {})
	if model_id == GrowBed.MODEL_ID:
		var bed_spec: Dictionary = {}
		if rec.has("grow_bed_spec"):
			bed_spec = (rec.get("grow_bed_spec", {}) as Dictionary).duplicate(true)
		if rec.has("plant_abs_h"):
			bed_spec["plant_abs_h"] = rec.get("plant_abs_h")
		if rec.has("grow_days"):
			bed_spec["grow_days"] = rec.get("grow_days")
		if not bed_spec.has("seed"):
			bed_spec["seed"] = absi(hash(str(rec.get("id", "")))) % 100000
		extras["grow_bed_spec"] = bed_spec
	if model_id == VineTrellis.MODEL_ID:
		var tr_spec: Dictionary = {}
		if rec.has("trellis_spec"):
			tr_spec = (rec.get("trellis_spec", {}) as Dictionary).duplicate(true)
		if rec.has("plant_abs_h") and not tr_spec.has("plant_abs_h"):
			tr_spec["plant_abs_h"] = rec.get("plant_abs_h")
		if not tr_spec.has("seed"):
			tr_spec["seed"] = absi(hash(str(rec.get("id", "")))) % 100000
		extras["trellis_spec"] = tr_spec
	if model_id == GeodesicDomeBuilder.MODEL_ID:
		var dome_spec: Dictionary = {}
		if rec.has("dome_spec"):
			dome_spec = (rec.get("dome_spec", {}) as Dictionary).duplicate(true)
		dome_spec["ghost_highlight"] = false
		if not dome_spec.has("radius_m"):
			dome_spec["radius_m"] = DomeParts.TARGET_RADIUS_M
		extras["dome_spec"] = dome_spec
	if model_id == MudBuildingStructureBuilder.MODEL_ID:
		var mud_spec: Dictionary = {}
		if rec.has("mud_spec"):
			mud_spec = (rec.get("mud_spec", {}) as Dictionary).duplicate(true)
		mud_spec["ghost_highlight"] = false
		extras["mud_spec"] = mud_spec
	return extras

static func _disable_embedded_physics(model: Node3D) -> void:
	if model == null:
		return
	for node in model.find_children("*", "CollisionObject3D", true, false):
		if node is CollisionObject3D:
			var co := node as CollisionObject3D
			co.collision_layer = 0
			co.collision_mask = 0
