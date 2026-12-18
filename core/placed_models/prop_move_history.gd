class_name PropMoveHistory
extends RefCounted

## Session undo / redo for placed-prop MOVES (F-049 slice 2). Pure: one entry
## per finished gesture, {id, before, after, label}, where a pose is the record
## keys a move writes (POSE_KEYS). Applying a pose is the caller's job and goes
## through the ordinary move path, so hung lights, mounted props, stowed cargo,
## earthworks and the bound graph node follow.

const CAP := 30
const POSE_KEYS: Array[String] = ["x", "z", "yaw", "pitch", "roll", "y_offset", "ground_y", "scale"]
const EPS := 1e-4

var _undo: Array = []
var _redo: Array = []


## The pose part of a record. A record that never wrote a key reads as the
## default (0, scale 1) so a gizmo patch and a bare record compare cleanly;
## ground_y has no default and is left out when absent.
static func pose_of(rec: Dictionary) -> Dictionary:
	if rec.is_empty():
		return {}
	var out := {}
	for k in POSE_KEYS:
		if rec.has(k):
			out[k] = float(rec[k])
		elif k != "ground_y":
			out[k] = 1.0 if k == "scale" else 0.0
	return out


static func same_pose(a: Dictionary, b: Dictionary) -> bool:
	for k in POSE_KEYS:
		var ha := a.has(k)
		if ha != b.has(k):
			return false
		if ha and absf(float(a[k]) - float(b[k])) > EPS:
			return false
	return true


## Record one finished move. False (nothing pushed) for an empty id, an empty
## pose or a gesture that changed nothing.
func push(id: String, before: Dictionary, after: Dictionary, label: String = "") -> bool:
	if id.is_empty() or before.is_empty() or after.is_empty() or same_pose(before, after):
		return false
	var b := before.duplicate()
	var a := after.duplicate()
	# A key only one side carries (ground_y) is left alone by undo and redo.
	for k in POSE_KEYS:
		if b.has(k) and not a.has(k):
			b.erase(k)
		elif a.has(k) and not b.has(k):
			a.erase(k)
	if same_pose(b, a):
		return false
	_undo.append({"id": id, "before": b, "after": a, "label": label})
	while _undo.size() > CAP:
		_undo.pop_front()
	_redo.clear()
	return true


## Record one finished change that is not a pose (one fixture moved inside its
## room's prop): `before` and `after` are record patches, applied as they are.
func push_patch(id: String, before: Dictionary, after: Dictionary, label: String = "") -> bool:
	if id.is_empty() or before.is_empty() or after.is_empty() or before == after:
		return false
	_undo.append({"id": id, "before": before.duplicate(true), "after": after.duplicate(true), "label": label})
	while _undo.size() > CAP:
		_undo.pop_front()
	_redo.clear()
	return true


## The newest move to take back, or {} . `alive` (Callable(id) -> bool) drops
## entries whose prop is gone. The entry moves to the redo stack.
func undo(alive: Callable = Callable()) -> Dictionary:
	var e := _pop(_undo, alive)
	if not e.is_empty():
		_redo.append(e)
	return e


func redo(alive: Callable = Callable()) -> Dictionary:
	var e := _pop(_redo, alive)
	if not e.is_empty():
		_undo.append(e)
	return e


func _pop(stack: Array, alive: Callable) -> Dictionary:
	while not stack.is_empty():
		var e: Dictionary = stack.pop_back()
		if alive.is_valid() and not bool(alive.call(str(e["id"]))):
			continue
		return e
	return {}


func drop_id(id: String) -> void:
	_undo = _undo.filter(func(e): return str(e["id"]) != id)
	_redo = _redo.filter(func(e): return str(e["id"]) != id)


func clear() -> void:
	_undo.clear()
	_redo.clear()


func can_undo() -> bool:
	return not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


func undo_size() -> int:
	return _undo.size()


func redo_size() -> int:
	return _redo.size()
