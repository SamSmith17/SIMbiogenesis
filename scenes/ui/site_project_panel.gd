extends Control

## Site Projects panel — the player surface for the unified camp-lifecycle
## mechanic: every queued project (delivery unload, linkage build, breakdown)
## with live phase status, crew/quorum badges, a planned-schedule strip with
## live status colouring, pause/cancel, and the WHAT-IF table (crew size ×
## night shift → makespan, pure NpcCrewPlan.schedule compute — honestly a
## plan, not a simulation).
##
## Instantiated lazily by SystemGraphView (record_book / routines pattern),
## styled through UITheme, signals wired in _ready. No class_name — the
## ui_compile selftest sweeps it.

const MODAL_NAME := "site_projects"

# Redirected to UITheme (repo convention): the old literals were near-misses
# of C_OK / C_AMBER / C_TEXT_M / C_ERROR, so this panel showed a THIRD green
# and red beside the ones every other work surface uses.
const C_DONE := UITheme.C_OK
const C_ACTIVE := UITheme.C_AMBER
const C_PENDING := UITheme.C_TEXT_M
const C_SKIPPED := UITheme.C_ERROR

var _bridge = null                 # NpcPopulationBridge
var _active := false
var _dim: ColorRect = null
var _panel: PanelContainer = null
var _list: VBoxContainer = null
var _np_label: LineEdit = null
var _np_hours: SpinBox = null
var _np_crew: SpinBox = null
var _np_where: Button = null
var _np_err: Label = null
## Where a hand-authored project stands, Vector2.INF for "wherever they are".
var _np_site := Vector2.INF
var _empty_lbl: Label = null
var _refresh_accum := 0.0
## What-if crew sizes swept per linkage project.
const WHATIF_CREWS: Array = [2, 4, 6, 8, 12, 16]
## Sim-backed comparison. Panel-level, NOT card-level: _refresh() destroys and
## rebuilds every card, so a lab owned by a card would die mid-run and the
## results would never survive to be shown.
var _lab: NpcExperimentLab = null
var _lab_sig := ""
var _lab_rows: Array = []
var _lab_summary: Dictionary = {}
var _lab_progress := 0.0
## Sentinel, not "": an empty list's empty signature would compare equal to ""
## on the first pass and the empty-state row would never build.
var _list_sig := "<unbuilt>"
## [label, fixed head text, project] per card, refreshed in place.
var _elapsed_labels: Array = []
## The what-if crew line per design + crew size (see _whatif_block).
var _whatif_cache: Dictionary = {}


func _ready() -> void:
	visible = false
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	_build_ui()


func open(bridge) -> void:
	_bridge = bridge
	_active = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(true)
	move_to_front()
	_refresh()
	CursorController.request_modal(MODAL_NAME, Callable(self, "close"))


func close() -> void:
	if not _active:
		return
	# Stop an in-flight run, but KEEP the rows: reopening should be instant.
	if _lab != null and is_instance_valid(_lab):
		_lab.cancel()
	_active = false
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	CursorController.release_modal(MODAL_NAME)


func _unhandled_input(event: InputEvent) -> void:
	if not _active:
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	_refresh_accum += delta
	if _refresh_accum >= 0.75:
		_refresh_accum = 0.0
		_refresh()
		_tick_elapsed()


## "3.2 h since queued", or how long it took once it has ended (a finished
## project's clock used to count up forever).
func _elapsed_text(project: Dictionary) -> String:
	var start := float(project.get("created_h", 0.0))
	if project.has("ended_h"):
		var took := maxf(float(project["ended_h"]) - start, 0.0)
		return ("took %.1f h" if str(project.get("state", "")) == "done" else "stopped after %.1f h") % took
	if str(project.get("state", "active")) != "active":
		return "ended"
	return I18n.f("{start} h since queued", {"start": "%.1f" % (maxf(_now_h() - start, 0.0))})


func _tick_elapsed() -> void:
	for e in _elapsed_labels:
		var lbl: Label = e[0]
		if is_instance_valid(lbl):
			lbl.text = str(e[1]) + _elapsed_text(e[2] as Dictionary)


# --- construction ------------------------------------------------------------

