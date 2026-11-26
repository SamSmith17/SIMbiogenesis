extends SceneTree

## Network Designer Phase 4 (offline): measured signal in words. NetMeasure's
## band edges, hysteresis (no flap across ±1 dB jitter), median, stale,
## "too strong", unavailable = Offline, the entity a board's signal is under
## (predicted from its EspSpec, kept, a renamed node), the tag and alarm
## shapes; NetObserved over a stand-in Home Assistant (readings, the history
## seed, offline, not connected, the server).
## plans/NETWORK_DESIGNER_PLAN.md §7.
##
## Carries EXPECTED_CHECKS; --import first.
##   godot --headless --path . --script core/netlab/net_measure_selftest.gd

const EXPECTED_CHECKS := 69

var _checks := 0
var _fails := 0


func _init() -> void:
	_test_bands()
	_test_hysteresis()
	_test_health()
	_test_words()
	_test_entities()
	_test_tags_alarms()
	_test_observed()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [_checks, EXPECTED_CHECKS])
	print("NET MEASURE SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("FAIL ", what)


func _test_bands() -> void:
	var W := NetMeasure.KIND_WIFI
	_ok(NetMeasure.band_raw(W, -50.0) == NetMeasure.B_GOOD, "-50 dBm Wi-Fi is good")
	_ok(NetMeasure.band_raw(W, -67.0) == NetMeasure.B_GOOD, "-67 (the edge) is good")
	_ok(NetMeasure.band_raw(W, -67.5) == NetMeasure.B_FAIR, "-67.5 is fair")
	_ok(NetMeasure.band_raw(W, -75.0) == NetMeasure.B_FAIR, "-75 is fair")
	_ok(NetMeasure.band_raw(W, -76.0) == NetMeasure.B_POOR, "-76 is poor")
	_ok(NetMeasure.band_raw(W, -85.0) == NetMeasure.B_POOR, "-85 is poor")
	_ok(NetMeasure.band_raw(W, -86.0) == NetMeasure.B_LOST, "-86 is lost")
	_ok(NetMeasure.band_raw(W, -30.0) == NetMeasure.B_GOOD, "Wi-Fi has no too-strong band")
	var A := NetMeasure.KIND_AIRMAX
	_ok(NetMeasure.band_raw(A, -35.0) == NetMeasure.B_TOO_STRONG, "airMAX -35 is too strong")
	_ok(NetMeasure.band_raw(A, -55.0) == NetMeasure.B_GOOD, "airMAX -55 is good")
	_ok(NetMeasure.band_raw(A, -70.0) == NetMeasure.B_FAIR, "airMAX -70 is fair")
	_ok(NetMeasure.band_raw(A, -75.0) == NetMeasure.B_POOR, "airMAX -75 is poor")
	_ok(NetMeasure.band_raw(W, NAN) == NetMeasure.B_LOST, "no number is lost")
	_ok(NetMeasure.band_raw(W, -120.0) == NetMeasure.B_LOST, "below the floor is lost")


func _test_hysteresis() -> void:
	var W := NetMeasure.KIND_WIFI
	# Jitter ±1 dB round the -75 edge from fair: never flips.
	var b := NetMeasure.B_FAIR
	var flips := 0
	for v in [-74.5, -75.8, -74.2, -76.0, -75.3, -74.9, -76.4, -75.1]:
		var nb := NetMeasure.band(W, v, b)
		if nb != b:
			flips += 1
		b = nb
	_ok(flips == 0, "±1 dB jitter round an edge never flips the band (%d flips)" % flips)
	_ok(NetMeasure.band(W, -77.5, NetMeasure.B_FAIR) == NetMeasure.B_POOR, "2.5 dB past the edge moves it down")
	_ok(NetMeasure.band(W, -74.5, NetMeasure.B_POOR) == NetMeasure.B_POOR, "coming back up holds until past the edge too")
	_ok(NetMeasure.band(W, -72.0, NetMeasure.B_POOR) == NetMeasure.B_FAIR, "3 dB above the edge moves it up")
	_ok(NetMeasure.band(W, -60.0, "") == NetMeasure.B_GOOD, "with no history the raw band")
	_ok(NetMeasure.band(W, -90.0, NetMeasure.B_GOOD) == NetMeasure.B_LOST, "a big drop skips bands")


func _test_health() -> void:
	var W := NetMeasure.KIND_WIFI
	_ok(is_equal_approx(NetMeasure.median([-60.0, -70.0, -65.0]), -65.0), "median of three")
	_ok(is_equal_approx(NetMeasure.median([-90.0, -60.0, -61.0, -62.0, -63.0, -64.0]), -62.0), "median of the last five only")
	_ok(is_equal_approx(NetMeasure.median([-60.0, NAN, -62.0]), -61.0), "NAN readings skipped in the median")
	_ok(is_nan(NetMeasure.median([])), "no readings, no median")
	var h := NetMeasure.health(W, [-58.0, -59.0, -95.0, -58.0, -60.0], "", 1000.0, 1030.0)
	_ok(str(h["band"]) == NetMeasure.B_GOOD, "one bad sample does not colour it (median)")
	_ok(not bool(h["stale"]), "30 s old is fresh")
	var off := NetMeasure.health(W, [-60.0, NAN], "", 1000.0, 1010.0)
	_ok(bool(off["offline"]) and str(off["band"]) == NetMeasure.B_OFFLINE, "unavailable last = Offline")
	_ok(str(off["word"]) == "Offline", "and says so")
	var st := NetMeasure.health(W, [-60.0], "", 1000.0, 1000.0 + NetMeasure.STALE_S + 1.0)
	_ok(bool(st["stale"]) and str(st["color_key"]) == "off", "over 10 min old is stale and grey")
	var none := NetMeasure.health(W, [], "", NAN, 1.0)
	_ok(str(none["band"]) == "" and str(none["word"]) == "No reading yet", "no readings yet")
	var ts := NetMeasure.health(NetMeasure.KIND_AIRMAX, [-36.0, -35.0, -37.0], "", 1.0, 2.0)
	_ok(str(ts["band"]) == NetMeasure.B_TOO_STRONG and str(ts["color_key"]) == "warn", "too strong is amber")
	_ok(str(ts["word"]).contains("too close"), "and says why")


func _test_words() -> void:
	var h := NetMeasure.health(NetMeasure.KIND_WIFI, [-79.0], "", 1.0, 2.0)
	_ok(NetMeasure.badge_text(h) == "-79 dBm · Weak", "badge -79 dBm · Weak (%s)" % NetMeasure.badge_text(h))
	_ok(str(h["word"]) == "Weak: it may drop readings", "the weak word")
	_ok(NetMeasure.badge_text(NetMeasure.health(NetMeasure.KIND_WIFI, [NAN], "", 1.0, 2.0)) == "Offline", "badge Offline")
	_ok(NetMeasure.age_words(20.0) == "measured just now", "just now")
	_ok(NetMeasure.age_words(190.0) == "measured 3 min ago", "3 min ago")
	_ok(NetMeasure.age_words(7300.0) == "measured 2 h ago", "2 h ago")
	_ok(NetMeasure.color_of("ok") == UITheme.C_OK and NetMeasure.color_of("error") == UITheme.C_ERROR, "colour keys map to the theme")
	_ok(NetMeasure.TIP.contains("rule of thumb"), "the tooltip says rule of thumb")


func _test_entities() -> void:
	var d := EspDesign.solve({"name": "Pump board", "board": "esp32_devkit_v1", "parts": [{"part": "bme280"}]})
	var pred := NetMeasure.predicted_entity(d)
	_ok(pred == "sensor.pump_board_wifi_signal", "predicted id from the design (%s)" % pred)
	var cat := [{"entity_id": pred}, {"entity_id": "sensor.other_wifi_signal"}]
	_ok(NetMeasure.find_entity(d, {}, cat) == pred, "the predicted id when HA has it")
	_ok(NetMeasure.find_entity(d, {NetMeasure.TWIN_KEY: "sensor.other_wifi_signal"}, cat) == "sensor.other_wifi_signal", "a saved choice wins")
	var cat2 := [{"entity_id": "sensor.pump_board_wifi_signal_2"}, {"entity_id": "sensor.x_temperature"}]
	_ok(NetMeasure.find_entity(d, {}, [{"entity_id": "sensor.pump_board_shed_wifi_signal"}]) == "sensor.pump_board_shed_wifi_signal",
		"a renamed friendly name found by its node")
	_ok(NetMeasure.find_entity(d, {}, cat2) == pred, "no match falls back to the predicted id")
	var off := EspDesign.solve({"name": "Quiet", "board": "esp32_devkit_v1", "parts": [], "diagnostics": false})
	_ok(NetMeasure.predicted_entity(off) == "", "diagnostics off: no signal sensor")
	_ok(NetMeasure.find_entity(d, {NetMeasure.TWIN_KEY: "sensor.kept"}, []) == "sensor.kept", "offline, the saved choice")


func _snap(connected: bool) -> Dictionary:
	return {"_ha_connected": connected,
		"g1": {"gid": "g1", "name": "Pump board", "kind": "board", "entity": "sensor.pump_board_wifi_signal",
			"dbm": -79.0, "band": NetMeasure.B_POOR, "word": "Weak: it may drop readings", "offline": false},
		"g2": {"gid": "g2", "name": "HA server", "kind": "server", "offline": not connected, "band": ""}}


func _test_tags_alarms() -> void:
	var rows := NetMeasure.tag_rows(_snap(true))
	var ids := []
	for r in rows:
		ids.append(str(r["id"]))
	_ok(ids.has("net.g1.signal_dbm") and ids.has("net.g1.online") and ids.has("net.g2.online"), "board + server tags (%s)" % str(ids))
	_ok(not ids.has("net.g2.signal_dbm"), "a server has no signal tag")
	var sig: Dictionary = rows[ids.find("net.g1.signal_dbm")]
	_ok(is_equal_approx(float(sig["value"]), -79.0) and str(sig["unit"]) == "dBm", "signal tag reads dBm")
	var off_rows := NetMeasure.tag_rows(_snap(false))
	var sig2: Dictionary = off_rows[0]
	_ok(is_nan(float(sig2["value"])) and str(sig2["text"]).contains("Home Assistant"), "without HA the tags read nothing, with the reason")
	var tags := ScadaTags.net_tags(rows)
	_ok(tags.size() == rows.size() and str((tags[0] as Dictionary)["source"]) == ScadaTags.SOURCE_NET, "ScadaTags.net_tags shapes them")
	var n := [0]
	var next := func() -> String:
		n[0] += 1
		return "a%d" % n[0]
	var sug := NetMeasure.suggest_alarms(tags, [], next, ScadaAlarms.make)
	var weak := {}
	var down := {}
	for r in sug:
		if str(r["tag"]) == "net.g1.signal_dbm":
			weak = r
		if str(r["tag"]) == "net.g2.online":
			down = r
	_ok(not weak.is_empty() and str(weak["op"]) == "<=" and is_equal_approx(float(weak["limit"]), -80.0), "suggests signal at or below -80")
	_ok(not weak.is_empty() and is_equal_approx(float(weak["delay_s"]), 600.0) and str(weak["priority"]) == "medium", "for 10 min, medium")
	_ok(not down.is_empty() and str(down["op"]) == "off" and str(down["priority"]) == "high", "server offline is high")
	_ok(NetMeasure.suggest_alarms(tags, sug, next, ScadaAlarms.make).is_empty(), "nothing twice")


## A stand-in for the HomeAssistant autoload.
class FakeHa:
	extends RefCounted
	var authed := true
	var cat: Array = []
	var states: Dictionary = {}
	var tracked: Dictionary = {}
	var history: Dictionary = {}
	var asked := 0
	func is_authed() -> bool:
		return authed
	func catalog_size() -> int:
		return cat.size()
	func catalog() -> Array:
		return cat
	func latest(eid: String) -> Dictionary:
		return states.get(eid, {})
	func is_tracked(eid: String) -> bool:
		return tracked.has(eid)
	func track_entity(eid: String) -> void:
		tracked[eid] = true
	func request_history(eid: String, _a: float, _b: float, cb: Callable) -> void:
		asked += 1
		cb.call(history.get(eid, []))


func _test_observed() -> void:
	var d := EspDesign.solve({"name": "Pump board", "board": "esp32_devkit_v1", "parts": []})
	var eid := "sensor.pump_board_wifi_signal"
	var ha := FakeHa.new()
	ha.cat = [{"entity_id": eid}]
	ha.history[eid] = [{"s": "-80", "lu": 1.0}, {"s": "-81", "lu": 2.0}, {"s": "-79", "lu": 3.0}]
	ha.states[eid] = {"value": "-58", "t_unix": 100.0}
	var o := NetObserved.new()
	var boards := [{"gid": "g1", "name": "Pump board", "design": d, "real": {}}]
	var servers := [{"gid": "g9", "name": "Home Assistant"}]
	var s := o.refresh(boards, servers, ha, 110.0)
	_ok(ha.tracked.has(eid) and ha.asked == 1, "the entity is followed and its history asked once")
	_ok(o.samples_of(eid).size() == 4, "history seeds the readings (%d)" % o.samples_of(eid).size())
	_ok(str((s["g1"] as Dictionary)["entity"]) == eid, "the board's entity")
	_ok(str((s["g1"] as Dictionary)["band"]) == NetMeasure.B_POOR, "the median of 4 still reads the old weak signal")
	for v in ["-58", "-57", "-59"]:
		ha.states[eid] = {"value": v, "t_unix": float(ha.states[eid]["t_unix"]) + 60.0}
		s = o.refresh(boards, servers, ha, float(ha.states[eid]["t_unix"]) + 5.0)
	_ok(str((s["g1"] as Dictionary)["band"]) == NetMeasure.B_GOOD, "fresh strong readings bring it to good")
	o.refresh(boards, servers, ha, float(ha.states[eid]["t_unix"]) + 6.0)
	_ok(o.samples_of(eid).size() == 7, "the same reading is not taken twice (%d)" % o.samples_of(eid).size())
	_ok(ha.asked == 1, "history only once")
	ha.states[eid] = {"value": "unavailable", "t_unix": 900.0}
	s = o.refresh(boards, servers, ha, 905.0)
	_ok(bool((s["g1"] as Dictionary)["offline"]), "unavailable reads Offline")
	_ok(str((s["g9"] as Dictionary)["word"]) == "Home Assistant: connected", "the server says Home Assistant is connected")
	_ok(bool(s["_ha_connected"]), "the snapshot knows HA is up")
	ha.authed = false
	s = o.refresh(boards, servers, ha, 906.0)
	_ok(str((s["g1"] as Dictionary)["word"]) == "Home Assistant not connected" and str((s["g1"] as Dictionary)["color_key"]) == "off",
		"without HA the board says so, grey")
	_ok(bool((s["g9"] as Dictionary)["offline"]) and str((s["g9"] as Dictionary)["word"]).contains("not connected"), "and the server is offline")
	_ok(o.refresh(boards, servers, null, 1.0)["_ha_connected"] == false, "no Home Assistant at all is fine")
