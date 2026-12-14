class_name VillageAgenda
extends RefCounted

## The village's agenda: goals turn into projects, projects are ordered,
## arrive, are built and start working (F-056 Year One). Pure: the kernel or
## the game feeds it the day's metrics and the building hours worked, and acts
## on what `step` returns.
##
## A project = {id, label, kind: "build" | "house", metric (the goal metric it
## helps), nodes [graph item ids it brings to life], hours (person-hours),
## crew_min, crew_max, usd, lead_days, price_source, beds (houses), after [ids],
## auto (the council may pick it on its own once the goals are on track)}.
## States: proposed -> ordered -> delivered -> building -> done.
##
## The council meets every COUNCIL_EVERY_D days. It ranks the goals by
## VillageCharter.urgency and orders, for each goal in that order, the first
## project in the list that helps it, whose `after` projects are done, and that
## it can pay for without going under its reserve. With spare crews and every
## goal on track it orders `auto` projects, so the camp keeps developing.

const COUNCIL_EVERY_D := 7
## Projects in the pipeline (ordered, delivered, building) per crew.
const PIPELINE_PER_CREW := 2
## A job under this many person-hours is a day's odd job: it takes no crew slot.
const SMALL_JOB_H := 24.0
## The council keeps about this many days of work on order (people's building
## hours a day x this), so a big build never starves the small ones.
const PIPELINE_DAYS := 21.0

var charter: Dictionary = {}
var projects: Array = []
var ledger := VillageLedger.new()
var chronicle := VillageChronicle.new()
var history := {}            # metric -> [[day, value], ...]
var goal_state := {}         # goal id -> last evaluate() result
var restocks: Array = []     # [{key, qty, arrive_day, label, target}]
var _by_id := {}
var _last_day := -1
var _started := false


func setup(p_charter: Dictionary, p_projects: Array, start_month: int = 1) -> void:
	charter = VillageCharter.resolve(p_charter)
	projects = []
	_by_id.clear()
	for p in p_projects:
		var r := resolve_project(p as Dictionary)
		if r.is_empty() or _by_id.has(str(r["id"])):
			continue
		_by_id[str(r["id"])] = projects.size()
		projects.append(r)
	chronicle.start_month = clampi(start_month, 1, 12)


static func resolve_project(p: Dictionary) -> Dictionary:
	var id := str(p.get("id", ""))
	if id.is_empty():
		return {}
	var price := VillagePrices.price_of(p, float(p.get("preset_cost", 0.0)))
	var cmin := clampi(int(p.get("crew_min", 1)), 1, 20)
	return {
		"id": id, "label": str(p.get("label", id)),
		"kind": "house" if str(p.get("kind", "build")) == "house" else "build",
		"metric": str(p.get("metric", "")),
		"nodes": (p.get("nodes", []) as Array).duplicate() if p.get("nodes", []) is Array else [],
		"hours": maxf(float(p.get("hours", 8.0)), 0.5),
		"crew_min": cmin, "crew_max": clampi(int(p.get("crew_max", cmin)), cmin, 20),
		"usd": float(price["usd"]), "lead_days": int(price["lead_days"]),
		"price_source": str(price["source"]), "price_note": str(price["note"]),
		"beds": clampi(int(p.get("beds", 0)), 0, 20),
		"after": (p.get("after", []) as Array).duplicate() if p.get("after", []) is Array else [],
		"auto": bool(p.get("auto", true)),
		"props": (p.get("props", []) as Array).duplicate() if p.get("props", []) is Array else [],
		"state": "proposed", "ordered_day": -1, "arrive_day": -1, "started_day": -1,
		"done_day": -1, "progress_h": 0.0,
	}


func project(id: String) -> Dictionary:
	return projects[int(_by_id[id])] if _by_id.has(id) else {}


func count(state: String) -> int:
	var n := 0
	for p: Dictionary in projects:
		if str(p["state"]) == state:
			n += 1
	return n


func housed_beds() -> int:
	var n := 0
	for p: Dictionary in projects:
		if str(p["kind"]) == "house" and str(p["state"]) == "done":
			n += int(p["beds"])
	return n