func _build_ui() -> void:
	_dim = ColorRect.new()
	_dim.color = Color(0, 0, 0, 0.55)
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_dim)

	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", UITheme.panel_style())
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = -480
	_panel.offset_right = 480
	_panel.offset_top = -330
	_panel.offset_bottom = 330
	add_child(_panel)
	UiFit.adopt(_panel)  # above the timeline, inside the screen at any size
	UiFit.set_content_column(_panel, 820.0)  # full screen: a centred column, not edge to edge

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	_panel.add_child(vb)

	var head := HBoxContainer.new()
	vb.add_child(head)
	var title := Label.new()
	title.text = "👷 Site Projects"
	title.add_theme_font_size_override("font_size", UITheme.FONT_XL)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	# The same header pair the other work panels carry — projects, routines
	# and the planner are one workflow, and this panel had no way across.
	var routines_btn := Button.new()
	UITheme.style_button(routines_btn)
	routines_btn.text = "Routines…"
	routines_btn.tooltip_text = "Full editor: add chores, edit the daily routine, site rules"
	routines_btn.pressed.connect(func() -> void: _open_work_modal("open_npc_routines"))
	head.add_child(routines_btn)
	var plan_btn := Button.new()
	UITheme.style_button(plan_btn)
	plan_btn.text = "Plan work…"
	plan_btn.tooltip_text = "Work Planner: recurring chores, tasks, the duty rota, per-person hours and skills"
	plan_btn.pressed.connect(func() -> void: _open_work_modal("open_work_planner"))
	head.add_child(plan_btn)
	var sched_btn := Button.new()
	UITheme.style_button(sched_btn)
	sched_btn.text = "Schedule…"
	sched_btn.name = "community_schedule"
	sched_btn.tooltip_text = "Community schedule: the week's events (deploys, drives, burns, sets) on a calendar"
	sched_btn.pressed.connect(func() -> void:
		var tl: Node = ServiceLocator.timeline_ui()
		if tl != null and tl.has_method("open_community_schedule"):
			close()
			tl.call("open_community_schedule", "Week"))
	head.add_child(sched_btn)
	var close_btn := IconButton.close(close)
	head.add_child(close_btn)

	vb.add_child(_new_project_row())

	var hint := Label.new()
	hint.text = "End-to-end crew work: unload → fabricate → raise → operate → break down → pack out. World changes land when the labour is actually done."
	hint.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	hint.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(hint)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 10)
	scroll.add_child(_list)

	_empty_lbl = Label.new()
	_empty_lbl.text = "No projects yet. Deliver a kit (Packing Lab → 🚚), queue a build (Linkage Lab → 👷, or any placed structure's editor → Crew), or schedule the whole site (timeline → Deploy)."
	_empty_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_empty_lbl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_list.add_child(_empty_lbl)


# --- authoring ----------------------------------------------------------------

## Hand-author a project: a name, a size of job, a crew, and a PLACE.
##
## Deliberately narrow. Effects, dependencies, hauls and carry legs are the
## project compiler's vocabulary — the delivery and linkage generators emit
## them, and exposing them here would be a modding surface, not a game one.
## What the player gets is the thing they cannot otherwise get: work of their
## own, standing somewhere they chose, that the crew will muster for.
func _new_project_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_np_label = LineEdit.new()
	_np_label.placeholder_text = "New project — what is being built"
	_np_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_np_label)
	_np_hours = SpinBox.new()
	_np_hours.min_value = 0.5
	_np_hours.max_value = 400.0
	_np_hours.step = 0.5
	_np_hours.value = 8.0
	_np_hours.prefix = "≈"
	_np_hours.suffix = " person-h"
	# Wide enough for "≈8 person-h" — the default width clipped the suffix.
	_np_hours.custom_minimum_size.x = 150
	row.add_child(_np_hours)
	_np_crew = SpinBox.new()
	_np_crew.min_value = 1
	_np_crew.max_value = 32
	_np_crew.value = 2
	_np_crew.prefix = "crew "
	row.add_child(_np_crew)
	_np_where = Button.new()
	UITheme.style_button(_np_where)
	_np_where.text = "Where…"
	_np_where.tooltip_text = "Pick where the work happens — the crew walks there"
	_np_where.pressed.connect(_on_np_where)
	row.add_child(_np_where)
	var add := Button.new()
	UITheme.style_button(add)
	add.text = "Queue"
	add.tooltip_text = "Put this job on the board as a project"
	add.pressed.connect(_on_np_queue)
	row.add_child(add)
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 2)
	wrap.add_child(row)
	_np_err = Label.new()
	_np_err.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_np_err.add_theme_color_override("font_color", UITheme.C_WARN)
	_np_err.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_np_err.visible = false
	wrap.add_child(_np_err)
	return wrap


## Report a failure where the player can actually see it.
##
## This used to overwrite the LineEdit's placeholder, which is invisible the
## moment anyone types a character — so "the board is full" was, in practice,
## the button silently doing nothing.
func _np_error(text: String) -> void:
	if _np_err == null:
		return
	_np_err.text = text
	_np_err.visible = not text.is_empty()


func _on_np_where() -> void:
	var main := get_tree().current_scene
	if main == null or not main.has_method("open_settlement_view"):
		_np_error("The settlement view is not available here.")
		return
	var view: Variant = main.call("open_settlement_view")
	if view == null or not view.has_method("pick_point_once"):
		_np_error("The settlement view is not available here.")
		return
	# Close only once the pick is actually armed — closing first and then
	# bailing stranded the player with no UI at all.
	close()
	view.call("pick_point_once", func(p: Vector2) -> void:
		if p != Vector2.INF:
			_np_site = p
			_np_where.text = "@ %d, %d" % [int(p.x), int(p.y)]
		open(_bridge), "the project site")


