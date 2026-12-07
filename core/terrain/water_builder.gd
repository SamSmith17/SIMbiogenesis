class_name WaterBuilder
extends RefCounted

## Builds the OSM water bodies. A still body (lake / pond / reservoir / wetland /
## bay) is one level plane; a flowing area (a mapped river, canal or riverbank
## polygon) is a smooth sheet that falls downstream. Both are WaterAreaMesh grids
## clipped to the outline, solved on a worker thread and remembered (the loader
## re-drapes the water about ten times per load). Ponds and lakes get a local
## ReflectionProbe so the water shader can reflect sky and nearby trees (Godot 4
## uses ReflectionProbe for this — not LightProbe3D).

const WATER_SHADER := preload("res://core/terrain/terrain_water.gdshader")
const RIVER_SHADER := preload("res://core/terrain/terrain_river.gdshader")
const MIN_AREA_M2 := 80.0
const MAX_BODIES := 200
const MIN_PROBE_AREA_M2 := 250.0
## Each probe renders a live cubemap — expensive, and the engine's reflection
## atlas only holds 64 total. Keep this well under that ceiling (transient
## overlaps during a rebuild, plus any non-water probes, must still fit) and
## reserve the slots for the biggest lakes. 28 was both a crash risk on
## water-dense sites and a major load-time FPS sink.
const MAX_REFLECTION_PROBES := 12
const PROBE_MARGIN_M := 24.0
const PROBE_HEIGHT_M := 32.0
const PROBE_MIN_EXTENT_M := 8.0
const PROBE_MAX_ASPECT := 5.5
## Layer 20 — water renders here so reflection probes can omit it (capturing
## semi-transparent water into the cubemap washes out box faces as white tiles).
const WATER_RENDER_LAYER := 1 << 19
const PROBE_CAPTURE_LAYERS := (1 << 20) - 1
## Skip narrow waterway ribbons — probes are sized for lake-like footprints.
const WATERWAY_KINDS := ["river", "stream", "canal", "ditch", "drain"]
## Flowing water: a grid sheet that falls downstream (WaterAreaMesh.solve_river)
## and is drawn with the directional river shader. Everything else (lake / pond /
## reservoir / wetland / bay) is still water — a single flat level, which is
## physically correct.
const FLOWING_KINDS := ["river", "stream", "canal", "ditch", "drain", "riverbank"]
## A still water body lies on a flat plane (real water is level). The plane height is
## a low percentile of the shoreline terrain so it sits in the basin without floating
## above the lowest bank; this raises it just clear of that level to avoid z-fight.
const SURFACE_OFFSET_M := 0.06
## Flowing water sits this far over its fitted level (see WaterAreaMesh).
const FLOW_SURFACE_OFFSET_M := WaterAreaMesh.FLOW_OFFSET_M
## Percentile of boundary terrain heights used as the water level (0 = lowest bank).
const LEVEL_PERCENTILE := 0.18
## Blend band (m) across the detail↔base DEM seam so a river (or shoreline)
## crossing it doesn't step where the two grids disagree.
const DEM_SEAM_FEATHER_M := 40.0
## Total grid nodes one build may spend; past it every cell grows.
const MAX_TOTAL_NODES := 900000
## A channel carved less than this under the natural ground needs no mouth.
const MOUTH_MIN_CUT_M := 0.15
## The water at a mouth stands this far over the channel's bed.
const MOUTH_DEPTH_M := 0.2
## Another water area this close to a crossing carries on from it: no mouth.
const MOUTH_NEIGHBOUR_M := 3.0
const MOUTHS_MAX := 24
## Rivers are meshes named RIVER_NODE_PREFIX, RIVER_NODE_PREFIX2, ...
const RIVER_NODE_PREFIX := "RiverSurface"


## Optional (x, z) -> metres added on top of the DEM grids while a build runs —
## the loader binds its edit-tile stack (player sculpt + carved channels) so
## water drapes onto the surface actually drawn, not the edit-free grids.
## Set by the caller around a synchronous build_water_node() call only.
static var ground_delta_fn: Callable = Callable()

## The open-water areas the last build_water_node() really drew (OsmWaterClean
## area records: {points, rect, ys, grid}). The stream network leaves its strip
## out inside them, so a reach is drawn once. Bodies whose level the simulation
## drives are left out (a half-empty pond still shows its stream). While a solve
## is running only what is already known is in it: AreaJob.areas / finish_job()
## give the full list.
static var last_drawn_areas: Array = []


static func _is_flowing(kind: String) -> bool:
	return kind in FLOWING_KINDS


# ---------------------------------------------------------------------------
# Ground and the worker job
# ---------------------------------------------------------------------------

