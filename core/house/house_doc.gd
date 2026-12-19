class_name HouseDoc
extends RefCounted

## A whole house (F-043): its storeys (HousePlan walls graphs), the stairs
## between them, the plan picture to trace and the attic setting. Pure,
## autoload-free.
##
## Shape (JSON-safe), `v` 1:
##   {v, seq, storeys: [HousePlan storey, ...], stairs: [HouseStair record],
##    underlay: {"<storey>": {file, xf, opacity, shown}}, attic: {zone}}
## Storey 0 is the ground floor. Storeys are UNIQUE: adding one copies the
## storey below as a start (`copy_up`), after that each is edited alone and
## has its own outer loop (setbacks and overhangs are fine). The footprint the
## massing and the OSM sync use is storey 0's outer loop.
## A storey's `level_h` is floor to floor and its `joist_m` the build-up of
## ITS floor; the storey's own floor is at `storey_y`.

const VERSION := 1
const PLATE_M := 0.3               ## BuildingBuilder.PLATE_M: the wall plate over the top ceiling
const WINDOW_SILL_M := 0.9         ## an upstairs window made from an outside door
const WINDOW_H_M := 1.2

static func empty() -> Dictionary:
	return {"v": VERSION, "seq": 0, "storeys": [HousePlan.empty()], "stairs": [],
		"underlay": {}, "attic": {"zone": true}}


## A house from an outline: storey 0 = the outline as the outside face of the
## outer walls, further storeys copied up from it.
static func from_footprint(poly: PackedVector2Array, storeys: int = 1) -> Dictionary:
	var doc := empty()
	doc["storeys"] = [HousePlan.from_footprint(poly)]
	for i in range(1, maxi(storeys, 1)):
		copy_up(doc, i - 1)
	return doc


## One storey plan as a house of one storey.
static func from_plan(plan: Dictionary) -> Dictionary:
	var doc := empty()
	doc["storeys"] = [plan]
	return normalize(doc)


## Fills every key and drops what points at nothing (a stair on a missing
## storey, an opening on a missing wall). The spike's storey shape loads here.
static func normalize(doc: Dictionary) -> Dictionary:
	doc["v"] = VERSION
	var storeys: Array = []
	for s: Variant in doc.get("storeys", []):
		if s is Dictionary:
			storeys.append(HousePlan.normalize(s))
	if storeys.is_empty():
		storeys.append(HousePlan.empty())
	doc["storeys"] = storeys
	var seq := int(doc.get("seq", 0))
	var stairs: Array = []
	for s_v: Variant in doc.get("stairs", []):
		if not s_v is Dictionary:
			continue
		var st: Dictionary = s_v
		var lower := int(st.get("storey", -1))
		if lower < 0 or lower > storeys.size() - 2:
			continue
		var rec := HouseStair.resolve(st)
		rec["storey"] = lower
		if str(rec.get("id", "")) == "":
			seq += 1
			rec["id"] = "s%d" % seq
		else:
			seq = maxi(seq, int(str(rec["id"]).substr(1)))
		stairs.append(rec)
	doc["stairs"] = stairs
	doc["seq"] = seq
	var ul_in: Variant = doc.get("underlay")
	var ul := {}
	if ul_in is Dictionary:
		for k: Variant in (ul_in as Dictionary):
			var ki := int(str(k))
			var rec := clean_underlay((ul_in as Dictionary)[k])
			if ki >= 0 and ki < storeys.size() and not rec.is_empty():
				ul[str(ki)] = rec
	doc["underlay"] = ul
	if not doc.get("attic") is Dictionary:
		doc["attic"] = {"zone": true}
	return doc


# --- storeys ---------------------------------------------------------------

static func count(doc: Dictionary) -> int:
	return (doc["storeys"] as Array).size()


static func storey(doc: Dictionary, i: int) -> Dictionary:
	var arr: Array = doc["storeys"]
	if i < 0 or i >= arr.size():
		return {}
	return arr[i]


static func level_h(doc: Dictionary, i: int) -> float:
	return float(storey(doc, i).get("level_h", HousePlan.LEVEL_H))


## Height of storey i's floor in the house frame (storey 0 = 0).
static func storey_y(doc: Dictionary, i: int) -> float:
	var y := 0.0
	for k in range(mini(i, count(doc))):
		y += level_h(doc, k)
	return y


## Underside of storey i's ceiling: under the next floor's build-up, or the
## full storey height on the top one.
static func ceiling_y(doc: Dictionary, i: int) -> float:
	var top := storey_y(doc, i) + level_h(doc, i)
	if i < count(doc) - 1:
		top -= float(storey(doc, i + 1).get("joist_m", HousePlan.JOIST_M))
	return top


