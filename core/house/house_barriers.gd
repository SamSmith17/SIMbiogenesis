class_name HouseBarriers
extends RefCounted

## Fences and retaining walls round a house (F-057): things drawn as a PATH,
## not an outline. Pure data rules; HouseBarrierBuilder draws them, HouseSite
## turns a retaining wall into ground shaping.
##
## doc["barriers"] = [{id "b<n>", kind "fence" | "retwall", pts [[x, z], ...] (plan
## frame, house-local metres), curved (a smooth curve through the points), ...}]
##
##   fence:   style picket | privacy | rail | wire | iron, h_m, color, g [ground height
##            at each point, in the plan frame; none = the house's ground], gates
##            [{id "g<n>", at_m (its middle, along the path), w_m}]
##   retwall: material concrete | stone | wood, high "left" | "right" (the side of
##            the path the higher ground is on, walking it from its first point),
##            low_m (the lower ground, plan frame), h_m (how much higher the other
##            side is), cap_m (wall above the high ground), thick_m, fill_w / cut_w
##            (how far the ground is made level behind / before it), backfill
##            grass | gravel | soil | paving (the strip behind the wall)
##
## Heights are in the plan frame: 0 = the house's lower floor, the house's own
## ground = -floor step.

const KINDS := ["fence", "retwall"]
const FENCE_STYLES := ["picket", "privacy", "rail", "wire", "iron"]
const WALL_MATERIALS := ["concrete", "stone", "wood"]
const BACKFILLS := ["grass", "gravel", "soil", "paving"]
const COLORS := {"wood": Color(0.52, 0.37, 0.22), "white": Color(0.93, 0.93, 0.90),
	"dark": Color(0.20, 0.15, 0.11), "grey": Color(0.52, 0.51, 0.48), "green": Color(0.20, 0.30, 0.22),
	"black": Color(0.07, 0.07, 0.08)}
const FENCE_H := {"picket": 1.1, "privacy": 1.8, "rail": 1.2, "wire": 1.2, "iron": 1.5}
const FENCE_COLOR := {"picket": "white", "privacy": "wood", "rail": "wood", "wire": "grey", "iron": "black"}
const POST_STEP_M := 2.4
const GATE_W := 1.0
const GATE_W_MIN := 0.6
const GATE_W_MAX := 4.5
const MIN_LEN_M := 0.5
const CURVE_STEP_M := 0.35
const MAX_PTS := 64
const MAX_LEN_M := 400.0
## The ground is a 1.5 m height grid, so it cannot step at a wall: the low ground
## is carried this far BEHIND the wall and the slope up to the high ground lies
## under the backfill strip, which is drawn level with the high ground.
const STEP_BACK_M := 1.8
const WALL_RUN := 0.3
const BANK_RUN := 1.6
const WALL_FOOT_M := 0.4


static func list(doc: Dictionary) -> Array:
	var v: Variant = doc.get("barriers")
	return v if v is Array else []


static func has_any(doc: Dictionary) -> bool:
	return not list(doc).is_empty()


static func is_id(id: String) -> bool:
	return id.begins_with("b") and id.substr(1).is_valid_int()


static func find(doc: Dictionary, id: String) -> Dictionary:
	for o: Variant in list(doc):
		if o is Dictionary and str((o as Dictionary).get("id", "")) == id:
			return o
	return {}


