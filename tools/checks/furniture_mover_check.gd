extends RefCounted

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

## A house's furniture moved by hand in first person, with REAL input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/furniture_mover_check.gd -Label furniture_mover -Timeout 900
## The house with the most pieces on the map is used, else the furnished demo
## house is placed. Standing in it with no modifier: a piece is outlined with a
## prompt, held and dragged (it follows, stands on its floor, clear of the
## walls), put down, undone with Ctrl+Z; picked up by a click, turned by the
## wheel and R, put down by a click; Esc puts it back; R turns one aimed at; a
## Ctrl-drag keeps it on the floor; one kitchen fixture moves while the rest of
## its room stays; moving the house carries a moved piece and lifts nothing.

var _fails: Array = []
var _dir := ""
var _main: Node
var _player: Node3D
var _cam: Camera3D
var _mv: FurnitureMover
var _vp: Viewport
var _tree: SceneTree
var _tries := 0


func _ok(cond: bool, what: String) -> bool:
	print("furnmove %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)
	return cond


func _frames(n: int) -> void:
	for _i in n:
		await _tree.process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	_vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


## Looks round by a real mouse motion of `px` (in steps).
func _look(px: Vector2, steps: int = 10) -> void:
	for _i in steps:
		var mm := InputEventMouseMotion.new()
		mm.position = _mid()
		mm.relative = px / float(steps)
		_vp.push_input(mm, true)
		await _tree.process_frame


func _mid() -> Vector2:
	return _vp.get_visible_rect().size * 0.5


func _wheel(up: bool) -> void:
	var b := MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	await HarnessInput.mouse_press(_vp, _mid(), true, false, false, false, b)
	await HarnessInput.mouse_press(_vp, _mid(), false, false, false, false, b)


func _lmb(down: bool, ctrl: bool = false) -> void:
	await HarnessInput.mouse_press(_vp, _mid(), down, false, ctrl)


## Ctrl + a key, then Ctrl let go (the next motion of a real mouse says so).
func _ctrl_key(code: Key) -> void:
	await HarnessInput.key(_vp, code, true)
	ModifierKeys.reset()


func _item(uid: String) -> Dictionary:
	var hid := _mv.house_id()
	for it: Dictionary in HouseSpaces.items(_main, hid, HouseSpaces.house_doc(_main, hid)):
		if str(it["uid"]) == uid:
			return it
	return {}


## Stands the player where the crosshair is on this piece. False when nowhere works.
func _aim_at(it: Dictionary) -> bool:
	var hid := _mv.house_id()
	var doc := HouseSpaces.house_doc(_main, hid)
	var si := int(it["storey"])
	var c: Vector2 = it["centre"]
	var room := str(HouseRooms.room_at(doc, si, c).get("key", ""))
	var hxf := HouseSpaces.house_frame(_main, PlacedPropService.get_prop_record(_main, hid))
	for r in [1.7, 2.2, 2.8, 1.3]:
		for k in 16:
			var p := c + Vector2.from_angle(TAU * float(k) / 16.0) * float(r)
			if str(HouseRooms.room_at(doc, si, p).get("key", "-")) != room:
				continue
			var clear := true
			for o: Dictionary in HouseSpaces.items(_main, hid, doc):
				if int(o["storey"]) == si and Geometry2D.is_point_in_polygon(p,
						HouseRooms.item_poly(o["centre"], (o["size"] as Vector2) + Vector2(0.7, 0.7), float(o["yaw"]))):
					clear = false
			if not clear:
				continue
			_player.global_position = hxf * Vector3(p.x, HouseDoc.storey_y(doc, si) + 0.08, p.y)
			_player.set("velocity", Vector3.ZERO)
			await _frames(3)
			var at := hxf * Vector3(c.x, HouseDoc.storey_y(doc, si) + HousePick3D.item_height(it) * 0.5, c.y)
			_point_at(at)
			_mv._refresh(true)
			await _frames(8)
			if str(_mv.current_item().get("uid", "")) == str(it["uid"]):
				return true
			if _tries < 12 and not _mv._ready_to_aim():
				_tries += 1
				var ray := _mv._ray()
				var inv := _mv.house_xf().affine_inverse()
				var hit := HousePick3D.ray(_mv._boxes, inv * (ray[0] as Vector3), inv.basis * (ray[1] as Vector3))
				var q := PhysicsRayQueryParameters3D.create(ray[0], (ray[0] as Vector3) + (ray[1] as Vector3) * 5.0)
				q.exclude = _mv._player_rids()
				var b := _player.get_world_3d().direct_space_state.intersect_ray(q)
				var bn := b.get("collider") as Node
				print("furnmove debug %s: ready %s capture %s cam %s riding %s tool %s hit %s t %.2f block %s at %.2f aim err %.2f" % [it["label"], _mv._ready_to_aim(),
					CursorController.should_capture_look(), _vp.get_camera_3d() == _cam, _player.get("is_riding"),
					_player.get("tool_manager").call("get_current_tool") if _player.get("tool_manager") != null else "-", hit.get("id", "none"), float(hit.get("t", -1.0)),
					str(bn.get_path()).right(60) if bn != null else "-", (ray[0] as Vector3).distance_to(b.get("position", ray[0])),
					(ray[1] as Vector3).angle_to(at - (ray[0] as Vector3))])
	return false


func _point_at(at: Vector3) -> void:
	var d := at - _cam.global_position
	_player.rotation.y = atan2(-d.x, -d.z)
	_cam.rotation.x = atan2(d.y, Vector2(d.x, d.z).length())


func _node_of(it: Dictionary) -> Node3D:
	return PlacedPropRuntime.find_by_prop_id(_main, str(it["room_prop"]) if str(it["kind"]) == "fixture" else str(it["id"]))


func _floor_gap(it: Dictionary) -> float:
	var hid := _mv.house_id()
	var hxf := HouseSpaces.house_frame(_main, PlacedPropService.get_prop_record(_main, hid))
	var sy := HouseDoc.storey_y(HouseSpaces.house_doc(_main, hid), int(it["storey"]))
	return _node_of(it).global_position.y - (hxf.origin.y + sy)


## The demo house has no furniture: a chair and a table in the middle of its
## biggest rooms, a stove and a sink in the kitchen. Then it is raised 0.4 m.
func _furnish_demo(hid: String) -> void:
	var doc := HouseSpaces.house_doc(_main, hid)
	HouseSpaces.sync(_main, hid, doc)
	var n := 0
	for r: Dictionary in HouseRooms.rooms(doc):
		var p: Vector2 = r["point"]
		if str(r["type"]) == "kitchen":
			print("furnmove stove %s sink %s" % [HouseSpaces.place_fixture(_main, hid, doc, "stove", p, 0.0, 0),
				HouseSpaces.place_fixture(_main, hid, doc, "sink", p + Vector2(1.0, 0.0), 0.0, 0)])
		else:
			n += 1
			print("furnmove chair %s" % HouseSpaces.place_module(_main, hid, doc, "hf_armchair", p, 0.0, 0))
	await _frames(10)
	var before := _worst_gap(hid)
	var spec: Dictionary = (PlacedPropService.get_prop_record(_main, hid)["building_spec"] as Dictionary).duplicate(true)
	spec["base_y_offset_m"] = 0.4
	TerrainSurfaceQuery.find_terrain_loader(_main).call("update_prop_record", hid, {"building_spec": spec})
	await _frames(30)
	_ok(before < 0.02 and _worst_gap(hid) < 0.02, "raising the house 0.4 m takes the furniture up with its floor (%.3f -> %.3f m off)"
		% [before, _worst_gap(hid)])


## The farthest any piece's prop is from the floor you stand on (a ray down onto
## the house's own collision, from over the piece).
func _worst_gap(hid: String) -> float:
	var doc := HouseSpaces.house_doc(_main, hid)
	var hxf := HouseSpaces.house_frame(_main, PlacedPropService.get_prop_record(_main, hid))
	var worst := 0.0
	var mine: Array[RID] = []
	for it: Dictionary in HouseSpaces.items(_main, hid, doc):
		for b in _node_of(it).find_children("*", "CollisionObject3D", true, false):
			mine.append((b as CollisionObject3D).get_rid())
	for it2: Dictionary in HouseSpaces.items(_main, hid, doc):
		if bool(it2.get("wall", false)):
			continue
		var c: Vector2 = it2["centre"]
		var top := hxf * Vector3(c.x, HouseDoc.storey_y(doc, int(it2["storey"])) + 1.0, c.y)
		var q := PhysicsRayQueryParameters3D.create(top, top + Vector3.DOWN * 3.0)
		q.exclude = mine
		var h := _player.get_world_3d().direct_space_state.intersect_ray(q)
		var floor_y := float((h.get("position", top) as Vector3).y)
		var gap := absf(_node_of(it2).global_position.y - floor_y)
		if gap > 0.02:
			print("furnmove %s stands %.3f m off the floor under it" % [it2["label"], gap])
		worst = maxf(worst, gap)
	return worst


func run(main: Node, harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	_vp = main.get_viewport()
	_dir = str(harness.call("shots_dir")) if harness.has_method("shots_dir") else ProjectSettings.globalize_path("user://screenshots/furniture_mover")
	DirAccess.make_dir_recursive_absolute(_dir)
	_player = main.get_node_or_null("Player") as Node3D
	_mv = _player.get_node_or_null("FurnitureMover") as FurnitureMover
	_cam = _player.get("camera") as Camera3D
	if not _ok(_mv != null and _cam != null, "the player has a furniture mover"):
		return {"ok": false}
	if bool(_player.get("is_riding")):
		_player.call("_dismount_vehicle")
		await _frames(30)
	_ok(not bool(_player.get("is_riding")), "on foot")
	var clock0 := float(main.get("time_scale"))
	main.set("time_scale", 0.0)
	main.set("day_time", 13.0)
	# the house
	var layer := PlacedPropService._layer_for_main(main)
	var hid := ""
	var most := 2
	for rec: Dictionary in layer.props:
		var n := PlacedPropHosts.children_of(layer, str(rec["id"])).size()
		if rec.get("building_spec") is Dictionary and n > most:
			most = n
			hid = str(rec["id"])
	var made := hid == ""
	if made:
		var at := HouseCheckSpot.free_spot(main, Vector2(_player.global_position.x, _player.global_position.z))
		var res := HouseDemo.place(main, at.x, at.y)
		await _frames(30)
		hid = str(res.get("prop_id", res.get("id", "")))
		await _furnish_demo(hid)
	var hrec := PlacedPropService.get_prop_record(main, hid)
	print("furnmove house %s %s" % [hid, "made" if made else "on the map"])
	_player.global_position = HouseSpaces.house_frame(main, hrec).origin + Vector3(0, 0.3, 0)
	CursorController.set_paused(true)
	await _frames(4)
	CursorController.set_paused(false)
	await _frames(20)
	var yaw0 := _player.rotation.y
	await _look(Vector2(100, 0))
	_ok(absf(angle_difference(_player.rotation.y, yaw0)) > 0.02, "the mouse looks round (%s)" % str(Input.mouse_mode))
	_mv._refresh(true)
	if not _ok(_mv.house_id() == hid, "standing in the house, it is the house worked on"):
		return {"ok": false}
	var doc := HouseSpaces.house_doc(main, hid)
	var items := HouseSpaces.items(main, hid, doc)
	print("furnmove %d pieces" % items.size())
	_ok(_worst_gap(hid) < 0.02, "every piece stands on the floor you walk on (worst %.3f m off)" % _worst_gap(hid))
	# a module to carry: one that can be aimed at
	var mod := {}
	var fix := {}
	for it: Dictionary in items:
		if bool(it.get("wall", false)):
			continue
		if str(it["kind"]) == "module" and mod.is_empty() and float((it["size"] as Vector2).x) < 2.6 and await _aim_at(it):
			mod = it
	if not _ok(not mod.is_empty(), "a piece of furniture lights up under the crosshair with no key held"):
		return {"ok": false}
	print("furnmove module %s size %s at %s" % [mod["label"], mod["size"], mod["centre"]])
	var ch: Node = _player.get_node("InteractionFocus").get("_crosshair")
	_ok("drag to move" in str(ch.call("get_prompt_text")), "the prompt says what to do: '%s'" % str(ch.call("get_prompt_text")))
	_ok(absf(_floor_gap(mod)) < 0.02, "it stands on its floor (%.3f m)" % _floor_gap(mod))
	await _shot("01_aimed")

	# 1. hold and drag
	var uid := str(mod["uid"])
	await _lmb(true)
	_ok(_mv.is_carrying(), "holding the button takes hold of it")
	await _frames(2)
	_ok((_mv.carry_pose()["centre"] as Vector2).distance_to(mod["centre"]) < 0.25, "it does not jump when taken (%.2f m)"
		% (_mv.carry_pose()["centre"] as Vector2).distance_to(mod["centre"]))
	await _look(Vector2(160, 0), 16)
	await _frames(4)
	await _shot("02_dragging")
	_ok(_player.get_node("GrabController").call("blocks_tool_use") == true, "the tool in your belt does not fire while you drag")
	var pose := _mv.carry_pose()
	var why := str(pose["why"])
	await _frames(25)
	await _lmb(false)
	await _frames(6)
	var now := _item(uid)
	_ok(not _mv.is_carrying(), "letting go puts it down")
	_ok(why == "" and (now["centre"] as Vector2).distance_to(mod["centre"]) > 0.2, "it moved %.2f m (%s)" % [
		(now["centre"] as Vector2).distance_to(mod["centre"]), why])
	_ok(absf(_floor_gap(now)) < 0.02, "and stands on the floor (%.3f m)" % _floor_gap(now))
	_ok(_node_of(now).global_position.distance_to(PlacedPropHosts.record_frame(main, PlacedPropService.get_prop_record(main, str(now["id"]))).origin) < 0.02,
		"drawn where its record says")
	await _shot("03_put_down")

	# 2. undo / redo
	await _ctrl_key(KEY_Z)
	await _frames(8)
	_ok((_item(uid)["centre"] as Vector2).distance_to(mod["centre"]) < 0.01, "Ctrl+Z puts it back")
	_ok(absf(_floor_gap(_item(uid))) < 0.02, "on the floor too")
	await _ctrl_key(KEY_Y)
	await _frames(8)
	_ok((_item(uid)["centre"] as Vector2).distance_to(now["centre"]) < 0.01, "Ctrl+Y moves it again")
	await _ctrl_key(KEY_Z)
	await _frames(8)

	# 3. click to pick up, wheel and R, click to put down
	if _ok(await _aim_at(_item(uid)), "aimed at again"):
		await _lmb(true)
		await _lmb(false)
		await _frames(4)
		_ok(_mv.is_carrying(), "a click picks it up and keeps hold of it")
		var y0 := float(_mv.carry_pose()["yaw"])
		await _wheel(true)
		_ok(absf(absf(wrapf(float(_mv.carry_pose()["yaw"]) - y0, -180, 180)) - 15.0) < 0.1, "the wheel turns it 15 degrees")
		await _wheel(false)
		await HarnessInput.key(_vp, KEY_R)
		_ok(absf(absf(wrapf(float(_mv.carry_pose()["yaw"]) - y0, -180, 180)) - 90.0) < 0.1, "R turns it a quarter")
		await _frames(3)
		await _shot("04_turned")
		var w := str(_mv.carry_pose()["why"])
		await _lmb(true)
		await _lmb(false)
		await _frames(6)
		_ok(not _mv.is_carrying() and w == "" and absf(absf(wrapf(float(_item(uid)["yaw"]) - y0, -180, 180)) - 90.0) < 0.2,
			"the next click puts it down, turned (%s)" % w)
		await _ctrl_key(KEY_Z)
		await _frames(8)
		_ok(absf(wrapf(float(_item(uid)["yaw"]) - y0, -180, 180)) < 0.2, "Ctrl+Z turns it back")

	# 4. Esc
	if _ok(await _aim_at(_item(uid)), "aimed at again"):
		var before := PlacedPropService.get_prop_record(main, uid).duplicate(true)
		var p0 := _node_of(mod).global_position
		await _lmb(true)
		await _look(Vector2(140, 0), 8)
		await HarnessInput.key(_vp, KEY_ESCAPE)
		await _frames(4)
		await _lmb(false)
		_ok(not _mv.is_carrying() and _node_of(mod).global_position.distance_to(p0) < 0.005 \
			and PlacedPropService.get_prop_record(main, uid) == before, "Esc puts it back and changes nothing")
		_ok(not CursorController.is_paused() and CursorController.should_capture_look(), "and does not open the pause cursor")

	# 5. R on the spot
	if _ok(await _aim_at(_item(uid)), "aimed at again"):
		var y1 := float(_item(uid)["yaw"])
		await HarnessInput.key(_vp, KEY_R, false, true)
		await _frames(6)
		_ok(absf(absf(wrapf(float(_item(uid)["yaw"]) - y1, -180, 180)) - 90.0) < 0.2, "Shift+R turns the one you aim at")
		var tb := main.find_child("EditToolbarUI", true, false)
		_ok(not CursorController.has_tool_overlay(), "and opens no tool (%s)" % str(tb != null))
		await _ctrl_key(KEY_Z)
		await _frames(8)

	# 6. Ctrl-drag (the old way to move a prop)
	if _ok(await _aim_at(_item(uid)), "aimed at again"):
		_mv.clear_target()
		for _i in 6:
			var mm := InputEventMouseMotion.new()
			mm.position = _mid()
			mm.ctrl_pressed = true
			_vp.push_input(mm, true)
			await _tree.process_frame
		await _lmb(true, true)
		for _i in 30:
			var mm := InputEventMouseMotion.new()
			mm.position = _mid()
			mm.ctrl_pressed = true
			mm.relative = Vector2(5, 0)
			_vp.push_input(mm, true)
			await _tree.process_frame
			if not _mv.is_carrying():
				await _tree.create_timer(0.02).timeout
		_ok(_mv.is_carrying(), "a Ctrl-drag carries it along the floor too")
		await _lmb(false, true)
		await _frames(6)
		_ok(not _mv.is_carrying() and absf(_floor_gap(_item(uid))) < 0.02, "and leaves it on the floor (%.3f m)" % _floor_gap(_item(uid)))
		ModifierKeys.reset()
		await _ctrl_key(KEY_Z)
		await _frames(8)

	# 7. one fixture of a room
	for it: Dictionary in HouseSpaces.items(main, hid, doc):
		if fix.is_empty() and str(it["kind"]) == "fixture" and await _aim_at(it):
			fix = it
	if fix.is_empty():
		print("furnmove note: no room fixture could be aimed at here")
	else:
		print("furnmove fixture %s" % fix["label"])
		var others := {}
		for it: Dictionary in HouseSpaces.items(main, hid, doc):
			if str(it.get("room_prop", "")) == str(fix["room_prop"]) and str(it["uid"]) != str(fix["uid"]):
				others[str(it["uid"])] = it["centre"]
		await _lmb(true)
		var yw := _player.rotation.y
		var cc: Vector2 = _mv.carry_pose()["centre"]
		await _look(Vector2(60, 0), 8)
		await _frames(3)
		print("furnmove look turned %.3f rad (mouse %d, player captured %s), carried %s -> %s, off %s plane %.2f carrying %s" % [angle_difference(yw, _player.rotation.y),
			Input.mouse_mode, _player.get("is_mouse_captured"), cc, _mv.carry_pose()["centre"], _mv._off, _mv._plane_y, _mv.is_carrying()])
		await _shot("05_fixture_dragging")
		var w2 := str(_mv.carry_pose()["why"])
		await _frames(25)
		await _lmb(false)
		await _frames(8)
		var f2 := _item(str(fix["uid"]))
		var moved := (f2["centre"] as Vector2).distance_to(fix["centre"])
		_ok(moved > 0.05 or w2 != "", "one fixture moves by itself (%.2f m, %s)" % [moved, w2])
		var same := true
		for u: String in others:
			same = same and (_item(u)["centre"] as Vector2).distance_to(others[u]) < 0.001
		_ok(same, "the %d others in the room stay" % others.size())
		_ok((_node_of(f2).get_node("ModelRoot") as Node3D).visible, "the room is drawn again")
		await _shot("06_fixture_down")
		if moved > 0.05:
			await _ctrl_key(KEY_Z)
			await _frames(8)
			_ok((_item(str(fix["uid"]))["centre"] as Vector2).distance_to(fix["centre"]) < 0.01, "Ctrl+Z puts the fixture back")

	# 8. the house moves: everything keeps its place on it
	var locals := {}
	for c: Dictionary in PlacedPropHosts.children_of(layer, hid):
		locals[str(c["id"])] = (PlacedPropHosts.link_of(c)["local"] as Array).duplicate()
	hrec = PlacedPropService.get_prop_record(main, hid)
	PlacedPropService.update_prop_record(main, hid, {"x": float(hrec["x"]) + 1.0}, true)
	await _frames(20)
	var worst := 0.0
	for c: Dictionary in PlacedPropHosts.children_of(layer, hid):
		var want := PlacedPropHosts.carried(HouseSpaces.house_frame(main, PlacedPropService.get_prop_record(main, hid)), locals[str(c["id"])])
		var nd := PlacedPropRuntime.find_by_prop_id(main, str(c["id"]))
		worst = maxf(worst, nd.global_position.distance_to(want.origin))
	_ok(worst < 0.02, "the house moved a metre and every piece went with it (worst %.3f m off)" % worst)

	if made:
		TerrainSurfaceQuery.find_terrain_loader(main).call("delete_prop_by_id", hid)
	main.set("time_scale", clock0)
	return {"ok": _fails.is_empty(), "failed": _fails}