## Top of the walls: every storey plus the plate.
static func wall_top_m(doc: Dictionary) -> float:
	return storey_y(doc, count(doc)) + PLATE_M


## Adds a storey above `i` that starts as a copy of storey i: walls,
## windows and interior doors. Outside doors become windows of the same width
## (sill 0.9 m); names, spaces, fixtures, fireplaces, voids and stairs are not copied. Stairs
## above `i` move up one. Returns the new storey's index.
static func copy_up(doc: Dictionary, i: int) -> int:
	var src := storey(doc, i)
	if src.is_empty():
		return -1
	var cp := src.duplicate(true)
	cp["tags"] = []
	cp["fixtures"] = []
	cp["voids"] = []
	cp["zones"] = []
	var outer := HousePlan.outer_walls(cp)
	for oid: String in (cp["openings"] as Dictionary).keys():
		if HouseFireplace.is_fireplace(cp["openings"][oid]):
			(cp["openings"] as Dictionary).erase(oid)     # the flue goes up; the fireplace does not
	for oid: String in cp["openings"]:
		var o: Dictionary = cp["openings"][oid]
		if str(o["type"]) == "window":
			continue
		var wall: Dictionary = cp["walls"][str(o["wall"])]
		if bool(wall.get("ext", false)) or outer.has(str(o["wall"])):
			o["type"] = "window"
			o["style"] = "double_hung"
			o["sill"] = WINDOW_SILL_M
			o["h"] = minf(WINDOW_H_M, float(cp["level_h"]) - WINDOW_SILL_M - 0.3)
			o["swing"] = ""
			o["flip"] = false
	(doc["storeys"] as Array).insert(i + 1, cp)
	for st: Dictionary in doc["stairs"]:
		if int(st["storey"]) > i:
			st["storey"] = int(st["storey"]) + 1
	return i + 1


## Takes storey i away (not the last one). The stairs that touched it go;
## the ones above move down.
static func remove_storey(doc: Dictionary, i: int) -> bool:
	if count(doc) < 2 or i < 0 or i >= count(doc):
		return false
	(doc["storeys"] as Array).remove_at(i)
	var keep: Array = []
	for st: Dictionary in doc["stairs"]:
		var lo := int(st["storey"])
		if lo == i or lo == i - 1:
			continue
		if lo > i:
			st["storey"] = lo - 1
		keep.append(st)
	doc["stairs"] = keep
	var ul: Dictionary = doc["underlay"]
	var moved := {}
	for k: String in ul:
		var ki := int(k)
		if ki == i:
			continue
		moved[str(ki - 1) if ki > i else k] = ul[k]
	doc["underlay"] = moved
	return true


# --- plan picture (the underlay) ----------------------------------------------

## Where the player's pictures live. They never leave this computer: the
## record keeps only a file NAME, and the share packs leave the folder out
## (AssetPackFormat.SECRET_DIRS).
const UNDERLAY_DIR := "user://house_underlays"


## A picture record as it may be kept: {file (a bare name), xf [ox, oz, rot_rad,
## m_per_px], opacity, shown, kind "picture" | "aerial"}. {} when it is not one.
static func clean_underlay(rec: Variant) -> Dictionary:
	if not (rec is Dictionary):
		return {}
	var r: Dictionary = rec
	var f := str(r.get("file", "")).replace("\\", "/").get_file()
	var xf: Variant = r.get("xf")
	if f == "" or not (xf is Array) or (xf as Array).size() < 4:
		return {}
	var a: Array = xf
	var m := float(a[3])
	if not (m > 1e-6 and m < 100.0):
		return {}
	for k in 3:
		if is_nan(float(a[k])) or is_inf(float(a[k])):
			return {}
	return {"file": f, "xf": [float(a[0]), float(a[1]), float(a[2]), m],
		"opacity": clampf(float(r.get("opacity", 0.5)), 0.05, 1.0),
		"shown": bool(r.get("shown", true)),
		"kind": "aerial" if str(r.get("kind", "")) == "aerial" else "picture"}


static func underlay(doc: Dictionary, i: int) -> Dictionary:
	var ul: Variant = (doc.get("underlay", {}) as Dictionary).get(str(i))
	return ul if ul is Dictionary else {}


