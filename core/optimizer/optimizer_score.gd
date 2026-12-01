class_name OptimizerScore
extends RefCounted

## One number to minimise per simulated window (J, from OptimizerGoals'
## weights), hard constraints a candidate must keep, and the robust
## judgement over several windows.
##
## A window run = {id, holdout, energy (ExperimentScore.energy + resource
## totals), loads (ExperimentWorld.load_summary)}.
## Constraints (a candidate breaking one is INVALID, whatever its J):
##   - every critical load gets at least the energy it got as things are;
##   - no flexible load loses more than goals.flex_pct of its energy;
##   - the lowest battery stays above the goals' floor, or (with no floor
##     set) within SOC_SLACK_PTS of where it was.
## Keep only when: valid on every window, the mean J over the scored windows
## beats the baseline's by more than the tie tolerance (AbExperiment.compare's
## 0.5 %), no scored window is worse, and the hold-out window is not worse.
## Pure.

const SOC_SLACK_PTS := 2.0
const TIE_PCT := 0.5


static func objective(en: Dictionary, goals: Dictionary) -> float:
	var w: Dictionary = goals.get("weights", OptimizerGoals.WEIGHTS["balanced"])
	var j := 0.0
	for k in ["unserved_kwh", "ac_off_h", "curtailed_kwh", "machine_down_h", "cycles"]:
		j += float(w.get(k, 0.0)) * maxf(_z(en.get(k, 0.0)), 0.0)
	var soc_min := _z(en.get("soc_min_pct", 100.0))
	j += float(w.get("soc_low_pts", 0.0)) * maxf(float(goals.get("soc_comfort_pct", 30.0)) - soc_min, 0.0)
	return j


## Why a candidate window breaks a constraint ([] = none), in words.
static func violations(base: Dictionary, cand: Dictionary, goals: Dictionary, roles: Dictionary) -> Array:
	var out: Array = []
	var bl: Dictionary = base.get("loads", {})
	var cl: Dictionary = cand.get("loads", {})
	var flex := float(goals.get("flex_pct", 10.0)) / 100.0
	for iid in bl.keys():
		var role := str(roles.get(iid, "flexible"))
		var b := float((bl[iid] as Dictionary).get("kwh", 0.0))
		var c := float((cl.get(iid, {}) as Dictionary).get("kwh", 0.0))
		var name := str((bl[iid] as Dictionary).get("name", iid))
		if role == "critical" and c < b * 0.99 - 0.01:
			out.append(I18n.f("{load} would get less power ({c} instead of {b}).", {"load": name,
				"c": UiText.num(c * 1000.0, "Wh"), "b": UiText.num(b * 1000.0, "Wh")}))
		elif role == "flexible" and c < b * (1.0 - flex) - 0.05:
			out.append(I18n.f("{load} would lose more than {pct} % of its energy.", {"load": name,
				"pct": "%d" % int(round(flex * 100.0))}))
	var bs := _z(base.get("energy", {}).get("soc_min_pct", 0.0))
	var cs := _z(cand.get("energy", {}).get("soc_min_pct", 0.0))
	var floor := float(goals.get("floor_pct", 0.0))
	if floor > 0.0:
		if cs < floor - 0.5 and cs < bs - 0.5:
			out.append(I18n.f("The battery would fall below {f} %.", {"f": "%d" % int(floor)}))
	elif cs < bs - SOC_SLACK_PTS:
		out.append(I18n.f("The battery would fall lower ({c} % instead of {b} %).",
			{"c": "%d" % int(round(cs)), "b": "%d" % int(round(bs))}))
	return out


## base / cand: [window run] in the same order. Returns {keep, valid,
## j_base, j_cand (means over scored windows), gain_pct, per_window:
## [{id, holdout, j_base, j_cand, why}], reasons: [words]}.
static func judge(base: Array, cand: Array, goals: Dictionary, roles: Dictionary) -> Dictionary:
	var per: Array = []
	var reasons: Array = []
	var sb := 0.0
	var sc := 0.0
	var n := 0
	var valid := true
	var worse := false
	for i in mini(base.size(), cand.size()):
		var b: Dictionary = base[i]
		var c: Dictionary = cand[i]
		var jb := objective(b.get("energy", {}), goals)
		var jc := objective(c.get("energy", {}), goals)
		var why := violations(b, c, goals, roles)
		if not why.is_empty():
			valid = false
			for w in why:
				if not (w in reasons):
					reasons.append(w)
		var tol := maxf(TIE_PCT / 100.0 * absf(jb), 0.01)
		if jc > jb + tol:
			worse = true
		if not bool(b.get("holdout", false)):
			sb += jb
			sc += jc
			n += 1
		per.append({"id": str(b.get("id", "")), "holdout": bool(b.get("holdout", false)),
			"j_base": jb, "j_cand": jc, "why": why})
	var mb := sb / maxf(float(n), 1.0)
	var mc := sc / maxf(float(n), 1.0)
	var tol_m := maxf(TIE_PCT / 100.0 * absf(mb), 0.01)
	var better := n > 0 and mc < mb - tol_m
	if valid and not better:
		reasons.append(I18n.t("No better than things as they are."))
	if valid and better and worse:
		reasons.append(I18n.t("Better on average but worse in one of the test weeks."))
	return {"keep": valid and better and not worse, "valid": valid, "j_base": mb, "j_cand": mc,
		"gain_pct": 100.0 * (mb - mc) / absf(mb) if absf(mb) > 1e-9 else 0.0,
		"per_window": per, "reasons": reasons}


static func _z(v: Variant) -> float:
	var f := float(v) if v != null else 0.0
	return 0.0 if is_nan(f) else f
