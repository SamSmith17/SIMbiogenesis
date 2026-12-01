extends CanvasLayer

## Room designer (F-031). Library → Spaces, the prop editor's "Edit …"
## buttons, and "Design" on a drawn area.
##
## One window for every room type:
##   kitchen    counters the cooks stand at (space_spec on a camp kitchen)
##   dining     tables and seats people eat at (a space_room)
##   laundry    furniture only (a space_room, tags nothing)
##   restroom   a toilet bank (toilet_spec, space_spec as an echo)
##   shower     a shower house (shower_spec, space_spec as an echo)
##   workshop / recycling / power / server
##              a room that owns machines and lab units (a space_room)
##
## Fixtures and machines are edited in the 3D view: click selects, drag
## moves on the floor, R turns, Del removes. A shed is drawn cut away here
## so its inside can be seen. Runs (power, water, waste) are a designer-only
## drawing. Match changes the open layout only; Apply writes a placed room.

signal closed

const MODAL_NAME := "spaces_designer"
const WANT := Vector2(1500, 900)
const SNAP_M := 0.05
const UNDO_MAX := 60

const TYPE_INFO: Dictionary = {
	"kitchen": {"title": "Kitchen", "icon": "flame", "list": "Kitchens",
		"note": "Counters the cooks stand at"},
	"dining": {"title": "Dining room", "icon": "users", "list": "Dining rooms",
		"note": "Tables and seats people eat at"},
	"laundry": {"title": "Laundry", "icon": "waves", "list": "Laundries",
		"note": "Furniture only. Nothing is billed."},
	"restroom": {"title": "Restroom", "icon": "droplet", "list": "Restrooms",
		"note": "One person a stall; the rest queue"},
	"shower": {"title": "Shower house", "icon": "waves", "list": "Shower houses",
		"note": "One person a stall; the rest queue"},
	"workshop": {"title": "Workshop", "icon": "wrench", "list": "Workshops",
		"note": "A room that owns its machines"},
	"recycling": {"title": "Recycling floor", "icon": "refresh-cw", "list": "Recycling floors",
		"note": "Bins, shredders and presses"},
	"power": {"title": "Power room", "icon": "zap", "list": "Power rooms",
		"note": "A controller and a battery bank"},
	"server": {"title": "Server room", "icon": "server", "list": "Server rooms",
		"note": "Network gear in a cabinet"},
}

var _shell: DesignerShell = null
var _studio: StudioViewport = null
var _list: DesignGallery = null
var _col: DesignerColumn = null
var _status: Label = null
var _place_btn: Button = null
var _apply_btn: Button = null
var _forget_btn: Button = null
var _checks_box: VBoxContainer = null
var _params_box: VBoxContainer = null
var _palette_box: VBoxContainer = null
var _sel_box: VBoxContainer = null
var _where_box: VBoxContainer = null
var _rows: Dictionary = {}
var _sel_x_row: FormRow = null
var _sel_z_row: FormRow = null
var _sit_box: VBoxContainer = null
var _sit_pick: OptionButton = null
var _sit_x: SpinBox = null
var _sit_y: SpinBox = null
var _sit_z: SpinBox = null
var _sit_yaw: SpinBox = null
var _host_pick: OptionButton = null
var _load_btn: Button = null
var _match_btn: Button = null
var _walls_btn: Button = null
var _runs_btn: Button = null

var _presets: Array = []          # {spec, mine: bool, id}
var _spec: Dictionary = {}
var _prop_id := ""
var _type := "kitchen"
var _space_id := ""
var _open := false
var _syncing := false
var _sel := ""
var _undo: Array = []
var _redo: Array = []
var _show_walls := false
var _show_runs := true

# Preview nodes (children of _preview_root; the room frame).
var _preview_root: Node3D = null
var _room_node: Node3D = null
var _hosts_root: Node3D = null
var _host_nodes: Dictionary = {}   # host id -> {node, key}
var _services: Node3D = null
var _marker: MeshInstance3D = null

# A drag in progress.
var _drag := false
var _drag_off := Vector3.ZERO
var _drag_moved := false
var _drag_before := ""


static func open(tree: SceneTree, opts: Dictionary = {}) -> Node:
	var m: Node = load("res://scenes/ui/spaces_modal.gd").new()
	m.set("_type", _type_from(tree, opts))
	tree.root.add_child(m)
	m.call("open_modal", opts)
	m.connect("closed", Callable(m, "queue_free"))
	return m


## The room type an open request means: the caller's, else the placed
## prop's own (a bank is a restroom, a shower house a shower, a room its
## layout's type).
static func _type_from(tree: SceneTree, opts: Dictionary) -> String:
	var ty := str(opts.get("type", ""))
	var pid := str(opts.get("prop_id", ""))
	if not pid.is_empty():
		var main: Node = tree.get_first_node_in_group("main_scene")
		if main == null:
			main = tree.current_scene
		var rec := PlacedPropService.get_prop_record(main, pid)
		var mid := str(rec.get("model_id", ""))
		if mid == ShowerHouseBuilder.MODEL_ID:
			ty = "shower"
		elif mid == ToiletBankBuilder.MODEL_ID:
			ty = "restroom"
		elif mid == SpaceRoomBuilder.MODEL_ID or mid == CampKitchenBuilder.MODEL_ID:
			var ss: Variant = rec.get("space_spec", {})
			if ss is Dictionary and not (ss as Dictionary).is_empty():
				ty = str(SpaceDesign.normalize(ss)["type"])
			elif mid == CampKitchenBuilder.MODEL_ID:
				ty = "kitchen"
	if not TYPE_INFO.has(ty):
		ty = "kitchen"
	return ty


func _ready() -> void:
	name = MODAL_NAME
	layer = UITheme.LAYER_MODAL
	_build_ui()


func open_modal(opts: Dictionary = {}) -> void:
	if _open:
		return
	_open = true
	visible = true
	HudLayout.claim_modal(MODAL_NAME)
	_shell.open()
	_prop_id = str(opts.get("prop_id", ""))
	_space_id = str(opts.get("space_id", ""))
	_refresh_list()
	var main := _main()
	var spec: Variant = opts.get("spec", null)
	if not (spec is Dictionary) or (spec as Dictionary).is_empty():
		if not _prop_id.is_empty():
			var rec := PlacedPropService.get_prop_record(main, _prop_id)
			spec = rec.get("space_spec", {})
	if spec is Dictionary and not (spec as Dictionary).is_empty():
		var loaded: Dictionary = spec
		if not _prop_id.is_empty():
			loaded = SpaceHosts.prune_deleted(main, loaded)
			# The placed prop's own stall settings are the truth for a bank.
			loaded = _with_prop_params(loaded)
		_load_spec(loaded)
	elif not _prop_id.is_empty() and (_type == "shower" or _type == "restroom"):
		_load_spec(_with_prop_params(SpaceDesign.normalize({
			"type": _type, "shell": "none", "name": "", "params": {}, "fixtures": [], "hosts": []})))
	elif not _prop_id.is_empty() and _type == "kitchen":
		# A camp kitchen placed before layouts existed: the standard five.
		_load_spec(SpaceDesign.preset("camp_kitchen"))
	else:
		var ids: Array = SpaceDesign.gallery_for(_type)
		_load_spec(SpaceDesign.preset(str(ids[0]) if not ids.is_empty() else "camp_kitchen"))
	_undo.clear()
	_redo.clear()
	_sync_undo()
	_apply_btn.visible = not _prop_id.is_empty()
	_place_btn.text = I18n.t("Place a copy") if not _prop_id.is_empty() else I18n.t("Place in world")
	if not _space_id.is_empty():
		_place_btn.text = I18n.t("Place in the area")


func _with_prop_params(spec: Dictionary) -> Dictionary:
	if _type != "shower" and _type != "restroom":
		return spec
	var rec := PlacedPropService.get_prop_record(_main(), _prop_id)
	var key := "shower_spec" if _type == "shower" else "toilet_spec"
	var params: Variant = rec.get(key, {})
	if not (params is Dictionary) or (params as Dictionary).is_empty():
		return spec
	var s := SpaceDesign.normalize(spec)
	s["type"] = _type
	var merged: Dictionary = (s["params"] as Dictionary).duplicate(true)
	for k in (params as Dictionary).keys():
		if k is String and not str(k).begins_with("model_"):
			merged[k] = (params as Dictionary)[k]
	s["params"] = merged
	return s


func close() -> void:
	if not _open:
		return
	# The runs are a studio-only drawing. Drop them with the preview, including
	# when the site view has the studio world borrowed from the map.
	if _studio != null:
		_studio.clear()
	_preview_root = null
	_room_node = null
	_hosts_root = null
	_host_nodes.clear()
	_services = null
	_marker = null
	if _shell.is_open():
		_shell.close()
	else:
		_on_shell_closed()


func _on_shell_closed() -> void:
	if not _open:
		return
	_open = false
	visible = false
	HudLayout.release(MODAL_NAME)
	closed.emit()


func is_open() -> bool:
	return _open


func current_spec() -> Dictionary:
	return SpaceDesign.normalize(_spec)


func room_type() -> String:
	return _type


func selected_id() -> String:
	return _sel


# ---------------------------------------------------------------------------
# Building the window
# ---------------------------------------------------------------------------

