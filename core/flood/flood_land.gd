class_name FloodLand
extends RefCounted
## The land under a flood (F-048 slice 9): HAND, the Height Above the Nearest Drainage (Nobre et al.
## 2011, "Height Above the Nearest Drainage - a hydrologically relevant new terrain model"). Every cell
## of the drainage grid (FlowRouting) drains to a channel cell; its HAND is its ground height over that
## channel's bed. A flood then is a depth map: the stage of the stream a cell drains to, minus its
## HAND. It is NOT hydrodynamics: no momentum, no storage, no overland route in time, nothing that
## says which way water runs once it is out of the channel. It is what flood-mapping tools use
## (NOAA's OWP HAND-FIM) for a reason: it is cheap, it scrubs, and it is right to a few decimetres in
## a valley.
##
## Pure and worker safe. Arrays are plain Packed arrays; the result is a Dictionary:
##   n, cell, half, ground (m), ch (1 = channel cell), tc (the channel cell a cell drains to, -1 none),
##   hand (m, HAND_CAP where none: the highest ground on a cell's way to its channel, so a hollow or the
##   land behind a bank floods only once the water is over the lowest rim), gate (world Y: the level the
##   water has to pass to get in), cdat (a channel cell's bed, see _beds), dat (the bed a cell takes: its
##   channel's, a little blurred), cdir (the way a channel cell runs, unit x z), seg (a channel cell's segment, else -1),
##   ca / cb / cw (a cell's segment, the other segment its stage blends with, and the blend 0..0.5),
##   segments: s_len, s_slope, s_acc (catchment m2), s_down, s_upmain, s_main (1 = the river),
##   s_head (distance from the head of the network to the segment's start, m), s_d0, s_d1 (bed at its two
##   ends), rating tables (RATE_N + 1 stages 0..HAND_CAP): rate_q (m3/s), rate_a (m2), rate_w (m), rate_n (cells
##   with a HAND under the stage),
##   cand (the cells with hand < HAND_CAP and a channel), river_mapped (a mapped river was found).
##
## Every constant marked ESTIMATE is a judgement, not a measurement.

const HAND_CAP := 10.0
const RATE_STEP_M := 0.25
const RATE_N := 40
## Smallest catchment that is a channel (ESTIMATE; the water network's own default is 10 ha too).
const MIN_CATCH_M2 := 100000.0
## A segment is cut after this many cells so a long river has a stage that follows its length.
const MAX_SEG_CELLS := 30
## Manning's n of a flood plain: grass, crops, light brush (Chow 1959 ranges 0.03 to 0.10; ESTIMATE).
const MANNING_N := 0.06
const MIN_SLOPE := 0.0005
## Narrowest a channel is, m: a one-cell channel still carries water.
const MIN_WIDTH_M := 2.0
const BLUR_TOL_M := 0.75
## How far the mapped streams are cut into the ground to find which way the land drains (m). The water
## network's own grid cuts 4 m: not enough where the height map has missed a stream's way out of its
## valley, which then filled like a bath with ruler-straight channels across it.
const CUT_M := 40.0
## Half the window (cells) of the running median along a channel: a road bank or a hole in the height
## map narrower than this does not move the bed.
const MEDIAN_HALF := 4
## Cells downstream a channel's direction is taken over.
const DIR_CELLS := 6
const BLUR_HAND_M := 6.0

const D8_LEN := [1.0, 1.41421356, 1.0, 1.41421356, 1.0, 1.41421356, 1.0, 1.41421356]


## The ground heights on the drainage grid's cell centres, read through `sampler` (a
## WaterGroundSampler: the edited surface, structures as roofs). Worker safe.
static func sample_ground(sampler: Object, drain: Dictionary) -> PackedFloat32Array:
	var n: int = drain["n"]
	var cell: float = drain["cell_m"]
	var half: float = drain["half_m"]
	var g := PackedFloat32Array()
	g.resize(n * n)
	for r in n:
		var z := -half + float(r) * cell
		for c in n:
			g[r * n + c] = float(sampler.call("surface_at", -half + float(c) * cell, z))
	return g


## The drainage of the land with its mapped streams really cut in: {n, cell_m, half_m, recv, acc, order}.
static func drain_cut(ground: PackedFloat32Array, mapped: Dictionary, n: int, cell: float, half: float) -> Dictionary:
	var h := ground.duplicate()
	var all: PackedByteArray = mapped.get("all", PackedByteArray())
	if all.size() == h.size():
		for i in h.size():
			if all[i] == 1:
				h[i] -= CUT_M
	var fl := FlowRouting.priority_flood(h, n)
	var recv := FlowRouting.d8_receivers(fl["filled"], n)
	return {"n": n, "cell_m": cell, "half_m": half, "recv": recv, "order": fl["order"],
		"acc": FlowRouting.accumulate(recv, fl["order"])}


