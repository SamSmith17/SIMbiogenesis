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
## Paths the flux estimate looks at (every pair below this many).
const NEAR_PAIRS := 2000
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

## The gift station (P13). {} = none. See set_gift.
var gift: Dictionary = {}
## pb_id -> at_h of walkers who joined the camp: hidden from at_h on.
var joined: Dictionary = {}
var _joined_ref: Dictionary = {}            # ref -> at_h
var _joined_hash := 0
var _gift_sig := ""
var _gift_cache: Dictionary = {}            # ref -> stop dict ({} = final no)
var _near: Dictionary = {}                  # path key -> {d, s, pt}
var _near_bin: Dictionary = {}              # bin -> PackedInt32Array of near ks
var _near_share := -1.0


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
## With a gift station, a walker who stopped is on the street for its dwell
## longer; a walker who joined the camp is gone from `at_h` on.
func walkers_at(t_h: float) -> Array:
	var out: Array = []
	if entry_node.size() < 2 or scale <= 0.0:
		return out
	var has_gift := not gift.is_empty()
	var tail := GiftStation.MAX_DWELL_S if has_gift else 0.0
	var b_hi := floori(t_h * BIN_PER_H)
	var b_lo := floori((t_h - (PasserbyRates.MAX_WALK_S + tail) / 3600.0) * BIN_PER_H)
	for b in range(b_lo, b_hi + 1):
		var d := _bin(b)
		if t_h > float(d["end_max"]) + tail / 3600.0:
			continue
		var sp: PackedFloat64Array = d["sp"]
		var dur: PackedFloat64Array = d["dur"]
		for k in sp.size():
			var dt := (t_h - sp[k]) * 3600.0
			if dt < 0.0:
				continue
			var life := dur[k]
			var ref := Vector2i(b, k)
			if dt > life:
				if not has_gift or dt > life + tail:
					continue
				var st := _gift_stop(ref)
				if st.is_empty():
					continue
				life += float(st["dwell_s"])
				if dt > life:
					continue
			if not _joined_ref.is_empty() and t_h >= float(_joined_ref.get(ref, INF)):
				continue
			out.append(ref)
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
## idx (the polyline segment), yaw (atan2(x, z))}. A walker who stops at the
## gift station stands (a == b) for its dwell and walks on delayed by it.
func segment_of(ref: Vector2i, t_h: float) -> Dictionary:
	var d := _bin(ref.x)
	var k := ref.y
	var path: Dictionary = (d["paths"] as Array)[k]
	var pts: PackedVector2Array = path["pts"]
	var cum: PackedFloat64Array = path["cum"]
	var speed := float((d["spd"] as PackedFloat32Array)[k])
	var spawn := (d["sp"] as PackedFloat64Array)[k]
	# The station: where along the path the walker is nearest it, and whether
	# it stops there (decided only once the clock has reached that point).
	var near := {}
	var stop := {}
	var s_stop := -1.0
	if not gift.is_empty():
		near = _near_of(int((d["ent"] as PackedInt32Array)[k]) * 65536 + int((d["ex"] as PackedInt32Array)[k]), path)
		if float(near["d"]) <= float(gift.get("r", GiftStation.R_M)):
			s_stop = float(near["s"])
			stop = _gift_stop(ref)
	var shift_s := 0.0
	if not stop.is_empty():
		var end_h := float(stop["pass_h"]) + float(stop["dwell_s"]) / 3600.0
		if t_h >= float(stop["pass_h"]) and t_h < end_h:
			var yaw0 := _yaw_at(pts, cum, s_stop)
			return {"a": near["pt"], "b": near["pt"], "t0": float(stop["pass_h"]), "t1": end_h,
				"idx": 0, "yaw": yaw0}
		if t_h >= end_h:
			shift_s = float(stop["dwell_s"])
	var s := clampf((t_h - spawn) * 3600.0 * speed - shift_s * speed, 0.0, float(path["len"]))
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
	var t0 := spawn + shift_s / 3600.0 + cum[lo] / speed / 3600.0
	var t1 := spawn + shift_s / 3600.0 + cum[lo + 1] / speed / 3600.0
	if s_stop >= 0.0 and cum[lo] < s_stop and s_stop < cum[lo + 1]:
		# The stop point splits this segment: the walker may stop there, so no
		# segment runs through it.
		if s < s_stop:
			bpt = near["pt"]
			t1 = spawn + shift_s / 3600.0 + s_stop / speed / 3600.0
		else:
			a = near["pt"]
			t0 = spawn + shift_s / 3600.0 + s_stop / speed / 3600.0
	return {"a": a, "b": bpt, "t0": t0, "t1": t1, "idx": lo,
		"yaw": atan2(dir.x, dir.y)}


