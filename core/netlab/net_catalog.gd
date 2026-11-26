class_name NetCatalog
extends RefCounted
## The Network Designer's device catalog (plans/NETWORK_DESIGNER_PLAN.md §2).
##
## A reduced set of the most useful Ubiquiti gear for an off-grid site, plus
## generic classes so other brands are just more rows. Every number is
## TRANSCRIBED FROM MAKER PAGES OR AN ESTIMATE, NOT VERIFIED against a data
## sheet: `source` says where it came from and `verify` lists the fields
## still to check (a datasheet pass is due before the tour stop).
##
## Row shape (see the plan for every field):
##   id, brand, line, model, name, class, net_role, mgmt,
##   ports: [{id, kind rj45|sfp|usb_c, mbps, role lan|wan|uplink|poe|in|out,
##            poe_out: {std: [..], max_w}}],
##   power_in: [{via ac_adapter|dc_barrel|usb_c|ac_iec|poe|dc_terminal,
##               v: [min, max], adapter: id, port: id (poe), std: [..] (poe)}],
##     The FIRST input is the default. The list is what lets F-021 (DC energy
##     tracking) move a device onto a DC bus later without a data change.
##   poe_budget_w, budget_from_input, watts {idle, typ, max} (the device
##   itself, PoE it delivers excluded), radio {} (optional, read in Phase 8),
##   wifi_bands, routes, dhcp, size_mm, mass_kg, mount, outdoor, ip,
##   cost_usd, source, verify, look.
##
## Pure and autoload-free.

## Classes, and the ScadaNet role a class gets on the graph.
const CLASSES := {
	"uplink": "uplink", "modem": "uplink", "router": "router", "gateway": "router",
	"switch": "switch", "injector": "injector", "poe_adapter": "injector",
	"splitter": "injector", "ap": "ap", "mesh_ap": "ap", "ptp_radio": "bridge",
	"ptmp_ap": "bridge", "station": "bridge", "server": "server",
	"computer": "client", "board": "board", "camera": "client",
}
## Classes that pass data on between their ports.
const FORWARDING := ["uplink", "modem", "router", "gateway", "switch", "injector",
	"poe_adapter", "ap", "mesh_ap", "ptp_radio", "ptmp_ap", "station"]
## Classes with a radio link to another radio (not Wi-Fi for clients).
const RADIO_LINK := ["ptp_radio", "ptmp_ap", "station"]
## Classes that serve Wi-Fi to clients.
const WIFI_SERVE := ["ap", "mesh_ap"]

const VIA := ["ac_adapter", "dc_barrel", "usb_c", "ac_iec", "poe", "dc_terminal"]
const LINES := ["UniFi", "UISP", "airMAX", "airFiber", "Wave", "Starlink", "generic"]

## Wall adapters (an adapter's efficiency turns the device's draw into a wall
## draw). Efficiencies are estimates for small switch-mode bricks (DOE level VI
## sets ~0.83-0.88 at these sizes).
const ADAPTERS := {
	"gen_adapter_5v_usb_c": {"label": "USB-C power adapter (5 V, 15 W)", "v": 5.0, "max_w": 15.0, "eff": 0.82, "cost_usd": 12.0},
	"gen_adapter_12v_1a": {"label": "12 V 1 A adapter", "v": 12.0, "max_w": 12.0, "eff": 0.83, "cost_usd": 9.0},
	"gen_adapter_12v_3a": {"label": "12 V 3 A adapter", "v": 12.0, "max_w": 36.0, "eff": 0.86, "cost_usd": 14.0},
	"gen_adapter_24v_2_5a": {"label": "24 V 2.5 A adapter", "v": 24.0, "max_w": 60.0, "eff": 0.87, "cost_usd": 18.0},
	"gen_adapter_54v_1a": {"label": "54 V 1.2 A adapter", "v": 54.0, "max_w": 65.0, "eff": 0.88, "cost_usd": 25.0},
	"gen_adapter_usb_c_pd_100w": {"label": "USB-C PD adapter (100 W)", "v": 20.0, "max_w": 100.0, "eff": 0.9, "cost_usd": 40.0},
	"gen_psu_internal": {"label": "Built-in power supply", "v": 120.0, "max_w": 0.0, "eff": 0.88, "cost_usd": 0.0},
}

## Cable rows. `r_loop_per_m` = the loop resistance over TWO pairs (how PoE is
## carried by af / at / passive): 24 AWG is 0.0842 ohm/m per conductor, two in
## parallel each way, there and back = 0.084 ohm/m. Prices are estimates.
const CABLES := {
	"gen_cat6_indoor": {"label": "Cat6 cable (indoor)", "usd_per_m": 0.6, "r_loop_per_m": 0.084, "outdoor": false},
	"gen_cat6_outdoor_stp": {"label": "Cat6 outdoor shielded (UV rated)", "usd_per_m": 1.2, "r_loop_per_m": 0.084, "outdoor": true},
	"gen_fiber_om3": {"label": "Fiber patch (OM3)", "usd_per_m": 1.0, "r_loop_per_m": 0.0, "outdoor": true},
}
const PLUG_USD := 0.5

const SRC_UI := "ui.com product page (transcribed, not verified)"
const SRC_EST := "estimate"

static var _rows: Array = []
static var _by_id: Dictionary = {}


static func all() -> Array:
	_ensure()
	return _rows


static func has(id: String) -> bool:
	_ensure()
	return _by_id.has(id)


## The catalog row (as stored; resolve() for one with options applied).
static func row(id: String) -> Dictionary:
	_ensure()
	return _by_id.get(id, {}) as Dictionary


static func by_class(c: String) -> Array:
	var out: Array = []
	for r in all():
		if str((r as Dictionary).get("class", "")) == c:
			out.append(r)
	return out


static func by_line(line: String) -> Array:
	var out: Array = []
	for r in all():
		if str((r as Dictionary).get("line", "")) == line:
			out.append(r)
	return out


## Every word of `q` must appear in the id, brand, model, name or class.
static func search(q: String) -> Array:
	var words := q.to_lower().split(" ", false)
	var out: Array = []
	for r in all():
		var d := r as Dictionary
		var hay := ("%s %s %s %s %s %s" % [d.get("id", ""), d.get("brand", ""), d.get("model", ""),
			d.get("name", ""), d.get("class", ""), d.get("line", "")]).to_lower()
		var ok := true
		for w in words:
			if not hay.contains(w):
				ok = false
				break
		if ok:
			out.append(d)
	return out


