class_name FloodStage
extends RefCounted
## How high the water stands in each channel segment at each hour, and the depth map that makes
## (F-048 slice 9). Pure and worker safe; everything is a table worked out ONCE from the record and
## the land (FloodLand), so the clock only looks things up and a scrub back gives the same bits.
##
## A segment's own stage (metres over its bed):
##   river  the rise of FloodEvent, on the main river only, delayed down it at WAVE_MS (a flood wave's
##          speed, ESTIMATE: kinematic wave speed 1 to 2 m/s in a lowland river);
##   rain   the rational method on the segment's catchment, Q = C i A, with i the mean rain over its time
##          of concentration (Kirpich), C from the soaking (ESTIMATE) and the stage from the segment's
##          HAND rating curve;
##   gauge  like river, from the recorded stage.
## Then the BACKWATER: a segment cannot stand lower than the water in the segment it runs into, so the
## level is flat up a side stream until its bed climbs out of it.
##
## A cell's water level is  dat + (1 - w) stage[a] + w stage[b]  (the stage blended toward the next
## segment so it never steps where two segments meet), raised to the backwater level. Its depth is that
## minus its ground, once the water is over the cell's gate (FloodLand: the lowest rim round it). map = {land, ev (the record's start and hours), K, step_h, st, lbw, spd, ...}.

const STEP_H := 0.25
const MAX_STEPS := 1200
## ESTIMATE: a flood wave's speed down a river, m/s.
const WAVE_MS := 1.5
## ESTIMATE: how deep a river's normal flow is, m, so "2 m over normal" is 2.3 m over its bed.
const NORMAL_STAGE_M := 0.3
## Water shallower than this is a wet footprint, not a flood (m).
const WET_M := 0.1
## A film thinner than this is not water (m; flood_water.gdshaderinc has the same number).
const THIN_M := 0.03
const NEAR_SCAN_M := 300.0
## ESTIMATE: the rational method's C on dry and on soaked ground.
const C_DRY := 0.25
const C_WET := 0.85
const WBINS := 11
const NO_LEVEL := -1.0e9
const MAX_SPEED_MS := 6.0


## The depth of water at level `lvl` over a cell: 0 until it is over the cell's gate.
static func depth_of(lvl: float, gate: float, ground: float) -> float:
	var d := lvl - ground
	return d if d > THIN_M and lvl > gate + THIN_M else 0.0


static func _p_at(prefix: PackedFloat32Array, rows: int, t: float) -> float:
	if t <= 0.0:
		return 0.0
	if t >= float(rows):
		return prefix[rows]
	var k := int(floor(t))
	var f := t - float(k)
	var last := prefix[k + 1] - prefix[k]
	return prefix[k] + last * f


