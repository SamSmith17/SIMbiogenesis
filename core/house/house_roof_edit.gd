class_name HouseRoofEdit
extends RefCounted

## Editing a house's roof pieces (F-057 phase 3). Pure and autoload-free: every
## function takes the pieces (building_spec.roof_pieces) and returns NEW ones,
## so a drag works on a copy and commits on release as one undo step. Any edit
## clears `auto` on the piece it touches, so the automatic split never
## overwrites a roof the player has worked on.
##
## Frame: house-local plan metres, the same as the footprint. Heights are over
## the house floor; `wall_top` is the top of the walls (HouseDoc.wall_top_m).

const SNAP_TOL_M := 0.3
const GRID_M := 0.1
const MIN_HALF_W := 0.6
const MIN_RIDGE_M := 0.2
const MATERIALS := ["", "shingle", "metal", "tile"]
const DORMER_W := 1.4
const DORMER_PITCH := 30.0
const DORMER_WALL_M := 1.0
const DORMER_EAVE_M := 0.2
const DORMER_BELOW_RIDGE := 0.3
const DORMER_MIN_WALL := 0.5
const NEW_PITCH := 28.0
const BAR_HALF_M := 0.45


# --- reading ------------------------------------------------------------------------

static func _copy(pieces: Array) -> Array:
	return RoofPieces.normalize(pieces.duplicate(true))


static func index_of(pieces: Array, id: String) -> int:
	for i in pieces.size():
		if pieces[i] is Dictionary and str((pieces[i] as Dictionary).get("id", "")) == id:
			return i
	return -1


static func get_piece(pieces: Array, id: String) -> Dictionary:
	var i := index_of(pieces, id)
	return (pieces[i] as Dictionary) if i >= 0 else {}


static func fresh_id(pieces: Array) -> String:
	var n := 1
	while index_of(pieces, "rp%d" % n) >= 0:
		n += 1
	return "rp%d" % n


static func _ends(p: Dictionary) -> Array:
	return [Vector2(float(p["a"][0]), float(p["a"][1])), Vector2(float(p["b"][0]), float(p["b"][1]))]


## Where a piece's eave line (the wall line) runs: [from, to] for "l" / "r".
static func eave_line(p: Dictionary, side: String) -> Array:
	var e := _ends(p)
	var d: Vector2 = (e[1] as Vector2) - (e[0] as Vector2)
	d = d.normalized() if d.length() > 1e-9 else Vector2(1, 0)
	var n := Vector2(-d.y, d.x)
	var off := n * float(p["w"][0]) if side == "l" else -n * float(p["w"][1])
	return [(e[0] as Vector2) + off, (e[1] as Vector2) + off]


## The eave heights by storey, and the top storey's under -1.
static func eaves_for(doc: Dictionary, wall_top: float = -1.0) -> Dictionary:
	var top := wall_top if wall_top > 0.0 else HouseDoc.wall_top_m(doc)
	var out := {-1: top}
	var n := HouseDoc.count(doc)
	for i in range(n - 1):
		out[i] = HouseDoc.storey_y(doc, i + 1) + HouseDoc.PLATE_M
	return out


## How high a piece's ridge stands over the house floor.
static func ridge_height(p: Dictionary, eaves: Dictionary) -> float:
	var si := int(p.get("storey", -1))
	var e := float(eaves.get(si, eaves.get(-1, 0.0)))
	if str(p.get("kind", "main")) == "dormer" and p.has("base_y"):
		e = float(p["base_y"])
	var m := RoofPieces.model([p], {-1: e}, 0.0)
	return float(m["top_y"])


# --- picking --------------------------------------------------------------------------

