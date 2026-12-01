class_name OptimizerLoop
extends Node

## The optimizer's loop, in game (F-008 Phase 1: deterministic code only, no
## model yet). A child of Main ("Optimizer"), ServiceLocator key "optimizer".
##
##   BASELINE  simulate things as they are over the windows (OptimizerWindows)
##   DIAGNOSE  weak spots (OptimizerDiagnose)
##   PROPOSE   a subject (an existing rule to retune, or an idea seeded from a
##             weak spot) and K numbers to try (OptimizerTuner)
##   SIMULATE  the K versions (OptimizerBatch), screened at 15-min steps —
##             without the resource sim when nothing they touch needs it
##   JUDGE     OptimizerScore against the baseline; the tuner moves on
##   CONFIRM   when a subject is done and beat the baseline: the best version
##             again at 5-min steps over every window; kept → an idea waits
##             for the player ("Keep in game" / "Decline" / "Test again").
## A player edit (struct_rev / user_rev moving) or 30 minutes start it over
## from a fresh baseline. Each frame the gate (OptimizerGate) says whether
## and how hard it may work; it never claims a FramePacer frame, it gives
## the frame up when another heavy job already took it. Nothing live is
## changed until the player keeps an idea.

signal changed
signal idea_kept(idea_id: String)

const SCREEN_STEP_H := 0.25
const CONFIRM_STEP_H := 1.0 / 12.0
const PER_ROUND := 4
const REBASE_S := 1800.0
const MAX_SUBJECTS := 12
const MAX_SEEDS := 6
const SNAPSHOT_PREFIX := "Before optimizer: "
const MAX_SNAPSHOTS := 10
const PREFS := "user://optimizer_prefs.cfg"

## Stages for the dock's strip, in order.
const STAGES := ["baseline", "weak_spots", "ideas", "simulating", "judging", "confirming"]
const STAGE_WORDS := {"idle": "Stopped", "baseline": "Things as they are", "weak_spots": "Weak spots",
	"ideas": "Ideas", "simulating": "Trying them", "judging": "Comparing", "confirming": "Checking the best",
	"done": "Done for now"}

var running := false
var stage := "idle"
var status_words := ""
var gate: Dictionary = {}
var iteration := 0
var weak_spots: Array = []
var current_words := ""
var current_series: Array = []    # [{series, color, band}] for the chart
var current_span := PackedFloat64Array([0.0, 0.0])
var best_gain_pct := NAN
var store: OptimizerStore = OptimizerStore.new()
var journal: OptimizerJournal = OptimizerJournal.new()
var session_start_unix := 0
## A test can pin the gate's inputs (null = read the game).
var gate_override: Variant = null

var _main: Node = null
var _view: Node = null
var _su: Node = null
var _clock: Object = null
var _model: GraphModel = null
var _base_graph: Dictionary = {}
var _windows: Array = []
var _cat: Dictionary = {}
var _roles: Dictionary = {}
var _revs := Vector2i(-1, -1)
var _base_cache: Dictionary = {}   # "<step>|<flow>" -> [window run]
var _subjects: Array = []
var _subject: Dictionary = {}
var _tuner: Dictionary = {}
var _tun: Array = []
var _round: Array = []             # [{values, patch, words}] being simulated
var _batch: OptimizerBatch = null
var _batch_kind := ""              # "baseline" | "round" | "confirm"
var _batch_flow := false
var _batch_step := SCREEN_STEP_H
var _best_round: Dictionary = {}   # {values, patch, words, judge}
var _started_s := 0.0
var _idle_s := 0.0
var _frame_ms := 16.7
var _dirty_t := -1.0
var _now_kwh := 0.0
var _bat: Dictionary = {}


func _ready() -> void:
	set_process(false)
	process_mode = Node.PROCESS_MODE_ALWAYS
	ServiceLocator.provide(&"optimizer", self)


func setup(main: Node) -> void:
	_main = main


# --- public ---------------------------------------------------------------------

func start() -> String:
	var why := _bind()
	if not why.is_empty():
		status_words = why
		changed.emit()
		return why
	if not _files_loaded:
		_load_files()
	running = true
	session_start_unix = int(Time.get_unix_time_from_system())
	_begin_baseline()
	set_process(true)
	journal.add("note", I18n.t("Started"), _now_abs())
	_mark_dirty()
	return ""