## A row with a device's options applied (a deep copy). Parametric generics:
##   gen_switch  opts {ports 5/8/16/24, poe_ports, budget_w, poe_std}
##   gen_router  opts {ports}
##   this_computer opts {this_computer: laptop | desktop | mini_pc}
##   esp_board   opts {watts, chip}
static func resolve(id: String, opts: Dictionary = {}) -> Dictionary:
	var base := row(id)
	if base.is_empty():
		return {}
	var r: Dictionary = base.duplicate(true)
	match id:
		"gen_switch":
			var n := int(opts.get("ports", 8))
			var poe_n := clampi(int(opts.get("poe_ports", 0)), 0, n)
			var std: Array = opts.get("poe_std", ["af", "at"]) as Array
			r["ports"] = _eth("p", n, 1000, poe_n, std, 30.0 if std.has("at") else 15.4)
			r["poe_budget_w"] = float(opts.get("budget_w", 0.0 if poe_n == 0 else 15.4 * poe_n))
			r["name"] = "%d-port switch%s" % [n, (" (%d PoE)" % poe_n) if poe_n > 0 else ""]
			r["watts"] = {"idle": 1.0 + 0.2 * n, "typ": 1.5 + 0.3 * n, "max": 2.0 + 0.4 * n}
			r["cost_usd"] = 15.0 + 3.0 * n + 8.0 * poe_n
			if poe_n > 0:
				r["power_in"] = [{"via": "ac_adapter", "adapter": "gen_adapter_54v_1a", "v": [54.0, 54.0]}]
		"gen_router":
			var nr := int(opts.get("ports", 5))
			var ps := [{"id": "wan", "kind": "rj45", "mbps": 1000, "role": "wan"}]
			ps.append_array(_eth("lan", nr - 1, 1000))
			r["ports"] = ps
		"this_computer":
			var k := str(opts.get("this_computer", "laptop"))
			var w: Dictionary = {"laptop": {"idle": 8.0, "typ": 20.0, "max": 60.0},
				"desktop": {"idle": 40.0, "typ": 90.0, "max": 300.0},
				"mini_pc": {"idle": 6.0, "typ": 12.0, "max": 30.0}}.get(k, {}) as Dictionary
			if not w.is_empty():
				r["watts"] = w
			if k == "desktop":
				r["power_in"] = [{"via": "ac_iec", "adapter": "gen_psu_internal", "v": [100.0, 240.0]}]
		"esp_board":
			# A wired ESP board (Olimex ESP32-POE, WT32-ETH01): a 100 Mb port.
			if bool(opts.get("wired", false)):
				r["ports"] = [{"id": "eth0", "kind": "rj45", "mbps": 100, "role": "uplink"}]
			if opts.has("watts"):
				var bw := float(opts["watts"])
				r["watts"] = {"idle": bw * 0.6, "typ": bw, "max": bw * 1.6}
	return r


static func port(r: Dictionary, port_id: String) -> Dictionary:
	for p in r.get("ports", []) as Array:
		if str((p as Dictionary).get("id", "")) == port_id:
			return p
	return {}


static func role_of(r: Dictionary) -> String:
	return str(r.get("net_role", CLASSES.get(str(r.get("class", "")), "")))


static func forwards(r: Dictionary) -> bool:
	return str(r.get("class", "")) in FORWARDING


static func serves_wifi(r: Dictionary) -> bool:
	return str(r.get("class", "")) in WIFI_SERVE or bool(r.get("wifi_ap", false))


## Does the device join Wi-Fi as a client (a board, a laptop)?
static func wifi_client(r: Dictionary) -> bool:
	return not serves_wifi(r) and (r.get("wifi_bands", []) as Array).size() > 0


## Does the device need PoE (it has a PoE input and nothing else)?
static func poe_only(r: Dictionary) -> bool:
	var ins: Array = r.get("power_in", []) as Array
	if ins.is_empty():
		return false
	for i in ins:
		if str((i as Dictionary).get("via", "")) != "poe":
			return false
	return true


## Is its first (default) input PoE? (It still has others to fall back on.)
static func prefers_poe(r: Dictionary) -> bool:
	var ins: Array = r.get("power_in", []) as Array
	return not ins.is_empty() and str((ins[0] as Dictionary).get("via", "")) == "poe"


static func poe_input(r: Dictionary) -> Dictionary:
	for i in r.get("power_in", []) as Array:
		if str((i as Dictionary).get("via", "")) == "poe":
			return i
	return {}


## "8 ports · 4 PoE · 52 W budget · 4.5 W" — one line for a card.
static func size_line(r: Dictionary) -> String:
	var ports: Array = r.get("ports", []) as Array
	var poe := 0
	for p in ports:
		if (p as Dictionary).has("poe_out"):
			poe += 1
	var parts: Array = []
	if ports.size() > 0:
		parts.append(UiText.count(ports.size(), "port"))
	if poe > 0:
		parts.append("%d PoE" % poe)
	if float(r.get("poe_budget_w", 0.0)) > 0.0:
		parts.append("%s budget" % UiText.num(float(r["poe_budget_w"]), "W"))
	parts.append(UiText.num(float((r.get("watts", {}) as Dictionary).get("typ", 0.0)), "W"))
	return " · ".join(parts)


## Graph presets for the library (Phase 1 reads these): one per row.
static func library_rows() -> Array:
	var out: Array = []
	for r in all():
		var d := r as Dictionary
		if str(d.get("id", "")).begins_with("this_") or str(d.get("class", "")) == "board":
			continue
		var w: Dictionary = d.get("watts", {}) as Dictionary
		out.append({"type": "appliance", "label": str(d.get("name", d["id"])), "icon": "🔀",
			"width": 200.0, "height": 128.0, "net_model": str(d["id"]),
			"specs": {"name": str(d.get("name", "")), "net_role": role_of(d), "net_model": str(d["id"]),
				"signature_family": "steady", "avg_watts": float(w.get("typ", 0.0)),
				"rated_watts": float(w.get("typ", 0.0)), "max_watts": float(w.get("max", 0.0)),
				"requested_state": "on", "cost": float(d.get("cost_usd", 0.0)),
				"ports": (d.get("ports", []) as Array).size()}})
	return out


# ---------------------------------------------------------------- building

static func _ensure() -> void:
	if not _rows.is_empty():
		return
	_rows = _build()
	_by_id.clear()
	for r in _rows:
		_by_id[str((r as Dictionary)["id"])] = r


## n RJ45 ports named prefix1.., the first `poe_n` with PoE out.
static func _eth(prefix: String, n: int, mbps: int, poe_n: int = 0, std: Array = [], max_w: float = 0.0, role: String = "lan") -> Array:
	var out: Array = []
	for i in n:
		var p := {"id": "%s%d" % [prefix, i + 1], "kind": "rj45", "mbps": mbps, "role": role}
		if i < poe_n:
			p["poe_out"] = {"std": std.duplicate(), "max_w": max_w}
		out.append(p)
	return out


static func _one(id: String = "eth0", mbps: int = 1000) -> Array:
	return [{"id": id, "kind": "rj45", "mbps": mbps, "role": "uplink"}]


static func _poe_in(std: Array, v: Array, port_id: String = "eth0") -> Dictionary:
	return {"via": "poe", "port": port_id, "std": std, "v": v}


static func _d(id: String, line: String, model: String, name: String, cls: String, ports: Array,
		power_in: Array, watts: Array, cost: float, extra: Dictionary = {}) -> Dictionary:
	var brand := "Ubiquiti" if line in ["UniFi", "UISP", "airMAX", "airFiber", "Wave"] else \
		("Starlink" if line == "Starlink" else "Generic")
	var r := {"id": id, "brand": brand, "line": line, "model": model, "name": name, "class": cls,
		"net_role": CLASSES.get(cls, ""), "mgmt": {"UniFi": "unifi", "UISP": "uisp", "airMAX": "uisp",
			"airFiber": "uisp", "Wave": "uisp", "Starlink": "starlink"}.get(line, "none"),
		"ports": ports, "power_in": power_in, "poe_budget_w": 0.0,
		"watts": {"idle": float(watts[0]), "typ": float(watts[1]), "max": float(watts[2])},
		"radio": {}, "wifi_bands": [], "routes": false, "dhcp": false,
		"size_mm": [150, 30, 100], "mass_kg": 0.3, "mount": ["desk"], "outdoor": false, "ip": "",
		"cost_usd": cost, "source": SRC_UI if brand == "Ubiquiti" else SRC_EST, "verify": [],
		"look": {"body": "white" if brand != "Generic" else "dark", "leds": "front", "antenna": ""}}
	r.merge(extra, true)
	return r


## airMAX passive 24 V input. Ubiquiti sells the UISP 27 V passive gear as
## powering airMAX, so the accepted range is 24-27 V (verify).
const AIRMAX_V := [24.0, 27.0]


