class_name VillageHost
extends RefCounted

## The village's rules on top of a running site (F-056): the same in the year
## kernel (SimkitVillage) and in the game (VillageRuntime). A subclass says how
## to read the site (`_people`, `_kcal_made`, `_ac_off_today`, `_board`, ...);
## everything else is here:
## - `setup_from_design` expands the development pool to graph ids, prices it
##   and books the opening;
## - `pack_projects` packs every project's nodes (nothing works until built);
## - `day(day, t)` once a sim-day: the metrics, the agenda's step, building,
##   commissioning, restocks, dump runs, the chronicle's world points.
##
## design.development = {habitat, supplies, water: design ids,
## opening_extra_usd, dump_bins: [{bin, until}], projects: [{id, label, kind,
## metric, nodes: [design ids], each, hours, crew_min, crew_max, price_key |
## usd, lead_days, beds, after, auto}]}. `each` = one project per expanded copy
## ({n} in the label is its number).

## Building hours a person gives a day when nobody is simulated (time-use
## Phase 9 measured ~2–3 h of work a day on Closed Loop Ten). Estimate.
const RATE_BUILD_H_PER_PERSON_DAY := 2.5
const SUPPLY_LOW_SHARE := 0.30
const WATER_DAYS_LOW := 7.0
const WATER_L_PERSON_DAY := 50.0
const WATER_LOAD_M3 := 15.0
const STORM_SEVERITY := 0.35
const DUMP_AT := 0.8
const CHORE_KEY := "village|"
const STATE_VERSION := 1

var agenda := VillageAgenda.new()
var sgv: Node = null
var model: GraphModel = null
var hab_id := ""
var supplies_id := ""
var water_id := ""
var opening_usd := 0.0
var opening_priced := 0.0
var title := "The village"
var _food_hist: Array = []        # the food share grown here (%) per day
var _acoff_hist: Array = []
var _kcal_last := -1.0
var _departures_seen := 0
var _truck_m3 := 0.0
var _chore_of := {}               # project id -> chore id
var _chore_base := {}             # project id -> hours already done when its chore was made
var _dump: Array = []             # [{bin: graph id, until: project id, name}]
var _dump_runs := 0
var _last_metrics := {}


static func wants(d: Dictionary) -> bool:
	return d.get("charter") is Dictionary and d.get("development") is Dictionary


## Expand the projects to graph ids, price them and book the opening.
## ids: design id -> [graph ids] (SimkitBuilder's map).
func setup_from_design(p_sgv: Node, design: Dictionary, ids: Dictionary) -> void:
	sgv = p_sgv
	model = sgv.get("model")
	var dev: Dictionary = design["development"]
	var first := func(nid: String) -> String:
		var l: Array = ids.get(nid, [])
		return str(l[0]) if not l.is_empty() else ""
	hab_id = first.call(str(dev.get("habitat", "hab")))
	supplies_id = first.call(str(dev.get("supplies", "")))
	water_id = first.call(str(dev.get("water", "")))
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
	opening_priced = 0.0
	for it: Dictionary in model.items:
		var iid := str(it.get("id", ""))
		if in_project.has(iid) or bool(it.get("is_virtual", false)):
			continue
		opening_priced += float((it.get("specs", {}) as Dictionary).get("cost", 0.0))
	opening_usd = opening_priced + float(dev.get("opening_extra_usd", 0.0))
	_dump.clear()
	for db in (dev.get("dump_bins", []) as Array):
		if db is Dictionary:
			for gid in (ids.get(str(db.get("bin", "")), []) as Array):
				var nm := str((model.get_item(str(gid)).get("specs", {}) as Dictionary).get("name", gid))
				_dump.append({"bin": str(gid), "until": str(db.get("until", "")), "name": nm})
	var st: Dictionary = design.get("start", {})
	agenda.setup(design["charter"], projects, int(st.get("month", 1)))
	title = str(agenda.charter.get("name", design.get("name", "The village")))
	agenda.chronicle.add(0, "arrival", "What they brought cost about $%s (the presets price $%s of it)." % [
		UiText.thousands(roundi(opening_usd)), UiText.thousands(roundi(opening_priced))], 1)


