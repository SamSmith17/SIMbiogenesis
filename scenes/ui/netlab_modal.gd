extends Control

## Network Designer (plans/NETWORK_DESIGNER_PLAN.md Phase 2): the camp's
## network — internet uplink, router, Home Assistant server, switches, PoE,
## access points, boards — designed, powered and costed, with checks that say
## what is wrong, why, and fix it.
##
## Left: designs (built-ins, yours, the one on this site). Centre: the
## Diagram (a maker's wiring diagram, NetSheet), the Studio (the gear on a
## shelf and a mast, NetBuilder) and the Build list. Right: headline tiles,
## Checks with Why? / Fix, the selected device's card. Header: Add device and
## Design it for me…; footer: Save, Share code, Export, Apply to site.
##
## A port-to-port drag in the Diagram (or jack-to-jack in the Studio) is a
## cable. Delete removes the selected device or cable, Ctrl+Z undoes, F fits.
##
## Opened by Main.open_netlab({spec, scope}). The core is core/netlab/.

const MODAL_NAME := "netlab_designer"
const WANT := Vector2(1640, 980)
const UNDO_LIMIT := 60
const DIAGRAM := preload("res://scenes/ui/netlab_diagram_view.gd")
const ICONS := preload("res://scenes/ui/netlab_icon_draw.gd")
const LIBRARY_PATH := "user://netlab_library.json"
const DRAFT_PATH := "user://netlab_draft.json"
const EXPORT_DIR := "user://netlab_designs"
const CLASS_ORDER := ["uplink", "modem", "router", "gateway", "switch", "injector", "poe_adapter", "splitter",
	"ap", "mesh_ap", "ptp_radio", "ptmp_ap", "station", "server", "computer", "board", "camera"]
const CLASS_LABELS := {
	"uplink": "Internet uplinks", "modem": "Modems", "router": "Routers", "gateway": "Gateways",
	"switch": "Switches", "injector": "PoE injectors", "poe_adapter": "PoE adapters", "splitter": "PoE splitters",
	"ap": "Access points", "mesh_ap": "Mesh access points", "ptp_radio": "Point-to-point radios",
	"ptmp_ap": "Sector radios", "station": "Radio stations", "server": "Servers", "computer": "Computers",
	"board": "Sensor boards", "camera": "Cameras",
}
const PREFER_ITEMS := [["unifi", "UniFi (one app for everything)"], ["uisp", "UISP (what our admin suggested)"],
	["generic", "Any brand"]]

var _active := false
var _spec: Dictionary = {}
var _design: Dictionary = {}
var _undo: Array = []
var _redo: Array = []
var _sel_dev := ""
var _sel_cable := ""
var _tab := 0
var _scope := "root"
var _entries: Array = []      ## [{name, spec, kind builtin | yours | site}]
var _drag_jack: Dictionary = {}

var _shell: DesignerShell
var _gallery: DesignGallery
var _tabs: TabBar
var _stack: Control
var _diagram: Control
var _studio: StudioViewport
var _builder: NetBuilder
var _bom_box: VBoxContainer
var _col: DesignerColumn
var _checks_box: VBoxContainer
var _card: VBoxContainer
var _palette: VBoxContainer
var _wizard: VBoxContainer
var _wiz: Dictionary = {}
var _share_box: VBoxContainer
var _share_edit: TextEdit
var _status: Label
var _apply_btn: Button
var _names_btn: Button


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	set_process(false)


# ---------------------------------------------------------------------------
# Open / close
# ---------------------------------------------------------------------------

## opts: {spec, scope}. With no spec: the site's network if it has one, else
## the last draft, else a small starter network.
func open(opts: Dictionary = {}) -> void:
	if _active:
		close()
	_scope = str(opts.get("scope", "root"))
	var want_uid := ""
	var spec: Dictionary = opts.get("spec", {}) as Dictionary
	if str(opts.get("prop_id", "")) != "":
		var rec: Dictionary = PlacedPropService.get_prop_record(get_tree().current_scene, str(opts["prop_id"]))
		var uids := NetPlace.uids_of(rec)
		if not uids.is_empty():
			want_uid = str(uids[0])
	if spec.is_empty():
		var site := _site_spec()
		if not (site.get("devices", []) as Array).is_empty():
			spec = site
	if spec.is_empty():
		spec = _load_json(DRAFT_PATH)
	if (spec.get("devices", []) as Array).is_empty():
		spec = _builtins()[0]["spec"]
	_spec = NetSpec.resolve(spec)
	_undo.clear()
	_redo.clear()
	_sel_dev = ""
	_sel_cable = ""
	_active = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(true)
	_shell.open()
	_shell.scroll_top()
	_apply_btn.disabled = _view() == null
	_apply_btn.tooltip_text = "Put this network on the site's graph: every device a load, every cable a wire, PoE and power worked out" \
		if _view() != null else "Open the designer in a world to apply it to the site"
	_refresh_designs()
	_prefill_wizard()
	_refresh(true)
	set_tab(0)
	if want_uid != "" and not NetSpec.device(_spec, want_uid).is_empty():
		select_device(want_uid)


func close() -> void:
	if not _active:
		return
	_save_json(DRAFT_PATH, _spec)
	_active = false
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	if _studio != null:
		_studio.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_shell.close()


# ---------------------------------------------------------------------------
# Measured signal (Phase 4: NetObserved on the SCADA hub)
# ---------------------------------------------------------------------------

var _meas_acc := 0.0
var _meas_sig := ""


func _process(delta: float) -> void:
	_meas_acc += delta
	if _meas_acc < 1.0:
		return
	_meas_acc = 0.0
	_refresh_measured()


## {device uid: NetObserved entry} for the devices of the design on screen
## that are on the site's graph (a placed board by its graph id, a designed
## node by its uid and design).
func measured() -> Dictionary:
	var out := {}
	var v := _view()
	if v == null or not v.has_method("scada_hub"):
		return out
	var hub: Node = v.call("scada_hub")
	if hub == null or not hub.has_method("net_observed"):
		return out
	var snap: Dictionary = hub.call("net_observed")
	var gm: Variant = v.get("model")
	for dv in _spec.get("devices", []):
		var uid := str(dv.get("uid", ""))
		var gid := str((dv.get("place", {}) as Dictionary).get("graph_item_id", ""))
		if gid == "" and gm != null:
			for it in gm.get("items"):
				var sp: Dictionary = (it as Dictionary).get("specs", {}) as Dictionary
				if str(sp.get("net_uid", "")) == uid and str(sp.get("net_design", "")) == str(_spec.get("id", "")):
					gid = str((it as Dictionary)["id"])
					break
		if gid != "" and snap.has(gid):
			var e: Dictionary = (snap[gid] as Dictionary).duplicate()
			e["gid"] = gid
			out[uid] = e
	return out


func _refresh_measured() -> void:
	if not _active or _diagram == null:
		return
	var m := measured()
	_diagram.set("measured", m)
	_diagram.queue_redraw()
	# The card is rebuilt only when what it says changes (not every second
	# the reading ages): a rebuild under the pointer loses hovers and clicks.
	var sig := _card_sig(m)
	if sig == _meas_sig:
		return
	_meas_sig = sig
	if _sel_dev != "" and m.has(_sel_dev):
		_refresh_selection()


## What the selected device's Measured section shows, as a key.
func _card_sig(m: Dictionary) -> String:
	var sel: Dictionary = m.get(_sel_dev, {}) as Dictionary
	var d := float(sel.get("dbm", NAN))
	return "%s|%s|%s|%s|%s|%s" % [_sel_dev, str(sel.get("entity", "")), str(roundi(d)) if not is_nan(d) else "-",
		str(sel.get("band", "")), str(sel.get("offline", false)), str(sel.get("stale", false))]


## Add the selected board's Wi-Fi signal to the timeline (the HA entity
## track: real time, the recorder's history filled in).
func add_signal_track(uid: String) -> bool:
	var e: Dictionary = measured().get(uid, {}) as Dictionary
	var eid := str(e.get("entity", ""))
	var tl := ServiceLocator.timeline_ui()
	if eid == "" or tl == null or not tl.has_method("add_ha_entity_track"):
		return false
	tl.call("add_ha_entity_track", eid, "%s Wi-Fi" % str(e.get("name", "Board")))
	_say("Added %s to the timeline" % eid)
	return true


