class_name House3DEdit
extends RefCounted

## Selecting and moving things in the House designer's 3D tab (F-057 phase 5).
## Owned by the designer modal (`host`), which it reaches through a few named
## calls (it never names the modal's class). The rules of what a click hits are
## HousePick3D's; every edit is the same pure plan function the Plan tab uses.
##
##   * a left press on something selects it (the shared selection: `host.select`);
##     a press on nothing is not taken, so the studio orbits; right drag and
##     Shift-drag are never taken either;
##   * a press on something movable and a drag past 4 px moves its GHOST over the
##     plane HousePick3D.drag_plane names; nothing is rebuilt while it moves;
##   * the release makes the ONE edit: `_push_undo`, the edit, `_after_edit` (a
##     single interior rebuild, cached by plan hash).
##
## Draws, under the house root, a node "Edit3D" (meta `studio_no_frame`, so the
## studio does not frame it) with the selection's outline, the hover's and the
## drag's ghost.

const DRAG_PX := 4.0
const TOL_PX := 8.0
const COL_SEL := Color(1.0, 0.78, 0.15)
const COL_HOVER := Color(0.55, 0.85, 1.0)
const COL_GHOST := Color(0.35, 1.0, 0.55)

var host: Control = null
var overlay: Control = null          ## the resize handles (HouseHandleOverlay), told when the selection or the picture changes
var _studio: StudioViewport = null
var _house: Node3D = null
var _root: Node3D = null
var _sel_mi: MeshInstance3D = null
var _hover_mi: MeshInstance3D = null
var _ghost: Node3D = null
var _hover: Dictionary = {}
var _press: Dictionary = {}
## A drag moves a thing only once it is selected (a drag on anything else turns the view).
var drag_needs_selection := true
var _pending: Dictionary = {}
var _cache_key := -1
var _boxes: Array = []
var _spec_cache: Dictionary = {}
var _mats: Dictionary = {}
var stat_picks := 0                  ## rays asked (the harness reads it)
var stat_box_builds := 0             ## times the boxes were made (a cache hit does not count)
var stat_edits := 0                  ## edits a drag release made
var last_pick_us := 0                ## the last pick's cost in microseconds


func _init(modal: Control) -> void:
	host = modal


func _studio_ref() -> StudioViewport:
	_studio = host.call("studio") as StudioViewport
	return _studio


## The house node the outlines hang under (the studio's subject).
func house_node() -> Node3D:
	return _house if _house != null and is_instance_valid(_house) else null


func is_dragging() -> bool:
	return not _press.is_empty() and bool(_press.get("moved", false))


func is_pressed() -> bool:
	return not _press.is_empty()


# --- the boxes ------------------------------------------------------------------------

## The boxes of what the 3D tab shows now (cached on the doc, the furniture, the
## roof / foundation keys and the view).
func boxes() -> Array:
	var doc: Dictionary = host.call("doc")
	var items: Array = host.call("furniture")
	var view: Dictionary = host.call("pick_view")
	var key := hash([host.call("pick_sig"), view])
	if key != _cache_key:
		_cache_key = key
		_spec_cache = host.call("pick_spec")
		_boxes = HousePick3D.boxes(doc, _spec_cache, items, view)
		stat_box_builds += 1
	return _boxes


## What is under a container position: {kind, id, storey, point, t, index} or {}.
func pick_at(pos: Vector2) -> Dictionary:
	var st := _studio_ref()
	if st == null or _house == null or not is_instance_valid(_house):
		return {}
	var ray := st.pick_ray_local(_house, pos)
	if ray.is_empty():
		return {}
	var t0 := Time.get_ticks_usec()
	var hit := HousePick3D.ray(boxes(), ray["origin"], ray["dir"])
	last_pick_us = Time.get_ticks_usec() - t0
	stat_picks += 1
	return hit


func _mpp(t: float) -> float:
	var st := _studio_ref()
	if st == null or st.camera == null:
		return 0.01
	return 2.0 * maxf(t, 0.5) * tan(deg_to_rad(st.camera.fov) * 0.5) / maxf(float(st.viewport.size.y), 1.0)


