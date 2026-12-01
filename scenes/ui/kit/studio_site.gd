class_name StudioSite
extends Node

## Shows a designer SubViewport inside the running world instead of the grey
## studio. The subject stays authored at the origin; this node moves that
## studio root onto the ground a few metres in front of the player, drops the
## studio sky / lights / floor, and lets the real sun and terrain show through.
## Meshes are drawn on a layer the player's cameras do not see, so the design
## does not also appear in the first-person view.
##
## Designer code keeps aiming cameras with those origin numbers
## (`look_at_from_position(local_eye, local_target)`). The cameras are lifted
## off the studio root first, so moving the root does not drag them, and
## `_apply_view` then slides whatever pose was just written by the same offset
## as the root. The look direction is unchanged: an aim from the local eye
## toward the local target still points at the subject once the eye moves with it.
##
## The choice is one preference for every designer (`ui_prefs.cfg` [studio]
## on_site, default on). "On site" in the corner of the view turns it off
## again — the plain studio is lighter.

const PREFS_PATH := "user://ui_prefs.cfg"
const PREF_SECTION := "studio"
const PREF_KEY := "on_site"
## High visual layer. Player cameras drop this bit while a site preview is up.
const LAYER := 1 << 19
const SITE_FAR := 4000.0
## Below this, a viewport is a thumbnail or an ortho inset, not the studio.
const MIN_SIZE := Vector2i(400, 240)

static var _live: Array = []

var _viewport: SubViewport
var _studio: Node3D
var _on_site := false
var _private_world: World3D
var _owned_world := true
var _envs: Array[WorldEnvironment] = []
var _hidden: Array[Node3D] = []
var _sharers: Array[SubViewport] = []
var _far_saved: Dictionary = {}
var _button: Button
var _layer: CanvasLayer
## Camera3D -> Vector3. The last pose after the site offset was added.
var _cam_corrected: Dictionary = {}
## Camera3D -> Node. Parent to put a studio camera back on when the preview closes.
var _cam_home: Dictionary = {}


static func wanted() -> bool:
	var cf := ConfigFile.new()
	if cf.load(PREFS_PATH) != OK:
		return true
	return bool(cf.get_value(PREF_SECTION, PREF_KEY, true))


static func set_wanted(on: bool) -> void:
	var cf := ConfigFile.new()
	cf.load(PREFS_PATH)
	cf.set_value(PREF_SECTION, PREF_KEY, on)
	cf.save(PREFS_PATH)
	for s in _live.duplicate():
		if is_instance_valid(s):
			s.set_on_site(on)


## Every real studio under `root` (a designer shell or modal). Insets that
## only share a studio's World3D are left alone; the studio pulls them along.
static func adopt_tree(root: Node) -> void:
	if root == null:
		return
	if not root.is_inside_tree():
		root.tree_entered.connect(func() -> void: adopt_tree(root), CONNECT_ONE_SHOT)
		return
	var found: Array[SubViewport] = []
	_collect(root, found)
	for vp in found:
		attach(vp)


static func attach(viewport: SubViewport) -> Node:
	if viewport == null:
		return null
	if viewport.has_meta(&"studio_site"):
		var existing: Node = viewport.get_meta(&"studio_site")
		if is_instance_valid(existing):
			existing._try_enable()
			return existing
	if not _is_studio(viewport):
		return null
	var host := viewport.get_parent()
	if host == null:
		return null
	var site: Node = (load("res://scenes/ui/kit/studio_site.gd") as GDScript).new()
	site.name = "StudioSite"
	site._viewport = viewport
	site._studio = _studio_of(viewport)
	viewport.set_meta(&"studio_site", site)
	host.add_child(site)
	_live.append(site)
	site._build_button()
	if viewport.is_inside_tree():
		site._try_enable()
	else:
		viewport.tree_entered.connect(site._try_enable, CONNECT_ONE_SHOT)
	viewport.tree_exiting.connect(site._on_viewport_exit)
	return site


func set_on_site(on: bool) -> void:
	var next := on and _has_world()
	if next == _on_site:
		_sync_button()
		return
	if next:
		_enter()
	else:
		_leave()
	_sync_button()


