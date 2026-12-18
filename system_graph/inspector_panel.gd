extends Control
## Inspector panel for the right sidebar.
## Call inspect_item / inspect_connection when a canvas selection changes.
## All edits are routed through GraphModel so other views stay in sync.

# ---------------------------------------------------------------------------
# Palette - redirected to UITheme (single source of truth); local const
# names kept so existing call sites are unchanged.
# ---------------------------------------------------------------------------
const C_BG      := UITheme.C_BG
const C_PANEL   := UITheme.C_PANEL_RAISED
const C_BORDER  := UITheme.C_BORDER
const C_PRIMARY := UITheme.C_PRIMARY
const C_TEXT    := UITheme.C_TEXT
const C_TEXT_S  := UITheme.C_TEXT_S
const C_TEXT_M  := UITheme.C_TEXT_M
const C_AMBER   := UITheme.C_AMBER

const _HA_PUSHER         := preload("res://system_graph/ha_automation_pusher.gd")
const _AUTO_CARD_EDITOR  := preload("res://scenes/ui/automation_card_editor.gd")
const _CALIBRATOR_SCRIPT := preload("res://system_graph/load_calibrator.gd")
const _CAL_GRAPH_SCRIPT  := preload("res://system_graph/calibration_graph.gd")
const _EDU_CARDS_SCRIPT  := preload("res://system_graph/graph_education_cards.gd")
const _GRAPH_CANVAS_SCRIPT := preload("res://system_graph/graph_canvas.gd")

const _TOUCH_SCROLL_HANDLER := preload("res://system_graph/touch_scroll_handler.gd")
const _PpSheetPressSource := preload("res://power_system/sources/pp_sheet_press_source.gd")

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------
var _scroll: ScrollContainer = null
var _touch_scroll: TouchScrollHandler = null
var _model:         GraphModel = null
var _item_id:       String     = ""
var _is_connection: bool       = false
var _updating_form: bool       = false   # guard against emit→rebuild loops

var _title_lbl: Label          = null
var _form_vbox: VBoxContainer  = null
## Live PP beam-extruder readout labels (updated while the item stays selected).
var _pp_ext_rate_lbl: Label = null
var _pp_ext_stick_lbl: Label = null
var _pp_ext_cuts_lbl: Label = null

## Optional: parent graph calls set_toast_callback(Callable) for automation messages.
var _toast_cb: Callable = Callable()
## Automation ID for the load section currently shown (Push reads latest from model).
var _inspect_auto_id: String = ""
## HAEntityLinker node (optional - injected by SystemGraphView).
var _ha_linker: Node = null
var _compound_enter_cb: Callable = Callable()
var _compound_ungroup_cb: Callable = Callable()
var _compound_explode_cb: Callable = Callable()
var _compound_back_cb: Callable = Callable()
var _component_save_cb: Callable = Callable()
var _component_make_unique_cb: Callable = Callable()
## SystemGraphView.request_component_sync — called after any boundary-port
## edit (promote/demote/rename/face) on a COMPONENT INSTANCE. The view's
## generic sync hook only fires for edits made INSIDE an instance scope
## (_innermost_instance_for_scope("root") is ""), so a promotion made from
## root scope never reached capture and the next sibling edit's restamp
## silently erased the promoted port AND pruned its external wire.
var _component_sync_cb: Callable = Callable()
var _conduit_route_cb: Callable = Callable()
var _conduit_clear_cb: Callable = Callable()
var _conduit_style_cb: Callable = Callable()
var _placeholder_cb: Callable = Callable()
var _place_model_cb: Callable = Callable()
var _place_site_twin_cb: Callable = Callable()
var _set_hidden3d_cb: Callable = Callable()
var _is_hidden3d_cb: Callable = Callable()
var _hide_placeholder_twins_cb: Callable = Callable()
var _edit_ports_cb: Callable = Callable()
var _preview_refresh_cb: Callable = Callable()
var _controller_reset_cb: Callable = Callable()
var _siphon_lab_cb: Callable = Callable()
## SystemGraphView.set_hydro_turbine_off(item_id, off) — the "Running" box.
var _hydro_off_cb: Callable = Callable()
## Resyncs a processor's dangling/ghost I/O tank containers after a direct
## in-place port edit (add/remove/kind change) — SystemGraphView-injected.
var _ghost_sync_cb: Callable = Callable()
## "Save to Library" — pushes the current processor instance's config back to
## its library preset and propagates it to sibling instances on the canvas.
var _save_to_library_cb: Callable = Callable()

## Per-automation UI state. Key = automation id, value = true if the editor
## panel is expanded. Persists across inspector rebuilds for the same node.
var _auto_expanded: Dictionary = {}
## Collapsible Advanced subsections (HA twin, HA export, manual scene path...).
## Key = section id, value = expanded bool. Persists across rebuilds.
var _advanced_expanded: Dictionary = {}
## Monotonic counter used when minting fresh automation ids for new rules.
var _auto_id_counter: int = 0
## FileDialog for attaching a user GLB to the selected graph node.
var _glb_file_dialog: FileDialog = null
## FileDialog + staged parse for a Cartesian-machine G-code/STL job upload.
var _machine_file_dialog: FileDialog = null
var _sig_csv_dialog: FileDialog = null
var _sig_csv_item_id: String = ""
var _pending_job_parse: Dictionary = {}
var _pending_job_item_id: String = ""

## Single shared LoadCalibrator instance.  Live progress is reported through
## these widget refs so the panel doesn't need to be rebuilt every tick.
var _calibrator: Node = null
var _cal_status_lbl: Label = null
var _cal_remaining_lbl: Label = null
var _cal_live_lbl: Label = null
var _cal_avg_lbl: Label = null
var _cal_peak_lbl: Label = null
var _cal_btn: Button = null
var _cal_graph: Control = null   # CalibrationGraph instance


# ---------------------------------------------------------------------------
# Lifecycle
# ---------------------------------------------------------------------------

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	set_process_input(true)
	_build_shell()
	_touch_scroll = _TOUCH_SCROLL_HANDLER.new()
	_touch_scroll.bind(_scroll, self)


func _input(event: InputEvent) -> void:
	if not visible or _touch_scroll == null:
		return
	if _touch_scroll.handle(event):
		get_viewport().set_input_as_handled()


func _build_shell() -> void:
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 0)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	# ---- Title strip ----
	var hdr_pc := PanelContainer.new()
	var hdr_sb := StyleBoxFlat.new()
	hdr_sb.bg_color              = C_PANEL
	hdr_sb.set_border_width(SIDE_BOTTOM, 1)
	hdr_sb.border_color          = C_BORDER
	hdr_sb.content_margin_left   = 12.0
	hdr_sb.content_margin_right  = 12.0
	hdr_sb.content_margin_top    = 10.0
	hdr_sb.content_margin_bottom = 10.0
	hdr_pc.add_theme_stylebox_override("panel", hdr_sb)
	root.add_child(hdr_pc)

	_title_lbl = Label.new()
	_title_lbl.text = "Nothing selected"
	_title_lbl.add_theme_color_override("font_color", C_TEXT_M)
	_title_lbl.add_theme_font_size_override("font_size", 12)
	_title_lbl.clip_text = true
	hdr_pc.add_child(_title_lbl)

	# ---- Scrollable form ----
	var scroll := ScrollContainer.new()
	_scroll = scroll
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical    = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)

	_form_vbox = VBoxContainer.new()
	_form_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form_vbox.size_flags_vertical   = Control.SIZE_SHRINK_BEGIN
	_form_vbox.add_theme_constant_override("separation", 0)
	scroll.add_child(_form_vbox)
	# Nothing in the form may be wider than the sidebar: with horizontal
	# scrolling off, ONE row whose minimum width overflows stretches the whole
	# form, and every value column was cut off at the right edge.
	_form_vbox.child_entered_tree.connect(func(_n: Node) -> void: _queue_tame_widths())


var _tame_queued := false


func _queue_tame_widths() -> void:
	if _tame_queued:
		return
	_tame_queued = true
	call_deferred("_tame_form_widths")


## Makes every text-bearing control in the form shrinkable: a label in a row
## ellipsizes (its full text in the tooltip), a free-standing label wraps,
## option buttons stop sizing to their longest item, buttons clip. Idempotent.
func _tame_form_widths() -> void:
	_tame_queued = false
	if _form_vbox == null:
		return
	for n in _form_vbox.find_children("*", "Control", true, false):
		if n is Label:
			var l := n as Label
			if l.autowrap_mode != TextServer.AUTOWRAP_OFF or l.has_meta("tamed"):
				continue
			l.set_meta("tamed", true)
			if l.get_parent() is HBoxContainer:
				l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				if l.tooltip_text.is_empty():
					# Read at hover time, so a live value never shows stale text.
					l.mouse_filter = Control.MOUSE_FILTER_PASS
					l.mouse_entered.connect(func() -> void: l.tooltip_text = l.text)
			else:
				l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		elif n is OptionButton:
			var o := n as OptionButton
			o.fit_to_longest_item = false
			o.clip_text = true
			o.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		elif n is Button:
			var b := n as Button
			if not b.clip_text and b.autowrap_mode == TextServer.AUTOWRAP_OFF:
				b.clip_text = true
				b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				if b.tooltip_text.is_empty():
					b.tooltip_text = b.text


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

func inspect_item(item: Dictionary, mdl: GraphModel) -> void:
	_model        = mdl
	_item_id      = item.get("id", "")
	_is_connection = false
	_rebuild_for_item(item)


func inspect_connection(conn: Dictionary, mdl: GraphModel) -> void:
	_model        = mdl
	_item_id      = conn.get("id", "")
	_is_connection = true
	_rebuild_for_connection(conn)


func clear_selection() -> void:
	_model        = null
	_item_id      = ""
	_is_connection = false
	_clear_form()
	_title_lbl.text = "Nothing selected"
	_title_lbl.add_theme_color_override("font_color", C_TEXT_M)


func set_toast_callback(cb: Callable) -> void:
	_toast_cb = cb


func set_ha_linker(linker: Node) -> void:
	_ha_linker = linker


func set_compound_callbacks(enter_cb: Callable, ungroup_cb: Callable,
		back_cb: Callable = Callable(), explode_cb: Callable = Callable()) -> void:
	_compound_enter_cb = enter_cb
	_compound_ungroup_cb = ungroup_cb
	_compound_back_cb = back_cb
	_compound_explode_cb = explode_cb


func set_component_callbacks(save_cb: Callable, make_unique_cb: Callable) -> void:
	_component_save_cb = save_cb
	_component_make_unique_cb = make_unique_cb


func set_component_sync_callback(cb: Callable) -> void:
	_component_sync_cb = cb


## After a boundary-port edit on `compound_id`: when the compound is a
## component INSTANCE, queue capture+restamp so the edit lands in its
## definition and survives sibling restamps (see _component_sync_cb's note).
func _notify_boundary_edit(compound_id: String) -> void:
	if _model == null or not _component_sync_cb.is_valid():
		return
	var it := _model.get_item(compound_id)
	if not it.is_empty() and GraphComponentDefs.is_instance(it):
		_component_sync_cb.call(compound_id)


func set_conduit_callbacks(route_cb: Callable, clear_cb: Callable,
		style_cb: Callable = Callable()) -> void:
	_conduit_route_cb = route_cb
	_conduit_clear_cb = clear_cb
	_conduit_style_cb = style_cb


func set_placeholder_callback(cb: Callable) -> void:
	_placeholder_cb = cb


func set_place_model_callback(cb: Callable) -> void:
	_place_model_cb = cb


func set_siphon_lab_callback(cb: Callable) -> void:
	_siphon_lab_cb = cb


func set_hydro_off_callback(cb: Callable) -> void:
	_hydro_off_cb = cb


func set_place_site_twin_callback(cb: Callable) -> void:
	_place_site_twin_cb = cb


## cb(item_id: String, hidden: bool) -> void ; is_cb(item_id) -> bool ;
## bulk_cb(hidden: bool) -> void — hide/show a node's 3D twin + a bulk placeholder hide.
func set_hide_3d_callbacks(set_cb: Callable, is_cb: Callable, bulk_cb: Callable) -> void:
	_set_hidden3d_cb = set_cb
	_is_hidden3d_cb = is_cb
	_hide_placeholder_twins_cb = bulk_cb


func set_edit_ports_callback(cb: Callable) -> void:
	_edit_ports_cb = cb


func set_preview_refresh_callback(cb: Callable) -> void:
	_preview_refresh_cb = cb


func set_controller_reset_callback(cb: Callable) -> void:
	_controller_reset_cb = cb


func set_ghost_sync_callback(cb: Callable) -> void:
	_ghost_sync_cb = cb


func set_save_to_library_callback(cb: Callable) -> void:
	_save_to_library_cb = cb


# ---------------------------------------------------------------------------
# Form building
# ---------------------------------------------------------------------------

func _rebuild_for_item(item: Dictionary) -> void:
	_updating_form = true
	_clear_form()

	var itype: String = item.get("type", "")
	var specs: Dictionary = item.get("specs", {})
	var iname: String = specs.get("name", itype.capitalize())

	_title_lbl.text = "%s  %s" % [_type_icon(itype), iname]
	_title_lbl.add_theme_color_override("font_color", C_TEXT)
	_append_education_card(item)
	# A gap node's brief is the point of it: first, above its ports.
	if itype == "processor" and DesignGap.is_gap(specs):
		_build_gap_section(item, specs)
	_build_design_button(item)

	match itype:
		"panel":
			_section("Specs")
			_text_field("Name",              specs.get("name", ""),    "specs/name")
			_num_field("Peak Power (W)",     specs.get("wmp",  0.0),   "specs/wmp",  0, 5000,  1.0)
			_num_field("V open-circuit",     specs.get("voc",  0.0),   "specs/voc",  0,  600,  0.1)
			_num_field("V at MPP",           specs.get("vmp",  0.0),   "specs/vmp",  0,  600,  0.1)
			_num_field("I short-circuit (A)",specs.get("isc",  0.0),   "specs/isc",  0,   50,  0.01)
			_num_field("I at MPP (A)",       specs.get("imp",  0.0),   "specs/imp",  0,   50,  0.01)
			_section("Sunlight")
			_readonly_field("Sunlight factor", "%.0f%%" % (float(specs.get("sunlight_factor", 1.0)) * 100.0))
			_readonly_field("Live output", "%.0f W" % (float(specs.get("current_output_kw", 0.0)) * 1000.0))
			_hint_label("Sunlight factor is 3D site shade (1.0 = unshaded). Place the panel on the Site Plan to enable per-node shading.")
			_section("Cost")
			_num_field("Unit Cost ($)",      specs.get("cost", 0.0),   "specs/cost", 0, 99999, 1.0)

		"plant":
			_section("Site / Area")
			_text_field("Name",              specs.get("name", ""),              "specs/name")
			if GraphSiteLayout.has_site_coords(item):
				_num_field("Site X (m east)", float(item.get("site_x_m", 0.0)), "site_x_m", -2000, 2000, 0.1)
				_num_field("Site Z (m south)", float(item.get("site_z_m", 0.0)), "site_z_m", -2000, 2000, 0.1)
			_num_field("Area (m²)",          specs.get("area_m2", 10.0),         "specs/area_m2", 0.5, 100000.0, 0.5)
			_num_field("Map icon scale", float(specs.get("map_display_scale", 1.0)),
					"specs/map_display_scale", 0.5, 8.0, 0.1)
			var plant_soi_row := _row_container()
			var plant_soi_h: HBoxContainer = plant_soi_row.get_child(0) as HBoxContainer
			plant_soi_h.add_child(_key_label("Use SoI area"))
			var plant_soi_cb := CheckBox.new()
			plant_soi_cb.button_pressed = bool(specs.get("use_soi_area", false))
			plant_soi_cb.focus_mode = Control.FOCUS_NONE
			plant_soi_cb.toggled.connect(func(on: bool) -> void: _commit_field("specs/use_soi_area", on))
			plant_soi_h.add_child(plant_soi_cb)
			_form_vbox.add_child(plant_soi_row)
			if not str(specs.get("osm_tag", "")).is_empty():
				_readonly_field("OSM tag", str(specs.get("osm_tag", "")))
			_section("Light-use efficiency")
			_num_field("LUE (g/MJ PAR)",     specs.get("lue_g_per_mj", 2.0),     "specs/lue_g_per_mj", 0.1, 5.0, 0.05)
			_num_field("Water (L/kg DM)",    specs.get("water_l_per_kg", 50.0),  "specs/water_l_per_kg", 1.0, 2000.0, 1.0)
			_num_field("Nutrients (kg/kg)",  specs.get("nutrient_kg_per_kg", 0.02), "specs/nutrient_kg_per_kg", 0.0, 1.0, 0.001)
			_section("Live")
			_readonly_field("PAR", "%.0f W/m²" % float(specs.get("par_wm2", 0.0)))
			_readonly_field("Sunlight factor", "%.0f%%" % (float(specs.get("sunlight_factor", 1.0)) * 100.0))
			_readonly_field("Biomass rate", str(specs.get("display_value", "—")))
			_readonly_field("Water draw", "%.2f L/h" % float(specs.get("water_lph", 0.0)))
			# F-053 slice 2: what the crop asks of the solution, and whether a
			# tracked store is short of one element (read-only).
			_readonly_field("Crop's N:P:K", _npk_text(NutrientMix.share(NutrientMix.demand_of(specs))))
			if not specs.has("limiting_nutrient"):
				_readonly_field("Limiting nutrient", I18n.t("none (store not tracked)"))
			elif str(specs["limiting_nutrient"]).is_empty():
				_readonly_field("Limiting nutrient", I18n.t("none: the solution matches the crop"))
			else:
				_readonly_field("Limiting nutrient", I18n.f("{el}-limited", {"el": str(specs["limiting_nutrient"])}))
			_hint_label("Sunlight factor is 3D site shade (1.0 = unshaded). Water is required; nutrients only limit growth when wired.")
			_hint_label("A bed on a store that tracks what is in it (Nutrient Solution Tank) grows by its scarcest element. A bed on an untracked store (compost tea and the like) is unchanged: it is never limited this way.")
			_section("Cost")
			_num_field("Unit Cost ($)",      specs.get("cost", 0.0),             "specs/cost", 0, 99999, 1.0)

		"wind":
			if specs.get("power_curve_w", null) is Array and not (specs.get("power_curve_w") as Array).is_empty():
				_section("Designed")
				_readonly_field("Generator", str(specs.get("generator", "—")))
				_readonly_field("Year's energy", I18n.f("{aep_kwh} kWh at a {site_mean_wind_ms} m/s mean", {"aep_kwh": "%.1f" % (float(specs.get("aep_kwh", 0.0))), "site_mean_wind_ms": "%.1f" % (float(specs.get("site_mean_wind_ms", 0.0)))}))
				_readonly_field("Charges from", "%.1f m/s" % float(specs.get("cut_in_ms", 0.0)))
				_hint_label("Its output follows the designed power curve; the rated / Cp fields below are the design's summary.")
			_section("Turbine")
			_text_field("Name",               specs.get("name", ""),              "specs/name")
			_text_field("Kind (hawt/vawt)",   specs.get("kind", "hawt"),          "specs/kind")
			_num_field("Rated Power (W)",     specs.get("rated_w", 1000.0),       "specs/rated_w",          50, 50000, 10.0)
			_num_field("Rotor Diameter (m)",  specs.get("rotor_diameter_m", 2.1), "specs/rotor_diameter_m", 0.5,   20, 0.05)
			_num_field("Peak Cp (≤0.593)",    specs.get("cp_peak", 0.42),         "specs/cp_peak",          0.05, 0.593, 0.005)
			_num_field("Generator Eff.",      specs.get("generator_efficiency", 0.90), "specs/generator_efficiency", 0.5, 1.0, 0.01)
			_section("Wind Speeds (m/s)")
			_num_field("Cut-in",              specs.get("cut_in_ms", 3.0),        "specs/cut_in_ms",        1.0,  6.0, 0.1)
			_num_field("Rated",               specs.get("rated_ms", 11.0),        "specs/rated_ms",         6.0, 20.0, 0.1)
			_num_field("Cut-out",             specs.get("cut_out_ms", 20.0),      "specs/cut_out_ms",      12.0, 40.0, 0.5)
			_section("Site / Placement")
			_num_field("Hub Height (m)",      specs.get("hub_height_m", 10.0),    "specs/hub_height_m",     2.0, 60.0, 0.5)
			_num_field("Mean Wind (m/s)",     specs.get("site_mean_wind_ms", 6.0),"specs/site_mean_wind_ms", 0.0, 15.0, 0.1)
			_num_field("Roughness z0 (m)",    specs.get("surface_roughness_m", 0.03), "specs/surface_roughness_m", 0.0001, 1.0, 0.001)
			_num_field("Altitude (m)",        specs.get("site_altitude_m", 0.0),  "specs/site_altitude_m",  0.0, 4000.0, 10.0)
			_section("Cost")
			_num_field("Unit Cost ($)",       specs.get("cost", 0.0),             "specs/cost", 0, 99999, 1.0)

		# NOTE: the legacy `type=="hydro"` estimator case is gone — GraphModel
		# migrates those items to `processor` / role "siphon_hydro" on load
		# (Phase B of the Hydro Lab overhaul), which lands in
		# _build_siphon_hydro_section via the processor branch below.

		"battery", "smartbattery":
			if specs.has("max_charge_a"):
				_section("Designed (Battery Lab)")
				_readonly_field("BMS limits", I18n.f("{max_charge_a} A charge · {max_discharge_a} A discharge", {"max_charge_a": "%.0f" % (float(specs.get("max_charge_a", 0.0))), "max_discharge_a": "%.0f" % (float(specs.get("max_discharge_a", 0.0)))}))
				_readonly_field("Charges above", "%.0f °C" % float(specs.get("charge_temp_min_c", 0.0)))
				if specs.has("bank_series"):
					_readonly_field("Bank", I18n.f("{bank_series} in series × {bank_parallel} in parallel", {"bank_series": "%d" % (int(specs.get("bank_series", 1))), "bank_parallel": "%d" % (int(specs.get("bank_parallel", 1)))}))
			_section("Specs")
			_text_field("Name",              specs.get("name", ""),      "specs/name")
			_num_field("Nominal Voltage (V)",specs.get("voltage", 12.0), "specs/voltage",  0, 1000, 0.1)
			_num_field("Capacity (Ah)",      specs.get("ah", 100.0),     "specs/ah",       0, 10000, 1.0)
			_num_field("Energy (kWh)",       specs.get("kwh", 1.2),      "specs/kwh",      0,  1000, 0.01)
			_num_field("State of Charge",    specs.get("soc", 0.8),      "specs/soc",      0,     1, 0.01)
			_section("Cost")
			_num_field("Unit Cost ($)",      specs.get("cost", 0.0),     "specs/cost", 0, 99999, 1.0)
			_section("Battery Protection")
			_num_field("Shut off below (%)", specs.get("soc_shutdown_pct", 10.0), "specs/soc_shutdown_pct", 1.0, 99.0, 1.0)
			_num_field("Resume above (%)",   specs.get("soc_resume_pct",   20.0), "specs/soc_resume_pct",   1.0, 99.0, 1.0)
			_num_field("Alert Threshold (%)", specs.get("alert_threshold_pct", 95.0), "specs/alert_threshold_pct", 0.0, 100.0, 1.0)
			_build_battery_cells_section(item)

		"controller":
			if specs.get("controller_spec") is Dictionary:
				_section("Designed (Controller Lab)")
				var cspec: Dictionary = specs["controller_spec"]
				_readonly_field("Unit", str(cspec.get("name", "")))
				var extra: Array = (item.get("handles", []) as Array).filter(func(h): return not str((h as Dictionary).get("id", "")) in ["pvPositive", "pvNegative", "batteryPositive", "batteryNegative", "acOutput", "acOutputLeft", "acOutputTop", "acOutputBottom"])
				if not extra.is_empty():
					_readonly_field("Extra terminals", ", ".join(extra.map(func(h): return GraphPortLabels.port_name(str((h as Dictionary)["id"])))))
			_section("Specs")
			_text_field("Name",              specs.get("name", ""),             "specs/name")
			_num_field("Max PV Voltage (V)", specs.get("max_voc", 150.0),       "specs/max_voc",         0, 1000,  1.0)
			_num_field("Charge Current (A)", specs.get("max_charge_amps", 30.0),"specs/max_charge_amps", 0,  500,  1.0)
			_num_field("Max PV Power (W)",   specs.get("max_pv_watts", 2400.0), "specs/max_pv_watts",    0, 50000, 10.0)
			if specs.has("mppt_min_v") or specs.has("mppt_max_v"):
				_num_field("MPPT window min (V)", specs.get("mppt_min_v", 0.0), "specs/mppt_min_v", 0, 1000, 1.0)
				_num_field("MPPT window max (V)", specs.get("mppt_max_v", 0.0), "specs/mppt_max_v", 0, 1000, 1.0)
				_num_field("Start-up voltage (V)", specs.get("startup_v", 0.0), "specs/startup_v", 0, 1000, 1.0)
			_build_pv_window_section(item)
			if bool(specs.get("destroyed", false)):
				_section("Fault")
				_readonly_field("Status", I18n.f("DESTROYED - {destroyed_reason}", {"destroyed_reason": str(specs.get("destroyed_reason", "Over-voltage"))}))
				var reset_btn := Button.new()
				reset_btn.text = "Reset Controller"
				reset_btn.add_theme_color_override("font_color", Color(0.4, 0.95, 0.55))
				var cid := str(item.get("id", ""))
				reset_btn.pressed.connect(func() -> void:
					if _controller_reset_cb.is_valid():
						_controller_reset_cb.call(cid)
				)
				_form_vbox.add_child(reset_btn)
			_section("Cost")
			_num_field("Unit Cost ($)",      specs.get("cost", 0.0),            "specs/cost", 0, 99999, 1.0)
			_build_load_output_section(item, specs)
			_section("Overload Protection")
			_num_field("Shutdown above (W)", specs.get("overload_watts",       3500.0), "specs/overload_watts",       100.0, 20000.0, 100.0)
			_num_field("Duration (s)",       specs.get("overload_duration_s",    10.0), "specs/overload_duration_s",    1.0,   300.0,   1.0)
			_num_field("Lockout (s)",        specs.get("overload_lockout_s",     30.0), "specs/overload_lockout_s",     1.0,  3600.0,   1.0)

		"appliance", "acload":
			_section("Specs")
			_text_field("Name",          specs.get("name", ""),       "specs/name")
			_num_field("Max Power (W)",  specs.get("max_watts", 100.0),"specs/max_watts",  0, 100000, 1.0)
			_num_field("Avg Power (W)",  specs.get("avg_watts", 50.0), "specs/avg_watts",  0, 100000, 1.0)
			_build_dc_power_section(item, specs)

		"processor":
			_section("Specs")
			_text_field("Name",              specs.get("name", ""),         "specs/name")
			var specific := _specific_energy_line(specs)
			if not specific.is_empty():
				_readonly_field("Specific energy", specific)
			if str(specs.get("role", "")) == "habitat":
				_num_field("Occupants", specs.get("occupants", 1.0), "specs/occupants", 1, 64, 1.0)
				var starved: Array = specs.get("starved_kinds", []) as Array
				if starved.is_empty():
					_readonly_field("Demand status", "OK - all inputs supplied")
				else:
					var parts: PackedStringArray = PackedStringArray()
					for sk: Variant in starved:
						parts.append(ResourceKinds.display_name(str(sk)))
					_readonly_field("Demand status", "STARVED: %s" % ", ".join(parts))
				_build_population_section(specs)
			elif str(specs.get("role", "")) == "csp_concentrator":
				_build_csp_concentrator_section(specs)
			elif str(specs.get("role", "")) == "heliostat":
				_build_heliostat_section(specs)
			elif str(specs.get("role", "")) == "siphon_hydro":
				_build_siphon_hydro_section(specs)
			elif str(specs.get("role", "")) == "biodigester":
				_build_biodigester_section(specs)
			elif str(specs.get("role", "")) == "pp_beam_extruder":
				_build_pp_beam_extruder_section(specs)
			elif str(specs.get("role", "")) == "pp_sheet_press":
				_build_pp_sheet_press_section(specs)
			elif str(specs.get("role", "")) == "cartesian_machine":
				_build_cartesian_machine_section(item, specs)
			elif str(specs.get("role", "")) == FlowCtl.ROLE:
				_build_flowctl_section(specs)
			else:
				_build_processor_energy_picker(specs)
				_num_field("Power Draw (W)",     specs.get("watts", 0.0),       "specs/watts",       0, 100000, 10.0)
				_num_field("Efficiency",         specs.get("efficiency", 1.0),  "specs/efficiency",  0.0, 1.0, 0.01)
				_num_field("Energy (Wh/unit)",   specs.get("energy_wh_per_unit", 0.0), "specs/energy_wh_per_unit", 0, 100000, 1.0)
				var daily_note := str(specs.get("daily_note", ""))
				if not daily_note.is_empty():
					_readonly_field("Daily design", daily_note)
			var _role := str(specs.get("role", ""))
			if _role != "cartesian_machine" and _role != "pp_sheet_press" \
					and _role != "siphon_hydro" and _role != FlowCtl.ROLE:
				_build_process_recipe_section(specs)
			elif _role == "pp_sheet_press":
				pass  # recipe picker lives in _build_pp_sheet_press_section
			if EnduranceGrade.is_well(item):
				_build_well_section(specs)
			_section("Cost")
			_num_field("Unit Cost ($)",      specs.get("cost", 0.0),        "specs/cost", 0, 99999, 1.0)
			_build_save_to_library_button(item)

		"resource":
			_section("Specs")
			_text_field("Name",         specs.get("name", ""),      "specs/name")
			_build_resource_kind_picker(specs)
			if ResourceKinds.normalize_kind(str(specs.get("resource_kind",
					specs.get("kind", "")))) == "packaged_food":
				var shop_btn := Button.new()
				shop_btn.text = "Shopping list…"
				shop_btn.tooltip_text = "Plan and order real products into this store — cost, calories and the packaging waste they will leave"
				shop_btn.pressed.connect(func() -> void:
					var gv := _find_owner_graph_view()
					if gv != null and gv.has_method("open_food_shopping"):
						gv.call("open_food_shopping", _item_id))
				_form_vbox.add_child(shop_btn)
			if ResourceFlowEngine.is_stream_intake(item):
				_build_stream_intake_section(item, specs)
			var unlimited := bool(specs.get("unlimited_capacity", false))
			var unlim_row := _row_container()
			var unlim_h: HBoxContainer = unlim_row.get_child(0) as HBoxContainer
			unlim_h.add_child(_key_label("No capacity limit"))
			var unlim_cb := CheckBox.new()
			unlim_cb.button_pressed = unlimited
			unlim_cb.focus_mode = Control.FOCUS_NONE
			unlim_cb.tooltip_text = "Conceptual ∞ tank — never fills up. Prefer “Allow deficit” when you want to see stock change."
			unlim_cb.toggled.connect(func(on: bool) -> void:
				_commit_field("specs/unlimited_capacity", on)
				# Anchor at empty so absolute stock (level × 1e12) stays readable.
				if on and absf(float(specs.get("level", 0.0)) - 0.5) < 0.001:
					_commit_field("specs/level", 0.0)
				_rebuild_current_item()
			)
			unlim_h.add_child(unlim_cb)
			_form_vbox.add_child(unlim_row)

			var allow_neg := bool(specs.get("allow_negative", false))
			var neg_row := _row_container()
			var neg_h: HBoxContainer = neg_row.get_child(0) as HBoxContainer
			neg_h.add_child(_key_label("Allow deficit"))
			var neg_cb := CheckBox.new()
			neg_cb.button_pressed = allow_neg
			neg_cb.focus_mode = Control.FOCUS_NONE
			neg_cb.tooltip_text = "Stock may go negative when downstream pulls. Never blocks consumers or producers — useful for sizing real capacity while watching flow."
			neg_cb.toggled.connect(func(on: bool) -> void:
				_commit_field("specs/allow_negative", on)
				_rebuild_current_item()
			)
			neg_h.add_child(neg_cb)
			_form_vbox.add_child(neg_row)

			if unlimited and not allow_neg:
				_readonly_field("Capacity", "∞ (conceptual)")
			else:
				_num_field("Capacity", specs.get("capacity_qty", 100.0), "specs/capacity_qty", 0.001, 1e9, 1.0)
			_text_field("Capacity Unit", specs.get("capacity_unit", "L"), "specs/capacity_unit")
			if bool(specs.get("pond_storage", false)):
				_build_pond_twin_mode_section(specs)
			var stock := ResourceKinds.tank_stock_qty(specs)
			var stock_lbl := ResourceKinds.format_tank_stock(specs)
			if allow_neg and stock < 0.0:
				_readonly_field("Stock (sim)", I18n.f("{stock}  ⚠ deficit", {"stock": stock_lbl}))
			elif unlimited:
				_readonly_field("Stock (sim)", I18n.f("{stock}  (∞ cap)", {"stock": stock_lbl}))
			else:
				_readonly_field("Stock (sim)", stock_lbl)
			if not unlimited and not allow_neg:
				_readonly_field("Fill Level (sim)", "%.1f%%" % (clampf(float(specs.get("level", 0.0)), 0.0, 1.0) * 100.0))
			_num_field("Alert Threshold (%)", specs.get("alert_threshold_pct", 95.0), "specs/alert_threshold_pct", 0.0, 100.0, 1.0)
			var scale_row := _row_container()
			var scale_h: HBoxContainer = scale_row.get_child(0) as HBoxContainer
			scale_h.add_child(_key_label("Scale with fill"))
			var scale_cb := CheckBox.new()
			scale_cb.button_pressed = bool(specs.get("scale_with_fill", true))
			scale_cb.focus_mode = Control.FOCUS_NONE
			scale_cb.toggled.connect(func(on: bool) -> void: _commit_field("specs/scale_with_fill", on))
			scale_h.add_child(scale_cb)
			_form_vbox.add_child(scale_row)
			var jit_row := _row_container()
			var jit_h: HBoxContainer = jit_row.get_child(0) as HBoxContainer
			jit_h.add_child(_key_label("Just-in-time outflow"))
			var jit_cb := CheckBox.new()
			jit_cb.button_pressed = bool(specs.get("jit_outflow", false))
			jit_cb.focus_mode = Control.FOCUS_NONE
			jit_cb.tooltip_text = "Fill connected downstream containers without overfilling; stop when they are full."
			jit_cb.toggled.connect(func(on: bool) -> void: _commit_field("specs/jit_outflow", on))
			jit_h.add_child(jit_cb)
			_form_vbox.add_child(jit_row)
			_section("Cost")
			_num_field("Unit Cost ($)", specs.get("cost", 0.0),     "specs/cost", 0, 99999, 1.0)

		"catchment":
			_section("Site / Area")
			_text_field("Name", specs.get("name", ""), "specs/name")
			if GraphSiteLayout.has_site_coords(item):
				_num_field("Site X (m east)", float(item.get("site_x_m", 0.0)), "site_x_m", -2000, 2000, 0.1)
				_num_field("Site Z (m south)", float(item.get("site_z_m", 0.0)), "site_z_m", -2000, 2000, 0.1)
			_num_field("Catchment Area (m²)", specs.get("area_m2", 10.0), "specs/area_m2", 0.0, 100000.0, 1.0)
			_num_field("Map icon scale", float(specs.get("map_display_scale", 1.0)),
					"specs/map_display_scale", 0.5, 8.0, 0.1)
			var soi_row := _row_container()
			var soi_h: HBoxContainer = soi_row.get_child(0) as HBoxContainer
			soi_h.add_child(_key_label("Use SoI area"))
			var soi_cb := CheckBox.new()
			soi_cb.button_pressed = bool(specs.get("use_soi_area", false))
			soi_cb.focus_mode = Control.FOCUS_NONE
			soi_cb.toggled.connect(func(on: bool) -> void: _commit_field("specs/use_soi_area", on))
			soi_h.add_child(soi_cb)
			_form_vbox.add_child(soi_row)
			_section("Specs")
			_text_field("Catchment kind", str(specs.get("catchment_kind", "rain")), "specs/catchment_kind")
			if str(specs.get("catchment_kind", "rain")) != "biomass":
				var runoff_default := 0.35 if str(specs.get("catchment_kind", "")) == "watershed" \
						else 0.85
				_num_field("Runoff Coefficient",
						specs.get("runoff_coeff", runoff_default), "specs/runoff_coeff", 0.0, 1.0, 0.01)
			var live_lph := float(specs.get("live_capture_lph", specs.get("live_capture_rate", 0.0)))
			if str(specs.get("catchment_kind", "rain")) == "biomass":
				_readonly_field("Live capture", I18n.f("{live_lph} kg/h", {"live_lph": "%.3f" % live_lph}))
			else:
				_readonly_field("Live capture", "%.1f L/h" % live_lph)
			if str(specs.get("catchment_kind", "")) == "watershed":
				_readonly_field("Pond tag", str(specs.get("pond_tag", "")))
				if int(specs.get("cell_count", 0)) > 0:
					_readonly_field("DEM cells", str(int(specs.get("cell_count", 0))))
				_hint_label("Hillside runoff from DEM watershed → pond tank (no Rain PBI wire). Refresh from Pond settings.")
			if not str(specs.get("osm_tag", "")).is_empty():
				_readonly_field("OSM tag", str(specs.get("osm_tag", "")))
			_section("Cost")
			_num_field("Unit Cost ($)", specs.get("cost", 0.0), "specs/cost", 0, 99999, 1.0)

		"pbi":
			_section("Specs")
			_text_field("Name", specs.get("name", ""), "specs/name")
			var pbi_kind := str(specs.get("resource_kind", ""))
			_readonly_field("Kind", pbi_kind.capitalize())
			if pbi_kind == "sunlight" or pbi_kind == "solar":
				_readonly_field("Irradiance", "%.0f W/m²" % float(specs.get("irradiance_wm2", 0.0)))
				_readonly_field("SoI Flux", SolarEnergyBudget.format_kw(float(specs.get("flux_kw", 0.0))))
				_readonly_field("Sun Availability", "%.0f%%" % (float(specs.get("sun_availability", 0.0)) * 100.0))
				_readonly_field("Cloud cover", "%.0f%%" % (float(specs.get("cloud_frac", 0.0)) * 100.0))
				_hint_label("Flux = irradiance × SoI area. Optional radiant wires visualize who draws from it; they never gate receivers.")
			elif pbi_kind == "wind" or pbi_kind == "mechanical" or pbi_kind == "atmosphere" or pbi_kind == "air":
				_readonly_field("Wind speed", "%.1f m/s" % float(specs.get("wind_ms", 0.0)))
				_readonly_field("Temperature", "%.1f °C" % float(specs.get("temp_c", 20.0)))
				_readonly_field("Relative humidity", "%.0f%%" % float(specs.get("humidity_pct", 50.0)))
				_readonly_field("Cloud cover", "%.0f%%" % (float(specs.get("cloud_frac", 0.0)) * 100.0))
				_readonly_field("Kinetic flux", SolarEnergyBudget.format_kw(float(specs.get("kinetic_kw", 0.0))))
				_hint_label("Atmosphere is ambient — turbines already feel the wind. Optional dashed wires only visualize the link.")

		"shelly4pm", "spiderbox", "breaker_panel":
			_section("AC Passthrough")
			_hint_label("AC in → switched outlets. OFF channels disconnect attached loads (0 W draw).")
			_text_field("Name",                specs.get("name", ""),                   "specs/name")
			_num_field("Max Amps / Circuit",   specs.get("max_amps_per_circuit", 16.0), "specs/max_amps_per_circuit", 1.0, 100.0, 1.0)
			if itype == "breaker_panel":
				_num_field("Main amps", float(specs.get("main_amps", 100.0)), "specs/main_amps", 20.0, 400.0, 10.0)
				_readonly_field("Main breaker", "ON" if bool(specs.get("main_on", true)) else "OFF")
			_section("Circuit Names")
			var nchan := int(specs.get("channel_count", 4))
			for ci in range(clampi(nchan, 1, 8)):
				_text_field(I18n.f("Ch {ci} Name", {"ci": "%d" % ci}),
					specs.get("c%d_name" % ci, "Circuit %d" % ci), "specs/c%d_name" % ci)

		"structure":
			_section("Structure")
			_text_field("Name", specs.get("name", ""), "specs/name")
			var sk := str(specs.get("structure_kind", ""))
			if not sk.is_empty():
				_readonly_field("Made in", str(DesignerRegistry.info(sk).get("label", sk)))
			if int(specs.get("sleeps", 0)) > 0:
				_readonly_field("Sleeps", str(int(specs.get("sleeps", 0))))
			if float(specs.get("floor_m2", 0.0)) > 0.0:
				_readonly_field("Floor", UiText.num(float(specs.get("floor_m2", 0.0)), "m²"))
			_hint_label("A structure has no power or flow of its own. Place it to stand it on the site.")

		_:
			_section("Specs")
			_text_field("Name", specs.get("name", ""), "specs/name")

	# Packed ("shipping") size + weight — PACKING_PLAN.md Phase 0. One generic
	# section for every physical type; abstract nodes resolve empty and skip.
	_build_packed_section(itype, specs)

	# What it is made of, down to elements (resource composition plan Phase 2).
	_build_composition_section(item)

	# Automations are sim/gameplay-first - surfaced right after the core specs
	# so bound rules are visible without scrolling. HA export lives under Advanced.
	if _item_supports_automation(item):
		_build_load_automation_section(item)

	# Promote-to-parent: when this node lives inside a super-node, offer to expose
	# any of its handles as a promoted port on the enclosing compound.
	if itype != "compound":
		_build_promote_ports_section(item)

	# Look & layout - editable size + canvas position (after type specs).
	_build_appearance_section(item)

	# 3D embodiment - Place in 3D when a GLB is attached, else prompt to add one.
	# Compounds with a model_id (StarShade super-node) also get Place in 3D so
	# power conduits can anchor to the world mesh.
	var has_model_id := not str((item.get("specs", {}) as Dictionary).get("model_id", "")).is_empty()
	if itype in ["panel", "plant", "wind", "hydro", "processor", "resource", "catchment",
			"appliance", "acload", "battery", "smartbattery", "controller", "structure"] \
			or (itype == "compound" and has_model_id):
		_build_scene_link_section(item)

	if itype in ["shelly4pm", "spiderbox", "breaker_panel"]:
		_build_shelly4pm_controls_section(item)
	if itype == "compound":
		_build_compound_section(item)
	if str((item.get("specs", {}) as Dictionary).get("gh_role", "")) in ["fans", "heater", "lights", "vents"]:
		_build_greenhouse_manual_row(item)

	# Optional LIVE twin + calibration - tucked under Advanced so the default
	# inspector stays focused on simulation gameplay.
	if not HaTargets.fields_for_type(itype).is_empty():
		_build_advanced_ha_twin_section(item)
	if itype in ["appliance", "acload"]:
		_build_advanced_calibration_section(item)

	_updating_form = false


