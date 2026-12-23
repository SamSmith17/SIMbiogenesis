extends "res://tools/checks/city_street_look_check.gd"

## What each part of the street shader costs on the GPU (F-058 phase 3b, sandbox):
##   tools\harness.ps1 -World cordes -RunScript res://tools/bench/street_look_cost_bench.gd -Label street_cost -Timeout 600
## The shader is compiled again with one part taken out at a time, and every
## variant is drawn in turn from the same view (1.7 m up, the dearest one).
## NOT a check: it prints milliseconds. Env: SLC_ROUNDS (4), SLC_ONLY (variant names, comma-separated), SLC_DRY (1 = dry only).

func _variants(own_code: String) -> Dictionary:
	# The surface's own include is written out, so a cut can reach inside it.
	var code := own_code
	for line in own_code.split("\n"):
		if line.begins_with("#include") and line.contains("street_look.gdshaderinc"):
			code = own_code.replace(line, FileAccess.get_file_as_string("res://core/city/street_look.gdshaderinc"))
	var out := {"full": code}
	var cut := func(name: String, pairs: Array) -> void:
		var c := code
		for p: Array in pairs:
			if not c.contains(p[0]):
				print("streetcost: %s: text not found: %s" % [name, p[0]])
				return
			c = c.replace(p[0], p[1])
		out[name] = c
	var full_line := "bool st_full = street_plain <= 0.5;"
	var ruin := ["rg_apply( st_col, st_rough, v_world_pos, CAMERA_POSITION_WORLD, st_px );", ""]
	var winter := ["wxl_surface( v_world_pos,", "if ( false ) wxl_surface( v_world_pos,"]
	var fire := ["vec3 st_burnt = fire_ground_mark( st_col, v_world_pos, 0.0, cloud_shadow_receive, st_fire_e, st_fire_a );", "vec3 st_burnt = st_col; st_fire_a = 0.0;"]
	var paint := ["if ( st_part == STL_PART_ROAD && ( v_flags.g", "if ( false && ( v_flags.g"]
	var surf := ["stl_surface( st_part, st_surf, st_lanes,", "st_col = vec3( 0.2 ); st_low = 0.5; st_mid = 0.5; if ( false ) stl_surface( st_part, st_surf, st_lanes,"]
	var snow := ["snm_local(v_world_pos, v_world_normal, wxl_sa, wxl_sd);", ""]
	var cover := ["if ( street_hard_covers > 0.5 &&", "if ( false &&"]
	var wet := ["float st_pool = stl_wet(", "float st_pool = 0.0; if ( false ) st_pool = stl_wet("]
	cut.call("no ruin", [ruin])
	cut.call("no winter", [winter])
	cut.call("no fire", [fire])
	cut.call("no paint", [paint])
	cut.call("no surface", [surf])
	cut.call("no snow band", [snow])
	cut.call("no covers", [cover])
	cut.call("no wet", [wet])
	cut.call("no overlays", [ruin, winter, fire, cover, wet])
	var crack := ["if ( stl_ck > 0.001 ) {", "if ( false ) {"]
	var patch := ["if ( stl_px < 1.6 ) {", "if ( false ) {"]
	var job := ["stl_new = step( 0.68, stl_hash( vec2( floor( stl_job ), 61.0 ) ) );", "stl_new = 0.0;"]
	var fine := ["texture( street_noise_tex, v_world_pos.xz / ST_TILE_FINE )", "vec4( 0.5 )"]
	var far := ["texture( street_noise_tex, v_world_pos.zx / ST_TILE_FAR )", "vec4( 0.5 )"]
	var fill := ["if ( st_full && veg_sky_fill > 0.0005 )", "if ( false )"]
	cut.call("no cracks", [crack])
	cut.call("no patches or jobs", [patch, job])
	cut.call("no fine texture", [fine])
	cut.call("one texture", [fine, far])
	cut.call("no ruin winter fire", [ruin, winter, fire])
	cut.call("no sky fill", [fill])
	cut.call("nothing left", [ruin, winter, fire, cover, wet, paint, surf])
	cut.call("plain compiled alone", [[full_line, "const bool st_full = false;"]])
	return out


func run(main: Node, _harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	_loader = main.get_node_or_null("TerrainLoader")
	var rt: CityRuntime = _loader.call("city")
	_st = rt.streets()
	rt.set_streets(true)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 200000 and not (_st.is_ready() and _st.is_settled()):
		await _tree.process_frame
	if not _st.is_ready():
		return {"ok": false, "failures": ["streets not ready"]}
	var spots := _spots()
	var spot: Array = spots.get("painted", spots.get("bare", []))
	main.set("time_scale", 0.0)
	main.set("day_time", 12.0)
	for cl in _tree.root.find_children("*", "CanvasLayer", true, false):
		(cl as CanvasLayer).visible = false
	_cam = Camera3D.new()
	_cam.fov = SHOT_FOV
	_cam.far = 20000.0
	main.add_child(_cam)
	main.call("push_camera_claim", "street_cost", {"camera_id": _cam.get_instance_id()})
	_view(spot[0], spot[1], 1.7)
	await _wait(3.0)
	var vp := main.get_viewport()
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	var mat := CityStreets.warm_material()
	var own := mat.shader
	var vars := _variants(own.code)
	var shaders := {}
	var only := OS.get_environment("SLC_ONLY")
	for k: String in vars:
		if not only.is_empty() and k != "full" and not only.split(",").has(k):
			continue
		var sh := Shader.new()
		sh.code = vars[k]
		shaders[k] = sh
		if RenderingServer.get_shader_parameter_list(sh.get_rid()).is_empty():
			print("streetcost: %s did not compile" % k)
	var rounds := maxi(int(OS.get_environment("SLC_ROUNDS")), 4)
	var dry := {"wet": 0.0, "pool": 0.0, "snow": 0.0, "depth": 0.0, "plain": false}
	for state: String in (["dry"] if OS.get_environment("SLC_DRY") == "1" else ["dry", "wet"]):
		var res := {}
		var keys: Array = shaders.keys() + ["plain switched"]
		if state == "wet":
			keys = keys if not only.is_empty() else ["full", "no wet", "no surface", "plain switched"]
		for i in rounds:
			for k: String in keys:
				var o := dry.duplicate()
				if state == "wet":
					o["wet"] = 1.0
					o["pool"] = 0.7
				o["plain"] = k == "plain switched"
				mat.shader = shaders["full" if k == "plain switched" else k]
				_st.set_look_override(o)
				if not res.has(k):
					res[k] = []
				(res[k] as Array).append(await _sample(vp))
			keys.reverse()
		var base := _med(res["full"])
		for k: String in res:
			print("streetcost %s | %-22s %6.2f ms  (%+.2f against full)" % [state, k, _med(res[k]), _med(res[k]) - base])
	mat.shader = own
	_st.set_look_override({})
	main.call("pop_camera_claim", "street_cost")
	_cam.queue_free()
	return {"ok": true}
