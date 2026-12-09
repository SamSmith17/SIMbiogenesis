class_name StormPlan
extends RefCounted
## What a player's choices make of a storm, and what it does to the site (F-048
## slice 3). Pure: the Storms panel, the timeline band and "Watch it" all read
## the same numbers from here, so they cannot disagree.
##
## Nothing here knows a kind by name: what may be chosen comes from the kind's
## `params` row in StormEvent.KINDS, and what the storm does comes from
## StormEvent.field_at.

## A storm is felt at the site where the field replaces this much of the day's
## weather (StormEvent's `w`).
const FELT_W := 0.05
## Hours of the day before and after the passage that "Watch it" includes.
const WATCH_LEAD_H := 0.25
## The passage should last about this long on screen, in real seconds.
const WATCH_SECONDS := 50.0
## Fastest "Watch it" runs: 1 sim hour a second (the bar's Max is 2).
const WATCH_MAX_SCALE := 1.0
const WATCH_MIN_SCALE := 1.0 / 3600.0
const MAX_SAMPLES := 600
const COMPASS := ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]


## The default of each choice a kind offers.
static func defaults(kind: String) -> Dictionary:
	var out := {}
	var row: Dictionary = StormEvent.KINDS.get(kind, {})
	var params: Dictionary = row.get("params", {})
	for k: String in params:
		out[k] = float((params[k] as Array)[3])
	return out


## `[least, most, step, default]` of one choice, or [] when the kind has none.
static func param(kind: String, key: String) -> Array:
	var row: Dictionary = StormEvent.KINDS.get(kind, {})
	return ((row.get("params", {}) as Dictionary).get(key, []) as Array).duplicate()


static func _n(v: Variant, fallback: float) -> float:
	var f := float(v) if (v is float or v is int) else NAN
	return f if is_finite(f) else fallback


## True for a kind with a leading edge (a gust front): its words give the hour the
## front arrives, and it may name how long "Watch it" runs.
static func has_front(kind: String) -> bool:
	return bool((StormEvent.KINDS.get(kind, {}) as Dictionary).get("front", false))


