class_name DisplayLabRuntime
extends Node

## A placed Display Lab screen or projector in the world (F-032 Phase 2a).
##
## A PANEL glows: its Screen quad emits the test pattern (one ShaderMaterial
## per display), bright enough to cross Main's glow threshold at night, and one
## OmniLight3D in front of it lights the room. A PROJECTOR puts its picture on
## the surface it faces as a PATCH (an additive mesh 5 mm off the wall, sized
## by DisplayThrow, dimmer where the simplified lux is lower) and lights the
## room with one SpotLight3D whose cone just holds the off-axis frustum.
##
## Lit = the record's `display_spec.on` is not false (default on) AND, when the
## record is bound to a graph item (`graph_item_id`, Phase 2b), that item is
## switched on and the site's AC is up (PlacedLightPower's gate). Polled twice
## a second; nothing here runs per frame but two countdowns.
##
## The patch: 4 corner rays + 1 centre ray through DisplayThrow.ray_dir, cast
## on spawn, when the prop moves and every 2 s while lit (never per frame),
## the prop's own body excluded. Hits on one plane -> the picture is laid out
## on that plane analytically (DisplayBuilder.patch_grid_on_plane, the same
## maths as DisplayThrow.patch_corners). Not planar -> a 6 x 4 grid of rays;
## the mesh follows the hits when they are one continuous surface. Nothing in
## range, the ground, or several surfaces -> no patch, and `patch_reason` (also
## a small label over the projector) says why; the light still lights the room.
##
## Node name: DisplayRuntime_<prop id>, NOT a shared name: GraphAcLoad's
## `_resolve_node` fallback matches a device path by its last name, and a
## shared name would hand one display's watts to another (Phase 2b binds it).
## `get_current_power()` is 0 unless lit. It is deliberately NOT in the
## `power_consumers` group (solar_bridge would count it twice, the
## string-light trap).
##
## FEED (Phase 3). `display_spec.feed` says what it shows. A pattern is the
## built-in test picture; anything else is a source on the DisplayFeedBus
## (a Main child, found through ServiceLocator): the runtime `acquire`s it,
## puts the bus's texture on the screen and the projector's patch, and every
## poll tells the bus how hard it is being watched (DisplayFeed.rate_hz: lit,
## within 25 m of the active camera, on screen). Released on exit. A simcam
## with no fixed view looks out from 2 m in front of the screen.
##
## Autoload-free: PlacedPropRuntime names this class, and selftests load that
## under --script.

const NODE_PREFIX := "DisplayRuntime_"
const GROUP := "displaylab_runtimes"
const POLL_S := 0.5
const RECAST_S := 2.0
const RAY_RANGE_M := 30.0
## Hits within this of one plane (plus 1 % of the distance) are a flat wall.
const PLANAR_TOL_M := 0.02
const GRID_COLS := 6
const GRID_ROWS := 4
const LABEL_RANGE_M := 14.0

const REASON_NOTHING := "No surface in front of the lens (within 30 m)"
const REASON_PART := "Part of the picture misses the surface"
const REASON_GROUND := "It is pointing at the ground: stand a wall or a screen in front of it"
const REASON_SEVERAL := "The picture falls across more than one surface"

var _prop: Node3D = null
var _prop_id := ""
var _spec: Dictionary = {}
var _spec_hash := 0
var _model: Node3D = null
var _light: Light3D = null
var _patch: MeshInstance3D = null
var _patch_mat: ShaderMaterial = null
var _label: Label3D = null
var _lit := false
var _night := 1.0
var _state: Dictionary = {"screen_energy": 0.0, "light_energy": 0.0}
var _poll := 0.0
var _recast_in := 0.3
var _last_xf := Transform3D.IDENTITY
var _grid: Dictionary = {}
var _patch_mode := ""
var _patch_reason := ""
var _patch_sig := 0
var _casts := 0
var _path_gid := ""
var _feed: Dictionary = {}
var _feed_key := ""
var _feed_tex: Texture2D = null
var _feed_hz := 0.0
var _feed_dist := INF
var _feed_on_screen := false


