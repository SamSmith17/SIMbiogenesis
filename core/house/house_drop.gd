class_name HouseDrop
extends RefCounted

## Dropping a palette card into the Home Designer (F-057 phase 8). Pure: no scene, no
## props. The modal's drag and drop asks it three things:
##   aim(...)      where a piece would stand with the pointer at a plan point (the back leans
##                 on a wall the way a moved piece does);
##   verdict(...)  whether it may go there, and if not the reason in plain words (and which
##                 room type would make it fit, so the modal can offer "Make this room a kitchen");
##   free_spot(...) a free place in a room for a plain click on a card.
##
## A card is named by its pick string, the same ones the Furnish palette always used:
##   "module:<id>"   equipment or flat-pack furniture (HouseModuleCatalog)
##   "fixture:<id>"  a room fixture (SpaceFixtureCatalog): a fridge, a counter, a chair
##   "svc:<kind>"    an outlet, switch, light, tap ... (HouseFixtures)

const KIND_MODULE := "module"
const KIND_FIXTURE := "fixture"
const KIND_SVC := "svc"
const STEP_M := 0.3             ## the grid a free spot is searched on


static func kind_of(pick: String) -> String:
	var i := pick.find(":")
	return pick.substr(0, i) if i > 0 else ""


static func id_of(pick: String) -> String:
	var i := pick.find(":")
	return pick.substr(i + 1) if i >= 0 else pick


static func valid_pick(pick: String) -> bool:
	match kind_of(pick):
		KIND_MODULE:
			return not HouseModuleCatalog.row(id_of(pick)).is_empty()
		KIND_FIXTURE:
			return not SpaceFixtureCatalog.row(id_of(pick)).is_empty()
		KIND_SVC:
			return HouseFixtures.KINDS.has(id_of(pick))
	return false


static func label_of(pick: String) -> String:
	match kind_of(pick):
		KIND_MODULE:
			return str(HouseModuleCatalog.row(id_of(pick)).get("label", id_of(pick)))
		KIND_FIXTURE:
			return str(SpaceFixtureCatalog.row(id_of(pick)).get("label", id_of(pick)))
		KIND_SVC:
			return HouseFixtures.label_of(id_of(pick))
	return pick


## True for the pieces that stand on the floor with a footprint (furniture and appliances).
static func is_body(pick: String) -> bool:
	return kind_of(pick) == KIND_MODULE or kind_of(pick) == KIND_FIXTURE


static func size_of(pick: String) -> Vector2:
	match kind_of(pick):
		KIND_FIXTURE:
			var s := SpaceFixtureCatalog.size_of(id_of(pick))
			return Vector2(s.x, s.y)
		KIND_MODULE:
			return HouseModuleCatalog.size_of(id_of(pick))
	return Vector2(0.3, 0.3)


static func back_of(pick: String) -> Vector2:
	if kind_of(pick) == KIND_FIXTURE:
		return HouseRooms.back_local(id_of(pick))
	return Vector2(0, -1)


## A wall unit hangs on a wall (it is not a floor piece).
static func is_wall_unit(pick: String) -> bool:
	return kind_of(pick) == KIND_MODULE and bool(HouseModuleCatalog.row(id_of(pick)).get("wall", false))


## The room type a fixture card usually stands in ("" = none). Never a gate: it is what
## furnishing a room by itself goes by.
static func room_type_for(pick: String) -> String:
	if kind_of(pick) != KIND_FIXTURE:
		return ""
	var ft := str(SpaceFixtureCatalog.row(id_of(pick)).get("type", ""))
	for t: String in HouseRooms.ROLES:
		if str((HouseRooms.ROLES[t] as Dictionary)["fixtures"]) == ft and ft != "":
			return t
	return ""


static func type_label(t: String) -> String:
	return t.replace("_", " ")


# --- aiming -----------------------------------------------------------------------

## Where the piece would stand with the pointer at plan point `p`, turned `yaw_deg`:
## {centre, yaw_deg, snapped, wid, size, back}. A floor piece leans its back on a wall face
## within reach; `free` (Alt) skips that. A service fixture keeps the point.
static func aim(doc: Dictionary, pick: String, p: Vector2, yaw_deg: float, storey: int, free: bool = false) -> Dictionary:
	var size := size_of(pick)
	var back := back_of(pick)
	var r := {"centre": p, "yaw_deg": yaw_deg, "snapped": false, "wid": ""}
	if is_body(pick) and not free:
		r = HouseRooms.back_snap(HouseDoc.storey(doc, storey), p, size, yaw_deg, back)
	r["size"] = size
	r["back"] = back
	r["pick"] = pick
	return r


# --- may it go here ---------------------------------------------------------------