func _on_np_queue() -> void:
	if _bridge == null:
		return
	var label := _np_label.text.strip_edges()
	if label.is_empty():
		_np_error("Give the project a name.")
		return
	# Whichever habitat is running: this is a settlement-wide job, and the
	# board it lands on is the one with people on it.
	var iid := ""
	for r in _bridge.all_site_projects():
		iid = str((r as Dictionary).get("iid", ""))
		break
	if iid.is_empty() and _bridge.has_method("pop_driven_item_ids"):
		var ids: Array = _bridge.call("pop_driven_item_ids")
		if not ids.is_empty():
			iid = str(ids[0])
	if iid.is_empty():
		_np_error("Nobody to do the work — turn on Population Simulation for a habitat first.")
		return
	# ONE task. Splitting a hand-authored job into phases would be inventing
	# structure the player did not describe; the generators do that because
	# they know what the phases ARE.
	var rows := [{
		"id": "work", "label": label,
		"work_s": maxf(float(_np_hours.value), 0.5) * 3600.0,
		"min_workers": 1, "max_workers": int(_np_crew.value),
		"exposure": NpcWeatherGate.EXPOSURE_OUTDOOR,
	}]
	var target: Dictionary = {}
	if _np_site != Vector2.INF:
		target = {"kind": "pos", "x": _np_site.x, "z": _np_site.y}
	var made := str(_bridge.create_site_project(iid, "custom", label, "",
		_np_site if _np_site != Vector2.INF else Vector2.ZERO, rows,
		{"start_h": 7.0, "end_h": 19.0}, target))
	if made.is_empty():
		# Leave the typed label in place — clearing it on failure both erased
		# the player's input AND wiped this very error one line later.
		_np_error("The board is full — finish or cancel something first.")
		return
	_np_label.text = ""
	_np_error("")
	_np_site = Vector2.INF
	_np_where.text = "Where…"
	_refresh()


# --- refresh -----------------------------------------------------------------

## Packed linkage crates that could be raised again — the management surface's
## own road back up, so a teardown is reversible from the same panel that
## watched it happen (the crate's edit drawer is the other entry point).
func _rebuildable_crates() -> Array:
	var main := get_tree().current_scene
	var loader: Node = TerrainSurfaceQuery.find_terrain_loader(main) \
		if main != null else null
	if loader == null or not loader.has_method("placed_prop_records"):
		return []
	var out: Array = []
	for r in (loader.call("placed_prop_records") as Array):
		var rec := r as Dictionary
		if rec.get("linkage_spec") is Dictionary \
				and bool(rec.get("packed", false)) \
				and str(rec.get("stowed_in", "")).is_empty() \
				and not (rec.get("build_state") is Dictionary):
			out.append(rec)
	return out


func _rebuild_row(rec: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	# Its own name first: three rows of "Packed structure" told nobody which.
	var spec: Dictionary = rec.get("linkage_spec", {}) if rec.get("linkage_spec") is Dictionary else {}
	var pname := str(spec.get("name", spec.get("designName", ""))).strip_edges()
	if pname.is_empty():
		pname = str(ModelCatalog.find(str(rec.get("model_id", ""))).get("label", "Structure"))
	lbl.text = I18n.f("{pname}, packed", {"pname": pname})
	lbl.tooltip_text = I18n.f("Stands at {x} m east, {z} m south of the map's middle", {
		"x": "%d" % (int(rec.get("x", 0.0))),
		"z": "%d" % (int(rec.get("z", 0.0))),
	})
	lbl.mouse_filter = Control.MOUSE_FILTER_STOP
	lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	lbl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(lbl)
	var btn := Button.new()
	UITheme.style_button(btn)
	btn.text = "👷 Rebuild…"
	btn.tooltip_text = "Queue the raise: the crew unfolds the frame, re-bolts the ring and re-mounts the panels"
	var pid := str(rec.get("id", ""))
	btn.pressed.connect(func() -> void:
		var res := PlacedPropService.queue_linkage_rebuild(
			get_tree().current_scene, pid)
		if not bool(res.get("ok", false)):
			_np_error(str(res.get("error", "Could not queue the rebuild")))
			return
		_np_error("")
		_refresh())
	row.add_child(btn)
	return row


## Rebuild signature (same discipline as every other work panel — sentinel
## start, snapped progress). Rebuilding blind every 0.75 s dismissed tooltips
## mid-hover and made Pause/Cancel a race against the timer.
func _site_deploy() -> SiteDeployDirector:
	var g: Node = ServiceLocator.graph()
	return g.call("site_deploy") if g != null and g.has_method("site_deploy") else null


## The site deployment schedule's header: what is being deployed or packed
## site-wide, how far along, and a Watch button (the settlement view over
## the busiest work site).
func _deploy_header() -> Control:
	var sd := _site_deploy()
	if sd == null:
		return null
	var st: Dictionary = sd.status()
	if not bool(st.get("active", false)):
		return null
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UITheme.card_style())
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	card.add_child(hb)
	var lbl := Label.new()
	lbl.text = "🏕 %s" % str(st.get("line", ""))
	lbl.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	lbl.add_theme_color_override("font_color", UITheme.C_OK)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hb.add_child(lbl)
	var bar := ProgressBar.new()
	UITheme.style_progress(bar)
	bar.custom_minimum_size = Vector2(120, 10)
	bar.max_value = maxf(float(st.get("total", 0)), 1.0)
	bar.value = float(st.get("done", 0))
	bar.show_percentage = false
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(bar)
	var watch := Button.new()
	UITheme.style_button(watch)
	watch.text = "Watch"
	watch.tooltip_text = "The settlement view over the crew's busiest work site"
	watch.pressed.connect(func() -> void:
		var markers: Array = _bridge.crew_site_markers(get_tree().current_scene) if _bridge != null else []
		var best := Vector2.INF
		var best_w := 0
		for m in markers:
			if int((m as Dictionary).get("workers", 0)) > best_w:
				best_w = int((m as Dictionary).get("workers", 0))
				best = (m as Dictionary).get("pos", Vector2.INF)
		var main := get_tree().current_scene
		close()
		if main != null and main.has_method("open_settlement_view"):
			main.call("open_settlement_view", best))
	hb.add_child(watch)
	# The vehicles come in for a deploy and leave after a pack-up: the same
	# two actions as the Deploy chip's menu, here where the work is watched.
	var tl := TerrainSurfaceQuery.find_terrain_loader(get_tree().current_scene)
	var sd_ev := _site_deploy()
	if tl != null and sd_ev != null:
		for spec in [["Arrive", "An ARRIVE event a couple of minutes from now: every living vehicle drives in through the site gate and each camp is away until it comes",
				SiteDeploySchedule.ACTION_ARRIVE],
				["Leave", "A LEAVE event a couple of minutes from now: every living vehicle drives out through the site gate, the one nearest it last",
				SiteDeploySchedule.ACTION_LEAVE]]:
			var vb := Button.new()
			UITheme.style_button(vb)
			vb.text = str(spec[0])
			vb.tooltip_text = str(spec[1])
			var action := str(spec[2])
			vb.pressed.connect(func() -> void:
				var main := get_tree().current_scene
				var now := float(main.call("get_absolute_hours")) if main != null and main.has_method("get_absolute_hours") else 0.0
				sd_ev.add_event(action, now + 2.0 / 60.0)
				var sgv := ServiceLocator.graph()
				if sgv != null and sgv.has_method("_show_toast"):
					sgv.call("_show_toast", "%s at %s — a flag on the timeline" % [SiteDeploySchedule.action_label(action),
						ClimelapseExportOptions.timecode_at(now + 2.0 / 60.0)]))
			hb.add_child(vb)
	return card


