class_name NetObserved
extends RefCounted

## What the real network is doing right now, from Home Assistant (Network
## Designer Phase 4). Owned by the SCADA hub and rebuilt in its 1 Hz refresh;
## the diagram, the 3D labels, the lens pins, tags and alarms all read the
## same snapshot.
##
## snapshot() = {graph item id: {gid, name, kind "board" | "server", entity,
##   source "ha", dbm, band, word, short, color_key, stale, offline, age_s,
##   t_unix}, "_ha_connected": bool}
##
## Never written into the graph: user_rev cannot move and no sim-write
## bracket is needed. Readings are Home Assistant's (real time); a board's
## Wi-Fi signal sensor is followed with track_entity, and the last 72 h are
## asked of HA's recorder once per entity to seed the median.

const HISTORY_H := 72.0
const KEEP := 10

var _samples: Dictionary = {}    # entity -> Array of floats (NAN = unavailable), oldest first
var _seen_t: Dictionary = {}     # entity -> "t_unix|value" of the last reading taken
var _bands: Dictionary = {}      # gid -> last band (hysteresis)
var _asked: Dictionary = {}      # entity -> true (history requested)
var _snap: Dictionary = {"_ha_connected": false}
var _cat_size := -1
var _cat: Array = []


func snapshot() -> Dictionary:
	return _snap


## The entry for one graph item, or {}.
func entry(gid: String) -> Dictionary:
	return _snap.get(gid, {}) as Dictionary


## A board's readings so far (checks).
func samples_of(entity: String) -> Array:
	return (_samples.get(entity, []) as Array).duplicate()


## Rebuild from the live boards and Home Assistant. `boards` = [{gid, name,
## design, real}] (the ESP runtimes' own data); `servers` = [{gid, name}];
## `ha` = the HomeAssistant autoload (or null).
func refresh(boards: Array, servers: Array, ha: Object, now_unix: float) -> Dictionary:
	var connected := ha != null and bool(ha.call("is_authed"))
	if connected:
		var n := int(ha.call("catalog_size"))
		if n != _cat_size:
			_cat_size = n
			_cat = ha.call("catalog")
	var out := {"_ha_connected": connected}
	for b in boards:
		var gid := str(b.get("gid", ""))
		if gid == "":
			continue
		var eid := NetMeasure.find_entity(b.get("design", {}) as Dictionary,
				b.get("real", {}) as Dictionary, _cat if connected else [])
		var e := {"gid": gid, "name": str(b.get("name", "Board")), "kind": "board", "entity": eid,
			"source": "ha", "t_unix": NAN}
		if connected and eid != "":
			_follow(ha, eid, now_unix)
			var l: Dictionary = ha.call("latest", eid)
			if not l.is_empty():
				var t := float(l.get("t_unix", NAN))
				# HA stamps whole seconds: a new value in the same second is a
				# new reading too.
				var seen := "%s|%s" % [str(t), str(l.get("value", ""))]
				if str(_seen_t.get(eid, "")) != seen:
					_seen_t[eid] = seen
					_push(eid, _value(str(l.get("value", ""))))
				e["t_unix"] = t
		var h := NetMeasure.health(NetMeasure.KIND_WIFI, _samples.get(eid, []) as Array,
				str(_bands.get(gid, "")), float(e["t_unix"]), now_unix)
		if not connected:
			h["word"] = "Home Assistant not connected"
			h["short"] = "No live reading"
			h["color_key"] = "off"
			h["dbm"] = NAN
			h["offline"] = false
		elif eid == "":
			h["word"] = "No Wi-Fi signal sensor (turn on the board's diagnostics)"
			h["short"] = "No sensor"
		e.merge(h, true)
		if str(h.get("band", "")) != "":
			_bands[gid] = str(h["band"])
		out[gid] = e
	for s in servers:
		var gid2 := str(s.get("gid", ""))
		if gid2 == "":
			continue
		out[gid2] = {"gid": gid2, "name": str(s.get("name", "Server")), "kind": "server", "entity": "",
			"source": "ha", "offline": not connected, "dbm": NAN, "stale": false, "age_s": 0.0,
			"band": "" if connected else NetMeasure.B_OFFLINE,
			"word": "Home Assistant: connected" if connected else "Home Assistant: not connected",
			"short": "Connected" if connected else "Not connected",
			"color_key": "ok" if connected else "off", "t_unix": now_unix}
	_snap = out
	return out


## Follow an entity: every reading from now on, and its last 72 h once.
func _follow(ha: Object, eid: String, now_unix: float) -> void:
	if not bool(ha.call("is_tracked", eid)):
		ha.call("track_entity", eid)
	if _asked.has(eid):
		return
	_asked[eid] = true
	ha.call("request_history", eid, now_unix - HISTORY_H * 3600.0, now_unix,
		func(rows: Array) -> void: take_history(eid, rows))


## History rows ({s, lu}) from HA's recorder: their last KEEP readings go in
## front of any readings taken since (they are older).
func take_history(eid: String, rows: Array) -> void:
	var vals: Array = []
	for r in rows:
		if r is Dictionary:
			vals.append(_value(str((r as Dictionary).get("s", (r as Dictionary).get("state", "")))))
	var had: Array = _samples.get(eid, []) as Array
	var all: Array = vals.slice(maxi(0, vals.size() - KEEP))
	all.append_array(had)
	_samples[eid] = all.slice(maxi(0, all.size() - KEEP))


func _push(eid: String, v: float) -> void:
	var a: Array = _samples.get(eid, []) as Array
	a.append(v)
	while a.size() > KEEP:
		a.pop_front()
	_samples[eid] = a


## A state string as dBm; NAN for "unavailable", "unknown" or text.
static func _value(raw: String) -> float:
	var s := raw.strip_edges()
	return s.to_float() if s.is_valid_float() else NAN
