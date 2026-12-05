class_name CloudDeckSampler
extends RefCounted

## Builds the input of CloudDeck.resolve from the live services (F-042 Phase 1).
##
## Autoload-free: the WeatherService is PASSED IN (as a Node, called by name),
## never named, so this file compiles under --script. It reads accessors only;
## the resolver itself never touches a service.
##
## The sample is the WEATHER's, in the clock's local calendar. The sun comes
## from a SCRATCH CelestialClock set to the same instant (the pattern of
## MicroclimateResolver._scratch_clock): the live clock is never moved, so a
## deck for the next hour (to blend into) is the same call with another time.

static var _scratch: CelestialClock = null


static func _scratch_clock() -> CelestialClock:
	if _scratch == null:
		_scratch = CelestialClock.new()
	return _scratch


## The resolver's input for the calendar instant (month, day, local hour) of the
## clock's current year. `ws` is the WeatherService node. `extra` overrides or
## adds keys after the read: "cc" (the live sky cover, which carries Microclimate
## and the hazard's cloud change) and "low_delta" are the usual two. Every value
## the weather lacks is NAN.
static func sample(ws: Node, clock: CelestialClock, lat: float, month: int, day: int,
		hour: float, extra: Dictionary = {}) -> Dictionary:
	var s: Dictionary = {}
	var lon := clock.longitude if clock != null else -115.0
	var year := clock.year if clock != null else 2026
	# The scratch clock only carries the zone rules; its date is never set (the
	# calendar maths below are pure in the explicit instant).
	var sc := _scratch_clock()
	sc.latitude = lat
	sc.longitude = lon
	if clock != null:
		sc.auto_dst = clock.auto_dst
		sc.manual_dst = clock.manual_dst
	s["lat_deg"] = lat
	s["local_hour"] = hour
	s["doy"] = float(sc._calculate_day_of_year(month, day, year))
	var sp := SolarPosition.get_position(lat, lon, sc._julian_day_utc_for(year, month, day, hour))
	var elev := float(sp.get("elevation_deg", NAN))
	s["sun_sin_alt"] = sin(deg_to_rad(elev)) if is_finite(elev) else NAN
	if ws != null and bool(ws.call("has_data")):
		s["t_c"] = float(ws.call("temperature_c", month, day, hour))
		s["td_c"] = float(ws.call("dew_point_c", month, day, hour))
		s["precip_mmh"] = float(ws.call("rain_rate_mmh", month, day, hour))
		s["showers_mmh"] = float(ws.call("showers_mmh", month, day, hour))
		s["cc"] = float(ws.call("cloud_cover_frac", month, day, hour))
		s["cc_low"] = float(ws.call("low_cloud_frac", month, day, hour))
		s["cc_mid"] = float(ws.call("cloud_mid_frac", month, day, hour))
		s["cc_high"] = float(ws.call("cloud_high_frac", month, day, hour))
		s["cape"] = float(ws.call("cape_jkg", month, day, hour))
		s["li"] = float(ws.call("lifted_index", month, day, hour))
		s["fzl_m"] = float(ws.call("freezing_level_m", month, day, hour))
		s["wcode"] = float(ws.call("weather_code_at", month, day, hour))
		s["wind_low_ms"] = float(ws.call("wind_speed_ms_low", month, day, hour))
		s["wind_low_dir"] = float(ws.call("wind_direction_deg_low", month, day, hour, lat))
		s["wind_high_ms"] = float(ws.call("wind_speed_ms_high", month, day, hour))
		s["wind_high_dir"] = float(ws.call("wind_direction_deg_high", month, day, hour, lat))
	for k in extra.keys():
		s[k] = extra[k]
	return s


## The same, at an absolute hour (the clock's own axis): the calendar fields
## come from the clock WITHOUT moving it.
static func sample_abs(ws: Node, clock: CelestialClock, lat: float, abs_hour: float,
		extra: Dictionary = {}) -> Dictionary:
	var c := clock if clock != null else _scratch_clock()
	var dd: Dictionary = c.abs_hours_to_date(abs_hour)
	return sample(ws, clock, lat, int(dd.get("month", 6)), int(dd.get("day", 15)),
		float(dd.get("day_time", 12.0)), extra)