func _build_ui() -> void:
	var info: Dictionary = TYPE_INFO.get(_type, TYPE_INFO["kitchen"])
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	_shell = DesignerShell.create(I18n.t(str(info["title"])), str(info["icon"]), {
		"name_id": MODAL_NAME, "want": WANT, "undo": true, "name_edit": true,
		"left_label": I18n.t("Designs"), "left_w": 250.0, "right_w": 390.0})
	root.add_child(_shell)
	_shell.closed.connect(_on_shell_closed)
	_shell.undo_requested.connect(undo)
	_shell.redo_requested.connect(redo)
	_shell.name_submitted.connect(_on_name)
	if _shell.name_edit != null:
		_shell.name_edit.placeholder_text = I18n.t("Name this room")
		_shell.name_edit.text_changed.connect(func(t: String) -> void: _spec["name"] = t)

	# --- left: designs --------------------------------------------------------
	var lbox := VBoxContainer.new()
	lbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lbox.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_shell.left.add_child(lbox)
	lbox.add_child(SectionHeader.make(I18n.t(str(info["list"])), "", I18n.t(str(info["note"]))))
	_list = DesignGallery.make("spaces_%s" % _type)
	_list.name = "design_list"
	_list.set_thumbnailer(_thumb_for)
	_list.item_selected.connect(_on_list_selected)
	lbox.add_child(_list)
	_forget_btn = Button.new()
	_forget_btn.name = "forget_design"
	_forget_btn.text = I18n.t("Forget this saved design")
	_forget_btn.visible = false
	_forget_btn.pressed.connect(_on_forget)
	UITheme.style_button(_forget_btn)
	lbox.add_child(_forget_btn)

	# --- centre: the studio ---------------------------------------------------
	_studio = StudioViewport.create({"ground": true, "person": true, "ssao": true})
	_studio.set_home(0.55, 0.52)
	_studio.input_hook = _on_studio_input
	_studio.clicked.connect(_on_studio_clicked)
	_shell.centre.add_child(_studio)
	_walls_btn = IconButton.make("house", I18n.t("Show the shed's full walls and roof (they are cut away so you can see inside)"),
		_toggle_walls, I18n.t("Walls"))
	_walls_btn.name = "show_walls"
	_walls_btn.toggle_mode = true
	_studio.strip.add_child(_walls_btn)
	_runs_btn = IconButton.make("plug", I18n.t("Show the power, water and waste runs to the door. They are drawn here only, never in the world."),
		_toggle_runs, I18n.t("Runs"))
	_runs_btn.name = "show_runs"
	_runs_btn.toggle_mode = true
	_runs_btn.button_pressed = true
	_studio.strip.add_child(_runs_btn)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_studio.strip.add_child(spacer)
	var top := IconButton.make("layout-grid", I18n.t("Look straight down (plan view)"), _view_plan)
	top.name = "view_plan"
	_studio.strip.add_child(top)
	var frame := IconButton.make("maximize-2", I18n.t("Frame the room (F)"), func() -> void: _frame(true))
	frame.name = "view_frame"
	_studio.strip.add_child(frame)

	# --- right: the room -------------------------------------------------------
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_shell.right.add_child(box)

	box.add_child(SectionHeader.make(I18n.t("Checks"), ""))
	_checks_box = VBoxContainer.new()
	_checks_box.name = "checks"
	_checks_box.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(_checks_box)

	box.add_child(SectionHeader.make(I18n.t("Layout"), ""))
	_params_box = VBoxContainer.new()
	_params_box.name = "params"
	_params_box.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(_params_box)
	_build_params()

	if _has_items():
		box.add_child(SectionHeader.make(I18n.t("Add to the room"), ""))
		_palette_box = VBoxContainer.new()
		_palette_box.name = "palette"
		_palette_box.add_theme_constant_override("separation", UITheme.SPACE_XS)
		box.add_child(_palette_box)
		_build_palette()

		box.add_child(SectionHeader.make(I18n.t("Selected"), ""))
		_sel_box = VBoxContainer.new()
		_sel_box.name = "selected"
		_sel_box.add_theme_constant_override("separation", UITheme.SPACE_XS)
		box.add_child(_sel_box)

	box.add_child(SectionHeader.make(I18n.t("Where it stands"), ""))
	_where_box = VBoxContainer.new()
	_where_box.name = "where"
	_where_box.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(_where_box)
	_build_where()

	_status = Label.new()
	_status.name = "status"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_status.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	box.add_child(_status)

	var open_titles: Array = ["Layout", "Add to the room", "Selected", "Where it stands"]
	_col = DesignerColumn.setup(box, "spaces_%s" % _type, {"open": open_titles, "finder": false, "tile_cols": 3})

	# --- footer ----------------------------------------------------------------
	var save := _shell.add_button(I18n.t("Save design"), DesignerShell.SECONDARY, _on_save,
		I18n.t("Keep this layout in your designs, under the name in the header"))
	save.name = "save_design"
	_place_btn = _shell.add_button(I18n.t("Place in world"), DesignerShell.PRIMARY, _on_place,
		I18n.t("Put this room on the site where you aim"))
	_place_btn.name = "place_world"
	_apply_btn = _shell.add_button(I18n.t("Apply"), DesignerShell.PRIMARY, _on_apply,
		I18n.t("Rebuild the placed room from this layout"))
	_apply_btn.name = "apply_placed"
	_apply_btn.visible = false
	if _has_items():
		_shell.set_hint(I18n.t("Click a fixture to select it · drag it across the floor · R turns it (Shift+R the other way) · Del removes it · Ctrl+Z undoes · drag empty space to orbit, wheel to zoom"))
	else:
		_shell.set_hint(I18n.t("Set the stalls on the right · drag to orbit · wheel to zoom"))


## Fixture rooms and machine rooms have things to pick up and move.
func _has_items() -> bool:
	return _type != "shower" and _type != "restroom"


func _build_params() -> void:
	match _type:
		"shower":
			_add_row("stalls", FormRow.spin(I18n.t("Stalls"), 1, ShowerHouseBuilder.MAX_STALLS, 1, "",
				func(v: float) -> void: _set_param("stalls", int(v)),
				I18n.t("One person per stall; everyone else queues in front"), "stalls"))
			_add_row("rows", FormRow.option(I18n.t("Layout"), [[1, I18n.t("Single row")], [2, I18n.t("Two rows, back to back")]],
				func(v: Variant) -> void: _set_param("rows", int(v)), "", "rows"))
			_add_row("style", FormRow.option(I18n.t("Walls"), [["timber", I18n.t("Slatted timber")], ["tin", I18n.t("Corrugated tin")]],
				func(v: Variant) -> void: _set_param("style", str(v)), "", "style"))
			_add_row("heater", FormRow.option(I18n.t("Roof tank"), [["solar", I18n.t("Batch solar collector")], ["none", I18n.t("Plain header tank")]],
				func(v: Variant) -> void: _set_param("heater", str(v)), "", "heater"))
			_add_row("color", FormRow.option(I18n.t("Curtains"), [[0, I18n.t("Teal")], [1, I18n.t("Ochre")], [2, I18n.t("Natural")], [3, I18n.t("Plum")], [4, I18n.t("Forest")]],
				func(v: Variant) -> void: _set_param("color", int(v)), "", "color"))
			_add_row("stall_lights", FormRow.check(I18n.t("Lights"), I18n.t("A bulb in each stall"),
				func(on: bool) -> void: _set_param("stall_lights", on), "", "stall_lights"))
			var lights := Button.new()
			lights.name = "custom_lights"
			lights.text = I18n.t("Custom lights and strings…")
			lights.tooltip_text = I18n.t("Open the shower house's own lighting editor")
			lights.pressed.connect(_on_stall_lights)
			UITheme.style_button(lights)
			_params_box.add_child(lights)
		"restroom":
			_add_row("stalls", FormRow.spin(I18n.t("Stalls"), 1, ToiletBankBuilder.MAX_STALLS, 1, "",
				func(v: float) -> void: _set_param("stalls", int(v)),
				I18n.t("One person per stall; everyone else queues in front"), "stalls"))
			_add_row("rows", FormRow.option(I18n.t("Layout"), [[1, I18n.t("Single row")], [2, I18n.t("Two rows, back to back")]],
				func(v: Variant) -> void: _set_param("rows", int(v)), "", "rows"))
			_add_row("style", FormRow.option(I18n.t("Kind"), [["porta", I18n.t("Portable toilets")], ["compost", I18n.t("Composting, timber")]],
				func(v: Variant) -> void: _set_param("style", str(v)),
				I18n.t("A portable toilet uses no flush water"), "style"))
			_add_row("color", FormRow.option(I18n.t("Colour"), [[0, I18n.t("Blue")], [1, I18n.t("Green")], [2, I18n.t("Sand")]],
				func(v: Variant) -> void: _set_param("color", int(v)), "", "color"))
			_add_row("wash", FormRow.check(I18n.t("Hand wash"), I18n.t("A wash stand at the end"),
				func(on: bool) -> void: _set_param("wash", on), "", "wash"))
		"dining":
			_add_row("seats", FormRow.spin(I18n.t("Seats"), 1, SpaceDesign.DINING_MAX_SEATS, 1, "",
				func(v: float) -> void: _set_dining(int(v), -1),
				I18n.t("Changing this lays the tables out again"), "seats"))
			_add_row("per_table", FormRow.option(I18n.t("Tables"), [[4, I18n.t("Seat four")], [6, I18n.t("Seat six")], [8, I18n.t("Seat eight")]],
				func(v: Variant) -> void: _set_dining(-1, int(v)), "", "per_table"))
	if _type == "shower" or _type == "restroom" or _type == "dining":
		_match_btn = Button.new()
		_match_btn.name = "match_site"
		_match_btn.text = I18n.t("Match to the people here")
		_match_btn.icon = UiIcons.icon("users", 16)
		_match_btn.tooltip_text = I18n.t("Size this room for the people who live where it stands (or where you stand)")
		_match_btn.focus_mode = Control.FOCUS_NONE
		_match_btn.pressed.connect(_on_match)
		UITheme.style_button(_match_btn)
		_params_box.add_child(_match_btn)
	if _type == "kitchen":
		var note := Label.new()
		note.name = "kitchen_note"
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		note.text = I18n.t("Cooks fetch from the store, chop at the prep counters, cook on the stove, serve at the table and wash up at the sink. People eat on the far side of the serving table.")
		_params_box.add_child(note)
		_load_btn = Button.new()
		_load_btn.name = "kitchen_load"
		_load_btn.text = I18n.t("Add the appliance load to the kitchen's graph node")
		_load_btn.tooltip_text = I18n.t("Adds the small appliances' watts onto the bound kitchen node, once")
		_load_btn.pressed.connect(_on_kitchen_load)
		UITheme.style_button(_load_btn)
		_params_box.add_child(_load_btn)
	if _type == "laundry":
		var ln := Label.new()
		ln.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ln.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		ln.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		ln.text = I18n.t("A laundry is furniture for now: people do not wash clothes yet, and its water and power are not billed.")
		_params_box.add_child(ln)
	if SpaceDesign.is_host_room(_type):
		var hn := Label.new()
		hn.name = "hosts_note"
		hn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hn.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		hn.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		hn.text = I18n.t("Machines here are part of the room: they move with it and are deleted with it. Each keeps its own node on the graph.")
		if _type == "server":
			hn.text += " " + I18n.t("A lone network device counts as outdoors even in a shed; the cabinet is the weatherproof choice.")
		_params_box.add_child(hn)


