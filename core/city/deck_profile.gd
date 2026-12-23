class_name DeckProfile
extends RefCounted

## Where every bridge's deck is (F-058 phase 5a), pure and worker-safe. Runs after
## StreetProfile, on the bridges it left out. A run of bridge ways starts as a
## straight line between the streets at its two ends; everything it crosses (a
## road, a railway, water, a lower deck) asks for a height; the line is lifted to
## meet them, and the streets at its ends rise with it at their class's grade, on
## earth banks the grader makes by itself. Lower layers first, so a second level
## clears the finished first one.

const STEP := 3.0
## How far back the street may start to rise (m).
const APPROACH_M := 260.0
## Clear height (m): over a motorway or trunk road, over other roads, over a railway, over water.
const CLEAR_BIG := 4.9
const CLEAR_ROAD := 4.3
const CLEAR_SMALL := 3.2    # service ways and tracks (an estimate)
const CLEAR_RAIL := 7.0
const CLEAR_WATER := 1.0
## The lift is held this far either side of what asked for it, and eased over it.
const HOLD_M := 6.0
## Share of the class's grade the lift may use (the land has a slope of its own).
const GRADE_SHARE := 0.6
## A coarse height map lets the street sag into the cut beside its bridge: seen from
## this far back, it may not fall toward the bridge faster than its grade.
const SAG_M := 90.0
## A street under a bridge is cut back to the line between its heights this far either side.
const DAM_M := 45.0
## The next street on is the one that bends least, and no more than this.
const STRAIGHT_COS := 0.7
## The deck's edge beyond the carriageway (m).
const PARAPET_M := 0.5

var net: StreetNet = null
var gr: StreetGround = null
var under: Array = []   # [{kind: "rail" | "water", pts, y (NAN = the ground), w}]
var _ends := {}         # end key -> [[chain, end]]
var _left: Array = []   # chains that need a deck


## The decks of a profiled net: [{pts, y, t, w, depth, cls, layer, L, bank_a, bank_b}].
static func run(n: StreetNet, ground: StreetGround, below: Array = []) -> Array:
	var p := DeckProfile.new()
	p.net = n
	p.gr = ground
	p.under = below
	return p._run()


## Says which bridges cross a street, a lower bridge or a railway, BEFORE StreetProfile
## runs. Those are decks whatever the ground does: a height map often holds the bridge
## itself (so it looks flat along it), and on flat land both roads look level.
static func mark(n: StreetNet, below: Array = []) -> void:
	var p := DeckProfile.new()
	p.net = n
	p._index_ends()
	for ci in n.chains.size():
		var c: Dictionary = n.chains[ci]
		if not c["bridge"] or c["dead"]:
			continue
		c.erase("over")
		for oi: int in p._near(ci):
			var o: Dictionary = n.chains[oi]
			if not o["bridge"] or layer_of(o) < layer_of(c):
				c["over"] = true
		for u: Dictionary in below:
			if _crosses(c, u):
				c["over"] = true
	p._mark_cut()


## A bridge the edge of the drawn streets cuts through does not stand: half of it would
## end in the air. The pieces it is mapped in go together.
func _mark_cut() -> void:
	var todo: Array = []
	for ci in net.chains.size():
		var c: Dictionary = net.chains[ci]
		c.erase("cut")
		if not c["bridge"] or c["dead"]:
			continue
		var pts: PackedVector2Array = c["pts"]
		for e: Vector2 in [pts[0], pts[-1]]:
			if maxf(absf(e.x - net.centre.x), absf(e.y - net.centre.y)) > net.reach - 0.5:
				c["cut"] = true
		if c.has("cut"):
			todo.append(ci)
	while not todo.is_empty():
		var ci: int = todo.pop_back()
		for en in 2:
			var nx := _next(ci, en)
			if nx.is_empty():
				continue
			var o: Dictionary = net.chains[nx[0]]
			if o["bridge"] and not o["dead"] and not o.has("cut"):
				o["cut"] = true
				todo.append(nx[0])


static func layer_of(c: Dictionary) -> int:
	return clampi(int(str((c["tags"] as Dictionary).get("layer", "1")).to_float()), 1, 5)


static func depth_for(span: float) -> float:
	return clampf(0.5 + minf(span, 40.0) / 30.0, 0.8, 1.6)


