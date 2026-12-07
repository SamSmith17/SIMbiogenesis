class_name SiteClimate
extends RefCounted

## The air temperature to expect with NO weather data: an average from the
## latitude, the date and the hour (a cosine year and a cosine day, estimates
## fitted by eye to inland places). Only ever a stand-in, and whoever shows it
## must say so. Pure.

## Half the day's swing, °C.
const DAY_AMP := 5.5
const _BEFORE := [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]


## `doy0`: day of the year from 0; `hour`: local clock time.
static func temp_c(lat: float, doy0: int, hour: float) -> float:
	var a := absf(lat)
	var over := maxf(a - 10.0, 0.0)
	var t_ann := 27.0 - 0.42 * over - 0.004 * over * over
	var amp := clampf(0.33 * a - 2.0, 1.0, 20.0)
	var coldest := 15.0 if lat >= 0.0 else 197.0
	var t_day := t_ann - amp * cos(TAU * (float(doy0) - coldest) / 365.0)
	return t_day + DAY_AMP * cos(TAU * (hour - 15.0) / 24.0)


static func temp_on(lat: float, month: int, day: int, hour: float) -> float:
	return temp_c(lat, int(_BEFORE[clampi(month, 1, 12) - 1]) + maxi(day, 1) - 1, hour)
