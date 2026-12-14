class_name SimkitVillage
extends RefCounted

## The village layer of a year run (F-056 Year One, plans/YEAR_ONE_SLICE_PLAN.md).
##
## A design with `charter` and `development` keys runs as a camp that starts
## with what it arrived with and builds the rest over the year:
## - `prepare` (before SimkitYear.begin) packs every project's nodes
##   (`packed_3d`: panels, batteries, machines and beds make nothing until built);
## - `attach` hooks the year's day close;
## - once a sim-day the agenda gets the day's metrics, orders and builds;
##   building is a real chore on the camp's board (people as agents) or
##   modelled hours (people as rates); a finished project's nodes are unpacked;
## - food and water run low -> the council buys supplies / a water truck.
##
## design.development = {habitat: design id, supplies: design id, water: design
## id, opening_extra_usd, projects: [{id, label, kind, metric, nodes: [design
## ids], each: bool, hours, crew_min, crew_max, price_key | usd, lead_days,
## beds, after, auto}]}. `each` makes one project per expanded copy
## ({n} in the label is its number).

## Modelled building hours a person gives a day when people run as rates
## (time-use Phase 9 measured ~2–3 h of work a day on Closed Loop Ten). Estimate.
const RATE_BUILD_H_PER_PERSON_DAY := 2.5
const SUPPLY_LOW_SHARE := 0.30
const WATER_DAYS_LOW := 7.0
const WATER_L_PERSON_DAY := 50.0
const WATER_LOAD_M3 := 15.0
const STORM_SEVERITY := 0.35
const CHORE_KEY := "village|"

var agenda := VillageAgenda.new()
var year: Object = null
var sgv: Node = null
var model: GraphModel = null
var design: Dictionary = {}
var ids: Dictionary = {}          # design id -> [graph ids]
var hab_id := ""
var supplies_id := ""
var water_id := ""
var opening_usd := 0.0
var opening_priced := 0.0
var _food_hist: Array = []        # [[grown_kcal, need_kcal]] per day
var _acoff_hist: Array = []
var _kcal_last := 0.0
var _events_seen := 0
var _departures_seen := 0
var _truck_m3 := 0.0
var _chore_of := {}               # project id -> chore id
var _dump: Array = []             # [{bin: graph id, until: project id, name}]
var _dump_runs := 0


static func wants(d: Dictionary) -> bool:
	return d.get("charter") is Dictionary and d.get("development") is Dictionary


