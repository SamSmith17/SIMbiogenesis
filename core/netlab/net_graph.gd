class_name NetGraph
extends RefCounted
## The Network Designer on the graph (plans/NETWORK_DESIGNER_PLAN.md §4.2):
## a design (NetSpec) becomes real graph nodes and data wires, and an existing
## site's network reads back as a design.
##
## THE GRAPH IS THE SITE'S NETWORK. Designed devices are `appliance` loads
## carrying `specs.net_uid`, `net_design` (the design's id) and `net_model`;
## cables are data wires carrying `net_link_uid`. apply() diffs by those ids,
## so it is idempotent and keeps graph ids, positions and other wires.
##
## Watts on the graph: each device's own draw, and a wall-powered device's
## share of its adapter's loss and of what it sends on over PoE (NetPower
## lets the load walk reach PoE devices through their switch, so a PoE
## device is counted once, itself). Summed, the nodes give NetSolve's wall
## draw. DC gear is an AC load through its adapter for now; `power_via`
## names the input so F-021 (DC energy tracking) can move it later.
##
## Pure over a GraphModel and autoload-free.

const NODE_W := 200.0
const NODE_H := 128.0
const GRID_DX := 240.0
const GRID_DY := 170.0
const GRID_COLS := 5
## Wire data_kind per design link kind.
const KIND_TO_DATA := {"ethernet": "ethernet", "wifi": "wireless", "ptp": "ptp", "fiber": "fiber", "usb": "usb", "power": "ethernet"}
const DATA_TO_KIND := {"ethernet": "ethernet", "wireless": "wifi", "ptp": "ptp", "fiber": "fiber", "usb": "usb"}
## What a node with a role but no catalog model reads back as.
const LEGACY_MODEL := {"server": "gen_mini_pc_n100", "switch": "gen_switch", "ap": "gen_ap_wifi6", "board": "esp_board"}
## Spec keys a bound node (one the design did not make, e.g. a placed ESP
## board) takes: identity and network keys only, never its name or watts.
const BOUND_KEYS := ["net_uid", "net_design", "net_model", "net_opts"]


## A device's graph watts {typ, max}: its load ÷ its adapter's efficiency
## (wall-powered) less the load of the devices it powers over PoE.
static func graph_watts(d: Dictionary, uid: String) -> Dictionary:
	var dv: Dictionary = (d["devices"] as Dictionary)[uid]
	if not bool(dv.get("powered", false)):
		return {"typ": float(dv["own"]["typ"]), "max": float(dv["own"]["max"])}
	var via := str((dv["power"] as Dictionary).get("via", ""))
	var eff := 1.0
	if via != "poe" and via != "none":
		eff = NetSolve._eff(dv)
	var typ := float(dv["load"]["typ"]) / eff
	var mx := float(dv["load"]["max"]) / eff
	for c in NetSolve.children_of(d, uid):
		typ -= float(d["devices"][c]["load"]["typ"])
		mx -= float(d["devices"][c]["load"]["max"])
	return {"typ": maxf(typ, 0.0), "max": maxf(mx, 0.0)}