func _try_enable() -> void:
	if not is_inside_tree() or _viewport == null:
		return
	set_on_site(wanted())


func _exit_tree() -> void:
	_live.erase(self)
	if _on_site:
		_leave()


func _on_viewport_exit() -> void:
	if _on_site:
		_leave()


# --- Enter / leave ------------------------------------------------------------

func _enter() -> void:
	# A studio whose viewport has no live world (a designer closed and opened
	# again within a frame) cannot move onto the site this time: the engine
	# errors on a viewport with no scenario. It stays in the studio.
	var w := _viewport.find_world_3d() if _viewport != null and _viewport.is_inside_tree() else null
	if w == null or not w.scenario.is_valid():
		return
	# Lift cameras off the studio while it is still at the origin, so the
	# move onto the site carries the subject and not the cameras. Designer
	# aim calls keep writing origin-space numbers; _apply_view adds the site.
	_detach_studio_cameras()
	_stash_backdrop()
	_hide_rig()
	_hook(_studio)
	_private_world = _viewport.world_3d
	_owned_world = _viewport.own_world_3d
	_sharers = _find_sharers()
	var root := _studio
	_viewport.remove_child(root)
	_viewport.own_world_3d = false
	_viewport.world_3d = _game_world()
	_viewport.add_child(root)
	_place(root)
	var game := _game_world()
	for vp in _sharers:
		vp.world_3d = game
	_extend_far()
	_mask_world_cameras(true)
	_on_site = true
	_apply_view()


func _leave() -> void:
	if not _on_site and _private_world == null:
		return
	_unshift_cameras()
	_restore_camera_masks()
	_mask_world_cameras(false)
	_restore_far()
	if _studio.get_parent() == _viewport:
		_viewport.remove_child(_studio)
	_studio.transform = Transform3D.IDENTITY
	if _private_world != null:
		_viewport.world_3d = _private_world
	_viewport.own_world_3d = _owned_world
	if _studio.get_parent() != _viewport:
		_viewport.add_child(_studio)
	_restore_camera_homes()
	# own_world_3d can hand the viewport a copy of the saved world. Sharers
	# must follow the world the studio actually came back to.
	var restored := _viewport.world_3d
	for vp in _sharers:
		if is_instance_valid(vp) and restored != null:
			vp.world_3d = restored
	_sharers.clear()
	_restore_rig()
	_restore_backdrop()
	_restore_collision(_studio)
	_restore_layers(_studio)
	_on_site = false
	_private_world = null


func _place(studio: Node3D) -> void:
	var main := _main()
	var xz := TerrainSurfaceQuery.placement_xz(main, true)
	var y := TerrainSurfaceQuery.ground_height_at(main, xz.x, xz.y)
	var player := main.get_node_or_null("Player") as Node3D
	# A miss (no terrain, nothing to raycast) comes back as 0. The player is
	# already standing on the ground, so use their feet.
	if player != null and absf(y) < 0.05 and player.global_position.y > 1.0:
		y = player.global_position.y
	studio.rotation = Vector3.ZERO
	studio.global_position = Vector3(xz.x, y, xz.y)


func _game_world() -> World3D:
	var main := _main()
	if main == null or not _world_ready(main):
		return null
	return main.get_world_3d()


func _has_world() -> bool:
	var main := _main()
	return main != null and main.get_node_or_null("Player") != null and _world_ready(main)


func _world_ready(main: Node) -> bool:
	# get_world_3d is null until the viewport has entered its world. Calling
	# it earlier only prints an engine error, so the tree check comes first.
	if not main.is_inside_tree():
		return false
	return main.get_world_3d() != null


func _main() -> Node:
	var n: Node = self
	while n != null:
		if n.get_node_or_null("Player") != null:
			return n
		n = n.get_parent()
	return null


func _find_sharers() -> Array[SubViewport]:
	var out: Array[SubViewport] = []
	if _private_world == null:
		return out
	var root := _modal_root()
	var found: Array[SubViewport] = []
	_collect_all(root, found)
	for vp in found:
		if vp != _viewport and vp.world_3d == _private_world:
			out.append(vp)
	return out


func _modal_root() -> Node:
	var n: Node = _viewport
	while n.get_parent() != null and not (n.get_parent() is CanvasLayer) \
			and n.get_parent() != get_tree().root:
		n = n.get_parent()
	return n