static func clear_over(cls: String) -> float:
	if cls in ["service", "track"]:
		return CLEAR_SMALL
	return CLEAR_BIG if cls.begins_with("motorway") or cls.begins_with("trunk") else CLEAR_ROAD


func _run() -> Array:
	var t0 := Time.get_ticks_usec()
	for ci in net.chains.size():
		var c: Dictionary = net.chains[ci]
		if c["bridge"] and not c["dead"] and not c.has("hs") and not c.has("cut") and (c.get("gs", PackedFloat32Array()) as PackedFloat32Array).size() >= 2:
			_left.append(ci)
	if _left.is_empty():
		return []
	_index_ends()
	_cut_dams()
	var runs := _runs()
	var layers := {}
	for r: Dictionary in runs:
		layers[r["layer"]] = true
	var order: Array = layers.keys()
	order.sort()
	for l: int in order:
		var moved := false
		for r: Dictionary in runs:
			if r["layer"] == l and _solve(r):
				moved = true
		if moved:
			_spread()
			_add_lifts()
			_again()
		for r: Dictionary in runs:
			if r["layer"] == l:
				_settle(r)
	# A higher level's approaches may have moved the streets a lower bridge starts from.
	if order.size() > 1:
		for l: int in order:
			for r: Dictionary in runs:
				if r["layer"] == l:
					_settle(r)
	var out: Array = []
	for r: Dictionary in runs:
		out.append_array(_records(r))
	_count(out)
	net.stats["deck_ms"] = StreetNet._ms(t0)
	return out


## A junction that rises takes its neighbours with it where the street between them
## is too short to come back down: every junction ends up within SPREAD of the next.
const SPREAD := 0.08
## A deck is back on its own line this far past a junction's plate.
const PLATE_EASE_M := 15.0

func _spread() -> void:
	var by := {}    # cluster index -> [[chain, end]]
	for ci in net.chains.size():
		var c: Dictionary = net.chains[ci]
		if c["dead"] or not c.has("hs"):
			continue
		for en in 2:
			var cl: Variant = c.get("cl_a" if en == 0 else "cl_b")
			if cl != null and (cl as Dictionary).has("plane"):
				var k := int(cl["deck_i"])
				if not by.has(k):
					by[k] = []
				(by[k] as Array).append([ci, en])
	var todo: Array = []
	for cl: Dictionary in net.clusters:
		if cl.has("lift_new"):
			todo.append(int(cl["deck_i"]))
	var guard := 0
	while not todo.is_empty() and guard < 20000:
		guard += 1
		var k: int = todo.pop_back()
		var v := float(net.clusters[k].get("lift_new", 0.0))
		for e: Array in by.get(k, []):
			var c: Dictionary = net.chains[e[0]]
			var o: Variant = c.get("cl_b" if int(e[1]) == 0 else "cl_a")
			if o == null or not (o as Dictionary).has("plane"):
				continue
			var pts: PackedVector2Array = c["pts"]
			var pa := pts[0 if int(e[1]) == 0 else -1]
			var pb := pts[-1 if int(e[1]) == 0 else 0]
			# Land that climbs from here to there has met part of it already.
			var up := StreetProfile.plane_h(o["plane"], pb) - StreetProfile.plane_h(net.clusters[k]["plane"], pa)
			var want := v - SPREAD * float(c["L"]) - maxf(0.0, up)
			if want > float((o as Dictionary).get("lift_new", 0.0)) + 0.05:
				o["lift_new"] = want
				todo.append(int(o["deck_i"]))


## One level's lifts go on top of the levels below it.
func _add_lifts() -> void:
	for c: Dictionary in net.chains:
		if c.has("lift_new"):
			var all := _lift_of(c)
			var more: PackedFloat32Array = c["lift_new"]
			for i in all.size():
				all[i] += more[i]
			c["lift"] = all
			c.erase("lift_new")
	for cl: Dictionary in net.clusters:
		if cl.has("lift_new"):
			cl["lift"] = float(cl.get("lift", 0.0)) + float(cl["lift_new"])
			cl.erase("lift_new")


## The streets once more, with their lifts.
func _again() -> void:
	for k in ["steep_m", "shared_m", "bridges_left"]:
		net.stats.erase(k)
	StreetProfile.run(net, gr)


# ---- who meets whom ----------------------------------------------------------