## Marks the cells a set of mapped lines pass through. lines = [{pts: PackedVector2Array, river: bool}];
## returns {all: PackedByteArray, river: PackedByteArray}.
static func rasterize(lines: Array, areas: Array, n: int, cell: float, half: float) -> Dictionary:
	var all := PackedByteArray()
	all.resize(n * n)
	var rv := PackedByteArray()
	rv.resize(n * n)
	for l_v in lines:
		var l: Dictionary = l_v
		var pts: PackedVector2Array = l["pts"]
		var is_river := bool(l.get("river", false))
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var steps := maxi(int(ceil(a.distance_to(b) / (cell * 0.5))), 1)
			for k in steps + 1:
				var p := a.lerp(b, float(k) / float(steps))
				var c := int(round((p.x + half) / cell))
				var r := int(round((p.y + half) / cell))
				if c < 0 or r < 0 or c >= n or r >= n:
					continue
				all[r * n + c] = 1
				if is_river:
					rv[r * n + c] = 1
	# A drawn river area only says which channel cells are the river, never makes new ones.
	for poly_v in areas:
		var poly: PackedVector2Array = poly_v
		if poly.size() < 3:
			continue
		var lo := poly[0]
		var hi := poly[0]
		for p in poly:
			lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
			hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
		var c0 := maxi(int(floor((lo.x + half) / cell)), 0)
		var c1 := mini(int(ceil((hi.x + half) / cell)), n - 1)
		var r0 := maxi(int(floor((lo.y + half) / cell)), 0)
		var r1 := mini(int(ceil((hi.y + half) / cell)), n - 1)
		for r in range(r0, r1 + 1):
			for c in range(c0, c1 + 1):
				if Geometry2D.is_point_in_polygon(Vector2(-half + float(c) * cell, -half + float(r) * cell), poly):
					rv[r * n + c] = 1
	return {"all": all, "river": rv}


