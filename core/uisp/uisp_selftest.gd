extends SceneTree

## UISP, Network Designer Phase 5 (offline; the service runs against
## UispFakeServer on 127.0.0.1, never a real UISP). Profiles on a TEMP file
## (incl. the parked keys' migration), the failure words, the parser over the
## fixture (fallback paths, missing fields, the shape probe keeping no values),
## the import alias table, import + bind, NetPack dropping the binding, the
## graph node carrying it; then the service: connect, every request with the
## token, the gap between requests, poll cadence on a driven clock, replies
## matched with two in flight, no retry after a 401, the HTML login page,
## back-off after 429, nothing logged with the token.
##
## Carries EXPECTED_CHECKS; --import first.
##   godot --headless --path . --script core/uisp/uisp_selftest.gd

const EXPECTED_CHECKS := 75
const TOKEN := "0123456789abcdef-fake-token-for-tests"

var _checks := 0
var _fails := 0
var _tmp := ""


func _init() -> void:
	_run()


func _ok(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("FAIL ", what)


func _run() -> void:
	await process_frame
	_tmp = OS.get_cache_dir().path_join("uisp_selftest_%d.cfg" % Time.get_ticks_usec())
	_test_profiles()
	_test_failures()
	_test_parse()
	_test_import()
	await _test_service()
	DirAccess.remove_absolute(_tmp)
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [_checks, EXPECTED_CHECKS])
	print("UISP SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)


func _test_profiles() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("uisp", "url", "https://uisp.example.test")
	cfg.set_value("uisp", "token", TOKEN)
	cfg.save(_tmp)
	var all := UispProfiles.list(_tmp)
	_ok(all.size() == 1 and str(all[0]["url"]) == "https://uisp.example.test", "the parked url + token become a profile")
	var back := ConfigFile.new()
	back.load(_tmp)
	_ok(not back.has_section("uisp"), "and the old section is gone")
	_ok(UispProfiles.active_id(_tmp) == "p1", "it is the active one")
	var id := UispProfiles.save({"name": "Camp", "url": "uisp.local:8443", "token": TOKEN, "poll_s": 2.0}, _tmp)
	_ok(id == "p2", "a new profile gets the next id")
	var p := UispProfiles.get_profile(id, _tmp)
	_ok(is_equal_approx(float(p["poll_s"]), UispProfiles.POLL_MIN), "poll clamped to 15 s")
	_ok(UispProfiles.active_id(_tmp) == id, "saving makes it active")
	UispProfiles.mark_ok(id, "2.4.0", _tmp)
	p = UispProfiles.get_profile(id, _tmp)
	_ok(int(p["last_ok_unix"]) > 0 and str(p["version"]) == "2.4.0", "mark_ok stamps it")
	UispProfiles.remove(id, _tmp)
	_ok(UispProfiles.get_profile(id, _tmp).is_empty() and UispProfiles.active_id(_tmp) == "p1", "remove falls back to another")
	_ok(UispProfiles.normalize_url("uisp.local:8443/nms/") == "https://uisp.local:8443", "a bare host gets https, the path goes")
	_ok(UispProfiles.normalize_url("http://10.0.0.2") == "http://10.0.0.2", "http kept")
	_ok(UispProfiles.normalize_url("ftp://x") == "" and UispProfiles.normalize_url("") == "", "other schemes refused")
	_ok(UispProfiles.api_base("uisp.local") == "https://uisp.local/nms/api/v2.1", "the API base")
	_ok(UispProfiles.token_problem("") != "" and UispProfiles.token_problem("abc") != "" and UispProfiles.token_problem(TOKEN) == "",
		"token shape check")
	_ok(UispProfiles.PATH == "user://uisp_settings.cfg" and "uisp_settings.cfg" in AssetPackFormat.SECRET_FILES,
		"the settings file is a secret file")


func _test_failures() -> void:
	var worded := 0
	for r in UispFailure.ALL:
		if UispFailure.describe(r) != "" and UispFailure.fix(r) != "":
			worded += 1
	_ok(worded == UispFailure.ALL.size(), "every reason has words and a fix")
	_ok(UispFailure.classify(HTTPRequest.RESULT_CANT_RESOLVE, 0, "") == UispFailure.CANT_RESOLVE, "can't resolve")
	_ok(UispFailure.classify(HTTPRequest.RESULT_CANT_CONNECT, 0, "") == UispFailure.CANT_CONNECT, "can't connect")
	_ok(UispFailure.classify(HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR, 0, "") == UispFailure.TLS, "TLS")
	_ok(UispFailure.classify(HTTPRequest.RESULT_TIMEOUT, 0, "") == UispFailure.TIMEOUT, "timeout")
	_ok(UispFailure.classify(HTTPRequest.RESULT_SUCCESS, 401, "{}") == UispFailure.HTTP_401, "401")
	_ok(UispFailure.classify(HTTPRequest.RESULT_SUCCESS, 429, "{}") == UispFailure.RATE_LIMITED, "429")
	_ok(UispFailure.classify(HTTPRequest.RESULT_SUCCESS, 500, "{}") == UispFailure.HTTP_OTHER, "500")
	_ok(UispFailure.classify(HTTPRequest.RESULT_SUCCESS, 200, "  <!DOCTYPE html><html>") == UispFailure.HTML_LOGIN, "an HTML login page")
	_ok(UispFailure.classify(HTTPRequest.RESULT_SUCCESS, 200, "[]") == "", "a JSON 200 is fine")
	_ok(not UispFailure.retryable(UispFailure.HTTP_401) and UispFailure.retryable(UispFailure.TIMEOUT), "401 not retried, a timeout is")
	_ok(UispFailure.describe(UispFailure.TLS).length() > 0 and UispFailure.fix(UispFailure.TLS).contains("Trust"), "TLS says how")


func _fixture() -> UispFakeServer:
	var f := UispFakeServer.new()
	f.load_fixture()
	return f


func _test_parse() -> void:
	var f := _fixture()
	var devs := UispParse.devices(f.devices)
	_ok(devs.size() == 6, "six devices")
	var ptp: Dictionary = devs[2]
	_ok(str(ptp["model"]) == "LBE-5AC-Gen2" and is_equal_approx(float(ptp["signal_dbm"]), -58.0), "model and signal")
	_ok(is_equal_approx(float(ptp["down_cap_mbps"]), 450.0), "capacity in Mbit/s")
	_ok(bool(ptp["online"]) and str(ptp["site_id"]) == "site-1" and str(ptp["mac"]) == "aa:00:00:00:00:03", "status, site, mac")
	_ok(is_nan(float((devs[0] as Dictionary)["signal_dbm"])), "a wired device has no signal")
	var raw: Dictionary = (f.devices[3] as Dictionary).duplicate(true)
	(raw["overview"] as Dictionary).erase("signal")
	raw["interfaces"] = [{"statistics": {"signal": -70}}, {"statistics": {"signal": -64}}]
	_ok(is_equal_approx(float((UispParse.devices([raw])[0] as Dictionary)["signal_dbm"]), -64.0), "fallback: the strongest interface")
	_ok(UispParse.devices([{"overview": {}}, 3, null]).is_empty(), "rows without an id are skipped")
	var by_id := {}
	for d in devs:
		by_id[str(d["id"])] = d
	var links := UispParse.links(f.data_links, by_id)
	_ok(links.size() == 4, "four links")
	var w: Dictionary = links[2]
	_ok(is_equal_approx(float(w["signal_dbm"]), -59.0) and is_equal_approx(float(w["cap_mbps"]), 450.0), "a wireless link's signal and capacity")
	var bare := {"id": "l9", "from": {"device": {"identification": {"id": "dev-ptp-a"}}}, "to": {"device": {"identification": {"id": "dev-ptp-b"}}}}
	var fb: Dictionary = UispParse.links([bare], by_id)[0]
	_ok(is_equal_approx(float(fb["signal_dbm"]), -61.0), "no link statistics: the weaker device's signal")
	var sites := UispParse.sites(f.sites)
	_ok(sites.size() == 1 and is_equal_approx(float(sites[0]["lat"]), 40.0), "the site and its location")
	var ser := UispParse.series(f.statistics["dev-ptp-a"])
	_ok(ser.has("signal") and (ser["signal"] as Array).size() == 2 and is_equal_approx(float(ser["signal"][0][0]), 1700000000.0),
		"statistics as series in Unix seconds")
	var sh := JSON.stringify(UispParse.shape(f.devices))
	_ok(sh.contains("identification") and not sh.contains("aa:00") and not sh.contains("Edge router"), "the shape keeps keys, no values")
	f.free()


func _test_import() -> void:
	_ok(NetCatalog.uisp_model({"model": "LBE-5AC-Gen2"}) == {"id": "ui_lbe_5ac_gen2", "exact": true}, "LBE-5AC-Gen2 maps exactly")
	_ok(str(NetCatalog.uisp_model({"model": "U6-Lite"})["id"]) == "ui_u6_lite", "case-insensitive")
	var unk := NetCatalog.uisp_model({"model": "XYZ", "type": "uswitch"})
	_ok(str(unk["id"]) == "gen_switch" and not bool(unk["exact"]), "unknown model: a generic of its type")
	var every := 0
	for k in NetCatalog.UISP_MODELS:
		if NetCatalog.has(str(NetCatalog.UISP_MODELS[k])):
			every += 1
	_ok(every == NetCatalog.UISP_MODELS.size(), "every alias is a catalog row")
	var f := _fixture()
	var devs := UispParse.devices(f.devices)
	var r := NetAuto.import_uisp(devs, UispParse.links(f.data_links), "Test camp")
	var spec: Dictionary = r["spec"]
	_ok(int(r["devices"]) == 6 and (spec["devices"] as Array).size() == 6, "six devices imported")
	_ok(int(r["links"]) == 4, "four links (%d, skipped %d)" % [int(r["links"]), int(r["skipped"])])
	_ok(int(r["stand_ins"]) == 1, "one stand-in")
	var mystery := {}
	for dv in spec["devices"]:
		if str(dv["place"].get("uisp_device_id", "")) == "dev-x":
			mystery = dv
	_ok(str(mystery.get("label", "")).contains("Unknown gadget"), "a stand-in keeps UISP's model name")
	var kinds := {}
	for l in spec["links"]:
		kinds[str(l["kind"])] = true
	_ok(kinds.has("ptp"), "the airMAX pair is a radio link")
	_ok(str(spec["name"]).contains("Test camp"), "named after the site")
	var code := NetPack.encode(spec)
	var back: Dictionary = NetPack.decode(code)
	var leaked := JSON.stringify(back).contains("uisp_device_id") or JSON.stringify(back).contains("dev-er")
	_ok(not back.is_empty() and not leaked, "a share code drops the UISP binding")
	# Bind an existing design by name, then by model.
	var mine := NetSpec.empty("Mine")
	var u1 := NetSpec.add_device(mine, "ui_er_x", "Edge router")
	var u2 := NetSpec.add_device(mine, "ui_u6_lite", "Shed AP")
	var u3 := NetSpec.add_device(mine, "ui_lbe_5ac_gen2", "Some radio")
	var b := NetAuto.bind_uisp(mine, devs)
	_ok(str((b["bound"] as Dictionary).get(u1, "")) == "dev-er", "bound by name")
	_ok(str((b["bound"] as Dictionary).get(u2, "")) == "dev-ap", "bound by the only matching model")
	_ok((b["ambiguous"] as Array).size() == 1 and str(b["ambiguous"][0]["uid"]) == u3, "two radios of that model: ambiguous")
	_ok(str(NetSpec.device(mine, u1)["place"].get("uisp_device_id", "")) == "dev-er", "the binding is on the device")
	var gm := GraphModel.new()
	NetGraph.apply(gm, mine)
	var found := false
	for it in gm.items:
		if str((it as Dictionary).get("specs", {}).get("uisp_device_id", "")) == "dev-er":
			found = true
	_ok(found, "the graph node carries uisp_device_id")
	var rb := NetGraph.from_graph(gm, "root", str(mine["id"]))
	var kept := false
	for dv2 in rb["devices"]:
		if str(dv2["place"].get("uisp_device_id", "")) == "dev-er":
			kept = true
	_ok(kept, "and reading the graph back keeps it")
	f.free()


func _until(cond: Callable, timeout_s: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while not bool(cond.call()):
		if (Time.get_ticks_msec() - t0) / 1000.0 > timeout_s:
			return false
		await process_frame
	return true


func _test_service() -> void:
	var f := _fixture()
	f.token = TOKEN
	root.add_child(f)
	_ok(f.start(39500 + randi() % 300) > 0, "the fake UISP listens on 127.0.0.1")
	var svc := UispService.new()
	svc.profiles_path = _tmp
	svc.min_gap_s = 0.25
	root.add_child(svc)
	await process_frame
	var states: Array = []
	svc.state_changed.connect(func(s: int, _i: Dictionary) -> void: states.append(s))
	svc.connect_profile({"url": f.url(), "token": TOKEN})
	var up := await _until(func() -> bool: return svc.state == UispService.State.CONNECTED, 8.0)
	_ok(up and states.has(UispService.State.CONNECTING), "connects (CONNECTING → CONNECTED)")
	var polled := await _until(func() -> bool: return svc.device_rows.size() == 6 and svc.link_rows.size() == 4, 8.0)
	_ok(polled, "devices and links polled (%d, %d)" % [svc.device_rows.size(), svc.link_rows.size()])
	await _until(func() -> bool: return f.count("/nms/version") >= 1, 4.0)
	_ok(str(svc.info.get("version", "")) == "2.4.0-fake" or f.count("/nms/version") >= 1, "the version is asked for the label")
	var authed := true
	for rq in f.requests:
		authed = authed and bool(rq["authed"])
	_ok(authed and f.requests.size() >= 3, "every request carries the token")
	var min_gap := 1e9
	for i in range(1, f.requests.size()):
		min_gap = minf(min_gap, float(int(f.requests[i]["t_ms"]) - int(f.requests[i - 1]["t_ms"])))
	_ok(min_gap >= 200.0, "requests start at least the gap apart (%d ms)" % int(min_gap))
	# Poll cadence on a driven clock.
	var n0 := f.count("/devices")
	svc._process(10.0)
	await _until(func() -> bool: return false, 0.6)
	_ok(f.count("/devices") == n0, "no poll before poll_s")
	svc._process(25.0)
	var again := await _until(func() -> bool: return f.count("/devices") == n0 + 1, 4.0)
	_ok(again, "a poll after poll_s")
	# Two in flight, answered late: each reply on its own request.
	f.delay_s = 0.5
	svc.min_gap_s = 0.0
	svc.device_rows = []
	svc.link_rows = []
	svc.poll_now()
	var both := await _until(func() -> bool: return svc.device_rows.size() == 6 and svc.link_rows.size() == 4, 6.0)
	_ok(both, "two overlapping requests each land on their own reply")
	f.delay_s = 0.0
	svc.min_gap_s = 0.25
	# Statistics on demand.
	svc.fetch_statistics("dev-ptp-a")
	var st := await _until(func() -> bool: return svc.stats.has("dev-ptp-a"), 4.0)
	_ok(st and (svc.stats["dev-ptp-a"] as Dictionary).has("signal"), "statistics fetched for a bound device")
	# A refused token: FAILED, never retried.
	svc.connect_profile({"url": f.url(), "token": "wrong-token-wrong-token"})
	var refused := await _until(func() -> bool: return svc.state == UispService.State.FAILED, 6.0)
	_ok(refused and str(svc.info.get("reason", "")) == UispFailure.HTTP_401, "a wrong token: refused")
	var nreq := f.requests.size()
	svc._process(120.0)
	await _until(func() -> bool: return false, 1.0)
	_ok(f.requests.size() == nreq and float(svc.info.get("retry_s", 0.0)) < 0.0, "and never retried")
	# A login page.
	f.html_login = true
	svc.connect_profile({"url": f.url(), "token": TOKEN})
	await _until(func() -> bool: return svc.state == UispService.State.FAILED, 6.0)
	_ok(str(svc.info.get("reason", "")) == UispFailure.HTML_LOGIN, "an HTML login page is named")
	f.html_login = false
	# Rate limited while connecting: retried after a back-off that grows.
	f.rate_limit_n = 2
	svc.connect_profile({"url": f.url(), "token": TOKEN})
	await _until(func() -> bool: return svc.state == UispService.State.FAILED, 6.0)
	var r1 := float(svc.info.get("retry_s", -1.0))
	_ok(str(svc.info.get("reason", "")) == UispFailure.RATE_LIMITED and is_equal_approx(r1, UispService.BACKOFF_MIN), "429: back off 2 s")
	svc._process(r1 + 0.01)
	await _until(func() -> bool: return svc.state == UispService.State.FAILED and float(svc.info.get("retry_s", 0.0)) > r1, 6.0)
	_ok(is_equal_approx(float(svc.info.get("retry_s", 0.0)), r1 * 2.0), "the next back-off doubles")
	svc._process(10.0)
	var rec := await _until(func() -> bool: return svc.state == UispService.State.CONNECTED, 6.0)
	_ok(rec, "and it comes back when UISP does")
	# The token is never printed: no print / push line names it.
	var src := FileAccess.get_file_as_string("res://core/uisp/uisp_service.gd")
	var leak := false
	for line in src.split("\n"):
		var t := line.strip_edges()
		if (t.begins_with("print") or t.begins_with("push_")) and t.contains("token"):
			leak = true
	_ok(not leak, "the service never prints the token")
	svc.disconnect_uisp()
	_ok(svc.state == UispService.State.IDLE and svc.device_rows.is_empty(), "disconnect clears it")
	# Without an address or token it says so, without a request.
	var nr := f.requests.size()
	svc.connect_profile({"url": "", "token": TOKEN})
	_ok(str(svc.info.get("reason", "")) == UispFailure.NO_ADDRESS and f.requests.size() == nr, "no address: said, nothing sent")
	f.stop()
	svc.queue_free()
	f.queue_free()
	await process_frame
