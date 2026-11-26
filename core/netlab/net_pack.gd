class_name NetPack
extends RefCounted
## Network design share codes (plans/NETWORK_DESIGNER_PLAN.md Phase 2):
## "SMNET1:" + base64(gzip(JSON)) + ":" + raw size, like ProcessPack.
##
## A pasted code is untrusted: clean() keeps only catalog model ids, known
## link kinds and ports, plain options, and trims every string. It NEVER
## carries what binds a design to a real site or network: graph item ids,
## prop ids, UISP / UniFi device ids, IPs, MACs or Wi-Fi names (none of which
## a design should hold, and any that a newer version adds are dropped here).
##
## Pure and autoload-free.

const PREFIX := "SMNET1:"
const MAX_BYTES := 200000
const MAX_DEVICES := 120
const MAX_LINKS := 240
const MAX_STR := 80
## Option keys a design may carry (everything else is dropped).
const OPT_KEYS := ["power_choice", "adapter_have", "adapter_in_bom", "ap_bands", "this_computer", "bridge", "dhcp",
	"placed_outdoor", "mount", "wired", "watts", "ports", "poe_ports", "poe_std", "budget_w"]


static func encode(spec: Dictionary) -> String:
	var raw := JSON.stringify(clean(spec)).to_utf8_buffer()
	return PREFIX + Marshalls.raw_to_base64(raw.compress(FileAccess.COMPRESSION_GZIP)) + ":%d" % raw.size()


## → {ok, spec, why}. Takes a share code or the design's JSON.
static func decode(text: String) -> Dictionary:
	var t := text.strip_edges()
	if t.is_empty():
		return {"ok": false, "spec": {}, "why": "Nothing to read."}
	if t.length() > MAX_BYTES * 2:
		return {"ok": false, "spec": {}, "why": "That is too big to be a network."}
	var json := ""
	if t.begins_with(PREFIX):
		var body := t.substr(PREFIX.length())
		var cut := body.rfind(":")
		if cut <= 0 or not body.substr(cut + 1).is_valid_int():
			return {"ok": false, "spec": {}, "why": "That share code is cut short."}
		var size := body.substr(cut + 1).to_int()
		if size <= 0 or size > MAX_BYTES:
			return {"ok": false, "spec": {}, "why": "That share code is damaged."}
		var packed := Marshalls.base64_to_raw(body.substr(0, cut))
		if packed.size() < 18 or packed[0] != 0x1f or packed[1] != 0x8b:
			return {"ok": false, "spec": {}, "why": "That share code is damaged."}
		var raw := packed.decompress(size, FileAccess.COMPRESSION_GZIP)
		if raw.size() != size:
			return {"ok": false, "spec": {}, "why": "That share code is damaged."}
		json = raw.get_string_from_utf8()
	elif t.begins_with("{"):
		json = t
	else:
		return {"ok": false, "spec": {}, "why": "That is not a network share code (they start with %s)." % PREFIX}
	var v: Variant = JSON.parse_string(json)
	if not (v is Dictionary):
		return {"ok": false, "spec": {}, "why": "That share code is damaged."}
	var s := clean(v as Dictionary)
	if (s["devices"] as Array).is_empty():
		return {"ok": false, "spec": {}, "why": "That network has no devices this game knows."}
	return {"ok": true, "spec": s, "why": ""}


## A design with only what a design should hold.
static func clean(spec: Dictionary) -> Dictionary:
	var out := NetSpec.empty(_str(spec.get("name", "Shared network")))
	out["uplink_hint"] = _str(spec.get("uplink_hint", "")) if NetCatalog.has(str(spec.get("uplink_hint", ""))) else ""
	var uids := {}
	for d in spec.get("devices", []) as Array:
		if not (d is Dictionary) or (out["devices"] as Array).size() >= MAX_DEVICES:
			continue
		var dd := d as Dictionary
		var model := str(dd.get("model", ""))
		var uid := _str(dd.get("uid", ""))
		if not NetCatalog.has(model) or uid == "" or uids.has(uid) or not _is_id(uid):
			continue
		uids[uid] = true
		var opts := {}
		var o: Variant = dd.get("opts", {})
		if o is Dictionary:
			for k in OPT_KEYS:
				if (o as Dictionary).has(k):
					var val: Variant = (o as Dictionary)[k]
					if val is bool or val is float or val is int:
						opts[k] = val
					elif val is String:
						opts[k] = _str(val)
					elif val is Array:
						var arr: Array = []
						for x in val as Array:
							if x is String and arr.size() < 8:
								arr.append(_str(x))
						opts[k] = arr
		var place := {}
		var p: Variant = (dd.get("place", {}) as Dictionary).get("pos", null) if dd.get("place", {}) is Dictionary else null
		if p is Array and (p as Array).size() >= 2 and (p[0] is float or p[0] is int) and (p[1] is float or p[1] is int):
			place["pos"] = [clampf(float(p[0]), -1e5, 1e5), clampf(float(p[1]), -1e5, 1e5)]
		(out["devices"] as Array).append({"uid": uid, "model": model, "label": _str(dd.get("label", "")), "opts": opts, "place": place})
	var luids := {}
	for l in spec.get("links", []) as Array:
		if not (l is Dictionary) or (out["links"] as Array).size() >= MAX_LINKS:
			continue
		var ll := l as Dictionary
		var a: Variant = ll.get("a", {})
		var b: Variant = ll.get("b", {})
		if not (a is Dictionary and b is Dictionary):
			continue
		var au := str((a as Dictionary).get("dev", ""))
		var bu := str((b as Dictionary).get("dev", ""))
		var lu := _str(ll.get("uid", ""))
		var kind := str(ll.get("kind", "ethernet"))
		if not uids.has(au) or not uids.has(bu) or lu == "" or luids.has(lu) or not _is_id(lu) or not (kind in NetSpec.LINK_KINDS):
			continue
		luids[lu] = true
		var cable := str(ll.get("cable", ""))
		(out["links"] as Array).append({"uid": lu, "a": {"dev": au, "port": _str((a as Dictionary).get("port", ""))},
			"b": {"dev": bu, "port": _str((b as Dictionary).get("port", ""))}, "kind": kind,
			"length_m": clampf(float(ll.get("length_m", -1.0)), -1.0, 100000.0), "outdoor": bool(ll.get("outdoor", false)),
			"cable": cable if NetCatalog.CABLES.has(cable) else ""})
	var lay: Variant = spec.get("layout", {})
	if lay is Dictionary and (lay as Dictionary).get("diagram", null) is Dictionary:
		var dg: Dictionary = (lay as Dictionary)["diagram"]
		for uid in dg:
			var pos: Variant = dg[uid]
			if uids.has(str(uid)) and pos is Array and (pos as Array).size() >= 2:
				out["layout"]["diagram"][str(uid)] = [float(pos[0]), float(pos[1])]
	return out


static func _str(v: Variant) -> String:
	return str(v).strip_edges().substr(0, MAX_STR)


static func _is_id(s: String) -> bool:
	if s.is_empty() or s.length() > 24:
		return false
	for ch in s:
		if not (ch.is_valid_identifier() or ch.is_valid_int() or ch == "-"):
			return false
	return true
