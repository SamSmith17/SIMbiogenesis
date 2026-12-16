extends Control
class_name UnifiedLibraryModal

## Unified Library browser (Wave 7) — Buildings / Graph nodes / Vegetation /
## Structures. Aggregates ModelCatalog, ComponentPresets, and veg/building
## entry points. Selecting an item routes into the existing placement or
## editor flow. Open via timeline 📦 or input action `toggle_library` (U).

const MODAL_NAME := "unified_library"
const SCRIPT_PATH := "res://scenes/ui/unified_library_modal.gd"
const _THUMBS := preload("res://scenes/ui/library_thumbs.gd")

const C_BG := UITheme.C_BG
const C_PANEL := UITheme.C_PANEL
const C_BORDER := UITheme.C_BORDER
const C_PRIMARY := UITheme.C_PRIMARY
const C_TEXT := UITheme.C_TEXT
const C_TEXT_S := UITheme.C_TEXT_S

var _loader: Node = null
var _active := false
var _dim: ColorRect = null
var _panel: PanelContainer = null
var _search: LineEdit = null
var _chips: Dictionary = {}      # section -> Button
var _sections: Dictionary = {}   # section -> {box, header, built}
var _entries: Dictionary = {}    # section -> Array[Dictionary]
var _section := "Designers"
var _body: VBoxContainer = null
var _scroll: ScrollContainer = null
var _empty: Control = null
var _status: Label = null
## Library page showing one designer's designs ("" = everything). Typing or
## a section chip clears it.
var _designer_only := ""
var _thumbs: ThumbRenderer = null

## The page's sections, in order. `big` cards carry a picture on top.
const SECTIONS := [
	{"id": "Designers", "icon": "pencil", "big": true, "note": "Make your own, then place it"},
	{"id": "Spaces", "icon": "house", "big": true, "note": "Rooms people cook, eat, wash and work in"},
	{"id": "Structures", "icon": "box", "big": true, "note": "Ready-made things to place in the world"},
	{"id": "Vehicles", "icon": "truck", "big": true, "note": "Place one, walk up and drive"},
	{"id": "Blueprints", "icon": "map", "big": false, "note": "A whole working site, added to this world"},
	{"id": "Library", "icon": "layers", "big": false, "note": "Everything you can add: graph parts and every designer's designs, as one list"},
	{"id": "Vegetation", "icon": "trees", "big": false, "note": "Paint plants and tune how they look"},
	{"id": "Buildings", "icon": "house", "big": false, "note": "The map's buildings"},
]
const CARD_W := 232.0
const PIC_H := 124.0
const ROW_W := 352.0

## Designer card kind → DesignerRegistry id (its presets in the Library).
const DESIGNER_IDS := {
	"building_designer": "building", "pallet_rack": "pallet_rack", "flatpack": "flatpack",
	"domelab": "domelab", "toroidlab": "toroidlab", "linkage_lab": "linkage", "pvlab": "pvlab",
	"csplab": "csplab", "batterylab": "batterylab", "ctrllab": "ctrllab", "netlab": "netlab",
	"displaylab": "displaylab", "farmbotlab": "farmbotlab", "vinelab": "vinelab", "windlab": "windlab", "peltonlab": "peltonlab", "gantrylab": "gantrylab",
	"tclab": "tclab", "esplab": "esplab", "greenhouse": "greenhouse", "earthship": "earthship",
	"intermodal": "intermodal", "vehiclelab": "vehiclelab",
}

func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	process_mode = Node.PROCESS_MODE_ALWAYS


func _unhandled_input(event: InputEvent) -> void:
	if not InputMap.has_action("toggle_library"):
		return
	if not event.is_action_pressed("toggle_library"):
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or focus is CodeEdit:
		return
	toggle()
	get_viewport().set_input_as_handled()


func bind_loader(loader: Node) -> void:
	_loader = loader


func toggle() -> void:
	if _active:
		close()
	else:
		open()


## `tab` names a section by its first letters ("Vehicles", "struct", "Building").
func open(tab: String = "") -> void:
	_resolve_loader()
	_populate()
	_active = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	CursorController.request_modal(MODAL_NAME, Callable(self, "close"))
	if not tab.is_empty():
		var t := tab.to_lower()
		for sec in SECTIONS:
			var sid := str(sec["id"]).to_lower()
			if sid.begins_with(t) or t.begins_with(sid.trim_suffix("s")):
				_section = str(sec["id"])
				break
	if _search != null:
		_search.text = ""
	_set_designer_only("")
	_show_sections()
	if _search != null:
		_search.grab_focus()


func close() -> void:
	if not _active:
		return
	_active = false
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _thumbs != null:
		_thumbs.clear_queue()
	CursorController.release_modal(MODAL_NAME)


func _resolve_loader() -> void:
	if is_instance_valid(_loader):
		return
	var main := get_tree().current_scene if get_tree() != null else null
	if main == null:
		return
	_loader = main.get_node_or_null("TerrainLoader")
	if _loader == null:
		_loader = TerrainSurfaceQuery.find_terrain_loader(main)