## The reserve the council keeps: `reserve_months` of fixed costs and a
## typical month's restock.
func reserve_usd(people: int) -> float:
	var b: Dictionary = charter["budget"]
	var monthly := float(b["fixed_usd_month"]) + float(people) * 1.5 * 30.0 \
		* float(VillagePrices.row("supplies_kg").get("usd", 4.0)) * 0.5
	return float(b["reserve_months"]) * monthly


## The camp's opening purchases: everything already standing on day 0.
func pay_opening(usd: float, label: String) -> void:
	ledger.add(0, -usd, "purchase", label)


## One sim-day. ctx = {metrics: {metric: value}, people: int, build_hours:
## {project id: person-hours worked today} (rates mode; agents report
## progress through `set_progress`)}. -> {start: [ids], done: [ids],
## deliveries: [{key, qty, target, label}], joins: [k], ordered: [ids]}.
func step(day: int, ctx: Dictionary) -> Dictionary:
	var out := {"start": [], "done": [], "deliveries": [], "joins": [], "ordered": []}
	if day <= _last_day:
		return out
	_last_day = day
	var people := int(ctx.get("people", 0))
	var b: Dictionary = charter["budget"]
	if not _started:
		_started = true
		ledger.add(day, float(b["start_usd"]), "start", "The members' starting fund")
		chronicle.add(day, "arrival", "The convoy arrived with %d people and $%s in the fund." % [people,
			UiText.thousands(roundi(float(b["start_usd"])))], 3)
	# Monthly dues and running costs.
	if day % 30 == 0:
		var dues := float(b["dues_usd_person_month"]) * float(people)
		ledger.add(day, dues, "dues", "Member dues (%d people)" % people)
		ledger.add(day, -float(b["fixed_usd_month"]), "running", "Internet, insurance, phones")
	# The charter's own events.
	for e: Dictionary in (charter["events"] as Array):
		if int(e["day"]) != day:
			continue
		match str(e["kind"]):
			"grant", "income":
				ledger.add(day, float(e["usd"]), str(e["kind"]), str(e["label"]))
				chronicle.add(day, "money", "%s: +$%s." % [str(e["label"]), UiText.thousands(roundi(float(e["usd"])))], 3)
			"expense":
				ledger.add(day, -float(e["usd"]), "expense", str(e["label"]))
				chronicle.add(day, "money", "%s: −$%s." % [str(e["label"]), UiText.thousands(roundi(float(e["usd"])))], 2)
			"join":
				(out["joins"] as Array).append(int(e["k"]))
				chronicle.add(day, "people", "%s: %d people joined." % [str(e["label"]), int(e["k"])], 3)
			_:
				chronicle.add(day, "event", str(e["label"]), 2)
	# Restocks arriving.
	var keep: Array = []
	for r: Dictionary in restocks:
		if int(r["arrive_day"]) <= day:
			(out["deliveries"] as Array).append(r)
		else:
			keep.append(r)
	restocks = keep
	# Projects arriving and progressing.
	for p: Dictionary in projects:
		if str(p["state"]) == "ordered" and int(p["arrive_day"]) <= day:
			p["state"] = "delivered"
			chronicle.add(day, "delivery", "%s arrived." % _short(p), 1, "delivery")
		elif str(p["state"]) == "building":
			var h := float((ctx.get("build_hours", {}) as Dictionary).get(str(p["id"]), 0.0))
			if h > 0.0:
				p["progress_h"] = minf(float(p["progress_h"]) + h, float(p["hours"]))
			if float(p["progress_h"]) >= float(p["hours"]) - 1e-6:
				_finish(p, day)
				(out["done"] as Array).append(str(p["id"]))
	# Start delivered projects while there are free crews.
	var crews := int(charter["crews"])
	for p: Dictionary in projects:
		if str(p["state"]) != "delivered":
			continue
		if float(p["hours"]) >= SMALL_JOB_H and _building_big() >= crews:
			continue
		p["state"] = "building"
		p["started_day"] = day
		(out["start"] as Array).append(str(p["id"]))
		chronicle.add(day, "build", "Work began on %s (%d person-hours)." % [_short(p), roundi(float(p["hours"]))],
			1, "start")
	# Goals.
	var metrics: Dictionary = ctx.get("metrics", {})
	for metric in metrics:
		if not history.has(metric):
			history[metric] = []
		(history[metric] as Array).append([day, float(metrics[metric])])
	for g: Dictionary in (charter["goals"] as Array):
		var ev := VillageCharter.evaluate(g, history.get(str(g["metric"]), []), day)
		var was: Dictionary = goal_state.get(str(g["id"]), {})
		var st := str(ev["state"])
		if st != str(was.get("state", "")):
			if day == 0:
				pass
			elif st == "met" and str(g["mode"]) == "by":
				chronicle.add(day, "goal", "Goal reached: %s (%s)." % [str(g["label"]), VillageCharter.fmt(str(g["metric"]), float(ev["value"]))], 3)
			elif st == "failed":
				chronicle.add(day, "goal", "Goal broken: %s (%s)." % [str(g["label"]), VillageCharter.fmt(str(g["metric"]), float(ev["value"]))], 3)
			elif st == "missed":
				chronicle.add(day, "goal", "Goal missed: %s, %s." % [str(g["label"]), str(ev["words"])], 3)
			elif st == "slipped":
				chronicle.add(day, "goal", "Goal slipped: %s, %s." % [str(g["label"]), str(ev["words"])], 3)
		goal_state[str(g["id"])] = ev
	# The council.
	if day % COUNCIL_EVERY_D == 0:
		out["ordered"] = _council(day, people, float(ctx.get("build_h_day", float(people) * 2.5)))
	if ledger.cash < 0.0:
		chronicle.add(day, "money", "The fund went below zero ($%s)." % UiText.thousands(roundi(ledger.cash)), 3, "negative")
	return out


