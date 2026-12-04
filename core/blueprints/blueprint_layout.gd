class_name BlueprintLayout
extends RefCounted

## Where a blueprint's repeated buildings stand (F-041 P16): a radial ring
## round a hub, rows, or a cluster, instead of the positions the design was
## drawn with. Pure: positions are metres east / south of the blueprint's
## origin (the design's own frame, before the blueprint is turned), and
## anything the world puts in the way is asked through a `blocked(offset,
## reach) -> bool` callable the caller builds.
##
## The set that moves is every twin entry with a dome over it (`with_dome`:
## the greenhouses) or flagged `"layout": true`. Everything else keeps its
## place, and the ring is made wide enough to clear it.

const KIND_DESIGN := "design"    # the design's own positions
const KIND_RADIAL := "radial"
const KIND_ROWS := "rows"
const KIND_CLUSTER := "cluster"
const KINDS := [KIND_DESIGN, KIND_RADIAL, KIND_ROWS, KIND_CLUSTER]
const LABELS := {KIND_DESIGN: "As drawn", KIND_RADIAL: "Ring", KIND_ROWS: "Rows", KIND_CLUSTER: "Cluster"}

const GAP_M := 3.0               # between two buildings of the set, and round the rest
const DOME_REACH_M := 10.5       # a 20 m greenhouse dome, half its width + a little
const BED_REACH_M := 4.0
const PUSH_STEP_M := 2.0         # a blocked ring spot moves outward this far at a time
const PUSH_MAX_M := 30.0
const CLUSTER_TRIES := 14        # candidate spots per building


## The direction of `v` turned `turn_deg` about the vertical, the way a prop's
## yaw turns its model (Godot's rotation about +Y): (x, z) -> (x cos + z sin,
## -x sin + z cos).
static func rotate(v: Vector2, turn_deg: float) -> Vector2:
	var a := deg_to_rad(turn_deg)
	return Vector2(v.x * cos(a) + v.y * sin(a), -v.x * sin(a) + v.y * cos(a))


## The yaw (degrees) that turns a model's +Z toward `to`.
static func yaw_toward(to: Vector2) -> float:
	return rad_to_deg(atan2(to.x, to.y))


## How far out n buildings `spacing` apart (centre to centre) stand on a ring.
static func ring_radius(n: int, spacing: float) -> float:
	if n <= 1:
		return 0.0
	return spacing / (2.0 * sin(PI / float(n)))


## n spots on a ring of radius `r` round `hub`, from `start_deg` (0 = south,
## +Z, turning like a yaw). A spot `blocked` pushes outward along its spoke;
## one still blocked past PUSH_MAX_M is kept and marked.
## Each pose: {pos: Vector2, yaw: float (facing the hub), blocked: bool}.
static func radial(n: int, r: float, hub: Vector2 = Vector2.ZERO, start_deg: float = 0.0,
		blocked: Callable = Callable(), reach: float = 0.0) -> Array:
	var out: Array = []
	for k in n:
		var dir := rotate(Vector2(0.0, 1.0), start_deg + 360.0 * float(k) / float(maxi(n, 1)))
		var rr := r
		var hit := _is_blocked(blocked, hub + dir * rr, reach)
		while hit and rr < r + PUSH_MAX_M:
			rr += PUSH_STEP_M
			hit = _is_blocked(blocked, hub + dir * rr, reach)
		var p := hub + dir * rr
		out.append({"pos": p, "yaw": yaw_toward(hub - p), "blocked": hit})
	return out


## n spots on a grid of `cols` columns, `pitch` apart, the first at `origin`;
## a blocked cell is skipped (the next free one takes its building). Every
## building faces `face`.
static func rows(n: int, cols: int, pitch: Vector2, origin: Vector2, face: Vector2 = Vector2.ZERO,
		blocked: Callable = Callable(), reach: float = 0.0) -> Array:
	var out: Array = []
	var c := maxi(cols, 1)
	var cell := 0
	var limit := n * 4 + 16
	while out.size() < n and cell < limit:
		var p := origin + Vector2(float(cell % c) * pitch.x, floorf(float(cell) / float(c)) * pitch.y)
		cell += 1
		if _is_blocked(blocked, p, reach):
			continue
		out.append({"pos": p, "yaw": yaw_toward(face - p), "blocked": false})
	# Not enough free cells: the rest go on the next cells anyway, marked.
	while out.size() < n:
		var p2 := origin + Vector2(float(cell % c) * pitch.x, floorf(float(cell) / float(c)) * pitch.y)
		cell += 1
		out.append({"pos": p2, "yaw": yaw_toward(face - p2), "blocked": true})
	return out


