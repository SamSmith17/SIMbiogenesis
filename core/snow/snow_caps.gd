class_name SnowCaps
extends Node

## Snow on roofs and props (F-051 Phase 4b): a cap of snow on what stands near the camera. A child of
## SnowRuntime ("Caps"), made and torn down as the cover map and the skin are. LOOK ONLY: nothing in the
## simulation reads a cap.
##
## A cap is ONE mesh of one surface (SnowCapMesh: the up-facing faces of a roof or a prop, with a shoulder
## and a skirt), drawn with core/snow/snow_cap.gdshader, which lifts it by the depth of snow at its height.
## Caps are children of THIS node, never of the prop, and never a material_overlay (the fire's char and the
## graph lens's service colours own that). They are on the default render layer only, so the cover map
## (layers 14 and 24) never sees them.
##
## Who gets one: props under Terrain/PlacedProps and the street's roofs (Buildings blocks, surface 1;
## BuildingsCustom houses, surface 1), nearest first, within the tier's reach and count
## (RenderProfile.snow_profile). Who gets none: see `_new_unit`, `_list_units` and `_gather_slice`.
##
## Cost. On the main thread: a look twice a second (the unit list, what moved), reading a prop's shape
## GATHER_USEC a frame from the copy its collision kept (see `_gather_slice`), and adding a finished cap's node under a FramePacer turn. On a worker, one
## at a time: the cap's triangles and its ArrayMesh. The shader is compiled while the world loads
## (`_warm`). Asleep (no snow deep enough to stand, a tier with no caps, the cover map not drawn): no
## node, no queue, nothing but the look.

const LOOK_S := 0.5
## A prop that moved gets its cap back after standing still this long (the cover map's own rule for vehicles).
const STILL_S := 5.0
const P_SHADER := "res://core/snow/snow_cap.gdshader"
## All caps together.
const MAX_CAP_TRIS := 300000
## A prop with more triangles than this to read gets no cap at all.
const MAX_READ_TRIS := 400000
const GATHER_USEC := 700
const RECHECK_USEC := 200
## A cap stays until its prop is this far past the reach.
const KEEP_M := 10.0
## Copies of one model share a cap when they stand at the same tilt, to this step of the up vector.
const TILT_STEP := 0.02
const EYE_STEP_M := 0.2
## A prop whose parts move is left alone this long, then twice as long each time, up to RESTLESS_MAX_S.
const RESTLESS_S := 60.0
const RESTLESS_MAX_S := 960.0
const PROPS := "PlacedProps"
const NO_CAP_MODELS := ["firepit"]
const FIRE_GROUP := "fire_nodes"
## A prop that burns or has burned is looked at again this often; its cap comes back when it is restored.
const FIRE_WAIT_MS := 2000

enum { IDLE, GATHER, BUILD, READY, EMPTY }

class Unit extends RefCounted:
	var id := 0
	var node: Node3D
	var root := ""
	var street := false
	var prop_id := ""
	var xf := Transform3D()
	var at := Vector2.ZERO
	var radius := 0.0
	var moved_ms := -1000000
	var moving := false
	var vehicle := false
	var skip := false
	var restless_until_ms := 0
	var restless_n := 0
	var over_budget := false
	var dist := INF
	var state := IDLE
	var key := 0
	var tilt := Vector3.UP
	var parts := PackedInt64Array()
	var parts_sig := 0
	var mi: MeshInstance3D = null


class Gather extends RefCounted:
	var unit: Unit
	var todo: Array[MeshInstance3D] = []
	var at := 0
	var listed := false
	var begun := false
	var stack: Array = []
	var cold: Array[MeshInstance3D] = []
	## todo from here on is only on the graphics card.
	var first_cold := 0
	var cold_from := 0
	## Surfaces read back from the graphics card.
	var reads := 0
	var surfaces: Array = []
	var tris := 0
	var frame := Transform3D()
	var worst_usec := 0
	var total_usec := 0
	var shape := PackedInt32Array()


var _loader: Node
var _main: Node
var _snow: Node
var _camera: WeakRef = null
var _headless := false
var _enabled := true
var _shown := true
var _depth_scale := 1.0

