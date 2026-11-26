class_name NetAuto
extends RefCounted
## Designs a network from what has to be connected, and applies the checks'
## fixes (plans/NETWORK_DESIGNER_PLAN.md §3). Deterministic: no RNG, every
## choice in a fixed order, every step explained in a plain reason.
##
## propose(needs) → {spec, reasons: [text], checks}
##   needs = {uplink: model id | "",
##            prefer: "unifi" | "uisp" | "generic",
##            base_pos: [x, z] (where the router sits, optional),
##            things: [{kind board | server | computer | this_computer | camera,
##                      model?, label?, pos? [x, z], wired?, opts?}]}
## fix(spec, check) → {applied, reason}   (changes `spec` in place)
##
## Pure and autoload-free.

const MAX_FIX_ROUNDS := 12
## PoE headroom a picked switch must leave (20 %: devices peak, cables lose).
const POE_HEADROOM := 1.2
## Runs past this get a switch midway (Ethernet's limit is 100 m; leave slack).
const LONG_RUN_M := 90.0

const DEFAULT_MODEL := {
	"board": "esp_board", "server": "gen_mini_pc_n100", "computer": "gen_laptop",
	"this_computer": "this_computer", "camera": "gen_ip_camera",
}
const WIRED_DEFAULT := {"board": false, "server": true, "computer": false, "this_computer": true, "camera": true}
const GATEWAY_FOR := {"unifi": "ui_ucg_ultra", "uisp": "ui_er_x", "generic": "gen_router"}
const SWITCHES_FOR := {
	"unifi": ["ui_usw_flex_mini", "ui_usw_lite_8_poe"],
	"uisp": ["ui_uisp_s_plus", "ui_uisp_s"],
	"generic": [],
}
const AP_FOR := {"unifi": "ui_u6_mesh", "uisp": "ui_u6_mesh", "generic": "gen_ap_wifi6"}
const INDOOR_AP_FOR := {"unifi": "ui_u6_plus", "uisp": "ui_u6_plus", "generic": "gen_ap_wifi6"}


