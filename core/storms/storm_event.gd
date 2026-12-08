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
	for k: String in LIMITS:
		var v := _num(r.get(k, DEFAULTS[k]))
		var lim: Array = LIMITS[k]
		out[k] = clampf(v if is_finite(v) else float(DEFAULTS[k]), float(lim[0]), float(lim[1]))
	var sd := _num(r.get("seed", 1))
	out["seed"] = int(sd) if is_finite(sd) else 1
	if str(out["id"]).is_empty():
		out["id"] = "storm_%d" % absi(hash([out["kind"], track, out["seed"]]))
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
static func field_at(ev: Dictionary, x: float, z: float, abs_h: float) -> Dictionary:
	var st := state_at(ev, abs_h)
	if not bool(st["active"]) or not (is_finite(x) and is_finite(z)):
		return calm()
	return _shape(ev, st, x - float(st["x"]), z - float(st["z"]))


## The ONE place that says what a kind does (dx, dz metres from its centre).
static func _shape(ev: Dictionary, st: Dictionary, dx: float, dz: float) -> Dictionary:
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
	return out


static func _num(v: Variant) -> float:
	return float(v) if (v is float or v is int) else NAN
