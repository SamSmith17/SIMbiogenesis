class_name PasserbyStream
extends RefCounted

## The passers-by of a site as a PURE FUNCTION of the sim clock (F-041 P11).
##
## For each entry of the walk region (a boundary node of the walk graph) and
## each 1-minute bin, a Poisson number of people start walking, their number
## and every property drawn from a hash of (world seed, entry, bin). So
## `walkers_at(t)` gives the same people and the same positions whatever was
## asked before it, and a scrub back and forth is exact. Nothing is saved,
## nothing is simulated, nothing is ever billed: these people are drawn by
## CrowdRenderer in its own slot range and are in no population engine.
##
## A walker's id is "pb_<entry index>_<bin>_<j>"; it can never clash with a
## crew id ("<seed>_npc_<i>"). The ref used everywhere in the hot path is a
## Vector2i(bin, k) (k = the walker's index in that bin's tables).
##
## Entry point of the walk: the entry's own node, on the region's edge. Exit:
## another entry chosen by hash, weighted by the entries' class rates. Path:
## the shortest walk (RoadRouter over the walk graph), cached per (entry,
## exit) pair, LRU PATH_CACHE.
##
## The cap (MAX_LIVE) is kept two ways: spawns are thinned by a hash against
## cap / expected-live (statistical), and `walkers_at` never returns more
## than the cap, dropping the walkers with the highest thinning draw (hard).

const BIN_PER_H := 60.0
const M32 := 0xFFFFFFFF
const PATH_CACHE := 256
const BIN_CACHE := 96
const MIN_PATH_M := 30.0
## The hour-of-day shown by a bin is read from the absolute hours (the
## clock's absolute hours start at midnight of year 1).

var graph: RoadGraph = null
var seed_value := 0
var scale := 1.0
var cap := PasserbyRates.MAX_LIVE

## Entry bookkeeping (parallel arrays, index = entry index).
var entry_node := PackedInt32Array()
var entry_peak := PackedFloat64Array()      # people/h at the day curve's peak, scale 1
var _cum_w := PackedFloat64Array()          # cumulative weights for exit picks
var _total_w := 0.0
var _total_peak := 0.0
var _mean_walk_s := -1.0

var _paths: Dictionary = {}                 # entry*65536+exit -> path dict or {}
var _path_order: Array = []
var _bins: Dictionary = {}


static func _mix(v: int) -> int:
	var x := v & M32
	x = ((x ^ (x >> 16)) * 0x45d9f3b) & M32
	x = ((x ^ (x >> 16)) * 0x45d9f3b) & M32
	return (x ^ (x >> 16)) & M32


static func _h(a: int, b: int, c: int) -> int:
	var x := _mix(a ^ 0x5bd1e995)
	x = _mix(x ^ _mix(b + 0x1234567))
	return _mix(x ^ _mix(c + 0x7654321))


static func _u(h: int) -> float:
	return float(h & M32) / 4294967296.0


func _init(g: RoadGraph = null, opts: Dictionary = {}) -> void:
	graph = g
	seed_value = int(opts.get("seed", 0)) & M32
	scale = float(opts.get("scale", 1.0))
	cap = int(opts.get("cap", PasserbyRates.MAX_LIVE))
	if g != null:
		_find_entries()


func _find_entries() -> void:
	var nodes := PackedInt32Array()
	if graph.boundary.size() > 0:
		nodes = graph.boundary.duplicate()
	else:
		# A graph with no region (a test's): its dead ends are the ways in.
		for n in graph.node_count():
			if graph.degree(n) == 1:
				nodes.append(n)
	nodes.sort()
	for n in nodes:
		var peak := PasserbyRates.entry_peak_per_h(WalkGraph.node_class(graph, n), WalkGraph.node_edge_len(graph, n))
		if peak <= 0.0:
			continue
		entry_node.append(n)
		entry_peak.append(peak)
	var acc := 0.0
	_cum_w.resize(entry_node.size())
	for i in entry_node.size():
		acc += maxf(entry_peak[i], 0.01)
		_cum_w[i] = acc
	_total_w = acc
	_total_peak = 0.0
	for p in entry_peak:
		_total_peak += p


func entry_count() -> int:
	return entry_node.size()


## People per hour arriving over all entries at a clock hour (scaled).
func arrival_per_h(hour: float) -> float:
	return _total_peak * PasserbyRates.day_curve(hour) * scale


## Mean walk time over a deterministic sample of entry pairs.
func mean_walk_s() -> float:
	if _mean_walk_s >= 0.0:
		return _mean_walk_s
	var n := entry_node.size()
	if n < 2:
		_mean_walk_s = 0.0
		return 0.0
	var sum := 0.0
	var cnt := 0
	for k in 64:
		var i := _pick_entry(_u(_mix(seed_value + k * 7919)))
		var j := _pick_exit(i, _u(_mix(seed_value ^ (k * 104729 + 17))))
		var p := _path(i, j)
		if p.is_empty():
			continue
		sum += float(p["len"]) / (PasserbyRates.SPEED_MIN + PasserbyRates.SPEED_SPAN * 0.5)
		cnt += 1
	_mean_walk_s = sum / float(cnt) if cnt > 0 else 0.0
	return _mean_walk_s