static func node_name_for(prop_id: String) -> String:
	return (NODE_PREFIX + prop_id).validate_node_name()


static func attach(prop: Node3D, rec: Dictionary) -> void:
	if str(rec.get("model_id", "")) != DisplayBuilder.MODEL_ID:
		return
	var pid := str(rec.get("id", ""))
	var nm := node_name_for(pid)
	if prop.get_node_or_null(nm) != null:
		return
	var rt := DisplayLabRuntime.new()
	rt.name = nm
	rt._prop = prop
	rt._prop_id = pid
	var sp: Variant = rec.get("display_spec")
	rt._spec = DisplaySpec.resolve(sp as Dictionary if sp is Dictionary else {})
	rt._spec_hash = hash(sp) if sp is Dictionary else 0
	prop.add_child(rt)


## The runtime of a placed display (null when the prop has none).
static func of_prop(prop: Node) -> DisplayLabRuntime:
	if prop == null:
		return null
	for c in prop.get_children():
		if c is DisplayLabRuntime:
			return c as DisplayLabRuntime
	return null


func _ready() -> void:
	add_to_group(GROUP)
	_model = _prop.get_node_or_null("ModelRoot") as Node3D
	if _model == null:
		set_process(false)
		return
	# One material per display: the builder made this one for this model, but
	# a duplicate guarantees no other screen shares its uniforms.
	var screen := _model.get_node_or_null(DisplayBuilder.SCREEN_NODE) as MeshInstance3D
	if screen != null and screen.material_override is ShaderMaterial:
		screen.material_override = (screen.material_override as ShaderMaterial).duplicate()
	if _model.get_node_or_null(DisplayBuilder.LIGHT_NODE) == null:
		_light = DisplayBuilder.make_light(_spec)
		_model.add_child(_light)
	else:
		_light = _model.get_node_or_null(DisplayBuilder.LIGHT_NODE) as Light3D
	if is_projector():
		_patch = MeshInstance3D.new()
		_patch.name = "Patch"
		_patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_patch.visible = false
		_patch_mat = DisplayBuilder.patch_material(DisplayBuilder.pattern_of(_spec))
		_patch.material_override = _patch_mat
		# A plain Node's Node3D child has no 3D parent: its transform is the
		# world's, which is where the patch's points are.
		add_child(_patch)
		_label = Label3D.new()
		_label.name = "DisplayNote"
		_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_label.pixel_size = 0.0016
		_label.font_size = 28
		_label.outline_size = 8
		_label.no_depth_test = true
		_label.modulate = Color(1.0, 0.78, 0.45)
		_label.visibility_range_end = LABEL_RANGE_M
		_label.visible = false
		var pd := DisplayBuilder.projector_dims(_spec)
		_label.position = Vector3(0.0, float(pd["feet_h"]) + (pd["body"] as Vector3).y + 0.22, 0.0)
		_prop.add_child.call_deferred(_label)
	_refresh.call_deferred(true)


func _process(delta: float) -> void:
	_poll -= delta
	if _poll <= 0.0:
		_poll = POLL_S
		_refresh(false)
	if _lit and _patch != null:
		_recast_in -= delta
		if _recast_in <= 0.0:
			recast_now()


# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------

func is_projector() -> bool:
	return DisplayBuilder.is_projector(_spec)


func prop_id() -> String:
	return _prop_id


func spec() -> Dictionary:
	return _spec


func is_lit() -> bool:
	return _lit


## The screen's emission now (0 when off, and for a projector).
func screen_energy() -> float:
	return float(_state.get("screen_energy", 0.0))


func light() -> Light3D:
	return _light


func light_energy() -> float:
	return _light.light_energy if _light != null and _light.visible else 0.0


