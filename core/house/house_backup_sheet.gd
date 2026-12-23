class_name HouseBackupSheet
extends RefCounted
## The sheet to take to an electrician (F-061 P8, plans/HOME_BACKUP_POWER_PLAN.md): the panel's
## directory, what must stay on, the loads, the generator or battery size with the arithmetic,
## the inlet and cord, where things stand, every placement warning, the outage test's results
## and the questions only an electrician can answer. Markdown and HTML.
##
## Pure text out. It reads ONLY the keys below, never a place: no address, coordinates, world
## name, owner name or map data reaches it. Callers pass exactly this:
##   svc        HouseBackupParts.of(doc)
##   spec       GraphHousePower.build(...)["spec"] (circuits with their loads)
##   rows       LoadCenter breakers [{space, poles, amps, label, circuit, backup, role}]
##   rows_src   "typed" | "sample" | "auto" (the directory's own source)
##   checks     HouseBackupCheck.run(doc) issues [{level, text, why, src}]
##   distances  [{what, m, src}] (generator to the nearest opening, cord span, ...)
##   results    HouseOutageTest.run_all(...) (optional)
##   test       {week, outage_h, outage_from_h, refuel, react_h} words for the test (optional)
## Every number carries its source: (typed), (sample) or (estimate).

const M_FT := 3.28084
const L_PER_GAL := 3.785411784
const RUN_MARGIN := 1.25          ## a generator sized 25 % over the running load [E]

const ASK := [
	"Which transfer method is allowed here: an interlock kit, a manual transfer switch or an automatic one.",
	"Whether a listed interlock kit exists for this make and model of panel.",
	"Whether this work needs a permit and an inspection.",
	"Whether the generator's neutral must be bonded or floating for the transfer method chosen.",
	"A load calculation for the circuits to keep on, and the generator or battery size it gives.",
	"Where the pad and the inlet may go (distances from doors, windows, vents and the property line).",
	"For a standby unit: whether the gas line and meter are big enough for the generator and the furnace together.",
	"Carbon monoxide alarms: where they are needed on each floor and near sleeping areas.",
	"The optional standby systems article of the electrical code: check the edition in force here.",
]


static func _tag(src: String) -> String:
	match src:
		"typed":
			return "(typed)"
		"sample":
			return "(sample)"
	return "(estimate)"


static func _src_of(d: Dictionary) -> String:
	var s := str(d.get("source", ""))
	return s if s in ["typed", "sample"] else "estimate"


static func _w(w: float) -> String:
	return "%s W" % UiText.thousands(int(round(w))) if w < 10000.0 else "%.1f kW" % (w / 1000.0)


static func _m_ft(m: float) -> String:
	return "%.1f m (%d ft)" % [m, int(round(m * M_FT))]


## {markdown, html}.
static func build(input: Dictionary) -> Dictionary:
	var md := markdown(input)
	return {"markdown": md, "html": html_of(md)}


