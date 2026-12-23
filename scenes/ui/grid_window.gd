class_name GridWindow
extends RefCounted
## "The grid here…" (F-058 slice 6): what the town asks for now, a day of it hour by hour
## with what makes it, and its feeders with a switch each. Everything comes from
## GridRuntime; this only shows it. Made by GridWindow.open(host, grid).

## Bottom to top. Neighbours were checked to be told apart; a gap stands between them too.
const STACK: Array[String] = ["oil", "nuclear", "coal", "hydro", "gas", "wind", "solar", "other"]
const COLORS := {"oil": Color("#e66767"), "nuclear": Color("#9085e9"), "coal": Color("#d55181"),
	"hydro": Color("#3987e5"), "gas": Color("#d95926"), "wind": Color("#199e70"), "solar": Color("#c98500"),
	"other": Color("#008300")}
const CLEAN: Array[String] = ["hydro", "wind", "solar"]


static func open(host: Node, grid: GridRuntime) -> ModalFrame:
	var m := ModalFrame.create("The grid here", "", Vector2(960, 760), "grid_window")
	m.content_max_w = 960.0
	host.add_child(m)
	var v := View.new()
	v.name = "grid_view"
	v.grid = grid
	v.frame = m
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.body.add_child(v)
	m.add_button("Close", ModalFrame.PRIMARY, m.close)
	m.closed.connect(m.queue_free)
	m.open()
	return m


static func kw(x: float) -> String:
	return UiText.num(x * 1000.0, "W")


