class_name CityPoles
extends Node
## The power poles, wires, house lines and street lights in the world (F-058 slice
## 4a), a CityRuntime child. `PoleLayout` says where, on a worker; heights are read
## on the main thread a slice at a time; meshes are packed on a worker again and
## stood up one block a frame. A block whose content did not change is left alone.

signal changed

const NODE_NAME := "Poles"
const ROOT_NAME := "CityPoles"
const BLOCK_M := 400.0
const HEIGHT_SLICE_USEC := 1500
const DELAY_S := 0.6
const MIDS := 4                 # heights read under each span
## Ranges are measured to a block's MIDDLE, 283 m from its corners.
const NEAR_END_M := 400.0
const FAR_END_M := 1250.0
const WIRE_NEAR_END_M := 480.0
const WIRE_FAR_END_M := 1180.0
const GLOW_END_M := 3500.0
const SPILL_END_M := 1500.0
const SPILL_R := 13.0
const BODY_COUNT := 14
const BODY_NEAR_M := 30.0

var state := "off"
var stats := {}
var plan := {}
var root: Node3D = null

var _runtime: Node = null
var _loader: Node = null
var _want := false
var _want_at := 0.0
var _phase := ""
var _task := -1
var _job := {}
var _qi := 0
var _points: Array = []         # the lamps to hand over, in a frame of their own
var _hand := false
var _index: Array = []
var _bin_task := -1
var _rubbish: Array = []
var _blocks := {}               # key -> {hash, node}
var _new := {}
var _new_keys: Array = []
var _lights: StreetLightRuntime = null
var _foot := PackedVector3Array()    # what a body may stand at: poles, then lamp posts
var _bodies: Array[StaticBody3D] = []
var _body_t := 0.0
static var _mats := {}
static var _meshes := {}


func setup(runtime: Node, loader: Node) -> void:
	_runtime = runtime
	_loader = loader


func _ready() -> void:
	_lights = StreetLightRuntime.new()
	_lights.name = "StreetLights"
	_lights.setup(self, _loader)
	add_child(_lights)
	set_process(_want)


func _exit_tree() -> void:
	if _bin_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_bin_task)
		_bin_task = -1
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if root != null and is_instance_valid(root):
		root.queue_free()
	for b in _bodies:
		if is_instance_valid(b):
			b.queue_free()


func lights() -> StreetLightRuntime:
	return _lights


static func materials() -> Dictionary:
	if _mats.is_empty():
		for k: String in ["pole", "wire", "street_light_glow", "street_light_spill"]:
			var m := ShaderMaterial.new()
			m.shader = load("res://core/city/%s.gdshader" % k)
			_mats[k] = m
	return _mats


static func _mesh(type: String, near: bool) -> Mesh:
	var k := type + ("" if near else "~")
	if not _meshes.has(k):
		if type == "card" or type == "disc":
			var q := QuadMesh.new()
			q.size = Vector2(1, 1) if type == "card" else Vector2(SPILL_R * 2.0, SPILL_R * 2.0)
			_meshes[k] = q
		else:
			_meshes[k] = PoleBuilder.mesh(type, near)
	return _meshes[k]


## Plan again soon (streets moved, a pack came in, a switch was flipped).
func request(soon := false) -> void:
	_want = true
	_want_at = _now() + (0.0 if soon else DELAY_S)
	set_process(true)


## A thing near `rect` was edited: the whole plan is quick, and only the blocks it
## changed are built again.
func rebuild_near(_rect: Rect2) -> void:
	request(true)


func ground_changed() -> void:
	if state == "ready":
		request()


func clear() -> void:
	_want = false
	_drop_job()
	_new = {}
	_new_keys = []
	for k: Vector2i in _blocks:
		var n: Variant = _blocks[k]["node"]
		if n != null and is_instance_valid(n):
			(n as Node).queue_free()
	_blocks = {}
	plan = {}
	_foot = PackedVector3Array()
	_hand = false
	_points = []
	_place_bodies()
	_lights.set_points([])
	state = "off"
	changed.emit()


func _drop_job() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	_phase = ""
	_job = {}


