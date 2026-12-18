extends RefCounted

## A sun and shade study on the buildings nearest the marker, with its maps
## written as pictures (RunScript):
##   tools\harness.ps1 -World <world> -RunScript res://tools/diag/solar_access_probe.gd -Label solar_access_probe
## SAP_AT="x,z"  SAP_SIZE  SAP_CELL  SAP_ACC  SAP_PERIOD

const OUT := "user://screenshots/solar_access_probe"


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var ld := TerrainSurfaceQuery.find_terrain_loader(main)
	var site := SiteCentre.xz(main)
	var at := site
	var env := func(k: String, d: String) -> String:
		return OS.get_environment(k) if OS.has_environment(k) else d
	var best := INF
	for b in ld.call("get_osm_buildings") if ld.has_method("get_osm_buildings") else []:
		var poly: PackedVector2Array = b.get("points", PackedVector2Array())
		if poly.is_empty():
			continue
		if poly[0].distance_to(site) < best:
			best = poly[0].distance_to(site)
			at = poly[0]
	var s: String = env.call("SAP_AT", "")
	if s != "":
		at = Vector2(float(s.get_slice(",", 0)), float(s.get_slice(",", 1)))
	for b in PlacedPropService._layer_for_main(main).props:
		print("probe: prop %s %.1f,%.1f" % [str(b["model_id"]).left(40), b["x"], b["z"]])
	print("probe: marker %s, studying round %s (%.0f m off)" % [site, at, at.distance_to(site)])
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var ov := SolarAccessOverlay.new()
	main.add_child(ov)
	var st := SolarAccessStudy.new()
	main.add_child(st)
	var got := {"r": null, "err": ""}
	st.finished.connect(func(r: SolarAccessResult) -> void: got["r"] = r)
	st.failed.connect(func(w: String) -> void: got["err"] = w)
	var o := {"size_m": float(env.call("SAP_SIZE", "120")), "cell_m": float(env.call("SAP_CELL", "0.5")),
		"accuracy": int(env.call("SAP_ACC", "1")), "period": env.call("SAP_PERIOD", "year")}
	print("probe: start '%s'" % st.start(main, o, ov, at))
	var t := Time.get_ticks_msec()
	var last := -1
	var worst := 0.0
	var f := Time.get_ticks_usec()
	while st.is_running() and Time.get_ticks_msec() - t < 300000:
		await tree.process_frame
		worst = maxf(worst, (Time.get_ticks_usec() - f) / 1000.0)
		f = Time.get_ticks_usec()
		if st.state != last:
			print("probe: state %d at %d ms (worst frame %.0f ms)" % [st.state, Time.get_ticks_msec() - t, worst])
			last = st.state
			worst = 0.0
	print("probe: %s, %d pictures, %.1f s %s" % [st.casters.counts, st.pictures, st.took_s, got["err"]])
	var r: SolarAccessResult = got["r"]
	if r == null:
		return {"ok": false, "passed": 0, "failed": 1}
	print("probe: ", r.stats)
	for l in SolarAccessResult.LAYERS:
		r.image(l, "heat").save_png("%s/%s.png" % [OUT, l])
	var lo := INF
	var hi := -INF
	for i in r.n * r.n:
		lo = minf(lo, r.data[i * 4 + 3])
		hi = maxf(hi, r.data[i * 4 + 3])
	var h := Image.create_empty(r.n, r.n, false, Image.FORMAT_RGB8)
	for i in r.n * r.n:
		var v := (r.data[i * 4 + 3] - lo) / maxf(hi - lo, 0.01)
		h.set_pixel(i % r.n, i / r.n, Color(v, v, v))
	h.save_png("%s/height.png" % OUT)
	for w in ["ground", "top"]:
		for p in r.best_places(4.0, 2.0, w, 4):
			print("probe: best %s %s" % [w, p])
	# From above, with the colours and without.
	var cam := Camera3D.new()
	main.add_child(cam)
	cam.far = 20000.0
	cam.look_at_from_position(r.centre + Vector3(float(o["size_m"]) * 0.45, float(o["size_m"]) * 0.5, float(o["size_m"]) * 0.55), r.centre, Vector3.UP)
	main.set("day_time", 12.5)
	main.call("push_camera_claim", "solar_access_probe", {"camera_id": cam.get_instance_id()}, false)
	for layer in tree.root.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	for k in 2:
		ov.visible = k == 0
		for i in 30:
			await tree.process_frame
		tree.root.get_texture().get_image().save_png("%s/view_%d.png" % [OUT, k])
	main.call("pop_camera_claim", "solar_access_probe")
	return {"ok": true, "passed": 1, "failed": 0}