## The record for choices: `c` = {kind, arrives_abs_h (when its centre is
## nearest the site), from_deg, speed_ms, peak_ms, radius_m, miss_m (signed, +
## = passes to the right of its direction of travel), rain_mmh, label}. Any
## missing or junk number takes the kind's default. {} when the kind is unknown.
static func make(c: Dictionary, site: Vector2) -> Dictionary:
	var kind := str(c.get("kind", StormEvent.DEFAULTS["kind"]))
	if not StormEvent.KINDS.has(kind):
		return {}
	var d := defaults(kind)
	var pass_h := _n(c.get("arrives_abs_h", NAN), NAN)
	if not is_finite(pass_h):
		return {}
	var from_deg := fposmod(_n(c.get("from_deg", d.get("from_deg", 270.0)), 270.0), 360.0)
	var speed := clampf(_n(c.get("speed_ms", d.get("speed_ms", 18.0)), 18.0), 1.0, 80.0)
	var radius := clampf(_n(c.get("radius_m", d.get("radius_m", 15000.0)), 15000.0),
		StormEvent.LIMITS["radius_m"][0], StormEvent.LIMITS["radius_m"][1])
	var miss := clampf(_n(c.get("miss_m", d.get("miss_m", 0.0)), 0.0), -1.0e6, 1.0e6)
	var sx := site.x if is_finite(site.x) else 0.0
	var sz := site.y if is_finite(site.y) else 0.0
	var dir := WindMath.downwind_xz(from_deg)
	# On a map with north up and z south, the right of a heading (dx, dz) is (-dz, dx).
	var right := Vector2(-dir.y, dir.x)
	var cx := sx + right.x * miss
	var cz := sz + right.y * miss
	# Starts and ends well outside what it reaches, so it never appears over the site.
	var reach := radius * 2.5 + absf(miss) + 10000.0
	var krow: Dictionary = StormEvent.KINDS[kind]
	var extra := {}
	for k: String in krow.get("keys", {}):
		var kl: Array = (krow["keys"] as Dictionary)[k]
		extra[k] = clampf(_n(c.get(k, d.get(k, kl[2])), float(kl[2])), float(kl[0]), float(kl[1]))
	if krow.has("reach_m"):
		# A kind with an object on the ground starts and ends well off its path.
		reach = maxf(reach, float(extra.get("path_m", 0.0)) + absf(miss) + float(krow["reach_m"]))
	if has_front(kind):
		# Its anvil runs 50 km ahead of the front and its rain 110 km behind it.
		reach = maxf(reach, radius + absf(miss) + 200000.0)
	var ev := {
		"kind": kind, "source": "directed", "radius_m": radius,
		"peak_ms": _n(c.get("peak_ms", d.get("peak_ms", 35.0)), 35.0),
		"rain_mmh": _n(c.get("rain_mmh", d.get("rain_mmh", 15.0)), 15.0),
		"track": StormEvent.straight_track(pass_h, cx, cz, from_deg, speed, reach),
		"seed": absi(hash([kind, snappedf(pass_h, 0.001), from_deg, miss])) % 100000,
		"label": str(c.get("label", "")).strip_edges(),
	}
	ev.merge(extra)
	if (krow.get("flags", []) as Array).has("south"):
		ev["south"] = bool(c.get("south", _n(c.get("lat", 0.0), 0.0) < 0.0))
	# What a kind's record starts with (a squall line's cold pool and mesohigh).
	var rec: Dictionary = (StormEvent.KINDS[kind] as Dictionary).get("record", {})
	for k: String in rec:
		ev[k] = float(rec[k])
	if is_saffir(kind):
		# The central fall follows the wind (Atkinson & Holliday 1977) unless the choices name one.
		var pl: Array = (krow.get("limits", {}) as Dictionary).get("peak_ms", StormEvent.LIMITS["peak_ms"])
		var pk := clampf(float(ev["peak_ms"]), float(pl[0]), float(pl[1]))
		ev["pressure_drop_hpa"] = clampf(_n(c.get("pressure_drop_hpa", NAN), StormEvent.hur_dp_hpa(pk)), 10.0, 120.0)
	if str(ev["label"]).is_empty():
		ev["label"] = str((StormEvent.KINDS[kind] as Dictionary).get("label", kind))
	return StormEvent.clean(ev)


## True for a kind the plan words as a Saffir-Simpson category.
static func is_saffir(kind: String) -> bool:
	return str((StormEvent.KINDS.get(kind, {}) as Dictionary).get("scale", "")) == "saffir"


## Saffir-Simpson category of a sustained wind (m/s): -1 under 17.5 (a depression), 0 a tropical
## storm, 1..5 from 33, 43, 50, 58 and 70 m/s.
static func category(peak_ms: float) -> int:
	if peak_ms < 17.5:
		return -1
	if peak_ms < 33.0:
		return 0
	var edges := [43.0, 50.0, 58.0, 70.0]
	for i in 4:
		if peak_ms < float(edges[i]):
			return i + 1
	return 5


static func category_word(cat: int) -> String:
	if cat < 0:
		return "Tropical depression"
	if cat == 0:
		return "Tropical storm"
	return "Category %d hurricane" % cat


## Travel speed in m/s from the first leg of the track.
static func speed_ms(ev: Dictionary) -> float:
	var tr: Array = ev.get("track", [])
	if tr.size() < 2:
		return 0.0
	var a: Array = tr[0]
	var b: Array = tr[1]
	var dt := (float(b[0]) - float(a[0])) * 3600.0
	return Vector2(float(b[1]) - float(a[1]), float(b[2]) - float(a[2])).length() / maxf(dt, 1e-6)


## Compass bearing it comes FROM.
static func from_deg(ev: Dictionary) -> float:
	var tr: Array = ev.get("track", [])
	if tr.size() < 2:
		return 0.0
	var a: Array = tr[0]
	var b: Array = tr[1]
	return fposmod(WindMath.from_deg_of(Vector2(float(b[1]) - float(a[1]), float(b[2]) - float(a[2]))), 360.0)


## "west", "north-east"…
static func compass_word(deg: float) -> String:
	return COMPASS[int(roundf(fposmod(deg, 360.0) / 45.0)) % 8]


