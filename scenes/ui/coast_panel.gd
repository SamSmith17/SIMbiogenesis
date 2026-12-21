extends VBoxContainer

## "Sea and tides" block of Terrain options (F-005): whether the sea is
## drawn, where its tide comes from, how it is tied to the ground model, the
## calibration, and the next high and low waters. All state lives in the
## loader's SeaLevelService; this only reads and asks. 260 px wide like the
## rest of the column, so every label wraps.

const SOURCE_LABELS := {
	"auto": "Automatic (NOAA station, else marine model)",
	"coops": "NOAA tide station only",
	"openmeteo": "Open-Meteo marine model",
	"none": "No tide (mean sea level)",
}
const TIER_WORDS := {
	"measured": "measured", "estimated": "estimated", "modelled": "modelled",
	"schematic": "schematic", "none": "none",
}

var _loader: Node = null
var _svc: SeaLevelService = null
var _on_cb: CheckBox = null
var _src_opt: OptionButton = null
var _status_lbl: Label = null
var _level_lbl: Label = null
var _next_lbl: Label = null
var _cal_spin: SpinBox = null
var _cal_here: Button = null
var _cal_reset: Button = null
var _seabed_cb: CheckBox = null
var _seabed_lbl: Label = null
var _surge_cb: CheckBox = null
var _surge_lbl: Label = null
var _waves_cb: CheckBox = null
var _waves_lbl: Label = null
var _trend_cb: CheckBox = null
var _slr_opt: OptionButton = null
var _slr_ids: Array = []
var _slr_follow: CheckBox = null
var _slr_year: SpinBox = null
var _slr_lbl: Label = null
var _king_tick := 0.0
var _king: Dictionary = {}
var _poll := 0.0
var _src_keys: Array = []


func _ready() -> void:
	add_theme_constant_override("separation", 4)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var title := Label.new()
	title.text = "Sea and tides"
	title.clip_text = true
	title.tooltip_text = ("A sea at the predicted tide, from the nearest NOAA tide station "
		+ "(or a marine model abroad). It follows the clock: scrub the timeline and the tide moves.")
	add_child(title)
	_on_cb = CheckBox.new()
	_on_cb.text = "Draw the sea"
	_on_cb.tooltip_text = "Draw the ocean at the tide's level wherever the map has sea"
	_on_cb.toggled.connect(func(on: bool) -> void:
		if _svc != null:
			_svc.set_enabled(on))
	add_child(_on_cb)
	_src_opt = OptionButton.new()
	_src_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_src_opt.fit_to_longest_item = false
	_src_opt.clip_text = true
	_src_opt.tooltip_text = "Where the tide comes from"
	for k in SOURCE_LABELS:
		_src_opt.add_item(str(SOURCE_LABELS[k]))
		_src_keys.append(k)
	_src_opt.item_selected.connect(func(i: int) -> void:
		if _svc != null and i >= 0 and i < _src_keys.size():
			_svc.set_source(str(_src_keys[i])))
	add_child(_src_opt)
	_status_lbl = _small_label()
	add_child(_status_lbl)
	_level_lbl = _small_label()
	add_child(_level_lbl)
	_next_lbl = _small_label()
	add_child(_next_lbl)
	_surge_cb = CheckBox.new()
	_surge_cb.text = "Storm surge"
	_surge_cb.tooltip_text = ("Add what the tide does not explain: at a NOAA station the gauge's own "
		+ "observed water level, elsewhere the sea's response to air pressure (1 cm per hPa; no wind "
		+ "setup, so it underestimates hurricanes)")
	_surge_cb.toggled.connect(func(on: bool) -> void:
		if _svc != null:
			_svc.set_surge(on))
	add_child(_surge_cb)
	_surge_lbl = _small_label()
	add_child(_surge_lbl)
	_waves_cb = CheckBox.new()
	_waves_cb.text = "Waves"
	_waves_cb.tooltip_text = ("Draw the sea state near you: swell and wind waves from the Open-Meteo "
		+ "marine model, steepening and breaking as the water gets shallow")
	_waves_cb.toggled.connect(func(on: bool) -> void:
		if _svc != null:
			_svc.set_waves(on))
	add_child(_waves_cb)
	_waves_lbl = _small_label()
	add_child(_waves_lbl)
	_build_slr()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	var cl := Label.new()
	cl.text = "Calibration"
	cl.tooltip_text = "Metres added to the predicted level (move the whole tide up or down)"
	row.add_child(cl)
	_cal_spin = SpinBox.new()
	_cal_spin.min_value = -5.0
	_cal_spin.max_value = 5.0
	_cal_spin.step = 0.01
	_cal_spin.suffix = "m"
	_cal_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cal_spin.value_changed.connect(func(v: float) -> void:
		if _svc != null and not is_equal_approx(v, _svc.calibration_m()):
			_svc.set_calibration_m(v))
	row.add_child(_cal_spin)
	add_child(row)
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 4)
	_cal_here = Button.new()
	_cal_here.text = "High tide line here"
	_cal_here.tooltip_text = ("Stand on the wet / dry line a high tide leaves (the wrack line, the "
		+ "top of the wet sand) and press: the calibration puts mean higher high water there")
	_cal_here.pressed.connect(_on_cal_here)
	_cal_here.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row2.add_child(_cal_here)
	_cal_reset = Button.new()
	_cal_reset.text = "Reset"
	_cal_reset.tooltip_text = "Back to the predicted level"
	_cal_reset.pressed.connect(func() -> void:
		if _svc != null:
			_svc.set_calibration_m(0.0))
	row2.add_child(_cal_reset)
	add_child(row2)
	_seabed_cb = CheckBox.new()
	_seabed_cb.text = "Seabed under a flat sea"
	_seabed_cb.tooltip_text = ("Most elevation models flatten the sea at 0 m, so low tide has no "
		+ "ground to show. This draws a sloping seabed there (takes effect when the world next loads)")
	_seabed_cb.toggled.connect(func(on: bool) -> void:
		if _svc != null:
			_svc.set_seabed(on))
	add_child(_seabed_cb)
	_seabed_lbl = _small_label()
	add_child(_seabed_lbl)
	add_child(HSeparator.new())
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree():
			_refresh())


