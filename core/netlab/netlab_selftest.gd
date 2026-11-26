extends SceneTree

## Network Designer Phase 0 (offline): the device catalog, PoE rules, the
## design document, the solver (power cascades, budgets, reach, single points
## of failure, wall draw, the build list), every check, and auto-design.
## plans/NETWORK_DESIGNER_PLAN.md §3.
##
## Carries EXPECTED_CHECKS; --import first.
##   godot --headless --path . --script core/netlab/netlab_selftest.gd

const EXPECTED_CHECKS := 135

var _checks := 0
var _fails := 0


func _init() -> void:
	_test_catalog()
	_test_poe()
	_test_spec()
	_test_solve_basic()
	_test_cascade()
	_test_checks()
	_test_auto()
	_test_fixes()
	_test_cache()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [_checks, EXPECTED_CHECKS])
	print("NETLAB SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("  FAIL " + what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.4f vs %.4f)" % [what, a, b])


func _codes(d: Dictionary) -> Array:
	var out: Array = []
	for c in d["checks"] as Array:
		out.append(str((c as Dictionary)["code"]))
	return out


func _errors(d: Dictionary) -> Array:
	var out: Array = []
	for c in d["checks"] as Array:
		if str((c as Dictionary)["level"]) == "error":
			out.append("%s: %s" % [c["code"], c["text"]])
	return out


# ------------------------------------------------------------------ catalog

func _test_catalog() -> void:
	var rows := NetCatalog.all()
	_ok(rows.size() >= 40, "catalog has at least 40 rows (%d)" % rows.size())
	var ids := {}
	var bad := {"id": [], "class": [], "ports": [], "power": [], "watts": [], "source": [], "verify": [], "cost": [], "via": [], "adapter": []}
	for r in rows:
		var d := r as Dictionary
		var id := str(d.get("id", ""))
		if id == "" or ids.has(id):
			bad["id"].append(id)
		ids[id] = true
		if not NetCatalog.CLASSES.has(str(d.get("class", ""))):
			bad["class"].append(id)
		for p in d.get("ports", []) as Array:
			var pp := p as Dictionary
			if str(pp.get("id", "")) == "" or not (str(pp.get("kind", "")) in ["rj45", "sfp", "usb_c"]) or int(pp.get("mbps", 0)) <= 0:
				bad["ports"].append(id)
			if pp.has("poe_out"):
				for s in (pp["poe_out"] as Dictionary).get("std", []) as Array:
					if not NetPoe.STD.has(str(s)):
						bad["ports"].append(id)
		var ins: Array = d.get("power_in", []) as Array
		if ins.is_empty() and not bool(d.get("antenna_only", false)):
			bad["power"].append(id)
		for i in ins:
			var ii := i as Dictionary
			if not (str(ii.get("via", "")) in NetCatalog.VIA):
				bad["via"].append(id)
			if str(ii.get("via", "")) == "poe":
				if NetCatalog.port(d, str(ii.get("port", ""))).is_empty():
					bad["via"].append(id)
			elif str(ii.get("adapter", "")) != "" and not NetCatalog.ADAPTERS.has(str(ii["adapter"])):
				bad["adapter"].append(id)
		var w: Dictionary = d.get("watts", {}) as Dictionary
		if not (float(w.get("idle", -1)) <= float(w.get("typ", -1)) and float(w.get("typ", -1)) <= float(w.get("max", -1)) and float(w.get("idle", -1)) >= 0.0):
			bad["watts"].append(id)
		if str(d.get("source", "")) == "":
			bad["source"].append(id)
		for v in d.get("verify", []) as Array:
			if not d.has(str(v)):
				bad["verify"].append(id)
		if float(d.get("cost_usd", -1.0)) < 0.0:
			bad["cost"].append(id)
	for k in bad:
		_ok((bad[k] as Array).is_empty(), "every row has a good %s %s" % [k, str(bad[k])])
	var lite := NetCatalog.row("ui_usw_lite_8_poe")
	_near(float(lite.get("poe_budget_w", 0.0)), 52.0, 0.01, "Lite 8 PoE budget 52 W")
	_ok(NetCatalog.port(lite, "p1").has("poe_out") and not NetCatalog.port(lite, "p5").has("poe_out"), "Lite 8 PoE: p1 PoE, p5 not")
	var g := NetCatalog.resolve("gen_switch", {"ports": 16, "poe_ports": 8})
	_ok((g["ports"] as Array).size() == 16, "gen_switch 16 ports")
	_near(float(g["poe_budget_w"]), 15.4 * 8.0, 0.01, "gen_switch PoE budget by port")
	_near(float(NetCatalog.resolve("this_computer", {"this_computer": "desktop"})["watts"]["typ"]), 90.0, 0.01, "this computer as a desktop")
	var found := NetCatalog.search("lite poe")
	_ok(found.any(func(r): return str(r["id"]) == "ui_usw_lite_8_poe") and found.size() <= 3, "search 'lite poe' (%d)" % found.size())
	_ok(NetCatalog.by_line("airMAX").size() >= 8, "airMAX rows")
	_ok(NetCatalog.poe_only(NetCatalog.row("ui_u6_plus")) and not NetCatalog.poe_only(NetCatalog.row("ui_usw_flex_mini")), "poe_only")
	_ok(NetCatalog.library_rows().size() >= 38, "library rows")
	_ok(NetCatalog.size_line(lite).contains("52 W"), "size line names the budget: " + NetCatalog.size_line(lite))


