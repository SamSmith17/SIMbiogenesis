class_name WaterAreaMesh
extends RefCounted

## The surface of one OSM water AREA (a lake, a pond, a mapped river or canal
## polygon) as a regular grid clipped to its outline, instead of ear-clipped
## triangles with a corner only on each bank.
##
## Why a grid: with corners only on the banks, a river was a handful of long
## facets draped on the DEM (tilted, floating over the middle of the channel,
## ground poking through), and every corner carried its own "downhill" read off
## the bank slope, which points ACROSS the river. A grid has a vertex every few
## metres, so the surface can be one smooth monotone sheet with one flow
## direction that runs along the banks.
##
## Pure and thread-safe (no autoloads, no nodes): WaterBuilder runs the solves on
## a WorkerThreadPool task and remembers the results (memo_*).
##
##   * rasterise()    the grid, the inside flags and the signed distance to the
##                    outline (exact within ~2 cells of it, chamfered inward);
##   * triangulate()  marching squares on that distance: a vertex on every grid
##                    node inside and one where the outline crosses a grid
##                    edge, so straight banks stay straight; Godot front faces
##                    are clockwise seen from above;
##   * solve_lake()   shape only (the level is added when the mesh is made);
##   * solve_river()  adds a level, a flow direction and a speed per vertex:
##                    distance to the outlet (fast marching), a level cut into
##                    ~25 m bins, made non-increasing downstream, then blended
##                    along the river so there are no steps.

const EPS_D := 0.001
## A crossing this close to a node is that node (no sliver triangles).
const SNAP_T := 0.002
const CELL_RIVER_MIN := 4.0
## A river narrower than ~4 cells gets smaller ones (a quarter of its width),
## down to this, however far away it is: on coarser cells it has no middle.
const CELL_NARROW_MIN := 1.5
const CELL_LAKE_MIN := 3.0
## Roughly the most cells one river / lake gets (a lake near the focus gets more).
const RIVER_CELLS := 40000.0
const LAKE_CELLS_FAR := 4000.0
const LAKE_CELLS_NEAR := 16000.0
## Beyond this distance from the focus a body is drawn on coarser cells.
const FAR_START_M := 300.0
const FAR_SPAN_M := 900.0
const FAR_MAX_FACTOR := 3.0
## Hard cap on grid nodes of one body.
const MAX_NODES := 700000
const MIN_INSIDE := 12
## Distance to the bank (m) that COLOR.a reaches 1 at.
const BANK_SCALE_M := 20.0
## The water sits this far over the fitted level (reads as water, not a decal).
const FLOW_OFFSET_M := 0.12
const LEVEL_PERCENTILE := 0.6
const BIN_M := 25.0
const LIFT_MAX_M := 1.0
const LIFT_MARGIN_M := 0.08
## Where the broad ground is far from the level (a coarse height map that does not
## know the river is there: its outline climbs the valley side), the water keeps
## within these of the broad ground (BROAD_PASSES of smoothing) instead of vanishing
## under it or hanging over the valley, and may lift further over what still pokes
## through.
const BROAD_PASSES := 14
const BROAD_UNDER_M := 0.5
const BROAD_OVER_M := 1.5
const BROAD_LIFT_M := 6.0
## At the rim the surface is lowered to the ground + this where the bank is lower.
const RIM_GROUND_M := 0.12
const SLOPE_NORMAL_LO := 0.02
const SLOPE_NORMAL_HI := 0.08
const SMOOTH_PASSES := 3
## How far from a stream's mouth the surface starts coming down to it.
const MOUTH_REACH_MIN := 8.0
const MOUTH_REACH_MAX := 25.0
## Cells from the bank where the flow takes the interior's direction.
const DIR_BANK_CELLS := 3.0
## How far outside the outline the distance to the outlet is also solved.
const RING_CELLS := 2.0
## Cells the exact bank distance reaches in at most (a river's window).
const RIVER_WINDOW_MAX := 14
const DIR_SMOOTH_PASSES := 4
const SPEED_MIN := 0.08
## Level slope (rise / run) that the flow speed saturates at (sqrt scale).
const SPEED_SLOPE := 0.02
## One mesh holds at most about this many vertices.
const MESH_VERTS_MAX := 60000
## Bodies under this many vertices share one mesh with their neighbours.
const SMALL_BODY_VERTS := 6000

# ---------------------------------------------------------------------------
# Memo of solved shapes (shared by every attach of the water)
# ---------------------------------------------------------------------------

const MEMO_MAX_ENTRIES := 512
const MEMO_MAX_VERTS := 1200000

static var _memo := {}
static var _memo_order: Array = []
static var _memo_verts := 0
static var _memo_mutex := Mutex.new()
static var _memo_hits := 0
static var _memo_misses := 0


static func memo_get(key: String) -> Variant:
	_memo_mutex.lock()
	var v: Variant = _memo.get(key, null)
	if v == null:
		_memo_misses += 1
	else:
		_memo_hits += 1
		_memo_order.erase(key)
		_memo_order.append(key)
	_memo_mutex.unlock()
	return v


static func memo_put(key: String, shape: Dictionary) -> void:
	_memo_mutex.lock()
	if _memo.has(key):
		_memo_verts -= int((_memo[key] as Dictionary).get("verts", 0))
		_memo_order.erase(key)
	_memo[key] = shape
	_memo_order.append(key)
	_memo_verts += int(shape.get("verts", 0))
	while _memo_order.size() > 1 and (_memo_order.size() > MEMO_MAX_ENTRIES or _memo_verts > MEMO_MAX_VERTS):
		var old: String = _memo_order.pop_front()
		_memo_verts -= int((_memo[old] as Dictionary).get("verts", 0))
		_memo.erase(old)
	_memo_mutex.unlock()


static func memo_clear() -> void:
	_memo_mutex.lock()
	_memo = {}
	_memo_order = []
	_memo_verts = 0
	_memo_hits = 0
	_memo_misses = 0
	_memo_mutex.unlock()


static func memo_stats() -> Dictionary:
	_memo_mutex.lock()
	var out := {"entries": _memo.size(), "verts": _memo_verts, "hits": _memo_hits, "misses": _memo_misses}
	_memo_mutex.unlock()
	return out


## A key for one solve: the outline, the cell, and whatever else the result
## depends on (`extra` = bytes).
static func key_for(kind: String, poly: PackedVector2Array, cell: float,
		extra: PackedByteArray = PackedByteArray()) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA1)
	ctx.update(kind.to_utf8_buffer())
	ctx.update(poly.to_byte_array())
	ctx.update(("%.3f" % cell).to_utf8_buffer())
	if not extra.is_empty():
		ctx.update(extra)
	return ctx.finish().hex_encode()


## A cheap fingerprint of the ground under an outline: a 6 x 6 lattice over its
## box plus up to 32 of its corners, in millimetres. A river's solution moves
## with the ground, so the memo key carries this.
static func ground_fingerprint(poly: PackedVector2Array, ground_fn: Callable) -> PackedByteArray:
	var vals := PackedInt32Array()
	if poly.size() < 3 or not ground_fn.is_valid():
		return vals.to_byte_array()
	var lo := poly[0]
	var hi := poly[0]
	for p in poly:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	for j in 6:
		for i in 6:
			var gy: float = ground_fn.call(lerpf(lo.x, hi.x, float(i) / 5.0), lerpf(lo.y, hi.y, float(j) / 5.0))
			vals.append(roundi(gy * 1000.0))
	var stride := maxi(poly.size() / 32, 1)
	for k in range(0, poly.size(), stride):
		var gy2: float = ground_fn.call(poly[k].x, poly[k].y)
		vals.append(roundi(gy2 * 1000.0))
	return vals.to_byte_array()