## Sets (or, with an empty record, takes away) storey i's picture.
static func set_underlay(doc: Dictionary, i: int, rec: Dictionary) -> void:
	if not doc.get("underlay") is Dictionary:
		doc["underlay"] = {}
	var c := clean_underlay(rec)
	if c.is_empty():
		(doc["underlay"] as Dictionary).erase(str(i))
	else:
		(doc["underlay"] as Dictionary)[str(i)] = c


## The file a record names, inside the pictures folder (a name with a path in
## it is cut down to its file name).
static func underlay_path(file: String) -> String:
	return "%s/%s" % [UNDERLAY_DIR, file.replace("\\", "/").get_file()]


# --- outlines ---------------------------------------------------------------

## Collinear vertices dropped (a T-join on an outer wall adds no corner).
static func drop_collinear(poly: PackedVector2Array) -> PackedVector2Array:
	var n := poly.size()
	var out := PackedVector2Array()
	for i in n:
		var d1 := (poly[i] - poly[(i - 1 + n) % n]).normalized()
		var d2 := (poly[(i + 1) % n] - poly[i]).normalized()
		if absf(d1.cross(d2)) < 1e-6 and d1.dot(d2) > 0.0:
			continue
		out.append(poly[i])
	return out


## Storey i's outside face, collinear nodes dropped, CCW.
static func storey_footprint(doc: Dictionary, i: int) -> PackedVector2Array:
	var plan := storey(doc, i)
	if plan.is_empty():
		return PackedVector2Array()
	return drop_collinear(HousePlan.outer_poly(plan))


## The house's footprint: storey 0's outer loop.
static func footprint(doc: Dictionary) -> PackedVector2Array:
	return storey_footprint(doc, 0)


## Moves the node of storey i's outer loop at `old_p` to `new_p`. Only that
## storey moves (storeys have their own outer loops). False when no outer
## node is there.
static func move_outer_node(doc: Dictionary, i: int, old_p: Vector2, new_p: Vector2) -> bool:
	var plan := storey(doc, i)
	if plan.is_empty():
		return false
	for nid: String in HousePlan.outer_nodes(plan):
		if HousePlan.pos(plan, nid).distance_to(old_p) < 0.01:
			HousePlan.move_node(plan, nid, new_p)
			return true
	return false


# --- open to below ------------------------------------------------------------

## Floor of storey i that is open to the storey below: its drawn voids, rooms
## marked open to below, and the stairwells of the stairs that climb into it.
static func voids(doc: Dictionary, i: int) -> Array:
	var out: Array = []
	var plan := storey(doc, i)
	if plan.is_empty():
		return out
	out.append_array(HousePlan.void_polys(plan))
	for st: Dictionary in doc["stairs"]:
		if int(st["storey"]) == i - 1:
			out.append_array(stair_well(doc, str(st["id"])))
	return merged_polys(out)


## Polygons that overlap or touch joined into one outline each (a stairwell inside
## an open-to-below area is ONE opening: one rim, one guard rail round it).
static func merged_polys(polys: Array) -> Array:
	var out: Array = []
	for p: Variant in polys:
		if p is PackedVector2Array and (p as PackedVector2Array).size() >= 3:
			out.append(HouseGeo.ccw(p))
	var again := out.size() > 1
	while again:
		again = false
		for a in out.size():
			for b in range(a + 1, out.size()):
				var res := _outer_only(Geometry2D.merge_polygons(out[a], out[b]))
				if res.size() == 1:
					out[a] = res[0]
					out.remove_at(b)
					again = true
					break
			if again:
				break
	return out


## The slab of storey i: its outside face and the holes cut in it.
static func floor_cut(doc: Dictionary, i: int) -> Dictionary:
	return {"outer": storey_footprint(doc, i), "holes": voids(doc, i)}


## The holes in the ceiling of storey i (the voids of the storey above).
static func ceiling_holes(doc: Dictionary, i: int) -> Array:
	return voids(doc, i + 1) if i + 1 < count(doc) else []


static func _outer_only(polys: Array) -> Array:
	var out: Array = []
	for p: PackedVector2Array in polys:
		if _area(p) > 1e-6:
			out.append(p)
	return out


## Where storey i's roof is exposed: its outline minus the storey above's
## (the part left over where the upper floor sets back). A deck.
## `cover` = polygons a roof piece stands over (RoofPieces regions): they are
## cut out, since that part of the setback is under a pitched roof, not a deck.
static func deck_polys(doc: Dictionary, i: int, cover: Array = []) -> Array:
	if i + 1 >= count(doc):
		return []
	var decks := _outer_only(Geometry2D.clip_polygons(storey_footprint(doc, i), storey_footprint(doc, i + 1)))
	for c: PackedVector2Array in cover:
		var left: Array = []
		for d: PackedVector2Array in decks:
			left.append_array(Geometry2D.clip_polygons(d, c))
		decks = _outer_only(left)
	return decks


