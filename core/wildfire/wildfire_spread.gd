class_name WildfireSpread
extends RefCounted
## How a wildfire spreads over slope, wind and fuel (F-048 slice 8a). Pure and thread safe: no
## Node access, no Dictionaries per cell. `solve` makes an ARRIVAL MAP, "the hour the fire got
## here" in hours since ignition; everything else (the front, what is burning, the area, the smoke)
## is the arrival hour against the clock, so it scrubs both ways and nothing is stored per frame.
##
## Method: minimum travel time (Finney 2002), a binary-heap Dijkstra over 16 neighbours on the land
## raster, the travel time of an edge integrated through the hourly weather rows, half in each
## cell's fuel. Head rates: grass Cheney, Gould & Catchpole 1998 (natural pasture); forest McArthur
## Mk5 (Noble, Bary & Gill 1980); both with McArthur's slope rule and an elliptical shape (Alexander
## 1985 for forest). Every number marked ESTIMATE is invented.
##
## The land is a Dictionary from WildfireLand: {n, half, cell, centre: Vector2, ign: Vector2,
## fuel: PackedByteArray, cover: PackedFloat32Array, height: PackedFloat32Array}. Cell (i, j) is at
## world x = centre.x - half + i cell, z = centre.y - half + j cell (x east, z south).

const NONE := 0
const GRASS := 1
const SHRUB := 2
const BROAD := 3
const CONIFER := 4
const NEVER := 1.0e9
## A cell with less continuity than this does not carry fire.
const CARRY_COVER := 0.15
## Fuel load t/ha for McArthur's Mk5 (conifer 18, broadleaf 9: ESTIMATE).
const W_T_HA := [0.0, 3.0, 15.0, 9.0, 18.0]
## Fuel consumed by the front, kg/m2 (Byram's w; ESTIMATE).
const CONSUME := [0.0, 0.3, 1.0, 0.9, 1.8]
## How long a cell stays alight while the weather lets nothing spread (rain, damp air), hours: past
## it the fire there is out (ESTIMATE). A slow creep against the wind does not count.
const HOLD_H := [0.0, 0.3, 1.0, 10.0, 10.0]
## Flaming and then smouldering, hours (ESTIMATE).
const FLAME_H := [0.0, 0.05, 0.2, 0.7, 0.7]
const SMOULDER_H := [0.0, 0.5, 4.0, 24.0, 24.0]
## Byram's heat of combustion, kJ/kg.
const HEAT_KJ := 18600.0
const BUCKET_H := 0.25
## Smoke: burning area (ha, forest equivalents) that makes it quite smoky, and plume length (ESTIMATE).
const SMOKE_Q_REF := 400.0
const SMOKE_L0_M := 1000.0
const SMOKE_L_PER_SQRT := 150.0

const DX := [1, 1, 0, -1, -1, -1, 0, 1, 2, 1, -1, -2, -2, -1, 1, 2]
const DY := [0, 1, 1, 1, 0, -1, -1, -1, 1, 2, 2, 1, -1, -2, -2, -1]

static var _slope_tab := PackedFloat32Array()


class Heap:
	var k := PackedFloat64Array()
	var v := PackedInt32Array()
	var n := 0
	var top := 0.0

	func push(key: float, val: int) -> void:
		if n >= k.size():
			var sz := maxi(64, n * 2)
			k.resize(sz)
			v.resize(sz)
		var i := n
		n += 1
		while i > 0:
			var p := (i - 1) >> 1
			if k[p] <= key:
				break
			k[i] = k[p]
			v[i] = v[p]
			i = p
		k[i] = key
		v[i] = val

	func pop() -> int:
		var rv := v[0]
		top = k[0]
		n -= 1
		if n > 0:
			var key := k[n]
			var val := v[n]
			var i := 0
			while true:
				var c := 2 * i + 1
				if c >= n:
					break
				if c + 1 < n and k[c + 1] < k[c]:
					c += 1
				if k[c] >= key:
					break
				k[i] = k[c]
				v[i] = v[c]
				i = c
			k[i] = key
			v[i] = val
		return rv


