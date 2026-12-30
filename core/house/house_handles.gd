class_name HouseHandles
extends RefCounted

## The resize handles of the House designer's 3D tab (F-057 phase 6). Pure and
## autoload-free: what handles a selection has, where they are, and what pulling
## one does. Every edit is one of the pure plan functions the Plan tab and the
## inspector already use (set_wall_length, set_opening, HouseOutdoor.move_edge,
## HouseRoofEdit.move_ridge_end, SpaceDesign.set_item_size ...), so undo, clamps
## and the checks are the same however a size was changed.
##
##   var hs := HouseHandles.handles_for(pick, doc, spec, items, view)
##   var t := HouseHandles.axis_drag(ray_origin, ray_dir, h["at"], h["axis"])   # axis handle
##   var d := HouseHandles.plane_drag(ray_origin, ray_dir, h["at"])             # corner: Vector2
##   var state := {"doc": doc, "spec": spec, "pieces": pieces, "items": items}
##   HouseHandles.apply(state, h, t)        # mutates state; false = nothing changed
##
## A handle is {id, kind, oid, storey, at: Vector3 (house frame, x / z = the plan,
## y = height), axis: Vector3 (a unit vector, ZERO for a plane handle), mode:
## "axis" | "plane", op, k (what the op needs)}. For an axis handle `t` is the
## distance pulled along the axis; for a plane handle it is a Vector2 plan offset.
## `t` is always measured from the handle's `at` at the moment of the grab, so the
## edit is a function of where the drag started (apply it to a fresh copy of the
## state for a preview).
##
## Kinds and ops:
##   wall      end_a / end_b (the inside length, the other end stays), side_p / side_n
##             (the face follows: thickness grows 2 t), top (height)
##   opening   move (the middle: along the wall and, for a window, up and down),
##             left / right (the other jamb stays), top (head), bottom (a window's
##             sill: the head stays), c_lt / c_rt / c_lb / c_rb (a corner: the two
##             edges that meet there, the opposite corner stays). These three are
##             FACE handles (mode "face"): `t` is Vector2(along the wall, up), measured
##             in the wall's own plane (`u` = the wall's direction).
##   outdoor   v<i> (a corner, plane), e<i> (an edge across), top (deck height, or a
##             pergola's)
##   roof      ridge_a / ridge_b (along the ridge), eave_l / eave_r (the wall line),
##             ridge_h (both pitches while the ridge stays level; one only when the
##             piece is already off level, the side that makes the ridge)
##   furn      w_p / w_n / d_p / d_n (a side) and c_pp / c_pn / c_np / c_nn (a corner,
##             plane) within the row's `resizable` range; the far side stays.
## Appliances and chairs have no handles.

const SNAP_M := 0.05
const MIN_PITCH := 5.0
const MAX_PITCH := 75.0
const PERGOLA_H_MIN := 1.8
const PERGOLA_H_MAX := 5.0
const LEVEL_TOL_M := 0.05


static func _h(kind: String, oid: String, si: int, id: String, at: Vector3, axis: Vector3, op: String, k: Variant = null) -> Dictionary:
	return {"id": id, "kind": kind, "oid": oid, "storey": si, "at": at, "axis": axis,
		"mode": "axis" if axis.length_squared() > 0.5 else "plane", "op": op, "k": k}


static func _v3(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)


static func _dir3(d: Vector2) -> Vector3:
	return Vector3(d.x, 0.0, d.y)


# --- which handles --------------------------------------------------------------------

## The handles of the selected thing `pk` ({kind, id, storey}); [] when it has none.
## `view` (HousePick3D.view_of) leaves out a handle on a part the cut view lowered.
static func handles_for(pk: Dictionary, doc: Dictionary, spec: Dictionary, items: Array, view: Dictionary = {}) -> Array:
	var kind := str(pk.get("kind", ""))
	var id := str(pk.get("id", ""))
	var si := clampi(int(pk.get("storey", 0)), 0, maxi(HouseDoc.count(doc) - 1, 0))
	match kind:
		"wall":
			return _wall_handles(doc, si, id, view)
		"opening":
			return _opening_handles(doc, si, id, view)
		"outdoor":
			if str(pk.get("sid", "")) != "":
				return _stair_handles(doc, spec, id, str(pk["sid"]))
			return _outdoor_handles(doc, spec, id)
		"roof":
			return _roof_handles(doc, spec, id)
		"furn":
			return _furn_handles(doc, items, id)
		"stair":
			return _indoor_stair_handles(doc, id)
	return []


## An indoor stair's handles: its two sides (the width: the far side stays), or a
## spiral's rim (its radius).
static func _indoor_stair_handles(doc: Dictionary, sid: String) -> Array:
	var st := HouseDoc.stair(doc, sid)
	if st.is_empty():
		return []
	var si := int(st.get("storey", 0))
	var y := HouseDoc.storey_y(doc, si) + 0.35
	var at := Vector2(float(st["at"][0]), float(st["at"][1]))
	if str(st.get("shape", "straight")) == "spiral":
		var r := float(st.get("radius_m", HouseStair.SPIRAL_R))
		return [_h("stair", sid, si, "rad", _v3(at + Vector2(r, 0.0), y), Vector3(1, 0, 0), "stair_r")]
	var dir := Vector2.from_angle(deg_to_rad(float(st.get("yaw_deg", 0.0))))
	var n := Vector2(-dir.y, dir.x)
	var hw := float(st.get("width_m", HouseStair.WIDTH_M)) * 0.5
	var c := at + dir * 0.45
	return [
		_h("stair", sid, si, "w_p", _v3(c + n * hw, y), _dir3(n), "stair_w", 1.0),
		_h("stair", sid, si, "w_n", _v3(c - n * hw, y), _dir3(-n), "stair_w", -1.0)]


