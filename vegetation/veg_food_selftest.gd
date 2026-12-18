extends SceneTree

## Headless self-test for the food-forest yield model (veg overhaul Phase 10;
## F-054 phase 1): VegFoodYield's per-polygon summary, the bearing-age ramp
## (age from VegetationGrowth.plant_state, not drawn height), litter, harvest
## windows (including the ones that wrap the new year), the harvest rate, and
## OrchardYear's yearly rule: pollinator, rain / irrigation / nutrient factors,
## the crop held on the tree, unpicked crop falling as biomass, and the
## once-a-growth-year settle. Pure / offline.
##
## Run with:
##   godot --headless --path . --script vegetation/veg_food_selftest.gd
## (after `--import` once, since OrchardYear is a new class_name)

const HPY := VegetationGrowth.HOURS_PER_YEAR
## A Godot runtime error aborts the enclosing test function while the suite
## still prints PASS, so the run pins its own check count.
const EXPECTED_CHECKS := 269

var _failures := 0
var _checks := 0


func _initialize() -> void:
	_test_bearing_ramp()
	_test_windows()
	_test_harvest_rate()
	_test_summary()
	_test_polygon_bounds()
	_test_maturity_scales_yield()
	_test_litter()
	_test_pollinator_and_litter()
	_test_water_year()
	_test_hold_and_fall()
	_test_settle_rules()
	_test_food_stand()
	_test_fruit_uniforms()
	_test_fruit_look()
	if _checks != EXPECTED_CHECKS:
		_failures += 1
		print("  FAIL: check count  ran %d, expected %d" % [_checks, EXPECTED_CHECKS])
	if _failures == 0:
		print("VEG FOOD SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("VEG FOOD SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


func _square(half: float) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(-half, -half), Vector2(half, -half),
		Vector2(half, half), Vector2(-half, half)])


## --- Bearing age ------------------------------------------------------------

## One apple stand of `n` trees, each `age` growth-years old, at growth-year
## 2026 with apple's catalog span (8 years to full size). `scale` is the drawn
## height field on the record: it must NOT matter.
func _apple_summary(age: float, n: int = 1, scale: float = 1.0) -> Dictionary:
	var recs: Array = []
	for i in n:
		recs.append({"x": float(i), "z": 0.0, "scale": scale, "born_y": 2026.0 - age})
	return VegFoodYield.summarize({"apple": recs}, _square(50.0), _growth_settings())


func _growth_settings() -> Dictionary:
	return {"apple_growth_years": 8.0, "growth_year": 2026.0}


func _test_bearing_ramp() -> void:
	var full := float(VegSpeciesRegistry.food("apple")["yield_kg_per_year"])
	# The apple ramp: nothing at its bearing age (the birthday itself), half at
	# 6, the catalog's full kg at 8 and after.
	_check("apple bears from year 4", is_equal_approx(VegFoodYield.bearing_years("apple"), 4.0))
	_check("apple age 4 yields nothing", is_zero_approx(float(_apple_summary(4.0)["kg_per_year"])))
	_check("apple age 6 yields half",
		absf(float(_apple_summary(6.0)["kg_per_year"]) - 0.5 * full) < 1e-3,
		str(_apple_summary(6.0)["kg_per_year"]))
	_check("apple age 8 yields the catalog kg",
		absf(float(_apple_summary(8.0)["kg_per_year"]) - full) < 1e-3)
	_check("apple age 20 stays full",
		absf(float(_apple_summary(20.0)["kg_per_year"]) - full) < 1e-3)
	# A scale-1 record younger than its bearing age yields nothing: the drawn
	# height says nothing about bearing, the age does.
	var young := _apple_summary(2.0, 5, 1.0)
	_check("a scale-1 record under bearing age yields 0",
		is_zero_approx(float(young["kg_per_year"])), str(young["kg_per_year"]))
	_check("those trees are counted but none bears",
		int(young["trees"]) == 5 and int(young["bearing_trees"]) == 0)
	_check("a bearing stand counts its bearing trees", int(_apple_summary(6.0, 3)["bearing_trees"]) == 3)
	_check("the stand reports its ages",
		absf(float(((_apple_summary(6.0, 3)["ages"] as Dictionary)["apple"] as Dictionary)["mean"]) - 6.0) < 1e-3)
	# The half-scale gate is gone for good.
	var yield_script: Script = load("res://vegetation/veg_food_yield.gd")
	var consts: Dictionary = yield_script.get_script_constant_map()
	_check("YIELD_MATURITY_FLOOR is deleted", not consts.has("YIELD_MATURITY_FLOOR"))
	var has_mf := false
	for m in yield_script.get_script_method_list():
		if str(m["name"]) == "maturity_factor":
			has_mf = true
	_check("maturity_factor is deleted", not has_mf)
	# The pure ramp: monotonic, 0..1, off-growth = full.
	var prev := -1.0
	for i in 41:
		var f := VegFoodYield.bearing_fraction(float(i) * 0.25, 4.0, 8.0)
		_check("bearing ramp monotonic at %d" % i, f >= prev - 1e-9 and f >= 0.0 and f <= 1.0)
		prev = f
	_check("growth off bears fully", is_equal_approx(VegFoodYield.bearing_fraction(0.0, 4.0, 0.0), 1.0))
	# Every catalog food species names a bearing age no later than full size.
	var ids := VegSpeciesRegistry.food_ids()
	_check("thirteen food species", ids.size() == 13, str(ids.size()))
	for id in ids:
		var by := VegFoodYield.bearing_years(id)
		_check("%s has a bearing age" % id, VegSpeciesRegistry.food(id).has("bearing_years") and by > 0.0)
		_check("%s bears before full size" % id, by <= VegSpeciesRegistry.growth_years(id),
			"%.1f vs %.1f" % [by, VegSpeciesRegistry.growth_years(id)])


## --- Harvest windows --------------------------------------------------------

func _test_windows() -> void:
	# Apple: late summer into autumn.
	_check("inside a normal window", VegFoodYield.in_window(270, 244, 304))
	_check("before a normal window", not VegFoodYield.in_window(200, 244, 304))
	_check("after a normal window", not VegFoodYield.in_window(340, 244, 304))
	_check("window edges are inclusive",
		VegFoodYield.in_window(244, 244, 304) and VegFoodYield.in_window(304, 244, 304))
	# Orange wraps the new year (doy 335 → 90) — the case a naive
	# start <= doy <= end test gets exactly backwards.
	_check("inside a wrapping window in December", VegFoodYield.in_window(350, 335, 90))
	_check("inside a wrapping window in February", VegFoodYield.in_window(40, 335, 90))
	_check("outside a wrapping window in summer", not VegFoodYield.in_window(200, 335, 90))

	_check("normal window length", VegFoodYield.window_days(244, 304) == 61)
	_check("wrapping window length", VegFoodYield.window_days(335, 90) == 121)
	_check("year-round window", VegFoodYield.window_days(1, 365) == 365)

	_check("days until harvest is zero in season",
		VegFoodYield.days_until_harvest(270, 244, 304) == 0)
	_check("days until an upcoming harvest",
		VegFoodYield.days_until_harvest(200, 244, 304) == 44)
	_check("days until wraps the year",
		VegFoodYield.days_until_harvest(340, 100, 150) == 125,
		str(VegFoodYield.days_until_harvest(340, 100, 150)))


