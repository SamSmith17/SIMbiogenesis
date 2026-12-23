class_name TransmissionRuntime
extends Node
## The high-voltage lines in the world (F-058 slice 4b), a CityRuntime child.
##
## `TransmissionLayout` says where on a worker, over the whole world square; the far
## ground's heights are read there too (off the far mesh's own triangles, the ground
## you see), and only the ones inside the detailed square on the main thread. Two
## sizes of block: the close-up towers in small ones, and the far picture (soft lines
## for towers and wires, one draw a colour) in big ones. Look only: no flow, no
## substations yet.

signal changed

const NODE_NAME := "Transmission"
const ROOT_NAME := "CityTransmission"
const NEAR_BLOCK_M := 1500.0
const FAR_BLOCK_M := 6000.0
## Measured to a block's MIDDLE.
const NEAR_END_M := 1700.0
const HEIGHT_SLICE_USEC := 1500
const LAND_USEC := 900
const DELAY_S := 0.6
const MIDS := 6
const SEGS := 10
const SAG_K := 0.00009          # sag = K x span squared: 8 m on 300 m
const TALLER_MAX_M := 15.0      # what a guessed or unmeasured tower may grow by
const R_WIRE := 0.030           # drawn thicker than the real 14 mm, to be seen at all
const R_BUNDLE := 0.055
const R_SHIELD := 0.018
const BODY_COUNT := 8
const BODY_NEAR_M := 40.0
const LEG_CELL_M := 100.0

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
var _blocks := {}               # key -> {hash, node}
var _new := {}
var _new_keys: Array = []
var _bin_task := -1
var _rubbish: Array = []
var _legs := {}                 # cell -> PackedVector3Array
var _bodies: Array[StaticBody3D] = []
var _body_t := 0.0
var _in_detail := false
var _meshes := {}                # kind -> the close-up mesh
static var _mats := {}


func setup(runtime: Node, loader: Node) -> void:
	_runtime = runtime
	_loader = loader


func _ready() -> void:
	set_process(_want)


func _exit_tree() -> void:
	for t: int in [_bin_task, _task]:
		if t >= 0:
			WorkerThreadPool.wait_for_task_completion(t)
	_bin_task = -1
	_task = -1
	if root != null and is_instance_valid(root):
		root.queue_free()


static func materials() -> Dictionary:
	if _mats.is_empty():
		var near := ShaderMaterial.new()
		near.shader = load("res://core/city/pole.gdshader")
		near.set_shader_parameter("lean", 0.0)
		_mats["tower"] = near
		for k: String in ["steel", "wood", "wire"]:
			var m := ShaderMaterial.new()
			m.shader = load("res://core/city/wire.gdshader")
			m.set_shader_parameter("fade_m", Vector2(2500.0, 6500.0) if k == "wire" else Vector2(9000.0, 16000.0))
			m.set_shader_parameter("faintest", 0.30 if k == "wire" else 0.25)
			m.set_shader_parameter("falls", 1.0 if k == "wire" else 0.0)
			if k != "wire":
				var c := TowerBuilder.STEEL if k == "steel" else PoleBuilder.WOOD
				m.set_shader_parameter("wire_color", (c * 0.8).linear_to_srgb())
			_mats[k] = m
	return _mats


func request(soon := false) -> void:
	_want = true
	_want_at = _now() + (0.0 if soon else DELAY_S)
	set_process(true)


## Only the detailed square's ground ever moves; a map with no tower there is left alone.
func ground_changed() -> void:
	if state != "off" and _in_detail:
		request()


func clear() -> void:
	_want = false
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	_phase = ""
	_rubbish.append([plan, _job, _new])
	_job = {}
	_new = {}
	_new_keys = []
	for k: Variant in _blocks.keys():
		_free_block(k)
	plan = {}
	_legs = {}
	_place_bodies()
	state = "off"
	set_process(true)
	changed.emit()


func is_settled() -> bool:
	return not _want and _phase == "" and _new_keys.is_empty()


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
	if _body_t > 0.25 and not _legs.is_empty():
		_body_t = 0.0
		_place_bodies()
	match _phase:
		"":
			if not _new_keys.is_empty():
				_timed("land", _land)
			elif _want and _now() >= _want_at:
				_start()
		"plan", "build":
			if WorkerThreadPool.is_task_completed(_task):
				WorkerThreadPool.wait_for_task_completion(_task)
				_task = -1
				if _phase == "plan":
					_qi = 0
					_phase = "heights"
				else:
					_timed("take", _take)
		"heights":
			_timed("heights", _read_heights)
	if _phase == "" and not _want and _new_keys.is_empty() and _legs.is_empty() and _bin_task < 0 and _rubbish.is_empty():
		set_process(false)


