class_name ConduitManager
extends Node3D

## Renders 3D conduits for graph connections whose endpoints are linked to
## scene nodes / bound props / site placements. Rebuilds on model changes and
## when anchor transforms move.

const SITE_CLEARANCE_M := 0.35
const FITTING_LEN_M := 0.06
const FITTING_RADIUS_SCALE := 1.6
## Elbow-collar hubs at each pipe bend (kinds with fitting_collars): a short band
## a bit wider than the pipe, wrapping the rounded corner like a real PVC fitting.
const COLLAR_RADIUS_SCALE := 1.35
const COLLAR_MIN_TURN_DEG := 22.0   ## a bend must turn at least this much to earn a collar
const COLLAR_MAX_COUNT := 12        ## safety cap for pathological many-bend routes
const PICK_MAX_DIST_M := 0.42
const VISIBILITY_RANGE_M := 100.0
const FOCUS_DIM := 0.35
const SYNC_DEBOUNCE_S := 0.1
const FOLLOW_THROTTLE_S := 0.1  ## max unlocked prop-follow rebuild rate
const DENSE_ROUTE_MIGRATE_MIN := 5  ## unlocked metro samples → clear as stale
## Cap kit/tube remeshes per frame so boot (graph restore + Sch40 MultiMesh) can't
## stall SolarUI sync / physics for a whole frame (blank HUD + frozen mid-air player).
const REMESH_BUDGET_PER_FRAME := 3

var _model: GraphModel = null
## The graph's flow style (GraphFlowStyle) reaches the 3D runs too: their
## glow and scroll speed follow each wire's share of the biggest flow of its
## kind, the same reference the 2D ribbons use. Classic keeps the old rule.
var _flow_refs := {}          # scale key -> eased reference
var _flow_frame_max := {}     # scale key -> biggest value seen this frame
var _flow_style_cache := {}
var _flow_style_ms := -100000
var _main: Node = null
var _instances: Dictionary = {}  ## conn_id -> MeshInstance3D
var _fittings: Dictionary = {}  ## conn_id -> Array[MeshInstance3D]
var _light_runtimes: Dictionary = {}  ## conn_id -> LightStringRuntime
var _sample_cache: Dictionary = {}  ## conn_id -> PackedVector3Array
var _last_anchors: Dictionary = {}  ## conn_id -> PackedVector3Array geom sig
var _last_cheap: Dictionary = {}  ## conn_id -> String cheap dirty key
var _fitting_sig: Dictionary = {}  ## conn_id -> String (skip recreate)
var _updating_model: bool = false
var _dense_routes_migrated: bool = false
var _focus_id: String = ""
var _global_visible: bool = false
var _global_flow_glow: bool = false
## True while the graph's 3D preview (Site Plan / Elevation CT / Hydro Lab
## section) is rendering the shared World3D into its SubViewport. See
## `_refresh_world_visibility` for why the node's own visibility rides on it.
var _preview_visible: bool = false
var _sync_pending: bool = false
var _sync_timer: float = 0.0
var _follow_timer: float = 0.0
var _obstacle_cache: Array = []
var _obstacle_cache_valid: bool = false
## ConduitRunSolver's obstacles + what it last said per run.
var _field: ConduitObstacleField = null
var _field_valid := false
var _field_check_acc := 0.0
var _props_sig := 0
const FIELD_CHECK_S := 1.0
var _run_info: Dictionary = {}
## Automatic lanes (ConduitBundler): conn_id -> {raw (hash of the solver's
## corners it was worked out from), corners, radii, lane, lanes, bundle}.
## Re-worked out BUNDLE_SETTLE_S after the solver's corners of any run change.
var _bundles: Dictionary = {}
var _raw_hash: Dictionary = {}
var _bundle_dirty := false
var _bundle_acc := 0.0
const BUNDLE_SETTLE_S := 0.3
var _lane_map: Dictionary = {}  ## conn_id -> lane int (unused by A*; kept for tools)
var _astar_gen: int = 0  ## bumped on invalidate so paths refresh once
var _waypoint_gizmo: ConduitWaypointGizmo = null
## update_hang_hover_gizmo's last inputs (see there).
## flow_strength / flow_speed last written per ShaderMaterial (instance id ->
## Vector2): the inputs only move on a sim tick, so most frames write nothing.
## Cleared whenever anything else writes those uniforms (_apply_focus_dim) or a
## run is rebuilt.
var _flow_param_memo: Dictionary = {}
## Parts hosts per conduit (cid -> Array of Node3D), looked up once per
## sample revision instead of two formatted-name lookups per conduit per frame.
var _parts_host_cache: Dictionary = {}
var _parts_host_rev := -1
var _hover_memo_id := ""
var _hover_memo_pt := Vector3.INF
var _hover_memo_route := 0
var _pipe_kits: Dictionary = {}  ## kit_id -> PipeKit (null cached as false)
var _parts_active: Dictionary = {}  ## conn_id -> bool (GLB fittings assembled)
var _pipe_kit_warn: Dictionary = {}  ## conn_id -> last error (dedupe warnings)
var _elbow_cache: Dictionary = {}  ## conn_id -> Array[{bend_deg, transform, corner, …}]
var _discharge_vfx: Dictionary = {}  ## conn_id -> ConduitDischargeVfx (culvert outlet jet)
## conn_id -> OutletEndMarker: the grabbable END of a draft pipe whose outlet
## node has no prop (see gameplay/outlet_end_marker.gd). Parented to Main,
## not to this (hidden-in-first-person) node, so it is always in reach.
var _outlet_markers: Dictionary = {}
## A conduit pick this close to a propless outlet's mouth is the END marker's,
## never a waypoint insert.
const OUTLET_END_PICK_M := 1.0
## Cached _any_explicit_visible() so the per-frame guard stays O(1); refreshed
## on every sync/enqueue pass (structure changes route through those).
var _explicit_seen: bool = false
var _elbow_highlight: MeshInstance3D = null
var _elbow_hl_mat: StandardMaterial3D = null
var _elbow_hl_key: String = ""  ## "cid:index" — skip redundant highlight updates
var _remesh_queue: Array = []  ## conn_id strings waiting for budgeted rebuild
const HANG_PIN_SNAP_M := 0.35
## Slightly larger than visual snap so aiming at the IK sphere grabs that pin.
const HANG_PIN_GRAB_M := 0.55


func setup(model: GraphModel, main_node: Node) -> void:
	_model = model
	_main = main_node
	_dense_routes_migrated = false  # one-time migration re-runs for a new model
	_refresh_global_prefs()
	if _model != null and _model.has_signal("changed"):
		if not _model.changed.is_connected(_on_model_changed):
			_model.changed.connect(_on_model_changed)
	_migrate_dense_unlocked_routes()
	invalidate_astar()
	_explicit_seen = _any_explicit_visible()
	_refresh_world_visibility()
	set_process(_global_visible or _explicit_seen)
	if _global_visible or _explicit_seen:
		# Never sync_all() here — graph restore also deferred SolarUI sync on the
		# same idle queue; a full Sch40 kit remesh would block that + physics.
		# With wires off, _enqueue_all_remesh keeps only the explicitly-visible
		# conns (routed penstocks / forced tailraces survive a map reload).
		_enqueue_all_remesh()
	else:
		_clear_all_instances()
		_remesh_queue.clear()


func teardown() -> void:
	if _model != null and _model.has_signal("changed"):
		if _model.changed.is_connected(_on_model_changed):
			_model.changed.disconnect(_on_model_changed)
	_clear_all_instances()
	_focus_id = ""
	_model = null
	_main = null
	set_process(false)


func _clear_all_instances() -> void:
	for cid: String in _instances.keys().duplicate():
		_remove_instance(cid)
	for vfx in _discharge_vfx.values():
		if vfx != null and is_instance_valid(vfx):
			vfx.queue_free()
	_discharge_vfx.clear()
	_instances.clear()
	_light_runtimes.clear()
	_last_anchors.clear()
	_last_cheap.clear()
	_fitting_sig.clear()
	_fittings.clear()
	_sample_cache.clear()
	_sample_rev += 1
	_obstacle_cache.clear()
	_obstacle_cache_valid = false
	_lane_map.clear()
	invalidate_astar()


func _refresh_global_prefs() -> void:
	_global_visible = false
	_global_flow_glow = false
	# Soft lookup so headless --script selftests can compile ConduitManager
	# without the SimSettingsController autoload identifier.
	var ssc := _autoload("SimSettingsController")
	if ssc != null:
		_global_visible = bool(ssc.get("conduits_3d_visible"))
		_global_flow_glow = bool(ssc.get("conduit_flow_glow_enabled"))


func _autoload(name: String) -> Node:
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		# Child name under root (not absolute "/root/..." from outside tree).
		return (loop as SceneTree).root.get_node_or_null(name)
	return null


const FIRST_DRAW_BUDGET_US := 5000      ## a frame's worth of runs drawn for the first time


func set_global_visibility(visible: bool) -> void:
	_global_visible = visible
	_refresh_world_visibility()
	if not visible:
		_sync_pending = false
		_remesh_queue.clear()
		_explicit_seen = _any_explicit_visible()
		if not _explicit_seen:
			_clear_all_instances()
			set_process(false)
			return
		# Wires off, but explicitly-visible conns stay: sweep everything else
		# out via the enqueue pass (its `active` set drops non-visible
		# instances) instead of clearing the lot.
		set_process(true)
		_enqueue_all_remesh()
		return
	set_process(true)
	invalidate_obstacle_cache()
	_enqueue_all_remesh()


## Told by SystemGraphView when the SoI preview service activates/deactivates
## (its `preview_active_changed`), i.e. when Site Plan / Elevation CT / the
## Hydro Lab section starts or stops rendering.
func set_preview_visibility(on: bool) -> void:
	if _preview_visible == on:
		return
	_preview_visible = on
	_refresh_world_visibility()
	_apply_preview_domain_filter()
	_apply_preview_element_lens()


## The graph's show-only view (GraphDomainFilter) also hides the 3D runs of
## the kinds it hides — but only while a graph lens is drawing them; the
## first-person world is never filtered. {} = show every run.
var _preview_domain_shown: Dictionary = {}
var _domain_hidden_ids: Dictionary = {}
var _domain_filter_acc := 0.0


func set_preview_domain_filter(shown: Dictionary) -> void:
	_preview_domain_shown = shown.duplicate()
	_apply_preview_domain_filter()


## Colour by element in the graph's 3D lenses (resource composition Phase 4):
## each run that carries the lens's element wears an overlay in its colour,
## brighter for a bigger flux; a run carrying none fades out. Lens views only
## (`_preview_visible`); "" clears it. `flux` = {connection id: amount/h}.
var _lens_id := ""
var _lens_flux: Dictionary = {}
var _lens_max := 0.0
var _lens_touched: Dictionary = {}
var _lens_mats: Dictionary = {}   # "color|bucket" -> material


func set_preview_element_lens(lens: String, flux: Dictionary, flux_max: float) -> void:
	_lens_id = lens
	_lens_flux = flux
	_lens_max = flux_max
	_apply_preview_element_lens()


## Service colours in the graph's 3D lens views: every run wears the colour
## of what it carries (hot water red, cold blue, drain grey, power yellow,
## data green; ServicePalette), so the system reads like the Process lens.
## First person keeps each run's own material. The element lens wins.
var service_colours := true


func _apply_preview_element_lens() -> void:
	var on := _preview_visible and not _lens_id.is_empty()
	var svc := _preview_visible and _lens_id.is_empty() and service_colours and _model != null
	for cid in _lens_touched.keys():
		if (on or svc) and _instances.has(cid):
			continue
		var old := _instances.get(cid, null) as MeshInstance3D
		if old != null and is_instance_valid(old):
			old.material_overlay = null
			old.transparency = 0.0
		_lens_touched.erase(cid)
	if svc:
		for cid3 in _instances.keys():
			var inst3 := _instances[cid3] as MeshInstance3D
			if inst3 == null or not is_instance_valid(inst3):
				continue
			var conn3 := _model.get_connection(str(cid3))
			if conn3.is_empty():
				continue
			var c3 := ServicePalette.color_for(conn3)
			var key3 := "svc|%s" % c3.to_html()
			if not _lens_mats.has(key3):
				var m3 := StandardMaterial3D.new()
				m3.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				m3.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				m3.no_depth_test = true
				m3.albedo_color = Color(c3, 0.55)
				_lens_mats[key3] = m3
			inst3.material_overlay = _lens_mats[key3]
			inst3.transparency = 0.0
			_lens_touched[cid3] = true
		return
	if not on:
		return
	var col := ElementLens.color(_lens_id)
	for cid2 in _instances.keys():
		var inst := _instances[cid2] as MeshInstance3D
		if inst == null or not is_instance_valid(inst):
			continue
		var v := float(_lens_flux.get(str(cid2), 0.0))
		_lens_touched[cid2] = true
		if v <= 0.0:
			inst.material_overlay = null
			inst.transparency = 0.85
			continue
		inst.transparency = 0.0
		var f := ElementLens.width_for(v, _lens_max) / ElementLens.WIDTH_MAX
		var bucket := clampi(int(round(f * 4.0)), 1, 4)
		var key := "%s|%d" % [col.to_html(), bucket]
		if not _lens_mats.has(key):
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.no_depth_test = true
			m.albedo_color = Color(col, 0.25 + 0.15 * float(bucket))
			_lens_mats[key] = m
		inst.material_overlay = _lens_mats[key]


func _apply_preview_domain_filter() -> void:
	var filtering := _preview_visible and not GraphDomainFilter.is_all(_preview_domain_shown)
	for cid in _instances.keys():
		var inst := _instances[cid] as MeshInstance3D
		if inst == null or not is_instance_valid(inst):
			_domain_hidden_ids.erase(cid)
			continue
		var hide := false
		if filtering and _model != null:
			var conn := _model.get_connection(str(cid))
			if not conn.is_empty():
				hide = not _preview_domain_shown.get(GraphDomainFilter.conn_domain(conn), false)
		if hide and inst.visible:
			inst.visible = false
			_domain_hidden_ids[cid] = true
		elif not hide and _domain_hidden_ids.has(cid):
			inst.visible = true
			_domain_hidden_ids.erase(cid)


## Conduit materials are deliberately X-RAY (StandardMaterial3D.no_depth_test in
## ConduitKinds.make_material, `depth_test_disabled` in conduit_flow.gdshader) so
## buried runs read through the Elevation / Site CT soil bowl. That is exactly
## what made them confusing in first person: an auto-revealed culvert tailrace or
## routed penstock draws straight through the terrain, hanging over the landscape.
##
## So while the player's "Show 3D wires (world)" preference is OFF, the visuals
## are still BUILT — the rebuild is what stamps route_length_m / endpoint inverts
## for the physics, and explicitly-revealed conns must survive a map reload — but
## the node is HIDDEN, and only unhidden while the graph preview is on screen.
## The preview shares this World3D (own_world_3d = false), so hiding here hides
## it there too; the preview flag is what keeps Site / Elevation / Hydro Lab
## drawing the pipes they exist to show. Wires ON = visible everywhere, as before.
func _refresh_world_visibility() -> void:
	visible = _global_visible or _preview_visible or _house_xray_forced


func set_global_flow_glow(enabled: bool) -> void:
	if _global_flow_glow == enabled:
		return
	_global_flow_glow = enabled
	_last_anchors.clear()
	_last_cheap.clear()
	if _global_visible:
		sync_all()


func invalidate_obstacle_cache() -> void:
	_field_valid = false
	_obstacle_cache_valid = false
	_obstacle_cache.clear()
	invalidate_astar()


func invalidate_astar() -> void:
	_astar_gen += 1
	_last_cheap.clear()
	_last_anchors.clear()


func _on_model_changed(reason: String) -> void:
	if _updating_model:
		return
	# With global 3D wires OFF, explicitly-visible conns (visible_3d == true —
	# routed penstocks, forced culvert tailraces) still render, so structural
	# changes must still schedule a sync for them. Without this, a penstock
	# routed while wires were off simply never existed in 3D — and because the
	# measured length/inverts are stamped inside the rebuild, its physics were
	# dead too ("can't always see the tubing").
	if not _global_visible and not _any_explicit_visible():
		return
	# Tank / telemetry item writes are the hot path during flow_engine — skip.
	# Prop moves call sync_all / invalidate explicitly from SystemGraphView.
	match reason:
		"update_item", "definition", "conn_telemetry":
			# conn_telemetry = the flow engine's culvert Q / pump-flag stamps:
			# nothing about a run's geometry or style moved.
			return
		"update_connection", "add_connection", "remove_connection", \
				"remove_item", "add_item", "clear", "deserialize":
			_schedule_sync()
		_:
			_schedule_sync()


func _schedule_sync() -> void:
	# The manager sleeps while the 3D wires are off and no run was drawn: the first
	# one that must be drawn anyway (a house's wiring) wakes it.
	_explicit_seen = _explicit_seen or _any_explicit_visible()
	set_process(true)
	_sync_pending = true
	_sync_timer = SYNC_DEBOUNCE_S


func sync_all() -> void:
	## Full rebuild pass — prefer _enqueue_all_remesh() on boot/visibility so work
	## is spread across frames (Sch40 kit MultiMesh uploads are expensive).
	if _model == null:
		return
	_sync_pending = false
	_refresh_global_prefs()
	_explicit_seen = _any_explicit_visible()
	if not _global_visible and not _explicit_seen:
		_remesh_queue.clear()
		_clear_all_instances()
		set_process(false)
		return
	set_process(true)
	_enqueue_all_remesh()


## True when any routable connection carries an explicit `visible_3d: true` —
## those render whatever the global 3D-wires toggle says (that is what the
## explicit flag MEANS per ConduitKinds.resolve_visible_3d; the manager's
## global early-outs used to starve them anyway).
func _any_explicit_visible() -> bool:
	if _model == null:
		return false
	for conn: Dictionary in _model.connections:
		if conn.get("visible_3d") == true and _model.connection_is_3d_routable(conn):
			return true
	return false


