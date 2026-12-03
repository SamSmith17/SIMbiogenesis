class_name RoadRouter
extends RefCounted

## Routes over a RoadGraph (F-041 P7). Pure.
##
## `route` is A* on travel time (each edge's length over its speed, times its
## class penalty), so a route prefers the bigger roads a driver with
## directions would take. `pick_start` / `pick_end` choose where a vehicle
## appears and where it is gone: a node a few blocks of DRIVING away
## (MIN_M..MAX_M), on the biggest road there, chosen by hash so the same site
## always gives the same answer, and out of the camera's view where one is.

const MIN_M := 300.0
const MAX_M := 600.0


## {ok, nodes, edges, time_s, length_m}. `blocked`: {edge id: true}.
static func route(g: RoadGraph, from: int, to: int, blocked: Dictionary = {}) -> Dictionary:
	var fail := {"ok": false, "nodes": PackedInt32Array(), "edges": PackedInt32Array(),
		"time_s": INF, "length_m": INF}
	var n := g.node_count()
	if from < 0 or to < 0 or from >= n or to >= n:
		return fail
	if from == to:
		return {"ok": true, "nodes": PackedInt32Array([from]), "edges": PackedInt32Array(),
			"time_s": 0.0, "length_m": 0.0}
	var dist := PackedFloat64Array()
	dist.resize(n)
	dist.fill(INF)
	var came := PackedInt32Array()
	came.resize(n)
	came.fill(-1)
	var closed := PackedByteArray()
	closed.resize(n)
	var goal := g.nodes[to]
	var inv_v := 1.0 / maxf(g.vmax, 0.5)
	var heap := _Heap.new()
	dist[from] = 0.0
	heap.push(g.nodes[from].distance_to(goal) * inv_v, from)
	while not heap.empty():
		var u := heap.pop()
		if closed[u] == 1:
			continue
		if u == to:
			break
		closed[u] = 1
		for e in g.adj[u] as PackedInt32Array:
			if blocked.has(e) or not g.can_leave(e, u):
				continue
			var v := g.other(e, u)
			if closed[v] == 1:
				continue
			var nd := dist[u] + g.cost(e)
			if nd < dist[v]:
				dist[v] = nd
				came[v] = e
				heap.push(nd + g.nodes[v].distance_to(goal) * inv_v, v)
	if dist[to] == INF:
		return fail
	var nodes_r := PackedInt32Array([to])
	var edges_r := PackedInt32Array()
	var cur := to
	var length := 0.0
	while cur != from:
		var e2 := came[cur]
		edges_r.append(e2)
		length += float(g.e_len[e2])
		cur = g.other(e2, cur)
		nodes_r.append(cur)
	nodes_r.reverse()
	edges_r.reverse()
	return {"ok": true, "nodes": nodes_r, "edges": edges_r, "time_s": dist[to], "length_m": length}


## Driving distance (metres along the quickest way) from every node to
## `target` (reverse = true: the nodes a vehicle can come FROM) or from
## `source` to every node (reverse = false). Nodes past max_m are INF.
static func driving_metres(g: RoadGraph, at: int, reverse: bool, max_m: float = INF,
		blocked: Dictionary = {}) -> PackedFloat64Array:
	var n := g.node_count()
	var t := PackedFloat64Array()
	t.resize(n)
	t.fill(INF)
	var m := PackedFloat64Array()
	m.resize(n)
	m.fill(INF)
	if at < 0 or at >= n:
		return m
	var closed := PackedByteArray()
	closed.resize(n)
	var heap := _Heap.new()
	t[at] = 0.0
	m[at] = 0.0
	heap.push(0.0, at)
	while not heap.empty():
		var u := heap.pop()
		if closed[u] == 1:
			continue
		closed[u] = 1
		if m[u] > max_m:
			continue
		for e in g.adj[u] as PackedInt32Array:
			if blocked.has(e):
				continue
			var v := g.other(e, u)
			# Reverse: the vehicle drives v → u along e.
			if reverse and not g.can_leave(e, v):
				continue
			if not reverse and not g.can_leave(e, u):
				continue
			var nt := t[u] + g.cost(e)
			if nt < t[v]:
				t[v] = nt
				m[v] = m[u] + float(g.e_len[e])
				heap.push(nt, v)
	for i in n:
		if m[i] > max_m:
			m[i] = INF
	return m


