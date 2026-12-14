class_name VillageRuntime
extends Node

## The village in the game (F-056): VillageHost's rules on the live world, a
## sim-day at a time, saved per world (WorldPaths kind "village").
##
## A world gets a village from a design's charter + development
## (`start_from_design`, what tools/fixes/closed_loop_world.gd calls). Every
## kit of a project that is not built yet is HELD (`village_hold` on its prop
## record): the world's own DEPLOY event leaves it in its crate. When the
## council's order arrives, the held kits go to the crew through the build
## queue (SiteDeployDirector.queue_item, include_held) and are built piece by
## piece; a project with no kit (a house) is a chore on the camp's board.
##
## The clock only goes forward for the village: a scrub back holds it (days
## already lived stay lived), a jump forward lives the days in between, at most
## DAYS_PER_TICK a tick. Day 0 runs at the arrival (the fund is booked and
## the council meets straight away); day d after that runs when the clock
## reaches its start.

signal changed

const KIND := "village"
const HOLD_KEY := "village_hold"
const SAVE_EVERY_S := 2.0
var _saved_ms := 0
const TICK_S := 0.5
const DAYS_PER_TICK := 7
const MAX_GAP_H := 6.0

var host: LiveHost = null
var start_h := NAN
var _main: Node = null
var _path := ""
var _loaded_path := ""
var _acc := 0.0
var _last_h := NAN
var _ac_off_acc := 0.0
var _dirty := false


class LiveHost extends VillageHost:
	var rt: VillageRuntime = null
	var prop_runs := {}          # project id -> [prop ids]

	func _bridge() -> Object:
		return sgv.call("npc_population_bridge") if sgv != null and sgv.has_method("npc_population_bridge") else null

	func _people() -> int:
		var b := _bridge()
		if b != null and not hab_id.is_empty():
			var s: Dictionary = b.call("summary_for", hab_id)
			if not s.is_empty():
				return int(s.get("count", 0))
		return super._people()

	func _board() -> NpcChoreBoard:
		var b := _bridge()
		if b == null or hab_id.is_empty():
			return null
		return b.call("chore_board_for", hab_id) as NpcChoreBoard

	func _modelled_build() -> bool:
		return _board() == null and prop_runs.is_empty()

	func _ac_off_today() -> float:
		return rt.take_ac_off()

	func _start_build(pid: String, t: float) -> void:
		var p := agenda.project(pid)
		var props: Array = p.get("props", []) if p.get("props") is Array else []
		if props.is_empty():
			super._start_build(pid, t)
			return
		var queued: Array = []
		for prop_id in props:
			rt.set_hold(str(prop_id), false)
			queued.append(str(prop_id))
		prop_runs[pid] = queued
		_hand_to_crew(pid, queued)

	## Hand a project's kits to the site's crew. A kit the director cannot take
	## yet (no population running in the first frames after a load, nobody on
	## site) is asked for again every day by _build_progress: before, it was
	## counted as handed over and waited packed for ever.
	func _hand_to_crew(pid: String, ids: Array) -> void:
		var dir: Object = sgv.call("site_deploy") if sgv != null and sgv.has_method("site_deploy") else null
		var b := _bridge()
		if dir == null or b == null:
			return
		dir.call("bind", rt.main(), b)
		var inv: Array = dir.call("inventory", SiteDeploySchedule.ACTION_DEPLOY, true)
		for prop_id in ids:
			var r: Dictionary = dir.call("queue_item", "prop", str(prop_id), SiteDeploySchedule.ACTION_DEPLOY,
				{"include_held": true, "all_hands": false, "inventory": inv})
			if not bool(r.get("ok", false)):
				agenda.chronicle.add(agenda.last_day(), "event", "%s is waiting for a crew: %s." % [
					str(agenda.project(pid)["label"]), str(r.get("error", "?"))], 1, "queue_" + pid)

	## Kits of this project still packed with no crew on them or waiting.
	func _stranded(pid: String) -> Array:
		var dir: Object = sgv.call("site_deploy") if sgv != null and sgv.has_method("site_deploy") else null
		var out: Array = []
		for prop_id in prop_runs.get(pid, []):
			var rec: Dictionary = PlacedPropService.get_prop_record(rt.main(), str(prop_id))
			if rec.is_empty() or not bool(rec.get("packed", false)):
				continue
			if rec.get("build_state") is Dictionary and not (rec["build_state"] as Dictionary).is_empty():
				continue
			if dir != null and bool(dir.call("has_item", str(prop_id))):
				continue
			out.append(str(prop_id))
		return out

	func _build_progress(pid: String) -> float:
		if not prop_runs.has(pid):
			return super._build_progress(pid)
		var p := agenda.project(pid)
		var props: Array = prop_runs[pid]
		var stranded := _stranded(pid)
		if not stranded.is_empty():
			_hand_to_crew(pid, stranded)
		if props.is_empty():
			return float(p["hours"])
		var done := 0.0
		for prop_id in props:
			var rec: Dictionary = PlacedPropService.get_prop_record(rt.main(), str(prop_id))
			if rec.is_empty():
				done += 1.0
				continue
			var building: bool = rec.get("build_state") is Dictionary and not (rec["build_state"] as Dictionary).is_empty()
			if not bool(rec.get("packed", false)) and not building:
				done += 1.0
		return float(p["hours"]) * done / float(props.size())

	func commission(pid: String, t: float) -> void:
		super.commission(pid, t)
		prop_runs.erase(pid)

	func to_state() -> Dictionary:
		var s := super.to_state()
		s["prop_runs"] = prop_runs.duplicate(true)
		return s

	func from_state(s: Dictionary) -> void:
		super.from_state(s)
		prop_runs = (s.get("prop_runs", {}) as Dictionary).duplicate(true) if s.get("prop_runs") is Dictionary else {}


