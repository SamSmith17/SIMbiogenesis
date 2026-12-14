extends Node

## The village's chronicle (F-056): the year as bullet points, month by
## month (VillageChronicle.bullets: the weightiest points first, at most
## eight a month), with how the goals stand and the money above it.
## Export writes the same text as markdown to user://village_chronicles/.

var _rt: Node = null
var _main: Node = null
var _frame: ModalFrame = null
var _content: VBoxContainer = null
var _note: Label = null
var _stale := false
var _last_export := ""


func setup(rt: Node, main: Node) -> void:
	_rt = rt
	_main = main
	_frame = ModalFrame.create("Chronicle", "", Vector2(900, 760), "village_chronicle")
	add_child(_frame)
	_note = Label.new()
	_note.name = "note"
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_note.add_theme_color_override("font_color", UITheme.C_OK)
	_note.visible = false
	_frame.body.add_child(_note)
	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", UITheme.SPACE_SM)
	_frame.body.add_child(_content)
	_frame.add_button("Charter…", ModalFrame.SECONDARY, func() -> void:
		close()
		if _main != null and _main.has_method("open_village_charter"):
			_main.call("open_village_charter", "charter"), "Goals, the agenda and money").name = "to_charter"
	_frame.add_button("Export", ModalFrame.SECONDARY, func() -> void: export_markdown(),
		"Save the chronicle as a markdown file").name = "export"
	_frame.add_button("Close", ModalFrame.PRIMARY, close).name = "close"
	if _rt != null and _rt.has_signal("changed"):
		_rt.connect("changed", func() -> void: _stale = true)


func open() -> void:
	_frame.open()
	_rebuild()


func close() -> void:
	_frame.close()


func is_open() -> bool:
	return _frame != null and _frame.is_open()


func frame() -> ModalFrame:
	return _frame


func _process(_delta: float) -> void:
	if _stale and is_open():
		_stale = false
		_rebuild()


func _host() -> VillageHost:
	return _rt.get("host") as VillageHost if _rt != null else null


func _label(text: String, size: int = UITheme.FONT_MD, color: Color = UITheme.C_TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _rebuild() -> void:
	_stale = false
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	var h := _host()
	if h == null:
		_frame.set_title("Chronicle", "This world has no village yet")
		_content.add_child(EmptyState.make("sprout", "Nothing to tell yet: this world has no charter."))
		return
	var d := int(_rt.call("today"))
	_frame.set_title("%s: the year so far" % h.title, "Day %d · %d people · %d of %d projects built" % [
		maxi(d, 0), int(h.call("_people")), h.agenda.count("done"), h.agenda.projects.size()])
	_content.add_child(SectionHeader.make("Goals"))
	for g in h.agenda.goal_lines():
		_content.add_child(_label("•  " + str(g), UITheme.FONT_SM, UITheme.C_TEXT_S))
	_content.add_child(SectionHeader.make("Money"))
	for line in h.money_lines():
		_content.add_child(_label("•  " + str(line), UITheme.FONT_SM, UITheme.C_TEXT_S))
	_content.add_child(SectionHeader.make("Month by month", "", "The biggest things first, at most %d a month" % VillageChronicle.MAX_PER_MONTH))
	var months := h.agenda.chronicle.bullets()
	if months.is_empty():
		_content.add_child(_label("The first day has not closed yet.", UITheme.FONT_SM, UITheme.C_TEXT_M))
		return
	var last := months.size() - 1
	for i in months.size():
		var mo: Dictionary = months[i]
		var items: Array = mo["items"]
		# The current month and the one before open; older months fold away.
		var col := Collapsible.make("%s (%s)" % [str(mo["name"]), UiText.count(items.size(), "point")], i >= last - 1)
		col.name = "month_%d" % int(mo["month"])
		_content.add_child(col)
		for it in items:
			col.body.add_child(_label("•  " + str(it), UITheme.FONT_SM))


func months_shown() -> int:
	var n := 0
	for c in _content.get_children():
		if str(c.name).begins_with("month_"):
			n += 1
	return n


func export_markdown() -> String:
	var h := _host()
	if h == null:
		return ""
	DirAccess.make_dir_recursive_absolute("user://village_chronicles")
	var slug := h.title.to_snake_case()
	if slug.is_empty():
		slug = "village"
	var path := "user://village_chronicles/%s_day%d.md" % [slug, maxi(int(_rt.call("today")), 0)]
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(h.chronicle_markdown())
	f.close()
	_last_export = path
	_note.text = "Saved to %s" % ProjectSettings.globalize_path(path)
	_note.visible = true
	return path


func last_export() -> String:
	return _last_export
