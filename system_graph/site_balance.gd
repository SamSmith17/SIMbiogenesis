class_name SiteBalance
extends RefCounted

## The whole site as ONE balance sheet, right now — what the graph dashboard's
## "Site balance" card shows. Pure over the graph items + a SolarUI snapshot,
## so the selftest feeds it fixtures. Energy: every generator by name, the
## loads, the net, and how long the battery lasts or takes to fill at this
## rate. Water: every pond's inflows (streams / rain) and outflows (turbines,
## spill), its net, and how long to full or to the siphon's break level.
##
## `solar` keys (all optional): solar_kw, graph_dc_kw, aux_kw, load_kw,
## stored_kwh, cap_kwh, floor_pct; F-021: inv_dc_kw (what the battery gives
## besides the AC delivered), idle_kw, inv_loss_kw. 0 / absent = the old sheet.

const DC_KINDS := ["dc_electricity"]


## `extra` (optional): graph_usd (GraphModel.total_cost()), placed_usd /
## placed_priced / placed_unpriced (SiteCost.placed_total over the placed
## props) — the site's cost rows.
static func compute(items: Array, solar: Dictionary, extra: Dictionary = {}) -> Dictionary:
	var gens: Array = []
	var hydro_kw := 0.0
	for it_v in items:
		if not (it_v is Dictionary):
			continue
		var it: Dictionary = it_v
		if bool(it.get("is_virtual", false)):
			continue
		var sp: Dictionary = it.get("specs", {}) as Dictionary
		var itype := str(it.get("type", ""))
		if itype == "processor" and str(sp.get("role", "")) == "siphon_hydro":
			var kw := maxf(float(sp.get("current_output_kw", 0.0)), 0.0)
			hydro_kw += kw
			gens.append({"id": str(it.get("id", "")), "name": str(sp.get("name", "Turbine")),
				"kw": kw, "q_lps": maxf(float(sp.get("live_q_lps", 0.0)), 0.0),
				"regime": str(sp.get("live_regime", "")), "kind": "hydro"})
		elif itype in ["wind", "hydro"]:
			var kw2 := maxf(float(sp.get("current_output_kw", 0.0)), 0.0)
			gens.append({"id": str(it.get("id", "")), "name": str(sp.get("name", itype)),
				"kw": kw2, "q_lps": 0.0, "regime": "", "kind": itype})
	var solar_kw := maxf(float(solar.get("solar_kw", 0.0)), 0.0)
	# What actually reaches the bank (the wired generation SolarUI integrates)
	# vs what the generators make: a gap means something is not wired in.
	var dc_kw := maxf(float(solar.get("graph_dc_kw", 0.0)), 0.0) + maxf(float(solar.get("aux_kw", 0.0)), 0.0)
	# The loads' DEMAND when known: while low-SOC protection has shed them the
	# served load reads 0, and "use 0 kW" hid why the battery sat at its floor.
	var load_kw := maxf(maxf(float(solar.get("load_kw", 0.0)), 0.0),
			maxf(float(solar.get("demand_kw", 0.0)), 0.0))
	var shed := float(solar.get("demand_kw", 0.0)) > float(solar.get("load_kw", 0.0)) + 0.01
	var gen_kw := solar_kw + dc_kw
	# F-021: the inverter's own draw (idle + conversion loss) comes out of the
	# battery too. Absent = 0.0, which leaves the old net bit for bit.
	var inv_kw := maxf(float(solar.get("inv_dc_kw", 0.0)), 0.0)
	# Phase 2: inv_dc_kw holds the DC loads too; `dc_load_kw` says how much.
	var dc_load_kw := clampf(float(solar.get("dc_load_kw", 0.0)), 0.0, inv_kw)
	var net_kw := gen_kw - load_kw - inv_kw
	var stored := maxf(float(solar.get("stored_kwh", 0.0)), 0.0)
	var cap := maxf(float(solar.get("cap_kwh", 0.0)), 0.0)
	var floor_kwh := cap * clampf(float(solar.get("floor_pct", 10.0)), 0.0, 100.0) / 100.0
	var hours_to_empty := INF
	var hours_to_full := INF
	if net_kw < -1e-4:
		hours_to_empty = maxf(stored - floor_kwh, 0.0) / -net_kw
	elif net_kw > 1e-4 and cap > 0.0:
		hours_to_full = maxf(cap - stored, 0.0) / net_kw
	var energy := {
		"gens": gens, "solar_kw": solar_kw, "hydro_kw": hydro_kw,
		"to_bank_kw": dc_kw, "unwired_kw": maxf(hydro_kw - dc_kw, 0.0),
		"load_kw": load_kw, "gen_kw": gen_kw, "net_kw": net_kw,
		"inverter_kw": inv_kw - dc_load_kw, "dc_load_kw": dc_load_kw,
		"idle_kw": maxf(float(solar.get("idle_kw", 0.0)), 0.0),
		"inv_loss_kw": maxf(float(solar.get("inv_loss_kw", 0.0)), 0.0),
		"daily_net_kwh": net_kw * 24.0,
		"load_uncovered": load_kw + inv_kw > gen_kw + 1e-4,
		"dc_loads_cut": int(solar.get("dc_loads_cut", 0)),
		"loads_shed": shed,
		"stored_kwh": stored, "cap_kwh": cap,
		"hours_to_empty": hours_to_empty, "hours_to_full": hours_to_full,
	}

	var ponds: Array = []
	for it_v in items:
		if not (it_v is Dictionary):
			continue
		var it: Dictionary = it_v
		var ps: Dictionary = it.get("specs", {}) as Dictionary
		if not bool(ps.get("pond_storage", false)):
			continue
		var cap_l := maxf(float(ps.get("capacity_qty", 0.0)), 0.0)
		var stock := maxf(float(ps.get("stock_l", float(ps.get("level", 0.0)) * cap_l)), 0.0)
		var rain := maxf(float(ps.get("budget_rain_lph", 0.0)), 0.0)
		var streams := maxf(float(ps.get("budget_stream_lph", 0.0)), 0.0)
		var spill := maxf(float(ps.get("budget_spill_lph", 0.0)), 0.0)
		# Net from the tank's own integrated rates (inflow − outflow already
		# include turbine draw and the spill cap).
		var net_l := float(ps.get("inflow_rate", 0.0)) - float(ps.get("outflow_rate", 0.0))
		var draw := maxf(rain + streams - spill - net_l, 0.0)
		var to_full := INF
		var to_low := INF
		if net_l > 1.0 and cap_l > 0.0:
			to_full = maxf(cap_l - stock, 0.0) / net_l
		elif net_l < -1.0:
			to_low = stock / -net_l
		ponds.append({"id": str(it.get("id", "")), "name": str(ps.get("name", "Pond")),
			"level_m": float(ps.get("level_m", NAN)), "stock_l": stock, "cap_l": cap_l,
			"rain_lph": rain, "stream_lph": streams, "spill_lph": spill,
			"draw_lph": draw, "net_lph": net_l,
			"hours_to_full": to_full, "hours_to_empty": to_low,
			"spill_to": str(ps.get("spill_outlet_id", ""))})
	# Running food spend: order_food_delivery stamps food_spend_usd on the
	# store it delivered to (food/waste realism plan Phase 7).
	var food_usd := 0.0
	for it_v2 in items:
		if it_v2 is Dictionary:
			food_usd += maxf(float(((it_v2 as Dictionary).get("specs", {}) as Dictionary)
				.get("food_spend_usd", 0.0)), 0.0)
	var cost := {}
	if not extra.is_empty() or food_usd > 0.0:
		cost = {"graph_usd": maxf(float(extra.get("graph_usd", 0.0)), 0.0),
			"placed_usd": maxf(float(extra.get("placed_usd", 0.0)), 0.0),
			"placed_priced": int(extra.get("placed_priced", 0)),
			"placed_unpriced": int(extra.get("placed_unpriced", 0)),
			"running_usd": maxf(float(extra.get("running_usd", 0.0)), 0.0),
			"vehicles": int(extra.get("vehicles", 0)),
			"food_usd": food_usd}
		cost["total_usd"] = float(cost["graph_usd"]) + float(cost["placed_usd"])
	return {"energy": energy, "ponds": ponds, "cost": cost}


