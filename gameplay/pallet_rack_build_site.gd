class_name PalletRackBuildSite
extends Node3D
## A crew building a placed pallet rack (PalletRackBuildPlan, the Mars build
## lab's sequence): material piles on pallets in front of the rack, a crew of
## stick figures carrying uprights, beams and bundles from them, two raising
## each frame and holding it while two more seat the beams, then joists,
## sheets, steps, walls and the design's elements going in, and a visitor
## climbing onto the new deck at the end.
##
## A rehearsal is ONE record on the prop, `build_run = {start_h, crew_n}`
## (the fire's pattern): build time = (clock − start_h) in seconds, so
## the build follows the world clock at any speed, scrubs backwards, and is
## where it was after a reload. Nothing here integrates.
##
## What it draws: the rack as BUILD UNITS (PalletRackBuilder.build_units_node)
## posed every frame from PalletRackBuildPlan.state_at, while the prop's own
## mesh (ModelRoot) is hidden; the crew as hi-detail NpcSimpleFigures playing
## the job's clip (NpcAnimClip) with hands IK'd onto the FabContextRig the clip
## was authored against (the impact driver when fixing, the beam sockets when
## carrying, seating and laying). After the last job and a minute's linger the
## pieces go and the rack's own mesh comes back.
##
## Two modes, one record:
##   - REHEARSAL (`build_run = {start_h, crew_n}`): build time = the clock;
##     the figures are actors.
##   - LABOUR (`build_run = {mode: "labour", iid, project_id, crew_n}`, set by
##     the site deployment schedule): build time follows the crew's REAL
##     credited work on the Site Project — its labour-weighted progress mapped
##     onto the plan's makespan, eased between ticks. A lane is drawn only
##     while a real person is DOING one of the project's chores on site; their
##     own body is hidden (NpcStandIns) and the lane wears their colour.
##     A PACK-UP (`action: "packup"`) plays the same plan backwards: the
##     crew's progress runs the build time from the end down to zero, so the
##     roof, walls and decks come off first and the frames are lowered last.
##
## While the prop is UNDER CONSTRUCTION (a deploy or pack-up still running)
## the rack's own mesh is never shown: it is the finished rack, ghosted, and
## read as a second rack standing where the crew is building. A site with no
## readable project leaves the kit crate (or nothing) instead.
##
## ANY STRUCTURE (2026-10-27): a crew deploy or pack-up of anything else the
## site deployment schedule handles — a dome, a zome, a toroid, a Linkage Lab
## frame, a gantry, flat-pack furniture, a GLB — runs on this same site. Its
## pieces come from StructureUnits (the real model cut into its pieces, small
## hardware riding with them) and PalletRackBuildPlan.plan_units schedules
## them bottom up, skeleton before skin, carried from the yard and fitted one
## by one; a pack-up plays it backwards. Only a rack has the visitor.
##
## A LINKAGE LAB structure (2026-10-27) is the one crew build for every way
## in: the deploy schedule, the Lab's "Queue build for crew" (both labour
## runs through SiteDeployDirector) and the prop editor's rehearsal. It is cut
## part-open (StructureUnits; the builder's centre_fixed keeps that ring on
## the deployed one's middle) and fitted in the Lab's own step order (bottom
## ring, V modules, top ring, supports, panels — LinkageStructureBuilder.
## instance_piece_info), at the Lab's part-open build pose (crew_pose_angle).
## A labour run's finish unpacks it and the deploy sweep opens it from that
## pose; a pack-up folds it to that pose first; a rehearsal opens it here, on
## the real structure, over
## LINKAGE_DEPLOY_S of build time after the last piece (and folds it back
## when scrubbed there).
##
## A LINKAGE ARRAY or a frame that arrives ASSEMBLED (2026-12-03, F-041) is
## not cut into pieces: LinkageDeploySequence opens it ONE COPY AT A TIME.
## Each hex of a Constellation is carried out folded (or put together at the
## crew pose for a Lab build or a rehearsal), opened at a staging spot clear
## of the array, then walked round the outside and in to its slot beside the
## last. A part-open hex is wider than a deployed one, so the copies can never
## open where they stand together. A scheduled deploy ships every Linkage
## frame assembled (run `preassembled`); a pack-up plays it backwards.
##
## Coordinates: this node takes ModelRoot's local transform every frame, so its
## children live in the rack's build frame (metres, grounded). For any other
## structure the scale is baked into its pieces (metres) and the frame stands
## `ground shift` up, where the lowest piece sits.

const NODE_NAME := "RackBuildSite"
const RECORD_KEY := "build_run"
## The player's fine-tuning of the crew plan (PalletRackBuildPlan "tuning").
const TUNING_KEY := "crew_tuning"
const MAX_LABOUR_LANES := 12
const STATUS_EVERY_S := 0.25
const LABOUR_EASE_S := 1.2
const SITE_MARGIN_M := 16.0
## The build lab's crew: two frames held at once + two seating the beams.
const DEFAULT_CREW := 6
## A Linkage Lab rehearsal's crew (the prop editor's default).
const LINKAGE_DEFAULT_CREW := 9
const MIN_CREW := 6
const LINGER_S := 60.0
## A Linkage rehearsal: build seconds the unfold takes after the last piece.
const LINKAGE_DEPLOY_S := 120.0
const CULL_M := 160.0
const PHASE_SPREAD_S := 0.731

## sig -> {tl, units}. A prop rebuild re-attaches the site; the plan is reused.
static var _plan_cache: Dictionary = {}
## Pieces cut for a preview with no running site, keyed by the look.
static var _preview_units: Dictionary = {}
## prop id -> {t, ms, pid}: the drawn build time of a site whose prop was rebuilt
## under it, picked up by the site of the rebuilt prop.
static var _carry: Dictionary = {}
## How long a drawn build is handed across a rebuild of its prop (real ms).
const CARRY_MAX_MS := 30000

var _prop: PlacedProp = null
var _model: Node3D = null
var _rec: Dictionary = {}
var _run: Dictionary = {}
var _tl: Dictionary = {}
var _main: Node = null
var _units_root: Node3D = null
var _unit_nodes: Dictionary = {}     # unit id -> Node3D
var _unit_sig: Dictionary = {}       # unit id -> last applied pose hash
var _crew: Array = []                # [{fig, tools: {id: Node3D}, ground: {}}]
var _rigs: Dictionary = {}
var _clips: Dictionary = {}
var _piles: Node3D = null
## The ground under the yard and the bundles set down (_ground_local's cache).
var _yard_ground := {"ground": {}}
## Fitted ground planes under resting stacks and bundles (_plane_at).
var _planes := {}
const PLANE_R := 0.8
const PLANE_MAX_DEG := 25.0
var _fx_t := 0.0
var _last_abs_h := 0.0
var _speed := 1.0
var _carried := false
var _finished := false
var _disposed := false
var _last_state: Dictionary = {}
var _label: Label3D = null
var _label_ms := 0
## "% only" mode: a dial round the label, redrawn only when the whole % moves.
## Radii in fixed-size units (the label's pixel_size 0.0007 a font pixel):
## the inner radius holds "100 %" at RING_FONT.
const RING_R_OUT := 0.030
const RING_R_IN := 0.023
const RING_FONT := 22
var _ring: MeshInstance3D = null
var _ring_pct := -1
## The rack's own collision is off while it is being built (nothing stands there
## yet); the record's setting comes back after.
var _collide := true
var _coll_ms := 0
## Any structure but a rack: cut into StructureUnits pieces.
var _generic := false
var _shift := 0.0
# Labour mode.
var _labour := false
var _packup := false
var _t_disp := 0.0
var _t_target := 0.0
## The drawn time starts at the first readable target (a pack-up starts at
## the makespan; easing up to it from 0 replayed the whole build first).
var _t_seeded := false
## unit id -> [installed MeshInstance3D, packed MeshInstance3D]
var _packed_of: Dictionary = {}
## The copy-by-copy deploy (LinkageDeploySequence): one single-copy builder
## per hex under _units_root, its fold and reveal as last written.
var _seq := false
var _hex_nodes: Array = []
var _hex_fold: Array = []
var _hex_reveal: Array = []
var _hex_fold_ms: Array = []
## A Linkage rehearsal's unfold (LINKAGE_DEPLOY_S of build time, 0 = none):
## the structure is shown and opened from `_fold_from` to `_fold_to` (the
## pose it stands in).
var _tail_s := 0.0
var _fold_from := 0.0
var _fold_to := 0.0
var _fold_ms := 0
var _status: Dictionary = {}
var _status_accum := 0.0
var _lane_of: Dictionary = {}     # agent id -> lane (worker index)
## Labour mode with no readable project: the site steps aside (no units, no
## crew) and the model is the record's again.
var _suspended := false