## Use another entity for a board's signal: saved in its ESP spec's `real`
## map under the twin id NetMeasure.TWIN_KEY.
func set_signal_entity(uid: String, eid: String) -> bool:
	var e: Dictionary = measured().get(uid, {}) as Dictionary
	var gid := str(e.get("gid", ""))
	var main := ServiceLocator.main()
	var v := _view()
	if gid == "" or main == null or v == null:
		return false
	var item: Dictionary = v.get("model").call("get_item", gid)
	var pid := str((item.get("specs", {}) as Dictionary).get("bound_prop_id", ""))
	if pid == "":
		return false
	var rec := PlacedPropService.get_prop_record(main, pid)
	var spec: Dictionary = (rec.get("esp_spec", {}) as Dictionary).duplicate(true) if rec.get("esp_spec") is Dictionary else {}
	var real: Dictionary = (spec.get("real", {}) as Dictionary) if spec.get("real") is Dictionary else {}
	real[NetMeasure.TWIN_KEY] = eid
	spec["real"] = real
	PlacedPropService.update_prop_record(main, pid, {"esp_spec": spec}, false)
	_meas_sig = ""
	return true


## The measured section of a device card ({} adds nothing).
func _measured_rows(uid: String) -> void:
	var all := measured()
	_meas_sig = _card_sig(all)
	var m: Dictionary = all.get(uid, {}) as Dictionary
	if m.is_empty():
		return
	_card.add_child(SectionHeader.make("Measured"))
	if str(m.get("kind", "")) == "server":
		_card.add_child(FormRow.value("Home Assistant", str(m.get("short", ""))))
		return
	var val := FormRow.value("Wi-Fi signal", NetMeasure.badge_text(m) if str(m.get("band", "")) != "" else str(m.get("word", "")))
	val.name = "card_signal"
	val.tooltip_text = "%s\n%s" % [str(m.get("word", "")), NetMeasure.TIP]
	_card.add_child(val)
	var age := NetMeasure.age_words(float(m.get("age_s", NAN)))
	if age != "":
		_card.add_child(FormRow.value("Reading", age + (" (old)" if bool(m.get("stale", false)) else "")))
	var ent := FormRow.text_edit("Sensor", str(m.get("entity", "")), func(t: String) -> void:
		if t.strip_edges() != "":
			set_signal_entity(uid, t.strip_edges()), "Home Assistant's entity for this board's Wi-Fi signal", "card_signal_entity")
	_card.add_child(ent)
	var tr := Button.new()
	tr.name = "card_signal_track"
	tr.text = "Add signal track"
	UiIcons.apply(tr, "wifi", "Show this board's Wi-Fi signal on the timeline, with Home Assistant's history")
	UITheme.style_button(tr)
	tr.disabled = str(m.get("entity", "")) == ""
	tr.pressed.connect(func() -> void: add_signal_track(uid), CONNECT_DEFERRED)
	_card.add_child(tr)


func is_open() -> bool:
	return _active


func spec() -> Dictionary:
	return _spec


func current_spec() -> Dictionary:
	return _spec


func design() -> Dictionary:
	return _design


func solve() -> Dictionary:
	return NetSolve.solve(_spec)


func shell() -> DesignerShell:
	return _shell


func diagram() -> Control:
	return _diagram


func studio() -> StudioViewport:
	return _studio


func builder() -> NetBuilder:
	return _builder


func gallery() -> DesignGallery:
	return _gallery


func selected_device() -> String:
	return _sel_dev


func selected_cable() -> String:
	return _sel_cable


func _input(e: InputEvent) -> void:
	if not _active or not (e is InputEventKey):
		return
	var ke := e as InputEventKey
	if not ke.pressed or ke.echo:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or focus is SpinBox:
		return
	if not _shell.flyout_shown().is_empty():
		return
	var done := true
	if ke.keycode == KEY_Z and ke.ctrl_pressed and not ke.shift_pressed:
		undo()
	elif (ke.keycode == KEY_Y and ke.ctrl_pressed) or (ke.keycode == KEY_Z and ke.ctrl_pressed and ke.shift_pressed):
		redo()
	elif ke.keycode == KEY_F and not ke.ctrl_pressed:
		_fit()
	elif (ke.keycode == KEY_DELETE or ke.keycode == KEY_BACKSPACE) and (_sel_dev != "" or _sel_cable != ""):
		remove_selected()
	elif ke.keycode == KEY_ESCAPE and (_sel_dev != "" or _sel_cable != ""):
		select_device("")
	else:
		done = false
	if done:
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------

func _build_ui() -> void:
	_shell = DesignerShell.create("Network Designer", "network", {
		"name_id": MODAL_NAME, "want": WANT, "name_edit": true, "undo": true,
		"left_label": "Designs", "left_w": 250.0, "right_w": 430.0})
	add_child(_shell)
	_shell.undo_requested.connect(undo)
	_shell.redo_requested.connect(redo)
	_shell.name_submitted.connect(func(t: String) -> void:
		if t.strip_edges() == str(_spec.get("name", "")) or t.strip_edges().is_empty():
			return
		_push_undo()
		_spec["name"] = t.strip_edges()
		_refresh(false))
	_shell.closed.connect(close)
	_build_left()
	_build_centre()
	_build_right()
	_shell.set_hint("Add device, then drag from a port to another port to run a cable · click a box or a cable to select it · Delete removes it · Design it for me… builds a whole network from what needs connecting · F fits · Ctrl+Z undoes")
	_shell.add_button("Save design", DesignerShell.SECONDARY, func() -> void: save_design(),
		"Keep this design in your library (every world)")
	var share := _shell.add_button("Share code", DesignerShell.SECONDARY, func() -> void: _shell.show_flyout("share"),
		"Copy this design as a code a friend can paste, or paste theirs")
	share.name = "share_code"
	var cab := _shell.add_button("Place a cabinet", DesignerShell.SECONDARY, func() -> void: place_cabinet(),
		"Apply the design, then place the indoor gear not yet in the world together in one comms cabinet")
	cab.name = "place_cabinet"
	var ex := _shell.add_button("Export files", DesignerShell.SECONDARY, func() -> void: export_files(),
		"Write the diagram (SVG), the build list (CSV) and the design (JSON)")
	ex.name = "export_files"
	_apply_btn = _shell.add_button("Apply to site", DesignerShell.PRIMARY, func() -> void: apply(),
		"Put this network on the site's graph")
	_apply_btn.name = "apply"
	_shell.add_button("Close", DesignerShell.SECONDARY, close)


func _build_left() -> void:
	var box := _shell.left
	box.add_child(SectionHeader.make("Designs", "layout-grid"))
	_gallery = DesignGallery.make("netlab")
	_gallery.item_selected.connect(_on_design_picked)
	box.add_child(_gallery)
	var forget := Button.new()
	forget.name = "forget"
	forget.text = "Forget"
	forget.tooltip_text = "Remove the selected saved design (★)"
	UITheme.style_button(forget)
	forget.pressed.connect(_on_forget)
	box.add_child(forget)
	_uisp_btn = Button.new()
	_uisp_btn.name = "uisp_bind"
	_uisp_btn.text = "Bind to UISP"
	UiIcons.apply(_uisp_btn, "link", "Match this design's devices to the devices UISP knows (by name, then by model). Connect in Settings → Network monitoring.")
	UITheme.style_button(_uisp_btn)
	_uisp_btn.pressed.connect(func() -> void: bind_to_uisp(), CONNECT_DEFERRED)
	box.add_child(_uisp_btn)
	var about := Label.new()
	about.text = "Start from a design like your camp, or press Design it for me… and say what needs connecting. Every number is the maker's or an estimate; the build list says which."
	about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	about.custom_minimum_size = Vector2(120, 0)
	about.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	about.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	box.add_child(about)


