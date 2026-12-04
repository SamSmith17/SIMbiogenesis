class_name BlueprintGhost
extends Node3D

## Where a blueprint goes, chosen on the ground before anything is placed
## (F-041 P16). Every building, rack, prop and people's area of the blueprint
## is drawn as a flat outline under a top-down camera: drag it to move it,
## R / Shift+R to turn it, the chips to lay the greenhouses out as a ring, in
## rows or as a cluster. Spots on a building, a road, water or a placed prop
## turn red (a ring spot moves outward to clear it). Place here adds it.
##
## Made by BlueprintGhost.open(main, preset_id, origin, mode); one at a time.
## Two MultiMeshes (discs, boxes), rewritten only when the ghost moves.

signal placed(result: Dictionary)
signal cancelled

const NAME := "BlueprintGhost"
const MODAL := "blueprint_ghost"
const CLAIM := "blueprint_ghost"
const TURN_STEP := 15.0
const LIFT_M := 0.25
const C_DOME := Color(0.45, 0.85, 0.5, 0.55)
const C_BED := Color(0.65, 0.9, 0.55, 0.55)
const C_PV := Color(0.95, 0.75, 0.3, 0.55)
const C_PROP := Color(0.45, 0.8, 0.95, 0.55)
const C_SPACE := Color(0.6, 0.65, 0.8, 0.35)
const C_BLOCKED := Color(0.95, 0.3, 0.25, 0.7)

var main: Node
var loader: Node
var preset_id := ""
var mode := SiteBlueprint.MODE_CREW
var origin := Vector2.ZERO
var turn_deg := 0.0
var layout := {"kind": BlueprintLayout.KIND_DESIGN}

var _design: Dictionary = {}         # the preset's design, never changed
var _laid: Dictionary = {}           # the design with the current layout
var _shapes: Array = []              # BlueprintLayout.shapes(_laid)
var _blocked: Array = []             # per shape: on a building, road, water or prop
var _world_fn: Callable
var _discs: MultiMeshInstance3D
var _boxes: MultiMeshInstance3D
var _cam: Camera3D
var _target := Vector2.ZERO
var _height := 120.0
var _dragging := false
var _grab := Vector2.ZERO
var _panning := false
var _pan_from := Vector2.ZERO
var _busy := false
var _layer: CanvasLayer
var _panel: PanelContainer
var _status: Label
var _chips: Dictionary = {}
var _place_btn: Button


static func open(p_main: Node, p_preset: String, p_origin: Vector2, p_mode: String,
		p_layout: Dictionary = {}) -> BlueprintGhost:
	var old := p_main.get_node_or_null(NAME)
	if old != null:
		old.call("close")
	var g := BlueprintGhost.new()
	g.name = NAME
	g.main = p_main
	g.preset_id = p_preset
	g.origin = p_origin
	g.mode = p_mode
	if not p_layout.is_empty():
		g.layout = BlueprintLayout.resolve(p_layout)
	p_main.add_child(g)
	return g


func _ready() -> void:
	loader = main.find_child("TerrainLoader", true, false)
	_design = SiteBlueprint.load_preset_design(preset_id)
	var ap := SiteBlueprintApplier.new()
	if loader != null and ap.setup(main, "blueprint_part"):
		_world_fn = ap.world_blocked_fn()
	_discs = _make_mmi(_disc_mesh())
	_boxes = _make_mmi(_box_mesh())
	_build_panel()
	_relay()
	var fp := SiteBlueprint.footprint(_laid)
	_height = clampf(maxf(fp.size.x, fp.size.y) * 1.1 + 40.0, 80.0, 420.0)
	_target = origin
	_cam = Camera3D.new()
	_cam.name = "BlueprintGhostCamera"
	_cam.far = 4000.0
	add_child(_cam)
	_place_camera()
	if main.has_method("push_camera_claim"):
		main.call("push_camera_claim", CLAIM, {"camera_id": _cam.get_instance_id(), "shadow_max_distance": 600.0})
	CursorController.request_modal(MODAL, Callable(self, "cancel"))
	# Placing is a mode of its own: the HUD steps aside while it is up.
	HudLayout.claim(CLAIM, {"hide": ["*"]})


## The ghost's state, for checks: origin, turn, layout, shapes, blocked count.
func state() -> Dictionary:
	var nb := 0
	for b in _blocked:
		if bool(b):
			nb += 1
	return {"origin": origin, "turn_deg": turn_deg, "layout": layout.duplicate(), "shapes": _shapes.size(),
		"blocked": nb, "dragging": _dragging, "busy": _busy}


