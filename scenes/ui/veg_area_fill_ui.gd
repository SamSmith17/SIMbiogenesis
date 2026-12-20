extends Control

## Per-area vegetation fill drawer (veg overhaul Phase 7). Opened by Interact /
## O on a crosshair-focused OSM vegetation area: pick a species, density and
## canopy height, and plant that outline. On the kit's `Drawer` (the pond
## settings' shape): a title line, three columns of FormRows across, the
## actions on the right, pinned above the timeline and sized to its rows.
##
## Phase A shipped only the highlight and a "open Tune look on the right
## species" stub — the player could point at a wood and change how ALL woods
## look, but not what grows in THAT one. This is the missing half.
##
## The fill is persisted per area (AutoVegetationEdits.fills, keyed by the
## area's centroid tag) and replayed by the generator on every later load, so a
## filled area is not a one-off edit that the next re-scatter wipes.

const DRAWER_NAME := "veg_area_fill"

var _loader: Node = null
var _area_idx: int = -1
var _syncing := false
## Species ids in dropdown order (BiomePalette's list, "auto" first).
var _species_ids: Array[String] = []

var _drawer: Drawer = null
var _status_lbl: Label
var _species_opt: OptionButton
var _density_slider: HSlider
var _height_spin: SpinBox
var _replace_chk: CheckBox
var _fill_btn: Button
var _clear_btn: Button
var _tune_btn: Button
## F-054 phase 2: the food-stand actions (mark what stands, or plant a catalog
## food species) on the same area. Catalog food ids, NOT the biome list above.
var _food_ids: Array[String] = []
var _food_opt: OptionButton
var _mark_btn: Button
var _plant_food_btn: Button
var _undo_plant_btn: Button
## Ground cover: lawn / wild meadow / hay (drawn as real grass) or a field crop.
var _cover_ids: Array[String] = []
var _cover_opt: OptionButton
var _graph_btn: Button


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()


func bind_loader(loader: Node) -> void:
	_loader = loader


func open_for_area(idx: int) -> void:
	_area_idx = idx
	if not _load_from_loader():
		return
	visible = true
	_drawer.open()


func close() -> void:
	if not visible:
		return
	visible = false
	_area_idx = -1
	_drawer.close()


func is_open() -> bool:
	return visible


