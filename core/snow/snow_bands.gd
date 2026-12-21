class_name SnowBands
extends RefCounted

## The snowline (F-051 Phase 2): how deep the snow lies at 16 heights and on three slopes (facing away
## from the sun, flat, facing the sun), worked out day by day from the site's own weather by a
## degree-day model, then anchored to the snow the game says lies at the site now.
## Pure: static functions over plain numbers and packed arrays. No nodes, no autoloads, no weather
## service (SnowForcing reads the weather). LOOK ONLY: nothing in the simulation reads it.
##
## Sources:
##  - Degree-day melt: Hock (2003), "Temperature index melt modelling in mountain areas", J. Hydrol.
##    282, table 1: 2.5 to 5.5 mm a day per degree over snow away from glaciers. 4.5 used.
##  - Rain or snow: Jennings et al. (2018), Nature Communications 9:1148: half of it falls as snow
##    near +1.0 C, a mean over the northern hemisphere. The width of the ramp is an ESTIMATE.
##  - Lapse rate: 6.5 C a kilometre (the standard atmosphere).
##  - Density: 100 kg/m3 when it falls, settling toward 300 with 0.24 a day (Douville et al. 1995;
##    ECMWF Tech Memo 607, eq. A.5).
## The aspect factors and the cap on the pack are ESTIMATES.
##
## Phase 5, drifts and wet snow (still look only):
##  - Blowing snow: Li and Pomeroy (1997), "Estimates of threshold wind speeds for snow transport using
##    meteorological data", J. Appl. Meteorol. 36, 205-213: over six winters at 16 prairie stations dry
##    snow began to move at 10 m winds of 4 to 11 m/s, 7.7 on average (wet snow 7 to 14, 9.9 on average).
##    7 m/s is used, with the air under 0 C. (Read from the paper's abstract, not the full text.)
##  - How long a drift is remembered (10 days), how much wind makes a full one, and the melt that counts
##    as fully wet snow (15 mm of water in a day) are ESTIMATES.

const N := 16
const ROWS := 3
const ROW_SHADED := 0
const ROW_FLAT := 1
const ROW_SUNNY := 2

const DDF := 4.5
const LAPSE := 0.0065
## The most water one band's pack may hold, mm (an estimate: keeps a perennial pack finite).
const SWE_CAP_MM := 1500.0
## Melt on a slope facing away from the sun, a flat one and one facing it (estimates).
const ASPECT := [0.75, 1.0, 1.3]
const SNOW_ALL_C := -0.4
const SNOW_NONE_C := 2.4
const RHO_NEW := 100.0
const RHO_OLD := 300.0
const RHO_RATE := 0.24
## SeasonModel.SNOW_DEPTH_MAX_M: the deepest pack the shaders were tuned for.
const DEPTH_MAX_M := 2.5
## The closest two bands may stand.
const MIN_STEP_M := 40.0
## How fast the site's own correction (live depth less the model's) dies away with height.
const FADE_M := 300.0
## A year with less weather than this share of its days makes no table.
const MIN_SHARE := 0.8
## A pack left at the end of the year thinner than this (mm of water) counts as gone.
const GONE_MM := 0.01

## Snow is carried by wind over this speed at 10 m, with the air under 0 C (Li and Pomeroy 1997).
const DRIFT_WIND_MS := 7.0
## The days a drift remembers; a day's wind counts less the older it is.
const DRIFT_DAYS := 10
## The summed wind over the threshold (m/s, the days' means weighted by age) that makes a full drift.
const DRIFT_FULL := 12.0
## A day's melt (mm of water) that makes the snow fully wet.
const WET_FULL_MM := 15.0
## How much more a slope facing the wind is scoured, and one in its lee less (the far hold map).
const SCOUR_LEAN := 0.6

const _CUM := [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365]


# --- the water year -------------------------------------------------------------------------------

static func is_leap(year: int) -> bool:
	return (year % 4 == 0 and year % 100 != 0) or year % 400 == 0


static func year_len(year: int) -> int:
	return 366 if is_leap(year) else 365