## Compact human durations: "40 min", "6.5 h", "3.2 d", "—" for never.
static func fmt_hours(h: float) -> String:
	if is_inf(h) or is_nan(h):
		return "—"
	if h < 1.0:
		return I18n.f("{h} min", {"h": "%d" % (int(round(h * 60.0)))})
	if h < 48.0:
		return "%.1f h" % h
	return "%.1f d" % (h / 24.0)


## The card as STRUCTURED rows for the dashboard's grid:
##   {t: "kv", k, v, tone}         a key / value line
##   {t: "alert", text, level}     warn | error — drawn as an AlertBanner
##   {t: "sub", text}              a pond's own heading
## tone is ok | warn | muted. `lines()` below keeps the flat text form.
static func rows(b: Dictionary) -> Array:
	var out: Array = []
	var e: Dictionary = b.get("energy", {}) as Dictionary
	if bool(e.get("loads_shed", false)):
		out.append({"t": "alert", "level": "error",
			"text": "AC is off — the battery is at its floor; loads are shed until it recovers"})
	elif bool(e.get("load_uncovered", false)):
		out.append({"t": "alert", "level": "warn",
			"text": I18n.f("Loads exceed generation — the battery empties in {hours_to_empty}", {"hours_to_empty": fmt_hours(float(e.get("hours_to_empty", INF)))})})
	if float(e.get("unwired_kw", 0.0)) > 0.005:
		out.append({"t": "alert", "level": "warn",
			"text": I18n.f("{unwired_kw} of hydro is not wired to the battery", {"unwired_kw": UiText.num(float(e.get("unwired_kw", 0.0)) * 1000.0, "W")})})
	for g_v in (e.get("gens", []) as Array):
		var g: Dictionary = g_v
		var v := UiText.num(float(g.get("kw", 0.0)) * 1000.0, "W")
		if str(g.get("kind", "")) == "hydro":
			if float(g.get("q_lps", 0.0)) > 0.0:
				v += " · %s L/s" % UiText.num(float(g.get("q_lps", 0.0)))
			elif not str(g.get("regime", "")).is_empty():
				v += " · %s" % str(g.get("regime", ""))
		out.append({"t": "kv", "k": str(g.get("name", "")), "v": v,
			"tone": "ok" if float(g.get("kw", 0.0)) > 0.001 else "muted"})
	var net := float(e.get("net_kw", 0.0))
	out.append({"t": "kv", "k": "Making", "v": UiText.num(float(e.get("gen_kw", 0.0)) * 1000.0, "W"), "tone": "muted"})
	out.append({"t": "kv", "k": "Using", "v": UiText.num(float(e.get("load_kw", 0.0)) * 1000.0, "W"), "tone": "muted"})
	if float(e.get("inverter_kw", 0.0)) > 1e-6:
		out.append({"t": "kv", "k": "Inverter",
			"v": I18n.f("{total} ({idle} idle + {loss} conversion loss)", {
				"total": UiText.num(float(e.get("inverter_kw", 0.0)) * 1000.0, "W"),
				"idle": UiText.num(float(e.get("idle_kw", 0.0)) * 1000.0, "W"),
				"loss": UiText.num(float(e.get("inv_loss_kw", 0.0)) * 1000.0, "W")}), "tone": "muted"})
	if float(e.get("dc_load_kw", 0.0)) > 1e-6 or int(e.get("dc_loads_cut", 0)) > 0:
		var v_dc := UiText.num(float(e.get("dc_load_kw", 0.0)) * 1000.0, "W")
		if int(e.get("dc_loads_cut", 0)) > 0:
			v_dc += " · " + I18n.f("{n} cut off by low battery", {"n": UiText.count(int(e.get("dc_loads_cut", 0)), "load output")})
		out.append({"t": "kv", "k": "DC loads", "v": v_dc,
			"tone": "warn" if int(e.get("dc_loads_cut", 0)) > 0 else "muted"})
	out.append({"t": "kv", "k": "Net", "v": I18n.f("{net}{net_2} · {daily_net_kwh}{daily_net_kwh_2} kWh/day", {"net": "+" if net >= 0.0 else "", "net_2": UiText.num(net * 1000.0, "W"), "daily_net_kwh": "+" if float(e.get("daily_net_kwh", 0.0)) >= 0.0 else "", "daily_net_kwh_2": UiText.num(float(e.get("daily_net_kwh", 0.0)))}),
		"tone": "warn" if bool(e.get("load_uncovered", false)) else "ok"})
	if not bool(e.get("loads_shed", false)) and not bool(e.get("load_uncovered", false)) and net > 1e-4:
		out.append({"t": "kv", "k": "Battery full in", "v": fmt_hours(float(e.get("hours_to_full", INF))), "tone": "muted"})
	for p_v in (b.get("ponds", []) as Array):
		var p: Dictionary = p_v
		var head := str(p.get("name", ""))
		if not is_nan(float(p.get("level_m", NAN))):
			head += " · %s m" % UiText.num(float(p.get("level_m", 0.0)))
		out.append({"t": "sub", "text": head})
		out.append({"t": "kv", "k": "In", "v": I18n.f("{rain_lph} m³/h (streams {stream_lph} · rain {rain_lph_2})", {"rain_lph": UiText.num((float(p.get("stream_lph", 0.0)) + float(p.get("rain_lph", 0.0))) / 1000.0), "stream_lph": UiText.num(float(p.get("stream_lph", 0.0)) / 1000.0), "rain_lph_2": UiText.num(float(p.get("rain_lph", 0.0)) / 1000.0)}),
			"tone": "muted"})
		out.append({"t": "kv", "k": "Out", "v": I18n.f("{draw_lph} m³/h · spill {spill_lph}", {"draw_lph": UiText.num(float(p.get("draw_lph", 0.0)) / 1000.0), "spill_lph": UiText.num(float(p.get("spill_lph", 0.0)) / 1000.0)}),
			"tone": "muted"})
		var nl := float(p.get("net_lph", 0.0))
		if float(p.get("spill_lph", 0.0)) > 1.0:
			out.append({"t": "alert", "level": "warn", "text": I18n.f("{name} is full and spilling{spill_to}", {"name": str(p.get("name", "")), "spill_to": "" if not str(p.get("spill_to", "")).is_empty() else " (no outlet set: the surplus leaves unrouted)"})})
		elif nl > 1.0:
			out.append({"t": "kv", "k": "Rising", "v": I18n.f("{nl} m³/h · full in {hours_to_full}", {"nl": UiText.num(nl / 1000.0), "hours_to_full": fmt_hours(float(p.get("hours_to_full", INF)))}), "tone": "ok"})
		elif nl < -1.0:
			out.append({"t": "kv", "k": "Falling", "v": "%s m³/h" % UiText.num(-nl / 1000.0), "tone": "muted"})
	var c: Dictionary = b.get("cost", {}) as Dictionary
	if not c.is_empty() and (float(c.get("total_usd", 0.0)) > 0.5 or int(c.get("placed_unpriced", 0)) > 0
			or float(c.get("food_usd", 0.0)) > 0.5):
		out.append({"t": "sub", "text": "Cost"})
		out.append({"t": "kv", "k": "Graph components", "v": SiteCost.format_usd(float(c.get("graph_usd", 0.0))), "tone": "muted"})
		var pv := SiteCost.format_usd(float(c.get("placed_usd", 0.0)))
		if int(c.get("placed_unpriced", 0)) > 0:
			pv += I18n.f(" · {placed_unpriced} unpriced", {"placed_unpriced": UiText.count(int(c.get("placed_unpriced", 0)), "structure")})
		out.append({"t": "kv", "k": "Placed structures", "v": pv, "tone": "muted"})
		out.append({"t": "kv", "k": "Site total", "v": SiteCost.format_usd(float(c.get("total_usd", 0.0))), "tone": "ok"})
		if int(c.get("vehicles", 0)) > 0:
			out.append({"t": "kv", "k": "Getting here",
				"v": I18n.f("{running_usd} · {vehicles}, trips and fuel", {"running_usd": SiteCost.format_usd(float(c.get("running_usd", 0.0))), "vehicles": UiText.count(int(c["vehicles"]), "vehicle")}), "tone": "muted"})
		if float(c.get("food_usd", 0.0)) > 0.5:
			out.append({"t": "kv", "k": "Food & supplies",
				"v": SiteCost.format_usd(float(c.get("food_usd", 0.0))), "tone": "muted"})
	return out