func stop() -> void:
	running = false
	stage = "idle"
	_batch = null
	status_words = I18n.t("Stopped")
	set_process(false)
	_save_now()
	changed.emit()


func is_running() -> bool:
	return running


func goals() -> Dictionary:
	return store.goals


func set_goals(g: Dictionary) -> void:
	_ensure_bound_for_read()
	store.goals = OptimizerGoals.normalized(g)
	_mark_dirty()
	if running:
		_begin_baseline()
	changed.emit()


func set_padlock(item_id: String, on: bool) -> void:
	_ensure_bound_for_read()
	store.set_padlock(item_id, on)
	_mark_dirty()
	if running:
		_begin_baseline()
	changed.emit()


func set_role(item_id: String, role: String) -> void:
	var g := store.goals.duplicate(true)
	var r: Dictionary = g.get("roles", {})
	r[item_id] = role
	g["roles"] = r
	set_goals(g)


## Loads the dock lists: [{id, name, watts, role, locked}].
func load_rows() -> Array:
	_ensure_bound_for_read()
	var out: Array = []
	if _model == null:
		return out
	for it in _model.items:
		var ty := str(it.get("type", ""))
		if not (ty in OptimizerVocab.TARGET_TYPES) or not OptimizerVocab.is_switchable(it):
			continue
		var sp: Dictionary = it.get("specs", {})
		if bool(sp.get("is_virtual", false)) or bool(it.get("is_ghost", false)):
			continue
		var iid := str(it.get("id", ""))
		out.append({"id": iid, "name": str(sp.get("name", iid)), "watts": OptimizerVocab.watts_of(sp),
			"role": OptimizerGoals.role_of(store.goals, it), "locked": bool(store.padlocks.get(iid, false))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["watts"]) > float(b["watts"]))
	return out


func ideas_waiting() -> Array:
	return store.waiting()


## Writes the idea's rules into the live graph as a player edit (one undo
## step), after saving a snapshot fork. Returns "" or why not.
func keep_idea(idea_id: String) -> String:
	_ensure_bound_for_read()
	var rec := store.get_idea(idea_id)
	if rec.is_empty():
		return I18n.t("That idea is gone.")
	if _model == null or _view == null:
		return I18n.t("There is no graph to change.")
	var taken := WorldTaken.reason(_view)
	if not taken.is_empty():
		return I18n.f("Not now: {why}.", {"why": I18n.t(taken)})
	var live := _model.serialize()
	var patched := OptimizerRule.apply_patch(live, rec.get("patch", {}))
	var touched := OptimizerRule.touched_items(rec.get("patch", {}))
	if touched.is_empty():
		return I18n.t("The idea changes nothing.")
	_snapshot_fork(live, str(rec.get("words", "")))
	# One undo must land exactly before the keep: history holds states AFTER
	# edits, and an edit made without a push (model.update_item from a tool)
	# leaves an older state on top. Push the live one first unless the top
	# already has these automations.
	if _view.has_method("_push_history") and not _history_top_matches(live, touched):
		_view.call("_push_history")
	var by := {}
	for it in patched.get("items", []):
		by[str(it.get("id", ""))] = it
	_view.set("_history_suppress", true)
	for iid in touched:
		var it: Dictionary = by.get(str(iid), {})
		if not it.is_empty():
			_model.update_item(str(iid), {"specs": (it["specs"] as Dictionary).duplicate(true)})
	_view.set("_history_suppress", false)
	if _view.has_method("_push_history"):
		_view.call("_push_history")
	var insp: Variant = _view.get("_inspector_panel")
	if insp != null and (insp as Object).has_method("sync_all_load_automations"):
		(insp as Object).call("sync_all_load_automations", _model)
	if _view.has_method("_mark_dirty_for_autosave"):
		_view.call("_mark_dirty_for_autosave")
	store.set_status(idea_id, "kept")
	journal.add("applied", I18n.f("Kept in game: {w}", {"w": str(rec.get("words", ""))}), _now_abs(),
		float(rec.get("gain_pct", NAN)), str(rec.get("key", "")))
	_mark_dirty()
	idea_kept.emit(idea_id)
	changed.emit()
	return ""


