class_name TideHarmonics
extends RefCounted

## Tide height from harmonic constituents — pure and worker-thread safe.
##
## z(t) = Σ f·H·cos(V(t) + u(t) − κ) about mean sea level, where for each
## constituent H is its amplitude and κ its phase lag on Greenwich time (NOAA
## CO-OPS `harcon.json`: "amplitude", "phase_GMT"), V is its astronomical
## argument and f, u its nodal factor and angle (the 18.6-year lunar node).
##
## V comes from the Meeus mean elements (Astronomical Algorithms ch. 47 / 25):
## s (Moon's mean longitude), h (Sun's), p (lunar perigee), N (lunar node),
## p′ (solar perigee), and T = 15·UT + 180 (the mean Sun's hour angle at
## Greenwich). Each constituent's V is a Doodson-style integer combination of
## those plus a quarter-turn offset (Schureman 1958, Table 2; Pugh & Woodworth
## 2014, Table 4.2). f and u are the polynomial-in-N forms of Pugh & Woodworth
## Table 4.3 / Foreman 1977. Compound tides (M4, MK3, 2SM2 …) are sums of their
## parents.
##
## Unlike NOAA, which fixes V0+u at 1 January and f at mid-year, everything is
## evaluated at the instant: measured against NOAA's own predictions it is as
## close or closer (Phase 0: RMS ≤ 0.92 cm at South Beach OR over 2015 / 2026 /
## 2034, HW/LW to the minute) and has no seam at New Year, so a tide is a smooth
## pure function of time and scrubs backwards.
##
## Time is HOURS SINCE J2000.0 (2000-01-01 12:00 UTC), always float64.

## Doodson-style argument: [cT, cs, ch, cp, cp1, offset_deg, nodal class].
const V := {
	"M2": [2, -2, 2, 0, 0, 0, "M2"], "S2": [2, 0, 0, 0, 0, 0, "1"],
	"N2": [2, -3, 2, 1, 0, 0, "M2"], "K1": [1, 0, 1, 0, 0, -90, "K1"],
	"O1": [1, -2, 1, 0, 0, 90, "O1"], "P1": [1, 0, -1, 0, 0, 90, "1"],
	"K2": [2, 0, 2, 0, 0, 0, "K2"], "Q1": [1, -3, 1, 1, 0, 90, "O1"],
	"NU2": [2, -3, 4, -1, 0, 0, "M2"], "2N2": [2, -4, 2, 2, 0, 0, "M2"],
	"MU2": [2, -4, 4, 0, 0, 0, "M2"], "L2": [2, -1, 2, -1, 0, 180, "M2"],
	"T2": [2, 0, -1, 0, 1, 0, "1"], "R2": [2, 0, 1, 0, -1, 180, "1"],
	"J1": [1, 1, 1, -1, 0, -90, "J1"], "OO1": [1, 2, 1, 0, 0, -90, "OO1"],
	"2Q1": [1, -4, 1, 2, 0, 90, "O1"], "RHO": [1, -3, 3, -1, 0, 90, "O1"],
	"LAM2": [2, -1, 0, 1, 0, 180, "M2"], "S1": [1, 0, 0, 0, 0, 0, "1"],
	"M1": [1, -1, 1, 1, 0, -90, "1"], "MM": [0, 1, 0, -1, 0, 0, "MM"],
	"MF": [0, 2, 0, 0, 0, 0, "MF"], "SSA": [0, 0, 2, 0, 0, 0, "1"],
	"SA": [0, 0, 1, 0, 0, 0, "1"], "MSF": [0, 2, -2, 0, 0, 0, "MSF"],
	"M3": [3, -3, 3, 0, 0, 0, "M3"],
}
## Compound constituents as [[parent, multiple], …].
const COMPOUND := {
	"M4": [["M2", 2]], "M6": [["M2", 3]], "M8": [["M2", 4]], "S4": [["S2", 2]],
	"S6": [["S2", 3]], "MN4": [["M2", 1], ["N2", 1]], "MS4": [["M2", 1], ["S2", 1]],
	"MK3": [["M2", 1], ["K1", 1]], "2MK3": [["M2", 2], ["K1", -1]],
	"2SM2": [["S2", 2], ["M2", -1]],
}
## Speeds (°/h) of the constituents a fit solves for, Schureman.
const FIT_SPEEDS := {
	"M2": 28.9841042, "S2": 30.0, "N2": 28.4397295, "K1": 15.0410686,
	"O1": 13.9430356, "Q1": 13.3986609, "K2": 30.0821373, "P1": 14.9589314,
	"M4": 57.9682084, "MS4": 58.9841042, "MN4": 57.4238337, "NU2": 28.5125831,
	"2N2": 27.8953548, "L2": 29.5284789, "T2": 29.9589333, "J1": 15.5854433,
}
## Fitted from a short series; the rest are inferred from a neighbour by the
## equilibrium ratio with the same phase lag (S2 and K2, K1 and P1 cannot be
## told apart in less than half a year; Pugh & Woodworth 2014 §4.2.3; ratios
## from the equilibrium tide, Cartwright & Edden 1973). The seasonal Sa / Ssa
## cannot be fitted from three months and are left out: a fitted tide has no
## seasonal sea-level cycle.
const FIT_SOLVED := ["M2", "S2", "N2", "K1", "O1", "Q1", "M4", "MS4", "MN4"]
const FIT_INFER := {"K2": ["S2", 0.2717], "P1": ["K1", 0.3309], "NU2": ["N2", 0.1941],
	"2N2": ["N2", 0.1329], "L2": ["M2", 0.0283], "T2": ["S2", 0.0592], "J1": ["K1", 0.0794]}
