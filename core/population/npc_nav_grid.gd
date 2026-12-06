class_name NpcNavGrid
extends RefCounted

## Walkable grid for NPC pathfinding (POPULATION_PLAN.md Tier 3a).
##
## A person-scale raster over the part of the site people actually use: the
## bounding box of every tagged space plus the habitat, padded. Each cell
## stores the walkable surface height, a slope reading, and flags. Phase 3b
## runs A* over it; 3c adds building walls/doors and upper layers.
##
## THE STALL TRAP — read before changing the bake. `ConduitAStar`'s header
## records that per-cell ground fetches caused GPU TDR and multi-second
## stalls, which is why it flattened its entire grid to one Y band. We need
## real heights, so instead the bake is CHUNKED across frames via
## `bake_step(budget)` and callers must never sample terrain inside a
## population tick. Until `is_ready()`, agents keep using straight-line
## movement — the sim never blocks on the bake.
##
## SLOPE vs STEPS — the subtle bit. At 0.75 m cells, the height difference
## between two ADJACENT cells is not a terrain grade, it is a step: a 1.2 m
## step onto a deck reads as 58° across one cell, which would strand people at
## the bottom of it. So:
##   * cell slope is a CENTRAL DIFFERENCE over ±SLOPE_BASELINE_CELLS — a 3 m
##     span, roughly two strides — which measures real terrain grade and
##     smooths out local features. A single 1.2 m step reads 21.8° (walkable);
##     a genuine cliff still reads 80°+ and blocks. Props and building walls
##     are stamped explicitly, so leniency here does not let people walk
##     through solid objects.
##   * per-move step limits (STEP_UP_M / STEP_DOWN_M) are applied at
##     CONNECTION time in 3b, never as a cell flag.
## Note that widening the baseline cannot rescue a SUSTAINED steep grade: a
## ladder at 58° reads 58° at any baseline, and is correctly refused.
## Getting this backwards is exactly the "NPCs get stuck on stairs" failure.
##
## Testability: `begin_bake` takes a `height_fn: Callable(x, z) -> float` and
## plain polygons, so the whole class runs headless on synthetic terrain with
## no scene, no terrain loader and no physics.

## Person-scale. Deliberately finer than ConduitAStar.CELL_M (2.5 m): a
## doorway is ~1 m wide, and at 1.5 m cells a door either vanishes or becomes
## a 3 m hole.
const CELL_M := 0.75
const REGION_PAD_M := 30.0
const MIN_REGION_HALF_M := 20.0
const MAX_REGION_HALF_M := 300.0
const MAX_CELLS_AXIS := 900          # hard cap; 900 * 0.75 m = 675 m
const MAX_LAYERS := 3

## Bake budget per call. ~71k cells (a 200 m region) lands in ~35 frames.
const CELLS_PER_FRAME := 2000
## The layer pass scans this many cells per probe it is allowed — skipping a
## non-structure cell costs nothing, so the scan should race ahead.
const LAYER_SCAN_RATIO := 40

## A cell whose terrain grade over the baseline exceeds this is a cliff.
## NOT a step limit — see the header.
const MAX_SLOPE_DEG := 50.0
## Central difference half-width in cells: the measured span is twice this,
## i.e. 2 * 2 * 0.75 m = 3 m.
const SLOPE_BASELINE_CELLS := 2

# --- cell flags (bitmask) ---------------------------------------------------
const F_BLOCKED := 1 << 0
const F_WALL := 1 << 1        # building wall band (3c)
const F_INTERIOR := 1 << 2    # inside a building footprint (3c)
const F_DOOR := 1 << 3        # punched opening (3c)
const F_STRUCTURE := 1 << 4   # prop/building volume — where extra layers live
const F_WATER := 1 << 5
const F_STEEP := 1 << 6
## A fire's no-go perimeter (an effigy burn). Its own bit so clearing it can
## never wipe a REAL obstacle inside the circle — the perimeter used to be
## stamped as F_BLOCKED, and clearing it unblocked the structure itself and
## every prop standing within the old radius.
const F_FIRE := 1 << 7
## Anything that stops a person: the static obstacles plus a live fire.
const BLOCKING := F_BLOCKED | F_FIRE

enum Phase { IDLE, HEIGHT, SLOPE, OBSTACLES, LAYERS, DONE, HEIGHT_PRI, SLOPE_PRI, LATE }

var origin := Vector2.ZERO    # world XZ of cell (0,0)'s CORNER
var cell_m := CELL_M
var nx := 0
var nz := 0
var layers := 1

var _height := PackedFloat32Array()
## Layer-0 ground before any house floor was laid over it (empty = none were:
## then `_height` layer 0 IS the ground and every elevation reads as before).
var _ground0 := PackedFloat32Array()
## Cells of layer 0 under a house's floor: index -> the floor's height.
var _floor_cells := {}
var _flags := PackedByteArray()
var _slope := PackedFloat32Array()   # degrees, per column (layer-independent)
## Every column whose slope was written within STEEP_NEAR_DEG of the limit (a
## superset of the steep ones, duplicates allowed): a reusing bake re-marks
## steepness from these instead of testing every column.
var _steep_near := PackedInt32Array()
const STEEP_NEAR_DEG := 0.01
var _phase: int = Phase.IDLE
var _cursor := 0
var _height_fn := Callable()
var _obstacles: Array = []
var _obstacle_i := 0
var _surfaces_fn := Callable()
var _fingerprint := ""
## Obstacles that stamp ONE layer above the ground (an upper storey's walls),
## done after the upper surfaces exist. Index of the next one to do.
var _late_i := 0
var _has_late := false


