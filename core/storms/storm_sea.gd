class_name StormSea
extends RefCounted
## What a storm does to the SEA at the site (F-048 slice 7a): the surge (air-pressure fall plus
## wind setup over the shelf) and the waves of a hurricane. Pure and static: everything is a
## function of the record, the point and the clock, like StormEvent. StormOverlay finds the storm,
## SeaLevelService hands in the shelf and the way to open water.
##
## Setup: the balance of the wind's stress on the water against the slope it builds,
##   rho_w g h dz/dx = rho_a Cd U^2   =>   dz = rho_a Cd U |U_on| / (rho_w g) * integral(dx / h)
## over the shelf (Dean & Dalrymple 2002, ch. 4.4). Cd after Large & Pond (1981), capped at
## 2.8e-3 (Powell et al. 2003: the drag stops rising in hurricane winds). The inverse barometer is
## 1 cm per hPa (Pugh 1987). Waves: the Shore Protection Manual (1984) hurricane parametric
## model. Each reach and the way a wave fades is an ESTIMATE, said where it is used.

const RHO_AIR := 1.15
const RHO_SEA := 1025.0
const G := 9.81
const MIN_DEPTH_M := 5.0       # the integral stops falling with depth here (breaking, bottom friction)
const END_DEPTH_M := 100.0     # the shelf's edge: the wind stress is carried out to here
const MAX_SHELF_M := 150000.0
const DEFAULT_SLOPE := 1.0 / 500.0   # ESTIMATE: a gentle continental shelf, when no depths are known
const REACH_M := 900000.0      # waves are gone this far from the storm (ESTIMATE)
const WAVE_CAP_M := 20.0


## Drag coefficient (Large & Pond 1981: 1.2e-3 under 11 m/s, then (0.49 + 0.065 U) e-3), capped.
static func cd(u: float) -> float:
	var c := 0.0012 if u < 11.0 else (0.49 + 0.065 * u) * 0.001
	return minf(c, 0.0028)


## The shelf from depths (m, positive down) sampled every `step_m` going out to sea from the
## shore: {int (m / m, the integral of dx / h), slope, to_sea (set by the caller), known}. Past the
## known line it carries on at the profile's own mean slope (1/3000 .. 1/50) out to 100 m depth or
## 150 km from the shore. No depths = a 1/500 shelf from 5 to 100 m (an ESTIMATE; known false).
static func shelf_from_profile(depths: Array, step_m: float) -> Dictionary:
	var n := depths.size()
	var known := n >= 2 and step_m > 0.0
	var integral := 0.0
	var h_last := MIN_DEPTH_M
	var slope := DEFAULT_SLOPE
	var x_known := 0.0
	if known:
		for d_v in depths:
			integral += step_m / maxf(float(d_v), MIN_DEPTH_M)
		x_known = float(n) * step_m
		h_last = float(depths[n - 1])
		slope = clampf((h_last - float(depths[0])) / x_known, 1.0 / 3000.0, 1.0 / 50.0)
	var h1 := maxf(h_last, MIN_DEPTH_M)
	if h1 < END_DEPTH_M:
		var ext := minf((END_DEPTH_M - h1) / slope, maxf(MAX_SHELF_M - x_known, 0.0))
		var h2 := h1 + slope * ext
		if h2 > h1:
			integral += log(h2 / h1) / slope
	return {"int": integral, "slope": slope, "to_sea": Vector2.ZERO, "known": known}


## Wind setup (m) at the shore: `wind_toward` is the way the air blows (m/s, east / south). Offshore
## wind sets the water DOWN, by a third as much (the shelf cannot draw back what it never held).
static func setup_m(wind_toward: Vector2, shelf: Dictionary) -> float:
	var u := wind_toward.length()
	var ts: Vector2 = shelf.get("to_sea", Vector2.ZERO)
	if not (u >= 0.5) or ts.length() < 0.01 or not shelf.has("int"):
		return 0.0
	var u_on := -wind_toward.dot(ts.normalized())
	var s := RHO_AIR * cd(u) * u * u_on / (RHO_SEA * G) * float(shelf["int"])
	return s if s >= 0.0 else s / 3.0


## The storm's rise of the water at the site from its field there (StormEvent.field_at).
static func surge_m(f: Dictionary, shelf: Dictionary) -> float:
	var fall := -float(f.get("pressure_d_hpa", 0.0)) * float(f.get("press_w", f.get("w", 0.0)))
	var ib := 0.01 * fall
	var wind: Vector2 = f.get("wind", Vector2.ZERO)
	return ib + setup_m(wind, shelf) * float(f.get("w", 0.0))