func _start() -> void:
	var packs: Dictionary = _runtime.get("packs")
	if not packs.has(CityOsmParse.GRID):
		_want = false      # asked for again when it arrives
		return
	# After the streets: they move the ground and have the frames to themselves.
	var streets: CityStreets = _runtime.call("streets")
	var inp: Dictionary = _loader.call("city_tower_inputs") if streets.is_settled() else {}
	if inp.is_empty():
		_want_at = _now() + 0.5
		return
	_want = false
	var pack: Dictionary = packs[CityOsmParse.GRID]
	for k: String in ["lines", "towers", "substations"]:
		inp[k] = pack[k]
	_job = {"inp": inp}
	_phase = "plan"
	state = "working" if state == "off" else state
	_task = WorkerThreadPool.add_task(_plan_job.bind(_job), false, "City towers")


static func _plan_job(job: Dictionary) -> void:
	var t0 := Time.get_ticks_msec()
	var inp: Dictionary = job["inp"]
	var o := TransmissionLayout.plan(inp)
	# Which way a line really runs is not mapped: drawn toward the town's own substation.
	GridFlow.orient(o["towers"], o["spans"], GridRuntime.source_of(inp, Vector2.ZERO))
	var q := PackedVector2Array()
	for t: Dictionary in o["towers"]:
		q.append(t["pos"])
	for s: Dictionary in o["spans"]:
		var a: Vector2 = o["towers"][s["a"]]["pos"]
		var b: Vector2 = o["towers"][s["b"]]["pos"]
		for i in MIDS:
			q.append(a.lerp(b, float(i + 1) / float(MIDS + 1)))
	var h := PackedFloat32Array()
	h.resize(q.size())
	var close := PackedInt32Array()
	var dh: float = inp["detail_half"]
	var grid: PackedFloat32Array = inp["grid"]
	for i in q.size():
		if absf(q[i].x) < dh and absf(q[i].y) < dh:
			close.append(i)
		else:
			h[i] = WaterBuilder.mesh_height(grid, inp["res"], inp["extent_m"], inp["center"], q[i].x, q[i].y)
	job["out"] = o
	job["q"] = q
	job["h"] = h
	job["close"] = close
	job["plan_ms"] = Time.get_ticks_msec() - t0


func _read_heights() -> void:
	var q: PackedVector2Array = _job["q"]
	var close: PackedInt32Array = _job["close"]
	# Taken out of the job while it is written, or every slice would copy it.
	var h: PackedFloat32Array = _job["h"]
	_job["h"] = null
	var until := Time.get_ticks_usec() + HEIGHT_SLICE_USEC
	while _qi < close.size():
		var i := close[_qi]
		h[i] = float(_loader.call("ground_height_at", q[i].x, q[i].y))
		_qi += 1
		if _qi % 16 == 0 and Time.get_ticks_usec() > until:
			break
	_job["h"] = h
	if _qi >= close.size():
		_in_detail = not close.is_empty()
		_phase = "build"
		_task = WorkerThreadPool.add_task(_build_job.bind(_job), false, "City towers")


# ---- the build (worker) ---------------------------------------------------------

static func sag_for(ln: float) -> float:
	return minf(SAG_K * ln * ln, ln * 0.04)


## A span's sag and what its towers are too short by: pulled tighter first. `g` =
## ground heights at even steps from a to b, the ends included.
static func fit_span(ya: float, yb: float, g: PackedFloat32Array, ln: float, clear: float) -> Dictionary:
	var short := 0.0
	var sag := sag_for(ln)
	for k: float in [1.0, 0.8, 0.6]:
		sag = sag_for(ln) * k
		short = -INF
		for i in range(1, g.size() - 1):
			short = maxf(short, g[i] + clear - WireBuilder.y_at(ya, yb, sag, float(i) / float(g.size() - 1)))
		if short <= 0.0:
			break
	return {"sag": sag, "short": maxf(short, 0.0)}


static func _seed(id: String) -> float:
	return NpcHash.unit01(id, "tower")


static func _cell(p: Vector2, m: float) -> Vector2i:
	return Vector2i(floori(p.x / m), floori(p.y / m))


