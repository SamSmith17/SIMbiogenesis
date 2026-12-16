class_name HomeDesignerModal
extends Control

## The Home designer (F-043 Phase 2): the plan view of a house. Left: the
## tools and the storeys. Centre: the plan (HousePlanCanvas). Right: the tool's
## options, the selected thing and the checks. Footer: Apply writes the plan
## into the house (HouseSync.apply_plan) and the shell and massing follow.
##
## Open it with HomeDesignerModal.open_for(tree, {spec, prop_id, loader}): a
## placed house is written back on Apply, a new design is handed to the
## placement ghost (`loader.begin_building_placement`). The 3D interior is
## Phase 3: this phase is the plan.
##
## Every edit rule is in HousePlanEdit. Undo is whole-document snapshots.

signal applied(spec: Dictionary)

const MODAL_NAME := "home_designer"
const WANT := Vector2(1640, 980)
const UNDO_LIMIT := 200
const LAYER_NAME := "HomeDesignerLayer"
const TOOL_DEFS := [
	["select", "Select", "mouse-pointer-2", KEY_V, "Pick things, drag corners, walls, doors and stairs"],
	["wall", "Wall", "pencil", KEY_W, "Draw walls: click, click. Type a length and Enter."],
	["room", "Room", "square-dashed", KEY_R, "Drag a room by its inside corners, or type 3.6 x 2.8"],
	["door", "Door", "arrow-right", KEY_D, "Put a door on a wall"],
	["window", "Window", "layout-grid", KEY_N, "Put a window on a wall"],
	["opening", "Opening", "minus", KEY_O, "A doorway with no door"],
	["name", "Name room", "map-pin", KEY_T, "Click a room to name it"],
	["measure", "Measure", "ruler", KEY_M, "Click two points; a wall face snaps to the face"],
	["void", "Open to below", "layers", KEY_H, "Cut the floor open to the storey below"],
	["stair", "Stair", "trending-up", KEY_S, "Place a stair up to the next storey"],
	["furnish", "Furnish", "package", KEY_U, "Put furniture and equipment in the house"],
	["services", "Services", "zap", KEY_E, "Outlets, lights, taps and drains, and the wires and pipes between them"],
	["delete", "Delete", "trash-2", KEY_X, "Click a thing to delete it"],
]
const ROOM_TYPES := [["", "(none)"], ["living", "Living"], ["kitchen", "Kitchen"], ["dining", "Dining"],
	["bedroom", "Bedroom"], ["bathroom", "Bathroom"], ["office", "Office"], ["hall", "Hall"],
	["utility", "Utility"], ["storage", "Storage"], ["garage", "Garage"], ["laundry", "Laundry"],
	["workshop", "Workshop"], ["power", "Power room"], ["server", "Server room"], ["other", "Other"]]
const FLOORS := [["", "Default"], ["wood", "Wood"], ["tile", "Tile"], ["carpet", "Carpet"], ["concrete", "Concrete"], ["stone", "Stone"]]
const PAINTS := [["", "Default"], ["white", "White"], ["cream", "Cream"], ["grey", "Grey"], ["blue", "Blue"], ["green", "Green"], ["yellow", "Yellow"]]
const WALL_T := [[0.09, "Thin partition 9 cm"], [0.12, "Interior 12 cm"], [0.2, "Exterior 20 cm"], [0.3, "Thick 30 cm"]]
## The exterior designer's own lists, so a style picked here is one the facade draws.
static var DOOR_STYLES: Array = _style_pairs(BuildingFeatures.DOOR_STYLES)
static var WINDOW_STYLES: Array = _style_pairs(BuildingFeatures.WINDOW_STYLES)


static func _style_pairs(ids: Array) -> Array:
	var out: Array = []
	for id: String in ids:
		out.append([id, BuildingFeatures.style_label(id)])
	return out


var _active := false
var _doc: Dictionary = {}
var _spec: Dictionary = {}
var _tab := 0
var _tab_plan: Button = null
var _tab_3d: Button = null
var _studio: StudioViewport = null
var _view_mode := HouseCut.UP
var _view_btns: Array = []
var _view_storey_lbl: Label = null
var _view_yaw := INF
var _house3d: Node3D = null
var _t3d := 0.0
var _dirty3d := false
var _prop_id := ""
var _loader: Node = null
var _main: Node = null
var _undo: Array = []
var _redo: Array = []
var _applied_sig := 0
var _furn_problems: Array = []
var _furn_btns: Dictionary = {}
var _dirty := true
var _dirty_t := 0.0
var _insp_dirty := true
var _name_text := ""
var _name_type := ""

var _svc: HouseServicesPanel = null
var _shell: DesignerShell
var _canvas: HousePlanCanvas
var _tool_btns: Dictionary = {}
var _storey_box: VBoxContainer
var _opts_box: VBoxContainer
var _insp_box: VBoxContainer
var _checks_box: VBoxContainer
var _summary: Label
var _status: Label
var _apply_btn: Button
var _ext_btn: Button
var _sys_btn: Button
var _built_btn: Button
var _reset_btn: Button
var _reset_armed := false
var _ul_note: Label
var _ul_aerial_btn: Button
var _ul_scale_btn: Button
var _ul_move_btn: Button
var _ul_len: LineEdit
var _ul_deg: LineEdit
var _ul_opacity: HSlider
var _ul_show: FormRow
var _ul_dialog: FileDialog
var _ul_cache: Dictionary = {}


## Opens (or reuses) the designer on Main's UI layer. opts: spec (a
## building_spec), prop_id, loader.
static func open_for(tree: SceneTree, opts: Dictionary = {}) -> HomeDesignerModal:
	var main := tree.current_scene
	if main == null:
		return null
	var parent: Node = main.get_node_or_null("UILayer")
	if parent == null:
		parent = main
	var layer := parent.get_node_or_null(LAYER_NAME) as CanvasLayer
	var ui: HomeDesignerModal = null
	if layer == null:
		layer = CanvasLayer.new()
		layer.name = LAYER_NAME
		layer.layer = UITheme.LAYER_MODAL + 1
		parent.add_child(layer)
	else:
		ui = layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal
	if ui == null:
		ui = HomeDesignerModal.new()
		ui.name = "HomeDesignerModal"
		ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		layer.add_child(ui)
	ui.open(opts)
	return ui


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	set_process(false)


# --- open / close ---------------------------------------------------------------

func open(opts: Dictionary = {}) -> void:
	if _active:
		close()
	_prop_id = str(opts.get("prop_id", ""))
	_loader = opts.get("loader") as Node
	_main = get_tree().current_scene
	var spec: Dictionary = (opts.get("spec", {}) as Dictionary).duplicate(true)
	if spec.is_empty() and _prop_id != "":
		var rec := PlacedPropService.get_prop_record(_main, _prop_id)
		spec = (rec.get("building_spec", {}) as Dictionary).duplicate(true) if rec.get("building_spec") is Dictionary else {}
	if spec.is_empty():
		spec = BuildingPresets.cottage()
	_spec = spec
	if HouseSync.has_plan(spec):
		_doc = HouseDoc.normalize((spec["plan"] as Dictionary).duplicate(true))
	else:
		_doc = HouseDoc.from_footprint(BuildingFeatures.footprint_of(spec), 1)
	_undo.clear()
	_redo.clear()
	_canvas.doc = _doc
	_canvas.si = 0
	_canvas.sel = {}
	_applied_sig = _doc.hash()
	_canvas.furn_items = []
	_canvas.furn_warn = {}
	_canvas.furn_sel = ""
	_canvas.set_furn_pick("")
	_canvas.cancel_draft()
	_active = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(true)
	_shell.set_subtitle("a placed house" if _prop_id != "" else "a new house")
	_ext_btn.visible = _prop_id != "" and _loader != null
	_sys_btn.visible = _prop_id != ""
	_built_btn.visible = _prop_id != ""
	_reset_armed = false
	_reset_btn.text = "Put the map's house back"
	_reset_btn.visible = _prop_id != "" and _loader != null and _spec.has("osm")
	_canvas.set_underlay_mode("")
	# A map house with no picture of its own gets the aerial photo under it.
	if _spec.has("osm") and HouseDoc.underlay(_doc, 0).is_empty():
		use_aerial_underlay(true)
	_shell.open()
	_shell.scroll_top()
	_set_tool("select")
	_refresh_furniture()
	_all_changed()
	_canvas.fit()
	_canvas.fit.call_deferred()


func close() -> void:
	if not _active:
		return
	_active = false
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	_canvas.cancel_draft()
	_shell.close()


func is_open() -> bool:
	return _active


# --- harness API ----------------------------------------------------------------

func shell() -> DesignerShell:
	return _shell