## Agents mode: the board's progress for a building project.
func set_progress(id: String, hours: float, day: int) -> bool:
	var p := project(id)
	if p.is_empty() or str(p["state"]) != "building":
		return false
	p["progress_h"] = clampf(hours, 0.0, float(p["hours"]))
	if float(p["progress_h"]) >= float(p["hours"]) - 1e-6:
		_finish(p, day)
		return true
	return false


## Buy `qty` of a restock key (supplies_kg, water_truck_m3). Refused while one
## of the same key is on its way. -> the delivery's arrive day, or -1.
func restock(day: int, key: String, qty: float, target: String, label: String) -> int:
	for r: Dictionary in restocks:
		if str(r["key"]) == key:
			return -1
	var pr := VillagePrices.restock(key, qty)
	ledger.add(day, -float(pr["usd"]), "restock", label)
	var arrive := day + int(pr["lead_days"])
	restocks.append({"key": key, "qty": qty, "arrive_day": arrive, "target": target, "label": label})
	return arrive


func _building_big() -> int:
	var n := 0
	for p: Dictionary in projects:
		if str(p["state"]) == "building" and float(p["hours"]) >= SMALL_JOB_H:
			n += 1
	return n


## Person-hours still to do on everything ordered, delivered or building.
## goals_only: only projects that serve a goal (the camp's own odd jobs never
## hold a goal's work back).
func _pipeline_h(goals_only: bool = false) -> float:
	var h := 0.0
	for p: Dictionary in projects:
		if goals_only and str(p["metric"]) == "":
			continue
		if str(p["state"]) in ["ordered", "delivered", "building"]:
			h += float(p["hours"]) - float(p["progress_h"])
	return h


func _finish(p: Dictionary, day: int) -> void:
	p["state"] = "done"
	p["done_day"] = day
	var w := 3 if str(p["kind"]) == "house" or float(p["hours"]) >= 300.0 else 2
	var nd := maxi(day - int(p["started_day"]), 1)
	chronicle.add(day, "build", "Finished %s after %s of work." % [_short(p), UiText.count(nd, "day")], w)


func _short(p: Dictionary) -> String:
	return str(p["label"])


func _after_done(p: Dictionary) -> bool:
	for a in (p["after"] as Array):
		var q := project(str(a))
		if q.is_empty() or str(q["state"]) != "done":
			return false
	return true