var _acc := LOOK_S
var _on := false
var _units: Dictionary = {}
var _gather: Gather = null
var _task := -1
var _job: Dictionary = {}
var _pending: Dictionary = {}
var _waited := 0
var _meshes: Dictionary = {}
var _mat: ShaderMaterial = null
var _shader: Shader = null
var _reach := 0.0
var _max_caps := 0
var _eye := Vector3(INF, INF, INF)
var _turn := 0
var _tris := 0
var _built := 0
var _shared := 0
var _skipped := 0
var _vehicle_caps: Array[Unit] = []
var _steps: Array = []


func setup(loader: Node, main: Node, snow: Node) -> void:
	_loader = loader
	_main = main
	_snow = snow


func _ready() -> void:
	_headless = DisplayServer.get_name() == "headless"
	_warm()


func _exit_tree() -> void:
	_cancel_job()
	_join()
	_drop_all()


## The cap shader, compiled while the world loads: the renderer finishes a shader on the main thread
## whoever loaded it (130 to 230 ms for the skin's), so it must not wait for the first cap.
func _warm() -> void:
	if _headless or _main == null or _shader != null:
		return
	if int(RenderProfile.snow_profile(_tier()).get("caps_max", 0)) <= 0:
		return
	_shader = load(P_SHADER) as Shader
	if _shader == null:
		return
	_mat = ShaderMaterial.new()
	_mat.shader = _shader
	# Asking for its parameters makes the renderer finish it now.
	RenderingServer.get_shader_parameter_list(_shader.get_rid())


# --- the tick -----------------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _headless or _main == null or not is_instance_valid(_main) or _loader == null or not is_instance_valid(_loader):
		return
	_acc += delta
	if _acc >= LOOK_S:
		_acc = 0.0
		PerfSpan.begin("snow_caps")
		_look()
		PerfSpan.end("snow_caps")
	if not _on:
		return
	_poll_worker()
	if not _pending.is_empty():
		if FramePacer.claim("snow_caps", _waited):
			_waited = 0
			PerfSpan.begin("snow_caps")
			_publish(_pending)
			_pending = {}
			PerfSpan.end("snow_caps")
		else:
			_waited += 1
	elif _gather != null:
		PerfSpan.begin("snow_caps")
		_gather_slice()
		PerfSpan.end("snow_caps")
	# A vehicle somebody gets into loses its cap at once, not at the next look.
	for u: Unit in _vehicle_caps:
		if u.mi != null and u.mi.visible and is_instance_valid(u.node) and (_mounted(u.node) or u.node.global_transform != u.xf):
			u.mi.visible = false
	_follow_eye()


func _cam() -> Camera3D:
	var cam: Camera3D = _camera.get_ref() as Camera3D if _camera != null else null
	if cam == null or not cam.is_inside_tree():
		cam = get_viewport().get_camera_3d()
	return cam


func _follow_eye() -> void:
	if _mat == null:
		return
	var cam := _cam()
	if cam == null:
		return
	var eye := cam.global_position
	if not _eye.is_finite() or eye.distance_squared_to(_eye) > EYE_STEP_M * EYE_STEP_M:
		_eye = eye
		_mat.set_shader_parameter("snm_cap_eye", eye)


func _tier() -> int:
	var q: Variant = _main.get("graphics_quality") if _main != null and is_instance_valid(_main) else null
	return int(q) if q != null else 2


## Is there snow deep enough to stand off a surface, and a cover map to keep it out from under roofs?
func _wanted() -> bool:
	if not _enabled or _snow == null or not is_instance_valid(_snow) or not bool(_loader.get("load_completed")):
		return false
	var prof: Dictionary = RenderProfile.snow_profile(_tier())
	_max_caps = int(prof.get("caps_max", 0))
	_reach = float(prof.get("caps_reach_m", 0.0))
	if _max_caps <= 0 or _reach <= 0.0 or _cam() == null:
		return false
	var cover: Node = _snow.get("cover")
	if cover == null or str((cover.call("state") as Dictionary).get("mode", "off")) != "gpu":
		return false
	if bool(_snow.get("force_on")):
		return true
	var skin: Node = _snow.get("skin")
	return skin != null and bool((skin.call("state") as Dictionary).get("on", false))


func _look() -> void:
	var want := _wanted()
	if want != _on:
		_on = want
		if not want:
			_sleep()
	if not _on:
		return
	_warm()
	_push_state()
	_list_units()
	_recheck_one()
	_start_next()


