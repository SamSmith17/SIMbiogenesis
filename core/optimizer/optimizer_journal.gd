class_name OptimizerJournal
extends RefCounted

## What the optimizer did, newest last (the "dream journal", F-008 §3.4).
## Entry = {t_unix, sim_abs, kind, words, gain_pct, key}. Kinds: baseline,
## tried, kept, discarded, applied, declined, note. Capped at MAX_ENTRIES
## (oldest dropped). Saved per world (WorldPaths kind optimizer_journal).
## Pure.

const KIND := "optimizer_journal"
const VERSION := 1
const MAX_ENTRIES := 2000

var entries: Array = []


func add(kind: String, words: String, sim_abs: float = NAN, gain_pct: float = NAN, key: String = "",
		t_unix: int = -1) -> Dictionary:
	# JSON has no NaN: a missing number is left out.
	var e := {"t_unix": t_unix if t_unix >= 0 else int(Time.get_unix_time_from_system()),
		"kind": kind, "words": words, "key": key}
	if is_finite(sim_abs):
		e["sim_abs"] = sim_abs
	if is_finite(gain_pct):
		e["gain_pct"] = gain_pct
	entries.append(e)
	if entries.size() > MAX_ENTRIES:
		entries = entries.slice(entries.size() - MAX_ENTRIES)
	return e


func since(t_unix: int) -> Array:
	return entries.filter(func(e: Dictionary) -> bool: return int(e.get("t_unix", 0)) >= t_unix)


## One line: "Tried 214 ideas since 02:10; 3 beat things as they are."
func briefing(since_unix: int) -> String:
	var tried := 0
	var kept := 0
	var best := NAN
	for e in since(since_unix):
		match str(e.get("kind", "")):
			"tried":
				tried += 1
			"kept":
				kept += 1
				var g := float(e.get("gain_pct", NAN))
				if not is_nan(g) and (is_nan(best) or g > best):
					best = g
	if tried == 0:
		return I18n.t("Nothing tried yet.")
	if kept == 0:
		return I18n.f("Tried {n}; none beat things as they are yet.", {"n": UiText.count(tried, "idea")})
	return I18n.f("Tried {n}; {k} beat things as they are (best {g} %).", {"n": UiText.count(tried, "idea"),
		"k": "%d" % kept, "g": "%.1f" % best})


func to_dict() -> Dictionary:
	return {"version": VERSION, "entries": entries}


static func from_dict(d: Dictionary) -> OptimizerJournal:
	var j := OptimizerJournal.new()
	for e in d.get("entries", []):
		if e is Dictionary:
			j.entries.append(e)
	if j.entries.size() > MAX_ENTRIES:
		j.entries = j.entries.slice(j.entries.size() - MAX_ENTRIES)
	return j


static func load_from(path: String) -> OptimizerJournal:
	if path.is_empty() or not FileAccess.file_exists(path):
		return OptimizerJournal.new()
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return from_dict(data) if data is Dictionary else OptimizerJournal.new()


func save_to(path: String) -> bool:
	if path.is_empty():
		return false
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(to_dict()))
	return true
