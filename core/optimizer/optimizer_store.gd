class_name OptimizerStore
extends RefCounted

## A world's optimizer file (WorldPaths kind "optimizer", so it travels with
## the world in a Share pack): the goals and load roles, padlocks, the ideas
## waiting for the player, and the last batch's summary.
##
## Idea record = {id, key, subject, values, patch, words, gain_pct,
## per_window, status: "waiting" | "kept" | "declined", t_unix}.
## Padlocks = {item id: true}: the optimizer never touches that load.
## Pure (file I/O takes a path, so a selftest uses a TEMP one).

const KIND := "optimizer"
const VERSION := 1
const MAX_IDEAS := 50

var goals: Dictionary = OptimizerGoals.defaults()
var padlocks: Dictionary = {}
var ideas: Array = []
var last_batch: Dictionary = {}
var _next := 1


static func path_for_view(view: Node, kind: String = KIND) -> String:
	if view == null or not view.has_method("_resolve_map_graph_key"):
		return ""
	var key := str(view.call("_resolve_map_graph_key"))
	if key.is_empty():
		return ""
	return WorldPaths.keyed_file(kind, key.trim_prefix("map_"), "json")


static func load_from(path: String) -> OptimizerStore:
	var s := OptimizerStore.new()
	if path.is_empty() or not FileAccess.file_exists(path):
		return s
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if data is Dictionary:
		s.from_dict(data)
	return s


func from_dict(d: Dictionary) -> void:
	goals = OptimizerGoals.normalized(d.get("goals", {}) if d.get("goals", {}) is Dictionary else {})
	padlocks = {}
	var pl: Variant = d.get("padlocks", {})
	if pl is Dictionary:
		for k in (pl as Dictionary).keys():
			if bool(pl[k]):
				padlocks[str(k)] = true
	ideas = []
	for i in d.get("ideas", []):
		if i is Dictionary and not str(i.get("id", "")).is_empty():
			ideas.append(i)
	last_batch = d.get("last_batch", {}) if d.get("last_batch", {}) is Dictionary else {}
	_next = maxi(int(d.get("next", 1)), ideas.size() + 1)


func to_dict() -> Dictionary:
	return {"version": VERSION, "next": _next, "goals": goals, "padlocks": padlocks,
		"ideas": ideas, "last_batch": last_batch}


func save_to(path: String) -> bool:
	if path.is_empty():
		return false
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(to_dict()))
	return true


## Add an idea (or refresh the one with the same key); keeps at most
## MAX_IDEAS, dropping the oldest decided ones first.
func add_idea(rec: Dictionary) -> String:
	var key := str(rec.get("key", ""))
	for i in ideas:
		if not key.is_empty() and str(i.get("key", "")) == key and str(i.get("status", "")) == "waiting":
			for k in rec.keys():
				if k != "id":
					i[k] = rec[k]
			return str(i["id"])
	var r := rec.duplicate(true)
	r["id"] = "idea_%d" % _next
	_next += 1
	if not r.has("status"):
		r["status"] = "waiting"
	if not r.has("t_unix"):
		r["t_unix"] = int(Time.get_unix_time_from_system())
	ideas.append(r)
	while ideas.size() > MAX_IDEAS:
		var drop := -1
		for j in ideas.size():
			if str(ideas[j].get("status", "")) != "waiting":
				drop = j
				break
		ideas.remove_at(0 if drop < 0 else drop)
	return str(r["id"])


func get_idea(id: String) -> Dictionary:
	for i in ideas:
		if str(i.get("id", "")) == id:
			return i
	return {}


func set_status(id: String, status: String) -> bool:
	var i := get_idea(id)
	if i.is_empty():
		return false
	i["status"] = status
	return true


func waiting() -> Array:
	var out := ideas.filter(func(i: Dictionary) -> bool: return str(i.get("status", "")) == "waiting")
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("gain_pct", 0.0)) > float(b.get("gain_pct", 0.0)))
	return out


func set_padlock(item_id: String, on: bool) -> void:
	if on:
		padlocks[item_id] = true
	else:
		padlocks.erase(item_id)
