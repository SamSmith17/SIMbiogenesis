class_name HouseExtract
extends RefCounted

## "Edit this house" (F-043 Phase 5): an OSM house becomes a placed
## parametric_building with a plan, and its look does not change. Pure,
## autoload-free; the world half (the prop, the street mesh, the spaces) is
## TerrainLoader.extract_house.
##
## What keeps the look the same:
##   - `seed_tag`: the building tag the look was hashed from. The outline is
##     turned and centred on the prop, so its own tag would be different.
##   - `osm_tags`: the OSM tags (the roof direction turned with the outline).
##   - `street_style`: the world's style pack at the time.
##   - the roof shape and pitch, frozen as they resolved, and the house's own
##     style keys.
## What is new: a plan with one wall on every outline edge (the outline is the
## OUTSIDE face), the storeys the map showed, real windows where the painted
## ones were, and a front door facing the road.
##
## Frame: house-local metres (x, z). The outline is turned so its longest wall
## lies along x; the turn is the prop's yaw. World = centre + local turned by
## -yaw (Godot's rotation about Y), local = (world - centre) turned by +yaw.

const MIN_AREA_M2 := 6.0
const FACADE_MARGIN_M := 0.6          ## building_wall.gdshader FACADE_MARGIN_M
const DOOR_W_M := 0.9
const DOOR_H_M := 2.1
const MIN_DOOR_EDGE_M := 1.5
const MAX_STOREYS := 6
const RIDGE_SHAPES := ["gabled", "saltbox", "hipped", "pyramidal", "round", "mansard"]
## building_wall.gdshader grammar(): grammar id -> [width, height, spacing, sill].
const GRAMMAR := {
	0: [], 1: [1.0, 1.35, 3.0, 0.85], 2: [1.7, 1.1, 4.4, 1.0], 3: [0.8, 1.0, 3.2, 1.0],
	4: [0.8, 1.25, 2.4, 0.9], 5: [2.4, 1.0, 3.6, 2.4], 6: [1.0, 0.8, 3.6, 1.1],
	7: [1.4, 1.5, 2.7, 0.9], 8: [0.75, 1.75, 2.2, 0.75], 9: [2.2, 1.95, 3.4, 0.45],
	10: [0.9, 1.45, 2.6, 0.8], 11: [0.9, 1.5, 2.8, 0.8], 12: [0.9, 1.25, 3.0, 1.0],
}


# --- frames -----------------------------------------------------------------------

## The area centroid of a polygon.
static func centroid(poly: PackedVector2Array) -> Vector2:
	var a := 0.0
	var cx := 0.0
	var cy := 0.0
	var n := poly.size()
	for i in n:
		var p := poly[i]
		var q := poly[(i + 1) % n]
		var cr := p.x * q.y - q.x * p.y
		a += cr
		cx += (p.x + q.x) * cr
		cy += (p.y + q.y) * cr
	if absf(a) < 1e-9:
		var m := Vector2.ZERO
		for p in poly:
			m += p
		return m / float(maxi(n, 1))
	return Vector2(cx, cy) / (3.0 * a)


## The prop's yaw in degrees (-90, 90]: the turn that lays the longest wall
## along the x axis.
static func yaw_for(poly: PackedVector2Array) -> float:
	var best := -1.0
	var ang := 0.0
	var n := poly.size()
	for i in n:
		var e := poly[(i + 1) % n] - poly[i]
		if e.length_squared() > best:
			best = e.length_squared()
			ang = e.angle()
	var yaw := rad_to_deg(-ang)
	while yaw > 90.0:
		yaw -= 180.0
	while yaw <= -90.0:
		yaw += 180.0
	return yaw


