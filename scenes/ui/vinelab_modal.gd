extends CanvasLayer

## Vining crops designer: a crop on a trellis (or climbing a placed thing).
## Pick the crop and how it is grown, size the structure, scrub through the
## season and see what it yields. Place it, or Apply to the placed one.
##
## Open: `VineLabModal.open(tree, {spec, prop_id, host_prop_id})` (Library →
## Designers → Vining crops; prop editor "Edit in Vining crops…" on a placed
## trellis; prop editor "Plant a vine on it…" on any other placed thing, which
## passes `host_prop_id` and grows the vine up that thing's face).

signal closed

const MODAL_NAME := "vinelab"
const WANT := Vector2(1440, 880)
const HOST_GAP_M := 0.04          # the vine's face stands this far off the host's
const HOST_MAX_OVER_M := 2.0      # how far back over a host's top it grows

var _shell: DesignerShell = null
var _studio: StudioViewport = null
var _list: DesignGallery = null
var _col: DesignerColumn = null
var _rows: Dictionary = {}
var _status: Label = null
var _place_btn: Button = null
var _apply_btn: Button = null
var _season: HSlider = null
var _season_lbl: Label = null
var _presets: Array = []
var _spec: Dictionary = {}
var _prop_id := ""
var _host_id := ""
var _host: Dictionary = {}       # {yaw, pos, length, height, depth} of the face chosen
var _season_f := 0.78
var _syncing := false
var _open := false
var _trellis: VineTrellis = null


static func open(tree: SceneTree, opts: Dictionary = {}) -> Node:
	var m: Node = load("res://scenes/ui/vinelab_modal.gd").new()
	m.name = "VineLabModal"
	tree.root.add_child(m)
	m.call("open_modal", opts)
	m.connect("closed", Callable(m, "queue_free"))
	return m


func _ready() -> void:
	layer = UITheme.LAYER_MODAL + 1
	_build_ui()


func open_modal(opts: Dictionary = {}) -> void:
	if _open:
		return
	_open = true
	visible = true
	HudLayout.claim_modal(MODAL_NAME)
	_shell.open()
	_prop_id = str(opts.get("prop_id", ""))
	_host_id = str(opts.get("host_prop_id", ""))
	_refresh_list()
	var main := _main()
	var s: Variant = opts.get("spec", null)
	if (not (s is Dictionary) or (s as Dictionary).is_empty()) and not _prop_id.is_empty():
		s = PlacedPropService.get_prop_record(main, _prop_id).get("trellis_spec", {})
	var start: Dictionary = (s as Dictionary).duplicate(true) if s is Dictionary and not (s as Dictionary).is_empty() \
		else {"crop": "bottle_gourd", "form": "tunnel"}
	if not _host_id.is_empty():
		_host = host_face(main, _host_id)
		if _host.is_empty():
			_host_id = ""
		else:
			start["form"] = "climb"
			if str(start.get("crop", "")) == "" or not "climb" in (VineCrops.info(str(start.get("crop", ""))).get("forms", []) as Array):
				start["crop"] = "grape"
			start["length_m"] = _host["length"]
			start["height_m"] = _host["height"]
			start["width_m"] = minf(float(_host["depth"]), HOST_MAX_OVER_M)
	_load_spec(start)
	_apply_btn.visible = not _prop_id.is_empty()
	if not _host_id.is_empty():
		_place_btn.text = "Plant it"
		_shell.set_subtitle(I18n.f("Climbing {host}", {"host": str(_host.get("name", "the structure"))}))
	elif not _prop_id.is_empty():
		_place_btn.text = "Place a copy"
	else:
		_place_btn.text = "Place in world"


func close() -> void:
	if not _open:
		return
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
	return TrellisForms.resolve(_spec)


func trellis() -> VineTrellis:
	return _trellis


func host_info() -> Dictionary:
	return _host.duplicate()


func season() -> float:
	return _season_f


# ---------------------------------------------------------------------------
# UI
# ---------------------------------------------------------------------------

