class_name SnowCoverMap
extends Node

## What lies under a roof has no snow (F-051 Phase 4a): a child of SnowRuntime ("Cover") that keeps a map of
## the TOPS of the houses, props, camps and solar arrays in a WINDOW_M square round the camera, PX x PX, and
## publishes it as two shader globals (project.godot):
##   snow_cover_tex   world height of the top of what covers a spot, NONE where nothing does;
##   snow_cover_rect  (smallest x, smallest z, 1 / WINDOW_M, 0 off | 1 drawn from above | 2 the plain map).
## The ground reads it through core/snow/snow_cover.gdshaderinc. LOOK ONLY.
##
## Two ways to make it, by graphics tier (`mode_for`):
##   "gpu"  a camera of its own looks straight down at render layer LAYER alone, which the structures get
##          BESIDE their own layers while they are inside the window; SnowCoverGpu turns its depth into
##          heights. A mesh for far away stands in where a model has one, on STAND_LAYER, which no other
##          camera's mask holds, and shown only for the one drawing.
##   "cpu"  outlines of the mapped houses, boxes of the props and camps, filled on a worker (SnowRaster).
##          It knows no shapes, so it is for the ground alone (w 2).
##
## WHEN. Only while snow lies in the window; otherwise it takes its layers off and sleeps. It is made again
## when the camera has moved a SNAP_M step or a structure changed, at most every MIN_PERIOD_S, on a turn from
## FramePacer. Standing still draws nothing. A thing that is moving (a vehicle being driven, a prop being
## dragged) is no cover until it has stood still. While a sun and shade study runs nothing here moves: the
## study remembers the layers it found and puts them back.

const WINDOW_M := 256.0
const PX := 512
const SNAP_M := 16.0
## The one render layer the drawn structures share while they are cover.
const LAYER := 1 << 14
## Stand-ins only. Cameras draw layers 1 to 20 (their default mask), so nobody but this map's sees it.
const STAND_LAYER := 1 << 24
## The graphics card draws the map from the High tier up; false = the plain map at every tier.
const GPU_MAP := true
const NONE := SnowRaster.NONE

const LOOK_S := 0.5
const MIN_PERIOD_S := 0.5
const COLLECT_USEC := 900
## Structures this far outside the window keep their layer, so a walk back and forth over an edge is free.
const KEEP_M := 24.0
const VEHICLE_STILL_S := 5.0
const STILL_S := 0.8
## Something under construction is looked at again this often, everything else in turn, one a look.
const BUILD_S := 10.0
## A window that is not drawing (minimised) never answers: ask again after this many frames.
const LOST_FRAMES := 60
const SNOW_MIN_M := 0.004
const OFF := Vector4(0.0, 0.0, 1.0, 0.0)
const STUDY_GROUP := "solar_access_studies"
const BUILD_SITE := "RackBuildSite"

enum { IDLE, QUEUED, READY }


## One structure: a house block, a prop, a camp, a solar array.
class Unit extends RefCounted:
	var id := 0
	var root := ""
	var state := IDLE
	var skip := false
	var vehicle := false
	var building := false
	var moving := false
	var moved_ms := 0
	var seen_ms := 0
	var xf := Transform3D()
	var rect := Rect2()
	var parts := PackedInt64Array()
	var stands: Array = []
	var box := AABB()
	var draws := 0
	var left := 0
	var sig := 0


## For checks: "" = by tier, else "gpu" | "cpu" | "off".
var mode_override := ""
## For checks: false keeps every small part too.
var filter_on := true

var _loader: Node
var _main: Node
var _snow: Node
var _camera: WeakRef = null
var _headless := false
var _enabled := true

var _mode := "off"
var _acc := LOOK_S
var _units: Dictionary = {}
var _queue: Array = []
var _work: SnowCoverParts = null
var _work_id := 0
var _turn := 0
var _origin := Vector2.ZERO
var _placed := false
var _prev: Dictionary = {}
var _waited := 0
var _hi_origin := Vector2(INF, INF)
var _hi_y := 0.0