func canvas() -> HousePlanCanvas:
	return _canvas


func doc() -> Dictionary:
	return _doc


func spec() -> Dictionary:
	return _spec


func prop_id() -> String:
	return _prop_id


func tool_button(id: String) -> Button:
	return _tool_btns.get(id) as Button


func undo_depth() -> int:
	return _undo.size()


func checks() -> Array:
	return HouseDoc.check(_doc)


func status_text() -> String:
	return _status.text if _status != null else ""


func inspector() -> Control:
	return _insp_box


# --- ui -------------------------------------------------------------------------

func _build_ui() -> void:
	_shell = DesignerShell.create("Home designer", "house", {
		"name_id": MODAL_NAME, "want": WANT, "undo": true,
		"left_label": "Tools", "left_w": 220.0, "right_w": 400.0})
	add_child(_shell)
	_shell.undo_requested.connect(undo)
	_shell.redo_requested.connect(redo)
	_shell.closed.connect(close)
	_build_left()
	_build_centre()
	_build_right()
	_shell.set_hint("V select · W wall · R room · D door · N window · T name · M measure · H open to below · S stair · " +
		"type a length with a wall or room under way · Delete removes · F fits · Ctrl+Z undoes · PgUp / PgDn change storey · Esc")
	_apply_btn = _shell.add_button("Apply", DesignerShell.PRIMARY, apply,
		"Write this plan into the house: the walls, roof and basement follow")
	_apply_btn.name = "apply"
	_ext_btn = _shell.add_button("Exterior look…", DesignerShell.SECONDARY, _open_exterior,
		"Apply the plan, then change the roof, colours and porch in the Building Builder")
	_ext_btn.name = "exterior_look"
	_sys_btn = _shell.add_button("Systems", DesignerShell.SECONDARY, func() -> void: _open_systems(false),
		"Apply the plan, then show only this house's wiring and plumbing in the graph's Process lens")
	_sys_btn.name = "house_systems"
	_built_btn = _shell.add_button("As built", DesignerShell.SECONDARY, func() -> void: _open_systems(true),
		"Apply the plan, then show this house's wiring and plumbing where it really runs, in a true isometric")
	_built_btn.name = "house_as_built"
	_reset_btn = _shell.add_button("Put the map's house back", DesignerShell.DESTRUCTIVE, _on_reset_osm,
		"Delete this house and bring back the one the map had. Two clicks.")
	_reset_btn.name = "reset_osm"
	_reset_btn.visible = false
	var cancel := _shell.add_button("Cancel", DesignerShell.SECONDARY, close, "Close without applying")
	cancel.name = "cancel"


func _build_left() -> void:
	var box := _shell.left
	box.add_child(SectionHeader.make("Draw", "pencil"))
	var group := ButtonGroup.new()
	for t: Array in TOOL_DEFS:
		var b := Button.new()
		b.name = "tool_%s" % str(t[0])
		b.toggle_mode = true
		b.button_group = group
		b.text = "%s  (%s)" % [str(t[1]), OS.get_keycode_string(int(t[3]))]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		UiIcons.apply(b, str(t[2]), str(t[4]))
		UITheme.style_button(b)
		b.focus_mode = Control.FOCUS_NONE
		var id := str(t[0])
		b.pressed.connect(func() -> void: _set_tool(id))
		box.add_child(b)
		_tool_btns[id] = b
	box.add_child(SectionHeader.make("Storeys", "layers"))
	_storey_box = VBoxContainer.new()
	_storey_box.add_theme_constant_override("separation", 3)
	box.add_child(_storey_box)
	box.add_child(SectionHeader.make("View"))
	var dims := FormRow.check("", "Show lengths", func(on: bool) -> void:
		_canvas.show_dims = on
		_canvas.queue_redraw(), "The inside length of every wall", "show_dims")
	(dims.control as CheckBox).set_pressed_no_signal(true)
	box.add_child(dims)
	var below := FormRow.check("", "Storey below", func(on: bool) -> void:
		_canvas.show_below = on
		_canvas.queue_redraw(), "Show the storey below faintly", "show_below")
	(below.control as CheckBox).set_pressed_no_signal(true)
	box.add_child(below)
	_build_underlay_ui(box)


# --- the plan picture (underlay) -------------------------------------------------------

func _ul_button(id: String, text: String, tip: String, cb: Callable, parent: Control) -> Button:
	var b := Button.new()
	b.name = id
	b.text = text
	b.tooltip_text = tip
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(b)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _build_underlay_ui(box: VBoxContainer) -> void:
	box.add_child(SectionHeader.make("Your floor plan picture", "image"))
	_ul_note = Label.new()
	_ul_note.name = "underlay_note"
	_ul_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ul_note.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_ul_note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	box.add_child(_ul_note)
	_ul_button("underlay_load", "Load a picture…", "Pick a floor plan picture from this computer. It stays here.", _pick_underlay_file, box)
	_ul_aerial_btn = _ul_button("underlay_aerial", "Use the aerial photo", "Show the satellite picture round this house under the plan", use_aerial_underlay, box)
	_ul_scale_btn = _ul_button("underlay_scale", "Set the scale…", "Click both ends of a wall you know the length of, then type it", _toggle_ul_scale, box)
	_ul_scale_btn.toggle_mode = true
	_ul_len = LineEdit.new()
	_ul_len.name = "underlay_len"
	_ul_len.placeholder_text = "Length of that wall, m"
	_ul_len.visible = false
	_ul_len.text_submitted.connect(func(t: String) -> void: apply_underlay_length(t.to_float()))
	box.add_child(_ul_len)
	_ul_move_btn = _ul_button("underlay_move", "Move the picture", "Drag the picture to line it up with the walls", _toggle_ul_move, box)
	_ul_move_btn.toggle_mode = true
	var rot := HBoxContainer.new()
	rot.add_theme_constant_override("separation", 3)
	box.add_child(rot)
	_ul_button("underlay_rot_l", "⟲ 90°", "Turn the picture a quarter turn left", func() -> void: rotate_underlay(-90.0), rot)
	_ul_button("underlay_rot_r", "⟳ 90°", "Turn the picture a quarter turn right", func() -> void: rotate_underlay(90.0), rot)
	_ul_deg = LineEdit.new()
	_ul_deg.name = "underlay_deg"
	_ul_deg.placeholder_text = "degrees"
	_ul_deg.custom_minimum_size.x = 64
	_ul_deg.text_submitted.connect(func(t: String) -> void:
		rotate_underlay(t.to_float())
		_ul_deg.text = "")
	rot.add_child(_ul_deg)
	_ul_opacity = HSlider.new()
	_ul_opacity.name = "underlay_opacity"
	_ul_opacity.min_value = 0.05
	_ul_opacity.max_value = 1.0
	_ul_opacity.step = 0.05
	_ul_opacity.value = 0.5
	_ul_opacity.tooltip_text = "How strong the picture is"
	_ul_opacity.value_changed.connect(set_underlay_opacity)
	box.add_child(_ul_opacity)
	_ul_show = FormRow.check("", "Show the picture", func(on: bool) -> void: set_underlay_shown(on),
		"Hide or show it", "underlay_show")
	box.add_child(_ul_show)
	_ul_button("underlay_remove", "Remove the picture", "Take the picture off this storey", remove_underlay, box)
	_ul_dialog = FileDialog.new()
	_ul_dialog.use_native_dialog = true
	_ul_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_ul_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_ul_dialog.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp, *.bmp ; Pictures"])
	_ul_dialog.file_selected.connect(func(p: String) -> void: load_underlay_file(p))
	add_child(_ul_dialog)


func _pick_underlay_file() -> void:
	_ul_dialog.popup_centered_ratio(0.6)


func _ul_rec() -> Dictionary:
	return HouseDoc.underlay(_doc, _canvas.si)


## Plan bounds of the outer walls (where a new picture starts).
func _plan_box() -> Rect2:
	var loop := HouseDoc.footprint(_doc)
	if loop.size() < 3:
		return Rect2(0, 0, 10, 8)
	var r := Rect2(loop[0], Vector2.ZERO)
	for p in loop:
		r = r.expand(p)
	return r


func _ul_texture(file: String) -> Texture2D:
	if _ul_cache.has(file):
		return _ul_cache[file]
	var path := HouseDoc.underlay_path(file)
	if not FileAccess.file_exists(path):
		return null
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	var tex := ImageTexture.create_from_image(img)
	_ul_cache[file] = tex
	return tex