## Share of spawns kept at a clock hour so that the expected number alive stays
## under the cap.
func keep_probability(hour: float) -> float:
	var exp_live := PasserbyRates.expected_live(arrival_per_h(hour), mean_walk_s())
	if exp_live <= float(cap) * 0.9:
		return 1.0
	return float(cap) * 0.9 / exp_live


## An entry by a 0..1 draw, weighted by class rates (who is most likely to
## be walking in).
func _pick_entry(u: float) -> int:
	var target := u * _total_w
	var lo := 0
	var hi := entry_node.size() - 1
	while lo < hi:
		var mid := (lo + hi) >> 1
		if _cum_w[mid] > target:
			hi = mid
		else:
			lo = mid + 1
	return lo


## The exit entry for entry i by a 0..1 draw, weighted by class rates and
## never i itself.
func _pick_exit(i: int, u: float) -> int:
	var n := entry_node.size()
	var w_i := _cum_w[i] - (_cum_w[i - 1] if i > 0 else 0.0)
	var target := u * (_total_w - w_i)
	var before := _cum_w[i - 1] if i > 0 else 0.0
	if target >= before:
		target += w_i
	# First index whose cumulative weight exceeds target.
	var lo := 0
	var hi := n - 1
	while lo < hi:
		var mid := (lo + hi) >> 1
		if _cum_w[mid] > target:
			hi = mid
		else:
			lo = mid + 1
	if lo == i:
		lo = (i + 1) % n
	return lo


## {pts: PackedVector2Array, cum: PackedFloat64Array, len} or {} (no way).
func _path(i: int, j: int) -> Dictionary:
	var key := i * 65536 + j
	if _paths.has(key):
		return _paths[key]
	var r := RoadRouter.route(graph, entry_node[i], entry_node[j])
	var out := {}
	if bool(r["ok"]):
		var pl := RoadRouter.path_polyline(graph, r)
		var pts: PackedVector2Array = pl["pts"]
		var cum := PackedFloat64Array()
		cum.resize(pts.size())
		var acc := 0.0
		for k in pts.size():
			if k > 0:
				acc += pts[k].distance_to(pts[k - 1])
			cum[k] = acc
		if acc >= MIN_PATH_M and pts.size() >= 2:
			out = {"pts": pts, "cum": cum, "len": acc}
	_paths[key] = out
	_path_order.append(key)
	if _path_order.size() > PATH_CACHE:
		var drop: int = _path_order.pop_front()
		_paths.erase(drop)
	return out


## One minute's spawns, as parallel arrays (memoised: a pure function of the
## bin).
func _bin(b: int) -> Dictionary:
	if _bins.has(b):
		return _bins[b]
	if _bins.size() >= BIN_CACHE:
		var keys := _bins.keys()
		keys.sort()
		# Drop the half furthest from this bin.
		keys.sort_custom(func(x: int, y: int) -> bool: return absi(x - b) > absi(y - b))
		for k in range(0, keys.size() / 2):
			_bins.erase(keys[k])
	var d := {"sp": PackedFloat64Array(), "dur": PackedFloat64Array(), "spd": PackedFloat32Array(),
		"ent": PackedInt32Array(), "ex": PackedInt32Array(), "j": PackedInt32Array(),
		"prio": PackedFloat32Array(), "hue": PackedFloat32Array(), "paths": [], "end_max": -INF}
	_bins[b] = d
	var n := entry_node.size()
	if n < 2 or scale <= 0.0:
		return d
	var hour := fposmod(float(b) / BIN_PER_H, 24.0)
	var curve := PasserbyRates.day_curve(hour) * scale
	var keep := keep_probability(hour)
	var sp: PackedFloat64Array = d["sp"]
	var dur: PackedFloat64Array = d["dur"]
	var spd: PackedFloat32Array = d["spd"]
	var ent: PackedInt32Array = d["ent"]
	var exs: PackedInt32Array = d["ex"]
	var js: PackedInt32Array = d["j"]
	var prio: PackedFloat32Array = d["prio"]
	var hue: PackedFloat32Array = d["hue"]
	var paths: Array = d["paths"]
	var end_max := -INF
	for i in n:
		var m := entry_peak[i] * curve / 60.0
		if m <= 1e-9:
			continue
		var base := _h(seed_value, i, b)
		# Poisson by inversion from one draw.
		var u := _u(_mix(base ^ 0x9e3779b1))
		var p0 := exp(-m)
		var cdf := p0
		var pk := p0
		var count := 0
		while u > cdf and count < 400:
			count += 1
			pk *= m / float(count)
			cdf += pk
		for j in count:
			var hj := _mix(base ^ _mix(j + 1))
			var thin := _u(_mix(hj ^ 4))
			if thin >= keep:
				continue
			var ex := _pick_exit(i, _u(_mix(hj ^ 2)))
			var path := _path(i, ex)
			if path.is_empty():
				continue
			var speed := PasserbyRates.SPEED_MIN + PasserbyRates.SPEED_SPAN * _u(_mix(hj ^ 3))
			var secs := float(path["len"]) / speed
			if secs > PasserbyRates.MAX_WALK_S:
				continue
			var spawn := (float(b) + _u(_mix(hj ^ 1))) / BIN_PER_H
			sp.append(spawn)
			dur.append(secs)
			spd.append(speed)
			ent.append(i)
			exs.append(ex)
			js.append(j)
			prio.append(thin)
			hue.append(_u(_mix(hj ^ 5)))
			paths.append(path)
			end_max = maxf(end_max, spawn + secs / 3600.0)
	d["end_max"] = end_max
	return d