func pack_projects() -> void:
	for p: Dictionary in agenda.projects:
		if str(p["state"]) == "done":
			continue
		for gid in (p["nodes"] as Array):
			sgv.call("set_item_packed_3d", str(gid), true)
	_after_power()


# -- What a subclass says about the site -----------------------------------------

func _people() -> int:
	var it := model.get_item(hab_id)
	return int((it.get("specs", {}) as Dictionary).get("occupants", 0))


func _flow() -> Object:
	return sgv.get("_resource_flow") if sgv != null else null


## One day's share of the people's food that came from the site, 0..100:
## the grown share of the food on hand while there is a day's worth of it
## (a full pantry stops the growers crediting anything, though people eat
## their own harvest from it), else what was grown today against the need.
func _food_day_pct(grown_kcal: float, need_kcal: float) -> float:
	var flow := _flow()
	if flow != null and flow.has_method("food_on_hand"):
		var fh: Dictionary = flow.call("food_on_hand", -1.0)
		if float(fh.get("kcal", 0.0)) >= maxf(need_kcal, 1.0):
			return 100.0 * clampf(float(fh.get("share", 0.0)), 0.0, 1.0)
	return 100.0 * clampf(grown_kcal / need_kcal, 0.0, 1.0) if need_kcal > 1.0 else 0.0


func _kcal_made() -> float:
	var flow := _flow()
	if flow == null:
		return 0.0
	var d: Dictionary = flow.get("food_kcal_made")
	var s := 0.0
	for k in d:
		s += float(d[k])
	return s


## Hours the AC was off over the day that just closed.
func _ac_off_today() -> float:
	return 0.0


func _board() -> NpcChoreBoard:
	return null


func _bridge() -> Object:
	return null


func _departures() -> int:
	var b := _bridge()
	if b == null or hab_id.is_empty():
		return 0
	var s: Dictionary = b.call("summary_for", hab_id)
	return int(s.get("departures", 0))


## Building hours for projects nobody works on the board (people as rates).
func _modelled_build() -> bool:
	return _board() == null


func _grow(k: int) -> void:
	var b := _bridge()
	if b != null and _board() != null:
		b.call("camp_grow", hab_id, k, Vector2.ZERO)
		return
	var it := model.get_item(hab_id)
	var sp: Dictionary = (it.get("specs", {}) as Dictionary).duplicate()
	sp["occupants"] = int(sp.get("occupants", 0)) + k
	model.update_item(hab_id, {"specs": sp})


## A building project begins: by default a chore on the camp's board.
func _start_build(pid: String, _t: float) -> void:
	_add_build_chore(pid)


## The crew's job for a building project, for the hours still to do. Also made
## later for a project that has none: one started while the board did not
## exist yet (the first frames after a load) or whose chore was lost held a
## crew slot for ever.
func _add_build_chore(pid: String) -> void:
	var board := _board()
	if board == null:
		return
	var p := agenda.project(pid)
	var done := float(p.get("progress_h", 0.0))
	var left := float(p["hours"]) - done
	if left <= 1e-6:
		return
	var cid := board.add_chore("Build: %s" % str(p["label"]), left, {
		"repeat": "once", "min_workers": int(p["crew_min"]), "max_workers": int(p["crew_max"]),
		"window": {"start_h": 7.0, "end_h": 18.0}, "priority": NpcChoreBoard.PRIORITY_NORMAL,
		"chore_key": CHORE_KEY + pid})
	if not cid.is_empty():
		_chore_of[pid] = cid
		_chore_base[pid] = done


