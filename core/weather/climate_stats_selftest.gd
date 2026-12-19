extends SceneTree

## Offline: ClimateDaily (dates, the download plan, merging Open-Meteo's daily
## JSON) and ClimateStats (extremes, spells, years, trend, normals, the
## record-book table, how a record day is replayed) on a made-up record with
## known answers. --import first:
##   Godot --headless --path . --script core/weather/climate_stats_selftest.gd

const EXPECTED_CHECKS := 67

var _n := 0
var _fails := 0


func _ok(cond: bool, what: String) -> void:
	_n += 1
	if not cond:
		_fails += 1
		print("  FAIL: %s" % what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (got %s, want %s)" % [what, a, b])


func _initialize() -> void:
	_test_dates()
	_test_merge()
	var cd := _made_up()
	_test_stats(cd)
	_test_replay(cd)
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("  FAIL: ran %d checks, expected %d (a test function stopped early?)" % [_n, EXPECTED_CHECKS])
	print("CLIMATE STATS SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAILED (%d)" % _fails, _n])
	quit(0 if _fails == 0 else 1)


func _test_dates() -> void:
	_ok(ClimateDaily.day_index(1940, 1, 1) == 0, "1 Jan 1940 is day 0")
	_ok(ClimateDaily.day_index(1941, 1, 1) == 366, "1940 was a leap year")
	_ok(ClimateDaily.date_of(ClimateDaily.day_index(2024, 2, 29)) == [2024, 2, 29], "29 Feb 2024 round trip")
	_ok(ClimateDaily.date_of(ClimateDaily.day_index(1999, 12, 31)) == [1999, 12, 31], "31 Dec 1999 round trip")
	_ok(not ClimateDaily.is_leap(1900) and ClimateDaily.is_leap(2000), "century leap rule")
	_ok(ClimateDaily.parse_date("2021-06-28") == [2021, 6, 28], "parse a date")
	_ok(ClimateDaily.parse_date("junk").is_empty(), "junk is no date")
	_ok(ClimateDaily.date_str(2003, 10, 20) == "2003-10-20", "write a date")
	var ch := ClimateDaily.chunks([2026, 12, 19])
	_ok(ch.size() == 9, "nine decades to 2026 (%d)" % ch.size())
	_ok(int(ch[0]["y0"]) == 2020 and bool(ch[0]["open"]) and str(ch[0]["end"]) == "2026-12-19", "the newest decade first, open, to today")
	_ok(int(ch[8]["y0"]) == 1940 and str(ch[8]["end"]) == "1949-12-31" and not bool(ch[8]["open"]), "the oldest last and closed")
	_ok(ClimateStats.date_words([2021, 6, 28]) == "28 Jun 2021", "date in words")
	_ok(ClimateStats.ordinal(1) == "1st" and ClimateStats.ordinal(12) == "12th" and ClimateStats.ordinal(71) == "71st", "ordinals")
	_ok(ClimateStats.compass(0.0) == "N" and ClimateStats.compass(135.0) == "SE" and ClimateStats.compass(350.0) == "N", "compass words")


func _test_merge() -> void:
	var cd := ClimateDaily.new()
	var doc := {"utc_offset_seconds": -28800, "daily": {
		"time": ["1950-01-01", "1950-01-02", "1950-01-03"],
		"temperature_2m_max": [5.0, null, 7.5], "temperature_2m_min": [-1.0, 0.0, 2.0],
		"precipitation_sum": [0.0, 12.5, null], "snowfall_sum": [0.0, 0.0, 0.0],
		"wind_speed_10m_max": [3.0, 4.0, 5.0], "wind_gusts_10m_max": [6.0, 9.0, 11.0],
		"wind_direction_10m_dominant": [180, 200, 220]}}
	var r := cd.merge_json(JSON.stringify(doc))
	_ok(bool(r["ok"]) and int(r["days"]) == 2, "three days merged, two with a high")
	var i := ClimateDaily.day_index(1950, 1, 1)
	_near(cd.value("tmax", i), 5.0, 1e-4, "the first high")
	_ok(is_nan(cd.value("tmax", i + 1)), "a null is no reading")
	_near(cd.value("precip", i + 1), 12.5, 1e-4, "the second day's rain")
	_ok(is_nan(cd.value("tmax", i - 1)), "days never fetched are no reading")
	_ok(cd.rev > 0, "the revision moved")
	_ok(not bool(cd.merge_json("not json")["ok"]), "junk is refused")
	_ok(not bool(cd.merge_json("{\"error\":true,\"reason\":\"limit\"}")["ok"]), "an error reply is refused")
	_ok(cd.year_days(1950) == 2, "two days with a high in 1950")
	var d := cd.day(i + 2)
	_near(float(d["gust"]), 11.0, 1e-4, "a day's gust")