# --- region -----------------------------------------------------------------

## Size the grid to cover `points` (tagged spaces + the habitat home) padded by
## REGION_PAD_M. Returns false when there is nothing to cover.
func configure_for_points(points: PackedVector2Array, cell := CELL_M) -> bool:
	if points.is_empty():
		return false
	var lo := points[0]
	var hi := points[0]
	for p in points:
		lo.x = minf(lo.x, p.x)
		lo.y = minf(lo.y, p.y)
		hi.x = maxf(hi.x, p.x)
		hi.y = maxf(hi.y, p.y)
	var center := (lo + hi) * 0.5
	var half := maxf(maxf(hi.x - lo.x, hi.y - lo.y) * 0.5 + REGION_PAD_M, MIN_REGION_HALF_M)
	half = minf(half, MAX_REGION_HALF_M)
	return configure_region(center, half, cell)


func configure_region(center: Vector2, half_extent_m: float, cell := CELL_M) -> bool:
	cell_m = maxf(cell, 0.05)
	var n := clampi(int(ceil(half_extent_m * 2.0 / cell_m)), 2, MAX_CELLS_AXIS)
	nx = n
	nz = n
	layers = 1
	origin = center - Vector2(1.0, 1.0) * (float(n) * cell_m * 0.5)
	_height = PackedFloat32Array()
	_flags = PackedByteArray()
	_slope = PackedFloat32Array()
	_steep_near = PackedInt32Array()
	_phase = Phase.IDLE
	return true


func cell_count() -> int:
	return nx * nz


# --- addressing --------------------------------------------------------------

func in_bounds(ix: int, iz: int) -> bool:
	return ix >= 0 and iz >= 0 and ix < nx and iz < nz


func idx(ix: int, iz: int, layer: int = 0) -> int:
	return (layer * nz + iz) * nx + ix


## Cell containing a world XZ point. May be out of bounds — check in_bounds.
func cell_of(world_xz: Vector2) -> Vector2i:
	return Vector2i(
		int(floor((world_xz.x - origin.x) / cell_m)),
		int(floor((world_xz.y - origin.y) / cell_m)))


## World XZ of a cell's centre.
func center_of(ix: int, iz: int) -> Vector2:
	return origin + Vector2((float(ix) + 0.5) * cell_m, (float(iz) + 0.5) * cell_m)


func contains_world(world_xz: Vector2) -> bool:
	var c := cell_of(world_xz)
	return in_bounds(c.x, c.y)


# --- bake --------------------------------------------------------------------

## `obstacles`: [{poly: PackedVector2Array, flags: int, band_m: float}].
## `band_m` > 0 stamps only a band around the polygon EDGES (walls), leaving
## the interior clear; 0 stamps the polygon solid.
## `surfaces_fn(x, z) -> PackedFloat32Array` returns any walkable surfaces
## ABOVE the ground at that point (deck levels, upper floors). Supplying it
## allocates MAX_LAYERS layers; without it the grid is single-layer.
func begin_bake(height_fn: Callable, obstacles: Array = [], fp: String = "",
		surfaces_fn: Callable = Callable()) -> void:
	if nx == 0 or nz == 0:
		return
	_surfaces_fn = surfaces_fn
	layers = MAX_LAYERS if surfaces_fn.is_valid() else 1
	var n := nx * nz * layers
	_height = PackedFloat32Array()
	_height.resize(n)
	_ground0 = PackedFloat32Array()
	_floor_cells = {}
	_flags = PackedByteArray()
	_flags.resize(nx * nz)
	_slope = PackedFloat32Array()
	_slope.resize(nx * nz)
	_steep_near = PackedInt32Array()
	# Upper layers start blocked; _step_layers opens the ones that turn out to
	# have a real surface. Otherwise agents could path through thin air.
	# (Filled natively: a per-byte loop over 1.6M cells was 16 ms.)
	if layers > 1:
		var upper := PackedByteArray()
		upper.resize((layers - 1) * nx * nz)
		upper.fill(F_BLOCKED)
		_flags.append_array(upper)
	_height_fn = height_fn
	_obstacles = obstacles
	_obstacle_i = 0
	_late_i = 0
	_has_late = false
	for o in obstacles:
		if _is_late(o):
			_has_late = true
			break
	_fingerprint = fp
	_cursor = 0
	_arm_priority()
	reused_ground = false


## True when `other` covers the same cells (same origin, cell size and
## dimensions), so its height and slope arrays describe this grid's ground.
func same_lattice(other: NpcNavGrid) -> bool:
	return other != null and other.nx == nx and other.nz == nz \
			and is_equal_approx(other.cell_m, cell_m) \
			and other.origin.distance_squared_to(origin) < 1e-6


