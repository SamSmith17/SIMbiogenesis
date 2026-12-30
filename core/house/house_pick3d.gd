class_name HousePick3D
extends RefCounted

## What a ray into the House designer's 3D tab hits, in plan ids (F-057 phase 5).
## Pure and autoload-free: the boxes are worked out from the doc, the spec's roof
## pieces and the furniture items, in the house's own frame (x, z = the plan's x, y;
## y = height over the floor), the frame of `studio.pick_ray_local(house3d, pos)`.
##
##   var view := HousePick3D.view_of(doc, mode, shown, view_dir)
##   var boxes := HousePick3D.boxes(doc, spec, items, view)
##   var hit := HousePick3D.ray(boxes, origin, dir)     # {kind, id, storey, t, point, index} or {}
##   var plane := HousePick3D.drag_plane(hit, doc, items, spec)
##
## A box is {kind, id, storey, xf, half, prio} (xf = box -> house, half = half
## extents) with, for something that is a plan polygon, `poly` + `y0` + `y1` (xf and
## half are then its bounding box) and, for the roof, `model`. The view decides
## what is there to hit, using HouseCut's own rules so a pick matches the picture:
##   * storeys above the shown one are left out (HouseView hides them);
##   * walls up (shown the top): the outer walls and the roof, a cap over the
##     top storey where no roof piece reaches, so the inside is occluded naturally;
##   * cutaway / walls down: the cut walls stand knee high (`HouseCut.KNEE_M`),
##     an opening is cut off with them, nothing is over the shown storey;
##   * x-ray: no walls (they are ghosted), no roof.
## Kinds: opening, fixture, node, wall, furn, stair, outdoor, room, roof, cap
## (cap = the top of the house: "nothing").

const FIXTURE_SIZE := Vector3(0.12, 0.16, 0.06)
const NODE_W := 0.3
const OPEN_PAD := 0.02            ## an opening's box stands this proud of its wall each side
const SLAB_T := 0.08              ## the floor slab a room is picked on
const TIE_M := 0.02               ## within this of the nearest hit the higher prio wins
const DECK_T := 0.25
const STAIR_PICK_ABOVE := 0.05
const POST_W := 0.12
const CAP_T := 0.12
const RAY_MAX := 400.0
const ROOF_PAD_M := 3.0

const PRIO_ROOM := 0
const PRIO_WALL := 1
const PRIO_BODY := 2
const PRIO_SMALL := 3


## The view a pick is made in. `shown` < 0 = the top storey; walls up always sees them all.
static func view_of(doc: Dictionary, mode: int, shown: int = -1, view_dir: Vector2 = Vector2(0, -1)) -> Dictionary:
	var top := maxi(HouseDoc.count(doc) - 1, 0)
	var s := top if (shown < 0 or mode == HouseCut.UP) else clampi(shown, 0, top)
	return {"mode": mode, "shown": s, "top": top, "view_dir": HouseCut.snap_view(view_dir)}


# --- the boxes ------------------------------------------------------------------------

static func _basis_along(d: Vector2) -> Basis:
	var x := Vector3(d.x, 0.0, d.y)
	return Basis(x, Vector3.UP, Vector3(-d.y, 0.0, d.x))


static func _box(kind: String, id: String, si: int, xf: Transform3D, half: Vector3, prio: int) -> Dictionary:
	return {"kind": kind, "id": id, "storey": si, "xf": xf, "half": half, "prio": prio}


static func _prism(kind: String, id: String, si: int, poly: PackedVector2Array, y0: float, y1: float, prio: int) -> Dictionary:
	var bb := HouseGeo.bounds(poly)
	var c := bb.get_center()
	var b := _box(kind, id, si, Transform3D(Basis(), Vector3(c.x, (y0 + y1) * 0.5, c.y)),
		Vector3(bb.size.x * 0.5, (y1 - y0) * 0.5, bb.size.y * 0.5), prio)
	b["poly"] = poly
	b["y0"] = y0
	b["y1"] = y1
	return b


static func boxes(doc: Dictionary, spec: Dictionary, items: Array, view: Dictionary) -> Array:
	var out: Array = []
	var n := HouseDoc.count(doc)
	if n == 0:
		return out
	var mode := int(view.get("mode", HouseCut.UP))
	var top := n - 1
	var shown := clampi(int(view.get("shown", top)), 0, top)
	if mode == HouseCut.UP:
		shown = top
	var vdir: Vector2 = view.get("view_dir", Vector2(0, -1))
	var xray := mode == HouseCut.XRAY
	var shell := HouseCut.shell_shown(mode, shown, top) and not xray
	for si in range(shown + 1):
		_storey_boxes(out, doc, si, shown, mode, vdir, xray)
	_item_boxes(out, doc, items, shown)
	_stair_boxes(out, doc, shown)
	_outdoor_boxes(out, doc, spec)
	if shell:
		_shell_boxes(out, doc, spec, top)
	return out


