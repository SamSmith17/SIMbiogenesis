class_name ToroidLabBom
extends RefCounted

## The toroid's bill of materials: every tube class with its cut length and
## bend, the stock it is cut from, the pipe fittings by kind, tension lines
## and their hardware, the canopy sheets and bolts, the panels and their
## wiring. Masses from ToroidLabMaterials. Pure.
##
## compute(design) → {rows: [{qty, unit, item, detail, kg}], mass_kg,
##   tube_m, stock_pieces, stock_m, waste_pct, fittings: {type: n},
##   cable_m, sheets, bolts, panels}


static func compute(d: Dictionary) -> Dictionary:
	var s: Dictionary = d["spec"]
	var units := str(s["fabrication"]["units"])
	var tube := ToroidLabMaterials.tube(str(s["tube"]["material"]))
	var od := float(tube["od_mm"])
	var frame: Dictionary = d["frame"]
	var rows: Array = []
	var mass := 0.0
	var tube_m := 0.0
	var cuts: Array = []
	# --- tubes -----------------------------------------------------------------
	for c in frame["classes"]:
		if str(c["kind"]) == "cable":
			continue
		var cnt := int(c["count"])
		var cut := float(c["cut_m"])
		var kg := cut * float(tube["kg_m"]) * cnt
		mass += kg
		tube_m += cut * cnt
		for i in cnt:
			cuts.append(cut)
		var bend := ""
		if float(c["bend_r_m"]) > 0.0:
			bend = I18n.f(", bend to R {bend_r_m} through {bend_deg} (chord {chord_m}, rise {rise_m})", {"bend_r_m": ToroidLabSpec.fmt_len(float(c["bend_r_m"]) * 1000.0, units), "bend_deg": ToroidLabSpec.fmt_deg(float(c["bend_deg"])), "chord_m": ToroidLabSpec.fmt_len(float(c["chord_m"]) * 1000.0, units), "rise_m": ToroidLabSpec.fmt_len(float(c["rise_m"]) * 1000.0, units)})
		rows.append({"qty": cnt, "unit": "pcs", "item": "%s %s" % [str(c["label"]), str(c["desc"])],
			"detail": I18n.f("cut {units}{bend}", {"units": ToroidLabSpec.fmt_len(cut * 1000.0, units), "bend": bend}), "kg": kg, "group": "tube"})
	# Stock lengths, first-fit decreasing with the kerf.
	var stock := float(tube["stock_m"])
	var kerf := float(s["fabrication"]["kerf_mm"]) * 0.001
	cuts.sort()
	cuts.reverse()
	var bins: Array = []
	var over := 0
	for cut in cuts:
		if cut > stock:
			over += 1
			bins.append(stock)   # a long piece is spliced: count a whole stick
			continue
		var placed := false
		for i in bins.size():
			if float(bins[i]) + cut + kerf <= stock + 1e-6:
				bins[i] = float(bins[i]) + cut + kerf
				placed = true
				break
		if not placed:
			bins.append(cut)
	var stock_pieces := bins.size() + over
	var waste := 0.0
	if stock_pieces > 0:
		waste = maxf(0.0, 1.0 - tube_m / (stock_pieces * stock)) * 100.0
	rows.push_front({"qty": stock_pieces, "unit": "sticks", "item": str(tube["label"]),
		"detail": I18n.f("{units} lengths{over}", {"units": ToroidLabSpec.fmt_len(stock * 1000.0, units), "over": (" — %d pieces are longer than a stick and need a splice" % over) if over > 0 else ""}),
		"kg": 0.0, "group": "stock"})
	# --- fittings ----------------------------------------------------------------
	var fit_counts := {}
	for f in frame["fittings"]:
		var ty := str(f["type"])
		fit_counts[ty] = int(fit_counts.get(ty, 0)) + 1
	var series := str(ToroidLabMaterials.CONNECTOR_SERIES.get(str(tube["fits"]), "pipe fittings"))
	for ty in ["foot", "coupler", "elbow", "tee", "cross", "cross5", "crossover", "swivel", "eye"]:
		if not fit_counts.has(ty):
			continue
		var n := int(fit_counts[ty])
		var kg := ToroidLabMaterials.connector_kg(ty, od) * n
		mass += kg
		var cdef := ToroidLabMaterials.connector(ty)
		rows.append({"qty": n, "unit": "pcs", "item": str(cdef["label"]), "detail": "%s — %s" % [series, str(cdef["detail"])],
			"kg": kg, "group": "fitting"})
	# --- tension lines -------------------------------------------------------------
	var cable_m := 0.0
	var lines := 0
	var by_cable := {}
	for c in frame["classes"]:
		if str(c["kind"]) != "cable":
			continue
		var id := str(c["cable"])
		by_cable[id] = float(by_cable.get(id, 0.0)) + float(c["len_m"]) * int(c["count"])
		lines += int(c["count"])
	for id in by_cable:
		var cb := ToroidLabMaterials.cable(str(id))
		var L := float(by_cable[id]) * 1.1 + 0.3 * lines
		cable_m += L
		var kg := L * float(cb["kg_m"])
		mass += kg
		rows.append({"qty": int(ceil(L)), "unit": "m", "item": str(cb["label"]),
			"detail": I18n.f("{id} m of lines + 10 % and 0.3 m a line for the eyes", {"id": "%.1f" % float(by_cable[id])}), "kg": kg, "group": "cable"})
	if lines > 0:
		rows.append({"qty": lines, "unit": "pcs", "item": "Turnbuckle (hook / eye)", "detail": "one a line, to tension it",
			"kg": lines * 0.08, "group": "cable"})
		rows.append({"qty": lines * 2, "unit": "sets", "item": "Thimble + 2 wire rope clips", "detail": "an eye at each end",
			"kg": lines * 2 * 0.03, "group": "cable"})
		mass += lines * 0.08 + lines * 0.06
	# --- canopy --------------------------------------------------------------------
	var cn: Dictionary = d["canopy"]
	var sheets := 0
	var bolts := 0
	if not (cn.get("pieces", []) as Array).is_empty():
		var mat: Dictionary = cn["material"]
		sheets = ((cn["nest"] as Dictionary).get("sheets", []) as Array).size()
		var kg := float(cn["area_m2"]) * float(mat["kg_m2"])
		mass += kg
		var pieces := 0
		for c in cn["classes"]:
			pieces += int(c["count"])
		rows.append({"qty": sheets, "unit": "sheets", "item": str(mat["label"]),
			"detail": I18n.f("{pieces} pieces, cut, scored and folded ({area_m2} of sheet in the pieces)", {"pieces": "%d" % pieces, "area_m2": ToroidLabSpec.fmt_area(float(cn["area_m2"]))}), "kg": kg, "group": "canopy"})
		bolts = int(cn["bolts"])
		if bolts > 0:
			var bolt := DomeLabMaterials.bolt(str(s["canopy"]["bolt"]))
			var need := float(mat["t_mm"]) * 2.0 + float(bolt["washer_mm"]) * 2.0 + float(bolt["nut_mm"]) + 3.0
			var Lb := DomeLabMaterials.bolt_length_mm(bolt, need)
			var kgb := bolts * float(bolt["kg_each"])
			mass += kgb
			rows.append({"qty": bolts, "unit": "pcs", "item": I18n.f("{label} × {lb} mm bolt, 2 fender washers, nyloc", {"label": str(bolt["label"]), "lb": "%d" % Lb}),
				"detail": I18n.f("{bolts_per_seam} through each seam's flanges", {"bolts_per_seam": "%d" % int(s["canopy"]["bolts_per_seam"])}), "kg": kgb, "group": "canopy"})
		var sectors := (cn["sectors"] as Array).size()
		rows.append({"qty": sectors * 4, "unit": "pcs", "item": "Canopy hanger (zip tie or clip to the rib)",
			"detail": "two at each seam's corners", "kg": 0.0, "group": "canopy"})
	# --- solar -----------------------------------------------------------------------
	var so: Dictionary = d["solar"]
	var npan := int(so["count"])
	if npan > 0:
		var pm: Dictionary = so["model"]
		var kg := float(pm["kg"]) * npan
		mass += kg
		rows.append({"qty": npan, "unit": "pcs", "item": str(pm["label"]),
			"detail": I18n.f("{total_w} total, {series}S × {parallel}P", {"total_w": "%.1f kW" % (float(so["total_w"]) / 1000.0), "series": "%d" % int(so["series"]), "parallel": "%d" % int(so["parallel"])}), "kg": kg, "group": "solar"})
		rows.append({"qty": npan * 4, "unit": "pcs", "item": "Panel mount (grommet tie / clamp to the ribs)",
			"detail": "four a panel", "kg": npan * 4 * 0.02, "group": "solar"})
		mass += npan * 4 * 0.02
		var par := int(so["parallel"])
		if par > 1:
			rows.append({"qty": 1, "unit": "pair", "item": I18n.f("MC4 {par}-to-1 branch connectors", {"par": "%d" % par}),
				"detail": I18n.f("combine the {par} strings", {"par": "%d" % par}), "kg": 0.1, "group": "solar"})
	return {"rows": rows, "mass_kg": mass, "tube_m": tube_m, "stock_pieces": stock_pieces, "stock_m": stock,
		"waste_pct": waste, "fittings": fit_counts, "cable_m": cable_m, "sheets": sheets, "bolts": bolts,
		"panels": npan}