## The cell size for a body: ~4 m on a river, ~3 m min on a lake, coarser the
## bigger it is (about RIVER_CELLS / LAKE_CELLS cells) and the farther it is
## from `focus`.
static func cell_for(poly: PackedVector2Array, flowing: bool, focus: Vector2 = Vector2.ZERO) -> float:
	var area := ring_area(poly)
	var dist := OsmWaterClean.distance_to_ring(poly, focus)
	var near := 1.0 - clampf((dist - 100.0) / 1200.0, 0.0, 1.0)
	var base: float
	if flowing:
		base = maxf(CELL_RIVER_MIN, sqrt(area / RIVER_CELLS))
	else:
		base = maxf(CELL_LAKE_MIN, sqrt(area / lerpf(LAKE_CELLS_FAR, LAKE_CELLS_NEAR, near)))
	var far := 1.0 + clampf((dist - FAR_START_M) / FAR_SPAN_M, 0.0, FAR_MAX_FACTOR - 1.0)
	var c := base * far
	if flowing:
		c = minf(c, maxf(mean_width(poly) * 0.25, CELL_NARROW_MIN))
	return maxf(roundf(c * 2.0) / 2.0, CELL_NARROW_MIN)


## The mean width of a long body (twice its area over its perimeter).
static func mean_width(poly: PackedVector2Array) -> float:
	var perim := 0.0
	for i in poly.size():
		perim += poly[i].distance_to(poly[(i + 1) % poly.size()])
	return 2.0 * ring_area(poly) / maxf(perim, 1.0)


## Rough count of grid nodes a body would use at `cell`.
static func est_nodes(poly: PackedVector2Array, cell: float) -> int:
	var lo := poly[0]
	var hi := poly[0]
	for p in poly:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	return int((hi.x - lo.x) / cell + 4.0) * int((hi.y - lo.y) / cell + 4.0)


## `cell` made coarser (steps of 20 %) until one grid holds the body: a long river
## on a diagonal has a huge bounding box, and the grid is rectangular.
static func fit_cell(poly: PackedVector2Array, cell: float) -> float:
	var c := cell
	for _i in 20:
		if est_nodes(poly, c) <= int(float(MAX_NODES) * 0.85):
			break
		c = roundf(c * 1.2 * 2.0) / 2.0
	return c


# ---------------------------------------------------------------------------
# The grid
# ---------------------------------------------------------------------------

class Grid:
	var ox := 0.0
	var oz := 0.0
	var cell := 1.0
	var nx := 0
	var nz := 0
	## 1 where the node is inside the outline.
	var inside := PackedByteArray()
	## Signed distance to the outline: + inside, - outside. Exact within ~2
	## cells of the outline, chamfered inward beyond.
	var d := PackedFloat32Array()
	var count := 0
	var maxd := 0.0


class Heap:
	var keys := PackedFloat32Array()
	var ids := PackedInt32Array()
	var n := 0

	func push(k: float, id: int) -> void:
		if n >= keys.size():
			var cap := maxi(keys.size() * 2, 64)
			keys.resize(cap)
			ids.resize(cap)
		var i := n
		n += 1
		while i > 0:
			var p := (i - 1) >> 1
			if keys[p] <= k:
				break
			keys[i] = keys[p]
			ids[i] = ids[p]
			i = p
		keys[i] = k
		ids[i] = id

	func pop() -> int:
		var rid := ids[0]
		n -= 1
		if n > 0:
			var k := keys[n]
			var id := ids[n]
			var i := 0
			while true:
				var l := i * 2 + 1
				if l >= n:
					break
				var c := l
				if l + 1 < n and keys[l + 1] < keys[l]:
					c = l + 1
				if keys[c] >= k:
					break
				keys[i] = keys[c]
				ids[i] = ids[c]
				i = c
			keys[i] = k
			ids[i] = id
		return rid


static func open_ring(points: PackedVector2Array) -> PackedVector2Array:
	var n := points.size()
	if n >= 3 and points[0].distance_squared_to(points[n - 1]) < 0.01:
		return points.slice(0, n - 1)
	return points


static func ring_area(pts: PackedVector2Array) -> float:
	var n := pts.size()
	if n < 3:
		return 0.0
	var a := 0.0
	for i in n:
		var j := (i + 1) % n
		a += pts[i].x * pts[j].y - pts[j].x * pts[i].y
	return absf(a) * 0.5


## The grid over `poly` (an open ring) at `cell`, with the inside flags and the
## signed distance filled in. Null when it would be too big or too small.
static func rasterise(poly: PackedVector2Array, cell: float, window: int = 2) -> Grid:
	var n := poly.size()
	if n < 3 or cell <= 0.0:
		return null
	var lo := poly[0]
	var hi := poly[0]
	for p in poly:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	var g := Grid.new()
	g.cell = cell
	g.ox = floorf(lo.x / cell) * cell - 2.0 * cell
	g.oz = floorf(lo.y / cell) * cell - 2.0 * cell
	g.nx = int(ceilf((hi.x - g.ox) / cell)) + 3
	g.nz = int(ceilf((hi.y - g.oz) / cell)) + 3
	var nx := g.nx
	var nz := g.nz
	if nx < 3 or nz < 3 or nx * nz > MAX_NODES:
		return null
	var total := nx * nz
	g.inside.resize(total)
	var inv := 1.0 / cell

	# --- inside by scanline (even-odd, half-open) ---------------------------
	var offs := PackedInt32Array()
	offs.resize(nz + 1)
	for i in n:
		var a := poly[i]
		var b := poly[(i + 1) % n]
		if a.y == b.y:
			continue
		var j0 := maxi(int(ceilf((minf(a.y, b.y) - g.oz) * inv)), 0)
		var j1 := mini(int(ceilf((maxf(a.y, b.y) - g.oz) * inv)) - 1, nz - 1)
		for j in range(j0, j1 + 1):
			offs[j + 1] += 1
	for j in nz:
		offs[j + 1] += offs[j]
	var xs := PackedFloat32Array()
	xs.resize(offs[nz])
	var fill := offs.slice(0, nz)
	for i in n:
		var a2 := poly[i]
		var b2 := poly[(i + 1) % n]
		if a2.y == b2.y:
			continue
		var j0b := maxi(int(ceilf((minf(a2.y, b2.y) - g.oz) * inv)), 0)
		var j1b := mini(int(ceilf((maxf(a2.y, b2.y) - g.oz) * inv)) - 1, nz - 1)
		var k := (b2.x - a2.x) / (b2.y - a2.y)
		for j in range(j0b, j1b + 1):
			xs[fill[j]] = a2.x + (g.oz + float(j) * cell - a2.y) * k
			fill[j] += 1
	for j in nz:
		var s := offs[j]
		var e := offs[j + 1]
		# Insertion sort: a row has a handful of crossings.
		for p in range(s + 1, e):
			var v := xs[p]
			var q := p - 1
			while q >= s and xs[q] > v:
				xs[q + 1] = xs[q]
				q -= 1
			xs[q + 1] = v
		var row := j * nx
		var m := s
		while m + 1 < e:
			var i0 := maxi(int(ceilf((xs[m] - g.ox) * inv)), 0)
			var i1 := mini(int(ceilf((xs[m + 1] - g.ox) * inv)) - 1, nx - 1)
			for i in range(i0, i1 + 1):
				g.inside[row + i] = 1
			m += 2

	# --- distance to the outline near it -----------------------------------
	var best := PackedFloat32Array()
	best.resize(total)
	best.fill(INF)
	for e in n:
		var a3 := poly[e]
		var b3 := poly[(e + 1) % n]
		var abx := b3.x - a3.x
		var abz := b3.y - a3.y
		var len2 := abx * abx + abz * abz
		var steps := maxi(int(ceilf(sqrt(len2) * inv)), 1)
		var pci := -1000000
		var pcj := -1000000
		for st in steps + 1:
			var t := float(st) / float(steps)
			var ci := roundi((a3.x + abx * t - g.ox) * inv)
			var cj := roundi((a3.y + abz * t - g.oz) * inv)
			if ci == pci and cj == pcj:
				continue
			pci = ci
			pcj = cj
			for dj in range(-window, window + 1):
				var nj := cj + dj
				if nj < 0 or nj >= nz:
					continue
				var qz := g.oz + float(nj) * cell
				for di in range(-window, window + 1):
					var ni := ci + di
					if ni < 0 or ni >= nx:
						continue
					var wx := g.ox + float(ni) * cell - a3.x
					var wz := qz - a3.y
					var tt := 0.0
					if len2 > 1e-12:
						tt = clampf((wx * abx + wz * abz) / len2, 0.0, 1.0)
					var ex := wx - abx * tt
					var ez := wz - abz * tt
					var dd := ex * ex + ez * ez
					var ix := nj * nx + ni
					if dd < best[ix]:
						best[ix] = dd
	g.d.resize(total)
	for ix in total:
		var dd2 := best[ix]
		if g.inside[ix] == 1:
			g.d[ix] = maxf(sqrt(dd2), EPS_D) if dd2 < INF else INF
			g.count += 1
		else:
			g.d[ix] = -maxf(sqrt(dd2), EPS_D) if dd2 < INF else -2.0 * cell
	# Chamfer the inside nodes the outline did not reach (and fix any value the
	# window overestimated): two passes, 3-4 style.
	var diag := cell * 1.41421356
	for j in range(1, nz - 1):
		var row2 := j * nx
		for i in range(1, nx - 1):
			var ix2 := row2 + i
			if g.inside[ix2] == 0:
				continue
			var v2 := g.d[ix2]
			if g.inside[ix2 - 1] == 1:
				v2 = minf(v2, g.d[ix2 - 1] + cell)
			if g.inside[ix2 - nx] == 1:
				v2 = minf(v2, g.d[ix2 - nx] + cell)
			if g.inside[ix2 - nx - 1] == 1:
				v2 = minf(v2, g.d[ix2 - nx - 1] + diag)
			if g.inside[ix2 - nx + 1] == 1:
				v2 = minf(v2, g.d[ix2 - nx + 1] + diag)
			g.d[ix2] = v2
	for j in range(nz - 2, 0, -1):
		var row3 := j * nx
		for i in range(nx - 2, 0, -1):
			var ix3 := row3 + i
			if g.inside[ix3] == 0:
				continue
			var v3 := g.d[ix3]
			if g.inside[ix3 + 1] == 1:
				v3 = minf(v3, g.d[ix3 + 1] + cell)
			if g.inside[ix3 + nx] == 1:
				v3 = minf(v3, g.d[ix3 + nx] + cell)
			if g.inside[ix3 + nx + 1] == 1:
				v3 = minf(v3, g.d[ix3 + nx + 1] + diag)
			if g.inside[ix3 + nx - 1] == 1:
				v3 = minf(v3, g.d[ix3 + nx - 1] + diag)
			g.d[ix3] = v3
			g.maxd = maxf(g.maxd, v3)
	return g


