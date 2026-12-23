class_name StreetProfile
extends RefCounted

## The heights of the streets (F-058 phase 3a), pure and worker-safe. Each chain
## gets a centre height and a tilt across it every ~4 m, smoothed along the street,
## held to its class's grade, and meeting the planes its junctions are laid on. A
## slip road rides on the road it joins. A street that runs over another (two
## mapped ways side by side) takes the other's height where they overlap, so the
## ground under them has one height.

const STEP := 4.0
## How far the end of a street eases into its junction's plane (m).
const EASE_M := 40.0
## Steepest a junction's plane may lean.
const PLANE_GRADE := 0.06
## A street sits this far under the road it rides on, so the bigger one is drawn.
const RIDE_DROP := 0.015
## Overlap test: a sample counts as on another street within its half width less this.
const OVERLAP_IN := 0.5

var ground: StreetGround = null


static func run(net: StreetNet, gr: StreetGround) -> void:
	var p := StreetProfile.new()
	p.ground = gr
	p._run(net)


func _run(net: StreetNet) -> void:
	var t0 := Time.get_ticks_usec()
	for cl: Dictionary in net.clusters:
		if cl.has("poly"):
			cl["plane"] = _plane(cl)
			if cl.has("lift"):
				# A junction beside a bridge rises with the street that climbs to it.
				cl["plane"][0] += float(cl["lift"])
	var order: Array = range(net.chains.size())
	var ch := net.chains
	order.sort_custom(func(a: int, b: int) -> bool:
		var ra := int(ch[a]["ride_a"] >= 0 or ch[a]["ride_b"] >= 0)
		var rb := int(ch[b]["ride_a"] >= 0 or ch[b]["ride_b"] >= 0)
		if ra != rb:
			return ra < rb
		if ch[a]["rank"] != ch[b]["rank"]:
			return ch[a]["rank"] > ch[b]["rank"]
		return a < b)
	order = RampJoin.hosts_first(ch, order)
	_index_ends(ch)
	var done: Array = []
	var grid := {}
	for ci: int in order:
		var c: Dictionary = ch[ci]
		if c["dead"]:
			continue
		_profile(net, c)
		if not c.has("hs"):
			continue
		_laid[ci] = true
		if c["bridge"] and not deck_on_ground(c):
			# A deck over a valley is DeckProfile's.
			c.erase("hs")
			_laid.erase(ci)
			net.stats["bridges_left"] = int(net.stats.get("bridges_left", 0)) + 1
			continue
		_share(net, c, done, grid)
		done.append(ci)
		_index(net, ci, grid)
	net.stats["profile_ms"] = StreetNet._ms(t0)


## The ground a street is laid over: the land without the city, positive channel
## cuts only (a street crosses a carved stream on a level).
func _g(x: float, z: float) -> float:
	return ground.at(x, z)


func _plane(cl: Dictionary) -> Array:
	var c: Vector2 = cl["c"]
	var poly: PackedVector2Array = cl["poly"]
	var pts := poly.duplicate()
	pts.append(c)
	pts.append(c)
	var n := float(pts.size())
	var sx := 0.0
	var sz := 0.0
	var sh := 0.0
	var sxx := 0.0
	var szz := 0.0
	var sxz := 0.0
	var sxh := 0.0
	var szh := 0.0
	for p in pts:
		var h := _g(p.x, p.y)
		var q := p - c
		sx += q.x
		sz += q.y
		sh += h
		sxx += q.x * q.x
		szz += q.y * q.y
		sxz += q.x * q.y
		sxh += q.x * h
		szh += q.y * h
	sxx -= sx * sx / n
	szz -= sz * sz / n
	sxz -= sx * sz / n
	sxh -= sx * sh / n
	szh -= sz * sh / n
	var det := sxx * szz - sxz * sxz
	var gr := Vector2.ZERO
	if det > 1e-3:
		gr = Vector2((sxh * szz - szh * sxz) / det, (szh * sxx - sxh * sxz) / det).limit_length(PLANE_GRADE)
	return [sh / n - gr.x * sx / n - gr.y * sz / n, gr.x, gr.y, c]


## A bridge's deck runs straight from end to end: it is drawn as a street when the
## ground under it stays within BRIDGE_FLAT_M of that line (a bridge over a ditch).
const BRIDGE_FLAT_M := 1.2


static func deck_on_ground(c: Dictionary) -> bool:
	var gs: PackedFloat32Array = c.get("gs", PackedFloat32Array())
	var n := gs.size()
	if n < 2:
		return true
	if c.get("over", false):
		return false    # something passes under it (DeckProfile.mark)
	for i in n:
		var line := lerpf(gs[0], gs[n - 1], float(i) / float(n - 1))
		if absf(gs[i] - line) > BRIDGE_FLAT_M:
			return false
	return true