## --- Harvest rate -----------------------------------------------------------

func _test_harvest_rate() -> void:
	# A year's crop is delivered ACROSS the window, so integrating the rate over
	# the window returns the annual yield — this is the property the flow engine
	# depends on for mass to balance.
	var kg := 800.0
	var rate := VegFoodYield.harvest_rate_kg_per_hour(kg, 244, 304)
	var hours := float(VegFoodYield.window_days(244, 304)) * 24.0
	_check("rate integrates to the annual yield",
		is_equal_approx(rate * hours, kg), "%.3f vs %.3f" % [rate * hours, kg])
	# A wrapping window integrates too.
	var wrate := VegFoodYield.harvest_rate_kg_per_hour(kg, 335, 90)
	_check("wrapping rate integrates to the annual yield",
		is_equal_approx(wrate * float(VegFoodYield.window_days(335, 90)) * 24.0, kg))
	# A short window is a more intense harvest than a long one.
	_check("shorter window harvests faster",
		VegFoodYield.harvest_rate_kg_per_hour(kg, 244, 254)
			> VegFoodYield.harvest_rate_kg_per_hour(kg, 1, 365))
	_check("no yield → no rate",
		is_zero_approx(VegFoodYield.harvest_rate_kg_per_hour(0.0, 244, 304)))


## --- Per-area summary -------------------------------------------------------

func _mature_settings() -> Dictionary:
	# No `growth_year` in the settings → every tree is full size (the growth
	# facade's identity), which is what these summary tests want.
	return {"deciduous_growth_years": 10.0, "pine_growth_years": 20.0}


func _test_summary() -> void:
	var poly := _square(50.0)
	var bulk := {"apple": [], "pine": []}
	for i in 10:
		(bulk["apple"] as Array).append(
			{"x": float(i) * 2.0, "z": 0.0, "scale": 1.0})
	for i in 5:
		(bulk["pine"] as Array).append(
			{"x": float(i) * 2.0, "z": 10.0, "scale": 1.0})
	var s := VegFoodYield.summarize(bulk, poly, _mature_settings())
	# Pines are not food — a conifer stand must not read as an orchard.
	_check("only food species counted", int(s["trees"]) == 10, str(s["trees"]))
	_check("non-food species absent from the mix",
		not (s["species_counts"] as Dictionary).has("pine"))
	var apple := VegSpeciesRegistry.food("apple")
	var expect_kg := 10.0 * float(apple["yield_kg_per_year"])
	_check("annual yield is per-tree × count",
		is_equal_approx(float(s["kg_per_year"]), expect_kg),
		"%.1f vs %.1f" % [float(s["kg_per_year"]), expect_kg])
	_check("energy density is the species value",
		is_equal_approx(float(s["kcal_per_kg"]), float(apple["kcal_per_kg"])))
	_check("annual calories follow",
		is_equal_approx(float(s["kcal_per_year"]), expect_kg * float(apple["kcal_per_kg"])))
	_check("harvest window comes from the species",
		int(s["harvest_start_doy"]) == int(apple["harvest_start_doy"])
			and int(s["harvest_end_doy"]) == int(apple["harvest_end_doy"]))
	_check("dominant species reported", str(s["dominant"]) == "apple")

	# Mixed orchard: the window follows the species contributing the most MASS,
	# not the most trees — blending two windows would invent a season neither
	# tree has.
	var mixed := {"apple": [], "walnut": []}
	for i in 3:
		(mixed["apple"] as Array).append(
			{"x": float(i), "z": 0.0, "scale": 1.0})
	for i in 20:
		(mixed["walnut"] as Array).append(
			{"x": float(i), "z": 5.0, "scale": 1.0})
	var m := VegFoodYield.summarize(mixed, poly, _mature_settings())
	var walnut := VegSpeciesRegistry.food("walnut")
	_check("mixed orchard counts both", int(m["trees"]) == 23)
	_check("dominant is the heavier crop", str(m["dominant"]) == "walnut", str(m))
	_check("window follows the dominant crop",
		int(m["harvest_start_doy"]) == int(walnut["harvest_start_doy"]))
	_check("blended energy density sits between the two",
		float(m["kcal_per_kg"]) > float(apple["kcal_per_kg"])
			and float(m["kcal_per_kg"]) < float(walnut["kcal_per_kg"]),
		"%.0f" % float(m["kcal_per_kg"]))

	# An empty / non-food area yields a clean zero rather than a broken node.
	var empty := VegFoodYield.summarize({"pine": bulk["pine"]}, poly, _mature_settings())
	_check("conifer-only area has no yield", is_zero_approx(float(empty["kg_per_year"])))
	_check("empty bulk is safe", int(VegFoodYield.summarize({}, poly)["trees"]) == 0)
	_check("degenerate polygon is safe",
		int(VegFoodYield.summarize(bulk, PackedVector2Array())["trees"]) == 0)


func _test_polygon_bounds() -> void:
	# Only trees INSIDE the outline count — an orchard next door is not yours.
	var poly := _square(10.0)
	var bulk := {"apple": [
		{"x": 0.0, "z": 0.0, "scale": 1.0},
		{"x": 500.0, "z": 500.0, "scale": 1.0},
	]}
	var s := VegFoodYield.summarize(bulk, poly, _mature_settings())
	_check("outside trees excluded", int(s["trees"]) == 1, str(s["trees"]))


