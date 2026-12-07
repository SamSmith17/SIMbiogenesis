extends SceneTree

## How often the sky shows a 22 degree halo over a real year, by CloudDeck's own rule (NOT a
## selftest; headless, reads a file, no network):
##   Godot --headless --path . --script tools/diag/halo_year_probe.gd -- --json=<file> --lat=48.4321 --lon=-122.1234
## The file is an Open-Meteo archive reply with timezone=auto and these hourly variables:
##   temperature_2m,dew_point_2m,precipitation,cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high,weather_code
## Prints hours and days a month: any ring (> 0.15 of full) and a strong one (> 0.5), with the
## sun's height counted as the sky shader counts it, and the same round the moon's share of nights
## left out (the moon's phase is the sky's).


func _initialize() -> void:
	var a := {}
	for x in OS.get_cmdline_user_args():
		var kv := str(x).trim_prefix("--").split("=", true, 1)
		if kv.size() == 2:
			a[kv[0]] = kv[1]
	var j: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(str(a.get("json", ""))))
	var lat := float(a.get("lat", "48.4321"))
	var lon := float(a.get("lon", "-122.1234"))
	var h: Dictionary = j["hourly"]
	var off_h := float(j.get("utc_offset_seconds", 0.0)) / 3600.0
	var seed := CloudDeck.site_seed(lat, lon)
	var any_d := {}
	var strong_d := {}
	var old_d := {}
	var any_m := PackedInt32Array()
	any_m.resize(13)
	var strong_m := any_m.duplicate()
	var times: Array = h["time"]
	for i in times.size():
		var t := str(times[i])
		var unix := float(Time.get_unix_time_from_datetime_string(t + ":00")) - off_h * 3600.0
		var el := float(SolarPosition.get_position(lat, lon, unix / 86400.0 + 2440587.5)["elevation_deg"])
		if el <= 0.0:
			continue
		var hour := float(t.substr(11, 2))
		var deck := CloudDeck.resolve({
			"t_c": h["temperature_2m"][i], "td_c": h["dew_point_2m"][i], "precip_mmh": h["precipitation"][i],
			"cc": float(h["cloud_cover"][i]) / 100.0, "cc_low": float(h["cloud_cover_low"][i]) / 100.0,
			"cc_mid": float(h["cloud_cover_mid"][i]) / 100.0, "cc_high": float(h["cloud_cover_high"][i]) / 100.0,
			"wcode": h["weather_code"][i], "lat_deg": lat, "local_hour": hour,
			"sun_sin_alt": sin(deg_to_rad(el)), "doy": i / 24 + 1}, unix / 3600.0, seed)
		# What lies under the sheet hides the ring.
		var open := 1.0
		var old := 0.0
		for l in deck["layers"]:
			if CloudDeck.etage_of(int(l["genus"])) < 2:
				open *= 1.0 - float(l["cover"])
			elif int(l["genus"]) == CloudDeck.Genus.CS:
				old = 1.0
		var show := CloudDeck.halo_of(deck) * open * smoothstep(0.139, 0.574, sin(deg_to_rad(el)))
		var day := t.substr(0, 10)
		var mo := int(t.substr(5, 2))
		if old * open > 0.5:
			old_d[day] = true
		if show > 0.15:
			any_d[day] = true
			any_m[mo] += 1
		if show > 0.5:
			strong_d[day] = true
			strong_m[mo] += 1
	print("halo year at %.2f, %.2f: a ring on %d days, a strong one on %d (the old rule: %d)" % [lat, lon, any_d.size(), strong_d.size(), old_d.size()])
	print("  hours a month, any    ", any_m.slice(1))
	print("  hours a month, strong ", strong_m.slice(1))
	quit(0)