## Hours since year 1 of J2000.0 on CelestialClock's absolute-hours epoch.
const J2000_ABS_H := 17522868.0
const DEG := PI / 180.0


## The five mean elements and T at hours-since-J2000 (degrees, 0..360).
static func astro_args(t: float) -> Dictionary:
	var tc := t / 24.0 / 36525.0
	var ut := fposmod(t + 12.0, 24.0)
	return {
		"T": fposmod(15.0 * ut + 180.0, 360.0),
		"s": fposmod(218.3164477 + 481267.88123421 * tc, 360.0),
		"h": fposmod(280.46646 + 36000.76983 * tc, 360.0),
		"p": fposmod(83.3532465 + 4069.0137287 * tc, 360.0),
		"N": fposmod(125.04452 - 1934.136261 * tc, 360.0),
		"p1": fposmod(282.93735 + 1.71946 * tc, 360.0),
	}


## Nodal factor f and angle u (degrees) of a nodal class at lunar node N (°).
static func nodal(cls: String, n_deg: float) -> Vector2:
	var n := n_deg * DEG
	match cls:
		"M2":
			return Vector2(1.0004 - 0.0373 * cos(n) + 0.0002 * cos(2.0 * n), -2.14 * sin(n))
		"K1":
			return Vector2(1.0060 + 0.1150 * cos(n) - 0.0088 * cos(2.0 * n) + 0.0006 * cos(3.0 * n),
				-8.86 * sin(n) + 0.68 * sin(2.0 * n) - 0.07 * sin(3.0 * n))
		"O1":
			return Vector2(1.0089 + 0.1871 * cos(n) - 0.0147 * cos(2.0 * n) + 0.0014 * cos(3.0 * n),
				10.80 * sin(n) - 1.34 * sin(2.0 * n) + 0.19 * sin(3.0 * n))
		"K2":
			return Vector2(1.0241 + 0.2863 * cos(n) + 0.0083 * cos(2.0 * n) - 0.0015 * cos(3.0 * n),
				-17.74 * sin(n) + 0.68 * sin(2.0 * n) - 0.04 * sin(3.0 * n))
		"J1":
			return Vector2(1.1029 + 0.1676 * cos(n) - 0.0170 * cos(2.0 * n) + 0.0016 * cos(3.0 * n),
				-12.94 * sin(n) + 1.34 * sin(2.0 * n) - 0.19 * sin(3.0 * n))
		"OO1":
			return Vector2(1.1027 + 0.6504 * cos(n) + 0.0317 * cos(2.0 * n) - 0.0014 * cos(3.0 * n),
				-36.68 * sin(n) + 4.02 * sin(2.0 * n) - 0.57 * sin(3.0 * n))
		"MM":
			return Vector2(1.0 - 0.1300 * cos(n) + 0.0013 * cos(2.0 * n), 0.0)
		"MF":
			return Vector2(1.0429 + 0.4135 * cos(n) - 0.004 * cos(2.0 * n),
				-23.74 * sin(n) + 2.68 * sin(2.0 * n) - 0.38 * sin(3.0 * n))
		"MSF":
			var m2 := nodal("M2", n_deg)
			return Vector2(m2.x, -m2.y)
		"M3":
			var m := nodal("M2", n_deg)
			return Vector2(pow(m.x, 1.5), 1.5 * m.y)
	return Vector2(1.0, 0.0)


