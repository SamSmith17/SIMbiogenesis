extends SceneTree

## The designer "On site" switch: a studio SubViewport moves onto the ground
## in front of the player, then back to its private grey world.
##
## Run: Godot.exe.exe --headless --path . --script scenes/ui/kit/studio_site_selftest.gd
## Carries EXPECTED_CHECKS.

const EXPECTED_CHECKS := 23
const Site := preload("res://scenes/ui/kit/studio_site.gd")

var _checks := 0
var _fails := 0


func _initialize() -> void:
	# The root viewport has no world until the first frame, so a Main added
	# here cannot share one yet.
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _run() -> void:
	_test_roundtrip()
	_test_without_a_world()
	_check(_checks + 1 == EXPECTED_CHECKS, "check count %d == EXPECTED_CHECKS %d" % [_checks + 1, EXPECTED_CHECKS])
	print("studio_site_selftest: %d checks, %d failed — %s" % [_checks, _fails, "PASS" if _fails == 0 else "FAIL"])
	quit(0 if _fails == 0 else 1)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("  FAIL: %s" % what)


func _test_roundtrip() -> void:
	var main := Node3D.new()
	main.name = "Main"
	root.add_child(main)
	var player := Node3D.new()
	player.name = "Player"
	player.position = Vector3(100, 0, 200)
	main.add_child(player)
	var game_cam := Camera3D.new()
	game_cam.current = true
	game_cam.cull_mask = 0xFFFFF
	player.add_child(game_cam)
	var built := _studio(main)
	var vp: SubViewport = built.vp
	var studio: Node3D = built.studio
	var cube: MeshInstance3D = built.cube
	var ground: MeshInstance3D = built.ground
	var light: DirectionalLight3D = built.light
	var env: WorldEnvironment = built.env
	var view_cam: Camera3D = built.cam
	var inset: SubViewport = built.inset
	var inset_cam: Camera3D = built.inset_cam
	# Share the studio world the way the linkage ortho insets do.
	inset.own_world_3d = false
	inset.world_3d = vp.world_3d
	var site: Node = Site.attach(vp)
	# The saved preference may be off. The switch itself is what this checks.
	site.set_on_site(true)
	var anchor := Vector3(100, 0, 196)
	_check(cube.global_position.distance_to(anchor) < 0.05, "the subject stands on the ground in front of the player, got %s" % str(cube.global_position))
	_check(cube.get_world_3d() == main.get_world_3d(), "the subject is in the game world")
	view_cam.look_at_from_position(Vector3(0, 2, 8), Vector3.ZERO)
	site._apply_view()
	var eye := anchor + Vector3(0, 2, 8)
	var aim := (anchor - eye).normalized()
	var forward := (-view_cam.global_basis.z).normalized()
	_check(view_cam.global_position.distance_to(eye) < 0.05 and aim.distance_to(forward) < 0.02, "the studio camera aims with local numbers and lands on the site, got %s facing %s" % [str(view_cam.global_position), str(forward)])
	_check(not ground.visible and not light.visible and env.get_parent() == null, "the grey floor, studio sun and studio sky are out of the game world")
	_check((game_cam.cull_mask & Site.LAYER) == 0, "the player camera does not draw the preview layer")
	_check(cube.layers == Site.LAYER, "the subject is on the preview layer")
	_check(built.body.collision_layer == 0 and built.body.collision_mask == 0, "the preview does not collide with the player")
	var late := MeshInstance3D.new()
	late.mesh = BoxMesh.new()
	built.holder.add_child(late)
	_check(late.layers == Site.LAYER, "a mesh built while the preview is open stays off the player camera")
	var extra := Camera3D.new()
	extra.position = Vector3(0, 3, 6)
	built.holder.add_child(extra)
	_check(extra.global_position.distance_to(anchor + Vector3(0, 3, 6)) < 0.05, "a camera added under the subject lands on the site, got %s" % str(extra.global_position))
	_check(inset_cam.position.distance_to(anchor + Vector3(0, 12, 0)) < 0.05, "a viewport sharing the studio world follows the subject, got %s" % str(inset_cam.position))
	_check((view_cam.cull_mask & Site.LAYER) != 0, "the studio camera still sees the preview layer")
	site.set_on_site(false)
	_check(studio.global_position.length() < 0.05, "back in the studio, the subject is at the origin, got %s" % str(studio.global_position))
	_check(ground.visible and light.visible and env.get_parent() == studio, "the grey studio comes back")
	_check(cube.get_world_3d() != main.get_world_3d(), "the subject has left the game world")
	_check(game_cam.cull_mask == 0xFFFFF, "the player camera mask is restored")
	_check(cube.layers == 1 and late.layers == 1, "subject layers are restored")
	_check(built.body.collision_layer == 1 and built.body.collision_mask == 1, "collision comes back with the grey studio")
	_check(extra.get_parent() == built.holder and extra.position.distance_to(Vector3(0, 3, 6)) < 0.05, "a camera added on site is back on the subject")
	_check(inset.world_3d == vp.world_3d, "the shared inset looks at the studio world again")
	main.free()


func _test_without_a_world() -> void:
	var host := Node.new()
	root.add_child(host)
	var built := _studio(host)
	var site: Node = Site.attach(built.vp)
	site.set_on_site(true)
	_check(built.cube.global_position.length() < 0.05, "with no player there is no site to stand on")
	var btn := site.get_node_or_null("StudioSiteToggle/OnSiteToggle") as Button
	# The toggle lives on a canvas layer under the viewport container.
	if btn == null:
		btn = host.find_child("OnSiteToggle", true, false) as Button
	_check(btn != null and btn.disabled and not btn.button_pressed, "the toggle explains that this is the plain studio")
	var box := btn.get_parent().get_parent() as Control
	box.visible = false
	site._process(0.0)
	_check(not (btn.get_parent() as CanvasLayer).visible, "a hidden studio does not leave its On site button on screen")
	host.free()


func _studio(parent: Node) -> Dictionary:
	var host := SubViewportContainer.new()
	parent.add_child(host)
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.size = Vector2i(800, 600)
	host.add_child(vp)
	# Headless does not allocate a world for own_world_3d until something
	# renders. Designers already have one (a running view, or an explicit
	# World3D like the linkage lab).
	if vp.world_3d == null:
		vp.world_3d = World3D.new()
	var studio := Node3D.new()
	studio.name = "Studio"
	vp.add_child(studio)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.6, 0.63, 0.67)
	env.environment = e
	studio.add_child(env)
	var light := DirectionalLight3D.new()
	studio.add_child(light)
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	var plane := PlaneMesh.new()
	plane.size = Vector2(20, 20)
	ground.mesh = plane
	studio.add_child(ground)
	var holder := Node3D.new()
	holder.name = "Holder"
	studio.add_child(holder)
	var cube := MeshInstance3D.new()
	var box := BoxMesh.new()
	cube.mesh = box
	holder.add_child(cube)
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 1
	studio.add_child(body)
	var cam := Camera3D.new()
	studio.add_child(cam)
	cam.look_at_from_position(Vector3(0, 2, 8), Vector3.ZERO)
	var inset_host := SubViewportContainer.new()
	parent.add_child(inset_host)
	var inset := SubViewport.new()
	inset.size = Vector2i(200, 150)
	inset_host.add_child(inset)
	var inset_cam := Camera3D.new()
	inset_cam.position = Vector3(0, 12, 0)
	inset.add_child(inset_cam)
	return {"vp": vp, "studio": studio, "cube": cube, "ground": ground, "light": light,
		"env": env, "cam": cam, "holder": holder, "body": body, "inset": inset, "inset_cam": inset_cam}
