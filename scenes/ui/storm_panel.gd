extends VBoxContainer
## The "Storms" section of Settings -> Extreme Weather (F-048 slice 3): choose a
## storm, see in one sentence what it does at the site, add it to the world and
## watch it go by. What can be chosen comes from StormEvent.KINDS (a kind's
## `params`), so a new kind needs no change here.
##
## Storms only count while extreme weather is on for the world; the banner at
## the top says so and switches it on.

## Called to switch extreme weather on the way the page's own box does.
var enable_cb := Callable()
## Called to close Settings (so "Watch it" shows the world).
var close_cb := Callable()

const LABELS := {
	"from_deg": "Comes from", "speed_ms": "Moves at", "peak_ms": "Peak wind", "radius_m": "Width",
	"rain_mmh": "Rain", "miss_m": "Misses by", "path_m": "Path length",
}
const KEYS_ID := {
	"from_deg": "storm_from", "speed_ms": "storm_speed", "peak_ms": "storm_peak",
	"radius_m": "storm_width", "rain_mmh": "storm_rain", "miss_m": "storm_pass", "path_m": "storm_path",
}
const TIPS := {
	"miss_m": "0 puts the middle of the storm over the site. Plus passes to the right of the way it is heading, minus to the left.",
	"radius_m": "How wide it is across. The strongest wind is in the middle.",
}

var _kind := "windstorm"
var _vals := {}
var _arrive_in := 3.0
var _banner: AlertBanner = null
var _enable_btn: Button = null
var _summary: Label = null
var _rows: Array = []
var _list_box: VBoxContainer = null
var _list_sig := ""
var _when_labels := {}
var _add_btn: Button = null
var _watch_btn: Button = null
var _tick := 0.0
var _params_box: VBoxContainer = null


func _ready() -> void:
	name = "StormPanel"
	add_theme_constant_override("separation", 6)
	add_child(SectionHeader.make("Storms", "wind"))
	_banner = AlertBanner.new()
	_banner.name = "storm_off_banner"
	add_child(_banner)
	_enable_btn = Button.new()
	_enable_btn.name = "storm_enable"
	_enable_btn.text = "Switch extreme weather on"
	_enable_btn.pressed.connect(_on_enable)
	add_child(_enable_btn)
	var kinds: Array = []
	for k: String in StormEvent.KINDS:
		kinds.append([k, str((StormEvent.KINDS[k] as Dictionary).get("label", k))])
	add_child(FormRow.option("Kind", kinds, _on_kind, "", "storm_kind"))
	_params_box = VBoxContainer.new()
	_params_box.add_theme_constant_override("separation", 4)
	add_child(_params_box)
	_summary = Label.new()
	_summary.name = "storm_summary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.custom_minimum_size = Vector2(380, 0)
	_summary.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_summary.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	add_child(_summary)
	var br := HBoxContainer.new()
	br.add_theme_constant_override("separation", 8)
	_add_btn = Button.new()
	_add_btn.name = "storm_add"
	_add_btn.text = "Add this storm"
	_add_btn.pressed.connect(func() -> void: add_current(false))
	br.add_child(_add_btn)
	_watch_btn = Button.new()
	_watch_btn.name = "storm_add_watch"
	_watch_btn.text = "Add and watch"
	_watch_btn.pressed.connect(func() -> void: add_current(true))
	br.add_child(_watch_btn)
	add_child(br)
	add_child(SectionHeader.make("This world's storms"))
	_list_box = VBoxContainer.new()
	_list_box.name = "storm_list"
	_list_box.add_theme_constant_override("separation", 3)
	add_child(_list_box)
	_build_params()
	visibility_changed.connect(refresh)
	refresh()
	# The real storms block (F-048 slice 10): real tornadoes and hurricanes, here or moved here.
	var rs := RealStormsPanel.new()
	rs.host = self
	add_child(rs)
	# The wildfire block (F-048 slice 8a) lives in its own file, under the storms.
	var wf := (load("res://scenes/ui/wildfire_panel.gd") as GDScript).new() as VBoxContainer
	wf.set("host", self)
	add_child(wf)
	# And the flood block (F-048 slice 9).
	var fl := FloodPanel.new()
	fl.host = self
	add_child(fl)
	# The solar storm block (F-048 slice 13): Kp, the aurora and the grid.
	var ss := SolarStormPanel.new()
	ss.host = self
	add_child(ss)
	# Storms to come (F-048 slice 11): the disasters the site's own records say will come.
	var sc := StormsToComePanel.new()
	sc.host = self
	add_child(sc)