## True when this predictor knows the constituent.
static func knows(name: String) -> bool:
	return V.has(name) or COMPOUND.has(name)


## The argument as a coefficient vector [cT, cs, ch, cp, cp1, off] plus nodal
## parts [[class, multiple], …]. Empty for an unknown name.
static func _coefs(name: String) -> Dictionary:
	if V.has(name):
		var v: Array = V[name]
		return {"c": PackedFloat64Array([v[0], v[1], v[2], v[3], v[4], v[5]]), "nodal": [[v[6], 1]]}
	if not COMPOUND.has(name):
		return {}
	var c := PackedFloat64Array([0, 0, 0, 0, 0, 0])
	var nd: Array = []
	for part_v in COMPOUND[name]:
		var part: Array = part_v
		var b := _coefs(str(part[0]))
		var m := int(part[1])
		var bc: PackedFloat64Array = b["c"]
		for k in 6:
			c[k] += float(m) * bc[k]
		for bn_v in b["nodal"]:
			var bn: Array = bn_v
			nd.append([bn[0], int(bn[1]) * m])
	return {"c": c, "nodal": nd}


## A ready-to-evaluate constituent list from harcon rows
## ({name, amplitude, phase_GMT}, NOAA's keys). Zero amplitudes and unknown
## names are dropped; `skipped` lists the unknown ones. The rows are also
## flattened into packed arrays (`cv` 6 argument coefficients a row, `H`, `k`,
## nodal parts `nc` / `ni` / `nm` into `classes`) so one evaluation does no
## dictionary lookups: ~10 µs for 37 constituents.
static func prep(harcon: Array) -> Dictionary:
	var rows: Array = []
	var skipped: Array = []
	var cv := PackedFloat64Array()
	var hh := PackedFloat64Array()
	var kk := PackedFloat64Array()
	var nc := PackedInt32Array()
	var ni := PackedInt32Array()
	var nm := PackedFloat64Array()
	var classes := PackedStringArray()
	for r_v in harcon:
		if not (r_v is Dictionary):
			continue
		var r: Dictionary = r_v
		var amp := float(r.get("amplitude", 0.0))
		var name := str(r.get("name", ""))
		if amp == 0.0:
			continue
		var co := _coefs(name)
		if co.is_empty():
			skipped.append(name)
			continue
		rows.append({"name": name, "H": amp, "k": float(r.get("phase_GMT", 0.0)),
			"c": co["c"], "nodal": co["nodal"]})
		cv.append_array(co["c"])
		hh.append(amp)
		kk.append(float(r.get("phase_GMT", 0.0)))
		nc.append((co["nodal"] as Array).size())
		for nd_v in co["nodal"]:
			var nd: Array = nd_v
			var ci := classes.find(str(nd[0]))
			if ci < 0:
				classes.append(str(nd[0]))
				ci = classes.size() - 1
			ni.append(ci)
			nm.append(float(nd[1]))
	return {"rows": rows, "skipped": skipped, "cv": cv, "H": hh, "k": kk, "nc": nc, "ni": ni,
		"nm": nm, "classes": classes}


