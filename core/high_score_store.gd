class_name HighScoreStore
extends RefCounted

## Local high-score persistence under user://scores/.
## Keyed by map lat/lon (+ optional challenge id). Never committed.

const SCORES_DIR := "user://scores"
const FREEPLAY_CHALLENGE := "freeplay"
## Tests point this at a TEMP folder (never the player's user://scores).
static var root_override := ""


static func map_key(lat: float, lon: float) -> String:
	return "%.4f_%.4f" % [lat, lon]


static func path_for(lat: float, lon: float) -> String:
	var file := map_key(lat, lon).replace(".", "p").replace("-", "m") + ".json"
	if not root_override.is_empty():
		return root_override.path_join(file)
	return WorldPaths.scores_path("%s/%s" % [SCORES_DIR, file])


## F-022 (D2): each sim detail board keeps its own best. A result's `rank`
## (SimFidelity.rank_tier: "full" | "engineer" | "sketch" | "custom") picks
## the board; Full keeps the plain key, so every score recorded before tiers
## is, correctly, a Full score.
static func entry_key(challenge_id: String, rank: String = "full") -> String:
	var cid := challenge_id if not challenge_id.is_empty() else FREEPLAY_CHALLENGE
	if rank.is_empty() or rank == "full":
		return cid
	return cid + "@" + rank


## Parsed files by path, kept while the file's modified time is unchanged:
## the graph dashboard asks for the best score five times a second and the
## closure refresh records one, and each used to open and parse the file.
static var _cache: Dictionary = {}


static func load_scores(lat: float, lon: float) -> Dictionary:
	var path := path_for(lat, lon)
	if not FileAccess.file_exists(path):
		_cache.erase(path)
		return {"lat": lat, "lon": lon, "entries": {}}
	var mtime := FileAccess.get_modified_time(path)
	var hit: Dictionary = _cache.get(path, {}) as Dictionary
	if not hit.is_empty() and int(hit.get("mtime", -1)) == mtime:
		return (hit["data"] as Dictionary).duplicate(true)
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"lat": lat, "lon": lon, "entries": {}}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		var d: Dictionary = parsed
		if not d.has("entries"):
			d["entries"] = {}
		_cache[path] = {"mtime": mtime, "data": d.duplicate(true)}
		return d
	return {"lat": lat, "lon": lon, "entries": {}}


static func best_score(lat: float, lon: float, challenge_id: String = "", rank: String = "full") -> float:
	var cid := entry_key(challenge_id, rank)
	var data := load_scores(lat, lon)
	var entries: Dictionary = data.get("entries", {}) as Dictionary
	var e: Variant = entries.get(cid, {})
	if e is Dictionary:
		return float((e as Dictionary).get("score", 0.0))
	return 0.0


## The stored entry of a board ({} when there is none): its score plus whatever
## the run recorded (an entry from before endurance has no endurance keys; read
## them through EnduranceGrade.from_record, which says "absent", never 0).
static func best_entry(lat: float, lon: float, challenge_id: String = "", rank: String = "full") -> Dictionary:
	var data := load_scores(lat, lon)
	var e: Variant = (data.get("entries", {}) as Dictionary).get(entry_key(challenge_id, rank), {})
	return (e as Dictionary).duplicate(true) if e is Dictionary else {}


## Record score if it beats the previous best. Returns the new best, or 0 if not improved.
static func record_if_best(lat: float, lon: float, challenge_id: String, score: float,
		extra: Dictionary = {}, rank: String = "full") -> float:
	if score <= 0.0:
		return 0.0
	var cid := entry_key(challenge_id, rank)
	var data := load_scores(lat, lon)
	var entries: Dictionary = (data.get("entries", {}) as Dictionary).duplicate(true)
	var prev := 0.0
	if entries.has(cid) and entries[cid] is Dictionary:
		prev = float((entries[cid] as Dictionary).get("score", 0.0))
	if score <= prev:
		return 0.0
	var entry: Dictionary = {
		"score": score,
		"unix": int(Time.get_unix_time_from_system()),
		"iso": Time.get_datetime_string_from_system(true, true),
	}
	for k: String in extra.keys():
		entry[k] = extra[k]
	entry["rank"] = rank if not rank.is_empty() else "full"
	entries[cid] = entry
	data["lat"] = lat
	data["lon"] = lon
	data["entries"] = entries
	var path := path_for(lat, lon)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return 0.0
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	_cache.erase(path)
	return score