func is_settled() -> bool:
	return not _want and _phase == "" and _new_keys.is_empty() and not _hand


static func _now() -> float:
	return Time.get_ticks_msec() * 0.001


func _timed(what: String, fn: Callable) -> void:
	var t := Time.get_ticks_usec()
	fn.call()
	var ms := float(Time.get_ticks_usec() - t) / 1000.0
	stats["worst_" + what] = snappedf(maxf(float(stats.get("worst_" + what, 0.0)), ms), 0.01)


func _process(delta: float) -> void:
	_body_t += delta
	if _bin_task >= 0 or not _rubbish.is_empty():
		_empty_bin()
	if _body_t > 0.25 and not _foot.is_empty():
		_body_t = 0.0
		_place_bodies()
	match _phase:
		"":
			if _hand:
				_hand = false
				_timed("lamps", _lights.set_points.bind(_points, _index))
				if _runtime.has_method("grid"):
					_timed("grid", _runtime.call("grid").set_plan.bind(plan))
				_points = []
			elif not _new_keys.is_empty():
				_timed("land", _land)
			elif _want and _now() >= _want_at:
				_start()
		"plan", "build":
			if WorkerThreadPool.is_task_completed(_task):
				WorkerThreadPool.wait_for_task_completion(_task)
				_task = -1
				if _phase == "plan":
					_timed("warm", _lights.warm)
					_timed("ask", _ask_heights)
				else:
					_timed("take", _take)
		"heights":
			_timed("heights", _read_heights)
	if _phase == "" and not _want and not _hand and _new_keys.is_empty() and _foot.is_empty() \
			and _bin_task < 0 and _rubbish.is_empty():
		set_process(false)


func _start() -> void:
	var streets: CityStreets = _runtime.call("streets")
	if not streets.is_ready() or not streets.is_settled():
		_want_at = _now() + 0.5
		return
	var inp: Dictionary = {}
	_timed("inputs", func() -> void: inp.merge(_loader.call("city_pole_inputs")))
	if inp.is_empty():
		_want_at = _now() + 1.0
		return
	_want = false
	var pack: Dictionary = (_runtime.get("packs") as Dictionary).get(CityOsmParse.STREETS, {})
	var layer: CityLayer = _runtime.get("layer")
	inp["poles"] = pack.get("poles", {})
	inp["lamps"] = pack.get("lamps", {})
	inp["minor_lines"] = pack.get("minor_lines", [])
	inp["reach"] = streets.reach_m
	inp["derived_poles"] = layer.is_on(CityLayer.POLES)
	inp["derived_lights"] = layer.is_on(CityLayer.LIGHTS)
	inp["grid"] = (_runtime.get("packs") as Dictionary).get(CityOsmParse.GRID, {})
	_job = {"inp": inp}
	_phase = "plan"
	state = "working" if state == "off" else state
	_task = WorkerThreadPool.add_task(_plan_job.bind(_job), false, "City poles")


static func _plan_job(job: Dictionary) -> void:
	var o := PoleLayout.plan(job["inp"])
	# Who hangs on which feeder, and which way the power runs (slice 6).
	var mid: Vector2 = job["inp"].get("centre", Vector2.ZERO)
	o["grid"] = GridTown.assign(o, job["inp"]["buildings"], mid, float(job["inp"]["reach"]),
		GridRuntime.source_of(job["inp"].get("grid", {}), mid))
	# Every ground height the build needs, in one list.
	var q := PackedVector2Array()
	for p: Dictionary in o["poles"]:
		q.append(p["pos"])
	for s: Dictionary in o["spans"]:
		var a: Vector2 = o["poles"][s["a"]]["pos"]
		var b: Vector2 = o["poles"][s["b"]]["pos"]
		for i in MIDS:
			q.append(a.lerp(b, float(i + 1) / float(MIDS + 1)))
	for l: Dictionary in o["lights"]:
		var at: Vector2 = l["pos"]
		var c := at + (l["dir"] as Vector2) * (PoleBuilder.LAMP_ARM_M if l["kind"] == "arm" else 0.4)
		q.append_array([at, c + Vector2(-4, -2.5), c + Vector2(4, -2.5), c + Vector2(0, 4)])
	var blds: Array = job["inp"]["buildings"]
	for d: Dictionary in o["drops"]:
		var b: Dictionary = blds[d["bld"]]
		var poly: PackedVector2Array = b["points"]
		var pr := BuildingBuilder.resolve_building_params(b, {})
		d["wall"] = BuildingBuilder._wall_height_m(float(pr["height_m"]), pr["roof"], poly)
		d["q"] = q.size()
		var step := maxi(1, poly.size() / 6)
		for i in range(0, poly.size(), step):
			q.append(poly[i])
		d["qn"] = q.size() - int(d["q"])
	job["out"] = o
	job["q"] = q


