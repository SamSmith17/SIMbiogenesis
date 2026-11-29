extends CanvasLayer

## Room layout (F-031). Library → Spaces. Kitchens write space_spec onto a
## camp kitchen. Dining and laundry place a space_room. Restrooms and showers
## stay toilet_spec / shower_spec, with space_spec as an echo. Match changes
## the open spec only. An area (shell "area") places at the polygon's
## interior and sets room_prop, without a second space.

signal closed

const MODAL_NAME := "spaces_designer"
const WANT := Vector2(1440, 880)

var _shell: DesignerShell = null
var _studio: StudioViewport = null
var _list: DesignGallery = null
var _summary: Label = null
var _status: Label = null
var _place_btn: Button = null
var _apply_btn: Button = null
var _match_btn: Button = null
var _shed_btn: Button = null
var _lights_btn: Button = null
var _load_btn: Button = null
var _hosts_box: VBoxContainer = null
var _host_pick: OptionButton = null
var _sit_btn: Button = null
var _sit_box: VBoxContainer = null
var _sit_pick: OptionButton = null
var _sit_x: SpinBox = null
var _sit_y: SpinBox = null
var _sit_z: SpinBox = null
var _sit_yaw: SpinBox = null
var _sit_lock := false
var _presets: Array = []
var _spec: Dictionary = {}
var _prop_id := ""
var _type := "kitchen"
var _space_id := ""
var _open := false


static func open(tree: SceneTree, opts: Dictionary = {}) -> Node:
	var m: Node = load("res://scenes/ui/spaces_modal.gd").new()
	tree.root.add_child(m)
	m.call("open_modal", opts)
	m.connect("closed", Callable(m, "queue_free"))
	return m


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
	_type = str(opts.get("type", "kitchen"))
	if _type.is_empty():
		_type = "kitchen"
	if not _prop_id.is_empty() and _type == "kitchen":
		var rec0 := PlacedPropService.get_prop_record(_main(), _prop_id)
		var mid := str(rec0.get("model_id", ""))
		if mid == ShowerHouseBuilder.MODEL_ID:
			_type = "shower"
		elif mid == ToiletBankBuilder.MODEL_ID:
			_type = "restroom"
		elif mid == SpaceRoomBuilder.MODEL_ID:
			var ss: Dictionary = rec0.get("space_spec", {})
			if not ss.is_empty():
				_type = str(SpaceDesign.normalize(ss)["type"])
	_refresh_list()
	var spec: Variant = opts.get("spec", null)
	if not (spec is Dictionary) or (spec as Dictionary).is_empty():
		if not _prop_id.is_empty():
			var rec := PlacedPropService.get_prop_record(_main(), _prop_id)
			spec = rec.get("space_spec", {})
	if spec is Dictionary and not (spec as Dictionary).is_empty():
		_load_spec(spec)
	elif not _prop_id.is_empty() and (_type == "shower" or _type == "restroom"):
		var rec2 := PlacedPropService.get_prop_record(_main(), _prop_id)
		var key := "shower_spec" if _type == "shower" else "toilet_spec"
		var params: Dictionary = rec2.get(key, {})
		_load_spec(SpaceDesign.normalize({
			"type": _type, "shell": "none", "name": str(params.get("name", "")),
			"params": params, "fixtures": [], "hosts": [],
		}))
	else:
		var ids: Array = SpaceDesign.gallery_for(_type)
		var pid := str(ids[0]) if not ids.is_empty() else "camp_kitchen"
		_load_spec(SpaceDesign.preset(pid))
	_apply_btn.visible = not _prop_id.is_empty()
	_place_btn.text = I18n.t("Place a copy") if not _prop_id.is_empty() else I18n.t("Place in world")
	if _shell.title_label != null:
		_shell.title_label.text = _title_for(_type)


func close() -> void:
	if not _open:
		return
	# The runs are a studio-only drawing. Drop them with the preview, including
	# when the site view has the studio world borrowed from the map.
	if _studio != null:
		_studio.clear()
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


