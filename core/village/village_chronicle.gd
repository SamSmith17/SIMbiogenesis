class_name VillageChronicle
extends RefCounted

## The village's year as plot points (F-056 Year One). Pure.
##
## A plot point = {day, kind, text, weight 1..3}. Kinds: arrival, build, order,
## delivery, shortage, storm, power, money, people, goal, event. `bullets`
## gives the year as bullet points by month: every weight-3 point, then the
## heaviest others, at most MAX_PER_MONTH a month, with repeats folded ("the
## AC went off 4 times"). Prose can be written from these later.

const MAX_PER_MONTH := 8
const MONTH_DAYS := 30
const MONTHS := ["January", "February", "March", "April", "May", "June", "July",
	"August", "September", "October", "November", "December"]

var points: Array = []
## start_month 1..12 (the arrival's month) for the month names.
var start_month := 1
var _seen := {}


func add(day: int, kind: String, text: String, weight: int = 1, fold_key: String = "") -> void:
	if fold_key != "":
		var k := "%d|%s" % [day / MONTH_DAYS, fold_key]
		if _seen.has(k):
			var p: Dictionary = points[int(_seen[k])]
			p["count"] = int(p.get("count", 1)) + 1
			return
		_seen[k] = points.size()
	points.append({"day": day, "kind": kind, "text": text, "weight": clampi(weight, 1, 3), "count": 1,
		"fold": fold_key})


func month_name(m: int) -> String:
	return MONTHS[(start_month - 1 + m) % 12]


## -> [{month, name, items: [text]}] in month order.
func bullets() -> Array:
	var by_m := {}
	for i in points.size():
		var p: Dictionary = points[i]
		var m := int(p["day"]) / MONTH_DAYS
		if not by_m.has(m):
			by_m[m] = []
		(by_m[m] as Array).append(i)
	var keys := by_m.keys()
	keys.sort()
	var out: Array = []
	for m in keys:
		var idx: Array = by_m[m]
		idx.sort_custom(func(a: int, b: int) -> bool:
			var pa: Dictionary = points[a]
			var pb: Dictionary = points[b]
			if int(pa["weight"]) != int(pb["weight"]):
				return int(pa["weight"]) > int(pb["weight"])
			return int(pa["day"]) < int(pb["day"]))
		var keep := idx.slice(0, MAX_PER_MONTH)
		keep.sort_custom(func(a: int, b: int) -> bool: return int((points[a] as Dictionary)["day"]) < int((points[b] as Dictionary)["day"]))
		var items: Array = []
		for i in keep:
			items.append(_text(points[i]))
		var dropped := idx.size() - keep.size()
		if dropped > 0:
			items.append("…and %d smaller things" % dropped)
		out.append({"month": int(m), "name": month_name(int(m)), "items": items})
	return out


func _text(p: Dictionary) -> String:
	var t := "Day %d: %s" % [int(p["day"]), str(p["text"])]
	if int(p.get("count", 1)) > 1:
		t += " (%d times this month)" % int(p["count"])
	return t


## The year in markdown: goals first, then month by month.
func markdown(title: String, goal_lines: Array, money_lines: Array) -> String:
	var s := "# %s\n\n" % title
	if not goal_lines.is_empty():
		s += "## Goals\n\n"
		for g in goal_lines:
			s += "- %s\n" % str(g)
		s += "\n"
	if not money_lines.is_empty():
		s += "## Money\n\n"
		for g in money_lines:
			s += "- %s\n" % str(g)
		s += "\n"
	s += "## The year\n\n"
	for mo: Dictionary in bullets():
		s += "### %s\n\n" % str(mo["name"])
		for it in (mo["items"] as Array):
			s += "- %s\n" % str(it)
		s += "\n"
	return s


func to_array() -> Array:
	return points.duplicate(true)


func to_state() -> Dictionary:
	return {"start_month": start_month, "points": points.duplicate(true)}


func from_state(d: Dictionary) -> void:
	start_month = clampi(int(d.get("start_month", 1)), 1, 12)
	points = []
	_seen = {}
	for p in (d.get("points", []) as Array):
		if not (p is Dictionary):
			continue
		var q: Dictionary = (p as Dictionary).duplicate()
		q["day"] = int(q.get("day", 0))
		q["weight"] = clampi(int(q.get("weight", 1)), 1, 3)
		q["count"] = maxi(int(q.get("count", 1)), 1)
		var fk := str(q.get("fold", ""))
		if fk != "":
			_seen["%d|%s" % [int(q["day"]) / MONTH_DAYS, fk]] = points.size()
		points.append(q)