## What is under plan point p: {kind: ridge_a | ridge_b | ridge | eave_l | eave_r
## | piece, id} or {}. The handles win over the roof itself: ridge ends and the
## ridge's middle first, then the eave bars (their whole line), then the piece
## whose region holds the point (the smallest one, so a dormer beats its host).
static func pick(pieces: Array, p: Vector2, tol: float) -> Dictionary:
	var best := {}
	var best_s := INF
	for pc: Dictionary in RoofPieces.normalize(pieces):
		var e := _ends(pc)
		var id := str(pc["id"])
		var a: Vector2 = e[0]
		var b: Vector2 = e[1]
		var long := a.distance_to(b) > tol * 2.0
		var cands: Array = []
		if long:
			cands.append(["ridge_a", p.distance_to(a), 0.0])
			cands.append(["ridge_b", p.distance_to(b), 0.0])
		cands.append(["ridge", p.distance_to((a + b) * 0.5), 0.0])
		for side in ["l", "r"]:
			var ln := eave_line(pc, side)
			var q := Geometry2D.get_closest_point_to_segment(p, ln[0], ln[1])
			cands.append(["eave_" + side, p.distance_to(q), tol * 0.2])
		for c: Array in cands:
			var dist := float(c[1])
			if dist <= tol and dist + float(c[2]) < best_s:
				best_s = dist + float(c[2])
				best = {"kind": str(c[0]), "id": id}
	if not best.is_empty():
		return best
	var area := INF
	for pc: Dictionary in RoofPieces.normalize(pieces):
		var poly := RoofPieces.region_poly(pc)
		if Geometry2D.is_point_in_polygon(p, poly):
			var ar := absf(RoofPieces._signed_area(poly))
			if ar < area:
				area = ar
				best = {"kind": "piece", "id": str(pc["id"])}
	return best


# --- snapping -------------------------------------------------------------------------

## Snaps a dragged point. opts: tol, skip_id (the piece being dragged: its own
## ridge is not a target), shift (no snapping at all), footprint (else the top
## storey's outline), axis {o: Vector2, d: Vector2} (a ridge end slides along
## its own ridge line: the targets are where that line meets a wall or a
## ridge, then the 0.1 m grid along it). Returns {p, kind: node | mid | ridge |
## wall | grid | none}.
static func snap(doc: Dictionary, pieces: Array, p: Vector2, opts: Dictionary = {}) -> Dictionary:
	if bool(opts.get("shift", false)):
		return {"p": p, "kind": "none"}
	var tol := float(opts.get("tol", SNAP_TOL_M))
	var skip := str(opts.get("skip_id", ""))
	var fp: PackedVector2Array = opts["footprint"] if opts.has("footprint") else \
		HouseDoc.storey_footprint(doc, HouseDoc.count(doc) - 1)
	var segs: Array = []        # [a, b, kind]
	for i in fp.size():
		segs.append([fp[i], fp[(i + 1) % fp.size()], "wall"])
	var mids: Array = []
	for pc: Dictionary in RoofPieces.normalize(pieces):
		if str(pc["id"]) == skip:
			continue
		var e := _ends(pc)
		segs.append([e[0], e[1], "ridge"])
		mids.append((e[0] + e[1]) * 0.5)
	if opts.get("axis") is Dictionary:
		return _snap_axis(p, opts["axis"], segs, mids, tol)
	var best_p := p
	var best_kind := "none"
	var best_s := INF
	# corners and ridge middles are worth more than the lines through them
	for v: Vector2 in fp:
		var dv := p.distance_to(v)
		if dv <= tol and dv * 0.5 < best_s:
			best_s = dv * 0.5
			best_p = v
			best_kind = "node"
	for m: Vector2 in mids:
		var dm := p.distance_to(m)
		if dm <= tol and dm * 0.5 < best_s:
			best_s = dm * 0.5
			best_p = m
			best_kind = "mid"
	for sg: Array in segs:
		var q := Geometry2D.get_closest_point_to_segment(p, sg[0], sg[1])
		var dq := p.distance_to(q)
		if dq <= tol and dq + (tol * 0.1 if str(sg[2]) == "wall" else 0.0) < best_s:
			best_s = dq + (tol * 0.1 if str(sg[2]) == "wall" else 0.0)
			best_p = q
			best_kind = str(sg[2])
	if best_kind != "none":
		return {"p": best_p, "kind": best_kind}
	return {"p": Vector2(snappedf(p.x, GRID_M), snappedf(p.y, GRID_M)), "kind": "grid"}


