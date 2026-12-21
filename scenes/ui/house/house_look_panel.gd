class_name HouseLookPanel
extends Node

## The Look rows of the House designer (F-057 slice 1): style, roof, walls,
## foundation and basement, massing. Ported from the Building Builder's right
## column. It builds its rows (SectionHeader + FormRow, each control named by
## its row id) straight into the designer's right column, so DesignerColumn
## can fold them and find them; it holds no spec. The modal owns the spec and
## the undo stack:
##   edit_begin           - push an undo step now (once per gesture)
##   look_changed(k, v)   - write key k (v null = erase it)
##   action(id)           - a button ("street_style_all")
## `sync_from(spec, record)` writes a spec into the controls without signals.
##
## A street (OSM) house also gets the People rows (the space a building is
## tagged as: SpaceRegistry, never the style layer, so the house keeps its
## place in the merged street mesh) and the Swap row (replace the house with a
## model; the modal does it on action("swap"), reading `swap_model_id()`).
## Pure UI: no autoload names (the compile smoke loads it under --script).

signal edit_begin
signal look_changed(key: String, value: Variant)
signal action(id: String)        ## "style_all", "swap"
## The Condition rows (ruins, F-045 phase 8): the house's own record, {} = the
## same as the area. Never part of the look spec or its undo.
signal condition_changed(rec: Dictionary)

const QUIET_MS := 600           ## a slider / spin / colour edit after this much quiet is a new undo step

const ROOF_SHAPES := [["", "Auto (map / style)"], ["flat", "Flat"], ["gabled", "Gabled"],
	["hipped", "Hipped"], ["pyramidal", "Pyramidal"], ["skillion", "Skillion"]]
const ROOF_MATERIALS := [["", "Auto"], ["shingle", "Shingle"], ["metal", "Metal"], ["tile", "Tile"]]
const WALL_MODES := [["", "Auto (tags / size)"], [0, "Lap siding"], [1, "Trailer (ribbed metal)"],
	[2, "Corrugated steel"], [3, "Plywood / T1-11"], [4, "Stucco / block"], [5, "Brick"],
	[6, "Board and batten"], [7, "Cedar shingle"], [8, "Stone"]]
const CHIMNEY_MATERIALS := [["", "Brick"], ["stone", "Stone"]]
const CHIMNEYS := [["", "Auto"], ["yes", "Yes"], ["no", "No"]]
const BASEMENT_ENTRIES := ["Areaway steps", "Walkout", "No outside door"]

var _box: VBoxContainer = null
var _rows: Dictionary = {}          ## row id -> FormRow
var _syncing := false
var _dragging := false
var _last_ms := -100000
var _basement: Dictionary = {}
var _hillside: Dictionary = {}
var _facade_files := PackedStringArray()
var _loader: Node = null
var _world_pack := BuildingStylePacks.DEFAULT_ID
var _kind := HouseLook.KIND_NEW
var _planned := false
var _prov: Label = null
var _pieces_lbl: Label = null
var _osm_idx := -1
var _swap_models: Array = []


## Loader (facade texture list, street style) and the world's street pack.
func bind(loader: Node, world_pack: String) -> void:
	_loader = loader
	_world_pack = world_pack if world_pack != "" else BuildingStylePacks.DEFAULT_ID


# --- build ----------------------------------------------------------------------

