class_name NextUpMark
extends RefCounted

## F-041 P2: the small "next" mark over the packed kit the swarm queue will
## build next. A waiting kit has no build site, so the director keeps one
## Label3D per next-up prop here. Hidden when Build labels is Off and while a
## video export / preview holds the clock (the same rules as a build site's
## label). Static, so a selftest can drive the pure half.

const NODE_NAME := "NextUpMark"
const HEIGHT_M := 1.7
const TEXT := "next"

static var _marks: Dictionary = {}   # prop id -> Label3D


## Whether the mark shows for the player's Build labels mode.
static func shown(mode: String, filming: bool) -> bool:
	return mode != BuildLabels.MODE_OFF and not filming


## Make the marks match `ids` (prop ids): add the missing, drop the rest.
static func sync(main: Node, ids: Array) -> void:
	if main == null:
		clear()
		return
	var filming := false
	if main.has_method("clock_hold_owner"):
		filming = str(main.call("clock_hold_owner")) in [ClimelapseCapture.CLOCK_OWNER, "climelapse_preview"]
	var vis := shown(NpcDisplayPrefs.build_labels(), filming)
	for pid in _marks.keys():
		var lab: Variant = _marks[pid]
		if not ids.has(pid) or not is_instance_valid(lab):
			if is_instance_valid(lab):
				(lab as Node).queue_free()
			_marks.erase(pid)
	for pid in ids:
		var key := str(pid)
		if _marks.has(key) and is_instance_valid(_marks[key]):
			(_marks[key] as Label3D).visible = vis
			continue
		var prop: Node = PlacedPropRuntime.find_by_prop_id(main, key)
		if prop == null or not (prop is Node3D):
			continue
		var lab := Label3D.new()
		lab.name = NODE_NAME
		lab.text = TEXT
		lab.top_level = true
		lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lab.no_depth_test = true
		lab.fixed_size = true
		lab.pixel_size = 0.0007
		lab.font_size = 22
		lab.outline_size = 8
		lab.modulate = Color(1.0, 0.93, 0.72)
		lab.visible = vis
		prop.add_child(lab)
		lab.global_position = (prop as Node3D).global_position + Vector3(0.0, HEIGHT_M, 0.0)
		_marks[key] = lab


static func ids() -> Array:
	var out: Array = []
	for pid in _marks.keys():
		if is_instance_valid(_marks[pid]):
			out.append(pid)
	return out


static func mark(prop_id: String) -> Label3D:
	var v: Variant = _marks.get(prop_id, null)
	return v as Label3D if is_instance_valid(v) else null


static func clear() -> void:
	for pid in _marks.keys():
		if is_instance_valid(_marks[pid]):
			(_marks[pid] as Node).queue_free()
	_marks.clear()