func _build_ui() -> void:
	_dim = ColorRect.new()
	_dim.color = Color(C_BG, 0.85)
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and (e as InputEventMouseButton).pressed:
			close())
	add_child(_dim)

	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(960, 620)
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_panel.add_theme_stylebox_override("panel", UITheme.panel_style())
	add_child(_panel)
	_panel.set_meta("ui_fit_fullscreen", true)
	UiFit.adopt(_panel)
	UiFit.set_content_column(_panel, 1500.0)  # a page of cards, not edge to edge

	_thumbs = ThumbRenderer.make("library")
	_panel.add_child(_thumbs)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", UITheme.SPACE_SM)
	_panel.add_child(root)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", UITheme.SPACE_MD)
	root.add_child(header)
	var title := Label.new()
	title.text = "Library"
	title.add_theme_color_override("font_color", C_TEXT)
	title.add_theme_font_size_override("font_size", UITheme.FONT_XL)
	header.add_child(title)
	_search = LineEdit.new()
	_search.name = "library_search"
	_search.placeholder_text = "Search everything (dome, battery, bus, maple…)"
	_search.clear_button_enabled = true
	_search.right_icon = UiIcons.icon("search", 14)
	_search.custom_minimum_size.x = 420
	_search.text_changed.connect(func(_t: String) -> void:
		_set_designer_only("")
		_show_sections())
	header.add_child(_search)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(gap)
	header.add_child(IconButton.close(close, "Close library (Esc / U)"))

	var chips := HBoxContainer.new()
	chips.add_theme_constant_override("separation", UITheme.SPACE_XS)
	root.add_child(chips)
	for sec in SECTIONS:
		var sid := str(sec["id"])
		var b := IconButton.make(str(sec["icon"]), str(sec["note"]), Callable(), sid)
		b.name = "section_%s" % sid.to_lower().replace(" ", "_")
		b.flat = false
		b.toggle_mode = true
		UITheme.style_button(b)
		b.pressed.connect(func() -> void:
			_section = sid
			_search.text = ""
			_set_designer_only("")
			_show_sections())
		chips.add_child(b)
		_chips[sid] = b

	_scroll = ScrollContainer.new()
	_scroll.name = "scroll"
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", UITheme.SPACE_MD)
	_scroll.add_child(_body)

	_status = Label.new()
	_status.add_theme_color_override("font_color", C_TEXT_S)
	_status.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	root.add_child(_status)


func _designer(kind: String, label: String, detail: String, model_id: String, icon: String = "pencil") -> Dictionary:
	var e := {"kind": kind, "label": label, "detail": detail, "pic_model": model_id, "icon": icon, "verb": "Design…"}
	var did := str(DESIGNER_IDS.get(kind, ""))
	if not did.is_empty():
		e["designer_id"] = did
		e["presets_n"] = DesignerRegistry.presets(did).size()
	return e


## The words under a Library card with no blurb.
func _lib_detail(e: Dictionary) -> String:
	if str(e.get("coverage", "")) == "none":
		var miss := str(e.get("missing", ""))
		return I18n.f("No 3D model yet · needs {designer}", {"designer": str(LibraryCatalog.MISSING_WORDS.get(miss, miss))}) \
			if not miss.is_empty() else "No 3D model yet"
	var did := str(e.get("designer", ""))
	if not did.is_empty():
		return str(DesignerRegistry.info(did).get("label", did))
	return LibraryCatalog.category_label(str(e.get("category", "")))