# ---------------------------------------------------------------------- PoE

func _test_poe() -> void:
	var af_pd := {"std": ["af", "at"], "v": [44.0, 57.0]}
	var at_pd := {"std": ["at"], "v": [50.0, 57.0]}
	var p24_pd := {"std": ["passive24"], "v": [24.0, 27.0]}
	var both_pd := {"std": ["passive24", "af"], "v": [24.0, 57.0]}
	var c := NetPoe.compat(["af", "at"], af_pd, 9.0, 30.0)
	_ok(bool(c["powered"]) and str(c["std"]) == "at", "af/at port powers an af/at PD on at")
	c = NetPoe.compat(["af"], at_pd, 21.0, 15.4)
	_ok(not bool(c["powered"]) and str(c["code"]) == "poe_port_max", "af port can't power a PoE+ device")
	c = NetPoe.compat(["af", "at"], at_pd, 21.0, 30.0)
	_ok(bool(c["powered"]), "at port powers U7 Pro at 21 W")
	c = NetPoe.compat(["af", "at"], at_pd, 27.0, 30.0)
	_ok(str(c["code"]) == "poe_port_max", "27 W is past PoE+'s 25.5 W at the device")
	c = NetPoe.compat(["af", "at"], p24_pd, 6.0, 30.0)
	_ok(not bool(c["powered"]) and str(c["code"]) == "poe_std_mismatch", "802.3 port won't power a passive radio")
	c = NetPoe.compat(["passive24"], p24_pd, 6.0, 12.0)
	_ok(bool(c["powered"]), "24 V passive powers airMAX")
	c = NetPoe.compat(["passive27"], p24_pd, 6.0, 13.5)
	_ok(bool(c["powered"]), "27 V passive (UISP) powers airMAX")
	c = NetPoe.compat(["passive48"], p24_pd, 6.0, 24.0)
	_ok(str(c["code"]) == "poe_overvolt", "48 V passive into a 24 V radio damages it")
	c = NetPoe.compat(["passive24"], af_pd, 6.0, 12.0)
	_ok(not bool(c["powered"]) and str(c["code"]) == "poe_std_mismatch", "24 V passive into an 802.3 device")
	c = NetPoe.compat(["passive24"], {}, 0.0, 12.0)
	_ok(str(c["code"]) == "poe_passive_into_plain" and str(c["level"]) == "error", "passive PoE into a plain device is an error")
	c = NetPoe.compat(["af"], {}, 0.0, 15.4)
	_ok(bool(c["ok"]) and not bool(c["powered"]), "802.3 port into a plain device: safe, no power")
	_ok(bool(NetPoe.compat(["af"], both_pd, 10.0, 15.4)["powered"]) and bool(NetPoe.compat(["passive24"], both_pd, 10.0, 24.0)["powered"]),
		"a device taking both is powered by either")
	_near(NetPoe.pd_w("af"), 12.95, 0.001, "af at the device 12.95 W")
	_near(NetPoe.pse_w("at"), 30.0, 0.001, "at at the PSE 30 W")
	# Hand-worked: 12.95 W at 50.5 V → 0.2564 A; 100 m × 0.084 ohm/m = 8.4 ohm; I²R = 0.552 W.
	_near(NetPoe.cable_loss_w("af", 12.95, 100.0), 0.5524, 0.001, "PoE cable loss over 100 m")
	# 6 W at 24 V → 0.25 A; 30 m × 0.084 = 2.52 ohm; I²R = 0.1575 W.
	_near(NetPoe.cable_loss_w("passive24", 6.0, 30.0), 0.1575, 0.0005, "passive 24 V loss over 30 m")


