class_name SolarStormEvent
extends RefCounted
## A geomagnetic ("solar") storm record (F-048 slice 13): a CME storm that raises the planetary Kp index
## over the whole Earth for a day or two, and may bring the grid down. Pure and static. Where the real Kp
## series (SpaceWeatherService) says nothing, the records of the world lay a Kp over it; the stronger wins.
##
## Record: {id, label, source "directed" | "replay" | "generated", start_h (absolute hours, 64 bit),
##   peak_kp (5..9.5; above 9 is "beyond the scale", Kp itself stops at 9), rise_h, hold_h, fall_h, seed,
##   blackout {on, from_h, to_h} (the grid failure, FROZEN in the record by `clean`), note (optional words:
##   what the numbers rest on)}.
##
## EVERY CONSTANT BELOW IS AN ESTIMATE unless it says where it comes from.

const MAX := 24
## How many a player may add by hand (the rest of the list is room for Storms to come).
const MAX_OWN := 8
const KINDS := ["directed", "replay", "generated"]
const COORD_MAX := 1.0e9
const PEAK_MIN := 5.0
const PEAK_MAX := 9.5
## NOAA's G scale (Space Weather Scales): G1 = Kp 5 (from 5-, 4.67) ... G4 = Kp 8 (7.67 to 9-), G5 = Kp 9
## (9o). Kp comes in thirds. (AuroraModel.g_scale counts 9- as G5; the grid rule here follows NOAA.)
const G_ONSET_KP := 4.67
const G5_KP := 8.9
const G4_KP := 7.66
## Severity: 0 up to Kp 4.5, a smoothstep to 1.0 at Kp 9. Kp 5 reads 0.03, 7 about 0.6, 8 about 0.87.
const SEV_FROM_KP := 4.5
const SEV_FULL_KP := 9.0
## Grid failure rule (an ESTIMATE, from what the record of 1989 and 2003 shows: the Quebec grid
## failed for 9 hours at a Kp of 9, Malmo lost power for an hour in 2003, and most G5 and G4 storms
## in a modern grid have not failed one). G5 always fails it here; G4 does with this chance.
const G4_BLACKOUT_CHANCE := 0.3
## The failure starts at the storm's peak plus a hashed 0..DELAY_H hours and lasts DUR_MIN..DUR_MAX hours.
const BLACKOUT_DELAY_H := 2.0
const BLACKOUT_DUR_MIN_H := 6.0
const BLACKOUT_DUR_MAX_H := 30.0
## The grid goes (and comes back) over this long, hours: a utility drops in seconds, but the ramp keeps
## a scrub from snapping.
const BLACKOUT_RAMP_H := 1.0 / 6.0
const STEP_S := 10800.0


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


## NOAA's G level of a Kp: 0 below G1, else 1..5 (Kp 5 = G1 ... 9 = G5).
static func g_level(kp: float) -> int:
	if not is_finite(kp) or kp < G_ONSET_KP:
		return 0
	if kp >= G5_KP:
		return 5
	return clampi(int(floorf(kp + 0.34)) - 4, 1, 4)


static func g_word(g: int) -> String:
	match g:
		1: return "minor"
		2: return "moderate"
		3: return "strong"
		4: return "severe"
		5: return "extreme"
	return ""


## The hazard's severity for a Kp: 0 below Kp 4.5 (and for NaN), 1.0 from Kp 9.
static func severity_of_kp(kp: float) -> float:
	if not is_finite(kp):
		return 0.0
	return smoothstep(SEV_FROM_KP, SEV_FULL_KP, kp)


## The Kp a G level starts at (G1 5, ... G5 9).
static func kp_of_g(g: int) -> float:
	return float(clampi(g, 1, 5)) + 4.0


static func _u(sd: int, salt: String) -> float:
	return float(NpcHash.mix("%d|%s" % [sd, salt]) % 16777216) / 16777216.0


static func start_h(ev: Dictionary) -> float:
	return float(ev.get("start_h", 0.0))


static func end_h(ev: Dictionary) -> float:
	return start_h(ev) + float(ev.get("rise_h", 0.0)) + float(ev.get("hold_h", 0.0)) + float(ev.get("fall_h", 0.0))


## The middle of the top of the storm.
static func peak_h(ev: Dictionary) -> float:
	return start_h(ev) + float(ev.get("rise_h", 0.0)) + float(ev.get("hold_h", 0.0)) * 0.5


## The Kp of the record at `abs_h`: 0 outside it (there is no storm), else the peak times a shape that
## rises smoothly, holds and then falls off quickly at first and slowly after (FloodEvent.river_shape).
static func kp_at(ev: Dictionary, abs_h: float) -> float:
	if ev.is_empty() or not is_finite(abs_h):
		return 0.0
	return float(ev.get("peak_kp", 0.0)) * FloodEvent.river_shape(float(ev.get("rise_h", 3.0)),
		float(ev.get("hold_h", 6.0)), float(ev.get("fall_h", 24.0)), abs_h - start_h(ev))