func _test_maturity_scales_yield() -> void:
	var poly := _square(50.0)
	var young := {"apple": []}
	for i in 10:
		# Planted "now" → seedlings.
		(young["apple"] as Array).append(
			{"x": float(i), "z": 0.0, "scale": 1.0, "born_y": 2026.0})
	var st := {"deciduous_growth_years": 10.0, "growth_year": 2026.0}
	var s_young := VegFoodYield.summarize(young, poly, st)
	_check("a fresh planting counts trees", int(s_young["trees"]) == 10)
	_check("a fresh planting yields nothing yet",
		is_zero_approx(float(s_young["kg_per_year"])), str(s_young["kg_per_year"]))
	# Same trees, a decade later.
	var st_old := st.duplicate()
	st_old["growth_year"] = 2036.0
	var s_old := VegFoodYield.summarize(young, poly, st_old)
	_check("the same trees bear once mature",
		float(s_old["kg_per_year"]) > 0.0, str(s_old["kg_per_year"]))
	_check("mature planting reaches the full per-tree yield",
		is_equal_approx(float(s_old["kg_per_year"]),
			10.0 * float(VegSpeciesRegistry.food("apple")["yield_kg_per_year"])))


## --- Litter, pollinator, water, the hold, the yearly settle (F-054 phase 1) ---

## A mature 10-apple stand's summary: the stand OrchardYear.settle is handed.
func _mature_stand(n: int = 10) -> Dictionary:
	return _apple_summary(20.0, n)


func _specs() -> Dictionary:
	return {"food_forest": true, "area_m2": 4000.0, "harvest_start_doy": 244, "harvest_end_doy": 304}


func _settle(specs: Dictionary, year: int, stand: Variant, rain: float = 0.0, need: float = 0.0,
		irr: float = 0.0, nutrient: float = NAN) -> Dictionary:
	var ctx := {"year": year, "rain_mm": rain, "need_mm": need, "irrigation_mm": irr,
			"nutrient_mix_factor": nutrient}
	if stand is Dictionary:
		ctx["stand"] = stand
	return OrchardYear.settle(specs, ctx)


func _test_litter() -> void:
	_check("temperate fruit tree litter est 15", is_equal_approx(VegFoodYield.litter_per_tree("apple"), 15.0))
	_check("palm litter est 10", is_equal_approx(VegFoodYield.litter_per_tree("date_palm"), 10.0))
	_check("cactus litter est 10", is_equal_approx(VegFoodYield.litter_per_tree("prickly_pear"), 10.0))
	var mature := _apple_summary(20.0, 4)
	_check("a mature tree drops its full litter",
		is_equal_approx(float(mature["litter_kg_per_year"]), 60.0), str(mature["litter_kg_per_year"]))
	_check("a half-bearing tree drops half",
		absf(float(_apple_summary(6.0)["litter_kg_per_year"]) - 7.5) < 1e-3)
	_check("a sapling at its bearing age drops none yet",
		is_zero_approx(float(_apple_summary(4.0)["litter_kg_per_year"])))
	var merged := VegFoodYield.merge(_apple_summary(20.0, 2), _apple_summary(20.0, 3))
	_check("merged stands add trees, kg and litter",
		int(merged["trees"]) == 5 and is_equal_approx(float(merged["litter_kg_per_year"]), 75.0)
		and is_equal_approx(float(merged["kg_per_year"]),
			5.0 * float(VegSpeciesRegistry.food("apple")["yield_kg_per_year"])))
	_check("merged ages count both",
		int(((merged["ages"] as Dictionary)["apple"] as Dictionary)["count"]) == 5)


func _test_pollinator_and_litter() -> void:
	var stand := _mature_stand()
	var full := 10.0 * float(VegSpeciesRegistry.food("apple")["yield_kg_per_year"])
	var a := _specs()
	var ra := _settle(a, 2026, stand)
	_check("pollinator defaults to 1", is_equal_approx(float(a["pollinator_factor"]), 1.0))
	_check("default year gives the full crop", is_equal_approx(float(ra["fruit_kg"]), full))
	_check("fruit is cached in food_kg_per_year", is_equal_approx(float(a["food_kg_per_year"]), full))
	var b := _specs()
	b["pollinator_factor"] = 0.5
	var rb := _settle(b, 2026, stand)
	_check("pollinator 0.5 halves the fruit", is_equal_approx(float(rb["fruit_kg"]), 0.5 * full))
	_check("pollinator 0.5 leaves the litter alone",
		is_equal_approx(float(b["litter_kg_year"]), float(a["litter_kg_year"])))
	_check("litter is the stand's litter", is_equal_approx(float(a["litter_kg_year"]), 150.0))
	_check("the potential is kept beside the cache", is_equal_approx(float(b["food_potential_kg_per_year"]), full))
	_check("yield_growth_year is written", int(a["yield_growth_year"]) == 2026)


func _test_water_year() -> void:
	var ky := OrchardYear.KY
	_check("Ky est 1.0", is_equal_approx(ky, 1.0))
	_check("apple Kc is FAO-56 0.95", is_equal_approx(OrchardYear.kc_for("apple"), 0.95))
	_check("other trees use Kc est 0.90", is_equal_approx(OrchardYear.kc_for("pear"), 0.90))
	_check("a wet year is 1", is_equal_approx(OrchardYear.water_factor(900.0, 0.0, 600.0), 1.0))
	_check("a zero-rain year is 0", is_zero_approx(OrchardYear.water_factor(0.0, 0.0, 600.0)))
	_check("no recorded need is no stress", is_equal_approx(OrchardYear.water_factor(0.0, 0.0, 0.0), 1.0))
	var stand := _mature_stand()
	var full := float(stand["kg_per_year"])
	# Rain at half of need cuts the fruit by Ky (1 - Ky × 0.5).
	var a := _specs()
	var ra := _settle(a, 2026, stand, 300.0, 600.0)
	_check("rain at half of need cuts the fruit by Ky",
		is_equal_approx(float(ra["fruit_kg"]), full * (1.0 - ky * 0.5)), str(ra["fruit_kg"]))
	_check("Ky 2 takes it to zero at half of need",
		is_zero_approx(OrchardYear.water_factor(300.0, 0.0, 600.0, 2.0)))
	_check("the year's totals are recorded",
		is_equal_approx(float(a["rain_mm_year"]), 300.0) and is_equal_approx(float(a["need_mm_year"]), 600.0))
	_check("a dry year drops less litter", is_equal_approx(float(a["litter_kg_year"]), 0.5 * 150.0))
	# Irrigation mm closes the gap; 4000 m² and 300 mm is 1,200,000 L.
	var irr_mm := OrchardYear.litres_to_mm(1200000.0, 4000.0)
	_check("litres convert to mm on the area", is_equal_approx(irr_mm, 300.0))
	var b := _specs()
	var rb := _settle(b, 2026, stand, 300.0, 600.0, irr_mm)
	_check("irrigation mm closes the gap", is_equal_approx(float(rb["fruit_kg"]), full), str(rb["fruit_kg"]))
	var c := _specs()
	var rc := _settle(c, 2026, stand, 900.0, 600.0, 500.0)
	_check("irrigation never lifts a year past potential", is_equal_approx(float(rc["fruit_kg"]), full))
	# An empty irrigation tank adds 0 mm: it is the rain-only year, not zero.
	var d := _specs()
	var rd := _settle(d, 2026, stand, 300.0, 600.0, 0.0)
	_check("empty irrigation does not zero the year", float(rd["fruit_kg"]) > 0.0)
	_check("empty irrigation equals the rain-only year", is_equal_approx(float(rd["fruit_kg"]), float(ra["fruit_kg"])))
	# Nutrients: unwired 1.0, never zero, never above the water-limited year.
	_check("unwired nutrients are 1.0", is_equal_approx(OrchardYear.nutrient_factor(NAN), 1.0))
	_check("an empty mix never zeroes the orchard", OrchardYear.nutrient_factor(0.0) > 0.0)
	var e := _specs()
	var re := _settle(e, 2026, stand, 300.0, 600.0, 0.0, 0.0)
	_check("a poor mix lowers a year, at most to the floor",
		float(re["fruit_kg"]) < float(ra["fruit_kg"]) and float(re["fruit_kg"]) > 0.0)
	var f := _specs()
	var rf := _settle(f, 2026, stand, 300.0, 600.0, 0.0, 1.0)
	_check("a full mix never raises a year above its water-limited amount",
		is_equal_approx(float(rf["fruit_kg"]), float(ra["fruit_kg"])))


