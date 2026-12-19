extends RefCounted
## What a mapped solar array really is: how many panels, how many watts each.
## Opened by Interact on an array (TerrainLoader.open_solar_array_window).
## The map only gives an outline, so the count the game fits into it is a guess;
## the player's numbers are saved with the world and the array is drawn again.
## Controls (find by name): solar_count, solar_watts, solar_fit, solar_save,
## solar_add.


static func open(host: Node, loader: Node, idx: int) -> ModalFrame:
	var info: Dictionary = loader.call("get_solar_array_info", idx)
	if info.is_empty():
		return null
	var m := ModalFrame.create("Solar array", _where(info), Vector2(520, 420), "solar_array_window")
	m.content_max_w = 520.0
	host.add_child(m)
	var note := Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	note.text = "The map only has this array's outline. Say what is really there and it is drawn and counted that way."
	m.body.add_child(note)
	var count := SpinBox.new()
	count.name = "solar_count"
	count.min_value = 1
	count.max_value = 5000
	count.step = 1
	count.value = int(info.get("panel_count", 1))
	m.body.add_child(FormRow.make("Panels", count, "", "How many panels the array has"))
	var watts := SpinBox.new()
	watts.name = "solar_watts"
	watts.min_value = 10
	watts.max_value = 1000
	watts.step = 5
	watts.suffix = "W"
	watts.value = float(info.get("watts", 400.0))
	m.body.add_child(FormRow.make("Each panel", watts, "", "The rated power of one panel"))
	var total := Label.new()
	total.name = "solar_total"
	total.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	m.body.add_child(total)
	var upd := func(_v: float = 0.0) -> void:
		total.text = "%s kW in all · %s fit the outline as drawn" % [
			"%.2f" % (count.value * watts.value / 1000.0), UiText.count(int(info.get("fit", info.get("drawn_count", 0))), "panel")]
	count.value_changed.connect(upd)
	watts.value_changed.connect(upd)
	upd.call()
	var save := func(add: bool) -> void:
		loader.call("set_solar_array_override", idx, int(count.value), float(watts.value))
		if add:
			# the list was built again: find this array by its place
			var i2 := int(loader.call("solar_array_index_of_tag", str(info.get("tag", ""))))
			if i2 >= 0 and not bool(loader.call("is_solar_array_added", i2)):
				loader.call("add_solar_array_to_graph", i2)
		m.close()
	var fit := m.add_button("As many as fit", ModalFrame.SECONDARY, func() -> void:
		loader.call("set_solar_array_override", idx, 0, float(watts.value))
		m.close(), "Forget my count: fill the outline")
	fit.name = "solar_fit"
	var sb := m.add_button("Save", ModalFrame.SECONDARY if not bool(info.get("added", false)) else ModalFrame.PRIMARY,
		func() -> void: save.call(false), "Keep these numbers for this world")
	sb.name = "solar_save"
	if not bool(info.get("added", false)):
		var ab := m.add_button("Add to the system graph", ModalFrame.PRIMARY, func() -> void: save.call(true),
			"Keep the numbers and wire the array into the power system")
		ab.name = "solar_add"
	m.closed.connect(m.queue_free)
	m.open()
	return m


static func _where(info: Dictionary) -> String:
	if bool(info.get("on_roof", false)):
		return "On a roof: tilted %d°, facing %s" % [roundi(float(info.get("tilt", 0.0))), _compass(float(info.get("azimuth", 180.0)))]
	return "On the ground: tilted %d°, facing %s" % [roundi(float(info.get("tilt", 0.0))), _compass(float(info.get("azimuth", 180.0)))]


static func _compass(az: float) -> String:
	var names := ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]
	return names[int(round(fposmod(az, 360.0) / 45.0)) % 8]