func setup(main_node: Node) -> void:
	_main = main_node
	add_to_group(WorldSession.PERSIST_GROUP)


func main() -> Node:
	return _main


static func find(from: Node) -> VillageRuntime:
	var ml := Engine.get_main_loop() if from == null else from.get_tree()
	if not (ml is SceneTree):
		return null
	var root := (ml as SceneTree).current_scene
	return root.get_node_or_null("Village") as VillageRuntime if root != null else null


func active() -> bool:
	_ensure_loaded()
	return host != null


func _sgv() -> Node:
	return ServiceLocator.graph()


func _resolve_path() -> String:
	var sgv := _sgv()
	return OptimizerStore.path_for_view(sgv, KIND) if sgv != null else ""


func _ensure_loaded() -> void:
	var p := _resolve_path()
	if p.is_empty() or p == _loaded_path:
		return
	_loaded_path = p
	_path = p
	host = null
	start_h = NAN
	if not FileAccess.file_exists(p):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
	if not (data is Dictionary):
		return
	var sgv := _sgv()
	var h := LiveHost.new()
	h.rt = self
	h.sgv = sgv
	h.model = sgv.get("model")
	h.from_state((data as Dictionary).get("host", {}) as Dictionary)
	host = h
	start_h = float((data as Dictionary).get("start_h", NAN))
	changed.emit()


func save() -> void:
	if host == null or _path.is_empty():
		return
	var f := FileAccess.open(_path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"v": 1, "start_h": start_h, "host": host.to_state()}, "\t"))
	f.close()
	_dirty = false


func flush_world_state() -> void:
	if _dirty:
		save()


## Give the world a village from a design (its charter + development). ids:
## design id -> [graph ids]. Holds every project kit and packs every project
## node; the village's day 0 is now.
func start_from_design(design: Dictionary, ids: Dictionary, at_h: float = NAN) -> Dictionary:
	var sgv := _sgv()
	if sgv == null or not VillageHost.wants(design):
		return {"ok": false, "error": "no graph, or the design has no charter"}
	_ensure_loaded()
	_path = _resolve_path()
	_loaded_path = _path
	var h := LiveHost.new()
	h.rt = self
	h.setup_from_design(sgv, design, ids)
	var recs: Array = _loader().call("placed_prop_records") if _loader() != null else []
	var held := 0
	for p: Dictionary in h.agenda.projects:
		var nodes := {}
		for gid in (p["nodes"] as Array):
			nodes[str(gid)] = true
		var props: Array = []
		for r in recs:
			var rec: Dictionary = r
			if nodes.has(str(rec.get("graph_item_id", ""))) or nodes.has(str(rec.get("greenhouse_for", ""))):
				props.append(str(rec.get("id", "")))
		p["props"] = props
		for prop_id in props:
			set_hold(prop_id, true)
			held += 1
	h.pack_projects()
	host = h
	start_h = at_h if not is_nan(at_h) else (float(_main.call("get_absolute_hours")) if _main != null else 0.0)
	_last_h = NAN
	save()
	changed.emit()
	return {"ok": true, "projects": h.agenda.projects.size(), "held_props": held}


