class_name HouseZones
extends RefCounted

## Where a service run may hide in a house (F-043 Phase 7): inside the wall
## cavities, under the floor and above the ceiling. Pure, autoload-free.
##
## Frame: the house's own (plan x, z; y up with storey 0's floor at 0), the same
## frame the plan and the interior builder use. A zone is
##   {min: Vector3, max: Vector3, f: float, kind: "wall" | "floor" | "attic",
##    storey: int, wall?: String}
## ConduitRunSolver takes the list (`zones`) and costs a stretch of run
## inside a zone at f x its length and one in room air at `air_mult` x, which
## is what pulls a wire into a wall instead of across a room.
##
## What is a zone:
##   wall   the cavity of every axis-aligned wall of every storey: its centre
##          plane, width = thickness minus a drywall sheet each side, from the
##          floor to the storey's ceiling. A wall at an angle gets none (v1).
##   floor  the joist space under a storey: [storey_y - joist, storey_y] over the
##          outline inset by the outer wall. A slab-on-grade ground floor has
##          none (its runs go up the walls and through the ceiling). The same
##          space is the CEILING zone of the storey below.
##   attic  over the top storey's ceiling, up to ATTIC_DEPTH_M and never within
##          ATTIC_CLEAR_M of the roof's underside, over the outline inset
##          ATTIC_INSET_M from the eaves. Cut in cells so it follows the roof.

const DRYWALL_M := 0.013
const ZONE_F := 0.5                   ## cost of a metre inside a zone
const AIR_MULT := 4.0                 ## cost of a metre in room air
const WALL_CROSS_M := 0.5             ## a run through a wall across its thickness
const ATTIC_DEPTH_M := 1.0
const ATTIC_INSET_M := 0.6
const ATTIC_CLEAR_M := 0.3
const ROOF_T_M := 0.15                ## roof surface down to its underside
const ATTIC_CELL_M := 1.5
const ATTIC_MIN_H := 0.45             ## a cell lower than this is no place for a run
const AXIS_TOL_M := 0.004             ## a wall is on an axis when its ends line up this well
const CRAWL_FOUNDATIONS := ["stem", "piers", "crawl"]
const DRAIN_SLOPE := 0.0208           ## 1/4 inch per foot, IPC 704.1
const DRAIN_DESIGN := 0.0230          ## what a drain run is drawn to: a margin over the code, so the run's own length (its stubs) still reads over 2.08 %
const FT2_PER_M2 := 10.7639
const DUCT_NOTE := "Sized by rule of thumb until the house has a thermal model (F-007)."
## Round duct, CFM at 800 fpm (ASHRAE velocity guide for branch ducts).
const DUCT_CFM := {4: 70.0, 6: 157.0, 8: 279.0}


# --- zones -------------------------------------------------------------------

## The roof SURFACE height at a plan point (NAN = no roof there) of a spec's
## house, as the shell draws it: the top storey's loop, its wall height and
## pitch. Without a spec this is an empty Callable (the attic is then
## ATTIC_DEPTH_M deep everywhere).
static func roof_fn_for(spec: Dictionary, doc: Dictionary) -> Callable:
	if spec.is_empty() or doc.is_empty():
		return Callable()
	var top := HouseDoc.count(doc) - 1
	var loop := HouseDoc.storey_footprint(doc, top)
	if loop.size() < 3:
		return Callable()
	var shape := str(spec.get("roof_shape", "gabled"))
	var pitch := float(spec.get("roof_pitch_deg", BuildingBuilder.DEFAULT_GABLED_ANGLE_DEG))
	var roof := {"shape": shape, "angle_deg": pitch, "source": "user"}
	var wall_m := HouseDoc.level_h(doc, top) + HouseDoc.PLATE_M
	roof["wall_m"] = wall_m
	var pcs: Array = RoofPieces.for_storey(spec["roof_pieces"], top, HouseDoc.count(doc)) \
		if spec.get("roof_pieces") is Array else []
	if not pcs.is_empty():
		roof = {"shape": "pieces", "pieces": RoofPieces.normalize(pcs), "source": "user", "wall_m": wall_m}
	var height_m := wall_m + BuildingBuilder.roof_rise_m(roof, loop)
	var base_y := HouseDoc.storey_y(doc, top)
	return func(p: Vector2) -> float:
		var rp := BuildingBuilder.roof_plane_at(loop, roof, height_m, base_y, p)
		return float(rp.get("y", NAN)) if not rp.is_empty() else NAN