func _add_row(key: String, row: FormRow) -> void:
	_rows[key] = row
	_params_box.add_child(row)


func _build_palette() -> void:
	if SpaceDesign.is_host_room(_type):
		var hosts := VBoxContainer.new()
		hosts.name = "hosts"
		hosts.add_theme_constant_override("separation", UITheme.SPACE_XS)
		_palette_box.add_child(hosts)
		_host_pick = OptionButton.new()
		_host_pick.name = "host_pick"
		_host_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for mid in SpaceDesign.host_models(_type):
			var cat: Dictionary = ModelCatalog.find(str(mid))
			_host_pick.add_item(str(cat.get("label", mid)))
			_host_pick.set_item_metadata(_host_pick.item_count - 1, str(mid))
		if _type == "recycling":
			for row in SpaceDesign.CRUSHERS:
				var rd: Dictionary = row
				_host_pick.add_item(I18n.f("{name} (graph only)", {"name": str(rd["label"])}))
				_host_pick.set_item_metadata(_host_pick.item_count - 1, str(rd["id"]))
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", UITheme.SPACE_XS)
		line.add_child(_host_pick)
		var add := Button.new()
		add.name = "add_host"
		add.text = I18n.t("Add")
		add.icon = UiIcons.icon("plus", 14)
		add.tooltip_text = I18n.t("Add the chosen machine to the room")
		add.focus_mode = Control.FOCUS_NONE
		add.pressed.connect(_on_add_host)
		UITheme.style_button(add)
		line.add_child(add)
		hosts.add_child(line)
		return
	var flow := HFlowContainer.new()
	flow.name = "fixture_buttons"
	flow.add_theme_constant_override("h_separation", UITheme.SPACE_XS)
	flow.add_theme_constant_override("v_separation", UITheme.SPACE_XS)
	_palette_box.add_child(flow)
	for row in SpaceFixtureCatalog.rows_for(_type):
		var rd: Dictionary = row
		var tip := str(rd.get("tip", ""))
		var watts := float(rd.get("watts", 0.0))
		if tip.is_empty():
			tip = I18n.f("Add a {name}", {"name": str(rd["label"]).to_lower()})
		if watts > 0.0:
			tip += " · " + UiText.num(watts, "W")
		var b := Button.new()
		b.name = "add_%s" % str(rd["id"])
		b.text = I18n.t(str(rd["label"]))
		b.icon = UiIcons.icon("plus", 14)
		b.tooltip_text = tip
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(_on_add_fixture.bind(str(rd["id"])))
		UITheme.style_button(b)
		b.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		flow.add_child(b)


func _build_where() -> void:
	# A toilet bank and a shower house are buildings already: no shed for them.
	var choices: Array = [["none", I18n.t("On open ground")]]
	if _has_items():
		choices = [["none", I18n.t("Open air")], ["shed", I18n.t("In a shed")]]
	choices.append(["host", I18n.t("Inside a placed structure")])
	var shell_row := FormRow.option(I18n.t("Shelter") if _has_items() else I18n.t("Stands"), choices,
		func(v: Variant) -> void: _set_shell(str(v)),
		I18n.t("A shed is built round the room. Inside a structure, the room follows that structure and stays if it is deleted."), "shell")
	_rows["shell"] = shell_row
	_where_box.add_child(shell_row)
	var area_note := Label.new()
	area_note.name = "area_note"
	area_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	area_note.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	area_note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	area_note.text = I18n.t("This room goes in the area you drew. The area stays the space people walk to.")
	area_note.visible = false
	_where_box.add_child(area_note)
	_rows["area_note"] = area_note
	_sit_box = VBoxContainer.new()
	_sit_box.name = "host_sit_box"
	_sit_box.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_where_box.add_child(_sit_box)
	_sit_pick = OptionButton.new()
	_sit_pick.name = "host_prop"
	_sit_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sit_pick.item_selected.connect(_on_sit_prop)
	_sit_box.add_child(FormRow.make(I18n.t("Structure"), _sit_pick,
		I18n.t("The nearest placed things, nearest first")))
	var r1 := HBoxContainer.new()
	r1.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_sit_box.add_child(r1)
	_sit_x = _offset_spin(r1, I18n.t("Right"), "host_x")
	_sit_z = _offset_spin(r1, I18n.t("Back"), "host_z")
	var r2 := HBoxContainer.new()
	r2.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_sit_box.add_child(r2)
	_sit_y = _offset_spin(r2, I18n.t("Up"), "host_y")
	_sit_yaw = _offset_spin(r2, I18n.t("Turn"), "host_yaw")
	_sit_yaw.min_value = -180.0
	_sit_yaw.max_value = 180.0
	_sit_yaw.step = 5.0
	_sit_yaw.suffix = "°"
	var sit_note := Label.new()
	sit_note.name = "host_note"
	sit_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sit_note.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	sit_note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	sit_note.text = I18n.t("This uses the whole structure. A rack bay or a room inside a building is not its own spot yet, so set the offset by hand.")
	_sit_box.add_child(sit_note)


func _offset_spin(row: HBoxContainer, prefix: String, id: String) -> SpinBox:
	var s := SpinBox.new()
	s.name = id
	s.prefix = prefix + " "
	s.suffix = "m"
	s.min_value = -20.0
	s.max_value = 20.0
	s.step = 0.1
	s.rounded = false
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size.x = 120.0
	s.value_changed.connect(_on_sit_offset)
	row.add_child(s)
	return s


# ---------------------------------------------------------------------------
# Designs list
# ---------------------------------------------------------------------------

func _refresh_list() -> void:
	_list.clear()
	_presets.clear()
	_list.add_caption(I18n.t("Built-in"))
	for id in SpaceDesign.gallery_for(_type):
		var spec := SpaceDesign.preset(id)
		if spec.is_empty():
			continue
		_list.add_item(str(spec["name"]))
		_list.set_item_subtitle(_list.item_count - 1, _blurb(spec))
		_presets.append({"spec": spec, "mine": false, "id": str(id)})
	var mine: Array = []
	for d in SpaceDesign.load_library(SpaceDesign.LIBRARY_PATH):
		var dd: Dictionary = d
		if str((dd["spec"] as Dictionary).get("type", "")) == _type:
			mine.append(dd)
	if not mine.is_empty():
		_list.add_caption(I18n.t("Yours"))
		for d in mine:
			var dd: Dictionary = d
			_list.add_item(DesignGallery.MINE_PREFIX + str(dd["name"]))
			_list.set_item_subtitle(_list.item_count - 1, _blurb(dd["spec"]))
			_presets.append({"spec": dd["spec"], "mine": true, "id": str(dd["id"])})


func _thumb_for(i: int) -> Dictionary:
	if i < 0 or i >= _presets.size():
		return {}
	var spec: Dictionary = (_presets[i] as Dictionary)["spec"]
	return {"key": "v2|" + SpaceDesign.to_json(spec), "build": func() -> Node3D:
		return _build_room(spec, true)}


func _on_list_selected(idx: int) -> void:
	if idx < 0 or idx >= _presets.size():
		return
	var entry: Dictionary = _presets[idx]
	var spec: Dictionary = (entry["spec"] as Dictionary).duplicate(true)
	# A placed room keeps where it stands when another layout is tried on it.
	var keep := current_spec()
	for k in ["host_prop_id", "host_x", "host_y", "host_z", "host_yaw_deg"]:
		spec[k] = keep.get(k, spec.get(k))
	if str(keep.get("shell", "")) == "host":
		spec["shell"] = "host"
	_push_undo()
	_load_spec(spec)
	_forget_btn.visible = bool(entry["mine"])
	_forget_btn.set_meta("design_id", str(entry["id"]))
	_status.text = ""


func _blurb(spec: Dictionary) -> String:
	var s := SpaceDesign.normalize(spec)
	match str(s.get("type", "")):
		"shower", "restroom":
			return UiText.count(int((s.get("params", {}) as Dictionary).get("stalls", 0)), "stall")
		"dining":
			return UiText.count((SpaceDesign.derive(s)["seats"] as Array).size(), "seat")
		"laundry":
			return I18n.t("Washer, dryer, folding table")
		"workshop", "recycling", "power", "server":
			var n := (s["hosts"] as Array).size()
			return I18n.t("Empty: add machines") if n == 0 else UiText.count(n, "machine")
		_:
			var d := SpaceDesign.derive(s)
			var n2 := 0
			for k in (d["stations"] as Dictionary).keys():
				if str(k) != CrewJobPlan.START and str(k).find("#") < 0:
					n2 += MealJobPlan.instance_keys(d["stations"], str(k)).size()
			return UiText.count(n2, "station")


