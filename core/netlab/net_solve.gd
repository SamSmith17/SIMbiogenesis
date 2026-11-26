class_name NetSolve
extends RefCounted
## Solves a network design (plans/NETWORK_DESIGNER_PLAN.md §3): who powers
## whom (PoE cascades included), PoE budgets, ports, link speeds and losses,
## each device's wall draw, who can reach the server and the internet, the
## single points of failure, the bill of materials and the checks.
##
## solve(spec) → {
##   spec,                                     # resolved
##   devices: {uid: {uid, label, model, row, ports: {pid: {link, peer}},
##                   power: {via, input, adapter, source, source_port, std, ok, why},
##                   powered, depth, own: {typ, max}, load: {typ, max},
##                   wall: {typ, max}}},
##   links:   {uid: {kind, mbps, poe_std, length_m, loss_w, fault}},
##   pse:     {uid: {budget_w, used_w, used_typ_w, ports_used}},
##   paths:   {uid: {server, internet}},
##   spof:    [{uid, loses: [uids]}],
##   totals:  {w_typ, w_max, kwh_day, usd, cable_m},
##   bom, checks }
## Cached (LRU of CACHE_MAX) on NetSpec.key_of: the result is SHARED, never
## write into it.
##
## Pure and autoload-free.

const CACHE_MAX := 32
## Nominal link speeds for links with no port (estimates for a real link at
## a modest distance, not the maker's headline figure).
const WIFI_MBPS := 200
const PTP_MBPS := 400
const DEFAULT_EFF := 0.87

static var _cache: Dictionary = {}
static var _order: Array = []
static var solves := 0


static func solve(spec_in: Dictionary) -> Dictionary:
	var key := NetSpec.key_of(spec_in)
	if _cache.has(key):
		_order.erase(key)
		_order.append(key)
		var hit: Dictionary = _cache[key]
		return hit
	var d := _solve(NetSpec.resolve(spec_in))
	solves += 1
	_cache[key] = d
	_order.append(key)
	while _order.size() > CACHE_MAX:
		_cache.erase(_order.pop_front())
	return d


static func clear_cache() -> void:
	_cache.clear()
	_order.clear()


