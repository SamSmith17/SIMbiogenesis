extends SceneTree

## Does what the full-tier people consume depend on how often they are
## ticked? (NOT a selftest; F-022.) Ten people on the selftest's synthetic
## site, a day from 08:00, ticked every 15 s / 1 min / 6 min / 15 min.
## Prints water / food per day and per activity.
##   godot --headless --path . --script tools/diag/npc_tick_size_probe.gd


func _initialize() -> void:
	for step_s in [15.0, 60.0, 360.0, 900.0]:
		var r := _day(step_s / 3600.0)
		var line := "tick %4.0f s:" % step_s
		var ks: Array = r.keys()
		ks.sort()
		for k in ks:
			line += "  %s %.1f" % [k, float(r[k])]
		print(line)
	quit(0)


func _site() -> Dictionary:
	var reg := SpaceRegistry.create_empty()
	var positions := {"kitchen": Vector2(40, 0), "restroom": Vector2(-40, 20), "water": Vector2(0, 40),
		"beds": Vector2(0, -50), "showers": Vector2(-30, -30)}
	reg.set_space_type({"kind": "prop", "prop_id": "kitchen"}, "kitchen", 60)
	reg.set_space_type({"kind": "prop", "prop_id": "restroom"}, "restroom", int(OS.get_environment("NTP_CAP")) if not OS.get_environment("NTP_CAP").is_empty() else 60)
	reg.set_space_type({"kind": "prop", "prop_id": "water"}, "water_point", int(OS.get_environment("NTP_CAP")) if not OS.get_environment("NTP_CAP").is_empty() else 60)
	reg.set_space_type({"kind": "prop", "prop_id": "beds"}, "sleep", 60)
	reg.set_space_type({"kind": "prop", "prop_id": "showers"}, "shower", int(OS.get_environment("NTP_CAP")) if not OS.get_environment("NTP_CAP").is_empty() else 60)
	var pos_of := func(space: Dictionary) -> Variant:
		return positions.get(str((space.get("target", {}) as Dictionary).get("prop_id", "")))
	return {"registry": reg, "pos_of": pos_of}


func _day(step: float) -> Dictionary:
	var site := _site()
	var engine := NpcPopulationEngine.new()
	engine.configure(10, "probe_hab", Vector2.ZERO)
	var total := {}
	var t := 8.0
	# a day of warm-up, then measure the next day
	while t < 32.0:
		t += step
		engine.tick(t, {"registry": site["registry"], "pos_of": site["pos_of"], "hour_of_day": fposmod(t, 24.0)})
	while t < 56.0:
		t += step
		var d: Dictionary = engine.tick(t, {"registry": site["registry"], "pos_of": site["pos_of"], "hour_of_day": fposmod(t, 24.0)})
		for k in d:
			total[k] = float(total.get(k, 0.0)) + float(d[k]) * step
	return total