# --------------------------------------------------------------------- spec

func _test_spec() -> void:
	var s := NetSpec.empty()
	var a := NetSpec.add_device(s, "ui_usw_flex_mini", "Mini")
	var b := NetSpec.add_device(s, "gen_rpi5", "Pi")
	_ok(not bool(NetSpec.connect_devices(s, a, a)["ok"]), "no link to itself")
	var r := NetSpec.connect_devices(s, a, b)
	_ok(bool(r["ok"]), "joined a switch and a Pi")
	_ok(not bool(NetSpec.connect_devices(s, a, b)["ok"]), "no second link between the same two")
	var k1 := NetSpec.key_of(s)
	s["layout"]["diagram"][a] = [10.0, 20.0]
	NetSpec.device(s, a)["label"] = "Renamed"
	_ok(NetSpec.key_of(s) == k1, "key ignores layout and labels")
	var round := JSON.parse_string(JSON.stringify(s)) as Dictionary
	_ok(NetSpec.key_of(round) == k1, "key survives a JSON round trip")
	NetSpec.remove_device(s, b)
	_ok((s["links"] as Array).is_empty() and NetSpec.device(s, b).is_empty(), "removing a device removes its links")
	# Ports: a PoE device goes on a PoE port; a plain one on a plain port.
	var s2 := NetSpec.empty()
	var sw := NetSpec.add_device(s2, "ui_usw_lite_8_poe")
	var ap := NetSpec.add_device(s2, "ui_u6_plus")
	var pi := NetSpec.add_device(s2, "gen_rpi5")
	var l1 := NetSpec.link(s2, str(NetSpec.connect_devices(s2, sw, ap)["uid"]))
	var l2 := NetSpec.link(s2, str(NetSpec.connect_devices(s2, sw, pi)["uid"]))
	_ok(str(l1["a"]["port"]) in ["p1", "p2", "p3", "p4"], "AP on a PoE port (%s)" % l1["a"]["port"])
	_ok(str(l2["a"]["port"]) in ["p5", "p6", "p7", "p8"], "Pi on a plain port (%s)" % l2["a"]["port"])
	var s3 := NetSpec.empty()
	var up := NetSpec.add_device(s3, "gen_lte_modem")
	var er := NetSpec.add_device(s3, "ui_er_x")
	var l3 := NetSpec.link(s3, str(NetSpec.connect_devices(s3, up, er)["uid"]))
	_ok(str(l3["b"]["port"]) == "eth0", "the modem goes into the router's WAN port")
	var s4 := NetSpec.empty()
	var x := NetSpec.add_device(s4, "ui_ux", "", {}, [0.0, 0.0])
	var bd := NetSpec.add_device(s4, "esp_board", "", {}, [20.0, 0.0])
	var l4 := NetSpec.link(s4, str(NetSpec.connect_devices(s4, x, bd)["uid"]))
	_ok(str(l4["kind"]) == "wifi" and absf(float(l4["length_m"]) - 20.0) < 0.01, "a board joins Wi-Fi, length = distance")


