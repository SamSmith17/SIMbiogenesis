class_name JoinLog
extends RefCounted

## The people who walked in and stayed (F-041 P13): the ONE saved fact of the
## passers-by stream. A WorldPaths kind `passerby_joins`:
##   [{pb_id, at_h, camp_id, x, z}]
## The stream hides a walker from `at_h` on (they are crew now); the bridge
## checks this log FIRST, so a replay never rolls a join twice.

const KIND := "passerby_joins"
const MAX_ENTRIES := 400

var entries: Array = []
var _by_id: Dictionary = {}


func add(pb_id: String, at_h: float, camp_id: String, x: float, z: float) -> bool:
	if _by_id.has(pb_id):
		return false
	var e := {"pb_id": pb_id, "at_h": at_h, "camp_id": camp_id, "x": x, "z": z}
	entries.append(e)
	_by_id[pb_id] = e
	while entries.size() > MAX_ENTRIES:
		var old: Dictionary = entries.pop_front()
		_by_id.erase(str(old["pb_id"]))
	return true


func has(pb_id: String) -> bool:
	return _by_id.has(pb_id)


func at_of(pb_id: String) -> float:
	return float((_by_id[pb_id] as Dictionary)["at_h"]) if _by_id.has(pb_id) else NAN


func count() -> int:
	return entries.size()


## pb_id -> at_h, for the stream.
func joined_map() -> Dictionary:
	var out := {}
	for e in entries:
		out[str((e as Dictionary)["pb_id"])] = float((e as Dictionary)["at_h"])
	return out


## Joins whose at_h lies in [from_h, to_h) (optionally one camp).
func count_between(from_h: float, to_h: float, camp_id: String = "") -> int:
	var n := 0
	for e in entries:
		var d: Dictionary = e
		var a := float(d["at_h"])
		if a >= from_h and a < to_h and (camp_id.is_empty() or str(d["camp_id"]) == camp_id):
			n += 1
	return n


func joins_today(abs_h: float, camp_id: String = "") -> int:
	var d0 := floorf(abs_h / 24.0) * 24.0
	return count_between(d0, d0 + 24.0, camp_id)


## The rolling week: the six days before today's midnight plus today.
func joins_week(abs_h: float, camp_id: String = "") -> int:
	var d0 := floorf(abs_h / 24.0) * 24.0
	return count_between(d0 - 6.0 * 24.0, d0 + 24.0, camp_id)


func clear() -> void:
	entries = []
	_by_id = {}


func to_array() -> Array:
	return entries.duplicate(true)


func from_array(a: Variant) -> void:
	clear()
	if not (a is Array):
		return
	for e in (a as Array):
		if e is Dictionary and (e as Dictionary).has("pb_id"):
			var d: Dictionary = e
			add(str(d["pb_id"]), float(d.get("at_h", 0.0)), str(d.get("camp_id", "")),
				float(d.get("x", 0.0)), float(d.get("z", 0.0)))


func save(path: String) -> bool:
	if path.is_empty():
		return false
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(to_array()))
	return true


func load_from(path: String) -> bool:
	if path.is_empty() or not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	from_array(JSON.parse_string(f.get_as_text()))
	return true
