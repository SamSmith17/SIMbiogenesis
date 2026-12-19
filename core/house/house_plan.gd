class_name HousePlan
extends RefCounted

## One storey of a house as a WALL GRAPH (F-043). Pure, autoload-free.
##
## The plan is the truth and the 3D is generated from it, like every other
## designer here. Walls are segments between nodes; a wall drawn across or
## onto another splits it, so every T and X is a real node. Rooms are not
## stored: they are the enclosed faces of the graph, found again after every
## edit. A room's name and type live on a TAG (a point in the plan): the room
## that holds the tag wears it, so a room keeps its name when its walls move.
##
## Frame: house-local metres, Vector2(x, z), the same as BuildingFeatures
## footprints. Positive shoelace area = CCW, the rule BuildingBuilder uses.
## Walls are centre lines with a thickness; `outline` gives each wall's
## mitred band, `joint` the post where three or more walls meet, and a
## room's `net` its floor inside the wall faces, so bands, posts and floors
## tile the house with no gap or overlap (the selftest pins it).
##
## Shape (JSON-safe), storey v 2:
##   {v, seq, level_h, joist_m,
##    nodes: {id: [x, z]},
##    walls: {id: {a, b, t, h, ext?, fin?: {l, r}}},
##    openings: {id: {wall, at, w, h, sill, type, style, swing, flip}},
##    tags: [{id, name, type, at: [x, z], floor?, paint?, open?, ceiling?}],
##    (ceiling: {kind flat|vaulted|tray, depth, tray_h, beams}, see HouseVault)
##    fixtures: [...], voids: [{id, poly: [[x, z], ...]}],
##    zones: [{id, name, type, poly: [[x, z], ...], floor?}]}
## A ZONE is a space with no walls of its own: the kitchen end of an open-plan
## room, an office corner. Every room is a space; a zone is a space that is not
## a room. It takes a room's type (kitchen, dining, ...) and is a space people
## use and furniture goes in, exactly like a room of that type (HouseRooms).
## An opening's `at` is its centre in metres from node `a` along the wall.
## Fixtures are Phase 7 and only survive edits here.
##
## Not here: curved walls.

const VERSION := 2
const SNAP_M := 0.05          ## an end this close to a node or wall lands on it
const EPS := 0.0005           ## same point / on the line
const MIN_ROOM_M2 := 0.25     ## smaller faces are slivers, not rooms
const MITER_LIMIT := 4.0      ## a corner never reaches past this many thicknesses
const EXT_T := 0.2            ## exterior wall (from a footprint)
const INT_T := 0.12           ## interior partition
const WALL_H := 2.7
const LEVEL_H := 2.7          ## floor to floor (BuildingBuilder.STOREY_M)
const JOIST_M := 0.25         ## floor build-up
const JAMB_M := 0.1           ## an opening keeps this far from a joint face
const MIN_OPENING_M := 0.3    ## narrower than this does not fit a wall

static func empty() -> Dictionary:
	return {"v": VERSION, "seq": 0, "nodes": {}, "walls": {}, "openings": {},
		"tags": [], "fixtures": [], "voids": [], "zones": [], "level_h": LEVEL_H, "joist_m": JOIST_M}


## The OSM footprint (or any outline) as the outer walls. An OSM footprint is
## the OUTSIDE face of the wall, so face "outer" puts the centre lines t/2 in
## and `outer_poly` gives the footprint back; "centre" puts them on it.
static func from_footprint(poly: PackedVector2Array, t: float = EXT_T, face: String = "outer") -> Dictionary:
	var plan := empty()
	var n := poly.size()
	if n >= 2 and poly[0].distance_to(poly[n - 1]) < EPS:
		n -= 1
	var pts := PackedVector2Array()
	for i in n:
		pts.append(poly[i])
	if face == "outer":
		pts = _inset_loop(pts, t * 0.5)
	for i in n:
		add_wall(plan, pts[i], pts[(i + 1) % n], {"t": t, "ext": true})
	return plan


## A loop moved in by `h` (mitred). Any winding in, CCW out.
static func _inset_loop(pts: PackedVector2Array, h: float) -> PackedVector2Array:
	var p := pts.duplicate()
	if _signed_area(p) < 0.0:
		p.reverse()
	var n := p.size()
	var lines: Array = []
	for i in n:
		var d := (p[(i + 1) % n] - p[i]).normalized()
		lines.append([p[i] + Vector2(-d.y, d.x) * h, d])
	var out := PackedVector2Array()
	for i in n:
		var l0: Array = lines[(i - 1 + n) % n]
		var l1: Array = lines[i]
		var hit: Variant = _line_hit(l0[0], l0[1], l1[0], l1[1])
		if hit != null and (hit as Vector2).distance_to(p[i]) <= MITER_LIMIT * h * 2.0:
			out.append(hit)
		else:
			out.append(l1[0])
	return out


## Fills every key a storey needs and drops what points at nothing: a wall
## on a missing node, an opening on a missing wall, a tag with no position.
## The spike's v 1 shape (no openings, no tag ids) loads through here.
static func normalize(plan: Dictionary) -> Dictionary:
	plan["v"] = VERSION
	for k: String in ["nodes", "walls", "openings"]:
		if not plan.get(k) is Dictionary:
			plan[k] = {}
	for k: String in ["tags", "fixtures", "voids", "zones"]:
		if not plan.get(k) is Array:
			plan[k] = []
	plan["level_h"] = float(plan.get("level_h", LEVEL_H))
	plan["joist_m"] = float(plan.get("joist_m", JOIST_M))
	var nodes: Dictionary = plan["nodes"]
	var walls: Dictionary = plan["walls"]
	for wid: String in walls.keys():
		var w: Dictionary = walls[wid]
		if not nodes.has(str(w.get("a", ""))) or not nodes.has(str(w.get("b", ""))) \
				or str(w["a"]) == str(w["b"]):
			walls.erase(wid)
			continue
		w["t"] = float(w.get("t", INT_T))
		w["h"] = float(w.get("h", WALL_H))
	var ops: Dictionary = plan["openings"]
	for oid: String in ops.keys():
		var o: Variant = ops[oid]
		if not o is Dictionary or not walls.has(str((o as Dictionary).get("wall", ""))):
			ops.erase(oid)
			continue
		ops[oid] = _opening_filled(o)
	var seq := int(plan.get("seq", 0))
	for k: String in ["nodes", "walls", "openings"]:
		for id: String in (plan[k] as Dictionary):
			seq = maxi(seq, int(id.substr(1)))
	var tags: Array = []
	for t_v: Variant in plan["tags"]:
		if not t_v is Dictionary or not (t_v as Dictionary).get("at") is Array:
			continue
		var tg: Dictionary = t_v
		if str(tg.get("id", "")) == "":
			seq += 1
			tg["id"] = "t%d" % seq
		else:
			seq = maxi(seq, int(str(tg["id"]).substr(1)))
		tg["name"] = str(tg.get("name", ""))
		tg["type"] = str(tg.get("type", ""))
		tags.append(tg)
	plan["tags"] = tags
	var voids: Array = []
	for v_v: Variant in plan["voids"]:
		if not v_v is Dictionary or not (v_v as Dictionary).get("poly") is Array \
				or ((v_v as Dictionary)["poly"] as Array).size() < 3:
			continue
		var vd: Dictionary = v_v
		if str(vd.get("id", "")) == "":
			seq += 1
			vd["id"] = "v%d" % seq
		else:
			seq = maxi(seq, int(str(vd["id"]).substr(1)))
		voids.append(vd)
	plan["voids"] = voids
	var zl: Array = []
	for z_v: Variant in plan["zones"]:
		if not z_v is Dictionary or not (z_v as Dictionary).get("poly") is Array \
				or ((z_v as Dictionary)["poly"] as Array).size() < 3:
			continue
		var zd: Dictionary = z_v
		if str(zd.get("id", "")) == "":
			seq += 1
			zd["id"] = "z%d" % seq
		else:
			seq = maxi(seq, int(str(zd["id"]).substr(1)))
		zd["name"] = str(zd.get("name", ""))
		zd["type"] = str(zd.get("type", ""))
		zl.append(zd)
	plan["zones"] = zl
	var fixtures: Array = []
	for f_v: Variant in plan["fixtures"]:
		if f_v is Dictionary:
			var fx: Dictionary = f_v
			if fx.has("wall") and not walls.has(str(fx["wall"])):
				continue
			if str(fx.get("id", "")) == "":
				seq += 1
				fx["id"] = "f%d" % seq
			else:
				seq = maxi(seq, int(str(fx["id"]).substr(1)))
			fixtures.append(fx)
	plan["fixtures"] = fixtures
	plan["seq"] = seq
	return plan