static func _cut_ids(doc: Dictionary, si: int, view: Dictionary) -> Array:
	if view.is_empty() or int(view.get("shown", si)) != si:
		return []
	return HouseCut.walls_to_cut(doc, si, view.get("view_dir", Vector2(0, -1)), int(view.get("mode", HouseCut.UP)))


static func _wall_handles(doc: Dictionary, si: int, wid: String, view: Dictionary) -> Array:
	var plan := HouseDoc.storey(doc, si)
	if not (plan.get("walls", {}) as Dictionary).has(wid):
		return []
	var w: Dictionary = plan["walls"][wid]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	var ln := a.distance_to(b)
	if ln < 1e-4:
		return []
	var d := (b - a) / ln
	var n := Vector2(-d.y, d.x)
	var sy := HouseDoc.storey_y(doc, si)
	var hgt := float(w.get("h", HousePlan.WALL_H))
	var cut := _cut_ids(doc, si, view).has(wid)
	var ymid := sy + (HouseCut.KNEE_M if cut else minf(hgt, HouseDoc.ceiling_y(doc, si) - sy)) * 0.5
	var mid := (a + b) * 0.5
	var th := float(w["t"])
	var out: Array = [
		_h("wall", wid, si, "end_a", _v3(a, ymid), _dir3(-d), "wall_end", "a"),
		_h("wall", wid, si, "end_b", _v3(b, ymid), _dir3(d), "wall_end", "b"),
		_h("wall", wid, si, "side_p", _v3(mid + n * th * 0.5, ymid), _dir3(n), "wall_side", 1.0),
		_h("wall", wid, si, "side_n", _v3(mid - n * th * 0.5, ymid), _dir3(-n), "wall_side", -1.0)]
	if not cut:
		out.append(_h("wall", wid, si, "top", _v3(mid, sy + hgt), Vector3.UP, "wall_top"))
	return out


static func _opening_handles(doc: Dictionary, si: int, oid: String, view: Dictionary) -> Array:
	var plan := HouseDoc.storey(doc, si)
	if not (plan.get("openings", {}) as Dictionary).has(oid):
		return []
	var o: Dictionary = plan["openings"][oid]
	var wid := str(o["wall"])
	if not (plan["walls"] as Dictionary).has(wid):
		return []
	var w: Dictionary = plan["walls"][wid]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	if a.distance_to(b) < 1e-4:
		return []
	var d := (b - a).normalized()
	var c := a + d * float(o["at"])
	var sy := HouseDoc.storey_y(doc, si)
	var y0 := sy + float(o["sill"])
	var y1 := minf(y0 + float(o["h"]), HouseDoc.ceiling_y(doc, si))
	var clipped := false
	if _cut_ids(doc, si, view).has(wid):
		y1 = minf(y1, sy + HouseCut.KNEE_M)
		clipped = true
	if y1 - y0 < 0.05:
		return []
	var ymid := (y0 + y1) * 0.5
	var hw := float(o["w"]) * 0.5
	var is_win := str(o.get("type", "")) == "window"
	var out: Array = []
	if str(o.get("type", "")) != "fireplace":
		out.append(_face(_h("opening", oid, si, "move", _v3(c, ymid), Vector3.ZERO, "open_move"), d))
	out.append(_h("opening", oid, si, "left", _v3(c - d * hw, ymid), _dir3(-d), "open_side", -1.0))
	out.append(_h("opening", oid, si, "right", _v3(c + d * hw, ymid), _dir3(d), "open_side", 1.0))
	if not clipped:
		out.append(_h("opening", oid, si, "top", _v3(c, y1), Vector3.UP, "open_top"))
	if is_win:
		out.append(_h("opening", oid, si, "bottom", _v3(c, y0), Vector3.DOWN, "open_bottom"))
	if str(o.get("type", "")) != "fireplace":
		if not clipped:
			out.append(_face(_h("opening", oid, si, "c_lt", _v3(c - d * hw, y1), Vector3.ZERO, "open_corner", [-1.0, 1.0]), d))
			out.append(_face(_h("opening", oid, si, "c_rt", _v3(c + d * hw, y1), Vector3.ZERO, "open_corner", [1.0, 1.0]), d))
		if is_win:
			out.append(_face(_h("opening", oid, si, "c_lb", _v3(c - d * hw, y0), Vector3.ZERO, "open_corner", [-1.0, -1.0]), d))
			out.append(_face(_h("opening", oid, si, "c_rb", _v3(c + d * hw, y0), Vector3.ZERO, "open_corner", [1.0, -1.0]), d))
	return out


