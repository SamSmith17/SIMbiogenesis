class_name OptimizerGuard
extends RefCounted

## Checks an idea before it is simulated (and, later, before a local model's
## idea is even considered): a known template, a known target, numbers in
## range (snapped to their step, never silently clamped), bands that make
## sense, no more than MAX_RULES_PER_TARGET rules on one load, and the
## compiled rules surviving SimkitGuard.clean_automations (switch commands
## and delays only). A critical or padlocked load is never in the catalog,
## so it can never be a target.
## Returns {ok, errors: [words], cleaned: idea}. Pure.

const SimkitGuardScript := preload("res://core/simkit/simkit_guard.gd")


static func validate(idea: Dictionary, cat: Dictionary, graph: Dictionary = {}) -> Dictionary:
	var errors: Array = []
	var out := {"ok": false, "errors": errors, "cleaned": {}}
	if not (idea.get("params", {}) is Dictionary):
		errors.append(I18n.t("The idea has no settings."))
		return out
	var t := str(idea.get("template", ""))
	if not OptimizerVocab.TEMPLATES.has(t):
		errors.append(I18n.t("That kind of rule is not one the optimizer knows."))
		return out
	var by: Dictionary = cat.get("by_alias", {})
	var p: Dictionary = (idea["params"] as Dictionary).duplicate(true)
	var target := str(idea.get("target", ""))
	if t != "disable_rule":
		var tg: Dictionary = by.get(target, {})
		if tg.is_empty() or not target.begins_with("L"):
			errors.append(I18n.t("The load is not one the optimizer may switch (it may be locked or critical)."))
			return out
	# Numbers: present (optional ones excepted), finite, in range, on step.
	var spec: Dictionary = OptimizerVocab.TEMPLATES[t]
	const OPTIONAL := ["for_min", "off_below_w", "after", "before"]
	for k in spec.keys():
		if not p.has(k):
			if k in OPTIONAL:
				continue
			errors.append(I18n.f("Missing setting: {k}.", {"k": k}))
			continue
		var v: Variant = p[k]
		if not (v is float or v is int) or is_nan(float(v)) or is_inf(float(v)):
			errors.append(I18n.f("{k} is not a number.", {"k": k}))
			continue
		var r: Array = spec[k]
		if float(v) < float(r[0]) - 1e-6 or float(v) > float(r[1]) + 1e-6:
			errors.append(I18n.f("{k} is out of range.", {"k": k}))
			continue
		p[k] = OptimizerVocab.snap(t, k, float(v))
	if not errors.is_empty():
		return out
	match t:
		"time_window":
			if absf(float(p["on_at"]) - float(p["off_at"])) < 0.25:
				errors.append(I18n.t("It switches on and off at the same time."))
			var wd: Variant = p.get("weekdays", [])
			if not (wd is Array):
				errors.append(I18n.t("The days are not a list."))
			else:
				var clean_wd: Array = []
				for d in wd:
					if not (d is int or d is float) or int(d) < 0 or int(d) > 6:
						errors.append(I18n.t("A day is not 0 to 6."))
						break
					if not (int(d) in clean_wd):
						clean_wd.append(int(d))
				clean_wd.sort()
				p["weekdays"] = clean_wd
		"soc_shed":
			if float(p["on_above_pct"]) < float(p["off_below_pct"]) + 5.0:
				errors.append(I18n.t("Back on must be at least 5 % above switching off."))
		"solar_surplus":
			if p.has("off_below_w") and float(p["off_below_w"]) >= float(p["on_above_w"]):
				errors.append(I18n.t("Off must be below on."))
		"tank_band":
			var tk: Dictionary = by.get(str(p.get("tank", "")), {})
			if tk.is_empty() or not str(p.get("tank", "")).begins_with("T"):
				errors.append(I18n.t("That tank is not one the optimizer may read."))
			if not (str(p.get("direction", "")) in OptimizerVocab.DIRECTIONS):
				errors.append(I18n.t("Say whether the load fills the tank or draws from it."))
			if float(p["high_pct"]) < float(p["low_pct"]) + 5.0:
				errors.append(I18n.t("The high mark must be at least 5 % above the low mark."))
		"temp_gate":
			if float(p["off_below_c"]) > float(p["on_above_c"]) - 1.0:
				errors.append(I18n.t("Off must be at least 1 °C below on."))
			if p.has("after") and p.has("before") and absf(float(p["after"]) - float(p["before"])) < 0.25:
				errors.append(I18n.t("The time window is empty."))
		"disable_rule":
			var r: Dictionary = by.get(str(p.get("rule", "")), {})
			if r.is_empty() or not str(p.get("rule", "")).begins_with("R"):
				errors.append(I18n.t("That rule is not there."))
	if not errors.is_empty():
		return out
	var cleaned := {"template": t, "target": target, "params": p, "why": str(idea.get("why", "")).left(160)}
	var compiled := OptimizerRule.compile(cleaned, cat)
	if t != "disable_rule":
		if compiled.is_empty():
			errors.append(I18n.t("The rule could not be built."))
			return out
		# No more than MAX_RULES_PER_TARGET on one load.
		var have := 0
		var tid := str((by[target] as Dictionary)["id"])
		for it in graph.get("items", []):
			if it is Dictionary and str(it.get("id", "")) == tid:
				have = ((it.get("specs", {}) as Dictionary).get("graph_automations", []) as Array).size()
		if have + compiled.size() > OptimizerVocab.MAX_RULES_PER_TARGET:
			errors.append(I18n.t("That load already has too many rules."))
			return out
		var specs: Array = []
		for c in compiled:
			specs.append(c["spec"])
		var safe: Array = SimkitGuardScript.clean_automations(specs)
		for i in specs.size():
			if (safe[i]["actions"] as Array).size() != ((specs[i] as Dictionary)["actions"] as Array).size():
				errors.append(I18n.t("The rule does something the optimizer may not do."))
				return out
	out["ok"] = true
	out["cleaned"] = cleaned
	return out