## Packed ("shipping") dims + weight — PACKING_PLAN.md Phase 0. Resolves via
## PackedSpec (curated > computed > estimated); an empty resolve means "not
## packable" and adds no UI. Compounds carrying a model_id (StarShade,
## linkage arrays) fall back to the model's packed entry.
func _build_packed_section(itype: String, specs: Dictionary) -> void:
	var packed := PackedSpec.for_preset_specs(itype, specs)
	if packed.is_empty():
		packed = PackedSpec.for_model(str(specs.get("model_id", "")))
	if packed.is_empty():
		return
	# Estimate marker lives on the section title — the value column is narrow
	# and a per-row suffix clips at the panel edge.
	var est := str(packed.get("source", "")) == "estimated"
	_section("Packed (shipping) · estimated" if est else "Packed (shipping)")
	_readonly_field("Packs to", PackedSpec.format_dims_short(packed))
	_readonly_field("Ship weight", PackedSpec.format_mass(packed))


## What a store holds / a machine's listed rates add up to / a group's
## water and nutrients, by element (CompositionCatalog, MassBalance,
## ElementLedger). Read-only.
func _build_composition_section(item: Dictionary) -> void:
	var itype := str(item.get("type", ""))
	var specs: Dictionary = item.get("specs", {})
	if itype == "resource":
		var kind := str(specs.get("resource_kind", ""))
		if kind.is_empty() or not CompositionCatalog.is_material(kind):
			return
		_section("Made of")
		if CompositionCatalog.row(kind).is_empty():
			_hint_label("This kind's make-up is unknown, so it is left out of the water and nutrient totals.")
			return
		# One row per part: the column is too narrow for a sentence.
		for tc in CompositionCatalog.top_components(kind, 4):
			if float(tc[1]) >= 0.0005:
				_readonly_field(CompositionCatalog.component_name(str(tc[0])).capitalize(), _comp_pct(float(tc[1])))
		var mk := Button.new()
		mk.name = "makeup_circles"
		mk.text = "See its make-up as circles"
		mk.tooltip_text = "What this store holds: its components, each split into its elements, sized by mass."
		mk.focus_mode = Control.FOCUS_NONE
		var mk_id := str(item.get("id", ""))
		mk.pressed.connect(func() -> void:
			var gv := ServiceLocator.graph()
			if gv == null or not gv.has_method("open_composition_pack"):
				return
			var cap := float(specs.get("capacity_qty", 0.0))
			var lv := float(gv.call("tank_level_now", mk_id)) if gv.has_method("tank_level_now") else float(specs.get("level", 0.0))
			var kpu := CompositionCatalog.kg_per_unit(kind)
			var kg := cap * lv * (kpu if not is_nan(kpu) and kpu > 0.0 else 1.0)
			gv.call("open_composition_pack", kind, kg if kg > 0.0 else 1.0))
		_form_vbox.add_child(mk)
		var g := CompositionCatalog.grade_of(kind)
		if g >= 0:
			_readonly_field("Water grade", I18n.f("{g} ({g_2} of 6)", {"g": str(CompositionData.GRADES.get(g, "")), "g_2": "%d" % g}))
		var unlimited := bool(specs.get("unlimited_capacity", false)) or bool(specs.get("allow_negative", false))
		# Track what is in it (Phase 10): the store's own make-up as things
		# mix in it, instead of its kind's.
		var track_row := _row_container()
		var track_h: HBoxContainer = track_row.get_child(0) as HBoxContainer
		track_h.add_child(_key_label("Track what is in it"))
		var track_cb := CheckBox.new()
		track_cb.name = "track_composition"
		track_cb.button_pressed = bool(specs.get("track_composition", false))
		track_cb.focus_mode = Control.FOCUS_NONE
		track_cb.tooltip_text = "Mix what flows in by mass, and let machines fed from here pass on what it really holds (a weaker feed makes weaker outputs). Off: it holds its kind's own make-up."
		track_cb.toggled.connect(func(on: bool) -> void: _commit_field("specs/track_composition", on))
		track_h.add_child(track_cb)
		_form_vbox.add_child(track_row)
		var tracked_mu: Dictionary = specs.get("make_up", {}) \
			if bool(specs.get("track_composition", false)) and specs.get("make_up") is Dictionary else {}
		var kind_mu := MakeUp.of_kind(kind)
		var emb: Dictionary = {}
		if not unlimited:
			emb = MakeUp.embodied(kind, ResourceKinds.tank_stock_qty(specs), tracked_mu)
			_readonly_field("In this store", ElementLedger.fmt_kg(float(emb["kg"])))
			_readonly_field("Water in it", ElementLedger.fmt_water_l(float(emb["water_kg"])))
		var per_kg := CompositionCatalog.elements_of(kind)
		for e in ["C", "N", "P", "K"]:
			var f := float(tracked_mu.get(e, per_kg.get(e, 0.0))) if not tracked_mu.is_empty() else float(per_kg.get(e, 0.0))
			if f < 0.0001 and float(kind_mu.get(e, 0.0)) < 0.0001:
				continue
			var val := _comp_pct(f)
			if not tracked_mu.is_empty() and absf(f - float(kind_mu.get(e, 0.0))) > 0.005 * maxf(float(kind_mu.get(e, 0.0)), 1e-6):
				# Three significant figures, or a small drift rounds away.
				val = I18n.f("{f} (its kind: {e})", {"f": _sig_pct(f), "e": _sig_pct(float(kind_mu.get(e, 0.0)))})
			if not emb.is_empty():
				val += I18n.f(" · {elements} here", {"elements": ElementLedger.fmt_kg(float((emb["elements"] as Dictionary).get(e, 0.0)))})
			_readonly_field(str(ElementLedger.ELEMENT_NAMES.get(e, e)), val)
		if kind == "nutrients":
			# F-053 slice 2: the solution's own N:P:K, what a bed's crop is
			# held against (NutrientMix.factor). Read-only.
			_readonly_field("N : P : K here", _npk_text(NutrientMix.share(tracked_mu)))
			_hint_label("A bed wired to a tracked store grows by its scarcest of these. An untracked store (compost tea and the like) holds the urine ratio and never limits a bed: it is unchanged.")
		if not emb.is_empty() and float(emb["energy_mj"]) > 0.01:
			_readonly_field("Energy in it", ElementLedger.fmt_energy_mj(float(emb["energy_mj"])))
		if unlimited:
			_hint_label("An unlimited supply: counted as brought in, not as stock.")
		var src := CompositionCatalog.source_of(kind)
		var note := (I18n.f("Source: {src}", {"src": src})) if not src.is_empty() else ""
		if CompositionCatalog.is_estimate(kind):
			note += " (an estimate)" if not note.is_empty() else "An estimated make-up"
		if not note.is_empty():
			_hint_label(note)
		_separate_button(kind)
		_close_loop_button(kind)
	elif itype == "processor" or itype == "plant":
		if DesignGap.is_gap(specs):
			return
		if itype == "processor" and (specs.get("inputs", []) as Array).is_empty() and (specs.get("outputs", []) as Array).is_empty():
			return
		var mb := MassBalance.of_item(item)
		if float((mb["in"] as Dictionary)["kg"]) <= 0.0 and float((mb["out"] as Dictionary)["kg"]) <= 0.0 \
				and str(mb["verdict"]) != "unknown":
			return
		_section("Mass balance")
		var v := str(mb["verdict"])
		var words := ""
		match v:
			"ok":
				words = "✓ Balanced: every element in comes out"
			"estimate":
				words = "≈ Balanced (on estimated make-ups)"
			"unknown":
				words = "? Some kinds have no make-up: %s" % ", ".join(mb["unknown"])
			_:
				words = "⚠ " + _balance_words(mb)
		_hint_label(words)
		if v != "unknown":
			_readonly_field("In / out (listed)", ("%s / %s per kg of crop" if itype == "plant" else "%s / %s per h") % [ElementLedger.fmt_kg(float((mb["in"] as Dictionary)["kg"])),
				ElementLedger.fmt_kg(float((mb["out"] as Dictionary)["kg"]))])
			var dw := float(mb["water_delta_kg"])
			if absf(dw) > 0.001:
				_readonly_field("Water out − in", "%s/h" % UiText.num(dw, "L"))
			var gases: Dictionary = mb.get("air", {})
			for g in gases.keys():
				var kg := float(gases[g])
				if absf(kg) < 1e-6:
					continue
				_readonly_field(str(ElementLedger.GAS_NAMES.get(g, g)), "%s %s/h" % ["gives off" if kg > 0.0 else "takes in",
					ElementLedger.fmt_kg(absf(kg))])
			var kept: Dictionary = mb.get("retained", {})
			if not kept.is_empty():
				_hint_label("Keeps %s on site (ash, sludge or the soil)." % ", ".join(kept.keys()))
		if v == "unbalanced":
			_hint_label("From its listed rates, with its air side closed. The listed outputs carry more or less of an element than its inputs: a rate or a make-up is off.")
		# The loops it takes part in that are open where it stands (Phase 7).
		var gv := ServiceLocator.graph()
		if gv != null and gv.has_method("loop_closer") and not bool(item.get("is_ghost", false)):
			var touching: Array = gv.call("loop_closer").call("loops_touching", str(item.get("id", "")))
			for row in touching.slice(0, 3):
				var ok := str((row as Dictionary)["open"]["kind"])
				_close_loop_button(ok, I18n.f("Close the {ok} loop", {"ok": GraphSuggestions.kind_word(ok)}), str(item.get("id", "")))
	elif itype == "compound":
		var scope := str(item.get("child_scope_id", ""))
		if scope.is_empty() or _model == null:
			return
		if not GraphSolarArrays.is_solar_array(item):
			var rb := Button.new()
			rb.text = "Replace with a gap node"
			rb.name = "replace_with_gap"
			rb.tooltip_text = "Put a gap node in its place, its wires moved onto it, carrying what the group takes in and gives out: a design brief for what the group does. Ctrl+Z puts the group back."
			var cid := str(item.get("id", ""))
			rb.pressed.connect(func() -> void:
				var gv := ServiceLocator.graph()
				if gv != null and gv.has_method("loop_closer"):
					gv.call("loop_closer").call("replace_with_gap", cid))
			_form_vbox.add_child(rb)
		var led := ElementLedger.compute(_model, scope)
		var st: Dictionary = led["stock"]
		if (led["stores"] as Array).is_empty() and (led["nodes"] as Dictionary).is_empty():
			return
		_section("Water and nutrients inside")
		_readonly_field("Usable water stored", ElementLedger.fmt_water_l(float(st["usable_water_kg"])))
		if float(st["bound_water_kg"]) > 0.5:
			_readonly_field("Water held in other stores", ElementLedger.fmt_water_l(float(st["bound_water_kg"])))
		var ratio := float((led["water"] as Dictionary)["ratio"])
		_readonly_field("Water recovery", "no used water flowing" if is_nan(ratio) else UiText.pct(ratio))
		var b: Dictionary = led["boundary"]
		var din: Dictionary = b["in"]
		var dout: Dictionary = b["out"]
		if float(din["kg_h"]) > 0.0 or float(dout["kg_h"]) > 0.0:
			_readonly_field("Water in / out", I18n.f("{water_kg_h} / {water_kg_h_2} per day", {"water_kg_h": UiText.num(float(din["water_kg_h"]) * 24.0, "L"), "water_kg_h_2": UiText.num(float(dout["water_kg_h"]) * 24.0, "L")}))
			_readonly_field("N in / out", I18n.f("{n} / {n_2} per day", {"n": ElementLedger.fmt_kg(float((din["elements"] as Dictionary).get("N", 0.0)) * 24.0), "n_2": ElementLedger.fmt_kg(float((dout["elements"] as Dictionary).get("N", 0.0)) * 24.0)}))
		for u in (led["unaccounted"] as Array).slice(0, 2):
			_hint_label("⚠ %s: %s" % [str(u["name"]), ElementLedger.unaccounted_text(u)])


## "N 75 % · P 6.2 % · K 19 %" from a {N, P, K} share (F-053 slice 2).
func _npk_text(sh: Dictionary) -> String:
	return I18n.f("N {n} · P {p} · K {k}", {"n": _comp_pct(float(sh.get("N", 0.0))),
		"p": _comp_pct(float(sh.get("P", 0.0))), "k": _comp_pct(float(sh.get("K", 0.0)))})


func _comp_pct(f: float) -> String:
	var p := f * 100.0
	if p >= 10.0:
		return "%d %%" % int(round(p))
	if p >= 1.0:
		return "%.1f %%" % p
	return "%.2f %%" % p


func _balance_words(mb: Dictionary) -> String:
	var parts := PackedStringArray()
	var main := ["C", "H", "O", "N", "P", "K"]
	var cr_main: Array = (mb.get("creates", []) as Array).filter(func(e) -> bool: return main.has(e))
	var ls_main: Array = (mb.get("loses", []) as Array).filter(func(e) -> bool: return main.has(e))
	if not cr_main.is_empty():
		parts.append("makes %s from nothing" % ", ".join(cr_main))
	if not ls_main.is_empty():
		parts.append("%s go missing" % ", ".join(ls_main))
	if parts.is_empty():
		var mr := float(mb.get("mass_rel", 0.0))
		parts.append(I18n.f("{mr} {mr_2} of its mass", {"mr": "gains" if mr > 0.0 else "loses", "mr_2": UiText.pct(absf(mr))}))
	return "; ".join(parts)


func _rebuild_for_connection(conn: Dictionary) -> void:
	_updating_form = true
	_clear_form()

	var polarity: String = conn.get("polarity", "positive")
	var rtype: String = str(conn.get("resource_type", ""))
	var rkind := ResourceKinds.normalize_kind(rtype)
	var is_radiant: bool = (polarity == "resource" and (rkind == "sunlight" or rkind == "wind"))
	_title_lbl.text = "  Radiant wire" if is_radiant else (I18n.f("  Wire  ({polarity})", {"polarity": polarity}))
	_title_lbl.add_theme_color_override("font_color", C_TEXT)
	_append_education_card_dict(_EDU_CARDS_SCRIPT.card_for_connection(conn))

	_section("Properties")
	_readonly_field("Polarity",   polarity)
	if not rtype.is_empty():
		_readonly_field("Resource kind", ResourceKinds.display_name(rtype))
	_readonly_field("Source item",  conn.get("source_item_id",   "-"))
	_readonly_field("Source port",  conn.get("source_handle_id", "-"))
	_readonly_field("Target item",  conn.get("target_item_id",   "-"))
	_readonly_field("Target port",  conn.get("target_handle_id", "-"))

	var is_res: bool = (polarity == "resource")
	if is_radiant:
		_section("Radiant Link")
		_readonly_field("Delivery", "Ambient (non-blocking)")
		_readonly_field("Live flux", SolarEnergyBudget.format_kw(float(conn.get("flow_rate", 0.0))))
		if rkind == "wind":
			_hint_label("No conduit — atmosphere isn't piped. Turbines work without this wire.")
		else:
			_hint_label("No conduit diameter — sunlight isn't piped. Dash speed tracks SoI flux.")
	elif is_res:
		var fr := float(conn.get("flow_rate", 0.0))
		# The wire's live make-up sits on the model's own connection (Phase 10).
		var live_mu: Dictionary = {}
		var tgt_need := ""
		if _model != null:
			for mc in _model.connections:
				if str((mc as Dictionary).get("id", "")) == str(conn.get("id", "-")):
					fr = float((mc as Dictionary).get("flow_rate", fr))
					if (mc as Dictionary).get("make_up") is Dictionary:
						live_mu = (mc as Dictionary)["make_up"]
					break
			var tgt: Dictionary = _model.get_item(str(conn.get("target_item_id", "")))
			var tsp: Dictionary = tgt.get("specs", {})
			var th := str(conn.get("target_handle_id", ""))
			if str(tgt.get("type", "")) == "resource":
				tgt_need = str(tsp.get("resource_kind", ""))
			elif th.begins_with("res_in_"):
				var tins: Array = tsp.get("inputs", [])
				var ti := int(th.substr(7))
				if ti >= 0 and ti < tins.size():
					tgt_need = str((tins[ti] as Dictionary).get("kind", ""))
		var gw := MakeUp.grade_warning(rkind, tgt_need) if not tgt_need.is_empty() else ""
		if not gw.is_empty():
			var gl := Label.new()
			gl.name = "grade_warning"
			gl.text = "⚠ " + gw
			gl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			gl.add_theme_color_override("font_color", UITheme.C_WARN)
			gl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
			_form_vbox.add_child(_wrap_margin(gl, 12, 4))
		if fr > 0.0 and CompositionCatalog.is_material(rkind) and not CompositionCatalog.row(rkind).is_empty():
			var emb := MakeUp.embodied(rkind, fr, live_mu)
			_section("Carries now")
			_readonly_field("Mass", "%s/h" % ElementLedger.fmt_kg(float(emb["kg"])))
			_readonly_field("Water", "%s/h" % UiText.num(float(emb["water_kg"]), "L"))
			for e in ["C", "N", "P", "K"]:
				var ekg := float((emb["elements"] as Dictionary).get(e, 0.0))
				if ekg >= 1e-6:
					_readonly_field(str(ElementLedger.ELEMENT_NAMES.get(e, e)), ElementLedger.fmt_kg_h(ekg))
		if CompositionCatalog.is_material(rkind) and not CompositionCatalog.row(rkind).is_empty():
			_separate_button(rkind)
			_close_loop_button(rkind)
		_section("Conduit Info")
		_num_field("Diameter (mm)",    float(conn.get("conduit_diameter",   25.0)), "conduit_diameter",       1, 1000, 1.0)
		_length_field(conn)
		_num_field("Max Pressure (PSI)", float(conn.get("max_pressure",     150.0)), "max_pressure",         0,  5000, 1.0)
		_build_connection_loss_section(conn, false)
	else:
		_section("Wire Info")
		_num_field("Gauge (AWG)",    float(conn.get("wire_gauge",   12.0)), "wire_gauge",       0, 40, 1.0)
		_length_field(conn)
		_num_field("Max Amps",       float(conn.get("wire_amps",     20.0)), "wire_amps",         0,  500, 1.0)
		_build_connection_loss_section(conn, true)

	_section("Style Overrides")
	_text_field("Color", str(conn.get("color_override", "")), "color_override")
	_num_field("Base Thickness", float(conn.get("thickness_override", 0.0)), "thickness_override", 0, 50, 0.5)
	
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = "Flow width"
	lbl.tooltip_text = ("How this wire shows its flow. The graph's flow style (View options ▾ → "
		+ "Flow style…) sets every wire; this wire can stay plain or be emphasised.")
	lbl.mouse_filter = Control.MOUSE_FILTER_PASS
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.custom_minimum_size.x = 120.0
	row.add_child(lbl)
	var fw := OptionButton.new()
	fw.name = "flow_width"
	fw.fit_to_longest_item = false
	fw.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cur_fw := GraphFlowStyle.wire_override(conn)
	for fwi in GraphFlowStyle.WIRE_CHOICES.size():
		var choice := str(GraphFlowStyle.WIRE_CHOICES[fwi])
		fw.add_item(str(GraphFlowStyle.WIRE_LABELS[choice]), fwi)
		fw.set_item_metadata(fwi, choice)
		if choice == cur_fw:
			fw.select(fwi)
	fw.item_selected.connect(func(idx: int) -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		var choice2 := str(fw.get_item_metadata(idx))
		# The old checkbox key is retired here; flow_width is the one switch.
		_model.update_connection(_item_id, {"flow_width": choice2, "sankey_scale": choice2 != GraphFlowStyle.WIRE_PLAIN})
	)
	row.add_child(fw)
	_form_vbox.add_child(row)

	_build_connection_2d_route_section(conn)

	_build_connection_3d_route_section(conn)

	_updating_form = false


## Wave 8: connector-loss telemetry + per-connection simulate override.
## Electrical wires show I²R loss / voltage drop / amps; fluid conduits show
## friction pressure drop / flow derate. Overload readout turns red past 1.0×.
func _build_connection_loss_section(conn: Dictionary, electrical: bool) -> void:
	_section("Losses")
	if bool(conn.get("severed", false)):
		var sev := Label.new()
		sev.text = "BURNED OUT — no flow. Reset below."
		sev.add_theme_color_override("font_color", UITheme.C_ERROR)
		_form_vbox.add_child(sev)
		var reset_btn := Button.new()
		reset_btn.text = "Reset connector"
		reset_btn.pressed.connect(func() -> void:
			if _model != null and not _item_id.is_empty():
				_model.update_connection(_item_id, {
					"severed": false, "overload_s": 0.0, "overload_ratio": 0.0,
				})
				var refreshed := _model.get_connection(_item_id)
				if not refreshed.is_empty():
					_rebuild_for_connection(refreshed)
		)
		_form_vbox.add_child(reset_btn)
	if electrical:
		_readonly_field("Conduction loss", "%.1f W" % float(conn.get("loss_w", 0.0)))
		_readonly_field("Voltage drop", "%.1f %%" % (float(conn.get("drop_pct", 0.0)) * 100.0))
		_readonly_field("Current", "%.2f A" % float(conn.get("carried_amps", 0.0)))
	else:
		_readonly_field("Pressure drop", I18n.f("{pressure_drop_psi} psi", {"pressure_drop_psi": "%.2f" % (float(conn.get("pressure_drop_psi", 0.0)))}))
		_readonly_field("Flow derate", "%.0f %%" % (float(conn.get("flow_derate", 1.0)) * 100.0))
	var ratio: float = float(conn.get("overload_ratio", 0.0))
	var ratio_row := HBoxContainer.new()
	ratio_row.add_theme_constant_override("separation", 8)
	var rl := Label.new()
	rl.text = "Overload"
	rl.add_theme_color_override("font_color", C_TEXT_S)
	rl.custom_minimum_size.x = 120.0
	ratio_row.add_child(rl)
	var rv := Label.new()
	rv.text = I18n.f("{ratio}× rating", {"ratio": "%.2f" % ratio})
	rv.add_theme_color_override("font_color",
		UITheme.C_ERROR if ratio > 1.0 else (UITheme.C_WARN if ratio > 0.8 else C_TEXT))
	ratio_row.add_child(rv)
	_form_vbox.add_child(ratio_row)
	# Tri-state override: follow the global settings toggle, or force per-wire.
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = "Simulate losses"
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.custom_minimum_size.x = 120.0
	row.add_child(lbl)
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt.add_item("Follow global setting", 0)
	opt.add_item("Always on", 1)
	opt.add_item("Always off", 2)
	var sel := 0
	if conn.has("simulate_losses"):
		sel = 1 if bool(conn.get("simulate_losses", false)) else 2
	opt.select(sel)
	opt.item_selected.connect(func(idx: int) -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		var conn_ref := _model.get_connection(_item_id)
		if conn_ref.is_empty():
			return
		if idx == 0:
			conn_ref.erase("simulate_losses")
			_model.update_connection(_item_id, {})
		else:
			_model.update_connection(_item_id, {"simulate_losses": idx == 1})
	)
	row.add_child(opt)
	_form_vbox.add_child(row)


func _build_connection_2d_route_section(conn: Dictionary) -> void:
	_section("2D Routing")
	var wps: Array = conn.get("waypoints", []) as Array
	_readonly_field("Waypoints", str(wps.size()))
	_build_line_style_picker(conn)
	var style: String = str(conn.get("line_style", "bezier"))
	if style == "bezier":
		_build_curve_tension_slider(conn)
	else:
		_build_corner_radius_slider(conn)
	var hint := Label.new()
	if style == "orthogonal" or style == "metro":
		hint.text = "Double-click wire to select · double-click again to add bend · drag segments sideways/up-down · drag handles · RMB/Del to remove"
	else:
		hint.text = "Double-click wire to select · double-click again to add bend · drag handles · RMB or Del to remove"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", C_TEXT_M)
	hint.add_theme_font_size_override("font_size", 10)
	_form_vbox.add_child(hint)
	if wps.size() > 0:
		var clear_btn := Button.new()
		clear_btn.text = "Clear 2D waypoints"
		clear_btn.pressed.connect(func() -> void:
			if _model != null and not _item_id.is_empty():
				_model.update_connection(_item_id, {"waypoints": []})
		)
		_form_vbox.add_child(clear_btn)