func _build_centre() -> void:
	var col := _shell.centre
	_tabs = TabBar.new()
	_tabs.name = "net_tabs"
	for t in ["Diagram", "Studio", "Build list"]:
		_tabs.add_tab(t)
	_tabs.set_tab_tooltip(0, "The wiring diagram: what plugs into what, PoE, power bricks, cable lengths")
	_tabs.set_tab_tooltip(1, "The gear on a shelf and a mast, cabled up")
	_tabs.set_tab_tooltip(2, "What to buy and what it costs to run")
	_tabs.tab_changed.connect(set_tab)
	col.add_child(_tabs)
	_stack = Control.new()
	_stack.name = "net_stack"
	_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stack.clip_contents = true
	col.add_child(_stack)
	_diagram = Control.new()
	_diagram.name = "net_diagram"
	_diagram.set_script(DIAGRAM)
	_diagram.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stack.add_child(_diagram)
	_diagram.connect("device_clicked", func(uid: String) -> void: select_device(uid))
	_diagram.connect("cable_clicked", func(uid: String) -> void: select_cable(uid))
	_diagram.connect("background_clicked", func() -> void: select_device(""))
	_diagram.connect("cable_requested", func(a: Dictionary, b: Dictionary) -> void: connect_ports(a, b))
	_studio = StudioViewport.create({"ground": true, "person": true, "far": 40.0})
	_studio.name = "net_studio"
	_studio.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_studio.set_home(0.5, 0.25)
	_studio.dist_max = 12.0
	_studio.input_hook = _studio_input
	_studio.clicked.connect(_on_studio_click)
	_stack.add_child(_studio)
	if _studio.person != null:
		_studio.person.position = Vector3(-1.05, 0.875, 0.35)
	_builder = NetBuilder.new()
	_builder.name = "NetBuilder"
	_studio.show_node(_builder)
	var bscroll := ScrollContainer.new()
	bscroll.name = "net_bom"
	bscroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_stack.add_child(bscroll)
	_bom_box = VBoxContainer.new()
	_bom_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bom_box.add_theme_constant_override("separation", 3)
	bscroll.add_child(_bom_box)
	_status = Label.new()
	_status.name = "net_status"
	_status.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_status.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(_status)
	var fit := Button.new()
	fit.name = "fit"
	fit.text = "Fit"
	UiIcons.apply(fit, "scan", "Fit the view (F)")
	UITheme.style_button(fit)
	fit.pressed.connect(_fit)
	_studio.strip.add_child(fit)
	_names_btn = Button.new()
	_names_btn.name = "studio_names"
	_names_btn.toggle_mode = true
	_names_btn.button_pressed = false
	_names_btn.text = "Names"
	UiIcons.apply(_names_btn, "info", "Show every device's name (otherwise only the selected one)")
	UITheme.style_button(_names_btn)
	_names_btn.toggled.connect(func(on: bool) -> void: _builder.set_label_mode("all" if on else "selected"))
	_studio.strip.add_child(_names_btn)
	_build_palette()
	_build_wizard()
	_build_share()


func _build_palette() -> void:
	_palette = VBoxContainer.new()
	_palette.name = "device_palette"
	_palette.add_theme_constant_override("separation", 2)
	for cls in CLASS_ORDER:
		var rows := NetCatalog.by_class(str(cls))
		if rows.is_empty():
			continue
		_palette.add_child(SectionHeader.make(str(CLASS_LABELS.get(cls, cls))))
		var grp := VBoxContainer.new()
		grp.add_theme_constant_override("separation", 2)
		_palette.add_child(grp)
		for r in rows:
			var rd := r as Dictionary
			grp.add_child(_palette_row(rd))
	_shell.add_flyout_button("devices", "Add device", "plus", _palette,
		{"tip": "Routers, servers, uplinks, switches, access points, boards: pick one to add it", "width": 380.0,
		"search": true, "placeholder": "Search devices", "close_on_pick": "dev_"})


## One device in the Add device list: its picture, name, and a line of what
## it is (brand · ports · PoE · watts · price). Search reads the text and the
## tooltip.
func _palette_row(rd: Dictionary) -> Button:
	var b := Button.new()
	b.name = "dev_" + str(rd["id"])
	var price := ("$%d" % int(float(rd.get("cost_usd", 0.0)))) if float(rd.get("cost_usd", 0.0)) > 0.0 else "no price"
	b.text = "%s\n%s · %s" % [str(rd["name"]), str(rd.get("brand", "")), price]
	b.tooltip_text = "%s %s · %s · %s · %s%s" % [str(rd.get("brand", "")), str(rd.get("model", "")), NetCatalog.size_line(rd), price,
		str(rd.get("line", "")), " · outdoor" if bool(rd.get("outdoor", false)) else ""]
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.flat = true
	b.custom_minimum_size = Vector2(0, 44)
	b.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	for st in ["normal", "hover", "pressed", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1, 1, 1, 0.0 if st == "normal" else (0.07 if st == "hover" else 0.1))
		sb.set_corner_radius_all(6)
		sb.content_margin_left = 62.0
		sb.content_margin_right = 6.0
		sb.content_margin_top = 4.0
		sb.content_margin_bottom = 4.0
		b.add_theme_stylebox_override(st, sb)
	var ic := Control.new()
	ic.name = "pic"
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ic.position = Vector2(6, 4)
	ic.size = Vector2(50, 36)
	var look := NetLook.of(rd)
	var poe := 0
	for p in rd.get("ports", []) as Array:
		if (p as Dictionary).has("poe_out"):
			poe += 1
	var opts := {"ports": (rd.get("ports", []) as Array).size(), "poe": poe, "lit": 0, "size_mm": rd.get("size_mm", [150, 30, 100])}
	ic.draw.connect(func() -> void:
		ICONS._rr_fill(ic, Rect2(Vector2.ZERO, ic.size), 5.0, Color(0.16, 0.18, 0.23))
		ICONS.draw(ic, Rect2(Vector2(3, 3), ic.size - Vector2(6, 6)), look, "ok", opts))
	b.add_child(ic)
	b.pressed.connect(func() -> void: add_device(str(rd["id"])))
	return b


func _build_wizard() -> void:
	_wizard = VBoxContainer.new()
	_wizard.name = "wizard"
	_wizard.add_theme_constant_override("separation", 4)
	var intro := Label.new()
	intro.text = "Say how the camp gets online and what needs connecting; the designer picks the gear, cables it and fixes what it can."
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.custom_minimum_size = Vector2(300, 0)
	intro.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_wizard.add_child(intro)
	var ups: Array = [["", "No internet (camp only)"]]
	for cls in ["uplink", "modem"]:
		for r in NetCatalog.by_class(cls):
			ups.append([str((r as Dictionary)["id"]), str((r as Dictionary)["name"])])
	var up_row := FormRow.option("Internet", ups, func(_m: Variant) -> void: pass, "How the camp reaches the internet", "wiz_uplink")
	_wizard.add_child(up_row)
	_wiz["uplink"] = up_row.control
	var pr := FormRow.option("Gear", PREFER_ITEMS, func(_m: Variant) -> void: pass, "Which family of gear to pick", "wiz_prefer")
	_wizard.add_child(pr)
	_wiz["prefer"] = pr.control
	for k in [["server", "Home Assistant servers", 1], ["board", "Sensor boards", 3], ["camera", "Cameras", 0],
			["computer", "Laptops and tablets", 1]]:
		var sp := FormRow.spin(str(k[1]), 0.0, 40.0, 1.0, "", Callable(), "", "wiz_" + str(k[0]))
		(sp.control as SpinBox).value = float(k[2])
		_wizard.add_child(sp)
		_wiz[str(k[0])] = sp.control
	var tc := FormRow.check("This computer", "Wire it in", func(_on: bool) -> void: pass,
		"The computer the game runs on joins the network with a cable", "wiz_this")
	(tc.control as CheckBox).button_pressed = true
	_wizard.add_child(tc)
	_wiz["this"] = tc.control
	var go := Button.new()
	go.name = "wiz_design"
	go.text = "Design it"
	UITheme.style_button(go)
	go.pressed.connect(func() -> void:
		_shell.hide_flyout()
		run_wizard(wizard_needs()))
	_wizard.add_child(go)
	_shell.add_flyout_button("wizard", "Design it for me…", "sparkles", _wizard,
		{"tip": "Builds a whole network from what needs connecting", "width": 380.0})