# --- nodes and walls -------------------------------------------------------

static func pos(plan: Dictionary, nid: String) -> Vector2:
	var a: Array = plan["nodes"][nid]
	return Vector2(float(a[0]), float(a[1]))


static func _new_id(plan: Dictionary, prefix: String) -> String:
	plan["seq"] = int(plan["seq"]) + 1
	return "%s%d" % [prefix, int(plan["seq"])]


static func _node_at(plan: Dictionary, p: Vector2, tol: float) -> String:
	var best := ""
	var best_d := tol
	for nid: String in plan["nodes"]:
		var d := pos(plan, nid).distance_to(p)
		if d <= best_d:
			best_d = d
			best = nid
	return best


static func _add_node(plan: Dictionary, p: Vector2) -> String:
	var nid := _new_id(plan, "n")
	plan["nodes"][nid] = [p.x, p.y]
	return nid


static func walls_at(plan: Dictionary, nid: String) -> Array:
	var out: Array = []
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		if str(w["a"]) == nid or str(w["b"]) == nid:
			out.append(wid)
	out.sort()
	return out


static func other_end(w: Dictionary, nid: String) -> String:
	return str(w["b"]) if str(w["a"]) == nid else str(w["a"])


## Centre-line length of a wall.
static func wall_len(plan: Dictionary, wid: String) -> float:
	var w: Dictionary = plan["walls"][wid]
	return pos(plan, str(w["a"])).distance_to(pos(plan, str(w["b"])))


## Length of one face of a wall between the mitres: side "l" is the left
## face walking a to b, "r" the right. Inside-face dimension labels use it.
static func face_len(plan: Dictionary, wid: String, side: String) -> float:
	var w: Dictionary = plan["walls"][wid]
	var ea := _end_corners(plan, wid, str(w["a"]))
	var eb := _end_corners(plan, wid, str(w["b"]))
	if side == "l":
		return (ea[0] as Vector2).distance_to(eb[1])
	return (ea[1] as Vector2).distance_to(eb[0])


static func _make_wall(plan: Dictionary, a: String, b: String, like: Dictionary) -> String:
	var wid := _new_id(plan, "w")
	var wall := {"a": a, "b": b,
		"t": float(like.get("t", INT_T)), "h": float(like.get("h", WALL_H))}
	if bool(like.get("ext", false)):
		wall["ext"] = true
	if like.get("fin") is Dictionary:
		wall["fin"] = (like["fin"] as Dictionary).duplicate(true)
	plan["walls"][wid] = wall
	return wid


## Splits wall `wid` at `p` (assumed on it). Returns the new node. Openings
## beyond the cut move to the new wall; one that straddles it stays on the
## longer piece, clamped (`check` reports it).
static func _split_wall(plan: Dictionary, wid: String, p: Vector2) -> String:
	var w: Dictionary = plan["walls"][wid]
	var total := wall_len(plan, wid)
	var d := pos(plan, str(w["a"])).distance_to(p)
	var on_wall := openings_on(plan, wid)
	var nid := _add_node(plan, p)
	var b := str(w["b"])
	w["b"] = nid
	var nw := _make_wall(plan, nid, b, w)
	var rest := total - d
	for oid: String in on_wall:
		var o: Dictionary = plan["openings"][oid]
		var at := float(o["at"])
		var ow := float(o["w"])
		if at + ow * 0.5 <= d + 1e-9:
			continue
		if at - ow * 0.5 >= d - 1e-9:
			o["wall"] = nw
			o["at"] = at - d
		elif d >= rest:
			o["at"] = _clamp_centre(at, ow, d)
		else:
			o["wall"] = nw
			o["at"] = _clamp_centre(at - d, ow, rest)
	for fx: Dictionary in fixtures_on(plan, wid):
		if float(fx.get("at", 0.0)) >= d:
			fx["wall"] = nw
			fx["at"] = float(fx["at"]) - d
	return nid


## A fixture's face side turns round when its wall is walked the other way.
static func _flip_side(fx: Dictionary) -> void:
	if fx.has("side"):
		fx["side"] = "r" if str(fx["side"]) == "l" else "l"


## The fixtures standing on wall `wid`.
static func fixtures_on(plan: Dictionary, wid: String) -> Array:
	var out: Array = []
	for fx_v: Variant in plan["fixtures"]:
		if fx_v is Dictionary and str((fx_v as Dictionary).get("wall", "")) == wid:
			out.append(fx_v)
	return out


static func _clamp_centre(at: float, w: float, piece_len: float) -> float:
	if piece_len < w:
		return piece_len * 0.5
	return clampf(at, w * 0.5, piece_len - w * 0.5)


static func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	return p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))


## The node an end lands on: an existing node, else a point on a wall
## (splitting it), else a new node.
static func _resolve_end(plan: Dictionary, p: Vector2) -> String:
	var nid := _node_at(plan, p, SNAP_M)
	if nid != "":
		return nid
	var best := ""
	var best_d := SNAP_M
	var best_q := p
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		var a := pos(plan, str(w["a"]))
		var b := pos(plan, str(w["b"]))
		var q := Geometry2D.get_closest_point_to_segment(p, a, b)
		var d := q.distance_to(p)
		if d <= best_d:
			best_d = d
			best = wid
			best_q = q
	if best != "":
		return _split_wall(plan, best, best_q)
	return _add_node(plan, p)