# --- Backdrop, rig, layers, cameras ------------------------------------------

func _stash_backdrop() -> void:
	_envs.clear()
	var stack: Array[Node] = [_studio]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is WorldEnvironment:
			_envs.append(n as WorldEnvironment)
		for c in n.get_children():
			stack.append(c)
	for env in _envs:
		var parent := env.get_parent()
		if parent != null:
			env.set_meta(&"_site_parent", parent)
			parent.remove_child(env)


func _restore_backdrop() -> void:
	for env in _envs:
		if not is_instance_valid(env):
			continue
		if env.get_parent() != null:
			continue
		var parent := env.get_meta(&"_site_parent", null) as Node
		if parent != null and is_instance_valid(parent):
			parent.add_child(env)
		env.remove_meta(&"_site_parent")
	_envs.clear()


func _hide_rig() -> void:
	_hidden.clear()
	for c in _studio.get_children():
		if not (c is Node3D) or not (c as Node3D).visible:
			continue
		var hide := c is Light3D
		if c is MeshInstance3D:
			var mi := c as MeshInstance3D
			hide = hide or mi.mesh is PlaneMesh or c.name == "Ground" or c.name == "Floor"
		if hide:
			(c as Node3D).visible = false
			_hidden.append(c as Node3D)


func _restore_rig() -> void:
	for n in _hidden:
		if is_instance_valid(n):
			n.visible = true
	_hidden.clear()


func _hook(n: Node) -> void:
	if n.has_meta(&"_site_hook"):
		_paint_one(n)
		return
	n.set_meta(&"_site_hook", true)
	if not n.child_entered_tree.is_connected(_on_tree_child):
		n.child_entered_tree.connect(_on_tree_child)
	_paint_one(n)
	_mute_collision(n)
	for c in n.get_children():
		_hook(c)


func _on_tree_child(child: Node) -> void:
	if not _on_site:
		return
	# A camera parented under the studio is already carried onto the site.
	# Lift it back to origin-space so the same aim offset used for the
	# others still applies, then paint whatever mesh arrived with it.
	_detach_carried_cameras(child)
	_hook(child)
	_apply_view()


func _paint_one(n: Node) -> void:
	if not (n is GeometryInstance3D):
		return
	var gi := n as GeometryInstance3D
	if not gi.has_meta(&"_site_layers"):
		gi.set_meta(&"_site_layers", gi.layers)
	gi.layers = LAYER


func _mute_collision(n: Node) -> void:
	# The subject sits a few metres in front of the player. A collision
	# shape in the preview would stop them walking, and they cannot see it
	# (their camera drops this preview's layer).
	if not (n is CollisionObject3D):
		return
	var body := n as CollisionObject3D
	if body.has_meta(&"_site_col_layer"):
		return
	body.set_meta(&"_site_col_layer", body.collision_layer)
	body.set_meta(&"_site_col_mask", body.collision_mask)
	body.collision_layer = 0
	body.collision_mask = 0


func _restore_collision(n: Node) -> void:
	if n is CollisionObject3D and (n as CollisionObject3D).has_meta(&"_site_col_layer"):
		var body := n as CollisionObject3D
		body.collision_layer = int(body.get_meta(&"_site_col_layer"))
		body.collision_mask = int(body.get_meta(&"_site_col_mask"))
		body.remove_meta(&"_site_col_layer")
		body.remove_meta(&"_site_col_mask")
	for c in n.get_children():
		_restore_collision(c)


func _detach_carried_cameras(n: Node) -> void:
	if _studio == null or not _studio.is_inside_tree():
		return
	var cams: Array[Camera3D] = []
	_collect_cameras(n, cams)
	var origin := _studio.global_position
	for cam in cams:
		var parent := cam.get_parent()
		if parent == null or parent == _viewport or _cam_home.has(cam):
			continue
		if parent != _studio and not _studio.is_ancestor_of(cam):
			continue
		var xf := cam.global_transform
		_cam_home[cam] = parent
		cam.reparent(_viewport, true)
		cam.global_transform = Transform3D(xf.basis, xf.origin - origin)
	if not (n is GeometryInstance3D):
		return
	var gi := n as GeometryInstance3D
	if not gi.has_meta(&"_site_layers"):
		gi.set_meta(&"_site_layers", gi.layers)
	gi.layers = LAYER