## Works out the tables for record `ev` on `land` for the site point `site` (x east, z south).
static func solve(ev: Dictionary, land: Dictionary, site: Vector2) -> Dictionary:
	var ns: int = land["ns"]
	var hours := float(ev.get("hours", 24.0))
	var kk := clampi(int(ceil(hours / STEP_H)) + 1, 2, MAX_STEPS)
	var kind := str(ev.get("kind", "river"))
	var s_main: PackedByteArray = land["s_main"]
	var s_head: PackedFloat32Array = land["s_head"]
	var s_len: PackedFloat32Array = land["s_len"]
	var s_acc: PackedFloat32Array = land["s_acc"]
	var s_slope: PackedFloat32Array = land["s_slope"]
	var s_down: PackedInt32Array = land["s_down"]
	var s_d0: PackedFloat32Array = land["s_d0"]
	var lag := PackedFloat32Array()
	lag.resize(ns)
	var tc := PackedFloat32Array()
	tc.resize(ns)
	for s in ns:
		lag[s] = (s_head[s] + 0.5 * s_len[s]) / WAVE_MS / 3600.0
		tc[s] = StreamRunoff.kirpich_tc_h(StreamRunoff.hack_length_m(s_acc[s]), maxf(s_slope[s], 0.005))
	var rain_rows: Array = ev.get("rain", [])
	var rows := rain_rows.size()
	var prefix := PackedFloat32Array()
	prefix.resize(rows + 1)
	for j in rows:
		prefix[j + 1] = prefix[j] + float(rain_rows[j])
	var c_run := lerpf(C_DRY, C_WET, float(ev.get("soak", 0.3)))
	var peak_river := float(ev.get("rise_m", 0.0)) + NORMAL_STAGE_M

	var st := PackedFloat32Array()
	st.resize(kk * ns)
	var lbw := PackedFloat32Array()
	lbw.resize(kk * ns)
	var spd := PackedFloat32Array()
	spd.resize(kk * ns)
	var lstart := PackedFloat32Array()
	lstart.resize(ns)
	for k in kk:
		var t := float(k) * STEP_H
		var base := k * ns
		for s in ns:
			var y := 0.0
			match kind:
				"river":
					if s_main[s] == 1:
						y = peak_river * FloodEvent.river_share(ev, float(ev["start_h"]) + t - lag[s])
				"gauge":
					if s_main[s] == 1:
						var g := FloodEvent.gauge_stage(ev, t - lag[s])
						y = g + NORMAL_STAGE_M * minf(1.0, g / 0.5) if g > 0.0 else 0.0
				"rain":
					if rows > 0:
						var tcs := tc[s]
						var i_mmh := (_p_at(prefix, rows, t) - _p_at(prefix, rows, t - tcs)) / tcs
						if i_mmh > 0.0:
							var q := c_run * (i_mmh / 3.6e6) * s_acc[s]
							y = FloodLand.stage_for_q(land, s, q)
			st[base + s] = y
			var rt := FloodLand.rating_at(land, s, y)
			spd[base + s] = clampf(rt.x / rt.y, 0.0, MAX_SPEED_MS) if rt.y > 1.0e-4 else 0.0
		# Backwater, from the mouths up (a segment runs into one of a higher index).
		for s in range(ns - 1, -1, -1):
			var d := s_down[s]
			var lb := lstart[d] if d >= 0 else NO_LEVEL
			lbw[base + s] = lb
			lstart[s] = maxf(s_d0[s] + st[base + s], lb)

	var map := {"land": land, "ns": ns, "K": kk, "step_h": STEP_H, "start_h": float(ev.get("start_h", 0.0)),
		"hours": hours, "kind": kind, "st": st, "lbw": lbw, "spd": spd, "site": site, "id": str(ev.get("id", ""))}
	_peak_tables(map)
	_peak_map(map)
	_site_series(map)
	_area_series(map)
	map["summary"] = _summarise(map)
	return map


## Per segment and blend, the highest of (1 - w) stage[a] + w stage[b] over the whole flood.
static func _peak_tables(map: Dictionary) -> void:
	var land: Dictionary = map["land"]
	var ns: int = map["ns"]
	var kk: int = map["K"]
	var st: PackedFloat32Array = map["st"]
	var lbw: PackedFloat32Array = map["lbw"]
	var s_down: PackedInt32Array = land["s_down"]
	var s_up: PackedInt32Array = land["s_upmain"]
	var pk := PackedFloat32Array()
	pk.resize(2 * ns * WBINS)
	var lmax := PackedFloat32Array()
	lmax.resize(ns)
	lmax.fill(NO_LEVEL)
	for k in kk:
		var base := k * ns
		for s in ns:
			lmax[s] = maxf(lmax[s], lbw[base + s])
			var a := st[base + s]
			var bd := s_down[s]
			var bu := s_up[s]
			var yd := st[base + bd] if bd >= 0 else a
			var yu := st[base + bu] if bu >= 0 else a
			for wb in WBINS:
				var w := float(wb) * 0.05
				var i0 := s * WBINS + wb
				pk[i0] = maxf(pk[i0], (1.0 - w) * a + w * yd)
				var i1 := (ns + s) * WBINS + wb
				pk[i1] = maxf(pk[i1], (1.0 - w) * a + w * yu)
	map["pk"] = pk
	map["lmax"] = lmax