func _history_top_matches(live: Dictionary, touched: Array) -> bool:
	var h: Variant = _view.get("_history")
	if h == null:
		return true
	var stack: Variant = (h as Object).get("_stack")
	var cur := int((h as Object).get("_cursor"))
	if not (stack is Array) or cur < 0 or cur >= (stack as Array).size():
		return false
	var top: Dictionary = stack[cur]
	return _autos_of(top, touched) == _autos_of(live, touched)


static func _autos_of(g: Dictionary, ids: Array) -> String:
	var out := {}
	for it in g.get("items", []):
		if it is Dictionary and ids.has(str(it.get("id", ""))):
			out[str(it["id"])] = ((it.get("specs", {}) as Dictionary).get("graph_automations", []))
	return JSON.stringify(out)


func decline_idea(idea_id: String) -> void:
	if store.set_status(idea_id, "declined"):
		var rec := store.get_idea(idea_id)
		journal.add("declined", str(rec.get("words", "")), _now_abs(), NAN, str(rec.get("key", "")))
		_mark_dirty()
		changed.emit()


## Put the idea's subject back at the front of the queue.
func test_again(idea_id: String) -> void:
	var rec := store.get_idea(idea_id)
	if rec.is_empty():
		return
	store.set_status(idea_id, "declined")
	var subj: Dictionary = rec.get("subject", {})
	if not subj.is_empty():
		_subjects.push_front(subj)
	if not running:
		start()
	elif stage == "done":
		_next_subject()
	changed.emit()


func briefing() -> String:
	return journal.briefing(session_start_unix if session_start_unix > 0 else 0)


func compact_text() -> String:
	if not running:
		return I18n.t("Optimizer")
	var parts: Array = [I18n.t("Optimizer")]
	parts.append(I18n.f("round {n}", {"n": "%d" % iteration}))
	if is_finite(best_gain_pct):
		parts.append(I18n.f("best +{g} %", {"g": "%.1f" % best_gain_pct}))
	var w := store.waiting().size()
	if w > 0:
		parts.append(UiText.count(w, "idea") + " " + I18n.t("waiting"))
	return " · ".join(PackedStringArray(parts))


# --- binding / files ----------------------------------------------------------------

func _bind() -> String:
	if _main == null:
		_main = get_parent()
	_view = ServiceLocator.graph() if ServiceLocator.graph() != null else (_main.find_child("SystemGraphView", true, false) if _main != null else null)
	_model = _view.get("model") if _view != null else null
	_su = CalibrationExperiment._find_solar_ui(_main)
	_clock = _main.get("clock") if _main != null else null
	if _model == null or _su == null or _clock == null:
		return I18n.t("The optimizer needs a world with a power system.")
	return ""


func _ensure_bound_for_read() -> void:
	if _model == null:
		_bind()
	if not _files_loaded:
		_load_files()


var _files_loaded := false


func _load_files() -> void:
	var p := OptimizerStore.path_for_view(_view)
	if p.is_empty():
		return
	store = OptimizerStore.load_from(p)
	journal = OptimizerJournal.load_from(OptimizerStore.path_for_view(_view, OptimizerJournal.KIND))
	_files_loaded = true


func _mark_dirty() -> void:
	_dirty_t = 2.0


func _save_now() -> void:
	_dirty_t = -1.0
	if _view == null:
		return
	var p := OptimizerStore.path_for_view(_view)
	if p.is_empty():
		return
	store.save_to(p)
	journal.save_to(OptimizerStore.path_for_view(_view, OptimizerJournal.KIND))


func _snapshot_fork(graph: Dictionary, words: String) -> void:
	var path := ExperimentStore.path_for_view(_view)
	if path.is_empty():
		return
	var es := ExperimentStore.load_from(path)
	es.add_fork(SNAPSHOT_PREFIX + words.left(60), graph, I18n.t("The world just before the optimizer changed it."))
	var snaps: Array = es.forks.filter(func(f: Dictionary) -> bool: return str(f["name"]).begins_with(SNAPSHOT_PREFIX))
	while snaps.size() > MAX_SNAPSHOTS:
		es.remove(str(snaps[0]["id"]))
		snaps.remove_at(0)
	es.save_to(path)