# ---------------------------------------------------------------------------
# Static API (the rack builder, the harness)
# ---------------------------------------------------------------------------

## Start (or restart) a rehearsal on a placed pallet rack: the build begins at
## `start_h` (absolute sim hours; NAN = now). Returns false for other props.
static func start_rehearsal(main: Node, prop_id: String, crew_n: int = DEFAULT_CREW, start_h: float = NAN) -> bool:
	var rec := PlacedPropService.get_prop_record(main, prop_id)
	var mid := str(rec.get("model_id", ""))
	if rec.is_empty() or (mid != PalletRackBuilder.MODEL_ID and mid != LinkageStructureBuilder.MODEL_ID):
		return false
	if bool(rec.get("packed", false)):
		return false
	if is_nan(start_h):
		start_h = float(main.call("get_absolute_hours")) if main.has_method("get_absolute_hours") else 0.0
	var run := {"start_h": start_h,
		"crew_n": maxi(MIN_CREW if mid == PalletRackBuilder.MODEL_ID else 1, crew_n)}
	if not PlacedPropService.update_prop_record(main, prop_id, {RECORD_KEY: run}):
		return false
	var prop := PlacedPropService._find_prop_node(main, prop_id) as PlacedProp
	if prop == null:
		return true
	var old := prop.get_node_or_null(NODE_NAME)
	if old != null:
		(old as PalletRackBuildSite).dispose()
		prop.remove_child(old)
		old.queue_free()
	attach(prop, PlacedPropService.get_prop_record(main, prop_id))
	return true


## End the rehearsal: the record goes, the rack stands as it did before.
static func clear_rehearsal(main: Node, prop_id: String) -> void:
	PlacedPropService.update_prop_record(main, prop_id, {RECORD_KEY: null})
	var prop := PlacedPropService._find_prop_node(main, prop_id)
	if prop == null:
		return
	var site := prop.get_node_or_null(NODE_NAME)
	if site != null:
		(site as PalletRackBuildSite).dispose()
		prop.remove_child(site)
		site.queue_free()


## PlacedPropRuntime's hook: a pallet rack or a Linkage Lab structure with a
## build_run gets a site, and so does ANY structure the site deployment
## schedule hands to a crew (a labour-mode run with an `action`).
static func attach(prop: PlacedProp, rec: Dictionary) -> void:
	var run: Variant = rec.get(RECORD_KEY)
	if not (run is Dictionary):
		return
	var mid := str(rec.get("model_id", ""))
	if mid != PalletRackBuilder.MODEL_ID and mid != LinkageStructureBuilder.MODEL_ID \
			and not is_schedule_run(run as Dictionary):
		return
	var site := PalletRackBuildSite.new()
	site.name = NODE_NAME
	site.configure(rec)
	prop.add_child(site)


## A run stamped by the site deployment schedule (vs a rack rehearsal or a
## Linkage Lab crew build).
static func is_schedule_run(run: Dictionary) -> bool:
	return str(run.get("mode", "")) == "labour" and run.has("action")


## A Linkage frame deployed copy by copy (LinkageDeploySequence): it arrived
## assembled (run `preassembled`), or it is a radial array.
static func is_seq_record(rec: Dictionary) -> bool:
	var run: Variant = rec.get(RECORD_KEY)
	if not (run is Dictionary) or str(rec.get("model_id", "")) != LinkageStructureBuilder.MODEL_ID:
		return false
	if bool((run as Dictionary).get("preassembled", false)):
		return true
	var spec: Variant = rec.get("linkage_spec")
	if not (spec is Dictionary):
		return false
	var p := LinkageParams.new()
	p.from_config(spec as Dictionary)
	return LinkageRadialArray.is_active(LinkageRadialArray.config(p))


static var _seq_cache: Dictionary = {}

## The copy-by-copy plan for a design + crew, cached.
static func seq_plan_for(p: LinkageParams, crew_n: int, preassembled: bool) -> Dictionary:
	var c2 := p.to_config()
	c2.erase("foldAngle")
	var sig := "%d|%d|%s" % [hash(JSON.stringify(c2)), crew_n, preassembled]
	if _seq_cache.has(sig):
		return _seq_cache[sig]
	var tl := LinkageDeploySequence.plan(p, {"crew": crew_n, "preassembled": preassembled})
	if _seq_cache.size() > 6:
		_seq_cache.clear()
	_seq_cache[sig] = tl
	return tl


static func site_for(main: Node, prop_id: String) -> PalletRackBuildSite:
	var prop := PlacedPropService._find_prop_node(main, prop_id)
	return prop.get_node_or_null(NODE_NAME) as PalletRackBuildSite if prop != null else null


## The deploy schedule's replay: show the build at this fraction of its
## labour (the site reads no project while a replay fraction is set).
func set_replay_frac(f: float) -> void:
	_run["replay_frac"] = clampf(f, 0.0, 1.0)
	_status_accum = 1e9
	_poll_status()


## The plan for a rack + crew, cached by the spec.
static func plan_for(spec: Dictionary, crew_n: int, units: Dictionary = {}, yard_side: String = "-z",
		tuning: Dictionary = {}) -> Dictionary:
	var s := PalletRackBuilder.resolve_spec(spec)
	s.erase("_stepped_cells")
	s.erase("_open_cells")
	var sig := "%d|%d|%s|%d" % [hash(JSON.stringify(s, "", true)), crew_n, yard_side,
		hash(JSON.stringify(tuning, "", true))]
	if _plan_cache.has(sig):
		return _plan_cache[sig]
	var tl := PalletRackBuildPlan.plan(s, crew_n, units, {"yard_side": yard_side, "tuning": tuning})
	if _plan_cache.size() > 6:
		_plan_cache.clear()
	_plan_cache[sig] = tl
	return tl


## The plan for any other structure's pieces, cached by its look + crew.
static func plan_units_for(look: String, crew_n: int, units: Dictionary, yard_side: String,
		tuning: Dictionary = {}) -> Dictionary:
	var sig := "units|%s|%d|%s|%d" % [look, crew_n, yard_side, hash(JSON.stringify(tuning, "", true))]
	if _plan_cache.has(sig):
		return _plan_cache[sig]
	var tl := PalletRackBuildPlan.plan_units(units, crew_n, {"yard_side": yard_side, "tuning": tuning})
	if _plan_cache.size() > 6:
		_plan_cache.clear()
	_plan_cache[sig] = tl
	return tl


