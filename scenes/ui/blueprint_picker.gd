class_name BlueprintPicker
extends RefCounted

## Add a whole working site to this world (F-041 P15): Library → Blueprints →
## a blueprint → this window. Where it goes (where you stand, or beside the
## site marker), how it goes up (the crew builds it kit by kit, power first,
## or it stands at once), Add; and the blueprints this world already has, with
## Build it now. Made by BlueprintPicker.open(host, preset_id).

const GAP_M := 25.0


static func open(host: Node, preset_id: String) -> ModalFrame:
	var p := SiteBlueprint.preset(preset_id)
	var design := SiteBlueprint.load_preset_design(preset_id)
	var m := ModalFrame.create("Add a blueprint", str(p.get("label", preset_id)), Vector2(640, 600), "blueprint_picker")
	m.content_max_w = 640.0
	host.add_child(m)
	var tree := host.get_tree()
	var main: Node = tree.current_scene
	var state := {"where": "player", "mode": SiteBlueprint.MODE_CREW, "busy": false}

	var blurb := _label(str(p.get("blurb", "")), UITheme.FONT_SM, UITheme.C_TEXT)
	m.body.add_child(blurb)
	var fp := SiteBlueprint.footprint(design)
	m.body.add_child(_label("%s · %s · about %d × %d m" % [
		UiText.count(int(p.get("people", 0)), "person", "people"),
		UiText.count(SiteBlueprint.kit_count(design), "kit"), roundi(fp.size.x), roundi(fp.size.y)],
		UITheme.FONT_XS, UITheme.C_TEXT_S))

	m.body.add_child(SectionHeader.make("Where it goes"))
	var where_row := HBoxContainer.new()
	where_row.add_theme_constant_override("separation", 8)
	m.body.add_child(where_row)
	var w_player := _toggle("bp_where_player", "Where I stand", "Its middle where you are standing now.")
	var w_beside := _toggle("bp_where_beside", "Beside the site", "East of the site marker, clear of the camp.")
	where_row.add_child(w_player)
	where_row.add_child(w_beside)

	m.body.add_child(SectionHeader.make("How it goes up"))
	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 8)
	m.body.add_child(mode_row)
	var m_crew := _toggle("bp_mode_crew", "The crew builds it", "Every kit is packed where it will stand and the crew builds them one by one: power first, then shelter, water and food.")
	var m_now := _toggle("bp_mode_instant", "Build it now", "Everything stands at once, with no crew.")
	mode_row.add_child(m_crew)
	mode_row.add_child(m_now)

	var status := _label("", UITheme.FONT_SM, UITheme.C_TEXT_S)
	status.name = "bp_status"

	var sync := func() -> void:
		w_player.button_pressed = state["where"] == "player"
		w_beside.button_pressed = state["where"] == "beside"
		m_crew.button_pressed = state["mode"] == SiteBlueprint.MODE_CREW
		m_now.button_pressed = state["mode"] == SiteBlueprint.MODE_INSTANT
	w_player.pressed.connect(func() -> void:
		state["where"] = "player"
		sync.call())
	w_beside.pressed.connect(func() -> void:
		state["where"] = "beside"
		sync.call())
	m_crew.pressed.connect(func() -> void:
		state["mode"] = SiteBlueprint.MODE_CREW
		sync.call())
	m_now.pressed.connect(func() -> void:
		state["mode"] = SiteBlueprint.MODE_INSTANT
		sync.call())
	sync.call()

	# Blueprints this world already has.
	var ap := SiteBlueprintApplier.new()
	var have_world := main != null and ap.setup(main, "blueprint_part")
	if have_world:
		var recs := ap.blueprint_records()
		if not recs.is_empty():
			m.body.add_child(SectionHeader.make("On this site"))
			for r in recs:
				m.body.add_child(_record_row(main, r as Dictionary, status))
	m.body.add_child(status)
	if not have_world:
		status.text = "A blueprint needs a world with a map. Open one first."

	var do_add := func() -> void:
		if bool(state["busy"]) or not have_world:
			return
		state["busy"] = true
		var origin := origin_for(main, str(state["where"]), design)
		status.text = "Adding %s… (the graph, %s)" % [str(p.get("label", "")), UiText.count(SiteBlueprint.kit_count(design), "kit")]
		var add_ap := SiteBlueprintApplier.new()
		add_ap.setup(main, "blueprint_part")
		var res: Dictionary = await add_ap.add_blueprint(preset_id, origin, str(state["mode"]))
		state["busy"] = false
		print("blueprint add: %s %s" % [str(res.get("timings", {})), str(res.get("notes", []))])
		if not bool(res.get("ok", false)):
			status.text = "Not added: %s" % str(res.get("error", ""))
			return
		var msg := "%s added: %s" % [str(p.get("label", "")), UiText.count(int(res.get("kits", 0)), "kit")]
		if str(state["mode"]) == SiteBlueprint.MODE_CREW:
			msg += ", %d queued for the crew" % int(res.get("queued", 0))
		if main.has_method("show_toast"):
			main.call("show_toast", msg)
		m.close()
	var add := m.add_button("Add to this world", ModalFrame.PRIMARY, do_add,
		"Adds the blueprint's graph, kits, people's spaces and chores.")
	add.name = "bp_add"
	var cancel := m.add_button("Cancel", ModalFrame.SECONDARY, m.close)
	cancel.name = "bp_cancel"
	m.closed.connect(m.queue_free)
	m.open()
	return m


