class_name OceanSpectrum
extends RefCounted

## Waves for the sea plane (F-005 Phase 2) — pure.
##
## A sea state is up to two systems, swell and wind sea, each {hs (m),
## tm (s, mean period), dir_from (°, where the waves come FROM, like wind)}
## as Open-Meteo Marine gives them. Each becomes a JONSWAP spectrum
## (Hasselmann et al. 1973, γ 3.3) cut into a few frequency bands; each band
## is one Gerstner wave (Tessendorf 2001) with a direction spread round the
## mean (wind sea ±30°, swell ±10°, seeded by the site so a place keeps its
## pattern). The amplitudes are scaled so the discrete spectrum keeps the
## sea's energy exactly: Σ a²/2 = m0 = Hs²/16.
##
## Period: Open-Meteo's "mean period" is ECMWF WAM's mean wave period, taken
## here as the energy period Te (T_m−1,0); for JONSWAP γ 3.3, Te ≈ 0.90 Tp
## (Cahill & Lewis 2011, EMEC's resource assessment) — so Tp = Te / 0.90.
##
## Dispersion: ω² = g k tanh(k h). The CPU solves it (Newton); the shader
## uses Eckart's 1952 explicit form k ≈ k0 / sqrt(tanh(k0 h)) (within ~5 %),
## which is pinned against the exact root here.

const G := 9.80665
const RHO_SEA := 1025.0
const GAMMA := 3.3
const TE_OVER_TP := 0.90
const MAX_COMPONENTS := 12
## Gerstner steepness shared by all components (Tessendorf's Q, total ≤ 1).
const STEEPNESS := 0.55
## Direction spread either side of the mean (°).
const SPREAD_WIND_DEG := 30.0
const SPREAD_SWELL_DEG := 10.0
## Bands span this range of ω / ωp.
const W_LO := 0.75
const W_HI := 2.6


## JONSWAP spectral density at ω (shape only: α = 1), for peak ωp.
static func jonswap_shape(w: float, wp: float) -> float:
	if w <= 0.0:
		return 0.0
	var sigma := 0.07 if w <= wp else 0.09
	var r := exp(-pow(w - wp, 2.0) / (2.0 * sigma * sigma * wp * wp))
	return pow(w, -5.0) * exp(-1.25 * pow(wp / w, 4.0)) * pow(GAMMA, r)


## Deep-water wavenumber for ω.
static func k_deep(w: float) -> float:
	return w * w / G


## The exact wavenumber at depth h (Newton on ω² = g k tanh(k h)).
static func k_at_depth(w: float, h: float) -> float:
	var k0 := k_deep(w)
	if h <= 0.0:
		return INF
	if k0 * h > 20.0:
		return k0
	var k := eckart_k(k0, h)
	for _i in 30:
		var th := tanh(k * h)
		var f := G * k * th - w * w
		var df := G * th + G * k * h * (1.0 - th * th)
		var dk := f / df
		k -= dk
		if absf(dk) < 1e-12 * k:
			break
	return k


## Eckart (1952): k ≈ k0 / sqrt(tanh(k0 h)) — what the shader uses.
static func eckart_k(k0: float, h: float) -> float:
	return k0 / sqrt(tanh(minf(k0 * h, 20.0)))


## Group-velocity ratio n = cg / c at depth (½ deep, 1 shallow).
static func n_factor(k: float, h: float) -> float:
	var kh := k * h
	if kh > 20.0:
		return 0.5
	return 0.5 * (1.0 + 2.0 * kh / sinh(2.0 * kh))


## Shoaling coefficient Ks = sqrt(cg0 / cg) (linear theory).
static func shoaling(w: float, h: float) -> float:
	var k := k_at_depth(w, h)
	var cg := n_factor(k, h) * w / k
	var cg0 := 0.5 * G / w
	return sqrt(cg0 / cg)


## Wave power per metre of crest (W/m), deep water: ρ g² Hs² Te / (64 π).
static func power_w_per_m(hs: float, te: float) -> float:
	if not is_finite(hs) or not is_finite(te) or hs <= 0.0 or te <= 0.0:
		return 0.0
	return RHO_SEA * G * G * hs * hs * te / (64.0 * PI)


## Combined significant height of independent systems.
static func hs_total(systems: Array) -> float:
	var e := 0.0
	for s_v in systems:
		var hs := float((s_v as Dictionary).get("hs", 0.0))
		if is_finite(hs) and hs > 0.0:
			e += hs * hs
	return sqrt(e)