## When and how hard the site feels it: {hits, first_h, peak_h, last_h,
## peak_wind_ms, peak_gust_ms, closest_m, closest_h}. `hits` false means the
## field never reaches it (the other numbers then describe the closest pass).
static func summary(ev: Dictionary, site: Vector2) -> Dictionary:
	var out := {"hits": false, "first_h": NAN, "peak_h": NAN, "last_h": NAN, "peak_wind_ms": 0.0,
		"peak_gust_ms": 0.0, "closest_m": INF, "closest_h": NAN, "rain_last_h": NAN,
		"eye_over": false, "eye_from": NAN, "eye_to": NAN}
	if ev.is_empty() or not ev.has("track"):
		return out
	var t0 := StormEvent.start_h(ev)
	var t1 := StormEvent.end_h(ev)
	var n := clampi(int(ceil((t1 - t0) * 3600.0 / 30.0)), 8, MAX_SAMPLES)
	var best_w := -1.0
	var best_d := INF
	for i in n + 1:
		var h := t0 + (t1 - t0) * float(i) / float(n)
		var st := StormEvent.state_at(ev, h)
		if bool(st["active"]):
			var d := Vector2(float(st["x"]) - site.x, float(st["z"]) - site.y).length()
			if d < float(out["closest_m"]):
				out["closest_m"] = d
				out["closest_h"] = h
		var f := StormEvent.field_at(ev, site.x, site.y, h)
		if float(f["w"]) < FELT_W:
			continue
		out["hits"] = true
		if not is_finite(float(out["first_h"])):
			out["first_h"] = h
		out["last_h"] = h
		var wind := (f["wind"] as Vector2).length()
		# The core is a flat top: of equal winds, the peak is where it is nearest.
		var d_now := Vector2(float(st["x"]) - site.x, float(st["z"]) - site.y).length()
		if wind > best_w + 1e-3 or (absf(wind - best_w) <= 1e-3 and d_now < best_d):
			best_w = maxf(wind, best_w)
			best_d = d_now
			out["peak_h"] = h
			out["peak_wind_ms"] = wind
		out["peak_gust_ms"] = maxf(float(out["peak_gust_ms"]), float(f["gust_ms"]))
		if float(f["rain_mmh"]) >= 0.5:
			out["rain_last_h"] = h
	if has_front(str(ev.get("kind", ""))) and bool(out["hits"]):
		_refine_front(ev, site, out, (t1 - t0) / float(n))
	if StormEvent.has_core(str(ev.get("kind", ""))):
		_refine_core(ev, site, out, (t1 - t0) / float(n))
	if bool((StormEvent.KINDS.get(str(ev.get("kind", "")), {}) as Dictionary).get("eye", false)):
		_refine_eye(ev, site, out, (t1 - t0) / float(n))
	return out