## The ground a river is fitted to, frozen so a worker can read it: the base
## DEM grids (detail patch cross-faded to the coarse grid at its edge, exactly
## `_ground_y`) plus the player's edits, terraces and structures (`layers`,
## cloned TerrainEditTiles) — NOT the procedural channel layer: carved
## centrelines run through the river, and the water must not sink into them.
class Ground:
	extends RefCounted
	var elev := PackedFloat32Array()
	var res := 0
	var extent_m := 0.0
	var center_elev := 0.0
	var detail_elev := PackedFloat32Array()
	var detail_res := 0
	var detail_extent_m := 0.0
	var feather := 40.0
	var layers: Array = []
	## Main thread only: read `ground_delta_fn` instead of `layers`.
	var use_static := false
	## A synthetic height function (selftests).
	var fn := Callable()

	func height(x: float, z: float) -> float:
		if fn.is_valid():
			return float(fn.call(x, z))
		var y := WaterBuilder._ground_base(x, z, elev, res, extent_m, center_elev,
			detail_elev, detail_res, detail_extent_m, feather, true)
		if use_static:
			return y + WaterBuilder._ground_delta(x, z)
		for l in layers:
			y += (l as TerrainEditTiles).sample_delta(x, z)
		return y


## The solves of one build that were not in the memo, run on a
## WorkerThreadPool task. The loader polls `is_done()`, then calls
## WaterBuilder.finish_job(); it must `wait()` before the tree goes away.
class AreaJob:
	extends RefCounted
	var work: Array = []
	var ground: Ground = null
	var results := {}
	var task := -1
	var cancelled := false
	var root: Node3D = null
	var plan := {}
	var areas: Array = []
	var ms := 0.0

	func start() -> void:
		task = WorkerThreadPool.add_task(Callable(self, "_run"), false, "water areas")

	func _run() -> void:
		var t0 := Time.get_ticks_usec()
		for e_v in work:
			if cancelled:
				return
			var e: Dictionary = e_v
			var shape := WaterBuilder.solve_entry(e, ground)
			results[str(e["key"])] = shape
			WaterAreaMesh.memo_put(str(e["key"]), shape)
		ms = float(Time.get_ticks_usec() - t0) / 1000.0

	func is_done() -> bool:
		return task < 0 or WorkerThreadPool.is_task_completed(task)

	func wait() -> void:
		if task >= 0:
			WorkerThreadPool.wait_for_task_completion(task)
			task = -1

	func cancel() -> void:
		cancelled = true


## One body's solve (worker or main thread).
static func solve_entry(e: Dictionary, ground: Ground) -> Dictionary:
	var poly: PackedVector2Array = e["poly"]
	var cell := float(e["cell"])
	if bool(e["flowing"]):
		var gfn := Callable(ground, "height")
		var shape := WaterAreaMesh.solve_river(poly, cell, e["lines"], gfn,
			{"mouths": e["mouths"]})
		# Too narrow for the grid: where the stream network draws this reach
		# anyway, its strip is the better picture and the area is left out.
		if shape.is_empty() and not bool(e["strip"]):
			shape = WaterAreaMesh.flat_river(poly, gfn)
		if shape.is_empty():
			shape = {"ok": false, "verts": 0}
		return shape
	var lake := WaterAreaMesh.solve_lake(poly, cell)
	if lake.is_empty():
		lake = {"ok": false, "verts": 0}
	return lake


# ---------------------------------------------------------------------------
# Building
# ---------------------------------------------------------------------------