## The swarm build queue: the structures still waiting as packed kits, in the
## order the crews will take them, each with up / down buttons (named
## `order_up_<id>` / `order_down_<id>`). The first is marked "next up".
func _order_card() -> Control:
	var sd := _site_deploy()
	if sd == null:
		return null
	var view: Array = sd.queue_view()
	if view.is_empty():
		return null
	var card := PanelContainer.new()
	card.name = "build_order"
	card.add_theme_stylebox_override("panel", UITheme.card_style())
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	card.add_child(vb)
	var head := Label.new()
	head.text = "Build order — %s waiting" % UiText.count(view.size(), "structure")
	head.tooltip_text = "Crews take these in this order, one structure per free crew of its size. Move one up to build it sooner."
	head.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	vb.add_child(head)
	for i in view.size():
		var e := view[i] as Dictionary
		var id := str(e.get("id", ""))
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 6)
		var lbl := Label.new()
		lbl.name = "order_label_%s" % id
		lbl.text = "%d. %s" % [i + 1, str(e.get("label", id))]
		if bool(e.get("next_up", false)):
			lbl.text += "  · next up"
			lbl.add_theme_color_override("font_color", UITheme.C_OK)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.clip_text = true
		hb.add_child(lbl)
		for spec in [["order_up_", "up", -1, "Build it sooner"], ["order_down_", "down", 1, "Build it later"]]:
			var b := Button.new()
			UITheme.style_button(b)
			b.name = "%s%s" % [str(spec[0]), id]
			UiIcons.apply(b, "chevron-%s" % str(spec[1]), str(spec[3]))
			b.custom_minimum_size = Vector2(28, 28)
			var dir := int(spec[2])
			b.disabled = (dir < 0 and i == 0) or (dir > 0 and i == view.size() - 1)
			b.pressed.connect(func() -> void:
				sd.move_in_order(id, dir))
			hb.add_child(b)
		vb.add_child(hb)
	return card