## Start a bake that REUSES a finished grid's ground: the HEIGHT and SLOPE
## phases are copied (the terrain has not moved — a prop was placed, a camp
## repainted, a space tagged) and the bake resumes at OBSTACLES. On a festival
## site the height pass is 600k terrain queries at ~2.8 ms a frame for two
## minutes; without this every placed prop paid it again. The caller decides
## the ground is unchanged (the bridge's terrain fingerprint); `prev` must be
## ready and on the same lattice, else this falls back to a full bake.
func begin_bake_reusing(prev: NpcNavGrid, height_fn: Callable, obstacles: Array = [],
		fp: String = "", surfaces_fn: Callable = Callable()) -> void:
	if prev == null or not prev.is_ready() or not same_lattice(prev):
		begin_bake(height_fn, obstacles, fp, surfaces_fn)
		return
	begin_bake(height_fn, obstacles, fp, surfaces_fn)
	reused_ground = true
	# The copied ground is already complete. A priority window would send the
	# obstacle pass back into a second height walk.
	_pri_ix1 = -1
	_path_ix1 = -1
	_priority_ready = false
	# Copied natively, and steepness re-marked only on the columns the old
	# grid wrote near the limit (tested on the stored value, as before): a
	# per-column loop here was ~77 ms on a 900 x 900 grid, one frame each
	# time a prop was placed or a camp repainted.
	var cols := nx * nz
	# A house's floor laid over the old ground is not the ground: take the
	# ground itself (the obstacle pass lays the floors again).
	var h := prev._ground0.slice(0, cols) if not prev._ground0.is_empty() else prev._height.slice(0, cols)
	h.resize(nx * nz * layers)
	_height = h
	_slope = prev._slope.slice(0, cols)
	_steep_near = prev._steep_near.duplicate()
	for i in _steep_near:
		if _slope[i] > MAX_SLOPE_DEG:
			_flags[i] = _flags[i] | F_STEEP | F_BLOCKED
	_cursor = 0
	_obstacle_i = 0
	if _obstacles.is_empty():
		_phase = Phase.LAYERS if _surfaces_fn.is_valid() else _after_layers()
	else:
		_phase = Phase.OBSTACLES


## Whether this grid skipped its own height pass (see begin_bake_reusing).
var reused_ground := false

## First window baked, around the player, so people near camp can path while
## the rest of a festival-sized grid is still sampling terrain. A 640k-cell
## height pass used to take ~4.4 minutes of straight-line walking through
## tents. The window is empty (ix1 < ix0) when it would cover almost the
## whole grid — then the ordinary row-major bake is the whole job.
const PRIORITY_HALF_M := 80.0
var _pri_center := Vector2(INF, INF)
var _pri_half := PRIORITY_HALF_M
var _pri_ix0 := 0
var _pri_iz0 := 0
var _pri_ix1 := -1
var _pri_iz1 := -1
## Pathable inset of the height window: slope needs SLOPE_BASELINE_CELLS of
## already-sampled neighbours, so the outer ring is height-only.
var _path_ix0 := 0
var _path_iz0 := 0
var _path_ix1 := -1
var _path_iz1 := -1
var _pri_cursor := 0
var _priority_ready := false


## Bake this disc first. Call after configure_*, before begin_bake.
func set_priority_center(world_xz: Vector2, half_m: float = PRIORITY_HALF_M) -> void:
	_pri_center = world_xz
	_pri_half = maxf(half_m, cell_m * 4.0)


func priority_ready() -> bool:
	return _priority_ready


## Both ends sit in the window that already has heights, slopes and obstacles.
func priority_covers(a: Vector2, b: Vector2) -> bool:
	if not _priority_ready:
		return false
	var ca := cell_of(a)
	var cb := cell_of(b)
	return _in_path_rect(ca.x, ca.y) and _in_path_rect(cb.x, cb.y)


func _in_height_rect(ix: int, iz: int) -> bool:
	return _pri_ix1 >= _pri_ix0 and ix >= _pri_ix0 and ix <= _pri_ix1 \
			and iz >= _pri_iz0 and iz <= _pri_iz1


func _in_path_rect(ix: int, iz: int) -> bool:
	return _path_ix1 >= _path_ix0 and ix >= _path_ix0 and ix <= _path_ix1 \
			and iz >= _path_iz0 and iz <= _path_iz1


func _arm_priority() -> void:
	_priority_ready = false
	_pri_cursor = 0
	_pri_ix1 = -1
	_path_ix1 = -1
	_phase = Phase.HEIGHT
	if not is_finite(_pri_center.x) or nx < 4:
		return
	var margin := SLOPE_BASELINE_CELLS
	var c := cell_of(_pri_center)
	var rad := int(ceil(_pri_half / cell_m)) + margin
	var ix0 := clampi(c.x - rad, 0, nx - 1)
	var ix1 := clampi(c.x + rad, 0, nx - 1)
	var iz0 := clampi(c.y - rad, 0, nz - 1)
	var iz1 := clampi(c.y + rad, 0, nz - 1)
	var cells := (ix1 - ix0 + 1) * (iz1 - iz0 + 1)
	# A window that is basically the whole grid gains nothing by going first.
	if cells <= 0 or cells * 10 >= nx * nz * 9:
		return
	var px0 := clampi(ix0 + margin, 0, nx - 1)
	var pz0 := clampi(iz0 + margin, 0, nz - 1)
	var px1 := clampi(ix1 - margin, 0, nx - 1)
	var pz1 := clampi(iz1 - margin, 0, nz - 1)
	if px1 < px0 or pz1 < pz0:
		return
	_pri_ix0 = ix0
	_pri_iz0 = iz0
	_pri_ix1 = ix1
	_pri_iz1 = iz1
	_path_ix0 = px0
	_path_iz0 = pz0
	_path_ix1 = px1
	_path_iz1 = pz1
	_phase = Phase.HEIGHT_PRI


