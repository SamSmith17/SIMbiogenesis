class_name ArenaBoard
extends RefCounted

## Pure read of a ClosureMetrics dict into six ring states and the white center.
##
## The flag is always the whole picture (2026-11-27): every ring is present
## and drawn as a full circle. Closure changes the station's numbers and,
## when a scored flow is critical, stops that ring's arrow. It does not
## shorten a ring, dim it away, or keep Structure / Information off the flag.
## Those two are present and not closed until a later phase scores them.
##
## `extra.phase`, if passed, is ignored. `extra.scored` defaults to the four
## flows. A structure or information payload in `extra` does not affect the
## center while that id is unscored.

const ClosureMetricsScript := preload("res://system_graph/closure_metrics.gd")

const WASTE_KINDS: Array[String] = ["greywater", "blackwater", "biomass"]


static func evaluate(closure: Dictionary, extra: Dictionary = {}) -> Dictionary:
	var channels: Dictionary = closure.get("channels", {}) as Dictionary
	var scored: Array = extra.get("scored", ArenaPalette.FLOWS)
	var rings := {}
	for id in ArenaPalette.PLACEMENT:
		if id in scored and channels.has(id):
			rings[id] = _scored_ring(id, channels[id] as Dictionary)
		else:
			rings[id] = _present_unclosed(id)
	return {
		"rings": rings,
		"center_lit": _center_lit(rings, scored),
		"scored_ids": scored.duplicate(),
	}


## The item the station names. {} when the domain has nothing to point at.
## `why` is why this one: short, store, full, charge, or fuel.
## Water / food: a habitat starved of that kind, else the lowest tank.
## Waste: the fullest greywater, blackwater, or biomass tank.
## Energy: the lowest battery state of charge, else the lowest fuel tank.
static func worst(domain: String, items: Array) -> Dictionary:
	if domain == "energy":
		var bat := _lowest(_batteries(items), _soc_of)
		if not bat.is_empty():
			return _why(bat, "charge")
		return _why(_lowest(_tanks_where(items, _is_fuel), _level_of), "fuel")
	if domain == "waste":
		return _why(_highest(_tanks_where(items, _is_waste), _level_of), "full")
	if domain == "water" or domain == "food":
		var hungry := _starved_habitat(items, domain)
		if not hungry.is_empty():
			return _why(hungry, "short")
		return _why(_lowest(_tanks_of_kind(items, domain), _level_of), "store")
	return {}


static func _scored_ring(id: String, ch: Dictionary) -> Dictionary:
	var status := ClosureMetricsScript.channel_status(ch)
	return {
		"hue": ArenaPalette.hue(id),
		"status": status,
		"closure_pct": float(ch.get("closure_pct", 0.0)),
		"autonomy_days": float(ch.get("autonomy_days", 0.0)),
		"active": bool(ch.get("active", false)),
		"present": true,
		"scored": true,
		"arc": 1.0,
		"alpha": 1.0,
		"stall": status == ClosureMetricsScript.STATUS_CRITICAL,
	}


static func _present_unclosed(id: String) -> Dictionary:
	return {
		"hue": ArenaPalette.hue(id),
		"status": "unscored",
		"closure_pct": 0.0,
		"autonomy_days": 0.0,
		"active": false,
		"present": true,
		"scored": false,
		"arc": 1.0,
		"alpha": 1.0,
		"stall": false,
	}


## Lit when at least one scored flow is in use and none of those is critical.
## Idle does not block. Warn does not block. An empty site stays dark.
static func _center_lit(rings: Dictionary, scored: Array) -> bool:
	var any_active := false
	for id in scored:
		if id not in ArenaPalette.FLOWS:
			continue
		var ring: Dictionary = rings.get(id, {}) as Dictionary
		if not bool(ring.get("active", false)):
			continue
		any_active = true
		if str(ring.get("status", "")) == ClosureMetricsScript.STATUS_CRITICAL:
			return false
	return any_active


static func _starved_habitat(items: Array, kind: String) -> Dictionary:
	for it in items:
		if typeof(it) != TYPE_DICTIONARY:
			continue
		var item := it as Dictionary
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		if str(specs.get("role", "")) != "habitat":
			continue
		var kinds: Array = specs.get("starved_kinds", []) as Array
		if kind in kinds:
			return _named(item)
	return {}


static func _batteries(items: Array) -> Array:
	var out: Array = []
	for it in items:
		if typeof(it) != TYPE_DICTIONARY:
			continue
		var ty := str((it as Dictionary).get("type", ""))
		if ty == "battery" or ty == "smartbattery":
			out.append(it)
	return out


static func _tanks_of_kind(items: Array, kind: String) -> Array:
	var out: Array = []
	for it in items:
		if typeof(it) != TYPE_DICTIONARY:
			continue
		var item := it as Dictionary
		if str(item.get("type", "")) != "resource":
			continue
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		if str(specs.get("resource_kind", "")) == kind:
			out.append(item)
	return out


static func _tanks_where(items: Array, pred: Callable) -> Array:
	var out: Array = []
	for it in items:
		if typeof(it) != TYPE_DICTIONARY:
			continue
		var item := it as Dictionary
		if str(item.get("type", "")) != "resource":
			continue
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		if pred.call(str(specs.get("resource_kind", ""))):
			out.append(item)
	return out


static func _is_waste(kind: String) -> bool:
	return kind in WASTE_KINDS


static func _is_fuel(kind: String) -> bool:
	return GraphDomainFilter.kind_domain(kind) == GraphDomainFilter.FUEL


static func _level_of(item: Dictionary) -> float:
	return float((item.get("specs", {}) as Dictionary).get("level", 0.0))


static func _soc_of(item: Dictionary) -> float:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	if specs.has("soc"):
		return float(specs.get("soc", 0.0))
	return float(specs.get("level", 0.0))


static func _why(item: Dictionary, why: String) -> Dictionary:
	if item.is_empty():
		return {}
	item["why"] = why
	return item


static func _named(item: Dictionary) -> Dictionary:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var id := str(item.get("id", ""))
	var nm := str(specs.get("name", ""))
	return {"id": id, "name": nm if not nm.is_empty() else id}


static func _lowest(pool: Array, metric: Callable) -> Dictionary:
	var best: Dictionary = {}
	var best_v := INF
	for it in pool:
		var item := it as Dictionary
		var v := float(metric.call(item))
		if v < best_v:
			best_v = v
			best = _named(item)
	return best


static func _highest(pool: Array, metric: Callable) -> Dictionary:
	var best: Dictionary = {}
	var best_v := -INF
	for it in pool:
		var item := it as Dictionary
		var v := float(metric.call(item))
		if v > best_v:
			best_v = v
			best = _named(item)
	return best
