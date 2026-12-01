class_name DisplayCoverage
extends RefCounted

## F-032 Display Lab: what a rig of projectors lights on one sphere. Pure and
## autoload-free; the plan's Phase 0 spike (plans/DISPLAY_LAB_PLAN.md).
##
## A surface point X (outward normal n) is lit by projector P when it FACES the
## lens, (P - X) . n > 0, and its ray falls inside the frame:
##   local d = X - P in the projector frame, t = -d.z > 0,
##   u = d.x / t / sx - offset_h, v = d.y / t / sy - offset_v, |u|, |v| <= 1.
## Lux is the simplified one (DisplayThrow header): E = (lumens / A1) r^3 cos / s^2
##   with r = |(d.x/t, d.y/t, -1)|, s = |d|, cos = (P - X) . n / s,
## i.e. lumens r cos / (A1 t^2): exactly lumens / area on a perpendicular plane.
##
## The sphere is sampled with n equal-area Fibonacci points, so every fraction
## is a count / n (error ~1e-4 at n = 20000). The fibonacci cache is a static
## dictionary: build it on the main thread (call fibonacci_points(n)) before a
## WorkerThreadPool task runs solve.

const LRU_MAX := 16
const FIB_CACHE_MAX := 8

static var _fib: Dictionary = {}
static var _lru: Dictionary = {}
static var _lru_keys: Array = []


## n equal-area points on the unit sphere (y = 1 - 2 (i + 0.5) / n, golden angle).
static func fibonacci_points(n: int) -> PackedVector3Array:
	n = maxi(n, 1)
	if _fib.has(n):
		return _fib[n]
	var out := PackedVector3Array()
	out.resize(n)
	var ga := PI * (3.0 - sqrt(5.0))
	for i in n:
		var y := 1.0 - 2.0 * (float(i) + 0.5) / float(n)
		var rho := sqrt(maxf(1.0 - y * y, 0.0))
		var th := ga * float(i)
		out[i] = Vector3(rho * cos(th), y, rho * sin(th))
	if _fib.size() >= FIB_CACHE_MAX:
		_fib.clear()
	_fib[n] = out
	return out


## Lux that projector (pose `xf`, spec `spec`) puts on the sphere point `x`
## (centre c, radius r), or -1.0 when it does not light it.
static func sees(xf: Transform3D, spec: Dictionary, c: Vector3, r: float, x: Vector3) -> float:
	return _lux(_prep_one(xf, spec, c), r, (x - c) / r)


static func _prep_one(xf: Transform3D, spec: Dictionary, c: Vector3) -> Dictionary:
	var l := DisplayThrow.lens_of(spec)
	return {
		"p": xf.origin, "pc": xf.origin - c,
		"bx": xf.basis.x, "by": xf.basis.y, "bz": xf.basis.z,
		"sx": float(l["sx"]), "sy": float(l["sy"]), "oh": float(l["oh"]), "ov": float(l["ov"]),
		"ka": float(l["lumens"]) / float(l["a1"]),
	}


static func _prep(rr: Dictionary) -> Array:
	var c := DisplayRig.sphere_centre(rr)
	var out: Array = []
	var projs: Array = rr["projectors"]
	for i in projs.size():
		out.append(_prep_one(DisplayRig.projector_xform(rr, i), (projs[i] as Dictionary)["spec"], c))
	return out


static func _lux(q: Dictionary, r: float, nv: Vector3) -> float:
	var facing: float = (q["pc"] as Vector3).dot(nv) - r
	if facing <= 0.0:
		return -1.0
	var d: Vector3 = nv * r - (q["pc"] as Vector3)
	var t: float = -d.dot(q["bz"] as Vector3)
	if t <= 1e-6:
		return -1.0
	var su: float = d.dot(q["bx"] as Vector3) / t
	var sv: float = d.dot(q["by"] as Vector3) / t
	if absf(su / float(q["sx"]) - float(q["oh"])) > 1.0 or absf(sv / float(q["sy"]) - float(q["ov"])) > 1.0:
		return -1.0
	var rray := sqrt(su * su + sv * sv + 1.0)
	return float(q["ka"]) * rray * (facing / (t * rray)) / (t * t)