# ------------------------------------------------------------- basic solve

func _basic() -> Dictionary:
	var s := NetSpec.empty("Basic")
	var up := NetSpec.add_device(s, "gen_starlink_std", "Starlink")
	var sw := NetSpec.add_device(s, "ui_usw_lite_8_poe", "Main switch")
	var ap := NetSpec.add_device(s, "ui_u6_plus", "AP")
	var srv := NetSpec.add_device(s, "gen_mini_pc_n100", "HA server")
	var bd := NetSpec.add_device(s, "esp_board", "Pump board")
	NetSpec.connect_devices(s, up, sw)
	var l := NetSpec.connect_devices(s, sw, ap)
	NetSpec.link(s, str(l["uid"]))["length_m"] = 20.0
	NetSpec.connect_devices(s, sw, srv)
	NetSpec.connect_devices(s, ap, bd, "wifi")
	return {"spec": s, "up": up, "sw": sw, "ap": ap, "srv": srv, "bd": bd}


func _test_solve_basic() -> void:
	var b := _basic()
	var d := NetSolve.solve(b["spec"])
	var devs: Dictionary = d["devices"]
	var ap: Dictionary = devs[b["ap"]]
	_ok(bool(ap["powered"]) and str(ap["power"]["via"]) == "poe" and str(ap["power"]["source"]) == b["sw"], "AP powered over PoE by the switch")
	_ok(int(ap["depth"]) == 1 and int(devs[b["sw"]]["depth"]) == 0, "PoE depth")
	_ok(_errors(d).is_empty(), "a sound design has no errors %s" % str(_errors(d)))
	var loss := NetPoe.cable_loss_w("at", 9.0, 20.0)
	_near(float(d["pse"][b["sw"]]["used_w"]), 9.0 + loss, 0.001, "PSE used = AP max + cable loss")
	var paths: Dictionary = d["paths"]
	_ok(bool(paths[b["bd"]]["server"]) and bool(paths[b["bd"]]["internet"]), "the board reaches the server and the internet")
	_ok(int(paths[b["bd"]]["hops"]) == 3, "board → AP → switch → server = 3 hops (%d)" % int(paths[b["bd"]]["hops"]))
	# Wall draw by hand: every wall-powered device's load ÷ its adapter's efficiency.
	var loss_typ := NetPoe.cable_loss_w("at", 6.0, 20.0)
	var want := 60.0 / 0.88 + (4.5 + 6.0 + loss_typ) / 0.88 + 9.0 / 0.86 + 0.7 / 0.82
	_near(float(d["totals"]["w_typ"]), want, 0.001, "network wall draw")
	_near(float(d["totals"]["kwh_day"]), want * 24.0 / 1000.0, 0.0001, "kWh a day")
	var spof: Array = d["spof"]
	var sw_spof := false
	for s in spof:
		if str(s["uid"]) == b["sw"] and b["bd"] in (s["loses"] as Array):
			sw_spof = true
	_ok(sw_spof, "the switch is a single point of failure for the board")
	var bom: Dictionary = d["bom"]
	var devices_usd := 349.0 + 109.0 + 129.0 + 180.0 + 12.0
	var cable_usd := ceilf(2.0 + 20.0 + 2.0) * 0.6 + 6.0 * NetCatalog.PLUG_USD
	_near(float(bom["total_usd"]), devices_usd + cable_usd, 0.001, "build list total")
	_near(float(d["totals"]["usd"]), float(bom["total_usd"]), 0.001, "totals carry the build list")
	_ok("energy" in _codes(d) and "spof" in _codes(d), "energy and spof info")