func _ask_heights() -> void:
	var h := PackedFloat32Array()
	h.resize((_job["q"] as PackedVector2Array).size())
	_job["h"] = h
	_qi = 0
	_phase = "heights"


func _read_heights() -> void:
	var q: PackedVector2Array = _job["q"]
	var h: PackedFloat32Array = _job["h"]
	var until := Time.get_ticks_usec() + HEIGHT_SLICE_USEC
	while _qi < q.size():
		h[_qi] = float(_loader.call("ground_height_at", q[_qi].x, q[_qi].y))
		_qi += 1
		if _qi % 16 == 0 and Time.get_ticks_usec() > until:
			break
	_job["h"] = h
	if _qi >= q.size():
		_phase = "build"
		_task = WorkerThreadPool.add_task(_build_job.bind(_job), false, "City poles")


# ---- the build (worker) ---------------------------------------------------------

static func _block_of(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / BLOCK_M), floori(p.y / BLOCK_M))


static func _block(blocks: Dictionary, p: Vector2) -> Dictionary:
	var k := _block_of(p)
	if not blocks.has(k):
		blocks[k] = {"mm": {}, "near": WireBuilder.Strip.new(), "far": WireBuilder.Strip.new(),
			"at": Vector3((float(k.x) + 0.5) * BLOCK_M, 0, (float(k.y) + 0.5) * BLOCK_M)}
	return blocks[k]


static func _put(blk: Dictionary, type: String, x: Transform3D, feeder: int, seed01: float, dim := 0.0) -> void:
	var mm: Dictionary = blk["mm"]
	var buf: PackedFloat32Array = mm.get(type, PackedFloat32Array())
	var o: Vector3 = x.origin - (blk["at"] as Vector3)
	var b := x.basis
	buf.append_array(PackedFloat32Array([b.x.x, b.y.x, b.z.x, o.x, b.x.y, b.y.y, b.z.y, o.y,
		b.x.z, b.y.z, b.z.z, o.z, float(feeder), seed01, dim, 0.0]))
	mm[type] = buf


static func _wire(blk: Dictionary, a: Vector3, b: Vector3, sag: float, r: float, s01: float, feeder: int, run: Dictionary) -> void:
	var s0 := float(run.get("s0", 0.0))
	var dir := float(run.get("dir", 1.0))
	var carry := float(run.get("carry", 0.0))
	var at: Vector3 = blk["at"]
	(blk["near"] as WireBuilder.Strip).add(a - at, b - at, sag, r, s01, feeder, WireBuilder.SEG_NEAR, s0, dir, carry)
	(blk["far"] as WireBuilder.Strip).add(a - at, b - at, sag, r, s01, feeder, WireBuilder.SEG_FAR, s0, dir, carry)


static func seed_of(id: String) -> float:
	return NpcHash.unit01(id, "pole")