func _build_curve_tension_slider(conn: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = "Curve angle"
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.custom_minimum_size.x = 120.0
	row.add_child(lbl)
	var slider := HSlider.new()
	slider.min_value = 0.15
	slider.max_value = 2.5
	slider.step = 0.05
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value = clampf(float(conn.get("curve_tension", 1.0)), 0.15, 2.5)
	var val_lbl := Label.new()
	val_lbl.custom_minimum_size.x = 36.0
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_lbl.add_theme_color_override("font_color", C_TEXT_M)
	val_lbl.text = "%.2f" % slider.value
	slider.value_changed.connect(func(v: float) -> void:
		val_lbl.text = "%.2f" % v
		if _updating_form or _model == null or _item_id.is_empty():
			return
		_model.update_connection(_item_id, {"curve_tension": v})
	)
	row.add_child(slider)
	row.add_child(val_lbl)
	_form_vbox.add_child(row)


func _build_corner_radius_slider(conn: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = "Corner radius"
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.custom_minimum_size.x = 120.0
	row.add_child(lbl)
	var slider := HSlider.new()
	slider.min_value = 4.0
	slider.max_value = 120.0
	slider.step = 1.0
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value = clampf(float(conn.get("corner_radius", 28.0)), 4.0, 120.0)
	var val_lbl := Label.new()
	val_lbl.custom_minimum_size.x = 36.0
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_lbl.add_theme_color_override("font_color", C_TEXT_M)
	val_lbl.text = "%d" % int(slider.value)
	slider.value_changed.connect(func(v: float) -> void:
		val_lbl.text = "%d" % int(v)
		if _updating_form or _model == null or _item_id.is_empty():
			return
		_model.update_connection(_item_id, {"corner_radius": v})
	)
	row.add_child(slider)
	row.add_child(val_lbl)
	_form_vbox.add_child(row)


func _build_line_style_picker(conn: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = "Line style"
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.custom_minimum_size.x = 120.0
	row.add_child(lbl)
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var options: Array = [
		{"id": "bezier", "label": "Smooth bezier"},
		{"id": "orthogonal", "label": "Rounded rectilinear"},
		{"id": "metro", "label": "Metro (45° chamfer)"},
	]
	var current: String = str(conn.get("line_style", "bezier"))
	var sel := 0
	for oi: int in options.size():
		var od: Dictionary = options[oi] as Dictionary
		opt.add_item(str(od.get("label", "")), oi)
		if str(od.get("id", "")) == current:
			sel = oi
	# Unknown / legacy styles still select something sensible.
	if current != "bezier" and current != "orthogonal" and current != "metro":
		sel = 0
	opt.select(sel)
	opt.item_selected.connect(func(idx: int) -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		var style_id := str((options[idx] as Dictionary).get("id", "bezier"))
		_model.last_line_style = style_id
		_model.update_connection(_item_id, {"line_style": style_id})
		var refreshed := _model.get_connection(_item_id)
		if not refreshed.is_empty():
			_rebuild_for_connection(refreshed)
	)
	row.add_child(opt)
	_form_vbox.add_child(row)


func _build_connection_3d_route_section(conn: Dictionary) -> void:
	_section("3D Route")
	var routable := false
	var status := "Unrouted - link both nodes to 3D scene objects"
	if _model != null:
		routable = _model.connection_is_3d_routable(conn)
		if routable:
			var global_on := true
			if is_instance_valid(SimSettingsController):
				global_on = bool(SimSettingsController.conduits_3d_visible)
			if not ConduitKinds.resolve_visible_3d(conn, global_on):
				if conn.has("visible_3d") and conn.get("visible_3d") != null \
						and not bool(conn.get("visible_3d")):
					status = "Hidden (forced off)"
				else:
					status = "Hidden by global (timeline: 3D wires)"
			elif bool(conn.get("route_locked", false)):
				var pins: Array = conn.get("route_3d", []) as Array
				status = I18n.f("Locked ({pins})", {"pins": UiText.count(pins.size(), "pin")})
			else:
				var tid := ConduitKinds.derive_type_for_connection(conn)
				status = "Auto pipes" if ConduitKinds.is_pipes_type(tid) \
						else "Auto route"
		else:
			var src := _model.get_item(str(conn.get("source_item_id", "")))
			var tgt := _model.get_item(str(conn.get("target_item_id", "")))
			var miss: Array = []
			if not _model.item_has_3d_anchor(src):
				miss.append("source")
			if not _model.item_has_3d_anchor(tgt):
				miss.append("target")
			if not miss.is_empty():
				status = "Unrouted - missing 3D link on: %s" % ", ".join(miss)
	_readonly_field("Status", status)
	_build_tri_state_opt(conn, "visible_3d", "Show in 3D", "Follow global / force on / force off")
	var type_id: String = ConduitKinds.derive_type_for_connection(conn)
	_readonly_field("Conduit (derived)", ConduitKinds.display_name(type_id))
	_build_conduit_type_picker(conn)
	# Quick: Make physical
	var phys_row := HBoxContainer.new()
	phys_row.add_theme_constant_override("separation", 8)
	var phys_btn := Button.new()
	phys_btn.text = "Make physical"
	phys_btn.tooltip_text = "Set conduit to the suggested physical kind (extension cord, hose, pipe…)"
	phys_btn.focus_mode = Control.FOCUS_NONE
	phys_btn.add_theme_color_override("font_color", C_PRIMARY)
	phys_btn.pressed.connect(func() -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		var suggested := ConduitKinds.suggested_physical_type(conn)
		_model.update_connection(_item_id, {"conduit_type": suggested})
		inspect_connection(_model.get_connection(_item_id), _model)
	)
	phys_row.add_child(phys_btn)
	var conceptual_btn := Button.new()
	conceptual_btn.text = "Make conceptual"
	conceptual_btn.focus_mode = Control.FOCUS_NONE
	conceptual_btn.pressed.connect(func() -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		_model.update_connection(_item_id, {"conduit_type": ""})
		inspect_connection(_model.get_connection(_item_id), _model)
	)
	phys_row.add_child(conceptual_btn)
	_form_vbox.add_child(phys_row)
	_build_tri_state_opt(conn, "flow_glow", "Flow glow", "Conceptual always glows; physical follows global unless forced")
	var len_m: float = float(conn.get("route_length_m", conn.get("estimated_length", 0.0)))
	_readonly_field("Run length", ConduitLength.describe(len_m, type_id) if len_m > 0.001 else "-")
	var segs := ConduitKinds.segment_count_for_length(type_id, len_m)
	var max_seg: float = float(ConduitKinds.type_meta(type_id).get("max_segment_m", 0.0))
	if max_seg > 0.01 and segs > 1:
		_readonly_field("Stock segments", I18n.f("{segs} × {max_seg} m  (needs coupler)", {"segs": "%d" % segs, "max_seg": "%.0f" % max_seg}))
	if ConduitKinds.uses_culvert_kit(type_id):
		_build_culvert_hydraulics_section(conn, type_id)
	_build_site_waypoints_editor(conn)
	var style_btn := Button.new()
	style_btn.text = "Preview style…"
	style_btn.tooltip_text = "Live 3D preview — tune type, glow, thickness, routing; save presets"
	style_btn.focus_mode = Control.FOCUS_NONE
	style_btn.add_theme_color_override("font_color", C_PRIMARY)
	style_btn.pressed.connect(func() -> void:
		if _conduit_style_cb.is_valid():
			_conduit_style_cb.call(_item_id)
	)
	_form_vbox.add_child(style_btn)
	if routable:
		var route_btn := Button.new()
		route_btn.text = "Route in 3D"
		route_btn.add_theme_color_override("font_color", C_PRIMARY)
		route_btn.pressed.connect(func() -> void:
			if _conduit_route_cb.is_valid():
				_conduit_route_cb.call(_item_id)
		)
		_form_vbox.add_child(route_btn)
		var clear_btn := Button.new()
		clear_btn.text = "Clear 3D route / reset auto"
		clear_btn.pressed.connect(func() -> void:
			if _conduit_clear_cb.is_valid():
				_conduit_clear_cb.call(_item_id)
		)
		_form_vbox.add_child(clear_btn)


## Culvert stage-discharge authoring + live Q at the linked pond level.
func _build_culvert_hydraulics_section(conn: Dictionary, type_id: String) -> void:
	_form_vbox.add_child(_wrap_margin(_section_header("Culvert hydrology"), 12, 4))
	var meta := ConduitKinds.type_meta(type_id)
	var size_in := float(conn.get("pipe_size_in", meta.get("default_pipe_size_in", 8.0)))
	_num_field("Pipe size (in)", size_in, "pipe_size_in", 4.0, 24.0, 1.0)
	_num_field("Invert in (m)", float(conn.get("invert_in_m", 0.0)), "invert_in_m",
			-500.0, 5000.0, 0.01)
	_num_field("Invert out (m)", float(conn.get("invert_out_m", 0.0)), "invert_out_m",
			-500.0, 5000.0, 0.01)
	_num_field("Manning n", float(conn.get("manning_n", meta.get("manning_n", 0.012))),
			"manning_n", 0.008, 0.03, 0.001)
	_text_field("Inlet pond tag", str(conn.get("inlet_pond_tag", "")), "inlet_pond_tag")
	var q_lps := float(conn.get("live_q_lps", 0.0))
	var head := float(conn.get("live_head_m", 0.0))
	var pe := float(conn.get("live_pe_kw", 0.0))
	var regime := str(conn.get("live_regime", "—"))
	_readonly_field("Live Q", I18n.f("{q_lps} L/s  ·  head {head} m  ·  {regime}", {"q_lps": "%.2f" % q_lps, "head": "%.2f" % head, "regime": regime}))
	_readonly_field("Potential power", I18n.f("{pe} kW (ρgQH)", {"pe": "%.3f" % pe}))


func _build_tri_state_opt(conn: Dictionary, key: String, label: String, tip: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = label
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.custom_minimum_size.x = 120.0
	lbl.tooltip_text = tip
	row.add_child(lbl)
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt.tooltip_text = tip
	opt.add_item("Follow global", 0)
	opt.add_item("On", 1)
	opt.add_item("Off", 2)
	var sel := 0
	if conn.has(key) and conn.get(key) != null:
		sel = 1 if bool(conn.get(key, true)) else 2
	opt.select(sel)
	opt.item_selected.connect(func(idx: int) -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		if idx == 0:
			_model.update_connection(_item_id, {key: null})
		else:
			_model.update_connection(_item_id, {key: (idx == 1)})
	)
	row.add_child(opt)
	_form_vbox.add_child(row)


func _build_site_waypoints_editor(conn: Dictionary) -> void:
	if _model == null:
		return
	var src := _model.get_item(str(conn.get("source_item_id", "")))
	var tgt := _model.get_item(str(conn.get("target_item_id", "")))
	if not GraphSiteLayout.has_site_coords(src) or not GraphSiteLayout.has_site_coords(tgt):
		return
	var wps: Array = conn.get("site_waypoints", []) as Array
	_readonly_field("Site bends", str(wps.size()))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var add_btn := Button.new()
	add_btn.text = "Add midpoint bend"
	add_btn.tooltip_text = "Insert a site-metre bend halfway between endpoints (for ortho pipe/duct runs)"
	add_btn.focus_mode = Control.FOCUS_NONE
	add_btn.pressed.connect(func() -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		var a := GraphSiteLayout.site_xz(src)
		var b := GraphSiteLayout.site_xz(tgt)
		var mid := (a + b) * 0.5
		# Offset slightly so the bend is visible / not colinear with a pure diagonal.
		var perp := Vector2(-(b.y - a.y), b.x - a.x)
		if perp.length_squared() > 1e-4:
			perp = perp.normalized() * minf(a.distance_to(b) * 0.15, 4.0)
		else:
			perp = Vector2(1.5, 0.0)
		var next: Array = (conn.get("site_waypoints", []) as Array).duplicate(true)
		next.append(ConduitKinds.site_waypoint_dict(mid + perp))
		_model.update_connection(_item_id, {"site_waypoints": next, "route_locked": false})
		inspect_connection(_model.get_connection(_item_id), _model)
	)
	row.add_child(add_btn)
	var clear_btn := Button.new()
	clear_btn.text = "Clear bends"
	clear_btn.focus_mode = Control.FOCUS_NONE
	clear_btn.pressed.connect(func() -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		_model.update_connection(_item_id, {"site_waypoints": [], "route_locked": false})
		inspect_connection(_model.get_connection(_item_id), _model)
	)
	row.add_child(clear_btn)
	_form_vbox.add_child(row)


func _build_conduit_type_picker(conn: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = "Conduit override"
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.custom_minimum_size.x = 120.0
	row.add_child(lbl)
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt.add_item("(auto)", 0)
	var current: String = str(conn.get("conduit_type", ""))
	var sel := 0
	var types: Array = ConduitKinds.all_types()
	for ti: int in types.size():
		var tid: String = str(types[ti])
		opt.add_item(ConduitKinds.display_name(tid), ti + 1)
		if tid == current:
			sel = ti + 1
	opt.select(sel)
	opt.item_selected.connect(func(idx: int) -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		var chosen := "" if idx == 0 else str(types[idx - 1])
		_model.update_connection(_item_id, {"conduit_type": chosen})
	)
	row.add_child(opt)
	_form_vbox.add_child(row)


func _clear_form() -> void:
	_pp_ext_rate_lbl = null
	_pp_ext_stick_lbl = null
	_pp_ext_cuts_lbl = null
	for child in _form_vbox.get_children():
		_form_vbox.remove_child(child)
		child.queue_free()


# ---------------------------------------------------------------------------
# Widget helpers
# ---------------------------------------------------------------------------

func _section(title: String) -> void:
	_form_vbox.add_child(_wrap_margin(_section_header(title), 12, 4))


## The kit's SectionHeader, exempted from _tame_form_widths: its title sits in
## an HBox without EXPAND, and an ellipsizing label there shrinks to "…".
func _section_header(title: String) -> SectionHeader:
	var hdr := SectionHeader.make(title)
	for c in hdr.get_children():
		if c is Label:
			(c as Label).set_meta("tamed", true)
	return hdr


## Collapsible Advanced header. Returns true when the body should be built.
## The body is built LAZILY by the caller straight into _form_vbox after this
## header (expensive HA rows only exist while open), so the kit Collapsible is
## used as the header alone: folding it records the flag and rebuilds the form.
func _advanced_section(section_id: String, title: String, hint: String = "") -> bool:
	var expanded: bool = bool(_advanced_expanded.get(section_id, false))
	var sec := Collapsible.make(title, expanded, hint)
	sec.folding_changed.connect(func(is_folded: bool) -> void:
		_advanced_expanded[section_id] = not is_folded
		# Deferred: the rebuild frees this header while it is emitting.
		call_deferred("_rebuild_current_item")
	)
	_form_vbox.add_child(_wrap_margin(sec, 8, 2))
	return expanded


## The PV string feeding this controller checked at the design extremes
## (PvElectrical.string_window_report): cold-morning Voc vs the limit, hot-noon
## Vmp vs the MPPT floor, Vmp vs the ceiling, Voc vs the start-up voltage.
func _build_pv_window_section(item: Dictionary) -> void:
	if _model == null:
		return
	var rep := PvElectrical.string_window_report(_model, str(item.get("id", "")),
			GraphNesting.flat_connections(_model))
	if rep.is_empty():
		return
	_section("PV string check")
	_readonly_field("Voc cold / STC", "%.0f V @ %.0f °C / %.0f V" % [
			float(rep.get("voc_cold", 0.0)), float(rep.get("cold_c", 0.0)),
			float(rep.get("voc_stc", 0.0))])
	_readonly_field("Vmp STC / hot", I18n.f("{vmp_stc} V / {vmp_hot} V @ {hot_cell_c} °C cell", {"vmp_stc": "%.0f" % (float(rep.get("vmp_stc", 0.0))), "vmp_hot": "%.0f" % (float(rep.get("vmp_hot", 0.0))), "hot_cell_c": "%.0f" % (float(rep.get("hot_cell_c", 0.0)))}))
	var mmin := float(rep.get("mppt_min_v", 0.0))
	var mmax := float(rep.get("mppt_max_v", 0.0))
	if mmin > 0.0 or mmax > 0.0:
		_readonly_field("MPPT window", "%.0f–%.0f V" % [mmin, mmax])
	_readonly_field("Voc headroom", I18n.f("{margin_v} V under {max_voc} V", {"margin_v": "%.0f" % (float(rep.get("margin_v", 0.0))), "max_voc": "%.0f" % (float(rep.get("max_voc", 0.0)))}))
	if bool(rep.get("ok", true)):
		_hint_label(I18n.f("✓ The string stays inside this controller's limits from a {cold_c} °C morning to a hot noon.", {"cold_c": "%.0f" % (float(rep.get("cold_c", 0.0)))}))
	else:
		for msg in rep.get("issues", []) as Array:
			_hint_label("⚠ " + str(msg))


## "What can separate this?" (resource composition Phase 5).
## A gap node (Phase 8): its design brief, measured, its energy target and
## what to do with it.
func _build_gap_section(item: Dictionary, specs: Dictionary) -> void:
	var gv := ServiceLocator.graph()
	if gv == null or not gv.has_method("loop_closer"):
		return
	var lc: Node = gv.call("loop_closer")
	var iid := str(item.get("id", ""))
	var brief: Dictionary = lc.call("brief_for", iid)
	_section("Design brief")
	for l in brief.get("lines", []):
		var lab := Label.new()
		lab.text = "• " + str((l as Dictionary)["text"])
		lab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lab.add_theme_color_override("font_color", C_TEXT_S if str((l as Dictionary)["key"]) != "short" else UITheme.C_WARN)
		lab.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		_form_vbox.add_child(_wrap_margin(lab, 12, 2))
	_hint_label("A placeholder for a machine nobody has built yet: it takes what comes in, delivers what it is asked as far as the elements allow, and measures it.")
	_num_field("Energy target (kWh/kg, −1 none)", float(specs.get("gap_kwh_per_kg", -1.0)), "specs/gap_kwh_per_kg", -1.0, 100.0, 0.01)
	for spec in [["Export brief", "gap_export", "Save it as Markdown and JSON in design_challenges.", "export_brief"],
			["Design this gap", "gap_design", "Put the gap node in a group of its own, to build the machine inside.", "design_gap"],
			["All challenges", "gap_all", "Every gap node on the graph.", "open_challenges"]]:
		var b := Button.new()
		b.text = str(spec[0])
		b.name = str(spec[1])
		b.tooltip_text = str(spec[2])
		var fn := str(spec[3])
		b.pressed.connect(func() -> void:
			if fn == "open_challenges":
				lc.call(fn)
			else:
				lc.call(fn, iid))
		_form_vbox.add_child(b)


## A fraction as a percentage to three significant figures ("74.7 %").
func _sig_pct(f: float) -> String:
	var p := f * 100.0
	if p <= 0.0:
		return "0 %"
	var dec := clampi(2 - int(floorf(log(p) / log(10.0))), 0, 6)
	return ("%." + str(dec) + "f %%") % p


## "Close this loop": the loop closer's ghosts for that kind (Phase 7).
func _close_loop_button(kind: String, text: String = "Close this loop", from_item: String = "") -> void:
	var b := Button.new()
	b.text = text
	b.name = "close_loop_" + kind
	b.tooltip_text = I18n.f("Show machines that would close the {kind} loop here, as ghosts on the graph (Tab accepts, Esc dismisses).", {"kind": GraphSuggestions.kind_word(kind)})
	b.pressed.connect(func() -> void:
		var gv := ServiceLocator.graph()
		if gv != null and gv.has_method("close_loop_for_kind"):
			gv.call("close_loop_for_kind", kind, from_item))
	_form_vbox.add_child(b)


func _separate_button(kind: String) -> void:
	var b := Button.new()
	b.text = "What can separate this?"
	b.tooltip_text = I18n.f("The machines and kinds of process that pull water, nitrogen, phosphorus, potassium or carbon out of {kind}.", {"kind": ResourceKinds.display_name(kind).to_lower()})
	b.pressed.connect(func() -> void:
		var gv := ServiceLocator.graph()
		if gv != null and gv.has_method("open_separate"):
			gv.call("open_separate", kind))
	_form_vbox.add_child(b)

func _hint_label(text: String) -> void:
	var hint := Label.new()
	hint.text = text
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", C_TEXT_M)
	hint.add_theme_font_size_override("font_size", 10)
	_form_vbox.add_child(_wrap_margin(hint, 12, 4))


## Controllable loads / processors that can turn on/off. Habitats, imports,
## and catchments are not automation targets. Passive generators (watts=0,
## empty energy_source) like woodgas still support automations — the run
## switch is what matters, not AC draw.
func _item_supports_automation(item: Dictionary) -> bool:
	var itype := str(item.get("type", ""))
	if itype in ["appliance", "acload"]:
		return true
	if itype == "controller":
		# F-021 D4: a controller's rules switch the site inverter on and off.
		return str((item.get("specs", {}) as Dictionary).get("kind", "")) != "dc_dc"
	if itype != "processor":
		return false
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var role := str(specs.get("role", ""))
	if role in ["habitat", "import", "export"]:
		return false
	return true


func _build_appearance_section(item: Dictionary) -> void:
	_section("Appearance")
	var itype := str(item.get("type", ""))
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var def_w := _GRAPH_CANVAS_SCRIPT.default_width(itype)
	var def_h := _GRAPH_CANVAS_SCRIPT.default_height(itype)
	var cur_w := float(item.get("width", def_w))
	var cur_h := float(item.get("height", def_h))
	_num_field("Width (px)", cur_w, "width", 64.0, 640.0, 2.0)
	_num_field("Height (px)", cur_h, "height", 48.0, 480.0, 2.0)
	_num_field("Canvas X", float(item.get("x", 0.0)), "x", -99999, 99999, 0.5)
	_num_field("Canvas Y", float(item.get("y", 0.0)), "y", -99999, 99999, 0.5)
	_section("Site Plan (meters)")
	if GraphSiteLayout.has_site_coords(item):
		_num_field("Site X (m east)", float(item.get("site_x_m", 0.0)), "site_x_m", -2000, 2000, 0.1)
		_num_field("Site Z (m south)", float(item.get("site_z_m", 0.0)), "site_z_m", -2000, 2000, 0.1)
		if item.has("elevation_m"):
			_readonly_field("Ground elev (m)", "%.2f" % float(item.get("elevation_m", 0.0)))
	else:
		_hint_label("No site position yet — use View ▾ → Site Plan and drag onto the SoI disc.")
	_num_field("Footprint W (m)", float(specs.get("footprint_w_m", 0.0)),
			"specs/footprint_w_m", 0.0, 100.0, 0.1)
	_num_field("Footprint D (m)", float(specs.get("footprint_d_m", 0.0)),
			"specs/footprint_d_m", 0.0, 100.0, 0.1)
	_num_field("Map icon scale", float(specs.get("map_display_scale", 1.0)),
			"specs/map_display_scale", 0.5, 8.0, 0.1)
	_hint_label("Footprint 0 = auto from model/type. Map icon scale only affects Site Plan chip size (not sim area).")

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 8)
	var reset_btn := Button.new()
	reset_btn.text = "Reset size to type default"
	reset_btn.flat = true
	reset_btn.focus_mode = Control.FOCUS_NONE
	reset_btn.add_theme_color_override("font_color", C_PRIMARY)
	reset_btn.add_theme_font_size_override("font_size", 10)
	reset_btn.tooltip_text = I18n.f("Restore {def_w} × {def_h} for this node type", {"def_w": str(int(def_w)), "def_h": str(int(def_h))})
	reset_btn.pressed.connect(func() -> void:
		if _model == null or _item_id.is_empty():
			return
		_model.update_item(_item_id, {"width": def_w, "height": def_h})
		_rebuild_current_item()
	)
	btn_row.add_child(reset_btn)
	_form_vbox.add_child(_wrap_margin(btn_row, 12, 4))

	_hint_label("Width and height control the node footprint on the graph. Ports stay at their relative positions.")

	# Card preview camera - only when a GLB is attached.
	var model_id := str(specs.get("model_id", ""))
	if not model_id.is_empty():
		_section("Card Preview")
		_hint_label("Snapshot of the attached 3D model shown on the node card. Default is head-on.")
		_num_field("Yaw (°)", float(specs.get("card_preview_yaw_deg", 0.0)),
			"specs/card_preview_yaw_deg", -180.0, 180.0, 5.0)
		_num_field("Pitch (°)", float(specs.get("card_preview_pitch_deg", 12.0)),
			"specs/card_preview_pitch_deg", -60.0, 80.0, 1.0)
		_num_field("Distance", float(specs.get("card_preview_dist_mult", 1.9)),
			"specs/card_preview_dist_mult", 0.6, 6.0, 0.1)

		var prev_row := HBoxContainer.new()
		prev_row.add_theme_constant_override("separation", 8)
		var head_btn := Button.new()
		head_btn.text = "Reset head-on"
		head_btn.flat = true
		head_btn.focus_mode = Control.FOCUS_NONE
		head_btn.add_theme_color_override("font_color", C_PRIMARY)
		head_btn.add_theme_font_size_override("font_size", 10)
		head_btn.pressed.connect(func() -> void:
			if _model == null or _item_id.is_empty():
				return
			var it := _model.get_item(_item_id)
			var sp: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
			sp["card_preview_yaw_deg"] = 0.0
			sp["card_preview_pitch_deg"] = 12.0
			sp["card_preview_dist_mult"] = 1.9
			_model.update_item(_item_id, {"specs": sp})
			if _preview_refresh_cb.is_valid():
				_preview_refresh_cb.call(_item_id)
			_rebuild_current_item()
		)
		prev_row.add_child(head_btn)
		var refresh_btn := Button.new()
		refresh_btn.text = "Refresh preview"
		refresh_btn.flat = true
		refresh_btn.focus_mode = Control.FOCUS_NONE
		refresh_btn.add_theme_color_override("font_color", C_AMBER)
		refresh_btn.add_theme_font_size_override("font_size", 10)
		refresh_btn.tooltip_text = "Re-render the card snapshot from the GLB"
		refresh_btn.pressed.connect(func() -> void:
			if _preview_refresh_cb.is_valid() and not _item_id.is_empty():
				_preview_refresh_cb.call(_item_id)
		)
		prev_row.add_child(refresh_btn)
		_form_vbox.add_child(_wrap_margin(prev_row, 12, 4))


func _append_education_card(item: Dictionary) -> void:
	_append_education_card_dict(_EDU_CARDS_SCRIPT.card_for_item(item))


func _append_education_card_dict(card: Dictionary) -> void:
	if card.is_empty():
		return
	var pc := PanelContainer.new()
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.10)
	sb.border_color = Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.45)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 8.0
	sb.content_margin_bottom = 8.0
	pc.add_theme_stylebox_override("panel", sb)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	pc.add_child(col)
	var t := Label.new()
	t.text = "📘  %s" % str(card.get("title", ""))
	t.add_theme_color_override("font_color", C_PRIMARY)
	t.add_theme_font_size_override("font_size", 11)
	col.add_child(t)
	var b := Label.new()
	b.text = str(card.get("body", ""))
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.add_theme_color_override("font_color", C_TEXT_S)
	b.add_theme_font_size_override("font_size", 10)
	col.add_child(b)
	_form_vbox.add_child(pc)


func _text_field(label: String, value: String, path: String) -> void:
	var row := _row_container()
	var hbox: HBoxContainer = row.get_child(0)
	hbox.add_child(_key_label(label))

	var edit := LineEdit.new()
	edit.text                  = value
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.alignment             = HORIZONTAL_ALIGNMENT_RIGHT
	edit.add_theme_font_size_override("font_size", 11)
	edit.add_theme_color_override("font_color", C_TEXT)
	_style_edit(edit, false)

	edit.text_submitted.connect(_on_text_commit.bind(path))
	edit.focus_exited.connect(func(): _on_text_commit(edit.text, path))

	hbox.add_child(edit)
	_form_vbox.add_child(row)


## Turbine-kind dropdown over HydroSource.KINDS (+ a "custom" entry preserving an
## unknown saved kind so old free-text values are never lost), plus a muted
## head-band hint. `path` is "specs/kind" (type-"hydro" estimator) or
## "specs/turbine_kind" (pond turbines). Rebuilds the inspector on change so the
## hint + per-kind sections refresh.
func _turbine_kind_field(label: String, current: String, path: String) -> void:
	var row := _row_container()
	var hbox: HBoxContainer = row.get_child(0)
	hbox.add_child(_key_label(label))
	var opt := OptionButton.new()
	opt.focus_mode = Control.FOCUS_NONE
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cur := current.strip_edges().to_lower()
	var sel_idx := 0
	var i := 0
	for k in HydroSource.KINDS.keys():
		opt.add_item(str((HydroSource.KINDS[k] as Dictionary).get("display", k)), i)
		opt.set_item_metadata(i, k)
		if k == cur:
			sel_idx = i
		i += 1
	if not HydroSource.KINDS.has(cur) and not cur.is_empty():
		opt.add_item(I18n.f("Custom ({current})", {"current": current}), i)
		opt.set_item_metadata(i, current)
		sel_idx = i
	opt.select(sel_idx)
	opt.item_selected.connect(func(idx: int) -> void:
		_commit_field(path, str(opt.get_item_metadata(idx)))
		# A different turbine kind is a different machine — swap the placed 3D
		# model to match (no-op when the node has no 3D twin).
		var gv := _find_owner_graph_view()
		if gv != null and gv.has_method("sync_turbine_model_to_kind") \
				and not _item_id.is_empty():
			gv.call("sync_turbine_model_to_kind", _item_id)
		_rebuild_current_item()
	)
	hbox.add_child(opt)
	_form_vbox.add_child(row)
	var band: Array = HydroSource.kind_meta(current).get("head_band", []) as Array
	if band.size() == 2:
		_readonly_field("Best head", "%.0f–%.0f m" % [float(band[0]), float(band[1])])


func _num_field(label: String, value: float, path: String,
		min_v: float, max_v: float, step: float) -> void:
	var row := _row_container()
	var hbox: HBoxContainer = row.get_child(0)
	hbox.add_child(_key_label(label))

	var sb := SpinBox.new()
	sb.min_value              = min_v
	sb.max_value              = max_v
	sb.step                   = step
	sb.value                  = value
	sb.rounded                = false
	sb.custom_minimum_size    = Vector2(92.0, 0.0)
	sb.size_flags_horizontal  = Control.SIZE_SHRINK_END
	_style_edit(sb.get_line_edit(), true)
	sb.get_line_edit().alignment = HORIZONTAL_ALIGNMENT_RIGHT

	sb.value_changed.connect(_on_num_commit.bind(path))

	hbox.add_child(sb)
	_form_vbox.add_child(row)


func _readonly_field(label: String, value: String) -> void:
	var row := _row_container()
	var hbox: HBoxContainer = row.get_child(0)
	hbox.add_child(_key_label(label))

	var lbl := Label.new()
	lbl.text                  = value
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.horizontal_alignment  = HORIZONTAL_ALIGNMENT_RIGHT
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.clip_text = true
	hbox.add_child(lbl)
	_form_vbox.add_child(row)


func _row_container() -> PanelContainer:
	var pc := PanelContainer.new()
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color              = Color(0.0, 0.0, 0.0, 0.0)
	sb.set_border_width(SIDE_BOTTOM, 1)
	sb.border_color          = Color(C_BORDER.r, C_BORDER.g, C_BORDER.b, 0.25)
	sb.content_margin_left   = 12.0
	sb.content_margin_right  =  8.0
	sb.content_margin_top    =  5.0
	sb.content_margin_bottom =  5.0
	pc.add_theme_stylebox_override("panel", sb)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 8)
	hbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pc.add_child(hbox)
	return pc


func _key_label(text: String) -> Label:
	var lbl := Label.new()
	lbl.text                  = text
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.add_theme_font_size_override("font_size", 11)
	return lbl


func _style_edit(edit: LineEdit, small: bool) -> void:
	var sb_n := StyleBoxFlat.new()
	sb_n.bg_color              = Color(C_BG.r, C_BG.g, C_BG.b, 0.8)
	sb_n.border_color          = C_BORDER
	sb_n.set_border_width_all(1)
	sb_n.set_corner_radius_all(3)
	var mg := 3.0 if small else 4.0
	sb_n.content_margin_left   = mg
	sb_n.content_margin_right  = mg
	sb_n.content_margin_top    = 2.0
	sb_n.content_margin_bottom = 2.0

	var sb_f := sb_n.duplicate() as StyleBoxFlat
	sb_f.border_color = C_PRIMARY

	edit.add_theme_stylebox_override("normal",  sb_n)
	edit.add_theme_stylebox_override("focus",   sb_f)
	edit.add_theme_stylebox_override("read_only", sb_n)
	edit.add_theme_color_override("font_color",        C_TEXT)
	edit.add_theme_color_override("cursor_color",      C_PRIMARY)
	edit.add_theme_color_override("selection_color",   Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.35))
	edit.add_theme_font_size_override("font_size", 11)


# ---------------------------------------------------------------------------
# Commit callbacks
# ---------------------------------------------------------------------------

func _on_text_commit(text: String, path: String) -> void:
	if _updating_form:
		return
	_commit_field(path, text)


func _on_num_commit(value: float, path: String) -> void:
	if _updating_form:
		return
	_commit_field(path, value)


func _commit_field(path: String, value: Variant) -> void:
	if _model == null or _item_id.is_empty():
		return
	var parts := path.split("/")

	if parts.size() == 1:
		if _is_connection:
			_model.update_connection(_item_id, { parts[0]: value })
		else:
			_model.update_item(_item_id, { parts[0]: value })

	elif parts.size() == 2:
		if _is_connection:
			var conn := _model.get_connection(_item_id)
			if conn.is_empty():
				return
			var sub: Dictionary = (conn.get(parts[0], {}) as Dictionary).duplicate()
			sub[parts[1]] = value
			_model.update_connection(_item_id, { parts[0]: sub })
		else:
			var item := _model.get_item(_item_id)
			if item.is_empty():
				return
			var sub: Dictionary = (item.get(parts[0], {}) as Dictionary).duplicate()
			sub[parts[1]] = value
			_model.update_item(_item_id, { parts[0]: sub })
			# Propagate wattage changes back to the linked scene device so that
			# the power_consumers group reflects the user-edited value.
			if path == "specs/avg_watts" or path == "specs/max_watts":
				var sdev_path: String = str(sub.get("scene_device_path", ""))
				if not sdev_path.is_empty():
					var scene_node: Node = get_tree().root.get_node_or_null(NodePath(sdev_path))
					if scene_node != null and is_instance_valid(scene_node):
						var w := float(value)
						if scene_node.get("rated_power_watts") != null:
							scene_node.set("rated_power_watts", w)
						elif scene_node.get("wattage") != null:
							scene_node.set("wattage", w)
			if path == "specs/scene_device_path":
				var sdev: String = str(sub.get("scene_device_path", ""))
				if not sdev.is_empty():
					_model.update_item(_item_id, {"device_path": sdev})
			# Card preview camera / model changes → re-render snapshot.
			if path in ["specs/card_preview_yaw_deg", "specs/card_preview_pitch_deg",
					"specs/card_preview_dist_mult", "specs/model_id"]:
				if _preview_refresh_cb.is_valid():
					_preview_refresh_cb.call(_item_id)


# ---------------------------------------------------------------------------
# Load automation (HA-style → AutomationEngine + export)
# ---------------------------------------------------------------------------

func _toast(msg: String) -> void:
	if _toast_cb.is_valid():
		_toast_cb.call(msg)


func _get_automation_engine() -> Node:
	var tr := get_tree()
	if tr == null:
		return null
	return tr.root.get_node_or_null("AutomationEngine")


## Top-level automation section - sim/gameplay first. WHEN / IF / THEN mirrors
## Home Assistant so future LIVE export stays 1:1, but no HA entity is required.
func _build_load_automation_section(item: Dictionary) -> void:
	_migrate_legacy_automation_if_needed(item)

	var pre_specs: Dictionary = item.get("specs", {}) as Dictionary
	var rule_count: int = (pre_specs.get("graph_automations", []) as Array).size()
	_section(I18n.f("Automation ({rule_count})", {"rule_count": "%d" % rule_count}) if rule_count > 0 else "Automation")
	if str(item.get("type", "")) == "controller":
		_hint_label("Turn on / Turn off here switch the site's inverter: off saves its idle draw and drops every AC load. The battery keeps feeding DC loads.")
	else:
		_hint_label("Rules run in the simulation. Pick Upstream/Downstream nodes for fill levels and on/off states. Link Home Assistant later under Advanced if you want a live twin.")

	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var autos: Array = (specs.get("graph_automations", []) as Array)

	# Sync the engine with whatever is on the spec so rules actually fire
	# after inspecting (and after loading a saved game).
	_sync_engine_from_specs(item, autos)

	# The WHEN / IF / THEN cards (scenes/ui/automation_card_editor.gd, shared
	# with the designers). Edits commit through _commit_autos; a layout change
	# rebuilds the whole form, which makes a fresh editor from the model.
	var ed: VBoxContainer = _AUTO_CARD_EDITOR.new()
	ed.set("expanded", _auto_expanded)
	ed.set("id_factory", _generate_auto_id)
	ed.connect("automations_changed", _commit_autos)
	ed.connect("rebuild_requested", _rebuild_current_item)
	ed.connect("automation_removed", _on_auto_removed)
	ed.connect("push_requested", _on_push_auto_pressed)
	ed.connect("ab_requested", _on_auto_ab_requested)
	ed.connect("message", _toast)
	ed.call("setup", _get_autos(), _automation_provider())
	_form_vbox.add_child(ed)

	# Optional HA export / entity mapping - secondary, not required for gameplay.
	if _advanced_section("auto_ha", "Advanced · Home Assistant link",
			"Optional - map this load to an HA entity and push rules for LIVE mode"):
		_hint_label("Only needed when mirroring this load to a real Home Assistant entity. Simulation automations work without it.")
		_build_ha_entity_row(item)


## What the inspector's automation cards can read and drive: the global
## sensors, this load's upstream / downstream neighbours, and (set_value) the
## load's own number entity when its HA link is one.
func _automation_provider() -> Dictionary:
	return {
		"numeric": _numeric_signal_options,
		"states": _state_entity_options,
		"state_values": _state_value_options,
		"settable": _settable_value_options,
		"action_kinds": ["scene_node", "delay", "set_value"],
		"action_labels": {"scene_node": "Turn this load on/off/toggle"},
		"templates": _TEMPLATES,
	}


## set_value targets offered in the THEN menu (the editor adds "Custom").
func _settable_value_options() -> Array:
	var opts: Array = []
	var it := _model.get_item(_item_id) if _model != null else {}
	var eid := str((it.get("specs", {}) as Dictionary).get("ha_entity_id", "")).strip_edges()
	if eid.begins_with("number.") or eid.begins_with("input_number."):
		opts.append({"label": I18n.f("This load: {eid}", {"eid": eid}), "key": eid})
	return opts


func _on_auto_removed(auto_id: String) -> void:
	var eng := _get_automation_engine()
	if eng != null and eng.has_method("unregister_automation"):
		eng.call("unregister_automation", auto_id)


## A / B: this world against a fork of it without this automation, over the
## next week (Main.ab_test_automation → ⧉ Compare, A vs B).
func _on_auto_ab_requested(auto_id: String) -> void:
	var main := get_tree().current_scene if get_tree() != null else null
	if main != null and main.has_method("ab_test_automation"):
		main.call("ab_test_automation", _item_id, auto_id)


## HA entity_id field (per load). Applied to every scene-node action on export.
func _build_ha_entity_row(item: Dictionary) -> void:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)

	var lbl := Label.new()
	lbl.text = "HA entity"
	lbl.custom_minimum_size = Vector2(70, 0)
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.add_theme_font_size_override("font_size", 11)
	row.add_child(lbl)

	var ed := LineEdit.new()
	ed.placeholder_text = "light.path_lights  (optional)"
	ed.text = str(specs.get("ha_entity_id", ""))
	ed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_edit(ed, false)
	var commit_fn := func() -> void:
		var it := _model.get_item(_item_id)
		if it.is_empty():
			return
		var sp: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
		sp["ha_entity_id"] = ed.text.strip_edges()
		_model.update_item(_item_id, {"specs": sp})
		# Re-register so SceneNodeActions pick up the new entity_id.
		var autos2: Array = (sp.get("graph_automations", []) as Array)
		_sync_engine_from_specs(_model.get_item(_item_id), autos2)
	ed.text_submitted.connect(func(_t: String) -> void: commit_fn.call())
	ed.focus_exited.connect(commit_fn)
	row.add_child(ed)

	_form_vbox.add_child(_wrap_margin(row, 12, 4))


## Global sensors + upstream/downstream graph neighbors for numeric triggers.
func _numeric_signal_options() -> Array:
	var opts: Array = [
		{"label": "Battery SOC %", "key": "sensor.battery_level"},
		{"label": "Solar power (W)", "key": "sensor.solar_power"},
		{"label": "Load power (W)", "key": "sensor.load_power"},
		{"label": "Outdoor temperature (°C)", "key": AutomationSim.OUTDOOR_TEMP_KEY},
	]
	for n: Dictionary in _iter_graph_neighbors():
		var nid: String = str(n.get("id", ""))
		var nname: String = str(n.get("name", nid))
		var dir: String = str(n.get("dir", ""))
		var ity: String = str(n.get("type", ""))
		if ity == "resource":
			opts.append({
				"label": I18n.f("{dir}: {nname} fill %", {"dir": dir, "nname": nname}),
				"key": "tank.%s.level" % nid,
			})
	opts.append({"label": "Custom (HA entity…)", "key": "__custom__"})
	return opts


## Upstream/downstream + custom entity for state triggers/conditions.
func _state_entity_options() -> Array:
	var opts: Array = []
	for n: Dictionary in _iter_graph_neighbors():
		var nid: String = str(n.get("id", ""))
		var nname: String = str(n.get("name", nid))
		var dir: String = str(n.get("dir", ""))
		var ity: String = str(n.get("type", ""))
		if ity == "resource":
			opts.append({
				"label": I18n.f("{dir}: {nname} (tank)", {"dir": dir, "nname": nname}),
				"key": "tank.%s" % nid,
			})
		elif ity in ["processor", "appliance", "acload"]:
			opts.append({
				"label": "%s: %s" % [dir, nname],
				"key": "node.%s" % nid,
			})
	opts.append({"label": "Custom (HA / device id…)", "key": "__custom__"})
	return opts


## Suggested to-state / match-state values for a selected entity key.
func _state_value_options(entity_id: String) -> Array:
	if entity_id.begins_with("tank."):
		return [
			{"label": "OK (not overflowing)", "key": "ok"},
			{"label": "Overflowing", "key": "overflow"},
		]
	if entity_id.begins_with("node."):
		return [
			{"label": "On", "key": "on"},
			{"label": "Off", "key": "off"},
			{"label": "Starved", "key": "starved"},
			{"label": "Blocked", "key": "blocked"},
		]
	return [
		{"label": "On", "key": "on"},
		{"label": "Off", "key": "off"},
	]


## Immediate upstream/downstream graph neighbors of the inspected item.
## Returns [{id, name, type, dir}] where dir is "Upstream" or "Downstream".
func _iter_graph_neighbors() -> Array:
	var out: Array = []
	if _model == null or _item_id.is_empty():
		return out
	var seen: Dictionary = {}
	for conn: Dictionary in _model.connections:
		var src := str(conn.get("source_item_id", ""))
		var tgt := str(conn.get("target_item_id", ""))
		var other := ""
		var dir := ""
		if src == _item_id:
			other = tgt
			dir = "Downstream"
		elif tgt == _item_id:
			other = src
			dir = "Upstream"
		else:
			continue
		if other.is_empty() or seen.has(other):
			continue
		seen[other] = true
		var it := _model.get_item(other)
		if it.is_empty():
			continue
		var specs: Dictionary = it.get("specs", {}) as Dictionary
		out.append({
			"id": other,
			"name": str(specs.get("name", other)),
			"type": str(it.get("type", "")),
			"dir": dir,
		})
	return out


# ---------------------------------------------------------------------------
# Automation presets (the card editor's "+ Preset..." menu)
# ---------------------------------------------------------------------------

