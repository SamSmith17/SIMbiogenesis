extends RefCounted

## How much each kind of surface darkens under a cloud shadow (F-042 slice 6a; NOT a check).
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/diag/cloud_shadow_reader_probe.gd -Label shadow_probe -Timeout 900
## It forces a closed deck with the sun overhead for the map (so the whole window is in full
## shadow), counts what is drawn by shader, and shoots three views with the map on and off:
## the player's own view, straight down from 120 m (trees as full meshes) and from 300 m (trees as
## impostors). PNGs under user://screenshots/cloud_shadow_probe/. Compare each on / off pair.


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _shot(main: Node, name: String) -> void:
	var img := main.get_viewport().get_texture().get_image()
	if img != null:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://screenshots/cloud_shadow_probe"))
		img.save_png("user://screenshots/cloud_shadow_probe/%s.png" % name)


func _shader_of(mat: Material) -> String:
	if mat is ShaderMaterial and (mat as ShaderMaterial).shader != null:
		return (mat as ShaderMaterial).shader.resource_path.get_file()
	if mat != null:
		return mat.get_class()
	return ""


func _census(node: Node, out: Dictionary) -> void:
	if node is GeometryInstance3D and (node as GeometryInstance3D).is_visible_in_tree():
		var gi := node as GeometryInstance3D
		var names: Array = []
		var inst := 1
		if gi.material_override != null:
			names.append(_shader_of(gi.material_override))
		var mesh: Mesh = null
		if gi is MultiMeshInstance3D and (gi as MultiMeshInstance3D).multimesh != null:
			mesh = (gi as MultiMeshInstance3D).multimesh.mesh
			inst = (gi as MultiMeshInstance3D).multimesh.instance_count
		elif gi is MeshInstance3D:
			mesh = (gi as MeshInstance3D).mesh
		if names.is_empty() and mesh != null:
			for s in mesh.get_surface_count():
				var m: Material = null
				if gi is MeshInstance3D:
					m = (gi as MeshInstance3D).get_active_material(s)
				else:
					m = mesh.surface_get_material(s)
				names.append(_shader_of(m))
		for nm in names:
			if str(nm).is_empty():
				continue
			var e: Array = out.get(nm, [0, 0])
			e[0] += 1
			e[1] += inst
			out[nm] = e
	for c in node.get_children():
		_census(c, out)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var csm := main.get_node_or_null("CloudShadowMap")
	var drv: Node = main.get_node_or_null("CloudSky")
	if csm == null or drv == null:
		print("shadow-probe: no CloudShadowMap / CloudSky")
		return {"ok": false}
	# The player's visual style flattens light and shade: measure under the realistic one.
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.set("cloud_shadows_enabled", true)
	main.call("set_cloud_detail", 1)
	main.set("day_time", 13.0)
	await _secs(tree, 1.0)
	csm.call("set_sun_override", Vector3.UP)
	drv.call("force_deck", CloudDeck.preset("ns_rain"))
	await _secs(tree, 0.6)
	csm.call("redraw_now")
	await _secs(tree, 1.0)
	print("shadow-probe: state %s" % str(csm.call("state")))
	var census := {}
	_census(main, census)
	var keys := census.keys()
	keys.sort()
	for k in keys:
		print("shadow-probe: drawn by %s: %d nodes, %d instances" % [k, int(census[k][0]), int(census[k][1])])
	var ui := main.get_node_or_null("UILayer") as CanvasLayer
	if ui != null:
		ui.visible = false
	var player := main.get_node_or_null("Player") as Node3D
	var p := player.global_position if player != null else Vector3.ZERO
	var cam := Camera3D.new()
	cam.far = 6000.0
	cam.fov = 75.0
	main.add_child(cam)
	var views := [["player", 0.0], ["down120", 120.0], ["down300", 300.0]]
	for v in views:
		var nm := str(v[0])
		var h := float(v[1])
		if h > 0.0:
			cam.global_transform = Transform3D(Basis.looking_at(Vector3.DOWN, Vector3.FORWARD), p + Vector3(0.0, h, 0.0))
			main.call("push_camera_claim", "shadow_probe", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
		csm.call("set_suspended", false)
		await _secs(tree, 2.0)
		_shot(main, nm + "_on")
		csm.call("set_suspended", true)
		await _secs(tree, 2.0)
		_shot(main, nm + "_off")
		csm.call("set_suspended", false)
		if h > 0.0:
			main.call("pop_camera_claim", "shadow_probe")
	cam.queue_free()
	if ui != null:
		ui.visible = true
	csm.call("set_sun_override", Vector3.ZERO)
	drv.call("clear_forced")
	RenderStylePrefs.set_style(style0)
	print("shadow-probe: done")
	return {"ok": true}
