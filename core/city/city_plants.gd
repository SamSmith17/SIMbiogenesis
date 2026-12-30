class_name CityPlants
extends Node

## Plants, boulders and logs beside streets (F-058). A street tile that lands or
## leaves changes the ground under whatever grows there. Rebuilding every plant for
## it would hold the game up, so each one is moved by the change itself: `note` keeps
## a tile's heights before and after, and this node walks the plant batches a little
## a frame. A batch built meanwhile already stands on the new ground: `node_added`
## stamps it with the changes it does not need.
##
## A plant whose foot is on the paved part of a street is shrunk to nothing where it
## stands and comes back when the street goes. The records are never touched.
## Look only.

const NODE_NAME := "Plants"
const ROOTS := ["Vegetation", "AutoVegetation", "Deadwood"]
const HEROES := "HeroTrees"
const BUDGET_US := 1000
## While tiles are still landing the plants are gone over this often (s).
const PASS_EVERY_S := 1.0
## A hidden plant's size. Never 0: the shaders divide by an instance's scale.
const TINY := 0.001
const SPAN := float(TerrainEditTiles.TILE_CELLS) * TerrainEditTiles.CELL_M
## A junction's plate reaches over the corners of the sidewalks.
const PLATE_EDGE_M := 1.5

const M_SEQ := "city_seq"
const M_ROADS := "city_roads"
const M_HID := "city_hidden"
const M_GY := "hero_gy"

var _loader: Node = null
var _streets: CityStreets = null
var _by_tile := {}      # tile -> [[number, heights before, heights after], ...]
var _seq := 0
var _mask: RoadMask = null
var _roads_rev := 0
var _dirty := false
var _pass_at := 0.0
var _pass_seq := 0
var _queue: Array = []
var _next := 0
var _gather: Array = []
var _fresh: Array = []
var _cur: Dictionary = {}
var _heroes_moved := false


## The paved part of the drawn streets: strips and junction plates by tile.
class RoadMask extends RefCounted:
	var quads: Array = []
	var polys: Array = []
	var _strips := {}
	var _plates := {}
	var _near := {}

	## `q` / `p`: StreetRibbon's quads and polys (or a saved ribbon's).
	static func make(q: Array, p: Array) -> RoadMask:
		var m := RoadMask.new()
		m.quads = q
		m.polys = p
		return m

	## `strips` / `plates`: which of them reach a tile (StreetGrader.tq / tp).
	func index(strips: Dictionary, plates: Dictionary) -> RoadMask:
		_strips = strips
		_plates = plates
		return self

	static func paved(q: Array) -> float:
		return float(q[15]) if q.size() > 15 else float(q[6])

	## What can cover a spot of this tile, worked out the first time it is asked for.
	func near(key: Vector2i) -> Array:
		if _near.has(key):
			return _near[key]
		var box := Rect2(Vector2(key) * SPAN, Vector2(SPAN, SPAN))
		var out: Array = []
		for qi: int in _strips.get(key, PackedInt32Array()):
			var q: Array = quads[qi]
			var w := paved(q)
			if Rect2(q[0], Vector2.ZERO).expand(q[1]).grow(w).intersects(box):
				out.append([q[0], (q[1] as Vector2) - (q[0] as Vector2), w])
		for pi: int in _plates.get(key, PackedInt32Array()):
			for ring: PackedVector2Array in Geometry2D.offset_polygon(polys[pi][0], -PLATE_EDGE_M):
				out.append([ring])
		_near[key] = out
		return out

	func covers(p: Vector2) -> bool:
		for it: Array in near(CityPlants.tile_of(p.x, p.y)):
			if it.size() == 1:
				if Geometry2D.is_point_in_polygon(p, it[0]):
					return true
				continue
			var d: Vector2 = it[1]
			var l2 := d.length_squared()
			if l2 < 1e-6:
				continue
			var r := p - (it[0] as Vector2)
			var t := r.dot(d) / l2
			if t >= 0.0 and t <= 1.0 and absf(r.cross(d)) <= float(it[2]) * sqrt(l2):
				return true
		return false


static func tile_of(x: float, z: float) -> Vector2i:
	return Vector2i(floori(x / SPAN), floori(z / SPAN))