func _now_abs() -> float:
	return float(_main.call("get_absolute_hours")) if _main != null and _main.has_method("get_absolute_hours") else NAN


# --- the loop -----------------------------------------------------------------------

func _begin_baseline() -> void:
	if _bind() != "":
		stop()
		return
	_base_graph = _model.serialize()
	_revs = Vector2i(int(_model.get("struct_rev")), int(_model.get("user_rev")))
	_cat = OptimizerVocab.catalog_for(_base_graph, store.goals, store.padlocks)
	_roles = {}
	for it in _model.items:
		_roles[str(it.get("id", ""))] = OptimizerGoals.role_of(store.goals, it)
	_bat = ExperimentEvaluator.battery_of(_su)
	_now_kwh = float(_su.get("battery_kwh_stored")) if _su.get("battery_kwh_stored") != null else 0.5 * float(_bat["cap_kwh"])
	_windows = OptimizerWindows.build(_now_abs(), float(store.goals.get("days", 3.0)))
	_base_cache.clear()
	_subjects.clear()
	_subject = {}
	_started_s = 0.0
	weak_spots.clear()
	current_words = ""
	iteration = 0
	best_gain_pct = NAN
	# The baseline with the resource sim: the diagnosis needs machines and tanks.
	_run_batch("baseline", [{"id": "base", "label": I18n.t("As it is"), "patch": {}}], SCREEN_STEP_H, true)
	stage = "baseline"
	status_words = I18n.t("Simulating things as they are…")
	journal.add("baseline", I18n.f("Things as they are, over {n}", {"n": UiText.count(_windows.size(), "test window")}), _now_abs())
	changed.emit()


func _run_batch(kind: String, variants: Array, step: float, flow: bool) -> void:
	_batch = OptimizerBatch.new()
	_batch.setup(_base_graph, variants, _windows, step, flow, _su, _clock, _view, _bat, _now_kwh)
	_batch_kind = kind
	_batch_flow = flow
	_batch_step = step


func _base_key(step: float, flow: bool) -> String:
	return "%.4f|%s" % [step, str(flow)]


func _process(delta: float) -> void:
	_frame_ms = lerpf(_frame_ms, delta * 1000.0, 0.1)
	_idle_s += delta
	if _dirty_t >= 0.0:
		_dirty_t -= delta
		if _dirty_t < 0.0:
			_save_now()
	if not running:
		return
	_started_s += delta
	# A player edit (or half an hour) starts it over.
	if _model != null and (int(_model.get("struct_rev")) != _revs.x or int(_model.get("user_rev")) != _revs.y):
		journal.add("note", I18n.t("The world changed: starting again from how it is now."), _now_abs())
		_begin_baseline()
		return
	if _started_s > REBASE_S and _batch == null:
		_begin_baseline()
		return
	gate = OptimizerGate.decide(_gate_inputs())
	if not bool(gate["run"]):
		status_words = str(gate["reason"])
		return
	# Lowest priority: give the frame up to any heavy job that took it.
	if not bool(gate["dreaming"]) and not FramePacer.taken().is_empty():
		return
	if _batch == null:
		return
	if _batch.step(float(gate["budget_ms"])):
		var b := _batch
		_batch = null
		_on_batch_done(b)
	else:
		status_words = I18n.f("{what} — {pct} %", {"what": I18n.t(STAGE_WORDS.get(stage, stage)),
			"pct": "%d" % int(round(100.0 * _batch.progress()))})


func _input(e: InputEvent) -> void:
	if e is InputEventKey or e is InputEventMouseButton or (e is InputEventMouseMotion and (e as InputEventMouseMotion).relative.length() > 2.0):
		_idle_s = 0.0


