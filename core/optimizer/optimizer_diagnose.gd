class_name OptimizerDiagnose
extends RefCounted

## Weak spots of one simulated window, found by code (F-008 §3.1; F-012's
## "why" reads the same records). Input = a baseline window run:
## {id, series (ExperimentSeries), energy, resources (resource_summary),
## loads (load_summary), log (automation_log)}.
##
## Weak spot = {id, kind, window_id, t0_abs, t1_abs, severity 0..1, metric,
## value, unit, items: [graph ids], evidence: {...}, words, hint_tags}.
## Kinds: ac_off (all the outage in one record: hours a day, typical clock
## hours, the loads that wanted power), low_soc, curtailed, machine_down
## (blocked / starved, with the commonest reason), tank_empty (supply tanks
## only: a waste or output tank sitting empty is normal), rule_chatter.
## Sorted most severe first. Pure.

## Tanks whose running dry is a weak spot (others are wastes / outputs).
const SUPPLY_KINDS := ["water", "meal", "packaged_food", "gasoline", "diesel", "propane"]
const CHATTER_PER_DAY := 6
const MACHINE_DOWN_SHARE := 0.1


static func run(win: Dictionary) -> Array:
	var out: Array = []
	var s: ExperimentSeries = win.get("series", null)
	var en: Dictionary = win.get("energy", {})
	var wid := str(win.get("id", ""))
	if s == null or s.size() == 0:
		return out
	var t0 := s.start_abs
	var t1 := s.time_of(s.size() - 1) + s.step_h
	var span_h := maxf(t1 - t0, 1e-6)
	var days := span_h / 24.0
	var loads: Dictionary = win.get("loads", {})
	# --- AC off: one record, typical hours ---------------------------------------
	var off_h := float(en.get("ac_off_h", 0.0))
	if off_h > 0.05:
		var hours := PackedFloat64Array()
		hours.resize(24)
		var spans := 0
		var prev_on := true
		for i in s.size():
			var on := s.value("ac", i) >= 0.5
			if not on:
				hours[int(fposmod(s.time_of(i), 24.0)) % 24] += s.step_h
				if prev_on:
					spans += 1
			prev_on = on
		var wanted := _top_loads(loads, "wanted_h", 3)
		var names: Array = []
		for l in wanted:
			names.append(str(l["name"]))
		out.append(_spot(wid, "ac_off", t0, t1, clampf(off_h / span_h * 2.0, 0.0, 1.0), "ac_off_h", off_h, "h",
			_ids(wanted), {"spans": spans, "per_day_h": off_h / days, "hours": _busy_hours(hours),
				"unserved_kwh": float(en.get("unserved_kwh", 0.0)), "loads_on": wanted},
			I18n.f("The power is off about {h} a day ({spans} times over {span}), mostly {hours}. {loads}", {
				"h": UiText.duration(off_h / days), "spans": "%d" % spans, "span": UiText.duration(span_h),
				"hours": _hours_words(hours),
				"loads": "" if names.is_empty() else I18n.f("It cuts the {loads}.", {"loads": ", ".join(PackedStringArray(names))})}),
			["shed_at_low_battery", "shift_to_midday"]))
	# --- low battery (when it never cut out) --------------------------------------
	var soc_min := float(en.get("soc_min_pct", 100.0))
	if off_h <= 0.05 and soc_min < 30.0:
		out.append(_spot(wid, "low_soc", t0, t1, clampf((30.0 - soc_min) / 30.0, 0.0, 1.0), "soc_min_pct", soc_min, "%",
			_ids(_top_loads(loads, "kwh", 3)), {},
			I18n.f("The battery gets down to {pct} %.", {"pct": "%d" % int(round(soc_min))}), ["shed_at_low_battery"]))
	# --- wasted sun ------------------------------------------------------------------
	var curt := float(en.get("curtailed_kwh", 0.0))
	if curt > 0.5:
		var ch := PackedFloat64Array()
		ch.resize(24)
		var c_h := 0.0
		for i in s.size():
			if s.value("raw_kw", i) - s.value("solar_kw", i) > 0.05:
				ch[int(fposmod(s.time_of(i), 24.0)) % 24] += s.step_h
				c_h += s.step_h
		var made := maxf(float(en.get("raw_kwh", 0.0)), 1e-6)
		out.append(_spot(wid, "curtailed", t0, t1, clampf(curt / made, 0.0, 1.0), "curtailed_kwh", curt, "kWh", [],
			{"hours_total": c_h, "hours": _busy_hours(ch), "share": curt / made},
			I18n.f("{kwh} of sun goes unused ({pct} % of what the panels could make), mostly {hours}, because the battery is full.", {
				"kwh": UiText.num(curt * 1000.0, "Wh"), "pct": "%d" % int(round(100.0 * curt / made)), "hours": _hours_words(ch)}),
			["run_on_spare_sun"]))
	# --- machines ----------------------------------------------------------------------
	var res: Dictionary = win.get("resources", {})
	var machines: Dictionary = res.get("machines", {})
	for iid in machines.keys():
		var m: Dictionary = machines[iid]
		if str(m.get("kind", "")) == "habitat":
			continue
		var down := float(m.get("blocked_h", 0.0)) + float(m.get("starved_h", 0.0))
		if down < MACHINE_DOWN_SHARE * span_h:
			continue
		var why := _top_reason(m.get("reasons", {}))
		var starved := float(m.get("starved_h", 0.0)) > float(m.get("blocked_h", 0.0))
		out.append(_spot(wid, "machine_down", t0, t1, clampf(down / span_h, 0.0, 1.0) * 0.6, "machine_down_h", down, "h",
			[str(iid)], {"blocked_h": float(m.get("blocked_h", 0.0)), "starved_h": float(m.get("starved_h", 0.0)),
				"reason": why, "running_h": float(m.get("running_h", 0.0))},
			I18n.f("The {name} is {state} {h} of {span}{why}.", {"name": str(m.get("name", iid)),
				"state": I18n.t("starved") if starved else I18n.t("blocked"), "h": UiText.duration(down),
				"span": UiText.duration(span_h), "why": "" if why.is_empty() else " (%s)" % I18n.t(why)}),
			["feed_or_empty_machine"]))
	# --- supply tanks running dry ---------------------------------------------------
	var tanks: Dictionary = res.get("tanks", {})
	for iid in tanks.keys():
		var tk: Dictionary = tanks[iid]
		if not (str(tk.get("resource", "")) in SUPPLY_KINDS) or not bool(tk.get("feeds", false)):
			continue
		var eh := float(tk.get("empty_h", 0.0))
		if eh < 0.05 * span_h:
			continue
		out.append(_spot(wid, "tank_empty", t0, t1, clampf(eh / span_h, 0.0, 1.0) * 0.8, "tank_empty_h", eh, "h",
			[str(iid)], {"min_pct": float(tk.get("min_pct", 0.0))},
			(I18n.f("{name} is empty the whole {span}.", {"name": str(tk.get("name", iid)), "span": UiText.duration(span_h)})
				if eh >= 0.98 * span_h else I18n.f("{name} is empty {h} of {span}.", {"name": str(tk.get("name", iid)),
				"h": UiText.duration(eh), "span": UiText.duration(span_h)})), ["fill_tank"]))
	# --- rules that switch too often --------------------------------------------------
	var per_rule := {}
	for e in win.get("log", []):
		var k := "%s|%s" % [str(e.get("item_id", "")), str(e.get("alias", ""))]
		per_rule[k] = int(per_rule.get(k, 0)) + 1
	for k in per_rule.keys():
		var n := int(per_rule[k])
		if float(n) / days > CHATTER_PER_DAY:
			var bits := str(k).split("|")
			out.append(_spot(wid, "rule_chatter", t0, t1, clampf(float(n) / days / 48.0, 0.1, 0.6), "switches_per_day",
				float(n) / days, "", [bits[0]], {"switches": n},
				I18n.f("The rule \"{rule}\" switches {n} times a day.", {"rule": bits[1] if bits.size() > 1 else "?",
					"n": "%d" % int(round(float(n) / days))}), ["widen_band"]))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["severity"]) > float(b["severity"]))
	for i in out.size():
		out[i]["id"] = "ws_%d" % (i + 1)
	return out