## A hurricane's eyewall passes in an hour or two and the coarse scan steps minutes: scan 800 steps
## across the pass (three eyewall radii each side of the closest approach) for the true closest
## approach, the strongest wind and gust, and when the eye (0.75 Rm, only a hurricane has one) is
## over the site.
static func _refine_eye(ev: Dictionary, site: Vector2, out: Dictionary, step_h: float) -> void:
	var c0 := float(out["closest_h"])
	if not is_finite(c0):
		return
	var rm := float(ev["radius_m"])
	# A real storm's size changes along its track (`life`): the window takes its widest.
	var life: Variant = ev.get("life")
	if life is Array:
		for e in life as Array:
			rm = maxf(rm, float((e as Array)[2]))
	var win := 3.0 * rm / maxf(speed_ms(ev), 0.5) / 3600.0 + 2.0 * step_h
	var t_a := maxf(c0 - win, StormEvent.start_h(ev))
	var t_b := minf(c0 + win, StormEvent.end_h(ev))
	var best := INF
	var bh := c0
	var best_w := float(out["peak_wind_ms"]) if bool(out["hits"]) else -1.0
	var n := 800
	for i in n + 1:
		var h := t_a + (t_b - t_a) * float(i) / float(n)
		var st := StormEvent.state_at(ev, h)
		if not bool(st["active"]):
			continue
		var d := Vector2(float(st["x"]) - site.x, float(st["z"]) - site.y).length()
		if d < best:
			best = d
			bh = h
		var evh := StormEvent.with_life(ev, h)
		var has_eye := smoothstep(StormEvent.HUR_EYE_FROM_MS, StormEvent.HUR_EYE_FULL_MS, float(evh["peak_ms"])) > 0.5
		if has_eye and d < StormEvent.HUR_EYE_R * float(evh["radius_m"]):
			if not is_finite(float(out["eye_from"])):
				out["eye_from"] = h
			out["eye_to"] = h
		var f := StormEvent.field_at(ev, site.x, site.y, h)
		if float(f["w"]) < FELT_W:
			continue
		if not bool(out["hits"]):
			out["hits"] = true
		out["first_h"] = minf(float(out["first_h"]), h) if is_finite(float(out["first_h"])) else h
		out["last_h"] = maxf(float(out["last_h"]), h) if is_finite(float(out["last_h"])) else h
		var wind := (f["wind"] as Vector2).length()
		if wind > best_w + 1e-3:
			best_w = wind
			out["peak_h"] = h
			out["peak_wind_ms"] = wind
		out["peak_gust_ms"] = maxf(float(out["peak_gust_ms"]), float(f["gust_ms"]))
		if float(f["rain_mmh"]) >= 0.5:
			out["rain_last_h"] = h
	if best < INF:
		out["closest_m"] = best
		out["closest_h"] = bh
	out["eye_over"] = is_finite(float(out["eye_from"]))


## A kind with an object on the ground (a tornado) passes in tens of seconds, and the coarse scan
## steps 30 s or more: find the closest approach to the OBJECT, then read the wind half a second
## at a time round it.
static func _refine_core(ev: Dictionary, site: Vector2, out: Dictionary, step_h: float) -> void:
	var t0 := StormEvent.start_h(ev)
	var t1 := StormEvent.end_h(ev)
	var best := INF
	var bh := NAN
	var n := clampi(int(ceil((t1 - t0) * 3600.0 / 10.0)), 8, 4000)
	for i in n + 1:
		var h := t0 + (t1 - t0) * float(i) / float(n)
		var c := StormEvent.core_at(ev, h)
		if not bool(c["on"]):
			continue
		var d := Vector2(float(c["x"]) - site.x, float(c["z"]) - site.y).length()
		if d < best:
			best = d
			bh = h
	if not is_finite(bh):
		return
	out["closest_m"] = best
	out["closest_h"] = bh
	var half := maxf(step_h, 20.0 / 3600.0)
	var m := int(ceil(half * 7200.0))
	var best_w := float(out["peak_wind_ms"]) if bool(out["hits"]) else -1.0
	for i in range(-m, m + 1):
		var h := bh + float(i) / 7200.0
		var f := StormEvent.field_at(ev, site.x, site.y, h)
		if float(f["w"]) < FELT_W:
			continue
		if not bool(out["hits"]):
			out["hits"] = true
			out["first_h"] = h
		out["first_h"] = minf(float(out["first_h"]), h) if is_finite(float(out["first_h"])) else h
		out["last_h"] = maxf(float(out["last_h"]), h) if is_finite(float(out["last_h"])) else h
		var wind := (f["wind"] as Vector2).length()
		if wind > best_w + 1e-3:
			best_w = wind
			out["peak_h"] = h
			out["peak_wind_ms"] = wind
		out["peak_gust_ms"] = maxf(float(out["peak_gust_ms"]), float(f["gust_ms"]))


## Enhanced Fujita rating of a 3-second gust (m/s): -1 under 65 mph, else 0..5 (NWS EF scale:
## 65-85, 86-110, 111-135, 136-165, 166-200, over 200 mph).
static func ef(gust_ms: float) -> int:
	var mph := gust_ms * 2.23694
	if mph < 65.0:
		return -1
	var edges := [86.0, 111.0, 136.0, 166.0]
	for i in 4:
		if mph < float(edges[i]):
			return i
	return 4 if mph <= 200.0 else 5