func build(box: VBoxContainer) -> void:
	_box = box
	box.add_child(SectionHeader.make("Style"))
	var style_items: Array = []
	for id: String in BuildingStylePacks.ids():
		style_items.append([id, BuildingStylePacks.label(id)])
	var st := _option("street_style", "Style", style_items, func(v: Variant) -> void: _discrete("street_style", v),
		"Walls, colours, roof, eaves and windows in one choice. Pick one, then fine-tune below.")
	var ob := st.control as OptionButton
	for i in ob.item_count:
		ob.set_item_tooltip(i, str(BuildingStylePacks.get_pack(str(ob.get_item_metadata(i))).get("blurb", "")))
	var all_btn := Button.new()
	all_btn.name = "street_style_all"
	all_btn.text = "Use for every house here"
	all_btn.tooltip_text = "Make this the style of every mapped house in this world. Houses you styled yourself keep their look."
	UITheme.style_button(all_btn)
	all_btn.pressed.connect(func() -> void: action.emit("style_all"))
	_add_extra("street_style_all", all_btn)
	_prov = Label.new()
	_prov.name = "roof_source"
	_prov.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_prov.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	box.add_child(_prov)

	_build_condition(box)

	box.add_child(SectionHeader.make("Roof"))
	_option("roof_shape", "Shape", ROOF_SHAPES, func(v: Variant) -> void:
		_discrete("roof_shape", null if str(v) == "" else str(v)), "The roof form (the map's tag, or yours)")
	_slider("roof_pitch", "Pitch", 5.0, 60.0, 28.0, 1.0, "°", "roof_pitch_deg")
	_slider("roof_eave", "Eave", 0.0, 1.5, 0.0, 0.05, "m", "overhang_m")
	_colour("roof_color", "Roof colour", "roof_color")
	_option("roof_material", "Material", ROOF_MATERIALS, func(v: Variant) -> void:
		_discrete("roof_material", null if str(v) == "" else str(v)), "Shingle, metal or tile")
	_check("ridge_across", "Ridge", "Runs across the house", "Turn the ridge across the house", func(on: bool) -> void:
		_discrete("ridge_axis", "across" if on else null))
	_check("skillion_flip", "Slope", "Flip it", "A skillion roof falls the other way", func(on: bool) -> void:
		_discrete("skillion_flip", true if on else null))
	var pieces_box := VBoxContainer.new()
	pieces_box.name = "roof_pieces"
	_pieces_lbl = Label.new()
	_pieces_lbl.name = "roof_pieces_info"
	_pieces_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_pieces_lbl.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_pieces_lbl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	pieces_box.add_child(_pieces_lbl)
	var pieces_row := HBoxContainer.new()
	for spec: Array in [["roof_one_ridge", "One ridge", "roof_one",
			"Take the roof pieces away: one ridge over the whole house"],
			["roof_fit_wings", "Fit to the wings", "roof_fit",
			"Give each wing of the house its own gable"]]:
		var b := Button.new()
		b.name = str(spec[0])
		b.text = str(spec[1])
		b.tooltip_text = str(spec[3])
		UITheme.style_button(b)
		var act := str(spec[2])
		b.pressed.connect(func() -> void: action.emit(act))
		pieces_row.add_child(b)
	pieces_box.add_child(pieces_row)
	_add_extra("roof_pieces", pieces_box)
	_option("chimney", "Chimney", CHIMNEYS, func(v: Variant) -> void:
		_discrete("chimney", null if str(v) == "" else (str(v) == "yes")), "A chimney through the roof")
	_option("chimney_material", "Chimney of", CHIMNEY_MATERIALS, func(v: Variant) -> void:
		_discrete("chimney_material", null if str(v) == "" else str(v)), "What the chimney is built of")
	_chimney_spin("chimney_x", "Chimney across", 0, "Where the chimney stands, left to right on the plan. Empty: near the ridge, where the house's own number puts it.")
	_chimney_spin("chimney_z", "Chimney front-back", 1, "Where the chimney stands, front to back on the plan")
	_add("chimney_w", FormRow.spin("Chimney width", 0.0, 3.0, 0.05, "m", func(v: float) -> void:
		if not _syncing:
			_discrete("chimney_w_m", null if v < 0.3 else v), "0 = the plain 0.8 m chimney", "chimney_w"))
	var trim_items: Array = [["", "Auto"]]
	for i in HouseLook.TRIM_NAMES.size():
		trim_items.append([i, HouseLook.TRIM_NAMES[i]])
	_option("trim", "Trim colour", trim_items, func(v: Variant) -> void:
		_discrete("trim", null if str(v) == "" else int(v)), "The fascia, corner boards and window trim")

	box.add_child(SectionHeader.make("Walls"))
	_colour("wall_color", "Wall colour", "wall_color")
	_option("wall_mode", "Material", WALL_MODES, func(v: Variant) -> void:
		_discrete("wall_mode", null if str(v) == "" else int(v)), "The wall finish the shader draws")
	var upper: Array = [["", "Auto"], [-1, "Same as the walls"]]
	for i in range(1, WALL_MODES.size()):
		upper.append([int(WALL_MODES[i][0]), WALL_MODES[i][1]])
	_option("upper_wall_mode", "Upper storey", upper, func(v: Variant) -> void:
		_discrete("upper_wall_mode", null if str(v) == "" else int(v)), "A second wall material above the first storey and in the gables")
	var shutters: Array = [["", "Auto"], [-1, "None"]]
	for i in HouseLook.TRIM_NAMES.size():
		shutters.append([i, HouseLook.TRIM_NAMES[i]])
	_option("shutters", "Shutters", shutters, func(v: Variant) -> void:
		_discrete("shutters", null if str(v) == "" else int(v)), "Shutters beside the windows, and their colour")
	_option("facade_tex", "Facade texture", [["", "None (procedural)"]], func(v: Variant) -> void:
		_discrete("wall_texture", null if str(v) == "" else str(v)),
		"A photo strip from user://maps/facade_textures/, tiled on the walls at real size")
	_spin("tile_w", "Tile width", 0.5, 50.0, 4.0, "wall_tex_w_m")
	_spin("tile_h", "Tile height", 0.5, 50.0, 3.0, "wall_tex_h_m")
	_check("light_windows", "Lit windows", "Glow after dusk", "Windows glow after dusk", func(on: bool) -> void:
		_discrete("light_windows", on))
	_check("corner_trim", "Corner boards", "Trim the corners", "Trim boards on the corners", func(on: bool) -> void:
		_discrete("corner_trim", on))

	box.add_child(SectionHeader.make("Foundation and basement"))
	var found: Array = []
	for f: String in BuildingFeatures.FOUNDATIONS:
		found.append([f, f.capitalize()])
	_option("foundation", "Foundation", found, func(v: Variant) -> void: _discrete("foundation", str(v)))
	_slider("basement_depth", "Basement depth", 0.0, 4.0, 0.0, 0.05, "m", "", func(v: float) -> void:
		_set_basement("depth_m", v))
	var entries: Array = []
	for i in BasementBuilder.ENTRIES.size():
		entries.append([BasementBuilder.ENTRIES[i], BASEMENT_ENTRIES[i]])
	_option("basement_entry", "Way in", entries, func(v: Variant) -> void:
		_set_basement("entry", str(v), true), "Steps down in a narrow areaway, or the ground dug away for a walkout door")
	_option("basement_edge", "Door in", [[0, "Front"], [1, "Right"], [2, "Back"], [3, "Left"]], func(v: Variant) -> void:
		_set_basement("edge", int(v), true), "The wall the basement door is in")
	var sides: Array = []
	for sd: String in ["", "-z", "+z", "-x", "+x"]:
		sides.append([sd, str(HouseSite.SIDE_WORDS[sd])])
	_option("hillside_side", "On a slope", sides, func(v: Variant) -> void:
		_set_hillside("uphill", str(v), true),
		"A house cut into a hillside: the lower storey opens at ground level on the downhill side, the storey over it on the uphill side. The ground is dug and filled to suit.")
	_slider("hillside_sink", "Sunk into the slope", -1.0, 8.0, 0.0, 0.05, "m", "", func(v: float) -> void:
		_set_hillside("sink_m", v))
	var fit_btn := Button.new()
	fit_btn.name = "hillside_fit_btn"
	fit_btn.text = "Fit to the ground"
	fit_btn.tooltip_text = "Read the slope under the placed house: which side is uphill, and how far to sink it so the lower floor meets the ground"
	UITheme.style_button(fit_btn)
	fit_btn.pressed.connect(func() -> void: action.emit("hillside_fit"))
	_add_extra("hillside_fit", fit_btn)

	# the mapped solar array on this house's roof: its numbers, and onto the power graph
	var sol := VBoxContainer.new()
	sol.name = "roof_solar"
	sol.add_child(SectionHeader.make("Roof solar"))
	_solar_note = Label.new()
	_solar_note.name = "roof_solar_note"
	_solar_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_solar_note.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_solar_note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	sol.add_child(_solar_note)
	var srow := HFlowContainer.new()
	_solar_add = Button.new()
	_solar_add.name = "roof_solar_add"
	_solar_add.text = "Add to the system graph"
	_solar_add.tooltip_text = "Wire this roof's solar array into the power system, at the roof's own tilt and bearing"
	UITheme.style_button(_solar_add)
	_solar_add.pressed.connect(func() -> void: action.emit("roof_solar_add"))
	srow.add_child(_solar_add)
	_solar_edit = Button.new()
	_solar_edit.name = "roof_solar_edit"
	_solar_edit.text = "Panels and watts…"
	_solar_edit.tooltip_text = "Say how many panels the array really has and what each is rated at"
	UITheme.style_button(_solar_edit)
	_solar_edit.pressed.connect(func() -> void: action.emit("roof_solar_edit"))
	srow.add_child(_solar_edit)
	sol.add_child(srow)
	_add_extra("roof_solar", sol)

	box.add_child(SectionHeader.make("Massing"))
	_slider("height", "Height", 2.0, 30.0, 8.0, 0.1, "m", "height_m")
	_slider("raise", "Raise", -3.0, 3.0, 0.0, 0.05, "m", "base_y_offset_m")
	_slider("width", "Width", 3.0, 24.0, 8.0, 0.1, "m", "width_m")
	_slider("depth", "Depth", 2.4, 16.0, 6.0, 0.1, "m", "depth_m")
	var wings: Array = []
	for w: String in BuildingFeatures.WINGS:
		wings.append([w, w.capitalize()])
	_option("wing", "Wing", wings, func(v: Variant) -> void: _discrete("wing", str(v)), "An ell off the main block")
	_slider("stories", "Stories", 1.0, 3.0, 1.0, 1.0, "", "", func(v: float) -> void:
		_set_quiet("height_m", v * BuildingBuilder.LEVELS_TO_METRES))

	box.add_child(SectionHeader.make("People", "", "a space they walk to"))
	var space_items: Array = [["", "None"]]
	for t: Variant in SpaceTypes.TYPES:
		space_items.append([str(t), SpaceTypes.label(str(t))])
	_option("npc_space", "Space", space_items, func(v: Variant) -> void: _on_space_type(str(v)),
		"Tag this house as a space people walk to (restroom, kitchen, ...). It never changes how the house is drawn.")
	_add("npc_capacity", FormRow.spin("Capacity", 1.0, 5000.0, 1.0, "people", func(v: float) -> void:
		if not _syncing:
			_on_space_capacity(int(v)), "How many people can use this space at once", "npc_capacity"))

	box.add_child(SectionHeader.make("Swap", "", "for a model"))
	_swap_models = _structure_models()
	var swap_items: Array = []
	for m: Dictionary in _swap_models:
		swap_items.append([str(m.get("id", "")), str(m.get("label", m.get("id", "?")))])
	if swap_items.is_empty():
		swap_items.append(["", "(no models)"])
	_option("swap_model", "Model", swap_items, Callable(), "The structure that takes this house's place")
	var swap_btn := Button.new()
	swap_btn.name = "swap_do"
	swap_btn.text = "Swap"
	swap_btn.tooltip_text = "Replace this house with the chosen model. Delete the model to bring the house back."
	UITheme.style_button(swap_btn)
	swap_btn.pressed.connect(func() -> void: action.emit("swap"))
	_add_extra("swap_do", swap_btn)
	set_target(_kind, _planned)


