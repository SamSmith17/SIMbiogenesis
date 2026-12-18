class_name FurnitureMover
extends Node

## Furniture and fixtures of a placed house, moved by hand in first person.
## A child of the Player beside InteractionFocus (which asks `update_target`
## each frame and shows `prompt`) and GrabController (a Ctrl-drag on a piece of
## furniture is handed here: its own drag drops a prop on the terrain, through
## the floor).
##
## In or beside a house, aim at a piece with empty hands (no modifier): it
## gets an outline and a prompt.
##   hold the left button and look round = carry it, let go = put it down
##   a click = pick it up, the next click puts it down (walk about with it)
##   R / Shift+R = a quarter turn, the wheel = 15 degrees (carried)
##   Esc or the right button = put it back where it was
##   Ctrl+Z / Ctrl+Y = the world's ordinary undo of a move
##
## The pieces are the designer's own items (HouseSpaces.items), so one counter
## of a kitchen moves though the whole kitchen is one prop. A piece stays on a
## floor of the house: its place is worked out in the house's frame and
## committed by HouseSpaces.move_item, the designer's own move. It slides along
## walls instead of going into them; Alt held lets it overlap them.

const REACH_M := 4.0
const MAX_OUT_M := 5.0             ## how far off a piece is carried at most
const REFRESH_S := 0.5             ## how often the house and its pieces are looked up
const HOUSE_RANGE_M := 45.0
const CLICK_PX := 8.0
const CLICK_S := 0.35
const WHEEL_DEG := 15.0
const COL_AIM := Color(0.35, 0.92, 1.0)
const COL_CARRY := Color(1.0, 0.75, 0.2)
const COL_BAD := Color(1.0, 0.32, 0.25)

var _player: Node3D = null
var _camera: Camera3D = null
var _loader: Node = null

# the house the player is in or beside
var _house := ""
var _house_xf := Transform3D.IDENTITY
var _doc: Dictionary = {}
var _doc_key := 0
var _storey := 0
var _items: Array = []
var _boxes: Array = []
var _refresh_t := 0.0

# what the crosshair is on
var _target: Dictionary = {}
var _target_point := Vector3.ZERO   ## house frame
var _target_frame := -1

# the piece in hand
var _item: Dictionary = {}
var _centre := Vector2.ZERO
var _yaw := 0.0
var _si := 0
var _off := Vector2.ZERO            ## the piece's centre off the aim point: (along, across) the view
var _plane_y := 0.0
var _why := ""                      ## why it cannot stand here ("" = it can)
var _lmb := false
var _moved_px := 0.0
var _held_s := 0.0
var _node: PlacedProp = null        ## the prop the piece belongs to
var _ghost: Node3D = null           ## a fixture drawn by itself while its room is hidden
var _rest: HouseFurnishPreview = null

var _outline: MeshInstance3D = null
var _line_mat: StandardMaterial3D = null
var _fill_mat: StandardMaterial3D = null


func setup(player: Node3D, camera: Camera3D, loader: Node) -> void:
	_player = player
	_camera = camera
	_loader = loader


func _exit_tree() -> void:
	cancel()
	if _outline != null and is_instance_valid(_outline):
		_outline.queue_free()


# --- for InteractionFocus, GrabController and the checks ---------------------------

func is_carrying() -> bool:
	return not _item.is_empty()


func has_target() -> bool:
	return not _target.is_empty()


## The piece aimed at or in hand ({} when none): a HouseSpaces item.
func current_item() -> Dictionary:
	return _item if is_carrying() else _target


func carry_pose() -> Dictionary:
	return {"centre": _centre, "yaw": _yaw, "storey": _si, "why": _why}


func house_id() -> String:
	return _house


func house_xf() -> Transform3D:
	return _house_xf


func prompt() -> String:
	if is_carrying():
		if _why != "":
			return _why
		return I18n.f("{what} · R or the wheel turns it · {how} · Esc puts it back", {"what": str(_item["label"]),
			"how": I18n.t("let go to put it down") if _lmb else I18n.t("click to put it down")})
	if has_target():
		return I18n.f("{what} · drag to move · R to turn", {"what": str(_target["label"])})
	return ""