func _build_ui() -> void:
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	_shell = DesignerShell.create("Vining crops", "sprout", {
		"name_id": MODAL_NAME, "want": WANT,
		"left_label": "Designs", "left_w": 260.0, "right_w": 390.0})
	root.add_child(_shell)
	_shell.closed.connect(_on_shell_closed)

	var lbox := VBoxContainer.new()
	lbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lbox.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_shell.left.add_child(lbox)
	lbox.add_child(SectionHeader.make("Vining crops", "", "Gourd tunnels, hop yards, vineyards, bean teepees"))
	_list = DesignGallery.make("vinelab")
	_list.name = "design_list"
	_list.set_thumbnailer(_thumb_for)
	_list.item_selected.connect(_on_list_selected)
	lbox.add_child(_list)

	_studio = StudioViewport.create({"ground": true, "person": true, "ssao": true})
	_studio.set_home(0.6, 0.28)
	_studio.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_shell.centre.add_child(_studio)

	# The season under the picture.
	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", UITheme.SPACE_SM)
	var sl := Label.new()
	sl.text = "Season"
	sl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	srow.add_child(sl)
	_season = HSlider.new()
	_season.name = "season"
	_season.min_value = 0.0
	_season.max_value = 1.0
	_season.step = 0.01
	_season.value = _season_f
	_season.custom_minimum_size = Vector2(260, 0)
	_season.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_season.tooltip_text = "Move through the crop's season: planted, flowering, fruit setting and ripening, the leaves turning"
	_season.value_changed.connect(_on_season)
	srow.add_child(_season)
	_season_lbl = Label.new()
	_season_lbl.custom_minimum_size = Vector2(150, 0)
	_season_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_season_lbl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	srow.add_child(_season_lbl)
	srow.add_child(IconButton.make("maximize-2", "Frame it", _frame))
	srow.custom_minimum_size = Vector2(0, 34)
	_shell.centre.add_child(srow)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_shell.right.add_child(box)
	box.add_child(SectionHeader.make("Crop", ""))
	var crops: Array = []
	for id in VineCrops.ids():
		crops.append([str(id), VineCrops.label(str(id))])
	_rows["crop"] = FormRow.option("Crop", crops, func(v: Variant) -> void: _set_field("crop", str(v)),
		"Twiners wind round a string (hops anticlockwise from above, beans), tendril climbers hold on (grapes, gourds, peas), squash and pumpkins sprawl", "crop")
	box.add_child(_rows["crop"])
	_rows["form"] = FormRow.option("Grown on", [], func(v: Variant) -> void: _set_field("form", str(v)),
		"Only the ways this crop is really grown", "form")
	box.add_child(_rows["form"])
	box.add_child(SectionHeader.make("Structure", ""))
	_rows["length_m"] = FormRow.spin("Length", 0.6, 30.0, 0.1, "m",
		func(v: float) -> void: _set_field("length_m", v), "Along the row", "length")
	box.add_child(_rows["length_m"])
	_rows["width_m"] = FormRow.spin("Width", 0.0, 8.0, 0.1, "m",
		func(v: float) -> void: _set_field("width_m", v), "Across (a tunnel's span, a pergola's depth; on a structure, how far back over its top)", "width")
	box.add_child(_rows["width_m"])
	_rows["height_m"] = FormRow.spin("Height", 0.0, 8.0, 0.1, "m",
		func(v: float) -> void: _set_field("height_m", v), "", "height")
	box.add_child(_rows["height_m"])
	_rows["spacing_m"] = FormRow.spin("Plant spacing", 0.0, 6.0, 0.05, "m",
		func(v: float) -> void: _set_field("spacing_m", v), "0 = the crop's usual spacing", "spacing")
	box.add_child(_rows["spacing_m"])
	_rows["seed"] = FormRow.spin("Variation", 0, 99, 1, "",
		func(v: float) -> void: _set_field("seed", int(v)), "Another arrangement of the same planting", "seed")
	box.add_child(_rows["seed"])

	_status = Label.new()
	_status.name = "status"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_status.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	box.add_child(_status)
	_col = DesignerColumn.setup(box, "vinelab", {"open": ["Crop", "Structure"], "finder": false, "tile_cols": 3})

	var sb := _shell.add_button("Save design", DesignerShell.SECONDARY, _on_save,
		"Keep this crop and structure in your library")
	sb.name = "save_design"
	_place_btn = _shell.add_button("Place in world", DesignerShell.PRIMARY, _on_place,
		"Put it on the site where you aim, with its plant node on the graph")
	_place_btn.name = "place_world"
	_apply_btn = _shell.add_button("Apply", DesignerShell.PRIMARY, _on_apply,
		"Rebuild the placed trellis and update its plant node")
	_apply_btn.name = "apply_placed"
	_shell.add_button("Close", DesignerShell.SECONDARY, close)
	_shell.set_hint("Pick a crop and what it grows on · size the structure · drag the season to see it grow, flower and fruit")


