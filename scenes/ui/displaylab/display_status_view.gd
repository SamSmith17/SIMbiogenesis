extends Control

## F-032 Display Lab: the "status board" feed. A small dark card with big
## numbers (battery %, solar W, load W, the sim clock, open alarms), drawn in a
## 2D SubViewport the feed bus owns and refreshed by the bus at 1 Hz, only
## while a powered display showing it is near and on screen.
##
## Reads through ServiceLocator only (SolarUI, Main, the graph's SCADA hub);
## anything missing shows an em dash. Autoload-free (a selftest compiles it).
## The footer's wall-clock "read" time moves on every refresh, so a held sim
## clock still shows a live board.

const SIZE := Vector2i(512, 288)
const C_BG := Color(0.035, 0.045, 0.06)
const C_PANEL := Color(0.075, 0.09, 0.115)
const C_TEXT := Color(0.92, 0.94, 0.97)
const C_DIM := Color(0.55, 0.62, 0.72)
const C_OK := Color(0.35, 0.85, 0.5)
const C_WARN := Color(1.0, 0.72, 0.2)
const C_BAD := Color(1.0, 0.35, 0.3)
const C_SUN := Color(1.0, 0.82, 0.3)
const DASH := "—"

var _data: Dictionary = {}
var refreshes := 0
var _read_text := ""


func _init() -> void:
	custom_minimum_size = Vector2(SIZE)
	size = Vector2(SIZE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	refresh()


## The numbers as they are right now.
static func read_data() -> Dictionary:
	var d := {"battery": NAN, "pv_w": NAN, "load_w": NAN, "clock": DASH, "alarms": -1}
	var ui := ServiceLocator.solar_ui()
	if ui != null and is_instance_valid(ui):
		if ui.has_method("get_battery_percent"):
			d["battery"] = float(ui.call("get_battery_percent"))
		var pv: Variant = ui.get("current_solar_kw")
		if pv != null:
			d["pv_w"] = float(pv) * 1000.0
		var ld: Variant = ui.get("current_load_kw")
		if ld != null:
			d["load_w"] = float(ld) * 1000.0
	var main := ServiceLocator.main()
	if main != null and is_instance_valid(main):
		var t: Variant = main.get("day_time")
		if t != null:
			var h := float(t)
			var s := int(roundf(fposmod(h, 24.0) * 3600.0)) % 86400
			d["clock"] = "%02d:%02d:%02d" % [s / 3600, (s / 60) % 60, s % 60]
	var gv := ServiceLocator.graph()
	if gv != null and is_instance_valid(gv) and gv.has_method("scada_hub"):
		var hub: Variant = gv.call("scada_hub")
		if hub != null and is_instance_valid(hub) and (hub as Object).has_method("alarm_summary"):
			var sm: Variant = (hub as Object).call("alarm_summary")
			if sm is Dictionary:
				d["alarms"] = int((sm as Dictionary).get("active", 0))
	return d


## Read the numbers again and redraw (the bus calls this each tick).
func refresh() -> void:
	_data = read_data()
	refreshes += 1
	var t := Time.get_time_dict_from_system()
	_read_text = "read %02d:%02d:%02d" % [int(t["hour"]), int(t["minute"]), int(t["second"])]
	queue_redraw()


## What it shows now (checks): the numbers and the refresh count.
func values() -> Dictionary:
	var out := _data.duplicate()
	out["refreshes"] = refreshes
	out["read"] = _read_text
	return out


static func _fmt_w(w: float) -> String:
	if is_nan(w):
		return DASH
	if absf(w) >= 1000.0:
		return "%.2f kW" % (w / 1000.0)
	return "%d W" % roundi(w)


func _draw() -> void:
	var f := get_theme_default_font()
	if f == null:
		f = ThemeDB.fallback_font
	var W := float(SIZE.x)
	var H := float(SIZE.y)
	draw_rect(Rect2(0, 0, W, H), C_BG)
	draw_string(f, Vector2(18, 30), "SITE STATUS", HORIZONTAL_ALIGNMENT_LEFT, -1, 18, C_DIM)
	var clock := str(_data.get("clock", DASH))
	# Right alignment needs a width (with -1 the text starts at x and ran off the edge).
	draw_string(f, Vector2(18, 32), clock, HORIZONTAL_ALIGNMENT_RIGHT, W - 36.0, 26, C_TEXT)
	var bat := float(_data.get("battery", NAN))
	var bat_c := C_OK
	if not is_nan(bat):
		bat_c = C_OK if bat >= 40.0 else (C_WARN if bat >= 15.0 else C_BAD)
	var tiles: Array = [
		["BATTERY", DASH if is_nan(bat) else "%d%%" % roundi(bat), bat_c],
		["SOLAR", _fmt_w(float(_data.get("pv_w", NAN))), C_SUN],
		["LOAD", _fmt_w(float(_data.get("load_w", NAN))), C_TEXT],
	]
	var tw := (W - 18.0 * 2.0 - 12.0 * 2.0) / 3.0
	for i in tiles.size():
		var x := 18.0 + float(i) * (tw + 12.0)
		draw_rect(Rect2(x, 50, tw, 128), C_PANEL)
		draw_string(f, Vector2(x + 12, 76), str(tiles[i][0]), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, C_DIM)
		# The value shrinks to fit its tile ("1.50 kW" clipped to "1.50 k" at 38 px).
		var val := str(tiles[i][1])
		var fs := 38
		while fs > 18 and f.get_string_size(val, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > tw - 24.0:
			fs -= 2
		draw_string(f, Vector2(x + 12, 140), val, HORIZONTAL_ALIGNMENT_LEFT, tw - 20.0, fs, tiles[i][2] as Color)
	if not is_nan(bat):
		var by := 160.0
		draw_rect(Rect2(18, by, W - 36, 10), C_PANEL)
		draw_rect(Rect2(18, by, (W - 36) * clampf(bat / 100.0, 0.0, 1.0), 10), bat_c)
	var alarms := int(_data.get("alarms", -1))
	var a_text := "ALARMS  " + (DASH if alarms < 0 else ("none open" if alarms == 0 else "%d open" % alarms))
	var a_col := C_DIM if alarms < 0 else (C_OK if alarms == 0 else C_BAD)
	draw_rect(Rect2(18, 192, W - 36, 56), C_PANEL)
	draw_string(f, Vector2(32, 230), a_text, HORIZONTAL_ALIGNMENT_LEFT, int(W) - 60, 26, a_col)
	draw_string(f, Vector2(18, H - 14), _read_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, C_DIM)
	draw_string(f, Vector2(18, H - 14), "SIMbiogenesis", HORIZONTAL_ALIGNMENT_RIGHT, W - 36.0, 14, C_DIM)