func _open_priority_then_rest() -> void:
	_priority_ready = true
	_cursor = 0
	_phase = Phase.HEIGHT


## Advance the bake by at most `budget` cells. Returns true once ready.
## Callers drive this from a frame/tick callback — never in a hot loop.
func bake_step(budget: int = CELLS_PER_FRAME) -> bool:
	match _phase:
		Phase.DONE:
			return true
		Phase.IDLE:
			return false
		Phase.HEIGHT:
			_step_height(budget)
		Phase.SLOPE:
			_step_slope(budget)
		Phase.OBSTACLES:
			_step_obstacles(budget)
		Phase.LAYERS:
			_step_layers(budget)
		Phase.HEIGHT_PRI:
			_step_priority(budget, false)
		Phase.SLOPE_PRI:
			_step_priority(budget, true)
		Phase.LATE:
			_step_late()
	return _phase == Phase.DONE


## Run the whole bake immediately. Offline/selftest only — this is precisely
## the call that must never appear on a per-frame path.
func bake_now(height_fn: Callable, obstacles: Array = [], fp: String = "",
		surfaces_fn: Callable = Callable()) -> void:
	begin_bake(height_fn, obstacles, fp, surfaces_fn)
	var guard := 0
	while not bake_step(1 << 20):
		guard += 1
		if guard > 64:
			push_error("NpcNavGrid.bake_now did not converge")
			return


func is_ready() -> bool:
	return _phase == Phase.DONE


func bake_progress() -> float:
	match _phase:
		Phase.DONE:
			return 1.0
		Phase.IDLE:
			return 0.0
		Phase.HEIGHT_PRI, Phase.SLOPE_PRI:
			return 0.2
		Phase.HEIGHT:
			return 0.2 + 0.4 * float(_cursor) / maxf(float(nx * nz), 1.0)
		Phase.SLOPE:
			return 0.6 + 0.25 * float(_cursor) / maxf(float(nx * nz), 1.0)
		Phase.OBSTACLES:
			return 0.85 + 0.10 * float(_obstacle_i) / maxf(float(_obstacles.size()), 1.0)
	return 0.95 + 0.05 * float(_cursor) / maxf(float(nx * nz), 1.0)


func _write_height(ix: int, iz: int) -> void:
	var c := center_of(ix, iz)
	var y: float = _height_fn.call(c.x, c.y)
	y = y if is_finite(y) else 0.0
	var i := idx(ix, iz)
	if not _ground0.is_empty():
		# A house floor was laid before this cell's ground was read: the
		# ground goes aside and the floor stays.
		_ground0[i] = y
		if _floor_cells.has(i):
			return
	_height[i] = y


func _write_slope(ix: int, iz: int) -> void:
	var b := SLOPE_BASELINE_CELLS
	var run := 2.0 * float(b) * cell_m
	# Central difference over the baseline — a terrain GRADE, not a step.
	var hx0 := _height[idx(maxi(ix - b, 0), iz)]
	var hx1 := _height[idx(mini(ix + b, nx - 1), iz)]
	var hz0 := _height[idx(ix, maxi(iz - b, 0))]
	var hz1 := _height[idx(ix, mini(iz + b, nz - 1))]
	var gx := (hx1 - hx0) / run
	var gz := (hz1 - hz0) / run
	var deg := rad_to_deg(atan(sqrt(gx * gx + gz * gz)))
	var i := idx(ix, iz)
	_slope[i] = deg
	if deg > MAX_SLOPE_DEG - STEEP_NEAR_DEG:
		_steep_near.append(i)
	if deg > MAX_SLOPE_DEG:
		_flags[i] = _flags[i] | F_STEEP | F_BLOCKED


## Height, then slope, of the priority window. Terrain samples stay inside
## the budget; the slope pass is array reads over the same cells.
func _step_priority(budget: int, slope: bool) -> void:
	var w := _pri_ix1 - _pri_ix0 + 1
	var h := _pri_iz1 - _pri_iz0 + 1
	var total := w * h
	var end := mini(_pri_cursor + budget, total)
	while _pri_cursor < end:
		var ix := _pri_ix0 + (_pri_cursor % w)
		var iz := _pri_iz0 + int(_pri_cursor / w)
		if slope:
			_write_slope(ix, iz)
		elif _height_fn.is_valid():
			_write_height(ix, iz)
		_pri_cursor += 1
	if _pri_cursor < total:
		return
	_pri_cursor = 0
	if not slope:
		_phase = Phase.SLOPE_PRI
		return
	_obstacle_i = 0
	if _obstacles.is_empty():
		_open_priority_then_rest()
	else:
		_phase = Phase.OBSTACLES


func _step_height(budget: int) -> void:
	var total := nx * nz
	if not _height_fn.is_valid():
		_cursor = total   # no height source: flat grid, still walkable
	else:
		var sampled := 0
		var scanned := 0
		# Skipping an already-sampled priority cell is an index check, not a
		# terrain query. Cap the scan so a frame cannot walk the whole grid
		# just to find the next unsampled cell.
		var scan_cap := budget * LAYER_SCAN_RATIO
		while _cursor < total and sampled < budget and scanned < scan_cap:
			scanned += 1
			var ix := _cursor % nx
			var iz := int(_cursor / nx)
			if _in_height_rect(ix, iz):
				_cursor += 1
				continue
			_write_height(ix, iz)
			sampled += 1
			_cursor += 1
	if _cursor >= total:
		_cursor = 0
		_phase = Phase.SLOPE


