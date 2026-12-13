class_name EnduranceText
extends RefCounted

## Player-facing words for the endurance grade (F-053 3b). Pure: it reads the
## ClosureMetrics dict (or a stored high-score entry) and returns I18n strings,
## so the dashboard, System Review, the challenge panels and the selftests say
## the same thing. A metrics dict or a record from before endurance existed has
## no `endurance_indefinite` key and reads "—": absent, never 0 days.

const DASH := "—"


static func has_grade(m: Dictionary) -> bool:
	return m.has("endurance_indefinite")


## "Runs 12.5 days on its own flows" / "Runs indefinitely on its own flows" / "—".
static func headline(m: Dictionary) -> String:
	if not has_grade(m):
		return DASH
	if bool(m["endurance_indefinite"]):
		# A graph with nothing that needs feeding has no endurance to claim.
		if m.has("endurance") and ((m["endurance"] as Dictionary).get("per_channel", {}) as Dictionary).is_empty():
			return DASH
		return I18n.t("Runs indefinitely on its own flows")
	return I18n.f("Runs {n} days on its own flows", {"n": days_str(float(m.get("endurance_days", 0.0)))})


## The channel that runs out first: "Limited by water", "" when nothing limits.
static func limiting_text(m: Dictionary) -> String:
	if not has_grade(m) or bool(m["endurance_indefinite"]):
		return ""
	var ch := str(m.get("endurance_limiting", ""))
	if ch.is_empty():
		return ""
	return I18n.f("Limited by {channel}", {"channel": channel_name(ch)})


## "est" while the bad-week weather is the engine's default, not this site's.
static func est_tag(m: Dictionary) -> String:
	return I18n.t("est") if has_grade(m) and bool(m.get("endurance_est", false)) else ""


## One line: headline, the limit and the est tag.
static func summary(m: Dictionary) -> String:
	var s := headline(m)
	var lim := limiting_text(m)
	if not lim.is_empty():
		s += " · " + lim
	var est := est_tag(m)
	if not est.is_empty():
		s += " (" + est + ")"
	return s


## A stored entry's endurance for a record line: "—", "indefinite" or "12.5 days".
static func record_text(entry: Dictionary) -> String:
	var r := EnduranceGrade.from_record(entry)
	if not bool(r["present"]):
		return DASH
	if bool(r["indefinite"]):
		return I18n.t("indefinite")
	return I18n.f("{n} days", {"n": days_str(float(r["days"]))})


## A record's line with its limiting channel, when stored.
static func record_line(entry: Dictionary) -> String:
	var t := record_text(entry)
	var r := EnduranceGrade.from_record(entry)
	var ch := str(entry.get("endurance_limiting", ""))
	if bool(r["present"]) and not bool(r["indefinite"]) and not ch.is_empty():
		t += " (" + channel_name(ch) + ")"
	return I18n.f("Endurance {value}", {"value": t})


static func channel_name(base: String) -> String:
	match base:
		"energy":
			return I18n.t("energy")
		"water":
			return I18n.t("water")
		"food":
			return I18n.t("food")
		"atmosphere":
			return I18n.t("air")
	return base


static func days_str(days: float) -> String:
	if not is_finite(days):
		return "∞"
	if days >= 100.0:
		return "%d" % int(round(days))
	if days >= 10.0:
		return "%.0f" % days
	return "%.1f" % days


## The atmosphere row of the detail list (only while a seal exists): O2 %, CO2 ppm
## of the worst seal. "" with no atmosphere channel.
static func atmosphere_row(m: Dictionary) -> String:
	var chs: Dictionary = m.get("channels", {}) as Dictionary
	if not chs.has("atmosphere"):
		return ""
	var a: Dictionary = chs["atmosphere"] as Dictionary
	return I18n.f("O₂ {o2} %  ·  CO₂ {co2} ppm", {"o2": "%.1f" % float(a.get("o2_pct", 0.0)),
		"co2": "%d" % int(round(float(a.get("co2_ppm", 0.0))))})


