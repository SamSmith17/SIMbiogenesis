class_name HouseShell
extends RefCounted

## The outside of a house with a plan, and the whole built node (F-043 Phase 3).
##
## When every storey has the same outside loop, the shell is the one body
## BuildingBuilder always drew (so a plan changes nothing outside). When
## storeys differ (a setback or an overhang) the shell is built storey by
## storey from each storey's own loop:
##   - every storey below the top is a flat-topped box one storey tall, so
##     where the storey above sets back its roof is the DECK; the storey above
##     overhanging has its own underside as the SOFFIT;
##   - the top storey carries the pitched roof, on its own loop.
## The look (wall material and colour, roof, trim, chimney) is worked out once
## from the house's ground loop and handed to every storey, so the storeys never
## pick different hash looks.
##
## `build_node` returns: the shell mesh(es) "Mesh" (and "Mesh_S1", ...), the
## interior ("Interior"), the hidden "CollisionMesh" and a basement when the
## spec has one. The shell meshes opt out of collision; the plan's own solids
## are the walk-in collision.

const LOOK_KEYS := ["wall_color", "roof_color", "wall_mode", "upper_wall_mode", "shutters",
	"trim", "roof_material", "lit_fraction"]


## Storey i's outside loop, CCW, collinear nodes dropped.
static func loop_of(doc: Dictionary, i: int) -> PackedVector2Array:
	return HouseDoc.storey_footprint(doc, i)


## True when every storey's outside loop is storey 0's.
static func is_stacked(doc: Dictionary) -> bool:
	var f0 := loop_of(doc, 0)
	for si in range(1, HouseDoc.count(doc)):
		var g := loop_of(doc, si)
		if g.size() < 3:
			continue
		var worst := 0.0
		for pieces: Array in [Geometry2D.clip_polygons(f0, g), Geometry2D.clip_polygons(g, f0)]:
			for p: PackedVector2Array in pieces:
				worst += maxf(HouseGeo.area(p), 0.0)
		if worst > 0.002:
			return false
	return true


## The door and window elements the shell needs for one storey, from the
## plan's openings on its outer walls: edge of `loop`, u along it. Window
## sills are measured from the storey's own floor (the body stands on it).
static func storey_elements(doc: Dictionary, si: int, loop: PackedVector2Array) -> Array:
	var out: Array = []
	var plan := HouseDoc.storey(doc, si)
	var outer := HousePlan.outer_walls(plan)
	var n := loop.size()
	var oids: Array = (plan["openings"] as Dictionary).keys()
	oids.sort()
	for oid: String in oids:
		var o: Dictionary = plan["openings"][oid]
		if not outer.has(str(o["wall"])) or HouseFireplace.is_fireplace(o):
			continue        # a fireplace in an outside wall opens into the house only
		var c := HousePlan.opening_pos(plan, oid)
		var tol := float(plan["walls"][str(o["wall"])]["t"]) * 0.5 + HouseSync.EDGE_TOL_M
		var edge := -1
		var best := tol
		for i in n:
			var d := c.distance_to(Geometry2D.get_closest_point_to_segment(c, loop[i], loop[(i + 1) % n]))
			if d <= best:
				best = d
				edge = i
		if edge < 0:
			continue
		var dir := (loop[(edge + 1) % n] - loop[edge]).normalized()
		var typ := "window" if str(o["type"]) == "window" else "door"
		var el: Dictionary = BuildingFeatures.resolve_element({
			"type": typ, "id": "hx_%d_%s" % [si, oid], "edge": edge,
			"u_m": (c - loop[edge]).dot(dir), "w_m": float(o["w"]), "h_m": float(o["h"]),
			"v_m": float(o["sill"]) if typ == "window" else 0.0,
			"style": HouseSync._style_for(typ, str(o["style"])), "from_plan": true})
		HouseSync.copy_look(o, el)
		out.append(el)
	return out


## The per-storey style: everything of the spec but the plan, with the look
## taken from the ground loop's own resolve so every storey matches.
static func _storey_style(spec: Dictionary, look: Dictionary, si: int, count: int,
		height_m: float, elements: Array) -> Dictionary:
	var style := {}
	for k: String in spec:
		if k != "plan" and k != "elements" and k != "footprint" and k != "roof_pieces":
			style[k] = spec[k]
	var top := si == count - 1
	# A storey's own roof pieces (an absent `storey` is the top one's). Such a
	# body stands exactly as high as its level; its roof_pieces fix the rest.
	var mine: Array = []
	if spec.get("roof_pieces") is Array:
		mine = HouseVault.mark_open(spec.get("plan", {}), RoofPieces.for_storey(spec["roof_pieces"], si, count))
	if not mine.is_empty():
		style["roof_pieces"] = mine
		style.erase("wall_top_m")
	var colors: Dictionary = look["colors"]
	style["wall_color"] = colors["wall"]
	style["roof_color"] = colors["roof"]
	style["wall_mode"] = int(look["wall_mode"])
	style["upper_wall_mode"] = int(look["upper_wall_mode"])
	style["shutters"] = int(look["shutters"])
	style["trim"] = int(look["trim"])
	style["roof_material"] = str(look["roof_material"])
	style["lit_fraction"] = float(look["lit"])
	style["window_grammar"] = 0
	style["height_m"] = height_m
	style["elements"] = elements
	style["foundation"] = str(spec.get("foundation", "slab")) if si == 0 else "none"
	if si > 0:
		style.erase("skirt_m")
	if not top:
		style["roof_shape"] = "flat"
		style["chimney"] = false
		style["overhang_m"] = 0.0
	else:
		style["chimney"] = bool(look["chimney"])
		style["overhang_m"] = float(look["overhang_m"])
	return style


