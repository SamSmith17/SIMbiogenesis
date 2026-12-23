class_name SwardRuntime
extends Node3D
## Draws lawns, meadows and painted ground covers round the camera.
##
## What is where comes from the owner (the terrain loader) as:
##   records  painted / scattered grass points  {x, z, scale}  per kind
##   areas    outlines the player marked as lawn / meadow / hay
##   holes    buildings, roads, water, placed things: never grass
##   covers   painted ground covers in paint order [{kind: int, poly}]
##            (kind 0 = the eraser), see GroundCoverLayer
## Each 48 m chunk rasters those into a 0.5 m coverage mask (R lawn, G meadow,
## B hay, A cover) and a kind map.
##
## The GROUND itself is drawn by the terrain shader
## (core/terrain/ground_cover.gdshaderinc): the runtime keeps one 256 m window
## of the masks round the camera in two global textures, and the terrain lays
## the grass's colour and the covers over the aerial photo near the camera,
## fading back to the photo with distance and with the camera's height. On top
## of that the runtime draws real blades near by, wildflowers, and a raised
## sheet that gives tall grass its body a little further out.
##
## Height, colour, seed heads and flowers follow GrassSward (a pure function
## of the calendar): the runtime pushes a few uniforms twice a second and
## never rebuilds for growth or mowing.

const M := preload("res://vegetation/sward/sward_mesh.gd")

const KIND_CHANNEL := {"lawn": M.CH_LAWN, "meadow": M.CH_MEADOW, "hay": M.CH_HAY}

## A studio's sheet reach (the world's follows the reach setting).
const CARPET_END_M := 260.0
## The window the terrain reads: WINDOW_PX texels of TEXEL_M, moved in steps.
const WINDOW_PX := 512
const WINDOW_SNAP_M := 8.0
## Chunks are kept this far out (the window's corner).
const CHUNK_REACH_M := 186.0
## Where the terrain shows grass and covers at reach 1: full to x, the photo
## from y (m from the camera).
const COVER_FADE := Vector2(40.0, 100.0)
const GRASS_FADE := Vector2(60.0, 130.0)
## The same by the camera's height over the ground.
const ALT_FADE := Vector2(14.0, 45.0)
const WINDOW_EVERY_S := 0.25
## Blade rings: the first blades are gone at x, the last at y (m). Each blade
## has its own distance in between, so a ring thins out and has no edge. The
## far rings are sparse, wide blades under and beyond the near ones.
const LAWN_FADE := Vector2(4.0, 9.5)
const LAWN_FAR_FADE := Vector2(8.0, 20.0)
const TALL_NEAR_FADE := Vector2(7.0, 14.0)
const TALL_FAR_FADE := Vector2(22.0, 46.0)
const FLOWER_FADE := Vector2(26.0, 36.0)
const LAWN_TILE_M := 4.0
const TALL_TILE_M := 8.0
## Tuft spacing at density 1 (m).
const LAWN_STEP_M := 0.187
const LAWN_FAR_STEP_M := 0.36
const TALL_NEAR_STEP_M := 0.46
const TALL_FAR_STEP_M := 1.4
const FLOWER_STEP_M := 0.85
## Work per frame.
const BUDGET_USEC := 2500
const PLAN_EVERY_S := 0.2
const PLAN_MOVE_M := 1.5
const STATE_EVERY_S := 0.5
const TILE_SLACK_M := 6.0

const LAWN_ROOT := Color(0.09, 0.19, 0.045)
const LAWN_TIP := Color(0.30, 0.43, 0.12)
const MEADOW_ROOT := Color(0.15, 0.25, 0.06)
const MEADOW_TIP := Color(0.37, 0.49, 0.15)
const STRAW := Color(0.64, 0.54, 0.29)
const SEED := Color(0.56, 0.46, 0.31)

## () -> {records: {lawn: Array, meadow: Array}, areas: [{kind, poly}],
##        holes: [PackedVector2Array], settings: Dictionary, lat: float}
var sources_fn: Callable
## (x, z) -> world height.
var ground_fn: Callable
## () -> absolute sim hours.
var clock_fn: Callable
## Fewer tufts on slower computers (0.4 .. 1.5).
var density_scale := 1.0
## A studio draws blades further out than the world does (the Tune look
## preview looks at a small patch from several metres).
var fade_scale := 1.0
## A studio lights its own materials: no season / wind driver registration.
var external_env := false
## Called with every ShaderMaterial the runtime makes (a studio's set-up).
var on_material: Callable
## Checks: hold the camera here instead of the viewport's.
var camera_override := Vector3.INF
## Checks: hold the sward at this hour (NAN = the clock).
var hour_override := NAN
## How far the grass's and the covers' ground detail reaches (0.4 .. 2.5 times
## the defaults) before the aerial photo takes over.
var reach := 1.0

var _settings: Dictionary = {}
var _lat := 45.0
# kind -> {chunk key: PackedVector3Array (x, z, r)}
var _rec: Dictionary = {}
# [{kind, poly, aabb}]
var _areas: Array = []
# [{poly, aabb}]
var _holes: Array = []
# [{kind: int, poly, aabb}] in paint order
var _covers: Array = []
## Covers that lie UNDER the player's own (street shoulders), already sorted by chunk:
## {chunk key: [{kind, poly}]}. Never copied or walked as a whole.
var _under: Dictionary = {}
# Only chunks touching these are rebuilt by the next source read ([] = all).
var _partial: Array = []
var _grass_root: Node3D
var _win_img: Image
var _win_kimg: Image
var _win_tex: ImageTexture
var _win_ktex: ImageTexture
var _win_origin := Vector2.INF
var _win_dirty := true
var _win_t := 0.0
var _win_on := false
var _globals_sig := ""
var _have_sources := false
var _chunks: Dictionary = {}
var _todo_chunks: Array = []
var _todo_tiles: Array = []
var _plan_t := 0.0
var _state_t := 0.0
var _plan_at := Vector3.INF
var _state: Dictionary = {}
var _state_sig := ""
var _mats: Dictionary = {}
var _carpet_base: ShaderMaterial
var _gen := 0
var _stats := {"tufts": 0, "tris": 0, "flowers": 0}