func _list_signature(rows: Array, crates: Array) -> String:
	var sd0 := _site_deploy()
	var sig := "lab:%s|%d|%.2f|%s;dep:%s;" % [_lab_sig, _lab_rows.size(), _lab_progress,
		str(_lab != null and is_instance_valid(_lab) and _lab.is_running()),
		str(sd0.status().get("line", "")) if sd0 != null else ""]
	if sd0 != null:
		for e in sd0.queue_view():
			sig += "q:%s%s;" % [str((e as Dictionary).get("id", "")), "*" if bool((e as Dictionary).get("next_up", false)) else ""]
	for c in crates:
		sig += "crate:%s;" % str((c as Dictionary).get("id", ""))
	for row in rows:
		var p: Dictionary = row["project"]
		var board = _bridge.chore_board_for(str(row["iid"]))
		# Elapsed time is NOT in the signature: at 450x it moved every refresh
		# and rebuilt every card (tooltips closed, buttons raced the rebuild).
		# _tick_elapsed writes those labels in place.
		sig += "%s|%s|%s|%s;" % [str(p.get("id", "")), str(p.get("state", "")),
			str(p.get("paused", false)),
			str(board.rules.get("night_shift", false)) if board != null else ""]
		for t in p.get("tasks", []):
			var td := t as Dictionary
			var ch: Dictionary = board.find(str(td.get("chore_id", ""))) \
				if board != null else {}
			var why := ""
			if board != null and not ch.is_empty() and (ch.get("workers", []) as Array).is_empty():
				var ah: float = _bridge.current_abs_hours()
				why = str(board.blocked_reason(ch, ah, fposmod(ah, 24.0), _bridge.current_weather(), 0))
			sig += "%s|%d|%.1f|%s;" % [str(td.get("status", "")),
				(ch.get("workers", []) as Array).size(),
				float(ch.get("progress_h", 0.0)), why]
	return sig


func _refresh() -> void:
	if _bridge == null:
		return
	var rows: Array = _bridge.all_site_projects()
	var crates := _rebuildable_crates()
	# Newest first — the project just queued is the one being watched.
	rows.sort_custom(func(a, b) -> bool:
		return float((a["project"] as Dictionary).get("created_h", 0.0)) \
			> float((b["project"] as Dictionary).get("created_h", 0.0)))
	var sig := _list_signature(rows, crates)
	if sig == _list_sig:
		return
	_list_sig = sig
	var restore := UITheme.keep_scroll(_list)
	_elapsed_labels.clear()
	for child in _list.get_children():
		if child != _empty_lbl:
			child.queue_free()
	var header := _deploy_header()
	if header != null:
		_list.add_child(header)
	var order_card := _order_card()
	if order_card != null:
		_list.add_child(order_card)
	for c in crates:
		_list.add_child(_rebuild_row(c as Dictionary))
	_empty_lbl.visible = rows.is_empty() and crates.is_empty() and header == null
	for row in rows:
		_list.add_child(_project_card(str(row["iid"]), row["project"] as Dictionary))
	restore.call()


func _project_card(iid: String, project: Dictionary) -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UITheme.card_style())
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	card.add_child(vb)
	var board = _bridge.chore_board_for(iid)
	var roll: Dictionary = SiteProject.rollup(project, board)
	var state := str(project.get("state", "active"))
	var paused := bool(project.get("paused", false))

	# Header row: glyph + label + state + controls.
	var head := HBoxContainer.new()
	vb.add_child(head)
	var glyph: String = str({
		SiteProject.KIND_DELIVERY: "🚚",
		SiteProject.KIND_LINKAGE_BUILD: "🏗",
		SiteProject.KIND_LINKAGE_BREAKDOWN: "📦",
		SiteProject.KIND_SITE_DEPLOY: "🏕",
		SiteProject.KIND_SITE_PACKUP: "📦",
	}.get(str(project.get("kind", "")), "👷"))
	var name_lbl := Label.new()
	name_lbl.text = "%s %s" % [glyph, str(project.get("label", "Project"))]
	name_lbl.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_lbl)
	# The click-through that closes the loop between the plan and the work:
	# stop reading the Gantt, go and watch this site.
	var site_d: Dictionary = project.get("site", {})
	var site := Vector2(float(site_d.get("x", 0.0)), float(site_d.get("z", 0.0)))
	var watch := Button.new()
	UITheme.style_button(watch)
	watch.text = "Watch"
	watch.tooltip_text = "Open the settlement view over this site"
	watch.pressed.connect(func() -> void:
		var main := get_tree().current_scene
		if main == null or not main.has_method("open_settlement_view"):
			return
		close()
		main.call("open_settlement_view", site))
	head.add_child(watch)
	var state_lbl := Label.new()
	state_lbl.text = "⏸ paused" if paused else str({"active": "in progress", "done": "✓ done",
		"cancelled": "cancelled"}.get(state, state))
	state_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	state_lbl.add_theme_color_override("font_color",
		C_DONE if state == "done" else (C_SKIPPED if state == "cancelled" else UITheme.C_TEXT_S))
	head.add_child(state_lbl)
	if state == "active":
		var pause_btn := Button.new()
		UITheme.style_button(pause_btn)
		pause_btn.text = "Resume" if paused else "Pause"
		pause_btn.pressed.connect(func() -> void:
			_bridge.set_project_paused(iid, str(project.get("id", "")), not paused)
			_refresh())
		head.add_child(pause_btn)
		var cancel_btn := Button.new()
		UITheme.style_button(cancel_btn)
		cancel_btn.text = "Cancel"
		cancel_btn.tooltip_text = "Removes the remaining phases. Completed work keeps its effects; a cancelled ASSEMBLY refunds its parts and clears the ghost."
		cancel_btn.pressed.connect(func() -> void:
			_bridge.cancel_project(iid, str(project.get("id", "")),
				get_tree().current_scene)
			_refresh())
		head.add_child(cancel_btn)

	# Rollup: progress bar + plan-vs-actual line.
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.value = float(roll.get("progress", 0.0))
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 8)
	vb.add_child(bar)
	var plan: Dictionary = project.get("plan", {})
	var meta := Label.new()
	var plan_txt := ""
	if plan.has("makespan_s"):
		plan_txt = I18n.f("planned {makespan_s} h with {crew} crew · ", {"makespan_s": "%.1f" % (float(plan.get("makespan_s", 0.0)) / 3600.0), "crew": "%d" % (int(plan.get("crew", 0)))})
	var meta_head := I18n.f("{plan}{done}/{total} done · ", {"plan": plan_txt, "done": "%d" % (int(roll.get("done", 0))), "total": UiText.count(int(roll.get("total", 0)), "phase")})
	meta.text = meta_head + _elapsed_text(project)
	_elapsed_labels.append([meta, meta_head, project])
	meta.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	meta.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	vb.add_child(meta)

	# Planned-schedule strip with live status colouring (green done / amber
	# active fill / dim pending / red skipped). Planned bars come from the
	# scheduler's promise at queue time — the honest "plan vs what actually
	# happened" read at a glance.
	var timeline: Array = plan.get("timeline", [])
	if not timeline.is_empty():
		vb.add_child(_gantt_strip(project, board, timeline))

	# Phase rows.
	for t in project.get("tasks", []):
		vb.add_child(_task_row(t as Dictionary, board))

	# What-if table for linkage builds (needs the stored fab counts).
	if str(project.get("kind", "")) == SiteProject.KIND_LINKAGE_BUILD \
			and (plan.get("fab_counts", {}) as Dictionary).size() > 0 \
			and state == "active":
		vb.add_child(_whatif_block(iid, plan.get("fab_counts", {}) as Dictionary))
	# The simulated comparison sits under the planned one for EVERY active
	# project kind — the gap between the two columns is the point.
	if state == "active":
		vb.add_child(_experiment_block(iid, project))
	return card


