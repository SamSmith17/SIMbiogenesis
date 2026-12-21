class_name SnowGround
extends RefCounted

## Depth on the ground (F-051 Phase 3): the pure half of the snow skin. LOOK ONLY: feet, people, props,
## energy, water and rain never read any of this.
##
## The skin is one mesh of CELLS x CELLS squares, STEP_M wide, in a window round the camera that moves in
## whole SNAP_M steps. Each of its vertices is lifted off the DRAWN ground by the snow's depth there
## (core/snow/snow_skin_body.gdshaderinc, which mirrors the constants below). This file works out, for a window:
##   ground  VERTS x VERTS x 4 floats: the drawn ground's world height at each vertex, how much snow may lie
##           there (0..1, the mean of the mask round the vertex), and the ground normal's x and z;
##   clear   CLEAR_PX x CLEAR_PX x 2 bytes: R how much snow may lie (0 in a house, in water, in an opening;
##           PLOUGHED on a road or a paved cover; 1 elsewhere), G how much an evergreen crown lets through.
##
## "Drawn ground" is what is on screen, not the footing the feet use: the hi-res patch's grid AS SUNK under
## edited tiles, read on that mesh's own TRIANGLES (TerrainBuilder: corners (i, i+1, i+res) and
## (i+1, i+res+1, i+res)); where an edited tile is drawn, the tile's surface (base footing + its delta) when
## that is higher; outside the hi-res patch the coarse ground's grid.
##
## `inp` (everything read-only, safe on a worker):
##   detail  {grid PackedFloat32Array, res int, extent_m float}   the hi-res patch as drawn ({} = none)
##   coarse  {grid, res, extent_m}                                 the whole map's ground
##   center  float                                                 the height taken off every grid value
##   tiles   {Vector2i: PackedFloat32Array}                        composed deltas of the EDITED tiles here
##   base    Callable (x, z) -> world y                            the footing under a tile
##   blocked  Array of PackedVector2Array                          no snow skin: houses, water, openings
##   ploughed Array of PackedVector2Array                          a thin skin: roads, paved covers
##   crowns   PackedFloat32Array (x, z, radius triples)            evergreen crowns

const CELLS := 160
const VERTS := CELLS + 1
const STEP_M := 1.5
const SPAN_M := 240.0
const SNAP_M := 12.0
const CLEAR_PX := 480
const CLEAR_M := 0.5
const TILE_CELLS := 64
const TILE_EDGE := TILE_CELLS + 1

## The mask's values.
const PLOUGHED := 0.15
const EVERGREEN := 0.45
## Under this much allowed snow a pixel of the skin is not drawn (a house, water).
const BLOCK_AT := 0.08

## The lift: the depth itself up to LIFT_KNEE_M, then it levels off toward LIFT_KNEE_M + LIFT_MORE_M.
const LIFT_KNEE_M := 0.5
const LIFT_MORE_M := 0.4
const LIFT_FALL_M := 0.6
const LIFT_MAX_M := 0.9
## A previewed snowfall (the weather look) lifts no more than this.
const PREVIEW_MAX_M := 0.35
## Thinner than this the skin is not drawn at all.
const MIN_T_M := 0.02
## Snow under THIN_FROM_M is colour on the ground only; the skin is whole from THIN_TO_M.
const THIN_FROM_M := 0.22
const THIN_TO_M := 0.32
## Ground steeper than this holds no skin (the ground normal's up part).
const SLOPE_FROM := 0.55
const SLOPE_TO := 0.80
## Only where the ground's own rule (snm_decide) calls the ground all snow; the skin tapers to nothing over
## this much hold under that.
const HOLD_BAND := 0.12
## The rim: whole within RIM_FROM_M of the eye, gone at RIM_TO_M; and over the window's last EDGE_M.
const RIM_FROM_M := 84.0
const RIM_TO_M := 104.0
const EDGE_M := 8.0
## Never over the eye: within EYE_NEAR_M (eased out to EYE_FAR_M) the skin stays EYE_UNDER_M below it.
const EYE_NEAR_M := 2.5
const EYE_FAR_M := 4.0
const EYE_UNDER_M := 0.9
## The skin fades from this height of the camera over the ground and is gone at ALT_TO_M.
const ALT_FROM_M := 80.0
const ALT_TO_M := 140.0
## A camera faster than this draws no skin (a flight).
const SPEED_MAX_MS := 40.0
const MIN_PERIOD_S := 0.5