static func _build() -> Array:
	var p24 := ["passive24"]
	var rows: Array = []
	# --- UISP / EdgeMAX routers and switches -------------------------------
	var erx_ports := _eth("eth", 5, 1000)
	for i in erx_ports.size():
		(erx_ports[i] as Dictionary)["id"] = "eth%d" % i
	(erx_ports[0] as Dictionary)["role"] = "wan"
	(erx_ports[4] as Dictionary)["poe_out"] = {"std": ["passive24"], "max_w": 12.0}
	rows.append(_d("ui_er_x", "UISP", "ER-X", "EdgeRouter X", "router", erx_ports,
		[{"via": "dc_barrel", "adapter": "gen_adapter_12v_1a", "v": [12.0, 12.0]}, _poe_in(p24, [24.0, 24.0])],
		[3.0, 4.0, 5.0], 59.0, {"routes": true, "dhcp": true, "poe_budget_w": 12.0,
			"budget_from_input": true, "size_mm": [110, 22, 75], "mass_kg": 0.18,
			"verify": ["poe_budget_w"], "look": {"body": "black", "leds": "front"}}))
	var erxs_ports := _eth("eth", 5, 1000, 5, ["passive24"], 12.0)
	for i in erxs_ports.size():
		(erxs_ports[i] as Dictionary)["id"] = "eth%d" % i
	(erxs_ports[0] as Dictionary)["role"] = "wan"
	erxs_ports.append({"id": "sfp1", "kind": "sfp", "mbps": 1000, "role": "uplink"})
	rows.append(_d("ui_er_x_sfp", "UISP", "ER-X-SFP", "EdgeRouter X SFP", "router", erxs_ports,
		[{"via": "dc_barrel", "adapter": "gen_adapter_24v_2_5a", "v": [24.0, 24.0]}],
		[4.0, 5.0, 6.0], 89.0, {"routes": true, "dhcp": true, "poe_budget_w": 50.0,
			"size_mm": [135, 30, 75], "verify": ["poe_budget_w"], "look": {"body": "black", "leds": "front"}}))
	var uispr := [{"id": "wan", "kind": "rj45", "mbps": 1000, "role": "wan"}]
	uispr.append_array(_eth("lan", 7, 1000, 7, ["passive27"], 13.5))
	uispr.append({"id": "sfp1", "kind": "sfp", "mbps": 1000, "role": "uplink"})
	rows.append(_d("ui_uisp_r", "UISP", "UISP-R", "UISP Router", "router", uispr,
		[{"via": "dc_terminal", "adapter": "gen_adapter_24v_2_5a", "v": [27.0, 27.0]}],
		[5.0, 7.0, 10.0], 129.0, {"routes": true, "dhcp": true, "poe_budget_w": 110.0, "mount": ["desk", "wall"], "size_mm": [216, 32, 155],
			"verify": ["ports", "poe_budget_w", "power_in", "watts", "cost_usd"], "look": {"body": "white", "leds": "front"}}))
	var uisprp := [{"id": "wan", "kind": "rj45", "mbps": 1000, "role": "wan"}]
	uisprp.append_array(_eth("lan", 7, 1000, 7, ["passive27"], 13.5))
	uisprp.append_array([{"id": "sfp1", "kind": "sfp", "mbps": 10000, "role": "uplink"},
		{"id": "sfp2", "kind": "sfp", "mbps": 10000, "role": "uplink"}])
	rows.append(_d("ui_uisp_r_pro", "UISP", "UISP-R-Pro", "UISP Router Pro", "router", uisprp,
		[{"via": "dc_terminal", "adapter": "gen_adapter_54v_1a", "v": [54.0, 54.0]}],
		[8.0, 12.0, 18.0], 299.0, {"routes": true, "dhcp": true, "poe_budget_w": 110.0, "mount": ["rack_19", "wall"], "size_mm": [442, 44, 200],
			"verify": ["ports", "poe_budget_w", "power_in", "watts", "cost_usd"]}))
	var uisps := _eth("p", 8, 1000, 8, ["passive27"], 13.5)
	uisps.append({"id": "sfp1", "kind": "sfp", "mbps": 1000, "role": "uplink"})
	rows.append(_d("ui_uisp_s", "UISP", "UISP-S", "UISP Switch", "switch", uisps,
		[{"via": "dc_terminal", "adapter": "gen_adapter_24v_2_5a", "v": [27.0, 27.0]}],
		[3.0, 5.0, 8.0], 129.0, {"poe_budget_w": 110.0, "mount": ["desk", "wall"], "size_mm": [216, 32, 155],
			"verify": ["ports", "poe_budget_w", "power_in", "watts", "cost_usd"]}))
	var uispsp := _eth("p", 8, 1000, 8, ["passive27", "af", "at"], 30.0)
	uispsp.append_array([{"id": "sfp1", "kind": "sfp", "mbps": 1000, "role": "uplink"},
		{"id": "sfp2", "kind": "sfp", "mbps": 1000, "role": "uplink"}])
	rows.append(_d("ui_uisp_s_plus", "UISP", "UISP-S-Plus", "UISP Switch Plus", "switch", uispsp,
		[{"via": "dc_terminal", "adapter": "gen_adapter_54v_1a", "v": [54.0, 54.0]}],
		[4.0, 6.0, 10.0], 199.0, {"poe_budget_w": 150.0, "mount": ["desk", "wall", "rack_19"], "size_mm": [216, 32, 155],
			"verify": ["ports", "poe_budget_w", "power_in", "watts", "cost_usd"]}))
	var cons := [{"id": "wan", "kind": "rj45", "mbps": 1000, "role": "wan"}]
	cons.append_array(_eth("lan", 4, 1000))
	cons.append_array([{"id": "sfp1", "kind": "sfp", "mbps": 10000, "role": "uplink"}])
	rows.append(_d("ui_uisp_console", "UISP", "UISP-Console", "UISP Console", "gateway", cons,
		[{"via": "ac_iec", "adapter": "gen_psu_internal", "v": [100.0, 240.0]}],
		[10.0, 14.0, 25.0], 299.0, {"routes": true, "dhcp": true, "mount": ["rack_19", "desk"], "size_mm": [442, 44, 285],
			"verify": ["ports", "watts", "cost_usd"]}))
	# --- airMAX radios --------------------------------------------------------
	rows.append(_d("ui_lbe_5ac_gen2", "airMAX", "LBE-5AC-Gen2", "LiteBeam 5AC Gen2", "ptp_radio", _one(),
		[_poe_in(p24, AIRMAX_V)], [3.0, 4.0, 6.0], 59.0, {"outdoor": true, "mount": ["pole"],
			"radio": {"bands": ["5"], "gain_dbi": 23.0, "beam_deg": 10.0, "range_km_quoted": 15.0}, "size_mm": [90, 90, 70],
			"look": {"body": "white", "antenna": "dish", "dish_mm": 400.0}}))
	rows.append(_d("ui_lbe_5ac_lr", "airMAX", "LBE-5AC-LR", "LiteBeam 5AC LR", "ptp_radio", _one(),
		[_poe_in(p24, AIRMAX_V)], [4.0, 5.0, 7.0], 89.0, {"outdoor": true, "mount": ["pole"],
			"radio": {"bands": ["5"], "gain_dbi": 26.0, "beam_deg": 6.0, "range_km_quoted": 30.0}, "size_mm": [90, 90, 70],
			"look": {"body": "white", "antenna": "dish", "dish_mm": 620.0}}))
	rows.append(_d("ui_loco5ac", "airMAX", "Loco5AC", "NanoStation 5AC Loco", "station", _one("eth0", 100),
		[_poe_in(p24, AIRMAX_V)], [3.0, 4.0, 8.5], 49.0, {"outdoor": true, "mount": ["pole", "wall"],
			"radio": {"bands": ["5"], "gain_dbi": 13.0, "beam_deg": 45.0, "range_km_quoted": 10.0}, "size_mm": [65, 180, 40],
			"look": {"body": "white", "antenna": "panel"}}))
	rows.append(_d("ui_nbe_5ac_gen2", "airMAX", "NBE-5AC-Gen2", "NanoBeam 5AC Gen2", "ptp_radio", _one(),
		[_poe_in(p24, AIRMAX_V)], [4.0, 5.0, 8.5], 89.0, {"outdoor": true, "mount": ["pole"],
			"radio": {"bands": ["5"], "gain_dbi": 19.0, "beam_deg": 15.0, "range_km_quoted": 15.0}, "size_mm": [80, 80, 60],
			"look": {"body": "white", "antenna": "dish", "dish_mm": 300.0}}))
	rows.append(_d("ui_pbe_5ac_gen2", "airMAX", "PBE-5AC-Gen2", "PowerBeam 5AC Gen2", "ptp_radio", _one(),
		[_poe_in(p24, AIRMAX_V)], [5.0, 6.0, 8.5], 109.0, {"outdoor": true, "mount": ["pole"],
			"radio": {"bands": ["5"], "gain_dbi": 25.0, "beam_deg": 7.0, "range_km_quoted": 25.0}, "size_mm": [120, 120, 80],
			"look": {"body": "white", "antenna": "dish", "dish_mm": 400.0}}))
	rows.append(_d("ui_rp_5ac_gen2", "airMAX", "RP-5AC-Gen2", "Rocket 5AC Prism", "ptmp_ap",
		[{"id": "eth0", "kind": "rj45", "mbps": 1000, "role": "uplink"}],
		[_poe_in(p24, AIRMAX_V)], [5.0, 6.0, 8.5], 189.0, {"outdoor": true, "mount": ["pole"],
			"radio": {"bands": ["5"], "gain_dbi": 0.0, "beam_deg": 0.0, "range_km_quoted": 0.0, "needs_antenna": true},
			"size_mm": [80, 210, 35], "look": {"body": "white", "shape": "panel"}}))
	rows.append(_d("ui_am_5ac21_60", "airMAX", "AM-5AC21-60", "airMAX 5AC sector (21 dBi, 60°)", "splitter", [],
		[], [0.0, 0.0, 0.0], 169.0, {"outdoor": true, "mount": ["pole"], "antenna_only": true,
			"radio": {"bands": ["5"], "gain_dbi": 21.0, "beam_deg": 60.0}, "size_mm": [140, 700, 80], "look": {"body": "white", "antenna": "sector"}}))
	rows.append(_d("ui_lap_120", "airMAX", "LAP-120", "LiteAP AC (120°)", "ptmp_ap", _one(),
		[_poe_in(p24, AIRMAX_V)], [4.0, 5.0, 8.0], 99.0, {"outdoor": true, "mount": ["pole"],
			"radio": {"bands": ["5"], "gain_dbi": 16.0, "beam_deg": 120.0, "range_km_quoted": 10.0}, "size_mm": [110, 450, 70],
			"look": {"body": "white", "antenna": "sector"}}))
	# --- airFiber / Wave ------------------------------------------------------
	rows.append(_d("ui_af60_lr", "airFiber", "AF60-LR", "airFiber 60 LR", "ptp_radio", _one(),
		[_poe_in(["passive24", "af"], [24.0, 57.0])], [8.0, 10.0, 14.0], 499.0, {"outdoor": true, "mount": ["pole"],
			"radio": {"bands": ["60", "5"], "gain_dbi": 38.0, "beam_deg": 1.0, "range_km_quoted": 12.0},
			"verify": ["power_in", "watts"], "size_mm": [120, 120, 90], "look": {"body": "white", "antenna": "dish", "dish_mm": 460.0}}))
	rows.append(_d("ui_wave_nano", "Wave", "Wave-Nano", "Wave Nano", "station", _one(),
		[_poe_in(["af", "at"], [44.0, 57.0])], [6.0, 8.0, 12.0], 199.0, {"outdoor": true, "mount": ["pole", "wall"],
			"radio": {"bands": ["60", "5"], "gain_dbi": 31.0, "beam_deg": 4.0, "range_km_quoted": 5.0}, "size_mm": [90, 90, 70],
			"verify": ["power_in", "watts", "cost_usd"], "look": {"body": "white", "antenna": "dish", "dish_mm": 260.0}}))
	rows.append(_d("ui_wave_pico", "Wave", "Wave-Pico", "Wave Pico", "station", _one(),
		[_poe_in(["af", "at"], [44.0, 57.0])], [5.0, 7.0, 10.0], 119.0, {"outdoor": true, "mount": ["pole", "wall"],
			"radio": {"bands": ["60", "5"], "gain_dbi": 23.0, "beam_deg": 8.0, "range_km_quoted": 1.0}, "size_mm": [110, 110, 45],
			"verify": ["power_in", "watts", "cost_usd"], "look": {"body": "white", "antenna": "panel"}}))
	# --- UniFi ----------------------------------------------------------------
	var ucg := [{"id": "wan", "kind": "rj45", "mbps": 2500, "role": "wan"}]
	ucg.append_array(_eth("lan", 4, 1000))
	rows.append(_d("ui_ucg_ultra", "UniFi", "UCG-Ultra", "Cloud Gateway Ultra", "gateway", ucg,
		[{"via": "usb_c", "adapter": "gen_adapter_usb_c_pd_100w", "v": [5.0, 20.0]}],
		[4.0, 6.0, 10.0], 129.0, {"routes": true, "dhcp": true, "size_mm": [141, 30, 128],
			"verify": ["power_in", "watts"], "look": {"body": "white", "shape": "cube", "screen": true}}))
	rows.append(_d("ui_ux", "UniFi", "UX", "UniFi Express", "ap",
		[{"id": "wan", "kind": "rj45", "mbps": 1000, "role": "wan"}, {"id": "lan1", "kind": "rj45", "mbps": 1000, "role": "lan"}],
		[{"via": "usb_c", "adapter": "gen_adapter_5v_usb_c", "v": [5.0, 5.0]}],
		[4.0, 6.0, 10.0], 149.0, {"routes": true, "dhcp": true, "wifi_bands": ["2.4", "5"], "wifi_ap": true,
			"size_mm": [98, 30, 98], "verify": ["ports", "watts"], "look": {"body": "white", "shape": "cube", "screen": true}}))
	rows.append(_d("ui_usw_flex_mini", "UniFi", "USW-Flex-Mini", "Switch Flex Mini", "switch", _eth("p", 5, 1000),
		[{"via": "usb_c", "adapter": "gen_adapter_5v_usb_c", "v": [5.0, 5.0]}, _poe_in(["af"], [44.0, 57.0], "p1")],
		[1.0, 1.5, 2.5], 29.0, {"size_mm": [107, 21, 70], "mass_kg": 0.13}))
	var lite8 := _eth("p", 8, 1000, 4, ["af", "at"], 30.0)
	rows.append(_d("ui_usw_lite_8_poe", "UniFi", "USW-Lite-8-PoE", "Switch Lite 8 PoE", "switch", lite8,
		[{"via": "ac_adapter", "adapter": "gen_adapter_54v_1a", "v": [54.0, 54.0]}],
		[3.0, 4.5, 7.0], 109.0, {"poe_budget_w": 52.0, "size_mm": [200, 30, 119], "mass_kg": 0.8,
			"mount": ["desk", "wall"]}))
	var flex := _eth("p", 5, 1000, 0)
	(flex[0] as Dictionary)["role"] = "uplink"
	for i in range(1, 5):
		(flex[i] as Dictionary)["poe_out"] = {"std": ["af"], "max_w": 15.4}
	rows.append(_d("ui_usw_flex", "UniFi", "USW-Flex", "Switch Flex", "switch", flex,
		[_poe_in(["at", "bt3"], [44.0, 57.0], "p1"), {"via": "ac_adapter", "adapter": "gen_adapter_54v_1a", "v": [54.0, 54.0]}],
		[2.0, 3.0, 5.0], 129.0, {"poe_budget_w": 46.0, "budget_from_input": true, "outdoor": true,
			"mount": ["pole", "wall"], "ip": "IP55", "verify": ["poe_budget_w"], "size_mm": [133, 34, 110]}))
	rows.append(_d("ui_u6_plus", "UniFi", "U6+", "U6+ access point", "ap", _one(),
		[_poe_in(["af", "at"], [44.0, 57.0])], [4.0, 6.0, 9.0], 129.0, {"wifi_bands": ["2.4", "5"], "wifi_ap": true,
			"mount": ["ceiling", "wall"], "size_mm": [160, 33, 160],
			"radio": {"bands": ["2.4", "5"], "gain_dbi": 4.0, "beam_deg": 360.0}}))
	rows.append(_d("ui_u6_mesh", "UniFi", "U6-Mesh", "U6 Mesh (outdoor)", "mesh_ap", _one(),
		[_poe_in(["af", "at"], [44.0, 57.0])], [6.0, 8.0, 12.0], 179.0, {"wifi_bands": ["2.4", "5"], "wifi_ap": true,
			"outdoor": true, "ip": "IP55", "mount": ["pole", "wall"], "verify": ["power_in"], "size_mm": [50, 220, 50],
			"radio": {"bands": ["2.4", "5"], "gain_dbi": 4.0, "beam_deg": 360.0}}))
	rows.append(_d("ui_u7_pro", "UniFi", "U7-Pro", "U7 Pro access point", "ap", _one("eth0", 2500),
		[_poe_in(["at"], [50.0, 57.0])], [10.0, 14.0, 21.0], 189.0, {"wifi_bands": ["2.4", "5", "6"], "wifi_ap": true,
			"mount": ["ceiling", "wall"], "size_mm": [206, 46, 206], "radio": {"bands": ["2.4", "5", "6"], "gain_dbi": 5.0, "beam_deg": 360.0}}))
	# --- PoE injectors and adapters -------------------------------------------
	rows.append(_injector("ui_u_poe_af", "UniFi", "U-POE-af", "PoE injector (802.3af)", ["af"], 15.4, 15.0))
	rows.append(_injector("ui_u_poe_at", "UniFi", "U-POE-at", "PoE+ injector (802.3at)", ["af", "at"], 30.0, 25.0))
	rows.append(_injector("ui_poe_24_24w", "airMAX", "POE-24-24W-G", "24 V passive PoE injector (24 W)", ["passive24"], 24.0, 9.0))
	rows.append(_injector("ui_poe_24_12w", "airMAX", "POE-24-12W-G", "24 V passive PoE injector (12 W)", ["passive24"], 12.0, 8.0))
	rows.append(_d("ui_ins_3af", "UniFi", "INS-3AF-I-G", "Instant 802.3af adapter (to 24 V passive)", "poe_adapter",
		[{"id": "in", "kind": "rj45", "mbps": 1000, "role": "in"},
			{"id": "out", "kind": "rj45", "mbps": 1000, "role": "out", "poe_out": {"std": ["passive24"], "max_w": 11.5}}],
		[_poe_in(["af", "at"], [44.0, 57.0], "in")], [0.3, 0.5, 1.0], 19.0,
		{"poe_budget_w": 11.5, "budget_from_input": true, "size_mm": [70, 25, 25], "mass_kg": 0.04,
			"verify": ["model", "poe_budget_w"]}))
	# --- Uplinks ----------------------------------------------------------------
	rows.append(_d("gen_starlink_std", "Starlink", "Starlink Standard", "Starlink Standard kit", "uplink",
		[{"id": "lan1", "kind": "rj45", "mbps": 1000, "role": "lan"}, {"id": "lan2", "kind": "rj45", "mbps": 1000, "role": "lan"}],
		[{"via": "ac_adapter", "adapter": "gen_psu_internal", "v": [100.0, 240.0]}],
		[40.0, 60.0, 100.0], 349.0, {"routes": true, "dhcp": true, "wifi_bands": ["2.4", "5"], "wifi_ap": true,
			"outdoor": false, "mount": ["roof", "pole"], "source": "starlink.com specifications (transcribed, not verified)",
			"verify": ["ports", "watts"], "size_mm": [594, 40, 383], "look": {"body": "white", "antenna": "starlink"}}))
	rows.append(_d("gen_starlink_mini", "Starlink", "Starlink Mini", "Starlink Mini", "uplink", [],
		[{"via": "dc_barrel", "adapter": "gen_adapter_usb_c_pd_100w", "v": [12.0, 48.0]}, {"via": "usb_c", "adapter": "gen_adapter_usb_c_pd_100w", "v": [20.0, 20.0]}],
		[20.0, 30.0, 40.0], 499.0, {"routes": true, "dhcp": true, "wifi_bands": ["2.4", "5"], "wifi_ap": true,
			"outdoor": true, "mount": ["roof", "pole"], "source": "starlink.com specifications (transcribed, not verified)",
			"verify": ["ports", "watts"], "size_mm": [298, 38, 259], "look": {"body": "white", "antenna": "starlink"}}))
	var lte := [{"id": "wan", "kind": "rj45", "mbps": 1000, "role": "wan"}]
	lte.append_array(_eth("lan", 3, 1000))
	rows.append(_d("gen_lte_modem", "generic", "4G/5G router", "4G/5G cellular router", "uplink", lte,
		[{"via": "dc_barrel", "adapter": "gen_adapter_12v_1a", "v": [9.0, 24.0]}], [5.0, 8.0, 12.0], 150.0,
		{"routes": true, "dhcp": true, "wifi_bands": ["2.4", "5"], "wifi_ap": true, "size_mm": [190, 35, 125]}))
	rows.append(_d("gen_fiber_ont", "generic", "ONT", "Fiber terminal (ONT)", "modem", _one("lan1"),
		[{"via": "dc_barrel", "adapter": "gen_adapter_12v_1a", "v": [12.0, 12.0]}], [3.0, 5.0, 8.0], 60.0,
		{"size_mm": [140, 30, 100], "look": {"body": "white"}}))
	# --- Generic network gear -------------------------------------------------
	var gr := [{"id": "wan", "kind": "rj45", "mbps": 1000, "role": "wan"}]
	gr.append_array(_eth("lan", 4, 1000))
	rows.append(_d("gen_router", "generic", "Router", "Router", "router", gr,
		[{"via": "dc_barrel", "adapter": "gen_adapter_12v_1a", "v": [12.0, 12.0]}], [3.0, 5.0, 8.0], 60.0,
		{"routes": true, "dhcp": true}))
	rows.append(_d("gen_switch", "generic", "Switch", "8-port switch", "switch", _eth("p", 8, 1000),
		[{"via": "dc_barrel", "adapter": "gen_adapter_12v_1a", "v": [12.0, 12.0]}], [2.0, 3.0, 5.0], 39.0))
	rows.append(_d("gen_ap_wifi6", "generic", "Wi-Fi 6 AP", "Wi-Fi 6 access point", "ap", _one(),
		[_poe_in(["af", "at"], [44.0, 57.0]), {"via": "dc_barrel", "adapter": "gen_adapter_12v_1a", "v": [12.0, 12.0]}], [5.0, 7.0, 11.0], 90.0, {"wifi_bands": ["2.4", "5"], "wifi_ap": true, "size_mm": [180, 35, 180],
			"look": {"body": "white"}}))
	rows.append(_d("gen_poe_splitter", "generic", "PoE splitter", "PoE splitter (802.3af to 5 V / 12 V)", "splitter",
		[{"id": "in", "kind": "rj45", "mbps": 100, "role": "in"}],
		[_poe_in(["af", "at"], [44.0, 57.0], "in")], [0.3, 0.5, 1.0], 15.0, {"dc_out_w": 10.0}))
	# --- Servers, computers, boards, cameras ---------------------------------
	rows.append(_d("gen_rpi4", "generic", "Raspberry Pi 4", "Raspberry Pi 4 (Home Assistant)", "server", _one(),
		[{"via": "usb_c", "adapter": "gen_adapter_5v_usb_c", "v": [5.0, 5.0]}], [2.7, 4.0, 7.0], 75.0,
		{"size_mm": [94, 30, 64], "look": {"body": "red"}}))
	rows.append(_d("gen_rpi5", "generic", "Raspberry Pi 5", "Raspberry Pi 5 (Home Assistant)", "server", _one(),
		[{"via": "usb_c", "adapter": "gen_adapter_5v_usb_c", "v": [5.0, 5.0]}], [3.0, 5.0, 12.0], 95.0,
		{"size_mm": [94, 30, 64], "look": {"body": "red"}}))
	rows.append(_d("gen_mini_pc_n100", "generic", "N100 mini PC", "Mini PC (Beelink class, Home Assistant)", "server", _one(),
		[{"via": "dc_barrel", "adapter": "gen_adapter_12v_3a", "v": [12.0, 12.0]}], [6.0, 9.0, 25.0], 180.0,
		{"size_mm": [120, 40, 120]}))
	rows.append(_d("gen_rack_server", "generic", "1U server", "Rack server", "server", _eth("eth", 2, 1000),
		[{"via": "ac_iec", "adapter": "gen_psu_internal", "v": [100.0, 240.0]}], [70.0, 110.0, 250.0], 900.0,
		{"mount": ["rack_19"], "size_mm": [440, 44, 600], "mass_kg": 12.0}))
	rows.append(_d("gen_laptop", "generic", "Laptop", "Laptop", "computer", _one(),
		[{"via": "usb_c", "adapter": "gen_adapter_usb_c_pd_100w", "v": [20.0, 20.0]}], [8.0, 20.0, 60.0], 900.0,
		{"wifi_bands": ["2.4", "5"], "size_mm": [320, 20, 220], "look": {"body": "silver"}}))
	rows.append(_d("gen_desktop", "generic", "Desktop PC", "Desktop computer", "computer", _one(),
		[{"via": "ac_iec", "adapter": "gen_psu_internal", "v": [100.0, 240.0]}], [40.0, 90.0, 300.0], 1200.0,
		{"size_mm": [200, 420, 400]}))
	rows.append(_d("this_computer", "generic", "This computer", "This computer (runs the game)", "computer", _one(),
		[{"via": "usb_c", "adapter": "gen_adapter_usb_c_pd_100w", "v": [20.0, 20.0]}], [8.0, 20.0, 60.0], 0.0,
		{"wifi_bands": ["2.4", "5"], "source": "estimate (Godot cannot measure the computer's draw)",
			"size_mm": [320, 20, 220], "look": {"body": "silver"}}))
	rows.append(_d("esp_board", "generic", "ESP board", "ESP sensor board", "board", [],
		[{"via": "usb_c", "adapter": "gen_adapter_5v_usb_c", "v": [5.0, 5.0]}], [0.4, 0.7, 1.2], 12.0,
		{"wifi_bands": ["2.4"], "size_mm": [55, 15, 28], "mass_kg": 0.02, "look": {"body": "pcb"}}))
	rows.append(_d("gen_ip_camera", "generic", "IP camera", "IP camera (PoE)", "camera", _one("eth0", 100),
		[_poe_in(["af", "at"], [44.0, 57.0])], [3.0, 4.5, 6.0], 70.0, {"outdoor": true, "mount": ["wall", "pole"], "size_mm": [80, 80, 180],
			"look": {"body": "white"}}))
	# --- More UniFi -----------------------------------------------------------
	var udr := [{"id": "wan", "kind": "rj45", "mbps": 1000, "role": "wan"}]
	udr.append_array(_eth("lan", 4, 1000, 2, ["af"], 15.4))
	rows.append(_d("ui_udr", "UniFi", "UDR", "Dream Router", "gateway", udr,
		[{"via": "ac_iec", "adapter": "gen_psu_internal", "v": [100.0, 240.0]}], [8.0, 12.0, 20.0], 199.0,
		{"routes": true, "dhcp": true, "wifi_bands": ["2.4", "5"], "wifi_ap": true, "poe_budget_w": 10.0,
			"size_mm": [110, 184, 110], "verify": ["poe_budget_w", "watts"],
			"look": {"body": "white", "shape": "cube", "screen": true}}))
	var udm := [{"id": "wan", "kind": "rj45", "mbps": 1000, "role": "wan"},
		{"id": "wan2", "kind": "sfp", "mbps": 10000, "role": "wan"}]
	udm.append_array(_eth("lan", 8, 1000))
	udm.append({"id": "sfp1", "kind": "sfp", "mbps": 10000, "role": "uplink"})
	rows.append(_d("ui_udm_pro", "UniFi", "UDM-Pro", "Dream Machine Pro", "gateway", udm,
		[{"via": "ac_iec", "adapter": "gen_psu_internal", "v": [100.0, 240.0]}], [20.0, 33.0, 50.0], 379.0,
		{"routes": true, "dhcp": true, "mount": ["rack_19"], "size_mm": [442, 44, 285], "mass_kg": 4.0,
			"verify": ["watts"], "look": {"body": "white", "screen": true, "bays": 1}}))
	var ucgm := [{"id": "wan", "kind": "rj45", "mbps": 2500, "role": "wan"}]
	ucgm.append_array(_eth("lan", 4, 2500))
	rows.append(_d("ui_ucg_max", "UniFi", "UCG-Max", "Cloud Gateway Max", "gateway", ucgm,
		[{"via": "usb_c", "adapter": "gen_adapter_usb_c_pd_100w", "v": [5.0, 20.0]}], [6.0, 9.0, 16.0], 279.0,
		{"routes": true, "dhcp": true, "size_mm": [118, 130, 118], "verify": ["power_in", "watts", "cost_usd"],
			"look": {"body": "white", "shape": "cube", "screen": true}}))
	rows.append(_d("ui_usw_lite_16_poe", "UniFi", "USW-Lite-16-PoE", "Switch Lite 16 PoE", "switch",
		_eth("p", 16, 1000, 8, ["af", "at"], 30.0),
		[{"via": "ac_iec", "adapter": "gen_psu_internal", "v": [100.0, 240.0]}], [6.0, 9.0, 14.0], 199.0,
		{"poe_budget_w": 45.0, "size_mm": [192, 44, 185], "mass_kg": 1.3, "mount": ["desk", "wall"]}))
	var u24 := _eth("p", 24, 1000, 16, ["af", "at"], 30.0)
	u24.append_array([{"id": "sfp1", "kind": "sfp", "mbps": 1000, "role": "uplink"},
		{"id": "sfp2", "kind": "sfp", "mbps": 1000, "role": "uplink"}])
	rows.append(_d("ui_usw_24_poe", "UniFi", "USW-24-PoE", "Switch 24 PoE", "switch", u24,
		[{"via": "ac_iec", "adapter": "gen_psu_internal", "v": [100.0, 240.0]}], [10.0, 15.0, 25.0], 379.0,
		{"poe_budget_w": 95.0, "mount": ["rack_19"], "size_mm": [442, 44, 285], "mass_kg": 3.0}))
	var ultra := _eth("p", 8, 1000, 0)
	(ultra[0] as Dictionary)["role"] = "uplink"
	for i in range(1, 8):
		(ultra[i] as Dictionary)["poe_out"] = {"std": ["af", "at"], "max_w": 30.0}
	rows.append(_d("ui_usw_ultra", "UniFi", "USW-Ultra", "Switch Ultra", "switch", ultra,
		[_poe_in(["bt3", "at"], [44.0, 57.0], "p1"), {"via": "ac_adapter", "adapter": "gen_adapter_54v_1a", "v": [52.0, 54.0]}],
		[2.0, 3.0, 5.0], 99.0, {"poe_budget_w": 42.0, "budget_from_input": true, "size_mm": [128, 34, 110],
			"mount": ["desk", "wall"], "verify": ["poe_budget_w", "power_in"]}))
	rows.append(_d("ui_u6_lite", "UniFi", "U6-Lite", "U6 Lite access point", "ap", _one(),
		[_poe_in(["af", "at"], [44.0, 57.0])], [5.0, 8.0, 12.0], 99.0, {"wifi_bands": ["2.4", "5"], "wifi_ap": true,
			"mount": ["ceiling", "wall"], "size_mm": [160, 33, 160],
			"radio": {"bands": ["2.4", "5"], "gain_dbi": 3.0, "beam_deg": 360.0}}))
	rows.append(_d("ui_u6_lr", "UniFi", "U6-LR", "U6 Long-Range access point", "ap", _one(),
		[_poe_in(["at"], [50.0, 57.0])], [8.0, 12.0, 16.5], 179.0, {"wifi_bands": ["2.4", "5"], "wifi_ap": true,
			"mount": ["ceiling", "wall"], "size_mm": [220, 48, 220],
			"radio": {"bands": ["2.4", "5"], "gain_dbi": 6.0, "beam_deg": 360.0}}))
	rows.append(_d("ui_u6_pro", "UniFi", "U6-Pro", "U6 Pro access point", "ap", _one(),
		[_poe_in(["at"], [50.0, 57.0])], [8.0, 10.0, 13.0], 159.0, {"wifi_bands": ["2.4", "5"], "wifi_ap": true,
			"mount": ["ceiling", "wall"], "size_mm": [197, 35, 197],
			"radio": {"bands": ["2.4", "5"], "gain_dbi": 5.0, "beam_deg": 360.0}}))
	rows.append(_d("ui_u7_outdoor", "UniFi", "U7-Outdoor", "U7 Outdoor access point", "mesh_ap", _one(),
		[_poe_in(["at"], [50.0, 57.0])], [10.0, 14.0, 20.0], 199.0, {"wifi_bands": ["2.4", "5", "6"], "wifi_ap": true,
			"outdoor": true, "ip": "IP67", "mount": ["pole", "wall"], "size_mm": [60, 300, 60],
			"verify": ["watts", "cost_usd"], "radio": {"bands": ["2.4", "5", "6"], "gain_dbi": 5.0, "beam_deg": 360.0}}))
	rows.append(_d("ui_uap_ac_m", "UniFi", "UAP-AC-M", "AC Mesh (outdoor)", "mesh_ap", _one(),
		[_poe_in(["passive24", "af"], [24.0, 57.0])], [4.0, 6.0, 8.5], 99.0, {"wifi_bands": ["2.4", "5"], "wifi_ap": true,
			"outdoor": true, "mount": ["pole", "wall"], "size_mm": [46, 353, 34],
			"radio": {"bands": ["2.4", "5"], "gain_dbi": 3.0, "beam_deg": 360.0}}))
	rows.append(_d("ui_ubb", "UniFi", "UBB", "Building-to-Building Bridge (one end)", "ptp_radio", _one(),
		[_poe_in(["passive24"], [24.0, 24.0])], [6.0, 8.0, 12.0], 249.0, {"outdoor": true, "mount": ["pole", "wall"],
			"radio": {"bands": ["60", "5"], "gain_dbi": 23.0, "beam_deg": 3.0, "range_km_quoted": 0.5},
			"size_mm": [120, 120, 60], "verify": ["power_in", "cost_usd"], "look": {"body": "white", "antenna": "panel"}}))
	rows.append(_d("ui_g5_bullet", "UniFi", "UVC-G5-Bullet", "G5 Bullet camera", "camera", _one("eth0", 100),
		[_poe_in(["af", "at"], [44.0, 57.0])], [2.5, 3.5, 4.5], 129.0, {"outdoor": true, "mount": ["wall", "pole"],
			"size_mm": [70, 70, 160]}))
	rows.append(_d("ui_g4_instant", "UniFi", "UVC-G4-INS", "G4 Instant camera (Wi-Fi)", "camera", [],
		[{"via": "usb_c", "adapter": "gen_adapter_5v_usb_c", "v": [5.0, 5.0]}], [2.0, 3.0, 4.0], 119.0,
		{"wifi_bands": ["2.4", "5"], "size_mm": [46, 46, 46], "verify": ["watts"], "look": {"body": "white", "shape": "cam_cube"}}))
	# --- More airMAX ----------------------------------------------------------
	rows.append(_d("ui_ns_5ac", "airMAX", "NS-5AC", "NanoStation 5AC", "station", _one(),
		[_poe_in(p24, AIRMAX_V)], [4.0, 5.0, 8.5], 99.0, {"outdoor": true, "mount": ["pole", "wall"],
			"radio": {"bands": ["5"], "gain_dbi": 16.0, "beam_deg": 45.0, "range_km_quoted": 15.0},
			"size_mm": [85, 230, 55], "look": {"body": "white", "antenna": "panel"}}))
	rows.append(_d("ui_ps_5ac", "airMAX", "PS-5AC", "PrismStation 5AC", "ptmp_ap", _one(),
		[_poe_in(p24, AIRMAX_V)], [5.0, 6.0, 8.5], 199.0, {"outdoor": true, "mount": ["pole"],
			"radio": {"bands": ["5"], "gain_dbi": 0.0, "beam_deg": 0.0, "needs_antenna": true},
			"size_mm": [90, 210, 60], "verify": ["cost_usd"], "look": {"body": "white", "shape": "panel"}}))
	# --- Other makers ---------------------------------------------------------
	var hap := _eth("eth", 5, 1000)
	(hap[0] as Dictionary)["role"] = "wan"
	rows.append(_d("mt_hap_ax2", "generic", "hAP ax2", "MikroTik hAP ax2 (Wi-Fi 6 router)", "router", hap,
		[{"via": "dc_barrel", "adapter": "gen_adapter_12v_1a", "v": [12.0, 28.0]}, _poe_in(["af", "at"], [18.0, 57.0], "eth1")],
		[4.0, 7.0, 14.0], 99.0, {"brand": "MikroTik", "routes": true, "dhcp": true, "wifi_bands": ["2.4", "5"],
			"wifi_ap": true, "size_mm": [180, 40, 120], "source": "mikrotik.com product page (transcribed, not verified)",
			"verify": ["watts", "cost_usd"], "look": {"body": "white", "shape": "desk"}}))
	rows.append(_d("tp_sg1008p", "generic", "TL-SG1008P", "TP-Link 8-port PoE switch (TL-SG1008P)", "switch",
		_eth("p", 8, 1000, 4, ["af", "at"], 30.0),
		[{"via": "ac_adapter", "adapter": "gen_adapter_54v_1a", "v": [53.5, 53.5]}], [1.5, 3.0, 5.0], 55.0,
		{"brand": "TP-Link", "poe_budget_w": 64.0, "size_mm": [158, 26, 101], "mass_kg": 0.6,
			"source": "tp-link.com product page (transcribed, not verified)", "verify": ["watts", "cost_usd"]}))
	var beryl := [{"id": "wan", "kind": "rj45", "mbps": 2500, "role": "wan"}, {"id": "lan1", "kind": "rj45", "mbps": 1000, "role": "lan"}]
	rows.append(_d("gl_mt3000", "generic", "GL-MT3000", "GL.iNet Beryl AX (travel router)", "router", beryl,
		[{"via": "usb_c", "adapter": "gen_adapter_5v_usb_c", "v": [5.0, 5.0]}], [3.0, 5.0, 8.0], 90.0,
		{"brand": "GL.iNet", "routes": true, "dhcp": true, "wifi_bands": ["2.4", "5"], "wifi_ap": true,
			"size_mm": [120, 35, 80], "source": "gl-inet.com product page (transcribed, not verified)",
			"verify": ["watts", "cost_usd"], "look": {"body": "dark", "shape": "modem"}}))
	rows.append(_d("ha_green", "generic", "Home Assistant Green", "Home Assistant Green", "server", _one(),
		[{"via": "dc_barrel", "adapter": "gen_adapter_12v_1a", "v": [12.0, 12.0]}], [1.7, 3.0, 5.0], 99.0,
		{"brand": "Nabu Casa", "size_mm": [112, 32, 112], "source": "home-assistant.io product page (transcribed, not verified)",
			"verify": ["watts"], "look": {"body": "grey", "shape": "minipc"}}))
	rows.append(_d("ha_yellow", "generic", "Home Assistant Yellow", "Home Assistant Yellow (PoE)", "server", _one(),
		[_poe_in(["af"], [44.0, 57.0]), {"via": "dc_barrel", "adapter": "gen_adapter_12v_1a", "v": [12.0, 12.0]}],
		[3.0, 4.5, 8.0], 150.0, {"brand": "Nabu Casa", "size_mm": [110, 40, 110],
			"source": "home-assistant.io product page (transcribed, not verified)", "verify": ["watts", "cost_usd"],
			"look": {"body": "yellow", "shape": "minipc"}}))
	rows.append(_d("gen_nas_2bay", "generic", "2-bay NAS", "2-bay NAS (backups, video)", "server", _one(),
		[{"via": "dc_barrel", "adapter": "gen_adapter_12v_3a", "v": [12.0, 12.0]}], [5.0, 15.0, 22.0], 300.0,
		{"size_mm": [108, 166, 233], "mass_kg": 1.3, "look": {"body": "dark", "shape": "nas"}}))
	rows.append(_d("olimex_esp32_poe", "generic", "ESP32-POE", "ESP32 board with Ethernet + PoE (Olimex class)", "board",
		_one("eth0", 100), [_poe_in(["af"], [37.0, 57.0]), {"via": "usb_c", "adapter": "gen_adapter_5v_usb_c", "v": [5.0, 5.0]}],
		[0.6, 1.0, 1.6], 30.0, {"brand": "Olimex", "size_mm": [80, 18, 28], "mass_kg": 0.03,
			"source": "olimex.com product page (transcribed, not verified)", "verify": ["watts"], "look": {"body": "pcb"}}))
	rows.append(_d("gen_tablet", "generic", "Tablet", "Tablet", "computer", [],
		[{"via": "usb_c", "adapter": "gen_adapter_5v_usb_c", "v": [5.0, 5.0]}], [1.5, 4.0, 10.0], 300.0,
		{"wifi_bands": ["2.4", "5"], "size_mm": [250, 8, 175], "look": {"body": "dark", "shape": "tablet"}}))
	rows.append(_d("gen_phone_hotspot", "generic", "Phone hotspot", "Phone (mobile hotspot)", "uplink", [],
		[{"via": "usb_c", "adapter": "gen_adapter_5v_usb_c", "v": [5.0, 5.0]}], [1.0, 3.0, 6.0], 0.0,
		{"routes": true, "dhcp": true, "wifi_bands": ["2.4", "5"], "wifi_ap": true, "size_mm": [75, 8, 155],
			"look": {"body": "dark", "shape": "tablet"}}))
	return rows


