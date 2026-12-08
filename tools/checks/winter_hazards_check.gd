extends RefCounted

## Blizzard, ice storm, cold snap, hailstorm and severe thunderstorm on a real
## world's own weather (sandbox; any world; F-048 slice 1a, rules only):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/winter_hazards_check.gd -Label winter_hazards -Timeout 900
## Switches extreme weather on IN MEMORY (nothing is saved) and asserts:
##  1. Each of the five can be forced (Preview) and resolves a state whose
##     consequence channels are the ones the profile promises (cold: thermal
##     stress below 0, blizzard: low visibility and a wind look floor,
##     thunderstorm: shelter, hail: wind gusts) with aod and PV untouched.
##  2. The resolved state is a pure function of the clock: the same hours
##     forward and then backward give the same numbers.
##  3. With nothing forced, a warm July afternoon resolves none of the five
##     (the climatology layer never makes winter weather from nothing).
##  4. The settings page lists all five as simulated.
##  5. What reads them: the people's work gate stops outdoor work, the player is
##     hurt by a hard cold snap and not by a light one, an ice storm takes a wind
##     turbine's output to nothing, and Clear puts every one of them back.
##  6. A REAL cold day: on Mount Vernon the arctic blast of 22 December 2022 is a
##     cold snap from the site's own weather (a note where the year does not load).

var _fails: Array = []
const IDS := ["blizzard", "ice_storm", "cold_snap", "hailstorm", "thunderstorm"]