## Reads the doc's picture for the storey on screen into the canvas and the
## controls. Called after every edit and storey change.
func _sync_underlay() -> void:
	if _canvas == null:
		return
	var rec := _ul_rec()
	var tex: Texture2D = null
	var missing := false
	if not rec.is_empty():
		tex = _ul_texture(str(rec["file"]))
		missing = tex == null
	_canvas.set_underlay(tex, rec if tex != null else {})
	if _ul_note != null:
		if rec.is_empty():
			_ul_note.text = "No picture on this storey. Load your own, or use the aerial photo."
		elif missing:
			_ul_note.text = "Picture not on this computer: the file %s is missing here. The plan is fine." % str(rec["file"])
		else:
			_ul_note.text = ("The aerial photo is under the plan." if str(rec.get("kind")) == "aerial"
				else "Your picture is under the plan.")
		_ul_opacity.set_value_no_signal(float(rec.get("opacity", 0.5)))
		(_ul_show.control as CheckBox).set_pressed_no_signal(bool(rec.get("shown", true)))
		var has := tex != null
		_ul_scale_btn.disabled = not has
		_ul_move_btn.disabled = not has
		if not has:
			_ul_scale_btn.set_pressed_no_signal(false)
			_ul_move_btn.set_pressed_no_signal(false)
			_ul_len.visible = false


func underlay_record() -> Dictionary:
	return _ul_rec()


## Copies a picture file into the pictures folder (a PNG, at most 4096 px a side)
## and puts it under the plan. false when the file is not a picture.
func load_underlay_file(path: String) -> bool:
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		_say("That file is not a picture")
		return false
	var big := maxi(img.get_width(), img.get_height())
	if big > 4096:
		var f := 4096.0 / float(big)
		img.resize(maxi(int(img.get_width() * f), 1), maxi(int(img.get_height() * f), 1), Image.INTERPOLATE_BILINEAR)
	DirAccess.make_dir_recursive_absolute(HouseDoc.UNDERLAY_DIR)
	var base := _prop_id if _prop_id != "" else "new"
	var fname := "%s_%d.png" % [base, hash(path + str(img.get_size()) + str(Time.get_ticks_usec()))]
	if img.save_png(HouseDoc.underlay_path(fname)) != OK:
		_say("The picture could not be saved")
		return false
	_push_undo()
	var xf := HousePlanEdit.underlay_start(Vector2(img.get_size()), _plan_box())
	HouseDoc.set_underlay(_doc, _canvas.si, {"file": fname, "xf": xf, "opacity": 0.5, "shown": true, "kind": "picture"})
	_after_edit()
	_say("Picture loaded. Set its scale with two clicks on a wall you know the length of.")
	return true


## The aerial photo round the house, as the storey's picture.
func use_aerial_underlay(quiet: bool = false) -> bool:
	if _loader == null or _prop_id == "" or not _loader.has_method("house_aerial_underlay"):
		if not quiet:
			_say("The aerial photo is there once the house is placed on the map")
		return false
	var res: Dictionary = _loader.call("house_aerial_underlay", _prop_id)
	if not bool(res.get("ok", false)):
		if not quiet:
			_say(str(res.get("error", "No aerial photo here")))
		return false
	if not quiet:
		_push_undo()
	HouseDoc.set_underlay(_doc, _canvas.si, {"file": res["file"], "xf": res["xf"], "opacity": 0.55, "shown": true, "kind": "aerial"})
	if not quiet:
		_after_edit()
	return true


func _toggle_ul_scale() -> void:
	var on := _ul_scale_btn.button_pressed
	_ul_move_btn.set_pressed_no_signal(false)
	_canvas.set_underlay_mode("scale" if on else "")
	_ul_len.visible = on
	if on:
		_say("Click one end of a wall, then the other end")


func _toggle_ul_move() -> void:
	var on := _ul_move_btn.button_pressed
	_ul_scale_btn.set_pressed_no_signal(false)
	_ul_len.visible = false
	_canvas.set_underlay_mode("move" if on else "")
	if on:
		_say("Drag the picture to line it up")


## After two clicks (canvas.ul_picks): the picture takes the length typed. The
## first click stays where it is.
func apply_underlay_length(len_m: float) -> bool:
	var picks: Array = _canvas.ul_picks
	var rec := _ul_rec()
	if picks.size() < 2 or rec.is_empty():
		_say("Click both ends of a wall first")
		return false
	var m := HousePlanEdit.underlay_scale(picks[0], picks[1], len_m)
	if m <= 0.0:
		_say("Type the wall's length in metres")
		return false
	_push_undo()
	var r := rec.duplicate(true)
	r["xf"] = HousePlanEdit.underlay_with_scale(rec["xf"], picks[0], m)
	HouseDoc.set_underlay(_doc, _canvas.si, r)
	_canvas.set_underlay_mode("")
	_ul_scale_btn.set_pressed_no_signal(false)
	_ul_len.visible = false
	_ul_len.text = ""
	_after_edit()
	_say("Scale set")
	return true


func rotate_underlay(deg: float) -> void:
	var rec := _ul_rec()
	if rec.is_empty() or is_zero_approx(deg):
		return
	_push_undo()
	var r := rec.duplicate(true)
	r["xf"] = HousePlanEdit.underlay_rotate(rec["xf"], deg, _plan_box().get_center())
	HouseDoc.set_underlay(_doc, _canvas.si, r)
	_after_edit()


func set_underlay_opacity(v: float) -> void:
	var rec := _ul_rec()
	if rec.is_empty():
		return
	var r := rec.duplicate(true)
	r["opacity"] = v
	HouseDoc.set_underlay(_doc, _canvas.si, r)
	_canvas.ul_opacity = clampf(v, 0.05, 1.0)
	_canvas.queue_redraw()


func set_underlay_shown(on: bool) -> void:
	var rec := _ul_rec()
	if rec.is_empty():
		return
	var r := rec.duplicate(true)
	r["shown"] = on
	HouseDoc.set_underlay(_doc, _canvas.si, r)
	_canvas.ul_shown = on
	_canvas.queue_redraw()


func remove_underlay() -> void:
	if _ul_rec().is_empty():
		return
	_push_undo()
	HouseDoc.set_underlay(_doc, _canvas.si, {})
	_canvas.set_underlay_mode("")
	_after_edit()


func _build_centre() -> void:
	var col := _shell.centre
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 4)
	col.add_child(tabs)
	_tab_plan = Button.new()
	_tab_plan.name = "tab_plan"
	_tab_plan.text = "Plan"
	_tab_plan.toggle_mode = true
	_tab_plan.button_pressed = true
	_tab_plan.pressed.connect(func() -> void: set_tab(0))
	tabs.add_child(_tab_plan)
	_tab_3d = Button.new()
	_tab_3d.name = "tab_3d"
	_tab_3d.text = "3D"
	_tab_3d.toggle_mode = true
	_tab_3d.pressed.connect(func() -> void: set_tab(1))
	tabs.add_child(_tab_3d)
	_canvas = HousePlanCanvas.new()
	_canvas.name = "house_plan_canvas"
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas.custom_minimum_size = Vector2(300, 200)
	col.add_child(_canvas)
	_canvas.edit_begin.connect(_push_undo)
	_canvas.edit_cancelled.connect(_pop_undo)
	_canvas.changed.connect(func() -> void: _all_changed(false))
	_canvas.selection_changed.connect(func(_pk: Dictionary) -> void: _insp_dirty = true)
	_canvas.status.connect(_say)
	_canvas.name_requested.connect(_on_name_requested)
	_canvas.furnish_place.connect(_on_furnish_place)
	_canvas.furnish_move.connect(_on_furnish_move)
	_canvas.furnish_remove.connect(_on_furnish_remove)
	_svc = HouseServicesPanel.new(self)
	_canvas.service_place.connect(_svc.on_place)
	_canvas.service_picked.connect(_svc.on_picked)
	_canvas.service_remove.connect(_svc.on_remove)
	_canvas.furn_pick_changed.connect(func(pick: String) -> void:
		for k: String in _furn_btns:
			(_furn_btns[k] as Button).set_pressed_no_signal(k == pick))
	_canvas.furnish_selected.connect(func(_u: String) -> void: _insp_dirty = true)
	_canvas.tool_finished.connect(func() -> void: pass)
	_status = Label.new()
	_status.name = "plan_status"
	_status.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_status.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(_status)


## 0 = the plan, 1 = the house in 3D (built when first shown, rebuilt a
## moment after an edit while it is up).
func set_tab(i: int) -> void:
	_tab = i
	_tab_plan.set_pressed_no_signal(i == 0)
	_tab_3d.set_pressed_no_signal(i == 1)
	_canvas.visible = i == 0
	if i == 1:
		if _studio == null:
			_studio = StudioViewport.create({"ground": true, "size": Vector2i(960, 720), "fov": 48.0})
			_studio.name = "house_3d"
			_shell.centre.add_child(_studio)
			_shell.centre.move_child(_studio, 1)
			_build_view_strip()
		_studio.visible = true
		_rebuild_3d()
		_studio.frame_subject()
	elif _studio != null:
		_studio.visible = false