## Popup menu of pre-defined "standard" automation templates.
const _TEMPLATES := [
	{
		"label": "☀ Sunset ON  /  Sunrise OFF  (lights)",
		"specs": [
			{"alias": "On at sunset",
			 "triggers":   [{"kind": "sun", "event": "sunset",  "offset_hours": 0.0}],
			 "conditions": [],
			 "actions":    [{"kind": "scene_node", "command": "turn_on"}]},
			{"alias": "Off at sunrise",
			 "triggers":   [{"kind": "sun", "event": "sunrise", "offset_hours": 0.0}],
			 "conditions": [],
			 "actions":    [{"kind": "scene_node", "command": "turn_off"}]},
		],
	},
	{
		"label": "☀ On at sunset",
		"specs": [
			{"alias": "On at sunset",
			 "triggers":   [{"kind": "sun", "event": "sunset", "offset_hours": 0.0}],
			 "conditions": [],
			 "actions":    [{"kind": "scene_node", "command": "turn_on"}]},
		],
	},
	{
		"label": "☾ Off at sunrise",
		"specs": [
			{"alias": "Off at sunrise",
			 "triggers":   [{"kind": "sun", "event": "sunrise", "offset_hours": 0.0}],
			 "conditions": [],
			 "actions":    [{"kind": "scene_node", "command": "turn_off"}]},
		],
	},
	{
		"label": "☀ Solar dump load  (ON >99% SOC / OFF <95%)",
		"specs": [
			{"alias": "Solar dump: on above 99% battery",
			 "triggers":   [{"kind": "numeric", "entity_id": "sensor.battery_level", "above": 99.0}],
			 "conditions": [],
			 "actions":    [{"kind": "scene_node", "command": "turn_on"}]},
			{"alias": "Solar dump: off below 95% battery",
			 "triggers":   [{"kind": "numeric", "entity_id": "sensor.battery_level", "below": 95.0}],
			 "conditions": [],
			 "actions":    [{"kind": "scene_node", "command": "turn_off"}]},
		],
	},
	{
		"label": "🔋 On above 80% SOC  /  Off below 20%",
		"specs": [
			{"alias": "On above 80% battery",
			 "triggers":   [{"kind": "numeric", "entity_id": "sensor.battery_level", "above": 80.0}],
			 "conditions": [],
			 "actions":    [{"kind": "scene_node", "command": "turn_on"}]},
			{"alias": "Off below 20% battery",
			 "triggers":   [{"kind": "numeric", "entity_id": "sensor.battery_level", "below": 20.0}],
			 "conditions": [],
			 "actions":    [{"kind": "scene_node", "command": "turn_off"}]},
		],
	},
	{
		"label": "🔋↓ Load shedding - off below 20% SOC",
		"specs": [
			{"alias": "Off below 20% battery",
			 "triggers":   [{"kind": "numeric", "entity_id": "sensor.battery_level", "below": 20.0}],
			 "conditions": [],
			 "actions":    [{"kind": "scene_node", "command": "turn_off"}]},
		],
	},
	{
		"label": "⏰ On at 18:00  /  Off at 23:00",
		"specs": [
			{"alias": "On at 18:00",
			 "triggers":   [{"kind": "time", "at_hour": 18.0}],
			 "conditions": [],
			 "actions":    [{"kind": "scene_node", "command": "turn_on"}]},
			{"alias": "Off at 23:00",
			 "triggers":   [{"kind": "time", "at_hour": 23.0}],
			 "conditions": [],
			 "actions":    [{"kind": "scene_node", "command": "turn_off"}]},
		],
	},
]


func _wrap_margin(ctrl: Control, h: int, v: int) -> MarginContainer:
	var mc := MarginContainer.new()
	mc.add_theme_constant_override("margin_left", h)
	mc.add_theme_constant_override("margin_right", h)
	mc.add_theme_constant_override("margin_top", v)
	mc.add_theme_constant_override("margin_bottom", v)
	mc.add_child(ctrl)
	return mc


func _on_push_auto_pressed(auto_id: String) -> void:
	var eng := _get_automation_engine()
	if eng == null or not eng.has_method("get_automation"):
		_toast("AutomationEngine not found")
		return
	var automation: Automation = eng.get_automation(auto_id) as Automation
	if automation == null:
		_toast("Automation not registered yet")
		return
	var pusher: RefCounted = _HA_PUSHER.new() as RefCounted
	var res: Dictionary = pusher.call("push", automation, get_tree()) as Dictionary
	_toast(str(res.get("message", "Done")))


# ---------------------------------------------------------------------------
# Spec <-> Automation resource conversion
# ---------------------------------------------------------------------------

## Create a working copy of the current item's automations array. Callers
## should pass the result back to `_commit_autos` when done mutating.
func _get_autos() -> Array:
	var it := _model.get_item(_item_id)
	if it.is_empty():
		return []
	var specs: Dictionary = it.get("specs", {}) as Dictionary
	return (specs.get("graph_automations", []) as Array).duplicate(true)


## Persist `autos` to the model's specs and refresh engine registrations.
func _commit_autos(autos: Array) -> void:
	var it := _model.get_item(_item_id)
	if it.is_empty():
		return
	var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
	specs["graph_automations"] = autos
	_model.update_item(_item_id, {"specs": specs})
	_sync_engine_from_specs(_model.get_item(_item_id), autos)


func _generate_auto_id() -> String:
	_auto_id_counter += 1
	var base := str(_item_id).replace(" ", "_")
	return "graph_autom_%s_%d_%d" % [base, Time.get_ticks_msec(), _auto_id_counter]


## One-time conversion from the legacy single-automation fields
## (graph_automation_id/alias + engine-stored Automation) to the new
## graph_automations array on the spec. Only writes to the model when there's
## actually something to migrate (avoids spurious undo entries on first-time
## inspection of loads that never had an automation).
func _migrate_legacy_automation_if_needed(item: Dictionary) -> void:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	if specs.has("graph_automations"):
		return
	var legacy_id: String = str(specs.get("graph_automation_id", ""))
	var has_legacy: bool = not legacy_id.is_empty() \
		or specs.has("automation_alias")
	if not has_legacy:
		# Nothing to migrate - don't touch the model.
		return
	var autos: Array = []
	if not legacy_id.is_empty():
		var eng := _get_automation_engine()
		if eng != null and eng.has_method("get_automation"):
			var aut: Automation = eng.get_automation(legacy_id) as Automation
			if aut != null:
				var spec := _automation_to_spec(aut)
				spec["id"] = legacy_id
				autos.append(spec)
	var new_specs: Dictionary = specs.duplicate(true)
	new_specs["graph_automations"] = autos
	new_specs.erase("graph_automation_id")
	new_specs.erase("automation_alias")
	_model.update_item(_item_id, {"specs": new_specs})


## Re-register all automations on this load in the engine, using the current
## HA entity id and device path from the item. Call after any spec change.
func _sync_engine_from_specs(item: Dictionary, autos: Array) -> void:
	var eng := _get_automation_engine()
	if eng == null or not eng.has_method("register_automation"):
		return
	var device_path: String = item.get("device_path", "") as String
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	if str(item.get("type", "")) == "controller":
		device_path = inverter_switch_path(get_tree())
	var ha_entity: String = str(specs.get("ha_entity_id", "")).strip_edges()
	for s in autos:
		var spec: Dictionary = s as Dictionary
		var aid: String = str(spec.get("id", ""))
		if aid.is_empty():
			continue
		if eng.has_method("unregister_automation"):
			eng.call("unregister_automation", aid)
		var aut := _spec_to_automation(spec, aid, device_path, ha_entity)
		if aut != null:
			eng.call("register_automation", aut)


## The site inverter switch a controller's rules drive (SystemGraphView's
## InverterSwitch child), or "" before the view exists.
static func inverter_switch_path(tree: SceneTree) -> String:
	if tree == null:
		return ""
	var gv: Node = ServiceLocator.graph()
	if gv == null:
		var scene := tree.current_scene
		gv = scene.get_node_or_null("UILayer/SystemGraphView") if scene != null else null
	var sw: Node = gv.get_node_or_null("InverterSwitch") if gv != null else null
	return str(sw.get_path()) if sw != null else ""


## Public helper so SystemGraphView can re-register all automations on a
## freshly deserialized model (e.g. after loading a save). Walks all items
## and re-syncs any with a graph_automations array.
func sync_all_load_automations(mdl: GraphModel) -> void:
	if mdl == null:
		return
	for it: Dictionary in mdl.items:
		var specs: Dictionary = it.get("specs", {}) as Dictionary
		var autos: Array = specs.get("graph_automations", []) as Array
		if autos.is_empty():
			continue
		_sync_engine_from_specs(it, autos)


## Public helper so SystemGraphView can unregister all automations belonging
## to a graph item BEFORE removing it from the model. Prevents stale
## automation entries in the engine from firing after the item is gone.
func unregister_item_automations(item: Dictionary) -> void:
	if item.is_empty():
		return
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var autos: Array = specs.get("graph_automations", []) as Array
	if autos.is_empty():
		return
	var eng := _get_automation_engine()
	if eng == null or not eng.has_method("unregister_automation"):
		return
	for s: Variant in autos:
		var aid: String = str((s as Dictionary).get("id", ""))
		if not aid.is_empty():
			eng.call("unregister_automation", aid)


func _spec_to_automation(spec: Dictionary, auto_id: String,
		device_path: String, ha_entity_id: String) -> Automation:
	var aut := Automation.new()
	aut.automation_id = auto_id
	aut.alias = str(spec.get("alias", "Automation"))
	aut.enabled = bool(spec.get("enabled", true))
	aut.mode = "single"
	for ts in (spec.get("triggers", []) as Array):
		var trg := _spec_to_trigger(ts as Dictionary)
		if trg != null:
			aut.triggers.append(trg)
	for cs in (spec.get("conditions", []) as Array):
		var cnd := _spec_to_condition(cs as Dictionary)
		if cnd != null:
			aut.conditions.append(cnd)
	for ac in (spec.get("actions", []) as Array):
		var act := _spec_to_action(ac as Dictionary, device_path, ha_entity_id)
		if act != null:
			aut.actions.append(act)
	return aut


func _spec_to_trigger(s: Dictionary) -> AutomationTrigger:
	match str(s.get("kind", "time")):
		"time":
			var tt := TimeTrigger.new()
			tt.at_hour = float(s.get("at_hour", 12.0))
			return tt
		"sun":
			var sr := SunTrigger.new()
			sr.event = (SunTrigger.SunEvent.SUNRISE
				if str(s.get("event", "sunset")) == "sunrise"
				else SunTrigger.SunEvent.SUNSET)
			sr.offset_hours = float(s.get("offset_hours", 0.0))
			return sr
		"numeric":
			var nt := NumericStateTrigger.new()
			nt.entity_id = str(s.get("entity_id", "sensor.battery_level"))
			nt.above = float(s.get("above", -INF)) if s.has("above") and s.get("above") != null else -INF
			nt.below = float(s.get("below", INF))  if s.has("below") and s.get("below") != null else  INF
			return nt
		"state":
			var st := StateTrigger.new()
			st.entity_id  = str(s.get("entity_id", ""))
			st.to_state   = str(s.get("to_state", ""))
			st.from_state = str(s.get("from_state", ""))
			return st
	return null


func _spec_to_condition(s: Dictionary) -> AutomationCondition:
	match str(s.get("kind", "time")):
		"time":
			var tc := TimeCondition.new()
			tc.after_hour  = float(s.get("after_hour", 0.0))
			tc.before_hour = float(s.get("before_hour", 24.0))
			return tc
		"numeric":
			var nc := NumericStateCondition.new()
			nc.entity_id = str(s.get("entity_id", "sensor.battery_level"))
			nc.above = float(s.get("above", -INF)) if s.has("above") and s.get("above") != null else -INF
			nc.below = float(s.get("below", INF))  if s.has("below") and s.get("below") != null else  INF
			return nc
		"sun":
			var sc := SunCondition.new()
			sc.sun_state = (SunCondition.SunState.ABOVE_HORIZON
				if str(s.get("state", "above_horizon")) == "above_horizon"
				else SunCondition.SunState.BELOW_HORIZON)
			return sc
		"state":
			var st := StateCondition.new()
			st.entity_id = str(s.get("entity_id", ""))
			var states: Array = s.get("states", []) as Array
			var states_s: Array[String] = []
			for ss in states:
				states_s.append(str(ss))
			st.states = states_s
			return st
	return null


func _spec_to_action(s: Dictionary, device_path: String, ha_entity_id: String) -> AutomationAction:
	match str(s.get("kind", "scene_node")):
		"scene_node":
			var sn := SceneNodeAction.new()
			sn.node_path = device_path
			sn.ha_entity_id = ha_entity_id
			sn.target = str(s.get("target", ""))
			match str(s.get("command", "turn_on")):
				"turn_off":
					sn.command = SceneNodeAction.NodeCommand.TURN_OFF
				"toggle":
					sn.command = SceneNodeAction.NodeCommand.TOGGLE
				_:
					sn.command = SceneNodeAction.NodeCommand.TURN_ON
			return sn
		"set_value":
			var eid := str(s.get("entity_id", "")).strip_edges()
			if eid.is_empty():
				return null
			return ServiceAction.make_set_value(eid, float(s.get("value", 0.0)))
		"delay":
			var d := DelayAction.new()
			d.delay_seconds = float(s.get("delay_seconds", 5.0))
			return d
	return null


func _automation_to_spec(aut: Automation) -> Dictionary:
	var trigs: Array = []
	for t in aut.triggers:
		trigs.append(_trigger_to_spec(t))
	var conds: Array = []
	for c in aut.conditions:
		conds.append(_condition_to_spec(c))
	var acts: Array = []
	for a in aut.actions:
		acts.append(_action_to_spec(a))
	return {
		"id":         aut.automation_id,
		"alias":      aut.alias,
		"enabled":    aut.enabled,
		"triggers":   trigs,
		"conditions": conds,
		"actions":    acts,
	}


func _trigger_to_spec(t: AutomationTrigger) -> Dictionary:
	if t is TimeTrigger:
		return {"kind": "time", "at_hour": (t as TimeTrigger).at_hour}
	if t is SunTrigger:
		var st := t as SunTrigger
		return {"kind": "sun",
			"event": ("sunrise" if st.event == SunTrigger.SunEvent.SUNRISE else "sunset"),
			"offset_hours": st.offset_hours}
	if t is NumericStateTrigger:
		var nt := t as NumericStateTrigger
		var d: Dictionary = {"kind": "numeric", "entity_id": nt.entity_id}
		if nt.above > -INF:
			d["above"] = nt.above
		if nt.below < INF:
			d["below"] = nt.below
		return d
	if t is StateTrigger:
		var sr := t as StateTrigger
		return {"kind": "state", "entity_id": sr.entity_id,
			"to_state": sr.to_state, "from_state": sr.from_state}
	return {"kind": "time", "at_hour": 12.0}


func _condition_to_spec(c: AutomationCondition) -> Dictionary:
	if c is TimeCondition:
		var tc := c as TimeCondition
		return {"kind": "time", "after_hour": tc.after_hour, "before_hour": tc.before_hour}
	if c is NumericStateCondition:
		var nc := c as NumericStateCondition
		var d: Dictionary = {"kind": "numeric", "entity_id": nc.entity_id}
		if nc.above > -INF:
			d["above"] = nc.above
		if nc.below < INF:
			d["below"] = nc.below
		return d
	if c is SunCondition:
		var sc := c as SunCondition
		return {"kind": "sun",
			"state": ("above_horizon" if sc.sun_state == SunCondition.SunState.ABOVE_HORIZON else "below_horizon")}
	if c is StateCondition:
		var stc := c as StateCondition
		var states_out: Array = []
		for s in stc.states:
			states_out.append(s)
		return {"kind": "state", "entity_id": stc.entity_id, "states": states_out}
	return {"kind": "time", "after_hour": 0.0, "before_hour": 24.0}


func _action_to_spec(a: AutomationAction) -> Dictionary:
	if a is SceneNodeAction:
		var sn := a as SceneNodeAction
		var cmd := "turn_on"
		match sn.command:
			SceneNodeAction.NodeCommand.TURN_OFF:
				cmd = "turn_off"
			SceneNodeAction.NodeCommand.TOGGLE:
				cmd = "toggle"
		var out := {"kind": "scene_node", "command": cmd}
		if not sn.target.is_empty():
			out["target"] = sn.target
		return out
	if a is ServiceAction and (a as ServiceAction).is_set_value():
		var sv := a as ServiceAction
		return {"kind": "set_value", "entity_id": str(sv.arguments[0]), "value": float(sv.arguments[1])}
	if a is DelayAction:
		return {"kind": "delay", "delay_seconds": (a as DelayAction).delay_seconds}
	return {"kind": "scene_node", "command": "turn_on"}


## Resyncs the current processor's dangling/ghost I/O tank containers (name +
## kind) to match a just-committed port edit. No-op if SystemGraphView hasn't
## injected the callback or nothing is selected.
func _sync_ghost_containers() -> void:
	if _ghost_sync_cb.is_valid() and not _item_id.is_empty():
		_ghost_sync_cb.call(_item_id)


## Ask the inspector to rebuild itself for the currently-selected load item.
func _rebuild_current_item() -> void:
	if _model == null or _item_id.is_empty() or _is_connection:
		return
	var it := _model.get_item(_item_id)
	if it.is_empty():
		return
	_rebuild_for_item(it)


# ---------------------------------------------------------------------------
# Home Assistant entity linking (panel / battery / controller)
# ---------------------------------------------------------------------------

## Live-twin fields per node type: HaTargets.ITEM_FIELDS (core/ha/ha_targets.gd).


func _build_processor_energy_picker(specs: Dictionary) -> void:
	ResourceKinds.new().migrate_processor_specs(specs)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = "Energy Input"
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.custom_minimum_size.x = 120.0
	row.add_child(lbl)
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var options: Array = [
		{"id": "ac", "label": "Electric (AC - top port)"},
		{"id": "thermal", "label": "Thermal (top port)"},
		{"id": "mechanical", "label": "Mechanical (top port)"},
		{"id": "", "label": "None (no energy port)"},
	]
	var current: String = str(specs.get("energy_source", "ac"))
	var sel := 0
	for oi: int in options.size():
		var od: Dictionary = options[oi] as Dictionary
		opt.add_item(str(od.get("label", "")), oi)
		if str(od.get("id", "")) == current:
			sel = oi
	opt.select(sel)
	opt.item_selected.connect(func(idx: int) -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		var item := _model.get_item(_item_id)
		var sub: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
		sub["energy_source"] = str((options[idx] as Dictionary).get("id", ""))
		_model.update_item(_item_id, {"specs": sub})
	)
	row.add_child(opt)
	_form_vbox.add_child(row)


## Precious Plastic sheet press: thickness setpoint + cycle telemetry
## (SystemGraphView._tick_graph_pp_sheet_press / PpSheetPressSource).
func _build_pp_sheet_press_section(specs: Dictionary) -> void:
	_num_field("Sheet Thickness (mm)", specs.get("sheet_thickness_mm", 8.0),
			"specs/sheet_thickness_mm", 5.0, 20.0, 0.5)
	_num_field("Peak Heater Power (W)", specs.get("peak_watts", 5000.0),
			"specs/peak_watts", 1000.0, 15000.0, 100.0)
	_num_field("Z Stroke (m)", specs.get("z_stroke_m", 0.12),
			"specs/z_stroke_m", 0.02, 0.5, 0.01)
	var auto_row := HBoxContainer.new()
	auto_row.add_theme_constant_override("separation", 8)
	var auto_lbl := Label.new()
	auto_lbl.text = "Auto-cycle"
	auto_lbl.add_theme_color_override("font_color", C_TEXT_S)
	auto_lbl.custom_minimum_size.x = 120.0
	auto_row.add_child(auto_lbl)
	var auto_cb := CheckButton.new()
	auto_cb.button_pressed = bool(specs.get("auto_cycle", true))
	auto_cb.focus_mode = Control.FOCUS_NONE
	auto_cb.toggled.connect(func(on: bool) -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		var item := _model.get_item(_item_id)
		var sub: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
		sub["auto_cycle"] = on
		_model.update_item(_item_id, {"specs": sub})
	)
	auto_row.add_child(auto_cb)
	_form_vbox.add_child(auto_row)

	# Preview mass / cycle from the pure physics helper.
	var thick := float(specs.get("sheet_thickness_mm", 8.0))
	var job := _PpSheetPressSource.derive_job(specs)
	_readonly_field("Sheet mass", I18n.f("{material_kg} kg (1 m² × {thick} mm)", {"material_kg": "%.2f" % (float(job.get("material_kg", 0.0))), "thick": "%.1f" % thick}))
	_readonly_field("Cycle time", I18n.f("{duration_hr} min  (melt {melt_hr} + cool {cool_hr})", {"duration_hr": "%.0f" % (float(job.get("duration_hr", 0.0)) * 60.0), "melt_hr": "%.0f" % (float(job.get("melt_hr", 0.0)) * 60.0), "cool_hr": "%.0f" % (float(job.get("cool_hr", 0.0)) * 60.0)}))
	_readonly_field("Throughput", I18n.f("{throughput_kg_h} kg/h  ·  ~{avg_kwh_per_h} kWh/h avg", {"throughput_kg_h": "%.1f" % (float(job.get("throughput_kg_h", 0.0))), "avg_kwh_per_h": "%.1f" % (float(job.get("avg_kwh_per_h", 0.0)))}))
	var daily_note := str(specs.get("daily_note", ""))
	if not daily_note.is_empty():
		_readonly_field("Daily design", daily_note)

	_section("Live Press")
	var phase := str(specs.get("job_phase", "idle"))
	var prog := float(specs.get("job_progress", 0.0))
	_readonly_field("Phase", "%s  (%.0f%%)" % [phase, prog * 100.0])
	_readonly_field("Live draw", "%.0f W" % float(specs.get("watts", 0.0)))
	_readonly_field("Sheets pressed", "%d" % int(specs.get("sheets_pressed_total", 0)))

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 8)
	var start_btn := Button.new()
	start_btn.text = "Press sheet"
	start_btn.focus_mode = Control.FOCUS_NONE
	start_btn.disabled = bool(specs.get("job_active", false))
	start_btn.pressed.connect(func():
		var v := _machine_view()
		if v != null and v.has_method("start_pp_sheet_press_job"):
			v.call("start_pp_sheet_press_job", _item_id)
			_rebuild_current_item()
	)
	btn_row.add_child(start_btn)
	var cancel_btn := Button.new()
	cancel_btn.text = "Cancel"
	cancel_btn.focus_mode = Control.FOCUS_NONE
	cancel_btn.disabled = not bool(specs.get("job_active", false))
	cancel_btn.pressed.connect(func():
		var v := _machine_view()
		if v != null and v.has_method("cancel_pp_sheet_press_job"):
			v.call("cancel_pp_sheet_press_job", _item_id)
			_rebuild_current_item()
	)
	btn_row.add_child(cancel_btn)
	_form_vbox.add_child(btn_row)
	var inv_btn := Button.new()
	inv_btn.text = "Open Inventory…"
	inv_btn.focus_mode = Control.FOCUS_NONE
	inv_btn.pressed.connect(func():
		var v := _machine_view()
		if v != null and v.has_method("open_inventory_panel"):
			v.call("open_inventory_panel")
	)
	_form_vbox.add_child(inv_btn)

	_build_sheet_recipe_picker(specs)


## Precious Plastic beam extruder: cut length + live extrusion telemetry
## (SystemGraphView._tick_graph_pp_extruder / PpBeamExtruderSource).
func _build_pp_beam_extruder_section(specs: Dictionary) -> void:
	_num_field("Power Draw (W)", specs.get("watts", 1200.0), "specs/watts", 0, 20000, 10.0)
	_num_field("Flake Rate (kg/h)", specs.get("flake_kg_h", 5.0), "specs/flake_kg_h", 0.1, 50.0, 0.1)
	_num_field("kg per metre", specs.get("kg_per_m", 1.17), "specs/kg_per_m", 0.1, 20.0, 0.01)
	_num_field("Cut Length (m)", specs.get("cut_length_m", 2.0), "specs/cut_length_m", 0.1, 20.0, 0.05)
	_text_field("Part id", specs.get("job_part_id", "dome_beam"), "specs/job_part_id")
	_text_field("Part label", specs.get("job_part_label", "Recycled Plastic Beam"), "specs/job_part_label")
	var daily_note := str(specs.get("daily_note", ""))
	if not daily_note.is_empty():
		_readonly_field("Daily design", daily_note)

	_section("Live Extrusion")
	_pp_ext_rate_lbl = _live_readonly_field("Extrude rate", "")
	_pp_ext_stick_lbl = _live_readonly_field("Current stick", "")
	_pp_ext_cuts_lbl = _live_readonly_field("Beams cut", "")
	_update_pp_extruder_live_labels(specs)
	var inv_btn := Button.new()
	inv_btn.text = "Open Inventory…"
	inv_btn.focus_mode = Control.FOCUS_NONE
	inv_btn.pressed.connect(func():
		var v := _machine_view()
		if v != null and v.has_method("open_inventory_panel"):
			v.call("open_inventory_panel")
	)
	_form_vbox.add_child(inv_btn)


func current_item_id() -> String:
	return _item_id


## Called by SystemGraphView each extruder poll while this node is selected.
func refresh_pp_extruder_live() -> void:
	if _model == null or _item_id.is_empty():
		return
	var item := _model.get_item(_item_id)
	if item.is_empty():
		return
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	if str(specs.get("role", "")) != "pp_beam_extruder":
		return
	_update_pp_extruder_live_labels(specs)


func _live_readonly_field(label: String, initial: String) -> Label:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var key := Label.new()
	key.text = label
	key.add_theme_color_override("font_color", C_TEXT_S)
	key.custom_minimum_size.x = 120.0
	row.add_child(key)
	var val := Label.new()
	val.text = initial
	val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	val.add_theme_color_override("font_color", C_TEXT)
	row.add_child(val)
	_form_vbox.add_child(row)
	return val


func _update_pp_extruder_live_labels(specs: Dictionary) -> void:
	var mph := float(specs.get("meters_per_hour", 0.0))
	if mph <= 0.0:
		var kg_h := float(specs.get("flake_kg_h", 5.0))
		var kg_m := maxf(float(specs.get("kg_per_m", 1.17)), 0.001)
		mph = kg_h / kg_m
	if _pp_ext_rate_lbl != null and is_instance_valid(_pp_ext_rate_lbl):
		_pp_ext_rate_lbl.text = "%.2f m/h" % mph
	if _pp_ext_stick_lbl != null and is_instance_valid(_pp_ext_stick_lbl):
		_pp_ext_stick_lbl.text = I18n.f("{extruded_length_m} m ({extrude_fill_fraction}% of cut)", {
			"extruded_length_m": "%.3f" % (float(specs.get("extruded_length_m", 0.0))),
			"extrude_fill_fraction": "%.0f" % (float(specs.get("extrude_fill_fraction", 0.0)) * 100.0),
		})
	if _pp_ext_cuts_lbl != null and is_instance_valid(_pp_ext_cuts_lbl):
		_pp_ext_cuts_lbl.text = "%d" % int(specs.get("beams_cut_total", 0))


## HomeBiogas 2.0 biodigester: feed mode / daily setpoint plus read-only live
## telemetry written each tick by SystemGraphView._tick_graph_biodigester (see
## power_system/sources/home_biogas_source.gd for the physics).
## Habitat: toggle individual-NPC simulation (needs + wayfinding to tagged
## spaces drive consumption) and show the live roster when running.
func _build_population_section(specs: Dictionary) -> void:
	_section("Population Simulation")
	var on := bool(specs.get("pop_driven", false))
	var row := _row_container()
	var h: HBoxContainer = row.get_child(0) as HBoxContainer
	h.add_child(_key_label("Simulated individuals"))
	var cb := CheckBox.new()
	cb.button_pressed = on
	cb.focus_mode = Control.FOCUS_NONE
	cb.tooltip_text = "Simulate each occupant as an NPC with needs (hunger, thirst, bladder, sleep) who walks to tagged spaces — consumption emerges from their activity instead of constant rates"
	cb.toggled.connect(func(v: bool) -> void:
		_commit_field("specs/pop_driven", v)
		_rebuild_current_item()
	)
	h.add_child(cb)
	_form_vbox.add_child(row)
	_build_provision_row(specs)
	if not on:
		_hint_label("Tag props or buildings as Restroom / Kitchen / Sleeping / Water Point (prop editor or Building Builder) so people have places to go.")
		return
	if not NpcDisplayPrefs.npcs_enabled():
		_readonly_field("Roster", "paused — NPCs switched off")
		_hint_label("Settings → NPC → \"Simulate & draw NPCs\" is off: the people are frozen and hidden, and this habitat bills its headcount at the classic constant rate. Switch it back on to resume them.")
		return
	var view := _find_owner_graph_view()
	var summ: Dictionary = view.call("npc_population_summary", _item_id) if view != null else {}
	if summ.is_empty():
		_readonly_field("Roster", "starting up…")
		return
	# Wayfinding state, so "why is everyone walking through that building" has
	# a visible answer while the grid is still baking.
	var nav: Dictionary = view.call("npc_nav_status") if view != null else {}
	match str(nav.get("state", "")):
		"baking":
			_readonly_field("Wayfinding", I18n.f("mapping the site… {progress}%", {"progress": "%d" % (int(float(nav.get("progress", 0.0)) * 100.0))}))
			_hint_label("People walk straight lines until the map is ready.")
		"ready":
			var doors := int(nav.get("doors", 0))
			_readonly_field("Wayfinding", I18n.f("ready — {cell_m} m grid{doors}", {"cell_m": "%d" % (int(float(nav.get("cell_m", 0.0)) * 100.0) / 100), "doors": ("  ·  %s" % UiText.count(doors, "doorway")) if doors > 0 else ""}))
	var here := int(summ.get("count", 0))
	var started := int(summ.get("initial_count", here))
	var gone := int(summ.get("departures", 0))
	# Everyone gone is a dead end the sim cannot recover from on its own, and
	# with nobody left there is no morale, no needs and no movement to read —
	# so say what happened, why, and how to restart, before anything else.
	if bool(summ.get("deserted", false)):
		_readonly_field("Roster", I18n.f("EMPTY — all {started} people have left", {"started": "%d" % started}))
		var cause := str(summ.get("departure_cause", ""))
		if not cause.is_empty():
			_readonly_field("They left because", _npc_cause_text(cause))
		_hint_label("Fix the cause first — a new group will walk out the same way. Then press Reset population.")
		_npc_reset_button()
		return
	_readonly_field("Roster", I18n.f("{here} of {started} present{gone}", {"here": "%d" % here, "started": "%d" % started, "gone": ("  (%d left)" % gone) if gone > 0 else ""}))
	# Morale is the headline number — mean band + the spread across bands.
	_readonly_field("Morale", "%s  (%d%%)" % [
			str(summ.get("morale_label", "—")),
			int(float(summ.get("mean_morale", 0.0)) * 100.0)])
	var bands: Array = summ.get("morale_bands", [])
	if bands.size() == NpcMorale.BANDS.size():
		var spread: PackedStringArray = PackedStringArray()
		for i in bands.size():
			if int(bands[i]) > 0:
				spread.append("%s ×%d" % [
					str((NpcMorale.BANDS[i] as Dictionary)["label"]), int(bands[i])])
		if not spread.is_empty():
			_readonly_field("Spread", ", ".join(spread))
	if bool(summ.get("collapsed", false)):
		_readonly_field("Status", "COLLAPSED — rebuild and win people back")
	else:
		var risk := float(summ.get("collapse_risk", 0.0))
		if risk >= 0.25:
			_readonly_field("Collapse risk", "%d%%%s" % [int(risk * 100.0),
					"  ⚠ unravelling" if risk >= NpcPopulationEngine.COLLAPSE_WARN_RISK else ""])
	# What is actually hurting them: blocked needs cost double morale.
	var blocked: Dictionary = summ.get("blocked", {})
	if not blocked.is_empty():
		var bparts: PackedStringArray = PackedStringArray()
		for k in blocked:
			bparts.append(I18n.f("{k} can't get {array}", {"k": "%d" % int(blocked[k]), "array": str((NpcAgent.ACTIVITY_WORDS.get(str(k), ["", str(k)]) as Array)[1])}))
		_readonly_field("Blocked on", ", ".join(bparts))
	var avg: Dictionary = summ.get("avg_needs", {})
	var worst: Dictionary = summ.get("worst_needs", {})
	for n in NpcAgent.NEEDS:
		_readonly_field(str(n).capitalize(),
				I18n.f("avg {avg}%  worst {worst}%", {"avg": "%d" % (int(float(avg.get(n, 0.0)) * 100.0)), "worst": "%d" % (int(float(worst.get(n, 0.0)) * 100.0))}))
	var acts: Dictionary = summ.get("activities", {})
	var parts: PackedStringArray = PackedStringArray()
	# Most people first, in words (the keys are "-> hunger", "queue bladder").
	var act_keys: Array = acts.keys()
	act_keys.sort_custom(func(a, b) -> bool: return int(acts[a]) > int(acts[b]))
	for k in act_keys:
		parts.append("%d %s" % [int(acts[k]), NpcAgent.activity_words(str(k))])
	if not parts.is_empty():
		_readonly_field("Doing", ", ".join(parts))
	# Spatial efficiency — what this layout costs the people living in it.
	var walk_m := float(summ.get("walk_distance_m", 0.0))
	if walk_m > 1.0:
		_section("Walking (today, per person)")
		_readonly_field("Distance", I18n.f("{walk_m} m  (+{walk_climb_m} m climb)", {"walk_m": "%.0f" % walk_m, "walk_climb_m": "%.0f" % (float(summ.get("walk_climb_m", 0.0)))}))
		_readonly_field("Energy", I18n.f("{walk_kcal} kcal — {walk}", {"walk_kcal": "%.0f" % (float(summ.get("walk_kcal", 0.0))), "walk": str(summ.get("walk_label", ""))}))
		_readonly_field("Day budget", I18n.f("{walk_overhead}% spent walking", {"walk_overhead": "%.1f" % (float(summ.get("walk_overhead", 0.0)) * 100.0)}))
		# Which space is misplaced, rather than just "the layout is bad".
		var per_need: Dictionary = summ.get("need_mean_m", {})
		var worst_need := ""
		var worst_m := 0.0
		for k in per_need:
			if float(per_need[k]) > worst_m:
				worst_m = float(per_need[k])
				worst_need = str(k)
		if not worst_need.is_empty():
			_readonly_field("Furthest trip", I18n.f("{worst_need} — {worst_m} m each way", {"worst_need": worst_need.capitalize(), "worst_m": "%.0f" % worst_m}))
			_hint_label("Move the %s closer to cut that." %
					SpaceTypes.label(str(SpaceTypes.NEED_TO_SPACE.get(worst_need, worst_need))))
	if float(avg.get("enrichment", 1.0)) > 0.5:
		_hint_label(I18n.f("Nobody is gathering. Tag a Fire Circle / Dance / Quiet / Craft space — morale cannot pass {baseline_ceiling}% without enrichment.", {"baseline_ceiling": "%d" % int(NpcMorale.BASELINE_CEILING * 100.0)}))
	_npc_reset_button()
	var routines_btn := Button.new()
	routines_btn.text = "Routines & chores…"
	routines_btn.pressed.connect(func() -> void:
		var v := _find_owner_graph_view()
		if v != null and v.has_method("open_npc_routines"):
			v.call("open_npc_routines", _item_id)
	)
	_form_vbox.add_child(routines_btn)


## Plain-language cause, matching the wording the departure toast uses.
static func _npc_cause_text(need: String) -> String:
	match need:
		"thirst": return "no water"
		"hunger": return "no food"
		"sleep": return "nowhere to sleep"
		"bladder": return "no sanitation"
	return "conditions here"


## Rebuild the roster. The only way back once everyone has walked out, since
## departures are permanent and a zero-agent engine ticks to nothing.
func _npc_reset_button() -> void:
	var btn := Button.new()
	btn.text = "Reset population"
	btn.tooltip_text = "Bring in a fresh group at full morale. Does not fix whatever drove the last one away."
	btn.pressed.connect(func() -> void:
		var v := _find_owner_graph_view()
		if v != null and v.has_method("npc_reset_population"):
			v.call("npc_reset_population", _item_id)
			_rebuild_current_item()
	)
	_form_vbox.add_child(btn)


func _find_owner_graph_view() -> Node:
	var n: Node = get_parent()
	while n != null and not n.has_method("npc_population_summary"):
		n = n.get_parent()
	return n


## Well Pump groundwater (F-053 3b). The preset carries NO recharge number: an
## empty field means this well shares the site's one budget (area x annual
## precipitation x the aridity class's recharge share, from the loaded weather
## archive); a typed value (L/h) is this well's own and goes to specs.recharge_lph.
## Below it: what all the wells pump, the recharge, and the drawdown when they
## pump more than comes back.
func _build_well_section(specs: Dictionary) -> void:
	_section("Groundwater")
	var gv := _find_owner_graph_view()
	var opts: Dictionary = {}
	if gv != null and gv.has_method("closure_opts"):
		opts = gv.call("closure_opts") as Dictionary
	var site: Dictionary = opts.get("site", {}) as Dictionary
	var site_known := float(site.get("area_m2", 0.0)) > 0.0 and site.has("precip_mm_yr") \
			and (site.has("aridity") or site.has("aridity_index"))
	var row := _row_container()
	var hbox: HBoxContainer = row.get_child(0)
	hbox.add_child(_key_label("Recharge (L/h)"))
	var edit := LineEdit.new()
	edit.text = ("%g" % float(specs["recharge_lph"])) if specs.has("recharge_lph") else ""
	if site_known:
		var site_lph := EnduranceGrade.default_recharge_lph(float(site["area_m2"]), float(site["precip_mm_yr"]),
				site.get("aridity", site.get("aridity_index", "")))
		edit.placeholder_text = I18n.f("site: {v}", {"v": "%.1f" % site_lph})
	else:
		edit.placeholder_text = I18n.t("site: unknown")
	edit.tooltip_text = I18n.t("Leave empty to share the site's recharge; type L/h to give this well its own")
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	edit.add_theme_font_size_override("font_size", 11)
	edit.add_theme_color_override("font_color", C_TEXT)
	_style_edit(edit, false)
	var commit := func(text: String) -> void:
		if _updating_form or _model == null:
			return
		var cur := _model.get_item(_item_id)
		if cur.is_empty():
			return
		var sp: Dictionary = (cur.get("specs", {}) as Dictionary).duplicate(true)
		var t := text.strip_edges()
		if t.is_empty():
			if not sp.has("recharge_lph"):
				return
			sp.erase("recharge_lph")
		elif t.is_valid_float():
			var v := maxf(t.to_float(), 0.0)
			if sp.has("recharge_lph") and float(sp["recharge_lph"]) == v:
				return
			sp["recharge_lph"] = v
		else:
			return
		_model.update_item(_item_id, {"specs": sp})
		_rebuild_current_item()
	edit.text_submitted.connect(commit)
	edit.focus_exited.connect(func() -> void: commit.call(edit.text))
	hbox.add_child(edit)
	_form_vbox.add_child(row)
	if _model == null:
		return
	var budget: Dictionary = ClosureMetrics._well_budget(_model, opts, 1.0)
	var keyed := false
	for it: Dictionary in _model.items:
		if EnduranceGrade.is_well(it) and (it.get("specs", {}) as Dictionary).has("recharge_lph"):
			keyed = true
			break
	for line in EnduranceText.well_lines(budget, site_known or keyed):
		_hint_label(str(line))


