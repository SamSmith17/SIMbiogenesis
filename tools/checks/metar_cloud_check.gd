extends RefCounted

## Observed cloud layers (F-042 slice 5) on a REAL world (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/metar_cloud_check.gd -Label metar_cloud -Timeout 900
##
## Two parts.
## A. A canned month (MetarService.inject_month: no network, never cached) puts a
##    reported BKN030CB at the world's own nearest station on 2024-07-15 around
##    local noon. The driver must then say source "metar", hold a cumulonimbus
##    layer at the reported base (914 m) with convective cells, and the readout
##    must say "Observed at <station> hh:mm UTC".
## B. The real archive: the same station's June 2024, fetched from the IEM. The first
##    report of 15-24 June with low cloud is looked at: the deck's lowest layer must
##    be the reported one and the readout must name that report.
##    SKIPPED, not failed, when the network or the IEM is unavailable.
## The sky is shot in both. The clock, clock speed and forced deck are restored.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("metar-cloud %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _shot(main: Node, name: String) -> void:
	var img := main.get_viewport().get_texture().get_image()
	if img != null:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://screenshots/metar_cloud"))
		img.save_png("user://screenshots/metar_cloud/%s.png" % name)


func _abs_for_utc(clock: CelestialClock, y: int, mo: int, d: int, hh: int, mi: int) -> float:
	# The clock's own zone rule, so the UTC the driver computes is the one wanted.
	var unix := float(Time.get_unix_time_from_datetime_dict({"year": y, "month": mo, "day": d, "hour": hh, "minute": mi, "second": 0}))
	var local_guess := clock.unix_to_abs_hours(int(unix))
	var off := clock.zone_offset_hours(y, mo, d, float(hh))
	return local_guess + off