# The drawn map.
var _gpu: SnowCoverGpu
var _cap: SnowCoverGpu.Capture
var _vp: SubViewport
var _cam: Camera3D
var _armed := -1
var _taken := 0
var _asking := false
var _reading := false
var _ask_frame := 0
var _serial := 0
var _asked: Dictionary = {}

# The plain map.
var _task := -1
var _job: Dictionary = {}
var _houses: Array = []
var _house_src: Array = []
var _house_at := 0
var _house_tops: Dictionary = {}
var _house_sig := ""

# What the shaders have.
var _tex: ImageTexture = null
var _img: Image = null
var _rect := OFF
var _rect_sent := false
var _renders := 0


func setup(loader: Node, main: Node, snow: Node) -> void:
	_loader = loader
	_main = main
	_snow = snow


func _ready() -> void:
	_headless = DisplayServer.get_name() == "headless"
	_push(OFF)


func _exit_tree() -> void:
	_join()
	_sleep()
	_drop_rig()
	_push(OFF)
	_tex = null
	_img = null


# --- the rules (pure) ---------------------------------------------------------------------------------------

## The window's smallest corner for a camera at `xz`: it moves in whole SNAP_M steps.
static func origin_for(xz: Vector2) -> Vector2:
	return (xz / SNAP_M).round() * SNAP_M - Vector2.ONE * WINDOW_M * 0.5


## Is a new map wanted? {t (s), origin, sig, mode, snow}; `prev` is the last one made, {} for none.
static func needs_update(prev: Dictionary, now: Dictionary) -> bool:
	if not bool(now["snow"]) or str(now["mode"]) == "off":
		return false
	if prev.is_empty():
		return true
	if float(now["t"]) - float(prev["t"]) < MIN_PERIOD_S:
		return false
	return now["origin"] != prev["origin"] or now["sig"] != prev["sig"] or now["mode"] != prev["mode"]


## Low draws none, Medium and a machine with no compute the plain map, High and Ultra the drawn one.
static func mode_for(tier: int, has_gpu: bool) -> String:
	if tier <= 0:
		return "off"
	return "gpu" if tier >= 2 and has_gpu and GPU_MAP else "cpu"


# --- the tick ----------------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _headless or _main == null or not is_instance_valid(_main) or _loader == null or not is_instance_valid(_loader):
		return
	_tend_rig()
	_poll_worker()
	if _study_runs():
		return
	_acc += delta
	if _acc >= LOOK_S:
		_acc = 0.0
		PerfSpan.begin("snow_cover")
		_look()
		PerfSpan.end("snow_cover")
	if _mode == "off":
		return
	PerfSpan.begin("snow_cover")
	_collect(COLLECT_USEC)
	_maybe_make()
	PerfSpan.end("snow_cover")


func _study_runs() -> bool:
	for s in get_tree().get_nodes_in_group(STUDY_GROUP):
		if s.has_method("is_running") and bool(s.call("is_running")):
			return true
	return false


func _look() -> void:
	var want := "off"
	if _enabled and bool(_loader.get("load_completed")):
		want = mode_override if mode_override != "" else mode_for(_tier(), SnowCoverGpu.available())
	if want != "off":
		_place_window()
		if not _snow_in_window():
			want = "off"
	if want != _mode:
		if want == "off" or _mode != "off":
			_sleep()
		_mode = want
	if want == "off":
		_push(OFF)
		return
	_list_units()


func _tier() -> int:
	var q: Variant = _main.get("graphics_quality")
	return int(q) if q != null else 2


func _place_window() -> void:
	var cam: Camera3D = _camera.get_ref() as Camera3D if _camera != null else null
	if cam == null or not cam.is_inside_tree():
		cam = get_viewport().get_camera_3d()
	if cam == null:
		return
	_origin = origin_for(Vector2(cam.global_position.x, cam.global_position.z))
	_placed = true


