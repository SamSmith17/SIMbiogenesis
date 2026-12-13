extends SceneTree

## Every library preset and builtin recipe closes its mass and elements
## (resource composition plan Phase 3): PresetBalance judges each at its
## listed rates with its own air mode and retained elements, and every row
## must be ok, an estimate, a source, a sink or runtime (rates set live).
## A preset that cannot close with one make-up per kind is listed in
## EXCEPTIONS with the reason; per-tank make-up (Phase 10) is what fixes it.
## Offline:
##   Godot --headless --path . --script core/composition/preset_balance_selftest.gd
## Carries EXPECTED_CHECKS.

const EXCEPTIONS := PresetBalance.EXCEPTIONS
const EXPECTED_CHECKS := 18

var _checks := 0
var _fails := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if cond:
		print("  ok   ", name)
	else:
		_fails += 1
		print("  FAIL ", name, ("  (" + detail + ")") if not detail.is_empty() else "")


## F-053 slice 4: the sunlit algae panels and the clover and Azolla beds.
func _test_f053_slice4(labels: Dictionary) -> void:
	var names := ["Chlorella Photobioreactor Panel (10 m²)", "Spirulina Raceway Panel (10 m²)", "Clover Ley (50 m²)", "Azolla Pond (10 m²)"]
	var bad: PackedStringArray = []
	for nm in names:
		if not labels.has(nm):
			bad.append("%s missing" % nm)
			continue
		var v := str((labels[nm] as Dictionary)["verdict"])
		if not PresetBalance.acceptable(v) or EXCEPTIONS.has(nm):
			bad.append("%s %s%s" % [nm, v, " (excepted)" if EXCEPTIONS.has(nm) else ""])
	_check("the four sunlit / N-fixing presets close outright (no exception)", bad.is_empty(), ", ".join(bad))
	# The panels take CO2 and give O2 (mb air: + = given off), per kg of food out.
	var air_ok := true
	var o2_txt := ""
	for nm2 in names.slice(0, 2):
		var ag: Dictionary = ((labels.get(nm2, {}) as Dictionary).get("mb", {}) as Dictionary).get("air", {})
		if not (float(ag.get("CO2", 0.0)) < 0.0 and float(ag.get("O2", 0.0)) > 0.0):
			air_ok = false
		var dm := 0.0
		for o in ((labels.get(nm2, {}) as Dictionary).get("outs", []) as Array):
			dm += float((o as Dictionary)["rate"]) * (1.0 - float(MakeUp.of_kind(str((o as Dictionary)["kind"]))["water"]))
		o2_txt += "%.3f " % (float(ag.get("O2", 0.0)) / maxf(dm, 1e-9))
	_check("the algae panels take CO2 from the air and give O2", air_ok)
	# Chisti 2007 (Biotechnol. Adv. 25:294): 1.83 kg CO2 per kg of algal dry matter -> 1.83 x 32/44 = 1.331 kg O2.
	var chisti := 1.83 * 32.0 / 44.0
	var o2_ok := true
	for tok in o2_txt.strip_edges().split(" "):
		if absf(float(tok) / chisti - 1.0) > 0.15:
			o2_ok = false
	_check("O2 per kg of algal dry matter is within 15 %% of Chisti's %.3f kg (derived per kg DM: %s)" % [chisti, o2_txt.strip_edges()], o2_ok)
	var n2_ok := true
	for nm3 in names.slice(2, 4):
		var ag2: Dictionary = ((labels.get(nm3, {}) as Dictionary).get("mb", {}) as Dictionary).get("air", {})
		if not (float(ag2.get("N2", 0.0)) < 0.0):
			n2_ok = false
	var gp: Dictionary = ((labels.get("Garden Plot (50 m²)", {}) as Dictionary).get("mb", {}) as Dictionary).get("air", {})
	_check("clover and Azolla take N2 IN from the air (a Garden Plot gives N2 off)", n2_ok and float(gp.get("N2", 0.0)) > 0.0, str(gp))
	var forbidden: PackedStringArray = []
	for lbl in labels.keys():
		var low := str(lbl).to_lower()
		for w in ["sabatier", "electroly", "candle", "lamp cultivator"]:
			if low.contains(w):
				forbidden.append(str(lbl))
	_check("no Sabatier, electrolysis, oxygen-candle or lamp-cultivator preset exists yet", forbidden.is_empty(), ", ".join(forbidden))


