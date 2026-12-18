class_name HouseRooms
extends RefCounted

## Rooms as spaces, and furniture in them (F-043 Phase 6). Pure: no scene, no
## props, no registry. HouseSpaces (scene glue) puts these answers into the
## world.
##
## A named room (a plan tag with a type) can be a SPACE people use:
##   kitchen -> a kitchen, dining -> a dining room, bathroom -> a toilet and a
##   shower, bedroom -> somewhere to sleep.
## Living, office, hall, utility, storage, garage and the like have no NPC
## role. Laundry, workshop, power room and server room have none either (the
## space types have no laundry or workshop), but laundry holds fixtures.
##
## Frames. House-local metres, plan (x, z) as Vector2(x, y). A thing mounted in
## the house has a Transform3D in the house's frame: its origin (x, storey
## floor height, z) and a yaw about +Y. `Basis(UP, yaw)` turns local +Z to
## (sin yaw, cos yaw) in the plan, the same convention as PlacedPropHosts.
##
## A furniture ITEM (what the plan draws and picks):
##   {uid, id, kind "fixture" | "module", label, storey, centre (Vector2),
##    size (Vector2 width, depth), yaw (degrees), back (Vector2, the item's
##    back in its own frame), wall (hangs on a wall), room_key, room_prop,
##    catalog | module}

const ROLES := {
	"kitchen": {"spec_type": "kitchen", "fixtures": "kitchen",
		"spaces": [{"space_type": "kitchen", "role": "", "label": "Kitchen"}]},
	"dining": {"spec_type": "dining", "fixtures": "dining",
		"spaces": [{"space_type": "dining", "role": "dining", "label": "Dining"}]},
	"bathroom": {"spec_type": "restroom", "fixtures": "",
		"spaces": [{"space_type": "restroom", "role": "", "label": "Toilet"},
			{"space_type": "shower", "role": "shower", "label": "Shower"}]},
	"bedroom": {"spec_type": "bedroom", "fixtures": "",
		"spaces": [{"space_type": "sleep", "role": "", "label": "Bedroom"}]},
	"laundry": {"spec_type": "laundry", "fixtures": "laundry", "spaces": []},
}

## Roles a room prop's space targets can have (cleared when a room changes kind).
const ALL_ROLES: Array = ["", "dining", "shower"]

const BACK_TOL_M := 0.35        ## a back this near a wall face leans on it
const PULL_M := 0.10            ## slide_clear: an edge this near a wall face closes the gap
const PUSH_M := 1.2             ## and one this deep in a wall is pushed back out
const WALL_UNIT_GAP_M := 0.25   ## a wall unit's back farther than this hangs on nothing
const SWING_MIN_M2 := 0.02      ## overlap with a door's swing that counts
const SLEEPERS := 2


# --- room types ---------------------------------------------------------------

## The space definitions a room type makes: [{space_type, role, label}].
static func space_defs(type: String) -> Array:
	var r: Variant = ROLES.get(type)
	return (r as Dictionary)["spaces"] if r is Dictionary else []


## True when the room type is a space people use (an NPC role).
static func has_space(type: String) -> bool:
	return not space_defs(type).is_empty()


## The SpaceFixtureCatalog room type whose rows this room takes ("" = none).
static func fixture_type(type: String) -> String:
	var r: Variant = ROLES.get(type)
	return str((r as Dictionary)["fixtures"]) if r is Dictionary else ""


## The `space_spec.type` of the room's prop.
static func spec_type(type: String) -> String:
	var r: Variant = ROLES.get(type)
	return str((r as Dictionary)["spec_type"]) if r is Dictionary else ""


## A room that needs a prop of its own: it is a space, or it holds fixtures.
static func wants_prop(type: String) -> bool:
	return ROLES.has(type)


static func key_of(storey: int, tag_id: String) -> String:
	return "%d:%s" % [storey, tag_id]


static func storey_of_key(key: String) -> int:
	var i := key.find(":")
	return int(key.substr(0, i)) if i > 0 else 0


static func tag_of_key(key: String) -> String:
	var i := key.find(":")
	return key.substr(i + 1) if i >= 0 else key


# --- rooms -----------------------------------------------------------------------

## A point people can stand on inside the room (inside the floor, away from
## the walls; inside L and U shapes too).
static func room_point(r: Dictionary) -> Vector2:
	var net: PackedVector2Array = r.get("net", PackedVector2Array())
	if net.size() < 3:
		net = r.get("poly", PackedVector2Array())
	var p: Variant = SpaceRegistry.area_interior_point(Array(net))
	return p as Vector2 if p is Vector2 else (r.get("centroid", Vector2.ZERO) as Vector2)