static func propose(needs: Dictionary) -> Dictionary:
	var prefer := str(needs.get("prefer", "unifi"))
	if not GATEWAY_FOR.has(prefer):
		prefer = "generic"
	var spec := NetSpec.empty(str(needs.get("name", "Camp network")))
	var reasons: Array = []
	var base: Variant = needs.get("base_pos", null)
	# 1. Uplink and router.
	var uplink := ""
	var up_model := str(needs.get("uplink", ""))
	if up_model != "" and NetCatalog.has(up_model):
		uplink = NetSpec.add_device(spec, up_model, "", {}, base)
		spec["uplink_hint"] = up_model
	var router := ""
	var up_row := NetCatalog.row(up_model)
	if uplink != "" and bool(up_row.get("routes", false)) and (up_row.get("ports", []) as Array).size() > 0:
		router = uplink
		reasons.append("%s has its own router, so no second router (two in a row confuse port forwarding)." % str(up_row.get("name", "")))
	else:
		var gw := str(GATEWAY_FOR[prefer])
		router = NetSpec.add_device(spec, gw, "Router", {}, base)
		if uplink != "":
			var kind := "ethernet" if (up_row.get("ports", []) as Array).size() > 0 else "usb"
			NetSpec.connect_devices(spec, uplink, router, kind)
			if kind == "usb":
				reasons.append("%s has no Ethernet port of its own; it joins the router through its Ethernet adapter." % str(up_row.get("name", "")))
			if bool(up_row.get("routes", false)):
				NetSpec.set_opt(spec, uplink, "bridge", true)
				reasons.append("Put %s in bypass mode so only one router hands out addresses." % str(up_row.get("name", "")))
		reasons.append("Picked %s as the router: it hands out addresses on the camp network." % str(NetCatalog.row(gw).get("name", gw)))
	# 2. The things to connect.
	var things: Array = []
	var per_kind := {}
	for t in needs.get("things", []) as Array:
		var td := t as Dictionary
		var kind := str(td.get("kind", "board"))
		var model := str(td.get("model", DEFAULT_MODEL.get(kind, "esp_board")))
		if not NetCatalog.has(model):
			continue
		per_kind[kind] = int(per_kind.get(kind, 0)) + 1
		var label := str(td.get("label", "%s %d" % [UiText.from_id(kind), int(per_kind[kind])]))
		if kind == "this_computer" and not td.has("label"):
			label = "This computer"
		var uid := NetSpec.add_device(spec, model, label, td.get("opts", {}) as Dictionary, td.get("pos", null))
		var row := NetCatalog.resolve(model, td.get("opts", {}) as Dictionary)
		var wired := bool(td.get("wired", WIRED_DEFAULT.get(kind, true)))
		if (row.get("ports", []) as Array).is_empty():
			wired = false
		things.append({"uid": uid, "row": row, "wired": wired, "pos": td.get("pos", null)})
	# 3. Wi-Fi for the wireless ones.
	var wifi_clients: Array = []
	for t in things:
		if not bool(t["wired"]):
			wifi_clients.append(t)
	var wired_eps: Array = []
	for t in things:
		if bool(t["wired"]):
			wired_eps.append(t["uid"])
	if not wifi_clients.is_empty():
		var hub := ""
		for cand in [router, uplink]:
			if cand == "":
				continue
			var cr := NetSpec.row_of(NetSpec.device(spec, cand))
			if NetCatalog.serves_wifi(cr) and "2.4" in (cr.get("wifi_bands", []) as Array) and not bool(NetSpec.device(spec, cand)["opts"].get("bridge", false)):
				hub = cand
				break
		var clusters: Array = _clusters(wifi_clients, base, hub != "")
		for cl in clusters:
			var members: Array = cl["members"]
			var ap := ""
			if bool(cl.get("hub", false)) and hub != "":
				ap = hub
				reasons.append("%s serves Wi-Fi itself; %s join it." % [str(NetSpec.device(spec, hub)["label"]), UiText.count(members.size(), "wireless device")])
			else:
				var outdoor: bool = (cl as Dictionary).has("pos")
				var ap_model := str((AP_FOR if outdoor else INDOOR_AP_FOR)[prefer])
				ap = NetSpec.add_device(spec, ap_model, "Access point %d" % (clusters.find(cl) + 1), {}, cl.get("pos", null))
				wired_eps.append(ap)
				var why := "Added %s for %s." % [str(NetCatalog.row(ap_model).get("name", "")), UiText.count(members.size(), "wireless device")]
				if prefer == "uisp":
					why += " UISP has no access points for phones and boards, so it is a UniFi one."
				reasons.append(why)
			for m in members:
				NetSpec.connect_devices(spec, ap, str(m["uid"]), "wifi")
	# 4. A switch, if the router runs out of ports or PoE is needed.
	var poe_need := 0.0
	var poe_n := 0
	var need_at := false
	for uid in wired_eps:
		var r := NetSpec.row_of(NetSpec.device(spec, uid))
		if NetCatalog.prefers_poe(r):
			poe_need += float((r.get("watts", {}) as Dictionary).get("max", 0.0))
			poe_n += 1
			if NetPoe.min_ieee(NetCatalog.poe_input(r).get("std", [])) == "at":
				need_at = true
	var router_free := 0
	for p in NetSpec.free_ports(spec, router):
		if str((p as Dictionary).get("role", "")) in ["lan", "uplink"] and str((p as Dictionary).get("kind", "")) == "rj45":
			router_free += 1
	var hub_dev := router
	if wired_eps.size() > 0 and (wired_eps.size() > router_free or poe_n > 0):
		var sw := _pick_switch(prefer, wired_eps.size() + 2, poe_need, poe_n, need_at)
		var sw_uid := NetSpec.add_device(spec, str(sw["model"]), "Main switch", sw["opts"], base)
		NetSpec.connect_devices(spec, router, sw_uid, "ethernet")
		hub_dev = sw_uid
		var r2 := NetSpec.row_of(NetSpec.device(spec, sw_uid))
		var txt := "Picked %s: %s" % [str(r2.get("name", "")), UiText.count(wired_eps.size(), "cable")]
		if poe_n > 0:
			txt += ", %s asking %s of its %s PoE budget" % [UiText.count(poe_n, "PoE device"), UiText.num(poe_need, "W"), UiText.num(float(r2.get("poe_budget_w", 0.0)), "W")]
		reasons.append(txt + ".")
	for uid in wired_eps:
		var res := NetSpec.connect_devices(spec, hub_dev, uid, "ethernet")
		if not bool(res["ok"]):
			reasons.append(str(res["why"]))
	# 5. Let the checks finish the job.
	var rounds := 0
	while rounds < MAX_FIX_ROUNDS:
		rounds += 1
		var d := NetSolve.solve(spec)
		var applied := false
		for c in d["checks"] as Array:
			var cd := c as Dictionary
			if str(cd["level"]) != "error" or (cd.get("fix", {}) as Dictionary).is_empty():
				continue
			var f := fix(spec, cd)
			if bool(f["applied"]):
				reasons.append(str(f["reason"]))
				applied = true
				break
		if not applied:
			break
	var final := NetSolve.solve(spec)
	return {"spec": spec, "reasons": reasons, "checks": final["checks"]}