func _on_save() -> void:
	var name_text := str(_spec.get("name", "")).strip_edges()
	if _shell.name_edit != null:
		name_text = _shell.name_edit.text.strip_edges()
	if name_text.is_empty():
		_say(I18n.t("Give the room a name in the header first."), true)
		if _shell.name_edit != null:
			_shell.name_edit.grab_focus()
		return
	_spec["name"] = name_text
	var keep := current_spec()
	# A saved design is a layout, not a placement.
	for h in keep["hosts"]:
		(h as Dictionary)["prop_id"] = ""
	keep["host_prop_id"] = ""
	keep["extra_w_applied"] = false
	if str(keep["shell"]) == "host" or str(keep["shell"]) == "area":
		keep["shell"] = "none"
	var designs := SpaceDesign.load_library(SpaceDesign.LIBRARY_PATH)
	var id := "%s_%s" % [_type, name_text.to_snake_case()]
	var replaced := false
	for i in designs.size():
		if str((designs[i] as Dictionary)["id"]) == id:
			designs[i] = {"id": id, "name": name_text, "spec": keep}
			replaced = true
	if not replaced:
		designs.append({"id": id, "name": name_text, "spec": keep})
	if SpaceDesign.save_library(SpaceDesign.LIBRARY_PATH, designs):
		_refresh_list()
		_say(I18n.f("Saved “{name}” to your designs.", {"name": name_text}) if not replaced
			else I18n.f("Replaced your saved “{name}”.", {"name": name_text}))
	else:
		_say(I18n.t("Could not write your designs file."), true)


func _on_forget() -> void:
	var id := str(_forget_btn.get_meta("design_id", ""))
	var keep: Array = []
	for d in SpaceDesign.load_library(SpaceDesign.LIBRARY_PATH):
		if str((d as Dictionary)["id"]) != id:
			keep.append(d)
	SpaceDesign.save_library(SpaceDesign.LIBRARY_PATH, keep)
	_forget_btn.visible = false
	_refresh_list()
	_say(I18n.t("Removed from your designs. The open layout is unchanged."))


func _on_name(text: String) -> void:
	_spec["name"] = text.strip_edges()


# ---------------------------------------------------------------------------
# The spec and its undo history
# ---------------------------------------------------------------------------

func _load_spec(spec: Dictionary) -> void:
	_spec = SpaceDesign.normalize(spec)
	_spec["type"] = _type
	if not _space_id.is_empty():
		_spec["shell"] = "area"
	_sel = ""
	_refresh(true)


## Take `spec` as the new layout, with the old one on the undo stack.
func _commit(spec: Dictionary, reframe: bool = false) -> void:
	_push_undo()
	_spec = SpaceDesign.normalize(spec)
	_spec["type"] = _type
	if not _sel.is_empty() and SpaceDesign.item_by_id(_spec, _sel).is_empty():
		_sel = ""
	_refresh(reframe)


func _push_undo(snapshot: String = "") -> void:
	var snap := snapshot if not snapshot.is_empty() else SpaceDesign.to_json(_spec)
	if not _undo.is_empty() and str(_undo[-1]) == snap:
		return
	_undo.append(snap)
	if _undo.size() > UNDO_MAX:
		_undo.pop_front()
	_redo.clear()
	_sync_undo()


func undo() -> void:
	if _undo.is_empty():
		return
	_redo.append(SpaceDesign.to_json(_spec))
	_spec = SpaceDesign.from_json(str(_undo.pop_back()))
	_after_history()


func redo() -> void:
	if _redo.is_empty():
		return
	_undo.append(SpaceDesign.to_json(_spec))
	_spec = SpaceDesign.from_json(str(_redo.pop_back()))
	_after_history()


func _after_history() -> void:
	_spec["type"] = _type
	if not _sel.is_empty() and SpaceDesign.item_by_id(_spec, _sel).is_empty():
		_sel = ""
	_sync_undo()
	_refresh(false)


func _sync_undo() -> void:
	_shell.set_undo_state(not _undo.is_empty(), not _redo.is_empty())


func _say(text: String, warn: bool = false) -> void:
	if _status == null:
		return
	_status.text = text
	_status.add_theme_color_override("font_color", UITheme.C_WARN if warn else UITheme.C_TEXT_S)


# ---------------------------------------------------------------------------
# Refresh: preview, rows, checks, tiles
# ---------------------------------------------------------------------------

func _refresh(reframe: bool) -> void:
	_rebuild_preview()
	if reframe:
		_frame(true)
	_sync_rows()
	_refresh_checks()
	_refresh_selected()
	_refresh_tiles()
	if _shell.name_edit != null and not _shell.name_edit.has_focus():
		_shell.name_edit.text = str(_spec.get("name", ""))
	_shell.set_subtitle(_subtitle())


func _subtitle() -> String:
	var shell := str(_spec.get("shell", ""))
	if not _space_id.is_empty():
		return I18n.t("For the area you drew")
	if not _prop_id.is_empty():
		return I18n.t("Editing the placed room")
	if shell == "shed":
		return I18n.t("In a shed")
	if shell == "host":
		return I18n.t("Inside a placed structure")
	return I18n.t("Open air")


func _sync_rows() -> void:
	_syncing = true
	var p: Dictionary = _spec.get("params", {})
	match _type:
		"shower":
			var s := ShowerHouseBuilder.resolve(SpaceDesign.builder_spec(_spec))
			(_rows["stalls"] as FormRow).set_value(float(s["stalls"]))
			for key in ["rows", "style", "heater", "color"]:
				FormRow.select_meta((_rows[key] as FormRow).control as OptionButton, s[key])
			(_rows["stall_lights"] as FormRow).set_value(bool(s.get("stall_lights", true)))
		"restroom":
			var t := ToiletBankBuilder.resolve(SpaceDesign.builder_spec(_spec))
			(_rows["stalls"] as FormRow).set_value(float(t["stalls"]))
			for key in ["rows", "style", "color"]:
				FormRow.select_meta((_rows[key] as FormRow).control as OptionButton, t[key])
			(_rows["wash"] as FormRow).set_value(bool(t["wash"]))
			# Only a portable toilet is coloured plastic.
			(_rows["color"] as FormRow).visible = str(t["style"]) == "porta"
		"dining":
			var seats: Array = SpaceDesign.derive(_spec)["seats"]
			(_rows["seats"] as FormRow).set_value(float(seats.size()))
			FormRow.select_meta((_rows["per_table"] as FormRow).control as OptionButton, int(p.get("per_table", 6)))
	var shell := str(_spec.get("shell", "none"))
	var on_ground := _space_id.is_empty()
	(_rows["shell"] as FormRow).visible = on_ground
	(_rows["area_note"] as Control).visible = not on_ground
	if on_ground:
		FormRow.select_meta((_rows["shell"] as FormRow).control as OptionButton, shell if shell != "area" else "none")
	_sit_box.visible = on_ground and shell == "host"
	if _sit_box.visible:
		_refresh_sit()
	if _walls_btn != null:
		_walls_btn.visible = shell == "shed"
		_walls_btn.set_pressed_no_signal(_show_walls)
	if _runs_btn != null:
		_runs_btn.visible = not SpaceDesign.runs(_spec).is_empty()
	if _load_btn != null:
		var extra := float(SpaceDesign.derive(_spec)["extra_w"])
		_load_btn.visible = extra > 0.0 and not _prop_id.is_empty()
		_load_btn.disabled = bool(_spec.get("extra_w_applied", false))
	_syncing = false


func _refresh_checks() -> void:
	for c in _checks_box.get_children():
		_checks_box.remove_child(c)
		c.queue_free()
	var list := SpaceDesign.checks(_spec)
	var errors := 0
	var warns := 0
	for c in list:
		var cd: Dictionary = c
		var level := str(cd["level"])
		if level == "error":
			errors += 1
		elif level == "warn":
			warns += 1
		_checks_box.add_child(_check_row(cd))
	if list.is_empty():
		_checks_box.add_child(_check_row({"level": "ok", "text": _ok_line(), "ids": []}))
	if errors > 0:
		_shell.set_badge(UiText.count(errors, "problem") + " " + I18n.t("to fix"), "error")
	elif warns > 0:
		_shell.set_badge(UiText.count(warns, "warning"), "warn")
	else:
		_shell.set_badge(I18n.t("Checks pass"), "ok")


func _ok_line() -> String:
	match _type:
		"kitchen":
			return I18n.t("Every meal step has its counter.")
		"dining":
			return I18n.t("Everyone has a seat at a table.")
		"shower", "restroom":
			return I18n.t("Ready to place.")
		_:
			return I18n.t("Nothing overlaps.")


func _check_row(c: Dictionary) -> Control:
	var level := str(c["level"])
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UITheme.SPACE_XS)
	var icon := TextureRect.new()
	var name_of := {"error": "circle-alert", "warn": "triangle-alert", "info": "info", "ok": "circle-check"}
	var col_of := {"error": UITheme.C_ERROR, "warn": UITheme.C_WARN, "info": UITheme.C_INFO, "ok": UITheme.C_OK}
	icon.texture = UiIcons.icon(str(name_of.get(level, "info")), 16)
	icon.modulate = col_of.get(level, UITheme.C_INFO)
	icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	icon.custom_minimum_size = Vector2(18, 18)
	icon.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(icon)
	var lbl := Label.new()
	lbl.text = str(c["text"])
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	row.add_child(lbl)
	var ids: Array = c.get("ids", [])
	if not ids.is_empty():
		var show := IconButton.make("target", I18n.t("Select it"), func() -> void: _select(str(ids[0])))
		row.add_child(show)
	return row


