class_name HouseSync
extends RefCounted

## Keeps a placed house's `building_spec` and its plan in step (F-043). Pure,
## autoload-free.
##
## The plan (`spec.plan`, a HouseDoc) is the truth. Apply writes what the
## shell and every old reader need: `footprint` (storey 0's outer loop, the
## outside face), width_m / depth_m (its oriented box), `wall_top_m`,
## `height_m` (wall top + the roof's rise) and the door / window `elements`
## derived from the plan's outside openings. Porch, steps, column and light
## elements stay and follow their facade.

## Element types the plan does not own.
const KEPT_TYPES := ["porch", "steps", "column", "light"]
const EDGE_TOL_M := 0.06     ## an outside wall's centre line is t/2 in from the footprint


static func has_plan(spec: Dictionary) -> bool:
	var plan: Variant = spec.get("plan")
	return plan is Dictionary and (plan as Dictionary).get("storeys") is Array \
		and not ((plan as Dictionary)["storeys"] as Array).is_empty()


static func _pairs(poly: PackedVector2Array) -> Array:
	var out: Array = []
	for p in poly:
		out.append([p.x, p.y])
	return out


## The oriented box of a polygon with the least area: Vector2(long, short).
static func obb(poly: PackedVector2Array) -> Vector2:
	var best := Vector2.ZERO
	var best_area := INF
	var n := poly.size()
	for i in n:
		var d := (poly[(i + 1) % n] - poly[i]).normalized()
		if d == Vector2.ZERO:
			continue
		var nd := Vector2(-d.y, d.x)
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for p in poly:
			var q := Vector2(p.dot(d), p.dot(nd))
			lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
			hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
		var ext := hi - lo
		if ext.x * ext.y < best_area:
			best_area = ext.x * ext.y
			best = Vector2(maxf(ext.x, ext.y), minf(ext.x, ext.y))
	return best


## Writes the plan into the spec and brings the massing in step. Returns a
## new spec; the input is not changed.
static func apply_plan(spec: Dictionary, doc: Dictionary) -> Dictionary:
	var out := spec.duplicate(true)
	var old_poly := BuildingFeatures.footprint_of(spec)
	out["plan"] = doc.duplicate(true)
	var fp := HouseDoc.footprint(doc)
	if fp.size() < 3:
		return out
	out["footprint"] = _pairs(fp)
	var box := obb(fp)
	out["width_m"] = box.x
	out["depth_m"] = box.y
	out["wing"] = "none"
	var top := HouseDoc.wall_top_m(doc)
	var shape := str(spec.get("roof_shape", "gabled"))
	var roof := {"shape": shape,
		"angle_deg": float(spec.get("roof_pitch_deg", BuildingBuilder.DEFAULT_GABLED_ANGLE_DEG))}
	# An extracted OSM house: the roof as its tags resolve it (ridge direction,
	# a mapped roof height), so the height matches what the map showed.
	if spec.get("osm_tags") is Dictionary and not (spec["osm_tags"] as Dictionary).is_empty():
		var tmp := spec.duplicate()
		tmp["footprint"] = _pairs(fp)
		var rp := BuildingBuilder.resolve_building_params(BuildingFeatures.record_for(tmp), tmp)
		roof = rp["roof"]
	out["wall_top_m"] = top
	out["height_m"] = top + BuildingBuilder.roof_rise_m(roof, fp)
	# Roof pieces: the walls end where the plan ends and the highest ridge
	# sets the height; a piece left standing off the house is dropped.
	if spec.get("roof_pieces") is Array and not (spec["roof_pieces"] as Array).is_empty():
		var kept := kept_pieces(spec["roof_pieces"], fp)
		if kept.is_empty():
			out.erase("roof_pieces")
		else:
			out["roof_pieces"] = kept
			out["height_m"] = top + RoofPieces.max_rise(kept)
	# A porch's roof is derived from the plan's porch objects (never kept in the doc).
	var porch := HouseOutdoor.porch_pieces(doc, top, float(roof.get("angle_deg", 28.0)))
	if HouseGarage.has_any(doc):
		porch.append_array(HouseGarage.pieces(doc, top, float(roof.get("angle_deg", 28.0)), HouseInteriorBuilder.floor_step_m(out)))
	if not porch.is_empty():
		var mains: Array = []
		for pc: Variant in out.get("roof_pieces", []):
			if pc is Dictionary and str((pc as Dictionary).get("kind", "main")) != "porch":
				mains.append(pc)
		if mains.is_empty():
			mains = RoofPieces.from_frame(fp, roof, top, top + BuildingBuilder.roof_rise_m(roof, fp))
			for mp: Dictionary in mains:
				mp["auto"] = true
		if not mains.is_empty():
			out["roof_pieces"] = mains + RoofPieces.normalize(porch)
	var keep: Array = []
	for e: Variant in spec.get("elements", []):
		if e is Dictionary and KEPT_TYPES.has(BuildingFeatures.element_type(e)):
			keep.append(e)
	keep = remap_edge_elements(old_poly, fp, keep)
	out["elements"] = keep
	out["elements"] = keep + exterior_elements(out)
	return out


