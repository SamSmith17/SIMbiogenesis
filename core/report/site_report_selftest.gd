extends SceneTree

## Headless self-test for the Site Report math (SiteReportMetrics + SiteReportData
## round-trip). Pure / offline — no network, no scene.
## Run with:
##   godot --headless --path . --script core/report/site_report_selftest.gd
## Exits 0 when all assertions pass, 1 otherwise.

var _failures: int = 0
var _checks: int = 0


func _initialize() -> void:
	_test_calendar()
	_test_abs_hours_matches_clock()
	_test_month_day_from_doy()
	_test_monthly_aggregation()
	_test_wet_days()
	_test_windrose()
	_test_derived_scalars()
	_test_data_round_trip()
	_test_ui_scripts_compile()
	_test_potential()
	_test_hydro_and_biomass()
	_test_new_data_fields()
	if _failures == 0:
		print("SITE REPORT SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("SITE REPORT SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _test_calendar() -> void:
	_check("leap 2024", SiteReportMetrics.is_leap_year(2024))
	_check("non-leap 2025", not SiteReportMetrics.is_leap_year(2025))
	_check("non-leap 1900", not SiteReportMetrics.is_leap_year(1900))
	_check("leap 2000", SiteReportMetrics.is_leap_year(2000))
	_check("feb non-leap 28", SiteReportMetrics.days_in_month(2, 2025) == 28)
	_check("feb leap 29", SiteReportMetrics.days_in_month(2, 2024) == 29)
	_check("doy jan1", SiteReportMetrics.day_of_year(2025, 1, 1) == 1)
	_check("doy dec31 non-leap", SiteReportMetrics.day_of_year(2025, 12, 31) == 365)
	_check("doy dec31 leap", SiteReportMetrics.day_of_year(2024, 12, 31) == 366)


func _test_abs_hours_matches_clock() -> void:
	# SiteReportMetrics.date_to_abs_hours must agree with CelestialClock's epoch.
	var clock := CelestialClock.new()
	var cases := [
		[2025, 1, 1, 0.0],
		[2025, 7, 15, 13.5],
		[2024, 2, 29, 6.25],
		[1999, 12, 31, 23.0],
	]
	for c in cases:
		clock.year = int(c[0])
		clock.month = int(c[1])
		clock.day = int(c[2])
		clock.day_time = float(c[3])
		var expected := clock.get_absolute_hours()
		var got := SiteReportMetrics.date_to_abs_hours(int(c[0]), int(c[1]), int(c[2]), float(c[3]))
		_check("abs_hours %d-%02d-%02d" % [c[0], c[1], c[2]],
			_approx(got, expected, 1e-3), "got %f want %f" % [got, expected])
	# And the round-trip back through the clock lands on the same date.
	var abs_h := SiteReportMetrics.date_to_abs_hours(2025, 7, 15, 13.5)
	var back := clock.abs_hours_to_date(abs_h)
	_check("abs round-trip month", int(back.get("month", 0)) == 7)
	_check("abs round-trip day", int(back.get("day", 0)) == 15)
	_check("abs round-trip tod", _approx(float(back.get("day_time", 0.0)), 13.5, 1e-3))


func _test_month_day_from_doy() -> void:
	_check("doy0 -> Jan1", SiteReportMetrics.month_day_from_doy(0) == Vector2i(1, 1))
	_check("doy31 -> Feb1", SiteReportMetrics.month_day_from_doy(31) == Vector2i(2, 1))
	_check("doy59 -> Mar1", SiteReportMetrics.month_day_from_doy(59) == Vector2i(3, 1))
	_check("doy364 -> Dec31", SiteReportMetrics.month_day_from_doy(364) == Vector2i(12, 31))


func _test_monthly_aggregation() -> void:
	var ones := PackedFloat32Array()
	ones.resize(SiteReportMetrics.HOURS_PER_YEAR)
	ones.fill(1.0)
	var msum := SiteReportMetrics.monthly_sum(ones)
	_check("jan sum 744", _approx(msum[0], 744.0, 0.001), "got %f" % msum[0])   # 31*24
	_check("apr sum 720", _approx(msum[3], 720.0, 0.001), "got %f" % msum[3])   # 30*24
	_check("annual sum 8760", _approx(SiteReportMetrics.annual_sum(ones), 8760.0, 0.01))

	var twos := PackedFloat32Array()
	twos.resize(SiteReportMetrics.HOURS_PER_YEAR)
	twos.fill(2.0)
	var mmean := SiteReportMetrics.monthly_mean(twos)
	_check("mean = 2", _approx(mmean[5], 2.0, 0.001), "got %f" % mmean[5])
	_check("annual mean = 2", _approx(SiteReportMetrics.annual_mean(twos), 2.0, 0.001))


func _test_wet_days() -> void:
	# 0.2 mm at hour 0 of every January day -> 31 wet days in Jan, 0 elsewhere.
	var precip := PackedFloat32Array()
	precip.resize(SiteReportMetrics.HOURS_PER_YEAR)
	precip.fill(0.0)
	for d in range(31):
		precip[d * 24] = 0.2
	var wet := SiteReportMetrics.monthly_wet_days(precip)
	_check("jan wet 31", wet[0] == 31, "got %d" % wet[0])
	_check("feb wet 0", wet[1] == 0, "got %d" % wet[1])
	# Below-threshold trace (0.05 mm) does not count.
	var trace := PackedFloat32Array()
	trace.resize(SiteReportMetrics.HOURS_PER_YEAR)
	trace.fill(0.0)
	trace[0] = 0.05
	var wet2 := SiteReportMetrics.monthly_wet_days(trace)
	_check("trace not wet", wet2[0] == 0, "got %d" % wet2[0])


func _test_windrose() -> void:
	_check("sector N (0deg)", SiteReportMetrics.windrose_sector_index(0.0, 16) == 0)
	_check("sector E (90deg)", SiteReportMetrics.windrose_sector_index(90.0, 16) == 4)
	_check("sector S (180deg)", SiteReportMetrics.windrose_sector_index(180.0, 16) == 8)
	_check("sector W (270deg)", SiteReportMetrics.windrose_sector_index(270.0, 16) == 12)
	_check("sector NE (45deg)", SiteReportMetrics.windrose_sector_index(45.0, 16) == 2)
	_check("sector wrap 350->N", SiteReportMetrics.windrose_sector_index(350.0, 16) == 0)
	_check("sector 8 E", SiteReportMetrics.windrose_sector_index(90.0, 8) == 2)
	var labels := SiteReportMetrics.sector_labels(16)
	_check("label[0] N", labels[0] == "N")
	_check("label[4] E", labels[4] == "E")
	_check("label[8] S", labels[8] == "S")
	_check("label[12] W", labels[12] == "W")


func _test_derived_scalars() -> void:
	_check("cap factor full", _approx(SiteReportMetrics.capacity_factor(8760.0, 1.0), 1.0, 1e-4))
	_check("cap factor quarter", _approx(SiteReportMetrics.capacity_factor(2190.0, 1.0), 0.25, 1e-4))
	_check("cap factor zero peak", SiteReportMetrics.capacity_factor(100.0, 0.0) == 0.0)
	_check("psh", _approx(SiteReportMetrics.peak_sun_hours(1825.0), 5.0, 1e-4))


func _test_data_round_trip() -> void:
	var d := SiteReportData.new()
	d.site_label = "Test Site"
	d.latitude = 33.3561
	d.longitude = -115.7366
	d.year = 2025
	d.pv_peak_kw = 3.96
	d.pv_annual_kwh = 6543.2
	d.pv_capacity_factor = 0.19
	d.solar_annual_kwh_m2 = 2100.0
	d.wind_turbine_count = 2
	d.precip_annual_mm = 88.0
	for i in range(12):
		d.pv_monthly_kwh[i] = float(i) * 10.0
		d.precip_wet_days[i] = i
	d.windrose_freq[3] = 0.25
	var round := SiteReportData.from_dict(d.to_dict())
	_check("rt label", round.site_label == "Test Site")
	_check("rt lat", _approx(round.latitude, 33.3561, 1e-4))
	_check("rt year", round.year == 2025)
	_check("rt pv annual", _approx(round.pv_annual_kwh, 6543.2, 0.1))
	_check("rt pv monthly", _approx(round.pv_monthly_kwh[5], 50.0, 1e-3))
	_check("rt wet days", round.precip_wet_days[7] == 7)
	_check("rt windrose", _approx(round.windrose_freq[3], 0.25, 1e-4))
	_check("rt turbine count", round.wind_turbine_count == 2)


## Force-compile the lazily-loaded UI scripts (no class_name → not parsed at
## import) so GDScript errors surface offline instead of only when opened.
func _test_ui_scripts_compile() -> void:
	var panel_script: Script = load("res://scenes/ui/site_report_panel.gd")
	_check("panel script loads", panel_script != null)
	if panel_script != null:
		var inst := Control.new()
		inst.set_script(panel_script)
		_check("panel can_instantiate", panel_script.can_instantiate())
		_check("panel has toggle", inst.has_method("toggle"))
		_check("panel has bind_timeline", inst.has_method("bind_timeline"))
		_check("panel has open", inst.has_method("open"))
		inst.free()
	var charts_script: Script = load("res://scenes/ui/site_report_charts.gd")
	_check("charts script loads", charts_script != null)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


func _approx(a: float, b: float, eps: float) -> bool:
	return absf(a - b) <= eps


## Ratings, bands and scores (SitePotential).
func _test_potential() -> void:
	_check("solar 1500 is Good", SitePotential.rating_word(SitePotential.rating_index("solar", 1500.0)) == "Good")
	_check("solar 700 is Poor", SitePotential.rating_index("solar", 700.0) == 0)
	_check("solar 1800 is Excellent", SitePotential.rating_index("solar", 1800.0) == 4)
	_check("wind 600 is Low", SitePotential.rating_word(SitePotential.rating_index("wind", 600.0)) == "Low")
	_check("hydro 500 W is Moderate", SitePotential.rating_word(SitePotential.rating_index("hydro", 500.0)) == "Moderate")
	_check("biomass 8 is Moderate", SitePotential.rating_word(SitePotential.rating_index("biomass", 8.0)) == "Moderate")
	_check("unknown value has no rating", SitePotential.rating_index("wind", NAN) == -1)
	_check("unknown word", SitePotential.rating_word(-1) == SitePotential.UNKNOWN)
	for src in SitePotential.SOURCES:
		var bands: Array = SitePotential.BANDS[src]
		_check("%s has four band edges, rising" % src, bands.size() == 4 and float(bands[0]) < float(bands[1])
			and float(bands[1]) < float(bands[2]) and float(bands[2]) < float(bands[3]))
		var prev := -1.0
		var mono := true
		for i in 60:
			var sc := SitePotential.score(src, float(bands[3]) * 1.6 * float(i) / 59.0)
			if sc < prev - 1e-6 or sc < 0.0 or sc > 1.0:
				mono = false
			prev = sc
		_check("%s score rises 0..1" % src, mono)
		_check("%s score at a band edge" % src, _approx(SitePotential.score(src, float(bands[1])), 0.4, 1e-3))
	# The reference turbine: nothing below cut-in, its rating at rated wind.
	_check("ref turbine still in calm", SitePotential.wind_ref_kw(1.0, 10.0) == 0.0)
	_check("ref turbine at most 1 kW", SitePotential.wind_ref_kw(14.0, 10.0) <= 1.0 + 1e-6
		and SitePotential.wind_ref_kw(14.0, 10.0) > 0.9)
	_check("taller tower makes more", SitePotential.wind_ref_kw(5.0, 30.0) > SitePotential.wind_ref_kw(5.0, 10.0))
	_check("capacity factor", _approx(SitePotential.capacity_factor(876.0), 0.1, 1e-6))
	# assess: four rows in order, unknown without weather.
	var d := SiteReportData.new()
	var rows := SitePotential.assess(d, {"known": false})
	_check("four ratings", rows.size() == 4 and str(rows[0]["id"]) == "solar" and str(rows[3]["id"]) == "biomass")
	_check("no weather: wind unknown", int(rows[1]["rating"]) == -1 and int(rows[2]["rating"]) == -1)
	d.has_weather = true
	d.solar_kwh_per_kwp = 1500.0
	d.wind_ref_kwh_per_kw = PackedFloat32Array([400.0, 600.0, 800.0])
	d.temp_annual_mean_c = 10.0
	d.precip_annual_mm = 800.0
	rows = SitePotential.assess(d, {"known": true, "power_w": 2500.0, "streams": [{"drop_m": 12.0, "q_lps": 40.0}], "best": "stream", "relief_m": 40.0})
	_check("assess solar Good", str(rows[0]["word"]) == "Good")
	_check("assess wind Low at the 20 m tower", str(rows[1]["word"]) == "Low" and _approx(float(rows[1]["value"]), 600.0, 0.01))
	_check("assess hydro shown in kW", str(rows[2]["shown"]) == "2.5" and str(rows[2]["unit"]).begins_with("kW"))
	_check("assess biomass known", int(rows[3]["rating"]) >= 0)


## Hydro and biomass by hand.
func _test_hydro_and_biomass() -> void:
	# P = rho g Q H eta: 10 L/s over 20 m at 50 % = 1000 * 9.80665 * 0.01 * 20 * 0.5 = 980.665 W.
	_check("hydro power by hand", _approx(SitePotential.hydro_power_w(10.0, 20.0), 980.665, 0.01))
	# 1 ha, 1000 mm, a quarter runs off: 2500 m3 a year = 0.07927 L/s.
	_check("runoff by hand", _approx(SitePotential.runoff_lps(10000.0, 1000.0), 2.5e6 / 31536000.0, 1e-5))
	# 1000 m3 held 10 m up: 1e6 kg * 9.80665 * 10 J * 0.5 / 3.6e6 = 13.62 kWh.
	_check("stored energy by hand", _approx(SitePotential.stored_kwh(1.0e6, 10.0), 13.6204, 0.001))
	var survey := {"known": true, "relief_m": 30.0, "area_m2": 100000.0, "radius_m": 178.0,
		"streams": [{"id": "a", "name": "Small", "base_lps": 2.0, "catchment_m2": 0.0, "drop_m": 5.0, "length_m": 100.0},
			{"id": "b", "name": "Big", "base_lps": 20.0, "catchment_m2": 0.0, "drop_m": 15.0, "length_m": 300.0}],
		"bodies": [{"label": "Pond", "head_m": 10.0, "volume_l": 1.0e6, "area_m2": 500.0, "dist_m": 50.0}]}
	var h := SitePotential.hydro(survey, 1000.0)
	_check("hydro known", bool(h["known"]))
	_check("streams sorted by power", str(h["streams"][0]["name"]) == "Big")
	_check("rated on the best stream, not the sum", _approx(float(h["stream_w"]),
		SitePotential.hydro_power_w(20.0, 15.0), 0.01))
	_check("best is the stream", str(h["best"]) == "stream" and _approx(float(h["power_w"]), float(h["stream_w"]), 1e-3))
	_check("stored kWh of the pond", _approx(float(h["stored_kwh"]), 13.6204, 0.001))
	_check("kWh a year = W x 8.76", _approx(float(h["kwh_year"]), float(h["power_w"]) * 8.76, 0.01))
	survey["streams"] = []
	h = SitePotential.hydro(survey, 1000.0)
	_check("no stream: rain on the site", str(h["best"]) == "runoff" and float(h["power_w"]) > 0.0
		and _approx(float(h["power_w"]), SitePotential.hydro_power_w(SitePotential.runoff_lps(100000.0, 1000.0), 15.0), 1e-3))
	_check("no survey: unknown", not bool(SitePotential.hydro({}, 1000.0)["known"]))
	# Miami model (Lieth 1975): at 10 C and 800 mm the temperature limit is
	# 3000 / (1 + e^(1.315 - 1.19)) = 1406.4 and the rain limit 3000 (1 - e^-0.5312) = 1236.3.
	_check("Miami NPP by hand", _approx(SitePotential.npp_g_m2(10.0, 800.0), 1236.3, 1.0))
	var bio := SitePotential.biomass(10.0, 800.0)
	_check("biomass t/ha", _approx(float(bio["npp_t_ha"]), 12.363, 0.02))
	_check("biomass limited by rain", str(bio["limit"]).contains("rain"))
	_check("cold site limited by temperature", not str(SitePotential.biomass(-5.0, 2000.0)["limit"]).contains("rain"))
	_check("fuel is a share of growth", _approx(float(bio["fuel_t_ha"]),
		float(bio["npp_t_ha"]) * SitePotential.BIOMASS_HARVEST_SHARE, 1e-4))
	_check("desert grows little", SitePotential.rating_index("biomass", float(SitePotential.biomass(22.0, 80.0)["npp_t_ha"])) == 0)


## The fields added for the potential ratings and the month scrubber.
func _test_new_data_fields() -> void:
	var d := SiteReportData.new()
	_check("data version 2", SiteReportData.VERSION == 2)
	d.solar_kwh_per_kwp = 1432.5
	d.solar_monthly_kwh_per_kwp[6] = 180.0
	d.wind_ref_kwh_per_kw = PackedFloat32Array([300.0, 500.0, 650.0])
	d.wind_ref_monthly_kwh_per_kw[0] = 70.0
	var n := d.windrose_sectors
	d.windrose_monthly_freq.resize(12 * n)
	d.windrose_monthly_mean_ms.resize(12 * n)
	d.windrose_monthly_freq.fill(0.0)
	d.windrose_monthly_mean_ms.fill(0.0)
	d.windrose_monthly_freq[3 * n + 5] = 0.4
	d.windrose_monthly_mean_ms[3 * n + 5] = 6.5
	d.windrose_freq[2] = 0.3
	var r := SiteReportData.from_dict(d.to_dict())
	_check("rt kWh/kWp", _approx(r.solar_kwh_per_kwp, 1432.5, 0.01) and _approx(r.solar_monthly_kwh_per_kwp[6], 180.0, 0.01))
	_check("rt wind kWh/kW", r.wind_ref_kwh_per_kw.size() == 3 and _approx(r.wind_ref_kwh_per_kw[1], 500.0, 0.01)
		and _approx(r.wind_ref_monthly_kwh_per_kw[0], 70.0, 0.01))
	var april := r.rose_for_month(3)
	_check("April's rose", (april["freq"] as PackedFloat32Array).size() == n
		and _approx((april["freq"] as PackedFloat32Array)[5], 0.4, 1e-4)
		and _approx((april["mean_ms"] as PackedFloat32Array)[5], 6.5, 1e-4))
	var year := r.rose_for_month(-1)
	_check("the year's rose", _approx((year["freq"] as PackedFloat32Array)[2], 0.3, 1e-4))
	var view: Script = load("res://scenes/ui/site_report_view.gd")
	_check("site view script loads", view != null and view.can_instantiate())
	var survey: Script = load("res://core/report/site_hydro_survey.gd")
	_check("survey script loads", survey != null)

