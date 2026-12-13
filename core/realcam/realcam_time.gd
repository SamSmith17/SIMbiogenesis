class_name RealCamTime
extends RefCounted

## When a real camera's pictures were taken (F-052, plan §1.6). Pure, static.
## Everything is float64 (never a Vector2). `clock` is any CelestialClock (the
## main one, or a bare one with its longitude set) exactly as SiteTime takes it;
## the zone and DST rules are SiteTime's, not repeated here.
##
## frame_unix(rec, n) = start_utc_unix + interval_s * n + clock_offset_s.
## With start_is_local (cameras that write LOCAL time into QuickTime
## creation_time as if it were UTC) the start first has the site's zone offset
## at that local instant taken off.
## photo_unix: EXIF DateTimeOriginal is wall-clock with no zone, so use
## OffsetTimeOriginal if present, else the record's photo_utc_offset_h, else
## the site's zone at that date; then add SubSecTimeOriginal and clock_offset_s.


## "2026-03-22T20:29:37Z", "...+02:00", "...-0700", "2026-03-22 20:29:37" (no
## zone = UTC), optional fraction. NAN when it cannot be parsed.
static func parse_iso_utc(s: String) -> float:
	var t := s.strip_edges()
	if t.length() < 19:
		return NAN
	var sep := t.substr(10, 1)
	if sep != "T" and sep != " " and sep != "t":
		return NAN
	if t.substr(4, 1) != "-" or t.substr(7, 1) != "-" or t.substr(13, 1) != ":" or t.substr(16, 1) != ":":
		return NAN
	var date_parts := [t.substr(0, 4), t.substr(5, 2), t.substr(8, 2), t.substr(11, 2), t.substr(14, 2), t.substr(17, 2)]
	for p in date_parts:
		if not (p as String).is_valid_int():
			return NAN
	var y := int(date_parts[0])
	var mo := int(date_parts[1])
	var d := int(date_parts[2])
	var hh := int(date_parts[3])
	var mi := int(date_parts[4])
	var ss := int(date_parts[5])
	if y < 1970 or y > 2200 or mo < 1 or mo > 12 or d < 1 or d > _days_in_month(y, mo):
		return NAN
	if hh > 23 or mi > 59 or ss > 60:
		return NAN
	var rest := t.substr(19)
	var frac := 0.0
	if rest.begins_with("."):
		var n := 1
		while n < rest.length() and rest.unicode_at(n) >= 48 and rest.unicode_at(n) <= 57:
			n += 1
		if n == 1:
			return NAN
		frac = float("0" + rest.substr(0, n))
		rest = rest.substr(n)
	var off_h := 0.0
	if not rest.is_empty() and rest != "Z" and rest != "z":
		off_h = parse_offset_h(rest)
		if is_nan(off_h):
			return NAN
	var wall := float(Time.get_unix_time_from_datetime_dict({
		"year": y, "month": mo, "day": d, "hour": hh, "minute": mi, "second": ss}))
	return wall + frac - off_h * 3600.0


## "+02:00", "-07:00", "-0700", "+02", "Z" -> hours (NAN when unreadable).
static func parse_offset_h(s: String) -> float:
	var t := s.strip_edges()
	if t == "Z" or t == "z":
		return 0.0
	if t.length() < 3:
		return NAN
	var sign := 1.0
	if t[0] == "-":
		sign = -1.0
	elif t[0] != "+":
		return NAN
	var body := t.substr(1).replace(":", "")
	if not body.is_valid_int() or (body.length() != 2 and body.length() != 4):
		return NAN
	var hh := int(body.substr(0, 2))
	var mm := int(body.substr(2, 2)) if body.length() == 4 else 0
	if hh > 14 or mm > 59:
		return NAN
	return sign * (float(hh) + float(mm) / 60.0)


static func _days_in_month(y: int, m: int) -> int:
	if m == 2:
		return 29 if (y % 4 == 0 and (y % 100 != 0 or y % 400 == 0)) else 28
	return 30 if m in [4, 6, 9, 11] else 31


