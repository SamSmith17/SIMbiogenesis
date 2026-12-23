extends Node

## The outage test window (F-061 P8): the same cold week, the power out, once for each backup
## choice, side by side. No winner: what happened and why. Save sheet writes the worksheet
## for an electrician (HouseBackupSheet) as Markdown and HTML.
##
##   HouseOutageWindow.open(designer, services_panel)
## Nodes for checks: out_week, out_hours, out_from, out_refuel, out_every, out_run, out_cancel,
## out_progress, out_results, out_chart, out_save, out_save_to.
## Check API: run_now() (waits for the worker), results(), is_running(), choices(),
## live_hash(), save_sheet(dir) -> [md path, html path], sheet() -> {markdown, html}.
## The run steps copies only: live_hash() is the same before and after.

const SELF := preload("res://scenes/ui/house/house_outage_window.gd")
const SHEET_DIR := "user://house_backup_sheets"
const PALETTE := [Color("#4c9be8"), Color("#e8a33c"), Color("#5fbf7a"), Color("#b07ce8"), Color("#e86c5f")]

var _designer: Control = null
var _svc_panel: RefCounted = null
var _frame: ModalFrame = null
var _week: OptionButton = null
var _hours: SpinBox = null
var _from: SpinBox = null
var _refuel: OptionButton = null
var _every: SpinBox = null
var _run_btn: Button = null
var _cancel_btn: Button = null
var _progress: ProgressBar = null
var _status: Label = null
var _results_box: VBoxContainer = null
var _chart: Control = null
var _job: HouseOutageTest.Job = null
var _task := -1
var _out: Array = []
var _choices: Array = []
var _opts: Dictionary = {}
var _week_words := "cold week"
var _year_c := PackedFloat32Array()
var _year := 0
var _spec: Dictionary = {}
var _holder: Array = []
var _no_furnace := false


static func open(designer: Control, services_panel: RefCounted) -> Node:
	var w: Node = SELF.new()
	w.name = "HouseOutageWindow"
	designer.add_child(w)
	w.call("_open", designer, services_panel)
	return w


func _open(designer: Control, services_panel: RefCounted) -> void:
	_designer = designer
	_svc_panel = services_panel
	var yr: Dictionary = WeatherService.loaded_year_series() if WeatherService != null else {}
	_year_c = yr.get("temperature_2m", PackedFloat32Array()) as PackedFloat32Array
	_year = int(yr.get("year", 0))
	_frame = ModalFrame.create("Outage test",
		"The same cold week with the power out, once for each choice. Estimates: nothing here is a design.",
		Vector2(1120, 820), "house_outage_test")
	add_child(_frame)
	_frame.closed.connect(_on_closed)
	_build()
	var sv := _frame.add_button("Save sheet", ModalFrame.SECONDARY, func() -> void: _save_default(),
		"Writes the electrician's worksheet (Markdown and HTML) to the game's own folder")
	sv.name = "out_save"
	var st := _frame.add_button("Save sheet to…", ModalFrame.SECONDARY, _save_to,
		"Pick a folder for the worksheet")
	st.name = "out_save_to"
	_frame.add_button("Close", ModalFrame.SECONDARY, _frame.close)
	_frame.open()


func _on_closed() -> void:
	_stop_worker()
	queue_free()


func _exit_tree() -> void:
	_stop_worker()


func _stop_worker() -> void:
	if _task >= 0:
		if _job != null:
			_job.cancelled = true
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


# --- building ---------------------------------------------------------------------------

func _row(parent: Control, label: String, ctl: Control, tip: String = "") -> void:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 8)
	var l := Label.new()
	l.text = label
	l.custom_minimum_size = Vector2(170, 0)
	l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	r.add_child(l)
	ctl.tooltip_text = tip
	r.add_child(ctl)
	parent.add_child(r)