## The roofs' own snow values (the ground material's), so a cap's snow is the roof's and the ground's.
func _push_state() -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter("snow_amount", clampf(float(_main.call("get_snow_amount")), 0.0, 1.0))
	_mat.set_shader_parameter("snow_depth_m", clampf(float(_main.call("get_snow_depth_m")), 0.0, SeasonModel.SNOW_DEPTH_MAX_M))
	_mat.set_shader_parameter("snm_cap_scale", _depth_scale)
	_mat.set_shader_parameter("snm_cap_reach", _reach)
	var terrain := _main.get_node_or_null("Terrain")
	var ground: MeshInstance3D = null
	if terrain != null:
		ground = terrain.get_node_or_null("DetailGround") as MeshInstance3D
		if ground == null:
			ground = terrain.get_node_or_null("Ground") as MeshInstance3D
	var gm := ground.material_override as ShaderMaterial if ground != null else null
	if gm != null:
		for key: String in ["snow_color", "cloud_shadow_receive"]:
			var v: Variant = gm.get_shader_parameter(key)
			if v != null:
				_mat.set_shader_parameter(key, v)


# --- who gets a cap ---------------------------------------------------------------------------------------------------

static func _mounted(n: Node) -> bool:
	var v := n.get_node_or_null("PlacedVehicle")
	return v != null and bool(v.get("is_mounted"))


func _new_unit(n: Node3D, id: int, root: String) -> Unit:
	var u := Unit.new()
	u.id = id
	u.node = n
	u.root = root
	u.street = root in SnowCoverParts.STREET
	u.xf = n.global_transform
	u.vehicle = n.has_node("PlacedVehicle")
	u.at = Vector2(u.xf.origin.x, u.xf.origin.z)
	if u.street:
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or mi.mesh.get_surface_count() < 2:
			u.skip = true
		else:
			var box := mi.global_transform * mi.get_aabb()
			var c := box.get_center()
			u.at = Vector2(c.x, c.z)
			u.radius = Vector2(box.size.x, box.size.z).length() * 0.5
		return u
	var model := str(n.get("model_id")) if n.get("model_id") != null else ""
	if n.get("prop_id") != null:
		u.prop_id = str(n.get("prop_id"))
	if model != "":
		# Plants carry their snow in their own shaders; a firepit melts its own; a StarShade's fabric sheds it.
		if model in NO_CAP_MODELS or bool(_loader.call("prop_is_plant", model)) or ModelCatalog.is_starshade_model(model):
			u.skip = true
	if not u.skip and u.prop_id != "":
		# Furniture stands under its house's own roof.
		var rec: Dictionary = _loader.call("get_prop_record", u.prop_id)
		u.skip = rec.has("house_module") or rec.has("house_room")
	return u


func _burning() -> Dictionary:
	var out := {}
	for f in get_tree().get_nodes_in_group(FIRE_GROUP):
		var pid: Variant = f.get("prop_id")
		if pid != null and str(pid) != "":
			out[str(pid)] = true
	return out


func _list_units() -> void:
	var now := Time.get_ticks_msec()
	var cam := _cam()
	if cam == null:
		return
	var eye := Vector2(cam.global_position.x, cam.global_position.z)
	var burning := _burning()
	var seen := {}
	var near: Array = []
	for e: Array in SnowCoverParts.units(_main.get_node_or_null("Terrain")):
		var root: String = e[1]
		if root != PROPS and not (root in SnowCoverParts.STREET):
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
			if not u.street:
				u.at = Vector2(u.xf.origin.x, u.xf.origin.z)
			u.moved_ms = now
			u.moving = true
		if u.vehicle and _mounted(n):
			u.moved_ms = now
			u.moving = true
		if u.moving and float(now - u.moved_ms) >= STILL_S * 1000.0:
			u.moving = false
			_stood_still(u)
		u.dist = maxf(eye.distance_to(u.at) - u.radius, 0.0)
		var ok := not u.skip and n.is_visible_in_tree() and not n.has_meta("under_construction") \
				and not (u.prop_id != "" and burning.has(u.prop_id)) and now >= u.restless_until_ms
		if not ok:
			# Gone for a reason that may pass: the cap is made again when it has.
			if u.state != IDLE:
				_release(u)
			continue
		if u.moving:
			if u.mi != null:
				u.mi.visible = false
			continue
		if u.dist <= _reach + (KEEP_M if u.state != IDLE else 0.0):
			near.append(u)
		elif u.state != IDLE:
			_release(u)
	for id: int in _units.keys():
		if not seen.has(id):
			_release(_units[id])
			_units.erase(id)
	# The nearest keep theirs; the rest wait.
	near.sort_custom(func(a: Unit, b: Unit) -> bool: return a.dist < b.dist)
	for i in near.size():
		var u: Unit = near[i]
		if i >= _max_caps:
			if u.state != IDLE:
				_release(u)
		elif u.mi != null:
			u.mi.visible = _shown


