class_name ClimateDaily
extends RefCounted

## A site's daily climate record since 1940: one value a day per variable,
## from Open-Meteo's archive (ERA5 reanalysis; a model's grid cell, smoother
## than a station, so local peaks read low). Pure: parsing, storage and date
## maths only. ClimateArchiveService downloads it a decade at a time and
## ClimateStats reads it.
##
## Day index = days since 1 January 1940. A missing value is NAN.
## Units: tmax / tmin °C, precip mm, snow cm of fresh snow, wind / gust m/s
## (requests ask for wind_speed_unit=ms), wdir degrees the wind comes FROM.

const EPOCH_YEAR := 1940
const CHUNK_YEARS := 10
## Our names -> Open-Meteo daily variable names.
const VARS := {
	"tmax": "temperature_2m_max",
	"tmin": "temperature_2m_min",
	"precip": "precipitation_sum",
	"snow": "snowfall_sum",
	"wind": "wind_speed_10m_max",
	"gust": "wind_gusts_10m_max",
	"wdir": "wind_direction_10m_dominant",
}
const KEYS: Array[String] = ["tmax", "tmin", "precip", "snow", "wind", "gust", "wdir"]

var data: Dictionary = {}
## Bumped whenever values change: cache anything derived on it.
var rev := 0
var utc_offset_s := 0


func _init() -> void:
	for k in KEYS:
		data[k] = PackedFloat32Array()


# ---------------------------------------------------------------------------
# Dates
# ---------------------------------------------------------------------------

## Days since 1970-01-01 for a civil date (proleptic Gregorian; Hinnant's
## days_from_civil).
static func days_from_civil(y: int, m: int, d: int) -> int:
	var yy := y - (1 if m <= 2 else 0)
	var era := (yy if yy >= 0 else yy - 399) / 400
	var yoe := yy - era * 400
	var doy := (153 * (m + (-3 if m > 2 else 9)) + 2) / 5 + d - 1
	var doe := yoe * 365 + yoe / 4 - yoe / 100 + doy
	return era * 146097 + doe - 719468


static func day_index(y: int, m: int, d: int) -> int:
	return days_from_civil(y, m, d) - days_from_civil(EPOCH_YEAR, 1, 1)


