class_name ClimateStats
extends RefCounted

## What a site's daily climate record (ClimateDaily) says: its records
## ("superlatives"), each year in numbers, the monthly normals, the trend, and
## the per-calendar-day record book the Climate Record Book draws. Pure.
##
## The record is a reanalysis grid cell, so a hottest day here is the cell's,
## usually a little milder than a thermometer on the spot.

const HOT_DAY_C := 30.0        # a "hot day": the day's high at or over this
const WET_DAY_MM := 1.0        # a "wet day" (WMO: at least 1 mm)
const COMPLETE_DAYS := 360     # a year counts as whole with this many days
const MIN_RAIN_MM := 1.0
const MIN_SNOW_CM := 0.5
const MIN_SPELL_HOT := 3
const MIN_SPELL_FREEZE := 2
const NORMAL_Y0 := 1991
const NORMAL_Y1 := 2020

## kind -> how an event of that kind reads and replays.
const KINDS := {
	"hot": {"title": "Hottest day", "unit": "°C", "icon": "thermometer", "color": Color(1.0, 0.45, 0.25)},
	"cold": {"title": "Coldest night", "unit": "°C", "icon": "snowflake", "color": Color(0.45, 0.7, 1.0)},
	"rain": {"title": "Wettest day", "unit": "mm", "icon": "cloud-rain", "color": Color(0.3, 0.6, 1.0)},
	"snow": {"title": "Most snow in a day", "unit": "cm", "icon": "snowflake", "color": Color(0.85, 0.92, 1.0)},
	"gust": {"title": "Strongest gust", "unit": "m/s", "icon": "wind", "color": Color(0.5, 0.9, 0.85)},
	"wind": {"title": "Windiest day", "unit": "m/s", "icon": "wind", "color": Color(0.5, 0.9, 0.85)},
	"dry": {"title": "Longest dry spell", "unit": "days", "icon": "sun", "color": Color(0.95, 0.75, 0.35)},
	"heat": {"title": "Longest hot spell", "unit": "days", "icon": "flame", "color": Color(1.0, 0.4, 0.2)},
	"freeze": {"title": "Longest freeze", "unit": "days", "icon": "snowflake", "color": Color(0.55, 0.75, 1.0)},
	"wet_year": {"title": "Wettest year", "unit": "mm", "icon": "cloud-rain", "color": Color(0.3, 0.6, 1.0)},
	"dry_year": {"title": "Driest year", "unit": "mm", "icon": "sun", "color": Color(0.95, 0.75, 0.35)},
	"warm_year": {"title": "Warmest year", "unit": "°C", "icon": "thermometer", "color": Color(1.0, 0.45, 0.25)},
	"cool_year": {"title": "Coolest year", "unit": "°C", "icon": "thermometer", "color": Color(0.45, 0.7, 1.0)},
	"snow_year": {"title": "Snowiest year", "unit": "cm", "icon": "snowflake", "color": Color(0.85, 0.92, 1.0)},
}
const MONTHS: Array[String] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]


# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

## Index of the largest (or smallest) value in [i0, i1), -1 when none.
static func extreme(a: PackedFloat32Array, i0: int, i1: int, want_max: bool) -> int:
	var best := -1
	var bv := -INF if want_max else INF
	for i in range(maxi(i0, 0), mini(i1, a.size())):
		var v := a[i]
		if is_nan(v):
			continue
		if (want_max and v > bv) or (not want_max and v < bv):
			bv = v
			best = i
	return best


## The longest run of days in [i0, i1) whose value passes: mode "lt" (v < thr)
## or "ge" (v >= thr). A missing day ends a run. [start index, length].
static func longest_run(a: PackedFloat32Array, i0: int, i1: int, thr: float, mode: String) -> Array:
	var best_s := -1
	var best_n := 0
	var s := -1
	var n := 0
	var ge := mode == "ge"
	for i in range(maxi(i0, 0), mini(i1, a.size())):
		var v := a[i]
		var ok := (not is_nan(v)) and ((ge and v >= thr) or (not ge and v < thr))
		if ok:
			if n == 0:
				s = i
			n += 1
			if n > best_n:
				best_n = n
				best_s = s
		else:
			n = 0
	return [best_s, best_n]


