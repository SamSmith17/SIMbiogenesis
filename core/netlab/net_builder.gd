class_name NetBuilder
extends Node3D
## The Network Designer's 3D studio (plans/NETWORK_DESIGNER_PLAN.md Phase 2)
## and the placed gear in the world (Phase 3): the indoor gear on a comms
## shelf, the outdoor gear on a short mast, every device at its catalog size
## and drawn as what it is (NetLook: a switch with its jacks and link lights,
## an access point puck with its light ring, a dish radio, a Starlink plate),
## patch cables sagging between the jacks, power bricks and cords to a strip.
##
## Frame: metres, y up, the shelf's front toward +Z, the shelf unit centred on
## x = 0 with its feet on y = 0; the mast stands at x = MAST_X.
##
## build(d) rebuilds everything from a solved design. jack_pos(uid, pid) and
## pick_jack / pick_device (rays in this node's LOCAL frame) are what the
## modal's drag uses. set_status(uid, state) relights a device's status
## lights ("ok" | "warn" | "error" | "off"); set_label_mode / set_selected
## decide which name tags float over the gear.

const SHELF_W := 1.1
const SHELF_D := 0.36
const SHELF_YS := [0.25, 0.65, 1.05]
const SHELF_T := 0.018
const MAST_X := 1.15
const MAST_H := 3.2
const GAP := 0.03
const JACK := Vector3(0.012, 0.010, 0.006)
const CABLE_R := 0.0028
const PICK_R := 0.018
const TEXT_PX := 0.00035
## Shapes that hang off a mast on a clamp.
const MAST_SHAPES := ["dish", "panel", "sector", "tall_puck", "camera", "starlink", "starlink_mini"]

var _jacks: Dictionary = {}      ## uid -> {pid: Vector3 (local)}
var _boxes: Dictionary = {}      ## uid -> AABB (local)
var _labels: Dictionary = {}     ## uid -> Label3D (the floating name tag)
var _status_mats: Dictionary = {}  ## uid -> [StandardMaterial3D, look]
var _mats: Dictionary = {}
var _label_mode := "all"
var _selected := ""


func build(d: Dictionary) -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_jacks.clear()
	_boxes.clear()
	_labels.clear()
	_status_mats.clear()
	var devs: Dictionary = d.get("devices", {}) as Dictionary
	var spec: Dictionary = d.get("spec", {}) as Dictionary
	var links: Dictionary = d.get("links", {}) as Dictionary
	var cabled := {}
	for lu in links:
		var l: Dictionary = links[lu]
		for e in ["a", "b"]:
			var ed: Dictionary = l[e]
			if str(ed.get("port", "")) != "":
				cabled[str(ed["dev"]) + "|" + str(ed["port"])] = true
	_shelf_unit()
	_mast()
	# Indoor gear on the shelves, in diagram column order; outdoor up the mast.
	var indoor: Array = []
	var outdoor: Array = []
	for dv in spec.get("devices", []) as Array:
		var uid := str((dv as Dictionary)["uid"])
		if not devs.has(uid):
			continue
		var r: Dictionary = devs[uid]["row"]
		if bool(r.get("outdoor", false)) or str(NetLook.of(r)["shape"]) in MAST_SHAPES:
			outdoor.append(uid)
		else:
			indoor.append(uid)
	indoor.sort_custom(func(a, b):
		var ca := int(NetSheet.COL_OF_CLASS.get(str(devs[a]["row"].get("class", "")), 4))
		var cb := int(NetSheet.COL_OF_CLASS.get(str(devs[b]["row"].get("class", "")), 4))
		return ca < cb if ca != cb else str(a) < str(b))
	# Eye-level shelf first, then the top one, then the bottom.
	var order := [1, 2, 0]
	var shelf := 0
	var x := -SHELF_W * 0.5 + GAP
	for uid in indoor:
		var sz := _size(devs[uid]["row"])
		if x + sz.x > SHELF_W * 0.5 - GAP and x > -SHELF_W * 0.5 + GAP + 0.001:
			shelf = mini(shelf + 1, order.size() - 1)
			x = -SHELF_W * 0.5 + GAP
		var y := float(SHELF_YS[int(order[shelf])]) + SHELF_T * 0.5
		var centre := Vector3(x + sz.x * 0.5, y + sz.y * 0.5, SHELF_D * 0.5 - sz.z * 0.5 - 0.01)
		_device(uid, _dev_info(devs[uid], cabled, uid), centre, sz, false)
		x += sz.x + GAP
	var my := 1.0
	for uid in outdoor:
		var sz2 := _size(devs[uid]["row"])
		var centre2 := Vector3(MAST_X, my + sz2.y * 0.5, 0.06 + sz2.z * 0.5)
		_device(uid, _dev_info(devs[uid], cabled, uid), centre2, sz2, true)
		my += sz2.y + 0.14
	# Cables between jacks; bricks + cords for wall-powered gear.
	for lu in links:
		var l: Dictionary = links[lu]
		if str(l["kind"]) in ["wifi", "ptp"]:
			_radio_line(str(l["a"]["dev"]), str(l["b"]["dev"]), str(l["kind"]))
			continue
		var pa := jack_pos(str(l["a"]["dev"]), str(l["a"].get("port", "")))
		var pb := jack_pos(str(l["b"]["dev"]), str(l["b"].get("port", "")))
		if pa == Vector3.INF or pb == Vector3.INF:
			continue
		var col := Color(0.95, 0.78, 0.2) if str(l.get("poe_std", "")) != "" else Color(0.15, 0.4, 0.85)
		if str(l["kind"]) == "fiber":
			col = Color(0.2, 0.75, 0.85)
		_cable(pa, pb, col, "Cable_" + str(lu))
	_power(devs, spec)
	_apply_labels()


func _dev_info(dv: Dictionary, cabled: Dictionary, uid: String) -> Dictionary:
	var info := dv.duplicate()
	var lit := {}
	for p in (dv["row"] as Dictionary).get("ports", []) as Array:
		var pid := str((p as Dictionary)["id"])
		if cabled.has(uid + "|" + pid):
			lit[pid] = true
	info["lit"] = lit
	var pw: Dictionary = dv.get("power", {}) as Dictionary
	info["state"] = "ok" if bool(dv.get("powered", false)) else ("error" if not pw.is_empty() else "off")
	return info


# ---------------------------------------------------------------- the world

## A placed device (record key net_device_spec): the device on a small table
## or at the top of a mast.
static func build_device_node(spec: Dictionary, node_name: String = "NetDevice") -> NetBuilder:
	var b := NetBuilder.new()
	b.name = node_name
	b._label_mode = "none"
	var row := NetCatalog.row(str(spec.get("model", "")))
	if row.is_empty():
		row = NetCatalog.row("gen_router")
	var g := NetPlace.device_geom(row, spec.get("opts", {}) as Dictionary)
	var on_mast := str(g["mount"]) == "mast"
	if on_mast:
		b._world_mast()
	else:
		b._world_table()
	var label := str(spec.get("label", ""))
	b._device(str(spec.get("uid", "d")), {"row": row, "label": label if label != "" else str(row.get("name", "")),
		"powered": true, "state": "ok", "lit": {}}, g["centre"], g["size"], on_mast)
	b.set_meta("net_bounds", g["bounds"])
	return b