static func _storey_boxes(out: Array, doc: Dictionary, si: int, shown: int, mode: int, vdir: Vector2, xray: bool) -> void:
	var plan := HouseDoc.storey(doc, si)
	if plan.is_empty():
		return
	var sy := HouseDoc.storey_y(doc, si)
	var cy := HouseDoc.ceiling_y(doc, si)
	var cut: Array = HouseCut.walls_to_cut(doc, si, vdir, mode) if si == shown else []
	var walls: Dictionary = plan["walls"]
	var wids: Array = walls.keys()
	wids.sort()
	if not xray:
		for wid: String in wids:
			var w: Dictionary = walls[wid]
			var a := HousePlan.pos(plan, str(w["a"]))
			var b := HousePlan.pos(plan, str(w["b"]))
			var len := a.distance_to(b)
			if len < 1e-4:
				continue
			var hgt := HouseCut.KNEE_M if cut.has(wid) else (cy - sy)
			var mid := (a + b) * 0.5
			out.append(_box("wall", wid, si, Transform3D(_basis_along((b - a) / len), Vector3(mid.x, sy + hgt * 0.5, mid.y)),
				Vector3(len * 0.5, hgt * 0.5, float(w["t"]) * 0.5), PRIO_WALL))
		var oids: Array = (plan["openings"] as Dictionary).keys()
		oids.sort()
		for oid: String in oids:
			var o: Dictionary = plan["openings"][oid]
			var wid2 := str(o["wall"])
			if not walls.has(wid2):
				continue
			var w2: Dictionary = walls[wid2]
			var a2 := HousePlan.pos(plan, str(w2["a"]))
			var b2 := HousePlan.pos(plan, str(w2["b"]))
			var len2 := a2.distance_to(b2)
			if len2 < 1e-4:
				continue
			var d2 := (b2 - a2) / len2
			var c2 := a2 + d2 * float(o["at"])
			var y0 := sy + float(o["sill"])
			var y1 := minf(y0 + float(o["h"]), cy)
			if cut.has(wid2):
				y1 = minf(y1, sy + HouseCut.KNEE_M)
			if y1 - y0 < 0.05:
				continue
			out.append(_box("opening", oid, si, Transform3D(_basis_along(d2), Vector3(c2.x, (y0 + y1) * 0.5, c2.y)),
				Vector3(float(o["w"]) * 0.5, (y1 - y0) * 0.5, float(w2["t"]) * 0.5 + OPEN_PAD), PRIO_SMALL))
		var nids: Array = (plan["nodes"] as Dictionary).keys()
		nids.sort()
		for nid: String in nids:
			var p := HousePlan.pos(plan, nid)
			var hn := cy - sy
			for wid3: String in HousePlan.walls_at(plan, nid):
				if cut.has(wid3):
					hn = HouseCut.KNEE_M
			out.append(_box("node", nid, si, Transform3D(Basis(), Vector3(p.x, sy + hn * 0.5, p.y)),
				Vector3(NODE_W * 0.5, hn * 0.5, NODE_W * 0.5), PRIO_BODY))
	for e: Variant in HouseFixtures.list(doc, si):
		var fx: Dictionary = e
		var pose := HouseFixtures.pose(doc, si, fx)
		if pose.is_empty():
			continue
		var pos: Vector3 = pose["pos"]
		if str(pose.get("mount", "")) == "wall" and cut.has(str(fx.get("wall", ""))) and pos.y - sy > HouseCut.KNEE_M:
			continue
		var nrm: Vector3 = pose["n"]
		var up: Vector3 = pose["up"]
		var xa := up.cross(nrm).normalized()
		var bas := Basis(xa, up, nrm)
		out.append(_box("fixture", str(fx["id"]), si, Transform3D(bas, pos + nrm * FIXTURE_SIZE.z * 0.5),
			FIXTURE_SIZE * 0.5, PRIO_SMALL))
	if si == shown:
		for r: Dictionary in HousePlan.rooms(plan):
			var poly: PackedVector2Array = r["poly"]
			if poly.size() < 3:
				continue
			out.append(_prism("room", HousePlanEdit.room_key(r), si, poly, sy - SLAB_T, sy, PRIO_ROOM))