## f (even slots) and V+u in degrees (odd slots) of every prepared row at t.
static func _args_packed(p: Dictionary, t: float) -> PackedFloat64Array:
	# astro_args inlined (no dictionary): the same mean elements.
	var tc := t / 24.0 / 36525.0
	var e0 := 15.0 * fposmod(t + 12.0, 24.0) + 180.0
	var e1 := 218.3164477 + 481267.88123421 * tc
	var e2 := 280.46646 + 36000.76983 * tc
	var e3 := 83.3532465 + 4069.0137287 * tc
	var e4 := 282.93735 + 1.71946 * tc
	var nn := fposmod(125.04452 - 1934.136261 * tc, 360.0)
	# Nodal factors depend only on N (18.6-year period): reuse them for a
	# step of under ~0.01° of N (≈ 5 hours; f and u move < 1e-4 there).
	var classes: PackedStringArray = p["classes"]
	var cf: PackedFloat64Array
	var cu: PackedFloat64Array
	var memo: Array = p.get("_nodal_memo", [])
	if memo.size() == 3 and absf(float(memo[0]) - nn) < 0.01:
		cf = memo[1]
		cu = memo[2]
	else:
		cf = PackedFloat64Array()
		cu = PackedFloat64Array()
		cf.resize(classes.size())
		cu.resize(classes.size())
		for i in classes.size():
			var fu := nodal(classes[i], nn)
			cf[i] = fu.x
			cu[i] = fu.y
		p["_nodal_memo"] = [nn, cf, cu]
	var cv: PackedFloat64Array = p["cv"]
	var nc: PackedInt32Array = p["nc"]
	var ni: PackedInt32Array = p["ni"]
	var nm: PackedFloat64Array = p["nm"]
	var n := nc.size()
	var out := PackedFloat64Array()
	out.resize(2 * n)
	var j := 0
	for i in n:
		var b := 6 * i
		var vv := cv[b] * e0 + cv[b + 1] * e1 + cv[b + 2] * e2 + cv[b + 3] * e3 + cv[b + 4] * e4 + cv[b + 5]
		var f := 1.0
		var u := 0.0
		for _k in nc[i]:
			var m := nm[j]
			var fx := cf[ni[j]]
			f *= fx if m == 1.0 else pow(fx, absf(m))
			u += m * cu[ni[j]]
			j += 1
		out[2 * i] = f
		out[2 * i + 1] = vv + u
	return out


## f and V+u (degrees) of every prepared row at t, as Vector2s (the fit).
static func _args_at(p: Dictionary, t: float) -> Array:
	var pk := _args_packed(p, t)
	var out: Array = []
	for i in pk.size() / 2:
		out.append(Vector2(pk[2 * i], pk[2 * i + 1]))
	return out


## Height about mean sea level (metres) at hours-since-J2000 t.
static func height(p: Dictionary, t: float) -> float:
	if p.is_empty() or not p.has("cv") or (p["H"] as PackedFloat64Array).is_empty():
		return 0.0
	var pk := _args_packed(p, t)
	var hh: PackedFloat64Array = p["H"]
	var kk: PackedFloat64Array = p["k"]
	var z := 0.0
	for i in hh.size():
		z += pk[2 * i] * hh[i] * cos((pk[2 * i + 1] - kk[i]) * DEG)
	return z


## Highs and lows between t0 and t1 (hours since J2000), found on a `step`
## grid and refined by a parabola: [{t, z, high}], in time order.
static func extrema(p: Dictionary, t0: float, t1: float, step: float = 0.1) -> Array:
	var out: Array = []
	if t1 <= t0:
		return out
	var prev := height(p, t0 - step)
	var cur := height(p, t0)
	var t := t0
	while t < t1:
		var nxt := height(p, t + step)
		var d1 := cur - prev
		var d2 := nxt - cur
		if d1 * d2 < 0.0:
			var den := prev - 2.0 * cur + nxt
			var off := 0.0 if absf(den) < 1e-12 else clampf(0.5 * (prev - nxt) / den, -0.5, 0.5)
			var tt := t + off * step
			out.append({"t": tt, "z": height(p, tt), "high": d1 > 0.0})
		prev = cur
		cur = nxt
		t += step
	return out