## Which rows show for this kind of target.
func set_target(kind: String, planned: bool) -> void:
	_kind = kind
	_planned = planned
	var shown := HouseLook.rows_for(kind, planned)
	for id: String in _rows:
		(_rows[id] as Control).visible = shown.has(id)
	if _rows.has("roof_pieces"):
		(_rows["roof_pieces"] as Control).visible = planned
	for id: String in CONDITION_ROWS:
		if _rows.has(id):
			(_rows[id] as Control).visible = kind != HouseLook.KIND_NEW
	_sync_condition_enabled()
	refresh_people()


## True when the Massing section has a row to show.
func shows_massing() -> bool:
	var shown := HouseLook.rows_for(_kind, _planned)
	for id: String in ["height", "raise", "width", "depth", "wing", "stories"]:
		if shown.has(id):
			return true
	return false


## The street house this panel is for (the People and Swap rows act on it).
func set_osm(building_idx: int) -> void:
	_osm_idx = building_idx
	refresh_people()


## The model the Swap row has picked ("" = none).
func swap_model_id() -> String:
	var r := _rows.get("swap_model") as FormRow
	if r == null or not (r.control is OptionButton):
		return ""
	var ob := r.control as OptionButton
	return str(ob.get_item_metadata(maxi(ob.selected, 0))) if ob.item_count > 0 else ""