func _council(day: int, people: int, build_h_day: float) -> Array:
	var ordered: Array = []
	var cap_h := maxf(build_h_day, 1.0) * PIPELINE_DAYS
	var reserve := reserve_usd(people)
	var spendable := ledger.cash - reserve
	var ranked: Array = []
	for g: Dictionary in (charter["goals"] as Array):
		var ev: Dictionary = goal_state.get(str(g["id"]), {})
		var u := VillageCharter.urgency(g, ev, day)
		if u > 0.0:
			ranked.append([u, g])
	ranked.sort_custom(func(a: Array, bb: Array) -> bool: return float(a[0]) > float(bb[0]))
	var why := {}
	var short_for := {}   # goal id -> the project the fund is too low for
	var saving_for := {}
	var acted := false   # a more urgent goal had something to order
	for pair in ranked:
		var g: Dictionary = pair[1]
		var cands: Array = []
		for p: Dictionary in projects:
			if str(p["state"]) == "proposed" and str(p["metric"]) == str(g["metric"]) and _after_done(p):
				cands.append(p)
		if cands.is_empty():
			continue
		var first: Dictionary = cands[0]
		var queued := _pipeline_h(true)
		var busy := queued > 0.0 and queued + float(first["hours"]) > cap_h
		if not busy and float(first["usd"]) <= spendable:
			acted = true
			_order(first, day, "for the goal \"%s\"" % str(g["label"]))
			spendable -= float(first["usd"])
			ordered.append(str(first["id"]))
			continue
		if busy:
			why[str(g["id"])] = "busy"
			# The next project of the most urgent goal that has one does not
			# fit yet: the council orders nothing big and lets the queue run
			# down, or a project bigger than the queue (a 1000-hour greenhouse)
			# is skipped for smaller work at every meeting and never built.
			if not acted:
				saving_for = first
		else:
			acted = true
			why[str(g["id"])] = "short of money"
			short_for[str(g["id"])] = first
		# Meanwhile one smaller project for the same goal that fits: a job
		# that takes no crew slot while saving crew time, an affordable one
		# while saving money.
		for k in range(1, cands.size()):
			var q: Dictionary = cands[k]
			if float(q["usd"]) > spendable:
				continue
			if busy and float(q["hours"]) >= SMALL_JOB_H:
				continue
			if not busy and queued > 0.0 and queued + float(q["hours"]) > cap_h:
				continue
			_order(q, day, "for the goal \"%s\" while waiting for %s" % [str(g["label"]), _short(first)])
			spendable -= float(q["usd"])
			ordered.append(str(q["id"]))
			break
		if not saving_for.is_empty():
			break
	if not saving_for.is_empty():
		chronicle.add(day, "event", "The council is keeping crew time free for %s." % _short(saving_for), 1,
			"saving_" + str(saving_for["id"]))
		return ordered
	# Every goal on track and crews to spare: keep developing, but not with
	# money a goal is saving up for.
	if ordered.is_empty() and short_for.is_empty() and _pipeline_h() < 0.5 * cap_h:
		for p: Dictionary in projects:
			if str(p["state"]) == "proposed" and bool(p["auto"]) and _after_done(p) \
					and float(p["usd"]) <= spendable and str(p["metric"]) == "":
				_order(p, day, "to keep the camp growing")
				ordered.append(str(p["id"]))
				break
	for gid in short_for:
		var p: Dictionary = short_for[gid]
		chronicle.add(day, "money", "The council is saving for %s for \"%s\": %s." % [_short(p),
			_goal_label(str(gid)), saving_words(float(p["usd"]), reserve)], 2, "short_" + str(gid))
	return ordered


## How far the fund is from paying `usd` and keeping `reserve`, and how long
## that takes at the last three whole months' savings.
func saving_words(usd: float, reserve: float) -> String:
	var need := usd + reserve
	var gap := need - ledger.cash
	var s := "$%s needed with the reserve, $%s in the fund" % [UiText.thousands(roundi(need)),
		UiText.thousands(roundi(ledger.cash))]
	if gap <= 0.0:
		return s
	var net := monthly_savings()
	if net <= 1.0:
		return s + ", and the fund is not growing"
	return s + ", about %s at the last months' savings" % UiText.count(ceili(gap / net), "month")