## Where the storey above overhangs storey i: its outline minus storey i's.
## A soffit goes under it.
static func soffit_polys(doc: Dictionary, i: int) -> Array:
	if i + 1 >= count(doc):
		return []
	return _outer_only(Geometry2D.clip_polygons(storey_footprint(doc, i + 1), storey_footprint(doc, i)))


static func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		a += poly[i].cross(poly[(i + 1) % poly.size()])
	return a * 0.5


# --- stairs -----------------------------------------------------------------

## Adds a stair from storey `lower` to the one above. opts: shape, at, yaw_deg,
## turn, turn_pct, width_m, tread_m, radius_m, tread_deg, start_deg.
## Returns the id, or "" when there is no storey above.
static func add_stair(doc: Dictionary, lower: int, opts: Dictionary = {}) -> String:
	if lower < 0 or lower > count(doc) - 2:
		return ""
	doc["seq"] = int(doc["seq"]) + 1
	var rec := opts.duplicate(true)
	if opts.get("at") is Vector2:
		rec["at"] = [(opts["at"] as Vector2).x, (opts["at"] as Vector2).y]
	rec = HouseStair.resolve(rec)
	rec["id"] = "s%d" % int(doc["seq"])
	rec["storey"] = lower
	(doc["stairs"] as Array).append(rec)
	return str(rec["id"])


static func remove_stair(doc: Dictionary, sid: String) -> bool:
	var arr: Array = doc["stairs"]
	for i in arr.size():
		if str((arr[i] as Dictionary)["id"]) == sid:
			arr.remove_at(i)
			return true
	return false


static func stair(doc: Dictionary, sid: String) -> Dictionary:
	for st: Dictionary in doc["stairs"]:
		if str(st["id"]) == sid:
			return st
	return {}


## The stair solved against its storey's height (HouseStair.solve), plan
## coordinates; heights start at the lower floor.
static func stair_solved(doc: Dictionary, sid: String) -> Dictionary:
	var st := stair(doc, sid)
	if st.is_empty():
		return {}
	var lo := int(st["storey"])
	return HouseStair.solve(st, level_h(doc, lo),
		float(storey(doc, lo + 1).get("joist_m", HousePlan.JOIST_M)))


## The opening the stair cuts in the floor above.
static func stair_well(doc: Dictionary, sid: String) -> Array:
	return stair_solved(doc, sid).get("well", [])


## Everything of the stair on the plan (flights, landings, or the spiral's
## circle).
static func stair_footprint(doc: Dictionary, sid: String) -> Array:
	return stair_solved(doc, sid).get("footprint", [])


## Where a person walks it, bottom to top: Vector3(x, height in the house
## frame, z).
static func stair_path(doc: Dictionary, sid: String) -> Array:
	var st := stair(doc, sid)
	if st.is_empty():
		return []
	var y0 := storey_y(doc, int(st["storey"]))
	var out: Array = []
	for p: Vector3 in stair_solved(doc, sid).get("walk", []):
		out.append(Vector3(p.x, p.y + y0, p.z))
	return out


# --- checks ------------------------------------------------------------------

static func _count_text(n: int, one: String, many: String) -> String:
	return one if n == 1 else many % n


static func _in_wall(plan: Dictionary, p: Vector2) -> bool:
	for wid: String in plan["walls"]:
		if Geometry2D.is_point_in_polygon(p, HousePlan.outline(plan, wid)):
			return true
	for nid: String in plan["nodes"]:
		var j := HousePlan.joint(plan, nid)
		if j.size() >= 3 and Geometry2D.is_point_in_polygon(p, j):
			return true
	return false


static func _outside_area(inner: PackedVector2Array, outer: PackedVector2Array) -> float:
	var left := 0.0
	for p: PackedVector2Array in Geometry2D.clip_polygons(inner, outer):
		left += maxf(_area(p), 0.0)
	return left


