class_name StreetGrader
extends RefCounted

## The ground the streets need (F-058 phase 3a), pure and worker-safe: per 96 m
## tile the city layer's deltas and the drop of the DRAWN ground under the ribbon.
##
## Within MARGIN of a street's edge the ground IS the street (D4: the street's top
## is the ground; no second collider). Past it, side slopes of 3:1 out to SIDE m
## (then steeper) keep the land within reach of the street and leave it alone
## beyond. Where streets overlap, the drawn ground stays under the lowest one.
## Over a carved stream the side slopes leave the channel as it is.
##
## `delta` = the height wanted − (base + edits + channel); D6 puts the city layer
## between the channels and the terraces. Every street tile carries GHOST_LIFT so
## it counts as edited even where the street needs no change: the broad ground is
## then sunk under it and its big triangles never cut across a street's edge.
## `drop` (>= 0) is applied to the drawn tile mesh only (D5): queries and colliders
## never see it.

const SINK := 0.06
## The ground is level with the street this far past its edge (> a cell's diagonal).
const MARGIN := 2.2
## Side slopes end here (m past the edge).
const SIDE := 12.0
const GHOST_LIFT := 0.0015
## A cell this far under the channel layer's surface is a stream: side slopes skip it.
const STREAM_CUT := 0.05
const CELL := TerrainEditTiles.CELL_M
const N := TerrainEditTiles.TILE_CELLS

var ground: StreetGround = null
var quads: Array = []
var polys: Array = []
## Street tiles also stand this far round a street (m), past the side slopes,
## so the broad ground's big cells end clear of it.
var caps: Array = []   # under bridges: [a, b, ya, yb, half width]: the ground stays below
var tc := {}   # tile -> cap indices
var guard := 0.0
var tq := {}   # tile -> quad indices
var tp := {}   # tile -> plate indices
var keys: Array = []


static func make(gr: StreetGround, ribbon: StreetRibbon, guard_m: float, centre: Vector2) -> StreetGrader:
	return make_from(gr, ribbon.quads, ribbon.polys, guard_m, centre)


## The same from a saved ribbon's strips and plates.
static func make_from(gr: StreetGround, q: Array, p: Array, guard_m: float, centre: Vector2) -> StreetGrader:
	var g := StreetGrader.new()
	g.ground = gr
	g.quads = q
	g.polys = p
	g.guard = guard_m
	g._plan(centre)
	return g


func _plan(centre: Vector2) -> void:
	var span := float(N) * CELL
	for qi in quads.size():
		var q: Array = quads[qi]
		var bb := Rect2(q[0], Vector2.ZERO).expand(q[1]).grow(float(q[6]) + maxf(SIDE, guard))
		for tx in range(floori(bb.position.x / span), floori(bb.end.x / span) + 1):
			for tz in range(floori(bb.position.y / span), floori(bb.end.y / span) + 1):
				_push(tq, Vector2i(tx, tz), qi)
	for pi in polys.size():
		var poly: PackedVector2Array = polys[pi][0]
		var bb := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			bb = bb.expand(p)
		bb = bb.grow(maxf(SIDE, guard))
		for tx in range(floori(bb.position.x / span), floori(bb.end.x / span) + 1):
			for tz in range(floori(bb.position.y / span), floori(bb.end.y / span) + 1):
				_push(tp, Vector2i(tx, tz), pi)
	var set := {}
	for k: Vector2i in tq:
		set[k] = true
	for k: Vector2i in tp:
		set[k] = true
	keys = set.keys()
	# Nearest the site first, so the streets you stand on come first.
	keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := ((Vector2(a) + Vector2(0.5, 0.5)) * span).distance_squared_to(centre)
		var db := ((Vector2(b) + Vector2(0.5, 0.5)) * span).distance_squared_to(centre)
		return da < db if da != db else (a.x < b.x if a.x != b.x else a.y < b.y))