static func markdown(input: Dictionary) -> String:
	var svc: Dictionary = input.get("svc", {}) as Dictionary
	var spec: Dictionary = HousePowerModel.resolve_spec(input.get("spec", {}) as Dictionary)
	var rows: Array = input.get("rows", []) as Array
	var rows_src := str(input.get("rows_src", "auto"))
	var L: PackedStringArray = []
	L.append("# Backup power for this house")
	L.append("")
	L.append("A worksheet to talk through with a licensed electrician. Every number says where it came from: "
		+ "**(typed)** was entered from the real house, **(sample)** is a made-up starting value, "
		+ "**(estimate)** is the game's own guess. Nothing here is a design or a code check.")
	L.append("")
	# --- 1. the panel directory
	L.append("## Panel directory %s" % _tag(rows_src))
	L.append("")
	L.append("| Space | Breaker | Circuit | Keep on |")
	L.append("|---|---|---|---|")
	var label_of := {}
	var keep: Array = []
	for b: Dictionary in rows:
		var role := str(b.get("role", "branch"))
		var lbl := str(b.get("label", ""))
		var cid := str(b.get("circuit", ""))
		if cid != "":
			label_of[cid] = lbl
		var sp := int(b.get("space", 0))
		var spaces := str(sp) if int(b.get("poles", 1)) < 2 else "%d, %d" % [sp, sp + 2]
		var brk := "%d A %s" % [int(round(float(b.get("amps", 15.0)))), "2-pole" if int(b.get("poles", 1)) >= 2 else "1-pole"]
		if role == "main":
			brk += " main"
		var on := "yes" if bool(b.get("backup", false)) else ""
		if bool(b.get("backup", false)):
			keep.append(lbl if lbl != "" else cid)
		L.append("| %s | %s | %s | %s |" % [spaces, brk, _cell(lbl if lbl != "" else "(no name)"), on])
	L.append("")
	L.append("**Must stay on:** %s" % (", ".join(keep) if not keep.is_empty() else "none marked yet: mark them in the panel directory"))
	L.append("")
	# --- 2. the loads
	L.append("## Loads (estimate)")
	L.append("")
	L.append("From each circuit's appliances as the game rates them; measure the real ones if you can.")
	L.append("")
	L.append("| Circuit | Breaker | Running | Starting | Keep on |")
	L.append("|---|---|---|---|---|")
	var run_keep := 0.0
	var run_all := 0.0
	var surge_keep := 0.0
	var surge_all := 0.0
	var furn: Dictionary = spec.get("furnace", {}) as Dictionary
	var furn_c := str(furn.get("circuit", ""))
	for c: Dictionary in spec["circuits"]:
		var cid := str(c["id"])
		var run_w := 0.0
		var big_extra := 0.0
		for ld: Dictionary in c.get("loads", []):
			var lw := HousePowerModel.load_w(ld, 12.0, true)
			run_w += float(lw[0])
			big_extra = maxf(big_extra, float(lw[2]))
		if cid == furn_c and not furn.is_empty():
			run_w += float(furn.get("run_w", 600.0))
			big_extra = maxf(big_extra, float(furn.get("run_w", 600.0)) * (float(furn.get("surge_x", 3.0)) - 1.0))
		var backed := bool(c.get("backup", false))
		run_all += run_w
		surge_all = maxf(surge_all, big_extra)
		if backed:
			run_keep += run_w
			surge_keep = maxf(surge_keep, big_extra)
		var name := str(label_of.get(cid, cid))
		L.append("| %s | %d A | %s | %s | %s |" % [_cell(name), int(round(float(c.get("amps", 15.0)))), _w(run_w),
			_w(run_w + big_extra), "yes" if backed else ""])
	L.append("")
	# --- 3. sizes, with the arithmetic
	L.append("## Sizing (estimate)")
	L.append("")
	var any_keep := not keep.is_empty() and run_keep > 0.0
	var base_run := run_keep if any_keep else run_all
	var base_surge := surge_keep if any_keep else surge_all
	var which := "the circuits to keep on" if any_keep else "every circuit (none is marked to keep on)"
	L.append("- Running load of %s: **%s**." % [which, _w(base_run)])
	L.append("- Largest single motor start on them: **%s** more for a moment." % _w(base_surge))
	L.append("- A generator for them: at least %s × %.2f = **%s running**, and %s + %s = **%s starting**."
		% [_w(base_run), RUN_MARGIN, _w(base_run * RUN_MARGIN), _w(base_run), _w(base_surge), _w(base_run + base_surge)])
	var g: Dictionary = svc.get("generator", {}) as Dictionary
	if not g.is_empty():
		var gs := _tag(_src_of(g))
		L.append("- The generator in the plan: %s running, %s starting, %s, %.0f L tank (%.1f US gal) %s."
			% [_w(float(g.get("run_w", 7000.0))), _w(float(g.get("surge_w", 8750.0))), str(g.get("fuel", "gasoline")).replace("_", " "),
				float(g.get("tank_l", 25.0)), float(g.get("tank_l", 25.0)) / L_PER_GAL, gs])
	var bt: Dictionary = svc.get("battery", {}) as Dictionary
	var day_kwh := base_run * 24.0 / 1000.0
	var floor := float(bt.get("floor", 0.1))
	L.append("- A battery to carry them for 24 h: %s × 24 h = %.1f kWh, ÷ %.2f (what a battery gives back) ÷ %.2f (kept in reserve) = **%.1f kWh**."
		% [_w(base_run), day_kwh, HousePowerModel.BAT_EFF, 1.0 - floor, day_kwh / HousePowerModel.BAT_EFF / maxf(1.0 - floor, 0.05)])
	L.append("- The furnace: blower %s %s, burning %s Btu/h at %d %% (rated on its nameplate)."
		% [_w(float((svc.get("furnace", {}) as Dictionary).get("run_w", 600.0))), _tag(_src_of(svc.get("furnace", {}) as Dictionary)),
			UiText.thousands(int(round(float((svc.get("furnace", {}) as Dictionary).get("input_btuh", 60000.0))))),
			int(round(float((svc.get("furnace", {}) as Dictionary).get("efficiency", 0.8)) * 100.0))])
	L.append("")
	# --- 4. inlet and cord
	var tr: Dictionary = svc.get("transfer", {}) as Dictionary
	L.append("## Inlet, cord and switch")
	L.append("")
	var amps := float(tr.get("amps", 30.0))
	L.append("- Transfer equipment: %s, %d A %s." % [_kind_words(str(tr.get("kind", "none"))), int(round(amps)), _tag(_src_of(tr))])
	L.append("- Inlet: 240 V, %d A, so at most %s from the generator through it." % [int(round(amps)), _w(amps * 240.0)])
	if not g.is_empty() and str(g.get("mount", "portable")) == "portable":
		L.append("- Cord: %s %s." % [_m_ft(float(g.get("cord_m", 9.1))), _tag(_src_of(g))])
	L.append("")
	# --- 5. where things stand
	var dist: Array = input.get("distances", []) as Array
	if not dist.is_empty():
		L.append("## Where things stand (estimate, from the model of the house)")
		L.append("")
		for d: Dictionary in dist:
			L.append("- %s: %s" % [str(d.get("what", "")), _m_ft(float(d.get("m", 0.0)))])
		L.append("")
	# --- 6. placement warnings
	var checks: Array = input.get("checks", []) as Array
	L.append("## Placement warnings")
	L.append("")
	if checks.is_empty():
		L.append("None found in the model. Have the electrician check the real site.")
	for ch: Dictionary in checks:
		var lv := {"bad": "Must fix", "warn": "Check", "info": "Note"}.get(str(ch.get("level", "")), "Note") as String
		var line := "- **%s:** %s" % [lv, str(ch.get("text", ""))]
		if str(ch.get("why", "")) != "":
			line += " %s" % str(ch.get("why", ""))
		if str(ch.get("src", "")) != "":
			line += " (%s)" % str(ch.get("src", ""))
		L.append(line)
	L.append("")
	# --- 7. the outage test
	var results: Array = input.get("results", []) as Array
	if not results.is_empty():
		var tw: Dictionary = input.get("test", {}) as Dictionary
		L.append("## Outage test (estimate)")
		L.append("")
		L.append("The same %s, with the power out for %d h. How fast the house cools is %s."
			% [str(tw.get("week", "cold week")), int(round(float(tw.get("outage_h", 72.0)))),
				"measured" if str(tw.get("thermal_src", "estimate")) == "test" else "an estimate, so the lowest temperature is a range"])
		L.append("")
		L.append("| | Lowest inside | Below 15 °C | Longest without heat | Fuel | Overloads |")
		L.append("|---|---|---|---|---|---|")
		for r: Dictionary in results:
			var mr: Array = r.get("min_range", []) as Array
			var low := _c_f(float(r["min_c"]))
			if mr.size() == 3 and absf(float(mr[0]) - float(mr[2])) > 0.2:
				low = "%s (%.1f to %.1f °C)" % [low, float(mr[0]), float(mr[2])]
			var fuel := "" if str(r.get("alternate", "")) != "generator" else "%.1f L (%.1f gal), %d refuels" % [float(r["fuel_l"]), float(r["fuel_gal"]), int(r["refuels"])]
			L.append("| %s | %s | %.1f h | %.1f h | %s | %d |" % [_cell(str(r["label"])), low, float(r["below15_h"]),
				float(r["no_heat_h"]), fuel, (r["overloads"] as Array).size()])
		L.append("")
		for r: Dictionary in results:
			L.append("- **%s.** %s %s" % [str(r["label"]), str(r.get("limits", "")), str(r.get("behaviour", ""))])
		L.append("")
	# --- 8. questions
	L.append("## Ask your electrician")
	L.append("")
	for q: String in ASK:
		L.append("- %s" % q)
	L.append("")
	return "\n".join(L)


