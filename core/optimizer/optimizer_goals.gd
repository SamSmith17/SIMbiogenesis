class_name OptimizerGoals
extends RefCounted

## What the optimizer is trying to do (F-008, plans/LOCAL_AI_OPTIMIZER_PLAN.md):
## weights per metric, how far a flexible load's energy may move, the
## battery floor no plan may breach, and each load's ROLE:
##   critical  — must get at least the energy it got as things are (fridge,
##               medical, comms); never a target;
##   flexible  — may be moved in time, its daily energy kept within
##               `flex_pct` of what it used;
##   sheddable — may be cut back as far as it helps.
## Pure. A goals dict travels in the world's optimizer file.

const ROLES := ["critical", "flexible", "sheddable"]
const PRESETS := ["cautious", "balanced", "bold"]
const PRESET_LABELS := {"cautious": "Cautious", "balanced": "Balanced", "bold": "Bold"}

## Name words that make a load critical by default (lower case, whole words).
const CRITICAL_WORDS := ["fridge", "freezer", "refrigerator", "medical", "oxygen",
	"cpap", "critical", "starlink", "router", "modem", "comms", "radio", "insulin"]

## Objective weights: the score is Σ weight × metric, lower is better.
## kWh of demand left unserved is the main cost; an hour with the AC off
## adds on top (people notice outages, not kWh); wasted sun counts a little
## (it is the room a plan has to work with); a low battery below
## `soc_comfort_pct` costs per point (headroom against a bad week).
const WEIGHTS := {
	"cautious": {"unserved_kwh": 10.0, "ac_off_h": 4.0, "curtailed_kwh": 0.2, "soc_low_pts": 1.0,
		"machine_down_h": 0.5, "cycles": 1.0},
	"balanced": {"unserved_kwh": 10.0, "ac_off_h": 2.0, "curtailed_kwh": 0.5, "soc_low_pts": 0.5,
		"machine_down_h": 0.5, "cycles": 0.5},
	"bold": {"unserved_kwh": 10.0, "ac_off_h": 1.0, "curtailed_kwh": 1.0, "soc_low_pts": 0.2,
		"machine_down_h": 1.0, "cycles": 0.2},
}
const FLEX_PCT := {"cautious": 5.0, "balanced": 10.0, "bold": 20.0}
const SOC_COMFORT := {"cautious": 40.0, "balanced": 30.0, "bold": 20.0}


static func defaults(preset: String = "balanced") -> Dictionary:
	var p := preset if preset in PRESETS else "balanced"
	return {"preset": p, "weights": (WEIGHTS[p] as Dictionary).duplicate(),
		"flex_pct": float(FLEX_PCT[p]), "soc_comfort_pct": float(SOC_COMFORT[p]),
		"floor_pct": 0.0, "roles": {}, "days": 3.0}


## Fill missing keys, clamp the rest. `roles` keeps only known roles.
static func normalized(g: Dictionary) -> Dictionary:
	var preset := str(g.get("preset", "balanced"))
	var out := defaults(preset)
	var w: Dictionary = out["weights"]
	var gw: Variant = g.get("weights", {})
	if gw is Dictionary:
		for k in w.keys():
			if (gw as Dictionary).has(k):
				w[k] = clampf(float(gw[k]), 0.0, 100.0)
	out["flex_pct"] = clampf(float(g.get("flex_pct", out["flex_pct"])), 0.0, 100.0)
	out["soc_comfort_pct"] = clampf(float(g.get("soc_comfort_pct", out["soc_comfort_pct"])), 0.0, 100.0)
	out["floor_pct"] = clampf(float(g.get("floor_pct", 0.0)), 0.0, 90.0)
	out["days"] = float(clampi(int(round(float(g.get("days", 3.0)))), 1, 7))
	var roles := {}
	var gr: Variant = g.get("roles", {})
	if gr is Dictionary:
		for k in (gr as Dictionary).keys():
			if str(gr[k]) in ROLES:
				roles[str(k)] = str(gr[k])
	out["roles"] = roles
	return out


## A preset over the player's roles (roles are theirs, never reset).
static func with_preset(g: Dictionary, preset: String) -> Dictionary:
	var out := defaults(preset)
	out["roles"] = (normalized(g)["roles"] as Dictionary).duplicate()
	out["days"] = normalized(g)["days"]
	return out


## The role of a graph item: the player's choice, else critical by name,
## else flexible.
static func role_of(goals: Dictionary, item: Dictionary) -> String:
	var iid := str(item.get("id", ""))
	var roles: Dictionary = goals.get("roles", {}) if goals.get("roles", {}) is Dictionary else {}
	if roles.has(iid):
		return str(roles[iid])
	return default_role(item)


static func default_role(item: Dictionary) -> String:
	var sp: Dictionary = item.get("specs", {}) if item.get("specs", {}) is Dictionary else {}
	var words := ("%s %s" % [str(sp.get("name", "")), str(sp.get("preset_label", ""))]).to_lower()
	for wd in words.replace("-", " ").replace("_", " ").replace("(", " ").replace(")", " ").split(" ", false):
		if wd in CRITICAL_WORDS:
			return "critical"
	return "flexible"