## World xz for the blueprint's origin: the player's feet, or east of the
## site marker clear of the camp.
static func origin_for(main: Node, where: String, design: Dictionary) -> Vector2:
	var marker := SiteCentre.xz(main)
	if where == "player":
		var pl: Node3D = main.get_node_or_null("Player") as Node3D
		if pl != null:
			return Vector2(pl.global_position.x, pl.global_position.z)
		return marker
	var fp := SiteBlueprint.footprint(design)
	return marker + Vector2(GAP_M + 40.0 - fp.position.x, 0.0)


static func _record_row(main: Node, r: Dictionary, status: Label) -> Control:
	var row := HBoxContainer.new()
	row.name = "bp_rec_%s" % str(r.get("id", ""))
	row.add_theme_constant_override("separation", 10)
	var p := SiteBlueprint.preset(str(r.get("preset", "")))
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(col)
	col.add_child(_label(str(p.get("label", r.get("preset", ""))), UITheme.FONT_SM, UITheme.C_TEXT))
	var o: Array = r.get("origin", [0, 0])
	var standing := 0
	var total := (r.get("prop_ids", []) as Array).size()
	for pid in (r.get("prop_ids", []) as Array):
		var rec := PlacedPropService.get_prop_record(main, str(pid))
		var bs: Variant = rec.get("build_state")
		if not rec.is_empty() and not bool(rec.get("packed", false)) and not (bs is Dictionary and not (bs as Dictionary).is_empty()):
			standing += 1
	col.add_child(_label("%d of %d standing · at %d, %d" % [standing, total, roundi(float(o[0])), roundi(float(o[1]))],
		UITheme.FONT_XS, UITheme.C_TEXT_S))
	if standing < total:
		var b := Button.new()
		b.name = "bp_finish_%s" % str(r.get("id", ""))
		b.text = "Build it now"
		b.tooltip_text = "Finish every kit of it at once, with no crew."
		UITheme.style_button(b)
		b.pressed.connect(func() -> void:
			var ap := SiteBlueprintApplier.new()
			if not ap.setup(main, "blueprint_part"):
				return
			var n := ap.finish_now(str(r.get("id", "")))
			status.text = "%s finished." % UiText.count(n, "kit"))
		row.add_child(b)
	return row


static func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


static func _toggle(id: String, text: String, tip: String) -> Button:
	var b := Button.new()
	b.name = id
	b.text = text
	b.tooltip_text = tip
	b.toggle_mode = true
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UITheme.style_button(b)
	return b