func _populate() -> void:
	_entries.clear()
	for sid in _sections:
		var sec: Dictionary = _sections[sid]
		if is_instance_valid(sec.get("box")):
			(sec["box"] as Node).queue_free()
	_sections.clear()
	if _thumbs != null:
		_thumbs.clear_queue()

	_entries["Buildings"] = [
		{"kind": "building_library", "label": "Building library", "verb": "Open", "icon": "house",
			"detail": "Styles and models for the map's buildings."},
		{"kind": "building_key", "label": "Edit the building I am looking at", "verb": "Edit", "icon": "pencil",
			"detail": "The building under the crosshair (B), or start a new house."},
	]

	var bps: Array = []
	for bp in SiteBlueprint.presets():
		var bpd: Dictionary = bp
		bps.append({"kind": "blueprint", "preset_id": str(bpd["id"]), "label": str(bpd["label"]),
			"detail": str(bpd.get("blurb", "")), "icon": "map", "verb": "Add…"})
	_entries["Blueprints"] = bps

	var lib: Array = []
	for le in LibraryCatalog.listed():
		var led: Dictionary = le
		var cat_lbl := LibraryCatalog.category_label(str(led["category"]))
		var place_first := (led.get("preset", {}) as Dictionary).is_empty()
		lib.append({
			"kind": "lib_entry", "entry": led,
			"label": str(led["label"]),
			"group": "%s · %s" % [cat_lbl, str(led.get("group", ""))] if str(led.get("group", "")) != cat_lbl else cat_lbl,
			"detail": str(led.get("detail", "")) if not str(led.get("detail", "")).is_empty() else _lib_detail(led),
			"model_id": str(led.get("model_id", "")),
			"designer": str(led.get("designer", "")),
			"icon": LibraryCatalog.category_icon(str(led["category"])),
			"verb": "Place" if place_first else "Add to graph",
		})
	_entries["Library"] = lib

	var veg: Array = [
		{"kind": "veg_paint", "label": "Paint vegetation", "verb": "Open", "icon": "sprout",
			"detail": "Paint, place and clear plants on the map (V)."},
		{"kind": "veg_tune", "label": "Tune look", "verb": "Open", "icon": "sliders-horizontal",
			"detail": "Shape, colour and leaves of each species, in a studio."},
	]
	for sid in VegetationCardFactory.SPECS.keys():
		veg.append({
			"kind": "veg_species",
			"label": UiText.from_id(str(sid)),
			"group": "Species",
			"detail": "Open Tune look on this species.",
			"species": sid,
			"icon": "trees",
			"verb": "Tune look",
		})
	_entries["Vegetation"] = veg

	var designers: Array = [
		_designer("building_designer", "Building designer",
			"A house from a footprint: walls, roof, doors, windows, porch and lights.", "", "house"),
		_designer("pallet_rack", "Pallet rack builder",
			"Buildings from pallet racking: decks, stairs, walls, solar slopes.", PalletRackBuilder.MODEL_ID),
		_designer("flatpack", "Flat-pack furniture",
			"Slotted plywood sofas, benches, tables and chairs, with CNC cut files.", FlatpackBuilder.MODEL_ID),
		_designer("domelab", "Domes and zomes",
			"Geodesic domes, zomes and helix zomes: struts, hubs, plates, cut files.", DomeLabBuilder.MODEL_ID),
		_designer("toroidlab", "Toroids",
			"Bent-tube toroids on pipe fittings with a pleated canopy and a solar ring.", ToroidLabBuilder.MODEL_ID),
		_designer("linkage_lab", "Linkage Lab",
			"Folding scissor-linkage structures (the StarShade designer). Key: N.", "linkage_structure"),
		_designer("pvlab", "Solar arrays",
			"Your real panels on racks or a tracker, wired in strings with live output.", PvLabBuilder.MODEL_ID, "sun"),
		_designer("csplab", "Solar concentrators",
			"Lenses and mirrors: ray trace, suns, heat through a year, tracking structure.", "csplab_concentrator", "sun"),
		_designer("batterylab", "Solar batteries",
			"Packs from their cells up: form, chemistry, series and parallel, busbars, BMS and case, exploded and explained.", "", "battery"),
		_designer("ctrllab", "Controllers & inverters",
			"Charge controllers, inverters and hybrids: shape, colours, heatsink, every terminal where it really is.", "", "cpu"),
		_designer("netlab", "Network",
			"Router, Home Assistant server, uplink, switches, PoE, access points: wired up, powered and costed, with checks that explain.", "", "wifi"),
		_designer("displaylab", "Screens and projectors",
			"TVs, monitors and projectors from their spec sheets: what a projector rig lights on a sphere, the picture a throw gives, a screen glowing at night.", "displaylab_display", "monitor"),
		_designer("farmbotlab", "GrowBots",
			"A gantry robot on a raised bed of any size: crop mix, packing, its day move by move, labour saved vs cost.", "farmbot", "sprout"),
		_designer("vinelab", "Vining crops",
			"Gourd tunnels, hop yards, vineyard rows, bean teepees, or a vine up a shed: the crop, the structure, its season and its harvest.", "vine_trellis", "sprout"),
		_designer("windlab", "Wind turbines",
			"Seven rotor types, generator matching, power curve, cut and print files.", "windlab_turbine", "wind"),
		_designer("peltonlab", "Pelton wheels",
			"Micro-hydro turbines round the standard cup: speed, power, strength checks.", "peltonlab_turbine", "waves"),
		_designer("gantrylab", "CNC gantries",
			"Printers, routers, lasers and plotters on V-slot, with a motion sim and BOM.", GantryLabBuilder.MODEL_ID, "cpu"),
		_designer("tclab", "Tri-clamp assemblies",
			"Sanitary fittings snapped into process runs: reactors, stills, kettles.", "tclab_biochar_reactor", "workflow"),
		_designer("esplab", "ESP sensor boards",
			"Pick a board, add sensors; it wires them and writes the ESPHome YAML.", "esplab_board", "cpu"),
		_designer("greenhouse", "Greenhouses",
			"Gable, lean-to, hoop, gothic and dome greenhouses with beds, FarmBots, grow lights, vents, barrels and rain.", GreenhouseBuilder.MODEL_ID, "sprout"),
		_designer("earthship", "Earthships",
			"Tyre-wall rooms sunk into the ground behind a sloped greenhouse; digs and berms the site.",
			EarthshipBuilder.MODEL_ID, "house"),
		_designer("intermodal", "Containers and pallets",
			"Containers, pallets, IBC totes, drums and rack bays to place or pack into.", "cargo_container", "package"),
		_designer("vehiclelab", "Living vehicles",
			"Vans, buses, RVs, trucks and trailers people live in. Place and drive.", "vehiclelab_van", "truck"),
		_designer("mud_building", "Mud buildings",
			"Sketch a wall plan; the gantry prints it in mud.", "", "house"),
		_designer("materials", "Parametric materials",
			"Tune plywood, lumber, powder coat, metals, glass and plastics, or upload your own PBR textures.", "", "layers"),
	]
	_entries["Designers"] = designers
	_entries["Spaces"] = [
		{"kind": "spaces_kitchen", "label": "Camp kitchen", "icon": "flame", "verb": "Design…",
			"pic_model": CampKitchenBuilder.MODEL_ID,
			"detail": "Lay out the counters a meal is cooked at. Drag fixtures, add prep counters, a fridge or a shed."},
		{"kind": "spaces_dining", "label": "Dining room", "icon": "users", "verb": "Design…",
			"detail": "Tables, chairs and benches. Hungry people take a seat here before standing at the kitchen."},
		{"kind": "spaces_restroom", "label": "Restroom", "icon": "droplet", "verb": "Design…",
			"pic_model": ToiletBankBuilder.MODEL_ID,
			"detail": "Portable or composting stalls. Match sizes them to the people on site."},
		{"kind": "spaces_shower", "label": "Shower house", "icon": "waves", "verb": "Design…",
			"pic_model": ShowerHouseBuilder.MODEL_ID,
			"detail": "Curtained stalls and a roof tank. Match sizes them to the people on site."},
		{"kind": "spaces_laundry", "label": "Laundry", "icon": "wind", "verb": "Design…",
			"detail": "A washer, a dryer, a line and a folding table. Furniture for now: nothing is billed."},
		{"kind": "spaces_workshop", "label": "Workshop", "icon": "wrench", "verb": "Design…",
			"detail": "A room that owns gantries, printers, shredders and bins. They move with it."},
		{"kind": "spaces_recycling", "label": "Recycling floor", "icon": "refresh-cw", "verb": "Design…",
			"detail": "Bins, shredders and presses in one room. Crushers are graph presets with no 3D model."},
		{"kind": "spaces_power", "label": "Power room", "icon": "zap", "verb": "Design…",
			"detail": "A controller and a battery bank from the labs. Each keeps its own graph node."},
		{"kind": "spaces_server", "label": "Server room", "icon": "server", "verb": "Design…",
			"detail": "Network gear in a cabinet. A lone device counts as outdoors, even in a shed."},
	]

	var structs: Array = [
		{"kind": "starshade_place", "label": "StarShade", "detail": "The folding solar canopy.",
			"model_id": "starshade", "pic_model": "starshade", "verb": "Place"},
		{"kind": "structure", "label": "Grow Bed", "detail": "A raised bed. Also under Graph nodes, Grow Beds.",
			"model_id": GrowBed.MODEL_ID, "pic_model": GrowBed.MODEL_ID, "verb": "Place"},
	]
	var seen: Dictionary = {GrowBed.MODEL_ID: true, "starshade": true,
		ModelCatalog.GENERIC_BOX_ID: true}
	var vehicles: Array = []
	for m in ModelCatalog.listed_models():
		var mid := str(m.get("id", ""))
		if mid.is_empty() or seen.has(mid):
			continue
		seen[mid] = true
		var cat := str(m.get("category", ""))
		if not DesignerRegistry.for_model(mid).is_empty() and PlacedVehicle.profile_for_model(mid).is_empty():
			continue
		if not PlacedVehicle.profile_for_model(mid).is_empty():
			vehicles.append({
				"kind": "structure",
				"label": str(m.get("label", mid)).trim_prefix("Living vehicle: "),
				"detail": "Place it, walk up and Interact to drive (X gets out).",
				"model_id": mid, "pic_model": mid, "icon": "truck", "verb": "Place",
			})
			continue
		var group := "Structures"
		if cat == "nature":
			group = "Nature"
		elif str(m.get("source", "")) == "user" or mid.begins_with("user_"):
			group = "Your models"
		elif cat != "structures" and not cat.is_empty():
			group = cat.capitalize()
		structs.append({
			"kind": "structure",
			"label": str(m.get("label", mid)),
			"group": group,
			"detail": "Place in the world; click it later to move or edit.",
			"model_id": mid, "pic_model": mid, "verb": "Place",
		})
	_entries["Structures"] = structs
	_entries["Vehicles"] = vehicles
	_status.text = ""