## Wall watts now: DisplaySpec.watts_at at the spec's brightness while lit,
## else 0.
func get_current_power() -> float:
	if not _lit:
		return 0.0
	return DisplaySpec.watts_at(_spec, float(_spec.get("brightness", 1.0)))


## Switch the display on or off: writes `display_spec.on` on the prop's record
## (saved) and shows it at once.
func set_on(on: bool) -> void:
	var main := _main_node()
	var rec := PlacedPropService.get_prop_record(main, _prop_id)
	var cur: Variant = rec.get("display_spec")
	var sp: Dictionary = (cur as Dictionary).duplicate(true) if cur is Dictionary else _spec.duplicate(true)
	sp["on"] = on
	if not rec.is_empty():
		PlacedPropService.update_prop_record(main, _prop_id, {"display_spec": sp}, false)
	else:
		_spec = DisplaySpec.resolve(sp)
	_refresh(true)


## Read the record and the power gate again now (checks; the poll does this
## twice a second).
func refresh_now() -> void:
	_refresh(true)


func _main_node() -> Node:
	var n: Node = _prop
	while n != null:
		if n.has_method("open_displaylab") or n.name == "Main":
			return n
		n = n.get_parent()
	return get_tree().current_scene if is_inside_tree() else null


func _want_lit(rec: Dictionary, main: Node) -> bool:
	if _spec.has("on") and not bool(_spec.get("on", true)):
		return false
	var gid := str(rec.get("graph_item_id", ""))
	if gid.is_empty():
		return true
	return PlacedLightPower.graph_item_on(gid) and PlacedLightPower.ac_available(main)


func _exit_tree() -> void:
	_release_feed()


func _refresh(force: bool) -> void:
	if _model == null or not is_instance_valid(_model) or not is_inside_tree():
		return
	var main := _main_node()
	var rec := PlacedPropService.get_prop_record(main, _prop_id) if main != null else {}
	var changed := force
	var sp: Variant = rec.get("display_spec")
	if sp is Dictionary:
		var h := hash(sp)
		if h != _spec_hash:
			_spec_hash = h
			_spec = DisplaySpec.resolve(sp as Dictionary)
			changed = true
			_recast_in = 0.0
			if _patch_mat != null:
				_patch_mat.set_shader_parameter("tex", DisplayPatterns.texture(DisplayBuilder.pattern_of(_spec)))
	_assert_device_path(str(rec.get("graph_item_id", "")))
	var want := _want_lit(rec, main)
	var night := PlacedLightPower.night_factor(main)
	if want != _lit or absf(night - _night) > 0.02:
		changed = true
	var xf := _model.global_transform
	if not xf.is_equal_approx(_last_xf):
		_last_xf = xf
		_recast_in = 0.0
	if _sync_feed(want):
		changed = true
	if not changed:
		return
	if want and not _lit:
		_recast_in = 0.0
	_lit = want
	_night = night
	_state = DisplayBuilder.apply_state(_model, _spec, _lit, _night, _feed_tex)
	_apply_patch_tex()
	_sync_patch()


# ---------------------------------------------------------------------------
# The feed
# ---------------------------------------------------------------------------

func _consumer_id() -> String:
	return "display:" + _prop_id


func _screen_xf() -> Transform3D:
	var screen := _model.get_node_or_null(DisplayBuilder.SCREEN_NODE) as Node3D
	return screen.global_transform if screen != null else _model.global_transform


## The point the display is looked at by: a screen's middle, a projector's
## picture (its patch) or its lens.
func _watch_point() -> Vector3:
	if is_projector():
		var c := patch_corners()
		if c.size() == 4:
			return (c[0] + c[1] + c[2] + c[3]) * 0.25
		return lens_xf().origin
	return _screen_xf().origin


## Is the display where a watcher would see it: the active camera's distance
## to it and whether it is in view (a screen seen from behind is not).
func _watching() -> Dictionary:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null or _model == null or not _prop.is_visible_in_tree():
		return {"dist": INF, "on": false}
	var p := _watch_point()
	var d := cam.global_position.distance_to(p)
	var on := cam.is_position_in_frustum(p)
	if on and not is_projector():
		on = _screen_xf().basis.z.dot(cam.global_position - p) > 0.0
	return {"dist": d, "on": on}