static func bom_csv(d: Dictionary) -> String:
	var o := "qty,unit,item,detail,kg\n"
	for r in (d["bom"] as Dictionary)["rows"]:
		o += "%d,%s,\"%s\",\"%s\",%.2f\n" % [int(r["qty"]), str(r["unit"]), str(r["item"]).replace("\"", "'"),
			str(r["detail"]).replace("\"", "'"), float(r["kg"])]
	return o


static func tubes_csv(d: Dictionary) -> String:
	var units := str(d["spec"]["fabrication"]["units"])
	var k := 1.0 / 25.4 if units == "in" else 1.0
	var o := "label,kind,count,cut_%s,bend_radius_%s,bend_deg,chord_%s,rise_%s,description\n" % [units, units, units, units]
	for c in (d["frame"] as Dictionary)["classes"]:
		o += "%s,%s,%d,%.2f,%.2f,%.2f,%.2f,%.2f,\"%s\"\n" % [str(c["label"]), str(c["kind"]), int(c["count"]),
			float(c["cut_m"]) * 1000.0 * k, float(c["bend_r_m"]) * 1000.0 * k, float(c["bend_deg"]),
			float(c["chord_m"]) * 1000.0 * k, float(c["rise_m"]) * 1000.0 * k, str(c["desc"])]
	return o