static func _solve(spec: Dictionary) -> Dictionary:
	var devs := {}
	for dv in spec["devices"] as Array:
		var dd := dv as Dictionary
		var r := NetSpec.row_of(dd)
		var w: Dictionary = r.get("watts", {}) as Dictionary
		devs[str(dd["uid"])] = {"uid": str(dd["uid"]), "label": str(dd.get("label", "")),
			"model": str(dd.get("model", "")), "row": r, "opts": dd.get("opts", {}),
			"place": dd.get("place", {}), "ports": {},
			"power": {}, "powered": false, "depth": -1,
			"own": {"typ": float(w.get("typ", 0.0)), "max": float(w.get("max", 0.0))},
			"load": {"typ": 0.0, "max": 0.0}, "wall": {"typ": 0.0, "max": 0.0}}
	var links := {}
	for lv in spec["links"] as Array:
		var l := lv as Dictionary
		var a: Dictionary = l["a"]
		var b: Dictionary = l["b"]
		var au := str(a.get("dev", ""))
		var bu := str(b.get("dev", ""))
		if not devs.has(au) or not devs.has(bu):
			continue
		var kind := str(l.get("kind", "ethernet"))
		var mbps := 0
		if kind == "wifi":
			mbps = WIFI_MBPS
		elif kind == "ptp":
			mbps = PTP_MBPS
		else:
			var pa := NetCatalog.port(devs[au]["row"], str(a.get("port", "")))
			var pb := NetCatalog.port(devs[bu]["row"], str(b.get("port", "")))
			mbps = mini(int(pa.get("mbps", 1000)), int(pb.get("mbps", 1000)))
			(devs[au]["ports"] as Dictionary)[str(a.get("port", ""))] = {"link": str(l["uid"]), "peer": b}
			(devs[bu]["ports"] as Dictionary)[str(b.get("port", ""))] = {"link": str(l["uid"]), "peer": a}
		var max_m := float((ScadaNet.KINDS.get("ethernet", {}) as Dictionary).get("max_m", 100.0))
		var fault := ""
		if kind == "ethernet" and float(l.get("length_m", -1.0)) > max_m:
			fault = "ethernet_100m"
		links[str(l["uid"])] = {"uid": str(l["uid"]), "a": a, "b": b, "kind": kind, "mbps": mbps,
			"poe_std": "", "length_m": float(l.get("length_m", -1.0)), "loss_w": 0.0, "loss_typ_w": 0.0,
			"fault": fault, "cable": str(l.get("cable", "")), "outdoor": bool(l.get("outdoor", false)),
			"poe_issue": {}}
	# --- choose each device's power input ------------------------------------
	for uid in devs:
		_choose_power(devs[uid], devs, links)
	# --- who is powered (PoE cascades: a PSE must be powered to feed) --------
	for uid in devs:
		var pw: Dictionary = devs[uid]["power"]
		if bool(pw.get("ok", false)) and str(pw.get("via", "")) != "poe":
			devs[uid]["powered"] = true
			devs[uid]["depth"] = 0
	for _i in devs.size() + 1:
		var changed := false
		for uid in devs:
			var dv: Dictionary = devs[uid]
			if bool(dv["powered"]):
				continue
			var pw: Dictionary = dv["power"]
			if str(pw.get("via", "")) == "poe" and bool(pw.get("ok", false)):
				var src: Dictionary = devs.get(str(pw.get("source", "")), {}) as Dictionary
				if not src.is_empty() and bool(src["powered"]):
					dv["powered"] = true
					dv["depth"] = int(src["depth"]) + 1
					changed = true
		if not changed:
			break
	# --- loads bottom up, PSE budgets -----------------------------------------
	var pse := {}
	for uid in devs:
		_load(uid, devs, links, {})
	for uid in devs:
		var dv: Dictionary = devs[uid]
		var r: Dictionary = dv["row"]
		var budget := float(r.get("poe_budget_w", 0.0))
		var has_pse := false
		for p in r.get("ports", []) as Array:
			if (p as Dictionary).has("poe_out"):
				has_pse = true
		if not has_pse:
			continue
		if bool(r.get("budget_from_input", false)) and str((dv["power"] as Dictionary).get("via", "")) == "poe":
			var std := str((dv["power"] as Dictionary).get("std", ""))
			var src_port := _source_port_max(dv, devs)
			budget = minf(budget, NetPoe.pd_w(std, src_port) - float(dv["own"]["max"]))
		var used := 0.0
		var used_typ := 0.0
		var n := 0
		for c in _children(uid, devs):
			var cl: Dictionary = links.get(str((devs[c]["power"] as Dictionary).get("link", "")), {}) as Dictionary
			used += float(devs[c]["load"]["max"]) + float(cl.get("loss_w", 0.0))
			used_typ += float(devs[c]["load"]["typ"]) + float(cl.get("loss_typ_w", 0.0))
			n += 1
		pse[uid] = {"budget_w": maxf(budget, 0.0), "used_w": used, "used_typ_w": used_typ, "ports_used": n}
	# --- wall draw --------------------------------------------------------------
	var w_typ := 0.0
	var w_max := 0.0
	for uid in devs:
		var dv: Dictionary = devs[uid]
		var pw: Dictionary = dv["power"]
		if not bool(dv["powered"]) or str(pw.get("via", "")) == "poe" or str(pw.get("via", "")) == "none":
			continue
		var eff := _eff(dv)
		dv["wall"] = {"typ": float(dv["load"]["typ"]) / eff, "max": float(dv["load"]["max"]) / eff}
		w_typ += float(dv["wall"]["typ"])
		w_max += float(dv["wall"]["max"])
	# --- reach -------------------------------------------------------------------
	var adj := _adjacency(devs, links)
	var paths := {}
	var servers: Array = []
	var uplinks: Array = []
	for uid in devs:
		var cls := str(devs[uid]["row"].get("class", ""))
		if cls == "server" and bool(devs[uid]["powered"]):
			servers.append(uid)
		if cls in ["uplink", "modem"] and bool(devs[uid]["powered"]):
			uplinks.append(uid)
	var to_server := _reach(servers, devs, adj, "")
	var to_net := _reach(uplinks, devs, adj, "")
	for uid in devs:
		paths[uid] = {"server": to_server.has(uid), "internet": to_net.has(uid),
			"hops": int(to_server.get(uid, -1))}
	# --- single points of failure ------------------------------------------------
	var spof: Array = []
	var base: Dictionary = to_server if not servers.is_empty() else to_net
	var sources: Array = servers if not servers.is_empty() else uplinks
	if not sources.is_empty():
		for f in devs:
			if f in sources or not NetCatalog.forwards(devs[f]["row"]) or not bool(devs[f]["powered"]):
				continue
			var without := _reach(sources, devs, adj, f)
			var loses: Array = []
			for u in base:
				if u == f or without.has(u):
					continue
				if not NetCatalog.forwards(devs[u]["row"]):
					loses.append(u)
			if not loses.is_empty():
				loses.sort()
				spof.append({"uid": f, "loses": loses})
	var cable_m := 0.0
	for lu in links:
		var ll: Dictionary = links[lu]
		if str(ll["kind"]) in ["ethernet", "fiber"] and float(ll["length_m"]) > 0.0:
			cable_m += float(ll["length_m"])
	var d := {"spec": spec, "devices": devs, "links": links, "pse": pse, "paths": paths,
		"servers": servers, "uplinks": uplinks, "spof": spof,
		"totals": {"w_typ": w_typ, "w_max": w_max, "kwh_day": w_typ * 24.0 / 1000.0, "usd": 0.0, "cable_m": cable_m}}
	d["bom"] = NetBom.of(d)
	d["totals"]["usd"] = float((d["bom"] as Dictionary).get("total_usd", 0.0))
	d["checks"] = NetChecks.run(d)
	return d


