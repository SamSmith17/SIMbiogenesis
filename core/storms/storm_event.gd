class_name StormEvent
extends RefCounted
## One storm with a PLACE, a PATH and a time (F-048 slice 2). Pure: what it does
## at any point at any instant is a function of the record and the clock, so it
## scrubs backwards, replays and films like the clouds and the fire do.
##
## A hazard (HazardState) is one set of numbers for the site. A tornado, a shelf
## cloud or an eyewall is an object, and this is the record for it.
##
## Record (JSON safe):
##   id, label       text
##   kind            one of KINDS
##   source          "replay" (real, here) | "transplant" (real, moved here)
##                   | "generated" | "directed" (the player placed it)
##   track           [[abs_h, x_m, z_m], ...] in time order, at least two points.
##                   abs_h is the clock's absolute hours (64-bit: never a Vector).
##                   x east, z south, metres in the map's frame.
##   radius_m        half width of what it covers on the ground
##   peak_ms         strongest sustained wind
##   gust_ratio      gust over sustained wind
##   rain_mmh        heaviest rain
##   temp_drop_c     how much colder the air under it is
##   pressure_drop_hpa  the fall at its centre
##   cover           cloud cover under it, 0..1
##   ramp_h          hours it takes to build at the start and die at the end
##   seed            for anything invented about its shape
##   life            OPTIONAL, only for a kind whose row says `life` (a hurricane): a real storm's
##                   changes of strength, [[abs_h, peak_ms, radius_m], ...] in time order. Between two
##                   entries both numbers are linear in time, before the first and after the last they
##                   hold. peak_ms / radius_m on the record are then the strongest of them (what the
##                   plan words and the panel show); with no `life` the record is read as it always was.
##
## A NEW KIND adds a row to KINDS and a branch in _shape(): the ONE place that
## says what a kind does at a point. Everything else (weather overlay, hazards,
## saving, the timeline) reads field_at().

const KINDS := {
	# A moving disc of straight-line wind. The plainest storm there is: what the
	# contract is tested on, and what a kind is until its own slice lands.
	# `params` is what a player may choose when placing one (StormPlan, the Storms
	# panel): key -> [least, most, step, default]. A kind brings its own.
	"windstorm": {"label": "Wind storm", "params": {
		"from_deg": [0.0, 355.0, 5.0, 270.0], "speed_ms": [3.0, 40.0, 1.0, 18.0],
		"peak_ms": [10.0, 70.0, 1.0, 35.0], "radius_m": [2000.0, 60000.0, 1000.0, 15000.0],
		"rain_mmh": [0.0, 100.0, 1.0, 15.0], "miss_m": [-40000.0, 40000.0, 1000.0, 0.0]}},
	# A cloudburst (F-048 slice 9): a slow, wide area of heavy rain with little wind: what floods a
	# valley. radius_m = the radius of the rain, which holds its full rate over most of that and
	# falls away at the edge. It moves slowly (a stalled storm), so the rain over the site lasts
	# hours. No `front`: nothing arrives ahead of it but cloud.
	"cloudburst": {"label": "Cloudburst", "front": false, "watch_h": [2.0, 2.0],
		"limits": {"radius_m": [3000.0, 80000.0], "peak_ms": [0.0, 20.0]},
		"labels": {"radius_m": "Width of the rain", "peak_ms": "Wind"},
		"record": {"temp_drop_c": 4.0, "pressure_drop_hpa": 2.0, "gust_ratio": 1.5},
		"params": {
		"from_deg": [0.0, 355.0, 5.0, 225.0], "speed_ms": [0.5, 8.0, 0.5, 2.0],
		"peak_ms": [0.0, 20.0, 1.0, 6.0], "radius_m": [3000.0, 80000.0, 1000.0, 20000.0],
		"rain_mmh": [10.0, 120.0, 5.0, 40.0], "miss_m": [-40000.0, 40000.0, 1000.0, 0.0]}},
	# A line of thunderstorms with a bowed gust front (derecho). The centre of the
	# record is the front at the middle of the line; radius_m is HALF the line's
	# length. `front` = it has a leading edge (the plan words and watches the
	# front); `watch_h` = hours round the peak that "Watch it" plays; `labels`
	# rename a choice in the panel; `record` = defaults a plan gives the record.
	"squall_line": {"label": "Squall line (derecho)", "front": true, "watch_h": [0.35, 0.5],
		"labels": {"radius_m": "Length"},
		"record": {"temp_drop_c": 8.0, "pressure_drop_hpa": -4.0},
		"params": {
		"from_deg": [0.0, 355.0, 5.0, 270.0], "speed_ms": [15.0, 40.0, 1.0, 25.0],
		"peak_ms": [20.0, 50.0, 1.0, 33.0], "radius_m": [30000.0, 300000.0, 5000.0, 100000.0],
		"rain_mmh": [10.0, 150.0, 5.0, 60.0], "miss_m": [-100000.0, 100000.0, 5000.0, 0.0]}},
	# A supercell with a tornado under it for part of its path (F-048 slice 6a). radius_m = half
	# the width of the damage path (where the wind falls to EF0, 29 m/s); peak_ms = the strongest
	# wind relative to the ground. `keys` = extra record numbers [least, most, default], `flags` =
	# extra record booleans, `limits` = this kind's own range for a LIMITS number, `core` = it has
	# an object (core_at), `rated` = the plan words an EF rating, `reach_m` = how far past its
	# path the track runs each side. Nothing is destroyed: wind and weather only.
	"tornado": {"label": "Tornado", "front": false, "watch_h": [0.12, 0.08], "core": true, "rated": true,
		"reach_m": 45000.0, "keys": {"path_m": [500.0, 200000.0, 15000.0]}, "flags": ["south"],
		"limits": {"radius_m": [25.0, 1300.0], "peak_ms": [30.0, 130.0]},
		"labels": {"radius_m": "Width", "path_m": "Path length"},
		"record": {"temp_drop_c": 5.0, "pressure_drop_hpa": 60.0, "gust_ratio": 1.0},
		"params": {
		"from_deg": [0.0, 355.0, 5.0, 225.0], "speed_ms": [3.0, 30.0, 1.0, 15.0],
		"peak_ms": [30.0, 130.0, 1.0, 65.0], "radius_m": [25.0, 1300.0, 5.0, 150.0],
		"path_m": [500.0, 200000.0, 500.0, 15000.0],
		"rain_mmh": [0.0, 150.0, 5.0, 50.0], "miss_m": [-10000.0, 10000.0, 100.0, 300.0]}},
	# A tropical cyclone (F-048 slice 7a): Holland (1980) wind, spiral rain bands, an eye in the cloud
	# deck, and the sea's surge and waves from the same track (StormSea). radius_m = radius of maximum
	# wind (the eyewall), peak_ms = strongest sustained wind relative to the ground. `scale` = the plan
	# words a Saffir-Simpson category, `sea` = it makes surge and waves, `slow` = it changes over
	# minutes (the hazard memo keeps a minute, not 2 s), `eye` = it may have an eye, `show_radius` =
	# the panel shows radius_m as a radius, `tips` = this kind's own help for a choice.
	"hurricane": {"label": "Hurricane", "front": false, "watch_h": [14.0, 10.0], "scale": "saffir",
		"sea": true, "slow": true, "eye": true, "show_radius": true, "life": true, "reach_m": 900000.0, "flags": ["south"],
		"limits": {"radius_m": [8000.0, 120000.0], "peak_ms": [18.0, 95.0]},
		"labels": {"radius_m": "Eyewall radius"},
		"tips": {"radius_m": "From the middle of the eye to the strongest wind. Most hurricanes: 20 to 50 km.",
			"peak_ms": "Strongest sustained wind. 33 m/s (74 mph) and over makes it a hurricane with an eye."},
		"record": {"temp_drop_c": 3.0, "gust_ratio": 1.3, "ramp_h": 6.0},
		"params": {
		"from_deg": [0.0, 355.0, 5.0, 180.0], "speed_ms": [1.0, 20.0, 1.0, 5.5],
		"peak_ms": [18.0, 95.0, 1.0, 55.0], "radius_m": [8000.0, 120000.0, 1000.0, 30000.0],
		"rain_mmh": [0.0, 150.0, 5.0, 60.0], "miss_m": [-300000.0, 300000.0, 5000.0, 0.0]}},
}
const SOURCES := ["replay", "transplant", "generated", "directed"]
const DEFAULTS := {
	"label": "", "kind": "windstorm", "source": "directed", "radius_m": 8000.0, "peak_ms": 30.0,
	"gust_ratio": 1.4, "rain_mmh": 20.0, "temp_drop_c": 6.0, "pressure_drop_hpa": 4.0,
	"cover": 1.0, "ramp_h": 0.25, "seed": 1,
}
## [least, most] of each number: a saved file or an AI's record cannot ask for
## more than nature has shown (the strongest measured sustained hurricane wind
## is 95 m/s, Patricia 2015; tornado winds reach ~135 m/s by mobile radar).
const LIMITS := {
	"radius_m": [10.0, 1500000.0], "peak_ms": [0.0, 140.0], "gust_ratio": [1.0, 2.5],
	"rain_mmh": [0.0, 300.0], "temp_drop_c": [-10.0, 25.0], "pressure_drop_hpa": [-10.0, 120.0],
	"cover": [0.0, 1.0], "ramp_h": [0.0, 48.0],
}
const MAX_TRACK := 400
const MAX_LIFE := 160
const MAX_EVENTS := 64