static func date_words(date: Array) -> String:
	if date.size() < 3:
		return ""
	return "%d %s %d" % [int(date[2]), MONTHS[clampi(int(date[1]) - 1, 0, 11)], int(date[0])]


static func ordinal(n: int) -> String:
	var t := n % 100
	if t >= 11 and t <= 13:
		return "%dth" % n
	match n % 10:
		1: return "%dst" % n
		2: return "%dnd" % n
		3: return "%drd" % n
	return "%dth" % n


## "41.2 °C", "112 mm", "23 days".
static func value_words(kind: String, v: float) -> String:
	var unit := str((KINDS.get(kind, {}) as Dictionary).get("unit", ""))
	match unit:
		"days":
			return "%d days" % int(round(v))
		"mm", "cm":
			return ("%.0f %s" if absf(v) >= 20.0 else "%.1f %s") % [v, unit]
		"m/s":
			return "%.0f m/s" % v
	return "%.1f %s" % [v, unit]


## [main, aside] for the player's units: metric first, or °F / inches / mph
## first with the metric value beside it.
static func words_for(kind: String, v: float, metric: bool) -> Array:
	var m := value_words(kind, v)
	var o := value_aside(kind, v)
	if metric or o == "":
		return [m, o]
	if str((KINDS.get(kind, {}) as Dictionary).get("unit", "")) == "m/s":
		return ["%.0f mph" % (v * 2.23694), "%.0f m/s · %.0f km/h" % [v, v * 3.6]]
	return [o, m]


## A second line for a value in other units people know: km/h and mph for
## wind, °F for temperature, inches for rain and snow.
static func value_aside(kind: String, v: float) -> String:
	match str((KINDS.get(kind, {}) as Dictionary).get("unit", "")):
		"°C":
			return "%.0f °F" % (v * 9.0 / 5.0 + 32.0)
		"mm":
			return "%.1f in" % (v / 25.4)
		"cm":
			return "%.1f in" % (v / 2.54)
		"m/s":
			return "%.0f km/h · %.0f mph" % [v * 3.6, v * 2.23694]
	return ""


# ---------------------------------------------------------------------------
# Each year in numbers
# ---------------------------------------------------------------------------

## One row a calendar year with data: {year, n, complete, tmean, tmax_avg,
## tmin_avg, hottest, coldest, precip, snow, wet_days, hot_days, frost_days,
## max_gust, max_precip, max_snow}. Sums are over the days present.
static func annual(cd: ClimateDaily) -> Array:
	var out: Array = []
	if cd == null or cd.size() == 0:
		return out
	var tmax := cd.values("tmax")
	var tmin := cd.values("tmin")
	var pr := cd.values("precip")
	var sn := cd.values("snow")
	var gu := cd.values("gust")
	var last: Array = ClimateDaily.date_of(cd.size() - 1)
	for y in range(ClimateDaily.EPOCH_YEAR, int(last[0]) + 1):
		var r := cd.year_range(y)
		var n := 0
		var s_hi := 0.0
		var s_lo := 0.0
		var hottest := -INF
		var coldest := INF
		var precip := 0.0
		var snow := 0.0
		var wet := 0
		var hot := 0
		var frost := 0
		var mg := NAN
		var mp := 0.0
		var ms := 0.0
		for i in range(int(r[0]), int(r[1])):
			var hi := tmax[i]
			if is_nan(hi):
				continue
			var lo := tmin[i]
			if is_nan(lo):
				lo = hi
			n += 1
			s_hi += hi
			s_lo += lo
			hottest = maxf(hottest, hi)
			coldest = minf(coldest, lo)
			if hi >= HOT_DAY_C:
				hot += 1
			if lo < 0.0:
				frost += 1
			var p := pr[i]
			if not is_nan(p):
				precip += p
				mp = maxf(mp, p)
				if p >= WET_DAY_MM:
					wet += 1
			var s := sn[i]
			if not is_nan(s):
				snow += s
				ms = maxf(ms, s)
			var g := gu[i]
			if not is_nan(g) and (is_nan(mg) or g > mg):
				mg = g
		if n == 0:
			continue
		out.append({"year": y, "n": n, "complete": n >= COMPLETE_DAYS,
			"tmean": (s_hi + s_lo) / (2.0 * float(n)), "tmax_avg": s_hi / float(n), "tmin_avg": s_lo / float(n),
			"hottest": hottest, "coldest": coldest, "precip": precip, "snow": snow,
			"wet_days": wet, "hot_days": hot, "frost_days": frost,
			"max_gust": mg, "max_precip": mp, "max_snow": ms})
	return out