## The card's text lines: [{text, tone}] where tone is ok | warn | muted.
static func lines(b: Dictionary) -> Array:
	var out: Array = []
	var e: Dictionary = b.get("energy", {}) as Dictionary
	for g_v in (e.get("gens", []) as Array):
		var g: Dictionary = g_v
		var extra := ""
		if str(g.get("kind", "")) == "hydro":
			extra = " · %.1f L/s" % float(g.get("q_lps", 0.0)) if float(g.get("q_lps", 0.0)) > 0.0 \
					else (" · %s" % str(g.get("regime", ""))) if not str(g.get("regime", "")).is_empty() else ""
		out.append({"text": "%s  %.0f W%s" % [str(g.get("name", "")), float(g.get("kw", 0.0)) * 1000.0, extra],
			"tone": "ok" if float(g.get("kw", 0.0)) > 0.001 else "muted"})
	if float(e.get("unwired_kw", 0.0)) > 0.005:
		out.append({"text": I18n.f("{unwired_kw} W of hydro is not wired to the battery", {"unwired_kw": "%.0f" % ((float(e.get("unwired_kw", 0.0)) * 1000.0))}),
			"tone": "warn"})
	var net := float(e.get("net_kw", 0.0))
	out.append({"text": I18n.f("Make {gen_kw} kW · use {load_kw} kW → {net} kW ({daily_net_kwh} kWh/day)", {"gen_kw": "%.2f" % (float(e.get("gen_kw", 0.0))), "load_kw": "%.2f" % (float(e.get("load_kw", 0.0))), "net": "%+.2f" % net, "daily_net_kwh": "%+.1f" % (float(e.get("daily_net_kwh", 0.0)))}),
		"tone": "warn" if bool(e.get("load_uncovered", false)) else "ok"})
	if bool(e.get("loads_shed", false)):
		out.append({"text": "AC is off — battery at its floor; loads shed until it recovers to the resume level",
			"tone": "warn"})
	elif bool(e.get("load_uncovered", false)):
		out.append({"text": I18n.f("Loads exceed generation — battery empties in {hours_to_empty}", {"hours_to_empty": fmt_hours(float(e.get("hours_to_empty", INF)))}),
			"tone": "warn"})
	elif net > 1e-4:
		out.append({"text": I18n.f("Battery full in {hours_to_full}", {"hours_to_full": fmt_hours(float(e.get("hours_to_full", INF)))}), "tone": "muted"})
	for p_v in (b.get("ponds", []) as Array):
		var p: Dictionary = p_v
		var head := "%s  %.2f m" % [str(p.get("name", "")), float(p.get("level_m", 0.0))] \
				if not is_nan(float(p.get("level_m", NAN))) else str(p.get("name", ""))
		out.append({"text": head, "tone": "muted"})
		out.append({"text": I18n.f("  in {rain_lph} m³/h (streams {stream_lph} · rain {rain_lph_2}) · out {draw_lph} · spill {spill_lph}", {"rain_lph": "%.1f" % ((float(p.get("stream_lph", 0.0)) + float(p.get("rain_lph", 0.0))) / 1000.0), "stream_lph": "%.1f" % (float(p.get("stream_lph", 0.0)) / 1000.0), "rain_lph_2": "%.1f" % (float(p.get("rain_lph", 0.0)) / 1000.0), "draw_lph": "%.1f" % (float(p.get("draw_lph", 0.0)) / 1000.0), "spill_lph": "%.1f" % (float(p.get("spill_lph", 0.0)) / 1000.0)}),
			"tone": "muted"})
		var nl := float(p.get("net_lph", 0.0))
		if float(p.get("spill_lph", 0.0)) > 1.0:
			out.append({"text": I18n.f("  full — spilling{spill_to}", {"spill_to": ("" if not str(p.get("spill_to", "")).is_empty() else " (no outlet set: the surplus leaves unrouted)")}), "tone": "warn"})
		elif nl > 1.0:
			out.append({"text": I18n.f("  rising {nl} m³/h · full in {hours_to_full}", {"nl": "%.1f" % (nl / 1000.0), "hours_to_full": fmt_hours(float(p.get("hours_to_full", INF)))}), "tone": "ok"})
		elif nl < -1.0:
			out.append({"text": I18n.f("  falling {nl} m³/h", {"nl": "%.1f" % ((-nl / 1000.0))}), "tone": "muted"})
	return out
