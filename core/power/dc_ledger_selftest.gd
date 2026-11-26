extends SceneTree

## Headless self-test for the inverter's battery side (F-021 Phase 1):
## InverterModel's fitted curve (Schmidt & Sauer 1996 three-term losses) and
## DcLedger, the one rule every battery integrator calls. Run --import first.
##   godot --headless --path . --script core/power/dc_ledger_selftest.gd

const EXPECTED_CHECKS := 37

var _failures := 0
var _checks := 0


func _init() -> void:
	_test_neutral()
	_test_eg4()
	_test_off_and_standby()
	_test_estimates()
	_test_merge()
	_test_battery_equation()
	_test_timeline()
	_test_integrators()
	if _checks != EXPECTED_CHECKS:
		_failures += 1
		print("  FAIL: ran %d checks, expected %d" % [_checks, EXPECTED_CHECKS])
	if _failures == 0:
		print("DC LEDGER SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("DC LEDGER SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


func _eg4() -> Dictionary:
	return {"overload_watts": 6000.0, "idle_w": 50.0, "mppt_efficiency": 0.99, "charge_efficiency": 0.93}


func _test_neutral() -> void:
	var n := InverterModel.neutral()
	_check("neutral is neutral", InverterModel.is_neutral(n) and InverterModel.is_neutral({}))
	var b := DcLedger.battery_draw(2.5, true, n)
	_check("neutral: dc_kw is exactly 0.0", float(b["dc_kw"]) == 0.0 and float(b["idle_kw"]) == 0.0)
	var load := 1.2345678
	_check("neutral: load + dc is bit-identical to load",
		var_to_bytes(load + DcLedger.dc_kw(load, true, n)) == var_to_bytes(load))
	_check("neutral: off is 0 too", DcLedger.dc_kw(0.0, false, n) == 0.0)


func _test_eg4() -> void:
	var m := InverterModel.from_specs(_eg4())
	_check("EG4: rated 6000 W, idle 50 W, not an estimate",
		absf(float(m["rated_w"]) - 6000.0) < 1e-9 and absf(float(m["idle_w"]) - 50.0) < 1e-9
		and not bool(m["estimate"]))
	_check("EG4: the hybrid's one 93 % figure is the efficiency", absf(float(m["eff"]) - 0.93) < 1e-9)
	_check("EG4: no-load draw is the idle", absf(InverterModel.dc_draw_w(m, 0.0, true) - 50.0) < 1e-9)
	var peak_p := InverterModel.PEAK_AT * 6000.0
	_check("EG4: the curve peaks at the data sheet's 93 %",
		absf(InverterModel.efficiency_at(m, peak_p) - 0.93) < 1e-6,
		"%.6f" % InverterModel.efficiency_at(m, peak_p))
	var best := 0.0
	var best_p := 0.0
	for i in range(1, 121):
		var p := 6000.0 * float(i) / 100.0
		var e := InverterModel.efficiency_at(m, p)
		if e > best:
			best = e
			best_p = p
	_check("EG4: nowhere above the peak, which is at 40 % of rated",
		best <= 0.93 + 1e-6 and absf(best_p - peak_p) <= 60.0, "%.4f at %.0f W" % [best, best_p])
	var prev := -1.0
	var mono := true
	for i in range(0, 61):
		var loss := InverterModel.dc_draw_w(m, 100.0 * float(i), true) - 100.0 * float(i)
		if loss < prev - 1e-9:
			mono = false
		prev = loss
	_check("EG4: the loss grows with load", mono)
	var e500 := InverterModel.efficiency_at(m, 500.0)
	_check("EG4: a light load runs less efficiently (500 W, 85-91 %)", e500 > 0.85 and e500 < 0.91, "%.4f" % e500)
	var b := DcLedger.battery_draw(2.5, true, m)
	_check("ledger: idle 50 W while on", absf(float(b["idle_kw"]) - 0.05) < 1e-9)
	_check("ledger: dc_kw = idle + loss, ac_kw unchanged",
		absf(float(b["dc_kw"]) - float(b["idle_kw"]) - float(b["inv_loss_kw"])) < 1e-12
		and float(b["ac_kw"]) == 2.5)
	_check("ledger: dc_kw matches the curve by hand",
		absf(float(b["dc_kw"]) * 1000.0 - (InverterModel.dc_draw_w(m, 2500.0, true) - 2500.0)) < 1e-6)


func _test_off_and_standby() -> void:
	var m := InverterModel.from_specs(_eg4())
	_check("off: nothing drawn (no standby on the sheet)", DcLedger.dc_kw(0.0, false, m) == 0.0)
	var s := _eg4()
	s["standby_w"] = 4.0
	var ms := InverterModel.from_specs(s)
	_check("off with standby: just the standby", absf(DcLedger.dc_kw(0.0, false, ms) - 0.004) < 1e-12)
	_check("off: an AC figure passed by mistake is not billed",
		absf(DcLedger.dc_kw(3.0, false, ms) - 0.004) < 1e-12)


func _test_estimates() -> void:
	var m := InverterModel.from_specs({"overload_watts": 3500.0})
	_check("no idle or efficiency: the flagged estimate (1 %, 92 %)",
		bool(m["estimate"]) and absf(float(m["idle_w"]) - 35.0) < 1e-9 and absf(float(m["eff"]) - 0.92) < 1e-9)
	var m2 := InverterModel.from_specs({"max_pv_watts": 5500.0})
	_check("no rating: rated from the PV figure, flagged", bool(m2["estimate"]) and absf(float(m2["rated_w"]) - 5500.0) < 1e-9)
	var m3 := InverterModel.from_specs({})
	_check("nothing at all: 1 kW, 10 W idle (the 5 W floor does not bite)",
		absf(float(m3["rated_w"]) - 1000.0) < 1e-9 and absf(float(m3["idle_w"]) - 10.0) < 1e-9)
	var m4 := InverterModel.from_specs({"overload_watts": 300.0})
	_check("a tiny inverter keeps the 5 W idle floor", absf(float(m4["idle_w"]) - 5.0) < 1e-9)
	var big := InverterModel.fit(1000.0, 200.0, 0.93)
	_check("idle bigger than the quoted efficiency allows: p1 clamps at 0", float(big["p1"]) == 0.0)


func _test_merge() -> void:
	var a := InverterModel.from_specs(_eg4())
	var m := InverterModel.merge([a, a.duplicate()])
	_check("two EG4s: idle and rating add", absf(float(m["idle_w"]) - 100.0) < 1e-9
		and absf(float(m["rated_w"]) - 12000.0) < 1e-9 and int(m["count"]) == 2)
	_check("two EG4s: the same curve at twice the load",
		absf(InverterModel.dc_draw_w(m, 5000.0, true) - 2.0 * InverterModel.dc_draw_w(a, 2500.0, true)) < 1e-6)
	_check("merge of nothing is neutral", InverterModel.is_neutral(InverterModel.merge([])))
	_check("merge of one is that one", absf(float(InverterModel.merge([a])["p1"]) - float(a["p1"])) < 1e-12)


func _test_battery_equation() -> void:
	# A night hour, 2.5 kW load on the EG4: the battery gives load / η(load) + idle.
	var m := InverterModel.from_specs(_eg4())
	var soc0 := 15.0
	var dc := DcLedger.dc_kw(2.5, true, m)
	var soc1 := EnergyTimeline.step_soc(soc0, 0.0, 0.0, 2.5 + dc, 1.0, 20.8, 0.95, 0.95, 2.08)
	var by_hand := soc0 - (InverterModel.dc_draw_w(m, 2500.0, true) / 1000.0) / 0.95
	_check("battery: a night hour drains load ÷ efficiency + idle", absf(soc1 - by_hand) < 1e-9,
		"%.6f vs %.6f" % [soc1, by_hand])
	var soc_n := EnergyTimeline.step_soc(soc0, 0.0, 0.0, 2.5 + DcLedger.dc_kw(2.5, true, InverterModel.neutral()),
		1.0, 20.8, 0.95, 0.95, 2.08)
	_check("battery: neutral is the old equation", soc_n == EnergyTimeline.step_soc(soc0, 0.0, 0.0, 2.5,
		1.0, 20.8, 0.95, 0.95, 2.08))


func _timeline(cap: float) -> EnergyTimeline:
	var et := EnergyTimeline.new()
	et.configure(cap, 0.95, 0.95, cap * 0.1)
	return et


func _test_timeline() -> void:
	# dc = 0 everywhere is the old tape, sample for sample.
	var a := _timeline(20.8)
	var b := _timeline(20.8)
	a.init_anchor(1000.0, 15.0, 0.0, 0.3, 2.5)
	b.init_anchor(1000.0, 15.0, 0.0, 0.3, 2.5, -1.0, -1.0, 0.0)
	a.record_step(1003.0, 0.0, 0.3, 2.5)
	b.record_step(1003.0, 0.0, 0.3, 2.5, -1.0, -1.0, 0.0)
	_check("timeline: dc 0 is the old tape", a.soc_at(1003.0) == b.soc_at(1003.0)
		and a.integrate_channel(1000.0, 1003.0, "dc") == 0.0)
	# The closed-form run with dc equals the per-minute fill through an evaluator.
	var c := _timeline(20.8)
	c.init_anchor(1000.0, 15.0, 0.0, 0.3, 2.5, -1.0, -1.0, 0.19)
	c.record_step(1002.0, 0.0, 0.3, 2.5, -1.0, -1.0, 0.19)
	var d := _timeline(20.8)
	d.init_anchor(1000.0, 15.0, 0.0, 0.3, 2.5, -1.0, -1.0, 0.19)
	d.set_evaluator(func(_h: float) -> Dictionary:
		return {"solar_kw": 0.0, "aux_kw": 0.3, "load_kw": 2.5, "dc_kw": 0.19})
	d.seek(1002.0)
	_check("timeline: the closed form with dc = the per-minute fill",
		absf(c.soc_at(1002.0) - d.soc_at(1002.0)) < 1e-4, "%.5f vs %.5f" % [c.soc_at(1002.0), d.soc_at(1002.0)])
	_check("timeline: dc drains the battery by its own amount",
		absf((a.soc_at(1002.0) - c.soc_at(1002.0)) - 0.19 * 2.0 / 0.95) < 1e-3)
	_check("timeline: the dc channel integrates", absf(c.integrate_channel(1000.0, 1002.0, "dc") - 0.38) < 1e-3)
	_check("timeline: net subtracts dc", absf(EnergyTimeline.channel_value(c.sample_at(1001.0), "net_kw") - (0.3 - 2.5 - 0.19)) < 1e-5)


func _test_integrators() -> void:
	var m := InverterModel.from_specs(_eg4())
	var night := func(_h: float) -> Dictionary: return {"solar_kw": 0.0, "aux_kw": 0.0, "load_kw": 2.0}
	var p0 := SiteProjection.project(0.0, 4.0, 1.0, night, 20.8, 18.0)
	var p1 := SiteProjection.project(0.0, 4.0, 1.0, night, 20.8, 18.0, 0.95, 0.95, 10.0, 20.0, m)
	_check("projection: no inverter = the old result", float(p0["inverter_kwh"]) == 0.0)
	_check("projection: the inverter drains more and is counted",
		float(p1["soc_end"]) < float(p0["soc_end"]) and absf(float(p1["inverter_kwh"]) - 4.0 * DcLedger.dc_kw(2.0, true, m)) < 1e-6)
	var spec := CampPowerModel.defaults_for("theme_camp")
	var spec_inv := spec.duplicate()
	spec_inv["inverter"] = m
	var a := CampPowerModel.make_state(spec, 0.8)
	var b := CampPowerModel.make_state(spec_inv, 0.8)
	for i in 6:
		CampPowerModel.step(spec, a, 20, 22.0 + float(i) * 0.5, 0.0, 0.5)
		CampPowerModel.step(spec_inv, b, 20, 22.0 + float(i) * 0.5, 0.0, 0.5)
	_check("camp: the island's inverter drains it at night", float(b["soc_kwh"]) < float(a["soc_kwh"]) - 0.1,
		"%.3f vs %.3f" % [float(b["soc_kwh"]), float(a["soc_kwh"])])
	var r0 := ExperimentEnergyRun.new()
	r0.configure(0.0, 4.0, 0.25, 20.8, 18.0, night)
	r0.step_chunk(1000)
	var r1 := ExperimentEnergyRun.new()
	r1.inverter = m
	r1.configure(0.0, 4.0, 0.25, 20.8, 18.0, night)
	r1.step_chunk(1000)
	_check("A/B run: the inverter drains it the same way", r1.end_soc_kwh() < r0.end_soc_kwh()
		and absf((r0.end_soc_kwh() - r1.end_soc_kwh()) - 4.0 * DcLedger.dc_kw(2.0, true, m) / 0.95) < 1e-4)