## The crew a prop's build is planned for: its run's, else the default.
static func crew_for_record(rec: Dictionary) -> int:
	var run: Variant = rec.get(RECORD_KEY)
	if run is Dictionary and (run as Dictionary).has("crew_n"):
		return maxi(1, int((run as Dictionary)["crew_n"]))
	if str(rec.get("model_id", "")) == LinkageStructureBuilder.MODEL_ID:
		return LINKAGE_DEFAULT_CREW
	return DEFAULT_CREW


## The plan a prop's crew would follow with `tuning` (the prop editor's
## fine-tune panel reads its processes, phases and time from it). A running
## site's own pieces and yard are reused; otherwise the structure is cut
## once per look (`_preview_units`) and the yard taken in front.
## Empty for something with no pieces.
static func preview_plan(main: Node, prop_id: String, tuning: Dictionary, crew_n: int = -1) -> Dictionary:
	var rec := PlacedPropService.get_prop_record(main, prop_id)
	if rec.is_empty():
		return {}
	if crew_n <= 0:
		crew_n = crew_for_record(rec)
	var generic := str(rec.get("model_id", "")) != PalletRackBuilder.MODEL_ID
	var site := site_for(main, prop_id)
	if site != null and site._seq:
		return {}
	if site != null and not site._tl.is_empty() and is_instance_valid(site._units_root):
		var u: Dictionary = site._units_root.get_meta("units", {})
		var side := str(site._tl.get("yard_side", "-z"))
		var n := int(site._run.get("crew_n", crew_n))
		if site._generic:
			return plan_units_for(StructureUnits.look_key(site._rec, site._model.transform.basis.get_scale()),
				n, u, side, tuning)
		return plan_for(_rec_spec(site._rec), n, u, side, tuning)
	var scale := Vector3.ONE
	if generic:
		scale = Vector3.ONE * ModelCatalog.resolved_scale(str(rec.get("model_id", "")),
			float(rec.get("scale", 1.0)))
	var ukey := StructureUnits.look_key(rec, scale) if generic \
		else "rack|%d" % hash(JSON.stringify(_rec_spec(rec), "", true))
	var units: Dictionary = _preview_units.get(ukey, {})
	if units.is_empty():
		var root: Node3D = StructureUnits.units_node(rec, scale, null) if generic \
			else PalletRackBuilder.build_units_node(_rec_spec(rec))
		if root == null:
			return {}
		units = root.get_meta("units", {})
		root.free()
		if units.is_empty():
			return {}
		if _preview_units.size() > 4:
			_preview_units.clear()
		_preview_units[ukey] = units
	if generic:
		return plan_units_for(StructureUnits.look_key(rec, scale), crew_n, units, "-z", tuning)
	return plan_for(_rec_spec(rec), crew_n, units, "-z", tuning)


## Apply a new tuning to the running site: re-plan with the same pieces,
## yard and crew size and redraw at the current build time (no prop rebuild).
func retune(tuning: Dictionary) -> void:
	if _disposed or _seq or _tl.is_empty() or not is_instance_valid(_units_root):
		return
	_rec[TUNING_KEY] = tuning.duplicate(true)
	var units: Dictionary = _units_root.get_meta("units", {})
	var side := str(_tl.get("yard_side", "-z"))
	var n := int(_run.get("crew_n", DEFAULT_CREW))
	var tl: Dictionary
	if _generic:
		tl = plan_units_for(StructureUnits.look_key(_rec, _model.transform.basis.get_scale()),
			n, units, side, tuning)
	else:
		tl = plan_for(_rec_spec(_rec), n, units, side, tuning)
	if tl.is_empty():
		return
	var crew_changed := int(tl.get("crew", 0)) != int(_tl.get("crew", 0))
	_tl = tl
	if is_instance_valid(_label):
		var b: AABB = _tl.get("bounds", AABB())
		_label.position = Vector3(b.get_center().x, b.end.y + 1.2, b.get_center().z)
		if is_instance_valid(_ring):
			_ring.position = _label.position
	if is_instance_valid(_piles):
		remove_child(_piles)
		_piles.queue_free()
	_planes.clear()
	_build_piles()
	if crew_changed:
		for c in _crew:
			for t in (c["tools"] as Dictionary).values():
				if is_instance_valid(t):
					(t as Node).queue_free()
			var fig := c["fig"] as Node
			if is_instance_valid(fig):
				remove_child(fig)
				fig.queue_free()
		_crew.clear()
		_build_crew()
	_unit_sig.clear()
	_lane_of.clear()
	_last_state = {}
	_update(0.0)


## The build frame: the ModelRoot's own for a rack; for anything else its
## rotation only (the pieces carry the scale) and up to the lowest piece.
func _site_xf() -> Transform3D:
	var xf := _model.transform
	if not _generic or _seq:
		return xf
	var b := xf.basis.orthonormalized()
	return Transform3D(b, xf.origin + b * Vector3(0.0, _shift, 0.0))


static func _rec_spec(rec: Dictionary) -> Dictionary:
	var spec: Dictionary = rec.get("rack_spec", {}) as Dictionary
	if spec.is_empty() and rec.has("record_extra"):
		spec = (rec.get("record_extra", {}) as Dictionary).get("rack_spec", {}) as Dictionary
	return spec


# ---------------------------------------------------------------------------
# Lifecycle
# ---------------------------------------------------------------------------

func configure(rec: Dictionary) -> void:
	_rec = rec.duplicate(true)
	_collide = bool(rec.get("collision_enabled", true))
	_run = (rec.get(RECORD_KEY, {}) as Dictionary).duplicate(true)
	_labour = str(_run.get("mode", "")) == "labour"
	_packup = _labour and str(_run.get("action", "")) == SiteDeploySchedule.ACTION_PACKUP


func is_labour() -> bool:
	return _labour


## True while this site draws the rack (the bridge's ghost stands down).
func owns_visuals() -> bool:
	return not _disposed and not _tl.is_empty() and not _suspended and not _finished


func _stand_key() -> String:
	return "rack_site:%s" % (_prop.prop_id if _prop != null else str(get_instance_id()))


func _ready() -> void:
	_prop = get_parent() as PlacedProp
	_model = _prop.get_node_or_null("ModelRoot") as Node3D if _prop != null else null
	if _model == null or _run.is_empty():
		set_process(false)
		return
	_main = get_tree().current_scene
	var spec := _rec_spec(_rec)
	_generic = str(_rec.get("model_id", "")) != PalletRackBuilder.MODEL_ID
	if _model is LinkageStructureBuilder and is_seq_record(_rec):
		_ready_seq()
		return
	if _generic:
		_units_root = StructureUnits.units_node(_rec, _model.transform.basis.get_scale(), self)
		_shift = float(_units_root.get_meta("ground_shift", 0.0))
	else:
		_units_root = PalletRackBuilder.build_units_node(spec)
	add_child(_units_root)
	for c in _units_root.get_children():
		_unit_nodes[str(c.get_meta("unit_id", ""))] = c
		# A piece that packs to another shape (StructureUnits "Packed": a
		# canopy fold as flat sheets, a bent panel flat).
		var pk := c.get_node_or_null("Packed") as Node3D
		if pk != null:
			_packed_of[str(c.get_meta("unit_id", ""))] = [c.get_node_or_null("Installed"), pk]
	transform = _site_xf()
	# The yard goes on the flattest side of the rack.
	var units: Dictionary = _units_root.get_meta("units", {})
	if units.is_empty():
		# Nothing to cut (no model, an empty mesh): the site steps aside.
		dispose()
		return
	var side := PalletRackBuildPlan.yard_side(PalletRackBuildPlan.units_bounds(units), _ground_raw)
	var tuning: Dictionary = _rec.get(TUNING_KEY, {}) as Dictionary
	if _generic:
		_tl = plan_units_for(StructureUnits.look_key(_rec, _model.transform.basis.get_scale()),
			int(_run.get("crew_n", DEFAULT_CREW)), units, side, tuning)
	else:
		_tl = plan_for(spec, int(_run.get("crew_n", DEFAULT_CREW)), units, side, tuning)
	_model.visible = false
	_set_crate_visible(false)
	if _generic and not _labour and _model is LinkageStructureBuilder:
		var lb := _model as LinkageStructureBuilder
		_tail_s = LINKAGE_DEPLOY_S
		_fold_to = lb.get_fold_angle()
		_fold_from = LinkageStructureBuilder.crew_pose_angle(lb.params)
	if _labour:
		_poll_status()
		# The prop was just rebuilt under a running site (a chore effect, the
		# finish unpacking it): pick up the drawn build where it was.
		# Keyed on the run's project as well as the prop: a rebuild of every
		# prop on a busy site (each finish rebuilds them all) can take several
		# seconds, and a 2 s window then dropped the hand-over, so the
		# finished site jumped to its end before the last pieces went on.
		var c: Dictionary = _carry.get(_prop.prop_id, {})
		_carry.erase(_prop.prop_id)
		var same_run := str(c.get("pid", "")) == str(_run.get("project_id", ""))
		if not c.is_empty() and same_run and Time.get_ticks_msec() - int(c["ms"]) < CARRY_MAX_MS:
			_carried = true
			_t_seeded = true
			_t_disp = float(c["t"])
	_build_piles()
	_build_crew()
	_build_label()
	BuildLabels.set_active(get_instance_id(), true)
	_update(0.0)