static func pts_of(o: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q: Variant in o.get("pts", []):
		if q is Vector2:
			out.append(q)
		elif q is Array and (q as Array).size() >= 2:
			out.append(Vector2(float(q[0]), float(q[1])))
	return out


static func _pairs(pts: PackedVector2Array) -> Array:
	var out: Array = []
	for p in pts:
		out.append([snappedf(p.x, 0.001), snappedf(p.y, 0.001)])
	return out


static func _next(prefix: String, ids: Array) -> String:
	var n := 1
	while ids.has("%s%d" % [prefix, n]):
		n += 1
	return "%s%d" % [prefix, n]


## Points with neighbours nearer than 5 cm dropped.
static func tidy(pts: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		if out.is_empty() or out[out.size() - 1].distance_to(p) > 0.05:
			out.append(p)
	return out


static func length_of(pts: PackedVector2Array) -> float:
	var l := 0.0
	for i in range(1, pts.size()):
		l += pts[i - 1].distance_to(pts[i])
	return l


## Adds a fence or a retaining wall along `pts`. Returns its id, "" when the
## path is too short. opts: any key of the kind.
static func add(doc: Dictionary, kind: String, pts_in: PackedVector2Array, opts: Dictionary = {}) -> String:
	var pts := tidy(pts_in)
	if not KINDS.has(kind) or pts.size() < 2 or length_of(pts) < MIN_LEN_M:
		return ""
	if pts.size() > MAX_PTS:
		pts.resize(MAX_PTS)
	if not doc.get("barriers") is Array:
		doc["barriers"] = []
	var ids: Array = []
	for o: Variant in doc["barriers"]:
		ids.append(str((o as Dictionary).get("id", "")))
	var o := {"id": _next("b", ids), "kind": kind, "pts": _pairs(pts), "curved": false}
	if kind == "fence":
		o["style"] = "picket"
		o["gates"] = []
	else:
		o["material"] = "stone"
		o["high"] = "left"
		o["h_m"] = 1.0
		o["cap_m"] = 0.15
		o["thick_m"] = 0.3
		o["fill_w"] = 3.0
		o["cut_w"] = 3.0
		o["backfill"] = "grass"
	for k: String in opts:
		o[k] = opts[k]
	if kind == "fence":
		if not FENCE_STYLES.has(str(o["style"])):
			o["style"] = "picket"
		if not opts.has("h_m"):
			o["h_m"] = float(FENCE_H[str(o["style"])])
		if not opts.has("color"):
			o["color"] = str(FENCE_COLOR[str(o["style"])])
	(doc["barriers"] as Array).append(o)
	_clean(o)
	return str(o["id"])


static func _clean(o: Dictionary) -> void:
	if str(o.get("kind", "")) == "fence":
		o["h_m"] = clampf(float(o.get("h_m", 1.2)), 0.3, 3.5)
		var n := pts_of(o).size()
		if o.get("g") is Array and (o["g"] as Array).size() != n:
			o.erase("g")
		var ln := length_of(path_of(o))
		var keep: Array = []
		for g: Variant in o.get("gates", []):
			if not g is Dictionary:
				continue
			var gd: Dictionary = g
			gd["w_m"] = clampf(float(gd.get("w_m", GATE_W)), GATE_W_MIN, minf(GATE_W_MAX, maxf(ln - 0.3, GATE_W_MIN)))
			var hw := float(gd["w_m"]) * 0.5
			if ln < float(gd["w_m"]) + 0.2:
				continue
			gd["at_m"] = clampf(float(gd.get("at_m", ln * 0.5)), hw + 0.1, ln - hw - 0.1)
			keep.append(gd)
		o["gates"] = keep
	else:
		if not WALL_MATERIALS.has(str(o.get("material", ""))):
			o["material"] = "stone"
		o["high"] = "right" if str(o.get("high", "left")) == "right" else "left"
		o["h_m"] = clampf(float(o.get("h_m", 1.0)), 0.2, 6.0)
		o["cap_m"] = clampf(float(o.get("cap_m", 0.15)), 0.0, 1.5)
		o["thick_m"] = clampf(float(o.get("thick_m", 0.3)), 0.12, 1.2)
		o["fill_w"] = clampf(float(o.get("fill_w", 3.0)), 0.0, 20.0)
		o["cut_w"] = clampf(float(o.get("cut_w", 3.0)), 0.0, 20.0)
		if o.has("low_m"):
			o["low_m"] = clampf(float(o["low_m"]), -20.0, 20.0)


static func set_keys(doc: Dictionary, id: String, patch: Dictionary) -> bool:
	var o := find(doc, id)
	if o.is_empty():
		return false
	for k: String in patch:
		if patch[k] == null:
			o.erase(k)
		else:
			o[k] = patch[k]
	if patch.has("style") and str(o.get("kind", "")) == "fence":
		# a new style comes at its own usual height and colour
		if not patch.has("h_m"):
			o["h_m"] = float(FENCE_H.get(str(o["style"]), 1.2))
		if not patch.has("color"):
			o["color"] = str(FENCE_COLOR.get(str(o["style"]), "wood"))
	_clean(o)
	return true


static func remove(doc: Dictionary, id: String) -> bool:
	var arr := list(doc)
	for i in arr.size():
		if str((arr[i] as Dictionary).get("id", "")) == id:
			arr.remove_at(i)
			return true
	return false


static func move(doc: Dictionary, id: String, offset: Vector2) -> bool:
	var o := find(doc, id)
	if o.is_empty():
		return false
	var pts := pts_of(o)
	for i in pts.size():
		pts[i] += offset
	o["pts"] = _pairs(pts)
	return true


static func move_point(doc: Dictionary, id: String, i: int, to: Vector2) -> bool:
	var o := find(doc, id)
	var pts := pts_of(o)
	if o.is_empty() or i < 0 or i >= pts.size():
		return false
	for k in pts.size():
		if k != i and pts[k].distance_to(to) < 0.1:
			return false
	pts[i] = to
	o["pts"] = _pairs(pts)
	_clean(o)
	return true


## A new point on the path nearest `p`. Returns its index, -1 when it cannot.
static func insert_point(doc: Dictionary, id: String, p: Vector2) -> int:
	var o := find(doc, id)
	var pts := pts_of(o)
	if o.is_empty() or pts.size() < 2 or pts.size() >= MAX_PTS:
		return -1
	var best := -1
	var bd := INF
	var bq := p
	for i in range(1, pts.size()):
		var c := Geometry2D.get_closest_point_to_segment(p, pts[i - 1], pts[i])
		if p.distance_to(c) < bd:
			bd = p.distance_to(c)
			best = i
			bq = c
	if best < 0 or bq.distance_to(pts[best - 1]) < 0.1 or bq.distance_to(pts[best]) < 0.1:
		return -1
	pts.insert(best, bq)
	o["pts"] = _pairs(pts)
	if o.get("g") is Array:
		var g: Array = o["g"]
		g.insert(best, (float(g[best - 1]) + float(g[best])) * 0.5)
	_clean(o)
	return best


static func remove_point(doc: Dictionary, id: String, i: int) -> bool:
	var o := find(doc, id)
	var pts := pts_of(o)
	if o.is_empty() or pts.size() <= 2 or i < 0 or i >= pts.size():
		return false
	pts.remove_at(i)
	o["pts"] = _pairs(pts)
	if o.get("g") is Array:
		(o["g"] as Array).remove_at(i)
	_clean(o)
	return true


# --- the path -------------------------------------------------------------------------

## The drawn path: the points themselves, or a smooth curve through them.
static func path_of(o: Dictionary) -> PackedVector2Array:
	return path_u(o)["pts"]


## {pts, u}: the path and, for each of its points, where it is among the control
## points (2.25 = a quarter of the way from point 2 to point 3).
static func path_u(o: Dictionary) -> Dictionary:
	var pts := pts_of(o)
	var us := PackedFloat32Array()
	if not bool(o.get("curved", false)) or pts.size() < 3:
		for i in pts.size():
			us.append(float(i))
		return {"pts": pts, "u": us}
	var out := PackedVector2Array()
	var n := pts.size()
	for i in range(n - 1):
		var p0 := pts[maxi(i - 1, 0)]
		var p1 := pts[i]
		var p2 := pts[i + 1]
		var p3 := pts[mini(i + 2, n - 1)]
		var steps := clampi(ceili(p1.distance_to(p2) / CURVE_STEP_M), 2, 48)
		for k in range(steps):
			var t := float(k) / float(steps)
			out.append(_catmull(p0, p1, p2, p3, t))
			us.append(float(i) + t)
	out.append(pts[n - 1])
	us.append(float(n - 1))
	return {"pts": out, "u": us}


## Centripetal Catmull-Rom (no loops or overshoot at uneven spacing).
static func _catmull(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var t0 := 0.0
	var t1 := t0 + maxf(sqrt(p0.distance_to(p1)), 1e-4)
	var t2 := t1 + maxf(sqrt(p1.distance_to(p2)), 1e-4)
	var t3 := t2 + maxf(sqrt(p2.distance_to(p3)), 1e-4)
	var tt := lerpf(t1, t2, t)
	var a1 := p0.lerp(p1, (tt - t0) / (t1 - t0))
	var a2 := p1.lerp(p2, (tt - t1) / (t2 - t1))
	var a3 := p2.lerp(p3, (tt - t2) / (t3 - t2))
	var b1 := a1.lerp(a2, (tt - t0) / (t2 - t0))
	var b2 := a2.lerp(a3, (tt - t1) / (t3 - t1))
	return b1.lerp(b2, (tt - t1) / (t2 - t1))


## Where `s` metres along a path is: {p, dir, i (segment), t}.
static func at_length(path: PackedVector2Array, s: float) -> Dictionary:
	var acc := 0.0
	for i in range(1, path.size()):
		var l := path[i - 1].distance_to(path[i])
		if s <= acc + l or i == path.size() - 1:
			var t := clampf((s - acc) / maxf(l, 1e-6), 0.0, 1.0)
			return {"p": path[i - 1].lerp(path[i], t), "dir": (path[i] - path[i - 1]).normalized(), "i": i - 1, "t": t}
		acc += l
	return {"p": path[0] if not path.is_empty() else Vector2.ZERO, "dir": Vector2.RIGHT, "i": 0, "t": 0.0}


## How far along the path the point nearest `p` is: {s, d (its distance from p), p}.
static func nearest(path: PackedVector2Array, p: Vector2) -> Dictionary:
	var best := {"s": 0.0, "d": INF, "p": p}
	var acc := 0.0
	for i in range(1, path.size()):
		var c := Geometry2D.get_closest_point_to_segment(p, path[i - 1], path[i])
		var d := p.distance_to(c)
		if d < float(best["d"]):
			best = {"s": acc + path[i - 1].distance_to(c), "d": d, "p": c}
		acc += path[i - 1].distance_to(path[i])
	return best


## The side of a direction: +1 = left of it, as the plan is drawn (x right, z down
## the page, so "left" walking +x is -z).
static func left_of(dir: Vector2) -> Vector2:
	return Vector2(dir.y, -dir.x)


## The path moved `d` metres to its left (negative = right), corners mitred.
static func offset_path(path: PackedVector2Array, d: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := path.size()
	for i in n:
		var da := (path[i] - path[i - 1]).normalized() if i > 0 else (path[1] - path[0]).normalized()
		var db := (path[i + 1] - path[i]).normalized() if i < n - 1 else da
		var na := left_of(da)
		var nb := left_of(db)
		var m := na + nb
		if m.length() < 1e-4:
			m = na
		m = m.normalized()
		var k := 1.0 / maxf(m.dot(na), 0.35)
		out.append(path[i] + m * d * k)
	return out


## The strip between two offsets of the path, as a polygon.
static func strip(path: PackedVector2Array, d0: float, d1: float) -> PackedVector2Array:
	var a := offset_path(path, d0)
	var b := offset_path(path, d1)
	b.reverse()
	a.append_array(b)
	return a


# --- fences ---------------------------------------------------------------------------

static func fence_color(o: Dictionary) -> Color:
	return COLORS.get(str(o.get("color", "wood")), COLORS["wood"])


## The ground's height (plan frame) `u` control points along a fence.
static func ground_u(o: Dictionary, u: float, fs: float) -> float:
	var g: Variant = o.get("g")
	if not g is Array or (g as Array).is_empty():
		return -fs
	var arr: Array = g
	var i := clampi(floori(u), 0, arr.size() - 1)
	var j := mini(i + 1, arr.size() - 1)
	return lerpf(float(arr[i]), float(arr[j]), clampf(u - float(i), 0.0, 1.0))


static func add_gate(doc: Dictionary, id: String, at_m: float, w: float = GATE_W) -> String:
	var o := find(doc, id)
	if o.is_empty() or str(o.get("kind", "")) != "fence":
		return ""
	var ln := length_of(path_of(o))
	if ln < GATE_W_MIN + 0.3:
		return ""
	var gates: Array = o.get("gates", [])
	var ids: Array = []
	for g: Variant in gates:
		ids.append(str((g as Dictionary).get("id", "")))
	var gid := _next("g", ids)
	w = clampf(w, GATE_W_MIN, minf(GATE_W_MAX, ln - 0.3))
	at_m = clampf(at_m, w * 0.5 + 0.1, ln - w * 0.5 - 0.1)
	for g: Variant in gates:
		if absf(float((g as Dictionary)["at_m"]) - at_m) < (float((g as Dictionary)["w_m"]) + w) * 0.5 + 0.1:
			return ""
	gates.append({"id": gid, "at_m": snappedf(at_m, 0.01), "w_m": w})
	o["gates"] = gates
	return gid


static func find_gate(o: Dictionary, gid: String) -> Dictionary:
	for g: Variant in o.get("gates", []):
		if g is Dictionary and str((g as Dictionary).get("id", "")) == gid:
			return g
	return {}


static func set_gate(doc: Dictionary, id: String, gid: String, patch: Dictionary) -> bool:
	var o := find(doc, id)
	var g := find_gate(o, gid)
	if g.is_empty():
		return false
	for k: String in patch:
		g[k] = patch[k]
	_clean(o)
	return true


static func remove_gate(doc: Dictionary, id: String, gid: String) -> bool:
	var o := find(doc, id)
	var gates: Array = o.get("gates", [])
	for i in gates.size():
		if str((gates[i] as Dictionary).get("id", "")) == gid:
			gates.remove_at(i)
			return true
	return false


## What a fence is made of: {posts [{p, y}], spans [{a, b, ya, yb}], gates [{id, a, b,
## ya, yb}], h}. A post stands at each end, each corner, each side of a gate and no
## further apart than POST_STEP_M; a span is the run between two posts.
static func fence_parts(o: Dictionary, fs: float) -> Dictionary:
	var pu := path_u(o)
	var path: PackedVector2Array = pu["pts"]
	var us: PackedFloat32Array = pu["u"]
	var out := {"posts": [], "spans": [], "gates": [], "h": float(o.get("h_m", 1.2))}
	if path.size() < 2:
		return out
	var ln := length_of(path)
	# stations a post must stand at: [s, kind]
	var marks: Array = [0.0, ln]
	var curved := bool(o.get("curved", false)) and pts_of(o).size() >= 3
	if not curved:
		var acc := 0.0
		for i in range(1, path.size() - 1):
			acc += path[i - 1].distance_to(path[i])
			marks.append(acc)
	var gate_spans: Array = []
	for g: Variant in o.get("gates", []):
		var a := float((g as Dictionary)["at_m"]) - float((g as Dictionary)["w_m"]) * 0.5
		var b := float((g as Dictionary)["at_m"]) + float((g as Dictionary)["w_m"]) * 0.5
		gate_spans.append([a, b, str((g as Dictionary)["id"])])
		marks.append(a)
		marks.append(b)
	marks.sort()
	var stations: Array = []
	for i in marks.size():
		var s := float(marks[i])
		if not stations.is_empty() and s - float(stations[stations.size() - 1]) < 0.08:
			continue
		if not stations.is_empty():
			# no corner post inside a gate
			var prev := float(stations[stations.size() - 1])
			var in_gate := false
			for gs: Array in gate_spans:
				if prev >= float(gs[0]) - 1e-4 and s <= float(gs[1]) + 1e-4:
					in_gate = true
			var gap := s - prev
			var n := 1 if in_gate else maxi(ceili(gap / POST_STEP_M), 1)
			for k in range(1, n):
				stations.append(prev + gap * float(k) / float(n))
		stations.append(s)
	var acc_u: Array = _length_table(path, us)
	var pts3: Array = []
	for s: Variant in stations:
		var at := at_length(path, float(s))
		var u := _u_at(acc_u, path, us, float(s))
		pts3.append({"p": at["p"], "y": ground_u(o, u, fs), "s": float(s)})
		(out["posts"] as Array).append({"p": at["p"], "y": ground_u(o, u, fs)})
	for i in range(1, pts3.size()):
		var a: Dictionary = pts3[i - 1]
		var b: Dictionary = pts3[i]
		var mid := (float(a["s"]) + float(b["s"])) * 0.5
		var gid := ""
		for gs: Array in gate_spans:
			if mid > float(gs[0]) and mid < float(gs[1]):
				gid = str(gs[2])
		var rec := {"a": a["p"], "b": b["p"], "ya": float(a["y"]), "yb": float(b["y"])}
		if gid != "":
			rec["id"] = gid
			(out["gates"] as Array).append(rec)
		else:
			(out["spans"] as Array).append(rec)
	return out


static func _length_table(path: PackedVector2Array, _us: PackedFloat32Array) -> Array:
	var acc: Array = [0.0]
	for i in range(1, path.size()):
		acc.append(float(acc[i - 1]) + path[i - 1].distance_to(path[i]))
	return acc


static func _u_at(acc: Array, _path: PackedVector2Array, us: PackedFloat32Array, s: float) -> float:
	for i in range(1, acc.size()):
		if s <= float(acc[i]) or i == acc.size() - 1:
			var t := clampf((s - float(acc[i - 1])) / maxf(float(acc[i]) - float(acc[i - 1]), 1e-6), 0.0, 1.0)
			return lerpf(us[i - 1], us[i], t)
	return 0.0


# --- retaining walls -------------------------------------------------------------------

static func wall_low(o: Dictionary, fs: float) -> float:
	return float(o["low_m"]) if o.has("low_m") else -fs


static func wall_high(o: Dictionary, fs: float) -> float:
	return wall_low(o, fs) + float(o.get("h_m", 1.0))


## +1 when the high ground is on the path's left, -1 on its right.
static func wall_side(o: Dictionary) -> float:
	return -1.0 if str(o.get("high", "left")) == "right" else 1.0


## How wide the backfill strip behind the wall is drawn (see STEP_BACK_M).
static func backfill_w(o: Dictionary) -> float:
	return STEP_BACK_M + WALL_RUN * float(o.get("h_m", 1.0)) + 1.7


## The ground a wall asks for: [{poly, y, run}] in the plan frame (y from the
## lower floor). The low ground is carried under the wall and STEP_BACK_M behind
## it; the high ground starts there.
static func wall_pads(o: Dictionary, fs: float) -> Array:
	var path := _coarse(path_of(o))
	if path.size() < 2:
		return []
	var sg := wall_side(o)
	var th := float(o.get("thick_m", 0.3)) * 0.5
	var low := wall_low(o, fs)
	var high := wall_high(o, fs)
	var back := th + STEP_BACK_M
	var out: Array = []
	out.append({"poly": strip(path, sg * back, -sg * (th + float(o.get("cut_w", 3.0)))), "y": low, "run": WALL_RUN})
	out.append({"poly": strip(path, sg * back, sg * (back + maxf(float(o.get("fill_w", 3.0)), 0.6))), "y": high, "run": BANK_RUN})
	return out


## Every wall's pads, for HouseSite.
static func works(doc: Dictionary, fs: float) -> Array:
	var out: Array = []
	for o: Variant in list(doc):
		if o is Dictionary and str((o as Dictionary).get("kind", "")) == "retwall":
			out.append_array(wall_pads(o, fs))
	return out


## A path thinned to points about a metre apart (ground shaping needs no more).
static func _coarse(path: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in path.size():
		if i == 0 or i == path.size() - 1 or out[out.size() - 1].distance_to(path[i]) >= 1.0:
			out.append(path[i])
	if out.size() >= 3 and out[out.size() - 1].distance_to(out[out.size() - 2]) < 0.3:
		out.remove_at(out.size() - 2)
	return out


# --- the ground under them ----------------------------------------------------------------

## Reads the ground for one barrier. `ground` = Callable(Vector2 plan point) ->
## the ground's height in the plan frame (NAN = unknown). A fence takes a height
## at each of its points. A retaining wall (only when `place`) takes its levels
## from the ground at its middle (half its height cut, half filled) and its high
## side from which side is higher.
static func fit_ground(doc: Dictionary, id: String, ground: Callable, fs: float, place: bool = false) -> bool:
	var o := find(doc, id)
	if o.is_empty() or not ground.is_valid():
		return false
	var pts := pts_of(o)
	if str(o["kind"]) == "fence":
		var g: Array = []
		for p in pts:
			var y := float(ground.call(p))
			g.append(-fs if is_nan(y) else snappedf(y, 0.01))
		o["g"] = g
		return true
	if not place:
		return false
	var path := path_of(o)
	var mid := at_length(path, length_of(path) * 0.5)
	var gm := float(ground.call(mid["p"]))
	if is_nan(gm):
		return false
	var n := left_of(mid["dir"])
	var gl := float(ground.call((mid["p"] as Vector2) + n * 2.5))
	var gr := float(ground.call((mid["p"] as Vector2) - n * 2.5))
	if not is_nan(gl) and not is_nan(gr):
		o["high"] = "left" if gl >= gr else "right"
		if absf(gl - gr) > 0.4:
			o["h_m"] = clampf(snappedf(absf(gl - gr), 0.05), 0.3, 4.0)
	o["low_m"] = snappedf(gm - float(o.get("h_m", 1.0)) * 0.5, 0.01)
	_clean(o)
	return true


# --- picking ------------------------------------------------------------------------------

## What is under `p`: {id, part "point" | "gate" | "line", i, sid, s}; {} = nothing.
static func pick(doc: Dictionary, p: Vector2, tol: float = 0.15) -> Dictionary:
	var arr := list(doc)
	for k in range(arr.size() - 1, -1, -1):
		var o: Dictionary = arr[k]
		var pts := pts_of(o)
		for i in pts.size():
			if p.distance_to(pts[i]) <= tol:
				return {"id": str(o["id"]), "part": "point", "i": i}
	for k in range(arr.size() - 1, -1, -1):
		var o: Dictionary = arr[k]
		var nr := nearest(path_of(o), p)
		if float(nr["d"]) > tol:
			continue
		for g: Variant in o.get("gates", []):
			if absf(float(nr["s"]) - float((g as Dictionary)["at_m"])) <= float((g as Dictionary)["w_m"]) * 0.5:
				return {"id": str(o["id"]), "part": "gate", "sid": str((g as Dictionary)["id"]), "s": float(nr["s"])}
		return {"id": str(o["id"]), "part": "line", "s": float(nr["s"])}
	return {}


static func describe(o: Dictionary) -> String:
	var ln := length_of(path_of(o))
	if str(o.get("kind", "")) == "fence":
		return "%s fence, %.1f m" % [str(o.get("style", "picket")).capitalize(), ln]
	return "%s retaining wall, %.1f m long, %.2f m high" % [str(o.get("material", "stone")).capitalize(), ln, float(o.get("h_m", 1.0))]