## Everyone walking at sim hour t (absolute hours): refs Vector2i(bin, k).
func walkers_at(t_h: float) -> Array:
	var out: Array = []
	if entry_node.size() < 2 or scale <= 0.0:
		return out
	var b_hi := floori(t_h * BIN_PER_H)
	var b_lo := floori((t_h - PasserbyRates.MAX_WALK_S / 3600.0) * BIN_PER_H)
	for b in range(b_lo, b_hi + 1):
		var d := _bin(b)
		if t_h > float(d["end_max"]):
			continue
		var sp: PackedFloat64Array = d["sp"]
		var dur: PackedFloat64Array = d["dur"]
		for k in sp.size():
			var dt := (t_h - sp[k]) * 3600.0
			if dt >= 0.0 and dt <= dur[k]:
				out.append(Vector2i(b, k))
	if out.size() > cap:
		var keyed: Array = []
		for r in out:
			var rr: Vector2i = r
			keyed.append([float((_bin(rr.x)["prio"] as PackedFloat32Array)[rr.y]), rr.x, rr.y])
		keyed.sort()
		out = []
		for k in cap:
			out.append(Vector2i(int(keyed[k][1]), int(keyed[k][2])))
	return out


func id_of(ref: Vector2i) -> String:
	var d := _bin(ref.x)
	return "pb_%d_%d_%d" % [(d["ent"] as PackedInt32Array)[ref.y], ref.x, (d["j"] as PackedInt32Array)[ref.y]]


## A pastel-less muted colour for a walker (drawn through the crowd shader's
## rim; deliberately greyer than the crew's 0.45-saturation pastels).
func color_of(ref: Vector2i) -> Color:
	var d := _bin(ref.x)
	return Color.from_hsv(float((d["hue"] as PackedFloat32Array)[ref.y]), 0.16, 0.6)


func info(ref: Vector2i) -> Dictionary:
	var d := _bin(ref.x)
	var k := ref.y
	return {"id": id_of(ref), "spawn_h": (d["sp"] as PackedFloat64Array)[k],
		"dur_s": (d["dur"] as PackedFloat64Array)[k], "speed": float((d["spd"] as PackedFloat32Array)[k]),
		"entry": (d["ent"] as PackedInt32Array)[k], "exit": (d["ex"] as PackedInt32Array)[k],
		"path": (d["paths"] as Array)[k]}


## The motion segment a walker is on at t: {a, b: Vector2, t0, t1 (abs h),
## idx (the polyline segment), yaw (atan2(x, z))}.
func segment_of(ref: Vector2i, t_h: float) -> Dictionary:
	var d := _bin(ref.x)
	var k := ref.y
	var path: Dictionary = (d["paths"] as Array)[k]
	var pts: PackedVector2Array = path["pts"]
	var cum: PackedFloat64Array = path["cum"]
	var speed := float((d["spd"] as PackedFloat32Array)[k])
	var spawn := (d["sp"] as PackedFloat64Array)[k]
	var s := clampf((t_h - spawn) * 3600.0 * speed, 0.0, float(path["len"]))
	var lo := 0
	var hi := cum.size() - 2
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if cum[mid] <= s:
			lo = mid
		else:
			hi = mid - 1
	var a := pts[lo]
	var bpt := pts[lo + 1]
	var dir := bpt - a
	return {"a": a, "b": bpt, "t0": spawn + cum[lo] / speed / 3600.0,
		"t1": spawn + cum[lo + 1] / speed / 3600.0, "idx": lo,
		"yaw": atan2(dir.x, dir.y)}


func position_at(ref: Vector2i, t_h: float) -> Vector2:
	var seg := segment_of(ref, t_h)
	var t0 := float(seg["t0"])
	var t1 := float(seg["t1"])
	var u := clampf((t_h - t0) / maxf(t1 - t0, 1e-12), 0.0, 1.0)
	return (seg["a"] as Vector2).lerp(seg["b"], u)