func _entry_matches(e: Dictionary, q: String) -> bool:
	if e.has("entry") and LibraryCatalog.matches(e["entry"] as Dictionary, q):
		return true
	for key in ["label", "detail", "model_id", "species", "kind", "group"]:
		if q in str(e.get(key, "")).to_lower():
			return true
	var preset: Variant = e.get("preset", {})
	if preset is Dictionary:
		var p: Dictionary = preset
		if q in str(p.get("type", "")).to_lower():
			return true
		var specs: Dictionary = p.get("specs", {}) as Dictionary
		if q in str(specs.get("name", "")).to_lower():
			return true
	return false


## One section while browsing; every section with a match while searching.
func _show_sections() -> void:
	var q := _search.text.strip_edges().to_lower() if _search != null else ""
	var words := q.split(" ", false)
	var shown := 0
	for sec in SECTIONS:
		var sid := str(sec["id"])
		(_chips[sid] as Button).set_pressed_no_signal(q.is_empty() and sid == _section)
		var want := sid == _section if q.is_empty() else true
		if not _designer_only.is_empty():
			want = sid == "Library"
		if not want:
			if _sections.has(sid):
				((_sections[sid] as Dictionary)["box"] as Control).visible = false
			continue
		_ensure_section(sec)
		var st: Dictionary = _sections[sid]
		var n := 0
		for card in st["cards"]:
			var e: Dictionary = (card as Control).get_meta("entry")
			var ok := true
			if not _designer_only.is_empty():
				ok = str(((e.get("entry", {}) as Dictionary)).get("designer", "")) == _designer_only
			for w in words:
				if not _entry_matches(e, w):
					ok = false
					break
			(card as Control).visible = ok
			if ok:
				n += 1
		for g in st["groups"]:
			var any := false
			for c in ((g as Dictionary)["flow"] as Control).get_children():
				any = any or (c as Control).visible
			((g as Dictionary)["flow"] as Control).visible = any
			if (g as Dictionary)["head"] != null:
				((g as Dictionary)["head"] as Control).visible = any
		(st["box"] as Control).visible = n > 0
		shown += n
	if _empty != null:
		_empty.queue_free()
		_empty = null
	if shown == 0:
		_empty = EmptyState.make("search", I18n.f("Nothing in the library matches “{q}”.", {"q": q}) if not q.is_empty()
			else "Nothing here yet.")
		_body.add_child(_empty)
	if _scroll != null:
		_scroll.scroll_vertical = 0