static func _spot(wid: String, kind: String, t0: float, t1: float, sev: float, metric: String,
		value: float, unit: String, items: Array, evidence: Dictionary, words: String, tags: Array) -> Dictionary:
	return {"id": "", "kind": kind, "window_id": wid, "t0_abs": t0, "t1_abs": t1, "severity": sev,
		"metric": metric, "value": value, "unit": unit, "items": items, "evidence": evidence,
		"words": words.strip_edges(), "hint_tags": tags}


static func _top_loads(loads: Dictionary, key: String, n: int) -> Array:
	var rows: Array = []
	for iid in loads.keys():
		var l: Dictionary = loads[iid]
		if float(l.get(key, 0.0)) > 0.0:
			rows.append({"id": str(iid), "name": str(l.get("name", iid)), "value": float(l.get(key, 0.0)),
				"kwh": float(l.get("kwh", 0.0))})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["value"]) > float(b["value"]) if float(a["value"]) != float(b["value"]) else str(a["id"]) < str(b["id"]))
	return rows.slice(0, n)


static func _ids(rows: Array) -> Array:
	var out: Array = []
	for r in rows:
		out.append(str(r["id"]))
	return out


static func _top_reason(rs: Variant) -> String:
	var best := ""
	var bv := 0.0
	if rs is Dictionary:
		for k in (rs as Dictionary).keys():
			if float(rs[k]) > bv:
				bv = float(rs[k])
				best = str(k)
	return best


## Clock hours (0..23) that hold at least a fifth of the total, in order.
static func _busy_hours(hours: PackedFloat64Array) -> Array:
	var tot := 0.0
	var mx := 0.0
	for h in hours:
		tot += h
		mx = maxf(mx, h)
	var out: Array = []
	if tot <= 0.0:
		return out
	for i in 24:
		if hours[i] >= 0.2 * mx:
			out.append(i)
	return out


## "between 20:00 and 06:00" from the busy hours (the longest run, wrapping).
static func _hours_words(hours: PackedFloat64Array) -> String:
	var busy := _busy_hours(hours)
	if busy.is_empty():
		return ""
	if busy.size() >= 22:
		return I18n.t("round the clock")
	var on := {}
	for h in busy:
		on[int(h)] = true
	var best_start := int(busy[0])
	var best_len := 0
	for s in 24:
		if not on.has(s) or on.has((s + 23) % 24):
			continue
		var l := 0
		while l < 24 and on.has((s + l) % 24):
			l += 1
		if l > best_len:
			best_len = l
			best_start = s
	if best_len == 0:
		best_start = int(busy[0])
		best_len = 1
	return I18n.f("between {a} and {b}", {"a": "%02d:00" % best_start, "b": "%02d:00" % ((best_start + best_len) % 24)})