## Least-squares slope of `key` over the whole years, per decade, with the
## mean. {ok, per_decade, mean, n, first, last} (first / last = fitted ends).
static func trend(rows: Array, key: String) -> Dictionary:
	var xs: Array = []
	var ys: Array = []
	for r_v in rows:
		var r: Dictionary = r_v
		if bool(r.get("complete", false)) and is_finite(float(r.get(key, NAN))):
			xs.append(float(r["year"]))
			ys.append(float(r[key]))
	var n := xs.size()
	if n < 10:
		return {"ok": false, "per_decade": 0.0, "mean": 0.0, "n": n}
	var mx := 0.0
	var my := 0.0
	for i in n:
		mx += float(xs[i])
		my += float(ys[i])
	mx /= float(n)
	my /= float(n)
	var sxy := 0.0
	var sxx := 0.0
	for i in n:
		sxy += (float(xs[i]) - mx) * (float(ys[i]) - my)
		sxx += (float(xs[i]) - mx) * (float(xs[i]) - mx)
	var slope := sxy / sxx if sxx > 0.0 else 0.0
	return {"ok": true, "per_decade": slope * 10.0, "mean": my, "n": n,
		"first": my + slope * (float(xs[0]) - mx), "last": my + slope * (float(xs[n - 1]) - mx),
		"y0": int(xs[0]), "y1": int(xs[n - 1])}


## Mean of `key` over the whole years in [y0, y1]; NAN with none.
static func mean_over(rows: Array, key: String, y0: int, y1: int) -> float:
	var s := 0.0
	var n := 0
	for r_v in rows:
		var r: Dictionary = r_v
		var y := int(r["year"])
		if y >= y0 and y <= y1 and bool(r.get("complete", false)):
			s += float(r[key])
			n += 1
	return s / float(n) if n > 0 else NAN


# ---------------------------------------------------------------------------
# Monthly normals
# ---------------------------------------------------------------------------