## Expand the projects to graph ids, price them, pack their nodes and book the
## opening. Call after the design is built, before SimkitYear.begin.
func prepare(p_sgv: Node, p_design: Dictionary, p_ids: Dictionary) -> void:
	sgv = p_sgv
	design = p_design
	ids = p_ids
	model = sgv.get("model")
	var dev: Dictionary = design["development"]
	hab_id = _first(str(dev.get("habitat", "hab")))
	supplies_id = _first(str(dev.get("supplies", "")))
	water_id = _first(str(dev.get("water", "")))
	var projects: Array = []
	var in_project := {}
	for raw in (dev.get("projects", []) as Array):
		if not (raw is Dictionary):
			continue
		var pr: Dictionary = raw
		var groups: Array = []
		if bool(pr.get("each", false)) and (pr.get("nodes", []) as Array).size() == 1:
			var gl: Array = ids.get(str((pr["nodes"] as Array)[0]), [])
			for i in gl.size():
				groups.append([[gl[i]], i + 1])
		else:
			var all: Array = []
			for nid in (pr.get("nodes", []) as Array):
				all.append_array(ids.get(str(nid), []) as Array)
			groups.append([all, 0])
		for gr in groups:
			var p := pr.duplicate(true)
			var n := int(gr[1])
			if n > 0:
				p["id"] = "%s_%d" % [str(pr.get("id", "p")), n]
				p["label"] = str(pr.get("label", p["id"])).replace("{n}", str(n))
				var af: Array = []
				for a in (pr.get("after", []) as Array):
					af.append(str(a).replace("{n}", str(n)))
				p["after"] = af
			p["nodes"] = gr[0]
			var cost := 0.0
			for gid in (gr[0] as Array):
				cost += float((model.get_item(str(gid)).get("specs", {}) as Dictionary).get("cost", 0.0))
				in_project[str(gid)] = true
			p["preset_cost"] = cost
			projects.append(p)
	# What the camp arrived with, priced where the presets know.
	opening_priced = 0.0
	for it: Dictionary in model.items:
		var iid := str(it.get("id", ""))
		if in_project.has(iid) or bool(it.get("is_virtual", false)):
			continue
		opening_priced += float((it.get("specs", {}) as Dictionary).get("cost", 0.0))
	opening_usd = opening_priced + float(dev.get("opening_extra_usd", 0.0))
	# Bins nothing on site can empty yet go to the dump until the machine that
	# empties them is built.
	_dump.clear()
	for db in (dev.get("dump_bins", []) as Array):
		if db is Dictionary:
			for gid in (ids.get(str(db.get("bin", "")), []) as Array):
				var nm := str((model.get_item(str(gid)).get("specs", {}) as Dictionary).get("name", gid))
				_dump.append({"bin": str(gid), "until": str(db.get("until", "")), "name": nm})
	var st: Dictionary = design.get("start", {})
	agenda.setup(design["charter"], projects, int(st.get("month", 1)))
	for p: Dictionary in agenda.projects:
		for gid in (p["nodes"] as Array):
			sgv.call("set_item_packed_3d", str(gid), true)
	if sgv.has_method("_sync_solar_ui_from_graph"):
		sgv.call("_sync_solar_ui_from_graph")


func attach(p_year: Object) -> void:
	year = p_year
	year.set("on_day", Callable(self, "_on_day"))
	agenda.chronicle.add(0, "arrival", "What they brought cost about $%s (the presets price $%s of it)." % [
		UiText.thousands(roundi(opening_usd)), UiText.thousands(roundi(opening_priced))], 1)


func _first(nid: String) -> String:
	var l: Array = ids.get(nid, [])
	return str(l[0]) if not l.is_empty() else ""


func _people() -> int:
	var b: Object = year.get("bridge")
	if b != null and not hab_id.is_empty() and bool(year.get("_pop_driven")):
		var s: Dictionary = b.call("summary_for", hab_id)
		if not s.is_empty():
			return int(s.get("count", 0))
	var it := model.get_item(hab_id)
	return int((it.get("specs", {}) as Dictionary).get("occupants", design.get("people", 0)))


func _kcal_made() -> float:
	var flow: Object = year.get("flow")
	var d: Dictionary = flow.get("food_kcal_made")
	var s := 0.0
	for k in d:
		s += float(d[k])
	return s


func _tank(iid: String) -> Dictionary:
	var it := model.get_item(iid)
	if it.is_empty():
		return {}
	var sp: Dictionary = it.get("specs", {})
	var cap := float(sp.get("capacity_qty", 0.0))
	return {"cap": cap, "qty": clampf(float(sp.get("level", 0.0)), 0.0, 1.0) * cap,
		"kind": ResourceKinds.normalize_kind(str(sp.get("resource_kind", ""))), "specs": sp}