func _refresh_tiles() -> void:
	if _col == null:
		return
	var d := SpaceDesign.derive(_spec)
	var size := _footprint()
	var foot := "%.1f × %.1f m" % [size.x, size.y]
	var tiles: Array = []
	match _type:
		"shower", "restroom":
			var b := SpaceDesign.builder_spec(_spec)
			var r: Dictionary = ShowerHouseBuilder.resolve(b) if _type == "shower" else ToiletBankBuilder.resolve(b)
			tiles = [
				{"caption": I18n.t("Stalls"), "value": str(int(r["stalls"])), "tip": I18n.t("One person at a time in each")},
				{"caption": I18n.t("Rows"), "value": str(int(r["rows"]))},
				{"caption": I18n.t("Footprint"), "value": foot},
			]
		"dining":
			var tables := 0
			for f in _spec["fixtures"]:
				if str((f as Dictionary)["catalog"]) == "table":
					tables += 1
			tiles = [
				{"caption": I18n.t("Seats"), "value": str((d["seats"] as Array).size()), "tip": I18n.t("People who can eat sitting down at once")},
				{"caption": I18n.t("Tables"), "value": str(tables)},
				{"caption": I18n.t("Footprint"), "value": foot},
			]
		"kitchen":
			var cooks := MealJobPlan.instance_keys(d["stations"], "prep").size()
			tiles = [
				{"caption": I18n.t("Prep spots"), "value": str(cooks), "tip": I18n.t("Cooks who can chop side by side")},
				{"caption": I18n.t("Appliances"), "value": UiText.num(float(d["extra_w"]), "W"), "tip": I18n.t("Small appliances and the fridge, an estimate")},
				{"caption": I18n.t("Footprint"), "value": foot},
			]
		"laundry":
			var w := 0.0
			for f in _spec["fixtures"]:
				w += SpaceFixtureCatalog.watts(str((f as Dictionary)["catalog"]))
			tiles = [
				{"caption": I18n.t("Fixtures"), "value": str((_spec["fixtures"] as Array).size())},
				{"caption": I18n.t("Rated"), "value": UiText.num(w, "W"), "tip": I18n.t("Not billed")},
				{"caption": I18n.t("Footprint"), "value": foot},
			]
		_:
			var machines := 0
			var notes := 0
			for h in _spec["hosts"]:
				if str((h as Dictionary)["model_id"]).is_empty():
					notes += 1
				else:
					machines += 1
			tiles = [
				{"caption": I18n.t("Machines"), "value": str(machines)},
				{"caption": I18n.t("Graph only"), "value": str(notes), "tip": I18n.t("Crushers have no 3D model: add their preset on the graph")},
				{"caption": I18n.t("Footprint"), "value": foot},
			]
	_col.set_tiles(tiles)


func _footprint() -> Vector2:
	match _type:
		"shower":
			return ShowerHouseBuilder.footprint(ShowerHouseBuilder.resolve(SpaceDesign.builder_spec(_spec)))
		"restroom":
			return ToiletBankBuilder.footprint(ToiletBankBuilder.resolve(SpaceDesign.builder_spec(_spec)))
	if str(_spec.get("shell", "")) == "shed":
		return SpaceDesign.room_size(_spec)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for box in SpaceDesign.item_boxes(_spec):
		for p in SpaceDesign._box_corners(box):
			lo = lo.min(p)
			hi = hi.max(p)
	if lo.x == INF:
		return Vector2.ZERO
	return hi - lo


# ---------------------------------------------------------------------------
# Preview
# ---------------------------------------------------------------------------

## The room's own mesh for a layout (no machines, no runs).
func _build_room(spec: Dictionary, cutaway: bool) -> Node3D:
	var s := SpaceDesign.normalize(spec)
	match str(s["type"]):
		"shower":
			return ShowerHouseBuilder.build_node(SpaceDesign.builder_spec(s), "Shower")
		"restroom":
			return ToiletBankBuilder.build_node(SpaceDesign.builder_spec(s), "Toilets")
		"kitchen":
			return CampKitchenBuilder.build_node({"space_spec": s, "cutaway": cutaway}, "Kitchen")
		_:
			return SpaceRoomBuilder.build_node({"space_spec": s, "cutaway": cutaway}, "Room")


func _rebuild_preview() -> void:
	if _preview_root == null or not is_instance_valid(_preview_root):
		_preview_root = Node3D.new()
		_preview_root.name = "Preview"
		_room_node = null
		_hosts_root = null
		_host_nodes.clear()
		_services = null
		_marker = null
		_studio.show_node(_preview_root)
	var spec := current_spec()
	# Inside a structure: a ghost of its frame, the room offset within it.
	var frame := _preview_root.get_node_or_null("HostFrame") as MeshInstance3D
	var hosted := str(spec["shell"]) == "host"
	if hosted and frame == null:
		frame = MeshInstance3D.new()
		frame.name = "HostFrame"
		var fb := BoxMesh.new()
		fb.size = Vector3(6.0, 3.0, 6.0)
		frame.mesh = fb
		frame.position = Vector3(0.0, 1.5, 0.0)
		var fm := StandardMaterial3D.new()
		fm.albedo_color = Color(0.45, 0.6, 0.72, 0.13)
		fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		fm.cull_mode = BaseMaterial3D.CULL_DISABLED
		frame.material_override = fm
		frame.set_meta("studio_no_frame", true)
		_preview_root.add_child(frame)
	elif not hosted and frame != null:
		_preview_root.remove_child(frame)
		frame.queue_free()
	var holder := _preview_root.get_node_or_null("RoomFrame") as Node3D
	if holder == null:
		holder = Node3D.new()
		holder.name = "RoomFrame"
		_preview_root.add_child(holder)
	if hosted:
		holder.position = Vector3(float(spec["host_x"]), float(spec["host_y"]), float(spec["host_z"]))
		holder.rotation = Vector3(0.0, deg_to_rad(float(spec["host_yaw_deg"])), 0.0)
	else:
		holder.transform = Transform3D.IDENTITY
	# The room mesh.
	if _room_node != null and is_instance_valid(_room_node):
		holder.remove_child(_room_node)
		_room_node.queue_free()
	_room_node = _build_room(spec, not _show_walls)
	holder.add_child(_room_node)
	_sync_host_nodes(holder, spec)
	_sync_services(holder, spec)
	_sync_marker(holder, spec)


## One preview node per machine: its real model where the catalog has one,
## a labelled box otherwise. Kept across rebuilds; only moved.
func _sync_host_nodes(holder: Node3D, spec: Dictionary) -> void:
	if _hosts_root == null or not is_instance_valid(_hosts_root):
		_hosts_root = Node3D.new()
		_hosts_root.name = "Machines"
		holder.add_child(_hosts_root)
		_host_nodes.clear()
	var seen := {}
	for h in spec["hosts"]:
		var hd: Dictionary = h
		var id := str(hd["id"])
		seen[id] = true
		var key := "%s|%s|%s" % [str(hd["model_id"]), str(hd["library_id"]), str(hd["graph_preset_id"])]
		var entry: Dictionary = _host_nodes.get(id, {})
		if entry.is_empty() or str(entry["key"]) != key or not is_instance_valid(entry["node"]):
			if not entry.is_empty() and is_instance_valid(entry["node"]):
				(entry["node"] as Node).queue_free()
			entry = {"node": _host_preview(hd), "key": key}
			_hosts_root.add_child(entry["node"])
			_host_nodes[id] = entry
		var node: Node3D = entry["node"]
		node.transform = SpaceDesign.host_local(hd)
	for id in _host_nodes.keys():
		if not seen.has(id):
			var gone: Dictionary = _host_nodes[id]
			if is_instance_valid(gone["node"]):
				(gone["node"] as Node).queue_free()
			_host_nodes.erase(id)


func _host_preview(h: Dictionary) -> Node3D:
	var root := Node3D.new()
	root.name = "Machine_%s" % str(h["id"])
	var mid := str(h["model_id"])
	var size := SpaceDesign.host_size(h)
	var model: Node3D = null
	if not mid.is_empty():
		model = ModelCatalog.instantiate(mid, SpaceHosts._record_extra(h))
	if model != null:
		var scale := ModelCatalog.resolved_scale(mid, 1.0)
		model.scale = Vector3.ONE * scale
		var bb := DesignGallery.model_aabb(model)
		if bb.size.length() > 0.01:
			model.position.y = -bb.position.y
		root.add_child(model)
		return root
	# No model (a crusher is a graph preset; missing art): a ghost box and a tag.
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(size.x, size.z, size.y)
	mi.mesh = box
	mi.position = Vector3(0.0, size.z * 0.5, 0.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.55, 0.62, 0.70, 0.45 if mid.is_empty() else 0.9)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mi.material_override = mat
	root.add_child(mi)
	var tag := Label3D.new()
	tag.text = SpaceDesign.host_label(h) + ("\n" + I18n.t("graph only") if mid.is_empty() else "")
	tag.font = UITheme.font()
	tag.font_size = 36
	tag.pixel_size = 0.004
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.position = Vector3(0.0, size.z + 0.35, 0.0)
	tag.set_meta("studio_no_frame", true)
	root.add_child(tag)
	return root


func _sync_services(holder: Node3D, spec: Dictionary) -> void:
	if _services != null and is_instance_valid(_services):
		holder.remove_child(_services)
		_services.queue_free()
	_services = null
	var runs: Array = SpaceDesign.runs(spec)
	if runs.is_empty() or not _show_runs:
		return
	_services = Node3D.new()
	_services.name = "Services"
	_services.set_meta("studio_no_frame", true)
	# Runs leave each fixture along the floor and turn once toward the door,
	# power, water and waste side by side.
	var lane := {"power": -0.08, "water": 0.0, "waste": 0.08}
	for run in runs:
		var rd: Dictionary = run
		var kind := str(rd["kind"])
		var a: Vector3 = rd["a"]
		var b: Vector3 = rd["b"]
		var off := float(lane.get(kind, 0.0))
		var a2 := Vector3(a.x + off, 0.06, a.z)
		var corner := Vector3(a.x + off, 0.06, b.z - 0.3 + off)
		var b2 := Vector3(b.x + off, 0.06, b.z - 0.3 + off)
		_add_run(_services, a2, corner, kind)
		_add_run(_services, corner, b2, kind)
		_add_run(_services, b2, Vector3(b.x + off, 0.06, b.z + 0.25), kind)
	holder.add_child(_services)


