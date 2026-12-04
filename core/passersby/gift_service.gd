class_name GiftService
extends RefCounted

## The gift station in play (F-041 P13): who staffs it, when it is open, what
## its gifts cost, and who walks in and stays. Owned by the population bridge
## (`gift_service()`); duck-typed on the bridge so a selftest can build it.
##
## Two entry points, both on the people tick:
##   tick()   after the camps: finds each gift space's station node, mints the
##            crew chore "Hand out tea" on the nearest camp's board, reads
##            staffing and stocks, decides open_now.
##   frame()  after the view got the passers-by stream: records the open
##            interval FORWARD on the station's prop (gift_open), hands the
##            record + the JoinLog to the stream (so who stops is a pure read
##            of it), stamps the station node's draw (water, food, kettle
##            watts) from the stops of the last BILL_WINDOW_H, and judges
##            every walker whose dwell just ended for recruitment.
##
## What is NEVER done here: a walker is not simulated, not given a need,
## never billed to the camp habitat. A joiner becomes crew through the
## bridge's gift_join (a +1 headcount and a spawn spot, both tiers).

const CHORE_LABEL := "Hand out tea"
## Person-hours of one cycle: the window times two servers, with room for
## productivity above 1 (a cycle is not worked out before the window ends).
## When it is, _staff re-arms it while the window is on.
const CHORE_HOURS := 30.0
const CHORE_PRIORITY := 40
## The trailing window the station's draw is averaged over (hours of sim time).
const BILL_WINDOW_H := 0.1
const PERSIST_EVERY_H := 0.02
const MAX_STEP_H := 1.0

var joins := JoinLog.new()
var join_base := RecruitRule.JOIN_BASE
var p_stop := GiftLoopModel.P_STOP_BASE
var soup_share := GiftLoopModel.SOUP_SHARE
var servers := 1.0

## Test seams (never set in play): -1 = off.
var staffed_override := -1
var beds_override := -1
var peakers_override := -1
## Merged over the recruitment context (e.g. {"morale": 0.9}).
var ctx_override: Dictionary = {}

var stations: Dictionary = {}     # station node id -> state dict
var totals := {"tea": 0, "soup": 0, "water_l": 0.0, "food_kg": 0.0, "kwh": 0.0,
	"judged": 0, "joined": 0, "refused": 0}
var last_verdict: Dictionary = {}
var _loaded := false
var _path := ""
var _judged: Dictionary = {}
var _last_judge_h := NAN


func _ensure_loaded(main: Node) -> void:
	if _loaded:
		return
	_loaded = true
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader != null and loader.get("_lat") != null:
		_path = WorldPaths.site_file(JoinLog.KIND, float(loader.get("_lat")), float(loader.get("_lon")))
	elif main != null and not str(main.scene_file_path).is_empty():
		_path = WorldPaths.scene_file(JoinLog.KIND, str(main.scene_file_path))
	if not _path.is_empty():
		joins.load_from(_path)


func joins_path() -> String:
	return _path


# --- the people tick --------------------------------------------------------

func tick(bridge: Object, model, flow, main: Node, registry: SpaceRegistry, abs_h: float) -> void:
	if registry == null or model == null or main == null:
		return
	_ensure_loaded(main)
	var seen := {}
	var hour := fposmod(abs_h, 24.0)
	for sp in registry.spaces_of_type("gift"):
		var gid := str((sp as Dictionary).get("graph_item_id", ""))
		if gid.is_empty():
			continue
		var item: Dictionary = model.get_item(gid)
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		if item.is_empty() or str(specs.get("role", "")) != "gift_station":
			continue
		var pos_v: Variant = registry.cached_position(str((sp as Dictionary).get("id", "")))
		if not (pos_v is Vector2):
			continue
		seen[gid] = true
		var st: Dictionary = stations.get(gid, {})
		if st.is_empty():
			st = {"gid": gid, "open": [], "until": NAN, "loaded": false, "persisted_h": -INF,
				"open_now": false, "staffed": 0, "camp": "", "count_h": NAN,
				"water_l": -1.0, "food_kg": -1.0, "note": ""}
			stations[gid] = st
		st["pos"] = pos_v
		st["prop_id"] = str(specs.get("bound_prop_id", (sp as Dictionary).get("target", {}).get("prop_id", "")))
		if not bool(st["loaded"]):
			st["loaded"] = true
			_load_record(main, st)
		var iid := str(bridge.call("nearest_crew_habitat", pos_v))
		st["camp"] = iid
		var staffed := _staff(bridge, iid, gid, st, abs_h)
		if staffed_override >= 0:
			staffed = staffed_override
		st["staffed"] = staffed
		var water: float = flow.stock_at_input(gid, 0, abs_h) if flow != null else -1.0
		var food: float = flow.stock_at_input(gid, 1, abs_h) if flow != null else -1.0
		st["water_l"] = water
		st["food_kg"] = food
		var note := ""
		if water < 0.0:
			note = "no water store wired"
		st["note"] = note
		# An unwired water port is an unlimited tap; a wired one is a stock.
		var soc := _soc_frac(main)
		var is_open := GiftStation.should_open(staffed, water if water >= 0.0 else 1.0e9, soc, hour)
		st["open_now"] = is_open
	for gid in stations.keys():
		if not seen.has(gid):
			stations.erase(gid)


