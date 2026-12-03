class_name CheckpointsWindow
extends RefCounted

## The list of a world's checkpoints (F-041 P5) with Go back: from the
## in-game World panel and the world list. Going back starts a fresh copy of
## the checkpoint; the run it leaves goes to the world trash (two clicks, the
## second says so). Made by CheckpointsWindow.open(host, world_id).

const CONFIRM_S := 4.0


static func open(host: Node, world_id: String, root: String = WorldPaths.WORLDS_DIR) -> ModalFrame:
	var rec := WorldStore.get_world(world_id, root)
	var entries := WorldCheckpoints.list(world_id, root)
	var sub := "%s · %s · %s on disk" % [WorldStore.display_name(rec),
		UiText.count(entries.size(), "checkpoint"), UiText.num(float(WorldCheckpoints.total_bytes(world_id, root)), "B")]
	var m := ModalFrame.create("Checkpoints", sub, Vector2(640, 520), "checkpoints_window")
	m.content_max_w = 640.0
	host.add_child(m)
	var note := Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	note.text = ("A checkpoint is a copy of this world, taken at a milestone of the first week. "
		+ "Going back starts again from that copy; the run you leave goes to the world trash.")
	m.body.add_child(note)
	if entries.is_empty():
		m.body.add_child(EmptyState.make("clock", "No checkpoints yet. The first is taken at dawn on the day the convoy arrives."))
	var clk := CelestialClock.new()
	for i in range(entries.size() - 1, -1, -1):
		m.body.add_child(_row(m, entries[i] as Dictionary, clk, root))
	m.add_button("Close", ModalFrame.PRIMARY, m.close)
	m.closed.connect(m.queue_free)
	m.open()
	return m


static func _row(m: ModalFrame, e: Dictionary, clk: CelestialClock, root: String) -> Control:
	var row := HBoxContainer.new()
	row.name = "cp_%s" % str(e.get("key", ""))
	row.add_theme_constant_override("separation", 10)
	var ic := TextureRect.new()
	ic.texture = UiIcons.icon(_icon_for(str(e.get("kind", ""))), 18)
	ic.modulate = UITheme.C_PRIMARY
	ic.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	ic.custom_minimum_size = Vector2(22, 22)
	row.add_child(ic)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 0)
	row.add_child(col)
	var t := Label.new()
	t.text = str(e.get("label", ""))
	t.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	col.add_child(t)
	var d := clk.abs_hours_to_date(float(e.get("at_abs_h", 0.0)))
	var hh := float(d.get("day_time", 0.0))
	var s := Label.new()
	s.text = "%d-%02d-%02d %02d:%02d · %s" % [int(d["year"]), int(d["month"]), int(d["day"]),
		int(hh), int(fmod(hh, 1.0) * 60.0), UiText.num(float(e.get("bytes", 0)), "B")]
	s.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	s.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	col.add_child(s)
	var go := Button.new()
	go.name = "cp_go_%s" % str(e.get("key", ""))
	go.text = "Go back"
	go.tooltip_text = "Start again from this moment. The run you leave goes to the world trash."
	UITheme.style_button(go)
	var armed := [false]
	go.pressed.connect(func() -> void:
		if not armed[0]:
			armed[0] = true
			go.text = "Sure? Go back"
			UITheme.style_destructive_button(go)
			# A Timer under the button goes with it (a scene timer outlived the
			# button after a Go back and called a freed capture).
			var tm := Timer.new()
			tm.one_shot = true
			tm.wait_time = CONFIRM_S
			go.add_child(tm)
			tm.timeout.connect(func() -> void:
				armed[0] = false
				go.text = "Go back"
				UITheme.style_button(go)
				tm.queue_free())
			tm.start()
			return
		m.close()
		var err := WorldCheckpoints.go_back(str(e.get("id", "")), root)
		if err != OK:
			push_warning("CheckpointsWindow: could not go back (%s)" % error_string(err)))
	row.add_child(go)
	return row


static func _icon_for(kind: String) -> String:
	match kind:
		"dawn":
			return "sunrise"
		"arrived":
			return "truck"
		"powered":
			return "zap"
		"collapse":
			return "triangle-alert"
	return "clock"