func _spin(nm: String, lo: float, hi: float, step: float, v: float, suffix: String) -> SpinBox:
	var s := SpinBox.new()
	s.name = nm
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = v
	s.suffix = suffix
	s.custom_minimum_size = Vector2(120, 0)
	return s


func _build() -> void:
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 24)
	_frame.body.add_child(top)
	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 6)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(left)
	left.add_child(SectionHeader.make("The test"))
	_week = OptionButton.new()
	_week.name = "out_week"
	var wk := HouseOutageTest.coldest_week(_year_c)
	if not wk.is_empty():
		_week.add_item("The coldest week of %d (from %s %d, %.1f °C average)" % [_year, WorstWeek.MONTH_ABBR[int(wk["month"]) - 1],
			int(wk["day"]), float(wk["mean_c"])])
		_week.set_item_metadata(0, "coldest")
	_week.add_item("An estimated cold week (-5 °C nights)")
	_week.set_item_metadata(_week.item_count - 1, "estimate")
	_row(left, "Week", _week, "The site's coldest seven days in the loaded weather year, or a made-up cold week")
	_from = _spin("out_from", 0.0, 144.0, 1.0, HouseOutageTest.OUTAGE_FROM_H, " h")
	_row(left, "Power goes out after", _from, "Hours into the week")
	_hours = _spin("out_hours", 1.0, 168.0, 1.0, HouseOutageTest.OUTAGE_H, " h")
	_row(left, "Power stays out for", _hours, "Up to the whole week")
	_refuel = OptionButton.new()
	_refuel.name = "out_refuel"
	for it: Array in [["when_low", "When the tank is low"], ["every", "Every few hours"], ["none", "Nobody refuels"]]:
		_refuel.add_item(str(it[1]))
		_refuel.set_item_metadata(_refuel.item_count - 1, str(it[0]))
	_row(left, "Refuel the generator", _refuel, "What the person does about fuel. A natural gas standby never needs it.")
	_every = _spin("out_every", 1.0, 24.0, 1.0, 8.0, " h")
	_row(left, "  every", _every, "Used with \"Every few hours\"")
	var runrow := HBoxContainer.new()
	runrow.add_theme_constant_override("separation", 8)
	left.add_child(runrow)
	_run_btn = Button.new()
	_run_btn.name = "out_run"
	_run_btn.text = "Run the test"
	UITheme.style_button(_run_btn)
	_run_btn.pressed.connect(start, CONNECT_DEFERRED)
	runrow.add_child(_run_btn)
	_cancel_btn = Button.new()
	_cancel_btn.name = "out_cancel"
	_cancel_btn.text = "Cancel"
	_cancel_btn.disabled = true
	UITheme.style_button(_cancel_btn)
	_cancel_btn.pressed.connect(cancel, CONNECT_DEFERRED)
	runrow.add_child(_cancel_btn)
	_progress = ProgressBar.new()
	_progress.name = "out_progress"
	_progress.custom_minimum_size = Vector2(160, 0)
	_progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_progress.max_value = 1.0
	UITheme.style_progress(_progress)
	runrow.add_child(_progress)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_status.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	_status.text = "Runs each choice over the same week: nothing, a generator, a battery."
	left.add_child(_status)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 1.4
	top.add_child(right)
	right.add_child(SectionHeader.make("Inside temperature"))
	_chart = OutageChart.new()
	_chart.name = "out_chart"
	_chart.custom_minimum_size = Vector2(520, 260)
	right.add_child(_chart)
	_results_box = VBoxContainer.new()
	_results_box.name = "out_results"
	_results_box.add_theme_constant_override("separation", 6)
	_frame.body.add_child(_results_box)


# --- running ----------------------------------------------------------------------------

func _view() -> Node:
	return _svc_panel.call("view_node") as Node if _svc_panel != null else null


func _gid() -> String:
	return str(_svc_panel.call("group_id")) if _svc_panel != null else ""