func _test_cascade() -> void:
	var s := NetSpec.empty()
	var sw := NetSpec.add_device(s, "ui_usw_lite_8_poe")
	var fl := NetSpec.add_device(s, "ui_usw_flex", "Flex")
	var a1 := NetSpec.add_device(s, "ui_u6_plus", "AP 1")
	var a2 := NetSpec.add_device(s, "ui_u6_plus", "AP 2")
	NetSpec.connect_devices(s, sw, fl, "ethernet", {"b": "p1"})
	NetSpec.connect_devices(s, fl, a1)
	NetSpec.connect_devices(s, fl, a2)
	var d := NetSolve.solve(s)
	var devs: Dictionary = d["devices"]
	_ok(bool(devs[fl]["powered"]) and str(devs[fl]["power"]["source"]) == sw, "Flex powered by PoE from the Lite 8")
	_ok(bool(devs[a1]["powered"]) and int(devs[a1]["depth"]) == 2, "APs powered by the Flex (depth 2)")
	_near(float(d["pse"][fl]["budget_w"]), 25.5 - 5.0, 0.001, "Flex budget follows its PoE+ input")
	_near(float(devs[fl]["load"]["max"]), 5.0 + 9.0 + 9.0 + 2.0 * NetPoe.cable_loss_w("af", 9.0, 2.0), 0.001, "Flex load includes what it passes on")
	_ok(_errors(d).is_empty(), "two APs fit %s" % str(_errors(d)))
	var a3 := NetSpec.add_device(s, "ui_u6_plus", "AP 3")
	NetSpec.connect_devices(s, fl, a3)
	d = NetSolve.solve(s)
	_ok("poe_budget" in _codes(d) and "poe_port_max" in _codes(d), "a third AP blows the Flex's budget and its port %s" % str(_codes(d)))
	# The cascade only powers through a powered PSE.
	var s2 := NetSpec.empty()
	var fl2 := NetSpec.add_device(s2, "ui_usw_flex", "Flex", {"power_choice": 0})
	var a4 := NetSpec.add_device(s2, "ui_u6_plus", "AP")
	NetSpec.connect_devices(s2, fl2, a4)
	var d2 := NetSolve.solve(s2)
	_ok(not bool(d2["devices"][fl2]["powered"]) and not bool(d2["devices"][a4]["powered"]), "an unpowered Flex powers nothing")


# ------------------------------------------------------------------- checks