func _build_ui() -> void:
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	_shell = DesignerShell.create(I18n.t("Kitchen"), "flame", {
		"name_id": MODAL_NAME, "want": WANT,
		"left_label": I18n.t("Designs"), "left_w": 250.0, "right_w": 320.0})
	root.add_child(_shell)
	_shell.closed.connect(_on_shell_closed)
	_shell.set_hint(I18n.t("Drag to orbit · wheel to zoom"))

	var lbox := VBoxContainer.new()
	lbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lbox.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_shell.left.add_child(lbox)
	lbox.add_child(SectionHeader.make(I18n.t("Kitchens"), "", I18n.t("Counters the cooks stand at")))
	_list = DesignGallery.make("spaces_kitchen")
	_list.name = "design_list"
	_list.set_thumbnailer(_thumb_for)
	_list.item_selected.connect(_on_list_selected)
	lbox.add_child(_list)

	_studio = StudioViewport.create({"ground": true, "person": true, "ssao": true})
	_studio.set_home(0.55, 0.32)
	_shell.centre.add_child(_studio)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UITheme.SPACE_SM)
	_shell.right.add_child(box)
	box.add_child(SectionHeader.make(I18n.t("This room"), ""))
	_summary = Label.new()
	_summary.name = "summary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_summary)
	_status = Label.new()
	_status.name = "status"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status)
	_match_btn = Button.new()
	_match_btn.text = I18n.t("Match to the site")
	_match_btn.pressed.connect(_on_match)
	box.add_child(_match_btn)
	_shed_btn = Button.new()
	_shed_btn.text = I18n.t("Add a shed")
	_shed_btn.pressed.connect(_on_shed)
	box.add_child(_shed_btn)
	_sit_btn = Button.new()
	_sit_btn.name = "host_sit"
	_sit_btn.text = I18n.t("Sit in a prop")
	_sit_btn.pressed.connect(_on_sit)
	box.add_child(_sit_btn)
	_sit_box = VBoxContainer.new()
	_sit_box.name = "host_sit_box"
	_sit_box.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(_sit_box)
	var sit_note := Label.new()
	sit_note.name = "host_note"
	sit_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sit_note.text = I18n.t("This uses the whole prop. A rack bay or a room inside a building is not its own spot.")
	_sit_box.add_child(sit_note)
	_sit_pick = OptionButton.new()
	_sit_pick.name = "host_prop"
	_sit_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sit_pick.item_selected.connect(_on_sit_prop)
	_sit_box.add_child(_sit_pick)
	var sit_row := HBoxContainer.new()
	sit_row.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_sit_box.add_child(sit_row)
	_sit_x = _offset_spin(sit_row, "X")
	_sit_z = _offset_spin(sit_row, "Z")
	var sit_row2 := HBoxContainer.new()
	sit_row2.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_sit_box.add_child(sit_row2)
	_sit_y = _offset_spin(sit_row2, "Y")
	_sit_yaw = _offset_spin(sit_row2, "Yaw")
	_sit_yaw.min_value = -180.0
	_sit_yaw.max_value = 180.0
	_sit_yaw.step = 5.0
	_lights_btn = Button.new()
	_lights_btn.text = I18n.t("Stall lights…")
	_lights_btn.pressed.connect(_on_stall_lights)
	box.add_child(_lights_btn)
	_load_btn = Button.new()
	_load_btn.text = I18n.t("Add this load to the bound kitchen")
	_load_btn.pressed.connect(_on_kitchen_load)
	box.add_child(_load_btn)
	_hosts_box = VBoxContainer.new()
	_hosts_box.name = "hosts"
	_hosts_box.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(_hosts_box)
	var host_note := Label.new()
	host_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	host_note.text = I18n.t("Machines added here are part of the room. Deleting the room deletes them.")
	_hosts_box.add_child(host_note)
	_host_pick = OptionButton.new()
	_host_pick.name = "host_pick"
	_hosts_box.add_child(_host_pick)
	var add_host := Button.new()
	add_host.text = I18n.t("Add to the room")
	add_host.pressed.connect(_on_add_host)
	_hosts_box.add_child(add_host)
	_place_btn = _shell.add_button(I18n.t("Place in world"), DesignerShell.PRIMARY, _on_place)
	_apply_btn = _shell.add_button(I18n.t("Apply"), DesignerShell.SECONDARY, _on_apply)
	_apply_btn.visible = false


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
		_presets.append(spec)


