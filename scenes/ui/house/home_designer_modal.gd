class_name HomeDesignerModal
extends Control

## The Home designer (F-043 Phase 2): the plan view of a house. Left: the
## tools and the storeys. Centre: the plan (HousePlanCanvas). Right: the tool's
## options, the selected thing and the checks. Footer: Apply writes the plan
## into the house (HouseSync.apply_plan) and the shell and massing follow.
##
## Open it with HomeDesignerModal.open_for(tree, {target, loader}) where target
## is {kind: "prop", prop_id} (a placed house; written back on Apply) or
## {kind: "osm", building_idx} (a street house: its look is written to the
## style layer, and "Draw the floor plan" turns it into a placed house) or
## {kind: "new", spec?} (handed to the placement ghost). The old
## {spec, prop_id, loader} form still works. A house with no floor plan gets
## the Look rows and the facade tools, and one button to draw its plan.
##
## F-057: one window for every house. The right column also carries the Look
## rows (HouseLookPanel) and the facade tools (HouseFacadeTool) that used to
## live in the Building Builder.
##
## Every edit rule is in HousePlanEdit. Undo is whole-state snapshots
## ({spec, doc, furn}), look edits included.

signal applied(spec: Dictionary)

const MODAL_NAME := "home_designer"
const WANT := Vector2(1640, 980)
const UNDO_LIMIT := 200
const LAYER_NAME := "HomeDesignerLayer"
const STUDIO_EXTENT_M := 400.0          ## the flat 2 x 2 DEM a street house is built on in the studio
const STUDIO_FRAME_PAD := 0.92     ## the house fills the 3D tab (the kit's 1.25 left it a third of the view)
const TOOL_DEFS := [
	["select", "Select", "mouse-pointer-2", KEY_V, "Pick things, drag corners, walls, doors and stairs"],
	["wall", "Wall", "pencil", KEY_W, "Draw walls: click, click. Type a length and Enter."],
	["room", "Room", "square-dashed", KEY_R, "Drag a room by its inside corners, or type 3.6 x 2.8"],
	["zone", "Space", "scan", KEY_A, "Mark a space by its use inside a room, with no walls (a kitchen in an open plan): drag a rectangle, or click its corners"],
	["door", "Door", "arrow-right", KEY_D, "Put a door on a wall"],
	["window", "Window", "layout-grid", KEY_N, "Put a window on a wall"],
	["opening", "Opening", "minus", KEY_O, "A doorway with no door"],
	["fireplace", "Fireplace", "flame", KEY_C, "Put a fireplace in a wall. Click the side it opens on; a thick wall can be open on both"],
	["name", "Name room", "map-pin", KEY_T, "Click a room to name it"],
	["measure", "Measure", "ruler", KEY_M, "Click two points; a wall face snaps to the face"],
	["void", "Open to below", "layers", KEY_H, "Cut the floor open to the storey below"],
	["vault", "Open to above", "sunrise", KEY_NONE, "Mark an area of the top storey whose ceiling follows the roof: a vaulted ceiling over part of a room (no key: use the button)"],
	["stair", "Stair", "trending-up", KEY_S, "Place a stair up to the next storey"],
	["furnish", "Furnish", "package", KEY_U, "Put furniture and equipment in the house"],
	["services", "Services", "zap", KEY_E, "Outlets, lights, taps and drains, and the wires and pipes between them"],
	["roof", "Roof", "house", KEY_NONE, "Edit the roof's ridges, ends, pitches and dormers (no key: use the button)"],
	["outside", "Outside", "trees", KEY_NONE, "Decks, porches, pergolas and their stairs and rails (no key: use the button)"],
	["delete", "Delete", "trash-2", KEY_X, "Click a thing to delete it"],
]
## Tools that stay tools (a click or drag is the tool's own gesture): Esc stops them from anywhere.
const DRAW_TOOLS := ["wall", "room", "zone", "door", "window", "opening", "fireplace", "name", "measure", "void", "vault", "stair", "roof", "outside", "delete"]
const ROOM_TYPES := [["", "(none)"], ["living", "Living"], ["kitchen", "Kitchen"], ["dining", "Dining"],
	["bedroom", "Bedroom"], ["bathroom", "Bathroom"], ["office", "Office"], ["hall", "Hall"],
	["utility", "Utility"], ["storage", "Storage"], ["garage", "Garage"], ["laundry", "Laundry"],
	["workshop", "Workshop"], ["power", "Power room"], ["server", "Server room"], ["other", "Other"]]
## A space's uses: the room kinds without "(none)".
const SPACE_TYPES := [["living", "Living"], ["kitchen", "Kitchen"], ["dining", "Dining"],
	["bedroom", "Bedroom"], ["bathroom", "Bathroom"], ["office", "Office"], ["hall", "Hall"],
	["utility", "Utility"], ["storage", "Storage"], ["laundry", "Laundry"], ["workshop", "Workshop"], ["other", "Other"]]
const FIRE_SURROUNDS := [["stone", "Stone"], ["brick", "Brick"], ["plaster", "Plaster"]]
const FLOORS := [["", "Default"], ["wood", "Wood"], ["tile", "Tile"], ["carpet", "Carpet"], ["concrete", "Concrete"], ["stone", "Stone"], ["pine", "Pine boards"], ["tile_beige", "Beige tile"]]
const PAINTS := [["", "Default"], ["white", "White"], ["cream", "Cream"], ["grey", "Grey"], ["blue", "Blue"], ["green", "Green"], ["yellow", "Yellow"], ["beige", "Beige"], ["sage", "Sage green"]]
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
var _edit3d: House3DEdit = null         ## selecting and moving in the 3D tab (phase 5)
var _handles: HouseHandleOverlay = null ## the resize handles over the studio (phase 6)
var _furn_prev: HouseFurnishPreview = null
var _sel: Dictionary = {}               ## the shared selection {kind, id, storey}
var _t3d := 0.0
var _dirty3d := false
var _prop_id := ""
var _loader: Node = null
var _main: Node = null
var _undo: Array = []
var _redo: Array = []
var _applied_sig := 0
var _furn_problems: Array = []
var _drop: HouseFurnDrop = null           ## drag and drop of palette cards (phase 8)
var _offer_btn: Button = null             ## "Make this room a kitchen" after a refused drop
var _dirty := true
var _dirty_t := 0.0
var _insp_dirty := true
var _name_text := ""
var _name_type := ""

var _svc: HouseServicesPanel = null
var _svc_due := 0.0              ## until the automatic wires and pipes follow an edit (s)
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
var _sys_btn: Button
var _built_btn: Button
var _move_btn: Button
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
var _target: Dictionary = {}
var _has_plan := true                   ## false: a placed house with no plan yet
var _look: HouseLookPanel = null
var _facade: HouseFacadeTool = null
var _empty: Control = null
var _start_box: VBoxContainer = null
var _spec_sig := 0                      ## the doc the spec was last synced to
var _look_sync_pending := false
var _osm_idx := -1                      ## the street building (osm target)
var _osm_rec: Dictionary = {}           ## its record, centred on the origin for the studio
var _osm_raw: Dictionary = {}           ## ... and as the map has it
var _draw_armed := false                ## "Draw the floor plan" on a street house: one click armed
var _tab_photos: Button = null
var _photos: HouseReferencePanel = null
var _col: DesignerColumn = null
var _night := false
var _reset_map_btn: Button = null
var _night_btn: Button = null
const CONTINUOUS_KEYS := ["roof_pitch_deg", "overhang_m", "roof_color", "wall_color", "wall_tex_w_m",
	"wall_tex_h_m", "height_m", "base_y_offset_m", "width_m", "depth_m", "basement", "hillside"]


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
	var loader := opts.get("loader") as Node
	var want := _target_of(opts)
	var kind := str(want.get("kind", HouseLook.KIND_NEW))
	if kind == HouseLook.KIND_OSM and not _load_osm(loader, int(want.get("building_idx", -1))):
		return                          # no such street house: leave what is open alone
	if _active:
		close()
	_loader = loader
	_main = get_tree().current_scene
	_target = want
	_draw_armed = false
	_prop_id = str(_target.get("prop_id", "")) if kind == HouseLook.KIND_PROP else ""
	if kind != HouseLook.KIND_OSM:
		_osm_idx = -1
		_osm_rec = {}
		_osm_raw = {}
	var spec: Dictionary = (_target.get("spec", {}) as Dictionary).duplicate(true) \
		if _target.get("spec") is Dictionary else {}
	if kind == HouseLook.KIND_OSM:
		spec = _osm_style_of(_osm_idx)
	elif spec.is_empty() and _prop_id != "":
		var rec := PlacedPropService.get_prop_record(_main, _prop_id)
		spec = (rec.get("building_spec", {}) as Dictionary).duplicate(true) if rec.get("building_spec") is Dictionary else {}
	if spec.is_empty() and kind != HouseLook.KIND_OSM:
		spec = BuildingPresets.cottage()
	_spec = spec
	_load_doc()
	_undo.clear()
	_redo.clear()
	_spec_sig = 0
	_roof_sig = 0
	_seed_msg = ""
	_open_pushed = false
	_migrate_outdoor_at_open()
	_roof_seed_at_open()
	_canvas.doc = _doc
	_canvas.outside_spec = _spec
	_canvas.outside_sub = "edit"
	_canvas.outside_sel = ""
	_canvas.outside_sel_stair = ""
	_canvas.si = 0
	_canvas.sel = {}
	_applied_sig = _doc.hash()
	_canvas.furn_items = []
	_canvas.furn_warn = {}
	_canvas.furn_sel = ""
	_canvas.cancel_draft()
	_active = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(true)
	_shell.set_subtitle("a street house" if kind == HouseLook.KIND_OSM \
		else ("a placed house" if _prop_id != "" else "a new house"))
	_night = false
	_sync_night_btn()
	_reset_map_btn.visible = kind == HouseLook.KIND_OSM
	_move_btn.visible = _prop_id != ""
	_sys_btn.visible = _prop_id != "" and _has_plan
	_built_btn.visible = _prop_id != "" and _has_plan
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
	_look.bind(_loader, _world_pack())
	_refresh_roof_solar()
	_look.set_osm(_osm_idx)
	_look.set_target(kind, _has_plan)
	_photos.bind(_loader)
	_tab_photos.visible = kind != HouseLook.KIND_NEW
	_set_empty_text()
	_sync_sections()
	_facade.arm("")
	_facade.select_element(-1)
	_all_changed()
	_sync_look()
	_sync_condition()
	_facade.refresh()
	_sync_plan_views()
	_canvas.fit()
	_canvas.fit.call_deferred()
	# A house with no plan opens on the 3D tab: its look is what there is to edit.
	set_tab(0 if _has_plan else 1)
	if _seed_msg != "":
		_say(_seed_msg)


## Opens the designer on another target (a street house that just got a plan).
func retarget(target: Dictionary) -> void:
	open({"target": target, "loader": _loader})


## The target an opts dict names ({target} or the old {prop_id, spec}).
func _target_of(opts: Dictionary) -> Dictionary:
	if opts.get("target") is Dictionary:
		var t: Dictionary = (opts["target"] as Dictionary).duplicate(true)
		if not t.has("kind"):
			t["kind"] = HouseLook.KIND_NEW
		if str(t["kind"]) == HouseLook.KIND_NEW and not t.has("spec") and opts.get("spec") is Dictionary:
			t["spec"] = (opts["spec"] as Dictionary).duplicate(true)
		if str(t["kind"]) == HouseLook.KIND_PROP and not t.has("prop_id"):
			t["prop_id"] = str(opts.get("prop_id", ""))
		return t
	var pid := str(opts.get("prop_id", ""))
	var t2 := {"kind": HouseLook.KIND_PROP if pid != "" else HouseLook.KIND_NEW, "prop_id": pid}
	if opts.get("spec") is Dictionary:
		t2["spec"] = (opts["spec"] as Dictionary).duplicate(true)
	return t2


## Reads the plan from the spec; a placed house with none starts empty.
func _load_doc() -> void:
	if HouseSync.has_plan(_spec):
		_doc = HouseDoc.normalize((_spec["plan"] as Dictionary).duplicate(true))
		_has_plan = true
	elif _prop_id != "" or _is_osm():
		_doc = HouseDoc.empty()
		_has_plan = false
	else:
		_doc = HouseDoc.from_footprint(BuildingFeatures.footprint_of(_spec), 1)
		_has_plan = true


func _world_pack() -> String:
	if _loader != null and _loader.has_method("get_street_style"):
		return str(_loader.call("get_street_style"))
	return BuildingStylePacks.DEFAULT_ID


func _is_osm() -> bool:
	return str(_target.get("kind", "")) == HouseLook.KIND_OSM


## The street building's record from the loader, kept centred (studio) and raw.
func _load_osm(loader: Node, idx: int) -> bool:
	if loader == null or idx < 0 or not loader.has_method("get_building_record"):
		return false
	var rec: Dictionary = loader.call("get_building_record", idx)
	var centred := _centered_record(rec)
	if centred.is_empty():
		return false
	_osm_idx = idx
	_osm_raw = rec
	_osm_rec = centred
	return true


## The style layer's entry for the street house (a copy; no editing marker).
func _osm_style_of(idx: int) -> Dictionary:
	var st: Dictionary = {}
	if _loader != null and _loader.has_method("get_building_style"):
		st = (_loader.call("get_building_style", idx) as Dictionary).duplicate(true)
	st.erase("selected_element")
	return st


## The record with its footprint centred on the origin, so the studio can orbit it.
static func _centered_record(rec: Dictionary) -> Dictionary:
	var pts: Variant = rec.get("points", PackedVector2Array())
	if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
		return {}
	var poly: PackedVector2Array = pts
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= float(poly.size())
	var centred := PackedVector2Array()
	for p in poly:
		centred.append(p - c)
	var out := rec.duplicate(true)
	out["points"] = centred
	return out


## Where the house stands (site metres): a street house's footprint centre, a
## placed house's position. Vector2.INF when there is none.
func _house_centroid() -> Vector2:
	if _is_osm():
		var pts: Variant = _osm_raw.get("points", PackedVector2Array())
		if pts is PackedVector2Array and (pts as PackedVector2Array).size() >= 3:
			var c := Vector2.ZERO
			for p in (pts as PackedVector2Array):
				c += p
			return c / float((pts as PackedVector2Array).size())
	elif _prop_id != "":
		var main := _main if _main != null else get_tree().current_scene
		var rec := PlacedPropService.get_prop_record(main, _prop_id)
		if not rec.is_empty():
			return Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	return Vector2.INF


## The street building's record as the studio builds it ({} for any other target).
func _facade_record() -> Dictionary:
	return _osm_rec if _is_osm() else {}


func osm_record() -> Dictionary:
	return _osm_rec


func building_idx() -> int:
	return _osm_idx


func photos_panel() -> HouseReferencePanel:
	return _photos


func close() -> void:
	if not _active:
		return
	_draw_armed = false
	_active = false
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	_canvas.cancel_draft()
	_shell.close()


## The house's own prop editor (move, turn, delete): the designer steps aside.
func _open_prop_editor() -> void:
	var pid := _prop_id
	close()
	var tree := get_tree()
	if pid == "" or tree == null or tree.current_scene == null:
		return
	var edit_ui := tree.current_scene.get_node_or_null("UILayer/PlacedPropEditUI")
	if edit_ui != null and edit_ui.has_method("open_for_prop"):
		edit_ui.call("open_for_prop", pid)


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


func target() -> Dictionary:
	return _target


func has_plan() -> bool:
	return _has_plan


func look_panel() -> HouseLookPanel:
	return _look


func facade_tool() -> HouseFacadeTool:
	return _facade


## The designer's spec as the 3D view builds it (the plan applied).
func view_spec() -> Dictionary:
	return _view_spec()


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
	_shell = DesignerShell.create("House designer", "house", {
		"name_id": MODAL_NAME, "want": WANT, "undo": true,
		"left_label": "Tools", "left_w": 220.0, "right_w": 400.0})
	add_child(_shell)
	_shell.undo_requested.connect(undo)
	_shell.redo_requested.connect(redo)
	_shell.closed.connect(close)
	_look = HouseLookPanel.new()
	add_child(_look)
	_look.edit_begin.connect(_push_undo)
	_look.look_changed.connect(_on_look_changed)
	_look.action.connect(_on_look_action)
	_look.condition_changed.connect(_on_condition_changed)
	_facade = HouseFacadeTool.new({
		"spec": _facade_spec, "view_spec": _view_spec,
		"planned": func() -> bool: return _has_plan,
		"record": _facade_record,
		"studio": func() -> StudioViewport: return _studio,
		"house": func() -> Node3D: return _house3d,
		"begin": _push_undo, "changed": _on_spec_changed, "undo": undo, "say": _say})
	_build_left()
	_build_centre()
	_build_right()
	_shell.set_hint("Click a wall in 3D to place the armed door, window or porch · V select · W wall · R room · D door · N window · T name · M measure · H open to below · S stair · " +
		"type a length with a wall or room under way · Delete removes · F fits · Ctrl+Z undoes · PgUp / PgDn change storey · Esc")
	_apply_btn = _shell.add_button("Apply", DesignerShell.PRIMARY, apply,
		"Write this plan into the house: the walls, roof and basement follow")
	_apply_btn.name = "apply"
	_sys_btn = _shell.add_button("Systems", DesignerShell.SECONDARY, func() -> void: _open_systems(false),
		"Apply the plan, then show only this house's wiring and plumbing in the graph's Process lens")
	_sys_btn.name = "house_systems"
	_built_btn = _shell.add_button("As built", DesignerShell.SECONDARY, func() -> void: _open_systems(true),
		"Apply the plan, then show this house's wiring and plumbing where it really runs, in a true isometric")
	_built_btn.name = "house_as_built"
	_move_btn = _shell.add_button("Move or delete…", DesignerShell.SECONDARY, _open_prop_editor,
		"Close the designer and open the house's own editor: move it, turn it, delete it")
	_move_btn.name = "house_move"
	_move_btn.visible = false
	_reset_btn = _shell.add_button("Put the map's house back", DesignerShell.DESTRUCTIVE, _on_reset_osm,
		"Delete this house and bring back the one the map had. Two clicks.")
	_reset_btn.name = "reset_osm"
	_reset_btn.visible = false
	_reset_map_btn = _shell.add_button("Reset to the map", DesignerShell.SECONDARY, _on_reset_map,
		"Forget this house's look and go back to what the map draws. Undo brings the look back; Apply keeps it.")
	_reset_map_btn.name = "reset_map"
	_reset_map_btn.visible = false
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
		b.text = "%s  (%s)" % [str(t[1]), OS.get_keycode_string(int(t[3]))] if int(t[3]) != 0 else str(t[1])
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
	_build_start_from(box)
	_facade.build_palette(box)


## The built-in houses as starting points: a new design takes the whole house;
## a placed one takes only its look.
func _build_start_from(box: VBoxContainer) -> void:
	box.add_child(SectionHeader.make("Start from"))
	_start_box = VBoxContainer.new()
	_start_box.add_theme_constant_override("separation", 3)
	box.add_child(_start_box)
	for item: Dictionary in BuildingPresets.builtins():
		var id := str(item["id"])
		var b := Button.new()
		b.name = "start_%s" % id
		b.text = str(item["name"])
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = I18n.f("A new house like the {name}: its shape, roof and walls. A placed house keeps its walls and takes only the look.",
			{"name": str(item["name"]).to_lower()})
		UITheme.style_button(b)
		b.pressed.connect(_start_from.bind(id), CONNECT_DEFERRED)
		_start_box.add_child(b)


