class_name StormsToComePanel
extends VBoxContainer
## The "Storms to come" block of the Storms section (F-048 slice 11): the tornadoes, hurricanes,
## derechos, cloudbursts, floods and wildfires this place's own records say will come, how often, and
## a button that makes them for the next few years. They go into the world's three lists
## (ExtremeWeather.add_generated), so the timeline band, Watch and Remove all work as for any other
## storm, and "Clear them" takes back only these (never the player's own or a real storm).
## Nothing is saved here: what was made IS in the world's lists. Controls are named sc_*.

const YEARS := [1, 5, 10, 25]
## How many of the next ones are listed.
const NEXT := 6
const SENTENCES := {
	"tornado": "A tornado within {d}",
	"hurricane": "Gales from a tropical storm or hurricane",
	"squall_line": "A derecho",
	"cloudburst": "A cloudburst",
	"flood": "A flood",
	"wildfire": "A wildfire near the site",
	"solar_storm": "A solar storm of G4 or more",
}
const NAMES := {"tornado": "tornado", "hurricane": "hurricane", "squall_line": "derecho", "cloudburst": "cloudburst",
	"flood": "flood", "wildfire": "wildfire", "solar_storm": "solar storm"}
const PLURALS := {"tornado": "tornadoes", "hurricane": "hurricanes", "squall_line": "derechos", "cloudburst": "cloudbursts",
	"flood": "floods", "wildfire": "wildfires", "solar_storm": "solar storms"}

var host: Control = null

var _times := 1.0
var _years := 10
var _felt := true
var _seed := 0
var _rates := {}
var _rates_key := ""
var _rate_box: VBoxContainer = null
var _result: Label = null
var _next_box: VBoxContainer = null
var _next_sig := ""
var _make_btn: Button = null
var _other_btn: Button = null
var _clear_btn: Button = null
var _result_text := ""
var _last := {}
var _tick := 0.0
## Milliseconds the last make() took (for checks).
var make_ms := 0.0


func _ready() -> void:
	name = "StormsToComePanel"
	add_theme_constant_override("separation", 6)
	add_child(SectionHeader.make("Storms to come", "wind"))
	_rate_box = VBoxContainer.new()
	_rate_box.name = "sc_rates"
	_rate_box.add_theme_constant_override("separation", 2)
	add_child(_rate_box)
	add_child(FormRow.slider("How often", 1.0, StormGenerator.TIMES_CAP, _times, 1.0, "x",
		func(v: float) -> void: _times = v,
		"1x is how often they really come here. Higher makes more of them in the same years.", "sc_often"))
	var opts: Array = []
	for y: int in YEARS:
		opts.append([y, UiText.count(float(y), "year")])
	var yr := FormRow.option("For the next", opts, func(m: Variant) -> void: _years = int(m), "", "sc_years")
	(yr.control as OptionButton).select(YEARS.find(_years))
	add_child(yr)
	var fr := FormRow.check("", "Only ones you can see or feel here", func(on: bool) -> void: _felt = on,
		"Leaves out the ones that pass too far away to change the weather here.", "sc_felt")
	(fr.control as CheckBox).button_pressed = _felt
	add_child(fr)
	var br := HBoxContainer.new()
	br.add_theme_constant_override("separation", 8)
	_make_btn = Button.new()
	_make_btn.name = "sc_make"
	_make_btn.text = I18n.t("Make them")
	_make_btn.tooltip_text = I18n.t("Adds them to this world, replacing the ones made before. Your own storms stay.")
	_make_btn.pressed.connect(func() -> void: make())
	br.add_child(_make_btn)
	_other_btn = Button.new()
	_other_btn.name = "sc_other"
	_other_btn.text = I18n.t("Other storms")
	_other_btn.tooltip_text = I18n.t("The same rates, a different draw of years and storms.")
	_other_btn.pressed.connect(func() -> void: other())
	br.add_child(_other_btn)
	_clear_btn = Button.new()
	_clear_btn.name = "sc_clear"
	_clear_btn.text = I18n.t("Clear them")
	_clear_btn.pressed.connect(func() -> void: clear())
	br.add_child(_clear_btn)
	add_child(br)
	_result = Label.new()
	_result.name = "sc_result"
	_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_result.custom_minimum_size = Vector2(380, 0)
	_result.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_result.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	add_child(_result)
	_next_box = VBoxContainer.new()
	_next_box.name = "sc_next"
	_next_box.add_theme_constant_override("separation", 4)
	add_child(_next_box)
	visibility_changed.connect(_refresh_rates)
	_refresh_rates()
	_show_made()


func _process(delta: float) -> void:
	_tick += delta
	if _tick < 1.0 or not is_visible_in_tree():
		return
	_tick = 0.0
	_refresh_rates()
	_refresh_next()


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