static func plane_h(pl: Array, p: Vector2) -> float:
	return float(pl[0]) + float(pl[1]) * (p.x - (pl[3] as Vector2).x) + float(pl[2]) * (p.y - (pl[3] as Vector2).y)


## Fills hs (centre) and ts (rise per metre to the right) every ~4 m between the cut-backs.
func _profile(net: StreetNet, c: Dictionary) -> void:
	var s0 := float(c["ca"])
	var s1 := float(c["L"]) - float(c["cb"])
	if s1 - s0 < 0.5:
		return
	# One that rides on another follows its bends closely.
	var step := STEP * 0.5 if int(c["ride_a"]) >= 0 or int(c["ride_b"]) >= 0 else STEP
	var n := maxi(2, ceili((s1 - s0) / step) + 1)
	var ds := (s1 - s0) / float(n - 1)
	var gs := PackedFloat32Array()
	var ts := PackedFloat32Array()
	gs.resize(n)
	ts.resize(n)
	for i in n:
		var s := s0 + ds * i
		var p := StreetNet.point_at(c, s)
		var nn := StreetNet.normal_at(c, s) * (float(c["w"]) + 1.0)
		var r := _g(p.x + nn.x, p.y + nn.y)
		var l := _g(p.x - nn.x, p.y - nn.y)
		gs[i] = (_g(p.x, p.y) * 2.0 + r + l) * 0.25
		ts[i] = clampf((r - l) / (2.0 * nn.length()), -StreetRules.MAX_TILT, StreetRules.MAX_TILT)
	var win := int(StreetRules.window_m(str(c["cls"])) / ds / 2.0)
	var hs := average(average(gs, win), maxi(1, win / 2))
	if str(c["cls"]).ends_with("_link") and not c["bridge"]:
		for i in n:
			ts[i] = clampf(RampJoin.lean(c, s0 + ds * i) + ts[i] * 0.3, -RampJoin.LEAN, RampJoin.LEAN)
	ts = average(ts, maxi(2, win / 2))
	# The ends meet their junctions' planes.
	for en in 2:
		var cl: Variant = c.get("cl_a" if en == 0 else "cl_b")
		if cl == null or not (cl as Dictionary).has("plane"):
			continue
		var i0 := 0 if en == 0 else n - 1
		var s := s0 if en == 0 else s1
		var p := StreetNet.point_at(c, s)
		var nn := StreetNet.normal_at(c, s)
		var pl: Array = cl["plane"]
		var eh := plane_h(pl, p) - _cl_lift(cl) - hs[i0]
		var et := float(pl[1]) * nn.x + float(pl[2]) * nn.y - ts[i0]
		var m := maxi(1, mini(int(EASE_M / ds), n - 1))
		for k in m:
			var f := 1.0 - smoothstep(0.0, 1.0, float(k) / float(m))
			var i := k if en == 0 else n - 1 - k
			hs[i] += eh * f
			ts[i] += et * f
	# Grade limit, given up where the land itself is steeper.
	var lim := StreetRules.grade_limit(str(c["cls"]), c.get("tags", {}))
	var need := absf(hs[n - 1] - hs[0]) / (s1 - s0)
	if need > lim:
		lim = need * 1.15
		net.stats["steep_m"] = float(net.stats.get("steep_m", 0.0)) + s1 - s0
	var fixed_a: bool = c.has("cl_a") and (c["cl_a"] as Dictionary).has("plane")
	var fixed_b: bool = c.has("cl_b") and (c["cl_b"] as Dictionary).has("plane")
	for i in range(1, n):
		hs[i] = clampf(hs[i], hs[i - 1] - lim * ds, hs[i - 1] + lim * ds)
	if fixed_b:
		hs[n - 1] = plane_h((c["cl_b"] as Dictionary)["plane"], StreetNet.point_at(c, s1)) - _cl_lift(c["cl_b"])
	for i in range(n - 2, 0 if fixed_a else -1, -1):
		hs[i] = clampf(hs[i], hs[i + 1] - lim * ds, hs[i + 1] + lim * ds)
	_climb(c, hs, ds, StreetRules.grade_limit(str(c["cls"]), c.get("tags", {})))
	c["s0"] = s0
	c["ds"] = ds
	c["hs"] = hs
	c["ts"] = ts
	c["gs"] = gs
	for en in 2:
		c.erase("over_a" if en == 0 else "over_b")
	for en in 2:
		var host := int(c["ride_a" if en == 0 else "ride_b"])
		if host < 0:
			continue
		var h: Dictionary = net.chains[host]
		if _heights(host, h).is_empty():
			continue
		if not _laid.has(host):   # a ramp that leaves from a bridge
			net.stats["deck_ramps"] = int(net.stats.get("deck_ramps", 0)) + 1
		_ride(net, c, host, en)