## Looks for a piece under the crosshair. True when there is one.
func update_target() -> bool:
	if is_carrying():
		return true
	_target_frame = Engine.get_process_frames()
	var was := str(_target.get("uid", ""))
	_target = {}
	if _ready_to_aim() and _house != "":
		_target = _pick()
	if str(_target.get("uid", "")) != was:
		_show_outline()
	return has_target()


func clear_target() -> void:
	if not _target.is_empty():
		_target = {}
		_show_outline()


## The prop a Ctrl-aim means: indoors the ray's nearest body is the house all
## round you, so the piece under the crosshair wins over it.
func prefer_piece(prop: Node) -> Node:
	if not (prop is PlacedProp) or _house == "" or (prop as PlacedProp).prop_id != _house:
		return prop
	var it := _pick()
	if it.is_empty():
		return prop
	var n := PlacedPropRuntime.find_by_prop_id(_main(), _prop_of(it))
	return n if n != null else prop


## The prop a piece belongs to: its own, or its room's.
static func _prop_of(it: Dictionary) -> String:
	return str(it["room_prop"]) if str(it["kind"]) == "fixture" else str(it["id"])


## A Ctrl-drag begun on this prop: carry the piece of it under the crosshair.
## False when the prop is not house furniture.
func take_prop(prop: PlacedProp) -> bool:
	if prop == null or not is_instance_valid(prop) or is_carrying():
		return false
	_refresh(true)
	if not _is_furniture(prop):
		return false
	var it := _pick()
	if it.is_empty():
		return false
	_lmb = true
	_begin(it)
	_held_s = CLICK_S   # a drag already: letting go puts it down
	return true


# --- the loop ---------------------------------------------------------------------

func _process(delta: float) -> void:
	if is_carrying():
		if not _ready_to_carry():
			cancel()
			return
		_held_s += delta
		_refresh_t -= delta
		if _refresh_t <= 0.0:
			_refresh_t = REFRESH_S
			_update_storey()
		_carry()
		return
	# Nobody asked this frame (another focus won): the outline goes.
	if has_target() and Engine.get_process_frames() - _target_frame > 2:
		clear_target()
	_refresh_t -= delta
	if _refresh_t <= 0.0:
		_refresh_t = REFRESH_S
		PerfSpan.begin("furniture_mover")
		_refresh(false)
		PerfSpan.end("furniture_mover")


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		cancel()


func _ready_to_aim() -> bool:
	if _player == null or _camera == null or not CursorController.should_capture_look():
		return false
	if ModifierKeys.selecting() or PlacedPropService.is_placement_active():
		return false
	if bool(_player.get("is_riding")) or bool(_player.get("is_fpv_drone_mode")):
		return false
	if get_viewport().get_camera_3d() != _camera:
		return false
	var tm: Node = _player.get("tool_manager") as Node
	return tm == null or not tm.has_method("get_current_tool") or tm.call("get_current_tool") == null


func _ready_to_carry() -> bool:
	if _player == null or _camera == null or not CursorController.should_capture_look():
		return false
	if bool(_player.get("is_riding")) or bool(_player.get("is_fpv_drone_mode")):
		return false
	if _node == null or not is_instance_valid(_node) or _node.is_queued_for_deletion():
		# The props were rebuilt meanwhile (a kit delivered, a map still loading).
		_node = PlacedPropRuntime.find_by_prop_id(_main(), _prop_of(_item))
		if _node == null:
			return false
		_hide_original()
	return true


func _main() -> Node:
	return _loader.get_parent() if _loader != null and is_instance_valid(_loader) else null


# --- input --------------------------------------------------------------------------

## While something is in hand these are ours before anything else sees them.
func _input(event: InputEvent) -> void:
	if is_carrying():
		if event is InputEventMouseMotion:
			_moved_px += (event as InputEventMouseMotion).relative.length()
			return
		if event.is_action_pressed("ui_cancel"):
			cancel()
			get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseButton:
			_carry_button(event as InputEventMouseButton)
			return
	if not (event is InputEventKey) or not (is_carrying() or has_target()):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo or k.physical_keycode != KEY_R or k.ctrl_pressed or k.alt_pressed or k.meta_pressed:
		return
	if InputGuard.blocked(get_viewport()):
		return
	get_viewport().set_input_as_handled()
	var step := -90.0 if k.shift_pressed else 90.0
	if is_carrying():
		_yaw = wrapf(_yaw + step, -180.0, 180.0)
		_carry()
	else:
		turn_target(step)


