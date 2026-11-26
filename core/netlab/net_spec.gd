class_name NetSpec
extends RefCounted
## A network design document (plans/NETWORK_DESIGNER_PLAN.md §2.4). JSON-safe:
##   {version, name, uplink_hint,
##    devices: [{uid, model, label, opts, place: {host, prop_id, graph_item_id, pos [x, z]}}],
##    links: [{uid, a: {dev, port}, b: {dev, port}, kind ethernet|fiber|wifi|ptp|usb|power,
##             length_m, outdoor, cable}],
##    layout: {diagram: {uid: [x, y]}, studio: {uid: [x, y, z, rot]}}}
## `layout` is never part of key_of (moving a box on the diagram never re-solves).
## Wireless links ("wifi", "ptp") use port "wifi" / "rf"; they take no port.
##
## The edit functions change the spec IN PLACE and return what happened.
##
## Pure and autoload-free.

const VERSION := 1
const LINK_KINDS := ["ethernet", "fiber", "wifi", "ptp", "usb", "power"]
## A length from two positions: the straight line × slack + a little at each
## end (an estimate: cables never run straight).
const ROUTE_SLACK := 1.15
const END_SLACK_M := 3.0
const DEFAULT_PATCH_M := 2.0


static func empty(name: String = "Camp network") -> Dictionary:
	return {"version": VERSION, "id": "net", "name": name, "uplink_hint": "", "devices": [], "links": [],
		"layout": {"diagram": {}, "studio": {}}}


## A complete spec (defaults filled, unknown models kept but marked).
static func resolve(spec: Dictionary) -> Dictionary:
	var s: Dictionary = empty(str(spec.get("name", "Camp network")))
	s["uplink_hint"] = str(spec.get("uplink_hint", ""))
	s["id"] = str(spec.get("id", "net"))
	for d in spec.get("devices", []) as Array:
		var dd := d as Dictionary
		s["devices"].append({"uid": str(dd.get("uid", "")), "model": str(dd.get("model", "")),
			"label": str(dd.get("label", "")), "opts": (dd.get("opts", {}) as Dictionary).duplicate(true),
			"place": (dd.get("place", {}) as Dictionary).duplicate(true)})
	for l in spec.get("links", []) as Array:
		var ll := l as Dictionary
		s["links"].append({"uid": str(ll.get("uid", "")), "a": (ll.get("a", {}) as Dictionary).duplicate(),
			"b": (ll.get("b", {}) as Dictionary).duplicate(), "kind": str(ll.get("kind", "ethernet")),
			"length_m": float(ll.get("length_m", -1.0)), "outdoor": bool(ll.get("outdoor", false)),
			"cable": str(ll.get("cable", ""))})
		if str(ll.get("uisp_link_id", "")) != "":
			(s["links"].back() as Dictionary)["uisp_link_id"] = str(ll["uisp_link_id"])
	var lay: Dictionary = spec.get("layout", {}) as Dictionary
	s["layout"] = {"diagram": (lay.get("diagram", {}) as Dictionary).duplicate(true),
		"studio": (lay.get("studio", {}) as Dictionary).duplicate(true)}
	return s


## A stable key of what the solver reads (layout and labels left out).
static func key_of(spec: Dictionary) -> String:
	var devs: Array = []
	for d in spec.get("devices", []) as Array:
		var dd := d as Dictionary
		var place: Dictionary = dd.get("place", {}) as Dictionary
		devs.append([str(dd.get("uid", "")), str(dd.get("model", "")), _clean(dd.get("opts", {})),
			_clean(place.get("pos", []))])
	var links: Array = []
	for l in spec.get("links", []) as Array:
		var ll := l as Dictionary
		links.append([str(ll.get("uid", "")), _clean(ll.get("a", {})), _clean(ll.get("b", {})),
			str(ll.get("kind", "")), snappedf(float(ll.get("length_m", -1.0)), 0.01),
			bool(ll.get("outdoor", false)), str(ll.get("cable", ""))])
	return JSON.stringify([devs, links, str(spec.get("uplink_hint", ""))], "", true)


## Dictionaries with sorted keys and floats rounded (JSON turns ints into
## floats on a round trip, which must not change the key).
static func _clean(v: Variant) -> Variant:
	if v is Dictionary:
		var out := {}
		var keys := (v as Dictionary).keys()
		keys.sort()
		for k in keys:
			out[str(k)] = _clean((v as Dictionary)[k])
		return out
	if v is Array:
		var a: Array = []
		for x in v as Array:
			a.append(_clean(x))
		return a
	if v is float or v is int:
		var f := float(v)
		return int(f) if is_equal_approx(f, roundf(f)) else snappedf(f, 0.001)
	return v


static func new_uid(spec: Dictionary, prefix: String = "d") -> String:
	var used := {}
	for d in spec.get("devices", []) as Array:
		used[str((d as Dictionary).get("uid", ""))] = true
	for l in spec.get("links", []) as Array:
		used[str((l as Dictionary).get("uid", ""))] = true
	var i := 1
	while used.has("%s%d" % [prefix, i]):
		i += 1
	return "%s%d" % [prefix, i]


