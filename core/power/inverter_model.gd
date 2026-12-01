class_name InverterModel
extends RefCounted

## What an inverter takes from the battery to deliver AC (F-021).
##
## Battery-side draw for an AC output P (W) on an inverter rated R:
##     P_dc = P + p0·R + p1·P + p2·P² / R
## the three-term loss model of Schmidt & Sauer (1996), "Realistic modelling
## of the inverter efficiency" — the same structure as the Sandia inverter
## model (King et al., SAND2007-5036). p0·R is the no-load (idle) draw,
## p1 the losses proportional to current, p2 the I²R losses.
##
## Fitted per preset from two data-sheet numbers:
##   p0 = idle_w / R
##   the quoted efficiency is taken as the PEAK of the curve, reached at
##   PEAK_AT of rated (an ESTIMATE: typical CEC-tested curves peak at 30-50 %).
##   At the peak, d(loss/P)/dP = 0 gives p2 = p0 / PEAK_AT²; the loss there is
##   (2·p0/PEAK_AT + p1)·P, so p1 = 1/η − 1 − 2·p0/PEAK_AT (≥ 0).
## A preset with no figures gets the flagged estimate (decision D5):
## idle 1 % of rated (low-frequency off-grid inverters) and 92 %.
##
## Pure and autoload-free: SolarUI, the pre-render, the challenge bake,
## A/B worlds, simkit, SiteProjection and the camp / vehicle islands all
## read the same dictionary through DcLedger.

const PEAK_AT := 0.4                  # estimate, see above
const EST_IDLE_FRAC := 0.01           # estimate (D5)
const EST_EFF := 0.92                 # estimate (D5)
const MIN_EST_IDLE_W := 5.0
const DEFAULT_RATED_W := 1000.0       # a hybrid with no rating at all


## No inverter cost at all: what every reader uses while the world has the
## feature off. DcLedger returns exactly 0.0 for it.
static func neutral() -> Dictionary:
	return {"rated_w": 0.0, "idle_w": 0.0, "standby_w": 0.0, "eff": 1.0,
		"p0": 0.0, "p1": 0.0, "p2": 0.0, "estimate": false, "count": 0, "neutral": true}


static func is_neutral(m: Dictionary) -> bool:
	return m.is_empty() or bool(m.get("neutral", false))


## One inverter from a controller's specs.
static func from_specs(specs: Dictionary) -> Dictionary:
	var rated := 0.0
	for k in ["overload_watts", "max_ac_watts", "inverter_w", "ac_w"]:
		if float(specs.get(k, 0.0)) > 0.0:
			rated = float(specs[k])
			break
	var est := false
	if rated <= 0.0:
		rated = float(specs.get("max_pv_watts", 0.0)) if float(specs.get("max_pv_watts", 0.0)) > 0.0 else DEFAULT_RATED_W
		est = true
	var idle := -1.0
	if specs.has("idle_w"):
		idle = maxf(float(specs["idle_w"]), 0.0)
	else:
		idle = maxf(rated * EST_IDLE_FRAC, MIN_EST_IDLE_W)
		est = true
	var eff := 0.0
	for k in ["inverter_efficiency", "discharge_efficiency"]:
		if float(specs.get(k, 0.0)) > 0.0:
			eff = float(specs[k])
			break
	if eff <= 0.0 and specs.has("idle_w") and float(specs.get("charge_efficiency", 0.0)) > 0.0:
		# A hybrid's sheet that quotes one "charge/discharge" figure.
		eff = float(specs["charge_efficiency"])
	if eff <= 0.0:
		eff = EST_EFF
		est = true
	return fit(rated, idle, clampf(eff, 0.5, 0.999), maxf(float(specs.get("standby_w", 0.0)), 0.0), est)


## The curve through (idle, peak efficiency) on an inverter rated `rated_w`.
static func fit(rated_w: float, idle_w: float, eff: float, standby_w: float = 0.0,
		estimate: bool = false) -> Dictionary:
	var r := maxf(rated_w, 1.0)
	var p0 := maxf(idle_w, 0.0) / r
	var p2 := p0 / (PEAK_AT * PEAK_AT)
	var p1 := maxf(1.0 / clampf(eff, 0.05, 1.0) - 1.0 - 2.0 * p0 / PEAK_AT, 0.0)
	return {"rated_w": r, "idle_w": maxf(idle_w, 0.0), "standby_w": standby_w, "eff": eff,
		"p0": p0, "p1": p1, "p2": p2, "estimate": estimate, "count": 1, "neutral": false}


## Several inverters on one bank: idle and rating add; the efficiency is the
## rated-weighted mean (an estimate: it assumes they share the load by rating).
static func merge(models: Array) -> Dictionary:
	var live: Array = []
	for m in models:
		if m is Dictionary and not is_neutral(m):
			live.append(m)
	if live.is_empty():
		return neutral()
	if live.size() == 1:
		return (live[0] as Dictionary).duplicate()
	var rated := 0.0
	var idle := 0.0
	var standby := 0.0
	var eff_w := 0.0
	var est := false
	for m: Dictionary in live:
		rated += float(m["rated_w"])
		idle += float(m["idle_w"])
		standby += float(m.get("standby_w", 0.0))
		eff_w += float(m["eff"]) * float(m["rated_w"])
		est = est or bool(m.get("estimate", false))
	var out := fit(rated, idle, eff_w / maxf(rated, 1.0), standby, true)
	out["count"] = live.size()
	return out


## Battery-side watts for `ac_w` of AC output. `on` false = the inverter is
## off (switched off, or its low-battery cut): only its standby draw.
static func dc_draw_w(m: Dictionary, ac_w: float, on: bool) -> float:
	if is_neutral(m):
		return ac_w if on else 0.0
	if not on:
		return float(m.get("standby_w", 0.0))
	var r := float(m["rated_w"])
	var p := maxf(ac_w, 0.0)
	return p + float(m["p0"]) * r + float(m["p1"]) * p + float(m["p2"]) * p * p / r


## Efficiency at an AC output (0 at no load).
static func efficiency_at(m: Dictionary, ac_w: float) -> float:
	if ac_w <= 0.0:
		return 0.0
	return ac_w / maxf(dc_draw_w(m, ac_w, true), 1e-9)