## {ok, reason, make_type, make_label, room_tag, room_name}. `ok` false = nothing would be
## placed. Nothing is refused for the room's kind: a fridge may stand in the living room.
## (`make_type` is kept for callers; it is never set now.)
static func verdict(doc: Dictionary, pick: String, aimed: Dictionary, storey: int) -> Dictionary:
	var out := {"ok": false, "reason": "", "make_type": "", "make_label": "", "room_tag": "", "room_name": ""}
	var label := label_of(pick)
	var c: Vector2 = aimed["centre"]
	var plan := HouseDoc.storey(doc, storey)
	match kind_of(pick):
		KIND_SVC:
			var chk := HouseFixtures.check(doc, storey, id_of(pick), c)
			out["ok"] = bool(chk["ok"])
			out["reason"] = str(chk["why"])
			return out
		KIND_MODULE:
			var fp := HouseDoc.storey_footprint(doc, storey)
			if fp.size() < 3 or not Geometry2D.is_point_in_polygon(c, fp):
				out["reason"] = "Drop the %s inside the house" % label.to_lower()
				return out
			out["ok"] = true
			return out
		KIND_FIXTURE:
			var r := HousePlan.space_at(plan, c)
			if r.is_empty():
				out["reason"] = "Drop the %s inside a room" % label.to_lower()
				return out
			# Any room takes it. A room's kind only says what usually stands there.
			out["room_tag"] = str(r.get("tag", ""))
			out["room_name"] = str(r.get("name", ""))
			out["ok"] = true
			return out
	out["reason"] = "That is not something that can be put down"
	return out


## True when the verdict is a refusal that one room-type change fixes.
static func fixable(v: Dictionary) -> bool:
	return not bool(v["ok"]) and str(v.get("make_type", "")) != "" and v.has("room_point")


## Names the room holding `p` a `type` (a kitchen, a dining room, a laundry), keeping its name when
## it has one, its floor and paint. True when the plan changed.
static func make_room_type(plan: Dictionary, p: Vector2, type: String) -> bool:
	var r := HousePlan.space_at(plan, p)
	if r.is_empty() or type == "":
		return false
	var tag := str(r.get("tag", ""))
	var nm := str(r.get("name", ""))
	if nm == "":
		nm = type_label(type).capitalize()
	if bool(r.get("zone", false)):
		return HousePlan.set_zone(plan, str(r["zid"]), {"type": type, "name": nm})
	if tag != "":
		return HousePlanEdit.set_room(plan, tag, {"type": type, "name": nm})
	HousePlan.tag_room(plan, HouseRooms.room_point(r), nm, type)
	return true


# --- a free spot for a click on a card -------------------------------------------

## A free place for `pick` in the room around `near` (a plan point) or, failing that, in any
## room that fits it on `storey`. `items` = the furniture now standing (HouseSpaces.items).
## -> {ok, centre, yaw_deg, reason, make_type, make_label, room_tag, ...verdict keys}.
static func free_spot(doc: Dictionary, pick: String, storey: int, near: Vector2, items: Array,
		prefer_room_tag: String = "") -> Dictionary:
	var plan := HouseDoc.storey(doc, storey)
	# a meter or a generator inlet goes on the outside of an outer wall (F-061)
	if kind_of(pick) == KIND_SVC and bool((HouseFixtures.KINDS.get(id_of(pick), {}) as Dictionary).get("outside", false)):
		var os := HouseBackupParts.outside_spot(doc, near, storey)
		if os.is_empty():
			return {"ok": false, "reason": "Draw the house's outer walls first", "make_type": "", "make_label": "", "room_tag": ""}
		return {"ok": true, "reason": "", "make_type": "", "make_label": "", "room_tag": "", "centre": os["p"], "yaw_deg": 0.0}
	var rooms: Array = HousePlan.rooms(plan)
	rooms = HousePlan.zones(plan, rooms) + rooms      # a zone is a space too, and wins inside its room
	if rooms.is_empty():
		return {"ok": false, "reason": "Draw a room first", "make_type": "", "make_label": "", "room_tag": ""}
	# service fixtures: a wall spot or a ceiling / floor spot in the room
	var order: Array = []
	var seed_room := HousePlan.space_at(plan, near)
	if prefer_room_tag != "":
		for r_v: Variant in rooms:
			if str((r_v as Dictionary).get("tag", "")) == prefer_room_tag:
				order.append(r_v)
	# a card clicked (not dragged) goes to a room of its usual kind first, when there is one
	var usual := room_type_for(pick)
	if usual != "":
		for r_v: Variant in rooms:
			if str((r_v as Dictionary).get("type", "")) == usual:
				order.append(r_v)
	if not seed_room.is_empty():
		order.append(seed_room)
	var rest: Array = rooms.duplicate()
	rest.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["area"]) > float(b["area"]))
	for r_v: Variant in rest:
		order.append(r_v)
	var first_refusal: Dictionary = {}
	var tried := {}
	for r_v: Variant in order:
		var room: Dictionary = r_v
		var tag := str(room.get("tag", room.get("poly", "")))
		if tried.has(tag):
			continue
		tried[tag] = true
		var res := _spot_in_room(doc, pick, storey, room, items)
		if bool(res["ok"]):
			return res
		if first_refusal.is_empty():
			first_refusal = res
	return first_refusal