func _build_share() -> void:
	_share_box = VBoxContainer.new()
	_share_box.name = "share_box"
	_share_box.add_theme_constant_override("separation", 4)
	var l := Label.new()
	l.text = "A code carries the design, never your site, addresses or passwords."
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(320, 0)
	l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_share_box.add_child(l)
	var copy := Button.new()
	copy.name = "share_copy"
	copy.text = "Copy this design's code"
	UITheme.style_button(copy)
	copy.pressed.connect(func() -> void:
		DisplayServer.clipboard_set(share_code())
		_say("Copied the share code."))
	_share_box.add_child(copy)
	_share_edit = TextEdit.new()
	_share_edit.name = "share_paste"
	_share_edit.placeholder_text = "Paste a friend's code (SMNET1:…)"
	_share_edit.custom_minimum_size = Vector2(320, 90)
	_share_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_share_box.add_child(_share_edit)
	var open_b := Button.new()
	open_b.name = "share_open"
	open_b.text = "Open this code"
	UITheme.style_button(open_b)
	open_b.pressed.connect(func() -> void:
		if load_code(_share_edit.text):
			_shell.hide_flyout())
	_share_box.add_child(open_b)
	_shell.add_flyout("share", _share_box, _shell, {"width": 360.0})


func _build_right() -> void:
	var box := _shell.right
	box.add_child(SectionHeader.make("Checks", "circle-check"))
	_checks_box = VBoxContainer.new()
	_checks_box.name = "checks"
	_checks_box.add_theme_constant_override("separation", 4)
	box.add_child(_checks_box)
	box.add_child(SectionHeader.make("Selected", "box"))
	_card = VBoxContainer.new()
	_card.name = "card"
	_card.add_theme_constant_override("separation", 4)
	box.add_child(_card)
	_col = DesignerColumn.setup(box, MODAL_NAME, {"open": ["checks", "selected"], "finder": false})


# ---------------------------------------------------------------------------
# Editing
# ---------------------------------------------------------------------------

func _push_undo() -> void:
	_undo.append(_spec.duplicate(true))
	if _undo.size() > UNDO_LIMIT:
		_undo.pop_front()
	_redo.clear()


func undo() -> void:
	if _undo.is_empty():
		return
	_redo.append(_spec.duplicate(true))
	_spec = _undo.pop_back()
	_refresh(false)


func redo() -> void:
	if _redo.is_empty():
		return
	_undo.append(_spec.duplicate(true))
	_spec = _redo.pop_back()
	_refresh(false)


## Add a catalog device; it is cabled to the best free port on the selected
## device when one is selected (else on the router).
func add_device(model: String) -> String:
	if not NetCatalog.has(model):
		return ""
	_push_undo()
	var uid := NetSpec.add_device(_spec, model)
	var to := _sel_dev if _sel_dev != "" else _router_uid()
	if to != "" and to != uid:
		var res := NetSpec.connect_devices(_spec, to, uid)
		if not bool(res.get("ok", false)):
			_say(str(res.get("why", "")))
	_sel_dev = uid
	_sel_cable = ""
	_refresh(false)
	return uid


func connect_ports(a: Dictionary, b: Dictionary) -> bool:
	_push_undo()
	var ports := {}
	if str(a.get("port", "")) != "":
		ports["a"] = str(a["port"])
	if str(b.get("port", "")) != "":
		ports["b"] = str(b["port"])
	var res := NetSpec.connect_devices(_spec, str(a["dev"]), str(b["dev"]), "", ports)
	if not bool(res.get("ok", false)):
		_undo.pop_back()
		_say(str(res.get("why", "They cannot be connected.")))
		return false
	_sel_cable = str(res.get("uid", ""))
	_sel_dev = ""
	_refresh(false)
	return true


func remove_selected() -> void:
	if _sel_dev != "":
		_push_undo()
		NetSpec.remove_device(_spec, _sel_dev)
		_sel_dev = ""
	elif _sel_cable != "":
		_push_undo()
		NetSpec.disconnect_link(_spec, _sel_cable)
		_sel_cable = ""
	_refresh(false)


func select_device(uid: String) -> void:
	_sel_dev = uid
	_sel_cable = ""
	_refresh_selection()


func select_cable(uid: String) -> void:
	_sel_cable = uid
	_sel_dev = ""
	_refresh_selection()


func set_opt(uid: String, key: String, value: Variant) -> void:
	_push_undo()
	NetSpec.set_opt(_spec, uid, key, value)
	_refresh(false)


func apply_fix(check: Dictionary) -> bool:
	_push_undo()
	var f := NetAuto.fix(_spec, check)
	if not bool(f.get("applied", false)):
		_undo.pop_back()
		_say("No automatic fix for that one.")
		return false
	_say(str(f.get("reason", "")))
	_refresh(false)
	return true


func wizard_needs() -> Dictionary:
	var up := _wiz["uplink"] as OptionButton
	var pr := _wiz["prefer"] as OptionButton
	var things: Array = []
	for k in ["server", "board", "camera", "computer"]:
		for i in int((_wiz[k] as SpinBox).value):
			things.append({"kind": k})
	if (_wiz["this"] as CheckBox).button_pressed:
		things.append({"kind": "this_computer"})
	return {"name": str(_spec.get("name", "Camp network")), "uplink": str(up.get_item_metadata(up.selected)),
		"prefer": str(pr.get_item_metadata(pr.selected)), "things": things}


func run_wizard(needs: Dictionary) -> Array:
	_push_undo()
	var p := NetAuto.propose(needs)
	_spec = NetSpec.resolve(p["spec"])
	_sel_dev = ""
	_sel_cable = ""
	var reasons: Array = p.get("reasons", []) as Array
	_say("Designed: " + (str(reasons[-1]) if not reasons.is_empty() else "done."))
	_refresh(true)
	return reasons


func set_tab(i: int) -> void:
	_tab = clampi(i, 0, 2)
	if _tabs.current_tab != _tab:
		_tabs.current_tab = _tab
	_diagram.visible = _tab == 0
	_studio.visible = _tab == 1
	(_stack.get_node("net_bom") as Control).visible = _tab == 2
	if _tab == 1:
		_frame_studio()


func _fit() -> void:
	if _tab == 0:
		_diagram.call("fit")
	elif _tab == 1:
		_frame_studio()


func _frame_studio() -> void:
	var bb := _builder.gear_bounds(true) if _builder != null else AABB()
	if bb.size == Vector3.ZERO:
		bb = AABB(Vector3(-0.6, 0.0, -0.2), Vector3(1.9, 1.6, 0.6))
	_studio.frame_aabb(bb.grow(0.08), 0.35, 0.7)


# ---------------------------------------------------------------------------
# Studio input: jack to jack = a cable, a click selects
# ---------------------------------------------------------------------------

func _studio_input(e: InputEvent) -> bool:
	if not _active or _builder == null:
		return false
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return false
		var r := _studio.pick_ray_local(_builder, mb.position)
		if r.is_empty():
			return false
		if mb.pressed:
			_drag_jack = _builder.pick_jack(r["origin"], r["dir"])
			return not _drag_jack.is_empty()
		if not _drag_jack.is_empty():
			var to := _builder.pick_jack(r["origin"], r["dir"])
			var from := _drag_jack
			_drag_jack = {}
			if not to.is_empty() and str(to["dev"]) != str(from["dev"]):
				connect_ports(from, to)
			else:
				select_device(str(from["dev"]))
			return true
	return false


func _on_studio_click(pos: Vector2, button: int) -> void:
	if button != MOUSE_BUTTON_LEFT:
		return
	var r := _studio.pick_ray_local(_builder, pos)
	if r.is_empty():
		return
	select_device(_builder.pick_device(r["origin"], r["dir"]))


# ---------------------------------------------------------------------------
# Refresh
# ---------------------------------------------------------------------------

func _refresh(refit: bool) -> void:
	_design = NetSolve.solve(_spec)
	var lay := NetSheet.layout(_design)
	_diagram.set("selected_dev", _sel_dev)
	_diagram.set("selected_cable", _sel_cable)
	_diagram.call("set_layout", lay, refit)
	if refit:
		_diagram.call_deferred("fit")
	_builder.build(_design)
	_builder.set_label_mode("all" if _names_btn != null and _names_btn.button_pressed else "selected")
	_builder.set_selected(_sel_dev)
	var levels := NetSheet._levels(_design)
	for uid in _design.get("devices", {}):
		var lv := str(levels.get(uid, ""))
		if lv != "" and bool(_design["devices"][uid].get("powered", false)):
			_builder.set_status(str(uid), lv)
	_shell.set_undo_state(not _undo.is_empty(), not _redo.is_empty())
	if _shell.name_edit != null and not _shell.name_edit.has_focus():
		_shell.name_edit.text = str(_spec.get("name", ""))
	_refresh_tiles()
	_refresh_checks()
	_refresh_selection()
	_refresh_bom()