## Every named room of every storey that has a type:
## [{key, tag_id, storey, name, type, poly (the floor), point}].
static func rooms(doc: Dictionary) -> Array:
	var out: Array = []
	for si in HouseDoc.count(doc):
		var plan := HouseDoc.storey(doc, si)
		var prs := HousePlan.rooms(plan)
		# zones (spaces with no walls of their own) first: inside a room the zone wins
		for r: Dictionary in HousePlan.zones(plan, prs) + prs:
			var tag := str(r.get("tag", ""))
			var ty := str(r.get("type", ""))
			if tag == "" or ty == "":
				continue
			var net: PackedVector2Array = r.get("net", PackedVector2Array())
			if net.size() < 3:
				net = r["poly"]
			out.append({"key": key_of(si, tag), "tag_id": tag, "storey": si, "name": str(r.get("name", "")),
				"type": ty, "poly": net, "point": room_point(r), "area": float(r.get("net_area", 0.0)),
				"zone": bool(r.get("zone", false))})
	if HouseOutdoor.has_any(doc):
		out.append_array(HouseGarage.rooms(doc))      # a garage is a room typed "garage" (no NPC role)
	return out


## The rooms that get a prop of their own (spaces and fixture rooms).
static func space_rooms(doc: Dictionary) -> Array:
	var out: Array = []
	for r: Dictionary in rooms(doc):
		if wants_prop(str(r["type"])):
			out.append(r)
	return out


## The space holding a plan point on a storey ({} if none): the smallest, so
## a zone inside a room wins over the room round it.
static func room_at(doc: Dictionary, storey: int, p: Vector2) -> Dictionary:
	var best: Dictionary = {}
	for r: Dictionary in rooms(doc):
		if int(r["storey"]) == storey and Geometry2D.is_point_in_polygon(p, r["poly"]) \
				and (best.is_empty() or float(r["area"]) < float(best["area"])):
			best = r
	return best


# --- frames ----------------------------------------------------------------------

## A thing standing at plan point `p` on storey `storey`, turned `yaw_deg`, in
## the house's frame. `up` raises it (a wall unit's hanging height).
static func local_frame(doc: Dictionary, storey: int, p: Vector2, yaw_deg: float, up: float = 0.0) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, deg_to_rad(yaw_deg)),
		Vector3(p.x, HouseDoc.storey_y(doc, storey) + up, p.y))


## The storey a height in the house's frame belongs to.
static func storey_at_y(doc: Dictionary, y: float) -> int:
	var best := 0
	for si in HouseDoc.count(doc):
		if HouseDoc.storey_y(doc, si) <= y + 0.3:
			best = si
	return best


## The plan point and yaw (degrees) of a local frame.
static func plan_pose(local: Transform3D) -> Dictionary:
	var e := local.basis.orthonormalized().get_euler()
	return {"p": Vector2(local.origin.x, local.origin.z), "yaw": rad_to_deg(e.y), "y": local.origin.y}


# --- footprints -----------------------------------------------------------------

static func rot(v: Vector2, yaw_deg: float) -> Vector2:
	var a := deg_to_rad(yaw_deg)
	var c := cos(a)
	var s := sin(a)
	return Vector2(v.x * c + v.y * s, -v.x * s + v.y * c)


## The corners of a width x depth item at `centre` turned `yaw_deg` (CCW in the
## plan's own sense; only used for overlap and drawing).
static func item_poly(centre: Vector2, size: Vector2, yaw_deg: float) -> PackedVector2Array:
	var hx := size.x * 0.5
	var hz := size.y * 0.5
	var out := PackedVector2Array()
	for c: Vector2 in [Vector2(-hx, -hz), Vector2(hx, -hz), Vector2(hx, hz), Vector2(-hx, hz)]:
		out.append(centre + rot(c, yaw_deg))
	return out


## The item's back in its own frame: -Z for almost everything (a fridge's
## door is on +Z); a serving table is used from -Z, so its back is +Z.
static func back_local(catalog: String) -> Vector2:
	if str(SpaceFixtureCatalog.row(catalog).get("emits", "")) == "serve":
		return Vector2(0, 1)
	return Vector2(0, -1)


# --- snapping to a wall ------------------------------------------------------------