func _key(ci: int, en: int) -> String:
	var c: Dictionary = net.chains[ci]
	var cl: Variant = c.get("cl_a" if en == 0 else "cl_b")
	if cl != null:
		return "c%d" % int((cl as Dictionary)["deck_i"])
	return "n%d" % int(c["a" if en == 0 else "b"])


func _index_ends() -> void:
	for i in net.clusters.size():
		net.clusters[i]["deck_i"] = i
	for ci in net.chains.size():
		if net.chains[ci]["dead"]:
			continue
		for en in 2:
			var k := _key(ci, en)
			if not _ends.has(k):
				_ends[k] = []
			(_ends[k] as Array).append([ci, en])


## Unit direction out of a chain at one end.
func _out_dir(ci: int, en: int) -> Vector2:
	var pts: PackedVector2Array = net.chains[ci]["pts"]
	var n := pts.size()
	var d := pts[0] - pts[1] if en == 0 else pts[n - 1] - pts[n - 2]
	return d.normalized()


## The street that carries on past this end: [chain, the end it is entered by], or [].
func _next(ci: int, en: int) -> Array:
	var d := _out_dir(ci, en)
	var host := int(net.chains[ci]["ride_a" if en == 0 else "ride_b"])
	if host >= 0 and not net.chains[host]["dead"]:
		# It runs into the side of another street: on along that one.
		return [host, 0 if d.dot(_out_dir(host, 1)) > d.dot(_out_dir(host, 0)) else 1]
	var best := STRAIGHT_COS
	var hit: Array = []
	for e: Array in _ends.get(_key(ci, en), []):
		if e[0] == ci:
			continue
		var f := -d.dot(_out_dir(e[0], e[1]))
		if net.chains[e[0]]["cls"] == net.chains[ci]["cls"]:
			f += 0.05
		if f > best:
			best = f
			hit = e
	return hit


func _is_deck(ci: int) -> bool:
	return _left.has(ci)


## Bridges joined end to end are one run: {layer, chains [[chain, dir]], decks, a [...], b [...]}.
func _runs() -> Array:
	var seen := {}
	var out: Array = []
	# A bridge that forks off another starts a run of its own: the ones it leaves come first.
	var starts: Array = Array(_left).filter(func(ci: int) -> bool: return int(net.chains[ci]["ride_a"]) < 0 and int(net.chains[ci]["ride_b"]) < 0)
	for ci: int in _left:
		if not starts.has(ci):
			starts.append(ci)
	for start: int in starts:
		if seen.has(start):
			continue
		seen[start] = true
		var list: Array = [[start, 1]]
		for side in 2:
			var ci := start
			var en := 1 - side   # side 0 walks off the b end, side 1 off the a end
			while true:
				var nx := _next(ci, en)
				if nx.is_empty() or not _is_deck(nx[0]) or seen.has(nx[0]):
					break
				seen[nx[0]] = true
				ci = nx[0]
				en = 1 - int(nx[1])
				if side == 0:
					list.append([ci, 1 if int(nx[1]) == 0 else -1])
				else:
					list.push_front([ci, 1 if int(nx[1]) == 1 else -1])
		var layer := 1
		var decks: Array = []
		for x: Array in list:
			layer = maxi(layer, layer_of(net.chains[x[0]]))
			decks.append(x[0])
		var f: Array = list[0]
		var l: Array = list[-1]
		out.append({"layer": layer, "chains": list, "decks": decks,
			"a": _approach(f[0], 0 if f[1] == 1 else 1), "b": _approach(l[0], 1 if l[1] == 1 else 0)})
	out.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		var hx := _rides(x)
		if hx != _rides(y):
			return not hx
		var rx := int(net.chains[x["decks"][0]]["rank"])
		var ry := int(net.chains[y["decks"][0]]["rank"])
		return rx > ry if rx != ry else int(x["decks"][0]) < int(y["decks"][0]))
	return out


func _rides(run: Dictionary) -> bool:
	return (run["decks"] as Array).any(func(ci: int) -> bool: return int(net.chains[ci]["ride_a"]) >= 0 or int(net.chains[ci]["ride_b"]) >= 0)


