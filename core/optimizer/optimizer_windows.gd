class_name OptimizerWindows
extends RefCounted

## The stretches of time a candidate is tested over, so it is robust rather
## than lucky (F-008): the next `days` from the playhead (real weather and
## forecast), the same from a low battery (a bad start), and the last `days`
## replayed (archived weather) as a HOLD-OUT that can veto a keep but does
## not count toward the average. Hours are absolute, floats, never a Vector2.
##
## Window = {id, label, start_abs, end_abs, soc0_mode: "now" | "pct",
## soc0_pct, holdout}. Other code (F-009's worst-week finder) can add
## windows through register_provider(id, Callable(now_abs, days) -> Array).
## Pure.

static var _providers: Dictionary = {}

const LOW_START_PCT := 30.0


static func register_provider(id: String, fn: Callable) -> void:
	_providers[id] = fn


static func unregister_provider(id: String) -> void:
	_providers.erase(id)


static func build(now_abs: float, days: float) -> Array:
	var d := clampf(days, 1.0, 7.0)
	var a := floorf(now_abs)
	var b := a + 24.0 * d
	var span := UiText.duration(24.0 * d)
	var out: Array = [
		{"id": "next", "label": I18n.f("The next {span}", {"span": span}), "start_abs": a, "end_abs": b,
			"soc0_mode": "now", "soc0_pct": NAN, "holdout": false},
		{"id": "next_low", "label": I18n.f("The next {span} from a low battery", {"span": span}),
			"start_abs": a, "end_abs": b, "soc0_mode": "pct", "soc0_pct": LOW_START_PCT, "holdout": false},
		{"id": "last", "label": I18n.f("The last {span} again", {"span": span}),
			"start_abs": a - 24.0 * d, "end_abs": a, "soc0_mode": "now", "soc0_pct": NAN, "holdout": true},
	]
	for id in _providers.keys():
		var fn: Callable = _providers[id]
		if fn.is_valid():
			var extra: Variant = fn.call(now_abs, d)
			if extra is Array:
				for w in extra:
					if w is Dictionary and float(w.get("end_abs", 0.0)) > float(w.get("start_abs", 0.0)):
						out.append(w)
	return out


## The battery a window starts from (kWh).
static func soc0_kwh(w: Dictionary, now_kwh: float, cap_kwh: float) -> float:
	if str(w.get("soc0_mode", "now")) == "pct" and not is_nan(float(w.get("soc0_pct", NAN))):
		return clampf(float(w["soc0_pct"]) / 100.0 * cap_kwh, 0.0, cap_kwh)
	return clampf(now_kwh, 0.0, cap_kwh)