## `opts`: lines (Array of PackedVector2Array, waterway centrelines in
## downstream order: they say where a river leaves), strip_lines (those the
## stream network draws; default all of them), async (solve missing
## shapes on a worker: the node comes back with the old flat lakes and
## whatever rivers are already known, and meta "area_job" holds the AreaJob),
## layers (TerrainEditTiles clones for the worker's ground), height_fn (a
## synthetic ground for tests).
static func build_water_node(waters: Array, elev: PackedFloat32Array, res: int,
		extent_m: float, center_elev: float,
		detail_elev: PackedFloat32Array = PackedFloat32Array(),
		detail_res: int = 0, detail_extent_m: float = 0.0,
		seam_feather_m: float = 0.0, focus: Vector2 = Vector2.ZERO,
		opts: Dictionary = {}) -> Node3D:
	var feather := seam_feather_m if seam_feather_m > 0.0 else DEM_SEAM_FEATHER_M
	last_drawn_areas = []
	var is_async := bool(opts.get("async", false))
	# Overlapping bodies become one, and the cap keeps the ones that matter
	# (big ones and ones near `focus`) instead of the first in file order.
	var level_of := func(poly: PackedVector2Array) -> float:
		var heights := PackedFloat32Array()
		heights.resize(poly.size())
		for i in poly.size():
			heights[i] = _ground_y(poly[i].x, poly[i].y, elev, res, extent_m,
				center_elev, detail_elev, detail_res, detail_extent_m, feather)
		return _water_level(heights)
	waters = OsmWaterClean.draw_list(waters, focus, MAX_BODIES, level_of)
	var ground := Ground.new()
	ground.elev = elev
	ground.res = res
	ground.extent_m = extent_m
	ground.center_elev = center_elev
	ground.detail_elev = detail_elev
	ground.detail_res = detail_res
	ground.detail_extent_m = detail_extent_m
	ground.feather = feather
	var layers_v: Variant = opts.get("layers", null)
	if layers_v is Array:
		ground.layers = layers_v
	else:
		ground.use_static = not is_async
	var height_fn_v: Variant = opts.get("height_fn", null)
	if height_fn_v is Callable:
		ground.fn = height_fn_v
	var lines: Array = opts.get("lines", [])
	var line_boxes: Array = []
	for line_v in lines:
		var line: PackedVector2Array = line_v
		line_boxes.append(_bounds_of(line))
	var strip_lines: Array = opts.get("strip_lines", lines)
	var still: Array = []
	var ponds: Array = []
	var rivers: Array = []
	var probe_specs: Array = []
	var added := 0
	for item in waters:
		if added >= MAX_BODIES:
			break
		if not (item is Dictionary):
			continue
		var poly: PackedVector2Array = item.get("points", PackedVector2Array())
		if poly.size() < 3:
			continue
		if BuildingBuilder.footprint_area_m2(poly) < MIN_AREA_M2:
			continue
		var kind := str(item.get("kind", "water"))
		# A covered centreline (a riverbank polygon already draws this reach) or
		# an underground culvert reach has no open surface of its own.
		if bool(item.get("covered", false)) or bool(item.get("culvert", false)):
			continue
		var ring := WaterAreaMesh.open_ring(poly)
		if ring.size() < 3:
			continue
		if _is_flowing(kind):
			var near_lines: Array = []
			var box := _bounds_of(ring)
			for li in lines.size():
				if (line_boxes[li] as Rect2).intersects(box):
					near_lines.append(lines[li])
			if item.has("centerline"):
				near_lines.append(item["centerline"])
			rivers.append({"flowing": true, "poly": ring, "lines": near_lines,
				"record": not item.has("centerline")})
			added += 1
			continue
		var level_override := TerrainBuilder.variant_to_float(item.get("level_m", NAN), NAN)
		var pond_tag := str(item.get("tag", ""))
		var level := 0.0
		if not is_nan(level_override):
			# Caller-supplied surface level (sculpted ponds tie it to the depth slider).
			level = level_override + SURFACE_OFFSET_M
		else:
			var bank_heights := PackedFloat32Array()
			bank_heights.resize(ring.size())
			for i in ring.size():
				bank_heights[i] = _ground_y(ring[i].x, ring[i].y, elev, res, extent_m,
					center_elev, detail_elev, detail_res, detail_extent_m, feather)
			level = _water_level(bank_heights) + SURFACE_OFFSET_M
		var is_user := bool(item.get("user", false))
		var wants_probe := _wants_reflection_probe(ring, kind, is_user)
		if wants_probe:
			probe_specs.append(_probe_spec_for_poly(ring, level))
		var e := {"flowing": false, "poly": ring, "level": level}
		# A pond whose level the simulation drives gets its OWN mesh, so the
		# loader can move just that plane as the water rises or falls
		# (set_pond_surface_level_by_tag) instead of rebuilding every body.
		if not is_nan(level_override) and not pond_tag.is_empty():
			e["tag"] = pond_tag
			e["built_level"] = level_override
			ponds.append(e)
		else:
			e["record"] = is_nan(level_override) and not is_user
			still.append(e)
		added += 1
	if added == 0:
		return null
	var gfn := Callable(ground, "height")
	var full_fn := func(x: float, z: float) -> float:
		return _ground_y(x, z, elev, res, extent_m, center_elev, detail_elev, detail_res,
			detail_extent_m, feather)
	if ground.fn.is_valid():
		full_fn = func(x: float, z: float) -> float:
			return ground.height(x, z) + _ground_delta(x, z)
	var rings: Array = []
	for e_v in still + ponds + rivers:
		var pr: PackedVector2Array = (e_v as Dictionary)["poly"]
		rings.append([_bounds_of(pr).grow(MOUTH_NEIGHBOUR_M), pr])
	for e_v in rivers:
		var er: Dictionary = e_v
		er["mouths"] = mouths_of(er["poly"], er["lines"], rings, gfn, full_fn)
		er["strip"] = runs_along(er["poly"], strip_lines)
	# Cells, then keys (the memo's), within one node budget.
	var all_entries: Array = []
	all_entries.append_array(still)
	all_entries.append_array(ponds)
	all_entries.append_array(rivers)
	var scale := 1.0
	for _round in 8:
		var nodes := 0
		for e_v in all_entries:
			var e2: Dictionary = e_v
			var c := WaterAreaMesh.cell_for(e2["poly"], bool(e2["flowing"]), focus) * scale
			if bool(e2["flowing"]):
				c = minf(c, maxf(WaterAreaMesh.mean_width(e2["poly"]) * 0.4, WaterAreaMesh.CELL_NARROW_MIN))
			e2["cell"] = WaterAreaMesh.fit_cell(e2["poly"], maxf(roundf(c * 2.0) / 2.0, 1.0))
			nodes += WaterAreaMesh.est_nodes(e2["poly"], float(e2["cell"]))
		if nodes <= MAX_TOTAL_NODES:
			break
		scale *= 1.3
	var shapes := {}
	var work: Array = []
	for e_v in all_entries:
		var e3: Dictionary = e_v
		if bool(e3["flowing"]):
			var extra := PackedByteArray()
			for l_v in e3["lines"]:
				extra.append_array((l_v as PackedVector2Array).to_byte_array())
			extra.append_array((e3["mouths"] as PackedVector3Array).to_byte_array())
			extra.append(1 if bool(e3["strip"]) else 0)
			extra.append_array(WaterAreaMesh.ground_fingerprint(e3["poly"], gfn))
			e3["key"] = WaterAreaMesh.key_for("river", e3["poly"], float(e3["cell"]), extra)
		else:
			e3["key"] = WaterAreaMesh.key_for("lake", e3["poly"], float(e3["cell"]))
		var known: Variant = WaterAreaMesh.memo_get(str(e3["key"]))
		if known != null:
			shapes[str(e3["key"])] = known
		else:
			work.append(e3)
	var plan := {"still": still, "ponds": ponds, "rivers": rivers}
	var job: AreaJob = null
	if not work.is_empty():
		if is_async:
			job = AreaJob.new()
			job.work = work
			job.ground = ground
			job.plan = plan
			job.results = shapes.duplicate()
		else:
			for e_v in work:
				var e4: Dictionary = e_v
				var shape := solve_entry(e4, ground)
				shapes[str(e4["key"])] = shape
				WaterAreaMesh.memo_put(str(e4["key"]), shape)
	var asm := _assemble(plan, shapes)
	var root := Node3D.new()
	root.name = "Water"
	_apply_assembly(root, asm)
	_attach_reflection_probes(root, probe_specs)
	last_drawn_areas = asm["areas"]
	if job != null:
		job.root = root
		job.areas = asm["areas"]
		root.set_meta("area_job", job)
		job.start()
	return root


