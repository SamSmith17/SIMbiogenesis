class_name SolarStormOverlay
extends RefCounted
## The world's solar storms laid over the real Kp series (F-048 slice 13). Static, like StormOverlay:
## SpaceWeatherService.kp_at asks it, ExtremeWeather fills it (only while extreme weather is on).
##
## A record's time is the SITE clock's absolute hours; Kp is asked for in Unix time. The director
## converts each record's start ONCE (`unix0`, SiteTime.site_abs_to_unix), and everything after is a
## difference in hours, so nothing here needs a clock.
##
## With no entries `idle()` is true and the Kp is the real one, bit for bit.

static var _entries: Array = []
## Moves whenever the list does (a cache built from the Kp keys on it).
static var rev := 0


## entries = [{ev (a SolarStormEvent record), unix0 (Unix time of its start_h)}].
static func set_entries(entries: Array) -> void:
	var clean: Array = []
	for e: Variant in entries:
		if e is Dictionary and (e as Dictionary).get("ev") is Dictionary and is_finite(float((e as Dictionary).get("unix0", NAN))):
			clean.append(e)
	if hash(clean) == hash(_entries) and clean.size() == _entries.size():
		return
	_entries = clean
	rev += 1


static func clear() -> void:
	set_entries([])


static func idle() -> bool:
	return _entries.is_empty()


static func count() -> int:
	return _entries.size()


## The strongest Kp any record gives at the Unix time `unix` (0 when none is in force).
static func kp_at(unix: float) -> float:
	var best := 0.0
	for e: Dictionary in _entries:
		var ev: Dictionary = e["ev"]
		var abs_h := SolarStormEvent.start_h(ev) + (unix - float(e["unix0"])) / 3600.0
		best = maxf(best, SolarStormEvent.kp_at(ev, abs_h))
	return best