## A front rises in seconds, and the coarse scan steps 30 s or more: find the
## peak again a second at a time round it.
static func _refine_front(ev: Dictionary, site: Vector2, out: Dictionary, step_h: float) -> void:
	var c0 := float(out["peak_h"])
	var best_w := -1.0
	var n := int(ceil(step_h * 3600.0))
	for i in range(-n, n + 1):
		var h := c0 + float(i) / 3600.0
		var f := StormEvent.field_at(ev, site.x, site.y, h)
		if float(f["w"]) < FELT_W:
			continue
		var wind := (f["wind"] as Vector2).length()
		if wind > best_w + 1e-3:
			best_w = wind
			out["peak_h"] = h
			out["peak_wind_ms"] = maxf(float(out["peak_wind_ms"]), wind)
		out["peak_gust_ms"] = maxf(float(out["peak_gust_ms"]), float(f["gust_ms"]))


## "Watch it": {start_h, end_h, time_scale}. The scale is sim hours per real
## second (1/3600 = real time), chosen so the passage over the site lasts about
## WATCH_SECONDS; a storm that misses is watched round its closest pass.
static func watch(ev: Dictionary, site: Vector2) -> Dictionary:
	var s := summary(ev, site)
	var a := float(s["first_h"])
	var b := float(s["last_h"])
	if not bool(s["hits"]):
		var c := float(s["closest_h"])
		if not is_finite(c):
			return {}
		var half := 0.5 * minf(StormEvent.end_h(ev) - StormEvent.start_h(ev), 2.0)
		a = c - half
		b = c + half
	var lead := WATCH_LEAD_H
	var tail := WATCH_LEAD_H
	var span := b - a
	var wh: Array = (StormEvent.KINDS.get(str(ev.get("kind", "")), {}) as Dictionary).get("watch_h", [])
	if wh.size() == 2 and bool(s["hits"]) and is_finite(float(s["peak_h"])):
		# Hours round the peak, not the whole felt passage (a line's rain trails for hours).
		a = float(s["peak_h"])
		b = a
		lead = float(wh[0])
		tail = float(wh[1])
		span = lead + tail
	var scale := clampf(span / WATCH_SECONDS, WATCH_MIN_SCALE, WATCH_MAX_SCALE)
	return {"start_h": maxf(a - lead, StormEvent.start_h(ev)), "end_h": b + tail,
		"time_scale": scale}


## Where a storm's centre is at an instant (x east, z south).
static func core_at_centre(ev: Dictionary, abs_h: float) -> Vector2:
	var st := StormEvent.state_at(ev, abs_h)
	return Vector2(float(st["x"]), float(st["z"]))


## 14:05 from absolute hours (the clock's own time of day).
static func clock_text(abs_h: float) -> String:
	var m := int(floor(fposmod(abs_h, 24.0) * 60.0 + 0.5)) % 1440
	return "%02d:%02d" % [m / 60, m % 60]


