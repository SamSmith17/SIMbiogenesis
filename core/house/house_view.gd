class_name HouseView
extends Node

## The Sims views of a built house (F-043 Phase 4): walls up, cutaway, walls
## down, x-ray, and which storey is looked into.
##
##   var v := HouseView.set_mode(house_root, HouseCut.CUT, storey)
##   v.set_view(dir)            # the way the camera looks, in the house's plan frame
##   v.update_from_camera(cam)  # the same from a Camera3D; true when the cut changed
##   HouseView.clear(house_root)
##
## `house_root` is the node the builder made (it holds "Interior" and the shell
## meshes "Mesh", "Mesh_S1", ...). Walls up on the top storey is the house as
## built: `set_mode` then removes this node and every material is the shared one
## again. Any other view lives as a child node "HouseView" that owns the house's
## own material copies; nothing is touched per frame. The cut set changes only
## when the view crosses one of 8 sectors (HouseCut), or the mode or storey
## changes. With `follow_camera` on, a 0.2 s timer reads the viewport's camera
## (the world); the designer calls `update_from_camera` itself.
##
## In a cut view the real shell (and with it the roof) is hidden and each
## storey's "skin" mesh stands in for the outside of the outer walls, so the
## shell wall and its inside liner are cut by the same rule (same per-wall data,
## same shader). The street's merged mesh and its material are never touched.

const NODE_NAME := "HouseView"
const FOLLOW_S := 0.2
const SHELL_GHOST := 0.8          ## GeometryInstance3D.transparency of the shell in x-ray

var _root: Node3D = null
var _mode := HouseCut.UP
var _storey := 0
var _top := 0
var _view := Vector2(0, -1)
var _mats: Dictionary = {}        ## "<si>|<kind>" -> ShaderMaterial (this house's own)
var _shell_was: Dictionary = {}   ## shell MeshInstance3D -> [visible, transparency]
var _timer: Timer = null
var follow_camera := false:
	set(v):
		follow_camera = v
		_sync_timer()


static func find_root(house: Node) -> Node3D:
	if house == null:
		return null
	if house.get_node_or_null("Interior") != null:
		return house as Node3D
	var mr := house.get_node_or_null("ModelRoot")
	if mr != null:
		for c: Node in [mr] + mr.get_children():
			if c.get_node_or_null("Interior") != null:
				return c as Node3D
	for c: Node in house.get_children():
		if c.get_node_or_null("Interior") != null:
			return c as Node3D
	return null


static func of(house: Node) -> HouseView:
	var root := find_root(house)
	return root.get_node_or_null(NODE_NAME) as HouseView if root != null else null


## The top storey index of a built house (-1 when it has no interior).
static func top_storey(house: Node) -> int:
	var root := find_root(house)
	if root == null:
		return -1
	var top := -1
	for c: Node in root.get_node("Interior").get_children():
		if c is MeshInstance3D and c.has_meta("storey"):
			top = maxi(top, int(c.get_meta("storey")))
	return top


## Puts a house in a view. `storey` -1 = the top one. Returns the view node, or
## null when the house is back as built (or has no interior).
static func set_mode(house: Node, mode: int, storey: int = -1, view: Vector2 = Vector2.ZERO) -> HouseView:
	var root := find_root(house)
	if root == null:
		return null
	var top := top_storey(root)
	var shown := top if storey < 0 else clampi(storey, 0, maxi(top, 0))
	var v := root.get_node_or_null(NODE_NAME) as HouseView
	if mode == HouseCut.UP and shown >= top:
		if v != null:
			v._restore()
			root.remove_child(v)
			v.queue_free()
		return null
	if v == null:
		v = HouseView.new()
		v.name = NODE_NAME
		v._root = root
		root.add_child(v)
	v._mode = mode
	v._storey = shown
	v._top = top
	if view != Vector2.ZERO:
		v._view = HouseCut.snap_view(view)
	v._apply()
	v._sync_timer()
	return v


static func clear(house: Node) -> void:
	set_mode(house, HouseCut.UP, -1)


func mode() -> int:
	return _mode


func storey() -> int:
	return _storey


func top() -> int:
	return _top


func view() -> Vector2:
	return _view


## How many of this house's own materials are alive (0 once cleared).
func material_count() -> int:
	return _mats.size()


## The way the camera looks, in the house's plan frame. Returns true when the
## cut set changed (the view crossed a sector).
func set_view(dir: Vector2) -> bool:
	var s := HouseCut.snap_view(dir)
	if s.is_equal_approx(_view):
		return false
	_view = s
	for key: String in _mats:
		(_mats[key] as ShaderMaterial).set_shader_parameter("cut_view", _view)
	return true


func update_from_camera(cam: Camera3D) -> bool:
	if cam == null or _root == null or not _root.is_inside_tree():
		return false
	var fwd := -cam.global_transform.basis.z
	if absf(fwd.y) > 0.98:
		fwd = cam.global_transform.basis.y      # looking straight down: the screen's up
	return set_view(HouseCut.view_in_house(_root.global_transform, fwd))