func _site_ll() -> Dictionary:
	var m := _main()
	if m == null or m.get("latitude") == null:
		return {}
	return {"lat": float(m.get("latitude")), "lon": float(m.get("longitude"))}


func _now_h() -> float:
	var m := _main()
	return float(m.call("get_absolute_hours")) if m != null else 0.0


func _clock() -> CelestialClock:
	var m := _main()
	var c: Variant = m.get("clock") if m != null else null
	return c as CelestialClock if c is CelestialClock else null


## The rate of every kind at this place (worked out again when the place or the warning history changes).
func rates() -> Dictionary:
	var ll := _site_ll()
	if ll.is_empty():
		return {}
	var xw := _xw()
	var profile: Dictionary = xw.call("risk_profile") if xw != null else {}
	var key := "%.3f|%.3f|%d" % [float(ll["lat"]), float(ll["lon"]), hash(profile)]
	if key != _rates_key:
		_rates_key = key
		_rates = StormRates.rates(float(ll["lat"]), float(ll["lon"]), profile)
		_fill_rates()
	return _rates


func _refresh_rates() -> void:
	if _rate_box == null or not is_visible_in_tree():
		return
	rates()


## "about once in 19 years" / "about 2.4 times a year".
static func frequency(per_year: float) -> String:
	if per_year >= 1.5:
		return I18n.f("about {n} times a year", {"n": "%.1f" % per_year})
	var every := 1.0 / per_year
	if every < 1.5:
		return I18n.t("about once a year")
	return I18n.f("about once in {n} years", {"n": roundi(every)})


func _fill_rates() -> void:
	for c in _rate_box.get_children():
		_rate_box.remove_child(c)
		c.queue_free()
	var none: Array = []
	for k: String in StormRates.KINDS:
		var r: Dictionary = _rates.get(k, {})
		if r.is_empty():
			continue
		if bool(r["known"]) and float(r["per_year"]) > 0.0:
			var l := Label.new()
			l.name = "sc_rate_" + k
			l.text = I18n.f("{what}: {freq}", {"what": I18n.f(str(SENTENCES[k]), {"d": UnitsPref.dist_m(StormRates.NEAR_KM * 1000.0)}),
				"freq": frequency(float(r["per_year"]))})
			l.tooltip_text = str(r["why"])
			l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
			_rate_box.add_child(l)
		else:
			none.append(I18n.t(str(NAMES[k])))
	if not none.is_empty():
		var nl := Label.new()
		nl.name = "sc_none"
		nl.text = I18n.f("No records here for: {list}", {"list": ", ".join(PackedStringArray(none))})
		nl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		nl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		var tip: Array = []
		for k: String in StormRates.KINDS:
			var r2: Dictionary = _rates.get(k, {})
			if not r2.is_empty() and not (bool(r2["known"]) and float(r2["per_year"]) > 0.0):
				tip.append(str(r2["why"]))
		nl.tooltip_text = "\n".join(PackedStringArray(tip))
		_rate_box.add_child(nl)


## Makes them: the storms, fires and floods of the next `_years` years, put in the world. Returns
## {added, left_out, ...} from the director ({} when nothing could be made).
func make() -> Dictionary:
	var ll := _site_ll()
	var xw := _xw()
	var m := _main()
	if ll.is_empty() or xw == null or m == null:
		return {}
	var t0 := Time.get_ticks_usec()
	var rt := rates()
	var site := {"lat": float(ll["lat"]), "lon": float(ll["lon"]), "xz": SiteCentre.xz(m)}
	var room: Dictionary = xw.call("generated_room")
	var clock := _clock()
	var opts := {"times": _times, "seed": _seed, "felt_only": _felt, "room": room}
	if clock != null:
		opts["clock"] = clock
	var plan := StormGenerator.plan(site, rt, _now_h(), float(_years), opts)
	var res: Dictionary = xw.call("add_generated", plan["events"])
	res["left_out"] = int(res["left_out"]) + int(plan["left_out"])
	make_ms = float(Time.get_ticks_usec() - t0) / 1000.0
	_last = {"res": res, "events": plan["events"], "years": _years}
	_show_made()
	return res


## A new draw of the same rates, made at once.
func other() -> Dictionary:
	_seed += 1
	return make()


## Takes the made ones out of the world. How many went.
func clear() -> int:
	var xw := _xw()
	if xw == null:
		return 0
	var n := int(xw.call("clear_generated"))
	_last = {}
	_refresh_next()
	_result_text = I18n.f("Cleared {n}.", {"n": n}) if n > 0 else I18n.t("Nothing made here to clear.")
	if _result != null:
		_result.text = _result_text
	return n