func _process(delta: float) -> void:
	_tick += delta
	if _tick < 0.5 or not is_visible_in_tree():
		return
	_tick = 0.0
	refresh()


## --- what the player chooses ---------------------------------------------------

func _main() -> Node:
	var t := get_tree()
	if t == null:
		return null
	var cs := t.current_scene
	if cs != null and cs.has_method("push_clock_claim"):
		return cs
	return t.root.get_node_or_null("Main")


func _xw() -> Node:
	return get_node_or_null("/root/ExtremeWeather")


func _enabled() -> bool:
	var xw := _xw()
	return xw != null and bool(xw.call("is_enabled"))


func _site() -> Vector2:
	return SiteCentre.xz(_main())


func _now_h() -> float:
	var m := _main()
	return float(m.call("get_absolute_hours")) if m != null else 0.0


## Display unit of a choice: {f (display = internal x f), unit, step}.
## `p` = the choice's [least, most, ...]: a choice whose range is under 10 km is shown in metres / feet.
static func disp(key: String, p: Array = [], as_radius: bool = false) -> Dictionary:
	var metric := UnitsPref.metric()
	if p.size() >= 3 and key in ["radius_m", "miss_m", "path_m"] and maxf(absf(float(p[0])), absf(float(p[1]))) <= 10000.0:
		var m := (2.0 if key == "radius_m" else 1.0) * (1.0 if metric else 3.28084)
		return {"f": m, "unit": " m" if metric else " ft", "step": maxf(1.0, snappedf(float(p[2]) * m, 1.0))}
	match key:
		"from_deg":
			return {"f": 1.0, "unit": "°", "step": 5.0}
		"speed_ms", "peak_ms":
			return {"f": 3.6 if metric else 2.23694, "unit": " km/h" if metric else " mph", "step": 1.0}
		"radius_m":
			# Shown as the width across (twice the radius), unless the kind's own number is a radius
			# (a hurricane's eyewall radius, tens of km: whole km / mi steps).
			var k2 := 1.0 if as_radius else 2.0
			return {"f": k2 / 1000.0 if metric else k2 / 1609.344, "unit": " km" if metric else " mi", "step": 1.0}
		"miss_m":
			return {"f": 1.0 / 1000.0 if metric else 1.0 / 1609.344, "unit": " km" if metric else " mi", "step": 1.0}
	return {"f": 1.0, "unit": " mm/h", "step": 1.0}


func _build_params() -> void:
	for c in _params_box.get_children():
		_params_box.remove_child(c)
		c.queue_free()
	var row: Dictionary = StormEvent.KINDS.get(_kind, {})
	var params: Dictionary = row.get("params", {})
	_vals = StormPlan.defaults(_kind)
	for k: String in params:
		var p: Array = params[k]
		var d := disp(k, p, bool(row.get("show_radius", false)))
		var f := float(d["f"])
		# Whole steps of the player's unit, or the slider reads 41 where the sentence says 40.
		var lo := snappedf(float(p[0]) * f, float(d["step"]))
		var hi := snappedf(float(p[1]) * f, float(d["step"]))
		var tip := str((row.get("tips", {}) as Dictionary).get(k, TIPS.get(k, "")))
		var lab := str((row.get("labels", {}) as Dictionary).get(k, LABELS.get(k, k)))
		var r := FormRow.slider(I18n.t(lab), minf(lo, hi), maxf(lo, hi),
			float(_vals[k]) * f, float(d["step"]), str(d["unit"]),
			func(v: float) -> void: _set_val(k, v / f), tip, str(KEYS_ID.get(k, "storm_" + k)))
		_params_box.add_child(r)
	var arrive := FormRow.slider("Arrives in", 0.0, 240.0, _arrive_in, 0.5, " h",
		func(v: float) -> void:
			_arrive_in = v
			_update_summary(), "Hours from the clock until the middle of the storm is nearest the site.",
		"storm_arrive")
	_params_box.add_child(arrive)