## The inputs of seal_lines from a seal compound's telemetry (what SealedAtmosphere
## writes as seal_*) and the metrics' grade. {} while the seal has never run.
## endurance_days is the shorter of the seal's O2 and CO2 channels (INF = not what
## limits the site), -1 when the metrics carry no grade.
static func seal_part(item: Dictionary, metrics: Dictionary) -> Dictionary:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	if not specs.has("seal_o2_pct"):
		return {}
	var seal := CabinAir.seal_spec(specs.get("sealed_atmosphere", {}))
	var part := {
		"o2_pct": float(specs["seal_o2_pct"]),
		"co2_ppm": float(specs.get("seal_co2_ppm", 0.0)),
		"o2_floor_pct": float(seal["o2_floor_pct"]),
		"co2_ceiling_ppm": float(seal["co2_ceiling_ppm"]),
		"leak_pct_day": float(seal["leak_frac_per_year"]) / 365.0 * 100.0,
		"endurance_days": -1.0,
	}
	if specs.has("seal_rh"):
		part["rh_pct"] = float(specs["seal_rh"]) * 100.0
	var per: Dictionary = (metrics.get("endurance", {}) as Dictionary).get("per_channel", {}) as Dictionary
	var sid := str(item.get("id", ""))
	var o2: Dictionary = per.get("atmosphere.o2@" + sid, {}) as Dictionary
	var co2: Dictionary = per.get("atmosphere.co2@" + sid, {}) as Dictionary
	if not o2.is_empty() or not co2.is_empty():
		part["endurance_days"] = minf(float(o2.get("days", INF)), float(co2.get("days", INF)))
	return part


## The Well Pump inspector's groundwater lines from ClosureMetrics._well_budget
## per hour ({output, recharge, drawdown}). `known`: a recharge is known (the
## well's own, or the site's facts); without it the wells count as fully
## renewable and the lines say so.
static func well_lines(budget: Dictionary, known: bool) -> Array:
	var lines: Array = []
	lines.append(I18n.f("All wells pump {v} L/h", {"v": "%.1f" % float(budget.get("output", 0.0))}))
	if not known:
		lines.append(I18n.t("Site recharge unknown: counted as fully renewable"))
		return lines
	lines.append(I18n.f("Recharge {v} L/h", {"v": "%.1f" % float(budget.get("recharge", 0.0))}))
	var d := float(budget.get("drawdown", 0.0))
	if d > 0.0:
		lines.append(I18n.f("Drawdown {v} L/h: the aquifer is used up, not renewed", {"v": "%.1f" % d}))
	else:
		lines.append(I18n.t("Within recharge: renewable"))
	return lines


## The seal inspector's lines: O2 %, CO2 ppm, RH, leak and the endurance the seal
## contributes. `part` is one ClosureMetrics `_seal_parts` record's fields
## ({o2_pct, co2_ppm, rh_pct, leak_pct_day, endurance_days (-1 = none)}).
static func seal_lines(part: Dictionary) -> Array:
	var lines: Array = []
	lines.append(I18n.f("O₂ {v} %  (floor {f} %)", {"v": "%.2f" % float(part.get("o2_pct", 0.0)),
		"f": "%.1f" % float(part.get("o2_floor_pct", 0.0))}))
	lines.append(I18n.f("CO₂ {v} ppm  (ceiling {c} ppm)", {"v": "%d" % int(round(float(part.get("co2_ppm", 0.0)))),
		"c": "%d" % int(round(float(part.get("co2_ceiling_ppm", 0.0))))}))
	if part.has("rh_pct"):
		lines.append(I18n.f("Humidity {v} % RH", {"v": "%d" % int(round(float(part["rh_pct"])))}))
	lines.append(I18n.f("Leak {v} % of the air a day", {"v": "%.2f" % float(part.get("leak_pct_day", 0.0))}))
	var d := float(part.get("endurance_days", -1.0))
	if d < 0.0:
		lines.append(I18n.f("Air lasts {v}", {"v": DASH}))
	elif not is_finite(d):
		lines.append(I18n.t("Air is not what limits it"))
	else:
		lines.append(I18n.f("Air lasts {v} days", {"v": days_str(d)}))
	return lines