func _small_label() -> Label:
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	l.modulate = Color(1, 1, 1, 0.75)
	return l


func bind(loader: Node) -> void:
	_loader = loader
	_svc = null
	_refresh()


func _service() -> SeaLevelService:
	if _svc == null and _loader != null and _loader.has_method("coast"):
		_svc = _loader.call("coast")
		if _svc != null and not _svc.changed.is_connected(_refresh):
			_svc.changed.connect(_refresh)
	return _svc


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_poll += delta
	if _poll >= 0.5:
		_poll = 0.0
		_refresh_labels()


func _refresh() -> void:
	var s := _service()
	if s == null or _on_cb == null:
		return
	_on_cb.set_block_signals(true)
	_on_cb.button_pressed = s.enabled()
	_on_cb.set_block_signals(false)
	_src_opt.set_block_signals(true)
	_src_opt.select(maxi(_src_keys.find(s.source_choice()), 0))
	_src_opt.set_block_signals(false)
	_cal_spin.set_block_signals(true)
	_cal_spin.value = s.calibration_m()
	_cal_spin.set_block_signals(false)
	_seabed_cb.set_block_signals(true)
	_seabed_cb.button_pressed = s.seabed_enabled()
	_seabed_cb.set_block_signals(false)
	_surge_cb.set_block_signals(true)
	_surge_cb.button_pressed = s.surge_enabled()
	_surge_cb.set_block_signals(false)
	_waves_cb.set_block_signals(true)
	_waves_cb.button_pressed = s.waves_enabled()
	_waves_cb.set_block_signals(false)
	_refresh_slr(s)
	_king_tick = 0.0
	_refresh_labels()