## Draws a wall from p to q. It snaps its ends, splits every wall it crosses
## or touches, and never doubles a wall already there. Returns the new walls.
static func add_wall(plan: Dictionary, p: Vector2, q: Vector2, opts: Dictionary = {}) -> Array:
	var made: Array = []
	if p.distance_to(q) < SNAP_M:
		return made
	var na := _resolve_end(plan, p)
	var nb := _resolve_end(plan, q)
	if na == nb:
		return made
	var a := pos(plan, na)
	var b := pos(plan, nb)
	var ab := b - a
	var len2 := ab.length_squared()
	# Cut points along a→b: [t, node id].
	var cuts: Array = [[0.0, na], [1.0, nb]]
	for wid: String in (plan["walls"] as Dictionary).keys():
		var w: Dictionary = plan["walls"][wid]
		var wa := str(w["a"])
		var wb := str(w["b"])
		var pa := pos(plan, wa)
		var pb := pos(plan, wb)
		var touched := false
		for nid: String in [wa, wb]:
			if nid == na or nid == nb:
				continue
			var np := pos(plan, nid)
			if _seg_dist(np, a, b) < EPS:
				cuts.append([(np - a).dot(ab) / len2, nid])
				touched = true
		if touched or wa == na or wa == nb or wb == na or wb == nb:
			continue
		var hit: Variant = Geometry2D.segment_intersects_segment(a, b, pa, pb)
		if hit == null:
			continue
		var hp: Vector2 = hit
		var t := (hp - a).dot(ab) / len2
		if t <= EPS or t >= 1.0 - EPS:
			continue
		cuts.append([t, _split_wall(plan, wid, hp)])
	cuts.sort_custom(func(x: Array, y: Array) -> bool: return float(x[0]) < float(y[0]))
	var prev := ""
	for c: Array in cuts:
		var nid := str(c[1])
		if prev != "" and nid != prev and not _covered(plan, pos(plan, prev), pos(plan, nid)):
			made.append(_make_wall(plan, prev, nid, opts))
		prev = nid
	return made


## True when a wall already runs over the middle of p..q.
static func _covered(plan: Dictionary, p: Vector2, q: Vector2) -> bool:
	var m := (p + q) * 0.5
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		if _seg_dist(m, pos(plan, str(w["a"])), pos(plan, str(w["b"]))) < EPS:
			return true
	return false


## Removes a wall, drops nodes left alone and joins two walls left in line.
## Returns the openings (and fixtures' ids stay with the list) it dropped.
static func remove_wall(plan: Dictionary, wid: String) -> Array:
	var dropped: Array = []
	if not (plan["walls"] as Dictionary).has(wid):
		return dropped
	var w: Dictionary = plan["walls"][wid]
	_drop_wall(plan, wid, dropped)
	for nid: String in [str(w["a"]), str(w["b"])]:
		_heal(plan, nid)
	return dropped


## Erases a wall with its openings and the fixtures bound to it.
static func _drop_wall(plan: Dictionary, wid: String, dropped: Array) -> void:
	for oid: String in openings_on(plan, wid):
		(plan["openings"] as Dictionary).erase(oid)
		dropped.append(oid)
	var keep: Array = []
	for fx: Variant in plan["fixtures"]:
		if fx is Dictionary and str((fx as Dictionary).get("wall", "")) == wid:
			continue
		keep.append(fx)
	plan["fixtures"] = keep
	(plan["walls"] as Dictionary).erase(wid)


static func _fin_of(w: Dictionary, flipped: bool) -> Dictionary:
	var f: Dictionary = w.get("fin", {}) if w.get("fin") is Dictionary else {}
	if flipped:
		return {"l": f.get("r"), "r": f.get("l")} if not f.is_empty() else {}
	return f


static func _heal(plan: Dictionary, nid: String) -> void:
	if not (plan["nodes"] as Dictionary).has(nid):
		return
	var ws := walls_at(plan, nid)
	if ws.is_empty():
		(plan["nodes"] as Dictionary).erase(nid)
		return
	if ws.size() != 2:
		return
	var w1: Dictionary = plan["walls"][ws[0]]
	var w2: Dictionary = plan["walls"][ws[1]]
	if absf(float(w1["t"]) - float(w2["t"])) > EPS or absf(float(w1["h"]) - float(w2["h"])) > EPS:
		return
	if bool(w1.get("ext", false)) != bool(w2.get("ext", false)):
		return
	var p := pos(plan, nid)
	var o1 := other_end(w1, nid)
	var o2 := other_end(w2, nid)
	var d1 := (pos(plan, o1) - p).normalized()
	var d2 := (pos(plan, o2) - p).normalized()
	if d1.dot(d2) > -1.0 + 1e-6:
		return
	# The merged wall runs o1 to o2. w1 is flipped when it ran nid to o1.
	var flip1 := str(w1["a"]) == nid
	var flip2 := str(w2["b"]) == nid
	var fin1 := _fin_of(w1, flip1)
	var fin2 := _fin_of(w2, flip2)
	if fin1 != fin2:
		return
	var len1 := wall_len(plan, ws[0])
	var len2 := wall_len(plan, ws[1])
	for oid: String in openings_on(plan, ws[0]):
		var o: Dictionary = plan["openings"][oid]
		if flip1:
			o["at"] = len1 - float(o["at"])
	for oid: String in openings_on(plan, ws[1]):
		var o: Dictionary = plan["openings"][oid]
		o["wall"] = ws[0]
		o["at"] = len1 + ((len2 - float(o["at"])) if flip2 else float(o["at"]))
	for fx: Dictionary in fixtures_on(plan, ws[0]):
		if flip1:
			fx["at"] = len1 - float(fx["at"])
			_flip_side(fx)
	for fx: Dictionary in fixtures_on(plan, ws[1]):
		fx["wall"] = ws[0]
		fx["at"] = len1 + ((len2 - float(fx["at"])) if flip2 else float(fx["at"]))
		if flip2:
			_flip_side(fx)
	w1["a"] = o1
	w1["b"] = o2
	if fin1.is_empty():
		w1.erase("fin")
	else:
		w1["fin"] = fin1.duplicate(true)
	(plan["walls"] as Dictionary).erase(ws[1])
	(plan["nodes"] as Dictionary).erase(nid)


## Moves a node. With `do_settle` the graph is re-intersected afterwards
## (see `settle`); returns the opening ids that could not be kept.
static func move_node(plan: Dictionary, nid: String, p: Vector2, do_settle: bool = true) -> Array:
	if not (plan["nodes"] as Dictionary).has(nid):
		return []
	plan["nodes"][nid] = [p.x, p.y]
	return settle(plan, nid) if do_settle else []