## How far the ground at a spot has moved in a tile's changes numbered over `after`, up to `upto`.
static func shift_at(changes: Dictionary, x: float, z: float, after: int, upto: int) -> float:
	var key := tile_of(x, z)
	if not changes.has(key):
		return 0.0
	var gx := x / TerrainEditTiles.CELL_M - key.x * TerrainEditTiles.TILE_CELLS
	var gz := z / TerrainEditTiles.CELL_M - key.y * TerrainEditTiles.TILE_CELLS
	var i := clampi(floori(gx), 0, TerrainEditTiles.TILE_CELLS - 1)
	var j := clampi(floori(gz), 0, TerrainEditTiles.TILE_CELLS - 1)
	var out := 0.0
	for c: Array in changes[key]:
		if int(c[0]) > after and int(c[0]) <= upto:
			out += _sample(c[2], i, j, gx - i, gz - j) - _sample(c[1], i, j, gx - i, gz - j)
	return out


## A boulder or a stump stands on the LOWEST ground under its foot (VegDeadwood), so it moves
## by the change of that. `ground` = the ground now at the foot's points, `since` = how far it
## has moved since the thing was last seated, `ahead` = the part of that it is not to follow yet.
static func low_shift(ground: PackedFloat64Array, since: PackedFloat64Array, ahead: PackedFloat64Array) -> float:
	var was := INF
	var to := INF
	for i in ground.size():
		was = minf(was, ground[i] - since[i])
		to = minf(to, ground[i] - ahead[i])
	return to - was


## `low_shift` for a thing at (x, z) whose foot reaches `r`.
func _foot_shift(x: float, z: float, r: float, from: int, upto: int) -> float:
	var g := PackedFloat64Array()
	var since := PackedFloat64Array()
	var ahead := PackedFloat64Array()
	var any := false
	for o: Vector2 in [Vector2.ZERO, Vector2(r, 0.0), Vector2(-r, 0.0), Vector2(0.0, r), Vector2(0.0, -r)]:
		var d := shift_at(_by_tile, x + o.x, z + o.y, from, _seq)
		any = any or d != 0.0
		since.append(d)
		ahead.append(shift_at(_by_tile, x + o.x, z + o.y, upto, _seq))
	if not any:
		return 0.0
	for o: Vector2 in [Vector2.ZERO, Vector2(r, 0.0), Vector2(-r, 0.0), Vector2(0.0, r), Vector2(0.0, -r)]:
		g.append(float(_loader.call("ground_height_at", x + o.x, z + o.y)))
	return low_shift(g, since, ahead)


static func _sample(a: PackedFloat32Array, i: int, j: int, fx: float, fz: float) -> float:
	if a.is_empty():
		return 0.0
	var e := TerrainEditTiles.TILE_CELLS + 1
	var k := j * e + i
	return lerpf(lerpf(a[k], a[k + 1], fx), lerpf(a[k + e], a[k + e + 1], fx), fz)


## A log lies along the ground: between the ground under its two ends (`y0`, `y1`), or on
## the middle where that stands higher (`ym`), as VegDeadwood.log_transform laid it.
static func lay_log(t: Transform3D, y0: float, y1: float, ym: float) -> Transform3D:
	var radius := t.basis.y.length()
	var flat := Vector3(t.basis.x.x, 0.0, t.basis.x.z)
	var length := t.basis.x.length()
	if flat.length_squared() < 1e-8:
		return t
	var axis := Vector3(flat.x, y1 - y0, flat.z).normalized() * length
	var side := axis.cross(Vector3.UP).normalized() * radius
	return Transform3D(Basis(axis, side.cross(axis).normalized() * radius, side),
		Vector3(t.origin.x, maxf((y0 + y1) * 0.5, ym - radius * 0.3) + radius * 0.8, t.origin.z))


static func shrunk(t: Transform3D) -> Transform3D:
	return Transform3D(Basis(t.basis.x * TINY, t.basis.y * TINY, t.basis.z * TINY), t.origin)


func setup(loader: Node, streets: CityStreets) -> void:
	_loader = loader
	_streets = streets


func _enter_tree() -> void:
	get_tree().node_added.connect(_on_node)