func _set_val(key: String, internal: float) -> void:
	_vals[key] = internal
	_update_summary()


func _on_kind(meta: Variant) -> void:
	_kind = str(meta)
	_build_params()
	_update_summary()


## The choices as StormPlan.make wants them.
func choices() -> Dictionary:
	var c := _vals.duplicate()
	c["kind"] = _kind
	c["arrives_abs_h"] = _now_h() + _arrive_in
	var m := _main()
	if m != null and m.get("latitude") != null:
		c["lat"] = float(m.get("latitude"))
	return c


func preview() -> Dictionary:
	return StormPlan.make(choices(), _site())


func summary_text() -> String:
	return _summary.text if _summary != null else ""


func _update_summary() -> void:
	if _summary == null:
		return
	var ev := preview()
	var t := StormPlan.words(ev, _site())
	if _summary.text != t:
		_summary.text = t


## Adds the storm the choices describe. Returns the record kept ({} = refused).
func add_current(watch_it: bool) -> Dictionary:
	var xw := _xw()
	var ev := preview()
	if xw == null or ev.is_empty():
		return {}
	var kept: Dictionary = xw.call("add_storm_event", ev)
	if kept.is_empty():
		_toast("Could not add that storm (the world has too many).", 2)
		return {}
	_toast(I18n.f("{name} added.", {"name": str(kept.get("label", ""))}), 0)
	refresh()
	if watch_it:
		watch(str(kept["id"]))
	return kept


func watch(id: String) -> void:
	var m := _main()
	var xw := _xw()
	if m == null or xw == null:
		return
	if not _enabled():
		_toast("Switch extreme weather on first: storms only count while it is on.", 1)
		return
	for e in xw.call("storm_events") as Array:
		if str((e as Dictionary)["id"]) == id:
			var why := StormWatch.start(m, e as Dictionary, _site())
			if why.is_empty():
				if close_cb.is_valid():
					close_cb.call()
			else:
				_toast(why, 1)
			return


func go_to(id: String) -> void:
	var m := _main()
	var xw := _xw()
	if m == null or xw == null:
		return
	for e in xw.call("storm_events") as Array:
		if str((e as Dictionary)["id"]) == id:
			var w := StormPlan.watch(e as Dictionary, _site())
			if not w.is_empty():
				m.call("set_absolute_hours", float(w["start_h"]))
			return


func remove(id: String) -> void:
	var xw := _xw()
	if xw != null and bool(xw.call("remove_storm_event", id)):
		var o := StormSwathOverlay.find(_main())
		if o != null and o.storm_id == id:
			StormSwathOverlay.hide_for(_main())
		refresh()


## The "Strongest wind" map of a storm on the ground round the site (one at a time).
func toggle_map(id: String, on: bool) -> void:
	var m := _main()
	var xw := _xw()
	if m == null or xw == null:
		return
	if not on:
		StormSwathOverlay.hide_for(m)
		return
	for e in xw.call("storm_events") as Array:
		if str((e as Dictionary)["id"]) == id:
			StormSwathOverlay.show_for(m, e as Dictionary, _site())
			return


## The id of the storm whose map is up ("" = none).
func map_shown() -> String:
	var o := StormSwathOverlay.find(_main())
	return o.storm_id if o != null else ""


func _on_enable() -> void:
	if enable_cb.is_valid():
		enable_cb.call()
	refresh()


func _toast(msg: String, level: int) -> void:
	var m := _main()
	if m != null and m.has_method("show_toast"):
		m.call("show_toast", msg, level, 4.0)


## --- the list ----------------------------------------------------------------