## Group wireless devices round access points. With no positions, one group
## (served by the hub when there is one). With positions: greedy, in uid order,
## each group = the devices within WIFI_RULE_M of the first unassigned one,
## its AP at their middle.
static func _clusters(clients: Array, base: Variant, have_hub: bool) -> Array:
	var with_pos: Array = []
	var without: Array = []
	for c in clients:
		var p: Variant = c.get("pos", null)
		if p is Array and (p as Array).size() >= 2:
			with_pos.append(c)
		else:
			without.append(c)
	var out: Array = []
	var near_hub: Array = []
	if have_hub and base is Array:
		var bp := Vector2(float(base[0]), float(base[1]))
		var rest: Array = []
		for c in with_pos:
			if Vector2(float(c["pos"][0]), float(c["pos"][1])).distance_to(bp) <= NetChecks.WIFI_RULE_M:
				near_hub.append(c)
			else:
				rest.append(c)
		with_pos = rest
	elif have_hub:
		near_hub = with_pos
		with_pos = []
	near_hub.append_array(without)
	if not near_hub.is_empty():
		if have_hub:
			out.append({"hub": true, "members": near_hub})
		else:
			out.append({"members": near_hub})
	var left := with_pos.duplicate()
	while not left.is_empty():
		var first: Dictionary = left[0]
		var sp := Vector2(float(first["pos"][0]), float(first["pos"][1]))
		var group: Array = []
		var keep: Array = []
		for c in left:
			if Vector2(float(c["pos"][0]), float(c["pos"][1])).distance_to(sp) <= NetChecks.WIFI_RULE_M:
				group.append(c)
			else:
				keep.append(c)
		var mid := Vector2.ZERO
		for c in group:
			mid += Vector2(float(c["pos"][0]), float(c["pos"][1]))
		mid /= float(group.size())
		out.append({"members": group, "pos": [snappedf(mid.x, 0.1), snappedf(mid.y, 0.1)]})
		left = keep
	return out


## The cheapest switch in the preferred line that has the ports and the PoE,
## else a generic one sized to fit. → {model, opts}
static func _pick_switch(prefer: String, ports_needed: int, poe_need: float, poe_n: int, need_at: bool) -> Dictionary:
	var cands: Array = []
	for m in SWITCHES_FOR.get(prefer, []) as Array:
		cands.append(NetCatalog.row(str(m)))
	cands.sort_custom(func(a, b): return float(a.get("cost_usd", 0.0)) < float(b.get("cost_usd", 0.0)))
	for r in cands:
		var rd := r as Dictionary
		var ports: Array = rd.get("ports", []) as Array
		var rj := 0
		var poe_ports := 0
		var at_ok := false
		var ieee := false
		for p in ports:
			var pp := p as Dictionary
			if str(pp.get("kind", "")) == "rj45":
				rj += 1
			if pp.has("poe_out"):
				poe_ports += 1
				var st: Array = (pp["poe_out"] as Dictionary).get("std", []) as Array
				if NetPoe.best_ieee(st) != "":
					ieee = true
				if "at" in st:
					at_ok = true
		if rj < ports_needed:
			continue
		if poe_n > 0:
			if not ieee or poe_ports < poe_n or float(rd.get("poe_budget_w", 0.0)) < poe_need * POE_HEADROOM:
				continue
			if need_at and not at_ok:
				continue
		return {"model": str(rd["id"]), "opts": {}}
	var n := 5
	for s in [5, 8, 16, 24]:
		n = int(s)
		if n >= ports_needed:
			break
	var opts := {"ports": n}
	if poe_n > 0:
		opts["poe_ports"] = mini(maxi(poe_n, 4), n)
		opts["poe_std"] = ["af", "at"]
		opts["budget_w"] = ceilf(poe_need * POE_HEADROOM / 10.0) * 10.0
	return {"model": "gen_switch", "opts": opts}