## Bring the bus in line with the spec's feed and how it is watched. Returns
## true when the picture's texture changed (the caller redraws the screen).
func _sync_feed(powered: bool) -> bool:
	var f := DisplayFeed.parse(_spec.get("feed"))
	var kind := str(f["kind"])
	var bus: DisplayFeedBus = DisplayFeedBus.find() if kind != "pattern" else null
	if kind == "pattern" or bus == null:
		if _feed_key != "":
			_release_feed()
			return true
		return false
	f = DisplayFeed.with_front(f, _screen_xf())
	var key := DisplayFeed.key_of(f)
	var changed := false
	var cid := _consumer_id()
	if key != _feed_key:
		bus.release(cid)
		_feed_tex = bus.acquire(f, cid)
		_feed = f
		_feed_key = key
		changed = true
	else:
		var t := bus.texture_of(cid)
		if t != _feed_tex:
			_feed_tex = t
			changed = true
	var w := _watching()
	_feed_dist = float(w["dist"])
	_feed_on_screen = bool(w["on"])
	var on_flag := not (_spec.has("on") and not bool(_spec.get("on", true)))
	_feed_hz = DisplayFeed.rate_hz(kind, powered, on_flag, _feed_dist, _feed_on_screen)
	bus.set_demand(cid, _feed_hz)
	return changed


func _release_feed() -> void:
	if _feed_key != "":
		var bus := DisplayFeedBus.find()
		if bus != null:
			bus.release(_consumer_id())
	_feed_key = ""
	_feed_tex = null
	_feed = {}
	_feed_hz = 0.0
	if _model != null and is_instance_valid(_model):
		var screen := _model.get_node_or_null(DisplayBuilder.SCREEN_NODE) as MeshInstance3D
		if screen != null and screen.material_override is ShaderMaterial:
			(screen.material_override as ShaderMaterial).set_shader_parameter("tex", DisplayPatterns.texture(DisplayBuilder.pattern_of(_spec)))
	_apply_patch_tex()


func _apply_patch_tex() -> void:
	if _patch_mat != null:
		_patch_mat.set_shader_parameter("tex", _feed_tex if _feed_tex != null else DisplayPatterns.texture(DisplayBuilder.pattern_of(_spec)))


## The feed this display asks the bus for ({} while it shows a pattern).
func feed() -> Dictionary:
	return _feed


func feed_key() -> String:
	return _feed_key


func feed_texture() -> Texture2D:
	return _feed_tex


## The demand it last told the bus (Hz; DisplayFeed.NATIVE_HZ = keep running).
func feed_demand() -> float:
	return _feed_hz


## {dist, on_screen} as last judged (checks).
func feed_watch() -> Dictionary:
	return {"dist": _feed_dist, "on_screen": _feed_on_screen}


## The texture the screen's material is drawing now (null for a projector).
func screen_texture() -> Texture2D:
	if _model == null or not is_instance_valid(_model):
		return null
	var screen := _model.get_node_or_null(DisplayBuilder.SCREEN_NODE) as MeshInstance3D
	if screen != null and screen.material_override is ShaderMaterial:
		return (screen.material_override as ShaderMaterial).get_shader_parameter("tex") as Texture2D
	return null


## The bound graph node bills what get_current_power() says through its
## scene_device_path. seed_display writes it; this re-asserts it only when it
## differs (a rebuilt prop, a node placed from the graph), once per binding.
func _assert_device_path(gid: String) -> void:
	if gid.is_empty() or gid == _path_gid:
		return
	var gv := ServiceLocator.graph()
	if gv == null or not is_instance_valid(gv):
		return
	var model: Variant = gv.get("model")
	if model == null:
		return
	var item: Dictionary = model.call("get_item", gid)
	if item.is_empty():
		return
	_path_gid = gid
	var specs: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
	var want := str(get_path())
	if str(specs.get("scene_device_path", "")) == want:
		return
	specs["scene_device_path"] = want
	model.call("update_item", gid, {"specs": specs})


