class_name TornadoLook
extends RefCounted
## What a tornado LOOKS like at an instant (F-048 slice 6b): the condensation funnel, the lowered
## wall cloud above it, the debris and dust cloud at the ground. Pure: a function of the storm
## record and the clock (StormEvent.tornado_at), so it forms, ropes out and lifts as the clock
## runs and scrubs back the same way. Look only: nothing in the simulation reads it.
## TornadoVfx draws it (core/storms/tornado_volume.gdshader).
##
## Its life along the part of the path it is on the ground (q, 0..1):
##   0 .. FORM_Q       the funnel lowers from the cloud base to the ground; the debris whirl starts
##                     before it gets there (the circulation reaches the ground first)
##   .. ROPE_FROM_Q    mature
##   .. ROPE_FULL_Q    it ropes out: thinner, leaning and bent
##   LIFT_FROM_Q .. 1  it lifts from the ground up and the debris settles
## Sizes are ESTIMATES of the general picture: the funnel's ground radius from the vortex's core
## radius (wider, relative to it, for a stronger one), a flare where it meets the wall cloud, a
## debris cloud about three funnel widths across.

const BASE_M := 1000.0          # the storm's cloud base over the ground (StormEvent's supercell: 1000 m)
const WALL_DROP_M := 120.0      # the wall cloud hangs this far below the base
const FORM_Q := 0.07
const DEBRIS_FROM_Q := 0.015
const ROPE_FROM_Q := 0.8
const ROPE_FULL_Q := 0.93
const LIFT_FROM_Q := 0.92
const ROPE_SCALE := 0.22        # a roped-out funnel is this share of its mature width
const MIN_R_M := 4.0
const MAX_R_M := 700.0


## The look of a tornado record at an instant; {"on": false} when none is on the ground.
static func look(ev: Dictionary, abs_h: float, base_m: float = BASE_M) -> Dictionary:
	var tor := StormEvent.tornado_at(ev, abs_h)
	if not bool(tor.get("on", false)):
		return {"on": false}
	var life := maxf(float(tor["strength"]), 0.05)
	var vmax_full := float(tor["vmax"]) / life
	var out := shape(float(tor.get("q", 0.5)), float(tor["rm_m"]) / (0.4 + 0.6 * life), vmax_full,
		tor["vel"], int(ev.get("seed", 0)), base_m)
	out["x"] = float(tor["x"])
	out["z"] = float(tor["z"])
	return out


## The shape from the vortex's numbers: q along its ground path, rm its core radius (m), vmax its
## strongest rotating wind (m/s), vel its motion (east / south), seed.
static func shape(q: float, rm: float, vmax: float, vel: Vector2, seed: int, base_m: float = BASE_M) -> Dictionary:
	q = clampf(q, 0.0, 1.0)
	var base := clampf(base_m if is_finite(base_m) else BASE_M, 500.0, 2500.0)
	var h_top := maxf(base - WALL_DROP_M, 300.0)
	var rope := smoothstep(ROPE_FROM_Q, ROPE_FULL_Q, q)
	var strong := smoothstep(30.0, 75.0, vmax)
	var r0 := clampf(maxf(rm, 1.0) * lerpf(0.4, 0.9, strong), MIN_R_M, MAX_R_M)
	r0 = maxf(r0 * lerpf(1.0, ROPE_SCALE, rope), MIN_R_M)
	var r1 := maxf(r0 * 3.6, r0 + 80.0) * lerpf(1.0, 0.75, rope)
	var tip := maxf(1.0 - smoothstep(0.0, FORM_Q, q), smoothstep(LIFT_FROM_Q, 0.995, q))
	var dir := vel.normalized() if vel.length() > 0.01 else Vector2(1.0, 0.0)
	var perp := Vector2(-dir.y, dir.x)
	var side := 1.0 if (absi(seed) % 2) == 0 else -1.0
	# The ground drags the bottom behind the top; a rope leans far over and bends.
	var lean := h_top * (0.22 + 0.5 * rope)
	var top := dir * lean * 0.75 + perp * side * lean * 0.45
	var bulge := perp * (-side) * h_top * (0.09 + 0.12 * rope)
	var deb := smoothstep(DEBRIS_FROM_Q, FORM_Q * 0.8, q) * (1.0 - smoothstep(0.9, 0.975, q))
	deb *= lerpf(0.55, 1.0, smoothstep(30.0, 60.0, vmax))
	var deb_r := r0 * lerpf(4.5, 1.8, smoothstep(50.0, 250.0, r0)) + 80.0
	var wall_amt := smoothstep(0.0, 0.04, q) * (1.0 - smoothstep(0.96, 1.0, q))
	return {
		"on": true, "q": q, "base_m": base, "h_top": h_top, "r0": r0, "r1": r1, "tip": tip,
		"rope": rope, "bend": Vector4(top.x, top.y, bulge.x, bulge.y),
		"funnel_amt": lerpf(1.0, 0.85, rope) * (1.0 - smoothstep(0.985, 1.0, q)),
		"deb_amt": deb, "deb_r": deb_r, "deb_h": clampf(r0 * 3.0 + 80.0, 60.0, 550.0),
		"wall_amt": wall_amt, "wall_r": clampf(r1 * 5.0, 1500.0, 3000.0), "wall_bot": h_top - 20.0,
		"wall_top": base + 80.0,
		"spin": clampf(vmax / maxf(rm, 5.0) * 0.5, 0.15, 1.2),
	}


## The three boxes the parts are drawn in, metres from the vortex's ground point: {funnel, wall,
## debris} -> [min Vector3, max Vector3].
static func boxes(lk: Dictionary) -> Dictionary:
	var b: Vector4 = lk["bend"]
	var h := float(lk["h_top"])
	var r1 := float(lk["r1"])
	var bx := [0.0, b.x, b.x * 0.5 + b.z]
	var bz := [0.0, b.y, b.y * 0.5 + b.w]
	var pad := r1 * 1.25 + 4.0
	var f_min := Vector3(bx.min() - pad, -2.0, bz.min() - pad)
	var f_max := Vector3(bx.max() + pad, h * 1.03, bz.max() + pad)
	var wr := float(lk["wall_r"]) * 1.05
	var w_min := Vector3(b.x - wr, float(lk["wall_bot"]) - minf(r1 * 1.1, h * 0.14) - 140.0, b.y - wr)
	var w_max := Vector3(b.x + wr, minf(float(lk["wall_top"]), float(lk["wall_bot"]) + 560.0), b.y + wr)
	var dr := float(lk["deb_r"]) * 1.4
	var d_min := Vector3(-dr, -4.0, -dr)
	var d_max := Vector3(dr, float(lk["deb_h"]) * 1.55, dr)
	return {"funnel": [f_min, f_max], "wall": [w_min, w_max], "debris": [d_min, d_max]}