## The record with every key present, finite and inside its limits, or {} when it
## cannot be a storm (an unknown kind, a track with no length in time).
static func clean(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var r := raw as Dictionary
	var kind := str(r.get("kind", DEFAULTS["kind"]))
	if not KINDS.has(kind):
		return {}
	var track: Array = []
	var rt: Variant = r.get("track", [])
	if rt is Array:
		for p in rt as Array:
			if not (p is Array) or (p as Array).size() < 3:
				continue
			var h := _num((p as Array)[0])
			var x := _num((p as Array)[1])
			var z := _num((p as Array)[2])
			if not (is_finite(h) and is_finite(x) and is_finite(z)):
				continue
			if not track.is_empty() and h <= float((track.back() as Array)[0]):
				continue
			track.append([h, x, z])
			if track.size() >= MAX_TRACK:
				break
	if track.size() < 2:
		return {}
	var out := {"kind": kind, "track": track}
	out["id"] = str(r.get("id", "")).left(64)
	out["label"] = str(r.get("label", "")).left(120)
	var src := str(r.get("source", DEFAULTS["source"]))
	out["source"] = src if SOURCES.has(src) else str(DEFAULTS["source"])
	var krow: Dictionary = KINDS[kind]
	var klim: Dictionary = krow.get("limits", {})
	for k: String in LIMITS:
		var v := _num(r.get(k, DEFAULTS[k]))
		var lim: Array = klim.get(k, LIMITS[k])
		out[k] = clampf(v if is_finite(v) else float(DEFAULTS[k]), float(lim[0]), float(lim[1]))
	var kkeys: Dictionary = krow.get("keys", {})
	for k: String in kkeys:
		var kl: Array = kkeys[k]
		var v2 := _num(r.get(k, kl[2]))
		out[k] = clampf(v2 if is_finite(v2) else float(kl[2]), float(kl[0]), float(kl[1]))
	for k: String in krow.get("flags", []):
		out[k] = bool(r.get(k, false))
	var sd := _num(r.get("seed", 1))
	out["seed"] = int(sd) if is_finite(sd) else 1
	if bool(krow.get("life", false)):
		var life := _clean_life(r.get("life", []), klim)
		if not life.is_empty():
			out["life"] = life
	if str(out["id"]).is_empty():
		out["id"] = "storm_%d" % absi(hash([out["kind"], track, out["seed"]]))
	return out


## A `life` list cleaned: finite, in time order, inside the kind's limits, at most MAX_LIFE; [] when it
## has fewer than two usable entries.
static func _clean_life(raw: Variant, klim: Dictionary) -> Array:
	var out: Array = []
	if not (raw is Array):
		return out
	var pl: Array = klim.get("peak_ms", LIMITS["peak_ms"])
	var rl: Array = klim.get("radius_m", LIMITS["radius_m"])
	for e in raw as Array:
		if not (e is Array) or (e as Array).size() < 3:
			continue
		var h := _num((e as Array)[0])
		var v := _num((e as Array)[1])
		var rd := _num((e as Array)[2])
		if not (is_finite(h) and is_finite(v) and is_finite(rd)):
			continue
		if not out.is_empty() and h <= float((out.back() as Array)[0]):
			continue
		out.append([h, clampf(v, float(pl[0]), float(pl[1])), clampf(rd, float(rl[0]), float(rl[1]))])
		if out.size() >= MAX_LIFE:
			break
	return out if out.size() >= 2 else []


## The record with the strength and size it has at `abs_h`: the record itself (the same object, so
## nothing changes by a bit) when it has no `life`, else a copy with peak_ms and radius_m read from it.
static func with_life(ev: Dictionary, abs_h: float) -> Dictionary:
	var life: Variant = ev.get("life")
	if not (life is Array) or (life as Array).size() < 2 or not is_finite(abs_h):
		return ev
	var l := life as Array
	var peak := 0.0
	var rad := 0.0
	if abs_h <= float((l[0] as Array)[0]):
		peak = float((l[0] as Array)[1])
		rad = float((l[0] as Array)[2])
	elif abs_h >= float((l.back() as Array)[0]):
		peak = float((l.back() as Array)[1])
		rad = float((l.back() as Array)[2])
	else:
		var i := 0
		while i < l.size() - 2 and abs_h > float((l[i + 1] as Array)[0]):
			i += 1
		var a: Array = l[i]
		var b: Array = l[i + 1]
		var f := (abs_h - float(a[0])) / (float(b[0]) - float(a[0]))
		peak = lerpf(float(a[1]), float(b[1]), f)
		rad = lerpf(float(a[2]), float(b[2]), f)
	var out := ev.duplicate()
	out["peak_ms"] = peak
	out["radius_m"] = rad
	return out


## The records that clean, with one of each id.
static func clean_list(raw: Variant) -> Array:
	var out: Array = []
	var seen := {}
	if raw is Array:
		for r in raw as Array:
			var e := clean(r)
			if e.is_empty() or seen.has(e["id"]):
				continue
			seen[e["id"]] = true
			out.append(e)
			if out.size() >= MAX_EVENTS:
				break
	return out


## A straight path over (x, z) at `pass_h`, coming from compass bearing
## `from_deg` at `speed_ms`, starting and ending `reach_m` away.
static func straight_track(pass_h: float, x: float, z: float, from_deg: float, speed_ms: float,
		reach_m: float) -> Array:
	var v := maxf(speed_ms, 0.1)
	var dir := WindMath.downwind_xz(from_deg)
	var dt := reach_m / v / 3600.0
	return [[pass_h - dt, x - float(dir.x) * reach_m, z - float(dir.y) * reach_m],
		[pass_h + dt, x + float(dir.x) * reach_m, z + float(dir.y) * reach_m]]


static func start_h(ev: Dictionary) -> float:
	return float(((ev["track"] as Array)[0] as Array)[0])


static func end_h(ev: Dictionary) -> float:
	return float(((ev["track"] as Array).back() as Array)[0])


## Where it is at an instant: {active, x, z, vel (m/s, east / south), strength 0..1}.
static func state_at(ev: Dictionary, abs_h: float) -> Dictionary:
	var tr: Array = ev.get("track", [])
	if tr.size() < 2 or not is_finite(abs_h) or abs_h < float(tr[0][0]) or abs_h > float(tr[-1][0]):
		return {"active": false, "x": 0.0, "z": 0.0, "vel": Vector2.ZERO, "strength": 0.0}
	var i := 0
	while i < tr.size() - 2 and abs_h > float(tr[i + 1][0]):
		i += 1
	var a: Array = tr[i]
	var b: Array = tr[i + 1]
	var dt := float(b[0]) - float(a[0])
	var f := clampf((abs_h - float(a[0])) / dt, 0.0, 1.0)
	var dx := float(b[1]) - float(a[1])
	var dz := float(b[2]) - float(a[2])
	var ramp := float(ev.get("ramp_h", 0.0))
	var k := 1.0
	if ramp > 0.0:
		k = smoothstep(0.0, 1.0, (abs_h - float(tr[0][0])) / ramp) \
			* smoothstep(0.0, 1.0, (float(tr[-1][0]) - abs_h) / ramp)
	return {"active": true, "x": float(a[1]) + dx * f, "z": float(a[2]) + dz * f,
		"vel": Vector2(dx, dz) / (dt * 3600.0), "strength": k}


## What nothing does to the weather.
static func calm() -> Dictionary:
	return {"w": 0.0, "wind": Vector2.ZERO, "gust_ms": 0.0, "rain_mmh": 0.0, "temp_d_c": 0.0,
		"pressure_d_hpa": 0.0, "cover": 0.0, "wcode": -1, "cape": NAN}


## What the storm does at a point: `w` 0..1 is how far its numbers replace the
## weather's there, and the rest are the numbers:
##   wind (m/s, blowing TOWARD, east / south) and gust_ms, rain_mmh, cover 0..1,
##   temp_d_c and pressure_d_hpa (changes), wcode (a WMO weather code, -1 = leaves
##   the weather's) and cape (J/kg, NAN = leaves it).
## A kind may add `cover_w` (0..1, default `w`): how far ITS cloud and sunlight
## replace the weather's. A storm's anvil darkens the sky tens of km before its wind
## arrives, and the overlay reads cloud and radiation through this weight only.
static func field_at(ev: Dictionary, x: float, z: float, abs_h: float) -> Dictionary:
	var st := state_at(ev, abs_h)
	if not bool(st["active"]) or not (is_finite(x) and is_finite(z)):
		return calm()
	return _shape(with_life(ev, abs_h), st, x - float(st["x"]), z - float(st["z"]), abs_h)


## The ONE place that says what a kind does (dx, dz metres from its centre).
static func _shape(ev: Dictionary, st: Dictionary, dx: float, dz: float, abs_h: float) -> Dictionary:
	var out := calm()
	match str(ev["kind"]):
		"windstorm":
			var r := sqrt(dx * dx + dz * dz) / float(ev["radius_m"])
			if r >= 1.0:
				return out
			var k := float(st["strength"])
			var core := 1.0 - smoothstep(0.4, 1.0, r)
			var vel: Vector2 = st["vel"]
			var dir := vel.normalized() if vel.length() > 0.01 else Vector2(1.0, 0.0)
			# The outer 30 % is where its weather takes over from the day's.
			out["w"] = (1.0 - smoothstep(0.7, 1.0, r)) * k
			out["wind"] = dir * (float(ev["peak_ms"]) * (0.3 + 0.7 * core))
			out["gust_ms"] = (out["wind"] as Vector2).length() * float(ev["gust_ratio"])
			out["rain_mmh"] = float(ev["rain_mmh"]) * core
			out["temp_d_c"] = -float(ev["temp_drop_c"])
			out["pressure_d_hpa"] = -float(ev["pressure_drop_hpa"]) * core
			out["cover"] = float(ev["cover"])
		"cloudburst":
			var rr := sqrt(dx * dx + dz * dz) / float(ev["radius_m"])
			if rr >= 1.0:
				return out
			var kb := float(st["strength"])
			var rcore := 1.0 - smoothstep(0.55, 1.0, rr)
			var vb: Vector2 = st["vel"]
			var db := vb.normalized() if vb.length() > 0.01 else Vector2(1.0, 0.0)
			out["w"] = (1.0 - smoothstep(0.75, 1.0, rr)) * kb
			out["wind"] = db * float(ev["peak_ms"]) * (0.4 + 0.6 * rcore)
			out["gust_ms"] = (out["wind"] as Vector2).length() * float(ev["gust_ratio"])
			out["rain_mmh"] = float(ev["rain_mmh"]) * rcore
			out["temp_d_c"] = -float(ev["temp_drop_c"]) * rcore
			out["pressure_d_hpa"] = -float(ev["pressure_drop_hpa"]) * rcore
			out["cover"] = float(ev["cover"])
			# Heavy rain is thunder weather (the sky draws towers; the weather code says so).
			if float(out["rain_mmh"]) >= 30.0:
				out["wcode"] = 95
				out["cape"] = 1500.0
			elif float(out["rain_mmh"]) >= 4.0:
				out["wcode"] = 65
		"squall_line":
			return _squall(ev, st, dx, dz)
		"tornado":
			return _tornado(ev, st, dx, dz, abs_h)
		"hurricane":
			return _hurricane(ev, st, dx, dz, abs_h)
	return out


## Where the clouds, wind and rain of a bowed line are, from the front (Johns &
## Hirt 1987 for the shape of a derecho, the NWS derecho page for the numbers it
## gives; every profile length below is an ESTIMATE of that general picture).
## b = metres BEHIND the gust front (negative = ahead of it).
const SQ_BOW := 0.25
const SQ_FRONT_RISE_M := 200.0     # the wind and w rise over 2 x this
const SQ_CORE_M := 10000.0         # the peak wind holds this far behind the front
## A derecho's damaging wind goes on: ~45 min at Cedar Rapids, 2020-08-10. At 25 m/s this is
## over 25 m/s for ~15 min and over 15 for ~half an hour.
const SQ_WIND_EFOLD_M := 35000.0
const SQ_FOLLOW_MS := 6.0
const SQ_TRAIL_MMH := 5.0
const SQ_END_M := 110000.0         # the trailing rain ends here


static func _squall(ev: Dictionary, st: Dictionary, dx: float, dz: float) -> Dictionary:
	var out := calm()
	var half := float(ev["radius_m"])
	var vel: Vector2 = st["vel"]
	var dir := vel.normalized() if vel.length() > 0.01 else Vector2(1.0, 0.0)
	var right := Vector2(-dir.y, dir.x)
	var p := Vector2(dx, dz)
	var s := p.dot(dir)
	var c := p.dot(right)
	var u := c / half
	var au := absf(u)
	# Cloud reaches a little past the ends; nothing else does.
	if au >= 1.4 or s > 60000.0 + half or s < -(SQ_END_M + 60000.0 + half):
		return out
	var b := -SQ_BOW * half * u * u - s
	if b < -60000.0 or b > SQ_END_M + 40000.0:
		return out
	var k := float(st["strength"])
	var sd := int(ev["seed"])
	var ph1 := TAU * _hash01(sd, 1)
	var ph2 := TAU * _hash01(sd, 2)
	var n := 0.6 * sin(7.0 * u + ph1) + 0.4 * sin(17.0 * u + ph2)
	var g := 1.0 + 0.15 * n          # 0.85..1: embedded downbursts, never over 1
	var taper := 1.0 - smoothstep(0.8, 1.0, au)
	# Anvil and the clearing behind it.
	var cover := lerpf(1.0, 0.25, smoothstep(105000.0, 125000.0, b))
	var cw := smoothstep(-50000.0, -15000.0, b) * (1.0 - smoothstep(125000.0, 150000.0, b)) \
		* (1.0 - smoothstep(1.0, 1.4, au)) * k
	out["cover"] = cover
	out["cover_w"] = cw
	var w := taper * smoothstep(-SQ_FRONT_RISE_M, SQ_FRONT_RISE_M, b) \
		* (1.0 - smoothstep(90000.0, SQ_END_M, b)) * k
	out["w"] = w
	# Wind: peak through the core, then a slow fall to the following wind.
	var peak := float(ev["peak_ms"]) * g
	var spd := peak
	if b > SQ_CORE_M:
		spd = SQ_FOLLOW_MS + (peak - SQ_FOLLOW_MS) * exp(-(b - SQ_CORE_M) / SQ_WIND_EFOLD_M)
	var th := deg_to_rad(25.0) * clampf(u, -1.0, 1.0)
	var wdir := dir * cos(th) + right * sin(th)
	out["wind"] = wdir * spd
	var ratio := float(ev["gust_ratio"])
	if b > 0.0:
		ratio = lerpf(1.3, ratio, exp(-b / 15000.0))
	out["gust_ms"] = spd * ratio
	# Cold pool: the fall comes in the first 2 km, half is gone after ~80 km.
	var cold := smoothstep(0.0, 2000.0, b)
	if b > 2000.0:
		cold *= pow(0.5, (b - 2000.0) / 80000.0)
	out["temp_d_c"] = -float(ev["temp_drop_c"]) * g * cold
	# Mesohigh: pressure_drop_hpa is negative for a rise (the record's sign).
	out["pressure_d_hpa"] = -float(ev["pressure_drop_hpa"]) * g * smoothstep(0.0, 3000.0, b) \
		* (1.0 - smoothstep(20000.0, 60000.0, b))
	var conv := smoothstep(500.0, 2000.0, b) * (1.0 - smoothstep(18000.0, 30000.0, b))
	var trail := SQ_TRAIL_MMH * smoothstep(1000.0, 20000.0, b) * (1.0 - smoothstep(90000.0, SQ_END_M, b))
	out["rain_mmh"] = maxf(float(ev["rain_mmh"]) * conv, trail) * g
	if b > -1000.0 and b < 25000.0:
		out["wcode"] = 95
	elif b >= 25000.0 and b < SQ_END_M:
		out["wcode"] = 61
	if b > -20000.0 and b < 5000.0:
		out["cape"] = 2500.0
	return out


## The line's thunderstorm towers (CloudDeck cells) for an instant, as CloudDeck
## wants them: x_m, z_m (east, south), vx_ms, vz_ms and what storm_cell gives.
## [] for a kind with none. They stand along the bowed front a few km behind the
## gust front, 18-25 km apart; each slot has two overlapping generations that
## rise and die by their own seed, so the line is always populated. `at` is where
## the sky is looked at from: the nearest CloudDeck.MAX_CELLS are returned.
static func cells_at(ev: Dictionary, abs_h: float, at: Vector2) -> Array:
	ev = with_life(ev, abs_h)
	var out: Array = []
	var kd := str(ev.get("kind", ""))
	if kd != "squall_line" and kd != "tornado" and kd != "hurricane":
		return out
	var st := state_at(ev, abs_h)
	if not bool(st["active"]):
		return out
	if kd == "tornado":
		return _supercell_cells(ev, st)
	if kd == "hurricane":
		return _hurricane_cells(ev, st, abs_h, at)
	var half := float(ev["radius_m"])
	var vel: Vector2 = st["vel"]
	var dir := vel.normalized() if vel.length() > 0.01 else Vector2(1.0, 0.0)
	var right := Vector2(-dir.y, dir.x)
	var cen := Vector2(float(st["x"]), float(st["z"]))
	var sd := int(ev["seed"])
	var space := 18000.0 + 7000.0 * _hash01(sd, 3)
	var period := CloudDeck.CB_LIFE_H + 0.4
	var trop := 11500.0
	var lcl := 1000.0
	var nmax := int(floor(0.92 * half / space))
	for j in range(-nmax, nmax + 1):
		for gen in 2:
			var t := abs_h - start_h(ev) + float(j) * 0.13 * period + float(gen) * 0.5 * period
			var pidx := int(floor(t / period))
			var age := t - float(pidx) * period
			var key := (((j + 512) * 2 + gen) * 1024 + (pidx & 1023)) * 16
			var cell := CloudDeck.storm_cell(CloudDeck.Genus.CB, age, sd, key, lcl, trop, 1.0)
			if cell.is_empty():
				continue
			var cc := float(j) * space + (_hash01(sd, key + 4) - 0.5) * 4000.0
			if absf(cc) > 0.92 * half:
				continue
			var back := 3000.0 + 3000.0 * _hash01(sd, key + 5)
			var sp := -SQ_BOW * half * (cc / half) * (cc / half) - back
			var pos := cen + dir * sp + right * cc
			cell["x_m"] = pos.x
			cell["z_m"] = pos.y
			cell["vx_ms"] = vel.x
			cell["vz_ms"] = vel.y
			cell["thunder"] = 1.0
			out.append(cell)
	if out.size() > CloudDeck.MAX_CELLS:
		out.sort_custom(func(a: Dictionary, b2: Dictionary) -> bool:
			return Vector2(float(a["x_m"]), float(a["z_m"])).distance_squared_to(at) \
				< Vector2(float(b2["x_m"]), float(b2["z_m"])).distance_squared_to(at))
		out.resize(CloudDeck.MAX_CELLS)
	return out


## 0..1 from a seed and a key, the same on every machine.
static func _hash01(sd: int, key: int) -> float:
	return float(hash([sd, key]) & 0xFFFFFF) / 16777215.0


static func _num(v: Variant) -> float:
	return float(v) if (v is float or v is int) else NAN


# ---- tornado (F-048 slice 6a) -------------------------------------------------
## Modified Rankine vortex: v = vmax r / Rm inside, vmax (Rm / r)^N outside (the textbook form;
## N 0.5 to 0.8 is what mobile radars measure, Wood & White 2011). Everything about the
## supercell round it is an ESTIMATE of the general picture, not of one storm.
const TOR_N := 0.7
const TOR_EF0_MS := 29.0           # 65 mph: where the path's edge is
const TOR_INFLOW_DEG := 20.0
const TOR_RAIN_AHEAD_M := 6000.0   # the forward-flank rain core: ahead of the vortex...
const TOR_RAIN_LEFT_M := 4000.0    # ...and to the left of its motion (right in the south)
const TOR_WANDER := 0.04           # the path wanders sideways by up to this share of its length
const TOR_AIR_RHO := 1.1


## Where the track is at an instant, by length along it: {s, total}.
static func _arc(ev: Dictionary, abs_h: float) -> Dictionary:
	var tr: Array = ev["track"]
	var s := 0.0
	var total := 0.0
	var found := false
	for i in tr.size() - 1:
		var a: Array = tr[i]
		var b: Array = tr[i + 1]
		var seg_len := Vector2(float(b[1]) - float(a[1]), float(b[2]) - float(a[2])).length()
		if not found and abs_h <= float(b[0]):
			s = total + seg_len * clampf((abs_h - float(a[0])) / (float(b[0]) - float(a[0])), 0.0, 1.0)
			found = true
		total += seg_len
	if not found:
		s = total
	return {"s": s, "total": total}


## The sideways wander of the tornado's path at fraction q (0..1) of its length and its slope.
## Zero at q = 0.5, so it goes where it was aimed.
static func _wander(ev: Dictionary, q: float) -> Vector2:
	var sd := int(ev["seed"])
	var ph1 := TAU * _hash01(sd, 11)
	var ph2 := TAU * _hash01(sd, 12)
	var path := float(ev.get("path_m", 15000.0))
	var amp := TOR_WANDER * path * 0.5
	var n := 0.6 * sin(TAU * 1.3 * q + ph1) + 0.4 * sin(TAU * 3.1 * q + ph2)
	var n0 := 0.6 * sin(TAU * 0.65 + ph1) + 0.4 * sin(TAU * 1.55 + ph2)
	var dn := 0.6 * TAU * 1.3 * cos(TAU * 1.3 * q + ph1) + 0.4 * TAU * 3.1 * cos(TAU * 3.1 * q + ph2)
	return Vector2(amp * (n - n0), amp * dn)


## v at distance r of a modified Rankine vortex.
static func vortex_vt(r: float, rm: float, vmax: float) -> float:
	if r <= rm:
		return vmax * r / maxf(rm, 1e-6)
	return vmax * pow(rm / r, TOR_N)


## The core radius that puts the wind at `radius_m` on EF0's 29 m/s (or 90 % of vmax when weaker).
static func vortex_rm(radius_m: float, vmax: float) -> float:
	var target := minf(TOR_EF0_MS, 0.9 * vmax)
	return radius_m * pow(target / maxf(vmax, 1e-6), 1.0 / TOR_N)


## Wind (toward, east / south) at offset p (metres) from a vortex that moves with `fwd`.
## Counter-clockwise seen from above (north up) in the north: east of it the wind blows north.
static func vortex_wind(p: Vector2, rm: float, vmax: float, fwd: Vector2, south: bool) -> Vector2:
	var r := p.length()
	if r < 1e-3:
		return fwd
	var t := Vector2(p.y, -p.x) / r
	if south:
		t = -t
	var vt := vortex_vt(r, rm, vmax)
	var a := deg_to_rad(TOR_INFLOW_DEG) * smoothstep(rm, 2.0 * rm, r)
	var inward := -p / r
	var v := (t * cos(a) + inward * sin(a)) * vt
	# The motion carries the air along only near the vortex; the right of its track is the strong side.
	var fade := 1.0 if r <= rm else exp(-(r - rm) / (4.0 * rm))
	return v + fwd * fade


## Pressure fall at r (hPa, positive) from the cyclostrophic balance of that vortex.
static func vortex_dp_hpa(r: float, rm: float, vmax: float) -> float:
	var f := 0.0
	if r <= rm:
		f = 0.5 * (1.0 - r * r / (rm * rm)) + 1.0 / (2.0 * TOR_N)
	else:
		f = pow(rm / r, 2.0 * TOR_N) / (2.0 * TOR_N)
	return TOR_AIR_RHO * vmax * vmax * f / 100.0


## The tornado at an instant: {on, x, z, vel (m/s), strength 0..1 (its life), rm_m, vmax, q (0..1, how
## far along the part of its path it is on the ground: its look forms, ropes out and lifts by it)}. Off
## outside the part of the track it is on the ground for (path_m, centred on the track's middle).
static func tornado_at(ev: Dictionary, abs_h: float) -> Dictionary:
	var off := {"on": false, "x": 0.0, "z": 0.0, "vel": Vector2.ZERO, "strength": 0.0, "rm_m": 0.0, "vmax": 0.0}
	var st := state_at(ev, abs_h)
	if not bool(st["active"]):
		return off
	var path := float(ev.get("path_m", 15000.0))
	var arc := _arc(ev, abs_h)
	var q := (float(arc["s"]) - (0.5 * float(arc["total"]) - 0.5 * path)) / path
	if q <= 0.0 or q >= 1.0:
		return off
	var life := smoothstep(0.0, 0.1, q) * smoothstep(0.0, 0.1, 1.0 - q) * float(st["strength"])
	if life <= 0.0:
		return off
	var vel: Vector2 = st["vel"]
	var spd := vel.length()
	var dir := vel / spd if spd > 0.01 else Vector2(1.0, 0.0)
	var right := Vector2(-dir.y, dir.x)
	var w := _wander(ev, q)
	var vmax := maxf(float(ev["peak_ms"]) - spd, 10.0)
	var rm := vortex_rm(float(ev["radius_m"]), vmax) * (0.4 + 0.6 * life)
	return {"on": true, "x": float(st["x"]) + right.x * w.x, "z": float(st["z"]) + right.y * w.x,
		"vel": vel + right * (w.y * spd / float(path)), "strength": life, "rm_m": rm,
		"vmax": vmax * life, "q": q}


## What matters about a storm at an instant, for the plan and the peak-wind map: the tornado for a
## kind that has one, else the storm's own centre. {on, x, z, vel, strength, rm_m, vmax}.
static func core_at(ev: Dictionary, abs_h: float) -> Dictionary:
	if has_core(str(ev.get("kind", ""))):
		return tornado_at(ev, abs_h)
	var st := state_at(ev, abs_h)
	return {"on": bool(st["active"]), "x": float(st["x"]), "z": float(st["z"]), "vel": st["vel"],
		"strength": float(st["strength"]), "rm_m": 0.0, "vmax": 0.0}


static func has_core(kind: String) -> bool:
	return bool((KINDS.get(kind, {}) as Dictionary).get("core", false))


static func _tornado(ev: Dictionary, st: Dictionary, dx: float, dz: float, abs_h: float) -> Dictionary:
	var out := calm()
	var vel: Vector2 = st["vel"]
	var dir := vel.normalized() if vel.length() > 0.01 else Vector2(1.0, 0.0)
	var right := Vector2(-dir.y, dir.x)
	var south := bool(ev.get("south", false))
	var k := float(st["strength"])
	var p := Vector2(dx, dz)
	var s := p.dot(dir)
	var c := p.dot(right)
	var d := p.length()
	# The supercell's cloud: ~25 km round, gone by ~45 km, further ahead than behind.
	var ds := s / 1.6 if s > 0.0 else s / 0.8
	out["cover"] = 1.0
	out["cover_w"] = (1.0 - smoothstep(25000.0, 45000.0, sqrt(ds * ds + c * c))) * k
	# Forward-flank rain, ahead and to the left of its motion (right in the south).
	var cr := TOR_RAIN_LEFT_M if south else -TOR_RAIN_LEFT_M
	var dr := Vector2(s - TOR_RAIN_AHEAD_M, c - cr).length()
	var rw := (1.0 - smoothstep(4000.0, 9000.0, dr)) * k
	out["rain_w"] = rw
	out["rain_mmh"] = float(ev["rain_mmh"]) * (1.0 - smoothstep(1500.0, 6000.0, dr))
	# Cold air in that rain and behind it.
	var aw := (1.0 - smoothstep(4000.0, 9000.0, absf(c - cr))) \
		* (1.0 - smoothstep(0.0, 5000.0, s - TOR_RAIN_AHEAD_M)) \
		* (1.0 - smoothstep(10000.0, 25000.0, TOR_RAIN_AHEAD_M - s)) * k
	out["air_w"] = aw
	out["temp_d_c"] = -float(ev["temp_drop_c"])
	var tor := tornado_at(ev, abs_h)
	var vtx := 0.0
	if bool(tor["on"]):
		var tp := p - Vector2(float(tor["x"]) - float(st["x"]), float(tor["z"]) - float(st["z"]))
		var rm := float(tor["rm_m"])
		var vmax := float(tor["vmax"])
		var r := tp.length()
		vtx = vortex_vt(r, rm, vmax)
		out["w"] = smoothstep(8.0, 18.0, vtx)
		out["vortex"] = vtx > 8.0
		var wnd := vortex_wind(tp, rm, vmax, tor["vel"], south)
		out["wind"] = wnd
		out["gust_ms"] = wnd.length() * float(ev["gust_ratio"])
		out["pressure_d_hpa"] = -minf(vortex_dp_hpa(r, rm, vmax), float(ev["pressure_drop_hpa"]))
	var storm_here := float(out["w"]) > 0.0 or rw > 0.05
	out["code_w"] = (1.0 - smoothstep(13000.0, 15000.0, d)) * k if storm_here else 0.0
	out["cape_w"] = (1.0 - smoothstep(23000.0, 25000.0, d)) * k if storm_here else 0.0
	out["wcode"] = 95
	out["cape"] = 3500.0
	return out


## One big thunderstorm tower, ~3 km ahead and to the left of the vortex, in the middle of its life.
static func _supercell_cells(ev: Dictionary, st: Dictionary) -> Array:
	var vel: Vector2 = st["vel"]
	var dir := vel.normalized() if vel.length() > 0.01 else Vector2(1.0, 0.0)
	var right := Vector2(-dir.y, dir.x)
	var side := 3000.0 if bool(ev.get("south", false)) else -3000.0
	var sd := int(ev["seed"])
	var cell := CloudDeck.storm_cell(CloudDeck.Genus.CB, 1.0, sd, 4096, 1000.0, 11500.0, 1.0)
	if cell.is_empty():
		return []
	var pos := Vector2(float(st["x"]), float(st["z"])) + dir * 3000.0 + right * side
	cell["x_m"] = pos.x
	cell["z_m"] = pos.y
	cell["vx_ms"] = vel.x
	cell["vz_ms"] = vel.y
	cell["thunder"] = 1.0
	return [cell]


# ---- hurricane (F-048 slice 7a) -----------------------------------------------
## Wind: Holland (1980), v(r) = Vrot sqrt((Rm/r)^B exp(1 - (Rm/r)^B)), B = rho e Vrot^2 / dp,
## clamped 1..2.5. The central fall follows the wind: Atkinson & Holliday (1977), V(kt) = 6.7 dp^0.644
## (dp in hPa). The motion adds a background wind of ~0.55 of the forward speed (Lin & Chavas 2012),
## so the strong side is the right of the track (left in the south). Inflow turns from 0 at the
## centre to ~10 deg at Rm and ~25 deg from 1.2 Rm out (Phadke et al. 2003). Everything else (the
## reaches, the eye, the rain bands, the cloud shield) is an ESTIMATE of the general picture.
const HUR_RHO_AIR := 1.15
const HUR_BG_FRAC := 0.55
const HUR_BG_TURN_DEG := 20.0
const HUR_EYE_FROM_MS := 33.0       # 74 mph: an eye from here...
const HUR_EYE_FULL_MS := 45.0       # ...fully formed here
const HUR_EYE_R := 0.75             # the eye's radius, in eyewall radii
const HUR_EYE_RIM := 0.1            # the eye's edge ring is this wide (Rm), where the sky closes
const HUR_EYE_COVER := 0.15
const HUR_BAND_RAIN := 0.4          # a rain band's heaviest, against the eyewall's


## Central pressure fall (hPa) for a sustained wind (m/s), capped at 120.
static func hur_dp_hpa(peak_ms: float) -> float:
	var kt := maxf(peak_ms, 0.0) * 1.943844
	return minf(pow(kt / 6.7, 1.0 / 0.644), 120.0)


## The reaches (m) of what a hurricane of eyewall radius rm does: wind, pressure, cloud, rain.
static func hur_reach(rm: float) -> Dictionary:
	return {"rw": minf(12.0 * rm, 600000.0), "rp": minf(16.0 * rm, 700000.0),
		"rc": clampf(300000.0 + 3.0 * (rm - 30000.0), 250000.0, 600000.0), "rr": minf(8.0 * rm, 350000.0)}


## {rm, vrot, b, dp, vel, spd, eye 0..1} of a hurricane at its state `st`.
static func hur_params(ev: Dictionary, st: Dictionary) -> Dictionary:
	var vel: Vector2 = st["vel"]
	var spd := vel.length()
	var peak := float(ev["peak_ms"])
	var vrot := maxf(peak - HUR_BG_FRAC * spd, 0.5 * peak)
	# A record that names no fall of its own (the plain default is 4) takes the wind's.
	var dp := float(ev.get("pressure_drop_hpa", 0.0))
	if dp < 10.0:
		dp = hur_dp_hpa(peak)
	dp = clampf(dp, 1.0, 120.0)
	var b := clampf(HUR_RHO_AIR * exp(1.0) * vrot * vrot / (dp * 100.0), 1.0, 2.5)
	return {"rm": float(ev["radius_m"]), "vrot": vrot, "b": b, "dp": dp, "vel": vel, "spd": spd,
		"eye": smoothstep(HUR_EYE_FROM_MS, HUR_EYE_FULL_MS, peak)}


## Holland's tangential wind at r.
static func hur_vt(r: float, rm: float, vrot: float, b: float) -> float:
	if r <= 1.0:
		return 0.0
	var x := pow(rm / r, b)
	return vrot * sqrt(x * exp(1.0 - x))


## Rain band strength 0..1 at p: two or three logarithmic spirals (pitch 12-20 deg) that trail the
## circulation and turn with it, out from 1.2 Rm.
static func hur_band(ev: Dictionary, p: Vector2, r: float, rm: float, abs_h: float) -> float:
	var sd := int(ev["seed"])
	var nb := 2 + int(_hash01(sd, 21) * 2.0)
	var pitch := deg_to_rad(12.0 + 8.0 * _hash01(sd, 22))
	var ang := atan2(-p.y, p.x)
	if bool(ev.get("south", false)):
		ang = -ang
	var spin := TAU * (abs_h - start_h(ev)) / 30.0 + TAU * _hash01(sd, 23)
	var psi := float(nb) * (ang + log(maxf(r, 0.4 * rm) / rm) / tan(pitch) - spin)
	var b := 0.5 + 0.5 * cos(psi)
	return b * b * b


static func _hurricane(ev: Dictionary, st: Dictionary, dx: float, dz: float, abs_h: float) -> Dictionary:
	var out := calm()
	var p := Vector2(dx, dz)
	var r := p.length()
	var rm := float(ev["radius_m"])
	var rc := hur_reach(rm)
	var far := maxf(maxf(float(rc["rw"]), float(rc["rp"])), maxf(float(rc["rc"]), float(rc["rr"])))
	if r > far:
		return out
	var hp := hur_params(ev, st)
	var k := float(st["strength"])
	var south := bool(ev.get("south", false))
	var vrot := float(hp["vrot"])
	var eye := float(hp["eye"])
	var vel: Vector2 = hp["vel"]
	# Wind.
	var damp := 1.0 - smoothstep(0.6 * float(rc["rw"]), float(rc["rw"]), r)
	var v := hur_vt(r, rm, vrot, float(hp["b"])) * damp
	var ang_deg := 10.0 * smoothstep(0.0, rm, r) + 15.0 * smoothstep(rm, 1.2 * rm, r)
	var a := deg_to_rad(ang_deg)
	var wnd := Vector2.ZERO
	if r > 1e-3:
		var t := Vector2(p.y, -p.x) / r
		if south:
			t = -t
		wnd = (t * cos(a) - p / r * sin(a)) * v
	var turn := deg_to_rad(HUR_BG_TURN_DEG) * (1.0 if south else -1.0)
	wnd += (vel * HUR_BG_FRAC).rotated(turn) * (v / maxf(vrot, 1e-6))
	out["wind"] = wnd
	var w := maxf(smoothstep(8.0, 16.0, v), 1.0 - smoothstep(rm, 1.3 * rm, r))
	out["w"] = w * k
	var wall_in := 1.0 - eye * (1.0 - smoothstep(HUR_EYE_R * rm, (HUR_EYE_R + HUR_EYE_RIM) * rm, r))
	# Rain: the eyewall ring, spiral bands, a little drizzle between; none in the eye.
	var sig := rm * (0.25 if r < rm else 0.5)
	var ring := exp(-pow((r - rm) / sig, 2.0))
	var wall := lerpf(lerpf(0.7, 1.0, smoothstep(0.0, rm, r)), ring, eye) if r < rm else ring
	var rr := float(rc["rr"])
	var bandv := hur_band(ev, p, r, rm, abs_h)
	var bands := HUR_BAND_RAIN * bandv * smoothstep(1.2 * rm, 2.0 * rm, r)
	var mix := maxf(maxf(wall, bands), 0.05)
	var rain := float(ev["rain_mmh"]) * mix * wall_in * (1.0 - smoothstep(0.5 * rr, 0.9 * rr, r))
	out["rain_mmh"] = rain
	out["rain_w"] = (1.0 - smoothstep(0.75 * rr, rr, r)) * k
	var ratio := float(ev["gust_ratio"]) + 0.15 * bandv * smoothstep(1.2 * rm, 2.0 * rm, r)
	out["gust_ms"] = wnd.length() * ratio
	out["temp_d_c"] = -float(ev["temp_drop_c"])
	out["air_w"] = smoothstep(0.3, 6.0, rain) * float(out["rain_w"])
	# Pressure: Holland's, further out than the wind.
	var rp := float(rc["rp"])
	var fall := float(hp["dp"]) * (1.0 - exp(-pow(rm / maxf(r, 1.0), float(hp["b"]))))
	out["pressure_d_hpa"] = -fall
	out["press_w"] = (1.0 - smoothstep(0.7 * rp, rp, r)) * k
	# Cloud: the shield, and the eye's opening in it.
	var rcl := float(rc["rc"])
	out["cover"] = lerpf(1.0, 0.6, smoothstep(0.5 * rcl, rcl, r)) \
		* lerpf(1.0, HUR_EYE_COVER, eye * (1.0 - smoothstep(HUR_EYE_R * rm, (HUR_EYE_R + HUR_EYE_RIM) * rm, r)))
	out["cover_w"] = (1.0 - smoothstep(0.6 * rcl, rcl, r)) * k
	# Weather code and CAPE (eyewall and bands only).
	var in_eye := eye > 0.5 and r < HUR_EYE_R * rm
	if in_eye:
		out["wcode"] = 1
	elif ring > 0.5 or rain >= 20.0:
		out["wcode"] = 82
	elif rain >= 2.0:
		out["wcode"] = 81
	else:
		out["wcode"] = 3
	out["code_w"] = (1.0 - smoothstep(0.8 * rr, rr, r)) * k
	out["cape"] = 1500.0
	out["cape_w"] = smoothstep(1.0, 12.0, rain) * (1.0 - smoothstep(0.8 * rr, rr, r)) * k
	return out


## The hurricane's towers: eight round the eyewall and four in the nearest bands, each with two
## overlapping lives. They turn with the wind at their radius, a pure function of the clock.
static func _hurricane_cells(ev: Dictionary, st: Dictionary, abs_h: float, at: Vector2) -> Array:
	var out: Array = []
	var hp := hur_params(ev, st)
	var rm := float(hp["rm"])
	var vel: Vector2 = st["vel"]
	var cen := Vector2(float(st["x"]), float(st["z"]))
	var sd := int(ev["seed"])
	var sgn := -1.0 if bool(ev.get("south", false)) else 1.0
	var secs := (abs_h - start_h(ev)) * 3600.0
	var period := CloudDeck.CB_LIFE_H + 0.4
	for slot in 12:
		var rad := 0.0
		var a0 := 0.0
		if slot < 8:
			rad = rm * (0.95 + 0.1 * _hash01(sd, 30 + slot))
			a0 = TAU * float(slot) / 8.0 + 0.4 * _hash01(sd, 40 + slot)
		else:
			rad = rm * (2.0 + 0.7 * float(slot - 8)) * (0.9 + 0.2 * _hash01(sd, 30 + slot))
			a0 = TAU * _hash01(sd, 50 + slot)
		var omega := hur_vt(rad, rm, float(hp["vrot"]), float(hp["b"])) / rad
		var ang := fposmod(a0 + sgn * omega * secs, TAU)
		var pos := cen + Vector2(cos(ang), -sin(ang)) * rad
		var cv := vel + Vector2(-sin(ang), -cos(ang)) * rad * omega * sgn
		for gen in 2:
			var t := abs_h - start_h(ev) + float(slot) * 0.37 * period + float(gen) * 0.5 * period
			var pidx := int(floor(t / period))
			var age := t - float(pidx) * period
			var key := ((slot * 2 + gen) * 1024 + (pidx & 1023)) * 16
			var cell := CloudDeck.storm_cell(CloudDeck.Genus.CB, age, sd, key, 1000.0, 11500.0, 1.0)
			if cell.is_empty():
				continue
			cell["x_m"] = pos.x
			cell["z_m"] = pos.y
			cell["vx_ms"] = cv.x
			cell["vz_ms"] = cv.y
			cell["thunder"] = 1.0
			out.append(cell)
	if out.size() > CloudDeck.MAX_CELLS:
		out.sort_custom(func(a: Dictionary, b2: Dictionary) -> bool:
			return Vector2(float(a["x_m"]), float(a["z_m"])).distance_squared_to(at) \
				< Vector2(float(b2["x_m"]), float(b2["z_m"])).distance_squared_to(at))
		out.resize(CloudDeck.MAX_CELLS)
	return out


static func is_slow(kind: String) -> bool:
	return bool((KINDS.get(kind, {}) as Dictionary).get("slow", false))


static func makes_sea(kind: String) -> bool:
	return bool((KINDS.get(kind, {}) as Dictionary).get("sea", false))