func _step_slope(budget: int) -> void:
	var total := nx * nz
	var end := mini(_cursor + budget, total)
	while _cursor < end:
		var ix := _cursor % nx
		var iz := int(_cursor / nx)
		_write_slope(ix, iz)
		_cursor += 1
	if _cursor >= total:
		_cursor = 0
		# The priority window already stamped obstacles before the rest of
		# the heights were sampled. Do not stamp them again.
		if _priority_ready:
			_phase = Phase.LAYERS if _surfaces_fn.is_valid() else _after_layers()
		else:
			_phase = Phase.OBSTACLES if not _obstacles.is_empty() else Phase.DONE


func _step_obstacles(budget: int) -> void:
	var spent := 0
	while _obstacle_i < _obstacles.size() and spent < budget:
		var o: Dictionary = _obstacles[_obstacle_i]
		if _is_late(o):
			_obstacle_i += 1
			continue
		if o.has("layer"):
			spent += _stamp_entry_layer(o)
			_obstacle_i += 1
			continue
		var poly: PackedVector2Array = o.get("poly", PackedVector2Array())
		var flags := int(o.get("flags", F_BLOCKED))
		var band := float(o.get("band_m", 0.0))
		# Order matters: interior first (it must not clear the walls), then
		# the wall band, then doors punched back through it.
		if o.has("interior_flags"):
			spent += stamp_polygon_interior(poly, int(o["interior_flags"]))
		if o.has("floor_y"):
			spent += stamp_floor_height(poly, float(o["floor_y"]))
		if band > 0.0:
			spent += stamp_polygon_edges(poly, band, flags)
		else:
			spent += stamp_polygon(poly, flags)
		var doors: Variant = o.get("doors", null)
		if doors is PackedVector2Array:
			var r := float(o.get("door_radius_m", 1.0))
			for d in doors as PackedVector2Array:
				clear_flags_in_circle(d, r, F_BLOCKED | F_WALL, F_DOOR)
		_obstacle_i += 1
	if _obstacle_i >= _obstacles.size():
		_cursor = 0
		if _pri_ix1 >= _pri_ix0 and not _priority_ready:
			_open_priority_then_rest()
		else:
			_phase = Phase.LAYERS if _surfaces_fn.is_valid() else _after_layers()


## Sample extra walkable surfaces (deck levels, upper floors) — but ONLY in
## cells flagged STRUCTURE, which is a tiny fraction of the grid. Everywhere
## else has exactly one surface and probing it would be pure waste.
##
## Nothing in the project generates walkable upper floors yet, so this mostly
## finds nothing today; the mechanism exists so that stairs, decks and ramps
## connect the moment content produces them (an inter-layer link is just a
## move whose height delta passes the normal step limit).
func _step_layers(budget: int) -> void:
	var total := nx * nz
	# Budget the EXPENSIVE work (surface probes), not the scan. Skipping a
	# non-structure cell is an array read; charging it the same as a raycast
	# made this phase take as long as the whole height pass for nothing.
	var probes := 0
	var scanned := 0
	var scan_cap := budget * LAYER_SCAN_RATIO
	while _cursor < total and probes < budget and scanned < scan_cap:
		scanned += 1
		if (int(_flags[_cursor]) & F_STRUCTURE) == 0:
			_cursor += 1
			continue
		probes += 1
		var ix := _cursor % nx
		var iz := _cursor / nx
		var c := center_of(ix, iz)
		var extra: Variant = _surfaces_fn.call(c.x, c.y)
		if extra is PackedFloat32Array:
			var arr: PackedFloat32Array = extra
			for k in mini(arr.size(), layers - 1):
				if is_nan(arr[k]):
					continue   # no surface on this layer here
				var i := idx(ix, iz, k + 1)
				_height[i] = arr[k]
				_flags[i] = int(_flags[i]) & ~F_BLOCKED
		_cursor += 1
	if _cursor >= total:
		_phase = _after_layers()


# --- late (per-layer) stamps ---------------------------------------------------

static func _is_late(o: Variant) -> bool:
	return o is Dictionary and int((o as Dictionary).get("layer", 0)) > 0


func _after_layers() -> int:
	_late_i = 0
	return Phase.LATE if _has_late else Phase.DONE


func _step_late() -> void:
	for o in _obstacles:
		if not _is_late(o):
			continue
		var od: Dictionary = o
		_stamp_entry_layer(od)
	_phase = Phase.DONE


## A house storey's walls on one layer: every band first, then each doorway's
## gap (so a gap is never re-blocked by the wall it is cut in). Returns cells
## visited.
func _stamp_entry_layer(o: Dictionary) -> int:
	var layer := int(o.get("layer", 0))
	if layer >= layers:
		return 0
	var flags := int(o.get("flags", F_BLOCKED | F_WALL))
	var visited := 0
	if not o.has("walls"):
		return stamp_polygon_layer(layer, o.get("poly", PackedVector2Array()), flags)
	var walls: Array = o["walls"]
	for w in walls:
		visited += stamp_segment_layer(layer, w["a"], w["b"], float(w["band"]), flags)
	for w in walls:
		for g in w["gaps"]:
			clear_gap_layer(layer, g[0], g[1], float(w["band"]))
	return visited


