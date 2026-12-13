class_name ClimelapsePeople
extends RefCounted

## The community in a climelapse, shared by the export and the preview.
##
## Off (the default): the full-tier bodies and the crowd are hidden for the
## shot, so a frame is the place on its own. The simulation keeps running as
## it always has.
##
## On: the bodies are drawn for the SHOT camera (the export's camera lives in
## its own viewport, and the population was culling against the player's
## camera, so a shot that was not the player's eye showed nobody). Each frame
## steps them forward to that frame's hour, and a high camera reaches as far
## as the settlement view does. A scrub back replays from the moment the shot
## started. A range that begins before that moment holds them until the clock
## catches up — there is no earlier life to return to.
##
## end() puts the population, the settlement log and the tier choice back.
## The step itself does not write demand, tanks, projects, desire lines or
## the log; those stay the world's.

const TICK_GAP_MS := 100
const TICK_GAP_H := 0.05
## Eye height stays at the standing cull (220 m). A camera this many metres
## up doubles it, and the host's own cap is 20× (the settlement view uses 8).
const RANGE_PER_M := 1.0 / 40.0

var opts: Dictionary = {}
var _on := false
var _armed := false
var _gv: Node = null
var _bridge: NpcPopulationBridge = null
var _flow: Object = null
var _model: Object = null
var _host: Node = null
var _crowd: Node = null
var _log: SettlementLog = null
var _snap: Dictionary = {}
var _claims: Dictionary = {}
var _anchor_h := 0.0
var _stepped_h := 0.0
var _last_ms := 0
var _range0 := 1.0
var _tiers_were := false
var _ticks_were := false


func _init(o: Dictionary = {}) -> void:
	opts = o
	_on = bool(o.get("people", false))


func begin(main: Node) -> void:
	_bind(main)
	if not _on:
		_set_hidden(true)
		return
	if _bridge == null or _model == null or _flow == null:
		_set_hidden(false)
		return
	_armed = true
	_tiers_were = bool(_bridge.get("_tiers_frozen"))
	_bridge.freeze_tiers(true)
	_bridge.set_film_mode(true)
	_log = _bridge.settlement_log()
	_log.set_suppressed(true)
	_anchor_h = _bridge.last_abs_h()
	if _anchor_h <= 0.0 and main != null and main.has_method("get_absolute_hours"):
		_anchor_h = float(main.call("get_absolute_hours"))
	_stepped_h = _anchor_h
	_last_ms = 0
	_snap = _bridge.snapshot_all(_anchor_h)
	var reg := _registry(main)
	_claims = reg.claim_snapshot() if reg != null and reg.has_method("claim_snapshot") else {}
	if _gv != null and _gv.has_method("set_people_tick_suspended"):
		_ticks_were = bool(_gv.get("_people_tick_suspended"))
		_gv.call("set_people_tick_suspended", true)
	_aim(null)


## Put the bodies at `abs_h` for `cam`. Called once the clock and the camera
## are already at this frame.
func step(main: Node, abs_h: float, cam: Camera3D) -> void:
	if not _on:
		return
	_aim(cam)
	if not _armed or _bridge == null or not is_finite(abs_h):
		return
	if abs_h + 1e-4 < _anchor_h:
		if absf(_stepped_h - _anchor_h) > 1e-4:
			_replay(main, _anchor_h)
			_sync(_anchor_h)
		return
	var replayed := false
	if abs_h + 1e-4 < _stepped_h:
		_replay(main, _anchor_h)
		replayed = true
	var jump := abs_h - _stepped_h
	var now := Time.get_ticks_msec()
	if jump > 1e-6 and (replayed or jump >= TICK_GAP_H or now - _last_ms >= TICK_GAP_MS):
		_bridge.tick_at(_model, _flow, main, abs_h)
		_stepped_h = abs_h
		_last_ms = now
		_sync(abs_h)


## The preview looped (or an analemma restarted). The next step replays.
func rewind() -> void:
	_stepped_h = INF