## Does any snow lie between this window's lowest and highest ground? (On an Iceland world the bands are on
## all year for the summits; a valley in July has nothing to keep clear.)
func _snow_in_window() -> bool:
	if not _placed:
		return false
	if _snow != null and bool(_snow.get("force_on")):
		return true
	var look: Variant = _main.get("_wx_look_pushed")
	if look is Vector4 and (look as Vector4).x > 0.001:
		return true
	var bands: Node = _snow.get("bands") if _snow != null else null
	if bands != null and bool(bands.call("on")):
		if _hi_origin != _origin:
			_hi_origin = _origin
			_hi_y = -INF
			for i in 25:
				var p := _origin + Vector2(float(i % 5), float(i / 5)) * (WINDOW_M / 4.0)
				_hi_y = maxf(_hi_y, float(_loader.call("ground_height_at", p.x, p.y)))
		return float(bands.call("depth_at_y", _hi_y)) > SNOW_MIN_M
	return float(_main.call("get_snow_amount")) > 0.001 or float(_main.call("get_snow_depth_m")) > 0.001


# --- the structures ---------------------------------------------------------------------------------------------

func _list_units() -> void:
	var now := Time.get_ticks_msec()
	var win := Rect2(_origin, Vector2.ONE * WINDOW_M).grow(KEEP_M)
	var seen := {}
	for e: Array in SnowCoverParts.units(_main.get_node_or_null("Terrain")):
		var root: String = e[1]
		# The plain map takes the houses and the camps from their own records.
		if _mode == "cpu" and (root in SnowCoverParts.STREET or root == "PaintedCamps"):
			continue
		var n: Node3D = e[0]
		var id := n.get_instance_id()
		seen[id] = true
		var u: Unit = _units.get(id)
		if u == null:
			u = _new_unit(n, id, root)
			_units[id] = u
		elif n.global_transform != u.xf:
			u.xf = n.global_transform
			u.rect = _rect_of(n)
			u.moved_ms = now
			u.moving = true
		if u.vehicle:
			var v := n.get_node_or_null("PlacedVehicle")
			if v != null and bool(v.get("is_mounted")):
				u.moved_ms = now
				u.moving = true
		if u.moving and float(now - u.moved_ms) >= (VEHICLE_STILL_S if u.vehicle else STILL_S) * 1000.0:
			u.moving = false
		var use := not u.skip and not u.moving and n.is_visible_in_tree() and u.rect.intersects(win, true)
		if use and u.state == IDLE:
			_enqueue(u)
		elif not use and u.state != IDLE:
			_release(u)
		elif u.building and u.state == READY and now - u.seen_ms > int(BUILD_S * 1000.0):
			_enqueue(u)
	for id: int in _units.keys():
		if not seen.has(id):
			_release(_units[id])
			_units.erase(id)
	# One of the rest a look: a camp half pitched, a piece added by a crew.
	if _queue.is_empty() and _work == null and not _units.is_empty():
		_turn = (_turn + 1) % _units.size()
		var u: Unit = _units.values()[_turn]
		if u.state == READY:
			_enqueue(u)


func _new_unit(n: Node3D, id: int, root: String) -> Unit:
	var u := Unit.new()
	u.id = id
	u.root = root
	u.xf = n.global_transform
	u.rect = _rect_of(n)
	u.vehicle = n.has_node("PlacedVehicle")
	if root == "PlacedProps":
		var model := str(n.get("model_id")) if n.get("model_id") != null else ""
		if model != "" and bool(_loader.call("prop_is_plant", model)):
			u.skip = true
		elif n.get("prop_id") != null:
			# Furniture stands under its house's own roof.
			var rec: Dictionary = _loader.call("get_prop_record", str(n.get("prop_id")))
			u.skip = rec.has("house_module") or rec.has("house_room")
	return u


static func _rect_of(n: Node3D) -> Rect2:
	var b := AABB()
	if n.has_method("get_world_pick_aabb"):
		b = n.call("get_world_pick_aabb")
	if b.size == Vector3.ZERO and n is GeometryInstance3D:
		b = n.global_transform * (n as GeometryInstance3D).get_aabb()
	if b.size == Vector3.ZERO:
		var first := true
		for c in n.get_children():
			if c is GeometryInstance3D:
				var cb: AABB = (c as GeometryInstance3D).global_transform * (c as GeometryInstance3D).get_aabb()
				b = cb if first else b.merge(cb)
				first = false
	if b.size == Vector3.ZERO:
		return Rect2(n.global_position.x - 3.0, n.global_position.z - 3.0, 6.0, 6.0)
	return Rect2(b.position.x, b.position.z, b.size.x, b.size.z)