## Least-squares harmonic fit of a sea-level series (heights about any mean)
## to FIT_SOLVED, with FIT_INFER tied to its neighbour. `times` in hours since
## J2000; NAN heights are skipped. Returns {ok, mean, harcon (NOAA-shaped rows),
## rms (fit residual), n}. Needs ≥ 15 days for the diurnal / semidiurnal pairs
## it does solve.
static func fit(times: PackedFloat64Array, z: PackedFloat64Array) -> Dictionary:
	var names: Array = FIT_SOLVED
	var nu := 1 + 2 * names.size()
	var ata: Array = []
	var atb := PackedFloat64Array()
	atb.resize(nu)
	for i in nu:
		var row := PackedFloat64Array()
		row.resize(nu)
		ata.append(row)
	# Prepare the solved constituents plus the inferred ones (unit amplitude,
	# zero phase) to read their f and V+u.
	var all_names: Array = names.duplicate()
	for k in FIT_INFER:
		all_names.append(k)
	var rows: Array = []
	for nm in all_names:
		rows.append({"name": nm, "amplitude": 1.0, "phase_GMT": 0.0})
	var pp := prep(rows)
	var idx := {}
	var prows: Array = pp["rows"]
	for i in prows.size():
		idx[str((prows[i] as Dictionary)["name"])] = i
	var n := 0
	var col := PackedFloat64Array()
	col.resize(nu)
	for s in times.size():
		var zz := z[s]
		if is_nan(zz):
			continue
		var args := _args_at(pp, times[s])
		col[0] = 1.0
		for j in names.size():
			var nm: String = names[j]
			var fa: Vector2 = args[int(idx[nm])]
			# z = a·f cos(V+u) + b·f sin(V+u), with a = H cos κ, b = H sin κ.
			var cc := fa.x * cos(fa.y * DEG)
			var ss := fa.x * sin(fa.y * DEG)
			for inf_name in FIT_INFER:
				var inf: Array = FIT_INFER[inf_name]
				if str(inf[0]) == nm:
					var fb: Vector2 = args[int(idx[inf_name])]
					cc += float(inf[1]) * fb.x * cos(fb.y * DEG)
					ss += float(inf[1]) * fb.x * sin(fb.y * DEG)
			col[1 + 2 * j] = cc
			col[2 + 2 * j] = ss
		for a_i in nu:
			var ra: PackedFloat64Array = ata[a_i]
			var ca := col[a_i]
			for b_i in nu:
				ra[b_i] += ca * col[b_i]
			ata[a_i] = ra
			atb[a_i] += ca * zz
		n += 1
	if n < nu * 4:
		return {"ok": false, "reason": "too few samples (%d)" % n}
	var x := _solve(ata, atb)
	if x.is_empty():
		return {"ok": false, "reason": "the fit is singular"}
	var harcon: Array = []
	for j in names.size():
		var a := x[1 + 2 * j]
		var b := x[2 + 2 * j]
		var hh := sqrt(a * a + b * b)
		var kk := fposmod(atan2(b, a) / DEG, 360.0)
		harcon.append({"name": names[j], "amplitude": hh, "phase_GMT": kk,
			"speed": float(FIT_SPEEDS.get(names[j], 0.0))})
		for inf_name in FIT_INFER:
			var inf: Array = FIT_INFER[inf_name]
			if str(inf[0]) == str(names[j]):
				harcon.append({"name": inf_name, "amplitude": hh * float(inf[1]), "phase_GMT": kk,
					"speed": float(FIT_SPEEDS.get(inf_name, 0.0))})
	var fitted := prep(harcon)
	var se := 0.0
	for s in times.size():
		if is_nan(z[s]):
			continue
		var e := z[s] - (x[0] + height(fitted, times[s]))
		se += e * e
	return {"ok": true, "mean": x[0], "harcon": harcon, "rms": sqrt(se / float(n)), "n": n}


## Gauss–Jordan with partial pivoting; empty when singular.
static func _solve(a_in: Array, b_in: PackedFloat64Array) -> PackedFloat64Array:
	var n := b_in.size()
	var a: Array = []
	for r in a_in:
		a.append((r as PackedFloat64Array).duplicate())
	var b := b_in.duplicate()
	for c in n:
		var piv := c
		for r in range(c + 1, n):
			if absf((a[r] as PackedFloat64Array)[c]) > absf((a[piv] as PackedFloat64Array)[c]):
				piv = r
		if absf((a[piv] as PackedFloat64Array)[c]) < 1e-12:
			return PackedFloat64Array()
		if piv != c:
			var tmp = a[c]
			a[c] = a[piv]
			a[piv] = tmp
			var tb := b[c]
			b[c] = b[piv]
			b[piv] = tb
		var rc: PackedFloat64Array = a[c]
		var d := rc[c]
		for k in n:
			rc[k] /= d
		b[c] /= d
		a[c] = rc
		for r in n:
			if r == c:
				continue
			var rr: PackedFloat64Array = a[r]
			var m := rr[c]
			if m == 0.0:
				continue
			for k in n:
				rr[k] -= m * rc[k]
			b[r] -= m * b[c]
			a[r] = rr
	return b


## Spring / neap readout at t: the Moon's elongation from the Sun (0 = new,
## 180 = full) and its distance from perigee in degrees of anomaly.
static func moon_phase_info(t: float) -> Dictionary:
	var a := astro_args(t)
	var elong := fposmod(float(a["s"]) - float(a["h"]), 360.0)
	var anomaly := fposmod(float(a["s"]) - float(a["p"]), 360.0)
	var spring := cos(2.0 * elong * DEG)   # 1 at new and full moon, −1 at the quarters
	return {"elongation": elong, "anomaly": anomaly, "spring": spring}