## Stamp cells within `band_m` of a segment on one layer.
func stamp_segment_layer(layer: int, a: Vector2, b: Vector2, band_m: float, flags: int) -> int:
	var r := _poly_cell_range(PackedVector2Array([a, b, a + Vector2(0.01, 0.01)]), band_m)
	if r.is_empty():
		return 0
	var visited := 0
	for iz in range(int(r[1]), int(r[3]) + 1):
		for ix in range(int(r[0]), int(r[2]) + 1):
			visited += 1
			if _point_segment_dist(center_of(ix, iz), a, b) <= band_m:
				var i := idx(ix, iz, layer)
				_flags[i] = _flags[i] | flags
	return visited


## Open a doorway: wall cells inside the rectangle along p0..p1 (plus a little)
## and across the wall band come free and are marked F_DOOR. Only cells that are
## wall are touched, so a surface-less cell stays shut.
func clear_gap_layer(layer: int, p0: Vector2, p1: Vector2, band_m: float, pad_m: float = 0.05) -> void:
	var span := p0.distance_to(p1)
	if span < 0.01:
		return
	var dir := (p1 - p0) / span
	var nrm := Vector2(-dir.y, dir.x)
	var depth := band_m + 0.15
	var r := _poly_cell_range(PackedVector2Array([p0, p1, p0 + Vector2(0.01, 0.01)]), depth + pad_m)
	if r.is_empty():
		return
	for iz in range(int(r[1]), int(r[3]) + 1):
		for ix in range(int(r[0]), int(r[2]) + 1):
			var d := center_of(ix, iz) - p0
			var t := d.dot(dir)
			if t < -pad_m or t > span + pad_m or absf(d.dot(nrm)) > depth:
				continue
			var i := idx(ix, iz, layer)
			if (int(_flags[i]) & F_WALL) != 0:
				_flags[i] = (_flags[i] & ~(F_BLOCKED | F_WALL)) | F_DOOR


## A house's ground floor: layer 0 inside `poly` stands at `y` (world), not at
## the terrain under it. The terrain is kept (`ground_h`) so elevations stay
## "metres above the ground".
func stamp_floor_height(poly: PackedVector2Array, y: float) -> int:
	var r := _poly_cell_range(poly, 0.0)
	if r.is_empty():
		return 0
	if _ground0.is_empty():
		_ground0 = _height.slice(0, nx * nz)
	var visited := 0
	for iz in range(int(r[1]), int(r[3]) + 1):
		for ix in range(int(r[0]), int(r[2]) + 1):
			visited += 1
			if Geometry2D.is_point_in_polygon(center_of(ix, iz), poly):
				var fi := idx(ix, iz)
				_floor_cells[fi] = y
				_height[fi] = y
	return visited


## The terrain height of a cell, under any house floor.
func ground_h(ix: int, iz: int) -> float:
	if not _ground0.is_empty() and in_bounds(ix, iz):
		return _ground0[iz * nx + ix]
	return height_at(ix, iz, 0)


## Stamp every cell whose centre is inside `poly` on ONE layer.
func stamp_polygon_layer(layer: int, poly: PackedVector2Array, flags: int) -> int:
	var r := _poly_cell_range(poly, 0.0)
	if r.is_empty():
		return 0
	var visited := 0
	for iz in range(int(r[1]), int(r[3]) + 1):
		for ix in range(int(r[0]), int(r[2]) + 1):
			visited += 1
			if Geometry2D.is_point_in_polygon(center_of(ix, iz), poly):
				var i := idx(ix, iz, layer)
				_flags[i] = _flags[i] | flags
	return visited


# --- stamping ----------------------------------------------------------------

## Cell range covering a polygon's AABB, inflated by `pad_m`. Returns
## [ix0, iz0, ix1, iz1] already clamped, or an empty array when off-grid.
func _poly_cell_range(poly: PackedVector2Array, pad_m: float) -> Array:
	if poly.size() < 3:
		return []
	var lo := poly[0]
	var hi := poly[0]
	for p in poly:
		lo.x = minf(lo.x, p.x)
		lo.y = minf(lo.y, p.y)
		hi.x = maxf(hi.x, p.x)
		hi.y = maxf(hi.y, p.y)
	lo -= Vector2(pad_m, pad_m)
	hi += Vector2(pad_m, pad_m)
	var c0 := cell_of(lo)
	var c1 := cell_of(hi)
	if c1.x < 0 or c1.y < 0 or c0.x >= nx or c0.y >= nz:
		return []
	return [maxi(c0.x, 0), maxi(c0.y, 0), mini(c1.x, nx - 1), mini(c1.y, nz - 1)]


## Stamp every cell whose centre is inside `poly`. Returns cells visited.
func stamp_polygon(poly: PackedVector2Array, flags: int) -> int:
	var r := _poly_cell_range(poly, 0.0)
	if r.is_empty():
		return 0
	if poly.size() > SCANLINE_FROM:
		return _stamp_polygon_rows(poly, flags, r)
	var visited := 0
	for iz in range(int(r[1]), int(r[3]) + 1):
		for ix in range(int(r[0]), int(r[2]) + 1):
			visited += 1
			if Geometry2D.is_point_in_polygon(center_of(ix, iz), poly):
				_or_flags_all_layers(ix, iz, flags)
	return visited


