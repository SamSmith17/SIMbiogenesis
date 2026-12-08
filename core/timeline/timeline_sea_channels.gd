class_name TimelineSeaChannels
extends RefCounted
## The sea as timeline tracks (F-005): the total water level, the tide
## alone and the storm surge, both read straight off the coast's TwlModel — a pure function of
## absolute hours, so the lane scrubs and pans like a weather lane. Pure; the
## timeline passes the model in. A track's source is "sea".

const SOURCE := "sea"

const CHANNELS := [
	{"id": "sea_twl", "label": "Sea level", "si": "m", "color": Color(0.30, 0.72, 0.95)},
	{"id": "sea_tide", "label": "Tide (about mean sea level)", "si": "m", "color": Color(0.45, 0.85, 0.85)},
	{"id": "sea_surge", "label": "Storm surge", "si": "m", "color": Color(0.95, 0.62, 0.40)},
	{"id": "sea_msl", "label": "Mean sea level (trend + scenario)", "si": "m", "color": Color(0.85, 0.55, 0.95)},
	{"id": "sea_hs", "label": "Wave height (significant)", "si": "m", "color": Color(0.55, 0.78, 1.0)},
	{"id": "sea_wave_power", "label": "Wave power", "si": "kW/m", "color": Color(0.70, 0.95, 0.60)},
]
## The tide is read every 6 minutes inside a bin (NOAA's own interval).
const NATIVE_H := 0.1


static func find(id: String) -> Dictionary:
	for c in CHANNELS:
		if str(c["id"]) == id:
			return c
	return {}


static func is_sea(id: String) -> bool:
	return not find(id).is_empty()


## The value of a channel at local absolute hours `h` (m; NAN without a sea).
## `waves` is the coast service (wave_hs_at / wave_power_at) for the wave
## channels; null elsewhere.
static func value_at(id: String, model: TwlModel, h: float, waves: Object = null) -> float:
	if id == "sea_hs" or id == "sea_wave_power":
		if waves == null:
			return NAN
		return float(waves.call("wave_hs_at" if id == "sea_hs" else "wave_power_at", h))
	if model == null or model.is_blank():
		return NAN
	match id:
		"sea_twl":
			return model.level_at(h)
		"sea_msl":
			return model.msl_at(h)
		"sea_tide":
			var t := model.term("tide")
			if t.is_empty():
				return NAN
			return TwlModel.eval_term(t, model.to_utc(h))
		"sea_surge":
			# Every surge year's series (NOAA observed or air pressure).
			var tu := model.to_utc(h)
			var s := 0.0
			var any := false
			for t_v in model.terms:
				var t: Dictionary = t_v
				if str(t.get("id", "")).begins_with("surge_") and bool(t.get("enabled", true)):
					s += TwlModel.eval_term(t, tu)
					any = true
			if model.storm_fn.is_valid():
				# A storm's own rise (hurricane: air pressure and wind setup).
				s += model.storm_at(h)
				any = true
			return s if any else NAN
	return NAN


## Exact bins on the anchored grid (TimelineBinning.from_function).
static func bins_exact(id: String, model: TwlModel, w: float, i0: int, n: int, waves: Object = null) -> Dictionary:
	if model == null or model.is_blank():
		return TimelineBinning.empty(w, i0, n)
	# Wave data is hourly: read it once an hour inside a bin.
	var native := 1.0 if id == "sea_hs" or id == "sea_wave_power" else NATIVE_H
	if id == "sea_msl":
		# Mean sea level moves millimetres a year: one reading a day is exact enough.
		native = 24.0
	return TimelineBinning.from_function(func(h: float) -> float: return value_at(id, model, h, waves),
		native, w, i0, n)