func _test_checks() -> void:
	var base := _basic()
	var clean_codes := _codes(NetSolve.solve(base["spec"]))
	for code in ["poe_budget", "poe_port_max", "poe_std_mismatch", "poe_passive_into_plain", "poe_overvolt", "ethernet_100m",
			"ports_full", "no_power_path", "adapter_missing", "no_uplink", "ha_unreachable", "esp_24ghz", "wifi_far",
			"ptp_unpaired", "ptp_range", "double_nat", "two_dhcp", "speed_bottleneck", "indoor_outdoors", "outdoor_cable"]:
		_ok(not (code in clean_codes), "clean design has no %s" % code)
	var f := {}
	var s := NetSpec.empty()
	var sw := NetSpec.add_device(s, "ui_usw_lite_8_poe")
	for i in 4:
		NetSpec.connect_devices(s, sw, NetSpec.add_device(s, "ui_u7_pro"))
	f["poe_budget"] = s
	s = NetSpec.empty()
	var flex := NetSpec.add_device(s, "ui_usw_flex", "Flex", {"power_choice": 1})
	NetSpec.connect_devices(s, flex, NetSpec.add_device(s, "ui_u7_pro"))
	f["poe_port_max"] = s
	s = NetSpec.empty()
	sw = NetSpec.add_device(s, "ui_usw_lite_8_poe")
	NetSpec.connect_devices(s, sw, NetSpec.add_device(s, "ui_lbe_5ac_gen2"), "ethernet", {"a": "p1"})
	f["poe_std_mismatch"] = s
	s = NetSpec.empty()
	var er := NetSpec.add_device(s, "ui_er_x")
	NetSpec.connect_devices(s, er, NetSpec.add_device(s, "gen_laptop"), "ethernet", {"a": "eth4"})
	f["poe_passive_into_plain"] = s
	s = NetSpec.empty()
	var g48 := NetSpec.add_device(s, "gen_switch", "", {"ports": 5, "poe_ports": 5, "poe_std": ["passive48"], "budget_w": 60.0})
	NetSpec.connect_devices(s, g48, NetSpec.add_device(s, "ui_lbe_5ac_gen2"), "ethernet", {"a": "p1"})
	f["poe_overvolt"] = s
	s = NetSpec.empty()
	sw = NetSpec.add_device(s, "ui_usw_flex_mini")
	var lk := NetSpec.connect_devices(s, sw, NetSpec.add_device(s, "gen_rpi5"))
	NetSpec.link(s, str(lk["uid"]))["length_m"] = 112.0
	f["ethernet_100m"] = s
	s = NetSpec.empty()
	sw = NetSpec.add_device(s, "ui_usw_flex_mini")
	for i in 6:
		var dv := NetSpec.add_device(s, "gen_rpi5")
		(s["links"] as Array).append({"uid": "x%d" % i, "a": {"dev": sw, "port": "p%d" % (i % 5 + 1)}, "b": {"dev": dv, "port": "eth0"},
			"kind": "ethernet", "length_m": 2.0, "outdoor": false, "cable": "gen_cat6_indoor"})
	f["ports_full"] = s
	s = NetSpec.empty()
	NetSpec.add_device(s, "ui_u6_plus")
	f["no_power_path"] = s
	s = NetSpec.empty()
	NetSpec.add_device(s, "ui_er_x", "", {"adapter_have": false})
	f["adapter_missing"] = s
	f["no_uplink"] = f["adapter_missing"]
	s = NetSpec.empty()
	NetSpec.add_device(s, "gen_rpi5", "Server")
	var ux := NetSpec.add_device(s, "ui_ux")
	NetSpec.connect_devices(s, ux, NetSpec.add_device(s, "esp_board"), "wifi")
	f["ha_unreachable"] = s
	s = NetSpec.empty()
	sw = NetSpec.add_device(s, "ui_usw_lite_8_poe")
	var ap5 := NetSpec.add_device(s, "ui_u6_plus", "5 GHz AP", {"ap_bands": ["5"]})
	NetSpec.connect_devices(s, sw, ap5)
	NetSpec.connect_devices(s, ap5, NetSpec.add_device(s, "esp_board"), "wifi")
	f["esp_24ghz"] = s
	s = NetSpec.empty()
	var uxf := NetSpec.add_device(s, "ui_ux", "", {}, [0.0, 0.0])
	NetSpec.connect_devices(s, uxf, NetSpec.add_device(s, "esp_board", "", {}, [48.0, 0.0]), "wifi")
	f["wifi_far"] = s
	s = NetSpec.empty()
	var inj := NetSpec.add_device(s, "ui_poe_24_24w")
	NetSpec.connect_devices(s, inj, NetSpec.add_device(s, "ui_lbe_5ac_gen2"))
	f["ptp_unpaired"] = s
	s = NetSpec.empty()
	var r1 := NetSpec.add_device(s, "ui_lbe_5ac_gen2", "", {}, [0.0, 0.0])
	var r2 := NetSpec.add_device(s, "ui_lbe_5ac_gen2", "", {}, [20000.0, 0.0])
	NetSpec.connect_devices(s, r1, r2)
	f["ptp_range"] = s
	s = NetSpec.empty()
	var st := NetSpec.add_device(s, "gen_starlink_std")
	NetSpec.connect_devices(s, st, NetSpec.add_device(s, "gen_router"))
	f["double_nat"] = s
	f["two_dhcp"] = s
	s = NetSpec.empty()
	sw = NetSpec.add_device(s, "ui_usw_flex_mini")
	var inj2 := NetSpec.add_device(s, "ui_poe_24_12w")
	var loco := NetSpec.add_device(s, "ui_loco5ac")
	NetSpec.connect_devices(s, sw, inj2)
	NetSpec.connect_devices(s, inj2, loco)
	f["speed_bottleneck"] = s
	s = NetSpec.empty()
	NetSpec.add_device(s, "ui_usw_lite_8_poe", "", {"placed_outdoor": true})
	f["indoor_outdoors"] = s
	s = NetSpec.empty()
	sw = NetSpec.add_device(s, "ui_usw_lite_8_poe")
	NetSpec.connect_devices(s, sw, NetSpec.add_device(s, "ui_u6_mesh"))
	f["outdoor_cable"] = s
	for code in f:
		var d := NetSolve.solve(f[code])
		_ok(code in _codes(d), "%s fires %s" % [code, str(_codes(d))])
	var c0: Dictionary = (NetSolve.solve(f["poe_budget"])["checks"] as Array)[0]
	_ok(str(c0["level"]) == "error" and str(c0["why"]) != "" and not (c0["fix"] as Dictionary).is_empty(), "checks carry a why and a fix, errors first")


