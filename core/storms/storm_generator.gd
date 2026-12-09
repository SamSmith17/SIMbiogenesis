class_name StormGenerator
extends RefCounted
## Future disasters drawn from the site's own records (F-048 slice 11). Pure and static: given the rates
## (StormRates) it makes the storms, fires and floods of a span of years. Nothing here knows the world.
##
## STABLE: what happens in calendar year Y to kind K depends only on (the site rounded to 0.01 degree,
## the seed, K, Y), never on where the span starts, how long it is or on a running generator. Asking for
## one year and for ten agree about the first. `times` (how many times as often as it really comes) only
## THINS a draw made at TIMES_CAP times the rate, so raising it keeps every event a lower value had and adds more.
##
## Tornadoes and tropical cyclones are ANALOGS of real ones in the site's records: the real one's month,
## hour, rating, width, length, direction and speed (a hurricane's whole track and life) are reused, and
## moved to the drawn year. Derechos, cloudbursts, floods and wildfires are made by the plans from drawn
## numbers inside realistic ranges. Every range below is an ESTIMATE.

const TIMES_CAP := 50.0
const HOURS_PER_YEAR := 365.2425 * 24.0
## A real storm's date is moved to the drawn year, then jittered by up to this.
const JITTER_DAYS := 3.0
const JITTER_HOURS := 1.5
## A hurricane keeps its real geography, then shifts by up to this (so it is not the same storm again).
const HURRICANE_SHIFT_M := 80000.0
const MAX_PER_YEAR := 400
const MONTHS := ["January", "February", "March", "April", "May", "June", "July", "August", "September",
	"October", "November", "December"]
const TYPE_OF := {"tornado": "storm", "hurricane": "storm", "squall_line": "storm", "cloudburst": "storm",
	"flood": "flood", "wildfire": "wildfire", "solar_storm": "solar"}
const LABEL_OF := {"tornado": "Tornado, {m} {y}", "hurricane": "Hurricane, {m} {y}", "squall_line": "Derecho, {m} {y}",
	"cloudburst": "Cloudburst, {m} {y}", "flood": "Flood, {m} {y}", "wildfire": "Wildfire, {m} {y}",
	"solar_storm": "Solar storm, {m} {y}"}
## When in the day a made kind starts (hours, local): derechos in the evening and night, cloudbursts
## from the afternoon on, fires from midday to dusk.
const HOURS_OF := {"squall_line": [16.0, 23.5], "cloudburst": [14.0, 23.0], "flood": [0.0, 23.9], "wildfire": [12.0, 17.0],
	"solar_storm": [0.0, 23.9]}


static func _u(site: Dictionary, sd: int, kind: String, year: int, k: int, salt: String) -> float:
	# Whole hundredths of a degree as integers: formatting floats here was most of a 50x plan's time.
	var key := "%d|%d|%d|%s|%d|%d|%s" % [roundi(float(site["lat"]) * 100.0), roundi(float(site["lon"]) * 100.0), sd, kind, year, k, salt]
	return float(NpcHash.mix(key) % 16777216) / 16777216.0


## A Poisson count from one uniform draw (the inverse of the distribution).
static func _poisson(lam: float, u: float) -> int:
	lam = clampf(lam, 0.0, 500.0)
	if lam <= 0.0:
		return 0
	var p := exp(-lam)
	var cdf := p
	var n := 0
	while u > cdf and n < MAX_PER_YEAR:
		n += 1
		p *= lam / float(n)
		cdf += p
	return n


static func _pick(weights: Array, u: float) -> int:
	var acc := 0.0
	for i in weights.size():
		acc += float(weights[i])
		if u < acc:
			return i
	return weights.size() - 1


static func _days_before_year(y: int) -> int:
	var yy := y - 1
	return 365 * yy + yy / 4 - yy / 100 + yy / 400


## Absolute hours (the clock's) of a calendar date and hour.
static func abs_hours(clock: CelestialClock, y: int, m: int, d: int, hour: float) -> float:
	var doy := 0
	for mm in range(1, m):
		doy += clock.get_days_in_month(mm, y)
	doy += d
	return float(_days_before_year(y) + doy - 1) * 24.0 + hour


static func _month_word(m: int) -> String:
	return I18n.t(str(MONTHS[clampi(m, 1, 12) - 1]))


static func _label(kind: String, abs_h: float, clock: CelestialClock) -> String:
	var dd: Dictionary = clock.abs_hours_to_date(abs_h)
	return I18n.f(str(LABEL_OF[kind]), {"m": _month_word(int(dd["month"])), "y": int(dd["year"])})