## Gerstner components for a sea state: [{dir (Vector2 travel, x/z), w, k0,
## a, phase0, q}]. `seed` keeps the directions and phases per site.
static func components(systems: Array, seed: int) -> Array:
	var live: Array = []
	var e_sum := 0.0
	for s_v in systems:
		var s: Dictionary = s_v
		var hs := float(s.get("hs", 0.0))
		var tm := float(s.get("tm", 0.0))
		if is_finite(hs) and hs > 0.02 and is_finite(tm) and tm > 0.5:
			live.append(s)
			e_sum += hs * hs
	var out: Array = []
	if live.is_empty():
		return out
	# Bands per system by share of energy, at least 3 for one that is there.
	var budget := MAX_COMPONENTS
	var counts: Array = []
	for s_v in live:
		var hs := float((s_v as Dictionary)["hs"])
		counts.append(maxi(3, int(round(float(budget) * hs * hs / e_sum))))
	while _sum_i(counts) > budget:
		var big := 0
		for i in counts.size():
			if int(counts[i]) > int(counts[big]):
				big = i
		counts[big] = int(counts[big]) - 1
	var rng := RandomNumberGenerator.new()
	for si in live.size():
		var s: Dictionary = live[si]
		var hs := float(s["hs"])
		var tp := float(s["tm"]) / TE_OVER_TP
		var wp := TAU / tp
		var n := int(counts[si])
		var swell := bool(s.get("swell", si == 0 and live.size() > 1))
		var spread := deg_to_rad(SPREAD_SWELL_DEG if swell else SPREAD_WIND_DEG)
		var travel := deg_to_rad(float(s.get("dir_from", 270.0)) + 180.0)
		rng.seed = hash("%d|%d" % [seed, si])
		var bands: Array = []
		var e := 0.0
		var dw := (W_HI - W_LO) * wp / float(n)
		for b in n:
			var w := wp * W_LO + (float(b) + 0.5) * dw
			var sw := jonswap_shape(w, wp) * dw
			bands.append([w, sw])
			e += sw
		var m0 := hs * hs / 16.0
		for b in n:
			var w: float = bands[b][0]
			var a := sqrt(2.0 * m0 * float(bands[b][1]) / e)
			# Spread: alternate sides, the largest band near the mean.
			var off := spread * (rng.randf() * 2.0 - 1.0) * (0.35 + 0.65 * float(b) / float(maxi(n - 1, 1)))
			var az := travel + off
			out.append({"dir": Vector2(sin(az), -cos(az)), "w": w, "k0": k_deep(w), "a": a,
				"phase0": rng.randf() * TAU, "q": 0.0})
	# Tessendorf's steepness: Q_i = S / (k_i a_i N), so crests sharpen but
	# never loop.
	var nn := float(out.size())
	for c_v in out:
		var c: Dictionary = c_v
		c["q"] = STEEPNESS / maxf(float(c["k0"]) * float(c["a"]) * nn, 1e-6)
		c["q"] = minf(float(c["q"]), 1.0)
	return out


static func _sum_i(a: Array) -> int:
	var s := 0
	for x in a:
		s += int(x)
	return s


## Σ a²/2 of a component list (the sea's variance m0).
static func variance(comps: Array) -> float:
	var s := 0.0
	for c_v in comps:
		s += 0.5 * pow(float((c_v as Dictionary)["a"]), 2.0)
	return s


## The phase of each component at `t` seconds, wrapped to [0, 2π) in float64
## on the CPU (the shader only sees the wrapped value).
static func phases(comps: Array, t: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(comps.size())
	for i in comps.size():
		var c: Dictionary = comps[i]
		out[i] = fposmod(float(c["w"]) * t + float(c["phase0"]), TAU)
	return out


## Surface height (m) of the components at world (x, z), deep water, time t
## — the vertical part of the shader's Gerstner sum (for tests and probes).
static func height_at(comps: Array, x: float, z: float, t: float) -> float:
	var y := 0.0
	for c_v in comps:
		var c: Dictionary = c_v
		var d: Vector2 = c["dir"]
		var th := float(c["k0"]) * (d.x * x + d.y * z) - fposmod(float(c["w"]) * t + float(c["phase0"]), TAU)
		y += float(c["a"]) * cos(th)
	return y