func _on_day(day: int, t: float) -> void:
	var people := _people()
	# The day's metrics.
	var kc := _kcal_made()
	var grown := maxf(kc - _kcal_last, 0.0)
	_kcal_last = kc
	_food_hist.append([grown, float(people) * CampProvisioning.kcal_per_person_day()])
	if _food_hist.size() > 30:
		_food_hist.pop_front()
	var g := 0.0
	var need := 0.0
	for r in _food_hist:
		g += float(r[0])
		need += float(r[1])
	var rows: Array = year.get("daily")
	var off := float((rows[rows.size() - 1] as Dictionary).get("ac_off_h", 0.0)) if not rows.is_empty() else 0.0
	_acoff_hist.append(off)
	if _acoff_hist.size() > 30:
		_acoff_hist.pop_front()
	var off_sum := 0.0
	for o in _acoff_hist:
		off_sum += float(o)
	var metrics := {
		"food_from_site_pct": clampf(100.0 * g / need, 0.0, 999.0) if need > 1.0 else 0.0,
		"truck_water_m3": _truck_m3,
		"housed_pct": minf(100.0 * float(agenda.housed_beds()) / maxf(float(people), 1.0), 100.0),
		"power_ok_pct": 100.0 * (1.0 - off_sum / maxf(24.0 * float(_acoff_hist.size()), 1.0)),
		"people": float(people),
		"cash_usd": agenda.ledger.cash,
	}
	# Building hours when people are rates.
	var bh := {}
	var board := _board()
	if board == null:
		var building: Array = []
		for p: Dictionary in agenda.projects:
			if str(p["state"]) == "building":
				building.append(p)
		var pool := float(people) * RATE_BUILD_H_PER_PERSON_DAY
		for p: Dictionary in building:
			bh[str(p["id"])] = minf(pool / float(building.size()), float(p["crew_max"]) * 8.0)
	_world_points(day, t, people)
	var out := agenda.step(day, {"people": people, "metrics": metrics, "build_hours": bh,
		"build_h_day": float(people) * RATE_BUILD_H_PER_PERSON_DAY})
	for pid in (out["start"] as Array):
		_start_build(str(pid))
	if board != null:
		for pid in _chore_of.keys():
			var c: Dictionary = board.find(str(_chore_of[pid]))
			if c.is_empty():
				continue
			var done := int(c.get("done_day", -1)) >= 0
			var h := float(c.get("chore_hours", 0.0)) if done else float(c.get("progress_h", 0.0))
			if agenda.set_progress(str(pid), h, day):
				(out["done"] as Array).append(str(pid))
	for pid in (out["done"] as Array):
		_commission(str(pid), t)
	for dv: Dictionary in (out["deliveries"] as Array):
		_deliver(dv, t)
	for k in (out["joins"] as Array):
		var b: Object = year.get("bridge")
		if b != null and bool(year.get("_pop_driven")):
			b.call("camp_grow", hab_id, int(k), Vector2.ZERO)
		else:
			# People as rates: the habitat simply bills more people.
			var it := model.get_item(hab_id)
			var sp: Dictionary = (it.get("specs", {}) as Dictionary).duplicate()
			sp["occupants"] = int(sp.get("occupants", 0)) + int(k)
			model.update_item(hab_id, {"specs": sp})
	_restock(day, people)
	_dump_full_bins(day)
	if day > 0 and day % 30 == 0:
		agenda.chronicle.add(day, "event", "Month %d: %d people, %d %% of the food grown here, %d of %d projects built, $%s in the fund." % [
			day / 30, people, roundi(float(metrics["food_from_site_pct"])), agenda.count("done"),
			agenda.projects.size(), UiText.thousands(roundi(agenda.ledger.cash))], 2)


func _board() -> NpcChoreBoard:
	var b: Object = year.get("bridge")
	if b == null or not bool(year.get("_pop_driven")) or hab_id.is_empty():
		return null
	return b.call("chore_board_for", hab_id) as NpcChoreBoard


func _start_build(pid: String) -> void:
	var board := _board()
	if board == null:
		return
	var p := agenda.project(pid)
	var cid := board.add_chore("Build: %s" % str(p["label"]), float(p["hours"]), {
		"repeat": "once", "min_workers": int(p["crew_min"]), "max_workers": int(p["crew_max"]),
		"window": {"start_h": 7.0, "end_h": 18.0}, "priority": NpcChoreBoard.PRIORITY_NORMAL,
		"chore_key": CHORE_KEY + pid})
	if not cid.is_empty():
		_chore_of[pid] = cid