static func _push(d: Dictionary, k: Vector2i, v: int) -> void:
	if not d.has(k):
		d[k] = PackedInt32Array()
	var l: PackedInt32Array = d[k]
	l.append(v)
	d[k] = l


## Ground under a bridge's deck stays this far below it, and eases back over this much beside it.
const CAP_GAP := 0.4
const CAP_SIDE := 6.0
## The first metres of a deck lie on its abutment: the ground is held this close under
## it there, 0.3 m by CAP_END_M.
const CAP_END_M := 3.0
const CAP_LIP := 0.03
## From there the ground falls away under it at this slope: a sudden drop is lost on
## the 1.5 m grid, and people's walking map reads it as a cliff.
const CAP_FALL := 0.4


## Adds the ground cut away under decks ({pts, y, w, depth}); call before `tile`.
func set_decks(decks: Array, centre: Vector2) -> void:
	caps.clear()
	for d: Dictionary in decks:
		# A footbridge clears the ground as it was laid out over: this only keeps a bank
		# raised later (a river's bed is carved after the streets) from coming through it.
		var foot := bool(d.get("foot", false))
		var pts: PackedVector2Array = d["pts"]
		var y: PackedFloat32Array = d["y"]
		var ds := float(d["ds"])
		var low := float(d["depth"]) + CAP_GAP
		var under := PackedFloat32Array()
		for i in pts.size():
			var m := ds * mini(i, pts.size() - 1 - i)
			var by := lerpf(CAP_LIP, 0.3, m / CAP_END_M) if m < CAP_END_M else 0.3 + CAP_FALL * (m - CAP_END_M)
			under.append(y[i] - (CAP_LIP if foot else minf(low, by)))
		for i in pts.size() - 1:
			caps.append([pts[i], pts[i + 1], under[i], under[i + 1], float(d["w"]) + (0.3 if foot else 1.0), float(d["t"][i]), float(d["t"][i + 1])])
	tc.clear()
	if caps.is_empty():
		return
	var span := float(N) * CELL
	for ci in caps.size():
		var bb := Rect2(caps[ci][0], Vector2.ZERO).expand(caps[ci][1]).grow(float(caps[ci][4]) + maxf(CAP_SIDE, guard))
		for tx in range(floori(bb.position.x / span), floori(bb.end.x / span) + 1):
			for tz in range(floori(bb.position.y / span), floori(bb.end.y / span) + 1):
				_push(tc, Vector2i(tx, tz), ci)
	var have := {}
	for k: Vector2i in keys:
		have[k] = true
	for k: Vector2i in tc:
		if not have.has(k):
			keys.append(k)
	keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := ((Vector2(a) + Vector2(0.5, 0.5)) * span).distance_squared_to(centre)
		var db := ((Vector2(b) + Vector2(0.5, 0.5)) * span).distance_squared_to(centre)
		return da < db if da != db else (a.x < b.x if a.x != b.x else a.y < b.y))


## The height the ground may not pass at a spot under or beside a deck (INF = free).
func _cap(list: PackedInt32Array, p: Vector2) -> float:
	var out := INF
	for ci: int in list:
		var q: Array = caps[ci]
		var a: Vector2 = q[0]
		var d: Vector2 = (q[1] as Vector2) - a
		var t := (p - a).dot(d) / d.length_squared()
		if t < 0.0 or t > 1.0:
			continue
		var u := d.normalized()
		var lat := (p - a).dot(Vector2(u.y, -u.x))
		var s := absf(lat) - float(q[4])
		if s < CAP_SIDE:
			# It leans with the deck.
			out = minf(out, lerpf(q[2], q[3], t) + lerpf(q[5], q[6], t) * clampf(lat, -float(q[4]), float(q[4])) + maxf(s, 0.0))
	return out


## Tiles worked out early, for what stands on the finished ground (footbridges). `tile`
## hands them on, so nothing is done twice. Filled by one thread, before the others start.
var made := {}