## A placed comms cabinet (record key net_cabinet_spec): a box on a post, its
## door open, the devices stacked inside with patch leads between them.
static func build_cabinet_node(spec: Dictionary, node_name: String = "NetCabinet") -> NetBuilder:
	var b := NetBuilder.new()
	b.name = node_name
	b._label_mode = "none"
	var uids: Array = spec.get("uids", []) as Array
	var models: Dictionary = spec.get("models", {}) as Dictionary
	var labels: Dictionary = spec.get("labels", {}) as Dictionary
	var cg := NetPlace.cabinet_geom(uids, models)
	b._world_cabinet(cg)
	for u in uids:
		var dd: Dictionary = (cg["devices"] as Dictionary).get(str(u), {}) as Dictionary
		if dd.is_empty():
			continue
		var row := NetCatalog.row(str(models.get(u, "")))
		var lab := str(labels.get(u, ""))
		b._device(str(u), {"row": row, "label": lab if lab != "" else str(row.get("name", "")), "powered": true,
			"state": "ok", "lit": {}}, dd["centre"], dd["size"], false)
	b.set_meta("net_bounds", cg["bounds"])
	return b


## The patch leads between devices in one cabinet ([[jack a, jack b]…]).
func add_patch_leads(pairs: Array) -> void:
	var i := 0
	for p in pairs:
		_cable(p[0], p[1], Color(0.15, 0.4, 0.85), "Patch_%d" % i)
		i += 1


func _world_table() -> void:
	var wood := _mat("wood", Color(0.62, 0.48, 0.32))
	_box("TableTop", Vector3(NetPlace.TABLE_W, 0.03, NetPlace.TABLE_D), Vector3(0, NetPlace.TABLE_H - 0.015, 0), wood)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_box("Leg", Vector3(0.035, NetPlace.TABLE_H - 0.03, 0.035),
				Vector3(sx * (NetPlace.TABLE_W * 0.5 - 0.03), (NetPlace.TABLE_H - 0.03) * 0.5, sz * (NetPlace.TABLE_D * 0.5 - 0.03)), wood)


func _world_mast() -> void:
	var galv := _mat("galv", Color(0.7, 0.72, 0.74), 0.7, 0.35)
	var mi := _cyl("Mast", NetPlace.MAST_R, NetPlace.MAST_H, Vector3(0, NetPlace.MAST_H * 0.5, 0), galv, self)
	mi.name = "Mast"
	# A weighted non-penetrating base and a ground clamp (bond the mast).
	_box("MastBase", NetPlace.BASE, Vector3(0, NetPlace.BASE.y * 0.5, 0), _mat("base", Color(0.25, 0.25, 0.27)))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_box("Block", Vector3(0.18, 0.06, 0.18), Vector3(sx * 0.14, NetPlace.BASE.y + 0.03, sz * 0.14),
				_mat("block", Color(0.55, 0.55, 0.53), 0.0, 0.9))
	_box("GroundClamp", Vector3(0.05, 0.03, 0.05), Vector3(0, NetPlace.BASE.y + 0.12, NetPlace.MAST_R + 0.01),
		_mat("copper", Color(0.72, 0.45, 0.2), 0.8, 0.3))
	_cyl("Cap", NetPlace.MAST_R + 0.003, 0.02, Vector3(0, NetPlace.MAST_H + 0.01, 0), _mat("cap", Color(0.1, 0.1, 0.11)), self)


func _world_cabinet(cg: Dictionary) -> void:
	var sz: Vector3 = cg["size"]
	var y0 := float(cg["box_y0"])
	var grey := _mat("cab", Color(0.82, 0.83, 0.84), 0.2, 0.5)
	_box("Post", Vector3(0.08, y0, 0.08), Vector3(0, y0 * 0.5, -sz.z * 0.25), _mat("galv", Color(0.7, 0.72, 0.74), 0.7, 0.35))
	var t := 0.012
	_box("CabBack", Vector3(sz.x, sz.y, t), Vector3(0, y0 + sz.y * 0.5, -sz.z * 0.5 + t * 0.5), grey)
	_box("CabTop", Vector3(sz.x + 0.03, t, sz.z + 0.03), Vector3(0, y0 + sz.y - t * 0.5, 0.0), grey)
	_box("CabBottom", Vector3(sz.x, t, sz.z), Vector3(0, y0 + t * 0.5, 0), grey)
	for sx in [-1.0, 1.0]:
		_box("CabSide", Vector3(t, sz.y, sz.z), Vector3(sx * (sz.x * 0.5 - t * 0.5), y0 + sz.y * 0.5, 0), grey)
		# Vent louvres on the sides.
		for k in 4:
			_box("Louvre", Vector3(0.004, 0.006, sz.z * 0.5), Vector3(sx * (sz.x * 0.5 + 0.001), y0 + sz.y * 0.75 - 0.02 * k, 0),
				_mat("louvre", Color(0.3, 0.31, 0.33)))
	# The door, swung open to the left, with its gasket and a handle.
	var door := _box("CabDoor", Vector3(t, sz.y, sz.x), Vector3.ZERO, grey)
	door.position = Vector3(-sz.x * 0.5 - t, y0 + sz.y * 0.5, sz.z * 0.5 + sz.x * 0.5)
	_box("Handle", Vector3(0.012, 0.08, 0.02), Vector3(-sz.x * 0.5 - t * 2.0, y0 + sz.y * 0.5, sz.z * 0.5 + sz.x - 0.04),
		_mat("handle", Color(0.15, 0.15, 0.16), 0.4, 0.4))
	# A DIN-rail power strip along the back wall.
	_box("CabStrip", Vector3(sz.x - 0.06, 0.03, 0.04), Vector3(0, y0 + 0.04, -sz.z * 0.5 + 0.035), _mat("strip", Color(0.92, 0.92, 0.9)))


# ---------------------------------------------------------------- queries

func jack_pos(uid: String, pid: String) -> Vector3:
	var j: Dictionary = _jacks.get(uid, {}) as Dictionary
	if j.has(pid):
		return j[pid]
	if not j.is_empty() and pid == "":
		return j.values()[0]
	return Vector3.INF


func jacks() -> Dictionary:
	return _jacks


