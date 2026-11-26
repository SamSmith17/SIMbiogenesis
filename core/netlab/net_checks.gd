class_name NetChecks
extends RefCounted
## The novice checks (plans/NETWORK_DESIGNER_PLAN.md §3.1): what is wrong or
## worth knowing about a solved design, in plain words, each with the reason
## and, where the game can do it, a fix NetAuto.fix applies.
##
## run(d) → [{level "error" | "warn" | "info", code, text, why, ids, fix}]
## sorted errors first. `fix` = {kind, args} or {}.
##
## Pure and autoload-free.

## Rule of thumb for an ESP board's reach from an outdoor access point
## (an estimate, not a radio model: measured signal overrides it later).
const WIFI_RULE_M := 30.0
## Bands an ESP-class board can join (ESP8266, ESP32, -S2, -S3, -C3, -C6 and
## the Pico W are 2.4 GHz only).
const BOARD_BANDS := ["2.4"]

const WHY := {
	"poe_budget": "A PoE switch has one total power budget. Past it, it turns ports off, usually the last ones first.",
	"poe_port_max": "Each PoE standard has a ceiling per port: 802.3af gives 15.4 W, 802.3at (PoE+) 30 W.",
	"poe_std_mismatch": "802.3 switches check for a PoE device before sending power, and passive devices don't answer. Passive PoE is a fixed voltage with no check at all.",
	"poe_passive_into_plain": "Passive PoE never checks what is plugged in; it sends power all the time.",
	"poe_overvolt": "A passive device is made for one voltage; much more burns it out.",
	"ethernet_100m": "Ethernet works to 100 m (TIA-568: a 90 m run plus 10 m of patch cables). Past that, add a switch midway, use fiber, or a radio link.",
	"ports_full": "Every cable needs its own port.",
	"no_power_path": "Every device needs power from somewhere: a wall adapter, a DC supply, or PoE from a switch or injector.",
	"adapter_missing": "Many small devices come with a power brick; a second-hand one may not.",
	"no_uplink": "Fine for an offline site: Home Assistant and ESP boards work on the local network.",
	"ha_unreachable": "A board's readings only reach Home Assistant over a working path of powered network gear.",
	"esp_24ghz": "ESP8266 and ESP32 boards (and the Pico W) only join 2.4 GHz Wi-Fi.",
	"wifi_far": "An estimate from distance, not a radio model. Walls, trees and the board's own antenna matter a lot; measured signal overrides it.",
	"ptp_unpaired": "A point-to-point radio talks to one partner on the same band.",
	"ptp_range": "The maker's range is for a clear line of sight on a good day.",
	"spof": "One device that everything goes through. Fine for a camp, but worth knowing; a spare is cheap.",
	"double_nat": "Two routers in a row both hand out addresses. It works, but port forwarding and some apps get confused; put the first one in bridge or bypass mode.",
	"two_dhcp": "Two devices handing out addresses on one network give clients wrong settings at random.",
	"speed_bottleneck": "A network is as fast as its slowest link on the way.",
	"indoor_outdoors": "Indoor gear is not sealed against rain, dust or heat.",
	"outdoor_cable": "Outdoor runs need UV-rated shielded cable, and masts need grounding: lightning and static are the main killers of outdoor radios.",
	"energy": "Network gear runs all day and night; it is often the site's biggest constant load.",
}

const LEVEL_ORDER := {"error": 0, "warn": 1, "info": 2}


