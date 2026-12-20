class_name VegetationUndo
extends RefCounted

## Lightweight undo stack for manual vegetation bulk + auto-veg edit snapshots.

const MAX_DEPTH := 24

var _stack: Array = []


func clear() -> void:
	_stack.clear()


func can_undo() -> bool:
	return not _stack.is_empty()


func push_combined(manual_bulk: Dictionary, auto_edits: AutoVegetationEdits,
		label: String = "", hero: Variant = null) -> void:
	var snap := {
		"type": "combined",
		"label": label,
		"bulk": _dup_bulk(manual_bulk),
	}
	if hero is Array:
		snap["hero"] = (hero as Array).duplicate(true)
	if auto_edits != null:
		snap["auto_edits"] = auto_edits.serialize()
	_push(snap)


func pop() -> Dictionary:
	if _stack.is_empty():
		return {}
	return _stack.pop_back() as Dictionary


static func _dup_bulk(src: Dictionary) -> Dictionary:
	# Every species the layer holds, named ones (maple, sword_fern) too: with
	# only the five generic families an edit to a named species never undid.
	var out := {}
	var keys: Array = src.keys()
	for fam in VegetationLayer.ALL_SPECIES:
		if not keys.has(fam):
			keys.append(fam)
	for species in keys:
		var arr: Array = []
		var recs: Variant = src.get(species, [])
		if recs is Array:
			for item in (recs as Array):
				if item is Dictionary:
					arr.append((item as Dictionary).duplicate(true))
		out[str(species)] = arr
	return out


static func restore_manual_bulk(layer: VegetationLayer, snap: Dictionary) -> void:
	if layer == null or not snap.has("bulk"):
		return
	var bulk: Dictionary = snap["bulk"]
	# A species first planted after the snapshot goes back to empty.
	for species in layer.bulk.keys():
		if not bulk.has(species):
			layer.bulk[species] = []
	for species in bulk.keys():
		layer.bulk[species] = (bulk[species] as Array).duplicate(true)
	if snap.get("hero") is Array:
		layer.hero = (snap["hero"] as Array).duplicate(true)


static func restore_auto_edits(edits: AutoVegetationEdits, data: Dictionary) -> void:
	if edits == null or data.is_empty():
		return
	edits.deserialize(data)


func _push(snap: Dictionary) -> void:
	_stack.append(snap)
	while _stack.size() > MAX_DEPTH:
		_stack.pop_front()