## The pieces whose ridge still lies within 2 m of the footprint.
static func kept_pieces(pieces: Array, fp: PackedVector2Array) -> Array:
	var grown := fp
	for r: PackedVector2Array in Geometry2D.offset_polygon(fp, 2.0, Geometry2D.JOIN_MITER):
		grown = r
		break
	var out: Array = []
	for p: Dictionary in RoofPieces.normalize(pieces):
		var a := Vector2(p["a"][0], p["a"][1])
		var b := Vector2(p["b"][0], p["b"][1])
		if Geometry2D.is_point_in_polygon(a, grown) or Geometry2D.is_point_in_polygon(b, grown) \
				or Geometry2D.is_point_in_polygon((a + b) * 0.5, grown):
			out.append(p)
	return out


## The automatic roof for a plan: one piece per wing of the top storey's
## outline (RoofPieces.auto_split) at the spec's roof shape and pitch; []
## when the house is one box.
static func auto_pieces(spec: Dictionary, doc: Dictionary) -> Array:
	var loop := HouseDoc.storey_footprint(doc, HouseDoc.count(doc) - 1)
	if loop.size() < 4:
		return []
	var tmp := spec.duplicate(true)
	tmp.erase("roof_pieces")
	tmp["footprint"] = _pairs(loop)
	var rp := BuildingBuilder.resolve_building_params(BuildingFeatures.record_for(tmp), tmp)
	var roof: Dictionary = rp["roof"]
	return RoofPieces.auto_split(rp["poly"], roof, {"eave_m": float(rp["overhang_m"]),
		"pitch_deg": float(roof.get("angle_deg", BuildingBuilder.DEFAULT_GABLED_ANGLE_DEG))})


## A plain one-ridge roof as its one piece (the same surface the shell draws
## for the roof shape): what a first added piece joins. [] for a flat roof.
static func one_ridge_pieces(spec: Dictionary, doc: Dictionary) -> Array:
	var loop := HouseDoc.storey_footprint(doc, HouseDoc.count(doc) - 1)
	if loop.size() < 3:
		return []
	var tmp := spec.duplicate(true)
	tmp.erase("roof_pieces")
	tmp["footprint"] = _pairs(loop)
	var res := BuildingBuilder.resolve_building_params(BuildingFeatures.record_for(tmp), tmp)
	var top := HouseDoc.wall_top_m(doc)
	var out := RoofPieces.from_frame(res["poly"], res["roof"], top, top + BuildingBuilder.roof_rise_m(res["roof"], res["poly"]))
	for pc: Dictionary in out:
		pc["eave_m"] = float(res["overhang_m"])
	return out


## The door and window elements the shell needs, from the plan's openings on
## the outside walls. An opening whose wall is not on a footprint edge (an
## upper storey that sets back) is left to the per-storey shell.
## Ids are "hx_<storey>_<opening id>".
static func exterior_elements(spec: Dictionary) -> Array:
	var out: Array = []
	if not has_plan(spec):
		return out
	var doc: Dictionary = spec["plan"]
	var fp := BuildingFeatures.footprint_of(spec)
	var n := fp.size()
	for si in HouseDoc.count(doc):
		var plan := HouseDoc.storey(doc, si)
		var outer := HousePlan.outer_walls(plan)
		var y := HouseDoc.storey_y(doc, si)
		var oids: Array = (plan["openings"] as Dictionary).keys()
		oids.sort()
		for oid: String in oids:
			var o: Dictionary = plan["openings"][oid]
			if not outer.has(str(o["wall"])) or HouseFireplace.is_fireplace(o):
				continue
			if str(o.get("style", "")) == "garage" and str(o["type"]) == "door" and str(o.get("garage_look", "")) == "":
				continue                # its own door (GarageDoors) fills the opening
			var c := HousePlan.opening_pos(plan, oid)
			var tol := float(plan["walls"][str(o["wall"])]["t"]) * 0.5 + EDGE_TOL_M
			var edge := -1
			var best := tol
			for i in n:
				var d := c.distance_to(Geometry2D.get_closest_point_to_segment(c, fp[i], fp[(i + 1) % n]))
				if d <= best:
					best = d
					edge = i
			if edge < 0:
				continue
			var dir := (fp[(edge + 1) % n] - fp[edge]).normalized()
			var typ := "window" if str(o["type"]) == "window" else "door"
			var e: Dictionary = BuildingFeatures.resolve_element({
				"type": typ, "id": "hx_%d_%s" % [si, oid], "edge": edge,
				"u_m": (c - fp[edge]).dot(dir), "w_m": float(o["w"]), "h_m": float(o["h"]),
				"v_m": y + float(o["sill"]) if typ == "window" else 0.0,
				"style": _style_for(typ, str(o["style"])), "from_plan": true})
			if typ == "door" and str(o.get("style", "")) == "garage":
				e["casing"] = true      # a dressed garage door gets its casing; GarageDoors is the door
			copy_look(o, e)
			out.append(e)
	return out