## The solves landed: swaps the real surfaces into `root` (the old flat lakes
## and the memoised rivers are replaced) and returns the full list of drawn
## areas. Call on the main thread, after `job.is_done()`.
static func finish_job(root: Node3D, job: AreaJob) -> Array:
	job.wait()
	if root == null or not is_instance_valid(root):
		return []
	var asm := _assemble(job.plan, job.results)
	_apply_assembly(root, asm)
	job.areas = asm["areas"]
	last_drawn_areas = job.areas
	root.remove_meta("area_job")
	return job.areas


static func _bounds_of(pts: PackedVector2Array) -> Rect2:
	if pts.is_empty():
		return Rect2()
	var lo := pts[0]
	var hi := pts[0]
	for p in pts:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	return Rect2(lo, hi - lo)


## The shape for an entry: the job's result, else the memo; {} while it is
## still being solved.
static func _shape_of(e: Dictionary, shapes: Dictionary) -> Dictionary:
	var key := str(e["key"])
	var v: Variant = shapes.get(key, null)
	if v == null:
		v = WaterAreaMesh.memo_get(key)
	return v if v is Dictionary else {}


## Mesh arrays and drawn-area records for everything known so far.
static func _assemble(plan: Dictionary, shapes: Dictionary) -> Dictionary:
	var areas: Array = []
	var still_list: Array = []
	for e_v in plan["still"]:
		var e: Dictionary = e_v
		var shape := _lake_shape(e, shapes)
		if shape.is_empty():
			continue
		still_list.append({"shape": shape, "level": float(e["level"])})
		if bool(e.get("record", false)):
			areas.append(OsmWaterClean.area_record(e["poly"],
				PackedFloat32Array([float(e["level"])])))
	var pond_list: Array = []
	for e_v in plan["ponds"]:
		var e2: Dictionary = e_v
		var shape2 := _lake_shape(e2, shapes)
		if shape2.is_empty():
			continue
		pond_list.append({"tag": str(e2["tag"]), "built_level": float(e2["built_level"]),
			"arrays": WaterAreaMesh.still_arrays([{"shape": shape2, "level": float(e2["level"])}])})
	var small: Array = []
	var river_groups: Array = []
	var pending := 0
	for e_v in plan["rivers"]:
		var e3: Dictionary = e_v
		var shape3 := _shape_of(e3, shapes)
		if shape3.is_empty():
			pending += 1
			continue
		if not bool(shape3.get("ok", false)):
			continue
		# A sliver laid on the ground (no grid) is no reason for a strip to yield.
		var grid: Dictionary = shape3.get("grid", {})
		if bool(e3.get("record", false)) and not grid.is_empty():
			areas.append(OsmWaterClean.area_record(e3["poly"], PackedFloat32Array(), grid))
		if int(shape3["verts"]) >= WaterAreaMesh.SMALL_BODY_VERTS:
			river_groups.append(shape3["arrays"])
		else:
			small.append(shape3)
	# Small bodies share a mesh (a draw call each adds up in a city of canals).
	var batch: Array = []
	var batch_v := 0
	for s_v in small:
		var s: Dictionary = s_v
		if batch_v + int(s["verts"]) > WaterAreaMesh.MESH_VERTS_MAX and not batch.is_empty():
			river_groups.append(_concat_rivers(batch))
			batch = []
			batch_v = 0
		batch.append(s)
		batch_v += int(s["verts"])
	if not batch.is_empty():
		river_groups.append(_concat_rivers(batch))
	return {"still": WaterAreaMesh.still_arrays(still_list) if not still_list.is_empty() else [],
		"ponds": pond_list, "rivers": river_groups, "areas": areas, "pending": pending}