## What is wrong with the house, in plain words, each message once:
## [{level: error | warn | info, text, ids}].
static func check(doc: Dictionary) -> Array:
	var found := {}
	var add := func(level: String, text: String, ids: Array) -> void:
		if found.has(text):
			(found[text]["ids"] as Array).append_array(ids)
		else:
			found[text] = {"level": level, "text": text, "ids": ids}
	for si in count(doc):
		var plan := storey(doc, si)
		var label := "Storey %d" % (si + 1)
		var loose := HousePlan.loose_tags(plan)
		if not loose.is_empty():
			var ids: Array = []
			for t: Dictionary in loose:
				ids.append(str(t["id"]))
			add.call("warn", "%s: %s." % [label, _count_text(loose.size(),
				"a room name is not inside any room",
				"%d room names are not inside any room")], ids)
		var off: Array = []
		var clash: Array = []
		var meets: Array = []
		for oid: String in plan["openings"]:
			var o: Dictionary = plan["openings"][oid]
			var wid := str(o["wall"])
			var half := float(o["w"]) * 0.5
			var wlen := HousePlan.wall_len(plan, wid)
			if float(o["at"]) - half < -1e-6 or float(o["at"]) + half > wlen + 1e-6:
				off.append(oid)
			for other: String in HousePlan.openings_on(plan, wid):
				if other > oid:
					var q: Dictionary = plan["openings"][other]
					if absf(float(q["at"]) - float(o["at"])) < (float(q["w"]) + float(o["w"])) * 0.5 - 1e-6:
						clash.append(oid)
						clash.append(other)
			var box := HousePlan.opening_box(plan, oid)
			for wid2: String in plan["walls"]:
				if wid2 == wid:
					continue
				for piece in Geometry2D.intersect_polygons(box, HousePlan.outline(plan, wid2)):
					if absf(_area(piece)) > 1e-4:
						meets.append(oid)
						break
		if not off.is_empty():
			add.call("error", "%s: %s." % [label, _count_text(off.size(),
				"a door or window runs off its wall", "%d doors or windows run off their walls")], off)
		if not clash.is_empty():
			add.call("error", "%s: doors or windows overlap each other." % label, clash)
		if not meets.is_empty():
			add.call("warn", "%s: a wall meets the middle of a door or window." % label, meets)
		var tiny := HousePlan.slivers(plan)
		if not tiny.is_empty():
			add.call("info", "%s: a closed shape under %.2f m² is too small to be a room." % [
				label, HousePlan.MIN_ROOM_M2], [])
		var pairs := HousePlan.unsplit_pairs(plan)
		if not pairs.is_empty():
			var wids: Array = []
			for pr: Array in pairs:
				wids.append_array(pr)
			add.call("error", "%s: walls cross without being joined." % label, wids)
	for st: Dictionary in doc["stairs"]:
		var sid := str(st["id"])
		var lo := int(st["storey"])
		var sol := stair_solved(doc, sid)
		if sol.is_empty():
			continue
		var name := "Stair %s (storey %d to %d)" % [sid.substr(1), lo + 1, lo + 2]
		var low_plan := storey(doc, lo)
		var up_plan := storey(doc, lo + 1)
		var low_out := storey_footprint(doc, lo)
		var up_out := storey_footprint(doc, lo + 1)
		var off_floor := 0.0
		for fp: PackedVector2Array in sol["footprint"]:
			off_floor += _outside_area(fp, low_out)
		if off_floor > 1e-3:
			add.call("error", "%s starts outside the floor it stands on." % name, [sid])
		var off_well := 0.0
		for wp: PackedVector2Array in sol["well"]:
			off_well += _outside_area(wp, up_out)
		if off_well > 1e-3:
			add.call("error", "%s: the stairwell reaches outside the floor above." % name, [sid])
		var top: Vector2 = sol["top"]
		var td: Vector2 = sol["top_dir"]
		var across := Vector2(td.y, -td.x) * (float(sol["width"]) * 0.35)
		var probes: Array = [top + td * 0.1, top + td * 0.1 + across, top + td * 0.1 - across,
			sol["exit"]]
		var top_wall := false
		var top_out := false
		for p: Vector2 in probes:
			if _in_wall(up_plan, p):
				top_wall = true
			if not Geometry2D.is_point_in_polygon(p, up_out):
				top_out = true
		if top_wall:
			add.call("error", "%s: the top lands on a wall." % name, [sid])
		elif top_out:
			add.call("error", "%s: the top steps off the edge of the floor above." % name, [sid])
		var bot: Vector2 = sol["bottom"]
		var bd: Vector2 = sol["bottom_dir"]
		if _in_wall(low_plan, bot) or _in_wall(low_plan, bot - bd * 0.45):
			add.call("error", "%s: the bottom starts at a wall." % name, [sid])
	var out: Array = []
	for text: String in found:
		out.append(found[text])
	return out