func _ensure_section(sec: Dictionary) -> void:
	var sid := str(sec["id"])
	if _sections.has(sid):
		return
	var box := VBoxContainer.new()
	box.name = "sec_%s" % sid.to_lower().replace(" ", "_")
	box.add_theme_constant_override("separation", UITheme.SPACE_SM)
	_body.add_child(box)
	box.add_child(SectionHeader.make(sid, str(sec["icon"]), str(sec["note"])))
	var big := bool(sec["big"])
	var groups: Array = []
	var by_group: Dictionary = {}
	var cards: Array = []
	for e in (_entries.get(sid, []) as Array):
		var gname := str((e as Dictionary).get("group", ""))
		if not by_group.has(gname):
			var head: Label = null
			if not gname.is_empty():
				head = Label.new()
				head.text = gname
				head.add_theme_color_override("font_color", C_TEXT_S)
				head.add_theme_font_size_override("font_size", UITheme.FONT_SM)
				box.add_child(head)
			var flow := HFlowContainer.new()
			flow.add_theme_constant_override("h_separation", UITheme.SPACE_SM)
			flow.add_theme_constant_override("v_separation", UITheme.SPACE_SM)
			box.add_child(flow)
			by_group[gname] = flow
			groups.append({"head": head, "flow": flow})
		var card := _make_card(e as Dictionary, big)
		(by_group[gname] as Container).add_child(card)
		cards.append(card)
	_sections[sid] = {"box": box, "cards": cards, "groups": groups}


func _picture(e: Dictionary, size: Vector2, icon_px: int) -> Control:
	var holder := PanelContainer.new()
	holder.custom_minimum_size = size
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(C_BG, 0.55)
	sb.set_corner_radius_all(6)
	holder.add_theme_stylebox_override("panel", sb)
	var ico := TextureRect.new()
	ico.texture = UiIcons.icon(str(e.get("icon", "box")), icon_px, 1.5)
	ico.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	ico.modulate = Color(C_TEXT_S, 0.55)
	ico.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(ico)
	var kind := str(e.get("kind", ""))
	if kind == "lib_entry":
		var le: Dictionary = e["entry"]
		var lkey := LibraryCatalog.thumb_key(le)
		if _thumbs != null and not lkey.is_empty():
			var ltr := TextureRect.new()
			ltr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			ltr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			ltr.mouse_filter = Control.MOUSE_FILTER_IGNORE
			holder.add_child(ltr)
			ltr.draw.connect(func() -> void: ico.visible = ltr.texture == null)
			_thumbs.request(lkey, LibraryCatalog.model_builder(le), ltr)
		return holder
	var mid := str(e.get("pic_model", ""))
	var custom := _THUMBS.has(kind)
	if _thumbs != null and (custom or not mid.is_empty()):
		var tr := TextureRect.new()
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.add_child(tr)
		# The icon stays under the picture until it lands (or if nothing draws).
		tr.draw.connect(func() -> void: ico.visible = tr.texture == null)
		var key := "model:%s" % mid
		var build := func() -> Node3D:
			return ModelCatalog.instantiate(mid)
		if custom:
			# Own cache key, so a designer's picture does not replace the
			# structure card that shares the same model id.
			key = "designer:%s" % kind
			build = func() -> Node3D:
				return _THUMBS.build(kind)
		_thumbs.request(key, build, tr)
	return holder


