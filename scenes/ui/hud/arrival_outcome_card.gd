class_name ArrivalOutcomeCard
extends RefCounted

## The card when a first arrival fails (F-041 P6): everyone has left, why,
## and three ways on: Restock and call them back, Go back to a checkpoint,
## Keep watching. Made by ArrivalOutcomeCard.open(host, view, on_restock,
## on_back); FirstArrivalRuntime owns what the buttons do.
##
## view: {left (how many left), start (how many came), cause_line, restock_line,
##        checkpoints (how many the world has), when (the hour, words)}

const MODAL_NAME := "arrival_outcome_card"


static func open(host: Node, view: Dictionary, on_restock: Callable, on_back: Callable) -> ModalFrame:
	var sub := I18n.f("All {n} of the crew packed up and drove away.", {"n": int(view.get("start", 0))})
	var m := ModalFrame.create(I18n.t("Everyone has left"), sub, Vector2(620, 440), MODAL_NAME)
	m.content_max_w = 620.0
	host.add_child(m)
	m.body.add_child(_line(str(view.get("cause_line", "")), UITheme.FONT_MD, UITheme.C_TEXT))
	if not str(view.get("when", "")).is_empty():
		m.body.add_child(_line(str(view.get("when", "")), UITheme.FONT_XS, UITheme.C_TEXT_S))
	m.body.add_child(SectionHeader.make(I18n.t("Restock and call them back")))
	m.body.add_child(_line(I18n.t("A week of supplies is delivered and the crew drives back in:"),
		UITheme.FONT_SM, UITheme.C_TEXT_S))
	m.body.add_child(_line(str(view.get("restock_line", "")), UITheme.FONT_SM, UITheme.C_TEXT))
	m.body.add_child(_line(I18n.t("Fix what drove them out first, or they will leave again."),
		UITheme.FONT_XS, UITheme.C_TEXT_S))
	var n_cp := int(view.get("checkpoints", 0))
	m.body.add_child(SectionHeader.make(I18n.t("Go back to a checkpoint")))
	m.body.add_child(_line(
		I18n.tn("Start again from one of {n} checkpoint taken this week.",
			"Start again from one of {n} checkpoints taken this week.", n_cp)
		if n_cp > 0 else I18n.t("This world has no checkpoints yet."), UITheme.FONT_SM, UITheme.C_TEXT_S))
	var rb := m.add_button(I18n.t("Restock and call them back"), ModalFrame.PRIMARY, func() -> void:
		m.close()
		on_restock.call())
	rb.name = "outcome_restock"
	var bb := m.add_button(I18n.t("Go back to a checkpoint…"), ModalFrame.SECONDARY, func() -> void:
		m.close()
		on_back.call())
	bb.name = "outcome_back"
	bb.disabled = n_cp <= 0
	var wb := m.add_button(I18n.t("Keep watching"), ModalFrame.SECONDARY, m.close)
	wb.name = "outcome_watch"
	m.closed.connect(m.queue_free)
	m.open()
	return m


static func _line(text: String, size: int, col: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	return l