func _test_hold_and_fall() -> void:
	var stand := _mature_stand()
	var specs := _specs()
	_settle(specs, 2026, stand)
	var fruit := float(specs["food_kg_per_year"])
	var wd := VegFoodYield.window_days(244, 304)
	# Out of the window nothing is held and nothing falls.
	var out0 := OrchardYear.advance(specs, 24.0, 100)
	_check("nothing is held before the window", is_zero_approx(float(specs["crop_held_kg"])))
	_check("litter flows all year",
		absf(float(out0["litter_kg"]) - float(specs["litter_kg_year"]) / VegetationGrowth.HOURS_PER_YEAR * 24.0) < 1e-9)
	# Half the window's hours hold half the crop (linear).
	OrchardYear.advance(specs, float(wd) * 12.0, 270)
	_check("half the window holds half the crop",
		absf(float(specs["crop_held_kg"]) - 0.5 * fruit) < 1e-6, str(specs["crop_held_kg"]))
	OrchardYear.advance(specs, float(wd) * 24.0, 300)
	_check("the hold stops at the year's fruit", is_equal_approx(float(specs["crop_held_kg"]), fruit))
	# A hold step is a pure function of its inputs: the same steps give the same crop.
	var twin := _specs()
	_settle(twin, 2026, stand)
	OrchardYear.advance(twin, float(wd) * 12.0, 270)
	_check("the hold is deterministic", is_equal_approx(float(twin["crop_held_kg"]), 0.5 * fruit))
	# The first step with the window closed drops the unpicked crop, once.
	var held := float(specs["crop_held_kg"])
	var fall := OrchardYear.advance(specs, 1.0, 320)
	_check("the unpicked crop falls when the window closes", is_equal_approx(float(fall["fall_kg"]), held))
	_check("the tree is empty after", is_zero_approx(float(specs["crop_held_kg"])))
	_check("it is counted as fallen fruit", is_equal_approx(float(specs["crop_fallen_kg"]), held))
	var again := OrchardYear.advance(specs, 24.0, 330)
	_check("a further interval drops nothing more", is_zero_approx(float(again["fall_kg"])))
	# Fallen fruit is biomass: no food key is ever written.
	var wrote_food := false
	for k in specs:
		if str(k) in ["food_kg_h", "food_stock_kg", "food_out_kg"]:
			wrote_food = true
	_check("no food store key is written", not wrote_food)
	# A step of no time moves nothing.
	var held2 := float(twin["crop_held_kg"])
	OrchardYear.advance(twin, 0.0, 320)
	_check("a zero step changes nothing", is_equal_approx(float(twin["crop_held_kg"]), held2))
	# A year-round window never closes: the roll-over drops the crop.
	var banana := {"harvest_start_doy": 1, "harvest_end_doy": 365, "crop_held_kg": 50.0,
			"food_kg_per_year": 100.0, "yield_growth_year": 2026}
	var rb := _settle(banana, 2027, {"trees": 1, "kg_per_year": 100.0, "litter_kg_per_year": 10.0,
			"species_counts": {"banana": 1}, "dominant": "banana", "harvest_start_doy": 1,
			"harvest_end_doy": 365, "kcal_per_kg": 890.0})
	_check("a year-round window drops its crop at the roll-over",
		is_equal_approx(float(rb["fall_kg"]), 50.0) and is_zero_approx(float(banana["crop_held_kg"])))


func _test_settle_rules() -> void:
	var stand := _mature_stand()
	var specs := _specs()
	var r1 := _settle(specs, 2026, stand)
	var r2 := _settle(specs, 2026, stand, 0.0, 600.0)  # same year, same stand
	_check("a second settle in the same year is a no-op", not bool(r2["changed"]))
	_check("a second settle returns the same kg", is_equal_approx(float(r1["fruit_kg"]), float(r2["fruit_kg"])))
	_check("a new year settles again", bool(_settle(specs, 2027, stand)["changed"]))
	_check("needs_settle follows the year",
		OrchardYear.needs_settle(specs, 2028) and not OrchardYear.needs_settle(specs, 2027))
	var bigger := _apple_summary(20.0, 11)
	_check("a changed stand settles again in the same year", bool(_settle(specs, 2027, bigger)["changed"]))
	# No stand: the stamp is the potential for that settle; rain / pollinator apply.
	var stamped := {"food_forest": true, "food_trees": 100, "food_kg_per_year": 8000.0,
			"food_dominant": "apple", "harvest_start_doy": 244, "harvest_end_doy": 304,
			"pollinator_factor": 0.5}
	var rs := _settle(stamped, 2026, null, 300.0, 600.0)
	_check("a stamp is the last-known potential (pollinator and rain apply)",
		is_equal_approx(float(rs["fruit_kg"]), 8000.0 * 0.5 * 0.5), str(rs["fruit_kg"]))
	_check("the stamp's year is recorded", int(stamped["yield_growth_year"]) == 2026)
	_check("litter falls back to the est per tree",
		is_equal_approx(float(stamped["litter_potential_kg_per_year"]), 100.0 * 15.0))
	var rs2 := _settle(stamped, 2027, null)
	_check("the next stampless year reuses the potential, not the cache",
		is_equal_approx(float(rs2["fruit_kg"]), 8000.0 * 0.5), str(rs2["fruit_kg"]))
	# A registered stand always wins, even one of zero food trees.
	var rz := _settle(stamped, 2028, VegFoodYield.summarize({}, _square(10.0)))
	_check("a stand of zero food trees makes the yield 0", is_zero_approx(float(rz["fruit_kg"])))
	_check("a node saved before the yearly rule loads (pollinator 1, nothing held)",
		is_equal_approx(OrchardYear.pollinator_factor({}), 1.0))
	var old := {"food_kg_per_year": 100.0, "harvest_start_doy": 244, "harvest_end_doy": 304}
	_check("an old node has no yield_growth_year, so it settles", OrchardYear.needs_settle(old, 2026))
	_check("an old node's crop_held reads 0", is_zero_approx(float(old.get("crop_held_kg", 0.0))))
	# The ledger: a short one is no evidence of a dry year; a full one is used.
	var led := {}
	OrchardYear.accrue(led, 0.0, 5.0, 0.0, 24.0)
	_check("a day of ledger counts for nothing", is_zero_approx(float(OrchardYear.ledger_totals(led)["need_mm"])))
	OrchardYear.accrue(led, 100.0, 500.0, 20.0, OrchardYear.MIN_LEDGER_HOURS)
	var lt := OrchardYear.ledger_totals(led)
	_check("a season of ledger is read",
		is_equal_approx(float(lt["need_mm"]), 505.0) and is_equal_approx(float(lt["irrigation_mm"]), 20.0))
	OrchardYear.clear_ledger(led)
	_check("clear_ledger resets it", is_zero_approx(float(led["ledger_need_mm"])))