func _rebuild_3d() -> void:
	if _studio == null:
		return
	_studio.clear()
	var spec := HouseSync.apply_plan(_spec.duplicate(true), _doc)
	_house3d = BuildingBuilder.build_node(spec)
	_studio.holder.add_child(_house3d)
	_apply_view_mode()


# --- the 3D tab's views (Phase 4): walls up / cutaway / walls down / x-ray ----------

const VIEW_TIPS := [
	"The house as built, roof on",
	"Walls between you and the rooms drop to knee height as you turn the view",
	"Every wall at knee height: the whole floor at once",
	"Walls ghosted, wiring and pipes drawn through them in their service colours"]


func _build_view_strip() -> void:
	var strip := _studio.strip
	var group := ButtonGroup.new()
	_view_btns.clear()
	for i in HouseCut.MODE_IDS.size():
		var b := Button.new()
		b.name = "view_%s" % HouseCut.MODE_IDS[i]
		b.text = HouseCut.MODE_LABELS[i]
		b.toggle_mode = true
		b.button_group = group
		b.tooltip_text = VIEW_TIPS[i]
		b.focus_mode = Control.FOCUS_NONE
		UITheme.style_button(b)
		b.set_pressed_no_signal(i == _view_mode)
		var m := i
		b.pressed.connect(func() -> void: set_view_mode(m))
		strip.add_child(b)
		_view_btns.append(b)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strip.add_child(gap)
	var down := IconButton.make("chevron-down", "Look into the storey below", func() -> void: step_view_storey(-1))
	down.name = "view_storey_down"
	strip.add_child(down)
	_view_storey_lbl = Label.new()
	_view_storey_lbl.name = "view_storey_label"
	_view_storey_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_view_storey_lbl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	strip.add_child(_view_storey_lbl)
	var up := IconButton.make("chevron-up", "Look into the storey above", func() -> void: step_view_storey(1))
	up.name = "view_storey_up"
	strip.add_child(up)
	_sync_view_strip()


func view_mode() -> int:
	return _view_mode


## The house built in the 3D tab (null until the tab was shown).
func house_3d() -> Node3D:
	return _house3d


func set_view_mode(m: int) -> void:
	_view_mode = clampi(m, 0, HouseCut.MODE_IDS.size() - 1)
	_apply_view_mode()
	_sync_view_strip()
	_say(VIEW_TIPS[_view_mode])


## The storey the cut views look into is the one the plan edits.
func step_view_storey(d: int) -> void:
	var n := HouseDoc.count(_doc)
	var i := clampi(_canvas.si + d, 0, maxi(n - 1, 0))
	if i != _canvas.si:
		set_storey(i)


func _sync_view_strip() -> void:
	for i in _view_btns.size():
		(_view_btns[i] as Button).set_pressed_no_signal(i == _view_mode)
	if _view_storey_lbl != null:
		var n := HouseDoc.count(_doc)
		_view_storey_lbl.text = "Whole house" if _view_mode == HouseCut.UP else "Storey %d of %d" % [_canvas.si + 1, n]


func _apply_view_mode() -> void:
	if _studio == null or _house3d == null or not is_instance_valid(_house3d):
		return
	var old := _house3d.get_node_or_null("XrayRuns")
	if old != null:
		_house3d.remove_child(old)
		old.queue_free()
	var v := HouseView.set_mode(_house3d, _view_mode, -1 if _view_mode == HouseCut.UP else _canvas.si)
	_view_yaw = INF
	if v != null:
		v.update_from_camera(_studio.camera)
	if _view_mode == HouseCut.XRAY:
		_add_xray_runs()


## The placed house's service runs, drawn into the studio in their service
## colours over everything (the x-ray view). A house not placed yet has none.
func _add_xray_runs() -> void:
	if _prop_id == "" or _main == null:
		return
	var mgr := _main.get_node_or_null("ConduitManager") as ConduitManager
	var prop := PlacedPropRuntime.find_by_prop_id(_main, _prop_id)
	var view := ServiceLocator.graph()
	if mgr == null or prop == null or view == null or view.get("model") == null:
		return
	var root := HouseView.find_root(prop)
	if root == null:
		return
	var inv := root.global_transform.affine_inverse()
	var hm := HouseMesh.new()
	var top := HouseCut.storey_mode(HouseCut.XRAY, 0, _canvas.si, HouseDoc.count(_doc) - 1)
	var y_max := HouseDoc.storey_y(_doc, _canvas.si + 1) + 0.05 if top >= 0 else INF
	for c: Dictionary in HouseServices.connections_of(view.get("model") as GraphModel, _prop_id):
		var pts := mgr.run_corners(str(c.get("id", "")))
		if pts.size() < 2:
			continue
		var col := ServicePalette.color_for(c)
		for i in range(pts.size() - 1):
			var a := inv * pts[i]
			var b := inv * pts[i + 1]
			if minf(a.y, b.y) > y_max:
				continue
			hm.bar("runs", a, b, 0.035, 0.035, col)
	if not hm.has_surface("runs"):
		return
	var mi := MeshInstance3D.new()
	mi.name = "XrayRuns"
	mi.mesh = hm.to_mesh(["runs"])
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.no_depth_test = true
	mat.render_priority = 10
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta("studio_no_frame", true)
	_house3d.add_child(mi)


func studio() -> StudioViewport:
	return _studio


func _build_right() -> void:
	var box := _shell.right
	_summary = Label.new()
	_summary.name = "plan_summary"
	_summary.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_summary.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_summary)
	box.add_child(SectionHeader.make("Tool"))
	_opts_box = VBoxContainer.new()
	_opts_box.add_theme_constant_override("separation", 4)
	box.add_child(_opts_box)
	box.add_child(SectionHeader.make("Selected"))
	_insp_box = VBoxContainer.new()
	_insp_box.name = "inspector"
	_insp_box.add_theme_constant_override("separation", 4)
	box.add_child(_insp_box)
	box.add_child(SectionHeader.make("Checks", "circle-alert"))
	_checks_box = VBoxContainer.new()
	_checks_box.name = "checks"
	_checks_box.add_theme_constant_override("separation", 4)
	box.add_child(_checks_box)


func _say(t: String) -> void:
	if _status != null:
		_status.text = t


# --- tools ----------------------------------------------------------------------

func _set_tool(id: String) -> void:
	_canvas.set_tool(id)
	if id != "furnish":
		_canvas.set_furn_pick("")
		_canvas.furn_sel = ""
	if id != "services":
		_canvas.set_svc_pick("")
		_canvas.svc_sel = ""
		_canvas.svc_first = ""
		_canvas.svc_marks = []
	if _tool_btns.has(id):
		(_tool_btns[id] as Button).set_pressed_no_signal(true)
	_shell.set_mode("" if id == "select" else "%s · Esc to put it down" % _tool_label(id))
	_rebuild_tool_opts()
	_say(_canvas.tool_hint())


func tool_id() -> String:
	return _canvas.tool


func set_tool(id: String) -> void:
	_set_tool(id)


func _tool_label(id: String) -> String:
	for t: Array in TOOL_DEFS:
		if str(t[0]) == id:
			return str(t[1])
	return id