static func fix(spec: Dictionary, check: Dictionary) -> Dictionary:
	var f: Dictionary = check.get("fix", {}) as Dictionary
	var args: Dictionary = f.get("args", {}) as Dictionary
	match str(f.get("kind", "")):
		"add_injector":
			return _splice_power(spec, str(args.get("dev", "")), str(args.get("link", "")), false)
		"add_instant":
			return _splice_power(spec, str(args.get("dev", "")), str(args.get("link", "")), true)
		"swap_switch":
			return _swap_switch(spec, str(args.get("dev", "")))
		"mid_switch":
			return _mid_switch(spec, str(args.get("link", "")))
		"enable_24":
			var dev := str(args.get("dev", ""))
			NetSpec.set_opt(spec, dev, "ap_bands", null)
			return {"applied": true, "reason": "Turned on 2.4 GHz on %s so the boards can join." % str(NetSpec.device(spec, dev).get("label", ""))}
		"add_adapter":
			var d2 := str(args.get("dev", ""))
			NetSpec.set_opt(spec, d2, "adapter_in_bom", true)
			return {"applied": true, "reason": "Added a power adapter for %s to the build list." % str(NetSpec.device(spec, d2).get("label", ""))}
		"bridge":
			var d3 := str(args.get("dev", ""))
			NetSpec.set_opt(spec, d3, "bridge", true)
			return {"applied": true, "reason": "Put %s in bridge mode so one router hands out addresses." % str(NetSpec.device(spec, d3).get("label", ""))}
		"move_port":
			return _move_port(spec, str(args.get("link", "")), str(args.get("dev", "")))
	return {"applied": false, "reason": ""}