func _add_run(parent: Node3D, a: Vector3, b: Vector3, kind: String) -> void:
	var dir := b - a
	if dir.length() < 0.03:
		return
	var box := BoxMesh.new()
	box.size = Vector3(0.035, 0.035, dir.length() + 0.035)
	var mi := MeshInstance3D.new()
	mi.mesh = box
	var color := Color(0.95, 0.75, 0.2)
	if kind == "water":
		color = Color(0.3, 0.6, 0.95)
	elif kind == "waste":
		color = Color(0.55, 0.42, 0.28)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mi.material_override = mat
	mi.transform = Transform3D(Basis.looking_at(dir.normalized(), Vector3.UP), (a + b) * 0.5)
	parent.add_child(mi)


## The amber outline round the selected thing.
func _sync_marker(holder: Node3D, spec: Dictionary) -> void:
	if _marker == null or not is_instance_valid(_marker):
		_marker = MeshInstance3D.new()
		_marker.name = "Selection"
		_marker.set_meta("studio_no_frame", true)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(1.0, 0.72, 0.2, 0.22)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.no_depth_test = true
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_marker.material_override = mat
		holder.add_child(_marker)
	_marker.visible = false
	if _sel.is_empty():
		return
	for box in SpaceDesign.item_boxes(spec):
		var bd: Dictionary = box
		if str(bd["id"]) != _sel:
			continue
		var size: Vector3 = bd["size"]
		var bm := BoxMesh.new()
		bm.size = Vector3(size.x + 0.08, size.z + 0.06, size.y + 0.08)
		_marker.mesh = bm
		var c: Vector3 = bd["centre"]
		_marker.transform = Transform3D(Basis(Vector3.UP, float(bd["yaw"])), Vector3(c.x, size.z * 0.5, c.z))
		_marker.visible = true
		return


func _frame(reset: bool) -> void:
	var size := _footprint()
	var w := maxf(size.x, 2.4)
	var d := maxf(size.y, 2.4)
	var span := AABB(Vector3(-w * 0.5, 0.0, -d * 0.5), Vector3(w, 2.2, d))
	if str(_spec.get("shell", "")) == "host":
		span = span.merge(AABB(Vector3(-3.0, 0.0, -3.0), Vector3(6.0, 3.0, 6.0)))
	elif _has_items() and str(_spec.get("shell", "")) != "shed":
		# Unsheltered layouts are not centred on the origin.
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for box in SpaceDesign.item_boxes(_spec):
			for p in SpaceDesign._box_corners(box):
				lo = lo.min(p)
				hi = hi.max(p)
		if lo.x != INF:
			span = AABB(Vector3(lo.x, 0.0, lo.y), Vector3(maxf(hi.x - lo.x, 1.0), 2.0, maxf(hi.y - lo.y, 1.0)))
	if reset:
		_studio.reset_orbit()
	_studio.frame_aabb(span, 0.35, 1.3)
	_studio.place_person(span.position.x + span.size.x + 0.9, 0.5)


func _view_plan() -> void:
	_frame(false)
	_studio.set_orbit(0.0, _studio.pitch_max)


func _toggle_walls() -> void:
	_show_walls = _walls_btn.button_pressed
	_rebuild_preview()


func _toggle_runs() -> void:
	_show_runs = _runs_btn.button_pressed
	_rebuild_preview()


# ---------------------------------------------------------------------------
# Picking and dragging in the studio
# ---------------------------------------------------------------------------

func _room_ray(pos: Vector2) -> Dictionary:
	var holder := _preview_root.get_node_or_null("RoomFrame") as Node3D if _preview_root != null else null
	if holder == null:
		return {}
	return _studio.pick_ray_local(holder, pos)


func _floor_point(ray: Dictionary) -> Variant:
	if ray.is_empty():
		return null
	var o: Vector3 = ray["origin"]
	var d: Vector3 = ray["dir"]
	if absf(d.y) < 1e-4:
		return null
	var t := -o.y / d.y
	if t <= 0.0:
		return null
	return o + d * t


func _on_studio_input(e: InputEvent) -> bool:
	if not _has_items():
		return false
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return false
		if mb.pressed:
			var ray := _room_ray(mb.position)
			if ray.is_empty():
				return false
			var hit := SpaceDesign.pick(_spec, ray["origin"], ray["dir"])
			if hit.is_empty():
				return false
			_select(str(hit["id"]))
			var fp: Variant = _floor_point(ray)
			var item := _sel_box_of(_sel)
			if fp is Vector3 and not item.is_empty():
				var c: Vector3 = item["centre"]
				_drag = true
				_drag_moved = false
				_drag_off = Vector3((fp as Vector3).x - c.x, 0.0, (fp as Vector3).z - c.z)
				_drag_before = SpaceDesign.to_json(_spec)
			return true
		if _drag:
			_drag = false
			if _drag_moved:
				_push_undo(_drag_before)
				_refresh(false)
			return true
		return false
	if e is InputEventMouseMotion and _drag:
		var ray2 := _room_ray((e as InputEventMouseMotion).position)
		var fp2: Variant = _floor_point(ray2)
		if not (fp2 is Vector3):
			return true
		var item2 := SpaceDesign.item_by_id(_spec, _sel)
		if item2.is_empty():
			return true
		var step := 0.25 if (e as InputEventMouseMotion).ctrl_pressed else SNAP_M
		var bx := snappedf((fp2 as Vector3).x - _drag_off.x, step)
		var bz := snappedf((fp2 as Vector3).z - _drag_off.z, step)
		var before := _sel_box_of(_sel)
		if not before.is_empty():
			var bc: Vector3 = before["centre"]
			if absf(bc.x - bx) < 1e-4 and absf(bc.z - bz) < 1e-4:
				return true
		_spec = SpaceDesign.set_item_pose(_spec, _sel, bx, bz, float(item2["yaw_deg"]))
		_drag_moved = true
		_rebuild_preview()
		_refresh_selected()
		return true
	return false


func _on_studio_clicked(_pos: Vector2, button: int) -> void:
	# A click on empty floor (a press that hit something was taken above).
	if button == MOUSE_BUTTON_LEFT and not _sel.is_empty():
		_select("")


func _sel_box_of(id: String) -> Dictionary:
	for box in SpaceDesign.item_boxes(_spec):
		if str((box as Dictionary)["id"]) == id:
			return box
	return {}


func _select(id: String) -> void:
	if _sel == id:
		return
	_sel = id
	var holder := _preview_root.get_node_or_null("RoomFrame") as Node3D if _preview_root != null else null
	if holder != null:
		_sync_marker(holder, current_spec())
	_refresh_selected()


func select_item(id: String) -> void:
	_select(id)


func _unhandled_key_input(e: InputEvent) -> void:
	if not _open or not (e is InputEventKey) or not (e as InputEventKey).pressed:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return
	var k := e as InputEventKey
	if k.keycode == KEY_Z and k.ctrl_pressed:
		if k.shift_pressed:
			redo()
		else:
			undo()
		get_viewport().set_input_as_handled()
	elif k.keycode == KEY_Y and k.ctrl_pressed:
		redo()
		get_viewport().set_input_as_handled()
	elif k.keycode == KEY_F and not k.ctrl_pressed:
		_frame(false)
		get_viewport().set_input_as_handled()
	elif _sel.is_empty():
		return
	elif k.keycode == KEY_DELETE or k.keycode == KEY_BACKSPACE:
		remove_selected()
		get_viewport().set_input_as_handled()
	elif k.keycode == KEY_R:
		turn_selected(-90.0 if k.shift_pressed else 90.0)
		get_viewport().set_input_as_handled()
	elif k.keycode == KEY_ESCAPE:
		_select("")
		get_viewport().set_input_as_handled()


func remove_selected() -> void:
	if _sel.is_empty():
		return
	var item := SpaceDesign.item_by_id(_spec, _sel)
	var placed := not str(item.get("prop_id", "")).is_empty()
	var id := _sel
	_sel = ""
	_commit(SpaceDesign.remove_item(_spec, id))
	if placed:
		_say(I18n.t("Removed. Apply takes the placed machine away too."))
	else:
		_say(I18n.t("Removed. Ctrl+Z brings it back."))


func turn_selected(by_deg: float) -> void:
	var item := SpaceDesign.item_by_id(_spec, _sel)
	var box := _sel_box_of(_sel)
	if item.is_empty() or box.is_empty():
		return
	var c: Vector3 = box["centre"]
	_commit(SpaceDesign.set_item_pose(_spec, _sel, c.x, c.z, float(item["yaw_deg"]) + by_deg))