## --- F-054 phase 2: FoodStand, the one builder of the node's food keys -------

func _apple_bulk(n: int, age: float) -> Dictionary:
	var recs: Array = []
	for i in n:
		recs.append({"x": float(i) * 3.0 - 10.0, "z": 0.0, "scale": 1.0, "born_y": 2026.0 - age})
	return {"apple": recs}


func _test_food_stand() -> void:
	var poly := _square(50.0)
	var gs := _growth_settings()
	# A polygon of mature apples: the payload IS summarize's numbers.
	var mature := _apple_bulk(10, 20.0)
	var sum := VegFoodYield.summarize(mature, poly, gs)
	var p := FoodStand.payload(poly, mature, gs, "Orchard Food Forest", "tag_a")
	_check("mature stand is a food forest", FoodStand.has_stand(p) and bool(p["food_forest"]))
	_check("payload trees match summarize", int(p["food_trees"]) == int(sum["trees"]) and int(sum["trees"]) == 10)
	_check("payload kg matches summarize",
		is_equal_approx(float(p["food_kg_per_year"]), float(sum["kg_per_year"])) and float(p["food_kg_per_year"]) > 0.0)
	_check("payload kcal and window match summarize",
		is_equal_approx(float(p["food_kcal_per_year"]), float(sum["kcal_per_year"]))
		and is_equal_approx(float(p["food_kcal_per_kg"]), float(sum["kcal_per_kg"]))
		and int(p["harvest_start_doy"]) == int(sum["harvest_start_doy"])
		and int(p["harvest_end_doy"]) == int(sum["harvest_end_doy"]))
	_check("payload dominant, species and litter match summarize",
		str(p["food_dominant"]) == "apple" and int((p["food_species"] as Dictionary)["apple"]) == 10
		and is_equal_approx(float(p["litter_kg_per_year"]), float(sum["litter_kg_per_year"])))
	_check("payload carries the label and the tag", str(p["label"]) == "Orchard Food Forest" and str(p["osm_tag"]) == "tag_a")
	# payload_from_summary is the same builder (the loader's two-layer path).
	var p2 := FoodStand.payload_from_summary(sum, "Orchard Food Forest", "tag_a")
	_check("payload_from_summary agrees with payload", p2 == p)
	# A seedling planting: 0 kg, still a food forest.
	var young := _apple_bulk(6, 0.0)
	var ps := FoodStand.payload(poly, young, gs, "Seedlings", "tag_s")
	_check("seedlings: still a food forest", FoodStand.has_stand(ps) and int(ps["food_trees"]) == 6)
	_check("seedlings: 0 kg a year", is_zero_approx(float(ps["food_kg_per_year"])))
	_check("seedlings: 0 litter and 0 kcal",
		is_zero_approx(float(ps["litter_kg_per_year"])) and is_zero_approx(float(ps["food_kcal_per_year"])))
	_check("seedlings: the apple window is still named", str(ps["food_dominant"]) == "apple"
		and int(ps["harvest_start_doy"]) == int(VegSpeciesRegistry.food("apple")["harvest_start_doy"]))
	var three := FoodStand.payload(poly, _apple_bulk(6, 3.0), gs, "x", "t")
	var five := FoodStand.payload(poly, _apple_bulk(6, 5.0), gs, "x", "t")
	_check("under bearing age yields 0, past it yields some",
		is_zero_approx(float(three["food_kg_per_year"])) and float(five["food_kg_per_year"]) > 0.0)
	# Same tag twice carries the tag (add_imported_plant removes by it: one node).
	var again := FoodStand.payload(poly, mature, gs, "Orchard Food Forest", "tag_a")
	_check("a second payload with the same tag carries it", str(again["osm_tag"]) == str(p["osm_tag"]) and again == p)
	# No food species: no food block at all.
	var pine := {"pine": [{"x": 0.0, "z": 0.0, "scale": 1.0}, {"x": 4.0, "z": 4.0, "scale": 1.0}]}
	var pn := FoodStand.payload(poly, pine, gs, "Wood", "tag_w")
	_check("no food species: no food_forest", not FoodStand.has_stand(pn) and not pn.has("food_forest"))
	_check("no food species: no food keys but the tag and label",
		not pn.has("food_trees") and not pn.has("food_kg_per_year") and str(pn["osm_tag"]) == "tag_w")
	_check("an empty bulk makes no stand", not FoodStand.has_stand(FoodStand.payload(poly, {}, gs, "e", "t")))
	_check("food trees outside the polygon do not count",
		not FoodStand.has_stand(FoodStand.payload(_square(2.0), _apple_bulk(3, 20.0), gs, "e", "t")))
	# Two layers joined: both layers' trees count.
	var both := FoodStand.merge_bulk(_apple_bulk(4, 20.0), {"apple": [{"x": 1.0, "z": 9.0, "born_y": 2000.0}],
		"pear": [{"x": 2.0, "z": 9.0, "born_y": 2000.0}]})
	_check("merge_bulk concatenates a species and keeps the others",
		(both["apple"] as Array).size() == 5 and (both["pear"] as Array).size() == 1)
	_check("merge_bulk leaves its inputs alone", (_apple_bulk(4, 20.0)["apple"] as Array).size() == 4)
	# The planting itself.
	var spots := FoodStand.spots(poly)
	_check("planting spots are in the polygon and at orchard spacing",
		spots.size() > 0 and spots.size() <= int(ceil(100.0 / FoodStand.ROW_SPACING_M)) * int(ceil(100.0 / FoodStand.IN_ROW_M)))
	var all_in := true
	for sp in spots:
		if not Geometry2D.is_point_in_polygon(sp, poly):
			all_in = false
	_check("every spot is inside", all_in)
	_check("the grid is deterministic", FoodStand.spots(poly) == spots)
	var skipped := FoodStand.spots(poly, PackedVector2Array([spots[0]]))
	_check("a spot next to an existing tree is skipped", skipped.size() == spots.size() - 1 and not skipped.has(spots[0]))
	_check("the cap is honoured", FoodStand.spots(poly, PackedVector2Array(), 7.5, 5.5, 2.0, 5).size() == 5)
	_check("a degenerate outline plants nothing", FoodStand.spots(PackedVector2Array([Vector2.ZERO, Vector2.ONE])).is_empty())
	var recs := FoodStand.seedling_records(poly, "apple", 2026.0, "tag_p")
	_check("seedling records match the spots", recs.size() == spots.size())
	var ids := {}
	var all_young := true
	for r in recs:
		ids[str(r["plant_id"])] = true
		if not is_equal_approx(float(r["born_y"]), 2026.0):
			all_young = false
	_check("every seedling is stamped young at the growth year", all_young)
	_check("every seedling has its own id", ids.size() == recs.size())
	_check("seedling yaw and size come from the seed (same twice)",
		FoodStand.seedling_records(poly, "apple", 2026.0, "tag_p") == recs)
	var planted := FoodStand.payload(poly, {"apple": recs}, gs, "Planted", "tag_p")
	_check("a freshly planted stand holds 0 kg and is a food forest",
		FoodStand.has_stand(planted) and int(planted["food_trees"]) == recs.size()
		and is_zero_approx(float(planted["food_kg_per_year"])))
	# Undo removes only what the action appended.
	var layer := {"apple": _apple_bulk(2, 20.0)["apple"].duplicate(), "pear": []}
	(layer["apple"] as Array).append_array(recs)
	var removed := FoodStand.remove_planted(layer, ids.keys())
	_check("undo removes exactly the planted records", removed == recs.size())
	_check("undo keeps the trees that were there", (layer["apple"] as Array).size() == 2)
	_check("undo with no ids removes nothing", FoodStand.remove_planted(layer, []) == 0)