func _exit_tree() -> void:
	get_tree().node_added.disconnect(_on_node)


## A street tile is about to change from `before` to `after` (TerrainEditTiles
## replaces a tile's array, it never writes into these).
func note(key: Vector2i, before: PackedFloat32Array, after: PackedFloat32Array) -> void:
	if before.is_empty() and after.is_empty():
		return
	_seq += 1
	if not _by_tile.has(key):
		_by_tile[key] = []
	(_by_tile[key] as Array).append([_seq, before, after])
	_wake()


## The streets stand (their grader), or are gone (null).
func roads_moved(g: StreetGrader) -> void:
	_mask = RoadMask.make(g.quads, g.polys).index(g.tq, g.tp) if g != null else null
	_roads_rev += 1
	_wake()


func _wake() -> void:
	_dirty = true
	set_process(true)


func is_settled() -> bool:
	return not _dirty and _gather.is_empty() and _cur.is_empty() and _next >= _queue.size() and _fresh.is_empty()


func _on_node(n: Node) -> void:
	if n is MultiMeshInstance3D:
		if str(n.get_parent().name) in ROOTS:
			n.set_meta(M_SEQ, _seq)
			_fresh.append(n)
			set_process(true)
	elif n is Node3D and str(n.get_parent().name) == HEROES:
		_fresh.append(n)
		set_process(true)


func _process(_delta: float) -> void:
	PerfSpan.begin("city_plants")
	_streets._timed("plants", _step)
	PerfSpan.end("city_plants")


func _step() -> void:
	if not _gather.is_empty():    # thousands of batches: a frame of its own for each root
		_queue.append_array(_under(str(_gather.pop_back())))
		return
	var end := Time.get_ticks_usec() + BUDGET_US
	while Time.get_ticks_usec() < end:
		if not _cur.is_empty():
			_work(end)
			continue
		if _next < _queue.size():
			var n: Variant = _queue[_next]
			_next += 1
			if is_instance_valid(n) and not (n as Node).is_queued_for_deletion():
				_take(n)
			continue
		if not _fresh.is_empty():
			_queue = _fresh
			_fresh = []
			_next = 0
			continue
		_queue = []
		_next = 0
		if _dirty:
			var now := float(Time.get_ticks_msec()) / 1000.0
			if _streets.state == "landing" and now < _pass_at + PASS_EVERY_S:
				return
			_pass_at = now
			_dirty = false
			_pass_seq = _seq
			_gather = ROOTS.duplicate()
			return
		if _pass_seq == _seq:
			_by_tile.clear()     # every batch has had them
		if _heroes_moved:
			_heroes_moved = false
			_loader.call("sync_hero_ground")
		set_process(false)
		return


## How many plants a street hides now.
func hidden_count() -> int:
	var out := 0
	for n: Node in _all():
		if n.has_meta(M_HID):
			out += (n.get_meta(M_HID) as Dictionary).size() if n is MultiMeshInstance3D else 1
	return out


func _all() -> Array:
	var out: Array = []
	for r: String in ROOTS:
		out.append_array(_under(r))
	return out


func _under(r: String) -> Array:
	var out: Array = []
	var terrain: Node = _loader.call("city_plant_terrain")
	var root := terrain.get_node_or_null(r) if terrain != null else null
	if root == null:
		return out
	for c in root.get_children():
		if c is MultiMeshInstance3D:
			out.append(c)
		elif str(c.name) == HEROES:
			out.append_array(c.get_children())
	return out