## Snap reach in metres at the depth a pick was made (8 px).
func tol_at(t: float) -> float:
	return clampf(TOL_PX * _mpp(t), 0.04, 0.3)


# --- input ----------------------------------------------------------------------------

func on_input(e: InputEvent) -> bool:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return not _press.is_empty()
		if mb.pressed:
			if mb.shift_pressed or not _press.is_empty():
				return not _press.is_empty()
			return _begin(mb.position)
		return _end(mb.position)
	if e is InputEventMouseMotion and not _press.is_empty():
		_motion((e as InputEventMouseMotion).position)
		return true
	return false


func _begin(pos: Vector2) -> bool:
	_pending = {}
	var pk := pick_at(pos)
	var kind := str(pk.get("kind", ""))
	var doc: Dictionary = host.call("doc")
	var plane: Dictionary = {}
	if not pk.is_empty() and kind != "cap" and kind != "room":
		plane = HousePick3D.drag_plane(pk, doc, host.call("furniture"), _spec_cache)
	var cur: Dictionary = host.call("selection")
	var same := not cur.is_empty() and str(cur.get("kind", "")) == kind and str(cur.get("id", "")) == str(pk.get("id", "")) \
		and str(cur.get("sid", "")) == str(pk.get("sid", ""))
	if plane.is_empty() or (drag_needs_selection and not same):
		# a floor, the roof's top, nothing, or a thing not selected yet: not taken (the
		# studio orbits); a click that does not move selects it. A drag moves only what
		# is already selected, so turning the view never moves a wall by accident.
		_pending = {"pk": pk, "pos": pos}
		return false
	var ray := _studio_ref().pick_ray_local(_house, pos)
	var hit0: Variant = HousePick3D.plane_hit(plane, ray["origin"], ray["dir"])
	host.call("select", pk)
	if hit0 == null:
		return true
	_press = {"pk": pk, "pos": pos, "plane": plane, "hit0": hit0, "moved": false, "delta": Vector2.ZERO}
	return true


func _motion(pos: Vector2) -> void:
	if not bool(_press["moved"]):
		if pos.distance_to(_press["pos"]) < DRAG_PX:
			return
		_press["moved"] = true
	var ray := _studio_ref().pick_ray_local(_house, pos)
	if ray.is_empty():
		return
	var h: Variant = HousePick3D.plane_hit(_press["plane"], ray["origin"], ray["dir"])
	if h == null:
		return
	var d := HousePick3D.plan_delta(_press["plane"], _press["hit0"], h)
	_press["delta"] = d
	_show_ghost(_press["pk"], d)


func _end(pos: Vector2) -> bool:
	if not _press.is_empty():
		var press := _press
		_press = {}
		_clear_ghost()
		if bool(press["moved"]):
			var d: Vector2 = press["delta"]
			if d.length() > 0.005:
				commit(press["pk"], d, tol_at(float((press["pk"] as Dictionary).get("t", 4.0))))
		return true
	if not _pending.is_empty():
		var pend := _pending
		_pending = {}
		if pos.distance_to(pend["pos"]) < DRAG_PX:
			var pk: Dictionary = pend["pk"]
			var kind := str(pk.get("kind", ""))
			host.call("select", {} if (pk.is_empty() or kind == "cap") else pk)
	return false


func cancel() -> bool:
	if _press.is_empty():
		return false
	_press = {}
	_clear_ghost()
	return true


# --- the edits ------------------------------------------------------------------------

