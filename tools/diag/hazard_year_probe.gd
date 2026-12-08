extends SceneTree

## How often the winter and convective hazards fire on REAL weather (F-048 1a):
## every archive year in the weather cache through HazardEvaluators, hours a year
## over three severities and the worst instant of each. NOT a selftest; reads
## only. It has no alerts and no forecast codes, so hail is always 0 here.
##   Godot --headless --path . --script tools/diag/hazard_year_probe.gd -- --only=2021 --dir=<weather_cache>

const IDS := ["blizzard", "ice_storm", "cold_snap", "thunderstorm", "hailstorm"]


func _arg(name: String, fallback: String) -> String:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return fallback


func _num(a: Array, i: int) -> float:
	if i < 0 or i >= a.size() or a[i] == null:
		return NAN
	return float(a[i])


func _initialize() -> void:
	var dir := _arg("dir", "user://weather_cache")
	var only := _arg("only", "")
	var files: Array = []
	for f: String in DirAccess.get_files_at(dir):
		if f.begins_with("om_v5_") and not f.contains("partial") and (only.is_empty() or f.contains(only)):
			files.append(f)
	files.sort()
	for f: String in files:
		_scan(dir.path_join(f), f)
	quit()


func _scan(path: String, f: String) -> void:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (d is Dictionary) or not (d as Dictionary).has("hourly"):
		return
	var h: Dictionary = d["hourly"]
	var times: Array = h["time"]
	var n := times.size()
	var t: Array = h["temperature_2m"]
	# The cache is in km/h (WeatherService converts as it reads).
	var k_ms := 1.0 if str((d["hourly_units"] as Dictionary).get("wind_speed_10m", "")) == "m/s" else 1.0 / 3.6
	var w: Array = []
	var g: Array = []
	for i in n:
		w.append(_num(h["wind_speed_10m"], i) * k_ms)
		g.append(_num(h["windgusts_10m"], i) * k_ms)
	var chill := 100.0
	var chills := PackedFloat32Array()
	for i in n:
		var c := HazardEvaluators.wind_chill_c(_num(t, i), _num(w, i))
		if is_finite(c):
			chill = minf(chill, c)
			chills.append(c)
	var thr := HazardEvaluators.cold_site_threshold(chills)
	var terms: Array = []
	var count := {}
	var worst := {}
	var when := {}
	for id: String in IDS:
		count[id] = [0, 0, 0]
		worst[id] = 0.0
		when[id] = ""
	var us := Time.get_ticks_usec()
	for i in n:
		var rain := _num(h["precipitation"], i)
		var snow := _num(h["snowfall"], i)
		var rh := _num(h["relative_humidity_2m"], i)
		terms.append(HazardEvaluators.ice_hour_terms(rain, snow, _num(t, i), rh, NAN))
		if terms.size() > HazardEvaluators.ICE_WINDOW_H + 1:
			terms.pop_front()
		var s := {"temp_c": _num(t, i), "wind_ms": _num(w, i), "gust_ms": _num(g, i),
			"rain_mmh": rain, "humidity_pct": rh, "snow_cm_h": snow,
			"snow_depth_m": _num(h["snow_depth"], i), "dew_c": _num(h["dew_point_2m"], i),
			"cloud_low": _num(h["cloud_cover_low"], i) / 100.0, "local_hour": float(i % 24),
			"doy": float(i / 24 + 1), "lat_deg": float(d["latitude"]),
			"cold_threshold_c": thr,
			"ice_mm": HazardEvaluators.ice_accretion_mm(terms)}
		for id: String in IDS:
			var v := HazardEvaluators.evaluate(id, s)
			for k in 3:
				if v >= [0.05, 0.35, 0.6][k]:
					count[id][k] += 1
			if v > float(worst[id]):
				worst[id] = v
				when[id] = str(times[i])
	us = Time.get_ticks_usec() - us
	var parts := f.trim_suffix(".json").split("_")
	print("%s,%s %s  coldest chill %.0f C, site threshold %.0f C  (%.0f us/h)" % [str(roundi(float(parts[2]))),
		str(roundi(float(parts[3]))), parts[4], chill, thr, float(us) / n])
	for id: String in IDS:
		if float(worst[id]) > 0.0:
			print("    %-13s hours over 0.05 / 0.35 / 0.6: %4d %4d %4d   worst %.2f at %s" % [id,
				count[id][0], count[id][1], count[id][2], worst[id], when[id]])