func _refresh_list() -> void:
	_list.clear()
	_presets.clear()
	_list.add_caption("Built-in")
	for e in DesignerRegistry.builtins("vinelab"):
		_add_entry(e as Dictionary)
	var yours := DesignerRegistry.library("vinelab")
	if not yours.is_empty():
		_list.add_caption("Yours")
		for e in yours:
			_add_entry(e as Dictionary)


func _add_entry(e: Dictionary) -> void:
	var s: Dictionary = e.get("spec", {}) as Dictionary
	_list.add_item(str(e.get("label", "")))
	var i := _list.item_count - 1
	var r := TrellisForms.resolve(s)
	_list.set_item_subtitle(i, I18n.f("{n} vines · {kg} kg a season", {"n": "%d" % VineGrower.vine_count(r),
		"kg": "%.0f" % VineGrower.season_yield_kg(r)}))
	_list.set_item_tooltip(i, str(e.get("blurb", "")))
	_presets.append(e)


func _thumb_for(i: int) -> Dictionary:
	if i < 0 or i >= _presets.size() or _presets[i] == null:
		return {}
	var spec: Dictionary = ((_presets[i] as Dictionary).get("spec", {}) as Dictionary).duplicate(true)
	return {"key": "v1_" + JSON.stringify(spec), "build": func() -> Node3D:
		var t := VineTrellis.build_node(spec, "Thumb")
		t.set_fixed_f(0.8)
		return t}


func _on_list_selected(idx: int) -> void:
	if idx < 0 or idx >= _presets.size() or _presets[idx] == null:
		return
	var spec: Dictionary = ((_presets[idx] as Dictionary).get("spec", {}) as Dictionary).duplicate(true)
	if not _host_id.is_empty():
		# On a structure the face stays the host's; only the crop changes.
		var keep := _spec.duplicate(true)
		keep["crop"] = str(spec.get("crop", keep.get("crop", "")))
		spec = keep
	_load_spec(spec)


## The designs list's row for a design id, the folded column brought out
## first (checks click it). Null when there is none.
func design_button(id: String) -> Button:
	for i in _presets.size():
		if _presets[i] != null and str((_presets[i] as Dictionary).get("id", "")) == id:
			if _shell.is_folded() and not _shell.left_popup_shown():
				_shell.show_left_popup()
			return _list.row_button(i)
	return null


## Pick a design by its id ("<crop>_<form>" for the built-ins).
func select_design(id: String) -> bool:
	for i in _presets.size():
		if _presets[i] != null and str((_presets[i] as Dictionary).get("id", "")) == id:
			_on_list_selected(i)
			return true
	return false


func _load_spec(spec: Dictionary) -> void:
	_spec = TrellisForms.resolve(spec)
	if not spec.has("spacing_m") or float(spec.get("spacing_m", 0.0)) <= 0.0:
		_spec["spacing_m"] = 0.0
	_sync_rows()
	_rebuild_preview(true)


## Set one field the way a row does (checks use it too).
func set_field(key: String, val: Variant) -> void:
	_set_field(key, val)


func _set_field(key: String, val: Variant) -> void:
	if _syncing:
		return
	var crop_before := str(_spec.get("crop", ""))
	var form_before := str(_spec.get("form", ""))
	_spec[key] = val
	if key == "crop" and str(val) != crop_before:
		var forms: Array = VineCrops.info(str(val))["forms"]
		if not _host_id.is_empty():
			_spec["form"] = "climb"
		elif not form_before in forms:
			_spec["form"] = str(VineCrops.info(str(val))["default_form"])
	if key == "form" and str(val) != form_before:
		# A new structure starts at its usual size.
		var d: Dictionary = TrellisForms.DEFAULTS.get(str(val), {})
		for k in d:
			_spec[k] = d[k]
	var spacing := float(_spec.get("spacing_m", 0.0))
	_spec = TrellisForms.resolve(_spec)
	if spacing <= 0.0:
		_spec["spacing_m"] = 0.0
	_sync_rows()
	_rebuild_preview(key == "form" or key == "crop")


func _forms_for(crop: String) -> Array:
	var out: Array = []
	for f in (VineCrops.info(crop)["forms"] as Array):
		if str(f) == "climb" and _host_id.is_empty() and str(_spec.get("form", "")) != "climb":
			continue
		if str(f) != "climb" and not _host_id.is_empty():
			continue
		out.append([str(f), str(TrellisForms.LABELS.get(str(f), str(f)))])
	return out