static func _far(blocks: Dictionary, p: Vector2) -> Dictionary:
	var c := _cell(p, FAR_BLOCK_M)
	var k := Vector3i(c.x, c.y, 1)
	if not blocks.has(k):
		blocks[k] = {"at": Vector3((float(c.x) + 0.5) * FAR_BLOCK_M, 0, (float(c.y) + 0.5) * FAR_BLOCK_M),
			"steel": WireBuilder.Strip.new(), "wood": WireBuilder.Strip.new(), "wire": WireBuilder.Strip.new()}
	return blocks[k]


static func _build_job(job: Dictionary) -> void:
	var t0 := Time.get_ticks_msec()
	var o: Dictionary = job["out"]
	var h: PackedFloat32Array = job["h"]
	var towers: Array = o["towers"]
	var spans: Array = o["spans"]
	var specs: Dictionary = o["specs"]
	var clear := {}
	var grow := PackedFloat32Array()
	grow.resize(towers.size())
	# Two goes: hang the wires, let towers grow where one is too low, hang them again.
	for go in 2:
		var at := towers.size()
		for s: Dictionary in spans:
			var a: int = s["a"]
			var b: int = s["b"]
			var g := PackedFloat32Array([h[a]])
			for i in MIDS:
				g.append(h[at + i])
			g.append(h[b])
			at += MIDS
			var ln := (towers[a]["pos"] as Vector2).distance_to(towers[b]["pos"])
			var kv: int = s["kv"]
			if not clear.has(kv):
				clear[kv] = TowerSpec.clearance(kv)
			var f := fit_span(h[a] + float(specs[towers[a]["key"]]["low"]), h[b] + float(specs[towers[b]["key"]]["low"]), g, ln, clear[kv])
			s["sag"] = f["sag"]
			s["short"] = f["short"]
			if go == 0:
				grow[a] = maxf(grow[a], f["short"])
				grow[b] = maxf(grow[b], f["short"])
		if go == 0:
			for i in towers.size():
				var t: Dictionary = towers[i]
				# A height on the map is what it is.
				if grow[i] <= 0.0 or (t["tags"] as Dictionary).has("height"):
					continue
				var sp: Dictionary = specs[t["key"]]
				var up := minf(ceilf(grow[i] / 3.0) * 3.0, TALLER_MAX_M)
				var tags: Dictionary = (t["tags"] as Dictionary).duplicate()
				tags["height"] = str(float(sp["h"]) + up)
				var nw := TowerSpec.make(t["power"], tags, t["kv"], t["n"])
				specs[nw["key"]] = nw
				t["key"] = nw["key"]
	var blocks := {}
	var legs := {}
	var frames: Array[Transform3D] = []
	var lines := {}
	var feet := {}
	var used := {}
	for i in towers.size():
		var t: Dictionary = towers[i]
		var xz: Vector2 = t["pos"]
		var key: String = t["key"]
		var sp: Dictionary = specs[key]
		var x := PoleBuilder.frame(Vector3(xz.x, h[i], xz.y), t["dir"])
		frames.append(x)
		t["y"] = h[i]
		if not lines.has(key):
			lines[key] = TowerBuilder.lines(sp)
			feet[key] = TowerBuilder.feet(sp)
			used[key] = true
		var sd := _seed(t["id"])
		var c := _cell(xz, NEAR_BLOCK_M)
		var k := Vector3i(c.x, c.y, 0)
		if not blocks.has(k):
			blocks[k] = {"at": Vector3((float(c.x) + 0.5) * NEAR_BLOCK_M, 0, (float(c.y) + 0.5) * NEAR_BLOCK_M), "mm": {}}
		var bat: Vector3 = blocks[k]["at"]
		var mm: Dictionary = blocks[k]["mm"]
		var buf: PackedFloat32Array = mm.get(key, PackedFloat32Array())
		var b := x.basis
		buf.append_array(PackedFloat32Array([b.x.x, b.y.x, b.z.x, xz.x - bat.x, b.x.y, b.y.y, b.z.y, h[i],
			b.x.z, b.y.z, b.z.z, xz.y - bat.z, float(int(t["feeder"]) + GridFlow.LINE_BASE), sd, 0.0, 0.0]))
		mm[key] = buf
		var far := _far(blocks, xz)
		var st: WireBuilder.Strip = far["wood" if bool(sp["wood"]) else "steel"]
		var fx := x.translated(-(far["at"] as Vector3))
		for l: Array in lines[key]:
			st.add(fx * (l[0] as Vector3), fx * (l[1] as Vector3), 0.0, l[2], sd, int(t["feeder"]) + GridFlow.LINE_BASE, 1)
		for f: Vector3 in feet[key]:
			var w := x * f
			var lc := _cell(Vector2(w.x, w.z), LEG_CELL_M)
			var ls: PackedVector3Array = legs.get(lc, PackedVector3Array())
			ls.append(w)
			legs[lc] = ls
	var ties := {}
	var wires := 0
	for s: Dictionary in spans:
		var a: int = s["a"]
		var b: int = s["b"]
		var sa: Dictionary = specs[towers[a]["key"]]
		var sb: Dictionary = specs[towers[b]["key"]]
		var far := _far(blocks, ((towers[a]["pos"] as Vector2) + (towers[b]["pos"] as Vector2)) * 0.5)
		var st: WireBuilder.Strip = far["wire"]
		var fa := frames[a].translated(-(far["at"] as Vector3))
		var fb := frames[b].translated(-(far["at"] as Vector3))
		var turned := frames[a].basis.x.dot(frames[b].basis.x) < 0.0
		var mk := [sa["key"], sb["key"], s["n"], turned]
		if not ties.has(mk):
			ties[mk] = [TowerSpec.match_ties(sa["ties"], sb["ties"], s["n"], turned),
				TowerSpec.match_ties(sa["shields"], sb["shields"], 2, turned)]
		var sd := _seed(str(towers[a]["id"]) + str(towers[b]["id"]))
		var fd: int = int(towers[a]["feeder"]) + GridFlow.LINE_BASE
		var s0 := -float(s["s0"])
		var dir := -float(s["dir"])
		for p: Array in ties[mk][0]:
			st.add(fa * (sa["ties"][p[0]] as Vector3), fb * (sb["ties"][p[1]] as Vector3), s["sag"], R_BUNDLE if s["bundle"] else R_WIRE, sd, fd, SEGS, s0, dir, 1.0)
			wires += 1
		for p: Array in ties[mk][1]:
			st.add(fa * (sa["shields"][p[0]] as Vector3), fb * (sb["shields"][p[1]] as Vector3), float(s["sag"]) * 0.8, R_SHIELD, sd, fd, SEGS)
	var meshes := {}
	for key: String in used:
		meshes[key] = TowerBuilder.mesh_for(specs[key])
	for k: Vector3i in blocks:
		var blk: Dictionary = blocks[k]
		if k.z == 0:
			blk["hash"] = hash(blk["mm"])
			blk["box"] = _bounds(blk["mm"])
			continue
		var hs := []
		for w: String in ["steel", "wood", "wire"]:
			var arr := (blk[w] as WireBuilder.Strip).arrays()
			hs.append(arr)
			blk[w] = null
			if not arr.is_empty():
				var am := ArrayMesh.new()
				am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, WireBuilder.FORMAT)
				am.custom_aabb = am.get_aabb().grow(4.0)
				blk[w] = am
		blk["hash"] = hash(hs)
	(o["stats"] as Dictionary)["wires"] = wires
	job["blocks"] = blocks
	job["legs"] = legs
	job["meshes"] = meshes
	job["build_ms"] = Time.get_ticks_msec() - t0