func _start_from(id: String) -> void:
	var preset := BuildingPresets.by_id(id)
	if preset.is_empty():
		return
	_canvas.cancel_draft()
	_push_undo()
	if _is_osm():
		_start_look_from(preset)
	elif _prop_id == "":
		_spec = preset.duplicate(true)
		_doc = HouseDoc.from_footprint(BuildingFeatures.footprint_of(_spec), 1)
		_has_plan = true
		_canvas.doc = _doc
		_canvas.si = 0
		_canvas.sel = {}
	else:
		_spec = HouseLook.with_look(_spec, HouseLook.split(preset)["look"])
		if not _has_plan:
			for k: String in HouseLook.MASSING_KEYS:
				if preset.has(k):
					_spec[k] = preset[k]
	_spec_sig = 0
	_after_spec_change(true)


## A street house keeps its footprint: it takes the preset's look, and the
## preset's doors and windows are fitted to its walls.
func _start_look_from(preset: Dictionary) -> void:
	for key: String in ["roof_shape", "roof_pitch_deg", "height_m", "foundation", "overhang_m",
			"corner_trim", "light_windows", "wall_mode", "wall_color", "roof_color", "foundation_color"]:
		if preset.has(key):
			_spec[key] = preset[key]
	var dest: PackedVector2Array = _osm_rec.get("points", PackedVector2Array())
	_spec["elements"] = BuildingFeatures.fit_elements(preset, dest)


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
	_tab_photos = Button.new()
	_tab_photos.name = "tab_photos"
	_tab_photos.text = "Photos"
	_tab_photos.toggle_mode = true
	_tab_photos.tooltip_text = "Street photos of real houses nearby: click one to take its colour"
	_tab_photos.pressed.connect(func() -> void: set_tab(2))
	_tab_photos.visible = false
	tabs.add_child(_tab_photos)
	_canvas = HousePlanCanvas.new()
	_canvas.name = "house_plan_canvas"
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas.custom_minimum_size = Vector2(300, 200)
	col.add_child(_canvas)
	_empty = EmptyState.make("pencil",
		"This house has no floor plan yet. Draw one to edit its rooms, or just change how it looks.",
		"Draw the floor plan", _draw_floor_plan)
	_empty.name = "no_plan"
	for b in _empty.find_children("*", "Button", true, false):
		b.name = "draw_floor_plan"
	col.add_child(_empty)
	col.move_child(_empty, _canvas.get_index())
	_empty.visible = false
	_photos = HouseReferencePanel.new()
	_photos.visible = false
	_photos.color_picked.connect(_on_photo_color)
	col.add_child(_photos)
	_canvas.edit_begin.connect(_push_undo)
	_canvas.edit_cancelled.connect(_pop_undo)
	_canvas.changed.connect(func() -> void: _all_changed(false))
	_canvas.selection_changed.connect(func(_pk: Dictionary) -> void:
		_insp_dirty = true
		selection()
		_style_paint_pick())
	_canvas.status.connect(_say)
	_canvas.name_requested.connect(_on_name_requested)
	_canvas.furnish_place.connect(_on_furnish_place)
	_canvas.furnish_move.connect(_on_furnish_move)
	_canvas.furn_resize.connect(_on_furn_resize)
	_canvas.tool_wanted.connect(_set_tool)
	_canvas.furnish_remove.connect(_on_furnish_remove)
	_svc = HouseServicesPanel.new(self)
	_drop = HouseFurnDrop.new(self)
	_canvas.drop_ctl = _drop
	_canvas.service_place.connect(_svc.on_place)
	_canvas.service_picked.connect(_svc.on_picked)
	_canvas.service_remove.connect(_svc.on_remove)
	_canvas.backup_gen_placed.connect(_svc.on_gen_placed)
	_canvas.furnish_selected.connect(func(_u: String) -> void:
		_insp_dirty = true
		selection())
	_canvas.tool_finished.connect(func() -> void: pass)
	_canvas.roof_source = Callable(self, "_roof_pieces")
	_canvas.roof_seed = func() -> Array: return HouseSync.one_ridge_pieces(_spec, _doc) if _has_plan else []
	_canvas.roof_commit.connect(_on_roof_commit)
	_canvas.roof_selected.connect(func(_id: String) -> void:
		_insp_dirty = true
		selection())
	_canvas.outside_selected.connect(func(_id: String) -> void:
		_insp_dirty = true
		selection())
	_canvas.barrier_ground_fn = func(p: Vector2) -> float: return _ground_over_floor(p)
	_status = Label.new()
	_status.name = "plan_status"
	_status.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_status.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(_status)
	_offer_btn = Button.new()
	_offer_btn.name = "drop_make_room"
	UITheme.style_button(_offer_btn)
	_offer_btn.focus_mode = Control.FOCUS_NONE
	_offer_btn.visible = false
	_offer_btn.pressed.connect(func() -> void: _drop.accept_offer(), CONNECT_DEFERRED)
	col.add_child(_offer_btn)


## 0 = the plan, 1 = the house in 3D (built when first shown, rebuilt a
## moment after an edit while it is up).
func set_tab(i: int) -> void:
	_tab = i
	_tab_plan.set_pressed_no_signal(i == 0)
	_tab_3d.set_pressed_no_signal(i == 1)
	_tab_photos.set_pressed_no_signal(i == 2)
	_sync_plan_views()
	if i == 1:
		if _studio == null:
			_studio = StudioViewport.create({"ground": true, "size": Vector2i(960, 720), "fov": 48.0})
			_studio.name = "house_3d"
			_shell.centre.add_child(_studio)
			_shell.centre.move_child(_studio, 1)
			_studio.input_hook = _studio_input
			_studio.zoom_to_cursor = true
			_studio.right_pans = true
			_studio.pitch_min = 0.03        # never under the ground
			_studio.pitch_max = 1.55        # straight down, for a plan view
			# a palette card dropped on the 3D view (phase 8)
			_studio.container.set_drag_forwarding(Callable(), _can_drop_3d, _drop_3d)
			_edit3d = House3DEdit.new(self)
			_handles = HouseHandleOverlay.new(self, _edit3d, _studio)
			_studio.container.add_child(_handles)
			_handles.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			_edit3d.overlay = _handles
			_studio.hovered.connect(func(pos: Vector2) -> void:
				if _tab == 1 and _edit3d != null and _has_plan:
					_edit3d.on_hover(pos))
			_build_view_strip()
		_studio.visible = true
		_rebuild_3d()
		_studio.frame_subject(null, STUDIO_FRAME_PAD)
	elif _studio != null:
		_studio.visible = false
	if i == 2:
		_photos.set_centroid(_house_centroid())
		_photos.refresh()


func _rebuild_3d() -> void:
	if _studio == null:
		return
	if _edit3d != null:
		_edit3d.detach()
	if _furn_prev != null and is_instance_valid(_furn_prev) and _furn_prev.get_parent() != null:
		_furn_prev.get_parent().remove_child(_furn_prev)    # kept across rebuilds; clear() would free it
	_studio.clear()
	if _is_osm():
		_house3d = _build_osm_preview()
		if _house3d != null:
			_studio.holder.add_child(_house3d)
		return
	_house3d = BuildingBuilder.build_node(_view_spec())
	_studio.holder.add_child(_house3d)
	_apply_view_mode()
	if _has_plan:
		_attach_edit3d()


## The furniture and the selection outline go under a freshly built house.
func _attach_edit3d() -> void:
	if _house3d == null or not is_instance_valid(_house3d):
		return
	if _furn_prev == null or not is_instance_valid(_furn_prev):
		_furn_prev = HouseFurnishPreview.new()
		_furn_prev.name = "FurnishPreview"
	# The plan's own frame: a raised house has its rooms that much higher.
	var frame := Node3D.new()
	frame.name = "PlanFrame"
	frame.transform = HouseInteriorBuilder.plan_xf(Transform3D.IDENTITY, _spec)
	_house3d.add_child(frame)
	frame.add_child(_furn_prev)
	_furn_prev.set_items(_canvas.furn_items, _doc)
	_furn_prev.set_shown(_pick_shown())
	if _edit3d != null:
		_edit3d.attach(frame)


## A street house in the studio: the same path the world uses, on a flat 2 x 2
## DEM so it seats at y = 0.
func _build_osm_preview() -> Node3D:
	if _osm_rec.is_empty():
		return null
	var flat := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var baked := _studio_condition()
	var ruin := RuinModel.pack(baked) if not bool(baked.get("keep", false)) else Color(0, 0, 0, 0)
	var mi := BuildingBuilder.build_single_building(_osm_rec, _view_spec(), flat, 2, STUDIO_EXTENT_M, 0.0,
		PackedFloat32Array(), 0, 0, 0.0, true, _world_pack(), ruin)
	if mi != null:
		_apply_facade_texture_preview(mi)
		# The studio's own copies of the materials take the look, with the house's
		# condition baked into its vertices (the world's globals reach the studio too).
		if ruin.g > 0.0:
			for i in mini(mi.get_surface_override_material_count(), 2):
				var m := mi.get_surface_override_material(i)
				if m != null:
					BuildingBuilder.set_ruin_look(m, true)
	return mi


# --- condition (ruins, F-045) ------------------------------------------------------

func _ruins() -> RuinRuntime:
	if _loader == null or not is_instance_valid(_loader) or not _loader.has_method("ruins"):
		return null
	return _loader.call("ruins") as RuinRuntime


func _osm_tag() -> String:
	if not _is_osm() or _loader == null or not _loader.has_method("get_building_tag"):
		return ""
	return str(_loader.call("get_building_tag", _osm_idx))


func _osm_centroid() -> Vector2:
	var pts: Variant = _osm_raw.get("points", PackedVector2Array())
	if pts is PackedVector2Array and (pts as PackedVector2Array).size() >= 3:
		return BuildingBuilder.poly_centroid(pts)
	return RuinLayer.centre_of_tag(_osm_tag())


## The house's own condition record: the street house's in the ruins layer, a
## placed house's on its prop record ("ruin"). {} = the same as the area.
func house_condition() -> Dictionary:
	if _is_osm():
		var rt := _ruins()
		var tag := _osm_tag()
		if rt == null or tag.is_empty():
			return {}
		return (rt.layer.buildings.get(tag, {}) as Dictionary).duplicate(true)
	if _prop_id != "" and _main != null:
		var rec := PlacedPropService.get_prop_record(_main, _prop_id)
		return (rec.get("ruin", {}) as Dictionary).duplicate(true) if rec.get("ruin") is Dictionary else {}
	return {}


func _on_condition_changed(rec: Dictionary) -> void:
	if _is_osm():
		var rt := _ruins()
		var tag := _osm_tag()
		if rt != null and not tag.is_empty():
			rt.layer.set_building(tag, rec)   # rebuilds only this house's block; no style record
	elif _prop_id != "" and _main != null:
		PlacedPropService.update_prop_record(_main, _prop_id,
			{"ruin": null if RuinModel.is_blank(rec) and not bool(rec.get("keep", false)) else RuinModel.clean(rec)}, false)
	_sync_condition()
	_dirty3d = true
	_t3d = 0.2


func _sync_condition() -> void:
	if _look != null:
		_look.sync_condition(house_condition(), _condition_note())


## What the studio draws: the street house's condition now, baked to fixed numbers.
func _studio_condition() -> Dictionary:
	var rt := _ruins()
	var tag := _osm_tag()
	if rt == null or tag.is_empty():
		return {"keep": true}
	return RuinModel.house_baked(rt.layer.world, rt.layer.own_for(tag, _osm_centroid()), rt.now_y())


func _condition_note() -> String:
	if not _is_osm():
		return I18n.t("Kept with this placed house. The world does not draw placed houses aged yet.") \
			if _prop_id != "" else ""
	var rt := _ruins()
	if rt == null:
		return ""
	var own := house_condition()
	var words := func(eff: Dictionary) -> String:
		if not bool(eff["any"]):
			return I18n.t("lived in")
		return I18n.f("{y} years empty, plants {p} %", {"y": roundi(float(eff["years"])),
			"p": roundi(float(eff["verdancy"]) * 100.0)})
	var area: Dictionary = RuinModel.effective(rt.layer.world, rt.layer.region_at(_osm_centroid()), rt.now_y())
	if RuinModel.is_blank(own) and not bool(own.get("keep", false)):
		return I18n.f("Follows the area: {w}.", {"w": words.call(area)})
	var now: Dictionary = RuinModel.effective(rt.layer.world, rt.layer.own_for(_osm_tag(), _osm_centroid()), rt.now_y())
	return I18n.f("This house: {w}. The area: {a}.", {"w": words.call(now), "a": words.call(area)})


## The styled-wall photo strip, in the studio as in the world (the loader's
## _apply_styled_wall_material uses the same keys).
func _apply_facade_texture_preview(mi: MeshInstance3D) -> void:
	var file := str(_spec.get("wall_texture", ""))
	if file.is_empty() or _loader == null or not _loader.has_method("_facade_texture"):
		return
	var tex: Texture2D = _loader.call("_facade_texture", file)
	if tex == null:
		return
	var size := Vector2(clampf(float(_spec.get("wall_tex_w_m", 4.0)), 0.5, 50.0),
		clampf(float(_spec.get("wall_tex_h_m", 3.0)), 0.5, 50.0))
	mi.set_surface_override_material(0, BuildingBuilder.make_wall_material(tex, size))


func _toggle_night() -> void:
	_night = not _night
	_sync_night_btn()
	_dirty3d = true
	_t3d = 0.3


func _sync_night_btn() -> void:
	if _night_btn != null:
		_night_btn.set_pressed_no_signal(_night)


## A photo's colour becomes the wall or roof colour: one undo step.
func _on_photo_color(kind: String, col: Color) -> void:
	_push_undo()
	HouseLook.set_key(_spec, "wall_color" if kind == "wall" else "roof_color", col)
	_sync_look()
	_dirty3d = true
	_t3d = 0.2


## The plan canvas or the "no plan" prompt, whichever the Plan tab shows.
func _sync_plan_views() -> void:
	if _canvas == null:
		return
	_canvas.visible = _tab == 0 and _has_plan
	if _empty != null:
		_empty.visible = _tab == 0 and not _has_plan
	if _photos != null:
		_photos.visible = _tab == 2


## The spec as built: the plan applied when there is one.
func _view_spec() -> Dictionary:
	var out: Dictionary = HouseSync.apply_plan(_spec.duplicate(true), _doc) if _has_plan else _spec.duplicate(true)
	if _night:
		out["_preview_night"] = true    # never written: public_style drops "_" keys
	return out


## The spec the facade tools edit. With a plan it first takes the plan's
## outline, so an element's wall number means the wall the 3D view shows.
func _facade_spec() -> Dictionary:
	if _has_plan:
		var h := _doc.hash()
		if h != _spec_sig:
			_spec = HouseSync.apply_plan(_spec, _doc)
			_spec_sig = h
	return _spec


## A card held over the 3D view: the outline follows it, red where it cannot stand.
func _can_drop_3d(at: Vector2, data: Variant) -> bool:
	if _tab != 1 or _drop == null or not (data is Dictionary) or not (data as Dictionary).has("house_furn"):
		return false
	return _drop.hover_3d(str((data as Dictionary)["house_furn"]), at, Input.is_key_pressed(KEY_ALT))


func _drop_3d(at: Vector2, data: Variant) -> void:
	if _drop != null and data is Dictionary:
		_drop.drop_3d(str((data as Dictionary).get("house_furn", "")), at, Input.is_key_pressed(KEY_ALT))


func _studio_input(e: InputEvent) -> bool:
	if _tab != 1:
		return false
	if e is InputEventMouseButton and (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).double_click \
			and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and _edit3d != null and _has_plan \
			and (_handles == null or not _handles.is_armed()):
		# a double click looks at that spot, and comes closer
		var pk := _edit3d.pick_at((e as InputEventMouseButton).position)
		if pk.has("point") and _house3d != null and is_instance_valid(_house3d):
			_studio.focus_on(_house3d.to_global(pk["point"]), maxf(_studio.dist * 0.6, 3.0))
			_edit3d.cancel()
			return true
	if _drop != null and _drop.dragging and e is InputEventMouseButton and (e as InputEventMouseButton).pressed \
			and ((e as InputEventMouseButton).button_index == MOUSE_BUTTON_WHEEL_UP or (e as InputEventMouseButton).button_index == MOUSE_BUTTON_WHEEL_DOWN):
		_drop.turn(90.0 if (e as InputEventMouseButton).button_index == MOUSE_BUTTON_WHEEL_UP else -90.0)
		return true
	if _facade != null and _facade.on_input(e):
		return true
	if _edit3d != null and _has_plan and not _is_osm() and (_facade == null or _facade.armed_tool() == ""):
		if _handles != null and _handles.on_input(e):
			return true
		return _edit3d.on_input(e)
	return false


# --- the shared selection and picking in 3D (phase 5) --------------------------------

func edit3d() -> House3DEdit:
	return _edit3d


## The resize handles over the 3D view (phase 6).
func handles() -> HouseHandleOverlay:
	return _handles


func furnish_preview() -> HouseFurnishPreview:
	return _furn_prev


## Which storey the 3D view shows: the top one with the walls up, else the one being edited.
func _pick_shown() -> int:
	var top := maxi(HouseDoc.count(_doc) - 1, 0)
	return top if _view_mode == HouseCut.UP else clampi(_canvas.si, 0, top)


## The view a 3D pick is made in (HousePick3D.view_of).
func pick_view() -> Dictionary:
	var vd := Vector2(0, -1)
	if _house3d != null and is_instance_valid(_house3d):
		var hv := HouseView.of(_house3d)
		if hv != null:
			vd = hv.view()
	return HousePick3D.view_of(_doc, _view_mode, _pick_shown(), vd)


## What the pick boxes depend on besides the view.
func pick_sig() -> int:
	return hash([_doc.hash(), _spec.get("roof_pieces", []), _spec.get("foundation", ""), _spec.get("skirt_m", 0.0),
		_canvas.furn_items])


## The spec the boxes are made from: the plan applied (roof pieces, porch roofs).
func pick_spec() -> Dictionary:
	return _view_spec()


func _after_service_edit() -> void:
	_svc.changed()


## The selection as the 3D view and the inspector see it: {} or {kind, id, storey}.
func selection() -> Dictionary:
	var s := _compute_sel()
	if s != _sel:
		_sel = s
		if _tab == 1 and _edit3d != null:
			_edit3d.refresh_highlight()
	return _sel


func _compute_sel() -> Dictionary:
	if _canvas == null:
		return {}
	match _canvas.tool:
		"roof":
			if _canvas.roof_sel != "":
				return {"kind": "roof", "id": _canvas.roof_sel, "storey": 0}
		"outside":
			if _canvas.outside_sel != "":
				var osel := {"kind": "barrier" if HouseBarriers.is_id(_canvas.outside_sel) else "outdoor",
					"id": _canvas.outside_sel, "storey": 0}
				if _canvas.outside_sel_stair != "":
					osel["sid"] = _canvas.outside_sel_stair
				return osel
		"services":
			if _canvas.svc_sel != "":
				var e := HouseFixtures.find(_doc, _canvas.svc_sel)
				return {"kind": "fixture", "id": _canvas.svc_sel, "storey": int(e.get("storey", _canvas.si))}
			return {}
	if _canvas.furn_sel != "":
		var it := _canvas.furn_item(_canvas.furn_sel)
		return {"kind": "furn", "id": _canvas.furn_sel, "storey": int(it.get("storey", _canvas.si))}
	if not _canvas.sel.is_empty():
		return {"kind": str(_canvas.sel.get("kind", "")), "id": str(_canvas.sel.get("id", "")), "storey": _canvas.si}
	return {}


## What a container position of the 3D view points at: the pick dict, nothing selected.
func pick_3d(container_pos: Vector2) -> Dictionary:
	if _edit3d == null:
		return {}
	return _edit3d.pick_at(container_pos)