## The copy-by-copy deploy: one single-copy builder per hex, no pieces.
func _ready_seq() -> void:
	_seq = true
	var lb := _model as LinkageStructureBuilder
	var pre := bool(_run.get("preassembled", false))
	var crew_n := int(_run.get("crew_n", LINKAGE_DEFAULT_CREW))
	_tl = seq_plan_for(lb.params, crew_n, pre)
	_units_root = Node3D.new()
	_units_root.name = "SeqHexes"
	_units_root.set_meta("units", {})
	add_child(_units_root)
	transform = _site_xf()
	var one := LinkageDeploySequence.single_params(lb.params)
	for hx in _tl.get("hexes", []):
		var b := LinkageStructureBuilder.new()
		b.name = "Hex%d" % int((hx as Dictionary)["order"])
		b.centre_fixed = true
		b.set_params(one.duplicate_params())
		_units_root.add_child(b)
		_hex_nodes.append(b)
		_hex_fold.append(b.get_fold_angle())
		_hex_reveal.append(-1.0)
		_hex_fold_ms.append(0)
	_model.visible = false
	_set_crate_visible(false)
	if _labour:
		_poll_status()
		var c: Dictionary = _carry.get(_prop.prop_id, {})
		_carry.erase(_prop.prop_id)
		var same_run := str(c.get("pid", "")) == str(_run.get("project_id", ""))
		if not c.is_empty() and same_run and Time.get_ticks_msec() - int(c["ms"]) < CARRY_MAX_MS:
			_carried = true
			_t_seeded = true
			_t_disp = float(c["t"])
	_piles = Node3D.new()
	_piles.name = "Piles"
	add_child(_piles)
	_build_crew()
	_build_label()
	BuildLabels.set_active(get_instance_id(), true)
	_update(0.0)


## Pose every hex for the sequence's state: where it is, how far open, and
## (being put together) how much of it is up.
func _apply_hexes(st: Dictionary) -> void:
	var hs: Array = st.get("hexes", [])
	for i in mini(hs.size(), _hex_nodes.size()):
		var n := _hex_nodes[i] as LinkageStructureBuilder
		var h: Dictionary = hs[i]
		n.visible = bool(h["visible"])
		if not n.visible:
			continue
		n.transform = h["xf"]
		var f := float(h["fold"])
		if absf(float(_hex_fold[i]) - f) > 1e-4:
			# A heavy copy re-solves at most every few frames while it opens
			# (the deploy runtime's rule); its last pose always lands.
			var gap_ms := int(minf(n.fold_cost_ms * LinkageDeployRuntime.FOLD_GAP_PER_MS,
				LinkageDeployRuntime.MAX_FOLD_GAP_S) * 1000.0) if n.fold_cost_ms > LinkageDeployRuntime.HEAVY_FOLD_MS else 0
			var landing := str(h["state"]) != "opening"
			if landing or Time.get_ticks_msec() - int(_hex_fold_ms[i]) >= gap_ms:
				_hex_fold_ms[i] = Time.get_ticks_msec()
				n.set_fold_angle(f)
				_hex_fold[i] = f
		var r := float(h["reveal"])
		if absf(r - float(_hex_reveal[i])) > 0.004:
			_hex_reveal[i] = r
			if r < 0.0:
				n.set_build_progress({})
			else:
				n.set_build_progress({"beams": r, "brackets": r,
					"bolts": clampf((r - 0.3) / 0.7, 0.0, 1.0),
					"supports": clampf((r - 0.6) / 0.4, 0.0, 1.0),
					"panels": clampf((r - 0.85) / 0.15, 0.0, 1.0)})


func hex_nodes() -> Array:
	return _hex_nodes


func is_sequence() -> bool:
	return _seq


func _exit_tree() -> void:
	BuildLabels.set_active(get_instance_id(), false)
	if not _disposed and is_instance_valid(_model):
		_show_model()
	_restore_collision()
	NpcStandIns.set_for(_stand_key(), {})


func _restore_collision() -> void:
	if is_instance_valid(_prop):
		_prop.set_collision_enabled(_collide)


## A scheduled build drawn to its end on the finished prop: the run goes
## from the record (no rebuild), so a reload does not cut the structure into
## pieces again just to stand it up.
func _finish_run() -> void:
	if not _labour or _main == null or _prop == null or _under_construction():
		return
	if str(_status.get("state", "")) != "done" or not is_schedule_run(_run):
		return
	PlacedPropService.update_prop_record(_main, _prop.prop_id, {RECORD_KEY: null}, false)
	# A Linkage frame the crew put together stands at the crew pose. The
	# unpack asked its fold runtime to open it while this site was still
	# drawing the last pieces, and the runtime refuses while a site runs: it
	# opens now. Its settle persists linkage_deployed and un-stows the
	# frame's solar array. Without this it stood folded with no power.
	if not _packup and _model is LinkageStructureBuilder:
		var dep := _prop.get_node_or_null("LinkageDeployRuntime")
		if dep != null and not bool(dep.call("is_animating")):
			if bool(dep.call("is_deployed")):
				# The site's own closing sweep drew it open: only the record
				# and the array are left to follow.
				dep.call_deferred("persist_state")
			else:
				PlacedPropService.update_prop_record(_main, _prop.prop_id,
					{LinkageDeployRuntime.OPENING_KEY: true}, false)
				dep.call_deferred("toggle_deploy")


## The prop is still a deploy / pack-up in progress (PlacedPropRuntime draws
## its model as a ghost then).
func _under_construction() -> bool:
	return is_instance_valid(_prop) and bool(_prop.get_meta("under_construction", false))


## The site steps aside: the rack's own mesh comes back — unless that mesh is
## the construction ghost, when the kit crate (if any) stands there instead.
func _show_model() -> void:
	var uc := _under_construction()
	_model.visible = not uc
	_set_crate_visible(uc)


func _set_crate_visible(on: bool) -> void:
	if not is_instance_valid(_prop):
		return
	var crate := _prop.get_node_or_null("KitCrate") as Node3D
	if crate != null:
		crate.visible = on