## An outline with more corners than this is filled row by row.
const SCANLINE_FROM := 32


## stamp_polygon for a long outline (a lake, a sea): where the edges cross each
## row of cells, sorted, filled between pairs (the same even-odd rule). Testing
## every cell against every corner took 400 ms in one frame beside the Salton
## Sea.
func _stamp_polygon_rows(poly: PackedVector2Array, flags: int, r: Array) -> int:
	var iz0 := int(r[1])
	var iz1 := int(r[3])
	var ix0 := int(r[0])
	var ix1 := int(r[2])
	var rows: Array = []   # plain Arrays: a packed one in here is a copy
	for k in iz1 - iz0 + 1:
		rows.append([])
	var z_first := center_of(0, 0).y
	var n := poly.size()
	var prev := poly[n - 1]
	for i in n:
		var a := prev
		var b := poly[i]
		prev = b
		if a.y == b.y:
			continue
		if a.y > b.y:
			var t := a
			a = b
			b = t
		# Rows whose centre line lies in [a.y, b.y).
		var k0 := maxi(int(ceil((a.y - z_first) / cell_m)), iz0)
		var k1 := mini(int(ceil((b.y - z_first) / cell_m)) - 1, iz1)
		if k1 < k0:
			continue
		var slope := (b.x - a.x) / (b.y - a.y)
		for iz in range(k0, k1 + 1):
			(rows[iz - iz0] as Array).append(a.x + (z_first + float(iz) * cell_m - a.y) * slope)
	var visited := n / 8
	var x_first := center_of(0, 0).x
	for iz in range(iz0, iz1 + 1):
		var xs: Array = rows[iz - iz0]
		xs.sort()
		for k in range(0, xs.size() - 1, 2):
			var c0 := maxi(int(ceil((float(xs[k]) - x_first) / cell_m)), ix0)
			var c1 := mini(int(ceil((float(xs[k + 1]) - x_first) / cell_m)) - 1, ix1)
			for ix in range(c0, c1 + 1):
				_or_flags_all_layers(ix, iz, flags)
			visited += maxi(c1 - c0 + 1, 1)
	return visited


## Stamp a band of `band_m` around the polygon's EDGES only, leaving the
## interior untouched — walls that you can walk inside of once through a door.
func stamp_polygon_edges(poly: PackedVector2Array, band_m: float, flags: int) -> int:
	var r := _poly_cell_range(poly, band_m)
	if r.is_empty():
		return 0
	var visited := 0
	var n := poly.size()
	for iz in range(int(r[1]), int(r[3]) + 1):
		for ix in range(int(r[0]), int(r[2]) + 1):
			visited += 1
			var c := center_of(ix, iz)
			var near := false
			for i in n:
				var a := poly[i]
				var b := poly[(i + 1) % n]
				if _point_segment_dist(c, a, b) <= band_m:
					near = true
					break
			if near:
				_or_flags_all_layers(ix, iz, flags)
	return visited


## Mark the interior of a footprint (used with stamp_polygon_edges so the
## inside is flagged but stays walkable).
func stamp_polygon_interior(poly: PackedVector2Array, flags: int) -> int:
	var r := _poly_cell_range(poly, 0.0)
	if r.is_empty():
		return 0
	var visited := 0
	for iz in range(int(r[1]), int(r[3]) + 1):
		for ix in range(int(r[0]), int(r[2]) + 1):
			visited += 1
			if Geometry2D.is_point_in_polygon(center_of(ix, iz), poly):
				_or_flags_all_layers(ix, iz, flags & ~F_BLOCKED)
	return visited


## Punch an opening: clear `flags` (typically F_BLOCKED|F_WALL) inside a
## radius and mark it F_DOOR. Used for real and auto doors in 3c.
func clear_flags_in_circle(center: Vector2, radius_m: float, clear: int, set_flags: int = 0) -> void:
	var c0 := cell_of(center - Vector2(radius_m, radius_m))
	var c1 := cell_of(center + Vector2(radius_m, radius_m))
	var r2 := radius_m * radius_m
	for iz in range(maxi(c0.y, 0), mini(c1.y, nz - 1) + 1):
		for ix in range(maxi(c0.x, 0), mini(c1.x, nx - 1) + 1):
			if center_of(ix, iz).distance_squared_to(center) > r2:
				continue
			for l in layers:
				var i := idx(ix, iz, l)
				_flags[i] = (_flags[i] & ~clear) | set_flags


func _or_flags_all_layers(ix: int, iz: int, flags: int) -> void:
	for l in layers:
		var i := idx(ix, iz, l)
		_flags[i] = _flags[i] | flags


static func _point_segment_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len2 := ab.length_squared()
	if len2 <= 0.000001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / len2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


# --- queries -----------------------------------------------------------------

func flags_at(ix: int, iz: int, layer: int = 0) -> int:
	if not in_bounds(ix, iz):
		return F_BLOCKED
	return int(_flags[idx(ix, iz, layer)])


func height_at(ix: int, iz: int, layer: int = 0) -> float:
	if not in_bounds(ix, iz):
		return 0.0
	return _height[idx(ix, iz, layer)]


func slope_deg_at(ix: int, iz: int) -> float:
	if not in_bounds(ix, iz):
		return 90.0
	return _slope[iz * nx + ix]