func position_at(ref: Vector2i, t_h: float) -> Vector2:
	var seg := segment_of(ref, t_h)
	var t0 := float(seg["t0"])
	var t1 := float(seg["t1"])
	var u := clampf((t_h - t0) / maxf(t1 - t0, 1e-12), 0.0, 1.0)
	return (seg["a"] as Vector2).lerp(seg["b"], u)


func _yaw_at(pts: PackedVector2Array, cum: PackedFloat64Array, s: float) -> float:
	var lo := 0
	var hi := cum.size() - 2
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if cum[mid] <= s:
			lo = mid
		else:
			hi = mid - 1
	var dir := pts[lo + 1] - pts[lo]
	return atan2(dir.x, dir.y)


# --- the gift station (F-041 P13) ---------------------------------------------

## Configure the station. cfg: {pos: Vector2 (site metres), open: Array
## ([[from_h, to_h]], what the prop recorded), until: float (the latest hour
## the record knows; NAN = nothing), p_stop, servers, soup_share, r}. {} =
## no station. Only a change of position or rates drops what was decided: the
## record only ever grows forward, so a decision taken from it never changes.
func set_gift(cfg: Dictionary) -> void:
	if cfg.is_empty():
		if not gift.is_empty():
			gift = {}
			_gift_cache = {}
			_gift_sig = ""
			_near = {}
			_near_bin = {}
			_near_share = -1.0
		return
	var pos: Vector2 = cfg.get("pos", Vector2.ZERO)
	var sig := "%.2f,%.2f|%.3f|%.2f|%.3f|%.1f" % [pos.x, pos.y, float(cfg.get("p_stop", GiftLoopModel.P_STOP_BASE)),
		float(cfg.get("servers", 1.0)), float(cfg.get("soup_share", GiftLoopModel.SOUP_SHARE)),
		float(cfg.get("r", GiftStation.R_M))]
	if sig != _gift_sig:
		_gift_cache = {}
		_near = {}
		_near_bin = {}
		_near_share = -1.0
		_gift_sig = sig
	var c := cfg.duplicate()
	if not c.has("r"):
		c["r"] = GiftStation.R_M
	gift = c


## Walkers hidden from `at_h` on (the JoinLog's map: pb_id -> at_h). Their
## refs are looked up once here so the per-tick filter is one lookup a walker.
func set_joined(m: Dictionary) -> void:
	if m.hash() == _joined_hash and m.size() == joined.size():
		return
	joined = m.duplicate()
	_joined_hash = m.hash()
	_joined_ref = {}
	for id in joined:
		var parts := str(id).split("_")
		if parts.size() != 4 or parts[0] != "pb":
			continue
		var e := int(parts[1])
		var b := int(parts[2])
		var j := int(parts[3])
		var d := _bin(b)
		var ent: PackedInt32Array = d["ent"]
		var js: PackedInt32Array = d["j"]
		for k in ent.size():
			if ent[k] == e and js[k] == j:
				_joined_ref[Vector2i(b, k)] = float(joined[id])
				break