# --- the rules -------------------------------------------------------------------------------------------------

## The window's smallest corner for a camera at `xz`: whole SNAP_M steps, so its vertices stay on the edit
## tiles' own samples (SNAP_M is a multiple of STEP_M).
static func origin_for(xz: Vector2) -> Vector2:
	return (xz / SNAP_M).round() * SNAP_M - Vector2.ONE * SPAN_M * 0.5


# --- Phase 5: drifts and the ploughed bank (snow_skin_body.gdshaderinc's twins; all ESTIMATES) ----------

## The drift behind something that stands in the wind is looked for at DRIFT_STEPS distances upwind: the
## first DRIFT_NEAR_N every DRIFT_NEAR_STEP_M (the cover map's texel), the rest DRIFT_FAR_STEP_M apart from DRIFT_FAR_FROM_M (0.5, 1, 1.5, 2, 3.5, 6 m). Something
## about a metre thick has a drift about 2 m long and only something a few metres deep (a house, a bus) a long one;
## a fence or a thin wall has none, since the cover map drops lines one texel wide.
const DRIFT_STEPS := 6
const DRIFT_NEAR_N := 4
const DRIFT_NEAR_STEP_M := 0.5
const DRIFT_FAR_FROM_M := 3.5
const DRIFT_FAR_STEP_M := 2.5
const DRIFT_REACH_M := 7.5
## Lower things make no drift.
const DRIFT_MIN_H_M := 0.4
## Behind something h high the snow lies up to min(DRIFT_SHARE x h, DRIFT_MAX_M) deeper, fading out over
## DRIFT_REACH_H x h (and no further than DRIFT_REACH_M).
const DRIFT_SHARE := 0.5
const DRIFT_MAX_M := 0.6
const DRIFT_REACH_H := 6.0
## The strip the wind sweeps on the side that faces it, and the share of the depth it takes there.
const SWEEP_M := 1.0
const SWEEP_LOSS := 0.6
## The bank along ploughed ground: as high as BANK_M, never over BANK_SHARE of the snow's depth; looked
## for on a ring BANK_RING_M out, full with BANK_FULL of its eight points on ploughed ground.
const BANK_M := 0.25
const BANK_SHARE := 0.6
const BANK_RING_M := 1.5
const BANK_FULL := 3.0
const BANK_OWN := 0.9
## The mask counts as ploughed between BLOCK_AT and this.
const ROAD_MAX := 0.3


## How far upwind look number `i` (0 ..) is made.
static func drift_step_m(i: int) -> float:
	if i < DRIFT_NEAR_N:
		return DRIFT_NEAR_STEP_M * float(i + 1)
	return DRIFT_FAR_FROM_M + DRIFT_FAR_STEP_M * float(i - DRIFT_NEAR_N)


## The extra depth `dist_m` downwind of something `h_m` high (at full drift strength).
static func lee_extra_m(h_m: float, dist_m: float) -> float:
	if h_m < DRIFT_MIN_H_M:
		return 0.0
	var reach := minf(DRIFT_REACH_H * h_m, DRIFT_REACH_M)
	return minf(DRIFT_SHARE * h_m, DRIFT_MAX_M) * clampf(1.0 - dist_m / maxf(reach, 0.01), 0.0, 1.0)