## A prop that has stopped: its cap goes where it stands now, or is made again when it stands at another tilt.
func _stood_still(u: Unit) -> void:
	if u.mi == null or not is_instance_valid(u.node):
		return
	var frame := _frame_of(u.node.global_transform)
	if _tilt_of(frame) != u.tilt:
		_release(u)
		return
	u.mi.global_transform = frame
	u.mi.visible = _shown


## What two props must share to share one cap: the model, how it is tilted, and the same parts in the
## same places.
static func key_for(model: String, tilt: Vector3, shape: PackedInt32Array, poses: Array) -> int:
	return hash([model, tilt, shape, poses])


static func _frame_of(xf: Transform3D) -> Transform3D:
	return Transform3D(Basis(xf.basis.get_rotation_quaternion()), xf.origin)


static func _tilt_of(frame: Transform3D) -> Vector3:
	return (frame.basis.inverse() * Vector3.UP).snapped(Vector3.ONE * TILT_STEP)


## Finished caps, a few a look: do their parts still stand where they stood, and is none of them on fire?
func _recheck_one() -> void:
	if _units.is_empty():
		return
	var all := _units.values()
	var t0 := Time.get_ticks_usec()
	for i in all.size():
		_turn = (_turn + 1) % all.size()
		var u: Unit = all[_turn]
		if u.state != READY or u.moving or u.parts.is_empty():
			continue
		var v := _parts_state(u)
		if v == 2:
			_release(u)
			u.restless_until_ms = Time.get_ticks_msec() + FIRE_WAIT_MS
		elif v == 1:
			_restless(u)
		if Time.get_ticks_usec() - t0 > RECHECK_USEC:
			break


## 0 as it was, 1 a part moved (or is gone), 2 a part burns or has burned.
func _parts_state(u: Unit) -> int:
	if not is_instance_valid(u.node):
		return 1
	var inv := u.node.global_transform.affine_inverse()
	var h := 0
	for pid in u.parts:
		var p := instance_from_id(pid) as MeshInstance3D
		if p == null:
			return 1
		if bool(p.get_meta("fire_active", false)) or bool(p.get_meta("fire_burned", false)):
			return 2
		h = hash([h, _rounded(inv * p.global_transform)])
	return 0 if h == u.parts_sig else 1


## A part's place in its prop, to the millimetre (the prop's own move must not read as the part's).
static func _rounded(t: Transform3D) -> Array:
	var s := Vector3.ONE * 0.001
	return [t.origin.snapped(s), t.basis.x.snapped(s), t.basis.y.snapped(s), t.basis.z.snapped(s)]


func _restless(u: Unit) -> void:
	_release(u)
	u.restless_n += 1
	var wait := minf(RESTLESS_S * pow(2.0, float(u.restless_n - 1)), RESTLESS_MAX_S)
	u.restless_until_ms = Time.get_ticks_msec() + int(wait * 1000.0)


func _release(u: Unit) -> void:
	if _gather != null and _gather.unit == u:
		_gather = null
	if _job.get("unit") == u:
		_cancel_job()
	if _pending.get("unit") == u:
		_pending = {}
	if u.mi != null:
		u.mi.queue_free()
		u.mi = null
		_vehicle_caps.erase(u)
		var m: Dictionary = _meshes.get(u.key, {})
		if not m.is_empty():
			m["refs"] = int(m["refs"]) - 1
			_tris -= int(m["tris"])
			if int(m["refs"]) <= 0:
				_meshes.erase(u.key)
		# Room again for one that did not fit.
		for o: Unit in _units.values():
			o.over_budget = false
	u.state = IDLE
	u.parts = PackedInt64Array()
	u.parts_sig = 0