func _verb_button(text: String, primary: bool, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(b)
	if primary:
		b.add_theme_color_override("font_color", C_PRIMARY)
	b.pressed.connect(cb)
	return b


## A card: picture, name, one line, the verb. Double-click = the verb.
func _make_card(e: Dictionary, big: bool) -> Control:
	var card := PanelContainer.new()
	card.name = "card_%s" % str(e.get("label", "")).to_lower().replace(" ", "_").validate_node_name()
	card.set_meta("entry", e)
	card.add_theme_stylebox_override("panel", UITheme.card_style())
	card.custom_minimum_size.x = CARD_W if big else ROW_W
	card.tooltip_text = str(e.get("detail", ""))
	var title := Label.new()
	title.text = str(e.get("label", "?"))
	title.add_theme_color_override("font_color", C_TEXT)
	title.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var detail := Label.new()
	detail.text = str(e.get("detail", ""))
	detail.add_theme_color_override("font_color", C_TEXT_S)
	detail.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var verbs := HBoxContainer.new()
	verbs.add_theme_constant_override("separation", UITheme.SPACE_XS)
	# A row card (not big) keeps its name: the main verb is short and Place /
	# Edit are icons with their words in the tooltip.
	var verb_text := str(e.get("verb", "Open"))
	if not big and verb_text == "Add to graph":
		verb_text = "Add"
	var main_verb := _verb_button(verb_text, true, func() -> void: _activate(e, false))
	main_verb.name = "verb"
	if verb_text != str(e.get("verb", "Open")):
		main_verb.tooltip_text = "Add it to the graph"
	verbs.add_child(main_verb)
	if str(e.get("kind", "")) == "lib_entry":
		var le2: Dictionary = e["entry"]
		if not (le2.get("preset", {}) as Dictionary).is_empty() and _entry_can_place(e):
			var place_tip := "Place it in the world; its node joins the graph"
			var on_place := func() -> void: _activate(e, true)
			var pb: Button = null
			if big:
				pb = _verb_button("Place", false, on_place)
			else:
				pb = IconButton.make("map-pin", place_tip, on_place)
				pb.flat = false
				UITheme.style_button(pb)
			pb.name = "place"
			pb.tooltip_text = place_tip
			verbs.add_child(pb)
		if not str(le2.get("designer", "")).is_empty():
			var edit_tip := I18n.f("Open it in the designer ({designer})",
				{"designer": str(DesignerRegistry.info(str(le2["designer"])).get("label", ""))})
			var on_edit := func() -> void: _edit_lib_entry(le2)
			var eb: Button = null
			if big:
				eb = _verb_button("Edit…", false, on_edit)
			else:
				eb = IconButton.make("pencil", edit_tip, on_edit)
				eb.flat = false
				UITheme.style_button(eb)
			eb.name = "edit"
			eb.tooltip_text = edit_tip
			verbs.add_child(eb)
	if int(e.get("presets_n", 0)) > 0:
		var np := _verb_button(I18n.f("{n} designs", {"n": str(int(e["presets_n"]))}), false,
			func() -> void: _show_designer_presets(str(e["designer_id"])))
		np.name = "presets"
		np.tooltip_text = "See this designer's designs in the Library"
		verbs.add_child(np)
	if big:
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", UITheme.SPACE_XS)
		card.add_child(col)
		col.add_child(_picture(e, Vector2(CARD_W - 16.0, PIC_H), 44))
		col.add_child(title)
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.custom_minimum_size = Vector2(CARD_W - 16.0, 36)
		detail.max_lines_visible = 2
		detail.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		col.add_child(detail)
		col.add_child(verbs)
	else:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", UITheme.SPACE_SM)
		card.add_child(row)
		row.add_child(_picture(e, Vector2(64, 44), 22))
		var col2 := VBoxContainer.new()
		col2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col2.add_theme_constant_override("separation", 0)
		row.add_child(col2)
		col2.add_child(title)
		detail.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		col2.add_child(detail)
		verbs.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(verbs)
	card.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).double_click \
				and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			_activate(e, false))
	return card


## Harness / tour: the card of an entry by its label ("" when not built).
func card_for(label: String) -> Control:
	for sid in _sections:
		for card in (_sections[sid] as Dictionary)["cards"]:
			if str(((card as Control).get_meta("entry") as Dictionary).get("label", "")) == label:
				return card as Control
	return null


func section_shown() -> String:
	return _section


func card_count(section_id: String) -> int:
	return ((_sections.get(section_id, {}) as Dictionary).get("cards", []) as Array).size()


func _entry_can_place(e: Dictionary) -> bool:
	var kind := str(e.get("kind", ""))
	if kind in ["structure", "starshade_place"]:
		return true
	if kind == "lib_entry":
		return not _preset_is_component((e["entry"] as Dictionary).get("preset", {}) as Dictionary)
	return false


## True for a compound/super-node preset (spawns a subgraph, not a single prop).
func _preset_is_component(preset: Dictionary) -> bool:
	if str(preset.get("type", "")) == "compound":
		return true
	return preset.has("component_tree") or preset.has("definition_id") \
			or preset.has("def_id")


