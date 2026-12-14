class_name SimkitVillage
extends VillageHost

## The village layer of a year run (F-056 Year One, plans/YEAR_ONE_SLICE_PLAN.md):
## VillageHost's rules read through the year kernel. `prepare` before
## SimkitYear.begin (expands, prices and packs the projects), `attach` after
## (hooks the year's day close). People as agents build on the camp's board;
## people as rates are modelled at RATE_BUILD_H_PER_PERSON_DAY.

var year: Object = null
var _events_seen := 0


func prepare(p_sgv: Node, p_design: Dictionary, p_ids: Dictionary) -> void:
	setup_from_design(p_sgv, p_design, p_ids)
	if str(agenda.charter.get("name", "")).is_empty():
		title = str(p_design.get("name", title))
	pack_projects()


func attach(p_year: Object) -> void:
	year = p_year
	year.set("on_day", Callable(self, "day"))


func _pop() -> bool:
	return year != null and bool(year.get("_pop_driven"))


func _bridge() -> Object:
	return year.get("bridge") if year != null else null


func _flow() -> Object:
	return year.get("flow") if year != null else null


func _people() -> int:
	var b := _bridge()
	if b != null and not hab_id.is_empty() and _pop():
		var s: Dictionary = b.call("summary_for", hab_id)
		if not s.is_empty():
			return int(s.get("count", 0))
	return super._people()


func _departures() -> int:
	var pp: Dictionary = year.get("people")
	return int(pp.get("departures", 0))


func _ac_off_today() -> float:
	var rows: Array = year.get("daily")
	return float((rows[rows.size() - 1] as Dictionary).get("ac_off_h", 0.0)) if not rows.is_empty() else 0.0


func _board() -> NpcChoreBoard:
	var b := _bridge()
	if b == null or not _pop() or hab_id.is_empty():
		return null
	return b.call("chore_board_for", hab_id) as NpcChoreBoard


func _after_power() -> void:
	super._after_power()
	if year == null:
		return
	var solar: Object = year.get("solar")
	var cap := maxf(float(solar.get("BATTERY_CAPACITY_KWH")), 0.001)
	year.set("cap_kwh", cap)
	year.set("soc", minf(float(year.get("soc")), cap))


func _host_points(_d: int) -> void:
	var evs: Array = year.get("events")
	while _events_seen < evs.size():
		var e: Dictionary = evs[_events_seen]
		_events_seen += 1
		match str(e.get("kind", "")):
			"power":
				agenda.chronicle.add(int(e["day"]), "power", "The batteries ran low and the AC went off.", 2, "ac")
			"tank":
				agenda.chronicle.add(int(e["day"]), "shortage", "%s." % str(e.get("text", "A store ran empty")), 2)