## --- the rate of spread -------------------------------------------------------

## Dead fine fuel moisture, percent (McArthur; floor 2 %).
static func moisture(temp_c: float, rh_pct: float) -> float:
	return maxf(2.0, 9.58 - 0.205 * temp_c + 0.138 * rh_pct)


## Grass head rate, km/h (Cheney, Gould & Catchpole 1998, natural pasture). U10 km/h, M percent.
static func grass_rate_kmh(u_kmh: float, m: float) -> float:
	var phi := 0.0
	if m < 12.0:
		phi = exp(-0.108 * m)
	elif u_kmh <= 10.0:
		phi = maxf(0.684 - 0.0342 * m, 0.0)
	else:
		phi = maxf(0.547 - 0.0228 * m, 0.0)
	var r := (0.054 + 0.269 * u_kmh) if u_kmh < 5.0 else (1.4 + 0.838 * pow(u_kmh - 5.0, 0.844))
	return r * phi


## Drought factor from the dryness slider: 7 at 1, 10 from 1.2 (ESTIMATE).
static func drought_factor(dryness: float) -> float:
	return clampf(7.0 + 15.0 * (dryness - 1.0), 1.0, 10.0)


## McArthur's forest fire danger F = 2 exp(-0.45 + 0.987 ln D - 0.0345 RH + 0.0338 T + 0.0234 U).
static func forest_f(d: float, temp_c: float, rh_pct: float, u_kmh: float) -> float:
	return 2.0 * exp(-0.45 + 0.987 * log(maxf(d, 0.1)) - 0.0345 * rh_pct + 0.0338 * temp_c + 0.0234 * u_kmh)


## Length to breadth: grass 1.1 U^0.464 (Forestry Canada 1992, U km/h); forest 1 + 8.729 (1 - exp(-0.030 U))^2.155
## (Alexander 1985). 1 to 6.
static func lb_grass(u_kmh: float) -> float:
	return clampf(1.1 * pow(maxf(u_kmh, 0.0), 0.464), 1.0, 6.0)


static func lb_forest(u_kmh: float) -> float:
	return clampf(1.0 + 8.729 * pow(1.0 - exp(-0.030 * maxf(u_kmh, 0.0)), 2.155), 1.0, 6.0)


static func eccentricity(lb: float) -> float:
	return sqrt(maxf(1.0 - 1.0 / (lb * lb), 0.0))


## Rate at `ang` rad off the wind, given the head rate and eccentricity: R (1 - e) / (1 - e cos t).
static func rate_at_angle(head: float, e: float, ang: float) -> float:
	return head * (1.0 - e) / (1.0 - e * cos(ang))


## Slope factor for rise over run `tan_s` in the direction of travel. Uphill McArthur 1967:
## exp(0.069 deg), 30 deg cap. Downhill: exp(-0.069 deg) kept within 0.5..1. (The literal
## Sharples ratio exp(-0.069 a) / (2 exp(-0.069 a) - 1) is above 1 for gentle slopes and negative past
## ~10 deg, so this simple form stands in for it: ESTIMATE.)
static func slope_factor(tan_s: float) -> float:
	var deg := minf(rad_to_deg(atan(absf(tan_s))), 30.0)
	if tan_s >= 0.0:
		return exp(0.069 * deg)
	return clampf(exp(-0.069 * deg), 0.5, 1.0)


static func _slope_table() -> PackedFloat32Array:
	if _slope_tab.is_empty():
		_slope_tab.resize(481)
		for i in 481:
			_slope_tab[i] = slope_factor(float(i) / 200.0 - 1.2)
	return _slope_tab


