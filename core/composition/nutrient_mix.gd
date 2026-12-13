class_name NutrientMix
extends RefCounted

## What a crop asks of a nutrient solution, and how far a given solution
## meets it (F-053 slice 2, plans/BIOSPHERE_CLOSURE_PLAN.md Phase 2). Pure: no
## node, autoload or viewport; the flow engine's plant step calls it.
##
## A "make-up" is MakeUp's {water, C, N, P, K}; only N, P and K matter here.
## Amounts are float64 scalars in Dictionaries {N, P, K} (never a Vector).
##
##   share(mu)            {N, P, K} normalized to sum 1 from a make-up. An empty
##                        make-up, or one with no N, P or K, reads as the
##                        `nutrients` kind's own N:P:K (the urine ratio,
##                        4.0 : 0.33 : 1.0, Vinnerås et al. 2006).
##   demand_of(specs)     kg N, P, K per kg crop: specs.npk_demand when the bed
##                        has one, else nutrient_kg_per_kg × the kind's shares
##                        (today's numbers), less specs.n_fixed_share of the N
##                        (default 0: no N fixed by the crop).
##   factor(mu, demand)   Liebig's law of the minimum: the smallest of
##                        (share_e / demand share_e) over the elements the crop
##                        asks for, clamped to [0, 1]. Equal ratios give 1.0, an
##                        empty make-up gives 1.0 (nothing is known to limit).
##   limiting(mu, demand) "N" | "P" | "K" for the scarcest element, "" when
##                        none limits (factor is 1).
##
## The rule is deliberately plain: the bed draws well-mixed solution at its
## nominal kg (nothing selective is modelled), and its growth scales by
## `factor`. The surplus P and K stay in the bed (MassBalance.PLANT_RETAIN),
## the surplus N leaves as N2 (air mode "grow").

const ELEMENTS := ["N", "P", "K"]
## Below this factor the bed's display names the limiting element.
const SHOW_BELOW := 0.95
## A ratio this close to 1 is "equal" (no element limits).
const EPS := 1e-9


## The N:P:K the `nutrients` kind itself carries, normalized.
static func default_share() -> Dictionary:
	return _normalize(MakeUp.of_kind("nutrients"))


static func share(mu: Dictionary) -> Dictionary:
	var s := _normalize(mu)
	return s if not s.is_empty() else default_share()


## kg of N, P and K one kg of crop asks for.
static func demand_of(specs: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	var nd: Variant = specs.get("npk_demand", null)
	if nd is Dictionary and not (nd as Dictionary).is_empty():
		for e in ELEMENTS:
			out[e] = maxf(float((nd as Dictionary).get(e, 0.0)), 0.0)
	else:
		var total := PlantGrowth.nutrient_kg_per_kg_from_specs(specs)
		var sh := default_share()
		for e in ELEMENTS:
			out[e] = total * float(sh[e])
	var fixed := clampf(float(specs.get("n_fixed_share", 0.0)), 0.0, 1.0)
	out["N"] = float(out["N"]) - fixed * float(out["N"])
	return out


static func factor(mu: Dictionary, demand: Dictionary) -> float:
	return float(_assess(mu, demand)["factor"])


static func limiting(mu: Dictionary, demand: Dictionary) -> String:
	return str(_assess(mu, demand)["limiting"])


## Whether a bed's demand sets a ratio at all (npk_demand or n_fixed_share
## given): MassBalance.plant_io lists a make-up only then.
static func has_own_demand(specs: Dictionary) -> bool:
	var nd: Variant = specs.get("npk_demand", null)
	return (nd is Dictionary and not (nd as Dictionary).is_empty()) or float(specs.get("n_fixed_share", 0.0)) > 0.0


## {N, P, K} summing to 1, or {} when the make-up holds none of them.
static func _normalize(mu: Dictionary) -> Dictionary:
	var t := 0.0
	for e in ELEMENTS:
		t += maxf(float(mu.get(e, 0.0)), 0.0)
	if t <= MakeUp.EPS:
		return {}
	var out: Dictionary = {}
	for e in ELEMENTS:
		out[e] = maxf(float(mu.get(e, 0.0)), 0.0) / t
	return out


static func _assess(mu: Dictionary, demand: Dictionary) -> Dictionary:
	var d := _normalize(demand)
	if d.is_empty() or mu.is_empty():
		return {"factor": 1.0, "limiting": ""}
	var s := share(mu)
	var best := 1.0
	var who := ""
	for e in ELEMENTS:
		var need := float(d[e])
		if need <= 0.0:
			continue
		var r := float(s[e]) / need
		if r < best - EPS:
			best = r
			who = e
	return {"factor": clampf(best, 0.0, 1.0), "limiting": who}