func control(id: String) -> Control:
	var r := _rows.get(id) as Control
	if r is FormRow:
		return (r as FormRow).control
	return r


func row(id: String) -> Control:
	return _rows.get(id) as Control


## Opens the folds above a row so its control can be clicked (checks).
func reveal(id: String) -> Control:
	var c := control(id)
	var p: Node = c.get_parent() if c != null else null
	while p != null:
		if p is FoldableContainer and (p as FoldableContainer).folded:
			(p as FoldableContainer).folded = false
		p = p.get_parent()
	return c


# --- row builders ---------------------------------------------------------------

func _add(id: String, r: FormRow) -> FormRow:
	_rows[id] = r
	_box.add_child(r)
	return r


func _add_extra(id: String, c: Control) -> void:
	_rows[id] = c
	_box.add_child(c)


var _solar_note: Label = null
var _solar_add: Button = null
var _solar_edit: Button = null


## What the Roof solar block says. arrays: [{panel_count, watts, added, tilt, azimuth}]
## (TerrainLoader.get_solar_array_info), empty = none mapped on this roof.
func set_roof_solar(arrays: Array, placed: bool) -> void:
	if _solar_note == null:
		return
	if arrays.is_empty():
		_solar_note.text = ("No solar array is mapped on this roof." if placed
			else "Place the house in the world to see the solar array mapped on its roof.")
		_solar_add.disabled = true
		_solar_edit.disabled = true
		_solar_add.text = "Add to the system graph"
		return
	var n := 0
	var kw := 0.0
	var all_added := true
	for a: Dictionary in arrays:
		n += int(a.get("panel_count", 0))
		kw += float(a.get("capacity_kw", 0.0))
		if not bool(a.get("added", false)):
			all_added = false
	var a0: Dictionary = arrays[0]
	_solar_note.text = "%s, %.2f kW, lying on the roof at %d° facing %d°.%s" % [
		UiText.count(n, "panel"), kw, roundi(float(a0.get("tilt", 0.0))), roundi(float(a0.get("azimuth", 180.0))),
		" It is on the system graph." if all_added else ""]
	_solar_add.disabled = all_added
	_solar_add.text = "On the system graph" if all_added else "Add to the system graph"
	_solar_edit.disabled = false