func is_walkable(ix: int, iz: int, layer: int = 0) -> bool:
	if not in_bounds(ix, iz):
		return false
	# Until the full grid is done, only the priority window is walkable.
	# Cells outside it still hold the flat default, and a path through them
	# would be a straight line pretending to be a route.
	if not is_ready():
		if not (_priority_ready and _in_path_rect(ix, iz)):
			return false
	return (int(_flags[idx(ix, iz, layer)]) & BLOCKING) == 0


func is_walkable_world(world_xz: Vector2, layer: int = 0) -> bool:
	var c := cell_of(world_xz)
	return is_walkable(c.x, c.y, layer)


## Ground height at a world point (nearest cell). Falls back to 0 off-grid.
func height_at_world(world_xz: Vector2, layer: int = 0) -> float:
	var c := cell_of(world_xz)
	return height_at(c.x, c.y, layer)


## Nearest walkable cell to `world_xz` within `max_radius_m`, or (-1,-1).
## Spaces sometimes resolve to a point inside a prop or wall; agents need a
## legal place to stand near it rather than a failed query.
func nearest_walkable(world_xz: Vector2, max_radius_m: float = 8.0, layer: int = 0) -> Vector2i:
	var c := cell_of(world_xz)
	if is_walkable(c.x, c.y, layer):
		return c
	var max_r := int(ceil(max_radius_m / cell_m))
	for r in range(1, max_r + 1):
		# Ring scan, deterministic order (matters for reproducible paths).
		for d in range(-r, r + 1):
			for cand in [Vector2i(c.x + d, c.y - r), Vector2i(c.x + d, c.y + r),
					Vector2i(c.x - r, c.y + d), Vector2i(c.x + r, c.y + d)]:
				if is_walkable(cand.x, cand.y, layer):
					return cand
	return Vector2i(-1, -1)


## Height of a layer's surface above the ground at the cell holding `world_xz`
## (the nearest walkable cell of that layer within 1.5 m), or NAN.
func elev_on_layer(world_xz: Vector2, layer: int) -> float:
	if layer <= 0:
		return 0.0
	if layer >= layers:
		return NAN
	var c := nearest_walkable(world_xz, 1.5, layer)
	if c.x < 0:
		return NAN
	return height_at(c.x, c.y, layer) - ground_h(c.x, c.y)


## The walkable surface at `world_xz` nearest `cur_elev` (metres above the
## ground): its elevation, or `cur_elev` when the cell has none.
func surface_elev(world_xz: Vector2, cur_elev: float) -> float:
	var c := cell_of(world_xz)
	if not in_bounds(c.x, c.y):
		return cur_elev
	var h0 := ground_h(c.x, c.y)
	var best := cur_elev
	var best_d := INF
	for l in layers:
		if (int(_flags[idx(c.x, c.y, l)]) & BLOCKING) != 0:
			continue
		var e := height_at(c.x, c.y, l) - h0
		var d := absf(e - cur_elev)
		# One step at most: a sample that grazes a blocked cell must not drop
		# a person a whole storey.
		if d < best_d and d <= 1.3:
			best_d = d
			best = e
	return best


## The layer whose surface at `world_xz` is nearest `elev` above the ground.
func layer_near_elev(world_xz: Vector2, elev: float) -> int:
	if elev < 0.5 or layers <= 1:
		return 0
	var c := cell_of(world_xz)
	if not in_bounds(c.x, c.y):
		return 0
	var h0 := ground_h(c.x, c.y)
	var best := 0
	var best_d := absf(height_at(c.x, c.y, 0) - h0 - elev)
	for l in range(1, layers):
		if (int(_flags[idx(c.x, c.y, l)]) & BLOCKING) != 0:
			continue
		var d := absf(height_at(c.x, c.y, l) - h0 - elev)
		if d < best_d:
			best_d = d
			best = l
	return best


## Cells carrying a flag on layer 0 — diagnostics for the harness/inspector.
func count_flag(flag: int) -> int:
	var n := 0
	for i in nx * nz:
		if (int(_flags[i]) & flag) != 0:
			n += 1
	return n


## Cells that turned out to have a walkable surface above the ground.
func upper_surface_cells() -> int:
	var n := 0
	for l in range(1, layers):
		for i in range(l * nx * nz, (l + 1) * nx * nz):
			if (int(_flags[i]) & BLOCKING) == 0:
				n += 1
	return n


func walkable_cell_count(layer: int = 0) -> int:
	if not is_ready():
		return 0
	var n := 0
	for iz in nz:
		for ix in nx:
			if (int(_flags[idx(ix, iz, layer)]) & BLOCKING) == 0:
				n += 1
	return n


# --- invalidation ------------------------------------------------------------

func fingerprint() -> String:
	return _fingerprint


func needs_rebuild(fp: String) -> bool:
	return not is_ready() or _fingerprint != fp


## Fold the things that can move a wall into one key, in the
## ConduitAStar.obstacle_fingerprint idiom. Any change re-bakes.
static func compose_fingerprint(space_rev: int, prop_rev: int, style_rev: int,
		terrain_rev: int, center: Vector2, half_extent: float) -> String:
	return "nav|%d|%d|%d|%d|%.1f,%.1f|%.1f" % [
		space_rev, prop_rev, style_rev, terrain_rev, center.x, center.y, half_extent]