## Selects what a pick names (from the 3D view or a check), in the tool that shows it.
## An empty pick (or the roof's top) clears the selection.
func select(pk: Dictionary) -> void:
	var kind := str(pk.get("kind", ""))
	var id := str(pk.get("id", ""))
	if pk.is_empty() or kind == "" or kind == "cap" or (kind == "roof" and id == ""):
		if _canvas.tool != "select":
			_set_tool("select")
		_canvas.select_furn("")
		_canvas.select({})
		selection()
		return
	var si := int(pk.get("storey", _canvas.si))
	if kind != "outdoor" and kind != "roof" and si != _canvas.si and si >= 0 and si < HouseDoc.count(_doc):
		set_storey(si)
	match kind:
		"furn":
			if _canvas.tool in ["roof", "outside", "services"]:
				_set_tool("select")
			_canvas.select({})
			_canvas.select_furn(id)
		"fixture":
			_set_tool("services")
			_canvas.select({})
			_canvas.svc_sel = id
			_canvas.queue_redraw()
		"outdoor":
			_set_tool("outside")
			_canvas.select_outside(id, str(pk.get("sid", "")))
		"roof":
			_set_tool("roof")
			_canvas.roof_select(id)
		_:
			if _canvas.tool != "select":
				_set_tool("select")
			_canvas.select_furn("")
			_canvas.select({"kind": kind, "id": id})
	_insp_dirty = true
	selection()


## Delete on the 3D tab: the selected thing, whatever kind it is.
func _delete_3d() -> bool:
	var s := selection()
	if s.is_empty():
		return false
	var ok := true
	match str(s["kind"]):
		"furn":
			_on_furnish_remove(str(s["id"]))
		"fixture":
			_svc.on_remove(str(s["id"]))
		"outdoor":
			ok = _canvas.outside_delete_selected()
		"roof":
			_canvas.roof_delete()
		_:
			ok = _canvas.delete_selected()
	selection()
	return ok


## A facade edit changed the spec: redraw the 3D view soon.
func _on_spec_changed() -> void:
	_dirty3d = true
	_t3d = 0.25
	_insp_dirty = true


# --- the 3D tab's views (Phase 4): walls up / cutaway / walls down / x-ray ----------

const VIEW_TIPS := [
	"The house as built, roof on",
	"Walls between you and the rooms drop to knee height as you turn the view",
	"Every wall at knee height: the whole floor at once",
	"Walls ghosted, wiring and pipes drawn through them, a little thicker than they are"]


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
	for vb: Array in [["Fit", "view_fit", "Show the whole house (F)"], ["Top", "view_top", "Look straight down, like the plan"],
			["Front", "view_front", "Look at the front, level"], ["Corner", "view_corner", "Look from a corner, from above"]]:
		var nb := Button.new()
		nb.name = str(vb[1])
		nb.text = str(vb[0])
		nb.tooltip_text = str(vb[2])
		nb.focus_mode = Control.FOCUS_NONE
		UITheme.style_button(nb)
		var vid := str(vb[1])
		nb.pressed.connect(func() -> void: look_from(vid.trim_prefix("view_")))
		strip.add_child(nb)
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
	_night_btn = IconButton.make("moon", "Preview the windows and porch lights after dusk", _toggle_night, "Day / night")
	_night_btn.name = "view_night"
	_night_btn.toggle_mode = true
	strip.add_child(_night_btn)
	_sync_view_strip()


func view_mode() -> int:
	return _view_mode


## Turns the 3D view: "fit" (the whole house from where you look), "top", "front",
## "corner".
func look_from(which: String) -> void:
	if _studio == null:
		return
	match which:
		"top":
			_studio.set_orbit(0.0, _studio.pitch_max)
		"front":
			_studio.set_orbit(0.0, 0.12)
		"corner":
			_studio.set_orbit(0.8, 0.5)
	_studio.frame_subject(null, STUDIO_FRAME_PAD)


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
	if _studio == null or _house3d == null or not is_instance_valid(_house3d) or not _has_plan:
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
	if _furn_prev != null and is_instance_valid(_furn_prev):
		_furn_prev.set_shown(_pick_shown())
	if _edit3d != null:
		_edit3d.refresh_highlight()


## The services changed: the x-ray view shows them as they are now.
func refresh_xray() -> void:
	if _view_mode == HouseCut.XRAY:
		_apply_view_mode()


## The placed house's service runs, drawn into the studio over everything as they
## look in the world: service colours, or the real pipe and cable (the x-ray view). A house not placed yet has none.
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
	var st := HouseRunMesh.empty()
	var top := HouseCut.storey_mode(HouseCut.XRAY, 0, _canvas.si, HouseDoc.count(_doc) - 1)
	var y_max := HouseDoc.storey_y(_doc, _canvas.si + 1) + 0.05 if top >= 0 else INF
	var planned := {}
	for r: Dictionary in _doc.get("runs", []):
		planned[str(r["key"])] = r
	for c: Dictionary in HouseServices.connections_of(view.get("model") as GraphModel, _prop_id):
		var style: Dictionary = c.get("conduit_style", {}) as Dictionary
		var pts := PackedVector3Array()
		if planned.has(str(style.get("plan_run", ""))):
			pts = HouseAutowire.path_of(planned[str(style["plan_run"])])
		else:
			for q0: Vector3 in mgr.run_corners(str(c.get("id", ""))):
				pts.append(inv * q0)
		if pts.size() < 2:
			continue
		var opts := {"real": HouseRunMesh.is_real(c), "service": ServicePalette.color_for(c), "tee": str(style.get("tee", "")), "min_r": 0.02, "grow": 0.006}
		# the stretches under this storey's ceiling, each drawn as one piece
		var part := PackedVector3Array()
		for i in pts.size():
			var q := pts[i]
			if q.y <= y_max or (i > 0 and pts[i - 1].y <= y_max):
				part.append(q)
			else:
				HouseRunMesh.append(st, part, str(c.get("conduit_type", "romex")), style, opts)
				part = PackedVector3Array([q])
		HouseRunMesh.append(st, part, str(c.get("conduit_type", "romex")), style, opts)
	if (st["v"] as PackedVector3Array).is_empty():
		return
	var mi := MeshInstance3D.new()
	mi.name = "XrayRuns"
	mi.mesh = HouseRunMesh.to_mesh(st)
	mi.material_override = HouseRunMesh.material({"metallic": 0.0, "roughness": 0.6}, true)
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
	_look.build(box)
	_facade.build_features(box)
	_col = DesignerColumn.setup(box, "home_designer", {"tiles": false,
		"fold": ["Style", "Condition", "Roof", "Walls", "Foundation and basement", "Massing", "People", "Swap"],
		"open": ["Style"]})


## Sections with no row to show for this target are put away.
func _sync_sections() -> void:
	if _col == null or _look == null:
		return
	var osm := _is_osm()
	for title: String in ["People", "Swap"]:
		var sec := _col.section(title)
		if sec != null:
			sec.visible = osm
	var mass := _col.section("Massing")
	if mass != null:
		mass.visible = _look.shows_massing()
	var cond := _col.section("Condition")
	if cond != null:
		cond.visible = osm or _prop_id != ""


func _say(t: String) -> void:
	if _status != null:
		_status.text = t


# --- tools ----------------------------------------------------------------------

func _set_tool(id: String) -> void:
	_canvas.set_tool(id)
	_hide_drop_offer()
	if id != "furnish":
		_canvas.furn_sel = ""
	if id != "roof":
		_canvas.roof_sub = "edit"
	if id != "outside":
		_canvas.outside_sub = "edit"
		_canvas.outside_sel = ""
		_canvas.outside_sel_stair = ""
	if id != "services":
		_canvas.set_svc_pick("")
		_canvas.svc_sel = ""
		_canvas.svc_first = ""
		_canvas.svc_marks = []
	# One tool lit: set_pressed_no_signal does not release the group's other
	# buttons, so a tool chosen by the code (a pick in 3D) left two pressed.
	for k: String in _tool_btns:
		(_tool_btns[k] as Button).set_pressed_no_signal(k == id)
	_shell.set_mode("" if id == "select" else "%s · Esc to put it down" % _tool_label(id))
	_rebuild_tool_opts()
	_say(_canvas.tool_hint())
	# a tool change can take away what the inspector shows (a piece of furniture left
	# behind by Furnish): with the selection unchanged nothing else would rebuild it
	_insp_dirty = true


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
		"zone":
			var zt := FormRow.option("Use", SPACE_TYPES, func(v: Variant) -> void:
				_canvas.zone_opts["type"] = str(v)
				_canvas.zone_opts["label"] = _type_label(str(v)), "What the space is for", "zone_type")
			FormRow.select_meta(zt.control as OptionButton, str(_canvas.zone_opts.get("type", "kitchen")))
			_opts_box.add_child(zt)
			var zn := FormRow.text_edit("Name", "(its use)", func(t: String) -> void: _canvas.zone_opts["name"] = t, "", "zone_name")
			(zn.control as LineEdit).text = str(_canvas.zone_opts.get("name", ""))
			_opts_box.add_child(zn)
			_hint("A space is part of a room with no walls round it. Drag a rectangle, or click its corners and close it on the first one (Enter). It takes furniture and people like a room.")
		"fireplace":
			var fo: Dictionary = _canvas.opening_opts["fireplace"]
			_opts_box.add_child(_len_edit("new_width", "Opening width", float(fo.get("w", HouseFireplace.W)), func(v: float) -> void:
				fo["w"] = clampf(v, 0.4, 2.5)))
			var fs := FormRow.option("Open on", [["", "The side I click"], ["both", "Both sides (thick wall)"]], func(v: Variant) -> void:
				if str(v) == "":
					fo.erase("sides")
				else:
					fo["sides"] = str(v), "", "new_fire_sides")
			FormRow.select_meta(fs.control as OptionButton, str(fo.get("sides", "")))
			_opts_box.add_child(fs)
			var fsu := FormRow.option("Surround", FIRE_SURROUNDS, func(v: Variant) -> void: fo["surround"] = str(v), "", "new_fire_surround")
			FormRow.select_meta(fsu.control as OptionButton, str(fo.get("surround", "stone")))
			_opts_box.add_child(fsu)
			_hint("Click a wall on the side the fire opens to. Where the wall is too thin for the firebox, a chimney breast stands out of it.")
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
		"vault":
			_hint("On the top storey, drag a rectangle over the part of the house with no flat ceiling. The ceiling there follows the roof; the rest stays flat. A whole room: pick Vaulted on the room's own card instead.")
		"furnish":
			_build_furnish_palette()
		"services":
			_svc.palette(_opts_box)
			_svc.refresh_marks()
		"roof":
			_roof_tool_rows()
		"outside":
			_canvas.outside_spec = _spec
			_outside_tool_rows()
		_:
			_hint("")


# --- furnish --------------------------------------------------------------------

func _furn_btn(id: String, label: String, icon: String, tip: String, pick: String) -> Button:
	return _drop.card(id, label, icon, tip, pick)


func _build_furnish_palette() -> void:
	if _prop_id == "":
		_hint("Place the house first. Furniture stands in a placed house.")
		return
	var fx_types := {}
	for r: Dictionary in HouseRooms.rooms(_doc):
		var ft := HouseRooms.fixture_type(str(r["type"]))
		if ft != "":
			fx_types[ft] = true
	# Ordinary furniture and bathroom fixtures: any room, any size.
	for g in HomeFurniture.GROUPS:
		_opts_box.add_child(SectionHeader.make(str(g[1])))
		for r in HouseModuleCatalog.home_rows(str(g[0])):
			var hr: Dictionary = r
			_opts_box.add_child(_furn_btn("mod_%s" % str(hr["id"]), str(hr["label"]), str(hr["icon"]), str(hr["tip"]),
				"module:%s" % str(hr["id"])))
	for ft: String in ["kitchen", "dining", "laundry"]:
		_opts_box.add_child(SectionHeader.make("%s things" % ft.capitalize()))
		for r: Dictionary in SpaceFixtureCatalog.rows_for(ft):
			_opts_box.add_child(_furn_btn("fx_%s" % str(r["id"]), str(r["label"]), str(r.get("icon", "box")),
				str(r.get("tip", "Usually in a %s, but it can stand in any room." % ft)), "fixture:%s" % str(r["id"])))
	_opts_box.add_child(SectionHeader.make("Flat-pack furniture"))
	for r in HouseModuleCatalog.flat_rows():
		var rr: Dictionary = r
		_opts_box.add_child(_furn_btn("mod_%s" % str(rr["id"]), str(rr["label"]), str(rr["icon"]), str(rr["tip"]),
			"module:%s" % str(rr["id"])))
	_opts_box.add_child(SectionHeader.make("Equipment"))
	for r: Dictionary in HouseModuleCatalog.ROWS:
		_opts_box.add_child(_furn_btn("mod_%s" % str(r["id"]), str(r["label"]), str(r["icon"]), str(r["tip"]),
			"module:%s" % str(r["id"])))
	_hint("Drag a piece into the plan or the 3D view, or click it for a free spot. Its back leans on a wall. R or the wheel turns it while you hold it, Alt skips the wall. Select a piece to type its size, or pull its handles in the 3D view.")


## The one-click fix after a refused drop: "Make this room a kitchen".
func _show_drop_offer(text: String, _offer: Dictionary) -> void:
	if _offer_btn == null:
		return
	_offer_btn.text = text
	_offer_btn.visible = true


func _hide_drop_offer() -> void:
	if _offer_btn != null:
		_offer_btn.visible = false


func drop_ctl() -> HouseFurnDrop:
	return _drop


## Writes the plan into the house when it has changed since the last time, so
## the room props and furniture stand on what the plan shows.
func _ensure_applied() -> void:
	if _prop_id != "" and _doc.hash() != _applied_sig:
		apply()


func _on_furnish_place(pick: String, centre: Vector2, yaw: float, storey: int = -1, push_undo: bool = true) -> void:
	if _prop_id == "":
		_say("Place the house first")
		return
	var st := _canvas.si if storey < 0 else storey
	_ensure_applied()
	if push_undo:
		_push_undo()
	var main := _main if _main != null else get_tree().current_scene
	var res: Dictionary
	if pick.begins_with("fixture:"):
		res = HouseSpaces.place_fixture(main, _prop_id, _doc, pick.substr(8), centre, yaw, st)
	else:
		res = HouseSpaces.place_module(main, _prop_id, _doc, pick.substr(7), centre, yaw, st)
	if not bool(res.get("ok", false)):
		if push_undo:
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
	if res.has("moved_uid"):        # it changed rooms and has a new name
		_canvas.select_furn(str(res["moved_uid"]))


## A resize handle pulled a piece of furniture to `size` with its body at `centre`: ONE undo step.
func _on_furn_resize(uid: String, size: Vector2, centre: Vector2, height: float = -1.0) -> void:
	var it := _canvas.furn_item(uid)
	if it.is_empty():
		return
	var main := _main if _main != null else get_tree().current_scene
	_push_undo()
	var res := HouseSpaces.resize_item(main, _prop_id, _doc, it, size, centre, height)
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
	if _prop_id == "" or _canvas == null or not _has_plan:
		return
	var main := _main if _main != null else get_tree().current_scene
	var items := HouseSpaces.items(main, _prop_id, _doc)
	_canvas.furn_items = items
	_svc_due = 0.5
	if _furn_prev != null and is_instance_valid(_furn_prev) and _furn_prev.is_inside_tree():
		_furn_prev.set_items(items, _doc)
		_furn_prev.set_shown(_pick_shown())
	_furn_problems = HouseRooms.checks(_doc, items, HouseSpaces.room_specs(main, _prop_id))
	var warn := {}
	for ch: Dictionary in _furn_problems:
		for u in ch.get("ids", []):
			warn[str(u)] = true
	_canvas.furn_warn = warn
	if _canvas.furn_sel != "" and _canvas.furn_item(_canvas.furn_sel).is_empty():
		_canvas.furn_sel = ""
	if _handles != null:
		_handles.refresh()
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
	var zid := str(HousePlan.zone_at(plan, p).get("zid", ""))
	if zid != "":
		var znm := _name_text.strip_edges()
		if znm == "":
			znm = _type_label(_name_type) if _name_type != "" else "Space"
		_push_undo()
		var zpatch := {"name": znm}
		if _name_type != "":
			zpatch["type"] = _name_type
		HousePlan.set_zone(plan, zid, zpatch)
		_say("%s named" % znm)
		_after_edit()
		return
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
	var sp := _spec.duplicate(true)
	sp.erase("plan")                    # the plan is the doc: not kept twice
	return {"spec": sp, "doc": _doc.duplicate(true), "furn": _furn_snap(), "planned": _has_plan}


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
	if e.get("spec") is Dictionary:
		_spec = (e["spec"] as Dictionary).duplicate(true)
		_spec_sig = 0
	_has_plan = bool(e.get("planned", _has_plan))
	var services := _prop_id != "" and _has_plan and HouseServices.plan_differs(_doc, e["doc"])
	_set_doc(e["doc"])
	_after_spec_change(false)
	if services:
		_svc.sync()                 # the world's wires and pipes go back with the plan
		if _canvas.tool == "services":
			_rebuild_tool_opts()
	if furn.is_empty() or _prop_id == "":
		return
	if furn.hash() != _furn_snap().hash():
		_ensure_applied()
		var main := _main if _main != null else get_tree().current_scene
		HouseSpaces.restore(main, _prop_id, _doc, furn)
		_refresh_furniture()


# --- roof pieces (F-057 phase 2) ---------------------------------------------------

const ROOF_KEYS := ["roof_pitch_deg", "roof_shape", "ridge_axis", "overhang_m", "street_style"]
var _roof_sig := 0
var _seed_msg := ""
var _open_pushed := false       ## the open's one undo step (migration + roof seeding) is taken
var _roof_same := false


func _roof_pieces() -> Array:
	var v: Variant = _spec.get("roof_pieces", [])
	var out: Array = []
	if v is Array:
		for pc: Variant in v:
			if pc is Dictionary and str((pc as Dictionary).get("kind", "main")) == "porch":
				continue            # a porch's roof follows its porch (Outside tool)
			out.append(pc)
	return out


## What the roof should be while its pieces are the automatic ones:
## [] = one ridge. Never asked for a house the player cut by hand.
func _roof_wanted() -> Array:
	return HouseSync.auto_pieces(_spec, _doc)


## Opening a house with several wings gives it a gable for each, as one undo
## step ("One ridge" or Ctrl+Z puts the single ridge back).
func _roof_seed_at_open() -> void:
	if not _has_plan:
		return
	var cur := _roof_pieces()
	if not cur.is_empty() or str(_spec.get("roof_fit", "")) == "one":
		return
	var want := _roof_wanted()
	if want.is_empty():
		return
	if not _open_pushed:         # a migration at open already took the one undo step for both
		_spec["roof_fit"] = "one"
		_push_undo()
		_spec.erase("roof_fit")
	_spec["roof_pieces"] = want
	_roof_sig = _roof_signature()
	_seed_msg = I18n.f("The roof now follows the wings ({n} pieces). Ctrl+Z keeps one ridge.", {"n": want.size()})
	_say(_seed_msg)


func _roof_signature() -> int:
	return hash([_doc.hash() if _has_plan else 0, _spec.get("roof_shape", ""), _spec.get("roof_pitch_deg", 0),
		_spec.get("ridge_axis", ""), _spec.get("overhang_m", 0), _spec.get("street_style", "")])