## Leave the rack as it stands without a build.
func dispose() -> void:
	_disposed = true
	set_process(false)
	NpcStandIns.set_for(_stand_key(), {})
	if is_instance_valid(_model):
		if _tail_s > 0.0:
			_drive_fold(_fold_to, true)
		_show_model()
	if is_instance_valid(_units_root):
		_units_root.visible = false
	if is_instance_valid(_piles):
		_piles.visible = false
	_hide_label()
	for c in _crew:
		(c["fig"] as Node3D).visible = false
		_hide_tools(c)
	_restore_collision()


func is_running() -> bool:
	return not _disposed and not _finished and not _tl.is_empty()


func build_time() -> float:
	if _labour:
		return _t_disp
	if _main == null or not _main.has_method("get_absolute_hours"):
		return 0.0
	return (float(_main.call("get_absolute_hours")) - float(_run.get("start_h", 0.0))) * 3600.0


# ---------------------------------------------------------------------------
# Labour mode
# ---------------------------------------------------------------------------

func _bridge() -> Object:
	var sgv: Object = ServiceLocator.graph()
	if sgv == null and _main != null:
		sgv = _main.find_child("SystemGraphView", true, false)
	if sgv == null or not sgv.has_method("npc_population_bridge"):
		return null
	return sgv.call("npc_population_bridge")


## Read the project: progress -> the target build time, who is on site. The
## plan's work is spread evenly over its makespan here (a rack's jobs are all
## short), so progress maps straight onto time.
func _poll_status() -> void:
	# A REPLAY (the deploy schedule scrubbing through a finished event): the
	# progress is the trace's, nobody is on site, the run never finishes on
	# its own — the director takes the stamp off when the clock leaves.
	if _run.has("replay_frac"):
		_status = {"found": true, "state": "active",
			"progress": clampf(float(_run.get("replay_frac", 0.0)), 0.0, 1.0), "present": [], "tasks": {}}
	else:
		var bridge := _bridge()
		if bridge == null or not bridge.has_method("linkage_build_status"):
			_status = {"found": false}
			return
		var c3 := global_transform.origin if is_inside_tree() else Vector3.ZERO
		_status = bridge.call("linkage_build_status", str(_run.get("iid", "")), str(_run.get("project_id", "")),
			Vector2(c3.x, c3.z), float(_tl.get("radius_m", 8.0)) + SITE_MARGIN_M)
	if not bool(_status.get("found", false)):
		return
	var mk := float(_tl.get("makespan", 0.0))
	match str(_status.get("state", "")):
		"done":
			if _packup:
				# Everything is back in the yard; the pack effect turns the
				# record into its crate and this site goes with it.
				_t_target = 0.0
			else:
				_t_target = mk + LINGER_S + 1.0
				# A reload of a long-finished build skips the linger; the
				# finished prop's own site, rebuilt the moment the crew's
				# last job unpacked it, carries on from where the pieces
				# were drawn (_carry) so the last ones still go up. Only on
				# a site's FIRST read: a running site that sees "done" (the
				# labour finished between reads, a short build at speed)
				# jumped to the end and the last pieces never went on.
				if not _carried and not _t_seeded:
					_t_disp = maxf(_t_disp, _t_target - 0.5)
		"active":
			var pr := clampf(float(_status.get("progress", 0.0)), 0.0, 1.0)
			_t_target = (1.0 - pr) * mk if _packup else pr * mk
		_:
			# Cancelled: the crew stopped; the rack is the record's again.
			dispose()
			return
	if not _t_seeded:
		_t_seeded = true
		_t_disp = _t_target


## Assign the people on site to lanes: busiest lanes first, an agent keeps
## its lane while it stays. Returns lane -> colour; registers the people as
## stood in (their own bodies hidden by NpcPopulationHost).
func _man_lanes(ws: Array) -> Dictionary:
	var present: Array = _status.get("present", [])
	var here := {}
	for pr in present:
		here[str(pr["id"])] = pr
	for aid in _lane_of.keys():
		if not here.has(aid):
			_lane_of.erase(aid)
	var taken := {}
	for aid in _lane_of:
		taken[int(_lane_of[aid])] = true
	var order: Array = range(mini(ws.size(), _crew.size()))
	var rank := {"work": 0, "carry": 1, "walk": 2, "wait": 3, "idle": 4}
	order.sort_custom(func(a, b):
		var ra := int(rank.get(str((ws[a] as Dictionary).get("activity", "")), 5))
		var rb := int(rank.get(str((ws[b] as Dictionary).get("activity", "")), 5))
		return ra < rb if ra != rb else int(a) < int(b))
	var ids: Array = here.keys()
	ids.sort()
	for aid in ids:
		if _lane_of.has(aid):
			continue
		for lane in order:
			if not taken.has(lane):
				_lane_of[aid] = lane
				taken[lane] = true
				break
	var out := {}
	var stood := {}
	for aid in _lane_of:
		out[int(_lane_of[aid])] = (here[aid] as Dictionary).get("color", Color.WHITE)
		stood[aid] = true
	NpcStandIns.set_for(_stand_key(), stood)
	return out


func manned_count() -> int:
	return _lane_of.size()


func timeline() -> Dictionary:
	return _tl


func last_state() -> Dictionary:
	return _last_state


func crew_figures() -> Array:
	return _crew.map(func(c): return c["fig"])


func unit_node(id: String) -> Node3D:
	return _unit_nodes.get(id) as Node3D


## Fold a Linkage structure to `angle` (a rehearsal's unfold). A heavy
## design (radial copies, coverings) is re-solved at most every few frames
## (its fold_cost_ms), like the deploy runtime's sweep; `force` lands it.
func _drive_fold(angle: float, force: bool = false) -> void:
	var lb := _model as LinkageStructureBuilder
	if lb == null or absf(lb.get_fold_angle() - angle) < 1e-4:
		return
	if not force and lb.fold_cost_ms > LinkageDeployRuntime.HEAVY_FOLD_MS:
		var gap_ms := int(minf(lb.fold_cost_ms * LinkageDeployRuntime.FOLD_GAP_PER_MS,
			LinkageDeployRuntime.MAX_FOLD_GAP_S) * 1000.0)
		if Time.get_ticks_msec() - _fold_ms < gap_ms:
			return
	_fold_ms = Time.get_ticks_msec()
	lb.set_fold_angle(angle)


## "Building · 41 % · crew 6 · 9 min left · seat beam …"
func progress_line() -> String:
	if _tl.is_empty():
		return "No build plan"
	var t := build_time()
	var mk := float(_tl["makespan"])
	if _tail_s > 0.0 and t > mk and t <= mk + _tail_s:
		return I18n.f("Deploying · {tail_s} % open · crew {crew}", {"tail_s": "%d" % (int(100.0 * clampf((t - mk) / _tail_s, 0.0, 1.0))), "crew": "%d" % int(_tl["crew"])})
	if not (_tl["blocked"] as Array).is_empty():
		return I18n.f("The crew can't finish this rack ({blocked} jobs can't start)", {"blocked": "%d" % ((_tl["blocked"] as Array).size())})
	if t < 0.0:
		return I18n.f("Rehearsal starts in {t}", {"t": _fmt_s(-t)})
	if _packup:
		# The plan runs backwards: t falls from the makespan to zero.
		var strike := LinkageDeploySequence.strike_words(_tl, LinkageDeploySequence.step_at(_tl, t)) if _seq \
			else PalletRackBuildPlan.strike_label(str(_last_state.get("stage", "")))
		return I18n.f("Taking down · {mk} % down · crew {crew} · {t} left · {stage}", {"mk": "%d" % (int(100.0 * (1.0 - t / maxf(mk, 1.0)))), "crew": "%d" % int(_tl["crew"]), "t": _fmt_s(maxf(t, 0.0)), "stage": strike})
	if t >= mk:
		return I18n.f("Built in {mk} by a crew of {crew}", {"mk": _fmt_s(mk), "crew": "%d" % int(_tl["crew"])})
	return I18n.f("Building · {mk} % · crew {crew} · {t} left · {stage}", {"mk": "%d" % (int(100.0 * t / maxf(mk, 1.0))), "crew": "%d" % int(_tl["crew"]), "t": _fmt_s(mk - t), "stage": str(_last_state.get("stage", ""))})