func _refresh_selected() -> void:
	if _sel_box == null:
		return
	var item := SpaceDesign.item_by_id(_spec, _sel)
	var box := _sel_box_of(_sel)
	var want_key := "" if item.is_empty() else _sel
	if str(_sel_box.get_meta("built_for", "?")) != want_key:
		for c in _sel_box.get_children():
			_sel_box.remove_child(c)
			c.queue_free()
		_sel_box.set_meta("built_for", want_key)
		if item.is_empty():
			_sel_box.add_child(EmptyState.row("mouse-pointer-2",
				I18n.t("Click a fixture in the view to move, turn or remove it.")))
			return
		var title := Label.new()
		title.name = "sel_title"
		title.add_theme_font_override("font", UITheme.font("semibold"))
		_sel_box.add_child(title)
		var what := Label.new()
		what.name = "sel_what"
		what.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		what.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		what.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		_sel_box.add_child(what)
		_sel_x_row = FormRow.spin(I18n.t("Across"), -40, 40, 0.05, "m",
			func(v: float) -> void: _set_sel_pos(v, NAN), I18n.t("Left and right, seen from the door"), "sel_x")
		_sel_box.add_child(_sel_x_row)
		_sel_z_row = FormRow.spin(I18n.t("Depth"), -40, 40, 0.05, "m",
			func(v: float) -> void: _set_sel_pos(NAN, v), I18n.t("Toward the door is positive"), "sel_z")
		_sel_box.add_child(_sel_z_row)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", UITheme.SPACE_XS)
		var ccw := IconButton.make("rotate-ccw", I18n.t("Turn a quarter turn left (Shift+R)"), turn_selected.bind(-90.0))
		ccw.name = "sel_turn_left"
		line.add_child(ccw)
		var cw := IconButton.make("rotate-cw", I18n.t("Turn a quarter turn right (R)"), turn_selected.bind(90.0))
		cw.name = "sel_turn_right"
		line.add_child(cw)
		var fine := IconButton.make("rotate-cw", I18n.t("Turn 15°"), turn_selected.bind(15.0), "15°")
		line.add_child(fine)
		var gap := Control.new()
		gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(gap)
		var del := Button.new()
		del.name = "sel_remove"
		del.text = I18n.t("Remove")
		del.icon = UiIcons.icon("trash-2", 14)
		del.tooltip_text = I18n.t("Remove it from the room (Del)")
		del.focus_mode = Control.FOCUS_NONE
		del.pressed.connect(remove_selected)
		UITheme.style_button(del)
		line.add_child(del)
		_sel_box.add_child(line)
	if item.is_empty() or box.is_empty():
		return
	_syncing = true
	var c2: Vector3 = box["centre"]
	(_sel_box.get_node("sel_title") as Label).text = str(box["label"])
	(_sel_box.get_node("sel_what") as Label).text = _item_note(item)
	if _sel_x_row != null and is_instance_valid(_sel_x_row):
		_sel_x_row.set_value(c2.x)
	if _sel_z_row != null and is_instance_valid(_sel_z_row):
		_sel_z_row.set_value(c2.z)
	_syncing = false


func _item_note(item: Dictionary) -> String:
	if str(item.get("_kind", "")) == "host":
		if str(item.get("model_id", "")).is_empty():
			return I18n.f("No 3D model. Add the “{preset}” preset on the graph.",
				{"preset": str(item.get("graph_preset_id", ""))})
		if not str(item.get("prop_id", "")).is_empty():
			return I18n.t("Placed with the room. Apply moves it in the world.")
		return I18n.t("Placed with the room, with its own node on the graph.")
	var row := SpaceFixtureCatalog.row(str(item.get("catalog", "")))
	var bits: Array = []
	match str(row.get("emits", "")):
		"seat":
			bits.append(UiText.count(maxi(int(row.get("seats", 1)), 1), "seat"))
		"":
			bits.append(I18n.t("Furniture"))
		_:
			var words := {"store": "Cooks fetch produce here", "prep": "A cook works here",
				"stove": "The pot cooks here", "wash": "Washing up happens here",
				"serve": "Servers plate up here"}
			bits.append(I18n.t(str(words.get(str(row["emits"]), ""))))
	if float(row.get("watts", 0.0)) > 0.0:
		bits.append(UiText.num(float(row["watts"]), "W"))
	var uses: Array = row.get("uses", [])
	if not uses.is_empty():
		bits.append(I18n.f("needs {what}", {"what": ", ".join(PackedStringArray(uses))}))
	return " · ".join(PackedStringArray(bits))


func _set_sel_pos(x: float, z: float) -> void:
	if _syncing or _sel.is_empty():
		return
	var item := SpaceDesign.item_by_id(_spec, _sel)
	var box := _sel_box_of(_sel)
	if item.is_empty() or box.is_empty():
		return
	var c: Vector3 = box["centre"]
	_commit(SpaceDesign.set_item_pose(_spec, _sel, c.x if is_nan(x) else x, c.z if is_nan(z) else z,
		float(item["yaw_deg"])))


# ---------------------------------------------------------------------------
# Edits from the right column
# ---------------------------------------------------------------------------

func _set_param(key: String, value: Variant) -> void:
	if _syncing:
		return
	var s := current_spec()
	var p: Dictionary = (s["params"] as Dictionary).duplicate(true)
	p[key] = value
	if key == "stalls" and int(value) < 2:
		p["rows"] = 1
	s["params"] = p
	_commit(s, key == "stalls" or key == "rows")


func _set_dining(seats: int, per_table: int) -> void:
	if _syncing:
		return
	var p: Dictionary = _spec.get("params", {})
	var n := seats if seats > 0 else (SpaceDesign.derive(_spec)["seats"] as Array).size()
	var per := per_table if per_table > 0 else int(p.get("per_table", 6))
	var next := SpaceDesign.set_dining(_spec, maxi(n, 1), per)
	_keep_place(next)
	_commit(next, true)


## Carry where the room stands across a rebuild of its fixtures.
func _keep_place(next: Dictionary) -> void:
	for k in ["host_prop_id", "host_x", "host_y", "host_z", "host_yaw_deg", "shell", "name"]:
		next[k] = _spec.get(k, next.get(k))


func _on_add_fixture(catalog: String) -> void:
	var next := SpaceDesign.add_fixture(_spec, catalog)
	var added := ""
	var had := {}
	for f in _spec["fixtures"]:
		had[str((f as Dictionary)["id"])] = true
	for f in next["fixtures"]:
		if not had.has(str((f as Dictionary)["id"])):
			added = str((f as Dictionary)["id"])
	_commit(next)
	_select(added)
	_say(I18n.t("Added. Drag it where it belongs."))


func _on_add_host() -> void:
	if _host_pick == null or _host_pick.item_count == 0:
		return
	var which := str(_host_pick.get_item_metadata(_host_pick.selected))
	var had := {}
	for h in _spec["hosts"]:
		had[str((h as Dictionary)["id"])] = true
	var next := SpaceDesign.add_host(_spec, which)
	var added := ""
	for h in next["hosts"]:
		if not had.has(str((h as Dictionary)["id"])):
			added = str((h as Dictionary)["id"])
	if added.is_empty():
		_say(I18n.t("That is already in the room."), true)
		return
	_commit(next, true)
	_select(added)
	if SpaceDesign.crusher_by_id(which).is_empty():
		_say(I18n.t("Added. Drag it where it belongs; Place or Apply puts it in the world."))
	else:
		_say(I18n.t("Noted in the room. It has no 3D model: add its preset on the graph."))


## Where the room stands: "none", "shed" or "host" (inside a placed structure).
func set_shell(shell: String) -> void:
	_set_shell(shell)


func _set_shell(shell: String) -> void:
	if _syncing:
		return
	var s := current_spec()
	s["shell"] = shell
	_commit(s, true)
	if shell == "host":
		var issues: Array = SpaceDesign.derive(_spec)["issues"]
		if not issues.is_empty():
			_say(str(issues[0]), true)


func _on_match() -> void:
	var main := _main()
	var n := SpaceDesign.headcount_at(main, _match_point(main))
	if n <= 0:
		_say(I18n.t("Nobody lives near here yet, so there is nothing to match."), true)
		return
	var patch := SpaceDesign.match_counts(_type, CampProvisioning.requirements(n))
	var next := SpaceDesign.apply_match(_spec, patch)
	_keep_place(next)
	_commit(next, true)
	var got := ""
	if patch.has("stalls"):
		got = UiText.count(int((_spec["params"] as Dictionary).get("stalls", 0)), "stall")
	elif patch.has("seats"):
		got = UiText.count((SpaceDesign.derive(_spec)["seats"] as Array).size(), "seat")
	var line := I18n.f("Sized for {people}: {got}.", {"people": UiText.count(n, "person", "people"), "got": got})
	if patch.has("stalls") and int(patch["stalls"]) < int(CampProvisioning.requirements(n).get(
			"restroom_slots" if _type == "restroom" else "shower_slots", 0)):
		line += " " + I18n.t("That is the most one building holds; place a second for the rest.")
	if not _prop_id.is_empty():
		line += " " + I18n.t("Apply writes it onto the placed room.")
	_say(line)


func _match_point(main: Node) -> Vector2:
	if not _prop_id.is_empty():
		var rec := PlacedPropService.get_prop_record(main, _prop_id)
		if not rec.is_empty():
			return Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	if not _space_id.is_empty():
		var p: Variant = _area_point(main)
		if p is Vector2:
			return p
	var player := main.get_node_or_null("Player") as Node3D if main != null else null
	if player != null:
		return Vector2(player.global_position.x, player.global_position.z)
	return Vector2.ZERO


func _on_kitchen_load() -> void:
	var main := _main()
	if _prop_id.is_empty() or main == null:
		_say(I18n.t("Place the kitchen first; the load goes onto its graph node."), true)
		return
	var rec := PlacedPropService.get_prop_record(main, _prop_id)
	var gid := str(rec.get("graph_item_id", ""))
	var sgv := PlacedPropService._system_graph_view(main)
	var model: Variant = sgv.get("model") if sgv != null else null
	if gid.is_empty() or model == null:
		_say(I18n.t("This kitchen has no node on the graph yet. Add a Kitchen there and bind it to this prop."), true)
		return
	var item: Dictionary = model.call("get_item", gid)
	var specs: Dictionary = item.get("specs", {})
	if str(specs.get("role", "")) != "kitchen":
		_say(I18n.t("The node bound to this prop is not a kitchen."), true)
		return
	var applied := SpaceDesign.apply_kitchen_load(_spec, float(specs.get("watts", 0.0)))
	_spec = applied["spec"]
	if bool(applied["changed"]):
		specs = specs.duplicate(true)
		specs["watts"] = float(applied["watts"])
		model.call("update_item", gid, {"specs": specs})
		PlacedPropService.update_prop_record(main, _prop_id, {"space_spec": current_spec()}, false)
		_say(I18n.f("The kitchen node now draws {w}.", {"w": UiText.num(float(applied["watts"]), "W")}))
	else:
		_say(I18n.t("That load is already on the kitchen."))
	_sync_rows()