## Makes `h` a face handle: dragged in the vertical plane along plan direction `d`.
static func _face(h: Dictionary, d: Vector2) -> Dictionary:
	h["mode"] = "face"
	h["u"] = _dir3(d)
	return h


## Where a ray meets the vertical plane through `p0` along `u`, as (along u, up)
## from p0; null when the ray runs along the plane or meets it behind the eye.
static func face_drag(origin: Vector3, dir: Vector3, p0: Vector3, u: Vector3) -> Variant:
	var nrm := u.cross(Vector3.UP)
	var den := dir.dot(nrm)
	if absf(den) < 1e-5:
		return null
	var s := (p0 - origin).dot(nrm) / den
	if s < 0.0 or s > 400.0:
		return null
	var q := origin + dir * s - p0
	return Vector2(q.dot(u), q.y)


static func _outdoor_handles(doc: Dictionary, spec: Dictionary, id: String) -> Array:
	var o := HouseOutdoor.find(doc, id)
	if o.is_empty():
		return []
	var poly := HouseOutdoor.poly_of(o)
	if poly.size() < 3:
		return []
	var top := HouseOutdoor.top_y(o, HouseOutdoor.floor_step(spec))
	var out: Array = []
	for i in poly.size():
		out.append(_h("outdoor", id, 0, "v%d" % i, _v3(poly[i], top), Vector3.ZERO, "out_vertex", i))
	for i in poly.size():
		var f := HouseOutdoor.edge_frame(o, i)
		if f.is_empty():
			continue
		var mid: Vector2 = ((f["p0"] as Vector2) + (f["p1"] as Vector2)) * 0.5
		out.append(_h("outdoor", id, 0, "e%d" % i, _v3(mid, top), _dir3(f["out"]), "out_edge", i))
	var bb := HouseGeo.bounds(poly)
	var is_perg := str(o.get("kind", "deck")) == "pergola"
	if str(o.get("kind", "")) == "garage":
		return out         # a garage has no height handle: its walls are set in the inspector
	out.append(_h("outdoor", id, 0, "top", _v3(bb.get_center(), top + (0.0 if is_perg else 0.0)), Vector3.UP,
		"out_h" if is_perg else "out_top"))
	return out


## A deck stair's handles: its middle (slides it along its edge) and its two sides
## (the width: the opposite side stays). Where the stair meets the deck edge, at the
## deck's height.
static func _stair_handles(doc: Dictionary, spec: Dictionary, id: String, sid: String) -> Array:
	var o := HouseOutdoor.find(doc, id)
	var st := HouseOutdoor.find_stair(o, sid)
	if st.is_empty():
		return []
	var f := HouseOutdoor.edge_frame(o, int(st["edge"]))
	if f.is_empty():
		return []
	var top := HouseOutdoor.top_y(o, HouseOutdoor.floor_step(spec)) + 0.05
	var d: Vector2 = f["dir"]
	var at := float(st["at"])
	var hw := float(st["w"]) * 0.5
	var p0: Vector2 = f["p0"]
	return [
		_h("outdoor", id, 0, "sm", _v3(p0 + d * at, top), _dir3(d), "out_stair_move", sid),
		_h("outdoor", id, 0, "sw0", _v3(p0 + d * (at - hw), top), _dir3(-d), "out_stair_w", sid),
		_h("outdoor", id, 0, "sw1", _v3(p0 + d * (at + hw), top), _dir3(d), "out_stair_w", sid)]


static func _piece_eave_y(p: Dictionary, eaves: Dictionary) -> float:
	var si := int(p.get("storey", -1))
	var e := float(eaves.get(si, eaves.get(-1, 0.0)))
	if str(p.get("kind", "main")) == "dormer" and p.has("base_y"):
		e = float(p["base_y"])
	return e


static func _roof_handles(doc: Dictionary, spec: Dictionary, id: String) -> Array:
	var pieces_v: Variant = spec.get("roof_pieces", [])
	if not (pieces_v is Array):
		return []
	return roof_handles_of(doc, pieces_v, id)


## The roof handles of piece `id` in `pieces` (the designer passes its own pieces).
static func roof_handles_of(doc: Dictionary, pieces: Array, id: String) -> Array:
	var p := HouseRoofEdit.get_piece(RoofPieces.normalize(pieces), id)
	if p.is_empty():
		return []
	var eaves := HouseRoofEdit.eaves_for(doc)
	var e := _piece_eave_y(p, eaves)
	var rh := HouseRoofEdit.ridge_height(p, eaves)
	var a := Vector2(float(p["a"][0]), float(p["a"][1]))
	var b := Vector2(float(p["b"][0]), float(p["b"][1]))
	var d := (b - a).normalized() if a.distance_to(b) > 1e-9 else Vector2(1, 0)
	var il: Array = HouseRoofEdit.eave_line(p, "l")
	var ir: Array = HouseRoofEdit.eave_line(p, "r")
	var n := Vector2(-d.y, d.x)
	return [
		_h("roof", id, 0, "ridge_a", _v3(a, rh), _dir3(-d), "ridge_end", "a"),
		_h("roof", id, 0, "ridge_b", _v3(b, rh), _dir3(d), "ridge_end", "b"),
		_h("roof", id, 0, "ridge_h", _v3((a + b) * 0.5, rh), Vector3.UP, "ridge_h"),
		_h("roof", id, 0, "eave_l", _v3(((il[0] as Vector2) + (il[1] as Vector2)) * 0.5, e), _dir3(n), "eave", "l"),
		_h("roof", id, 0, "eave_r", _v3(((ir[0] as Vector2) + (ir[1] as Vector2)) * 0.5, e), _dir3(-n), "eave", "r")]