func _commission(pid: String, t: float) -> void:
	var p := agenda.project(pid)
	var power := false
	for gid in (p.get("nodes", []) as Array):
		var it := model.get_item(str(gid))
		if str(it.get("type", "")) in ["panel", "battery", "controller", "compound"]:
			power = true
		sgv.call("set_item_packed_3d", str(gid), false)
		# A crop is planted the day its bed is finished, not at the arrival.
		var sp: Dictionary = model.get_item(str(gid)).get("specs", {})
		if sp.has("planted_abs_h") or sp.has("vine_yield_kg"):
			sp["planted_abs_h"] = t
	if power and sgv.has_method("_sync_solar_ui_from_graph"):
		sgv.call("_sync_solar_ui_from_graph")
		var solar: Object = year.get("solar")
		var cap := maxf(float(solar.get("BATTERY_CAPACITY_KWH")), 0.001)
		year.set("cap_kwh", cap)
		year.set("soc", minf(float(year.get("soc")), cap))
	var board := _board()
	if board != null and _chore_of.has(pid):
		board.remove_chore(str(_chore_of[pid]))
		_chore_of.erase(pid)


func _deliver(dv: Dictionary, t: float) -> void:
	var flow: Object = year.get("flow")
	var target := str(dv.get("target", ""))
	var tk := _tank(target)
	if tk.is_empty():
		return
	var qty := float(dv["qty"])
	match str(dv["key"]):
		"water_truck_m3":
			flow.call("add_external_flow", target, str(tk["kind"]), qty * 1000.0)
			agenda.chronicle.add(int((t - float(year.get("start_abs"))) / 24.0), "shortage",
				"A %d m³ water truck came (the cistern was nearly dry)." % roundi(qty), 2, "water_truck")
		"supplies_kg":
			var man := _scaled_manifest(tk["specs"] as Dictionary, qty)
			var kg := float(flow.call("ledger_add_items", target, man, t)) if not man.is_empty() else qty
			flow.call("add_external_flow", target, str(tk["kind"]), kg)


func _scaled_manifest(sp: Dictionary, kg: float) -> Dictionary:
	var m: Dictionary = sp.get("manifest", {}) if sp.get("manifest", {}) is Dictionary else {}
	var basket := 0.0
	for pid in m:
		basket += FoodProducts.gross_g(FoodProducts.product(str(pid))) / 1000.0 * float(int(m[pid]))
	if basket <= 0.0:
		return {}
	var out := {}
	for pid in m:
		var n := int(round(float(int(m[pid])) * kg / basket))
		if n > 0:
			out[pid] = n
	return out


func _restock(day: int, people: int) -> void:
	if not supplies_id.is_empty():
		var s := _tank(supplies_id)
		if not s.is_empty() and float(s["qty"]) < SUPPLY_LOW_SHARE * float(s["cap"]):
			var qty := float(s["cap"]) - float(s["qty"])
			var arrive := agenda.restock(day, "supplies_kg", qty, supplies_id,
				"Food staples (%d kg)" % roundi(qty))
			if arrive >= 0:
				agenda.chronicle.add(day, "shortage", "Food stores low: %d kg of staples ordered." % roundi(qty), 1, "supplies")
	if not water_id.is_empty():
		var w := _tank(water_id)
		var need_l := float(people) * WATER_L_PERSON_DAY * WATER_DAYS_LOW
		if not w.is_empty() and float(w["qty"]) < need_l:
			if agenda.restock(day, "water_truck_m3", WATER_LOAD_M3, water_id, "Water truck (%d m³)" % roundi(WATER_LOAD_M3)) >= 0:
				_truck_m3 += WATER_LOAD_M3