## Puts the graph right after node `nid` was moved: it merges into a node it
## now sits on, splits the wall it landed on, splits every wall its walls
## cross or touch, joins what is left in line and drops walls under 5 cm.
## Returns the dropped opening ids.
static func settle(plan: Dictionary, nid: String) -> Array:
	var dropped: Array = []
	if not (plan["nodes"] as Dictionary).has(nid):
		return dropped
	var cur := nid
	var p := pos(plan, cur)
	var near := ""
	var near_d := SNAP_M
	for other: String in plan["nodes"]:
		if other == cur:
			continue
		var d := pos(plan, other).distance_to(p)
		if d <= near_d:
			near_d = d
			near = other
	if near != "":
		_merge_nodes(plan, cur, near, dropped)
		cur = near
	else:
		var mine := walls_at(plan, cur)
		var hit_w := ""
		var hit_d := SNAP_M
		var hit_q := p
		for wid: String in plan["walls"]:
			if mine.has(wid):
				continue
			var w: Dictionary = plan["walls"][wid]
			var q := Geometry2D.get_closest_point_to_segment(p,
				pos(plan, str(w["a"])), pos(plan, str(w["b"])))
			if q.distance_to(p) <= hit_d:
				hit_d = q.distance_to(p)
				hit_w = wid
				hit_q = q
		if hit_w != "":
			var split := _split_wall(plan, hit_w, hit_q)
			_merge_nodes(plan, cur, split, dropped)
			cur = split
	# Every wall at the node, and the pieces its splits make, against the rest.
	var work: Array = walls_at(plan, cur)
	var i := 0
	var guard := 0
	while i < work.size() and guard < 256:
		guard += 1
		var wid := str(work[i])
		if not (plan["walls"] as Dictionary).has(wid):
			i += 1
			continue
		var hit := _find_crossing(plan, wid)
		if hit.is_empty():
			i += 1
			continue
		var at: Vector2 = hit["p"]
		var joined := ""
		match str(hit["kind"]):
			"touch_w":
				joined = _split_wall(plan, wid, at)
				_merge_nodes(plan, joined, str(hit["node"]), dropped)
				joined = str(hit["node"])
			"touch_v":
				joined = _split_wall(plan, str(hit["v"]), at)
				_merge_nodes(plan, joined, str(hit["node"]), dropped)
				joined = str(hit["node"])
			_:
				var n1 := _split_wall(plan, wid, at)
				var n2 := _split_wall(plan, str(hit["v"]), at)
				_merge_nodes(plan, n2, n1, dropped)
				joined = n1
		for nw: String in walls_at(plan, joined):
			if not work.has(nw):
				work.append(nw)
	for wid: String in (plan["walls"] as Dictionary).keys():
		if (plan["walls"] as Dictionary).has(wid) and wall_len(plan, wid) < SNAP_M:
			var w: Dictionary = plan["walls"][wid]
			if (plan["nodes"] as Dictionary).has(str(w["a"])) and (plan["nodes"] as Dictionary).has(str(w["b"])):
				_merge_nodes(plan, str(w["b"]), str(w["a"]), dropped)
	for node_id: String in (plan["nodes"] as Dictionary).keys():
		_heal(plan, node_id)
	return dropped


## Merges node `from` into `into`: walls follow, a wall left with one node or
## doubled over another goes (a doubled wall's openings move to the kept one
## where they fit).
static func _merge_nodes(plan: Dictionary, from: String, into: String, dropped: Array) -> void:
	if from == into or not (plan["nodes"] as Dictionary).has(from):
		return
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		if str(w["a"]) == from:
			w["a"] = into
		if str(w["b"]) == from:
			w["b"] = into
	var seen := {}
	var ids: Array = (plan["walls"] as Dictionary).keys()
	ids.sort()
	for wid: String in ids:
		var w: Dictionary = plan["walls"][wid]
		var a := str(w["a"])
		var b := str(w["b"])
		if a == b:
			_drop_wall(plan, wid, dropped)
			continue
		var key := "%s|%s" % [a, b] if a < b else "%s|%s" % [b, a]
		if not seen.has(key):
			seen[key] = wid
			continue
		var keep_id := str(seen[key])
		var keep: Dictionary = plan["walls"][keep_id]
		var same_way := str(keep["a"]) == a
		var klen := wall_len(plan, keep_id)
		for oid: String in openings_on(plan, wid):
			var o: Dictionary = plan["openings"][oid]
			var at := float(o["at"]) if same_way else klen - float(o["at"])
			o["wall"] = keep_id
			o["at"] = _clamp_centre(at, float(o["w"]), klen)
			if _opening_clash(plan, oid):
				(plan["openings"] as Dictionary).erase(oid)
				dropped.append(oid)
		for fx: Dictionary in fixtures_on(plan, wid):
			var fat := float(fx.get("at", 0.0))
			fx["wall"] = keep_id
			fx["at"] = clampf(fat if same_way else klen - fat, 0.05, maxf(klen - 0.05, 0.05))
			if not same_way:
				_flip_side(fx)
		_drop_wall(plan, wid, dropped)
	(plan["nodes"] as Dictionary).erase(from)


## A wall of `wid` that crosses or touches another wall without a shared
## node: {kind: cross | touch_w | touch_v, p, v, node}, or {}.
static func _find_crossing(plan: Dictionary, wid: String) -> Dictionary:
	var w: Dictionary = plan["walls"][wid]
	var na := str(w["a"])
	var nb := str(w["b"])
	var a := pos(plan, na)
	var b := pos(plan, nb)
	var ids: Array = (plan["walls"] as Dictionary).keys()
	ids.sort()
	for vid: String in ids:
		if vid == wid:
			continue
		var v: Dictionary = plan["walls"][vid]
		var va := str(v["a"])
		var vb := str(v["b"])
		if va == na or va == nb or vb == na or vb == nb:
			continue
		var pva := pos(plan, va)
		var pvb := pos(plan, vb)
		for vn: String in [va, vb]:
			var c := pos(plan, vn)
			if _seg_dist(c, a, b) < EPS and c.distance_to(a) > EPS and c.distance_to(b) > EPS:
				return {"kind": "touch_w", "p": c, "v": vid, "node": vn}
		for wn: String in [na, nb]:
			var c2 := pos(plan, wn)
			if _seg_dist(c2, pva, pvb) < EPS and c2.distance_to(pva) > EPS and c2.distance_to(pvb) > EPS:
				return {"kind": "touch_v", "p": c2, "v": vid, "node": wn}
		var hit: Variant = Geometry2D.segment_intersects_segment(a, b, pva, pvb)
		if hit != null:
			var hp: Vector2 = hit
			if hp.distance_to(a) > EPS and hp.distance_to(b) > EPS \
					and hp.distance_to(pva) > EPS and hp.distance_to(pvb) > EPS:
				return {"kind": "cross", "p": hp, "v": vid, "node": ""}
	return {}


## Wall pairs that cross or touch with no shared node (should be none: a
## sanity check for plans that did not come through add_wall / settle).
static func unsplit_pairs(plan: Dictionary) -> Array:
	var out: Array = []
	var ids: Array = (plan["walls"] as Dictionary).keys()
	ids.sort()
	for i in ids.size():
		var hit := _find_crossing(plan, str(ids[i]))
		if hit.is_empty():
			continue
		var pair := [str(ids[i]), str(hit["v"])]
		pair.sort()
		var dup := false
		for q: Array in out:
			if q == pair:
				dup = true
		if not dup:
			out.append(pair)
	return out


# --- openings --------------------------------------------------------------

## A garage door in the house's own wall (a door opening styled "garage"): a standard
## 9 x 7 ft sectional unless the player typed another width.
const GARAGE_DOOR_W := 2.74
const GARAGE_DOOR_H := 2.13


static func _opening_defaults(typ: String) -> Dictionary:
	match typ:
		"window":
			return {"type": "window", "w": 1.2, "h": 1.2, "sill": 0.9, "style": "double_hung",
				"swing": "", "flip": false}
		"opening":
			return {"type": "opening", "w": 1.2, "h": 2.1, "sill": 0.0, "style": "",
				"swing": "", "flip": false}
		"fireplace":
			return HouseFireplace.defaults()
	return {"type": "door", "w": 0.9, "h": 2.1, "sill": 0.0, "style": "single",
		"swing": "l", "flip": false}