static func _item_boxes(out: Array, doc: Dictionary, items: Array, shown: int) -> void:
	for it_v: Variant in items:
		var it: Dictionary = it_v
		var si := int(it.get("storey", 0))
		if si > shown or si < 0:
			continue
		var sy := HouseDoc.storey_y(doc, si)
		var size: Vector2 = it["size"]
		var h := item_height(it)
		var c: Vector2 = it["centre"]
		var yc := sy + h * 0.5
		if bool(it.get("wall", false)):
			yc = sy + float(HouseModuleCatalog.row(str(it.get("module", ""))).get("mount_y", 1.0))
		# a wall cabinet is where it hangs: what stands under it can still be clicked
		var foot := minf(HomeFurniture.hang_of(str(it.get("furniture_kind", ""))), h - 0.05)
		if foot > 0.0:
			h -= foot
			yc = sy + foot + h * 0.5
		out.append(_box("furn", str(it["uid"]), si,
			Transform3D(Basis(Vector3.UP, deg_to_rad(float(it["yaw"]))), Vector3(c.x, yc, c.y)),
			Vector3(size.x * 0.5, h * 0.5, size.y * 0.5), PRIO_BODY))


## How tall a furniture item stands.
static func item_height(it: Dictionary) -> float:
	if float(it.get("height", 0.0)) > 0.0:
		return maxf(float(it["height"]), 0.01)
	if str(it.get("kind", "")) == "fixture":
		return maxf(SpaceFixtureCatalog.size_of(str(it.get("catalog", ""))).z, 0.1)
	return maxf(HouseModuleCatalog.height_of(str(it.get("module", ""))), 0.1)


static func _stair_boxes(out: Array, doc: Dictionary, shown: int) -> void:
	for st_v: Variant in doc["stairs"]:
		var st: Dictionary = st_v
		var lo := int(st["storey"])
		if lo > shown:
			continue
		var y0 := HouseDoc.storey_y(doc, lo)
		var y1 := y0 + HouseDoc.level_h(doc, lo)
		for poly: PackedVector2Array in HouseDoc.stair_footprint(doc, str(st["id"])):
			if poly.size() >= 3:
				out.append(_prism("stair", str(st["id"]), lo, poly, y0, y1, PRIO_BODY))


static func _outdoor_boxes(out: Array, doc: Dictionary, spec: Dictionary) -> void:
	var fs := HouseOutdoor.floor_step(spec)
	for o: Dictionary in HouseOutdoor.list(doc):
		var poly := HouseOutdoor.poly_of(o)
		if poly.size() < 3:
			continue
		var id := str(o["id"])
		var top := HouseOutdoor.top_y(o, fs)
		if str(o.get("kind", "")) == "garage":
			# the whole garage is one pick: its slab up to its wall tops
			out.append(_prism("outdoor", id, 0, poly, top - DECK_T, HouseGarage.wall_top(o, fs), PRIO_BODY))
			continue
		out.append(_prism("outdoor", id, 0, poly, top - DECK_T, top, PRIO_BODY))
		var kind := str(o.get("kind", "deck"))
		var post_top := top
		if kind == "porch":
			post_top = top + float(o.get("h_m", HouseOutdoor.DEFAULT_ROOF_H))
		for q: Vector2 in HouseOutdoor.posts(doc, o):
			var pp := PackedVector2Array([q + Vector2(-POST_W, -POST_W) * 0.5, q + Vector2(POST_W, -POST_W) * 0.5,
				q + Vector2(POST_W, POST_W) * 0.5, q + Vector2(-POST_W, POST_W) * 0.5])
			out.append(_prism("outdoor", id, 0, pp, -fs, post_top, PRIO_BODY))
		# each stair of a deck or porch is its own pick (kind outdoor, with `sid`)
		for st_v: Variant in o.get("stairs", []):
			var sid := str((st_v as Dictionary)["id"])
			var sol := HouseOutdoor.stair_solved_fs(doc, fs, id, sid)
			for fpoly: PackedVector2Array in sol.get("footprint", []):
				if fpoly.size() >= 3:
					var sb := _prism("outdoor", id, 0, fpoly, -fs, -fs + float(sol["climb"]) + STAIR_PICK_ABOVE, PRIO_SMALL)
					sb["sid"] = sid
					out.append(sb)