var _chim_at: Array = []            ## the chimney's own place [x, z], empty = the hashed one


## One coordinate of the chimney's place (plan metres). Both at 0 = no place of its own.
func _chimney_spin(id: String, label: String, axis: int, tip: String) -> void:
	_add(id, FormRow.spin(label, -60.0, 60.0, 0.1, "m", func(v: float) -> void:
		if _syncing:
			return
		var at: Array = _chim_at.duplicate() if not _chim_at.is_empty() else [0.0, 0.0]
		at[axis] = v
		_chim_at = at
		var none := is_zero_approx(float(at[0])) and is_zero_approx(float(at[1]))
		_discrete("chimney_at", null if none else at), tip, id))


func _option(id: String, label: String, items: Array, cb: Callable, tip: String = "") -> FormRow:
	return _add(id, FormRow.option(label, items, func(v: Variant) -> void:
		if not _syncing:
			cb.call(v), tip, id))


func _check(id: String, label: String, text: String, tip: String, cb: Callable) -> FormRow:
	return _add(id, FormRow.check(label, text, func(on: bool) -> void:
		if not _syncing:
			cb.call(on), tip, id))


## A slider row. `key` writes that look key (a quiet gesture); `cb` overrides.
func _slider(id: String, label: String, lo: float, hi: float, start: float, step: float,
		unit: String, key: String, cb: Callable = Callable()) -> FormRow:
	var r := FormRow.slider(label, lo, hi, start, step, unit, func(v: float) -> void:
		if _syncing:
			return
		if cb.is_valid():
			cb.call(v)
		else:
			_set_quiet(key, v), "", id)
	var sl := r.control as HSlider
	sl.drag_started.connect(func() -> void:
		_dragging = true
		_last_ms = Time.get_ticks_msec()
		edit_begin.emit())
	sl.drag_ended.connect(func(_changed: bool) -> void: _dragging = false)
	return _add(id, r)


func _spin(id: String, label: String, lo: float, hi: float, start: float, key: String) -> FormRow:
	var r := FormRow.spin(label, lo, hi, 0.05, "m", func(v: float) -> void:
		if not _syncing:
			_set_quiet(key, v), "", id)
	(r.control as SpinBox).set_value_no_signal(start)
	return _add(id, r)


func _colour(id: String, label: String, key: String) -> FormRow:
	var picker := ColorPickerButton.new()
	picker.custom_minimum_size = Vector2(64, 24)
	picker.edit_alpha = false
	picker.color_changed.connect(func(c: Color) -> void:
		if not _syncing:
			_set_quiet(key, c))
	return _add(id, FormRow.make(label, picker, "", "", id))


# --- edits ----------------------------------------------------------------------

func _begin_now() -> void:
	_last_ms = Time.get_ticks_msec()
	edit_begin.emit()


## One undo step per gesture: a drag is one (drag_started), a typed or nudged
## value is one after QUIET_MS of quiet.
func _begin_quiet() -> void:
	var now := Time.get_ticks_msec()
	if not _dragging and now - _last_ms > QUIET_MS:
		edit_begin.emit()
	_last_ms = now


func _discrete(key: String, value: Variant) -> void:
	_begin_now()
	look_changed.emit(key, value)