## Every device's box together (local frame): what the studio frames.
## indoor_only leaves out the gear up the mast when there is gear on the shelf.
func gear_bounds(indoor_only: bool = false) -> AABB:
	var out := AABB()
	var first := true
	var any_in := false
	for uid in _boxes:
		if (_boxes[uid] as AABB).get_center().x < MAST_X - 0.2:
			any_in = true
	for uid in _boxes:
		var b: AABB = _boxes[uid]
		if indoor_only and any_in and b.get_center().x >= MAST_X - 0.2:
			continue
		out = b if first else out.merge(b)
		first = false
	return out


func device_box(uid: String) -> AABB:
	return _boxes.get(uid, AABB()) as AABB


## The jack nearest the ray (local frame) within PICK_R: {dev, port} or {}.
func pick_jack(origin: Vector3, dir: Vector3) -> Dictionary:
	var best := {}
	var bd := PICK_R
	for uid in _jacks:
		for pid in _jacks[uid]:
			var p: Vector3 = _jacks[uid][pid]
			var t := (p - origin).dot(dir)
			if t < 0.0:
				continue
			var dd := (origin + dir * t).distance_to(p)
			if dd < bd:
				bd = dd
				best = {"dev": str(uid), "port": str(pid)}
	return best


## The nearest device box the ray hits: uid or "".
func pick_device(origin: Vector3, dir: Vector3) -> String:
	var best := ""
	var bt := INF
	for uid in _boxes:
		var hit: Variant = (_boxes[uid] as AABB).intersects_ray(origin, dir)
		if hit is Vector3:
			var t := ((hit as Vector3) - origin).length()
			if t < bt:
				bt = t
				best = str(uid)
	return best


## Relight a device's status lights: "ok" | "warn" | "error" | "off".
func set_status(uid: String, state: String) -> void:
	if not _status_mats.has(uid):
		return
	var m: StandardMaterial3D = _status_mats[uid][0]
	var col := NetLook.led_for(_status_mats[uid][1], state)
	m.albedo_color = col
	m.emission = col
	m.emission_energy_multiplier = 0.2 if state == "off" else 2.4


func status_of(uid: String) -> Color:
	return (_status_mats[uid][0] as StandardMaterial3D).albedo_color if _status_mats.has(uid) else Color.BLACK


## Which name tags float over the gear: "all" | "selected" | "none".
func set_label_mode(mode: String) -> void:
	_label_mode = mode
	_apply_labels()


func set_selected(uid: String) -> void:
	_selected = uid
	_apply_labels()


func label_visible(uid: String) -> bool:
	return _labels.has(uid) and (_labels[uid] as Label3D).visible


func _apply_labels() -> void:
	for uid in _labels:
		(_labels[uid] as Label3D).visible = _label_mode == "all" or (_label_mode == "selected" and uid == _selected)


# ---------------------------------------------------------------- pieces

func _size(r: Dictionary) -> Vector3:
	return NetPlace.size_of(r)


func _mat(key: String, col: Color, metallic: float = 0.0, rough: float = 0.6) -> StandardMaterial3D:
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.metallic = metallic
	m.roughness = rough
	_mats[key] = m
	return m


func _cmat(col: Color, metallic: float = 0.0, rough: float = 0.55) -> StandardMaterial3D:
	return _mat("c_%s_%.2f_%.2f" % [col.to_html(false), metallic, rough], col, metallic, rough)


func _glow(key: String, col: Color, energy: float = 2.0) -> StandardMaterial3D:
	var m := _mat(key + col.to_html(false), col)
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	return m


func _glass() -> StandardMaterial3D:
	return _mat("glass", Color(0.04, 0.05, 0.07), 0.3, 0.08)