## Take up a batch, or pass it by when nothing near it changed.
func _take(n: Node3D) -> void:
	if not n is MultiMeshInstance3D:
		_hero(n)
		return
	var mm := (n as MultiMeshInstance3D).multimesh
	if mm == null or mm.instance_count == 0:
		return
	var from := int(n.get_meta(M_SEQ, 0))
	var bb := mm.get_aabb()
	var k0 := tile_of(bb.position.x, bb.position.z)
	var k1 := tile_of(bb.end.x, bb.end.z)
	var move := false
	var roads := false
	var recheck := int(n.get_meta(M_ROADS, 0)) != _roads_rev
	var hid: Dictionary = n.get_meta(M_HID) if n.has_meta(M_HID) else {}
	for kx in range(k0.x, k1.x + 1):
		for kz in range(k0.y, k1.y + 1):
			var key := Vector2i(kx, kz)
			if not move and _by_tile.has(key):
				move = int((_by_tile[key] as Array).back()[0]) > from
			if recheck and not roads and _mask != null:
				roads = not _mask.near(key).is_empty()
	if not move and not roads and not (recheck and not hid.is_empty()):
		n.set_meta(M_SEQ, _seq)
		n.set_meta(M_ROADS, _roads_rev)
		return
	var foot := 0.0
	if str(n.name).begins_with("Rocks_"):
		foot = 0.6
	elif str(n.name).begins_with("Stumps_"):
		foot = mm.mesh.get_aabb().size.x * 0.35
	_cur = {"n": n, "mm": mm, "foot": foot, "i": 0, "from": from, "to": _seq, "move": move, "check": recheck,
		"mask": _mask, "rev": _roads_rev, "hid": hid, "log": str(n.name).begins_with("Logs_")}


func _work(end: int) -> void:
	var n: Variant = _cur["n"]
	if not is_instance_valid(n) or (n as Node).is_queued_for_deletion():
		_cur = {}
		return
	var mm: MultiMesh = _cur["mm"]
	var i := int(_cur["i"])
	var count := mm.instance_count
	var from := int(_cur["from"])
	var upto := int(_cur["to"])
	var move := bool(_cur["move"])
	var check := bool(_cur["check"])
	var mask: RoadMask = _cur["mask"]
	var hid: Dictionary = _cur["hid"]
	var is_log := bool(_cur["log"])
	while i < count:
		var was := hid.has(i)
		var t: Transform3D = hid[i] if was else mm.get_instance_transform(i)
		var o := t.origin
		var moved := false
		if move:
			if is_log:
				var h := Vector2(t.basis.x.x, t.basis.x.z).normalized() * t.basis.x.length() * 0.5
				if shift_at(_by_tile, o.x - h.x, o.z - h.y, from, upto) != 0.0 \
						or shift_at(_by_tile, o.x + h.x, o.z + h.y, from, upto) != 0.0 \
						or shift_at(_by_tile, o.x, o.z, from, upto) != 0.0:
					t = lay_log(t, _loader.call("ground_height_at", o.x - h.x, o.z - h.y),
						_loader.call("ground_height_at", o.x + h.x, o.z + h.y), _loader.call("ground_height_at", o.x, o.z))
					moved = true
			else:
				var foot := float(_cur["foot"])
				var d := shift_at(_by_tile, o.x, o.z, from, upto) if foot == 0.0 \
					else _foot_shift(o.x, o.z, foot * t.basis.y.length(), from, upto)
				if d != 0.0:
					t.origin.y += d
					moved = true
		var hide := was
		if check:
			hide = mask != null and mask.covers(Vector2(o.x, o.z))
		if moved or hide != was:
			mm.set_instance_transform(i, shrunk(t) if hide else t)
			if hide:
				hid[i] = t
			else:
				hid.erase(i)
		i += 1
		if i & 15 == 0 and Time.get_ticks_usec() >= end:
			break
	if i < count:
		_cur["i"] = i
		return
	(n as Node).set_meta(M_SEQ, upto)
	if check:
		(n as Node).set_meta(M_ROADS, _cur["rev"])
	if hid.is_empty():
		if (n as Node).has_meta(M_HID):
			(n as Node).remove_meta(M_HID)
	else:
		(n as Node).set_meta(M_HID, hid)
	_cur = {}


## A detailed tree is a scene of its own and says what ground it was stood on.
func _hero(n: Node3D) -> void:
	if not n.has_meta(M_GY):
		return
	var p := Vector2(n.position.x, n.position.z)
	var gy := float(_loader.call("ground_height_at", p.x, p.y))
	var dy := gy - float(n.get_meta(M_GY))
	if absf(dy) > 0.001:
		n.position.y += dy
		n.set_meta(M_GY, gy)
		_heroes_moved = true
	var hide := _mask != null and _mask.covers(p)
	if hide != n.has_meta(M_HID):
		n.visible = not hide
		if hide:
			n.set_meta(M_HID, true)
		else:
			n.remove_meta(M_HID)
