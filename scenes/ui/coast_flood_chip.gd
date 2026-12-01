extends Control
## The coastal flood chip on the first-person HUD (top centre, F-005 Phase 3):
## "Minor coastal flooding · 3 things in seawater". Shown only while the sea
## stands over NOAA's minor flood level or over a placed thing. The tooltip
## names what is wet and how deep. Seawater does no damage yet (faults are
## F-006); the chip is the warning. Made by SeaLevelService the first time
## there is something to say; polls at 2 Hz.

const POLL_S := 0.5
const C_MINOR := Color(0.55, 0.80, 0.98)
const C_MODERATE := Color(0.98, 0.78, 0.35)
const C_MAJOR := Color(0.98, 0.45, 0.38)

var service: Node = null
var _accum := 0.0
var _chip: Label = null
var _panel: PanelContainer = null


func _ready() -> void:
	set_anchors_preset(Control.PRESET_CENTER_TOP)
	offset_top = 60.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel = PanelContainer.new()
	_panel.name = "coast_flood_chip"
	_panel.mouse_filter = Control.MOUSE_FILTER_PASS
	_panel.add_theme_stylebox_override("panel", UITheme.chip_style(Color(0.04, 0.09, 0.14, 0.94)))
	_chip = Label.new()
	_chip.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_chip)
	_panel.visible = false
	add_child(_panel)
	HudLayout.register(_panel, "coast_flood", "top_center", {"order": 3, "tuckable": true,
		"title": "Coastal flooding", "icon": "waves",
		"size": func() -> Vector2: return _panel.get_combined_minimum_size()})
	_refresh()


func chip() -> Control:
	return _panel


func text() -> String:
	return _chip.text if _panel.visible else ""


func _process(delta: float) -> void:
	_accum += delta
	if _accum < POLL_S:
		return
	_accum = 0.0
	_refresh()


func _refresh() -> void:
	if service == null or not is_instance_valid(service) or not bool(service.call("active")):
		_panel.visible = false
		return
	var now := float(service.call("_abs_now"))
	var band := str(service.call("flood_band_at", now))
	var wet: Array = service.call("flooded")
	if band.is_empty() and wet.is_empty():
		_panel.visible = false
		return
	var parts: PackedStringArray = []
	match band:
		"minor": parts.append(I18n.t("Minor coastal flooding"))
		"moderate": parts.append(I18n.t("Moderate coastal flooding"))
		"major": parts.append(I18n.t("Major coastal flooding"))
	if not wet.is_empty():
		parts.append(I18n.f("{value} in seawater", {"value": UiText.count(wet.size(), "thing")}))
	var txt := "🌊 " + "  ·  ".join(parts)
	if _chip.text != txt:
		_chip.text = txt
		_panel.reset_size()
	var col := C_MAJOR if band == "major" else (C_MODERATE if band == "moderate" else C_MINOR)
	_chip.add_theme_color_override("font_color", col)
	var tip: PackedStringArray = []
	var lv: Dictionary = service.call("levels")
	var sea := float(service.call("level_now"))
	if not is_nan(sea) and lv.has("minor"):
		tip.append(I18n.f("The sea stands {d} {dir} NOAA's minor flood level ({src}).", {
			"d": UiText.num(absf(sea - float(lv["minor"])), "m"),
			"dir": I18n.t("over") if sea >= float(lv["minor"]) else I18n.t("under"),
			"src": str(lv.get("flood_source", "estimated"))}))
	var surge := float(service.call("surge_at", now))
	if absf(surge) > 0.05:
		tip.append(I18n.f("Storm surge {d} on top of the tide.", {"d": "%+.2f m" % surge}))
	for i in mini(wet.size(), 6):
		var w: Dictionary = wet[i]
		tip.append(I18n.f("{name}: {d} of seawater", {"name": str(w["label"]), "d": UiText.num(float(w["depth"]), "m")}))
	if wet.size() > 6:
		tip.append(I18n.f("… and {n} more", {"n": wet.size() - 6}))
	if not wet.is_empty():
		tip.append(I18n.t("Seawater does no damage yet. Move things above the flood line or raise them on a mount."))
	_panel.tooltip_text = "\n".join(tip)
	_panel.visible = true