func _sync_rows() -> void:
	_syncing = true
	var s := current_spec()
	FormRow.select_meta((_rows["crop"] as FormRow).control as OptionButton, str(s["crop"]))
	var fo := (_rows["form"] as FormRow).control as OptionButton
	fo.clear()
	var forms := _forms_for(str(s["crop"]))
	for i in forms.size():
		fo.add_item(str((forms[i] as Array)[1]), i)
		fo.set_item_metadata(i, (forms[i] as Array)[0])
	FormRow.select_meta(fo, str(s["form"]))
	fo.disabled = forms.size() < 2
	(_rows["length_m"] as FormRow).set_value(float(s["length_m"]))
	(_rows["width_m"] as FormRow).set_value(float(s["width_m"]))
	(_rows["height_m"] as FormRow).set_value(float(s["height_m"]))
	(_rows["spacing_m"] as FormRow).set_value(float(_spec.get("spacing_m", 0.0)))
	(_rows["seed"] as FormRow).set_value(float(s.get("seed", 0)))
	var ground := str(s["form"]) == "ground"
	(_rows["height_m"] as FormRow).visible = not ground
	(_rows["width_m"] as FormRow).visible = str(s["form"]) in ["tunnel", "a_frame", "pergola", "teepee", "ground", "climb"]
	_syncing = false


func _rebuild_preview(reframe: bool) -> void:
	var s := current_spec()
	if float(_spec.get("spacing_m", 0.0)) <= 0.0:
		s.erase("spacing_m")
	var holder := Node3D.new()
	holder.name = "VinePreview"
	_trellis = VineTrellis.build_node(s, "Trellis")
	holder.add_child(_trellis)
	_trellis.set_fixed_f(_season_f)
	if str(s["form"]) == "climb":
		# The structure it climbs: the host's own size when there is one.
		var depth := maxf(float(s["width_m"]), float(_host.get("depth", 1.8)))
		var wall := MeshInstance3D.new()
		wall.name = "HostStandIn"
		var bm := BoxMesh.new()
		bm.size = Vector3(float(s["length_m"]) + 0.4, maxf(float(s["height_m"]), 0.3), depth)
		wall.mesh = bm
		var sm := StandardMaterial3D.new()
		sm.albedo_color = Color(0.55, 0.51, 0.45)
		wall.material_override = sm
		wall.position = Vector3(0.0, 0.5 * float(s["height_m"]), -0.5 * depth - HOST_GAP_M)
		holder.add_child(wall)
	_studio.show_node(holder)
	if reframe:
		_frame()
	_refresh_summary()


func _on_season(v: float) -> void:
	_season_f = v
	if _trellis != null and is_instance_valid(_trellis):
		_trellis.set_fixed_f(v)
	_refresh_season_label()


func set_season(f: float) -> void:
	_season.value = clampf(f, 0.0, 1.0)


func _refresh_season_label() -> void:
	var crop := str(_spec.get("crop", ""))
	var w := VineCrops.harvest_window(crop)
	var words := "planted"
	if _season_f >= w.y:
		words = "picked, leaves turning"
	elif _season_f >= w.x:
		words = "picking"
	elif _season_f >= float(VineCrops.info(crop).get("flower_at", 0.4)):
		words = "flowering, fruit setting"
	elif _season_f > 0.05:
		words = "growing"
	var days := VineCrops.season_hours(crop) / 24.0 * _season_f
	_season_lbl.text = I18n.f("day {d} · {w}", {"d": "%d" % roundi(days), "w": I18n.t(words)})


func _frame() -> void:
	var s := current_spec()
	var fp := TrellisForms.footprint(s)
	var h := maxf(float(s["height_m"]), 0.6) + 0.3
	_studio.reset_orbit()
	var bb := AABB(Vector3(-fp.x * 0.5, 0.0, -fp.y * 0.5), Vector3(fp.x, h, fp.y))
	if str(s["form"]) == "climb":
		# The face and a little of what it is on, seen from in front.
		var w := maxf(float(s["length_m"]), 2.0) + 0.6
		bb = AABB(Vector3(-0.5 * w, 0.0, -1.2), Vector3(w, h, 2.4))
	_studio.frame_aabb(bb, 0.42, 1.35)
	_studio.place_person(bb.size.x * 0.5 + 1.0)