## The seal's air (F-053 3b): the live O2 %, CO2 ppm, RH, the leak and what the
## air contributes to endurance. Read-only, from the seal's own telemetry.
func _build_seal_section(item: Dictionary) -> void:
	_section("Sealed air")
	var gv := _find_owner_graph_view()
	var metrics: Dictionary = {}
	if gv != null and gv.has_method("compute_closure_metrics"):
		metrics = gv.call("compute_closure_metrics") as Dictionary
	var part := EnduranceText.seal_part(item, metrics)
	if part.is_empty():
		_hint_label(I18n.t("The air starts moving when the clock runs"))
		return
	for line in EnduranceText.seal_lines(part):
		_hint_label(str(line))


## A valve or pump in a line (FlowCtl): what it is doing and its few numbers.
func _build_flowctl_section(specs: Dictionary) -> void:
	var kind := FlowCtl.kind_of(specs)
	var unit := ResourceKinds.default_unit(str(specs.get("ctl_resource", "water")))
	_readonly_field("Carries", ResourceKinds.display_name(str(specs.get("ctl_resource", "water"))))
	_readonly_field("Now", FlowCtl.state_words(specs))
	_num_field(I18n.f("Full flow ({unit}/h)", {"unit": unit}), float(specs.get("max_rate", 0.0)), "specs/max_rate", 0, 1000000, 10.0)
	if bool(specs.get("throttle", false)):
		_num_field("Opening (0 to 1)", float(specs.get("open", 1.0)), "specs/open", 0.0, 1.0, 0.05)
	if kind == FlowCtl.KIND_PUMP:
		_num_field("Power draw (W)", float(specs.get("watts", 0.0)), "specs/watts", 0, 100000, 5.0)
		_num_field("Highest lift (m)", float(specs.get("max_lift_m", 0.0)), "specs/max_lift_m", 0, 500, 0.5)
		_readonly_field("Wiring", "Give it AC power, a store on its way in and a store on its way out.")
	else:
		_readonly_field("Wiring", "Put it between two stores. Water runs downhill through it; uphill needs a pump.")


func _build_biodigester_section(specs: Dictionary) -> void:
	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 8)
	var mode_lbl := Label.new()
	mode_lbl.text = "Feed Type"
	mode_lbl.add_theme_color_override("font_color", C_TEXT_S)
	mode_lbl.custom_minimum_size.x = 120.0
	mode_row.add_child(mode_lbl)
	var mode_opt := OptionButton.new()
	mode_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_opt.add_item("Food waste (max 6 L/day)", 0)
	mode_opt.add_item("Animal manure (max 15 L/day)", 1)
	var is_manure := str(specs.get("feed_mode", "food")).to_lower() == "manure"
	mode_opt.select(1 if is_manure else 0)
	mode_opt.item_selected.connect(func(idx: int) -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		var item := _model.get_item(_item_id)
		var sub: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
		var new_mode := "manure" if idx == 1 else "food"
		sub["feed_mode"] = new_mode
		var mode_max := float(sub.get("max_manure_l_day", 15.0)) if new_mode == "manure" \
				else float(sub.get("max_food_l_day", 6.0))
		sub["daily_feed_l"] = minf(float(sub.get("daily_feed_l", mode_max)), mode_max)
		var inputs: Array = (sub.get("inputs", []) as Array).duplicate(true)
		if not inputs.is_empty():
			var inp0: Dictionary = (inputs[0] as Dictionary).duplicate(true)
			inp0["kind"] = "manure" if new_mode == "manure" else "food_waste"
			inputs[0] = inp0
			sub["inputs"] = inputs
		_model.update_item(_item_id, {"specs": sub})
		_rebuild_current_item()
	)
	mode_row.add_child(mode_opt)
	_form_vbox.add_child(mode_row)

	var feed_max := float(specs.get("max_manure_l_day", 15.0)) if is_manure \
			else float(specs.get("max_food_l_day", 6.0))
	_num_field("Daily Feed (L)", specs.get("daily_feed_l", feed_max),
			"specs/daily_feed_l", 0.0, feed_max, 0.1)
	_num_field("CH₄ Fraction", specs.get("ch4_fraction", 0.625),
			"specs/ch4_fraction", 0.5, 0.75, 0.01)
	_readonly_field("Digester Volume", "%.0f L" % float(specs.get("digester_volume_l", 1200.0)))
	_readonly_field("Gas Storage", "%.0f L (%.2f m³)" % [
		float(specs.get("gas_storage_l", 700.0)),
		float(specs.get("gas_storage_l", 700.0)) / 1000.0])
	_readonly_field("Dimensions", I18n.f("{dim_l_cm} × {dim_w_cm} × {dim_h_cm} cm", {"dim_l_cm": "%.0f" % (float(specs.get("dim_l_cm", 210.0))), "dim_w_cm": "%.0f" % (float(specs.get("dim_w_cm", 115.0))), "dim_h_cm": "%.0f" % (float(specs.get("dim_h_cm", 130.0)))}))
	var daily_note := str(specs.get("daily_note", ""))
	if not daily_note.is_empty():
		_readonly_field("Daily design", daily_note)

	_section("Live Telemetry")
	_readonly_field("Ambient Temp", "%.1f °C" % float(specs.get("ambient_temp_c", 20.0)))
	_readonly_field("Temp Factor", "%.0f%%" % (float(specs.get("temp_factor", 1.0)) * 100.0))
	_readonly_field("Feed Load", I18n.f("{feed_fraction}% of max", {"feed_fraction": "%.0f" % ((float(specs.get("feed_fraction", 0.0)) * 100.0))}))
	_readonly_field("Biogas", I18n.f("{biogas_m3_h} m³/h ({biogas_m3_h_2} m³/day)", {"biogas_m3_h": "%.3f" % (float(specs.get("biogas_m3_h", 0.0))), "biogas_m3_h_2": "%.2f" % (float(specs.get("biogas_m3_day", float(specs.get("biogas_m3_h", 0.0)) * 24.0)))}))
	_readonly_field("Methane", I18n.f("{methane_m3_day} m³/day", {"methane_m3_day": "%.2f" % (float(specs.get("methane_m3_day", 0.0)))}))
	_readonly_field("Fertilizer", "%.2f L/h" % float(specs.get("fertilizer_lph", 0.0)))
	_readonly_field("Cooking Gas", I18n.f("~{cooking_hours_day} h/day (single burner)", {"cooking_hours_day": "%.1f" % (float(specs.get("cooking_hours_day", 0.0)))}))


## One line for where this turbine's head actually comes from.
func _hydro_source_sentence(specs: Dictionary) -> String:
	var feature := str(specs.get("water_feature_name", ""))
	var head := float(specs.get("live_head_m", NAN))
	if is_nan(head):
		head = float(specs.get("gross_head_m", NAN))
	var head_txt := "" if is_nan(head) else ", %.0f m" % head
	if feature.is_empty() and _model != null and not _item_id.is_empty():
		for conn_v in _model.connections_for_item(_item_id):
			var conn: Dictionary = conn_v
			var other_id := str(conn.get("source_item_id", ""))
			if other_id == _item_id:
				other_id = str(conn.get("target_item_id", ""))
			var other := _model.get_item(other_id)
			var name := str((other.get("specs", {}) as Dictionary).get("water_feature_name", ""))
			if not name.is_empty():
				feature = name
				break
	if not feature.is_empty():
		return I18n.f("This intake is using {feature}'s head{head}.", {"feature": feature, "head": head_txt})
	if not is_nan(float(specs.get("outlet_invert_m", NAN))):
		return I18n.f("Head is the routed pipe's drop{head}. Gross head follows it.", {"head": head_txt})
	if not is_nan(float(specs.get("gross_head_m", NAN))):
		return "Head is the Gross head field, not the terrain."
	return ""


## Wh per litre (or kilogram) on a processor, and how far that sits above
## the physical floor when the preset names one.
func _specific_energy_line(specs: Dictionary) -> String:
	var wh := float(specs.get("energy_wh_per_unit", 0.0))
	if wh <= 0.0:
		return ""
	var unit := ""
	for o_v in specs.get("outputs", []) as Array:
		var u := str((o_v as Dictionary).get("unit", ""))
		if u.begins_with("L"):
			unit = "L"
			break
		if u.begins_with("kg"):
			unit = "kg"
			break
	if unit.is_empty():
		return ""
	var shown := wh
	if str(specs.get("node_state", "")) == GraphNodeState.RUNNING \
			and float(specs.get("live_wh_per_unit", 0.0)) > 0.0:
		shown = float(specs.get("live_wh_per_unit"))
	var line := (I18n.f("{shown} Wh/{unit}", {"shown": "%.1f" % shown, "unit": unit})) if shown < 100.0 else (I18n.f("{shown} Wh/{unit}", {"shown": "%.0f" % shown, "unit": unit}))
	var floor := float(specs.get("energy_floor_wh_per_unit", 0.0))
	if floor > 0.0:
		line += I18n.f(" · {shown}% of the {value} Wh/{unit} floor", {"shown": "%d" % (int(round(100.0 * shown / floor))), "value": "%.0f" % floor, "unit": unit})
	return line


## Siphon micro-hydro: open Siphon Lab for levels; compact live telemetry here.
func _build_siphon_hydro_section(specs: Dictionary) -> void:
	var sentence := _hydro_source_sentence(specs)
	if not sentence.is_empty():
		_hint_label(sentence)
	var lab_btn := Button.new()
	lab_btn.text = "Open Hydro Lab…"
	lab_btn.tooltip_text = "Turbine kind, geometry, penstock, live RPM / power"
	lab_btn.pressed.connect(func() -> void:
		if _siphon_lab_cb.is_valid() and not _item_id.is_empty():
			_siphon_lab_cb.call(_item_id))
	_form_vbox.add_child(lab_btn)
	var run_row := _row_container()
	var run_hbox: HBoxContainer = run_row.get_child(0)
	run_hbox.add_child(_key_label("Running"))
	var run_cb := CheckBox.new()
	run_cb.button_pressed = not bool(specs.get(HydroSource.SPEC_OFF, false))
	run_cb.tooltip_text = "Untick to close the turbine's valve: no water, no power. Double-clicking the node does the same."
	run_cb.size_flags_horizontal = Control.SIZE_SHRINK_END
	run_cb.toggled.connect(func(on: bool) -> void:
		if _updating_form or _item_id.is_empty() or not _hydro_off_cb.is_valid():
			return
		_hydro_off_cb.call(_item_id, not on))
	run_hbox.add_child(run_cb)
	_form_vbox.add_child(run_row)
	var kind := str(specs.get("turbine_kind", "siphon"))
	_turbine_kind_field("Turbine kind", kind, "specs/turbine_kind")
	var has_penstock := bool(HydroSource.kind_meta(kind).get("has_penstock", false))
	_num_field("Intake Ø (mm)", specs.get("intake_diameter_mm", 150.0),
			"specs/intake_diameter_mm", 50.0, 400.0, 5.0)
	_num_field("Outlet Ø (mm)", specs.get("outlet_diameter_mm", 200.0),
			"specs/outlet_diameter_mm", 50.0, 600.0, 5.0)
	if has_penstock:
		# Penstock turbine (pelton/turgo/run-of-river): pond drains through a
		# pressurized pipe; Q is set by penstock delivery vs. turbine design flow.
		# With NO pond bound the node runs spec-driven from Gross head +
		# Design flow (the unified estimator path in ResourceFlowEngine).
		var kmeta := HydroSource.kind_meta(kind)
		var uses_nozzle := bool(kmeta.get("uses_nozzle_model", false))
		_num_field("Gross head (m)", specs.get("gross_head_m", 25.0),
				"specs/gross_head_m", 0.0, 300.0, 0.5)
		_num_field("Penstock length (m)", specs.get("penstock_length_m", 60.0),
				"specs/penstock_length_m", 1.0, 2000.0, 1.0)
		_num_field("Penstock Ø (mm)", specs.get("penstock_diameter_mm", 63.0),
				"specs/penstock_diameter_mm", 20.0, 2000.0, 1.0)
		_num_field("Roughness ε (mm)", specs.get("pipe_roughness_mm", 0.0015),
				"specs/pipe_roughness_mm", 0.0005, 1.0, 0.0005)
		if uses_nozzle:
			# Nozzle-governed (PowerSpout Pelton): the nozzle IS the flow
			# control — jet velocity × nozzle area at the operating point
			# (PeltonPhysics); no design-flow knob.
			_num_field("Nozzles", specs.get("nozzle_count", 1),
					"specs/nozzle_count", 1.0,
					maxf(float(kmeta.get("nozzle_count_max", 2)), 1.0), 1.0)
			_num_field("Nozzle Ø (mm)", specs.get("nozzle_diameter_mm",
					float(kmeta.get("default_nozzle_mm", 10.0))),
					"specs/nozzle_diameter_mm", 3.0, 25.0, 0.5)
		else:
			_num_field("Design flow (L/s)", specs.get("design_flow_lps", 5.0),
					"specs/design_flow_lps", 0.1, 5000.0, 0.1)
		_num_field("Turbine η (0=auto)", specs.get("turbine_efficiency", 0.0),
				"specs/turbine_efficiency", 0.0, 0.95, 0.01)
	else:
		# Siphon: a dip tube into the pond, a draft pipe down the hill
		# (SiphonTurbinePhysics). The Hydro Lab is the place to tune it.
		_num_field("Dip tube length (m)", specs.get("dip_tube_length_m", 1.0),
				"specs/dip_tube_length_m", 0.1, 30.0, 0.05)
		_num_field("Draft pipe length (m)", specs.get("barrel_length_m", 20.0),
				"specs/barrel_length_m", 1.0, 500.0, 0.5)
		_num_field("Runner Ø (mm, 0 = dip tube)", specs.get("runner_diameter_mm", 0.0),
				"specs/runner_diameter_mm", 0.0, 600.0, 1.0)
		_num_field("Hydraulic η", specs.get("hydraulic_efficiency", 0.6),
				"specs/hydraulic_efficiency", 0.1, 1.0, 0.01)
	_num_field("Max power (W, 0=uncapped)", specs.get("max_power_w", 0.0),
			"specs/max_power_w", 0.0, 50000.0, 10.0)
	_num_field("Generator η", specs.get("generator_efficiency", 0.7),
			"specs/generator_efficiency", 0.1, 1.0, 0.01)
	var daily_note := str(specs.get("daily_note", ""))
	if not daily_note.is_empty():
		_readonly_field("Wiring", daily_note)
	_section("Live Telemetry")
	_readonly_field("Siphon", "PRIMED" if bool(specs.get("siphon_primed", false)) else "broken / dry")
	_readonly_field("Flow", "%.2f L/s" % float(specs.get("live_q_lps", 0.0)))
	_readonly_field("Head", "%.2f m" % float(specs.get("live_head_m", 0.0)))
	_readonly_field("RPM", "%.0f" % float(specs.get("live_rpm", 0.0)))
	_readonly_field("PE potential", "%.0f W" % float(specs.get("live_pe_w", 0.0)))
	_readonly_field("DC output", "%.0f W" % (float(specs.get("current_output_kw", 0.0)) * 1000.0))
	_readonly_field("Regime", str(specs.get("live_regime", "—")))
	_readonly_field("Hint", "Hydro Lab → Bind pond + ∞ outlet · DC +/- → 48V battery")


## Parabolic-trough CSP fields: geometry/optics inputs plus read-only live
## telemetry written each tick by SystemGraphView._tick_graph_csp (see
## power_system/sources/csp_trough_source.gd for the physics).
func _build_csp_concentrator_section(specs: Dictionary) -> void:
	_num_field("Aperture Width (m)",   specs.get("aperture_width_m", 5.0),   "specs/aperture_width_m",   0.5, 20.0, 0.1)
	_num_field("Module Length (m)",    specs.get("module_length_m", 12.0),   "specs/module_length_m",    0.5, 100.0, 0.5)
	_num_field("Focal Length (m)",     specs.get("focal_length_m", 1.7),     "specs/focal_length_m",     0.1, 10.0, 0.05)
	_num_field("Optical Efficiency",   specs.get("optical_efficiency", 0.75),"specs/optical_efficiency", 0.0, 1.0, 0.01)
	_num_field("Thermal Efficiency",   specs.get("thermal_efficiency", 0.85),"specs/thermal_efficiency", 0.0, 1.0, 0.01)
	_num_field("Feedwater Temp (°C)",  specs.get("feedwater_temp_c", 20.0),  "specs/feedwater_temp_c",   0.0, 99.0, 1.0)
	_num_field("Max Tracking Angle (°)", specs.get("max_tracking_angle_deg", 110.0),
			"specs/max_tracking_angle_deg", 30.0, 120.0, 1.0)
	var daily_note := str(specs.get("daily_note", ""))
	if not daily_note.is_empty():
		_readonly_field("Daily design", daily_note)

	_section("Live Telemetry")
	_readonly_field("Tracking Angle", "%.1f°" % float(specs.get("tracking_angle_deg", 0.0)))
	_readonly_field("Incidence cos(θ)", "%.3f" % float(specs.get("cos_incidence", 0.0)))
	_readonly_field("DNI", "%.0f W/m²" % float(specs.get("dni_wm2", 0.0)))
	_readonly_field("End Loss", "%.1f%%" % (float(specs.get("end_loss_frac", 0.0)) * 100.0))
	_readonly_field("Thermal Output", I18n.f("{thermal_output_kw} kW", {"thermal_output_kw": "%.2f" % (float(specs.get("thermal_output_kw", 0.0)))}))
	_readonly_field("Steam Output", I18n.f("{steam_kg_h} kg/h", {"steam_kg_h": "%.2f" % (float(specs.get("steam_kg_h", 0.0)))}))


## Cartesian CNC machine (CNC router / flake 3D printer): editable machine
## params, a job upload/start/cancel flow, live scrub-safe job telemetry (owned
## by SystemGraphView._tick_graph_tools), and buttons to load a real G-code/STL
## file + configure the X/Y/Z axis tagging (Machine Setup modal).
func _build_cartesian_machine_section(item: Dictionary, specs: Dictionary) -> void:
	var iid := str(item.get("id", ""))
	var role := str(specs.get("machine_role", "generic"))
	_num_field("Power Draw (W)", specs.get("watts", 900.0), "specs/watts", 0, 20000, 10.0)
	_num_field("Speed Factor", specs.get("speed_factor", 1.0), "specs/speed_factor", 0.05, 100.0, 0.05)
	if role == "fdm_printer":
		_num_field("Feedstock Ø (mm)", specs.get("filament_diameter_mm", 3.0), "specs/filament_diameter_mm", 0.1, 20.0, 0.1)
		_num_field("Flake Density (g/cm³)", specs.get("flake_density_g_cm3", 0.95), "specs/flake_density_g_cm3", 0.1, 3.0, 0.01)
	_section("Work Volume (mm)")
	_num_field("X travel", specs.get("work_x_mm", 600.0), "specs/work_x_mm", 10, 100000, 1.0)
	_num_field("Y travel", specs.get("work_y_mm", 600.0), "specs/work_y_mm", 10, 100000, 1.0)
	_num_field("Z travel", specs.get("work_z_mm", 600.0), "specs/work_z_mm", 10, 100000, 1.0)
	var daily_note := str(specs.get("daily_note", ""))
	if not daily_note.is_empty():
		_readonly_field("Design", daily_note)

	_section("Job")
	var active := bool(specs.get("job_active", false))
	var is_router := role == "cnc_router" or str(specs.get("model_id", "")) == "cnc_router"
	if active:
		var progress := clampf(float(specs.get("job_progress", 0.0)), 0.0, 1.0)
		var dur := float(specs.get("job_duration_hr", 0.0))
		_readonly_field("Job", str(specs.get("job_name", "Job")))
		_readonly_field("Progress", "%.0f%%" % (progress * 100.0))
		_readonly_field("Machine time left", "%.2f h" % (dur * (1.0 - progress)))
		var mkind := str(specs.get("job_material_kind", ""))
		if not mkind.is_empty():
			_readonly_field("Material", I18n.f("{job_material_qty} kg {mkind}", {"job_material_qty": "%.3f" % (float(specs.get("job_material_qty", 0.0))), "mkind": ResourceKinds.display_name(mkind)}))
		_readonly_field("Energy (job)", I18n.f("{job_energy_kwh} kWh", {"job_energy_kwh": "%.2f" % (float(specs.get("job_energy_kwh", 0.0)))}))
		var cancel_btn := Button.new()
		cancel_btn.text = "⏹ Cancel job"
		cancel_btn.pressed.connect(func():
			var v := _machine_view()
			if v != null and v.has_method("cancel_machine_job"):
				v.call("cancel_machine_job", iid)
			_rebuild_current_item()
		)
		_form_vbox.add_child(cancel_btn)
	else:
		if bool(specs.get("job_completed", false)):
			_readonly_field("Last job", "%s ✓ (%d× %s)" % [
				str(specs.get("job_name", "Job")),
				int(specs.get("job_part_count", 1)),
				str(specs.get("job_part_label", "part"))])
		if is_router:
			_build_cnc_cut_presets(iid)
		_text_field("Part name", specs.get("job_part_label", ""), "specs/job_part_label")
		_text_field("Part id", specs.get("job_part_id", ""), "specs/job_part_id")
		_num_field("Part count", specs.get("job_part_count", 1), "specs/job_part_count", 1, 1000, 1.0)
		# Staged file summary + Start, if a file was loaded for THIS node.
		if _pending_job_item_id == iid and not _pending_job_parse.is_empty():
			var pj := _pending_job_parse
			_readonly_field("Loaded", I18n.f("{kind} • {point_count} pts", {"kind": str(pj.get("kind", "job")).to_upper(), "point_count": "%d" % (int(pj.get("point_count", 0)))}))
			_readonly_field("Est. time", "%s @ 1×" % GantryLabMotion.fmt_duration(float(pj.get("est_time_hr", 0.0)) * 3600.0))
			if int(pj.get("layers", 0)) > 0:
				_readonly_field("Layers", str(int(pj.get("layers", 0))))
			var bmin: Vector3 = pj.get("bounds_min", Vector3.ZERO)
			var bmax: Vector3 = pj.get("bounds_max", Vector3.ZERO)
			var sz := bmax - bmin
			_readonly_field("Size (mm)", "%.0f × %.0f × %.0f" % [sz.x, sz.y, sz.z])
			var start_btn := Button.new()
			start_btn.text = "▶ Start job"
			start_btn.pressed.connect(func():
				var it := _model.get_item(iid)
				var sp: Dictionary = it.get("specs", {}) as Dictionary
				var v := _machine_view()
				if v != null and v.has_method("start_machine_job"):
					v.call("start_machine_job", iid, _pending_job_parse,
						str(sp.get("job_part_id", "")), str(sp.get("job_part_label", "")),
						int(sp.get("job_part_count", 1)))
				_pending_job_parse = {}
				_pending_job_item_id = ""
				_rebuild_current_item()
			)
			_form_vbox.add_child(start_btn)
		var load_btn := Button.new()
		load_btn.text = "📂 Load G-code / STL…"
		load_btn.pressed.connect(func():
			_pending_job_item_id = iid
			_ensure_machine_file_dialog()
			_machine_file_dialog.popup_centered_ratio(0.6)
		)
		_form_vbox.add_child(load_btn)

	_section("3D Machine")
	var setup_btn := Button.new()
	setup_btn.text = "🔧 Configure axes…"
	setup_btn.tooltip_text = "Tag which model sub-node is each X/Y/Z axis and calibrate travel."
	setup_btn.pressed.connect(func():
		var v := _machine_view()
		if v != null and v.has_method("open_machine_setup"):
			v.call("open_machine_setup", str(specs.get("model_id", "")), iid)
	)
	_form_vbox.add_child(setup_btn)

	var inv_btn := Button.new()
	inv_btn.text = "🧩 Inventory & crafting…"
	inv_btn.pressed.connect(func():
		var v := _machine_view()
		if v != null and v.has_method("open_inventory_panel"):
			v.call("open_inventory_panel")
	)
	_form_vbox.add_child(inv_btn)


## Built-in cut ops: debit one recycled-plastic beam → mill A/B dome strut.
func _build_cnc_cut_presets(item_id: String) -> void:
	_section("Cut presets (beam → strut)")
	var inv := _part_inventory()
	var beams := inv.count_beam_feedstock() if inv != null else 0
	_readonly_field("Beam stock", UiText.count(beams, "recycled plastic beam"))
	var note := Label.new()
	note.text = "Mills rounded ends + bolt holes. Alternate path to printing struts on the trash printer."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	note.modulate = Color(0.7, 0.75, 0.82)
	_form_vbox.add_child(note)
	for p: Dictionary in CncCutPresets.all():
		var pid := str(p.get("id", ""))
		var need := maxi(int(p.get("consume_qty", 1)), 1)
		var btn := Button.new()
		btn.text = "✂ %s" % str(p.get("label", pid))
		btn.tooltip_text = str(p.get("note", ""))
		btn.disabled = beams < need
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(_on_cnc_cut_preset_pressed.bind(item_id, pid))
		_form_vbox.add_child(btn)
	if beams <= 0:
		var hint := Label.new()
		hint.text = "No beam feedstock yet — cut beams on the PP Beam Extruder (or load beams labeled “Recycled Plastic Beam”)."
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		hint.modulate = Color(0.9, 0.7, 0.55)
		_form_vbox.add_child(hint)
		# Legacy: extruder used to auto-tag long cuts as finished struts.
		if inv != null:
			var as_n := inv.count("dome_strut_a")
			var bs_n := inv.count("dome_strut_b")
			if as_n + bs_n > 0:
				var conv := Button.new()
				conv.text = I18n.f("↩ Reclaim {bs_n} as beam stock", {"bs_n": UiText.count(as_n + bs_n, "strut")})
				conv.tooltip_text = "If these came from the beam extruder (not the trash printer), convert them back to CNC feedstock."
				conv.focus_mode = Control.FOCUS_NONE
				conv.pressed.connect(func():
					_reclaim_struts_as_beams(inv)
					_rebuild_current_item()
				)
				_form_vbox.add_child(conv)


func _on_cnc_cut_preset_pressed(item_id: String, preset_id: String) -> void:
	var v := _machine_view()
	if v == null or not v.has_method("start_cnc_cut_preset"):
		_toast("CNC cut presets unavailable")
		return
	var result: Dictionary = v.call("start_cnc_cut_preset", item_id, preset_id)
	if bool(result.get("ok", false)):
		_toast(I18n.f("Cutting {produce} (1 beam)", {"produce": str(result.get("produce", "strut"))}))
	else:
		_toast(str(result.get("error", "cut failed")))
	_rebuild_current_item()


func _reclaim_struts_as_beams(inv: PartInventory) -> void:
	if inv == null:
		return
	var n := 0
	for pid: String in ["dome_strut_a", "dome_strut_b"]:
		var q := inv.count(pid)
		if q <= 0:
			continue
		if inv.remove_part(pid, q):
			inv.add_part("pp_beam", q, {
				"label": DomeParts.label_for(DomeParts.PART_BEAM),
				"material_kind": "plastic_flake",
				"source": "reclaim_strut",
			})
			n += q
	if n <= 0:
		return
	var tree := get_tree()
	var main := tree.get_first_node_in_group("main_scene") if tree != null else null
	if main == null and tree != null:
		main = tree.root.find_child("Main", true, false)
	var loader := main.find_child("TerrainLoader", true, false) if main != null else null
	if loader != null and loader.has_method("save_part_inventory"):
		loader.call("save_part_inventory")
	_toast(I18n.f("Reclaimed {value} for CNC cutting", {"value": UiText.count(n, "beam")}))


func _part_inventory() -> PartInventory:
	var tree := get_tree()
	if tree == null:
		return null
	var main := tree.get_first_node_in_group("main_scene")
	if main == null:
		main = tree.root.find_child("Main", true, false)
	if main == null:
		return null
	var loader := main.find_child("TerrainLoader", true, false)
	if loader != null and loader.has_method("get_part_inventory"):
		return loader.call("get_part_inventory") as PartInventory
	return null


func _ensure_machine_file_dialog() -> void:
	if _machine_file_dialog != null and is_instance_valid(_machine_file_dialog):
		return
	_machine_file_dialog = FileDialog.new()
	_machine_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_machine_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_machine_file_dialog.filters = PackedStringArray([
		"*.gcode, *.gco, *.g, *.nc, *.ngc, *.tap ; G-code",
		"*.stl ; STL mesh"])
	_machine_file_dialog.title = "Load machine job (G-code / STL)"
	_machine_file_dialog.file_selected.connect(_on_machine_file_selected)
	add_child(_machine_file_dialog)


func _on_machine_file_selected(path: String) -> void:
	var ext := path.get_extension().to_lower()
	var parse: Dictionary
	var specs: Dictionary = {}
	if _model != null and not _pending_job_item_id.is_empty():
		var it0 := _model.get_item(_pending_job_item_id)
		if not it0.is_empty():
			specs = (it0.get("specs", {}) as Dictionary)
	var additive := str(specs.get("machine_role", "")) == "fdm_printer"
	if ext == "stl":
		if additive:
			# A printer slices it: real walls and infill at the machine's own
			# line width, centred on its bed.
			var caps := FdmPrinterCaps.from_specs(specs)
			parse = StlSlicer.slice_file(path, {
				"layer_height_mm": caps.layer_height_mm, "line_width_mm": caps.line_width_mm,
				"print_speed_mm_s": caps.print_speed_mm_s, "travel_speed_mm_s": caps.print_speed_mm_s * 2.5,
				"mode": caps.default_print_mode, "filament_mm": PrintJob.filament_mm(specs),
				"centre_xy": caps.bed_centre_mm(),
			})
		else:
			parse = StlLoader.parse_file(path)
	else:
		var f := FileAccess.open(path, FileAccess.READ)
		parse = GantryLabGcode.parse(f.get_as_text()) if f != null else {"ok": false, "error": "cannot open"}
	if bool(parse.get("ok", false)) and parse.has("moves"):
		parse = PrintJob.from_parse(parse, specs, {"name": path.get_file().get_basename()})
	if not bool(parse.get("ok", false)):
		_toast(I18n.f("Could not parse job: {error}", {"error": str(parse.get("error", "unknown"))}))
		return
	_pending_job_parse = parse
	# Default the part name from the filename if the user hasn't set one.
	if _model != null and not _pending_job_item_id.is_empty():
		var it := _model.get_item(_pending_job_item_id)
		if not it.is_empty():
			var sp: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
			if str(sp.get("job_part_label", "")).is_empty():
				var base := path.get_file().get_basename()
				sp["job_part_label"] = base
				sp["job_part_id"] = base.to_snake_case()
				_model.update_item(_pending_job_item_id, {"specs": sp})
	_toast(I18n.f("Loaded job ({point_count} pts) — set part name + Start", {"point_count": "%d" % (int(parse.get("point_count", 0)))}))
	_rebuild_current_item()


## Finds the SystemGraphView (owns machine job scheduling + setup modal) by
## walking up the parent chain, falling back to the known UILayer path.
func _machine_view() -> Node:
	var n: Node = self
	while n != null:
		if n.has_method("start_machine_job"):
			return n
		n = n.get_parent()
	var tree := get_tree()
	if tree != null:
		var m := tree.get_first_node_in_group("main_scene")
		if m != null:
			return ServiceLocator.graph()
	return null


func _build_heliostat_section(specs: Dictionary) -> void:
	_num_field("Mirror Area (m²)",     specs.get("mirror_area_m2", 19.36),   "specs/mirror_area_m2",     1.0, 500.0, 0.1)
	_num_field("Focal Box Size (m)",   specs.get("focal_box_size_m", 0.5),   "specs/focal_box_size_m",   0.05, 5.0, 0.05)
	_num_field("Optical Efficiency",   specs.get("optical_efficiency", 0.80),"specs/optical_efficiency", 0.0, 1.0, 0.01)
	_num_field("Receiver Absorptivity",specs.get("receiver_absorptivity", 0.95),"specs/receiver_absorptivity", 0.0, 1.0, 0.01)
	_num_field("Receiver Emissivity",  specs.get("receiver_emissivity", 0.90),"specs/receiver_emissivity", 0.01, 1.0, 0.01)
	_num_field("Convection h (W/m²K)", specs.get("conv_coeff_w_m2k", 10.0),  "specs/conv_coeff_w_m2k",   0.0, 100.0, 1.0)
	_num_field("Operating Temp (°C)",  specs.get("operating_temp_c", 250.0), "specs/operating_temp_c",   20.0, 2000.0, 5.0)
	_num_field("Thermal Efficiency",   specs.get("thermal_efficiency", 0.85),"specs/thermal_efficiency", 0.0, 1.0, 0.01)
	_num_field("Feedwater Temp (°C)",  specs.get("feedwater_temp_c", 20.0),  "specs/feedwater_temp_c",   0.0, 99.0, 1.0)
	var daily_note := str(specs.get("daily_note", ""))
	if not daily_note.is_empty():
		_readonly_field("Daily design", daily_note)

	_section("Live Telemetry")
	_readonly_field("Incidence cos(θ)", "%.3f" % float(specs.get("cos_incidence", 0.0)))
	_readonly_field("DNI", "%.0f W/m²" % float(specs.get("dni_wm2", 0.0)))
	_readonly_field("Concentration", "%.0f×" % float(specs.get("concentration_ratio", 0.0)))
	_readonly_field("Focal Flux", I18n.f("{focal_flux_kw_m2} kW/m²", {"focal_flux_kw_m2": "%.1f" % (float(specs.get("focal_flux_kw_m2", 0.0)))}))
	_readonly_field("Focal Temp", "%.0f °C" % float(specs.get("focal_temp_c", 0.0)))
	_readonly_field("Incident Power", I18n.f("{incident_kw} kW", {"incident_kw": "%.2f" % (float(specs.get("incident_kw", 0.0)))}))
	_readonly_field("Thermal Output", I18n.f("{thermal_output_kw} kW", {"thermal_output_kw": "%.2f" % (float(specs.get("thermal_output_kw", 0.0)))}))
	_readonly_field("Steam Output", I18n.f("{steam_kg_h} kg/h", {"steam_kg_h": "%.2f" % (float(specs.get("steam_kg_h", 0.0)))}))


## "Save to Library": pushes this processor instance's current config (specs
## minus per-instance state) back to its ComponentPresets library entry, then
## live-updates every other placed instance of the same template to match.
func _build_save_to_library_button(item: Dictionary) -> void:
	_form_vbox.add_child(Control.new())
	var btn := Button.new()
	btn.text = "💾 Save to Library"
	btn.tooltip_text = "Update this component's library preset with the current settings, and apply them to every other instance on the canvas."
	var iid := str(item.get("id", ""))
	btn.pressed.connect(func():
		if _save_to_library_cb.is_valid():
			_save_to_library_cb.call(iid)
	)
	_form_vbox.add_child(btn)