## The streets beyond one end of a run, nearest first: [[chain, the end nearer the bridge]].
func _approach(ci: int, en: int) -> Array:
	var out: Array = []
	var far := 0.0
	var used := {}
	while far < APPROACH_M:
		var nx := _next(ci, en)
		if nx.is_empty() or _is_deck(nx[0]) or used.has(nx[0]) or not net.chains[nx[0]].has("hs"):
			break
		used[nx[0]] = true
		out.append(nx)
		ci = nx[0]
		en = 1 - int(nx[1])
		far += float(net.chains[ci]["L"])
	return out


# ---- what is below -----------------------------------------------------------

func _joined(ci: int, oi: int) -> bool:
	for a in 2:
		for b in 2:
			if _key(ci, a) == _key(oi, b):
				return true
	return false


## Finished surface of what a deck may cross: a street, or a lower deck; [] = not below it.
func _below(c: Dictionary, o: Dictionary) -> Dictionary:
	if o["bridge"] and o.has("dk"):
		return o["dk"] if layer_of(o) < layer_of(c) else {}
	return o if o.has("hs") else {}


## Chains near a deck, with their boxes tested once.
func _near(ci: int) -> Array:
	var c: Dictionary = net.chains[ci]
	var bb := _box(c).grow(float(c["wt"]) + 2.0)
	var out: Array = []
	for oi in net.chains.size():
		if oi == ci or net.chains[oi]["dead"] or not bb.intersects(_box(net.chains[oi]).grow(float(net.chains[oi]["wt"])), true):
			continue
		if not _joined(ci, oi) and _crosses(c, net.chains[oi]):
			out.append(oi)
	return out


## Goes under the bridge from side to side (a street running beside it does not).
static func _crosses(c: Dictionary, o: Dictionary) -> bool:
	var pts: PackedVector2Array = c["pts"]
	for i in range(1, pts.size()):
		if _cross(pts[i - 1], pts[i], o["pts"]) != Vector2.INF:
			return true
	return false


static func _box(c: Dictionary) -> Rect2:
	var pts: PackedVector2Array = c["pts"]
	var r := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		r = r.expand(p)
	return r


## Height the deck's TOP must have at p (-INF = nothing asks).
func _need(c: Dictionary, near: Array, p: Vector2, depth: float) -> float:
	var need := -INF
	for oi: int in near:
		var o: Dictionary = net.chains[oi]
		var f := _below(c, o)
		if f.is_empty():
			continue
		var h := StreetNet.nearest(o, p)
		if h[2] or absf(float(h[1])) > float(o["w"]) + 0.6:
			continue
		need = maxf(need, float(StreetProfile.surface(f, h[0], h[1])[0]) + clear_over(str(o["cls"])) + depth)
	for u: Dictionary in under:
		var y := float(u.get("y", NAN))
		if u["kind"] == "water":
			if not Geometry2D.is_point_in_polygon(p, u["pts"]):
				continue
			if u.has("area"):   # its drawn level there
				y = OsmWaterClean.surface_y(u["area"], p)
			need = maxf(need, (y if is_finite(y) else gr.under(p.x, p.y)) + CLEAR_WATER + depth)
		else:
			var pts: PackedVector2Array = u["pts"]
			for i in pts.size() - 1:
				if p.distance_to(Geometry2D.get_closest_point_to_segment(p, pts[i], pts[i + 1])) < 3.0:
					need = maxf(need, (y if is_finite(y) else gr.at(p.x, p.y)) + CLEAR_RAIL + depth)
					break
	return need