func _ok(cond: bool, what: String) -> void:
	print("winter-check %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _park(main: Node, y: int, mo: int, d: int, h: float) -> void:
	main.set("year", y)
	main.set("month", mo)
	main.set("day", d)
	main.set("day_time", h)


func _settle(tree: SceneTree, xw: Node) -> void:
	xw.call("invalidate")
	await tree.create_timer(1.0).timeout


## Who reads the hazards. The bridge keeps its weather a quarter hour, so its
## cache is dropped before each read.
func _gate(main: Node, bridge: Object) -> Dictionary:
	bridge.set("_weather_hour", -99.0)
	return bridge.call("_sample_weather", main, float(main.get("day_time")))


func _consumers(main: Node, tree: SceneTree, xw: Node) -> void:
	_park(main, 2024, 5, 15, 12.0)
	await _settle(tree, xw)
	var gv: Node = main.get_node_or_null("UILayer/SystemGraphView")
	var bridge: Object = gv.call("npc_population_bridge") if gv != null else null
	if bridge == null:
		# A world with nobody in it: the same code, on a bridge of our own.
		bridge = NpcPopulationBridge.new()
	var player: Node = tree.get_first_node_in_group("player")
	var health: Node = player.get_node_or_null("PlayerHealth") if player != null else null
	_ok(health != null, "the player has a PlayerHealth")
	var calm := _gate(main, bridge)
	_ok(not NpcWeatherGate.is_unsafe(calm), "a mild May noon: outdoor work goes on (%s)" % str(calm))
	for id: String in IDS:
		xw.call("force_hazard", id, 0.8, 6.0)
		await _settle(tree, xw)
		_ok(NpcWeatherGate.is_unsafe(_gate(main, bridge)), "%s: outdoor work stops" % id)
		xw.call("clear_forced")
		await _settle(tree, xw)
	xw.call("force_hazard", "cold_snap", 0.9, 6.0)
	await _settle(tree, xw)
	if health != null:
		_ok(float(health.call("_cold_damage_rate")) > 0.0, "a hard cold snap hurts the player (%.3f a second)" % float(health.call("_cold_damage_rate")))
	xw.call("clear_forced")
	xw.call("force_hazard", "cold_snap", 0.3, 6.0)
	await _settle(tree, xw)
	if health != null:
		_ok(is_zero_approx(float(health.call("_cold_damage_rate"))), "a light one does not")
	xw.call("clear_forced")
	if gv != null:
		xw.call("force_hazard", "ice_storm", 0.8, 6.0)
		await _settle(tree, xw)
		_ok(float(gv.call("_hazard_wind_factor")) < 0.05, "an ice storm stops a wind turbine (x%.2f)" % float(gv.call("_hazard_wind_factor")))
		xw.call("clear_forced")
		await _settle(tree, xw)
		_ok(is_equal_approx(float(gv.call("_hazard_wind_factor")), 1.0), "and it runs again after")
	await _settle(tree, xw)
	_ok(not NpcWeatherGate.is_unsafe(_gate(main, bridge)), "cleared: outdoor work goes on again")


func _real_cold_day(main: Node, tree: SceneTree, xw: Node) -> void:
	_park(main, 2022, 12, 22, 2.0)
	var ws: Node = main.get_node("/root/WeatherService")
	for _i in 30:
		await tree.create_timer(1.0).timeout
		if int(ws.call("effective_year", 2022)) == 2022 and is_finite(float(ws.call("temperature_c", 12, 22, 2.0, 2022))):
			break
	await _settle(tree, xw)
	var t := float(ws.call("temperature_c", 12, 22, 2.0, 2022))
	var cold := HazardEvaluators.evaluate_cold_snap(xw.call("_sample_at", float(main.call("get_absolute_hours"))))
	print("winter-check info: 2022-12-22 02:00 air %.1f C, site threshold %.1f C, cold snap %.2f" % [t,
		float(xw.get("_cold_threshold_c")), cold])
	if not (is_finite(t) and t < -8.0):
		print("winter-check NOTE: the arctic blast of December 2022 is not in this world's weather, not tested")
		return
	_ok(cold > 0.5, "the arctic blast of December 2022 is a cold snap (%.2f)" % cold)
	_ok(float((xw.call("current") as Dictionary).get("thermal_stress", 0.0)) < -0.3, "and it reaches the live state")


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var xw: Node = main.get_node_or_null("/root/ExtremeWeather")
	_ok(xw != null, "ExtremeWeather autoload is up")
	if xw == null:
		return {"ok": false}
	main.set("time_scale", 0.0)
	xw.call("set_enabled", true)
	for id: String in IDS:
		ExtremeWeatherPrefs.set_enabled(id, true)
		_ok(HazardCatalog.is_simulated(id), "%s is simulated" % id)

	# 1. Preview each one.
	for id: String in IDS:
		xw.call("force_hazard", id, 0.8, 6.0)
		await _settle(tree, xw)
		var s: Dictionary = xw.call("current")
		var sev := float(s.get("severity", 0.0))
		_ok(str(s.get("id", "")) == id and sev > 0.7, "%s resolves while previewed (%s, sev %.2f)" % [id, str(s.get("id", "")), sev])
		_ok(bool(s.get("take_cover", false)), "%s: people are told to take cover" % id)
		_ok(is_equal_approx(float(s.get("aod", 0.0)), 0.0), "%s adds no aerosol (PV is not double counted)" % id)
		match id:
			"blizzard":
				_ok(float(s.get("visibility_m", 1e9)) < 2000.0, "blizzard: visibility is low (%.0f m)" % float(s.get("visibility_m", -1.0)))
				_ok(float(s.get("wind_look_floor_ms", 0.0)) > 5.0, "blizzard: trees lean even on a calm day")
			"cold_snap":
				_ok(float(s.get("thermal_stress", 0.0)) < 0.0, "cold snap: thermal stress is negative")
			"thunderstorm":
				_ok(float(s.get("shelter_required", 0.0)) > 0.0, "thunderstorm: people are told to shelter")
			"hailstorm":
				_ok(float(s.get("gust_mult", 1.0)) >= 1.0, "hailstorm: gusts are not reduced")
	xw.call("clear_forced")
	await _settle(tree, xw)
	await _consumers(main, tree, xw)

	# 2. Pure function of the clock, forward then backward.
	var hours: Array = []
	for i in 6:
		hours.append(float(main.call("get_absolute_hours")) + float(i) * 7.0)
	var fwd: Array = []
	for h: float in hours:
		fwd.append(JSON.stringify(xw.call("resolve_at", h)))
	var back: Array = []
	for i in range(hours.size() - 1, -1, -1):
		back.append(JSON.stringify(xw.call("resolve_at", float(hours[i]))))
	back.reverse()
	_ok(fwd == back, "resolve_at gives the same answers forward and backward")

	# 3. A warm July afternoon: none of the five.
	_park(main, 2024, 7, 15, 15.0)
	await _settle(tree, xw)
	var summer: Dictionary = xw.call("resolve_at", float(main.call("get_absolute_hours")))
	var worst := 0.0
	for id: String in ["blizzard", "ice_storm", "cold_snap", "hailstorm"]:
		worst = maxf(worst, float(HazardState.is_active(summer) and str(summer.get("id", "")) == id))
	_ok(worst == 0.0, "no winter hazard on a July afternoon")

	# 4. The settings page.
	var simulated: Array = HazardCatalog.simulated_ids()
	for id: String in IDS:
		_ok(simulated.has(id), "%s is on the simulated list" % id)

	await _real_cold_day(main, tree, xw)

	# Report only: a mid-January week of the site's own archive.
	for day in range(10, 17):
		_park(main, 2024, 1, day, 6.0)
		await _settle(tree, xw)
		var w: Dictionary = xw.call("resolve_at", float(main.call("get_absolute_hours")))
		print("winter-check info: 2024-01-%02d 06:00 -> %s" % [day, str(w.get("id", "none")) + " sev " + str(snappedf(float(w.get("severity", 0.0)), 0.01))])

	xw.call("clear_forced")
	print("WINTER HAZARDS CHECK %s (%d failed)" % ["PASS" if _fails.is_empty() else "FAIL", _fails.size()])
	return {"ok": _fails.is_empty(), "failures": _fails}