func _task_row(task: Dictionary, board) -> Control:
	var row := HBoxContainer.new()
	var status := str(task.get("status", "pending"))
	var chore: Dictionary = board.find(str(task.get("chore_id", ""))) \
		if board != null else {}
	var chip := Label.new()
	var col := C_PENDING
	var mark := "○"
	match status:
		"done":
			col = C_DONE
			mark = "●"
		"skipped":
			col = C_SKIPPED
			mark = "⊘"
		_:
			if not (chore.get("workers", []) as Array).is_empty():
				col = C_ACTIVE
				mark = "◐"
	chip.text = mark
	chip.add_theme_color_override("font_color", col)
	row.add_child(chip)
	var lbl := Label.new()
	lbl.text = str(task.get("label", ""))
	lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(lbl)
	if status == "pending" and not chore.is_empty():
		var workers := (chore.get("workers", []) as Array).size()
		var min_w := int(chore.get("min_workers", 1))
		var crew := Label.new()
		crew.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		if workers > 0 and workers < min_w:
			crew.text = I18n.f("{workers}/{min_w} ppl — waiting", {"workers": "%d" % workers, "min_w": "%d" % min_w})
			crew.add_theme_color_override("font_color", C_ACTIVE)
		elif workers > 0:
			crew.text = I18n.f("{workers} ppl", {"workers": "%d" % workers})
			crew.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		elif min_w > 1:
			crew.text = I18n.f("needs {min_w} ppl", {"min_w": "%d" % min_w})
			crew.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		# Nobody on it: say why, with the same words and glyph as the work
		# dock and the Routines panel (a bare ○ answered nothing).
		if workers == 0 and board != null and board.has_method("blocked_reason") and _bridge != null:
			var abs_h: float = _bridge.current_abs_hours()
			var reason := str(board.blocked_reason(chore, abs_h, fposmod(abs_h, 24.0),
				_bridge.current_weather(), 0))
			if not reason.is_empty():
				crew.text = "%s %s" % [NpcChoreBoard.reason_glyph(reason), reason]
				crew.add_theme_color_override("font_color", UITheme.C_WARN)
				crew.tooltip_text = reason
				crew.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(crew)
		var hours := maxf(float(chore.get("chore_hours", 0.0)), 0.001)
		var pb := ProgressBar.new()
		pb.min_value = 0.0
		pb.max_value = 1.0
		pb.value = clampf(float(chore.get("progress_h", 0.0)) / hours, 0.0, 1.0)
		pb.show_percentage = false
		pb.custom_minimum_size = Vector2(90, 6)
		row.add_child(pb)
	return row


