extends SceneTree

## What a crop asks of a nutrient solution (F-053 slice 2, NutrientMix): the
## solution's N:P:K shares, the crop's demand, Liebig's minimum and the
## limiting element. Pure, offline. Run `--import` first (a new class_name):
##   Godot --headless --path . --script core/composition/nutrient_mix_selftest.gd
## Carries EXPECTED_CHECKS (a runtime error aborts a test function while the
## suite still prints PASS).

const EXPECTED_CHECKS := 36

var _checks := 0
var _fails := 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("  FAIL ", name, ("  (" + detail + ")") if not detail.is_empty() else "")


func _initialize() -> void:
	_test_share()
	_test_demand()
	_test_factor()
	_test_plant_io()
	_test_slice4_presets()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: check count drifted — expected %d, ran %d (a runtime error aborted a test function?)" % [EXPECTED_CHECKS, _checks])
	if _fails == 0:
		print("NUTRIENT MIX SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("NUTRIENT MIX SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(0 if _fails == 0 else 1)


func _mu(n: float, p: float, k: float) -> Dictionary:
	return {"water": 0.0, "C": 0.0, "N": n, "P": p, "K": k}


func _sum(d: Dictionary) -> float:
	return float(d["N"]) + float(d["P"]) + float(d["K"])


func _test_share() -> void:
	var d := NutrientMix.default_share()
	# Urine's N:P:K = 4.0 : 0.33 : 1.0 (Vinnerås et al. 2006), as the npk component holds it.
	_check("default share sums to 1", absf(_sum(d) - 1.0) < 1e-12, str(d))
	_check("default share is the urine ratio 4.0 : 0.33 : 1.0",
		absf(float(d["N"]) / float(d["K"]) - 4.0) < 0.02 and absf(float(d["P"]) / float(d["K"]) - 0.33) < 0.01, str(d))
	_check("empty make-up reads as the default share", NutrientMix.share({}) == d)
	_check("a make-up with no N, P or K reads as the default share", NutrientMix.share({"water": 0.9, "C": 0.1}) == d)
	var s := NutrientMix.share(_mu(0.02, 0.06, 0.02))
	_check("share normalizes a make-up", absf(_sum(s) - 1.0) < 1e-12 and absf(float(s["P"]) - 0.6) < 1e-12, str(s))
	var kind := NutrientMix.share(MakeUp.of_kind("nutrients"))
	_check("the nutrients kind's own make-up is the default", absf(float(kind["N"]) - float(d["N"])) < 1e-12)
	_check("share ignores water and carbon", NutrientMix.share({"water": 0.9, "C": 0.5, "N": 0.01, "P": 0.01, "K": 0.02})["K"] == 0.5)


func _test_demand() -> void:
	var dflt := NutrientMix.demand_of({"nutrient_kg_per_kg": 0.02})
	var sh := NutrientMix.default_share()
	var same := true
	for e in NutrientMix.ELEMENTS:
		if absf(float(dflt[e]) - 0.02 * float(sh[e])) > 1e-15:
			same = false
	_check("demand defaults to nutrient_kg_per_kg × the npk shares", same, str(dflt))
	_check("demand's total is nutrient_kg_per_kg", absf(_sum(dflt) - 0.02) < 1e-15)
	var absent := NutrientMix.demand_of({})
	_check("a bed with no nutrient_kg_per_kg asks PlantGrowth's default",
		absf(_sum(absent) - PlantGrowth.DEFAULT_NUTRIENT_KG_PER_KG) < 1e-15, str(absent))
	var own := NutrientMix.demand_of({"nutrient_kg_per_kg": 0.02, "npk_demand": {"N": 0.01, "P": 0.004, "K": 0.016}})
	_check("npk_demand wins over the default shares", float(own["N"]) == 0.01 and float(own["P"]) == 0.004 and float(own["K"]) == 0.016, str(own))
	var fixed := NutrientMix.demand_of({"nutrient_kg_per_kg": 0.02, "n_fixed_share": 0.4})
	_check("n_fixed_share lowers N only", absf(float(fixed["N"]) - float(dflt["N"]) * 0.6) < 1e-15
		and float(fixed["P"]) == float(dflt["P"]) and float(fixed["K"]) == float(dflt["K"]), str(fixed))
	var fixed_own := NutrientMix.demand_of({"npk_demand": {"N": 0.01, "P": 0.004, "K": 0.016}, "n_fixed_share": 1.0})
	_check("a crop fixing all its N asks none (and a share above 1 is clamped)", float(fixed_own["N"]) == 0.0
		and float(NutrientMix.demand_of({"n_fixed_share": 7.0})["N"]) == 0.0)
	_check("a zero n_fixed_share is today's demand", NutrientMix.demand_of({"nutrient_kg_per_kg": 0.02, "n_fixed_share": 0.0}) == dflt)
	_check("has_own_demand is false for an old bed and true for the new keys",
		not NutrientMix.has_own_demand({"nutrient_kg_per_kg": 0.02}) and NutrientMix.has_own_demand({"n_fixed_share": 0.3})
		and NutrientMix.has_own_demand({"npk_demand": {"N": 1.0}}))


func _test_factor() -> void:
	var dem := NutrientMix.demand_of({"nutrient_kg_per_kg": 0.02})
	var sh := NutrientMix.default_share()
	var equal := _mu(sh["N"], sh["P"], sh["K"])
	_check("equal ratios give 1.0", NutrientMix.factor(equal, dem) == 1.0 and NutrientMix.limiting(equal, dem) == "",
		"%s %s" % [NutrientMix.factor(equal, dem), NutrientMix.limiting(equal, dem)])
	_check("the same ratios at another strength give 1.0 too", NutrientMix.factor(_mu(0.3 * float(sh["N"]), 0.3 * float(sh["P"]), 0.3 * float(sh["K"])), dem) > 1.0 - 1e-12)
	# P at half its demand share (the other two renormalized so the shares sum to 1).
	var p_half := _mu(float(sh["N"]), float(sh["P"]) * 0.5, float(sh["K"]))
	var t := _sum(p_half)
	var share_p := float(sh["P"]) * 0.5 / t
	_check("P at half its demand share: the factor is the P ratio, about 0.5",
		absf(NutrientMix.factor(p_half, dem) - share_p / float(sh["P"])) < 1e-12 and absf(NutrientMix.factor(p_half, dem) - 0.5) < 0.04,
		str(NutrientMix.factor(p_half, dem)))
	_check("it names P", NutrientMix.limiting(p_half, dem) == "P")
	# An exact 0.5: the share of P is half its demand share (the rest scaled to fit).
	var exact := _mu(float(sh["N"]) * (1.0 - float(sh["P"]) * 0.5) / (1.0 - float(sh["P"])),
		float(sh["P"]) * 0.5, float(sh["K"]) * (1.0 - float(sh["P"]) * 0.5) / (1.0 - float(sh["P"])))
	_check("P at exactly half its demand share gives exactly 0.5", absf(NutrientMix.factor(exact, dem) - 0.5) < 1e-12,
		str(NutrientMix.factor(exact, dem)))
	_check("empty make-up gives 1.0 and names nothing", NutrientMix.factor({}, dem) == 1.0 and NutrientMix.limiting({}, dem) == "")
	_check("no N, P or K in the solution reads as the default ratio (1.0)", NutrientMix.factor({"water": 1.0}, dem) == 1.0)
	_check("a solution with no P at all gives 0 and names P", NutrientMix.factor(_mu(0.5, 0.0, 0.5), dem) == 0.0
		and NutrientMix.limiting(_mu(0.5, 0.0, 0.5), dem) == "P")
	_check("a K-poor solution names K", NutrientMix.limiting(_mu(float(sh["N"]), float(sh["P"]), float(sh["K"]) * 0.2), dem) == "K")
	_check("an N-poor solution names N", NutrientMix.limiting(_mu(float(sh["N"]) * 0.1, float(sh["P"]), float(sh["K"])), dem) == "N")
	_check("the factor never passes 1 (a rich solution)", NutrientMix.factor(_mu(0.0, 1.0, 0.0), {"N": 0.0, "P": 1.0, "K": 0.0}) == 1.0)
	_check("an element the crop does not ask for cannot limit it",
		NutrientMix.factor(_mu(0.5, 0.0, 0.5), {"N": 0.01, "P": 0.0, "K": 0.01}) == 1.0)
	# The dissolver's job: P back into a P-poor mix moves the factor toward 1.
	var poor := _mu(0.008, 0.0004, 0.002)
	var topped := _mu(0.008, 0.0004 + 0.0006, 0.002)
	_check("adding phosphorus raises the factor", NutrientMix.factor(topped, dem) > NutrientMix.factor(poor, dem) + 0.3,
		"%.3f -> %.3f" % [NutrientMix.factor(poor, dem), NutrientMix.factor(topped, dem)])
	_check("n_fixed_share changes what limits (a crop that fixes N is not N-limited)",
		NutrientMix.limiting(_mu(float(sh["N"]) * 0.3, float(sh["P"]), float(sh["K"])), dem) == "N"
		and NutrientMix.factor(_mu(float(sh["N"]) * 0.3, float(sh["P"]), float(sh["K"])),
			NutrientMix.demand_of({"nutrient_kg_per_kg": 0.02, "n_fixed_share": 0.9})) > NutrientMix.factor(
			_mu(float(sh["N"]) * 0.3, float(sh["P"]), float(sh["K"])), dem))


func _test_plant_io() -> void:
	var old := MassBalance.plant_io({"nutrient_kg_per_kg": 0.02, "water_l_per_kg": 50.0})
	_check("plant_io: an old bed lists nutrients with no make-up, as before",
		not (old[0][1] as Dictionary).has("make_up") and absf(float((old[0][1] as Dictionary)["rate"]) - 0.02) < 1e-15)
	var fixer := MassBalance.plant_io({"nutrient_kg_per_kg": 0.02, "water_l_per_kg": 50.0, "n_fixed_share": 0.5})
	var nut: Dictionary = fixer[0][1]
	_check("plant_io: a bed with n_fixed_share lists a make-up and a lower rate", nut.has("make_up")
		and float(nut["rate"]) < 0.02 and absf(float((nut["make_up"] as Dictionary)["N"]) + float((nut["make_up"] as Dictionary)["P"])
		+ float((nut["make_up"] as Dictionary)["K"]) - 1.0) < 1e-12, str(nut))


## F-053 slice 4: what the four new presets ask of a nutrient bag. n_fixed_share
## still lowers N only; the algae are N-heavy; the existing cases above are unchanged.
func _test_slice4_presets() -> void:
	var clo: Dictionary = ComponentPresets.find_preset_by_label("Clover Ley (50 m²)").get("specs", {})
	var gar: Dictionary = ComponentPresets.find_preset_by_label("Garden Plot (50 m²)").get("specs", {})
	var azo: Dictionary = ComponentPresets.find_preset_by_label("Azolla Pond (10 m²)").get("specs", {})
	var chl: Dictionary = ComponentPresets.find_preset_by_label("Chlorella Photobioreactor Panel (10 m²)").get("specs", {})
	var spi: Dictionary = ComponentPresets.find_preset_by_label("Spirulina Raceway Panel (10 m²)").get("specs", {})
	var dc := NutrientMix.demand_of(clo)
	var dg := NutrientMix.demand_of(gar)
	_check("clover lowers N only: 25 % of the Garden Plot's N, the same P and K",
		absf(float(dc["N"]) - 0.25 * float(dg["N"])) < 1e-15 and float(dc["P"]) == float(dg["P"]) and float(dc["K"]) == float(dg["K"]), str(dc))
	_check("the Garden Plot's demand is today's (n_fixed_share 0): nutrient_kg_per_kg x the default share",
		absf(_sum(dg) - 0.02) < 1e-15 and not NutrientMix.has_own_demand(gar))
	var da := NutrientMix.demand_of(azo)
	_check("Azolla fixes 90 % of its N: what is asked is a tenth of the listed N, P and K as listed",
		absf(float(da["N"]) - 0.004) < 1e-15 and float(da["P"]) == 0.005 and float(da["K"]) == 0.02, str(da))
	var dch := NutrientMix.demand_of(chl)
	var dsp := NutrientMix.demand_of(spi)
	_check("the algae panels ask an N-heavy mix (N more than half) and their total is nutrient_kg_per_kg",
		float(dch["N"]) > 0.5 * _sum(dch) and float(dsp["N"]) > 0.5 * _sum(dsp)
		and absf(_sum(dch) - float(chl["nutrient_kg_per_kg"])) < 1e-9 and absf(_sum(dsp) - float(spi["nutrient_kg_per_kg"])) < 1e-9, "%s %s" % [dch, dsp])
	# On a urine-ratio bag the clover is not N-limited (its N need is a quarter) while the
	# algae, N-hungry and P-needing, are held by the bag's scarcest element.
	var urine := NutrientMix.default_share()
	var bag := _mu(float(urine["N"]), float(urine["P"]), float(urine["K"]))
	_check("on a urine-ratio bag the clover grows free of N, the algae are limited by P (the bag's P is scarcer than they ask)",
		NutrientMix.limiting(bag, dc) != "N" and NutrientMix.limiting(bag, dch) == "P" and NutrientMix.factor(bag, dch) < 1.0,
		"%s / %s %.3f" % [NutrientMix.limiting(bag, dc), NutrientMix.limiting(bag, dch), NutrientMix.factor(bag, dch)])