func _thumb_for(i: int) -> Dictionary:
	if i < 0 or i >= _presets.size():
		return {}
	var spec: Dictionary = _presets[i]
	return {"key": SpaceDesign.to_json(spec), "build": func() -> Node3D:
		return _preview_for(spec)}


func _on_list_selected(idx: int) -> void:
	if idx < 0 or idx >= _presets.size():
		return
	_load_spec((_presets[idx] as Dictionary).duplicate(true))


func _load_spec(spec: Dictionary) -> void:
	_spec = SpaceDesign.normalize(spec)
	if not _space_id.is_empty():
		_spec["shell"] = "area"
	_type = str(_spec.get("type", _type))
	_rebuild_preview()


func _rebuild_preview(refit: bool = true) -> void:
	var node := _preview_node()
	_studio.show_node(node)
	var span := AABB(Vector3(-2.8, 0.0, -2.0), Vector3(5.6, 2.6, 4.2))
	if str(_spec.get("shell", "")) == "host":
		span = AABB(Vector3(-3.5, 0.0, -3.5), Vector3(7.0, 3.4, 7.0))
	if refit:
		_studio.reset_orbit()
		_studio.frame_aabb(span, 0.4, 1.35)
	_summary.text = _summary_text()
	var shell := str(_spec.get("shell", ""))
	var sub := str(_spec.get("name", ""))
	if shell == "host":
		sub = I18n.t("Sitting in a prop")
	elif not _space_id.is_empty() and _type == "kitchen":
		sub = I18n.t("People still eat on the area. Cooks stand in this kitchen.")
	elif _type == "server":
		sub = I18n.t("A lone device counts as outdoors. The cabinet is the weatherproof choice.")
	_shell.set_subtitle(sub)
	var can_match := _type == "shower" or _type == "restroom" or _type == "dining"
	if _match_btn != null:
		_match_btn.visible = can_match
	var on_ground := _space_id.is_empty()
	if _shed_btn != null:
		_shed_btn.visible = on_ground
		_shed_btn.text = I18n.t("Open air") if shell == "shed" else I18n.t("Add a shed")
	if _sit_btn != null:
		_sit_btn.visible = on_ground
		_sit_btn.text = I18n.t("On the ground") if shell == "host" else I18n.t("Sit in a prop")
	if _sit_box != null:
		_sit_box.visible = on_ground and shell == "host"
		if _sit_box.visible:
			_refresh_sit()
	if _lights_btn != null:
		_lights_btn.visible = _type == "shower"
	if _load_btn != null:
		var extra := float(SpaceDesign.derive(_spec if _spec is Dictionary else {})["extra_w"]) if not _spec.is_empty() else 0.0
		_load_btn.visible = _type == "kitchen" and extra > 0.0
	_refresh_hosts()


func _title_for(room_type: String) -> String:
	match room_type:
		"shower":
			return I18n.t("Shower")
		"restroom":
			return I18n.t("Restroom")
		"dining":
			return I18n.t("Dining")
		"laundry":
			return I18n.t("Laundry")
		"workshop":
			return I18n.t("Workshop")
		"recycling":
			return I18n.t("Recycling")
		"power":
			return I18n.t("Power room")
		"server":
			return I18n.t("Server room")
		_:
			return I18n.t("Kitchen")


func _blurb(spec: Dictionary) -> String:
	match str(spec.get("type", "")):
		"shower", "restroom":
			return I18n.f("{stalls} stalls", {"stalls": str(int((spec.get("params", {}) as Dictionary).get("stalls", 0)))})
		"dining":
			return I18n.t("Seats around a table")
		"laundry":
			return I18n.t("Washer, dryer, folding table")
		"workshop":
			return I18n.t("Machines the room owns")
		"recycling":
			return I18n.t("Machines, plus graph presets that have no mesh")
		"power":
			return I18n.t("A controller and a battery bank")
		"server":
			return I18n.t("The cabinet is the weatherproof choice")
		_:
			return I18n.t("Store, prep, stove, sink, serving")


func _preview_for(spec: Dictionary) -> Node3D:
	var saved := _spec
	var saved_type := _type
	_spec = spec
	_type = str(spec.get("type", "kitchen"))
	var node := _preview_node()
	_spec = saved
	_type = saved_type
	return node