## Keeps automatic pieces in step with the outline and the roof's look. A roof
## the player edited (any piece not `auto`) is never touched. `force` skips
## the "nothing changed" test.
func _roof_follow(force: bool = false) -> void:
	if not _has_plan:
		return
	var sig := _roof_signature()
	if sig == _roof_sig and not force:
		return
	_roof_sig = sig
	var cur := _roof_pieces()
	if not cur.is_empty() and not RoofPieces.all_auto(cur):
		return
	if cur.is_empty() and str(_spec.get("roof_fit", "")) == "one":
		return
	var want := _roof_wanted()
	if var_to_str(want) == var_to_str(cur):
		return
	if want.is_empty():
		_spec.erase("roof_pieces")
	else:
		_spec["roof_pieces"] = want
	_dirty3d = true
	_t3d = 0.2


func _roof_one_ridge() -> void:
	if not _has_plan:
		return
	_push_undo()
	_spec.erase("roof_pieces")
	_spec["roof_fit"] = "one"
	_after_spec_change(true)
	_say("One ridge over the whole house")


func _roof_fit_wings() -> void:
	if not _has_plan:
		return
	_push_undo()
	_spec.erase("roof_fit")
	var want := _roof_wanted()
	if want.is_empty():
		_spec.erase("roof_pieces")
		_after_spec_change(true)
		_say("The house is one box: one ridge fits it")
		return
	_spec["roof_pieces"] = want
	_roof_sig = _roof_signature()
	_after_spec_change(true)
	_say(I18n.f("The roof follows the wings ({n} pieces)", {"n": want.size()}))


# --- the outside tool (F-057 phase 4) ------------------------------------------------

const OUTSIDE_SUBS := [
	["out_sub_edit", "Edit", "edit", "Select and drag corners, edges and the whole thing"],
	["out_sub_deck", "Deck", "deck", "Drag out a deck (it sticks to the wall)"],
	["out_sub_porch", "Porch", "porch", "Drag out a porch with a roof"],
	["out_sub_pergola", "Pergola", "pergola", "Drag out a pergola in the yard"],
	["out_sub_garage", "Garage", "garage", "Click to put a garage down: against a wall it joins the house, else it stands beside it"],
	["out_sub_pool", "Pool", "pool", "Drag out a swimming pool: the ground is dug out for it and levelled round it"],
	["out_sub_stair", "Stair", "stair", "Click an edge to put a stair on it"],
	["out_sub_rail", "Rail", "rail", "Click an edge to rail it or leave it open"],
	["out_sub_fence", "Fence", "fence", "Click out a fence anywhere round the house: double-click or Enter ends it"],
	["out_sub_gate", "Gate", "gate", "Click a fence where a gate goes"],
	["out_sub_retwall", "Retaining wall", "retwall", "Click out a wall that holds higher ground back: the ground is cut on one side and filled on the other"]]
const BOARDS := [["wood", "Wood"], ["grey", "Weathered grey"], ["dark", "Dark stain"], ["paint", "Painted"]]
const SHADES := [["slats", "Open slats"], ["rafters", "Rafters only (a trellis)"], ["cloth", "Shade cloth"]]


func _outside_tool_rows() -> void:
	var group := ButtonGroup.new()
	for row: Array in OUTSIDE_SUBS:
		var b := Button.new()
		b.name = str(row[0])
		b.text = str(row[1])
		b.toggle_mode = true
		b.button_group = group
		b.tooltip_text = str(row[3])
		UITheme.style_button(b)
		b.focus_mode = Control.FOCUS_NONE
		b.set_pressed_no_signal(_canvas.outside_sub == str(row[2]))
		var sub := str(row[2])
		b.pressed.connect(func() -> void:
			_canvas.set_outside_sub(sub)
			var gr := _opts_box.get_node_or_null("garage_rows") as Control
			if gr != null:
				gr.visible = sub == "garage"
			_say(_canvas.tool_hint()), CONNECT_DEFERRED)
		_opts_box.add_child(b)
	_garage_tool_rows()
	_hint("Drag out a deck, porch or pergola; a deck against the house stands level with the floor. Esc goes back to editing.")


## What the next garage starts as: a size (single, double or typed), its door and its roof.
func _garage_tool_rows() -> void:
	var box := VBoxContainer.new()
	box.name = "garage_rows"
	box.visible = _canvas.outside_sub == "garage"
	var oo: Dictionary = _canvas.outside_opts
	var presets: Array = []
	for k: String in HouseGarage.PRESET_ORDER:
		presets.append([k, str(HouseGarage.PRESETS[k]["label"])])
	presets.append(["typed", "Typed size"])
	var pr := FormRow.option("Garage size", presets, func(v: Variant) -> void:
		_set_opt(oo, {"garage_preset": str(v)}), "A click puts this size down. Drag instead to draw any rectangle.", "garage_preset")
	FormRow.select_meta(pr.control as OptionButton, str(oo.get("garage_preset", "double")))
	box.add_child(pr)
	var sz: Vector2 = _canvas.garage_size()
	box.add_child(_len_edit("garage_w", "Typed width", sz.x, func(v: float) -> void:
		_set_opt(oo, {"garage_w": clampf(v, HouseGarage.MIN_W, HouseGarage.MAX_SIDE), "garage_preset": "typed"}),
		"Used by the Typed size"))
	box.add_child(_len_edit("garage_d", "Typed depth", sz.y, func(v: float) -> void:
		_set_opt(oo, {"garage_d": clampf(v, HouseGarage.MIN_D, HouseGarage.MAX_SIDE), "garage_preset": "typed"}),
		"Front to back"))
	var styles: Array = []
	for st: String in HouseGarage.STYLES:
		styles.append([st, str(HouseGarage.STYLE_LABELS[st])])
	var ds := FormRow.option("Door", styles, func(v: Variant) -> void:
		_set_opt(oo, {"door_style": str(v)}), "", "garage_door_style")
	FormRow.select_meta(ds.control as OptionButton, str(oo.get("door_style", "sectional")))
	box.add_child(ds)
	var rf := FormRow.option("Roof", [["gable", "Gable"], ["lean_to", "Lean-to"], ["none", "Under the house roof (no roof of its own)"]], func(v: Variant) -> void:
		_set_opt(oo, {"roof": str(v)}), "A garage against the house joins its roof to the house's", "garage_roof")
	FormRow.select_meta(rf.control as OptionButton, str(oo.get("roof", "gable")))
	box.add_child(rf)
	_opts_box.add_child(box)


func _outdoor_sel() -> Dictionary:
	return HouseOutdoor.find(_doc, _canvas.outside_sel) if _canvas.outside_sel != "" else {}


func _outdoor_edit(msg: String, fn: Callable) -> void:
	_edit_then(fn)
	if msg != "":
		_say(msg)


## The ground's height over the plan's lower floor at a house-local point, for
## the placed house as its record stands (sink_m taken out when `unsunk`).
## NAN with no placed house or no terrain.
func _ground_over_floor(p: Vector2, unsunk: bool = false) -> float:
	if _prop_id == "" or _main == null or _loader == null or not _loader.has_method("ground_without_structures"):
		return NAN
	var rec := PlacedPropService.get_prop_record(_main, _prop_id)
	if rec.is_empty():
		return NAN
	var o := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	var w := StructureEarthworks.to_world(p, o, float(rec.get("yaw", 0.0)))
	var grade := float(_loader.call("ground_without_structures", o.x, o.y))
	var floor_y := grade + float(rec.get("y_offset", 0.0)) + HouseInteriorBuilder.house_lift_m(_spec)
	if not unsunk:
		floor_y -= float(HouseSite.resolve(_spec.get(HouseSite.KEY)).get("sink_m", 0.0)) if HouseSite.has_hillside(_spec) else 0.0
	return float(_loader.call("ground_without_structures", w.x, w.y)) - floor_y


func _hillside_fit() -> void:
	var probe := _ground_over_floor(Vector2.ZERO, true)
	if is_nan(probe):
		_say("Place the house in the world first: the slope is read from the ground under it")
		return
	var res := HouseSite.fit(_spec, func(p: Vector2) -> float: return _ground_over_floor(p, true))
	if not bool(res.get("ok", false)):
		_say("The ground under the house could not be read")
		return
	_push_undo()
	if str(res["uphill"]) == "":
		_spec.erase(HouseSite.KEY)
	else:
		var hs := HouseSite.resolve(_spec.get(HouseSite.KEY))
		hs["uphill"] = str(res["uphill"])
		hs["sink_m"] = snappedf(float(res["sink_m"]), 0.05)
		_spec[HouseSite.KEY] = hs
	_dirty3d = true
	_sync_look()
	_say(str(res.get("note", "")) + (" Apply to cut it into the slope." if str(res["uphill"]) != "" else ""))


func _insp_pool(o: Dictionary) -> void:
	var id := str(o["id"])
	_insp_box.add_child(KVRow.make("Kind", "Swimming pool"))
	var bb := HouseGeo.bounds(HouseOutdoor.poly_of(o))
	_insp_box.add_child(KVRow.make("Water", "%s x %s" % [HousePlanEdit.format_length(bb.size.x), HousePlanEdit.format_length(bb.size.y)]))
	_insp_box.add_child(_len_edit("pool_rim", "Rim, from the house floor", float(o.get("top_m", 0.0)), func(v: float) -> void:
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"top_m": clampf(v, -12.0, 6.0)})),
		"How high the pool's stone edge stands against the house's lower floor (below it is negative). The ground round the pool is made level with it."))
	var gb := Button.new()
	gb.name = "pool_on_ground"
	gb.text = "Set it on the ground"
	gb.tooltip_text = "Put the rim just over the ground where the pool lies (a placed house)"
	UITheme.style_button(gb)
	gb.pressed.connect(func() -> void:
		var c := bb.get_center()
		var g := _ground_over_floor(c)
		if is_nan(g):
			_say("Place the house in the world first: the ground is read there")
			return
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"top_m": snappedf(g + 0.05, 0.01)})))
	_insp_box.add_child(gb)
	_insp_box.add_child(_len_edit("pool_depth", "Depth", HouseOutdoor.pool_depth(o), func(v: float) -> void:
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"depth_m": clampf(v, 0.3, 4.0)}))))
	_insp_box.add_child(_len_edit("pool_coping", "Stone edge", HouseOutdoor.pool_coping(o), func(v: float) -> void:
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"coping_m": clampf(v, 0.1, 1.0)}))))
	_insp_box.add_child(_len_edit("pool_apron", "Paving round it", HouseOutdoor.pool_apron(o), func(v: float) -> void:
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"apron_m": clampf(v, 0.0, 6.0)})),
		"How far the paving reaches past the stone edge (0 = none)"))
	var ln := FormRow.option("Liner", [["blue", "Blue"], ["white", "White plaster"], ["dark", "Dark"], ["green", "Green"]], func(v: Variant) -> void:
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"liner": str(v)})), "The colour of the basin", "pool_liner")
	FormRow.select_meta(ln.control as OptionButton, str(o.get("liner", "blue")))
	_insp_box.add_child(ln)
	_hint_insp("The ground is dug out under the pool and made level round its edge when the house is applied.")


## A fence or a retaining wall (HouseBarriers).
func _insp_barrier(o: Dictionary) -> void:
	var id := str(o["id"])
	var fs := HouseOutdoor.floor_step(_spec)
	var is_fence := str(o["kind"]) == "fence"
	var path := HouseBarriers.path_of(o)
	_insp_box.add_child(KVRow.make("Kind", "Fence" if is_fence else "Retaining wall"))
	_insp_box.add_child(KVRow.make("Length", HousePlanEdit.format_length(HouseBarriers.length_of(path))))
	var set_keys := func(patch: Dictionary) -> void:
		_outdoor_edit("", func() -> void: HouseBarriers.set_keys(_doc, id, patch))
	var gate := HouseBarriers.find_gate(o, _canvas.outside_sel_stair) if is_fence else {}
	if not gate.is_empty():
		var gid := str(gate["id"])
		_insp_box.add_child(KVRow.make("Selected", "Gate"))
		_insp_box.add_child(_len_edit("gate_w", "Gate width", float(gate["w_m"]), func(v: float) -> void:
			_outdoor_edit("", func() -> void: HouseBarriers.set_gate(_doc, id, gid, {"w_m": v})),
			"Over 2.2 m it is a double gate"))
		_insp_box.add_child(_len_edit("gate_at", "Along the fence", float(gate["at_m"]), func(v: float) -> void:
			_outdoor_edit("", func() -> void: HouseBarriers.set_gate(_doc, id, gid, {"at_m": v})),
			"Where the gate's middle is, from the fence's first point. Or drag it on the plan."))
	if is_fence:
		var st := FormRow.option("Style", [["picket", "Picket"], ["privacy", "Privacy boards"], ["rail", "Post and rail"],
			["wire", "Wire"], ["iron", "Iron bars"]], func(v: Variant) -> void: set_keys.call({"style": str(v)}),
			"A new style comes at its usual height and colour", "fence_style")
		FormRow.select_meta(st.control as OptionButton, str(o.get("style", "picket")))
		_insp_box.add_child(st)
		_insp_box.add_child(_len_edit("fence_h", "Height", float(o.get("h_m", 1.2)), func(v: float) -> void:
			set_keys.call({"h_m": v})))
		var cl := FormRow.option("Colour", [["wood", "Wood"], ["white", "White"], ["dark", "Dark stain"], ["grey", "Grey"],
			["green", "Green"], ["black", "Black"]], func(v: Variant) -> void: set_keys.call({"color": str(v)}), "", "fence_color")
		FormRow.select_meta(cl.control as OptionButton, str(o.get("color", "wood")))
		_insp_box.add_child(cl)
	else:
		var mt := FormRow.option("Built of", [["concrete", "Concrete"], ["stone", "Stone"], ["wood", "Timber"]],
			func(v: Variant) -> void: set_keys.call({"material": str(v)}), "", "wall_material")
		FormRow.select_meta(mt.control as OptionButton, str(o.get("material", "stone")))
		_insp_box.add_child(mt)
		_insp_box.add_child(_len_edit("wall_h", "Holds back", float(o.get("h_m", 1.0)), func(v: float) -> void:
			set_keys.call({"h_m": v}), "How much higher the ground is on the high side"))
		_insp_box.add_child(_len_edit("wall_low", "Lower ground, from the house floor", HouseBarriers.wall_low(o, fs), func(v: float) -> void:
			set_keys.call({"low_m": v}), "The height of the ground before the wall, against the house's lower floor (below it is negative)"))
		var sd := Button.new()
		sd.name = "wall_swap"
		sd.text = "Swap the high side"
		sd.tooltip_text = "The plan marks the side the higher ground is on with ticks and a green strip. This puts it on the other side."
		UITheme.style_button(sd)
		sd.pressed.connect(func() -> void:
			set_keys.call({"high": "right" if str(HouseBarriers.find(_doc, id).get("high", "left")) == "left" else "left"}),
			CONNECT_DEFERRED)
		_insp_box.add_child(sd)
		var gb := Button.new()
		gb.name = "wall_on_ground"
		gb.text = "Set it in the ground"
		gb.tooltip_text = "Read the ground along the wall (a placed house): half its height is cut, half filled, the higher side kept high"
		UITheme.style_button(gb)
		gb.pressed.connect(func() -> void:
			if is_nan(_ground_over_floor(path[0])):
				_say("Place the house in the world first: the ground is read there")
				return
			_outdoor_edit("", func() -> void:
				HouseBarriers.fit_ground(_doc, id, func(p: Vector2) -> float: return _ground_over_floor(p), fs, true)),
			CONNECT_DEFERRED)
		_insp_box.add_child(gb)
		_insp_box.add_child(_len_edit("wall_cap", "Stands over the high ground", float(o.get("cap_m", 0.15)), func(v: float) -> void:
			set_keys.call({"cap_m": v})))
		_insp_box.add_child(_len_edit("wall_thick", "Thickness", float(o.get("thick_m", 0.3)), func(v: float) -> void:
			set_keys.call({"thick_m": v})))
		_insp_box.add_child(_len_edit("wall_fill", "Level ground behind", float(o.get("fill_w", 3.0)), func(v: float) -> void:
			set_keys.call({"fill_w": v}), "How far the high ground is made level behind the wall; past that it slopes back to the land"))
		_insp_box.add_child(_len_edit("wall_cut", "Level ground before", float(o.get("cut_w", 3.0)), func(v: float) -> void:
			set_keys.call({"cut_w": v}), "How far the low ground is made level before the wall"))
		var bf := FormRow.option("Behind the wall", [["grass", "Grass"], ["gravel", "Gravel"], ["soil", "Soil"], ["paving", "Paving"]],
			func(v: Variant) -> void: set_keys.call({"backfill": str(v)}), "What the strip of ground along the top of the wall is covered with", "wall_backfill")
		FormRow.select_meta(bf.control as OptionButton, str(o.get("backfill", "grass")))
		_insp_box.add_child(bf)
	var cv := FormRow.check("Path", "Curved", func(on: bool) -> void: set_keys.call({"curved": on}),
		"A smooth curve through the points, or straight runs between them", "barrier_curved")
	(cv.control as BaseButton).set_pressed_no_signal(bool(o.get("curved", false)))
	_insp_box.add_child(cv)
	if is_fence:
		var ag := Button.new()
		ag.name = "fence_add_gate"
		ag.text = "Add a gate"
		UITheme.style_button(ag)
		UiIcons.apply(ag, "plus", "Put a gate in the middle of the fence. Or use the Gate tool and click where it goes.")
		ag.pressed.connect(func() -> void:
			var gid2 := [""]
			_outdoor_edit("", func() -> void:
				var ln := HouseBarriers.length_of(HouseBarriers.path_of(HouseBarriers.find(_doc, id)))
				for f: float in [0.5, 0.25, 0.75, 0.12, 0.88]:
					gid2[0] = HouseBarriers.add_gate(_doc, id, ln * f)
					if gid2[0] != "":
						break)
			if gid2[0] == "":
				_say("There is no room for another gate")
			else:
				_canvas.select_outside(id, gid2[0]), CONNECT_DEFERRED)
		_insp_box.add_child(ag)
		var fg := Button.new()
		fg.name = "fence_follow_ground"
		fg.text = "Follow the ground"
		fg.tooltip_text = "Read the ground at each point again (a placed house), so the fence steps up and down with it"
		UITheme.style_button(fg)
		fg.pressed.connect(func() -> void:
			if is_nan(_ground_over_floor(path[0])):
				_say("Place the house in the world first: the ground is read there")
				return
			_outdoor_edit("", func() -> void:
				HouseBarriers.fit_ground(_doc, id, func(p: Vector2) -> float: return _ground_over_floor(p), fs)),
			CONNECT_DEFERRED)
		_insp_box.add_child(fg)
		_hint_insp("Drag a point to move it, the line to move it all. Double-click the line for a new point, a point to take it away.")
	else:
		_hint_insp("The ground is cut level before the wall and filled level behind it when the house is applied. Drag a point to move it; double-click the line for a new point.")
	var dl := Button.new()
	dl.name = "out_delete"
	dl.text = "Delete gate" if not gate.is_empty() else ("Delete fence" if is_fence else "Delete wall")
	UITheme.style_button(dl)
	UiIcons.apply(dl, "trash-2", "Take it away (Delete)")
	dl.pressed.connect(func() -> void: _canvas.outside_delete_selected(), CONNECT_DEFERRED)
	_insp_box.add_child(dl)