static func _build_job(job: Dictionary) -> void:
	var t0 := Time.get_ticks_msec()
	var o: Dictionary = job["out"]
	var h: PackedFloat32Array = job["h"]
	var poles: Array = o["poles"]
	var spans: Array = o["spans"]
	var blocks := {}
	var foot := PackedVector3Array()
	var raise := PackedFloat32Array()
	raise.resize(poles.size())
	# The lowest wire of every span over the ground; a pole takes its worst raise.
	var at := poles.size()
	for s: Dictionary in spans:
		var a: int = s["a"]
		var b: int = s["b"]
		var g := PackedFloat32Array([h[a]])
		for i in MIDS:
			g.append(h[at + i])
		g.append(h[b])
		at += MIDS
		var ya := h[a] + (PoleBuilder.ties(poles[a]["kind"])["s"] as Vector3).y
		var yb := h[b] + (PoleBuilder.ties(poles[b]["kind"])["s"] as Vector3).y
		var ln := (poles[a]["pos"] as Vector2).distance_to(poles[b]["pos"])
		var f := WireBuilder.fit_span(ya, yb, g, ln)
		s["sag"] = f["sag"]
		raise[a] = maxf(raise[a], f["raise"])
		raise[b] = maxf(raise[b], f["raise"])
	var frames: Array[Transform3D] = []
	for i in poles.size():
		var p: Dictionary = poles[i]
		var xz: Vector2 = p["pos"]
		var x := PoleBuilder.frame(Vector3(xz.x, h[i] + raise[i], xz.y), p["dir"])
		frames.append(x)
		p["y"] = h[i]
		p["raise"] = raise[i]
		foot.append(Vector3(xz.x, h[i], xz.y))
		var blk := _block(blocks, xz)
		_put(blk, p["kind"], x, p["feeder"], seed_of(p["id"]))
		if bool(p["can"]):
			_put(blk, "can", x, p["feeder"], seed_of(p["id"]))
	for s: Dictionary in spans:
		var a: int = s["a"]
		var b: int = s["b"]
		var blk := _block(blocks, ((poles[a]["pos"] as Vector2) + (poles[b]["pos"] as Vector2)) * 0.5)
		var sd := seed_of(str(poles[a]["id"]) + str(poles[b]["id"]))
		for w: Array in WireBuilder.span_wires(s["kind"], poles[a]["kind"], frames[a], poles[b]["kind"], frames[b], s["sag"]):
			_wire(blk, w[0], w[1], w[2], w[3], sd, s["feeder"], s)
	var points := []
	for l: Dictionary in o["lights"]:
		var xz: Vector2 = l["pos"]
		var on: int = l["pole"]
		var y := h[at]
		var kind: String = l["kind"]
		var up := 0.0
		var sc := 1.0
		if on >= 0:
			kind = "bracket"
			up = raise[on]
			l["h"] = PoleBuilder.BRACKET_H
		elif kind == "arm":
			sc = float(l["h"]) / PoleBuilder.LAMP_H
		elif kind == "post":
			sc = float(l["h"]) / PoleBuilder.POST_H
		elif kind == "head":
			up = float(l["h"])
		var x := PoleBuilder.frame(Vector3(xz.x, y + up, xz.y), l["dir"], sc)
		var blk := _block(blocks, xz)
		var sd := seed_of(l["id"])
		_put(blk, kind, x, l["feeder"], sd)
		if on < 0 and kind != "head":
			foot.append(Vector3(xz.x, y, xz.y))
		var from := PoleBuilder.lamp_at(l if on < 0 else {"dir": l["dir"], "kind": "arm", "h": l["h"]}, Vector3(xz.x, y + (up if on >= 0 else 0.0), xz.y))
		l["at"] = from
		var pt := {"pos": from, "color": StreetLightRuntime.COLOR, "feeder": l["feeder"]}
		var small: Array = StreetLightRuntime.SMALL.get(kind, [])
		if not small.is_empty():
			pt["energy"] = small[0]
			pt["range"] = small[1]
		points.append(pt)
		_put(blk, "card", Transform3D(Basis.IDENTITY, from), l["feeder"], sd)
		# The disc lies on the ground's slope: three heights round its middle.
		var a3 := Vector3(-4, h[at + 1], -2.5)
		var b3 := Vector3(4, h[at + 2], -2.5)
		var c3 := Vector3(0, h[at + 3], 4)
		var n := (c3 - a3).cross(b3 - a3).normalized()
		var bx := (Vector3.RIGHT - n * n.x).normalized()
		var lay := Basis(bx, bx.cross(n), n) if absf(n.y) > 0.5 else Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
		if not small.is_empty():
			lay = lay.scaled_local(Vector3.ONE * (float(small[1]) / 24.0))
		_put(blk, "disc", Transform3D(lay, Vector3(from.x, (a3.y + b3.y + c3.y) / 3.0 + 0.35, from.z)), l["feeder"], sd,
			0.0 if small.is_empty() else 0.4)
		at += 4
	for d: Dictionary in o["drops"]:
		var i: int = d["pole"]
		var g := -INF
		for k in int(d["qn"]):
			g = maxf(g, h[int(d["q"]) + k])
		var to: Vector2 = d["to"]
		var y := g + clampf(float(d["wall"]) - 0.25, 2.5, 7.0)
		var a := frames[i] * (PoleBuilder.ties(poles[i]["kind"])["s"] as Vector3)
		var b := Vector3(to.x, y, to.y)
		d["at"] = b
		_wire(_block(blocks, poles[i]["pos"]), a, b, WireBuilder.sag_for(Vector2(a.x, a.z).distance_to(to), true),
			WireBuilder.R_DROP, seed_of(d["id"]), d["feeder"], d)
	for k: Vector2i in blocks:
		var blk: Dictionary = blocks[k]
		blk["wn"] = (blk["near"] as WireBuilder.Strip).arrays()
		blk["wf"] = (blk["far"] as WireBuilder.Strip).arrays()
		blk.erase("near")
		blk.erase("far")
		blk["hash"] = hash([blk["mm"], blk["wn"]])
	job["blocks"] = blocks
	job["foot"] = foot
	job["points"] = points
	job["index"] = CampLightPool.index_of(points)
	job["build_ms"] = Time.get_ticks_msec() - t0