static func _find_item(items: Array, uid: String) -> Dictionary:
	for it: Variant in items:
		if str((it as Dictionary).get("uid", "")) == uid:
			return it
	return {}


static func _furn_axes(it: Dictionary) -> Array:
	var bas := Basis(Vector3.UP, deg_to_rad(float(it["yaw"])))
	var bx := bas * Vector3.RIGHT
	var bz := bas * Vector3.BACK
	return [Vector2(bx.x, bx.z), Vector2(bz.x, bz.z)]


## Which sides of a piece may be pulled: {"w"|"d"|"h": [min, max]} ({} = fixed).
## A room fixture's from its catalog row, a furniture piece's from HomeFurniture.
static func item_ranges(it: Dictionary) -> Dictionary:
	if str(it.get("kind", "")) == "fixture" or str(it.get("catalog", "")) != "":
		return SpaceFixtureCatalog.resizable_of(str(it.get("catalog", "")))
	var fk := str(it.get("furniture_kind", ""))
	if fk != "":
		return HomeFurniture.ranges(fk)
	return {}


## `size` (w, d, h; h <= 0 = keep) held inside the piece's ranges.
static func item_clamp(it: Dictionary, size: Vector3) -> Vector3:
	if str(it.get("kind", "")) == "fixture" or str(it.get("catalog", "")) != "":
		return SpaceFixtureCatalog.clamp_size(str(it.get("catalog", "")), size)
	var fk := str(it.get("furniture_kind", ""))
	if fk != "":
		var h := size.z if size.z > 0.0 else float(it.get("height", HomeFurniture.default_size(fk).z))
		return HomeFurniture.clamp_size(fk, Vector3(size.x, size.y, h))
	return size


static func _furn_handles(doc: Dictionary, items: Array, uid: String) -> Array:
	var it := _find_item(items, uid)
	if it.is_empty():
		return []
	var rz := item_ranges(it)
	if rz.is_empty():
		return []
	var si := int(it.get("storey", 0))
	var size: Vector2 = it["size"]
	var c: Vector2 = it["centre"]
	var ax: Array = _furn_axes(it)
	var bx: Vector2 = ax[0]
	var bz: Vector2 = ax[1]
	var y := HouseDoc.storey_y(doc, si) + clampf(HousePick3D.item_height(it) * 0.5, 0.15, 0.6)
	var out: Array = []
	var has_w := rz.has("w")
	var has_d := rz.has("d")
	if has_w:
		out.append(_h("furn", uid, si, "w_p", _v3(c + bx * size.x * 0.5, y), _dir3(bx), "furn_side", [0, 1.0]))
		out.append(_h("furn", uid, si, "w_n", _v3(c - bx * size.x * 0.5, y), _dir3(-bx), "furn_side", [0, -1.0]))
	if has_d:
		out.append(_h("furn", uid, si, "d_p", _v3(c + bz * size.y * 0.5, y), _dir3(bz), "furn_side", [1, 1.0]))
		out.append(_h("furn", uid, si, "d_n", _v3(c - bz * size.y * 0.5, y), _dir3(-bz), "furn_side", [1, -1.0]))
	if has_w and has_d:
		for sx: float in [1.0, -1.0]:
			for sz: float in [1.0, -1.0]:
				out.append(_h("furn", uid, si, "c_%s%s" % ["p" if sx > 0 else "n", "p" if sz > 0 else "n"],
					_v3(c + bx * size.x * 0.5 * sx + bz * size.y * 0.5 * sz, y), Vector3.ZERO, "furn_corner", [sx, sz]))
	if rz.has("h"):
		var top := HouseDoc.storey_y(doc, si) + HousePick3D.item_height(it)
		out.append(_h("furn", uid, si, "h_p", _v3(c, top), Vector3.UP, "furn_top", [2, 1.0]))
	return out


# --- dragging -------------------------------------------------------------------------

## How far along the line `p0 + axis * t` the ray `origin + dir * s` passes closest
## (the grab point of a handle drag). 0 when the ray runs along the axis.
static func axis_drag(origin: Vector3, dir: Vector3, p0: Vector3, axis: Vector3) -> float:
	var d1 := dir.normalized()
	var d2 := axis.normalized()
	var r := origin - p0
	var b := d1.dot(d2)
	var d := d1.dot(r)
	var e := d2.dot(r)
	var den := 1.0 - b * b
	if absf(den) < 1e-6:
		return 0.0
	return (e - b * d) / den