## Where a vehicle appears for a drive to `target`: a node MIN_M..MAX_M of
## driving away, on the biggest road among them, picked by hash of `salt`.
## `visible` (Vector2 -> bool) rules out nodes the camera sees when others
## are left. -1 when nothing reaches the target.
static func pick_start(g: RoadGraph, target: int, salt: String, visible: Callable = Callable(),
		min_m: float = MIN_M, max_m: float = MAX_M, blocked: Dictionary = {}) -> int:
	return _pick(g, driving_metres(g, target, true, max_m * 2.0, blocked), salt, visible, min_m, max_m)


## Where a vehicle leaving from `source` is gone.
static func pick_end(g: RoadGraph, source: int, salt: String, visible: Callable = Callable(),
		min_m: float = MIN_M, max_m: float = MAX_M, blocked: Dictionary = {}) -> int:
	return _pick(g, driving_metres(g, source, false, max_m * 2.0, blocked), salt, visible, min_m, max_m)


static func _pick(g: RoadGraph, m: PackedFloat64Array, salt: String, visible: Callable,
		min_m: float, max_m: float) -> int:
	var cands: Array = []
	var far := -1
	var far_m := -1.0
	for i in m.size():
		var d := m[i]
		if d == INF:
			continue
		if d > far_m:
			far_m = d
			far = i
		if d >= min_m and d <= max_m:
			cands.append(i)
	if cands.is_empty():
		return far if far_m > 0.0 else -1
	# Out of sight first, then the biggest road, then the hash.
	var best := -1
	var best_score := -INF
	for i in cands:
		var n := int(i)
		var score := float(g.node_rank(n)) * 10.0
		if visible.is_valid() and not bool(visible.call(g.nodes[n])):
			score += 100.0
		var k := RoadGraph.key_of(g.nodes[n])
		score += float(("%s|%d|%d" % [salt, k.x, k.y]).hash() & 0xffff) / 65536.0
		if score > best_score:
			best_score = score
			best = n
	return best


## The route as a polyline: {pts, edge (per segment), half, lanes, ow, speed}
## — per segment, the edge's numbers, and ow = +1 when the edge is one way in
## this direction (so the vehicle keeps to the rightmost of its lanes).
static func path_polyline(g: RoadGraph, r: Dictionary) -> Dictionary:
	var pts := PackedVector2Array()
	var seg_e := PackedInt32Array()
	var half := PackedFloat32Array()
	var lanes := PackedInt32Array()
	var ow := PackedInt32Array()
	var speed := PackedFloat32Array()
	var nodes_r: PackedInt32Array = r.get("nodes", PackedInt32Array())
	var edges_r: PackedInt32Array = r.get("edges", PackedInt32Array())
	for i in nodes_r.size():
		pts.append(g.nodes[nodes_r[i]])
	for e in edges_r:
		seg_e.append(e)
		half.append(g.e_half[e])
		lanes.append(g.e_lanes[e])
		ow.append(0 if g.e_dir[e] == 0 else 1)
		speed.append(g.e_speed[e])
	return {"pts": pts, "edge": seg_e, "half": half, "lanes": lanes, "ow": ow, "speed": speed}


## A binary min-heap of (priority, node).
class _Heap:
	var k := PackedFloat64Array()
	var v := PackedInt32Array()

	func empty() -> bool:
		return v.is_empty()

	func push(pri: float, node: int) -> void:
		k.append(pri)
		v.append(node)
		var i := v.size() - 1
		while i > 0:
			var p := (i - 1) >> 1
			if k[p] <= k[i]:
				break
			_swap(i, p)
			i = p

	func pop() -> int:
		var top := v[0]
		var last := v.size() - 1
		k[0] = k[last]
		v[0] = v[last]
		k.resize(last)
		v.resize(last)
		var i := 0
		var n := v.size()
		while true:
			var l := i * 2 + 1
			var r := l + 1
			var m := i
			if l < n and k[l] < k[m]:
				m = l
			if r < n and k[r] < k[m]:
				m = r
			if m == i:
				break
			_swap(i, m)
			i = m
		return top

	func _swap(a: int, b: int) -> void:
		var tk := k[a]
		k[a] = k[b]
		k[b] = tk
		var tv := v[a]
		v[a] = v[b]
		v[b] = tv
