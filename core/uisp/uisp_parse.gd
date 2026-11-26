class_name UispParse
extends RefCounted

## UISP's JSON as flat rows (Network Designer Phase 5). Pure. Every field is
## read through `first(dict, [candidate paths])`, so a UISP version that names
## a field differently is absorbed here and nowhere else. The candidate paths
## come from the parked client and are NOT verified against a real UISP yet
## (tools/diag/uisp_shape_probe.gd is how the user checks them).
##
## Capacities and rates arrive in bits per second and leave in Mbit/s.

const DEVICE_PATHS := {
	"id": ["identification.id", "id"],
	"name": ["identification.name", "identification.hostname", "name"],
	"model": ["identification.model", "model"],
	"model_name": ["identification.modelName", "modelName"],
	"mac": ["identification.mac", "mac"],
	"type": ["identification.type", "type"],
	"role": ["identification.role", "role"],
	"site_id": ["identification.site.id", "site.id", "siteId"],
	"status": ["overview.status", "status"],
	"signal_dbm": ["overview.signal", "overview.wirelessSignal"],
	"down_cap_bps": ["overview.downlinkCapacity"],
	"up_cap_bps": ["overview.uplinkCapacity"],
	"freq_mhz": ["overview.frequency", "overview.wirelessFrequency"],
	"uptime_s": ["overview.uptime", "uptime"],
	"last_seen": ["overview.lastSeen", "lastSeen"],
	"firmware": ["overview.firmwareVersion", "identification.firmwareVersion"],
}

const SITE_PATHS := {
	"id": ["id", "identification.id"],
	"name": ["identification.name", "name"],
	"lat": ["description.location.latitude", "location.latitude"],
	"lon": ["description.location.longitude", "location.longitude"],
}


## The value at a dotted path ("a.b.c"), or null.
static func at(d: Variant, path: String) -> Variant:
	var cur: Variant = d
	for part in path.split("."):
		if cur is Dictionary and (cur as Dictionary).has(part):
			cur = (cur as Dictionary)[part]
		else:
			return null
	return cur


## The first candidate path that has a value (null counts as none).
static func first(d: Variant, paths: Array) -> Variant:
	for p in paths:
		var v: Variant = at(d, str(p))
		if v != null:
			return v
	return null


static func _num(v: Variant) -> float:
	if v is float or v is int:
		return float(v)
	if v is String and (v as String).is_valid_float():
		return (v as String).to_float()
	return NAN


static func _mbps(v: Variant) -> float:
	var n := _num(v)
	return n / 1.0e6 if not is_nan(n) else NAN


static func _str(v: Variant) -> String:
	return "" if v == null else str(v)


static func sites(arr: Variant) -> Array:
	var out: Array = []
	if not (arr is Array):
		return out
	for s in arr:
		if not (s is Dictionary):
			continue
		var id := _str(first(s, SITE_PATHS["id"]))
		if id == "":
			continue
		out.append({"id": id, "name": _str(first(s, SITE_PATHS["name"])),
			"lat": _num(first(s, SITE_PATHS["lat"])), "lon": _num(first(s, SITE_PATHS["lon"]))})
	return out


static func devices(arr: Variant) -> Array:
	var out: Array = []
	if not (arr is Array):
		return out
	for d in arr:
		if not (d is Dictionary):
			continue
		var id := _str(first(d, DEVICE_PATHS["id"]))
		if id == "":
			continue
		var sig := _num(first(d, DEVICE_PATHS["signal_dbm"]))
		if is_nan(sig):
			# Fallback: the strongest wireless interface's signal.
			var ifs: Variant = at(d, "interfaces")
			if ifs is Array:
				for f in ifs:
					var s2 := _num(at(f, "statistics.signal"))
					if not is_nan(s2) and s2 != 0.0 and (is_nan(sig) or s2 > sig):
						sig = s2
		var status := _str(first(d, DEVICE_PATHS["status"])).to_lower()
		out.append({
			"id": id, "name": _str(first(d, DEVICE_PATHS["name"])),
			"model": _str(first(d, DEVICE_PATHS["model"])),
			"model_name": _str(first(d, DEVICE_PATHS["model_name"])),
			"mac": _str(first(d, DEVICE_PATHS["mac"])).to_lower(),
			"type": _str(first(d, DEVICE_PATHS["type"])).to_lower(),
			"role": _str(first(d, DEVICE_PATHS["role"])).to_lower(),
			"site_id": _str(first(d, DEVICE_PATHS["site_id"])),
			"status": status, "online": status in ["active", "online", "connected"],
			"signal_dbm": sig,
			"down_cap_mbps": _mbps(first(d, DEVICE_PATHS["down_cap_bps"])),
			"up_cap_mbps": _mbps(first(d, DEVICE_PATHS["up_cap_bps"])),
			"freq_mhz": _num(first(d, DEVICE_PATHS["freq_mhz"])),
			"uptime_s": _num(first(d, DEVICE_PATHS["uptime_s"])),
			"last_seen": _str(first(d, DEVICE_PATHS["last_seen"])),
			"firmware": _str(first(d, DEVICE_PATHS["firmware"])),
		})
	return out


