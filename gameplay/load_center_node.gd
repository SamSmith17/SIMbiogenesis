class_name LoadCenterNode
extends Node3D

## A house's panel in 3D (F-061 P2a): the box with its bars and breakers, the dead front,
## a door that opens, and breaker handles that switch the circuit's breaker on the graph.
##
## HouseInteriorBuilder.attach adds one per panel fixture under the house's "Interior"
## node (`attach_all`). It speaks VehicleWalkIn's duck-typed door API (group
## "vehicle_walk_in": door_at / prompt_for / toggle, plus door_dist so the crosshair takes
## the nearest of a panel and a garage door). Index 0 is the door; with the door open,
## 1..N are the breakers in LoadCenter order.
##
## Handles follow the graph's breakers (closed / open / tripped), refreshed when the model
## changes, never per frame. Only the door's swing runs _process. The detailed mesh is
## drawn to DETAIL_M; past that a plain box stands in.

const GROUP := "vehicle_walk_in"
const DETAIL_M := 12.0
const REACH_M := 2.6
const OPEN_S := 0.6
const CARD_IDX := 100000            ## door_at's answer for the directory card on the open door
const DIRECTORY_EDITOR_PATH := "res://scenes/ui/house/house_directory_editor.gd"

var panel_id := ""
var _lc: Dictionary = {}
var _circuits: Array = []
var _prop_id := ""
var _door: Node3D = null
var _handles: Array = []          ## [{b, node}] in LoadCenter breaker order
var _want_open := false
var _t := 0.0
var _last_dist := INF
var _model: Object = null
var _refresh_queued := false
var _inside := false
var _detail: MeshInstance3D = null

static var _mats: Dictionary = {}
static var _wear: NoiseTexture2D = null
static var _fill_night := -1.0

## The house's own self-light (house_surface.gdshader: 16 % of a surface's colour by day,
## 30 % of that at night), so the panel sits in its wall's light. Painted steel and the
## card only: the rest are vertex-coloured, and emission cannot follow a vertex colour.
const FILL_DAY := 0.16
const FILL_KINDS := {"door": LoadCenterParts.COL_STEEL, "deadfront": LoadCenterParts.COL_STEEL,
	"filler": LoadCenterParts.COL_FILLER, "tub": LoadCenterParts.COL_TUB, "card": LoadCenterParts.COL_CARD}


## Adds a LoadCenterNode for every panel of the house under `inner` (the "Interior" node).
static func attach_all(inner: Node3D, spec: Dictionary) -> void:
	var plan_v: Variant = spec.get("plan")
	if inner == null or not (plan_v is Dictionary):
		return
	var doc := HouseDoc.normalize((plan_v as Dictionary).duplicate(true))
	for e: Dictionary in HouseFixtures.of_kind(doc, "panel"):
		var fx: Dictionary = e["fx"]
		var ps := HouseFixtures.pose(doc, int(e["storey"]), fx)
		if ps.is_empty():
			continue
		var lc := LoadCenter.of(fx)
		if LoadCenter.read_only(lc):
			continue
		var n := LoadCenterNode.new()
		n.name = "LoadCenter_%s" % str(fx["id"])
		n.panel_id = str(fx["id"])
		n._lc = lc
		n._circuits = (fx.get("circuits", []) as Array).duplicate(true)
		var fr := LoadCenter.frame_of(lc, ps)
		n.transform = Transform3D(Basis(fr["right"], fr["up"], fr["out"]), fr["o"])
		n.set_meta("storey", int(e["storey"]))
		n.set_meta("wall_item", true)
		var plan_s := HouseDoc.storey(doc, int(e["storey"]))
		var wid := str(fx.get("wall", ""))
		if wid != "" and (plan_s.get("walls", {}) as Dictionary).has(wid):
			var info := HouseCut.wall_info(plan_s, wid, HousePlan.outer_walls(plan_s), HousePlan.outer_poly(plan_s))
			n.set_meta("cut_kind", int(info["kind"]))
			n.set_meta("cut_n", info["n"] as Vector2)
		n.set_meta("skip_prop_collision", true)
		inner.add_child(n)


## True when the panels of a plan are drawn by LoadCenterNode (HouseFixtures.emit then
## leaves their plain box out of the cached mesh).
static func draws_panel(fx: Dictionary) -> bool:
	return not LoadCenter.read_only(LoadCenter.of(fx))


func _ready() -> void:
	add_to_group(GROUP)
	_prop_id = _find_prop_id()
	_build()
	set_process(false)
	_bind_model.call_deferred()
	var tm := Timer.new()
	tm.name = "FillTimer"
	tm.wait_time = 1.0
	tm.autostart = true
	tm.timeout.connect(_update_fill)
	add_child(tm)
	_update_fill()