func _house_spec() -> Dictionary:
	var v := _view()
	var gid := _gid()
	if v == null or gid == "" or not v.has_method("house_power_now"):
		return {}
	var now: Dictionary = v.call("house_power_now", gid)
	return (now.get("spec", {}) as Dictionary).duplicate(true)


## A hash of the live house's power (its spec, its state now and its plan), to show a test
## never touched it.
func live_hash() -> int:
	var v := _view()
	var gid := _gid()
	var now: Dictionary = v.call("house_power_now", gid) if v != null and gid != "" and v.has_method("house_power_now") else {}
	var d: Dictionary = _svc_panel.call("doc") if _svc_panel != null else {}
	return JSON.stringify([now.get("spec", {}), (now.get("sample", {}) as Dictionary).get("h", 0.0),
		d.get(HouseBackupParts.KEY, {})]).hash()


func choices() -> Array:
	return _choices


func is_running() -> bool:
	return _task >= 0


func results() -> Array:
	return _out


func _build_opts() -> Dictionary:
	var kind := str(_week.get_item_metadata(_week.selected))
	var out_c: PackedFloat32Array
	if kind == "coldest":
		var wk := HouseOutageTest.coldest_week(_year_c)
		out_c = wk["out_c"]
		_week_words = "coldest week of %d" % _year
	else:
		out_c = HouseOutageTest.estimate_week()
		_week_words = "estimated cold week"
	var o_from := float(_from.value)
	var o_h := minf(float(_hours.value), float(HouseOutageTest.WEEK_H) - o_from)
	return {"out_c": out_c, "hours": float(HouseOutageTest.WEEK_H), "outage_from_h": o_from, "outage_h": o_h,
		"refuel": str(_refuel.get_item_metadata(_refuel.selected)), "refuel_every_h": float(_every.value)}


func _prepare() -> bool:
	_spec = _house_spec()
	if _spec.is_empty() or (_spec.get("circuits", []) as Array).is_empty():
		_status.text = "This house has no power of its own yet: turn on Home power and wire the house first."
		return false
	_choices = HouseOutageTest.choices_for(_spec)
	_opts = _build_opts()
	_no_furnace = (_spec.get("furnace", {}) as Dictionary).is_empty()
	_job = HouseOutageTest.Job.new()
	_out = []
	return true


## Starts the test on a worker thread.
func start() -> void:
	if is_running() or not _prepare():
		return
	var chs := _choices
	var op := _opts
	var job := _job
	var holder: Array = []
	_holder = holder
	# the worker only fills `holder`; _process picks it up when the task is done
	_task = WorkerThreadPool.add_task(func() -> void:
		holder.append_array(HouseOutageTest.run_all(chs, op, job)))
	_run_btn.disabled = true
	_cancel_btn.disabled = false
	_status.text = "Running %d choices over the week…" % chs.size()
	set_process(true)


func cancel() -> void:
	if _job != null:
		_job.cancelled = true


## The test now, on this thread (checks).
func run_now() -> Array:
	_stop_worker()
	if _prepare():
		_worker_done(HouseOutageTest.run_all(_choices, _opts, _job))
	return _out


func _worker_done(r: Array) -> void:
	_task = -1
	_out = r
	set_process(false)
	_run_btn.disabled = false
	_cancel_btn.disabled = true
	_progress.value = 1.0 if not r.is_empty() and not bool(r[-1].get("cancelled", false)) else _progress.value
	if not r.is_empty() and bool(r[-1].get("cancelled", false)):
		_status.text = "Cancelled."
		_out = []
		return
	_status.text = "Done. The week: %s, the power out %d h from hour %d." % [_week_words,
		int(round(float(_opts["outage_h"]))), int(round(float(_opts["outage_from_h"])))]
	if _no_furnace:
		_status.text += " This house has no furnace, so it cools the whole week whatever the backup: put one in with Furnish, then wire the house."
	_show_results()


func _process(_dt: float) -> void:
	if _job != null and is_running():
		_progress.value = _job.fraction()
		if WorkerThreadPool.is_task_completed(_task):
			WorkerThreadPool.wait_for_task_completion(_task)
			_task = -1
			_worker_done(_holder)