## Makes the edit a drag of `pk` by `delta` (plan metres) stands for. ONE undo step,
## one rebuild. True when something changed. Also what the harness can call.
func commit(pk: Dictionary, delta: Vector2, tol: float = 0.1) -> bool:
	var doc: Dictionary = host.call("doc")
	var kind := str(pk.get("kind", ""))
	var id := str(pk.get("id", ""))
	var si := int(pk.get("storey", 0))
	var plan := HouseDoc.storey(doc, si)
	if kind == "furn":
		var it := _item(id)
		if it.is_empty():
			return false
		var c: Vector2 = (it["centre"] as Vector2) + delta
		var r := HouseRooms.back_snap(plan, c, it["size"], float(it["yaw"]), it["back"], HouseRooms.BACK_TOL_M, false)
		host.call("_on_furnish_move", id, r["centre"], float(r["yaw_deg"]))
		stat_edits += 1
		return true
	if kind == "roof":
		var pieces: Array = host.call("_roof_pieces")
		var pc := HouseRoofEdit.get_piece(pieces, id)
		if pc.is_empty():
			return false
		var e := _ridge(pc)
		var dn := delta.dot(Vector2(-e.y, e.x))
		if absf(dn) < 0.01:
			return false
		host.call("_roof_set", HouseRoofEdit.move_ridge(pieces, id, dn), id, "Roof moved")
		stat_edits += 1
		return true
	var ok := false
	host.call("_push_undo")
	match kind:
		"opening":
			if (plan["openings"] as Dictionary).has(id):
				ok = HousePlanEdit.move_opening_to(plan, id, HousePlan.opening_pos(plan, id) + delta)
		"wall":
			if (plan["walls"] as Dictionary).has(id):
				HousePlanEdit.drag_wall(plan, id, delta)
				ok = true
		"node":
			if (plan["nodes"] as Dictionary).has(id):
				var to := HousePlan.pos(plan, id) + delta
				to = HousePlanEdit.snap(plan, to, null, {"tol": tol, "skip_nodes": [id]})["p"]
				HousePlanEdit.drag_node(plan, id, to, true)
				ok = true
		"stair":
			var st := HouseDoc.stair(doc, id)
			if not st.is_empty():
				var at: Array = st.get("at", [0.0, 0.0])
				var p0 := Vector2(float(at[0]), float(at[1])) if at.size() >= 2 else Vector2.ZERO
				ok = HousePlanEdit.move_stair(doc, id, p0 + delta)
		"fixture":
			var fe := HouseFixtures.find(doc, id)
			if not fe.is_empty():
				var q := HouseFixtures.plan_point(doc, int(fe["storey"]), fe["fx"]) + delta
				ok = bool(HouseFixtures.move(doc, id, q).get("ok", false))
		"outdoor":
			if str(pk.get("sid", "")) != "":
				# a stair slides along its edge
				var od := HouseOutdoor.find(doc, id)
				var sst := HouseOutdoor.find_stair(od, str(pk["sid"]))
				var sf := HouseOutdoor.edge_frame(od, int(sst.get("edge", -1))) if not sst.is_empty() else {}
				if not sf.is_empty():
					ok = HouseOutdoor.move_stair(doc, id, str(pk["sid"]),
						snappedf(float(sst["at"]) + delta.dot(sf["dir"] as Vector2), 0.05))
			else:
				ok = HouseOutdoor.move(doc, id, Vector2(snappedf(delta.x, 0.05), snappedf(delta.y, 0.05)))
	if not ok:
		host.call("_pop_undo")
		return false
	stat_edits += 1
	if kind == "fixture":
		host.call("_after_service_edit")
	else:
		host.call("_after_edit")
	return true


## What the handle drag `h` (HouseHandles) by `value` makes: ONE undo step, one
## rebuild (the roof and furniture go through the designer's own writers, which push
## their own undo step). True when something changed. Also what the harness can call.
func commit_resize(h: Dictionary, value: Variant) -> bool:
	var doc: Dictionary = host.call("doc")
	var kind := str(h.get("kind", ""))
	var id := str(h.get("oid", ""))
	var state := {"doc": doc, "spec": host.call("pick_spec"), "pieces": (host.call("_roof_pieces") as Array).duplicate(true),
		"items": (host.call("furniture") as Array).duplicate(true)}
	if kind == "roof":
		if not HouseHandles.apply(state, h, value):
			return false
		host.call("_roof_set", state["pieces"], id, "Roof reshaped")
		stat_edits += 1
		return true
	if kind == "furn":
		if not HouseHandles.apply(state, h, value) or not state.has("furn"):
			return false
		var f: Dictionary = state["furn"]
		host.call("_on_furn_resize", str(f["uid"]), f["size"], f["centre"], float(f.get("height", -1.0)))
		stat_edits += 1
		return true
	host.call("_push_undo")
	if not HouseHandles.apply(state, h, value):
		host.call("_pop_undo")
		return false
	stat_edits += 1
	host.call("_after_edit")
	return true