static func _concat_rivers(batch: Array) -> Array:
	if batch.size() == 1:
		return (batch[0] as Dictionary)["arrays"]
	var list: Array = []
	for s_v in batch:
		list.append((s_v as Dictionary)["arrays"])
	return WaterAreaMesh.concat_arrays(list)


## Where a carved stream channel enters or leaves `ring`: its crossings with
## the `lines`, at the height the water has there (the channel's bed as drawn,
## `full_fn`, plus a little). Crossings into another water area are left out
## (`rings` = [[grown box, ring], ...]): the river carries on there. The height is
## rounded to 10 cm so slow erosion does not re-solve the river.
static func mouths_of(ring: PackedVector2Array, lines: Array, rings: Array,
		base_fn: Callable, full_fn: Callable) -> PackedVector3Array:
	var out := PackedVector3Array()
	for line_v in lines:
		var line: PackedVector2Array = line_v
		if line.size() < 2:
			continue
		for piece_v in Geometry2D.intersect_polyline_with_polygon(line, ring):
			var piece: PackedVector2Array = piece_v
			if piece.size() < 2:
				continue
			for p in [piece[0], piece[piece.size() - 1]]:
				if out.size() >= MOUTHS_MAX:
					return out
				if not _on_outline(ring, p) or _meets_other(ring, rings, p):
					continue
				var bed: float = full_fn.call(p.x, p.y)
				var base: float = base_fn.call(p.x, p.y)
				if base - bed < MOUTH_MIN_CUT_M:
					continue
				out.append(Vector3(p.x, roundf((bed + MOUTH_DEPTH_M) * 10.0) / 10.0, p.y))
	return out


static func _on_outline(ring: PackedVector2Array, p: Vector2) -> bool:
	for i in ring.size():
		var q := Geometry2D.get_closest_point_to_segment(p, ring[i], ring[(i + 1) % ring.size()])
		if q.distance_squared_to(p) < 0.25:
			return true
	return false


static func _meets_other(ring: PackedVector2Array, rings: Array, p: Vector2) -> bool:
	for r_v in rings:
		if not (r_v[0] as Rect2).has_point(p) or r_v[1] == ring:
			continue
		for k in 8:
			var q := p + Vector2.from_angle(TAU * float(k) / 8.0) * MOUTH_NEIGHBOUR_M
			if Geometry2D.is_point_in_polygon(q, r_v[1]):
				return true
	return false


## Does a stream the network draws run along most of this reach?
static func runs_along(ring: PackedVector2Array, lines: Array) -> bool:
	var perim := 0.0
	for i in ring.size():
		perim += ring[i].distance_to(ring[(i + 1) % ring.size()])
	var box := _bounds_of(ring)
	var inside := 0.0
	for line_v in lines:
		var line: PackedVector2Array = line_v
		if line.size() < 2 or not _bounds_of(line).grow(0.1).intersects(box):
			continue
		for piece_v in Geometry2D.intersect_polyline_with_polygon(line, ring):
			var piece: PackedVector2Array = piece_v
			for i in piece.size() - 1:
				inside += piece[i].distance_to(piece[i + 1])
	# A long body is about half its perimeter long.
	return inside > 0.25 * perim