## The camp's board gets the standing chore; returns how many are on it.
func _staff(bridge: Object, iid: String, gid: String, st: Dictionary, abs_h: float = NAN) -> int:
	if iid.is_empty():
		return 0
	var board: NpcChoreBoard = bridge.call("chore_board_for", iid)
	if board == null:
		if bool(bridge.call("needs_pin_to_work", iid)):
			bridge.call("pin_for_work", iid, "gift:" + gid, true)
		return 0
	var key := "gift|%s" % gid
	var chore := board.find_by_key(key)
	if chore.is_empty():
		var opts := {
			"repeat": "daily", "priority": CHORE_PRIORITY,
			"exposure": NpcWeatherGate.EXPOSURE_SHELTERED,
			"min_workers": 1, "max_workers": 2, "catch_up": false,
			"window": {"start_h": GiftLoopModel.OPEN_FROM_H, "end_h": GiftLoopModel.OPEN_TO_H},
			"chore_key": key,
		}
		if not str(st.get("prop_id", "")).is_empty():
			opts["target"] = {"kind": "prop", "id": str(st["prop_id"])}
		board.add_chore(CHORE_LABEL, CHORE_HOURS, opts)
		chore = board.find_by_key(key)
	# Keep the stand OPEN across its window (the P12 model's 10:00-22:00): a
	# finished or not-yet-re-armed chore is re-armed while the window is on, so
	# the crew who are free go straight back to it (a daily chore alone shut it
	# for the rest of the day when its hours were worked, and on the next
	# morning waited on the board's own re-arm).
	if not chore.is_empty() and not is_nan(abs_h):
		var hr := fposmod(abs_h, 24.0)
		var done := int(chore.get("done_day", -1)) >= 0
		if float(chore.get("progress_h", 0.0)) >= float(chore.get("chore_hours", 0.0)):
			done = true
		if hr >= GiftLoopModel.OPEN_FROM_H and hr < GiftLoopModel.OPEN_TO_H and done:
			board.rearm(str(chore["id"]))
	if bool(bridge.call("needs_pin_to_work", iid)):
		bridge.call("pin_for_work", iid, "gift:" + gid, true)
	# Why nobody is on it, for the readout (a checks / the station's note).
	if not chore.is_empty() and not is_nan(abs_h):
		st["chore"] = {"progress_h": float(chore.get("progress_h", 0.0)), "done_day": int(chore.get("done_day", -1)),
			"workers": (chore.get("workers", []) as Array).size(),
			"assigned_to": str(chore.get("assigned_to", "")), "crew": (chore.get("assigned_crew", []) as Array).size(),
			"assign_at_h": float(chore.get("assign_at_h", -1.0)), "rota_day": int(chore.get("rota_day", -1)),
			"blocked": board.blocked_reason(chore, abs_h, fposmod(abs_h, 24.0))}
	return (chore.get("workers", []) as Array).size() if not chore.is_empty() else 0


func _soc_frac(main: Node) -> float:
	var sui := main.get_node_or_null("UILayer/SolarUI")
	if sui != null and sui.has_method("get_battery_percent"):
		return clampf(float(sui.call("get_battery_percent")) / 100.0, 0.0, 1.0)
	return -1.0