## The per-hour table, hour = hours since ignition: head rate and (1 - e) R per fuel (m/h), e per
## fuel, McArthur F, the unit vector the wind blows toward, its speed. No spread an hour with rain
## >= 0.5 mm or fuel moisture over 24 % (ESTIMATE).
static func hour_table(ev: Dictionary) -> Dictionary:
	var nh := int(ceilf(float(ev.get("hours", 24.0)))) + 1
	var dry := float(ev.get("dryness", 1.0))
	var d_f := drought_factor(dry)
	var r := PackedFloat64Array()
	var rm := PackedFloat64Array()
	var ee := PackedFloat64Array()
	var fv := PackedFloat64Array()
	var wx := PackedFloat64Array()
	var wy := PackedFloat64Array()
	var ums := PackedFloat64Array()
	r.resize(nh * 5)
	rm.resize(nh * 5)
	ee.resize(nh * 5)
	fv.resize(nh)
	wx.resize(nh)
	wy.resize(nh)
	ums.resize(nh)
	for h in nh:
		var row: Array = WildfireEvent.wx_row(ev, h)
		var u_ms := float(row[0])
		var u_kmh := u_ms * 3.6
		var t_c := float(row[2])
		var rh := float(row[3])
		var rain := float(row[4])
		var m := moisture(t_c, rh)
		var stop := rain >= 0.5 or m > 24.0
		var g := grass_rate_kmh(u_kmh, m) * dry
		var f := forest_f(d_f, t_c, rh, u_kmh)
		fv[h] = f
		var heads := [0.0, g, 0.6 * g, 0.0012 * f * W_T_HA[BROAD] * dry, 0.0012 * f * W_T_HA[CONIFER] * dry]
		var eg := eccentricity(lb_grass(u_kmh))
		var ef := eccentricity(lb_forest(u_kmh))
		var es := [0.0, eg, eg, ef, ef]
		for q in 5:
			var hm := 0.0 if stop else float(heads[q]) * 1000.0
			r[h * 5 + q] = hm
			ee[h * 5 + q] = float(es[q])
			rm[h * 5 + q] = hm * (1.0 - float(es[q]))
		var dw := WindMath.downwind_xz(float(row[1]))
		wx[h] = dw.x
		wy[h] = dw.y
		ums[h] = u_ms
	return {"nh": nh, "r": r, "rm": rm, "e": ee, "f": fv, "wx": wx, "wy": wy, "u_ms": ums}


static func _mix(i: int, seed_i: int) -> int:
	var h := (i * 2654435761 + seed_i * 40503 + 12345) & 0xFFFFFFFF
	h = h ^ (h >> 15)
	h = (h * 2246822519) & 0xFFFFFFFF
	h = h ^ (h >> 13)
	return h & 0x7FFFFFFF


## --- the solve ---------------------------------------------------------------

static func burnable(land: Dictionary) -> PackedByteArray:
	var fuel: PackedByteArray = land["fuel"]
	var cover: PackedFloat32Array = land["cover"]
	var out := PackedByteArray()
	out.resize(fuel.size())
	for i in fuel.size():
		out[i] = 1 if (fuel[i] > 0 and cover[i] >= CARRY_COVER) else 0
	return out