static func _shell_boxes(out: Array, doc: Dictionary, spec: Dictionary, top: int) -> void:
	var fp := HouseDoc.storey_footprint(doc, top)
	var wt := HouseDoc.storey_y(doc, top) + HouseDoc.level_h(doc, top)
	if fp.size() >= 3:
		var cap := _prism("cap", "", top, fp, wt - CAP_T, wt, PRIO_BODY)
		out.append(cap)
	var pieces: Variant = spec.get("roof_pieces", [])
	if pieces is Array and not (pieces as Array).is_empty():
		var m := RoofPieces.model(RoofPieces.normalize(pieces), HouseRoofEdit.eaves_for(doc), 0.0)
		var bb := HouseGeo.bounds(fp).grow(ROOF_PAD_M) if fp.size() >= 3 else Rect2(-20, -20, 40, 40)
		var rb := _box("roof", "", top, Transform3D(Basis(), Vector3(bb.get_center().x, (float(m.get("top_y", 4.0)) + 0.5) * 0.5, bb.get_center().y)),
			Vector3(bb.size.x * 0.5, (float(m.get("top_y", 4.0)) + 0.5) * 0.5, bb.size.y * 0.5), PRIO_BODY)
		rb["model"] = m
		out.append(rb)


# --- rays ------------------------------------------------------------------------------

## Entry distance of a ray into an oriented box, INF on a miss (or from inside).
static func _slab_t(b: Dictionary, o: Vector3, d: Vector3) -> float:
	var inv: Transform3D = (b["xf"] as Transform3D).affine_inverse()
	var lo: Vector3 = inv * o
	var ld: Vector3 = inv.basis * d
	var h: Vector3 = b["half"]
	var t0 := 0.0
	var t1 := RAY_MAX
	for k in 3:
		var dk := ld[k]
		var ok := lo[k]
		var hk := h[k]
		if absf(dk) < 1e-9:
			if absf(ok) > hk:
				return INF
		else:
			var a := (-hk - ok) / dk
			var c := (hk - ok) / dk
			if a > c:
				var tmp := a
				a = c
				c = tmp
			t0 = maxf(t0, a)
			t1 = minf(t1, c)
			if t0 > t1:
				return INF
	return t0 if t0 > 0.0 else INF


static func _prism_t(poly: PackedVector2Array, y0: float, y1: float, o: Vector3, d: Vector3) -> float:
	var ta := 0.0
	var tb := RAY_MAX
	if absf(d.y) < 1e-9:
		if o.y < y0 or o.y > y1:
			return INF
	else:
		var a := (y0 - o.y) / d.y
		var c := (y1 - o.y) / d.y
		ta = maxf(ta, minf(a, c))
		tb = minf(tb, maxf(a, c))
	if ta > tb:
		return INF
	var p0 := Vector2(o.x + d.x * ta, o.z + d.z * ta)
	var p1 := Vector2(o.x + d.x * tb, o.z + d.z * tb)
	var span := p0.distance_to(p1)
	if span < 1e-7:
		return ta if Geometry2D.is_point_in_polygon(p0, poly) else INF
	var dir := (p1 - p0) / span
	var best := INF
	for seg: PackedVector2Array in Geometry2D.intersect_polyline_with_polygon(PackedVector2Array([p0, p1]), poly):
		for q: Vector2 in [seg[0], seg[seg.size() - 1]]:
			best = minf(best, clampf((q - p0).dot(dir) / span, 0.0, 1.0))
	return INF if best == INF else ta + (tb - ta) * best


static func _roof_t(b: Dictionary, o: Vector3, d: Vector3) -> Dictionary:
	var t_box := _slab_enter(b, o, d)
	if t_box.is_empty():
		return {}
	var te: float = t_box[0]
	var tx: float = t_box[1]
	var r := RoofPieces.ray_hit(b["model"], o + d * te, d, tx - te)
	if not bool(r.get("hit", false)):
		return {}
	return {"t": te + float(r["t"]), "id": str(r.get("id", ""))}


## [t_enter, t_exit] of a ray through a box, also from inside; [] on a miss.
static func _slab_enter(b: Dictionary, o: Vector3, d: Vector3) -> Array:
	var inv: Transform3D = (b["xf"] as Transform3D).affine_inverse()
	var lo: Vector3 = inv * o
	var ld: Vector3 = inv.basis * d
	var h: Vector3 = b["half"]
	var t0 := 0.0
	var t1 := RAY_MAX
	for k in 3:
		if absf(ld[k]) < 1e-9:
			if absf(lo[k]) > h[k]:
				return []
		else:
			var a := (-h[k] - lo[k]) / ld[k]
			var c := (h[k] - lo[k]) / ld[k]
			if a > c:
				var tmp := a
				a = c
				c = tmp
			t0 = maxf(t0, a)
			t1 = minf(t1, c)
			if t0 > t1:
				return []
	return [t0, t1]