## Person-hours done on a project, or -1 when nothing reports it.
func _build_progress(pid: String) -> float:
	var board := _board()
	if board == null:
		return -1.0
	var c: Dictionary = board.find(str(_chore_of.get(pid, "")))
	if c.is_empty():
		_chore_of.erase(pid)
		_add_build_chore(pid)
		c = board.find(str(_chore_of.get(pid, "")))
		if c.is_empty():
			return -1.0
	var base := float(_chore_base.get(pid, 0.0))
	if int(c.get("done_day", -1)) >= 0:
		return base + float(c.get("chore_hours", 0.0))
	return base + float(c.get("progress_h", 0.0))


func _unpack_node(gid: String) -> void:
	sgv.call("set_item_packed_3d", gid, false)


func _after_power() -> void:
	if sgv != null and sgv.has_method("_sync_solar_ui_from_graph"):
		sgv.call("_sync_solar_ui_from_graph")


func _hazard_worst(t: float) -> Dictionary:
	var ml := Engine.get_main_loop()
	var ew: Node = (ml as SceneTree).root.get_node_or_null("ExtremeWeather") if ml is SceneTree else null
	if ew == null or not bool(ew.call("is_enabled")):
		return {}
	var worst := {}
	for h in [3.0, 9.0, 15.0, 21.0]:
		var hz: Dictionary = ew.call("resolve_at", t - 24.0 + h)
		if float(hz.get("severity", 0.0)) > float(worst.get("severity", 0.0)):
			worst = hz
	return worst


## Extra plot points from the host (the kernel's own events).
func _host_points(_day: int) -> void:
	pass


# -- The day -------------------------------------------------------------------------

func _tank(iid: String) -> Dictionary:
	var it := model.get_item(iid)
	if it.is_empty():
		return {}
	var sp: Dictionary = it.get("specs", {})
	var cap := float(sp.get("capacity_qty", 0.0))
	return {"cap": cap, "qty": clampf(float(sp.get("level", 0.0)), 0.0, 1.0) * cap,
		"kind": ResourceKinds.normalize_kind(str(sp.get("resource_kind", ""))), "specs": sp}


func metrics() -> Dictionary:
	return _last_metrics.duplicate()


func day(d: int, t: float) -> void:
	var people := _people()
	var kc := _kcal_made()
	var grown := maxf(kc - _kcal_last, 0.0) if _kcal_last >= 0.0 else 0.0
	_kcal_last = kc
	_food_hist.append(_food_day_pct(grown, float(people) * CampProvisioning.kcal_per_person_day()))
	if _food_hist.size() > 30:
		_food_hist.pop_front()
	var food_pct := 0.0
	for r in _food_hist:
		food_pct += float(r)
	food_pct /= maxf(float(_food_hist.size()), 1.0)
	_acoff_hist.append(_ac_off_today())
	if _acoff_hist.size() > 30:
		_acoff_hist.pop_front()
	var off_sum := 0.0
	for o in _acoff_hist:
		off_sum += float(o)
	var m := {
		"food_from_site_pct": food_pct,
		"truck_water_m3": _truck_m3,
		"housed_pct": minf(100.0 * float(agenda.housed_beds()) / maxf(float(people), 1.0), 100.0),
		"power_ok_pct": 100.0 * (1.0 - off_sum / maxf(24.0 * float(_acoff_hist.size()), 1.0)),
		"people": float(people),
		"cash_usd": agenda.ledger.cash,
	}
	_last_metrics = m
	var bh := {}
	if _modelled_build():
		var building: Array = []
		for p: Dictionary in agenda.projects:
			if str(p["state"]) == "building":
				building.append(p)
		var pool := float(people) * RATE_BUILD_H_PER_PERSON_DAY
		for p: Dictionary in building:
			bh[str(p["id"])] = minf(pool / float(building.size()), float(p["crew_max"]) * 8.0)
	_world_points(d, t, people)
	var out := agenda.step(d, {"people": people, "metrics": m, "build_hours": bh,
		"build_h_day": float(people) * RATE_BUILD_H_PER_PERSON_DAY})
	for pid in (out["start"] as Array):
		_start_build(str(pid), t)
	for p: Dictionary in agenda.projects:
		if str(p["state"]) != "building":
			continue
		var h := _build_progress(str(p["id"]))
		if h >= 0.0 and agenda.set_progress(str(p["id"]), h, d):
			(out["done"] as Array).append(str(p["id"]))
	for pid in (out["done"] as Array):
		commission(str(pid), t)
	for dv: Dictionary in (out["deliveries"] as Array):
		_deliver(dv, d, t)
	for k in (out["joins"] as Array):
		_grow(int(k))
	_restock(d, people)
	_dump_full_bins(d)
	if d > 0 and d % 30 == 0:
		agenda.chronicle.add(d, "event", "Month %d: %d people, %d %% of the food grown here, %d of %d projects built, $%s in the fund." % [
			d / 30, people, roundi(float(m["food_from_site_pct"])), agenda.count("done"),
			agenda.projects.size(), UiText.thousands(roundi(agenda.ledger.cash))], 2)


