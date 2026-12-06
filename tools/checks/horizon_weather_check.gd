extends RefCounted

## The horizon follows the weather (F-042 slice 6b, HorizonModel) on a REAL world (sandbox, windowed;
## an open site: trees hide Mount Vernon's horizon):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/horizon_weather_check.gd -Label horizon_wx -Timeout 900
## With forced decks (CloudDeck.preset) and the weather's humidity and rain overridden, from a
## level camera 300 m up it reads the strip of pixels at the horizon and checks: under an
## overcast the horizon is grey with "Horizon follows the weather" on and the clear day's blue
## with it off; nimbostratus is darker than stratocumulus; a clear day stays blue; damp air is
## whiter than dry; rain thickens the haze; the fog colour, the sky's horizon colour and the
## airlight uniform are one colour; the setting at 0 is the clear-day haze exactly. Prints one
## `horizon-wx` line per assertion. Shots under user://screenshots/horizon_wx/.
## It puts the clock, the setting, the overrides and the forced deck back.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("horizon-wx %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _shot(main: Node, name: String) -> Image:
	var img := main.get_viewport().get_texture().get_image()
	if img != null:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://screenshots/horizon_wx"))
		img.save_png("user://screenshots/horizon_wx/%s.png" % name)
	return img


## The mean LINEAR colour of a strip of rows (as shares of the image's height) across the middle
## 80 % of the width.
func _strip(img: Image, y0: float, y1: float) -> Color:
	var w := img.get_width()
	var h := img.get_height()
	var r := 0.0
	var g := 0.0
	var b := 0.0
	var n := 0
	for y in range(int(y0 * h), int(y1 * h)):
		for x in range(int(w * 0.1), int(w * 0.9), 4):
			var c := img.get_pixel(x, y).srgb_to_linear()
			r += c.r
			g += c.g
			b += c.b
			n += 1
	return Color(r / maxf(n, 1.0), g / maxf(n, 1.0), b / maxf(n, 1.0))


## How blue: blue over the mean of red and green (1 = neutral grey).
func _blue(c: Color) -> float:
	return c.b / maxf((c.r + c.g) * 0.5, 1e-5)


func _state(main: Node) -> Dictionary:
	return main.call("horizon_weather_state")