## The nearest hit of a ray (house frame): {kind, id, storey, t, point, index} or {}.
## Within TIE_M of the nearest, the box with the higher prio wins, so an opening
## beats its wall. A roof piece of a porch answers as its deck. A hit on the top
## of the house with no roof piece there is kind "cap" (nothing to select).
static func ray(bs: Array, origin: Vector3, dir: Vector3) -> Dictionary:
	var hits: Array = []
	var tmin := INF
	for i in bs.size():
		var b: Dictionary = bs[i]
		var t := INF
		var rid := ""
		if b.has("model"):
			var r := _roof_t(b, origin, dir)
			if r.is_empty():
				continue
			t = float(r["t"])
			rid = str(r["id"])
		elif b.has("poly"):
			t = _prism_t(b["poly"], float(b["y0"]), float(b["y1"]), origin, dir)
		else:
			t = _slab_t(b, origin, dir)
		if t == INF:
			continue
		hits.append([t, i, rid])
		tmin = minf(tmin, t)
	if hits.is_empty():
		return {}
	var best := -1
	var best_prio := -1
	var best_t := INF
	var best_rid := ""
	for h: Array in hits:
		var t2 := float(h[0])
		if t2 > tmin + TIE_M:
			continue
		var prio := int((bs[int(h[1])] as Dictionary)["prio"])
		if prio > best_prio or (prio == best_prio and t2 < best_t):
			best = int(h[1])
			best_prio = prio
			best_t = t2
			best_rid = str(h[2])
	var bx: Dictionary = bs[best]
	var out := {"kind": str(bx["kind"]), "id": str(bx["id"]), "storey": int(bx["storey"]), "t": best_t,
		"point": origin + dir * best_t, "index": best}
	if bx.has("sid"):
		out["sid"] = str(bx["sid"])
	if bx.has("model"):
		if best_rid.begins_with("po_"):
			out["kind"] = "outdoor"
			out["id"] = best_rid.substr(3)
			out["storey"] = 0
		elif best_rid == "":
			out["kind"] = "cap"
		else:
			out["id"] = best_rid
	return out


## The boxes that stand for a selection {kind, id}: the walls, slabs and posts of
## one thing. A roof piece has none (the highlight draws its region).
static func boxes_of(bs: Array, sel: Dictionary) -> Array:
	var out: Array = []
	var kind := str(sel.get("kind", ""))
	var id := str(sel.get("id", ""))
	if kind == "":
		return out
	for b_v: Variant in bs:
		var b: Dictionary = b_v
		if str(b["kind"]) == kind and str(b["id"]) == id and not b.has("model"):
			# a stair's boxes belong to the stair: a selected deck outlines only its own
			if str(b.get("sid", "")) != str(sel.get("sid", "")):
				continue
			out.append(b)
	return out


# --- dragging --------------------------------------------------------------------------

