class_name TourDirector
extends Node

## Runs the feature tour: an opening card, then every selected stop in file
## order (reset → title card → setup + run raced against the stop's budget →
## teardown → reset), then a closing card and `tour_manifest.json`.
##
## One stop going wrong never ends the tour: an overrun is cancelled and the
## tour moves on, and each stop prints exactly one verdict line
## ("tour PASS <id>" / "tour FAIL <id> — why") so the harness summary counts
## stops. The manifest carries per-stop frame numbers (Engine frames drawn) and
## wall-clock offsets so tools/tour.ps1 can cut the recording into chapters.
##
## Launched by playtest_harness `--capture=tour` (registry entry "tour"); the
## run happens in the harness sandbox, so nothing a stop does reaches the
## player's real world.

const MANIFEST_VERSION := 1
const INTRO_HOLD_S := 3.0
const OUTRO_HOLD_S := 3.0
const CARD_HOLD_S := 2.6
## Time the title card gets to itself before the demo starts moving.
const CARD_LEAD_S := 0.7
const TEARDOWN_BUDGET_S := 20.0
## The curtain between stops (TourCaptions.dip_to_black / reveal): a stop ends
## by fading to black, its teardown and the next stop's reset and setup happen
## out of sight, and the next stop lifts it on its first wait or move
## (TourContext.reveal) — at the latest REVEAL_MAX_S after it started. Before
## this every stop opened on the same reset view (Burning Man: the effigy and
## the camp) and cut to the demo.
const DIP_S := 0.45
const REVEAL_MAX_S := 2.2
## Transition styles (option `transition`):
##   dip    the curtain above: fade to black, setup out of sight, slow lift (default, as before)
##   quick  the same curtain, much shorter fades; the title card overlaps the first
##          moves of the demo, so nothing sits on black or on a still card
##   cut    no fades at all (black only for the frames the reset needs)
## The reset between stops is hidden behind the black in every style, so even
## "cut" shows a short black while the teardown runs; the styles trim every wait
## around it. `dip_s` fades out, `reveal_s` lifts, `lead_s` is how long the title
## card has the screen to itself, `card_s` how long it stays, `reveal_max_s` the
## latest a slow stop may keep the curtain down, `bookend_s` the opening / closing card.
const STYLES := {
	"dip": {"dip_s": 0.45, "reveal_s": 0.5, "lead_s": 0.7, "card_s": 2.6, "reveal_max_s": 2.2, "bookend_s": 3.0},
	"quick": {"dip_s": 0.15, "reveal_s": 0.2, "lead_s": 0.15, "card_s": 1.6, "reveal_max_s": 0.9, "bookend_s": 1.6},
	"cut": {"dip_s": 0.0, "reveal_s": 0.0, "lead_s": 0.1, "card_s": 1.4, "reveal_max_s": 0.5, "bookend_s": 1.2},
}
## The timeline bar during the tour: compact (the ruler + clips lane). The
## sandbox copies the player's tracks, and a full bar of seven data tracks
## took 27 % of the frame. TimelineUI.BAR_COMPACT.
const TOUR_BAR_MODE := 1

## Options (set before run()):
var shots_dir := "user://screenshots/tour"
var stop_ids: PackedStringArray = PackedStringArray()
var chapters: PackedStringArray = PackedStringArray()
var world_alias := ""
var include_optional := false
var pace := 1.0
var captions_on := true
var cards_on := true
## The harness report, to notice a script error raised during a stop.
var report: Object = null
var world_label := ""
## Movie Maker rate passed by tools/tour.ps1 (0 = read it off the command line).
var movie_fps_hint := 0
## Feature count on the opening card when the tour spans several worlds
## (tools/tour.ps1 runs one pass per world; 0 = this pass's count).
var intro_count := 0
## UI audit at every hero shot: "off", "report" (findings logged, never a
## FAIL) or "strict" (any ERROR finding fails the stop).
var audit_mode := "report"
## Transition style: "dip" | "quick" | "cut" (see STYLES).
var transition := "dip"
## Nudge cameras out of the trees (TourContext.clear_offset). Off = exactly where a stop asks.
var clear_views := true
## "What's New" selection: only stops dated on or after this (YYYY-MM-DD, "" = all).
var since := ""
## In-game "Show me around": no harness, Esc ends the tour after the current
## stop (ui_cancel reaches the director only when no modal took it).
var live := false
var _cancelled := false