## The optional look keys an opening hands its facade element (absent = the plain look):
## a window's divided lights and box bay.
const OPENING_LOOK_KEYS := ["grid", "bay_m"]


static func copy_look(opening: Dictionary, element: Dictionary) -> void:
	if str(opening.get("type", "")) != "window":
		return
	if str(opening.get("grid", "")) != "":
		element["grid"] = str(opening["grid"])
	if float(opening.get("bay_m", 0.0)) > 0.0:
		element["bay_m"] = float(opening["bay_m"])


static func _style_for(typ: String, style: String) -> String:
	var ok: Array = BuildingFeatures.DOOR_STYLES if typ == "door" else BuildingFeatures.WINDOW_STYLES
	if ok.has(style):
		return style
	return str(ok[0])


## Moves edge-attached elements (porch, steps ...) onto the new outline: each
## goes to the edge nearest where it stood, at the same place along it.
static func remap_edge_elements(old_poly: PackedVector2Array, new_poly: PackedVector2Array,
		elements: Array) -> Array:
	var out: Array = []
	var on := old_poly.size()
	var nn := new_poly.size()
	for item: Variant in elements:
		if not item is Dictionary:
			continue
		var e: Dictionary = (item as Dictionary).duplicate(true)
		if on < 3 or nn < 3 or not e.has("edge"):
			out.append(e)
			continue
		var ei := clampi(int(e["edge"]), 0, on - 1)
		var a := old_poly[ei]
		var b := old_poly[(ei + 1) % on]
		var u := clampf(float(e.get("u_m", 0.0)), 0.0, a.distance_to(b))
		var anchor := a + (b - a).normalized() * u
		var best := -1
		var best_d := INF
		for i in nn:
			var d := anchor.distance_to(Geometry2D.get_closest_point_to_segment(anchor,
				new_poly[i], new_poly[(i + 1) % nn]))
			if d < best_d - 1e-9:
				best_d = d
				best = i
		var s := new_poly[best]
		var t := new_poly[(best + 1) % nn]
		var elen := s.distance_to(t)
		var nu := clampf((anchor - s).dot((t - s).normalized()), 0.0, elen)
		var w := float(e.get("w_m", e.get("width_m", 0.0)))
		e["edge"] = best
		e["u_m"] = BuildingFeatures.clamp_u(nu, w, elen) if w > 0.0 else nu
		out.append(e)
	return out


## Reads a spec's door / window `elements` into storey 0's plan, once, when a
## house gets its first plan. `doc` was made from the spec's own footprint.
## Returns {added, skipped}.
static func import_elements(spec: Dictionary, doc: Dictionary) -> Dictionary:
	var added := 0
	var skipped := 0
	var fp := BuildingFeatures.footprint_of(spec)
	var n := fp.size()
	var plan := HouseDoc.storey(doc, 0)
	if plan.is_empty() or n < 3:
		return {"added": 0, "skipped": 0}
	var outer := HousePlan.outer_walls(plan)
	for item: Variant in spec.get("elements", []):
		if not item is Dictionary:
			continue
		var e: Dictionary = item
		var typ := BuildingFeatures.element_type(e)
		if typ != "door" and typ != "window":
			continue
		var ei := int(e.get("edge", -1))
		if ei < 0 or ei >= n:
			skipped += 1
			continue
		var a := fp[ei]
		var b := fp[(ei + 1) % n]
		var p := a + (b - a).normalized() * float(e.get("u_m", 0.0))
		var wid := ""
		var best := INF
		for cand: String in outer:
			var w: Dictionary = plan["walls"][cand]
			var d := _centre_dist(plan, cand, p)
			if d <= float(w["t"]) * 0.5 + EDGE_TOL_M and d < best:
				best = d
				wid = cand
		if wid == "":
			skipped += 1
			continue
		var wa := HousePlan.pos(plan, str(plan["walls"][wid]["a"]))
		var wb := HousePlan.pos(plan, str(plan["walls"][wid]["b"]))
		var at := (p - wa).dot((wb - wa).normalized())
		var oid := HousePlan.add_opening(plan, wid, at, float(e.get("w_m", 0.9)), {
			"type": typ, "h": float(e.get("h_m", 2.1)),
			"sill": float(e.get("v_m", 0.9)) if typ == "window" else 0.0,
			"style": str(e.get("style", ""))})
		if oid == "":
			skipped += 1
		else:
			added += 1
	return {"added": added, "skipped": skipped}


static func _centre_dist(plan: Dictionary, wid: String, p: Vector2) -> float:
	var w: Dictionary = plan["walls"][wid]
	return p.distance_to(Geometry2D.get_closest_point_to_segment(p,
		HousePlan.pos(plan, str(w["a"])), HousePlan.pos(plan, str(w["b"]))))