static func _cl_lift(cl: Variant) -> float:
	return float((cl as Dictionary).get("lift", 0.0)) if cl != null else 0.0


## What DeckProfile asked of this street on top of its own heights: its climb to a
## bridge, or the way down from a junction that rose with one.
func _climb(c: Dictionary, hs: PackedFloat32Array, ds: float, lim: float) -> void:
	var n := hs.size()
	var add: PackedFloat32Array = c.get("lift", PackedFloat32Array())
	var la := _cl_lift(c.get("cl_a"))
	var lb := _cl_lift(c.get("cl_b"))
	if add.size() != n:
		if la == 0.0 and lb == 0.0:
			return
		add = PackedFloat32Array()
		add.resize(n)
	else:
		add = add.duplicate()
	for en in 2:
		var cl: Variant = c.get("cl_a" if en == 0 else "cl_b")
		if cl == null or not (cl as Dictionary).has("plane"):
			continue
		var miss := (la if en == 0 else lb) - add[0 if en == 0 else n - 1]
		if absf(miss) < 0.001:
			continue
		var m := maxi(ceili(1.5 * absf(miss) / (lim * 0.8) / ds), 1)
		if c.get("cl_b" if en == 0 else "cl_a") != null:
			m = mini(m, n - 1)      # a dead end may stay up on its bank; a junction is met
		for k in mini(m, n):
			add[k if en == 0 else n - 1 - k] += miss * (1.0 - smoothstep(0.0, 1.0, float(k) / float(m)))
	for i in n:
		hs[i] += add[i]


## Streets whose heights this pass has set (an earlier pass's are out of date).
var _laid := {}


func _index_ends(ch: Array) -> void:
	_laid.clear()
	_ends_at.clear()
	for ci in ch.size():
		if ch[ci]["dead"]:
			continue
		for k in ["a", "b"]:
			var nd := int(ch[ci][k])
			if not _ends_at.has(nd):
				_ends_at[nd] = []
			(_ends_at[nd] as Array).append(ci)


## For DeckProfile, once the streets are laid: a bridge that forks off another (or runs
## in from a street's side) lies on it first. `dk` = its own heights, returned changed.
static func ride_deck(net: StreetNet, ci: int, dk: Dictionary) -> Dictionary:
	var p := StreetProfile.new()
	var c: Dictionary = net.chains[ci]
	var q := c.duplicate()
	q.erase("dk")
	q.merge(dk, true)
	for en in 2:
		var host := int(c["ride_a" if en == 0 else "ride_b"])
		if host < 0 or host == ci:
			continue
		if p._ends_at.is_empty():
			p._index_ends(net.chains)
			for i in net.chains.size():
				if net.chains[i].has("hs"):
					p._laid[i] = true
		if not p._heights(host, net.chains[host]).is_empty():
			p._ride(net, q, host, en)
	dk["hs"] = q["hs"]
	dk["ts"] = q["ts"]
	return dk


## Whose heights a street can be ridden on: its own once laid, a bridge's its deck's.
func _heights(ci: int, c: Dictionary) -> Dictionary:
	if _laid.has(ci):
		return c
	return c["dk"] if c["bridge"] and c.has("dk") else {}


## The street that carries on where `ci` ends nearest `p`, -1 when none does.
func _onward(net: StreetNet, ci: int, p: Vector2) -> int:
	var c: Dictionary = net.chains[ci]
	var pts: PackedVector2Array = c["pts"]
	var at_b := p.distance_squared_to(pts[-1]) < p.distance_squared_to(pts[0])
	var end := pts[-1] if at_b else pts[0]
	var dir := (pts[-1] - pts[-2]).normalized() if at_b else (pts[0] - pts[1]).normalized()
	var best := 0.8
	var out := -1
	for oi: int in _ends_at.get(int(c["b" if at_b else "a"]), []):
		if oi == ci or _heights(oi, net.chains[oi]).is_empty():
			continue
		var o: PackedVector2Array = net.chains[oi]["pts"]
		var d := (o[1] - o[0]).normalized() if o[0].distance_squared_to(end) < o[-1].distance_squared_to(end) else (o[-2] - o[-1]).normalized()
		if d.dot(dir) > best:
			best = d.dot(dir)
			out = oi
	return out


