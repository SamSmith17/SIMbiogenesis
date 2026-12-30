class_name CityStreets
extends Node

## The mapped streets in the world (F-058 phase 3a), a CityRuntime child
## (`CityRuntime.streets()`). Grades the ground to every drawn street inside the
## world's reach and draws the street surfaces, all of the heavy work on worker
## threads:
##   1. one task: the network, its heights, the ribbons and the tile plan
##      (or the saved copy of all of that, when nothing it reads has changed);
##   2. a group: each tile's city deltas, and what the tile composes to;
##   3. a group: each tile's mesh and collider, built as the HeightField would;
##   4. the main thread hands tiles over a few a frame, then the street blocks,
##      then sinks the broad ground on a worker (D5).
## A player edit or a re-carved channel beside a street grades only the tiles it
## touched, 0.5 s after the stroke. Nothing in the simulation reads this (D11).

signal changed

const NODE_NAME := "Streets"
const ROOT_NAME := "CityStreets"
## The reach is the largest square, up to this half size, whose streets stand on
## at most MAX_TILES graded tiles (D9). The graphics tier may ask for fewer
## (`RenderProfile.city_profile` max_tiles: each tile is about 0.45 MB).
const MAX_REACH_M := 3000.0
const MAX_TILES := 900
## Tiles stand this many broad-ground cells round a street: the broad ground's
## samples within a cell of a street are then all sunk under tiles.
const GUARD_CELLS := 1.6
## Main-thread hand-over per frame.
const LAND_BUDGET_MS := 3.0
const LAND_MAX := 2
const BLOCKS_PER_FRAME := 1
const REGRADE_DELAY_S := 0.5
## 2: the ribbon carries what the street shader paints from (phase 3b).
const CACHE_VERSION := 13
## The longest one step may spend copying tiles for the broad ground's sink.
const SINK_SLICE_USEC := 1000
const CACHE_DIR := "user://terrain_cache/city_tiles"

## off | waiting | solving | grading | building | landing | ready | failed
var state := "off"
var stats := {}
var reach_m := 0.0

var _runtime: Node = null
var _loader: Node = null
var _want := false
var _want_at := 0.0
var _stale := false
var _job: Dictionary = {}
var _task := -1
var _group := -1
var _phase := ""
var _keys: Array = []          # graded keys, nearest first
var _res: Array = []           # per key {delta, drop, src}
var _md: Array = []            # per key mesh data
var _land_next := 0
var _remove: Array = []        # keys to clear from the layer
var _blocks: Dictionary = {}
var _block_keys: Array = []
var _have := {}                # keys the city layer holds from us
var _drops := {}               # key -> drop (only for landed tiles)
var _grader: StreetGrader = null
var _culverts := {}
var _decks_sig := 0
var _decks: Array = []
var _changed_keys: Array = []
var _hash := ""
var _fresh := true
var _full := true   # a whole solve (false: a re-grade of edited tiles)
var _sink_task := -1
var _sink_job: Dictionary = {}
var _sink_wanted := false
var _regrade := {}
var _regrade_at := 0.0
var _root: Node3D = null
var _mat: ShaderMaterial = null
var _t0 := 0


var _commit_keys: Array = []
var _tidy_wanted := false
var _hash_wanted := false
var _commit_fresh := false
var _commit_part := 0
## Phase 3b: the shoulders handed to the grass ({chunk: [{kind, poly}]}), and the look pushed to the shader.
var _covers := {}
var _covers_wanted := false
var _covers_sig := ""
var _look := StreetLookDriver.new()
var _look_timer: Timer = null


func setup(runtime: Node, loader: Node) -> void:
	_runtime = runtime
	_loader = loader


func _ready() -> void:
	set_process(false)
	_look_timer = Timer.new()
	_look_timer.wait_time = StreetLookDriver.TICK_S
	_look_timer.timeout.connect(func() -> void: _timed("look", _look_step))
	add_child(_look_timer)
	_look_timer.start()


## The shader's inputs that follow the clock and the weather (wet, snow, the
## paint's colour, the photo's tint): pushed only when one of them moved.
func _look_step() -> void:
	if state == "ready" and _mat != null:
		_look.push(_mat, _loader, _job_free_quads())
		CityDecks.set_look(_look.state())


func _job_free_quads() -> Array:
	return _grader.quads if _grader != null else []