func end(main: Node) -> void:
	_release_view()
	if _armed and _bridge != null:
		if not _snap.is_empty():
			_bridge.restore_all(_snap)
		var reg := _registry(main)
		if reg != null and reg.has_method("restore_claims"):
			reg.restore_claims(_claims)
		_bridge.set_film_mode(false)
		_bridge.freeze_tiers(_tiers_were)
	if _log != null:
		_log.set_suppressed(false)
		_log = null
	if _armed and _gv != null and is_instance_valid(_gv) and _gv.has_method("set_people_tick_suspended"):
		_gv.call("set_people_tick_suspended", _ticks_were)
	if _armed and _crowd != null and is_instance_valid(_crowd) and _crowd.has_method("sync") \
			and main != null and is_instance_valid(main) and main.has_method("get_absolute_hours"):
		_crowd.sync(float(main.call("get_absolute_hours")))
	_armed = false
	_snap = {}
	_claims = {}
	_on = false


func _registry(main: Node) -> Object:
	if _bridge != null and main != null and _bridge.has_method("_find_registry"):
		return _bridge.call("_find_registry", main)
	return null


func _replay(main: Node, h: float) -> void:
	_bridge.restore_all(_snap)
	var reg := _registry(main)
	if reg != null and reg.has_method("restore_claims"):
		reg.restore_claims(_claims)
	_bridge.set_film_mode(true)
	_bridge.tick_at(_model, _flow, main, h)
	_stepped_h = h
	_last_ms = Time.get_ticks_msec()


func _rate() -> float:
	if int(opts.get("analemma", 0)) > 0:
		return maxf(24.0 * float(opts.get("analemma_days_per_second", 30.0)), 1e-5)
	return maxf(float(opts.get("hours_per_second", 2.0)), 1e-5)


func _aim(cam: Camera3D) -> void:
	var rate := _rate()
	if _host != null and is_instance_valid(_host) and _host.has_method("set_film"):
		_host.call("set_film", cam, rate, false)
		if cam != null:
			_host.call("set_view_range_scale", clampf(maxf(cam.global_position.y, 0.0) * RANGE_PER_M, 1.0, 20.0))
	if _crowd != null and is_instance_valid(_crowd) and _crowd.has_method("set_film"):
		_crowd.call("set_film", false, rate)
	if _bridge != null and cam != null and is_instance_valid(cam):
		_bridge.set_viewer(Vector2(cam.global_position.x, cam.global_position.z))


func _set_hidden(on: bool) -> void:
	if _host != null and is_instance_valid(_host) and _host.has_method("set_film"):
		if on:
			_host.call("set_film", null, NAN, true)
		else:
			_host.call("clear_film")
	if _crowd != null and is_instance_valid(_crowd) and _crowd.has_method("set_film"):
		if on:
			_crowd.call("set_film", true, NAN)
		else:
			_crowd.call("clear_film")


func _release_view() -> void:
	if _host != null and is_instance_valid(_host) and _host.has_method("clear_film"):
		_host.call("clear_film")
		_host.call("set_view_range_scale", _range0)
	if _crowd != null and is_instance_valid(_crowd) and _crowd.has_method("clear_film"):
		_crowd.call("clear_film")


func _sync(abs_h: float) -> void:
	if _crowd != null and is_instance_valid(_crowd) and _crowd.has_method("sync"):
		_crowd.sync(abs_h)


func _bind(main: Node) -> void:
	_gv = main.get_node_or_null("UILayer/SystemGraphView") if main != null else null
	if _gv == null:
		return
	if _gv.has_method("_ensure_npc_host"):
		_gv.call("_ensure_npc_host")
	if _gv.has_method("_ensure_crowd_renderer"):
		_gv.call("_ensure_crowd_renderer")
	if main != null:
		_host = main.get_node_or_null("NpcPopulationHost")
		_crowd = main.get_node_or_null("CrowdRenderer")
	if _gv.has_method("npc_population_bridge"):
		_bridge = _gv.call("npc_population_bridge")
	if _gv.has_method("resource_flow_engine"):
		_flow = _gv.call("resource_flow_engine")
	_model = _gv.get("model")
	if _host != null and is_instance_valid(_host) and _host.has_method("view_range_scale"):
		_range0 = float(_host.call("view_range_scale"))