## The grid failure a storm of this peak brings: {on, from_h, to_h}. G5 always, G4 with a hashed chance
## from the seed, lower never. Stable: the same record always gives the same answer.
static func blackout_for(ev: Dictionary) -> Dictionary:
	var kp := float(ev.get("peak_kp", 0.0))
	var sd := int(ev.get("seed", 1))
	var g := g_level(kp)
	var on := g >= 5 or (g == 4 and _u(sd, "g4") < G4_BLACKOUT_CHANCE)
	if not on:
		return {"on": false, "from_h": 0.0, "to_h": 0.0}
	var from := peak_h(ev) + _u(sd, "delay") * BLACKOUT_DELAY_H
	var dur := lerpf(BLACKOUT_DUR_MIN_H, BLACKOUT_DUR_MAX_H, _u(sd, "dur"))
	return {"on": true, "from_h": from, "to_h": from + dur}


## How far the grid is down at `abs_h` (0..1) inside a window, with short ramps at both ends.
static func window_sev(from_h: float, to_h: float, abs_h: float) -> float:
	if not (is_finite(from_h) and is_finite(to_h) and is_finite(abs_h)) or to_h <= from_h:
		return 0.0
	if abs_h <= from_h or abs_h >= to_h:
		return 0.0
	var ramp := minf(BLACKOUT_RAMP_H, (to_h - from_h) * 0.5)
	# Offsets from the window's own ends: absolute hours are ~1.8e7 and smoothstep may be float32.
	return smoothstep(0.0, ramp, abs_h - from_h) * (1.0 - smoothstep(0.0, ramp, abs_h - (to_h - ramp)))


## The grid's failure from this record at `abs_h` (0..1).
static func blackout_sev(ev: Dictionary, abs_h: float) -> float:
	var b: Variant = ev.get("blackout")
	if not (b is Dictionary) or not bool((b as Dictionary).get("on", false)):
		return 0.0
	return window_sev(float((b as Dictionary).get("from_h", 0.0)), float((b as Dictionary).get("to_h", 0.0)), abs_h)


## The time the grid is down, from..to, or [] when it stays up.
static func blackout_window(ev: Dictionary) -> Array:
	var b: Variant = ev.get("blackout")
	if b is Dictionary and bool((b as Dictionary).get("on", false)):
		return [float((b as Dictionary)["from_h"]), float((b as Dictionary)["to_h"])]
	return []


## A clean copy of `raw`, or {} when it cannot be a solar storm. NaN safe. A record with no (valid)
## blackout gets the one the rule gives; one that carries its own keeps it (a famous storm's).
static func clean(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var d := raw as Dictionary
	var st := _f(d.get("start_h"))
	if not is_finite(st) or absf(st) > COORD_MAX:
		return {}
	var pk := _f(d.get("peak_kp"))
	if not is_finite(pk):
		return {}
	var out := {"start_h": st, "peak_kp": clampf(pk, PEAK_MIN, PEAK_MAX)}
	var src := str(d.get("source", "directed"))
	out["source"] = src if KINDS.has(src) else "directed"
	var sd := _f(d.get("seed"))
	out["seed"] = int(sd) if is_finite(sd) else 1
	var rh := _f(d.get("rise_h"))
	var hh := _f(d.get("hold_h"))
	var fh := _f(d.get("fall_h"))
	out["rise_h"] = clampf(rh if is_finite(rh) else 4.0, 0.5, 48.0)
	out["hold_h"] = clampf(hh if is_finite(hh) else 8.0, 0.0, 72.0)
	out["fall_h"] = clampf(fh if is_finite(fh) else 24.0, 1.0, 96.0)
	var id := _safe_id(str(d.get("id", "")))
	if id.is_empty():
		id = "solar_%x" % (hash([snappedf(st, 0.01), int(out["seed"])]) & 0xffffff)
	out["id"] = id
	var label := str(d.get("label", "")).strip_edges().left(48)
	out["label"] = label if not label.is_empty() else "Solar storm"
	var note := str(d.get("note", "")).strip_edges().left(160)
	if not note.is_empty():
		out["note"] = note
	var bo: Variant = d.get("blackout")
	var keep := false
	if bo is Dictionary:
		var bd := bo as Dictionary
		var on := bool(bd.get("on", false))
		if not on:
			out["blackout"] = {"on": false, "from_h": 0.0, "to_h": 0.0}
			keep = true
		else:
			var a := _f(bd.get("from_h"))
			var b := _f(bd.get("to_h"))
			if is_finite(a) and is_finite(b) and absf(a) <= COORD_MAX and absf(b) <= COORD_MAX and b > a:
				b = minf(b, a + 48.0)
				out["blackout"] = {"on": true, "from_h": a, "to_h": b}
				keep = true
	if not keep:
		out["blackout"] = blackout_for(out)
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