static func _id(kind: String, year: int, k: int) -> String:
	var t := str(TYPE_OF[kind])
	if t == "storm":
		return "gen:%s:%d:%d" % [kind, year, k]
	return "gen_%s_%d_%d" % [kind, year, k]


## The year and hour a candidate happens, cheaply (nothing is built): {at_h, ...kind's own draws}.
static func _when(c: Dictionary, site: Dictionary, sd: int, rate: Dictionary, clock: CelestialClock) -> Dictionary:
	var kind := str(c["kind"])
	var y := int(c["year"])
	var k := int(c["k"])
	var out := {}
	var months: Array = rate["months"]
	if kind == "tornado" or kind == "hurricane":
		var pool := StormRates.pool(kind, float(site["lat"]), float(site["lon"]))
		var items: Array = pool["hits"] if kind == "tornado" else pool["rows"]
		if items.is_empty():
			return {}
		var ai := mini(int(_u(site, sd, kind, y, k, "analog") * float(items.size())), items.size() - 1)
		var it: Dictionary = items[ai]
		var real_abs: float = SiteTime.unix_to_site_abs(clock, float(it["unix_closest"]))
		var dd: Dictionary = clock.abs_hours_to_date(real_abs)
		var m := int(dd["month"])
		var day := mini(int(dd["day"]), clock.get_days_in_month(m, y))
		var jd := (_u(site, sd, kind, y, k, "jday") * 2.0 - 1.0) * JITTER_DAYS
		var jh := (_u(site, sd, kind, y, k, "jhour") * 2.0 - 1.0) * JITTER_HOURS
		var target := abs_hours(clock, y, m, day, float(dd["day_time"])) + jd * 24.0 + jh
		out = {"at_h": target, "shift_h": target - real_abs, "analog": it, "real_abs": real_abs}
	else:
		var m2 := _pick(months, _u(site, sd, kind, y, k, "month")) + 1
		var day2 := 1 + mini(int(_u(site, sd, kind, y, k, "day") * float(clock.get_days_in_month(m2, y))), clock.get_days_in_month(m2, y) - 1)
		var hr: Array = HOURS_OF[kind]
		var hour := lerpf(float(hr[0]), float(hr[1]), _u(site, sd, kind, y, k, "hour"))
		out = {"at_h": abs_hours(clock, y, m2, day2, hour)}
	return out


## The record of one candidate ({} when it cannot be made).
static func _build(c: Dictionary, site: Dictionary, sd: int, clock: CelestialClock, rate: Dictionary = {}) -> Dictionary:
	var kind := str(c["kind"])
	var y := int(c["year"])
	var k := int(c["k"])
	var xz: Vector2 = site["xz"]
	var at_h := float(c["at_h"])
	var id := _id(kind, y, k)
	var label := _label(kind, at_h, clock)
	var rec := {}
	var analog := ""
	match kind:
		"tornado":
			var hit: Dictionary = c["analog"]
			var miss := (_u(site, sd, kind, y, k, "miss") * 2.0 - 1.0) * StormRates.NEAR_KM * 1000.0
			var res := StormArchive.make(str(hit["id"]), site, {"mode": "analog", "site_xz": xz, "shift_h": float(c["shift_h"]),
				"miss_m": miss, "id": id, "label": label, "clock": clock})
			rec = res["record"]
			var row := StormArchive.tornado_row(hit, clock)
			analog = I18n.f("{r} tornado of {d}", {"r": str(row["strength"]), "d": str(row["date"]).left(10)})
		"hurricane":
			var row2: Dictionary = c["analog"]
			var ang := _u(site, sd, kind, y, k, "ang") * TAU
			var dist := _u(site, sd, kind, y, k, "dist") * HURRICANE_SHIFT_M
			var res2 := StormArchive.make(str(row2["id"]), site, {"mode": "analog", "site_xz": xz, "shift_h": float(c["shift_h"]),
				"offset": Vector2(cos(ang), sin(ang)) * dist, "id": id, "label": label, "clock": clock})
			rec = res2["record"]
			if float(rec.get("peak_ms", 99.0)) < 33.0:
				label = I18n.f("Tropical storm, {w}", {"w": label.get_slice(", ", 1)})
			analog = I18n.f("{n}, {d}", {"n": str(row2["name"]), "d": str(row2["date"]).left(10)})
		"squall_line":
			rec = StormPlan.make(_squall_choices(c, site, sd, at_h), xz)
		"cloudburst":
			rec = StormPlan.make(_burst_choices(c, site, sd, at_h), xz)
		"flood":
			rec = FloodPlan.make(_flood_choices(c, site, sd, at_h))
		"wildfire":
			rec = WildfirePlan.make(_fire_choices(c, site, sd, at_h), xz)
		"solar_storm":
			rec = SolarStormPlan.make(_solar_choices(c, site, sd, at_h, rate))
	if rec.is_empty():
		return {}
	rec["id"] = id
	rec["label"] = label
	rec["source"] = "generated"
	var t := str(TYPE_OF[kind])
	match t:
		"storm": rec = StormEvent.clean(rec)
		"flood": rec = FloodEvent.clean(rec)
		"solar": rec = SolarStormEvent.clean(rec)
		_: rec = WildfireEvent.clean(rec)
	if rec.is_empty():
		return {}
	return {"type": t, "kind": kind, "record": rec, "analog": analog, "at_h": at_h, "id": id}