static func _by_plate(poly: PackedVector2Array, p: Vector2, far: float) -> bool:
	if Geometry2D.is_point_in_polygon(p, poly):
		return true
	for i in poly.size():
		if p.distance_to(Geometry2D.get_closest_point_to_segment(p, poly[i], poly[(i + 1) % poly.size()])) < far:
			return true
	return false


## Node -> the chains that end there.
var _ends_at := {}
## How far past the parting of the two edges a ramp still lies on its road (m), and
## how far its lean then takes to become its own.
const PART_M := 2.0
const LEAN_EASE_M := 24.0


## A merging arm lies on its host while it overlaps it (on along the street that
## carries on where the host ends), then eases off to its own heights within its grade.
func _ride(net: StreetNet, c: Dictionary, hi: int, en: int) -> void:
	var host: Dictionary = net.chains[hi]
	var on := _heights(hi, host)
	var hs: PackedFloat32Array = c["hs"]
	var ts: PackedFloat32Array = c["ts"]
	var n := hs.size()
	var last := -1
	var miss := 0.0
	for k in n:
		var i := k if en == 0 else n - 1 - k
		var s := float(c["s0"]) + float(c["ds"]) * i
		var p := StreetNet.point_at(c, s)
		var hit := StreetNet.nearest(host, p)
		var side := StreetNet.normal_at(c, s)
		if hit[2]:
			var nx := _onward(net, hi, p)
			var h2: Array = [0.0, 0.0, true]
			if nx >= 0 and not is_same(net.chains[nx], c):
				h2 = StreetNet.nearest(net.chains[nx], p)
			if not h2[2]:
				hi = nx
				host = net.chains[hi]
				on = _heights(hi, host)
				hit = h2
		if absf(hit[1]) > float(host["wt"]) + float(c["wt"]) + PART_M:
			break
		# Beside the road's junction its plate is the surface.
		var cl: Variant = null
		if not host["bridge"]:
			if float(hit[0]) < float(host["s0"]):
				cl = host.get("cl_a")
			elif float(hit[0]) > float(host["s0"]) + float(host["ds"]) * float((host["hs"] as PackedFloat32Array).size() - 1):
				cl = host.get("cl_b")
		var h: Array
		if cl != null and (cl as Dictionary).has("plane"):
			if hit[2] and not _by_plate(cl["poly"], p, float(c["wt"])):
				break
			var pl: Array = cl["plane"]
			h = [plane_h(pl, p), float(pl[1]) * side.x + float(pl[2]) * side.y]
		elif hit[2]:
			break
		else:
			h = surface(on, hit[0], hit[1])
			h[1] = float(h[1]) * side.dot(StreetNet.normal_at(host, hit[0]))
		miss = h[0] - RIDE_DROP - hs[i]
		hs[i] = h[0] - RIDE_DROP
		ts[i] = h[1]
		last = k
	if last >= 0:
		c["over_a" if en == 0 else "over_b"] = float(last + 1) * float(c["ds"])
		var ds := float(c["ds"])
		var lim := StreetRules.grade_limit(str(c["cls"]), c.get("tags", {}))
		# The far end stays: at its junction, on its bridge, or on the street it rode there.
		var stop := n - 1
		if en == 1 and c.has("over_a"):
			stop = n - int(float(c["over_a"]) / ds)
		var m := mini(RampJoin.ease_samples(miss, lim, ds, EASE_M), maxi(stop - last - 1, 0))
		for k in range(last + 1, mini(n, last + 1 + m)):
			var i := k if en == 0 else n - 1 - k
			hs[i] += miss * (1.0 - smoothstep(0.0, 1.0, float(k - last) / float(m + 1)))
		var t0 := ts[last if en == 0 else n - 1 - last]
		var mt := mini(int(LEAN_EASE_M / ds), maxi(stop - last - 1, 0))
		for k in range(last + 1, mini(n, last + 1 + mt)):
			var i := k if en == 0 else n - 1 - k
			ts[i] = lerpf(t0, ts[i], smoothstep(0.0, 1.0, float(k - last) / float(mt + 1)))
		if stop - last >= 2:
			var near_i := last if en == 0 else n - 1 - last
			var far_i := stop if en == 0 else n - 1 - stop
			RampJoin.hold_grade(hs, mini(near_i, far_i), maxi(near_i, far_i), ds, lim)
	c["hs"] = hs
	c["ts"] = ts