func _activate(e: Dictionary, force_place: bool) -> void:
	var kind := str(e.get("kind", ""))
	match kind:
		"building_library":
			_open_building(-1)
		"building_key":
			var bidx := -1
			if _loader != null and _loader.has_method("get_building_focus_idx"):
				bidx = int(_loader.call("get_building_focus_idx"))
			_open_building(bidx if bidx >= 0 else -1)
		"lib_entry":
			var le3: Dictionary = e["entry"]
			var why := ""
			if force_place or (le3.get("preset", {}) as Dictionary).is_empty():
				why = LibraryActions.place(get_tree(), le3)
			else:
				why = LibraryActions.add_to_graph(get_tree(), le3)
			if why.is_empty():
				close()
			else:
				_status.text = why
		"blueprint":
			var bp_tree: SceneTree = get_tree()
			var bp_host: Node = bp_tree.current_scene if bp_tree.current_scene != null else bp_tree.root
			close()
			BlueprintPicker.open(bp_host, str(e.get("preset_id", "")))
		"veg_paint":
			_open_veg_paint()
		"veg_tune", "veg_species":
			_open_veg_tune(str(e.get("species", "")))
		"building_designer":
			if _loader != null and _loader.has_method("begin_building_placement"):
				close()
				HomeDesignerModal.open_for(get_tree(), {"target": {"kind": "new"}, "loader": _loader})
			else:
				_status.text = "The house designer needs a location map (TerrainLoader)."
		"pallet_rack":
			if _loader != null and _loader.has_method("open_pallet_rack_builder"):
				_loader.call("open_pallet_rack_builder")
				close()
			else:
				_status.text = "Pallet rack builder needs a location map (TerrainLoader)."
		"greenhouse":
			var ghm: GDScript = load("res://scenes/ui/greenhouselab_modal.gd")
			var gtree: SceneTree = get_tree()
			close()
			ghm.call("open", gtree)
		"earthship":
			var esm: GDScript = load("res://scenes/ui/earthshiplab_modal.gd")
			var etree: SceneTree = get_tree()
			close()
			esm.call("open", etree)
		"shower_house":
			var sh_tree: SceneTree = get_tree()
			close()
			load("res://scenes/ui/spaces_modal.gd").call("open", sh_tree, {"type": "shower"})
		"spaces_kitchen", "spaces_dining", "spaces_laundry", "spaces_restroom", "spaces_shower", \
		"spaces_workshop", "spaces_recycling", "spaces_power", "spaces_server":
			var sp_tree: SceneTree = get_tree()
			var room := str(e.get("kind", "")).trim_prefix("spaces_")
			close()
			load("res://scenes/ui/spaces_modal.gd").call("open", sp_tree, {"type": room})
		"intermodal":
			var ims: GDScript = load("res://scenes/ui/intermodal_unit_modal.gd")
			if ims != null:
				var tree: SceneTree = get_tree()
				close()
				ims.call("open", tree)
			else:
				_status.text = "Intermodal unit designer is missing."
		"flatpack":
			if _loader != null and _loader.has_method("open_flatpack_designer"):
				_loader.call("open_flatpack_designer")
				close()
			else:
				_status.text = "The furniture designer needs a location map (TerrainLoader)."
		"domelab":
			if _loader != null and _loader.has_method("open_domelab"):
				_loader.call("open_domelab")
				close()
			else:
				_status.text = "The dome designer needs a location map (TerrainLoader)."
		"vehiclelab":
			if _loader != null and _loader.has_method("open_vehiclelab"):
				_loader.call("open_vehiclelab")
				close()
			else:
				_status.text = "The vehicle designer needs a location map (TerrainLoader)."
		"pvlab":
			if _loader != null and _loader.has_method("open_pvlab"):
				_loader.call("open_pvlab")
				close()
			else:
				_status.text = "The Solar designer needs a location map (TerrainLoader)."
		"windlab":
			# Hosted by Main, so it opens on every map (no location needed).
			var main_wl := get_tree().current_scene if get_tree() != null else null
			if main_wl != null and main_wl.has_method("open_windlab"):
				close()
				main_wl.call("open_windlab", {})
			else:
				_status.text = "The wind turbine designer needs a world."
		"tclab":
			# Hosted by Main, so it opens on every map (no location needed).
			var main_tc := get_tree().current_scene if get_tree() != null else null
			if main_tc != null and main_tc.has_method("open_tclab"):
				close()
				main_tc.call("open_tclab", {})
			else:
				_status.text = "The tri-clamp designer needs a world."
		"esplab":
			# Hosted by Main, so it opens on every map (no location needed).
			var main_esp := get_tree().current_scene if get_tree() != null else null
			if main_esp != null and main_esp.has_method("open_esplab"):
				close()
				main_esp.call("open_esplab", {})
			else:
				_status.text = "The ESP board designer needs a world."
		"netlab":
			var main_nl := get_tree().current_scene if get_tree() != null else null
			if main_nl != null and main_nl.has_method("open_netlab"):
				close()
				main_nl.call("open_netlab", {})
			else:
				_status.text = "The Network Designer needs a world."
		"vinelab":
			var tree_vl := get_tree()
			close()
			DesignerRegistry.open("vinelab", tree_vl, {})
		"displaylab":
			var main_dl := get_tree().current_scene if get_tree() != null else null
			if main_dl != null and main_dl.has_method("open_displaylab"):
				close()
				main_dl.call("open_displaylab", {})
			else:
				_status.text = "The Display Lab needs a world."
		"batterylab":
			var main_bl := get_tree().current_scene if get_tree() != null else null
			if main_bl != null and main_bl.has_method("open_batterylab"):
				close()
				main_bl.call("open_batterylab", {})
			else:
				_status.text = "The Battery Lab needs a world."
		"ctrllab":
			var main_cl := get_tree().current_scene if get_tree() != null else null
			if main_cl != null and main_cl.has_method("open_ctrllab"):
				close()
				main_cl.call("open_ctrllab", {})
			else:
				_status.text = "The Controller Lab needs a world."
		"materials":
			var main_ml := get_tree().current_scene if get_tree() != null else null
			if main_ml != null and main_ml.has_method("open_material_library"):
				close()
				main_ml.call("open_material_library", {})
			else:
				_status.text = "Parametric materials studio needs a world."
		"farmbotlab":
			# Hosted by Main, so it opens on every map.
			var main_fb := get_tree().current_scene if get_tree() != null else null
			if main_fb != null and main_fb.has_method("open_farmbotlab"):
				close()
				main_fb.call("open_farmbotlab", {})
			else:
				_status.text = "GrowBots needs a world."
		"csplab":
			# Hosted by Main, so it opens on every map (no location needed).
			var main_cs := get_tree().current_scene if get_tree() != null else null
			if main_cs != null and main_cs.has_method("open_csplab"):
				close()
				main_cs.call("open_csplab", {})
			else:
				_status.text = "The solar concentrator designer needs a world."
		"peltonlab":
			# Hosted by Main, so it opens on every map (no location needed).
			var main_pl := get_tree().current_scene if get_tree() != null else null
			if main_pl != null and main_pl.has_method("open_peltonlab"):
				close()
				main_pl.call("open_peltonlab", {})
			else:
				_status.text = "The Pelton wheel designer needs a world."
		"toroidlab":
			if _loader != null and _loader.has_method("open_toroidlab"):
				_loader.call("open_toroidlab")
				close()
			else:
				_status.text = "The toroid designer needs a location map (TerrainLoader)."
		"gantrylab":
			if _loader != null and _loader.has_method("open_gantrylab"):
				_loader.call("open_gantrylab")
				close()
			else:
				_status.text = "The gantry designer needs a location map (TerrainLoader)."
		"linkage_lab":
			var main_node := get_tree().current_scene if get_tree() != null else null
			if main_node != null and main_node.has_method("open_linkage_lab"):
				main_node.call("open_linkage_lab")
				close()
			else:
				_status.text = "Linkage Lab unavailable on this scene."
		"mud_building":
			var sgv := get_tree().root.find_child("SystemGraphView", true, false) if get_tree() != null else null
			if sgv != null and sgv.has_method("open_mud_building_designer"):
				sgv.call("open_mud_building_designer", "")
				close()
			else:
				_status.text = "Mud Building Designer unavailable on this scene."
		"starshade_place", "structure":
			_place_structure(str(e.get("model_id", "")))
		_:
			_status.text = "Unknown entry"