# -------------------------------------------------------------- auto-design

func _auto_case(name: String, needs: Dictionary) -> Dictionary:
	var p1 := NetAuto.propose(needs)
	var p2 := NetAuto.propose(needs)
	_ok(JSON.stringify(p1["spec"]) == JSON.stringify(p2["spec"]), "%s: deterministic" % name)
	var errs: Array = []
	for c in p1["checks"] as Array:
		if str(c["level"]) == "error":
			errs.append("%s: %s" % [c["code"], c["text"]])
	_ok(errs.is_empty(), "%s: no errors after propose %s" % [name, str(errs)])
	_ok((p1["reasons"] as Array).size() > 0, "%s: explained" % name)
	return p1


func _test_auto() -> void:
	var p := _auto_case("Starlink + 3 boards", {"uplink": "gen_starlink_std", "prefer": "unifi",
		"things": [{"kind": "server"}, {"kind": "board"}, {"kind": "board"}, {"kind": "board"}]})
	var d := NetSolve.solve(p["spec"])
	var boards_ok := true
	for uid in d["devices"]:
		if str(d["devices"][uid]["row"]["class"]) == "board" and not bool(d["paths"][uid]["server"]):
			boards_ok = false
	_ok(boards_ok, "Starlink case: every board reaches the server")
	_ok(not ("double_nat" in _codes(d)), "Starlink case: one router only")
	p = _auto_case("LTE + cameras + far boards", {"uplink": "gen_lte_modem", "prefer": "unifi", "base_pos": [0.0, 0.0],
		"things": [{"kind": "server", "pos": [2.0, 0.0]}, {"kind": "camera", "pos": [10.0, 5.0]}, {"kind": "camera", "pos": [-12.0, 4.0]},
			{"kind": "board", "pos": [70.0, 0.0]}, {"kind": "board", "pos": [0.0, 75.0]}]})
	var aps := 0
	for dv in p["spec"]["devices"] as Array:
		if str(dv["model"]) == "ui_u6_mesh":
			aps += 1
	_ok(aps == 2, "two far boards get an access point each (%d)" % aps)
	_ok(str(_find_model(p["spec"], ["ui_usw_lite_8_poe"])) != "", "PoE switch picked for cameras and APs")
	p = _auto_case("a 150 m run", {"uplink": "", "prefer": "generic", "base_pos": [0.0, 0.0],
		"things": [{"kind": "server", "pos": [150.0, 0.0]}]})
	_ok(_find_model(p["spec"], ["gen_switch"]) != "", "a switch is added midway on a long run")
	p = _auto_case("UISP line", {"uplink": "gen_fiber_ont", "prefer": "uisp", "things": [{"kind": "server"}, {"kind": "camera"}]})
	_ok(_find_model(p["spec"], ["ui_er_x"]) != "", "UISP line uses an EdgeRouter")