func _refresh_labels() -> void:
	var s := _service()
	if s == null:
		return
	var st := s.status()
	var on := s.enabled()
	_src_opt.disabled = not on
	_cal_spin.editable = on and bool(st["active"])
	_cal_here.disabled = not (on and bool(st["active"]))
	if not bool(st["sea"]):
		_status_lbl.text = "No sea on this map (no ocean reaches its edge at sea level)."
		_level_lbl.text = ""
		_next_lbl.text = ""
		_seabed_lbl.text = ""
		_surge_lbl.text = ""
		_waves_lbl.text = ""
		return
	if not on:
		_status_lbl.text = "Off: the sea is drawn as the elevation model has it."
		_level_lbl.text = ""
		_next_lbl.text = ""
		_seabed_lbl.text = ""
		_surge_lbl.text = ""
		_waves_lbl.text = ""
		return
	var t := ""
	match str(st["source"]):
		"coops":
			var stn: Dictionary = st["station"]
			t = I18n.f("Tide from NOAA station {id} {name}, {km} away", {"id": str(stn.get("id", "")),
				"name": str(stn.get("name", "")), "km": UiText.num(float(stn.get("km", 0.0)) * 1000.0, "m", 2)})
		"openmeteo":
			t = I18n.f("Tide fitted to the Open-Meteo marine model (fit within {rms})", {"rms": UiText.num(float(st["fit_rms"]), "m", 2)})
		_:
			t = "No tide data: the sea stands at mean sea level."
	if str(st["status"]) in ["loading", "failed"] and not str(st["note"]).is_empty():
		t = str(st["note"])
	t += ". " + I18n.f("Tied to the ground model {how} ({tier}).", {
		"how": I18n.f("with MSL − NAVD88 = {shift}", {"shift": "%+.2f m" % float(st["shift_m"])}) if bool(st["navd88"])
			else "as mean sea level ≈ the model's 0 m",
		"tier": str(TIER_WORDS.get(str(st["tier"]), str(st["tier"])))})
	_status_lbl.text = t
	var lv := float(st["level_m"])
	var lvs: Dictionary = st["levels"]
	if is_nan(lv):
		_level_lbl.text = ""
	else:
		_level_lbl.text = I18n.f("Sea now {lv} ({datum}); mean higher high water {hi}, mean lower low water {lo}.", {
			"lv": "%+.2f m" % lv, "datum": str(st["datum"]),
			"hi": "%+.2f m" % float(lvs.get("mhhw", NAN)), "lo": "%+.2f m" % float(lvs.get("mllw", NAN))})
	var parts: PackedStringArray = []
	for e_v in s.next_extrema(26.0):
		var e: Dictionary = e_v
		var d := TwlModel.date_of_abs_h(float(e["abs_h"]))
		var hr := float(d["hour"])
		parts.append("%s %02d:%02d %+.2f m" % ["High" if bool(e["high"]) else "Low", int(hr), int(fposmod(hr, 1.0) * 60.0),
			float(e["m"])])
		if parts.size() >= 4:
			break
	_next_lbl.text = ("Next: " + ", ".join(parts)) if not parts.is_empty() else ""
	_surge_lbl.text = _surge_text(s, st)
	_waves_lbl.text = _waves_text(s, st)
	_slr_lbl.text = _slr_text(s, st)
	var sb := ""
	if bool(st["seabed"]):
		sb = I18n.f("Seabed: {tier} slope under the elevation model's flat sea.", {"tier": str(st["seabed_tier"])})
		if str(st["bathy"]) == "ready":
			sb += " Terrarium depths offshore are saved and used from the next load."
	elif s.seabed_enabled() and bool(st["sea"]):
		sb = "The elevation model has its own seabed here."
	else:
		sb = "No seabed: low water below the model's flat sea cannot be drawn."
	_seabed_lbl.text = sb