## A height map can hold the bridge itself as a dam: the street below is then
## brought down to the line between its heights either side.
func _cut_dams() -> void:
	var any := false
	for ci: int in _left:
		var c: Dictionary = net.chains[ci]
		var pts: PackedVector2Array = c["pts"]
		for oi: int in _near(ci):
			var o: Dictionary = net.chains[oi]
			if not o.has("hs") or o["bridge"]:
				continue
			for i in range(1, pts.size()):
				var hit := _cross(pts[i - 1], pts[i], o["pts"])
				if hit == Vector2.INF:
					continue
				var s := float(StreetNet.nearest(o, hit)[0])
				var hs: PackedFloat32Array = o["hs"]
				var end := float(o["s0"]) + float(o["ds"]) * float(hs.size() - 1)
				var a := maxf(s - DAM_M, float(o["s0"]))
				var b := minf(s + DAM_M, end)
				if b - a < DAM_M:
					continue
				var ya := float(StreetProfile.surface(o, a, 0.0)[0])
				var yb := float(StreetProfile.surface(o, b, 0.0)[0])
				var hump := float(StreetProfile.surface(o, s, 0.0)[0]) - lerpf(ya, yb, (s - a) / (b - a))
				if hump < 0.4:
					continue
				var lift := _lift_of(o)
				for k in lift.size():
					var d := absf(float(o["s0"]) + float(o["ds"]) * k - s)
					var ya2 := lerpf(ya, yb, clampf((float(o["s0"]) + float(o["ds"]) * k - a) / (b - a), 0.0, 1.0))
					if d < DAM_M:
						lift[k] = minf(lift[k], (ya2 - hs[k]) * (1.0 - smoothstep(0.75, 1.0, d / DAM_M)))
				o["lift"] = lift
				net.stats["dams_cut"] = int(net.stats.get("dams_cut", 0)) + 1
				any = true
	if any:
		_again()


static func _cross(a: Vector2, b: Vector2, pts: PackedVector2Array) -> Vector2:
	for j in pts.size() - 1:
		var x: Variant = Geometry2D.segment_intersects_segment(a, b, pts[j], pts[j + 1])
		if x != null:
			return x
	return Vector2.INF


static func _lift_of(c: Dictionary) -> PackedFloat32Array:
	if c.has("lift"):
		return (c["lift"] as PackedFloat32Array).duplicate()
	var l := PackedFloat32Array()
	l.resize((c["hs"] as PackedFloat32Array).size())
	return l


# ---- heights -----------------------------------------------------------------

## Height and tilt (about the run's own direction) where a run's end stands.
func _end(run: Dictionary, first: bool) -> Array:
	var ap: Array = run["a" if first else "b"]
	var x: Array = run["chains"][0 if first else -1]
	var c: Dictionary = net.chains[x[0]]
	var en := (0 if x[1] == 1 else 1) if first else (1 if x[1] == 1 else 0)
	var p: Vector2 = (c["pts"] as PackedVector2Array)[0 if en == 0 else -1]
	# Which way is right along the run: the deck leans with whatever it starts from.
	var side := StreetNet.normal_at(c, 0.0 if en == 0 else float(c["L"])) * float(x[1])
	var cl: Variant = c.get("cl_a" if en == 0 else "cl_b")
	if cl != null and (cl as Dictionary).has("plane"):
		var pl: Array = (cl as Dictionary)["plane"]
		return [StreetProfile.plane_h(pl, p), float(pl[1]) * side.x + float(pl[2]) * side.y]
	if not ap.is_empty():
		var o: Dictionary = net.chains[ap[0][0]]
		var hs: PackedFloat32Array = o["hs"]
		var ts: PackedFloat32Array = o["ts"]
		var i := 0 if int(ap[0][1]) == 0 else hs.size() - 1
		# The neighbour runs our way when it is entered by its a end at our b end.
		var same := (int(ap[0][1]) == 0) != first
		return [hs[i], ts[i] if same else -ts[i]]
	var host := int(c["ride_a" if en == 0 else "ride_b"])
	if host >= 0:
		var h: Dictionary = net.chains[host]
		var on: Dictionary = h["dk"] if h.has("dk") else h
		if on.has("hs"):
			var hit := StreetNet.nearest(h, p)
			var f := StreetProfile.surface(on, hit[0], hit[1])
			return [float(f[0]), float(f[1]) * side.dot(StreetNet.normal_at(h, hit[0]))]
	for e: Array in _ends.get(_key(x[0], en), []):
		var o: Dictionary = net.chains[e[0]]
		if e[0] == x[0] or not (o.has("dk") or o.has("hs")):
			continue
		var on: Dictionary = o["dk"] if o.has("dk") else o
		var k := 0 if int(e[1]) == 0 else -1
		return [(on["hs"] as PackedFloat32Array)[k],
			float((on["ts"] as PackedFloat32Array)[k]) * side.dot(StreetNet.normal_at(o, 0.0 if k == 0 else float(o["L"])))]
	return [gr.at(p.x, p.y), 0.0]