func _restore_layers(n: Node) -> void:
	if n is GeometryInstance3D and (n as GeometryInstance3D).has_meta(&"_site_layers"):
		(n as GeometryInstance3D).layers = int((n as GeometryInstance3D).get_meta(&"_site_layers"))
		(n as GeometryInstance3D).remove_meta(&"_site_layers")
	if n.has_meta(&"_site_hook"):
		n.remove_meta(&"_site_hook")
	for c in n.get_children():
		_restore_layers(c)


func _detach_studio_cameras() -> void:
	_cam_home.clear()
	var cams: Array[Camera3D] = []
	_collect_cameras(_studio, cams)
	for cam in cams:
		var parent := cam.get_parent()
		if parent == null or parent == _viewport:
			continue
		var xf := cam.global_transform
		_cam_home[cam] = parent
		cam.reparent(_viewport, true)
		cam.global_transform = xf


func _apply_view() -> void:
	if _studio == null or not _studio.is_inside_tree():
		return
	var origin := _studio.global_position
	for cam in _preview_cameras():
		if not cam.is_inside_tree():
			continue
		var at := cam.global_position
		if _cam_corrected.has(cam):
			var prev := _cam_corrected[cam] as Vector3
			if at.distance_squared_to(prev) < 1e-8:
				continue
		if not cam.has_meta(&"_site_own_mask"):
			cam.set_meta(&"_site_own_mask", cam.cull_mask)
			cam.cull_mask = cam.cull_mask | LAYER
		var shifted := at + origin
		_cam_corrected[cam] = shifted
		cam.global_position = shifted


func _unshift_cameras() -> void:
	if _studio == null or not _studio.is_inside_tree():
		_cam_corrected.clear()
		return
	var origin := _studio.global_position
	for key in _cam_corrected.keys():
		var cam := key as Camera3D
		if cam == null or not is_instance_valid(cam) or not cam.is_inside_tree():
			continue
		var corrected := _cam_corrected[key] as Vector3
		if cam.global_position.distance_squared_to(corrected) < 1e-6:
			cam.global_position = cam.global_position - origin
	_cam_corrected.clear()


func _restore_camera_masks() -> void:
	for cam in _preview_cameras():
		if cam.has_meta(&"_site_own_mask"):
			cam.cull_mask = int(cam.get_meta(&"_site_own_mask"))
			cam.remove_meta(&"_site_own_mask")


func _restore_camera_homes() -> void:
	for key in _cam_home.keys():
		var cam := key as Camera3D
		var parent := _cam_home[key] as Node
		if cam == null or parent == null or not is_instance_valid(cam) or not is_instance_valid(parent):
			continue
		if cam.get_parent() != parent:
			cam.reparent(parent, true)
	_cam_home.clear()


func _preview_cameras() -> Array[Camera3D]:
	var cams: Array[Camera3D] = []
	if _viewport != null and is_instance_valid(_viewport):
		_collect_cameras(_viewport, cams)
	for vp in _sharers:
		if is_instance_valid(vp):
			_collect_cameras(vp, cams)
	return cams


func _extend_far() -> void:
	_far_saved.clear()
	var cams := _preview_cameras()
	for cam in cams:
		_far_saved[cam] = cam.far
		cam.far = maxf(cam.far, SITE_FAR)


func _restore_far() -> void:
	for cam in _far_saved.keys():
		if is_instance_valid(cam):
			(cam as Camera3D).far = float(_far_saved[cam])
	_far_saved.clear()