## Zero-based day of the year.
static func doy0(year: int, month: int, day: int) -> int:
	var m := clampi(month, 1, 12)
	var d := int(_CUM[m - 1]) + day - 1
	if m > 2 and is_leap(year):
		d += 1
	return d


## The water year a date is in, named by the year it STARTS (1 September north of the equator,
## 1 March south of it), and the zero-based day in it.
static func water_year_of(year: int, month: int, day: int, lat: float) -> Vector2i:
	var start_m := 3 if lat < 0.0 else 9
	if month >= start_m:
		return Vector2i(year, doy0(year, month, day) - doy0(year, start_m, 1))
	return Vector2i(year - 1, year_len(year - 1) - doy0(year - 1, start_m, 1) + doy0(year, month, day))


## Days in a water year. Both kinds hold the 29 February of the year after they start.
static func water_year_days(water_year: int) -> int:
	return year_len(water_year + 1)


## The date of day `index` of a water year as Vector3i(year, month, day). An index past the end runs on.
static func date_of(water_year: int, index: int, lat: float) -> Vector3i:
	var y := water_year
	var d := doy0(y, 3 if lat < 0.0 else 9, 1) + index
	while d >= year_len(y):
		d -= year_len(y)
		y += 1
	while d < 0:
		y -= 1
		d += year_len(y)
	var m := 12
	while m > 1 and doy0(y, m, 1) > d:
		m -= 1
	return Vector3i(y, m, d - doy0(y, m, 1) + 1)


# --- heights ----------------------------------------------------------------------------------------

## 16 evenly spaced heights over the map's ground, at least MIN_STEP_M apart. With `through_m` inside
## the range one of them stands exactly on it (the site's own height), so the bands at the site read the
## site's own snow; the steps stay even (the shader needs them so).
static func levels(lo_m: float, hi_m: float, through_m: float = NAN) -> PackedFloat32Array:
	var lo := lo_m if is_finite(lo_m) else 0.0
	var hi := maxf(hi_m if is_finite(hi_m) else lo, lo)
	var step := maxf((hi - lo) / float(N - 1), MIN_STEP_M)
	var first := lo
	if is_finite(through_m) and through_m >= lo and through_m <= hi:
		step = maxf((hi - lo) / float(N - 2), MIN_STEP_M)
		first = through_m - ceilf((through_m - lo) / step) * step
	var out := PackedFloat32Array()
	out.resize(N)
	for i in N:
		out[i] = first + step * float(i)
	return out


# --- one band -----------------------------------------------------------------------------------------

## The share of the day's precipitation that falls as snow.
static func snow_share(t_c: float) -> float:
	return clampf((SNOW_NONE_C - t_c) / (SNOW_NONE_C - SNOW_ALL_C), 0.0, 1.0)


static func depth_of(swe_mm: float, rho: float) -> float:
	return minf(maxf(swe_mm, 0.0) / maxf(rho, RHO_NEW), DEPTH_MAX_M)


## A year at one height and slope. `t`, `p`: the days' mean temperature and precipitation at the
## reference height; `dz`: metres above it; `k`: the slope's melt factor; `start`: (water mm, density).
## {swe, depth: one entry more than there are days (entry i = after i days), end: Vector2}.
static func run_band(t: PackedFloat32Array, p: PackedFloat32Array, dz: float, k: float,
		start: Vector2 = Vector2.ZERO) -> Dictionary:
	var n := mini(t.size(), p.size())
	var swe_out := PackedFloat32Array()
	var depth_out := PackedFloat32Array()
	swe_out.resize(n + 1)
	depth_out.resize(n + 1)
	var swe := clampf(start.x, 0.0, SWE_CAP_MM)
	var rho := clampf(start.y, RHO_NEW, RHO_OLD)
	var settle := 1.0 - exp(-RHO_RATE)
	var cold := LAPSE * dz
	swe_out[0] = swe
	depth_out[0] = depth_of(swe, rho)
	for i in n:
		var tz := t[i] - cold
		var snow := maxf(p[i], 0.0) * snow_share(tz)
		var both := swe + snow
		if both > 0.0:
			rho = (rho * swe + RHO_NEW * snow) / both
		rho += (RHO_OLD - rho) * settle
		swe = clampf(both - DDF * k * maxf(tz, 0.0), 0.0, SWE_CAP_MM)
		if swe <= 0.0:
			rho = RHO_NEW
		swe_out[i + 1] = swe
		depth_out[i + 1] = depth_of(swe, rho)
	return {"swe": swe_out, "depth": depth_out, "end": Vector2(swe, rho)}