static func run(d: Dictionary) -> Array:
	var out: Array = []
	var devs: Dictionary = d.get("devices", {}) as Dictionary
	var links: Dictionary = d.get("links", {}) as Dictionary
	var paths: Dictionary = d.get("paths", {}) as Dictionary
	var spec: Dictionary = d.get("spec", {}) as Dictionary
	# --- power -------------------------------------------------------------------
	for uid in _sorted(devs):
		var dv: Dictionary = devs[uid]
		var pw: Dictionary = dv.get("power", {}) as Dictionary
		var name := str(dv.get("label", ""))
		var why := str(pw.get("why", ""))
		if bool(pw.get("ok", false)):
			continue
		if why in ["poe_port_max", "poe_std_mismatch", "poe_overvolt"]:
			var fixk := ""
			if why == "poe_std_mismatch":
				var pd_std: Array = (NetCatalog.poe_input(dv["row"]).get("std", []) as Array)
				fixk = "add_instant" if NetPoe.passive_of(pd_std) == "passive24" and NetPoe.min_ieee(pd_std) == "" \
					and NetPoe.is_ieee(NetPoe.best_ieee(_pse_std(dv, devs))) else "add_injector"
			elif why == "poe_port_max":
				fixk = "add_injector"
			else:
				fixk = "add_injector"
			out.append(_c("error", why, "%s: %s" % [name, str(pw.get("why_text", ""))], [uid],
				{"kind": fixk, "args": {"dev": uid, "link": str(pw.get("link", ""))}}))
		elif why == "no_poe_source" or why == "no power input" or str(pw.get("via", "")) == "none":
			if bool((dv["row"] as Dictionary).get("antenna_only", false)):
				continue
			var t := "%s has no power: no PoE, no adapter, no outlet." % name
			if str(pw.get("source", "")) != "":
				t = "%s is plugged into a port that sends no PoE, so it has no power." % name
			out.append(_c("error", "no_power_path", t, [uid],
				{"kind": "add_injector", "args": {"dev": uid, "link": str(pw.get("link", ""))}}))
	# Powered, but through something that is itself unpowered.
	for uid in _sorted(devs):
		var dv: Dictionary = devs[uid]
		if bool(dv.get("powered", false)) or not bool((dv["power"] as Dictionary).get("ok", false)):
			continue
		var src: Dictionary = devs.get(str((dv["power"] as Dictionary).get("source", "")), {}) as Dictionary
		out.append(_c("error", "no_power_path", "%s gets PoE from %s, which has no power itself." % [dv["label"], src.get("label", "?")],
			[uid, str(src.get("uid", ""))], {}))
	# Passive PoE into a device not made for PoE.
	for lu in _sorted(links):
		var l: Dictionary = links[lu]
		if str(l["kind"]) != "ethernet":
			continue
		for side in [["a", "b"], ["b", "a"]]:
			var me: Dictionary = l[side[0]]
			var other: Dictionary = l[side[1]]
			var dv: Dictionary = devs.get(str(me["dev"]), {}) as Dictionary
			var ov: Dictionary = devs.get(str(other["dev"]), {}) as Dictionary
			if dv.is_empty() or ov.is_empty():
				continue
			var p := NetCatalog.port(dv["row"], str(me.get("port", "")))
			if not p.has("poe_out"):
				continue
			var stds: Array = (p["poe_out"] as Dictionary).get("std", []) as Array
			if NetPoe.passive_of(stds) != "" and NetPoe.best_ieee(stds) == "" and NetCatalog.poe_input(ov["row"]).is_empty() \
					and str((ov["row"] as Dictionary).get("class", "")) not in ["injector"]:
				out.append(_c("error", "poe_passive_into_plain",
					"%s port %s sends %s all the time; %s is not made for PoE." % [dv["label"], me["port"], NetPoe.label(NetPoe.passive_of(stds)), ov["label"]],
					[str(me["dev"]), str(other["dev"])], {"kind": "move_port", "args": {"link": lu, "dev": str(me["dev"])}}))
	# A PoE device that passes PoE on (a switch powered by PoE) can ask its own
	# port for more than the port gives.
	for uid in _sorted(devs):
		var dv: Dictionary = devs[uid]
		var pw: Dictionary = dv["power"]
		if str(pw.get("via", "")) != "poe" or not bool(pw.get("ok", false)):
			continue
		var src: Dictionary = devs.get(str(pw.get("source", "")), {}) as Dictionary
		var sp := NetCatalog.port(src.get("row", {}), str(pw.get("source_port", "")))
		var avail := NetPoe.pd_w(str(pw.get("std", "")), float((sp.get("poe_out", {}) as Dictionary).get("max_w", INF)))
		var asks := float(dv["load"]["max"])
		if asks > avail + 0.01:
			out.append(_c("error", "poe_port_max",
				"%s and what it powers can draw %s; its PoE port gives %s." % [dv["label"], UiText.num(asks, "W"), UiText.num(avail, "W")],
				[uid], {"kind": "add_injector", "args": {"dev": uid, "link": str(pw.get("link", ""))}}))
	# PoE budgets.
	var pse: Dictionary = d.get("pse", {}) as Dictionary
	for uid in _sorted(pse):
		var p: Dictionary = pse[uid]
		if float(p["used_w"]) > float(p["budget_w"]) + 0.05 and int(p["ports_used"]) > 0:
			out.append(_c("error", "poe_budget",
				"%s can give %s over PoE; your devices ask for up to %s." % [devs[uid]["label"], UiText.num(float(p["budget_w"]), "W"), UiText.num(float(p["used_w"]), "W")],
				[uid], {"kind": "swap_switch", "args": {"dev": uid}}))
	# Adapters.
	for uid in _sorted(devs):
		var dv: Dictionary = devs[uid]
		var pw: Dictionary = dv["power"]
		var ad := str(pw.get("adapter", ""))
		if ad == "" or ad == "gen_psu_internal" or str(pw.get("via", "")) == "poe":
			continue
		var o: Dictionary = dv.get("opts", {}) as Dictionary
		if o.has("adapter_have") and not bool(o["adapter_have"]) and not bool(o.get("adapter_in_bom", false)):
			out.append(_c("warn", "adapter_missing",
				"%s runs on a %s; none is in the build list." % [dv["label"], str((NetCatalog.ADAPTERS.get(ad, {}) as Dictionary).get("label", "power adapter"))],
				[uid], {"kind": "add_adapter", "args": {"dev": uid}}))
	# --- cables and ports ---------------------------------------------------------
	for lu in _sorted(links):
		var l: Dictionary = links[lu]
		if str(l.get("fault", "")) == "ethernet_100m":
			out.append(_c("error", "ethernet_100m",
				"This cable is %s; Ethernet works to 100 m." % UiText.num(float(l["length_m"]), "m"),
				[str(l["a"]["dev"]), str(l["b"]["dev"])], {"kind": "mid_switch", "args": {"link": lu}}))
	for dv in (spec.get("devices", []) as Array):
		var uid := str((dv as Dictionary)["uid"])
		if not devs.has(uid):
			continue
		var n_ports := ((devs[uid]["row"] as Dictionary).get("ports", []) as Array).size()
		var n_cables := 0
		for l in NetSpec.links_of(spec, uid):
			if str(l.get("kind", "")) in ["ethernet", "fiber"]:
				n_cables += 1
		if n_cables > n_ports:
			out.append(_c("error", "ports_full", "%s has %s; %s are plugged in." % [devs[uid]["label"], UiText.count(n_ports, "port"), UiText.count(n_cables, "cable")],
				[uid], {"kind": "swap_switch", "args": {"dev": uid}}))
	# --- reach --------------------------------------------------------------------
	var servers: Array = d.get("servers", []) as Array
	var uplinks: Array = d.get("uplinks", []) as Array
	if uplinks.is_empty() and not devs.is_empty():
		out.append(_c("info", "no_uplink", "Nothing here reaches the internet.", [], {}))
	if not servers.is_empty():
		for uid in _sorted(devs):
			var cls := str((devs[uid]["row"] as Dictionary).get("class", ""))
			if cls in ["board", "camera", "computer"] and not bool((paths.get(uid, {}) as Dictionary).get("server", false)):
				out.append(_c("error" if cls == "board" else "warn", "ha_unreachable",
					"%s: no path to the server." % devs[uid]["label"], [uid], {}))
	# --- Wi-Fi ------------------------------------------------------------------
	for lu in _sorted(links):
		var l: Dictionary = links[lu]
		if str(l["kind"]) != "wifi":
			continue
		var a: Dictionary = devs[str(l["a"]["dev"])]
		var b: Dictionary = devs[str(l["b"]["dev"])]
		var ap: Dictionary = a if NetCatalog.serves_wifi(a["row"]) else b
		var cl: Dictionary = b if ap == a else a
		var ap_bands := _ap_bands(ap)
		var cl_bands: Array = (cl["row"] as Dictionary).get("wifi_bands", []) as Array
		if str((cl["row"] as Dictionary).get("class", "")) == "board":
			cl_bands = BOARD_BANDS
		var common := false
		for bnd in cl_bands:
			if bnd in ap_bands:
				common = true
		if not common:
			var code := "esp_24ghz" if str((cl["row"] as Dictionary).get("class", "")) == "board" else "wifi_band"
			out.append(_c("error", code,
				"%s only joins %s Wi-Fi; %s serves %s only." % [cl["label"], _bands_words(cl_bands), ap["label"], _bands_words(ap_bands)],
				[str(ap["uid"]), str(cl["uid"])], {"kind": "enable_24", "args": {"dev": str(ap["uid"])}}))
		var dist := float(l.get("length_m", -1.0))
		if dist > WIFI_RULE_M:
			out.append(_c("warn", "wifi_far",
				"%s is %s from %s (rule of thumb: about %s outdoors)." % [cl["label"], UiText.num(dist, "m"), ap["label"], UiText.num(WIFI_RULE_M, "m")],
				[str(ap["uid"]), str(cl["uid"])], {}))
	# --- radio links ----------------------------------------------------------------
	for uid in _sorted(devs):
		var r: Dictionary = devs[uid]["row"]
		if not (str(r.get("class", "")) in NetCatalog.RADIO_LINK):
			continue
		var partners: Array = []
		for l in NetSpec.links_of(spec, uid):
			if str(l.get("kind", "")) == "ptp":
				partners.append(l)
		if partners.is_empty():
			out.append(_c("error", "ptp_unpaired", "%s has no partner radio." % devs[uid]["label"], [uid], {}))
	for lu in _sorted(links):
		var l: Dictionary = links[lu]
		if str(l["kind"]) != "ptp":
			continue
		var ra: Dictionary = devs[str(l["a"]["dev"])]["row"]
		var rb: Dictionary = devs[str(l["b"]["dev"])]["row"]
		var ba: Array = (ra.get("radio", {}) as Dictionary).get("bands", []) as Array
		var bb: Array = (rb.get("radio", {}) as Dictionary).get("bands", []) as Array
		var share := false
		for x in ba:
			if x in bb:
				share = true
		if not share and not ba.is_empty() and not bb.is_empty():
			out.append(_c("error", "ptp_unpaired", "These two radios are on different bands (%s and %s GHz)." % ["/".join(ba), "/".join(bb)],
				[str(l["a"]["dev"]), str(l["b"]["dev"])], {}))
		var quoted := minf(float((ra.get("radio", {}) as Dictionary).get("range_km_quoted", INF)),
			float((rb.get("radio", {}) as Dictionary).get("range_km_quoted", INF)))
		var km := float(l.get("length_m", -1.0)) / 1000.0
		if quoted < INF and quoted > 0.0 and km > quoted:
			out.append(_c("warn", "ptp_range", "These radios are %s apart; the maker says up to %s." % [UiText.num(km * 1000.0, "m"), UiText.num(quoted * 1000.0, "m")],
				[str(l["a"]["dev"]), str(l["b"]["dev"])], {}))
	# --- layout of the network ------------------------------------------------------
	for s in d.get("spof", []) as Array:
		var sd := s as Dictionary
		var lost: Array = sd["loses"]
		out.append(_c("info", "spof", ("If %s fails, %s goes quiet." if lost.size() == 1 else "If %s fails, %s go quiet.") % [devs[sd["uid"]]["label"], UiText.count(lost.size(), "device")],
			[str(sd["uid"])], {}))
	var routers: Array = []
	var dhcp: Array = []
	for uid in _sorted(devs):
		var r: Dictionary = devs[uid]["row"]
		var o: Dictionary = devs[uid].get("opts", {}) as Dictionary
		if bool(r.get("routes", false)) and not bool(o.get("bridge", false)):
			routers.append(uid)
		if bool(r.get("dhcp", false)) and bool(o.get("dhcp", true)) and not bool(o.get("bridge", false)):
			dhcp.append(uid)
	if routers.size() >= 2:
		out.append(_c("info", "double_nat", "Two routers in a row (%s → %s)." % [devs[routers[0]]["label"], devs[routers[1]]["label"]],
			routers.duplicate(), {"kind": "bridge", "args": {"dev": routers[0]}}))
	if dhcp.size() >= 2:
		out.append(_c("warn", "two_dhcp", "%s hand out addresses on one network." % UiText.count(dhcp.size(), "device"),
			dhcp.duplicate(), {"kind": "bridge", "args": {"dev": dhcp[0]}}))
	# Speed: a slow port on something traffic passes through.
	for uid in _sorted(devs):
		if not NetCatalog.forwards(devs[uid]["row"]):
			continue
		var slow := INF
		var fast := 0
		for p in (devs[uid]["row"] as Dictionary).get("ports", []) as Array:
			if (devs[uid]["ports"] as Dictionary).has(str((p as Dictionary)["id"])):
				slow = minf(slow, float((p as Dictionary).get("mbps", 1000)))
		for l in NetSpec.links_of(spec, uid):
			var other := str(NetSpec.other_end(l, uid).get("dev", ""))
			for l2 in NetSpec.links_of(spec, other):
				var li: Dictionary = links.get(str(l2.get("uid", "")), {}) as Dictionary
				fast = maxi(fast, int(li.get("mbps", 0)))
		if slow < INF and slow < 1000.0 and fast >= 1000:
			out.append(_c("info", "speed_bottleneck", "%s has a %s port; the links behind it are faster." % [devs[uid]["label"], "%d Mb" % int(slow)],
				[uid], {}))
	# Outdoors.
	for uid in _sorted(devs):
		var dv: Dictionary = devs[uid]
		var o: Dictionary = dv.get("opts", {}) as Dictionary
		if bool(o.get("placed_outdoor", false)) and not bool((dv["row"] as Dictionary).get("outdoor", false)):
			out.append(_c("warn", "indoor_outdoors", "%s is an indoor device placed outside." % dv["label"], [uid], {}))
	var outdoor_run := false
	for lu in links:
		var l: Dictionary = links[lu]
		if bool(l.get("outdoor", false)) and str(l.get("kind", "")) == "ethernet":
			outdoor_run = true
	if outdoor_run:
		out.append(_c("info", "outdoor_cable", "Use outdoor shielded cable and ground the mast for runs outside.", [], {}))
	# Energy.
	var tot: Dictionary = d.get("totals", {}) as Dictionary
	if float(tot.get("w_typ", 0.0)) > 0.0:
		out.append(_c("info", "energy", "The network uses %s all day: %s a day." % [UiText.num(float(tot["w_typ"]), "W"), UiText.num(float(tot["kwh_day"]) * 1000.0, "Wh")],
			[], {}))
	out.sort_custom(func(x, y):
		var lx := int(LEVEL_ORDER.get(str(x["level"]), 3))
		var ly := int(LEVEL_ORDER.get(str(y["level"]), 3))
		if lx != ly:
			return lx < ly
		return str(x["code"]) < str(y["code"]))
	return out