## The wall face nearest a point on the side `side_of` is on:
## {dist, n (into the room), q (the face point), wid} or {} when none.
static func nearest_face(plan: Dictionary, p: Vector2, side_of: Vector2, tol: float) -> Dictionary:
	var best := {}
	var best_d := tol
	for wid: String in plan["walls"]:
		var faces := HousePlan.wall_faces(plan, wid)
		for side: String in ["l", "r"]:
			var seg: Array = faces[side]
			var a: Vector2 = seg[0]
			var b: Vector2 = seg[1]
			if a.distance_to(b) < 0.2:
				continue
			var q := Geometry2D.get_closest_point_to_segment(p, a, b)
			var dist := p.distance_to(q)
			if dist >= best_d:
				continue
			var d := (b - a).normalized()
			var n := Vector2(-d.y, d.x)
			if n.dot(side_of - q) < 0.0:
				n = -n
			# The face's own side: the item must be on the room side of the line.
			if n.dot(side_of - a) < -0.02:
				continue
			best_d = dist
			best = {"dist": dist, "n": n, "q": q, "a": a, "d": d, "wid": wid}
	return best


## Put an item against the nearest wall face. With `turn` (a fresh item) it
## also turns its BACK to the wall and faces the room; without it the yaw is
## kept and the item is only slid until its nearest edge touches the face.
## A face counts when the item's nearest edge is within `tol` of it (or
## overlaps it by less than 25 cm). -> {centre, yaw_deg, snapped, wid}.
static func back_snap(plan: Dictionary, centre: Vector2, size: Vector2, yaw_deg: float,
		back: Vector2, tol: float = BACK_TOL_M, turn: bool = true) -> Dictionary:
	var ax := rot(Vector2(1, 0), yaw_deg)
	var az := rot(Vector2(0, 1), yaw_deg)
	var best := {}
	var best_gap := tol
	for wid: String in plan["walls"]:
		var faces := HousePlan.wall_faces(plan, wid)
		for side: String in ["l", "r"]:
			var seg: Array = faces[side]
			var a: Vector2 = seg[0]
			var b: Vector2 = seg[1]
			var len := a.distance_to(b)
			if len < 0.2:
				continue
			var d := (b - a) / len
			var n := Vector2(-d.y, d.x)
			var sd := n.dot(centre - a)
			if sd < 0.0:
				n = -n
				sd = -sd
			var t := d.dot(centre - a)
			var ext := absf(n.dot(ax)) * size.x * 0.5 + absf(n.dot(az)) * size.y * 0.5
			var along := absf(d.dot(ax)) * size.x * 0.5 + absf(d.dot(az)) * size.y * 0.5
			if t < -along * 0.5 or t > len + along * 0.5:
				continue
			var gap := sd - ext
			if gap < best_gap and gap > -0.25:
				best_gap = gap
				best = {"n": n, "sd": sd, "ext": ext, "wid": wid, "a": a, "d": d}
	if best.is_empty():
		return {"centre": centre, "yaw_deg": yaw_deg, "snapped": false, "wid": ""}
	var n2: Vector2 = best["n"]
	var yaw := yaw_deg
	var c2: Vector2
	if turn:
		# R(yaw)·back = -n: the back points into the wall.
		yaw = rad_to_deg(atan2(-back.y * n2.x, -back.y * n2.y))
		c2 = centre - n2 * float(best["sd"]) + n2 * (size.y * 0.5 + 0.002)
	else:
		c2 = centre - n2 * (float(best["sd"]) - float(best["ext"]) - 0.002)
	return {"centre": c2, "yaw_deg": wrapf(yaw, -180.0, 180.0), "snapped": true, "wid": str(best["wid"])}


## A piece `size` at `centre` turned `yaw_deg`, kept out of the plan's walls
## (moving furniture by hand): an edge inside one is pushed back out on the side
## the piece's middle is on, an edge within PULL_M of one closes the gap. The yaw
## is kept. Two passes settle a corner.
static func slide_clear(plan: Dictionary, centre: Vector2, size: Vector2, yaw_deg: float) -> Vector2:
	var ax := rot(Vector2(1, 0), yaw_deg)
	var az := rot(Vector2(0, 1), yaw_deg)
	var c := centre
	for pass_i in 2:
		for wid: String in plan.get("walls", {}):
			var faces := HousePlan.wall_faces(plan, wid)
			var best_sd := -INF
			var best_n := Vector2.ZERO
			var best_gap := 0.0
			for side: String in ["l", "r"]:
				var seg: Array = faces[side]
				var a: Vector2 = seg[0]
				var l := a.distance_to(seg[1])
				if l < 0.2:
					continue
				var d := ((seg[1] as Vector2) - a) / l
				var n := Vector2(-d.y, d.x)
				# out of the wall: away from its other face
				var other: Array = faces["r" if side == "l" else "l"]
				if n.dot((other[0] as Vector2) - a) > 0.0:
					n = -n
				var t := d.dot(c - a)
				var along := absf(d.dot(ax)) * size.x * 0.5 + absf(d.dot(az)) * size.y * 0.5
				if t < -along + 0.02 or t > l + along - 0.02:
					continue
				var sd := n.dot(c - a)
				if sd > best_sd:
					best_sd = sd
					best_n = n
					best_gap = sd - (absf(n.dot(ax)) * size.x * 0.5 + absf(n.dot(az)) * size.y * 0.5)
			if best_sd > -INF and best_gap < PULL_M and best_gap > -PUSH_M:
				c += best_n * (0.002 - best_gap)
	return c