func _loader() -> Node:
	return _main.find_child("TerrainLoader", true, false) if _main != null else null


func set_hold(prop_id: String, on: bool) -> void:
	if _main == null or prop_id.is_empty():
		return
	PlacedPropService.update_prop_record(_main, prop_id, {HOLD_KEY: true if on else null}, false)


func take_ac_off() -> float:
	var v := _ac_off_acc
	_ac_off_acc = 0.0
	return v


func today() -> int:
	if host == null or is_nan(start_h) or _main == null:
		return -1
	return int(floor((float(_main.call("get_absolute_hours")) - start_h) / 24.0))


func _process(delta: float) -> void:
	_acc += delta
	# Behind the clock (a fast clock, analemma mode's day a frame), the days
	# are lived every frame until it has caught up, not twice a second: at a
	# day a frame the village fell hundreds of days behind.
	var behind := host != null and _main != null and not is_nan(start_h) \
		and host.agenda.last_day() < int(floor((float(_main.call("get_absolute_hours")) - start_h) / 24.0))
	if _acc < TICK_S and not behind:
		return
	_acc = 0.0
	_ensure_loaded()
	if host == null or _main == null or is_nan(start_h):
		return
	# After a load the village waits for its camp's people to be running (at
	# most POP_WAIT_S): a day lived before the board exists starts a build
	# with no crew job behind it.
	if not _pop_ready():
		return
	var t := float(_main.call("get_absolute_hours"))
	if not is_nan(_last_h):
		var dt := t - _last_h
		if dt > 0.0 and dt <= MAX_GAP_H:
			var solar := ServiceLocator.solar_ui()
			if solar != null and solar.has_method("is_ac_output_enabled") and not bool(solar.call("is_ac_output_enabled")):
				_ac_off_acc += dt
	_last_h = t
	var want := int(floor((t - start_h) / 24.0))
	var n := 0
	while host.agenda.last_day() < want and n < DAYS_PER_TICK:
		var d := host.agenda.last_day() + 1
		host.day(d, minf(t, start_h + 24.0 * float(d + 1)))
		n += 1
	if n > 0:
		_dirty = true
		# Saved at most every SAVE_EVERY_S while days run by the frame.
		if Time.get_ticks_msec() - _saved_ms >= SAVE_EVERY_S * 1000 or host.agenda.last_day() >= want:
			_saved_ms = Time.get_ticks_msec()
			save()
		changed.emit()


const POP_WAIT_S := 20.0
var _pop_wait_from_ms := -1


func _pop_ready() -> bool:
	if host.hab_id.is_empty():
		return true
	var b: Object = host.call("_bridge")
	if b != null and not (b.call("summary_for", host.hab_id) as Dictionary).is_empty():
		return true
	if _pop_wait_from_ms < 0:
		_pop_wait_from_ms = Time.get_ticks_msec()
	return Time.get_ticks_msec() - _pop_wait_from_ms > int(POP_WAIT_S * 1000.0)


# -- The members' say (the charter window) ----------------------------------------

func order_now(pid: String) -> String:
	if host == null:
		return "no village"
	var why := host.agenda.order_now(pid, maxi(today(), 0))
	if why.is_empty():
		_touch()
	return why


func set_held(pid: String, held: bool) -> bool:
	if host == null or not host.agenda.set_held(pid, held):
		return false
	_touch()
	return true


func move(pid: String, dir: int) -> bool:
	if host == null or not host.agenda.move(pid, dir):
		return false
	_touch()
	return true


func set_charter(c: Dictionary) -> void:
	if host == null:
		return
	host.agenda.set_charter(c)
	host.title = str(host.agenda.charter.get("name", host.title))
	host.agenda.chronicle.add(maxi(today(), 0), "event", "The members changed the charter.", 1, "charter")
	_touch()


func _touch() -> void:
	_dirty = true
	save()
	changed.emit()


## For the pill: "Radial Ten · day 41 · 2 goals behind".
func pill_text() -> String:
	if host == null:
		return ""
	var behind := 0
	for g: Dictionary in (host.agenda.charter.get("goals", []) as Array):
		var st := str((host.agenda.goal_state.get(str(g["id"]), {}) as Dictionary).get("state", ""))
		if st in ["behind", "missed", "failed", "slipped"]:
			behind += 1
	var d := today()
	var s := "%s · day %d" % [host.title, maxi(d, 0)]
	if behind > 0:
		s += " · %s behind" % UiText.count(behind, "goal")
	return s