## Process recipes replace Batch Cycle Mode: pick a catalog recipe, run/cancel,
## edit/create via modal. I/O still editable when a recipe (or legacy batch) is active.
func _build_process_recipe_section(specs: Dictionary) -> void:
	ResourceKinds.new().migrate_processor_specs(specs)
	_section("Process Recipe")
	var role := str(specs.get("role", "processor"))
	var recipes: Array = ProcessRecipeCatalog.recipes_for_role(role)
	# Also show generic processor recipes when role is specialized-empty.
	if recipes.is_empty():
		recipes = ProcessRecipeCatalog.recipes_for_role("processor")

	var selected := str(specs.get("selected_recipe_id", specs.get("active_recipe_id", "")))
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt.add_item("(none — continuous)", 0)
	var ids: Array = [""]
	var sel_idx := 0
	for i in recipes.size():
		var r: Dictionary = recipes[i] as Dictionary
		var rid := str(r.get("id", ""))
		opt.add_item(str(r.get("label", rid)), i + 1)
		ids.append(rid)
		if rid == selected:
			sel_idx = i + 1
	# Legacy batch without a named recipe.
	if selected.is_empty() and bool(specs.get("batch_mode", false)):
		opt.add_item("Legacy batch cycle", ids.size())
		ids.append(ProcessRecipe.EPHEMERAL_ID)
		sel_idx = ids.size() - 1
	opt.select(sel_idx)
	opt.item_selected.connect(func(idx: int):
		var rid2 := str(ids[idx]) if idx >= 0 and idx < ids.size() else ""
		if rid2.is_empty():
			specs["selected_recipe_id"] = ""
			specs["batch_mode"] = false
			specs.erase("active_recipe_id")
			_commit_field("specs", specs)
			_rebuild_current_item()
			return
		if rid2 == ProcessRecipe.EPHEMERAL_ID:
			specs["batch_mode"] = true
			specs["selected_recipe_id"] = ProcessRecipe.EPHEMERAL_ID
			_commit_field("specs", specs)
			_rebuild_current_item()
			return
		var v := _machine_view()
		if v != null and v.has_method("apply_process_recipe"):
			v.call("apply_process_recipe", _item_id, rid2)
		_rebuild_current_item()
	)
	_form_vbox.add_child(opt)

	var recipe := ProcessRecipeCatalog.find(selected)
	if recipe.is_empty() and bool(specs.get("batch_mode", false)):
		recipe = ProcessRecipe.from_batch_specs(specs)
	if not recipe.is_empty():
		_readonly_field("Batch time", "%.2f h" % float(recipe.get("batch_time_hrs", 1.0)))
		_readonly_field("Chore hours", "%.2f h" % float(recipe.get("chore_hours", 0.0)))
		var steps: Array = recipe.get("steps", []) as Array
		if not steps.is_empty():
			var step_bits: PackedStringArray = PackedStringArray()
			for s: Variant in steps:
				if s is Dictionary:
					step_bits.append(str((s as Dictionary).get("label", "")))
			_readonly_field("Steps", " → ".join(step_bits))
		var note := str(recipe.get("note", ""))
		if not note.is_empty():
			_readonly_field("Note", note)

	if bool(specs.get("recipe_waiting_chore", false)):
		var banner := Label.new()
		banner.text = I18n.f("Waiting: {recipe_waiting}", {"recipe_waiting": str(specs.get("recipe_waiting_label", "chore"))})
		banner.add_theme_color_override("font_color", UITheme.C_WARN)
		banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_form_vbox.add_child(banner)
		var conf := Button.new()
		conf.text = "Confirm chore"
		conf.focus_mode = Control.FOCUS_NONE
		conf.pressed.connect(func():
			var v2 := _machine_view()
			if v2 != null and v2.has_method("confirm_recipe_chore"):
				v2.call("confirm_recipe_chore", _item_id)
			_rebuild_current_item()
		)
		_form_vbox.add_child(conf)

	var prog := float(specs.get("recipe_progress", 0.0))
	if bool(specs.get("recipe_running", false)) or prog > 0.0:
		_readonly_field("Progress", "%.0f%%" % (prog * 100.0))

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 8)
	var start_btn := Button.new()
	start_btn.text = "Start recipe"
	start_btn.focus_mode = Control.FOCUS_NONE
	start_btn.disabled = selected.is_empty() and not bool(specs.get("batch_mode", false))
	start_btn.pressed.connect(func():
		var v3 := _machine_view()
		if v3 != null and v3.has_method("start_process_recipe"):
			v3.call("start_process_recipe", _item_id)
		_rebuild_current_item()
	)
	btn_row.add_child(start_btn)
	var cancel_btn := Button.new()
	cancel_btn.text = "Cancel"
	cancel_btn.focus_mode = Control.FOCUS_NONE
	cancel_btn.disabled = not bool(specs.get("recipe_running", false))
	cancel_btn.pressed.connect(func():
		var v4 := _machine_view()
		if v4 != null and v4.has_method("cancel_process_recipe"):
			v4.call("cancel_process_recipe", _item_id)
		_rebuild_current_item()
	)
	btn_row.add_child(cancel_btn)
	_form_vbox.add_child(btn_row)

	var edit_row := HBoxContainer.new()
	edit_row.add_theme_constant_override("separation", 8)
	var edit_btn := Button.new()
	edit_btn.text = "Edit recipe…"
	edit_btn.focus_mode = Control.FOCUS_NONE
	edit_btn.disabled = selected.is_empty() or selected == ProcessRecipe.EPHEMERAL_ID
	edit_btn.pressed.connect(func():
		var v5 := _machine_view()
		if v5 != null and v5.has_method("open_process_recipe_editor"):
			v5.call("open_process_recipe_editor", selected, role)
	)
	edit_row.add_child(edit_btn)
	var new_btn := Button.new()
	new_btn.text = "New recipe…"
	new_btn.focus_mode = Control.FOCUS_NONE
	new_btn.pressed.connect(func():
		var v6 := _machine_view()
		if v6 != null and v6.has_method("open_process_recipe_editor"):
			v6.call("open_process_recipe_editor", "", role)
	)
	edit_row.add_child(new_btn)
	var save_leg := Button.new()
	save_leg.text = "Save as recipe…"
	save_leg.focus_mode = Control.FOCUS_NONE
	save_leg.tooltip_text = "Save the current I/O + cycle time as a named user recipe."
	save_leg.pressed.connect(func():
		var ephemeral := ProcessRecipe.from_batch_specs(specs)
		ephemeral["id"] = ""
		ephemeral["label"] = str(specs.get("name", "Custom recipe"))
		ephemeral["compatible_roles"] = [role] if not role.is_empty() else ["processor"]
		var saved := ProcessRecipeCatalog.save_user_recipe(ephemeral)
		var v7 := _machine_view()
		if v7 != null and v7.has_method("apply_process_recipe"):
			v7.call("apply_process_recipe", _item_id, str(saved.get("id", "")))
		_rebuild_current_item()
	)
	edit_row.add_child(save_leg)
	_form_vbox.add_child(edit_row)

	# I/O editor (recipe-driven modes when a recipe/batch is selected).
	var recipe_active := not recipe.is_empty() or bool(specs.get("batch_mode", false)) \
			or not selected.is_empty()
	_section("Inputs")
	var inputs: Array = specs.get("inputs", []) as Array
	for i in inputs.size():
		_build_io_row(specs, "inputs", i, recipe_active)
	var add_in_btn := Button.new()
	add_in_btn.text = "+ Add Input"
	add_in_btn.pressed.connect(func():
		var arr: Array = specs.get("inputs", []) as Array
		arr.append({"kind": "electric", "rate": 1000.0, "qty": 1000.0, "mode": "continuous"})
		specs["inputs"] = arr
		_commit_field("specs", specs)
		_sync_ghost_containers()
		_rebuild_current_item()
	)
	_form_vbox.add_child(add_in_btn)
	_form_vbox.add_child(Control.new())

	_section("Outputs")
	var outputs: Array = specs.get("outputs", []) as Array
	for i in outputs.size():
		_build_io_row(specs, "outputs", i, recipe_active)
	var add_out_btn := Button.new()
	add_out_btn.text = "+ Add Output"
	add_out_btn.pressed.connect(func():
		var arr2: Array = specs.get("outputs", []) as Array
		arr2.append({"kind": "water", "rate": 0.0, "qty": 0.0, "mode": "end_batch",
			"delay_hrs": 0.0, "duration_hrs": 1.0})
		specs["outputs"] = arr2
		_commit_field("specs", specs)
		_sync_ghost_containers()
		_rebuild_current_item()
	)
	_form_vbox.add_child(add_out_btn)
	_form_vbox.add_child(Control.new())


func _build_sheet_recipe_picker(specs: Dictionary) -> void:
	_section("Process Recipe")
	var recipes: Array = ProcessRecipeCatalog.recipes_for_role("pp_sheet_press")
	var selected := str(specs.get("selected_recipe_id", ""))
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt.add_item("(manual thickness)", 0)
	var ids: Array = [""]
	var sel_idx := 0
	for i in recipes.size():
		var r: Dictionary = recipes[i] as Dictionary
		var rid := str(r.get("id", ""))
		opt.add_item(str(r.get("label", rid)), i + 1)
		ids.append(rid)
		if rid == selected:
			sel_idx = i + 1
	opt.select(sel_idx)
	opt.item_selected.connect(func(idx: int):
		var rid2 := str(ids[idx]) if idx >= 0 and idx < ids.size() else ""
		if rid2.is_empty():
			specs["selected_recipe_id"] = ""
			_commit_field("specs", specs)
			_rebuild_current_item()
			return
		var v := _machine_view()
		if v != null and v.has_method("apply_process_recipe"):
			v.call("apply_process_recipe", _item_id, rid2)
		_rebuild_current_item()
	)
	_form_vbox.add_child(opt)
	var recipe := ProcessRecipeCatalog.find(selected)
	if not recipe.is_empty():
		_readonly_field("Recipe chore", "%.2f h — %s" % [
			float(recipe.get("chore_hours", 0.0)),
			str(recipe.get("note", ""))])
	var edit_btn := Button.new()
	edit_btn.text = "Edit / New recipe…"
	edit_btn.focus_mode = Control.FOCUS_NONE
	edit_btn.pressed.connect(func():
		var v2 := _machine_view()
		if v2 != null and v2.has_method("open_process_recipe_editor"):
			v2.call("open_process_recipe_editor", selected, "pp_sheet_press")
	)
	_form_vbox.add_child(edit_btn)

func _build_io_row(specs: Dictionary, arr_name: String, idx: int, batch_mode: bool) -> void:
	var arr: Array = specs.get(arr_name, []) as Array
	var io: Dictionary = arr[idx] as Dictionary
	
	var row_ctr := _row_container()
	var vbox := VBoxContainer.new()
	row_ctr.add_child(vbox)
	
	var header := HBoxContainer.new()
	var title_lbl := Label.new()
	title_lbl.text = (I18n.f("In {idx}", {"idx": "%d" % ((idx+1))})) if arr_name == "inputs" else (I18n.f("Out {idx}", {"idx": "%d" % ((idx+1))}))
	title_lbl.add_theme_color_override("font_color", C_TEXT_S)
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title_lbl)
	
	var del_btn := Button.new()
	IconButton.style(del_btn, "trash-2", "Delete this port")
	del_btn.pressed.connect(func():
		arr.remove_at(idx)
		_commit_field("specs", specs)
		_rebuild_current_item()
	)
	header.add_child(del_btn)
	vbox.add_child(header)
	
	var hbox1 := HBoxContainer.new()
	var kind_opt := OptionButton.new()
	kind_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var kinds := ResourceKinds.all_kinds()
	if not kinds.has("electric"): kinds.append("electric")
	var cur_kind := str(io.get("kind", ""))
	var sel := 0
	for ki in kinds.size():
		var k := str(kinds[ki])
		kind_opt.add_item(ResourceKinds.display_name(k), ki)
		if k == cur_kind: sel = ki
	kind_opt.select(sel)
	kind_opt.item_selected.connect(func(id: int):
		var old_io_kind := str(io.get("kind", ""))
		var new_io_kind := str(kinds[id])
		io["kind"] = new_io_kind
		_commit_field("specs", specs)
		# dc_electricity swaps this row's single port for a +/- pair (or vice
		# versa) — drop any stale customized port geometry so it doesn't
		# linger with the wrong polarity/role alongside the new topology.
		if (new_io_kind == "dc_electricity" or old_io_kind == "dc_electricity") \
				and _model != null and not _item_id.is_empty():
			_model.update_item(_item_id, {"handles": []})
		_sync_ghost_containers()
		_rebuild_current_item()
	)
	hbox1.add_child(kind_opt)
	
	var qty_spin := SpinBox.new()
	qty_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	qty_spin.prefix = "Qty:"
	qty_spin.min_value = 0.0
	qty_spin.max_value = 999999.0
	qty_spin.step = 0.01
	qty_spin.value = float(io.get("rate", 0.0))
	qty_spin.value_changed.connect(func(v: float):
		io["rate"] = v
		_commit_field("specs", specs)
	)
	hbox1.add_child(qty_spin)
	vbox.add_child(hbox1)
	
	if batch_mode:
		var hbox2 := HBoxContainer.new()
		var mode_opt := OptionButton.new()
		mode_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var mode_vals := ["continuous", "frontloaded"] if arr_name == "inputs" else ["continuous", "delayed", "end_batch"]
		var mode_names := ["Continuous", "Frontloaded"] if arr_name == "inputs" else ["Continuous", "Delayed", "End Batch"]
		var cur_mode := str(io.get("mode", "continuous"))
		var msel := 0
		for mi in mode_vals.size():
			mode_opt.add_item(mode_names[mi], mi)
			if mode_vals[mi] == cur_mode: msel = mi
		mode_opt.select(msel)
		mode_opt.item_selected.connect(func(id: int):
			io["mode"] = mode_vals[id]
			_commit_field("specs", specs)
			_rebuild_current_item()
		)
		hbox2.add_child(mode_opt)
		vbox.add_child(hbox2)
		
		if cur_mode == "delayed":
			var dbox := HBoxContainer.new()
			var d_spin := SpinBox.new()
			d_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			d_spin.prefix = "Delay:"
			d_spin.step = 0.01
			d_spin.value = float(io.get("delay_hrs", 0.0))
			d_spin.value_changed.connect(func(v: float): io["delay_hrs"] = v; _commit_field("specs", specs))
			dbox.add_child(d_spin)
			var dur_spin := SpinBox.new()
			dur_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			dur_spin.prefix = "Dur:"
			dur_spin.step = 0.01
			dur_spin.value = float(io.get("duration_hrs", 1.0))
			dur_spin.value_changed.connect(func(v: float): io["duration_hrs"] = v; _commit_field("specs", specs))
			dbox.add_child(dur_spin)
			vbox.add_child(dbox)
			
	_form_vbox.add_child(row_ctr)

## Pond tank twin: Capacity Auto (terrain bathymetry) / Manual (L) and Fill Auto
## (water surface) / Manual (%). Mirrors the Pond settings modal.
## Stream / spring intake: how much water this source actually runs, and how it
## responds to rain. This is what makes a penstock turbine produce — and what
## makes it SPIKE in a storm — so it belongs on the intake node, in the freeform
## graph, next to everything else the player authors.
##
## The rain coefficient is authored in tenths of an inch per hour because that is
## the unit a micro-hydro siter reads off a rain gauge; HydroSupply converts.
func _build_stream_intake_section(item: Dictionary, specs: Dictionary) -> void:
	_section("Stream / spring")
	# Standing in a mapped / drawn stream: that stream supplies it, and the
	# authored spring numbers below are not used.
	var wf_name := str(specs.get("water_feature_name", ""))
	if not wf_name.is_empty():
		_readonly_field("Fed by", I18n.f("{wf_name}  ({water_feature_area_m2} ha catchment)", {"wf_name": wf_name, "water_feature_area_m2": "%.1f" % (float(specs.get("water_feature_area_m2", 0.0)) / 10000.0)}))
		_hint_label("This intake stands in a stream on the map, so its supply is that stream's own flow — base flow plus rain on its real catchment. Move it off the stream to use the spring settings below.")
	# Its ground elevation IS the gross head, so show it here rather than making
	# the player go and hunt for it.
	var elev := float(item.get("elevation_m", NAN))
	_readonly_field("Ground elevation", "—" if is_nan(elev) else "%.2f m" % elev)
	_num_field("Base flow (L/s)",
		specs.get("base_flow_lps", HydroSupply.DEFAULT_BASE_FLOW_LPS),
		"specs/base_flow_lps", 0.0, 5000.0, 0.1)
	_num_field("Rain response (L/s per 0.1 in/h)",
		specs.get("rain_lps_per_tenth_in_h", HydroSupply.DEFAULT_RAIN_LPS_PER_TENTH_IN_H),
		"specs/rain_lps_per_tenth_in_h", 0.0, 500.0, 0.1)
	_num_field("Peak flow cap (L/s, 0 = none)",
		specs.get("max_flow_lps", 0.0), "specs/max_flow_lps", 0.0, 5000.0, 1.0)
	_num_field("Response lag (h, 0 = instant)",
		specs.get("recession_tau_h", 0.0), "specs/recession_tau_h", 0.0, 72.0, 0.5)
	var rain := float(specs.get("live_rain_mmh", 0.0))
	_readonly_field("Rain now", "%.2f mm/h  (%.2f in/h)"
		% [rain, rain / 25.4])
	_readonly_field("Rain term", "%.2f L/s" % float(specs.get("live_rain_term_lps", 0.0)))
	var live := float(specs.get("live_supply_lps", NAN))
	var live_txt := "—" if is_nan(live) else "%.2f L/s" % live
	if bool(specs.get("supply_override", false)):
		live_txt += "  (Hydro Lab test flow)"
	_readonly_field("Live supply", live_txt)
	_hint_label("Base flow is the dry-weather spring. Rain response adds flow per 0.1 in/h of rainfall — that is what makes the turbine spike in a storm. A response lag above 0 gives a slower storm rise and tail-off; scrubbing time backwards then shows the un-lagged supply.")


func _build_pond_twin_mode_section(specs: Dictionary) -> void:
	_section("Pond twin")
	var cap_mode := str(specs.get("capacity_mode", "auto"))
	var fill_mode := str(specs.get("fill_mode", "auto"))
	var cap_row := _row_container()
	var cap_h: HBoxContainer = cap_row.get_child(0) as HBoxContainer
	cap_h.add_child(_key_label("Capacity mode"))
	var cap_opt := OptionButton.new()
	cap_opt.add_item("Auto (terrain)", 0)
	cap_opt.add_item("Manual (L)", 1)
	cap_opt.select(1 if cap_mode == "manual" else 0)
	cap_opt.focus_mode = Control.FOCUS_NONE
	cap_opt.item_selected.connect(func(idx: int) -> void:
		_commit_field("specs/capacity_mode", "manual" if idx == 1 else "auto")
		_rebuild_current_item()
	)
	cap_h.add_child(cap_opt)
	_form_vbox.add_child(cap_row)
	var fill_row := _row_container()
	var fill_h: HBoxContainer = fill_row.get_child(0) as HBoxContainer
	fill_h.add_child(_key_label("Fill mode"))
	var fill_opt := OptionButton.new()
	fill_opt.add_item("Auto (water surface)", 0)
	fill_opt.add_item("Manual (%)", 1)
	fill_opt.select(1 if fill_mode == "manual" else 0)
	fill_opt.focus_mode = Control.FOCUS_NONE
	fill_opt.item_selected.connect(func(idx: int) -> void:
		_commit_field("specs/fill_mode", "manual" if idx == 1 else "auto")
		_rebuild_current_item()
	)
	fill_h.add_child(fill_opt)
	_form_vbox.add_child(fill_row)
	if specs.has("stock_l"):
		_readonly_field("Stock (terrain)", "%.0f L" % float(specs.get("stock_l", 0.0)))
	if fill_mode == "manual":
		_num_field("Fill (0–1)", specs.get("level", 0.0), "specs/level", 0.0, 1.0, 0.01)
	_readonly_field("Hint", "T → Rain/Drain scrubs level in-world")


func _build_resource_kind_picker(specs: Dictionary) -> void:
	ResourceKinds.new().migrate_resource_specs(specs)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = "Resource Kind"
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.custom_minimum_size.x = 120.0
	row.add_child(lbl)
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var kinds: Array = ResourceKinds.all_kinds()
	var current: String = str(specs.get("resource_kind", "water"))
	var sel := 0
	for ki: int in kinds.size():
		var kid: String = str(kinds[ki])
		opt.add_item(ResourceKinds.display_name(kid), ki)
		if kid == current:
			sel = ki
	opt.select(sel)
	opt.item_selected.connect(func(idx: int) -> void:
		if _updating_form or _model == null or _item_id.is_empty():
			return
		var kind_id: String = str(kinds[idx])
		var item := _model.get_item(_item_id)
		var sub: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
		var old_kind := str(sub.get("resource_kind", "water"))
		sub["resource_kind"] = kind_id
		sub["capacity_unit"] = ResourceKinds.default_unit(kind_id)
		var updates: Dictionary = {"specs": sub}
		# dc_electricity swaps the single generic in/out pair for a +/- pair
		# (or vice versa) — drop any customized port geometry (rotated hub
		# ports, extra drop-to-body ports) so it doesn't linger with the
		# wrong polarity/role alongside the new topology.
		if kind_id == "dc_electricity" or old_kind == "dc_electricity":
			updates["handles"] = []
		_model.update_item(_item_id, updates)
	)
	row.add_child(opt)
	_form_vbox.add_child(row)


func _build_scene_link_section(item: Dictionary) -> void:
	_section("Place in 3D")
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var model_id := str(specs.get("model_id", ""))
	var bound_id := str(specs.get("bound_prop_id", ""))
	var path_val: String = str(specs.get("scene_device_path", item.get("device_path", "")))
	var is_placeholder := bool(specs.get("graph_placeholder", false))
	var is_ibc := bool(specs.get("ibc_tank_link", false))
	var bind := GraphEmbodiment.binding_kind(item)

	# Status chip
	var status := "No 3D model attached"
	if not bound_id.is_empty():
		var entry := ModelCatalog.find(model_id) if not model_id.is_empty() else {}
		var label := str(entry.get("label", model_id)) if not entry.is_empty() else model_id
		status = "Placed in world" + (" - %s" % label if not label.is_empty() else "")
	elif not model_id.is_empty():
		var entry2 := ModelCatalog.find(model_id)
		var label2 := str(entry2.get("label", model_id)) if not entry2.is_empty() else model_id
		status = I18n.f("GLB ready - {label2}", {"label2": label2})
	elif is_ibc:
		status = "IBC tank mesh linked"
	elif is_placeholder or bind == "scene":
		status = "Scene node linked (placeholder or device)"
	elif bind == "solar":
		status = "OSM solar array linked"
	_readonly_field("Status", status)
	# A solar array with no 3D rack yet: place one (a pv_array sized to this
	# array, bound to it; its facing becomes the array's tilt / azimuth).
	if bound_id.is_empty() and str(specs.get("compound_kind", "")) == "array":
		var place_btn := Button.new()
		place_btn.text = "Place array in 3D"
		place_btn.tooltip_text = "Place a ground-mount rack of these panels in the world; turning it changes the array's azimuth"
		place_btn.focus_mode = Control.FOCUS_NONE
		var arr_id := str(item.get("id", ""))
		place_btn.pressed.connect(func() -> void:
			var gv2 := _find_owner_graph_view()
			if gv2 != null and gv2.has_method("place_array_in_world"):
				gv2.call("place_array_in_world", arr_id)
		)
		_form_vbox.add_child(place_btn)
	# Graph → 3D: look at the twin (the 3D → graph direction is the prop
	# editor's "Open node in graph").
	if not bound_id.is_empty() or GraphSiteLayout.has_site_coords(item):
		var loc_row := HBoxContainer.new()
		loc_row.add_theme_constant_override("separation", 6)
		var loc_btn := Button.new()
		loc_btn.text = "Locate in 3D"
		loc_btn.tooltip_text = ("Close the graph and look at this node's place in the world.\n"
			+ "Esc there comes back to the graph on this node.")
		loc_btn.focus_mode = Control.FOCUS_NONE
		loc_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var loc_id := str(item.get("id", ""))
		loc_btn.pressed.connect(func() -> void:
			var gv := _find_owner_graph_view()
			if gv != null and gv.has_method("locate_item_in_world"):
				gv.call("locate_item_in_world", loc_id)
		)
		loc_row.add_child(loc_btn)
		var walk_btn := Button.new()
		walk_btn.text = "Walk to it"
		walk_btn.tooltip_text = ("Stand beside this node in first person (closes the graph).\n"
			+ "G comes back to the graph on this node.")
		walk_btn.focus_mode = Control.FOCUS_NONE
		walk_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		walk_btn.pressed.connect(func() -> void:
			var gv := _find_owner_graph_view()
			if gv != null and gv.has_method("walk_to_item"):
				gv.call("walk_to_item", loc_id)
		)
		loc_row.add_child(walk_btn)
		_form_vbox.add_child(loc_row)

	# Show/hide this node's 3D twin (works even when the prop is hidden, since you
	# can't click an invisible prop in the world to un-hide it). Only when embodied.
	if not bound_id.is_empty() and _set_hidden3d_cb.is_valid():
		var show_chk := CheckBox.new()
		show_chk.text = "Show in 3D world"
		show_chk.tooltip_text = "Uncheck to hide this model from the 3D world and Site Plan (keeps the node)"
		show_chk.focus_mode = Control.FOCUS_NONE
		var hidden_now := bool(_is_hidden3d_cb.call(_item_id)) if _is_hidden3d_cb.is_valid() else false
		show_chk.button_pressed = not hidden_now  # assign before connect → no spurious emit
		show_chk.toggled.connect(func(pressed: bool) -> void:
			if not _item_id.is_empty() and _set_hidden3d_cb.is_valid():
				_set_hidden3d_cb.call(_item_id, not pressed)
		)
		_form_vbox.add_child(show_chk)

	# Bulk cleanup for the "conceptual storage not ready for 3D" case.
	if _hide_placeholder_twins_cb.is_valid():
		var bulk_btn := Button.new()
		bulk_btn.text = "Hide all placeholder twins"
		bulk_btn.tooltip_text = "Hide every generic box/tank placeholder from the 3D world + Site Plan"
		bulk_btn.flat = true
		bulk_btn.focus_mode = Control.FOCUS_NONE
		bulk_btn.pressed.connect(func() -> void:
			if _hide_placeholder_twins_cb.is_valid():
				_hide_placeholder_twins_cb.call(true)
		)
		_form_vbox.add_child(bulk_btn)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 8)

	if not model_id.is_empty() and _place_model_cb.is_valid():
		var place_btn := Button.new()
		place_btn.text = "Place in 3D" if bound_id.is_empty() else "Re-place in 3D"
		place_btn.tooltip_text = "Close the graph and place this node's GLB in the world"
		place_btn.focus_mode = Control.FOCUS_NONE
		place_btn.add_theme_color_override("font_color", C_PRIMARY)
		place_btn.pressed.connect(func() -> void:
			if _place_model_cb.is_valid() and not _item_id.is_empty():
				_place_model_cb.call(_item_id)
		)
		btn_row.add_child(place_btn)

		if GraphSiteLayout.has_site_coords(item) and _place_site_twin_cb.is_valid():
			var site_btn := Button.new()
			site_btn.text = "Place 3D twin at site"
			site_btn.tooltip_text = "Place/move the GLB at the Site Plan coordinates (ground level)"
			site_btn.focus_mode = Control.FOCUS_NONE
			site_btn.add_theme_color_override("font_color", C_PRIMARY)
			site_btn.pressed.connect(func() -> void:
				if _place_site_twin_cb.is_valid() and not _item_id.is_empty():
					_place_site_twin_cb.call(_item_id)
			)
			btn_row.add_child(site_btn)

		if _edit_ports_cb.is_valid():
			var ports_btn := Button.new()
			ports_btn.text = "Edit 3D ports…"
			ports_btn.tooltip_text = "Tag plugs / inlets on the model geometry for 3D conduit endpoints"
			ports_btn.focus_mode = Control.FOCUS_NONE
			ports_btn.add_theme_color_override("font_color", C_PRIMARY)
			ports_btn.pressed.connect(func() -> void:
				if _edit_ports_cb.is_valid() and not _item_id.is_empty():
					_edit_ports_cb.call(_item_id)
			)
			btn_row.add_child(ports_btn)

		var change_btn := Button.new()
		change_btn.text = "Change GLB..."
		change_btn.flat = true
		change_btn.focus_mode = Control.FOCUS_NONE
		change_btn.add_theme_color_override("font_color", C_TEXT_S)
		change_btn.add_theme_font_size_override("font_size", 10)
		change_btn.tooltip_text = "Import a different GLB/GLTF from your computer"
		change_btn.pressed.connect(_on_choose_glb_pressed)
		btn_row.add_child(change_btn)
	else:
		var add_btn := Button.new()
		add_btn.text = "Add GLB from computer..."
		add_btn.tooltip_text = "Import a .glb / .gltf and attach it to this node"
		add_btn.focus_mode = Control.FOCUS_NONE
		add_btn.add_theme_color_override("font_color", C_PRIMARY)
		add_btn.pressed.connect(_on_choose_glb_pressed)
		btn_row.add_child(add_btn)

		if _placeholder_cb.is_valid():
			var ph_btn := Button.new()
			ph_btn.text = "Use cube placeholder"
			ph_btn.flat = true
			ph_btn.focus_mode = Control.FOCUS_NONE
			ph_btn.add_theme_color_override("font_color", C_TEXT_S)
			ph_btn.add_theme_font_size_override("font_size", 10)
			ph_btn.tooltip_text = "Spawn a temporary cube in the world (no GLB)"
			ph_btn.pressed.connect(func() -> void:
				if _placeholder_cb.is_valid() and not _item_id.is_empty():
					_placeholder_cb.call(_item_id)
			)
			btn_row.add_child(ph_btn)

	_form_vbox.add_child(_wrap_margin(btn_row, 12, 6))

	if not model_id.is_empty():
		_hint_label(I18n.f("Attached model id: {model_id}", {"model_id": model_id}))

	# Manual scene path + device_path under Advanced.
	if _advanced_section("scene_manual", "Advanced · Scene node path",
			"Manual NodePath binding for existing scene devices"):
		_text_field("Scene Node Path", path_val, "specs/scene_device_path")
		_readonly_field("device_path", str(item.get("device_path", "-")))


func _ensure_glb_file_dialog() -> void:
	if _glb_file_dialog != null and is_instance_valid(_glb_file_dialog):
		return
	_glb_file_dialog = FileDialog.new()
	_glb_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_glb_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_glb_file_dialog.filters = PackedStringArray(["*.glb ; GLB", "*.gltf ; GLTF"])
	_glb_file_dialog.title = "Attach GLB to graph node"
	_glb_file_dialog.file_selected.connect(_on_glb_file_selected)
	add_child(_glb_file_dialog)


func _on_choose_glb_pressed() -> void:
	_ensure_glb_file_dialog()
	_glb_file_dialog.popup_centered_ratio(0.6)


func _on_glb_file_selected(path: String) -> void:
	if _model == null or _item_id.is_empty():
		return
	var entry := ModelImporter.import_from_path(path)
	if entry.is_empty():
		_toast("Could not import GLB - check the file path")
		return
	var mid := str(entry.get("id", ""))
	if mid.is_empty():
		_toast("Import failed - no model id")
		return
	var item := _model.get_item(_item_id)
	if item.is_empty():
		return
	var specs: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
	specs["model_id"] = mid
	# Fresh GLB attachment - clear stale placeholder / prior prop binding.
	specs.erase("graph_placeholder")
	specs.erase("bound_prop_id")
	_model.update_item(_item_id, {"specs": specs})
	_toast(I18n.f("Attached “{label}” - Place in 3D when ready", {"label": str(entry.get("label", mid))}))
	if _preview_refresh_cb.is_valid():
		_preview_refresh_cb.call(_item_id)
	_rebuild_current_item()


func _build_advanced_ha_twin_section(item: Dictionary) -> void:
	if not _advanced_section("ha_twin", "Advanced · Live twin (Home Assistant)",
			"Optional - follow real Home Assistant sensors at 1× (Live)"):
		return
	_hint_label("Link a sensor to any of these values. At 1× (Live) the node follows it; at any speed the reading is recorded so you can compare it with the simulation.")
	_build_ha_link_section(item)


func _build_advanced_calibration_section(item: Dictionary) -> void:
	if not _advanced_section("calibrate", "Advanced · Load calibration",
			"Measure real load behavior from HA / meters"):
		return
	_build_load_calibration_section(item)


func _build_ha_link_section(item: Dictionary) -> void:
	# Section title is provided by the Advanced wrapper - keep body only.
	var iid := str(item.get("id", ""))
	var itype := str(item.get("type", ""))
	for f: Dictionary in HaTargets.fields_for_type(itype):
		var tid := HaTargets.item_target_id(iid, str(f["field"]))
		var st: Dictionary = _ha_linker.call("link_status", tid) if _ha_linker != null and _ha_linker.has_method("link_status") else {}
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var lbl := Label.new()
		var unit_s := str(f["unit"])
		lbl.text = str(f["label"]) if unit_s in ["", "bool"] else "%s (%s)" % [f["label"], unit_s]
		lbl.custom_minimum_size.x = 120
		lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		lbl.add_theme_color_override("font_color", C_TEXT_S)
		lbl.add_theme_font_size_override("font_size", 10)
		row.add_child(lbl)
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		UITheme.style_button(btn)
		if bool(st.get("linked", false)):
			var eid := str(st.get("entity_id", ""))
			var txt := "🔗 " + eid
			if bool(st.get("has_value", false)) and not bool(st.get("stale", true)):
				var v := float(st.get("value", 0.0))
				txt = "📡 %s  ·  %s" % [("on" if v >= 0.5 else "off") if unit_s == "bool" else "%.2f %s" % [v, unit_s], eid]
				btn.add_theme_color_override("font_color", Color(0.27, 0.9, 0.42))
			btn.text = txt
			btn.tooltip_text = I18n.f("Linked to {eid}. Click to change or unlink.", {"eid": eid})
		else:
			btn.text = "Link a sensor…"
			btn.tooltip_text = I18n.f("Pick a Home Assistant entity for {label}.", {"label": str(f["label"]).to_lower()})
		btn.pressed.connect(func() -> void:
			var main := get_tree().current_scene
			if main != null and main.has_method("open_ha_links"):
				main.call("open_ha_links", tid))
		row.add_child(btn)
		_form_vbox.add_child(_wrap_margin(row, 12, 2))
	var open_btn := Button.new()
	open_btn.text = "Open Live links…"
	open_btn.focus_mode = Control.FOCUS_NONE
	open_btn.flat = true
	open_btn.add_theme_color_override("font_color", C_PRIMARY)
	open_btn.pressed.connect(func() -> void:
		var main := get_tree().current_scene
		if main != null and main.has_method("open_ha_links"):
			main.call("open_ha_links", HaTargets.item_target_id(iid, str((HaTargets.fields_for_type(itype)[0] as Dictionary)["field"]))))
	_form_vbox.add_child(_wrap_margin(open_btn, 12, 8))


## Shelly Pro 4PM circuit switch controls.
## Shows a row per circuit with the live state and a Toggle button that calls
## InverterBridge.toggle_shelly_output(i) via the autoload singleton.
func _build_shelly4pm_controls_section(item: Dictionary) -> void:
	_section("Circuit Switch Controls")
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var itype := str(item.get("type", "shelly4pm"))
	var nchan := clampi(int(specs.get("channel_count", 4)), 1, 40)
	if itype == "breaker_panel":
		var main_row := HBoxContainer.new()
		main_row.add_theme_constant_override("separation", 6)
		var main_lbl := Label.new()
		main_lbl.text = "Main breaker"
		main_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		main_lbl.add_theme_color_override("font_color", C_TEXT_S)
		main_row.add_child(main_lbl)
		var main_on := bool(specs.get("main_on", true))
		var main_state := Label.new()
		main_state.text = "● ON" if main_on else "○ OFF"
		main_state.add_theme_color_override("font_color",
			Color(0.27, 0.9, 0.42) if main_on else C_TEXT_M)
		main_row.add_child(main_state)
		var main_btn := Button.new()
		main_btn.text = "Toggle"
		main_btn.focus_mode = Control.FOCUS_NONE
		main_btn.flat = true
		main_btn.add_theme_color_override("font_color", C_PRIMARY)
		var capt_id := str(item.get("id", ""))
		main_btn.pressed.connect(func() -> void:
			_simulate_passthrough_flag(capt_id, "main_on"))
		main_row.add_child(main_btn)
		_form_vbox.add_child(_wrap_margin(main_row, 12, 3))
	for ci: int in nchan:
		var ci_name  := specs.get("c%d_name" % ci, "Circuit %d" % ci) as String
		var ci_on    := bool(specs.get("c%d_on" % ci, false))
		var ci_power := float(specs.get("c%d_power_w" % ci, 0.0))

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)

		# Circuit label
		var lbl := Label.new()
		lbl.text = ci_name
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_color_override("font_color", C_TEXT_S)
		lbl.add_theme_font_size_override("font_size", 11)
		row.add_child(lbl)

		# Wattage
		var watt_lbl := Label.new()
		watt_lbl.text = "%.0fW" % ci_power
		watt_lbl.add_theme_color_override("font_color", C_AMBER if ci_on else C_TEXT_M)
		watt_lbl.add_theme_font_size_override("font_size", 11)
		row.add_child(watt_lbl)

		# ON / OFF badge
		var state_lbl := Label.new()
		state_lbl.text = "● ON" if ci_on else "○ OFF"
		state_lbl.add_theme_color_override("font_color",
			Color(0.27, 0.9, 0.42) if ci_on else C_TEXT_M)
		state_lbl.add_theme_font_size_override("font_size", 11)
		row.add_child(state_lbl)

		# Toggle button - behaviour depends on global SimMode:
		#   LIVE     → talk to HA via InverterBridge (the real switch flips,
		#              and the linker mirrors the new state back into specs).
		#   SIMULATE → flip the simulated c%d_on bit directly so the canvas
		#              and any downstream simulation reflect the change
		#              without affecting the user's real network.
		var btn := Button.new()
		btn.text = "Toggle"
		btn.focus_mode = Control.FOCUS_NONE
		btn.flat = true
		btn.add_theme_color_override("font_color", C_PRIMARY)
		var circuit_idx := ci   # capture by value
		var captured_item_id: String = item.get("id", "") as String
		btn.pressed.connect(func() -> void:
			var sm: Node = get_node_or_null("/root/SimMode")
			var is_live: bool = sm != null and bool(sm.call("is_live"))
			var it0 := _model.get_item(captured_item_id) if _model != null else {}
			var ty0 := str(it0.get("type", ""))
			# LIVE: flip the REAL switch this channel is linked to (Live
			# links); the reading coming back updates the node.
			var sw_tid := HaTargets.item_target_id(captured_item_id, "c%d_switch" % circuit_idx)
			var sw: Dictionary = _ha_linker.call("link_for_target", sw_tid) if _ha_linker != null and _ha_linker.has_method("link_for_target") else {}
			var ha: Node = get_node_or_null("/root/HomeAssistant")
			if is_live and ty0 == "shelly4pm" and not sw.is_empty() and ha != null:
				var seid := str(sw.get("entity_id", ""))
				ha.call("call_service", seid.get_slice(".", 0), "toggle", seid)
			else:
				_simulate_shelly_toggle(captured_item_id, circuit_idx)
		)
		row.add_child(btn)

		_form_vbox.add_child(_wrap_margin(row, 12, 3))