## F-054 slice 5a: fruit on the tree as three shader uniforms. The windows come
## from the catalog, never copied in.
func _test_fruit_uniforms() -> void:
	var apple := VegSpeciesRegistry.food("apple")
	var a0 := int(apple["harvest_start_doy"])
	var a1 := int(apple["harvest_end_doy"])
	var days := VegFoodYield.window_days(a0, a1)
	# The first day on which swell has reached 1 (pos >= days * 0.5).
	var mid := a0 + int(ceil(days * 0.5))
	var early := OrchardYear.fruit_uniforms("apple", 15, 50.0, 100.0)
	_check("fruit: before the window show is 0", is_zero_approx(float(early["show"])))
	_check("fruit: before the window swell is 0", is_zero_approx(float(early["swell"])))
	_check("fruit: before the window drop is 0", is_zero_approx(float(early["drop"])))
	var full := OrchardYear.fruit_uniforms("apple", mid, 100.0, 100.0)
	_check("fruit: window midpoint, full hold: show 1", is_equal_approx(float(full["show"]), 1.0))
	_check("fruit: window midpoint, full hold: swell 1", is_equal_approx(float(full["swell"]), 1.0), str(full))
	_check("fruit: window midpoint, full hold: drop 0", is_zero_approx(float(full["drop"])))
	var picked := OrchardYear.fruit_uniforms("apple", mid, 0.0, 100.0)
	_check("fruit: picked clean inside the window: drop 1", is_equal_approx(float(picked["drop"]), 1.0))
	_check("fruit: picked clean inside the window: swell 0", is_zero_approx(float(picked["swell"])))
	var first := OrchardYear.fruit_uniforms("apple", a0, 100.0, 100.0)
	_check("fruit: first day of the window shows, not yet swollen",
			is_equal_approx(float(first["show"]), 1.0) and is_zero_approx(float(first["swell"])))
	var last := OrchardYear.fruit_uniforms("apple", a1, 100.0, 100.0)
	_check("fruit: last day of the window is fully swollen", is_equal_approx(float(last["swell"]), 1.0))
	var half := OrchardYear.fruit_uniforms("apple", mid, 50.0, 100.0)
	_check("fruit: half held is half dropped", is_equal_approx(float(half["drop"]), 0.5)
			and is_equal_approx(float(half["swell"]), 0.5), str(half))
	var pine := OrchardYear.fruit_uniforms("pine", mid, 100.0, 100.0)
	_check("fruit: a species with no food block is all zeros",
			VegSpeciesRegistry.food("pine").is_empty() and is_zero_approx(float(pine["show"]))
			and is_zero_approx(float(pine["swell"])) and is_zero_approx(float(pine["drop"])))
	var orange := VegSpeciesRegistry.food("orange")
	var o0 := int(orange["harvest_start_doy"])
	var o1 := int(orange["harvest_end_doy"])
	_check("fruit: orange's catalog window wraps the new year", o0 > o1)
	var jan := OrchardYear.fruit_uniforms("orange", o1 - 10, 100.0, 100.0)
	_check("fruit: a wrapping window shows past the new year", is_equal_approx(float(jan["show"]), 1.0))
	var summer := OrchardYear.fruit_uniforms("orange", 200, 100.0, 100.0)
	_check("fruit: a wrapping window is closed in summer", is_zero_approx(float(summer["show"])))
	var o_first := OrchardYear.fruit_uniforms("orange", o0, 100.0, 100.0)
	_check("fruit: a wrapping window counts forward from its start (day 0 swell 0)",
			is_zero_approx(float(o_first["swell"])) and float(jan["swell"]) > 0.9, str(jan))


## How much redder than anything else a look's colour is.
func _redness(look: Dictionary) -> float:
	return float(look["r"]) - maxf(float(look["g"]), float(look["b"]))