## The zones of a house. `roof_fn` is roof_fn_for(...) (or empty); `foundation`
## the spec's: crawl space, stem wall and piers have a floor zone under storey 0.
static func zones(doc: Dictionary, roof_fn: Callable = Callable(), foundation: String = "slab") -> Array:
	var out: Array = []
	var n := HouseDoc.count(doc)
	for si in n:
		var plan := HouseDoc.storey(doc, si)
		var y0 := HouseDoc.storey_y(doc, si)
		var y1 := HouseDoc.ceiling_y(doc, si)
		var ids: Array = (plan["walls"] as Dictionary).keys()
		ids.sort()
		for wid: String in ids:
			var w: Dictionary = plan["walls"][wid]
			var a := HousePlan.pos(plan, str(w["a"]))
			var b := HousePlan.pos(plan, str(w["b"]))
			var half := maxf(float(w["t"]) * 0.5 - DRYWALL_M, 0.02)
			var lo := Vector2(minf(a.x, b.x), minf(a.y, b.y))
			var hi := Vector2(maxf(a.x, b.x), maxf(a.y, b.y))
			if absf(a.x - b.x) <= AXIS_TOL_M:
				var cx := (a.x + b.x) * 0.5
				out.append({"min": Vector3(cx - half, y0, lo.y), "max": Vector3(cx + half, y1, hi.y),
					"f": ZONE_F, "kind": "wall", "storey": si, "wall": wid})
			elif absf(a.y - b.y) <= AXIS_TOL_M:
				var cz := (a.y + b.y) * 0.5
				out.append({"min": Vector3(lo.x, y0, cz - half), "max": Vector3(hi.x, y1, cz + half),
					"f": ZONE_F, "kind": "wall", "storey": si, "wall": wid})
		# The joist space under this storey's floor.
		var floor_here := si > 0 or CRAWL_FOUNDATIONS.has(foundation)
		if floor_here:
			var jo := float(plan.get("joist_m", HousePlan.JOIST_M))
			var loop := _inset(HouseDoc.storey_footprint(doc, si), _outer_t(plan))
			for r: Rect2 in rects(loop):
				out.append({"min": Vector3(r.position.x, y0 - jo, r.position.y),
					"max": Vector3(r.end.x, y0, r.end.y), "f": ZONE_F, "kind": "floor", "storey": si})
	if bool((doc.get("attic", {}) as Dictionary).get("zone", true)):
		var top := n - 1
		var ceil_y := HouseDoc.ceiling_y(doc, top)
		var tloop := _inset(HouseDoc.storey_footprint(doc, top), ATTIC_INSET_M)
		var vnets: Array = HouseVault.vault_nets(doc)         # no attic over a vaulted room
		for r: Rect2 in rects(tloop):
			for cell: Rect2 in _cells(r, ATTIC_CELL_M):
				if not vnets.is_empty() and HouseVault.under_vault(vnets, cell.get_center()):
					continue
				var top_y := ceil_y + ATTIC_DEPTH_M
				if roof_fn.is_valid():
					for p: Vector2 in _sample_pts(cell):
						var ry := float(roof_fn.call(p))
						if is_finite(ry):
							top_y = minf(top_y, ry - ROOF_T_M - ATTIC_CLEAR_M)
				if top_y - ceil_y < ATTIC_MIN_H:
					continue
				out.append({"min": Vector3(cell.position.x, ceil_y, cell.position.y),
					"max": Vector3(cell.end.x, top_y, cell.end.y), "f": ZONE_F, "kind": "attic", "storey": top})
	return out


## A key that moves only when the walls, levels or roof the zones come from do
## (never when a fixture is added), so a run is solved once per house shape.
static func key_of(doc: Dictionary, spec: Dictionary = {}) -> int:
	var parts: Array = []
	for si in HouseDoc.count(doc):
		var plan := HouseDoc.storey(doc, si)
		var ws: Array = []
		var ids: Array = (plan["walls"] as Dictionary).keys()
		ids.sort()
		for wid: String in ids:
			var w: Dictionary = plan["walls"][wid]
			ws.append([wid, HousePlan.pos(plan, str(w["a"])), HousePlan.pos(plan, str(w["b"])),
				snappedf(float(w["t"]), 0.001)])
		parts.append([ws, plan.get("level_h"), plan.get("joist_m")])
	parts.append(str(spec.get("roof_shape", "")))
	parts.append(snappedf(float(spec.get("roof_pitch_deg", 0.0)), 0.1))
	parts.append(str(spec.get("foundation", "slab")))
	if spec.get("roof_pieces") is Array and not (spec["roof_pieces"] as Array).is_empty():
		parts.append(JSON.stringify(spec["roof_pieces"]))
	parts.append((doc.get("attic", {}) as Dictionary).get("zone", true))
	if HouseVault.has_any(doc):
		for v: Dictionary in HouseVault.vaulted_rooms(doc):
			parts.append([v["set"], v["room"]["net"]])
		for ar: Dictionary in HouseVault.areas(doc):
			parts.append([ar["set"], ar["poly"]])
	return parts.hash()