func _set_quiet(key: String, value: Variant) -> void:
	_begin_quiet()
	look_changed.emit(key, value)


func _set_basement(key: String, v: Variant, discrete: bool = false) -> void:
	var bs: Dictionary = _basement.duplicate() if not _basement.is_empty() else BasementBuilder.defaults()
	bs[key] = v
	_basement = bs
	if discrete:
		_begin_now()
	else:
		_begin_quiet()
	look_changed.emit(BasementBuilder.KEY, bs.duplicate())


func _set_hillside(key: String, v: Variant, discrete: bool = false) -> void:
	var hs: Dictionary = _hillside.duplicate() if not _hillside.is_empty() else HouseSite.defaults()
	hs[key] = v
	_hillside = hs
	if discrete:
		_begin_now()
	else:
		_begin_quiet()
	look_changed.emit(HouseSite.KEY, hs.duplicate())


# --- condition (ruins) ------------------------------------------------------------

const CONDITION_ROWS := ["ruin_choice", "ruin_years", "ruin_verdancy", "ruin_fire", "ruin_flood",
	"ruin_quake", "ruin_wind", "ruin_note"]
const CONDITION_SLIDERS := {"ruin_years": "years", "ruin_verdancy": "verdancy", "ruin_fire": "fire",
	"ruin_flood": "flood_m", "ruin_quake": "quake", "ruin_wind": "wind"}

var _cond: Dictionary = {}
var _cond_note: Label = null


func _build_condition(box: VBoxContainer) -> void:
	box.add_child(SectionHeader.make("Condition", "", "left, overgrown, damaged"))
	var items: Array = [[RuinModel.HOUSE_SAME, "Same as the area"], [RuinModel.HOUSE_KEEP, "Keep as lived in"]]
	for id in RuinModel.preset_ids():
		if id != "lived_in":
			items.append([id, RuinModel.preset_label(id)])
	items.append([RuinModel.HOUSE_OWN, "Its own (the sliders)"])
	_option("ruin_choice", "Condition", items, func(v: Variant) -> void:
		_emit_condition(RuinModel.house_rec_for_choice(str(v), _cond)),
		"How long this house has stood empty and how far plants have taken it. Same as the area follows the world and painted regions; Keep as lived in keeps it as it is whatever the world does.")
	_cond_slider("ruin_years", "Empty for", 0.0, 300.0, 25.0, 1.0, "years")
	_cond_slider("ruin_verdancy", "Plants", 0.0, 1.0, 0.5, 0.05, "")
	_cond_slider("ruin_fire", "Fire", 0.0, 1.0, 0.0, 0.05, "")
	_cond_slider("ruin_flood", "Flood line", 0.0, RuinModel.FLOOD_MAX_M, 0.0, 0.1, "m")
	_cond_slider("ruin_quake", "Earthquake", 0.0, 1.0, 0.0, 0.05, "")
	_cond_slider("ruin_wind", "Storm wind", 0.0, 1.0, 0.0, 0.05, "")
	_cond_note = Label.new()
	_cond_note.name = "ruin_note"
	_cond_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_cond_note.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_cond_note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_add_extra("ruin_note", _cond_note)


func _cond_slider(id: String, label: String, lo: float, hi: float, start: float, step: float, unit: String) -> void:
	var key := str(CONDITION_SLIDERS[id])
	_add(id, FormRow.slider(label, lo, hi, start, step, unit, func(v: float) -> void:
		if not _syncing:
			_emit_condition(RuinModel.house_rec_with(_cond, key, v)), "", id))


func _emit_condition(rec: Dictionary) -> void:
	_cond = rec.duplicate(true)
	_show_condition()
	condition_changed.emit(rec.duplicate(true))


## Shows a house's own record (`rec`) and a line under it (`note`).
func sync_condition(rec: Dictionary, note: String) -> void:
	_cond = rec.duplicate(true)
	if _cond_note != null:
		_cond_note.text = note
	_show_condition()


## The record the Condition rows show now.
func condition() -> Dictionary:
	return _cond.duplicate(true)


func _show_condition() -> void:
	if _box == null:
		return
	_syncing = true
	_put("ruin_choice", RuinModel.house_choice(_cond))
	_put("ruin_years", float(_cond.get("years", 25.0)))
	_put("ruin_verdancy", float(_cond.get("verdancy", 0.5)))
	for id: String in ["ruin_fire", "ruin_flood", "ruin_quake", "ruin_wind"]:
		_put(id, float(_cond.get(str(CONDITION_SLIDERS[id]), 0.0)))
	_syncing = false
	_sync_condition_enabled()