## Sea-level rise: the gauge's trend, a scenario, and the year it is shown at.
func _build_slr() -> void:
	_trend_cb = CheckBox.new()
	_trend_cb.text = "Sea-level trend"
	_trend_cb.tooltip_text = ("Raise the sea by the NOAA gauge's measured trend since the tide's "
		+ "1983-2001 datum epoch (US gauges with a long record)")
	_trend_cb.toggled.connect(func(on: bool) -> void:
		if _svc != null:
			_svc.set_trend(on))
	add_child(_trend_cb)
	_slr_opt = OptionButton.new()
	_slr_opt.name = "SlrScenario"
	_slr_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slr_opt.fit_to_longest_item = false
	_slr_opt.clip_text = true
	_slr_opt.tooltip_text = ("A future sea level from 2020 on. NOAA 2022 scenarios are for this "
		+ "gauge (land motion included); IPCC AR6 are the GLOBAL mean (no land motion, no regional "
		+ "ocean change)")
	_slr_opt.item_selected.connect(func(i: int) -> void:
		if _svc != null and i >= 0 and i < _slr_ids.size():
			_svc.set_slr(str(_slr_ids[i])))
	add_child(_slr_opt)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	_slr_follow = CheckBox.new()
	_slr_follow.text = "Year: follow the clock"
	_slr_follow.tooltip_text = ("On: the sea of the clock's own year. Off: today's tides and weather "
		+ "on the sea of the year you pick")
	_slr_follow.toggled.connect(func(on: bool) -> void:
		if _svc != null:
			_svc.set_slr_year(0 if on else int(_slr_year.value)))
	row.add_child(_slr_follow)
	_slr_year = SpinBox.new()
	_slr_year.name = "SlrYear"
	_slr_year.min_value = 1900
	_slr_year.max_value = 2150
	_slr_year.step = 10
	_slr_year.value = 2100
	_slr_year.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slr_year.value_changed.connect(func(v: float) -> void:
		if _svc != null and _svc.slr_year() != 0 and int(v) != _svc.slr_year():
			_svc.set_slr_year(int(v)))
	row.add_child(_slr_year)
	add_child(row)
	_slr_lbl = _small_label()
	add_child(_slr_lbl)


func _refresh_slr(s: SeaLevelService) -> void:
	_trend_cb.set_block_signals(true)
	_trend_cb.button_pressed = s.trend_enabled()
	_trend_cb.set_block_signals(false)
	_slr_opt.set_block_signals(true)
	_slr_opt.clear()
	_slr_ids.clear()
	for o_v in s.slr_options():
		var o: Dictionary = o_v
		_slr_opt.add_item(str(o["label"]))
		_slr_ids.append(str(o["id"]))
	_slr_opt.select(maxi(_slr_ids.find(s.slr_choice()), 0))
	_slr_opt.set_block_signals(false)
	_slr_follow.set_block_signals(true)
	_slr_follow.button_pressed = s.slr_year() == 0
	_slr_follow.set_block_signals(false)
	_slr_year.set_block_signals(true)
	if s.slr_year() != 0:
		_slr_year.value = s.slr_year()
	_slr_year.editable = s.slr_year() != 0
	_slr_year.set_block_signals(false)


func _slr_text(s: SeaLevelService, st: Dictionary) -> String:
	var r: Dictionary = st.get("slr", {})
	var parts: PackedStringArray = []
	var tr: Dictionary = r.get("trend", {})
	if bool(r.get("trend_used", false)):
		parts.append(I18n.f("Trend at this gauge {rate} ({a}-{b}).", {
			"rate": "%+.2f mm/yr" % float(tr["mm_yr"]), "a": "%d" % int(tr.get("start_year", 0)),
			"b": "%d" % int(tr.get("end_year", 0))}))
	elif str(st.get("source", "")) == "coops" and bool(r.get("trend_on", true)) and not bool(r.get("busy", false)):
		parts.append("This gauge has no published sea-level trend.")
	var shown: Dictionary = r.get("shown", {})
	var y := float(shown.get("year", NAN))
	if not is_nan(y):
		var line := I18n.f("In {y} the sea stands {m} above the 1983-2001 tide datum", {
			"y": "%d" % int(floor(y)), "m": "%+.2f m" % float(shown.get("total_m", 0.0))})
		if not str(r.get("label", "")).is_empty() and y > SeaLevelScenarios.HANDOFF_YEAR:
			line += I18n.f(" ({label}; likely {lo} to {hi})", {"label": str(r["label"]),
				"lo": "%+.2f" % float(shown.get("lo_m", 0.0)), "hi": "%+.2f m" % float(shown.get("hi_m", 0.0))})
			if str(r.get("source", "")) == "ar6":
				line += ", global mean"
		parts.append(line + ".")
		if int(r.get("year", 0)) != 0:
			parts.append("Tides and weather are the clock's; only the sea level is that year's.")
	return " ".join(parts)