## 0..1 through the build (or down through a take-down).
func progress_frac() -> float:
	if _tl.is_empty():
		return 0.0
	var t := build_time()
	var mk := maxf(float(_tl["makespan"]), 1.0)
	if _packup:
		return clampf(1.0 - t / mk, 0.0, 1.0)
	return clampf(t / mk, 0.0, 1.0)


## What the label says in a mode: the long line (full) or "43 %" / "↓ 43 %".
func label_text(mode: String) -> String:
	if mode == BuildLabels.MODE_PCT:
		return BuildLabels.badge_text(progress_frac(), SiteDeploySchedule.ACTION_PACKUP if _packup else "build")
	return progress_line()


func ring_visible() -> bool:
	return is_instance_valid(_ring) and _ring.visible


func label_visible() -> bool:
	return is_instance_valid(_label) and _label.visible


func _hide_label() -> void:
	BuildLabels.set_active(get_instance_id(), false)
	if is_instance_valid(_label):
		_label.visible = false
	if is_instance_valid(_ring):
		_ring.visible = false


## Writes the label (and ring) for the player's Build labels mode. A video of
## the build shows the build, not the HUD text over it.
func _show_label() -> void:
	if not is_instance_valid(_label):
		return
	BuildLabels.set_active(get_instance_id(), true)
	var mode := NpcDisplayPrefs.build_labels()
	var shown := mode != BuildLabels.MODE_OFF and not _filming()
	_label.visible = shown
	if not shown:
		if is_instance_valid(_ring):
			_ring.visible = false
		return
	_label.text = label_text(mode)
	var ring_on := mode == BuildLabels.MODE_PCT
	_label.offset = Vector2.ZERO
	_label.font_size = RING_FONT if ring_on else 26
	if is_instance_valid(_ring):
		_ring.visible = ring_on
		if ring_on:
			var pct := roundi(progress_frac() * 100.0)
			if pct != _ring_pct:
				_ring_pct = pct
				_ring.mesh = _ring_mesh(float(pct) / 100.0)


static func _ring_mesh(frac: float) -> ArrayMesh:
	# A dial: the % sits inside it on a dark disc, the track is a dark ring
	# and the progress arc is amber (the crew-site colour), thick enough to
	# read from across a site.
	var d := BuildLabels.ring_arrays(frac, RING_R_OUT, RING_R_IN, Color(0.04, 0.05, 0.07, 0.8),
		Color(1.0, 0.72, 0.18, 1.0), 48, Color(0.04, 0.05, 0.07, 0.62))
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = d["verts"]
	arr[Mesh.ARRAY_COLOR] = d["colors"]
	arr[Mesh.ARRAY_INDEX] = d["indices"]
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


static func _fmt_s(s: float) -> String:
	var n := int(s)
	return I18n.f("{value} h {value_2} min", {"value": "%d" % (n / 3600), "value_2": "%02d" % ((n % 3600) / 60)}) if n >= 3600 else I18n.f("{maxi} min", {"maxi": "%d" % maxi(1, n / 60)})


# ---------------------------------------------------------------------------
# Per frame
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	PerfSpan.begin("build_site")
	_tick(delta)
	PerfSpan.end("build_site")


func _tick(delta: float) -> void:
	if _disposed or not is_instance_valid(_model):
		set_process(false)
		return
	var r := SimFxRate.rate(_main, SimFxRate.SYS_NPC) if _main != null else 1.0
	_fx_t += delta * r
	# A held clock that still moves (the video export steps it a video frame
	# at a time): the crew's work loops follow those steps, time-lapsed the
	# way SimFxRate time-lapses a fast clock (sqrt), or every hammer froze.
	var ah := float(_main.call("get_absolute_hours")) if _main != null and _main.has_method("get_absolute_hours") else 0.0
	var moved := ah - _last_abs_h if _last_abs_h > 0.0 else 0.0
	if r <= 0.0 and moved > 0.0:
		_fx_t += minf(sqrt(moved * 3600.0 / 30.0), 0.5)
	_last_abs_h = ah
	# How fast the clock runs (x real time, smoothed): at speed the crew's
	# labour moves faster than a 1.2 s ease, and a finished job swaps the
	# pieces for the real structure (or the crate) mid-ease — the last pieces
	# popped. So the read and the ease keep pace with the clock.
	if delta > 0.0 and moved >= 0.0 and moved < 6.0:
		_speed += (moved * 3600.0 / delta - _speed) * minf(delta * 4.0, 1.0)
	if _labour:
		_status_accum += delta
		if _status_accum >= STATUS_EVERY_S / maxf(1.0, _speed / 60.0):
			_status_accum = 0.0
			_poll_status()
			if _disposed:
				return
		var tau := LABOUR_EASE_S / maxf(1.0, sqrt(maxf(_speed, 0.0)) / 4.0)
		_t_disp += (_t_target - _t_disp) * (1.0 - exp(-maxf(delta, 0.0) / tau))
		if absf(_t_target - _t_disp) < 0.01:
			_t_disp = _t_target
	_update(delta)


func _update(delta: float) -> void:
	transform = _site_xf()
	if _labour and not bool(_status.get("found", false)):
		if not _suspended:
			_suspended = true
			_show_model()
			_units_root.visible = false
			_piles.visible = false
			_hide_label()
			_restore_collision()
			for c in _crew:
				(c["fig"] as Node3D).visible = false
				_hide_tools(c)
			NpcStandIns.set_for(_stand_key(), {})
		return
	if _suspended:
		_suspended = false
		_model.visible = false
		_set_crate_visible(false)
		_units_root.visible = true
		_piles.visible = true
		_show_label()
		_unit_sig.clear()
		_coll_ms = 0
	var t := build_time()
	var mk := float(_tl["makespan"])
	if _under_construction():
		# The ghost is never the picture: hold the finished (or fully
		# struck) rack as pieces until the prop is rebuilt for real.
		t = clampf(t, 0.0, mk + LINGER_S)
	if t > mk + _tail_s + LINGER_S or t < -5.0:
		if not _finished:
			_finished = true
			if _tail_s > 0.0:
				_drive_fold(_fold_to, true)
			_show_model()
			_finish_run()
			_units_root.visible = false
			_piles.visible = false
			_hide_label()
			_restore_collision()
			for c in _crew:
				(c["fig"] as Node3D).visible = false
				_hide_tools(c)
		return
	if _finished:
		_finished = false
		_model.visible = false
		_set_crate_visible(false)
		_units_root.visible = true
		_piles.visible = true
		_show_label()
		_unit_sig.clear()
		_coll_ms = 0
	# Re-asserted: the prop may bake its collision after the site attached.
	if Time.get_ticks_msec() - _coll_ms > 1000:
		_coll_ms = Time.get_ticks_msec()
		_prop.set_collision_enabled(false)
	if _seq:
		var sq := LinkageDeploySequence.state_at(_tl, t)
		_last_state = sq
		if _labour and _prop != null:
			_carry[_prop.prop_id] = {"t": _t_disp, "ms": Time.get_ticks_msec(),
				"pid": str(_run.get("project_id", ""))}
		_apply_hexes(sq)
		_apply_crew(sq, delta)
		if Time.get_ticks_msec() - _label_ms > 500:
			_label_ms = Time.get_ticks_msec()
			_show_label()
		return
	var st := PalletRackBuildPlan.state_at(_tl, t)
	_last_state = st
	# Written every frame, not on exit: a rebuilt prop's old site leaves the
	# tree at the END of the frame, after the new site has started.
	if _labour and _prop != null:
		_carry[_prop.prop_id] = {"t": _t_disp, "ms": Time.get_ticks_msec(),
			"pid": str(_run.get("project_id", ""))}
	# A Linkage rehearsal past its last piece: the real structure, opening.
	var unfolding := _tail_s > 0.0 and t > mk
	if _tail_s > 0.0:
		_units_root.visible = not unfolding
		_model.visible = unfolding
		if unfolding:
			var u := smoothstep(0.0, 1.0, clampf((t - mk) / _tail_s, 0.0, 1.0))
			_drive_fold(lerpf(_fold_from, _fold_to, u))
	if not unfolding:
		_apply_units(st["units"])
	_apply_crew(st, delta)
	if Time.get_ticks_msec() - _label_ms > 500:
		_label_ms = Time.get_ticks_msec()
		_show_label()