# --- making one ---------------------------------------------------------------------------------------------------------

func _busy() -> bool:
	return _gather != null or _task >= 0 or not _pending.is_empty()


func _can_start(u: Unit, now: int) -> bool:
	return u.state == IDLE and not u.skip and not u.moving and not u.over_budget and u.dist <= _reach \
			and now >= u.restless_until_ms and is_instance_valid(u.node) and u.node.is_visible_in_tree() \
			and not u.node.has_meta("under_construction")


func _start_next() -> void:
	if _busy():
		return
	var best: Unit = null
	var count := 0
	for u: Unit in _units.values():
		if u.mi != null or u.state == GATHER or u.state == BUILD:
			count += 1
	if count >= _max_caps:
		return
	var now := Time.get_ticks_msec()
	for u: Unit in _units.values():
		if _can_start(u, now) and (best == null or u.dist < best.dist):
			best = u
	if best == null:
		return
	var g := Gather.new()
	g.unit = best
	g.frame = _frame_of(best.node.global_transform)
	best.state = GATHER
	best.tilt = _tilt_of(g.frame)
	best.parts = PackedInt64Array()
	best.parts_sig = 0
	_gather = g


func _list_parts(g: Gather, until_usec: int) -> void:
	var u := g.unit
	if u.street:
		g.todo.append(u.node as MeshInstance3D)
		g.first_cold = 0 if _cold(u, g.todo[0]) else 1
		g.listed = true
		return
	if not g.begun:
		g.begun = true
		g.stack.append(u.node)
	while not g.stack.is_empty():
		if Time.get_ticks_usec() > until_usec:
			return
		var n: Variant = g.stack.pop_back()
		if not is_instance_valid(n):
			continue
		for c in (n as Node).get_children():
			if c is Node3D and not (c as Node3D).visible:
				continue
			g.stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or mi.transparency > 0.0:
			continue
		# Glass, glows and labels cast no shadow and hold no snow.
		if mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			continue
		var nm := str(mi.name).to_lower()
		var glassy := false
		for w: String in SnowCoverParts.GLASS_WORDS:
			if nm.contains(w):
				glassy = true
				break
		if glassy:
			continue
		if _cold(u, mi):
			g.cold.append(mi)
		else:
			g.todo.append(mi)
	g.listed = true
	g.first_cold = g.todo.size()
	g.todo.append_array(g.cold)


static func _material_of(mi: MeshInstance3D, s: int) -> Material:
	if mi.material_override != null:
		return mi.material_override
	var m := mi.get_surface_override_material(s)
	return m if m != null else mi.mesh.surface_get_material(s)


static func _min_up(mat: Material) -> float:
	if mat == null:
		return SnowCapMesh.UP_MIN
	var see := false
	var base := mat as BaseMaterial3D
	if base != null:
		see = base.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and base.albedo_color.a < 0.98
	var nm := mat.resource_name
	if nm == "" and mat is ShaderMaterial and (mat as ShaderMaterial).shader != null:
		nm = (mat as ShaderMaterial).shader.resource_path.get_file().get_basename()
	return SnowCapMesh.material_min_up(nm, see)


func _give_up(u: Unit, to_state: int) -> void:
	_gather = null
	u.state = to_state
	u.parts = PackedInt64Array()
	u.parts_sig = 0


## [[corners, indices] a surface] of a mesh from ordinary memory, or [] when it is only on the graphics card. A solid
## prop's meshes keep a copy from when its collision was made (Mesh.get_faces); street roofs keep theirs as a meta.
static func faces_by_surface(mesh: Mesh) -> Array:
	var out: Array = []
	var n := mesh.get_surface_count()
	var am := mesh as ArrayMesh
	if am == null and n != 1:
		return out
	var faces := mesh.get_faces()
	if am == null:
		return [[faces, PackedInt32Array()]]
	var at := 0
	for s in n:
		if am.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
			return []
		var len_i := am.surface_get_array_index_len(s)
		var c := len_i if len_i > 0 else am.surface_get_array_len(s)
		out.append([faces.slice(at, at + c), PackedInt32Array()])
		at += c
	return out if at == faces.size() else []


