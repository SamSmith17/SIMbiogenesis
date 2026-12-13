class_name AquaticLayer
extends RefCounted

## What lives in a world's water, saved per world (WorldPaths kind "aquatic"):
##   {v, still: rec, flowing: rec, bodies: {key: rec}}
## `still` / `flowing` are the site-wide defaults (every pond and lake / every
## river and stream with no record of its own); `bodies` the ones the player
## set (key "pond:<pond_id>" for a pond they dug, "water:<tag>" for a map
## pond or lake). A rec is AquaticLife's. Blank records are not kept.
##
## Pure (every function takes its path; loads under --script).

const VERSION := 1

var still: Dictionary = {}
var flowing: Dictionary = {}
var bodies: Dictionary = {}
## Moves on every change (the runtime repaints on it).
var rev := 0


static func create_empty() -> AquaticLayer:
	return AquaticLayer.new()


static func load_from(path: String) -> AquaticLayer:
	var l := AquaticLayer.new()
	if path.is_empty() or not FileAccess.file_exists(path):
		return l
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return l
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		return l
	var d: Dictionary = parsed
	l.still = _clean(d.get("still", {}))
	l.flowing = _clean(d.get("flowing", {}))
	var b: Variant = d.get("bodies", {})
	if b is Dictionary:
		for k in (b as Dictionary):
			var r := _clean((b as Dictionary)[k])
			if not r.is_empty():
				l.bodies[str(k)] = r
	return l


func save_to(path: String) -> bool:
	if path.is_empty():
		return false
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(to_dict(), "\t"))
	f.close()
	return true


func to_dict() -> Dictionary:
	return {"v": VERSION, "still": still.duplicate(true), "flowing": flowing.duplicate(true),
		"bodies": bodies.duplicate(true)}


## {} for a blank record, else the resolved one.
static func _clean(v: Variant) -> Dictionary:
	if AquaticLife.is_blank(v):
		return {}
	return AquaticLife.resolve(v)


static func pond_key(pond_id: String) -> String:
	return "pond:" + pond_id


static func water_key(tag: String) -> String:
	return "water:" + tag


## The resolved record of a body, or the still default when it has none.
func body(key: String) -> Dictionary:
	if bodies.has(key):
		return AquaticLife.resolve(bodies[key])
	return AquaticLife.resolve(still)


func has_body(key: String) -> bool:
	return bodies.has(key)


func set_body(key: String, rec: Variant) -> void:
	var r := _clean(rec)
	if r.is_empty():
		if bodies.has(key):
			bodies.erase(key)
			rev += 1
		return
	if bodies.get(key, {}) == r:
		return
	bodies[key] = r
	rev += 1


func clear_body(key: String) -> void:
	set_body(key, {})


## which: "still" | "flowing".
func set_default(which: String, rec: Variant) -> void:
	var r := _clean(rec)
	if which == "flowing":
		if flowing == r:
			return
		flowing = r
	else:
		if still == r:
			return
		still = r
	rev += 1


func default_of(which: String) -> Dictionary:
	return AquaticLife.resolve(flowing if which == "flowing" else still)
