extends RefCounted

## The weather card, its hover and the simulation show ONE number, the place's
## own (sandbox; any world; network the first time):
##   tools\harness.ps1 -World w6b17134d011f -RunScript res://tools/checks/weather_site_switch_check.gd -Label weather_switch
##   (and with -UserArgs @("--window-size=1280x720"))
##
## Plays back the bug of 2026-12-07: weather generated for a world in Portugal
## stayed in memory, the next world (Massachusetts) was judged to have no
## weather, and the card showed an invented 84 F over a hover reading 40 F.
##  1. The world's own weather drives SolarUI: card == hover == service.
##  2. Portugal's generated year put in memory as it was left behind: gone at
##     the next poll, and the card never moves.
##  3. With every dataset taken away the card says it is an estimate ("~",
##     "estimate"), the hover too, and a December night is cold.
##  4. The data back: the estimate marks go.
##  5. A lone temperature sensor (Home Assistant) changes the temperature and
##     nothing else: the sky stays the weather's.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _passes := 0


func _ok(cond: bool, what: String) -> void:
	print("wx-switch %s: %s" % ["PASS" if cond else "FAIL", what])
	if cond:
		_passes += 1
	else:
		_fails.append(what)


func _wait(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


static func _f(c: float) -> String:
	return "%.0f" % (c * 9.0 / 5.0 + 32.0)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var ws: Node = main.get_node_or_null("/root/WeatherService")
	var su: Node = main.get_node_or_null("UILayer/SolarUI")
	var card: Control = main.get_node_or_null("UILayer/WeatherCardUI")
	_ok(ws != null and su != null and card != null, "service, SolarUI and card are there")
	if ws == null or su == null or card == null:
		return {"ok": false}
	main.set("time_scale", 0.0)
	card.set("_use_imperial", true)
	card.call("set_collapsed", false)
	var lat := float(main.get("latitude"))
	var lon := float(main.get("longitude"))
	# The night in the report: 22:08, three days ahead of now.
	var now := Time.get_datetime_dict_from_unix_time(int(Time.get_unix_time_from_system()) + 3 * 86400)
	main.set("year", int(now["year"]))
	main.set("month", int(now["month"]))
	main.set("day", int(now["day"]))
	main.set("day_time", 22.14)
	var waited := 0.0
	while waited < 90.0 and not (bool(ws.call("has_forecast")) and bool(ws.call("covers", lat, lon))):
		await _wait(tree, 0.5)
		waited += 0.5
	_ok(bool(ws.call("covers", lat, lon)), "the world's weather is in (%.0f s)" % waited)
	await _wait(tree, 1.5)

	# 1
	var t := float(ws.call("temperature_c", int(main.get("month")), int(main.get("day")), 22.14, int(main.get("year"))))
	var lbl: Label = card.get("_temp_lbl")
	print("wx-switch: service %.1f C, SolarUI %.1f C, card %s" % [t, float(su.get("_simulated_temperature")), lbl.text])
	_ok(is_finite(t) and absf(float(su.get("_simulated_temperature")) - t) < 0.05, "SolarUI runs on the service's temperature")
	_ok(lbl.text == _f(t) + "°F", "the card shows it (%s)" % lbl.text)
	var tip := await _hover(tree, card, lbl)
	_ok(str(tip["value"]).begins_with(_f(t) + " °F"), "the hover shows the same number (%s)" % tip["value"])
	_ok(str(tip["source"]).contains("forecast"), "and where it is from (%s)" % tip["source"])
	_ok(not (card.get("_tip_panel") as Control).get_global_rect().intersects(card.get_global_rect()),
		"the hover does not lie on the card")
	_audit(harness, "with data")
	await _shot(harness, "01_card_and_hover")

	# 2
	var made := PackedFloat32Array()
	made.resize(8760)
	made.fill(29.0)
	ws.set("_generated", {int(main.get("year")): {"temperature_2m": made, "cloud_cover": made}})
	ws.set("_gen_lat", 40.44)
	ws.set("_gen_lon", -8.09)
	ws.set("_gen_world", "another_world")
	_ok(bool(ws.call("covers", lat, lon)), "another place's generated year does not hide this one's weather")
	await _wait(tree, 1.0)
	_ok(lbl.text == _f(t) + "°F", "the card never moves (%s)" % lbl.text)
	await _wait(tree, 5.0)
	_ok(not bool(ws.call("has_generated")), "and it is dropped")

	# 3
	var kept := {}
	for k in ["_series", "_cy_series", "_forecast_series"]:
		kept[k] = ws.get(k)
		ws.set(k, {})
	var years: Dictionary = (ws.get("_kept_years") as Dictionary).duplicate()
	ws.set("_kept_years", {})
	ws.set_process(false)
	await _wait(tree, 1.2)
	var est := float(su.get("_simulated_temperature"))
	var want := SiteClimate.temp_on(lat, int(main.get("month")), int(main.get("day")), 22.14)
	_ok(absf(est - want) < 0.1, "with no data the temperature is the climate's (%.1f C)" % est)
	_ok(lbl.text.begins_with("~"), "the card marks it (%s)" % lbl.text)
	_ok(str((card.get("_source_chip") as Label).text).contains("estimate"), "so does the chip (%s)" % (card.get("_source_chip") as Label).text)
	_ok((card.get("_hum_lbl") as Label).text == "—", "what is unknown is blank, not the last value")
	tip = await _hover(tree, card, lbl)
	_ok(str(tip["source"]).contains("estimate"), "the hover says why (%s)" % tip["source"])
	_audit(harness, "estimate")
	await _shot(harness, "02_estimate")

	# 4
	for k in kept:
		ws.set(k, kept[k])
	ws.set("_kept_years", years)
	ws.set_process(true)
	await _wait(tree, 1.2)
	_ok(lbl.text == _f(t) + "°F", "the data back, the marks go (%s)" % lbl.text)

	# 5
	var cover0 := float(su.get("_base_cloud_cover"))
	su.set("ha_temperature_entity", "sensor.test_outdoor")
	su.set("_weather_live_mode", true)
	su.set("_ha_temperature_override", 12.0)
	await _wait(tree, 1.2)
	_ok(lbl.text == "54°F", "a linked sensor is the temperature (%s)" % lbl.text)
	_ok(absf(float(su.get("_base_cloud_cover")) - cover0) < 0.02,
		"and the sky stays the weather's (%.2f, was %.2f)" % [float(su.get("_base_cloud_cover")), cover0])
	tip = await _hover(tree, card, lbl)
	_ok(str(tip["source"]).contains("Home Assistant"), "the hover names the sensor (%s)" % tip["source"])
	su.set("_weather_live_mode", false)
	su.set("_ha_temperature_override", -999.0)
	su.set("ha_temperature_entity", "")
	print("wx-switch: %d passed, %d failed" % [_passes, _fails.size()])
	return {"ok": _fails.is_empty(), "fails": _fails}


## A REAL pointer over the number; what the hover then says.
func _hover(tree: SceneTree, card: Control, over: Control) -> Dictionary:
	var vp := card.get_viewport()
	HI.mouse_move(vp, Vector2(vp.get_visible_rect().size * 0.5))
	await _wait(tree, 0.2)
	HI.mouse_move(vp, over.get_global_rect().get_center())
	await _wait(tree, 0.6)
	var p: Control = card.get("_tip_panel")
	if p == null or not p.visible:
		_ok(false, "the hover opened")
		return {"value": "", "source": ""}
	return {"value": (card.get("_tip_val_lbl") as Label).text, "source": (card.get("_tip_src_lbl") as Label).text}


func _audit(harness: Node, what: String) -> void:
	var bad := 0
	for f: Dictionary in UiAudit.run(harness.get_tree().root).get("findings", []):
		if str(f.get("severity", "")) == "error":
			bad += 1
			print("    audit: ", f)
	_ok(bad == 0, "UiAudit, %s: %d errors" % [what, bad])


func _shot(harness: Node, name: String) -> void:
	await harness.get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := harness.get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://screenshots/weather_switch"))
	img.save_png("user://screenshots/weather_switch/%s.png" % name)