func _build_ui() -> void:
	_drawer = Drawer.create("Fill area", DRAWER_NAME)
	add_child(_drawer)
	_drawer.closed.connect(close)

	# Plant ------------------------------------------------------------------
	var plant_col := Drawer.column(360.0)
	_drawer.body.add_child(plant_col)
	_cover_opt = OptionButton.new()
	_cover_opt.fit_to_longest_item = false
	_cover_opt.clip_text = true
	_cover_opt.item_selected.connect(_on_cover_picked)
	plant_col.add_child(FormRow.make("Ground", _cover_opt,
		"What covers the ground here: a mown lawn, a wild meadow, a hay meadow, or a field crop such as wheat",
		"", "fill_cover"))
	_species_opt = OptionButton.new()
	_species_opt.fit_to_longest_item = false
	_species_opt.clip_text = true
	_populate_species()
	plant_col.add_child(FormRow.make("Plant", _species_opt, "What grows in this outline", "", "fill_species"))
	var dens := FormRow.slider("Density", 0.2, 3.0, 1.0, 0.05, "×", Callable(),
		"Spacing against the species' own (1 = as the map would scatter it)", "fill_density")
	_density_slider = dens.control as HSlider
	plant_col.add_child(dens)
	_food_opt = OptionButton.new()
	_food_opt.fit_to_longest_item = false
	_food_opt.clip_text = true
	_populate_food_species()
	plant_col.add_child(FormRow.make("Food tree", _food_opt,
		"A catalog food species to plant here as seedlings (any climate; a warning only)", "", "fill_food_species"))

	# Size -------------------------------------------------------------------
	var size_col := Drawer.column(340.0)
	_drawer.body.add_child(size_col)
	var h_row := FormRow.spin("Canopy height", 0.0, 45.0, 0.5, "m", Callable(),
		"The trees' height; 0 takes the biome's own", "fill_height")
	_height_spin = h_row.control as SpinBox
	size_col.add_child(h_row)
	_replace_chk = CheckBox.new()
	_replace_chk.text = "Replace what's there"
	_replace_chk.button_pressed = true
	_replace_chk.tooltip_text = "Clear the area's existing trees before planting"
	size_col.add_child(FormRow.make("Existing", _replace_chk, "", "", "fill_replace"))
	var food_btns := HBoxContainer.new()
	food_btns.add_theme_constant_override("separation", 6)
	_mark_btn = _food_button("Mark as food stand", "Make the food trees standing here a food forest on the system graph",
		_on_mark_food, "fill_mark_food")
	food_btns.add_child(_mark_btn)
	_plant_food_btn = _food_button("Plant food trees", "Plant the chosen food species at orchard spacing; they bear after their bearing age",
		_on_plant_food, "fill_plant_food")
	food_btns.add_child(_plant_food_btn)
	_undo_plant_btn = _food_button("Undo plant", "Remove only the trees the last Plant put here",
		_on_undo_plant_food, "fill_undo_plant_food")
	food_btns.add_child(_undo_plant_btn)
	size_col.add_child(food_btns)

	# Status + the whole-species edit -------------------------------------------
	# A fixed width: an autowrapped label in a width-less column reports a
	# minimum HEIGHT for the narrowest wrap, and the drawer (sized to its
	# rows) then stood as tall as the screen at 720.
	var note_col := Drawer.column(300.0)
	_drawer.body.add_child(note_col)
	_status_lbl = Label.new()
	_status_lbl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_status_lbl.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_lbl.custom_minimum_size.x = 300.0
	note_col.add_child(_status_lbl)
	_tune_btn = Button.new()
	_tune_btn.text = "Tune look…"
	_tune_btn.tooltip_text = "Edit how this species looks everywhere on the map"
	_tune_btn.focus_mode = Control.FOCUS_NONE
	_tune_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	UITheme.style_button(_tune_btn)
	_tune_btn.pressed.connect(_on_tune)
	var note_btns := HBoxContainer.new()
	note_btns.add_theme_constant_override("separation", 6)
	note_col.add_child(note_btns)
	note_btns.add_child(_tune_btn)
	_graph_btn = _food_button("Add to graph", "Put this area on the system graph: grass gives clippings or hay as biomass, a field its crop",
		_on_add_to_graph, "fill_add_graph")
	note_btns.add_child(_graph_btn)

	_fill_btn = _drawer.add_action("Fill area", Drawer.PRIMARY, _on_fill, "Plant the outline with this")
	_clear_btn = _drawer.add_action("Clear area", Drawer.DESTRUCTIVE, _on_clear,
		"Remove every plant inside this outline")


## "auto" (whatever the biome would pick) first, then the shared species list —
## the same ids the OSM→species binding offers, so the two pickers can't drift.
func _populate_species() -> void:
	_species_ids.clear()
	_species_opt.clear()
	var ids := BiomePalette.override_options()
	var labels := BiomePalette.override_labels()
	for i in ids.size():
		var id := str(ids[i])
		var label := str(labels[i]) if i < labels.size() else id.capitalize()
		if id == "auto":
			label = "Auto (biome default)"
		_species_ids.append(id)
		_species_opt.add_item(label, i)


## Catalog food species (VegSpeciesRegistry), apart from the biome list above.
func _populate_food_species() -> void:
	_food_ids.clear()
	_food_opt.clear()
	for id in VegSpeciesRegistry.food_ids():
		_food_ids.append(id)
		_food_opt.add_item(VegSpeciesRegistry.label(id), _food_ids.size() - 1)


func _food_button(text: String, tip: String, handler: Callable, node_name: String) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(b)
	b.pressed.connect(handler)
	return b


func _selected_food() -> String:
	var at := _food_opt.get_selected_id()
	return _food_ids[at] if at >= 0 and at < _food_ids.size() else ""


func _refresh_food_buttons() -> void:
	_plant_food_btn.disabled = _food_ids.is_empty()
	_undo_plant_btn.disabled = _loader == null or not _loader.has_method("can_undo_food_stand_plant") \
		or not bool(_loader.call("can_undo_food_stand_plant", _area_idx))
	var farm := false
	if _loader != null and _loader.has_method("get_veg_area_info"):
		farm = str((_loader.call("get_veg_area_info", _area_idx) as Dictionary).get("kind", "")) == "farmland"
	# A crop field is FieldCrop's: it is never a food forest.
	_mark_btn.disabled = farm
	_plant_food_btn.disabled = _plant_food_btn.disabled or farm