func _gate_inputs() -> Dictionary:
	if gate_override is Dictionary:
		return gate_override
	var cc: Node = get_tree().root.get_node_or_null("CursorController")
	var modal := cc != null and cc.has_method("has_blocking_modal") and bool(cc.call("has_blocking_modal"))
	var win := get_window()
	return {"enabled": true, "frame_ms": _frame_ms, "modal_open": modal,
		"focused": win == null or win.has_focus(), "player_idle_s": _idle_s,
		"world_taken": WorldTaken.reason(_view)}


func _on_batch_done(b: OptimizerBatch) -> void:
	var res := b.result()
	match _batch_kind:
		"baseline":
			var wins: Array = res[0]["windows"]
			_base_cache[_base_key(_batch_step, _batch_flow)] = wins
			stage = "weak_spots"
			weak_spots = OptimizerDiagnose.run(wins[0]) if not wins.is_empty() else []
			_set_chart([wins[0]] if not wins.is_empty() else [], [])
			for ws in weak_spots.slice(0, 4):
				journal.add("note", str(ws["words"]), _now_abs())
			_build_subjects()
			_next_subject()
		"round":
			_judge_round(res)
		"confirm":
			_judge_confirm(res)
	changed.emit()


## Subjects: ideas seeded from the weak spots first (they aim at them), then
## the existing rules on loads the optimizer may switch.
func _build_subjects() -> void:
	_subjects.clear()
	var seen := {}
	for idea in _seed_ideas():
		var v := OptimizerGuard.validate(idea, _cat, _base_graph)
		if bool(v["ok"]):
			var k := OptimizerRule.idea_key(v["cleaned"])
			if not seen.has(k):
				seen[k] = true
				_subjects.append({"kind": "idea", "idea": v["cleaned"]})
	var targets := {}
	for t in _cat.get("targets", []):
		targets[str(t["id"])] = true
	for r in _cat.get("rules", []):
		if targets.has(str(r["item_id"])) and bool(r.get("enabled", true)):
			var subj := {"kind": "rule", "item_id": str(r["item_id"]), "auto_id": str(r["auto_id"])}
			if not OptimizerRule.tunables(subj, _base_graph).is_empty():
				_subjects.append(subj)
	if _subjects.size() > MAX_SUBJECTS:
		_subjects = _subjects.slice(0, MAX_SUBJECTS)


## Deterministic starting ideas from the weak spots (Phase 1; the local model
## proposes in Phase 2).
func _seed_ideas() -> Array:
	var out: Array = []
	var by_id: Dictionary = _cat.get("by_id", {})
	var targets: Array = _cat.get("targets", [])
	for ws in weak_spots:
		match str(ws["kind"]):
			"ac_off", "low_soc":
				var named: Array = ws.get("items", [])
				var picks: Array = []
				for iid in named:
					if by_id.has(str(iid)):
						picks.append(str(by_id[str(iid)]))
				for t in targets:
					if picks.size() >= 2:
						break
					if not (str(t["alias"]) in picks) and str(t.get("role", "")) != "critical":
						picks.append(str(t["alias"]))
				for a in picks.slice(0, 2):
					out.append({"template": "soc_shed", "target": a,
						"params": {"off_below_pct": 30.0, "on_above_pct": 60.0, "for_min": 10.0}})
			"curtailed":
				var hours: Array = (ws.get("evidence", {}) as Dictionary).get("hours", [])
				var n := 0
				for t in targets:
					if n >= 2:
						break
					var wv := float(t.get("watts", 0.0))
					if wv <= 0.0:
						continue
					n += 1
					out.append({"template": "solar_surplus", "target": str(t["alias"]),
						"params": {"on_above_w": OptimizerVocab.snap("solar_surplus", "on_above_w", maxf(wv * 1.5, 500.0)),
							"soc_above_pct": 90.0, "off_below_w": 200.0}})
					if hours.size() >= 2:
						out.append({"template": "time_window", "target": str(t["alias"]),
							"params": {"on_at": float(hours[0]), "off_at": float(int(hours[hours.size() - 1]) + 1) if int(hours[hours.size() - 1]) < 23 else 23.75, "weekdays": []}})
		if out.size() >= MAX_SEEDS:
			break
	return out.slice(0, MAX_SEEDS)