## Extra grid lines for the solver: a wall's centre plane in x or z, and a
## height line mid-way in each floor space and low in the attic.
static func lines(doc: Dictionary, zs: Array) -> Dictionary:
	var xs: Array = []
	var zl: Array = []
	var ys: Array = []
	for z: Dictionary in zs:
		var mn: Vector3 = z["min"]
		var mx: Vector3 = z["max"]
		match str(z["kind"]):
			"wall":
				if mx.x - mn.x < mx.z - mn.z:
					_add_unique(xs, (mn.x + mx.x) * 0.5)
				else:
					_add_unique(zl, (mn.z + mx.z) * 0.5)
			"floor":
				_add_unique(ys, (mn.y + mx.y) * 0.5)
			"attic":
				_add_unique(ys, mn.y + 0.25)
	return {"x": xs, "y": ys, "z": zl}


static func _add_unique(arr: Array, v: float) -> void:
	for e: Variant in arr:
		if absf(float(e) - v) < 0.02:
			return
	arr.append(v)


## The smallest f of a list (the solver scales its heuristic by it).
static func min_f(zs: Array) -> float:
	var m := 1.0
	for z: Dictionary in zs:
		m = minf(m, float(z["f"]))
	return m


## Is a point inside a zone (grown by `tol`)? The first zone found, or {}.
static func zone_at(zs: Array, p: Vector3, tol: float = 0.0) -> Dictionary:
	for z: Dictionary in zs:
		var mn: Vector3 = z["min"]
		var mx: Vector3 = z["max"]
		if p.x >= mn.x - tol and p.x <= mx.x + tol and p.y >= mn.y - tol and p.y <= mx.y + tol \
				and p.z >= mn.z - tol and p.z <= mx.z + tol:
			return z
	return {}


## The share of a polyline's length that lies inside zones (by sample every
## 5 cm, each point allowed `tol` of slack).
static func share_inside(corners: PackedVector3Array, zs: Array, tol: float = 0.05) -> float:
	var total := 0.0
	var inside := 0.0
	for i in range(corners.size() - 1):
		var a := corners[i]
		var b := corners[i + 1]
		var len := a.distance_to(b)
		if len < 1e-6:
			continue
		var steps := maxi(int(ceil(len / 0.05)), 1)
		for s in steps:
			var p := a.lerp(b, (float(s) + 0.5) / float(steps))
			var seg := len / float(steps)
			total += seg
			if not zone_at(zs, p, tol).is_empty():
				inside += seg
	return inside / total if total > 0.0 else 1.0


# --- drains -------------------------------------------------------------------

## Lowers the corners of a run that flows from its first point to its last so
## every leg falls at least `slope` over its plan length (a leg never climbs).
## The first point stays where it is (the drain); the last drops to meet the
## fall (the run joins the stack's vertical pipe wherever it arrives). {corners, ok: every leg meets the slope, worst: the smallest fall of
## a leg (m per m, a vertical leg counts as steep), out_m: how much of the run
## ends up outside every zone}.
static func slope_drain(corners: PackedVector3Array, slope: float = DRAIN_SLOPE,
		zs: Array = []) -> Dictionary:
	var out := PackedVector3Array()
	var n := corners.size()
	if n < 2:
		return {"corners": corners, "ok": true, "worst": INF, "out_m": 0.0}
	out.append(corners[0])
	for i in range(1, n):
		var p := corners[i]
		var prev := out[i - 1]
		var lh := Vector2(p.x - prev.x, p.z - prev.z).length()
		p.y = minf(p.y, prev.y - slope * lh)
		out.append(p)
	var ok := true
	var worst := INF
	for i in range(1, n):
		var lh := Vector2(out[i].x - out[i - 1].x, out[i].z - out[i - 1].z).length()
		var drop := out[i - 1].y - out[i].y
		if lh < 1e-4:
			if drop < -1e-6:
				ok = false
			continue
		var fall := drop / lh
		worst = minf(worst, fall)
		if fall < slope - 1e-6:
			ok = false
	var out_m := 0.0
	if not zs.is_empty():
		out_m = (1.0 - share_inside(out, zs, 0.02)) * _length(out)
	return {"corners": out, "ok": ok, "worst": worst, "out_m": out_m}