static func count(checks: Array, level: String) -> int:
	var n := 0
	for c in checks:
		if str((c as Dictionary).get("level", "")) == level:
			n += 1
	return n


static func has_code(checks: Array, code: String) -> bool:
	for c in checks:
		if str((c as Dictionary).get("code", "")) == code:
			return true
	return false


static func _c(level: String, code: String, text: String, ids: Array, fix: Dictionary) -> Dictionary:
	return {"level": level, "code": code, "text": text, "why": str(WHY.get(code, "")), "ids": ids, "fix": fix}


static func _sorted(d: Dictionary) -> Array:
	var k := d.keys()
	k.sort()
	return k


static func _pse_std(dv: Dictionary, devs: Dictionary) -> Array:
	var pw: Dictionary = dv["power"]
	var src: Dictionary = devs.get(str(pw.get("source", "")), {}) as Dictionary
	var sp := NetCatalog.port(src.get("row", {}), str(pw.get("source_port", "")))
	return (sp.get("poe_out", {}) as Dictionary).get("std", []) as Array


## The bands an AP serves: its own list, narrowed by opts.ap_bands.
static func _ap_bands(dv: Dictionary) -> Array:
	var all: Array = (dv["row"] as Dictionary).get("wifi_bands", []) as Array
	var o: Dictionary = dv.get("opts", {}) as Dictionary
	if o.has("ap_bands"):
		var out: Array = []
		for b in o["ap_bands"] as Array:
			if b in all:
				out.append(b)
		return out
	return all


static func _bands_words(bands: Array) -> String:
	var parts: Array = []
	for b in bands:
		parts.append("%s GHz" % str(b))
	return " and ".join(parts) if not parts.is_empty() else "no"