## How far an item's back stands from the nearest wall face (INF when none within 3 m).
static func wall_gap(plan: Dictionary, centre: Vector2, size: Vector2, yaw_deg: float, back: Vector2) -> float:
	var back_c := centre + rot(back * (size.y * 0.5), yaw_deg)
	var f := nearest_face(plan, back_c, centre, 3.0)
	return INF if f.is_empty() else float(f["dist"])


# --- fixtures in a room prop's frame -------------------------------------------------

## A fixture record as an item. `origin` is the room prop's plan point.
static func fixture_item(room_key: String, room_prop: String, origin: Vector2, storey: int, fix: Dictionary) -> Dictionary:
	var cat := str(fix.get("catalog", ""))
	var row := SpaceFixtureCatalog.row(cat)
	var size := SpaceFixtureCatalog.size_for(fix)
	var body := SpaceFixtureCatalog.body_centre(fix)
	return {"uid": "%s/%s" % [room_prop, str(fix.get("id", ""))], "id": str(fix.get("id", "")),
		"kind": "fixture", "catalog": cat, "label": str(row.get("label", cat)), "storey": storey,
		"centre": origin + Vector2(body.x, body.z), "size": Vector2(size.x, size.y), "height": size.z,
		"yaw": float(fix.get("yaw_deg", 0.0)), "back": back_local(cat), "wall": false,
		"room_key": room_key, "room_prop": room_prop}


## A module (a prop mounted on the house) as an item.
## `size3` (w, d, h) is the placed piece's own size when it has one (a
## HomeFurniture piece), else the catalog row's.
static func module_item(prop_id: String, module: String, label: String, storey: int,
		centre: Vector2, yaw_deg: float, wall: bool, size3: Vector3 = Vector3.ZERO) -> Dictionary:
	var sz := HouseModuleCatalog.size_of(module)
	var h := HouseModuleCatalog.height_of(module)
	if size3.x > 0.0:
		sz = Vector2(size3.x, size3.y)
		h = size3.z
	var it := {"uid": prop_id, "id": prop_id, "kind": "module", "module": module, "label": label,
		"storey": storey, "centre": centre, "size": sz, "height": h, "yaw": yaw_deg,
		"back": Vector2(0, -1), "wall": wall, "room_key": "", "room_prop": ""}
	if module.begins_with("hf_"):
		it["furniture_kind"] = HomeFurniture.kind_of_module(module)
	return it


## `spec` with one more fixture (a room's space_spec) whose body stands at
## `centre` (plan) turned `yaw_deg`, in a room whose prop stands at `origin`.
## -> {spec, id} ("" id when the catalog row is unknown).
static func add_fixture_at(spec: Dictionary, catalog: String, origin: Vector2, centre: Vector2, yaw_deg: float) -> Dictionary:
	var before := {}
	for f in SpaceDesign.normalize(spec)["fixtures"]:
		before[str((f as Dictionary)["id"])] = true
	var s := SpaceDesign.add_fixture(spec, catalog)
	var made := ""
	for f in s["fixtures"]:
		if not before.has(str((f as Dictionary)["id"])):
			made = str((f as Dictionary)["id"])
	if made == "":
		return {"spec": s, "id": ""}
	var body := centre - origin
	return {"spec": SpaceDesign.set_item_pose(s, made, body.x, body.y, yaw_deg), "id": made}


static func move_fixture_to(spec: Dictionary, id: String, origin: Vector2, centre: Vector2, yaw_deg: float) -> Dictionary:
	var body := centre - origin
	return SpaceDesign.set_item_pose(spec, id, body.x, body.y, yaw_deg)