func _refresh_tiles() -> void:
	var t: Dictionary = _design.get("totals", {}) as Dictionary
	var budget := 0.0
	var used := 0.0
	for pu in _design.get("pse", {}):
		budget += float(_design["pse"][pu]["budget_w"])
		used += float(_design["pse"][pu]["used_w"])
	var errs := 0
	for c in _design.get("checks", []) as Array:
		if str((c as Dictionary)["level"]) == "error":
			errs += 1
	_col.set_tiles([
		{"caption": "From the outlets", "value": UiText.num(float(t.get("w_typ", 0.0)), "W"),
			"tip": "What the whole network draws at the wall, adapters' losses included (%s at most)" % UiText.num(float(t.get("w_max", 0.0)), "W")},
		{"caption": "A day", "value": UiText.num(float(t.get("kwh_day", 0.0)) * 1000.0, "Wh"),
			"tip": "Running all day and night: what the battery has to cover overnight"},
		{"caption": "To buy", "value": "$%s" % UiText.thousands(roundi(float(t.get("usd", 0.0)))),
			"tip": "Everything on the build list"},
		{"caption": "PoE used", "value": ("%s of %s" % [UiText.num(used, "W"), UiText.num(budget, "W")]) if budget > 0.0 else "none",
			"tip": "What powered devices draw from the PoE switches and injectors against what they can give"},
		{"caption": "Cable", "value": UiText.num(float(t.get("cable_m", 0.0)), "m"), "tip": "Ethernet and fiber, run lengths"},
		{"caption": "Problems", "value": str(errs) if errs > 0 else "none", "level": "error" if errs > 0 else "ok",
			"tip": "Checks that will stop something working"},
	])
	if errs > 0:
		_shell.set_badge("%s to fix" % UiText.count(errs, "problem"), "error")
	elif not (_design.get("checks", []) as Array).is_empty():
		_shell.set_badge(UiText.count((_design["checks"] as Array).size(), "note"), "warn")
	else:
		_shell.set_badge("Checks pass", "ok")


func _refresh_checks() -> void:
	for c in _checks_box.get_children():
		_checks_box.remove_child(c)
		c.queue_free()
	var checks: Array = _design.get("checks", []) as Array
	if checks.is_empty():
		_checks_box.add_child(EmptyState.row("circle-check", "Everything has power and a way to the server."))
		return
	var i := 0
	for c in checks:
		var cd := c as Dictionary
		var lvl := str(cd["level"])
		var lc := UITheme.C_ERROR if lvl == "error" else (UITheme.C_WARN if lvl == "warn" else UITheme.C_INFO)
		var card := PanelContainer.new()
		card.name = "check_%d" % i
		var sbx := StyleBoxFlat.new()
		sbx.bg_color = Color(lc.r, lc.g, lc.b, 0.08)
		sbx.border_color = lc
		sbx.border_width_left = 3
		sbx.set_corner_radius_all(5)
		sbx.content_margin_left = 10.0
		sbx.content_margin_right = 8.0
		sbx.content_margin_top = 6.0
		sbx.content_margin_bottom = 6.0
		card.add_theme_stylebox_override("panel", sbx)
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		card.add_child(row)
		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", 6)
		var ico := TextureRect.new()
		ico.texture = UiIcons.icon("circle-alert" if lvl == "error" else ("triangle-alert" if lvl == "warn" else "info"), 16)
		ico.modulate = lc
		ico.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		ico.custom_minimum_size = Vector2(16, 16)
		head.add_child(ico)
		var lbl := Label.new()
		lbl.text = str(cd["text"])
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.custom_minimum_size = Vector2(200, 0)
		lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		lbl.add_theme_color_override("font_color", UITheme.C_TEXT if lvl != "info" else UITheme.C_TEXT_S)
		head.add_child(lbl)
		row.add_child(head)
		var btns := HBoxContainer.new()
		if str(cd.get("why", "")) != "":
			var why := Button.new()
			why.name = "why"
			why.text = "Why?"
			UITheme.style_button(why)
			var why_lbl := Label.new()
			why_lbl.text = str(cd["why"])
			why_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			why_lbl.custom_minimum_size = Vector2(200, 0)
			why_lbl.add_theme_font_size_override("font_size", UITheme.FONT_XS)
			why_lbl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
			why_lbl.visible = false
			why.pressed.connect(func() -> void: why_lbl.visible = not why_lbl.visible)
			btns.add_child(why)
			row.add_child(why_lbl)
		if not (cd.get("fix", {}) as Dictionary).is_empty():
			var fx := Button.new()
			fx.name = "fix"
			fx.text = "Fix"
			UiIcons.apply(fx, "sparkles", "Let the designer fix this")
			UITheme.style_button(fx)
			fx.pressed.connect(func() -> void: apply_fix(cd), CONNECT_DEFERRED)
			btns.add_child(fx)
		var ids: Array = cd.get("ids", []) as Array
		if not ids.is_empty():
			var show := Button.new()
			show.name = "show"
			show.text = "Show it"
			UITheme.style_button(show)
			var first := str(ids[0])
			show.pressed.connect(func() -> void:
				if NetSpec.device(_spec, first).is_empty():
					select_cable(first)
				else:
					select_device(first))
			btns.add_child(show)
		if btns.get_child_count() > 0:
			row.add_child(btns)
		_checks_box.add_child(card)
		i += 1


func _refresh_selection() -> void:
	if _builder != null:
		_builder.set_selected(_sel_dev)
	_diagram.set("selected_dev", _sel_dev)
	_diagram.set("selected_cable", _sel_cable)
	_diagram.queue_redraw()
	for c in _card.get_children():
		_card.remove_child(c)
		c.queue_free()
	if _sel_dev != "" and (_design.get("devices", {}) as Dictionary).has(_sel_dev):
		_device_card(_sel_dev)
	elif _sel_cable != "" and (_design.get("links", {}) as Dictionary).has(_sel_cable):
		_cable_card(_sel_cable)
	else:
		_card.add_child(EmptyState.row("box", "Click a device or a cable in the diagram."))


func _device_card(uid: String) -> void:
	var dv: Dictionary = _design["devices"][uid]
	var r: Dictionary = dv["row"]
	_card.add_child(_device_header(uid, dv))
	var name_e := FormRow.text_edit("Name", str(r.get("name", "")), func(t: String) -> void:
		_push_undo()
		var sd := NetSpec.device(_spec, uid)
		if not sd.is_empty():
			sd["label"] = t.strip_edges()
		_refresh(false), "", "card_name")
	(name_e.control as LineEdit).text = str(dv.get("label", ""))
	_card.add_child(name_e)
	_card.add_child(FormRow.value("Model", "%s %s" % [str(r.get("brand", "")), str(r.get("model", ""))]))
	var pw: Dictionary = dv.get("power", {}) as Dictionary
	var how := str(pw.get("why", "")) if not bool(pw.get("ok", false)) else NetSheet._sub(dv, _design).get_slice(" · ", 2)
	_card.add_child(FormRow.value("Power", how if how != "" else "—"))
	_card.add_child(FormRow.value("Draws", "%s typical, %s at most" % [UiText.num(float(dv["own"]["typ"]), "W"), UiText.num(float(dv["own"]["max"]), "W")]))
	var ins: Array = r.get("power_in", []) as Array
	if ins.size() > 1:
		var items: Array = []
		for i in ins.size():
			var pi := ins[i] as Dictionary
			items.append([i, _power_word(pi)])
		var o := FormRow.option("Powered by", items, func(m: Variant) -> void: set_opt(uid, "power_choice", int(m)),
			"Which of its power inputs is used", "card_power")
		var cur := int((NetSpec.device(_spec, uid).get("opts", {}) as Dictionary).get("power_choice", 0))
		(o.control as OptionButton).select(clampi(cur, 0, ins.size() - 1))
		_card.add_child(o)
	if float(r.get("cost_usd", 0.0)) > 0.0:
		_card.add_child(FormRow.value("Price", "$%d (%s)" % [int(float(r["cost_usd"])), "maker's list price" if str(r.get("source", "")) != "estimate" else "estimate"]))
	var path: Dictionary = (_design.get("paths", {}) as Dictionary).get(uid, {}) as Dictionary
	if not path.is_empty():
		_card.add_child(FormRow.value("Reaches", "the server" if bool(path.get("server", false)) else "NOT the server"))
	_measured_rows(uid)
	_uisp_row(uid)
	var place: Dictionary = NetSpec.device(_spec, uid).get("place", {}) as Dictionary
	var row2 := HBoxContainer.new()
	if str(place.get("prop_id", "")) != "":
		var show := Button.new()
		show.name = "card_show"
		show.text = "Show in world"
		UiIcons.apply(show, "eye", "Close the designer and look at it where it stands")
		UITheme.style_button(show)
		show.pressed.connect(func() -> void: show_in_world(uid), CONNECT_DEFERRED)
		row2.add_child(show)
	var pl := Button.new()
	pl.name = "card_place"
	pl.text = "Place in world" if str(place.get("prop_id", "")) == "" else "Place again"
	UiIcons.apply(pl, "plus", "Apply the design to the site, then stand this device in the world: on a table, or on a mast if it goes outside")
	UITheme.style_button(pl)
	pl.disabled = _view() == null
	pl.pressed.connect(func() -> void: place_in_world(uid), CONNECT_DEFERRED)
	row2.add_child(pl)
	_card.add_child(row2)
	var rm := Button.new()
	rm.name = "card_remove"
	rm.text = "Remove"
	UiIcons.apply(rm, "trash-2", "Remove this device and its cables (Delete)")
	UITheme.style_button(rm)
	rm.pressed.connect(remove_selected, CONNECT_DEFERRED)
	_card.add_child(rm)