## Closest approach of a path to the station: {d, s (metres along the path), pt}.
func _near_of(key: int, path: Dictionary) -> Dictionary:
	if _near.has(key):
		return _near[key]
	var p: Vector2 = gift["pos"]
	var pts: PackedVector2Array = path["pts"]
	var cum: PackedFloat64Array = path["cum"]
	var best_d := INF
	var best_s := 0.0
	var best_pt := pts[0]
	for i in range(pts.size() - 1):
		var a := pts[i]
		var ab := pts[i + 1] - a
		var l2 := ab.length_squared()
		var u := 0.0 if l2 < 1e-12 else clampf((p - a).dot(ab) / l2, 0.0, 1.0)
		var q := a + ab * u
		var dd := q.distance_to(p)
		if dd < best_d:
			best_d = dd
			best_s = cum[i] + sqrt(l2) * u
			best_pt = q
	var out := {"d": best_d, "s": best_s, "pt": best_pt}
	_near[key] = out
	return out


## The share of ARRIVAL DRAWS that become a walker passing within reach: the
## flux that sees the station. `arrival_per_h` counts every draw, and `_bin`
## drops the draws with no way to their exit or a walk over the longest
## allowed, so this is NOT the share of spawned walkers (that read 1/0.7 high
## on Berlin's 2.4 km square, where a third of the draws are too long).
func near_share() -> float:
	if _near_share >= 0.0:
		return _near_share
	if gift.is_empty() or entry_node.size() < 2:
		return 0.0
	# Stratified, weighted by who spawns where: every entry (the rate each has
	# in `_bin`) with exits spread over the exit distribution. A random sample
	# of pairs was off by 15 % either way on a real street graph.
	# Every pair when there are few enough (a rare route through the station
	# is otherwise missed outright), else at most NEAR_PAIRS paths in all.
	var n := entry_node.size()
	var stride := 1 if n * (n - 1) <= NEAR_PAIRS else maxi(1, int(ceil(float(n) / 160.0)))
	var per := n - 1 if n * (n - 1) <= NEAR_PAIRS else maxi(8, NEAR_PAIRS / int(ceil(float(n) / float(stride))))
	var w_hit := 0.0
	var w_all := 0.0
	var i := 0
	while i < n:
		var wi := 0.0
		for q in range(i, mini(i + stride, n)):
			wi += entry_peak[q]
		var hit := 0.0
		var cnt := 0.0
		for k in per:
			var j := (i + 1 + k) % n if per == n - 1 else _pick_exit(i, (float(k) + 0.5) / float(per))
			# Every exit counts by how often it is drawn (exact); sampled
			# exits are already drawn by that weight.
			var wj := 1.0
			if per == n - 1:
				wj = _cum_w[j] - (_cum_w[j - 1] if j > 0 else 0.0)
			cnt += wj
			var p := _path(i, j)
			if p.is_empty():
				continue
			var ok := spawn_probability(float(p["len"]))
			if ok > 0.0 and float(_near_of(i * 65536 + j, p)["d"]) <= float(gift["r"]):
				hit += wj * ok
		if cnt > 0.0:
			w_hit += wi * hit / cnt
			w_all += wi
		i += stride
	_near_share = w_hit / w_all if w_all > 0.0 else 0.0
	return _near_share


## The chance a draw with a walk this long is spawned: `_bin` draws the speed
## uniformly in [SPEED_MIN, SPEED_MIN + SPEED_SPAN] and drops the walk when it
## would take over MAX_WALK_S.
static func spawn_probability(len_m: float) -> float:
	var need := len_m / PasserbyRates.MAX_WALK_S
	return clampf((PasserbyRates.SPEED_MIN + PasserbyRates.SPEED_SPAN - need) / PasserbyRates.SPEED_SPAN, 0.0, 1.0)