func _insp_outside() -> void:
	if HouseBarriers.is_id(_canvas.outside_sel):
		var bo := HouseBarriers.find(_doc, _canvas.outside_sel)
		if not bo.is_empty():
			_insp_barrier(bo)
			return
	var o := _outdoor_sel()
	if o.is_empty():
		_hint_insp("Click a deck, porch or pergola on the plan. Drag a corner to reshape it, an edge to push it out.")
		return
	var id := str(o["id"])
	var kind := str(o["kind"])
	var fs := HouseOutdoor.floor_step(_spec)
	if kind == "garage":
		_insp_garage(o)
		return
	if kind == "pool":
		_insp_pool(o)
		return
	_insp_box.add_child(KVRow.make("Kind", kind.capitalize()))
	var bb := HouseGeo.bounds(HouseOutdoor.poly_of(o))
	_insp_box.add_child(KVRow.make("Size", "%s x %s" % [HousePlanEdit.format_length(bb.size.x), HousePlanEdit.format_length(bb.size.y)]))
	if kind != "pergola":
		_insp_box.add_child(_len_edit("out_height", "Height over the ground", fs + float(o.get("top_m", 0.0)),
			func(v: float) -> void:
				_outdoor_edit("", func() -> void:
					HouseOutdoor.set_keys(_doc, id, {"top_m": clampf(v, 0.1, fs + HouseDoc.storey_y(_doc, HouseDoc.count(_doc) - 1) + 1.5) - fs})),
			"How high the boards stand over the ground. The house floor is " + HousePlanEdit.format_length(fs) + " up."))
		if HouseDoc.count(_doc) > 1:
			var lv: Array = [[0, "The ground storey"]]
			for i in range(1, HouseDoc.count(_doc)):
				lv.append([i, "Storey %d (a balcony)" % (i + 1)])
			var lr := FormRow.option("Level with", lv, func(v: Variant) -> void:
				_outdoor_edit("", func() -> void: HouseOutdoor.set_level(_doc, id, int(v))),
				"Which storey's floor the boards are level with. An upper deck stands against that storey's walls, on posts down to the ground.", "out_level")
			FormRow.select_meta(lr.control as OptionButton, HouseOutdoor.level_of(_doc, o))
			_insp_box.add_child(lr)
	if kind != "deck":
		_insp_box.add_child(_len_edit("out_clear", "Clear height", float(o.get("h_m", 2.4)), func(v: float) -> void:
			_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"h_m": clampf(v, 1.5, 4.5)})),
			"From the boards to the roof or the beams"))
	if kind == "porch":
		var rf := FormRow.check("Roof", "A roof over it", func(on: bool) -> void:
			_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"roof": on})), "", "out_roof")
		(rf.control as CheckBox).set_pressed_no_signal(bool(o.get("roof", true)))
		_insp_box.add_child(rf)
		_insp_box.add_child(_num_edit("out_pitch", "Roof pitch", float(o.get("pitch_deg", 10.0)), func(v: float) -> void:
			_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"pitch_deg": clampf(v, 5.0, 45.0)})),
			"How steeply the porch roof falls"))
		var rs := FormRow.option("Roof shape", [["", "One slope off the wall"], ["gable", "Gable facing out"]], func(v: Variant) -> void:
			_outdoor_edit("", func() -> void:
				if str(v) == "":
					HouseOutdoor.find(_doc, id).erase("roof_shape")
				else:
					HouseOutdoor.set_keys(_doc, id, {"roof_shape": str(v),
						"pitch_deg": maxf(float(o.get("pitch_deg", 10.0)), HouseOutdoor.PORCH_GABLE_PITCH if not o.has("roof_shape") else 5.0)})),
			"A gable porch has its own ridge, run back into the house roof", "out_roof_shape")
		FormRow.select_meta(rs.control as OptionButton, str(o.get("roof_shape", "")))
		_insp_box.add_child(rs)
		if HouseOutdoor.is_gable_porch(o):
			var tr := FormRow.check("Gable", "Open, with its truss showing", func(on: bool) -> void:
				_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"truss": on})),
				"Off: a boarded gable end and a flat ceiling", "out_truss")
			(tr.control as CheckBox).set_pressed_no_signal(bool(o.get("truss", true)))
			_insp_box.add_child(tr)
		_insp_frame_rows(o, id, true)
	if kind == "pergola":
		var sh := FormRow.option("Cover", SHADES, func(v: Variant) -> void:
			_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"shade": str(v)})), "", "out_shade")
		FormRow.select_meta(sh.control as OptionButton, str(o.get("shade", "slats")) if str(o.get("shade", "slats")) != "none" else "slats")
		_insp_box.add_child(sh)
		_insp_box.add_child(_len_edit("out_rafter", "Rafter spacing", float(o.get("rafter_m", 0.5)), func(v: float) -> void:
			_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"rafter_m": clampf(v, 0.2, 1.5)}))))
		var br := FormRow.check("Braces", "Knee braces at the posts", func(on: bool) -> void:
			_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"braces": on})), "", "out_braces")
		(br.control as CheckBox).set_pressed_no_signal(bool(o.get("braces", false)))
		_insp_box.add_child(br)
		_insp_frame_rows(o, id, false)
	var bd := FormRow.option("Boards", BOARDS, func(v: Variant) -> void:
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"board": str(v)})), "", "out_board")
	FormRow.select_meta(bd.control as OptionButton, str(o.get("board", "wood")))
	_insp_box.add_child(bd)
	var ps := FormRow.check("Posts", "Posts to the ground", func(on: bool) -> void:
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"posts": on})), "", "out_posts")
	(ps.control as CheckBox).set_pressed_no_signal(bool(o.get("posts", true)))
	_insp_box.add_child(ps)
	if kind != "pergola":
		var mode := "auto"
		var rl: Array = o.get("rails", [])
		if not rl.is_empty():
			mode = "all" if not rl.has(false) else ("none" if not rl.has(true) else "custom")
		var modes := [["auto", "By the code rule"], ["all", "Every open edge"], ["none", "None"]]
		if mode == "custom":
			modes.append(["custom", "As drawn"])
		var rr := FormRow.option("Rails", modes, func(v: Variant) -> void:
			_outdoor_edit("", func() -> void:
				var n := HouseOutdoor.edge_count(o)
				var arr: Array = []
				match str(v):
					"all":
						for i in n:
							arr.append(not HouseOutdoor.touches_house(_doc, o, i))
					"none":
						for i in n:
							arr.append(false)
				HouseOutdoor.set_keys(_doc, id, {"rails": arr})), "A guard is wanted where the floor stands 76 cm or more over the ground", "out_rails")
		FormRow.select_meta(rr.control as OptionButton, mode)
		_insp_box.add_child(rr)
		var stairs: Array = o.get("stairs", [])
		_insp_box.add_child(KVRow.make("Stairs", str(stairs.size())))
		if _canvas.outside_sel_stair != "":
			var st := HouseOutdoor.find_stair(o, _canvas.outside_sel_stair)
			if not st.is_empty():
				var sid := str(st["id"])
				var sol := HouseOutdoor.stair_solved_fs(_doc, fs, id, sid)
				if not sol.is_empty():
					_insp_box.add_child(KVRow.make("Climb", "%s in %d steps (rise %s, tread %s)" % [
						HousePlanEdit.format_length(float(sol["climb"])), int(sol["n"]),
						HousePlanEdit.format_length(float(sol["riser"])), HousePlanEdit.format_length(float(sol["tread"]))]))
					if str(sol.get("auto_shape", "")) != "":
						_hint_insp("This stair got a %s: one straight flight would %s." % [
							"landing" if str(sol["auto_shape"]) == "landing" else "turn",
							"be over 12 ft tall" if float(sol["climb"]) > HouseOutdoor.MAX_FLIGHT_RISE_M else "run into something"])
				_insp_box.add_child(_len_edit("out_stair_w", "Stair width", float(st.get("w", 1.1)), func(v: float) -> void:
					_outdoor_edit("", func() -> void: HouseOutdoor.set_stair_width(_doc, id, sid, v)),
					"Between 2 ft and 6 ft 7 in; drag the squares at its ends to change it"))
				_insp_box.add_child(_len_edit("out_stair_at", "Along the edge", float(st.get("at", 0.0)), func(v: float) -> void:
					_outdoor_edit("", func() -> void: HouseOutdoor.move_stair(_doc, id, sid, v)),
					"Where the middle of the stair is, from the edge's start. Drag the stair to slide it, and on round a corner to put it on another side."))
				var nx := Button.new()
				nx.name = "out_stair_next_side"
				nx.text = "Move to the next side"
				UITheme.style_button(nx)
				nx.tooltip_text = "Puts this stair on the next open side of the deck, short sides too (a short side gets a narrower stair)"
				nx.pressed.connect(func() -> void:
					_outdoor_edit("", func() -> void: HouseOutdoor.next_stair_side(_doc, id, sid)))
				_insp_box.add_child(nx)
				var ss := FormRow.option("Stair shape", [["straight", "Straight"], ["landing", "Straight with a landing"], ["l", "Turns once (L)"], ["u", "Doubles back (U)"]], func(v: Variant) -> void:
					_outdoor_edit("", func() -> void: HouseOutdoor.set_stair_keys(_doc, id, sid, {"shape": str(v)})), "", "out_stair_shape")
				FormRow.select_meta(ss.control as OptionButton, str(st.get("shape", "straight")))
				_insp_box.add_child(ss)
				var tn := FormRow.option("Turns to the", [["left", "Left"], ["right", "Right"]], func(v: Variant) -> void:
					_outdoor_edit("", func() -> void: HouseOutdoor.set_stair_keys(_doc, id, sid, {"turn": str(v)})), "", "out_stair_turn")
				FormRow.select_meta(tn.control as OptionButton, str(st.get("turn", "left")))
				_insp_box.add_child(tn)
		else:
			var add := Button.new()
			add.name = "out_add_stairs"
			add.text = "Add stairs"
			UITheme.style_button(add)
			UiIcons.apply(add, "plus", "Put a stair on the longest open edge. Or use the Stair tool and click an edge.")
			add.pressed.connect(func() -> void: add_deck_stairs(id), CONNECT_DEFERRED)
			_insp_box.add_child(add)
			_hint_insp("Click a stair on the plan or in 3D to change it; drag it along its edge, drag the squares at its ends to widen it.")
	var dl := Button.new()
	dl.name = "out_delete"
	dl.text = "Delete stair" if _canvas.outside_sel_stair != "" else "Delete " + kind
	UITheme.style_button(dl)
	UiIcons.apply(dl, "trash-2", "Take it away (Delete)")
	dl.pressed.connect(func() -> void: _canvas.outside_delete_selected(), CONNECT_DEFERRED)
	_insp_box.add_child(dl)


## A garage: its size, door, roof and walls, and whether it stands on the house.
func _insp_garage(o: Dictionary) -> void:
	var id := str(o["id"])
	var fr := HouseGarage.frame(o)
	_insp_box.add_child(KVRow.make("Kind", "Garage, " + ("attached" if bool(o.get("attached", false)) else "detached")))
	if not fr.is_empty():
		_insp_box.add_child(KVRow.make("Size", "%s x %s" % [HousePlanEdit.format_length(float(fr["w"])), HousePlanEdit.format_length(float(fr["depth"]))]))
	var cs := HouseGarage.clear_size(_doc, o)
	_insp_box.add_child(KVRow.make("Clear inside", "%s x %s%s" % [HousePlanEdit.format_length(cs.x), HousePlanEdit.format_length(cs.y),
		"  (a car fits)" if HouseGarage.car_fits(_doc, o) else "  (too small for a car)"]))
	var styles: Array = []
	for st: String in HouseGarage.STYLES:
		styles.append([st, str(HouseGarage.STYLE_LABELS[st])])
	var ds := FormRow.option("Door", styles, func(v: Variant) -> void:
		_outdoor_edit("", func() -> void: HouseGarage.set_door(_doc, id, {"style": str(v)})), "How the door moves in the 3D view (the plan draws it with no swing)", "garage_door_style")
	FormRow.select_meta(ds.control as OptionButton, str(o.get("door_style", "sectional")))
	_insp_box.add_child(ds)
	var lk := FormRow.option("Door look", _garage_looks(), func(v: Variant) -> void:
		_outdoor_edit("", func() -> void: HouseGarage.set_door(_doc, id, {"look": str(v)})), "What the door looks like, however it opens", "garage_door_look")
	FormRow.select_meta(lk.control as OptionButton, str(o.get("door_look", "")))
	_insp_box.add_child(lk)
	var widths: Array = []
	for w: float in HouseGarage.DOOR_WIDTHS:
		widths.append([snappedf(w, 0.0001), "%d ft" % roundi(w / HouseGarage.FT)])
	var dw := FormRow.option("Door width", widths, func(v: Variant) -> void:
		_outdoor_edit("", func() -> void: HouseGarage.set_door(_doc, id, {"w": float(v)})), "Standard garage door widths: 8, 9, 16 and 18 ft", "garage_door_w")
	_select_near(dw.control as OptionButton, float(o.get("door_w", 2.4)))
	_insp_box.add_child(dw)
	var heights: Array = []
	for h: float in HouseGarage.DOOR_HEIGHTS:
		heights.append([snappedf(h, 0.0001), "%d ft" % roundi(h / HouseGarage.FT)])
	var dh := FormRow.option("Door height", heights, func(v: Variant) -> void:
		_outdoor_edit("", func() -> void: HouseGarage.set_door(_doc, id, {"h": float(v)})), "7 ft or 8 ft", "garage_door_h")
	_select_near(dh.control as OptionButton, float(o.get("door_h", 2.13)))
	_insp_box.add_child(dh)
	_insp_box.add_child(_len_edit("garage_door_at", "Door position", HouseGarage.door_at_m(o, float(fr.get("w", 6.0))) if not fr.is_empty() else 0.0,
		func(v: float) -> void:
			_outdoor_edit("", func() -> void: HouseGarage.set_door(_doc, id, {"at": v})),
		"Where the middle of the door is along its wall"))
	_insp_box.add_child(_len_edit("garage_wall_h", "Wall height", float(o.get("wall_h", HouseGarage.DEFAULT_WALL_H)), func(v: float) -> void:
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"wall_h": clampf(v, 2.2, 4.0)}))))
	if not bool(o.get("attached", false)):
		var fs_g := HouseOutdoor.floor_step(_spec)
		_insp_box.add_child(_len_edit("garage_floor", "Floor, from the house floor", HouseGarage.floor_y(o, fs_g), func(v: float) -> void:
			_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"floor_m": clampf(v, -12.0, 12.0)})),
			"How high the garage floor stands against the house's lower floor (below it is negative). On a slope the garage stands on its own ground, and that ground is made level under it."))
		var gg := Button.new()
		gg.name = "garage_on_ground"
		gg.text = "Set it on the ground"
		gg.tooltip_text = "Put the garage floor just over the ground at its door (a placed house)"
		UITheme.style_button(gg)
		gg.pressed.connect(func() -> void:
			var at := HouseGeo.bounds(HouseOutdoor.poly_of(o)).get_center()
			if not fr.is_empty():
				at = ((fr["p0"] as Vector2) + (fr["p1"] as Vector2)) * 0.5 + (fr["out"] as Vector2) * 0.6
			var g := _ground_over_floor(at)
			if is_nan(g):
				_say("Place the house in the world first: the ground is read there")
				return
			_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"floor_m": snappedf(g + HouseGarage.DETACHED_RISE, 0.01)})), CONNECT_DEFERRED)
		_insp_box.add_child(gg)
		if HouseGarage.has_own_floor(o):
			var gr := Button.new()
			gr.name = "garage_floor_auto"
			gr.text = "Back to the house's ground level"
			UITheme.style_button(gr)
			gr.pressed.connect(func() -> void:
				_outdoor_edit("", func() -> void:
					var og := HouseOutdoor.find(_doc, id)
					og.erase("floor_m")
					HouseGarage.refresh(_doc, id, false)), CONNECT_DEFERRED)
			_insp_box.add_child(gr)
	var rf := FormRow.option("Roof", [["gable", "Gable"], ["lean_to", "Lean-to"], ["none", "Under the house roof (no roof of its own)"]], func(v: Variant) -> void:
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"roof": str(v),
			"pitch_deg": HouseGarage.PITCH_LEAN if str(v) == "lean_to" else HouseGarage.PITCH_GABLE})), "An attached garage's roof joins the house roof", "garage_roof")
	FormRow.select_meta(rf.control as OptionButton, str(o.get("roof", "gable")))
	_insp_box.add_child(rf)
	_insp_box.add_child(_num_edit("garage_pitch", "Roof pitch", float(o.get("pitch_deg", HouseGarage.PITCH_GABLE)), func(v: float) -> void:
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"pitch_deg": clampf(v, 5.0, 45.0)})), "How steeply the garage roof falls"))
	var turn := Button.new()
	turn.name = "garage_turn_door"
	turn.text = "Door on another side"
	UITheme.style_button(turn)
	UiIcons.apply(turn, "rotate-cw", "Turn the garage so its door faces the next free side")
	turn.pressed.connect(func() -> void:
		_outdoor_edit("", func() -> void: HouseGarage.next_door_edge(_doc, id)), CONNECT_DEFERRED)
	_insp_box.add_child(turn)
	if bool(o.get("attached", false)):
		_hint_insp("The shared wall has a person door to the house. The garage floor is one step under the house floor.")
	else:
		_hint_insp("A detached garage is part of this house: it moves, packs and goes with it. Interact on its door in the world to open it.")
	var dl := Button.new()
	dl.name = "out_delete"
	dl.text = "Delete garage"
	UITheme.style_button(dl)
	UiIcons.apply(dl, "trash-2", "Take it away (Delete)")
	dl.pressed.connect(func() -> void: _canvas.outside_delete_selected(), CONNECT_DEFERRED)
	_insp_box.add_child(dl)


static func _set_opt(d: Dictionary, patch: Dictionary) -> void:
	for k: String in patch:
		d[k] = patch[k]


static func _select_near(o: OptionButton, v: float) -> void:
	var best := 0
	var bd := INF
	for i in o.item_count:
		var d := absf(float(o.get_item_metadata(i)) - v)
		if d < bd:
			bd = d
			best = i
	o.select(best)


## An older house keeps its porch and steps as wall features: on opening they
## become plan objects (a porch with rails and a stair, or a landing and a stair).
func _migrate_outdoor_at_open() -> void:
	if not _has_plan or not HouseOutdoor.needs_migration(_spec):
		return
	var r := HouseOutdoor.migrate(_spec, _doc)
	if int(r["count"]) <= 0:
		return
	# One undo step for the whole open: the roof seeding that follows shares it.
	var seeds := _roof_pieces().is_empty() and str(_spec.get("roof_fit", "")) != "one" and not _roof_wanted().is_empty()
	if seeds:
		_spec["roof_fit"] = "one"
	_push_undo()
	_open_pushed = seeds
	if seeds:
		_spec.erase("roof_fit")
	_doc = r["doc"]
	_spec["elements"] = r["elements"]
	_spec_sig = 0
	var msg := I18n.f("The porch and steps are on the plan now ({n} objects). Ctrl+Z keeps them as they were.", {"n": int(r["count"])})
	_seed_msg = msg if _seed_msg == "" else _seed_msg + " " + msg


# --- the roof tool (F-057 phase 3) ---------------------------------------------------

const END_KINDS := [["gable", "Gable"], ["hip", "Hip"], ["clipped", "Clipped (jerkinhead)"]]
const PIECE_MATERIALS := [["", "Like the house"], ["shingle", "Shingle"], ["metal", "Metal"], ["tile", "Tile"]]


func _roof_tool_rows() -> void:
	var group := ButtonGroup.new()
	for row: Array in [["roof_sub_edit", "Edit", "edit", "Drag ridge ends, ridges and eave lines"],
			["roof_sub_dormer", "Dormer", "dormer", "Click a slope to put a dormer on it"],
			["roof_sub_shed", "Lean-to", "shed", "Drag a rectangle: a one-sloped roof that carries the roof beside it on down (over a bay window, a porch)"],
			["roof_sub_clerestory", "Clerestory", "clerestory", "Drag a rectangle on a slope: that strip of roof is raised, with a band of windows under it"]]:
		var b := Button.new()
		b.name = str(row[0])
		b.text = str(row[1])
		b.toggle_mode = true
		b.button_group = group
		b.tooltip_text = str(row[3])
		UITheme.style_button(b)
		b.focus_mode = Control.FOCUS_NONE
		b.set_pressed_no_signal(_canvas.roof_sub == str(row[2]))
		var sub := str(row[2])
		b.pressed.connect(func() -> void:
			_canvas.set_roof_sub(sub)
			_say(_canvas.tool_hint()), CONNECT_DEFERRED)
		_opts_box.add_child(b)
	_hint("Drag a ridge end (it sticks to wall lines and other ridges), the ridge itself, or an eave line. Shift turns snapping off.")