## A hurricane's waves at (x, z) (SPM 1984): H0 = 5.03 exp(R dp / 4700) (1 + 0.29 Vf / sqrt(UR)),
## Ts = 8.6 exp(R dp / 9400) (1 + 0.145 Vf / sqrt(UR)), R in km, dp in mm Hg, Vf the forward speed and
## UR the wind, both m/s; H0 capped at 20 m. Away from the eyewall the local sea follows the wind
## (v / Vrot) and a swell reaches further (height falling as (2 Rm / r)^0.5, an ESTIMATE); in the eye
## the swells come from every side. The local sea runs with the wind and the swell out from the centre;
## each fades to nothing when it would come from the land (`to_sea` = unit vector toward open water,
## ZERO = unknown). {hs, tm, dir_from} (compass bearing they come FROM) or {}.
static func waves(ev: Dictionary, x: float, z: float, abs_h: float, to_sea: Vector2) -> Dictionary:
	if str(ev.get("kind", "")) != "hurricane" or not (is_finite(x) and is_finite(z)):
		return {}
	ev = StormEvent.with_life(ev, abs_h)
	var st := StormEvent.state_at(ev, abs_h)
	if not bool(st["active"]):
		return {}
	var p := Vector2(x - float(st["x"]), z - float(st["z"]))
	var r := p.length()
	if r > REACH_M:
		return {}
	var hp := StormEvent.hur_params(ev, st)
	var rm := float(hp["rm"])
	var vrot := maxf(float(hp["vrot"]), 1.0)
	var rkm := rm / 1000.0
	var dpm := float(hp["dp"]) * 0.75006
	var f_term := float(hp["spd"]) / sqrt(vrot)
	var h0 := minf(5.03 * exp(rkm * dpm / 4700.0) * (1.0 + 0.29 * f_term), WAVE_CAP_M)
	var t0 := 8.6 * exp(rkm * dpm / 9400.0) * (1.0 + 0.145 * f_term)
	var local := clampf(StormEvent.hur_vt(r, rm, vrot, float(hp["b"])) / vrot, 0.0, 1.0)
	var swell := 0.6 * minf(1.0, sqrt(2.0 * rm / maxf(r, 1.0)))
	var tm := t0 * lerpf(1.0, 1.15, 1.0 - local)
	var unit_p := p / r if r > 1.0 else Vector2(1.0, 0.0)
	var wind: Vector2 = StormEvent.field_at(ev, x, z, abs_h)["wind"]
	var uw := wind.normalized() if wind.length() > 0.5 else unit_p
	# Two trains: the sea the wind here raises, and the swell out of the storm's middle. An offshore
	# wind flattens the first and not the second: the swell runs in against it.
	if to_sea.length() > 0.01:
		var sea := to_sea.normalized()
		local *= smoothstep(-0.1, 0.4, -uw.dot(sea))
		# In the eye the swells come from every side, so from the open side too.
		var all_round := 1.0 - smoothstep(0.0, rm, r)
		swell *= maxf(all_round, smoothstep(-0.1, 0.4, -unit_p.dot(sea)))
		unit_p = unit_p.lerp(-sea, all_round)
	var hs := h0 * maxf(local, swell) * (1.0 - smoothstep(0.65 * REACH_M, REACH_M, r)) * float(st["strength"])
	var tv := uw * (local * local) + unit_p * (swell * swell)
	tv = tv.normalized() if tv.length() > 1e-6 else unit_p
	if not (hs >= 0.05) or not is_finite(tm):
		return {}
	return {"hs": hs, "tm": tm, "dir_from": fposmod(WindMath.from_deg_of(tv), 360.0)}


## Two wave trains as one: heights add in energy, the period and bearing are energy-weighted.
static func _sum(h1: float, t1: float, d1: float, h2: float, t2: float, d2: float) -> Dictionary:
	# A train the data does not carry has no period or bearing (NAN): it adds nothing.
	if not (is_finite(h1) and is_finite(t1) and is_finite(d1)):
		return {"hs": h2, "tm": t2, "dir": d2}
	var e1 := h1 * h1
	var e2 := h2 * h2
	var e := e1 + e2
	if e <= 0.0:
		return {"hs": 0.0, "tm": t1, "dir": d1}
	var v := WindMath.downwind_xz(d1) * e1 + WindMath.downwind_xz(d2) * e2
	return {"hs": sqrt(e), "tm": (t1 * e1 + t2 * e2) / e,
		"dir": WindMath.from_deg_of(v) if v.length() > 1e-6 else d2}


## The day's sea state (SeaLevelService.wave_state_at's keys, or {}) with the storm's waves in it. The
## storm joins the swell; with no day data it stands alone. No storm waves = `base` itself.
static func combine_waves(base: Dictionary, sw: Dictionary) -> Dictionary:
	if sw.is_empty():
		return base
	var h2 := float(sw["hs"])
	var t2 := float(sw["tm"])
	var d2 := float(sw["dir_from"])
	var out := base.duplicate()
	var hb := float(base.get("hs", 0.0))
	var tot := _sum(hb if is_finite(hb) else 0.0, float(base.get("tm", 8.0)), float(base.get("dir", 270.0)), h2, t2, d2)
	out["hs"] = tot["hs"]
	out["tm"] = tot["tm"]
	out["dir"] = tot["dir"]
	var hs_s := float(base.get("hs_s", NAN))
	if not is_finite(hs_s):
		# One total and no split: the day's sea is a swell here too.
		hs_s = 0.0 if is_finite(float(base.get("hs_w", NAN))) else (hb if is_finite(hb) else 0.0)
	var sw_tot := _sum(hs_s, float(base.get("tm_s", base.get("tm", 8.0))), float(base.get("dir_s", base.get("dir", 270.0))), h2, t2, d2)
	out["hs_s"] = sw_tot["hs"]
	out["tm_s"] = sw_tot["tm"]
	out["dir_s"] = sw_tot["dir"]
	out["power_kw_m"] = OceanSpectrum.power_w_per_m(float(out["hs"]), float(out["tm"])) / 1000.0
	return out