## The sea state now and its power.
func _waves_text(s: SeaLevelService, st: Dictionary) -> String:
	var w: Dictionary = st.get("waves", {})
	if not bool(w.get("on", true)):
		return ""
	if is_nan(float(w.get("hs", NAN))):
		if bool(w.get("too_early", false)):
			return I18n.t("Waves: the record starts in 1950.")
		return "Waves: reading the marine model…" if bool(w.get("busy", false)) else "Waves: no sea state for this time."
	var line := I18n.f("Waves now {hs} from the {dir}, period {tm}. Wave power {p} per metre of crest (deep water).", {
		"hs": "%.1f m" % float(w["hs"]), "dir": _compass(float(w.get("dir", NAN))),
		"tm": "%.0f s" % float(w.get("tm", NAN)), "p": "%.0f kW" % float(w.get("power_kw_m", 0.0))})
	if bool(w.get("era5", false)):
		line += " " + I18n.t("From the ERA5 record; swell and wind waves are split by the wind (an estimate).")
	return line


static func _compass(deg: float) -> String:
	if is_nan(deg):
		return "?"
	var names := ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
	return names[int(round(fposmod(deg, 360.0) / 22.5)) % 16]


## Surge now, the flood levels, and the next king tide (looked up every 30 s).
func _surge_text(s: SeaLevelService, st: Dictionary) -> String:
	var lines: PackedStringArray = []
	var su: Dictionary = st.get("surge", {})
	var now := s._abs_now()
	if bool(su.get("on", true)):
		var ys: Array = su.get("years", [])
		if ys.is_empty():
			lines.append("Storm surge: reading the gauge…" if bool(su.get("busy", false))
				else "Storm surge: no record for this year.")
		else:
			var tier := str((ys[-1] as Dictionary)["tier"])
			lines.append(I18n.f("Storm surge now {v} ({how}).", {"v": "%+.2f m" % s.surge_at(now),
				"how": I18n.t("NOAA observed") if tier == "measured" else I18n.t("from air pressure, simplified")}))
	var lv: Dictionary = st.get("levels", {})
	if lv.has("minor"):
		var band := s.flood_band_at(now)
		lines.append(I18n.f("Flood levels ({src}): minor {a}, moderate {b}, major {c}.{now}", {
			"src": str(lv.get("flood_source", "estimated")), "a": "%+.2f m" % float(lv["minor"]),
			"b": "%+.2f m" % float(lv["moderate"]), "c": "%+.2f m" % float(lv["major"]),
			"now": (" " + I18n.f("Now: {band} flooding.", {"band": band})) if not band.is_empty() else ""}))
	if Time.get_ticks_msec() / 1000.0 - _king_tick > 30.0:
		_king_tick = Time.get_ticks_msec() / 1000.0
		_king = s.next_king_tide(30.0)
	if not _king.is_empty():
		var d := TwlModel.date_of_abs_h(float(_king["abs_h"]))
		var why := ""
		if float(_king["spring"]) > 0.8 and float(_king["perigee"]) > 0.7:
			why = I18n.t(" (new or full moon near perigee)")
		elif float(_king["spring"]) > 0.8:
			why = I18n.t(" (new or full moon)")
		lines.append(I18n.f("Next king tide {date} {hh}:{mm}, {v} over mean higher high water{why}.", {
			"date": "%04d-%02d-%02d" % [int(d["year"]), int(d["month"]), int(d["day"])],
			"hh": "%02d" % int(float(d["hour"])), "mm": "%02d" % int(fposmod(float(d["hour"]), 1.0) * 60.0),
			"v": "%.2f m" % float(_king["over_mhhw"]), "why": why}))
	var wet := s.flooded()
	if not wet.is_empty():
		lines.append(I18n.f("{n} in seawater now.", {"n": UiText.count(wet.size(), "placed thing")}))
	return "
".join(lines)


func _on_cal_here() -> void:
	var s := _service()
	if s == null or _loader == null:
		return
	var main: Node = _loader.get("_main")
	var player: Node3D = main.get_node_or_null("Player") as Node3D if main != null else null
	if player == null:
		return
	s.calibrate_high_tide_at(player.global_position.x, player.global_position.z)
	_refresh()