func _next_subject() -> void:
	if _subjects.is_empty():
		stage = "done"
		current_words = ""
		status_words = I18n.t("Done for now: waiting for the world to change.")
		journal.add("note", briefing(), _now_abs())
		_mark_dirty()
		return
	_subject = _subjects.pop_front()
	_tun = OptimizerRule.tunables(_subject, _base_graph)
	var key := "%s|%s" % [str(_view.call("_resolve_map_graph_key")) if _view != null and _view.has_method("_resolve_map_graph_key") else "",
		JSON.stringify(_subject)]
	_tuner = OptimizerTuner.start(_tun, key)
	_best_round = {}
	_propose()


func _propose() -> void:
	stage = "ideas"
	iteration += 1
	var props := OptimizerTuner.propose(_tuner, _tun, PER_ROUND)
	if props.is_empty() and _tun.is_empty() and int(_tuner.get("round", 0)) == 0:
		props = [{}]
		_tuner["done"] = true
	_round.clear()
	var variants: Array = []
	for vals in props:
		var patch := OptimizerRule.subject_patch(_subject, vals, _cat)
		if patch.is_empty():
			continue
		var words := _words_for(vals)
		if str(_subject["kind"]) == "idea":
			var v := OptimizerGuard.validate(OptimizerRule.idea_with(_subject["idea"], vals), _cat, _base_graph)
			if not bool(v["ok"]):
				journal.add("discarded", I18n.f("{w} ({why})", {"w": words, "why": ", ".join(PackedStringArray(v["errors"]))}), _now_abs())
				continue
		_round.append({"values": vals, "patch": patch, "words": words})
		variants.append({"id": "c%d" % variants.size(), "label": words, "patch": patch})
	if variants.is_empty():
		_finish_subject()
		return
	current_words = str(_round[0]["words"])
	# Screen without the resource sim when nothing in the round needs it.
	var flow := false
	for v in variants:
		flow = flow or OptimizerRule.needs_flow(_base_graph, v["patch"])
	var bk := _base_key(SCREEN_STEP_H, flow)
	if not _base_cache.has(bk):
		variants.push_front({"id": "base", "label": I18n.t("As it is"), "patch": {}})
	_run_batch("round", variants, SCREEN_STEP_H, flow)
	stage = "simulating"


func _words_for(vals: Dictionary) -> String:
	if str(_subject.get("kind", "")) == "idea":
		return OptimizerRule.describe(OptimizerRule.idea_with(_subject["idea"], vals), _cat)
	return OptimizerRule.describe_set(_subject, vals, _base_graph)


func _judge_round(res: Array) -> void:
	stage = "judging"
	var bk := _base_key(_batch_step, _batch_flow)
	var off := 0
	if not res.is_empty() and str(res[0]["id"]) == "base":
		_base_cache[bk] = res[0]["windows"]
		off = 1
	var base: Array = _base_cache.get(bk, [])
	var results: Array = []
	for i in _round.size():
		if i + off >= res.size():
			break
		var cand: Array = res[i + off]["windows"]
		var jd := OptimizerScore.judge(base, cand, store.goals, _roles)
		var j := float(jd["j_cand"]) if bool(jd["valid"]) else INF
		results.append({"values": _round[i]["values"], "j": j})
		journal.add("tried", str(_round[i]["words"]), _now_abs(), float(jd["gain_pct"]) if bool(jd["valid"]) else NAN,
			OptimizerRule.idea_key(OptimizerRule.idea_with(_subject["idea"], _round[i]["values"])) if str(_subject["kind"]) == "idea" else JSON.stringify(_subject))
		if bool(jd["keep"]) and (_best_round.is_empty() or float(jd["j_cand"]) < float(_best_round["judge"]["j_cand"])):
			_best_round = {"values": _round[i]["values"], "patch": _round[i]["patch"], "words": _round[i]["words"],
				"judge": jd, "flow": _batch_flow}
			_set_chart(base, cand)
	OptimizerTuner.report(_tuner, results)
	if bool(_tuner["done"]):
		_finish_subject()
	else:
		_propose()