func _deck_has(deck: Dictionary, g: int) -> bool:
	for l in deck.get("layers", []):
		if int((l as Dictionary)["genus"]) == g:
			return true
	return false


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var drv: Node = main.get_node_or_null("CloudSky")
	var ms: Node = main.get_node_or_null("/root/MetarService")
	_ok(drv != null and drv is CloudSkyDriver, "the cloud driver exists")
	_ok(ms != null, "the MetarService autoload exists")
	if drv == null or ms == null:
		return {"ok": false}
	var clock := main.get("clock") as CelestialClock
	var ts0 := float(main.get("time_scale"))
	var h0 := float(main.call("get_absolute_hours"))
	var clear0 := bool(main.get("clear_sky_override"))
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	drv.call("clear_forced")
	var lat := float(main.get("latitude"))
	var lon := float(main.get("longitude"))

	var st: Dictionary = ms.call("station_for", lat, lon)
	_ok(not st.is_empty() and float(st["dist_km"]) < 60.0, "a station reports for this site: %s, %.1f km" % [str(st.get("icao", "?")), float(st.get("dist_km", -1.0))])
	if st.is_empty():
		return {"ok": false, "fails": _fails}
	var icao := str(st["icao"])
	var iem := str(st["iem_id"])

	# --- A. a canned reported CB ------------------------------------------------
	var h_a := _abs_for_utc(clock, 2024, 7, 15, 20, 0)   # 20:00 UTC
	var csv := "station,valid,metar\n" + "\n".join([
		"%s,2024-07-15 19:35,%s 151935Z AUTO 24010KT 6SM TSRA BKN030CB OVC080 25/18 A2990 RMK AO2" % [iem, icao],
		"%s,2024-07-15 20:15,%s 152015Z AUTO 24012KT 5SM TSRA BKN030CB OVC080 24/18 A2990 RMK AO2" % [iem, icao]])
	ms.call("inject_month", icao, 2024, 7, csv)
	main.call("set_absolute_hours", h_a)
	await _secs(tree, 2.5)
	var s: Dictionary = drv.call("state")
	var deck: Dictionary = s.get("deck", {})
	_ok(str(s.get("source", "")) == "metar", "state().source is metar (got %s)" % str(s.get("source", "")))
	_ok(_deck_has(deck, CloudDeck.Genus.CB), "a cumulonimbus layer is in the deck")
	var cb_base := -1.0
	for l in deck.get("layers", []):
		if int((l as Dictionary)["genus"]) == CloudDeck.Genus.CB:
			cb_base = float((l as Dictionary)["base_m"])
	_ok(absf(cb_base - 914.4) < 5.0, "the CB is at the reported base, 914 m (got %.0f)" % cb_base)
	_ok(not (deck.get("cells", []) as Array).is_empty(), "the CB deck has convective cells")
	_ok(str(s.get("station", "")) == icao, "state() names the station: %s" % str(s.get("station", "")))
	var txt := str(drv.call("describe"))
	_ok(txt.contains("Observed at %s " % icao) and txt.contains("UTC"), "the readout says it: %s" % txt)
	await _secs(tree, 1.0)
	_shot(main, "a_canned_cb")
	# A forced deck still wins.
	drv.call("force_deck", CloudDeck.preset("fair_cu"))
	await _frames(tree, 3)
	_ok(str((drv.call("state") as Dictionary).get("source", "")) == "forced", "a forced deck still wins over the report")
	drv.call("clear_forced")
	await _secs(tree, 0.6)
	# Out of reach in time: the inferred deck again.
	main.call("set_absolute_hours", h_a + 6.0)
	await _secs(tree, 1.5)
	_ok(str((drv.call("state") as Dictionary).get("source", "")) != "metar", "six hours from any report the inferred deck stands (%s)" % str((drv.call("state") as Dictionary).get("source", "")))

	# --- B. the real archive ----------------------------------------------------
	# June 2024 at the world's own station ( July holds part A's canned month ). The first
	# report of 15-24 June with one or two cloud layers below the automated ceiling is the
	# moment looked at; what the deck shows is compared with that report itself.
	var h_b := _abs_for_utc(clock, 2024, 6, 15, 20, 0)
	main.call("set_absolute_hours", h_b)
	var waited := 0.0
	while waited < 25.0 and not bool(ms.call("is_loaded", icao, 2024, 6)):
		await _secs(tree, 0.5)
		waited += 0.5
	if not bool(ms.call("is_loaded", icao, 2024, 6)):
		print("metar-cloud SKIP: the IEM archive could not be reached in %.0f s (no network, or the IEM answered 429); part B not run" % waited)
	else:
		var t0 := float(Time.get_unix_time_from_datetime_dict({"year": 2024, "month": 6, "day": 15, "hour": 0, "minute": 0, "second": 0}))
		var found := {}
		for i in 10 * 48:
			var o: Dictionary = ms.call("observation_at", lat, lon, t0 + float(i) * 1800.0)
			if o.is_empty():
				continue
			var at := float(o["obs_unix"])
			var o2: Dictionary = ms.call("observation_at", lat, lon, at)
			if o2.is_empty() or float(o2["w_time"]) < 0.99:
				continue
			var ls: Array = (o2["obs"] as Dictionary).get("layers", [])
			if ls.size() < 1 or ls.size() > 2 or float((ls[0] as Dictionary)["base_m"]) > 3000.0:
				continue
			found = o2
			break
		if found.is_empty():
			print("metar-cloud SKIP: %s reported no low cloud on 15-24 June 2024; part B not run" % icao)
		else:
			var at_unix := float(found["obs_unix"])
			var dt := Time.get_datetime_dict_from_unix_time(int(at_unix))
			var want_base := float((((found["obs"] as Dictionary)["layers"] as Array)[0] as Dictionary)["base_m"])
			main.call("set_absolute_hours", _abs_for_utc(clock, int(dt["year"]), int(dt["month"]), int(dt["day"]), int(dt["hour"]), int(dt["minute"])))
			await _secs(tree, 2.5)
			var sb: Dictionary = drv.call("state")
			_ok(str(sb.get("source", "")) == "metar", "real archive: source is metar at %s %04d-%02d-%02d %02d:%02d UTC (got %s)" % [
				icao, int(dt["year"]), int(dt["month"]), int(dt["day"]), int(dt["hour"]), int(dt["minute"]), str(sb.get("source", ""))])
			var lo := 1.0e9
			for l in (sb.get("deck", {}) as Dictionary).get("layers", []):
				lo = minf(lo, float((l as Dictionary)["base_m"]))
			_ok(absf(lo - want_base) < 40.0, "real archive: the lowest layer is the reported one, %.0f m (got %.0f)" % [want_base, lo])
			var txt_b := str(drv.call("describe"))
			_ok(txt_b.contains("Observed at %s %02d:%02d UTC" % [icao, int(dt["hour"]), int(dt["minute"])]), "real archive: the readout names the report: %s" % txt_b)
			await _secs(tree, 1.0)
			_shot(main, "b_real_archive")

	main.call("set_absolute_hours", h0)
	main.set("clear_sky_override", clear0)
	main.set("time_scale", ts0)
	await _frames(tree, 3)
	print("metar-cloud: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