func _rebuild_tool_opts() -> void:
	for c in _opts_box.get_children():
		_opts_box.remove_child(c)
		c.queue_free()
	match _canvas.tool:
		"wall", "room":
			var t := FormRow.option("New walls", WALL_T, func(v: Variant) -> void: _canvas.wall_t = float(v),
				"How thick the next walls are", "wall_thickness")
			FormRow.select_meta(t.control as OptionButton, _canvas.wall_t)
			_opts_box.add_child(t)
			_hint("Type a length with the " + ("wall" if _canvas.tool == "wall" else "room") + " under way, then Enter: " +
				("12'6\" or 3.6m." if _canvas.tool == "wall" else "3.6 x 2.8m (inside)."))
		"door", "window", "opening":
			var tl := _canvas.tool
			var cur := float((_canvas.opening_opts[tl] as Dictionary).get("w", 0.0))
			if cur <= 0.0:
				cur = float(HousePlan._opening_defaults(tl)["w"])
			_opts_box.add_child(_len_edit("new_width", "Width", cur, func(v: float) -> void:
				(_canvas.opening_opts[tl] as Dictionary)["w"] = clampf(v, 0.3, 6.0)))
			if tl != "opening":
				var styles: Array = DOOR_STYLES if tl == "door" else WINDOW_STYLES
				var r := FormRow.option("Style", styles, func(v: Variant) -> void:
					(_canvas.opening_opts[tl] as Dictionary)["style"] = str(v), "", "new_style")
				FormRow.select_meta(r.control as OptionButton, str((_canvas.opening_opts[tl] as Dictionary).get("style", styles[0][0])))
				_opts_box.add_child(r)
		"name":
			var nm := FormRow.text_edit("Name", "Kitchen", func(t: String) -> void: _name_text = t, "", "name_text")
			(nm.control as LineEdit).text = _name_text
			_opts_box.add_child(nm)
			var ty := FormRow.option("Kind", ROOM_TYPES, func(v: Variant) -> void: _name_type = str(v), "", "name_type")
			FormRow.select_meta(ty.control as OptionButton, _name_type)
			_opts_box.add_child(ty)
		"stair":
			_stair_shape_rows(_canvas.stair_opts, func(k: String, v: Variant) -> void: _canvas.stair_opts[k] = v, "new_")
			_hint("Click where the first step starts. R turns it. The floor above opens over it by itself.")
		"void":
			_hint("Drag a rectangle. A room marked \"open to below\" does the same for a whole room.")
		"furnish":
			_build_furnish_palette()
		"services":
			_svc.palette(_opts_box)
			_svc.refresh_marks()
		_:
			_hint("")


# --- furnish --------------------------------------------------------------------

func _furn_btn(id: String, label: String, icon: String, tip: String, pick: String) -> Button:
	var b := Button.new()
	b.name = id
	b.text = label
	b.toggle_mode = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	UiIcons.apply(b, icon, tip)
	UITheme.style_button(b)
	b.focus_mode = Control.FOCUS_NONE
	b.set_pressed_no_signal(_canvas.furn_pick == pick)
	b.pressed.connect(func() -> void:
		_arm_furniture(pick if _canvas.furn_pick != pick else ""), CONNECT_DEFERRED)
	_furn_btns[pick] = b
	return b


func _build_furnish_palette() -> void:
	_furn_btns.clear()
	if _prop_id == "":
		_hint("Place the house first. Furniture stands in a placed house.")
		return
	var fx_types := {}
	for r: Dictionary in HouseRooms.rooms(_doc):
		var ft := HouseRooms.fixture_type(str(r["type"]))
		if ft != "":
			fx_types[ft] = true
	_opts_box.add_child(SectionHeader.make("Equipment"))
	for r: Dictionary in HouseModuleCatalog.ROWS:
		_opts_box.add_child(_furn_btn("mod_%s" % str(r["id"]), str(r["label"]), str(r["icon"]), str(r["tip"]),
			"module:%s" % str(r["id"])))
	_opts_box.add_child(SectionHeader.make("Furniture"))
	for r in HouseModuleCatalog.flat_rows():
		var rr: Dictionary = r
		_opts_box.add_child(_furn_btn("mod_%s" % str(rr["id"]), str(rr["label"]), str(rr["icon"]), str(rr["tip"]),
			"module:%s" % str(rr["id"])))
	for ft: String in ["kitchen", "dining", "laundry"]:
		_opts_box.add_child(SectionHeader.make("In a %s" % ft))
		for r: Dictionary in SpaceFixtureCatalog.rows_for(ft):
			_opts_box.add_child(_furn_btn("fx_%s" % str(r["id"]), str(r["label"]), str(r.get("icon", "box")),
				str(r.get("tip", "Goes in a %s. Name the room first (T)." % ft)), "fixture:%s" % str(r["id"])))
	_hint("Click a piece, then click in the plan. Its back leans on a wall. R turns it, Alt skips the wall.")


func _arm_furniture(pick: String) -> void:
	_canvas.set_furn_pick(pick)
	for k: String in _furn_btns:
		(_furn_btns[k] as Button).set_pressed_no_signal(k == pick)
	if pick != "":
		_say("Click in the plan to put it down · R turns it · Esc puts it away")


## Writes the plan into the house when it has changed since the last time, so
## the room props and furniture stand on what the plan shows.
func _ensure_applied() -> void:
	if _prop_id != "" and _doc.hash() != _applied_sig:
		apply()


func _on_furnish_place(pick: String, centre: Vector2, yaw: float) -> void:
	if _prop_id == "":
		_say("Place the house first")
		return
	_ensure_applied()
	_push_undo()
	var main := _main if _main != null else get_tree().current_scene
	var res: Dictionary
	if pick.begins_with("fixture:"):
		res = HouseSpaces.place_fixture(main, _prop_id, _doc, pick.substr(8), centre, yaw, _canvas.si)
	else:
		res = HouseSpaces.place_module(main, _prop_id, _doc, pick.substr(7), centre, yaw, _canvas.si)
	if not bool(res.get("ok", false)):
		_pop_undo()
		_say(str(res.get("error", "That did not work")))
		return
	_say("Put down")
	_refresh_furniture()
	_canvas.select_furn(str(res.get("uid", "")))


func _on_furnish_move(uid: String, centre: Vector2, yaw: float) -> void:
	var it := _canvas.furn_item(uid)
	if it.is_empty():
		return
	var main := _main if _main != null else get_tree().current_scene
	_push_undo()
	var res := HouseSpaces.move_item(main, _prop_id, _doc, it, centre, yaw)
	if not bool(res.get("ok", false)):
		_pop_undo()
		_say(str(res.get("error", "That did not work")))
	_refresh_furniture()


func _on_furnish_remove(uid: String) -> void:
	var it := _canvas.furn_item(uid)
	if it.is_empty():
		return
	var main := _main if _main != null else get_tree().current_scene
	_push_undo()
	HouseSpaces.remove_item(main, _prop_id, it, _doc)
	_canvas.select_furn("")
	_refresh_furniture()
	_say("Removed")


## Reads what stands in the house now: the plan draws it, the checks judge it.
func _refresh_furniture() -> void:
	if _prop_id == "" or _canvas == null:
		return
	var main := _main if _main != null else get_tree().current_scene
	var items := HouseSpaces.items(main, _prop_id, _doc)
	_canvas.furn_items = items
	_furn_problems = HouseRooms.checks(_doc, items, HouseSpaces.room_specs(main, _prop_id))
	var warn := {}
	for ch: Dictionary in _furn_problems:
		for u in ch.get("ids", []):
			warn[str(u)] = true
	_canvas.furn_warn = warn
	if _canvas.furn_sel != "" and _canvas.furn_item(_canvas.furn_sel).is_empty():
		_canvas.furn_sel = ""
	_dirty = true
	_insp_dirty = true
	_canvas.queue_redraw()


func furniture() -> Array:
	return _canvas.furn_items


func furniture_problems() -> Array:
	return _furn_problems


func _hint(t: String) -> void:
	if t.is_empty():
		return
	var l := Label.new()
	l.text = t
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(120, 0)
	l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	l.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	_opts_box.add_child(l)


func _on_name_requested(p: Vector2) -> void:
	var plan := _plan()
	var r := HousePlan.room_at(plan, p)
	if r.is_empty():
		_say("Click inside a room to name it")
		return
	var nm := _name_text.strip_edges()
	if nm == "":
		nm = _type_label(_name_type) if _name_type != "" else "Room"
	_push_undo()
	HousePlanEdit.name_room(plan, p, nm, _name_type)
	_say("%s named" % nm)
	_after_edit()


func _type_label(t: String) -> String:
	for r: Array in ROOM_TYPES:
		if str(r[0]) == t:
			return str(r[1])
	return t


# --- storeys --------------------------------------------------------------------

func storey() -> int:
	return _canvas.si


func set_storey(i: int) -> void:
	_canvas.set_storey(i)
	_all_changed()
	if _tab == 1:
		_apply_view_mode()
	_sync_view_strip()
	_say("Storey %d" % (i + 1))


func add_storey() -> void:
	_push_undo()
	var i := HousePlanEdit.add_storey(_doc)
	_canvas.set_storey(i)
	_say("Storey %d added as a copy of the one below. Each storey is edited on its own now." % (i + 1))
	_after_edit()


func remove_top_storey() -> void:
	var n := HouseDoc.count(_doc)
	if n < 2:
		return
	_push_undo()
	HouseDoc.remove_storey(_doc, n - 1)
	_canvas.set_storey(mini(_canvas.si, n - 2))
	_after_edit()