static func _opening_filled(o: Dictionary) -> Dictionary:
	var d := _opening_defaults(str(o.get("type", "door")))
	for k: String in d:
		if not o.has(k):
			o[k] = d[k]
	o["wall"] = str(o["wall"])
	o["at"] = float(o.get("at", 0.0))
	for k: String in ["w", "h", "sill"]:
		o[k] = float(o[k])
	o["flip"] = bool(o["flip"])
	if str(o["type"]) == "fireplace":
		HouseFireplace.fill(o)
	return o


## Openings on a wall, in order along it.
static func openings_on(plan: Dictionary, wid: String) -> Array:
	var out: Array = []
	for oid: String in plan["openings"]:
		if str(plan["openings"][oid]["wall"]) == wid:
			out.append(oid)
	out.sort_custom(func(x: String, y: String) -> bool:
		var ax := float(plan["openings"][x]["at"])
		var ay := float(plan["openings"][y]["at"])
		return ax < ay or (is_equal_approx(ax, ay) and x < y))
	return out


## How far in from a wall's end (centre line) the next joint's face is.
static func _end_inset(plan: Dictionary, wid: String, nid: String) -> float:
	var m := 0.0
	for other: String in walls_at(plan, nid):
		if other != wid:
			m = maxf(m, float(plan["walls"][other]["t"]) * 0.5)
	return m


## The range an opening of width w may have its centre in on a wall:
## [lo, hi], or [] when it does not fit.
static func opening_range(plan: Dictionary, wid: String, w: float) -> Array:
	var wall: Dictionary = plan["walls"][wid]
	var lo := _end_inset(plan, wid, str(wall["a"])) + JAMB_M + w * 0.5
	var hi := wall_len(plan, wid) - _end_inset(plan, wid, str(wall["b"])) - JAMB_M - w * 0.5
	if hi < lo - 1e-9:
		return []
	return [lo, maxf(lo, hi)]


static func _opening_clash(plan: Dictionary, oid: String) -> bool:
	var o: Dictionary = plan["openings"][oid]
	for other: String in openings_on(plan, str(o["wall"])):
		if other == oid:
			continue
		var q: Dictionary = plan["openings"][other]
		if absf(float(q["at"]) - float(o["at"])) < (float(q["w"]) + float(o["w"])) * 0.5 - 1e-6:
			return true
	return false


## Puts a door, window or opening on a wall. `at` is the centre, metres from
## node a; it is clamped to keep the jamb from the joint faces. A wall too
## short narrows it; none fits, or it would overlap another, returns "".
## opts: type (door | window | opening | fireplace), style, h, sill, swing, flip, and a
## fireplace's own keys (HouseFireplace).
static func add_opening(plan: Dictionary, wid: String, at: float, w: float = 0.0,
		opts: Dictionary = {}) -> String:
	if not (plan["walls"] as Dictionary).has(wid):
		return ""
	var o := _opening_defaults(str(opts.get("type", "door")))
	for k: String in opts:
		if o.has(k):
			o[k] = opts[k]
	if w > 0.0:
		o["w"] = w
	elif str(o.get("style", "")) == "garage" and str(o["type"]) == "door":
		o["w"] = GARAGE_DOOR_W
		if not opts.has("h"):
			o["h"] = GARAGE_DOOR_H
	var wall: Dictionary = plan["walls"][wid]
	var avail := wall_len(plan, wid) - _end_inset(plan, wid, str(wall["a"])) \
		- _end_inset(plan, wid, str(wall["b"])) - 2.0 * JAMB_M
	if avail < MIN_OPENING_M:
		return ""
	o["w"] = minf(float(o["w"]), avail)
	var r := opening_range(plan, wid, float(o["w"]))
	o["wall"] = wid
	o["at"] = clampf(at, float(r[0]), float(r[1]))
	var oid := _new_id(plan, "o")
	plan["openings"][oid] = _opening_filled(o)
	if _opening_clash(plan, oid):
		(plan["openings"] as Dictionary).erase(oid)
		return ""
	return oid


## Slides an opening along its wall, or onto another one. False when it
## would not fit or would overlap (nothing changes then).
static func move_opening(plan: Dictionary, oid: String, at: float, wid: String = "") -> bool:
	if not (plan["openings"] as Dictionary).has(oid):
		return false
	var o: Dictionary = plan["openings"][oid]
	var to_wall := wid if wid != "" else str(o["wall"])
	if not (plan["walls"] as Dictionary).has(to_wall):
		return false
	var r := opening_range(plan, to_wall, float(o["w"]))
	if r.is_empty():
		return false
	var old_wall := str(o["wall"])
	var old_at := float(o["at"])
	o["wall"] = to_wall
	o["at"] = clampf(at, float(r[0]), float(r[1]))
	if _opening_clash(plan, oid):
		o["wall"] = old_wall
		o["at"] = old_at
		return false
	return true


static func remove_opening(plan: Dictionary, oid: String) -> bool:
	return (plan["openings"] as Dictionary).erase(oid)


## Where an opening's centre is on the plan.
static func opening_pos(plan: Dictionary, oid: String) -> Vector2:
	var o: Dictionary = plan["openings"][oid]
	var w: Dictionary = plan["walls"][str(o["wall"])]
	var a := pos(plan, str(w["a"]))
	var b := pos(plan, str(w["b"]))
	return a + (b - a).normalized() * float(o["at"])


## The slice of its wall's band an opening takes out, a rectangle (CCW).
static func opening_box(plan: Dictionary, oid: String) -> PackedVector2Array:
	var o: Dictionary = plan["openings"][oid]
	var w: Dictionary = plan["walls"][str(o["wall"])]
	var a := pos(plan, str(w["a"]))
	var d := (pos(plan, str(w["b"])) - a).normalized()
	var n := Vector2(-d.y, d.x) * (float(w["t"]) * 0.5)
	var s0 := a + d * (float(o["at"]) - float(o["w"]) * 0.5)
	var s1 := a + d * (float(o["at"]) + float(o["w"]) * 0.5)
	return PackedVector2Array([s0 - n, s1 - n, s1 + n, s0 + n])

# --- joins -----------------------------------------------------------------

## What kind of joint a node is: end, line, L, T, X, or star.
static func join_kind(plan: Dictionary, nid: String) -> String:
	var ws := walls_at(plan, nid)
	var dirs: Array = []
	var p := pos(plan, nid)
	for wid: String in ws:
		dirs.append((pos(plan, other_end(plan["walls"][wid], nid)) - p).normalized())
	match dirs.size():
		0, 1:
			return "end"
		2:
			return "line" if (dirs[0] as Vector2).dot(dirs[1]) < -0.999 else "L"
	var pairs := 0
	for i in dirs.size():
		for j in range(i + 1, dirs.size()):
			if (dirs[i] as Vector2).dot(dirs[j]) < -0.999:
				pairs += 1
	if dirs.size() == 3:
		return "T" if pairs == 1 else "Y"
	if dirs.size() == 4 and pairs == 2:
		return "X"
	return "star"