func _on_stall_lights() -> void:
	var spec := SpaceDesign.builder_spec(_spec)
	var pid := _prop_id
	var tree := get_tree()
	close()
	ShowerHouseModal.open(tree, {"spec": spec, "prop_id": pid})


# --- inside a placed structure ------------------------------------------------

func _refresh_sit() -> void:
	if _sit_pick == null:
		return
	_syncing = true
	_sit_pick.set_block_signals(true)
	_sit_pick.clear()
	_sit_pick.add_item(I18n.t("Choose a structure…"))
	_sit_pick.set_item_metadata(0, "")
	var want := str(_spec.get("host_prop_id", ""))
	var picked := 0
	var i := 1
	for row in _sit_choices():
		var rd: Dictionary = row
		_sit_pick.add_item(str(rd["label"]))
		_sit_pick.set_item_metadata(i, str(rd["id"]))
		if str(rd["id"]) == want:
			picked = i
		i += 1
	_sit_pick.select(picked)
	_sit_pick.set_block_signals(false)
	_sit_x.set_value_no_signal(float(_spec.get("host_x", 0.0)))
	_sit_y.set_value_no_signal(float(_spec.get("host_y", 0.0)))
	_sit_z.set_value_no_signal(float(_spec.get("host_z", 0.0)))
	_sit_yaw.set_value_no_signal(float(_spec.get("host_yaw_deg", 0.0)))
	_syncing = false


## Placed things a room could sit in: the twelve nearest the player (or the
## room), each named with its distance so two of a kind can be told apart.
## The room's own machines and other rooms' machines are left out.
func _sit_choices() -> Array:
	var main := _main()
	var origin := Vector3.ZERO
	var player := main.get_node_or_null("Player") as Node3D if main != null else null
	if player != null:
		origin = player.global_position
	if not _prop_id.is_empty():
		var mine := PlacedPropService.get_prop_record(main, _prop_id)
		if not mine.is_empty():
			origin = Vector3(float(mine.get("x", 0.0)), 0.0, float(mine.get("z", 0.0)))
	var rows: Array = []
	var want := str(_spec.get("host_prop_id", ""))
	for rec in PlacedPropService.mp_records(main):
		if not (rec is Dictionary):
			continue
		var rd: Dictionary = rec
		var id := str(rd.get("id", ""))
		if id.is_empty() or id == _prop_id:
			continue
		if PlacedPropHosts.is_owned(rd) or bool(rd.get("packed", false)):
			continue
		var mid := str(rd.get("model_id", ""))
		var label := str(ModelCatalog.find(mid).get("label", mid))
		if label.is_empty():
			label = mid
		var dist := Vector2(float(rd.get("x", 0.0)) - origin.x, float(rd.get("z", 0.0)) - origin.z).length()
		rows.append({"id": id, "label": I18n.f("{name} · {dist} away", {"name": label, "dist": UiText.num(dist, "m")}),
			"d": dist})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["d"]) < float(b["d"]))
	var out: Array = []
	var kept := false
	for row in rows:
		if out.size() >= 12 and (kept or want.is_empty()):
			break
		if out.size() < 12 or str((row as Dictionary)["id"]) == want:
			out.append(row)
			kept = kept or str((row as Dictionary)["id"]) == want
	if not want.is_empty() and not kept:
		out.append({"id": want, "label": I18n.t("A structure that is no longer placed"), "d": 0.0})
	return out


func _on_sit_prop(index: int) -> void:
	if _syncing or _sit_pick == null:
		return
	var s := current_spec()
	s["host_prop_id"] = str(_sit_pick.get_item_metadata(index))
	s["shell"] = "host"
	_commit(s)
	var issues: Array = SpaceDesign.derive(_spec)["issues"]
	_say("" if issues.is_empty() else str(issues[0]), not issues.is_empty())


func _on_sit_offset(_v: float) -> void:
	if _syncing:
		return
	var s := current_spec()
	s["host_x"] = _sit_x.value
	s["host_y"] = _sit_y.value
	s["host_z"] = _sit_z.value
	s["host_yaw_deg"] = _sit_yaw.value
	s["shell"] = "host"
	_commit(s)


# ---------------------------------------------------------------------------
# Place and apply
# ---------------------------------------------------------------------------

func _record_extra() -> Dictionary:
	var spec := current_spec()
	var extra := {"space_spec": spec}
	if _type == "shower":
		extra["shower_spec"] = SpaceDesign.builder_spec(spec)
	elif _type == "restroom":
		extra["toilet_spec"] = SpaceDesign.builder_spec(spec)
	return extra


func _model_id() -> String:
	match _type:
		"shower":
			return ShowerHouseBuilder.MODEL_ID
		"restroom":
			return ToiletBankBuilder.MODEL_ID
		"kitchen":
			return CampKitchenBuilder.MODEL_ID
		_:
			return SpaceRoomBuilder.MODEL_ID


## What stops this layout being placed or applied ("" = nothing).
func _blocker() -> String:
	for c in SpaceDesign.checks(_spec):
		var cd: Dictionary = c
		if str(cd["level"]) == "error" and str(_spec.get("shell", "")) == "host" \
				and str(_spec.get("host_prop_id", "")).is_empty():
			return str(cd["text"])
	return ""


func _on_place() -> void:
	var stop := _blocker()
	if not stop.is_empty():
		_say(stop, true)
		return
	# A copy is a new room: it places its own machines.
	var extra := _record_extra()
	var copy: Dictionary = (extra["space_spec"] as Dictionary).duplicate(true)
	for h in copy["hosts"]:
		(h as Dictionary)["prop_id"] = ""
	copy["extra_w_applied"] = false
	extra["space_spec"] = copy
	if not _space_id.is_empty():
		var placed := place_on_area()
		if bool(placed.get("ok", false)):
			close()
		else:
			_say(I18n.f("Could not place: {error}", {"error": str(placed.get("error", "no world"))}), true)
		return
	var res: Dictionary = PlacedPropService.begin_placement(_main(), _model_id(), {"record_extra": extra})
	if bool(res.get("ok", false)):
		close()
	else:
		_say(I18n.f("Could not place: {error}", {"error": str(res.get("error", "no world"))}), true)


## Place the open design at the area's interior point and remember it as
## room_prop. Does not tag a second space. Returns the place result.
func place_on_area() -> Dictionary:
	var main := _main()
	var p: Variant = _area_point(main)
	if not (p is Vector2):
		return {"ok": false, "error": "the area has no interior"}
	var extra := _record_extra()
	extra["area_for"] = _space_id
	extra["yaw"] = 0.0
	var res: Dictionary = PlacedPropService.place_model_at_xz(main, _model_id(),
		(p as Vector2).x, (p as Vector2).y, extra)
	if not bool(res.get("ok", false)):
		return res
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var reg: SpaceRegistry = loader.get("npc_spaces") if loader != null else null
	if reg != null:
		reg.set_space_fields(_space_id, {"room_prop": str(res.get("prop_id", ""))})
		if loader.has_method("save_npc_spaces"):
			loader.call("save_npc_spaces")
	return res


func _area_point(main: Node) -> Variant:
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var reg: SpaceRegistry = loader.get("npc_spaces") if loader != null else null
	if reg == null or _space_id.is_empty():
		return null
	var rec := reg.find_by_id(_space_id)
	var tgt: Dictionary = rec.get("target", {})
	return SpaceRegistry.area_interior_point(tgt.get("poly", []))


func _on_apply() -> void:
	if _prop_id.is_empty():
		return
	var stop := _blocker()
	if not stop.is_empty():
		_say(stop, true)
		return
	var main := _main()
	var extra := _record_extra()
	PlacedPropService.update_prop_record(main, _prop_id, extra, true)
	SpaceHosts.mount_on_prop(main, _prop_id)
	var line := I18n.t("Applied to the placed room.")
	match _type:
		"shower":
			PlacedPropService._auto_tag_shower_house(main, _prop_id)
			PropModelLights.sync_prop(main, _prop_id)
		"restroom":
			PlacedPropService._auto_tag_toilet_bank(main, _prop_id)
		"dining", "laundry":
			PlacedPropService._tag_space_room(main, _prop_id)
		"workshop", "recycling", "power", "server":
			var res := SpaceHosts.sync(main, _prop_id)
			var bits: Array = []
			if int(res["placed"]) > 0:
				bits.append(I18n.f("{n} placed", {"n": str(int(res["placed"]))}))
			if int(res["moved"]) > 0:
				bits.append(I18n.f("{n} moved", {"n": str(int(res["moved"]))}))
			if int(res["removed"]) > 0:
				bits.append(I18n.f("{n} removed", {"n": str(int(res["removed"]))}))
			if not bits.is_empty():
				line += " " + I18n.t("Machines:") + " " + ", ".join(PackedStringArray(bits)) + "."
			# The placed ids are on the record now: read them back.
			var rec := PlacedPropService.get_prop_record(main, _prop_id)
			if rec.get("space_spec") is Dictionary:
				_spec = SpaceDesign.normalize(rec["space_spec"])
				_spec["type"] = _type
		_:
			if str(PlacedPropService.get_prop_record(main, _prop_id).get("area_for", "")).is_empty():
				PlacedPropService._tag_camp_kitchen(main, _prop_id)
	_undo.clear()
	_redo.clear()
	_sync_undo()
	_say(line)


func _main() -> Node:
	var tree := get_tree()
	var main: Node = tree.get_first_node_in_group("main_scene")
	if main == null:
		main = tree.current_scene
	return main