## The specs a device's graph node carries.
static func node_specs(d: Dictionary, uid: String, design_id: String = "net") -> Dictionary:
	var dv: Dictionary = (d["devices"] as Dictionary)[uid]
	var r: Dictionary = dv["row"]
	var ports: Array = []
	for p in r.get("ports", []) as Array:
		var pp := p as Dictionary
		var e := {"id": str(pp["id"]), "kind": str(pp.get("kind", "rj45")), "mbps": int(pp.get("mbps", 1000))}
		if pp.has("poe_out"):
			e["poe_out"] = (pp["poe_out"] as Dictionary).duplicate(true)
		ports.append(e)
	var pw: Dictionary = dv["power"]
	var via := str(pw.get("via", ""))
	var w := graph_watts(d, uid)
	var o: Dictionary = dv.get("opts", {}) as Dictionary
	var cost := float(r.get("cost_usd", 0.0))
	if bool(o.get("adapter_in_bom", false)):
		cost += float((NetCatalog.ADAPTERS.get(str(pw.get("adapter", "")), {}) as Dictionary).get("cost_usd", 0.0))
	var s := {"name": str(dv.get("label", r.get("name", ""))), "net_role": NetCatalog.role_of(r),
		"net_model": str(dv["model"]), "net_uid": uid, "net_design": design_id, "net_opts": o.duplicate(true),
		"net_ports": ports, "power_via": via, "own_max_w": float(dv["own"]["max"]),
		"signature_family": "steady", "avg_watts": snappedf(float(w["typ"]), 0.01),
		"rated_watts": snappedf(float(w["typ"]), 0.01), "max_watts": snappedf(float(w["max"]), 0.01),
		"requested_state": "on", "cost": cost, "wifi_bands": (r.get("wifi_bands", []) as Array).duplicate(),
		"wifi_serve": NetCatalog.serves_wifi(r) and not bool(o.get("bridge", false)),
		"wifi_client": NetCatalog.wifi_client(r), "radio_link": str(r.get("class", "")) in NetCatalog.RADIO_LINK,
		"net_source": str(r.get("source", ""))}
	# Bound to a UISP device (Phase 5): kept on the node, never in a share code.
	# From the spec being applied when given (the solve is cached on a key
	# that leaves `place` out, so its own spec may hold an older binding).
	var pl: Dictionary = NetSpec.device(d.get("_spec_now", d["spec"]) as Dictionary, uid).get("place", {}) as Dictionary
	if str(pl.get("uisp_device_id", "")) != "":
		s["uisp_device_id"] = str(pl["uisp_device_id"])
	if float(r.get("poe_budget_w", 0.0)) > 0.0:
		s["poe_budget_w"] = float(r["poe_budget_w"])
	if via == "poe":
		s["poe_port"] = str(pw.get("port", ""))
		var pin := NetCatalog.poe_input(r)
		s["poe_in"] = {"std": (pin.get("std", []) as Array).duplicate(), "v": (pin.get("v", []) as Array).duplicate()}
	elif NetCatalog.poe_only(r):
		var pin2 := NetCatalog.poe_input(r)
		s["power_via"] = "poe"
		s["poe_port"] = str(pin2.get("port", "eth0"))
		s["poe_in"] = {"std": (pin2.get("std", []) as Array).duplicate(), "v": (pin2.get("v", []) as Array).duplicate()}
	for l in NetSpec.links_of(d["spec"], uid):
		if str(l.get("kind", "")) == "usb":
			s["net_usb"] = true
	# F-021 Phase 2: a device that can take DC (a barrel jack, screw
	# terminals) gets DC terminals; wired to the bank on them it runs off the
	# battery at its own watts, with no adapter in the way (GraphDcLoad).
	for pin_v in (r.get("power_in", []) as Array):
		var pin3: Dictionary = pin_v
		if str(pin3.get("via", "")) in ["dc_barrel", "dc_terminal"]:
			var vv: Array = pin3.get("v", []) as Array
			s["dc_in"] = true
			s["dc_v"] = float(vv[0]) if not vv.is_empty() else 12.0
			s["dc_watts"] = snappedf(float(dv["own"]["typ"]), 0.01)
			break
	return s


## A library preset for a catalog row (the device on its own).
static func preset(model_id: String) -> Dictionary:
	var spec := NetSpec.empty()
	var uid := NetSpec.add_device(spec, model_id)
	var d := NetSolve.solve(spec)
	var s := node_specs(d, uid, "")
	s.erase("net_uid")
	s.erase("net_design")
	s["current_state"] = "on"
	var r := NetCatalog.row(model_id)
	return {"type": "appliance", "label": str(r.get("name", model_id)), "icon": "🔀",
		"width": NODE_W, "height": NODE_H, "net_model": model_id, "specs": s}


## Every catalog device as a library preset ("Network devices").
static func library_presets() -> Array:
	var out: Array = []
	for r in NetCatalog.all():
		var d := r as Dictionary
		if str(d.get("id", "")) == "this_computer" or str(d.get("class", "")) == "board" or bool(d.get("antenna_only", false)):
			continue
		out.append(preset(str(d["id"])))
	return out