func _load_from_loader() -> bool:
	if _loader == null or not _loader.has_method("get_veg_area_info"):
		return false
	var info: Dictionary = _loader.call("get_veg_area_info", _area_idx)
	if not bool(info.get("valid", false)):
		return false
	_syncing = true
	var area_m2 := float(info.get("area_m2", 0.0))
	_drawer.set_title(I18n.f("Fill {kind}", {"kind": str(info.get("kind_label", "area"))}), _area_text(area_m2))

	# Re-opening an already-filled area shows what it was filled WITH, so the
	# drawer reads as the area's state rather than a blank form.
	var existing: Dictionary = {}
	if _loader.has_method("area_fill_params"):
		existing = _loader.call("area_fill_params", _area_idx)
	var species := str(existing.get("species", _default_species_for(info)))
	var at := _species_ids.find(species)
	_species_opt.select(at if at >= 0 else 0)
	_density_slider.value = float(existing.get("density", 1.0))
	_height_spin.value = float(existing.get("height_m", 0.0))
	_replace_chk.button_pressed = bool(existing.get("replace", true))
	_status_lbl.text = "Filled already — Fill again to change it" if not existing.is_empty() \
		else "Plants inside the outline; saved with the map"
	_populate_cover()
	_syncing = false
	_refresh_food_buttons()
	return true


func _populate_cover() -> void:
	_cover_ids.clear()
	_cover_opt.clear()
	if _loader == null or not _loader.has_method("area_cover_choices"):
		return
	var now := str(_loader.call("area_cover", _area_idx))
	for c in (_loader.call("area_cover_choices") as Array):
		_cover_ids.append(str(c[0]))
		_cover_opt.add_item(I18n.t(str(c[1])), _cover_ids.size() - 1)
	var at := _cover_ids.find(now)
	_cover_opt.select(at if at >= 0 else 0)


func _on_cover_picked(at: int) -> void:
	if _syncing or _loader == null or not _loader.has_method("set_area_cover"):
		return
	if at < 0 or at >= _cover_ids.size():
		return
	var id := _cover_ids[at]
	if not bool(_loader.call("set_area_cover", _area_idx, id)):
		_status_lbl.text = I18n.t("That could not be set here")
		return
	match id:
		"":
			_status_lbl.text = I18n.t("Back to how the map has it")
		"lawn":
			_status_lbl.text = I18n.t("Lawn: mown every week or two while it grows. Tune look sets the height and how often")
		"meadow":
			_status_lbl.text = I18n.t("Wild meadow: tall grass and wildflowers, never cut")
		"hay":
			_status_lbl.text = I18n.t("Hay meadow: grows tall, cut for hay in summer")
		"fallow":
			_status_lbl.text = I18n.t("Fallow field: bare until a crop is chosen")
		_:
			_status_lbl.text = I18n.f("Field of {crop}: sown and harvested by the season", {"crop": _cover_opt.get_item_text(at)})
	_refresh_food_buttons()


func _on_add_to_graph() -> void:
	if _loader == null or not _loader.has_method("add_veg_area_plant_to_graph"):
		return
	if bool(_loader.call("add_veg_area_plant_to_graph", _area_idx)):
		_status_lbl.text = I18n.t("On the system graph now")
		_populate_cover_keep()
	else:
		_status_lbl.text = I18n.t("The system graph is not available")


func _populate_cover_keep() -> void:
	_syncing = true
	_populate_cover()
	_syncing = false


static func _area_text(area_m2: float) -> String:
	if area_m2 >= 10000.0:
		return I18n.f("{area_m2} ha", {"area_m2": "%.1f" % ((area_m2 / 10000.0))})
	return "%.0f m²" % area_m2


## Seed the picker from whatever the area already reads as, so "Fill" with no
## other change is a no-surprise re-plant of the same kind of vegetation.
func _default_species_for(info: Dictionary) -> String:
	match str(info.get("kind", "")):
		"scrub":
			return "shrub"
		"wetland":
			return "shrub"
		"park", "cemetery":
			return "mixed"
	return "auto"