## Walls leaving a node, sorted counter-clockwise: [[wid, dir], ...].
static func _fan(plan: Dictionary, nid: String) -> Array:
	var p := pos(plan, nid)
	var out: Array = []
	for wid: String in walls_at(plan, nid):
		var d := (pos(plan, other_end(plan["walls"][wid], nid)) - p).normalized()
		out.append([wid, d])
	out.sort_custom(func(x: Array, y: Array) -> bool:
		return (x[1] as Vector2).angle() < (y[1] as Vector2).angle())
	return out


static func _line_hit(p1: Vector2, d1: Vector2, p2: Vector2, d2: Vector2) -> Variant:
	var den := d1.cross(d2)
	if absf(den) < 1e-9:
		return null
	return p1 + d1 * ((p2 - p1).cross(d2) / den)


## The two corners of wall `wid` at node `nid`: [left, right] seen walking
## away from the node. Each is where this wall's face meets the face of the
## wall next to it round the node, so bands meet without gap or overlap.
static func _end_corners(plan: Dictionary, wid: String, nid: String) -> Array:
	var p := pos(plan, nid)
	var w: Dictionary = plan["walls"][wid]
	var d := (pos(plan, other_end(w, nid)) - p).normalized()
	var nl := Vector2(-d.y, d.x)
	var h := float(w["t"]) * 0.5
	var left := p + nl * h
	var right := p - nl * h
	var fan := _fan(plan, nid)
	if fan.size() < 2:
		return [left, right]
	var i := 0
	for k in fan.size():
		if str(fan[k][0]) == wid:
			i = k
	var ccw: Array = fan[(i + 1) % fan.size()]
	var cw: Array = fan[(i - 1 + fan.size()) % fan.size()]
	var dc: Vector2 = ccw[1]
	var hc := float(plan["walls"][ccw[0]]["t"]) * 0.5
	var hit: Variant = _line_hit(left, d, p - Vector2(-dc.y, dc.x) * hc, dc)
	if hit != null and (hit as Vector2).distance_to(p) <= MITER_LIMIT * maxf(h, hc) * 2.0:
		left = hit
	var dw: Vector2 = cw[1]
	var hw := float(plan["walls"][cw[0]]["t"]) * 0.5
	hit = _line_hit(right, d, p + Vector2(-dw.y, dw.x) * hw, dw)
	if hit != null and (hit as Vector2).distance_to(p) <= MITER_LIMIT * maxf(h, hw) * 2.0:
		right = hit
	return [left, right]


## A wall's band on the floor: the polygon its thickness covers, mitred at
## every joint. CCW.
static func outline(plan: Dictionary, wid: String) -> PackedVector2Array:
	var w: Dictionary = plan["walls"][wid]
	var ea := _end_corners(plan, wid, str(w["a"]))
	var eb := _end_corners(plan, wid, str(w["b"]))
	# Walking a→b, a's left is the band's left; at b the sides swap.
	var poly := PackedVector2Array([ea[1], eb[0], eb[1], ea[0]])
	if _signed_area(poly) < 0.0:
		poly.reverse()
	return poly


## The two long faces of a wall's band, each as [point at node a, point at
## node b]: {"l": [..], "r": [..]}, left and right walking a to b (left is
## Vector2(-d.y, d.x)). The mitred corners, so faces meet with no gap.
static func wall_faces(plan: Dictionary, wid: String) -> Dictionary:
	var w: Dictionary = plan["walls"][wid]
	var ea := _end_corners(plan, wid, str(w["a"]))
	var eb := _end_corners(plan, wid, str(w["b"]))
	# At b the corners are listed walking away from b: left there is right a to b.
	return {"l": [ea[0], eb[1]], "r": [ea[1], eb[0]]}


## Where three or more walls meet, the faces leave a small piece between the
## wall ends (a triangle at a T, a square at an X). It is part of the wall:
## the 3D fills it as a post. Empty at an end, a straight run or an L.
static func joint(plan: Dictionary, nid: String) -> PackedVector2Array:
	var fan := _fan(plan, nid)
	var out := PackedVector2Array()
	if fan.size() < 3:
		return out
	for f: Array in fan:
		var c := _end_corners(plan, str(f[0]), nid)
		for q: Vector2 in [c[1], c[0]]:
			if out.is_empty() or out[out.size() - 1].distance_to(q) > EPS:
				out.append(q)
	if out.size() > 1 and out[0].distance_to(out[out.size() - 1]) <= EPS:
		out.remove_at(out.size() - 1)
	if out.size() < 3 or absf(_signed_area(out)) < 1e-8:
		return PackedVector2Array()
	return out


static func _signed_area(poly: PackedVector2Array) -> float:
	var s := 0.0
	for i in poly.size():
		s += poly[i].cross(poly[(i + 1) % poly.size()])
	return s * 0.5



# --- faces and rooms -----------------------------------------------------------

## Every face of the graph: [{nodes, walls, area}], area positive for a room
## (CCW), negative for the outside of a loop.
static func _faces(plan: Dictionary) -> Array:
	var fans := {}
	for nid: String in plan["nodes"]:
		fans[nid] = _fan(plan, nid)
	var used := {}
	var out: Array = []
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		for dir: Array in [[str(w["a"]), str(w["b"])], [str(w["b"]), str(w["a"])]]:
			var key := "%s>%s" % [dir[0], dir[1]]
			if used.has(key):
				continue
			var loop_nodes: Array = []
			var loop_walls: Array = []
			var u := str(dir[0])
			var v := str(dir[1])
			var cur_w := wid
			var guard := 0
			while guard < 10000:
				guard += 1
				var k := "%s>%s" % [u, v]
				if used.has(k):
					break
				used[k] = true
				loop_nodes.append(u)
				loop_walls.append(cur_w)
				# At v, the next edge clockwise from v→u keeps the face on the left.
				var fan: Array = fans[v]
				var i := 0
				for j in fan.size():
					if str(fan[j][0]) == cur_w:
						i = j
				var nxt: Array = fan[(i - 1 + fan.size()) % fan.size()]
				cur_w = str(nxt[0])
				u = v
				v = other_end(plan["walls"][cur_w], u)
			var poly := PackedVector2Array()
			for nid: String in loop_nodes:
				poly.append(pos(plan, nid))
			out.append({"nodes": loop_nodes, "walls": loop_walls, "area": _signed_area(poly)})
	return out


static func _face_outer(plan: Dictionary, f: Dictionary) -> PackedVector2Array:
	var out := _inset(plan, f["nodes"], f["walls"])
	out.reverse()
	return out


static func _face_poly(plan: Dictionary, f: Dictionary) -> PackedVector2Array:
	var poly := PackedVector2Array()
	for nid: String in f["nodes"]:
		poly.append(pos(plan, nid))
	return poly