## Where a ray meets the horizontal plane through `p0`, as the plan point (x, z);
## null when it runs along the plane.
static func plane_drag(origin: Vector3, dir: Vector3, p0: Vector3) -> Variant:
	if absf(dir.y) < 1e-4:
		return null
	var s := (p0.y - origin.y) / dir.y
	if s < 0.0 or s > 400.0:
		return null
	var q := origin + dir * s
	return Vector2(q.x, q.z)


## The handle grabbed: `t0` (axis) or the plane point (corner) the ray gave at the press.
## Returns what `apply` wants for the pointer now: a float, or a Vector2 offset.
static func drag_value(h: Dictionary, grab: Variant, origin: Vector3, dir: Vector3) -> Variant:
	if str(h.get("mode", "axis")) == "axis":
		return axis_drag(origin, dir, h["at"], h["axis"]) - float(grab)
	var now: Variant = face_drag(origin, dir, h["at"], h["u"]) if str(h["mode"]) == "face" else plane_drag(origin, dir, h["at"])
	if now == null or not (grab is Vector2):
		return null
	return (now as Vector2) - (grab as Vector2)


## What the grab starts from (the value `drag_value` is measured against).
static func grab_value(h: Dictionary, origin: Vector3, dir: Vector3) -> Variant:
	if str(h.get("mode", "axis")) == "axis":
		return axis_drag(origin, dir, h["at"], h["axis"])
	if str(h["mode"]) == "face":
		return face_drag(origin, dir, h["at"], h["u"])
	return plane_drag(origin, dir, h["at"])


# --- editing --------------------------------------------------------------------------

static func _snap(v: float) -> float:
	return snappedf(v, SNAP_M)


