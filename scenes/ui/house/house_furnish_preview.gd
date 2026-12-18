class_name HouseFurnishPreview
extends Node3D

## The furniture and equipment of a placed house, drawn in the designer's 3D tab
## (F-057 phase 5). The studio is its own world, so the room props that stand
## around a placed house in the game are not there: this puts them in from the
## plan's `HouseSpaces.items`.
##
##   var fp := HouseFurnishPreview.new()
##   fp.set_items(items, doc)        # rebuilt only when what is drawn changed
##   fp.set_shown(storey)            # hides the storeys above the one looked into
##
## Room fixtures go through `SpaceRoomBuilder.draw_fixture`; modules are
## `ModelCatalog.instantiate(model_id)` instances (a box of their size when the
## model will not build). Children are named `i_<uid>` and carry meta `uid`,
## `storey`. Pose: the item's centre and yaw in the plan, up from its storey's
## floor, in the house frame. Nodes are kept while their uid, pose and kind are
## unchanged, so a drag that does not touch the furniture rebuilds nothing.

var _sig := 0
var _nodes: Dictionary = {}        ## uid -> Node3D
var _keys: Dictionary = {}         ## uid -> the key the node was built for
var stat_builds := 0               ## nodes made (a kept node does not count)


static func item_key(it: Dictionary, doc: Dictionary) -> String:
	var sz: Vector2 = it.get("size", Vector2.ZERO)
	var fs: Variant = it.get("furniture_spec")
	return ("%d|" % (fs as Dictionary).hash() if fs is Dictionary else "") + ("%.3f|" % float(it.get("height", 0.0))) + "%s|%s|%s|%.3f,%.3f|%.2f|%d|%.3f|%.3f,%.3f" % [str(it.get("kind", "")), str(it.get("catalog", it.get("module", ""))),
		str(it.get("wall", false)), (it["centre"] as Vector2).x, (it["centre"] as Vector2).y,
		float(it["yaw"]), int(it.get("storey", 0)), HouseDoc.storey_y(doc, int(it.get("storey", 0))), sz.x, sz.y]


func set_items(items: Array, doc: Dictionary) -> void:
	var sig := 0
	var want: Dictionary = {}
	for it_v: Variant in items:
		var it: Dictionary = it_v
		var k := item_key(it, doc)
		want[str(it["uid"])] = k
		sig = hash([sig, k])
	if sig == _sig and want.size() == _nodes.size():
		return
	_sig = sig
	for uid: String in _nodes.keys():
		if not want.has(uid) or str(_keys.get(uid, "")) != str(want[uid]):
			var old: Node3D = _nodes[uid]
			if is_instance_valid(old):
				if old.get_parent() == self:
					remove_child(old)
				old.queue_free()
			_nodes.erase(uid)
			_keys.erase(uid)
	for it_v: Variant in items:
		var it: Dictionary = it_v
		var uid := str(it["uid"])
		if _nodes.has(uid):
			continue
		var node := _make(it, doc)
		if node == null:
			continue
		node.name = "i_%d" % _nodes.size() + "_" + uid.validate_node_name()
		node.set_meta("uid", uid)
		node.set_meta("storey", int(it.get("storey", 0)))
		add_child(node)
		_nodes[uid] = node
		_keys[uid] = want[uid]
		stat_builds += 1


func item_count() -> int:
	return _nodes.size()


func node_of(uid: String) -> Node3D:
	return _nodes.get(uid) as Node3D


## Storeys above `shown` are put away (the view does not show them).
func set_shown(shown: int) -> void:
	for uid: String in _nodes:
		var n: Node3D = _nodes[uid]
		n.visible = int(n.get_meta("storey", 0)) <= shown


func _make(it: Dictionary, doc: Dictionary) -> Node3D:
	var c: Vector2 = it["centre"]
	var yaw := float(it["yaw"])
	var sy := HouseDoc.storey_y(doc, int(it.get("storey", 0)))
	var root := Node3D.new()
	if str(it.get("kind", "")) == "fixture":
		var cat := str(it.get("catalog", ""))
		var isz: Vector2 = it.get("size", Vector2.ZERO)
		var fix := {"catalog": cat, "x": 0.0, "z": 0.0, "yaw_deg": yaw}
		if isz.x > 0.0 and not SpaceFixtureCatalog.resizable_of(cat).is_empty():
			fix["size"] = [isz.x, isz.y, float(it.get("height", SpaceFixtureCatalog.size_of(cat).z))]
		var buckets := {}
		SpaceRoomBuilder.draw_fixture(buckets, fix)
		if buckets.is_empty():
			return _box_stand_in(it, root, c, sy)
		SpaceRoomBuilder.commit(root, buckets, "Mesh")
		# draw_fixture puts a cook's counter half a metre on from its record: put the body at the item's centre.
		var b := SpaceFixtureCatalog.body_centre(fix)
		root.position = Vector3(c.x - b.x, sy, c.y - b.z)
		return root
	var row := HouseModuleCatalog.row(str(it.get("module", "")))
	var model: Node3D = null
	if not row.is_empty():
		var ex := HouseModuleCatalog.record_extra(str(it["module"]))
		if it.get("furniture_spec") is Dictionary:
			ex[HomeFurniture.KEY] = it["furniture_spec"]
		model = ModelCatalog.instantiate(str(row["model_id"]), ex)
	if model == null:
		return _box_stand_in(it, root, c, sy)
	root.add_child(model)
	var up := float(row.get("mount_y", 0.0)) if bool(row.get("wall", false)) else 0.0
	root.position = Vector3(c.x, sy + up, c.y)
	root.rotation = Vector3(0.0, deg_to_rad(yaw), 0.0)
	return root


func _box_stand_in(it: Dictionary, root: Node3D, c: Vector2, sy: float) -> Node3D:
	var size: Vector2 = it["size"]
	var h := HousePick3D.item_height(it)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(size.x, h, size.y)
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.62, 0.55, 0.45)
	mi.material_override = mat
	mi.position = Vector3(0.0, h * 0.5, 0.0)
	root.add_child(mi)
	root.position = Vector3(c.x, sy, c.y)
	root.rotation = Vector3(0.0, deg_to_rad(float(it["yaw"])), 0.0)
	return root