func _ready() -> void:
	_make_materials()
	_grass_root = Node3D.new()
	_grass_root.name = "Grass"
	add_child(_grass_root)
	visibility_changed.connect(func() -> void: _globals_sig = "")


func _exit_tree() -> void:
	# Globals outlive the scene: the next world must not read this one's ground.
	if _win_on:
		_win_on = false
		RenderingServer.global_shader_parameter_set(&"ground_cover_rect", Vector4(0.0, 0.0, 256.0, 0.0))


## A studio draws its own ground: no window, no globals, the lawn on the sheet.
func _is_studio() -> bool:
	return external_env


func setup(ground: Callable, sources: Callable, clock: Callable) -> void:
	ground_fn = ground
	sources_fn = sources
	clock_fn = clock
	invalidate()


## The grass changed (painted, an area marked, a house placed, the look
## tuned): read the sources again and rebuild every chunk where it stands.
func invalidate() -> void:
	_have_sources = false
	_partial.clear()
	_gen += 1
	_plan_at = Vector3.INF
	_state_sig = ""


## Something changed inside `rect` only (a ground cover painted): read the
## sources again but rebuild just the chunks it touches.
func invalidate_area(rect: Rect2) -> void:
	if not _have_sources and _partial.is_empty():
		return   # a whole rebuild is already due
	_have_sources = false
	_partial.append(rect.grow(2.0))
	_plan_at = Vector3.INF


func set_reach(v: float) -> void:
	v = clampf(v, 0.4, 2.5)
	if not is_equal_approx(v, reach):
		reach = v
		_globals_sig = ""
		_state_sig = ""


func has_covers() -> bool:
	return not _covers.is_empty()


## The cover kind at a world point from the built chunk there (0 none, -1 when
## that chunk is not built).
func cover_kind_at(x: float, z: float) -> int:
	var key := M.chunk_key(x, z)
	if not _chunks.has(key):
		return -1
	var c: Dictionary = _chunks[key]
	return M.kind_at(c["mask"], c["kinds"], c["origin"], Vector2(x, z))


## What the terrain was last told: {on, origin, size_m, cover_fade, grass_fade,
## alt_fade}.
func window_state() -> Dictionary:
	return {"on": _win_on, "origin": _win_origin, "size_m": float(WINDOW_PX) * M.TEXEL_M,
		"cover_fade": COVER_FADE * reach, "grass_fade": GRASS_FADE * reach, "alt_fade": ALT_FADE * reach,
		"image": _win_img, "kinds": _win_kimg}


func has_grass() -> bool:
	return not _rec.is_empty() or not _areas.is_empty()


func settings() -> Dictionary:
	return _settings


func state() -> Dictionary:
	var tiles := 0
	var carpets := 0
	for c in _chunks.values():
		tiles += (c["tiles"] as Dictionary).size()
		if c["carpet"] != null:
			carpets += 1
	return {
		"chunks": _chunks.size(), "carpets": carpets, "tiles": tiles,
		"tufts": _stats["tufts"], "tris": _stats["tris"], "flowers": _stats["flowers"],
		"todo": _todo_chunks.size() + _todo_tiles.size(),
		"kinds": _state.duplicate(true), "areas": _areas.size(),
	}


func is_busy() -> bool:
	return not _have_sources or not _todo_chunks.is_empty() or not _todo_tiles.is_empty() \
			or (_win_dirty and not _is_studio())


## Coverage 0..1 of a kind at a world point, from the built chunk there (-1
## when that chunk is not built).
func cover_at(x: float, z: float, kind: String) -> float:
	var key := M.chunk_key(x, z)
	if not _chunks.has(key):
		return -1.0
	var c: Dictionary = _chunks[key]
	return M.cover_at(c["mask"], c["origin"], Vector2(x, z), int(KIND_CHANNEL.get(kind, 0)))


func materials() -> Array:
	var out: Array = _mats.values()
	for c in _chunks.values():
		if c["mat"] != null:
			out.append(c["mat"])
	return out


# ------------------------------------------------------------------ sources

func _pull_sources() -> void:
	_have_sources = true
	_rec.clear()
	_areas.clear()
	_holes.clear()
	_covers.clear()
	var src: Dictionary = {}
	if sources_fn.is_valid():
		src = sources_fn.call()
	var under: Variant = src.get("covers_under", {})
	_under = under if under is Dictionary else {}
	_settings = src.get("settings", {})
	_lat = float(src.get("lat", 45.0))
	var recs: Dictionary = src.get("records", {})
	for kind in recs.keys():
		if not KIND_CHANNEL.has(kind):
			continue
		var by_chunk: Dictionary = {}
		var base_r := 0.62 if kind == "lawn" else 0.75
		for r in (recs[kind] as Array):
			var x := float(r.get("x", 0.0))
			var z := float(r.get("z", 0.0))
			var rad := clampf(base_r * float(r.get("scale", 1.0)), 0.45, 3.0)
			# A record near a chunk's edge also colours the neighbour.
			var k0 := M.chunk_key(x - rad * 1.3 - 1.0, z - rad * 1.3 - 1.0)
			var k1 := M.chunk_key(x + rad * 1.3 + 1.0, z + rad * 1.3 + 1.0)
			for kz in range(k0.y, k1.y + 1):
				for kx in range(k0.x, k1.x + 1):
					var key := Vector2i(kx, kz)
					if not by_chunk.has(key):
						by_chunk[key] = []
					(by_chunk[key] as Array).append(Vector3(x, z, rad))
		if not by_chunk.is_empty():
			_rec[kind] = by_chunk
	for a in (src.get("areas", []) as Array):
		var poly: PackedVector2Array = a.get("poly", PackedVector2Array())
		var kind := str(a.get("kind", ""))
		if poly.size() < 3 or not KIND_CHANNEL.has(kind):
			continue
		_areas.append({"kind": kind, "poly": poly, "aabb": _aabb_of(poly).grow(0.0 if kind == "lawn" else _edge_m())})
	for h in (src.get("holes", []) as Array):
		var hp: PackedVector2Array = h
		if hp.size() >= 3:
			_holes.append({"poly": hp, "aabb": _aabb_of(hp)})
	for cv in (src.get("covers", []) as Array):
		var cp: PackedVector2Array = cv.get("poly", PackedVector2Array())
		if cp.size() >= 3:
			_covers.append({"kind": int(cv.get("kind", 0)), "poly": cp, "aabb": _aabb_of(cp)})
	# What stands is out of date: rebuild in place, nearest first.
	for c in _chunks.values():
		if _partial.is_empty():
			c["stale"] = true
			continue
		var cr := _chunk_rect(c["key"])
		for pr in _partial:
			if (pr as Rect2).intersects(cr):
				c["stale"] = true
				break
	_partial.clear()
	_todo_chunks.clear()
	_todo_tiles.clear()