static func _injector(id: String, line: String, model: String, name: String, std: Array, max_w: float, cost: float) -> Dictionary:
	return _d(id, line, model, name, "injector",
		[{"id": "lan", "kind": "rj45", "mbps": 1000, "role": "in"},
			{"id": "poe", "kind": "rj45", "mbps": 1000, "role": "out", "poe_out": {"std": std, "max_w": max_w}}],
		[{"via": "ac_adapter", "adapter": "gen_psu_internal", "v": [100.0, 240.0]}],
		[0.3, 0.5, 1.0], cost, {"poe_budget_w": max_w, "size_mm": [90, 35, 50], "mass_kg": 0.12,
			"psu_eff": 0.87})


# ------------------------------------------------------------------ UISP

## UISP model codes (identification.model) → catalog ids (Phase 5). Codes are
## as UISP reports them on the user's version; unknown codes fall back by the
## device's UISP type (uisp_fallback). Transcribed, not verified against a
## real instance: the shape probe is how the user checks.
const UISP_MODELS := {
	"ER-X": "ui_er_x", "ER-X-SFP": "ui_er_x_sfp",
	"UISP-R": "ui_uisp_r", "UISP-R-PRO": "ui_uisp_r_pro", "UISP-S": "ui_uisp_s", "UISP-S-PLUS": "ui_uisp_s_plus",
	"UISP-CONSOLE": "ui_uisp_console",
	"LBE-5AC-GEN2": "ui_lbe_5ac_gen2", "LBE-5AC-LR": "ui_lbe_5ac_lr", "LOCO5AC": "ui_loco5ac",
	"NBE-5AC-GEN2": "ui_nbe_5ac_gen2", "PBE-5AC-GEN2": "ui_pbe_5ac_gen2", "RP-5AC-GEN2": "ui_rp_5ac_gen2",
	"AM-5AC21-60": "ui_am_5ac21_60", "LAP-120": "ui_lap_120", "AF60-LR": "ui_af60_lr",
	"WAVE-NANO": "ui_wave_nano", "WAVE-PICO": "ui_wave_pico", "NS-5AC": "ui_ns_5ac", "PS-5AC": "ui_ps_5ac",
	"UCG-ULTRA": "ui_ucg_ultra", "UCG-MAX": "ui_ucg_max", "UX": "ui_ux", "UDR": "ui_udr", "UDM-PRO": "ui_udm_pro",
	"USW-FLEX-MINI": "ui_usw_flex_mini", "USW-LITE-8-POE": "ui_usw_lite_8_poe", "USW-FLEX": "ui_usw_flex",
	"USW-LITE-16-POE": "ui_usw_lite_16_poe", "USW-24-POE": "ui_usw_24_poe", "USW-ULTRA": "ui_usw_ultra",
	"U6-PLUS": "ui_u6_plus", "U6+": "ui_u6_plus", "U6-MESH": "ui_u6_mesh", "U7-PRO": "ui_u7_pro",
	"U6-LITE": "ui_u6_lite", "U6-LR": "ui_u6_lr", "U6-PRO": "ui_u6_pro", "U7-OUTDOOR": "ui_u7_outdoor",
	"UAP-AC-M": "ui_uap_ac_m", "UBB": "ui_ubb", "INS-3AF-USB": "ui_ins_3af", "INS-3AF": "ui_ins_3af",
}
## By UISP device type / role when the model is unknown: a generic of the
## same class.
const UISP_TYPE_FALLBACK := {
	"erouter": "gen_router", "router": "gen_router", "onu": "gen_fiber_ont", "olt": "gen_router",
	"eswitch": "gen_switch", "uswitch": "gen_switch", "switch": "gen_switch",
	"uap": "gen_ap_wifi6", "ap": "gen_ap_wifi6",
	"airmax": "ui_lbe_5ac_gen2", "airfiber": "ui_af60_lr", "wave": "ui_wave_nano", "station": "ui_lbe_5ac_gen2",
}


## The catalog id for a UISP device row ({model, type, role}); `exact` false
## when it is a stand-in.
static func uisp_model(row_in: Dictionary) -> Dictionary:
	var code := str(row_in.get("model", "")).strip_edges().to_upper()
	if UISP_MODELS.has(code):
		return {"id": str(UISP_MODELS[code]), "exact": true}
	for k in [str(row_in.get("type", "")).to_lower(), str(row_in.get("role", "")).to_lower()]:
		if UISP_TYPE_FALLBACK.has(k):
			return {"id": str(UISP_TYPE_FALLBACK[k]), "exact": false}
	return {"id": "gen_router", "exact": false}