## Forces a deck and the weather inputs, waits for the sky and the haze to follow, shoots, and
## returns {img, horizon (the strip at the line), low_sky (2 to 4 degrees up), state}.
func _look(main: Node, tree: SceneTree, drv: Node, preset: String, rh: float, rain: float, name: String) -> Dictionary:
	if preset == "clear":
		drv.call("force_clear")
	else:
		drv.call("force_deck", CloudDeck.preset(preset))
	main.set("horizon_inputs_override", {"rh": rh, "rain_mmh": rain})
	await _secs(tree, 1.6)
	var img := _shot(main, name)
	# The camera is level, 300 m up, with a 60 degree field of view: the horizon is the middle
	# row and a degree is about 1 / 60 of the height. "The horizon" is the strip at the line (the
	# far ridges and the air in front of them: what the airlight colours), the low sky the strip
	# 6 to 8 degrees up.
	return {"img": img, "horizon": _strip(img, 0.487, 0.515), "low_sky": _strip(img, 0.36, 0.40), "state": _state(main)}


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var drv: Node = main.get_node_or_null("CloudSky")
	_ok(drv != null and main.has_method("horizon_weather_state"), "CloudSky and Main.horizon_weather_state() exist")
	if drv == null or not main.has_method("horizon_weather_state"):
		return {"ok": false}
	var ts0 := float(main.get("time_scale"))
	var h0 := float(main.call("get_absolute_hours"))
	var clear0 := bool(main.get("clear_sky_override"))
	var det0 := int(main.get("cloud_detail"))
	var follow0 := bool(main.get("cloud_detail_follows_preset"))
	var hw0 := float(main.get("horizon_weather"))
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	# The weather's own cloud dimming is SolarUI's: hold it still so each look is lit alike.
	var solar := main.get_node_or_null("UILayer/SolarUI")
	if solar != null:
		solar.set_process(false)
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.call("set_cloud_detail", 1)
	main.set("horizon_weather", 1.0)
	main.set("day_time", 13.0)
	var player := main.get_node_or_null("Player") as Node3D
	var p := player.global_position if player != null else Vector3.ZERO
	var cam := Camera3D.new()
	cam.far = 30000.0
	cam.fov = 60.0
	main.add_child(cam)
	# Level, looking north (away from the midday sun), 300 m up.
	cam.global_transform = Transform3D(Basis.looking_at(Vector3(0.0, 0.0, -1.0), Vector3.UP), p + Vector3(0.0, 300.0, 0.0))
	main.call("push_camera_claim", "horizon_wx_check", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	await _secs(tree, 1.0)

	# 1. A clear, dry day: the clear-day haze, a blue horizon.
	var clear := await _look(main, tree, drv, "clear", 0.3, 0.0, "clear_dry")
	_ok(float(clear["state"].get("air", 1.0)) == 0.0 and float(clear["state"].get("shade", 1.0)) == 0.0,
		"clear and dry: no shade, no air tint (state %s)" % str(clear["state"]))
	_ok(_blue(clear["horizon"]) > 1.15, "clear and dry: the horizon is blue (blueness %.2f)" % _blue(clear["horizon"]))

	# 2. THE COMPLAINT: under an overcast the horizon is grey.
	var sc := await _look(main, tree, drv, "sc_overcast", 0.6, 0.0, "sc_overcast")
	var ns := await _look(main, tree, drv, "ns_rain", 0.9, 3.0, "ns_rain")
	_ok(float(sc["state"].get("air", 0.0)) > 0.9 and float(ns["state"].get("air", 0.0)) > 0.99,
		"an overcast takes the air (Sc %.2f, Ns %.2f)" % [float(sc["state"].get("air", 0.0)), float(ns["state"].get("air", 0.0))])
	# "Grey" is the cloud's own underside colour, which is a little cool: under 1.32 in linear
	# light (the clear day's haze is about 1.6).
	_ok(_blue(sc["horizon"]) < _blue(clear["horizon"]) - 0.15 and _blue(sc["horizon"]) < 1.32,
		"stratocumulus overcast: a grey horizon (blueness %.2f, clear day %.2f)" % [_blue(sc["horizon"]), _blue(clear["horizon"])])
	_ok(_blue(ns["horizon"]) < _blue(clear["horizon"]) - 0.15 and _blue(ns["horizon"]) < 1.32,
		"nimbostratus: a grey horizon (blueness %.2f)" % _blue(ns["horizon"]))
	_ok(ns["horizon"].get_luminance() < sc["horizon"].get_luminance() * 0.85,
		"nimbostratus is the darker horizon (%.3f against %.3f)" % [ns["horizon"].get_luminance(), sc["horizon"].get_luminance()])
	# The horizon meets the cloud above it: the strip at the line and the low sky are close.
	var gap := absf(ns["horizon"].get_luminance() - ns["low_sky"].get_luminance()) / maxf(ns["low_sky"].get_luminance(), 1e-4)
	_ok(gap < 0.6, "nimbostratus: the horizon and the cloud above it are close in brightness (apart by %.0f %%)" % (gap * 100.0))

	# 3. The same sky with the setting off: the clear day's blue comes back.
	main.set("horizon_weather", 0.0)
	var off := await _look(main, tree, drv, "ns_rain", 0.9, 3.0, "ns_rain_setting_off")
	_ok(float(off["state"].get("air", 1.0)) == 0.0 and float(off["state"].get("density_mult", 0.0)) == 1.0,
		"setting at 0: no air tint, haze thickness x1")
	_ok(_blue(off["horizon"]) > _blue(ns["horizon"]) + 0.1,
		"setting at 0: the horizon under the same nimbostratus is blue again (%.2f against %.2f)" % [_blue(off["horizon"]), _blue(ns["horizon"])])
	main.set("horizon_weather", 1.0)

	# 4. Fair cumulus keeps a blue horizon.
	var cu := await _look(main, tree, drv, "fair_cu", 0.5, 0.0, "fair_cu")
	_ok(float(cu["state"].get("air", 1.0)) < 0.35 and _blue(cu["horizon"]) > _blue(ns["horizon"]) + 0.03,
		"fair cumulus: little air tint (%.2f), a bluer horizon than the overcast (%.2f)" % [float(cu["state"].get("air", 1.0)), _blue(cu["horizon"])])

	# 5. Damp against dry air, and rain: whiter, thicker.
	var damp := await _look(main, tree, drv, "clear", 0.95, 0.0, "clear_damp")
	var env: Environment = (main.get("environment") as WorldEnvironment).environment
	var d_damp := env.fog_density
	_ok(_blue(damp["horizon"]) < _blue(clear["horizon"]) and float(damp["state"].get("humid", 0.0)) == 1.0,
		"damp clear air: a whiter horizon (blueness %.2f against %.2f dry)" % [_blue(damp["horizon"]), _blue(clear["horizon"])])
	main.set("horizon_inputs_override", {"rh": 0.3, "rain_mmh": 0.0})
	await _secs(tree, 1.4)
	var d_dry := env.fog_density
	_ok(d_damp > d_dry * 1.2, "damp air's haze is thicker (density %.6f against %.6f dry)" % [d_damp, d_dry])
	main.set("horizon_inputs_override", {"rh": 0.9, "rain_mmh": 6.0})
	await _secs(tree, 1.4)
	_ok(env.fog_density > d_damp * 1.5, "rain thickens it further (%.6f at 6 mm/h)" % env.fog_density)

	# 6. One colour for the fog, the sky below the line and the airlight.
	drv.call("force_deck", CloudDeck.preset("sc_overcast"))
	main.set("horizon_inputs_override", {"rh": 0.6, "rain_mmh": 0.0})
	await _secs(tree, 1.4)
	var mat := main.call("_sky_material") as ShaderMaterial
	var hz: Variant = mat.get_shader_parameter("horizon_color")
	var air: Variant = mat.get_shader_parameter("weather_air_color")
	_ok(hz is Color and air is Color and (hz as Color).is_equal_approx(env.fog_light_color) and (air as Color).is_equal_approx(env.fog_light_color),
		"the fog colour, the sky's horizon colour and the airlight are one colour (%s)" % str(env.fog_light_color))
	_ok(float(mat.get_shader_parameter("weather_air")) > 0.9, "the sky has the air amount (%.2f)" % float(mat.get_shader_parameter("weather_air")))
	_ok(float(mat.get_shader_parameter("horizon_haze")) > float(main.get("horizon_haze")) - 1e-6
		and float(mat.get_shader_parameter("horizon_haze")) <= HorizonModel.BAND_MAX + 1e-6,
		"the haze band is the player's or stronger under the deck (%.2f, the player's %.2f)" % [float(mat.get_shader_parameter("horizon_haze")), float(main.get("horizon_haze"))])

	# 7. Toward the sun at dusk under the overcast, for the eye (no assertion on colour: a look).
	main.set("day_time", 13.0)
	cam.global_transform = Transform3D(Basis.looking_at(Vector3(0.0, 0.0, 1.0), Vector3.UP), p + Vector3(0.0, 300.0, 0.0))
	await _look(main, tree, drv, "sc_overcast", 0.6, 0.0, "sc_overcast_toward_sun")
	await _look(main, tree, drv, "fair_cu", 0.5, 0.0, "fair_cu_toward_sun")
	await _look(main, tree, drv, "clear", 0.3, 0.0, "clear_toward_sun")

	# Put back what was there.
	main.call("pop_camera_claim", "horizon_wx_check")
	cam.queue_free()
	drv.call("clear_forced")
	main.set("horizon_inputs_override", {})
	main.set("horizon_weather", hw0)
	main.set("clear_sky_override", clear0)
	main.set("cloud_detail", det0)
	main.set("cloud_detail_follows_preset", follow0)
	main.call("_apply_cloud_detail")
	main.call("set_absolute_hours", h0)
	main.set("time_scale", ts0)
	if solar != null:
		solar.set_process(true)
	RenderStylePrefs.set_style(style0)
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	await _secs(tree, 0.3)
	print("horizon-wx: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