func _apply_units(units: Dictionary) -> void:
	for id in units:
		var n: Node3D = _unit_nodes.get(id)
		if n == null:
			continue
		var s: Dictionary = units[id]
		var xf: Transform3D = s["xf"]
		# On the ground (yard, carried, set down): on the terrain there.
		var g := float(s.get("g", 0.0))
		if g > 0.0:
			xf = _ground_xf(g, float(s.get("rest", g)), s.get("gxz", Vector2.ZERO)) * xf
		# Off the structure (in the yard, carried, set down, and the first
		# half of being fitted) a piece that packs flat shows its packed shape.
		var packed := g >= 0.5
		var h := hash([(xf.origin * 200.0).round(), (xf.basis.x * 200.0).round(), (xf.basis.y * 200.0).round(),
			bool(s["visible"]), packed])
		if int(_unit_sig.get(id, 0)) == h:
			continue
		_unit_sig[id] = h
		n.transform = xf
		n.visible = bool(s["visible"])
		var pair: Array = _packed_of.get(id, [])
		if not pair.is_empty():
			if pair[0] != null:
				(pair[0] as Node3D).visible = not packed
			(pair[1] as Node3D).visible = packed


func _apply_crew(st: Dictionary, delta: float) -> void:
	var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	var far := cam != null and cam.global_position.distance_to(global_position) > CULL_M + float(_tl["radius_m"])
	var rate := SimFxRate.rate(_main, SimFxRate.SYS_NPC) if _main != null else 1.0
	var ws: Array = st["workers"]
	# Labour mode: a lane is drawn only while a real person is on site for
	# this project, in that person's colour (their own body stood in).
	var manned := _man_lanes(ws) if _labour else {}
	for i in mini(ws.size(), _crew.size()):
		var c: Dictionary = _crew[i]
		var fig: NpcSimpleFigure = c["fig"]
		var shown := not far and (not _labour or manned.has(i))
		fig.visible = shown
		if not shown:
			_hide_tools(c)
			continue
		if _labour:
			var col: Color = manned[i]
			if c.get("tint") != col:
				c["tint"] = col
				fig.set_tint(col)
		_pose_worker(c, ws[i], rate, delta)


func _pose_worker(c: Dictionary, w: Dictionary, rate: float, delta: float) -> void:
	var fig: NpcSimpleFigure = c["fig"]
	var pos: Vector3 = w["pos"]
	var up := pos.y
	pos.y = _ground_local(c, pos) + up
	var face: Vector3 = w["face"]
	var dir := Vector3(face.x - pos.x, 0.0, face.z - pos.z)
	var basis := fig.transform.basis
	if dir.length() > 0.05:
		basis = Basis.looking_at(-dir.normalized(), Vector3.UP)
	fig.transform = Transform3D(basis, pos)
	_hide_tools(c)
	var dt := maxf(delta, 1.0 / 120.0)
	var act := str(w["activity"])
	if act in ["walk", "look", "idle", "wait"] or str(w["clip"]).is_empty():
		fig.clear_clip()
		fig.set_hand_target(0, null)
		fig.set_hand_target(1, null)
		fig.pose("walk" if act == "walk" else "idle", maxf(rate, 0.3) if act == "walk" else 1.0, dt)
		return
	var clip := _clip(str(w["clip"]))
	if clip == null:
		fig.clear_clip()
		fig.pose("idle", 1.0, dt)
		return
	var phase := fposmod(_fx_t + float(w["id"]) * PHASE_SPREAD_S, clip.length_s) if clip.loop \
		else float(w["u"]) * clip.length_s
	var grips := _world_grips(w)
	var rig_kind := str(w["rig"])
	if rig_kind.is_empty():
		_drive(fig, clip, phase, Transform3D(), {}, dt, grips)
		return
	var rig := _rig(rig_kind)
	var tp := FabContextRig.tool_at(rig, phase / maxf(clip.length_s, 0.01))
	var xf: Transform3D = fig.transform * (tp["xform"] as Transform3D)
	var tool_id := str(rig.get("tool_id", ""))
	var socks: Dictionary
	if tool_id.is_empty():
		socks = FabContextRig.beam_sockets()
	else:
		var tool := _tool(c, tool_id)
		tool.visible = true
		tool.transform = xf
		FabToolCatalog.set_spin(tool, float(tp["spin"]))
		socks = tool.get_meta("sockets", {})
	_drive(fig, clip, phase, xf, socks, dt, grips)


# The plan's grips are in the held piece's own frame; the piece's node is
# already posed this frame (units are applied before the crew).
func _world_grips(w: Dictionary) -> Array:
	var g: Array = w.get("grips", [])
	if g.is_empty():
		return []
	var n: Node3D = _unit_nodes.get(str(w.get("grip_unit", "")))
	if n == null or not n.is_inside_tree():
		return []
	var out: Array = []
	for x in g:
		out.append(n.global_transform * (x as Transform3D) if x is Transform3D else null)
	return out


func _drive(fig: NpcSimpleFigure, clip: NpcAnimClip, t: float, tool_xf: Transform3D, socks: Dictionary, dt: float, grips: Array = []) -> void:
	fig.set_clip(clip, t, 1.0)
	for i in 2:
		if i < grips.size() and grips[i] is Transform3D:
			fig.set_hand_target(i, grips[i])
			continue
		var sock := str(clip.ik.get("hand_r" if i == 0 else "hand_l", "none"))
		if sock != "none" and socks.get(sock) is Transform3D:
			fig.set_hand_target(i, global_transform * tool_xf * (socks[sock] as Transform3D))
		else:
			fig.set_hand_target(i, null)
	fig.pose("idle", 0.0, dt)


func _hide_tools(c: Dictionary) -> void:
	for id in c["tools"]:
		(c["tools"][id] as Node3D).visible = false


func _ground_local(c: Dictionary, pos: Vector3) -> float:
	var key := Vector2i(roundi(pos.x * 2.0), roundi(pos.z * 2.0))
	var cache: Dictionary = c["ground"]
	if cache.has(key):
		return cache[key]
	var y := 0.0
	if _main != null and is_inside_tree():
		var wp := global_transform * Vector3(pos.x, 0.0, pos.z)
		var gy := TerrainSurfaceQuery.ground_height_at(_main, wp.x, wp.z)
		if is_finite(gy):
			y = clampf((global_transform.affine_inverse() * Vector3(wp.x, gy, wp.z)).y, -12.0, 12.0)
	if cache.size() > 512:
		cache.clear()
	cache[key] = y
	return y