## Solve a rig: per-projector caps (fraction of the sphere lit, area, lux
## min / mean / max, matte nits, pixels that land on the sphere, spill, pixel
## size on the surface), the uncovered / overlap / triple fractions, the dark
## direction (+ lat / lon, GlobeMath frame) and whether either pole is dark.
## `grid_w` is the width of the pixel grid behind the pixel statistics. The
## returned dictionary is cached (LRU of 16): treat it as read-only.
static func solve(rig: Dictionary, n: int = 8000, grid_w: int = 128) -> Dictionary:
	var rr := DisplayRig.resolve(rig)
	var key := DisplayRig.key_of(rr) + "|%d|%d" % [n, grid_w]
	if _lru.has(key):
		_lru_keys.erase(key)
		_lru_keys.append(key)
		return _lru[key]
	n = maxi(n, 1)
	var pts := fibonacci_points(n)
	var c := DisplayRig.sphere_centre(rr)
	var r := DisplayRig.sphere_radius(rr)
	var gain := float((rr["sphere"] as Dictionary)["gain"])
	var sphere_area := 4.0 * PI * r * r
	var qs := _prep(rr)
	var np := qs.size()
	var counts := PackedByteArray()
	counts.resize(n)
	var caps: Array = []
	for pi in np:
		var q: Dictionary = qs[pi]
		var pc: Vector3 = q["pc"]
		var bx: Vector3 = q["bx"]
		var by: Vector3 = q["by"]
		var bz: Vector3 = q["bz"]
		var sx: float = q["sx"]
		var sy: float = q["sy"]
		var oh: float = q["oh"]
		var ov: float = q["ov"]
		var ka: float = q["ka"]
		var seen := 0
		var lmin := INF
		var lmax := 0.0
		var lsum := 0.0
		for k in n:
			var nv := pts[k]
			var facing := pc.dot(nv) - r
			if facing <= 0.0:
				continue
			var d := nv * r - pc
			var t := -d.dot(bz)
			if t <= 1e-6:
				continue
			var su := d.dot(bx) / t
			var sv := d.dot(by) / t
			if absf(su / sx - oh) > 1.0 or absf(sv / sy - ov) > 1.0:
				continue
			var rray := sqrt(su * su + sv * sv + 1.0)
			var lux := ka * rray * (facing / (t * rray)) / (t * t)
			seen += 1
			counts[k] += 1
			lsum += lux
			lmin = minf(lmin, lux)
			lmax = maxf(lmax, lux)
		var frac := float(seen) / float(n)
		var lmean := lsum / float(seen) if seen > 0 else 0.0
		var px := _pixel_hits(rr, pi, grid_w, maxi(int(round(float(grid_w) * 9.0 / 16.0)), 1))
		caps.append({
			"index": pi, "fraction": frac, "area_m2": frac * sphere_area,
			"lux_min": lmin if seen > 0 else 0.0, "lux_mean": lmean, "lux_max": lmax,
			"nits_mean": lmean * gain / PI,
			"px_on_sphere_frac": px["hit_frac"], "spill_frac": px["spill_frac"],
			"mm_per_px_centre": px["mm_per_px_centre"], "mm_per_px_edge": px["mm_per_px_edge"],
		})
	var c0 := 0
	var c2 := 0
	var c3 := 0
	for k in n:
		var cnt := counts[k]
		if cnt == 0:
			c0 += 1
		if cnt >= 2:
			c2 += 1
		if cnt >= 3:
			c3 += 1
	var dark := _dark_dir(pts, counts) if c0 > 0 else Vector3.ZERO
	var up := Vector3.UP
	var north := true
	var south := true
	for q in qs:
		if _lux(q, r, up) >= 0.0:
			north = false
		if _lux(q, r, -up) >= 0.0:
			south = false
	var res := {
		"caps": caps,
		"uncovered_frac": float(c0) / float(n), "uncovered_area_m2": float(c0) / float(n) * sphere_area,
		"overlap_frac": float(c2) / float(n), "triple_frac": float(c3) / float(n),
		"has_dark": c0 > 0, "dark_dir": dark,
		"dark_latlon": GlobeMath.to_latlon(dark) if c0 > 0 else PackedFloat64Array(),
		"dark_poles": {"north": north, "south": south},
		"samples": n, "projectors": np,
	}
	_lru[key] = res
	_lru_keys.append(key)
	while _lru_keys.size() > LRU_MAX:
		_lru.erase(_lru_keys.pop_front())
	return res


