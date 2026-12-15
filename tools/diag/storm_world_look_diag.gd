extends RefCounted

## The world's OWN thunderstorms, as its weather makes them (NOT a check; sandbox, read-only):
##   tools\harness.ps1 -World <world> -RunScript res://tools/diag/storm_world_look_diag.gd -Label storm_world -Timeout 900
## Walks the afternoons of the last days (the live weather window, which carries CAPE and thunder codes),
## and wherever the cloud deck holds convective cells shoots the nearest ones and a wide view, from a camera
## lifted over the trees. Prints the deck in words and each cell's place, size and stage.
## Shots under screenshots\storm_world\. Env: SWL_DAYS (how many days back, default 4), SWL_HOURS ("13,15,16,17"),
## SWL_LIFT (m over the player, default 250), SWL_DETAIL (cloud detail, default 2).

const CLAIM := "storm_world_look"


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var out := "user://screenshots/storm_world"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out))
	var drv: Node = main.get_node_or_null("CloudSky")
	if drv == null:
		return {"ok": false, "failures": ["no CloudSky driver"]}
	var days := int(_env("SWL_DAYS", "4"))
	var hours: Array = Array(_env("SWL_HOURS", "13,15,16,17").split(",", false))
	var lift := float(_env("SWL_LIFT", "250"))
	var vp := main.get_viewport()
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.call("set_cloud_detail", int(_env("SWL_DETAIL", "2")))
	vp.use_taa = false
	var hidden: Array = []
	for n in tree.root.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	await _frames(tree, 30)
	var pc := vp.get_camera_3d()
	var eye := (pc.global_position if pc != null else Vector3(0.0, 2.0, 0.0)) + Vector3(0.0, lift, 0.0)
	var cam := Camera3D.new()
	cam.far = pc.far if pc != null else 4000.0
	cam.fov = 70.0
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	# The live weather window has to be here: it is what knows about thunder.
	var ws := tree.root.get_node_or_null("WeatherService")
	for i in 120:
		if ws != null and bool(ws.call("has_forecast")):
			break
		await tree.create_timer(0.5).timeout
	print("storm-world: forecast window %s" % ("loaded" if ws != null and bool(ws.call("has_forecast")) else "NOT loaded"))
	var now := Time.get_datetime_dict_from_system()
	var base_unix := Time.get_unix_time_from_datetime_dict({"year": now["year"], "month": now["month"], "day": now["day"], "hour": 12, "minute": 0, "second": 0})
	var shots := 0
	for back in range(days, 0, -1):
		var d := Time.get_datetime_dict_from_unix_time(base_unix - back * 86400)
		for hs in hours:
			var h := float(hs)
			main.set("year", int(d["year"]))
			main.set("month", int(d["month"]))
			main.set("day", int(d["day"]))
			main.set("day_time", h)
			await _frames(tree, 4)
			drv.call("push_now")
			# The sky sidecar and the memo may need a moment; ask again.
			await tree.create_timer(1.5).timeout
			drv.call("push_now")
			await _frames(tree, 20)
			var st: Dictionary = drv.call("state")
			var deck: Dictionary = st.get("deck", {})
			var cells: Array = deck.get("cells", [])
			var tag := "%02d%02d_%02dh" % [int(d["month"]), int(d["day"]), int(h)]
			print("storm-world: %s %d cells | %s" % [tag, cells.size(), str(drv.call("describe"))])
			if cells.is_empty():
				continue
			var only := _env("SWL_ONLY", "")
			if only != "" and only != tag:
				continue
			var near: Array = []
			for c in cells:
				var v := Vector2(float(c["x_m"]) - eye.x, float(c["z_m"]) - eye.z)
				near.append([v.length(), c])
				print("storm-world:   cell %s at %.1f km, top %.1f km, radius %.1f km, anvil %.1f km, growth %.2f decay %.2f" % [
					"Cb" if int(c.get("genus", 0)) == CloudDeck.Genus.CB else "TCu", v.length() / 1000.0, float(c.get("top_m", 0.0)) / 1000.0,
					float(c.get("radius_m", 0.0)) / 1000.0, float(c.get("anvil_radius_m", 0.0)) / 1000.0, float(c.get("growth", 0.0)), float(c.get("decay", 0.0))])
			near.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
			for k in mini(2, near.size()):
				var c: Dictionary = near[k][1]
				var dist := maxf(float(near[k][0]), 500.0)
				var top := maxf(float(c.get("top_m", 6000.0)), float(c.get("anvil_base_m", 0.0)) + 2500.0)
				var flat := Vector3(float(c["x_m"]) - eye.x, 0.0, float(c["z_m"]) - eye.z).normalized()
				var pitch := clampf(atan2(top * 0.5, dist), deg_to_rad(4.0), deg_to_rad(60.0))
				cam.fov = clampf(rad_to_deg(atan2(top, dist)) * 1.7, 55.0, 100.0)
				cam.global_position = eye
				cam.look_at(eye + flat * cos(pitch) + Vector3.UP * sin(pitch), Vector3.UP)
				await _frames(tree, 8)
				vp.get_texture().get_image().save_png("%s/%s_cell%d.png" % [out, tag, k])
				shots += 1
			# And the whole sky that way, wide.
			var c0: Dictionary = near[0][1]
			var f0 := Vector3(float(c0["x_m"]) - eye.x, 0.0, float(c0["z_m"]) - eye.z).normalized()
			cam.fov = 100.0
			cam.global_position = eye
			cam.look_at(eye + f0 * cos(deg_to_rad(22.0)) + Vector3.UP * sin(deg_to_rad(22.0)), Vector3.UP)
			await _frames(tree, 8)
			vp.get_texture().get_image().save_png("%s/%s_wide.png" % [out, tag])
			shots += 1
			# Taken apart (SWL_ONLY set): the same view with parts of the deck left out.
			if only != "":
				var full: Dictionary = (drv.call("target_deck") as Dictionary).duplicate(true)
				for vn in ["a_cells_only", "b_no_anvil", "c_nearest_only", "d_no_cells"]:
					var dd := full.duplicate(true)
					if (dd.get("cells", []) as Array).is_empty():
						dd["cells"] = cells.duplicate(true)
					if vn == "a_cells_only":
						dd["layers"] = []
					elif vn == "b_no_anvil":
						for c in dd["cells"]:
							c["anvil_radius_m"] = 0.0
					elif vn == "c_nearest_only":
						dd["cells"] = [(near[0][1] as Dictionary).duplicate(true)]
					else:
						dd["cells"] = []
					dd["source"] = "forced"
					drv.call("force_deck", dd)
					drv.call("push_now")
					await _frames(tree, 12)
					vp.get_texture().get_image().save_png("%s/%s_wide_%s.png" % [out, tag, vn])
				drv.call("clear_forced")
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()
	for n in hidden:
		(n as CanvasLayer).visible = true
	RenderStylePrefs.set_style(style0)
	print("storm-world: %d shots under %s" % [shots, ProjectSettings.globalize_path(out)])
	return {"ok": true, "failures": []}


func _env(key: String, fallback: String) -> String:
	var v := OS.get_environment(key)
	return v if v != "" else fallback


func _frames(tree: SceneTree, n: int) -> void:
	for i in n:
		await tree.process_frame