var captions: TourCaptions = null
## The graph view's side panels (dashboard left, library / inspector right)
## while the tour has the graph up: collapsed, so the canvas fills the frame.
## A stop that shows the inspector asks for the right one
## (TourContext.graph_sidebars / graph_select). Reset by every baseline; the
## player's own state comes back when the tour ends.
var sidebars_open := [false, false]
## Chrome panels hidden for the tour (HudLayout ids): general HUD that is about the game,
## not the feature on screen. A stop's `keep_ui` ("hud") shows them again. The panels a
## feature owns (settlement HUD, work dock, ride dashboard, render card, alarms) stay.
const CHROME_IDS := ["weather", "scoreboard", "terrain_options", "optimizer_pill", "fun_meter",
	"hazard", "festival_vibe", "peak_score", "coast_flood", "toasts", "settlement_feed",
	"multiplayer_sync", "multiplayer_chat", "interaction_prompt"]
const UI_CLAIM := "feature_tour"
var _tab_hidden := false
var _graph: Node = null
var _sidebars_was := []
var _timeline: Node = null
var _bar_mode_was := -1
var _results: Array = []
## Tour time in seconds (game frames' delta, so a Movie Maker recording, whose
## frames are a fixed 1/fps apart however slowly they render, keeps budgets
## and chapter offsets in VIDEO time).
var _clock := 0.0
var _tour_t0 := 0.0
## Where the player stood when the tour began: every stop starts from there.
var _home := Transform3D()
var _home_cam_pitch := 0.0
var _has_home := false
## Where a world's tour starts, when the saved player position does not suit
## it (site metres, yaw in degrees, 0 = facing -Z). Burning Man's player stands
## inside a ring of placed art at the site centre, which filled every shot of
## a thing placed in front of them; 110 m south, facing the centre, puts the
## new things on open playa with the art as a backdrop.
## Mount Vernon's saved player stands under the pavilion roof pitched at the
## ground, and its site marker is on a bare hillside outside the detailed
## patch: 5 m south of the pavilion, facing south, looks across the forest to
## the fence and the deck. Walton's saved player stands in the festival
## crowd (21 people within 15 m filled every shot with bodies): 35 m back,
## facing the field, shows the buses, the art, the camps and the forest.
## Chosen with tools/diag/tour_start_probe.gd (2026-10-29).
const WORLD_STARTS := {
	"burningman": {"x": 0.0, "z": 110.0, "yaw_deg": 0.0},
	"mtvernon": {"x": -16.0, "z": -7.6, "yaw_deg": 180.0},
	"walton": {"x": 808.5, "z": 214.0, "yaw_deg": 180.0},
}


## One value of the active transition style.
func _style(key: String) -> float:
	return float((STYLES.get(transition, STYLES["dip"]) as Dictionary)[key])


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# After SolarUI, which re-pushes clouds and rain from the weather each frame.
	process_priority = 1000


## Set by TourContext.clear_sky(); released by every baseline.
var clear_sky_hold := false
## What the hold switched off (microclimate fog), handed back on release.
var _clear_applied := false
var _clear_mc_was := true


## The crosshair prompt ("[O] Fly FPV Drone") is about where the PLAYER
## stands, not the feature on screen; InteractionFocus re-shows it every
## frame, so it is held hidden every frame while the tour runs.
var _prompt: CanvasLayer = null
var _prompt_was := false


func cancel() -> void:
	_cancelled = true


func _unhandled_input(event: InputEvent) -> void:
	if live and not _cancelled and event.is_action_pressed("ui_cancel"):
		cancel()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	_clock += delta
	if clear_sky_hold:
		_apply_clear_sky()
	elif _clear_applied:
		_release_clear_sky()
	if _prompt != null and is_instance_valid(_prompt) and _prompt.visible:
		_prompt.visible = false
	_hold_sidebars()
	_hold_ui()