static func _bounds(mm: Dictionary) -> AABB:
	var lo := INF
	var hi := -INF
	for key: String in mm:
		var buf: PackedFloat32Array = mm[key]
		for i in range(7, buf.size(), 16):
			lo = minf(lo, buf[i])
			hi = maxf(hi, buf[i])
	var r := NEAR_BLOCK_M * 0.5 + 30.0
	return AABB(Vector3(-r, lo - 7.0, -r), Vector3(r * 2.0, hi - lo + 90.0, r * 2.0))


# ---- standing them up -----------------------------------------------------------

func _empty_bin() -> void:
	if _bin_task >= 0:
		if not WorkerThreadPool.is_task_completed(_bin_task):
			return
		WorkerThreadPool.wait_for_task_completion(_bin_task)
		_bin_task = -1
	if not _rubbish.is_empty():
		_bin_task = WorkerThreadPool.add_task(_rubbish.clear, false, "City towers: the old plan")
		_rubbish = []


func _take() -> void:
	var old: Array = [plan, _job, _new, _legs]
	plan = _job["out"]
	_new = _job["blocks"]
	_legs = _job["legs"]
	stats.merge(plan["stats"], true)
	stats["plan_ms"] = _job["plan_ms"]
	stats["build_ms"] = _job["build_ms"]
	stats["heights_here"] = (_job["close"] as PackedInt32Array).size()
	stats["blocks"] = _new.size()
	stats["rebuilt"] = 0
	for k: Variant in _blocks.keys():
		if not _new.has(k):
			_free_block(k)
	_new_keys = []
	for k: Variant in _new:
		if not _blocks.has(k) or _blocks[k]["hash"] != _new[k]["hash"]:
			_new_keys.append(k)
	_meshes = _job["meshes"]
	_phase = ""
	_job = {}
	_rubbish.append(old)
	if _new_keys.is_empty():
		_ready_now()