func _rebuild_storeys() -> void:
	for c in _storey_box.get_children():
		_storey_box.remove_child(c)
		c.queue_free()
	var n := HouseDoc.count(_doc)
	var group := ButtonGroup.new()
	for i in n:
		var b := Button.new()
		b.name = "storey_%d" % i
		b.toggle_mode = true
		b.button_group = group
		b.text = "Storey %d%s" % [i + 1, " (ground)" if i == 0 else ""]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		UITheme.style_button(b)
		b.focus_mode = Control.FOCUS_NONE
		b.set_pressed_no_signal(i == _canvas.si)
		var idx := i
		b.pressed.connect(func() -> void: set_storey(idx))
		_storey_box.add_child(b)
	var add := Button.new()
	add.name = "add_storey"
	add.text = "Add storey (copy up)"
	UiIcons.apply(add, "plus", "A new storey on top that starts as a copy of the one below; then edit it on its own")
	UITheme.style_button(add)
	add.focus_mode = Control.FOCUS_NONE
	add.pressed.connect(add_storey, CONNECT_DEFERRED)
	_storey_box.add_child(add)
	if n > 1:
		var rm := Button.new()
		rm.name = "remove_storey"
		rm.text = "Remove top storey"
		UiIcons.apply(rm, "trash-2", "Take the top storey away (Ctrl+Z brings it back)")
		UITheme.style_button(rm)
		rm.focus_mode = Control.FOCUS_NONE
		rm.pressed.connect(remove_top_storey, CONNECT_DEFERRED)
		_storey_box.add_child(rm)


# --- document -------------------------------------------------------------------

func _plan() -> Dictionary:
	return HouseDoc.storey(_doc, _canvas.si)


## The furniture half of an undo entry: {} until a house stands (nothing to restore).
func _furn_snap() -> Dictionary:
	if _prop_id == "":
		return {}
	var main := _main if _main != null else get_tree().current_scene
	return HouseSpaces.snapshot(main, _prop_id)


func _entry() -> Dictionary:
	return {"doc": _doc.duplicate(true), "furn": _furn_snap()}


func _push_undo() -> void:
	_undo.append(_entry())
	if _undo.size() > UNDO_LIMIT:
		_undo.pop_front()
	_redo.clear()
	_sync_undo()


func _pop_undo() -> void:
	if not _undo.is_empty():
		_undo.pop_back()
	_sync_undo()


func _sync_undo() -> void:
	_shell.set_undo_state(not _undo.is_empty(), not _redo.is_empty())


func undo() -> void:
	if _undo.is_empty():
		return
	_canvas.cancel_draft()
	_redo.append(_entry())
	_restore_entry(_undo.pop_back())


func redo() -> void:
	if _redo.is_empty():
		return
	_canvas.cancel_draft()
	_undo.append(_entry())
	_restore_entry(_redo.pop_back())


## Brings the doc back, and the furniture too when it differs from now.
func _restore_entry(e: Dictionary) -> void:
	var furn: Dictionary = e.get("furn", {})
	_set_doc(e["doc"])
	if furn.is_empty() or _prop_id == "":
		return
	if furn.hash() != _furn_snap().hash():
		_ensure_applied()
		var main := _main if _main != null else get_tree().current_scene
		HouseSpaces.restore(main, _prop_id, _doc, furn)
		_refresh_furniture()


func _set_doc(d: Dictionary) -> void:
	_doc = d
	_canvas.doc = _doc
	_canvas.si = clampi(_canvas.si, 0, HouseDoc.count(_doc) - 1)
	_canvas.sel = {}
	_sync_undo()
	_all_changed()


func _after_edit() -> void:
	_canvas.refresh()
	_all_changed()


func _all_changed(rebuild_storeys: bool = true) -> void:
	_dirty = true
	_dirty3d = true
	_insp_dirty = true
	_sync_underlay()
	if rebuild_storeys:
		_rebuild_storeys()
	_sync_undo()


func _process(delta: float) -> void:
	if not _active:
		return
	_dirty_t += delta
	if _tab == 1 and _studio != null and _view_mode == HouseCut.CUT and not is_equal_approx(_studio.yaw, _view_yaw):
		# the cut set follows the orbit, but only when the view crosses a sector
		_view_yaw = _studio.yaw
		var hv := HouseView.of(_house3d) if _house3d != null and is_instance_valid(_house3d) else null
		if hv != null:
			hv.update_from_camera(_studio.camera)
	if _tab == 1 and _dirty3d and _studio != null:
		_t3d += delta
		if _t3d > 0.3:
			_t3d = 0.0
			_dirty3d = false
			_rebuild_3d()
	if (_dirty or _insp_dirty) and _dirty_t > 0.12:
		_dirty_t = 0.0
		_refresh_panels()


func _refresh_panels() -> void:
	if _dirty:
		_refresh_summary()
		_refresh_checks()
	if _insp_dirty:
		_rebuild_inspector()
	_dirty = false
	_insp_dirty = false


## Rebuilds the panels now (checks use it after an edit).
func flush() -> void:
	_refresh_panels()
	_rebuild_storeys()


func _refresh_summary() -> void:
	var plan := _plan()
	var rooms := HousePlan.rooms(plan)
	var area := 0.0
	for r: Dictionary in rooms:
		area += float(r["net_area"])
	_summary.text = I18n.f("Storey {n} of {total}: {rooms} rooms, {area} inside", {
		"n": _canvas.si + 1, "total": HouseDoc.count(_doc), "rooms": rooms.size(),
		"area": HousePlanEdit.format_area(area)})


func _refresh_checks() -> void:
	for c in _checks_box.get_children():
		_checks_box.remove_child(c)
		c.queue_free()
	var found := HouseDoc.check(_doc)
	found.append_array(_furn_problems)
	var errors := 0
	var warns := 0
	for ch: Dictionary in found:
		if str(ch["level"]) == "error":
			errors += 1
		else:
			warns += 1
		var l := Label.new()
		l.text = str(ch["text"])
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(120, 0)
		l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		l.add_theme_color_override("font_color", UITheme.C_ERROR if str(ch["level"]) == "error" else UITheme.C_WARN)
		_checks_box.add_child(l)
	if found.is_empty():
		var ok := Label.new()
		ok.text = "The plan checks out."
		ok.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		ok.add_theme_color_override("font_color", UITheme.C_OK)
		_checks_box.add_child(ok)
		_shell.set_badge("Checks pass", "ok")
	elif errors > 0:
		_shell.set_badge(UiText.count(errors, "problem") + " to fix", "error")
	else:
		_shell.set_badge(UiText.count(warns, "warning"), "warn")


# --- inspector ------------------------------------------------------------------

func _rebuild_inspector() -> void:
	for c in _insp_box.get_children():
		_insp_box.remove_child(c)
		c.queue_free()
	var sel := _canvas.sel
	var plan := _plan()
	if _canvas.tool == "services":
		if _canvas.svc_sel != "":
			_svc.inspector(_insp_box)
		else:
			_hint_insp("Click a fixture to see its circuit, its runs and what it carries.")
		return
	if _canvas.furn_sel != "":
		_insp_furniture(_canvas.furn_sel)
		return
	match str(sel.get("kind", "")):
		"wall":
			if (plan["walls"] as Dictionary).has(str(sel["id"])):
				_insp_wall(plan, str(sel["id"]))
		"opening":
			if (plan["openings"] as Dictionary).has(str(sel["id"])):
				_insp_opening(plan, str(sel["id"]))
		"room":
			var r := HousePlanEdit.room_by_key(plan, str(sel["id"]))
			if not r.is_empty():
				_insp_room(plan, r)
		"node":
			if (plan["nodes"] as Dictionary).has(str(sel["id"])):
				var p := HousePlan.pos(plan, str(sel["id"]))
				_insp_box.add_child(KVRow.make("Corner", "%s, %s" % [HousePlanEdit.format_length(p.x), HousePlanEdit.format_length(p.y)]))
				_insp_box.add_child(KVRow.make("Walls", str(HousePlan.walls_at(plan, str(sel["id"])).size())))
				_insp_box.add_child(KVRow.make("Joint", HousePlan.join_kind(plan, str(sel["id"]))))
		"stair":
			if not HouseDoc.stair(_doc, str(sel["id"])).is_empty():
				_insp_stair(str(sel["id"]))
		"void":
			_insp_box.add_child(KVRow.make("Open to below", "Delete removes it"))
		_:
			_hint_insp("Nothing selected. Click a wall, a door, a room or a stair.")
	if not _insp_box.get_children().is_empty() and not sel.is_empty():
		var del := Button.new()
		del.name = "ins_delete"
		del.text = "Delete"
		UiIcons.apply(del, "trash-2", "Delete the selected thing (Delete)")
		UITheme.style_button(del)
		del.focus_mode = Control.FOCUS_NONE
		del.pressed.connect(func() -> void: _canvas.delete_selected(), CONNECT_DEFERRED)
		_insp_box.add_child(del)