## Put an injector (or an Instant 802.3af adapter) into a device's power line.
static func _splice_power(spec: Dictionary, pd: String, link_uid: String, instant: bool) -> Dictionary:
	var dv := NetSpec.device(spec, pd)
	if dv.is_empty():
		return {"applied": false, "reason": ""}
	var r := NetSpec.row_of(dv)
	var pin := NetCatalog.poe_input(r)
	if pin.is_empty():
		# No PoE input: power it from the wall instead.
		var ins: Array = r.get("power_in", []) as Array
		for i in ins.size():
			if str((ins[i] as Dictionary).get("via", "")) != "poe":
				NetSpec.set_opt(spec, pd, "power_choice", i)
				return {"applied": true, "reason": "Powered %s from its own adapter." % str(dv["label"])}
		return {"applied": false, "reason": ""}
	var std: Array = pin.get("std", []) as Array
	var need := float((r.get("watts", {}) as Dictionary).get("max", 0.0))
	var model := ""
	if instant:
		model = "ui_ins_3af"
	elif NetPoe.min_ieee(std) != "":
		model = "ui_u_poe_af" if need <= 12.95 and NetPoe.min_ieee(std) == "af" else "ui_u_poe_at"
	elif NetPoe.passive_of(std) != "":
		model = "ui_poe_24_12w" if need <= 10.0 else "ui_poe_24_24w"
	else:
		return {"applied": false, "reason": ""}
	var l := NetSpec.link(spec, link_uid)
	if l.is_empty():
		for ll in NetSpec.links_of(spec, pd):
			var mine: Dictionary = (ll["a"] if str((ll["a"] as Dictionary)["dev"]) == pd else ll["b"]) as Dictionary
			if str(mine.get("port", "")) == str(pin.get("port", "eth0")):
				l = ll
				break
	var inj := NetSpec.add_device(spec, model, "", {}, (dv.get("place", {}) as Dictionary).get("pos", null) if instant else null)
	if l.is_empty():
		NetSpec.connect_devices(spec, inj, pd, "ethernet", {"a": "out" if instant else "poe", "b": str(pin.get("port", "eth0"))})
	else:
		var src: Dictionary = NetSpec.other_end(l, pd)
		var length := float(l.get("length_m", NetSpec.DEFAULT_PATCH_M))
		NetSpec.disconnect_link(spec, str(l["uid"]))
		var r1 := NetSpec.connect_devices(spec, str(src["dev"]), inj, "ethernet", {"a": str(src["port"]), "b": "in" if instant else "lan"})
		var r2 := NetSpec.connect_devices(spec, inj, pd, "ethernet", {"a": "out" if instant else "poe", "b": str(pin.get("port", "eth0"))})
		# The injector sits by the switch, the Instant adapter at the device.
		var far := NetSpec.link(spec, str(r2.get("uid", ""))) if not instant else NetSpec.link(spec, str(r1.get("uid", "")))
		var near := NetSpec.link(spec, str(r1.get("uid", ""))) if not instant else NetSpec.link(spec, str(r2.get("uid", "")))
		if not far.is_empty():
			far["length_m"] = length
		if not near.is_empty():
			near["length_m"] = 1.0
	var nm := str(NetCatalog.row(model).get("name", model))
	return {"applied": true, "reason": "Added a %s so %s gets the power it needs." % [nm, str(dv["label"])]}


## Swap a switch for the next one up that fits its cables and PoE.
static func _swap_switch(spec: Dictionary, uid: String) -> Dictionary:
	var dv := NetSpec.device(spec, uid)
	if dv.is_empty():
		return {"applied": false, "reason": ""}
	var r := NetSpec.row_of(dv)
	if str(r.get("class", "")) != "switch":
		return {"applied": false, "reason": ""}
	var others: Array = []
	var poe_need := 0.0
	var poe_n := 0
	var need_at := false
	var up := ""
	for l in NetSpec.links_of(spec, uid):
		if str(l.get("kind", "")) != "ethernet":
			continue
		var o := str(NetSpec.other_end(l, uid)["dev"])
		var orow := NetSpec.row_of(NetSpec.device(spec, o))
		if str(orow.get("class", "")) in ["router", "gateway", "uplink"] and up == "":
			up = o
		else:
			others.append({"dev": o, "len": float(l.get("length_m", -1.0))})
			if NetCatalog.prefers_poe(orow):
				poe_need += float((orow.get("watts", {}) as Dictionary).get("max", 0.0))
				poe_n += 1
				if NetPoe.min_ieee(NetCatalog.poe_input(orow).get("std", [])) == "at":
					need_at = true
	var prefer := "generic"
	match str(r.get("line", "")):
		"UniFi":
			prefer = "unifi"
		"UISP":
			prefer = "uisp"
	var sw := _pick_switch(prefer, others.size() + 2, poe_need, poe_n, need_at)
	if str(sw["model"]) == str(dv["model"]) and JSON.stringify(sw["opts"]) == JSON.stringify(dv["opts"]):
		sw = _pick_switch("generic", others.size() + 2, poe_need, poe_n, need_at)
		if str(sw["model"]) == str(dv["model"]) and JSON.stringify(sw["opts"]) == JSON.stringify(dv["opts"]):
			return {"applied": false, "reason": ""}
	var old_name := str(r.get("name", ""))
	for l in NetSpec.links_of(spec, uid).duplicate():
		if str(l.get("kind", "")) == "ethernet":
			NetSpec.disconnect_link(spec, str(l["uid"]))
	dv["model"] = str(sw["model"])
	dv["opts"] = (sw["opts"] as Dictionary).duplicate(true)
	if up != "":
		NetSpec.connect_devices(spec, up, uid, "ethernet")
	for o in others:
		var res := NetSpec.connect_devices(spec, uid, str(o["dev"]), "ethernet")
		if bool(res["ok"]) and float(o["len"]) > 0.0:
			NetSpec.link(spec, str(res["uid"]))["length_m"] = float(o["len"])
	var new_name := str(NetSpec.row_of(dv).get("name", ""))
	return {"applied": true, "reason": "Swapped %s for %s (enough ports and PoE)." % [old_name, new_name]}