## The years and plants rows mean nothing while the house follows the area or is kept.
func _sync_condition_enabled() -> void:
	var own := not bool(_cond.get("keep", false)) and not RuinModel.is_blank(_cond)
	for id: String in ["ruin_years", "ruin_verdancy"]:
		var r := _rows.get(id) as FormRow
		if r != null:
			r.modulate.a = 1.0 if own else 0.55


# --- people and swap --------------------------------------------------------------

func _structure_models() -> Array:
	var out: Array = []
	for m: Variant in ModelCatalog.models_in_category("structures"):
		out.append(m)
	for m: Variant in ModelCatalog.all_models():
		if str((m as Dictionary).get("path", "")).begins_with("user://"):
			out.append(m)
	return out


func _space_registry() -> SpaceRegistry:
	if _loader == null:
		return null
	var reg: Variant = _loader.get("npc_spaces")
	return reg as SpaceRegistry if reg is SpaceRegistry else null


func _space_target() -> Dictionary:
	var tag := ""
	if _loader != null and _osm_idx >= 0 and _loader.has_method("get_building_tag"):
		tag = str(_loader.call("get_building_tag", _osm_idx))
	return {"kind": "building", "building_tag": tag}


## True when the People rows can act: a street house on a map with a registry.
func people_usable() -> bool:
	return _kind == HouseLook.KIND_OSM and _osm_idx >= 0 and _space_registry() != null \
		and not str(_space_target().get("building_tag", "")).is_empty()


## Shows the building's tagged space in the People rows.
func refresh_people() -> void:
	var space := _rows.get("npc_space") as FormRow
	var cap := _rows.get("npc_capacity") as FormRow
	if space == null or cap == null:
		return
	var shown := HouseLook.rows_for(_kind, _planned)
	var usable := people_usable()
	space.visible = shown.has("npc_space") and usable
	cap.visible = false
	if not usable:
		return
	var rec := _space_registry().space_for_target(_space_target())
	_syncing = true
	space.set_value(str(rec.get("space_type", "")) if not rec.is_empty() else "")
	if not rec.is_empty():
		cap.set_value(float(int(rec.get("capacity", SpaceRegistry.DEFAULT_CAPACITY))))
		cap.visible = shown.has("npc_capacity")
	_syncing = false


func _on_space_type(space_type: String) -> void:
	var reg := _space_registry()
	if reg == null:
		return
	var cap_row := _rows.get("npc_capacity") as FormRow
	var cap := int((cap_row.control as SpinBox).value) if cap_row != null else SpaceRegistry.DEFAULT_CAPACITY
	reg.set_space_type(_space_target(), space_type, cap)
	if _loader.has_method("save_npc_spaces"):
		_loader.call("save_npc_spaces")
	refresh_people()


func _on_space_capacity(cap: int) -> void:
	var reg := _space_registry()
	if reg == null:
		return
	var target := _space_target()
	var rec := reg.space_for_target(target)
	if rec.is_empty():
		return
	reg.set_space_type(target, str(rec.get("space_type", "")), cap)
	if _loader.has_method("save_npc_spaces"):
		_loader.call("save_npc_spaces")


# --- sync -----------------------------------------------------------------------