## The plane a pick is dragged on: {normal, point, mode floor | wall | normal, axis}.
## `axis` (a horizontal unit Vector3, ZERO = free) is what the plane's motion is
## kept to: along the wall for an opening or a wall fixture, across it for a wall.
## {} for a pick that does not move (a room, the roof's top, nothing).
static func drag_plane(pick: Dictionary, doc: Dictionary, items: Array = [], spec: Dictionary = {}) -> Dictionary:
	var kind := str(pick.get("kind", ""))
	var si := clampi(int(pick.get("storey", 0)), 0, maxi(HouseDoc.count(doc) - 1, 0))
	var sy := HouseDoc.storey_y(doc, si)
	var pt: Vector3 = pick.get("point", Vector3(0.0, sy, 0.0))
	match kind:
		"furn":
			var it := _item(items, str(pick["id"]))
			var fy := HouseDoc.storey_y(doc, int(it.get("storey", si)))
			return {"normal": Vector3.UP, "point": Vector3(pt.x, fy, pt.z), "mode": "floor", "axis": Vector3.ZERO}
		"node", "stair":
			return {"normal": Vector3.UP, "point": Vector3(pt.x, sy, pt.z), "mode": "floor", "axis": Vector3.ZERO}
		"opening":
			var plan := HouseDoc.storey(doc, si)
			if not (plan["openings"] as Dictionary).has(str(pick["id"])):
				return {}
			return _wall_plane(plan, str((plan["openings"][str(pick["id"])] as Dictionary)["wall"]), pt)
		"wall":
			var plan2 := HouseDoc.storey(doc, si)
			var w := _wall_frame(plan2, str(pick["id"]))
			if w.is_empty():
				return {}
			return {"normal": Vector3.UP, "point": pt, "mode": "normal",
				"axis": Vector3(w["n"].x, 0.0, w["n"].y)}
		"fixture":
			var fe := HouseFixtures.find(doc, str(pick["id"]))
			if fe.is_empty():
				return {}
			var fx: Dictionary = fe["fx"]
			var pose := HouseFixtures.pose(doc, int(fe["storey"]), fx)
			if pose.is_empty():
				return {}
			if str(pose.get("mount", "")) == "wall":
				return _wall_plane(HouseDoc.storey(doc, int(fe["storey"])), str(fx.get("wall", "")), pt)
			var py: float = (pose["pos"] as Vector3).y
			return {"normal": Vector3.UP, "point": Vector3(pt.x, py, pt.z), "mode": "floor", "axis": Vector3.ZERO}
		"outdoor":
			var o := HouseOutdoor.find(doc, str(pick["id"]))
			if o.is_empty():
				return {}
			var axis := Vector3.ZERO
			if str(pick.get("sid", "")) != "":
				var stp := HouseOutdoor.find_stair(o, str(pick["sid"]))
				var sf := HouseOutdoor.edge_frame(o, int(stp.get("edge", -1))) if not stp.is_empty() else {}
				if not sf.is_empty():
					axis = Vector3((sf["dir"] as Vector2).x, 0.0, (sf["dir"] as Vector2).y)
			return {"normal": Vector3.UP, "point": Vector3(pt.x, HouseOutdoor.top_y(o, HouseOutdoor.floor_step(spec)), pt.z),
				"mode": "floor", "axis": axis}
		"roof":
			var ey := float(HouseRoofEdit.eaves_for(doc).get(-1, HouseDoc.wall_top_m(doc)))
			return {"normal": Vector3.UP, "point": Vector3(pt.x, ey, pt.z), "mode": "floor", "axis": Vector3.ZERO}
	return {}


static func _item(items: Array, uid: String) -> Dictionary:
	for it: Variant in items:
		if str((it as Dictionary).get("uid", "")) == uid:
			return it
	return {}


static func _wall_frame(plan: Dictionary, wid: String) -> Dictionary:
	if not (plan["walls"] as Dictionary).has(wid):
		return {}
	var w: Dictionary = plan["walls"][wid]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	if a.distance_to(b) < 1e-6:
		return {}
	var d := (b - a).normalized()
	return {"a": a, "b": b, "d": d, "n": Vector2(-d.y, d.x)}


static func _wall_plane(plan: Dictionary, wid: String, pt: Vector3) -> Dictionary:
	var f := _wall_frame(plan, wid)
	if f.is_empty():
		return {}
	var a: Vector2 = f["a"]
	var d: Vector2 = f["d"]
	var n: Vector2 = f["n"]
	var along := (Vector2(pt.x, pt.z) - a).dot(d)
	var c := a + d * along
	return {"normal": Vector3(n.x, 0.0, n.y), "point": Vector3(c.x, pt.y, c.y), "mode": "wall",
		"axis": Vector3(d.x, 0.0, d.y)}


## Where a ray meets a drag plane, or null when it runs along it.
static func plane_hit(plane: Dictionary, origin: Vector3, dir: Vector3) -> Variant:
	if plane.is_empty():
		return null
	var n: Vector3 = plane["normal"]
	var den := n.dot(dir)
	if absf(den) < 1e-4:
		return null
	var t := n.dot((plane["point"] as Vector3) - origin) / den
	if t < 0.0 or t > RAY_MAX:
		return null
	return origin + dir * t


## The plan offset a drag moved by: the two plane hits' difference, kept to the
## plane's axis when it has one.
static func plan_delta(plane: Dictionary, from_hit: Vector3, to_hit: Vector3) -> Vector2:
	var d := to_hit - from_hit
	var axis: Vector3 = plane.get("axis", Vector3.ZERO)
	if axis.length_squared() > 0.5:
		var k := d.dot(axis)
		return Vector2(axis.x, axis.z) * k
	return Vector2(d.x, d.z)