## A still body's shape: the grid, or the old ear-clipped outline while it is
## being solved or when the grid cannot take it.
static func _lake_shape(e: Dictionary, shapes: Dictionary) -> Dictionary:
	var shape := _shape_of(e, shapes)
	if bool(shape.get("ok", false)):
		return shape
	if not e.has("flat"):
		e["flat"] = WaterAreaMesh.flat_shape(e["poly"])
	return e["flat"]


static func _mesh_from(arrays: Array) -> ArrayMesh:
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


## Puts an assembly into `root`, making the nodes the first time and swapping
## their meshes after: WaterSurface (every ordinary lake), one PondSurface per
## level-driven pond, RiverSurface* (flowing areas).
static func _apply_assembly(root: Node3D, asm: Dictionary) -> void:
	var still_arrays: Array = asm["still"]
	if not still_arrays.is_empty():
		var mi := root.get_node_or_null("WaterSurface") as MeshInstance3D
		if mi == null:
			mi = MeshInstance3D.new()
			mi.name = "WaterSurface"
			mi.material_override = _make_water_material()
			mi.layers = WATER_RENDER_LAYER
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(mi)
			root.move_child(mi, 0)
		mi.mesh = _mesh_from(still_arrays)
	for p_v in asm["ponds"]:
		var p: Dictionary = p_v
		var node: MeshInstance3D = null
		for c in root.get_children():
			if c is MeshInstance3D and str(c.get_meta("pond_tag", "")) == str(p["tag"]):
				node = c
				break
		if node == null:
			node = MeshInstance3D.new()
			node.name = "PondSurface"
			node.material_override = _make_water_material()
			node.layers = WATER_RENDER_LAYER
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.set_meta("pond_tag", str(p["tag"]))
			node.set_meta("built_level_m", float(p["built_level"]))
			root.add_child(node)
		node.mesh = _mesh_from(p["arrays"])
	# Rivers: all of them are rebuilt (a group may have grown).
	for c in root.get_children():
		if str(c.name).begins_with(RIVER_NODE_PREFIX):
			root.remove_child(c)
			c.free()
	var k := 0
	for arrays_v in asm["rivers"]:
		var rmi := MeshInstance3D.new()
		rmi.name = RIVER_NODE_PREFIX if k == 0 else "%s%d" % [RIVER_NODE_PREFIX, k + 1]
		rmi.mesh = _mesh_from(arrays_v)
		rmi.material_override = _make_river_material()
		rmi.layers = WATER_RENDER_LAYER
		rmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(rmi)
		k += 1


## Re-capture all water reflection probes (call after vegetation finishes loading).
static func refresh_reflection_probes(water_root: Node3D) -> void:
	if water_root == null:
		return
	var probes := water_root.get_node_or_null("WaterProbes")
	if probes == null:
		return
	for child in probes.get_children():
		if child is ReflectionProbe:
			_request_reflection_probe_update(child as ReflectionProbe)


## Godot 4.6 UPDATE_ONCE probes re-capture only when their transform changes
## (no queue_update/deferred_update API yet). A sub-centimetre nudge is invisible
## but forces a fresh cubemap after trees/terrain finish loading.
static func _request_reflection_probe_update(probe: ReflectionProbe) -> void:
	if probe == null:
		return
	if probe.has_method("queue_update"):
		probe.call("queue_update")
		return
	var step := 0.002
	var n := int(probe.get_meta("_refresh_nudge", 0)) + 1
	probe.set_meta("_refresh_nudge", n)
	probe.position += Vector3(step * float(n), 0.0, 0.0)


static func _wants_reflection_probe(poly: PackedVector2Array, kind: String,
		force_user: bool = false) -> bool:
	if kind in WATERWAY_KINDS:
		return false
	# Player-sculpted ponds always get a probe so they match OSM lake look.
	if force_user:
		return BuildingBuilder.footprint_area_m2(poly) >= MIN_AREA_M2
	if BuildingBuilder.footprint_area_m2(poly) < MIN_PROBE_AREA_M2:
		return false
	var aabb := _poly_aabb(poly)
	var short_side := maxf(minf(aabb["width"], aabb["depth"]), 1.0)
	var long_side := maxf(aabb["width"], aabb["depth"])
	if long_side / short_side > PROBE_MAX_ASPECT:
		return false
	return true


static func _attach_reflection_probes(root: Node3D, specs: Array) -> void:
	if specs.is_empty():
		return
	var probes_root := Node3D.new()
	probes_root.name = "WaterProbes"
	root.add_child(probes_root)
	# Reserve the limited probe budget for the largest bodies (biggest visual
	# payoff) rather than whichever happened to come first in OSM order.
	var ordered := specs.duplicate()
	ordered.sort_custom(func(a, b) -> bool: return _probe_footprint(a) > _probe_footprint(b))
	var count := 0
	for spec_v in ordered:
		if count >= MAX_REFLECTION_PROBES:
			break
		if not (spec_v is Dictionary):
			continue
		var spec: Dictionary = spec_v
		var probe := _make_reflection_probe(spec)
		probes_root.add_child(probe)
		count += 1