# ---------------------------------------------------------------------------
# Marching squares
# ---------------------------------------------------------------------------

class Mesher:
	var g: Grid
	var nid := PackedInt32Array()
	var hid := PackedInt32Array()
	var vid := PackedInt32Array()
	var vx := PackedFloat32Array()
	var vz := PackedFloat32Array()
	## The inside node a vertex takes its attributes from.
	var vsrc := PackedInt32Array()
	## 1 for a vertex on the outline (a crossing).
	var vrim := PackedByteArray()
	var idx := PackedInt32Array()

	func _init(grid: Grid) -> void:
		g = grid
		var total := g.nx * g.nz
		nid.resize(total)
		nid.fill(-1)
		hid.resize(total)
		hid.fill(-1)
		vid.resize(total)
		vid.fill(-1)

	func node_vertex(n: int) -> int:
		var v := nid[n]
		if v >= 0:
			return v
		v = vx.size()
		vx.append(g.ox + float(n % g.nx) * g.cell)
		vz.append(g.oz + float(n / g.nx) * g.cell)
		vsrc.append(n)
		vrim.append(0)
		nid[n] = v
		return v

	## The vertex where the outline crosses the grid edge between `a` (inside)
	## and `b` (outside).
	func edge_vertex(a: int, b: int) -> int:
		var lo := mini(a, b)
		var horizontal := absi(a - b) == 1
		var cached := hid[lo] if horizontal else vid[lo]
		if cached >= 0:
			return cached
		var da := g.d[a]
		var db := g.d[b]
		var t := da / (da - db)
		if t < SNAP_T:
			cached = node_vertex(a)
		else:
			var ax := g.ox + float(a % g.nx) * g.cell
			var az := g.oz + float(a / g.nx) * g.cell
			var bx := g.ox + float(b % g.nx) * g.cell
			var bz := g.oz + float(b / g.nx) * g.cell
			vx.append(ax + (bx - ax) * t)
			vz.append(az + (bz - az) * t)
			vsrc.append(a)
			vrim.append(1)
			cached = vx.size() - 1
		if horizontal:
			hid[lo] = cached
		else:
			vid[lo] = cached
		return cached

	func tri(a: int, b: int, c: int) -> void:
		if a == b or b == c or a == c:
			return
		idx.append(a)
		idx.append(b)
		idx.append(c)

	func run() -> void:
		var nx := g.nx
		var nz := g.nz
		var cs := PackedInt32Array([0, 0, 0, 0])
		var pb := PackedInt32Array([0, 0, 0, 0, 0, 0])
		var ins := g.inside
		for j in nz - 1:
			for i in nx - 1:
				var n0 := j * nx + i
				var m := ins[n0] | (ins[n0 + 1] << 1) | (ins[n0 + nx + 1] << 2) | (ins[n0 + nx] << 3)
				if m == 0:
					continue
				cs[0] = n0
				cs[1] = n0 + 1
				cs[2] = n0 + nx + 1
				cs[3] = n0 + nx
				if m == 15:
					var v0 := node_vertex(cs[0])
					var v1 := node_vertex(cs[1])
					var v2 := node_vertex(cs[2])
					var v3 := node_vertex(cs[3])
					tri(v0, v1, v2)
					tri(v0, v2, v3)
					continue
				var cnt := 0
				for k in 4:
					var a := cs[k]
					var b := cs[(k + 1) & 3]
					var ai := ins[a] == 1
					if ai:
						pb[cnt] = node_vertex(a)
						cnt += 1
					if ai != (ins[b] == 1):
						pb[cnt] = edge_vertex(a, b) if ai else edge_vertex(b, a)
						cnt += 1
				# Consecutive duplicates (a snapped crossing) collapse.
				var w := 0
				for k in cnt:
					if w == 0 or pb[k] != pb[w - 1]:
						pb[w] = pb[k]
						w += 1
				if w > 1 and pb[w - 1] == pb[0]:
					w -= 1
				if w < 3:
					continue
				if w == 6 and m == 5:
					tri(pb[0], pb[1], pb[5])
					tri(pb[2], pb[3], pb[4])
					tri(pb[1], pb[2], pb[4])
					tri(pb[1], pb[4], pb[5])
				elif w == 6 and m == 10:
					tri(pb[0], pb[1], pb[2])
					tri(pb[3], pb[4], pb[5])
					tri(pb[0], pb[2], pb[3])
					tri(pb[0], pb[3], pb[5])
				else:
					for k in range(1, w - 1):
						tri(pb[0], pb[k], pb[k + 1])


static func triangulate(g: Grid) -> Mesher:
	var m := Mesher.new(g)
	m.run()
	return m


# ---------------------------------------------------------------------------
# Lakes
# ---------------------------------------------------------------------------

## The shape of a still body: a grid mesh at height 0 (the level is added when
## the mesh is made, so one shape serves any level). {} when the body is too
## thin or small for the grid (use flat_shape).
static func solve_lake(poly: PackedVector2Array, cell: float) -> Dictionary:
	var ring := open_ring(poly)
	var g := rasterise(ring, cell)
	if g == null or g.count < MIN_INSIDE or g.maxd < cell:
		return {}
	var m := triangulate(g)
	var nv := m.vx.size()
	if nv < 3 or m.idx.is_empty():
		return {}
	var pos0 := PackedVector3Array()
	pos0.resize(nv)
	var uv := PackedVector2Array()
	uv.resize(nv)
	var col := PackedColorArray()
	col.resize(nv)
	for v in nv:
		pos0[v] = Vector3(m.vx[v], 0.0, m.vz[v])
		uv[v] = Vector2(m.vx[v], m.vz[v])
		var dd := 0.0
		if m.vrim[v] == 0:
			dd = clampf(g.d[m.vsrc[v]] / BANK_SCALE_M, 0.0, 1.0)
		col[v] = Color(0.5, 0.5, 0.0, dd)
	return {"ok": true, "kind": "lake", "pos0": pos0, "uv": uv, "color": col, "idx": m.idx,
		"verts": nv, "cell": cell}