func commission(pid: String, t: float) -> void:
	var p := agenda.project(pid)
	var power := false
	for gid in (p.get("nodes", []) as Array):
		var it := model.get_item(str(gid))
		if str(it.get("type", "")) in ["panel", "battery", "controller", "compound"]:
			power = true
		_unpack_node(str(gid))
		# A crop is planted the day its bed is finished, not at the arrival.
		var sp: Dictionary = model.get_item(str(gid)).get("specs", {})
		if sp.has("planted_abs_h") or sp.has("vine_yield_kg"):
			sp["planted_abs_h"] = t
	if power:
		_after_power()
	var board := _board()
	if board != null and _chore_of.has(pid):
		board.remove_chore(str(_chore_of[pid]))
	_chore_of.erase(pid)
	_chore_base.erase(pid)


func _deliver(dv: Dictionary, d: int, t: float) -> void:
	var flow := _flow()
	var target := str(dv.get("target", ""))
	var tk := _tank(target)
	if tk.is_empty() or flow == null:
		return
	var qty := float(dv["qty"])
	match str(dv["key"]):
		"water_truck_m3":
			flow.call("add_external_flow", target, str(tk["kind"]), qty * 1000.0)
			agenda.chronicle.add(d, "shortage", "A %d m³ water truck came (the cistern was nearly dry)." % roundi(qty), 2, "water_truck")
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


func _restock(d: int, people: int) -> void:
	if not supplies_id.is_empty():
		var s := _tank(supplies_id)
		if not s.is_empty() and float(s["qty"]) < SUPPLY_LOW_SHARE * float(s["cap"]):
			var qty := float(s["cap"]) - float(s["qty"])
			if agenda.restock(d, "supplies_kg", qty, supplies_id, "Food staples (%d kg)" % roundi(qty)) >= 0:
				agenda.chronicle.add(d, "shortage", "Food stores low: %d kg of staples ordered." % roundi(qty), 1, "supplies")
	if not water_id.is_empty():
		var w := _tank(water_id)
		var need_l := float(people) * WATER_L_PERSON_DAY * WATER_DAYS_LOW
		if not w.is_empty() and float(w["qty"]) < need_l:
			if agenda.restock(d, "water_truck_m3", WATER_LOAD_M3, water_id, "Water truck (%d m³)" % roundi(WATER_LOAD_M3)) >= 0:
				_truck_m3 += WATER_LOAD_M3


func _dump_full_bins(d: int) -> void:
	var flow := _flow()
	if flow == null:
		return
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
	agenda.ledger.add(d, -float(pr["usd"]), "restock", "Dump run")
	agenda.chronicle.add(d, "shortage", "A dump run took the full %s to the transfer station." % ", ".join(names), 1, "dump")


## The newest departures' reasons, in words: " (thirst, heat)" or "".
func _why_left(n: int) -> String:
	var b := _bridge()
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
	for x in tail:
		var r := str((x as Dictionary).get("reason", "")).strip_edges()
		if r != "":
			seen[r] = true
	return "" if seen.is_empty() else " (%s)" % ", ".join(seen.keys())