## What the wind does to the snow at (x, z), ground height `ground_y`: Vector2(extra depth in metres, the
## share swept away 0..1). `drift` is the way the wind blew (x east, z south) times its strength 0..1;
## `top_fn(x, z)` gives the world height of the top of what stands there (far below for nothing; the
## cover map drawn from above). No wind, nothing standing near: Vector2.ZERO.
static func drift_at(top_fn: Callable, x: float, z: float, ground_y: float, drift: Vector2) -> Vector2:
	var strength := drift.length()
	if strength <= 0.01 or not top_fn.is_valid():
		return Vector2.ZERO
	var dir := drift / strength
	var lee := 0.0
	for i in DRIFT_STEPS:
		var far := drift_step_m(i)
		lee = maxf(lee, lee_extra_m(float(top_fn.call(x - dir.x * far, z - dir.y * far)) - ground_y, far))
	var swept := 1.0 if float(top_fn.call(x + dir.x * SWEEP_M, z + dir.y * SWEEP_M)) - ground_y >= DRIFT_MIN_H_M else 0.0
	return Vector2(lee, swept) * minf(strength, 1.0)


## How much of a plough's bank stands at (x, z), 0..1: open snow with ploughed ground beside it.
static func bank_at(mask: PackedByteArray, origin: Vector2, x: float, z: float) -> float:
	if mask.size() < CLEAR_PX * CLEAR_PX * 2 or allowed_at(mask, origin, x, z) <= BANK_OWN:
		return 0.0
	var n := 0.0
	for i in 8:
		var a := float(i) * PI / 4.0
		var px := clampi(floori((x + BANK_RING_M * cos(a) - origin.x) / CLEAR_M), 0, CLEAR_PX - 1)
		var pz := clampi(floori((z + BANK_RING_M * sin(a) - origin.y) / CLEAR_M), 0, CLEAR_PX - 1)
		var r := float(mask[(pz * CLEAR_PX + px) * 2]) / 255.0
		if r >= BLOCK_AT and r < ROAD_MAX:
			n += 1.0
	return clampf(n / BANK_FULL, 0.0, 1.0)


## The bank's height for `depth_m` of snow.
static func bank_m(depth_m: float) -> float:
	return minf(BANK_M, BANK_SHARE * maxf(depth_m, 0.0))


## How far the skin stands off the ground for `depth_m` of snow.
static func lift_m(depth_m: float) -> float:
	var d := maxf(depth_m, 0.0)
	if d <= LIFT_KNEE_M:
		return d
	return LIFT_KNEE_M + LIFT_MORE_M * (1.0 - exp(-(d - LIFT_KNEE_M) / LIFT_FALL_M))


## 1 near the ground .. 0 from ALT_TO_M up.
static func alt_fade(height_over_ground_m: float) -> float:
	return 1.0 - smoothstep(ALT_FROM_M, ALT_TO_M, height_over_ground_m)


## Is a new window wanted? {t (s), origin, sig, on}; `prev` is the last one made, {} for none.
static func needs_update(prev: Dictionary, now: Dictionary) -> bool:
	if not bool(now["on"]):
		return false
	if prev.is_empty():
		return true
	if float(now["t"]) - float(prev["t"]) < MIN_PERIOD_S:
		return false
	return now["origin"] != prev["origin"] or now["sig"] != prev["sig"]


## The edited-tile keys a window at `origin` touches (its last row and column of vertices included).
static func tile_keys(origin: Vector2) -> Array:
	var span := float(TILE_CELLS) * STEP_M
	var out: Array = []
	var x0 := floori((origin.x - STEP_M) / span)
	var x1 := floori((origin.x + SPAN_M + STEP_M) / span)
	var z0 := floori((origin.y - STEP_M) / span)
	var z1 := floori((origin.y + SPAN_M + STEP_M) / span)
	for tz in range(z0, z1 + 1):
		for tx in range(x0, x1 + 1):
			out.append(Vector2i(tx, tz))
	return out


# --- the drawn ground ----------------------------------------------------------------------------------------------

## A square grid read on its mesh's own triangles at world (x, z); NAN outside it or with no grid.
static func grid_height(grid: PackedFloat32Array, res: int, extent_m: float, x: float, z: float) -> float:
	if res < 2 or grid.size() < res * res or extent_m <= 0.0:
		return NAN
	var half := extent_m * 0.5
	if absf(x) > half or absf(z) > half:
		return NAN
	var gx := (x + half) / extent_m * float(res - 1)
	var gz := (z + half) / extent_m * float(res - 1)
	var i := clampi(int(gx), 0, res - 2)
	var j := clampi(int(gz), 0, res - 2)
	var u := clampf(gx - float(i), 0.0, 1.0)
	var v := clampf(gz - float(j), 0.0, 1.0)
	var k := j * res + i
	var h10 := grid[k + 1]
	var h01 := grid[k + res]
	if u + v <= 1.0:
		var h00 := grid[k]
		return h00 + u * (h10 - h00) + v * (h01 - h00)
	var h11 := grid[k + res + 1]
	return h11 + (1.0 - u) * (h01 - h11) + (1.0 - v) * (h10 - h11)