## Westerly storms at mid latitudes, easterly in the tropics (the trade winds).
static func _from_deg(site: Dictionary, u: float) -> float:
	if absf(float(site["lat"])) < 25.0:
		return 60.0 + 60.0 * u
	return 225.0 + 90.0 * u


static func _squall_choices(c: Dictionary, site: Dictionary, sd: int, at_h: float) -> Dictionary:
	var y := int(c["year"])
	var k := int(c["k"])
	var kd := "squall_line"
	return {"kind": kd, "arrives_abs_h": at_h, "from_deg": _from_deg(site, _u(site, sd, kd, y, k, "dir")),
		"speed_ms": 18.0 + 14.0 * _u(site, sd, kd, y, k, "speed"), "peak_ms": 26.0 + 16.0 * _u(site, sd, kd, y, k, "peak"),
		"radius_m": 60000.0 + 90000.0 * _u(site, sd, kd, y, k, "len"), "rain_mmh": 40.0 + 50.0 * _u(site, sd, kd, y, k, "rain"),
		"miss_m": (_u(site, sd, kd, y, k, "miss") * 2.0 - 1.0) * 40000.0, "lat": float(site["lat"]),
		"label": ""}


static func _burst_choices(c: Dictionary, site: Dictionary, sd: int, at_h: float) -> Dictionary:
	var y := int(c["year"])
	var k := int(c["k"])
	var kd := "cloudburst"
	return {"kind": kd, "arrives_abs_h": at_h, "from_deg": 360.0 * _u(site, sd, kd, y, k, "dir"),
		"speed_ms": 1.0 + 3.0 * _u(site, sd, kd, y, k, "speed"), "peak_ms": 4.0 + 8.0 * _u(site, sd, kd, y, k, "peak"),
		"radius_m": 8000.0 + 22000.0 * _u(site, sd, kd, y, k, "len"), "rain_mmh": 30.0 + 60.0 * _u(site, sd, kd, y, k, "rain"),
		"miss_m": (_u(site, sd, kd, y, k, "miss") * 2.0 - 1.0) * 10000.0, "lat": float(site["lat"]), "label": ""}


## Small floods are common, big ones rare: the size is a cube of a uniform draw.
static func _flood_choices(c: Dictionary, site: Dictionary, sd: int, at_h: float) -> Dictionary:
	var y := int(c["year"])
	var k := int(c["k"])
	var kd := "flood"
	var big := pow(_u(site, sd, kd, y, k, "size"), 3.0)
	var rain := _u(site, sd, kd, y, k, "kind") < 0.6
	return {"kind": "rain" if rain else "river", "now_h": at_h, "in_h": 0.0, "source": "generated",
		"rain_mm": 40.0 + 200.0 * big, "rain_h": 6.0 + 18.0 * _u(site, sd, kd, y, k, "span"), "soak": 0.3,
		"rise_m": 0.8 + 6.0 * big, "hours": 36.0 + 84.0 * _u(site, sd, kd, y, k, "span")}


## A solar storm of G4 or more: G5 with the share NOAA's scales give it (4 of 60 days), else G4 (Kp 8 to
## 8.6). How long it lasts is drawn between a day and two and a half. The G5 draw is a plain uniform.
static func _solar_choices(c: Dictionary, site: Dictionary, sd: int, at_h: float, rate: Dictionary) -> Dictionary:
	var y := int(c["year"])
	var k := int(c["k"])
	var kd := "solar_storm"
	var g5 := _u(site, sd, kd, y, k, "g") < float(rate.get("g5_share", 0.0667))
	var peak := 9.0 if g5 else 8.0 + 0.6 * _u(site, sd, kd, y, k, "peak")
	return {"peak_kp": peak, "now_h": at_h, "in_h": 0.0, "source": "generated", "hours": 24.0 + 36.0 * _u(site, sd, kd, y, k, "len"),
		"seed": int(NpcHash.mix("%s|%d|%d" % [kd, y, k]) & 0x7fffffff), "label": ""}