func _enqueue(u: Unit) -> void:
	if u.state == IDLE:
		u.state = QUEUED
	if not _queue.has(u.id) and _work_id != u.id:
		_queue.append(u.id)


## The structure is no cover any more: its layers as they were, its stand-ins gone.
func _release(u: Unit) -> void:
	_untag(u.parts)
	u.parts = PackedInt64Array()
	_drop_stands(u)
	u.state = IDLE
	u.sig = 0
	_queue.erase(u.id)
	if _work_id == u.id:
		_work = null
		_work_id = 0


static func _untag(ids: PackedInt64Array) -> void:
	for id in ids:
		var g := instance_from_id(id) as GeometryInstance3D
		if is_instance_valid(g):
			g.layers &= ~LAYER


static func _drop_stands(u: Unit) -> void:
	for s: Variant in u.stands:
		if is_instance_valid(s):
			(s as Node).queue_free()
	u.stands = []


func _collect(budget_usec: int) -> void:
	var t0 := Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < budget_usec:
		if _work == null:
			if _queue.is_empty():
				return
			_work_id = _queue.pop_front()
			var n := instance_from_id(_work_id) as Node3D
			if not is_instance_valid(n) or not _units.has(_work_id):
				_work_id = 0
				continue
			_work = SnowCoverParts.new()
			var no_shadows := (_units[_work_id] as Unit).root in SnowCoverParts.STREET \
					and _main.has_method("get_building_shadows_enabled") and not bool(_main.call("get_building_shadows_enabled"))
			_work.start(n, filter_on, no_shadows)
		if _work.step(maxi(budget_usec - int(Time.get_ticks_usec() - t0), 100)):
			var u: Unit = _units.get(_work_id)
			var w := _work
			_work = null
			_work_id = 0
			if u != null:
				_take_parts(u, w)


func _take_parts(u: Unit, w: SnowCoverParts) -> void:
	var fresh := u.state != READY or w.sig != u.sig
	u.state = READY
	u.seen_ms = Time.get_ticks_msec()
	u.box = w.box
	u.draws = w.draws
	u.left = w.left_draws
	var n := instance_from_id(u.id) as Node
	u.building = is_instance_valid(n) and n.has_node(BUILD_SITE)
	if u.building:
		# Pieces going up keep their nodes and change their places.
		u.sig = hash([w.sig, u.seen_ms / int(BUILD_S * 1000.0)])
	else:
		u.sig = w.sig
	if not fresh:
		return
	_untag(u.parts)
	_drop_stands(u)
	u.parts = PackedInt64Array()
	for g in w.parts:
		u.parts.append(g.get_instance_id())
		if _mode == "gpu":
			g.layers |= LAYER
	if _mode != "gpu":
		for g in w.stands:
			u.parts.append(g.get_instance_id())
		return
	for g in w.stands:
		var s := stand_in(g)
		add_child(s)
		s.global_transform = g.global_transform
		u.stands.append(s)


## A mesh for far away, drawn from any distance, hidden, on the stand-ins' own layer.
static func stand_in(g: GeometryInstance3D) -> GeometryInstance3D:
	var s: GeometryInstance3D
	if g is MultiMeshInstance3D:
		s = MultiMeshInstance3D.new()
		(s as MultiMeshInstance3D).multimesh = (g as MultiMeshInstance3D).multimesh
	else:
		s = MeshInstance3D.new()
		(s as MeshInstance3D).mesh = (g as MeshInstance3D).mesh
	s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	s.layers = STAND_LAYER
	s.visible = false
	return s


## The number that changes when anything in the window does.
func _signature() -> int:
	var win := Rect2(_origin, Vector2.ONE * WINDOW_M)
	var sum := 0
	if _mode == "cpu":
		var camps: Variant = _loader.get("_camp_area_runtime")
		sum = hash([_houses.size(), _house_sig, int(camps.structure_count()) if is_instance_valid(camps) else 0])
	for u: Unit in _units.values():
		if u.state == READY and u.rect.intersects(win, true):
			sum ^= hash([u.id, u.sig, u.xf.origin.snappedf(0.05), u.xf.basis.get_euler().snappedf(0.01)])
	return sum


