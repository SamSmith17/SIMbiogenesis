extends SceneTree

## The gift-loop sweep (F-041 P12). NOT a selftest: prints a table of what a
## StarShade-only camp does with a gift station, for JOIN_BASE x the mass rule
## x server count x month x site, so the constants are chosen from numbers.
##
##   Godot --headless --path . --script tools/diag/gift_loop_probe.gd -- --site=berlin --month=6 --days=28 --sweep=join
##
## --sweep=join | crew | evening | mass | mu | month | site | caps | all   (default join)
## --join=0.5 --mu=1 (servers) --pstop=0.06 --block=0.5 --evening=1.0 --fixedsupply --dwell=90 --boost=1.0 --open_from=10 --open_to=20 --uncapped --nogifts --crew=10 --beds=20


func _initialize() -> void:
	var a := {}
	for s in OS.get_cmdline_user_args():
		var t := s.trim_prefix("--")
		var kv := t.split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var base := GiftLoopModel.defaults()
	base["site"] = str(a.get("site", "berlin"))
	base["month"] = int(a.get("month", 6))
	base["days"] = int(a.get("days", 28))
	base["crew"] = int(a.get("crew", 10))
	base["beds"] = int(a.get("beds", GiftLoopModel.BEDS0))
	base["servers"] = int(a.get("mu", 1))
	base["p_stop"] = float(a.get("pstop", GiftLoopModel.P_STOP_BASE))
	base["join_base"] = float(a.get("join", GiftLoopModel.JOIN_BASE))
	base["block_share"] = float(a.get("block", GiftLoopModel.BLOCK_SHARE))
	base["dwell_s"] = float(a.get("dwell", GiftLoopModel.DWELL_MEAN_S))
	base["evening_share"] = float(a.get("evening", GiftLoopModel.EVENING_SHARE))
	base["boost"] = float(a.get("boost", 1.0))
	base["open_to"] = float(a.get("open_to", GiftLoopModel.OPEN_TO_H))
	base["open_from"] = float(a.get("open_from", GiftLoopModel.OPEN_FROM_H))
	base["uncapped"] = a.has("uncapped")
	base["follow_crew"] = not a.has("fixedsupply")
	base["gifts_on"] = not a.has("nogifts")
	var sweep := str(a.get("sweep", "join"))
	print("site=%s month=%d days=%d crew=%d beds=%d  passing/h at peak: berlin %.0f walton %.1f" % [
		base["site"], base["month"], base["days"], base["crew"], base["beds"],
		GiftLoopModel.site_peak_per_h(GiftLoopModel.site("berlin")),
		GiftLoopModel.site_peak_per_h(GiftLoopModel.site("walton"))])
	var c := GiftLoopModel.mean_gift_cost(float(base["soup_share"]))
	print("per gift (mean): %.3f L, %.4f kWh, %.3f kg   tea %.4f kWh  soup %.4f kWh" % [
		c["water_l"], c["kwh"], c["food_kg"], GiftLoopModel.gift_cost("tea")["kwh"], GiftLoopModel.gift_cost("soup")["kwh"]])
	print("%-34s %8s %9s %5s %7s %8s %7s %7s %7s %8s %8s" % ["case", "gifts/d", "joins/wk", "wk1", "crew", "kWh/d", "L/d", "kg/d", "peakers", "brown_d", "collapse"])
	var cases: Array = []
	match sweep:
		"join":
			for jb in [0.0, 0.1, 0.25, 0.5, 1.0]:
				for m in [false, true]:
					cases.append(["join=%.2f mass=%s" % [jb, "yes" if m else "no"], {"join_base": jb, "mass_rule": m}])
		"mass":
			for m in [false, true]:
				cases.append(["mass=%s" % ("yes" if m else "no"), {"mass_rule": m}])
		"mu":
			for sv in [1, 2, 3]:
				cases.append(["servers=%d (mu %d/h)" % [sv, sv * 40], {"servers": sv}])
		"month":
			for mo in range(1, 13):
				cases.append(["month=%d" % mo, {"month": mo}])
		"site":
			for st in ["berlin", "walton"]:
				for mo in [6, 12]:
					cases.append(["%s m%d" % [st, mo], {"site": st, "month": mo}])
		"caps":
			cases.append(["well-run (caps, supply follows)", {}])
			cases.append(["capped, fixed supply", {"follow_crew": false}])
			cases.append(["UNCHECKED (no caps, fixed)", {"uncapped": true, "follow_crew": false}])
			cases.append(["no gifts", {"gifts_on": false}])
		"crew":
			for cr in [4, 6, 8, 10, 14]:
				for m in [false, true]:
					cases.append(["crew=%d mass=%s" % [cr, "yes" if m else "no"], {"crew": cr, "mass_rule": m}])
		"evening":
			for ev in [0.5, 0.7, 0.8, 0.9, 1.0]:
				cases.append(["evening share=%.1f" % ev, {"evening_share": ev}])
		_:
			for st in ["berlin", "walton"]:
				for mo in [6, 12]:
					for jb in [0.0, 0.25, 0.5, 1.0]:
						for m in [false, true]:
							for sv in [1, 2]:
								cases.append(["%s m%d j%.2f %s mu%d" % [st[0], mo, jb, "M" if m else "-", sv],
									{"site": st, "month": mo, "join_base": jb, "mass_rule": m, "servers": sv}])
	for cs in cases:
		var p: Dictionary = base.duplicate()
		for k in (cs[1] as Dictionary):
			p[k] = cs[1][k]
		var r := GiftLoopModel.simulate(p)
		var s: Dictionary = r["summary"]
		var rows: Array = r["rows"]
		var pk := 0.0
		for row in rows:
			pk = maxf(pk, float(row["peakers"]))
		var ser := ""
		for dix in [6, 13, 20, 27, 41, 55]:
			if dix < rows.size():
				ser += " %d" % int(rows[dix]["crew"])
		print("%-34s %8.1f %9.2f %5d %7d %8.2f %7.1f %7.2f %7.2f %8d %8s" % [cs[0], s["gifts_per_day"], s["joins_per_week"], s["joins_week1"],
			s["crew_end"], s["kwh_per_day"], s["l_per_day"], s["kg_per_day"], pk, s["brownout_days"],
			("day %d" % int(s["collapse_day"]) if int(s["collapse_day"]) >= 0 else "none") + "  crew@w1,2,3,4,6,8:" + ser])
	quit(0)