static func to_local(poly: PackedVector2Array, c: Vector2, yaw_deg: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var r := deg_to_rad(yaw_deg)
	for p in poly:
		out.append((p - c).rotated(r))
	return out


static func to_world(local: PackedVector2Array, c: Vector2, yaw_deg: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var r := deg_to_rad(-yaw_deg)
	for p in local:
		out.append(c + p.rotated(r))
	return out


static func _pairs(poly: PackedVector2Array) -> Array:
	var out: Array = []
	for p in poly:
		out.append([p.x, p.y])
	return out


static func _fail(text: String) -> Dictionary:
	return {"ok": false, "error": text}


# --- the painted windows, as real ones -----------------------------------------------

## The window bays building_wall.gdshader paints along a facade of this length:
## [{u (metres along the facade), w, h, sill}]. Same rule as the shader: a margin
## at each end, as many bays as the grammar's spacing allows, spread evenly.
static func window_bays(edge_len: float, grammar: int) -> Array:
	var g: Array = GRAMMAR.get(grammar, [])
	if g.is_empty():
		return []
	var ww := float(g[0])
	var avail := edge_len - 2.0 * FACADE_MARGIN_M
	var n := floori(avail / float(g[2]))
	if n < 1 and avail >= ww + 0.4:
		n = 1
	if n < 1:
		return []
	var s_eff := avail / float(n)
	var out: Array = []
	for k in n:
		out.append({"u": FACADE_MARGIN_M + (float(k) + 0.5) * s_eff, "w": ww,
			"h": float(g[1]), "sill": float(g[3])})
	return out


## Adds an opening where a point on outline edge `edge` is: finds the outside
## wall by its centre line. Returns the opening id or "".
static func open_on_edge(plan: Dictionary, loop: PackedVector2Array, edge: int, u: float,
		typ: String, w: float, h: float, sill: float, style: String) -> String:
	var n := loop.size()
	var a := loop[edge]
	var b := loop[(edge + 1) % n]
	var p := a + (b - a).normalized() * u
	var wid := ""
	var best := INF
	for cand: String in HousePlan.outer_walls(plan):
		var t := float((plan["walls"][cand] as Dictionary)["t"])
		var d := HouseSync._centre_dist(plan, cand, p)
		if d <= t * 0.5 + HouseSync.EDGE_TOL_M and d < best:
			best = d
			wid = cand
	if wid == "":
		return ""
	var w_a := HousePlan.pos(plan, str(plan["walls"][wid]["a"]))
	var w_b := HousePlan.pos(plan, str(plan["walls"][wid]["b"]))
	var at := (p - w_a).dot((w_b - w_a).normalized())
	return HousePlan.add_opening(plan, wid, at, w, {"type": typ, "h": h, "sill": sill, "style": style})


## Seeds a front door and the windows the grammar painted. Returns
## {windows, doors, door_edge, door_u}.
static func seed_openings(doc: Dictionary, loop: PackedVector2Array, grammar: int,
		attract: Vector2, with_windows: bool, with_door: bool) -> Dictionary:
	var n := loop.size()
	var door_edge := -1
	var door_u := 0.0
	var doors := 0
	if with_door and n >= 3:
		var pt := NpcBuildingNav.auto_door(loop, attract)
		var order: Array = []
		for i in n:
			var a := loop[i]
			var b := loop[(i + 1) % n]
			order.append([i, pt.distance_to(Geometry2D.get_closest_point_to_segment(pt, a, b)),
				a.distance_to(b)])
		order.sort_custom(func(x: Array, y: Array) -> bool:
			return float(x[1]) < float(y[1]) or (is_equal_approx(float(x[1]), float(y[1])) and int(x[0]) < int(y[0])))
		for o: Array in order:
			if float(o[2]) >= MIN_DOOR_EDGE_M:
				door_edge = int(o[0])
				break
		if door_edge >= 0:
			var a2 := loop[door_edge]
			var b2 := loop[(door_edge + 1) % n]
			door_u = a2.distance_to(b2) * 0.5
			var id := open_on_edge(HouseDoc.storey(doc, 0), loop, door_edge, door_u, "door",
				DOOR_W_M, DOOR_H_M, 0.0, "single")
			if id != "":
				doors += 1
			else:
				door_edge = -1
	var windows := 0
	if with_windows and grammar >= 1:
		for si in HouseDoc.count(doc):
			var plan := HouseDoc.storey(doc, si)
			var lvl := float(plan["level_h"])
			for i in n:
				var len_e := loop[i].distance_to(loop[(i + 1) % n])
				for bay: Dictionary in window_bays(len_e, grammar):
					if float(bay["sill"]) + float(bay["h"]) > lvl - 0.2:
						continue
					if si == 0 and i == door_edge \
							and absf(float(bay["u"]) - door_u) < (float(bay["w"]) + DOOR_W_M) * 0.5 + 0.15:
						continue
					if open_on_edge(plan, loop, i, float(bay["u"]), "window", float(bay["w"]),
							float(bay["h"]), float(bay["sill"]), "double_hung") != "":
						windows += 1
	return {"windows": windows, "doors": doors, "door_edge": door_edge, "door_u": door_u}


# --- the extraction ------------------------------------------------------------------

## An OSM building record `d` ({points, tags, height_m, roof}) and its style
## (BuildingStyleLayer, {} when it has none) become a placed house.
## ctx: street_style (the world's pack id), attract (world XZ: the nearest road
## point, else the site centre), skirt_m (the footing's drop), idx.
## Returns {ok, error} or {ok, spec, centroid (world XZ), yaw_deg, params (what
## the map resolved), storeys, windows, doors, imported, local (the outline)}.
static func extract(d: Dictionary, style: Dictionary, ctx: Dictionary = {}) -> Dictionary:
	var street := str(ctx.get("street_style", BuildingStylePacks.DEFAULT_ID))
	var params := BuildingBuilder.resolve_building_params(d, style, street)
	var poly: PackedVector2Array = params["poly"]
	if poly.size() < 3:
		return _fail("This outline has fewer than three corners")
	if BuildingBuilder.footprint_area_m2(poly) < MIN_AREA_M2:
		return _fail("This building is too small to draw rooms in")
	var c := centroid(poly)
	var yaw := yaw_for(poly)
	var local := to_local(poly, c, yaw)
	var tags: Dictionary = (d.get("tags", {}) as Dictionary).duplicate()
	var rd := str(tags.get("roof:direction", ""))
	if rd != "" and rd.is_valid_float():
		tags["roof:direction"] = str(snappedf(fposmod(rd.to_float() - yaw, 360.0), 0.0001))
	if tags.is_empty():
		tags["_untagged"] = "1"       # so the look reads the empty tags, not "building=yes"
	# The spec: the house's own style, then what keeps the look.
	var spec: Dictionary = BuildingFeatures.public_style(style)
	spec.erase("plan")
	spec["street_style"] = str(params["street_style"])
	spec["seed_tag"] = BuildingBuilder.building_tag(poly)
	spec["osm_tags"] = tags
	spec["osm"] = {"building_tag": str(ctx.get("raw_tag", spec["seed_tag"])), "yaw_deg": yaw,
		"centroid": [c.x, c.y], "idx": int(ctx.get("idx", -1))}
	var skirt := float(ctx.get("skirt_m", 0.0))
	if skirt > 0.0:
		spec["skirt_m"] = skirt
	var roof: Dictionary = params["roof"]
	var shape := str(roof.get("shape", "flat"))
	var total_h := float(params["height_m"])
	var wall_m: float = BuildingBuilder._wall_height_m(total_h, roof, poly)
	spec["roof_shape"] = "flat" if shape == "" else shape
	if shape in RIDGE_SHAPES:
		# The pitch the map's roof really had: its rise over its run (the map
		# clamps a tall roof's rise, so the named angle may not be it).
		var run: float = BuildingBuilder._obb_half_width(poly, BuildingBuilder._ridge_axis(poly, roof))
		var eff := rad_to_deg(atan(maxf(total_h - wall_m, 0.0) / maxf(run, 0.5)))
		spec["roof_pitch_deg"] = clampf(eff, 5.0, 60.0)
	elif shape != "flat" and shape != "" and float(roof.get("roof_height_m", 0.0)) <= 0.0:
		spec["roof_pitch_deg"] = clampf(float(roof.get("angle_deg", BuildingBuilder.DEFAULT_GABLED_ANGLE_DEG)), 5.0, 60.0)
	spec["height_m"] = total_h
	spec["footprint"] = _pairs(local)
	# Storeys and the storey height, so the plan's wall top is the map's.
	var n := clampi(roundi((wall_m - HouseDoc.PLATE_M) / BuildingBuilder.STOREY_M), 1, MAX_STOREYS)
	var level := clampf((wall_m - HouseDoc.PLATE_M) / float(n), 2.0, 4.2)
	var built := _plan_from(local, n, level, style, spec)
	if not bool(built["ok"]) and local.size() > 3:
		# A messy outline: drop duplicate corners and spikes, then try again.
		var cleaned := BuildingBuilder._ensure_ccw(BuildingBuilder._clean_poly(local))
		if cleaned.size() >= 3 and cleaned.size() < local.size():
			spec["footprint"] = _pairs(cleaned)
			built = _plan_from(cleaned, n, level, {"elements": []}, spec)
	if not bool(built["ok"]):
		return _fail(str(built["error"]))
	var doc: Dictionary = built["doc"]
	var loop := HouseDoc.footprint(doc)
	# The openings: the style's own come along; with none, the painted bays and a
	# front door facing the road.
	var seeded := {"windows": 0, "doors": 0}
	var has_user := bool(built["user_openings"])
	var attract: Vector2 = ctx.get("attract", Vector2.ZERO)
	var attract_local := (attract - c).rotated(deg_to_rad(yaw))
	var enterable := BuildingBuilder.footprint_area_m2(poly) >= 9.0
	if not has_user:
		seeded = seed_openings(doc, loop, int(params["grammar"]), attract_local, true, enterable)
	else:
		# The player placed doors or windows: those are the house's. A door is
		# added only when none of them is one.
		if not bool(built["user_door"]) and enterable:
			seeded = seed_openings(doc, loop, 0, attract_local, false, true)
	# A mapped house's porch and steps become plan objects (decks, stairs).
	if HouseOutdoor.needs_migration(spec):
		var mg := HouseOutdoor.migrate(spec, doc)
		if int(mg["count"]) > 0:
			doc = mg["doc"]
			spec["elements"] = mg["elements"]
	spec = HouseSync.apply_plan(spec, doc)
	return {"ok": true, "spec": spec, "centroid": c, "yaw_deg": yaw, "params": params,
		"storeys": n, "windows": int(seeded["windows"]), "doors": int(seeded["doors"]),
		"imported": int(built["imported"]), "local": loop}


## The plan of an outline: n storeys of height `level`, the style's own doors and
## windows imported on the ground storey first (the upper storeys copy them).
static func _plan_from(local: PackedVector2Array, n: int, level: float, style: Dictionary,
		spec: Dictionary) -> Dictionary:
	var plan0 := HousePlan.from_footprint(local)
	plan0["level_h"] = level
	var doc := HouseDoc.empty()
	doc["storeys"] = [plan0]
	var outer := HouseDoc.footprint(doc)
	if outer.size() < 3 or _sym_diff(outer, local) > 0.02:
		return {"ok": false, "error": "The outline could not be turned into walls"}
	var imported := 0
	var user_openings := false
	var user_door := false
	var elems: Array = style.get("elements", []) if style.get("elements") is Array else []
	for e: Variant in elems:
		if e is Dictionary:
			var typ := BuildingFeatures.element_type(e)
			if typ == "door" or typ == "window":
				user_openings = true
				if typ == "door":
					user_door = true
	if user_openings:
		var tmp := {"elements": elems, "footprint": _pairs(local)}
		imported = int(HouseSync.import_elements(tmp, doc)["added"])
	for i in range(1, n):
		HouseDoc.copy_up(doc, i - 1)
	return {"ok": true, "doc": HouseDoc.normalize(doc), "imported": imported,
		"user_openings": user_openings, "user_door": user_door}


## Area where two outlines differ, m2.
static func _sym_diff(a: PackedVector2Array, b: PackedVector2Array) -> float:
	var worst := 0.0
	for pieces: Array in [Geometry2D.clip_polygons(a, b), Geometry2D.clip_polygons(b, a)]:
		for p: PackedVector2Array in pieces:
			worst += maxf(HouseGeo.area(p), 0.0)
	return worst


# --- the aerial photo as an underlay ---------------------------------------------------

## The drape pixels (a Rect2i of the full image) that cover the house's outline
## plus a margin. The drape is a square of half-extent `half_m` centred on the
## site, row 0 = north (-z), column 0 = west (-x).
static func aerial_region(world_pts: PackedVector2Array, half_m: float, w: int, h: int,
		margin_m: float = 8.0) -> Rect2i:
	if world_pts.is_empty() or half_m <= 0.0 or w < 2 or h < 2:
		return Rect2i()
	var r := Rect2(world_pts[0], Vector2.ZERO)
	for p in world_pts:
		r = r.expand(p)
	r = r.grow(margin_m)
	var x0 := clampi(floori((r.position.x + half_m) / (2.0 * half_m) * float(w)), 0, w - 1)
	var x1 := clampi(ceili((r.end.x + half_m) / (2.0 * half_m) * float(w)), x0 + 1, w)
	var y0 := clampi(floori((r.position.y + half_m) / (2.0 * half_m) * float(h)), 0, h - 1)
	var y1 := clampi(ceili((r.end.y + half_m) / (2.0 * half_m) * float(h)), y0 + 1, h)
	return Rect2i(x0, y0, x1 - x0, y1 - y0)


## The underlay transform of that crop in a house placed at world `c` with yaw
## `yaw_deg`: the picture stays north-up, so it is turned with the house.
static func aerial_xf(c: Vector2, yaw_deg: float, half_m: float, w: int, region: Rect2i) -> Array:
	var mpp := 2.0 * half_m / float(w)
	var corner := Vector2(float(region.position.x) * mpp - half_m, float(region.position.y) * mpp - half_m)
	var o := (corner - c).rotated(deg_to_rad(yaw_deg))
	return [o.x, o.y, deg_to_rad(yaw_deg), mpp]