## One plain sentence about a record.
static func words(ev: Dictionary, site: Vector2) -> String:
	if ev.is_empty():
		return ""
	var s := summary(ev, site)
	var dir := compass_word(from_deg(ev))
	var spd := UnitsPref.speed(speed_ms(ev))
	if not bool(s["hits"]):
		return I18n.f("From the {dir} at {spd}. It misses the site by {km}.", {"dir": I18n.t(dir), "spd": spd,
			"km": UnitsPref.dist_m(float(s["closest_m"]), 0) if float(s["closest_m"]) < 1.0e5 else I18n.t("a long way")})
	if bool((StormEvent.KINDS.get(str(ev.get("kind", "")), {}) as Dictionary).get("rated", false)):
		var cm := float(s["closest_m"])
		var cc := StormEvent.core_at(ev, float(s["closest_h"]))
		var side := compass_word(rad_to_deg(atan2(float(cc["x"]) - site.x, -(float(cc["z"]) - site.y))))
		var g := float(s["peak_gust_ms"])
		var rating := ef(g)
		var tail := I18n.f(" ({ef})", {"ef": "EF%d" % rating}) if rating >= 0 else ""
		return I18n.f("From the {dir} at {spd}. It passes {dist} to the {side} at {t}; strongest wind here {gust}{tail}.",
			{"dir": I18n.t(dir), "spd": spd, "dist": UnitsPref.dist_short(cm), "side": I18n.t(side),
			"t": clock_text(float(s["closest_h"])), "gust": UnitsPref.speed(g), "tail": tail})
	if is_saffir(str(ev.get("kind", ""))):
		var head := I18n.t(category_word(category(float(ev["peak_ms"]))))
		var wind_txt := UnitsPref.speed(float(s["peak_wind_ms"]))
		if bool(s["eye_over"]):
			var mid := 0.5 * (float(s["eye_from"]) + float(s["eye_to"]))
			return I18n.f("{head}. The eye passes over the site about {t} (from {a} to {b}); strongest sustained wind here {wind}.",
				{"head": head, "t": clock_text(mid), "a": clock_text(float(s["eye_from"])),
				"b": clock_text(float(s["eye_to"])), "wind": wind_txt})
		var ctr := core_at_centre(ev, float(s["closest_h"]))
		var where := compass_word(rad_to_deg(atan2(ctr.x - site.x, -(ctr.y - site.y))))
		return I18n.f("{head}. It passes {dist} to the {side} about {t}; strongest sustained wind here {wind}.",
			{"head": head, "dist": UnitsPref.dist_short(float(s["closest_m"])), "side": I18n.t(where),
			"t": clock_text(float(s["closest_h"])), "wind": wind_txt})
	if has_front(str(ev.get("kind", ""))):
		var rain_end := float(s["rain_last_h"])
		if not is_finite(rain_end):
			rain_end = float(s["last_h"])
		return I18n.f("From the {dir} at {spd}. The front arrives at {a}, gusts to {gust}, rain until {b}.",
			{"dir": I18n.t(dir), "spd": spd, "a": clock_text(float(s["first_h"])),
			"b": clock_text(rain_end), "gust": UnitsPref.speed(float(s["peak_gust_ms"]))})
	return I18n.f("From the {dir} at {spd}. Over the site {a} to {b}, gusts to {gust}.", {"dir": I18n.t(dir),
		"spd": spd, "a": clock_text(float(s["first_h"])), "b": clock_text(float(s["last_h"])),
		"gust": UnitsPref.speed(float(s["peak_gust_ms"]))})


## One storm's summary is kept by its id until the record or the site changes (a drawn timeline asks
## every frame; sampling the field is not free: a hurricane's is ~50 ms, a tornado's ~12).
static var _sum_cache: Dictionary = {}
## How many summaries the last summaries() call left for a later one (a budget stopped it).
static var pending := 0


## summary() of every record, {id: summary}. With a window (from_h .. to_h, absolute hours: a storm
## whose track is wholly outside it is not summarised and has no entry) and a budget (microseconds:
## at least one is made per call, then it stops once the budget is spent, and `pending` says how many
## are left), a world with many storms years apart costs only what is on screen.
static func summaries(events: Array, site: Vector2, from_h: float = -INF, to_h: float = INF, budget_us: int = 0) -> Dictionary:
	var skey := "%d|%d" % [roundi(site.x / 50.0), roundi(site.y / 50.0)]
	var out := {}
	var todo: Array = []
	var live := {}
	for e in events:
		var ev := e as Dictionary
		var id := str(ev.get("id", ""))
		live[id] = true
		if ev.has("track") and (StormEvent.end_h(ev) < from_h or StormEvent.start_h(ev) > to_h):
			continue
		var sig := hash(ev)
		var c: Variant = _sum_cache.get(id)
		if c != null and int((c as Dictionary)["sig"]) == sig and str((c as Dictionary)["site"]) == skey:
			out[id] = (c as Dictionary)["sum"]
		else:
			todo.append([id, ev, sig])
	pending = 0
	var t0 := Time.get_ticks_usec()
	for i in todo.size():
		if budget_us > 0 and i > 0 and Time.get_ticks_usec() - t0 > budget_us:
			pending = todo.size() - i
			break
		var item: Array = todo[i]
		var sm := summary(item[1], site)
		_sum_cache[item[0]] = {"sig": item[2], "site": skey, "sum": sm}
		out[item[0]] = sm
	# Records that are gone take their summaries with them.
	if _sum_cache.size() > live.size() + 64:
		for k: String in _sum_cache.keys():
			if not live.has(k):
				_sum_cache.erase(k)
	return out