func _enqueue_all_remesh() -> void:
	if _model == null:
		return
	_explicit_seen = _any_explicit_visible()
	if not _global_visible and not _explicit_seen:
		return
	_migrate_dense_unlocked_routes()
	_rebuild_lane_map()
	var active: Dictionary = {}
	var seen: Dictionary = {}
	for cid: Variant in _remesh_queue:
		seen[str(cid)] = true
	for conn: Dictionary in _model.connections:
		var cid: String = str(conn.get("id", ""))
		if cid.is_empty():
			continue
		if not _model.connection_is_3d_routable(conn):
			continue
		if not ConduitKinds.resolve_visible_3d(conn, _global_visible, _model):
			_remove_instance(cid)
			_last_anchors.erase(cid)
			_last_cheap.erase(cid)
			continue
		active[cid] = true
		if not seen.has(cid):
			_remesh_queue.append(cid)
			seen[cid] = true
	for cid: String in _instances.keys().duplicate():
		if not active.has(cid):
			_remove_instance(cid)
			_last_anchors.erase(cid)
			_last_cheap.erase(cid)
	set_process(true)


func _terrain_load_blocking() -> bool:
	## Hold kit remesh while TerrainLoader is still composing footing — avoids
	## stacking a Sch40 MultiMesh storm on top of DEM/imagery GPU work at boot.
	if _main == null:
		return false
	var tl := _main.get_node_or_null("TerrainLoader")
	if tl == null:
		return false
	if bool(tl.get("load_completed")):
		return false
	# Only block while a fetch/build sequence is actually running. Soak/Mars
	# (or idle TerrainLoader) leave load_completed false without blocking forever.
	return bool(tl.get("_load_sequence_active"))


func _drain_remesh_queue() -> void:
	if _remesh_queue.is_empty() or _model == null:
		return
	if _terrain_load_blocking():
		return
	_perf_begin("conduits_3d")
	var n := 0
	while not _remesh_queue.is_empty() and n < REMESH_BUDGET_PER_FRAME:
		var cid := str(_remesh_queue.pop_front())
		n += 1
		var conn := _model.get_connection(cid)
		if conn.is_empty():
			continue
		if not _model.connection_is_3d_routable(conn):
			continue
		if not ConduitKinds.resolve_visible_3d(conn, _global_visible, _model):
			_remove_instance(cid)
			continue
		# Dirty-key gate — force-remeshing every conn every frame + full-SoI
		# A* was stalling / TDR-crashing GPUs when 3D wires were enabled.
		_rebuild_if_dirty(conn, false)
	_apply_focus_dim()
	_perf_end("conduits_3d")


func reset_all_autoroutes() -> int:
	if _model == null:
		return 0
	var n := 0
	_updating_model = true
	for conn: Dictionary in _model.connections:
		var cid := str(conn.get("id", ""))
		if cid.is_empty():
			continue
		if bool(conn.get("route_locked", false)) \
				or not (conn.get("route_3d", []) as Array).is_empty():
			_model.update_connection(cid, {
				"route_3d": [],
				"route_locked": false,
			})
			n += 1
	_updating_model = false
	_last_anchors.clear()
	_last_cheap.clear()
	if _global_visible:
		sync_all()
	return n


func _process(delta: float) -> void:
	# The run-length tag switch flipped: rebuild every run once so each tag
	# is set (or cleared) by the same pass that measures the run.
	if _run_labels_gen != RunLengthLabels.generation:
		_run_labels_gen = RunLengthLabels.generation
		if not RunLengthLabels.enabled():
			_run_labels_node().clear_all()
		elif _model != null:
			# Only the runs already drawn: a full sync_all re-reads the 3D-wires
			# pref and would also build every hidden run.
			for cid in _instances.keys().duplicate():
				var c := _model.get_connection(str(cid))
				if not c.is_empty():
					_last_anchors.erase(str(cid))
					_last_cheap.erase(str(cid))
					_rebuild_if_dirty(c, true)
	# A show-only view hides runs in the lenses; a run rebuilt since (new
	# MeshInstance) is caught here, twice a second — and gets its service
	# colour.
	if _preview_visible:
		_domain_filter_acc += delta
		if _domain_filter_acc >= 0.5:
			_domain_filter_acc = 0.0
			if not _preview_domain_shown.is_empty():
				_apply_preview_domain_filter()
			_apply_preview_element_lens()
	# With wires off, the focused conn AND explicitly-visible conns still tick.
	if _model == null \
			or (not _global_visible and _focus_id.is_empty() and not _explicit_seen):
		return
	# Lab suspend: keep queued remesh drain only (no follow/VFX storm).
	if _main != null and _main.has_method("is_world_suspended_for_lab") \
			and bool(_main.call("is_world_suspended_for_lab")):
		if _sync_pending:
			_sync_timer -= delta
			if _sync_timer <= 0.0:
				_sync_pending = false
				_enqueue_all_remesh()
		if not _remesh_queue.is_empty():
			_drain_remesh_queue()
		return
	if _sync_pending:
		_sync_timer -= delta
		if _sync_timer <= 0.0:
			_sync_pending = false
			_enqueue_all_remesh()
	# Budgeted remesh first so boot/visibility work never starves physics.
	if not _remesh_queue.is_empty():
		_drain_remesh_queue()
		return
	if _bundle_dirty:
		_bundle_acc += delta
		if _bundle_acc >= BUNDLE_SETTLE_S:
			_bundle_acc = 0.0
			_run_bundles()
	_field_check_acc += delta
	if _field_check_acc >= FIELD_CHECK_S:
		_field_check_acc = 0.0
		var sig := _props_signature()
		if sig != _props_sig:
			_props_sig = sig
			_field_valid = false
	_follow_timer -= delta
	var do_follow := _follow_timer <= 0.0
	if do_follow:
		_follow_timer = FOLLOW_THROTTLE_S
	_perf_begin("conduits_3d")
	var first_until := Time.get_ticks_usec() + FIRST_DRAW_BUDGET_US
	for conn: Dictionary in _model.connections:
		var cid: String = str(conn.get("id", ""))
		if cid.is_empty():
			continue
		var focus_only: bool = not _global_visible \
				and (cid == _focus_id or conn.get("visible_3d") == true)
		if not focus_only and not _instances.has(cid):
			continue
		# a house's own runs (a hundred of them) carry no flow marks and only move with the house
		if not do_follow and _instances.has(cid) and cid != _focus_id \
				and (conn.get("conduit_style", {}) as Dictionary).has("plan_run"):
			continue
		if not _model.connection_is_3d_routable(conn):
			continue
		if not ConduitKinds.resolve_visible_3d(conn, _global_visible or focus_only, _model):
			continue
		if focus_only and not _instances.has(cid):
			# a whole house of them at once is a long frame: a few a frame, the focused one now
			if cid == _focus_id or Time.get_ticks_usec() < first_until:
				_rebuild_if_dirty(conn, true)
		elif do_follow:
			_rebuild_if_dirty(conn, false)
		var type_id: String = ConduitKinds.derive_type_for_connection(conn)
		if _global_flow_glow or cid == _focus_id or conn.get("flow_glow") == true:
			_tick_flow_params(cid, conn, type_id)
		_update_discharge_vfx(delta, cid, conn, type_id)
		_update_outlet_marker(cid, conn, type_id)
	for k in _flow_frame_max:
		_flow_refs[k] = GraphFlowStyle.ease_ref(float(_flow_refs.get(k, 0.0)), float(_flow_frame_max[k]), delta)
	_flow_frame_max.clear()
	_perf_end("conduits_3d")


## The graph's flow style, re-read twice a second.
func _flow_style() -> Dictionary:
	var now := Time.get_ticks_msec()
	if now - _flow_style_ms > 500:
		_flow_style_ms = now
		var gv := ServiceLocator.graph()
		_flow_style_cache = gv.call("flow_style") as Dictionary \
			if gv != null and gv.has_method("flow_style") else {}
	return _flow_style_cache


## What a run carries in its own measure and the key its width scale is
## kept under: amps for electricity, L/h for a resource.
static func flow_measure(conn: Dictionary) -> Array:
	var amps: float = absf(float(conn.get("carried_amps", 0.0)))
	if amps > 0.0:
		return ["electricity", amps]
	var rate_lph: float = maxf(absf(float(conn.get("flow_rate", 0.0))),
		absf(float(conn.get("live_q_lps", 0.0))) * 3600.0)
	return [GraphFlowStyle.scale_key(true, str(conn.get("kind", conn.get("resource_kind", "")))), rate_lph]


## Glow strength and scroll speed for a run carrying `value` against `ref`
## (GraphFlowStyle.norm in the style's scale): brighter and faster where more
## flows, a quiet floor for a trickle. Pure, for the selftest.
static func flow_glow_for(style: Dictionary, value: float, ref: float) -> Vector2:
	var n := GraphFlowStyle.norm(value, ref, str(style.get("scale", "linear")))
	var strength := 0.35 + clampf(n, 0.0, 1.0) * 0.75
	var speed := 0.35 + clampf(log(1.0 + 9.0 * clampf(n, 0.0, 1.5)) / log(10.0), 0.0, 1.2) * 1.9
	return Vector2(strength, speed * float(style.get("speed", 1.0)))


func _perf_node() -> Node:
	return _autoload("PerfMonitor")


func _perf_begin(section: String) -> void:
	var pm := _perf_node()
	if pm != null and pm.has_method("begin"):
		pm.call("begin", section)


func _perf_end(section: String) -> void:
	var pm := _perf_node()
	if pm != null and pm.has_method("end"):
		pm.call("end", section)


## Nearest conduit under a world ray. Returns {conn_id, point, segment_i, distance}.
func pick_conduit(origin: Vector3, direction: Vector3,
		max_dist: float = PICK_MAX_DIST_M) -> Dictionary:
	var best := {"conn_id": "", "point": Vector3.ZERO, "segment_i": -1, "distance": INF}
	if direction.length_squared() < 1e-12:
		return best
	# The crosshair asks at 60 Hz from a camera that mostly has not moved: the
	# same ray against the same samples is answered from the last result. The
	# memo is keyed on the sample cache's revision, so any rebuild re-picks.
	if _pick_memo_rev == _sample_rev and is_equal_approx(_pick_memo_max, max_dist) \
			and origin.distance_squared_to(_pick_memo_o) < 1e-6 \
			and direction.distance_squared_to(_pick_memo_d) < 1e-8:
		return _pick_memo.duplicate()
	_pick_memo_rev = _sample_rev
	_pick_memo_max = max_dist
	_pick_memo_o = origin
	_pick_memo_d = direction
	for cid: String in _sample_cache.keys():
		var samples: PackedVector3Array = _sample_cache[cid] as PackedVector3Array
		var hit := ConduitKinds.ray_polyline_pick(origin, direction, samples, max_dist)
		if float(hit.get("distance", INF)) < float(best.get("distance", INF)):
			best = {
				"conn_id": cid,
				"point": hit.get("point", Vector3.ZERO),
				"segment_i": int(hit.get("segment_i", -1)),
				"distance": float(hit.get("distance", INF)),
				"t": float(hit.get("t", 0.0)),
			}
	_pick_memo = best.duplicate()
	return best


## pick_conduit's one-entry memo (see there) and the sample-cache revision it
## is valid for. Bump `_sample_rev` wherever `_sample_cache` is written.
var _sample_rev: int = 0
var _pick_memo: Dictionary = {}
var _pick_memo_rev: int = -1
var _pick_memo_max: float = -1.0
var _pick_memo_o := Vector3.INF
var _pick_memo_d := Vector3.ZERO


func set_focus_highlight(conn_id: String) -> void:
	if _focus_id == conn_id:
		# The crosshair re-sends the focused id every physics tick. The focus
		# look was applied when the id changed; remeshing again here rebuilt
		# the whole run every tick (and bumped _sample_rev, which threw away
		# every wire's pick memo). Only a focused run with no mesh yet (3D
		# wires off) still needs building.
		if not conn_id.is_empty():
			set_process(true)
			if not _instances.has(conn_id):
				force_remesh(conn_id)
		return
	_focus_id = conn_id
	_apply_focus_dim()
	if not conn_id.is_empty():
		set_process(true)
		force_remesh(conn_id)
	# Hang gizmos are cleared by InteractionFocus / route cancel — not here.
	# Clearing on "" wiped ConduitRouteController's drag sphere mid-pin-edit.


func get_focus_id() -> String:
	return _focus_id


func get_sample_points(conn_id: String) -> PackedVector3Array:
	return _sample_cache.get(conn_id, PackedVector3Array()) as PackedVector3Array


## Lightweight sample build for Elevation 2D projection — does NOT remesh.
## Uses cached samples when present; otherwise samples the control polyline.
func ensure_preview_samples(conn: Dictionary) -> PackedVector3Array:
	var cid := str(conn.get("id", ""))
	if cid.is_empty():
		return PackedVector3Array()
	var cached: PackedVector3Array = _sample_cache.get(cid, PackedVector3Array()) as PackedVector3Array
	if cached.size() >= 2:
		return cached
	var control := build_control_points(conn)
	if control.size() < 2:
		return PackedVector3Array()
	var type_id := ConduitKinds.derive_type_for_connection(conn)
	var style_ov: Dictionary = conn.get("conduit_style", {}) as Dictionary
	var mesh_style: Dictionary = style_ov.duplicate(true)
	var rm := ConduitKinds.normalize_route_mode(
			str(style_ov.get("route_mode", ConduitKinds.type_meta(type_id).get("route_mode", ""))))
	var rm_ov := ConduitKinds.mesh_style_override(rm)
	for msk: String in rm_ov.keys():
		if not mesh_style.has(msk):
			mesh_style[msk] = rm_ov[msk]
	var segs := 6 if ConduitKinds.is_pipes_type(type_id) else 8
	var samples := ConduitMeshBuilder.sample_path(control, mesh_style, segs)
	if samples.size() >= 2:
		_sample_cache[cid] = samples
		_sample_rev += 1
	return samples


func _ensure_waypoint_gizmo() -> ConduitWaypointGizmo:
	if _waypoint_gizmo != null and is_instance_valid(_waypoint_gizmo):
		return _waypoint_gizmo
	_waypoint_gizmo = ConduitWaypointGizmo.new()
	add_child(_waypoint_gizmo)
	return _waypoint_gizmo


## Hover / pin spheres for pin-edit wires (hang cords, kit pipes, PEX/hose/PVC…)
## — only while that wire is focused (or actively dragged). Cord-end plugs stay
## always visible. `hit_point` = crosshair∩polyline; snaps within HANG_PIN_SNAP_M.
func update_hang_hover_gizmo(conn_id: String, hit_point: Vector3,
		dragging: bool = false) -> void:
	var gizmo := _ensure_waypoint_gizmo()
	if conn_id.is_empty() or _model == null:
		gizmo.clear_all()
		gizmo.visible = false
		clear_elbow_highlight()
		return
	var conn := _model.get_connection(conn_id)
	# Called every physics tick while a pin-editable wire is aimed at: the same
	# wire, hit point (2 cm) and pins give the same gizmo, so skip the rebuild.
	var route_h := (conn.get("route_3d", []) as Array).hash()
	if not dragging and gizmo.visible and conn_id == _hover_memo_id 			and route_h == _hover_memo_route and hit_point.distance_to(_hover_memo_pt) < 0.02:
		return
	if dragging:
		_hover_memo_id = ""
	else:
		_hover_memo_id = conn_id
		_hover_memo_pt = hit_point
		_hover_memo_route = route_h
	var type_id := ConduitKinds.derive_type_for_connection(conn)
	if not ConduitKinds.supports_pin_edit(type_id):
		gizmo.clear_all()
		gizmo.visible = false
		clear_elbow_highlight()
		return
	gizmo.visible = true
	var pins := PackedVector3Array()
	for v: Vector3 in ConduitKinds.waypoints_to_vectors(
			conn.get("route_3d", []) as Array, null, false):
		pins.append(v)
	gizmo.set_pins(pins)
	var hover_pos := hit_point
	var near := nearest_hang_pin(conn_id, hit_point, HANG_PIN_SNAP_M)
	if int(near.get("index", -1)) >= 0:
		hover_pos = near.get("position", hit_point) as Vector3
	if dragging:
		gizmo.set_drag(hover_pos, true)
		gizmo.set_hover(hover_pos, false)
	else:
		gizmo.set_drag(hover_pos, false)
		gizmo.set_hover(hover_pos, true)
	# Kit pipes: cheap orb on nearest elbow (skip while dragging — drag sphere owns cue).
	if not dragging and ConduitKinds.supports_pipe_pin_edit(type_id):
		var elbow := nearest_elbow(conn_id, hover_pos, 0.85)
		if int(elbow.get("index", -1)) >= 0:
			set_elbow_highlight(conn_id, int(elbow.get("index", -1)))
		else:
			clear_elbow_highlight()
	elif dragging:
		clear_elbow_highlight()
	else:
		clear_elbow_highlight()


func set_hang_drag_gizmo(pos: Vector3, on: bool) -> void:
	_hover_memo_id = ""
	var gizmo := _ensure_waypoint_gizmo()
	gizmo.visible = on or gizmo.visible
	if on:
		gizmo.visible = true
	gizmo.set_drag(pos, on)
	if on:
		gizmo.set_hover(pos, false)


func clear_hang_gizmos() -> void:
	_hover_memo_id = ""
	if _waypoint_gizmo != null and is_instance_valid(_waypoint_gizmo):
		_waypoint_gizmo.clear_all()
		_waypoint_gizmo.visible = false
	clear_elbow_highlight()


