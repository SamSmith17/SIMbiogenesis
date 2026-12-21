extends RefCounted

## Waves before October 2021 on a real world (sandbox, network the first time;
## F-060 slice 1). The default marine model has none, so ERA5's record is read
## and split by the wind: December 1980 and 2019, July 2021 (ERA5's half) and
## December 2021 (the model's half of the same year). The sea is drawn from it
## and the panel says where it comes from; 1949 has none and says so; with the
## network gone a failed year waits instead of asking on every check.
##
##   tools\harness.ps1 -World newport -RunScript res://tools/checks/coast_old_waves_check.gd -Label coast_old_waves -Timeout 900

var _pass := 0
var _fail := 0


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
		print("old-waves: PASS ", what)
	else:
		_fail += 1
		print("old-waves: FAIL ", what)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader := main.get_node_or_null("TerrainLoader")
	if loader == null:
		_ok(false, "a TerrainLoader")
		return {"ok": false}
	main.set("time_scale", 0.0)
	var clock: Object = main.get("clock")
	var svc: SeaLevelService = loader.call("coast")
	var panel := main.find_child("CoastPanel", true, false)
	for c in [[1980, 12, 10, true], [2019, 12, 20, true], [2021, 7, 10, true], [2021, 12, 10, false]]:
		var y := int(c[0])
		var h := _abs_h(y, int(c[1]), int(c[2]), 12.0)
		clock.call("set_absolute_hours", h)
		var t0 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t0 < 60000:
			var w0 := svc.waves_status()
			if (w0["years"] as Array).has(y) and bool(w0["ring"]) and is_finite(float(w0["hs"])):
				break
			await tree.process_frame
		await _wait(tree, 0.8)
		var w := svc.waves_status()
		var st := svc.wave_state_at(h)
		print("old-waves: %d-%02d after %.1f s: %s" % [y, int(c[1]), (Time.get_ticks_msec() - t0) / 1000.0, JSON.stringify(st)])
		_ok((w["years"] as Array).has(y) and float(w["hs"]) > 0.2 and float(w["hs"]) < 15.0, "%d-%02d has a sea (%.2f m)" % [y, int(c[1]), float(w["hs"])])
		_ok(bool(w["ring"]) and int(w["components"]) >= 3, "%d-%02d is drawn with %d components" % [y, int(c[1]), int(w["components"])])
		if bool(c[3]):
			var e := pow(float(st.get("hs_s", NAN)), 2.0) + pow(float(st.get("hs_w", NAN)), 2.0)
			_ok(absf(sqrt(e) - float(st.get("hs", NAN))) < 0.02, "%d-%02d: swell and wind sea add up to it" % [y, int(c[1])])
		if panel != null and y != 2021:
			panel.call("bind", loader)
			panel.call("_refresh_labels")
			var txt := str((panel.get("_waves_lbl") as Label).text)
			print("old-waves: panel says: ", txt)
			_ok(txt.contains("ERA5"), "%d: the panel names the record" % y)
	# Every hour of 2021 is there, across the switch.
	var gaps := 0
	var biggest := 0.0
	var last := NAN
	for i in 8700:
		var hs := svc.wave_hs_at(_abs_h(2021, 1, 1, 0.0) + float(i) + 0.0)
		if is_nan(hs):
			gaps += 1
		elif is_finite(last):
			biggest = maxf(biggest, absf(hs - last))
		last = hs
	_ok(gaps == 0, "2021 has no missing hour (%d)" % gaps)
	print("old-waves: biggest change in an hour in 2021: %.2f m" % biggest)
	# Before the record.
	clock.call("set_absolute_hours", _abs_h(1949, 6, 1, 12.0))
	await _wait(tree, 5.0)
	var w49 := svc.waves_status()
	_ok(bool(w49["too_early"]) and not bool(w49["busy"]) and is_nan(float(w49["hs"])), "1949 has no waves and asks for none")
	# No network and no copy: one try, then it waits (checks run every 2 s).
	var img := tree.root.get_node("ImageryService")
	var was: bool = img.get("offline_for_test")
	img.set("offline_for_test", true)
	var no_copy := 1953
	clock.call("set_absolute_hours", _abs_h(no_copy, 6, 1, 12.0))
	# One download at a time: another record may still be on its way in.
	var q0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - q0 < 90000 and not (svc.get("_wave_fail") as Dictionary).has(no_copy):
		await tree.process_frame
	print("old-waves: first failure after %.1f s" % ((Time.get_ticks_msec() - q0) / 1000.0))
	await _wait(tree, 9.0)
	var f: Dictionary = (svc.get("_wave_fail") as Dictionary).get(no_copy, {})
	print("old-waves: failed year ", JSON.stringify(f))
	_ok(int(f.get("n", 0)) == 1, "a year that cannot be read is asked for once in 9 s, not every 2 s (%d)" % int(f.get("n", 0)))
	img.set("offline_for_test", was)
	print("old-waves: %d passed, %d failed — %s" % [_pass, _fail, "PASS" if _fail == 0 else "FAIL"])
	return {"ok": _fail == 0}


func _wait(tree: SceneTree, s: float) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(s * 1000.0):
		await tree.process_frame


func _abs_h(y: int, m: int, d: int, hour: float) -> float:
	var dim := [31, 29 if (y % 4 == 0 and y % 100 != 0) or y % 400 == 0 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	var doy := d
	for k in m - 1:
		doy += int(dim[k])
	var yy := y - 1
	return float(365 * yy + yy / 4 - yy / 100 + yy / 400 + doy - 1) * 24.0 + hour