func _carry_button(mb: InputEventMouseButton) -> void:
	match mb.button_index:
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed:
				_yaw = wrapf(_yaw + (WHEEL_DEG if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -WHEEL_DEG), -180.0, 180.0)
				_carry()
			get_viewport().set_input_as_handled()
		MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				cancel()
			get_viewport().set_input_as_handled()
		MOUSE_BUTTON_LEFT:
			if mb.pressed:
				# picked up by a click: this click puts it down
				put_down()
			elif _lmb:
				_lmb = false
				if _moved_px > CLICK_PX or _held_s >= CLICK_S:
					put_down()
			get_viewport().set_input_as_handled()


## The press that picks a piece up comes last: a wire's plug, a door and a
## Ctrl-click have had their say.
func _unhandled_input(event: InputEvent) -> void:
	if is_carrying() or not has_target() or not _ready_to_aim():
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT \
			and event.is_pressed():
		_lmb = true
		_begin(_target)
		get_viewport().set_input_as_handled()


# --- the house ------------------------------------------------------------------------

## Which house the player is in or beside, its plan and its pieces.
func _refresh(force: bool) -> void:
	var main := _main()
	if main == null or _player == null or not _player.is_inside_tree():
		_forget_house()
		return
	if not force and not CursorController.should_capture_look():
		return
	var at := _player.global_position
	var best := ""
	var best_l := {}
	var best_doc := {}
	var best_key := 0
	var best_xf := Transform3D.IDENTITY
	for rec_v: Variant in _loader.call("placed_prop_records"):
		var rec := rec_v as Dictionary
		var bs: Variant = rec.get("building_spec")
		if not (bs is Dictionary) or bool(rec.get("packed", false)):
			continue
		if Vector2(float(rec.get("x", 0.0)) - at.x, float(rec.get("z", 0.0)) - at.z).length() > HOUSE_RANGE_M:
			continue
		if not HouseSync.has_plan(bs as Dictionary):
			continue
		var plan := (bs as Dictionary)["plan"] as Dictionary
		var key := plan.hash()
		var pid := str(rec["id"])
		var doc := _doc if pid == _house and key == _doc_key \
			else HouseDoc.normalize(plan.duplicate(true))
		var xf := HouseSpaces.house_frame(main, rec)
		var l := HouseXray.locate(doc, xf, at)
		if l.is_empty() or (not best_l.is_empty() and float(l["dist"]) >= float(best_l["dist"])):
			continue
		best = pid
		best_l = l
		best_doc = doc
		best_key = key
		best_xf = xf
	if best == "":
		_forget_house()
		return
	_house = best
	_doc = best_doc
	_doc_key = best_key
	_house_xf = best_xf
	_storey = int(best_l["storey"])
	_items = HouseSpaces.items(main, _house, _doc)
	_boxes = []
	HousePick3D._item_boxes(_boxes, _doc, _items, HouseDoc.count(_doc) - 1)


func _forget_house() -> void:
	_house = ""
	_doc = {}
	_doc_key = 0
	_items = []
	_boxes = []
	clear_target()


func _update_storey() -> void:
	var l := HouseXray.locate(_doc, _house_xf, _player.global_position)
	if not l.is_empty():
		_storey = int(l["storey"])


func _item_at(uid: String) -> Dictionary:
	for it: Dictionary in _items:
		if str(it["uid"]) == uid:
			return it
	return {}


# --- aiming -----------------------------------------------------------------------------

## The centre ray: [origin, direction] in the world.
func _ray() -> Array:
	var c := get_viewport().get_visible_rect().size * 0.5
	return [_camera.project_ray_origin(c), _camera.project_ray_normal(c)]