# --- making it -------------------------------------------------------------------------------------------------------

func _maybe_make() -> void:
	if _asking or _reading or _task >= 0 or _work != null and (_units.get(_work_id) as Unit).state == QUEUED:
		return
	for id: int in _queue:
		if (_units[id] as Unit).state == QUEUED:
			return
	if _mode == "cpu" and not _read_houses():
		return
	var now := {"t": float(Time.get_ticks_msec()) / 1000.0, "origin": _origin, "sig": _signature(), "mode": _mode, "snow": true}
	if not needs_update(_prev, now):
		return
	if not FramePacer.claim("snow_cover", _waited):
		_waited += 1
		return
	_waited = 0
	_prev = now
	_renders += 1
	if _mode == "gpu":
		_draw()
	else:
		_start_raster()


## The new map and its place go out in one frame.
func _publish(img: Image, origin: Vector2, w: float) -> void:
	_img = img
	if _tex == null:
		_tex = ImageTexture.create_from_image(img)
		RenderingServer.global_shader_parameter_set("snow_cover_tex", _tex)
	else:
		_tex.update(img)
	_push(Vector4(origin.x, origin.y, 1.0 / WINDOW_M, w))


func _push(v: Vector4) -> void:
	if v == _rect and _rect_sent:
		return
	_rect = v
	_rect_sent = true
	RenderingServer.global_shader_parameter_set("snow_cover_rect", v)


## Everything put back and nothing left to do until snow lies here again.
func _sleep() -> void:
	for u: Unit in _units.values():
		_release(u)
	_units.clear()
	_queue.clear()
	_work = null
	_work_id = 0
	_prev = {}
	if _cap != null:
		_cap.job = {}
	_asking = false
	_reading = false
	_serial += 1


# --- drawn from above ------------------------------------------------------------------------------------------------

func _make_rig() -> void:
	_gpu = SnowCoverGpu.new()
	_gpu.start(PX)
	_vp = SubViewport.new()
	_vp.name = "CoverView"
	_vp.size = Vector2i(PX, PX)
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_vp.positional_shadow_atlas_size = 0
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.use_taa = false
	_vp.use_occlusion_culling = false
	_vp.mesh_lod_threshold = 1.0
	_vp.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
	_vp.gui_disable_input = true
	_vp.audio_listener_enable_3d = false
	add_child(_vp)
	_vp.world_3d = get_viewport().find_world_3d()
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.keep_aspect = Camera3D.KEEP_HEIGHT
	_cam.size = WINDOW_M
	_cam.cull_mask = LAYER | STAND_LAYER
	# Its own empty surroundings, or the world's fog and post effects run here too.
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_cam.environment = env
	_cap = SnowCoverGpu.Capture.new()
	_cap.gpu = _gpu
	var comp := Compositor.new()
	comp.compositor_effects = [_cap]
	_cam.compositor = comp
	_vp.add_child(_cam)
	_cam.current = true


func _drop_rig() -> void:
	if _cap != null:
		_cap.job = {}
	if is_instance_valid(_vp):
		_vp.queue_free()
	_vp = null
	_cam = null
	_cap = null
	if _gpu != null:
		_gpu.free_all()
	_gpu = null
	_armed = -1


func _draw() -> void:
	if _vp == null:
		_make_rig()
	var lo := INF
	var hi := -INF
	for u: Unit in _units.values():
		if u.state == READY and not (u.parts.is_empty() and u.stands.is_empty()):
			lo = minf(lo, u.box.position.y)
			hi = maxf(hi, u.box.end.y)
	if not is_finite(lo):
		# Nothing stands here: an empty map, with no drawing at all.
		var none := SnowRaster.new(_origin, WINDOW_M, PX)
		_publish(Image.create_from_data(PX, PX, false, Image.FORMAT_RF, none.top.to_byte_array()), _origin, 1.0)
		return
	# Just over the tallest: how far a part is drawn is measured from this camera too.
	var mid := _origin + Vector2.ONE * WINDOW_M * 0.5
	var y := hi + 2.0
	_cam.near = 0.5
	_cam.far = hi - lo + 6.0
	_cam.global_transform = Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), Vector3(mid.x, y, mid.y))
	_show_stands(true)
	_taken = _cap.taken
	_serial += 1
	_asked = {"origin": _origin, "serial": _serial}
	_cap.job = {"near_y": y - _cam.near, "depth_m": _cam.far - _cam.near}
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	_armed = Engine.get_frames_drawn()
	_ask_frame = Engine.get_process_frames()
	_asking = true