func _sync_timer() -> void:
	var want := follow_camera and _mode == HouseCut.CUT and is_inside_tree()
	if want and _timer == null:
		_timer = Timer.new()
		_timer.wait_time = FOLLOW_S
		_timer.timeout.connect(func() -> void:
			var vp := get_viewport()
			if vp != null:
				update_from_camera(vp.get_camera_3d()))
		add_child(_timer)
		_timer.start()
	elif not want and _timer != null:
		_timer.queue_free()
		_timer = null


func _ready() -> void:
	set_process(false)
	_sync_timer()


func _exit_tree() -> void:
	# The house is going away (a rebuild frees the whole node): nothing to put back.
	pass


# --- applying ---------------------------------------------------------------------

func _mat(si: int, kind: String) -> ShaderMaterial:
	var key := "%d|%s" % [si, kind]
	if not _mats.has(key):
		var base: ShaderMaterial
		if kind == "ghost":
			base = ShaderMaterial.new()
			base.shader = load(HouseInteriorBuilder.SHADER_GHOST) as Shader
			base.set_shader_parameter("xray_radius", 1.0e6)
		else:
			base = HouseInteriorBuilder.shared_material("glass" if kind == "glass" else "opaque").duplicate() as ShaderMaterial
		if kind == "skin":
			var inner := _root.get_node_or_null("Interior")
			var col: Color = inner.get_meta("skin_color", Color(0.86, 0.83, 0.77)) if inner != null else Color(0.86, 0.83, 0.77)
			base.set_shader_parameter("tint", Vector3(col.r, col.g, col.b))
			base.set_shader_parameter("baseboard_m", 0.0)
		_mats[key] = base
	return _mats[key]


func _shells() -> Array:
	var out: Array = []
	for c: Node in _root.get_children():
		if c is MeshInstance3D and str(c.name).begins_with("Mesh"):
			out.append(c)
	return out


func _apply() -> void:
	if _root == null:
		return
	var inner := _root.get_node_or_null("Interior")
	if inner == null:
		return
	var shell_on := HouseCut.shell_shown(_mode, _storey, _top)
	for sh: MeshInstance3D in _shells():
		if not _shell_was.has(sh):
			_shell_was[sh] = [sh.visible, sh.transparency]
		sh.visible = shell_on and bool(_shell_was[sh][0])
		sh.transparency = SHELL_GHOST if _mode == HouseCut.XRAY else float(_shell_was[sh][1])
	for c: Node in inner.get_children():
		if not c.has_meta("storey"):
			continue
		var si := int(c.get_meta("storey"))
		var sm := HouseCut.storey_mode(_mode, si, _storey, _top)
		if c is Light3D:
			(c as Light3D).visible = sm >= 0
			continue
		if c.has_meta("wall_item"):
			var cut := false
			if sm >= 0 and c.has_meta("cut_kind"):
				cut = HouseCut.wall_cut(int(c.get_meta("cut_kind")), c.get_meta("cut_n") as Vector2, _view, sm)
			(c as Node3D).visible = sm >= 0 and not cut
			continue
		var mi := c as MeshInstance3D
		if mi == null:
			continue
		if mi.has_meta("house_skin"):
			mi.visible = sm >= 0 and not shell_on
			var skm := _mat(si, "skin")
			skm.set_shader_parameter("cut_mode", maxi(sm, 0))
			skm.set_shader_parameter("cut_view", _view)
			mi.set_surface_override_material(0, skm)
			continue
		mi.visible = sm >= 0
		var names: Array = mi.get_meta("surfaces", [])
		for s in names.size():
			var nm := str(names[s])
			var mat: ShaderMaterial
			if _mode == HouseCut.XRAY and nm in ["walls", "floors"]:
				mat = _mat(si, "ghost")
			elif sm <= HouseCut.SH_NONE:
				mat = HouseInteriorBuilder.shared_material("glass" if nm == "glass" else "opaque")
			else:
				mat = _mat(si, "glass" if nm == "glass" else "opaque")
				mat.set_shader_parameter("cut_mode", sm)
				mat.set_shader_parameter("cut_view", _view)
			mi.set_surface_override_material(s, mat)


func _restore() -> void:
	if _root == null:
		return
	for sh: Variant in _shell_was:
		if is_instance_valid(sh):
			(sh as MeshInstance3D).visible = bool(_shell_was[sh][0])
			(sh as MeshInstance3D).transparency = float(_shell_was[sh][1])
	_shell_was.clear()
	var inner := _root.get_node_or_null("Interior")
	if inner != null:
		for c: Node in inner.get_children():
			if not c.has_meta("storey"):
				continue
			if c is Light3D:
				(c as Light3D).visible = true
				continue
			if c.has_meta("wall_item"):
				(c as Node3D).visible = true
				continue
			var mi := c as MeshInstance3D
			if mi == null:
				continue
			if mi.has_meta("house_skin"):
				mi.visible = false
				mi.set_surface_override_material(0, HouseInteriorBuilder.shared_material("opaque"))
				continue
			mi.visible = true
			var names: Array = mi.get_meta("surfaces", [])
			for s in names.size():
				mi.set_surface_override_material(s,
					HouseInteriorBuilder.shared_material("glass" if str(names[s]) == "glass" else "opaque"))
	_mats.clear()