## Split a run that is too long with a switch midway (it needs power there).
static func _mid_switch(spec: Dictionary, link_uid: String) -> Dictionary:
	var l := NetSpec.link(spec, link_uid)
	if l.is_empty():
		return {"applied": false, "reason": ""}
	var a: Dictionary = l["a"]
	var b: Dictionary = l["b"]
	var length := float(l.get("length_m", 0.0))
	var pa: Variant = (NetSpec.device(spec, str(a["dev"])).get("place", {}) as Dictionary).get("pos", null)
	var pb: Variant = (NetSpec.device(spec, str(b["dev"])).get("place", {}) as Dictionary).get("pos", null)
	var mid: Variant = null
	if pa is Array and pb is Array:
		mid = [(float(pa[0]) + float(pb[0])) * 0.5, (float(pa[1]) + float(pb[1])) * 0.5]
	var b_row := NetSpec.row_of(NetSpec.device(spec, str(b["dev"])))
	var opts := {"ports": 5}
	if NetCatalog.prefers_poe(b_row):
		opts["poe_ports"] = 1
		opts["budget_w"] = 30.0
		opts["poe_std"] = NetCatalog.poe_input(b_row).get("std", ["af", "at"])
	NetSpec.disconnect_link(spec, link_uid)
	var sw := NetSpec.add_device(spec, "gen_switch", "Midway switch", opts, mid)
	var r1 := NetSpec.connect_devices(spec, str(a["dev"]), sw, "ethernet", {"a": str(a["port"])})
	var r2 := NetSpec.connect_devices(spec, sw, str(b["dev"]), "ethernet", {"b": str(b["port"])})
	for rr in [r1, r2]:
		var ln := NetSpec.link(spec, str((rr as Dictionary).get("uid", "")))
		if not ln.is_empty():
			ln["length_m"] = length * 0.5
	return {"applied": true, "reason": "The run was %s; added a switch midway (it needs power there), or use a radio link." % UiText.num(length, "m")}


## Move a cable off a passive-PoE port onto a plain one.
static func _move_port(spec: Dictionary, link_uid: String, dev: String) -> Dictionary:
	var l := NetSpec.link(spec, link_uid)
	if l.is_empty():
		return {"applied": false, "reason": ""}
	var mine: Dictionary = (l["a"] if str((l["a"] as Dictionary)["dev"]) == dev else l["b"]) as Dictionary
	for p in NetSpec.free_ports(spec, dev):
		var pp := p as Dictionary
		if not pp.has("poe_out") and str(pp.get("kind", "")) == "rj45" and str(pp.get("role", "")) != "wan":
			mine["port"] = str(pp["id"])
			return {"applied": true, "reason": "Moved the cable to port %s, which sends no PoE." % str(pp["id"])}
	return {"applied": false, "reason": ""}


# ------------------------------------------------------------------ UISP