## The year that follows itself: what is left at its end is what it starts with. From bare ground: gone
## at the end is an ordinary seasonal pack. If some is left, the same year is run again from that; when
## it leaves the same amount that is the answer, else more is laid down each year than melts and the
## pack is the capped one.
static func run_steady(t: PackedFloat32Array, p: PackedFloat32Array, dz: float, k: float) -> Dictionary:
	var a := run_band(t, p, dz, k)
	var a_end: Vector2 = a["end"]
	if a_end.x <= GONE_MM:
		return a
	var b := run_band(t, p, dz, k, a_end)
	if absf((b["end"] as Vector2).x - a_end.x) < 1.0:
		return b
	var full := run_band(t, p, dz, k, Vector2(SWE_CAP_MM, RHO_OLD))
	return run_band(t, p, dz, k, full["end"])


# --- the table ------------------------------------------------------------------------------------------

## Holes in the weather: temperature drawn straight across, no precipitation. {t, p, ok}; ok is false
## with too little weather to say anything.
static func fill_gaps(t: PackedFloat32Array, p: PackedFloat32Array) -> Dictionary:
	var n := mini(t.size(), p.size())
	var to := PackedFloat32Array()
	var po := PackedFloat32Array()
	to.resize(n)
	po.resize(n)
	var good := 0
	var last := -1
	for i in n:
		po[i] = maxf(p[i], 0.0) if is_finite(p[i]) else 0.0
		if not is_finite(t[i]):
			continue
		if is_finite(p[i]):
			good += 1
		to[i] = t[i]
		for j in range(last + 1, i):
			to[j] = t[i] if last < 0 else lerpf(t[last], t[i], float(j - last) / float(i - last))
		last = i
	for j in range(last + 1, n):
		to[j] = t[last] if last >= 0 else 0.0
	return {"t": to, "p": po, "ok": n > 0 and float(good) >= MIN_SHARE * float(n)}


## What a wind carries: the way it blows (x east, z south) times its speed over the threshold; nothing
## at or under the threshold or with no reading. `from_deg` is the bearing it comes FROM.
static func transport(speed_ms: float, from_deg: float) -> Vector2:
	if not is_finite(speed_ms) or not is_finite(from_deg) or speed_ms <= DRIFT_WIND_MS:
		return Vector2.ZERO
	return WindMath.downwind_xz(from_deg) * (speed_ms - DRIFT_WIND_MS)


## How wet a day's melt leaves the snow, 0..1: nothing at or under 0 C.
static func wet_of(t_c: float, k: float) -> float:
	return clampf(DDF * k * maxf(t_c, 0.0) / WET_FULL_MM, 0.0, 1.0)


## How much of the hold map's scour a slope keeps: more where it faces the wind, less in its lee.
## `drift` is the way the wind blew times its strength; snow_band.gdshaderinc's snm_lean is its twin.
static func scour_lean(normal_x: float, normal_z: float, drift: Vector2) -> float:
	return clampf(1.0 - SCOUR_LEAN * (normal_x * drift.x + normal_z * drift.y), 0.0, 2.0)


