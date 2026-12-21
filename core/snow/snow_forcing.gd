class_name SnowForcing
extends RefCounted

## Reads one water year of weather for the snow bands (F-051 Phase 2), a slice of a frame at a time: each
## day's mean temperature (3, 9, 15 and 21 h) and its precipitation. MAIN THREAD ONLY (the weather
## service is not made for workers). The weather is any object with WeatherService's two accessors, and
## every call carries the year of the day it asks for: a water year crosses New Year, and a year left
## out would be read as the clock's.
## Phase 5: each day's wind too, as the mean of SnowBands.transport over the same four hours (what the
## wind carried, not its mean speed: one windy afternoon counts). A weather object without the two wind
## accessors gives none.

const HOURS := [3.0, 9.0, 15.0, 21.0]

var water_year := 0
var latitude := 0.0
## What the reading was asked for (place, dataset, year …): a caller compares it with what it wants now.
var key := ""
var t := PackedFloat32Array()
var p := PackedFloat32Array()
## The day's mean transport, x east and z south (m/s over the threshold).
var wx := PackedFloat32Array()
var wz := PackedFloat32Array()

var _weather: Object
var _next := 0
var _days := 0


func _init(weather: Object = null) -> void:
	_weather = weather


func set_weather(weather: Object) -> void:
	_weather = weather


## Start reading a water year. The same key again changes nothing.
func want(year: int, lat: float, new_key: String) -> void:
	if new_key == key and _days > 0:
		return
	water_year = year
	latitude = lat
	key = new_key
	_days = SnowBands.water_year_days(year)
	_next = 0
	t = PackedFloat32Array()
	p = PackedFloat32Array()
	t.resize(_days)
	p.resize(_days)
	wx = PackedFloat32Array()
	wz = PackedFloat32Array()
	wx.resize(_days)
	wz.resize(_days)


func cancel() -> void:
	key = ""
	_days = 0
	_next = 0


func active() -> bool:
	return _days > 0 and _next < _days


func done() -> bool:
	return _days > 0 and _next >= _days


func progress() -> float:
	return float(_next) / float(maxi(_days, 1))


## Read days until `budget_ms` is spent. True when the year is whole.
func tick(budget_ms: float) -> bool:
	if not active():
		return done()
	if _weather == null or not is_instance_valid(_weather):
		return false
	var until := Time.get_ticks_usec() + int(budget_ms * 1000.0)
	while _next < _days:
		_read_day(_next)
		_next += 1
		if Time.get_ticks_usec() >= until:
			break
	return done()


## The rest of the year at once (a video frame must not show last year's hills).
func finish() -> bool:
	return tick(1.0e6)


func _read_day(i: int) -> void:
	var d := SnowBands.date_of(water_year, i, latitude)
	var sum := 0.0
	var got := 0
	for h: float in HOURS:
		var v := float(_weather.call("temperature_c", d.y, d.z, h, d.x))
		if is_finite(v):
			sum += v
			got += 1
	t[i] = sum / float(got) if got > 0 else NAN
	if _weather.has_method("wind_speed_ms") and _weather.has_method("wind_direction_deg"):
		var carried := Vector2.ZERO
		for h: float in HOURS:
			carried += SnowBands.transport(float(_weather.call("wind_speed_ms", d.y, d.z, h, d.x)),
					float(_weather.call("wind_direction_deg", d.y, d.z, h, d.x)))
		wx[i] = carried.x / float(HOURS.size())
		wz[i] = carried.y / float(HOURS.size())
	# The 24 hours up to the start of the NEXT day are this day.
	var e := SnowBands.date_of(water_year, i + 1, latitude)
	p[i] = float(_weather.call("rain_24h_mm", e.y, e.z, 0.0, e.x))