func _initialize() -> void:
	var rows := PresetBalance.rows()
	var bad: PackedStringArray = []
	var excepted: PackedStringArray = []
	var by_verdict: Dictionary = {}
	var labels: Dictionary = {}
	for r in rows:
		var rd: Dictionary = r
		var v := str(rd["verdict"])
		by_verdict[v] = int(by_verdict.get(v, 0)) + 1
		labels[str(rd["label"])] = rd
		if PresetBalance.acceptable(v):
			continue
		if EXCEPTIONS.has(str(rd["label"])):
			excepted.append(str(rd["label"]))
			continue
		var mb: Dictionary = rd["mb"]
		bad.append("%s: %s loses %s creates %s unknown %s mass %+.0f %%" % [str(rd["label"]), v,
			mb["loses"], mb["creates"], mb["unknown"], float(mb["mass_rel"]) * 100.0])
	_check("every preset and recipe closes (or is source / sink / runtime)", bad.is_empty(), "\n    ".join(bad))
	var stale: PackedStringArray = []
	for k in EXCEPTIONS.keys():
		if not excepted.has(str(k)):
			stale.append(str(k))
	_check("every listed exception still needs to be one", stale.is_empty(), ", ".join(stale))
	_check("no preset names a kind without a make-up", int(by_verdict.get("unknown", 0)) == 0)
	_check("the audit covers the library (≥ 50 rows)", rows.size() >= 50, "%d rows %s" % [rows.size(), by_verdict])
	# Spot checks: the air side is where the missing elements went.
	var person: Dictionary = labels.get("Population", {})
	var pg: Dictionary = (person.get("mb", {}) as Dictionary).get("air", {})
	_check("people breathe out CO2 and take in O2", float(pg.get("CO2", 0.0)) > 0.0 and float(pg.get("O2", 0.0)) < 0.0, str(pg))
	var bed: Dictionary = labels.get("Greenhouse Grow Bed", {})
	var bg: Dictionary = (bed.get("mb", {}) as Dictionary).get("air", {})
	_check("a grow bed takes CO2 from the air", float(bg.get("CO2", 0.0)) < 0.0, str(bg))
	var sheet: Dictionary = labels.get("recipe: 15 mm Recycled Sheet", {})
	_check("a 15 mm sheet weighs what its 13.5 kg of flake did",
		absf(float((sheet.get("mb", {"mass_rel": 1.0}) as Dictionary)["mass_rel"])) <= 0.05, str(sheet.get("verdict", "")))
	# F-053 slice 1: struvite, salicornia, crystallizer.
	var f053_bad: PackedStringArray = []
	for nm in ["Struvite Settler (urine)", "Struvite Settler (digestate)", "Salicornia Bed (50 m², brine + reclaimed water)",
			"Salicornia Bed (50 m², seawater)", "Solar Crystallizer (covered pan)", "Magnesia Delivery"]:
		if not labels.has(nm):
			f053_bad.append("%s missing" % nm)
			continue
		var fv := str((labels[nm] as Dictionary)["verdict"])
		if not PresetBalance.acceptable(fv) and not EXCEPTIONS.has(nm):
			f053_bad.append("%s %s" % [nm, fv])
	_check("the struvite, salicornia and crystallizer presets all close", f053_bad.is_empty(), ", ".join(f053_bad))
	var filt: Dictionary = labels.get("Digestate Nitrification Filter", {})
	var fmb: Dictionary = filt.get("mb", {})
	var f_in := float(((fmb.get("in", {}) as Dictionary).get("elements", {}) as Dictionary).get("N", 0.0))
	var f_out := float(((fmb.get("out", {}) as Dictionary).get("elements", {}) as Dictionary).get("N", 0.0))
	_check("the nitrification filter oxidizes (NH3 off the air side), losing at most 10 % of its N",
		f_in > 0.0 and (f_in - f_out) / f_in <= 0.10 and (f_in - f_out) / f_in >= 0.0
		and float((fmb.get("air", {}) as Dictionary).get("NH3", 0.0)) > 0.0, "N in %s out %s air %s" % [f_in, f_out, fmb.get("air", {})])
	var sbed: Dictionary = (labels.get("Salicornia Bed (50 m², seawater)", {}) as Dictionary).get("mb", {})
	var sna_in := float(((sbed.get("in", {}) as Dictionary).get("elements", {}) as Dictionary).get("Na", 0.0))
	var sna_out := float(((sbed.get("out", {}) as Dictionary).get("elements", {}) as Dictionary).get("Na", 0.0))
	_check("a seawater bed takes in far more sodium than it passes on (Na is minor, so only reported)",
		sna_in > 0.0 and sna_out < sna_in * 0.1, "%s -> %s" % [sna_in, sna_out])
	# F-053 slice 2: the struvite dissolver and the char leach barrel.
	var f053b_bad: PackedStringArray = []
	for nm2 in ["Struvite Dissolver", "Char Leach Barrel"]:
		if not labels.has(nm2):
			f053b_bad.append("%s missing" % nm2)
			continue
		var fv2 := str((labels[nm2] as Dictionary)["verdict"])
		if not PresetBalance.acceptable(fv2) and not EXCEPTIONS.has(nm2):
			f053b_bad.append("%s %s" % [nm2, fv2])
	_check("the struvite dissolver and the char leach barrel both close (the barrel as a listed exception)", f053b_bad.is_empty(), ", ".join(f053b_bad))
	var dis: Dictionary = labels.get("Struvite Dissolver", {})
	var dmb: Dictionary = dis.get("mb", {})
	_check("the dissolver needs no exception: it closes outright, mass to 1e-6 and no element lost or made",
		PresetBalance.acceptable(str(dis.get("verdict", ""))) and not EXCEPTIONS.has("Struvite Dissolver")
		and absf(float(dmb.get("mass_rel", 1.0))) < 1e-6 and (dmb.get("loses", [1]) as Array).is_empty() and (dmb.get("creates", [1]) as Array).is_empty(),
		"%s %s" % [dis.get("verdict", ""), dmb.get("mass_rel", "")])
	var lbm: Dictionary = (labels.get("Char Leach Barrel", {}) as Dictionary).get("mb", {})
	_check("the leach barrel's mass closes (what is in comes out), only its elements need the exception",
		absf(float(lbm.get("mass_rel", 1.0))) < 1e-6, str(lbm.get("mass_rel", "")))
	_test_f053_slice4(labels)
	print("verdicts: ", by_verdict)
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: check count drifted — expected %d, ran %d (a runtime error aborted a test function?)" % [EXPECTED_CHECKS, _checks])
	if _fails == 0:
		print("PRESET BALANCE SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("PRESET BALANCE SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(0 if _fails == 0 else 1)