func _box(name_: String, size: Vector3, pos: Vector3, mat: Material, parent: Node3D = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = name_
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	(parent if parent != null else self).add_child(mi)
	return mi


## A box with rounded vertical edges (radius r): two crossed boxes and four
## corner cylinders.
func _rbox(name_: String, size: Vector3, r: float, pos: Vector3, mat: Material, parent: Node3D) -> Node3D:
	r = minf(r, minf(size.x, size.z) * 0.49)
	if r < 0.0015:
		return _box(name_, size, pos, mat, parent)
	var n := Node3D.new()
	n.name = name_
	n.position = pos
	parent.add_child(n)
	_box("A", Vector3(size.x - 2.0 * r, size.y, size.z), Vector3.ZERO, mat, n)
	_box("B", Vector3(size.x, size.y, size.z - 2.0 * r), Vector3.ZERO, mat, n)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_cyl("C", r, size.y, Vector3(sx * (size.x * 0.5 - r), 0, sz * (size.z * 0.5 - r)), mat, n, 10)
	return n


func _cyl(name_: String, r: float, h: float, pos: Vector3, mat: Material, parent: Node3D, sides: int = 16,
		top_r: float = -1.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = name_
	var cm := CylinderMesh.new()
	cm.top_radius = r if top_r < 0.0 else top_r
	cm.bottom_radius = r
	cm.height = h
	cm.radial_segments = sides
	cm.rings = 1
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _sphere(name_: String, r: float, pos: Vector3, mat: Material, parent: Node3D, scale_: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = name_
	var sm := SphereMesh.new()
	sm.radius = r
	sm.height = r * 2.0
	sm.radial_segments = 16
	sm.rings = 8
	mi.mesh = sm
	mi.material_override = mat
	mi.position = pos
	mi.scale = scale_
	parent.add_child(mi)
	return mi


## Printed text on a face (not a billboard), `normal` the way the face looks.
func _print(text: String, pos: Vector3, parent: Node3D, col: Color, px: float = TEXT_PX, normal: Vector3 = Vector3.BACK) -> void:
	if text == "":
		return
	var l := Label3D.new()
	l.name = "Print"
	l.text = text
	l.pixel_size = px
	l.font_size = 32
	l.outline_size = 0
	l.modulate = col
	l.double_sided = false
	l.shaded = true
	l.position = pos
	if normal == Vector3.UP:
		l.rotation_degrees = Vector3(-90, 0, 0)
	parent.add_child(l)


func _shelf_unit() -> void:
	var wood := _mat("wood", Color(0.62, 0.48, 0.32))
	for i in SHELF_YS.size():
		_box("Shelf%d" % i, Vector3(SHELF_W, SHELF_T, SHELF_D), Vector3(0, float(SHELF_YS[i]), 0), wood)
	var top := float(SHELF_YS[-1]) + 0.3
	for sx in [-1.0, 1.0]:
		_box("Side", Vector3(SHELF_T, top, SHELF_D), Vector3(sx * (SHELF_W * 0.5 + SHELF_T * 0.5), top * 0.5, 0), wood)
	_box("Back", Vector3(SHELF_W, top, 0.01), Vector3(0, top * 0.5, -SHELF_D * 0.5), _mat("back", Color(0.5, 0.4, 0.28)))
	# Power strip on the floor in front of the unit, with its outlets and switch.
	var strip := _box("PowerStrip", Vector3(0.36, 0.04, 0.06), Vector3(0, 0.02, SHELF_D * 0.5 + 0.12), _mat("strip", Color(0.92, 0.92, 0.9)))
	for k in 6:
		_box("Outlet", Vector3(0.03, 0.002, 0.03), Vector3(-0.13 + 0.045 * k, 0.021, 0), _mat("outlet", Color(0.2, 0.2, 0.21)), strip)
	_box("Switch", Vector3(0.02, 0.006, 0.018), Vector3(0.16, 0.022, 0), _glow("strip_sw", Color(1.0, 0.25, 0.15), 1.2), strip)


func _mast() -> void:
	_cyl("Mast", 0.024, MAST_H, Vector3(MAST_X, MAST_H * 0.5, 0.0), _mat("galv", Color(0.7, 0.72, 0.74), 0.7, 0.35), self, 12)


# ---------------------------------------------------------------- devices

func _device(uid: String, dv: Dictionary, centre: Vector3, sz: Vector3, on_mast: bool) -> void:
	var r: Dictionary = dv["row"]
	var look := NetLook.of(r)
	var node := Node3D.new()
	node.name = "Dev_" + uid
	node.position = centre
	add_child(node)
	var body := _cmat(look["body"], 0.05, 0.42)
	var face := _cmat(look["face"], 0.05, 0.5)
	var trim := _cmat(look["trim"], 0.1, 0.5)
	var st := StandardMaterial3D.new()
	st.emission_enabled = true
	_status_mats[uid] = [st, look]
	set_status(uid, str(dv.get("state", "ok" if bool(dv.get("powered", false)) else "off")))
	var light_body := (look["body"] as Color).get_luminance() > 0.5
	var ink := Color(0.25, 0.26, 0.28) if light_body else Color(0.75, 0.77, 0.8)
	var shape := str(look["shape"])
	match shape:
		"rack":
			_draw_rack(node, sz, look, body, face, trim, st, ink)
		"cube":
			_rbox("Body", sz, minf(sz.x, sz.z) * 0.18, Vector3.ZERO, body, node)
			if bool(look.get("screen", false)):
				var sw := minf(sz.x * 0.5, 0.05)
				var scr_y := sz.y * 0.5 - minf(sz.y * 0.3, 0.025)
				_box("Screen", Vector3(sw, minf(sz.y * 0.35, 0.03), 0.002), Vector3(0, scr_y, sz.z * 0.5 + 0.001), _glass(), node)
				_box("ScreenBar", Vector3(sw * 0.6, 0.003, 0.001), Vector3(0, scr_y, sz.z * 0.5 + 0.0025), st, node)
			_box("LedStrip", Vector3(sz.x * 0.4, 0.002, 0.002), Vector3(0, -sz.y * 0.5 + 0.004, sz.z * 0.5 + 0.0012), st, node)
		"puck":
			_draw_puck(node, sz, look, body, trim, st)
		"tall_puck":
			var rr := minf(sz.x, sz.z) * 0.5
			_cyl("Body", rr, sz.y - rr, Vector3(0, -rr * 0.5, 0), body, node, 18)
			_sphere("Dome", rr, Vector3(0, sz.y * 0.5 - rr, 0), body, node)
			_cyl("Foot", rr * 0.85, 0.008, Vector3(0, -sz.y * 0.5 + 0.004, 0), trim, node, 18)
			_torus(node, rr * 0.55, rr * 0.75, Vector3(0, sz.y * 0.5 - rr * 0.35, 0), st, Vector3.ZERO)
			_box("LedDot", Vector3(0.006, 0.006, 0.002), Vector3(0, sz.y * 0.25, rr + 0.0005), st, node)
		"dish":
			_draw_dish(node, sz, look, body, trim, st)
		"panel":
			_rbox("Body", sz, minf(sz.x, sz.z) * 0.3, Vector3.ZERO, body, node)
			_box("Radome", Vector3(sz.x * 0.82, sz.y * 0.8, 0.003), Vector3(0, sz.y * 0.05, sz.z * 0.5 + 0.0015), face, node)
			for k in 4:
				_box("SigLed", Vector3(0.004, 0.003, 0.002), Vector3(-0.009 + 0.006 * k, -sz.y * 0.32, sz.z * 0.5 + 0.0035),
					st if k < 3 else _mat("led_off", NetLook.LED_OFF), node)
			_print(str(look["text"]), Vector3(0, -sz.y * 0.4, sz.z * 0.5 + 0.0035), node, ink, TEXT_PX * 0.8)
		"sector":
			_rbox("Body", sz, minf(sz.x, sz.z) * 0.25, Vector3.ZERO, body, node)
			_box("Radome", Vector3(sz.x * 0.9, sz.y * 0.92, 0.004), Vector3(0, 0, sz.z * 0.5 + 0.002), face, node)
			for sy in [-1.0, 1.0]:
				_box("Bracket", Vector3(sz.x * 0.5, 0.02, sz.z * 0.9), Vector3(0, sy * sz.y * 0.4, -sz.z * 0.5), trim, node)
			_box("Led", Vector3(0.005, 0.005, 0.002), Vector3(sz.x * 0.3, -sz.y * 0.45, sz.z * 0.5 + 0.004), st, node)
		"starlink", "starlink_mini":
			_draw_starlink(node, sz, shape, body, face, trim, st)
		"modem":
			_rbox("Body", sz, minf(sz.x, sz.z) * 0.12, Vector3.ZERO, body, node)
			_front_face(node, sz, face)
			var na := int(look.get("antennas", 2))
			for k in na:
				var ax := (-0.5 + (float(k) + 0.5) / float(na)) * sz.x * 0.8
				var hinge := Vector3(ax, sz.y * 0.5, -sz.z * 0.5 + 0.008)
				_sphere("Hinge", 0.006, hinge, trim, node)
				var piv := Node3D.new()
				piv.name = "AntennaPivot"
				piv.position = hinge
				piv.rotation_degrees = Vector3(-8, 0, 12.0 if ax < 0.0 else -12.0)
				node.add_child(piv)
				_cyl("Antenna", 0.0055, 0.15, Vector3(0, 0.075, 0), trim, piv, 10, 0.004)
			_led_row(node, sz, st, 4)
		"brick":
			_rbox("Body", sz, 0.006, Vector3.ZERO, _cmat(Color(0.1, 0.1, 0.11), 0.0, 0.7), node)
			_box("Led", Vector3(0.004, 0.004, 0.002), Vector3(sz.x * 0.35, sz.y * 0.3, sz.z * 0.5 + 0.001), st, node)
			_print(str(look["text"]), Vector3(0, sz.y * 0.5 + 0.0006, 0), node, Color(0.6, 0.62, 0.65), TEXT_PX * 0.8, Vector3.UP)
		"sbc":
			_box("Base", Vector3(sz.x, sz.y * 0.6, sz.z), Vector3(0, -sz.y * 0.2, 0), body, node)
			_box("Lid", Vector3(sz.x, sz.y * 0.4, sz.z), Vector3(0, sz.y * 0.3, 0), _cmat(Color(0.94, 0.94, 0.93)), node)
			_box("Led", Vector3(0.003, 0.003, 0.002), Vector3(-sz.x * 0.4, -sz.y * 0.1, sz.z * 0.5 + 0.001), st, node)
			_box("Usb", Vector3(0.014, 0.008, 0.003), Vector3(sz.x * 0.25, -sz.y * 0.25, sz.z * 0.5 + 0.001), _mat("usb", Color(0.6, 0.62, 0.65), 0.8, 0.3), node)
		"minipc":
			_rbox("Body", sz, minf(sz.x, sz.z) * 0.12, Vector3.ZERO, body, node)
			_box("TopPlate", Vector3(sz.x * 0.86, 0.002, sz.z * 0.86), Vector3(0, sz.y * 0.5 + 0.0008, 0), face, node)
			_cyl("Power", 0.005, 0.003, Vector3(sz.x * 0.36, sz.y * 0.5 + 0.0015, sz.z * 0.36), st, node, 12)
			for k in 2:
				_box("Usb", Vector3(0.013, 0.005, 0.002), Vector3(-sz.x * 0.25 + k * 0.02, 0.0, sz.z * 0.5 + 0.001), _mat("usb_hole", Color(0.05, 0.05, 0.06)), node)
			_print(str(look["text"]), Vector3(0, sz.y * 0.5 + 0.0025, -sz.z * 0.1), node, ink, TEXT_PX * 0.9, Vector3.UP)
		"nas":
			_rbox("Body", sz, 0.008, Vector3.ZERO, body, node)
			var bays := maxi(1, int(look.get("bays", 2)))
			for k in bays:
				var bx := (-0.5 + (float(k) + 0.5) / float(bays)) * sz.x * 0.82
				_box("Bay", Vector3(sz.x * 0.82 / float(bays) - 0.006, sz.y * 0.7, 0.003), Vector3(bx, -sz.y * 0.05, sz.z * 0.5 + 0.0015), face, node)
				_box("BayLed", Vector3(0.004, 0.004, 0.002), Vector3(bx, sz.y * 0.34, sz.z * 0.5 + 0.003), st, node)
			_cyl("Power", 0.005, 0.003, Vector3(0, -sz.y * 0.44, sz.z * 0.5 + 0.0015), st, node, 12).rotation_degrees = Vector3(90, 0, 0)
		"tower":
			_box("Body", sz, Vector3.ZERO, body, node)
			_box("Bezel", Vector3(sz.x * 0.9, sz.y * 0.94, 0.006), Vector3(0, 0, sz.z * 0.5 + 0.003), face, node)
			for k in 10:
				_box("Mesh", Vector3(sz.x * 0.7, 0.003, 0.002), Vector3(0, -sz.y * 0.1 - 0.018 * k, sz.z * 0.5 + 0.0065), _mat("vent", Color(0.04, 0.04, 0.05)), node)
			_cyl("Power", 0.008, 0.004, Vector3(0, sz.y * 0.4, sz.z * 0.5 + 0.007), st, node, 14).rotation_degrees = Vector3(90, 0, 0)
		"laptop":
			_draw_laptop(node, sz, body, face, st)
		"tablet":
			_rbox("Body", sz, minf(sz.x, sz.z) * 0.08, Vector3.ZERO, body, node)
			_box("Screen", Vector3(sz.x * 0.9, 0.001, sz.z * 0.88), Vector3(0, sz.y * 0.5 + 0.0005, 0), _glow("tablet_scr", Color(0.06, 0.11, 0.2), 0.3), node)
		"board":
			_draw_board(node, sz, look, st)
		"camera":
			_draw_bullet(node, sz, body, trim, st)
		"cam_cube":
			_rbox("Body", sz, sz.x * 0.2, Vector3.ZERO, body, node)
			_cyl("Lens", sz.x * 0.22, 0.004, Vector3(0, sz.y * 0.08, sz.z * 0.5 + 0.002), _glass(), node, 18).rotation_degrees = Vector3(90, 0, 0)
			_box("Led", Vector3(0.003, 0.003, 0.002), Vector3(0, -sz.y * 0.3, sz.z * 0.5 + 0.001), st, node)
		"ont":
			_rbox("Body", sz, 0.01, Vector3.ZERO, body, node)
			_front_face(node, sz, face)
			_box("Fiber", Vector3(0.008, 0.008, 0.012), Vector3(-sz.x * 0.38, -sz.y * 0.1, sz.z * 0.5 + 0.006), _mat("sc_green", Color(0.1, 0.65, 0.3)), node)
			_led_row(node, sz, st, 3)
		"flex":
			_rbox("Body", sz, 0.008, Vector3.ZERO, body, node)
			_box("Lip", Vector3(sz.x + 0.004, 0.006, sz.z * 0.25), Vector3(0, sz.y * 0.5, sz.z * 0.45), body, node)
			_front_face(node, sz, face)
			_box("Led", Vector3(0.004, 0.004, 0.002), Vector3(sz.x * 0.4, sz.y * 0.25, sz.z * 0.5 + 0.0025), st, node)
		_:
			# desk: a switch / router / gateway on a desk.
			_rbox("Body", sz, minf(0.008, sz.y * 0.4), Vector3.ZERO, body, node)
			_front_face(node, sz, face)
			_box("Led", Vector3(0.004, 0.004, 0.002), Vector3(-sz.x * 0.5 + 0.012, sz.y * 0.5 - 0.008, sz.z * 0.5 + 0.0025), st, node)
			_print(str(look["text"]), Vector3(-sz.x * 0.25, sz.y * 0.5 + 0.0006, sz.z * 0.3), node, ink, TEXT_PX, Vector3.UP)
	if bool(look.get("vents", false)) and shape in ["desk", "rack", "flex"]:
		var nv := clampi(int(sz.x / 0.012), 3, 14)
		for k in nv:
			var vx := (-0.5 + (float(k) + 0.5) / float(nv)) * sz.x * 0.55 + sz.x * 0.18
			_box("Vent", Vector3(0.0035, 0.0008, sz.z * 0.35), Vector3(vx, sz.y * 0.5 + 0.0004, -sz.z * 0.1), _mat("vent", Color(0.04, 0.04, 0.05)), node)
	if on_mast and shape in MAST_SHAPES:
		_clamp(node, sz, trim)
	# Jacks: the positions NetPlace gives the world's conduit ports.
	var jacks := NetPlace.jacks_at(r, centre)
	var lit: Dictionary = dv.get("lit", {}) as Dictionary
	for p in r.get("ports", []) as Array:
		var pp := p as Dictionary
		var pid := str(pp["id"])
		if not jacks.has(pid):
			continue
		var at: Vector3 = (jacks[pid] as Vector3) - centre
		_jack(node, at, pp, lit.has(pid))
	if (r.get("ports", []) as Array).is_empty():
		jacks["wifi"] = centre + Vector3(0, 0, sz.z * 0.5)
	_jacks[uid] = jacks
	_boxes[uid] = AABB(centre - sz * 0.5, sz)
	var lbl := Label3D.new()
	lbl.name = "Label"
	lbl.text = str(dv.get("label", ""))
	lbl.font_size = 22
	lbl.pixel_size = 0.0014
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.no_depth_test = true
	lbl.modulate = Color(1, 1, 1, 0.95)
	lbl.outline_size = 8
	lbl.position = Vector3(0, sz.y * 0.5 + 0.035, 0)
	node.add_child(lbl)
	_labels[uid] = lbl


func _front_face(node: Node3D, sz: Vector3, face: Material) -> void:
	_box("Face", Vector3(sz.x * 0.97, sz.y * 0.8, 0.002), Vector3(0, 0, sz.z * 0.5 + 0.001), face, node)


func _led_row(node: Node3D, sz: Vector3, st: Material, n: int) -> void:
	for k in n:
		_box("Led", Vector3(0.004, 0.0025, 0.002), Vector3(-sz.x * 0.4 + 0.009 * k, sz.y * 0.25, sz.z * 0.5 + 0.0025),
			st if k < n - 1 else _glow("led_amber", NetLook.LED_AMBER, 1.6), node)


## One port: an RJ45 jack (housing, latch slot, two link lights) or an SFP cage.
func _jack(node: Node3D, at: Vector3, pp: Dictionary, lit: bool) -> void:
	var pid := str(pp["id"])
	if str(pp.get("kind", "rj45")) == "sfp":
		_box("Jack_" + pid, Vector3(0.0135, 0.009, 0.006), at - Vector3(0, 0, 0.002), _mat("sfp", Color(0.72, 0.74, 0.76), 0.8, 0.3), node)
		_box("SfpHole", Vector3(0.011, 0.006, 0.001), at + Vector3(0, 0, 0.0012), _mat("hole", Color(0.02, 0.02, 0.025)), node)
	else:
		_box("Jack_" + pid, JACK, at - Vector3(0, 0, JACK.z * 0.5 - 0.001), _mat("jack", Color(0.07, 0.07, 0.08)), node)
		_box("Hole", Vector3(JACK.x * 0.75, JACK.y * 0.55, 0.0008), at + Vector3(0, -0.0008, 0.0012), _mat("hole", Color(0.02, 0.02, 0.025)), node)
		var on := _glow("link_on", Color(0.3, 1.0, 0.4), 2.0)
		var act := _glow("link_act", NetLook.LED_AMBER, 1.6)
		var off := _mat("link_off", Color(0.2, 0.22, 0.2))
		_box("Link", Vector3(0.0022, 0.0016, 0.0008), at + Vector3(-0.0035, JACK.y * 0.32, 0.0012), on if lit else off, node)
		_box("Act", Vector3(0.0022, 0.0016, 0.0008), at + Vector3(0.0035, JACK.y * 0.32, 0.0012), act if lit else off, node)
	if pp.has("poe_out"):
		_box("PoeMark_" + pid, Vector3(0.011, 0.0012, 0.0006), at + Vector3(0, -JACK.y * 0.62, 0.0012), _mat("poe_mark", Color(0.95, 0.72, 0.15)), node)


func _torus(node: Node3D, inner: float, outer: float, pos: Vector3, mat: Material, rot: Vector3) -> void:
	var mi := MeshInstance3D.new()
	mi.name = "Ring"
	var tm := TorusMesh.new()
	tm.inner_radius = inner
	tm.outer_radius = outer
	tm.rings = 24
	tm.ring_segments = 6
	mi.mesh = tm
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot
	mi.scale = Vector3(1.0, 0.25, 1.0)
	node.add_child(mi)


func _draw_rack(node: Node3D, sz: Vector3, look: Dictionary, body: Material, face: Material, trim: Material, st: Material, ink: Color) -> void:
	var inner := Vector3(sz.x - 0.02, sz.y, sz.z)
	_box("Body", inner, Vector3.ZERO, body, node)
	_box("Face", Vector3(inner.x, sz.y * 0.92, 0.003), Vector3(0, 0, sz.z * 0.5 + 0.0015), face, node)
	for sx in [-1.0, 1.0]:
		_box("Ear", Vector3(0.012, sz.y, 0.003), Vector3(sx * (sz.x * 0.5 - 0.006), 0, sz.z * 0.5 + 0.0015), trim, node)
		_cyl("Screw", 0.003, 0.002, Vector3(sx * (sz.x * 0.5 - 0.006), 0, sz.z * 0.5 + 0.004), _mat("screw", Color(0.75, 0.76, 0.78), 0.9, 0.3), node, 8).rotation_degrees = Vector3(90, 0, 0)
	var x := -inner.x * 0.5 + 0.02
	if bool(look.get("screen", false)):
		_box("Screen", Vector3(0.05, sz.y * 0.55, 0.002), Vector3(x + 0.025, 0, sz.z * 0.5 + 0.004), _glass(), node)
		_box("ScreenBar", Vector3(0.03, 0.003, 0.001), Vector3(x + 0.025, 0, sz.z * 0.5 + 0.0055), st, node)
		x += 0.06
	_box("Led", Vector3(0.004, 0.004, 0.002), Vector3(x, sz.y * 0.25, sz.z * 0.5 + 0.004), st, node)
	_print(str(look["text"]), Vector3(x + 0.03, sz.y * 0.28, sz.z * 0.5 + 0.0035), node, ink, TEXT_PX * 0.8)
	var bays := int(look.get("bays", 0))
	for k in bays:
		var bx := inner.x * 0.5 - 0.06 - k * 0.11
		_box("Bay", Vector3(0.1, sz.y * 0.7, 0.003), Vector3(bx, 0, sz.z * 0.5 + 0.004), _cmat((look["face"] as Color).darkened(0.25)), node)
		_box("BayLed", Vector3(0.003, 0.003, 0.002), Vector3(bx + 0.042, sz.y * 0.2, sz.z * 0.5 + 0.0058), st, node)


func _draw_puck(node: Node3D, sz: Vector3, look: Dictionary, body: Material, trim: Material, st: Material) -> void:
	var rr := maxf(sz.x, sz.z) * 0.5
	_cyl("Body", rr * 0.96, sz.y * 0.75, Vector3(0, -sz.y * 0.125, 0), body, node, 28, rr)
	_sphere("Dome", rr, Vector3(0, sz.y * 0.25, 0), body, node, Vector3(1.0, sz.y * 0.25 / rr, 1.0))
	_cyl("Plate", rr * 0.7, 0.004, Vector3(0, -sz.y * 0.5 - 0.002, 0), trim, node, 20)
	if bool(look.get("led_ring", false)):
		_torus(node, rr * 0.22, rr * 0.3, Vector3(0, sz.y * 0.5 + 0.0005, 0), st, Vector3.ZERO)
	else:
		_sphere("Led", 0.004, Vector3(0, sz.y * 0.5, 0), st, node)


func _draw_dish(node: Node3D, sz: Vector3, look: Dictionary, body: Material, trim: Material, st: Material) -> void:
	# The radio sits at the focus in the middle of the reflector, which opens
	# toward +Z; the bowl's back reaches the clamp.
	var dia := float(look.get("dish_mm", 400.0)) / 1000.0
	var depth := dia * 0.16
	var dm := _cmat((look["body"] as Color).darkened(0.04), 0.1, 0.35)
	dm.cull_mode = BaseMaterial3D.CULL_DISABLED
	var dish := MeshInstance3D.new()
	dish.name = "Reflector"
	var sm := SphereMesh.new()
	sm.radius = dia * 0.5
	sm.height = depth * 2.0
	sm.is_hemisphere = true
	sm.radial_segments = 32
	sm.rings = 8
	dish.mesh = sm
	dish.material_override = dm
	dish.rotation_degrees = Vector3(-90, 0, 0)
	dish.position = Vector3(0, 0, -sz.z * 0.5)
	node.add_child(dish)
	_torus(node, dia * 0.5 - 0.006, dia * 0.5, Vector3(0, 0, depth - sz.z * 0.5), trim, Vector3(90, 0, 0))
	_rbox("Radio", sz, minf(sz.x, sz.z) * 0.2, Vector3(0, 0, depth - sz.z * 0.5 + sz.z * 0.4), body, node)
	_box("Led", Vector3(0.005, 0.005, 0.002), Vector3(sz.x * 0.3, sz.y * 0.3, depth + sz.z * 0.4 + 0.001), st, node)


func _draw_starlink(node: Node3D, sz: Vector3, shape: String, body: Material, face: Material, trim: Material, st: Material) -> void:
	var plate := Node3D.new()
	plate.name = "Plate"
	plate.rotation_degrees = Vector3(-28 if shape == "starlink" else -35, 0, 0)
	plate.position = Vector3(0, sz.z * 0.2, 0)
	node.add_child(plate)
	_rbox("Dish", Vector3(sz.x, sz.y * 0.6, sz.z), minf(sz.x, sz.z) * 0.08, Vector3.ZERO, body, plate)
	_box("Face", Vector3(sz.x * 0.94, 0.002, sz.z * 0.92), Vector3(0, sz.y * 0.3 + 0.001, 0), face, plate)
	_cyl("Stand", 0.018, sz.z * 0.45, Vector3(0, -sz.z * 0.05, -0.04), trim, node, 12).rotation_degrees = Vector3(20, 0, 0)
	_box("Led", Vector3(0.005, 0.005, 0.002), Vector3(sz.x * 0.4, -sz.y * 0.2, sz.z * 0.45), st, node)


func _draw_laptop(node: Node3D, sz: Vector3, body: Material, face: Material, st: Material) -> void:
	var bh := maxf(sz.y * 0.6, 0.012)
	_rbox("Base", Vector3(sz.x, bh, sz.z), 0.008, Vector3(0, -sz.y * 0.5 + bh * 0.5, 0), body, node)
	_box("Keys", Vector3(sz.x * 0.86, 0.001, sz.z * 0.42), Vector3(0, -sz.y * 0.5 + bh + 0.0005, -sz.z * 0.12), _mat("keys", Color(0.12, 0.12, 0.13)), node)
	_box("Pad", Vector3(sz.x * 0.3, 0.001, sz.z * 0.22), Vector3(0, -sz.y * 0.5 + bh + 0.0005, sz.z * 0.28), face, node)
	var lid := Node3D.new()
	lid.name = "Lid"
	lid.position = Vector3(0, -sz.y * 0.5 + bh, -sz.z * 0.5)
	lid.rotation_degrees = Vector3(-15, 0, 0)
	node.add_child(lid)
	_box("Back", Vector3(sz.x, sz.z, 0.006), Vector3(0, sz.z * 0.5, -0.003), body, lid)
	_box("Display", Vector3(sz.x * 0.92, sz.z * 0.88, 0.001), Vector3(0, sz.z * 0.5, 0.0006), _glow("display", Color(0.07, 0.13, 0.24), 0.35), lid)
	_box("Led", Vector3(0.003, 0.003, 0.002), Vector3(sz.x * 0.45, -sz.y * 0.5 + bh * 0.5, sz.z * 0.5 + 0.001), st, node)


func _draw_board(node: Node3D, sz: Vector3, look: Dictionary, st: Material) -> void:
	var pcb := _cmat(look["body"], 0.0, 0.6)
	_box("Pcb", Vector3(sz.x, 0.0016, sz.z), Vector3(0, -sz.y * 0.5 + 0.0008, 0), pcb, node)
	_box("Module", Vector3(sz.x * 0.32, 0.003, sz.z * 0.7), Vector3(-sz.x * 0.2, -sz.y * 0.5 + 0.003, 0), _mat("can", Color(0.78, 0.79, 0.8), 0.9, 0.25), node)
	_box("Antenna", Vector3(sz.x * 0.1, 0.0005, sz.z * 0.7), Vector3(-sz.x * 0.42, -sz.y * 0.5 + 0.0018, 0), _mat("trace", Color(0.75, 0.6, 0.2), 0.8, 0.3), node)
	_box("Chip", Vector3(0.006, 0.0015, 0.006), Vector3(sz.x * 0.05, -sz.y * 0.5 + 0.0024, sz.z * 0.15), _mat("chip", Color(0.06, 0.06, 0.07)), node)
	_box("UsbC", Vector3(0.009, 0.0032, 0.007), Vector3(sz.x * 0.45, -sz.y * 0.5 + 0.0032, 0), _mat("usb", Color(0.6, 0.62, 0.65), 0.8, 0.3), node)
	_box("Led", Vector3(0.0018, 0.0012, 0.0018), Vector3(sz.x * 0.2, -sz.y * 0.5 + 0.0022, -sz.z * 0.3), st, node)
	for k in 8:
		_box("Pin", Vector3(0.0012, 0.004, 0.0012), Vector3(-sz.x * 0.4 + k * sz.x * 0.11, -sz.y * 0.5 - 0.002, sz.z * 0.45), _mat("pin", Color(0.8, 0.7, 0.3), 0.9, 0.3), node)


func _draw_bullet(node: Node3D, sz: Vector3, body: Material, trim: Material, st: Material) -> void:
	var rr := minf(sz.x, sz.y) * 0.5
	var barrel := _cyl("Barrel", rr, sz.z * 0.85, Vector3(0, 0, sz.z * 0.05), body, node, 20)
	barrel.rotation_degrees = Vector3(90, 0, 0)
	var hood := _box("Hood", Vector3(rr * 2.1, 0.004, sz.z * 0.95), Vector3(0, rr + 0.002, sz.z * 0.08), body, node)
	hood.name = "Hood"
	_cyl("Bezel", rr * 0.9, 0.006, Vector3(0, 0, sz.z * 0.475), trim, node, 20).rotation_degrees = Vector3(90, 0, 0)
	_cyl("Lens", rr * 0.45, 0.004, Vector3(0, 0.0, sz.z * 0.48), _glass(), node, 18).rotation_degrees = Vector3(90, 0, 0)
	for k in 4:
		var a := TAU * float(k) / 4.0 + 0.4
		_box("Ir", Vector3(0.004, 0.004, 0.002), Vector3(cos(a) * rr * 0.68, sin(a) * rr * 0.68, sz.z * 0.481), _glow("ir", Color(0.5, 0.08, 0.08), 0.6), node)
	_box("Led", Vector3(0.003, 0.003, 0.002), Vector3(0, -rr * 0.75, sz.z * 0.482), st, node)
	_box("Arm", Vector3(0.02, rr, 0.02), Vector3(0, -rr * 1.2, -sz.z * 0.1), body, node)


## A U-clamp and bracket from the back of a mast-mounted device to the pole.
func _clamp(node: Node3D, sz: Vector3, trim: Material) -> void:
	var back := -sz.z * 0.5
	var mast_z := -node.position.z
	if node.position.x != 0.0 and absf(node.position.x - MAST_X) < 0.01:
		mast_z = -node.position.z
	var reach := maxf(back - mast_z, 0.01)
	_box("Bracket", Vector3(0.03, 0.04, reach), Vector3(0, 0, back - reach * 0.5), trim, node)
	_torus(node, 0.024, 0.03, Vector3(0, 0, mast_z), trim, Vector3.ZERO)


## A patch cable: out of each jack along +Z, sagging between, with a boot at
## each plug.
func _cable(a: Vector3, b: Vector3, col: Color, name_: String) -> void:
	var out := 0.05
	var sag := clampf(a.distance_to(b) * 0.35, 0.04, 0.4)
	var p0 := a
	var p1 := a + Vector3(0, -sag * 0.3, out)
	var p2 := b + Vector3(0, -sag * 0.3, out)
	var p3 := b
	var low := minf(a.y, b.y) - sag
	p1.y = minf(p1.y, low + sag * 0.2)
	p2.y = minf(p2.y, low + sag * 0.2)
	var pts: Array = []
	for i in 25:
		var t := float(i) / 24.0
		var u := 1.0 - t
		pts.append(p0 * u * u * u + p1 * 3.0 * u * u * t + p2 * 3.0 * u * t * t + p3 * t * t * t)
	_tube(pts, CABLE_R, _mat("cable" + col.to_html(false), col, 0.0, 0.45), name_)
	var boot := _mat("boot" + col.to_html(false), col.lightened(0.25), 0.0, 0.3)
	for e in [a, b]:
		var bm := _box(name_ + "_Boot", Vector3(0.0105, 0.0085, 0.014), (e as Vector3) + Vector3(0, 0, 0.008), boot)
		bm.set_meta("skip_prop_collision", true)


func _tube(pts: Array, r: float, mat: Material, name_: String) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sides := 6
	var rings: Array = []
	for i in pts.size():
		var p: Vector3 = pts[i]
		var t: Vector3 = ((pts[mini(i + 1, pts.size() - 1)] as Vector3) - (pts[maxi(i - 1, 0)] as Vector3)).normalized()
		var n := t.cross(Vector3.UP)
		if n.length() < 0.01:
			n = t.cross(Vector3.RIGHT)
		n = n.normalized()
		var bn := t.cross(n).normalized()
		var ring: Array = []
		for k in sides:
			var ang := TAU * float(k) / float(sides)
			var dir := n * cos(ang) + bn * sin(ang)
			ring.append([p + dir * r, dir])
		rings.append(ring)
	for i in rings.size() - 1:
		for k in sides:
			var k2 := (k + 1) % sides
			var a: Array = rings[i][k]
			var b: Array = rings[i][k2]
			var c: Array = rings[i + 1][k]
			var dd: Array = rings[i + 1][k2]
			for v in [a, c, b, b, c, dd]:
				st.set_normal(v[1])
				st.add_vertex(v[0])

	var mi := MeshInstance3D.new()
	mi.name = name_
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.set_meta("skip_prop_collision", true)
	mat.set("cull_mode", BaseMaterial3D.CULL_DISABLED)
	add_child(mi)


func _radio_line(a: String, b: String, kind: String) -> void:
	if not _boxes.has(a) or not _boxes.has(b):
		return
	var pa := (_boxes[a] as AABB).get_center()
	var pb := (_boxes[b] as AABB).get_center()
	var n := int(clampf(pa.distance_to(pb) / 0.06, 2.0, 60.0))
	var col := Color(0.5, 0.75, 1.0) if kind == "wifi" else Color(0.95, 0.6, 1.0)
	for i in n:
		if i % 2 == 1:
			continue
		var t0 := float(i) / float(n)
		var t1 := float(i + 1) / float(n)
		_tube([pa.lerp(pb, t0), pa.lerp(pb, t1)], 0.0015, _glow("radio", col), "Radio_%s_%s_%d" % [a, b, i])


func _power(devs: Dictionary, spec: Dictionary) -> void:
	var strip := Vector3(0, 0.04, SHELF_D * 0.5 + 0.12)
	var i := 0
	for dv in spec.get("devices", []) as Array:
		var uid := str((dv as Dictionary)["uid"])
		if not devs.has(uid) or not _boxes.has(uid):
			continue
		var pw: Dictionary = devs[uid]["power"]
		var via := str(pw.get("via", ""))
		if via == "poe" or via == "none" or not bool(pw.get("ok", false)):
			continue
		var box: AABB = _boxes[uid]
		var back := Vector3(box.get_center().x, box.position.y + 0.01, box.position.z - 0.005)
		var brick := Vector3(back.x, 0.04, -SHELF_D * 0.5 + 0.06)
		if str(pw.get("adapter", "")) != "gen_psu_internal":
			var bk := _rbox("Brick_" + uid, Vector3(0.07, 0.035, 0.045), 0.006, brick, _mat("brick", Color(0.1, 0.1, 0.11)), self)
			_box("BrickLed", Vector3(0.004, 0.004, 0.002), Vector3(0.025, 0.012, 0.0235), _glow("brick_led", Color(0.3, 0.6, 1.0), 1.5), bk)
		var socket := strip + Vector3(-0.13 + 0.045 * float(i % 6), 0.01, 0)
		i += 1
		_tube([back, Vector3(back.x, brick.y + 0.02, back.z), brick + Vector3(0, 0.02, 0), socket], 0.0022,
			_mat("cord", Color(0.06, 0.06, 0.07)), "Cord_" + uid)