static func _snap_axis(p: Vector2, axis: Dictionary, segs: Array, mids: Array, tol: float) -> Dictionary:
	var o: Vector2 = axis["o"]
	var d: Vector2 = (axis["d"] as Vector2).normalized()
	var uc := (p - o).dot(d)
	var best_u := uc
	var best_kind := "none"
	var best_dist := INF
	for sg: Array in segs:
		var a: Vector2 = sg[0]
		var b: Vector2 = sg[1]
		var e := b - a
		var den := d.x * e.y - d.y * e.x
		if absf(den) < 1e-9:
			continue
		var ao := a - o
		var u := (ao.x * e.y - ao.y * e.x) / den
		var t := (ao.x * d.y - ao.y * d.x) / den
		if t < -1e-9 or t > 1.0 + 1e-9:
			continue
		if absf(u - uc) <= tol and absf(u - uc) < best_dist:
			best_dist = absf(u - uc)
			best_u = u
			best_kind = str(sg[2])
	for m: Vector2 in mids:
		var perp := absf((m - o).cross(d))
		var um := (m - o).dot(d)
		if perp <= 0.05 and absf(um - uc) <= tol and absf(um - uc) < best_dist:
			best_dist = absf(um - uc)
			best_u = um
			best_kind = "mid"
	if best_kind == "none":
		return {"p": o + d * snappedf(uc, GRID_M), "kind": "grid"}
	return {"p": o + d * best_u, "kind": best_kind}


# --- moving ---------------------------------------------------------------------------

## Moves a ridge end ("a" | "b") to p. With `lock_axis` the end slides along the
## ridge's own line (the ridge keeps its direction, so the eave lines keep
## theirs); otherwise it goes where p is.
static func move_ridge_end(pieces: Array, id: String, which: String, p: Vector2, lock_axis: bool = true) -> Array:
	var out := _copy(pieces)
	var i := index_of(out, id)
	if i < 0:
		return out
	var pc: Dictionary = out[i]
	var e := _ends(pc)
	var a: Vector2 = e[0]
	var b: Vector2 = e[1]
	var d := (b - a)
	var dir := d.normalized() if d.length() > 1e-9 else Vector2(1, 0)
	var np := p
	if lock_axis:
		var fixed := a if which == "b" else b
		var sgn := 1.0 if which == "b" else -1.0
		var t := maxf((p - fixed).dot(dir) * sgn, MIN_RIDGE_M)
		np = fixed + dir * t * sgn
	elif (np - (a if which == "b" else b)).length() < MIN_RIDGE_M:
		return out
	pc[which] = [np.x, np.y]
	pc["auto"] = false
	out[i] = pc
	return RoofPieces.normalize(out)


## A parallel shift of the ridge by `delta` metres toward the left (+). The wall
## lines stay where they are: the ridge moves, `w` changes by the same amount
## either way, and the pitches are worked out again so the ridge keeps its
## height (the roof becomes a saltbox, steeper on the short side).
static func move_ridge(pieces: Array, id: String, delta: float) -> Array:
	var out := _copy(pieces)
	var i := index_of(out, id)
	if i < 0:
		return out
	var pc: Dictionary = out[i]
	var e := _ends(pc)
	var a: Vector2 = e[0]
	var b: Vector2 = e[1]
	var d := (b - a).normalized() if a.distance_to(b) > 1e-9 else Vector2(1, 0)
	var n := Vector2(-d.y, d.x)
	var wl := float(pc["w"][0])
	var wr := float(pc["w"][1])
	var dl := clampf(delta, -(wr - MIN_HALF_W), wl - MIN_HALF_W)
	var tl := tan(deg_to_rad(float(pc["pitch"][0])))
	var tr := tan(deg_to_rad(float(pc["pitch"][1])))
	var rise := (wl + wr) * tl * tr / (tl + tr)
	var nwl := wl - dl
	var nwr := wr + dl
	a += n * dl
	b += n * dl
	pc["a"] = [a.x, a.y]
	pc["b"] = [b.x, b.y]
	pc["w"] = [nwl, nwr]
	pc["pitch"] = [rad_to_deg(atan(rise / nwl)), rad_to_deg(atan(rise / nwr))]
	pc["auto"] = false
	out[i] = pc
	return RoofPieces.normalize(out)


## Moves one eave line (the wall line) by `delta` metres outward (+) or in,
## the ridge and the pitches staying put.
static func move_eave(pieces: Array, id: String, side: String, delta: float) -> Array:
	var out := _copy(pieces)
	var i := index_of(out, id)
	if i < 0:
		return out
	var pc: Dictionary = out[i]
	var w: Array = pc["w"]
	var k := 0 if side == "l" else 1
	w[k] = clampf(float(w[k]) + delta, MIN_HALF_W * 0.5, 30.0)
	pc["w"] = w
	pc["auto"] = false
	out[i] = pc
	return RoofPieces.normalize(out)