static func _c_f(c: float) -> String:
	return "%.1f °C (%d °F)" % [c, int(round(c * 9.0 / 5.0 + 32.0))]


static func _cell(s: String) -> String:
	return s.replace("|", "/").replace("\n", " ")


static func _kind_words(kind: String) -> String:
	return str({"none": "none yet", "interlock": "an interlock kit on the panel", "manual": "a manual transfer switch",
		"automatic": "an automatic transfer switch", "backup_panel": "a battery's backup panel"}.get(kind, kind))


## The markdown as a small stand-alone HTML page (headings, lists, tables, bold).
static func html_of(md: String) -> String:
	var out: PackedStringArray = []
	out.append("<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>Backup power for this house</title>")
	out.append("<style>body{font-family:sans-serif;max-width:52em;margin:2em auto;line-height:1.4}"
		+ "table{border-collapse:collapse;margin:0.5em 0}td,th{border:1px solid #999;padding:0.2em 0.5em;text-align:left}"
		+ "th{background:#eee}</style></head><body>")
	var in_list := false
	var in_table := false
	var head_row := false
	for raw: String in md.split("\n"):
		var line := raw
		if line.begins_with("|"):
			if in_list:
				out.append("</ul>")
				in_list = false
			if line.begins_with("|---"):
				continue
			if not in_table:
				out.append("<table>")
				in_table = true
				head_row = true
			var cells := line.substr(1, line.length() - 2).split("|")
			var tag := "th" if head_row else "td"
			var tr := "<tr>"
			for c: String in cells:
				tr += "<%s>%s</%s>" % [tag, _inline(c.strip_edges()), tag]
			out.append(tr + "</tr>")
			head_row = false
			continue
		if in_table:
			out.append("</table>")
			in_table = false
		if line.begins_with("- "):
			if not in_list:
				out.append("<ul>")
				in_list = true
			out.append("<li>%s</li>" % _inline(line.substr(2)))
			continue
		if in_list:
			out.append("</ul>")
			in_list = false
		if line.begins_with("## "):
			out.append("<h2>%s</h2>" % _inline(line.substr(3)))
		elif line.begins_with("# "):
			out.append("<h1>%s</h1>" % _inline(line.substr(2)))
		elif line.strip_edges() != "":
			out.append("<p>%s</p>" % _inline(line))
	if in_list:
		out.append("</ul>")
	if in_table:
		out.append("</table>")
	out.append("</body></html>")
	return "\n".join(out)


static func _inline(s: String) -> String:
	var t := s.xml_escape()
	var rx := RegEx.create_from_string("\\*\\*(.+?)\\*\\*")
	return rx.sub(t, "<b>$1</b>", true)