## A copy of what a handle drag works on, for the preview: the designer's doc and
## furniture, deep copied, and its roof pieces.
func state_copy(spec: Dictionary = {}) -> Dictionary:
	return {"doc": (host.call("doc") as Dictionary).duplicate(true), "spec": spec if not spec.is_empty() else host.call("pick_spec"),
		"pieces": (host.call("_roof_pieces") as Array).duplicate(true),
		"items": (host.call("furniture") as Array).duplicate(true)}


func _ridge(pc: Dictionary) -> Vector2:
	var a: Array = pc.get("a", [0.0, 0.0])
	var b: Array = pc.get("b", [1.0, 0.0])
	var d := Vector2(float(b[0]) - float(a[0]), float(b[1]) - float(a[1]))
	return d.normalized() if d.length() > 1e-6 else Vector2(1, 0)


func _item(uid: String) -> Dictionary:
	for it: Variant in host.call("furniture"):
		if str((it as Dictionary).get("uid", "")) == uid:
			return it
	return {}


# --- drawing --------------------------------------------------------------------------

## Called after the studio built a house: puts the outline nodes back under it.
func attach(house: Node3D) -> void:
	_house = house
	_root = null
	_sel_mi = null
	_hover_mi = null
	_ghost = null
	_hover = {}
	_cache_key = -1
	if house == null:
		return
	_root = Node3D.new()
	_root.name = "Edit3D"
	_root.set_meta("studio_no_frame", true)
	house.add_child(_root)
	_sel_mi = _lines_node("Sel")
	_hover_mi = _lines_node("Hover")
	_ghost = Node3D.new()
	_ghost.name = "Ghost"
	_root.add_child(_ghost)
	refresh_highlight()


func detach() -> void:
	if _root != null and is_instance_valid(_root) and _root.get_parent() != null:
		_root.get_parent().remove_child(_root)
		_root.queue_free()
	_root = null
	_house = null