## The deepest water each cell sees, over the whole flood (m; 0 where it stays dry).
static func _peak_map(map: Dictionary) -> void:
	var land: Dictionary = map["land"]
	var n: int = land["n"]
	var ns: int = map["ns"]
	var pk: PackedFloat32Array = map["pk"]
	var lmax: PackedFloat32Array = map["lmax"]
	var cand: PackedInt32Array = land["cand"]
	var ca: PackedInt32Array = land["ca"]
	var cb: PackedInt32Array = land["cb"]
	var cw: PackedFloat32Array = land["cw"]
	var dat: PackedFloat32Array = land["dat"]
	var ground: PackedFloat32Array = land["ground"]
	var gate: PackedFloat32Array = land["gate"]
	var s_down: PackedInt32Array = land["s_down"]
	var peak := PackedFloat32Array()
	peak.resize(n * n)
	var count := 0
	for i in cand:
		var a := ca[i]
		var wb := clampi(roundi(cw[i] / 0.05), 0, WBINS - 1)
		var side := 0 if cb[i] == s_down[a] and s_down[a] >= 0 else 1
		var lvl := maxf(dat[i] + pk[(side * ns + a) * WBINS + wb], lmax[a])
		var d := depth_of(lvl, gate[i], ground[i])
		if d > 0.0:
			peak[i] = d
			if d > WET_M:
				count += 1
	map["peak"] = peak
	map["peak_n"] = count
	map["peak_area_ha"] = float(count) * float(land["cell"]) * float(land["cell"]) / 10000.0


## The depth at the site's cell and the nearest flooded ground within NEAR_SCAN_M, every step.
static func _site_series(map: Dictionary) -> void:
	var land: Dictionary = map["land"]
	var kk: int = map["K"]
	var site: Vector2 = map["site"]
	var n: int = land["n"]
	var cell: float = land["cell"]
	var half: float = land["half"]
	var ground: PackedFloat32Array = land["ground"]
	var gate: PackedFloat32Array = land["gate"]
	var hand: PackedFloat32Array = land["hand"]
	var tcell: PackedInt32Array = land["tc"]
	var depth_s := PackedFloat32Array()
	depth_s.resize(kk)
	var near_s := PackedFloat32Array()
	near_s.resize(kk)
	near_s.fill(INF)
	var ic := FloodLand.cell_at(land, site.x, site.y)
	var near_cells := PackedInt32Array()
	var near_d := PackedFloat32Array()
	var r_cells := int(ceil(NEAR_SCAN_M / cell))
	if ic >= 0:
		var c0 := ic % n
		var r0 := ic / n
		for r in range(maxi(r0 - r_cells, 0), mini(r0 + r_cells, n - 1) + 1):
			for c in range(maxi(c0 - r_cells, 0), mini(c0 + r_cells, n - 1) + 1):
				var j := r * n + c
				if tcell[j] < 0 or hand[j] >= FloodLand.HAND_CAP:
					continue
				var dd := Vector2(-half + float(c) * cell - site.x, -half + float(r) * cell - site.y).length()
				if dd <= NEAR_SCAN_M:
					near_cells.append(j)
					near_d.append(dd)
	var site_in := ic >= 0 and tcell[ic] >= 0 and hand[ic] < FloodLand.HAND_CAP
	for k in kk:
		if site_in:
			depth_s[k] = depth_of(level_cell(map, k, 0.0, ic), gate[ic], ground[ic])
		var best := INF
		for q in near_cells.size():
			if near_d[q] >= best:
				continue
			var j2 := near_cells[q]
			if depth_of(level_cell(map, k, 0.0, j2), gate[j2], ground[j2]) > WET_M:
				best = near_d[q]
		near_s[k] = best
	map["site_depth"] = depth_s
	map["site_near"] = near_s


## The flooded area (ha) at every step, from each segment's HAND histogram (a stage over a segment's
## cells counts the cells with a smaller HAND). About: it leaves out the backwater and the blend.
static func _area_series(map: Dictionary) -> void:
	var land: Dictionary = map["land"]
	var ns: int = map["ns"]
	var kk: int = map["K"]
	var st: PackedFloat32Array = map["st"]
	var rn: PackedFloat32Array = land["rate_n"]
	var cell2 := float(land["cell"]) * float(land["cell"])
	var out := PackedFloat32Array()
	out.resize(kk)
	for k in kk:
		var tot := 0.0
		var base := k * ns
		for s in ns:
			var y := st[base + s]
			if y <= 0.0:
				continue
			var u := clampf(y / FloodLand.RATE_STEP_M, 0.0, float(FloodLand.RATE_N))
			var k0 := mini(int(u), FloodLand.RATE_N - 1)
			var o := s * (FloodLand.RATE_N + 1) + k0
			tot += lerpf(rn[o], rn[o + 1], u - float(k0))
		out[k] = tot * cell2 / 10000.0
	map["area"] = out