func _edit_lib_entry(le: Dictionary) -> void:
	var tree := get_tree()
	close()
	var why := LibraryActions.edit(tree, le)
	if not why.is_empty():
		open("Library")
		_status.text = why


## The Library page showing one designer's designs.
func _show_designer_presets(designer_id: String) -> void:
	_section = "Library"
	if _search != null:
		_search.set_block_signals(true)
		_search.text = ""
		_search.set_block_signals(false)
	_set_designer_only(designer_id)
	_show_sections()


## Open on one designer's designs (a designer's "Find in library").
func show_designer(designer_id: String) -> void:
	_show_designer_presets(designer_id)


func designer_only() -> String:
	return _designer_only


func _set_designer_only(designer_id: String) -> void:
	_designer_only = designer_id
	if _status == null:
		return
	if designer_id.is_empty():
		if _status.has_meta("designer_note"):
			_status.text = ""
			_status.remove_meta("designer_note")
		return
	_status.set_meta("designer_note", true)
	_status.text = I18n.f("Showing the {designer} designs · type or pick a section to see everything",
		{"designer": str(DesignerRegistry.info(designer_id).get("label", designer_id))})


func _open_building(building_idx: int) -> void:
	if _loader != null and _loader.has_method("open_building_builder"):
		_loader.call("open_building_builder", building_idx)
		close()
		return
	_status.text = "Building tools need a location map with OSM buildings."


func _open_veg_paint() -> void:
	if _loader != null:
		var vui = _loader.get("_vegetation_edit_ui")
		if vui != null and vui.has_method("toggle_mode"):
			if not bool(vui.visible):
				vui.toggle_mode()
			close()
			return
	_status.text = "Vegetation paint needs a location map (press V when TerrainLoader is present)."


func _open_veg_tune(species_hint: String) -> void:
	if _loader != null and _loader.has_method("open_vegetation_preview_editor"):
		# Pass the species through so the modal opens ON that species — every
		# "Species: X" row used to open on whatever was last selected.
		_loader.call("open_vegetation_preview_editor", -1, species_hint)
		if not species_hint.is_empty():
			_status.text = I18n.f("Opened Tune look ({species_hint})", {"species_hint": species_hint})
		close()
		return
	_status.text = "Tune look needs a location map."


func _place_structure(model_id: String) -> void:
	if model_id.is_empty():
		_status.text = "Missing model id"
		return
	if _loader != null and _loader.has_method("begin_structure_placement"):
		if bool(_loader.call("begin_structure_placement", model_id)):
			close()
			return
	# Fallback without TerrainLoader UI: start ghost placement via service.
	var main := get_tree().current_scene if get_tree() != null else null
	if main == null:
		_status.text = "No scene to place into"
		return
	var r: Dictionary = PlacedPropService.begin_placement(main, model_id)
	if not bool(r.get("ok", false)):
		_status.text = I18n.f("Could not start placement: {error}", {"error": str(r.get("error", "?"))})
		return
	var ppui := main.get_node_or_null("UILayer/PlacedPropsUI")
	if ppui != null and ppui.has_method("notify_bundle_imported"):
		ppui.call("notify_bundle_imported", r)
	elif _loader != null and _loader.has_method("notify_external_placement_started"):
		_loader.call("notify_external_placement_started", r)
	close()