## Custom-drawn schedule strip: one lane per planned task, bar span = the
## scheduler's planned window, colour = live status.
func _gantt_strip(project: Dictionary, board, timeline: Array) -> Control:
	var strip := Control.new()
	strip.custom_minimum_size = Vector2(0, maxi(timeline.size() * 8 + 4, 20))
	var status_by_task: Dictionary = {}
	var active_frac: Dictionary = {}
	for t in project.get("tasks", []):
		var task: Dictionary = t
		var tid := str(task.get("task_id", ""))
		status_by_task[tid] = str(task.get("status", "pending"))
		var chore: Dictionary = board.find(str(task.get("chore_id", ""))) \
			if board != null else {}
		if not chore.is_empty():
			active_frac[tid] = clampf(float(chore.get("progress_h", 0.0))
				/ maxf(float(chore.get("chore_hours", 0.0)), 0.001), 0.0, 1.0)
	var span := 1.0
	for r in timeline:
		span = maxf(span, float((r as Dictionary).get("end_s", 0.0)))
	strip.draw.connect(func() -> void:
		var w := strip.size.x
		for i in timeline.size():
			var r := timeline[i] as Dictionary
			var tid := str(r.get("task_id", ""))
			var x0 := float(r.get("start_s", 0.0)) / span * w
			var x1 := maxf(float(r.get("end_s", 0.0)) / span * w, x0 + 2.0)
			var y := 2.0 + i * 8.0
			var status := str(status_by_task.get(tid, "pending"))
			var base := C_PENDING
			base.a = 0.35
			strip.draw_rect(Rect2(x0, y, x1 - x0, 6), base)
			match status:
				"done":
					strip.draw_rect(Rect2(x0, y, x1 - x0, 6), C_DONE)
				"skipped":
					strip.draw_rect(Rect2(x0, y, x1 - x0, 6), C_SKIPPED)
				_:
					var f := float(active_frac.get(tid, 0.0))
					if f > 0.0:
						strip.draw_rect(Rect2(x0, y, (x1 - x0) * f, 6), C_ACTIVE)
	)
	return strip


## The experiment loop: makespan across crew sizes and night shift, computed
## instantly from the scheduler. Honestly labelled a plan — needs, weather
## and morale will stretch it; the point is the SHAPE (where more hands stop
## helping, what the raise gates on).
func _whatif_block(iid: String, counts: Dictionary) -> Control:
	var vb := VBoxContainer.new()
	var head := Label.new()
	head.text = "What-if (planned makespan — the sim will stretch it):"
	head.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	head.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	vb.add_child(head)
	var roster: int = _bridge.roster_size_for(iid)
	# Six schedules per card per rebuild used to run here; the line depends
	# only on the design's counts and the crew on site, so it is cached.
	var ckey := "%s|%d" % [str(counts), roster]
	var line := str(_whatif_cache.get(ckey, ""))
	if line.is_empty():
		var tasks := NpcCrewPlan.linkage_fab_tasks(counts)
		var crews: Array = WHATIF_CREWS.duplicate()
		# The crew actually on site always gets a column (marked ▶).
		if roster > 0 and not crews.has(roster):
			crews.append(roster)
			crews.sort()
		for crew in crews:
			var sched := NpcCrewPlan.schedule(tasks, int(crew))
			var txt := "%.1fh" % (float(sched.get("makespan_s", 0.0)) / 3600.0) \
				if bool(sched.get("feasible", false)) else "can't raise"
			var cell := I18n.f("{crew} ppl: {txt}", {"crew": "%d" % int(crew), "txt": txt})
			if int(crew) == roster:
				cell = "▶ " + cell
			line += cell + "   "
		if _whatif_cache.size() > 64:
			_whatif_cache.clear()
		_whatif_cache[ckey] = line
	var lbl := Label.new()
	lbl.text = line.strip_edges()
	lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(lbl)
	var board = _bridge.chore_board_for(iid)
	if board != null:
		var night := CheckBox.new()
		night.text = "Night shift (site rule — chores ignore daily windows)"
		night.button_pressed = bool(board.rules.get("night_shift", false))
		night.toggled.connect(func(on: bool) -> void:
			board.set_rule("night_shift", on)
			if _bridge != null and _bridge.has_method("persist_work_config"):
				_bridge.call("persist_work_config", iid))
		vb.add_child(night)
	return vb


## The SIMULATED comparison, sitting under the planned one. Deliberately behind
## a button: a run is seconds of CPU, and this panel rebuilds every card every
## 0.75 s — auto-running would restart it four times a second. Results are
## cached on the PANEL (not the card) under a signature, so the rebuild
## repaints them instead of recomputing.
func _experiment_block(iid: String, project: Dictionary) -> Control:
	var vb := VBoxContainer.new()
	var sig := ""
	var setup: Dictionary = {}
	if _bridge.has_method("experiment_setup"):
		setup = _bridge.experiment_setup(iid, str(project.get("id", "")),
			get_tree().current_scene)
	if setup.is_empty():
		return vb
	sig = NpcExperimentLab.signature_for(setup)

	if _lab != null and _lab.is_running():
		var bar := ProgressBar.new()
		bar.min_value = 0.0
		bar.max_value = 1.0
		bar.value = _lab_progress
		bar.custom_minimum_size = Vector2(0, 10)
		vb.add_child(bar)
		var wait := Label.new()
		wait.text = "Simulating variants…"
		wait.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		vb.add_child(wait)
		return vb

	if sig == _lab_sig and not _lab_rows.is_empty():
		vb.add_child(_experiment_table())
		var again := Button.new()
		UITheme.style_button(again)
		again.text = "Re-run"
		again.pressed.connect(func() -> void: _start_experiment(setup, sig))
		vb.add_child(again)
		return vb

	var run := Button.new()
	UITheme.style_button(run)
	run.text = "🔬 Run sim comparison"
	run.tooltip_text = "Simulates the real crew under each rule — needs, morale, weather and daily windows included"
	run.pressed.connect(func() -> void: _start_experiment(setup, sig))
	vb.add_child(run)
	return vb