## Walkers an hour within reach of the station at a clock hour: the arrivals
## that are actually spawned (the cap's thinning, `keep_probability`) times the
## share whose walk passes the station.
func passing_per_h(hour: float) -> float:
	return arrival_per_h(hour) * keep_probability(hour) * near_share()


## The stop a walker makes at the station: {pass_h, dwell_s, kind, pt, s} or {}.
## Decided only when the recorded open time has reached the walker (pass_h <=
## until); a "no" for any hour the record covers is final.
func _gift_stop(ref: Vector2i) -> Dictionary:
	if gift.is_empty():
		return {}
	if _gift_cache.has(ref):
		return _gift_cache[ref]
	var d := _bin(ref.x)
	var k := ref.y
	var path: Dictionary = (d["paths"] as Array)[k]
	var near := _near_of(int((d["ent"] as PackedInt32Array)[k]) * 65536 + int((d["ex"] as PackedInt32Array)[k]), path)
	if float(near["d"]) > float(gift["r"]):
		_gift_cache[ref] = {}
		return {}
	var speed := float((d["spd"] as PackedFloat32Array)[k])
	var pass_h := (d["sp"] as PackedFloat64Array)[k] + float(near["s"]) / speed / 3600.0
	var until := float(gift.get("until", NAN))
	if is_nan(until) or pass_h > until:
		return {}
	var out := {}
	if GiftStation.is_open_at(gift.get("open", []) as Array, pass_h):
		var id := id_of(ref)
		var chance := GiftStation.stop_chance(GiftStation.month_at(pass_h),
			float(gift.get("p_stop", GiftLoopModel.P_STOP_BASE)), float(gift.get("servers", 1.0)),
			passing_per_h(fposmod(pass_h, 24.0)))
		if GiftStation.decides_stop(id, chance):
			out = {"pass_h": pass_h, "dwell_s": GiftStation.dwell_s(id),
				"kind": GiftStation.kind_of(id, float(gift.get("soup_share", GiftLoopModel.SOUP_SHARE))),
				"pt": near["pt"], "s": float(near["s"]), "id": id}
	_gift_cache[ref] = out
	return out


## The ks of a bin whose path comes near the station (cached per bin).
func _near_ks(b: int) -> PackedInt32Array:
	if _near_bin.has(b):
		return _near_bin[b]
	var d := _bin(b)
	var ent: PackedInt32Array = d["ent"]
	var exs: PackedInt32Array = d["ex"]
	var paths: Array = d["paths"]
	var out := PackedInt32Array()
	for k in ent.size():
		if float(_near_of(ent[k] * 65536 + exs[k], paths[k])["d"]) <= float(gift["r"]):
			out.append(k)
	if _near_bin.size() > 4 * BIN_CACHE * 40:
		_near_bin = {}
	_near_bin[b] = out
	return out


## Every stop decided so far whose START lies in (t0, t1] (field "pass_h"), or
## whose END does (`by_end`). Each: the stop dict + {ref}.
func stops_between(t0: float, t1: float, by_end: bool = false) -> Array:
	var out: Array = []
	if gift.is_empty() or entry_node.size() < 2 or scale <= 0.0 or t1 <= t0:
		return out
	var b_hi := floori(t1 * BIN_PER_H)
	var b_lo := floori((t0 - (PasserbyRates.MAX_WALK_S + GiftStation.MAX_DWELL_S) / 3600.0) * BIN_PER_H)
	for b in range(b_lo, b_hi + 1):
		for k in _near_ks(b):
			var ref := Vector2i(b, k)
			var st := _gift_stop(ref)
			if st.is_empty():
				continue
			var at := float(st["pass_h"]) + (float(st["dwell_s"]) / 3600.0 if by_end else 0.0)
			if at > t0 and at <= t1:
				var e := st.duplicate()
				e["ref"] = ref
				out.append(e)
	out.sort_custom(func(a, c) -> bool: return float(a["pass_h"]) < float(c["pass_h"]))
	return out