func _update_fill() -> void:
	var main := _main()
	var night := 0.0
	if main != null:
		var v: Variant = main.get("_npc_night_pushed")
		if v != null:
			night = clampf(float(v), 0.0, 1.0)
	set_fill_night(night)


## The self-light for `night` 0 (day) .. 1 (night), on every panel's shared materials.
static func set_fill_night(night: float) -> void:
	if absf(night - _fill_night) < 0.01:
		return
	_fill_night = night
	var k := FILL_DAY * lerpf(1.0, 0.3, night)
	for kind: String in FILL_KINDS:
		var m := _mat(kind)
		var c: Color = FILL_KINDS[kind]
		m.emission_enabled = true
		m.emission = c.srgb_to_linear() * k


func _exit_tree() -> void:
	if _model != null and is_instance_valid(_model) and _model.is_connected("changed", _on_model_changed):
		_model.disconnect("changed", _on_model_changed)


func _find_prop_id() -> String:
	var n: Node = get_parent()
	while n != null:
		var v: Variant = n.get("prop_id")
		if v != null and str(v) != "":
			return str(v)
		n = n.get_parent()
	return ""


## Light wear on painted steel: a soft, low-contrast mottle (multiplies the paint) and
## the same pattern breaking up the shine. One texture for every panel.
static func _wear_tex() -> NoiseTexture2D:
	if _wear != null:
		return _wear
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.035
	n.fractal_octaves = 4
	var g := Gradient.new()
	g.set_color(0, Color(0.86, 0.86, 0.85))
	g.set_color(1, Color(1.0, 1.0, 1.0))
	var t := NoiseTexture2D.new()
	t.width = 256
	t.height = 256
	t.seamless = true
	t.noise = n
	t.color_ramp = g
	_wear = t
	return t


static var _glow: StandardMaterial3D = null


static func _glow_mat() -> StandardMaterial3D:
	if _glow == null:
		_glow = StandardMaterial3D.new()
		_glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_glow.albedo_color = Color(1.0, 0.72, 0.18)
		_glow.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _glow


static func _mat(kind: String) -> StandardMaterial3D:
	if _mats.has(kind):
		return _mats[kind]
	_fill_night = -1.0           # a new material: the next update writes its fill
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.55
	match kind:
		"copper":
			m.metallic = 0.85
			m.roughness = 0.35
		"breaker", "handle":
			m.roughness = 0.32
			m.metallic_specular = 0.6
		"door", "deadfront", "filler", "tub":
			# painted steel: a satin finish with light wear
			m.metallic = 0.05
			m.roughness = 0.64
			m.metallic_specular = 0.35
			m.albedo_texture = _wear_tex()
			m.roughness_texture = _wear_tex()
			m.uv1_triplanar = true
			m.uv1_scale = Vector3(5.0, 5.0, 5.0)
		"wire":
			m.roughness = 0.6
		"card":
			m.roughness = 0.9
	if kind == "handle":
		m.vertex_color_use_as_albedo = false
		m.albedo_color = LoadCenterParts.COL_HANDLE
	_mats[kind] = m
	return m


func _mesh_node(hm: HouseMesh, nm: String) -> MeshInstance3D:
	var kept: Array = []
	var mesh := hm.to_mesh(LoadCenterParts.SURFACES, kept)
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = mesh
	for s in kept.size():
		mi.set_surface_override_material(s, _mat(str(kept[s])))
	mi.set_meta("skip_prop_collision", true)
	return mi