static func _fire_choices(c: Dictionary, site: Dictionary, sd: int, at_h: float) -> Dictionary:
	var y := int(c["year"])
	var k := int(c["k"])
	var kd := "wildfire"
	return {"cond": "red_flag", "now_h": at_h, "in_h": 0.0, "dist_m": 800.0 + 3200.0 * _u(site, sd, kd, y, k, "dist"),
		"bearing_deg": 225.0 + 90.0 * _u(site, sd, kd, y, k, "dir"), "wind_ms": 8.0 + 10.0 * _u(site, sd, kd, y, k, "wind"),
		"dryness": 0.7 + 0.7 * _u(site, sd, kd, y, k, "dry"), "hours": 24.0 + 24.0 * _u(site, sd, kd, y, k, "len")}


## The first year (calendar) of a span and the last.
static func _years(clock: CelestialClock, from_h: float, years: float) -> Vector2i:
	var a: Dictionary = clock.abs_hours_to_date(from_h)
	var b: Dictionary = clock.abs_hours_to_date(from_h + years * HOURS_PER_YEAR)
	return Vector2i(int(a["year"]), int(b["year"]))


## The candidates of a span with their times, nothing built: [{kind, year, k, at_h, ...}] in time order.
static func candidates(site: Dictionary, rates: Dictionary, from_abs_h: float, years: float, opts: Dictionary = {}) -> Array:
	return _candidates(site, rates, from_abs_h, years, opts)["list"]


## candidates() plus `skipped`: with opts.cap ({kind: n}), a kind stops being drawn in full once n of it are
## in the span; later years are only counted (they could never be made: the list is full before them).
static func _candidates(site: Dictionary, rates: Dictionary, from_abs_h: float, years: float, opts: Dictionary = {}) -> Dictionary:
	var caps: Dictionary = opts.get("cap", {})
	var skipped := 0
	var sd := int(opts.get("seed", 0))
	var times := clampf(float(opts.get("times", 1.0)), 0.0, TIMES_CAP)
	var clock: CelestialClock = opts.get("clock") if opts.get("clock") is CelestialClock else _clock_for(site)
	var kinds: Array = opts.get("kinds", StormRates.KINDS)
	var span := _years(clock, from_abs_h, years)
	var end_h := from_abs_h + years * HOURS_PER_YEAR
	var out: Array = []
	for ki in kinds.size():
		var kind := str(kinds[ki])
		var rate: Dictionary = rates.get(kind, {})
		if rate.is_empty() or not bool(rate.get("known", false)) or float(rate.get("per_year", 0.0)) <= 0.0 or times <= 0.0:
			continue
		var lam := float(rate["per_year"]) * TIMES_CAP
		var keep := times / TIMES_CAP
		var cap := int(caps.get(kind, -1))
		var got := 0
		for y in range(span.x, span.y + 1):
			var n := _poisson(lam, _u(site, sd, kind, y, 0, "count"))
			if cap >= 0 and got >= cap and y < span.y:
				for k in n:
					if _u(site, sd, kind, y, k, "keep") < keep:
						skipped += 1
				continue
			for k in n:
				if _u(site, sd, kind, y, k, "keep") >= keep:
					continue
				# `tie` orders two at the same hour the way _id would, without building strings in the sort.
				var c := {"kind": kind, "year": y, "k": k, "tie": (ki * 100000 + y) * 100000 + k}
				var w := _when(c, site, sd, rate, clock)
				if w.is_empty():
					continue
				var at_h := float(w["at_h"])
				if at_h < from_abs_h or at_h >= end_h:
					continue
				c.merge(w)
				out.append(c)
				got += 1
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if float(a["at_h"]) != float(b["at_h"]):
			return float(a["at_h"]) < float(b["at_h"])
		return int(a["tie"]) < int(b["tie"]))
	return {"list": out, "skipped": skipped}


static func _clock_for(site: Dictionary) -> CelestialClock:
	var c := CelestialClock.new()
	c.longitude = float(site["lon"])
	return c