func _preview_node() -> Node3D:
	var spec := current_spec()
	var node: Node3D
	match _type:
		"shower":
			node = ShowerHouseBuilder.build_node(SpaceDesign.builder_spec(spec), "Shower")
		"restroom":
			node = ToiletBankBuilder.build_node(SpaceDesign.builder_spec(spec), "Toilets")
		"dining", "laundry", "workshop", "recycling", "power", "server":
			node = SpaceRoomBuilder.build_node(spec, "Room")
		_:
			node = CampKitchenBuilder.build_node({"space_spec": spec}, "Kitchen")
	var runs: Array = SpaceDesign.runs(spec)
	if not runs.is_empty():
		var svc := Node3D.new()
		svc.name = "Services"
		for run in runs:
			var rd: Dictionary = run
			_add_run(svc, rd["a"], rd["b"], str(rd["kind"]))
		node.add_child(svc)
	if str(spec.get("shell", "")) != "host":
		return node
	var root := Node3D.new()
	root.name = "Hosted"
	var ref := MeshInstance3D.new()
	ref.name = "HostFrame"
	var box := BoxMesh.new()
	box.size = Vector3(4.0, 2.6, 4.0)
	ref.mesh = box
	ref.position = Vector3(0.0, 1.3, 0.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.45, 0.55, 0.62, 0.18)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ref.material_override = mat
	root.add_child(ref)
	node.position = Vector3(float(spec.get("host_x", 0.0)), float(spec.get("host_y", 0.0)), float(spec.get("host_z", 0.0)))
	node.rotation.y = deg_to_rad(float(spec.get("host_yaw_deg", 0.0)))
	root.add_child(node)
	return root


func _add_run(parent: Node3D, a: Vector3, b: Vector3, kind: String) -> void:
	var dir := b - a
	if dir.length() < 0.05:
		return
	var box := BoxMesh.new()
	box.size = Vector3(0.04, 0.04, dir.length())
	var mi := MeshInstance3D.new()
	mi.mesh = box
	var color := Color(0.95, 0.75, 0.2)
	if kind == "water":
		color = Color(0.3, 0.55, 0.9)
	elif kind == "waste":
		color = Color(0.45, 0.32, 0.18)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mi.material_override = mat
	mi.transform = Transform3D(Basis.looking_at(dir.normalized(), Vector3.UP), (a + b) * 0.5)
	parent.add_child(mi)


func _summary_text() -> String:
	var spec := current_spec()
	match _type:
		"shower", "restroom":
			var b := SpaceDesign.builder_spec(spec)
			var resolved: Dictionary = ShowerHouseBuilder.resolve(b) if _type == "shower" else ToiletBankBuilder.resolve(b)
			return I18n.f("{stalls} stalls", {"stalls": str(int(resolved.get("stalls", 0)))})
		"dining":
			var seats: Array = SpaceDesign.derive(spec).get("seats", [])
			return I18n.f("{seats} seats", {"seats": str(seats.size())})
		"laundry":
			return I18n.t("Washer, dryer and a table. Laundry is not billed.")
		"workshop", "recycling", "power", "server":
			return _host_summary(spec)
		_:
			var d := SpaceDesign.derive(spec)
			var cook := MealJobPlan.missing_primary(MealJobPlan.STEP_COOK, d["stations"])
			var cook_line := I18n.t("Cooks can use the stove") if cook.is_empty() else I18n.t("No stove — cooking does not run")
			return I18n.f("{stations} stations · {watts} W of small appliances\n{cook}", {
				"stations": str((d["stations"] as Dictionary).size()),
				"watts": "%.0f" % float(d["extra_w"]),
				"cook": cook_line,
			})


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
		"dining", "laundry", "workshop", "recycling", "power", "server":
			return SpaceRoomBuilder.MODEL_ID
		_:
			return CampKitchenBuilder.MODEL_ID


func _on_match() -> void:
	var main := _main()
	var xz := _match_point(main)
	var n := SpaceDesign.headcount_at(main, xz)
	var patch := SpaceDesign.match_counts(_type, CampProvisioning.requirements(n))
	_spec = SpaceDesign.apply_match(_spec, patch)
	_rebuild_preview()
	_status.text = I18n.f("Matched to {n} people. Apply writes it onto a placed room.", {"n": str(n)})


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