## --- queries --------------------------------------------------------------------

## The two table rows around `abs_h` and the weight of the second: [k0, k1, f]. Before the start
## and after the end it is the first / last row with f 0 (the stages there are 0).
static func row_of(map: Dictionary, abs_h: float) -> Array:
	var kk: int = map["K"]
	var u := (abs_h - float(map["start_h"])) / float(map["step_h"])
	if not is_finite(u) or u <= 0.0:
		return [0, 0, 0.0]
	if u >= float(kk - 1):
		return [kk - 1, kk - 1, 0.0]
	var k0 := int(floor(u))
	return [k0, k0 + 1, u - float(k0)]


## True while the flood has water in it (the start to the end of its table).
static func active(map: Dictionary, abs_h: float) -> bool:
	return not map.is_empty() and abs_h >= float(map["start_h"]) \
		and abs_h <= float(map["start_h"]) + float(map["hours"])


static func _lerp_row(arr: PackedFloat32Array, ns: int, k0: int, f: float, s: int) -> float:
	var a := arr[k0 * ns + s]
	if f <= 0.0:
		return a
	return lerpf(a, arr[(k0 + 1) * ns + s], f)


## A segment's stage (m over its bed) at an instant.
static func seg_stage(map: Dictionary, s: int, abs_h: float) -> float:
	if s < 0:
		return 0.0
	var r := row_of(map, abs_h)
	return _lerp_row(map["st"], int(map["ns"]), int(r[0]), float(r[2]), s)


## A cell's water level (world Y) at table row `k0` + `f` of the next, whatever the ground: the
## cell must be a candidate (it has a channel and a HAND under the cap).
static func level_cell(map: Dictionary, k0: int, f: float, i: int) -> float:
	var land: Dictionary = map["land"]
	var ns: int = map["ns"]
	var ca: PackedInt32Array = land["ca"]
	var a := ca[i]
	if a < 0:
		return NO_LEVEL
	var cb: PackedInt32Array = land["cb"]
	var cw: PackedFloat32Array = land["cw"]
	var dat: PackedFloat32Array = land["dat"]
	var st: PackedFloat32Array = map["st"]
	var lbw: PackedFloat32Array = map["lbw"]
	var w := cw[i]
	var ya := _lerp_row(st, ns, k0, f, a)
	var yb := _lerp_row(st, ns, k0, f, cb[i]) if cb[i] != a else ya
	var own := dat[i] + (1.0 - w) * ya + w * yb
	return maxf(own, _lerp_row(lbw, ns, k0, f, a))


## The water's depth at a world point at an instant (m, 0 dry). A point off the grid or on no
## channel's flood plain is dry.
static func depth_at(map: Dictionary, x: float, z: float, abs_h: float) -> float:
	if map.is_empty() or not active(map, abs_h):
		return 0.0
	var land: Dictionary = map["land"]
	var i := FloodLand.cell_at(land, x, z)
	if i < 0 or (land["ca"] as PackedInt32Array)[i] < 0:
		return 0.0
	var r := row_of(map, abs_h)
	return depth_of(level_cell(map, int(r[0]), float(r[2]), i), (land["gate"] as PackedFloat32Array)[i],
		(land["ground"] as PackedFloat32Array)[i])


static func wet_at(map: Dictionary, x: float, z: float, abs_h: float, min_m: float = WET_M) -> bool:
	return depth_at(map, x, z, abs_h) > min_m


## The highest water at a point over the whole flood.
static func peak_depth_at(map: Dictionary, x: float, z: float) -> float:
	if map.is_empty():
		return 0.0
	var i := FloodLand.cell_at(map["land"], x, z)
	return (map["peak"] as PackedFloat32Array)[i] if i >= 0 else 0.0


## The water level (world Y) at a point, NAN where there is none.
static func level_at(map: Dictionary, x: float, z: float, abs_h: float) -> float:
	if map.is_empty() or not active(map, abs_h):
		return NAN
	var land: Dictionary = map["land"]
	var i := FloodLand.cell_at(land, x, z)
	if i < 0 or (land["ca"] as PackedInt32Array)[i] < 0:
		return NAN
	var r := row_of(map, abs_h)
	var l := level_cell(map, int(r[0]), float(r[2]), i)
	return l if depth_of(l, (land["gate"] as PackedFloat32Array)[i], (land["ground"] as PackedFloat32Array)[i]) > 0.0 else NAN