## Edits one piece. patch keys: ends [a, b] | end_a | end_b, clip [a, b], pitch
## [l, r] | pitch_l | pitch_r, same_pitch (bool: the other side takes the pitch
## just set), eave_m, material, storey, kind.
static func set_piece(pieces: Array, id: String, patch: Dictionary) -> Array:
	var out := _copy(pieces)
	var i := index_of(out, id)
	if i < 0:
		return out
	var pc: Dictionary = out[i]
	var ends: Array = (pc["ends"] as Array).duplicate()
	if patch.get("ends") is Array and (patch["ends"] as Array).size() >= 2:
		ends = (patch["ends"] as Array).duplicate()
	if patch.has("end_a"):
		ends[0] = str(patch["end_a"])
	if patch.has("end_b"):
		ends[1] = str(patch["end_b"])
	pc["ends"] = ends
	if patch.get("clip") is Array:
		pc["clip"] = (patch["clip"] as Array).duplicate()
	var pt: Array = (pc["pitch"] as Array).duplicate()
	if patch.get("pitch") is Array and (patch["pitch"] as Array).size() >= 2:
		pt = (patch["pitch"] as Array).duplicate()
	var same := bool(patch.get("same_pitch", false))
	if patch.has("pitch_l"):
		pt[0] = float(patch["pitch_l"])
		if same:
			pt[1] = pt[0]
	elif patch.has("pitch_r"):
		pt[1] = float(patch["pitch_r"])
		if same:
			pt[0] = pt[1]
	pc["pitch"] = pt
	for k: String in ["eave_m", "storey", "kind", "follow", "lift_m", "band"]:
		if patch.has(k):
			pc[k] = patch[k]
	# a one-sloped piece: how far it runs up from its low edge, and (when it
	# does not follow the roof behind it) how high that edge stands
	if patch.has("run_m"):
		pc["w"] = [float(patch["run_m"]), 0.0]
	if patch.has("base_y"):
		if patch["base_y"] == null:
			pc.erase("base_y")
		else:
			pc["base_y"] = float(patch["base_y"])
	if patch.has("material"):
		var mat := str(patch["material"])
		if mat == "":
			pc.erase("material")
		else:
			pc["material"] = mat
	pc["auto"] = false
	out[i] = pc
	return RoofPieces.normalize(out)


## Sets the right pitch so the two slopes meet over the ridge line: both eaves
## sit at the base and the ridge stands where it is drawn (after a saltbox drag
## or a typed pitch it shifted off it).
static func level_eaves(pieces: Array, id: String) -> Array:
	var out := _copy(pieces)
	var i := index_of(out, id)
	if i < 0:
		return out
	var pc: Dictionary = out[i]
	var wl := float(pc["w"][0])
	var wr := float(pc["w"][1])
	var tl := tan(deg_to_rad(float(pc["pitch"][0])))
	var pr := rad_to_deg(atan(tl * wl / wr))
	pc["pitch"] = [float(pc["pitch"][0]), pr]
	pc["auto"] = false
	out[i] = pc
	return RoofPieces.normalize(out)


# --- adding and removing -----------------------------------------------------------

## A new wing over `rect` (plan metres): the ridge along its long side, gables.
## opts: pitch, hip (bool), kind.
static func add_piece(pieces: Array, rect: Rect2, opts: Dictionary = {}) -> Array:
	var out := _copy(pieces)
	if out.size() >= RoofPieces.MAX_PIECES or rect.size.x < 1.0 or rect.size.y < 1.0:
		return out
	var c := rect.get_center()
	var along_x := rect.size.x >= rect.size.y
	var half_w := (rect.size.y if along_x else rect.size.x) * 0.5
	var half_l := (rect.size.x if along_x else rect.size.y) * 0.5
	var dir := Vector2(1, 0) if along_x else Vector2(0, 1)
	var hip := bool(opts.get("hip", false))
	var pitch := float(opts.get("pitch", out[0]["pitch"][0] if not out.is_empty() else NEW_PITCH))
	var pc := RoofPieces.defaults()
	pc["id"] = fresh_id(out)
	var reach := maxf(half_l - (half_w if hip else 0.0), MIN_RIDGE_M * 0.5)
	pc["a"] = [(c - dir * reach).x, (c - dir * reach).y]
	pc["b"] = [(c + dir * reach).x, (c + dir * reach).y]
	pc["w"] = [half_w, half_w]
	pc["pitch"] = [pitch, pitch]
	pc["ends"] = ["hip", "hip"] if hip else ["gable", "gable"]
	pc["kind"] = str(opts.get("kind", "wing"))
	pc["auto"] = false
	out.append(pc)
	return RoofPieces.normalize(out)