## Footprint area (m²) of a probe spec, used to rank probes when over budget.
static func _probe_footprint(spec_v) -> float:
	if not (spec_v is Dictionary):
		return 0.0
	var size: Vector3 = (spec_v as Dictionary).get("size", Vector3.ZERO)
	return size.x * size.z


static func _make_reflection_probe(spec: Dictionary) -> ReflectionProbe:
	var center: Vector3 = spec.get("center", Vector3.ZERO)
	var size: Vector3 = spec.get("size", Vector3(16.0, PROBE_HEIGHT_M, 16.0))
	var horiz := maxf(size.x, size.z)
	var probe := ReflectionProbe.new()
	probe.name = "LakeReflection"
	probe.position = center + Vector3(0.0, size.y * 0.5, 0.0)
	probe.size = size
	# Box projection parallax-maps to the probe AABB; at grazing angles the box
	# faces read as bright white rectangles around each lake from drone view.
	probe.box_projection = false
	probe.enable_shadows = false
	probe.interior = false
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.intensity = 1.0
	probe.max_distance = horiz * 0.75
	probe.origin_offset = Vector3(0.0, -size.y * 0.15, 0.0)
	probe.blend_distance = clampf(horiz * 0.42, 18.0, 96.0)
	probe.cull_mask = PROBE_CAPTURE_LAYERS & ~WATER_RENDER_LAYER
	return probe


static func _probe_spec_for_poly(poly: PackedVector2Array, level: float) -> Dictionary:
	var aabb := _poly_aabb(poly)
	var width := maxf(float(aabb["width"]) + PROBE_MARGIN_M * 2.0, PROBE_MIN_EXTENT_M)
	var depth := maxf(float(aabb["depth"]) + PROBE_MARGIN_M * 2.0, PROBE_MIN_EXTENT_M)
	return {
		"center": Vector3(float(aabb["cx"]), level, float(aabb["cz"])),
		"size": Vector3(width, PROBE_HEIGHT_M, depth),
	}


static func _poly_aabb(poly: PackedVector2Array) -> Dictionary:
	var min_x := poly[0].x
	var max_x := poly[0].x
	var min_z := poly[0].y
	var max_z := poly[0].y
	for p in poly:
		min_x = minf(min_x, p.x)
		max_x = maxf(max_x, p.x)
		min_z = minf(min_z, p.y)
		max_z = maxf(max_z, p.y)
	return {
		"cx": (min_x + max_x) * 0.5,
		"cz": (min_z + max_z) * 0.5,
		"width": max_x - min_x,
		"depth": max_z - min_z,
	}



## Signed lateral position on a buffered waterway ribbon: UV2.x = −1..1 across
## the channel, UV2.y = nominal half-width (m) used when the mesh was built.
static func _ribbon_lateral_uv2(p: Vector2, centerline: PackedVector2Array,
		half_w: float) -> Vector2:
	if centerline.size() < 2 or half_w <= 0.01:
		return Vector2(0.0, maxf(half_w, 1.0))
	var best_dist_sq := INF
	var best_signed := 0.0
	for i in range(centerline.size() - 1):
		var a := centerline[i]
		var b := centerline[i + 1]
		var seg := b - a
		var len_sq := seg.length_squared()
		if len_sq < 1e-8:
			continue
		var t := clampf((p - a).dot(seg) / len_sq, 0.0, 1.0)
		var closest := a + seg * t
		var d_vec := p - closest
		var dist_sq := d_vec.length_squared()
		if dist_sq >= best_dist_sq:
			continue
		best_dist_sq = dist_sq
		var tangent := seg / sqrt(len_sq)
		var normal := Vector2(-tangent.y, tangent.x)
		var signed := d_vec.dot(normal)
		best_signed = (1.0 if signed >= 0.0 else -1.0) * sqrt(dist_sq)
	return Vector2(clampf(best_signed / half_w, -1.0, 1.0), half_w)


## Push weather-driven flow uniforms to still + river water materials.
static func apply_flow_visuals(root: Node3D, width_scale: float, level_m: float,
		speed_scale: float, churn: float, water_alpha: float) -> void:
	if root == null:
		return
	var still := root.get_node_or_null("WaterSurface") as MeshInstance3D
	if still != null and still.material_override is ShaderMaterial:
		var mat := still.material_override as ShaderMaterial
		mat.set_shader_parameter("flow_level_m", level_m)
		mat.set_shader_parameter("flow_churn", churn)
		mat.set_shader_parameter("water_alpha", water_alpha)
	for c in root.get_children():
		if not (c is MeshInstance3D) or not str(c.name).begins_with(RIVER_NODE_PREFIX):
			continue
		var river := c as MeshInstance3D
		if river.material_override is ShaderMaterial:
			var mat2 := river.material_override as ShaderMaterial
			mat2.set_shader_parameter("flow_width_scale", width_scale)
			mat2.set_shader_parameter("flow_level_m", level_m)
			mat2.set_shader_parameter("flow_speed_scale", speed_scale)
			mat2.set_shader_parameter("flow_churn", churn)
			mat2.set_shader_parameter("water_alpha", water_alpha)