func _load_record(main: Node, st: Dictionary) -> void:
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var pid := str(st.get("prop_id", ""))
	if loader == null or pid.is_empty() or not loader.has_method("get_prop_record"):
		return
	var rec: Dictionary = loader.call("get_prop_record", pid)
	var open: Variant = rec.get(GiftStation.PROP_KEY, [])
	if open is Array:
		var out: Array = []
		for iv in (open as Array):
			if iv is Array and (iv as Array).size() >= 2:
				out.append([float((iv as Array)[0]), float((iv as Array)[1])])
		st["open"] = out
	if rec.has(GiftStation.PROP_UNTIL_KEY):
		st["until"] = float(rec[GiftStation.PROP_UNTIL_KEY])


# --- the stream tick --------------------------------------------------------

## `stream` may be null (passers-by off): nothing is recorded and the stamped
## draw falls to zero.
func frame(bridge: Object, model, main: Node, stream: PasserbyStream, abs_h: float) -> void:
	if main == null:
		return
	_ensure_loaded(main)
	var gids: Array = stations.keys()
	gids.sort()
	if gids.is_empty() or stream == null:
		if stream != null:
			stream.set_gift({})
			stream.set_joined(joins.joined_map())
		for gid in gids:
			_stamp(model, str(gid), 0.0, 0.0, 0.0)
		return
	# One station is read by the stream (the first by id); the others keep
	# their record but their gifts are not drawn.
	var first := true
	for gid in gids:
		var st: Dictionary = stations[gid]
		var rec := GiftStation.record_step({"open": st["open"], "until": st["until"]}, abs_h, bool(st["open_now"]))
		var changed: bool = (rec["open"] as Array).size() != (st["open"] as Array).size() \
			or float(rec["until"]) != float(st["until"])
		st["open"] = GiftStation.prune(rec["open"] as Array, abs_h)
		st["until"] = float(rec["until"])
		if changed and abs_h - float(st["persisted_h"]) >= PERSIST_EVERY_H:
			_persist(main, st, abs_h)
		if first:
			first = false
			stream.set_gift({"pos": st["pos"], "open": st["open"], "until": st["until"],
				"p_stop": p_stop, "servers": servers, "soup_share": soup_share})
			stream.set_joined(joins.joined_map())
			_bill(model, st, stream, abs_h)
			_judge(bridge, model, main, st, stream, abs_h)
		else:
			_stamp(model, str(gid), 0.0, 0.0, 0.0)


func _persist(main: Node, st: Dictionary, abs_h: float) -> void:
	st["persisted_h"] = abs_h
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var pid := str(st.get("prop_id", ""))
	if loader != null and not pid.is_empty() and loader.has_method("set_prop_gift_record"):
		loader.call("set_prop_gift_record", pid, st["open"], float(st["until"]))


## The draw over the trailing window: the gifts that started in it, as rates.
func _bill(model, st: Dictionary, stream: PasserbyStream, abs_h: float) -> void:
	var last := float(st["count_h"])
	var forward := not is_nan(last) and abs_h > last and abs_h - last <= MAX_STEP_H
	# The window is at least BILL_WINDOW_H and at least 1.5 ticks, so a coarse
	# tick (a fast clock) still sees every gift once.
	var w := BILL_WINDOW_H
	if forward:
		w = maxf(BILL_WINDOW_H, 1.5 * (abs_h - last))
	var n_tea := 0
	var n_soup := 0
	var fresh_tea := 0
	var fresh_soup := 0
	for e in stream.stops_between(abs_h - w, abs_h):
		var soup := str((e as Dictionary)["kind"]) == "soup"
		if soup:
			n_soup += 1
		else:
			n_tea += 1
		# The window covers the tick (w >= 1.5 ticks): the gifts new since the
		# last look are in it, so the totals count each one once, forward only.
		if forward and float((e as Dictionary)["pass_h"]) > last:
			if soup:
				fresh_soup += 1
			else:
				fresh_tea += 1
	if forward:
		var c := GiftStation.cost_of(fresh_tea, fresh_soup)
		totals["tea"] = int(totals["tea"]) + fresh_tea
		totals["soup"] = int(totals["soup"]) + fresh_soup
		totals["water_l"] = float(totals["water_l"]) + float(c["water_l"])
		totals["food_kg"] = float(totals["food_kg"]) + float(c["food_kg"])
		totals["kwh"] = float(totals["kwh"]) + float(c["kwh"])
	st["count_h"] = abs_h
	var cost := GiftStation.cost_of(n_tea, n_soup)
	_stamp(model, str(st["gid"]), float(cost["water_l"]) / w, float(cost["food_kg"]) / w,
		float(cost["kwh"]) * 1000.0 / w)


