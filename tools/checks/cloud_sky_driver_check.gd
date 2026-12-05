extends RefCounted

## The cloud deck's driver (F-042 slice 3a) on a REAL world (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/cloud_sky_driver_check.gd -Label cloud_driver -Timeout 900
## Plumbing only: the sky does not draw the deck yet, so this checks the
## uniforms on the sky material, not pixels. It restores the clock, the clock's
## speed, the clear-sky override, the cirrus scale and the forced deck it found.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("cloud-driver %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _mat(main: Node) -> ShaderMaterial:
	return main.call("_sky_material") as ShaderMaterial


func _layers_a(main: Node) -> PackedVector4Array:
	var v: Variant = _mat(main).get_shader_parameter("cloud_layers_a")
	return v as PackedVector4Array if v is PackedVector4Array else PackedVector4Array()


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var drv: Node = main.get_node_or_null("CloudSky")
	_ok(drv != null and drv is CloudSkyDriver, "the driver exists under Main as CloudSky")
	if drv == null or _mat(main) == null:
		return {"ok": false}
	var ts0 := float(main.get("time_scale"))
	var h0 := float(main.call("get_absolute_hours"))
	var clear0 := bool(main.get("clear_sky_override"))
	var cirrus0 := float(main.get("cirrus_user_scale"))
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.set("cirrus_user_scale", 1.0)
	drv.call("clear_forced")
	await _secs(tree, 3.0)

	# 1. As loaded: a deck was resolved and the sky material carries it.
	var st: Dictionary = drv.call("state")
	_ok(not st.is_empty() and str(st.get("source", "")) != "", "state() has a source after a few seconds: %s" % str(st.get("source", "")))
	var deck: Dictionary = st.get("deck", {})
	var want: Dictionary = CloudDeck.to_uniforms(deck, float(st.get("ground_y", 0.0)))
	_ok(_layers_a(main) == want["cloud_layers_a"], "the material's cloud_layers_a equals to_uniforms of the deck")
	_ok(_mat(main).get_shader_parameter("cloud_cells_a") == want["cloud_cells_a"]
		and int(_mat(main).get_shader_parameter("cloud_cell_count")) == int(want["cloud_cell_count"]),
		"the cells and their count are on the material")
	print("cloud-driver: %s | %s | memo %d, pushes %d, %d us" % [str(st.get("source")), str(drv.call("describe")),
		int(st.get("memo_size", 0)), int(st.get("pushes", 0)), int(st.get("last_us", 0))])

	# 2. The total cover is the sky's own.
	var solar: Node = main.get_node_or_null("UILayer/SolarUI")
	if solar != null and solar.has_method("get_sky_cover"):
		var sc := float(solar.call("get_sky_cover"))
		var tc := float(deck.get("total_cover", 0.0))
		_ok(absf(tc - sc) <= 0.05, "deck total cover %.3f is within 0.05 of SolarUI's sky cover %.3f" % [tc, sc])
	else:
		_ok(false, "SolarUI.get_sky_cover exists")

	# 3. A forced storm.
	drv.call("force_deck", CloudDeck.preset("cb_anvil"))
	await _frames(tree, 3)
	var fa := _layers_a(main)
	_ok(fa.size() == 3 and int(fa[0].x) == CloudDeck.Genus.CB, "force_deck(cb_anvil): genus CB on the material")
	_ok(int(_mat(main).get_shader_parameter("cloud_cell_count")) > 0, "force_deck(cb_anvil): cells on the material")
	_ok(str(drv.call("describe")).to_lower().contains("cumulonimbus"), "describe names cumulonimbus: %s" % str(drv.call("describe")))
	_ok(bool((drv.call("state") as Dictionary).get("forced", false)) and str((drv.call("state") as Dictionary).get("source", "")) == "forced",
		"state() says forced")
	drv.call("clear_forced")
	await _secs(tree, 0.6)
	st = drv.call("state")
	deck = st.get("deck", {})
	_ok(not bool(st.get("forced", true)) and str(st.get("source", "")) != "forced", "clear_forced returns to the weather's deck (%s)" % str(st.get("source")))
	_ok(_layers_a(main) == CloudDeck.to_uniforms(deck, float(st.get("ground_y", 0.0)))["cloud_layers_a"],
		"the material is the weather deck again")

	# 4. Clear sky.
	main.set("clear_sky_override", true)
	await _secs(tree, 0.6)
	var zero := true
	for v in _layers_a(main):
		zero = zero and v.w == 0.0
	_ok(zero and int(_mat(main).get_shader_parameter("cloud_cell_count")) == 0, "clear_sky_override zeroes every layer's cover and the cells")
	main.set("clear_sky_override", false)
	await _secs(tree, 0.6)
	st = drv.call("state")
	_ok(_layers_a(main) == CloudDeck.to_uniforms(st.get("deck", {}), float(st.get("ground_y", 0.0)))["cloud_layers_a"]
		and str(st.get("source", "")) != "clear_sky", "clearing the override puts the deck back")

	# 5. A jump of six hours is followed within a few frames (two, unless the
	# frame pacer has the frame: it forces a job after 6 waits).
	var before_h := float((drv.call("state") as Dictionary).get("abs_hour", 0.0))
	main.call("set_absolute_hours", before_h + 6.0)
	var frames := 0
	while frames < 10:
		await tree.process_frame
		frames += 1
		if absf(float((drv.call("state") as Dictionary).get("abs_hour", 0.0)) - (before_h + 6.0)) < 0.05:
			break
	_ok(frames <= 7 and absf(float((drv.call("state") as Dictionary).get("abs_hour", 0.0)) - (before_h + 6.0)) < 0.05,
		"a +6 h clock jump reached the driver in %d frame(s)" % frames)
	main.call("set_absolute_hours", before_h)
	await _secs(tree, 0.6)

	# 6. A held clock re-sends nothing.
	await _secs(tree, 0.6)
	var p0 := int((drv.call("state") as Dictionary).get("pushes", -1))
	await _secs(tree, 3.0)
	var p1 := int((drv.call("state") as Dictionary).get("pushes", -2))
	_ok(p0 == p1, "clock held for 3 s: pushes stayed at %d (now %d)" % [p0, p1])

	# 7. The drift moves with the clock and holds without it.
	var mat := _mat(main)
	var d_held0: Variant = mat.get_shader_parameter("cloud_layer_drift_m")
	await _secs(tree, 1.0)
	var d_held1: Variant = mat.get_shader_parameter("cloud_layer_drift_m")
	_ok(d_held0 == d_held1, "clock held: cloud_layer_drift_m does not move")
	main.set("time_scale", 60.0)
	await _secs(tree, 1.5)
	var d_run: Variant = mat.get_shader_parameter("cloud_layer_drift_m")
	main.set("time_scale", 0.0)
	var wind_low: Vector2 = main.get("_cloud_wind_low")
	_ok(d_run != d_held1 or wind_low.length() < 0.05,
		"clock running at 60x: cloud_layer_drift_m moved (%s -> %s)" % [str(d_held1), str(d_run)])
	main.call("set_absolute_hours", before_h)
	await _secs(tree, 0.6)

	# 8. The readout on the Environment page.
	var tl: Control = main.get_node_or_null("UILayer/TimelineUI")
	var panel: Control = null
	if tl != null:
		tl.call("_on_settings_pressed")
		panel = tl.get("_settings_panel")
	await _frames(tree, 8)
	_ok(panel != null and panel.visible, "Settings opens")
	if panel != null and panel.visible:
		panel.call("open_page", "Environment")
		await _frames(tree, 6)
		var lbl := panel.find_child("cloud_deck_readout", true, false) as Label
		_ok(lbl != null, "the cloud_deck_readout label exists")
		if lbl != null:
			await panel.call("reveal_control", lbl)
			await _secs(tree, 1.3)
			_ok(lbl.text == str(drv.call("describe")) and not lbl.text.is_empty(),
				"the readout shows describe(): %s" % lbl.text)
			var vr := Rect2(Vector2.ZERO, main.get_viewport().get_visible_rect().size)
			var pr := panel.get_global_rect()
			_ok(lbl.is_visible_in_tree() and vr.encloses(lbl.get_global_rect()) and lbl.get_global_rect().end.x <= pr.end.x + 1.0,
				"the readout is on screen and inside the page (%s)" % str(lbl.get_global_rect()))
			var audit: Dictionary = UiAudit.run(main.get_viewport())
			_ok(int(audit.get("errors", 0)) == 0, "UiAudit on the Environment page: %d errors" % int(audit.get("errors", 0)))
		panel.call("close")
		await _frames(tree, 4)

	# 9. The 3D noise volume of the towers (slice 4a): made once from cloud detail 2 up.
	var det0 := int(main.get("cloud_detail"))
	var follow0 := bool(main.get("cloud_detail_follows_preset"))
	main.call("set_cloud_detail", 2)
	var waited := 0.0
	while waited < 8.0 and not bool((drv.call("state") as Dictionary).get("noise_ready", false)):
		await _secs(tree, 0.25)
		waited += 0.25
	await _frames(tree, 3)
	var nst: Dictionary = drv.call("state")
	_ok(bool(nst.get("noise_ready", false)), "cloud detail 2: the 3D noise is ready (%.0f ms on the worker)" % float(nst.get("noise_ms", 0.0)))
	var ntex: Variant = _mat(main).get_shader_parameter("cloud_noise3d")
	_ok(ntex is Texture3D and (ntex as Texture3D).get_width() == 64 and (ntex as Texture3D).get_depth() == 64,
		"the sky material's cloud_noise3d is a 64 cubed Texture3D")
	main.set("cloud_detail", det0)
	main.set("cloud_detail_follows_preset", follow0)
	main.call("_apply_cloud_detail")

	# Put back what was there.
	drv.call("clear_forced")
	main.set("clear_sky_override", clear0)
	main.set("cirrus_user_scale", cirrus0)
	main.call("set_absolute_hours", h0)
	main.set("time_scale", ts0)
	await _frames(tree, 3)
	print("cloud-driver: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