## The arrival map of `ev` over `land` (see the file header). opts: {site: Vector2 (for the site
## tables), spotting: bool (default true)}.
static func solve(ev: Dictionary, land: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var n: int = land["n"]
	var cell: float = land["cell"]
	var half: float = land["half"]
	var centre: Vector2 = land["centre"]
	var ign: Vector2 = land["ign"]
	var fuel: PackedByteArray = land["fuel"]
	var cover: PackedFloat32Array = land["cover"]
	var height: PackedFloat32Array = land["height"]
	var hours := float(ev.get("hours", 24.0))
	var seed_i := int(ev.get("seed", 1))
	var spotting := bool(opts.get("spotting", true))
	var tab := hour_table(ev)
	var nh: int = tab["nh"]
	var RM: PackedFloat64Array = tab["rm"]
	var RR: PackedFloat64Array = tab["r"]
	var E: PackedFloat64Array = tab["e"]
	var FV: PackedFloat64Array = tab["f"]
	var WX: PackedFloat64Array = tab["wx"]
	var WY: PackedFloat64Array = tab["wy"]
	var UMS: PackedFloat64Array = tab["u_ms"]
	var burn := burnable(land)
	var slope := _slope_table()
	var nn := n * n
	var tt := PackedFloat64Array()
	tt.resize(nn)
	tt.fill(NEVER)
	var rate := PackedFloat32Array()
	rate.resize(nn)
	var closed := PackedByteArray()
	closed.resize(nn)
	var heap := Heap.new()
	var x0 := centre.x - half
	var z0 := centre.y - half

	var dxs := PackedInt32Array(DX)
	var dys := PackedInt32Array(DY)
	var ux := PackedFloat64Array()
	var uy := PackedFloat64Array()
	var dist := PackedFloat64Array()
	var mid := PackedInt32Array()
	var m1x := PackedInt32Array()
	var m1y := PackedInt32Array()
	var m2x := PackedInt32Array()
	var m2y := PackedInt32Array()
	for k in 16:
		var dl := sqrt(float(dxs[k] * dxs[k] + dys[k] * dys[k]))
		ux.append(float(dxs[k]) / dl)
		uy.append(float(dys[k]) / dl)
		dist.append(dl)
		var md := 0
		var a1x := 0
		var a1y := 0
		var a2x := 0
		var a2y := 0
		if k >= 8:
			md = 2
			if absi(dxs[k]) == 2:
				a1x = dxs[k] / 2
				a2x = dxs[k] / 2
				a2y = dys[k]
			else:
				a1y = dys[k] / 2
				a2y = dys[k] / 2
				a2x = dxs[k]
		elif dxs[k] != 0 and dys[k] != 0:
			md = 1
			a1x = dxs[k]
			a2y = dys[k]
		mid.append(md)
		m1x.append(a1x)
		m1y.append(a1y)
		m2x.append(a2x)
		m2y.append(a2y)

	# Ignition: the burnable cell nearest the point (or a short line across the wind).
	var sources: Array = []
	var gi0 := clampi(int(roundf((ign.x - x0) / cell)), 0, n - 1)
	var gj0 := clampi(int(roundf((ign.y - z0) / cell)), 0, n - 1)
	var line_m := float(ev.get("line_m", 0.0))
	var steps := int(line_m / cell * 0.5) if line_m > 0.0 else 0
	for s in range(-steps, steps + 1):
		var px := ign.x - float(WY[0]) * float(s) * cell
		var pz := ign.y + float(WX[0]) * float(s) * cell
		var si := clampi(int(roundf((px - x0) / cell)), 0, n - 1)
		var sj := clampi(int(roundf((pz - z0) / cell)), 0, n - 1)
		var found := -1
		for rr in 5:
			for dj in range(-rr, rr + 1):
				for di in range(-rr, rr + 1):
					var ci := si + di
					var cj := sj + dj
					if ci >= 0 and ci < n and cj >= 0 and cj < n and burn[cj * n + ci] == 1:
						found = cj * n + ci
						break
				if found >= 0:
					break
			if found >= 0:
				break
		if found >= 0 and not sources.has(found):
			sources.append(found)
	for sidx: int in sources:
		tt[sidx] = 0.0
		heap.push(0.0, sidx)
	var spots := 0
	var tmax := 0.0

	while heap.n > 0:
		var i := heap.pop()
		var t := heap.top
		if closed[i] == 1 or t > tt[i] + 1.0e-12:
			continue
		closed[i] = 1
		var ci := i % n
		var cj := i / n
		var fa := int(fuel[i])
		var ca := cover[i]
		var hold: float = HOLD_H[fa]
		var hi := mini(int(t), nh - 1)
		tmax = maxf(tmax, t)
		if spotting and fa >= 3 and FV[hi] > 25.0:
			var hh := _mix(i, seed_i)
			if hh % 60 == 0 and UMS[hi] > 1.0:
				var rk := RR[hi * 5 + fa] / 1000.0
				var dk := rk * (4.17 - 0.033 * float(W_T_HA[fa])) - 0.36
				if dk > 0.0:
					var u2 := float((hh >> 8) & 1023) / 1023.0
					var sd := clampf(100.0 * dk * (0.3 + 0.7 * u2), 40.0, 800.0)
					var ja := (float((hh >> 18) & 1023) / 1023.0 - 0.5) * deg_to_rad(40.0)
					var bx := WX[hi] * cos(ja) - WY[hi] * sin(ja)
					var by := WX[hi] * sin(ja) + WY[hi] * cos(ja)
					var lx := x0 + float(ci) * cell + bx * sd
					var lz := z0 + float(cj) * cell + by * sd
					var li := int(roundf((lx - x0) / cell))
					var lj := int(roundf((lz - z0) / cell))
					if li >= 0 and li < n and lj >= 0 and lj < n:
						var lidx := lj * n + li
						var lt := t + sd / (0.5 * UMS[hi] * 3600.0) + 5.0 / 60.0
						if burn[lidx] == 1 and closed[lidx] == 0 and lt < tt[lidx] and lt <= hours:
							tt[lidx] = lt
							rate[lidx] = 0.3
							heap.push(lt, lidx)
							spots += 1
		for k in 16:
			var ni := ci + dxs[k]
			var nj := cj + dys[k]
			if ni < 0 or ni >= n or nj < 0 or nj >= n:
				continue
			var j := nj * n + ni
			if closed[j] == 1 or burn[j] == 0:
				continue
			var md := mid[k]
			if md == 1:
				if burn[cj * n + ni] == 0 and burn[nj * n + ci] == 0:
					continue
			elif md == 2:
				if burn[(cj + m1y[k]) * n + ci + m1x[k]] == 0 or burn[(cj + m2y[k]) * n + ci + m2x[k]] == 0:
					continue
			var d := dist[k] * cell
			var si := clampi(int((float(height[j] - height[i]) / d + 1.2) * 200.0 + 0.5), 0, 480)
			var s := float(slope[si])
			var fb := int(fuel[j])
			var cb := cover[j]
			var tcur := t
			var rem := 1.0
			var idle := 0.0
			var ok := true
			var kx := ux[k]
			var ky := uy[k]
			while true:
				var h := int(tcur)
				if h >= nh:
					ok = false
					break
				var ia := h * 5 + fa
				var ib := h * 5 + fb
				var ra := RM[ia]
				var rb := RM[ib]
				if ra <= 0.0 or rb <= 0.0:
					idle += float(h + 1) - tcur
					if idle > hold:
						ok = false
						break
					tcur = float(h + 1)
					continue
				var cs := kx * WX[h] + ky * WY[h]
				ra = ra * ca / (1.0 - E[ia] * cs)
				rb = rb * cb / (1.0 - E[ib] * cs)
				var unit := 0.5 * d / s * (1.0 / ra + 1.0 / rb)
				var avail := float(h + 1) - tcur
				var need := unit * rem
				if need <= avail:
					tcur += need
					break
				rem -= avail / unit
				tcur = float(h + 1)
			if not ok:
				continue
			var dtv := tcur - t
			if tcur > hours:
				continue
			if tcur < tt[j]:
				tt[j] = tcur
				rate[j] = float(d / maxf(dtv, 1.0e-9) / 1000.0)
				heap.push(tcur, j)

	var arrival := PackedFloat32Array()
	arrival.resize(nn)
	var burned := 0
	var last_h := 0.0
	for i in nn:
		var a := tt[i]
		if a >= NEVER:
			arrival[i] = NEVER
		else:
			arrival[i] = a
			burned += 1
			last_h = maxf(last_h, a)
	var times := PackedFloat32Array()
	times.resize(burned)
	var q := 0
	for i in nn:
		if arrival[i] < NEVER:
			times[q] = arrival[i]
			q += 1
	times.sort()
	var map := {"n": n, "half": half, "cell": cell, "centre": centre, "ign": ign,
		"arrival": arrival, "rate": rate, "fuel": fuel, "cover": cover, "burned_n": burned,
		"last_h": last_h, "times": times, "ignite_h": float(ev.get("ignite_h", 0.0)),
		"hours": hours, "spots": spots}
	_tables(map, ev, opts.get("site", centre))
	return map


## The tables that make the smoke and the front near the site cheap: per 15 min bucket, the
## burning area (ha, forest equivalents: flaming heavy, smouldering light) with its centroid, and
## the nearest burning cell to the site. Also the site's own arrival and the closest burnt cell.
static func _tables(map: Dictionary, ev: Dictionary, site: Vector2) -> void:
	var n: int = map["n"]
	var cell: float = map["cell"]
	var centre: Vector2 = map["centre"]
	var x0 := centre.x - float(map["half"])
	var z0 := centre.y - float(map["half"])
	var arrival: PackedFloat32Array = map["arrival"]
	var fuel: PackedByteArray = map["fuel"]
	var nb := int((float(map["last_h"]) + 27.0) / BUCKET_H) + 3
	var dq := PackedFloat64Array()
	var dx_ := PackedFloat64Array()
	var dz_ := PackedFloat64Array()
	dq.resize(nb + 1)
	dx_.resize(nb + 1)
	dz_.resize(nb + 1)
	var near_m := PackedFloat32Array()
	near_m.resize(nb)
	near_m.fill(INF)
	var area_ha := cell * cell / 10000.0
	var closest := INF
	var closest_at := Vector2.ZERO
	var site_arr := NAN
	var site_idx := -1
	var gi := int(roundf((site.x - x0) / cell))
	var gj := int(roundf((site.y - z0) / cell))
	for j in n:
		for i in n:
			var idx := j * n + i
			var a := float(arrival[idx])
			if a >= NEVER:
				continue
			var f := int(fuel[idx])
			var px := x0 + float(i) * cell
			var pz := z0 + float(j) * cell
			var dsite := Vector2(px - site.x, pz - site.y).length()
			if dsite < closest:
				closest = dsite
				closest_at = Vector2(px, pz)
			if absi(i - gi) <= 2 and absi(j - gj) <= 2:
				if is_nan(site_arr) or a < site_arr:
					site_arr = a
					site_idx = idx
			var flame: float = FLAME_H[f]
			var smo: float = SMOULDER_H[f]
			var w := area_ha * float(CONSUME[f]) / 0.9
			var heavy := minf(2.0, flame + smo)
			var k0 := int(a / BUCKET_H)
			var k1 := mini(int((a + heavy) / BUCKET_H), nb - 1)
			dq[k0] += w
			dq[k1 + 1] -= w
			dx_[k0] += w * px
			dx_[k1 + 1] -= w * px
			dz_[k0] += w * pz
			dz_[k1 + 1] -= w * pz
			if flame + smo > heavy:
				var k2 := mini(int((a + flame + smo) / BUCKET_H), nb - 1)
				var wl := 0.15 * w
				dq[k1 + 1] += wl
				dq[k2 + 1] -= wl
				dx_[k1 + 1] += wl * px
				dx_[k2 + 1] -= wl * px
				dz_[k1 + 1] += wl * pz
				dz_[k2 + 1] -= wl * pz
			var kn := mini(int((a + maxf(1.0, flame)) / BUCKET_H), nb - 1)
			for k in range(k0, kn + 1):
				if dsite < near_m[k]:
					near_m[k] = dsite
	var sq := PackedFloat32Array()
	var sx := PackedFloat32Array()
	var sz := PackedFloat32Array()
	sq.resize(nb)
	sx.resize(nb)
	sz.resize(nb)
	var cq := 0.0
	var cx := 0.0
	var cz := 0.0
	for k in nb:
		cq += dq[k]
		cx += dx_[k]
		cz += dz_[k]
		sq[k] = maxf(cq, 0.0)
		sx[k] = cx / cq if cq > 1.0e-6 else 0.0
		sz[k] = cz / cq if cq > 1.0e-6 else 0.0
	map["site"] = site
	map["src_q"] = sq
	map["src_x"] = sx
	map["src_z"] = sz
	map["near_m"] = near_m
	map["site_arrival"] = site_arr
	map["site_flame_m"] = 0.0
	map["site_rate_kmh"] = 0.0
	if site_idx >= 0:
		var rt := float((map["rate"] as PackedFloat32Array)[site_idx])
		map["site_rate_kmh"] = rt
		map["site_flame_m"] = flame_length_m(int(fuel[site_idx]), float((map["cover"] as PackedFloat32Array)[site_idx]), rt)
	map["closest_m"] = closest
	map["closest_at"] = closest_at


## --- queries (all pure in the map and the clock) -------------------------------

static func cell_index(map: Dictionary, x: float, z: float) -> int:
	var n: int = map["n"]
	var cell: float = map["cell"]
	var c: Vector2 = map["centre"]
	var half: float = map["half"]
	var i := int(roundf((x - (c.x - half)) / cell))
	var j := int(roundf((z - (c.y - half)) / cell))
	if i < 0 or i >= n or j < 0 or j >= n:
		return -1
	return j * n + i


## The point's state at `abs_h`: {arrived, since_h, arrive_abs_h, flame_m,
## phase: "unburnt" | "flaming" | "smouldering" | "burnt"}.
static func state_at(map: Dictionary, x: float, z: float, abs_h: float, _ev: Dictionary = {}) -> Dictionary:
	var out := {"arrived": false, "since_h": 0.0, "arrive_abs_h": NAN, "flame_m": 0.0, "phase": "unburnt"}
	var idx := cell_index(map, x, z)
	if idx < 0:
		return out
	var a := float((map["arrival"] as PackedFloat32Array)[idx])
	if a >= NEVER:
		return out
	var ign_h: float = map["ignite_h"]
	out["arrive_abs_h"] = ign_h + a
	var t := abs_h - ign_h
	if t < a:
		return out
	out["arrived"] = true
	out["since_h"] = t - a
	var f := int((map["fuel"] as PackedByteArray)[idx])
	var since := t - a
	if since < float(FLAME_H[f]):
		out["phase"] = "flaming"
		out["flame_m"] = flame_length_m(f, float((map["cover"] as PackedFloat32Array)[idx]),
			float((map["rate"] as PackedFloat32Array)[idx]))
	elif since < float(FLAME_H[f]) + float(SMOULDER_H[f]):
		out["phase"] = "smouldering"
	else:
		out["phase"] = "burnt"
	return out


## Byram 1959: I = H w r (kW/m), flame length 0.0775 I^0.46 m. `rate_kmh` the front's rate.
static func flame_length_m(f: int, cover: float, rate_kmh: float) -> float:
	var i_kw := HEAT_KJ * float(CONSUME[f]) * cover * (rate_kmh / 3.6)
	return 0.0775 * pow(maxf(i_kw, 0.0), 0.46)


## Hectares burnt `h` hours after ignition (a binary search over the sorted arrival hours).
static func area_ha(map: Dictionary, h: float) -> float:
	var times: PackedFloat32Array = map["times"]
	var lo := 0
	var hi := times.size()
	while lo < hi:
		var m := (lo + hi) >> 1
		if float(times[m]) <= h:
			lo = m + 1
		else:
			hi = m
	var cell: float = map["cell"]
	return float(lo) * cell * cell / 10000.0


static func area_ha_abs(map: Dictionary, abs_h: float) -> float:
	return area_ha(map, abs_h - float(map["ignite_h"]))


## Metres from (x, z) to the nearest cell that arrived within the last hour or is flaming at `abs_h`
## (INF when none within `radius_m`). A scan of the cells round the point.
static func nearest_front_m(map: Dictionary, x: float, z: float, abs_h: float, radius_m: float = 2500.0) -> float:
	var n: int = map["n"]
	var cell: float = map["cell"]
	var c: Vector2 = map["centre"]
	var half: float = map["half"]
	var arrival: PackedFloat32Array = map["arrival"]
	var fuel: PackedByteArray = map["fuel"]
	var t := abs_h - float(map["ignite_h"])
	var x0 := c.x - half
	var z0 := c.y - half
	var r := int(ceilf(radius_m / cell))
	var ci := int(roundf((x - x0) / cell))
	var cj := int(roundf((z - z0) / cell))
	var best := INF
	for j in range(maxi(cj - r, 0), mini(cj + r, n - 1) + 1):
		for i in range(maxi(ci - r, 0), mini(ci + r, n - 1) + 1):
			var a := float(arrival[j * n + i])
			if a >= NEVER or a > t:
				continue
			if t - a > maxf(1.0, float(FLAME_H[int(fuel[j * n + i])])):
				continue
			var d := Vector2(x0 + float(i) * cell - x, z0 + float(j) * cell - z).length()
			best = minf(best, d)
	return best if best <= radius_m else INF


## The nearest burning cell to the SITE the solve was made for (INF when nothing burns now).
static func near_front_site_m(map: Dictionary, abs_h: float) -> float:
	var t := abs_h - float(map["ignite_h"])
	if t < 0.0:
		return INF
	var near_m: PackedFloat32Array = map["near_m"]
	var k := int(t / BUCKET_H)
	if k >= near_m.size():
		return INF
	return float(near_m[k])


## The burning source at `abs_h` (ha, forest equivalents), interpolated.
static func source_q(map: Dictionary, abs_h: float) -> float:
	var t := abs_h - float(map["ignite_h"])
	if t < 0.0:
		return 0.0
	var sq: PackedFloat32Array = map["src_q"]
	var kf := t / BUCKET_H
	var k0 := int(kf)
	if k0 >= sq.size() - 1:
		return 0.0
	return lerpf(float(sq[k0]), float(sq[k0 + 1]), kf - float(k0))


## Smoke 0..1 at a point: the burning area of the last 2 h as a source, seen through the distance and
## how far the point is downwind (a plume about +-20 deg wide, widening with distance, some smoke all
## round within 1 km). ESTIMATE; smooth, and rises with the burning area.
static func smoke_at(map: Dictionary, ev: Dictionary, x: float, z: float, abs_h: float) -> float:
	var t := abs_h - float(map["ignite_h"])
	if t <= 0.0:
		return 0.0
	var q := source_q(map, abs_h)
	if q <= 1.0e-4:
		return 0.0
	var kc := mini(int(t / BUCKET_H + 0.5), (map["src_x"] as PackedFloat32Array).size() - 1)
	var cx := float((map["src_x"] as PackedFloat32Array)[kc])
	var cz := float((map["src_z"] as PackedFloat32Array)[kc])
	var a := 1.0 - exp(-q / SMOKE_Q_REF)
	var l_m := SMOKE_L0_M + SMOKE_L_PER_SQRT * sqrt(q)
	var dv := Vector2(x - cx, z - cz)
	var d := dv.length()
	var fd := exp(-d / l_m)
	var plume := 1.0
	if d > 1.0:
		var w := WindMath.downwind_xz(float(WildfireEvent.wx_row(ev, int(t))[1]))
		var phi := acos(clampf(dv.dot(w) / d, -1.0, 1.0))
		var sigma := deg_to_rad(20.0 + 15.0 * minf(d / l_m, 2.0))
		plume = exp(-pow(phi / sigma, 2.0))
	var near := clampf(1.0 - d / 1000.0, 0.0, 1.0)
	return clampf(a * fd * (0.15 + 0.85 * maxf(plume, near)), 0.0, 1.0)
