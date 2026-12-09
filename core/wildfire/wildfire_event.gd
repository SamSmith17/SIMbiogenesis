class_name WildfireEvent
extends RefCounted
## A wildfire record (F-048 slice 8a): where and when it starts and the weather it burns in,
## FROZEN into the record when it is made, so the same fire burns the same way later.
## Everything about the fire is a function of this record and the land (WildfireSpread).
##
## Record: {id, label, source, ignite_h, x, z, line_m, hours, dryness, seed,
##          wx: [[wind_ms, from_deg, temp_c, rh_pct, rain_mm], ...]} one row an hour from ignition.
## x east, z south. A wind bearing is where it comes FROM.

const MAX := 8
const MAX_ROWS := 96
const HOURS_MIN := 6.0
const HOURS_MAX := 72.0
const DRYNESS_MIN := 0.5
const DRYNESS_MAX := 2.0
const LINE_MAX_M := 2000.0
const COORD_MAX := 1.0e7


static func _f(v: Variant) -> float:
	if v is float or v is int:
		return float(v)
	return NAN


## A clean copy of `raw`, or {} when it cannot be a fire. NaN safe.
static func clean(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var d := raw as Dictionary
	var ign := _f(d.get("ignite_h"))
	var x := _f(d.get("x"))
	var z := _f(d.get("z"))
	if not (is_finite(ign) and is_finite(x) and is_finite(z)):
		return {}
	if absf(x) > COORD_MAX or absf(z) > COORD_MAX or absf(ign) > 1.0e9:
		return {}
	var src: Variant = d.get("wx", [])
	if not (src is Array) or (src as Array).is_empty():
		return {}
	var rows: Array = []
	for r: Variant in (src as Array):
		if rows.size() >= MAX_ROWS:
			break
		if not (r is Array) or (r as Array).size() < 5:
			return {}
		var a := r as Array
		var w := _f(a[0])
		var fr := _f(a[1])
		var t := _f(a[2])
		var rh := _f(a[3])
		var rain := _f(a[4])
		if not (is_finite(w) and is_finite(fr) and is_finite(t) and is_finite(rh) and is_finite(rain)):
			return {}
		rows.append([clampf(w, 0.0, 60.0), fposmod(fr, 360.0), clampf(t, -40.0, 60.0),
			clampf(rh, 0.0, 100.0), clampf(rain, 0.0, 200.0)])
	var hours := _f(d.get("hours"))
	if not is_finite(hours):
		hours = 24.0
	var dry := _f(d.get("dryness"))
	if not is_finite(dry):
		dry = 1.0
	var sd := _f(d.get("seed"))
	var seed_i := int(sd) if is_finite(sd) else 1
	var line := _f(d.get("line_m"))
	if not is_finite(line):
		line = 0.0
	var id := _safe_id(str(d.get("id", "")))
	if id.is_empty():
		id = "fire_%x" % (hash([ign, x, z, seed_i]) & 0xffffff)
	var label := str(d.get("label", "")).strip_edges().left(48)
	if label.is_empty():
		label = "Wildfire"
	return {
		"id": id, "label": label, "source": str(d.get("source", "directed")).left(16),
		"ignite_h": ign, "x": x, "z": z, "line_m": clampf(line, 0.0, LINE_MAX_M),
		"hours": clampf(hours, HOURS_MIN, HOURS_MAX), "dryness": clampf(dry, DRYNESS_MIN, DRYNESS_MAX),
		"seed": seed_i, "wx": rows,
	}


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


static func _safe_id(s: String) -> String:
	var out := ""
	for ch in s.to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "_":
			out += ch
	return out.left(32)


static func start_h(ev: Dictionary) -> float:
	return float(ev.get("ignite_h", 0.0))


static func end_h(ev: Dictionary) -> float:
	return float(ev.get("ignite_h", 0.0)) + float(ev.get("hours", 24.0))


## The weather row [wind_ms, from_deg, temp_c, rh_pct, rain_mm] for `hour_idx` hours after
## ignition (the last row holds past the end).
static func wx_row(ev: Dictionary, hour_idx: int) -> Array:
	var rows: Array = ev.get("wx", [])
	if rows.is_empty():
		return [0.0, 0.0, 20.0, 50.0, 0.0]
	return rows[clampi(hour_idx, 0, rows.size() - 1)]