func _sync_patch() -> void:
	if _patch == null:
		return
	var show := _lit and not _grid.is_empty() and _prop.is_visible_in_tree()
	_patch.visible = show
	if _patch_mat != null:
		_patch_mat.set_shader_parameter("gain", DisplayPhoto.patch_exposure(_night) if _lit else 0.0)
	if _label != null:
		_label.visible = _lit and _grid.is_empty() and _patch_reason != ""
		_label.text = _patch_reason


# ---------------------------------------------------------------------------
# The projector's picture on what it faces
# ---------------------------------------------------------------------------

## The lens in the world: origin = the lens point, basis = the projector
## frame (forward -Z, up +Y), scale dropped.
func lens_xf() -> Transform3D:
	return lens_xf_of(_model.global_transform, _spec)


static func lens_xf_of(model_xf: Transform3D, spec: Dictionary) -> Transform3D:
	return Transform3D(model_xf.basis.orthonormalized(), model_xf * DisplayBuilder.lens_local(spec))


func has_patch() -> bool:
	return _patch != null and _patch.visible and not _grid.is_empty()


## The picture's corners in the world: bottom-left, bottom-right, top-right,
## top-left as the projector sees them (empty with no patch).
func patch_corners() -> PackedVector3Array:
	return DisplayBuilder.patch_grid_corners(_grid)


## "plane" (a flat wall, laid out analytically), "grid" (a mesh over the
## hits) or "" (no patch).
func patch_mode() -> String:
	return _patch_mode


## Why there is no patch ("" when there is one).
func patch_reason() -> String:
	return _patch_reason


func patch_node() -> MeshInstance3D:
	return _patch


## How many times the rays were cast (checks: never per frame).
func cast_count() -> int:
	return _casts


## Cast the rays and lay the patch out now.
func recast_now() -> void:
	_recast_in = RECAST_S
	if _patch == null or _model == null or not is_inside_tree():
		return
	var world := _prop.get_world_3d()
	if world == null:
		return
	var space := world.direct_space_state
	if space == null:
		return
	_casts += 1
	var lxf := lens_xf()
	var exclude: Array[RID] = []
	for c in _prop.get_children():
		if c is CollisionObject3D:
			exclude.append((c as CollisionObject3D).get_rid())
	var grid := {}
	var mode := ""
	var reason := ""
	var centre := _cast(space, lxf, Vector2.ZERO, exclude)
	var corners: Array = []
	var missed := 0
	for uv in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		var h := _cast(space, lxf, uv, exclude)
		if h.is_empty():
			missed += 1
		corners.append(h)
	if centre.is_empty() and missed == 4:
		reason = REASON_NOTHING
	elif centre.is_empty() or missed > 0:
		reason = REASON_PART
	elif _is_ground(centre):
		reason = REASON_GROUND
	else:
		var n: Vector3 = centre["normal"]
		var p: Vector3 = centre["position"]
		var plane := Plane(n, p)
		var flat := true
		for h in corners:
			var hp: Vector3 = (h as Dictionary)["position"]
			var tol := PLANAR_TOL_M + 0.01 * lxf.origin.distance_to(hp)
			if absf(plane.distance_to(hp)) > tol or ((h as Dictionary)["normal"] as Vector3).dot(n) < 0.9:
				flat = false
		if flat:
			grid = DisplayBuilder.patch_grid_on_plane(lxf, _spec, plane)
			mode = "plane"
			if grid.is_empty():
				reason = REASON_PART
				mode = ""
		else:
			var res := _cast_grid(space, lxf, exclude)
			grid = res.get("grid", {}) as Dictionary
			reason = str(res.get("reason", ""))
			mode = "grid" if not grid.is_empty() else ""
	_patch_mode = mode
	_patch_reason = reason
	set_meta("patch_reason", reason)
	var sig := hash([mode, reason, _spec_hash, _round_pts(DisplayBuilder.patch_grid_corners(grid))])
	if sig != _patch_sig or grid.is_empty() != _grid.is_empty():
		_patch_sig = sig
		_grid = grid
		if grid.is_empty():
			_patch.mesh = null
		else:
			var pts: PackedVector3Array = grid["points"]
			var origin := pts[pts.size() >> 1]
			_patch.mesh = DisplayBuilder.patch_mesh(grid, origin)
			_patch.transform = Transform3D(Basis.IDENTITY, origin)
	_sync_patch()