static func _spot_in_room(doc: Dictionary, pick: String, storey: int, room: Dictionary, items: Array) -> Dictionary:
	var poly: PackedVector2Array = room.get("net", PackedVector2Array())
	if poly.size() < 3:
		poly = room["poly"]
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for q: Vector2 in poly:
		lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
		hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	var middle := HouseRooms.room_point(room)
	# a probe tells whether this room can take the card at all
	var probe := aim(doc, pick, middle, 0.0, storey)
	var pv := verdict(doc, pick, probe, storey)
	if kind_of(pick) == KIND_SVC:
		return _svc_spot(doc, pick, storey, room, poly, middle)
	if not bool(pv["ok"]):
		pv["centre"] = middle
		pv["yaw_deg"] = 0.0
		return pv
	var size := size_of(pick)
	var best := {}
	var best_score := INF
	var x := lo.x
	while x <= hi.x:
		var z := lo.y
		while z <= hi.y:
			var p := Vector2(x, z)
			if Geometry2D.is_point_in_polygon(p, poly):
				var a := aim(doc, pick, p, 0.0, storey)
				var c: Vector2 = a["centre"]
				var item_poly := HouseRooms.item_poly(c, size, float(a["yaw_deg"]))
				if _inside(item_poly, poly) and not _hits_items(item_poly, items, storey, is_hung(pick)):
					var score := p.distance_to(middle) - (2.0 if bool(a["snapped"]) else 0.0)
					if score < best_score:
						best_score = score
						best = a
			z += STEP_M
		x += STEP_M
	if best.is_empty():
		return {"ok": false, "reason": "There is no free floor in that room for the %s" % label_of(pick).to_lower(),
			"make_type": "", "make_label": "", "room_tag": "", "centre": middle, "yaw_deg": 0.0}
	var v := verdict(doc, pick, best, storey)
	v["centre"] = best["centre"]
	v["yaw_deg"] = float(best["yaw_deg"])
	return v


static func _svc_spot(doc: Dictionary, pick: String, storey: int, room: Dictionary, poly: PackedVector2Array, middle: Vector2) -> Dictionary:
	var kind := id_of(pick)
	var plan := HouseDoc.storey(doc, storey)
	var cands: Array = []
	if HouseFixtures.mount_of(kind) == "wall":
		# along the room's edge: points just inside the room next to a wall, a step apart
		for i in poly.size():
			var a := poly[i]
			var b := poly[(i + 1) % poly.size()]
			var len := a.distance_to(b)
			var steps := int(len / 0.6)
			if len < 0.8:
				continue
			for s in range(1, steps + 1):
				var q := a.lerp(b, float(s) / float(steps + 1))
				cands.append(q)
	else:
		cands.append(middle)
		cands.append_array([middle + Vector2(0.6, 0), middle - Vector2(0.6, 0), middle + Vector2(0, 0.6), middle - Vector2(0, 0.6)])
	cands.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.distance_to(middle) < b.distance_to(middle))
	var last := {"ok": false, "reason": "There is no free wall in that room", "make_type": "", "make_label": "", "room_tag": ""}
	for q_v: Variant in cands:
		var q: Vector2 = q_v
		var chk := HouseFixtures.check(doc, storey, kind, q)
		if bool(chk["ok"]):
			return {"ok": true, "reason": "", "make_type": "", "make_label": "", "room_tag": "", "centre": q, "yaw_deg": 0.0}
		last["reason"] = str(chk["why"])
	last["centre"] = middle
	last["yaw_deg"] = 0.0
	if plan.is_empty():
		last["reason"] = "Draw a room first"
	return last


static func _inside(item_poly: PackedVector2Array, room_poly: PackedVector2Array) -> bool:
	for q: Vector2 in item_poly:
		if not Geometry2D.is_point_in_polygon(q, room_poly):
			return false
	return true


## A piece that hangs over the counters (a wall cabinet) only gets in another one's way.
static func is_hung(pick: String) -> bool:
	return kind_of(pick) == KIND_MODULE and HomeFurniture.hang_of(HomeFurniture.kind_of_module(id_of(pick))) > 0.0


static func _hits_items(item_poly: PackedVector2Array, items: Array, storey: int, hung: bool = false) -> bool:
	for it_v: Variant in items:
		var it: Dictionary = it_v
		if int(it.get("storey", 0)) != storey:
			continue
		if (HomeFurniture.hang_of(str(it.get("furniture_kind", ""))) > 0.0) != hung:
			continue
		var other := HouseRooms.item_poly(it["centre"], it["size"], float(it["yaw"]))
		if not Geometry2D.intersect_polygons(item_poly, other).is_empty():
			return true
	return false
