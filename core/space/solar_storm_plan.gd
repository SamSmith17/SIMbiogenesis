class_name SolarStormPlan
extends RefCounted
## What a player's choices make of a solar storm and what it does to the site (F-048 slice 13). Pure,
## like StormPlan and FloodPlan: the panel, the timeline band and "Watch" read the same numbers.

const WATCH_SECONDS := 60.0
const WATCH_LEAD_H := 0.5
const WATCH_TAIL_H := 1.0
## How the hours of a made storm are shared (ESTIMATE: the Kp climbs over a few hours after the sudden
## commencement, holds, and falls over a day: the main phase is short, the recovery long).
const RISE_SHARE := 0.15
const HOLD_SHARE := 0.25
const FALL_SHARE := 0.60
const HOURS_MIN := 6.0
const HOURS_MAX := 120.0


static func defaults() -> Dictionary:
	return {"g": 4, "in_h": 2.0, "hours": 36.0, "now_h": 0.0, "source": "directed", "label": ""}


## The record the choices describe. {g 1..5 (or peak_kp), in_h, hours, now_h, source, label, seed}.
## {} when it cannot be a storm.
static func make(c: Dictionary) -> Dictionary:
	var d := defaults()
	d.merge(c, true)
	var peak := float(d["peak_kp"]) if d.has("peak_kp") else SolarStormEvent.kp_of_g(int(d["g"]))
	var start := float(d["now_h"]) + float(d["in_h"])
	var hours := clampf(float(d["hours"]), HOURS_MIN, HOURS_MAX)
	var rec := {"start_h": start, "peak_kp": peak, "source": str(d["source"]),
		"rise_h": hours * RISE_SHARE, "hold_h": hours * HOLD_SHARE, "fall_h": hours * FALL_SHARE,
		"seed": int(d["seed"]) if d.has("seed") else int(hash([snappedf(start, 0.01), snappedf(peak, 0.1)]) & 0x7fffffff)}
	var label := str(d["label"])
	if label.is_empty():
		label = I18n.f("Solar storm G{g}, {t}", {"g": maxi(SolarStormEvent.g_level(peak), 1), "t": StormPlan.clock_text(start)})
	rec["label"] = label
	return SolarStormEvent.clean(rec)


## Kp in words: "Kp 7" / "Kp 6.7" / "beyond the scale".
static func kp_text(kp: float) -> String:
	if kp > 9.05:
		return I18n.t("beyond the Kp scale")
	var r := snappedf(kp, 0.1)
	return I18n.f("Kp {k}", {"k": ("%d" % int(r)) if absf(r - roundf(r)) < 0.05 else ("%.1f" % r)})


## "G4 (severe)" for a Kp; "" below G1.
static func g_text(kp: float) -> String:
	var g := SolarStormEvent.g_level(kp)
	if g <= 0:
		return ""
	return "G%d (%s)" % [g, I18n.t(SolarStormEvent.g_word(g))]


## Where the Kp the clock stands on comes from, in words.
static func source_word(src: String) -> String:
	match src:
		"observed": return I18n.t("measured")
		"archive": return I18n.t("measured, from the archive")
		"forecast": return I18n.t("forecast")
		"event": return I18n.t("your storm")
	return I18n.t("assumed quiet")


## The span the Kp is at or over G1 (the aurora shows far south): {first_h, last_h}.
static func felt_span(ev: Dictionary) -> Dictionary:
	var a := SolarStormEvent.start_h(ev)
	var b := SolarStormEvent.end_h(ev)
	var first := a
	var last := b
	var n := int(ceilf((b - a) / 0.25))
	var found := false
	for i in n + 1:
		var t := a + float(i) * 0.25
		if SolarStormEvent.kp_at(ev, t) >= SolarStormEvent.G_ONSET_KP:
			if not found:
				first = t
				found = true
			last = t
	return {"first_h": first, "last_h": last}


## The timeline band: {hits, first_h, peak_h, last_h}. From G1 to back under it, or to the grid coming
## back if that is later.
## A record's band, by the record's hash: the timeline asks for every storm twice a second.
static var _bands: Dictionary = {}


static func band(ev: Dictionary) -> Dictionary:
	var key := hash(ev)
	if _bands.has(key):
		return _bands[key]
	if _bands.size() > 256:
		_bands.clear()
	var out := _band(ev)
	_bands[key] = out
	return out


static func _band(ev: Dictionary) -> Dictionary:
	var s := felt_span(ev)
	var last := float(s["last_h"])
	var w := SolarStormEvent.blackout_window(ev)
	if not w.is_empty():
		last = maxf(last, float(w[1]))
	return {"hits": true, "first_h": float(s["first_h"]), "peak_h": SolarStormEvent.peak_h(ev), "last_h": last}


## {start_h, end_h, time_scale}: from half an hour before the storm to an hour after it, about a minute
## on the screen.
static func watch(ev: Dictionary) -> Dictionary:
	if ev.is_empty():
		return {}
	var b := band(ev)
	var a := SolarStormEvent.start_h(ev) - WATCH_LEAD_H
	var e := float(b["last_h"]) + WATCH_TAIL_H
	var scale := clampf((e - a) / WATCH_SECONDS, StormPlan.WATCH_MIN_SCALE, StormPlan.WATCH_MAX_SCALE)
	return {"start_h": a, "end_h": e, "time_scale": scale}


## One plain sentence or two about a record.
static func words(ev: Dictionary) -> String:
	if ev.is_empty():
		return ""
	var pk := float(ev["peak_kp"])
	var s := felt_span(ev)
	var t := I18n.f("It reaches {k}, {g}, about {p}. The aurora shows far from the poles from {a} until {b}.", {
		"k": kp_text(pk), "g": g_text(pk), "p": StormPlan.clock_text(SolarStormEvent.peak_h(ev)),
		"a": StormPlan.clock_text(float(s["first_h"])), "b": StormPlan.clock_text(float(s["last_h"]))})
	var w := SolarStormEvent.blackout_window(ev)
	if w.is_empty():
		return t + " " + I18n.t("The grid holds.")
	return t + " " + I18n.f("The grid fails about {a} for {n}.", {"a": StormPlan.clock_text(float(w[0])),
		"n": UiText.count(snappedf(float(w[1]) - float(w[0]), 0.5), "hour")})