func _free_block(k: Variant) -> void:
	var n: Variant = _blocks[k]["node"]
	if n != null and is_instance_valid(n):
		(n as Node).queue_free()
	_blocks.erase(k)


func _land() -> void:
	var r := _root_node()
	if r == null:
		return
	var until := Time.get_ticks_usec() + LAND_USEC
	while not _new_keys.is_empty() and Time.get_ticks_usec() < until:
		_land_one(r, _new_keys.pop_back())
	if _new_keys.is_empty():
		_ready_now()


func _land_one(r: Node3D, k: Vector3i) -> void:
	if _blocks.has(k):
		_free_block(k)
	var blk: Dictionary = _new[k]
	var n := Node3D.new()
	n.name = "%s_%d_%d" % ["Near" if k.z == 0 else "Far", k.x, k.y]
	n.position = blk["at"]
	var mats := materials()
	if k.z == 0:
		var mm: Dictionary = blk["mm"]
		for key: String in mm:
			var m := MultiMesh.new()
			m.transform_format = MultiMesh.TRANSFORM_3D
			m.use_custom_data = true
			m.mesh = _meshes[key]
			m.custom_aabb = blk["box"]
			var buf: PackedFloat32Array = mm[key]
			m.instance_count = buf.size() / 16
			m.buffer = buf
			var i := MultiMeshInstance3D.new()
			i.multimesh = m
			i.material_override = mats["tower"]
			i.visibility_range_end = NEAR_END_M
			n.add_child(i)
	else:
		for w: String in ["steel", "wood", "wire"]:
			if blk[w] == null:
				continue
			var i := MeshInstance3D.new()
			i.name = w.capitalize()
			i.mesh = blk[w]
			i.material_override = mats[w]
			i.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			i.visibility_range_end = 11000.0 if w == "wire" else 20000.0
			n.add_child(i)
	r.add_child(n)
	_blocks[k] = {"hash": blk["hash"], "node": n}
	stats["rebuilt"] = int(stats["rebuilt"]) + 1


func _ready_now() -> void:
	_rubbish.append(_new)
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
	_bodies = []
	return root


## A few round bodies kept at the tower legs nearest the player.
func _place_bodies() -> void:
	var main := _loader.get("_main") as Node if _loader != null else null
	var pl := main.get_node_or_null("Player") as Node3D if main != null else null
	if pl == null or not pl.is_inside_tree() or root == null or not is_instance_valid(root):
		return
	var c := pl.global_position
	var near := []
	var mid := _cell(Vector2(c.x, c.z), LEG_CELL_M)
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			for f: Vector3 in _legs.get(mid + Vector2i(dx, dz), PackedVector3Array()):
				var d := Vector2(f.x - c.x, f.z - c.z).length()
				if d < BODY_NEAR_M:
					near.append([d, f])
	near.sort()
	while _bodies.size() < mini(BODY_COUNT, near.size()):
		var b := StaticBody3D.new()
		b.name = "TowerBody%d" % _bodies.size()
		var s := CollisionShape3D.new()
		var cy := CylinderShape3D.new()
		cy.radius = 0.28
		cy.height = 6.0
		s.shape = cy
		b.add_child(s)
		root.add_child(b)
		_bodies.append(b)
	for j in _bodies.size():
		var to: Vector3 = (near[j][1] as Vector3) + Vector3(0, 2.6, 0) if j < near.size() else Vector3(0, -5000, 0)
		if is_instance_valid(_bodies[j]) and not _bodies[j].global_position.is_equal_approx(to):
			_bodies[j].global_position = to