## Centre of the largest dark patch: the fullest of 24 x 12 equal-area bins
## among the uncovered samples, then four mean-shift steps over a 30 degree cap
## (a dark cap at a pole would otherwise average to a point off it).
static func _dark_dir(pts: PackedVector3Array, counts: PackedByteArray) -> Vector3:
	var bins := PackedInt32Array()
	bins.resize(24 * 12)
	var sums: Array[Vector3] = []
	sums.resize(24 * 12)
	for k in pts.size():
		if counts[k] != 0:
			continue
		var p := pts[k]
		var lo := clampi(int((atan2(p.x, p.z) + PI) / TAU * 24.0), 0, 23)
		var la := clampi(int((p.y + 1.0) * 0.5 * 12.0), 0, 11)
		var bi := la * 24 + lo
		bins[bi] += 1
		sums[bi] += p
	var best := 0
	for bi in bins.size():
		if bins[bi] > bins[best]:
			best = bi
	if bins[best] == 0:
		return Vector3.ZERO
	var m := sums[best].normalized() if sums[best].length() > 1e-9 else Vector3.UP
	var cos_lim := cos(deg_to_rad(30.0))
	for _it in 4:
		var acc := Vector3.ZERO
		for k in pts.size():
			if counts[k] == 0 and pts[k].dot(m) > cos_lim:
				acc += pts[k]
		if acc.length() < 1e-9:
			break
		m = acc.normalized()
	return m


## The pixel grid pass: gw x gh rays through the image, how many land on the
## sphere and how big a pixel is where they do. {hit_frac, spill_frac, hits,
## total, mm_per_px_centre (the hit nearest the image centre), mm_per_px_edge
## (the largest, grazing hits included)}.
static func pixel_hits(rig: Dictionary, i: int, gw: int = 192, gh: int = 108) -> Dictionary:
	return _pixel_hits(DisplayRig.resolve(rig), i, gw, gh)


static func _pixel_hits(rr: Dictionary, i: int, gw: int, gh: int) -> Dictionary:
	var projs: Array = rr["projectors"]
	var empty := {"hit_frac": 0.0, "spill_frac": 1.0, "hits": 0, "total": gw * gh, "mm_per_px_centre": 0.0, "mm_per_px_edge": 0.0}
	if i < 0 or i >= projs.size():
		return empty
	var xf := DisplayRig.projector_xform(rr, i)
	var spec: Dictionary = (projs[i] as Dictionary)["spec"]
	var l := DisplayThrow.lens_of(spec)
	var sx: float = l["sx"]
	var sy: float = l["sy"]
	var oh: float = l["oh"]
	var ov: float = l["ov"]
	var a1: float = l["a1"]
	var res_px: float = float(l["res_w"]) * float(l["res_h"])
	var c := DisplayRig.sphere_centre(rr)
	var r := DisplayRig.sphere_radius(rr)
	var o := xf.origin - c
	var hits := 0
	var best_c := INF
	var mm_centre := 0.0
	var mm_edge := 0.0
	for iy in gh:
		var v := 1.0 - (2.0 * float(iy) + 1.0) / float(gh)
		for ix in gw:
			var u := -1.0 + (2.0 * float(ix) + 1.0) / float(gw)
			var dl := Vector3(sx * (u + oh), sy * (v + ov), -1.0)
			var dw := xf.basis * dl
			var t := GlobeMath.ray_sphere(o, dw, r)
			if t < 0.0:
				continue
			hits += 1
			var rray := dl.length()
			var nrm := (o + dw * t) / r
			var cos_t := -dw.dot(nrm) / rray
			if cos_t <= 1e-6:
				continue
			var area := a1 * t * t / res_px / (rray * cos_t)
			var mm := sqrt(area) * 1000.0
			mm_edge = maxf(mm_edge, mm)
			var dc := u * u + v * v
			if dc < best_c:
				best_c = dc
				mm_centre = mm
	var total := gw * gh
	return {
		"hit_frac": float(hits) / float(total), "spill_frac": 1.0 - float(hits) / float(total),
		"hits": hits, "total": total, "mm_per_px_centre": mm_centre, "mm_per_px_edge": mm_edge,
	}