# ---- standing them up -----------------------------------------------------------

## Letting go of a city's lists takes milliseconds too: a worker does it.
## It never waits for the one before: that held a frame for 180 ms on Berlin.
func _empty_bin() -> void:
	if _bin_task >= 0:
		if not WorkerThreadPool.is_task_completed(_bin_task):
			return
		WorkerThreadPool.wait_for_task_completion(_bin_task)
		_bin_task = -1
	if not _rubbish.is_empty():
		_bin_task = WorkerThreadPool.add_task(_rubbish.clear, false, "City poles: the old plan")
		_rubbish = []


func _take() -> void:
	var old: Array = [plan, _job, _new]
	plan = _job["out"]
	_new = _job["blocks"]
	_foot = _job["foot"]
	stats.merge(plan["stats"], true)
	stats["build_ms"] = _job["build_ms"]
	stats["heights"] = (_job["q"] as PackedVector2Array).size()
	stats["blocks"] = _new.size()
	stats["rebuilt"] = 0
	for k: Vector2i in _blocks.keys():
		if not _new.has(k):
			_free_block(k)
	_new_keys = []
	for k: Vector2i in _new:
		if not _blocks.has(k) or _blocks[k]["hash"] != _new[k]["hash"]:
			_new_keys.append(k)
	_points = _job["points"]
	_index = _job["index"]
	_hand = true
	_phase = ""
	_job = {}
	_rubbish.append(old)
	if _new_keys.is_empty():
		_ready_now()


func _free_block(k: Vector2i) -> void:
	var n: Variant = _blocks[k]["node"]
	if n != null and is_instance_valid(n):
		(n as Node).queue_free()
	_blocks.erase(k)