## Sets the roof pieces from a canvas drag or an inspector edit: ONE undo step.
func _roof_set(pieces: Array, sel_id: String, msg: String = "") -> void:
	_push_undo()
	if pieces.is_empty():
		_spec.erase("roof_pieces")
		_spec["roof_fit"] = "one"
	else:
		_spec["roof_pieces"] = pieces
		_spec.erase("roof_fit")
	_roof_sig = _roof_signature()
	_canvas.roof_sel = sel_id
	_after_spec_change(true)
	_insp_dirty = true
	if msg != "":
		_say(msg)


func _on_roof_commit(pieces: Array, sel_id: String, msg: String) -> void:
	_roof_set(pieces, sel_id, msg)


func _roof_edit(fn: Callable, msg: String = "") -> void:
	var id := _canvas.roof_sel
	if id == "":
		return
	_roof_set(fn.call(_roof_pieces()), id, msg)


func _num_edit(id: String, label: String, value: float, cb: Callable, tip: String = "") -> FormRow:
	var e := LineEdit.new()
	e.text = str(snappedf(value, 0.1))
	e.select_all_on_focus = true
	# The value last committed: Enter commits, and the focus leaving the box
	# afterwards must not commit the same number a second time.
	var held := [value]
	var submit := func(t: String) -> void:
		if not t.is_valid_float():
			e.text = str(snappedf(float(held[0]), 0.1))
			return
		var v := clampf(float(t), 5.0, 70.0)
		if absf(v - float(held[0])) < 0.05:
			return
		held[0] = v
		cb.call(v)
	e.text_submitted.connect(submit)
	e.focus_exited.connect(func() -> void: submit.call(e.text))
	return FormRow.make(label, e, tip, "", id)


func _insp_roof() -> void:
	var pieces := _roof_pieces()
	var id := _canvas.roof_sel
	var pc := HouseRoofEdit.get_piece(pieces, id)
	if pc.is_empty():
		if pieces.is_empty():
			_hint_insp("One ridge over the whole house. Fit to the wings gives each wing its own gable.")
		else:
			_hint_insp("Click a roof piece, or a handle on the roof plan.")
	elif RoofPieces.is_lean(pc):
		_insp_roof_lean(RoofPieces.normalize([pc])[0], id)
	else:
		pc = RoofPieces.normalize([pc])[0]
		var eaves := HouseRoofEdit.eaves_for(_doc)
		var dormer := str(pc.get("kind", "main")) == "dormer"
		_insp_box.add_child(KVRow.make("Roof piece", "%s · %s" % [id, str(pc.get("kind", "main"))]))
		var rh := HouseRoofEdit.ridge_height(pc, eaves)
		_insp_box.add_child(KVRow.make("Ridge height", "%s over the floor" % HousePlanEdit.format_length(rh)))
		for k in 2:
			if str((pc["ends"] as Array)[k]) == "join":
				continue
			var which := "a" if k == 0 else "b"
			var r := FormRow.option("End %s" % which.to_upper(), END_KINDS, func(v: Variant) -> void:
				_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"end_" + which: str(v)})),
				"How the roof finishes at this end of the ridge", "roof_end_" + which)
			FormRow.select_meta(r.control as OptionButton, str((pc["ends"] as Array)[k]))
			_insp_box.add_child(r)
		_insp_box.add_child(_num_edit("roof_pitch_l", "Pitch left", float(pc["pitch"][0]), func(v: float) -> void:
			_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"pitch_l": v, "same_pitch": _roof_same})),
			"Degrees: the slope on the left of the ridge (looking from end A to end B)"))
		_insp_box.add_child(_num_edit("roof_pitch_r", "Pitch right", float(pc["pitch"][1]), func(v: float) -> void:
			_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"pitch_r": v, "same_pitch": _roof_same})),
			"Degrees: the slope on the right of the ridge"))
		var same := FormRow.check("", "Same pitch", func(on: bool) -> void: _roof_same = on,
			"Typing one pitch gives the other side the same one", "roof_same_pitch")
		(same.control as CheckBox).set_pressed_no_signal(_roof_same)
		_insp_box.add_child(same)
		var lvl := Button.new()
		lvl.name = "roof_level"
		lvl.text = "Level the eaves"
		lvl.tooltip_text = "Set the right pitch so both slopes meet over the ridge and both eaves sit at the wall top"
		UITheme.style_button(lvl)
		lvl.focus_mode = Control.FOCUS_NONE
		lvl.pressed.connect(func() -> void:
			_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.level_eaves(ps, id), "Eaves levelled"), CONNECT_DEFERRED)
		_insp_box.add_child(lvl)
		_insp_box.add_child(_len_edit("roof_eave", "Eave", float(pc.get("eave_m", 0.3)), func(v: float) -> void:
			_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"eave_m": clampf(v, 0.0, 2.0)})),
			"How far the roof overhangs the wall"))
		var mr := FormRow.option("Material", PIECE_MATERIALS, func(v: Variant) -> void:
			_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"material": str(v)})),
			"The roofing on this piece only", "roof_material_piece")
		FormRow.select_meta(mr.control as OptionButton, str(pc.get("material", "")))
		_insp_box.add_child(mr)
		if HouseDoc.count(_doc) > 1 and not dormer:
			var opts: Array = [[-1, "Top storey"]]
			for i in HouseDoc.count(_doc) - 1:
				opts.append([i, "Over storey %d" % (i + 1)])
			var sr := FormRow.option("Storey", opts, func(v: Variant) -> void:
				_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"storey": int(v)})),
				"Which storey's walls this roof sits on", "roof_storey")
			FormRow.select_meta(sr.control as OptionButton, int(pc.get("storey", -1)))
			_insp_box.add_child(sr)
		var dm := Button.new()
		dm.name = "roof_add_dormer"
		dm.text = "Add dormer"
		dm.tooltip_text = "Then click the slope where it goes"
		UITheme.style_button(dm)
		dm.focus_mode = Control.FOCUS_NONE
		dm.pressed.connect(func() -> void:
			_canvas.set_roof_sub("dormer")
			_rebuild_tool_opts(), CONNECT_DEFERRED)
		_insp_box.add_child(dm)
		var dl := Button.new()
		dl.name = "roof_delete_piece"
		dl.text = "Delete piece"
		UiIcons.apply(dl, "trash-2", "Take this roof piece away (Delete)")
		UITheme.style_button(dl)
		dl.focus_mode = Control.FOCUS_NONE
		dl.pressed.connect(func() -> void: _canvas.roof_delete(), CONNECT_DEFERRED)
		_insp_box.add_child(dl)
	if _has_plan:
		var fit := Button.new()
		fit.name = "roof_fit_wings"
		fit.text = "Fit to the wings"
		fit.tooltip_text = "Throw away the hand edits: one piece per wing of the outline"
		UITheme.style_button(fit)
		fit.focus_mode = Control.FOCUS_NONE
		fit.pressed.connect(func() -> void:
			_roof_fit_wings()
			_insp_dirty = true, CONNECT_DEFERRED)
		_insp_box.add_child(fit)
		var one := Button.new()
		one.name = "roof_one_ridge"
		one.text = "One ridge"
		one.tooltip_text = "One ridge over the whole house"
		UITheme.style_button(one)
		one.focus_mode = Control.FOCUS_NONE
		one.pressed.connect(func() -> void:
			_canvas.roof_sel = ""
			_roof_one_ridge()
			_insp_dirty = true, CONNECT_DEFERRED)
		_insp_box.add_child(one)


## A lean-to roof or a clerestory: one slope from its low edge.
func _insp_roof_lean(pc: Dictionary, id: String) -> void:
	var cl := str(pc.get("kind", "")) == "clerestory"
	_insp_box.add_child(KVRow.make("Roof piece", "%s · %s" % [id, "clerestory" if cl else "lean-to"]))
	var follow := bool(pc.get("follow", false)) or (cl and not pc.has("base_y"))
	if not cl:
		var fr := FormRow.check("", "Match the roof behind it", func(on: bool) -> void:
			_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"follow": on})),
			"Takes its slope and height from the roof at its high edge, so that roof simply carries on down over this part", "roof_lean_follow")
		(fr.control as CheckBox).set_pressed_no_signal(follow)
		_insp_box.add_child(fr)
	if not follow:
		_insp_box.add_child(_num_edit("roof_pitch_l", "Pitch", float(pc["pitch"][0]), func(v: float) -> void:
			_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"pitch_l": v, "same_pitch": true})),
			"Degrees: how steeply it climbs from its low edge"))
		var top := HouseDoc.wall_top_m(_doc)
		_insp_box.add_child(_len_edit("roof_lean_base", "Low edge height", float(pc.get("base_y", top)), func(v: float) -> void:
			_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"base_y": clampf(v, 0.3, 30.0)})),
			"How high its low edge stands over the house floor"))
	_insp_box.add_child(_len_edit("roof_lean_run", "Depth", float(pc["w"][0]), func(v: float) -> void:
		_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"run_m": clampf(v, 0.3, 30.0)})),
		"How far it runs from its low edge up the slope (on plan)"))
	if cl:
		var high := str(pc.get("band", "")) == "high"
		var br := FormRow.option("Windows", [["", "Under its low edge"], ["high", "Under its high edge"]], func(v: Variant) -> void:
			_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"band": str(v),
				"lift_m": 0.0 if str(v) == "high" else RoofPieces.LIFT_DEFAULT_M})),
			"Low edge: a strip of the slope is raised and the windows look down the roof. High edge: the slope is carried on up past the ridge, and the windows look the other way, over the far slope", "roof_lean_band")
		FormRow.select_meta(br.control as OptionButton, "high" if high else "")
		_insp_box.add_child(br)
		_insp_box.add_child(_len_edit("roof_lean_lift", "Raised by", float(pc.get("lift_m", 0.0 if high else RoofPieces.LIFT_DEFAULT_M)), func(v: float) -> void:
			_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"lift_m": clampf(v, 0.0 if high else 0.2, RoofPieces.LIFT_MAX_M)})),
			"How far this strip stands over the roof under it"))
	_insp_box.add_child(_len_edit("roof_eave", "Overhang", float(pc.get("eave_m", 0.3)), func(v: float) -> void:
		_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"eave_m": clampf(v, 0.0, 2.0)})),
		"How far it reaches past its low edge and its sides"))
	var mr := FormRow.option("Material", PIECE_MATERIALS, func(v: Variant) -> void:
		_roof_edit(func(ps: Array) -> Array: return HouseRoofEdit.set_piece(ps, id, {"material": str(v)})),
		"The roofing on this piece only", "roof_material_piece")
	FormRow.select_meta(mr.control as OptionButton, str(pc.get("material", "")))
	_insp_box.add_child(mr)
	var dl := Button.new()
	dl.name = "roof_delete_piece"
	dl.text = "Delete piece"
	UiIcons.apply(dl, "trash-2", "Take this roof piece away (Delete)")
	UITheme.style_button(dl)
	dl.focus_mode = Control.FOCUS_NONE
	dl.pressed.connect(func() -> void: _canvas.roof_delete(), CONNECT_DEFERRED)
	_insp_box.add_child(dl)


## The spec changed outside the plan (a look edit, a preset, an undo).
func _after_spec_change(rows: bool) -> void:
	_canvas.refresh()
	_look.set_target(str(_target.get("kind", HouseLook.KIND_NEW)), _has_plan)
	_sync_sections()
	_sync_look()
	_facade.refresh()
	_sync_plan_views()
	_dirty3d = true
	_t3d = 0.3
	_sys_btn.visible = _prop_id != "" and _has_plan
	_built_btn.visible = _prop_id != "" and _has_plan
	if rows:
		_all_changed()
	if _tab == 1 and _studio != null:
		_rebuild_3d()
		_dirty3d = false


func _sync_look() -> void:
	var vs := _view_spec()
	_look.sync_from(vs, _osm_rec if _is_osm() else BuildingFeatures.record_for(vs))


func _on_look_changed(key: String, value: Variant) -> void:
	if key == "street_style":
		_spec = HouseLook.pick_style(_spec, str(value), str(_target.get("kind", "")) != HouseLook.KIND_OSM)
	else:
		HouseLook.set_key(_spec, key, value)
	if ROOF_KEYS.has(key):
		_roof_follow(true)
	_dirty3d = true
	_t3d = 0.2
	if not CONTINUOUS_KEYS.has(key) or key == "basement" or key == "hillside":
		_sync_look()


## The mapped solar arrays on this placed house's roof (loader indices).
func roof_solar_arrays() -> Array:
	if _prop_id == "" or _loader == null or not _loader.has_method("solar_arrays_on_house"):
		return []
	return _loader.call("solar_arrays_on_house", _prop_id)


func _refresh_roof_solar() -> void:
	if _look == null or not _look.has_method("set_roof_solar"):
		return
	var infos: Array = []
	for i: int in roof_solar_arrays():
		infos.append(_loader.call("get_solar_array_info", i))
	_look.set_roof_solar(infos, _prop_id != "")


## Puts the roof's solar on the system graph. Returns how many arrays were added.
func add_roof_solar_to_graph() -> int:
	var n := 0
	for i: int in roof_solar_arrays():
		if not bool(_loader.call("is_solar_array_added", i)) and bool(_loader.call("add_solar_array_to_graph", i)):
			n += 1
	_refresh_roof_solar()
	_say("The roof's solar array is on the system graph (press G to see it)" if n > 0
		else "Nothing to add: no array on this roof, or it is on the graph already")
	return n


func _on_look_action(id: String) -> void:
	if id == "roof_solar_add":
		add_roof_solar_to_graph()
	elif id == "roof_solar_edit":
		var arr := roof_solar_arrays()
		if not arr.is_empty():
			var win: Variant = _loader.call("open_solar_array_window", int(arr[0]))
			if win is Node and (win as Node).has_signal("closed"):
				(win as Node).connect("closed", _refresh_roof_solar, CONNECT_DEFERRED)
	elif id == "hillside_fit":
		_hillside_fit()
	elif id == "roof_one":
		_roof_one_ridge()
	elif id == "roof_fit":
		_roof_fit_wings()
	elif id == "style_all" and _loader != null and _loader.has_method("set_street_style"):
		_loader.call("set_street_style", str(_spec.get("street_style", BuildingStylePacks.DEFAULT_ID)))
		_say("Every mapped house here takes this style")
	elif id == "swap" and _is_osm() and _loader != null and _loader.has_method("replace_osm_building"):
		var model := _look.swap_model_id()
		if model != "" and bool(_loader.call("replace_osm_building", _osm_idx, model)):
			close()


## "Draw the floor plan": the outline becomes four walls and the doors and
## windows on the outside move onto the plan. One undo step.
func _draw_floor_plan() -> void:
	if _has_plan:
		return
	if _is_osm():
		_draw_floor_plan_osm()
		return
	_push_undo()
	_doc = HouseDoc.from_footprint(BuildingFeatures.footprint_of(_spec), 1)
	HouseSync.import_elements(_spec, _doc)
	_has_plan = true
	_spec_sig = 0
	_canvas.doc = _doc
	_canvas.si = 0
	_canvas.sel = {}
	_after_spec_change(true)
	_canvas.fit()
	_say("Floor plan drawn from the outline")


## A street house: the first click arms it, the second applies the look,
## turns the house into a placed one with a one-storey plan, and opens that.
func _draw_floor_plan_osm() -> void:
	var btn := _empty.find_child("draw_floor_plan", true, false) as Button
	if not _draw_armed:
		_draw_armed = true
		if btn != null:
			btn.text = "Yes, draw its rooms"
		_set_empty_text()
		_say("Click again: this house becomes one you can draw rooms in. Its look stays.")
		return
	_draw_armed = false
	if _loader == null or not _loader.has_method("extract_house"):
		return
	# The look made so far goes with it, but only when it differs from what the
	# style layer holds: a house nobody restyled must not get a style entry (it
	# would be drawn as its own mesh after "Put the map's house back").
	if not HouseLook.equal_look(_osm_style_of(_osm_idx), HouseLook.osm_style(_spec)):
		_apply_osm()
	var pid := str(_loader.call("extract_house", _osm_idx))
	if pid == "":
		if btn != null:
			btn.text = "Draw the floor plan"
		_set_empty_text()
		return
	retarget({"kind": HouseLook.KIND_PROP, "prop_id": pid})


## The Plan tab's sentence: it says what the second click will do.
func _set_empty_text() -> void:
	if _empty == null:
		return
	var labels := _empty.find_children("*", "Label", true, false)
	if labels.is_empty():
		return
	var lbl: Label = labels[0]
	var t := "This house has no floor plan yet. Draw one to edit its rooms, or just change how it looks."
	if _is_osm():
		t = "This house comes from the map and has no floor plan. Draw one to edit its rooms: its look stays. Or just change how it looks."
		if _draw_armed:
			t = "Click again to turn this house into one you can draw rooms in. Its look stays; the map's house is replaced."
	lbl.text = t


func _set_doc(d: Dictionary) -> void:
	_doc = d
	_canvas.doc = _doc
	_canvas.si = clampi(_canvas.si, 0, HouseDoc.count(_doc) - 1)
	_canvas.sel = {}
	_canvas.refresh()                   # its rooms cache is keyed on a rev, not on the doc
	_sync_undo()
	_all_changed()


## The automatic wiring's new plan: the same house with other fixtures and runs.
func _take_doc(d: Dictionary) -> void:
	_doc = d
	_canvas.doc = _doc


func _after_edit() -> void:
	_canvas.refresh()
	_all_changed()


func _all_changed(rebuild_storeys: bool = true) -> void:
	_roof_follow()
	_dirty = true
	_dirty3d = true
	_insp_dirty = true
	_svc_due = 0.5
	_sync_underlay()
	if rebuild_storeys:
		_rebuild_storeys()
	_sync_undo()