func _pick() -> Dictionary:
	if _boxes.is_empty():
		return {}
	var r := _ray()
	var o: Vector3 = r[0]
	var d: Vector3 = r[1]
	var inv := _house_xf.affine_inverse()
	var hit := HousePick3D.ray(_boxes, inv * o, inv.basis * d)
	if hit.is_empty():
		return {}
	var head: Vector3 = _player.call("reach_origin") if _player.has_method("reach_origin") else o
	var t := float(hit["t"])
	if head.distance_to(o + d * t) > REACH_M:
		return {}
	# Something nearer than the piece (a wall, a shut door, a person's own walls).
	var q := PhysicsRayQueryParameters3D.create(o, o + d * t)
	q.exclude = _player_rids()
	var block := _player.get_world_3d().direct_space_state.intersect_ray(q)
	if not block.is_empty() and not _is_furniture(block.get("collider") as Node) \
			and o.distance_to(block["position"]) < t - 0.04:
		return {}
	_target_point = hit["point"]
	return _item_at(str(hit["id"]))


func _player_rids() -> Array[RID]:
	var out: Array[RID] = []
	if _player is CollisionObject3D:
		out.append((_player as CollisionObject3D).get_rid())
	return out


# --- carrying ----------------------------------------------------------------------------

func _begin(it: Dictionary) -> void:
	var main := _main()
	if main == null:
		return
	_node = PlacedPropRuntime.find_by_prop_id(main, _prop_of(it))
	if _node == null:
		return
	_item = it.duplicate(true)
	_target = {}
	_centre = it["centre"]
	_yaw = float(it["yaw"])
	_si = int(it["storey"])
	_why = ""
	_moved_px = 0.0
	_held_s = 0.0
	_update_storey()
	_hide_original()
	if str(it["kind"]) == "fixture":
		_lift_fixture()
	var eye := (_house_xf.affine_inverse() * (_ray()[0] as Vector3)).y
	_plane_y = minf(_target_point.y, eye - 0.5)
	var v := _view()
	var d := _centre - (v["p"] as Vector2)
	_off = Vector2(d.dot(v["h"]), d.dot(v["s"]))
	_show_outline()


## What is in hand stops nobody, and a fixture's whole room is drawn another way.
func _hide_original() -> void:
	_node.set_collision_enabled(false)
	var mr := _node.get_node_or_null("ModelRoot") as Node3D
	if mr != null and str(_item["kind"]) == "fixture":
		mr.visible = false


## A fixture is one part of its room's prop: draw it, and the rest of the
## room, by themselves while it is in hand.
func _lift_fixture() -> void:
	var rest: Array = []
	for it: Dictionary in _items:
		if str(it["room_prop"]) == str(_item["room_prop"]) and str(it["uid"]) != str(_item["uid"]):
			rest.append(it)
	var holder := _main()
	_rest = HouseFurnishPreview.new()
	holder.add_child(_rest)
	_rest.global_transform = _house_xf
	_rest.set_items(rest, _doc)
	_ghost = Node3D.new()
	holder.add_child(_ghost)
	var one := _item.duplicate(true)
	one["centre"] = Vector2.ZERO
	one["yaw"] = 0.0
	one["storey"] = 0
	var body := _rest._make(one, _doc)
	if body != null:
		_ghost.add_child(body)
	_place_drawn()


## Where the crosshair points, in the plan: {p, h (the way you look), s (to
## its side), eye}. The point is where the ray meets the height the piece was
## taken hold of, or a wall, whichever comes first.
func _view() -> Dictionary:
	var r := _ray()
	var inv := _house_xf.affine_inverse()
	var o := inv * (r[0] as Vector3)
	var d := inv.basis * (r[1] as Vector3)
	var flat := Vector2(d.x, d.z)
	var l := flat.length()
	var h := flat / l if l > 1e-3 else Vector2(0, -1)
	var out := MAX_OUT_M
	if l <= 1e-3:
		out = 0.0
	else:
		if d.y < -1e-4:
			out = minf(out, (_plane_y - o.y) / d.y * l)
		var q := PhysicsRayQueryParameters3D.create(r[0], (r[0] as Vector3) + (r[1] as Vector3) * (MAX_OUT_M / l if l > 0.2 else 25.0))
		q.exclude = _player_rids()
		var hit := _player.get_world_3d().direct_space_state.intersect_ray(q)
		if not hit.is_empty() and not _is_furniture(hit.get("collider") as Node):
			out = minf(out, (inv * (hit["position"] as Vector3) - o).length() * l)
	var eye := Vector2(o.x, o.z)
	return {"p": eye + h * maxf(out, 0.0), "h": h, "s": Vector2(-h.y, h.x), "eye": eye}