## Flip a Shelly 4PM / Spiderbox / breaker circuit on/off in the graph model —
## used in SIMULATE (and for non-HA passthrough types), so wired loads shed when
## the channel is OFF.
func _simulate_shelly_toggle(item_id: String, circuit_idx: int) -> void:
	_simulate_passthrough_flag(item_id, "c%d_on" % circuit_idx)


func _simulate_passthrough_flag(item_id: String, key: String) -> void:
	if _model == null or item_id.is_empty() or key.is_empty():
		return
	var it := _model.get_item(item_id)
	if it.is_empty():
		return
	var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
	specs[key] = not bool(specs.get(key, false))
	_model.update_item(item_id, {"specs": specs})
	_rebuild_for_item(_model.get_item(item_id))


# ---------------------------------------------------------------------------
# Load behavior calibration
# ---------------------------------------------------------------------------

const _LOAD_TYPE_OPTIONS := [
	{"key": "unknown",   "label": "Unknown",                                  "hint": "Just record min / avg / max."},
	{"key": "resistive", "label": "Resistive (heaters, LEDs, kettles)",      "hint": "Single steady wattage. 30 s is plenty."},
	{"key": "inductive", "label": "Inductive (fridges, motors, pumps)",      "hint": "Captures startup surge + run wattage. Run for several cycles for best accuracy."},
	{"key": "battery",   "label": "Battery-powered (phones, laptops, EUCs)", "hint": "Constant charge until full. Set capacity for full-charge ETA."},
	{"key": "batch",     "label": "Batch (coffee maker, oven, wash cycle)",  "hint": "Energy per batch. Run exactly one batch during the window."},
]


func _build_load_calibration_section(item: Dictionary) -> void:
	# When nested under Advanced, the wrapper already provides the title.
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var item_id: String = item.get("id", "") as String
	var current_type: String = str(specs.get("load_type", "unknown"))
	var window_s: float = float(specs.get("calibration_window_s", 30.0))
	var capacity_wh: float = float(specs.get("battery_capacity_wh", 0.0))
	var batch_output: String = str(specs.get("batch_output", ""))
	var batch_count: float = float(specs.get("batch_count", 1.0))
	var calib: Dictionary = (specs.get("load_calibration", {}) as Dictionary)

	# ---- Type dropdown ----
	var type_row := _row_container()
	var type_hbox: HBoxContainer = type_row.get_child(0)
	type_hbox.add_child(_key_label("Type"))
	var type_opt := OptionButton.new()
	type_opt.focus_mode = Control.FOCUS_NONE
	type_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	type_opt.add_theme_font_size_override("font_size", 11)
	for i: int in _LOAD_TYPE_OPTIONS.size():
		var def: Dictionary = _LOAD_TYPE_OPTIONS[i]
		type_opt.add_item(str(def.get("label", "")), i)
		if str(def.get("key", "")) == current_type:
			type_opt.select(i)
	type_opt.item_selected.connect(func(idx: int) -> void:
		var key: String = str(_LOAD_TYPE_OPTIONS[idx].get("key", "unknown"))
		_set_spec(item_id, "load_type", key)
		# Re-render so type-specific fields appear/disappear.
		var refreshed := _model.get_item(item_id)
		if not refreshed.is_empty():
			_rebuild_for_item(refreshed)
	)
	type_hbox.add_child(type_opt)
	_form_vbox.add_child(type_row)

	# Hint label for the selected type.
	var hint_text: String = ""
	for def: Dictionary in _LOAD_TYPE_OPTIONS:
		if str(def.get("key", "")) == current_type:
			hint_text = str(def.get("hint", ""))
			break
	if not hint_text.is_empty():
		var hint := Label.new()
		hint.text = hint_text
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.add_theme_color_override("font_color", C_TEXT_M)
		hint.add_theme_font_size_override("font_size", 10)
		_form_vbox.add_child(_wrap_margin(hint, 12, 4))

	# ---- Window length ----
	_num_field("Window (s)", window_s, "specs/calibration_window_s", 1.0, 86400.0, 1.0)

	# ---- Type-specific fields ----
	if current_type == "battery":
		_num_field("Battery Capacity (Wh)", capacity_wh,
			"specs/battery_capacity_wh", 0.0, 1000000.0, 1.0)
	elif current_type == "batch":
		_text_field("Batch Output", batch_output, "specs/batch_output")
		_num_field("Units / Batch", batch_count,
			"specs/batch_count", 0.001, 100000.0, 0.5)

	# ---- Live progress display ----
	var live_card := PanelContainer.new()
	var live_sb := StyleBoxFlat.new()
	live_sb.bg_color = Color(C_PANEL.r * 0.7, C_PANEL.g * 0.7, C_PANEL.b * 0.7, 1.0)
	live_sb.set_border_width_all(1)
	live_sb.border_color = Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.18)
	live_sb.set_corner_radius_all(4)
	live_sb.content_margin_left   = 10.0
	live_sb.content_margin_right  = 10.0
	live_sb.content_margin_top    = 6.0
	live_sb.content_margin_bottom = 6.0
	live_card.add_theme_stylebox_override("panel", live_sb)
	var live_box := VBoxContainer.new()
	live_box.add_theme_constant_override("separation", 2)
	live_card.add_child(live_box)

	_cal_status_lbl    = _cal_make_label("Idle.", C_TEXT_S, 11)
	_cal_remaining_lbl = _cal_make_label("Time remaining: -", C_TEXT_M, 10)
	_cal_live_lbl      = _cal_make_label("Live: - W", C_TEXT, 10)
	_cal_avg_lbl       = _cal_make_label("Average: - W", C_TEXT, 10)
	_cal_peak_lbl      = _cal_make_label("Peak: - W", C_TEXT, 10)
	live_box.add_child(_cal_status_lbl)
	live_box.add_child(_cal_remaining_lbl)
	live_box.add_child(_cal_live_lbl)
	live_box.add_child(_cal_avg_lbl)
	live_box.add_child(_cal_peak_lbl)

	# ---- Live waveform graph ----
	_cal_graph = _CAL_GRAPH_SCRIPT.new()
	_cal_graph.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cal_graph.custom_minimum_size = Vector2(0, 110)
	live_box.add_child(_cal_graph)
	# If a calibration is already running for this same item, seed the graph
	# with the current buffer so it appears immediately.  The next progress
	# tick (within one frame) will refresh statistics + the now-line.
	if _calibrator != null and _calibrator.is_running() \
			and _calibrator.current_item_id() == item_id:
		_cal_graph.set_data(_calibrator.get_samples(),
			_calibrator.get_duration_s(), 0.0, 0.0, 0.0, 0.0)

	_form_vbox.add_child(_wrap_margin(live_card, 12, 4))

	# ---- Action button ----
	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 8)
	_cal_btn = Button.new()
	_cal_btn.focus_mode = Control.FOCUS_NONE
	_cal_btn.flat = true
	_cal_btn.add_theme_color_override("font_color", C_PRIMARY)
	_cal_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cal_btn.text = _calibrate_button_text(item_id)
	_cal_btn.pressed.connect(_on_calibrate_pressed.bind(item_id))
	btn_row.add_child(_cal_btn)
	_form_vbox.add_child(_wrap_margin(btn_row, 12, 4))

	# ---- Last-calibration summary ----
	if not calib.is_empty():
		_render_calibration_summary(calib)
	_build_signature_section(item, calib)


## The curve this load actually follows: the generic family, or a trace the
## player kept. Clearing the trace puts the generic family back.
func _build_signature_section(item: Dictionary, calib: Dictionary) -> void:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var item_id := str(item.get("id", ""))
	if item_id.is_empty():
		return
	var fam := str(specs.get("signature_family", ""))
	_section("Power signature")
	var preview: Dictionary = PowerSignature.preview(specs, item_id)
	var graph: Control = _CAL_GRAPH_SCRIPT.new()
	graph.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	graph.custom_minimum_size = Vector2(0, 110)
	_form_vbox.add_child(_wrap_margin(graph, 12, 4))
	graph.set_data(preview.get("samples", []), float(preview.get("duration_s", 60.0)),
		float(preview.get("avg_w", 0.0)), float(preview.get("peak_w", 0.0)), 0.0, -1.0)
	var words := "Steady" if fam.is_empty() or fam == "steady" else fam.replace("_", " ")
	if fam == "measured":
		words = "Measured trace"
	_readonly_field("Curve", words.capitalize())
	if fam == "inductive_cyclic" or fam == "inductive_start":
		_num_field("Inrush ×", float(specs.get("inrush_mult", 5.0)), "specs/inrush_mult", 1.0, 20.0, 0.1)
		_num_field("Inrush (s)", float(specs.get("inrush_s", 0.5)), "specs/inrush_s", 0.05, 5.0, 0.05)
	if fam == "battery" or str(specs.get("load_type", "")) == "battery":
		_num_field("Pack (Wh)", float(specs.get("capacity_wh", specs.get("battery_capacity_wh", 0.0))),
			"specs/capacity_wh", 0.0, 200000.0, 1.0)
		var start := Button.new()
		start.focus_mode = Control.FOCUS_NONE
		start.flat = true
		start.text = "Start a charge now"
		start.add_theme_color_override("font_color", C_PRIMARY)
		start.pressed.connect(_on_signature_charge_now.bind(item_id))
		_form_vbox.add_child(_wrap_margin(start, 12, 2))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var trace: Array = calib.get("trace", []) as Array
	if trace.size() >= 2 and fam != "measured":
		var use := Button.new()
		use.focus_mode = Control.FOCUS_NONE
		use.flat = true
		use.text = "Use this trace"
		use.add_theme_color_override("font_color", C_PRIMARY)
		use.pressed.connect(_on_signature_use_trace.bind(item_id))
		row.add_child(use)
	var csv := Button.new()
	csv.focus_mode = Control.FOCUS_NONE
	csv.flat = true
	csv.text = "Import CSV"
	csv.add_theme_color_override("font_color", C_PRIMARY)
	csv.pressed.connect(_on_signature_import_csv.bind(item_id))
	row.add_child(csv)
	if fam == "measured":
		var clear := Button.new()
		clear.focus_mode = Control.FOCUS_NONE
		clear.flat = true
		clear.text = "Use the generic curve"
		clear.add_theme_color_override("font_color", C_TEXT)
		clear.pressed.connect(_on_signature_clear_trace.bind(item_id))
		row.add_child(clear)
	_form_vbox.add_child(_wrap_margin(row, 12, 4))


func _on_signature_use_trace(item_id: String) -> void:
	if _model == null:
		return
	var it := _model.get_item(item_id)
	if it.is_empty():
		return
	var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
	var calib: Dictionary = specs.get("load_calibration", {}) as Dictionary
	var trace: Array = calib.get("trace", []) as Array
	if trace.size() < 2:
		_toast("That calibration has no trace to keep.")
		return
	var kind := str(calib.get("type", specs.get("load_type", "")))
	var loop := kind != "battery" and kind != "batch"
	_apply_signature_patch(item_id, PowerSignature.apply_trace(specs, trace, loop))
	_toast("Using the measured trace.")


func _on_signature_clear_trace(item_id: String) -> void:
	if _model == null:
		return
	var it := _model.get_item(item_id)
	if it.is_empty():
		return
	var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
	_apply_signature_patch(item_id, PowerSignature.clear_trace(specs))
	_toast("Back to the generic curve.")


func _on_signature_charge_now(item_id: String) -> void:
	var h := _inspector_abs_hours()
	if h < 0.0:
		_toast("The clock is not running.")
		return
	_set_spec(item_id, "charge_started_h", h)
	_toast("Charge started.")
	if _model != null:
		var it := _model.get_item(item_id)
		if not it.is_empty() and item_id == _item_id:
			_rebuild_for_item(it)


func _on_signature_import_csv(item_id: String) -> void:
	_sig_csv_item_id = item_id
	if _sig_csv_dialog == null or not is_instance_valid(_sig_csv_dialog):
		_sig_csv_dialog = FileDialog.new()
		_sig_csv_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_sig_csv_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_sig_csv_dialog.filters = PackedStringArray(["*.csv ; Power trace (t, watts)"])
		_sig_csv_dialog.title = "Import a power trace"
		_sig_csv_dialog.file_selected.connect(_on_signature_csv_selected)
		add_child(_sig_csv_dialog)
	_sig_csv_dialog.popup_centered(Vector2i(720, 480))


func _on_signature_csv_selected(path: String) -> void:
	var item_id := _sig_csv_item_id
	if _model == null or item_id.is_empty():
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		_toast("Could not read that file.")
		return
	var text := f.get_as_text()
	f.close()
	var trace := PowerSignature.parse_csv(text)
	if trace.size() < 2:
		_toast("Need at least two rows of t_seconds, watts.")
		return
	var it := _model.get_item(item_id)
	if it.is_empty():
		return
	var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
	var fam := str(specs.get("signature_family", ""))
	var kind := str(specs.get("load_type", ""))
	var loop := fam != "battery" and kind != "battery" and kind != "batch"
	_apply_signature_patch(item_id, PowerSignature.apply_trace(specs, trace, loop))
	_toast(I18n.f("Imported {trace} points.", {"trace": "%d" % trace.size()}))


func _apply_signature_patch(item_id: String, patch: Dictionary) -> void:
	if _model == null or item_id.is_empty():
		return
	var it := _model.get_item(item_id)
	if it.is_empty():
		return
	var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
	specs.merge(patch, true)
	_model.update_item(item_id, {"specs": specs})
	if item_id == _item_id:
		_rebuild_for_item(_model.get_item(item_id))


func _inspector_abs_hours() -> float:
	var tree := get_tree()
	if tree == null:
		return -1.0
	var main := tree.current_scene
	if main != null and main.has_method("get_absolute_hours"):
		return float(main.call("get_absolute_hours"))
	return -1.0


func _cal_make_label(txt: String, color: Color, fsize: int) -> Label:
	var l := Label.new()
	l.text = txt
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", fsize)
	return l


func _calibrate_button_text(item_id: String) -> String:
	if _calibrator != null and _calibrator.is_running() \
			and _calibrator.current_item_id() == item_id:
		return "■  Stop calibration"
	return "▶  Calibrate Load"


func _render_calibration_summary(calib: Dictionary) -> void:
	var ctype: String = str(calib.get("type", "unknown"))
	_section(I18n.f("Calibration Result ({ctype})", {"ctype": ctype.capitalize()}))

	# Embedded saved waveform trace (if any).
	var trace: Array = (calib.get("trace", []) as Array)
	if not trace.is_empty():
		var graph: Control = _CAL_GRAPH_SCRIPT.new()
		graph.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		graph.custom_minimum_size = Vector2(0, 110)
		_form_vbox.add_child(_wrap_margin(graph, 12, 4))
		graph.set_data(trace,
			float(calib.get("duration_s", 30.0)),
			float(calib.get("avg_w", 0.0)),
			float(calib.get("peak_w", 0.0)),
			0.0, -1.0)

	var ts: int = int(calib.get("calibrated_at", 0))
	var dt := Time.get_datetime_string_from_unix_time(ts) if ts > 0 else "-"
	_readonly_field("Calibrated", dt)
	_readonly_field("Samples",    str(int(calib.get("sample_count", 0))))
	_readonly_field("Window",     "%.0f s" % float(calib.get("duration_s", 0.0)))
	_readonly_field("Min / Avg / Max",
		"%.0f / %.0f / %.0f W" % [
			float(calib.get("min_w", 0.0)),
			float(calib.get("avg_w", 0.0)),
			float(calib.get("max_w", 0.0)),
		])
	match ctype:
		"resistive":
			_readonly_field("Steady draw", "%.0f W" % float(calib.get("steady_w", 0.0)))
		"inductive":
			_readonly_field("Run draw",     "%.0f W" % float(calib.get("run_w", 0.0)))
			_readonly_field("Surge draw",   "%.0f W" % float(calib.get("surge_w", 0.0)))
			_readonly_field("Surge length", "%.2f s" % float(calib.get("surge_duration_s", 0.0)))
		"battery":
			_readonly_field("Charge draw",  "%.0f W" % float(calib.get("charge_w", 0.0)))
			var cap_wh := float(calib.get("capacity_wh", 0.0))
			if cap_wh > 0.0:
				_readonly_field("Capacity",     I18n.f("{cap_wh} Wh", {"cap_wh": "%.0f" % cap_wh}))
				var eta_s := float(calib.get("estimated_full_s", 0.0))
				_readonly_field("Full-charge ETA", _format_duration(eta_s))
		"batch":
			_readonly_field("Energy / batch", I18n.f("{batch_energy_wh} Wh", {"batch_energy_wh": "%.1f" % (float(calib.get("batch_energy_wh", 0.0)))}))
			_readonly_field("Duration",       _format_duration(float(calib.get("batch_duration_s", 0.0))))
			var bo := str(calib.get("batch_output", ""))
			if not bo.is_empty():
				_readonly_field("Output",     bo)
			var bc := float(calib.get("batch_count", 0.0))
			if bc > 0.0:
				_readonly_field("Wh / unit",  "%.2f" % float(calib.get("wh_per_unit", 0.0)))


func _format_duration(s: float) -> String:
	if s <= 0.0:
		return "-"
	if s < 60.0:
		return "%.0f s" % s
	if s < 3600.0:
		return I18n.f("{value} min", {"value": "%.1f" % ((s / 60.0))})
	return "%.2f h" % (s / 3600.0)


func _on_calibrate_pressed(item_id: String) -> void:
	_ensure_calibrator()
	if _calibrator.is_running():
		_calibrator.cancel()
		return
	if _model == null:
		return
	var item := _model.get_item(item_id)
	if item.is_empty():
		return
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var pl: Dictionary = _ha_linker.call("link_for_target", HaTargets.item_target_id(item_id, "power")) if _ha_linker != null else {}
	var sl: Dictionary = _ha_linker.call("link_for_target", HaTargets.item_target_id(item_id, "switch")) if _ha_linker != null else {}
	if pl.is_empty():
		_toast("Link a power sensor to this load first (Live twin → Power).")
		return
	var ok: bool = _calibrator.start({
		"item_id":         item_id,
		"load_type":       str(specs.get("load_type", "unknown")),
		"duration_s":      float(specs.get("calibration_window_s", 30.0)),
		"power_role":      "power",
		"switch_entity":   str(sl.get("entity_id", "")),
		"capacity_wh":     float(specs.get("battery_capacity_wh", 0.0)),
		"batch_output":    str(specs.get("batch_output", "")),
		"batch_count":     float(specs.get("batch_count", 1.0)),
	})
	if not ok:
		_toast("Calibrator could not start.")
		return
	if _cal_btn != null:
		_cal_btn.text = "■  Stop calibration"
	if _cal_status_lbl != null:
		_cal_status_lbl.text = "Recording..."
		_cal_status_lbl.add_theme_color_override("font_color", C_AMBER)


func _ensure_calibrator() -> void:
	if _calibrator != null and is_instance_valid(_calibrator):
		return
	_calibrator = _CALIBRATOR_SCRIPT.new()
	_calibrator.name = "LoadCalibrator"
	add_child(_calibrator)
	_calibrator.setup(_model, _ha_linker)
	_calibrator.progress.connect(_on_calibrator_progress)
	_calibrator.completed.connect(_on_calibrator_completed)
	_calibrator.cancelled.connect(_on_calibrator_cancelled)


func _on_calibrator_progress(remaining_s: float, samples: int,
		current_w: float, avg_w: float, peak_w: float) -> void:
	if _cal_remaining_lbl != null:
		_cal_remaining_lbl.text = I18n.f("Time remaining: {remaining_s}   ({samples})", {
			"remaining_s": _format_duration(remaining_s),
			"samples": UiText.count(samples, "sample"),
		})
	if _cal_live_lbl != null:
		_cal_live_lbl.text = I18n.f("Live: {current_w} W", {"current_w": "%.1f" % current_w})
	if _cal_avg_lbl != null:
		_cal_avg_lbl.text = I18n.f("Average: {avg_w} W", {"avg_w": "%.1f" % avg_w})
	if _cal_peak_lbl != null:
		_cal_peak_lbl.text = I18n.f("Peak: {peak_w} W", {"peak_w": "%.1f" % peak_w})
	if _cal_graph != null and is_instance_valid(_cal_graph) \
			and _calibrator != null:
		var dur: float = _calibrator.get_duration_s()
		var elapsed: float = maxf(0.0, dur - remaining_s)
		_cal_graph.set_data(_calibrator.get_samples(),
			dur, avg_w, peak_w, current_w, elapsed)


func _on_calibrator_completed(item_id: String, _results: Dictionary) -> void:
	_toast("Calibration complete.")
	if _model == null:
		return
	var it := _model.get_item(item_id)
	if not it.is_empty() and item_id == _item_id:
		_rebuild_for_item(it)


func _on_calibrator_cancelled(_item_id: String) -> void:
	if _cal_status_lbl != null:
		_cal_status_lbl.text = "Cancelled."
		_cal_status_lbl.add_theme_color_override("font_color", C_TEXT_M)
	if _cal_btn != null:
		_cal_btn.text = "▶  Calibrate Load"


## Tiny helper used by the load-type dropdown to commit a single spec field
## without rebuilding the entire form.
func _set_spec(item_id: String, key: String, value: Variant) -> void:
	if _model == null or item_id.is_empty():
		return
	var it := _model.get_item(item_id)
	if it.is_empty():
		return
	var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
	specs[key] = value
	_model.update_item(item_id, {"specs": specs})


## F-021 Phase 2: a load that can run on DC. "Runs on DC" gives it + and −
## terminals; wired to the battery (straight, through a DC-DC converter or a
## controller's load output) it runs off the bank and leaves the AC sum.
func _build_dc_power_section(item: Dictionary, specs: Dictionary) -> void:
	_section("Power from DC")
	var iid := str(item.get("id", ""))
	var row := _row_container()
	var h: HBoxContainer = row.get_child(0) as HBoxContainer
	h.add_child(_key_label("Runs on DC"))
	var cb := CheckBox.new()
	cb.name = "dc_in"
	cb.button_pressed = bool(specs.get("dc_in", false))
	cb.focus_mode = Control.FOCUS_NONE
	cb.tooltip_text = ("Give it + and − DC terminals. Wired to the battery (straight, through a DC-DC "
		+ "converter, or a charge controller's load output) it runs off the bank, so it keeps running "
		+ "with the inverter off and costs no inverter loss. Wired only to AC it stays an AC load.")
	cb.toggled.connect(func(on: bool) -> void:
		_commit_field("specs/dc_in", on)
		_rebuild_current_item())
	h.add_child(cb)
	_form_vbox.add_child(row)
	if not bool(specs.get("dc_in", false)):
		return
	_num_field("DC voltage (V)", float(specs.get("dc_v", 12.0)), "specs/dc_v", 3.0, 60.0, 1.0)
	if _model == null:
		return
	var topo := GraphDcLoad.topology(_model)
	var path: Dictionary = (topo["loads"] as Dictionary).get(iid, {}) as Dictionary
	if path.is_empty():
		var why := str((topo["off_bank"] as Dictionary).get(iid, ""))
		_readonly_field("Fed from", why if not why.is_empty() else "AC (its DC + / − not wired)")
		return
	var via := "The battery, directly"
	var ctrl := str(path.get("terminal", ""))
	if not ctrl.is_empty():
		var cit := _model.get_item(ctrl)
		via = I18n.f("{name}'s load output", {"name": str((cit.get("specs", {}) as Dictionary).get("name", "controller"))})
	elif not (path.get("converters", []) as Array).is_empty():
		via = I18n.f("DC-DC converter, {eff} %", {"eff": "%.0f" % (100.0 * float(path.get("eff", 1.0)))})
	_readonly_field("Fed from", via)


## F-021 Phase 2: a charge controller's load output (and a DC-DC converter's
## output): what cuts it off and brings it back, as the bank's charge.
func _build_load_output_section(item: Dictionary, specs: Dictionary) -> void:
	var is_conv := str(specs.get("kind", "")) == "dc_dc"
	if float(specs.get("max_load_amps", 0.0)) <= 0.0 and not is_conv:
		return
	_section("DC-DC converter" if is_conv else "Load output")
	if is_conv:
		var ce := GraphDcLoad.conversion_efficiency(specs)
		_num_field("Efficiency (%)", 100.0 * ce, "specs/conversion_efficiency_pct", 50.0, 100.0, 1.0)
		return
	_num_field("Max load (A)", float(specs.get("max_load_amps", 0.0)), "specs/max_load_amps", 0.0, 200.0, 1.0)
	var lvd := float(specs.get("lvd_soc_pct", 100.0 * GraphDcLoad.LVD_SOC_DEFAULT))
	var lvr := float(specs.get("lvr_soc_pct", 100.0 * GraphDcLoad.LVR_SOC_DEFAULT))
	_num_field("Cut off at (% charge)", lvd, "specs/lvd_soc_pct", 0.0, 90.0, 1.0)
	_num_field("Back on at (% charge)", lvr, "specs/lvr_soc_pct", 5.0, 100.0, 1.0)
	if not specs.has("lvd_soc_pct") and not specs.has("lvd_v"):
		_readonly_field("Note", "Estimated cut-off (20 % / 40 %): set the controller's own if you know them.")
	var tree := get_tree()
	var su: Node = tree.current_scene.find_child("SolarUI", true, false) if tree != null and tree.current_scene != null else null
	if su != null and su.has_method("load_terminal_cut") and bool(su.call("load_terminal_cut", str(item.get("id", "")))):
		_readonly_field("Now", "Cut off: the battery is low")


## A greenhouse's fan / heater / lamp / vent load: the house's controller runs
## it unless the player (or a rule writing specs.gh_manual) says on or off.
func _build_greenhouse_manual_row(item: Dictionary) -> void:
	_section("Greenhouse control")
	var iid := str(item.get("id", ""))
	var cur := str((item.get("specs", {}) as Dictionary).get("gh_manual", ""))
	var ob := OptionButton.new()
	ob.focus_mode = Control.FOCUS_NONE
	ob.tooltip_text = "Who switches it: the greenhouse's controller (its setpoints), or always on / off"
	var opts := [["", "Controller decides"], ["on", "Always on"], ["off", "Always off"]]
	for i in opts.size():
		ob.add_item(str(opts[i][1]), i)
		if str(opts[i][0]) == cur:
			ob.select(i)
	ob.item_selected.connect(func(i: int) -> void:
		var it := _model.get_item(iid) if _model != null else {}
		if it.is_empty():
			return
		var sp: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
		sp["gh_manual"] = str(opts[i][0])
		_model.update_item(iid, {"specs": sp}))
	_form_vbox.add_child(ob)


func _build_compound_section(item: Dictionary) -> void:
	_section("Nested Graph")
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var kind: String = str(specs.get("compound_kind", ""))
	_readonly_field("Child nodes", str(int(specs.get("child_count", 0))))
	_readonly_field("Input ports", str(int(specs.get("port_in_count", 0))))
	_readonly_field("Output ports", str(int(specs.get("port_out_count", 0))))
	if kind == "array" or kind == "pv_design":
		_build_array_layout_row(item)
	if CabinAir.is_seal(item):
		_build_seal_section(item)
	if kind == "array":
		_readonly_field("Kind", "Solar Array")
		_readonly_field("Topology", str(specs.get("array_topology", "-")))
		_readonly_field("Panels", str(int(specs.get("array_panel_units", specs.get("child_count", 0)))))
		_readonly_field("Vmp / Voc", "%.1fV / %.1fV" % [float(specs.get("array_equiv_vmp", 0.0)), float(specs.get("array_equiv_voc", 0.0))])
		_readonly_field("Imp / Isc", "%.1fA / %.1fA" % [float(specs.get("array_equiv_imp", 0.0)), float(specs.get("array_equiv_isc", 0.0))])
		_readonly_field("Array Power", "%.0fW" % float(specs.get("array_equiv_wmp", 0.0)))
		_build_array_module_dims_editor(item)
		_build_array_bulk_panel_editor(item)
	elif kind == "battery_bank":
		_readonly_field("Kind", "Battery Bank")
	elif kind == "load_group":
		_readonly_field("Kind", "Load Group")
		_readonly_field("Combined draw", "%.0f W" % float(specs.get("avg_watts", 0.0)))
		_readonly_field("Rated max", "%.0f W" % float(specs.get("max_watts", 0.0)))
		_readonly_field("Summary", str(specs.get("summary", "")))
	if bool(specs.get("greenhouse_system", false)):
		_section("Greenhouse")
		if specs.has("gh_t_air"):
			_readonly_field("Inside", I18n.f("{gh_t_air} °C · {gh_rh} % RH", {"gh_t_air": "%.1f" % float(specs["gh_t_air"]), "gh_rh": "%d" % (int(specs.get("gh_rh", 0)))}))
			_readonly_field("Outside", "%.1f °C" % float(specs.get("gh_t_out", 0.0)))
			_readonly_field("Water barrels", "%.1f °C" % float(specs.get("gh_t_water", 0.0)))
			_readonly_field("Light today", I18n.f("{gh_dli} mol/m²", {"gh_dli": "%.1f" % (float(specs.get("gh_dli", 0.0)))}))
			_readonly_field("Vents", I18n.f("{gh_vent_pct} % open", {"gh_vent_pct": "%d" % (int(specs.get("gh_vent_pct", 0)))}))
			var on: PackedStringArray = PackedStringArray()
			for k in [["gh_fans", "fans"], ["gh_heater", "heater"], ["gh_lights", "lamps"]]:
				if bool(specs.get(k[0], false)):
					on.append(str(k[1]))
			_readonly_field("Running", ", ".join(on) if not on.is_empty() else "nothing")
			_readonly_field("Electricity", "%.0f W" % float(specs.get("gh_power_w", 0.0)))
		else:
			_readonly_field("Inside", "starts with the clock")
		var gh_prop := str(specs.get("greenhouse_prop_id", ""))
		var gh_btn := Button.new()
		gh_btn.text = "Open in Greenhouse designer"
		gh_btn.focus_mode = Control.FOCUS_NONE
		gh_btn.tooltip_text = "Change the house, its beds, lamps, vents or controller"
		gh_btn.pressed.connect(func() -> void:
			load("res://scenes/ui/greenhouselab_modal.gd").call("open", get_tree(), {"prop_id": gh_prop}))
		_form_vbox.add_child(gh_btn)
		_readonly_field("Rules", "greenhouse.<name>.temp / .rh / .dli / .vent in automations; set a fan, heater or lamp node's Manual to on / off to take it from the controller")
	if specs.has("pv_wp") or specs.has("battery_kwh") or specs.has("camp_lot_id"):
		_section("Camp power")
		_readonly_field("Solar", "%.0f W" % float(specs.get("pv_wp", 0.0)))
		_readonly_field("Battery", I18n.f("{battery_kwh} kWh", {"battery_kwh": "%.1f" % (float(specs.get("battery_kwh", 0.0)))}))
		_readonly_field("Inverter", "%.0f W" % float(specs.get("inverter_w", 0.0)))
		_readonly_field("Night load", "%.0f W" % float(specs.get("base_load_w", 0.0)))
		if bool(specs.get("camp_power_real", false)):
			_readonly_field("Parts", "Panel, battery, inverter and night load inside this camp")
		else:
			var real_btn := Button.new()
			real_btn.text = "Make it real"
			real_btn.focus_mode = Control.FOCUS_NONE
			real_btn.tooltip_text = "Turns these four numbers into a panel, a battery, an inverter and a night load inside the camp. The watts stay the same."
			var camp_id := str(item.get("id", ""))
			real_btn.pressed.connect(func() -> void:
				var gv := ServiceLocator.graph()
				if gv != null and gv.has_method("make_camp_power_real"):
					gv.call("make_camp_power_real", camp_id)
			)
			_form_vbox.add_child(real_btn)
	# Promoted ports (the super-node's external interface) with live net flow,
	# then the full sub-port toggle list (shown even when nothing is promoted
	# yet — that empty state is exactly when you need the toggles).
	if kind == "":
		_build_exposed_ports_editor(item)
		_build_subport_toggle_list(item)
	var def_id := str(specs.get("definition_id", ""))
	var is_component := not def_id.is_empty()
	var has_identity := is_component \
		or not str(specs.get("bound_prop_id", "")).is_empty() \
		or not str(specs.get("starshade_tag", "")).is_empty() \
		or (bool(specs.get("node_banner", false)) and not str(specs.get("model_id", "")).is_empty())
	var enter_label := "Expand"
	if kind == "array" or kind == "pv_design":
		enter_label = "Expand → Panels"
	elif kind == "battery_bank" or bool(specs.get("display_as_battery", false)) \
			or def_id.contains("battery_bank"):
		enter_label = "Expand → Batteries"
	elif kind == "load_group":
		enter_label = "Expand → Loads"
	elif is_component:
		enter_label = "Expand (keep identity)"
	var row := _row_container()
	var hbox: HBoxContainer = row.get_child(0)
	var enter_btn := Button.new()
	enter_btn.text = enter_label
	enter_btn.tooltip_text = "Open children inside this super-node. Collapse (Esc) returns without losing identity or 3D binding."
	enter_btn.focus_mode = Control.FOCUS_NONE
	enter_btn.flat = true
	enter_btn.add_theme_color_override("font_color", C_PRIMARY)
	enter_btn.pressed.connect(func():
		if _compound_enter_cb.is_valid():
			_compound_enter_cb.call(item.get("id", "") as String)
	)
	hbox.add_child(enter_btn)
	if has_identity:
		var explode_btn := Button.new()
		explode_btn.text = "Explode…"
		explode_btn.tooltip_text = "Destructive: dissolves the shell and drops StarShade / 3D binding. Prefer Expand/Collapse."
		explode_btn.focus_mode = Control.FOCUS_NONE
		explode_btn.flat = true
		explode_btn.add_theme_color_override("font_color", C_AMBER)
		explode_btn.pressed.connect(func():
			if _compound_explode_cb.is_valid():
				_compound_explode_cb.call(item.get("id", "") as String)
			elif _compound_ungroup_cb.is_valid():
				_compound_ungroup_cb.call(item.get("id", "") as String)
		)
		hbox.add_child(explode_btn)
	else:
		var ungroup_btn := Button.new()
		ungroup_btn.text = "Ungroup"
		ungroup_btn.focus_mode = Control.FOCUS_NONE
		ungroup_btn.flat = true
		ungroup_btn.add_theme_color_override("font_color", C_AMBER)
		ungroup_btn.pressed.connect(func():
			if _compound_ungroup_cb.is_valid():
				_compound_ungroup_cb.call(item.get("id", "") as String)
		)
		hbox.add_child(ungroup_btn)
	var pack_btn := Button.new()
	pack_btn.name = "see_inside_circles"
	pack_btn.text = "See inside as circles"
	pack_btn.tooltip_text = "Everything inside this group, nested, as circles inside circles you can zoom through."
	pack_btn.focus_mode = Control.FOCUS_NONE
	pack_btn.flat = true
	pack_btn.add_theme_color_override("font_color", C_PRIMARY)
	var pack_id := str(item.get("id", ""))
	pack_btn.pressed.connect(func() -> void:
		var gv := ServiceLocator.graph()
		if gv != null and gv.has_method("open_circle_pack"):
			gv.call("open_circle_pack", "systems", pack_id))
	_form_vbox.add_child(pack_btn)
	if kind == "":
		var cid := str(item.get("id", ""))
		var is_instance := not str((item.get("specs", {}) as Dictionary).get("definition_id", "")).is_empty()
		var save_btn := Button.new()
		save_btn.text = "Save as Component"
		save_btn.focus_mode = Control.FOCUS_NONE
		save_btn.flat = true
		save_btn.add_theme_color_override("font_color", C_PRIMARY)
		save_btn.pressed.connect(func():
			if _component_save_cb.is_valid():
				_component_save_cb.call(cid)
			else:
				_save_compound_as_preset(item))
		hbox.add_child(save_btn)
		if is_instance:
			var uniq_btn := Button.new()
			uniq_btn.text = "Make Unique"
			uniq_btn.focus_mode = Control.FOCUS_NONE
			uniq_btn.flat = true
			uniq_btn.add_theme_color_override("font_color", C_AMBER)
			uniq_btn.pressed.connect(func():
				if _component_make_unique_cb.is_valid():
					_component_make_unique_cb.call(cid))
			hbox.add_child(uniq_btn)
	_form_vbox.add_child(row)
	if kind == "" and not str((item.get("specs", {}) as Dictionary).get("definition_id", "")).is_empty():
		var lbl := Label.new()
		lbl.text = "⟳ Linked component — edits sync to all instances"
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.add_theme_color_override("font_color", C_TEXT_M)
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_form_vbox.add_child(lbl)