## Applies a drag of `handle` by `t` to `state` ({doc, spec, pieces, items}); true
## when something changed. The roof's edit lands in state["pieces"], a piece of
## furniture in state["items"] and state["furn"] = {uid, id, size: Vector2,
## centre: Vector2} (what the modal writes back).
static func apply(state: Dictionary, handle: Dictionary, t: Variant) -> bool:
	var doc: Dictionary = state.get("doc", {})
	var si := int(handle.get("storey", 0))
	var oid := str(handle.get("oid", ""))
	var op := str(handle.get("op", ""))
	var tf := float(t) if not (t is Vector2) else 0.0
	var tv: Vector2 = t if t is Vector2 else Vector2.ZERO
	match op:
		"wall_end":
			var plan := HouseDoc.storey(doc, si)
			if not (plan["walls"] as Dictionary).has(oid):
				return false
			var cur := HousePlanEdit.wall_inside_len(plan, oid)
			var keep := "b" if str(handle["k"]) == "a" else "a"
			var r := HousePlanEdit.set_wall_length(plan, oid, maxf(cur + tf, HousePlan.SNAP_M), keep, "inside")
			return bool(r.get("ok", false))
		"wall_side":
			var plan2 := HouseDoc.storey(doc, si)
			if not (plan2["walls"] as Dictionary).has(oid):
				return false
			return HousePlanEdit.set_wall(plan2, oid, {"t": float(plan2["walls"][oid]["t"]) + 2.0 * tf})
		"wall_top":
			var plan3 := HouseDoc.storey(doc, si)
			if not (plan3["walls"] as Dictionary).has(oid):
				return false
			return HousePlanEdit.set_wall(plan3, oid, {"h": float(plan3["walls"][oid]["h"]) + tf})
		"open_side":
			var plan4 := HouseDoc.storey(doc, si)
			if not (plan4["openings"] as Dictionary).has(oid):
				return false
			var o: Dictionary = plan4["openings"][oid]
			var sgn := float(handle["k"])
			return HousePlanEdit.set_opening(plan4, oid, {"w": float(o["w"]) + tf, "at": float(o["at"]) + sgn * tf * 0.5})
		"open_top":
			var plan5 := HouseDoc.storey(doc, si)
			if not (plan5["openings"] as Dictionary).has(oid):
				return false
			var o5: Dictionary = plan5["openings"][oid]
			var room := HouseDoc.ceiling_y(doc, si) - HouseDoc.storey_y(doc, si) - float(o5["sill"]) - 0.02
			return HousePlanEdit.set_opening(plan5, oid, {"h": clampf(float(o5["h"]) + tf, 0.3, maxf(room, 0.3))})
		"open_bottom":
			var plan6 := HouseDoc.storey(doc, si)
			if not (plan6["openings"] as Dictionary).has(oid):
				return false
			var o6: Dictionary = plan6["openings"][oid]
			var sill := float(o6["sill"])
			var hh := float(o6["h"])
			var ns := clampf(sill - tf, 0.0, sill + hh - 0.3)
			return HousePlanEdit.set_opening(plan6, oid, {"sill": ns, "h": minf(hh + sill - ns, 4.0)})
		"open_move":
			var plan7 := HouseDoc.storey(doc, si)
			if not (plan7["openings"] as Dictionary).has(oid):
				return false
			var o7: Dictionary = plan7["openings"][oid]
			var patch7 := {"at": float(o7["at"]) + _snap(tv.x)}
			var free7 := HouseDoc.ceiling_y(doc, si) - HouseDoc.storey_y(doc, si) - float(o7["h"]) - 0.02
			if str(o7["type"]) == "window" and absf(_snap(tv.y)) > 1e-4:
				patch7["sill"] = clampf(float(o7["sill"]) + _snap(tv.y), 0.0, maxf(free7, 0.0))
			if absf(float(patch7["at"]) - float(o7["at"])) < 1e-4 and not patch7.has("sill"):
				return false
			if HousePlanEdit.set_opening(plan7, oid, patch7):
				return true
			# another opening is in the way sideways: still let it go up and down
			return patch7.has("sill") and HousePlanEdit.set_opening(plan7, oid, {"sill": patch7["sill"]})
		"open_corner":
			var plan8 := HouseDoc.storey(doc, si)
			if not (plan8["openings"] as Dictionary).has(oid):
				return false
			var o8: Dictionary = plan8["openings"][oid]
			var kk: Array = handle["k"]
			var du := _snap(tv.x) * float(kk[0])       # + = wider
			var w8 := maxf(float(o8["w"]) + du, HousePlan.MIN_OPENING_M)
			du = w8 - float(o8["w"])
			var patch8 := {"w": w8, "at": float(o8["at"]) + float(kk[0]) * du * 0.5}
			var dv := _snap(tv.y)
			var top8 := HouseDoc.ceiling_y(doc, si) - HouseDoc.storey_y(doc, si) - 0.02
			if float(kk[1]) > 0.0:
				patch8["h"] = clampf(float(o8["h"]) + dv, 0.3, maxf(top8 - float(o8["sill"]), 0.3))
			else:
				var ns8 := clampf(float(o8["sill"]) + dv, 0.0, float(o8["sill"]) + float(o8["h"]) - 0.3)
				patch8["sill"] = ns8
				patch8["h"] = float(o8["h"]) + float(o8["sill"]) - ns8
			if absf(du) < 1e-4 and absf(float(patch8["h"]) - float(o8["h"])) < 1e-4:
				return false
			return HousePlanEdit.set_opening(plan8, oid, patch8)
		"out_vertex":
			var ob := HouseOutdoor.find(doc, oid)
			if ob.is_empty():
				return false
			var poly := HouseOutdoor.poly_of(ob)
			var vi := int(handle["k"])
			if vi < 0 or vi >= poly.size():
				return false
			var to := poly[vi] + tv
			return HouseOutdoor.move_vertex(doc, oid, vi, Vector2(_snap(to.x), _snap(to.y)))
		"out_edge":
			return HouseOutdoor.move_edge(doc, oid, int(handle["k"]), _snap(tf))
		"out_stair_move":
			var sm := HouseOutdoor.find_stair(HouseOutdoor.find(doc, oid), str(handle["k"]))
			if sm.is_empty():
				return false
			return HouseOutdoor.move_stair(doc, oid, str(handle["k"]), float(sm["at"]) + _snap(tf))
		"out_stair_w":
			var sw := HouseOutdoor.find_stair(HouseOutdoor.find(doc, oid), str(handle["k"]))
			if sw.is_empty():
				return false
			var sg := 1.0 if str(handle["id"]) == "sw1" else -1.0
			var grow := _snap(tf)
			var w0 := float(sw["w"])
			var w1 := clampf(w0 + grow, HouseOutdoor.STAIR_W_MIN, HouseOutdoor.STAIR_W_MAX)
			# the far side stays: the centre follows half of what the width gained
			return HouseOutdoor.set_stair_keys(doc, oid, str(handle["k"]), {"w": w1, "at": float(sw["at"]) + sg * (w1 - w0) * 0.5})
		"out_top":
			var od := HouseOutdoor.find(doc, oid)
			if od.is_empty():
				return false
			var fs := HouseOutdoor.floor_step(state.get("spec", {}))
			var nt := clampf(float(od.get("top_m", 0.0)) + tf, 0.1 - fs, HouseDoc.storey_y(doc, HouseDoc.count(doc) - 1) + 1.5)
			return HouseOutdoor.set_keys(doc, oid, {"top_m": _snap(nt)})
		"out_h":
			var op2 := HouseOutdoor.find(doc, oid)
			if op2.is_empty():
				return false
			var nh := clampf(float(op2.get("h_m", HouseOutdoor.DEFAULT_ROOF_H)) + tf, PERGOLA_H_MIN, PERGOLA_H_MAX)
			return HouseOutdoor.set_keys(doc, oid, {"h_m": _snap(nh)})
		"ridge_end":
			var pieces: Array = state.get("pieces", [])
			var pc := HouseRoofEdit.get_piece(pieces, oid)
			if pc.is_empty():
				return false
			var which := str(handle["k"])
			var e0 := Vector2(float(pc[which][0]), float(pc[which][1]))
			var np := e0 + Vector2((handle["axis"] as Vector3).x, (handle["axis"] as Vector3).z) * tf
			state["pieces"] = HouseRoofEdit.move_ridge_end(pieces, oid, which, np, true)
			return true
		"eave":
			var pieces2: Array = state.get("pieces", [])
			if HouseRoofEdit.get_piece(pieces2, oid).is_empty():
				return false
			state["pieces"] = HouseRoofEdit.move_eave(pieces2, oid, str(handle["k"]), tf)
			return true
		"ridge_h":
			return _apply_ridge_h(state, oid, tf)
		"stair_w":
			var st := HouseDoc.stair(doc, oid)
			if st.is_empty():
				return false
			var w0s := float(st.get("width_m", HouseStair.WIDTH_M))
			var w1s := clampf(_snap(w0s + tf), 0.6, 2.0)
			if absf(w1s - w0s) < 1e-4:
				return false
			var ax3: Vector3 = handle["axis"]
			var at0 := Vector2(float(st["at"][0]), float(st["at"][1]))
			# the far side stays: the middle follows half of what the width gained
			return HousePlanEdit.set_stair(doc, oid, {"width_m": w1s, "at": at0 + Vector2(ax3.x, ax3.z) * (w1s - w0s) * 0.5})
		"stair_r":
			var sp := HouseDoc.stair(doc, oid)
			if sp.is_empty():
				return false
			var r0 := float(sp.get("radius_m", HouseStair.SPIRAL_R))
			var r1 := clampf(_snap(r0 + tf), 0.5, 1.6)
			if absf(r1 - r0) < 1e-4:
				return false
			return HousePlanEdit.set_stair(doc, oid, {"radius_m": r1})
		"furn_side":
			return _apply_furn(state, oid, handle, tf, Vector2.ZERO)
		"furn_corner":
			return _apply_furn(state, oid, handle, 0.0, tv)
		"furn_top":
			return _apply_furn_top(state, oid, tf)
	return false