## Lifts one run and its approaches; true when a street was moved.
func _solve(run: Dictionary) -> bool:
	var ea := _end(run, true)
	var eb := _end(run, false)
	var total := 0.0
	for x: Array in run["chains"]:
		total += float(net.chains[x[0]]["L"])
	run["L"] = total
	var lim := StreetRules.grade_limit(str(net.chains[run["decks"][0]]["cls"]), net.chains[run["decks"][0]]["tags"])
	run["grade"] = lim
	_far_heights(run)
	ea[0] = maxf(float(ea[0]), _floor(run, 0.0))
	eb[0] = maxf(float(eb[0]), _floor(run, total))
	var at := PackedFloat32Array()    # where a lift is asked for, along the run
	var by := PackedFloat32Array()
	var s := 0.0
	for x: Array in run["chains"]:
		var c: Dictionary = net.chains[x[0]]
		var near := _near(x[0])
		var depth := depth_for(float(c["L"]))
		var n := maxi(2, ceili(float(c["L"]) / STEP) + 1)
		for i in n:
			var u := float(c["L"]) * float(i) / float(n - 1)
			var p := StreetNet.point_at(c, u)
			var nn := StreetNet.normal_at(c, u) * float(c["w"])
			var q := -INF
			for m: Vector2 in [p, p + nn, p - nn]:
				q = maxf(q, _need(c, near, m, depth))
			if q == -INF:
				continue
			var d := s + (u if x[1] == 1 else float(c["L"]) - u)
			var more := q - lerpf(float(ea[0]), float(eb[0]), d / total)
			if more > 0.02:
				at.append(d)
				by.append(more)
		s += float(c["L"])
	run["at"] = at
	run["by"] = by
	run["lim"] = lim * GRADE_SHARE
	run["room_a"] = _room(run["a"])
	run["room_b"] = _room(run["b"])
	var top := 0.0
	for v in by:
		top = maxf(top, v)
	net.stats["deck_lift_m"] = maxf(float(net.stats.get("deck_lift_m", 0.0)), top)
	var moved := _raise(run, run["a"], true)
	return _raise(run, run["b"], false) or moved


## Heights of the streets beyond each end, along the run.
func _far_heights(run: Dictionary) -> void:
	var fd := PackedFloat32Array()
	var fy := PackedFloat32Array()
	for side in 2:
		var d := 0.0
		for x: Array in run["a" if side == 0 else "b"]:
			var c: Dictionary = net.chains[x[0]]
			var hs: PackedFloat32Array = c["hs"]
			for i in hs.size():
				var u := float(c["s0"]) + float(c["ds"]) * i
				var gone := d + (u if int(x[1]) == 0 else float(c["L"]) - u)
				if gone <= SAG_M:
					fd.append(-gone if side == 0 else float(run["L"]) + gone)
					fy.append(hs[i])
			d += float(c["L"])
			if d > SAG_M:
				break
	run["fd"] = fd
	run["fy"] = fy


## The lowest the line may be at `d` without a steeper fall toward the bridge.
func _floor(run: Dictionary, d: float) -> float:
	var fd: PackedFloat32Array = run["fd"]
	var fy: PackedFloat32Array = run["fy"]
	var g := float(run["grade"])
	var out := -INF
	for i in fd.size():
		# Only what lies further out than d on its own side holds it up.
		if (fd[i] < 0.0 and d >= fd[i]) or (fd[i] >= 0.0 and d <= fd[i]):
			out = maxf(out, fy[i] - g * absf(d - fd[i]))
	return out


## Metres of street a run may rise over at one end.
func _room(ap: Array) -> float:
	var r := 0.0
	for x: Array in ap:
		r += float(net.chains[x[0]]["L"])
	return minf(r, APPROACH_M)


## The lift at `d` metres along the run (below 0 and past L = on the approaches).
func _lift(run: Dictionary, d: float) -> float:
	var at: PackedFloat32Array = run["at"]
	var by: PackedFloat32Array = run["by"]
	var out := 0.0
	for i in at.size():
		var gap := absf(d - at[i]) - HOLD_M
		var room := maxf((at[i] + float(run["room_a"])) if d < at[i] else (float(run["L"]) - at[i] + float(run["room_b"])), 10.0) - HOLD_M
		var len := minf(1.5 * by[i] / float(run["lim"]), room)
		if gap <= 0.0:
			out = maxf(out, by[i])
		elif gap < len:
			out = maxf(out, by[i] * (1.0 - smoothstep(0.0, 1.0, gap / len)))
	return out