## The fund's mean change a month over the last three whole months (0 with
## fewer than one whole month).
func monthly_savings() -> float:
	var ms := ledger.months()
	var whole: Array = ms.slice(1, ms.size() - 1)   # not the opening month or the running one
	if whole.is_empty():
		return 0.0
	var take: Array = whole.slice(maxi(whole.size() - 3, 0))
	var tot := 0.0
	for m: Dictionary in take:
		tot += float(m["in"]) - float(m["out"])
	return tot / float(take.size())


func _order(p: Dictionary, day: int, reason: String) -> void:
	p["state"] = "ordered"
	p["ordered_day"] = day
	p["arrive_day"] = day + int(p["lead_days"])
	ledger.add(day, -float(p["usd"]), "purchase", str(p["label"]))
	chronicle.add(day, "order", "The council ordered %s ($%s, arriving in %d days) %s." % [_short(p),
		UiText.thousands(roundi(float(p["usd"]))), int(p["lead_days"]), reason], 2)


func _goal_label(gid: String) -> String:
	for g: Dictionary in (charter["goals"] as Array):
		if str(g["id"]) == gid:
			return str(g["label"])
	return gid


## Lines for the chronicle's head.
func goal_lines() -> Array:
	var out: Array = []
	for g: Dictionary in (charter["goals"] as Array):
		var ev: Dictionary = goal_state.get(str(g["id"]), {})
		out.append("%s: %s" % [str(g["label"]), str(ev.get("words", "not measured"))])
	return out


func money_lines() -> Array:
	var bk := ledger.by_kind()
	var out: Array = ["Fund at the start $%s, at the end $%s (lowest $%s on day %d)." % [
		UiText.thousands(roundi(float(bk.get("start", 0.0)))), UiText.thousands(roundi(ledger.cash)),
		UiText.thousands(roundi(ledger.min_cash if is_finite(ledger.min_cash) else ledger.cash)), ledger.min_cash_day]]
	for k in ["dues", "grant", "income", "purchase", "restock", "running", "expense"]:
		if bk.has(k):
			out.append("%s: %s$%s" % [k.capitalize(), "+" if float(bk[k]) >= 0.0 else "−",
				UiText.thousands(roundi(absf(float(bk[k]))))])
	return out


func to_dict() -> Dictionary:
	var ps: Array = []
	for p: Dictionary in projects:
		ps.append({"id": p["id"], "label": p["label"], "state": p["state"], "usd": p["usd"],
			"price_source": p["price_source"], "hours": p["hours"], "progress_h": p["progress_h"],
			"ordered_day": p["ordered_day"], "started_day": p["started_day"], "done_day": p["done_day"]})
	var gs: Array = []
	for g: Dictionary in (charter["goals"] as Array):
		var ev: Dictionary = goal_state.get(str(g["id"]), {})
		gs.append({"id": g["id"], "label": g["label"], "metric": g["metric"], "target": g["target"],
			"by_day": g["by_day"], "state": ev.get("state", ""),
			"value": float(ev["value"]) if ev.get("value") is float and is_finite(float(ev["value"])) else null,
			"words": ev.get("words", "")})
	return {"goals": gs, "projects": ps, "money": ledger.to_dict(), "chronicle": chronicle.bullets()}


# -- The player's say -------------------------------------------------------------

## Order a proposed project now, whatever the council would do. -> "" or why not.
func order_now(id: String, day: int) -> String:
	var p := project(id)
	if p.is_empty():
		return "no such project"
	if str(p["state"]) != "proposed" and str(p["state"]) != "held":
		return "already %s" % str(p["state"])
	if not _after_done(p):
		return "it waits for %s" % ", ".join(_waiting_on(p))
	if float(p["usd"]) > ledger.cash:
		return "the fund has $%s, it costs $%s" % [UiText.thousands(roundi(ledger.cash)), UiText.thousands(roundi(float(p["usd"])))]
	_order(p, day, "because the members asked for it")
	return ""