static func _tri_count(mesh: Mesh) -> int:
	var am := mesh as ArrayMesh
	if am == null:
		return 0
	var c := 0
	for s in am.get_surface_count():
		var len_i := am.surface_get_array_index_len(s)
		c += (len_i if len_i > 0 else am.surface_get_array_len(s)) / 3
	return c


static func _plain_box(mesh: Mesh) -> bool:
	return mesh is BoxMesh and not (mesh as BoxMesh).flip_faces


## Has this part no copy in ordinary memory? Its collision was never made (glass, doors, a living vehicle's body).
static func _cold(u: Unit, mi: MeshInstance3D) -> bool:
	if u.street:
		return not mi.mesh.has_meta(BuildingBuilder.META_ROOF)
	if _plain_box(mi.mesh):
		return false
	return bool(mi.get_meta("skip_prop_collision", false)) or u.node.get_node_or_null("PropBody") == null


## A little of the reading a frame, GATHER_USEC at a time, from ordinary memory. Parts that are only on the graphics card
## are read last and all in ONE frame: each such read waits for the card to finish its frame, the ones after it do not.
func _gather_slice() -> void:
	var g := _gather
	var u := g.unit
	if not is_instance_valid(u.node):
		_give_up(u, IDLE)
		return
	var t0 := Time.get_ticks_usec()
	if not g.listed:
		_list_parts(g, t0 + GATHER_USEC)
		if not g.listed or Time.get_ticks_usec() - t0 > GATHER_USEC / 2:
			g.worst_usec = maxi(g.worst_usec, Time.get_ticks_usec() - t0)
			g.total_usec += Time.get_ticks_usec() - t0
			return
	var inv := g.frame.affine_inverse()
	var node_inv := u.node.global_transform.affine_inverse()
	while g.at < g.todo.size():
		if g.at == g.first_cold and g.at > g.cold_from:
			# The cold ones start on a fresh frame.
			g.cold_from = g.at
			break
		var mi := g.todo[g.at]
		g.at += 1
		if not is_instance_valid(mi) or mi.mesh == null:
			continue
		if bool(mi.get_meta("fire_active", false)) or bool(mi.get_meta("fire_burned", false)):
			_give_up(u, IDLE)
			u.restless_until_ms = Time.get_ticks_msec() + FIRE_WAIT_MS
			return
		var mesh := mi.mesh
		g.tris += _tri_count(mesh)
		if g.tris > MAX_READ_TRIS:
			_give_up(u, EMPTY)
			_skipped += 1
			return
		u.parts.append(mi.get_instance_id())
		u.parts_sig = hash([u.parts_sig, _rounded(node_inv * mi.global_transform)])
		var wanted: Array = []
		for s in range(1 if u.street else 0, mini(2, mesh.get_surface_count()) if u.street else mesh.get_surface_count()):
			var need := _min_up(_material_of(mi, s))
			if need <= 1.0:
				wanted.append([s, need])
		if wanted.is_empty():
			continue
		var kept: Array = []
		# The engine's own cylinders and spheres come from the card too (get_mesh_arrays reads it back). get_faces keeps
		# a copy after the first time, so parts that share one are read once. A box is worked out.
		if _plain_box(mesh):
			kept = [[SnowCapMesh.box_faces((mesh as BoxMesh).size), PackedInt32Array()]]
		elif not u.street and (g.at <= g.first_cold or mesh is PrimitiveMesh):
			kept = faces_by_surface(mesh)
		for w: Array in wanted:
			var verts := PackedVector3Array()
			var idx := PackedInt32Array()
			var norms := PackedVector3Array()
			if u.street and mesh.has_meta(BuildingBuilder.META_ROOF):
				var rs: Array = mesh.get_meta(BuildingBuilder.META_ROOF)
				verts = rs[0]
				idx = rs[1]
				if rs.size() > 2:
					norms = rs[2]
			elif not kept.is_empty():
				verts = kept[int(w[0])][0]
			else:
				g.reads += 1
				var arr := mesh.surface_get_arrays(int(w[0]))
				if arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
					continue
				verts = arr[Mesh.ARRAY_VERTEX]
				if arr[Mesh.ARRAY_INDEX] is PackedInt32Array:
					idx = arr[Mesh.ARRAY_INDEX]
				if u.street and arr[Mesh.ARRAY_NORMAL] is PackedVector3Array:
					norms = arr[Mesh.ARRAY_NORMAL]
			g.shape.append(verts.size())
			g.shape.append(idx.size())
			g.surfaces.append({"verts": verts, "indices": idx, "xf": inv * mi.global_transform, "min_up": float(w[1]), "norms": norms})
		if g.at <= g.first_cold and Time.get_ticks_usec() - t0 > GATHER_USEC:
			break
	var spent := Time.get_ticks_usec() - t0
	g.worst_usec = maxi(g.worst_usec, spent)
	g.total_usec += spent
	if g.at < g.todo.size():
		return
	_gather = null
	if g.surfaces.is_empty():
		u.state = EMPTY
		return
	# Copies of one model at one tilt share a cap: the same parts in the same places.
	var model := str(u.node.get("model_id")) if u.node.get("model_id") != null else ""
	var poses: Array = []
	for sv: Dictionary in g.surfaces:
		poses.append(_rounded(sv["xf"]))
	u.key = hash(["street", u.id]) if u.street else key_for(model, u.tilt, g.shape, poses)
	var step := {"gather_ms": float(g.total_usec) / 1000.0, "gather_worst_ms": float(g.worst_usec) / 1000.0,
			"what": u.root if u.street else model, "cold": g.todo.size() - g.first_cold, "reads": g.reads, "parts": g.todo.size()}
	var have: Dictionary = _meshes.get(u.key, {})
	if not have.is_empty():
		_shared += 1
		step["build_ms"] = 0.0
		step["shared"] = true
		_add_cap(u, have, g.frame, step)
		return
	u.state = BUILD
	_job = {"unit": u, "surfaces": g.surfaces, "up": g.frame.basis.inverse() * Vector3.UP, "frame": g.frame, "stop": [false],
			"step": step}
	_task = WorkerThreadPool.add_task(_work.bind(_job), false, "snow cap")