## A one-sloped piece over `rect` (plan metres). kind "shed": a lean-to roof
## whose HIGH edge is the side of the rectangle the rest of the roof stands
## behind; it follows that roof's slope (a bay window under the main roof).
## With no roof beside it, it stands alone at `pitch`, its low edge at `base_y`.
## kind "clerestory": a strip of roof raised `lift_m` over the slope under the
## rectangle, with a band of windows under its low edge.
## opts: eaves (the eave map) or wall_top, pitch, lift_m, base_y.
## Returns {pieces, id, ok, error}.
static func add_lean(pieces: Array, rect: Rect2, kind: String, opts: Dictionary = {}) -> Dictionary:
	var out := _copy(pieces)
	var res := {"pieces": out, "id": "", "ok": false, "error": ""}
	if out.size() >= RoofPieces.MAX_PIECES:
		res["error"] = "That is as many roof pieces as a house takes"
		return res
	if rect.size.x < 0.4 or rect.size.y < 0.4:
		res["error"] = "Drag a bigger rectangle"
		return res
	var eaves: Dictionary = opts.get("eaves", {-1: float(opts.get("wall_top", 3.0))})
	var m := RoofPieces.model(out, eaves, 0.0)
	var c := rect.get_center()
	var hx := rect.size.x * 0.5
	var hz := rect.size.y * 0.5
	# the four sides: [outward direction, half extent across, half extent along]
	var sides: Array = [[Vector2(1, 0), hx, hz], [Vector2(-1, 0), hx, hz],
		[Vector2(0, 1), hz, hx], [Vector2(0, -1), hz, hx]]
	var low := -1
	var follow := false
	var over_ridge := false
	if kind == "clerestory":
		# the low edge is the side the roof under it is lowest at
		var lo_h := INF
		for k in 4:
			var q: Vector2 = c + (sides[k][0] as Vector2) * float(sides[k][1])
			var h := RoofPieces.host_height_at(m, q)
			if h > -INF and h < lo_h:
				lo_h = h
				low = k
		if low < 0 or RoofPieces.host_height_at(m, c) == -INF:
			res["error"] = "A clerestory sits on a roof slope: drag it on the roof"
			return res
		# dragged across a ridge: the slope whose side is nearer the ridge (the higher
		# of the two) is the one carried on over it
		var hc := RoofPieces.host_height_at(m, c)
		for k2 in [0, 2]:
			var ha := RoofPieces.host_height_at(m, c + (sides[k2][0] as Vector2) * float(sides[k2][1]))
			var hb := RoofPieces.host_height_at(m, c + (sides[k2 + 1][0] as Vector2) * float(sides[k2 + 1][1]))
			# the ridge is inside the rectangle when the roof is higher somewhere between
			var top_h := hc
			for f: float in [-0.8, -0.6, -0.4, -0.2, 0.2, 0.4, 0.6, 0.8]:
				top_h = maxf(top_h, RoofPieces.host_height_at(m, c + (sides[k2][0] as Vector2) * float(sides[k2][1]) * f))
			if ha > -INF and hb > -INF and top_h > maxf(ha, hb) + 0.04:
				low = k2 if ha >= hb else k2 + 1
				over_ridge = true
		follow = true
	else:
		# the high edge is the side with the highest roof just beyond it
		var hi_h := -INF
		var high := -1
		for k in 4:
			var q2: Vector2 = c + (sides[k][0] as Vector2) * (float(sides[k][1]) + 0.2)
			var h2 := RoofPieces.host_height_at(m, q2)
			if h2 > hi_h:
				hi_h = h2
				high = k
		if high >= 0:
			low = high ^ 1
			follow = true
		else:
			low = 2 if rect.size.x >= rect.size.y else 0
	var outv: Vector2 = sides[low][0]
	var along := Vector2(-outv.y, outv.x)
	var mid: Vector2 = c + outv * float(sides[low][1])
	var p0: Vector2 = mid - along * float(sides[low][2])
	var p1: Vector2 = mid + along * float(sides[low][2])
	var dir := (p1 - p0).normalized()
	if Vector2(-dir.y, dir.x).dot(-outv) < 0.0:
		var sw := p0
		p0 = p1
		p1 = sw
	var pitch := float(opts.get("pitch", out[0]["pitch"][0] if not out.is_empty() else NEW_PITCH))
	var pc := RoofPieces.defaults()
	pc["id"] = fresh_id(out)
	pc["a"] = [p0.x, p0.y]
	pc["b"] = [p1.x, p1.y]
	pc["w"] = [float(sides[low][1]) * 2.0, 0.0]
	pc["pitch"] = [pitch, pitch]
	pc["kind"] = kind
	pc["follow"] = follow
	pc["auto"] = false
	if kind == "clerestory":
		pc["lift_m"] = float(opts.get("lift_m", RoofPieces.LIFT_DEFAULT_M))
		pc["eave_m"] = minf(float(pc["eave_m"]), 0.25)
		# a rectangle dragged from a slope over its ridge: that slope is carried on up
		# past the ridge, and the windows are under its high edge, looking the other way
		var band := str(opts.get("band", "high" if over_ridge else ""))
		if band == "":
			var run := float(sides[low][1]) * 2.0
			var h_lo := RoofPieces.host_height_at(m, mid - outv * 0.05)
			var h_in := RoofPieces.host_height_at(m, mid - outv * 0.35)
			var h_hi := RoofPieces.host_height_at(m, mid - outv * (run - 0.05))
			if h_lo > -INF and h_in > -INF and h_hi > -INF:
				var sl := (h_in - h_lo) / 0.3
				if sl > 0.02 and (h_lo + sl * (run - 0.1)) - h_hi > 0.35:
					band = "high"
		if band == "high":
			pc["band"] = "high"
			pc["lift_m"] = float(opts.get("lift_m", 0.0))
			pc["eave_m"] = 0.4
	elif not follow:
		var top := float(eaves.get(-1, 3.0))
		pc["base_y"] = float(opts.get("base_y", top - tan(deg_to_rad(pitch)) * float(sides[low][1]) * 2.0))
	out.append(pc)
	res["pieces"] = RoofPieces.normalize(out)
	res["id"] = str(pc["id"])
	res["ok"] = true
	return res