## Hide (or keep) the chrome for the stop about to run: the HUD claim and the timeline
## bar (hidden, tab and all, unless the stop keeps it; compact when it does).
func _apply_ui(ctx: TourContext, stop: TourStop) -> void:
	var keep: PackedStringArray = stop.keep_ui if stop != null else PackedStringArray()
	var hl := ctx.klass("HudLayout")
	if hl != null:
		if "hud" in keep:
			hl.call("release", UI_CLAIM)
		else:
			hl.call("claim", UI_CLAIM, {"hide_ids": CHROME_IDS})
	if _timeline != null and is_instance_valid(_timeline) and _timeline.has_method("set_bar_mode"):
		var show_bar := "timeline" in keep
		_timeline.call("set_bar_mode", TOUR_BAR_MODE if show_bar else 2, false)
		_tab_hidden = not show_bar


## The hidden bar leaves a small "Timeline" tab; the tour hides that too.
func _hold_ui() -> void:
	if _tab_hidden and _timeline != null and is_instance_valid(_timeline):
		var tab: Variant = _timeline.get("_bar_tab")
		if tab is CanvasItem and (tab as CanvasItem).visible:
			(tab as CanvasItem).visible = false


func _release_ui(ctx: TourContext) -> void:
	var hl := ctx.klass("HudLayout")
	if hl != null:
		hl.call("release", UI_CLAIM)
	_tab_hidden = false


## A world whose deploy schedule says everybody has already left (Walton's ARRIVE and LEAVE
## events are in the past at tour time) shows an empty site. In a harness run (the sandbox
## copy, never a live in-game tour) the drive events are dropped so the people are on site.
func _ensure_people(ctx: TourContext) -> void:
	if live or ctx.graph == null or not ctx.graph.has_method("site_deploy"):
		return
	var dir: Variant = ctx.graph.call("site_deploy")
	if dir == null or ctx.main == null:
		return
	var now_h := float(ctx.main.call("get_absolute_hours"))
	if bool(dir.call("people_present_at", now_h)):
		return
	var dropped := 0
	for e in (dir.call("events") as Array):
		var ed := e as Dictionary
		var act := str(ed.get("action", ""))
		if act == "arrive" or act == "leave":
			if bool(dir.call("remove_event", str(ed.get("id", "")))):
				dropped += 1
	if dropped > 0:
		print("tour: the site's people were away; dropped %d arrive/leave event(s) in this sandbox" % dropped)


func _hold_sidebars() -> void:
	if _graph == null or not is_instance_valid(_graph) or _sidebars_was.is_empty() \
			or not bool(_graph.get("visible")):
		return
	if bool(_graph.get("_sidebar_l_open")) != bool(sidebars_open[0]) \
			or bool(_graph.get("_sidebar_r_open")) != bool(sidebars_open[1]):
		_graph.set("_sidebar_l_open", bool(sidebars_open[0]))
		_graph.set("_sidebar_r_open", bool(sidebars_open[1]))
		_graph.call("_apply_layout")


func _apply_clear_sky() -> void:
	var main: Node = null
	for child in get_tree().root.get_children():
		if "day_time" in child and "sun" in child:
			main = child
			break
	if main == null:
		return
	if not _clear_applied:
		_clear_applied = true
		var mc := get_node_or_null("/root/Microclimate")
		if mc != null:
			_clear_mc_was = bool(mc.get("enabled"))
			mc.call("set_enabled", false)
		# The layered cloud deck (cloud detail 1 and up) is cleared at its driver.
		var deck_drv := main.get_node_or_null("CloudSky")
		if deck_drv != null and deck_drv.has_method("force_clear"):
			deck_drv.call("force_clear")
	main.set("clouds_cutoff", 1.0)
	main.set("clouds_weight", 0.0)
	main.set("cirrus_amount", 0.0)
	var precip := main.get_node_or_null("PrecipitationVfx") as Node3D
	if precip != null:
		precip.visible = false
	var env: Variant = main.get("environment")
	if env is WorldEnvironment and env.environment != null and env.environment.sky != null:
		var mat: Material = env.environment.sky.sky_material
		if mat is ShaderMaterial:
			mat.set_shader_parameter("clouds_cutoff", 1.0)
			mat.set_shader_parameter("clouds_weight", 0.0)
			mat.set_shader_parameter("cirrus_amount", 0.0)