## The surface of the edited tile drawn at (x, z): the footing plus the tile's delta; NAN where none is.
static func tile_surface(inp: Dictionary, x: float, z: float) -> float:
	var tiles: Dictionary = inp.get("tiles", {})
	if tiles.is_empty():
		return NAN
	var gx := x / STEP_M
	var gz := z / STEP_M
	var i0 := floori(gx + 1e-6)
	var j0 := floori(gz + 1e-6)
	var fx := clampf(gx - float(i0), 0.0, 1.0)
	var fz := clampf(gz - float(j0), 0.0, 1.0)
	if fx < 1e-5:
		fx = 0.0
	if fz < 1e-5:
		fz = 0.0
	var tx := floori(float(i0) / float(TILE_CELLS))
	var tz := floori(float(j0) / float(TILE_CELLS))
	# A sample on a tile's edge belongs to the tile before it too.
	var xs: Array = [tx]
	if fx == 0.0 and i0 - tx * TILE_CELLS == 0:
		xs.append(tx - 1)
	var zs: Array = [tz]
	if fz == 0.0 and j0 - tz * TILE_CELLS == 0:
		zs.append(tz - 1)
	for cz: int in zs:
		for cx: int in xs:
			var key := Vector2i(cx, cz)
			if not tiles.has(key):
				continue
			var arr: PackedFloat32Array = tiles[key]
			if arr.size() < TILE_EDGE * TILE_EDGE:
				continue
			var li := i0 - cx * TILE_CELLS
			var lj := j0 - cz * TILE_CELLS
			var li1 := mini(li + 1, TILE_CELLS)
			var lj1 := mini(lj + 1, TILE_CELLS)
			var d00 := arr[lj * TILE_EDGE + li]
			var d10 := arr[lj * TILE_EDGE + li1]
			var d01 := arr[lj1 * TILE_EDGE + li]
			var d11 := arr[lj1 * TILE_EDGE + li1]
			var d := lerpf(lerpf(d00, d10, fx), lerpf(d01, d11, fx), fz)
			var base: Callable = inp.get("base", Callable())
			if not base.is_valid():
				return NAN
			return float(base.call(x, z)) + d
	return NAN


## The world height of what is drawn as ground at (x, z).
static func drawn_height(inp: Dictionary, x: float, z: float) -> float:
	var center := float(inp.get("center", 0.0))
	var h := NAN
	var det: Dictionary = inp.get("detail", {})
	if not det.is_empty():
		h = grid_height(det["grid"], int(det["res"]), float(det["extent_m"]), x, z)
	if is_nan(h):
		var co: Dictionary = inp.get("coarse", {})
		if not co.is_empty():
			var ext := float(co["extent_m"])
			var half := ext * 0.5
			h = grid_height(co["grid"], int(co["res"]), ext, clampf(x, -half, half), clampf(z, -half, half))
	if not is_nan(h):
		h -= center
	var t := tile_surface(inp, x, z)
	if is_nan(h):
		return 0.0 if is_nan(t) else t
	if is_nan(t):
		return h
	return maxf(h, t)


# --- the mask ---------------------------------------------------------------------------------------------------------

