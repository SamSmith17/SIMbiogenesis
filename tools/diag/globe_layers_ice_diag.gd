extends RefCounted

## Globe layers with the sea ice on and off (F-050 look check; sandbox, any world):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/diag/globe_layers_ice_diag.gd -Label globe_ice_diag
## Pins the globe's clock to 20 March 2025 15:00 UTC (both poles half lit) and
## shoots each "Colour by" layer (nothing, solar zones in bands and smooth, the
## solar atlas, sea-level rise, and temperature / wind power from GFS: network) over the north and the
## south pole, with the ice on and off when the build has it. Prints, per pair,
## how much of the picture changed and where (by latitude band), so a layer the
## ice breaks away from the ice shows up as a number. Writes nothing.

var _jd := [0.0]


func _frames(tree: SceneTree, n: int) -> void:
	for _f in n:
		await tree.process_frame


func _grab(main: Node) -> Image:
	await RenderingServer.frame_post_draw
	return main.get_viewport().get_texture().get_image()


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var dir := "user://screenshots/globe_ice_diag"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var gm = main.call("open_globe_mode")
	await _frames(tree, 30)
	if gm == null:
		return {"ok": false}
	var ice := gm.find_child("SeaIceToggle", true, false) as CheckBox
	var colour := gm.find_child("ColourBy", true, false) as OptionButton
	var mode := gm.find_child("ZonesMode", true, false) as OptionButton
	for t in ["WindToggle", "CloudsToggle", "RainToggle", "SatelliteToggle", "AuroraToggle"]:
		var cb := gm.find_child(t, true, false) as CheckBox
		if cb != null:
			cb.button_pressed = false
	_jd[0] = GlobeMath.jd_from_unix(float(Time.get_unix_time_from_datetime_string("2025-03-20T15:00:00")))
	gm.globe.time_provider = func() -> float: return _jd[0]
	gm.globe.refresh_sun()
	print("globe-ice-diag: build has sea ice: %s" % (ice != null))
	var layers := [["nothing", "Nothing", 0], ["zones_bands", "Solar zones", 0],
		["zones_smooth", "Solar zones", 1], ["atlas", "Solar atlas (PV output)", 1],
		["sea_rise", "Sea-level rise", 0], ["temperature", "Temperature", 1],
		["wind_power", "Wind power", 1]]
	var views := [["n", 78.0, -100.0], ["s", -75.0, 20.0]]
	for v in views:
		gm.globe.look_at_point(float(v[1]), float(v[2]), 1.6)
		await _frames(tree, 30)
		for l in layers:
			var idx := -1
			for i in colour.item_count:
				if colour.get_item_text(i) == str(l[1]):
					idx = i
			if idx < 0:
				continue
			colour.select(idx)
			colour.item_selected.emit(idx)
			mode.select(int(l[2]))
			mode.item_selected.emit(int(l[2]))
			await _frames(tree, 240 if str(l[0]) in ["temperature", "wind_power"] else 40)
			var on_img: Image = null
			if ice != null:
				ice.button_pressed = true
				await _frames(tree, 20)
				on_img = await _grab(main)
				on_img.save_png("%s/%s_%s_ice.png" % [dir, v[0], l[0]])
				ice.button_pressed = false
				await _frames(tree, 20)
			var off_img: Image = await _grab(main)
			off_img.save_png("%s/%s_%s_noice.png" % [dir, v[0], l[0]])
			if on_img != null:
				var bands := {}
				var w := on_img.get_width()
				var h := on_img.get_height()
				var changed := 0
				var total := 0
				for y in range(0, h, 4):
					for x in range(0, w, 4):
						var a := on_img.get_pixel(x, y)
						var b := off_img.get_pixel(x, y)
						total += 1
						if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.06:
							changed += 1
							var pk: PackedFloat64Array = gm.globe.pick(Vector2(x, y) * main.get_viewport().get_visible_rect().size / Vector2(w, h) - gm.globe.global_position)
							var key := "off globe" if pk.size() < 2 else "%d" % (int(floor(absf(pk[0]) / 10.0)) * 10)
							bands[key] = int(bands.get(key, 0)) + 1
				print("globe-ice-diag: %s %s: %.1f %% of the picture changes with the ice, by |lat| band: %s"
					% [v[0], l[0], 100.0 * changed / maxf(total, 1), str(bands)])
	if ice != null:
		ice.button_pressed = true
	return {"ok": true}