## How wide a mapped field's edge thins out (m; 0 = on the outline).
func _edge_m() -> float:
	return clampf(float(GrassSward.opt(_settings, "meadow_edge_m")), 0.0, 8.0)


static func _aabb_of(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r


func _chunk_rect(key: Vector2i) -> Rect2:
	var o := M.chunk_origin(key)
	var apron := float(M.APRON_PX) * M.TEXEL_M
	return Rect2(o - Vector2(apron, apron), Vector2(M.CHUNK_M + 2.0 * apron, M.CHUNK_M + 2.0 * apron))


func _chunk_has_sources(key: Vector2i) -> bool:
	for kind in _rec.keys():
		if (_rec[kind] as Dictionary).has(key):
			return true
	var rect := _chunk_rect(key)
	for a in _areas:
		if (a["aabb"] as Rect2).intersects(rect):
			return true
	for cv in _covers:
		if int(cv["kind"]) > 0 and (cv["aabb"] as Rect2).intersects(rect):
			return true
	return _under.has(key)


# ------------------------------------------------------------------ frame

func _camera_pos() -> Vector3:
	if camera_override != Vector3.INF:
		return camera_override
	var vp := get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	return cam.global_position if cam != null else Vector3.INF


func _process(delta: float) -> void:
	if not ground_fn.is_valid():
		return
	if not _have_sources:
		_pull_sources()
	_state_t -= delta
	if _state_t <= 0.0:
		_state_t = STATE_EVERY_S
		_push_state()
	var cam := _camera_pos()
	if cam == Vector3.INF:
		return
	if not _is_studio():
		_win_t -= delta
		if _win_t <= 0.0 or _todo_chunks.is_empty():
			_update_window(cam, false)
	_plan_t -= delta
	if _plan_t <= 0.0 and (_plan_at == Vector3.INF or cam.distance_to(_plan_at) > PLAN_MOVE_M
			or not _todo_chunks.is_empty() or not _todo_tiles.is_empty()):
		_plan_t = PLAN_EVERY_S
		if _plan_at == Vector3.INF or cam.distance_to(_plan_at) > PLAN_MOVE_M:
			_plan_at = cam
			_plan(cam)
	_work()


## Finish everything that is queued now (checks and screenshots).
func build_all_now() -> void:
	if not _have_sources:
		_pull_sources()
	var cam := _camera_pos()
	if cam == Vector3.INF:
		return
	_plan_at = cam
	_plan(cam)
	var guard := 0
	while (not _todo_chunks.is_empty() or not _todo_tiles.is_empty()) and guard < 100000:
		guard += 1
		_work_one()
		if _todo_chunks.is_empty() and _todo_tiles.is_empty():
			_plan(cam)
	_push_state()
	if not _is_studio():
		_update_window(cam, true)


func _plan(cam: Vector3) -> void:
	var cam2 := Vector2(cam.x, cam.z)
	var ck := M.chunk_key(cam.x, cam.z)
	var far := CARPET_END_M if _is_studio() else CHUNK_REACH_M
	var n_reach := int(ceil(far / M.CHUNK_M))
	var want: Dictionary = {}
	_todo_chunks.clear()
	for dz in range(-n_reach, n_reach + 1):
		for dx in range(-n_reach, n_reach + 1):
			var key := Vector2i(ck.x + dx, ck.y + dz)
			var mid := M.chunk_origin(key) + Vector2(M.CHUNK_M, M.CHUNK_M) * 0.5
			var d := mid.distance_to(cam2)
			if d > far + M.CHUNK_M * 0.71:
				continue
			if not _chunk_has_sources(key):
				continue
			want[key] = true
			if not _chunks.has(key) or bool(_chunks[key]["stale"]):
				_todo_chunks.append([d, key])
	_todo_chunks.sort_custom(func(a, b): return a[0] < b[0])
	for key in _chunks.keys():
		if want.has(key):
			continue
		var mid2 := M.chunk_origin(key) + Vector2(M.CHUNK_M, M.CHUNK_M) * 0.5
		if mid2.distance_to(cam2) > far + M.CHUNK_M * 1.6 or not _chunk_has_sources(key):
			_free_chunk(key)
			_win_dirty = true
	_plan_tiles(cam)


## How far blades are drawn, against the built-in distances: the studio's own
## scale times the player's "Blade distance" (Tune look).
func _fs() -> float:
	return fade_scale * clampf(float(GrassSward.opt(_settings, "sward_blade_reach")), 0.4, 3.0)


func _plan_tiles(cam: Vector3) -> void:
	_todo_tiles.clear()
	var cam2 := Vector2(cam.x, cam.z)
	var rings := [
		["lawn", "lawn", LAWN_TILE_M, (LAWN_FADE * _fs()).y],
		["lawn", "far", LAWN_TILE_M, (LAWN_FAR_FADE * _fs()).y],
		["meadow", "near", TALL_TILE_M, (TALL_NEAR_FADE * _fs()).y],
		["meadow", "far", TALL_TILE_M, (TALL_FAR_FADE * _fs()).y],
		["hay", "near", TALL_TILE_M, (TALL_NEAR_FADE * _fs()).y],
		["hay", "far", TALL_TILE_M, (TALL_FAR_FADE * _fs()).y],
	]
	var wanted: Dictionary = {}
	# No blades when the grass is hidden, or from well above it (a drone).
	var above := 0.0
	if not _is_studio():
		var gy := float(ground_fn.call(cam.x, cam.z))
		above = 0.0 if is_nan(gy) else cam.y - gy
	if not is_visible_in_tree():
		rings = []
	for ring in rings:
		var kind: String = ring[0]
		var size: float = ring[2]
		var ring_m: float = ring[3]
		if above > minf(ring_m + 4.0, 13.0):
			continue
		var ch := int(KIND_CHANNEL[kind])
		var n := int(ceil((ring_m + size) / size))
		var tx0 := floori(cam.x / size)
		var tz0 := floori(cam.z / size)
		for dz in range(-n, n + 1):
			for dx in range(-n, n + 1):
				var tx := tx0 + dx
				var tz := tz0 + dz
				var x0 := float(tx) * size
				var z0 := float(tz) * size
				# Nearest point of the tile to the camera.
				var near := Vector2(clampf(cam2.x, x0, x0 + size), clampf(cam2.y, z0, z0 + size))
				var d := near.distance_to(cam2)
				if d > ring_m:
					continue
				var key := M.chunk_key(x0 + size * 0.5, z0 + size * 0.5)
				if not _chunks.has(key):
					continue
				var c: Dictionary = _chunks[key]
				if bool(c["stale"]) or (int(c["bits"]) & (1 << ch)) == 0:
					continue
				var tkey := "%s|%s|%d|%d" % [kind, ring[1], tx, tz]
				wanted[tkey] = true
				if (c["tiles"] as Dictionary).has(tkey):
					continue
				if not M.square_has(c["mask"], c["origin"], x0, z0, size, ch):
					(c["tiles"] as Dictionary)[tkey] = null
					continue
				_todo_tiles.append([d, key, tkey, kind, ring[1], x0, z0, size])
	_todo_tiles.sort_custom(func(a, b): return a[0] < b[0])
	# Tiles the camera has left (their blades have already shrunk away).
	for c in _chunks.values():
		var tiles: Dictionary = c["tiles"]
		for tkey in tiles.keys():
			if wanted.has(tkey):
				continue
			var node: Node = tiles[tkey]
			if node == null:
				tiles.erase(tkey)
				continue
			var parts: PackedStringArray = str(tkey).split("|")
			var size := LAWN_TILE_M if parts[0] == "lawn" else TALL_TILE_M
			var left_m := (TALL_NEAR_FADE * _fs()).y if parts[1] == "near" else (TALL_FAR_FADE * _fs()).y
			if parts[0] == "lawn":
				left_m = (LAWN_FAR_FADE * _fs()).y if parts[1] == "far" else (LAWN_FADE * _fs()).y
			var x0 := float(int(parts[2])) * size
			var z0 := float(int(parts[3])) * size
			var near := Vector2(clampf(cam2.x, x0, x0 + size), clampf(cam2.y, z0, z0 + size))
			if near.distance_to(cam2) > left_m + TILE_SLACK_M:
				_drop_tile_stats(node)
				node.queue_free()
				tiles.erase(tkey)


func _work() -> void:
	var t0 := Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < BUDGET_USEC:
		if not _work_one():
			break


func _work_one() -> bool:
	if not _todo_chunks.is_empty():
		var job: Array = _todo_chunks.pop_front()
		_build_chunk(job[1])
		# Tiles are planned against built chunks.
		if _todo_chunks.is_empty():
			_plan_at = Vector3.INF
		return true
	if not _todo_tiles.is_empty():
		var tj: Array = _todo_tiles.pop_front()
		_build_tile(tj)
		return true
	return false


# ------------------------------------------------------------------ chunks

func _free_chunk(key: Vector2i) -> void:
	var c: Dictionary = _chunks[key]
	for node in (c["tiles"] as Dictionary).values():
		if node != null:
			_drop_tile_stats(node)
	if is_instance_valid(c["node"]):
		(c["node"] as Node).queue_free()
	_chunks.erase(key)


func _build_chunk(key: Vector2i) -> void:
	if _chunks.has(key):
		_free_chunk(key)
	_win_dirty = true
	var origin := M.chunk_origin(key)
	var mask := M.new_mask()
	var kinds := M.new_kinds()
	var rect := _chunk_rect(key)
	var stamped := false
	for kind in _rec.keys():
		var by_chunk: Dictionary = _rec[kind]
		if not by_chunk.has(key):
			continue
		var ch := int(KIND_CHANNEL[kind])
		for r in (by_chunk[key] as Array):
			var v: Vector3 = r
			M.stamp_disc(mask, M.to_px(origin, Vector2(v.x, v.y)), v.z / M.TEXEL_M, ch)
			stamped = true
	if stamped:
		M.settle(mask)
		M.soften_records(mask)
	for a in _areas:
		if (a["aabb"] as Rect2).intersects(rect):
			if a["kind"] != "lawn" and _edge_m() >= 0.5:
				M.fill_field(mask, a["poly"], origin, int(KIND_CHANNEL[a["kind"]]), _edge_m())
			else:
				M.fill_polygon(mask, _to_px_poly(origin, a["poly"]), int(KIND_CHANNEL[a["kind"]]))
	for h in _holes:
		if (h["aabb"] as Rect2).intersects(rect):
			M.fill_polygon(mask, _to_px_poly(origin, h["poly"]), M.CH_HOLE)
	var covered := false
	for cv: Dictionary in _under.get(key, []):
		M.fill_polygon(mask, _to_px_poly(origin, cv["poly"]), M.CH_COVER, kinds, int(cv["kind"]))
		covered = true
	for cv in _covers:
		if (cv["aabb"] as Rect2).intersects(rect):
			M.fill_polygon(mask, _to_px_poly(origin, cv["poly"]), M.CH_COVER, kinds, int(cv["kind"]))
			covered = true
	if covered:
		M.covers_over_grass(mask)
	var bits := M.mask_bits(mask)
	var c := {"key": key, "origin": origin, "mask": mask, "kinds": kinds, "bits": bits, "node": null,
		"carpet": null, "mat": null, "tex": null, "tiles": {}, "base_y": 0.0, "stale": false,
		"img": null, "kimg": null}
	_chunks[key] = c
	if bits == 0:
		return
	c["img"] = M.mask_image(mask)
	if (bits & 8) != 0:
		c["kimg"] = M.kinds_image(kinds)
	if (bits & 7) == 0:
		return
	var n := M.CARPET_N
	var heights := PackedFloat32Array()
	heights.resize(n * n)
	var lo := INF
	for j in n:
		for i in n:
			var y := float(ground_fn.call(origin.x + float(i) * M.CARPET_CELL_M, origin.y + float(j) * M.CARPET_CELL_M))
			if is_nan(y):
				y = 0.0
			heights[j * n + i] = y
			lo = minf(lo, y)
	var holder := Node3D.new()
	holder.name = "Sward_%d_%d" % [key.x, key.y]
	holder.position = Vector3(origin.x, lo, origin.y)
	_grass_root.add_child(holder)
	c["node"] = holder
	c["base_y"] = lo
	# In the world the terrain draws the lawn; the sheet is the tall grass's.
	var mesh := M.carpet_mesh(heights, lo, mask, _is_studio())
	if mesh == null:
		return
	var tex := ImageTexture.create_from_image(c["img"])
	var mat := _carpet_base.duplicate() as ShaderMaterial
	mat.set_shader_parameter("cover_tex", tex)
	if on_material.is_valid():
		on_material.call(mat)
	_push_carpet(mat)
	_register(mat)
	var mi := MeshInstance3D.new()
	mi.name = "Carpet"
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	VegetationRuntime.tag_vegetation(mi)
	holder.add_child(mi)
	c["carpet"] = mi
	c["mat"] = mat
	c["tex"] = tex


# ------------------------------------------------------------------ window

## Keeps the terrain's window of the masks round the camera: put together again
## when the camera has moved a step or a chunk under it was rebuilt.
func _update_window(cam: Vector3, force: bool) -> void:
	_win_t = WINDOW_EVERY_S
	var size_m := float(WINDOW_PX) * M.TEXEL_M
	var origin := Vector2(snappedf(cam.x - size_m * 0.5, WINDOW_SNAP_M), snappedf(cam.z - size_m * 0.5, WINDOW_SNAP_M))
	var any := false
	for c in _chunks.values():
		if c["img"] != null:
			any = true
			break
	if not any:
		_win_dirty = false
		if _win_on:
			_win_on = false
			RenderingServer.global_shader_parameter_set(&"ground_cover_rect", Vector4(0.0, 0.0, size_m, 0.0))
		return
	if origin != _win_origin:
		_win_dirty = true
	if _win_dirty and (force or _todo_chunks.is_empty() or not _win_on or origin != _win_origin):
		_win_dirty = not _todo_chunks.is_empty() and not force
		_win_origin = origin
		if _win_img == null:
			_win_img = Image.create(WINDOW_PX, WINDOW_PX, false, Image.FORMAT_RGBA8)
			_win_kimg = Image.create(WINDOW_PX, WINDOW_PX, false, Image.FORMAT_R8)
		_win_img.fill(Color(0, 0, 0, 0))
		_win_kimg.fill(Color(0, 0, 0, 1))
		var k0 := M.chunk_key(origin.x, origin.y)
		var k1 := M.chunk_key(origin.x + size_m - 0.01, origin.y + size_m - 0.01)
		var src := Rect2i(M.APRON_PX, M.APRON_PX, M.INNER_PX, M.INNER_PX)
		for kz in range(k0.y, k1.y + 1):
			for kx in range(k0.x, k1.x + 1):
				var key := Vector2i(kx, kz)
				if not _chunks.has(key):
					continue
				var c: Dictionary = _chunks[key]
				if c["img"] == null:
					continue
				var co: Vector2 = c["origin"]
				var dst := Vector2i(roundi((co.x - origin.x) / M.TEXEL_M), roundi((co.y - origin.y) / M.TEXEL_M))
				# blit_rect clips to the destination itself.
				_win_img.blit_rect(c["img"], src, dst)
				if c["kimg"] != null:
					_win_kimg.blit_rect(c["kimg"], src, dst)
		if _win_tex == null:
			_win_tex = ImageTexture.create_from_image(_win_img)
			_win_ktex = ImageTexture.create_from_image(_win_kimg)
			RenderingServer.global_shader_parameter_set(&"ground_cover_tex", _win_tex)
			RenderingServer.global_shader_parameter_set(&"ground_cover_kind_tex", _win_ktex)
		else:
			_win_tex.update(_win_img)
			_win_ktex.update(_win_kimg)
		_win_on = true
		RenderingServer.global_shader_parameter_set(&"ground_cover_rect", Vector4(origin.x, origin.y, size_m, 1.0))
	_push_globals()


## The grass's look and the fade distances, for the terrain shader.
func _push_globals() -> void:
	if _state.is_empty() or _is_studio():
		return
	var l: Dictionary = _state["lawn"]
	var md: Dictionary = _state["meadow"]
	var hy: Dictionary = _state["hay"]
	var grass := GRASS_FADE * reach if is_visible_in_tree() else Vector2.ZERO
	var cover := COVER_FADE * reach
	var alt := ALT_FADE * reach
	var a := Vector4(l["cure"], md["cure"], hy["cure"], l["stripes"])
	var b := Vector4(md["heading"], hy["heading"],
		float(GrassSward.opt(_settings, "meadow_flowers")) * float(md["flower"]), clampf(float(GrassSward.opt(_settings, "lawn_shag")), 0.0, 1.0))
	var cc := Vector4(float(GrassSward.opt(_settings, "lawn_color_var")), float(GrassSward.opt(_settings, "meadow_color_var")),
		(LAWN_FADE * _fs()).x, (LAWN_FAR_FADE * _fs()).y * 0.85)
	var d := Vector4((TALL_NEAR_FADE * _fs()).x, (TALL_NEAR_FADE * _fs()).y, alt.x, alt.y)
	var fade := Vector4(cover.x, cover.y, grass.x, grass.y)
	var sig := str(a, b, cc, d, fade)
	if sig == _globals_sig:
		return
	_globals_sig = sig
	RenderingServer.global_shader_parameter_set(&"sward_ground_a", a)
	RenderingServer.global_shader_parameter_set(&"sward_ground_b", b)
	RenderingServer.global_shader_parameter_set(&"sward_ground_c", cc)
	RenderingServer.global_shader_parameter_set(&"sward_ground_d", d)
	RenderingServer.global_shader_parameter_set(&"ground_cover_fade", fade)


func _to_px_poly(origin: Vector2, poly: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(poly.size())
	for i in poly.size():
		out[i] = M.to_px(origin, poly[i])
	return out


# ------------------------------------------------------------------- tiles

func _drop_tile_stats(node: Node) -> void:
	_stats["tufts"] = int(_stats["tufts"]) - int(node.get_meta("tufts", 0))
	_stats["tris"] = int(_stats["tris"]) - int(node.get_meta("tris", 0))
	_stats["flowers"] = int(_stats["flowers"]) - int(node.get_meta("flowers", 0))


func _density(kind: String) -> float:
	var key := "lawn_density" if kind == "lawn" else "meadow_density"
	return clampf(float(GrassSward.opt(_settings, key)) * density_scale, 0.15, 2.5)


func _build_tile(job: Array) -> void:
	var key: Vector2i = job[1]
	var tkey: String = job[2]
	var kind: String = job[3]
	var ring: String = job[4]
	var x0: float = job[5]
	var z0: float = job[6]
	var size: float = job[7]
	if not _chunks.has(key):
		return
	var c: Dictionary = _chunks[key]
	if bool(c["stale"]) or c["node"] == null or (c["tiles"] as Dictionary).has(tkey):
		return
	var ch := int(KIND_CHANNEL[kind])
	var profile := "lawn"
	var step := LAWN_STEP_M
	var mat_key := "lawn"
	if kind == "lawn" and ring == "far":
		profile = "lawn_far"
		step = LAWN_FAR_STEP_M
		mat_key = "lawn_far"
	elif kind != "lawn":
		profile = "meadow" if ring == "near" else "meadow_far"
		step = TALL_NEAR_STEP_M if ring == "near" else TALL_FAR_STEP_M
		mat_key = "%s_%s" % [kind, ring]
	step /= sqrt(_density(kind))
	var holder := Node3D.new()
	holder.name = tkey.replace("|", "_")
	var origin: Vector2 = c["origin"]
	var base_y: float = c["base_y"]
	var mask: PackedByteArray = c["mask"]
	var xf := _scatter(mask, origin, base_y, x0, z0, size, step, ch, kind != "lawn", 17)
	var tufts := (xf["xf"] as Array).size()
	if tufts > 0:
		holder.add_child(_mmi(M.tuft_mesh(profile), _mats[mat_key], xf, x0 - origin.x, z0 - origin.y, size))
	var flowers := 0
	if ring == "far" and kind != "lawn":
		var amount := float(GrassSward.opt(_settings, "meadow_flowers")) * (1.0 if kind == "meadow" else 0.35)
		if amount > 0.02:
			var fstep := FLOWER_STEP_M / sqrt(clampf(amount * 2.0 * density_scale, 0.05, 4.0))
			var fx := _scatter(mask, origin, base_y, x0, z0, size, fstep, ch, true, 53)
			flowers = (fx["xf"] as Array).size()
			if flowers > 0:
				holder.add_child(_mmi(M.flower_mesh(), _mats["flower_" + kind], fx, x0 - origin.x, z0 - origin.y, size))
	if tufts == 0 and flowers == 0:
		holder.free()
		(c["tiles"] as Dictionary)[tkey] = null
		return
	var tris := tufts * M.tuft_triangles(profile) + flowers * 8
	holder.set_meta("tufts", tufts)
	holder.set_meta("tris", tris)
	holder.set_meta("flowers", flowers)
	_stats["tufts"] = int(_stats["tufts"]) + tufts
	_stats["tris"] = int(_stats["tris"]) + tris
	_stats["flowers"] = int(_stats["flowers"]) + flowers
	(c["node"] as Node3D).add_child(holder)
	(c["tiles"] as Dictionary)[tkey] = holder


## Jittered grid points of a tile that fall on the kind's grass. Positions are
## a function of the world cell, so a tile rebuilt later is the same tile.
func _scatter(mask: PackedByteArray, origin: Vector2, base_y: float, x0: float, z0: float,
		size: float, step: float, ch: int, uneven: bool, salt: int) -> Dictionary:
	var xfs: Array = []
	var cus: Array = []
	var lo := INF
	var hi := -INF
	var i0 := int(floor(x0 / step))
	var i1 := int(ceil((x0 + size) / step))
	var j0 := int(floor(z0 / step))
	var j1 := int(ceil((z0 + size) / step))
	for j in range(j0, j1):
		for i in range(i0, i1):
			var x := (float(i) + 0.15 + 0.7 * M.hash01(i, j, salt)) * step
			var z := (float(j) + 0.15 + 0.7 * M.hash01(i, j, salt + 1)) * step
			if x < x0 or x >= x0 + size or z < z0 or z >= z0 + size:
				continue
			var cov := M.cover_at(mask, origin, Vector2(x, z), ch)
			# A soft edge thins out; a clear "no" is no grass.
			# Tall grass sends strays out past its edge.
			var least := 0.12 if uneven else 0.35
			if cov < least or cov < least + (0.85 - least) * M.hash01(i, j, salt + 2):
				continue
			var y := float(ground_fn.call(x, z))
			if is_nan(y):
				continue
			var yaw := M.hash01(i, j, salt + 3) * TAU
			var wide := lerpf(0.8, 1.3, M.hash01(i, j, salt + 4))
			var tall := lerpf(0.86, 1.14, M.hash01(i, j, salt + 5))
			if uneven:
				# Taller and shorter patches a few metres across.
				var patch := M.hash01(int(floor(x / 3.1)), int(floor(z / 3.1)), salt + 6)
				tall = lerpf(0.68, 1.18, 0.5 * M.hash01(i, j, salt + 5) + 0.5 * patch)
				# It is shorter where it thins out at the field's edge.
				tall *= lerpf(0.4, 1.0, smoothstep(0.2, 0.95, cov))
			var b := Basis(Vector3.UP, yaw).scaled(Vector3(wide, 1.0, wide))
			xfs.append(Transform3D(b, Vector3(x - origin.x, y - base_y, z - origin.y)))
			cus.append(Color(M.hash01(i, j, salt + 7), tall, M.hash01(i, j, salt + 8), 0.0))
			lo = minf(lo, y - base_y)
			hi = maxf(hi, y - base_y)
	return {"xf": xfs, "cu": cus, "lo": lo, "hi": hi}


func _mmi(mesh: Mesh, mat: Material, sc: Dictionary, lx: float, lz: float, size: float) -> MultiMeshInstance3D:
	var xfs: Array = sc["xf"]
	var cus: Array = sc["cu"]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
		mm.set_instance_custom_data(i, cus[i])
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var lo: float = sc["lo"]
	var hi: float = sc["hi"]
	mi.custom_aabb = AABB(Vector3(lx - 1.5, lo - 0.5, lz - 1.5), Vector3(size + 3.0, hi - lo + 3.5, size + 3.0))
	VegetationRuntime.tag_vegetation(mi)
	return mi


# --------------------------------------------------------------- materials

func _make_materials() -> void:
	if not _mats.is_empty():
		return
	for k in ["lawn", "lawn_far", "meadow_near", "meadow_far", "hay_near", "hay_far"]:
		_mats[k] = M.shader_material(M.BLADE_SHADER_PATH)
	for k in ["flower_meadow", "flower_hay"]:
		_mats[k] = M.shader_material(M.FLOWER_SHADER_PATH)
	_carpet_base = M.shader_material(M.CARPET_SHADER_PATH)
	for m in _mats.values():
		(m as ShaderMaterial).set_shader_parameter("wind_profile", 3.0)
		(m as ShaderMaterial).set_shader_parameter("sway_frequency", 0.9)
		if on_material.is_valid():
			on_material.call(m)


func _register(mat: ShaderMaterial) -> void:
	if external_env:
		return
	var env := get_node_or_null("/root/VegetationEnvironmentSync")
	if env != null and env.has_method("register_material"):
		env.call("register_material", mat)


static func _v3(c: Color) -> Vector3:
	return Vector3(c.r, c.g, c.b)


func _now_h() -> float:
	if not is_nan(hour_override):
		return hour_override
	if clock_fn.is_valid():
		return float(clock_fn.call())
	return 0.0


## The look of each kind today (also what a preview draws from).
static func look_for(kind: String, settings: Dictionary, lat: float, abs_h: float) -> Dictionary:
	var s := GrassSward.state_at(kind, settings, lat, abs_h)
	var growth := clampf(float(s["growth"]), 0.0, 1.0)
	var cure := clampf(float(s["cure"]), 0.0, 1.0)
	var out := {"height_m": maxf(float(s["height_m"]), 0.015), "cure": cure, "growth": growth,
		"flower": clampf(float(s["flower"]), 0.0, 1.0), "since_cut_d": float(s["since_cut_d"])}
	if kind == "lawn":
		# A lawn that is not growing (cold, or dry) is duller.
		out["cure"] = clampf(cure + (1.0 - growth) * 0.12, 0.0, 1.0)
		var mown := bool(GrassSward.opt(settings, "lawn_mown"))
		var fresh := clampf(1.0 - float(s["since_cut_d"]) / 16.0, 0.0, 1.0) if mown else 0.0
		out["stripes"] = float(GrassSward.opt(settings, "lawn_stripes")) * fresh
		out["heading"] = 0.0
	else:
		out["stripes"] = 0.0
		out["heading"] = clampf(maxf(float(s["flower"]), cure), 0.0, 1.0)
	return out


func _push_state() -> void:
	_make_materials()
	var now := _now_h()
	var sig := ""
	for kind in GrassSward.KINDS:
		_state[kind] = look_for(kind, _settings, _lat, now)
		var st: Dictionary = _state[kind]
		sig += "%s:%.3f,%.2f,%.2f,%.2f,%.2f;" % [kind, st["height_m"], st["cure"], st["heading"], st["flower"], st["stripes"]]
	sig += str(_gen) + "|%.2f" % reach
	# The season and wind drivers forget their materials when the forest is
	# rebuilt: hand ours back (a no-op when they are still listed).
	for m in _mats.values():
		_register(m)
	for c in _chunks.values():
		if c["mat"] != null:
			_register(c["mat"])
	_push_globals()
	if sig == _state_sig:
		return
	_state_sig = sig
	var lawn: Dictionary = _state["lawn"]
	var lawn_w := float(GrassSward.opt(_settings, "lawn_blade_width_mm")) * 0.001
	var tall_w := float(GrassSward.opt(_settings, "meadow_blade_width_mm")) * 0.001
	var wind := clampf(float(_settings.get("wind_strength", 0.04)), 0.0, 0.3)
	_set_blade(_mats["lawn"], lawn, lawn_w * 1.15, (LAWN_FADE * _fs()), LAWN_ROOT, LAWN_TIP,
		float(GrassSward.opt(_settings, "lawn_color_var")), float(lawn["height_m"]) * 0.7, 0.9, wind * 0.35)
	_set_blade(_mats["lawn_far"], lawn, lawn_w * 2.1, (LAWN_FAR_FADE * _fs()), LAWN_ROOT, LAWN_TIP,
		float(GrassSward.opt(_settings, "lawn_color_var")), float(lawn["height_m"]) * 0.7, 1.3, wind * 0.35)
	for k in ["lawn", "lawn_far"]:
		_mats[k].set_shader_parameter("shag", clampf(float(GrassSward.opt(_settings, "lawn_shag")), 0.0, 1.0))
	for kind in ["meadow", "hay"]:
		var st: Dictionary = _state[kind]
		var cv := float(GrassSward.opt(_settings, "meadow_color_var"))
		_set_blade(_mats[kind + "_near"], st, tall_w, (TALL_NEAR_FADE * _fs()), MEADOW_ROOT, MEADOW_TIP, cv, 0.06, 0.6, wind)
		_mats[kind + "_near"].set_shader_parameter("tall_patch", 1.0)
		_mats[kind + "_far"].set_shader_parameter("tall_patch", 1.0)
		_set_blade(_mats[kind + "_far"], st, tall_w * 2.6, (TALL_FAR_FADE * _fs()), MEADOW_ROOT, MEADOW_TIP, cv,
			float(st["height_m"]) * 0.8, 1.2, wind)
		var fm: ShaderMaterial = _mats["flower_" + kind]
		fm.set_shader_parameter("height_m", float(st["height_m"]))
		fm.set_shader_parameter("nominal_h", M.FLOWER_H)
		fm.set_shader_parameter("bloom", float(st["flower"]))
		fm.set_shader_parameter("fade_start_m", (FLOWER_FADE * _fs()).x)
		fm.set_shader_parameter("fade_end_m", (FLOWER_FADE * _fs()).y)
		fm.set_shader_parameter("wind_strength", wind)
	_push_carpet(_carpet_base)
	for c in _chunks.values():
		if c["mat"] != null:
			_push_carpet(c["mat"])


func _set_blade(m: ShaderMaterial, st: Dictionary, width: float, fade: Vector2, root: Color, tip: Color,
		color_var: float, sink: float, widen: float, wind: float) -> void:
	m.set_shader_parameter("height_m", float(st["height_m"]))
	m.set_shader_parameter("blade_width_m", width)
	m.set_shader_parameter("cure", float(st["cure"]))
	m.set_shader_parameter("heading", float(st["heading"]))
	m.set_shader_parameter("fade_start_m", fade.x)
	m.set_shader_parameter("fade_end_m", fade.y)
	m.set_shader_parameter("sink_m", sink)
	m.set_shader_parameter("widen_far", widen)
	m.set_shader_parameter("root_color", _v3(root))
	m.set_shader_parameter("tip_color", _v3(tip))
	m.set_shader_parameter("straw_color", _v3(STRAW))
	m.set_shader_parameter("seed_color", _v3(SEED))
	m.set_shader_parameter("color_var", color_var)
	m.set_shader_parameter("stripe_lean", clampf(float(st["stripes"]) * 0.5, 0.0, 1.0))
	m.set_shader_parameter("wind_strength", wind)


func _push_carpet(m: ShaderMaterial) -> void:
	if _state.is_empty():
		return
	var l: Dictionary = _state["lawn"]
	var md: Dictionary = _state["meadow"]
	var hy: Dictionary = _state["hay"]
	m.set_shader_parameter("sward_heights", Vector3(l["height_m"], md["height_m"], hy["height_m"]))
	m.set_shader_parameter("sward_cures", Vector3(l["cure"], md["cure"], hy["cure"]))
	m.set_shader_parameter("sward_heading", Vector3(0.0, md["heading"], hy["heading"]))
	m.set_shader_parameter("tall_near_m", (TALL_NEAR_FADE * _fs()).x)
	m.set_shader_parameter("tall_far_m", (TALL_NEAR_FADE * _fs()).y)
	m.set_shader_parameter("lawn_near_m", (LAWN_FADE * _fs()).x)
	m.set_shader_parameter("lawn_far_m", (LAWN_FAR_FADE * _fs()).y * 0.85)
	if _is_studio():
		m.set_shader_parameter("lawn_sheet", 1.0)
		m.set_shader_parameter("sheet_reach", Vector4(CARPET_END_M * 0.8, CARPET_END_M, 1000.0, 2000.0))
	else:
		# The sheet is down and gone just before the terrain starts to fade the
		# grass to the photo: the hand-over is never seen.
		var g := GRASS_FADE * reach
		var alt := ALT_FADE * reach
		m.set_shader_parameter("lawn_sheet", 0.0)
		m.set_shader_parameter("sheet_reach", Vector4(g.x * 0.62, g.x * 0.97, alt.x * 0.55, alt.x * 0.97))
	m.set_shader_parameter("lawn_color_var", float(GrassSward.opt(_settings, "lawn_color_var")))
	m.set_shader_parameter("meadow_color_var", float(GrassSward.opt(_settings, "meadow_color_var")))
	m.set_shader_parameter("stripe_amount", float(l["stripes"]))
	m.set_shader_parameter("shag", clampf(float(GrassSward.opt(_settings, "lawn_shag")), 0.0, 1.0))
	m.set_shader_parameter("flowers", float(GrassSward.opt(_settings, "meadow_flowers")) * float(md["flower"]))