func _raise(run: Dictionary, ap: Array, first: bool) -> bool:
	var d := 0.0
	# The join between bridge and street is a plate of its own.
	var x0: Array = run["chains"][0 if first else -1]
	var at_a := (int(x0[1]) == 1) == first
	var p0: PackedVector2Array = net.chains[x0[0]]["pts"]
	var moved := _raise_plate(run, net.chains[x0[0]].get("cl_a" if at_a else "cl_b"), 0.0, first, p0[0 if at_a else -1])
	for x: Array in ap:
		var c: Dictionary = net.chains[x[0]]
		var ln := float(c["L"])
		var lift := PackedFloat32Array()
		if c.has("lift_new"):
			lift = (c["lift_new"] as PackedFloat32Array).duplicate()
		else:
			lift.resize((c["hs"] as PackedFloat32Array).size())
		var any := false
		for i in lift.size():
			var u := float(c["s0"]) + float(c["ds"]) * i
			var gone := d + (u if int(x[1]) == 0 else ln - u)
			var at_d := -gone if first else float(run["L"]) + gone
			var v := _lift(run, at_d) + maxf(0.0, _floor(run, at_d) - (c["hs"] as PackedFloat32Array)[i])
			if v > 0.005:
				lift[i] = maxf(lift[i], v)
				any = true
		if any:
			c["lift_new"] = lift
			moved = true
		d += ln
		# The junction this street ends at rises with it.
		var pe: PackedVector2Array = c["pts"]
		moved = _raise_plate(run, c.get("cl_b" if int(x[1]) == 0 else "cl_a"), d, first, pe[-1 if int(x[1]) == 0 else 0]) or moved
		if d > APPROACH_M:
			break
	return moved


func _raise_plate(run: Dictionary, cl: Variant, d: float, first: bool, p: Vector2) -> bool:
	if cl == null or not (cl as Dictionary).has("plane"):
		return false
	var at_d := -d if first else float(run["L"]) + d
	var v := _lift(run, at_d) + maxf(0.0, _floor(run, at_d) - StreetProfile.plane_h(cl["plane"], p))
	if v <= 0.005:
		return false
	cl["lift_new"] = maxf(float((cl as Dictionary).get("lift_new", 0.0)), v)
	return true


## The deck's own heights, met to the streets as they finally are.
func _settle(run: Dictionary) -> void:
	var ea := _end(run, true)
	var eb := _end(run, false)
	var total := float(run["L"])
	var la := _lift(run, 0.0)
	var lb := _lift(run, total)
	var s := 0.0
	for x: Array in run["chains"]:
		var c: Dictionary = net.chains[x[0]]
		var ln := float(c["L"])
		var n := maxi(2, ceili(ln / STEP) + 1)
		var hs := PackedFloat32Array()
		var ts := PackedFloat32Array()
		hs.resize(n)
		ts.resize(n)
		for i in n:
			var u := ln * float(i) / float(n - 1)
			var d := s + (u if x[1] == 1 else ln - u)
			var f := d / total
			# The ends already hold their lift: only what is above it is added.
			hs[i] = lerpf(float(ea[0]) - la, float(eb[0]) - lb, f) + _lift(run, d)
			var t := lerpf(float(ea[1]), float(eb[1]), f)
			ts[i] = t if x[1] == 1 else -t
		c["dk"] = StreetProfile.ride_deck(net, x[0], _on_plates(c, StreetProfile.average(hs, 1), ts, ln / float(n - 1)))
		s += ln


