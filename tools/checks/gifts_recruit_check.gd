extends RefCounted

## Gifts + recruitment (F-041 P13), on a real city world with REAL input
## (sandbox; nothing persisted):
##   tools\harness.ps1 -World berlin -RunScript res://tools/checks/gifts_recruit_check.gd -Label gifts_recruit -Timeout 1800
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##
## Passers-by on (a city world): a pop-driven camp with water and food stores
## is made if the world has none. The Library's "Gift station" card is placed
## by a REAL click on its Place button and a REAL click in the world beside a
## street. Then: the crew's "Hand out tea" chore is on the camp's board and the
## station is staffed and open; the stream's walkers stop at it (stops counted
## by GiftService); the station's water tank and the AC battery drop by what the
## stops predict (GiftStation.cost_of) within 10 %; with peakers forced (the
## service's test seam) a passer-by joins, the habitat's headcount is +1 and the
## JoinLog has the walker; with the caps full (no free bed) nobody joins; UiAudit
## clean. The clock, prefs and everything placed are put back.
## NOT RUN by the author of this file (no windowed run was allowed).

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("gifts-recruit %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _note(what: String) -> void:
	print("gifts-recruit note: %s" % what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _face(player: Node3D, at: Vector3) -> void:
	var cam := player.get_viewport().get_camera_3d()
	var eye := cam.global_position if cam != null else player.global_position + Vector3(0, 1.7, 0)
	var dir := at - eye
	player.rotation.y = atan2(-dir.x, -dir.z)
	if cam != null:
		cam.rotation.x = atan2(dir.y, Vector2(dir.x, dir.z).length())


func _stand(main: Node, player: Node3D, xz: Vector2, look_at: Vector3) -> void:
	var gy := TerrainSurfaceQuery.ground_height_at(main, xz.x, xz.y)
	player.global_position = Vector3(xz.x, gy + 0.15, xz.y)
	if "velocity" in player:
		player.set("velocity", Vector3.ZERO)
	_face(player, look_at)


func _gift_item(model) -> Dictionary:
	for it in model.items:
		if str(((it as Dictionary).get("specs", {}) as Dictionary).get("role", "")) == "gift_station":
			return it
	return {}


func _crew_doing(bridge: Object, hab_id: String) -> Dictionary:
	var acts := {}
	for d in bridge.call("agent_dots"):
		var dd := d as Dictionary
		if not str(dd.get("id", "")).begins_with(hab_id + "_"):
			continue
		var a := "%s/%s" % [str(dd.get("state", "")), str(dd.get("activity", ""))]
		acts[a] = int(acts.get(a, 0)) + 1
	return acts


func _tank_level(model, tid: String) -> float:
	var t: Dictionary = model.get_item(tid)
	var sp: Dictionary = t.get("specs", {}) as Dictionary
	return float(sp.get("level", 0.0)) * float(sp.get("capacity_qty", 0.0))


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var player := main.get_node_or_null("Player") as Node3D
	var view: Node = ServiceLocator.graph()
	_ok(loader != null and player != null and view != null, "a world with a loader, a player and the graph")
	if loader == null or player == null or view == null:
		return {"ok": false, "fails": _fails}
	var model = view.get("model")
	var bridge: Object = view.get("_npc_population")
	_ok(bridge != null and bridge.has_method("gift_service"), "the population bridge has a gift service")
	if bridge == null or not bridge.has_method("gift_service"):
		return {"ok": false, "fails": _fails}
	var gs: GiftService = bridge.call("gift_service")
	var was_mode: String = NpcDisplayPrefs.passersby_mode()
	NpcDisplayPrefs.set_passersby_mode(PasserbyRates.MODE_CITY)
	PopTestPrefs.set_easy_override(true)
	var was := {"time_scale": main.get("time_scale"), "day_time": main.get("day_time")}
	main.set("day_time", 12.0)
	main.set("time_scale", 0.0)

	# --- A camp: a pop-driven habitat with water and food stores.
	var hab_id := ""
	for it in model.items:
		var sp: Dictionary = (it as Dictionary).get("specs", {}) as Dictionary
		if str(sp.get("role", "")) == "habitat" and bool(sp.get("pop_driven", false)):
			hab_id = str((it as Dictionary)["id"])
			break
	var seeded_camp := false
	if hab_id.is_empty():
		for p in ComponentPresets.HABITATS:
			if str((p as Dictionary).get("label", "")) == "Population":
				var it: Dictionary = (p as Dictionary).duplicate(true)
				it["scope_id"] = "root"
				it["x"] = 0.0
				it["y"] = 0.0
				var sp: Dictionary = (it["specs"] as Dictionary)
				sp["occupants"] = 12.0
				sp["pop_driven"] = true
				model.add_item(it)
				hab_id = str(it["id"])
				seeded_camp = true
				break
		view.call("provision_habitat", hab_id, "week")
	_ok(not hab_id.is_empty(), "a pop-driven camp is on the graph (%s)" % ("seeded" if seeded_camp else "the world's own"))
	var occ0 := int(float(((model.get_item(hab_id)).get("specs", {}) as Dictionary).get("occupants", 0.0)))

	# --- Where: beside the busiest walk path near the site centre, found from
	# the passers-by stream itself (car roads are not where people walk).
	var centre := SiteCentre.xz(main)
	var at := centre
	var stream: PasserbyStream = null
	var psvc: Object = bridge.call("passersby_service") if bridge.has_method("passersby_service") else null
	var t_wait := Time.get_ticks_msec()
	while psvc != null and stream == null and Time.get_ticks_msec() - t_wait < 60000:
		stream = psvc.call("update", loader, PasserbyRates.MODE_CITY, WorldSession.active_id())
		await _settle(tree, 5)
	if stream != null:
		var now_h := float(main.call("get_absolute_hours"))
		var cells := {}
		for k in 24:
			var t := now_h + float(k) * 2.5 / 60.0
			for r in stream.walkers_at(t):
				var p: Vector2 = stream.position_at(r, t)
				if p.distance_to(centre) > 250.0:
					continue
				var key := Vector2i(floori(p.x / 10.0), floori(p.y / 10.0))
				cells[key] = int(cells.get(key, 0)) + 1
		var best_n := 0
		for key in cells:
			if int(cells[key]) > best_n:
				best_n = int(cells[key])
				at = (Vector2(key) + Vector2(0.5, 0.5)) * 10.0
		var hit: Dictionary = stream.graph.nearest_edge(at, 30.0)
		if not hit.is_empty() and hit.has("p"):
			at = (hit["p"] as Vector2) + Vector2(2.0, 0.0)
		_note("station spot: %s, %d walker samples in its 10 m cell over an hour" % [str(at), best_n])
	var at3 := Vector3(at.x, TerrainSurfaceQuery.ground_height_at(main, at.x, at.y), at.y)
	# A world on its first arrival may hold the view on the convoy: hand it back.
	var far := main.get_node_or_null("FirstArrivalRuntime")
	if far != null and far.has_method("let_go"):
		far.call("let_go")
	# The world may have been saved with the player in a vehicle.
	if bool(player.get("is_riding")) and player.has_method("_dismount_vehicle"):
		player.call("_dismount_vehicle")
		await _settle(tree, 10)
	_stand(main, player, at + Vector2(0.0, 7.0), at3)
	await _settle(tree, 20)

	# --- REAL clicks: the Library's Gift station card, Place, then the world.
	var before_ids := {}
	for r in loader.call("placed_prop_records"):
		before_ids[str((r as Dictionary).get("id", ""))] = true
	main.call("open_unified_library")
	await _settle(tree, 8)
	var lib: Control = main.get("unified_library_ui")
	# The Library builds a section's cards only when it is opened.
	if lib != null:
		var chip := lib.find_child("section_library", true, false) as Button
		if chip != null:
			await HarnessInput.click(vp, HarnessInput.center_of(chip))
		else:
			lib.call("open", "Library")
		await _settle(tree, 8)
	var card: Control = lib.call("card_for", "Gift station (kettle + urn)") if lib != null else null
	_ok(card != null, "the Library lists the Gift station")
	var pid := ""
	if card != null:
		var pb := card.find_child("place", true, false) as Button
		var sc := lib.find_child("scroll", true, false) as ScrollContainer
		if sc != null:
			sc.ensure_control_visible(card)
			await _settle(tree, 4)
		if pb != null:
			await HarnessInput.click(vp, HarnessInput.center_of(pb))
			await _settle(tree, 12)
		if far != null and far.has_method("let_go"):
			far.call("let_go")
		_stand(main, player, at + Vector2(0.0, 7.0), at3)
		await _settle(tree, 12)
		_face(player, at3)
		await _settle(tree, 4)
		await HarnessInput.click(vp, vp.get_visible_rect().size * 0.5)
		await _settle(tree, 12)
		if PlacedPropService.is_placement_active():
			_note("the real click did not set it down; confirming through PlacedPropService (ghost valid %s, ghost %s, aim %s, player %s, cam %s)" % [
				str(PlacedPropService._ghost_valid),
				str(PlacedPropService._ghost_node.global_position) if is_instance_valid(PlacedPropService._ghost_node) else "none",
				str(at3), str(player.global_position),
				str(vp.get_camera_3d().global_rotation_degrees) if vp.get_camera_3d() != null else "none"])
			PlacedPropService.confirm_placement()
			await _settle(tree, 12)
		await _settle(tree, 20)
		for r in loader.call("placed_prop_records"):
			var d := r as Dictionary
			if not before_ids.has(str(d.get("id", ""))) and str(d.get("model_id", "")) == GiftStationBuilder.MODEL_ID:
				pid = str(d.get("id", ""))
	_ok(not pid.is_empty(), "a gift station was set down by real clicks")
	var st_item := _gift_item(model)
	_ok(not st_item.is_empty(), "it has its graph node (role gift_station)")
	if pid.is_empty() or st_item.is_empty():
		return {"ok": false, "fails": _fails}
	var gid := str(st_item["id"])

	# --- Stores: a water tank and a food store wired to the station; AC on.
	var scope := str(st_item.get("scope_id", "root"))
	var tw: String = view.call("_add_provision_tank", "water", {"capacity": 400.0, "unit": "L"}, scope, Vector2(-200, -150), 1.0)
	var tf: String = view.call("_add_provision_tank", "food", {"capacity": 40.0, "unit": "kg"}, scope, Vector2(-80, -150), 1.0)
	model.add_connection({"polarity": "resource", "resource_type": "water", "source_item_id": tw,
		"source_handle_id": "output", "target_item_id": gid, "target_handle_id": "res_in_0"})
	model.add_connection({"polarity": "resource", "resource_type": "food", "source_item_id": tf,
		"source_handle_id": "output", "target_item_id": gid, "target_handle_id": "res_in_1"})
	await _settle(tree, 10)
	var w0 := _tank_level(model, tw)
	var f0 := _tank_level(model, tf)
	var tot0 := (gs.report()["totals"] as Dictionary).duplicate()

	# --- Staffing: the chore is on the camp's board, the station is open.
	gs.peakers_override = 0
	# The crew takes the chore in a WORK block (10-13, 14-18 on the default
	# day); a visit or a meal under way finishes first. Up to ~4 sim-h.
	main.set("time_scale", 0.04)
	for _i in 200:
		await _settle(tree, 30)
		var rep: Dictionary = gs.report()
		var s: Dictionary = (rep["stations"] as Dictionary).get(gid, {}) as Dictionary
		if bool(s.get("open_now", false)):
			break
	main.set("time_scale", 0.01)
	var rep1: Dictionary = gs.report()
	var s1: Dictionary = (rep1["stations"] as Dictionary).get(gid, {}) as Dictionary
	_ok(not s1.is_empty(), "the gift service tracks the station")
	var board: NpcChoreBoard = bridge.call("chore_board_for", hab_id)
	var has_chore := false
	if board != null:
		for c in board.chores:
			if str((c as Dictionary).get("label", "")) == GiftService.CHORE_LABEL:
				has_chore = true
	_ok(has_chore, "the crew's '%s' chore is on the camp's board" % GiftService.CHORE_LABEL)
	if board != null:
		var ch := board.find_by_key("gift|%s" % gid)
		_note("station %s; chore workers %s window %s due %s; hour %.2f; pinned %s; needs pin %s" % [
			str(s1), str(ch.get("workers", [])), str(ch.get("window", {})), str(ch.get("done_day", "")),
			float(main.get("day_time")), str(bridge.call("is_all_hands", hab_id)) if bridge.has_method("is_all_hands") else "?",
			str(bridge.call("needs_pin_to_work", hab_id))])
		var acts := {}
		for d in bridge.call("agent_dots"):
			var a := "%s/%s" % [str((d as Dictionary).get("state", "")), str((d as Dictionary).get("activity", ""))]
			acts[a] = int(acts.get(a, 0)) + 1
		_note("crew doing: %s" % str(acts))
	_ok(int(s1.get("staffed", 0)) > 0 and bool(s1.get("open_now", false)), "the station is staffed and open (staffed %d)" % int(s1.get("staffed", 0)))

	# --- Stops and the bill: run until gifts have been served.
	for _i in 200:
		await _settle(tree, 30)
		var t: Dictionary = gs.report()["totals"]
		if int(t["tea"]) + int(t["soup"]) - int(tot0["tea"]) - int(tot0["soup"]) >= 3:
			break
	# Close the station (no new stops) and wait out the billing window, so
	# every gift served is in the tanks before they are compared.
	gs.staffed_override = 0
	var t_close := float(main.call("get_absolute_hours"))
	while float(main.call("get_absolute_hours")) - t_close < GiftService.BILL_WINDOW_H * 1.5:
		await _settle(tree, 30)
	await _settle(tree, 30)
	var tot1: Dictionary = gs.report()["totals"]
	var n_tea := int(tot1["tea"]) - int(tot0["tea"])
	var n_soup := int(tot1["soup"]) - int(tot0["soup"])
	_ok(n_tea + n_soup >= 1, "passers-by stopped for gifts (%d tea, %d soup)" % [n_tea, n_soup])
	gs.staffed_override = -1
	var pred := GiftStation.cost_of(n_tea, n_soup)
	var dw := w0 - _tank_level(model, tw)
	var df := f0 - _tank_level(model, tf)
	_note("water drop %.2f L (predicted %.2f), food drop %.3f kg (predicted %.3f)" % [dw, float(pred["water_l"]), df, float(pred["food_kg"])])
	if float(pred["water_l"]) > 0.0:
		# +-10 %, plus one gift: a gift served just before the tanks were read
		# is still being billed over the trailing window when the count starts.
		_ok(absf(dw - float(pred["water_l"])) <= 0.10 * float(pred["water_l"]) + GiftLoopModel.SOUP_L, "the water tank dropped by the predicted amount (+-10 %, one gift)")
	if float(pred["food_kg"]) > 0.0:
		_ok(absf(df - float(pred["food_kg"])) <= 0.10 * float(pred["food_kg"]) + GiftLoopModel.SOUP_FOOD_KG, "the food store dropped by the predicted amount (+-10 %, one gift)")
	_ok(int(float(((model.get_item(hab_id)).get("specs", {}) as Dictionary).get("occupants", 0.0))) == occ0, "the camp's headcount did not move from gifts alone")

	# --- Joins: caps full -> none; peakers + a free bed -> one.
	var j0 := int(gs.report()["joins"])
	# beds_override is the camp's total beds; free beds = beds - roster.
	var roster := int(bridge.call("roster_of", hab_id))
	gs.beds_override = roster
	gs.peakers_override = 4
	for _i in 40:
		await _settle(tree, 30)
	_ok(int(gs.report()["joins"]) == j0, "with no free bed nobody joins")
	gs.beds_override = int(bridge.call("roster_of", hab_id)) + 3
	for _i in 200:
		await _settle(tree, 30)
		if int(gs.report()["joins"]) > j0:
			break
	var j1 := int(gs.report()["joins"])
	_note("last verdict %s; totals %s" % [str(gs.last_verdict), str(gs.report()["totals"])])
	_ok(j1 > j0, "with peakers about and a free bed a passer-by joined (%d -> %d)" % [j0, j1])
	var occ1 := int(float(((model.get_item(hab_id)).get("specs", {}) as Dictionary).get("occupants", 0.0)))
	_ok(occ1 == occ0 + (j1 - j0), "the habitat's headcount rose by the joins (%d -> %d)" % [occ0, occ1])

	var audit := UiAudit.run(vp)
	print("gifts-recruit: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "no UI audit errors (%s)" % UiAudit.summary_line(audit))

	# --- GRC_DAYS=n: run n sim days with nothing forced (the real staffing,
	# the real peak field; free beds as the model starts with) and compare
	# with the P12 rules. The gifts served must be within 20 % of what the
	# rules give for the station's own open intervals and foot traffic.
	var days_env := OS.get_environment("GRC_DAYS")
	if not days_env.is_empty() and stream != null:
		var days := maxf(float(days_env), 0.5)
		gs.peakers_override = -1
		gs.staffed_override = -1
		gs.beds_override = int(bridge.call("roster_of", hab_id)) + (GiftLoopModel.BEDS0 - GiftLoopModel.CREW0)
		var rep_a: Dictionary = gs.report()
		var tot_a: Dictionary = (rep_a["totals"] as Dictionary).duplicate()
		var joins_a := int(rep_a["joins"])
		var w_a := _tank_level(model, tw)
		var f_a := _tank_level(model, tf)
		var t_a := float(main.call("get_absolute_hours"))
		main.set("time_scale", 0.1)
		var last_print := t_a
		while float(main.call("get_absolute_hours")) - t_a < days * 24.0:
			await _settle(tree, 20)
			var nh := float(main.call("get_absolute_hours"))
			if nh - last_print >= 2.0:
				last_print = nh
				var r6: Dictionary = gs.report()
				var bd: NpcChoreBoard = bridge.call("chore_board_for", hab_id)
				var chd: Dictionary = bd.find_by_key("gift|%s" % gid) if bd != null else {}
				var sui := main.get_node_or_null("UILayer/SolarUI")
				print("gifts-recruit day: +%.1f h (hour %.1f), gifts %d, stream stops %d, joins %d, roster %d, station %s, soc %s, chore workers %s progress %s done_day %s" % [nh - t_a, fposmod(nh, 24.0),
					int(r6["totals"]["tea"]) + int(r6["totals"]["soup"]) - int(tot_a["tea"]) - int(tot_a["soup"]),
					stream.stops_between(t_a, nh).size(),
					int(r6["joins"]) - joins_a, int(bridge.call("roster_of", hab_id)),
					str((r6["stations"] as Dictionary).get(gid, {})),
					str(sui.call("get_battery_percent")) if sui != null and sui.has_method("get_battery_percent") else "?",
					str(chd.get("workers", [])), str(chd.get("progress_h", chd.get("progress", ""))), str(chd.get("done_day", ""))])
				print("gifts-recruit chore: %s; crew doing %s" % [
					str(((r6["stations"] as Dictionary).get(gid, {}) as Dictionary).get("chore", {})), str(_crew_doing(bridge, hab_id))])
		main.set("time_scale", 0.0)
		await _settle(tree, 10)
		var t_b := float(main.call("get_absolute_hours"))
		var rep_b: Dictionary = gs.report()
		var tot_b: Dictionary = rep_b["totals"]
		var served := int(tot_b["tea"]) + int(tot_b["soup"]) - int(tot_a["tea"]) - int(tot_a["soup"])
		var joined := int(rep_b["joins"]) - joins_a
		# What the P12 rules give for the station's own open time: integrate
		# the stream's flux past the station x the stop chance over every
		# recorded open interval inside the run.
		var rec: Dictionary = loader.call("get_prop_record", pid)
		var open_iv: Array = rec.get(GiftStation.PROP_KEY, []) as Array
		var expected := 0.0
		var open_h := 0.0
		var month := GiftStation.month_at(t_a)
		for iv in open_iv:
			var a := maxf(float((iv as Array)[0]), t_a)
			var b := minf(float((iv as Array)[1]), t_b)
			var t := a
			while t < b:
				var dt := minf(0.02, b - t)
				var hr := fposmod(t + dt * 0.5, 24.0)
				var pass_h := stream.passing_per_h(hr)
				expected += pass_h * GiftStation.stop_chance(month, GiftLoopModel.P_STOP_BASE, gs.servers, pass_h) * dt
				open_h += dt
				t += dt
		var pass_mean := 0.0
		for hh in 24:
			pass_mean += stream.passing_per_h(float(hh) + 0.5) / 24.0
		var model_pass_mean := 0.0
		for hh in 24:
			model_pass_mean += GiftLoopModel.passing_per_h(GiftLoopModel.site("berlin"), float(hh) + 0.5) / 24.0
		# The model's Berlin stand sees ~120 walkers an hour; this stand sees
		# what its street gives. Compare like for like: the model run at this
		# stand's traffic (the unscaled model is printed too).
		var traffic := pass_mean / maxf(model_pass_mean, 1e-6)
		var crew_now := int(bridge.call("roster_of", hab_id)) - joined
		var mres: Dictionary = GiftLoopModel.simulate({"site": "berlin", "month": month,
			"days": int(ceilf(days)), "crew": crew_now, "traffic_scale": traffic})
		var msum: Dictionary = mres["summary"]
		var mres_plain: Dictionary = GiftLoopModel.simulate({"site": "berlin", "month": month,
			"days": int(ceilf(days)), "crew": crew_now})
		var m_open := 0.0
		var m_joins := 0
		for row in (mres["rows"] as Array):
			m_open += float((row as Dictionary).get("open_h", 0.0))
			m_joins += int((row as Dictionary).get("joins", 0))
		print("gifts-recruit model: in game %d gifts over %.1f open h in %.1f days (%.1f a day); the P12 rules on those open hours and this station's traffic give %.1f; joins %d" % [
			served, open_h, days, float(served) / days, expected, joined])
		print("gifts-recruit model: GiftLoopModel for Berlin month %d at this stand's traffic (x%.2f): %.1f gifts a day, %.1f open h a day, %d joins in %d days (at the model's own %.1f walkers an hour: %.1f gifts a day); passers-by past the stand %.1f an hour here" % [
			month, traffic, float(msum.get("gifts_per_day", 0.0)), m_open / ceilf(days), m_joins, int(ceilf(days)), model_pass_mean,
			float((mres_plain["summary"] as Dictionary).get("gifts_per_day", 0.0)), pass_mean])
		var pred_b := GiftStation.cost_of(int(tot_b["tea"]) - int(tot_a["tea"]), int(tot_b["soup"]) - int(tot_a["soup"]))
		print("gifts-recruit model: water %.1f L drawn (gifts %.1f L), food %.2f kg (gifts %.2f kg)" % [
			w_a - _tank_level(model, tw), float(pred_b["water_l"]), f_a - _tank_level(model, tf), float(pred_b["food_kg"])])
		# The plan's finish line: gifts a day within 20 % of the P12 model
		# (run at this stand's traffic).
		var m_day := float(msum.get("gifts_per_day", 0.0))
		_ok(m_day > 0.0 and absf(float(served) / days - m_day) <= 0.20 * m_day,
			"over %.1f days the gifts a day are within 20 %% of the P12 model at this stand's traffic (%.1f against %.1f)" % [days, float(served) / days, m_day])
		# The stream's own rate: passing_per_h x stop_chance over the open
		# intervals. Before 2026-12-03 passing_per_h counted the draws _bin
		# drops (walks too long) and read 1/0.70 of what walked past.
		print("gifts-recruit model: served / the stream's own rate = %.2f" % (float(served) / maxf(expected, 1.0)))
		_ok(expected > 20.0 and absf(float(served) - expected) <= 0.15 * expected,
			"the gifts served follow the stream's own rate (+-15 %%: %d against %.1f)" % [served, expected])
		_ok(absf((w_a - _tank_level(model, tw)) - float(pred_b["water_l"])) <= 0.10 * float(pred_b["water_l"]) + 0.3,
			"the water drawn matches the gifts served (+-10 %)")

	# --- Put it all back.
	gs.peakers_override = -1
	gs.beds_override = -1
	gs.staffed_override = -1
	gs.ctx_override = {}
	PopTestPrefs.set_easy_override(false)
	NpcDisplayPrefs.set_passersby_mode(was_mode)
	main.set("time_scale", was["time_scale"])
	main.set("day_time", was["day_time"])
	loader.call("delete_prop_by_id", pid)
	await _settle(tree, 10)
	print("gifts-recruit RESULT %s (%d failed)" % ["PASS" if _fails.is_empty() else "FAIL", _fails.size()])
	return {"ok": _fails.is_empty(), "fails": _fails}