func _insp_furniture(uid: String) -> void:
	var it := _canvas.furn_item(uid)
	if it.is_empty():
		_hint_insp("Nothing selected.")
		return
	_insp_box.add_child(KVRow.make("Piece", str(it["label"])))
	var room := HouseRooms.room_at(_doc, int(it["storey"]), it["centre"])
	_insp_box.add_child(KVRow.make("Room", str(room.get("name", "")) if not room.is_empty() and str(room.get("name", "")) != "" else "(none)"))
	_insp_box.add_child(KVRow.make("Facing", "%d°" % int(round(float(it["yaw"])))))
	if bool(_canvas.furn_warn.get(uid, false)):
		for ch: Dictionary in _furn_problems:
			if (ch.get("ids", []) as Array).has(uid):
				var l := Label.new()
				l.text = str(ch["text"])
				l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				l.custom_minimum_size = Vector2(120, 0)
				l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
				l.add_theme_color_override("font_color", UITheme.C_WARN)
				_insp_box.add_child(l)
	var turn := Button.new()
	turn.name = "furn_turn"
	turn.text = "Turn (R)"
	UiIcons.apply(turn, "rotate-cw", "Turn a quarter turn")
	UITheme.style_button(turn)
	turn.focus_mode = Control.FOCUS_NONE
	turn.pressed.connect(func() -> void: _canvas.furnish_turn(90.0), CONNECT_DEFERRED)
	_insp_box.add_child(turn)
	var del := Button.new()
	del.name = "furn_remove"
	del.text = "Remove"
	UiIcons.apply(del, "trash-2", "Take it out of the house (Delete)")
	UITheme.style_button(del)
	del.focus_mode = Control.FOCUS_NONE
	del.pressed.connect(func() -> void: _on_furnish_remove(uid), CONNECT_DEFERRED)
	_insp_box.add_child(del)


func _hint_insp(t: String) -> void:
	var l := Label.new()
	l.text = t
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(120, 0)
	l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	l.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	_insp_box.add_child(l)


## A row where a length is typed in any form (3.6m, 12'6").
func _len_edit(id: String, label: String, value_m: float, cb: Callable, tip: String = "") -> FormRow:
	var e := LineEdit.new()
	e.text = HousePlanEdit.format_length(value_m)
	e.select_all_on_focus = true
	var submit := func(t: String) -> void:
		var v := HousePlanEdit.parse_length(t)
		if is_nan(v):
			e.text = HousePlanEdit.format_length(value_m)
			_say("That is not a length. Try 3.6m or 12'6\"")
			return
		if absf(v - value_m) < 0.0005:
			e.text = HousePlanEdit.format_length(value_m)
			return
		cb.call(v)
	e.text_submitted.connect(submit)
	e.focus_exited.connect(func() -> void: submit.call(e.text))
	return FormRow.make(label, e, tip, "", id)


func _edit_then(fn: Callable) -> void:
	_push_undo()
	fn.call()
	_after_edit()


func _insp_wall(plan: Dictionary, wid: String) -> void:
	var w: Dictionary = plan["walls"][wid]
	_insp_box.add_child(_len_edit("ins_len_inside", "Inside length", HousePlanEdit.wall_inside_len(plan, wid),
		func(v: float) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_wall_length(_plan(), wid, v, "a", "inside")),
		"Between the wall faces, as a tape in the room reads it. The far end moves."))
	_insp_box.add_child(_len_edit("ins_len_centre", "Centre line", HousePlan.wall_len(plan, wid),
		func(v: float) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_wall_length(_plan(), wid, v, "a", "centre")),
		"Along the middle of the wall"))
	var th := FormRow.option("Thickness", WALL_T, func(v: Variant) -> void:
		_edit_then(func() -> void: HousePlanEdit.set_wall(_plan(), wid, {"t": float(v)})), "", "ins_thick")
	FormRow.select_meta(th.control as OptionButton, snappedf(float(w["t"]), 0.001))
	_insp_box.add_child(th)
	_insp_box.add_child(_len_edit("ins_height", "Height", float(w["h"]), func(v: float) -> void:
		_edit_then(func() -> void: HousePlanEdit.set_wall(_plan(), wid, {"h": v}))))
	var ex := FormRow.check("Outside wall", "On the outside of the house", func(on: bool) -> void:
		_edit_then(func() -> void: HousePlanEdit.set_wall(_plan(), wid, {"ext": on})), "", "ins_ext")
	(ex.control as CheckBox).set_pressed_no_signal(bool(w.get("ext", false)))
	_insp_box.add_child(ex)
	_insp_box.add_child(KVRow.make("Doors, windows", str(HousePlan.openings_on(plan, wid).size())))


func _insp_opening(plan: Dictionary, oid: String) -> void:
	var o: Dictionary = plan["openings"][oid]
	var typ := str(o["type"])
	var tr := FormRow.option("Type", [["door", "Door"], ["window", "Window"], ["opening", "Doorway"]], func(v: Variant) -> void:
		_edit_then(func() -> void:
			var d := HousePlan._opening_defaults(str(v))
			HousePlanEdit.set_opening(_plan(), oid, {"type": str(v), "h": d["h"], "sill": d["sill"],
				"style": d["style"], "swing": d["swing"]})), "", "ins_type")
	FormRow.select_meta(tr.control as OptionButton, typ)
	_insp_box.add_child(tr)
	if typ != "opening":
		var styles: Array = DOOR_STYLES if typ == "door" else WINDOW_STYLES
		var st := FormRow.option("Style", styles, func(v: Variant) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_opening(_plan(), oid, {"style": str(v)})), "", "ins_style")
		FormRow.select_meta(st.control as OptionButton, str(o["style"]))
		_insp_box.add_child(st)
	_insp_box.add_child(_len_edit("ins_w", "Width", float(o["w"]), func(v: float) -> void:
		_edit_then(func() -> void:
			if not HousePlanEdit.set_opening(_plan(), oid, {"w": v}):
				_say("It does not fit there"))))
	_insp_box.add_child(_len_edit("ins_h", "Height", float(o["h"]), func(v: float) -> void:
		_edit_then(func() -> void: HousePlanEdit.set_opening(_plan(), oid, {"h": v}))))
	if typ == "window":
		_insp_box.add_child(_len_edit("ins_sill", "Sill height", float(o["sill"]), func(v: float) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_opening(_plan(), oid, {"sill": v}))))
	if typ == "door":
		var sw := FormRow.option("Hinge", [["l", "Near end"], ["r", "Far end"]], func(v: Variant) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_opening(_plan(), oid, {"swing": str(v)})), "", "ins_swing")
		FormRow.select_meta(sw.control as OptionButton, str(o["swing"]))
		_insp_box.add_child(sw)
		var fl := FormRow.check("Opens", "Other side", func(on: bool) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_opening(_plan(), oid, {"flip": on})), "", "ins_flip")
		(fl.control as CheckBox).set_pressed_no_signal(bool(o["flip"]))
		_insp_box.add_child(fl)


func _insp_room(plan: Dictionary, r: Dictionary) -> void:
	var tag := str(r.get("tag", ""))
	var key := HousePlanEdit.room_key(r)
	var centre: Vector2 = r["centroid"]
	var ensure := func() -> String:
		var t := tag
		if t == "":
			var q: Vector2 = centre
			if not Geometry2D.is_point_in_polygon(q, r["poly"]):
				q = (r["net"] as PackedVector2Array)[0].lerp((r["net"] as PackedVector2Array)[2 % (r["net"] as PackedVector2Array).size()], 0.5)
			t = HousePlanEdit.name_room(_plan(), q, "", "")
		return t
	var nm := FormRow.text_edit("Name", "Kitchen", func(_t: String) -> void: pass, "", "ins_name")
	var ne := nm.control as LineEdit
	ne.text = str(r.get("name", ""))
	var commit_name := func(t: String) -> void:
		if t == str(r.get("name", "")):
			return
		_edit_then(func() -> void:
			var id: String = ensure.call()
			HousePlanEdit.set_room(_plan(), id, {"name": t.strip_edges()}))
	ne.text_submitted.connect(commit_name)
	ne.focus_exited.connect(func() -> void: commit_name.call(ne.text))
	_insp_box.add_child(nm)
	var ty := FormRow.option("Kind", ROOM_TYPES, func(v: Variant) -> void:
		_edit_then(func() -> void:
			var id: String = ensure.call()
			HousePlanEdit.set_room(_plan(), id, {"type": str(v)})), "", "ins_rtype")
	FormRow.select_meta(ty.control as OptionButton, str(r.get("type", "")))
	_insp_box.add_child(ty)
	var fl := FormRow.option("Floor", FLOORS, func(v: Variant) -> void:
		_edit_then(func() -> void:
			var id: String = ensure.call()
			HousePlanEdit.set_room(_plan(), id, {"floor": str(v)})), "", "ins_floor")
	FormRow.select_meta(fl.control as OptionButton, str(r.get("floor", "")))
	_insp_box.add_child(fl)
	var pa := FormRow.option("Paint", PAINTS, func(v: Variant) -> void:
		_edit_then(func() -> void:
			var id: String = ensure.call()
			HousePlanEdit.set_room(_plan(), id, {"paint": str(v)})), "", "ins_paint")
	FormRow.select_meta(pa.control as OptionButton, str(r.get("paint", "")))
	_insp_box.add_child(pa)
	if _canvas.si > 0:
		var op := FormRow.check("Floor", "Open to the storey below", func(on: bool) -> void:
			_edit_then(func() -> void:
				var id: String = ensure.call()
				HousePlanEdit.set_room(_plan(), id, {"open": on})), "", "ins_open")
		(op.control as CheckBox).set_pressed_no_signal(bool(r.get("open", false)))
		_insp_box.add_child(op)
	_insp_box.add_child(KVRow.make("Area", HousePlanEdit.format_area(float(r["net_area"]))))
	if key == "":
		return