## The look's state, for checks: {wet, pool, snow, depth, yellow, dust, tint_paved, tint_dirt, plain, pushes}.
func look_state() -> Dictionary:
	return _look.state()


## Checks only: `{"wet": 1.0, "pool": 0.6, "snow": 1.0, "depth": 0.3, "plain": true}` holds those
## values whatever the weather says; {} hands them back.
func set_look_override(o: Dictionary) -> void:
	_look.override = o
	if _mat != null:
		_look.push(_mat, _loader, _job_free_quads())
		CityDecks.set_look(_look.state())


## The dusty shoulders of the streets, for the grass runtime ({chunk key: [{kind, poly}]}).
func covers() -> Dictionary:
	return _covers


func _exit_tree() -> void:
	for id in [_task, _sink_task]:
		if id >= 0:
			WorkerThreadPool.wait_for_task_completion(id)
	_look.finish()
	if _group >= 0:
		WorkerThreadPool.wait_for_group_task_completion(_group)
	_task = -1
	_sink_task = -1
	_group = -1


func _now() -> float:
	return float(Time.get_ticks_msec()) / 1000.0


## Grade and draw the streets again (roads or switches changed, the map loaded).
func request() -> void:
	_want = true
	_want_at = _now() + 0.1
	if _busy():
		_stale = true
	if state == "off" or state == "ready" or state == "failed":
		state = "waiting"
	set_process(true)


## Take every street away (the switch went off).
func clear() -> void:
	_want = false
	_stale = _busy()
	_remove = _have.keys()
	_land_next = _keys.size()
	_keys = []
	_res = []
	_md = []
	_block_keys = []
	_blocks = {}
	_grader = null
	if _root != null and is_instance_valid(_root):
		_root.queue_free()
	_root = null
	if not _covers.is_empty():
		_covers = {}
		_covers_sig = ""
		_covers_wanted = true
	state = "off"
	if _runtime != null and _runtime.has_method("plants"):
		_runtime.call("plants").roads_moved(null)
	set_process(true)
	changed.emit()


func _busy() -> bool:
	return _task >= 0 or _group >= 0


## The drop under the drawn tile mesh (D5), for the HeightField.
func drop_for(key: Vector2i) -> PackedFloat32Array:
	return _drops.get(key, PackedFloat32Array())


## Tiles the city layer holds from the streets.
func tile_count() -> int:
	return _have.size()


func is_ready() -> bool:
	return state == "ready"


## Ready, taken in everywhere, and the broad ground sunk under the tiles.
func is_settled() -> bool:
	return state in ["ready", "off"] and not _busy() and _commit_keys.is_empty() and _sink_task < 0 \
		and not _sink_wanted and _remove.is_empty() and _block_keys.is_empty() and not _tidy_wanted and not _hash_wanted \
		and _regrade.is_empty()


## Edits or carved channels changed the ground on `keys` (TerrainLoader's
## composition): the street tiles there are graded again shortly.
func ground_changed(keys: Array) -> void:
	if state == "off" or state == "waiting":
		return
	var any := false
	for k: Variant in keys:
		# While the streets are being worked out nobody knows yet which tiles they
		# take: keep them all, _start_regrade sorts them.
		if state != "ready" or _have.has(k):
			_regrade[k] = true
			any = true
	if any:
		_regrade_at = _now() + REGRADE_DELAY_S
		set_process(true)


## The longest main-thread time each step took (ms), for checks.
func _timed(what: String, fn: Callable) -> void:
	var t := Time.get_ticks_usec()
	fn.call()
	var ms := float(Time.get_ticks_usec() - t) / 1000.0
	var k := "worst_" + what
	stats[k] = snappedf(maxf(float(stats.get(k, 0.0)), ms), 0.01)
	if ms > 3.0:
		var o := "over3_" + what
		stats[o] = int(stats.get(o, 0)) + 1