func _mask_world_cameras(on: bool) -> void:
	var main := _main()
	if main == null:
		return
	# Only cameras in the game viewport. Designer cameras live in a
	# SubViewport and must keep the preview layer.
	var game_vp := main.get_viewport()
	var cams: Array[Camera3D] = []
	_collect_cameras(main, cams)
	for cam in cams:
		if cam.get_viewport() != game_vp:
			continue
		if on:
			var n := int(cam.get_meta(&"_site_mask_n", 0))
			if n == 0:
				cam.set_meta(&"_site_mask", cam.cull_mask)
				cam.cull_mask = cam.cull_mask & ~LAYER
			cam.set_meta(&"_site_mask_n", n + 1)
		else:
			var n2 := int(cam.get_meta(&"_site_mask_n", 0)) - 1
			if n2 <= 0:
				if cam.has_meta(&"_site_mask"):
					cam.cull_mask = int(cam.get_meta(&"_site_mask"))
					cam.remove_meta(&"_site_mask")
				if cam.has_meta(&"_site_mask_n"):
					cam.remove_meta(&"_site_mask_n")
			else:
				cam.set_meta(&"_site_mask_n", n2)


# --- The corner toggle --------------------------------------------------------

func _build_button() -> void:
	var host := _viewport.get_parent() as Control
	if host == null:
		return
	_layer = CanvasLayer.new()
	_layer.name = "StudioSiteToggle"
	_layer.layer = _ui_layer() + 2
	host.add_child(_layer)
	_button = Button.new()
	_button.name = "OnSiteToggle"
	_button.text = "On site"
	_button.toggle_mode = true
	_button.focus_mode = Control.FOCUS_NONE
	_button.custom_minimum_size = Vector2(96, 30)
	_button.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	UITheme.style_button(_button)
	_button.toggled.connect(_on_toggled)
	_layer.add_child(_button)
	# The layer does not inherit a hidden designer's visibility, so a studio
	# that was built and never opened would park this button off the left edge.
	_layer.visible = false
	set_process(true)
	_sync_button()


func _ui_layer() -> int:
	var n: Node = self
	while n != null:
		if n is CanvasLayer:
			return (n as CanvasLayer).layer
		n = n.get_parent()
	return UITheme.LAYER_MODAL


func _process(_dt: float) -> void:
	if _on_site:
		_apply_view()
	if _button == null or _viewport == null:
		return
	var host := _viewport.get_parent() as Control
	if host == null or not host.is_visible_in_tree():
		_layer.visible = false
		return
	_layer.visible = true
	var r := host.get_global_rect()
	_button.position = Vector2(r.end.x - _button.size.x - 8.0, r.position.y + 8.0)


func _on_toggled(on: bool) -> void:
	set_wanted(on)


func _sync_button() -> void:
	if _button == null:
		return
	var world := _has_world()
	_button.disabled = not world
	_button.set_pressed_no_signal(_on_site)
	_button.tooltip_text = ("Show this design on the ground where you are standing, in the real world. "
			+ "Turn off for the plain grey studio — lighter, and nothing of the site behind it.") \
			if world else "Open a world to preview the design on site. This view is the plain studio."


# --- Search -------------------------------------------------------------------

static func _is_studio(viewport: SubViewport) -> bool:
	if viewport.has_meta(&"studio_no_site"):
		return false
	if viewport.size.x < MIN_SIZE.x or viewport.size.y < MIN_SIZE.y:
		return false
	if _camera_of(viewport) == null or _studio_of(viewport) == null:
		return false
	return _has_env(_studio_of(viewport))


static func _studio_of(viewport: SubViewport) -> Node3D:
	for c in viewport.get_children():
		if c is Node3D:
			return c as Node3D
	return null


static func _camera_of(viewport: SubViewport) -> Camera3D:
	var found: Array[Camera3D] = []
	_collect_cameras(viewport, found)
	return found[0] if not found.is_empty() else null


static func _has_env(n: Node) -> bool:
	if n is WorldEnvironment:
		return true
	for c in n.get_children():
		if _has_env(c):
			return true
	return false


static func _collect(n: Node, into: Array[SubViewport]) -> void:
	if n is SubViewport and _is_studio(n as SubViewport):
		into.append(n as SubViewport)
		return
	for c in n.get_children():
		_collect(c, into)


static func _collect_all(n: Node, into: Array[SubViewport]) -> void:
	if n is SubViewport:
		into.append(n as SubViewport)
	for c in n.get_children():
		_collect_all(c, into)


static func _collect_cameras(n: Node, into: Array[Camera3D]) -> void:
	if n is Camera3D:
		into.append(n as Camera3D)
	for c in n.get_children():
		_collect_cameras(c, into)