## Nearest cached kit elbow to a world point. {index, position, bend_deg, transform}.
func nearest_elbow(conn_id: String, world_point: Vector3,
		max_dist_m: float = 0.85) -> Dictionary:
	var out := {"index": -1, "position": Vector3.ZERO, "bend_deg": 0.0}
	var elbows: Array = _elbow_cache.get(conn_id, []) as Array
	if elbows.is_empty():
		return out
	var best_i := -1
	var best_d := max_dist_m
	var best: Dictionary = {}
	for i: int in range(elbows.size()):
		var e: Dictionary = elbows[i]
		var corner: Vector3 = e.get("corner", Vector3.ZERO) as Vector3
		if corner == Vector3.ZERO:
			var xf: Transform3D = e.get("transform", Transform3D()) as Transform3D
			corner = xf.origin
		var d := corner.distance_to(world_point)
		if d <= best_d:
			best_d = d
			best_i = i
			best = e
			best["corner"] = corner
	if best_i < 0:
		return out
	return {
		"index": best_i,
		"position": best.get("corner", Vector3.ZERO) as Vector3,
		"bend_deg": float(best.get("bend_deg", 0.0)),
		"transform": best.get("transform", Transform3D()) as Transform3D,
		"distance": best_d,
	}


## Cheap unshaded orb at the elbow corner (no GLB duplicate / clearcoat).
func set_elbow_highlight(conn_id: String, elbow_index: int) -> void:
	var elbows: Array = _elbow_cache.get(conn_id, []) as Array
	if elbow_index < 0 or elbow_index >= elbows.size():
		clear_elbow_highlight()
		return
	var key := "%s:%d" % [conn_id, elbow_index]
	var e: Dictionary = elbows[elbow_index]
	var corner: Vector3 = e.get("corner", Vector3.ZERO) as Vector3
	if corner == Vector3.ZERO:
		var xf0: Transform3D = e.get("transform", Transform3D()) as Transform3D
		corner = xf0.origin
	# Same fitting — only refresh position (handles moving props), skip allocs.
	if key == _elbow_hl_key and _elbow_highlight != null \
			and is_instance_valid(_elbow_highlight) and _elbow_highlight.visible:
		_elbow_highlight.global_position = corner
		return
	_elbow_hl_key = key
	if _elbow_highlight == null or not is_instance_valid(_elbow_highlight):
		_elbow_highlight = MeshInstance3D.new()
		_elbow_highlight.name = "ElbowHighlight"
		_elbow_highlight.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var sm := SphereMesh.new()
		sm.radius = 0.11
		sm.height = 0.22
		sm.radial_segments = 10
		sm.rings = 6
		_elbow_highlight.mesh = sm
		add_child(_elbow_highlight)
	if _elbow_hl_mat == null:
		_elbow_hl_mat = StandardMaterial3D.new()
		_elbow_hl_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_elbow_hl_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_elbow_hl_mat.albedo_color = Color(1.0, 0.4, 0.12, 0.75)
		_elbow_hl_mat.emission_enabled = true
		_elbow_hl_mat.emission = Color(1.0, 0.45, 0.15)
		_elbow_hl_mat.emission_energy_multiplier = 1.4
		_elbow_hl_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_elbow_highlight.material_override = _elbow_hl_mat
	_elbow_highlight.global_position = corner
	_elbow_highlight.visible = true


func clear_elbow_highlight() -> void:
	_elbow_hl_key = ""
	if _elbow_highlight != null and is_instance_valid(_elbow_highlight):
		_elbow_highlight.visible = false


## Nearest persisted hang pin to a world point. {index, position} or index -1.
func nearest_hang_pin(conn_id: String, world_point: Vector3,
		max_dist_m: float = HANG_PIN_SNAP_M) -> Dictionary:
	var out := {"index": -1, "position": Vector3.ZERO}
	if _model == null or conn_id.is_empty():
		return out
	var conn := _model.get_connection(conn_id)
	if conn.is_empty():
		return out
	var best_i := -1
	var best_d := max_dist_m
	var best_p := Vector3.ZERO
	var i := 0
	for v: Vector3 in ConduitKinds.waypoints_to_vectors(
			conn.get("route_3d", []) as Array, null, false):
		var d := v.distance_to(world_point)
		if d <= best_d:
			best_d = d
			best_i = i
			best_p = v
		i += 1
	if best_i < 0:
		return out
	return {"index": best_i, "position": best_p, "distance": best_d}


## Ray vs hang-pin spheres (so aiming at the IK orb grabs that pin, not a new insert).
## Returns {index, position, distance} or index -1.
func pick_hang_pin(conn_id: String, origin: Vector3, direction: Vector3,
		grab_radius_m: float = HANG_PIN_GRAB_M) -> Dictionary:
	var out := {"index": -1, "position": Vector3.ZERO, "distance": INF}
	if _model == null or conn_id.is_empty() or direction.length_squared() < 1e-12:
		return out
	var dir := direction.normalized()
	var conn := _model.get_connection(conn_id)
	if conn.is_empty():
		return out
	var best_i := -1
	var best_perp := grab_radius_m
	var best_p := Vector3.ZERO
	var i := 0
	for v: Vector3 in ConduitKinds.waypoints_to_vectors(
			conn.get("route_3d", []) as Array, null, false):
		var to_p := v - origin
		var along := to_p.dot(dir)
		if along < 0.05 or along > 80.0:
			i += 1
			continue
		var closest := origin + dir * along
		var perp := closest.distance_to(v)
		if perp <= best_perp:
			best_perp = perp
			best_i = i
			best_p = v
		i += 1
	if best_i < 0:
		return out
	return {"index": best_i, "position": best_p, "distance": best_perp}


## Find the nearest pin under the crosshair across all pin-edit connections
## (hang cords, kit pipes, flex/rigid tubes). Returns {conn_id, index, …} or empty.
func pick_any_hang_pin(origin: Vector3, direction: Vector3,
		grab_radius_m: float = HANG_PIN_GRAB_M) -> Dictionary:
	var best := {"conn_id": "", "index": -1, "position": Vector3.ZERO, "distance": INF}
	if _model == null or direction.length_squared() < 1e-12:
		return best
	for conn: Dictionary in _model.connections:
		var type_id := ConduitKinds.derive_type_for_connection(conn)
		if not ConduitKinds.supports_pin_edit(type_id):
			continue
		if (conn.get("route_3d", []) as Array).is_empty():
			continue
		# Prefer currently rendered wires when the global 3D toggle is on.
		var cid0 := str(conn.get("id", ""))
		if _global_visible and not _instances.has(cid0) \
				and not ConduitKinds.resolve_visible_3d(conn, true, _model):
			continue
		var cid := str(conn.get("id", ""))
		var hit := pick_hang_pin(cid, origin, direction, grab_radius_m)
		var idx := int(hit.get("index", -1))
		if idx < 0:
			continue
		var d := float(hit.get("distance", INF))
		if d < float(best.get("distance", INF)):
			best = {
				"conn_id": cid,
				"index": idx,
				"position": hit.get("position", Vector3.ZERO),
				"distance": d,
			}
	return best


func _apply_focus_dim() -> void:
	# It writes flow_strength itself, so the per-material memo is stale after.
	_flow_param_memo.clear()
	for cid: String in _instances.keys():
		var inst: MeshInstance3D = _instances[cid]
		if inst == null or not is_instance_valid(inst):
			continue
		var focused := (not _focus_id.is_empty()) and cid == _focus_id
		var dimmed := (not _focus_id.is_empty()) and not focused
		inst.transparency = FOCUS_DIM if dimmed else 0.0
		var mat: Material = inst.material_override
		if mat is ShaderMaterial:
			var sm := mat as ShaderMaterial
			var conn := _model.get_connection(cid) if _model != null else {}
			var type_id: String = ConduitKinds.derive_type_for_connection(conn)
			var style_ov: Dictionary = conn.get("conduit_style", {}) as Dictionary
			var quiet := not _global_flow_glow and not focused
			var base_boost := float(style_ov.get("emission_energy",
				0.55 if ConduitKinds.is_conceptual_type(type_id) else 1.2))
			if quiet and ConduitKinds.is_conceptual_type(type_id):
				base_boost = minf(base_boost, 0.55)
			sm.set_shader_parameter("emission_boost", 2.4 if focused else base_boost)
			if quiet:
				sm.set_shader_parameter("flow_strength", 0.0)
		# End plugs / collars stay visible — only IK hang spheres are focus-gated.
		for f: Variant in _fittings.get(cid, []) as Array:
			if f is GeometryInstance3D:
				var gi := f as GeometryInstance3D
				gi.visible = true
				gi.transparency = FOCUS_DIM if dimmed else 0.0
		# GLB pipe-part MultiMeshes (ABS kit) follow the same dim policy.
		var parts_host := get_node_or_null("PipeParts_%s" % cid)
		if parts_host != null:
			for c in parts_host.get_children():
				if c is GeometryInstance3D:
					(c as GeometryInstance3D).transparency = FOCUS_DIM if dimmed else 0.0


func _tick_flow_params(cid: String, conn: Dictionary, type_id: String = "") -> void:
	const Q_REF_LPS := 8.0
	var amps: float = absf(float(conn.get("carried_amps", 0.0)))
	var rate_lph: float = absf(float(conn.get("flow_rate", 0.0)))
	var live_q: float = absf(float(conn.get("live_q_lps", 0.0)))
	var activity: float = maxf(amps / 15.0, maxf(live_q / Q_REF_LPS, (rate_lph / 3600.0) / Q_REF_LPS))
	if type_id.is_empty():
		type_id = ConduitKinds.derive_type_for_connection(conn)
	var glow_on := ConduitKinds.resolve_flow_glow(conn, type_id, _global_flow_glow) \
			or cid == _focus_id
	var strength: float = 0.0
	if glow_on:
		strength = 0.45 + clampf(activity, 0.0, 1.0) * 0.55
		if ConduitKinds.is_conceptual_type(type_id):
			strength = maxf(strength, 0.5)
		if live_q > 0.02:
			strength = maxf(strength, 0.7)
	var speed: float = 0.5 + clampf(activity, 0.0, 1.5) * 1.6
	var style := _flow_style()
	if not style.is_empty() and not GraphFlowStyle.is_classic(style) and glow_on:
		var fm := flow_measure(conn)
		var fk := str(fm[0])
		var fv := float(fm[1])
		_flow_frame_max[fk] = maxf(float(_flow_frame_max.get(fk, 0.0)), fv)
		var gs := flow_glow_for(style, fv, float(_flow_refs.get(fk, fv)))
		strength = maxf(gs.x, 0.5) if ConduitKinds.is_conceptual_type(type_id) else gs.x
		speed = gs.y
		activity = GraphFlowStyle.norm(fv, float(_flow_refs.get(fk, fv)), str(style.get("scale", "linear")))
	# Pulse emission on PE culvert rings (StandardMaterial — survives SoI CT clip).
	var pulse := 0.9 + 0.55 * sin(Time.get_ticks_msec() * 0.001 * (2.0 + speed * 3.0))
	var emit_e := (1.2 + strength * 3.5) * pulse if glow_on else 0.0
	for host: Node3D in _parts_hosts(cid):
		for c in host.get_children():
			if not (c is GeometryInstance3D):
				continue
			var gi := c as GeometryInstance3D
			var mat: Material = gi.material_override
			if mat is StandardMaterial3D:
				var sm0 := mat as StandardMaterial3D
				if glow_on:
					sm0.emission_enabled = true
					sm0.emission = Color(0.12, 0.78, 1.0, 1.0)
					sm0.emission_energy_multiplier = emit_e
					sm0.albedo_color = Color(0.4, 0.75, 0.98, 1.0).lerp(
							Color(0.65, 0.9, 1.0, 1.0), clampf(activity, 0.0, 1.0))
				continue
			if mat is ShaderMaterial:
				_set_flow_params(mat as ShaderMaterial, strength, speed)
	var inst: MeshInstance3D = _instances.get(cid, null)
	if inst != null and inst.material_override is ShaderMaterial:
		_set_flow_params(inst.material_override as ShaderMaterial, strength, speed)


## Write a run's flow uniforms only when they moved (see _flow_param_memo).
func _set_flow_params(sm: ShaderMaterial, strength: float, speed: float) -> void:
	var v := Vector2(strength, speed)
	var key := sm.get_instance_id()
	if _flow_param_memo.get(key, Vector2.INF) == v:
		return
	_flow_param_memo[key] = v
	sm.set_shader_parameter("flow_strength", strength)
	sm.set_shader_parameter("flow_speed", speed)


## The culvert / pipe-kit part hosts of a conduit (usually none).
func _parts_hosts(cid: String) -> Array:
	if _parts_host_rev != _sample_rev:
		_parts_host_rev = _sample_rev
		_parts_host_cache.clear()
		_flow_param_memo.clear()
	var hosts: Variant = _parts_host_cache.get(cid)
	if hosts != null:
		var ok := true
		for h: Variant in hosts as Array:
			if not is_instance_valid(h) or not (h as Node).is_inside_tree():
				ok = false
				break
		if ok:
			return hosts as Array
	var found: Array = []
	for host_name in ["CulvertParts_%s" % cid, "PipeParts_%s" % cid]:
		var host := get_node_or_null(host_name) as Node3D
		if host != null:
			found.append(host)
	_parts_host_cache[cid] = found
	return found


## Water jet at a culvert's outlet mouth, driven by the live flow. Only culvert
## connections get one; the node is created lazily the first time real flow
## appears (so idle culverts spawn no particles) and thereafter self-idles when
## flow stops. Position/direction come from the cached sample polyline
## (source→target order, so the last point is the outlet mouth). Freed per-cid
## in _remove_instance.
func _update_discharge_vfx(delta: float, cid: String, conn: Dictionary, type_id: String = "") -> void:
	if type_id.is_empty():
		type_id = ConduitKinds.derive_type_for_connection(conn)
	if not ConduitKinds.uses_culvert_kit(type_id) \
			and str(conn.get("conduit_type", "")) != "culvert_pipe":
		return
	var live_q: float = absf(float(conn.get("live_q_lps", 0.0)))
	var vfx: ConduitDischargeVfx = _discharge_vfx.get(cid, null)
	if vfx == null and live_q <= ConduitDischargeVfx.Q_MIN_LPS:
		return  # never flowed — don't spawn a particle node for a dry culvert
	var samples := get_sample_points(cid)
	if samples.size() < 2:
		return
	var mouth: Vector3 = samples[samples.size() - 1]
	var dir: Vector3 = mouth - samples[samples.size() - 2]
	if vfx == null:
		vfx = ConduitDischargeVfx.new()
		vfx.name = "DischargeVfx_%s" % cid
		add_child(vfx)
		_discharge_vfx[cid] = vfx
	vfx.set_flow(delta, live_q, mouth, dir)


## ---- Buried-pipe depth cue (2026-10-12) -----------------------------------
## Conduits are x-ray by design (no depth test, so the CT bowl never hides a
## run); in the world a buried run glowed through the hill with no sense of
## depth. Every physical run now carries its BURIAL per vertex (UV2.x = ground
## height above the vertex), and a run under the ground anywhere wears
## `conduit_buried.gdshader` — faded, desaturated, dashed with depth — plus a
## dotted GROUND TRACE draped on the surface above the buried spans, so the
## eye reads where the pipe goes. Surface spans are unchanged. Light strings
## and conceptual flow runs opt out (never buried / their own shader).
const BURIAL_CUE_MIN_M := 0.1
const BURIAL_TRACE_RADIUS_M := 0.03
var _burial_traces: Dictionary = {}   ## conn_id -> MeshInstance3D
var _burial_max: Dictionary = {}      ## conn_id -> max burial (m), for the harness
static var _buried_shader: Shader = null


func _apply_burial_cue(cid: String, inst: MeshInstance3D, type_id: String,
		samples: PackedVector3Array, tint: Color, is_light: bool, use_flow: bool) -> void:
	_burial_max[cid] = 0.0
	if is_light or use_flow or inst == null or inst.mesh == null or samples.size() < 2:
		_remove_burial_trace(cid)
		return
	var mesh := inst.mesh as ArrayMesh
	if mesh == null or mesh.get_surface_count() < 1:
		_remove_burial_trace(cid)
		return
	var profile := _burial_profile(samples)
	var max_b := _apply_burial_trace(cid, type_id, samples, tint, profile)
	if max_b < BURIAL_CUE_MIN_M:
		# On the surface: the stock material, no trace.
		if inst.material_override is ShaderMaterial \
				and str(inst.get_meta("cond_mat_key", "")).begins_with("buried|"):
			inst.material_override = ConduitKinds.make_material(type_id, tint)
			inst.set_meta("cond_mat_key", "%s|%s" % [type_id, tint.to_html(true)])
		_remove_burial_trace(cid)
		return
	# Stamp UV2.x = burial per VERTEX from the per-SAMPLE profile: the tube's
	# rings ARE the samples and UV.y is the ring's along-fraction, so the
	# lookup is a table read — never a ground query per vertex.
	var arrays: Array = mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var uv2 := PackedVector2Array()
	uv2.resize(verts.size())
	var last := profile.size() - 1
	for vi in verts.size():
		var u := uvs[vi].y if vi < uvs.size() else 0.0
		var si := clampi(int(round(u * float(last))), 0, last)
		uv2[vi] = Vector2(profile[si], 0.0)
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	var rebuilt := ArrayMesh.new()
	rebuilt.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	for si in range(1, mesh.get_surface_count()):
		rebuilt.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(si))
	inst.mesh = rebuilt
	# The buried look.
	var key := "buried|%s|%s" % [type_id, tint.to_html(true)]
	if not (inst.material_override is ShaderMaterial) or str(inst.get_meta("cond_mat_key", "")) != key:
		if _buried_shader == null:
			_buried_shader = load("res://core/conduits/conduit_buried.gdshader") as Shader
		var meta: Dictionary = ConduitKinds.type_meta(type_id)
		var col: Color = meta.get("color", Color.WHITE) as Color
		if tint.a > 0.01:
			col = tint
		var sm := ShaderMaterial.new()
		sm.shader = _buried_shader
		sm.set_shader_parameter("base_color", col)
		sm.set_shader_parameter("roughness", float(meta.get("roughness", 0.7)))
		sm.set_shader_parameter("metallic", float(meta.get("metallic", 0.0)))
		sm.render_priority = 16
		inst.material_override = sm
		inst.set_meta("cond_mat_key", key)