## The ground as the streets leave it: their banks and cuts are in it.
class Finished extends StreetGround:
	var grader: StreetGrader = null

	func at(x: float, z: float) -> float:
		var gx := x / CELL
		var gz := z / CELL
		var i := floori(gx)
		var j := floori(gz)
		var fx := gx - i
		var fz := gz - j
		return lerpf(lerpf(_h(i, j), _h(i + 1, j), fx), lerpf(_h(i, j + 1), _h(i + 1, j + 1), fx), fz)

	func under(x: float, z: float) -> float:
		return at(x, z)

	func _h(i: int, j: int) -> float:
		var key := Vector2i(floori(float(i) / N), floori(float(j) / N))
		var h := grader.ground.under_sample(i, j, i * CELL, j * CELL)
		if not (grader.tq.has(key) or grader.tp.has(key) or grader.tc.has(key)):
			return h
		if not grader.made.has(key):
			grader.made[key] = grader.tile(key)
		return h + (grader.made[key]["delta"] as PackedFloat32Array)[(j - key.y * N) * (N + 1) + i - key.x * N]


func finished() -> StreetGround:
	var f := Finished.new()
	f.sampler = ground.sampler
	f.edit = ground.edit
	f.channel = ground.channel
	f.grader = self
	return f


## How far the land may stand off the street at `d` m past the margin.
static func allow(d: float) -> float:
	return d / 3.0 if d <= 6.0 else 2.0 + (d - 6.0)