## A junction's plate reaches over the first metres of a bridge: the deck lies in it
## there and eases back to its own line.
func _on_plates(c: Dictionary, hs: PackedFloat32Array, ts: PackedFloat32Array, ds: float) -> Dictionary:
	var ln := float(c["L"])
	var n := hs.size()
	var lasts := [-1, -1]
	var misses := [0.0, 0.0]
	for en in 2:
		var cl: Variant = c.get("cl_a" if en == 0 else "cl_b")
		if cl == null or not (cl as Dictionary).has("plane"):
			continue
		var edge := float(c["s0"]) if en == 0 else ln - float(c["s0"]) - float(c["ds"]) * float((c["gs"] as PackedFloat32Array).size() - 1)
		var last := mini(floori(maxf(edge, 0.0) / ds + 0.5), n / 2 - 1)
		var pl: Array = cl["plane"]
		lasts[en] = last
		for k in last + 1:
			var i := k if en == 0 else n - 1 - k
			var side := StreetNet.normal_at(c, ds * i)
			var h := StreetProfile.plane_h(pl, StreetNet.point_at(c, ds * i))
			misses[en] = h - hs[i]
			hs[i] = h
			ts[i] = float(pl[1]) * side.x + float(pl[2]) * side.y
	# A short bridge eases over all it has between the two plates.
	for en in 2:
		var last: int = lasts[en]
		var m := mini(maxi(ceili(PLATE_EASE_M / ds), 1), n - 1 - last - maxi(int(lasts[1 - en]), 0))
		for k in range(1, m if last >= 0 else 0):
			var i := last + k if en == 0 else n - 1 - last - k
			hs[i] += float(misses[en]) * (1.0 - smoothstep(0.0, 1.0, float(k) / float(m)))
	return {"s0": 0.0, "ds": ds, "hs": hs, "ts": ts}


## A run's records, each knowing its chain, which of its ends stand on a wall (`ab`)
## and the end where it meets the bridge before it in the air (`joint`, -1 = none).
func _records(run: Dictionary) -> Array:
	var out: Array = []
	var list: Array = run["chains"]
	for k in list.size():
		var ci := int(list[k][0])
		var near_en := 0 if int(list[k][1]) == 1 else 1
		var d := _deck(net.chains[ci])
		var ab := [true, true]
		if k > 0:
			ab[near_en] = false
			d["joint"] = near_en
		if k < list.size() - 1:
			ab[1 - near_en] = false
		for en in 2:
			if ab[en] and _in_air(ci, en):
				ab[en] = false
				if not d.has("joint"):
					d["joint"] = en
		d["ab"] = ab
		d["ci"] = ci
		out.append(d)
	return out


## True where another bridge meets this end, or it runs into a bridge's side.
func _in_air(ci: int, en: int) -> bool:
	var host := int(net.chains[ci]["ride_a" if en == 0 else "ride_b"])
	if host >= 0 and net.chains[host].has("dk"):
		return true
	for e: Array in _ends.get(_key(ci, en), []):
		if int(e[0]) != ci and net.chains[e[0]].has("dk"):
			return true
	return false


func _deck(c: Dictionary) -> Dictionary:
	var dk: Dictionary = c["dk"]
	var hs: PackedFloat32Array = dk["hs"]
	var pts := PackedVector2Array()
	var nn := PackedVector2Array()
	for i in hs.size():
		var u := float(dk["ds"]) * i
		pts.append(StreetNet.point_at(c, u))
		nn.append(StreetNet.normal_at(c, u))
	return {"pts": pts, "n": nn, "y": hs, "t": dk["ts"], "w": float(c["wt"]) + PARAPET_M, "depth": depth_for(float(c["L"])),
		"cls": str(c["cls"]), "layer": layer_of(c), "L": float(c["L"]), "ds": float(dk["ds"])}


## What was not reached, for the check: a deck lower than something under it asks.
func _count(decks: Array) -> void:
	net.stats["decks"] = decks.size()
	var short := 0
	var worst := 0.0
	var steep := 0.0
	for ci: int in _left:
		var c: Dictionary = net.chains[ci]
		var near := _near(ci)
		var dk: Dictionary = c["dk"]
		var hs: PackedFloat32Array = dk["hs"]
		var miss := 0.0
		for i in hs.size():
			var u := float(dk["ds"]) * i
			miss = maxf(miss, _need(c, near, StreetNet.point_at(c, u), depth_for(float(c["L"]))) - hs[i])
			if i > 0:
				steep = maxf(steep, absf(hs[i] - hs[i - 1]) / float(dk["ds"]))
		if miss > 0.15:
			short += 1
			worst = maxf(worst, miss)
	net.stats["decks_short"] = short
	net.stats["deck_short_m"] = worst
	net.stats["deck_grade"] = steep
	for c: Dictionary in net.chains:
		if c.has("lift") and c.has("hs"):
			var hs: PackedFloat32Array = c["hs"]
			for i in range(1, hs.size()):
				steep = maxf(steep, absf(hs[i] - hs[i - 1]) / float(c["ds"]))
	net.stats["approach_grade"] = steep
