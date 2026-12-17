class_name HouseNav
extends RefCounted

## An edited house as navigation data (F-043 Phase 6b). Pure, autoload-free.
##
## The grid's layer k is storey k (layer 0 = the ground floor = the terrain).
##   * every wall of a storey is a blocked BAND on that storey's layer, with a
##     gap at each doorway (HouseInteriorBuilder.door_gaps);
##   * the floor of storey k >= 1 is a walkable surface on layer k (the plan's
##     outer loop minus its voids), at the storey's height above the house;
##   * a stair from storey k-1 to k is a ramp of cells on layer k whose heights
##     follow the stair; the layer below is blocked under the stair where it
##     stands higher than UNDER_STAIR_M, and a margin beside it is blocked on
##     both layers, so nobody hops onto a stair from the side.
## A stair's cells take the place of the upper floor's cells over its lower
## part (a layer holds one surface a cell); the part that is under the slab.
## At most NpcNavGrid.MAX_LAYERS storeys are navigable (the third is the last).
##
## Frame: `xf` is the placed house's Transform3D (plan x, z are its x, z).

const WALL_BAND_M := 0.4
const GAP_PAD_M := 0.05
const GAP_DEPTH_M := 0.55
const UNDER_STAIR_M := 0.3
const MARGIN_M := 0.5
const FLIGHT_PAD_M := 0.1
## A spiral is a handful of cells on a 0.75 m grid, one height each, so its
## navigable ring is wider than the stair (the cells round it take the ramp
## height of their angle): inner/outer radius in metres.
const SPIRAL_NAV_R := 1.5
const SPIRAL_POST_NAV_R := 0.45
const RAMP_DROP_M := 0.05
const FLOOR_FAR_M := 1.0   ## a floor cell this far above a stair beside it is not walkable


static func layers_of(doc: Dictionary) -> int:
	return mini(HouseDoc.count(doc), NpcNavGrid.MAX_LAYERS)


static func world_xz(xf: Transform3D, p: Vector2) -> Vector2:
	var w := xf * Vector3(p.x, 0.0, p.y)
	return Vector2(w.x, w.z)


static func local_xz(xf: Transform3D, w: Vector2) -> Vector2:
	var l := xf.affine_inverse() * Vector3(w.x, xf.origin.y, w.y)
	return Vector2(l.x, l.z)