# --- door swings --------------------------------------------------------------------

## The floor each door's leaf sweeps: [{id, storey-less poly}] from a plan.
static func swing_zones(plan: Dictionary) -> Array:
	var out: Array = []
	for oid: String in plan["openings"]:
		var o: Dictionary = plan["openings"][oid]
		if str(o["type"]) != "door":
			continue
		var style := str(o.get("style", "single"))
		if style == "sliding" or style == "pocket" or style == "garage":
			continue
		var w: Dictionary = plan["walls"][str(o["wall"])]
		var a := HousePlan.pos(plan, str(w["a"]))
		var d := (HousePlan.pos(plan, str(w["b"])) - a).normalized()
		var n := Vector2(-d.y, d.x)
		var c := HousePlan.opening_pos(plan, oid)
		var width := float(o["w"])
		var leaves: Array = []
		if style == "double":
			leaves = [[c - d * width * 0.25, width * 0.5, true], [c + d * width * 0.25, width * 0.5, false]]
		else:
			leaves = [[c, width, str(o.get("swing", "l")) != "r"]]
		for lf: Array in leaves:
			var lc: Vector2 = lf[0]
			var lw: float = lf[1]
			var hinge_a: bool = lf[2]
			var side := -1.0 if bool(o.get("flip", false)) else 1.0
			var hinge := lc - d * lw * 0.5 if hinge_a else lc + d * lw * 0.5
			var closed_dir := d if hinge_a else -d
			var open_dir := n * side
			var poly := PackedVector2Array([hinge])
			for i in 9:
				var t := float(i) / 8.0
				var v := (closed_dir * (1.0 - t) + open_dir * t).normalized()
				poly.append(hinge + v * lw)
			out.append({"id": oid, "poly": poly})
	return out


# --- checks -------------------------------------------------------------------------

## What is wrong with the furniture: [{level, text, ids}].
## `items` are the doc's items on every storey; `room_specs` maps a room key to
## its prop's space_spec (a missing one is an empty room).
static func checks(doc: Dictionary, items: Array, room_specs: Dictionary = {}) -> Array:
	var out: Array = []
	var all_rooms := rooms(doc)
	var polys: Dictionary = {}     # storey -> [room outline]
	var swings: Dictionary = {}    # storey -> door swing zones
	for si in HouseDoc.count(doc):
		var plan0 := HouseDoc.storey(doc, si)
		var ps: Array = []
		for r0: Dictionary in HousePlan.rooms(plan0):
			ps.append(r0["poly"])
		polys[si] = ps
		swings[si] = swing_zones(plan0)
	for it: Dictionary in items:
		var si := int(it["storey"])
		var plan := HouseDoc.storey(doc, si)
		if plan.is_empty():
			continue
		var centre: Vector2 = it["centre"]
		var label := str(it["label"])
		var inside := false
		for rp: PackedVector2Array in polys[si]:
			if Geometry2D.is_point_in_polygon(centre, rp):
				inside = true
				break
		if not inside:
			out.append({"level": "warn", "ids": [str(it["uid"])],
				"text": "%s is outside every room." % label})
			continue
		if bool(it.get("wall", false)):
			var gap := wall_gap(plan, centre, it["size"], float(it["yaw"]), it["back"])
			if gap > WALL_UNIT_GAP_M:
				out.append({"level": "warn", "ids": [str(it["uid"])],
					"text": "%s hangs on nothing. Put its back on a wall." % label})
		else:
			var poly := item_poly(centre, it["size"], float(it["yaw"]))
			for z: Dictionary in swings[si]:
				var hit: Array = Geometry2D.intersect_polygons(poly, z["poly"])
				var area := 0.0
				for h in hit:
					area += absf(_area(h))
				if area > SWING_MIN_M2:
					out.append({"level": "warn", "ids": [str(it["uid"])],
						"text": "%s is in the way of a door." % label})
					break
	for r: Dictionary in all_rooms:
		if str(r["type"]) != "kitchen":
			continue
		var spec: Dictionary = (room_specs.get(str(r["key"]), {"type": "kitchen"}) as Dictionary).duplicate(true)
		# The house IS the host: the room-in-a-prop complaint is not for the player.
		spec["shell"] = "none"
		for ch: Dictionary in SpaceDesign.checks(spec):
			if str(ch["level"]) == "error":
				out.append({"level": "warn", "ids": [],
					"text": "%s: %s" % [str(r["name"]) if str(r["name"]) != "" else "Kitchen", str(ch["text"])]})
	return out


static func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return a * 0.5