## Hand back what the clear-sky hold switched off (the clouds themselves come
## back on the weather's next push).
func _release_clear_sky() -> void:
	_clear_applied = false
	var mc := get_node_or_null("/root/Microclimate")
	if mc != null:
		mc.call("set_enabled", _clear_mc_was)
	for child in get_tree().root.get_children():
		if "day_time" in child and "sun" in child:
			var deck_drv := child.get_node_or_null("CloudSky")
			if deck_drv != null and deck_drv.has_method("clear_forced"):
				deck_drv.call("clear_forced")
			var precip := child.get_node_or_null("PrecipitationVfx") as Node3D
			if precip != null:
				precip.visible = true
			break


func run() -> Dictionary:
	DirAccess.make_dir_recursive_absolute(shots_dir)
	captions = TourCaptions.new()
	captions.name = "TourCaptions"
	add_child(captions)
	var all := TourCatalog.all_stops()
	var chosen := TourCatalog.select(all, stop_ids, chapters, world_alias, include_optional, since)
	print("tour: %d of %d stop(s) on %s — %s" % [chosen.size(), all.size(),
		world_alias if not world_alias.is_empty() else "any world",
		", ".join(chosen.map(func(s: TourStop) -> String: return s.id))])
	var t0 := _clock
	_tour_t0 = t0
	var f0 := Engine.get_frames_drawn()
	var ctx := _make_ctx()
	ctx.refresh_handles()
	# A world saved with the survey drone up loads flying it: land it first,
	# so the tour's home is where the player stands, seen from their eyes.
	if ctx.player != null and bool(ctx.player.get("is_fpv_drone_mode")):
		ctx.player.call("toggle_remote_drone_view")
		await ctx.frames(3)
	if ctx.player != null and WORLD_STARTS.has(world_alias):
		var ws: Dictionary = WORLD_STARTS[world_alias]
		var sx := float(ws["x"])
		var sz := float(ws["z"])
		ctx.player.global_transform = Transform3D(Basis(Vector3.UP, deg_to_rad(float(ws["yaw_deg"]))),
			Vector3(sx, ctx.ground_y(sx, sz) + 0.1, sz))
		if ctx.player is CharacterBody3D:
			(ctx.player as CharacterBody3D).velocity = Vector3.ZERO
		var pc0 := ctx.player.get_node_or_null("CameraArm/Camera3D") as Camera3D
		if pc0 != null:
			pc0.rotation.x = 0.0
		await ctx.frames(3)
	if ctx.player != null:
		_home = ctx.player.global_transform
		var pc := ctx.player.get_node_or_null("CameraArm/Camera3D") as Camera3D
		_home_cam_pitch = pc.rotation.x if pc != null else 0.0
		_has_home = true
	# The "[O] Fly FPV Drone" style prompts are about where the PLAYER stands,
	# not about the feature on screen — off for the whole tour.
	if ctx.main != null:
		_prompt = ctx.main.get_node_or_null("UILayer/InteractionPromptUI") as CanvasLayer
	_prompt_was = _prompt != null and _prompt.visible
	if ctx.main != null:
		_timeline = ctx.main.get_node_or_null("UILayer/TimelineUI")
	_graph = ctx.graph
	if _graph != null and "_sidebar_l_open" in _graph and _graph.has_method("_apply_layout"):
		_sidebars_was = [bool(_graph.get("_sidebar_l_open")), bool(_graph.get("_sidebar_r_open"))]
	if _timeline != null and _timeline.has_method("set_bar_mode"):
		_bar_mode_was = int(_timeline.call("get_bar_mode"))
		_timeline.call("set_bar_mode", TOUR_BAR_MODE, false)
	if cards_on:
		captions.dip_to_black(0.0)
	_baseline(ctx, NAN)
	_apply_ui(ctx, null)
	_ensure_people(ctx)
	var n_intro := intro_count if intro_count > 0 else chosen.size()
	if cards_on and not chosen.is_empty():
		var intro_title := "SIMbiogenesis"
		var intro_sub := I18n.f("A quick tour of what it can do — {n_intro}", {"n_intro": UiText.count(n_intro, "feature")})
		if not since.is_empty():
			intro_title = "What's new"
			intro_sub = I18n.f("Since {since} — {n_intro}", {"since": since, "n_intro": UiText.count(n_intro, "feature")})
		captions.show_full(intro_title, intro_sub, _style("bookend_s") * pace)
		await _hold((_style("bookend_s") + 1.1) * pace)
	for s0 in chosen:
		if _cancelled:
			break
		await _run_stop(s0 as TourStop)
	if cards_on and not chosen.is_empty():
		ctx.refresh_handles()
		captions.show_full("That's the tour" if not _cancelled else "Tour ended", I18n.f("SIMbiogenesis · {n_intro} · docs/FEATURES.md", {"n_intro": UiText.count(n_intro, "feature")}), _style("bookend_s") * pace)
		await _hold((_style("bookend_s") + 1.1) * pace)
	if _prompt != null and is_instance_valid(_prompt):
		_prompt.visible = _prompt_was
	_prompt = null
	_release_ui(ctx)
	if _timeline != null and is_instance_valid(_timeline) and _bar_mode_was >= 0:
		_timeline.call("set_bar_mode", _bar_mode_was, false)
	if _graph != null and is_instance_valid(_graph) and not _sidebars_was.is_empty():
		_graph.set("_sidebar_l_open", bool(_sidebars_was[0]))
		_graph.set("_sidebar_r_open", bool(_sidebars_was[1]))
		_graph.call("_apply_layout")
	_sidebars_was = []
	captions.clear_all()
	var passed := _results.filter(func(r: Dictionary) -> bool: return r["status"] == "PASS").size()
	var manifest := {
		"version": MANIFEST_VERSION,
		"generated": Time.get_datetime_string_from_system(),
		"git_commit": _git_commit(),
		"world": world_alias,
		"world_label": world_label,
		"resolution": [int(get_viewport().get_visible_rect().size.x), int(get_viewport().get_visible_rect().size.y)],
		"pace": pace,
		"movie": _movie_info(),
		"start_frame": f0,
		"end_frame": Engine.get_frames_drawn(),
		"duration_s": snappedf(_clock - t0, 0.01),
		"chapters_order": TourStop.CHAPTERS,
		"stops": _results,
		"passed": passed,
		"total": _results.size(),
	}
	var f := FileAccess.open("%s/tour_manifest.json" % shots_dir, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(manifest, "\t"))
		f.close()
	print("tour: %d of %d stop(s) passed — %s" % [passed, _results.size(),
		ProjectSettings.globalize_path(shots_dir)])
	captions.queue_free()
	return manifest