## n spots in a loose cluster round `centre`, no two closer than `spacing`:
## candidates down a sunflower spiral with a hashed jitter, the first that
## clears every earlier spot and the world. Deterministic for a seed.
static func cluster(n: int, spacing: float, seed: int, centre: Vector2, face: Vector2 = Vector2.ZERO,
		blocked: Callable = Callable(), reach: float = 0.0) -> Array:
	var out: Array = []
	var golden := PI * (3.0 - sqrt(5.0))
	var c := spacing * 0.62
	var k := 0
	var limit := n * CLUSTER_TRIES + 32
	while out.size() < n and k < limit:
		var r := c * sqrt(float(k) + 0.5)
		var a := float(k) * golden
		var jx := (NpcHash.unit01(str(seed), "bpx%d" % k) - 0.5) * spacing * 0.5
		var jz := (NpcHash.unit01(str(seed), "bpz%d" % k) - 0.5) * spacing * 0.5
		var p := centre + Vector2(cos(a), sin(a)) * r + Vector2(jx, jz)
		k += 1
		var clear := true
		for q in out:
			if ((q as Dictionary)["pos"] as Vector2).distance_to(p) < spacing:
				clear = false
				break
		if not clear or _is_blocked(blocked, p, reach):
			continue
		out.append({"pos": p, "yaw": yaw_toward(face - p), "blocked": false})
	return out


## How many pairs of poses stand closer than `spacing`.
static func overlaps(poses: Array, spacing: float) -> int:
	var n := 0
	for i in poses.size():
		for j in range(i + 1, poses.size()):
			if ((poses[i] as Dictionary)["pos"] as Vector2).distance_to((poses[j] as Dictionary)["pos"]) < spacing - 0.001:
				n += 1
	return n


static func _is_blocked(blocked: Callable, p: Vector2, reach: float) -> bool:
	return blocked.is_valid() and bool(blocked.call(p, reach))


## Does this twin entry belong to the set a layout moves?
static func moves(tw: Dictionary) -> bool:
	return tw.has("with_dome") or bool(tw.get("layout", false))


static func reach_of(tw: Dictionary) -> float:
	return DOME_REACH_M if tw.has("with_dome") else BED_REACH_M


## The layout record filled in: {kind, start_deg, radius (0 = auto), spacing
## (0 = auto), cols (0 = auto), seed}.
static func resolve(layout: Variant) -> Dictionary:
	var d: Dictionary = layout if layout is Dictionary else {}
	var kind := str(d.get("kind", KIND_DESIGN))
	if not KINDS.has(kind):
		kind = KIND_DESIGN
	return {"kind": kind, "start_deg": float(d.get("start_deg", 0.0)),
		"radius": maxf(float(d.get("radius", 0.0)), 0.0), "spacing": maxf(float(d.get("spacing", 0.0)), 0.0),
		"cols": maxi(int(d.get("cols", 0)), 0), "seed": int(d.get("seed", 1))}


## The design with its moving set laid out by `layout` (a copy; the design's
## own positions when the kind is "design" or nothing moves).
## Returns {design, poses, kind, hub, radius, spacing, blocked (count)}.
static func apply(design: Dictionary, layout: Variant, blocked: Callable = Callable()) -> Dictionary:
	var lay := resolve(layout)
	var d: Dictionary = design.duplicate(true)
	var out := {"design": d, "poses": [], "kind": lay["kind"], "hub": Vector2.ZERO, "radius": 0.0,
		"spacing": 0.0, "blocked": 0}
	if str(lay["kind"]) == KIND_DESIGN:
		return out
	var world: Dictionary = d.get("world", {})
	var twins: Array = world.get("twins", [])
	var counts := {}
	for nd: Dictionary in (d.get("nodes", []) as Array):
		counts[str(nd.get("id", ""))] = maxi(int(nd.get("count", 1)), 1)
	var movers: Array = []   # twin indices
	var n := 0
	var reach := 0.0
	for i in twins.size():
		var tw: Dictionary = twins[i]
		if moves(tw) and int(counts.get(str(tw.get("node", "")), 0)) > 0:
			movers.append(i)
			n += int(counts[str(tw["node"])])
			reach = maxf(reach, reach_of(tw))
	if movers.is_empty():
		out["kind"] = KIND_DESIGN
		return out
	var spacing := float(lay["spacing"]) if float(lay["spacing"]) > 0.0 else 2.0 * reach + GAP_M
	# What stays: its outline (the box) and how far it reaches from the hub.
	var core := core_rect(d)
	var far := 0.0
	for s in shapes(d, false):
		var sd: Dictionary = s
		far = maxf(far, (sd["at"] as Vector2).length() + float(sd["reach"]))
	var face := Vector2.ZERO
	# Rows and a cluster stand outside the rest of the camp, and off the world.
	var keep_out := core.grow(reach + GAP_M * 0.5)
	var outside := func(p: Vector2, rch: float) -> bool:
		return keep_out.has_point(p) or _is_blocked(blocked, p, rch)
	var poses: Array = []
	match str(lay["kind"]):
		KIND_RADIAL:
			var r := float(lay["radius"])
			if r <= 0.0:
				r = maxf(ring_radius(n, spacing), far + reach + GAP_M)
			poses = radial(n, r, Vector2.ZERO, float(lay["start_deg"]), blocked, reach)
			out["radius"] = r
		KIND_ROWS:
			var cols := int(lay["cols"])
			if cols <= 0:
				cols = maxi(int(ceil(sqrt(float(n) * 1.6))), 1)
			var width := float(cols - 1) * spacing
			var start := Vector2(-width * 0.5, core.end.y + GAP_M + reach)
			poses = rows(n, cols, Vector2(spacing, spacing), start, face, outside, reach)
		KIND_CLUSTER:
			var spread := spacing * 0.62 * sqrt(float(n)) + reach
			var centre := Vector2(0.0, core.end.y + GAP_M + spread)
			poses = cluster(n, spacing, int(lay["seed"]), centre, face, outside, reach)
	# Hand the poses back to the entries, in their order.
	var k := 0
	for i in movers:
		var tw2: Dictionary = twins[i]
		var c := int(counts[str(tw2["node"])])
		var pos_list: Array = []
		for j in c:
			if k < poses.size():
				var p: Vector2 = (poses[k] as Dictionary)["pos"]
				pos_list.append([snappedf(p.x, 0.01), snappedf(p.y, 0.01)])
			k += 1
		tw2["positions"] = pos_list
		tw2["face_centre"] = true
		twins[i] = tw2
	world["twins"] = twins
	d["world"] = world
	var nb := 0
	for p2 in poses:
		if bool((p2 as Dictionary).get("blocked", false)):
			nb += 1
	out["poses"] = poses
	out["spacing"] = spacing
	out["blocked"] = nb
	return out