## Everything in the header, from the drainage grid and the ground. opts: min_catch_m2, max_seg_cells,
## mapped {all, river} (rasterize), manning_n.
static func build(drain: Dictionary, ground: PackedFloat32Array, opts: Dictionary = {}) -> Dictionary:
	var n: int = drain["n"]
	var cell: float = drain["cell_m"]
	var half: float = drain["half_m"]
	var recv: PackedInt32Array = drain["recv"]
	var acc: PackedFloat32Array = drain["acc"]
	var order: PackedInt32Array = drain["order"]
	var total := n * n
	var min_cells := float(opts.get("min_catch_m2", MIN_CATCH_M2)) / (cell * cell)
	var max_seg := int(opts.get("max_seg_cells", MAX_SEG_CELLS))
	var mapped: Dictionary = opts.get("mapped", {})
	var m_all: PackedByteArray = mapped.get("all", PackedByteArray())
	var m_riv: PackedByteArray = mapped.get("river", PackedByteArray())
	var has_map := m_all.size() == total
	var manning := float(opts.get("manning_n", MANNING_N))

	var ch := PackedByteArray()
	ch.resize(total)
	var cdat := PackedFloat32Array()
	cdat.resize(total)
	for i in total:
		if acc[i] >= min_cells or (has_map and m_all[i] == 1):
			ch[i] = 1
	_beds(ch, cdat, ground, recv, acc, order)

	# Channels, top to bottom: the bed made monotone, the segments, the distance from the head.
	var nup := PackedInt32Array()
	nup.resize(total)
	var up_one := PackedInt32Array()
	up_one.resize(total)
	var cseg := PackedInt32Array()
	cseg.resize(total)
	cseg.fill(-1)
	var clen := PackedFloat32Array()
	clen.resize(total)
	var dhead := PackedFloat32Array()
	dhead.resize(total)
	var s_first := PackedInt32Array()
	var s_last := PackedInt32Array()
	var s_cells := PackedInt32Array()
	var s_len := PackedFloat32Array()
	var s_head := PackedFloat32Array()
	var s_riv := PackedInt32Array()
	var k := order.size() - 1
	while k >= 0:
		var i := order[k]
		k -= 1
		if ch[i] == 0:
			continue
		var r := recv[i]
		var seg := -1
		if nup[i] == 1:
			var u := up_one[i]
			var su := cseg[u]
			if s_cells[su] < max_seg:
				seg = su
		var step := cell
		if r >= 0:
			var dc := absi((r % n) - (i % n))
			var dr := absi((r / n) - (i / n))
			step = cell * (1.41421356 if dc + dr == 2 else 1.0)
		if seg < 0:
			seg = s_first.size()
			s_first.append(i)
			s_last.append(i)
			s_cells.append(1)
			s_len.append(0.0)
			s_head.append(dhead[i])
			s_riv.append(0)
			clen[i] = 0.0
		else:
			var u2 := up_one[i]
			# The distance runs from the segment's first cell along its cells.
			clen[i] = clen[u2] + _step_between(u2, i, n, cell)
			s_last[seg] = i
			s_cells[seg] += 1
		cseg[i] = seg
		s_len[seg] = clen[i] + step
		if has_map and m_riv[i] == 1:
			s_riv[seg] += 1
		if r >= 0 and ch[r] == 1:
			nup[r] += 1
			up_one[r] = i
			dhead[r] = maxf(dhead[r], dhead[i] + step)

	var ns := s_first.size()
	var s_acc := PackedFloat32Array()
	var s_slope := PackedFloat32Array()
	var s_down := PackedInt32Array()
	var s_d0 := PackedFloat32Array()
	var s_d1 := PackedFloat32Array()
	s_acc.resize(ns)
	s_slope.resize(ns)
	s_down.resize(ns)
	s_d0.resize(ns)
	s_d1.resize(ns)
	var s_upmain := PackedInt32Array()
	s_upmain.resize(ns)
	s_upmain.fill(-1)
	var up_best := PackedFloat32Array()
	up_best.resize(ns)
	for s in ns:
		var f := s_first[s]
		var l := s_last[s]
		s_acc[s] = acc[l] * cell * cell
		s_d0[s] = cdat[f]
		s_d1[s] = cdat[l]
		s_len[s] = maxf(s_len[s], cell)
		s_slope[s] = maxf((cdat[f] - cdat[l]) / s_len[s], MIN_SLOPE)
		var rr := recv[l]
		s_down[s] = cseg[rr] if (rr >= 0 and ch[rr] == 1) else -1
	for s in ns:
		var d := s_down[s]
		if d >= 0 and s_acc[s] > up_best[d]:
			up_best[d] = s_acc[s]
			s_upmain[d] = s

	# Which segments are the river: a mapped one (half its cells on a mapped river), else the biggest
	# catchment and the chain of biggest tributaries above it.
	var s_main := PackedByteArray()
	s_main.resize(ns)
	var river_mapped := false
	for s in ns:
		if s_riv[s] * 2 >= s_cells[s] and s_riv[s] > 0:
			s_main[s] = 1
			river_mapped = true
	if not river_mapped and ns > 0:
		var best := 0
		for s in ns:
			if s_acc[s] > s_acc[best]:
				best = s
		var cur := best
		while cur >= 0 and s_main[cur] == 0:
			s_main[cur] = 1
			cur = s_upmain[cur]

	# Every cell's channel and HAND, low to high.
	var tc := PackedInt32Array()
	tc.resize(total)
	tc.fill(-1)
	var hand := PackedFloat32Array()
	hand.resize(total)
	hand.fill(HAND_CAP)
	for kk in order.size():
		var i2 := order[kk]
		if ch[i2] == 1:
			tc[i2] = i2
			hand[i2] = 0.0
			continue
		var r2 := recv[i2]
		if r2 >= 0 and tc[r2] >= 0:
			var t2 := tc[r2]
			tc[i2] = t2
			hand[i2] = clampf(maxf(ground[i2] - cdat[t2], hand[r2]), 0.0, HAND_CAP)

	# Rating curves from the HAND histogram of each segment (Zheng et al. 2018, JAWRA 54).
	var nb := RATE_N
	var hcnt := PackedFloat32Array()
	hcnt.resize(ns * nb)
	var hsum := PackedFloat32Array()
	hsum.resize(ns * nb)
	var cand := PackedInt32Array()
	for i3 in total:
		var t3 := tc[i3]
		if t3 < 0:
			continue
		var h3 := hand[i3]
		if h3 >= HAND_CAP:
			continue
		cand.append(i3)
		var b := mini(int(h3 / RATE_STEP_M), nb - 1)
		var si := cseg[t3] * nb + b
		hcnt[si] += 1.0
		hsum[si] += h3
	var rate_q := PackedFloat32Array()
	var rate_a := PackedFloat32Array()
	var rate_w := PackedFloat32Array()
	var rate_n := PackedFloat32Array()
	rate_n.resize(ns * (nb + 1))
	rate_q.resize(ns * (nb + 1))
	rate_a.resize(ns * (nb + 1))
	rate_w.resize(ns * (nb + 1))
	var cell2 := cell * cell
	for s in ns:
		var cn := 0.0
		var cs := 0.0
		var qmax := 0.0
		var l_s: float = s_len[s]
		var sq: float = sqrt(s_slope[s])
		for kb in range(1, nb + 1):
			cn += hcnt[s * nb + kb - 1]
			cs += hsum[s * nb + kb - 1]
			var y := float(kb) * RATE_STEP_M
			var vol := cell2 * (y * cn - cs)
			var a := vol / l_s
			var w := maxf(cn * cell2 / l_s, MIN_WIDTH_M)
			var rad := a / (w + 2.0 * y)
			var q := (1.0 / manning) * a * pow(rad, 2.0 / 3.0) * sq
			qmax = maxf(qmax, q)
			rate_q[s * (nb + 1) + kb] = qmax
			rate_a[s * (nb + 1) + kb] = a
			rate_w[s * (nb + 1) + kb] = w
			rate_n[s * (nb + 1) + kb] = cn

	# What a cell takes: its channel's bed, a little blurred over the flood plain, and the two
	# segments its stage blends between (stage is known at a segment's middle).
	var dat := PackedFloat32Array()
	dat.resize(total)
	var gate := PackedFloat32Array()
	gate.resize(total)
	for i4 in cand:
		dat[i4] = cdat[tc[i4]]
		gate[i4] = dat[i4] + hand[i4]
	var cdir := PackedVector2Array()
	cdir.resize(total)
	for i7 in total:
		if ch[i7] == 0:
			continue
		var e := i7
		for _s in DIR_CELLS:
			if recv[e] < 0:
				break
			e = recv[e]
		var dv := Vector2(float(e % n - i7 % n), float(e / n - i7 / n))
		cdir[i7] = dv.normalized() if dv.length() > 0.0 else Vector2(1.0, 0.0)
	var dat2 := dat.duplicate()
	for i5 in cand:
		if ch[i5] == 1 or hand[i5] > BLUR_HAND_M:
			continue
		var c := i5 % n
		var r5 := i5 / n
		var sum := 0.0
		var cnt := 0.0
		for dr in range(-1, 2):
			var rr2 := r5 + dr
			if rr2 < 0 or rr2 >= n:
				continue
			for dc in range(-1, 2):
				var cc := c + dc
				if cc < 0 or cc >= n:
					continue
				var j := rr2 * n + cc
				if tc[j] >= 0 and hand[j] <= BLUR_HAND_M and absf(dat[j] - dat[i5]) < BLUR_TOL_M:
					sum += dat[j]
					cnt += 1.0
		dat2[i5] = sum / cnt
	dat = dat2

	var ca := PackedInt32Array()
	ca.resize(total)
	ca.fill(-1)
	var cb := PackedInt32Array()
	cb.resize(total)
	cb.fill(-1)
	var cw := PackedFloat32Array()
	cw.resize(total)
	for i6 in cand:
		var t6 := tc[i6]
		var s6 := cseg[t6]
		var p := clampf(clen[t6] / s_len[s6], 0.0, 1.0)
		ca[i6] = s6
		var other := -1
		var w6 := 0.0
		if p >= 0.5:
			other = s_down[s6]
			w6 = p - 0.5
		else:
			other = s_upmain[s6]
			w6 = 0.5 - p
		if other < 0:
			other = s6
			w6 = 0.0
		cb[i6] = other
		cw[i6] = w6

	return {"n": n, "cell": cell, "half": half, "ground": ground, "ch": ch, "tc": tc, "hand": hand,
		"cdat": cdat, "dat": dat, "gate": gate, "cdir": cdir, "seg": cseg, "clen": clen, "ca": ca, "cb": cb, "cw": cw,
		"ns": ns, "s_len": s_len, "s_slope": s_slope, "s_acc": s_acc, "s_down": s_down, "s_upmain": s_upmain,
		"s_main": s_main, "s_head": s_head, "s_d0": s_d0, "s_d1": s_d1, "s_cells": s_cells,
		"rate_q": rate_q, "rate_a": rate_a, "rate_w": rate_w, "rate_n": rate_n, "cand": cand, "river_mapped": river_mapped,
		"manning_n": manning}