## Shows `spec` in the controls (no signals). `record` is its building record.
func sync_from(spec: Dictionary, record: Dictionary) -> void:
	refresh_people()
	if _box == null:
		return
	_syncing = true
	var params := BuildingBuilder.resolve_building_params(record, spec, _world_pack)
	var roof: Dictionary = params["roof"]
	var colors: Dictionary = params["colors"]
	_put("street_style", str(params.get("street_style", BuildingStylePacks.DEFAULT_ID)))
	_put("roof_shape", str(spec.get("roof_shape", "")))
	_put("roof_pitch", float(roof.get("angle_deg", 28.0)))
	_put("roof_eave", float(params.get("overhang_m", 0.0)))
	_pick("roof_color", colors["roof"])
	_put("roof_material", str(spec.get("roof_material", "")))
	_put("ridge_across", str(spec.get("ridge_axis", "")) == "across")
	_put("skillion_flip", bool(spec.get("skillion_flip", false)))
	var flip := row("skillion_flip") as FormRow
	if flip != null:
		flip.set_enabled(str(roof.get("shape", "")) == "skillion")
	_put("chimney", "" if not spec.has("chimney") else ("yes" if bool(spec["chimney"]) else "no"))
	_put("chimney_material", str(spec.get("chimney_material", "")))
	var cat: Variant = spec.get("chimney_at")
	_chim_at = [float(cat[0]), float(cat[1])] if cat is Array and (cat as Array).size() >= 2 else []
	_put("chimney_x", float(_chim_at[0]) if not _chim_at.is_empty() else 0.0)
	_put("chimney_z", float(_chim_at[1]) if not _chim_at.is_empty() else 0.0)
	_put("chimney_w", float(spec.get("chimney_w_m", 0.0)))
	_put("trim", int(spec["trim"]) if spec.has("trim") else "")
	_pick("wall_color", colors["wall"])
	var wm := int(spec.get("wall_mode", BuildingBuilder.WALL_MODE_AUTO))
	_put("wall_mode", "" if wm < 0 else wm)
	_put("upper_wall_mode", int(spec["upper_wall_mode"]) if spec.has("upper_wall_mode") else "")
	_put("shutters", int(spec["shutters"]) if spec.has("shutters") else "")
	_refresh_facade_options()
	_put("facade_tex", str(spec.get("wall_texture", "")))
	_put("tile_w", float(spec.get("wall_tex_w_m", 4.0)))
	_put("tile_h", float(spec.get("wall_tex_h_m", 3.0)))
	_put("light_windows", bool(spec.get("light_windows", false)))
	_put("corner_trim", bool(spec.get("corner_trim", false)))
	_put("foundation", str(spec.get("foundation", "slab")))
	var bs := BasementBuilder.resolve(spec.get(BasementBuilder.KEY, {}))
	_basement = (spec[BasementBuilder.KEY] as Dictionary).duplicate() \
		if spec.get(BasementBuilder.KEY, null) is Dictionary else {}
	_put("basement_depth", float(bs["depth_m"]))
	_put("basement_entry", str(bs["entry"]))
	_put("basement_edge", clampi(int(bs["edge"]), 0, 3))
	var hs := HouseSite.resolve(spec.get(HouseSite.KEY, {}))
	_hillside = (spec[HouseSite.KEY] as Dictionary).duplicate() if spec.get(HouseSite.KEY, null) is Dictionary else {}
	_put("hillside_side", str(hs["uphill"]))
	_put("hillside_sink", float(hs["sink_m"]))
	_put("height", float(params["height_m"]))
	_put("raise", float(params["base_offset_m"]))
	_put("width", float(spec.get("width_m", 8.0)))
	_put("depth", float(spec.get("depth_m", 6.0)))
	_put("wing", str(spec.get("wing", "none")))
	_put("stories", clampf(roundf(float(spec.get("height_m", 2.8)) / BuildingBuilder.LEVELS_TO_METRES), 1.0, 3.0))
	if _pieces_lbl != null:
		var pcs: Variant = spec.get("roof_pieces", [])
		var np := 0
		if pcs is Array:
			for pc: Variant in pcs:       # a porch's roof follows its porch: not a wing
				if not (pc is Dictionary and str((pc as Dictionary).get("kind", "main")) == "porch"):
					np += 1
		_pieces_lbl.text = I18n.f("The roof has {n} pieces, one over each wing.", {"n": np}) if np > 1 \
			else (I18n.t("The roof has one piece.") if np == 1 else I18n.t("One ridge over the whole house."))
	var src := str(roof.get("source", "default"))
	var src_txt := "the map's tag" if src == "osm" else ("your override" if src == "user" else "default")
	if _prov != null:
		_prov.text = I18n.f("Roof: {shape} ({src})", {"shape": str(roof.get("shape", "flat")), "src": src_txt})
	_syncing = false


func _put(id: String, v: Variant) -> void:
	var r := _rows.get(id) as FormRow
	if r != null:
		r.set_value(v)


func _pick(id: String, c: Variant) -> void:
	var r := _rows.get(id) as FormRow
	if r != null and r.control is ColorPickerButton and c is Color:
		(r.control as ColorPickerButton).color = c


func _refresh_facade_options() -> void:
	var r := _rows.get("facade_tex") as FormRow
	if r == null:
		return
	_facade_files = PackedStringArray()
	if _loader != null and _loader.has_method("list_facade_textures"):
		_facade_files = _loader.call("list_facade_textures")
	var ob := r.control as OptionButton
	ob.clear()
	ob.add_item("None (procedural)")
	ob.set_item_metadata(0, "")
	for i in _facade_files.size():
		ob.add_item(_facade_files[i])
		ob.set_item_metadata(ob.item_count - 1, _facade_files[i])