## Where a shape of the blueprint stands in the world.
func shape_world(i: int) -> Vector2:
	return origin + BlueprintLayout.rotate((_shapes[i] as Dictionary)["at"], turn_deg)


## The screen position of the blueprint's middle (what a drag can grab).
func origin_screen() -> Vector2:
	var gy := _ground(origin)
	return get_viewport().get_camera_3d().unproject_position(Vector3(origin.x, gy, origin.y))


func set_layout(kind: String) -> void:
	layout = BlueprintLayout.resolve({"kind": kind, "start_deg": layout.get("start_deg", 0.0)})
	_relay()


func turn(by_deg: float) -> void:
	turn_deg = fposmod(turn_deg + by_deg, 360.0)
	_relay()


func move_to(p: Vector2) -> void:
	origin = p
	_relay()


func cancel() -> void:
	if _busy:
		return
	cancelled.emit()
	close()


func close() -> void:
	CursorController.release_modal(MODAL)
	HudLayout.release(CLAIM)
	if main != null and main.has_method("pop_camera_claim"):
		main.call("pop_camera_claim", CLAIM)
	if _layer != null:
		_layer.queue_free()
	queue_free()


## Add the blueprint where the ghost stands. Awaitable; returns add_blueprint's
## result.
func place() -> Dictionary:
	if _busy:
		return {"ok": false, "error": "busy"}
	_busy = true
	_place_btn.disabled = true
	_status.text = "Adding the blueprint here… (the graph, %s)" % UiText.count(SiteBlueprint.kit_count(_laid), "kit")
	var ap := SiteBlueprintApplier.new()
	ap.setup(main, "blueprint_part")
	var res: Dictionary = await ap.add_blueprint(preset_id, origin, mode,
		{"layout": layout, "turn_deg": turn_deg, "blocked_world": _world_fn})
	print("blueprint add: %s %s" % [str(res.get("timings", {})), str(res.get("notes", []))])
	_busy = false
	if not bool(res.get("ok", false)):
		_status.text = "Not added: %s" % str(res.get("error", ""))
		_place_btn.disabled = false
		return res
	var label := str(SiteBlueprint.preset(preset_id).get("label", preset_id))
	var msg := "%s added: %s" % [label, UiText.count(int(res.get("kits", 0)), "kit")]
	if mode == SiteBlueprint.MODE_CREW:
		msg += ", %d queued for the crew" % int(res.get("queued", 0))
	if main.has_method("show_toast"):
		main.call("show_toast", msg)
	placed.emit(res)
	close()
	return res


# --- layout + drawing --------------------------------------------------------

func _relay() -> void:
	var off_fn := Callable()
	if _world_fn.is_valid():
		off_fn = SiteBlueprintApplier.offset_blocked_fn(_world_fn, origin, turn_deg)
	var res := BlueprintLayout.apply(_design, layout, off_fn)
	_laid = res["design"]
	_shapes = BlueprintLayout.shapes(_laid)
	_blocked.clear()
	for s in _shapes:
		var sd: Dictionary = s
		_blocked.append(off_fn.is_valid() and bool(off_fn.call(sd["at"], float(sd["reach"]) * 0.8)))
	_redraw()
	_update_status(res)


func _update_status(res: Dictionary) -> void:
	if _status == null:
		return
	for k in _chips:
		(_chips[k] as Button).button_pressed = k == str(layout["kind"])
	var nb := 0
	for b in _blocked:
		if bool(b):
			nb += 1
	var line := ""
	match str(res.get("kind", "")):
		BlueprintLayout.KIND_RADIAL:
			line = "%s on a ring %d m out" % [UiText.count((res["poses"] as Array).size(), "greenhouse"), roundi(float(res["radius"]))]
		BlueprintLayout.KIND_ROWS:
			line = "%s in rows" % UiText.count((res["poses"] as Array).size(), "greenhouse")
		BlueprintLayout.KIND_CLUSTER:
			line = "%s in a cluster" % UiText.count((res["poses"] as Array).size(), "greenhouse")
		_:
			line = "As the design drew it"
	line += " · turned %d°" % roundi(turn_deg)
	if nb > 0:
		line += " · %s on a building, road, water or prop (red)" % UiText.count(nb, "thing")
	_status.text = line
	_fit_panel.call_deferred()