## Everything a blueprint places, in its own frame (metres east / south of
## its origin), as simple shapes: {part twin | dome | pv | prop | space, node,
## at: Vector2, reach (a disc's radius, a box's half diagonal), size: Vector2
## (a box; 0 for a disc), moving: bool}. `with_movers` false leaves out the
## set a layout moves (what a ring has to clear).
static func shapes(design: Dictionary, with_movers: bool = true) -> Array:
	var out: Array = []
	var world: Dictionary = design.get("world", {})
	var counts := {}
	for nd: Dictionary in (design.get("nodes", []) as Array):
		counts[str(nd.get("id", ""))] = maxi(int(nd.get("count", 1)), 1)
	for tw: Dictionary in (world.get("twins", []) as Array):
		var mv := moves(tw)
		if mv and not with_movers:
			continue
		var c := int(counts.get(str(tw.get("node", "")), 0))
		var r := reach_of(tw)
		for i in c:
			var o: Array = SiteBlueprintApplier.twin_offset(tw, i)
			out.append({"part": "dome" if tw.has("with_dome") else "twin", "node": str(tw.get("node", "")),
				"at": Vector2(float(o[0]), float(o[1])), "reach": r, "size": Vector2.ZERO, "moving": mv})
	for pv: Dictionary in (world.get("pv", []) as Array):
		var a: Array = pv.get("at", [0, 0])
		var size := Vector2(float(pv.get("cols", 9)) * 1.1 + 1.0, float(pv.get("rows", 2)) * 2.1 + 1.0)
		out.append({"part": "pv", "node": str(pv.get("solar", "")), "at": Vector2(float(a[0]), float(a[1])),
			"reach": size.length() * 0.5, "size": size, "moving": false})
	for pr: Dictionary in (world.get("props", []) as Array):
		var a2: Array = pr.get("at", [0, 0])
		out.append({"part": "prop", "node": str(pr.get("model", "")), "at": Vector2(float(a2[0]), float(a2[1])),
			"reach": BED_REACH_M, "size": Vector2.ZERO, "moving": false})
	for s: Dictionary in (design.get("spaces", []) as Array):
		var a3: Array = s.get("at", [0, 0])
		var sz: Array = s.get("size", [4, 4])
		var v := Vector2(float(sz[0]), float(sz[1]))
		out.append({"part": "space", "node": str(s.get("type", "")), "at": Vector2(float(a3[0]), float(a3[1])),
			"reach": v.length() * 0.5, "size": v, "moving": false})
	return out


## The box (own frame) round everything a layout does NOT move.
static func core_rect(design: Dictionary) -> Rect2:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for s in shapes(design, false):
		var sd: Dictionary = s
		var p: Vector2 = sd["at"]
		var h: Vector2 = (sd["size"] as Vector2) * 0.5 if (sd["size"] as Vector2) != Vector2.ZERO \
				else Vector2(float(sd["reach"]), float(sd["reach"]))
		lo = Vector2(minf(lo.x, p.x - h.x), minf(lo.y, p.y - h.y))
		hi = Vector2(maxf(hi.x, p.x + h.x), maxf(hi.y, p.y + h.y))
	if lo.x == INF:
		return Rect2()
	return Rect2(lo, hi - lo)