static func _length(c: PackedVector3Array) -> float:
	var s := 0.0
	for i in range(c.size() - 1):
		s += c[i].distance_to(c[i + 1])
	return s


# --- ducts -----------------------------------------------------------------------

## Airflow a room wants by the rule of thumb: about 1 CFM per ft2.
static func duct_cfm(room_m2: float) -> float:
	return maxf(room_m2, 0.0) * FT2_PER_M2


## The round duct size (in) that carries `cfm` at 800 fpm: 4, 6 or 8; past
## the largest the room wants more than one register (`registers`).
static func duct_size_in(cfm: float) -> float:
	for s: int in [4, 6, 8]:
		if cfm <= float(DUCT_CFM[s]):
			return float(s)
	return 8.0


static func duct_registers(cfm: float) -> int:
	return maxi(int(ceil(cfm / float(DUCT_CFM[8]))), 1)


# --- geometry helpers ------------------------------------------------------------

static func _outer_t(plan: Dictionary) -> float:
	var t := 0.0
	for wid: String in HousePlan.outer_walls(plan):
		t = maxf(t, float(plan["walls"][wid]["t"]))
	return t if t > 0.0 else HousePlan.EXT_T


## A polygon moved in by `d` (the biggest piece when it splits).
static func _inset(poly: PackedVector2Array, d: float) -> PackedVector2Array:
	if poly.size() < 3:
		return poly
	var res := Geometry2D.offset_polygon(poly, -d, Geometry2D.JOIN_MITER)
	var best := PackedVector2Array()
	var best_a := 0.0
	for r: PackedVector2Array in res:
		var a := absf(HouseGeo.area(r))
		if a > best_a:
			best_a = a
			best = r
	return best


## A polygon cut into rectangles by horizontal slabs between its distinct z
## values (exact for a rectilinear plan, close for the rest); vertically
## adjacent slabs with the same x span merge.
static func rects(poly: PackedVector2Array) -> Array:
	var out: Array = []
	if poly.size() < 3:
		return out
	var zs: Array = []
	for p: Vector2 in poly:
		_add_unique(zs, p.y)
	zs.sort()
	var n := poly.size()
	for i in range(zs.size() - 1):
		var z0 := float(zs[i])
		var z1 := float(zs[i + 1])
		if z1 - z0 < 0.02:
			continue
		var zm := (z0 + z1) * 0.5
		var xs: Array = []
		for k in n:
			var a := poly[k]
			var b := poly[(k + 1) % n]
			if (a.y <= zm and b.y > zm) or (b.y <= zm and a.y > zm):
				var t := (zm - a.y) / (b.y - a.y)
				xs.append(a.x + (b.x - a.x) * t)
		xs.sort()
		for j in range(0, xs.size() - 1, 2):
			var x0 := float(xs[j])
			var x1 := float(xs[j + 1])
			if x1 - x0 < 0.02:
				continue
			var merged := false
			for r_i in range(out.size() - 1, -1, -1):
				var r: Rect2 = out[r_i]
				if absf(r.end.y - z0) < 1e-4 and absf(r.position.x - x0) < 1e-4 and absf(r.end.x - x1) < 1e-4:
					out[r_i] = Rect2(r.position, Vector2(r.size.x, z1 - r.position.y))
					merged = true
					break
			if not merged:
				out.append(Rect2(Vector2(x0, z0), Vector2(x1 - x0, z1 - z0)))
	return out


static func _cells(r: Rect2, step: float) -> Array:
	var out: Array = []
	var nx := maxi(int(ceil(r.size.x / step)), 1)
	var nz := maxi(int(ceil(r.size.y / step)), 1)
	var w := r.size.x / float(nx)
	var h := r.size.y / float(nz)
	for i in nx:
		for j in nz:
			out.append(Rect2(r.position + Vector2(w * i, h * j), Vector2(w, h)))
	return out


static func _sample_pts(c: Rect2) -> Array:
	return [c.position, Vector2(c.end.x, c.position.y), c.end, Vector2(c.position.x, c.end.y), c.get_center()]