## Another piece under the crosshair does not stop the one in hand: it would
## jump toward the player each time the aim crossed a chair.
func _is_furniture(n: Node) -> bool:
	var i := 0
	while n != null and i < 5:
		if n is PlacedProp:
			return PlacedPropHosts.host_of(PlacedPropService.get_prop_record(_main(), (n as PlacedProp).prop_id)) == _house
		n = n.get_parent()
		i += 1
	return false


func _carry() -> void:
	var v := _view()
	var h: Vector2 = v["h"]
	var size: Vector2 = _item["size"]
	var along := ((v["p"] as Vector2) - (v["eye"] as Vector2)).length() + _off.x
	along = clampf(along, 0.5 + minf(size.x, size.y) * 0.5, MAX_OUT_M)
	var c := (v["eye"] as Vector2) + h * along + (v["s"] as Vector2) * _off.y
	var module := str(_item["kind"]) == "module"
	if module:
		_si = _storey
	var plan := HouseDoc.storey(_doc, _si)
	if bool(_item.get("wall", false)):
		var s := HouseRooms.back_snap(plan, c, size, _yaw, _item["back"], 6.0)
		c = s["centre"]
		_yaw = float(s["yaw_deg"])
	elif not ModifierKeys.alt():
		c = HouseRooms.slide_clear(plan, c, size, _yaw)
	_centre = c
	_why = _refusal()
	_place_drawn()
	_show_outline()


func _refusal() -> String:
	if str(_item["kind"]) == "fixture":
		var room := HouseRooms.room_at(_doc, _si, _centre)
		if room.is_empty() or str(room["key"]) != str(_item["room_key"]):
			return I18n.f("{what} stays in its own room", {"what": str(_item["label"])})
		return ""
	var fp := HouseDoc.storey_footprint(_doc, _si)
	if fp.size() < 3 or not Geometry2D.is_point_in_polygon(_centre, fp):
		return I18n.f("{what} stays inside the house", {"what": str(_item["label"])})
	return ""


## The piece's frame in the world.
func _pose_xf() -> Transform3D:
	var up := 0.0
	if bool(_item.get("wall", false)):
		up = float(HouseModuleCatalog.row(str(_item.get("module", ""))).get("mount_y", 0.0))
	return _house_xf * HouseRooms.local_frame(_doc, _si, _centre, _yaw, up)


func _place_drawn() -> void:
	var xf := _pose_xf()
	if _ghost != null:
		_ghost.global_transform = xf
		return
	if _node == null or not is_instance_valid(_node):
		return
	_node.global_position = xf.origin
	var mr := _node.get_node_or_null("ModelRoot") as Node3D
	if mr != null:
		var sc := mr.scale
		mr.rotation = xf.basis.orthonormalized().get_euler()
		mr.scale = sc


## Puts the piece down where it is. False when it cannot stand there (it goes back).
func put_down() -> bool:
	if not is_carrying():
		return false
	if _why != "":
		_toast(_why)
		cancel()
		return false
	var it := _item.duplicate(true)
	if (it["centre"] as Vector2).distance_to(_centre) < 0.002 and int(it["storey"]) == _si \
			and absf(wrapf(_yaw - float(it["yaw"]), -180.0, 180.0)) < 0.05:
		cancel()
		return true
	var c := _centre
	var yaw := _yaw
	it["storey"] = _si
	_end()
	return _commit(it, c, yaw)


## Puts the piece back where it was picked up.
func cancel() -> void:
	if not is_carrying():
		return
	var main := _main()
	var node := _node
	_end()
	if main == null or node == null or not is_instance_valid(node):
		return
	var rec := PlacedPropService.get_prop_record(main, node.prop_id)
	if not rec.is_empty():
		PlacedPropRuntime.apply_record_to_prop(node, rec, TerrainSurfaceQuery.ground_y_callable(main))


func _end() -> void:
	if _node != null and is_instance_valid(_node):
		var mr := _node.get_node_or_null("ModelRoot") as Node3D
		if mr != null:
			mr.visible = true
	for n: Node in [_ghost, _rest]:
		if n != null and is_instance_valid(n):
			n.queue_free()
	_ghost = null
	_rest = null
	_node = null
	_item = {}
	_why = ""
	_lmb = false
	_show_outline()


