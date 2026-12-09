class_name FloodEvent
extends RefCounted
## A flood record (F-048 slice 9): what the water does, FROZEN into the record when it is made, so the
## same flood floods the same way later. Where it goes is a function of this record and the land
## (FloodLand, FloodStage): a depth map, not hydrodynamics (no momentum, no overland routing in time).
##
## Record: {id, label, source, kind "river" | "rain" | "gauge", start_h, hours, seed,
##   river: rise_m, rise_h, hold_h, fall_h
##   rain:  rain [mm/h, one row an hour from start_h] (frozen from the world's weather or typed), soak 0..1
##   gauge: stage [[hours since start, metres above the normal level], ...] (frozen from a stream gauge)}
## `hours` is how long the model runs from start_h; the water has gone down by then.

const MAX := 8
const KINDS := ["river", "rain", "gauge"]
const MAX_ROWS := 240
const MAX_STAGE_ROWS := 400
const HOURS_MIN := 3.0
const HOURS_MAX := 240.0
const RISE_MAX_M := 12.0
const RAIN_MAX_MMH := 300.0
const COORD_MAX := 1.0e9


static func _f(v: Variant) -> float:
	if v is float or v is int:
		return float(v)
	return NAN


static func _safe_id(s: String) -> String:
	var out := ""
	for ch in s.to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "_":
			out += ch
	return out.left(32)


## The shape of a river's rise as a share of its peak, at `t` hours after the start of the flood:
## smooth rise, a hold, then a recession that is quick at first and slow after (exp(-3.5 x), moved so
## it is exactly 0 at the end). 0 before the start and after the end. ESTIMATE of a typical hydrograph.
static func river_shape(rise_h: float, hold_h: float, fall_h: float, t: float) -> float:
	if not is_finite(t) or t <= 0.0:
		return 0.0
	var rh := maxf(rise_h, 0.05)
	if t < rh:
		return smoothstep(0.0, 1.0, t / rh)
	if t <= rh + hold_h:
		return 1.0
	var x := (t - rh - hold_h) / maxf(fall_h, 0.1)
	if x >= 1.0:
		return 0.0
	var e := exp(-3.5)
	return (exp(-3.5 * x) - e) / (1.0 - e)