## Texels whose middle lies in `poly` take the smaller of their value and `value` in channel `ch` (0 R, 1 G).
static func fill_min(mask: PackedByteArray, origin: Vector2, poly: PackedVector2Array, value: int, ch: int = 0) -> void:
	var n := poly.size()
	if n < 3:
		return
	var lo := poly[0]
	var hi := poly[0]
	for p in poly:
		lo = lo.min(p)
		hi = hi.max(p)
	if hi.x < origin.x or hi.y < origin.y or lo.x > origin.x + SPAN_M or lo.y > origin.y + SPAN_M:
		return
	var r0 := clampi(floori((lo.y - origin.y) / CLEAR_M - 0.5), 0, CLEAR_PX - 1)
	var r1 := clampi(ceili((hi.y - origin.y) / CLEAR_M - 0.5), 0, CLEAR_PX - 1)
	var xs := PackedFloat32Array()
	for r in range(r0, r1 + 1):
		var zc := origin.y + (float(r) + 0.5) * CLEAR_M
		xs.clear()
		var a := poly[n - 1]
		for k in n:
			var b := poly[k]
			if (a.y <= zc and b.y > zc) or (b.y <= zc and a.y > zc):
				xs.append(a.x + (zc - a.y) / (b.y - a.y) * (b.x - a.x))
			a = b
		if xs.size() < 2:
			continue
		xs.sort()
		var row := r * CLEAR_PX * 2 + ch
		var m := 0
		while m + 1 < xs.size():
			var c0 := maxi(ceili((xs[m] - origin.x) / CLEAR_M - 0.5), 0)
			var c1 := mini(ceili((xs[m + 1] - origin.x) / CLEAR_M - 0.5) - 1, CLEAR_PX - 1)
			for c in range(c0, c1 + 1):
				var at := row + c * 2
				if mask[at] > value:
					mask[at] = value
			m += 2


## A disc, the same way (an evergreen's crown).
static func disc_min(mask: PackedByteArray, origin: Vector2, at: Vector2, radius: float, value: int, ch: int = 1) -> void:
	if at.x + radius < origin.x or at.y + radius < origin.y or at.x - radius > origin.x + SPAN_M or at.y - radius > origin.y + SPAN_M:
		return
	var r0 := clampi(floori((at.y - radius - origin.y) / CLEAR_M), 0, CLEAR_PX - 1)
	var r1 := clampi(ceili((at.y + radius - origin.y) / CLEAR_M), 0, CLEAR_PX - 1)
	for r in range(r0, r1 + 1):
		var dz := origin.y + (float(r) + 0.5) * CLEAR_M - at.y
		var w2 := radius * radius - dz * dz
		if w2 <= 0.0:
			continue
		var w := sqrt(w2)
		var c0 := maxi(ceili((at.x - w - origin.x) / CLEAR_M - 0.5), 0)
		var c1 := mini(floori((at.x + w - origin.x) / CLEAR_M - 0.5), CLEAR_PX - 1)
		var row := r * CLEAR_PX * 2 + ch
		for c in range(c0, c1 + 1):
			var k := row + c * 2
			if mask[k] > value:
				mask[k] = value


## The mask for a window: 2 bytes a texel, row 0 = the smallest z.
static func build_clear(inp: Dictionary, origin: Vector2) -> PackedByteArray:
	var mask := PackedByteArray()
	mask.resize(CLEAR_PX * CLEAR_PX * 2)
	mask.fill(255)
	var thin := int(round(PLOUGHED * 255.0))
	for p: Variant in inp.get("ploughed", []):
		if p is PackedVector2Array:
			fill_min(mask, origin, p, thin, 0)
	for p: Variant in inp.get("blocked", []):
		if p is PackedVector2Array:
			fill_min(mask, origin, p, 0, 0)
	var crowns: PackedFloat32Array = inp.get("crowns", PackedFloat32Array())
	var green := int(round(EVERGREEN * 255.0))
	var i := 0
	while i + 2 < crowns.size():
		disc_min(mask, origin, Vector2(crowns[i], crowns[i + 1]), crowns[i + 2], green, 1)
		i += 3
	return mask


## How much snow may lie at world (x, z), 0..1, from a built mask (its nearest texel); 1 outside the window.
static func allowed_at(mask: PackedByteArray, origin: Vector2, x: float, z: float, ch: int = 0) -> float:
	var c := floori((x - origin.x) / CLEAR_M)
	var r := floori((z - origin.y) / CLEAR_M)
	if c < 0 or r < 0 or c >= CLEAR_PX or r >= CLEAR_PX or mask.size() < CLEAR_PX * CLEAR_PX * 2:
		return 1.0
	return float(mask[(r * CLEAR_PX + c) * 2 + ch]) / 255.0