func _build() -> void:
	for c in get_children():
		remove_child(c)          # detached first, or the new parts are renamed round the dying ones
		c.queue_free()
	_handles.clear()
	_detail = _mesh_node(LoadCenterParts.static_mesh(_lc, {"inside": _inside}), "Detail")
	_detail.visibility_range_end = DETAIL_M
	_detail.visibility_range_end_margin = 1.0
	add_child(_detail)
	var far := _mesh_node(LoadCenterParts.far_mesh(_lc), "Far")
	far.visibility_range_begin = DETAIL_M
	far.visibility_range_begin_margin = 1.0
	far.visibility_range_end = HouseInteriorBuilder.VISIBLE_END_M
	add_child(far)
	var hroot := Node3D.new()
	hroot.name = "Handles"
	add_child(hroot)
	var meshes := {}
	for b: Dictionary in _lc.get("breakers", []):
		var sz := LoadCenterParts.handle_size(_lc, b)
		var key := "%.4f" % sz.y
		if not meshes.has(key):
			var bm := BoxMesh.new()
			bm.size = sz
			meshes[key] = bm
		var mi := MeshInstance3D.new()
		mi.mesh = meshes[key]
		mi.material_override = _mat("handle")
		mi.visibility_range_end = DETAIL_M
		mi.set_meta("skip_prop_collision", true)
		hroot.add_child(mi)
		# the rating moulded on the handle's end
		var rl := _text(LoadCenterParts.rating_text(b), minf(sz.y * 0.36, 0.0042), Color(0.86, 0.86, 0.84))
		rl.position = Vector3(0.0, sz.y * 0.22, sz.z * 0.5 + 0.0003)
		rl.visibility_range_end = 3.0
		rl.shaded = false
		mi.add_child(rl)
		_handles.append({"b": b, "node": mi})
	if not _inside:
		var nums := Node3D.new()
		nums.name = "Numbers"
		add_child(nums)
		for nb: Dictionary in LoadCenterParts.space_numbers(_lc):
			var nl := _text(str(nb["text"]), 0.0055, Color(0.18, 0.19, 0.21))
			var np: Vector2 = nb["pos"]
			nl.position = Vector3(np.x, np.y, LoadCenterParts.DEADFRONT_Z + 0.0003)
			nl.visibility_range_end = 3.5
			nums.add_child(nl)
	_door = Node3D.new()
	_door.name = "Door"
	add_child(_door)
	var dm := _mesh_node(LoadCenterParts.door_mesh(_lc), "DoorMesh")
	_door.add_child(dm)
	var card := Node3D.new()
	card.name = "Card"
	_door.add_child(card)
	for ln: Dictionary in LoadCenterParts.card_lines(_lc, _circuits):
		if str(ln["text"]).strip_edges() == "":
			continue
		var ink := Color(0.10, 0.11, 0.20) if str(ln.get("role", "")) != "number" else Color(0.35, 0.36, 0.42)
		var l := _text(str(ln["text"]), float(ln["size"]), ink)
		var p: Vector2 = ln["pos"]
		# the card is read from the door's inside (-z), where the door's +x is the reader's left
		l.position = Vector3(LoadCenterParts.door_size(_lc).x - p.x, p.y, -0.0016)
		l.rotation = Vector3(0.0, PI, 0.0)          # it faces the door's inside
		l.shaded = true
		var centre := str(ln.get("align", "")) == "centre"
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if centre else HORIZONTAL_ALIGNMENT_LEFT
		l.visibility_range_end = 4.0
		card.add_child(l)
	# an amber frame round the card while the crosshair is on it
	var cr := LoadCenterParts.card_rect(_lc)
	var glow := MeshInstance3D.new()
	glow.name = "CardGlow"
	glow.visible = false
	glow.set_meta("skip_prop_collision", true)
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var gm := HouseMesh.new()
	var e := 0.004
	var gc := cr.get_center()
	for sy in [-1.0, 1.0]:
		gm.box("glow", Vector3(gc.x, gc.y + sy * (cr.size.y * 0.5 + e * 0.5), -0.0022), Vector3(cr.size.x + e * 2.0, e, 0.0006), Color(1, 1, 1))
	for sx in [-1.0, 1.0]:
		gm.box("glow", Vector3(gc.x + sx * (cr.size.x * 0.5 + e * 0.5), gc.y, -0.0022), Vector3(e, cr.size.y, 0.0006), Color(1, 1, 1))
	glow.mesh = gm.to_mesh(["glow"])
	glow.material_override = _glow_mat()
	card.add_child(glow)
	_pose_door()
	_refresh_handles(true)


func _pose_door() -> void:
	if _door != null:
		_door.transform = LoadCenterParts.door_xf(_lc, _t)
	var card := _door.get_node_or_null("Card") if _door != null else null
	if card != null:
		(card as Node3D).visible = _t > 0.05


func _process(delta: float) -> void:
	var goal := 1.0 if _want_open else 0.0
	_t = move_toward(_t, goal, delta / OPEN_S)
	_pose_door()
	if is_equal_approx(_t, goal):
		set_process(false)


# --- the graph's breakers ---------------------------------------------------------------

func _main() -> Node:
	var n: Node = self
	while n != null:
		if str(n.name) == "Main":
			return n
		n = n.get_parent()
	return get_tree().current_scene if is_inside_tree() else null


func _bind_model() -> void:
	var m := HouseServices.model_of(_main())
	if m == null:
		return
	_model = m
	if not m.is_connected("changed", _on_model_changed):
		m.connect("changed", _on_model_changed)
	_refresh_handles(true)