## The year's depths: {days, levels, z_ref, depth: [(days + 1) x 3 x 16], ref: [(days + 1) x 3] at z_ref
## itself, wet: [(days + 1) x 3 x 16], drift: [(days + 1) x 16 x 2]}. Row i is the pack after i days, so
## a moment is a straight line between two rows.
## `wx`, `wz`: each day's mean of `transport` over its hours (empty = no wind known: no drift).
## wet = the melt of the day before over WET_FULL_MM. drift = the last DRIFT_DAYS days' transport on the
## days that band was under 0 C, older days counting less, over DRIFT_FULL, no longer than 1. Both are
## plain functions of the weather, so the clock may go either way. The first rows look back over the
## end of the same year (the year follows itself).
static func build(t: PackedFloat32Array, p: PackedFloat32Array, z_ref: float, lv: PackedFloat32Array,
		wx: PackedFloat32Array = PackedFloat32Array(), wz: PackedFloat32Array = PackedFloat32Array()) -> Dictionary:
	var n := mini(t.size(), p.size())
	var wet := PackedFloat32Array()
	wet.resize((n + 1) * ROWS * N)
	var drift := PackedFloat32Array()
	drift.resize((n + 1) * N * 2)
	var windy := n > 0 and wx.size() >= n and wz.size() >= n
	for b in N:
		var cold := LAPSE * (lv[b] - z_ref)
		for r in ROWS:
			for i in n + 1:
				var j := i - 1 if i > 0 else n - 1
				wet[(i * ROWS + r) * N + b] = wet_of(t[j] - cold, float(ASPECT[r])) if j >= 0 else 0.0
		if not windy:
			continue
		for i in n + 1:
			var v := Vector2.ZERO
			for a in DRIFT_DAYS:
				var j := i - 1 - a
				if j < 0:
					if n < DRIFT_DAYS:
						break
					j += n
				if t[j] - cold < 0.0:
					v += Vector2(wx[j], wz[j]) * (1.0 - float(a) / float(DRIFT_DAYS))
			v = (v / DRIFT_FULL).limit_length(1.0)
			drift[(i * N + b) * 2] = v.x
			drift[(i * N + b) * 2 + 1] = v.y
	var depth := PackedFloat32Array()
	var ref := PackedFloat32Array()
	depth.resize((n + 1) * ROWS * N)
	ref.resize((n + 1) * ROWS)
	for r in ROWS:
		var k := float(ASPECT[r])
		for b in N:
			var col: PackedFloat32Array = run_steady(t, p, lv[b] - z_ref, k)["depth"]
			for i in n + 1:
				depth[(i * ROWS + r) * N + b] = col[i]
		var own: PackedFloat32Array = run_steady(t, p, 0.0, k)["depth"]
		for i in n + 1:
			ref[i * ROWS + r] = own[i]
	return {"days": n, "levels": lv, "z_ref": z_ref, "depth": depth, "ref": ref, "wet": wet, "drift": drift}


## The wetness (48: row by row, lowest band first) and the drift (16 pairs x, z: lowest band first) at
## `day_f` days into the year: {wet, drift}. A table made without them gives zeros.
static func look(tab: Dictionary, day_f: float) -> Dictionary:
	var wet_out := PackedFloat32Array()
	wet_out.resize(ROWS * N)
	var drift_out := PackedFloat32Array()
	drift_out.resize(N * 2)
	var n := int(tab.get("days", 0))
	var x := clampf(day_f, 0.0, float(n))
	var i := mini(int(x), maxi(n - 1, 0))
	var f := x - float(i)
	var wet: PackedFloat32Array = tab.get("wet", PackedFloat32Array())
	if wet.size() == (n + 1) * ROWS * N:
		var a := i * ROWS * N
		var b := mini(i + 1, n) * ROWS * N
		for j in ROWS * N:
			wet_out[j] = lerpf(wet[a + j], wet[b + j], f)
	var drift: PackedFloat32Array = tab.get("drift", PackedFloat32Array())
	if drift.size() == (n + 1) * N * 2:
		var a := i * N * 2
		var b := mini(i + 1, n) * N * 2
		for j in N * 2:
			drift_out[j] = lerpf(drift[a + j], drift[b + j], f)
	return {"wet": wet_out, "drift": drift_out}


## The model's 48 depths at `day_f` days into the year (row by row, lowest band first) and the three at
## z_ref after them: 51 numbers.
static func sample(tab: Dictionary, day_f: float) -> PackedFloat32Array:
	var depth: PackedFloat32Array = tab["depth"]
	var ref: PackedFloat32Array = tab["ref"]
	var n := int(tab["days"])
	var x := clampf(day_f, 0.0, float(n))
	var i := mini(int(x), maxi(n - 1, 0))
	var f := x - float(i)
	var out := PackedFloat32Array()
	out.resize(ROWS * N + ROWS)
	var a := i * ROWS * N
	var b := mini(i + 1, n) * ROWS * N
	for j in ROWS * N:
		out[j] = lerpf(depth[a + j], depth[b + j], f)
	for r in ROWS:
		out[ROWS * N + r] = lerpf(ref[i * ROWS + r], ref[mini(i + 1, n) * ROWS + r], f)
	return out