func _host_summary(spec: Dictionary) -> String:
	var machines := 0
	var notes := 0
	for h in spec.get("hosts", []):
		if str((h as Dictionary).get("model_id", "")).is_empty():
			notes += 1
		else:
			machines += 1
	return I18n.f("{machines} machines in the room · {notes} graph presets with no mesh",
		{"machines": str(machines), "notes": str(notes)})


func _refresh_hosts() -> void:
	if _hosts_box == null:
		return
	var show := SpaceDesign.is_host_room(_type)
	_hosts_box.visible = show
	if not show or _host_pick == null:
		return
	_host_pick.clear()
	for mid in SpaceDesign.host_models(_type):
		var cat: Dictionary = ModelCatalog.find(str(mid))
		_host_pick.add_item(str(cat.get("label", mid)))
		_host_pick.set_item_metadata(_host_pick.item_count - 1, str(mid))
	if _type == "recycling":
		for row in SpaceDesign.CRUSHERS:
			var rd: Dictionary = row
			_host_pick.add_item(I18n.f("{name} (graph preset)", {"name": str(rd["label"])}))
			_host_pick.set_item_metadata(_host_pick.item_count - 1, str(rd["id"]))


func _on_add_host() -> void:
	if _host_pick == null or _host_pick.item_count == 0:
		return
	var which := str(_host_pick.get_item_metadata(_host_pick.selected))
	_spec = SpaceDesign.add_host(_spec, which)
	_rebuild_preview()
	if str(SpaceDesign.crusher_by_id(which).get("graph_preset_id", "")).is_empty():
		_status.text = I18n.t("Added. Place or Apply puts it in the room.")
	else:
		_status.text = I18n.t("No mesh for that. Add the graph preset from the library.")


func _on_kitchen_load() -> void:
	var main := _main()
	if _prop_id.is_empty() or main == null:
		_status.text = I18n.t("Bind this kitchen to a placed prop first.")
		return
	var rec := PlacedPropService.get_prop_record(main, _prop_id)
	var gid := str(rec.get("graph_item_id", ""))
	var sgv := PlacedPropService._system_graph_view(main)
	var model: Variant = sgv.get("model") if sgv != null else null
	if gid.is_empty() or model == null:
		_status.text = I18n.t("This kitchen has no graph node.")
		return
	var item: Dictionary = model.call("get_item", gid)
	var specs: Dictionary = item.get("specs", {})
	if str(specs.get("role", "")) != "kitchen":
		_status.text = I18n.t("The bound node is not a kitchen.")
		return
	var applied := SpaceDesign.apply_kitchen_load(_spec, float(specs.get("watts", 0.0)))
	_spec = applied["spec"]
	if bool(applied["changed"]):
		specs = specs.duplicate(true)
		specs["watts"] = float(applied["watts"])
		model.call("update_item", gid, {"specs": specs})
		PlacedPropService.update_prop_record(main, _prop_id, {"space_spec": _spec}, false)
		_status.text = I18n.t("Added the small-appliance load once.")
	else:
		_status.text = I18n.t("That load is already on the kitchen.")
	_rebuild_preview()


func _on_stall_lights() -> void:
	var spec := SpaceDesign.builder_spec(_spec)
	var pid := _prop_id
	var tree := get_tree()
	close()
	ShowerHouseModal.open(tree, {"spec": spec, "prop_id": pid})


func _offset_spin(row: HBoxContainer, prefix: String) -> SpinBox:
	var s := SpinBox.new()
	s.prefix = prefix + " "
	s.min_value = -20.0
	s.max_value = 20.0
	s.step = 0.1
	s.rounded = false
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size.x = 68.0
	s.value_changed.connect(_on_sit_offset)
	row.add_child(s)
	return s


func _on_sit() -> void:
	_spec["shell"] = "none" if str(_spec.get("shell", "")) == "host" else "host"
	_spec = SpaceDesign.normalize(_spec)
	_rebuild_preview()
	var issues: Array = SpaceDesign.derive(_spec)["issues"]
	if not issues.is_empty():
		_status.text = str(issues[0])


func _refresh_sit() -> void:
	if _sit_pick == null:
		return
	_sit_lock = true
	_sit_pick.set_block_signals(true)
	_sit_pick.clear()
	_sit_pick.add_item(I18n.t("Choose a prop"))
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
	_sit_lock = false