## Real UTC Unix time of the record's capture start.
static func start_unix(rec: Dictionary, clock: Object = null) -> float:
	var tm: Dictionary = rec.get("time", {})
	var start := float(tm.get("start_utc_unix", 0.0))
	if bool(tm.get("start_is_local", false)):
		if clock == null:
			return NAN
		# The stored value holds LOCAL wall-clock fields written as if UTC:
		# unix_to_abs_hours reads the fields without any zone, which is exactly
		# the local absolute hour; the offset is the site's zone at that instant.
		var wall_abs := float(clock.call("unix_to_abs_hours", int(floorf(start))))
		start -= SiteTime.offset_at_local(clock, wall_abs) * 3600.0
	return start


## Unix time of frame `n`.
static func frame_unix(rec: Dictionary, n: int, clock: Object = null) -> float:
	var tm: Dictionary = rec.get("time", {})
	return start_unix(rec, clock) + float(tm.get("interval_s", 15.0)) * float(n) \
		+ float(tm.get("clock_offset_s", 0.0))


## The frame nearest a Unix time, clamped into [0, frame_count - 1].
static func frame_of_unix(rec: Dictionary, t_unix: float, clock: Object = null) -> int:
	var tm: Dictionary = rec.get("time", {})
	var interval := maxf(float(tm.get("interval_s", 15.0)), 1.0e-9)
	var n := int(round((t_unix - start_unix(rec, clock) - float(tm.get("clock_offset_s", 0.0))) / interval))
	var count := int(tm.get("frame_count", 1))
	return clampi(n, 0, maxi(count - 1, 0))


## Unix time of a photo from JpegExif.read's dict. NAN without a usable date or
## (no offset anywhere and no clock) zone.
static func photo_unix(exif: Dictionary, rec: Dictionary, clock: Object = null) -> float:
	var dt := str(exif.get("datetime_original", ""))
	var wall := _parse_exif_datetime(dt)
	if is_nan(wall):
		return NAN
	var tm: Dictionary = rec.get("time", {})
	var off_h := parse_offset_h(str(exif.get("offset_time_original", "")))
	if is_nan(off_h):
		var po = tm.get("photo_utc_offset_h", null)
		if po != null:
			off_h = float(po)
	if is_nan(off_h):
		if clock == null:
			return NAN
		var wall_abs := float(clock.call("unix_to_abs_hours", int(floorf(wall))))
		off_h = SiteTime.offset_at_local(clock, wall_abs)
	var sub := 0.0
	var ss := str(exif.get("subsec", "")).strip_edges()
	if not ss.is_empty() and ss.is_valid_int():
		sub = float("0." + ss)
	return wall - off_h * 3600.0 + sub + float(tm.get("clock_offset_s", 0.0))


## "2026:03:22 13:29:37" -> the wall-clock fields as a Unix number (NAN when not that shape).
static func _parse_exif_datetime(s: String) -> float:
	var t := s.strip_edges()
	if t.length() < 19 or t.substr(4, 1) != ":" or t.substr(7, 1) != ":" or t.substr(13, 1) != ":" or t.substr(16, 1) != ":":
		return NAN
	return parse_iso_utc("%s-%s-%sT%s:%s:%sZ" % [t.substr(0, 4), t.substr(5, 2), t.substr(8, 2),
		t.substr(11, 2), t.substr(14, 2), t.substr(17, 2)])


## Now (for a live feed) with the record's clock correction.
static func live_unix(rec: Dictionary = {}) -> float:
	var tm: Dictionary = rec.get("time", {})
	return Time.get_unix_time_from_system() + float(tm.get("clock_offset_s", 0.0))


## Absolute hours on the site's clock of a Unix time: the ONE conversion.
static func site_abs(clock: Object, t_unix: float) -> float:
	return SiteTime.unix_to_site_abs(clock, t_unix)