class View:
	extends VBoxContainer
	var grid: GridRuntime = null
	var frame: ModalFrame = null
	var chart: DayChart = null
	var _tiles: StatTiles = null
	var _read: Label = null
	var _table: GridContainer = null
	var _cells := {}
	var _list: VBoxContainer = null
	var _rows := {}
	var _join: Button = null
	var _empty: Label = null
	var _source: Label = null
	var _day0 := NAN
	var _key := ""

	func _ready() -> void:
		add_theme_constant_override("separation", UITheme.SPACE_SM)
		_empty = _text("", UITheme.C_TEXT_S)
		_empty.name = "grid_empty"
		add_child(_empty)
		_tiles = StatTiles.make(4)
		add_child(_tiles)
		add_child(SectionHeader.make("Today, hour by hour"))
		chart = DayChart.new()
		chart.name = "grid_day"
		chart.custom_minimum_size = Vector2(0, 230)
		chart.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chart.hovered.connect(_say)
		add_child(chart)
		_read = _text("", UITheme.C_TEXT_S)
		_read.name = "grid_readout"
		add_child(_read)
		_table = GridContainer.new()
		_table.columns = 4
		_table.add_theme_constant_override("h_separation", UITheme.SPACE_LG)
		_table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(_table)
		for f in GridWindow.STACK:
			var c := HBoxContainer.new()
			c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			c.add_theme_constant_override("separation", UITheme.SPACE_XS)
			var sw := ColorRect.new()
			sw.color = GridWindow.COLORS[f]
			sw.custom_minimum_size = Vector2(10, 10)
			sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			c.add_child(sw)
			var l := Label.new()
			l.name = "grid_" + f
			l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
			l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			l.mouse_filter = Control.MOUSE_FILTER_PASS
			c.add_child(l)
			_cells[f] = l
			_table.add_child(c)
		add_child(SectionHeader.make("Feeders"))
		add_child(_text("A feeder is one connected run of wires and everything that hangs on it. Cut one and its homes and street lights go dark.", UITheme.C_TEXT_S))
		var bar := HBoxContainer.new()
		var flow := CheckBox.new()
		flow.name = "grid_flow"
		flow.text = "Show power moving along the wires"
		flow.tooltip_text = "Light runs along each wire, out from where it is fed. The more it carries, the brighter. It stands still while time is stopped."
		flow.button_pressed = grid.shows_flow()
		flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		flow.toggled.connect(grid.set_shows_flow)
		bar.add_child(flow)
		_join = Button.new()
		_join.name = "grid_join_all"
		_join.text = "Join all again"
		_join.tooltip_text = "Gives every cut feeder its power back."
		UITheme.style_button(_join)
		_join.pressed.connect(grid.join_all)
		bar.add_child(_join)
		add_child(bar)
		_list = VBoxContainer.new()
		_list.add_theme_constant_override("separation", UITheme.SPACE_XS)
		add_child(_list)
		add_child(SectionHeader.make("Where the numbers come from"))
		_source = _text("", UITheme.C_TEXT_S)
		_source.name = "grid_source"
		add_child(_source)
		grid.changed.connect(refresh)
		refresh()

	func _text(t: String, c: Color) -> Label:
		var l := Label.new()
		l.text = t
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		l.add_theme_color_override("font_color", c)
		return l

	func refresh() -> void:
		var none := grid.now.is_empty()
		_empty.visible = none
		if none:
			_empty.text = "Turn on Streets, and give the town a moment to be worked out." if grid.feeders.is_empty() \
				else "Working it out…"
		for c in get_children():
			if c != _empty:
				(c as Control).visible = not none
		if none:
			return
		var n := grid.now
		var by: Dictionary = n["by"]
		var made := maxf(float(n["need"]), 0.001)
		var clean := 0.0
		for f in GridWindow.CLEAN:
			clean += float(by[f])
		var lost := float(n["lost_lines"]) + float(n["lost_town"])
		_tiles.set_tiles([
			{"caption": "The town uses now", "value": GridWindow.kw(n["load"]), "tip": "All its homes, workplaces and street lights together."},
			{"caption": "Lost on the way", "value": GridWindow.kw(lost), "tip": "Heat in the high-voltage lines and in the town's own wires."},
			{"caption": "Power plants make", "value": GridWindow.kw(n["need"]), "tip": "What the town uses and what is lost."},
			{"caption": "From water, wind and sun", "value": UiText.pct(clean / made)}])
		var d0 := floorf(float(n["abs_h"]) / 24.0)
		var key := "%d %d %d" % [int(d0), grid.cut_count(), grid.feeders.size()]
		if key != _key:
			_key = key
			var rows := grid.day(n["abs_h"])
			chart.set_day(rows)
			_totals(rows)
			_fill(rows)
		chart.set_now(fposmod(float(n["abs_h"]), 24.0))
		if chart.hover < 0:
			_say(-1)
		_update_rows()

	func _totals(rows: Array) -> void:
		var sum := {}
		var all := 0.0
		for r: Dictionary in rows:
			for f: String in r["by"]:
				sum[f] = float(sum.get(f, 0.0)) + float(r["by"][f])
				all += float(r["by"][f])
		for f: String in _cells:
			var v := float(sum.get(f, 0.0))
			var l: Label = _cells[f]
			l.text = "%s %s" % [I18n.t(GridMix.LABELS[f]), UiText.pct(v / all) if all > 0.0 else "0 %"]
			l.tooltip_text = "%s over the day" % UiText.num(v * 1000.0, "Wh")

	## One hour in words: the one under the pointer, else this one.
	func _say(i: int) -> void:
		var r: Dictionary = grid.now if i < 0 else chart.rows[i]
		var parts := PackedStringArray()
		for f in GridWindow.STACK:
			var v := float(r["by"][f])
			if v >= float(r["need"]) * 0.005 and v > 0.0:
				parts.append("%s %s" % [I18n.t(GridMix.LABELS[f]).to_lower(), GridWindow.kw(v)])
		var when := "Now" if i < 0 else "%02d:00 to %02d:00" % [i, (i + 1) % 24]
		var s := "%s: %s, made by %s." % [when, GridWindow.kw(r["need"]), ", ".join(parts)]
		if float(r["held_back"]) > float(r["need"]) * 0.01:
			s += " Another %s of wind and sun was not needed." % GridWindow.kw(r["held_back"])
		_read.text = s

	func _fill(rows: Array) -> void:
		_source.text = "%s\n%s\n%s" % [
			"What makes the power is the %d average for %s (%s)%s." % [int(grid.mix["year"]), grid.mix["name"], grid.mix["source"],
				", picked by the nearest large town" if bool(grid.mix["near"]) else ""],
			"What the town uses is worked out from the floor space of its mapped buildings and the U.S. averages of the EIA. How it is spread over the day, and how the plants follow it, are estimates.",
			"There is no weather data for this place yet, so sun and wind are estimates too." if not rows.is_empty() and bool(rows[0]["at"]["guess"])
				else "Sun, wind and temperature are this place's weather."]
		for c in _list.get_children():
			_list.remove_child(c)
			c.queue_free()
		_rows = {}
		var ids: Array = grid.feeders.keys()
		ids.sort_custom(func(a: int, b: int) -> bool:
			return float(grid.now["feeders"].get(a, 0.0)) > float(grid.now["feeders"].get(b, 0.0)) \
				if grid.is_cut(a) == grid.is_cut(b) else grid.is_cut(a))
		var small := 0
		for f: int in ids:
			var o: Dictionary = grid.feeders[f]
			if int(o["homes"]) + int(o["works"]) + int(o["lights"]) == 0:
				continue
			if _rows.size() >= 60:
				small += 1
				continue
			_list.add_child(_row(f, o))
		if small > 0:
			_list.add_child(_text("and %s." % UiText.count(small, "smaller feeder"), UITheme.C_TEXT_M))

	func _row(f: int, o: Dictionary) -> Control:
		var row := HBoxContainer.new()
		row.name = "feeder_%d" % f
		row.add_theme_constant_override("separation", UITheme.SPACE_SM)
		var t := Label.new()
		t.text = "Underground" if f == 0 else "Feeder %d" % f
		t.custom_minimum_size.x = 110
		row.add_child(t)
		var what := PackedStringArray()
		for k: Array in [["homes", "home"], ["works", "workplace"], ["lights", "street light"]]:
			if int(o[k[0]]) > 0:
				what.append(UiText.count(int(o[k[0]]), k[1]))
		var w := _text(", ".join(what), UITheme.C_TEXT_S)
		w.autowrap_mode = TextServer.AUTOWRAP_OFF
		w.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		w.tooltip_text = "Buildings with no pole near them. Their wires are under the ground and not drawn." if f == 0 else w.text
		w.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(w)
		var p := Label.new()
		p.name = "power"
		p.custom_minimum_size.x = 90
		p.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		p.add_theme_font_override("font", UITheme.font("regular", true))
		row.add_child(p)
		var look := Button.new()
		look.name = "look_%d" % f
		look.text = "Look"
		look.tooltip_text = "See it from above."
		look.disabled = f == 0
		UITheme.style_button(look)
		look.pressed.connect(_look.bind(o["at"]))
		row.add_child(look)
		var cut := Button.new()
		cut.name = "cut_%d" % f
		cut.custom_minimum_size.x = 70
		cut.disabled = f == 0 or not o.has("head")
		UITheme.style_button(cut)
		cut.pressed.connect(func() -> void: grid.set_cut(f, not grid.is_cut(f)), CONNECT_DEFERRED)
		row.add_child(cut)
		_rows[f] = {"power": p, "cut": cut}
		return row

	func _update_rows() -> void:
		for f: int in _rows:
			var off := grid.is_cut(f)
			var p: Label = _rows[f]["power"]
			p.text = "No power" if off else GridWindow.kw(float(grid.now["feeders"].get(f, 0.0)))
			p.add_theme_color_override("font_color", UITheme.C_WARN if off else UITheme.C_TEXT)
			var b: Button = _rows[f]["cut"]
			b.text = "Join" if off else "Cut"
			b.tooltip_text = "Give this feeder its power back." if off else "Cut this feeder's power."
		_join.disabled = grid.cut_count() == 0

	func _look(at: Vector2) -> void:
		var main := grid.get_node_or_null("/root/Main")
		if main == null:
			main = get_tree().current_scene
		frame.close()
		if main != null and main.has_method("open_settlement_view"):
			main.call("open_settlement_view", at, 160.0)