func _on_model_changed(_reason: String) -> void:
	# a model change comes in bursts; look once, at the end of the frame
	if not _refresh_queued:
		_refresh_queued = true
		_refresh_handles.call_deferred(false)


## The graph id of every circuit's breaker: {circuit id: graph item id}.
func _circuit_items() -> Dictionary:
	if _model == null or _prop_id == "":
		return {}
	return HouseServices.index(_model as GraphModel, _prop_id)["circuits"] as Dictionary


func breaker_item(b: Dictionary, cc: Variant = null) -> String:
	var cid := str(b.get("circuit", ""))
	if cid == "":
		return ""
	var m: Dictionary = cc if cc is Dictionary else _circuit_items()
	return str(m.get(cid, ""))


## "on" | "off" | "tripped" for breaker `b` (a breaker with no graph twin is on).
func breaker_state(b: Dictionary, cc: Variant = null) -> String:
	var iid := breaker_item(b, cc)
	if iid == "":
		return "on"
	var it: Dictionary = (_model as GraphModel).get_item(iid)
	var sp: Dictionary = it.get("specs", {}) as Dictionary
	if bool(sp.get("tripped", false)):
		return "tripped"
	return "on" if BreakerTrip.is_closed(sp) else "off"


func _refresh_handles(_force: bool = false) -> void:
	_refresh_queued = false
	var cc := _circuit_items()
	for h: Dictionary in _handles:
		var node := h["node"] as MeshInstance3D
		if node == null or not is_instance_valid(node):
			continue
		var st := breaker_state(h["b"], cc)
		if str(h.get("state", "")) == st:
			continue
		h["state"] = st
		node.transform = LoadCenterParts.handle_xf(_lc, h["b"], st)


## Switch breaker `i` (index in LoadCenter order): off when on, on (reset) when off or tripped.
func switch_breaker(i: int) -> bool:
	if i < 0 or i >= _handles.size() or _model == null:
		return false
	var b: Dictionary = (_handles[i] as Dictionary)["b"]
	var iid := breaker_item(b)
	if iid == "":
		return false
	var m := _model as GraphModel
	var sp: Dictionary = (m.get_item(iid).get("specs", {}) as Dictionary).duplicate(true)
	if breaker_state(b) == "on":
		sp["closed"] = false
		sp["tripped"] = false
	else:
		sp.merge(BreakerTrip.reset(), true)
	m.update_item(iid, {"specs": sp})
	_refresh_handles(true)
	return true


# --- the door API InteractionFocus asks ---------------------------------------------------

func door_at(origin: Vector3, dir: Vector3) -> int:
	_last_dist = INF
	var inv := global_transform.affine_inverse()
	var o := inv * origin
	var dv := (inv.basis * dir).normalized()
	# the directory card on the open door's inside, before anything on the panel itself
	var ct := card_hit(o, dv)
	if ct < INF:
		var tw := (global_transform * (o + dv * ct)).distance_to(origin)
		if tw <= REACH_M:
			_last_dist = tw
			return CARD_IDX
	# only from in front of the panel, looking at its face (not through the wall behind it)
	if o.z < 0.0 or dv.z >= 0.0:
		return -1
	var bx := LoadCenter.box_size(_lc)
	var front := AABB(Vector3(-bx.x * 0.5 - 0.02, -bx.y * 0.5 - 0.02, -0.02), Vector3(bx.x + 0.04, bx.y + 0.04, 0.06))
	var hit: Variant = front.intersects_ray(o, dv)
	if hit == null:
		return -1
	var t := (global_transform * (hit as Vector3)).distance_to(origin)
	if t > REACH_M:
		return -1
	if is_open():
		var best := -1
		var best_t := INF
		for i in _handles.size():
			var b: Dictionary = (_handles[i] as Dictionary)["b"]
			var ps := LoadCenter.space_pose(_lc, int(b["space"]), int(b.get("poles", 1)), str(b.get("half", "")))
			var c: Vector2 = ps["centre"]
			var sz: Vector2 = ps["size"]
			var box := AABB(Vector3(c.x - sz.x * 0.5, c.y - sz.y * 0.5, -0.01), Vector3(sz.x, sz.y, 0.04))
			var hb: Variant = box.intersects_ray(o, dv)
			if hb == null:
				continue
			var tb := (global_transform * (hb as Vector3)).distance_to(origin)
			if tb < best_t:
				best_t = tb
				best = i
		if best >= 0:
			_last_dist = best_t
			return best + 1
		# the open door itself, swung out to the left
	_last_dist = t
	return 0


func door_dist(_idx: int) -> float:
	return _last_dist