func _show_stands(on: bool) -> void:
	for u: Unit in _units.values():
		for s: Variant in u.stands:
			if is_instance_valid(s):
				(s as Node3D).visible = on


## After a drawing: the viewport back to sleep, the answer fetched, a lost one asked for again.
func _tend_rig() -> void:
	if _armed >= 0 and Engine.get_frames_drawn() > _armed:
		_armed = -1
		_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_show_stands(false)
	if _asking and _cap != null and _cap.taken > _taken:
		_asking = false
		_reading = true
		_ask_frame = Engine.get_process_frames()
		_gpu.read(_on_map.bind(int(_asked["serial"])))
	elif (_asking or _reading) and Engine.get_process_frames() - _ask_frame > LOST_FRAMES:
		_asking = false
		_reading = false
		_serial += 1
		if _cap != null:
			_cap.job = {}
		_prev = {}


func _on_map(b: PackedByteArray, serial: int) -> void:
	if serial != _serial or not _reading:
		return
	_reading = false
	if b.size() != PX * PX * 4 or _mode != "gpu":
		return
	PerfSpan.begin("snow_cover")
	_publish(Image.create_from_data(PX, PX, false, Image.FORMAT_RF, b), _asked["origin"], 1.0)
	PerfSpan.end("snow_cover")


# --- the plain map ---------------------------------------------------------------------------------------------------

## Where every mapped house stands, read a slice a frame; true once it is.
func _read_houses() -> bool:
	var src: Array = _loader.call("get_osm_buildings")
	# The street is built again when a house's look, or the whole map, changes.
	var built := str(_loader.get("_buildings_built_sig"))
	if built != _house_sig:
		_house_sig = built
		_house_tops = {}
	if not is_same(src, _house_src) or _house_at > src.size():
		_house_src = src
		_house_at = 0
		_houses = []
		_house_tops = {}
	var t0 := Time.get_ticks_usec()
	while _house_at < src.size():
		var d: Variant = src[_house_at]
		if d is Dictionary:
			var pts: Variant = (d as Dictionary).get("points")
			if pts is PackedVector2Array and (pts as PackedVector2Array).size() >= 3:
				var r := Rect2((pts as PackedVector2Array)[0], Vector2.ZERO)
				for p in (pts as PackedVector2Array):
					r = r.expand(p)
				_houses.append([r, _house_at])
		_house_at += 1
		if (_house_at & 15) == 0 and Time.get_ticks_usec() - t0 > COLLECT_USEC:
			return _house_at >= src.size()
	return true


## The outlines and heights that go to the worker: [outline, top height].
func _shapes() -> Array:
	var out: Array = []
	var win := Rect2(_origin, Vector2.ONE * WINDOW_M)
	for h: Array in _houses:
		if not (h[0] as Rect2).intersects(win):
			continue
		var d: Dictionary = _house_src[int(h[1])]
		if bool(_loader.call("is_building_replaced", int(d.get("idx", h[1])))):
			continue
		if not _house_tops.has(h[1]):
			var c := (h[0] as Rect2).get_center()
			var p := BuildingBuilder.resolve_building_params(d, _loader.call("get_building_style_for", d), str(_loader.call("get_street_style")))
			_house_tops[h[1]] = float(_loader.call("ground_height_at", c.x, c.y)) + float(p["height_m"])
		out.append([d["points"], float(_house_tops[h[1]])])
	for u: Unit in _units.values():
		if u.state != READY or not u.rect.intersects(win, true):
			continue
		for id in u.parts:
			var g := instance_from_id(id) as GeometryInstance3D
			if is_instance_valid(g):
				out.append(SnowRaster.box_outline(g.global_transform, g.get_aabb()))
	var camps: Variant = _loader.get("_camp_area_runtime")
	if is_instance_valid(camps):
		for list: Array in [camps.all_shelters(), camps.all_shades(), camps.all_solids()]:
			for e: Dictionary in list:
				var c: Vector2 = e["pos"]
				if not win.grow(8.0).has_point(c):
					continue
				var s: Vector3 = e["size"]
				var xf := Transform3D(Basis(Vector3.UP, float(e["yaw"])), Vector3(c.x, float(_loader.call("ground_height_at", c.x, c.y)), c.y))
				out.append(SnowRaster.box_outline(xf, AABB(Vector3(-s.x * 0.5, 0.0, -s.z * 0.5), s)))
	return out