## Level near the basin floor (low percentile of bank heights), robust to a single
## abnormally low DEM sample on the shoreline.
static func _water_level(heights: PackedFloat32Array) -> float:
	var n := heights.size()
	if n == 0:
		return 0.0
	var sorted := heights.duplicate()
	sorted.sort()
	var idx := int(round(LEVEL_PERCENTILE * float(n - 1)))
	idx = clampi(idx, 0, n - 1)
	return sorted[idx]


## Terrain height at a world XZ, edits included (ground_delta_fn). See _ground_base.
static func _ground_y(x: float, z: float, elev: PackedFloat32Array, res: int,
		extent_m: float, center_elev: float,
		detail_elev: PackedFloat32Array, detail_res: int, detail_extent_m: float,
		seam_feather_m: float = DEM_SEAM_FEATHER_M) -> float:
	return _ground_base(x, z, elev, res, extent_m, center_elev, detail_elev,
		detail_res, detail_extent_m, seam_feather_m) + _ground_delta(x, z)


## The DEM height at a world XZ with no edits. Inside the hi-res patch it uses the
## detail grid, but within DEM_SEAM_FEATHER_M of the patch edge it cross-fades to
## the base grid so a river (or shoreline) crossing the seam doesn't step where the
## two DEMs disagree — the ~10 m "hover at the boundary" artefact. Outside the patch
## it's the base grid. (Pure: the river solve calls it on a worker.)
## `as_drawn` = the terrain meshes themselves, as a river must meet them: the patch
## right up to its edge (its grid is already blended into the far one), the far
## terrain's own triangles beyond it.
static func _ground_base(x: float, z: float, elev: PackedFloat32Array, res: int,
		extent_m: float, center_elev: float,
		detail_elev: PackedFloat32Array, detail_res: int, detail_extent_m: float,
		seam_feather_m: float = DEM_SEAM_FEATHER_M, as_drawn: bool = false) -> float:
	var coarse_h := 0.0
	if as_drawn:
		coarse_h = mesh_height(elev, res, extent_m, center_elev, x, z)
	else:
		coarse_h = TerrainBuilder.height_at_world_xz(elev, res, extent_m, center_elev, x, z)
	if detail_elev.is_empty() or detail_res <= 1 or detail_extent_m <= 0.0:
		return coarse_h
	var half_d := detail_extent_m * 0.5
	if absf(x) > half_d or absf(z) > half_d:
		return coarse_h
	var detail_h := TerrainBuilder.height_at_world_xz(
		detail_elev, detail_res, detail_extent_m, center_elev, x, z)
	var edge_dist := half_d - maxf(absf(x), absf(z))
	if as_drawn or edge_dist >= seam_feather_m:
		return detail_h
	var t := clampf(edge_dist / seam_feather_m, 0.0, 1.0)
	return lerpf(coarse_h, detail_h, t)


## The height of the two triangles TerrainBuilder.build_mesh() draws in a cell of
## `elev`. The far terrain's cells are over 100 m wide, and on a hillside its
## triangles stand metres off the bilinear height: a river fitted to that one
## disappears under the ground you see.
static func mesh_height(elev: PackedFloat32Array, res: int, extent_m: float,
		center_elev: float, x: float, z: float) -> float:
	if res < 2 or elev.size() < res * res or extent_m <= 0.0:
		return 0.0
	var k := float(res - 1) / extent_m
	var fx := clampf((x + extent_m * 0.5) * k, 0.0, float(res - 1))
	var fz := clampf((z + extent_m * 0.5) * k, 0.0, float(res - 1))
	var c := mini(int(fx), res - 2)
	var r := mini(int(fz), res - 2)
	fx -= float(c)
	fz -= float(r)
	var i := r * res + c
	var hr := elev[i + 1]
	var hd := elev[i + res]
	if fx + fz <= 1.0:
		return elev[i] + fx * (hr - elev[i]) + fz * (hd - elev[i]) - center_elev
	var hg := elev[i + res + 1]
	return hg + (1.0 - fx) * (hd - hg) + (1.0 - fz) * (hr - hg) - center_elev


static func _ground_delta(x: float, z: float) -> float:
	if not ground_delta_fn.is_valid():
		return 0.0
	return float(ground_delta_fn.call(x, z))





static func _make_water_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = WATER_SHADER
	return mat


static func _make_river_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = RIVER_SHADER
	return mat