## How fast the water runs at a point (m/s, Manning on the segment it drains to).
static func speed_at(map: Dictionary, x: float, z: float, abs_h: float) -> float:
	if map.is_empty() or not active(map, abs_h):
		return 0.0
	var land: Dictionary = map["land"]
	var i := FloodLand.cell_at(land, x, z)
	if i < 0 or (land["ca"] as PackedInt32Array)[i] < 0:
		return 0.0
	var r := row_of(map, abs_h)
	return _lerp_row(map["spd"], int(map["ns"]), int(r[0]), float(r[2]), (land["ca"] as PackedInt32Array)[i])


static func _series(map: Dictionary, key: String, abs_h: float, outside: float) -> float:
	if map.is_empty() or not active(map, abs_h):
		return outside
	var a: PackedFloat32Array = map[key]
	var r := row_of(map, abs_h)
	var v0 := a[int(r[0])]
	var v1 := a[int(r[1])]
	if not is_finite(v0) or not is_finite(v1):
		return v0 if float(r[2]) < 0.5 else v1
	return lerpf(v0, v1, float(r[2]))


## The water over the site at an instant (m).
static func site_depth(map: Dictionary, abs_h: float) -> float:
	return _series(map, "site_depth", abs_h, 0.0)


## The distance (m) to the nearest flooded ground within NEAR_SCAN_M of the site; INF when none.
static func site_near_m(map: Dictionary, abs_h: float) -> float:
	return _series(map, "site_near", abs_h, INF)


static func area_ha(map: Dictionary, abs_h: float) -> float:
	return _series(map, "area", abs_h, 0.0)


## {ready, dry (the site is never under water), first_h, peak_h, last_h (abs hours the site is wet),
## peak_depth, area_ha (the most), gone_h (when the water has all but gone), closest_m (the nearest
## ground that is ever flooded), closest_dir_deg}.
## Worked out once with the map: it is asked for on every redraw of the timeline.
static func summary(map: Dictionary) -> Dictionary:
	return map["summary"] if map.has("summary") else _summarise(map)


static func _summarise(map: Dictionary) -> Dictionary:
	var out := {"ready": false, "dry": true, "first_h": NAN, "peak_h": NAN, "last_h": NAN, "peak_depth": 0.0,
		"area_ha": 0.0, "gone_h": NAN, "closest_m": INF, "closest_dir_deg": NAN}
	if map.is_empty():
		return out
	out["ready"] = true
	var kk: int = map["K"]
	var depth: PackedFloat32Array = map["site_depth"]
	var area: PackedFloat32Array = map["area"]
	var t0 := float(map["start_h"])
	var step := float(map["step_h"])
	var pk := 0.0
	var amax := 0.0
	for k in kk:
		amax = maxf(amax, area[k])
		if depth[k] > WET_M:
			out["dry"] = false
			if not is_finite(float(out["first_h"])):
				out["first_h"] = t0 + float(k) * step
			out["last_h"] = t0 + float(k) * step
			if depth[k] > pk:
				pk = depth[k]
				out["peak_h"] = t0 + float(k) * step
	out["peak_depth"] = pk
	out["area_ha"] = maxf(float(map.get("peak_area_ha", 0.0)), 0.0)
	var gone := t0
	var floor_ha := maxf(amax * 0.01, 0.05)
	for k in kk:
		if area[k] >= floor_ha:
			gone = t0 + float(k) * step
	out["gone_h"] = gone + step
	# The nearest ground the flood ever reaches.
	var land: Dictionary = map["land"]
	var n: int = land["n"]
	var cell: float = land["cell"]
	var half: float = land["half"]
	var peak: PackedFloat32Array = map["peak"]
	var site: Vector2 = map["site"]
	var best := INF
	var at := Vector2.ZERO
	for i in (land["cand"] as PackedInt32Array):
		if peak[i] <= WET_M:
			continue
		var p := Vector2(-half + float(i % n) * cell, -half + float(i / n) * cell)
		var d := p.distance_to(site)
		if d < best:
			best = d
			at = p
	out["closest_m"] = best
	if is_finite(best):
		out["closest_dir_deg"] = fposmod(rad_to_deg(atan2(at.x - site.x, -(at.y - site.y))), 360.0)
	return out