## How far along the ray (in this node's frame) it meets the directory card on the open
## door's inside face; INF when it misses or the door is not open.
func card_hit(o: Vector3, dv: Vector3) -> float:
	if _t < 0.9:
		return INF
	var dxf := LoadCenterParts.door_xf(_lc, _t)
	var dinv := dxf.affine_inverse()
	var od := dinv * o
	var dd := (dinv.basis * dv).normalized()
	# read from the inside (-z of the door), looking toward it
	if od.z >= 0.0 or dd.z <= 1e-4:
		return INF
	var z := -0.0016
	var t := (z - od.z) / dd.z
	if t <= 0.0:
		return INF
	var p := od + dd * t
	if not LoadCenterParts.card_rect(_lc).grow(0.004).has_point(Vector2(p.x, p.y)):
		return INF
	return t


## The crosshair is on part `idx` (-1 = none): the card lights up while it is aimed at.
func set_door_hover(idx: int) -> void:
	var glow := _door.get_node_or_null("Card/CardGlow") as Node3D if _door != null else null
	if glow != null:
		glow.visible = idx == CARD_IDX


## A plain click (not only Interact) acts on the card.
func takes_click(idx: int) -> bool:
	return idx == CARD_IDX


## Opens the Home designer on this house and the panel directory over it; Apply there
## writes the house and both close.
func open_directory() -> bool:
	var main := _main()
	var loader: Node = main.get_node_or_null("TerrainLoader") if main != null else null
	if loader == null and main != null:
		loader = main.find_child("TerrainLoader", true, false)
	if loader == null or _prop_id == "" or not loader.has_method("open_house_designer"):
		return false
	var ui: Variant = loader.call("open_house_designer", {"kind": "prop", "prop_id": _prop_id})
	if ui == null or not (ui is Control):
		return false
	var ed_script: Script = load(DIRECTORY_EDITOR_PATH)
	ed_script.call("open", ui, panel_id, {"from_world": true})
	return true


func prompt_for(idx: int) -> String:
	if idx == CARD_IDX:
		return "Edit the circuit directory"
	if idx == 0:
		return "Close the panel" if is_open() else "Open the panel"
	var i := idx - 1
	if i < 0 or i >= _handles.size():
		return ""
	var b: Dictionary = (_handles[i] as Dictionary)["b"]
	var nm := _name_of(b)
	var st := breaker_state(b)
	var verb := "Turn off" if st == "on" else ("Reset" if st == "tripped" else "Turn on")
	return I18n.f("{verb} {space}: {name}", {"verb": verb, "space": int(b["space"]), "name": nm})


func _name_of(b: Dictionary) -> String:
	var cid := str(b.get("circuit", ""))
	for c_v: Variant in _circuits:
		if str((c_v as Dictionary).get("id", "")) == cid:
			return str((c_v as Dictionary).get("name", cid))
	var lbl := str(b.get("label", ""))
	return lbl if lbl != "" else "spare"


func toggle(idx: int) -> void:
	if idx == CARD_IDX:
		open_directory()
		return
	if idx == 0:
		set_open(not is_open())
	else:
		switch_breaker(idx - 1)


func is_open() -> bool:
	return _want_open


func open_fraction() -> float:
	return _t


func set_open(open: bool) -> void:
	if _want_open == open:
		return
	_want_open = open
	set_process(true)


func snap_open(open: bool) -> void:
	_want_open = open
	_t = 1.0 if open else 0.0
	_pose_door()
	set_process(false)


## "Show inside": the dead front off, for looking (the player's own panel keeps it on).
func set_show_inside(on: bool) -> void:
	if _inside == on:
		return
	_inside = on
	var was := _t
	var want := _want_open
	_build()
	_t = was
	_want_open = want
	_pose_door()


func show_inside() -> bool:
	return _inside


func breaker_count() -> int:
	return _handles.size()


func handle_node(i: int) -> MeshInstance3D:
	return (_handles[i] as Dictionary)["node"] as MeshInstance3D if i >= 0 and i < _handles.size() else null


func breaker_at(i: int) -> Dictionary:
	return (_handles[i] as Dictionary)["b"] if i >= 0 and i < _handles.size() else {}


## A flat label for printed and moulded text: `size` is its height in metres.
static func _text(txt: String, size: float, col: Color) -> Label3D:
	var l := Label3D.new()
	l.text = txt
	l.font_size = 48
	l.pixel_size = size / 48.0
	l.outline_size = 0
	l.modulate = col
	l.double_sided = false
	l.no_depth_test = false
	l.set_meta("skip_prop_collision", true)
	return l