## The made ones still ahead of the clock, soonest first: [{id, label, at_h, go_h}].
func next_ones() -> Array:
	var out: Array = []
	var xw := _xw()
	if xw == null:
		return out
	var now := _now_h()
	for e: Dictionary in xw.call("storm_events"):
		if str(e.get("source", "")) == "generated" and StormEvent.end_h(e) > now:
			out.append({"id": str(e["id"]), "label": str(e["label"]), "at_h": StormEvent.start_h(e), "ev": e})
	for e: Dictionary in xw.call("wildfires"):
		if str(e.get("source", "")) == "generated" and WildfireEvent.end_h(e) > now:
			out.append({"id": str(e["id"]), "label": str(e["label"]), "at_h": WildfireEvent.start_h(e), "go_h": WildfireEvent.start_h(e) - WildfirePlan.WATCH_LEAD_H})
	for e: Dictionary in xw.call("floods"):
		if str(e.get("source", "")) == "generated" and FloodEvent.end_h(e) > now:
			out.append({"id": str(e["id"]), "label": str(e["label"]), "at_h": FloodEvent.start_h(e), "go_h": FloodEvent.start_h(e) - FloodPlan.WATCH_LEAD_H})
	for e: Dictionary in xw.call("solar_storms"):
		if str(e.get("source", "")) == "generated" and SolarStormEvent.end_h(e) > now:
			out.append({"id": str(e["id"]), "label": str(e["label"]), "at_h": SolarStormEvent.start_h(e), "go_h": SolarStormEvent.start_h(e) - SolarStormPlan.WATCH_LEAD_H})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["at_h"]) < float(b["at_h"]))
	return out.slice(0, NEXT)


func _refresh_next() -> void:
	if _next_box == null:
		return
	var rows := next_ones()
	var sig := ""
	for r: Dictionary in rows:
		sig += "%s|%.2f;" % [str(r["id"]), float(r["at_h"])]
	if sig == _next_sig:
		return
	_next_sig = sig
	for c in _next_box.get_children():
		_next_box.remove_child(c)
		c.queue_free()
	var clock := _clock()
	for r: Dictionary in rows:
		var line := HBoxContainer.new()
		var l := Label.new()
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.text = str(r["label"]) + ("" if clock == null else "  -  " + SiteTime.format_abs(clock, float(r["at_h"])).left(10))
		l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		line.add_child(l)
		var b := Button.new()
		b.name = "sc_go"
		b.text = I18n.t("Go to")
		b.tooltip_text = I18n.t("Moves the clock to just before it.")
		b.pressed.connect(_go_to.bind(r))
		line.add_child(b)
		_next_box.add_child(line)


func _go_to(r: Dictionary) -> void:
	var m := _main()
	if m == null:
		return
	var h := float(r.get("go_h", r["at_h"]))
	if r.has("ev"):
		var w := StormPlan.watch(r["ev"], SiteCentre.xz(m))
		if not w.is_empty():
			h = float(w["start_h"])
	m.call("set_absolute_hours", h)


func result_text() -> String:
	return _result_text


## What the last make() made, in a sentence or two.
func _show_made() -> void:
	if _result == null:
		return
	_refresh_next()
	if _last.is_empty():
		_result_text = ""
		_result.text = ""
		return
	var res: Dictionary = _last["res"]
	var events: Array = _last["events"]
	if int(res["added"]) == 0:
		_result_text = I18n.t("Nothing came in those years. Try more years or a higher setting.")
		_result.text = _result_text
		return
	# Only what the director kept (its lists may have been full).
	var counts := {}
	var taken := {"storm": int(res["storm"]), "wildfire": int(res["wildfire"]), "flood": int(res["flood"]), "solar": int(res["solar"])}
	for e: Dictionary in events:
		var t := str(e["type"])
		if int(taken[t]) <= 0:
			continue
		taken[t] = int(taken[t]) - 1
		counts[e["kind"]] = int(counts.get(e["kind"], 0)) + 1
	var parts: Array = []
	for k: String in StormRates.KINDS:
		if counts.has(k):
			parts.append(UiText.count(float(counts[k]), I18n.t(str(NAMES[k])), I18n.t(str(PLURALS[k]))))
	var text := I18n.f("{list} over {y}.", {"list": ", ".join(PackedStringArray(parts)),
		"y": UiText.count(float(_last["years"]), "year")})
	if int(res["left_out"]) > 0:
		text += " " + I18n.f("{n} more did not fit in the world's lists.", {"n": int(res["left_out"])})
	var xw := _xw()
	if xw != null and not bool(xw.call("is_enabled")):
		text += " " + I18n.t("Extreme weather is off for this world: they only count while it is on.")
	_result_text = text
	_result.text = text