## The beds of the channels: never rising downstream, and neither dragged down by a hole in the height
## map nor lifted by a road bank across the valley. Each channel line (the mouth upstream along the
## biggest feeder, then every side stream from where it joins) is a running median, then the closest
## non-falling fit going upstream (pool adjacent violators, Barlow et al. 1972), never under the bed of
## what it runs into.
static func _beds(ch: PackedByteArray, cdat: PackedFloat32Array, ground: PackedFloat32Array, recv: PackedInt32Array,
		acc: PackedFloat32Array, order: PackedInt32Array) -> void:
	var up := PackedInt32Array()
	up.resize(ch.size())
	up.fill(-1)
	for i in order:
		var r := recv[i]
		if ch[i] == 1 and r >= 0 and ch[r] == 1 and (up[r] < 0 or acc[i] > acc[up[r]]):
			up[r] = i
	# Lowest first, so what a line runs into is done before it.
	for i in order:
		if ch[i] == 0:
			continue
		var r2 := recv[i]
		var joins := r2 >= 0 and ch[r2] == 1
		if joins and up[r2] == i:
			continue
		var path := PackedInt32Array()
		var c := i
		while c >= 0:
			path.append(c)
			c = up[c]
		var fit := fit_bed(path, ground)
		var floor_y := cdat[r2] if joins else -INF
		for k in path.size():
			cdat[path[k]] = maxf(fit[k], floor_y)