## On a worker: only its own job. The cap's triangles and its mesh, so the frame a cap appears in makes
## neither.
static func _work(job: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var stop: Array = job["stop"]
	var arrays := SnowCapMesh.build(job["surfaces"], job["up"], {"cancel": func() -> bool: return bool(stop[0])})
	job["surfaces"] = []
	if not arrays.is_empty() and not bool(stop[0]):
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, SnowCapMesh.CUSTOM_FLAGS)
		job["mesh"] = mesh
		job["tris"] = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	job["done"] = true
	job["build_ms"] = float(Time.get_ticks_usec() - t0) / 1000.0


func _poll_worker() -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_join()
		var u: Unit = _job.get("unit")
		if _on and u != null and u.state == BUILD and bool(_job.get("done", false)) and not bool((_job["stop"] as Array)[0]):
			_pending = _job
		elif u != null and u.state == BUILD:
			u.state = IDLE
		_job = {}


func _cancel_job() -> void:
	if _job.has("stop"):
		(_job["stop"] as Array)[0] = true


func _join() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _publish(job: Dictionary) -> void:
	var u: Unit = job["unit"]
	if not is_instance_valid(u.node) or u.state != BUILD:
		u.state = IDLE
		return
	if not (job.get("mesh") is ArrayMesh):
		u.state = EMPTY
		return
	# Its parts moved while it was being made: moving parts hold no cap.
	if not u.street and _parts_state(u) != 0:
		u.state = IDLE
		_restless(u)
		return
	var entry := {"mesh": job["mesh"], "tris": int(job["tris"]), "refs": 0}
	var step: Dictionary = job["step"]
	step["build_ms"] = job["build_ms"]
	step["shared"] = false
	if _add_cap(u, entry, job["frame"], step):
		_meshes[u.key] = entry
		_built += 1