func _redraw() -> void:
	var discs: Array = []
	var boxes: Array = []
	for i in _shapes.size():
		var sd: Dictionary = _shapes[i]
		var w := shape_world(i)
		var col := _colour(str(sd["part"]))
		if not _dragging and i < _blocked.size() and bool(_blocked[i]):
			col = C_BLOCKED
		var y := _ground(w) + LIFT_M
		if (sd["size"] as Vector2) == Vector2.ZERO:
			var r := float(sd["reach"])
			discs.append([Transform3D(Basis().scaled(Vector3(r, 1.0, r)), Vector3(w.x, y, w.y)), col])
		else:
			var sz: Vector2 = sd["size"]
			var b := Basis(Vector3.UP, deg_to_rad(turn_deg)).scaled(Vector3(sz.x, 1.0, sz.y))
			boxes.append([Transform3D(b, Vector3(w.x, y, w.y)), col])
	_fill(_discs, discs)
	_fill(_boxes, boxes)


func _fill(mmi: MultiMeshInstance3D, rows: Array) -> void:
	var mm := mmi.multimesh
	mm.instance_count = rows.size()
	for i in rows.size():
		mm.set_instance_transform(i, rows[i][0])
		mm.set_instance_color(i, rows[i][1])
	# Instances move with the ghost; Godot's own bounds would cull them.
	if rows.is_empty():
		return
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	for r in rows:
		var o: Vector3 = (r[0] as Transform3D).origin
		lo = lo.min(o)
		hi = hi.max(o)
	mmi.custom_aabb = AABB(lo - Vector3(40, 5, 40), (hi - lo) + Vector3(80, 10, 80))


func _colour(part: String) -> Color:
	match part:
		"dome":
			return C_DOME
		"twin":
			return C_BED
		"pv":
			return C_PV
		"prop":
			return C_PROP
	return C_SPACE


func _ground(p: Vector2) -> float:
	if loader != null and loader.has_method("ground_height_at"):
		var h := float(loader.call("ground_height_at", p.x, p.y))
		if is_finite(h):
			return h
	return 0.0


func _make_mmi(mesh: Mesh) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = true
	mat.render_priority = 2
	mmi.material_override = mat
	add_child(mmi)
	return mmi


func _disc_mesh() -> Mesh:
	var m := CylinderMesh.new()
	m.top_radius = 1.0
	m.bottom_radius = 1.0
	m.height = 0.2
	m.radial_segments = 32
	m.rings = 1
	return m


func _box_mesh() -> Mesh:
	var m := BoxMesh.new()
	m.size = Vector3(1.0, 0.2, 1.0)
	return m


# --- camera + input ----------------------------------------------------------

func _place_camera() -> void:
	var gy := _ground(_target)
	_cam.global_position = Vector3(_target.x, gy + _height, _target.y + _height * 0.55)
	_cam.look_at(Vector3(_target.x, gy, _target.y), Vector3.UP)


func _ground_hit(screen: Vector2) -> Variant:
	if loader != null and loader.has_method("terrain_pick_ray"):
		var hit: Variant = loader.call("terrain_pick_ray", screen)
		if hit is Vector3:
			return Vector2((hit as Vector3).x, (hit as Vector3).z)
	# No ground under the pointer: the plane at the target's height.
	var cam := get_viewport().get_camera_3d()
	var o := cam.project_ray_origin(screen)
	var d := cam.project_ray_normal(screen)
	var gy := _ground(_target)
	if absf(d.y) < 1e-4:
		return null
	var t := (gy - o.y) / d.y
	if t <= 0.0:
		return null
	var p := o + d * t
	return Vector2(p.x, p.z)


## Is `p` (world xz) on the blueprint: inside the box round everything it
## places, or on one of its shapes.
func _on_blueprint(p: Vector2) -> bool:
	var local := BlueprintLayout.rotate(p - origin, -turn_deg)
	if SiteBlueprint.footprint(_laid).grow(2.0).has_point(local):
		return true
	for i in _shapes.size():
		var sd: Dictionary = _shapes[i]
		var reach := maxf(float(sd["reach"]), 4.0)
		if shape_world(i).distance_to(p) <= reach:
			return true
	return false