func _make_ctx() -> TourContext:
	var ctx := TourContext.new()
	ctx.host = self
	ctx.captions = captions
	ctx.pace = pace
	ctx.reveal_s = _style("reveal_s")
	ctx.clear_views = clear_views
	ctx.audit_mode = audit_mode
	return ctx


func _run_stop(stop: TourStop) -> void:
	var ctx := _make_ctx()
	ctx.stop = stop
	ctx.refresh_handles()
	ctx.stop_dir = "%s/stops/%s" % [shots_dir, stop.id]
	DirAccess.make_dir_recursive_absolute(ctx.stop_dir)
	_baseline(ctx, stop.hour)
	_apply_ui(ctx, stop)
	await ctx.frames(2)
	UiAudit.reset_canvas_truncations()
	var err0 := _script_error_count()
	var t0 := _clock
	var f0 := Engine.get_frames_drawn()
	var hints := TourContext.open_hints(stop)
	print("tour: ▶ %s — %s" % [stop.id, stop.title])
	if cards_on:
		captions.show_card(stop.chapter, stop.title, stop.summary, hints, _style("card_s") * pace)
	await _hold(_style("lead_s") * pace)
	var done := [false]
	_body(stop, ctx, done)
	var budget := stop.budget_s * maxf(pace, 0.5)
	var timed_out := false
	while not done[0]:
		if not ctx.revealed and _clock - t0 > _style("reveal_max_s"):
			ctx.reveal()
		if _script_error_count() > err0:
			ctx.failures.append("a script error was raised during the stop")
			break
		if _clock - t0 > budget:
			timed_out = true
			ctx.failures.append(I18n.f("ran past its {budget} s budget", {"budget": "%.0f" % budget}))
			break
		if _cancelled:
			ctx.failures.append("ended by the player")
			break
		await get_tree().process_frame
	if not done[0]:
		ctx.cancelled = true
		ctx.release_held()
		var grace := _clock + 3.0
		while not done[0] and _clock < grace:
			await get_tree().process_frame
	# Into the curtain: the teardown, the reset and the next stop's setup
	# happen out of sight.
	if cards_on:
		if not ctx.revealed:
			ctx.reveal()
		captions.fade_words(_style("dip_s"))
		captions.dip_to_black(_style("dip_s"))
		var dip_end := _clock + _style("dip_s") + 0.05
		while _clock < dip_end:
			await get_tree().process_frame
	else:
		ctx.revealed = true
	# Teardown runs un-cancelled: it is what puts the game back.
	ctx.cancelled = false
	var tdone := [false]
	_teardown(stop, ctx, tdone)
	var tdead := _clock + TEARDOWN_BUDGET_S
	while not tdone[0] and _clock < tdead:
		await get_tree().process_frame
	if not tdone[0]:
		ctx.failures.append("teardown did not finish")
	ctx.hud_restore()
	ctx.restore_vegetation()
	if ctx.clear_moves > 0:
		ctx.notes.append("clear view: %d camera placement(s) moved, up to %.1f m" % [ctx.clear_moves, ctx.clear_max_m])
	if ctx.hero_png.is_empty():
		ctx.failures.append("no hero screenshot")
	if not ctx.ui_audit.is_empty():
		HarnessReport.write_json("%s/ui_audit.json" % ctx.stop_dir, ctx.ui_audit)
		# Lower-case "uiaudit" and "error(s)": report mode must never trip the
		# harness's FAIL token counter.
		print("uiaudit %s: %s" % [stop.id, UiAudit.summary_line(ctx.ui_audit)])
		if audit_mode == "strict" and int(ctx.ui_audit.get("errors", 0)) > 0:
			ctx.failures.append(I18n.f("UI audit: {ui_audit}", {"ui_audit": UiAudit.summary_line(ctx.ui_audit)}))
	ctx.refresh_handles()
	_baseline(ctx, NAN)
	await ctx.frames(3)
	var secs := _clock - t0
	var status := "PASS" if ctx.failures.is_empty() else ("TIMEOUT" if timed_out else "FAIL")
	var rec := stop.meta()
	rec["open_hints"] = Array(hints)
	rec["key"] = HarnessInput.action_label(stop.action)
	rec["status"] = status
	rec["failures"] = Array(ctx.failures)
	rec["notes"] = Array(ctx.notes)
	rec["secs"] = snappedf(secs, 0.1)
	rec["start_frame"] = f0
	rec["end_frame"] = Engine.get_frames_drawn()
	rec["start_s"] = snappedf(t0 - _tour_t0, 0.01)
	rec["end_s"] = snappedf(_clock - _tour_t0, 0.01)
	rec["dir"] = "stops/%s" % stop.id
	rec["hero"] = "stops/%s/hero.jpg" % stop.id if not ctx.hero_jpg.is_empty() else ""
	rec["hero_png"] = "stops/%s/hero.png" % stop.id if not ctx.hero_png.is_empty() else ""
	rec["shots"] = ctx.shots
	if not ctx.ui_audit.is_empty():
		rec["ui_audit"] = {"errors": ctx.ui_audit.get("errors", 0), "warnings": ctx.ui_audit.get("warnings", 0),
			"counts": ctx.ui_audit.get("counts", {}), "file": "stops/%s/ui_audit.json" % stop.id}
	_results.append(rec)
	if status == "PASS":
		print("tour PASS %s (%.1f s)" % [stop.id, secs])
	else:
		print("tour FAIL %s (%.1f s) — %s" % [stop.id, secs, "; ".join(ctx.failures)])