func storm_ids() -> Array:
	var out: Array = []
	var xw := _xw()
	if xw != null:
		for e in xw.call("storm_events") as Array:
			out.append(str((e as Dictionary)["id"]))
	return out


func refresh() -> void:
	if _banner == null:
		return
	var on := _enabled()
	if on:
		_banner.clear()
	else:
		_banner.show_alert(AlertBanner.WARN, I18n.t("Extreme weather is off for this world: storms only count while it is on."))
	_enable_btn.visible = not on
	_update_summary()
	var xw := _xw()
	var events: Array = xw.call("storm_events") if xw != null else []
	var site := _site()
	var sig := str(hash(events))
	# The ones Storms to come made are not listed one by one (there can be dozens): a line says so.
	var mine: Array = events.filter(func(e: Dictionary) -> bool: return str(e.get("source", "")) != "generated")
	if sig != _list_sig:
		_list_sig = sig
		_rebuild_list(mine, events.size() - mine.size())
	var sums := StormPlan.summaries(mine, site)
	var now := _now_h()
	for e in mine:
		var id := str((e as Dictionary)["id"])
		var l: Label = _when_labels.get(id)
		if l != null:
			l.text = _when_text(sums.get(id, {}), now)


func _when_text(s: Dictionary, now: float) -> String:
	if s.is_empty():
		return ""
	if not bool(s["hits"]):
		return I18n.f("misses, nearest {a}", {"a": StormPlan.clock_text(float(s["closest_h"]))})
	var a := float(s["first_h"])
	var b := float(s["last_h"])
	var span := "%s–%s" % [StormPlan.clock_text(a), StormPlan.clock_text(b)]
	if now > b:
		return I18n.f("{span}, passed", {"span": span})
	if now >= a:
		return I18n.f("{span}, now", {"span": span})
	var ahead := a - now
	var when := UiText.duration(ahead) if ahead < 48.0 else UiText.count(int(ahead / 24.0), "day")
	return I18n.f("{span}, in {when}", {"span": span, "when": when})


func _rebuild_list(events: Array, generated := 0) -> void:
	_when_labels.clear()
	for c in _list_box.get_children():
		_list_box.remove_child(c)
		c.queue_free()
	if generated > 0:
		var gl := Label.new()
		gl.name = "storm_generated_note"
		gl.text = I18n.f("{n} more were made by Storms to come (below).", {"n": generated})
		gl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		gl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		_list_box.add_child(gl)
	if events.is_empty():
		if generated == 0:
			_list_box.add_child(EmptyState.row("wind", "No storms yet."))
		return
	for e in events:
		var ev := e as Dictionary
		var id := str(ev["id"])
		var row := HBoxContainer.new()
		row.name = "storm_row_" + id
		row.add_theme_constant_override("separation", 6)
		var name_l := Label.new()
		name_l.text = str(ev.get("label", id))
		name_l.custom_minimum_size = Vector2(110, 0)
		name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(name_l)
		var when := Label.new()
		when.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		when.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		when.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		when.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		_when_labels[id] = when
		row.add_child(when)
		for spec in [["storm_watch_", "Watch", func() -> void: watch(id)],
				["storm_goto_", "Go to", func() -> void: go_to(id)]]:
			var b := Button.new()
			b.name = str(spec[0]) + id
			b.text = str(spec[1])
			b.pressed.connect(spec[2] as Callable)
			row.add_child(b)
		var mp := Button.new()
		mp.name = "storm_map_" + id
		mp.text = "Strongest wind"
		mp.toggle_mode = true
		mp.tooltip_text = "Shows the strongest gust every spot round the site feels."
		mp.button_pressed = map_shown() == id
		mp.toggled.connect(func(on: bool) -> void: toggle_map(id, on))
		# A line of storms is strong everywhere at once (and slow to map): only a storm with a core.
		mp.visible = StormEvent.has_core(str(ev.get("kind", "")))
		row.add_child(mp)
		var rm := IconButton.make("trash-2", "Remove this storm", func() -> void: remove(id))
		rm.name = "storm_remove_" + id
		row.add_child(rm)
		_list_box.add_child(row)