## Removes a piece. A roof left with only dormers has none: [] (one ridge).
static func remove(pieces: Array, id: String) -> Array:
	var out := _copy(pieces)
	var i := index_of(out, id)
	if i < 0:
		return out
	out.remove_at(i)
	var any_main := false
	for pc: Dictionary in out:
		var kd := str(pc.get("kind", "main"))
		if kd != "dormer" and not RoofPieces.LEAN_KINDS.has(kd):
			any_main = true
	return out if any_main else []


## The automatic roof for the house again (RoofPieces.auto_split on the top
## storey's outline), every piece back to `auto`. [] when the house is one box.
static func refit(doc: Dictionary, spec: Dictionary) -> Array:
	return HouseSync.auto_pieces(spec, doc)


## A dormer on the slope under plan point p: a small gable piece across the
## slope, its front wall on the line through p, standing on the host roof and
## dying into it uphill. opts: wall_top (required: the top of the walls), host
## (a piece id; else the highest piece under p), w (outside width, 1.4),
## pitch (30), wall (front wall height, 1.0), depth (ridge length back from the
## wall), eaves (the eave map, else {-1: wall_top}).
## Returns {pieces, id, ok, error}. The dormer's eave is never closer than 0.3 m
## to the host ridge: it is lowered, then the dormer is refused.
static func add_dormer(pieces: Array, p: Vector2, opts: Dictionary) -> Dictionary:
	var out := _copy(pieces)
	var res := {"pieces": out, "id": "", "ok": false, "error": ""}
	if out.size() >= RoofPieces.MAX_PIECES:
		res["error"] = "That is as many roof pieces as a house takes"
		return res
	var eaves: Dictionary = opts.get("eaves", {-1: float(opts.get("wall_top", 3.0))})
	var m := RoofPieces.model(out, eaves, 0.0)
	var host := {}
	var host_id := str(opts.get("host", ""))
	var best_h := -INF
	for pm: Dictionary in m["pieces"]:
		if str(pm["kind"]) == "dormer":
			continue
		if host_id != "" and str(pm["id"]) != host_id:
			continue
		if RoofPieces._covers(pm, p.x, p.y, RoofPieces.EPS):
			var h := RoofPieces._piece_h(pm, p.x, p.y)
			if h > best_h:
				best_h = h
				host = pm
	if host.is_empty():
		res["error"] = "Click on a roof slope to put a dormer there"
		return res
	# the slope: the host plane that is the surface at p, downhill = the front
	var grad := Vector2.ZERO
	var low := INF
	for q: Dictionary in host["planes"]:
		var hq := float(q["c"]) + float(q["gx"]) * p.x + float(q["gz"]) * p.y
		if hq < low:
			low = hq
			grad = Vector2(float(q["gx"]), float(q["gz"]))
	if grad.length() < 0.05:
		res["error"] = "That part of the roof is flat"
		return res
	var f := -grad.normalized()
	var w := clampf(float(opts.get("w", DORMER_W)), 0.8, 4.0)
	var pitch := clampf(float(opts.get("pitch", DORMER_PITCH)), 15.0, 55.0)
	var h0 := RoofPieces.host_height_at(m, p)
	var limit := float(host["apex"]) - DORMER_BELOW_RIDGE
	var wall := clampf(float(opts.get("wall", DORMER_WALL_M)), DORMER_MIN_WALL, 3.0)
	var rise := (w * 0.5) * tan(deg_to_rad(pitch))
	var e_d := h0 + wall
	var tries := 0
	while e_d + rise > limit and tries < 3:
		# lower the wall, then the pitch
		if e_d - h0 > DORMER_MIN_WALL + 1e-6:
			e_d = maxf(h0 + DORMER_MIN_WALL, limit - rise)
		else:
			pitch = maxf(pitch - 6.0, 15.0)
			rise = (w * 0.5) * tan(deg_to_rad(pitch))
		tries += 1
	if e_d + rise > limit + 1e-6 or e_d - h0 < DORMER_MIN_WALL - 1e-6:
		res["error"] = "The roof is too low there for a dormer"
		return res
	var apex := e_d + rise
	# back along the slope until the host roof reaches the dormer's ridge
	var back := -f
	var need := -1.0
	var tt := 0.0
	while tt <= 14.0:
		var q := p + back * tt
		if RoofPieces.host_height_at(m, q) >= apex + 0.02:
			need = tt
			break
		tt += 0.05
	if need < 0.0:
		res["error"] = "The slope is not long enough for a dormer there"
		return res
	var depth := maxf(float(opts.get("depth", 0.0)), need + 0.3)
	var dp := RoofPieces.defaults()
	dp["id"] = fresh_id(out)
	var a := p + back * depth
	dp["a"] = [a.x, a.y]
	dp["b"] = [p.x, p.y]
	dp["w"] = [w * 0.5, w * 0.5]
	dp["pitch"] = [pitch, pitch]
	dp["ends"] = ["join", "gable"]
	dp["eave_m"] = DORMER_EAVE_M
	dp["kind"] = "dormer"
	dp["base_y"] = e_d
	dp["auto"] = false
	var hp := get_piece(out, str(host["id"]))
	if hp.has("storey"):
		dp["storey"] = hp["storey"]
	# the dormer, eaves and all, has to stand inside its host's region
	var test := RoofPieces.normalize([dp.duplicate(true)])
	var front: PackedVector2Array = RoofPieces.region_poly(test[0])
	var bad := false
	for c: Vector2 in front:
		# the back corners may run past the host's ridge; the front ones may not leave it
		if (c - p).dot(f) > -0.01 and not RoofPieces._covers(host, c.x, c.y, 0.02):
			bad = true
	if bad:
		res["error"] = "Too close to the eave for a dormer: click higher up the slope"
		return res
	out.append(dp)
	res["pieces"] = RoofPieces.normalize(out)
	res["id"] = str(dp["id"])
	res["ok"] = true
	return res