## 1940 to 2022: a seasonal temperature that warms 0.2 °C a decade, rain every
## third day, with planted records.
func _made_up() -> ClimateDaily:
	var cd := ClimateDaily.new()
	var n := ClimateDaily.day_index(2022, 12, 31) + 1
	for i in n:
		var date := ClimateDaily.date_of(i)
		var doy := float(i - ClimateDaily.day_index(int(date[0]), 1, 1))
		var warm := 0.02 * float(int(date[0]) - 1940)
		var season := -cos(doy / 365.25 * TAU) * 10.0
		cd.set_day(i, {"tmax": 15.0 + season + warm, "tmin": 5.0 + season + warm,
			"precip": 6.0 if i % 3 == 0 else 0.0, "snow": 0.0, "wind": 4.0, "gust": 8.0, "wdir": 270.0})
	_plant(cd, 2021, 6, 28, {"tmax": 44.0, "tmin": 22.0})
	_plant(cd, 1990, 12, 29, {"tmax": -12.0, "tmin": -30.0})
	_plant(cd, 2003, 10, 20, {"precip": 120.0})
	_plant(cd, 1954, 1, 21, {"snow": 40.0, "precip": 60.0, "tmax": -1.0, "tmin": -6.0})
	_plant(cd, 1979, 2, 13, {"gust": 35.0, "wind": 20.0, "wdir": 135.0})
	# A dry spell of 40 days from 1 July 1960.
	var i0 := ClimateDaily.day_index(1960, 7, 1)
	for k in 40:
		var day := cd.day(i0 + k)
		day["precip"] = 0.0
		cd.set_day(i0 + k, day)
	return cd


func _plant(cd: ClimateDaily, y: int, m: int, d: int, patch: Dictionary) -> void:
	var i := ClimateDaily.day_index(y, m, d)
	var day := cd.day(i)
	day.merge(patch, true)
	cd.set_day(i, day)


func _find(list: Array, id: String) -> Dictionary:
	for e in list:
		if str((e as Dictionary)["id"]) == id:
			return e
	return {}