# --- results ----------------------------------------------------------------------------

func _c_f(c: float) -> String:
	return "%.1f °C (%d °F)" % [c, int(round(c * 9.0 / 5.0 + 32.0))]


func _show_results() -> void:
	for c in _results_box.get_children():
		_results_box.remove_child(c)
		c.queue_free()
	_results_box.add_child(SectionHeader.make("What happened"))
	var names := _circuit_names()
	var grid := GridContainer.new()
	grid.columns = 1 + _out.size()
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 3)
	_results_box.add_child(grid)
	var rows: Array = [["", func(r: Dictionary) -> String: return str(r["label"])],
		["Lowest inside", func(r: Dictionary) -> String:
			var mr: Array = r["min_range"]
			var s := _c_f(float(r["min_c"]))
			if absf(float(mr[0]) - float(mr[2])) > 0.2:
				s += "  (%.1f to %.1f)" % [float(mr[0]), float(mr[2])]
			return s],
		["Hours below 15 °C", func(r: Dictionary) -> String: return "%.1f h" % float(r["below15_h"])],
		["Hours below 10 °C", func(r: Dictionary) -> String: return "%.1f h" % float(r["below10_h"])],
		["Longest without heat", func(r: Dictionary) -> String: return "%.1f h" % float(r["no_heat_h"])],
		["Fuel used", func(r: Dictionary) -> String:
			if str(r["alternate"]) != "generator":
				return "—"
			return "%.1f L (%.1f US gal), %d refuels" % [float(r["fuel_l"]), float(r["fuel_gal"]), int(r["refuels"])]],
		["Highest load", func(r: Dictionary) -> String:
			if float(r["peak_limit_w"]) <= 0.0:
				return "—"
			return "%d of %d W (%s)" % [int(round(float(r["peak_w"]))), int(round(float(r["peak_limit_w"]))),
				str(names.get(str(r["peak_circuit"]), r["peak_circuit"]))]],
		["Overloads, trips", func(r: Dictionary) -> String: return "%d, %d" % [(r["overloads"] as Array).size(), int(r["trips"])]],
		["Stayed on", func(r: Dictionary) -> String:
			var a: Array = []
			for id: Variant in r["stayed_on"]:
				a.append(str(names.get(str(id), id)))
			return ", ".join(a) if not a.is_empty() else "nothing"]]
	var ri := 0
	for row: Array in rows:
		var hl := Label.new()
		hl.text = str(row[0])
		hl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		hl.add_theme_color_override("font_color", UITheme.C_TEXT_M)
		grid.add_child(hl)
		var ci := 0
		for r: Dictionary in _out:
			var l := Label.new()
			l.name = "out_cell_%d_%d" % [ri, ci]
			l.text = str((row[1] as Callable).call(r))
			l.custom_minimum_size = Vector2(250, 0)
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
			if ri == 0:
				l.add_theme_color_override("font_color", PALETTE[ci % PALETTE.size()])
			grid.add_child(l)
			ci += 1
		ri += 1
	for r: Dictionary in _out:
		var l := Label.new()
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		l.text = "%s: %s %s%s" % [str(r["label"]), str(r["limits"]), str(r["behaviour"]),
			" (sample equipment)" if bool(r["sample"]) else ""]
		_results_box.add_child(l)
	var note := Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	note.add_theme_color_override("font_color", UITheme.C_WARN)
	note.text = HouseThermal.PIPES_NOTE + " How fast the house cools is %s." % (
		"from your test" if str((HouseThermal.resolve(_spec.get("thermal", {}))).get("source", "estimate")) == "test"
		else "an estimate, so the lowest temperature is a range")
	_results_box.add_child(note)
	(_chart as OutageChart).set_data(_out, _opts, PALETTE)