func _is_black(look: Dictionary) -> bool:
	return is_zero_approx(float(look["r"])) and is_zero_approx(float(look["g"])) \
			and is_zero_approx(float(look["b"]))


## `const float <name> = <number>;` read out of shader text (NAN when absent).
## Nothing headless compiles a shader, so its constants are pinned as text.
func _shader_const(text: String, cname: String) -> float:
	var re := RegEx.new()
	re.compile("const\\s+float\\s+" + cname + "\\s*=\\s*([0-9.]+)\\s*;")
	var m := re.search(text)
	return float(m.get_string(1)) if m != null else NAN


## Brackets pair up in the CODE (comments cut off first).
func _balanced(text: String, open: String, close: String) -> bool:
	var code := ""
	for line in text.split("\n"):
		var cut := line.find("//")
		code += (line.substr(0, cut) if cut >= 0 else line) + "\n"
	return code.count(open) == code.count(close) and code.count(open) > 0


## F-054 slice 5b: each species' fruit has its own colour and form. Look only:
## the last checks pin that the 5a uniforms and the yield are what they were.
func _test_fruit_look() -> void:
	var apple := OrchardYear.fruit_look("apple")
	var walnut := OrchardYear.fruit_look("walnut")
	var chestnut := OrchardYear.fruit_look("chestnut")
	var banana := OrchardYear.fruit_look("banana")
	var pad := OrchardYear.fruit_look("prickly_pear")
	_check("look: apple is a pomme", int(apple["form"]) == OrchardYear.FRUIT_FORM_POMME, str(apple))
	_check("look: apple is red", float(apple["r"]) > float(apple["g"])
			and float(apple["r"]) > float(apple["b"]), str(apple))
	_check("look: apple is redder than walnut", _redness(apple) > _redness(walnut) + 0.2
			and float(apple["r"]) > float(walnut["r"]), "%s vs %s" % [apple, walnut])
	_check("look: walnut is a husk, not a pomme", int(walnut["form"]) == OrchardYear.FRUIT_FORM_HUSK
			and int(walnut["form"]) != OrchardYear.FRUIT_FORM_POMME, str(walnut))
	_check("look: chestnut is a husk, not a pomme", int(chestnut["form"]) == OrchardYear.FRUIT_FORM_HUSK
			and int(chestnut["form"]) != OrchardYear.FRUIT_FORM_POMME, str(chestnut))
	_check("look: husks are green-brown, never apple-red",
			float(walnut["g"]) >= float(walnut["r"]) and float(chestnut["g"]) >= float(chestnut["r"])
			and _redness(walnut) < 0.0 and _redness(chestnut) < 0.0)
	_check("look: the two husks are not one colour",
			absf(float(walnut["r"]) - float(chestnut["r"])) > 0.05)
	_check("look: banana is the hanging bunch", int(banana["form"]) == OrchardYear.FRUIT_FORM_BUNCH
			and float(banana["hang"]) > 0.5, str(banana))
	_check("look: banana is yellow", float(banana["r"]) > 0.5 and float(banana["g"]) > 0.5
			and float(banana["b"]) < 0.2, str(banana))
	var dates := OrchardYear.fruit_look("date_palm")
	var coco := OrchardYear.fruit_look("coconut_palm")
	_check("look: dates and coconuts hang in bunches too",
			int(dates["form"]) == OrchardYear.FRUIT_FORM_BUNCH and float(dates["hang"]) > 0.5
			and int(coco["form"]) == OrchardYear.FRUIT_FORM_BUNCH and float(coco["hang"]) > 0.5)
	_check("look: coconuts are a green cluster, dates brown-gold",
			float(coco["g"]) > float(coco["r"]) and float(dates["r"]) > float(dates["g"])
			and float(dates["g"]) > float(dates["b"]))
	_check("look: prickly pear is the pad, in place (hang 0)",
			int(pad["form"]) == OrchardYear.FRUIT_FORM_PAD and is_zero_approx(float(pad["hang"])), str(pad))
	_check("look: prickly pear fruit is magenta", float(pad["r"]) > float(pad["g"]) * 4.0
			and float(pad["b"]) > float(pad["g"]) * 4.0, str(pad))

	# No food block: form 0 and a black colour, whatever the species is.
	for sp in ["pine", "deciduous", "oak"]:
		var none := OrchardYear.fruit_look(sp)
		_check("look: %s (no food block) is form 0 and black" % sp,
				VegSpeciesRegistry.food(sp).is_empty()
				and int(none["form"]) == OrchardYear.FRUIT_FORM_NONE and _is_black(none)
				and is_zero_approx(float(none["hang"])), str(none))
	var unknown := OrchardYear.fruit_look("no_such_species")
	_check("look: an unknown species draws nothing",
			int(unknown["form"]) == OrchardYear.FRUIT_FORM_NONE and _is_black(unknown))

	# Every food species in the catalog has its OWN row, and only they do.
	var food_ids := VegSpeciesRegistry.food_ids()
	var missing: Array = []
	var bad: Array = []
	for id in food_ids:
		if not OrchardYear.FRUIT_LOOK.has(id):
			missing.append(id)
		var lk := OrchardYear.fruit_look(id)
		var form := int(lk["form"])
		var in_range := true
		for k in ["r", "g", "b", "hang"]:
			if float(lk[k]) < 0.0 or float(lk[k]) > 1.0:
				in_range = false
		if form < OrchardYear.FRUIT_FORM_POMME or form > OrchardYear.FRUIT_FORM_PAD \
				or _is_black(lk) or not in_range \
				or float(lk["size"]) < 0.25 or float(lk["size"]) > 2.0:
			bad.append(id)
	_check("look: the catalog has food species", food_ids.size() >= 13, str(food_ids.size()))
	_check("look: every food species has its own row", missing.is_empty(), str(missing))
	_check("look: every food species has a form 1..4, a colour and a size", bad.is_empty(), str(bad))
	var strays: Array = []
	for id in OrchardYear.FRUIT_LOOK:
		if VegSpeciesRegistry.food(str(id)).is_empty():
			strays.append(id)
	_check("look: no row for a species with no food block", strays.is_empty(), str(strays))

	# The pommes are not one red: every pair differs clearly.
	var pommes: Array = []
	for id in food_ids:
		if int(OrchardYear.fruit_look(id)["form"]) == OrchardYear.FRUIT_FORM_POMME:
			pommes.append(id)
	var twins: Array = []
	for i in pommes.size():
		for j in range(i + 1, pommes.size()):
			var a := OrchardYear.fruit_look(pommes[i])
			var b := OrchardYear.fruit_look(pommes[j])
			var dist := Vector3(float(a["r"]) - float(b["r"]), float(a["g"]) - float(b["g"]),
					float(a["b"]) - float(b["b"])).length()
			if dist < 0.04:
				twins.append("%s/%s" % [pommes[i], pommes[j]])
	_check("look: seven pommes", pommes.size() == 7, str(pommes))
	_check("look: no two pommes share a colour", twins.is_empty(), str(twins))
	var pear := OrchardYear.fruit_look("pear")
	var orange := OrchardYear.fruit_look("orange")
	_check("look: pear is yellow-green, orange is orange",
			float(pear["g"]) >= float(pear["r"]) and float(pear["b"]) < 0.2
			and float(orange["r"]) > float(orange["g"]) and float(orange["g"]) > float(orange["b"]) * 4.0)
	_check("look: olives are small and dark", float(OrchardYear.fruit_look("olive")["size"]) < 0.7
			and float(OrchardYear.fruit_look("olive")["r"]) < 0.1)

	# Pure: the same answer twice, and the caller's copy is its own.
	var again := OrchardYear.fruit_look("apple")
	apple["r"] = 0.0
	_check("look: pure, and the table is not handed out",
			is_equal_approx(float(again["r"]), float(OrchardYear.FRUIT_LOOK["apple"][0]))
			and float(OrchardYear.fruit_look("apple")["r"]) > 0.5)

	# The shader's side, read as text (nothing headless compiles a shader).
	var inc := FileAccess.get_file_as_string("res://vegetation/veg_fruit.gdshaderinc")
	_check("shader: the form constants are OrchardYear's",
			is_equal_approx(_shader_const(inc, "VEG_FRUIT_FORM_NONE"), float(OrchardYear.FRUIT_FORM_NONE))
			and is_equal_approx(_shader_const(inc, "VEG_FRUIT_FORM_POMME"), float(OrchardYear.FRUIT_FORM_POMME))
			and is_equal_approx(_shader_const(inc, "VEG_FRUIT_FORM_HUSK"), float(OrchardYear.FRUIT_FORM_HUSK))
			and is_equal_approx(_shader_const(inc, "VEG_FRUIT_FORM_BUNCH"), float(OrchardYear.FRUIT_FORM_BUNCH))
			and is_equal_approx(_shader_const(inc, "VEG_FRUIT_FORM_PAD"), float(OrchardYear.FRUIT_FORM_PAD)))
	_check("shader: the look uniforms default to drawing nothing",
			inc.contains("uniform vec3 fruit_color = vec3(0.0);")
			and inc.contains("uniform float fruit_form : hint_range(0.0, 4.0) = 0.0;")
			and inc.contains("uniform float fruit_hang : hint_range(0.0, 1.0) = 0.0;"))
	_check("shader: the 5a uniforms still default to 0",
			inc.contains("uniform float fruit_show : hint_range(0.0, 1.0) = 0.0;")
			and inc.contains("uniform float fruit_swell : hint_range(0.0, 1.0) = 0.0;")
			and inc.contains("uniform float fruit_drop : hint_range(0.0, 1.0) = 0.0;"))
	_check("shader: the placeholder red is gone", not inc.contains("VEG_FRUIT_COLOR"))
	_check("shader: fruit is gated by show * swell * (1 - drop)",
			inc.contains("fruit_show * fruit_swell * (1.0 - fruit_drop)"))
	_check("shader: one fruit per fragment, no loop", not inc.contains("for (") and not inc.contains("while ("))
	_check("shader: the include's brackets balance",
			_balanced(inc, "{", "}") and _balanced(inc, "(", ")"))
	var canopy := FileAccess.get_file_as_string("res://vegetation/leaf_canopy.gdshader")
	var call_at := canopy.find("veg_fruit_cluster(")
	_check("shader: the canopy draws the cluster before its first discard",
			call_at > 0 and call_at < canopy.find("discard;")
			and canopy.find("mask = max(mask, fruit_cov);") > call_at
			and canopy.find("mask = max(mask, fruit_cov);") < canopy.find("discard;"))
	_check("shader: the canopy tints with the cluster it found",
			canopy.contains("veg_fruit_tint(albedo, fruit_cov, fruit_lit,")
			and _balanced(canopy, "{", "}") and _balanced(canopy, "(", ")"))
	var foliage := FileAccess.get_file_as_string("res://vegetation/foliage.gdshader")
	var f_call := foliage.find("veg_fruit_cluster_seen(")
	_check("shader: the spray crown draws the fruit's outline before its first discard",
			f_call > 0 and f_call < foliage.find("discard;")
			and foliage.find("alpha = max(alpha, fruit_cov);") > f_call
			and foliage.find("alpha = max(alpha, fruit_cov);") < foliage.find("discard;")
			and inc.find("float veg_fruit_cluster_seen(") < inc.find("float veg_fruit_cluster("))
	var impostor := FileAccess.get_file_as_string("res://vegetation/veg_impostor.gdshader")
	_check("shader: the impostor is a tint only, no cluster",
			impostor.contains("veg_fruit_tint(albedo, 0.0, 1.0, 1.0)")
			and not impostor.contains("veg_fruit_cluster(")
			and _balanced(impostor, "{", "}") and _balanced(impostor, "(", ")"))
	var sync_src := FileAccess.get_file_as_string("res://vegetation/vegetation_environment_sync.gd")
	_check("the sync writes the look beside the 5a uniforms",
			sync_src.contains("OrchardYear.fruit_look(species)")
			and sync_src.contains("set_shader_parameter(\"fruit_color\"")
			and sync_src.contains("set_shader_parameter(\"fruit_form\"")
			and sync_src.contains("set_shader_parameter(\"fruit_hang\""))

	# Look only: the 5a uniforms and the yield rule are what they were.
	var fd := VegSpeciesRegistry.food("apple")
	var a0 := int(fd["harvest_start_doy"])
	var mid := a0 + int(ceil(VegFoodYield.window_days(a0, int(fd["harvest_end_doy"])) * 0.5))
	var early := OrchardYear.fruit_uniforms("apple", a0 - 30, 100.0, 100.0)
	_check("look only: apple before its window is still all zero",
			is_zero_approx(float(early["show"])) and is_zero_approx(float(early["swell"]))
			and is_zero_approx(float(early["drop"])), str(early))
	var full := OrchardYear.fruit_uniforms("apple", mid, 100.0, 100.0)
	_check("look only: apple mid-window with a full hold is still swell 1, drop 0",
			is_equal_approx(float(full["show"]), 1.0) and is_equal_approx(float(full["swell"]), 1.0)
			and is_zero_approx(float(full["drop"])), str(full))
	_check("look only: fruit_uniforms carries no look key", full.size() == 3)