static func _apply_ridge_h(state: Dictionary, id: String, t: float) -> bool:
	var pieces: Array = state.get("pieces", [])
	var pc := HouseRoofEdit.get_piece(RoofPieces.normalize(pieces), id)
	if pc.is_empty():
		return false
	var wl := float(pc["w"][0])
	var wr := float(pc["w"][1])
	var tl := tan(deg_to_rad(float(pc["pitch"][0])))
	var tr := tan(deg_to_rad(float(pc["pitch"][1])))
	var rl := wl * tl
	var rr := wr * tr
	var rise := maxf(rl, rr)
	var nrise := maxf(rise + t, 0.2)
	var level := absf(rl - rr) <= LEVEL_TOL_M
	var np: Array = [float(pc["pitch"][0]), float(pc["pitch"][1])]
	if level or rl >= rr:
		np[0] = clampf(rad_to_deg(atan(nrise / wl)), MIN_PITCH, MAX_PITCH)
	if level or rr > rl:
		np[1] = clampf(rad_to_deg(atan(nrise / wr)), MIN_PITCH, MAX_PITCH)
	state["pieces"] = HouseRoofEdit.set_piece(pieces, id, {"pitch": np})
	return true


## The top handle: the height of a piece that allows it.
static func _apply_furn_top(state: Dictionary, uid: String, tf: float) -> bool:
	var it := _find_item(state.get("items", []), uid)
	if it.is_empty() or not item_ranges(it).has("h"):
		return false
	var h0 := HousePick3D.item_height(it)
	var size: Vector2 = it["size"]
	var cl := item_clamp(it, Vector3(size.x, size.y, maxf(h0 + tf, 0.01)))
	if absf(cl.z - h0) < 0.0005:
		return false
	it["height"] = cl.z
	state["furn"] = {"uid": uid, "id": str(it.get("id", "")), "size": size, "centre": it["centre"], "height": cl.z}
	return true


static func _apply_furn(state: Dictionary, uid: String, handle: Dictionary, tf: float, tv: Vector2) -> bool:
	var items: Array = state.get("items", [])
	var it := _find_item(items, uid)
	if it.is_empty():
		return false
	var rz := item_ranges(it)
	if rz.is_empty():
		return false
	var size: Vector2 = it["size"]
	var c: Vector2 = it["centre"]
	var ax: Array = _furn_axes(it)
	var ns := size
	var nc := c
	var k: Array = handle["k"]
	if str(handle["op"]) == "furn_side":
		var idx := int(k[0])
		var sgn := float(k[1])
		var want := size
		want[idx] = size[idx] + tf
		var cl := item_clamp(it, Vector3(want.x, want.y, 0.0))
		ns = Vector2(cl.x, cl.y)
		nc = c + (ax[idx] as Vector2) * sgn * (ns[idx] - size[idx]) * 0.5
	else:
		var sx := float(k[0])
		var sz := float(k[1])
		var want2 := Vector2(size.x + tv.dot(ax[0] as Vector2) * sx, size.y + tv.dot(ax[1] as Vector2) * sz)
		var cl2 := item_clamp(it, Vector3(want2.x, want2.y, 0.0))
		ns = Vector2(cl2.x, cl2.y)
		nc = c + (ax[0] as Vector2) * sx * (ns.x - size.x) * 0.5 + (ax[1] as Vector2) * sz * (ns.y - size.y) * 0.5
	if ns.is_equal_approx(size):
		return false
	it["size"] = ns
	it["centre"] = nc
	state["furn"] = {"uid": uid, "id": str(it.get("id", "")), "size": ns, "centre": nc}
	return true


# --- words ----------------------------------------------------------------------------