## Make the graph match the design. One undo step is the caller's job (the
## view's apply_network_design). opts:
##   scope    the graph scope (root)
##   origin   Vector2, where new nodes are laid out when the design has no
##            diagram position for them
##   ac_from  {item, handle}: wire every new wall-powered device's AC input
##            from there (none = leave AC wiring to the player)
## → {added, updated, removed, links_added, links_removed, links_kept, ids: {uid: item id}}
static func apply(model: GraphModel, spec_in: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var spec := NetSpec.resolve(spec_in)
	var design := str(spec["id"])
	var scope := str(opts.get("scope", "root"))
	var d := NetSolve.solve(spec).duplicate()
	d["_spec_now"] = spec
	var res := {"added": [], "updated": [], "removed": [], "links_added": 0, "links_removed": 0, "links_kept": 0, "ids": {}}
	var by_uid := {}
	for it in model.items:
		var sp: Dictionary = (it as Dictionary).get("specs", {}) as Dictionary
		if str(sp.get("net_design", "")) == design and str((it as Dictionary).get("scope_id", "root")) == scope \
				and str(sp.get("net_uid", "")) != "":
			by_uid[str(sp["net_uid"])] = str((it as Dictionary)["id"])
	var bound := {}
	for dv in spec["devices"] as Array:
		var gid := str(((dv as Dictionary).get("place", {}) as Dictionary).get("graph_item_id", ""))
		if gid != "" and not model.get_item(gid).is_empty():
			by_uid[str(dv["uid"])] = gid
			var bsp: Dictionary = model.get_item(gid).get("specs", {}) as Dictionary
			if not bsp.has("net_ports") or str(bsp.get("net_design", "")) != design:
				bound[str(dv["uid"])] = true
	# Devices.
	var origin: Vector2 = opts.get("origin", Vector2.ZERO)
	var placed := 0
	var keep := {}
	for dv in spec["devices"] as Array:
		var uid := str((dv as Dictionary)["uid"])
		var ns := node_specs(d, uid, design)
		var gid := str(by_uid.get(uid, ""))
		if gid != "":
			var item := model.get_item(gid)
			var merged: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
			if bound.has(uid) and str(merged.get("model_id", "")) != "":
				for k in BOUND_KEYS:
					merged[k] = ns[k]
				merged["wifi_client"] = true
			else:
				for k in ns:
					merged[k] = ns[k]
			if JSON.stringify(merged) != JSON.stringify(item.get("specs", {})):
				model.update_item(gid, {"specs": merged})
				(res["updated"] as Array).append(gid)
		else:
			var pos := origin + Vector2(GRID_DX * (placed % GRID_COLS), GRID_DY * (placed / GRID_COLS))
			var lay: Variant = (spec["layout"]["diagram"] as Dictionary).get(uid, null)
			if lay is Array and (lay as Array).size() >= 2:
				pos = Vector2(float(lay[0]), float(lay[1]))
			placed += 1
			ns["current_state"] = "on"
			var it2 := {"type": "appliance", "scope_id": scope, "x": pos.x, "y": pos.y,
				"width": NODE_W, "height": NODE_H, "specs": ns}
			model.add_item(it2)
			gid = str(it2["id"])
			(res["added"] as Array).append(gid)
		res["ids"][uid] = gid
		keep[gid] = true
	# Devices the design no longer has (only nodes it made).
	for uid in by_uid:
		var gid := str(by_uid[uid])
		if keep.has(gid):
			continue
		var it3 := model.get_item(gid)
		if str((it3.get("specs", {}) as Dictionary).get("net_design", "")) == design:
			model.remove_item(gid)
			(res["removed"] as Array).append(gid)
	# Wires: every data wire between two of the design's nodes is the design's.
	var want := {}
	for l in spec["links"] as Array:
		var w := _wire_for(model, d, l as Dictionary, res["ids"], design, scope)
		if not w.is_empty():
			want[str(l["uid"])] = w
	var have := {}
	for c in model.connections.duplicate():
		var cd := c as Dictionary
		if not ScadaNet.is_data(cd) or str(cd.get("scope_id", "root")) != scope:
			continue
		if not (keep.has(str(cd.get("source_item_id", ""))) and keep.has(str(cd.get("target_item_id", "")))):
			continue
		var luid := str(cd.get("net_link_uid", ""))
		var ww: Dictionary = want.get(luid, {}) as Dictionary
		if luid != "" and str(cd.get("net_design", "")) == design and not ww.is_empty() and _same_ends(cd, ww) and not have.has(luid):
			have[luid] = true
			var upd := {}
			for k in ["poe", "poe_from", "data_kind", "net_length_m", "total_wire_cost", "max_m", "conduit_type", "estimated_length"]:
				if ww.has(k) and JSON.stringify(cd.get(k)) != JSON.stringify(ww[k]):
					upd[k] = ww[k]
				elif not ww.has(k) and cd.has(k) and k in ["poe", "poe_from", "max_m"]:
					upd[k] = null
			if not upd.is_empty():
				_update_conn(model, str(cd["id"]), upd)
			res["links_kept"] = int(res["links_kept"]) + 1
		else:
			model.remove_connection(str(cd["id"]))
			res["links_removed"] = int(res["links_removed"]) + 1
	for luid in want:
		if have.has(luid):
			continue
		model.add_connection(want[luid])
		res["links_added"] = int(res["links_added"]) + 1
	# AC for new wall-powered devices.
	var ac: Dictionary = opts.get("ac_from", {}) as Dictionary
	if not ac.is_empty() and not model.get_item(str(ac.get("item", ""))).is_empty():
		for gid in res["added"] as Array:
			var it4 := model.get_item(str(gid))
			var sp4: Dictionary = it4.get("specs", {}) as Dictionary
			if str(sp4.get("power_via", "")) in ["poe", "none", ""]:
				continue
			model.add_connection({"polarity": "ac", "scope_id": scope, "source_item_id": str(ac["item"]),
				"source_handle_id": str(ac.get("handle", "acOutput")), "target_item_id": str(gid),
				"target_handle_id": "input"})
	return res


## update_connection, with a null value meaning "erase this key".
static func _update_conn(model: GraphModel, cid: String, upd: Dictionary) -> void:
	var c := model.get_connection(cid)
	var erase: Array = []
	var patch := {}
	for k in upd:
		if upd[k] == null:
			erase.append(k)
		else:
			patch[k] = upd[k]
	for k in erase:
		c.erase(k)
	model.update_connection(cid, patch if not patch.is_empty() else {"net_design": c.get("net_design", "")})


static func _same_ends(c: Dictionary, w: Dictionary) -> bool:
	return str(c.get("source_item_id", "")) == str(w["source_item_id"]) and str(c.get("target_item_id", "")) == str(w["target_item_id"]) \
		and str(c.get("source_handle_id", "")) == str(w["source_handle_id"]) and str(c.get("target_handle_id", "")) == str(w["target_handle_id"])


## The graph wire for a design link.
static func _wire_for(model: GraphModel, d: Dictionary, l: Dictionary, ids: Dictionary, design: String, scope: String) -> Dictionary:
	var a: Dictionary = l["a"]
	var b: Dictionary = l["b"]
	var ga := str(ids.get(str(a["dev"]), ""))
	var gb := str(ids.get(str(b["dev"]), ""))
	if ga == "" or gb == "":
		return {}
	var kind := str(l.get("kind", "ethernet"))
	var ha := _handle(model.get_item(ga), str(a.get("port", "")), kind)
	var hb := _handle(model.get_item(gb), str(b.get("port", "")), kind)
	var w := {"polarity": ScadaNet.POLARITY, "scope_id": scope, "source_item_id": ga, "source_handle_id": ha,
		"target_item_id": gb, "target_handle_id": hb, "data_kind": KIND_TO_DATA.get(kind, "ethernet"),
		"net_link_uid": str(l["uid"]), "net_design": design}
	var length := float(l.get("length_m", -1.0))
	if length > 0.0:
		w["net_length_m"] = snappedf(length, 0.01)
		w["estimated_length"] = snappedf(length, 0.01)
	if kind in ["ethernet", "fiber"]:
		w["conduit_type"] = "ethernet"
		var cab: Dictionary = NetCatalog.CABLES.get(str(l.get("cable", "gen_cat6_indoor")), {}) as Dictionary
		w["total_wire_cost"] = snappedf(maxf(length, NetSpec.DEFAULT_PATCH_M) * float(cab.get("usd_per_m", 0.6)) + 2.0 * NetCatalog.PLUG_USD, 0.01)
	if kind == "ptp":
		var ra: Dictionary = d["devices"][str(a["dev"])]["row"]
		var rb: Dictionary = d["devices"][str(b["dev"])]["row"]
		var km := minf(float((ra.get("radio", {}) as Dictionary).get("range_km_quoted", 0.0)),
			float((rb.get("radio", {}) as Dictionary).get("range_km_quoted", 0.0)))
		if km > 0.0:
			w["max_m"] = km * 1000.0
	# PoE: the link that powers a device.
	for end in [[a, b, ga], [b, a, gb]]:
		var pd_uid := str((end[1] as Dictionary)["dev"])
		var pw: Dictionary = d["devices"][pd_uid]["power"]
		if str(pw.get("via", "")) == "poe" and bool(pw.get("ok", false)) and str(pw.get("link", "")) == str(l["uid"]):
			w["poe"] = {"std": str(pw.get("std", "")), "w": snappedf(float(d["devices"][pd_uid]["load"]["max"]), 0.01)}
			w["poe_from"] = str(end[2])
	return w


## The handle a design port lands on, on the node as it is.
static func _handle(item: Dictionary, port: String, kind: String) -> String:
	var sp: Dictionary = item.get("specs", {}) as Dictionary
	var designed := sp.get("net_ports", null) is Array
	match kind:
		"wifi":
			var serves := bool(sp.get("wifi_serve", false)) if designed else ScadaNet.role_of(item) == ScadaNet.ROLE_AP
			if serves:
				return "wifi"
			return "wlan" if designed and bool(sp.get("wifi_client", false)) else "data"
		"ptp":
			return "air" if designed else "data"
		"usb":
			return "usb" if designed else "data"
	if designed:
		return port
	# A node with no catalog ports (an older network node, a placed board).
	var role := ScadaNet.role_of(item)
	if role == ScadaNet.ROLE_SWITCH and port.begins_with("p"):
		return "data_%d" % (int(port.substr(1)) - 1)
	return "data"


## The site's network as a design: designed nodes as they are, older network
## nodes and placed boards as generic devices bound to their node.
static func from_graph(model: GraphModel, scope: String = "root", design_id: String = "net") -> Dictionary:
	var spec := NetSpec.empty()
	spec["id"] = design_id
	var uid_of := {}
	var n := 0
	for it in model.get_items_in_scope(scope):
		var item := it as Dictionary
		var sp: Dictionary = item.get("specs", {}) as Dictionary
		var role := ScadaNet.role_of(item)
		var gid := str(item["id"])
		var model_id := ""
		var opts := {}
		var uid := ""
		if str(sp.get("net_model", "")) != "" and str(sp.get("net_design", design_id)) in [design_id, ""]:
			model_id = str(sp["net_model"])
			opts = (sp.get("net_opts", {}) as Dictionary).duplicate(true)
			uid = str(sp.get("net_uid", ""))
		elif role != "" and LEGACY_MODEL.has(role):
			model_id = str(LEGACY_MODEL[role])
			if role == ScadaNet.ROLE_SWITCH:
				opts = {"ports": int(sp.get("ports", 5))}
			elif role == ScadaNet.ROLE_BOARD:
				opts = {"watts": float(sp.get("avg_watts", sp.get("rated_watts", 0.7)))}
		else:
			continue
		if not NetCatalog.has(model_id):
			continue
		n += 1
		if uid == "" or NetSpec.device(spec, uid).size() > 0:
			uid = NetSpec.new_uid(spec, "d")
		var place := {"graph_item_id": gid}
		if str(sp.get("uisp_device_id", "")) != "":
			place["uisp_device_id"] = str(sp["uisp_device_id"])
		if str(sp.get("bound_prop_id", "")) != "":
			place["prop_id"] = str(sp["bound_prop_id"])
		(spec["devices"] as Array).append({"uid": uid, "model": model_id, "label": str(sp.get("name", "")),
			"opts": opts, "place": place})
		spec["layout"]["diagram"][uid] = [float(item.get("x", 0.0)), float(item.get("y", 0.0))]
		uid_of[gid] = uid
	for c in model.get_connections_in_scope(scope):
		var cd := c as Dictionary
		if not ScadaNet.is_data(cd):
			continue
		var ga := str(cd.get("source_item_id", ""))
		var gb := str(cd.get("target_item_id", ""))
		if not uid_of.has(ga) or not uid_of.has(gb):
			continue
		var kind := str(DATA_TO_KIND.get(ScadaNet.kind_of(cd), "ethernet"))
		var pa := _port_back(model.get_item(ga), str(cd.get("source_handle_id", "")), kind)
		var pb := _port_back(model.get_item(gb), str(cd.get("target_handle_id", "")), kind)
		if kind == "ethernet":
			for side in [[gb, pb], [ga, pa]]:
				var dv := NetSpec.device(spec, str(uid_of[side[0]]))
				if str(dv.get("model", "")) == "esp_board":
					dv["opts"]["wired"] = true
		var luid := str(cd.get("net_link_uid", ""))
		if luid == "" or not NetSpec.link(spec, luid).is_empty():
			luid = NetSpec.new_uid(spec, "l")
		# A cable routed in 3D is as long as its route; else the design's length.
		var length := ScadaNet.length_m(cd)
		if length <= 0.0:
			length = float(cd.get("net_length_m", -1.0))
		(spec["links"] as Array).append({"uid": luid, "a": {"dev": str(uid_of[ga]), "port": pa},
			"b": {"dev": str(uid_of[gb]), "port": pb}, "kind": kind, "length_m": length,
			"outdoor": false, "cable": "gen_cat6_indoor" if kind == "ethernet" else ""})
	return spec


static func _port_back(item: Dictionary, handle: String, kind: String) -> String:
	if kind == "wifi":
		return "wifi"
	if kind == "ptp":
		return "rf"
	var sp: Dictionary = item.get("specs", {}) as Dictionary
	if sp.get("net_ports", null) is Array:
		return handle
	var role := ScadaNet.role_of(item)
	if role == ScadaNet.ROLE_SWITCH and handle.begins_with("data_"):
		return "p%d" % (int(handle.substr(5)) + 1)
	return "eth0"