## The rooms: every enclosed face of the graph, CCW. Each room is
## {nodes: [ids], poly, area (centre lines), net (floor inside the walls),
## net_area, centroid, walls: [wid], spurs: [wid], holes, name, type}.
## Names come from tags. A closed wall loop standing alone inside a room (an
## island: a free-standing closet) is a hole of that room: its whole outside
## is taken off the floor, and the loop's own inside is a room of its own.
## A hole is {nodes, walls, poly (centre loop, CCW), outer (outside face, CCW)}.
static func rooms(plan: Dictionary) -> Array:
	var out: Array = []
	var islands: Array = []
	for f: Dictionary in _faces(plan):
		var area := float(f["area"])
		if area >= MIN_ROOM_M2:
			out.append(_room(plan, f["nodes"], f["walls"], area))
		elif area <= -MIN_ROOM_M2:
			islands.append(f)
	for f: Dictionary in islands:
		var poly := _face_poly(plan, f)
		poly.reverse()
		var host := -1
		var host_area := INF
		for i in out.size():
			var r: Dictionary = out[i]
			if float(r["area"]) >= host_area or _shares_node(plan, r, f):
				continue
			if Geometry2D.is_point_in_polygon(poly[0], r["poly"]):
				host = i
				host_area = float(r["area"])
		if host < 0:
			continue
		var outer := _face_outer(plan, f)
		var room: Dictionary = out[host]
		(room["holes"] as Array).append({"nodes": f["nodes"], "walls": f["walls"],
			"poly": poly, "outer": outer})
		room["net_area"] = float(room["net_area"]) - absf(_signed_area(outer))
	out.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		var cx: Vector2 = x["centroid"]
		var cy: Vector2 = y["centroid"]
		return cx.y < cy.y or (is_equal_approx(cx.y, cy.y) and cx.x < cy.x))
	_label(plan, out)
	return out


## True when face `f` touches any wall of room `r` (spurs too): an island
## shares no node with the room round it, the house's own outside shares all.
static func _shares_node(plan: Dictionary, r: Dictionary, f: Dictionary) -> bool:
	var mine := {}
	for wid: String in (r["walls"] as Array) + (r["spurs"] as Array):
		mine[str(plan["walls"][wid]["a"])] = true
		mine[str(plan["walls"][wid]["b"])] = true
	for nid: String in f["nodes"]:
		if mine.has(nid):
			return true
	return false



## Small closed shapes the rooms leave out (under MIN_ROOM_M2).
static func slivers(plan: Dictionary) -> Array:
	var out: Array = []
	for f: Dictionary in _faces(plan):
		var area := float(f["area"])
		if area > 1e-4 and area < MIN_ROOM_M2 and (f["walls"] as Array).size() >= 3:
			out.append({"nodes": f["nodes"], "walls": f["walls"], "area": area})
	return out


static func _room(plan: Dictionary, nodes: Array, walls: Array, area: float) -> Dictionary:
	# A wall walked both ways round one face is a spur (a stub wall inside the
	# room). It is cut out of the loop and its band taken off the floor.
	var count := {}
	for wid: String in walls:
		count[wid] = int(count.get(wid, 0)) + 1
	var spurs: Array = []
	var bounding: Array = []
	for wid: String in count:
		if int(count[wid]) > 1:
			spurs.append(wid)
		else:
			bounding.append(wid)
	var keep_n: Array = []
	var keep_w: Array = []
	for i in nodes.size():
		if int(count[walls[i]]) == 1:
			keep_n.append(nodes[i])
			keep_w.append(walls[i])
	var poly := PackedVector2Array()
	for nid: String in keep_n:
		poly.append(pos(plan, nid))
	var net := _inset(plan, keep_n, keep_w)
	var net_area := _signed_area(net)
	for wid: String in spurs:
		net_area -= _signed_area(outline(plan, wid))
	return {"nodes": keep_n, "poly": poly, "area": area, "net": net,
		"net_area": net_area, "centroid": _centroid(poly), "walls": bounding,
		"spurs": spurs, "holes": [], "name": "", "type": ""}


## The room holding a point (the smallest one), or {} outside every room and
## inside an island's walls' outside.
static func room_at(plan: Dictionary, p: Vector2) -> Dictionary:
	var best: Dictionary = {}
	for r: Dictionary in rooms(plan):
		if Geometry2D.is_point_in_polygon(p, r["poly"]) \
				and (best.is_empty() or float(r["area"]) < float(best["area"])):
			best = r
	for h: Dictionary in best.get("holes", []):
		if Geometry2D.is_point_in_polygon(p, h["outer"]):
			return {}
	return best


## The floor inside the wall faces: each edge moved in by its own wall's
## half thickness, neighbours meeting where their faces cross.
static func _inset(plan: Dictionary, nodes: Array, walls: Array) -> PackedVector2Array:
	var n := nodes.size()
	var lines: Array = []
	for i in n:
		var a := pos(plan, nodes[i])
		var b := pos(plan, nodes[(i + 1) % n])
		var d := (b - a).normalized()
		var h := float(plan["walls"][walls[i]]["t"]) * 0.5
		lines.append([a + Vector2(-d.y, d.x) * h, d])
	var out := PackedVector2Array()
	for i in n:
		var l0: Array = lines[(i - 1 + n) % n]
		var l1: Array = lines[i]
		var hit: Variant = _line_hit(l0[0], l0[1], l1[0], l1[1])
		out.append(hit if hit != null else l1[0])
	return out


static func _centroid(poly: PackedVector2Array) -> Vector2:
	var a := 0.0
	var c := Vector2.ZERO
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		var k := p.cross(q)
		a += k
		c += (p + q) * k
	if absf(a) < 1e-9:
		return poly[0] if poly.size() > 0 else Vector2.ZERO
	return c / (3.0 * a)



# --- room tags ---------------------------------------------------------------

## Names a room: the tag sits at `at`, and the room holding it wears it.
## opts: floor, paint (look keys), open (true = the floor is open to below).
## Returns the tag's id.
static func tag_room(plan: Dictionary, at: Vector2, room_name: String, room_type: String = "",
		opts: Dictionary = {}) -> String:
	var tag := {"id": _new_id(plan, "t"), "name": room_name, "type": room_type, "at": [at.x, at.y]}
	for k: String in ["floor", "paint", "open", "ceiling"]:
		if opts.has(k):
			tag[k] = opts[k]
	(plan["tags"] as Array).append(tag)
	return str(tag["id"])


static func _label(plan: Dictionary, rs: Array) -> void:
	for tag: Dictionary in plan.get("tags", []):
		var a: Array = tag["at"]
		var p := Vector2(float(a[0]), float(a[1]))
		for r: Dictionary in rs:
			if str(r["name"]) != "":
				continue
			if Geometry2D.is_point_in_polygon(p, r["poly"]):
				r["name"] = str(tag["name"])
				r["type"] = str(tag.get("type", ""))
				for k: String in ["floor", "paint", "open", "ceiling"]:
					if tag.has(k):
						r[k] = tag[k]
				r["tag"] = str(tag.get("id", ""))
				break


## Tags no room holds (their walls came down and another tag won the room,
## or the tag sits outside the house). Shown to the player to re-place.
static func loose_tags(plan: Dictionary) -> Array:
	var rs := rooms(plan)
	var out: Array = []
	for tag: Dictionary in plan.get("tags", []):
		var worn := false
		for r: Dictionary in rs:
			if str(r["name"]) == str(tag["name"]):
				worn = true
		if not worn:
			out.append(tag)
	return out


# --- open to below ---------------------------------------------------------------

static func _poly_arr(poly: PackedVector2Array) -> Array:
	var out: Array = []
	for p in poly:
		out.append([p.x, p.y])
	return out