## One tile: {key, delta, drop (both (N+1)² row-major), clash, lifted}.
func tile(key: Vector2i) -> Dictionary:
	if made.has(key):
		return made[key]
	var e := N + 1
	var x0 := float(key.x * N) * CELL
	var z0 := float(key.y * N) * CELL
	var lo := PackedFloat32Array()
	var hi := PackedFloat32Array()
	var sd := PackedFloat32Array()
	var bh := PackedFloat32Array()
	var low := PackedFloat32Array()   # the lowest street over this spot: the drawn ground stays under every one
	for a: PackedFloat32Array in [lo, hi, sd, bh, low]:
		a.resize(e * e)
	low.fill(1e9)
	lo.fill(-1e9)
	hi.fill(1e9)
	sd.fill(1e9)
	# 1 = on a street itself, not in the margin past its end: a deck may start there.
	var on := PackedByteArray()
	on.resize(e * e)
	var clash := 0
	for qi: int in tq.get(key, PackedInt32Array()):
		var q: Array = quads[qi]
		var a: Vector2 = q[0]
		var b: Vector2 = q[1]
		var d := b - a
		var l2 := d.length_squared()
		if l2 < 1e-6:
			continue
		var len := sqrt(l2)
		var nx := d.y / len
		var nz := -d.x / len
		var ha := float(q[4])
		var hb := float(q[5])
		var ta := float(q[9])
		var tb := float(q[10])
		var w := float(q[6])
		var r := w + SIDE
		var i0 := maxi(0, ceili((minf(a.x, b.x) - r - x0) / CELL))
		var i1 := mini(e - 1, floori((maxf(a.x, b.x) + r - x0) / CELL))
		var j0 := maxi(0, ceili((minf(a.y, b.y) - r - z0) / CELL))
		var j1 := mini(e - 1, floori((maxf(a.y, b.y) + r - z0) / CELL))
		for j in range(j0, j1 + 1):
			var pz := z0 + j * CELL - a.y
			for i in range(i0, i1 + 1):
				var px := x0 + i * CELL - a.x
				var t := (px * d.x + pz * d.y) / l2
				if (t < 0.0 and q[7]) or (t > 1.0 and q[8]):
					continue
				var lat := px * nx + pz * nz
				var dist := absf(lat)
				if t < 0.0:
					t = 0.0
					dist = sqrt(px * px + pz * pz)
				elif t > 1.0:
					t = 1.0
					dist = sqrt((px - d.x) * (px - d.x) + (pz - d.y) * (pz - d.y))
				var s := dist - w
				if s > SIDE:
					continue
				var h := ha + (hb - ha) * t + (ta + (tb - ta) * t) * clampf(lat, -w - MARGIN, w + MARGIN)
				var k := j * e + i
				var al := allow(s - MARGIN) if s > MARGIN else 0.0
				if h - al > lo[k]:
					lo[k] = h - al
				if h + al < hi[k]:
					hi[k] = h + al
				if s <= MARGIN and t > 0.0 and t < 1.0:
					on[k] = 1
					if low[k] < 1e8 and absf(low[k] - h) > 0.06:
						clash += 1
					low[k] = minf(low[k], h)
				if s < sd[k]:
					sd[k] = s
					bh[k] = h
	for pi: int in tp.get(key, PackedInt32Array()):
		var poly: PackedVector2Array = polys[pi][0]
		var pl: Array = polys[pi][1]
		var bb := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			bb = bb.expand(p)
		bb = bb.grow(SIDE)
		var n := poly.size()
		for j in range(maxi(0, ceili((bb.position.y - z0) / CELL)), mini(e - 1, floori((bb.end.y - z0) / CELL)) + 1):
			for i in range(maxi(0, ceili((bb.position.x - x0) / CELL)), mini(e - 1, floori((bb.end.x - x0) / CELL)) + 1):
				var p := Vector2(x0 + i * CELL, z0 + j * CELL)
				var s := -100.0
				var near := p
				if not Geometry2D.is_point_in_polygon(p, poly):
					var best := INF
					for m in n:
						var c := Geometry2D.get_closest_point_to_segment(p, poly[m], poly[(m + 1) % n])
						var dd := p.distance_squared_to(c)
						if dd < best:
							best = dd
							near = c
					s = sqrt(best)
					if s > SIDE:
						continue
				var h := StreetProfile.plane_h(pl, p if s <= MARGIN else near + (p - near) * (MARGIN / s))
				var k := j * e + i
				var al := allow(s - MARGIN) if s > MARGIN else 0.0
				lo[k] = maxf(lo[k], h - al)
				hi[k] = minf(hi[k], h + al)
				if s <= 0.0:
					on[k] = 1
				if s <= MARGIN:
					if s <= 0.0 and low[k] < 1e8 and absf(low[k] - h) > 0.06:
						clash += 1
					low[k] = minf(low[k], h)
				if s < sd[k]:
					sd[k] = s
					bh[k] = h
	var delta := PackedFloat32Array()
	var drop := PackedFloat32Array()
	delta.resize(e * e)
	drop.resize(e * e)
	var gi0 := key.x * N
	var gj0 := key.y * N
	var dropped := 0
	var cl: PackedInt32Array = tc.get(key, PackedInt32Array())
	for j in e:
		var z := z0 + j * CELL
		for i in e:
			var k := j * e + i
			var x := x0 + i * CELL
			var old := ground.under_sample(gi0 + i, gj0 + j, x, z)
			var y := old
			if sd[k] <= MARGIN:
				y = bh[k]
			elif sd[k] <= SIDE:
				var stream := ground.channel != null and ground.channel.get_delta_sample(gi0 + i, gj0 + j) < -STREAM_CUT
				if not stream:
					y = clampf(old, lo[k], hi[k]) if lo[k] <= hi[k] else (lo[k] + hi[k]) * 0.5
			if not cl.is_empty() and on[k] == 0:
				y = minf(y, _cap(cl, Vector2(x, z)))
			delta[k] = y - old + GHOST_LIFT
			if sd[k] <= MARGIN:
				drop[k] = maxf(0.0, y - (minf(low[k], bh[k]) - SINK))
				dropped += 1
	return {"key": key, "delta": delta, "drop": drop if dropped > 0 else PackedFloat32Array(), "clash": clash}