## The director's own pauses (the opening card, the card's lead-in). Not
## ctx.wait(): that lifts the curtain, and the stop has not framed its shot yet.
func _hold(seconds: float) -> void:
	var end := _clock + seconds
	while _clock < end:
		await get_tree().process_frame


func _body(stop: TourStop, ctx: TourContext, done: Array) -> void:
	await stop.setup(ctx)
	if not ctx.cancelled:
		await stop.run(ctx)
	done[0] = true


func _teardown(stop: TourStop, ctx: TourContext, done: Array) -> void:
	await stop.teardown(ctx)
	done[0] = true


func _script_error_count() -> int:
	if report == null:
		return 0
	var arr: Variant = report.get("script_errors")
	return (arr as Array).size() if arr is Array else 0


## Put the game in its tour-neutral state: first person, on foot, no overlay
## or lab up, no forced weather, HUD shown, tour camera released, the clock
## running at real time (people walk, clouds move) at `hour` if given.
func _baseline(ctx: TourContext, hour: float) -> void:
	clear_sky_hold = false
	sidebars_open = [false, false]
	ctx.release_held()
	ctx.release_camera()
	var main := ctx.main
	if main == null:
		return
	var graph := ctx.graph
	if graph != null:
		if graph.has_method("close_hydro_lab"):
			graph.call("close_hydro_lab")
		if bool(graph.get("visible")) and graph.has_method("close_graph_view"):
			graph.call("close_graph_view")
	var soi := ctx.autoload("SoiService")
	if soi != null and bool(soi.get("snowglobe_active")):
		soi.call("exit_snowglobe")
	if main.has_method("close_festival_mode"):
		main.call("close_festival_mode")
	var sv: Variant = main.get("settlement_view")
	if sv != null and is_instance_valid(sv) and bool(sv.call("is_open")):
		sv.call("close")
	var p := ctx.player
	if p != null:
		ctx.set_player_visible(true)
		if bool(p.get("is_fpv_drone_mode")) and p.has_method("toggle_remote_drone_view"):
			p.call("toggle_remote_drone_view")
		if bool(p.get("is_riding")) and p.has_method("_dismount_vehicle"):
			p.call("_dismount_vehicle")
		if _has_home and not bool(p.get("is_riding")):
			p.global_transform = _home
			if p is CharacterBody3D:
				(p as CharacterBody3D).velocity = Vector3.ZERO
			var pc := p.get_node_or_null("CameraArm/Camera3D") as Camera3D
			if pc != null:
				pc.rotation.x = _home_cam_pitch
	var pp := ctx.klass("PlayerPrefs")
	if pp != null and str(pp.call("camera_mode")) != "first":
		pp.call("set_camera_mode", "first")
	if ctx.loader != null:
		var tb: Variant = ctx.loader.get("_edit_toolbar_ui")
		if tb != null and is_instance_valid(tb) and bool((tb as Control).visible) and (tb as Object).has_method("_exit_mode"):
			tb.call("_exit_mode")
	var xw := ctx.autoload("ExtremeWeather")
	if xw != null and xw.has_method("clear_forced"):
		xw.call("clear_forced")
	if bool(main.get("analemma_mode")):
		main.set("analemma_mode", false)
	for c in main.get_children():
		if c is CanvasLayer and c.name == "UILayer":
			(c as CanvasLayer).visible = true
	if _timeline != null and is_instance_valid(_timeline) and _bar_mode_was >= 0 \
			and int(_timeline.call("get_bar_mode")) != TOUR_BAR_MODE:
		_timeline.call("set_bar_mode", TOUR_BAR_MODE, false)
	ctx.run_clock(1.0)
	if not is_nan(hour):
		ctx.set_hour(hour)


func _git_commit() -> String:
	var out: Array = []
	if OS.execute("git", ["-C", ProjectSettings.globalize_path("res://"), "rev-parse", "--short", "HEAD"], out) == 0 \
			and not out.is_empty():
		return str(out[0]).strip_edges()
	return ""


## Is Godot's Movie Maker writing this run (`--write-movie <file>`), and at
## what rate (`--fixed-fps`, else the project's movie_writer fps)?
func _movie_info() -> Dictionary:
	var path := ""
	var fps := int(ProjectSettings.get_setting("editor/movie_writer/fps", 60))
	var args := OS.get_cmdline_args()
	for i in args.size():
		if args[i] == "--write-movie" and i + 1 < args.size():
			path = args[i + 1]
		elif args[i] == "--fixed-fps" and i + 1 < args.size():
			fps = int(args[i + 1])
	if movie_fps_hint > 0:
		fps = movie_fps_hint
	return {"recording": not path.is_empty() or movie_fps_hint > 0, "file": path, "fps": fps}