func _process(delta: float) -> void:
	if not _active:
		return
	if _drop != null:
		_drop.tick()
	_dirty_t += delta
	if _svc_due > 0.0 and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_svc_due -= delta
		if _svc_due <= 0.0 and _svc != null and _has_plan:
			_svc.follow()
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
	if not _roof_pieces().is_empty() and _has_plan:
		found.append_array(RoofPieces.check(_roof_pieces(),
			HouseDoc.storey_footprint(_doc, HouseDoc.count(_doc) - 1)))
	if _has_plan:
		_canvas.outside_spec = _spec
		for oc: Dictionary in HouseOutdoor.check(_doc, _spec):
			found.append(oc)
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
	selection()      # the shared selection follows what the inspector is about to show
	for c in _insp_box.get_children():
		_insp_box.remove_child(c)
		c.queue_free()
	var sel := _canvas.sel
	var plan := _plan()
	if _canvas.tool == "roof":
		_insp_roof()
		return
	if _canvas.tool == "outside":
		_insp_outside()
		return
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
			var vrec := HousePlan.void_rec(plan, str(sel["id"]))
			if HouseVault.is_area(vrec):
				var vid := str(sel["id"])
				_insp_box.add_child(KVRow.make("Open to above", "The ceiling follows the roof"))
				_insp_box.add_child(_len_edit("ins_vault_depth", "Under the roof", float(vrec.get("depth", HouseVault.DEPTH_DEFAULT)),
					func(v: float) -> void: _edit_then(func() -> void: HousePlanEdit.set_void(_plan(), vid, {"depth": v})),
					"How far the ceiling hangs under the roof: rafters and insulation."))
				var vb := FormRow.check("Beams", "Exposed beams", func(on: bool) -> void:
					_edit_then(func() -> void: HousePlanEdit.set_void(_plan(), vid, {"beams": on})),
					"A ridge beam and collar ties under the roof.", "ins_vault_beams")
				(vb.control as CheckBox).set_pressed_no_signal(bool(vrec.get("beams", false)))
				var vw := FormRow.check("", "Painted white", func(on: bool) -> void:
					_edit_then(func() -> void: HousePlanEdit.set_void(_plan(), vid, {"beam_white": on})),
					"The beams painted white, not left as wood.", "ins_vault_beam_white")
				(vw.control as CheckBox).set_pressed_no_signal(bool(vrec.get("beam_white", false)))
				var vr := FormRow.check("", "Along the slope", func(on: bool) -> void:
					_edit_then(func() -> void: HousePlanEdit.set_void(_plan(), vid, {"beam_rafters": on})),
					"Rafters from the ridge down each slope, not ties across the room.", "ins_vault_beam_rafters")
				(vr.control as CheckBox).set_pressed_no_signal(bool(vrec.get("beam_rafters", false)))
				_insp_box.add_child(vb)
				_insp_box.add_child(vw)
				_insp_box.add_child(vr)
				if HouseVault.pieces_for(_view_spec()).is_empty():
					_hint_insp("This house has a flat roof, so there is nothing to open to: give it a pitched roof first.")
			else:
				var vid2 := str(sel["id"])
				_insp_box.add_child(KVRow.make("Open to below", "Delete removes it"))
				var vr := FormRow.option("Railing", HouseRails.options(), func(v: Variant) -> void:
					_edit_then(func() -> void: HousePlanEdit.set_void(_plan(), vid2, {"rail": str(v)})),
					"The guard round the opening's edge", "ins_void_rail")
				FormRow.select_meta(vr.control as OptionButton, HouseRails.style_of(vrec.get("rail", "bars")))
				_insp_box.add_child(vr)
		"zone", "zone_corner":
			if not HousePlan.zone(plan, str(sel["id"])).is_empty():
				_insp_zone(plan, str(sel["id"]))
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
	_insp_furn_size(uid, it)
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


## Width / depth / height rows for a piece that can change size, named sizes
## (a bed's twin to king), and a furniture piece's colour.
func _insp_furn_size(uid: String, it: Dictionary) -> void:
	var rz := HouseHandles.item_ranges(it)
	var size: Vector2 = it["size"]
	var h := HousePick3D.item_height(it)
	if rz.is_empty():
		_insp_box.add_child(KVRow.make("Size", "%s x %s, %s high" % [HousePlanEdit.format_length(size.x),
			HousePlanEdit.format_length(size.y), HousePlanEdit.format_length(h)]))
		return
	var names := {"w": "Width", "d": "Depth", "h": "Height"}
	var tips := {"w": "Side to side", "d": "Front to back", "h": "Floor to top"}
	for ax: String in ["w", "d", "h"]:
		if not rz.has(ax):
			continue
		var cur := size.x if ax == "w" else (size.y if ax == "d" else h)
		var lim: Array = rz[ax]
		var tip := "%s, from %s to %s" % [tips[ax], HousePlanEdit.format_length(float(lim[0])),
			HousePlanEdit.format_length(float(lim[1]))]
		var axis := ax
		_insp_box.add_child(_len_edit("furn_%s" % ax, str(names[ax]), cur,
			func(v: float) -> void: _furn_set_size(uid, axis, v), tip))
	var fk := str(it.get("furniture_kind", ""))
	var pres := HomeFurniture.presets(fk) if fk != "" else []
	if not pres.is_empty():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var now := HomeFurniture.preset_of(fk, Vector3(size.x, size.y, h))
		for p in pres:
			var b := Button.new()
			b.name = "furn_size_%s" % str(p[0]).to_lower()
			b.text = str(p[0])
			b.toggle_mode = true
			b.button_pressed = str(p[0]) == now
			b.focus_mode = Control.FOCUS_NONE
			b.tooltip_text = "%s x %s" % [HousePlanEdit.format_length(float(p[1][0])), HousePlanEdit.format_length(float(p[1][1]))]
			UITheme.style_button(b)
			var wd: Array = p[1]
			b.pressed.connect(func() -> void: _furn_resize_to(uid, Vector2(float(wd[0]), float(wd[1])), -1.0), CONNECT_DEFERRED)
			row.add_child(b)
		_insp_box.add_child(FormRow.make("Size", row, "Standard sizes", "", "furn_presets"))
	if it.get("furniture_spec") is Dictionary:
		var pick := ColorPickerButton.new()
		pick.name = "furn_color"
		pick.color = HomeFurniture.color_of(it["furniture_spec"] as Dictionary)
		pick.edit_alpha = false
		pick.custom_minimum_size = Vector2(60, 24)
		pick.popup_closed.connect(func() -> void: _furn_set_color(uid, pick.color), CONNECT_DEFERRED)
		_insp_box.add_child(FormRow.make("Colour", pick, "The fabric, paint or porcelain colour", "", "furn_color_row"))


## One side typed: the piece grows or shrinks about its middle.
func _furn_set_size(uid: String, axis: String, v: float) -> void:
	var it := _canvas.furn_item(uid)
	if it.is_empty():
		return
	var size: Vector2 = it["size"]
	if axis == "w":
		size.x = v
	elif axis == "d":
		size.y = v
	_furn_resize_to(uid, size, v if axis == "h" else -1.0)


func _furn_resize_to(uid: String, size: Vector2, height: float) -> void:
	var it := _canvas.furn_item(uid)
	if it.is_empty():
		return
	var cl := HouseHandles.item_clamp(it, Vector3(size.x, size.y, height))
	# A field commits on Enter AND when it loses focus: the second, unchanged one
	# must not take an undo step (Ctrl+Z would then undo nothing).
	var cur: Vector2 = it["size"]
	var cur_h := float(it.get("height", -1.0))
	if absf(cl.x - cur.x) < 0.0005 and absf(cl.y - cur.y) < 0.0005 \
			and (height <= 0.0 or absf(cl.z - cur_h) < 0.0005):
		return
	_on_furn_resize(uid, Vector2(cl.x, cl.y), it["centre"], cl.z if height > 0.0 else -1.0)
	_insp_dirty = true


func _furn_set_color(uid: String, col: Color) -> void:
	var it := _canvas.furn_item(uid)
	if it.is_empty():
		return
	var main := _main if _main != null else get_tree().current_scene
	_push_undo()
	if not HouseSpaces.set_item_color(main, it, col):
		_pop_undo()
	_refresh_furniture()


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
	var shown := e.text
	var submit := func(t: String) -> void:
		# text the player never changed is no edit: the shown length is rounded, and a focus
		# loss on a rebuilt card must not push an undo step or nudge the value
		if t == shown:
			return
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
	var tr := FormRow.option("Type", [["door", "Door"], ["window", "Window"], ["opening", "Doorway"], ["fireplace", "Fireplace"]], func(v: Variant) -> void:
		_edit_then(func() -> void:
			var d := HousePlan._opening_defaults(str(v))
			HousePlanEdit.set_opening(_plan(), oid, {"type": str(v), "h": d["h"], "sill": d["sill"],
				"style": d["style"], "swing": d["swing"]})), "", "ins_type")
	FormRow.select_meta(tr.control as OptionButton, typ)
	_insp_box.add_child(tr)
	if typ == "fireplace":
		_insp_fireplace(plan, oid)
		return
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
		var gr := FormRow.option("Panes", WINDOW_GRIDS, func(v: Variant) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_opening(_plan(), oid, {"grid": str(v)})),
			"Glazing bars that divide each sash into small panes", "ins_grid")
		FormRow.select_meta(gr.control as OptionButton, str(o.get("grid", "")))
		_insp_box.add_child(gr)
		_insp_box.add_child(_len_edit("ins_bay", "Bay depth", float(o.get("bay_m", 0.0)), func(v: float) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_opening(_plan(), oid, {"bay_m": clampf(v, 0.0, 1.2)})),
			"How far the window stands out of the wall as a box bay. 0 = flat in the wall."))
	if typ == "door" and str(o["style"]) == "garage":
		var gstyles: Array = []
		for gs: String in HouseGarage.STYLES:
			gstyles.append([gs, str(HouseGarage.STYLE_LABELS[gs])])
		var gm := FormRow.option("Opens by", gstyles, func(v: Variant) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_opening(_plan(), oid, {"garage_style": str(v)})),
			"How the garage door moves in the 3D view", "ins_garage_style")
		FormRow.select_meta(gm.control as OptionButton, str(o.get("garage_style", "sectional")))
		_insp_box.add_child(gm)
		var gl := FormRow.option("Door look", _garage_looks(), func(v: Variant) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_opening(_plan(), oid, {"garage_look": str(v)})),
			"What the garage door looks like, however it opens", "ins_garage_look")
		FormRow.select_meta(gl.control as OptionButton, str(o.get("garage_look", "")))
		_insp_box.add_child(gl)
	if typ == "door":
		var sw := FormRow.option("Hinge", [["l", "Near end"], ["r", "Far end"]], func(v: Variant) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_opening(_plan(), oid, {"swing": str(v)})), "", "ins_swing")
		FormRow.select_meta(sw.control as OptionButton, str(o["swing"]))
		_insp_box.add_child(sw)
		var fl := FormRow.check("Opens", "Other side", func(on: bool) -> void:
			_edit_then(func() -> void: HousePlanEdit.set_opening(_plan(), oid, {"flip": on})), "", "ins_flip")
		(fl.control as CheckBox).set_pressed_no_signal(bool(o["flip"]))
		_insp_box.add_child(fl)
	_style_rows(typ)


# --- copy a style, give it to others -------------------------------------------------

var _style_clip: Dictionary = {}       ## HousePlanEdit.opening_style of the one copied
var _style_size := false               ## paste the size as well as the look
var _style_paint := false              ## every window or door clicked takes the copied style
var _style_last := ""                  ## the opening the paint last touched


func _style_rows(typ: String) -> void:
	_insp_box.add_child(SectionHeader.make("Style"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var mk := func(id: String, text: String, icon: String, tip: String, cb: Callable) -> Button:
		var b := Button.new()
		b.name = id
		b.text = text
		UiIcons.apply(b, icon, tip)
		UITheme.style_button(b)
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(cb, CONNECT_DEFERRED)
		row.add_child(b)
		return b
	mk.call("ins_copy_style", "Copy", "copy", "Copy this one's style and size (Ctrl+Shift+C)", func() -> void: copy_style())
	var same := not _style_clip.is_empty() and str(_style_clip.get("type", "")) == typ
	var pb: Button = mk.call("ins_paste_style", "Paste", "layers", "Give this one the copied style (Ctrl+Shift+V)", func() -> void: paste_style())
	pb.disabled = not same
	_insp_box.add_child(row)
	var sz := FormRow.check("", "Paste the size too", func(on: bool) -> void: _style_size = on,
		"Paste also sets the width, height and sill height. Each one keeps its place.", "ins_style_size")
	(sz.control as CheckBox).set_pressed_no_signal(_style_size)
	_insp_box.add_child(sz)
	var pt := FormRow.check("", "Paint it on what I click", func(on: bool) -> void: set_style_paint(on),
		"While this is on, every %s you click (on the plan or in 3D) takes the copied style. Esc ends it." % ("door" if typ == "door" else "window"), "ins_style_paint")
	(pt.control as CheckBox).set_pressed_no_signal(_style_paint)
	(pt.control as CheckBox).disabled = _style_clip.is_empty()
	_insp_box.add_child(pt)
	if not _style_clip.is_empty():
		_hint_insp("Copied: a %s%s." % [str(_style_clip["type"]), "" if same else " (it only goes onto another " + str(_style_clip["type"]) + ")"])


## Copies the selected window's or door's style. False when none is selected.
func copy_style() -> bool:
	var sel: Dictionary = _canvas.sel
	if str(sel.get("kind", "")) != "opening":
		_say("Select a window or a door first")
		return false
	var st := HousePlanEdit.opening_style(_plan(), str(sel["id"]))
	if st.is_empty() or str(st["type"]) == "fireplace":
		return false
	_style_clip = st
	_style_last = str(sel["id"])
	_insp_dirty = true
	_say("Style copied: select another %s and paste, or tick Paint" % str(st["type"]))
	return true


## Gives the selected opening the copied style (ONE undo step). False when it did
## not take it.
func paste_style() -> bool:
	var sel: Dictionary = _canvas.sel
	if _style_clip.is_empty() or str(sel.get("kind", "")) != "opening":
		_say("Copy a style first, then select the one to give it to")
		return false
	var oid := str(sel["id"])
	if not (_plan()["openings"] as Dictionary).has(oid):
		return false
	if str(_plan()["openings"][oid]["type"]) != str(_style_clip["type"]):
		_say("That style is a %s's: it only goes onto another %s" % [str(_style_clip["type"]), str(_style_clip["type"])])
		return false
	_push_undo()
	if not HousePlanEdit.paste_opening_style(_plan(), oid, _style_clip, _style_size):
		_pop_undo()
		if _style_size:
			_say("It does not fit there at that size, or it already looks like that")
		return false
	_after_edit()
	return true


func set_style_paint(on: bool) -> void:
	_style_paint = on and not _style_clip.is_empty()
	_style_last = str(_canvas.sel.get("id", "")) if _style_paint else ""
	_insp_dirty = true
	if _style_paint:
		_say("Click the %ss to give the style to. Esc ends it." % str(_style_clip["type"]))


func style_paint_on() -> bool:
	return _style_paint


## Called when the selection changes: with Paint on, a newly picked opening takes the style.
func _style_paint_pick() -> void:
	if not _style_paint or _style_clip.is_empty():
		return
	var sel: Dictionary = _canvas.sel
	if str(sel.get("kind", "")) != "opening" or str(sel.get("id", "")) == _style_last:
		return
	_style_last = str(sel["id"])
	paste_style.call_deferred()


func _insp_fireplace(plan: Dictionary, oid: String) -> void:
	var o: Dictionary = plan["openings"][oid]
	var set_fp := func(patch: Dictionary) -> void:
		_edit_then(func() -> void:
			if not HousePlanEdit.set_opening(_plan(), oid, patch):
				_say("It does not fit there"))
	var wl: Dictionary = plan["walls"][str(o["wall"])]
	var t := float(wl["t"])
	var sd := FormRow.option("Open on", [["l", "Left side"], ["r", "Right side"], ["both", "Both sides"]], func(v: Variant) -> void:
		set_fp.call({"sides": str(v)}), "Which face of the wall the fire opens on (left / right walking the wall from its first corner). Both = a see-through fireplace.", "ins_fire_sides")
	FormRow.select_meta(sd.control as OptionButton, str(o["sides"]))
	_insp_box.add_child(sd)
	_insp_box.add_child(_len_edit("ins_w", "Opening width", float(o["w"]), func(v: float) -> void: set_fp.call({"w": v})))
	_insp_box.add_child(_len_edit("ins_h", "Opening height", float(o["h"]), func(v: float) -> void: set_fp.call({"h": v})))
	_insp_box.add_child(_len_edit("ins_sill", "Raised hearth", float(o["sill"]), func(v: float) -> void:
		set_fp.call({"sill": clampf(v, 0.0, 0.9)}), "How high the firebox floor stands off the room's floor. 0 = a hearth on the floor."))
	var bauto := HouseFireplace.breast(o, t, str(HouseFireplace.open_sides(o)[0]))
	_insp_box.add_child(_len_edit("ins_breast", "Breast depth", bauto, func(v: float) -> void:
		set_fp.call({"breast_m": clampf(v, 0.0, 1.5)}),
		"How far the masonry stands out of the wall. The wall is %s thick; a firebox needs about %s." % [
			HousePlanEdit.format_length(t), HousePlanEdit.format_length(HouseFireplace.FIREBOX_D + HouseFireplace.BACK_T)]))
	if float(o.get("breast_m", -1.0)) >= 0.0:
		var ba := Button.new()
		ba.name = "ins_breast_auto"
		ba.text = "Breast: as deep as it needs"
		UITheme.style_button(ba)
		ba.focus_mode = Control.FOCUS_NONE
		ba.pressed.connect(func() -> void: set_fp.call({"breast_m": -1.0}), CONNECT_DEFERRED)
		_insp_box.add_child(ba)
	_insp_box.add_child(_len_edit("ins_hearth", "Hearth depth", float(o["hearth_m"]), func(v: float) -> void:
		set_fp.call({"hearth_m": v}), "How far the hearth stone reaches into the room"))
	var su := FormRow.option("Surround", FIRE_SURROUNDS, func(v: Variant) -> void: set_fp.call({"surround": str(v)}), "", "ins_fire_surround")
	FormRow.select_meta(su.control as OptionButton, str(o["surround"]))
	_insp_box.add_child(su)
	var bf := FormRow.option("Chimney breast", [["", "Like the surround"], ["planks", "White boards"]],
		func(v: Variant) -> void: set_fp.call({"breast_finish": str(v)}),
		"What the masonry standing out of the wall is faced with", "ins_fire_breast")
	FormRow.select_meta(bf.control as OptionButton, str(o.get("breast_finish", "")))
	_insp_box.add_child(bf)
	var mn := FormRow.check("Mantel", "A shelf over it", func(on: bool) -> void: set_fp.call({"mantel": on}), "", "ins_fire_mantel")
	(mn.control as CheckBox).set_pressed_no_signal(bool(o["mantel"]))
	_insp_box.add_child(mn)
	var lt := FormRow.check("Fire", "Lit", func(on: bool) -> void: set_fp.call({"lit": on}), "A fire burns in it in the 3D view", "ins_fire_lit")
	(lt.control as CheckBox).set_pressed_no_signal(bool(o["lit"]))
	_insp_box.add_child(lt)
	var ch := Button.new()
	ch.name = "ins_fire_chimney"
	ch.text = "Put the chimney over it"
	UiIcons.apply(ch, "house", "A chimney through the roof right over this fireplace (the house's look)")
	UITheme.style_button(ch)
	ch.focus_mode = Control.FOCUS_NONE
	ch.pressed.connect(func() -> void: _chimney_over_fireplace(oid), CONNECT_DEFERRED)
	_insp_box.add_child(ch)


## The house's roof chimney moved over a fireplace (ONE undo step).
func _chimney_over_fireplace(oid: String) -> void:
	var plan := _plan()
	if not (plan["openings"] as Dictionary).has(oid):
		return
	var o: Dictionary = plan["openings"][oid]
	var c: Vector2 = HouseFireplace.plan_marks(plan, oid)["fire"]
	_push_undo()
	HouseLook.set_key(_spec, "chimney", true)
	HouseLook.set_key(_spec, "chimney_at", [snappedf(c.x, 0.01), snappedf(c.y, 0.01)])
	HouseLook.set_key(_spec, "chimney_material", "brick" if str(o["surround"]) == "brick" else "stone")
	_dirty3d = true
	_t3d = 0.2
	_sync_look()
	_say("The chimney stands over the fireplace")


## A space (a zone): part of a room marked by its use, with no walls of its own.
func _insp_zone(plan: Dictionary, zid: String) -> void:
	var z := HousePlan.zone(plan, zid)
	var nm := FormRow.text_edit("Name", "Kitchen", func(_t: String) -> void: pass, "", "ins_zone_name")
	var ne := nm.control as LineEdit
	ne.text = str(z.get("name", ""))
	var commit_name := func(t: String) -> void:
		if t.strip_edges() == str(z.get("name", "")):
			return
		_edit_then(func() -> void: HousePlan.set_zone(_plan(), zid, {"name": t.strip_edges()}))
	ne.text_submitted.connect(commit_name)
	ne.focus_exited.connect(func() -> void: commit_name.call(ne.text))
	_insp_box.add_child(nm)
	var ty := FormRow.option("Use", SPACE_TYPES, func(v: Variant) -> void:
		_edit_then(func() -> void: HousePlan.set_zone(_plan(), zid, {"type": str(v)})), "What the space is for: a kitchen gets its counters and cooks, a bedroom its sleepers", "ins_zone_type")
	FormRow.select_meta(ty.control as OptionButton, str(z.get("type", "")))
	_insp_box.add_child(ty)
	var fl := FormRow.option("Floor", FLOORS, func(v: Variant) -> void:
		_edit_then(func() -> void: HousePlan.set_zone(_plan(), zid, {"floor": str(v)})), "Its own floor (a tiled kitchen in a wood-floored room). Default = the room's.", "ins_zone_floor")
	FormRow.select_meta(fl.control as OptionButton, str(z.get("floor", "")))
	_insp_box.add_child(fl)
	var area := HouseGeo.area(HousePlan.zone_poly(z))
	_insp_box.add_child(KVRow.make("Area", "%.1f m²" % area))
	var host := HousePlan.room_at(plan, HousePlan._centroid(HousePlan.zone_poly(z)))
	_insp_box.add_child(KVRow.make("In", str(host.get("name", "")) if not host.is_empty() and str(host.get("name", "")) != "" else ("a room" if not host.is_empty() else "no room")))
	_hint_insp("Drag a corner to reshape it, drag inside to move it.")


const WINDOW_GRIDS := [["", "Plain glass"], ["colonial", "Small panes all over"], ["cross", "Four panes a sash"], ["craftsman", "Small panes across the top"]]
const FRAMES := [["", "Painted columns"], ["wood", "Timber"], ["dark", "Dark-stained timber"], ["grey", "Weathered timber"]]


static func _garage_looks() -> Array:
	var out: Array = []
	for lk: String in HouseGarage.LOOKS:
		out.append([lk, str(HouseGarage.LOOK_LABELS[lk])])
	return out


## The frame rows a roofed porch and a pergola share: what it is made of and how heavy.
func _insp_frame_rows(o: Dictionary, id: String, with_header: bool) -> void:
	var fm := FormRow.option("Frame", FRAMES, func(v: Variant) -> void:
		_outdoor_edit("", func() -> void:
			if str(v) == "":
				HouseOutdoor.find(_doc, id).erase("frame")
			else:
				HouseOutdoor.set_keys(_doc, id, {"frame": str(v)})), "What the posts and beams are made of", "out_frame")
	FormRow.select_meta(fm.control as OptionButton, str(o.get("frame", "")))
	_insp_box.add_child(fm)
	_insp_box.add_child(_len_edit("out_post", "Post size", HouseOutdoorBuilder.post_w(o), func(v: float) -> void:
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"post_m": clampf(v, 0.06, 0.5)})),
		"How thick the posts are"))
	_insp_box.add_child(_len_edit("out_post_gap", "Post spacing", HouseOutdoor.post_gap(o), func(v: float) -> void:
		_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"post_gap_m": clampf(v, 0.6, 12.0)})),
		"The widest gap between two posts along an open edge"))
	if with_header:
		_insp_box.add_child(_len_edit("out_header", "Beam depth", HouseOutdoorBuilder.header_h(o), func(v: float) -> void:
			_outdoor_edit("", func() -> void: HouseOutdoor.set_keys(_doc, id, {"header_m": clampf(v, 0.1, 0.6)})),
			"How deep the beam over the posts is"))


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
	if _canvas.si == HouseDoc.count(_doc) - 1:
		_ceiling_rows(r, ensure)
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