## The whole schedule as text: the frame, its cut list with bends, the
## fittings, the canopy pieces and folds, the array, the build order.
static func cut_sheet_text(d: Dictionary) -> String:
	var s: Dictionary = d["spec"]
	var units := str(s["fabrication"]["units"])
	var st: Dictionary = d["stats"]
	var fr: Dictionary = d["frame"]
	var bom: Dictionary = d["bom"]
	var L := func(m: float) -> String: return ToroidLabSpec.fmt_len(m * 1000.0, units)
	var o := "%s\n%s\n\n" % [str(d["name"]), ToroidLabSpec.describe(s)]
	o += "TORUS\n"
	o += I18n.f("  major radius {r}, minor radius {r_2}, centre {hc} above the ground, {n} ribs ({n_2} apart)\n", {"r": L.call(float(fr["R"])), "r_2": L.call(float(fr["r"])), "hc": L.call(float(fr["hc"])), "n": "%d" % int(fr["n"]), "n_2": ToroidLabSpec.fmt_deg(360.0 / int(fr["n"]))})
	o += "  outer Ø %s, inner Ø at the ground %s, throat Ø %s, height %s\n" % [L.call(float(st["outer_r_m"]) * 2.0),
		L.call(float(st["inner_r_m"]) * 2.0), L.call(float(st["throat_r_m"]) * 2.0), L.call(float(st["height_m"]))]
	o += I18n.f("  ground cut at {ground_deg} below the minor circle's equator; inner top ring at {inner_top_deg}\n\n", {"ground_deg": ToroidLabSpec.fmt_deg(float(fr["ground_deg"])), "inner_top_deg": ToroidLabSpec.fmt_deg(float(fr["inner_top_deg"]))})
	o += "RINGS (angle on the minor circle from the outer equator)\n"
	for ring in fr["rings"]:
		o += I18n.f("  {index}  {name} {deg}  Ø {radius_m} at {y} high{on_node}\n", {"index": "%d" % int(ring["index"]), "name": "%-20s" % str(ring["name"]), "deg": "%7s" % (ToroidLabSpec.fmt_deg(float(ring["deg"]))), "radius_m": L.call(float(ring["radius_m"]) * 2.0), "y": L.call(float(ring["y"])), "on_node": "" if bool(ring["on_node"]) else "  (passes under the ribs, crossover clamps)"})
	o += I18n.f("\nCUT LIST — {label}\n", {"label": str(ToroidLabMaterials.tube(str(s["tube"]["material"]))["label"])})
	for c in fr["classes"]:
		var bend := "straight"
		if float(c["bend_r_m"]) > 0.0:
			bend = "R %s × %s, chord %s, rise %s" % [L.call(float(c["bend_r_m"])), ToroidLabSpec.fmt_deg(float(c["bend_deg"])),
				L.call(float(c["chord_m"])), L.call(float(c["rise_m"]))]
		o += I18n.f("  {label} × {count}  {desc} cut {cut_m} {bend}\n", {"label": "%-4s" % str(c["label"]), "count": "%3d" % int(c["count"]), "desc": "%-26s" % str(c["desc"]), "cut_m": "%-18s" % (L.call(float(c["cut_m"]))), "bend": bend})
	o += I18n.f("  {stock_pieces} stock lengths, {waste_pct} % waste, {tube_m} of tube\n\n", {"stock_pieces": "%d" % int(bom["stock_pieces"]), "waste_pct": "%.0f" % float(bom["waste_pct"]), "tube_m": L.call(float(bom["tube_m"]))})
	o += "FITTINGS\n"
	for ty in bom["fittings"]:
		o += "  %-24s × %d\n" % [str(ToroidLabMaterials.connector(str(ty))["label"]), int(bom["fittings"][ty])]
	var cn: Dictionary = d["canopy"]
	if not (cn.get("pieces", []) as Array).is_empty():
		o += I18n.f("\nCANOPY — {label}, {sheets} sheets\n", {"label": str(cn["material"]["label"]), "sheets": "%d" % int(bom["sheets"])})
		for p in cn["pieces"]:
			o += I18n.f("  {label} × {sectors}  {w_mm} × {h_mm}, seam {len_ab_mm}\n", {"label": str(p["label"]), "sectors": "%d" % ((cn["sectors"] as Array).size()), "w_mm": ToroidLabSpec.fmt_len(float(p["w_mm"]), units), "h_mm": ToroidLabSpec.fmt_len(float(p["h_mm"]), units), "len_ab_mm": ToroidLabSpec.fmt_len(float(p["len_ab_mm"]), units)})
			for f in p["fold"]:
				o += "        score: %-8s %s\n" % [str(f[3]), ToroidLabSpec.fmt_deg(float(f[2]))]
		o += I18n.f("  {bolts} bolts ({bolts_per_seam} a seam)\n", {"bolts": "%d" % int(bom["bolts"]), "bolts_per_seam": "%d" % int(s["canopy"]["bolts_per_seam"])})
	var so: Dictionary = d["solar"]
	if int(so["count"]) > 0:
		var sm: Dictionary = so["summary"]
		o += I18n.f("\nSOLAR — {count} × {label} = {total_w} W, {series}S × {parallel}P, string Voc {string_voc} V, Vmp {string_vmp} V\n", {"count": "%d" % int(so["count"]), "label": str(so["model"]["label"]), "total_w": "%.0f" % float(so["total_w"]), "series": "%d" % int(so["series"]), "parallel": "%d" % int(so["parallel"]), "string_voc": "%.1f" % float(sm["string_voc"]), "string_vmp": "%.1f" % float(sm["string_vmp"])})
	o += "\nBUILD ORDER\n"
	for i in (d["order"] as Array).size():
		o += "  %d. %s\n" % [i + 1, str(d["order"][i])]
	o += I18n.f("\nMASS {mass_kg}\n", {"mass_kg": ToroidLabSpec.fmt_kg(float(bom["mass_kg"]))})
	return o