func _circuit_names() -> Dictionary:
	var out := {}
	var d: Dictionary = _svc_panel.call("doc") if _svc_panel != null else {}
	for e: Dictionary in HouseFixtures.of_kind(d, "panel"):
		for c_v: Variant in (e["fx"] as Dictionary).get("circuits", []):
			var c: Dictionary = c_v
			out[str(c.get("id", ""))] = str(c.get("name", c.get("id", "")))
	return out


# --- the sheet --------------------------------------------------------------------------

func sheet() -> Dictionary:
	var d: Dictionary = _svc_panel.call("doc") if _svc_panel != null else {}
	var svc := HouseBackupParts.of(d)
	var spec := _spec if not _spec.is_empty() else _house_spec()
	var rows: Array = []
	var rows_src := "auto"
	for e: Dictionary in HouseFixtures.of_kind(d, "panel"):
		var lc := LoadCenter.of(e["fx"] as Dictionary)
		rows_src = str(lc.get("source", "auto"))
		var names := {}
		for c_v: Variant in (e["fx"] as Dictionary).get("circuits", []):
			names[str((c_v as Dictionary).get("id", ""))] = str((c_v as Dictionary).get("name", ""))
		for b: Dictionary in lc.get("breakers", []):
			var row := b.duplicate()
			if str(row.get("label", "")) == "":
				row["label"] = str(names.get(str(row.get("circuit", "")), ""))
			rows.append(row)
		break
	var dist: Array = []
	if bool((svc["generator"] as Dictionary).get("placed", false)):
		var poly := HouseBackupParts.gen_poly(svc)
		var near := INF
		for op: Dictionary in HouseBackupParts.openings(d):
			near = minf(near, HouseBackupParts.poly_seg_dist(poly, op["a"], op["b"]))
		if is_finite(near):
			dist.append({"what": "Generator to the nearest door or window", "m": near})
		var cd := HouseBackupParts.cord(d)
		if bool(cd.get("ok", false)):
			dist.append({"what": "Generator to the inlet (the cord's run)", "m": float(cd.get("span", 0.0))})
	var th := HouseThermal.resolve(spec.get("thermal", {}))
	return HouseBackupSheet.build({"svc": svc, "spec": spec, "rows": rows, "rows_src": rows_src,
		"checks": HouseBackupCheck.run(d), "distances": dist, "results": _out,
		"test": {"week": _week_words, "outage_h": float(_opts.get("outage_h", HouseOutageTest.OUTAGE_H)),
			"thermal_src": str(th.get("source", "estimate"))}})


## Writes backup_power.md and backup_power.html into `dir`. Returns their paths ([] on failure).
func save_sheet(dir: String) -> Array:
	DirAccess.make_dir_recursive_absolute(dir)
	var s := sheet()
	var out: Array = []
	for pair: Array in [["backup_power.md", str(s["markdown"])], ["backup_power.html", str(s["html"])]]:
		var p := dir.path_join(str(pair[0]))
		var f := FileAccess.open(p, FileAccess.WRITE)
		if f == null:
			return []
		f.store_string(str(pair[1]))
		f.close()
		out.append(p)
	return out


func _say(t: String) -> void:
	if _designer != null and _designer.has_method("_say"):
		_designer.call("_say", t)
	_status.text = t


func _save_default() -> Array:
	var p := save_sheet(SHEET_DIR)
	_say("Saved the sheet to %s" % ProjectSettings.globalize_path(SHEET_DIR) if not p.is_empty() else "The sheet could not be saved")
	return p


func _save_to() -> void:
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.use_native_dialog = true
	fd.title = "Folder for the backup power sheet"
	add_child(fd)
	fd.dir_selected.connect(func(dir: String) -> void:
		var p := save_sheet(dir)
		_say("Saved the sheet to %s" % dir if not p.is_empty() else "The sheet could not be saved there")
		fd.queue_free())
	fd.canceled.connect(fd.queue_free)
	fd.popup_centered(Vector2i(800, 500))


# --- the chart --------------------------------------------------------------------------