func _test_stats(cd: ClimateDaily) -> void:
	var st := ClimateStats.superlatives(cd, 2022)
	_ok(bool(st["ok"]) and int(st["first_year"]) == 1940 and int(st["last_year"]) == 2022, "the record's span")
	var ever: Array = st["ever"]
	var hot := _find(ever, "hot_ever")
	_ok(hot.get("date", []) == [2021, 6, 28], "the hottest day is found")
	_near(float(hot.get("value", 0.0)), 44.0, 1e-3, "and its temperature")
	_ok(_find(ever, "cold_ever").get("date", []) == [1990, 12, 29], "the coldest night")
	_ok(_find(ever, "rain_ever").get("date", []) == [2003, 10, 20], "the wettest day")
	_ok(_find(ever, "snow_ever").get("date", []) == [1954, 1, 21], "the most snow")
	_ok(_find(ever, "gust_ever").get("date", []) == [1979, 2, 13], "the strongest gust")
	var dry := _find(ever, "dry_ever")
	_ok(int(dry.get("days", 0)) >= 40 and int(dry.get("days", 0)) <= 42 and int((dry.get("date", [0]) as Array)[0]) == 1960, "the dry spell (%d days)" % int(dry.get("days", 0)))
	_ok(not _find(ever, "warm_year").is_empty() and bool(_find(ever, "warm_year").get("whole_year", false)), "a warmest year, marked as a whole year")
	var yl: Array = st["year_list"]
	var hot_y := _find(yl, "hot_year")
	_ok(int((hot_y.get("date", [0]) as Array)[0]) == 2022, "this year's hottest day is in this year")
	_ok(int(hot_y.get("rank", 0)) >= 1, "and it is ranked among the years")
	_ok(str(hot.get("when", "")) == "28 Jun 2021", "the date in words")
	var w_metric := ClimateStats.words_for("hot", 44.0, true)
	var w_us := ClimateStats.words_for("hot", 44.0, false)
	_ok(str(w_metric[0]).contains("44") and str(w_metric[0]).contains("°C"), "metric words (%s)" % str(w_metric[0]))
	_ok(str(w_us[0]).contains("111") and str(w_us[0]).contains("°F"), "US words (%s)" % str(w_us[0]))
	_ok(str(ClimateStats.words_for("rain", 25.4, false)[0]).contains("1.0 in"), "an inch of rain")

	var rows := ClimateStats.annual(cd)
	_ok(rows.size() == 83, "a row a year (%d)" % rows.size())
	_ok(bool(rows[0]["complete"]) and int(rows[0]["n"]) == 366, "1940 is whole, 366 days")
	_near(float(rows[10]["tmean"]), 10.2, 0.15, "1950's mean temperature")
	var tr := ClimateStats.trend(rows, "tmean")
	_ok(bool(tr["ok"]), "a trend")
	_near(float(tr["per_decade"]), 0.2, 0.02, "0.2 °C a decade")
	_near(ClimateStats.mean_over(rows, "tmean", 1961, 1990), 10.0 + 0.02 * 35.5, 0.1, "the 1961 to 1990 mean")
	_ok(is_nan(ClimateStats.mean_over(rows, "tmean", 2030, 2040)), "no mean where there are no years")
	_near(float(rows[5]["wet_days"]), 122.0, 2.0, "wet days a year")
	_ok(int(rows[5]["frost_days"]) > 30 and int(rows[5]["hot_days"]) == 0, "frost in winter, no hot days")

	var nm := ClimateStats.normals(cd)
	_ok(int(nm["years"]) == 30, "thirty years of normals")
	_ok(float((nm["tmax"] as Array)[6]) > float((nm["tmax"] as Array)[0]) + 15.0, "July days are warmer than January's")
	_near(float((nm["rec_lo"] as Array)[11]), -30.0, 1e-3, "December's record low is the planted one")
	_near(float((nm["rec_hi"] as Array)[5]), 44.0, 1e-3, "June's record high is the planted one (records use the whole record)")
	_near(float((nm["precip"] as Array)[3]), 60.0, 4.0, "April's rain")

	var recs := ClimateStats.doy_records(cd)
	_ok(recs.size() == 366, "a record for every date (%d)" % recs.size())
	var r628: Dictionary = recs.get("06-28", {})
	_ok(int(r628.get("high_year", 0)) == 2021 and absf(float(r628.get("high", 0.0)) - 44.0) < 1e-3, "28 June's record high")
	_ok(int((recs.get("12-29", {}) as Dictionary).get("low_year", 0)) == 1990, "29 December's record low")
	_ok(int((recs.get("10-20", {}) as Dictionary).get("precip_year", 0)) == 2003, "20 October's record rain")


func _test_replay(cd: ClimateDaily) -> void:
	var ever: Array = ClimateStats.superlatives(cd, 2022)["ever"]
	var hot := ClimateStats.replay_for(_find(ever, "hot_ever"))
	_ok(str(hot["hazard"]) == "heatwave" and float(hot["warm"]) > 0.9, "the hottest day plays as heat")
	_ok(float(hot["rain"]) == 0.0 and float(hot["snow"]) == 0.0, "with no rain or snow")
	var snow := ClimateStats.replay_for(_find(ever, "snow_ever"))
	_ok(float(snow["snow"]) > 0.9 and str(snow["deck"]) != "" and str(snow["deck"]) != "clear", "the snow day snows under a closed sky")
	_ok(float(snow["rain"]) < 0.1, "40 cm of snow is 57 mm of water: almost none of that day's 60 mm was rain")
	var rain := ClimateStats.replay_for(_find(ever, "rain_ever"))
	_ok(float(rain["rain"]) > 0.9 and float(rain["snow"]) == 0.0, "the wettest day rains")
	var gust := ClimateStats.replay_for(_find(ever, "gust_ever"))
	_near(float(gust["gust_ms"]), 35.0, 1e-3, "the gust day's gust")
	_near(float(gust["wind_from_deg"]), 135.0, 1e-3, "from where it blew")
	_ok(str(gust["hazard"]) == "damaging_winds", "and it plays as damaging winds")
	_ok(str(ClimateStats.replay_for(_find(ever, "gust_ever"), false)["words"]).contains("mph"), "US words in the caption")
	_ok(str(gust["words"]).contains("SE"), "the caption says where from")