func _land() -> void:
	var r := _root_node()
	if r == null:
		return
	var k: Vector2i = _new_keys.pop_back()
	if _blocks.has(k):
		_free_block(k)
	var blk: Dictionary = _new[k]
	var n := Node3D.new()
	n.name = "Block_%d_%d" % [k.x, k.y]
	n.position = blk["at"]
	var mats := materials()
	var mm: Dictionary = blk["mm"]
	var box := _bounds(blk)
	for type: String in mm:
		var glow := type == "card" or type == "disc"
		for near: bool in ([true] if glow else [true, false]):
			var m := MultiMesh.new()
			m.transform_format = MultiMesh.TRANSFORM_3D
			m.use_custom_data = true
			m.mesh = _mesh(type, near)
			m.custom_aabb = box
			var buf: PackedFloat32Array = mm[type]
			m.instance_count = buf.size() / 16
			m.buffer = buf
			var i := MultiMeshInstance3D.new()
			i.name = type + ("" if near else "_far")
			i.multimesh = m
			i.material_override = mats["street_light_glow" if type == "card" else ("street_light_spill" if type == "disc" else "pole")]
			i.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if near and not glow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if glow:
				i.visibility_range_end = GLOW_END_M if type == "card" else SPILL_END_M
				i.add_to_group("city_light_glow")
				i.visible = _lights.level() > 0.01
			else:
				i.visibility_range_begin = 0.0 if near else NEAR_END_M
				i.visibility_range_end = NEAR_END_M if near else FAR_END_M
			n.add_child(i)
	for near: bool in [true, false]:
		var a: Array = blk["wn" if near else "wf"]
		if a.is_empty():
			continue
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a, [], {}, WireBuilder.FORMAT)
		am.custom_aabb = box
		var w := MeshInstance3D.new()
		w.name = "Wires" if near else "WiresFar"
		w.mesh = am
		w.material_override = mats["wire"]
		w.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		w.visibility_range_begin = 0.0 if near else WIRE_NEAR_END_M
		w.visibility_range_end = WIRE_NEAR_END_M if near else WIRE_FAR_END_M
		n.add_child(w)
	r.add_child(n)
	_blocks[k] = {"hash": blk["hash"], "node": n}
	stats["rebuilt"] = int(stats["rebuilt"]) + 1
	if _new_keys.is_empty():
		_ready_now()


## The block's box: its things' ground heights, a pole's height over them.
static func _bounds(blk: Dictionary) -> AABB:
	var lo := INF
	var hi := -INF
	for type: String in blk["mm"]:
		var buf: PackedFloat32Array = blk["mm"][type]
		for i in range(7, buf.size(), 16):
			lo = minf(lo, buf[i])
			hi = maxf(hi, buf[i])
	return AABB(Vector3(-BLOCK_M * 0.5 - 60.0, lo - 4.0, -BLOCK_M * 0.5 - 60.0), Vector3(BLOCK_M + 120.0, hi - lo + 20.0, BLOCK_M + 120.0))


func _ready_now() -> void:
	_new = {}
	state = "ready"
	_place_bodies()
	changed.emit()


func _root_node() -> Node3D:
	if root != null and is_instance_valid(root):
		return root
	var main := _loader.get("_main") as Node if _loader != null else null
	var terrain := main.get_node_or_null("Terrain") as Node3D if main != null else null
	if terrain == null:
		return null
	root = Node3D.new()
	root.name = ROOT_NAME
	terrain.add_child(root)
	return root


# ---- walking into one -----------------------------------------------------------

## A few round bodies kept at the poles nearest the player.
func _place_bodies() -> void:
	var main := _loader.get("_main") as Node if _loader != null else null
	var pl := main.get("player") as Node3D if main != null else null
	if pl == null and main != null:
		pl = main.get_node_or_null("Player") as Node3D
	if pl == null or not pl.is_inside_tree():
		return
	var c := pl.global_position
	var near := []
	for i in _foot.size():
		var d := Vector2(_foot[i].x - c.x, _foot[i].z - c.z).length_squared()
		if d < BODY_NEAR_M * BODY_NEAR_M:
			near.append([d, i])
	near.sort()
	var r := _root_node()
	if r == null:
		return
	while _bodies.size() < mini(BODY_COUNT, near.size()):
		var b := StaticBody3D.new()
		b.name = "PoleBody%d" % _bodies.size()
		var s := CollisionShape3D.new()
		var cy := CylinderShape3D.new()
		cy.radius = 0.18
		cy.height = 5.0
		s.shape = cy
		b.add_child(s)
		r.add_child(b)
		_bodies.append(b)
	for j in _bodies.size():
		var b := _bodies[j]
		if not is_instance_valid(b):
			continue
		var to := _foot[near[j][1]] + Vector3(0, 2.4, 0) if j < near.size() else Vector3(0, -5000, 0)
		if not b.global_position.is_equal_approx(to):
			b.global_position = to