## Serialize a user super-node's child subgraph into the user library as a
## reusable subgraph-template preset (mirror of the built-in COMPOUNDS entries).
func _save_compound_as_preset(item: Dictionary) -> void:
	if _model == null:
		return
	var child_scope := str(item.get("child_scope_id", ""))
	if child_scope.is_empty():
		return
	var kids: Array = _model.get_items_in_scope(child_scope)
	if kids.is_empty():
		return
	for k_v in kids:
		if str((k_v as Dictionary).get("type", "")) == "compound":
			if _toast_cb.is_valid():
				_toast_cb.call("Ungroup nested super-nodes before saving as preset")
			return
	var cx := float(item.get("x", 0.0))
	var cy := float(item.get("y", 0.0))
	var id_map: Dictionary = {}
	var tpl_items: Array = []
	var i := 0
	for k_v in kids:
		var k := k_v as Dictionary
		var lid := "n%d" % i
		i += 1
		id_map[str(k.get("id", ""))] = lid
		tpl_items.append({
			"local_id": lid, "type": str(k.get("type", "")),
			"dx": float(k.get("x", 0.0)) - cx, "dy": float(k.get("y", 0.0)) - cy,
			"specs": (k.get("specs", {}) as Dictionary).duplicate(true),
		})
	var tpl_conns: Array = []
	for c_v in _model.get_connections_in_scope(child_scope):
		var c := c_v as Dictionary
		var s := str(id_map.get(str(c.get("source_item_id", "")), ""))
		var t := str(id_map.get(str(c.get("target_item_id", "")), ""))
		if s.is_empty() or t.is_empty():
			continue
		tpl_conns.append({
			"source": s, "source_handle": str(c.get("source_handle_id", "")),
			"target": t, "target_handle": str(c.get("target_handle_id", "")),
			"polarity": c.get("polarity", "ac"),
			"resource_type": c.get("resource_type", ""),
		})
	var tpl_eps: Array = []
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	for ep_v in (specs.get("exposed_ports", []) as Array):
		var ep := ep_v as Dictionary
		var child_local := str(id_map.get(str(ep.get("child_item_id", "")), ""))
		if child_local.is_empty():
			continue
		tpl_eps.append({
			"handle_id": str(ep.get("handle_id", "")), "child": child_local,
			"child_handle": str(ep.get("child_handle_id", "")),
			"direction": str(ep.get("direction", "in")),
			"polarity": str(ep.get("polarity", "ac")),
			"kind": str(ep.get("kind", "")), "label": str(ep.get("label", "")),
		})
	var name_s := str(specs.get("name", "Super Node"))
	var preset := {
		"type": "compound", "label": name_s, "icon": "🧩",
		"width": float(item.get("width", 200.0)), "height": float(item.get("height", 130.0)),
		"specs": {"name": name_s, "compound_kind": "",
			"summary": str(specs.get("summary", "Nested graph"))},
		"subgraph": {"items": tpl_items, "connections": tpl_conns, "exposed_ports": tpl_eps},
	}
	ComponentPresets.save_user_preset("supernodes", preset)
	if _toast_cb.is_valid():
		_toast_cb.call("Saved '%s' to Super-nodes library" % name_s)


## Lists each promoted port of a generic super-node with its direction, resource
## kind, live net flow (read off the real boundary wire), an editable label, and
## a remove button (drops the port + its handle + boundary wire).
## For a node inside a super-node, list its handles with an Expose/Hide toggle
## that promotes (or unpromotes) that port on the enclosing compound.
func _build_promote_ports_section(item: Dictionary) -> void:
	if _model == null:
		return
	var scope_id := str(item.get("scope_id", "root"))
	if scope_id == "root":
		return
	var sc: Dictionary = _model.get_scope(scope_id)
	var owner := str(sc.get("owner_compound_id", ""))
	if owner.is_empty():
		return
	var comp := _model.get_item(owner)
	if comp.is_empty() or not GraphNesting.is_transparent_compound(comp):
		return
	var handles: Array = item.get("handles", []) as Array
	if handles.is_empty():
		return
	var iid := str(item.get("id", ""))
	var eps: Array = (comp.get("specs", {}) as Dictionary).get("exposed_ports", []) as Array
	_section("Promote to Super-node")
	for h_v in handles:
		var h := h_v as Dictionary
		var hid := str(h.get("id", ""))
		if hid.is_empty():
			continue
		var already := ""
		for ep_v in eps:
			var ep := ep_v as Dictionary
			if str(ep.get("child_item_id", "")) == iid and str(ep.get("child_handle_id", "")) == hid:
				already = str(ep.get("handle_id", ""))
				break
		var row := _row_container()
		var hbox: HBoxContainer = row.get_child(0)
		hbox.add_child(_key_label(hid))
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.flat = true
		if already.is_empty():
			btn.text = "Expose"
			btn.add_theme_color_override("font_color", C_PRIMARY)
			btn.pressed.connect(func(): _expose_child_port(owner, iid, h))
		else:
			btn.text = "Hide"
			btn.add_theme_color_override("font_color", C_AMBER)
			var promoted := already
			btn.pressed.connect(func(): _remove_exposed_port(owner, promoted))
		hbox.add_child(btn)
		_form_vbox.add_child(row)


## Infer in/out when promoting a child handle. Controllers' acOutput (and similar
## AC source ports) have no explicit direction field — defaulting to "in" put
## them on the top edge and broke supernode AC wiring UX.
func _infer_expose_direction(handle: Dictionary) -> String:
	var explicit := str(handle.get("direction", "")).to_lower()
	if explicit == "in" or explicit == "out":
		return explicit
	var hid := str(handle.get("id", "")).to_lower()
	var pol := str(handle.get("polarity", "")).to_lower()
	# Known AC / DC source ports.
	if hid in ["acoutput", "acoutputleft", "acoutputtop", "acoutputbottom",
			"ac_out", "output", "positive", "negative", "pvpositive", "pvnegative"]:
		return "out"
	if hid.begins_with("out_") or hid.begins_with("circuit_"):
		return "out"
	if hid in ["power_in", "ac_in", "input", "pv_in"]:
		return "in"
	if hid.begins_with("in_") or hid.begins_with("res_in_"):
		return "in"
	if hid.begins_with("res_out_"):
		return "out"
	# Fall back to geometry: bottom half → out, top half → in.
	var ry := float(handle.get("ry", 0.0))
	if ry >= 0.6:
		return "out"
	if pol == "ac" and ry >= 0.5:
		return "out"
	return "in"


## Add a new promoted port on `compound_id` fronting (child_id, handle).
func _expose_child_port(compound_id: String, child_id: String, handle: Dictionary) -> void:
	if _model == null:
		return
	var comp := _model.get_item(compound_id)
	if comp.is_empty():
		return
	var specs: Dictionary = (comp.get("specs", {}) as Dictionary).duplicate(true)
	var eps: Array = (specs.get("exposed_ports", []) as Array).duplicate(true)
	var pol := str(handle.get("polarity", "ac"))
	var direction := _infer_expose_direction(handle)
	var base := "%s_%s" % [direction, pol]
	var idx := 1
	var new_hid := "%s_%d" % [base, idx]
	var existing: Dictionary = {}
	for ep_v in eps:
		existing[str((ep_v as Dictionary).get("handle_id", ""))] = true
	while existing.has(new_hid):
		idx += 1
		new_hid = "%s_%d" % [base, idx]
	eps.append({
		"handle_id": new_hid,
		"child_item_id": child_id,
		"child_handle_id": str(handle.get("id", "")),
		"polarity": pol,
		"kind": str(handle.get("resource_kind", "")),
		"label": "",
		"direction": direction,
		"face": GraphNesting.default_face_for_direction(direction),
	})
	specs["exposed_ports"] = eps
	var handles: Array = (comp.get("handles", []) as Array).duplicate(true)
	handles.append({
		"id": new_hid, "polarity": pol, "direction": direction,
		"rx": 0.5, "ry": 0.0 if direction == "in" else 1.0,
	})
	var in_n := 0
	var out_n := 0
	for hh in handles:
		if str((hh as Dictionary).get("direction", "")) == "out":
			out_n += 1
		else:
			in_n += 1
	specs["port_in_count"] = in_n
	specs["port_out_count"] = out_n
	# Face-aware distribution so the new port and its edge-mates spread evenly
	# (and any user-pinned faces on siblings are respected).
	var patched := comp.duplicate(true)
	patched["specs"] = specs
	patched["handles"] = handles
	_model.update_item(compound_id, {"specs": specs,
		"handles": GraphNesting.layout_exposed_handles(patched)})
	_model.changed.emit("reset")
	_notify_boundary_edit(compound_id)


func _build_exposed_ports_editor(item: Dictionary) -> void:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var eps: Array = specs.get("exposed_ports", []) as Array
	if eps.is_empty():
		return
	_section("Promoted Ports")
	var compound_id := str(item.get("id", ""))
	var scope_id := str(item.get("scope_id", "root"))
	for ep_v in eps:
		var ep := ep_v as Dictionary
		var hid := str(ep.get("handle_id", ""))
		var dir := "→ out" if str(ep.get("direction", "in")) == "out" else "in →"
		var kind_s := str(ep.get("kind", ""))
		var flow := _exposed_port_flow(compound_id, hid, scope_id)
		var label := str(ep.get("label", ""))
		if label.is_empty():
			label = hid
		var row := _row_container()
		var hbox: HBoxContainer = row.get_child(0)
		hbox.add_child(_key_label("%s %s" % [dir, ("· " + kind_s) if not kind_s.is_empty() else ""]))
		var name_edit := LineEdit.new()
		name_edit.text = label
		name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_edit.text_submitted.connect(func(t: String):
			_rename_exposed_port(compound_id, hid, t))
		name_edit.focus_exited.connect(func():
			_rename_exposed_port(compound_id, hid, name_edit.text))
		hbox.add_child(name_edit)
		if flow > 0.001:
			var flbl := Label.new()
			flbl.text = "%.1f" % flow
			flbl.add_theme_color_override("font_color", C_PRIMARY)
			hbox.add_child(flbl)
		# Face selector: pin this port to an edge of the collapsed node. The
		# default top-in/bottom-out flow stays until the user chooses; same-face
		# ports auto-distribute along that edge (GraphNesting.layout_exposed_handles).
		var face_opt := OptionButton.new()
		face_opt.focus_mode = Control.FOCUS_NONE
		for f in GraphNesting.PORT_FACES:
			face_opt.add_item(str(f).capitalize())
		face_opt.selected = GraphNesting.PORT_FACES.find(GraphNesting.face_for_port(ep))
		face_opt.item_selected.connect(func(idx: int):
			GraphNesting.set_exposed_port_face(_model, compound_id, hid,
				str(GraphNesting.PORT_FACES[idx]))
			_model.changed.emit("reset")
			_notify_boundary_edit(compound_id))
		hbox.add_child(face_opt)
		var rm := Button.new()
		IconButton.style(rm, "x", "Remove from the boundary (drops its boundary wire)")
		rm.pressed.connect(func():
			_remove_exposed_port(compound_id, hid))
		hbox.add_child(rm)
		_form_vbox.add_child(row)


## Every sub-port of the super-node's children in one list, each with a
## promote/demote toggle — so reconfiguring the boundary no longer requires
## drilling into the scope and selecting each child in turn. Demoting a wired
## port drops its boundary wire (same behaviour as the ✕ on the promoted row).
func _build_subport_toggle_list(item: Dictionary) -> void:
	if _model == null:
		return
	var compound_id := str(item.get("id", ""))
	var child_scope := str(item.get("child_scope_id", ""))
	if child_scope.is_empty():
		return
	var eps: Array = (item.get("specs", {}) as Dictionary).get("exposed_ports", []) as Array
	var promoted_of: Dictionary = {}   # "child|handle" → promoted handle_id
	for ep_v in eps:
		var ep := ep_v as Dictionary
		promoted_of["%s|%s" % [str(ep.get("child_item_id", "")),
			str(ep.get("child_handle_id", ""))]] = str(ep.get("handle_id", ""))
	_section("Sub-ports")
	var hint := Label.new()
	hint.text = "Toggle a port to expose it on the collapsed node — e.g. the battery bank's + / − so DC sources can charge it from outside."
	hint.add_theme_font_size_override("font_size", 10)
	hint.add_theme_color_override("font_color", C_TEXT_M)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_form_vbox.add_child(hint)
	for child_v in _model.get_items_in_scope(child_scope):
		var child := child_v as Dictionary
		var cid := str(child.get("id", ""))
		var handles: Array = child.get("handles", []) as Array
		if handles.is_empty():
			continue
		var name_lbl := Label.new()
		name_lbl.text = str((child.get("specs", {}) as Dictionary).get("name",
			child.get("type", "node")))
		name_lbl.add_theme_font_size_override("font_size", 10)
		name_lbl.add_theme_color_override("font_color", C_TEXT_M)
		_form_vbox.add_child(name_lbl)
		for h_v in handles:
			var h := h_v as Dictionary
			var hid2 := str(h.get("id", ""))
			if hid2.is_empty():
				continue
			var row := _row_container()
			var hbox: HBoxContainer = row.get_child(0)
			# Polarity/kind glyph so a raw handle id like "batt_pos" reads at
			# a glance ("⊕ batt_pos" / "⊖ …" / "≈ …" for AC / "◇ water …").
			var pol2 := str(h.get("polarity", "")).to_lower()
			var glyph := "⊕" if pol2 == "positive" else "⊖" if pol2 == "negative" \
					else "≈" if pol2 == "ac" else "◇"
			var kind2 := str(h.get("resource_kind", ""))
			var port_lbl := "  %s %s" % [glyph, hid2]
			if not kind2.is_empty():
				port_lbl += " · " + kind2
			hbox.add_child(_key_label(port_lbl))
			var chk := CheckButton.new()
			chk.focus_mode = Control.FOCUS_NONE
			var key := "%s|%s" % [cid, hid2]
			chk.button_pressed = promoted_of.has(key)
			var handle_copy := h.duplicate(true)
			chk.toggled.connect(func(on: bool):
				if on:
					_expose_child_port(compound_id, cid, handle_copy)
				elif promoted_of.has(key):
					_remove_exposed_port(compound_id, str(promoted_of[key])))
			hbox.add_child(chk)
			_form_vbox.add_child(row)


func _exposed_port_flow(compound_id: String, handle_id: String, scope_id: String) -> float:
	if _model == null:
		return 0.0
	for conn: Dictionary in _model.get_connections_in_scope(scope_id):
		if (str(conn.get("source_item_id", "")) == compound_id and str(conn.get("source_handle_id", "")) == handle_id) \
				or (str(conn.get("target_item_id", "")) == compound_id and str(conn.get("target_handle_id", "")) == handle_id):
			return absf(float(conn.get("flow_rate", 0.0)))
	return 0.0


func _rename_exposed_port(compound_id: String, handle_id: String, new_label: String) -> void:
	if _model == null:
		return
	var it := _model.get_item(compound_id)
	if it.is_empty():
		return
	var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
	var eps: Array = (specs.get("exposed_ports", []) as Array).duplicate(true)
	for ep_v in eps:
		var ep := ep_v as Dictionary
		if str(ep.get("handle_id", "")) == handle_id:
			ep["label"] = new_label
	specs["exposed_ports"] = eps
	_model.update_item(compound_id, {"specs": specs})
	_notify_boundary_edit(compound_id)


func _remove_exposed_port(compound_id: String, handle_id: String) -> void:
	if _model == null:
		return
	var it := _model.get_item(compound_id)
	if it.is_empty():
		return
	var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
	var eps: Array = []
	for ep_v in (specs.get("exposed_ports", []) as Array):
		if str((ep_v as Dictionary).get("handle_id", "")) != handle_id:
			eps.append(ep_v)
	specs["exposed_ports"] = eps
	var handles: Array = []
	for h_v in (it.get("handles", []) as Array):
		if str((h_v as Dictionary).get("id", "")) != handle_id:
			handles.append(h_v)
	var in_n := 0
	var out_n := 0
	for h_v in handles:
		if str((h_v as Dictionary).get("direction", "")) == "out":
			out_n += 1
		else:
			in_n += 1
	specs["port_in_count"] = in_n
	specs["port_out_count"] = out_n
	# Redistribute the survivors along their faces so removal leaves no gap.
	var patched := it.duplicate(true)
	patched["specs"] = specs
	patched["handles"] = handles
	_model.update_item(compound_id, {"specs": specs,
		"handles": GraphNesting.layout_exposed_handles(patched)})
	for conn: Dictionary in _model.connections_for_item(compound_id):
		if (str(conn.get("source_item_id", "")) == compound_id and str(conn.get("source_handle_id", "")) == handle_id) \
				or (str(conn.get("target_item_id", "")) == compound_id and str(conn.get("target_handle_id", "")) == handle_id):
			_model.remove_connection(str(conn.get("id", "")))
	_model.changed.emit("reset")
	_notify_boundary_edit(compound_id)


## Show the panels inside the array, or put them back where they sit on the
## rack after they were dragged about (the inside is laid out like the rack).
func _build_array_layout_row(item: Dictionary) -> void:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var inside := str(specs.get("array_interior", "panels" if str(specs.get("compound_kind", "")) == "pv_design" else ""))
	if inside == "strings":
		_readonly_field("Inside", I18n.f("one node per string (over {materialize_max_panels} panels)", {"materialize_max_panels": "%d" % GraphSolarArrays.MATERIALIZE_MAX_PANELS}))
	var row := _row_container()
	var hbox: HBoxContainer = row.get_child(0)
	var btn := Button.new()
	btn.text = "Reset panels to layout"
	btn.tooltip_text = "Put the panels inside this array back where they sit on the rack"
	btn.focus_mode = Control.FOCUS_NONE
	btn.flat = true
	btn.add_theme_color_override("font_color", C_PRIMARY)
	var arr_id := str(item.get("id", ""))
	btn.pressed.connect(func() -> void:
		var gv := _find_owner_graph_view()
		if gv != null and gv.has_method("rebuild_array_interior"):
			gv.call("rebuild_array_interior", arr_id)
			_toast("Panels back on the rack layout")
	)
	hbox.add_child(btn)
	_form_vbox.add_child(row)


func _build_array_module_dims_editor(item: Dictionary) -> void:
	## Imported / placed arrays (their panels generated from these numbers)
	## expose module geometry so the player can re-tile by area. A grouped
	## array keeps the bulk panel editor.
	var panel_ids := _collect_compound_panel_ids(item)
	if not panel_ids.is_empty() \
			and not bool((item.get("specs", {}) as Dictionary).get("array_generated", false)):
		return
	_section("Module Dimensions (Auto-tile)")
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var mount_opt := OptionButton.new()
	mount_opt.focus_mode = Control.FOCUS_NONE
	var mount_ids: Array[String] = SolarArrayBuilder.MOUNT_STYLES
	var cur_mount := SolarArrayBuilder.resolve_mount_style(
		str(specs.get("mount_style", SolarArrayBuilder.MOUNT_ROOF)))
	var cur_idx := 0
	for i in mount_ids.size():
		var mid := mount_ids[i]
		var label := str(SolarArrayBuilder.mount_defaults(mid).get("label", mid))
		mount_opt.add_item(label)
		if mid == cur_mount:
			cur_idx = i
	mount_opt.select(cur_idx)
	var mount_row := _row_container()
	var mount_hbox: HBoxContainer = mount_row.get_child(0)
	mount_hbox.add_child(_key_label("Mount style"))
	mount_opt.size_flags_horizontal = Control.SIZE_SHRINK_END
	mount_hbox.add_child(mount_opt)
	_form_vbox.add_child(mount_row)
	var w_sb := _num_input_row("Panel width (m)", float(specs.get("panel_w_m", SolarArrayBuilder.PANEL_W)), 0.2, 4.0, 0.01)
	var h_sb := _num_input_row("Panel height (m)", float(specs.get("panel_h_m", SolarArrayBuilder.PANEL_H)), 0.2, 4.0, 0.01)
	var watts_sb := _num_input_row("Panel watts", float(specs.get("wmp", SolarArrayBuilder.PANEL_WATTS)), 1.0, 1000.0, 1.0)
	var gap_sb := _num_input_row("Row gap (m)", float(specs.get("row_gap_m", SolarArrayBuilder.ROW_GAP)), 0.0, 2.0, 0.01)
	var voc_sb := _num_input_row("Panel Voc (V)", float(specs.get("voc", SolarArrayBuilder.PANEL_VOC)), 1.0, 100.0, 0.1)
	var row := _row_container()
	var hbox: HBoxContainer = row.get_child(0)
	var btn := Button.new()
	btn.text = "Retile from footprint"
	btn.focus_mode = Control.FOCUS_NONE
	btn.flat = true
	btn.add_theme_color_override("font_color", C_PRIMARY)
	btn.pressed.connect(func():
		var mstyle := mount_ids[mount_opt.selected] if mount_opt.selected >= 0 else cur_mount
		_retile_array_from_dims(item, {
			"panel_w_m": w_sb.value,
			"panel_h_m": h_sb.value,
			"panel_watts": watts_sb.value,
			"row_gap_m": gap_sb.value,
			"voc": voc_sb.value,
			"mount_style": mstyle,
		})
	)
	hbox.add_child(btn)
	_form_vbox.add_child(row)


func _retile_array_from_dims(item: Dictionary, dims: Dictionary) -> void:
	if _model == null or item.is_empty():
		return
	var item_id := str(item.get("id", ""))
	var sp: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
	var spec := SolarArrayBuilder.resolve_panel_spec(dims)
	sp["panel_w_m"] = float(spec["panel_w_m"])
	sp["panel_h_m"] = float(spec["panel_h_m"])
	sp["row_gap_m"] = float(spec["row_gap_m"])
	sp["gap_x_m"] = float(spec["gap_x_m"])
	sp["wmp"] = float(spec["panel_watts"])
	sp["voc"] = float(spec["voc"])
	sp["vmp"] = float(spec["vmp"])
	sp["isc"] = float(spec["isc"])
	sp["imp"] = float(spec["imp"])
	if dims.has("mount_style"):
		var mstyle := SolarArrayBuilder.resolve_mount_style(str(dims["mount_style"]))
		sp["mount_style"] = mstyle
		var mdefs := SolarArrayBuilder.mount_defaults(mstyle)
		sp["tilt_deg"] = float(mdefs["tilt_deg"])
	var count := int(sp.get("array_panel_units", sp.get("panel_count", 0)))
	var foot: Variant = sp.get("footprint_xz", [])
	var poly := PackedVector2Array()
	if foot is Array:
		for p in foot as Array:
			if p is Array and (p as Array).size() >= 2:
				poly.append(Vector2(float((p as Array)[0]), float((p as Array)[1])))
	if poly.size() >= 3:
		var tilt := float(sp.get("tilt_deg", 35.0))
		count = SolarArrayBuilder.count_panels_for_footprint(poly, tilt, spec)
	sp["panel_count"] = count
	sp["array_panel_units"] = count
	# Generous Voc budget when no controller is bound; wire/picker re-ranks later.
	var topo := SolarArrayIntelligence.best_series_parallel(count, float(spec["voc"]), 500.0)
	var equiv := SolarArrayIntelligence.build_array_equiv_specs(
			count, float(spec["panel_watts"]), float(spec["voc"]),
			float(spec["vmp"]), float(spec["imp"]), float(spec["isc"]), topo)
	for k in equiv.keys():
		sp[k] = equiv[k]
	sp["summary"] = "%s  •  %.0fW  %.1fV  %.1fA" % [
		str(equiv.get("array_topology", "Array")),
		float(equiv.get("array_equiv_wmp", 0.0)),
		float(equiv.get("array_equiv_vmp", 0.0)),
		float(equiv.get("array_equiv_imp", 0.0)),
	]
	_model.update_item(item_id, {"specs": sp})
	# The panels inside are generated from these numbers: rebuild them.
	var gv := _find_owner_graph_view()
	if gv != null and gv.has_method("rebuild_array_interior"):
		gv.call("rebuild_array_interior", item_id)
	_toast(I18n.f("Retiled array: {value} @ {panel_watts} W", {"value": UiText.count(count, "panel"), "panel_watts": "%.0f" % float(spec["panel_watts"])}))
	_rebuild_current_item()


func _build_array_bulk_panel_editor(item: Dictionary) -> void:
	_section("Panel Template (Bulk Edit)")
	var panel_ids := _collect_compound_panel_ids(item)
	if panel_ids.is_empty():
		_readonly_field("Nested panels", "none (leaf array — use Module Dimensions)")
		return
	_readonly_field("Panels Found", str(panel_ids.size()))
	var first_panel := _model.get_item(panel_ids[0] as String)
	var first_specs: Dictionary = first_panel.get("specs", {}) as Dictionary
	var wmp_sb := _num_input_row("Peak Power (W)", float(first_specs.get("wmp", 220.0)), 0.0, 5000.0, 1.0)
	var voc_sb := _num_input_row("V open-circuit", float(first_specs.get("voc", 50.0)), 0.0, 600.0, 0.1)
	var vmp_sb := _num_input_row("V at MPP", float(first_specs.get("vmp", 41.0)), 0.0, 600.0, 0.1)
	var isc_sb := _num_input_row("I short-circuit (A)", float(first_specs.get("isc", 6.2)), 0.0, 50.0, 0.01)
	var imp_sb := _num_input_row("I at MPP (A)", float(first_specs.get("imp", 5.4)), 0.0, 50.0, 0.01)
	var cost_sb := _num_input_row("Unit Cost ($)", float(first_specs.get("cost", 0.0)), 0.0, 99999.0, 1.0)
	var row := _row_container()
	var hbox: HBoxContainer = row.get_child(0)
	var btn := Button.new()
	btn.text = "Apply To All Panels In Array"
	btn.focus_mode = Control.FOCUS_NONE
	btn.flat = true
	btn.add_theme_color_override("font_color", C_PRIMARY)
	btn.pressed.connect(func():
		var template := {
			"wmp": wmp_sb.value,
			"voc": voc_sb.value,
			"vmp": vmp_sb.value,
			"isc": isc_sb.value,
			"imp": imp_sb.value,
			"cost": cost_sb.value,
		}
		_apply_panel_template_to_array(item, template)
	)
	hbox.add_child(btn)
	_form_vbox.add_child(row)


func _num_input_row(label: String, value: float,
		min_v: float, max_v: float, step: float) -> SpinBox:
	var row := _row_container()
	var hbox: HBoxContainer = row.get_child(0)
	hbox.add_child(_key_label(label))
	var sb := SpinBox.new()
	sb.min_value = min_v
	sb.max_value = max_v
	sb.step = step
	sb.value = value
	sb.rounded = false
	sb.custom_minimum_size = Vector2(92.0, 0.0)
	sb.size_flags_horizontal = Control.SIZE_SHRINK_END
	_style_edit(sb.get_line_edit(), true)
	sb.get_line_edit().alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hbox.add_child(sb)
	_form_vbox.add_child(row)
	return sb


func _collect_compound_panel_ids(compound_item: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if _model == null or compound_item.is_empty():
		return out
	var root_scope_id: String = str(compound_item.get("child_scope_id", ""))
	if root_scope_id.is_empty():
		return out
	var seen_scopes: Dictionary = {}
	var stack: Array[String] = []
	stack.append(root_scope_id)
	while not stack.is_empty():
		var scope_id: String = stack.pop_back()
		if seen_scopes.has(scope_id):
			continue
		seen_scopes[scope_id] = true
		for it in _model.get_items_in_scope(scope_id):
			var iid: String = str(it.get("id", ""))
			var itype: String = str(it.get("type", ""))
			if itype == "panel" and not bool(it.get("is_virtual", false)):
				out.append(iid)
			elif itype == "compound":
				var child_scope_id: String = str(it.get("child_scope_id", ""))
				if not child_scope_id.is_empty():
					stack.append(child_scope_id)
	return out


func _apply_panel_template_to_array(compound_item: Dictionary, template: Dictionary) -> void:
	if _model == null or compound_item.is_empty():
		return
	var panel_ids := _collect_compound_panel_ids(compound_item)
	if panel_ids.is_empty():
		_toast("No real panel nodes found in this array")
		return
	for panel_id: String in panel_ids:
		var it := _model.get_item(panel_id)
		if it.is_empty():
			continue
		var sp: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
		sp["wmp"] = float(template.get("wmp", sp.get("wmp", 0.0)))
		sp["voc"] = float(template.get("voc", sp.get("voc", 0.0)))
		sp["vmp"] = float(template.get("vmp", sp.get("vmp", 0.0)))
		sp["isc"] = float(template.get("isc", sp.get("isc", 0.0)))
		sp["imp"] = float(template.get("imp", sp.get("imp", 0.0)))
		sp["cost"] = float(template.get("cost", sp.get("cost", 0.0)))
		_model.update_item(panel_id, {"specs": sp})
	var comp_id: String = str(compound_item.get("id", ""))
	var comp_now := _model.get_item(comp_id)
	if not comp_now.is_empty():
		var csp: Dictionary = (comp_now.get("specs", {}) as Dictionary).duplicate(true)
		var series: int = maxi(1, int(csp.get("array_series", 1)))
		var parallel: int = maxi(1, int(csp.get("array_parallel", 1)))
		var panel_units: int = maxi(1, int(csp.get("array_panel_units", panel_ids.size())))
		var panel_wmp: float = float(template.get("wmp", 0.0))
		var panel_voc: float = float(template.get("voc", 0.0))
		var panel_vmp: float = float(template.get("vmp", 0.0))
		var panel_isc: float = float(template.get("isc", 0.0))
		var panel_imp: float = float(template.get("imp", 0.0))
		csp["array_panel_units"] = panel_units
		# A generated array rebuilds its panels from its own module numbers.
		if bool(csp.get("array_generated", false)):
			for mk in ["wmp", "voc", "vmp", "isc", "imp"]:
				csp[mk] = float(template.get(mk, csp.get(mk, 0.0)))
		csp["array_equiv_wmp"] = panel_wmp * float(panel_units)
		csp["array_equiv_vmp"] = panel_vmp * float(series)
		csp["array_equiv_voc"] = panel_voc * float(series)
		csp["array_equiv_imp"] = panel_imp * float(parallel)
		csp["array_equiv_isc"] = panel_isc * float(parallel)
		csp["summary"] = "%s  •  %.0fW  %.1fV  %.1fA" % [
			str(csp.get("array_topology", "Array")),
			float(csp.get("array_equiv_wmp", 0.0)),
			float(csp.get("array_equiv_vmp", 0.0)),
			float(csp.get("array_equiv_imp", 0.0)),
		]
		_model.update_item(comp_id, {"specs": csp})
	_toast(I18n.f("Applied panel template to {panel_ids}", {"panel_ids": UiText.count(panel_ids.size(), "panel")}))
	_rebuild_current_item()


func _build_battery_cells_section(item: Dictionary) -> void:
	_section("Cell Expansion")
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var row := _row_container()
	var hbox: HBoxContainer = row.get_child(0)
	var expand_btn := Button.new()
	expand_btn.text = "Expand to Cells"
	expand_btn.focus_mode = Control.FOCUS_NONE
	expand_btn.flat = true
	expand_btn.add_theme_color_override("font_color", C_PRIMARY)
	expand_btn.pressed.connect(func():
		var it := _model.get_item(_item_id)
		if it.is_empty():
			return
		var sp: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
		sp["cell_view_mode"] = true
		_model.update_item(_item_id, {"specs": sp})
		_rebuild_current_item()
	)
	hbox.add_child(expand_btn)
	var collapse_btn := Button.new()
	collapse_btn.text = "Collapse Cells"
	collapse_btn.focus_mode = Control.FOCUS_NONE
	collapse_btn.flat = true
	collapse_btn.add_theme_color_override("font_color", C_TEXT_S)
	collapse_btn.pressed.connect(func():
		var it := _model.get_item(_item_id)
		if it.is_empty():
			return
		var sp: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
		sp["cell_view_mode"] = false
		_model.update_item(_item_id, {"specs": sp})
		_rebuild_current_item()
	)
	hbox.add_child(collapse_btn)
	var mode_lbl := Label.new()
	mode_lbl.text = "Mode: Expanded" if bool(specs.get("cell_view_mode", false)) else "Mode: Summary"
	mode_lbl.add_theme_color_override("font_color", C_TEXT_M)
	mode_lbl.add_theme_font_size_override("font_size", 10)
	mode_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hbox.add_child(mode_lbl)
	_form_vbox.add_child(row)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

## ONE "Design…" button for any node a designer makes (plan "One library"):
## DesignerRegistry.for_item says which, the button opens it on this node
## (its graph node for the energy labs, its placed prop for the rest). The
## button is named so the checks find it: design_controller, design_battery,
## else design_node.
func _build_design_button(item: Dictionary) -> void:
	var did := DesignerRegistry.for_item(item)
	if did.is_empty():
		return
	var info := DesignerRegistry.info(did)
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var btn := Button.new()
	btn.name = {"ctrllab": "design_controller", "batterylab": "design_battery"}.get(did, "design_node")
	btn.text = I18n.f("Design in {designer}…", {"designer": str(info.get("label", did))})
	btn.tooltip_text = "Open its designer on this node. Apply writes the design back here."
	var gid := str(item.get("id", ""))
	var prop_id := str(specs.get("bound_prop_id", ""))
	var key := str(info.get("key", ""))
	var spec: Dictionary = (specs[key] as Dictionary).duplicate(true) if specs.get(key) is Dictionary else {}
	btn.pressed.connect(func() -> void:
		var gv := ServiceLocator.graph()
		if did == "windlab" and gv != null and gv.has_method("open_wind_designer"):
			gv.call("open_wind_designer", gid)
			return
		if did == "peltonlab" and gv != null and gv.has_method("open_pelton_designer"):
			gv.call("open_pelton_designer", gid)
			return
		var ctx := {"graph_item_id": gid}
		if not prop_id.is_empty():
			ctx["prop_id"] = prop_id
		if not spec.is_empty():
			ctx["spec"] = spec
		var why := DesignerRegistry.open(did, get_tree(), ctx)
		if not why.is_empty():
			push_warning("Design: " + why))
	_form_vbox.add_child(btn)


func _type_icon(itype: String) -> String:
	match itype:
		"panel":                return "☀"
		"wind":                 return "🌬"
		"hydro":                return ""
		"battery":              return "🔋"
		"controller":           return "🎛"
		"appliance", "acload":  return "🏠"
		"processor":            return "🌀"
		"resource":             return "🪣"
		"shelly4pm":            return "📊"
		"spiderbox":            return "🕷"
		"breaker_panel":        return "🔌"
		"plant":                return "🌱"
		"catchment":            return "🌧"
		"structure":            return "🏗"
		_:                      return ""


## Provisioning + ideal-supply readout for any habitat (playability):
## "Provision" stocks the habitat's supply + waste tanks for a preset number
## of days (CampProvisioning) with no wiring on the player's part; the
## requirements line says what this many people need, and under PopTestPrefs
## ideal supply the engine's ideal import rates show what a perfect
## infrastructure is delivering right now.
func _build_provision_row(specs: Dictionary) -> void:
	var n := maxi(int(specs.get("occupants", 1)), 1)
	var prow := HBoxContainer.new()
	prow.add_theme_constant_override("separation", 8)
	var plbl := Label.new()
	plbl.text = "Provision"
	plbl.add_theme_color_override("font_color", C_TEXT_S)
	plbl.custom_minimum_size.x = 120.0
	prow.add_child(plbl)
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cur := PopTestPrefs.provision_preset()
	for i in CampProvisioning.PRESET_ORDER.size():
		var pid := str(CampProvisioning.PRESET_ORDER[i])
		opt.add_item(CampProvisioning.preset_label(pid), i)
		if pid == cur:
			opt.select(i)
	opt.tooltip_text = I18n.f("How many days of water, food and firewood to stock (and waste tanks to size) for {value} people", {"value": "%d" % n})
	prow.add_child(opt)
	var btn := Button.new()
	btn.text = "Stock up"
	btn.tooltip_text = "Add or top up this habitat's supply and waste tanks for the chosen number of days — no wiring needed"
	btn.pressed.connect(func() -> void:
		var v := _find_owner_graph_view()
		if v == null or not v.has_method("provision_habitat"):
			return
		var pid := str(CampProvisioning.PRESET_ORDER[clampi(opt.selected, 0, CampProvisioning.PRESET_ORDER.size() - 1)])
		v.call("provision_habitat", _item_id, pid)
		_rebuild_current_item()
	)
	prow.add_child(btn)
	var shop := Button.new()
	shop.text = "Shopping list…"
	shop.tooltip_text = "Plan a real shopping list for these people — products, cost, calories and the packaging waste it will leave"
	shop.pressed.connect(func() -> void:
		var v := _find_owner_graph_view()
		if v != null and v.has_method("open_food_shopping"):
			v.call("open_food_shopping"))
	prow.add_child(shop)
	_form_vbox.add_child(prow)
	var req := CampProvisioning.requirements(n)
	_readonly_field(I18n.f("Needs ({value})", {"value": UiText.count(n, "person")}), I18n.f("{water_l_day} L water · {food_kg_day} kg food per day · {restroom_slots} · {kitchen_seats} · {shower_slots}", {"water_l_day": "%.0f" % float(req["water_l_day"]), "food_kg_day": "%.1f" % float(req["food_kg_day"]), "restroom_slots": UiText.count(int(req["restroom_slots"]), "restroom slot"), "kitchen_seats": UiText.count(int(req["kitchen_seats"]), "kitchen seat"), "shower_slots": UiText.count(int(req["shower_slots"]), "shower")}))
	var imp: Dictionary = specs.get("ideal_import_rates", {})
	var exp: Dictionary = specs.get("ideal_export_rates", {})
	if not imp.is_empty() or not exp.is_empty():
		var bits := PackedStringArray()
		for k in imp:
			bits.append(I18n.f("{k} {k_2}/h in", {"k": str(k), "k_2": "%.2f" % float(imp[k])}))
		for k in exp:
			bits.append(I18n.f("{k} {k_2}/h out", {"k": str(k), "k_2": "%.2f" % float(exp[k])}))
		_readonly_field("Ideal supply", " · ".join(bits))
		_hint_label("Ideal supply is ON (Settings → NPC → Testing): shortfalls are met as if by a perfect supplier; these are the rates it would have to deliver.")



## A wire's length: once it is routed in 3D the run MEASURES it (sag, drape
## and all — every rebuild stamps route_length_m), so the field is a readout;
## only an unrouted, conceptual wire takes a typed length.
func _length_field(conn: Dictionary) -> void:
	var routed := float(conn.get("route_length_m", 0.0)) > 0.001
	if routed:
		_readonly_field("Length", ConduitLength.format(float(conn.get("route_length_m", 0.0))) + "  (measured)")
		return
	_num_field("Length (m)", float(conn.get("estimated_length", 1.0)), "estimated_length", 0, 9999, 0.1)