## Write the station's draw onto its node (change-gated; a sim write).
func _stamp(model, gid: String, water_lph: float, food_kgph: float, watts: float) -> void:
	if model == null or gid.is_empty():
		return
	var item: Dictionary = model.get_item(gid)
	if item.is_empty():
		return
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	if absf(float(specs.get("gift_water_lph", 0.0)) - water_lph) < 0.01 \
			and absf(float(specs.get("gift_food_kgph", 0.0)) - food_kgph) < 0.0005 \
			and absf(float(specs.get("gift_watts", 0.0)) - watts) < 0.5:
		return
	var patch: Dictionary = specs.duplicate()
	patch["gift_water_lph"] = water_lph
	patch["gift_food_kgph"] = food_kgph
	patch["gift_watts"] = watts
	model.update_item(gid, {"specs": patch})


## Recruitment: every walker whose dwell ended since the last look, forward
## only, once each (the log first: a join already written is never re-rolled).
func _judge(bridge: Object, model, main: Node, st: Dictionary, stream: PasserbyStream, abs_h: float) -> void:
	var last := _last_judge_h
	_last_judge_h = abs_h
	if is_nan(last) or abs_h <= last or abs_h - last > MAX_STEP_H:
		return
	for e in stream.stops_between(last, abs_h, true):
		var id := str((e as Dictionary)["id"])
		if joins.has(id) or _judged.has(id):
			continue
		_judged[id] = true
		totals["judged"] = int(totals["judged"]) + 1
		var iid := str(st["camp"])
		if iid.is_empty():
			continue
		var ctx := recruit_context(bridge, main, st, abs_h)
		var peakers := peakers_override
		if peakers < 0:
			var pf: Variant = bridge.get("peaks")
			peakers = int((pf as PeakField).block_peakers(st["pos"])) if pf is PeakField else 0
		var v := RecruitRule.evaluate(id, peakers, ctx, join_base)
		v["id"] = id
		v["peakers"] = peakers
		last_verdict = v
		if not bool(v["join"]):
			totals["refused"] = int(totals["refused"]) + 1
			continue
		var at_h := float((e as Dictionary)["pass_h"]) + float((e as Dictionary)["dwell_s"]) / 3600.0
		var p: Vector2 = (e as Dictionary)["pt"]
		if bool(bridge.call("gift_join", iid, p)):
			joins.add(id, at_h, iid, p.x, p.y)
			if not _path.is_empty():
				joins.save(_path)
			stream.set_joined(joins.joined_map())
			totals["joined"] = int(totals["joined"]) + 1


## The caps' inputs for a station's camp now.
func recruit_context(bridge: Object, main: Node, st: Dictionary, abs_h: float) -> Dictionary:
	var iid := str(st["camp"])
	var roster := int(bridge.call("roster_of", iid))
	var beds := beds_override
	if beds < 0:
		beds = 0
		for c in (bridge.call("camp_homes") as Array):
			if str((c as Dictionary).get("id", "")) == iid:
				beds = int(bridge.call("home_bed_count", main, (c as Dictionary).get("home", Vector2.ZERO)))
				break
	var summ: Dictionary = bridge.call("summary_for", iid)
	var days := INF
	var flow: Variant = bridge.get("_last_flow")
	if flow != null and (flow as Object).has_method("habitat_stocks"):
		var stocks: Dictionary = (flow as Object).call("habitat_stocks", iid, abs_h)
		if not stocks.is_empty():
			days = CampProvisioning.days_remaining(stocks, maxi(roster, 1))
	var ctx := {"free_beds": beds - roster, "days_remaining": days,
		"joins_today": joins.joins_today(abs_h, iid), "joins_week": joins.joins_week(abs_h, iid),
		"roster": roster, "morale": float(summ.get("mean_morale", 0.0))}
	for k in ctx_override:
		ctx[k] = ctx_override[k]
	return ctx


## A snapshot for checks / readouts.
func report() -> Dictionary:
	var out := {"totals": totals.duplicate(), "joins": joins.count(), "stations": {}}
	for gid in stations:
		var st: Dictionary = stations[gid]
		out["stations"][gid] = {"open_now": st["open_now"], "staffed": st["staffed"],
			"camp": st["camp"], "open_h": GiftStation.open_hours(st["open"]),
			"until": st["until"], "water_l": st["water_l"], "food_kg": st["food_kg"], "note": st["note"],
			"chore": st.get("chore", {})}
	return out