static func world_poly(xf: Transform3D, poly: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in poly:
		out.append(world_xz(xf, p))
	return out


# --- stairs ---------------------------------------------------------------------

## Height (above the lower floor) of the stair's walkable surface at plan point
## p, or NAN when p is off it. `pad` grows the stair sideways.
static func stair_height(sol: Dictionary, p: Vector2, pad: float = FLIGHT_PAD_M) -> float:
	if sol.is_empty():
		return NAN
	if str(sol.get("shape", "")) == "spiral":
		var sp: Dictionary = sol["spiral"]
		var c: Vector2 = sp["centre"]
		var r := maxf(float(sp["radius"]), SPIRAL_NAV_R) + pad - FLIGHT_PAD_M
		var d := p.distance_to(c)
		if d > r or d < SPIRAL_POST_NAV_R:
			return NAN
		var sgn := float(sp["turn_sgn"])
		var a0 := float(sp["start_deg"])
		var td := float(sp["tread_deg"])
		var riser := float(sol["riser"])
		var n := int(sol["n"])
		var ang := wrapf(rad_to_deg((p - c).angle()) - a0, 0.0, 360.0) if sgn > 0.0 \
			else wrapf(-(rad_to_deg((p - c).angle()) - a0), 0.0, 360.0)
		# Tread index along the turn; beyond the last tread the top.
		var f := ang / maxf(td, 1.0)
		var h := clampf(f * riser, 0.0, float(n - 1) * riser)
		return h - RAMP_DROP_M
	var tread := float(sol["tread"])
	var w := float(sol["width"])
	for f: Dictionary in sol["flights"]:
		var foot: Vector2 = f["foot"]
		var dir: Vector2 = f["dir"]
		var run := float(f["run"])
		var d2 := p - foot
		var s := d2.dot(dir)
		var lat := d2.dot(Vector2(-dir.y, dir.x))
		if absf(lat) <= w * 0.5 + pad and s >= -tread - pad and s <= run + pad:
			var t := clampf((s + tread) / maxf(run + tread, 1e-4), 0.0, 1.0)
			return lerpf(float(f["y0"]), float(f["y1"]), t) - RAMP_DROP_M
	for l: Dictionary in sol["landings"]:
		var poly: PackedVector2Array = l["poly"]
		if pad > FLIGHT_PAD_M:
			var grown := Geometry2D.offset_polygon(poly, pad - FLIGHT_PAD_M)
			if grown.is_empty() or not Geometry2D.is_point_in_polygon(p, grown[0]):
				continue
		elif not Geometry2D.is_point_in_polygon(p, poly):
			continue
		return float(l["y"]) - RAMP_DROP_M
	return NAN


## Heights (above the HOUSE origin) of the walkable surface on layers
## 1..LAYERS-1 at plan point p: NAN where there is none.
static func surface_heights(doc: Dictionary, p: Vector2) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var count := HouseDoc.count(doc)
	for k in range(1, NpcNavGrid.MAX_LAYERS):
		var v := NAN
		if k < count:
			var fy := HouseDoc.storey_y(doc, k)
			var on_stair := false
			for st: Dictionary in doc["stairs"]:
				if int(st["storey"]) != k - 1:
					continue
				var sol := HouseDoc.stair_solved(doc, str(st["id"]))
				var h := stair_height(sol, p)
				if not is_nan(h):
					v = HouseDoc.storey_y(doc, k - 1) + h
					on_stair = true
					break
			if not on_stair:
				var fp := HouseDoc.storey_footprint(doc, k)
				if fp.size() >= 3 and Geometry2D.is_point_in_polygon(p, fp):
					var open := true
					for hole: PackedVector2Array in HouseDoc.voids(doc, k):
						if hole.size() >= 3 and Geometry2D.is_point_in_polygon(p, hole):
							open = false
							break
					if open:
						v = fy
						# Beside a stair, well above it: a rail, not a floor.
						for st2: Dictionary in doc["stairs"]:
							if int(st2["storey"]) != k - 1:
								continue
							var h2 := stair_height(HouseDoc.stair_solved(doc, str(st2["id"])), p, MARGIN_M)
							if not is_nan(h2) and fy - (HouseDoc.storey_y(doc, k - 1) + h2) > FLOOR_FAR_M:
								v = NAN
								break
		out.append(v)
	return out


# --- walls ----------------------------------------------------------------------

## One storey's walls as world-space bands: [{a, b, gaps: [[p0, p1]]}].
static func walls(doc: Dictionary, si: int, xf: Transform3D, garage_open: Dictionary = {}) -> Array:
	var out: Array = []
	var plan := HouseDoc.storey(doc, si)
	if plan.is_empty():
		return out
	var gaps_by_wall := {}
	for g: Dictionary in HouseInteriorBuilder.door_gaps(doc, si, plan):
		var wid := str(g["wall"])
		# a garage door in the house's own wall is a wall until it is opened
		if str(g.get("style", "")) == "garage" and not bool(garage_open.get("po_" + str(g["opening"]), false)):
			continue
		if not gaps_by_wall.has(wid):
			gaps_by_wall[wid] = []
		(gaps_by_wall[wid] as Array).append([world_xz(xf, g["p0"]), world_xz(xf, g["p1"])])
	var wids: Array = (plan["walls"] as Dictionary).keys()
	wids.sort()
	for wid: String in wids:
		var w: Dictionary = plan["walls"][wid]
		out.append({"a": world_xz(xf, HousePlan.pos(plan, str(w["a"]))),
			"b": world_xz(xf, HousePlan.pos(plan, str(w["b"]))),
			"band": maxf(WALL_BAND_M, float(w["t"]) * 0.5 + 0.1),
			"gaps": gaps_by_wall.get(wid, [])})
	return out


## Where the layer below is blocked by a stair (and the strip beside it): world
## polygons.
static func stair_blocks(doc: Dictionary, xf: Transform3D) -> Array:
	var out: Array = []
	for st: Dictionary in doc["stairs"]:
		var lower := int(st["storey"])
		if lower + 1 >= NpcNavGrid.MAX_LAYERS:
			continue
		var sol := HouseDoc.stair_solved(doc, str(st["id"]))
		if sol.is_empty():
			continue
		var polys: Array = []
		if str(sol["shape"]) == "spiral":
			var sp: Dictionary = sol["spiral"]
			var r := maxf(float(sp["radius"]), SPIRAL_NAV_R) + 0.4
			var circle := PackedVector2Array()
			for i in 24:
				circle.append((sp["centre"] as Vector2) + Vector2.from_angle(TAU * float(i) / 24.0) * r)
			polys.append(circle)
		else:
			var tread := float(sol["tread"])
			var w := float(sol["width"])
			for f: Dictionary in sol["flights"]:
				var foot: Vector2 = f["foot"]
				var dir: Vector2 = f["dir"]
				var run := float(f["run"])
				var y0 := float(f["y0"])
				var y1 := float(f["y1"])
				var s_from := -tread
				if y1 <= UNDER_STAIR_M:
					continue
				if y0 < UNDER_STAIR_M:
					s_from = -tread + (UNDER_STAIR_M - y0) / maxf(y1 - y0, 1e-4) * (run + tread)
				var half := w * 0.5 + MARGIN_M
				var n := Vector2(-dir.y, dir.x)
				polys.append(PackedVector2Array([foot + dir * s_from - n * half,
					foot + dir * (run + 0.15) - n * half, foot + dir * (run + 0.15) + n * half,
					foot + dir * s_from + n * half]))
			for l: Dictionary in sol["landings"]:
				var grown := Geometry2D.offset_polygon(l["poly"], MARGIN_M)
				if not grown.is_empty():
					polys.append(grown[0])
		for pl: PackedVector2Array in polys:
			out.append({"layer": lower, "poly": world_poly(xf, pl)})
	return out


## The grid obstacles for one placed house (see NpcNavGrid: the entries with a
## "walls" list or a "layer" stamp one layer; layers above 0 are stamped after
## the upper surfaces are known).
static func entries(doc: Dictionary, xf: Transform3D, garage_open: Dictionary = {}) -> Array:
	var out: Array = []
	for si in layers_of(doc):
		var fp := HouseDoc.storey_footprint(doc, si)
		if fp.size() >= 3:
			var e := {"poly": world_poly(xf, fp), "flags": NpcNavGrid.F_STRUCTURE}
			if si == 0:
				e["interior_flags"] = NpcNavGrid.F_INTERIOR | NpcNavGrid.F_STRUCTURE
				e["floor_y"] = xf.origin.y
			out.append(e)
		out.append({"layer": si, "walls": walls(doc, si, xf, garage_open),
			"flags": NpcNavGrid.F_BLOCKED | NpcNavGrid.F_WALL | NpcNavGrid.F_STRUCTURE})
	for b: Dictionary in stair_blocks(doc, xf):
		out.append({"layer": int(b["layer"]), "poly": b["poly"],
			"flags": NpcNavGrid.F_BLOCKED | NpcNavGrid.F_STRUCTURE})
	if HouseGarage.has_any(doc):
		out.append_array(garage_entries(doc, xf, garage_open))
	return out


## Each garage as a room: its floor, its walls, and the door in the door wall only
## while that door is open (`open` = {garage id: true}); shut, it is a wall.
static func garage_entries(doc: Dictionary, xf: Transform3D, open: Dictionary = {}) -> Array:
	var out: Array = []
	for o: Dictionary in HouseGarage.garages(doc):
		var inner := HouseGarage.inner_poly(doc, o)
		if inner.size() < 3:
			continue
		out.append({"poly": world_poly(xf, inner), "flags": NpcNavGrid.F_STRUCTURE,
			"interior_flags": NpcNavGrid.F_INTERIOR | NpcNavGrid.F_STRUCTURE})
		var ws: Array = []
		for w: Dictionary in HouseGarage.walls(doc, o):
			var a: Vector2 = w["a"]
			var d: Vector2 = w["d"]
			var gaps: Array = []
			var dr: Array = w["door"]
			if not dr.is_empty() and bool(open.get(str(o["id"]), false)):
				gaps.append([world_xz(xf, a + d * float(dr[0])), world_xz(xf, a + d * float(dr[1]))])
			ws.append({"a": world_xz(xf, a), "b": world_xz(xf, w["b"]),
				"band": maxf(WALL_BAND_M, HouseGarage.WALL_T * 0.5 + 0.1), "gaps": gaps})
		out.append({"layer": 0, "walls": ws,
			"flags": NpcNavGrid.F_BLOCKED | NpcNavGrid.F_WALL | NpcNavGrid.F_STRUCTURE})
	return out


## Where each deck or porch stair meets the ground, for the people who walk to it
## (F-057 phase 9): [{id, sid, foot (world xz), top (world xz), width, climb}]. Not in
## `entries`: the deck floors are not on the grid yet (NPCs do not use decks).
static func deck_stair_entries(doc: Dictionary, xf: Transform3D, fs: float) -> Array:
	var out: Array = []
	for o: Dictionary in HouseOutdoor.list(doc):
		for st: Variant in o.get("stairs", []):
			var e := HouseOutdoor.stair_entry(doc, fs, str(o["id"]), str((st as Dictionary)["id"]))
			if e.is_empty():
				continue
			out.append({"id": str(o["id"]), "sid": str(e["sid"]), "foot": world_xz(xf, e["foot"]),
				"top": world_xz(xf, e["top"]), "width": float(e["width"]), "climb": float(e["climb"])})
	return out


## World bounds (padded) of everything the house nav touches.
static func bounds(doc: Dictionary, xf: Transform3D) -> Rect2:
	var r := Rect2()
	var first := true
	for si in layers_of(doc):
		for p in world_poly(xf, HouseDoc.storey_footprint(doc, si)):
			if first:
				r = Rect2(p, Vector2.ZERO)
				first = false
			else:
				r = r.expand(p)
	return r.grow(3.0)


## The surfaces for layers 1.. at WORLD point w: heights in the world, NAN where
## none (what NpcNavGrid's surfaces_fn returns for a cell inside the house).
static func surfaces_world(doc: Dictionary, xf: Transform3D, w: Vector2) -> PackedFloat32Array:
	var local := surface_heights(doc, local_xz(xf, w))
	var out := PackedFloat32Array()
	for h in local:
		out.append(NAN if is_nan(h) else xf.origin.y + h)
	return out


## The storey a prop record belongs to: "<storey>:<tag>" for a room prop, else
## from its mounted height on the house; -1 when it is no part of a house.
static func storey_of_record(rec: Dictionary, doc: Dictionary) -> int:
	var key := str(rec.get(HouseSpaces.KEY_ROOM, ""))
	if key != "":
		return HouseRooms.storey_of_key(key)
	var link := PlacedPropHosts.link_of(rec)
	if link.get("local") is Array:
		var y: float = PlacedPropHosts.xf_from_array(link["local"]).origin.y
		return HouseRooms.storey_at_y(doc, y)
	return -1