## The shell of a storey-by-storey house: one MeshInstance3D per storey.
static func stepped_bodies(spec: Dictionary, doc: Dictionary) -> Array:
	var out: Array = []
	var count := HouseDoc.count(doc)
	var elev := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var look := BuildingBuilder.resolve_building_params(BuildingFeatures.record_for(spec), spec)
	var shape := str(spec.get("roof_shape", "gabled"))
	var pitch := float(spec.get("roof_pitch_deg", BuildingBuilder.DEFAULT_GABLED_ANGLE_DEG))
	for si in count:
		var loop := loop_of(doc, si)
		if loop.size() < 3:
			continue
		var top := si == count - 1
		var keep: Array = []
		if si == 0:
			for e: Variant in spec.get("elements", []):
				if e is Dictionary and not bool((e as Dictionary).get("from_plan", false)):
					keep.append(e)
		var elems: Array = keep + storey_elements(doc, si, loop)
		if si == 0:
			elems = HouseCrawlspace.with_door(spec, loop, elems)
		var rec := {"points": loop, "tags": {"building": "yes"}, "height_fixed": true}
		var h := HouseDoc.level_h(doc, si)
		var mine: Array = []
		if spec.get("roof_pieces") is Array:
			mine = HouseVault.mark_open(spec.get("plan", {}), RoofPieces.for_storey(spec["roof_pieces"], si, count))
		if not mine.is_empty():
			h = HouseDoc.level_h(doc, si) + HouseDoc.PLATE_M + RoofPieces.max_rise(mine)
		elif top:
			var roof := {"shape": shape, "angle_deg": pitch, "source": "user"}
			var wall_m := HouseDoc.level_h(doc, si) + HouseDoc.PLATE_M
			roof["wall_m"] = wall_m
			h = wall_m + BuildingBuilder.roof_rise_m(roof, loop)
			rec["roof"] = roof
		rec["height_m"] = h
		var style := _storey_style(spec, look, si, count, h, elems)
		if top:
			style["roof_shape"] = shape
			style["roof_pitch_deg"] = pitch
		if not top:
			# its flat top only where no storey stands over it (the lower storey's roof
			# showed through every stairwell and open-to-below area)
			style["flat_cover"] = HouseDoc.deck_polys(doc, si)
		if si > 0:
			# downspouts carry on down the storey below, to the ground
			style["spout_below"] = loop_of(doc, si - 1)
			style["spout_drop_m"] = HouseDoc.storey_y(doc, si)
		var mi := BuildingBuilder.build_single_building(rec, style, elev, 2, 400.0, 0.0)
		if mi == null:
			continue
		mi.name = "Mesh" if si == 0 else "Mesh_S%d" % si
		mi.position.y = HouseDoc.storey_y(doc, si)
		mi.set_meta("skip_prop_collision", true)
		mi.set_meta("storey", si)
		out.append(mi)
	return out


static func build_node(spec: Dictionary, node_name: String = "ParametricBuilding") -> Node3D:
	var doc: Dictionary = spec["plan"]
	var root := Node3D.new()
	root.name = node_name
	if is_stacked(doc):
		var rec := BuildingFeatures.record_for(spec)
		var elev := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
		var use := spec
		var with_door: Array = HouseCrawlspace.with_door(spec, loop_of(doc, 0), spec.get("elements", []))
		if with_door.size() != (spec.get("elements", []) as Array).size():
			use = spec.duplicate()
			use["elements"] = with_door
		var mi := BuildingBuilder.build_single_building(rec, use, elev, 2, 400.0, 0.0)
		if mi != null:
			mi.name = "Mesh"
			mi.set_meta("skip_prop_collision", true)
			root.add_child(mi)
	else:
		for mi: Node in stepped_bodies(spec, doc):
			root.add_child(mi)
	HouseInteriorBuilder.attach(root, spec)
	if BasementBuilder.has_basement(spec):
		root.add_child(BasementBuilder.build(BuildingFeatures.footprint_of(spec), spec[BasementBuilder.KEY]))
	return root