func _on_fill() -> void:
	if _loader == null or _syncing or not _loader.has_method("apply_area_fill"):
		return
	var idx := _species_opt.get_selected_id()
	var species := str(_species_ids[idx]) if idx >= 0 and idx < _species_ids.size() else "auto"
	var res: Dictionary = _loader.call("apply_area_fill", _area_idx, {
		"species": species,
		"density": _density_slider.value,
		"height_m": _height_spin.value,
		"replace": _replace_chk.button_pressed,
	})
	var placed := int(res.get("placed", 0))
	if placed <= 0:
		# Almost always the instance budget, a slope veto or an exclusion zone
		# rather than a broken fill — say so instead of failing silently.
		_status_lbl.text = "Nothing placed — area may be excluded, too steep, or the tree budget is spent"
		return
	_status_lbl.text = I18n.f("Planted {placed} (cleared {removed})", {"placed": UiText.count(placed, "plant"), "removed": "%d" % (int(res.get("removed", 0)))})


func _on_clear() -> void:
	if _loader == null or not _loader.has_method("clear_area_fill"):
		return
	_loader.call("clear_area_fill", _area_idx, true)
	_status_lbl.text = "Cleared"


func _on_tune() -> void:
	if _loader == null or not _loader.has_method("open_veg_area_tune"):
		return
	var idx := _area_idx
	close()
	_loader.call("open_veg_area_tune", idx)


## Mark: the food trees standing in this outline (both layers) become the food
## forest node the OSM import makes. No food trees, no node.
func _on_mark_food() -> void:
	if _loader == null or _syncing or not _loader.has_method("mark_food_stand"):
		return
	var res: Dictionary = _loader.call("mark_food_stand", _area_idx)
	if bool(res.get("ok", false)):
		_status_lbl.text = I18n.f("Marked a food stand: {trees}, {kg} kg a year", {
			"trees": UiText.count(int(res.get("trees", 0)), "tree"),
			"kg": "%.0f" % float(res.get("kg", 0.0))})
	elif str(res.get("reason", "")) == "farmland":
		_status_lbl.text = I18n.t("A crop field is set up as a field crop, not a food stand")
	elif str(res.get("reason", "")) == "no_food_trees":
		_status_lbl.text = I18n.t("No food trees stand here to mark. Plant some first")
	else:
		_status_lbl.text = I18n.t("The system graph is not available")
	_refresh_food_buttons()


## Plant: seedlings of the chosen food species at orchard spacing, then the same
## node. A climate mismatch warns and plants anyway.
func _on_plant_food() -> void:
	if _loader == null or _syncing or not _loader.has_method("plant_food_stand"):
		return
	var species := _selected_food()
	if species.is_empty():
		return
	var res: Dictionary = _loader.call("plant_food_stand", _area_idx, species)
	if not bool(res.get("ok", false)) and int(res.get("planted", 0)) <= 0:
		match str(res.get("reason", "")):
			"farmland":
				_status_lbl.text = I18n.t("A crop field is set up as a field crop, not a food stand")
			"no_room":
				_status_lbl.text = I18n.t("No room to plant here: the outline is full or the tree budget is spent")
			_:
				_status_lbl.text = I18n.t("Nothing was planted")
		_refresh_food_buttons()
		return
	var msg := I18n.f("Planted {trees} of {species}: seedlings, no crop until they bear", {
		"trees": UiText.count(int(res.get("planted", 0)), "tree"),
		"species": VegSpeciesRegistry.label(species)})
	if not bool(res.get("climate_ok", true)):
		msg += " " + I18n.f("Warning: {species} is outside its usual climate here and may struggle", {
			"species": VegSpeciesRegistry.label(species)})
	_status_lbl.text = msg
	_refresh_food_buttons()


## Undo the last Plant here: only the trees that action added.
func _on_undo_plant_food() -> void:
	if _loader == null or _syncing or not _loader.has_method("undo_food_stand_plant"):
		return
	var res: Dictionary = _loader.call("undo_food_stand_plant", _area_idx)
	if bool(res.get("ok", false)):
		_status_lbl.text = I18n.f("Took out {trees} planted", {"trees": UiText.count(int(res.get("removed", 0)), "tree")})
	else:
		_status_lbl.text = I18n.t("There is no plant to undo here")
	_refresh_food_buttons()