## A short readout of what the handle sets, for the drag's label ("Width 1.30 m").
static func readout(state: Dictionary, handle: Dictionary) -> String:
	var doc: Dictionary = state.get("doc", {})
	var si := int(handle.get("storey", 0))
	var oid := str(handle.get("oid", ""))
	var f := func(m: float) -> String: return HousePlanEdit.format_length(m)
	match str(handle.get("op", "")):
		"wall_end":
			return "Length %s" % f.call(HousePlanEdit.wall_inside_len(HouseDoc.storey(doc, si), oid))
		"wall_side":
			return "Thickness %s" % f.call(float(HouseDoc.storey(doc, si)["walls"][oid]["t"]))
		"wall_top":
			return "Height %s" % f.call(float(HouseDoc.storey(doc, si)["walls"][oid]["h"]))
		"open_side":
			return "Width %s" % f.call(float(HouseDoc.storey(doc, si)["openings"][oid]["w"]))
		"open_top":
			return "Height %s" % f.call(float(HouseDoc.storey(doc, si)["openings"][oid]["h"]))
		"open_move":
			var om: Dictionary = HouseDoc.storey(doc, si)["openings"][oid]
			if str(om["type"]) == "window":
				return "%s along · sill %s" % [f.call(float(om["at"])), f.call(float(om["sill"]))]
			return "%s along the wall" % f.call(float(om["at"]))
		"open_corner":
			var oc: Dictionary = HouseDoc.storey(doc, si)["openings"][oid]
			return "%s wide · %s high" % [f.call(float(oc["w"])), f.call(float(oc["h"]))]
		"open_bottom":
			return "Sill %s" % f.call(float(HouseDoc.storey(doc, si)["openings"][oid]["sill"]))
		"out_vertex", "out_edge":
			var bb := HouseGeo.bounds(HouseOutdoor.poly_of(HouseOutdoor.find(doc, oid)))
			return "%s x %s" % [f.call(bb.size.x), f.call(bb.size.y)]
		"out_stair_move":
			var sr := HouseOutdoor.find_stair(HouseOutdoor.find(doc, oid), str(handle["k"]))
			return "Stair %s from the corner" % f.call(float(sr.get("at", 0.0))) if not sr.is_empty() else ""
		"out_stair_w":
			var sr2 := HouseOutdoor.find_stair(HouseOutdoor.find(doc, oid), str(handle["k"]))
			return "Stair width %s" % f.call(float(sr2.get("w", 0.0))) if not sr2.is_empty() else ""
		"out_top":
			return "Top %s" % f.call(float(HouseOutdoor.find(doc, oid).get("top_m", 0.0)))
		"out_h":
			return "Height %s" % f.call(float(HouseOutdoor.find(doc, oid).get("h_m", 0.0)))
		"ridge_end", "eave", "ridge_h":
			var p := HouseRoofEdit.get_piece(RoofPieces.normalize(state.get("pieces", [])), oid)
			if p.is_empty():
				return ""
			var rh := HouseRoofEdit.ridge_height(p, HouseRoofEdit.eaves_for(doc))
			return "Ridge %s, pitch %d / %d" % [f.call(rh), int(round(float(p["pitch"][0]))), int(round(float(p["pitch"][1])))]
		"stair_w":
			return "Stair width %s" % f.call(float(HouseDoc.stair(doc, oid).get("width_m", 0.0)))
		"stair_r":
			return "Radius %s" % f.call(float(HouseDoc.stair(doc, oid).get("radius_m", 0.0)))
		"furn_side", "furn_corner":
			var it := _find_item(state.get("items", []), oid)
			if it.is_empty():
				return ""
			var s: Vector2 = it["size"]
			return "%s x %s" % [f.call(s.x), f.call(s.y)]
		"furn_top":
			var it2 := _find_item(state.get("items", []), oid)
			if it2.is_empty():
				return ""
			return "Height %s" % f.call(HousePick3D.item_height(it2))
	return ""


## The handle `id` of a handle list, or {}.
static func find(hs: Array, id: String) -> Dictionary:
	for h: Variant in hs:
		if str((h as Dictionary).get("id", "")) == id:
			return h
	return {}


## Handles worth drawing on the plan (the floor ones: corners, edges, sides), as
## [{at: Vector2, round: bool, h: the handle, out: Vector2}]; the height handles have
## no place in a plan. `out` is the way a side handle is pulled (zero for a corner):
## the plan draws a wall's or an opening's handle a little way out along it, clear of
## the thing itself. A wall's ends are its corners, which the plan drags already.
static func plan_marks(pk: Dictionary, doc: Dictionary, spec: Dictionary, items: Array) -> Array:
	var out: Array = []
	for h: Dictionary in handles_for(pk, doc, spec, items):
		var op := str(h["op"])
		if ["out_top", "out_h", "out_stair_move", "wall_end", "wall_top", "open_move", "open_top",
				"open_bottom", "open_corner", "furn_top", "ridge_end", "ridge_h", "eave"].has(op):
			continue
		var at: Vector3 = h["at"]
		var ax: Vector3 = h["axis"]
		out.append({"at": Vector2(at.x, at.z), "round": str(h["mode"]) == "plane", "h": h,
			"out": Vector2(ax.x, ax.z)})
	return out