func _stair_shape_rows(rec: Dictionary, set_cb: Callable, prefix: String) -> void:
	var shapes: Array = []
	for s: String in HouseStair.SHAPES:
		shapes.append([s, s.capitalize() if s != "l" and s != "u" else s.to_upper() + " shape"])
	var sh := FormRow.option("Shape", shapes, func(v: Variant) -> void: set_cb.call("shape", str(v)), "", prefix + "shape")
	FormRow.select_meta(sh.control as OptionButton, str(rec.get("shape", "straight")))
	var parent: VBoxContainer = _opts_box if prefix == "new_" else _insp_box
	parent.add_child(sh)
	var tn := FormRow.option("Turns", [["left", "Left going up"], ["right", "Right going up"]], func(v: Variant) -> void:
		set_cb.call("turn", str(v)), "", prefix + "turn")
	FormRow.select_meta(tn.control as OptionButton, str(rec.get("turn", "left")))
	parent.add_child(tn)
	parent.add_child(_len_edit(prefix + "width", "Width", float(rec.get("width_m", HouseStair.WIDTH_M)), func(v: float) -> void:
		set_cb.call("width_m", v)))
	var yaw := FormRow.spin("Direction", -360.0, 360.0, 15.0, "°", func(v: float) -> void: set_cb.call("yaw_deg", v), "", prefix + "yaw")
	(yaw.control as SpinBox).set_value_no_signal(float(rec.get("yaw_deg", 0.0)))
	parent.add_child(yaw)


func _insp_stair(sid: String) -> void:
	var st := HouseDoc.stair(_doc, sid)
	_stair_shape_rows(st, func(k: String, v: Variant) -> void:
		_edit_then(func() -> void: HousePlanEdit.set_stair(_doc, sid, {k: v})), "ins_")
	if str(st["shape"]) == "spiral":
		_insp_box.add_child(_len_edit("ins_radius", "Radius", float(st["radius_m"]), func(v: float) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_stair(_doc, sid, {"radius_m": v}))))
	var sol := HouseDoc.stair_solved(_doc, sid)
	_insp_box.add_child(KVRow.make("Steps", "%d at %s" % [int(sol["n"]), HousePlanEdit.format_length(float(sol["riser"]))]))
	var rot := Button.new()
	rot.name = "ins_rotate"
	rot.text = "Turn 90°"
	UiIcons.apply(rot, "rotate-cw", "Turn the stair a quarter turn (R)")
	UITheme.style_button(rot)
	rot.focus_mode = Control.FOCUS_NONE
	rot.pressed.connect(func() -> void: rotate_stair(sid, 90.0), CONNECT_DEFERRED)
	_insp_box.add_child(rot)


func rotate_stair(sid: String, deg: float) -> void:
	var st := HouseDoc.stair(_doc, sid)
	if st.is_empty():
		return
	_edit_then(func() -> void:
		HousePlanEdit.set_stair(_doc, sid, {"yaw_deg": fposmod(float(st["yaw_deg"]) + deg, 360.0)}))


# --- keys -----------------------------------------------------------------------

func _unhandled_key_input(e: InputEvent) -> void:
	if not _active or not (e is InputEventKey):
		return
	var k := e as InputEventKey
	if not k.pressed:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return
	if _canvas.handle_key(k):
		get_viewport().set_input_as_handled()
		return
	if k.ctrl_pressed:
		if k.keycode == KEY_Z:
			if k.shift_pressed:
				redo()
			else:
				undo()
			get_viewport().set_input_as_handled()
		elif k.keycode == KEY_Y:
			redo()
			get_viewport().set_input_as_handled()
		return
	if k.keycode == KEY_ESCAPE:
		if _canvas.tool != "select":
			_set_tool("select")
			get_viewport().set_input_as_handled()
		elif not _canvas.sel.is_empty():
			_canvas.select({})
			get_viewport().set_input_as_handled()
		return
	if k.keycode == KEY_DELETE or k.keycode == KEY_BACKSPACE:
		if _canvas.delete_selected():
			get_viewport().set_input_as_handled()
		return
	if k.keycode == KEY_F:
		_canvas.fit()
		get_viewport().set_input_as_handled()
		return
	if k.keycode == KEY_PAGEUP and _canvas.si < HouseDoc.count(_doc) - 1:
		set_storey(_canvas.si + 1)
		get_viewport().set_input_as_handled()
		return
	if k.keycode == KEY_PAGEDOWN and _canvas.si > 0:
		set_storey(_canvas.si - 1)
		get_viewport().set_input_as_handled()
		return
	if k.keycode == KEY_R and (_canvas.tool == "stair" or str(_canvas.sel.get("kind", "")) == "stair"):
		if str(_canvas.sel.get("kind", "")) == "stair":
			rotate_stair(str(_canvas.sel["id"]), -90.0 if k.shift_pressed else 90.0)
		else:
			_canvas.stair_opts["yaw_deg"] = fposmod(float(_canvas.stair_opts.get("yaw_deg", 0.0)) + 90.0, 360.0)
			_canvas.queue_redraw()
		get_viewport().set_input_as_handled()
		return
	for t: Array in TOOL_DEFS:
		if int(t[3]) == k.keycode:
			_set_tool(str(t[0]))
			get_viewport().set_input_as_handled()
			return


# --- apply ----------------------------------------------------------------------

## Writes the plan into the house. A placed house stays open after; a new
## design goes to the placement ghost and the designer closes.
func apply() -> Dictionary:
	_canvas.cancel_draft()
	var spec := HouseSync.apply_plan(_spec, _doc)
	_spec = spec
	if _prop_id != "":
		var main := _main if _main != null else get_tree().current_scene
		PlacedPropService.update_prop_record(main, _prop_id, {"building_spec": spec.duplicate(true)}, true)
		_applied_sig = _doc.hash()
		HouseSpaces.sync(main, _prop_id, _doc)
		_refresh_furniture()
		_say("Applied: the house follows the plan")
	elif _loader != null and _loader.has_method("begin_building_placement"):
		applied.emit(spec)
		_loader.call("begin_building_placement", spec.duplicate(true))
		close()
		return spec
	applied.emit(spec)
	return spec


## Two clicks: the first arms it, the second deletes the plan house and brings the
## map's building back.
func _on_reset_osm() -> void:
	if not _reset_armed:
		_reset_armed = true
		_reset_btn.text = "Really put it back?"
		_say("Click again to delete this house and bring back the map's")
		return
	var pid := _prop_id
	var loader := _loader
	close()
	if loader != null and loader.has_method("restore_osm_house"):
		loader.call("restore_osm_house", pid)


## Apply, close, and open the graph on this house's systems alone (the Process lens;
## `built` = As built, framed on the house). Says so when the house has none yet.
func _open_systems(built: bool) -> void:
	var pid := _prop_id
	if pid == "":
		return
	var main := _main if _main != null else get_tree().current_scene
	apply()
	var sgv := HouseServices.view(main)
	if sgv == null or not sgv.has_method("open_process_scoped") 			or HouseServices.scope_ids(main, pid).is_empty():
		_say("This house has no wiring or plumbing yet: use the Services tool first")
		return
	close()
	sgv.call("open_process_scoped", pid, built)


func _open_exterior() -> void:
	var pid := _prop_id
	var loader := _loader
	if pid == "" or loader == null:
		return
	apply()
	close()
	if loader.has_method("open_building_builder_for_prop"):
		loader.call("open_building_builder_for_prop", pid)