func _add_cap(u: Unit, entry: Dictionary, frame: Transform3D, step: Dictionary) -> bool:
	var t0 := Time.get_ticks_usec()
	var tris := int(entry["tris"])
	if _tris + tris > MAX_CAP_TRIS:
		u.state = IDLE
		u.over_budget = true
		u.parts = PackedInt64Array()
		u.parts_sig = 0
		_skipped += 1
		return false
	_warm()
	if _mat == null:
		u.state = EMPTY
		return false
	_push_state()
	var mesh: ArrayMesh = entry["mesh"]
	var mi := MeshInstance3D.new()
	mi.name = "Cap_%d" % u.id
	mi.mesh = mesh
	mi.material_override = _mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.extra_cull_margin = SnowGround.LIFT_MAX_M + 0.1
	mi.visibility_range_end = _reach + KEEP_M + mesh.get_aabb().size.length() * 0.5
	add_child(mi)
	mi.global_transform = frame
	mi.visible = _shown and not u.moving
	u.mi = mi
	u.state = READY
	entry["refs"] = int(entry["refs"]) + 1
	_tris += tris
	if u.vehicle:
		_vehicle_caps.append(u)
	step["publish_ms"] = float(Time.get_ticks_usec() - t0) / 1000.0
	step["tris"] = tris
	_steps.append(step)
	if _steps.size() > 32:
		_steps.pop_front()
	return true


func _drop_all() -> void:
	_gather = null
	_pending = {}
	for u: Unit in _units.values():
		if u.mi != null:
			u.mi.queue_free()
			u.mi = null
	_units.clear()
	_meshes.clear()
	_vehicle_caps.clear()
	_tris = 0


## No snow to stand on anything: no caps, no queue, nothing kept but the look (and the compiled shader).
func _sleep() -> void:
	_cancel_job()
	_drop_all()


# --- for others ------------------------------------------------------------------------------------------------------------

## The camera the reach is measured from; null = the one on screen (a video export draws through its own).
func set_camera(cam: Camera3D) -> void:
	if cam == (_camera.get_ref() if _camera != null else null):
		return
	_camera = weakref(cam) if cam != null else null
	_acc = LOOK_S


## Off: roofs and props keep their snow as colour only, as before caps. For checks and comparisons.
func set_enabled(on: bool) -> void:
	_enabled = on
	_acc = LOOK_S


func enabled() -> bool:
	return _enabled


## Not drawn, but kept (an on / off comparison with nothing made again). For checks.
func set_shown(on: bool) -> void:
	_shown = on
	for u: Unit in _units.values():
		if u.mi != null:
			u.mi.visible = on and not u.moving


## "Snow depth drawn": 0 = no lift (no caps drawn), 1 = the modelled depth.
func set_depth_scale(v: float) -> void:
	_depth_scale = clampf(v, 0.0, 1.0)
	if _mat != null:
		_mat.set_shader_parameter("snm_cap_scale", _depth_scale)


func depth_scale() -> float:
	return _depth_scale


## A look as soon as the next frame, not at the next half second.
func look_now() -> void:
	_acc = LOOK_S


## Nothing being made and nothing left to make within reach.
func settled() -> bool:
	if _busy():
		return false
	if not _on:
		return true
	var count := 0
	var waiting := 0
	var now := Time.get_ticks_msec()
	for u: Unit in _units.values():
		if u.mi != null:
			count += 1
		elif _can_start(u, now):
			waiting += 1
	return waiting == 0 or count >= _max_caps


## The cap drawn for this prop or roof block (null with none); for checks.
func cap_of(n: Node) -> MeshInstance3D:
	var u: Unit = _units.get(n.get_instance_id()) if n != null else null
	return u.mi if u != null else null


func material() -> ShaderMaterial:
	return _mat


## {on, caps, draws, tris, queued, skipped, built, shared, meshes, reach, max, busy, settled,
##  steps: [{gather_ms, gather_worst_ms, build_ms, publish_ms, tris, shared}]}
## caps = made, draws = shown now (one draw each), tris = all caps' triangles, queued = within reach and
## still to make, skipped = left out for size (too much to read, or the triangle total was full).
func state() -> Dictionary:
	var caps := 0
	var draws := 0
	var queued := 0
	var now := Time.get_ticks_msec()
	for u: Unit in _units.values():
		if u.mi != null:
			caps += 1
			if u.mi.visible:
				draws += 1
		elif u.state == GATHER or u.state == BUILD or _can_start(u, now):
			queued += 1
	return {"on": _on, "caps": caps, "draws": draws, "tris": _tris, "queued": queued, "skipped": _skipped, "built": _built,
			"shared": _shared, "meshes": _meshes.size(), "reach": _reach, "max": _max_caps, "busy": _busy(),
			"settled": settled(), "steps": _steps.duplicate(true)}