## Turns the piece aimed at on the spot.
func turn_target(step_deg: float) -> bool:
	if not has_target() or is_carrying() or bool(_target.get("wall", false)):
		return false
	var it := _target.duplicate(true)
	var yaw := wrapf(float(it["yaw"]) + step_deg, -180.0, 180.0)
	var c := HouseRooms.slide_clear(HouseDoc.storey(_doc, int(it["storey"])), it["centre"], it["size"], yaw)
	return _commit(it, c, yaw)


## The move itself, one undo step.
func _commit(it: Dictionary, centre: Vector2, yaw: float) -> bool:
	var main := _main()
	var fixture := str(it["kind"]) == "fixture"
	var pid := _prop_of(it)
	var before := PlacedPropService.get_prop_record(main, pid).duplicate(true)
	var res := HouseSpaces.move_item(main, _house, _doc, it, centre, yaw)
	if not bool(res.get("ok", false)):
		_toast(str(res.get("error", "")))
		_refresh(true)
		return false
	var after := PlacedPropService.get_prop_record(main, pid)
	if fixture:
		_loader.call("record_prop_patch", pid, {"space_spec": before["space_spec"]},
			{"space_spec": (after["space_spec"] as Dictionary).duplicate(true)}, str(it["label"]))
	else:
		_loader.call("record_prop_move", pid, PropMoveHistory.pose_of(before), PropMoveHistory.pose_of(after), before)
	HouseServices.touch(main, _house)          # its outlet, water and drain follow
	_refresh(true)
	update_target()
	_show_outline()
	return true


func _toast(text: String) -> void:
	var main := _main()
	if text != "" and main != null and main.has_method("show_toast"):
		main.call("show_toast", text)


# --- the outline ------------------------------------------------------------------------------

func _show_outline() -> void:
	var it := current_item()
	if it.is_empty():
		if _outline != null and is_instance_valid(_outline):
			_outline.visible = false
		return
	if _outline == null or not is_instance_valid(_outline):
		_outline = MeshInstance3D.new()
		_outline.name = "FurnitureOutline"
		_outline.mesh = _box_lines()
		_outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_line_mat = StandardMaterial3D.new()
		_line_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_line_mat.disable_fog = true
		_outline.set_surface_override_material(0, _line_mat)
		# a light tint over the piece: thin lines alone are lost on wood
		_fill_mat = StandardMaterial3D.new()
		_fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_fill_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_fill_mat.disable_fog = true
		_outline.set_surface_override_material(1, _fill_mat)
		_main().add_child(_outline)
	var size: Vector2 = it["size"]
	var h := HousePick3D.item_height(it)
	var xf: Transform3D
	if is_carrying():
		xf = _pose_xf()
	else:
		var up := 0.0
		if bool(it.get("wall", false)):
			up = float(HouseModuleCatalog.row(str(it.get("module", ""))).get("mount_y", 0.0))
		xf = _house_xf * HouseRooms.local_frame(_doc, int(it["storey"]), it["centre"], float(it["yaw"]), up)
	# a wall unit's frame is its middle, everything else stands on its foot
	var mid := 0.0 if bool(it.get("wall", false)) else h * 0.5
	_outline.global_transform = xf * Transform3D(Basis.from_scale(Vector3(size.x + 0.04, h + 0.04, size.y + 0.04)),
		Vector3(0.0, mid, 0.0))
	var col := COL_AIM if not is_carrying() else (COL_CARRY if _why == "" else COL_BAD)
	_line_mat.albedo_color = col
	_fill_mat.albedo_color = Color(col, 0.10 if _why == "" else 0.25)
	_outline.visible = true


## A unit cube: its twelve edges, then its faces.
static func _box_lines() -> ArrayMesh:
	var v := PackedVector3Array()
	for a in [-0.5, 0.5]:
		for b in [-0.5, 0.5]:
			v.append_array([Vector3(-0.5, a, b), Vector3(0.5, a, b), Vector3(a, -0.5, b), Vector3(a, 0.5, b),
				Vector3(a, b, -0.5), Vector3(a, b, 0.5)])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arr)
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	return m