func _sit_choices() -> Array:
	var main := _main()
	var player := main.get_node_or_null("Player") as Node3D if main != null else null
	var origin := player.global_position if player != null else Vector3.ZERO
	var rows: Array = []
	var have := {}
	for rec in PlacedPropService.mp_records(main):
		if not (rec is Dictionary):
			continue
		var rd: Dictionary = rec
		var id := str(rd.get("id", ""))
		if id.is_empty() or id == _prop_id:
			continue
		var mid := str(rd.get("model_id", ""))
		var label := str(ModelCatalog.find(mid).get("label", mid))
		if label.is_empty():
			label = mid
		var dx := float(rd.get("x", 0.0)) - origin.x
		var dz := float(rd.get("z", 0.0)) - origin.z
		rows.append({"id": id, "label": label, "d": dx * dx + dz * dz})
		have[id] = true
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["d"]) < float(b["d"]))
	var out: Array = []
	for row in rows:
		if out.size() >= 8:
			break
		out.append(row)
	var want := str(_spec.get("host_prop_id", ""))
	if not want.is_empty() and not have.has(want):
		out.append({"id": want, "label": want, "d": 0.0})
	elif not want.is_empty() and have.has(want):
		var kept := false
		for row in out:
			if str((row as Dictionary)["id"]) == want:
				kept = true
		if not kept:
			out.append({"id": want, "label": want, "d": 0.0})
	return out


func _on_sit_prop(index: int) -> void:
	if _sit_lock or _sit_pick == null:
		return
	_spec["host_prop_id"] = str(_sit_pick.get_item_metadata(index))
	_spec["shell"] = "host"
	_spec = SpaceDesign.normalize(_spec)
	_status.text = "" if not str(_spec["host_prop_id"]).is_empty() else str(SpaceDesign.derive(_spec)["issues"][0])


func _on_sit_offset(_v: float) -> void:
	if _sit_lock:
		return
	_spec["host_x"] = _sit_x.value
	_spec["host_y"] = _sit_y.value
	_spec["host_z"] = _sit_z.value
	_spec["host_yaw_deg"] = _sit_yaw.value
	_spec["shell"] = "host"
	_spec = SpaceDesign.normalize(_spec)
	_rebuild_preview(false)


func _on_shed() -> void:
	_spec["shell"] = "none" if str(_spec.get("shell", "")) == "shed" else "shed"
	_spec = SpaceDesign.normalize(_spec)
	_rebuild_preview()


func _on_place() -> void:
	var issues: Array = SpaceDesign.derive(_spec)["issues"]
	if str(_spec.get("shell", "")) == "host" and not issues.is_empty():
		_status.text = str(issues[0])
		return
	if not _space_id.is_empty():
		var placed := place_on_area()
		if bool(placed.get("ok", false)):
			close()
		else:
			_status.text = I18n.f("Could not place: {error}", {"error": str(placed.get("error", "no world"))})
		return
	var res: Dictionary = PlacedPropService.begin_placement(_main(), _model_id(), {
		"record_extra": _record_extra(),
	})
	if bool(res.get("ok", false)):
		close()
	else:
		_status.text = I18n.f("Could not place: {error}", {"error": str(res.get("error", "no world"))})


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
	var main := _main()
	var extra := _record_extra()
	PlacedPropService.update_prop_record(main, _prop_id, extra, true)
	SpaceHosts.mount_on_prop(main, _prop_id)
	match _type:
		"shower":
			PlacedPropService._auto_tag_shower_house(main, _prop_id)
		"restroom":
			PlacedPropService._auto_tag_toilet_bank(main, _prop_id)
		"dining", "laundry":
			PlacedPropService._tag_space_room(main, _prop_id)
		"workshop", "recycling", "power", "server":
			SpaceHosts.mount_missing(main, _prop_id)
		_:
			PlacedPropService._auto_tag_space(main, _prop_id, "kitchen", SpaceRegistry.CAPACITY_AUTO, "Camp kitchen")
	_status.text = I18n.t("Applied to the placed room.")


func _main() -> Node:
	var tree := get_tree()
	var main: Node = tree.get_first_node_in_group("main_scene")
	if main == null:
		main = tree.current_scene
	return main