## Where this street's paved surface lies over a street already laid (two mapped
## ways side by side, a car park aisle along a road), it takes that street's height
## there and eases back off it, so the ground under both has one height.
func _share(net: StreetNet, c: Dictionary, done: Array, grid: Dictionary) -> void:
	if done.is_empty():
		return
	var hs: PackedFloat32Array = c["hs"]
	var ts: PackedFloat32Array = c["ts"]
	var n := hs.size()
	var want := PackedFloat32Array()
	want.resize(n)
	var hit := PackedByteArray()
	hit.resize(n)
	var any := false
	for i in n:
		var s := float(c["s0"]) + float(c["ds"]) * i
		var p := StreetNet.point_at(c, s)
		var best := INF
		for oi: int in _near(grid, p):
			var o: Dictionary = net.chains[oi]
			if is_same(o, c) or _joined(c, o):
				continue
			var h := StreetNet.nearest(o, p)
			if h[2] or absf(float(h[1])) > float(o["w"]) + float(c["w"]) - OVERLAP_IN:
				continue
			if float(h[0]) < float(o["s0"]) or float(h[0]) > float(o["s0"]) + float(o["ds"]) * float((o["hs"] as PackedFloat32Array).size() - 1):
				continue
			var y: float = surface(o, h[0], h[1])[0]
			if absf(y - hs[i]) < absf(best - hs[i]):
				best = y
		if best < INF:
			want[i] = best - RIDE_DROP
			hit[i] = 1
			any = true
	if not any:
		return
	net.stats["shared_m"] = float(net.stats.get("shared_m", 0.0))
	var m := maxi(1, int(EASE_M * 0.5 / float(c["ds"])))
	var out := hs.duplicate()
	for i in n:
		# Nearest overlapping sample on either side, its pull falling off over m samples.
		var w := 0.0
		var target := hs[i]
		for k in range(maxi(0, i - m), mini(n, i + m + 1)):
			if hit[k] == 0:
				continue
			var f := 1.0 - smoothstep(0.0, 1.0, float(absi(k - i)) / float(m + 1))
			if f > w:
				w = f
				target = want[k]
		if w > 0.0:
			out[i] = lerpf(hs[i], target, w)
		if hit[i] == 1:
			ts[i] *= 0.5
			net.stats["shared_m"] = float(net.stats["shared_m"]) + float(c["ds"])
	c["hs"] = out
	c["ts"] = ts


static func _joined(a: Dictionary, b: Dictionary) -> bool:
	return a["a"] == b["a"] or a["a"] == b["b"] or a["b"] == b["a"] or a["b"] == b["b"]


const GRID_M := 50.0


static func _index(net: StreetNet, ci: int, grid: Dictionary) -> void:
	var c: Dictionary = net.chains[ci]
	var pts: PackedVector2Array = c["pts"]
	var r := float(c["w"]) + 2.0
	var bb := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		bb = bb.expand(p)
	bb = bb.grow(r)
	for x in range(floori(bb.position.x / GRID_M), floori(bb.end.x / GRID_M) + 1):
		for z in range(floori(bb.position.y / GRID_M), floori(bb.end.y / GRID_M) + 1):
			var k := Vector2i(x, z)
			if not grid.has(k):
				grid[k] = PackedInt32Array()
			var l: PackedInt32Array = grid[k]
			l.append(ci)
			grid[k] = l


static func _near(grid: Dictionary, p: Vector2) -> PackedInt32Array:
	return grid.get(Vector2i(floori(p.x / GRID_M), floori(p.y / GRID_M)), PackedInt32Array())


## [height at `lat` metres to the right of the centre line at s, tilt] of a profiled chain.
static func surface(c: Dictionary, s: float, lat: float) -> Array:
	var hs: PackedFloat32Array = c["hs"]
	var ts: PackedFloat32Array = c["ts"]
	var f := clampf((s - float(c["s0"])) / float(c["ds"]), 0.0, hs.size() - 1.001)
	var i := int(f)
	var t := lerpf(ts[i], ts[i + 1], f - i)
	return [lerpf(hs[i], hs[i + 1], f - i) + t * lat, t]


## Symmetric moving average (a steady slope stays itself).
static func average(a: PackedFloat32Array, half: int) -> PackedFloat32Array:
	var n := a.size()
	if half < 1 or n < 3:
		return a.duplicate()
	var sum := PackedFloat64Array()
	sum.resize(n + 1)
	for i in n:
		sum[i + 1] = sum[i] + a[i]
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var k := mini(half, mini(i, n - 1 - i))
		out[i] = (sum[i + k + 1] - sum[i - k]) / float(2 * k + 1)
	return out