func _process(_delta: float) -> void:
	PerfSpan.begin("city_streets")
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_timed("after_task", _after_task)
	if _group >= 0 and WorkerThreadPool.is_group_task_completed(_group):
		WorkerThreadPool.wait_for_group_task_completion(_group)
		_group = -1
		_timed("after_group", _after_group)
	if not _busy() and _want and _now() >= _want_at:
		_timed("start", _start)
	if not _busy():
		_land()
	if not _commit_keys.is_empty():
		_timed("commit_%d" % _commit_part, _commit_step)
	elif _tidy_wanted:
		_timed("tidy", _tidy_blocks)
	elif _hash_wanted:
		_timed("save_hash", _save_hash)
	elif _covers_wanted:
		_timed("covers", _hand_covers)
	_timed("sink", _sink_step)
	if not _busy() and not _regrade.is_empty() and _now() >= _regrade_at and state == "ready":
		_timed("regrade", _start_regrade)
	if not _busy() and not _want and _remove.is_empty() and _land_next >= _keys.size() \
			and _block_keys.is_empty() and _sink_task < 0 and not _sink_wanted and _regrade.is_empty() \
			and _commit_keys.is_empty() and not _tidy_wanted and not _hash_wanted and not _covers_wanted:
		set_process(false)
	PerfSpan.end("city_streets")


# --- 1: the network -----------------------------------------------------------------------------------------------

func _start() -> void:
	var inp: Dictionary = _loader.call("city_streets_inputs") if _loader != null else {}
	if inp.is_empty():
		_want_at = _now() + 1.0   # the terrain or the roads are not in yet
		return
	_want = false
	_stale = false
	_regrade = {}   # this solve reads the ground as it is now
	_t0 = Time.get_ticks_usec()
	_job = inp
	_job["cache_path"] = _cache_path()
	_job["guard"] = GUARD_CELLS * float(inp["detail_half"]) * 2.0 / 255.0
	_job["max_tiles"] = max_tiles_for(_quality())
	_job["look"] = _look_inputs()
	_job["under"] = _under_inputs()
	_job["streams"] = _loader.call("city_stream_lines") if _loader.has_method("city_stream_lines") else []
	_job["out"] = {}
	_full = true
	state = "solving"
	_phase = "net"
	_task = WorkerThreadPool.add_task(_solve.bind(_job), false, "city streets")
	changed.emit()


## What the paint needs beyond the roads: the mapped stop signs, signals and
## crossings (the streets pack's own table, read on the worker and not copied),
## the map's shift, and which side traffic keeps to.
func _look_inputs() -> Dictionary:
	var nodes := {}
	if _runtime != null:
		var packs: Variant = _runtime.get("packs")
		if packs is Dictionary and (packs as Dictionary).get(CityOsmParse.STREETS) is Dictionary:
			var j: Variant = ((packs as Dictionary)[CityOsmParse.STREETS] as Dictionary).get("junctions")
			if j is Dictionary:
				nodes = j
	var lat := float(_loader.get("_lat")) if _loader != null else 0.0
	var lon := float(_loader.get("_lon")) if _loader != null else 0.0
	var east := float(_loader.get("_osm_offset_east_m")) if _loader != null and _loader.get("_osm_offset_east_m") != null else 0.0
	var north := float(_loader.get("_osm_offset_north_m")) if _loader != null and _loader.get("_osm_offset_north_m") != null else 0.0
	return {"nodes": nodes, "offset": Vector2(east, -north), "left": RoadRules.drives_left(lat, lon)}


## What a bridge may cross besides streets: mapped water, and the railways of the
## streets pack (whole ways; none in a tunnel or on a bridge of its own).
func _under_inputs() -> Array:
	var out: Array = []
	if _loader == null:
		return out
	for w: Dictionary in _loader.call("city_water_outlines") if _loader.has_method("city_water_outlines") else []:
		w["kind"] = "water"
		out.append(w)
	var packs: Variant = _runtime.get("packs") if _runtime != null else null
	if packs is Dictionary and (packs as Dictionary).get(CityOsmParse.STREETS) is Dictionary:
		var shift: Vector2 = (_job["look"] as Dictionary).get("offset", Vector2.ZERO)
		for w: Dictionary in ((packs as Dictionary)[CityOsmParse.STREETS] as Dictionary).get("rail", []):
			var t: Dictionary = w.get("tags", {})
			if not str(t.get("tunnel", "no")) in ["no", ""] or not str(t.get("bridge", "no")) in ["no", ""]:
				continue
			var pts := PackedVector2Array()
			for q: Vector2 in w["points"]:
				pts.append(q + shift)
			out.append({"kind": "rail", "pts": pts})
	return out


## Names the look's inputs for the saved copy's hash.
static func look_sig(look: Dictionary) -> String:
	var nodes: Dictionary = look.get("nodes", {})
	return str(hash([hash(nodes.get("xy", PackedVector2Array())), hash(nodes.get("tags", {})),
		(look.get("offset", Vector2.ZERO) as Vector2).snapped(Vector2(0.01, 0.01)), bool(look.get("left", false))]))