func _refresh_summary() -> void:
	var s := current_spec()
	var crop := str(s["crop"])
	var n := VineGrower.vine_count(s)
	var kg := VineGrower.season_yield_kg(s)
	var w := VineCrops.harvest_window(crop)
	var days := VineCrops.season_hours(crop) / 24.0
	var fp := TrellisForms.footprint(s)
	var st: Dictionary = _trellis.stats() if _trellis != null else {}
	_shell.set_subtitle(I18n.f("{crop} · {form} · {l} m", {"crop": VineCrops.label(crop),
		"form": str(TrellisForms.LABELS.get(str(s["form"]), "")).to_lower(), "l": "%.1f" % float(s["length_m"])}))
	if _col != null:
		_col.set_tiles([
			{"caption": "Vines", "value": str(n), "tip": "Plants on the structure"},
			{"caption": "Harvest", "value": "%.0f kg" % kg, "tip": "A season, estimated (VineCrops yields; hops dried)"},
			{"caption": "Picking", "value": "day %d–%d" % [roundi(w.x * days), roundi(w.y * days)],
				"tip": ("from bud break" if VineCrops.is_perennial(crop) else "after planting")},
			{"caption": "Footprint", "value": "%.1f × %.1f m" % [fp.x, fp.y], "tip": "The bed it takes"},
			{"caption": "Leaves", "value": UiText.thousands(int(st.get("leaves", 0))), "tip": "Drawn up close"},
			{"caption": "Triangles", "value": UiText.thousands(int(st.get("tris", 0))), "tip": "Up close; a lighter copy beyond %d m" % roundi(VineTrellis.NEAR_M)},
		])
	_refresh_season_label()


# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------

func _on_save() -> void:
	var s := current_spec()
	var name := "%s on a %s" % [VineCrops.label(str(s["crop"])), str(TrellisForms.LABELS.get(str(s["form"]), "")).to_lower()]
	var id := "my_%s_%s_%d" % [str(s["crop"]), str(s["form"]), roundi(float(s["length_m"]) * 10.0)]
	VineTrellis.save_to_library(id, name, s)
	DesignerRegistry.clear_cache()
	_refresh_list()
	_status.text = I18n.f("Saved as {name}.", {"name": name})


func _preset() -> Dictionary:
	var s := current_spec()
	if float(_spec.get("spacing_m", 0.0)) <= 0.0:
		s.erase("spacing_m")
	return VineTrellis.graph_preset(s)


func _on_place() -> void:
	var main := _main()
	var sgv := ServiceLocator.graph()
	if sgv == null or not sgv.has_method("_on_lib_place_model_requested"):
		_status.text = "Could not place: this needs a world with its graph."
		return
	var preset := _preset()
	if not _host_id.is_empty():
		var pid := plant_on_host(main, _host_id, current_spec())
		if pid.is_empty():
			_status.text = "Could not plant it there."
			return
		close()
		return
	sgv.call("_on_lib_place_model_requested", preset)
	close()


## Plant a vine trellis up the face of a placed thing: placed at the face,
## turned to face out, a plant node on the graph, mounted on the host so it
## moves (and is removed) with it. Returns the new prop id, "" on failure.
static func plant_on_host(main: Node, host_id: String, spec: Dictionary) -> String:
	var face := host_face(main, host_id)
	var sgv := ServiceLocator.graph()
	if face.is_empty() or sgv == null:
		return ""
	var s := spec.duplicate(true)
	s["form"] = "climb"
	var preset := VineTrellis.graph_preset(s)
	var pos: Vector3 = face["pos"]
	var pid := str(sgv.call("_on_lib_place_model_requested", preset, "", pos, false, float(face["yaw"])))
	if pid.is_empty():
		return ""
	PlacedPropHosts.attach(main, pid, host_id, true)
	return pid


