class_name OutageEvent
extends RefCounted

## A power cut the player puts on the clock (F-061 P6). Pure: a record is
## {id, label, from_h, to_h, source "player"} in absolute sim hours. The grid is
## down from the start minute up to (not at) the end minute. Overlapping cuts join.
##
## What it reaches: the town's lights (the `grid_power` shader global) and every
## house with its own utility service. It does not stop a site's "Grid Import" node.

const MAX := 32
const MIN_H := 1.0 / 60.0          # a minute
const MAX_H := 24.0 * 30.0         # a month
const DEFAULT_H := 4.0
const LENGTHS_H := [1.0, 4.0, 12.0, 24.0, 72.0]
const COORD_MAX := 1.0e9
const LIMITS := "A power cut darkens the town's lights and houses with their own service. It does not stop a site's Grid Import node."


static func _f(v: Variant) -> float:
	if v is float or v is int:
		return float(v)
	if v is String and (v as String).is_valid_float():
		return float(v)
	return NAN


## A clean copy, or {} when it cannot be a power cut.
static func clean(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var d := raw as Dictionary
	var a := _f(d.get("from_h"))
	var b := _f(d.get("to_h"))
	if not (is_finite(a) and is_finite(b)) or absf(a) > COORD_MAX or absf(b) > COORD_MAX:
		return {}
	if b - a < MIN_H - 1e-9:
		return {}
	b = minf(b, a + MAX_H)
	var id := str(d.get("id", ""))
	if id == "":
		id = "out_%08x" % (hash("%.6f|%.6f" % [a, b]) & 0x7fffffff)
	var label := str(d.get("label", "")).strip_edges().left(60)
	if label == "":
		label = "Power cut"
	return {"id": id, "label": label, "from_h": a, "to_h": b, "source": "player"}


static func clean_list(raw: Variant) -> Array:
	var out: Array = []
	if not (raw is Array):
		return out
	var seen := {}
	for r: Variant in raw:
		var e := clean(r)
		if e.is_empty() or seen.has(e["id"]):
			continue
		seen[e["id"]] = true
		out.append(e)
		if out.size() >= MAX:
			break
	out.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return float(x["from_h"]) < float(y["from_h"]))
	return out


## A new cut of `hours` from `at_h`.
static func make(at_h: float, hours: float = DEFAULT_H, label: String = "") -> Dictionary:
	return clean({"from_h": at_h, "to_h": at_h + hours, "label": label})


## Is the grid down at `abs_h`? From the start minute up to the end minute.
static func down_at(list: Array, abs_h: float) -> bool:
	for e: Dictionary in list:
		if abs_h >= float(e["from_h"]) and abs_h < float(e["to_h"]):
			return true
	return false


## Spans [{from_h, to_h}] sorted and joined where they overlap or touch.
static func merged(spans: Array) -> Array:
	var s: Array = []
	for e: Variant in spans:
		if e is Dictionary and is_finite(float((e as Dictionary).get("from_h", NAN))) \
				and is_finite(float((e as Dictionary).get("to_h", NAN))) \
				and float(e["to_h"]) > float(e["from_h"]):
			s.append({"from_h": float(e["from_h"]), "to_h": float(e["to_h"])})
	s.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return float(x["from_h"]) < float(y["from_h"]))
	var out: Array = []
	for e: Dictionary in s:
		if not out.is_empty() and float(e["from_h"]) <= float(out[-1]["to_h"]) + 1e-9:
			out[-1]["to_h"] = maxf(float(out[-1]["to_h"]), float(e["to_h"]))
		else:
			out.append(e)
	return out


## Retimed / renamed copy of a record inside `list` (by id): {"from_h", "hours", "label"}.
static func edited(list: Array, id: String, patch: Dictionary) -> Array:
	var out: Array = []
	for e: Dictionary in list:
		if str(e["id"]) != id:
			out.append(e)
			continue
		var n := e.duplicate()
		var a := float(patch.get("from_h", n["from_h"]))
		var len_h := float(patch.get("hours", float(n["to_h"]) - float(n["from_h"])))
		n["from_h"] = a
		n["to_h"] = a + len_h
		if patch.has("label"):
			n["label"] = str(patch["label"])
		var c := clean(n)
		if not c.is_empty():
			out.append(c)
	return clean_list(out)


## "Power cut, 4 h from 18:00 on 12 Jan" style words (the timecode from the caller).
static func words(e: Dictionary, timecode: Callable = Callable()) -> String:
	var h := float(e["to_h"]) - float(e["from_h"])
	var at: String = str(timecode.call(float(e["from_h"]))) if timecode.is_valid() else ""
	return "%s, %s%s" % [str(e.get("label", "Power cut")), UiText.duration(h), (" from " + str(at)) if at != "" else ""]