static func device(spec: Dictionary, uid: String) -> Dictionary:
	for d in spec.get("devices", []) as Array:
		if str((d as Dictionary).get("uid", "")) == uid:
			return d
	return {}


static func link(spec: Dictionary, uid: String) -> Dictionary:
	for l in spec.get("links", []) as Array:
		if str((l as Dictionary).get("uid", "")) == uid:
			return l
	return {}


static func links_of(spec: Dictionary, uid: String) -> Array:
	var out: Array = []
	for l in spec.get("links", []) as Array:
		var ll := l as Dictionary
		if str((ll["a"] as Dictionary).get("dev", "")) == uid or str((ll["b"] as Dictionary).get("dev", "")) == uid:
			out.append(ll)
	return out


## The other end of a link from `uid`'s side: {dev, port}.
static func other_end(l: Dictionary, uid: String) -> Dictionary:
	return (l["b"] if str((l["a"] as Dictionary).get("dev", "")) == uid else l["a"]) as Dictionary


static func add_device(spec: Dictionary, model: String, label: String = "", opts: Dictionary = {}, pos: Variant = null) -> String:
	var uid := new_uid(spec, "d")
	var r := NetCatalog.row(model)
	var place := {}
	if pos is Vector2:
		place["pos"] = [(pos as Vector2).x, (pos as Vector2).y]
	elif pos is Array:
		place["pos"] = (pos as Array).duplicate()
	(spec["devices"] as Array).append({"uid": uid, "model": model,
		"label": label if label != "" else str(r.get("name", model)), "opts": opts.duplicate(true), "place": place})
	return uid


static func remove_device(spec: Dictionary, uid: String) -> bool:
	var devs: Array = spec.get("devices", []) as Array
	for i in devs.size():
		if str((devs[i] as Dictionary).get("uid", "")) == uid:
			devs.remove_at(i)
			var keep: Array = []
			for l in spec.get("links", []) as Array:
				var ll := l as Dictionary
				if str((ll["a"] as Dictionary).get("dev", "")) != uid and str((ll["b"] as Dictionary).get("dev", "")) != uid:
					keep.append(ll)
			spec["links"] = keep
			(spec["layout"]["diagram"] as Dictionary).erase(uid)
			(spec["layout"]["studio"] as Dictionary).erase(uid)
			return true
	return false


static func disconnect_link(spec: Dictionary, uid: String) -> bool:
	var ls: Array = spec.get("links", []) as Array
	for i in ls.size():
		if str((ls[i] as Dictionary).get("uid", "")) == uid:
			ls.remove_at(i)
			return true
	return false


static func set_opt(spec: Dictionary, uid: String, key: String, value: Variant) -> bool:
	var d := device(spec, uid)
	if d.is_empty():
		return false
	if value == null:
		(d["opts"] as Dictionary).erase(key)
	else:
		d["opts"][key] = value
	return true


static func row_of(d: Dictionary) -> Dictionary:
	return NetCatalog.resolve(str(d.get("model", "")), d.get("opts", {}) as Dictionary)


## Ports of a device that no link uses.
static func free_ports(spec: Dictionary, uid: String) -> Array:
	var d := device(spec, uid)
	if d.is_empty():
		return []
	var used := {}
	for l in links_of(spec, uid):
		var mine: Dictionary = (l["a"] if str((l["a"] as Dictionary)["dev"]) == uid else l["b"]) as Dictionary
		used[str(mine.get("port", ""))] = true
	var out: Array = []
	for p in row_of(d).get("ports", []) as Array:
		if not used.has(str((p as Dictionary)["id"])):
			out.append(p)
	return out