class OutageChart extends Control:
	var _res: Array = []
	var _opts: Dictionary = {}
	var _pal: Array = []

	func set_data(res: Array, opts: Dictionary, pal: Array) -> void:
		_res = res
		_opts = opts
		_pal = pal
		queue_redraw()

	func _draw() -> void:
		var r := Rect2(Vector2(44, 8), size - Vector2(52, 30))
		draw_rect(Rect2(Vector2.ZERO, size), UITheme.C_BG.lightened(0.04))
		if _res.is_empty():
			draw_string(UITheme.font(), Vector2(r.position.x, r.get_center().y), "Run the test to see the week.",
				HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_SM, UITheme.C_TEXT_M)
			return
		var out_c: PackedFloat32Array = _opts.get("out_c", PackedFloat32Array())
		var hours := float(_opts.get("hours", 168.0))
		var lo := INF
		var hi := -INF
		for v: float in out_c:
			lo = minf(lo, v)
			hi = maxf(hi, v)
		for x: Dictionary in _res:
			for v: float in (x["temps"] as PackedFloat32Array):
				lo = minf(lo, v)
				hi = maxf(hi, v)
		lo = floorf(lo / 5.0) * 5.0
		hi = ceilf(hi / 5.0) * 5.0 + 0.001
		var px := func(h: float, c: float) -> Vector2:
			return Vector2(r.position.x + r.size.x * h / hours, r.end.y - r.size.y * (c - lo) / (hi - lo))
		# the outage, shaded
		var a := float(_opts.get("outage_from_h", 24.0))
		var b := a + float(_opts.get("outage_h", 72.0))
		var p0: Vector2 = px.call(a, hi)
		var p1: Vector2 = px.call(b, lo)
		draw_rect(Rect2(p0, p1 - p0), Color(1, 1, 1, 0.06))
		draw_string(UITheme.font(), p0 + Vector2(4, 14), "power out", HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, UITheme.C_TEXT_M)
		# grid and labels
		var c := lo
		while c <= hi:
			var y: float = (px.call(0.0, c) as Vector2).y
			draw_line(Vector2(r.position.x, y), Vector2(r.end.x, y), Color(1, 1, 1, 0.07))
			draw_string(UITheme.font(), Vector2(2, y + 4), "%d °C" % int(c), HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, UITheme.C_TEXT_M)
			c += 5.0
		for d in 8:
			var x: float = (px.call(float(d) * 24.0, lo) as Vector2).x
			draw_string(UITheme.font(), Vector2(x + 2, size.y - 6), "day %d" % (d + 1) if d < 7 else "",
				HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, UITheme.C_TEXT_M)
		# outdoors, dashed grey
		var pts := PackedVector2Array()
		for i in out_c.size():
			pts.append(px.call(float(i), float(out_c[i])))
		for i in range(0, pts.size() - 1, 2):
			draw_line(pts[i], pts[i + 1], Color(0.7, 0.7, 0.75, 0.7), 1.0, true)
		# inside, one line per choice
		var li := 0
		for x: Dictionary in _res:
			var t: PackedFloat32Array = x["temps"]
			var q := PackedVector2Array()
			for i in t.size():
				q.append(px.call(float(i), float(t[i])))
			var col: Color = _pal[li % _pal.size()] if not _pal.is_empty() else Color.WHITE
			if q.size() >= 2:
				draw_polyline(q, col, 2.0, true)
			draw_string(UITheme.font(), Vector2(r.position.x + 6 + li * 170, r.position.y + 12), str(x["label"]).get_slice(" (", 0),
				HORIZONTAL_ALIGNMENT_LEFT, 164, UITheme.FONT_XS, col)
			li += 1
		draw_string(UITheme.font(), Vector2(r.end.x - 70, r.end.y - 6), "outdoors", HORIZONTAL_ALIGNMENT_LEFT, -1,
			UITheme.FONT_XS, Color(0.7, 0.7, 0.75))