func _round_pts(pts: PackedVector3Array) -> Array:
	var out: Array = []
	for p in pts:
		out.append(Vector3i(roundi(p.x * 1000.0), roundi(p.y * 1000.0), roundi(p.z * 1000.0)))
	return out


## One ray through pixel uv: {} or {position, normal, collider, shape}.
func _cast(space: PhysicsDirectSpaceState3D, lxf: Transform3D, uv: Vector2, exclude: Array[RID]) -> Dictionary:
	var d := (lxf.basis * DisplayThrow.ray_dir(_spec, uv)).normalized()
	var q := PhysicsRayQueryParameters3D.create(lxf.origin, lxf.origin + d * RAY_RANGE_M)
	q.exclude = exclude
	q.collide_with_areas = false
	return space.intersect_ray(q)


## The ground (terrain), which a projected picture never looks right on.
func _is_ground(hit: Dictionary) -> bool:
	var col: Variant = hit.get("collider")
	if not (col is Node):
		return false
	if col is CollisionObject3D:
		var co := col as CollisionObject3D
		var owner_id := co.shape_find_owner(int(hit.get("shape", 0)))
		if co.shape_owner_get_shape_count(owner_id) > 0 and co.shape_owner_get_shape(owner_id, 0) is HeightMapShape3D:
			return true
	var n: Node = col as Node
	while n != null:
		if n is PlacedProp:
			return false
		var nm := str(n.name)
		if nm.contains("Terrain") or nm.contains("HeightField") or nm.contains("Ground") or nm.contains("Earthworks"):
			return true
		n = n.get_parent()
	return false


## The 6 x 4 grid of rays for a surface that is not flat: every ray must land,
## not on the ground, and neighbours must be one continuous surface.
func _cast_grid(space: PhysicsDirectSpaceState3D, lxf: Transform3D, exclude: Array[RID]) -> Dictionary:
	var pts := PackedVector3Array()
	var nrm := PackedVector3Array()
	var depth := PackedFloat32Array()
	var inv := lxf.affine_inverse()
	for j in GRID_ROWS + 1:
		for i in GRID_COLS + 1:
			var uv := Vector2(-1.0 + 2.0 * float(i) / float(GRID_COLS), -1.0 + 2.0 * float(j) / float(GRID_ROWS))
			var h := _cast(space, lxf, uv, exclude)
			if h.is_empty():
				return {"reason": REASON_PART}
			if _is_ground(h):
				return {"reason": REASON_GROUND}
			pts.append(h["position"] as Vector3)
			nrm.append(h["normal"] as Vector3)
			depth.append(-(inv * (h["position"] as Vector3)).z)
	var w := GRID_COLS + 1
	for j in GRID_ROWS + 1:
		for i in GRID_COLS + 1:
			var k := j * w + i
			for nb in [k + 1 if i < GRID_COLS else -1, k + w if j < GRID_ROWS else -1]:
				if int(nb) < 0:
					continue
				var a := depth[k]
				var b := depth[int(nb)]
				if absf(a - b) > 0.3 * minf(a, b) + 0.05:
					return {"reason": REASON_SEVERAL}
	return {"grid": DisplayBuilder.finish_patch_grid(lxf, _spec, GRID_COLS, GRID_ROWS, pts, nrm)}