# --- a window ----------------------------------------------------------------------------------------------------------

## {ground PackedFloat32Array (VERTS x VERTS x 4: y, allowed, normal x, normal z), clear PackedByteArray,
##  y_min, y_max, origin}. `cancel` (optional) is asked once a row; true = give up ({} comes back).
static func build(inp: Dictionary, origin: Vector2, cancel: Callable = Callable()) -> Dictionary:
	var clear := build_clear(inp, origin)
	var ys := PackedFloat32Array()
	ys.resize(VERTS * VERTS)
	var y_min := INF
	var y_max := -INF
	for j in VERTS:
		if cancel.is_valid() and bool(cancel.call()):
			return {}
		var z := origin.y + float(j) * STEP_M
		for i in VERTS:
			var y := drawn_height(inp, origin.x + float(i) * STEP_M, z)
			ys[j * VERTS + i] = y
			y_min = minf(y_min, y)
			y_max = maxf(y_max, y)
	var ground := PackedFloat32Array()
	ground.resize(VERTS * VERTS * 4)
	var per := int(round(STEP_M / CLEAR_M))
	for j in VERTS:
		var jn := maxi(j - 1, 0)
		var jp := mini(j + 1, VERTS - 1)
		for i in VERTS:
			var im := maxi(i - 1, 0)
			var ip := mini(i + 1, VERTS - 1)
			var dx := (ys[j * VERTS + ip] - ys[j * VERTS + im]) / (float(ip - im) * STEP_M)
			var dz := (ys[jp * VERTS + i] - ys[jn * VERTS + i]) / (float(jp - jn) * STEP_M)
			var nrm := Vector3(-dx, 1.0, -dz).normalized()
			# The mean of the mask over the 2 m round the vertex (it stands on a texel corner).
			var sum := 0
			var cnt := 0
			for r in range(j * per - 2, j * per + 2):
				if r < 0 or r >= CLEAR_PX:
					continue
				for c in range(i * per - 2, i * per + 2):
					if c < 0 or c >= CLEAR_PX:
						continue
					sum += clear[(r * CLEAR_PX + c) * 2]
					cnt += 1
			var k := (j * VERTS + i) * 4
			ground[k] = ys[j * VERTS + i]
			ground[k + 1] = float(sum) / float(maxi(cnt, 1) * 255)
			ground[k + 2] = nrm.x
			ground[k + 3] = nrm.z
	return {"ground": ground, "clear": clear, "y_min": y_min, "y_max": y_max, "origin": origin}


## The ground height a built window holds at its vertex nearest world (x, z); NAN outside it.
static func ground_at(ground: PackedFloat32Array, origin: Vector2, x: float, z: float) -> float:
	var i := roundi((x - origin.x) / STEP_M)
	var j := roundi((z - origin.y) / STEP_M)
	if i < 0 or j < 0 or i >= VERTS or j >= VERTS or ground.size() < VERTS * VERTS * 4:
		return NAN
	return ground[(j * VERTS + i) * 4]


## The flat mesh every window draws: VERTS x VERTS vertices STEP_M apart from (0, 0), the same two triangles a
## square as the ground's. Its heights come from the window's texture in the shader.
static func mesh_arrays() -> Array:
	var verts := PackedVector3Array()
	verts.resize(VERTS * VERTS)
	for j in VERTS:
		for i in VERTS:
			verts[j * VERTS + i] = Vector3(float(i) * STEP_M, 0.0, float(j) * STEP_M)
	var idx := PackedInt32Array()
	idx.resize(CELLS * CELLS * 6)
	var k := 0
	for j in CELLS:
		for i in CELLS:
			var a := j * VERTS + i
			idx[k] = a
			idx[k + 1] = a + 1
			idx[k + 2] = a + VERTS
			idx[k + 3] = a + 1
			idx[k + 4] = a + VERTS + 1
			idx[k + 5] = a + VERTS
			k += 6
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = idx
	return arrays