## Keep the council from ordering a project (held) or let it again.
func set_held(id: String, held: bool) -> bool:
	var p := project(id)
	if p.is_empty():
		return false
	if held and str(p["state"]) == "proposed":
		p["state"] = "held"
		return true
	if not held and str(p["state"]) == "held":
		p["state"] = "proposed"
		return true
	return false


## Move a not-yet-ordered project up or down the list (the council takes the
## first one that helps a goal, so the list order is the members' priority).
func move(id: String, dir: int) -> bool:
	if not _by_id.has(id):
		return false
	var i := int(_by_id[id])
	var j := i + (1 if dir > 0 else -1)
	while j >= 0 and j < projects.size() and not (str((projects[j] as Dictionary)["state"]) in ["proposed", "held"]):
		j += 1 if dir > 0 else -1
	if j < 0 or j >= projects.size():
		return false
	var a: Dictionary = projects[i]
	projects[i] = projects[j]
	projects[j] = a
	_reindex()
	return true


## The members change the charter: goals, budget, events. History stays.
func set_charter(c: Dictionary) -> void:
	charter = VillageCharter.resolve(c)
	var keep := {}
	for g: Dictionary in (charter["goals"] as Array):
		if goal_state.has(str(g["id"])):
			keep[str(g["id"])] = goal_state[str(g["id"])]
	goal_state = keep


func waiting_on(id: String) -> Array:
	var p := project(id)
	return [] if p.is_empty() else _waiting_on(p)


func _waiting_on(p: Dictionary) -> Array:
	var out: Array = []
	for a in (p["after"] as Array):
		var q := project(str(a))
		if q.is_empty() or str(q["state"]) != "done":
			out.append(str(q.get("label", a)))
	return out


func _reindex() -> void:
	_by_id.clear()
	for i in projects.size():
		_by_id[str((projects[i] as Dictionary)["id"])] = i


func last_day() -> int:
	return _last_day


func to_state() -> Dictionary:
	return {"charter": charter.duplicate(true), "projects": projects.duplicate(true),
		"ledger": ledger.to_state(), "chronicle": chronicle.to_state(), "history": history.duplicate(true),
		"goal_state": _no_nan(goal_state), "restocks": restocks.duplicate(true),
		"last_day": _last_day, "started": _started}


func from_state(d: Dictionary) -> void:
	charter = VillageCharter.resolve(d.get("charter", {}) if d.get("charter") is Dictionary else {})
	projects = []
	for p in (d.get("projects", []) as Array):
		if p is Dictionary:
			var q: Dictionary = (p as Dictionary).duplicate(true)
			for k in ["ordered_day", "arrive_day", "started_day", "done_day", "crew_min", "crew_max", "beds", "lead_days"]:
				q[k] = int(q.get(k, -1))
			projects.append(q)
	_reindex()
	ledger.from_state(d.get("ledger", []) if d.get("ledger") is Array else [])
	chronicle.from_state(d.get("chronicle", {}) if d.get("chronicle") is Dictionary else {})
	history = (d.get("history", {}) as Dictionary).duplicate(true) if d.get("history") is Dictionary else {}
	goal_state = (d.get("goal_state", {}) as Dictionary).duplicate(true) if d.get("goal_state") is Dictionary else {}
	# JSON keeps no NAN: a number it wrote as null is NAN again.
	for gid in goal_state:
		var ev: Variant = goal_state[gid]
		if ev is Dictionary:
			for k in (ev as Dictionary).keys():
				if (ev as Dictionary)[k] == null:
					(ev as Dictionary)[k] = NAN
	restocks = (d.get("restocks", []) as Array).duplicate(true) if d.get("restocks") is Array else []
	for r: Dictionary in restocks:
		r["arrive_day"] = int(r.get("arrive_day", 0))
	_last_day = int(d.get("last_day", -1))
	_started = bool(d.get("started", false))


static func _no_nan(d: Dictionary) -> Dictionary:
	var out := {}
	for k in d:
		var v: Variant = d[k]
		if v is Dictionary:
			out[k] = _no_nan(v)
		elif v is float and not is_finite(float(v)):
			out[k] = null
		else:
			out[k] = v
	return out