func _find_model(spec: Dictionary, models: Array) -> String:
	for dv in spec["devices"] as Array:
		if str(dv["model"]) in models:
			return str(dv["uid"])
	return ""


func _fix_all(spec: Dictionary, code: String) -> bool:
	for _i in 6:
		var d := NetSolve.solve(spec)
		var target := {}
		for c in d["checks"] as Array:
			if str(c["code"]) == code:
				target = c
				break
		if target.is_empty():
			return true
		if not bool(NetAuto.fix(spec, target)["applied"]):
			return false
	return not (code in _codes(NetSolve.solve(spec)))


func _test_fixes() -> void:
	var s := NetSpec.empty()
	var sw := NetSpec.add_device(s, "ui_usw_lite_8_poe")
	var lb := NetSpec.add_device(s, "ui_lbe_5ac_gen2")
	NetSpec.connect_devices(s, sw, lb, "ethernet", {"a": "p1"})
	_ok(_fix_all(s, "poe_std_mismatch"), "fix: airMAX on an 802.3 switch gets an adapter")
	_ok(bool(NetSolve.solve(s)["devices"][lb]["powered"]), "the LiteBeam is powered after the fix")
	s = NetSpec.empty()
	sw = NetSpec.add_device(s, "ui_usw_lite_8_poe")
	for i in 4:
		NetSpec.connect_devices(s, sw, NetSpec.add_device(s, "ui_u7_pro"))
	_ok(_fix_all(s, "poe_budget"), "fix: a bigger switch for 4 × U7 Pro")
	s = NetSpec.empty()
	sw = NetSpec.add_device(s, "ui_usw_lite_8_poe")
	var ap5 := NetSpec.add_device(s, "ui_u6_plus", "", {"ap_bands": ["5"]})
	NetSpec.connect_devices(s, sw, ap5)
	NetSpec.connect_devices(s, ap5, NetSpec.add_device(s, "esp_board"), "wifi")
	_ok(_fix_all(s, "esp_24ghz"), "fix: 2.4 GHz turned on")
	s = NetSpec.empty()
	var er := NetSpec.add_device(s, "ui_er_x")
	NetSpec.connect_devices(s, er, NetSpec.add_device(s, "gen_laptop"), "ethernet", {"a": "eth4"})
	_ok(_fix_all(s, "poe_passive_into_plain"), "fix: the laptop moved off the passive PoE port")
	s = NetSpec.empty()
	sw = NetSpec.add_device(s, "ui_usw_flex_mini")
	var lk := NetSpec.connect_devices(s, sw, NetSpec.add_device(s, "gen_rpi5"))
	NetSpec.link(s, str(lk["uid"]))["length_m"] = 160.0
	_ok(_fix_all(s, "ethernet_100m"), "fix: a switch midway on a 160 m run")
	s = NetSpec.empty()
	NetSpec.add_device(s, "ui_er_x", "", {"adapter_have": false})
	_ok(_fix_all(s, "adapter_missing"), "fix: the adapter goes on the build list")
	var bom: Dictionary = NetSolve.solve(s)["bom"]
	var has_ad := false
	for ln in bom["lines"] as Array:
		if str(ln["kind"]) == "adapter":
			has_ad = true
	_ok(has_ad, "the build list has the adapter")


func _test_cache() -> void:
	NetSolve.clear_cache()
	var b := _basic()
	var n0 := NetSolve.solves
	NetSolve.solve(b["spec"])
	NetSolve.solve(b["spec"])
	_ok(NetSolve.solves == n0 + 1, "a second solve of the same design is cached")
	b["spec"]["layout"]["diagram"]["d1"] = [5.0, 5.0]
	NetSolve.solve(b["spec"])
	_ok(NetSolve.solves == n0 + 1, "moving a box on the diagram does not re-solve")