## The selected device's picture with its name, model and what it is.
func _device_header(uid: String, dv: Dictionary) -> Control:
	var r: Dictionary = dv["row"]
	var box := HBoxContainer.new()
	box.name = "card_head"
	box.add_theme_constant_override("separation", 10)
	var pic := Control.new()
	pic.name = "card_pic"
	pic.custom_minimum_size = Vector2(120, 86)
	var look := NetLook.of(r)
	var levels := NetSheet._levels(_design)
	var lv := str(levels.get(uid, ""))
	var state := ("warn" if lv == "warn" else ("error" if lv == "error" else "ok")) if bool(dv.get("powered", false)) else "error"
	var poe := 0
	var lit := 0
	for p in r.get("ports", []) as Array:
		if (p as Dictionary).has("poe_out"):
			poe += 1
	for lu in _design.get("links", {}):
		var l: Dictionary = _design["links"][lu]
		if str(l["a"]["dev"]) == uid or str(l["b"]["dev"]) == uid:
			lit += 1
	var opts := {"ports": (r.get("ports", []) as Array).size(), "poe": poe, "lit": lit, "size_mm": r.get("size_mm", [150, 30, 100])}
	pic.draw.connect(func() -> void:
		ICONS._rr_fill(pic, Rect2(Vector2.ZERO, pic.size), 8.0, Color(0.16, 0.18, 0.23))
		ICONS.draw(pic, Rect2(Vector2(8, 8), pic.size - Vector2(16, 16)), look, state, opts))
	box.add_child(pic)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 2)
	var t := Label.new()
	t.text = str(dv.get("label", ""))
	t.add_theme_font_override("font", UITheme.font("semibold"))
	t.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(t)
	var m := Label.new()
	var model_s := str(r.get("model", ""))
	var brand_s := str(r.get("brand", ""))
	m.text = model_s if model_s.begins_with(brand_s) else "%s %s" % [brand_s, model_s]
	m.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	m.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	col.add_child(m)
	var s := Label.new()
	s.text = NetCatalog.size_line(r)
	s.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	s.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	s.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(s)
	var tags := HFlowContainer.new()
	tags.add_theme_constant_override("h_separation", 4)
	for tg in _device_tags(r):
		tags.add_child(_tag(str(tg)))
	col.add_child(tags)
	box.add_child(col)
	return box


func _device_tags(r: Dictionary) -> Array:
	var out: Array = []
	out.append(UiText.from_id(str(r.get("class", ""))))
	if bool(r.get("outdoor", false)):
		out.append("Outdoor" + ((" " + str(r["ip"])) if str(r.get("ip", "")) != "" else ""))
	if (r.get("wifi_bands", []) as Array).size() > 0:
		out.append("Wi-Fi " + "/".join(PackedStringArray(r["wifi_bands"] as Array)) + " GHz")
	if NetCatalog.poe_only(r):
		out.append("PoE powered")
	if str(r.get("source", "")) == NetCatalog.SRC_EST or str(r.get("source", "")).begins_with("estimate"):
		out.append("Estimated numbers")
	return out


func _tag(t: String) -> Control:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.06)
	sb.set_corner_radius_all(9)
	sb.content_margin_left = 7.0
	sb.content_margin_right = 7.0
	sb.content_margin_top = 1.0
	sb.content_margin_bottom = 1.0
	p.add_theme_stylebox_override("panel", sb)
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	l.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	p.add_child(l)
	return p


func _cable_card(lu: String) -> void:
	var l: Dictionary = _design["links"][lu]
	var a := str(NetSpec.device(_spec, str(l["a"]["dev"])).get("label", ""))
	var b := str(NetSpec.device(_spec, str(l["b"]["dev"])).get("label", ""))
	_card.add_child(FormRow.value("Cable", "%s → %s" % [a, b]))
	_card.add_child(FormRow.value("Kind", UiText.from_id(str(l["kind"]))))
	if str(l.get("poe_std", "")) != "":
		_card.add_child(FormRow.value("PoE", NetSheet._poe_word(str(l["poe_std"]))))
	if str(l["kind"]) in ["ethernet", "fiber"]:
		var sp := FormRow.spin("Length", 0.0, 500.0, 1.0, "m", func(v: float) -> void:
			_push_undo()
			var sl := NetSpec.link(_spec, lu)
			if not sl.is_empty():
				sl["length_m"] = v
			_refresh(false), "Run length, slack included", "card_length")
		(sp.control as SpinBox).set_value_no_signal(maxf(float(l.get("length_m", NetSpec.DEFAULT_PATCH_M)), 0.0))
		_card.add_child(sp)
	var rm := Button.new()
	rm.name = "card_remove"
	rm.text = "Remove cable"
	UiIcons.apply(rm, "trash-2", "Unplug this cable (Delete)")
	UITheme.style_button(rm)
	rm.pressed.connect(remove_selected, CONNECT_DEFERRED)
	_card.add_child(rm)


func _power_word(pi: Dictionary) -> String:
	match str(pi.get("via", "")):
		"poe":
			return "PoE"
		"usb_c":
			return "USB-C adapter"
		"ac_adapter", "dc_barrel":
			return "%s adapter" % UiText.num(float(pi.get("v", 12.0)), "V")
		"ac_iec":
			return "Mains cord"
		"dc_terminal":
			return "DC terminals"
	return UiText.from_id(str(pi.get("via", "")))


func _refresh_bom() -> void:
	for c in _bom_box.get_children():
		_bom_box.remove_child(c)
		c.queue_free()
	var bom: Dictionary = _design.get("bom", {}) as Dictionary
	_bom_box.add_child(SectionHeader.make("Build list", "box"))
	var hdr := _bom_row(null, "Qty", "Item", "Each", "Total", true)
	_bom_box.add_child(hdr)
	var groups := [["device", "Devices"], ["adapter", "Power adapters"], ["cable", "Cable"], ["plug", "Plugs"]]
	var k := 0
	for g in groups:
		var any := false
		for ln in bom.get("lines", []) as Array:
			var ld := ln as Dictionary
			if str(ld["kind"]) != str(g[0]):
				continue
			if not any:
				var gl := Label.new()
				gl.text = str(g[1])
				gl.add_theme_font_size_override("font_size", UITheme.FONT_XS)
				gl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
				_bom_box.add_child(gl)
				any = true
			var row := _bom_row(ld, _qty(ld), str(ld["what"]), "$%s" % _money(float(ld["usd_each"])),
				"$%s" % UiText.thousands(roundi(float(ld["usd"]))), false)
			if k % 2 == 1:
				row.set_meta("alt", true)
			_bom_box.add_child(row)
			k += 1
	var tot := Label.new()
	tot.name = "bom_total"
	tot.text = "Total  $%s" % UiText.thousands(roundi(float(bom.get("total_usd", 0.0))))
	tot.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	tot.add_theme_font_override("font", UITheme.font("semibold"))
	tot.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	_bom_box.add_child(tot)
	var t: Dictionary = _design.get("totals", {}) as Dictionary
	_bom_box.add_child(SectionHeader.make("Running it", "plug"))
	var run := Label.new()
	var wh := float(t.get("kwh_day", 0.0)) * 1000.0
	run.text = "%s from the outlets, %s a day. On a 5 kWh battery that is %d %% of a full charge every 24 hours; overnight (14 h) about %s." % [
		UiText.num(float(t.get("w_typ", 0.0)), "W"), UiText.num(wh, "Wh"), roundi(wh / 5000.0 * 100.0),
		UiText.num(float(t.get("w_typ", 0.0)) * 14.0, "Wh")]
	run.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	run.custom_minimum_size = Vector2(300, 0)
	_bom_box.add_child(run)