## Which input powers the device. A PoE input wins when its port is plugged
## into a port that sends PoE; else the first other input (its adapter or
## outlet); a device with only PoE and no PSE has no power.
static func _choose_power(dv: Dictionary, devs: Dictionary, links: Dictionary) -> void:
	var r: Dictionary = dv["row"]
	var ins: Array = r.get("power_in", []) as Array
	if ins.is_empty():
		var passive := bool(r.get("antenna_only", false))
		dv["power"] = {"via": "none", "ok": passive, "why": "" if passive else "no power input"}
		dv["powered"] = passive
		dv["depth"] = 0 if passive else -1
		return
	var opts: Dictionary = dv.get("opts", {}) as Dictionary
	var order: Array = []
	if opts.has("power_choice"):
		var ci := clampi(int(opts["power_choice"]), 0, ins.size() - 1)
		order = [ci]
	else:
		for i in ins.size():
			if str((ins[i] as Dictionary).get("via", "")) == "poe":
				order.push_front(i)
			else:
				order.append(i)
	var fallback := {}
	for i in order:
		var inp := ins[i] as Dictionary
		var via := str(inp.get("via", ""))
		if via != "poe":
			dv["power"] = {"via": via, "input": i, "adapter": str(inp.get("adapter", "")), "ok": true, "why": "",
				"source": "", "source_port": "", "std": ""}
			return
		var pid := str(inp.get("port", "eth0"))
		var use: Dictionary = (dv["ports"] as Dictionary).get(pid, {}) as Dictionary
		if use.is_empty():
			if fallback.is_empty():
				fallback = {"via": "poe", "input": i, "ok": false, "why": "no_poe_source",
					"source": "", "source_port": "", "std": "", "port": pid}
			continue
		var peer: Dictionary = use["peer"]
		var src: Dictionary = devs.get(str(peer.get("dev", "")), {}) as Dictionary
		var sp := NetCatalog.port(src.get("row", {}), str(peer.get("port", "")))
		if not sp.has("poe_out"):
			if fallback.is_empty():
				fallback = {"via": "poe", "input": i, "ok": false, "why": "no_poe_source",
					"source": str(peer.get("dev", "")), "source_port": str(peer.get("port", "")), "std": "", "port": pid,
					"link": str(use["link"])}
			continue
		var po: Dictionary = sp["poe_out"]
		var c := NetPoe.compat(po.get("std", []), inp, float(dv["own"]["max"]), float(po.get("max_w", INF)))
		var pw := {"via": "poe", "input": i, "ok": bool(c["powered"]), "why": str(c["code"]),
			"why_text": str(c["why"]), "source": str(peer.get("dev", "")), "source_port": str(peer.get("port", "")),
			"std": str(c["std"]), "port": pid, "link": str(use["link"]), "level": str(c["level"])}
		if bool(c["powered"]):
			dv["power"] = pw
			if links.has(str(use["link"])):
				links[str(use["link"])]["poe_std"] = str(c["std"])
			return
		if links.has(str(use["link"])):
			links[str(use["link"])]["poe_issue"] = c
		if fallback.is_empty() or str(fallback.get("why", "")) == "no_poe_source":
			fallback = pw
	dv["power"] = fallback if not fallback.is_empty() else {"via": "none", "ok": false, "why": "no power input"}