## The 48 depths to show: the model's, moved so flat ground at z_ref carries exactly the depth the game
## says lies there (`live_m`). The correction dies away with height; then no band above the site is
## shallower than the one below it, and none below the site deeper than the one above it.
static func anchor(tab: Dictionary, day_f: float, live_m: float, z_ref: float) -> PackedFloat32Array:
	var m := sample(tab, day_f)
	var lv: PackedFloat32Array = tab["levels"]
	var live := clampf(live_m if is_finite(live_m) else 0.0, 0.0, DEPTH_MAX_M)
	var c := live - m[ROWS * N + ROW_FLAT]
	var out := PackedFloat32Array()
	out.resize(ROWS * N)
	var fade := PackedFloat32Array()
	fade.resize(N)
	for b in N:
		fade[b] = c * exp(-absf(lv[b] - z_ref) / FADE_M)
	for r in ROWS:
		var here := live if r == ROW_FLAT else clampf(m[ROWS * N + r] + c, 0.0, DEPTH_MAX_M)
		var up := here
		for b in N:
			if lv[b] < z_ref:
				continue
			up = maxf(up, clampf(m[r * N + b] + fade[b], 0.0, DEPTH_MAX_M))
			out[r * N + b] = here if absf(lv[b] - z_ref) < 0.01 else up
		var down := here
		for b in range(N - 1, -1, -1):
			if lv[b] >= z_ref:
				continue
			down = minf(down, clampf(m[r * N + b] + fade[b], 0.0, DEPTH_MAX_M))
			out[r * N + b] = down
	# A fresh light fall can stand a little deeper than an older settled pack with more water in it:
	# the slopes still keep their order.
	for b in N:
		var flat := out[ROW_FLAT * N + b]
		out[ROW_SHADED * N + b] = maxf(out[ROW_SHADED * N + b], flat)
		out[ROW_SUNNY * N + b] = minf(out[ROW_SUNNY * N + b], flat)
	return out


# --- what the shader does with it ----------------------------------------------------------------------

## How much the slope's facing counts, signed: +1 = the sun stands to the south, -1 to the north; nothing
## near the equator, where it passes overhead.
static func sun_side(lat: float) -> float:
	return smoothstep(5.0, 30.0, absf(lat)) * (-1.0 if lat < 0.0 else 1.0)


## The depth the shader reads at a height (above sea level) and a world normal: snow_band.gdshaderinc's twin.
static func depth_at(d48: PackedFloat32Array, lv: PackedFloat32Array, z: float, normal_z: float, side: float) -> float:
	var t := clampf((z - lv[0]) / maxf(lv[N - 1] - lv[0], 0.001), 0.0, 1.0) * float(N - 1)
	var f := clampf(normal_z * side / 0.35, -1.0, 1.0) + 1.0
	var b := mini(int(t), N - 2)
	var r := mini(int(f), ROWS - 2)
	var bt := t - float(b)
	var rt := f - float(r)
	return lerpf(lerpf(d48[r * N + b], d48[r * N + b + 1], bt),
			lerpf(d48[(r + 1) * N + b], d48[(r + 1) * N + b + 1], bt), rt)


## The lowest height where flat ground is covered (at least `depth_m` deep), NAN with none.
static func snowline_m(d48: PackedFloat32Array, lv: PackedFloat32Array, depth_m: float = 0.05) -> float:
	for b in N:
		var d := d48[ROW_FLAT * N + b]
		if d < depth_m:
			continue
		if b == 0:
			return lv[0]
		var lo := d48[ROW_FLAT * N + b - 1]
		return lerpf(lv[b - 1], lv[b], clampf((depth_m - lo) / maxf(d - lo, 0.0001), 0.0, 1.0))
	return NAN