## One build-list row: a picture of the device (devices only), quantity,
## what, price each and the line's total.
func _bom_row(ld: Variant, qty: String, what: String, each: String, total: String, header: bool) -> Control:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.0 if header else 0.03)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 6.0
	sb.content_margin_right = 8.0
	sb.content_margin_top = 3.0
	sb.content_margin_bottom = 3.0
	p.add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	p.add_child(row)
	var pic := Control.new()
	pic.custom_minimum_size = Vector2(46, 30 if not header else 4)
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if ld is Dictionary and str((ld as Dictionary).get("kind", "")) == "device":
		var rr := NetCatalog.row(str((ld as Dictionary)["id"]))
		if not rr.is_empty():
			var look := NetLook.of(rr)
			var opts := {"ports": (rr.get("ports", []) as Array).size(), "size_mm": rr.get("size_mm", [150, 30, 100])}
			pic.draw.connect(func() -> void: ICONS.draw(pic, Rect2(Vector2(2, 2), pic.size - Vector2(4, 4)), look, "ok", opts))
	row.add_child(pic)
	var cells := [[qty, 54.0, HORIZONTAL_ALIGNMENT_RIGHT], [what, 0.0, HORIZONTAL_ALIGNMENT_LEFT],
		[each, 80.0, HORIZONTAL_ALIGNMENT_RIGHT], [total, 90.0, HORIZONTAL_ALIGNMENT_RIGHT]]
	for c in cells:
		var l := Label.new()
		l.text = str(c[0])
		l.horizontal_alignment = c[2]
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		l.custom_minimum_size = Vector2(float(c[1]), 0)
		if float(c[1]) == 0.0:
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.add_theme_font_size_override("font_size", UITheme.FONT_XS if header else UITheme.FONT_SM)
		l.add_theme_color_override("font_color", UITheme.C_TEXT_S if header else UITheme.C_TEXT)
		row.add_child(l)
	return p


static func _money(v: float) -> String:
	return UiText.thousands(roundi(v)) if v >= 10.0 else ("%.2f" % v)


func _qty(ld: Dictionary) -> String:
	return ("%d %s" % [int(float(ld["qty"])), str(ld["unit"])]).strip_edges() if str(ld["unit"]) != "" else str(int(float(ld["qty"])))


func _say(t: String) -> void:
	if _status != null:
		_status.text = t
		_status.tooltip_text = t


# ---------------------------------------------------------------------------
# Designs: built-ins, yours, this site
# ---------------------------------------------------------------------------

func _builtins() -> Array:
	var out: Array = []
	for b in [
			["Starlink camp (UniFi)", {"uplink": "gen_starlink_std", "prefer": "unifi",
				"things": [{"kind": "server"}, {"kind": "this_computer"}, {"kind": "board"}, {"kind": "board"}, {"kind": "board"}]}],
			["Phone hotspot, small camp", {"uplink": "gen_lte_modem", "prefer": "generic",
				"things": [{"kind": "server"}, {"kind": "this_computer"}, {"kind": "board"}]}],
			["Radio link to a far camp (UISP)", {"uplink": "gen_starlink_std", "prefer": "uisp", "base_pos": [0.0, 0.0],
				"things": [{"kind": "server", "pos": [2.0, 0.0]}, {"kind": "this_computer", "pos": [2.0, 1.0]},
					{"kind": "camera", "pos": [8.0, 4.0]}, {"kind": "board", "pos": [140.0, 0.0]}, {"kind": "board", "pos": [142.0, 3.0]}]}],
			["No internet: camp only", {"uplink": "", "prefer": "unifi",
				"things": [{"kind": "server"}, {"kind": "computer"}, {"kind": "board"}, {"kind": "board"}]}]]:
		var needs := (b[1] as Dictionary).duplicate(true)
		needs["name"] = str(b[0])
		out.append({"name": str(b[0]), "kind": "builtin", "spec": NetAuto.propose(needs)["spec"]})
	return out


func _refresh_designs() -> void:
	_entries.clear()
	var site := _site_spec()
	if not (site.get("devices", []) as Array).is_empty():
		_entries.append({"name": "On this site", "kind": "site", "spec": site})
	var u := UispService.find()
	if u != null and u.is_connected_uisp() and not u.device_rows.is_empty():
		var site_name := ""
		for r in u.site_rows:
			if str(r["id"]) == str(u.profile().get("site_id", "")) or u.site_rows.size() == 1:
				site_name = str(r["name"])
		var imp := NetAuto.import_uisp(u.device_rows, u.link_rows, site_name)
		_entries.append({"name": "From UISP" + ((": " + site_name) if site_name != "" else ""), "kind": "uisp", "spec": imp["spec"],
			"note": "%s, %s%s" % [UiText.count(int(imp["devices"]), "device"), UiText.count(int(imp["links"]), "link"),
				(", %d stand-in" % int(imp["stand_ins"])) if int(imp["stand_ins"]) > 0 else ""]})
	_entries.append_array(_builtins())
	var lib: Dictionary = _load_json(LIBRARY_PATH)
	for e in lib.get("designs", []) as Array:
		if e is Dictionary and (e as Dictionary).get("spec") is Dictionary:
			_entries.append({"name": "★ " + str(e.get("name", "")), "kind": "yours", "spec": e["spec"]})
	_gallery.clear()
	for e in _entries:
		var i := _gallery.add_item(str(e["name"]), false)
		var n := ((e["spec"] as Dictionary).get("devices", []) as Array).size()
		_gallery.set_item_subtitle(i, str(e.get("note", UiText.count(n, "device"))))


func _on_design_picked(i: int) -> void:
	if i < 0 or i >= _entries.size():
		return
	_push_undo()
	_spec = NetSpec.resolve((_entries[i]["spec"] as Dictionary).duplicate(true))
	_sel_dev = ""
	_sel_cable = ""
	_refresh(true)


# ---------------------------------------------------------------------------
# UISP (Phase 5): import and bind
# ---------------------------------------------------------------------------

var _uisp_btn: Button
## The last bind's result {bound, ambiguous, unbound} (checks).
var uisp_bind_result: Dictionary = {}


## Open the design UISP describes (the Designs list's "From UISP" entry).
func import_from_uisp() -> bool:
	_refresh_designs()
	for i in _entries.size():
		if str(_entries[i].get("kind", "")) == "uisp":
			_on_design_picked(i)
			return true
	_say("Connect to UISP first (Settings → Network monitoring)")
	return false


## Bind the design's devices to UISP's: by an existing binding, then the
## same name, then the only device of the same model. Devices left to pick
## say so on their card.
func bind_to_uisp() -> Dictionary:
	var u := UispService.find()
	if u == null or not u.is_connected_uisp():
		_say("Connect to UISP first (Settings → Network monitoring)")
		return {}
	_push_undo()
	uisp_bind_result = NetAuto.bind_uisp(_spec, u.device_rows)
	var nb := (uisp_bind_result["bound"] as Dictionary).size()
	var na := (uisp_bind_result["ambiguous"] as Array).size()
	_say("Bound %s to UISP%s" % [UiText.count(nb, "device"), ("; %d to pick on their cards" % na) if na > 0 else ""])
	_refresh(false)
	return uisp_bind_result


## Bind one device by hand ("" unbinds).
func set_uisp_device(uid: String, uisp_id: String) -> void:
	var dv := NetSpec.device(_spec, uid)
	if dv.is_empty():
		return
	_push_undo()
	if not (dv.get("place") is Dictionary):
		dv["place"] = {}
	if uisp_id == "":
		(dv["place"] as Dictionary).erase("uisp_device_id")
	else:
		dv["place"]["uisp_device_id"] = uisp_id
	_refresh(false)