func _lines_node(nm: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(mi)
	return mi


func _mat(col: Color, fill: bool = false) -> StandardMaterial3D:
	var key := "%s%s" % [col.to_html(true), fill]
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = col
	m.no_depth_test = true
	m.render_priority = 20
	if fill:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mats[key] = m
	return m


func _box_lines(b: Dictionary) -> PackedVector3Array:
	var out := PackedVector3Array()
	if b.has("poly"):
		var poly: PackedVector2Array = b["poly"]
		var y0 := float(b["y0"])
		var y1 := float(b["y1"])
		for i in poly.size():
			var p := poly[i]
			var q := poly[(i + 1) % poly.size()]
			for y: float in [y0, y1]:
				out.append(Vector3(p.x, y, p.y))
				out.append(Vector3(q.x, y, q.y))
			out.append(Vector3(p.x, y0, p.y))
			out.append(Vector3(p.x, y1, p.y))
		return out
	var xf: Transform3D = b["xf"]
	var h: Vector3 = b["half"]
	var c: Array = []
	for sx: float in [-1.0, 1.0]:
		for sy: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				c.append(xf * Vector3(h.x * sx, h.y * sy, h.z * sz))
	for i in 8:
		for bit in [1, 2, 4]:
			var j: int = i | bit
			if j != i:
				out.append(c[i])
				out.append(c[j])
	return out


func _set_lines(mi: MeshInstance3D, lines: PackedVector3Array, col: Color) -> void:
	if mi == null:
		return
	if lines.is_empty():
		mi.mesh = null
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = lines
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	m.surface_set_material(0, _mat(col))
	mi.mesh = m


func _lines_of(sel: Dictionary) -> PackedVector3Array:
	return lines_for(sel, host.call("doc"), _spec_cache, host.call("furniture"), host.call("_roof_pieces"), boxes())


## The outline of a selection {kind, id, storey} in the given doc / furniture / roof
## pieces (the preview of a resize passes its working copy and its own boxes).
func lines_for(sel: Dictionary, doc: Dictionary, _spec: Dictionary, _items: Array, pieces: Array, bs: Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	var kind := str(sel.get("kind", ""))
	if kind == "roof":
		var pc := HouseRoofEdit.get_piece(pieces, str(sel.get("id", "")))
		if not pc.is_empty():
			var poly := RoofPieces.region_poly(pc)
			var y := float(HouseRoofEdit.eaves_for(doc).get(-1, 3.0)) + 0.03
			for i in poly.size():
				var p := poly[i]
				var q := poly[(i + 1) % poly.size()]
				out.append(Vector3(p.x, y, p.y))
				out.append(Vector3(q.x, y, q.y))
			# the ridge at its height: what a pitch drag changes
			var rh := HouseRoofEdit.ridge_height(pc, HouseRoofEdit.eaves_for(doc))
			out.append(Vector3(float(pc["a"][0]), rh, float(pc["a"][1])))
			out.append(Vector3(float(pc["b"][0]), rh, float(pc["b"][1])))
		return out
	for b: Dictionary in HousePick3D.boxes_of(bs, sel):
		out.append_array(_box_lines(b))
	return out


## Draws the outline of the shared selection (called when it changes, and after a rebuild).
func refresh_highlight() -> void:
	if _root == null or not is_instance_valid(_root):
		return
	var sel: Dictionary = host.call("selection")
	_set_lines(_sel_mi, _lines_of(sel) if not sel.is_empty() else PackedVector3Array(), COL_SEL)
	_hover = {}
	_set_lines(_hover_mi, PackedVector3Array(), COL_HOVER)
	if overlay != null and is_instance_valid(overlay):
		overlay.call("refresh")


func on_hover(pos: Vector2) -> void:
	if _root == null or not is_instance_valid(_root) or not _press.is_empty():
		return
	var pk := pick_at(pos)
	if str(pk.get("kind", "")) in ["cap", "roof"] and str(pk.get("id", "")) == "":
		pk = {}
	var key := "%s|%s" % [str(pk.get("kind", "")), str(pk.get("id", ""))]
	if key == str(_hover.get("key", "")):
		return
	_hover = {"key": key}
	var sel: Dictionary = host.call("selection")
	if pk.is_empty() or (str(sel.get("kind", "")) == str(pk["kind"]) and str(sel.get("id", "")) == str(pk["id"])):
		_set_lines(_hover_mi, PackedVector3Array(), COL_HOVER)
	else:
		_set_lines(_hover_mi, _lines_of(pk), COL_HOVER)


## The resize preview: an outline of what the handle drag would make (nothing is
## rebuilt while it moves). `lines` = [] clears it.
func show_ghost_lines(lines: PackedVector3Array, col: Color = COL_GHOST) -> void:
	if _ghost == null or not is_instance_valid(_ghost):
		return
	_clear_ghost()
	if lines.is_empty():
		return
	var mi := MeshInstance3D.new()
	mi.name = "G"
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ghost.add_child(mi)
	_ghost.position = Vector3.ZERO
	_set_lines(mi, lines, col)


func hover_key() -> String:
	return str(_hover.get("key", ""))


func _clear_ghost() -> void:
	if _ghost == null or not is_instance_valid(_ghost):
		return
	for c in _ghost.get_children():
		_ghost.remove_child(c)
		c.queue_free()


func _show_ghost(pk: Dictionary, delta: Vector2) -> void:
	if _ghost == null or not is_instance_valid(_ghost):
		return
	if _ghost.get_child_count() == 0:
		var lines := _lines_of(pk)
		if lines.is_empty():
			return
		var mi := MeshInstance3D.new()
		mi.name = "G"
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_ghost.add_child(mi)
		_set_lines(mi, lines, COL_GHOST)
	_ghost.position = Vector3(delta.x, 0.0, delta.y)


func ghost_offset() -> Vector3:
	return _ghost.position if _ghost != null and is_instance_valid(_ghost) and _ghost.get_child_count() > 0 else Vector3.ZERO
