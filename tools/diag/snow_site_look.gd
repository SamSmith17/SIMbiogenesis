extends RefCounted

## How snow looks on a world's land, near and far (sandbox, windowed; not a check):
##   tools\harness.ps1 -World <world> -RunScript res://tools/diag/snow_site_look.gd -Label snow_site -Timeout 900
## The same views on every date, under a clear dry sky, so two runs can be laid side by side:
##   SNL_TAG     name of the set (default "now")
##   SNL_DATES   "2024-4-10,2024-7-15" by default (deep snow, midsummer)
##   SNL_VIEWS   only these: eye, up30, up200, up1000, peak, peak2, gully
## Shots: user://screenshots/snow_site/<tag>_<date>_<view>.png. Prints the snow depth of each
## date, and how much of the aerial photo is near white by 200 m of altitude (winter snow
## baked into the picture shows there, on land that should be bare in summer).

const DIR := "user://screenshots/snow_site"


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _h(loader: Node, x: float, z: float) -> float:
	return float(loader.call("ground_height_at", x, z))


## The highest ground on a coarse grid, and the highest at least 8 km from it.
func _peaks(loader: Node, half: float, eye: Vector3) -> Array:
	var pts: Array = []
	var n := 60
	for j in n:
		for i in n:
			var x := lerpf(-half, half, (i + 0.5) / n) * 0.92
			var z := lerpf(-half, half, (j + 0.5) / n) * 0.92
			if Vector2(x - eye.x, z - eye.z).length() > 25000.0:
				continue
			pts.append(Vector3(x, _h(loader, x, z), z))
	pts.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.y > b.y)
	if pts.is_empty():
		return []
	var out: Array = [pts[0]]
	for p: Vector3 in pts:
		if Vector2(p.x - out[0].x, p.z - out[0].z).length() > 8000.0:
			out.append(p)
			break
	return out


func _photo_white(loader: Node, half: float) -> void:
	var tex: Texture2D = loader.get("_drape")
	if tex == null:
		print("snow-site photo: none")
		return
	var img := tex.get_image()
	if img.is_compressed():
		img.decompress()
	var center := float(loader.get("_built_center_elev"))
	var n := 400
	var tot := {}
	var white := {}
	for j in n:
		for i in n:
			var u := (i + 0.5) / n
			var v := (j + 0.5) / n
			var asl := _h(loader, lerpf(-half, half, u), lerpf(-half, half, v)) + center
			if asl < 2.0:
				continue
			var b := int(asl / 200.0)
			var c := img.get_pixel(int(u * img.get_width()), int(v * img.get_height()))
			var mx := maxf(c.r, maxf(c.g, c.b))
			var mn := minf(c.r, minf(c.g, c.b))
			tot[b] = int(tot.get(b, 0)) + 1
			if c.get_luminance() > 0.75 and (mx - mn) / maxf(mx, 0.001) < 0.12:
				white[b] = int(white.get(b, 0)) + 1
	var bands := tot.keys()
	bands.sort()
	for b in bands:
		print("snow-site photo %d-%d m: %.1f %% near white of %d samples" % [
			int(b) * 200, (int(b) + 1) * 200, 100.0 * float(white.get(b, 0)) / float(tot[b]), int(tot[b])])


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader := main.find_child("TerrainLoader", true, false)
	if loader == null:
		return {"ok": false, "error": "no TerrainLoader"}
	var tag := OS.get_environment("SNL_TAG")
	if tag.is_empty():
		tag = "now"
	var dates := OS.get_environment("SNL_DATES")
	if dates.is_empty():
		dates = "2024-4-10,2024-7-15"
	var only := OS.get_environment("SNL_VIEWS")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var half := float(loader.get("_built_extent")) * 0.5
	var src: Camera3D = main.get_viewport().get_camera_3d()
	var eye := src.global_position
	var gy := _h(loader, eye.x, eye.z)
	var tops := _peaks(loader, half, eye)
	_photo_white(loader, half)
	if tops.size() < 2:
		return {"ok": false, "error": "no high ground found"}
	print("snow-site peaks: %s (centre elevation %.0f m)" % [str(tops), float(loader.get("_built_center_elev"))])
	var cam := Camera3D.new()
	cam.fov = src.fov
	cam.far = maxf(src.far, 60000.0)
	cam.near = src.near
	main.add_child(cam)
	main.call("push_camera_claim", "snow_site_look", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var sky := main.find_child("CloudSky", true, false)
	if sky != null:
		sky.call("force_clear")
	main.set("horizon_inputs_override", {"rh": 0.3, "rain_mmh": 0.0})
	var t0: Vector3 = tops[0]
	var t1: Vector3 = tops[1]
	var to0 := Vector3(t0.x - eye.x, 0.0, t0.z - eye.z).normalized()
	var to1 := Vector3(t1.x - eye.x, 0.0, t1.z - eye.z).normalized()
	var at := func(p: Vector3, up: float) -> Vector3: return Vector3(p.x, maxf(_h(loader, p.x, p.z), gy) + up, p.z)
	var views := {
		"eye": [Vector3(eye.x, gy + 1.7, eye.z), t0],
		"up30": [Vector3(eye.x, gy + 30.0, eye.z), t0],
		"up200": [Vector3(eye.x, gy + 200.0, eye.z), Vector3(t0.x, t0.y * 0.5, t0.z)],
		"up1000": [Vector3(eye.x, gy + 1000.0, eye.z), Vector3(t0.x, 0.0, t0.z)],
		"peak": [at.call(t0 - to0 * 5000.0, 350.0), t0],
		"peak2": [at.call(t1 - to1 * 5000.0, 350.0), t1],
		"gully": [at.call(t0 - to0 * 1800.0, 150.0), t0],
	}
	# A claim, not the player's own speed: that one can be written back by the world.
	main.call("push_clock_claim", "snow_site_look", {"time_scale": 0.0}, true)
	var res := {"ok": true, "depths": {}}
	for ds in dates.split(","):
		var p := ds.split("-")
		if p.size() != 3:
			continue
		main.set("year", int(p[0]))
		main.set("month", int(p[1]))
		main.set("day", int(p[2]))
		main.set("day_time", 13.0)
		await _secs(tree, 6.0)
		var d := float(main.call("get_snow_depth_m"))
		res["depths"][ds] = d
		var sun: Vector3 = main.get("clock").call("get_sun_direction")
		print("snow-site %s: depth %.3f m, amount %.2f, clock %d-%d-%d %.2f h, sun %.1f deg up" % [
			ds, d, float(main.call("get_snow_amount")), int(main.get("year")), int(main.get("month")),
			int(main.get("day")), float(main.get("day_time")), rad_to_deg(asin(clampf(sun.normalized().y, -1.0, 1.0)))])
		for vn: String in views:
			if not only.is_empty() and not (vn in only.split(",")):
				continue
			var a: Vector3 = views[vn][0]
			var b: Vector3 = views[vn][1]
			cam.global_transform = Transform3D(Basis.looking_at(b - a, Vector3.UP), a)
			await _secs(tree, 1.6)
			var img := main.get_viewport().get_texture().get_image()
			if img != null:
				img.save_png("%s/%s_%s_%s.png" % [DIR, tag, ds, vn])
	for n in hidden:
		(n as CanvasLayer).visible = true
	if sky != null:
		sky.call("clear_forced")
	main.set("horizon_inputs_override", {})
	main.call("pop_clock_claim", "snow_site_look")
	main.call("pop_camera_claim", "snow_site_look")
	cam.queue_free()
	return res