## The newest departures' reasons, in words: " (thirst, heat)" or "".
func _why_left(n: int) -> String:
	var b: Object = year.get("bridge")
	if b == null or hab_id.is_empty():
		return ""
	var engines: Variant = b.get("_engines")
	var eng: Object = (engines as Dictionary).get(hab_id) if engines is Dictionary else null
	if eng == null:
		return ""
	var deps: Variant = eng.get("_departures")
	if not (deps is Array) or (deps as Array).is_empty():
		return ""
	var tail: Array = (deps as Array).slice(maxi((deps as Array).size() - n, 0))
	var seen := {}
	for d in tail:
		var r := str((d as Dictionary).get("reason", "")).strip_edges()
		if r != "":
			seen[r] = true
	return "" if seen.is_empty() else " (%s)" % ", ".join(seen.keys())


const DUMP_AT := 0.8


func _dump_full_bins(day: int) -> void:
	var flow: Object = year.get("flow")
	var names: Array = []
	for db: Dictionary in _dump:
		var until := agenda.project(str(db["until"]))
		if not until.is_empty() and str(until["state"]) == "done":
			continue
		var tk := _tank(str(db["bin"]))
		if tk.is_empty() or float(tk["cap"]) <= 0.0 or float(tk["qty"]) < DUMP_AT * float(tk["cap"]):
			continue
		flow.call("add_external_flow", str(db["bin"]), str(tk["kind"]), -float(tk["qty"]))
		names.append(str(db["name"]))
	if names.is_empty():
		return
	_dump_runs += 1
	var pr := VillagePrices.restock("dump_run", 1.0)
	agenda.ledger.add(day, -float(pr["usd"]), "restock", "Dump run")
	agenda.chronicle.add(day, "shortage", "A dump run took the full %s to the transfer station." % ", ".join(names), 1, "dump")


func _world_points(day: int, t: float, people: int) -> void:
	var ch := agenda.chronicle
	var evs: Array = year.get("events")
	while _events_seen < evs.size():
		var e: Dictionary = evs[_events_seen]
		_events_seen += 1
		match str(e.get("kind", "")):
			"power":
				ch.add(int(e["day"]), "power", "The batteries ran low and the AC went off.", 2, "ac")
			"tank":
				ch.add(int(e["day"]), "shortage", "%s." % str(e.get("text", "A store ran empty")), 2)
	var pp: Dictionary = year.get("people")
	var dep := int(pp.get("departures", 0))
	if dep > _departures_seen:
		var why := _why_left(dep - _departures_seen)
		ch.add(day, "people", "%d %s left%s (%d remain)." % [dep - _departures_seen,
			"person" if dep - _departures_seen == 1 else "people", why, people], 3)
		_departures_seen = dep
	var ew: Node = Engine.get_main_loop().root.get_node_or_null("ExtremeWeather") if Engine.get_main_loop() is SceneTree else null
	if ew != null and bool(ew.call("is_enabled")):
		var worst := {}
		for h in [3.0, 9.0, 15.0, 21.0]:
			var hz: Dictionary = ew.call("resolve_at", t - 24.0 + h)
			if float(hz.get("severity", 0.0)) > float(worst.get("severity", 0.0)):
				worst = hz
		if float(worst.get("severity", 0.0)) >= STORM_SEVERITY:
			ch.add(day, "storm", "%s (%d %%)." % [str(worst.get("label", "Bad weather")),
				roundi(100.0 * float(worst["severity"]))], 2, "hz_" + str(worst.get("id", "")))


func finish() -> Dictionary:
	var d := agenda.to_dict()
	d["opening_usd"] = opening_usd
	d["opening_priced_usd"] = opening_priced
	d["truck_water_m3"] = _truck_m3
	d["dump_runs"] = _dump_runs
	return d


func chronicle_markdown() -> String:
	var title := "%s: the first year" % str((design.get("charter", {}) as Dictionary).get("name", design.get("name", "The village")))
	var money := agenda.money_lines()
	money.insert(0, "What they arrived with: about $%s (presets priced $%s of it)." % [
		UiText.thousands(roundi(opening_usd)), UiText.thousands(roundi(opening_priced))])
	return agenda.chronicle.markdown(title, agenda.goal_lines(), money)