## The face of a placed thing a vine would climb: the one nearest the camera,
## in the thing's own frame. {pos (world, at its foot), yaw (deg, the vine's
## +Z out of the face), length, height, depth, name}, or {} when it has no
## model to measure.
static func host_face(main: Node, host_id: String) -> Dictionary:
	var prop := PlacedPropRuntime.find_by_prop_id(main, host_id)
	if prop == null:
		return {}
	var model := prop.get_node_or_null("ModelRoot") as Node3D
	if model == null:
		return {}
	var inv := model.global_transform.affine_inverse()
	var bb := AABB()
	var any := false
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var b := (inv * mi.global_transform) * mi.get_aabb()
		if any:
			bb = bb.merge(b)
		else:
			bb = b
			any = true
	if not any or bb.size.x < 0.2 or bb.size.z < 0.2:
		return {}
	# Faces: +Z, +X, -Z, -X (normal, along the face, the box's depth behind it).
	var c := bb.get_center()
	var faces := [
		{"n": Vector3(0, 0, 1), "p": Vector3(c.x, bb.position.y, bb.end.z), "len": bb.size.x, "dep": bb.size.z},
		{"n": Vector3(1, 0, 0), "p": Vector3(bb.end.x, bb.position.y, c.z), "len": bb.size.z, "dep": bb.size.x},
		{"n": Vector3(0, 0, -1), "p": Vector3(c.x, bb.position.y, bb.position.z), "len": bb.size.x, "dep": bb.size.z},
		{"n": Vector3(-1, 0, 0), "p": Vector3(bb.position.x, bb.position.y, c.z), "len": bb.size.z, "dep": bb.size.x},
	]
	var cam := main.get_viewport().get_camera_3d() if main != null and main.get_viewport() != null else null
	var cam_l := inv * (cam.global_position if cam != null else model.global_transform * (c + Vector3(0, 0, 10)))
	var best: Dictionary = faces[0]
	var best_d := -INF
	for f in faces:
		var d := (cam_l - c).dot(f["n"] as Vector3)
		if d > best_d:
			best_d = d
			best = f
	var basis := model.global_transform.basis
	var n_w := (basis * (best["n"] as Vector3)).normalized()
	var p_w: Vector3 = model.global_transform * ((best["p"] as Vector3) + (best["n"] as Vector3) * HOST_GAP_M)
	var ground := TerrainSurfaceQuery.ground_height_at(main, p_w.x, p_w.z)
	var top_w: float = (model.global_transform * Vector3(c.x, bb.end.y, c.z)).y
	var h := clampf(top_w - ground, 0.5, 8.0)
	var scl := basis.get_scale()
	var rec := PlacedPropService.get_prop_record(main, host_id)
	var nm := str(rec.get("label", rec.get("name", "")))
	if nm.is_empty():
		nm = str(ModelCatalog.find(str(rec.get("model_id", ""))).get("label", "the structure"))
	return {"pos": Vector3(p_w.x, ground, p_w.z), "yaw": rad_to_deg(atan2(n_w.x, n_w.z)),
		"length": clampf(float(best["len"]) * absf(scl.x if absf((best["n"] as Vector3).z) > 0.5 else scl.z), 0.6, 30.0),
		"height": h, "depth": float(best["dep"]) * absf(scl.z if absf((best["n"] as Vector3).z) > 0.5 else scl.x),
		"name": nm}


func _on_apply() -> void:
	if _prop_id.is_empty():
		return
	var main := _main()
	var rec := PlacedPropService.get_prop_record(main, _prop_id)
	var old: Dictionary = (rec.get("trellis_spec", {}) as Dictionary)
	var s := current_spec()
	if float(_spec.get("spacing_m", 0.0)) <= 0.0:
		s.erase("spacing_m")
	# The same crop keeps its planting hour; a new crop is planted now.
	if str(old.get("crop", "")) == str(s["crop"]) and old.has("plant_abs_h"):
		s["plant_abs_h"] = old["plant_abs_h"]
	elif main != null and main.has_method("get_absolute_hours"):
		s["plant_abs_h"] = float(main.call("get_absolute_hours"))
	PlacedPropService.update_prop_record(main, _prop_id, {"trellis_spec": s}, true)
	apply_to_node(str(rec.get("graph_item_id", "")), s)
	_status.text = "Applied to the placed trellis."


## Bring a placed trellis's plant node in step with its spec (crop, bed area,
## the season's harvest). One update = one undo step.
static func apply_to_node(gid: String, s: Dictionary) -> void:
	var sgv := ServiceLocator.graph()
	if gid.is_empty() or sgv == null:
		return
	var model: GraphModel = sgv.get("model")
	if model == null:
		return
	var item := model.get_item(gid)
	if item.is_empty():
		return
	var specs: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
	var p: Dictionary = VineTrellis.graph_preset(s)["specs"]
	for k in ["vine_crop", "area_m2", "food_fraction"]:
		if p.has(k):
			specs[k] = p[k]
	specs["trellis_spec"] = s.duplicate(true)
	specs["vine_yield_kg"] = snappedf(VineGrower.season_yield_kg(s), 0.01)
	model.update_item(gid, {"specs": specs})


func _main() -> Node:
	var tree := get_tree()
	var main: Node = tree.get_first_node_in_group("main_scene")
	if main == null:
		main = tree.current_scene
	return main