## A clean copy of `raw`, or {} when it cannot be a flood. NaN safe.
static func clean(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var d := raw as Dictionary
	var kind := str(d.get("kind", "river"))
	if not KINDS.has(kind):
		return {}
	var st := _f(d.get("start_h"))
	if not is_finite(st) or absf(st) > COORD_MAX:
		return {}
	var out := {"kind": kind, "start_h": st, "source": str(d.get("source", "directed")).left(16)}
	var sd := _f(d.get("seed"))
	out["seed"] = int(sd) if is_finite(sd) else 1
	var hours := _f(d.get("hours"))
	match kind:
		"river":
			var rise := _f(d.get("rise_m"))
			var rh := _f(d.get("rise_h"))
			var hh := _f(d.get("hold_h"))
			var fh := _f(d.get("fall_h"))
			out["rise_m"] = clampf(rise if is_finite(rise) else 2.0, 0.1, RISE_MAX_M)
			out["rise_h"] = clampf(rh if is_finite(rh) else 12.0, 0.25, 120.0)
			out["hold_h"] = clampf(hh if is_finite(hh) else 6.0, 0.0, 120.0)
			out["fall_h"] = clampf(fh if is_finite(fh) else 36.0, 1.0, 240.0)
			hours = float(out["rise_h"]) + float(out["hold_h"]) + float(out["fall_h"])
		"rain":
			var rows: Array = []
			var src: Variant = d.get("rain", [])
			if not (src is Array):
				return {}
			for r: Variant in (src as Array):
				if rows.size() >= MAX_ROWS:
					break
				var v := _f(r)
				if not is_finite(v):
					return {}
				rows.append(clampf(v, 0.0, RAIN_MAX_MMH))
			if rows.is_empty():
				return {}
			out["rain"] = rows
			var soak := _f(d.get("soak"))
			out["soak"] = clampf(soak if is_finite(soak) else 0.3, 0.0, 1.0)
			# The water runs on after the rain: a day, shorter after a shower.
			hours = float(rows.size()) + 24.0
		"gauge":
			var rows2: Array = []
			var src2: Variant = d.get("stage", [])
			if not (src2 is Array):
				return {}
			var last_t := -1.0e9
			for r: Variant in (src2 as Array):
				if rows2.size() >= MAX_STAGE_ROWS:
					break
				if not (r is Array) or (r as Array).size() < 2:
					return {}
				var t := _f((r as Array)[0])
				var v2 := _f((r as Array)[1])
				if not (is_finite(t) and is_finite(v2)):
					return {}
				if t <= last_t:
					continue
				last_t = t
				rows2.append([t, clampf(v2, 0.0, RISE_MAX_M)])
			if rows2.size() < 2:
				return {}
			out["stage"] = rows2
			hours = float((rows2.back() as Array)[0]) + 6.0
	if not is_finite(hours):
		hours = 48.0
	out["hours"] = clampf(hours, HOURS_MIN, HOURS_MAX)
	var id := _safe_id(str(d.get("id", "")))
	if id.is_empty():
		id = "flood_%x" % (hash([kind, st, int(out["seed"])]) & 0xffffff)
	out["id"] = id
	var label := str(d.get("label", "")).strip_edges().left(48)
	out["label"] = label if not label.is_empty() else "Flood"
	return out


static func clean_list(raw: Variant) -> Array:
	var out: Array = []
	if not (raw is Array):
		return out
	var seen := {}
	for e: Variant in (raw as Array):
		var c := clean(e)
		if c.is_empty() or seen.has(c["id"]):
			continue
		seen[c["id"]] = true
		out.append(c)
		if out.size() >= MAX:
			break
	return out


static func start_h(ev: Dictionary) -> float:
	return float(ev.get("start_h", 0.0))


static func end_h(ev: Dictionary) -> float:
	return float(ev.get("start_h", 0.0)) + float(ev.get("hours", 24.0))


## Hours since the start of the flood the river's shape is measured from: a river flood's rise
## begins at start_h. A gauge's rows already are hours since start.
static func river_share(ev: Dictionary, abs_h: float) -> float:
	return river_shape(float(ev.get("rise_h", 12.0)), float(ev.get("hold_h", 6.0)),
		float(ev.get("fall_h", 36.0)), abs_h - start_h(ev))


## A gauge's stage (m over the normal level) `t` hours after the start: linear between its rows,
## the first row's value before it (never below 0 at the start) and a slow fall to 0 after the last.
static func gauge_stage(ev: Dictionary, t: float) -> float:
	var rows: Array = ev.get("stage", [])
	if rows.size() < 2 or not is_finite(t) or t <= 0.0:
		return 0.0
	var first := rows[0] as Array
	if t <= float(first[0]):
		return float(first[1]) * clampf(t / maxf(float(first[0]), 0.25), 0.0, 1.0) if float(first[0]) > 0.0 else float(first[1])
	for i in rows.size() - 1:
		var a := rows[i] as Array
		var b := rows[i + 1] as Array
		if t <= float(b[0]):
			var f := (t - float(a[0])) / maxf(float(b[0]) - float(a[0]), 1.0e-6)
			return lerpf(float(a[1]), float(b[1]), f)
	var last := rows.back() as Array
	var x := (t - float(last[0])) / 6.0
	return 0.0 if x >= 1.0 else float(last[1]) * (1.0 - smoothstep(0.0, 1.0, x))


## Rain (mm/h) the record holds for the hour after `t` hours since the start (0 outside).
static func rain_at(ev: Dictionary, t: float) -> float:
	var rows: Array = ev.get("rain", [])
	if rows.is_empty() or not is_finite(t) or t < 0.0:
		return 0.0
	var k := int(floor(t))
	return float(rows[k]) if k < rows.size() else 0.0