## Join two devices. kind "" picks: Wi-Fi when one serves Wi-Fi and the other
## only joins it, a radio link between two radios, else a cable. Ports are
## chosen like a person would: the device's PoE input on its powered side, a
## PoE port only when the far device needs PoE, the WAN port for an uplink.
## → {ok, uid, why}
static func connect_devices(spec: Dictionary, a_uid: String, b_uid: String, kind: String = "", ports: Dictionary = {}) -> Dictionary:
	if a_uid == b_uid:
		return {"ok": false, "uid": "", "why": "A device can't be joined to itself."}
	var da := device(spec, a_uid)
	var db := device(spec, b_uid)
	if da.is_empty() or db.is_empty():
		return {"ok": false, "uid": "", "why": "Unknown device."}
	for l in links_of(spec, a_uid):
		if str(other_end(l, a_uid).get("dev", "")) == b_uid:
			return {"ok": false, "uid": "", "why": "These two are already joined."}
	var ra := row_of(da)
	var rb := row_of(db)
	if kind == "":
		kind = _pick_kind(ra, rb)
	var length := -1.0
	var pa = (da.get("place", {}) as Dictionary).get("pos", null)
	var pb = (db.get("place", {}) as Dictionary).get("pos", null)
	if pa is Array and pb is Array and (pa as Array).size() >= 2 and (pb as Array).size() >= 2:
		var dist := Vector2(float(pa[0]), float(pa[1])).distance_to(Vector2(float(pb[0]), float(pb[1])))
		length = dist if kind in ["wifi", "ptp"] else dist * ROUTE_SLACK + END_SLACK_M
	var a := {"dev": a_uid, "port": ""}
	var b := {"dev": b_uid, "port": ""}
	if kind == "wifi":
		if not NetCatalog.serves_wifi(ra) and not NetCatalog.serves_wifi(rb):
			return {"ok": false, "uid": "", "why": "Neither device serves Wi-Fi."}
		a["port"] = "wifi"
		b["port"] = "wifi"
	elif kind == "ptp":
		if not (str(ra.get("class", "")) in NetCatalog.RADIO_LINK and str(rb.get("class", "")) in NetCatalog.RADIO_LINK):
			return {"ok": false, "uid": "", "why": "A radio link needs a radio at each end."}
		a["port"] = "rf"
		b["port"] = "rf"
	else:
		var pa_id := str(ports.get("a", ""))
		var pb_id := str(ports.get("b", ""))
		if pa_id == "":
			pa_id = _pick_port(spec, a_uid, ra, rb)
		if pb_id == "":
			pb_id = _pick_port(spec, b_uid, rb, ra)
		if pa_id == "":
			return {"ok": false, "uid": "", "why": "%s has no free port." % str(da.get("label", ""))}
		if pb_id == "":
			return {"ok": false, "uid": "", "why": "%s has no free port." % str(db.get("label", ""))}
		a["port"] = pa_id
		b["port"] = pb_id
		if length < 0.0:
			length = DEFAULT_PATCH_M
	var outdoor := bool(ra.get("outdoor", false)) or bool(rb.get("outdoor", false))
	var uid := new_uid(spec, "l")
	(spec["links"] as Array).append({"uid": uid, "a": a, "b": b, "kind": kind, "length_m": length,
		"outdoor": outdoor, "cable": ("gen_cat6_outdoor_stp" if outdoor else "gen_cat6_indoor") if kind == "ethernet" else ""})
	return {"ok": true, "uid": uid, "why": ""}


static func _pick_kind(ra: Dictionary, rb: Dictionary) -> String:
	var ca := str(ra.get("class", ""))
	var cb := str(rb.get("class", ""))
	if ca in NetCatalog.RADIO_LINK and cb in NetCatalog.RADIO_LINK:
		return "ptp"
	var a_ports := (ra.get("ports", []) as Array).size()
	var b_ports := (rb.get("ports", []) as Array).size()
	if NetCatalog.serves_wifi(ra) and NetCatalog.wifi_client(rb) and b_ports == 0:
		return "wifi"
	if NetCatalog.serves_wifi(rb) and NetCatalog.wifi_client(ra) and a_ports == 0:
		return "wifi"
	return "ethernet"


## The best free port on `self_row` for a cable toward `other_row`.
static func _pick_port(spec: Dictionary, uid: String, self_row: Dictionary, other_row: Dictionary) -> String:
	var free := free_ports(spec, uid)
	if free.is_empty():
		return ""
	var mine_poe := NetCatalog.poe_input(self_row)
	var other_poe := NetCatalog.poe_input(other_row)
	var other_cls := str(other_row.get("class", ""))
	var self_cls := str(self_row.get("class", ""))
	var best := ""
	var best_score := -INF
	for p in free:
		var pp := p as Dictionary
		var score := 0.0
		var pid := str(pp["id"])
		var role := str(pp.get("role", "lan"))
		# My own PoE input port faces the thing that powers me.
		if not mine_poe.is_empty() and pid == str(mine_poe.get("port", "")):
			score += 5.0 if other_row.get("ports", []).any(func(x): return (x as Dictionary).has("poe_out")) else 1.0
		if pp.has("poe_out"):
			if not other_poe.is_empty():
				var c := NetPoe.compat((pp["poe_out"] as Dictionary)["std"], other_poe, 0.0)
				score += 10.0 if bool(c.get("powered", false)) else 2.0
			else:
				score -= 4.0  # save PoE ports for devices that need them
		if role == "wan":
			score += 8.0 if other_cls in ["uplink", "modem"] else -6.0
		elif role == "uplink":
			score += 3.0 if other_cls in ["router", "gateway", "switch", "uplink"] else 0.0
		if self_cls == "injector":
			# The injector's PoE side faces the powered device.
			if role == "out":
				score += 6.0 if not other_poe.is_empty() else -6.0
			elif role == "in":
				score += 6.0 if other_poe.is_empty() else -6.0
		if self_cls in ["poe_adapter"]:
			if role == "out":
				score += 6.0 if not other_poe.is_empty() and NetPoe.passive_of(other_poe.get("std", [])) != "" else -3.0
		if str(pp.get("kind", "")) == "sfp":
			score -= 5.0
		if score > best_score:
			best_score = score
			best = pid
	return best
