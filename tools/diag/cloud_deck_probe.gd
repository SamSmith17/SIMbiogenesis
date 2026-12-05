extends RefCounted

## What the cloud deck resolves to on a real world (sandbox, read-only).
##
## Prints, every 3 hours of one PAST day (read from the archive and its sky
## sidecar) and one FORECAST day (the live window, where CAPE and the weather
## code are real), the weather inputs and the deck CloudDeck.resolve makes of
## them, then the microseconds per resolve. Look for plausible types: Cb /
## TCu on a thunderstorm afternoon, Ns under a steady rain, Sc on a stable
## grey day. Nothing is written and nothing is persisted.
##
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/diag/cloud_deck_probe.gd
##   tools\harness.ps1 -World walton   -RunScript res://tools/diag/cloud_deck_probe.gd -UserArgs @("--cdp-days=2024-05-06,2024-10-02")
##
## `--cdp-days=` takes comma-separated YYYY-MM-DD past dates (default: Jul 15
## and Jan 15 of last year). The forecast day is two days from today.

const HOURS := [0, 3, 6, 9, 12, 15, 18, 21]
const SKY_WAIT_S := 25.0


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var ws: Node = tree.root.get_node_or_null("WeatherService")
	if ws == null:
		return {"ok": false, "why": "no WeatherService"}
	main.set("time_scale", 0.0)
	var lat := float(main.get("latitude"))
	var lon := float(main.get("longitude"))
	var clock: CelestialClock = main.get("clock")
	var seed_v := CloudDeck.site_seed(lat, lon)
	var today := Time.get_date_dict_from_system()
	var days: Array = []
	var arg_days := ""
	for a in OS.get_cmdline_user_args():
		if str(a).begins_with("--cdp-days="):
			arg_days = str(a).substr(11)
	if arg_days.is_empty():
		days.append([int(today.year) - 1, 7, 15, "past"])
		days.append([int(today.year) - 1, 1, 15, "past"])
	else:
		for d in arg_days.split(","):
			var p := d.split("-")
			if p.size() == 3:
				days.append([int(p[0]), int(p[1]), int(p[2]), "past"])
	var fut := Time.get_datetime_dict_from_unix_time(int(Time.get_unix_time_from_system()) + 2 * 86400)
	days.append([int(fut.year), int(fut.month), int(fut.day), "forecast"])
	print("cloud-deck probe at %.4f, %.4f  site seed %d" % [lat, lon, seed_v])
	var drv: Node = main.get_node_or_null("CloudSky")
	if drv != null:
		var dst: Dictionary = drv.call("state")
		print("cloud-deck driver: source %s, forced %s, memo %d, pushes %d  |  %s" % [
			str(dst.get("source", "?")), str(dst.get("forced", false)), int(dst.get("memo_size", 0)),
			int(dst.get("pushes", 0)), str(drv.call("describe"))])
	else:
		print("cloud-deck driver: none under Main")
	var scratch := CelestialClock.new()
	var sample_cache: Array = []
	for dd in days:
		var y := int(dd[0])
		var mo := int(dd[1])
		var da := int(dd[2])
		main.set("year", y)
		main.set("month", mo)
		main.set("day", da)
		main.set("day_time", 12.0)
		# The service polls the sim year / location and loads that dataset; the
		# sidecar month follows on the first read.
		var waited := 0.0
		while waited < SKY_WAIT_S:
			await tree.create_timer(0.5).timeout
			waited += 0.5
			if bool(ws.call("has_data")) and is_finite(float(ws.call("cloud_mid_frac", mo, da, 12.0))):
				break
		print("--- %04d-%02d-%02d (%s)  source %s  sky read after %.1f s" % [y, mo, da, str(dd[3]),
			str(ws.call("get_sample_source", mo, da, 12.0, false)), waited])
		for h in HOURS:
			var s := CloudDeckSampler.sample(ws, clock, lat, mo, da, float(h))
			scratch.year = y
			scratch.month = mo
			scratch.day = da
			scratch.day_time = float(h)
			var abs_h := scratch.get_absolute_hours()
			var deck := CloudDeck.resolve(s, abs_h, seed_v)
			sample_cache.append([s, abs_h])
			print("%02d:00  cc %s low %s mid %s high %s  precip %s  cape %s  code %s  T %s Td %s" % [
				h, _f(s.get("cc", NAN), 2), _f(s.get("cc_low", NAN), 2), _f(s.get("cc_mid", NAN), 2),
				_f(s.get("cc_high", NAN), 2), _f(s.get("precip_mmh", NAN), 1), _f(s.get("cape", NAN), 0),
				_f(s.get("wcode", NAN), 0), _f(s.get("t_c", NAN), 1), _f(s.get("td_c", NAN), 1)])
			print("       -> [%s] %s  cells %d  total %.2f" % [str(deck["source"]),
				CloudDeck.describe(deck), (deck["cells"] as Array).size(), float(deck["total_cover"])])
	# Cost: the resolver alone, over the samples just read.
	var n := 0
	var t0 := Time.get_ticks_usec()
	for rep in 100:
		for sc in sample_cache:
			CloudDeck.resolve(sc[0], float(sc[1]) + float(rep) * 0.01, seed_v)
			n += 1
	if n > 0:
		print("resolve: %.1f us a call over %d calls (target < 50 us)" % [float(Time.get_ticks_usec() - t0) / float(n), n])
	return {"ok": true}


func _f(v: Variant, decimals: int) -> String:
	var x := float(v)
	return "  - " if not is_finite(x) else String.num(x, decimals)