## The old ear-clipped mesh as a lake shape (for what the grid cannot do, and
## shown while the grid is being solved).
static func flat_shape(poly: PackedVector2Array) -> Dictionary:
	var ring := open_ring(poly)
	var n := ring.size()
	if n < 3:
		return {}
	var tris := Geometry2D.triangulate_polygon(ring)
	if tris.is_empty():
		return {}
	var pos0 := PackedVector3Array()
	pos0.resize(n)
	var uv := PackedVector2Array()
	uv.resize(n)
	var col := PackedColorArray()
	col.resize(n)
	for i in n:
		pos0[i] = Vector3(ring[i].x, 0.0, ring[i].y)
		uv[i] = ring[i]
		# No bank distance is known for a flat outline: 1 = "far from the bank",
		# so the shader keeps the whole polygon (0 would fade it all out).
		col[i] = Color(0.5, 0.5, 0.0, 1.0)
	# Front faces are clockwise seen from above: (x, z) cross > 0.
	var idx := PackedInt32Array()
	idx.resize(tris.size())
	for t in range(0, tris.size(), 3):
		var a := ring[tris[t]]
		var b := ring[tris[t + 1]]
		var c := ring[tris[t + 2]]
		var cross := (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
		if cross >= 0.0:
			idx[t] = tris[t]
			idx[t + 1] = tris[t + 1]
		else:
			idx[t] = tris[t + 1]
			idx[t + 1] = tris[t]
		idx[t + 2] = tris[t + 2]
	return {"ok": true, "kind": "lake", "flat": true, "pos0": pos0, "uv": uv, "color": col,
		"idx": idx, "verts": n}


## Mesh arrays for a list of still bodies: [{shape, level}], one set of arrays.
static func still_arrays(entries: Array) -> Array:
	var total_v := 0
	var total_i := 0
	for e_v in entries:
		var s: Dictionary = (e_v as Dictionary)["shape"]
		total_v += int(s["verts"])
		total_i += (s["idx"] as PackedInt32Array).size()
	var pos := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()
	idx.resize(total_i)
	var at := 0
	var base := 0
	for e_v in entries:
		var e: Dictionary = e_v
		var s: Dictionary = e["shape"]
		var lift := Transform3D(Basis.IDENTITY, Vector3(0.0, float(e["level"]), 0.0))
		pos.append_array(lift * (s["pos0"] as PackedVector3Array))
		uv.append_array(s["uv"] as PackedVector2Array)
		col.append_array(s["color"] as PackedColorArray)
		var si: PackedInt32Array = s["idx"]
		for k in si.size():
			idx[at + k] = si[k] + base
		at += si.size()
		base += int(s["verts"])
	var nrm := PackedVector3Array()
	nrm.resize(pos.size())
	nrm.fill(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pos
	arrays[Mesh.ARRAY_NORMAL] = nrm
	arrays[Mesh.ARRAY_COLOR] = col
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = idx
	return arrays


# ---------------------------------------------------------------------------
# Rivers
# ---------------------------------------------------------------------------

class River:
	var g: Grid
	var nx := 0
	var nz := 0
	var h := 1.0
	var total := 0
	var ins := PackedInt32Array()
	var offs4 := PackedInt32Array()
	var offs8 := PackedInt32Array()
	var gnd := PackedFloat32Array()
	var comp := PackedInt32Array()
	var comp_first := PackedInt32Array()
	var s := PackedFloat32Array()
	var dir := PackedVector2Array()
	var lvl := PackedFloat32Array()
	var speed := PackedFloat32Array()
	## The water plus a ring about 1.5 cells round it, where the distance to the
	## outlet is also solved: a bank node then has a whole stencil and the front
	## does not lag along a staircase bank.
	var fm := PackedByteArray()
	var fm_list := PackedInt32Array()
	var ground_fn: Callable

	func _init(grid: Grid, fn: Callable) -> void:
		g = grid
		ground_fn = fn
		nx = g.nx
		nz = g.nz
		h = g.cell
		total = nx * nz
		offs4 = PackedInt32Array([-1, 1, -nx, nx])
		offs8 = PackedInt32Array([-1, 1, -nx, nx, -nx - 1, -nx + 1, nx - 1, nx + 1])
		for k in total:
			if g.inside[k] == 1:
				ins.append(k)
		fm.resize(total)
		for k in total:
			var ci := k % nx
			var cj := k / nx
			if ci < 1 or cj < 1 or ci > nx - 2 or cj > nz - 2:
				continue
			if g.d[k] > -RING_CELLS * h:
				fm[k] = 1
				fm_list.append(k)

	func node_x(n: int) -> float:
		return g.ox + float(n % nx) * h

	func node_z(n: int) -> float:
		return g.oz + float(n / nx) * h

	func sample_ground() -> void:
		gnd.resize(total)
		for n in ins:
			var gy: float = ground_fn.call(node_x(n), node_z(n))
			gnd[n] = gy

	# --- connected pieces of water -----------------------------------------
	func label_components() -> int:
		comp.resize(total)
		comp.fill(-1)
		var queue := PackedInt32Array()
		queue.resize(maxi(ins.size(), 1))
		var ncomp := 0
		for k in ins:
			if comp[k] != -1:
				continue
			var head := 0
			var tail := 1
			queue[0] = k
			comp[k] = ncomp
			while head < tail:
				var n := queue[head]
				head += 1
				for o in offs8:
					var m := n + o
					if g.inside[m] == 1 and comp[m] == -1:
						comp[m] = ncomp
						queue[tail] = m
						tail += 1
			comp_first.append(k)
			ncomp += 1
		return ncomp

	## Hop-count flood from `starts` (one node per component, -1 = skip); the
	## node farthest from each start.
	func far_nodes(starts: PackedInt32Array) -> PackedInt32Array:
		var far := PackedInt32Array()
		far.resize(starts.size())
		far.fill(-1)
		var hop := PackedInt32Array()
		hop.resize(total)
		hop.fill(-1)
		var queue := PackedInt32Array()
		queue.resize(maxi(ins.size(), 1))
		var tail := 0
		for c in starts.size():
			if starts[c] >= 0:
				queue[tail] = starts[c]
				tail += 1
				hop[starts[c]] = 0
				far[c] = starts[c]
		var head := 0
		while head < tail:
			var n := queue[head]
			head += 1
			far[comp[n]] = n
			for o in offs8:
				var m := n + o
				if g.inside[m] == 1 and hop[m] == -1:
					hop[m] = hop[n] + 1
					queue[tail] = m
					tail += 1
		return far

	func mean_ground_near(n: int, r: int) -> float:
		var c := comp[n]
		var ci := n % nx
		var cj := n / nx
		var sum := 0.0
		var cnt := 0
		for dj in range(-r, r + 1):
			for di in range(-r, r + 1):
				var i := ci + di
				var j := cj + dj
				if i < 0 or i >= nx or j < 0 or j >= nz:
					continue
				var m := j * nx + i
				if g.inside[m] == 1 and comp[m] == c:
					sum += gnd[m]
					cnt += 1
		return sum / float(maxi(cnt, 1))

	## The outlet node of every component: where a waterway line leaves the
	## water (the last inside point of the line with the longest run inside),
	## else the end of the water with the lower ground.
	func find_outlets(ncomp: int, lines: Array) -> PackedInt32Array:
		var out := PackedInt32Array()
		out.resize(ncomp)
		out.fill(-1)
		var best_len := PackedFloat32Array()
		best_len.resize(ncomp)
		var rect := Rect2(g.ox, g.oz, float(nx) * h, float(nz) * h)
		for line_v in lines:
			var line: PackedVector2Array = line_v
			if line.size() < 2:
				continue
			var seg_len := {}
			var seg_last := {}
			for si in line.size() - 1:
				var a := line[si]
				var b := line[si + 1]
				if not rect.intersects(Rect2(a, Vector2.ZERO).expand(b)):
					continue
				var length := a.distance_to(b)
				var steps := maxi(int(ceilf(length / (h * 0.5))), 1)
				var step_len := length / float(steps)
				for st in steps:
					var p := a.lerp(b, (float(st) + 0.5) / float(steps))
					var ci := roundi((p.x - g.ox) / h)
					var cj := roundi((p.y - g.oz) / h)
					if ci < 0 or ci >= nx or cj < 0 or cj >= nz:
						continue
					var n := cj * nx + ci
					if g.inside[n] == 0:
						continue
					var c: int = comp[n]
					seg_len[c] = float(seg_len.get(c, 0.0)) + step_len
					seg_last[c] = n
			for c_v in seg_len.keys():
				var c2: int = c_v
				var l: float = seg_len[c2]
				if l >= 3.0 * h and l > best_len[c2]:
					best_len[c2] = l
					out[c2] = int(seg_last[c2])
		var need := false
		var starts := PackedInt32Array()
		starts.resize(ncomp)
		for c in ncomp:
			if out[c] < 0:
				need = true
				starts[c] = comp_first[c]
			else:
				starts[c] = -1
		if need:
			var a_end := far_nodes(starts)
			var b_end := far_nodes(a_end)
			for c in ncomp:
				if out[c] >= 0:
					continue
				var ea := a_end[c]
				var eb := b_end[c]
				if ea < 0 or eb < 0:
					out[c] = comp_first[c]
				elif mean_ground_near(ea, 4) <= mean_ground_near(eb, 4):
					out[c] = ea
				else:
					out[c] = eb
		for c in ncomp:
			if out[c] >= 0:
				out[c] = centre_outlet(out[c])
		return out

	## The outlet moved to the middle of the river there (the node farthest from
	## the bank within about the river's width, nearest the given one), so the
	## seed disc spans the whole cross-section and the fronts run square across.
	func centre_outlet(o: int) -> int:
		var c := comp[o]
		var oi := o % nx
		var oj := o / nx
		var rw := int(ceilf(60.0 / h))
		var hw := 0.0
		for dj in range(-rw, rw + 1):
			for di in range(-rw, rw + 1):
				var i := oi + di
				var j := oj + dj
				if i < 0 or i >= nx or j < 0 or j >= nz:
					continue
				var m := j * nx + i
				if g.inside[m] == 1 and comp[m] == c:
					hw = maxf(hw, g.d[m])
		var rr := minf(1.5 * hw, 250.0)
		var rc := int(ceilf(rr / h))
		var best := o
		var best_r := INF
		for dj in range(-rc, rc + 1):
			for di in range(-rc, rc + 1):
				var rad2 := float(di * di + dj * dj) * h * h
				if rad2 > rr * rr or rad2 >= best_r:
					continue
				var i2 := oi + di
				var j2 := oj + dj
				if i2 < 0 or i2 >= nx or j2 < 0 or j2 >= nz:
					continue
				var m2 := j2 * nx + i2
				if g.inside[m2] == 0 or comp[m2] != c:
					continue
				if g.d[m2] >= hw - 0.75 * h:
					best_r = rad2
					best = m2
		return best

	## The nodes that start the distance at 0 for each outlet: the part of the
	## river downstream of a straight cut across it at the outlet (as wide as
	## the river there), so the fronts run square across from the first node. The
	## cut is square to the river's axis there (the principal axis of the water
	## round the outlet; the river lies on the side the water is).
	func seeds_for(outlets: PackedInt32Array) -> PackedInt32Array:
		var seeds := PackedInt32Array()
		for c in outlets.size():
			var o := outlets[c]
			if o < 0:
				continue
			var oi := o % nx
			var oj := o / nx
			var rw := int(ceilf(60.0 / h))
			var hw := 0.0
			for dj in range(-rw, rw + 1):
				for di in range(-rw, rw + 1):
					var i := oi + di
					var j := oj + dj
					if i < 0 or i >= nx or j < 0 or j >= nz:
						continue
					var m := j * nx + i
					if g.inside[m] == 1 and comp[m] == c:
						hw = maxf(hw, g.d[m])
			# The axis: principal direction of the water within ~4 half-widths.
			var rp := clampf(4.0 * hw, 8.0 * h, 300.0)
			var rpc := int(ceilf(rp / h))
			var cnt := 0.0
			var mx := 0.0
			var mz := 0.0
			var sxx := 0.0
			var szz := 0.0
			var sxz := 0.0
			for dj in range(-rpc, rpc + 1):
				for di in range(-rpc, rpc + 1):
					if float(di * di + dj * dj) * h * h > rp * rp:
						continue
					var i3 := oi + di
					var j3 := oj + dj
					if i3 < 0 or i3 >= nx or j3 < 0 or j3 >= nz:
						continue
					var m3 := j3 * nx + i3
					if g.inside[m3] == 0 or comp[m3] != c:
						continue
					var fx := float(di)
					var fz := float(dj)
					cnt += 1.0
					mx += fx
					mz += fz
					sxx += fx * fx
					szz += fz * fz
					sxz += fx * fz
			var ax := Vector2(1.0, 0.0)
			if cnt > 3.0:
				mx /= cnt
				mz /= cnt
				var cxx := sxx / cnt - mx * mx
				var czz := szz / cnt - mz * mz
				var cxz := sxz / cnt - mx * mz
				var ang := 0.5 * atan2(2.0 * cxz, cxx - czz)
				ax = Vector2(cos(ang), sin(ang))
				# Pointing from the water toward the outlet (the mean is at
				# (mx, mz) cells from the outlet, so the outlet is at -mean).
				var toward := -Vector2(mx, mz)
				if toward.dot(ax) < 0.0:
					ax = -ax
			var rr := minf(2.0 * hw + 2.0 * h, 250.0)
			var rc := int(ceilf(rr / h))
			var added := 0
			for dj in range(-rc, rc + 1):
				for di in range(-rc, rc + 1):
					if float(di * di + dj * dj) * h * h > rr * rr:
						continue
					if float(di) * ax.x + float(dj) * ax.y < -0.25:
						continue
					var i2 := oi + di
					var j2 := oj + dj
					if i2 < 0 or i2 >= nx or j2 < 0 or j2 >= nz:
						continue
					var m2 := j2 * nx + i2
					if g.inside[m2] == 1 and comp[m2] == c:
						seeds.append(m2)
						added += 1
			if added == 0:
				seeds.append(o)
		return seeds

	## Fast marching (first order) over the water and its ring from `seeds`: the
	## distance, through the water, to the outlet.
	## (A version with the water slow near the bank was tried for the flow
	## direction: its fronts bulge in the middle and the flow turns toward the
	## banks, which is worse than the plain distance's lag in a bend.)
	func march(seeds: PackedInt32Array) -> PackedFloat32Array:
		var field := PackedFloat32Array()
		field.resize(total)
		field.fill(INF)
		var done := PackedByteArray()
		done.resize(total)
		var heap := Heap.new()
		for k in seeds:
			field[k] = 0.0
			heap.push(0.0, k)
		while heap.n > 0:
			var id := heap.pop()
			if done[id] == 1:
				continue
			done[id] = 1
			for o in offs4:
				var q := id + o
				if fm[q] == 0 or done[q] == 1:
					continue
				var c := h
				var a := INF
				if done[q - 1] == 1:
					a = field[q - 1]
				if done[q + 1] == 1:
					a = minf(a, field[q + 1])
				var b := INF
				if done[q - nx] == 1:
					b = field[q - nx]
				if done[q + nx] == 1:
					b = minf(b, field[q + nx])
				var tn: float
				if a == INF:
					tn = b + c
				elif b == INF:
					tn = a + c
				else:
					var df := absf(a - b)
					if df >= c:
						tn = minf(a, b) + c
					else:
						tn = 0.5 * (a + b + sqrt(2.0 * c * c - df * df))
				if tn < field[q]:
					field[q] = tn
					heap.push(tn, q)
		# A ring node the water never reached drops out (INF would spread).
		for k in fm_list:
			if field[k] == INF:
				fm[k] = 0
		return field

	## `arr` smoothed `passes` times over the water (4 neighbours, the bank
	## mirrored: only neighbours inside count).
	func smooth(arr: PackedFloat32Array, passes: int, use_ring: bool = false) -> PackedFloat32Array:
		var a := arr.duplicate()
		var b := arr.duplicate()
		var nodes := fm_list if use_ring else ins
		var mask := fm if use_ring else g.inside
		for _p in passes:
			for n in nodes:
				if mask[n] == 0:
					continue
				var sum := a[n]
				var cnt := 1.0
				for o in offs4:
					var m := n + o
					if mask[m] == 1:
						sum += a[m]
						cnt += 1.0
				b[n] = sum / cnt
			var t := a
			a = b
			b = t
		return a

	## Central differences over the water (one-sided at the bank; `use_ring`
	## also looks at the ring round it).
	func gradient(arr: PackedFloat32Array, use_ring: bool = false) -> PackedVector2Array:
		var out := PackedVector2Array()
		out.resize(total)
		var inv2 := 0.5 / h
		var inv1 := 1.0 / h
		var mask := fm if use_ring else g.inside
		for n in ins:
			var gx := 0.0
			var gz := 0.0
			var l := mask[n - 1] == 1
			var r := mask[n + 1] == 1
			if l and r:
				gx = (arr[n + 1] - arr[n - 1]) * inv2
			elif r:
				gx = (arr[n + 1] - arr[n]) * inv1
			elif l:
				gx = (arr[n] - arr[n - 1]) * inv1
			var u := mask[n - nx] == 1
			var d := mask[n + nx] == 1
			if u and d:
				gz = (arr[n + nx] - arr[n - nx]) * inv2
			elif d:
				gz = (arr[n + nx] - arr[n]) * inv1
			elif u:
				gz = (arr[n] - arr[n - nx]) * inv1
			out[n] = Vector2(gx, gz)
		return out

	## The flow direction at every node: down the (smoothed) distance, kept off
	## the bank, nodes with no slope (the outlet disc) taking their nearest
	## neighbour's.
	func flow_directions(ncomp: int) -> void:
		var gs := gradient(s, true)
		var gd := gradient(g.d)
		dir.resize(total)
		var valid := PackedByteArray()
		valid.resize(total)
		var queue := PackedInt32Array()
		queue.resize(maxi(ins.size(), 1))
		var tail := 0
		for n in ins:
			var v := gs[n]
			var l := v.length()
			if l < 1e-3 or s[n] <= 0.0:
				continue
			var dr := -v / l
			if g.d[n] < 1.5 * h:
				var gdl := gd[n].length()
				if gdl > 0.3:
					var nin := gd[n] / gdl
					var dp := dr.dot(nin)
					if dp < 0.0:
						var moved := dr - nin * dp
						if moved.length() > 0.05:
							dr = moved.normalized()
						else:
							var tang := Vector2(-nin.y, nin.x)
							dr = tang if tang.dot(dr) >= 0.0 else -tang
			dir[n] = dr
			valid[n] = 1
			queue[tail] = n
			tail += 1
		var measured := valid.duplicate()
		var head := 0
		while head < tail:
			var n2 := queue[head]
			head += 1
			for o in offs4:
				var m := n2 + o
				if g.inside[m] == 1 and valid[m] == 0:
					dir[m] = dir[n2]
					valid[m] = 1
					queue[tail] = m
					tail += 1
		for n in ins:
			if valid[n] == 0:
				dir[n] = Vector2(0.0, 1.0)
		_settle_directions(measured)

	## Near the bank the front lags (a staircase bank gives each node one
	## neighbour to measure from), so the directions there are the interior's:
	## nodes within ~3 cells of the bank copy the direction of the nearest node
	## further in, then the whole field is smoothed a little. The flow then runs
	## along the banks, and one river has one smooth direction.
	func _settle_directions(measured: PackedByteArray) -> void:
		var thr := minf(DIR_BANK_CELLS * h, 0.5 * g.maxd)
		var done := PackedByteArray()
		done.resize(total)
		var queue := PackedInt32Array()
		queue.resize(maxi(ins.size(), 1))
		var tail := 0
		for n in ins:
			if g.d[n] >= thr and measured[n] == 1 and s[n] >= 3.0 * h:
				done[n] = 1
				queue[tail] = n
				tail += 1
		var head := 0
		while head < tail:
			var n2 := queue[head]
			head += 1
			for o in offs4:
				var m := n2 + o
				if g.inside[m] == 1 and done[m] == 0:
					dir[m] = dir[n2]
					done[m] = 1
					queue[tail] = m
					tail += 1
		# The channel's own direction: along the nearest bank. The shortest way
		# to the outlet cuts the inside of a bend, which the water does not; the
		# bank's tangent is local. Used where the distance field has a clear
		# slope (not on the middle line of the river) and where the nearest bank
		# runs the way the river does (not an end wall).
		var gdn := gradient(smooth(g.d, 3))
		for n in ins:
			var gv := gdn[n]
			var gl := gv.length()
			if gl < 0.3:
				continue
			var tv := Vector2(-gv.y, gv.x) / gl
			var ds := dir[n]
			var along := tv.dot(ds)
			if along < 0.0:
				tv = -tv
				along = -along
			var w := smoothstep(0.3, 0.7, gl) * smoothstep(0.5, 0.85, along)
			if w > 0.0:
				dir[n] = (ds * (1.0 - w) + tv * w).normalized()
		var dx := PackedFloat32Array()
		var dz := PackedFloat32Array()
		dx.resize(total)
		dz.resize(total)
		for n in ins:
			dx[n] = dir[n].x
			dz[n] = dir[n].y
		dx = smooth(dx, DIR_SMOOTH_PASSES)
		dz = smooth(dz, DIR_SMOOTH_PASSES)
		for n in ins:
			var v := Vector2(dx[n], dz[n])
			var l := v.length()
			dir[n] = v / l if l > 1e-4 else dir[n]

	## The level of the water at every node: a middle-high percentile of the
	## ground in ~25 m pieces, made non-increasing downstream (pool adjacent
	## violators over the tree of pieces), then blended along the river by the
	## distance to the outlet so there are no steps.
	func fit_levels() -> void:
		lvl.resize(total)
		var bin_w := maxf(BIN_M, 2.0 * h)
		var bin := PackedInt32Array()
		bin.resize(total)
		for n in ins:
			bin[n] = int(s[n] / bin_w)
		# Pieces: connected nodes of one bin.
		var piece := PackedInt32Array()
		piece.resize(total)
		piece.fill(-1)
		var queue := PackedInt32Array()
		queue.resize(maxi(ins.size(), 1))
		var npieces := 0
		var p_count := PackedInt32Array()
		var p_bin := PackedInt32Array()
		var p_sum_s := PackedFloat64Array()
		for k in ins:
			if piece[k] != -1:
				continue
			var head := 0
			var tail := 1
			queue[0] = k
			piece[k] = npieces
			var sum := 0.0
			while head < tail:
				var n := queue[head]
				head += 1
				sum += s[n]
				for o in offs8:
					var m := n + o
					if g.inside[m] == 1 and piece[m] == -1 and bin[m] == bin[k]:
						piece[m] = npieces
						queue[tail] = m
						tail += 1
			p_count.append(tail)
			p_bin.append(bin[k])
			p_sum_s.append(sum)
			npieces += 1
		# Raw level per piece: the ground of the nodes away from the bank.
		var core_n := PackedInt32Array()
		core_n.resize(npieces)
		for n in ins:
			if g.d[n] > 1.5 * h:
				core_n[piece[n]] += 1
		var ofs := PackedInt32Array()
		ofs.resize(npieces + 1)
		for p in npieces:
			var cnt := core_n[p] if core_n[p] >= 3 else p_count[p]
			ofs[p + 1] = ofs[p] + cnt
		var vals := PackedFloat32Array()
		vals.resize(ofs[npieces])
		var put := ofs.slice(0, npieces)
		for n in ins:
			var p := piece[n]
			if core_n[p] >= 3 and g.d[n] <= 1.5 * h:
				continue
			vals[put[p]] = gnd[n]
			put[p] += 1
		var raw := PackedFloat64Array()
		raw.resize(npieces)
		for p in npieces:
			var sl := vals.slice(ofs[p], ofs[p + 1])
			sl.sort()
			raw[p] = sl[clampi(roundi(LEVEL_PERCENTILE * float(sl.size() - 1)), 0, sl.size() - 1)]
		# Tree: each piece drains to the piece below it (bin - 1) it touches most.
		var contact := {}
		for n in ins:
			var p := piece[n]
			for o in offs4:
				var m := n + o
				if g.inside[m] == 1 and bin[m] == bin[n] - 1:
					var key := p * npieces + piece[m]
					contact[key] = int(contact.get(key, 0)) + 1
		var down := PackedInt32Array()
		down.resize(npieces)
		down.fill(-1)
		var down_cnt := PackedInt32Array()
		down_cnt.resize(npieces)
		for key_v in contact.keys():
			var key2: int = key_v
			var p2 := key2 / npieces
			var q2 := key2 % npieces
			var c: int = contact[key_v]
			if c > down_cnt[p2] or (c == down_cnt[p2] and (down[p2] < 0 or q2 < down[p2])):
				down_cnt[p2] = c
				down[p2] = q2
		# Pool adjacent violators: upstream must not sit lower than downstream.
		var uf := PackedInt32Array()
		uf.resize(npieces)
		var bw := PackedFloat64Array()
		bw.resize(npieces)
		var bl := PackedFloat64Array()
		bl.resize(npieces)
		for p in npieces:
			uf[p] = p
			bw[p] = float(p_count[p])
			bl[p] = raw[p] * float(p_count[p])
		var changed := true
		var guard := 0
		while changed and guard < 400:
			changed = false
			guard += 1
			for p in npieces:
				var q := down[p]
				if q < 0:
					continue
				var bp := _find(uf, p)
				var bq := _find(uf, q)
				if bp == bq:
					continue
				if bl[bp] / bw[bp] < bl[bq] / bw[bq] - 1e-4:
					uf[bq] = bp
					bw[bp] += bw[bq]
					bl[bp] += bl[bq]
					changed = true
		var plevel := PackedFloat64Array()
		plevel.resize(npieces)
		var ps := PackedFloat64Array()
		ps.resize(npieces)
		for p in npieces:
			var b := _find(uf, p)
			plevel[p] = bl[b] / bw[b]
			ps[p] = p_sum_s[p] / float(p_count[p])
		# What lies upstream of a piece: its children's mean level and centre.
		var up_w := PackedFloat64Array()
		up_w.resize(npieces)
		var up_l := PackedFloat64Array()
		up_l.resize(npieces)
		var up_s := PackedFloat64Array()
		up_s.resize(npieces)
		for p in npieces:
			var q := down[p]
			if q >= 0:
				var w := float(p_count[p])
				up_w[q] += w
				up_l[q] += plevel[p] * w
				up_s[q] += ps[p] * w
		for n in ins:
			var p := piece[n]
			var sv := s[n]
			var lp := plevel[p]
			var l_out := lp
			if sv <= ps[p]:
				var q := down[p]
				if q >= 0 and ps[p] - ps[q] > 1e-3:
					var t := clampf((ps[p] - sv) / (ps[p] - ps[q]), 0.0, 1.0)
					l_out = lerpf(lp, plevel[q], t)
			elif up_w[p] > 0.0:
				var ul := up_l[p] / up_w[p]
				var us := up_s[p] / up_w[p]
				if us - ps[p] > 1e-3:
					var t2 := clampf((sv - ps[p]) / (us - ps[p]), 0.0, 1.0)
					l_out = lerpf(lp, ul, t2)
			lvl[n] = l_out

	static func _find(uf: PackedInt32Array, x: int) -> int:
		var r := x
		while uf[r] != r:
			r = uf[r]
		var c := x
		while uf[c] != r:
			var nxt := uf[c]
			uf[c] = r
			c = nxt
		return r

	func flow_speeds() -> void:
		var gl := gradient(lvl)
		var raw := PackedFloat32Array()
		raw.resize(total)
		for n in ins:
			raw[n] = clampf(sqrt(gl[n].length() / SPEED_SLOPE), SPEED_MIN, 1.0)
		speed = smooth(raw, 2)


## Solves a flowing area: {ok, arrays (mesh arrays), grid {ox, oz, cell, nx, nz,
## ys, sig}, verts, ms} or {} when the grid cannot take it (fall back to
## flat_river). `lines` = the waterway centrelines near it (downstream order).
## `ground_fn` = (x, z) -> ground height WITHOUT the carved channels.
## opts.mouths = PackedVector3Array: where a carved stream channel enters or
## leaves the area, with the height the water has there. The surface comes
## down to it (it never rises), so the end of the area meets the stream
## instead of hanging over its channel.
## opts.debug adds the per-node fields (the selftests read them).
static func solve_river(poly: PackedVector2Array, cell: float, lines: Array,
		ground_fn: Callable, opts: Dictionary = {}) -> Dictionary:
	var t_start := Time.get_ticks_usec()
	var ring := open_ring(poly)
	# The distance to the bank is exact out to the river's half-width (the flow
	# direction reads its slope), so the window follows the river's width.
	var hw_est := mean_width(ring)
	var window := clampi(int(ceilf(1.3 * hw_est / cell)) + 1, 3, RIVER_WINDOW_MAX)
	var g := rasterise(ring, cell, window)
	if g == null or g.count < MIN_INSIDE or g.maxd < cell:
		return {}
	var r := River.new(g, ground_fn)
	r.sample_ground()
	var ncomp := r.label_components()
	var outlets := r.find_outlets(ncomp, lines)
	var seeds := r.seeds_for(outlets)
	r.s = r.smooth(r.march(seeds), SMOOTH_PASSES, true)
	r.flow_directions(ncomp)
	r.fit_levels()
	r.flow_speeds()
	var nx := g.nx
	var h := g.cell
	var total := nx * g.nz

	# --- surface: level + offset + lift where the ground stands over it ----
	var yb := PackedFloat32Array()
	yb.resize(total)
	var lift_raw := PackedFloat32Array()
	lift_raw.resize(total)
	var over := PackedFloat32Array()
	over.resize(total)
	var apart := false
	for n in r.ins:
		over[n] = r.gnd[n] - r.lvl[n]
		apart = apart or over[n] > LIFT_MAX_M or over[n] < -BROAD_OVER_M
	if apart:
		over = r.smooth(over, BROAD_PASSES)
	for n in r.ins:
		var base := r.lvl[n] + FLOW_OFFSET_M
		var cap := LIFT_MAX_M
		if apart:
			var shift := over[n] - clampf(over[n], -BROAD_OVER_M, BROAD_UNDER_M)
			base += shift
			cap = lerpf(LIFT_MAX_M, BROAD_LIFT_M, smoothstep(0.5, 3.0, absf(shift)))
		yb[n] = base
		if g.d[n] > h:
			lift_raw[n] = clampf(r.gnd[n] + LIFT_MARGIN_M - base, 0.0, cap)
	# Dilated one cell (not into the rim), blurred, never under the raw lift.
	var lift_d := lift_raw.duplicate()
	for n in r.ins:
		if g.d[n] <= 0.5 * h:
			continue
		var peak := lift_raw[n]
		for o in r.offs8:
			var q := n + o
			if g.inside[q] == 1:
				peak = maxf(peak, lift_raw[q])
		lift_d[n] = peak
	var lift_b := r.smooth(lift_d, 1)
	var y := PackedFloat32Array()
	y.resize(total)
	for n in r.ins:
		var fade := smoothstep(0.5 * h, 1.5 * h, g.d[n])
		var lf := maxf(lift_b[n], lift_raw[n]) * fade
		yb[n] += lf
		# Where the bank is lower than the water the edge would float: it
		# comes down to the ground there, blended over two cells.
		var rim := minf(yb[n], r.gnd[n] + RIM_GROUND_M)
		y[n] = lerpf(rim, yb[n], smoothstep(0.0, 2.0 * h, g.d[n]))
	var mouths: PackedVector3Array = opts.get("mouths", PackedVector3Array())
	var reach := clampf(1.5 * hw_est, MOUTH_REACH_MIN, MOUTH_REACH_MAX)
	for m in mouths:
		var rc := int(ceilf(reach / h))
		var ci := roundi((m.x - g.ox) / h)
		var cj := roundi((m.z - g.oz) / h)
		for j in range(maxi(cj - rc, 0), mini(cj + rc, g.nz - 1) + 1):
			for i in range(maxi(ci - rc, 0), mini(ci + rc, nx - 1) + 1):
				var n := j * nx + i
				if g.inside[n] == 1:
					y[n] = mouth_y(m, reach, r.node_x(n), r.node_z(n), y[n])
	var gy := r.gradient(y)

	# --- the vertices ------------------------------------------------------
	var mesh := triangulate(g)
	var nv := mesh.vx.size()
	var pos := PackedVector3Array()
	pos.resize(nv)
	var nrm := PackedVector3Array()
	nrm.resize(nv)
	var col := PackedColorArray()
	col.resize(nv)
	var uv := PackedVector2Array()
	uv.resize(nv)
	var uv2 := PackedVector2Array()
	uv2.resize(nv)
	for v in nv:
		var n := mesh.vsrc[v]
		var vx := mesh.vx[v]
		var vz := mesh.vz[v]
		var yv := y[n]
		var a := 0.0
		if mesh.vrim[v] == 1:
			var gv: float = ground_fn.call(vx, vz)
			yv = minf(yb[n], gv + RIM_GROUND_M)
			for m in mouths:
				yv = mouth_y(m, reach, vx, vz, yv)
		else:
			a = clampf(g.d[n] / BANK_SCALE_M, 0.0, 1.0)
		pos[v] = Vector3(vx, yv, vz)
		var sl := gy[n]
		var steep := smoothstep(SLOPE_NORMAL_LO, SLOPE_NORMAL_HI, sl.length())
		nrm[v] = Vector3.UP.lerp(Vector3(-sl.x, 1.0, -sl.y).normalized(), steep).normalized()
		var dr := r.dir[n]
		col[v] = Color(dr.x * 0.5 + 0.5, dr.y * 0.5 + 0.5, r.speed[n], a)
		uv[v] = Vector2(vx, vz)
		uv2[v] = Vector2(0.0, 1.0)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pos
	arrays[Mesh.ARRAY_NORMAL] = nrm
	arrays[Mesh.ARRAY_COLOR] = col
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_INDEX] = mesh.idx
	var ys := PackedFloat32Array()
	ys.resize(total)
	ys.fill(NAN)
	for n in r.ins:
		ys[n] = y[n]
	var out := {"ok": true, "kind": "river", "arrays": arrays, "verts": nv,
		"grid": {"ox": g.ox, "oz": g.oz, "cell": h, "nx": nx, "nz": g.nz, "ys": ys, "sig": hash(ys)},
		"ms": float(Time.get_ticks_usec() - t_start) / 1000.0, "cell": cell, "inside": r.ins.size()}
	if bool(opts.get("debug", false)):
		out["nodes"] = {"inside": g.inside, "y": y, "level": r.lvl, "dir": r.dir, "speed": r.speed,
			"d": g.d, "ground": r.gnd, "s": r.s, "comp": r.comp, "outlets": outlets, "lift": lift_b}
	return out


## `y` at (x, z) brought down toward the mouth `m`: the mouth's own height beside
## it, untouched `reach` metres away.
static func mouth_y(m: Vector3, reach: float, x: float, z: float, y: float) -> float:
	var dx := x - m.x
	var dz := z - m.z
	var d2 := dx * dx + dz * dz
	if d2 >= reach * reach or y <= m.y:
		return y
	return lerpf(m.y, y, smoothstep(0.15 * reach, reach, sqrt(d2)))


## What a river becomes when the grid cannot take it (a sliver): the ear-clipped
## outline laid on the ground, with a flow along its long axis toward the lower
## end. It is too narrow for its few facets to show.
static func flat_river(poly: PackedVector2Array, ground_fn: Callable) -> Dictionary:
	var ring := open_ring(poly)
	var n := ring.size()
	if n < 3:
		return {}
	var tris := Geometry2D.triangulate_polygon(ring)
	if tris.is_empty():
		return {}
	var heights := PackedFloat32Array()
	heights.resize(n)
	var mean := Vector2.ZERO
	for i in n:
		var gy: float = ground_fn.call(ring[i].x, ring[i].y)
		heights[i] = gy
		mean += ring[i]
	mean /= float(n)
	# Long axis (principal direction of the corners), pointed at the lower end.
	var sxx := 0.0
	var sxz := 0.0
	var szz := 0.0
	for p in ring:
		var q := p - mean
		sxx += q.x * q.x
		sxz += q.x * q.y
		szz += q.y * q.y
	var ang := 0.5 * atan2(2.0 * sxz, sxx - szz)
	var axis := Vector2(cos(ang), sin(ang))
	var hi_sum := 0.0
	var hi_n := 0
	var lo_sum := 0.0
	var lo_n := 0
	for i in n:
		if (ring[i] - mean).dot(axis) >= 0.0:
			hi_sum += heights[i]
			hi_n += 1
		else:
			lo_sum += heights[i]
			lo_n += 1
	if hi_n > 0 and lo_n > 0 and hi_sum / float(hi_n) > lo_sum / float(lo_n):
		axis = -axis
	var pos := PackedVector3Array()
	pos.resize(n)
	var nrm := PackedVector3Array()
	nrm.resize(n)
	nrm.fill(Vector3.UP)
	var col := PackedColorArray()
	col.resize(n)
	var uv := PackedVector2Array()
	uv.resize(n)
	var uv2 := PackedVector2Array()
	uv2.resize(n)
	for i in n:
		pos[i] = Vector3(ring[i].x, heights[i] + RIM_GROUND_M, ring[i].y)
		col[i] = Color(axis.x * 0.5 + 0.5, axis.y * 0.5 + 0.5, SPEED_MIN, 1.0)
		uv[i] = ring[i]
		uv2[i] = Vector2(0.0, 1.0)
	var idx := PackedInt32Array()
	idx.resize(tris.size())
	for t in range(0, tris.size(), 3):
		var a := ring[tris[t]]
		var b := ring[tris[t + 1]]
		var c := ring[tris[t + 2]]
		var cross := (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
		if cross >= 0.0:
			idx[t] = tris[t]
			idx[t + 1] = tris[t + 1]
		else:
			idx[t] = tris[t + 1]
			idx[t + 1] = tris[t]
		idx[t + 2] = tris[t + 2]
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pos
	arrays[Mesh.ARRAY_NORMAL] = nrm
	arrays[Mesh.ARRAY_COLOR] = col
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_INDEX] = idx
	return {"ok": true, "kind": "river", "flat": true, "arrays": arrays, "verts": n,
		"grid": {}}


## Mesh arrays for several river shapes (each {arrays}) as one set; the
## indices are offset, so use it only for small bodies.
static func concat_arrays(list: Array) -> Array:
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	var col := PackedColorArray()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()
	for a_v in list:
		var a: Array = a_v
		var base := pos.size()
		pos.append_array(a[Mesh.ARRAY_VERTEX])
		nrm.append_array(a[Mesh.ARRAY_NORMAL])
		col.append_array(a[Mesh.ARRAY_COLOR])
		uv.append_array(a[Mesh.ARRAY_TEX_UV])
		uv2.append_array(a[Mesh.ARRAY_TEX_UV2])
		var ai: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		var at := idx.size()
		idx.resize(at + ai.size())
		for k in ai.size():
			idx[at + k] = ai[k] + base
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pos
	arrays[Mesh.ARRAY_NORMAL] = nrm
	arrays[Mesh.ARRAY_COLOR] = col
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_INDEX] = idx
	return arrays