## The bed along a line of cells from its mouth upstream.
static func fit_bed(path: PackedInt32Array, ground: PackedFloat32Array) -> PackedFloat32Array:
	var m := path.size()
	var med := PackedFloat32Array()
	med.resize(m)
	for k in m:
		var w := mini(MEDIAN_HALF, mini(k, m - 1 - k))
		var win := PackedFloat32Array()
		for j in range(k - w, k + w + 1):
			win.append(ground[path[j]])
		win.sort()
		med[k] = win[w]
	var bs := PackedFloat64Array()
	var bn := PackedInt32Array()
	for k in m:
		bs.append(med[k])
		bn.append(1)
		while bn.size() > 1:
			var z := bn.size() - 1
			if bs[z] / float(bn[z]) >= bs[z - 1] / float(bn[z - 1]):
				break
			bs[z - 1] += bs[z]
			bn[z - 1] += bn[z]
			bs.remove_at(z)
			bn.remove_at(z)
	var out := PackedFloat32Array()
	out.resize(m)
	var o := 0
	for z in bn.size():
		for _j in bn[z]:
			out[o] = bs[z] / float(bn[z])
			o += 1
	return out


static func _step_between(a: int, b: int, n: int, cell: float) -> float:
	var dc := absi((a % n) - (b % n))
	var dr := absi((a / n) - (b / n))
	return cell * (1.41421356 if dc + dr == 2 else 1.0)


## The grid cell under a world point, or -1.
static func cell_at(land: Dictionary, x: float, z: float) -> int:
	var n: int = land["n"]
	var cell: float = land["cell"]
	var half: float = land["half"]
	var c := int(round((x + half) / cell))
	var r := int(round((z + half) / cell))
	if c < 0 or r < 0 or c >= n or r >= n:
		return -1
	return r * n + c


## The stage (m over the bed) at which a segment carries `q` m3/s, from its rating curve; HAND_CAP
## when the curve never gets there.
static func stage_for_q(land: Dictionary, s: int, q: float) -> float:
	if s < 0 or not is_finite(q) or q <= 0.0:
		return 0.0
	var rq: PackedFloat32Array = land["rate_q"]
	var base := s * (RATE_N + 1)
	if q >= rq[base + RATE_N]:
		return HAND_CAP
	var lo := 0
	var hi := RATE_N
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		if rq[base + mid] >= q:
			hi = mid
		else:
			lo = mid
	var q0 := rq[base + lo]
	var q1 := rq[base + hi]
	var f := (q - q0) / maxf(q1 - q0, 1.0e-9)
	return (float(lo) + clampf(f, 0.0, 1.0)) * RATE_STEP_M


## Q (m3/s), flow area (m2) and surface width (m) of a segment at stage `y`, by the rating curve.
static func rating_at(land: Dictionary, s: int, y: float) -> Vector3:
	if s < 0 or y <= 0.0:
		return Vector3.ZERO
	var base := s * (RATE_N + 1)
	var u := clampf(y / RATE_STEP_M, 0.0, float(RATE_N))
	var k0 := mini(int(u), RATE_N - 1)
	var f := u - float(k0)
	var rq: PackedFloat32Array = land["rate_q"]
	var ra: PackedFloat32Array = land["rate_a"]
	var rw: PackedFloat32Array = land["rate_w"]
	return Vector3(lerpf(rq[base + k0], rq[base + k0 + 1], f), lerpf(ra[base + k0], ra[base + k0 + 1], f),
		lerpf(rw[base + k0], rw[base + k0 + 1], f))