## The device card's UISP row: which UISP device this is.
func _uisp_row(uid: String) -> void:
	var u := UispService.find()
	if u == null or not u.is_connected_uisp() or u.device_rows.is_empty():
		return
	var cur := str((NetSpec.device(_spec, uid).get("place", {}) as Dictionary).get("uisp_device_id", ""))
	var items: Array = [["", "Not bound"]]
	var sel := 0
	for d in u.device_rows:
		items.append([str(d["id"]), "%s · %s" % [str(d["name"]), str(d.get("model_name", d.get("model", "")))]])
		if str(d["id"]) == cur:
			sel = items.size() - 1
	var amb := false
	for a in uisp_bind_result.get("ambiguous", []):
		if str(a["uid"]) == uid:
			amb = true
	var o := FormRow.option("UISP device", items, func(v: Variant) -> void: set_uisp_device(uid, str(v)),
		"Which device in UISP this is" + (" (more than one could be: pick it)" if amb else ""), "card_uisp")
	(o.control as OptionButton).select(sel)
	_card.add_child(o)


func save_design() -> void:
	var lib: Dictionary = _load_json(LIBRARY_PATH)
	var designs: Array = lib.get("designs", []) as Array
	var nm := str(_spec.get("name", "Camp network")).strip_edges()
	var kept: Array = []
	for e in designs:
		if e is Dictionary and str(e.get("name", "")) != nm:
			kept.append(e)
	kept.append({"name": nm, "spec": NetPack.clean(_spec)})
	lib["designs"] = kept
	_save_json(LIBRARY_PATH, lib)
	_refresh_designs()
	_say("Saved \"%s\" in your library." % nm)


func _on_forget() -> void:
	var sel := _gallery.get_selected_items()
	if sel.is_empty():
		return
	var e: Dictionary = _entries[sel[0]]
	if str(e["kind"]) != "yours":
		_say("Only your own designs (★) can be forgotten.")
		return
	var nm := str(e["name"]).trim_prefix("★ ")
	var lib: Dictionary = _load_json(LIBRARY_PATH)
	var kept: Array = []
	for d in lib.get("designs", []) as Array:
		if d is Dictionary and str(d.get("name", "")) != nm:
			kept.append(d)
	lib["designs"] = kept
	_save_json(LIBRARY_PATH, lib)
	_refresh_designs()


func share_code() -> String:
	return NetPack.encode(_spec)


func load_code(text: String) -> bool:
	var r := NetPack.decode(text)
	if not bool(r.get("ok", false)):
		_say(str(r.get("why", "")))
		return false
	_push_undo()
	_spec = NetSpec.resolve(r["spec"])
	_sel_dev = ""
	_sel_cable = ""
	_refresh(true)
	_say("Opened \"%s\"." % str(_spec.get("name", "")))
	return true


## The diagram (SVG), the build list (CSV) and the design (JSON) under
## user://netlab_designs/<name>/. Returns the folder.
func export_files() -> String:
	var slug := str(_spec.get("name", "network")).to_lower().replace(" ", "_").validate_filename()
	if slug == "":
		slug = "network"
	var dir := EXPORT_DIR + "/" + slug
	DirAccess.make_dir_recursive_absolute(dir)
	var lay := NetSheet.layout(_design)
	_write_text(dir + "/diagram.svg", NetSheet.svg(lay, str(_spec.get("name", "Network"))))
	var csv := "what,qty,unit,usd_each,usd\n"
	for ln in (_design.get("bom", {}) as Dictionary).get("lines", []) as Array:
		var ld := ln as Dictionary
		csv += "\"%s\",%s,%s,%.2f,%.2f\n" % [str(ld["what"]).replace("\"", "'"), str(ld["qty"]), str(ld["unit"]), float(ld["usd_each"]), float(ld["usd"])]
	_write_text(dir + "/bom.csv", csv)
	_write_text(dir + "/design.json", JSON.stringify(NetPack.clean(_spec), "\t"))
	_say("Wrote the diagram, build list and design to %s" % ProjectSettings.globalize_path(dir))
	return dir


# ---------------------------------------------------------------------------
# The site
# ---------------------------------------------------------------------------

func _view() -> Node:
	return ServiceLocator.graph()


func _site_spec() -> Dictionary:
	var v := _view()
	if v == null or not v.has_method("network_design_from_graph"):
		return {}
	return v.call("network_design_from_graph", _scope) as Dictionary


func _prefill_wizard() -> void:
	var site := _site_spec()
	var boards := 0
	for d in site.get("devices", []) as Array:
		if str((d as Dictionary).get("model", "")) == "esp_board":
			boards += 1
	if boards > 0:
		(_wiz["board"] as SpinBox).value = boards


## Put the design on the graph. Wall-powered devices are wired to the site's
## first inverter / controller when it has one.
func apply() -> Dictionary:
	var v := _view()
	if v == null or not v.has_method("apply_network_design"):
		_say("Open the designer in a world to apply it to the site.")
		return {}
	var opts := {"scope": _scope}
	var ctl := _site_controller(v)
	if ctl != "":
		opts["ac_from"] = {"item": ctl, "handle": "acOutput"}
	var res: Dictionary = v.call("apply_network_design", _spec, opts)
	_say("Applied: %d added, %d updated, %d removed%s." % [(res.get("added", []) as Array).size(), (res.get("updated", []) as Array).size(),
		(res.get("removed", []) as Array).size(), "" if ctl != "" else " (no inverter on the site to wire the outlets to)"])
	return res


## Apply, then stand one device in the world (begin_placement with its record).
func place_in_world(uid: String) -> bool:
	var main := get_tree().current_scene
	if _view() == null or NetSpec.device(_spec, uid).is_empty():
		_say("Placing needs a world.")
		return false
	apply()
	var r: Dictionary = PlacedPropService.begin_placement(main, NetPlace.DEVICE_MODEL_ID,
		{"record_extra": {"net_device_spec": NetPlace.device_record(_spec, uid), "collision_enabled": true}})
	if not bool(r.get("ok", true)):
		_say(str(r.get("error", "Could not start placing.")))
		return false
	close()
	return true


## The indoor gear with no place yet, in one cabinet.
func cabinet_uids() -> Array:
	var out: Array = []
	for d in _spec.get("devices", []) as Array:
		var dd := d as Dictionary
		if str((dd.get("place", {}) as Dictionary).get("prop_id", "")) != "":
			continue
		var row := NetCatalog.row(str(dd.get("model", "")))
		if NetPlace.mount_of(row, dd.get("opts", {}) as Dictionary) != "mast":
			out.append(str(dd["uid"]))
	return out


func place_cabinet() -> bool:
	var main := get_tree().current_scene
	var uids := cabinet_uids()
	if _view() == null or uids.is_empty():
		_say("Nothing indoor is waiting to be placed." if _view() != null else "Placing needs a world.")
		return false
	apply()
	var r: Dictionary = PlacedPropService.begin_placement(main, NetPlace.CABINET_MODEL_ID,
		{"record_extra": {"net_cabinet_spec": NetPlace.cabinet_record(_spec, uids), "collision_enabled": true}})
	if not bool(r.get("ok", true)):
		_say(str(r.get("error", "Could not start placing.")))
		return false
	close()
	return true


func show_in_world(uid: String) -> void:
	var place: Dictionary = NetSpec.device(_spec, uid).get("place", {}) as Dictionary
	var gid := str(place.get("graph_item_id", ""))
	var v := _view()
	if v == null or gid == "" or not v.has_method("locate_item_in_world"):
		return
	close()
	v.call("locate_item_in_world", gid)


func _site_controller(v: Node) -> String:
	var m: Variant = v.get("model")
	if not (m is GraphModel):
		return ""
	for it in (m as GraphModel).items:
		var d := it as Dictionary
		if str(d.get("type", "")) == "controller" and str(d.get("scope_id", "root")) == _scope:
			return str(d.get("id", ""))
	return ""


func _router_uid() -> String:
	for d in _spec.get("devices", []) as Array:
		var r := NetCatalog.row(str((d as Dictionary).get("model", "")))
		if str(r.get("class", "")) in ["router", "gateway"] or bool(r.get("routes", false)):
			return str(d["uid"])
	return ""


# ---------------------------------------------------------------------------
# Files
# ---------------------------------------------------------------------------

static func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var v: Variant = JSON.parse_string(f.get_as_text())
	return v as Dictionary if v is Dictionary else {}


static func _save_json(path: String, data: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "\t"))


static func _write_text(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