## The devices `uid` powers over PoE (in a solved design `d`).
static func children_of(d: Dictionary, uid: String) -> Array:
	return _children(uid, d.get("devices", {}) as Dictionary)


static func _children(uid: String, devs: Dictionary) -> Array:
	var out: Array = []
	for c in devs:
		var pw: Dictionary = devs[c]["power"]
		if str(pw.get("via", "")) == "poe" and bool(pw.get("ok", false)) and str(pw.get("source", "")) == uid:
			out.append(c)
	out.sort()
	return out


## A device's load = its own draw + what it sends on over PoE (+ the cable loss).
static func _load(uid: String, devs: Dictionary, links: Dictionary, seen: Dictionary) -> Dictionary:
	var dv: Dictionary = devs[uid]
	if seen.has(uid):
		return dv["load"]
	seen[uid] = true
	var typ := float(dv["own"]["typ"])
	var mx := float(dv["own"]["max"])
	for c in _children(uid, devs):
		var cl := _load(c, devs, links, seen)
		var lk: Dictionary = links.get(str((devs[c]["power"] as Dictionary).get("link", "")), {}) as Dictionary
		var std := str((devs[c]["power"] as Dictionary).get("std", ""))
		var r_loop := float((NetCatalog.CABLES.get(str(lk.get("cable", "")), {}) as Dictionary).get("r_loop_per_m", 0.084))
		var length := maxf(float(lk.get("length_m", 0.0)), 0.0)
		var loss_max := NetPoe.cable_loss_w(std, float(cl["max"]), length, r_loop)
		var loss_typ := NetPoe.cable_loss_w(std, float(cl["typ"]), length, r_loop)
		if not lk.is_empty():
			lk["loss_w"] = loss_max
			lk["loss_typ_w"] = loss_typ
		typ += float(cl["typ"]) + loss_typ
		mx += float(cl["max"]) + loss_max
	dv["load"] = {"typ": typ, "max": mx}
	return dv["load"]


static func _source_port_max(dv: Dictionary, devs: Dictionary) -> float:
	var pw: Dictionary = dv["power"]
	var src: Dictionary = devs.get(str(pw.get("source", "")), {}) as Dictionary
	var sp := NetCatalog.port(src.get("row", {}), str(pw.get("source_port", "")))
	return float((sp.get("poe_out", {}) as Dictionary).get("max_w", INF))


static func _eff(dv: Dictionary) -> float:
	var r: Dictionary = dv["row"]
	if r.has("psu_eff"):
		return float(r["psu_eff"])
	var ad := str((dv["power"] as Dictionary).get("adapter", ""))
	return float((NetCatalog.ADAPTERS.get(ad, {}) as Dictionary).get("eff", DEFAULT_EFF))


static func _adjacency(devs: Dictionary, links: Dictionary) -> Dictionary:
	var adj := {}
	for uid in devs:
		adj[uid] = []
	for lu in links:
		var l: Dictionary = links[lu]
		var a := str((l["a"] as Dictionary)["dev"])
		var b := str((l["b"] as Dictionary)["dev"])
		(adj[a] as Array).append(b)
		(adj[b] as Array).append(a)
	return adj


## BFS from `sources` through powered forwarding devices (never through
## `skip`). → {uid: hops} of every device reached.
static func _reach(sources: Array, devs: Dictionary, adj: Dictionary, skip: String) -> Dictionary:
	var seen := {}
	var queue: Array = []
	for s in sources:
		if s == skip:
			continue
		seen[s] = 0
		queue.append(s)
	while not queue.is_empty():
		var u: String = queue.pop_front()
		var dv: Dictionary = devs[u]
		# Only the sources and powered forwarding devices pass traffic on.
		if not (u in sources) and not (NetCatalog.forwards(dv["row"]) and bool(dv["powered"])):
			continue
		for v in adj[u]:
			if v == skip or seen.has(v):
				continue
			if not bool(devs[v]["powered"]):
				continue
			seen[v] = int(seen[u]) + 1
			queue.append(v)
	return seen