func _unhandled_input(event: InputEvent) -> void:
	if _busy:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var hit: Variant = _ground_hit(mb.position)
				if hit is Vector2 and _on_blueprint(hit):
					_dragging = true
					_grab = origin - (hit as Vector2)
					_redraw()
					get_viewport().set_input_as_handled()
			elif _dragging:
				_dragging = false
				_relay()
				get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_panning = mb.pressed
			_pan_from = mb.position
			get_viewport().set_input_as_handled()
		elif mb.pressed and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_height = clampf(_height * (0.9 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.1), 30.0, 800.0)
			_place_camera()
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging:
			var hit2: Variant = _ground_hit(mm.position)
			if hit2 is Vector2:
				origin = (hit2 as Vector2) + _grab
				_redraw()
			get_viewport().set_input_as_handled()
		elif _panning:
			var a: Variant = _ground_hit(_pan_from)
			var b: Variant = _ground_hit(mm.position)
			if a is Vector2 and b is Vector2:
				_target += (a as Vector2) - (b as Vector2)
				_place_camera()
			_pan_from = mm.position
			get_viewport().set_input_as_handled()
	elif event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		var k := event as InputEventKey
		match k.physical_keycode:
			KEY_R:
				turn(-TURN_STEP if k.shift_pressed else TURN_STEP)
				get_viewport().set_input_as_handled()
			KEY_ENTER, KEY_KP_ENTER:
				place()
				get_viewport().set_input_as_handled()
			KEY_ESCAPE:
				cancel()
				get_viewport().set_input_as_handled()


# --- the panel -----------------------------------------------------------------

func _build_panel() -> void:
	_layer = CanvasLayer.new()
	_layer.name = "BlueprintGhostLayer"
	_layer.layer = UITheme.LAYER_PANEL + 2
	main.add_child(_layer)
	_panel = PanelContainer.new()
	_panel.name = "blueprint_ghost_panel"
	_panel.add_theme_stylebox_override("panel", UITheme.panel_style(0.95))
	_layer.add_child(_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_panel.add_child(box)
	var title := Label.new()
	title.text = "Where should %s go?" % str(SiteBlueprint.preset(preset_id).get("label", preset_id))
	title.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	box.add_child(title)
	var hint := Label.new()
	hint.text = "Drag it to move it · R to turn (Shift+R back) · right-drag to look round · wheel to zoom"
	hint.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	hint.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	box.add_child(hint)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)
	var lab := Label.new()
	lab.text = "Greenhouses:"
	row.add_child(lab)
	for kind in BlueprintLayout.KINDS:
		var b := Button.new()
		b.name = "bp_layout_%s" % kind
		b.text = str(BlueprintLayout.LABELS[kind])
		b.toggle_mode = true
		UITheme.style_button(b)
		var k: String = kind
		b.pressed.connect(func() -> void: set_layout(k))
		row.add_child(b)
		_chips[kind] = b
	var b_left := Button.new()
	b_left.name = "bp_turn_left"
	b_left.text = "⟲ 15°"
	b_left.tooltip_text = "Turn it back 15° (Shift+R)"
	UITheme.style_button(b_left)
	b_left.pressed.connect(func() -> void: turn(-TURN_STEP))
	row.add_child(b_left)
	var b_right := Button.new()
	b_right.name = "bp_turn_right"
	b_right.text = "⟳ 15°"
	b_right.tooltip_text = "Turn it 15° (R)"
	UITheme.style_button(b_right)
	b_right.pressed.connect(func() -> void: turn(TURN_STEP))
	row.add_child(b_right)
	_status = Label.new()
	_status.name = "bp_ghost_status"
	_status.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status)
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 8)
	foot.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(foot)
	var cancel_btn := Button.new()
	cancel_btn.name = "bp_ghost_cancel"
	cancel_btn.text = "Cancel"
	UITheme.style_button(cancel_btn)
	cancel_btn.pressed.connect(cancel)
	foot.add_child(cancel_btn)
	_place_btn = Button.new()
	_place_btn.name = "bp_ghost_place"
	_place_btn.text = "Place here"
	_place_btn.tooltip_text = "Add the blueprint where it stands (Enter)"
	UITheme.style_button(_place_btn)
	_place_btn.pressed.connect(func() -> void: place())
	foot.add_child(_place_btn)
	_panel.custom_minimum_size = Vector2(560, 0)
	_fit_panel.call_deferred()
	get_viewport().size_changed.connect(_fit_panel)
	# The status line wraps as it changes: keep the panel above the timeline.
	_panel.minimum_size_changed.connect(func() -> void: _fit_panel.call_deferred())


func _fit_panel() -> void:
	if _panel == null or not is_instance_valid(_panel):
		return
	var vs := get_viewport().get_visible_rect().size
	var sz := _panel.get_combined_minimum_size()
	_panel.size = sz
	_panel.position = Vector2((vs.x - sz.x) * 0.5, vs.y - sz.y - HudLayout.timeline_height() - 16.0)