## The events of a span. site = {lat, lon, xz (Vector2: the site's place on the map)}; rates =
## StormRates.rates(); opts = {times (default 1), seed (0), felt_only (false), clock, kinds, room
## ({storm, wildfire, flood, solar}: how many of each list may be made, default the lists' own caps)}.
## Returns {events: [{type "storm" | "wildfire" | "flood" | "solar", kind, record, analog, at_h, id}] in time order,
## left_out (how many were not made because a list was full), found (how many candidates there were)}.
static func plan(site: Dictionary, rates: Dictionary, from_abs_h: float, years: float, opts: Dictionary = {}) -> Dictionary:
	var sd := int(opts.get("seed", 0))
	var clock: CelestialClock = opts.get("clock") if opts.get("clock") is CelestialClock else _clock_for(site)
	var room := {"storm": StormEvent.MAX_EVENTS, "wildfire": WildfireEvent.MAX, "flood": FloodEvent.MAX, "solar": SolarStormEvent.MAX}
	var given: Dictionary = opts.get("room", {})
	for t: String in given:
		room[t] = int(given[t])
	var felt := bool(opts.get("felt_only", false))
	# A kind whose own draws fill its list never needs its later years built. Not storms when only the felt
	# ones are kept (an early one may be dropped); twice the room in case a record cannot be made.
	var caps := {}
	for kind: String in TYPE_OF:
		var t0 := str(TYPE_OF[kind])
		if not (felt and t0 == "storm"):
			caps[kind] = int(room[t0]) * 2
	var o2 := opts.duplicate()
	o2["cap"] = caps
	var cres := _candidates(site, rates, from_abs_h, years, o2)
	var cands: Array = cres["list"]
	var xz: Vector2 = site["xz"]
	var made: Dictionary = {"storm": 0, "wildfire": 0, "flood": 0, "solar": 0}
	var events: Array = []
	var left := int(cres["skipped"])
	for c: Dictionary in cands:
		var t := str(TYPE_OF[str(c["kind"])])
		if int(made[t]) >= int(room[t]):
			left += 1
			continue
		var e := _build(c, site, sd, clock, rates.get(str(c["kind"]), {}))
		if e.is_empty():
			continue
		if felt and t == "storm" and not is_felt(e["record"], xz):
			continue
		made[t] = int(made[t]) + 1
		events.append(e)
	return {"events": events, "left_out": left, "found": cands.size() + int(cres["skipped"])}


## Samples across a passage for the weather test below.
const FELT_SAMPLES := 40
## Hours either side of the closest approach that are looked at (a hurricane's reach is days wide).
const FELT_WINDOW_H := {"hurricane": 18.0}
const FELT_WINDOW_DEFAULT_H := 3.0


## True when the storm changes the weather at the site: any of the weights the weather overlay reads
## (wind, cloud, rain, air, code, cape, pressure) reaches StormPlan.FELT_W at some time near its closest
## approach. A cheap stand-in for StormPlan.summary()'s `hits` (40 samples against up to 600: a hurricane's
## summary is 50 ms); it also counts a tornado's cloud and rain, which reach 25 km and more, not only
## its vortex, so a tornado that passes 15 km away is "felt" as the weather overlay would show it.
static func is_felt(ev: Dictionary, site: Vector2) -> bool:
	var tr: Array = ev["track"]
	var best := INF
	var best_t := StormEvent.start_h(ev)
	for i in tr.size() - 1:
		var a: Array = tr[i]
		var b: Array = tr[i + 1]
		var ax := float(a[1]) - site.x
		var az := float(a[2]) - site.y
		var dx := float(b[1]) - float(a[1])
		var dz := float(b[2]) - float(a[2])
		var l2 := dx * dx + dz * dz
		var f := clampf(-(ax * dx + az * dz) / l2, 0.0, 1.0) if l2 > 1e-9 else 0.0
		var d := Vector2(ax + dx * f, az + dz * f).length()
		if d < best:
			best = d
			best_t = lerpf(float(a[0]), float(b[0]), f)
	var w := float(FELT_WINDOW_H.get(str(ev["kind"]), FELT_WINDOW_DEFAULT_H))
	var t0 := maxf(StormEvent.start_h(ev), best_t - w)
	var t1 := minf(StormEvent.end_h(ev), best_t + w)
	for j in FELT_SAMPLES + 1:
		var t := lerpf(t0, t1, float(j) / float(FELT_SAMPLES))
		var fl := StormEvent.field_at(ev, site.x, site.y, t)
		for k: String in StormOverlay.WEIGHT_KEYS:
			if fl.has(k) and float(fl[k]) >= StormPlan.FELT_W:
				return true
	return false


## Just the events (see plan()).
static func events(site: Dictionary, rates: Dictionary, from_abs_h: float, years: float, opts: Dictionary = {}) -> Array:
	return plan(site, rates, from_abs_h, years, opts)["events"]