## Data links. Per-link statistics may be absent (low confidence): then the
## signal and capacity fall back to the two devices' overview (`by_id` =
## {device id: device row}).
static func links(arr: Variant, by_id: Dictionary = {}) -> Array:
	var out: Array = []
	if not (arr is Array):
		return out
	for l in arr:
		if not (l is Dictionary):
			continue
		var a := _str(first(l, ["from.device.identification.id", "from.device.id", "from.deviceId"]))
		var b := _str(first(l, ["to.device.identification.id", "to.device.id", "to.deviceId"]))
		if a == "" or b == "":
			continue
		var sa := _num(at(l, "from.interface.statistics.signal"))
		var sb := _num(at(l, "to.interface.statistics.signal"))
		var sig := NAN
		for s in [sa, sb]:
			if not is_nan(s) and s != 0.0 and (is_nan(sig) or s < sig):
				sig = s     # the weaker end is the link's signal
		var cap := _mbps(first(l, ["from.interface.statistics.linkCapacity", "to.interface.statistics.linkCapacity", "capacity"]))
		if is_nan(sig) or is_nan(cap):
			var da: Dictionary = by_id.get(a, {}) as Dictionary
			var db: Dictionary = by_id.get(b, {}) as Dictionary
			if is_nan(sig):
				for s in [float(da.get("signal_dbm", NAN)), float(db.get("signal_dbm", NAN))]:
					if not is_nan(s) and (is_nan(sig) or s < sig):
						sig = s
			if is_nan(cap):
				for c in [float(da.get("down_cap_mbps", NAN)), float(db.get("down_cap_mbps", NAN))]:
					if not is_nan(c) and (is_nan(cap) or c < cap):
						cap = c
		var id := _str(first(l, ["id", "identification.id"]))
		out.append({"id": id if id != "" else "%s-%s" % [a, b], "a_dev": a, "b_dev": b,
			"a_if": _str(at(l, "from.interface.identification.name")),
			"b_if": _str(at(l, "to.interface.identification.name")),
			"type": _str(first(l, ["type"])).to_lower(), "state": _str(first(l, ["state"])).to_lower(),
			"signal_dbm": sig, "cap_mbps": cap,
			"tx_mbps": _mbps(at(l, "from.interface.statistics.txRate")),
			"rx_mbps": _mbps(at(l, "from.interface.statistics.rxRate"))})
	return out


## Statistics → {key: [[t_unix, v]]}. Key names are unknown (low
## confidence): every array of {x: ms, y} found at any depth becomes a series
## named by its dotted path.
static func series(stats: Variant) -> Dictionary:
	var out := {}
	_walk_series(stats, "", out)
	return out


static func _walk_series(v: Variant, path: String, out: Dictionary) -> void:
	if v is Dictionary:
		for k in v:
			_walk_series(v[k], (path + "." if path != "" else "") + str(k), out)
	elif v is Array:
		var pts: Array = []
		for e in v:
			if e is Dictionary and (e as Dictionary).has("x") and (e as Dictionary).has("y"):
				var y := _num(e["y"])
				var x := _num(e["x"])
				if not is_nan(x):
					pts.append([x / 1000.0, y])
		if not pts.is_empty():
			out[path] = pts


## The KEY TREE and value types of a reply, with no values (the shape probe;
## ids, names, MACs, IPs never leave). Arrays keep their first element's
## shape and a count.
static func shape(v: Variant, depth: int = 0) -> Variant:
	if depth > 12:
		return "…"
	if v is Dictionary:
		var o := {}
		for k in v:
			o[str(k)] = shape(v[k], depth + 1)
		return o
	if v is Array:
		var a := v as Array
		return {"_array": a.size(), "_first": shape(a[0], depth + 1) if not a.is_empty() else null}
	if v == null:
		return "null"
	if v is bool:
		return "bool"
	if v is int or v is float:
		return "number"
	return "string"