func _finish_subject() -> void:
	if _best_round.is_empty():
		_next_subject()
		return
	stage = "confirming"
	current_words = str(_best_round["words"])
	var variants: Array = [{"id": "best", "label": current_words, "patch": _best_round["patch"]}]
	var flow := bool(_best_round.get("flow", false)) or OptimizerRule.needs_flow(_base_graph, _best_round["patch"])
	if not _base_cache.has(_base_key(CONFIRM_STEP_H, flow)):
		variants.push_front({"id": "base", "label": I18n.t("As it is"), "patch": {}})
	_run_batch("confirm", variants, CONFIRM_STEP_H, flow)


func _judge_confirm(res: Array) -> void:
	var bk := _base_key(_batch_step, _batch_flow)
	var off := 0
	if not res.is_empty() and str(res[0]["id"]) == "base":
		_base_cache[bk] = res[0]["windows"]
		off = 1
	var base: Array = _base_cache.get(bk, [])
	if off >= res.size():
		_next_subject()
		return
	var cand: Array = res[off]["windows"]
	var jd := OptimizerScore.judge(base, cand, store.goals, _roles)
	if bool(jd["keep"]):
		var key := OptimizerRule.idea_key(OptimizerRule.idea_with(_subject["idea"], _best_round["values"])) \
			if str(_subject["kind"]) == "idea" else "%s|%s" % [JSON.stringify(_subject), JSON.stringify(_best_round["values"])]
		var id := store.add_idea({"key": key, "subject": _subject, "values": _best_round["values"],
			"patch": _best_round["patch"], "words": _best_round["words"], "gain_pct": float(jd["gain_pct"]),
			"per_window": _per_window_words(jd), "metrics": _metric_rows(base, cand)})
		if not is_finite(best_gain_pct) or float(jd["gain_pct"]) > best_gain_pct:
			best_gain_pct = float(jd["gain_pct"])
		journal.add("kept", str(_best_round["words"]), _now_abs(), float(jd["gain_pct"]), key)
		_set_chart(base, cand)
		_mark_dirty()
		changed.emit()
		if id.is_empty():
			pass
	else:
		journal.add("discarded", I18n.f("{w} ({why})", {"w": str(_best_round["words"]),
			"why": ", ".join(PackedStringArray(jd["reasons"]))}), _now_abs())
	_next_subject()


func _per_window_words(jd: Dictionary) -> Array:
	var out: Array = []
	for i in (jd["per_window"] as Array).size():
		var pw: Dictionary = jd["per_window"][i]
		var lbl := str(_windows[i]["label"]) if i < _windows.size() else str(pw["id"])
		var jb := float(pw["j_base"])
		var jc := float(pw["j_cand"])
		out.append({"label": lbl, "holdout": bool(pw["holdout"]),
			"gain_pct": 100.0 * (jb - jc) / absf(jb) if absf(jb) > 1e-9 else 0.0})
	return out


## The metrics that moved, summed over the scored windows: [{key, label, unit, base, cand}].
func _metric_rows(base: Array, cand: Array) -> Array:
	var out: Array = []
	for m in AbExperiment.METRICS:
		var k := str(m[0])
		var b := 0.0
		var c := 0.0
		var n := 0
		for i in mini(base.size(), cand.size()):
			if bool(base[i].get("holdout", false)):
				continue
			b += float((base[i]["energy"] as Dictionary).get(k, 0.0))
			c += float((cand[i]["energy"] as Dictionary).get(k, 0.0))
			n += 1
		# A share (battery %) is averaged over the windows, never summed.
		if str(m[2]) == "%" and n > 0:
			b /= n
			c /= n
		if absf(c - b) > maxf(0.005 * absf(b), 0.01):
			out.append({"key": k, "label": str(m[1]), "unit": str(m[2]), "base": b, "cand": c, "better": str(m[3])})
	return out


func _set_chart(base: Array, cand: Array) -> void:
	current_series.clear()
	if base.is_empty():
		return
	var bs: ExperimentSeries = base[0].get("series", null)
	if bs == null:
		return
	current_span = PackedFloat64Array([bs.start_abs, bs.end_abs()])
	current_series.append({"series": bs, "color": UITheme.C_TEXT_S, "band": false})
	if not cand.is_empty() and cand[0].get("series", null) != null:
		current_series.append({"series": cand[0]["series"], "color": UITheme.C_PRIMARY, "band": false})
