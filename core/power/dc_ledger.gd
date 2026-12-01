class_name DcLedger
extends RefCounted

## The one rule for what the battery gives besides the AC delivered (F-021).
##
## Every battery integrator (SolarUI live, the pre-render evaluator, the
## challenge bake, ExperimentEnergyRun, SimkitYear, SiteProjection, the camp
## and vehicle islands) calls `battery_draw` and passes `ac_kw + dc_kw` as the
## load into EnergyTimeline.step_soc. `ac_kw` stays the AC delivered (decision
## D3: displays, Home Assistant compare and CSVs keep their meaning); `dc_kw`
## is everything else the battery gives: the inverter's idle draw and its
## conversion loss (Phase 1), DC loads and converter losses (Phase 2).
##
## With a neutral inverter and no DC loads, dc_kw is exactly 0.0, so
## `load + dc_kw` is bit-identical to the old `load` (the pins rely on it).

## {ac_kw, idle_kw, inv_loss_kw, dc_load_kw, dc_kw}.
## `ac_on` = the inverter is delivering (not switched off, not in its
## low-battery cut); `ac_kw` must already be 0 when it is not.
static func battery_draw(ac_kw: float, ac_on: bool, inv: Dictionary, dc_loads_kw: float = 0.0) -> Dictionary:
	var out := {"ac_kw": ac_kw, "idle_kw": 0.0, "inv_loss_kw": 0.0,
		"dc_load_kw": maxf(dc_loads_kw, 0.0), "dc_kw": maxf(dc_loads_kw, 0.0)}
	if InverterModel.is_neutral(inv):
		return out
	var ac_w := maxf(ac_kw, 0.0) * 1000.0
	var draw_w := InverterModel.dc_draw_w(inv, ac_w if ac_on else 0.0, ac_on)
	var idle_w := (float(inv["p0"]) * float(inv["rated_w"])) if ac_on else float(inv.get("standby_w", 0.0))
	var extra_w := maxf(draw_w - (ac_w if ac_on else 0.0), 0.0)
	out["idle_kw"] = idle_w / 1000.0
	out["inv_loss_kw"] = maxf(extra_w - idle_w, 0.0) / 1000.0
	out["dc_kw"] = float(out["dc_load_kw"]) + extra_w / 1000.0
	return out


## Just the extra kW.
static func dc_kw(ac_kw: float, ac_on: bool, inv: Dictionary, dc_loads_kw: float = 0.0) -> float:
	return float(battery_draw(ac_kw, ac_on, inv, dc_loads_kw)["dc_kw"])


# ------------------------------------------------------------- DC loads (Phase 2)

## The low-voltage cut on controller load outputs, one step: `cut` is the
## set that was off ({ctrl id: true}); `terminals` are GraphDcLoad's
## [{id, lvd, lvr}] (SOC fractions). A terminal goes off at or below its
## cut-off and stays off until the bank is back at its reconnect level.
## Returns the new set (only the ones that are off).
static func lvd_step(cut: Dictionary, soc_frac: float, terminals: Array) -> Dictionary:
	var out := {}
	for t in terminals:
		var d: Dictionary = t
		var id := str(d.get("id", ""))
		if id.is_empty():
			continue
		var off := false
		if bool(cut.get(id, false)):
			off = soc_frac < float(d.get("lvr", 0.4)) - 1e-9
		else:
			off = soc_frac <= float(d.get("lvd", 0.2)) + 1e-9
		if off:
			out[id] = true
	return out


## What the DC loads take from the bank (kW) with `cut` terminals off:
## GraphDcLoad.compute's direct part (converter losses in) plus every
## terminal that is on. An empty `dc` (no DC loads) is exactly 0.0.
static func dc_loads_kw(dc: Dictionary, cut: Dictionary) -> float:
	if dc.is_empty():
		return 0.0
	var kw := maxf(float(dc.get("direct_kw", 0.0)), 0.0)
	for t in (dc.get("terminals", []) as Array):
		var d: Dictionary = t
		if not bool(cut.get(str(d.get("id", "")), false)):
			kw += maxf(float(d.get("kw", 0.0)), 0.0)
	return kw