## Equirectangular map of how many projectors light each point (x: longitude
## -180..180, y: latitude 90..-90): 0 red, 1 white, 2 amber, 3 and more green.
static func coverage_image(rig: Dictionary, w: int = 256, h: int = 128) -> Image:
	var rr := DisplayRig.resolve(rig)
	var r := DisplayRig.sphere_radius(rr)
	var qs := _prep(rr)
	var data := PackedByteArray()
	data.resize(w * h * 3)
	var cols := [[217, 38, 38], [255, 255, 255], [255, 179, 26], [51, 204, 77]]
	for y in h:
		var lat := 90.0 - 180.0 * (float(y) + 0.5) / float(h)
		for x in w:
			var lon := -180.0 + 360.0 * (float(x) + 0.5) / float(w)
			var nv := GlobeMath.to_unit(lat, lon)
			var cnt := 0
			for q in qs:
				if _lux(q, r, nv) >= 0.0:
					cnt += 1
			var col: Array = cols[mini(cnt, 3)]
			var o := (y * w + x) * 3
			data[o] = col[0]
			data[o + 1] = col[1]
			data[o + 2] = col[2]
	return Image.create_from_data(w, h, false, Image.FORMAT_RGB8, data)


## A unit direction u with u . p <= 0 for every direction in `dirs`, or
## Vector3.ZERO when there is none. Up to three directions always have one (the
## reason three projectors never cover a sphere): linearly independent -> the
## negated sum of the dual basis (u . p_i = -1 up to scale); coplanar -> the
## plane's normal. Four or more are searched over 2000 sample directions.
static func separating_dir(dirs: Array) -> Vector3:
	var p: Array[Vector3] = []
	for d in dirs:
		if (d as Vector3).length() > 1e-9:
			p.append((d as Vector3).normalized())
	if p.is_empty():
		return Vector3.UP
	if p.size() <= 3:
		if p.size() == 3:
			var det := p[0].dot(p[1].cross(p[2]))
			if absf(det) > 1e-6:
				var u := -(p[1].cross(p[2]) + p[2].cross(p[0]) + p[0].cross(p[1])) / det
				return u.normalized()
		var nrm := Vector3.ZERO
		if p.size() >= 2:
			for a in p.size():
				for b in range(a + 1, p.size()):
					var cr := p[a].cross(p[b])
					if cr.length() > nrm.length():
						nrm = cr
		if nrm.length() < 1e-9:
			var any := p[0].cross(Vector3.UP)
			if any.length() < 1e-6:
				any = p[0].cross(Vector3.RIGHT)
			nrm = any
		return nrm.normalized()
	var best := Vector3.ZERO
	var best_m := 0.0
	for cand in fibonacci_points(2000):
		var worst := -INF
		for d in p:
			worst = maxf(worst, cand.dot(d))
		if worst <= 0.0 and -worst >= best_m:
			best_m = -worst
			best = cand
	return best