func _hand_covers() -> void:
	_covers_wanted = false
	if _loader != null and _loader.has_method("on_street_covers_changed"):
		_loader.call("on_street_covers_changed")


func _cache_path() -> String:
	var lat := float(_loader.get("_lat")) if _loader != null else 0.0
	var lon := float(_loader.get("_lon")) if _loader != null else 0.0
	return "%s/ct_v%d_%s_%s.bin" % [CACHE_DIR, CACHE_VERSION, CoordToken.token(lat), CoordToken.token(lon)]


## Worker: the network, its heights, the ribbons and the plan, or the saved copy.
static func _solve(job: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var out: Dictionary = job["out"]
	var roads: Array = job["roads"]
	var centre: Vector2 = job["centre"]
	var sampler: WaterGroundSampler = job["sampler"]
	var look: Dictionary = job.get("look", {})
	var h := inputs_hash(roads, centre, sampler, job["edit"], job["channel"], int(job.get("max_tiles", MAX_TILES)),
		look_sig(look) + str(hash([job.get("under", []), job.get("streams", [])])))
	out["hash"] = h
	var ground := StreetGround.make(sampler, job["edit"], job["channel"])
	var saved := read_cache(str(job["cache_path"]), h)
	if not saved.is_empty():
		out["cached"] = true
		out["reach"] = float(saved["reach"])
		out["quads"] = saved["quads"]
		out["polys"] = saved["polys"]
		out["blocks"] = saved["blocks"]
		out["stats"] = saved["stats"]
		out["grader"] = StreetGrader.make_from(ground, saved["quads"], saved["polys"], float(job["guard"]), centre)
		out["decks"] = saved["decks"]
		out["culverts"] = saved["culverts"]
		out["decks_sig"] = hash([h, (saved["decks"] as Array).size()])
		(out["grader"] as StreetGrader).set_decks(saved["decks"], centre)
		out["deltas"] = saved["deltas"]
		out["drops"] = saved["drops"]
		out["covers"] = saved.get("covers", {})
		out["solve_ms"] = StreetNet._ms(t0)
		return
	var reach := StreetNet.reach_for(roads, centre, MAX_REACH_M, int(job.get("max_tiles", MAX_TILES)))
	var cover := StreetRules.cover_grid(job["buildings"])
	var net := StreetNet.build(roads, centre, reach, cover)
	DeckProfile.mark(net, job.get("under", []))
	StreetProfile.run(net, ground)
	var decks := DeckProfile.run(net, ground, job.get("under", []))
	var marks := StreetLook.marks_for(net, look.get("nodes", {}), look.get("offset", Vector2.ZERO), bool(look.get("left", false)))
	var ribbon := StreetRibbon.build(net, marks)
	var grader := StreetGrader.make(ground, ribbon, float(job["guard"]), centre)
	grader.set_decks(decks, centre)
	var st := net.stats.duplicate()
	st.merge(ribbon.stats, true)
	var feet := SmallBridges.footbridges(roads, centre, reach, net, grader.finished(), job.get("under", []), st)
	if not feet.is_empty():
		decks.append_array(feet)
		grader.made = {}
		grader.set_decks(decks, centre)
	st.merge(DeckBuilder.build(net, decks, ground, job.get("under", []), grader.finished()), true)
	out["decks"] = decks
	out["culverts"] = SmallBridges.culvert_mesh(SmallBridges.culverts(net, ground, job.get("streams", []), st))
	out["decks_sig"] = hash([h, decks.size()])
	st["chains"] = net.chains.size()
	st["junctions"] = net.clusters.size()
	var n_marks := 0
	for k: Variant in marks:
		n_marks += (marks[k] as Array).size()
	st["marks"] = n_marks
	out["covers"] = StreetCovers.build(net)
	st["shoulders"] = StreetCovers.count(out["covers"])
	out["cached"] = false
	out["reach"] = reach
	out["quads"] = ribbon.quads
	out["polys"] = ribbon.polys
	out["blocks"] = ribbon.blocks
	out["stats"] = st
	out["grader"] = grader
	out["solve_ms"] = StreetNet._ms(t0)


## Everything the graded tiles depend on.
static func inputs_hash(roads: Array, centre: Vector2, sampler: WaterGroundSampler, edit: TerrainEditTiles,
		channel: TerrainEditTiles, max_tiles: int = MAX_TILES, look: String = "") -> String:
	var parts := PackedStringArray([str(StreetRules.VERSION), str(CACHE_VERSION), look, str(centre.snapped(Vector2(0.01, 0.01))),
		str(hash(roads)), str(hash(sampler.detail)), str(hash(sampler.coarse)), str(sampler.detail_extent_m),
		str(sampler.center_elev), str(MAX_REACH_M), str(max_tiles)])
	for t: TerrainEditTiles in [edit, channel]:
		var ks := t.active_tiles()
		ks.sort()
		var hs := PackedInt64Array()
		for k: Vector2i in ks:
			hs.append(hash(k))
			hs.append(hash(t.tile_data(k)))
		parts.append(str(hash(hs)))
	return str(hash(parts))


static func read_cache(path: String, h: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() < 8:
		return {}
	var n := f.get_32()
	var comp := f.get_buffer(f.get_length() - 4)
	f.close()
	var raw := comp.decompress(n, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != n:
		return {}
	var d: Variant = bytes_to_var(raw)
	if not (d is Dictionary) or str((d as Dictionary).get("hash", "")) != h:
		return {}
	return d


static func write_cache(path: String, d: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var raw := var_to_bytes(d)
	var comp := raw.compress(FileAccess.COMPRESSION_ZSTD)
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_32(raw.size())
	f.store_buffer(comp)
	f.close()
	DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))


func _after_task() -> void:
	if _stale:
		_want = true
		_want_at = _now()
		return
	var out: Dictionary = _job["out"]
	if _phase == "net":
		_grader = out["grader"]
		reach_m = float(out["reach"])
		stats = out["stats"]
		stats["solve_ms"] = out["solve_ms"]
		stats["cached"] = out["cached"]
		_hash = str(out["hash"])
		_blocks = out["blocks"]
		_decks = out["decks"]
		_culverts = out["culverts"]
		_decks_sig = int(out["decks_sig"])
		var cv: Dictionary = out.get("covers", {})
		if _covers_sig != _hash:
			_covers_wanted = true
		_covers_sig = _hash
		_covers = cv
		_look.reset(_cache_path() + ".tint")
		var keys: Array = _grader.keys
		_keys = keys.duplicate()
		_res = []
		_res.resize(_keys.size())
		_md = []
		_md.resize(_keys.size())
		_land_next = 0
		state = "grading"
		_phase = "grade"
		if bool(out["cached"]):
			var deltas: Dictionary = out["deltas"]
			var drops: Dictionary = out["drops"]
			_job["deltas"] = deltas
			_job["drops"] = drops
		_job["keys"] = _keys
		_job["res"] = _res
		_group = WorkerThreadPool.add_group_task(_grade_tile.bind(_job, _grader), _keys.size(), _threads(), false,
			"city street tiles")
	changed.emit()


static func _threads() -> int:
	return clampi(OS.get_processor_count() / 4, 2, 6)


# --- 2 and 3: tiles -----------------------------------------------------------------------------------------------

## Worker: one tile's city deltas (graded, or from the saved copy) and what it composes to.
static func _grade_tile(i: int, job: Dictionary, grader: StreetGrader) -> void:
	var key: Vector2i = job["keys"][i]
	var delta: PackedFloat32Array
	var drop: PackedFloat32Array
	var clash := 0
	if job.has("deltas") and (job["deltas"] as Dictionary).has(key):
		delta = job["deltas"][key]
		drop = (job["drops"] as Dictionary).get(key, PackedFloat32Array())
	else:
		var t := grader.tile(key)
		delta = t["delta"]
		drop = t["drop"]
		clash = int(t["clash"])
	var src := compose(key, delta, [job["channel"], job["edit"]], [job["structure"], job["terrace"]])
	(job["res"] as Array)[i] = {"delta": delta, "drop": drop, "src": src, "clash": clash}


## The composed tile, summed as TerrainEditTiles.compose_from sums it (the same
## order, so the same bits): channel, edit, city, structure, terrace.
static func compose(key: Vector2i, city: PackedFloat32Array, before: Array, after: Array) -> PackedFloat32Array:
	var sum := PackedFloat32Array()
	var any := false
	var layers: Array = []
	for t: TerrainEditTiles in before:
		layers.append(t.tile_data(key) if t != null else PackedFloat32Array())
	layers.append(city)
	for t: TerrainEditTiles in after:
		layers.append(t.tile_data(key) if t != null else PackedFloat32Array())
	for src: PackedFloat32Array in layers:
		if src.is_empty():
			continue
		if not any:
			sum = src.duplicate()
			any = true
		else:
			for j in sum.size():
				sum[j] += src[j]
	if not any:
		return sum
	for v in sum:
		if absf(v) > 1e-4:
			return sum
	return PackedFloat32Array()


func _after_group() -> void:
	if _stale:
		_want = true
		_want_at = _now()
		return
	if _phase == "grade":
		var clash := 0
		var composed := {}
		for i in _keys.size():
			var r: Dictionary = _res[i]
			clash += int(r["clash"])
			if not (r["src"] as PackedFloat32Array).is_empty():
				composed[_keys[i]] = r["src"]
		stats["clash"] = clash
		stats["tiles"] = _keys.size()
		stats["grade_ms"] = StreetNet._ms(_t0)
		_job["composed"] = composed
		_job["md"] = _md
		if _full:
			_phase = "mesh"
			state = "building"
			_group = WorkerThreadPool.add_group_task(_mesh_tile.bind(_job), _keys.size(), _threads(), false,
				"city street meshes")
		else:
			# A re-grade: the street tiles round these hold city deltas the worker
			# did not have, so the HeightField builds these meshes itself.
			_phase = "land"
			state = "landing"
			_fresh = true
	elif _phase == "mesh":
		stats["mesh_tiles_ms"] = StreetNet._ms(_t0)
		_phase = "land"
		state = "landing"
		if _full:
			var want := {}
			for k: Vector2i in _keys:
				want[k] = true
			for k: Vector2i in _have.keys():
				if not want.has(k):
					_remove.append(k)
		if _full:
			_block_keys = _blocks.keys()
			var c := (_job["centre"] as Vector2) / StreetRibbon.BLOCK_M
			_block_keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
				return Vector2(a).distance_squared_to(c) < Vector2(b).distance_squared_to(c))
			_fresh = str(_runtime.call("tiles_hash")) != _hash if _runtime != null else true
			if not bool(stats.get("cached", false)):
				_save_cache()
		else:
			_fresh = true
	changed.emit()


## Worker: a tile's mesh and collider, as the HeightField builds it.
static func _mesh_tile(i: int, job: Dictionary) -> void:
	var key: Vector2i = job["keys"][i]
	var r: Dictionary = job["res"][i]
	var src: PackedFloat32Array = r["src"]
	if src.is_empty():
		return
	var composed: Dictionary = job["composed"]
	var store := TerrainEditTiles.new()
	for oz in [-1, 0, 1]:
		for ox in [-1, 0, 1]:
			var k := key + Vector2i(ox, oz)
			if composed.has(k):
				store._tiles[k] = composed[k]
			else:
				var c := compose(k, PackedFloat32Array(), [job["channel"], job["edit"]], [job["structure"], job["terrace"]])
				if not c.is_empty():
					store._tiles[k] = c
	var sampler: WaterGroundSampler = job["sampler"]
	var uv: Vector2 = job["uv"]
	var md := TerrainHeightField.make_tile_data(store, key, Callable(sampler, "base_at"), uv.x, uv.y, r["drop"])
	# The upload too: add_surface_from_arrays on the main thread sometimes stalls
	# for 40 ms (a new block of video memory); the sink's worker does the same.
	md["mesh"] = TerrainBuilder.make_array_mesh(md["arrays"])
	(job["md"] as Array)[i] = md


func _save_cache() -> void:
	if _grader == null:
		return
	var deltas := {}
	var drops := {}
	for i in _keys.size():
		var r: Variant = _res[i]
		if r is Dictionary:
			deltas[_keys[i]] = r["delta"]
			if not (r["drop"] as PackedFloat32Array).is_empty():
				drops[_keys[i]] = r["drop"]
	var d := {"hash": _hash, "reach": reach_m, "quads": _grader.quads, "polys": _grader.polys, "blocks": _blocks,
		"stats": stats.duplicate(), "deltas": deltas, "drops": drops, "covers": _covers, "decks": _decks, "culverts": _culverts}
	var path := str(_job.get("cache_path", _cache_path()))
	WorkerThreadPool.add_task(write_cache.bind(path, d), false, "city street cache")


# --- 4: hand over -------------------------------------------------------------------------------------------------

func _land() -> void:
	if _loader == null:
		return
	var t0 := Time.get_ticks_usec()
	var items: Array = []
	while not _remove.is_empty() and items.size() < LAND_MAX * 4:
		var k: Vector2i = _remove.pop_back()
		items.append({"key": k, "delta": PackedFloat32Array()})
		_have.erase(k)
		_drops.erase(k)
		_changed_keys.append(k)
	while _land_next < _keys.size() and items.size() < LAND_MAX:
		var i := _land_next
		_land_next += 1
		var r: Dictionary = _res[i]
		var key: Vector2i = _keys[i]
		var it := {"key": key, "delta": r["delta"]}
		if _md[i] != null:
			it["md"] = _md[i]
			it["src"] = r["src"]
		_md[i] = null
		if (r["drop"] as PackedFloat32Array).is_empty():
			_drops.erase(key)
		else:
			_drops[key] = r["drop"]
		_have[key] = true
		_changed_keys.append(key)
		items.append(it)
	if not items.is_empty():
		_timed("land_tiles", func() -> void:
			stats["taken"] = int(stats.get("taken", 0)) + int(_loader.call("land_city_tiles", items)))
	if items.is_empty() or float(Time.get_ticks_usec() - t0) < LAND_BUDGET_MS * 1000.0:
		_timed("land_blocks", _land_blocks)
	if _land_next >= _keys.size() and _remove.is_empty() and _block_keys.is_empty() and state == "landing":
		_timed("finish", _finish)
	elif state == "off" and _remove.is_empty() and not _changed_keys.is_empty():
		_commit_keys = _changed_keys
		_commit_fresh = true
		_commit_part = 0
		_changed_keys = []


func _land_blocks() -> void:
	var n := 0
	while not _block_keys.is_empty() and n < BLOCKS_PER_FRAME:
		var key: Vector2i = _block_keys.pop_front()
		var arr: Array = _blocks[key]
		n += 1
		if (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).is_empty():
			continue
		var root := _street_root()
		if root == null:
			return
		var name := "B_%d_%d" % [key.x, key.y]
		var old := root.get_node_or_null(name)
		if old != null:
			old.name = name + "_old"
			old.queue_free()
		var mat := _material()
		var tb := Time.get_ticks_usec()
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var mi := MeshInstance3D.new()
		mi.name = name
		mi.mesh = am
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var draw := float(RenderProfile.city_profile(_quality()).get("draw_m", 1500.0))
		mi.visibility_range_end = draw
		mi.visibility_range_end_margin = draw * 0.1
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		root.add_child(mi)
		var bms := StreetNet._ms(tb)
		stats["worst_block_ms"] = maxf(float(stats.get("worst_block_ms", 0.0)), bms)
		stats["worst_block_tris"] = maxi(int(stats.get("worst_block_tris", 0)),
			(arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3)


## One part of taking the tiles in a frame; the sink is asked for after the last.
func _commit_step() -> void:
	if bool(_loader.call("commit_city_part", _commit_keys, _commit_fresh, _commit_part)):
		return
	_commit_part += 1
	if _commit_part >= int(_loader.get("CITY_COMMIT_PARTS")):
		_commit_keys = []
		_sink_wanted = true


func _finish() -> void:
	state = "ready"
	if _grader != null:
		_grader.made = {}
	stats["land_ms"] = StreetNet._ms(_t0)
	_tidy_wanted = true
	_hash_wanted = _full
	_commit_keys = _changed_keys
	_commit_fresh = _fresh
	_commit_part = 0
	_changed_keys = []
	_job = {}
	_res = []
	_md = []
	if _runtime != null and _runtime.has_method("decks"):
		_runtime.call("decks").take(_decks, _culverts, _decks_sig)
	if _runtime != null and _runtime.has_method("plants"):
		_runtime.call("plants").roads_moved(_grader)
	changed.emit()


## The tile budget of a graphics tier, never above MAX_TILES.
static func max_tiles_for(quality: int) -> int:
	return mini(int(RenderProfile.city_profile(quality).get("max_tiles", MAX_TILES)), MAX_TILES)


## After a whole solve: street blocks of the last solve that this one has none for go.
func _tidy_blocks() -> void:
	_tidy_wanted = false
	if _root == null:
		return
	for c in _root.get_children():
		var n := str(c.name)
		if n.begins_with("B_") and not n.ends_with("_old"):
			var k := n.substr(2).split("_")
			if k.size() == 2 and not _blocks.has(Vector2i(int(k[0]), int(k[1]))):
				c.queue_free()


## The world's record of which tiles it holds (a file write, so a frame of its own).
func _save_hash() -> void:
	_hash_wanted = false
	if _runtime != null:
		_runtime.call("set_tiles_hash", _hash)


func _quality() -> int:
	var main := _loader.get("_main") as Node if _loader != null else null
	if main != null and is_instance_valid(main) and main.get("graphics_quality") != null:
		return int(main.get("graphics_quality"))
	return RenderProfile.QUALITY_HIGH


func _street_root() -> Node3D:
	if _root != null and is_instance_valid(_root):
		return _root
	var main := _loader.get("_main") as Node if _loader != null else null
	var terrain := main.get_node_or_null("Terrain") as Node3D if main != null else null
	if terrain == null:
		return null
	_root = terrain.get_node_or_null(ROOT_NAME) as Node3D
	if _root == null:
		_root = Node3D.new()
		_root.name = ROOT_NAME
		terrain.add_child(_root)
	return _root


const SHADER_PATH := "res://core/city/street.gdshader"

## One material for every street block in the game. Giving a material a new shader
## compiles it (100-160 ms on the main thread): the loader asks for it while the
## world loads (warm_material), behind the loading screen.
static var _shared_mat: ShaderMaterial = null
static var _noise_tex: ImageTexture = null


static func warm_material() -> ShaderMaterial:
	if _shared_mat == null:
		_shared_mat = ShaderMaterial.new()
		_shared_mat.shader = load(SHADER_PATH)
		# The surface's noises: one small texture, made here once (behind the loading screen).
		_noise_tex = ImageTexture.create_from_image(StreetLook.noise_image())
		_shared_mat.set_shader_parameter("street_noise_tex", _noise_tex)
		CityDecks.warm_material(_noise_tex)   # the bridges' own, with the same noise
	return _shared_mat


func _material() -> ShaderMaterial:
	if _mat == null:
		var t := Time.get_ticks_usec()
		_mat = warm_material()
		stats["material_ms"] = StreetNet._ms(t)
	return _mat


# --- the broad ground, and edits beside a street ------------------------------------------------------------------

func _sink_step() -> void:
	if _sink_task >= 0:
		if not WorkerThreadPool.is_task_completed(_sink_task):
			return
		WorkerThreadPool.wait_for_task_completion(_sink_task)
		_sink_task = -1
		var t := Time.get_ticks_usec()
		if not bool(_loader.call("apply_detail_sink_job", _sink_job)):
			_sink_wanted = true
		stats["sink_apply_ms"] = StreetNet._ms(t)
		_sink_job = {}
		return
	if not _sink_wanted or _busy() or _loader == null:
		return
	# The loader's copy of the tiles is brought up to date a slice a step.
	if _loader.has_method("detail_sink_ready") and not bool(_loader.call("detail_sink_ready", SINK_SLICE_USEC)):
		return
	_sink_wanted = false
	var job: Dictionary = _loader.call("detail_sink_job")
	if job.is_empty():
		return
	_sink_job = job
	_sink_task = WorkerThreadPool.add_task(TerrainSink.run_job.bind(job), false, "city ground sink")


func _start_regrade() -> void:
	var inp: Dictionary = _loader.call("city_streets_inputs") if _loader != null else {}
	if inp.is_empty():
		_regrade_at = _now() + 1.0
		return
	var keys: Array = _regrade.keys().filter(func(k: Variant) -> bool: return _have.has(k))
	_regrade = {}
	if keys.is_empty():
		return
	_t0 = Time.get_ticks_usec()
	_grader.made = {}
	_grader.ground = StreetGround.make(inp["sampler"], inp["edit"], inp["channel"])
	_job = inp
	_keys = keys
	_res = []
	_res.resize(keys.size())
	_md = []
	_md.resize(keys.size())
	_job["keys"] = _keys
	_job["res"] = _res
	_land_next = 0
	_full = false
	_phase = "grade"
	state = "grading"
	_group = WorkerThreadPool.add_group_task(_grade_tile.bind(_job, _grader), _keys.size(), _threads(), false,
		"city street regrade")