static func _poly_of(arr: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q: Variant in arr:
		out.append(Vector2(float((q as Array)[0]), float((q as Array)[1])))
	return out


## Marks floor as open to the storey below (a stairwell, a double-height
## room). Returns the void's id.
## `kind` "above" marks it open to ABOVE instead (HouseVault: the ceiling over it
## follows the roof; the floor is not cut).
static func add_void(plan: Dictionary, poly: PackedVector2Array, kind: String = "") -> String:
	var vid := _new_id(plan, "v")
	var rec := {"id": vid, "poly": _poly_arr(poly)}
	if kind != "":
		rec["kind"] = kind
	(plan["voids"] as Array).append(rec)
	return vid


## A void record by id ({} when there is none). The LIVE record.
static func void_rec(plan: Dictionary, vid: String) -> Dictionary:
	for v: Variant in plan.get("voids", []):
		if v is Dictionary and str((v as Dictionary).get("id", "")) == vid:
			return v
	return {}


static func remove_void(plan: Dictionary, vid: String) -> bool:
	var voids: Array = plan["voids"]
	for i in voids.size():
		if str((voids[i] as Dictionary)["id"]) == vid:
			voids.remove_at(i)
			return true
	return false


## The floor areas of this storey that are open to below: the drawn voids
## and every room tagged "open to below" (its floor inside the wall faces).
static func void_polys(plan: Dictionary) -> Array:
	var out: Array = []
	for v: Dictionary in plan.get("voids", []):
		if str(v.get("kind", "")) == "above":
			continue          # open to above: a ceiling, not a hole in the floor
		out.append(_poly_of(v["poly"]))
	for r: Dictionary in rooms(plan):
		if bool(r.get("open", false)):
			out.append(r["net"])
	return out


# --- zones: spaces with no walls -------------------------------------------------

const MIN_ZONE_M2 := 0.5      ## a zone smaller than this is a slip of the pointer

## Adds a zone (a space inside a room with no walls of its own). Any winding in,
## CCW stored. Returns its id, or "" when it is too small.
static func add_zone(plan: Dictionary, poly: PackedVector2Array, zone_name: String = "",
		zone_type: String = "", opts: Dictionary = {}) -> String:
	var p := poly.duplicate()
	if p.size() < 3 or absf(_signed_area(p)) < MIN_ZONE_M2:
		return ""
	if _signed_area(p) < 0.0:
		p.reverse()
	if not plan.get("zones") is Array:
		plan["zones"] = []
	var z := {"id": _new_id(plan, "z"), "name": zone_name, "type": zone_type, "poly": _poly_arr(p)}
	for k: String in ["floor"]:
		if opts.has(k):
			z[k] = opts[k]
	(plan["zones"] as Array).append(z)
	return str(z["id"])


static func zone(plan: Dictionary, zid: String) -> Dictionary:
	for z: Dictionary in plan.get("zones", []):
		if str(z["id"]) == zid:
			return z
	return {}


static func zone_poly(z: Dictionary) -> PackedVector2Array:
	return _poly_of(z.get("poly", []))


## Edits a zone: name, type, floor, poly (an Array of [x, z]).
static func set_zone(plan: Dictionary, zid: String, patch: Dictionary) -> bool:
	var z := zone(plan, zid)
	if z.is_empty():
		return false
	for k: String in ["name", "type", "floor"]:
		if patch.has(k):
			z[k] = patch[k]
	if patch.get("poly") is Array and (patch["poly"] as Array).size() >= 3:
		var p := _poly_of(patch["poly"])
		if absf(_signed_area(p)) < MIN_ZONE_M2:
			return false
		if _signed_area(p) < 0.0:
			p.reverse()
		z["poly"] = _poly_arr(p)
	return true


static func remove_zone(plan: Dictionary, zid: String) -> bool:
	var zs: Array = plan.get("zones", [])
	for i in zs.size():
		if str((zs[i] as Dictionary)["id"]) == zid:
			zs.remove_at(i)
			return true
	return false


## Moves a zone by `delta` (plan metres).
static func move_zone(plan: Dictionary, zid: String, delta: Vector2) -> bool:
	var z := zone(plan, zid)
	if z.is_empty():
		return false
	var out: Array = []
	for q: Variant in z["poly"]:
		out.append([float((q as Array)[0]) + delta.x, float((q as Array)[1]) + delta.y])
	z["poly"] = out
	return true


## Every zone as a room-like dict, the shape `rooms` gives, so code that takes a
## room takes a zone: {zone: true, zid, tag (= zid), name, type, poly, net (= poly,
## cut to the rooms' floors), net_area, area, centroid, nodes [], walls [], spurs [],
## holes [], floor?}. A zone outside every room keeps its own outline.
static func zones(plan: Dictionary, rs: Array = []) -> Array:
	var out: Array = []
	var zs: Array = plan.get("zones", [])
	if zs.is_empty():
		return out
	if rs.is_empty():
		rs = rooms(plan)
	for z: Dictionary in zs:
		var poly := zone_poly(z)
		if poly.size() < 3:
			continue
		var net := poly
		var best := 0.0
		for r: Dictionary in rs:
			for q: PackedVector2Array in Geometry2D.intersect_polygons(poly, r["net"]):
				var a := absf(_signed_area(q))
				if a > best:
					best = a
					net = q
		if _signed_area(net) < 0.0:
			net = net.duplicate()
			net.reverse()
		var e := {"zone": true, "zid": str(z["id"]), "tag": str(z["id"]), "name": str(z.get("name", "")),
			"type": str(z.get("type", "")), "poly": poly, "net": net, "net_area": absf(_signed_area(net)),
			"area": absf(_signed_area(poly)), "centroid": _centroid(net), "nodes": [], "walls": [],
			"spurs": [], "holes": []}
		if z.has("floor"):
			e["floor"] = z["floor"]
		out.append(e)
	return out


## The zone holding a point (the smallest), or {}.
static func zone_at(plan: Dictionary, p: Vector2) -> Dictionary:
	var best: Dictionary = {}
	for z: Dictionary in zones(plan):
		if Geometry2D.is_point_in_polygon(p, z["poly"]) \
				and (best.is_empty() or float(z["area"]) < float(best["area"])):
			best = z
	return best


## The SPACE holding a point: a zone when one is there, else the room.
static func space_at(plan: Dictionary, p: Vector2) -> Dictionary:
	var z := zone_at(plan, p)
	return z if not z.is_empty() else room_at(plan, p)


## The outside face of the house: the outer walls' outer faces. CCW.
## Islands are ignored: the outside is the biggest negative face.
static func outer_poly(plan: Dictionary) -> PackedVector2Array:
	var f := _outer_face(plan)
	if f.is_empty():
		return PackedVector2Array()
	return _face_outer(plan, f)


static func _outer_face(plan: Dictionary) -> Dictionary:
	var best: Dictionary = {}
	var best_area := 0.0
	for f: Dictionary in _faces(plan):
		if float(f["area"]) < best_area:
			best_area = float(f["area"])
			best = f
	return best


## The walls on the outside of the house (the outer loop), unique.
static func outer_walls(plan: Dictionary) -> Array:
	var out: Array = []
	for wid: Variant in _outer_face(plan).get("walls", []):
		if not out.has(wid):
			out.append(wid)
	out.sort()
	return out


## The nodes of the outside face, in walking order.
static func outer_nodes(plan: Dictionary) -> Array:
	return (_outer_face(plan).get("nodes", []) as Array).duplicate()