## Burial per sample (ground height above it, m; 0 on or above the surface).
## Empty when the scene has no TerrainLoader: there the footing is a physics
## raycast per call, and a run's worth of them stalled the soak map's graph.
func _burial_profile(samples: PackedVector3Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if _main == null or TerrainSurfaceQuery.find_terrain_loader(_main) == null:
		return out
	out.resize(samples.size())
	for i in samples.size():
		var sp := samples[i]
		var g := ground_y_at(sp)
		out[i] = maxf((g - sp.y) if is_finite(g) else 0.0, 0.0)
	return out


## Burial profile + the ground TRACE for any physical run (tube or kit
## parts): returns the max burial (m) and records it for the harness.
func _apply_burial_trace(cid: String, type_id: String, samples: PackedVector3Array,
		tint: Color, profile: PackedFloat32Array = PackedFloat32Array()) -> float:
	_burial_max[cid] = 0.0
	if samples.size() < 2 or ConduitKinds.is_light_type(type_id):
		_remove_burial_trace(cid)
		return 0.0
	var burial := profile if profile.size() == samples.size() else _burial_profile(samples)
	if burial.size() != samples.size():
		_remove_burial_trace(cid)
		return 0.0
	var max_b := 0.0
	for i in samples.size():
		max_b = maxf(max_b, burial[i])
	_burial_max[cid] = max_b
	if max_b < BURIAL_CUE_MIN_M:
		_remove_burial_trace(cid)
		return max_b
	# The buried spans, lifted onto the surface, as a thin dashed tube with a
	# normal depth test (hidden by a hill in front, drawn on the ground above
	# the pipe).
	var trace_pts := PackedVector3Array()
	var on_ground := false
	for i in samples.size():
		var sp := samples[i]
		if burial[i] >= BURIAL_CUE_MIN_M * 0.5:
			var g := ground_y_at(sp)
			trace_pts.append(Vector3(sp.x, (g if is_finite(g) else sp.y + burial[i]) + 0.06, sp.z))
			on_ground = true
	if not on_ground or trace_pts.size() < 2:
		_remove_burial_trace(cid)
		return max_b
	var tmesh := _dotted_trace_mesh(trace_pts, BURIAL_TRACE_RADIUS_M)
	var trace: MeshInstance3D = _burial_traces.get(cid, null)
	if trace == null or not is_instance_valid(trace):
		trace = MeshInstance3D.new()
		trace.name = "Trace_%s" % cid
		trace.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(trace)
		_burial_traces[cid] = trace
	trace.mesh = tmesh
	if not (trace.material_override is StandardMaterial3D):
		var tm := StandardMaterial3D.new()
		tm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		tm.cull_mode = BaseMaterial3D.CULL_DISABLED
		tm.emission_enabled = true
		tm.emission_energy_multiplier = 1.5
		trace.material_override = tm
	var meta2: Dictionary = ConduitKinds.type_meta(type_id)
	var tcol: Color = tint if tint.a > 0.01 else (meta2.get("color", Color.WHITE) as Color)
	(trace.material_override as StandardMaterial3D).albedo_color = tcol
	(trace.material_override as StandardMaterial3D).emission = tcol
	return max_b


## A dotted line as ONE mesh surface. ConduitMeshBuilder._build_dashed_tube_mesh
## adds a SURFACE per dash, and a long buried run (hundreds of metres on the
## soak map) blew past Godot's 256-surface cap every frame — one add_surface
## error per dash per rebuild, and the capture died. The dashes are merged
## into single arrays here, and their count is capped by stretching the
## period, so the trace stays one draw whatever the run's length.
const TRACE_MAX_DASHES := 240
func _dotted_trace_mesh(pts: PackedVector3Array, radius: float) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if pts.size() < 2:
		return mesh
	var total := ConduitKinds.polyline_length_m(pts)
	var dash := 0.45
	var gap := 0.3
	var period := dash + gap
	if total / period > float(TRACE_MAX_DASHES):
		var k := (total / period) / float(TRACE_MAX_DASHES)
		dash *= k
		gap *= k
		period = dash + gap
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var at := 0.0
	while at < total - 0.01:
		var span := ConduitMeshBuilder._slice_polyline(pts, at, minf(at + dash, total))
		at += period
		if span.size() < 2:
			continue
		var part := ConduitMeshBuilder.build_tube(span, radius, 6)
		if part.get_surface_count() < 1:
			continue
		var arrs: Array = part.surface_get_arrays(0)
		var base := verts.size()
		verts.append_array(arrs[Mesh.ARRAY_VERTEX])
		norms.append_array(arrs[Mesh.ARRAY_NORMAL])
		uvs.append_array(arrs[Mesh.ARRAY_TEX_UV])
		var pi: PackedInt32Array = arrs[Mesh.ARRAY_INDEX]
		for i in pi.size():
			idx.append(pi[i] + base)
	if verts.is_empty():
		return mesh
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _remove_burial_trace(cid: String) -> void:
	var t: Variant = _burial_traces.get(cid, null)
	if t != null and is_instance_valid(t):
		(t as Node).queue_free()
	_burial_traces.erase(cid)


## Max burial (m) of a run's samples from its last rebuild (0 = on the surface).
func burial_max_for(cid: String) -> float:
	return float(_burial_max.get(cid, 0.0))


## The ground trace node of a buried run (null = none).
func burial_trace_for(cid: String) -> MeshInstance3D:
	var t: Variant = _burial_traces.get(cid, null)
	return t if (t != null and is_instance_valid(t)) else null


## The outlet sink this culvert ends at, when it has NO prop (so nothing else
## in 3D can be grabbed to move it); empty otherwise.
func _propless_outlet_sink_for(conn: Dictionary) -> Dictionary:
	if _model == null or str(conn.get("conduit_type", "")) != "culvert_pipe":
		return {}
	var tgt: Dictionary = _model.get_item(str(conn.get("target_item_id", "")))
	if tgt.is_empty():
		return {}
	var sp: Dictionary = tgt.get("specs", {}) as Dictionary
	if not bool(sp.get("outlet_sink", false)) or not str(sp.get("bound_prop_id", "")).is_empty():
		return {}
	return tgt


## Keep (or make) the END marker of a draft pipe at its mouth.
func _update_outlet_marker(cid: String, conn: Dictionary, type_id: String = "") -> void:
	var sink := _propless_outlet_sink_for(conn)
	if sink.is_empty():
		_remove_outlet_marker(cid)
		return
	var samples := get_sample_points(cid)
	if samples.size() < 2:
		return
	var mouth: Vector3 = samples[samples.size() - 1]
	var dir: Vector3 = mouth - samples[samples.size() - 2]
	var marker: OutletEndMarker = _outlet_markers.get(cid, null)
	if marker == null or not is_instance_valid(marker):
		marker = OutletEndMarker.new()
		marker.name = "OutletEnd_%s" % cid
		marker.conn_id = cid
		var parent: Node = _main if _main != null else get_parent()
		if parent == null:
			parent = self
		parent.add_child(marker)
		_outlet_markers[cid] = marker
	marker.sink_id = str(sink.get("id", ""))
	marker.siphon_id = str(conn.get("source_item_id", ""))
	if type_id.is_empty():
		type_id = ConduitKinds.derive_type_for_connection(conn)
	var od := ConduitKinds.outer_diameter_m(type_id, conn.get("conduit_style", {}) as Dictionary)
	marker.set_mouth(mouth, dir, (od * 0.5) if od > 0.0 else 0.1)


func _remove_outlet_marker(cid: String) -> void:
	var marker: Variant = _outlet_markers.get(cid, null)
	if marker != null and is_instance_valid(marker):
		(marker as Node).queue_free()
	_outlet_markers.erase(cid)


## The END marker of a connection ("" / null when it has none).
func outlet_marker_for(cid: String) -> OutletEndMarker:
	var m: Variant = _outlet_markers.get(cid, null)
	return m if (m != null and is_instance_valid(m)) else null


## True when a conduit pick on `cid` lands at the pipe's END, where the END
## marker lives: the crosshair ladder and the route controller must hand that
## pick to the marker (a drag there is "move the outlet", not "insert a pin").
func is_outlet_terminal_pick(cid: String, point: Vector3) -> bool:
	if cid.is_empty() or not is_finite(point.x) or _model == null:
		return false
	var conn: Dictionary = _model.get_connection(cid)
	if conn.is_empty() or _propless_outlet_sink_for(conn).is_empty():
		return false
	var samples := get_sample_points(cid)
	if samples.size() < 1:
		return false
	return samples[samples.size() - 1].distance_to(point) <= OUTLET_END_PICK_M


## Resolve global anchor for a graph item.
## Order: tagged port (handle) → conduit_anchor → bound prop → scene path → site.
static func anchor_global_for_item(item: Dictionary, tree: SceneTree,
		handle_id: String = "", main: Node = null) -> Vector3:
	if tree == null or item.is_empty():
		return Vector3.INF
	var main_node: Node = main
	if main_node == null:
		main_node = tree.current_scene
	# 1) Tagged connection port for this handle (or first port).
	var port_anchor := _port_anchor_for_item(item, handle_id, main_node)
	if is_finite(port_anchor.x):
		return port_anchor
	# 2/3/4) Bound prop or scene node with conduit_anchor children.
	var node := _resolve_item_node3d(item, tree, main_node)
	if node != null:
		var tagged := ConnectionPortDefs.find_anchor_node(node, handle_id)
		if tagged != null:
			return tagged.global_position
		return _anchor_from_node(node)
	# 5) Site plan fallback.
	return _site_anchor_for_item(item, main_node)


static func _port_anchor_for_item(item: Dictionary, handle_id: String,
		main: Node) -> Vector3:
	var info := resolve_port_binding(item, handle_id, main)
	return info.get("pos", Vector3.INF) as Vector3


## {port, model_root, pos, approach, outward} — empty port if unbound.
static func resolve_port_binding(item: Dictionary, handle_id: String,
		main: Node) -> Dictionary:
	var out := {
		"port": {},
		"model_root": null,
		"pos": Vector3.INF,
		"approach": Vector3.INF,
		"outward": Vector3.ZERO,
	}
	if main == null or item.is_empty():
		return out
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var prop_id := str(specs.get("bound_prop_id", ""))
	var ports := ConnectionPortDefs.resolve_ports_for_item(item, main)
	if ports.is_empty():
		return out
	var port := ConnectionPortDefs.find_port_for_handle(ports, handle_id)
	if port.is_empty() and handle_id.is_empty() and not ports.is_empty():
		port = ports[0] as Dictionary
	if port.is_empty():
		return out
	var prop: PlacedProp = null
	if not prop_id.is_empty():
		prop = PlacedPropRuntime.find_by_prop_id(main, prop_id)
	if prop == null:
		return out
	var model_root := prop.get_node_or_null("ModelRoot") as Node3D
	if model_root == null:
		model_root = prop
	var pos := ConnectionPortDefs.world_pos_for_port(port, model_root)
	var outward := ConnectionPortDefs.world_outward_for_port(port, model_root)
	var approach := ConnectionPortDefs.world_approach_point(port, model_root)
	out["port"] = port
	out["model_root"] = model_root
	out["pos"] = pos
	out["approach"] = approach
	out["outward"] = outward
	return out


static func _resolve_item_node3d(item: Dictionary, tree: SceneTree,
		main: Node) -> Node3D:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var prop_id := str(specs.get("bound_prop_id", ""))
	if not prop_id.is_empty() and main != null:
		var prop := PlacedPropRuntime.find_by_prop_id(main, prop_id)
		if prop != null:
			return prop
	var path := _scene_path_from_item(item)
	if path.is_empty():
		return null
	var node: Node = tree.root.get_node_or_null(NodePath(path))
	if node is Node3D and is_instance_valid(node):
		return node as Node3D
	return null


static func _site_anchor_for_item(item: Dictionary, main: Node) -> Vector3:
	if not GraphSiteLayout.has_site_coords(item):
		return Vector3.INF
	var center := Vector3.ZERO
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		var root_n: Node = (loop as SceneTree).root
		if root_n != null:
			var svc := root_n.get_node_or_null("SoiService")
			if svc != null and svc.has_method("world_center"):
				center = svc.call("world_center") as Vector3
	var site := GraphSiteLayout.site_xz(item)
	var wxz := GraphSiteLayout.site_to_world_xz(site, center)
	var gy := 0.0
	if item.has("elevation_m"):
		gy = float(item.get("elevation_m", 0.0))
	elif main != null and main.is_inside_tree():
		gy = TerrainSurfaceQuery.ground_height_at(main, wxz.x, wxz.y)
	return Vector3(wxz.x, gy + SITE_CLEARANCE_M, wxz.y)


static func _scene_path_from_item(item: Dictionary) -> String:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var p: String = str(specs.get("scene_device_path", ""))
	if not p.is_empty():
		return p
	return str(item.get("device_path", ""))


static func _anchor_from_node(node: Node) -> Vector3:
	if node is Node3D:
		var tagged := ConnectionPortDefs.find_anchor_node(node, "")
		if tagged != null:
			return tagged.global_position
		# Prefer mid-height of model AABB when available.
		var model := (node as Node3D).get_node_or_null("ModelRoot") as Node3D
		if model != null:
			var aabb := _mesh_aabb(model)
			if aabb.size.length_squared() > 1e-6:
				return model.to_global(aabb.get_center())
		return (node as Node3D).global_position + Vector3(0.0, 0.5, 0.0)
	return Vector3.INF


static func _mesh_aabb(root: Node3D) -> AABB:
	var acc := AABB()
	var any := false
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var local := mi.get_aabb()
		var xf: Transform3D = root.global_transform.affine_inverse() * mi.global_transform
		var world_local := xf * local
		if not any:
			acc = world_local
			any = true
		else:
			acc = acc.merge(world_local)
	return acc if any else AABB()


func build_control_points(conn: Dictionary) -> Array:
	var src := _model.get_item(str(conn.get("source_item_id", "")))
	var tgt := _model.get_item(str(conn.get("target_item_id", "")))
	var tree: SceneTree = null
	if is_inside_tree():
		tree = get_tree()
	elif Engine.get_main_loop() is SceneTree:
		tree = Engine.get_main_loop() as SceneTree
	if tree == null:
		return []
	var src_h := str(conn.get("source_handle_id", ""))
	var tgt_h := str(conn.get("target_handle_id", ""))
	var a: Vector3 = anchor_global_for_item(src, tree, src_h, _main)
	var b: Vector3 = anchor_global_for_item(tgt, tree, tgt_h, _main)
	if not is_finite(a.x) or not is_finite(b.x):
		return []
	var locked := bool(conn.get("route_locked", false))
	var type_id: String = ConduitKinds.derive_type_for_connection(conn)
	if ConduitRouteDispatch.uses_solver(conn, type_id):
		return _solver_control_points(conn, src, tgt, src_h, tgt_h, a, b, type_id, tree)
	# End/approach/seat resolution + the route-mode cascade now live in the shared
	# ConduitRouteDispatch so the drag preview and this committed build stay in
	# lockstep (see conduit_route_dispatch.gd). Committed routes always run the full
	# obstacle-aware A* (allow_astar = true).
	var ends := ConduitRouteDispatch.resolve_route_ends(a, b, src, tgt, src_h, tgt_h, type_id, _main)
	# Hang / kit-pipe pins are surface XYZ — never rebind to collider origins
	# (StarShade PropBody sits near the ground; resolving pin_path yanked runs).
	var resolve_pins := not ConduitKinds.supports_pin_edit(type_id)
	var wps: Array = ConduitKinds.waypoints_to_vectors(
		conn.get("route_3d", []) as Array, tree, resolve_pins) if locked else []
	var style_ov: Dictionary = conn.get("conduit_style", {}) as Dictionary
	return ConduitRouteDispatch.control_points(ends, type_id, style_ov, wps, locked,
		_cached_obstacles([]), true, SITE_CLEARANCE_M, Callable(self, "ground_y_at"))


## One run through ConduitRunSolver. Pins are vias whether the run is locked
## or not, and keep their heights. What the solver found (corners, flags) is
## kept per run for the views and the style modal (`run_info`).
func _solver_control_points(conn: Dictionary, src: Dictionary, tgt: Dictionary,
		src_h: String, tgt_h: String, a: Vector3, b: Vector3, type_id: String,
		tree: SceneTree) -> Array:
	var ends := ConduitRouteDispatch.resolve_route_ends(a, b, src, tgt, src_h, tgt_h,
		type_id, _main)
	var wps: Array = ConduitKinds.waypoints_to_vectors(
		conn.get("route_3d", []) as Array, tree, false)
	var style_ov: Dictionary = conn.get("conduit_style", {}) as Dictionary
	var info := {}
	var cid := str(conn.get("id", ""))
	var house_id := str(style_ov.get("house", ""))
	if house_id != "" and style_ov.has("plan_run"):
		var laid := _planned_house_run(cid, house_id, str(style_ov["plan_run"]), bool(conn.get("house_drain", false)))
		if laid.size() >= 2:
			return laid
	var pts := ConduitRouteDispatch.solver_points(ends, type_id, style_ov, wps, {
		"field": obstacle_field(), "ground_fn": Callable(self, "ground_y_at"),
		"info": info, "bundle_fn": _bundle_lookup.bind(cid),
		"house": house_ctx(house_id) if house_id != "" else {},
	})
	if bool(info.get("house", false)) and not cid.is_empty():
		_write_house_run_keys(cid, info)
	if not cid.is_empty():
		_run_info[cid] = info
		# The lane overrides are inputs too: dragging a lane re-lanes the bundle.
		var h := hash([info.get("raw_corners", PackedVector3Array()),
			int(style_ov.get("lane_index", -1)), bool(style_ov.get("lane_free", false))])
		if int(_raw_hash.get(cid, 0)) != h:
			_raw_hash[cid] = h
			_bundle_dirty = true
			_bundle_acc = 0.0
	return pts


# --- house runs (F-043 Phase 7) -------------------------------------------------
## A run the house's own wiring laid (HouseAutowire): its path is in the plan, so it is
## put into the world as it is. [] = the plan no longer has it.
func _planned_house_run(cid: String, house_id: String, key: String, drain: bool) -> Array:
	var ctx := house_ctx(house_id)
	var local: PackedVector3Array = (ctx.get("planned", {}) as Dictionary).get(key, PackedVector3Array())
	if local.size() < 2:
		return []
	var xf: Transform3D = ctx["xf"]
	var pts := PackedVector3Array()
	var out: Array = []
	for p: Vector3 in local:
		pts.append(xf * p)
		out.append(xf * p)
	if cid != "":
		var info := {"house": true, "house_inside": 1.0, "house_drain_out_m": 0.0, "corners": pts}
		if drain:
			info["invert_in_m"] = pts[0].y
			var low := INF                     # its last leg is the stack itself, which rises
			for p: Vector3 in pts:
				low = minf(low, p.y)
			info["invert_out_m"] = low
		_run_info[cid] = info
		if _raw_hash.erase(cid):
			_bundle_dirty = true
		_write_house_run_keys(cid, info)
	return out


## What a laid run depends on: where its house stands and the plan. 0 = the plan has no such run.
func _house_run_key(house_id: String, run_key: String) -> int:
	var frame := Engine.get_process_frames()
	var e: Array = _house_keys.get(house_id, [])
	if e.is_empty() or int(e[0]) != frame:
		var ctx := house_ctx(house_id)
		e = [frame, 0, {}]
		if not ctx.is_empty():
			e = [frame, hash([ctx["xf"], int((_house_ctx_cache[house_id] as Dictionary)["sig"])]), ctx["planned"]]
		_house_keys[house_id] = e
	return int(e[1]) if (e[2] as Dictionary).has(run_key) else 0


var _house_keys: Dictionary = {}           ## house prop id -> [frame, key, its laid runs]


## Draws a house run as what it is (HouseRunMesh): pipe with elbows, or bent cable.
func _rebuild_house_run(cid: String, conn: Dictionary, type_id: String, style: Dictionary, control: Array) -> void:
	PipePartsAssembler.clear(self, cid)
	CulvertAssembler.clear(self, cid)
	_parts_active.erase(cid)
	_clear_fittings(cid)
	_fitting_sig.erase(cid)
	var pts: PackedVector3Array = run_info(cid).get("corners", PackedVector3Array()) as PackedVector3Array
	if pts.size() < 2:
		pts = _control_signature(control)
	var inst: MeshInstance3D = _instances.get(cid, null)
	if inst == null or not is_instance_valid(inst):
		inst = MeshInstance3D.new()
		inst.name = "Conduit_%s" % cid
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inst.visibility_range_end = VISIBILITY_RANGE_M
		inst.visibility_range_end_margin = 8.0
		add_child(inst)
		_instances[cid] = inst
	var opts := {"real": HouseRunMesh.is_real(conn), "service": ServicePalette.color_for(conn), "tee": str(style.get("tee", ""))}
	inst.mesh = HouseRunMesh.build(pts, type_id, style, opts)
	inst.material_override = HouseRunMesh.material(HouseRunMesh.look_of(type_id, style, opts["real"], opts["service"]))
	inst.set_meta("cond_mat_key", "house")
	inst.transparency = 0.0
	inst.visible = true
	_sample_cache[cid] = pts
	_sample_rev += 1
	_sync_light_runtime(cid, conn, type_id, {"bulb_positions": PackedVector3Array()}, inst)
	_apply_severed_state(cid, bool(conn.get("severed", false)))
	var arc := ConduitKinds.polyline_length_m(pts)
	_write_length_back(cid, arc)
	_run_labels_node().set_run(cid, pts, arc, type_id)


var _house_ctx_cache: Dictionary = {}     ## house prop id -> {sig, ctx}
var _house_xray := {}                      ## {house, centre, radius} while on
var _house_xray_forced := false            ## the x-ray is showing runs while 3D wires are off
var _house_xray_hid: Array = []            ## nodes hidden for it (everything but the house's runs)


## What a run inside house `house_id` is solved with: its frame, zones and lines,
## and where each fixture's cavity is. Cached on the plan, so moving or turning the
## house changes only `xf` (the local solve is a memo hit).
func house_ctx(house_id: String) -> Dictionary:
	if _main == null or house_id.is_empty():
		return {}
	var prop := PlacedPropRuntime.find_by_prop_id(_main, house_id)
	if prop == null:
		return {}
	var mr := prop.get_node_or_null("ModelRoot") as Node3D
	var xf := (mr.global_transform if mr != null else prop.global_transform)
	var rec := PlacedPropService.get_prop_record(_main, house_id)
	var bs: Variant = rec.get("building_spec")
	if not (bs is Dictionary) or not HouseSync.has_plan(bs as Dictionary):
		return {}
	xf = HouseInteriorBuilder.plan_xf(xf, bs as Dictionary)
	var ent: Dictionary = _house_ctx_cache.get(house_id, {})
	var raw: Variant = (bs as Dictionary).get("plan", {})
	var now := Time.get_ticks_msec()
	# Every run of the house asks: the plan is read through a few times a second, not once a run.
	var seen := not ent.is_empty() and now - int(ent["seen_ms"]) < 250 and is_same(ent["raw"], raw)
	var sig := int(ent["sig"]) if seen else hash(JSON.stringify(raw))
	if ent.is_empty() or int(ent.get("sig", 0)) != sig:
		var doc := HouseDoc.normalize(((bs as Dictionary)["plan"] as Dictionary).duplicate(true))
		var zs := HouseZones.zones(doc, HouseZones.roof_fn_for(bs as Dictionary, doc),
			str((bs as Dictionary).get("foundation", "slab")))
		var cav: Array = []
		for e: Dictionary in HouseFixtures.all(doc):
			var ps := HouseFixtures.pose(doc, int(e["storey"]), e["fx"] as Dictionary)
			if not ps.is_empty():
				cav.append([ps["pos"], ps["cavity"]])
		var planned := {}
		for r_v: Variant in doc.get("runs", []):
			planned[str((r_v as Dictionary)["key"])] = HouseAutowire.path_of(r_v as Dictionary)
		ent = {"sig": sig, "ctx": {"zones": zs, "zones_key": HouseZones.key_of(doc, bs as Dictionary),
			"lines": HouseZones.lines(doc, zs), "cavities": cav, "planned": planned}}
		_house_ctx_cache[house_id] = ent
	if not seen:
		ent["seen_ms"] = now
	ent["raw"] = raw
	var ctx: Dictionary = (ent["ctx"] as Dictionary).duplicate()
	ctx["xf"] = xf
	return ctx


## Stamps what a house run says about itself on its connection: the pipe's two
## inverts (the drain check reads them) and how much of it left the structure.
func _write_house_run_keys(cid: String, info: Dictionary) -> void:
	if _model == null:
		return
	var conn := _model.get_connection(cid)
	if conn.is_empty():
		return
	var patch := {"house_inside": snappedf(float(info.get("house_inside", 1.0)), 0.001),
		"house_drain_out_m": snappedf(float(info.get("house_drain_out_m", 0.0)), 0.001)}
	if info.has("invert_in_m"):
		patch["invert_in_m"] = info["invert_in_m"]
		patch["invert_out_m"] = info["invert_out_m"]
	var same := true
	for k: String in patch:
		if absf(float(conn.get(k, NAN) if conn.has(k) else NAN) - float(patch[k])) > 0.005 \
				or not conn.has(k):
			same = false
	if same:
		return
	var was := _updating_model
	_updating_model = true
	_model.update_connection(cid, patch)
	_updating_model = was


## The x-ray look for one house (F-043 Phase 4): every run of the house that
## reaches within `radius` of `centre` is redrawn over the walls in its service
## colour, fattened a little so a thin cable reads, fading out at the
## radius (core/house/house_xray_run.gdshader). An empty id turns it off. Called
## on a key press / release or a view change, never per frame.
func set_house_xray(house_id: String, centre: Vector3, radius: float) -> void:
	_house_xray = {"house": house_id, "centre": centre, "radius": radius} if house_id != "" else {}
	# Put back whatever an earlier peek hid.
	for n: Variant in _house_xray_hid:
		if is_instance_valid(n):
			(n as Node3D).visible = true
	_house_xray_hid.clear()
	_house_xray_forced = false
	var shown: Dictionary = {}
	for cid: Variant in _instances.keys():
		var inst := _instances[cid] as MeshInstance3D
		if inst == null or not is_instance_valid(inst) or _model == null:
			continue
		var conn := _model.get_connection(str(cid))
		var st: Dictionary = conn.get("conduit_style", {}) as Dictionary if not conn.is_empty() else {}
		if str(st.get("house", "")) == "":
			continue
		var on := not _house_xray.is_empty() and str(st["house"]) == house_id and inst.mesh != null
		if on:
			# the run's vertices are world space: its box against the sphere
			var box := inst.global_transform * inst.mesh.get_aabb()
			on = box.grow(radius).has_point(centre)
		if on:
			var mat := house_xray_material(house_run_color(conn))
			mat.set_shader_parameter("xray_centre", centre)
			mat.set_shader_parameter("xray_radius", radius)
			inst.material_overlay = mat
			shown[inst] = true
		elif is_house_xray_overlay(inst.material_overlay) or _house_xray.is_empty():
			inst.material_overlay = null
	# Runs are hidden in first person unless "Show 3D wires" is on. The x-ray shows
	# this house's runs anyway, and nothing else of the manager's.
	if not shown.is_empty() and not (_global_visible or _preview_visible):
		_house_xray_forced = true
		for c: Node in get_children():
			var n3 := c as Node3D
			if n3 != null and n3.visible and not shown.has(n3):
				n3.visible = false
				_house_xray_hid.append(n3)
	_refresh_world_visibility()


const HOUSE_XRAY_SHADER := "res://core/house/house_xray_run.gdshader"


## Is this material the x-ray overlay of a house run (drawn with no depth test)?
static func is_house_xray_overlay(mat: Material) -> bool:
	return mat != null and mat.has_meta("house_xray")


## The x-ray overlay of one service colour (one pass).
func house_xray_material(c: Color) -> ShaderMaterial:
	var key := "hx|%s" % c.to_html()
	if not _lens_mats.has(key):
		var sh := load(HOUSE_XRAY_SHADER) as Shader
		var core := ShaderMaterial.new()
		core.shader = sh
		core.set_shader_parameter("run_color", Vector3(c.r, c.g, c.b))
		core.set_meta("house_xray", true)
		_lens_mats[key] = core
	return _lens_mats[key]


func house_xray_state() -> Dictionary:
	return _house_xray.duplicate()


## The colour a house run shows: its service's, or the real pipe's or cable's. Black pipe is
## lifted a little so the x-ray can show it.
static func house_run_color(conn: Dictionary) -> Color:
	var c: Color = HouseRunMesh.look_of(ConduitKinds.derive_type_for_connection(conn),
		conn.get("conduit_style", {}) as Dictionary, HouseRunMesh.is_real(conn), ServicePalette.color_for(conn))["pipe"]
	return c.lightened(0.14) if c.get_luminance() < 0.1 else c


## The bundler's lane for a run, if it was worked out from these corners.
func _bundle_lookup(raw: PackedVector3Array, cid: String) -> Dictionary:
	if cid.is_empty() or not _bundles.has(cid):
		return {}
	var b: Dictionary = _bundles[cid]
	if int(b.get("raw", 0)) != hash(raw):
		return {}
	return b


## Every solver run's lane, worked out together; the runs whose lane changed
## are rebuilt (their next build picks the lane up through _bundle_lookup).
func _run_bundles() -> void:
	_bundle_dirty = false
	if _model == null:
		return
	var runs: Array = []
	for cid: Variant in _run_info:
		var info: Dictionary = _run_info[cid]
		if not info.has("raw_corners"):
			continue
		var conn := _model.get_connection(str(cid))
		if conn.is_empty() or not _instances.has(str(cid)):
			continue
		var st: Dictionary = conn.get("conduit_style", {}) as Dictionary
		runs.append({"id": str(cid), "corners": info["raw_corners"], "od": float(info.get("od", 0.03)),
			"bend_r": float(info.get("bend_r", 0.1)), "service": ServicePalette.service_for(conn),
			"lane_index": int(st.get("lane_index", -1)), "lane_free": bool(st.get("lane_free", false))})
	var res := ConduitBundler.bundle(runs, {"field": obstacle_field()})
	var changed: Array = []
	for r: Dictionary in runs:
		var cid := str(r["id"])
		var e: Dictionary = res.get(cid, {})
		var raw_h := hash(r["corners"])
		if e.is_empty() or int(e.get("lanes", 1)) < 2:
			if _bundles.has(cid):
				_bundles.erase(cid)
				changed.append(cid)
			continue
		var nb := {"raw": raw_h, "corners": e["corners"], "radii": e["radii"],
			"lane": int(e["lane"]), "lanes": int(e["lanes"]), "bundle": str(e["bundle"])}
		var old: Dictionary = _bundles.get(cid, {})
		if old.is_empty() or int(old.get("raw", 0)) != raw_h \
				or (old["corners"] as PackedVector3Array) != (nb["corners"] as PackedVector3Array) \
				or (old["radii"] as PackedFloat64Array) != (nb["radii"] as PackedFloat64Array):
			_bundles[cid] = nb
			changed.append(cid)
	for cid: String in changed:
		force_remesh(cid)


## The bundle a run is in ({} = none): {lane, lanes, bundle, members}.
func bundle_of(conn_id: String) -> Dictionary:
	if not _bundles.has(conn_id):
		return {}
	var b: Dictionary = _bundles[conn_id]
	var members: Array = []
	for cid: Variant in _bundles:
		if str((_bundles[cid] as Dictionary).get("bundle", "")) == str(b.get("bundle", "")):
			members.append(str(cid))
	members.sort_custom(func(x: String, y: String) -> bool:
		return int(_bundles[x]["lane"]) < int(_bundles[y]["lane"]))
	return {"lane": int(b["lane"]), "lanes": int(b["lanes"]), "bundle": str(b["bundle"]),
		"members": members}


## What the solver last said about a run: {corners, flags, stub_a, stub_b,
## bend_r, od}. Empty for runs on the old routers.
func run_info(conn_id: String) -> Dictionary:
	return _run_info.get(conn_id, {}) as Dictionary


## The sharp corners of a run (solver runs), else its sample polyline.
func run_corners(conn_id: String) -> PackedVector3Array:
	var info := run_info(conn_id)
	if info.has("corners"):
		return info["corners"] as PackedVector3Array
	return get_sample_points(conn_id)


## Placed props and buildings as the solver sees them. Rebuilt when the
## obstacle cache is invalidated or the placed props change (checked every
## FIELD_CHECK_S).
func obstacle_field() -> ConduitObstacleField:
	if _field == null or not _field_valid:
		_field = ConduitObstacleField.from_scene(_main, Callable(self, "ground_y_at"))
		_field_valid = true
	return _field


func _props_signature() -> int:
	if _main == null:
		return 0
	var loader := _main.get_node_or_null("TerrainLoader")
	if loader == null or not loader.has_method("placed_prop_records"):
		return 0
	var parts: Array = []
	for r: Variant in loader.call("placed_prop_records") as Array:
		if r is Dictionary:
			var d: Dictionary = r
			parts.append([str(d.get("id", "")), snappedf(float(d.get("x", 0.0)), 0.05),
				snappedf(float(d.get("z", 0.0)), 0.05), snappedf(float(d.get("yaw", 0.0)), 0.5),
				snappedf(float(d.get("y_offset", 0.0)), 0.05), bool(d.get("packed", false))])
	return parts.hash()


## Sparse chain: [port_a,] approach_a, leave_shoulder, pins…, arrive_shoulder, approach_b [,port_b].
## Leave/arrive shoulders keep port↔approach colinear so kit elbows land before the stub.
static func _approach_chain(port_a: Vector3, port_b: Vector3,
		a_route: Vector3, b_route: Vector3, wps: Array,
		seat_a: bool, seat_b: bool, out_a: Vector3, out_b: Vector3,
		shoulder_m: float = 0.22) -> Array:
	var chain: Array = []
	if seat_a:
		chain.append(port_a)
	chain.append(a_route)
	if seat_a and out_a.length_squared() > 1e-8:
		chain.append(a_route + out_a.normalized() * shoulder_m)
	for wp: Variant in wps:
		if wp is Vector3:
			chain.append(wp as Vector3)
	if seat_b and out_b.length_squared() > 1e-8:
		chain.append(b_route + out_b.normalized() * shoulder_m)
	chain.append(b_route)
	if seat_b:
		chain.append(port_b)
	return chain


## Seat true ports onto a mid path between approaches. When `legalize`, force
## leave/arrive along outward then run PipeFittingExpander so seat corners stay kit-legal.
static func _seat_approaches_legal(port_a: Vector3, port_b: Vector3, mid: Array,
		seat_a: bool, seat_b: bool, out_a: Vector3, out_b: Vector3,
		legalize: bool, fit_step: float, shoulder_m: float = 0.22) -> Array:
	var step := fit_step if fit_step > 0.5 else 45.0
	var pts: Array = []
	for p: Variant in mid:
		if p is Vector3:
			pts.append(p as Vector3)
	if pts.is_empty():
		# No mid path — fall back to a straight run between the two ports.
		pts = [port_a, port_b]
	# Force leave along +outward_a so port→approach→leave is colinear.
	if seat_a and out_a.length_squared() > 1e-8 and pts.size() >= 1:
		var oa := out_a.normalized()
		var approach_a: Vector3 = pts[0] as Vector3
		var need_leave := true
		if pts.size() >= 2:
			var d1: Vector3 = (pts[1] as Vector3) - approach_a
			if d1.length_squared() > 1e-8 and d1.normalized().dot(oa) > 0.85:
				need_leave = false
		if need_leave:
			var leave := approach_a + oa * shoulder_m
			var rest: Array = [leave]
			for i: int in range(1, pts.size()):
				rest.append(pts[i])
			if legalize:
				var exp := PipeFittingExpander.expand(rest, step)
				pts = [approach_a]
				for p: Vector3 in exp:
					if pts.is_empty() \
							or (pts[pts.size() - 1] as Vector3).distance_to(p) > 0.02:
						pts.append(p)
			else:
				var rebuilt_leave: Array = [approach_a, leave]
				for i: int in range(1, pts.size()):
					rebuilt_leave.append(pts[i])
				pts = rebuilt_leave
	# Force arrive along −outward_b (from free space into the socket).
	if seat_b and out_b.length_squared() > 1e-8 and pts.size() >= 1:
		var ob := out_b.normalized()
		var approach_b: Vector3 = pts[pts.size() - 1] as Vector3
		var need_arrive := true
		if pts.size() >= 2:
			var d_in: Vector3 = approach_b - (pts[pts.size() - 2] as Vector3)
			if d_in.length_squared() > 1e-8 and d_in.normalized().dot(-ob) > 0.85:
				need_arrive = false
		if need_arrive:
			var arrive := approach_b + ob * shoulder_m
			var head: Array = []
			for i: int in range(pts.size() - 1):
				head.append(pts[i])
			head.append(arrive)
			if legalize:
				var exp2 := PipeFittingExpander.expand(head, step)
				pts = []
				for p: Vector3 in exp2:
					pts.append(p)
				pts.append(approach_b)
			else:
				pts = head
				pts.append(approach_b)
	var seated := _with_port_seats(port_a, port_b, pts, seat_a, seat_b)
	if legalize and seated.size() >= 3:
		var packed := PackedVector3Array()
		for p: Variant in seated:
			if p is Vector3:
				packed.append(p as Vector3)
		return _packed_to_array(PipeFittingExpander.legalize_corners(packed, step))
	return seated


## Prepend/append true port seats so the final segments run along −outward.
static func _with_port_seats(port_a: Vector3, port_b: Vector3, mid: Array,
		seat_a: bool, seat_b: bool) -> Array:
	var out: Array = []
	if seat_a:
		out.append(port_a)
	for p: Variant in mid:
		if p is Vector3:
			var v: Vector3 = p as Vector3
			if out.is_empty() or (out[out.size() - 1] as Vector3).distance_to(v) > 0.02:
				out.append(v)
	if seat_b:
		if out.is_empty() or (out[out.size() - 1] as Vector3).distance_to(port_b) > 0.02:
			out.append(port_b)
	if out.size() < 2:
		return [port_a, port_b]
	return out


## Unlocked A* path on a *local* A–B corridor (soft elbows). Empty → caller
## falls back to ConduitPipesRouter.
func autoroute_points(a: Vector3, b: Vector3,
		elbow_radius_frac: float = ConduitPipesRouter.DEFAULT_ELBOW_FRAC) -> Array:
	var packed := ConduitAStar.route_local(
		a, b, _cached_obstacles([]), elbow_radius_frac, SITE_CLEARANCE_M)
	return _packed_to_array(packed)


## Public accessor for the cached prop-obstacle set — lets the drag preview
## (conduit_route_controller) feed the SAME obstacles the committed route uses into
## ConduitRouteDispatch, so a settled preview bends around props exactly like the
## wire it commits to. Cheap: hits the shared cache (rebuilt only on invalidation).
func route_obstacles() -> Array:
	return _cached_obstacles([])


## Site clearance the route A* uses — exposed so the preview can call the shared
## dispatch with the same value.
func route_site_clearance_m() -> float:
	return SITE_CLEARANCE_M


static func _packed_to_array(packed: PackedVector3Array) -> Array:
	var out: Array = []
	for p: Vector3 in packed:
		out.append(p)
	return out


func _soi_center() -> Vector3:
	var svc := _autoload("SoiService")
	if svc != null and svc.has_method("world_center"):
		return svc.call("world_center") as Vector3
	return Vector3.ZERO


## Clear manual 3D waypoints and re-run A* / pipes. Keeps site_waypoints (2D).
func reset_autoroute(conn_id: String) -> void:
	if _model == null or conn_id.is_empty():
		return
	_updating_model = true
	_model.update_connection(conn_id, {
		"route_3d": [],
		"route_locked": false,
	})
	_updating_model = false
	force_remesh(conn_id)


## Force a remesh of one connection (style modal Apply / kit size change).
## Bypasses the cheap dirty-key short-circuit so Sch40 elbows always reseat.
func force_remesh(conn_id: String) -> void:
	if _model == null or conn_id.is_empty():
		return
	_last_anchors.erase(conn_id)
	_last_cheap.erase(conn_id)
	var conn := _model.get_connection(conn_id)
	if conn.is_empty():
		return
	# Focused Lab culvert AND explicitly-visible conns remesh even when the
	# global 3D wires toggle is off.
	if not _global_visible and conn_id != _focus_id \
			and conn.get("visible_3d") != true:
		return
	if not _model.connection_is_3d_routable(conn):
		return
	_explicit_seen = _explicit_seen or conn.get("visible_3d") == true
	set_process(true)
	_rebuild_if_dirty(conn, true)


func _site_to_world(site: Vector2) -> Vector2:
	return GraphSiteLayout.site_to_world_xz(site, _soi_center())


## Grab-and-plug: create a new graph connection from a ConduitPlugLogic spec and
## immediately build its 3D wire. Returns the new connection id (or "").
func create_plug_connection(spec: Dictionary) -> String:
	if _model == null:
		return ""
	var si := str(spec.get("source_item_id", ""))
	var ti := str(spec.get("target_item_id", ""))
	if si.is_empty() or ti.is_empty() or si == ti:
		return ""
	if _model.get_item(si).is_empty() or _model.get_item(ti).is_empty():
		return ""
	var conn: Dictionary = spec.duplicate(true)
	conn.erase("id")  # let the model mint a fresh id
	_updating_model = true
	_model.add_connection(conn)
	_updating_model = false
	var cid := str(conn.get("id", ""))
	if cid.is_empty():
		return ""
	_last_anchors.erase(cid)
	_last_cheap.erase(cid)
	var live := _model.get_connection(cid)
	if not live.is_empty() and _global_visible:
		_rebuild_if_dirty(live, true)
	return cid


## All live in-world connection ports as plug-hits for ConduitPlugLogic:
## [{port, world_pos, item_id}] — resolved from every graph item bound to a placed
## prop (reuses ConnectionPortDefs port resolution + marker transforms).
## Every port of every placed graph item in world space. The plug drag asks
## this on every physics tick; the answer only changes when props move, so it
## is held for GATHER_PORTS_MS (and dropped when the graph's structure changes).
const GATHER_PORTS_MS := 125
var _ports_cache: Array = []
var _ports_cache_ms: int = -100000
var _ports_cache_key: String = ""


func gather_world_ports() -> Array:
	if _model == null:
		return []
	var key := "%d|%d|%d" % [_model.struct_rev,
		_model.items.size(), ConnectionPortDefs.revision]
	var now := Time.get_ticks_msec()
	if key == _ports_cache_key and now - _ports_cache_ms < GATHER_PORTS_MS:
		return _ports_cache
	_ports_cache = _gather_world_ports_now()
	_ports_cache_key = key
	_ports_cache_ms = now
	return _ports_cache


func _gather_world_ports_now() -> Array:
	var out: Array = []
	for it: Dictionary in _model.items:
		var specs: Dictionary = it.get("specs", {}) as Dictionary
		var pid := str(specs.get("bound_prop_id", ""))
		if pid.is_empty():
			continue
		var prop := PlacedPropRuntime.find_by_prop_id(_main, pid)
		if prop == null:
			continue
		var model_root := prop.get_node_or_null("ModelRoot") as Node3D
		if model_root == null:
			continue
		var ports: Array = ConnectionPortDefs.resolve_ports_for_item(it, _main)
		for p: Variant in ports:
			if not (p is Dictionary):
				continue
			var wp: Vector3 = ConnectionPortDefs.world_pos_for_port(p as Dictionary, model_root)
			if not is_finite(wp.x):
				continue
			out.append({"port": p, "world_pos": wp, "item_id": str(it.get("id", ""))})
	return out


func preview_mesh(control_points: Array, type_id: String) -> Dictionary:
	var ground_fn := Callable()
	if ConduitKinds.is_ground_drape_type(type_id):
		ground_fn = Callable(self, "ground_y_at")
	return ConduitMeshBuilder.build(control_points, type_id,
		ConduitMeshBuilder.DEFAULT_SEGMENTS_PER_SPAN, ground_fn)


## Cheap dirty key: endpoints + lock/type/style — no pathfind.
func _cheap_dirty_key(conn: Dictionary) -> String:
	var tree: SceneTree = null
	if is_inside_tree():
		tree = get_tree()
	elif Engine.get_main_loop() is SceneTree:
		tree = Engine.get_main_loop() as SceneTree
	if tree == null or _model == null:
		return ""
	var own: Dictionary = conn.get("conduit_style", {}) as Dictionary
	if own.has("plan_run"):
		var hk := _house_run_key(str(own.get("house", "")), str(own["plan_run"]))
		if hk != 0:
			return "house|%d|%d|%s|%s" % [hk, own.hash(), str(conn.get("conduit_type", "")), str(conn.get("kind", ""))]
	var src := _model.get_item(str(conn.get("source_item_id", "")))
	var tgt := _model.get_item(str(conn.get("target_item_id", "")))
	var a: Vector3 = anchor_global_for_item(
		src, tree, str(conn.get("source_handle_id", "")), _main)
	var b: Vector3 = anchor_global_for_item(
		tgt, tree, str(conn.get("target_handle_id", "")), _main)
	var type_id: String = ConduitKinds.derive_type_for_connection(conn)
	var style_ov: Dictionary = conn.get("conduit_style", {}) as Dictionary
	# site_waypoints intentionally omitted — 2D site bends do not dirty 3D mesh.
	# Hash route_3d (not just count) so hang-edit pin moves rebuild the mesh.
	var route_key := str((conn.get("route_3d", []) as Array).hash())
	var kit_id := ConduitKinds.pipe_kit_id(type_id, style_ov)
	var kit_rev := 0
	if not kit_id.is_empty():
		if ConduitKinds.uses_culvert_kit(type_id):
			var ckit := _get_culvert_kit(kit_id)
			if ckit != null:
				kit_rev = ckit.revision
		else:
			var kit := _get_pipe_kit(kit_id)
			if kit != null:
				kit_rev = kit.revision
	var field_key := 0
	if ConduitRouteDispatch.uses_solver(conn, type_id) and is_finite(a.x) and is_finite(b.x):
		var mn := Vector2(minf(a.x, b.x), minf(a.z, b.z)) - Vector2.ONE * 12.0
		var mx := Vector2(maxf(a.x, b.x), maxf(a.z, b.z)) + Vector2.ONE * 12.0
		field_key = obstacle_field().fingerprint_xz(mn, mx)
	return "%s|%s|%d|%s|%s|%s|%d|%s|%d|%d|%s" % [
		_v3_key(a), _v3_key(b),
		1 if bool(conn.get("route_locked", false)) else 0,
		type_id,
		str(style_ov.hash()) if not style_ov.is_empty() else "",
		route_key,
		_astar_gen,
		kit_id,
		kit_rev,
		field_key,
		str(conn.get("route_solver", "")),
	]


static func _v3_key(v: Vector3) -> String:
	# Quantize to ~2 cm so tiny jitter doesn't remesh every frame.
	return "%.2f,%.2f,%.2f" % [v.x, v.y, v.z]


func _rebuild_if_dirty(conn: Dictionary, force: bool = false) -> void:
	var cid: String = str(conn.get("id", ""))
	if cid.is_empty():
		return
	var cheap := _cheap_dirty_key(conn)
	if not force and _last_cheap.get(cid, "") == cheap and _instances.has(cid):
		_apply_severed_state(cid, bool(conn.get("severed", false)))
		return
	var control := build_control_points(conn)
	if control.size() < 2:
		_remove_instance(cid)
		_last_cheap.erase(cid)
		return
	var severed: bool = bool(conn.get("severed", false))
	var type_id: String = ConduitKinds.derive_type_for_connection(conn)
	var style_ov: Dictionary = conn.get("conduit_style", {}) as Dictionary
	var glow_on := ConduitKinds.resolve_flow_glow(conn, type_id, _global_flow_glow)
	var sig := _control_signature(control)
	var style_hash := str(style_ov.hash()) if not style_ov.is_empty() else ""
	var glow_key := "%s|%s|%d|%s" % [cid, type_id, 1 if glow_on else 0, style_hash]
	var geom_same := _last_anchors.has(cid) and (_last_anchors[cid] as PackedVector3Array) == sig
	var glow_same := str(get_meta("_glow_%s" % cid, "")) == glow_key
	_last_cheap[cid] = cheap
	if geom_same and glow_same and _instances.has(cid):
		_apply_severed_state(cid, severed)
		return
	_last_anchors[cid] = sig
	set_meta("_glow_%s" % cid, glow_key)
	var tint := Color(0, 0, 0, 0)
	if style_ov.has("color"):
		tint = style_ov["color"] as Color
	elif ConduitKinds.is_conceptual_type(type_id):
		tint = ConduitKinds.flow_tint_for_connection(conn)
	if str(style_ov.get("house", "")) != "":
		_rebuild_house_run(cid, conn, type_id, style_ov, control)
		return
	# ABS DWV (etc.): assemble real straight + elbow GLB parts when the kit loads.
	if _try_rebuild_pipe_parts(cid, conn, type_id, control, tint, severed):
		_apply_burial_trace(cid, type_id, get_sample_points(cid), tint)
		return
	PipePartsAssembler.clear(self, cid)
	CulvertAssembler.clear(self, cid)
	_parts_active.erase(cid)
	# A solver run of kit pipe whose elbows could not be seated (a leg shorter
	# than two elbow takeouts) is drawn as a bent tube, not a sharp one.
	if ConduitKinds.uses_pipe_kit(type_id) and run_info(cid).has("corners"):
		var fil := ConduitFillet.apply(run_info(cid)["corners"] as PackedVector3Array,
			float(run_info(cid).get("bend_r", 0.05)))
		control = _packed_to_array(fil["points"] as PackedVector3Array)
	var bp := mesh_build_params(conn, type_id, style_ov)
	var ground_fn: Callable = bp["ground_fn"]
	var rm: String = bp["rm"]
	var is_pipes: bool = bp["is_pipes"]
	var mesh_style: Dictionary = bp["mesh_style"]
	var is_light: bool = bp["is_light"]
	var is_contour: bool = bp["is_contour"]
	var segs: int = bp["segs"]
	var built: Dictionary
	if is_light:
		built = ConduitMeshBuilder.build_light_string(control, type_id, segs, ground_fn, mesh_style)
	else:
		built = ConduitMeshBuilder.build(control, type_id, segs, ground_fn, mesh_style)
	var use_flow := ConduitKinds.is_conceptual_type(type_id) or glow_on \
			or bool(style_ov.get("use_flow_shader", false))
	# Quiet conceptual: low emission, no marching pulse unless glow/focus.
	var flow_str := 0.0
	if glow_on:
		flow_str = float(style_ov.get("flow_strength_default", 0.7))
	elif ConduitKinds.is_conceptual_type(type_id):
		flow_str = 0.0
	var emission := float(style_ov.get("emission_energy",
		0.55 if ConduitKinds.is_conceptual_type(type_id) else 1.6))
	if glow_on:
		emission = maxf(emission, 1.8)
	var inst: MeshInstance3D = _instances.get(cid, null)
	if inst == null or not is_instance_valid(inst):
		inst = MeshInstance3D.new()
		inst.name = "Conduit_%s" % cid
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inst.visibility_range_end = VISIBILITY_RANGE_M
		inst.visibility_range_end_margin = 8.0
		add_child(inst)
		_instances[cid] = inst
	inst.mesh = built.get("mesh", null)
	if use_flow:
		var sm: ShaderMaterial
		if inst.material_override is ShaderMaterial:
			sm = inst.material_override as ShaderMaterial
			ConduitKinds.apply_flow_material_params(
				sm, type_id, tint, flow_str, 1.0, emission)
		else:
			sm = ConduitKinds.make_flow_material(type_id, tint, flow_str, 1.0)
			sm.set_shader_parameter("emission_boost", emission)
			inst.material_override = sm
		if style_ov.has("flow_color"):
			sm.set_shader_parameter("flow_color", style_ov["flow_color"])
	else:
		# Reuse the StandardMaterial3D across rebuilds — make_material() is a pure
		# function of (type_id, tint), so only reallocate when those change (a
		# fresh material every remesh churned the heap during follow/drag).
		var mat_key := "%s|%s" % [type_id, tint.to_html(true)]
		if not (inst.material_override is StandardMaterial3D) \
				or str(inst.get_meta("cond_mat_key", "")) != mat_key:
			inst.material_override = ConduitKinds.make_material(type_id, tint)
			inst.set_meta("cond_mat_key", mat_key)
	inst.transparency = 0.0
	inst.visible = true
	var samples: PackedVector3Array = built.get("sample_points", PackedVector3Array())
	_sample_cache[cid] = samples
	_sample_rev += 1
	_apply_burial_cue(cid, inst, type_id, samples, tint, is_light, use_flow)
	_sync_light_runtime(cid, conn, type_id, built, inst)
	_sync_end_fittings(cid, conn, type_id, control, samples)
	_apply_severed_state(cid, severed)
	var arc: float = float(built.get("arc_length_m", 0.0))
	_write_length_back(cid, arc)
	# Light strings carry no sample_points: tag them on their control polyline.
	_run_labels_node().set_run(cid, samples if samples.size() >= 2 else _control_signature(control),
		arc, type_id)
	# Contour (penstock) runs also persist their endpoint elevations — the
	# intake/outlet inverts the flow engine feeds HydroReach (same keys culvert
	# conns already carry, same semantics).
	if is_contour and control.size() >= 2:
		_write_contour_inverts(cid, (control[0] as Vector3).y,
				(control[control.size() - 1] as Vector3).y)
		_write_contour_report(cid, samples, control, type_id)


## Persist what the pipe would say about the route (tightest bend, high
## points, siphon rise) — the Hydro Lab's design checks read these.
func _write_contour_report(conn_id: String, samples: PackedVector3Array,
		control: Array = [], type_id: String = "") -> void:
	if _model == null or samples.size() < 3:
		return
	var conn := _model.get_connection(conn_id)
	if conn.is_empty():
		return
	var rep := ContourRouter.route_report(samples)
	var r := float(rep.get("min_bend_r_m", INF))
	var r_store := -1.0 if not is_finite(r) else r
	var hp := int(rep.get("high_points", 0))
	var rise := float(rep.get("rise_above_intake_m", 0.0))
	# Which of the player's own pins could not take the full fillet: the
	# design check reads the tightest bend against the pipe, and this says
	# whether that bend is the pins' doing (a 2 m leg on a hand-drawn creek)
	# rather than the router's.
	var short_leg := -1.0
	if not control.is_empty() and not type_id.is_empty():
		var r_min := ConduitKinds.contour_bend_radius_m(type_id,
				conn.get("conduit_style", {}) as Dictionary)
		short_leg = float(ContourRouter.short_leg_report(control, r_min).get("short_leg_m", -1.0))
	if absf(float(conn.get("route_min_bend_r_m", -2.0)) - r_store) < 0.01 \
			and int(conn.get("route_high_points", -1)) == hp \
			and absf(float(conn.get("route_rise_m", -1.0)) - rise) < 0.02 \
			and absf(float(conn.get("route_short_leg_m", -2.0)) - short_leg) < 0.01:
		return
	_updating_model = true
	_model.update_connection(conn_id, {
		"route_min_bend_r_m": r_store,
		"route_high_points": hp,
		"route_rise_m": rise,
		"route_short_leg_m": short_leg,
	})
	_updating_model = false


## Persist a contour run's endpoint elevations onto the connection
## (change-gated like _write_length_back).
func _write_contour_inverts(conn_id: String, inv_in_m: float, inv_out_m: float) -> void:
	if _model == null:
		return
	var conn := _model.get_connection(conn_id)
	if conn.is_empty():
		return
	if absf(float(conn.get("invert_in_m", NAN)) - inv_in_m) < 0.01 \
			and absf(float(conn.get("invert_out_m", NAN)) - inv_out_m) < 0.01:
		return
	_updating_model = true
	_model.update_connection(conn_id, {
		"invert_in_m": inv_in_m,
		"invert_out_m": inv_out_m,
	})
	_updating_model = false


## Plug/socket capsules at endpoints + mid-couplers when over max_segment_m.
func _sync_end_fittings(cid: String, conn: Dictionary, type_id: String,
		control: Array, samples: PackedVector3Array = PackedVector3Array()) -> void:
	# Conceptual / light: no fittings (keeps the ribbon tidy).
	if ConduitKinds.is_conceptual_type(type_id) or ConduitKinds.is_light_type(type_id):
		_clear_fittings(cid)
		_fitting_sig.erase(cid)
		return
	if control.size() < 2:
		return
	var meta: Dictionary = ConduitKinds.type_meta(type_id)
	var radius: float = float(meta.get("radius_m", 0.01)) * FITTING_RADIUS_SCALE
	var a: Vector3 = control[0] as Vector3
	var b: Vector3 = control[control.size() - 1] as Vector3
	# Align plugs to the *sampled* tube tangent (ground-snake), not the sparse
	# control chord — otherwise red capsules sit rotated off the cord.
	# Outward = into the run from each endpoint (capsule Y follows this).
	var out_a := Vector3.FORWARD
	var out_b := Vector3.FORWARD
	if samples.size() >= 2:
		var d0: Vector3 = samples[1] - samples[0]
		var d1: Vector3 = samples[samples.size() - 2] - samples[samples.size() - 1]
		if d0.length_squared() > 1e-8:
			out_a = d0.normalized()
		if d1.length_squared() > 1e-8:
			out_b = d1.normalized()
		a = samples[0]
		b = samples[samples.size() - 1]
	else:
		out_a = ((control[1] as Vector3) - a).normalized()
		out_b = ((control[control.size() - 2] as Vector3) - b).normalized()
	var mid_key := ""
	if samples.size() >= 3:
		mid_key = _v3_key(samples[samples.size() / 2])
	var q_key := ""
	if samples.size() >= 5:
		q_key = _v3_key(samples[samples.size() / 4])
	var fsig := "%s|%s|%s|%s|%s|%d|%.3f" % [
		type_id, _v3_key(a), _v3_key(b), mid_key, q_key, samples.size(), radius]
	if _fitting_sig.get(cid, "") == fsig and _fittings.has(cid):
		# Plugs are never focus-gated — restore visibility if a prior build hid them.
		for f: Variant in _fittings.get(cid, []) as Array:
			if f is GeometryInstance3D:
				(f as GeometryInstance3D).visible = true
		return
	_clear_fittings(cid)
	var fittings: Array = []
	fittings.append(_make_fitting(a, out_a, radius, type_id))
	fittings.append(_make_fitting(b, out_b, radius, type_id))
	# Flexible / ground-drape: keep tube tangents. Rigid: snap to tagged ports.
	if not ConduitKinds.is_flexible_type(type_id) \
			and not ConduitKinds.is_ground_drape_type(type_id):
		_orient_fitting_to_port(fittings[0] as MeshInstance3D, conn, true)
		_orient_fitting_to_port(fittings[1] as MeshInstance3D, conn, false)
	var arc: float = 0.0
	if samples.size() >= 2:
		arc = ConduitKinds.polyline_length_m(samples)
	else:
		var packed := PackedVector3Array()
		for p: Variant in control:
			if p is Vector3:
				packed.append(p as Vector3)
		arc = ConduitKinds.polyline_length_m(packed)
	var segs := ConduitKinds.segment_count_for_length(type_id, arc)
	if segs > 1 and samples.size() >= 2:
		for si: int in range(1, segs):
			var along: float = arc * (float(si) / float(segs))
			var pos := _point_along_samples(samples, along)
			var tang := _tangent_along_samples(samples, along)
			fittings.append(_make_fitting(pos, tang, radius * 1.15, type_id, true))
	# Elbow collar sleeves at each bend for collared pipe kinds (PVC / duct / ABS):
	# a short, slightly wider tube that FOLLOWS the pipe through the bend, so it
	# reads as a real swept elbow hub regardless of the bend's 3D orientation
	# (vertical risers, sharp turns) — unlike a single diagonal cylinder.
	if bool(meta.get("fitting_collars", false)) and samples.size() >= 3:
		var collar_r := float(meta.get("radius_m", 0.01)) * COLLAR_RADIUS_SCALE
		var bends := _detect_bend_points(samples, COLLAR_MIN_TURN_DEG)
		var cn := 0
		for bd: Variant in bends:
			if cn >= COLLAR_MAX_COUNT:
				break
			var collar := _make_collar_sleeve(bd as Dictionary, samples, collar_r, type_id)
			if collar != null:
				fittings.append(collar)
				cn += 1
	_fittings[cid] = fittings
	_fitting_sig[cid] = fsig


## Detect bend regions in a sampled polyline: walk it accumulating consecutive
## turning; a cluster whose total turn ≥ min_turn_deg is one elbow. Returns
## [{pos, dir}] at each bend's midpoint (dir = through-direction of the elbow).
static func _detect_bend_points(pts: PackedVector3Array, min_turn_deg: float) -> Array:
	var out: Array = []
	if pts.size() < 3:
		return out
	var i := 1
	while i < pts.size() - 1:
		var acc := 0.0
		var j := i
		var start_dir := Vector3.ZERO
		var end_dir := Vector3.ZERO
		while j < pts.size() - 1:
			var d0: Vector3 = pts[j] - pts[j - 1]
			var d1: Vector3 = pts[j + 1] - pts[j]
			if d0.length() < 1e-4 or d1.length() < 1e-4:
				break
			var ang := rad_to_deg(d0.angle_to(d1))
			if ang < 1.0:
				break
			if acc <= 0.0:
				start_dir = d0.normalized()
			acc += ang
			end_dir = d1.normalized()
			j += 1
		if acc >= min_turn_deg:
			var mid_i: int = (i + j) / 2
			var through := start_dir + end_dir
			if through.length_squared() < 1e-6:
				through = pts[mid_i] - pts[maxi(mid_i - 1, 0)]
			out.append({
				"pos": pts[mid_i], "dir": through.normalized(),
				"i0": i - 1, "i1": j,  # sample range spanning the bend (incl. lead-in)
			})
			i = j + 1
		else:
			i += 1
	return out


## A short wider tube sleeve that follows the pipe through one bend (real PVC/ABS
## elbow hub). Built over the bend's sample sub-range so it always hugs the pipe,
## with no orientation guesswork. Returns null if the range is degenerate.
func _make_collar_sleeve(bend: Dictionary, samples: PackedVector3Array,
		radius: float, type_id: String) -> MeshInstance3D:
	var n := samples.size()
	var i0: int = clampi(int(bend.get("i0", 0)) - 1, 0, n - 1)
	var i1: int = clampi(int(bend.get("i1", 0)) + 1, 0, n - 1)
	if i1 - i0 < 1:
		return null
	var sub := PackedVector3Array()
	for k: int in range(i0, i1 + 1):
		sub.append(samples[k])
	if sub.size() < 2:
		return null
	var mi := MeshInstance3D.new()
	mi.name = "Elbow"
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = VISIBILITY_RANGE_M
	mi.mesh = ConduitMeshBuilder.build_tube(sub, radius, 12)
	mi.material_override = ConduitKinds.make_fitting_material(type_id)
	add_child(mi)  # sample verts are world-space → identity transform renders in place
	return mi


static func _point_along_samples(samples: PackedVector3Array, dist: float) -> Vector3:
	var walked := 0.0
	for i: int in range(samples.size() - 1):
		var a: Vector3 = samples[i]
		var b: Vector3 = samples[i + 1]
		var seg := a.distance_to(b)
		if walked + seg >= dist:
			var t := (dist - walked) / seg if seg > 1e-9 else 0.0
			return a.lerp(b, t)
		walked += seg
	return samples[samples.size() - 1]


static func _tangent_along_samples(samples: PackedVector3Array, dist: float) -> Vector3:
	var walked := 0.0
	for i: int in range(samples.size() - 1):
		var a: Vector3 = samples[i]
		var b: Vector3 = samples[i + 1]
		var seg := a.distance_to(b)
		if walked + seg >= dist:
			var d := b - a
			return d.normalized() if d.length_squared() > 1e-8 else Vector3.FORWARD
		walked += seg
	return Vector3.FORWARD


func _orient_fitting_to_port(fitting: MeshInstance3D, conn: Dictionary, is_src: bool) -> void:
	if fitting == null or _model == null:
		return
	var item_id := str(conn.get("source_item_id" if is_src else "target_item_id", ""))
	var handle_id := str(conn.get("source_handle_id" if is_src else "target_handle_id", ""))
	var item := _model.get_item(item_id)
	var ports := ConnectionPortDefs.resolve_ports_for_item(item, _main)
	var port := ConnectionPortDefs.find_port_for_handle(ports, handle_id)
	if port.is_empty():
		return
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var prop := PlacedPropRuntime.find_by_prop_id(_main, str(specs.get("bound_prop_id", "")))
	if prop == null:
		return
	var model_root := prop.get_node_or_null("ModelRoot") as Node3D
	if model_root == null:
		return
	var n := ConnectionPortDefs.world_normal_for_port(port, model_root)
	if n.length_squared() < 1e-8:
		return
	fitting.look_at(fitting.global_position + n, Vector3.UP)


func _make_fitting(pos: Vector3, outward: Vector3, radius: float,
		type_id: String, mid_coupler: bool = false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = "Coupler" if mid_coupler else "Plug"
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = VISIBILITY_RANGE_M
	var mesh := CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = (FITTING_LEN_M * (1.4 if mid_coupler else 1.0)) + radius * 2.0
	mi.mesh = mesh
	mi.material_override = ConduitKinds.make_fitting_material(type_id)
	add_child(mi)
	mi.global_position = pos
	var dir := outward
	if dir.length_squared() < 1e-8:
		dir = Vector3.UP
	else:
		dir = dir.normalized()
	if absf(dir.dot(Vector3.UP)) < 0.999:
		mi.look_at(pos + dir, Vector3.UP)
		mi.rotate_object_local(Vector3.RIGHT, -PI * 0.5)
	return mi


func _clear_fittings(cid: String) -> void:
	var arr: Array = _fittings.get(cid, []) as Array
	for f: Variant in arr:
		if f is Node and is_instance_valid(f):
			(f as Node).queue_free()
	_fittings.erase(cid)


## Wave 8 burnout: scorched charcoal material on severed conduits + lights out.
func _apply_severed_state(cid: String, severed: bool) -> void:
	var inst: MeshInstance3D = _instances.get(cid, null)
	if inst != null and is_instance_valid(inst):
		var was: bool = bool(inst.get_meta("severed", false))
		if was != severed:
			inst.set_meta("severed", severed)
			if severed:
				var scorched := StandardMaterial3D.new()
				scorched.albedo_color = Color(0.09, 0.07, 0.06, 1.0)
				scorched.roughness = 1.0
				inst.material_override = scorched
			else:
				_last_anchors.erase(cid)
				_last_cheap.erase(cid)
				var conn2 := _model.get_connection(cid) if _model != null else {}
				if not conn2.is_empty():
					_rebuild_if_dirty(conn2, true)
	var rt: Node = _light_runtimes.get(cid, null)
	if rt != null and is_instance_valid(rt) and rt.has_method("set_severed"):
		rt.call("set_severed", severed)


## Terrain height under a world position. Prefers TerrainSurfaceQuery footing.
func ground_y_at(pos: Vector3) -> float:
	if _main != null and _main.is_inside_tree():
		return TerrainSurfaceQuery.ground_height_at(_main, pos.x, pos.z)
	if not is_inside_tree():
		return 0.0
	var world := get_world_3d()
	if world == null:
		return 0.0
	var space := world.direct_space_state
	if space == null:
		return 0.0
	var from := Vector3(pos.x, pos.y + 50.0, pos.z)
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 300.0)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var hit := space.intersect_ray(query)
	if hit.has("position"):
		return (hit["position"] as Vector3).y
	return 0.0


func _sync_light_runtime(cid: String, conn: Dictionary, type_id: String,
		built: Dictionary, tube: MeshInstance3D) -> void:
	var is_light: bool = ConduitKinds.is_light_type(type_id)
	var rt: Node = _light_runtimes.get(cid, null)
	if not is_light:
		if rt != null and is_instance_valid(rt):
			rt.queue_free()
		_light_runtimes.erase(cid)
		return
	if rt == null or not is_instance_valid(rt):
		rt = LightStringRuntime.new()
		rt.name = "Lights_%s" % cid
		add_child(rt)
		_light_runtimes[cid] = rt
	var bulbs: PackedVector3Array = built.get("bulb_positions", PackedVector3Array())
	var arc: float = float(built.get("arc_length_m", 0.0))
	(rt as LightStringRuntime).configure(type_id, bulbs, arc)
	var meta: Dictionary = ConduitKinds.type_meta(type_id)
	if float(meta.get("bulb_spacing_m", 0.0)) <= 0.001:
		(rt as LightStringRuntime).set_strip_mesh(tube)
	(rt as LightStringRuntime).set_severed(bool(conn.get("severed", false)))


func _control_signature(control: Array) -> PackedVector3Array:
	var sig := PackedVector3Array()
	for p: Variant in control:
		if p is Vector3:
			sig.append(p)
	return sig


func _write_length_back(conn_id: String, length_m: float) -> void:
	if _model == null:
		return
	var conn := _model.get_connection(conn_id)
	if conn.is_empty():
		return
	var prev: float = float(conn.get("route_length_m", 0.0))
	var prev_est: float = float(conn.get("estimated_length", 0.0))
	if absf(prev - length_m) < 0.001 and absf(prev_est - length_m) < 0.001:
		return
	_updating_model = true
	_model.update_connection(conn_id, {
		"route_length_m": length_m,
		"estimated_length": length_m,
	})
	_updating_model = false


func clear_route(conn_id: String) -> void:
	if _model == null:
		return
	_updating_model = true
	_model.update_connection(conn_id, {
		"route_3d": [],
		"route_length_m": 0.0,
		"route_locked": false,
		"site_waypoints": [],
	})
	_updating_model = false
	_last_anchors.erase(conn_id)
	_last_cheap.erase(conn_id)
	var conn := _model.get_connection(conn_id)
	if not conn.is_empty() and _global_visible:
		_rebuild_if_dirty(conn, true)


func commit_route(conn_id: String, waypoints: Array) -> void:
	if _model == null:
		return
	var route: Array = waypoints.duplicate(true)
	var conn0 := _model.get_connection(conn_id)
	var type_id := ConduitKinds.derive_type_for_connection(conn0)
	# Hang / kit-pipe pins are free surface XYZ — never persist collider pin_path
	# (rebuild would snap to PropBody origin near the ground on StarShade / buildings).
	if ConduitKinds.supports_pin_edit(type_id):
		route = ConduitKinds.strip_hang_pin_paths(route)
	# Lock only when the user actually placed mid pins — empty = stay auto.
	var locked := not route.is_empty()
	_updating_model = true
	_model.update_connection(conn_id, {
		"route_3d": route,
		"route_locked": locked,
	})
	_updating_model = false
	_last_anchors.erase(conn_id)
	_last_cheap.erase(conn_id)
	var conn := _model.get_connection(conn_id)
	if not conn.is_empty() and _global_visible:
		_rebuild_if_dirty(conn, true)


func get_instance(conn_id: String) -> MeshInstance3D:
	return _instances.get(conn_id, null)


func get_graph_model() -> GraphModel:
	return _model


func get_main_node() -> Node:
	return _main


func _get_pipe_kit(kit_id: String) -> PipeKit:
	if kit_id.is_empty() or kit_id.begins_with(CulvertKit.FAMILY):
		return null
	if _pipe_kits.has(kit_id):
		var cached: Variant = _pipe_kits[kit_id]
		return cached as PipeKit if cached is PipeKit else null
	var kit := PipeKit.load_kit(kit_id)
	# Cache misses too — avoids re-parsing JSON every dirty-key check.
	_pipe_kits[kit_id] = kit if kit != null else false
	return kit


func _get_culvert_kit(kit_id: String) -> CulvertKit:
	if kit_id.is_empty():
		return null
	var cache_key := "culvert:%s" % kit_id
	if _pipe_kits.has(cache_key):
		var cached: Variant = _pipe_kits[cache_key]
		return cached as CulvertKit if cached is CulvertKit else null
	var kit := CulvertKit.load_kit(kit_id)
	_pipe_kits[cache_key] = kit if kit != null else false
	return kit


## Assemble GLB straights/elbows (Sch40) or PE culvert rings. Returns true on success.
func _try_rebuild_pipe_parts(cid: String, conn: Dictionary, type_id: String,
		control: Array, tint: Color, severed: bool) -> bool:
	var style_ov: Dictionary = conn.get("conduit_style", {}) as Dictionary
	var kit_id := ConduitKinds.pipe_kit_id(type_id, style_ov)
	if kit_id.is_empty():
		return false
	if ConduitKinds.uses_culvert_kit(type_id):
		return _try_rebuild_culvert(cid, conn, type_id, control, tint, severed, kit_id)
	var kit := _get_pipe_kit(kit_id)
	if kit == null:
		return false
	var sharp := PackedVector3Array()
	for p: Variant in control:
		if p is Vector3:
			sharp.append(p as Vector3)
	# Merge colinear adjacent straights in the plan stage via planner; assembler
	# already batches elbows per bend key into MultiMesh.
	var bom := PipePartsPlanner.plan(sharp, kit)
	if not bool(bom.get("ok", false)):
		var err := str(bom.get("error", "plan failed"))
		if str(_pipe_kit_warn.get(cid, "")) != err:
			_pipe_kit_warn[cid] = err
			push_warning("PipeParts %s: %s — falling back to procedural tube" % [cid, err])
		return false
	_pipe_kit_warn.erase(cid)
	CulvertAssembler.clear(self, cid)
	var mat := ConduitKinds.make_pipe_kit_material(type_id, tint)
	var applied: Dictionary = PipePartsAssembler.apply(self, cid, bom, kit, mat)
	var cl: PackedVector3Array = applied.get("centerline", PackedVector3Array()) as PackedVector3Array
	if cl.size() < 2:
		PipePartsAssembler.clear(self, cid)
		_elbow_cache.erase(cid)
		return false
	_parts_active[cid] = true
	_sample_cache[cid] = cl
	_sample_rev += 1
	_elbow_cache[cid] = applied.get("elbows", []) as Array
	_finish_parts_instance(cid, conn, type_id, mat, severed, cl, "PipeParts_%s" % cid)
	return true


func _try_rebuild_culvert(cid: String, conn: Dictionary, type_id: String,
		control: Array, tint: Color, severed: bool, kit_id: String) -> bool:
	var kit := _get_culvert_kit(kit_id)
	if kit == null:
		return false
	var path := PackedVector3Array()
	for p: Variant in control:
		if p is Vector3:
			path.append(p as Vector3)
	if path.size() < 2:
		return false
	PipePartsAssembler.clear(self, cid)
	# Keep StandardMaterial3D for PE rings — conduit_flow.gdshader runs SoI
	# section clip and discards the barrel on the Elev/Siphon Lab cut plane.
	var mat := ConduitKinds.make_pipe_kit_material(type_id, tint)
	var glow_on := ConduitKinds.resolve_flow_glow(conn, type_id, _global_flow_glow) \
			or cid == _focus_id
	if glow_on and mat is StandardMaterial3D:
		var sm := mat as StandardMaterial3D
		sm.emission_enabled = true
		sm.emission = Color(0.15, 0.8, 1.0, 1.0)
		sm.emission_energy_multiplier = 3.6
		sm.albedo_color = Color(0.4, 0.78, 1.0, 1.0)
	var applied: Dictionary = CulvertAssembler.apply(self, cid, path, kit, mat)
	if not bool(applied.get("ok", false)):
		var err := "culvert assemble failed"
		if str(_pipe_kit_warn.get(cid, "")) != err:
			_pipe_kit_warn[cid] = err
			push_warning("Culvert %s: %s — falling back to procedural tube" % [cid, err])
		CulvertAssembler.clear(self, cid)
		return false
	_pipe_kit_warn.erase(cid)
	var cl: PackedVector3Array = applied.get("centerline", PackedVector3Array()) as PackedVector3Array
	_parts_active[cid] = true
	_sample_cache[cid] = cl
	_sample_rev += 1
	_elbow_cache[cid] = []  # no discrete elbows — wide PE arcs
	_finish_parts_instance(cid, conn, type_id, mat, severed, cl, "CulvertParts_%s" % cid)
	return true


func _finish_parts_instance(cid: String, conn: Dictionary, type_id: String,
		mat: Material, severed: bool, cl: PackedVector3Array, host_name: String) -> void:
	# Keep a silent MeshInstance3D so focus-dim / pick bookkeeping still work.
	var inst: MeshInstance3D = _instances.get(cid, null)
	if inst == null or not is_instance_valid(inst):
		inst = MeshInstance3D.new()
		inst.name = "Conduit_%s" % cid
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inst.visibility_range_end = VISIBILITY_RANGE_M
		add_child(inst)
		_instances[cid] = inst
	inst.mesh = null
	inst.visible = false
	inst.material_override = mat
	_clear_fittings(cid)
	_fitting_sig.erase(cid)
	_sync_light_runtime(cid, conn, type_id, {"bulb_positions": PackedVector3Array()}, inst)
	_apply_severed_state(cid, severed)
	var parts_host := get_node_or_null(host_name) as Node3D
	if parts_host != null:
		var focused := (not _focus_id.is_empty()) and cid == _focus_id
		var dimmed := (not _focus_id.is_empty()) and not focused
		for c in parts_host.get_children():
			if c is GeometryInstance3D:
				(c as GeometryInstance3D).transparency = FOCUS_DIM if dimmed else 0.0
	var arc := ConduitKinds.polyline_length_m(cl)
	_write_length_back(cid, arc)
	var cl_pts := PackedVector3Array()
	for cp in cl:
		if cp is Vector3:
			cl_pts.append(cp)
	_run_labels_node().set_run(cid, cl_pts, arc, type_id)


func _remove_instance(conn_id: String) -> void:
	_run_info.erase(conn_id)
	if _bundles.has(conn_id) or _raw_hash.has(conn_id):
		_bundles.erase(conn_id)
		_raw_hash.erase(conn_id)
		_bundle_dirty = true
	if _run_labels != null and is_instance_valid(_run_labels):
		_run_labels.clear_run(conn_id)
	_remove_outlet_marker(conn_id)
	_remove_burial_trace(conn_id)
	PipePartsAssembler.clear(self, conn_id)
	CulvertAssembler.clear(self, conn_id)
	_parts_active.erase(conn_id)
	_pipe_kit_warn.erase(conn_id)
	_elbow_cache.erase(conn_id)
	clear_elbow_highlight()
	_clear_fittings(conn_id)
	_sample_cache.erase(conn_id)
	_sample_rev += 1
	_last_cheap.erase(conn_id)
	_fitting_sig.erase(conn_id)
	if has_meta("_glow_%s" % conn_id):
		remove_meta("_glow_%s" % conn_id)
	var rt: Node = _light_runtimes.get(conn_id, null)
	if rt != null and is_instance_valid(rt):
		rt.queue_free()
	_light_runtimes.erase(conn_id)
	var vfx: Node = _discharge_vfx.get(conn_id, null)
	if vfx != null and is_instance_valid(vfx):
		vfx.queue_free()
	_discharge_vfx.erase(conn_id)
	if not _instances.has(conn_id):
		return
	var inst: MeshInstance3D = _instances[conn_id]
	_instances.erase(conn_id)
	if is_instance_valid(inst):
		inst.queue_free()


func _cached_obstacles(_ignore_prop_ids: Array = []) -> Array:
	if not _obstacle_cache_valid:
		# Shared cache (all props). Per-connection ignore would force a full
		# scene walk; a short jog near the host footprint is acceptable.
		_obstacle_cache = ConduitPathfinder.collect_prop_obstacles(_main, [])
		_obstacle_cache_valid = true
	return _obstacle_cache


func _rebuild_lane_map() -> void:
	_lane_map.clear()
	if _model == null:
		return
	_lane_map = ConduitPathfinder.assign_lanes(_model)


## One-time cleanup of legacy dense auto-routes: pipes-kit connections that saved
## a long unlocked route_3d are cleared so the router re-derives them. Idempotent
## per model — gated so it doesn't re-scan every full remesh (visibility toggles).
func _migrate_dense_unlocked_routes() -> void:
	if _model == null or _dense_routes_migrated:
		return
	_dense_routes_migrated = true
	# Collect ids first — mutating _model.connections mid-iteration is fragile.
	var to_clear: Array[String] = []
	for conn: Dictionary in _model.connections:
		if bool(conn.get("route_locked", false)):
			continue
		var type_id := ConduitKinds.derive_type_for_connection(conn)
		if not ConduitKinds.is_pipes_type(type_id):
			continue
		var wps: Array = conn.get("route_3d", []) as Array
		if wps.size() < DENSE_ROUTE_MIGRATE_MIN:
			continue
		to_clear.append(str(conn.get("id", "")))
	if to_clear.is_empty():
		return
	_updating_model = true
	for cid in to_clear:
		_model.update_connection(cid, {
			"route_3d": [],
			"route_locked": false,
		})
	_updating_model = false


## How a run of this kind and style is tessellated: the merged mesh style
## (route-mode sag, styled bore), which ground callable it drapes on and how
## finely it samples. ONE function for the built run and for every length
## readout (measure_route), so the HUD's number while routing is the number the
## committed run stamps as route_length_m.
func mesh_build_params(conn: Dictionary, type_id: String, style_ov: Dictionary) -> Dictionary:
	# Pipes / rigid runs are already elbowed — do not re-drape samples.
	var ground_fn := Callable()
	var rm := ConduitKinds.normalize_route_mode(
		str(style_ov.get("route_mode", ConduitKinds.type_meta(type_id).get("route_mode", ""))))
	var is_pipes := rm == "pipes" or ConduitKinds.is_pipes_type(type_id)
	# Merge route-mode sag behaviour (taut = straight, catenary = overhead hang)
	# under any explicit conduit_style so the tube samples match the routing.
	var mesh_style: Dictionary = style_ov.duplicate(true)
	var rm_ov := ConduitKinds.mesh_style_override(rm)
	for msk: String in rm_ov.keys():
		if not mesh_style.has(msk):
			mesh_style[msk] = rm_ov[msk]
	# Draw the tube at its STYLED nominal size. The mesh builder reads radius_m
	# straight off the kind meta, so without this every poly penstock rendered
	# at the kind's single fallback radius and a 2" run looked identical to a
	# 1" one — the diameter is the main thing the player is tuning.
	if not mesh_style.has("radius_m"):
		if not ConduitSpecs.row(type_id, style_ov).is_empty():
			# Cable, hose, tube, duct and conduit draw at their real OD for the
			# chosen size (kit pipes draw their own GLB parts).
			mesh_style["radius_m"] = ConduitSpecs.od_m(type_id, style_ov) * 0.5
		else:
			var od := ConduitKinds.outer_diameter_m(type_id, style_ov)
			if od > 0.0 and ConduitKinds.has_size_options(type_id):
				mesh_style["radius_m"] = od * 0.5
	# Hang-edit with locked mid pins: span-wise catenary (not whole-run ground-snake).
	# Still pass terrain so sag that hits the ground rests on it (no under-mesh).
	var hang_sag := ConduitKinds.conn_uses_hang_sag(conn)
	if hang_sag:
		var hang_ov := ConduitKinds.mesh_style_override("catenary")
		for hk: String in hang_ov.keys():
			mesh_style[hk] = hang_ov[hk]
		mesh_style["terrain_clamp"] = true
		ground_fn = Callable(self, "ground_y_at")
	var no_drape := rm == "taut" or rm == "catenary" or hang_sag
	if not is_pipes and not hang_sag and not no_drape \
			and (ConduitKinds.is_ground_drape_type(type_id) \
			or bool(style_ov.get("ground_drape", false))):
		ground_fn = Callable(self, "ground_y_at")
	elif not is_pipes and not hang_sag and ConduitKinds.supports_hang_edit(type_id) \
			and rm != "taut":
		# Patio / hang-edit catenary: free sag in air, clamp where it meets terrain.
		mesh_style["terrain_clamp"] = true
		ground_fn = Callable(self, "ground_y_at")
	if ConduitRouteDispatch.uses_solver(conn, type_id):
		mesh_style["flexible"] = false
		mesh_style["sag_amount"] = 0.0
		mesh_style["end_slack_m"] = 0.0
		ground_fn = Callable()
		is_pipes = true
	var is_light: bool = ConduitKinds.is_light_type(type_id)
	# Contour routes carry ~1 m control spacing already — default per-span
	# tessellation on 160 spans would be thousands of ring segments.
	var is_contour := rm == "contour"
	var segs := 8 if is_pipes \
			else (2 if is_contour else ConduitMeshBuilder.DEFAULT_SEGMENTS_PER_SPAN)
	return {"ground_fn": ground_fn, "rm": rm, "is_pipes": is_pipes, "mesh_style": mesh_style,
		"is_light": is_light, "is_contour": is_contour, "segs": segs}


## The true run length (m) a run through `control` would have — sag, drape and
## sampling included — measured exactly as the built run is (mesh_build_params
## + the same mesh builder). Kit runs (assembled straight + elbow parts) are
## their centreline. `conn` may be a real connection or a draft carrying
## conduit_style / route flags.
func measure_route(conn: Dictionary, control: Array, type_id: String = "") -> float:
	if control.size() < 2:
		return 0.0
	if type_id.is_empty():
		type_id = ConduitKinds.derive_type_for_connection(conn)
	var style_ov: Dictionary = conn.get("conduit_style", {}) as Dictionary
	if ConduitKinds.uses_pipe_kit(type_id) or ConduitKinds.uses_culvert_kit(type_id):
		var pts := PackedVector3Array()
		for p in control:
			if p is Vector3:
				pts.append(p)
		return ConduitKinds.polyline_length_m(pts)
	var bp := mesh_build_params(conn, type_id, style_ov)
	var built: Dictionary
	if bool(bp["is_light"]):
		built = ConduitMeshBuilder.build_light_string(control, type_id, int(bp["segs"]),
			bp["ground_fn"], bp["mesh_style"])
	else:
		built = ConduitMeshBuilder.build(control, type_id, int(bp["segs"]),
			bp["ground_fn"], bp["mesh_style"])
	return float(built.get("arc_length_m", 0.0))


## The points a run with these control points would be drawn through: the
## committed build's own tessellation (a cord draped on the ground, a hang's
## sag), so a preview is the run you get. Kit pipes: the control points.
func preview_samples(conn: Dictionary, control: Array, type_id: String = "") -> PackedVector3Array:
	var pts := PackedVector3Array()
	if control.size() < 2:
		return pts
	if type_id.is_empty():
		type_id = ConduitKinds.derive_type_for_connection(conn)
	if ConduitKinds.uses_pipe_kit(type_id) or ConduitKinds.uses_culvert_kit(type_id):
		for p in control:
			if p is Vector3:
				pts.append(p)
		return pts
	var bp := mesh_build_params(conn, type_id, conn.get("conduit_style", {}) as Dictionary)
	var built: Dictionary
	if bool(bp["is_light"]):
		built = ConduitMeshBuilder.build_light_string(control, type_id, int(bp["segs"]),
			bp["ground_fn"], bp["mesh_style"])
	else:
		built = ConduitMeshBuilder.build(control, type_id, int(bp["segs"]),
			bp["ground_fn"], bp["mesh_style"])
	return built.get("sample_points", PackedVector3Array()) as PackedVector3Array


## A copy of a run's visuals (tube + fittings + assembled kit parts) with world
## transforms baked, for previews. Null when the run has no visuals (hidden by
## the 3D-wires pref and never revealed, or not 3D-routable).
func run_visual_copy(conn_id: String) -> Node3D:
	var root := Node3D.new()
	var n := 0
	var inst: MeshInstance3D = _instances.get(conn_id, null)
	if inst != null and is_instance_valid(inst) and inst.mesh != null:
		var c := inst.duplicate() as MeshInstance3D
		c.transform = inst.global_transform if inst.is_inside_tree() else inst.transform
		c.visible = true
		c.visibility_range_end = 0.0
		c.transparency = 0.0
		root.add_child(c)
		n += 1
	for f in _fittings.get(conn_id, []):
		if f is MeshInstance3D and is_instance_valid(f):
			var fc := (f as MeshInstance3D).duplicate() as MeshInstance3D
			fc.transform = (f as MeshInstance3D).global_transform if (f as Node3D).is_inside_tree() else (f as Node3D).transform
			fc.visible = true
			root.add_child(fc)
			n += 1
	for host in get_children():
		if host is Node3D and str(host.name).ends_with("_" + conn_id) and host != inst \
				and not (host is MeshInstance3D):
			var hc := (host as Node3D).duplicate() as Node3D
			hc.transform = (host as Node3D).global_transform
			hc.visible = true
			root.add_child(hc)
			n += 1
	if n == 0:
		root.free()
		return null
	return root


# ---------------------------------------------------------------------------
# Run-length tags (RunLengthLabels)
# ---------------------------------------------------------------------------

var _run_labels: RunLengthLabels = null
var _run_labels_gen := -1


func _run_labels_node() -> RunLengthLabels:
	if _run_labels == null or not is_instance_valid(_run_labels):
		_run_labels = RunLengthLabels.new()
		_run_labels.name = "RunLengthLabels"
		add_child(_run_labels)
		_run_labels_gen = RunLengthLabels.generation
	return _run_labels


## The tag over one run, or null (harness + tools).
func run_length_tag(conn_id: String) -> Label3D:
	if _run_labels == null or not is_instance_valid(_run_labels):
		return null
	return _run_labels.tag_for(conn_id)