func _start_experiment(setup: Dictionary, sig: String) -> void:
	if _lab == null or not is_instance_valid(_lab):
		_lab = NpcExperimentLab.new()
		# Child of the PANEL, not the card — cards are destroyed and rebuilt
		# every refresh, which would kill a run in flight.
		add_child(_lab)
		_lab.progress.connect(func(f: float) -> void:
			# NEVER _refresh() from here: progress fires per frame, and a
			# refresh rebuilds every card. Store it; the 0.75 s tick paints it.
			_lab_progress = f)
		_lab.results_ready.connect(func(rows: Array, summary: Dictionary) -> void:
			_lab_rows = rows
			_lab_summary = summary
			_refresh())
	_lab_sig = sig
	_lab_rows = []
	_lab_progress = 0.0
	_lab.start(setup)


func _experiment_table() -> Control:
	var vb := VBoxContainer.new()
	var head := Label.new()
	head.text = "Simulated (real crew — needs, morale, weather, windows):"
	head.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	head.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	vb.add_child(head)
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 14)
	vb.add_child(grid)
	for h in ["Variant", "Simulated", "Planned", "Drag"]:
		var hl := Label.new()
		hl.text = h
		hl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		grid.add_child(hl)
	for r in _lab_rows:
		var rd := r as Dictionary
		var name_lbl := Label.new()
		name_lbl.text = str(rd.get("label", ""))
		grid.add_child(name_lbl)
		var status := str(rd.get("status", ""))
		var val := Label.new()
		match status:
			"done":
				val.text = "%.1f h" % float(rd.get("makespan_h", 0.0))
			"dnf":
				val.text = "—"
				val.tooltip_text = str(rd.get("dnf_reason", ""))
				val.add_theme_color_override("font_color", C_SKIPPED)
			"na":
				val.text = "n/a"
				val.add_theme_color_override("font_color", UITheme.C_TEXT_S)
			_:
				val.text = str(rd.get("dnf_reason", "—"))
				val.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		grid.add_child(val)
		var plan_lbl := Label.new()
		plan_lbl.text = "%.1f h" % float(rd.get("plan_h", 0.0)) \
			if float(rd.get("plan_h", 0.0)) > 0.0 else "—"
		grid.add_child(plan_lbl)
		var drag := Label.new()
		# -1 = no task graph to compare against. Show nothing rather than
		# claiming the whole makespan was overhead.
		var dh := float(rd.get("drag_h", -1.0))
		drag.text = "+%.1f h" % dh if (status == "done" and dh >= 0.0) else ""
		drag.add_theme_color_override("font_color", C_ACTIVE)
		grid.add_child(drag)
	if not _lab_summary.is_empty() and not str(_lab_summary.get("best_label", "")).is_empty():
		var best := Label.new()
		if not bool(_lab_summary.get("baseline_done", false)):
			best.text = I18n.f("Fastest: {best} ({best_h} h) — as it stands, the job never finishes", {
				"best": str(_lab_summary["best_label"]),
				"best_h": "%.1f" % (float(_lab_summary.get("best_h", 0.0))),
			})
		elif float(_lab_summary.get("saving_h", 0.0)) > 0.01:
			best.text = I18n.f("Fastest: {best} — {saving_h} h saved over how it stands", {
				"best": str(_lab_summary["best_label"]),
				"saving_h": "%.1f" % (float(_lab_summary.get("saving_h", 0.0))),
			})
		else:
			best.text = I18n.f("Nothing beats how it stands ({baseline_h} h)", {
				"baseline_h": "%.1f" % (float(_lab_summary.get("baseline_h", 0.0))),
			})
		best.add_theme_color_override("font_color", C_DONE)
		vb.add_child(best)
	var caveat := Label.new()
	caveat.text = "Fresh crew from the current hour · today's weather held · straight-line routes, no terrain · 15-minute resolution."
	caveat.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	caveat.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	caveat.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(caveat)
	return vb


## Same yield-first pattern as the work dock: the modals live on the graph
## view, which handles opening them over whatever is up.
func _open_work_modal(method: String) -> void:
	var sgv := ServiceLocator.graph()
	if sgv == null or not sgv.has_method(method):
		return
	var iid := ""
	if _bridge != null and _bridge.has_method("pop_driven_item_ids"):
		var ids: Array = _bridge.call("pop_driven_item_ids")
		if not ids.is_empty():
			iid = str(ids[0])
	if iid.is_empty():
		_np_error("Nobody to do the work — turn on Population Simulation for a habitat first.")
		return
	close()
	sgv.call(method, iid)


func _now_h() -> float:
	var main := get_tree().current_scene
	if main != null and main.has_method("get_absolute_hours"):
		return float(main.call("get_absolute_hours"))
	return 0.0