## A day as 24 stacked columns: what made the power, hour by hour.
class DayChart:
	extends Control
	signal hovered(i: int)
	const LEFT := 58.0
	const BOTTOM := 20.0
	const TOP := 8.0
	const GAP := 2.0
	var rows: Array = []
	var hover := -1
	var _now := -1.0
	var _top := 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_exited.connect(_set_hover.bind(-1))

	func set_day(r: Array) -> void:
		rows = r
		var most := 0.0
		for d: Dictionary in r:
			most = maxf(most, float(d["need"]))
		_top = _round_up(most)
		_set_hover(-1)
		queue_redraw()

	func set_now(h: float) -> void:
		if absf(h - _now) > 0.02:
			_now = h
			queue_redraw()

	static func _round_up(v: float) -> float:
		if v <= 0.0:
			return 1.0
		var p := pow(10.0, floorf(log(v) / log(10.0)))
		for k: float in [1.0, 1.5, 2.0, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0]:
			if v <= k * p:
				return k * p
		return v

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseMotion:
			_set_hover(hour_at((e as InputEventMouseMotion).position.x))

	func hour_at(x: float) -> int:
		if rows.is_empty() or x < LEFT or x >= size.x:
			return -1
		return clampi(int((x - LEFT) / ((size.x - LEFT) / 24.0)), 0, 23)

	func column_middle(i: int) -> Vector2:
		return Vector2(LEFT + (float(i) + 0.5) * (size.x - LEFT) / 24.0, size.y * 0.5)

	func _set_hover(i: int) -> void:
		if i != hover:
			hover = i
			hovered.emit(i)
			queue_redraw()

	func _draw() -> void:
		var font := UITheme.font("regular", true)
		var h := size.y - BOTTOM - TOP
		var y0 := TOP + h
		for i in 3:
			var v := _top * float(i) / 2.0
			var y := y0 - h * float(i) / 2.0
			draw_line(Vector2(LEFT, y), Vector2(size.x, y), Color(UITheme.C_BORDER, 0.5), 1.0)
			draw_string(font, Vector2(0, y + 4), GridWindow.kw(v) if i > 0 else "0", HORIZONTAL_ALIGNMENT_RIGHT, LEFT - 8.0, UITheme.FONT_XS, UITheme.C_TEXT_S)
		var cw := (size.x - LEFT) / 24.0
		for i in rows.size():
			var x := LEFT + float(i) * cw
			if i == hover:
				draw_rect(Rect2(x, TOP, cw, h), Color(1, 1, 1, 0.06))
			var y := y0
			var by: Dictionary = rows[i]["by"]
			for f in GridWindow.STACK:
				var bh := h * float(by[f]) / _top
				if bh < 0.5:
					continue
				var c: Color = GridWindow.COLORS[f]
				draw_rect(Rect2(x + GAP, y - bh, cw - GAP * 2.0, maxf(bh - GAP, 1.0)), c if hover < 0 or i == hover else Color(c, 0.6))
				y -= bh
			if i % 3 == 0:
				draw_string(font, Vector2(x, size.y - 4), "%02d" % i, HORIZONTAL_ALIGNMENT_CENTER, cw, UITheme.FONT_XS, UITheme.C_TEXT_S)
		if _now >= 0.0:
			var nx := LEFT + _now * cw
			draw_line(Vector2(nx, TOP), Vector2(nx, y0), UITheme.C_TEXT, 1.0)