## The Ceiling rows of a top-storey room's card (HouseVault): Flat / Vaulted /
## Tray, how far under the roof it hangs, the tray's flat height, exposed beams.
func _ceiling_rows(r: Dictionary, ensure: Callable) -> void:
	var cur := HouseVault.setting(r)
	var kind := str(cur.get("kind", "flat"))
	var write := func(patch: Dictionary) -> void:
		var base: Dictionary = {"kind": kind,
			"depth": float(cur.get("depth", HouseVault.DEPTH_DEFAULT)),
			"tray_h": float(cur.get("tray_h", HouseVault.TRAY_DEFAULT_M)),
			"beams": bool(cur.get("beams", false))}
		base.merge(patch, true)
		_edit_then(func() -> void:
			var id: String = ensure.call()
			HousePlanEdit.set_room(_plan(), id, {"ceiling": base}))
	var ce := FormRow.option("Ceiling", [["flat", "Flat"], ["vaulted", "Vaulted (follows the roof)"],
		["tray", "Tray (vaulted, flat middle)"]], func(v: Variant) -> void:
			write.call({"kind": str(v)}), "Vaulted: no attic over this room, the ceiling follows the roof's slope.", "ins_ceiling")
	FormRow.select_meta(ce.control as OptionButton, kind)
	_insp_box.add_child(ce)
	if kind == "flat":
		return
	_insp_box.add_child(_len_edit("ins_ceiling_depth", "Under the roof", float(cur["depth"]),
		func(v: float) -> void: write.call({"depth": v}),
		"How far the ceiling hangs under the roof: rafters and insulation."))
	if kind == "tray":
		_insp_box.add_child(_len_edit("ins_ceiling_tray", "Flat at", float(cur["tray_h"]),
			func(v: float) -> void: write.call({"tray_h": v}), "The height of the flat middle over this room's floor."))
	else:
		var bm := FormRow.check("Beams", "Exposed beams", func(on: bool) -> void:
			write.call({"beams": on}), "A ridge beam and collar ties under the roof.", "ins_ceiling_beams")
		(bm.control as CheckBox).set_pressed_no_signal(bool(cur["beams"]))
		_insp_box.add_child(bm)


func _stair_shape_rows(rec: Dictionary, set_cb: Callable, prefix: String) -> void:
	var shapes: Array = []
	for s: String in HouseStair.SHAPES:
		shapes.append([s, s.capitalize() if s != "l" and s != "u" else s.to_upper() + " shape"])
	var sh := FormRow.option("Shape", shapes, func(v: Variant) -> void:
		set_cb.call("shape", str(v))
		if prefix == "new_":
			_rebuild_tool_opts.call_deferred(), "", prefix + "shape")
	FormRow.select_meta(sh.control as OptionButton, str(rec.get("shape", "straight")))
	var parent: VBoxContainer = _opts_box if prefix == "new_" else _insp_box
	parent.add_child(sh)
	var tn := FormRow.option("Turns", [["left", "Left going up"], ["right", "Right going up"]], func(v: Variant) -> void:
		set_cb.call("turn", str(v)), "", prefix + "turn")
	FormRow.select_meta(tn.control as OptionButton, str(rec.get("turn", "left")))
	parent.add_child(tn)
	if str(rec.get("shape", "straight")) == "spiral":
		# a spiral has no width or heading of its own: its size is the radius, and where the
		# first step stands is an angle round the post
		parent.add_child(_len_edit(prefix + "radius", "Radius", float(rec.get("radius_m", HouseStair.SPIRAL_R)), func(v: float) -> void:
			set_cb.call("radius_m", v), "From the post's middle to the outside of the steps"))
		var st0 := FormRow.spin("First step at", -360.0, 360.0, 15.0, "°", func(v: float) -> void: set_cb.call("start_deg", v),
			"Where the bottom step stands round the post: 0 = east of it, 90 = south. R turns it a quarter turn.", prefix + "start")
		(st0.control as SpinBox).set_value_no_signal(float(rec.get("start_deg", 0.0)))
		parent.add_child(st0)
		var sw := FormRow.spin("Turns through", 0.0, HouseStair.SWEEP_MAX_DEG, 15.0, "°", func(v: float) -> void: set_cb.call("sweep_deg", v),
			"How far round the stair goes from the bottom step to stepping off: 180 = half a turn. 0 = as far as its steps take it (24° a step).", prefix + "sweep")
		(sw.control as SpinBox).set_value_no_signal(float(rec.get("sweep_deg", 0.0)))
		parent.add_child(sw)
		var ld := FormRow.spin("Top landing", 0.0, HouseStair.LANDING_MAX_DEG, 5.0, "°", func(v: float) -> void: set_cb.call("landing_deg", v),
			"A landing at the top, level with the floor above, this wide round the post. 0 = none: the last step meets the floor.", prefix + "landing")
		(ld.control as SpinBox).set_value_no_signal(float(rec.get("landing_deg", 0.0)))
		parent.add_child(ld)
		parent.add_child(_len_edit(prefix + "landing_run", "Landing reaches", float(rec.get("landing_run_m", 0.0)), func(v: float) -> void:
			set_cb.call("landing_run_m", v), "A straight landing out from the top of the stair, level with the floor above, this far past the steps: to bridge to a floor edge. 0 = none."))
		parent.add_child(_len_edit(prefix + "landing_w", "Landing width", float(rec.get("landing_w_m", 0.0)), func(v: float) -> void:
			set_cb.call("landing_w_m", v), "How wide the straight landing is. 0 = as wide as the top of the stair."))
		_stair_common_rows(rec, set_cb, prefix, parent)
		return
	parent.add_child(_len_edit(prefix + "width", "Width", float(rec.get("width_m", HouseStair.WIDTH_M)), func(v: float) -> void:
		set_cb.call("width_m", v)))
	var yaw := FormRow.spin("Direction", -360.0, 360.0, 15.0, "°", func(v: float) -> void: set_cb.call("yaw_deg", v), "", prefix + "yaw")
	(yaw.control as SpinBox).set_value_no_signal(float(rec.get("yaw_deg", 0.0)))
	parent.add_child(yaw)
	_stair_common_rows(rec, set_cb, prefix, parent)


## Rows every stair shape has: how many steps, and its railing.
func _stair_common_rows(rec: Dictionary, set_cb: Callable, prefix: String, parent: VBoxContainer) -> void:
	var stp := FormRow.spin("Steps", 0.0, float(HouseStair.STEPS_MAX), 1.0, "", func(v: float) -> void: set_cb.call("steps", int(v)),
		"How many steps the stair climbs in. 0 = the fewest that keep each step comfortable (under 19 cm).", prefix + "steps")
	(stp.control as SpinBox).set_value_no_signal(float(rec.get("steps", 0)))
	parent.add_child(stp)
	var rl := FormRow.option("Railing", HouseRails.options(), func(v: Variant) -> void: set_cb.call("rail", str(v)),
		"The stair's railing, and the guard round its opening in the floor above", prefix + "rail")
	FormRow.select_meta(rl.control as OptionButton, HouseRails.style_of(rec.get("rail", "bars")))
	parent.add_child(rl)


func _insp_stair(sid: String) -> void:
	var st := HouseDoc.stair(_doc, sid)
	_stair_shape_rows(st, func(k: String, v: Variant) -> void:
		_edit_then(func() -> void: HousePlanEdit.set_stair(_doc, sid, {k: v})), "ins_")
	var sol := HouseDoc.stair_solved(_doc, sid)
	_insp_box.add_child(KVRow.make("Each step", "%s high (%d steps)" % [HousePlanEdit.format_length(float(sol["riser"])), int(sol["n"])]))
	if float(sol["riser"]) > HouseStair.MAX_RISER_M + 0.005:
		_hint_insp("These steps are steeper than a comfortable stair (%s each): add steps." % HousePlanEdit.format_length(float(sol["riser"])))
	if str(st["shape"]) == "spiral" and not (sol.get("spiral", {}) as Dictionary).is_empty():
		var sp: Dictionary = sol["spiral"]
		_insp_box.add_child(KVRow.make("Goes round", "%d°, %.1f° a step" % [roundi(float(sp["sweep_deg"])), float(sp["tread_deg"])]))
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
	var key := "start_deg" if str(st.get("shape", "")) == "spiral" else "yaw_deg"
	_edit_then(func() -> void:
		HousePlanEdit.set_stair(_doc, sid, {key: fposmod(float(st.get(key, 0.0)) + deg, 360.0)}))


# --- keys -----------------------------------------------------------------------

## A draw tool (walls, rooms, doors, decks, roof, dormers ...) or a half-made line is live: Esc
## stops it from anywhere in the window.
func draw_tool_live() -> bool:
	if _canvas == null or not _has_plan:
		return false
	if DRAW_TOOLS.has(_canvas.tool) or _canvas.draft_active():
		return true
	if _canvas.svc_pick != "" or _canvas.svc_first != "" or not _canvas.svc_members.is_empty():
		return true
	return _facade != null and _facade.armed_tool() != ""


## Esc ahead of every control: a focused field, a button, the 3D view, the plan. It ends the
## half-made line first and the tool second.
func _input(e: InputEvent) -> void:
	if not _active or not visible or not (e is InputEventKey):
		return
	var k := e as InputEventKey
	if not k.pressed or k.echo or k.keycode != KEY_ESCAPE or k.ctrl_pressed:
		return
	if get_viewport().gui_is_dragging() or not draw_tool_live():
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus != null and (focus is LineEdit or focus is TextEdit):
		focus.release_focus()
	get_viewport().set_input_as_handled()
	press_escape()


## What one Esc does to the draw tools. Also what the harness calls.
func press_escape() -> bool:
	if _drop != null and _drop.cancel_drag():
		return true
	if _tab == 1:
		if _handles != null and _handles.cancel():
			return true
		if _facade != null and _facade.handle_escape():
			return true
	if _has_plan:
		var ev := InputEventKey.new()
		ev.keycode = KEY_ESCAPE
		ev.pressed = true
		if _canvas.handle_key(ev):
			return true
	if _canvas.tool != "select" or _canvas.svc_pick != "":
		_set_tool("select")
		return true
	return false


func _unhandled_key_input(e: InputEvent) -> void:
	if not _active or not (e is InputEventKey):
		return
	var k := e as InputEventKey
	if not k.pressed:
		return
	if k.keycode == KEY_R and not k.ctrl_pressed and _drop != null and _drop.dragging:
		_drop.turn(-90.0 if k.shift_pressed else 90.0)
		get_viewport().set_input_as_handled()
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return
	if _tab == 1 and not k.ctrl_pressed:
		if k.keycode == KEY_ESCAPE and _handles != null and _handles.cancel():
			get_viewport().set_input_as_handled()
			return
		if k.keycode == KEY_ESCAPE and _facade.handle_escape():
			get_viewport().set_input_as_handled()
			return
		if (k.keycode == KEY_DELETE or k.keycode == KEY_BACKSPACE) and _facade.selected_index() >= 0:
			_facade.delete_selected()
			get_viewport().set_input_as_handled()
			return
		if (k.keycode == KEY_DELETE or k.keycode == KEY_BACKSPACE) and _has_plan and _delete_3d():
			get_viewport().set_input_as_handled()
			return
	if _has_plan and _canvas.visible and _canvas.handle_key(k):
		get_viewport().set_input_as_handled()
		return
	if k.ctrl_pressed:
		if k.shift_pressed and k.keycode == KEY_C and _has_plan:
			copy_style()
			get_viewport().set_input_as_handled()
			return
		if k.shift_pressed and k.keycode == KEY_V and _has_plan:
			paste_style()
			get_viewport().set_input_as_handled()
			return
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
		if _style_paint:
			set_style_paint(false)
			get_viewport().set_input_as_handled()
			return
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
		if _tab == 1:
			look_from("fit")
		else:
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
			var rk := "start_deg" if str(_canvas.stair_opts.get("shape", "")) == "spiral" else "yaw_deg"
			_canvas.stair_opts[rk] = fposmod(float(_canvas.stair_opts.get(rk, 0.0)) + 90.0, 360.0)
			_canvas.queue_redraw()
		get_viewport().set_input_as_handled()
		return
	for t: Array in TOOL_DEFS:
		if int(t[3]) != 0 and int(t[3]) == k.keycode:
			_set_tool(str(t[0]))
			get_viewport().set_input_as_handled()
			return


# --- apply ----------------------------------------------------------------------

## Writes the plan into the house. A placed house stays open after; a new
## design goes to the placement ghost and the designer closes.
func apply() -> Dictionary:
	_canvas.cancel_draft()
	if _is_osm():
		return _apply_osm()
	if not _has_plan:
		return _apply_look_only()
	_roof_follow()
	# A porch / steps element still on the spec becomes plan objects now, so what is saved is
	# what the next opening finds (the open-time migration then has nothing to do).
	if HouseOutdoor.needs_migration(_spec):
		var mig := HouseOutdoor.migrate(_spec, _doc)
		if int(mig["count"]) > 0:
			_doc = mig["doc"]
			_spec["elements"] = mig["elements"]
			_canvas.doc = _doc
			_canvas.refresh()
			_all_changed()
	var spec := HouseSync.apply_plan(_spec, _doc)
	_spec = spec
	_spec_sig = _doc.hash()
	if _prop_id != "":
		var main := _main if _main != null else get_tree().current_scene
		PlacedPropService.update_prop_record(main, _prop_id, {"building_spec": spec.duplicate(true)}, true)
		_applied_sig = _doc.hash()
		HouseSpaces.sync(main, _prop_id, _doc)
		_refresh_furniture()
		# the house's own power reads the record: other backup gear (F-061 P7) starts its
		# timeline again even when the graph has nothing new
		if _svc != null:
			_svc.call("_power_dirty")
		_say("Applied: the house follows the plan")
	elif _loader != null and _loader.has_method("begin_building_placement"):
		applied.emit(spec)
		_loader.call("begin_building_placement", spec.duplicate(true))
		close()
		return spec
	applied.emit(spec)
	return spec


## A street house: its look goes to the style layer. The map's own mesh keeps
## it (the loader pulls only this house out of the merged street).
func _apply_osm() -> Dictionary:
	var style := HouseLook.osm_style(_spec)
	if _loader != null and _loader.has_method("apply_building_style"):
		_loader.call("apply_building_style", _osm_idx, style)
	_say("Applied: this house has its new look")
	applied.emit(style)
	return style


## Back to what the map draws: the style entry goes. One undo step in the
## designer; Apply writes the look again if it is brought back.
func _on_reset_map() -> void:
	if not _is_osm():
		return
	_push_undo()
	_spec = {}
	_spec_sig = 0
	if _loader != null and _loader.has_method("clear_building_style"):
		_loader.call("clear_building_style", _osm_idx)
	_after_spec_change(false)
	_say("Back to the map's house")


## A placed house with no plan: only its look is written back.
func _apply_look_only() -> Dictionary:
	var spec := BuildingFeatures.public_style(_spec)
	if _prop_id != "":
		var main := _main if _main != null else get_tree().current_scene
		PlacedPropService.update_prop_record(main, _prop_id, {"building_spec": spec.duplicate(true)}, true)
		_say("Applied: the house follows its new look")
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


## "Add stairs" on a deck's or porch's card: a stair on its best open edge (the longest
## whose stair runs into nothing), selected. One undo step. False, with a word in the
## status line, when there is no edge for one.
func add_deck_stairs(id: String) -> bool:
	var e := HouseOutdoor.best_stair_edge(_doc, _spec, id)
	if e.is_empty():
		_say("No open edge is long enough for a stair")
		return false
	var made := [""]
	_edit_then(func() -> void:
		made[0] = HouseOutdoor.add_stair(_doc, id, int(e["i"]), float(e["at"])))
	if str(made[0]) == "":
		_say("There is no room for a stair there")
		return false
	_canvas.select_outside(id, str(made[0]))
	_say("Stair added: drag it along the edge, or drag the squares at its ends to widen it")
	_insp_dirty = true
	selection()
	return true