func _start_raster() -> void:
	_job = {"origin": _origin, "shapes": _shapes()}
	_task = WorkerThreadPool.add_task(_raster.bind(_job), false, "snow cover")


## On a worker: only its own job.
static func _raster(job: Dictionary) -> void:
	var r := SnowRaster.new(job["origin"], WINDOW_M, PX)
	for s: Array in job["shapes"]:
		r.fill_poly(s[0], float(s[1]))
	job["image"] = Image.create_from_data(PX, PX, false, Image.FORMAT_RF, r.top.to_byte_array())


func _poll_worker() -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_join()
		if _mode == "cpu" and _job.has("image"):
			_publish(_job["image"], _job["origin"], 2.0)
		_job = {}


func _join() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


# --- for others ----------------------------------------------------------------------------------------------------------

## The camera the window follows; null = the one on screen (a video export draws through its own).
func set_camera(cam: Camera3D) -> void:
	if cam == (_camera.get_ref() if _camera != null else null):
		return
	_camera = weakref(cam) if cam != null else null
	_acc = LOOK_S


## A new map as soon as it can be made, changed or not.
func redraw_now() -> void:
	_prev = {}
	_waited = FramePacer.MAX_WAIT_FRAMES
	_acc = LOOK_S


## The height of what covers world (x, z), NONE for open sky, no map, or outside the window.
func top_at(x: float, z: float) -> float:
	if _img == null or _rect.w < 0.5:
		return NONE
	var t := SnowRaster.texel_of(x, z, Vector2(_rect.x, _rect.y), WINDOW_M, PX)
	if t.x < 0 or t.y < 0 or t.x >= PX or t.y >= PX:
		return NONE
	return _img.get_pixel(t.x, t.y).r


## How open the sky is over a spot, 0..1, as the ground's shader sees it.
func open_at(at: Vector3) -> float:
	if _img == null:
		return 1.0
	return SnowRaster.open_share(_img.get_data().to_float32_array(), PX, _rect, at)


## The published heights, row 0 = north (a copy); empty with no map.
func heights() -> PackedFloat32Array:
	return _img.get_data().to_float32_array() if _img != null and _rect.w > 0.5 else PackedFloat32Array()


## Off: the ground has snow under everything, as before the map. For checks and comparisons.
func set_enabled(on: bool) -> void:
	_enabled = on
	_acc = LOOK_S


## Nothing waiting: what is published is what stands here.
func settled() -> bool:
	return not _asking and not _reading and _task < 0 and _work == null and _armed < 0 \
			and (_mode == "off" or not _prev.is_empty()) and not _units.values().any(func(u: Unit) -> bool: return u.state == QUEUED)


## {mode, renders, origin, rect, units, parts, draws, left_out, stands, settled, error}
func state() -> Dictionary:
	var out := {"mode": _mode, "renders": _renders, "origin": Vector2(_rect.x, _rect.y), "rect": _rect, "units": 0,
			"parts": 0, "draws": 0, "left_out": 0, "stands": 0, "settled": settled(),
			"error": _gpu.error if _gpu != null else ""}
	for u: Unit in _units.values():
		if u.state == READY:
			out["units"] += 1
			out["parts"] += u.parts.size()
			out["draws"] += u.draws
			out["left_out"] += u.left
			out["stands"] += u.stands.size()
	return out


## The viewport the map is drawn in (null until the first drawing); for the draw counts of a check.
func viewport() -> SubViewport:
	return _vp