## The ground plane under a resting stack or bundle at `xz`: fitted (least
## squares) to the ground over its footprint (the plan's rests: stacks and
## set-down spots; ±PLANE_R for anything else), the tilt capped at
## PLANE_MAX_DEG (past that a real yard is levelled up on blocks), then raised
## onto the highest point under it, so a stack lies on the bumps and never
## sinks into the hill. Cached per point: the resting points are few.
func _plane_at(xz: Vector2) -> Dictionary:
	if _planes.has(xz):
		return _planes[xz]
	var half: Vector2 = (_tl.get("rests", {}) as Dictionary).get(xz, Vector2(PLANE_R, PLANE_R))
	half = half.max(Vector2(0.3, 0.3))
	var pts: Array = []
	for i in 3:
		for k in 3:
			var o := Vector2(half.x * (i - 1), half.y * (k - 1))
			pts.append(Vector3(o.x, _ground_raw(xz + o), o.y))
	var y0 := 0.0
	var sxx := 0.0
	var szz := 0.0
	var sxy := 0.0
	var szy := 0.0
	for q in pts:
		y0 += (q as Vector3).y
	y0 /= float(pts.size())
	for q in pts:
		var v := q as Vector3
		sxx += v.x * v.x
		szz += v.z * v.z
		sxy += v.x * (v.y - y0)
		szy += v.z * (v.y - y0)
	# The samples are a symmetric grid, so x and z decouple.
	var dx := sxy / maxf(sxx, 1e-6)
	var dz := szy / maxf(szz, 1e-6)
	var n := Vector3(-dx, 1.0, -dz).normalized()
	var ang := n.angle_to(Vector3.UP)
	var cap := deg_to_rad(PLANE_MAX_DEG)
	if ang > cap:
		n = Vector3.UP.slerp(n, cap / ang).normalized()
	# Onto the highest point under it: the plane's height over each sample.
	var lift := -INF
	for q in pts:
		var v := q as Vector3
		lift = maxf(lift, v.y - (y0 - (n.x * v.x + n.z * v.z) / n.y))
	if _planes.size() > 1024:
		_planes.clear()
	_planes[xz] = {"y": y0 + lift, "n": n}
	return _planes[xz]


## Site-frame ground height at xz, uncached (0 off the terrain).
func _ground_raw(xz: Vector2) -> float:
	if _main == null or not is_inside_tree():
		return 0.0
	var wp := global_transform * Vector3(xz.x, 0.0, xz.y)
	var gy := TerrainSurfaceQuery.ground_height_at(_main, wp.x, wp.z)
	if not is_finite(gy):
		return 0.0
	return clampf((global_transform.affine_inverse() * Vector3(wp.x, gy, wp.z)).y, -12.0, 12.0)


## A piece posed on flat ground at the rack's base, moved onto the terrain at
## xz: raised by g x the ground there, tilted to its slope by rest.
func _ground_xf(g: float, rest: float, xz: Vector2) -> Transform3D:
	var y := 0.0
	var bas := Basis()
	if rest > 0.0:
		var pl := _plane_at(xz)
		y = float(pl["y"])
		bas = Basis(Quaternion.IDENTITY.slerp(Quaternion(Vector3.UP, pl["n"]), rest))
	else:
		y = _ground_local(_yard_ground, Vector3(xz.x, 0.0, xz.y))
	var piv := Vector3(xz.x, 0.0, xz.y)
	return Transform3D(bas, piv + Vector3(0.0, g * y, 0.0)) * Transform3D(Basis(), -piv)


func _rig(kind: String) -> Dictionary:
	if not _rigs.has(kind):
		_rigs[kind] = FabContextRig.setup(kind)
	return _rigs[kind]


func _clip(id: String) -> NpcAnimClip:
	if id.is_empty():
		return null
	if not _clips.has(id):
		_clips[id] = NpcAnimClip.load_clip(id)
	return _clips[id]


func _tool(c: Dictionary, id: String) -> Node3D:
	var tools: Dictionary = c["tools"]
	if not tools.has(id):
		var t := FabToolCatalog.build(id)
		add_child(t)
		tools[id] = t
	return tools[id]


# ---------------------------------------------------------------------------
# Building the site
# ---------------------------------------------------------------------------

func _build_crew() -> void:
	var n := int(_tl.get("crew", DEFAULT_CREW))
	for i in n:
		var fig := NpcSimpleFigure.new()
		fig.hi_detail = true
		fig.name = "Builder%d" % i
		add_child(fig)
		var key := "%s_rack_builder_%d" % [_prop.prop_id, i]
		fig.setup(key, Color.from_hsv(NpcHash.unit01(key, "tint"), 0.45, 0.9))
		fig.set_mocap_allowed(false)
		_crew.append({"fig": fig, "tools": {}, "ground": {}})


## What the crew is doing, over the rack (seen through it, like a map pin).
## The 🎬 export (or its preview) holds the clock.
func _filming() -> bool:
	if _main == null or not _main.has_method("clock_hold_owner"):
		return false
	return str(_main.call("clock_hold_owner")) in [ClimelapseCapture.CLOCK_OWNER, "climelapse_preview"]


func _build_label() -> void:
	_label = Label3D.new()
	_label.name = "Progress"
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.fixed_size = true
	_label.pixel_size = 0.0007
	_label.font_size = 26
	_label.outline_size = 8
	_label.modulate = Color(1.0, 0.93, 0.72)
	_label.render_priority = 1   # over the dial
	var b: AABB = _tl.get("bounds", AABB())
	_label.position = Vector3(b.get_center().x, b.end.y + 1.2, b.get_center().z)
	add_child(_label)
	_ring = MeshInstance3D.new()
	_ring.name = "ProgressRing"
	var rm := StandardMaterial3D.new()
	rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rm.vertex_color_use_as_albedo = true
	rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	rm.no_depth_test = true
	rm.fixed_size = true
	rm.cull_mode = BaseMaterial3D.CULL_DISABLED
	rm.vertex_color_is_srgb = true
	rm.render_priority = -1   # under the % text
	_ring.material_override = rm
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.position = _label.position
	_ring.visible = false
	add_child(_ring)


## Timber bearers across the underside of every stack in the yard, on the
## ground under the stack.
func _build_piles() -> void:
	_piles = Node3D.new()
	_piles.name = "Piles"
	add_child(_piles)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.36, 0.27, 0.18)
	mat.roughness = 0.9
	var h := PalletRackBuildPlan.DUNNAGE_H
	for st in _tl.get("stacks", []):
		var c: Vector3 = st["centre"]
		var sz: Vector3 = st["size"]
		# The same ground the stack's pieces lie on (unit_pose's gxz = centre),
		# along the stack's own length.
		var gxf := _ground_xf(1.0, 1.0, Vector2(c.x, c.z)) * Transform3D(st.get("basis", Basis()), c)
		var n := clampi(ceili(sz.z / 1.3) + 1, 2, 5)
		var bm := BoxMesh.new()
		bm.size = Vector3(sz.x + 0.15, h, h)
		for k in n:
			var mi := MeshInstance3D.new()
			mi.mesh = bm
			mi.material_override = mat
			var z := lerpf(sz.z * 0.5 - 0.2, -sz.z * 0.5 + 0.2, float(k) / float(n - 1))
			mi.transform = gxf * Transform3D(Basis(), Vector3(0.0, h * 0.5, z))
			mi.set_meta("stack", int(st.get("index", 0)))
			_piles.add_child(mi)