## [year, month, day] of a day index.
static func date_of(idx: int) -> Array:
	var z := idx + days_from_civil(EPOCH_YEAR, 1, 1) + 719468
	var era := (z if z >= 0 else z - 146096) / 146097
	var doe := z - era * 146097
	var yoe := (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
	var y := yoe + era * 400
	var doy := doe - (365 * yoe + yoe / 4 - yoe / 100)
	var mp := (5 * doy + 2) / 153
	var d := doy - (153 * mp + 2) / 5 + 1
	var m := mp + (3 if mp < 10 else -9)
	return [y + (1 if m <= 2 else 0), m, d]


static func is_leap(y: int) -> bool:
	return (y % 4 == 0 and y % 100 != 0) or y % 400 == 0


static func days_in_year(y: int) -> int:
	return 366 if is_leap(y) else 365


## "1987-07-03" -> [1987, 7, 3], or [] when it is not a date.
static func parse_date(s: String) -> Array:
	if s.length() < 10 or s[4] != "-" or s[7] != "-":
		return []
	var y := int(s.substr(0, 4))
	var m := int(s.substr(5, 2))
	var d := int(s.substr(8, 2))
	if y < 1 or m < 1 or m > 12 or d < 1 or d > 31:
		return []
	return [y, m, d]


static func date_str(y: int, m: int, d: int) -> String:
	return "%04d-%02d-%02d" % [y, m, d]


## The download plan: decades from 1940 up to `today` ([y, m, d]), newest
## first. [{y0, y1, start, end, open}]; `open` = the decade still running,
## whose file goes stale.
static func chunks(today: Array) -> Array:
	var out: Array = []
	if today.size() < 3:
		return out
	var ty := int(today[0])
	var y0 := EPOCH_YEAR
	while y0 <= ty:
		var y1 := y0 + CHUNK_YEARS - 1
		var is_open := y1 >= ty
		var end := date_str(int(today[0]), int(today[1]), int(today[2])) if is_open else date_str(y1, 12, 31)
		out.append({"y0": y0, "y1": mini(y1, ty), "start": date_str(y0, 1, 1), "end": end, "open": is_open})
		y0 += CHUNK_YEARS
	out.reverse()
	return out


# ---------------------------------------------------------------------------
# Data
# ---------------------------------------------------------------------------

func size() -> int:
	return (data["tmax"] as PackedFloat32Array).size()


func _grow(n: int) -> void:
	var old := size()
	if n <= old:
		return
	for k in KEYS:
		var a: PackedFloat32Array = data[k]
		a.resize(n)
		for i in range(old, n):
			a[i] = NAN
		data[k] = a


func values(key: String) -> PackedFloat32Array:
	return data.get(key, PackedFloat32Array())


func value(key: String, idx: int) -> float:
	var a: PackedFloat32Array = data.get(key, PackedFloat32Array())
	return a[idx] if idx >= 0 and idx < a.size() else NAN


func set_day(idx: int, vals: Dictionary) -> void:
	if idx < 0:
		return
	_grow(idx + 1)
	for k in vals:
		if data.has(k):
			var a: PackedFloat32Array = data[k]
			a[idx] = float(vals[k])
			data[k] = a
	rev += 1


## Every variable of one day: {tmax, tmin, ...} (NAN where missing) plus date.
func day(idx: int) -> Dictionary:
	var out := {"idx": idx, "date": date_of(idx)}
	for k in KEYS:
		out[k] = value(k, idx)
	return out


## First and last day index holding a temperature, or [-1, -1].
func span() -> Array:
	var a: PackedFloat32Array = data["tmax"]
	var first := -1
	var last := -1
	for i in a.size():
		if not is_nan(a[i]):
			first = i
			break
	for i in range(a.size() - 1, -1, -1):
		if not is_nan(a[i]):
			last = i
			break
	return [first, last]


## Day index range [i0, i1) of a calendar year, clipped to the data.
func year_range(y: int) -> Array:
	var i0 := maxi(day_index(y, 1, 1), 0)
	var i1 := mini(day_index(y + 1, 1, 1), size())
	return [i0, maxi(i1, i0)]


## Days of `year` that hold a temperature.
func year_days(y: int) -> int:
	var r := year_range(y)
	var a: PackedFloat32Array = data["tmax"]
	var n := 0
	for i in range(int(r[0]), int(r[1])):
		if not is_nan(a[i]):
			n += 1
	return n


## Lays one Open-Meteo daily response over the record. {ok, days, first, last,
## reason}. Never throws on a malformed body.
func merge_json(text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {"ok": false, "days": 0, "reason": "not json"}
	var root: Dictionary = parsed
	if bool(root.get("error", false)):
		return {"ok": false, "days": 0, "reason": str(root.get("reason", "error"))}
	var daily_v: Variant = root.get("daily", null)
	if not (daily_v is Dictionary):
		return {"ok": false, "days": 0, "reason": "no daily block"}
	var daily: Dictionary = daily_v
	var times_v: Variant = daily.get("time", null)
	if not (times_v is Array) or (times_v as Array).is_empty():
		return {"ok": false, "days": 0, "reason": "no days"}
	var times: Array = times_v
	var d0 := parse_date(str(times[0]))
	var d1 := parse_date(str(times[times.size() - 1]))
	if d0.is_empty() or d1.is_empty():
		return {"ok": false, "days": 0, "reason": "bad dates"}
	var i0 := day_index(int(d0[0]), int(d0[1]), int(d0[2]))
	var i_last := day_index(int(d1[0]), int(d1[1]), int(d1[2]))
	if i0 < 0 or i_last < i0 or i_last - i0 + 1 != times.size():
		return {"ok": false, "days": 0, "reason": "days out of order"}
	_grow(i_last + 1)
	var got := 0
	for k in KEYS:
		var src_v: Variant = daily.get(str(VARS[k]), null)
		if not (src_v is Array):
			continue
		var src: Array = src_v
		var a: PackedFloat32Array = data[k]
		var n := mini(src.size(), times.size())
		for j in n:
			var v: Variant = src[j]
			if v is float or v is int:
				var f := float(v)
				if is_finite(f):
					a[i0 + j] = f
					if k == "tmax":
						got += 1
		data[k] = a
	utc_offset_s = int(root.get("utc_offset_seconds", utc_offset_s))
	rev += 1
	return {"ok": got > 0, "days": got, "first": i0, "last": i_last, "reason": "" if got > 0 else "no values"}