func _world_points(d: int, t: float, people: int) -> void:
	var ch := agenda.chronicle
	_host_points(d)
	var dep := _departures()
	if dep > _departures_seen:
		var n := dep - _departures_seen
		ch.add(d, "people", "%d %s left%s (%d remain)." % [n, "person" if n == 1 else "people", _why_left(n), people], 3)
	_departures_seen = maxi(dep, _departures_seen)
	var worst := _hazard_worst(t)
	if float(worst.get("severity", 0.0)) >= STORM_SEVERITY:
		ch.add(d, "storm", "%s (%d %%)." % [str(worst.get("label", "Bad weather")),
			roundi(100.0 * float(worst["severity"]))], 2, "hz_" + str(worst.get("id", "")))


# -- Reports and saving ----------------------------------------------------------------

func finish() -> Dictionary:
	var d := agenda.to_dict()
	d["opening_usd"] = opening_usd
	d["opening_priced_usd"] = opening_priced
	d["truck_water_m3"] = _truck_m3
	d["dump_runs"] = _dump_runs
	return d


func money_lines() -> Array:
	var money := agenda.money_lines()
	money.insert(0, "What they arrived with: about $%s (presets priced $%s of it)." % [
		UiText.thousands(roundi(opening_usd)), UiText.thousands(roundi(opening_priced))])
	return money


func chronicle_markdown() -> String:
	return agenda.chronicle.markdown("%s: the first year" % title, agenda.goal_lines(), money_lines())


func to_state() -> Dictionary:
	return {"v": STATE_VERSION, "title": title, "hab": hab_id, "supplies": supplies_id, "water": water_id,
		"opening_usd": opening_usd, "opening_priced": opening_priced,
		"food_hist": _food_hist.duplicate(true), "acoff_hist": _acoff_hist.duplicate(),
		"kcal_last": _kcal_last, "departures_seen": _departures_seen, "truck_m3": _truck_m3,
		"chore_of": _chore_of.duplicate(), "chore_base": _chore_base.duplicate(), "dump": _dump.duplicate(true), "dump_runs": _dump_runs,
		"agenda": agenda.to_state()}


func from_state(s: Dictionary) -> void:
	title = str(s.get("title", title))
	hab_id = str(s.get("hab", ""))
	supplies_id = str(s.get("supplies", ""))
	water_id = str(s.get("water", ""))
	opening_usd = float(s.get("opening_usd", 0.0))
	opening_priced = float(s.get("opening_priced", 0.0))
	_food_hist = []
	for r in (s.get("food_hist", []) if s.get("food_hist") is Array else []):
		if r is Array:   # older saves: [grown kcal, need kcal]
			var ra: Array = r
			_food_hist.append(100.0 * clampf(float(ra[0]) / float(ra[1]), 0.0, 1.0) if ra.size() >= 2 and float(ra[1]) > 1.0 else 0.0)
		else:
			_food_hist.append(float(r))
	_acoff_hist = (s.get("acoff_hist", []) as Array).duplicate() if s.get("acoff_hist") is Array else []
	_kcal_last = float(s.get("kcal_last", -1.0))
	_departures_seen = int(s.get("departures_seen", 0))
	_truck_m3 = float(s.get("truck_m3", 0.0))
	_chore_of = (s.get("chore_of", {}) as Dictionary).duplicate() if s.get("chore_of") is Dictionary else {}
	_chore_base = (s.get("chore_base", {}) as Dictionary).duplicate() if s.get("chore_base") is Dictionary else {}
	_dump = (s.get("dump", []) as Array).duplicate(true) if s.get("dump") is Array else []
	_dump_runs = int(s.get("dump_runs", 0))
	agenda.from_state(s.get("agenda", {}) if s.get("agenda") is Dictionary else {})
