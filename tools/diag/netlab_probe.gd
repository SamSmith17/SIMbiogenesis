extends SceneTree
## Prints what auto-design proposes for a few sites, with its reasons, the
## build list and the checks (not a selftest; Network Designer Phase 0).
##   godot --headless --path . --script tools/diag/netlab_probe.gd


func _init() -> void:
	var cases := {
		"Starlink, Home Assistant, 3 boards": {"uplink": "gen_starlink_std", "prefer": "unifi",
			"things": [{"kind": "server"}, {"kind": "board"}, {"kind": "board"}, {"kind": "board"}, {"kind": "this_computer"}]},
		"LTE, cameras, far boards": {"uplink": "gen_lte_modem", "prefer": "unifi", "base_pos": [0.0, 0.0],
			"things": [{"kind": "server", "pos": [2.0, 0.0]}, {"kind": "camera", "pos": [10.0, 5.0]},
				{"kind": "camera", "pos": [-12.0, 4.0]}, {"kind": "board", "pos": [70.0, 0.0]}, {"kind": "board", "pos": [0.0, 75.0]}]},
		"UISP line, a 150 m run": {"uplink": "gen_fiber_ont", "prefer": "uisp", "base_pos": [0.0, 0.0],
			"things": [{"kind": "server", "pos": [150.0, 0.0]}, {"kind": "camera"}]},
	}
	for name in cases:
		var p := NetAuto.propose(cases[name])
		var d := NetSolve.solve(p["spec"])
		print("== %s" % name)
		for dv in p["spec"]["devices"]:
			var pw: Dictionary = d["devices"][dv["uid"]]["power"]
			print("  %-4s %-34s power %-10s %s" % [dv["uid"], dv["label"], pw.get("via", ""), pw.get("source", "")])
		for r in p["reasons"]:
			print("  - " + str(r))
		print("  %s, %s/day, $%d" % [UiText.num(d["totals"]["w_typ"], "W"), UiText.num(d["totals"]["kwh_day"] * 1000.0, "Wh"), int(d["totals"]["usd"])])
		for c in d["checks"]:
			print("  [%s] %s" % [c["level"], c["text"]])
	quit(0)