## The typical year, month by month, over [y0, y1] (default 1991-2020, the WMO
## normal period): {tmax, tmin (mean daily high / low), precip, snow (mean
## monthly totals), wind (mean daily max wind), rec_hi, rec_lo (all years),
## years}. Arrays of 12; NAN where a month has no data.
static func normals(cd: ClimateDaily, y0: int = NORMAL_Y0, y1: int = NORMAL_Y1) -> Dictionary:
	var out := {"tmax": [], "tmin": [], "precip": [], "snow": [], "wind": [], "rec_hi": [], "rec_lo": [], "years": 0}
	var s_hi: Array = []
	var s_lo: Array = []
	var s_pr: Array = []
	var s_sn: Array = []
	var s_wd: Array = []
	var n_d: Array = []
	var n_w: Array = []
	var r_hi: Array = []
	var r_lo: Array = []
	for _m in 12:
		s_hi.append(0.0); s_lo.append(0.0); s_pr.append(0.0); s_sn.append(0.0); s_wd.append(0.0)
		n_d.append(0); n_w.append(0); r_hi.append(-INF); r_lo.append(INF)
	if cd == null or cd.size() == 0:
		return out
	var tmax := cd.values("tmax")
	var tmin := cd.values("tmin")
	var pr := cd.values("precip")
	var sn := cd.values("snow")
	var wd := cd.values("wind")
	var years := {}
	var date: Array = ClimateDaily.date_of(0)
	var y := int(date[0])
	var m := int(date[1])
	var d := int(date[2])
	var dim := [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	for i in cd.size():
		var hi := tmax[i]
		if not is_nan(hi):
			var lo := tmin[i]
			var mi := m - 1
			r_hi[mi] = maxf(float(r_hi[mi]), hi)
			if not is_nan(lo):
				r_lo[mi] = minf(float(r_lo[mi]), lo)
			if y >= y0 and y <= y1:
				years[y] = true
				s_hi[mi] = float(s_hi[mi]) + hi
				s_lo[mi] = float(s_lo[mi]) + (lo if not is_nan(lo) else hi)
				n_d[mi] = int(n_d[mi]) + 1
				if not is_nan(pr[i]):
					s_pr[mi] = float(s_pr[mi]) + pr[i]
				if not is_nan(sn[i]):
					s_sn[mi] = float(s_sn[mi]) + sn[i]
				if not is_nan(wd[i]):
					s_wd[mi] = float(s_wd[mi]) + wd[i]
					n_w[mi] = int(n_w[mi]) + 1
		d += 1
		var md: int = dim[m - 1] + (1 if m == 2 and ClimateDaily.is_leap(y) else 0)
		if d > md:
			d = 1
			m += 1
			if m > 12:
				m = 1
				y += 1
	var ny := maxi(years.size(), 1)
	for mi in 12:
		var n := int(n_d[mi])
		out["tmax"].append(float(s_hi[mi]) / float(n) if n > 0 else NAN)
		out["tmin"].append(float(s_lo[mi]) / float(n) if n > 0 else NAN)
		out["precip"].append(float(s_pr[mi]) / float(ny) if n > 0 else NAN)
		out["snow"].append(float(s_sn[mi]) / float(ny) if n > 0 else NAN)
		out["wind"].append(float(s_wd[mi]) / float(int(n_w[mi])) if int(n_w[mi]) > 0 else NAN)
		out["rec_hi"].append(float(r_hi[mi]) if float(r_hi[mi]) > -INF else NAN)
		out["rec_lo"].append(float(r_lo[mi]) if float(r_lo[mi]) < INF else NAN)
	out["years"] = years.size()
	return out


# ---------------------------------------------------------------------------
# The records
# ---------------------------------------------------------------------------

static func _event(id: String, group: String, kind: String, cd: ClimateDaily, idx: int, v: float, days: int = 1) -> Dictionary:
	var date: Array = ClimateDaily.date_of(idx)
	var k: Dictionary = KINDS[kind]
	return {"id": id, "group": group, "kind": kind, "title": str(k["title"]), "value": v,
		"unit": str(k["unit"]), "idx": idx, "date": date, "days": days,
		"shown": value_words(kind, v), "aside": value_aside(kind, v),
		"when": date_words(date), "note": "", "day": cd.day(idx)}


## The best day of each kind inside [i0, i1).
static func _day_records(cd: ClimateDaily, i0: int, i1: int, group: String) -> Array:
	var out: Array = []
	var sfx := "_" + group
	var i := extreme(cd.values("tmax"), i0, i1, true)
	if i >= 0:
		out.append(_event("hot" + sfx, group, "hot", cd, i, cd.value("tmax", i)))
	i = extreme(cd.values("tmin"), i0, i1, false)
	if i >= 0:
		out.append(_event("cold" + sfx, group, "cold", cd, i, cd.value("tmin", i)))
	i = extreme(cd.values("precip"), i0, i1, true)
	if i >= 0 and cd.value("precip", i) >= MIN_RAIN_MM:
		out.append(_event("rain" + sfx, group, "rain", cd, i, cd.value("precip", i)))
	i = extreme(cd.values("snow"), i0, i1, true)
	if i >= 0 and cd.value("snow", i) >= MIN_SNOW_CM:
		out.append(_event("snow" + sfx, group, "snow", cd, i, cd.value("snow", i)))
	i = extreme(cd.values("gust"), i0, i1, true)
	if i >= 0:
		out.append(_event("gust" + sfx, group, "gust", cd, i, cd.value("gust", i)))
	else:
		i = extreme(cd.values("wind"), i0, i1, true)
		if i >= 0:
			out.append(_event("wind" + sfx, group, "wind", cd, i, cd.value("wind", i)))
	var run := longest_run(cd.values("precip"), i0, i1, WET_DAY_MM, "lt")
	if int(run[1]) >= 5:
		var e := _event("dry" + sfx, group, "dry", cd, int(run[0]), float(run[1]), int(run[1]))
		e["when"] = "from " + date_words(e["date"])
		out.append(e)
	run = longest_run(cd.values("tmax"), i0, i1, HOT_DAY_C, "ge")
	if int(run[1]) >= MIN_SPELL_HOT:
		var e2 := _event("heat" + sfx, group, "heat", cd, int(run[0]), float(run[1]), int(run[1]))
		e2["when"] = "from " + date_words(e2["date"])
		e2["note"] = "Days at %.0f °C or more" % HOT_DAY_C
		out.append(e2)
	run = longest_run(cd.values("tmax"), i0, i1, 0.0, "lt")
	if int(run[1]) >= MIN_SPELL_FREEZE:
		var e3 := _event("freeze" + sfx, group, "freeze", cd, int(run[0]), float(run[1]), int(run[1]))
		e3["when"] = "from " + date_words(e3["date"])
		e3["note"] = "Days that never got above freezing"
		out.append(e3)
	return out


static func _year_event(id: String, kind: String, cd: ClimateDaily, row: Dictionary, key: String) -> Dictionary:
	var y := int(row["year"])
	var e := _event(id, "ever", kind, cd, ClimateDaily.day_index(y, 7, 1), float(row[key]))
	e["when"] = str(y)
	e["whole_year"] = true
	return e


## Where this year's value stands among every year's best: 1 = the record.
static func _rank(rows: Array, key: String, v: float, want_max: bool) -> int:
	var rank := 1
	for r_v in rows:
		var x := float((r_v as Dictionary).get(key, NAN))
		if is_nan(x):
			continue
		if (want_max and x > v + 1e-6) or (not want_max and x < v - 1e-6):
			rank += 1
	return rank


## The site's records: {ok, year, first_year, last_year, years, ever: [...],
## year_list: [...], annual: rows}. Each entry: {id, group "ever" | "year",
## kind, title, value, unit, shown, aside, when, note, idx, date, days, day}.
## `year` = the year the "this year" list covers (the latest with data when 0).
static func superlatives(cd: ClimateDaily, year: int = 0) -> Dictionary:
	var out := {"ok": false, "year": year, "ever": [], "year_list": [], "annual": [], "first_year": 0, "last_year": 0, "years": 0}
	if cd == null or cd.size() == 0:
		return out
	var sp := cd.span()
	if int(sp[0]) < 0:
		return out
	var rows := annual(cd)
	out["annual"] = rows
	out["first_year"] = int((ClimateDaily.date_of(int(sp[0])) as Array)[0])
	out["last_year"] = int((ClimateDaily.date_of(int(sp[1])) as Array)[0])
	out["years"] = rows.size()
	if year <= 0 or cd.year_days(year) == 0:
		year = int(out["last_year"])
	out["year"] = year
	var ever := _day_records(cd, 0, cd.size(), "ever")
	# Whole years.
	var best := {}
	for r_v in rows:
		var r: Dictionary = r_v
		if not bool(r["complete"]):
			continue
		for spec in [["wet_year", "precip", true], ["dry_year", "precip", false],
				["warm_year", "tmean", true], ["cool_year", "tmean", false], ["snow_year", "snow", true]]:
			var id := str(spec[0])
			var v := float(r[str(spec[1])])
			if not best.has(id) or (bool(spec[2]) and v > float((best[id] as Dictionary)[str(spec[1])])) \
					or (not bool(spec[2]) and v < float((best[id] as Dictionary)[str(spec[1])])):
				best[id] = r
	for spec2 in [["warm_year", "tmean"], ["cool_year", "tmean"], ["wet_year", "precip"], ["dry_year", "precip"], ["snow_year", "snow"]]:
		var id2 := str(spec2[0])
		if not best.has(id2):
			continue
		if id2 == "snow_year" and float((best[id2] as Dictionary)["snow"]) < 5.0:
			continue
		var ye := _year_event(id2, id2, cd, best[id2], str(spec2[1]))
		if str(spec2[1]) == "tmean":
			ye["note"] = "The year's mean temperature"
		ever.append(ye)
	out["ever"] = ever
	# This year, each with where it stands among all the years.
	var r := cd.year_range(year)
	var ylist := _day_records(cd, int(r[0]), int(r[1]), "year")
	var rank_key := {"hot": ["hottest", true], "cold": ["coldest", false], "rain": ["max_precip", true],
		"snow": ["max_snow", true], "gust": ["max_gust", true]}
	for e_v in ylist:
		var e: Dictionary = e_v
		if rank_key.has(str(e["kind"])):
			var rk: Array = rank_key[str(e["kind"])]
			var rank := _rank(rows, str(rk[0]), float(e["value"]), bool(rk[1]))
			e["rank"] = rank
			e["note"] = "The record for this site" if rank == 1 else "%s of %d years" % [ordinal(rank), rows.size()]
	out["year_list"] = ylist
	out["ok"] = true
	return out


# ---------------------------------------------------------------------------
# The record book (per calendar day)
# ---------------------------------------------------------------------------

## "MM-DD" -> {high, high_year, low, low_year, precip, precip_year}: the shape
## WeatherService's record book has always had.
static func doy_records(cd: ClimateDaily) -> Dictionary:
	var out := {}
	if cd == null or cd.size() == 0:
		return out
	var tmax := cd.values("tmax")
	var tmin := cd.values("tmin")
	var pr := cd.values("precip")
	var date: Array = ClimateDaily.date_of(0)
	var y := int(date[0])
	var m := int(date[1])
	var d := int(date[2])
	var dim := [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	for i in cd.size():
		var hi := tmax[i]
		if not is_nan(hi):
			var key := "%02d-%02d" % [m, d]
			var rec: Dictionary = out.get(key, {})
			if not rec.has("high") or hi > float(rec["high"]):
				rec["high"] = hi
				rec["high_year"] = y
			var lo := tmin[i]
			if not is_nan(lo) and (not rec.has("low") or lo < float(rec["low"])):
				rec["low"] = lo
				rec["low_year"] = y
			var p := pr[i]
			if not is_nan(p) and p > 0.0 and (not rec.has("precip") or p > float(rec["precip"])):
				rec["precip"] = p
				rec["precip_year"] = y
			out[key] = rec
		d += 1
		var md: int = dim[m - 1] + (1 if m == 2 and ClimateDaily.is_leap(y) else 0)
		if d > md:
			d = 1
			m += 1
			if m > 12:
				m = 1
				y += 1
	return out


# ---------------------------------------------------------------------------
# Replaying a day
# ---------------------------------------------------------------------------

## How to show one recorded day over the site: {kind, deck (a CloudDeck preset
## id, "" = clear), hazard (a HazardCatalog id, "" = none), severity 0..1,
## rain 0..1, snow 0..1, wind_ms, gust_ms, wind_from_deg, warm -1..1, hour
## (the hour of the day to open on), words}. Look only; the numbers that decide
## how hard it rains or blows on screen are estimates.
static func replay_for(e: Dictionary, metric: bool = true) -> Dictionary:
	var day: Dictionary = e.get("day", {})
	var kind := str(e.get("kind", ""))
	var tmax := float(day.get("tmax", NAN))
	var tmin := float(day.get("tmin", NAN))
	var precip := float(day.get("precip", 0.0))
	var snow := float(day.get("snow", 0.0))
	var wind := float(day.get("wind", NAN))
	var gust := float(day.get("gust", NAN))
	if is_nan(precip): precip = 0.0
	if is_nan(snow): snow = 0.0
	if is_nan(wind): wind = 3.0
	if is_nan(gust): gust = wind * 1.5
	var wdir := float(day.get("wdir", 270.0))
	if is_nan(wdir): wdir = 270.0
	var snow_k := clampf(snow / 25.0, 0.0, 1.0)
	var rain_mm := maxf(precip - snow / 0.7, 0.0)      # Open-Meteo counts 7 cm of snow per 10 mm of water
	var rain_k := clampf(rain_mm / 60.0, 0.0, 1.0)
	var out := {"kind": kind, "deck": "", "hazard": "", "severity": 0.0, "rain": rain_k, "snow": snow_k,
		"wind_ms": wind, "gust_ms": gust, "wind_from_deg": wdir, "warm": 0.0, "hour": 14.0, "words": ""}
	if not is_nan(tmax):
		out["warm"] = clampf((tmax - 18.0) / 22.0, -1.0, 1.0)
	if snow_k > 0.02:
		out["deck"] = "ns_rain"
		out["hazard"] = "blizzard"
		out["severity"] = clampf(0.25 + snow_k * 0.6 + clampf((gust - 12.0) / 30.0, 0.0, 0.3), 0.0, 1.0)
		out["hour"] = 11.0
	elif rain_k > 0.03:
		out["deck"] = "ns_rain"
		if rain_mm >= 40.0 and gust >= 15.0:
			out["hazard"] = "thunderstorm"
			out["severity"] = clampf(0.3 + rain_k * 0.5, 0.0, 0.9)
		out["hour"] = 13.0
	elif kind in ["gust", "wind"] or gust >= 20.0:
		out["deck"] = "sc_overcast" if gust >= 20.0 else "fair_cu"
		out["hazard"] = "damaging_winds"
		out["severity"] = clampf((gust - 14.0) / 22.0, 0.15, 1.0)
		out["hour"] = 15.0
	elif kind in ["cold", "freeze"] or (not is_nan(tmin) and tmin <= -8.0 and kind != "hot"):
		out["hazard"] = "cold_snap"
		out["severity"] = clampf((-tmin) / 30.0, 0.2, 1.0) if not is_nan(tmin) else 0.4
		out["hour"] = 7.5
		out["warm"] = -1.0
	elif kind in ["hot", "heat", "dry"]:
		out["hazard"] = "heatwave" if (not is_nan(tmax) and tmax >= 32.0) else ""
		out["severity"] = clampf((tmax - 30.0) / 14.0, 0.2, 1.0) if not is_nan(tmax) else 0.3
		out["hour"] = 15.0
	var bits: Array = []
	if not is_nan(tmax) and not is_nan(tmin):
		bits.append("%.0f to %.0f °C" % [tmin, tmax] if metric else "%.0f to %.0f °F" % [tmin * 1.8 + 32.0, tmax * 1.8 + 32.0])
	if rain_mm >= 0.5:
		bits.append(str(words_for("rain", rain_mm, metric)[0]) + " of rain")
	if snow >= 0.5:
		bits.append(str(words_for("snow", snow, metric)[0]) + " of snow")
	bits.append("gusts to %s from the %s" % [str(words_for("gust", gust, metric)[0]), compass(wdir)])
	out["words"] = ", ".join(bits)
	return out


static func compass(deg: float) -> String:
	var names := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	return names[int(floor(fposmod(deg + 22.5, 360.0) / 45.0)) % 8]