## A design from what UISP knows (Phase 5): every device a catalog device
## (NetCatalog.uisp_model; a stand-in keeps UISP's model name in its label),
## every data link a link (wireless between two radios = a radio link, to a
## Wi-Fi client = Wi-Fi, else a cable on the first free ports). Each device's
## place carries uisp_device_id (and uisp_model), which a share code drops.
## → {spec, devices, links, stand_ins, skipped (links that could not join)}
static func import_uisp(devs: Array, links: Array, site_name: String = "") -> Dictionary:
	var spec := NetSpec.empty("From UISP" + ((": " + site_name) if site_name != "" else ""))
	var uid_of := {}
	var stand_ins := 0
	for d in devs:
		var dr := d as Dictionary
		var m := NetCatalog.uisp_model(dr)
		var label := str(dr.get("name", ""))
		if not bool(m["exact"]):
			stand_ins += 1
			var mn := str(dr.get("model_name", dr.get("model", "")))
			if mn != "":
				label = "%s (%s)" % [label if label != "" else "Device", mn]
		var uid := NetSpec.add_device(spec, str(m["id"]), label)
		var dv := NetSpec.device(spec, uid)
		dv["place"]["uisp_device_id"] = str(dr["id"])
		dv["place"]["uisp_model"] = str(dr.get("model", ""))
		uid_of[str(dr["id"])] = uid
	var made := 0
	var skipped := 0
	for l in links:
		var lr := l as Dictionary
		var a := str(uid_of.get(str(lr.get("a_dev", "")), ""))
		var b := str(uid_of.get(str(lr.get("b_dev", "")), ""))
		if a == "" or b == "":
			skipped += 1
			continue
		var kind := ""
		if str(lr.get("type", "")) in ["wireless", "wifi", "airmax", "airfiber"]:
			var ra := NetSpec.row_of(NetSpec.device(spec, a))
			var rb := NetSpec.row_of(NetSpec.device(spec, b))
			if str(ra.get("class", "")) in NetCatalog.RADIO_LINK and str(rb.get("class", "")) in NetCatalog.RADIO_LINK:
				kind = "ptp"
			else:
				kind = "wifi"
		var res := NetSpec.connect_devices(spec, a, b, kind)
		if not bool(res.get("ok", false)) and kind != "":
			res = NetSpec.connect_devices(spec, a, b, "")
		if bool(res.get("ok", false)):
			made += 1
			var lk := NetSpec.link(spec, str(res["uid"]))
			if not lk.is_empty():
				lk["uisp_link_id"] = str(lr.get("id", ""))
		else:
			skipped += 1
	return {"spec": NetSpec.resolve(spec), "devices": devs.size(), "links": made,
		"stand_ins": stand_ins, "skipped": skipped}


## Bind a design's devices to UISP's (Phase 5): a device already bound keeps
## its binding; else the UISP device of the same name; else the only UISP
## device that maps to the same catalog model. Writes place.uisp_device_id.
## → {bound: {uid: uisp id}, ambiguous: [{uid, candidates}], unbound: [uid]}
static func bind_uisp(spec: Dictionary, devs: Array) -> Dictionary:
	var bound := {}
	var ambiguous: Array = []
	var unbound: Array = []
	var taken := {}
	var by_id := {}
	for d in devs:
		by_id[str((d as Dictionary)["id"])] = d
	for dv in spec.get("devices", []):
		var pl: Dictionary = (dv as Dictionary).get("place", {}) as Dictionary
		var have := str(pl.get("uisp_device_id", ""))
		if have != "" and by_id.has(have):
			bound[str(dv["uid"])] = have
			taken[have] = true
	for dv in spec.get("devices", []):
		var uid := str(dv["uid"])
		if bound.has(uid):
			continue
		var label := str(dv.get("label", "")).strip_edges().to_lower()
		var by_name: Array = []
		var by_model: Array = []
		for d in devs:
			var id := str(d["id"])
			if taken.has(id):
				continue
			if label != "" and str(d.get("name", "")).strip_edges().to_lower() == label:
				by_name.append(id)
			if str(NetCatalog.uisp_model(d)["id"]) == str(dv.get("model", "")):
				by_model.append(id)
		var pick := ""
		if by_name.size() == 1:
			pick = str(by_name[0])
		elif by_name.is_empty() and by_model.size() == 1:
			pick = str(by_model[0])
		elif by_name.size() > 1 or by_model.size() > 1:
			ambiguous.append({"uid": uid, "candidates": by_name if by_name.size() > 1 else by_model})
			continue
		if pick == "":
			unbound.append(uid)
			continue
		bound[uid] = pick
		taken[pick] = true
	for uid in bound:
		var dv2 := NetSpec.device(spec, str(uid))
		if not dv2.has("place") or not (dv2["place"] is Dictionary):
			dv2["place"] = {}
		dv2["place"]["uisp_device_id"] = str(bound[uid])
	return {"bound": bound, "ambiguous": ambiguous, "unbound": unbound}
