class_name NetPower
extends RefCounted
## PoE on the graph (plans/NETWORK_DESIGNER_PLAN.md §4.3): which data wire
## carries power, worked out from the two ends' own ports, so a cable drawn by
## hand (the Process lens Cable tool) powers a device exactly as a designed
## one does.
##
## A PSE port = an entry of the item's `specs.net_ports` with `poe_out`
## {std: [..], max_w}. A powered device (PD) has `specs.power_via == "poe"`,
## `specs.poe_port` (the port that takes power) and `specs.poe_in`
## {std: [..], v: [min, max]}. The edge powers the PD when the PSE side's
## port and the PD's input agree (NetPoe.compat).
##
## The ONLY two calls in core files: GraphAcLoad's load walks follow
## poe_children from a PSE that is on; ScadaNet.reach asks pd_source.
##
## Pure and autoload-free.


static func _specs(item: Dictionary) -> Dictionary:
	return item.get("specs", {}) as Dictionary


static func is_pse(item: Dictionary) -> bool:
	for p in _specs(item).get("net_ports", []) as Array:
		if p is Dictionary and (p as Dictionary).has("poe_out"):
			return true
	return false


static func is_pd(item: Dictionary) -> bool:
	return str(_specs(item).get("power_via", "")) == "poe"


static func port_of(item: Dictionary, handle: String) -> Dictionary:
	for p in _specs(item).get("net_ports", []) as Array:
		if p is Dictionary and str((p as Dictionary).get("id", "")) == handle:
			return p
	return {}


## Does `conn` carry PoE from `pse` (at its end of the wire) to `pd`?
static func powers(conn: Dictionary, pse: Dictionary, pd: Dictionary) -> bool:
	if str(conn.get("polarity", "")) != "data" or bool(conn.get("severed", false)):
		return false
	if not is_pd(pd):
		return false
	var pse_id := str(pse.get("id", ""))
	var pd_id := str(pd.get("id", ""))
	var pse_h := ""
	var pd_h := ""
	if str(conn.get("source_item_id", "")) == pse_id and str(conn.get("target_item_id", "")) == pd_id:
		pse_h = str(conn.get("source_handle_id", ""))
		pd_h = str(conn.get("target_handle_id", ""))
	elif str(conn.get("target_item_id", "")) == pse_id and str(conn.get("source_item_id", "")) == pd_id:
		pse_h = str(conn.get("target_handle_id", ""))
		pd_h = str(conn.get("source_handle_id", ""))
	else:
		return false
	var ps := _specs(pd)
	if pd_h != str(ps.get("poe_port", "")):
		return false
	var p := port_of(pse, pse_h)
	if not p.has("poe_out"):
		return false
	var po: Dictionary = p["poe_out"]
	var c := NetPoe.compat(po.get("std", []) as Array, ps.get("poe_in", {}) as Dictionary,
		float(ps.get("own_max_w", 0.0)), float(po.get("max_w", INF)))
	return bool(c.get("powered", false))


## The devices a PSE powers over PoE. `conns_at` = the wires that end on it;
## `get_item` = Callable(id) → item Dictionary.
static func poe_children(pse: Dictionary, conns_at: Array, get_item: Callable) -> Array:
	var out: Array = []
	if not is_pse(pse):
		return out
	var pid := str(pse.get("id", ""))
	for c_v in conns_at:
		var c := c_v as Dictionary
		var other := str(c.get("target_item_id", "")) if str(c.get("source_item_id", "")) == pid else str(c.get("source_item_id", ""))
		if other == pid or other == "":
			continue
		var pd: Dictionary = get_item.call(other)
		if not pd.is_empty() and powers(c, pse, pd):
			out.append(other)
	return out


## The item powering a PD over PoE, or "" (by_id: id → item; conns: data wires).
static func pd_source(pd: Dictionary, conns: Array, by_id: Dictionary) -> String:
	if not is_pd(pd):
		return ""
	var pid := str(pd.get("id", ""))
	for c_v in conns:
		var c := c_v as Dictionary
		var other := ""
		if str(c.get("source_item_id", "")) == pid:
			other = str(c.get("target_item_id", ""))
		elif str(c.get("target_item_id", "")) == pid:
			other = str(c.get("source_item_id", ""))
		else:
			continue
		var pse: Dictionary = by_id.get(other, {}) as Dictionary
		if not pse.is_empty() and powers(c, pse, pd):
			return other
	return ""
