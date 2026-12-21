class_name SnowHold
extends RefCounted

## Where snow can lie (F-051 Phase 1): the HOLD MAP. Look only; nothing in the sim reads it.
##
## The ground mesh is too coarse to say where the cliffs are (353 m a vertex on a 90 km map), so
## a finer height source is turned into a texture the terrain shader reads:
##   R  bare: the share of the ground that is steeper than rock lets snow lie (D2: a SHARE, so
##      far mountains keep the right amount of dark rock through the mips)
##   G  hollow: 0.5 neutral, above it a gully or hollow (snow collects), below it a rib
##   B  scour: ridges and summits (wind clears them)
##   A  valid. R, G and B are PREMULTIPLIED by it (a texel with no ground is all zeros), so
##      bilinear and mip averages stay averages of the ground that is there; the reader divides.
##
## Two layers, one builder (D1): the FAR layer from Terrarium tiles over the whole map, cleaned
## (see `clean`), and the NEAR layer from the detail DEM the game already fetched, at its full
## 512 x 512. `from_grid` makes either from a height grid; `tile_partial` + `finish` make the
## far one from tiles that arrive one at a time.
##
## Pure and autoload-free: it runs on WorkerThreadPool tasks and under --script. It preloads
## elevation_service.gd for its statics, as FarTerrain does.

const ELEV := preload("res://core/terrain/elevation_service.gd")

const VERSION := 8
const TILE_PX := 256
## Ground metres of one equatorial pixel of a z0 tile (Web Mercator, 256 px tiles).
const EQ_PX_M := 156543.03

const FAR_PX_M := 35.0
const NEAR_PX_M := 17.0
const FAR_MAX_TILES := 144
## Terrarium pixels more than this from the base grid (after the median offset) are not ground we can trust.
const OUTLIER_M := 150.0
## A one-pixel step steeper than this is a seam between sources, not a cliff.
const STEP_MAX_DEG := 75.0
const GROW_PX := 2
## Past this much offset the tiles mix two height datums, and water may be stored in the other one: land
## 65 m too high beside a sea at 3 m makes a cliff of every shore (seen in real tiles).
const DATUM_MIN_M := 15.0
## Level water: a neighbour at the same height to this many metres.
const LEVEL_M := 0.05
## A step is a seam between the two datums when one side fits the base grid without the offset and the
## other with it, each within SEAM_FIT of the offset, the step itself is the offset to SEAM_STEP (the ground
## runs on across it) and the base grid is gentle there. Without the last two, real faces went too.
const SEAM_FIT := 0.25
const SEAM_STEP := 0.2
const SEAM_BASE_DEG := 5.0
## Water and seams grow by one pixel only: that is as far as the slope's central difference reads.
const GROW_DATUM_PX := 1
const OFFSET_ROUNDS := 2
## Pixel lattice the base grid is sampled on (the base is far coarser than a pixel).
const LATTICE_STEP := 4
const OFFSET_STRIDE := 8
## The offset is measured on land: the sea may be stored in the other datum, and on a coast it outvotes it.
const OFFSET_LAND_M := 5.0

## The rock rule: bare = smoothstep(from, to, slope degrees). An ESTIMATE (plan 1.1), tuned in 1b.
const BARE_FROM_DEG := 27.0
const BARE_TO_DEG := 42.0
## A texture side is the map over this many pixels of the source (a texel is a little coarser).
const TEXEL_PER_PX := 1.3
const SIDE_MIN := 256
## Hollow: (mean height round it - own height) / HOLLOW_RANGE_M, mean taken within about HOLLOW_RADIUS_M.
const HOLLOW_RADIUS_M := 100.0
const HOLLOW_RANGE_M := 12.0
## Scour: (own height - mean within about SCOUR_RADIUS_M) / SCOUR_RANGE_M, 0..1.
const SCOUR_RADIUS_M := 600.0
const SCOUR_RANGE_M := 60.0

## The terrain shader's rule (mirrored by core/snow/snow_map.gdshaderinc: edit both):
##   hold = slope_hold * (1 - bare) * (1 + HOLLOW_GAIN * hollow) * (1 - SCOUR_GAIN * scour * (1 - depth_t))
const HOLLOW_GAIN := 0.5
const SCOUR_GAIN := 0.6
const HOLD_MAX := 1.3
## The near map takes over from the far one over the last NEAR_BLEND of its own width.
const NEAR_BLEND := 0.10
## The terrain shader's snow_slope_min / _max defaults (the mesh slope as world-up dot).
const SLOPE_N_MIN := 0.45
const SLOPE_N_MAX := 0.80
const DEPTH_FULL_M := 1.5

## Phase 1b, the look (mirrored by the include's SNM_ constants of the same names: edit both).
## The hold is thresholded against a noise read from one small tiling texture (`noise_image`) at a
## few scales. The BROAD scale alone settles most pixels (`decide`); the finer ones are read only
## between its `lo` and `hi` (`cover_of`).
const NOISE_PX := 256
## The noise texture's spread about 0.5 (each channel), and its channels' cells in texels.
const NOISE_SD := 0.14
const NOISE_CELL_PX := 32
const NOISE_GRAIN_PX := 8
## The metres one tile covers at each scale.
const TILE_BROAD_M := 2600.0
const TILE_MID_M := 420.0
const TILE_FINE_M := 68.0
const TILE_GRAIN_M := 24.0
const W_MID := 0.8
const W_FINE := 0.6
const W_GRAIN := 0.35
## A scale fades between these mip levels and is not read past the second.
const LOD_FROM := 3.5
const LOD_TO := 5.5
const BIG_HOLLOW := 0.6
const BROAD_GAIN := 1.2
const BROAD_REACH := 0.24
const FINE_GAIN := 1.3
const FINE_REACH := 0.20
const EDGE_NEAR := 0.02
const EDGE_PX := 0.12
const EDGE_FAR := 0.15
## The hold at which half the ground is snow: under a thin cover, under a pack of DEPTH_FULL_M.
const MID_THIN := 0.70
const MID_DEEP := 0.58
## Steep ground (the mesh normal's up part from / to): ribs down the fall line, gullies.
const STEEP_FROM := 0.93
const STEEP_TO := 0.80
const RIB_M := 34.0
const RIB_LONG := 4.5
const RIB_AMP := 1.0
const GULLY_GAIN := 0.22
## Rock-free flat ground is snow whatever ridge the map sees there.
const FLAT_BARE := 4.0
## Ledges: level bands inside ground the map calls rock; a ledge holds snow.
const STRATA_M := 11.0
const STRATA_LONG := 7.0
const STRATA_WARP_M := 24.0
const STRATA_DIP := 0.15
const LEDGE_FROM := 0.22
const LEDGE_TO := 0.55
const LEDGE_SNOW := 0.34
const LEDGE_HOLD := 0.45
const POCKET_HOLD := 0.27
## Rock seen close: beds (shelves) and blocks (joints); snow caught in streaks along the beds.
const SHELF_M := 1.2
const SHELF_LONG := 10.0
const SHELF_DIP := 0.2
const JOINT_M := 3.0
const ROCK_SHARP := 0.7
const JOINT_TALL := 4.0
const CATCH_AT := 0.62
const CATCH_DEEP := 0.40
const CATCH_REACH := 0.30
const CATCH_GRAIN := 0.9
const CATCH_EDGE := 0.04
const SHELF_CATCH := 0.9
## The snowline: thin snow under deeper snow LINE_RISE_M higher up lies in patches (`patch_of`).
const LINE_RISE_M := 90.0
const LINE_DEPTH_M := 0.12
const PATCH_NOISE := 0.9
const PATCH_HOLLOW := 0.30
const PATCH_SCOUR := 0.25
const PATCH_MIN := 0.08
const PATCH_THIN := 0.85
## Estimates, tuned by eye on the mountain world.
const ROCK_MIX := 0.82
const ROCK_VAR := 0.32
const ROCK_BAND := 0.60
const ROCK_HUE := 0.12
const ROCK_ROUGH := 0.78
const WHITEN := 0.30
const SHADE_HOLLOW := 0.6
const SHADE_STEEP := 0.9
const SNOW_VAR := 0.07
const OPAQUE_M := 0.25
const ROUGH_CRUST := 0.56
const ROUGH_POWDER := 0.93

const CACHE_MAGIC := 0x31484E53   # "SNH1"
const CACHE_HEADER := 32
const FLAG_COMPLETE := 1


# --------------------------------------------------------------------------
# The rule (mirror of the shader)
# --------------------------------------------------------------------------

## The hold of a spot, 0 (bare) to HOLD_MAX. `n_y` is the mesh normal's world-up component, `bare`
## 0..1, `hollow` -1..1, `scour` 0..1, `depth_m` the pack.
static func hold(n_y: float, bare: float, hollow: float, scour: float, depth_m: float) -> float:
	var slope_hold := smoothstep(SLOPE_N_MIN, SLOPE_N_MAX, clampf(n_y, 0.0, 1.0))
	var depth_t := clampf(depth_m / DEPTH_FULL_M, 0.0, 1.0)
	var h := slope_hold * (1.0 - clampf(bare, 0.0, 1.0)) * (1.0 + HOLLOW_GAIN * clampf(hollow, -1.0, 1.0)) \
			* (1.0 - SCOUR_GAIN * clampf(scour, 0.0, 1.0) * (1.0 - depth_t))
	return clampf(h, 0.0, HOLD_MAX)


## The bare share of a slope (degrees).
static func bare_of_deg(deg: float) -> float:
	return smoothstep(BARE_FROM_DEG, BARE_TO_DEG, deg)


## The mip level of a read whose tile covers `tile_m` for a pixel `foot_m` wide (mirror of snm_noise_lod).
static func noise_lod(foot_m: float, tile_m: float) -> float:
	return log(maxf(foot_m * NOISE_PX / tile_m, 1.0)) / log(2.0)


## The share of a scale left at mip level `lod` (mirror of snm_scale_keep): 0 = not read.
static func scale_keep(lod: float) -> float:
	return 1.0 - smoothstep(LOD_FROM, LOD_TO, lod)


## The share of the finer scales a pixel `foot_m` wide has lost (0 near the camera, 1 far away).
static func noise_lost(foot_m: float) -> float:
	var km := scale_keep(noise_lod(foot_m, TILE_MID_M))
	var kf := scale_keep(noise_lod(foot_m, TILE_FINE_M))
	return 1.0 - (W_MID * km + W_FINE * kf) / (W_MID + W_FINE)


## What the broad noise alone settles (mirror of snm_decide): `broad` its deviation about 0.
## Vector3(the threshold before the finer scales, lo, hi): a hold at or under lo is rock and one at
## or over hi snow whatever the finer scales are.
static func decide(broad: float, depth_t: float, bias: float = 0.0) -> Vector3:
	var mid := lerpf(MID_THIN, MID_DEEP, clampf(depth_t, 0.0, 1.0))
	var tc := mid + clampf(broad * BROAD_GAIN, -BROAD_REACH, BROAD_REACH) - bias
	return Vector3(tc, minf(maxf(tc - FINE_REACH, 0.0), 1.0 - 2.0 * EDGE_FAR), maxf(minf(tc + FINE_REACH, 1.0), 2.0 * EDGE_FAR))


## How much of a spot is snow (mirror of snm_cover): `k` its hold, `tc` decide's threshold, `fine`
## the finer scales about 0, `lost` the share of them the distance faded out, `px` how far the
## threshold changes across a pixel.
static func cover_of(k: float, tc: float, fine: float, lost: float, px: float) -> float:
	var e := minf(EDGE_FAR, EDGE_NEAR + EDGE_PX * px + EDGE_FAR * lost * lost)
	var reach := maxf(FINE_REACH - e, 0.0)
	var t := clampf(tc + clampf(fine * FINE_GAIN, -reach, reach), e, 1.0 - e)
	return smoothstep(t - e, t + e, k)


## Thin snow as patches (mirror of snm_patch): `thin` = depth / OPAQUE_M, 0..1.
static func patch_of(thin: float, broad: float, fine: float, lost: float, px: float, hollow: float, scour: float) -> float:
	var e := minf(PATCH_MIN, EDGE_NEAR + EDGE_PX * px + EDGE_FAR * lost * lost)
	var p := clampf(0.5 + PATCH_NOISE * (BROAD_GAIN * broad + FINE_GAIN * fine) - PATCH_HOLLOW * hollow + PATCH_SCOUR * scour, PATCH_MIN + e, 1.0 - PATCH_MIN - e)
	return smoothstep(p - e, p + e, thin)


## One channel of the noise texture: `octaves` of periodic gradient noise from cells `cell_px` wide,
## each half as wide and `gain` as strong as the one before; about 0, not yet scaled.
static func _noise_channel(seed_n: int, cell_px: int, octaves: int, gain: float) -> PackedFloat32Array:
	var n := NOISE_PX
	var out := PackedFloat32Array()
	out.resize(n * n)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_n
	var amp := 1.0
	var cell := cell_px
	for o in octaves:
		var g := n / cell
		var gx := PackedFloat32Array()
		var gy := PackedFloat32Array()
		gx.resize(g * g)
		gy.resize(g * g)
		for i in g * g:
			var ang := rng.randf() * TAU
			gx[i] = cos(ang)
			gy[i] = sin(ang)
		var ia := PackedInt32Array()
		var ib := PackedInt32Array()
		var fa := PackedFloat32Array()
		var ua := PackedFloat32Array()
		ia.resize(n)
		ib.resize(n)
		fa.resize(n)
		ua.resize(n)
		for x in n:
			var p := (x + 0.5) / float(cell)
			var i0 := int(p)
			var f := p - i0
			ia[x] = i0 % g
			ib[x] = (i0 + 1) % g
			fa[x] = f
			ua[x] = f * f * f * (f * (f * 6.0 - 15.0) + 10.0)
		for y in n:
			var r0 := ia[y] * g
			var r1 := ib[y] * g
			var fy := fa[y]
			var uy := ua[y]
			var row := y * n
			for x in n:
				var c0 := ia[x]
				var c1 := ib[x]
				var fx := fa[x]
				var va := gx[r0 + c0] * fx + gy[r0 + c0] * fy
				var vb := gx[r0 + c1] * (fx - 1.0) + gy[r0 + c1] * fy
				var vc := gx[r1 + c0] * fx + gy[r1 + c0] * (fy - 1.0)
				var vd := gx[r1 + c1] * (fx - 1.0) + gy[r1 + c1] * (fy - 1.0)
				var top := va + (vb - va) * ua[x]
				out[row + x] += amp * (top + (vc + (vd - vc) * ua[x] - top) * uy)
		amp *= gain
		cell /= 2
	return out


## The noise texture's bytes, RGBA8, NOISE_PX square: R and G three octaves from NOISE_CELL_PX,
## B two from NOISE_GRAIN_PX, A 255. Every channel tiles, has mean 0.5 and spread NOISE_SD.
## Always the same bytes. About a second of script: call it on a worker.
static func noise_rgba() -> PackedByteArray:
	var n := NOISE_PX
	var out := PackedByteArray()
	out.resize(n * n * 4)
	out.fill(255)
	var plan := [[1151, NOISE_CELL_PX, 3], [2203, NOISE_CELL_PX, 3], [3307, NOISE_GRAIN_PX, 2]]
	for ch in 3:
		var v := _noise_channel(int(plan[ch][0]), int(plan[ch][1]), int(plan[ch][2]), 0.55)
		var mean := 0.0
		for i in n * n:
			mean += v[i]
		mean /= float(n * n)
		var sq := 0.0
		for i in n * n:
			sq += (v[i] - mean) * (v[i] - mean)
		var k := NOISE_SD / maxf(sqrt(sq / float(n * n)), 1e-6)
		for i in n * n:
			out[i * 4 + ch] = clampi(roundi((0.5 + (v[i] - mean) * k) * 255.0), 0, 255)
	return out


## The noise texture's image, with mipmaps (a mip is the plain mean, so a scale fades to 0.5).
static func noise_image() -> Image:
	var img := Image.create_from_data(NOISE_PX, NOISE_PX, false, Image.FORMAT_RGBA8, noise_rgba())
	img.generate_mipmaps()
	return img


## The hold the look thresholds (mirror of snm_look_hold): never under the mesh's own slope hold on
## ground the map calls rock-free.
static func look_hold(k: float, slope_hold: float, bare: float) -> float:
	return maxf(k, slope_hold * (1.0 - clampf(bare * FLAT_BARE, 0.0, 1.0)))


## The weights of the three fixed rib directions (0, 60, 120 degrees) for a slope falling toward
## `dir` (a unit vector in xz): at most two are above 0 and their squares sum to 1.
static func rib_weights(dir: Vector2) -> Vector3:
	var c := Vector3(dir.x, dir.dot(Vector2(0.5, 0.8660254)), dir.dot(Vector2(-0.5, 0.8660254)))
	var w := Vector3(maxf(c.x * c.x - 0.25, 0.0), maxf(c.y * c.y - 0.25, 0.0), maxf(c.z * c.z - 0.25, 0.0))
	return w / maxf(w.length(), 0.0001)


## How opaque lying snow is (mirror of snm_opacity).
static func opacity_of(strength: float, depth_t: float) -> float:
	return clampf(maxf(strength, depth_t * DEPTH_FULL_M / OPAQUE_M), 0.0, 1.0)


# --------------------------------------------------------------------------
# The plan
# --------------------------------------------------------------------------

## Which tiles cover a square, at the coarsest zoom whose ground pixel is <= `want_px_m`, dropping a
## zoom until at most `max_tiles` fit. {z, x0, y0, ntx, nty, tiles, px_m, want_px_m, fits, bbox}.
static func plan(lat: float, lon: float, half_m: float, want_px_m: float, max_tiles: int) -> Dictionary:
	var bbox := GeoMath.bbox_for(lat, lon, half_m)
	var grid_n := int(ceil(2.0 * half_m / maxf(want_px_m, 1.0))) + 1
	var p: Dictionary = ELEV.terrarium_plan(bbox, grid_n, max_tiles)
	p["px_m"] = px_m_at(lat, int(p["z"]))
	p["want_px_m"] = want_px_m
	p["fits"] = float(p["px_m"]) <= want_px_m * 1.0001
	p["bbox"] = bbox
	return p


## Ground metres of one pixel at a latitude and zoom.
static func px_m_at(lat: float, z: int) -> float:
	return EQ_PX_M * cos(deg_to_rad(lat)) / float(1 << z)


## Side of a texture for a square of `side_m` made from pixels `px_m` across, clamped to the tier's cap.
static func side_for(side_m: float, px_m: float, cap: int) -> int:
	var s := int(round(side_m / (TEXEL_PER_PX * maxf(px_m, 0.1))))
	s = clampi(s, SIDE_MIN, maxi(cap, SIDE_MIN))
	return s + (s & 1)


# --------------------------------------------------------------------------
# Tiles: where each pixel is, the offset, the cleaning
# --------------------------------------------------------------------------

## World position of a tile's pixel centres: {x: east metres of each column, z: south metres of each row,
## pm: ground metres of one pixel in each row}. The same frame the terrain uses (GeoMath.lonlat_to_local_m).
static func tile_axes(tile: Vector2i, z: int, lat: float, lon: float) -> Dictionary:
	var n := TILE_PX
	var mpd := GeoMath.meters_per_deg(lat)
	var scale := float(1 << z)
	var xs := PackedFloat32Array()
	var zs := PackedFloat32Array()
	var pm := PackedFloat32Array()
	xs.resize(n)
	zs.resize(n)
	pm.resize(n)
	for c in n:
		var fx := float(tile.x) + (float(c) + 0.5) / float(n)
		xs[c] = (fx / scale * 360.0 - 180.0 - lon) * mpd.x
	for r in n:
		var fy := float(tile.y) + (float(r) + 0.5) / float(n)
		var la: float = ELEV.terrarium_tile_y_to_lat(fy, z)
		zs[r] = (lat - la) * mpd.y
		pm[r] = EQ_PX_M * cos(deg_to_rad(la)) / scale
	return {"x": xs, "z": zs, "pm": pm}


## The base grid (a Dictionary {grid, cols, rows, half_m}) at a world position, metres above the sea.
static func base_at(base: Dictionary, x: float, z: float) -> float:
	var half := float(base["half_m"])
	return _bilinear(base["grid"], int(base["cols"]), int(base["rows"]),
			clampf(x / (2.0 * half) + 0.5, 0.0, 1.0), clampf(z / (2.0 * half) + 0.5, 0.0, 1.0))


static func _bilinear(g: PackedFloat32Array, cols: int, rows: int, u: float, v: float) -> float:
	var fx := u * float(cols - 1)
	var fy := v * float(rows - 1)
	var x0 := int(floor(fx))
	var y0 := int(floor(fy))
	var x1 := mini(x0 + 1, cols - 1)
	var y1 := mini(y0 + 1, rows - 1)
	var tx := fx - float(x0)
	var ty := fy - float(y0)
	return lerpf(lerpf(g[y0 * cols + x0], g[y0 * cols + x1], tx), lerpf(g[y1 * cols + x0], g[y1 * cols + x1], tx), ty)


## The base grid on a 65 x 65 lattice of a tile's pixels (every LATTICE_STEP, the last node on pixel 255).
static func _base_lattice(ax: Dictionary, base: Dictionary) -> PackedFloat32Array:
	var nodes := _nodes()
	var xs: PackedFloat32Array = ax["x"]
	var zs: PackedFloat32Array = ax["z"]
	var m := nodes.size()
	var out := PackedFloat32Array()
	out.resize(m * m)
	for j in m:
		var zz := zs[nodes[j]]
		for i in m:
			out[j * m + i] = base_at(base, xs[nodes[i]], zz)
	return out


static func _nodes() -> PackedInt32Array:
	var nodes := PackedInt32Array()
	var i := 0
	while i * LATTICE_STEP < TILE_PX - 1:
		nodes.append(i * LATTICE_STEP)
		i += 1
	nodes.append(TILE_PX - 1)
	return nodes


## Differences (pixel height - base grid) on a sparse lattice of a tile: the samples the offset is the
## median of. Finite ones on land only.
static func offset_samples(heights: PackedFloat32Array, tile: Vector2i, z: int, base: Dictionary) -> PackedFloat32Array:
	var ax := tile_axes(tile, z, float(base["lat"]), float(base["lon"]))
	var lat_b := _base_lattice(ax, base)
	var nodes := _nodes()
	var m := nodes.size()
	var out := PackedFloat32Array()
	var j := 0
	while j < m:
		var i := 0
		while i < m:
			var h := heights[nodes[j] * TILE_PX + nodes[i]]
			if is_finite(h) and lat_b[j * m + i] > OFFSET_LAND_M:
				out.append(h - lat_b[j * m + i])
			i += OFFSET_STRIDE / LATTICE_STEP
		j += OFFSET_STRIDE / LATTICE_STEP
	return out


static func median(v: PackedFloat32Array) -> float:
	if v.is_empty():
		return NAN
	var s := v.duplicate()
	s.sort()
	var k := s.size() / 2
	return s[k] if s.size() % 2 == 1 else (s[k - 1] + s[k]) * 0.5


## The datum offset of the whole map: the median of the pooled differences, twice, the second time
## over only those within OUTLIER_M of the first (the sea and a bad patch must not pull it).
static func robust_offset(samples: PackedFloat32Array) -> float:
	var m := median(samples)
	if not is_finite(m):
		return NAN
	for _k in OFFSET_ROUNDS - 1:
		var kept := PackedFloat32Array()
		for d in samples:
			if absf(d - m) <= OUTLIER_M:
				kept.append(d)
		if kept.is_empty():
			break
		m = median(kept)
	return m


## One tile's median difference from the base grid (the service pools samples instead: a per-tile median
## would hide a tile that is mostly one bad patch). NAN with no ground.
static func offset_of(heights: PackedFloat32Array, tile: Vector2i, z: int, base: Dictionary) -> float:
	return median(offset_samples(heights, tile, z, base))


## Which pixels of a tile to use (1) once the cleaning has run (0 = dropped, 2 = water of the other datum):
##   - level water that fits the base grid better WITHOUT the offset (DATUM_MIN_M and up): dropped;
##   - not a number, or more than OUTLIER_M from the base grid after `offset_m` is taken off: dropped;
##   - both pixels of a one-pixel step steeper than STEP_MAX_DEG: dropped (a seam between sources);
##   - both pixels of a seam between the two datums (SEAM_FIT): dropped;
##   - everything within GROW_PX pixels of a dropped one: dropped.
## A real 65 degree face is kept; a patch of another source and its edge go. At a tile's edge the
## neighbour is not known, so growth stops there.
static func clean(heights: PackedFloat32Array, tile: Vector2i, z: int, base: Dictionary, offset_m: float) -> PackedByteArray:
	var n := TILE_PX
	var ax := tile_axes(tile, z, float(base["lat"]), float(base["lon"]))
	var pm: PackedFloat32Array = ax["pm"]
	var lat_b := _base_lattice(ax, base)
	var nodes := _nodes()
	var m := nodes.size()
	var drop := PackedByteArray()
	drop.resize(n * n)
	var water := PackedByteArray()
	water.resize(n * n)
	var datum := PackedByteArray()   # water and seams of the other datum
	datum.resize(n * n)
	var mixed := absf(offset_m) >= DATUM_MIN_M
	var res := PackedFloat32Array()   # height less the base grid, only where two datums mix
	if mixed:
		res.resize(n * n)
	# Column and row positions on the lattice.
	var ci := PackedInt32Array()
	var cw := PackedFloat32Array()
	ci.resize(n)
	cw.resize(n)
	for c in n:
		var i0 := mini(c / LATTICE_STEP, m - 2)
		ci[c] = i0
		cw[c] = float(c - nodes[i0]) / float(nodes[i0 + 1] - nodes[i0])
	for r in n:
		var j0 := mini(r / LATTICE_STEP, m - 2)
		var wy := float(r - nodes[j0]) / float(nodes[j0 + 1] - nodes[j0])
		var row := r * n
		for c in n:
			var h := heights[row + c]
			if not is_finite(h):
				drop[row + c] = 1
				continue
			var i0 := ci[c]
			var wx := cw[c]
			var top := lerpf(lat_b[j0 * m + i0], lat_b[j0 * m + i0 + 1], wx)
			var bot := lerpf(lat_b[(j0 + 1) * m + i0], lat_b[(j0 + 1) * m + i0 + 1], wx)
			var raw := h - lerpf(top, bot, wy)
			if mixed:
				res[row + c] = raw
			if absf(raw - offset_m) > OUTLIER_M:
				drop[row + c] = 1
			elif mixed and absf(raw) < absf(raw - offset_m) and _level(heights, n, r, c):
				datum[row + c] = 1
				water[row + c] = 1
	var tan_lim := tan(deg_to_rad(STEP_MAX_DEG))
	var tan_base := tan(deg_to_rad(SEAM_BASE_DEG))
	for r in n:
		var lim := tan_lim * pm[r]
		var seam_lim := tan_base * pm[r]
		var row := r * n
		for c in n - 1:
			var a := heights[row + c]
			var b := heights[row + c + 1]
			if is_finite(a) and is_finite(b) and absf(b - a) > lim:
				drop[row + c] = 1
				drop[row + c + 1] = 1
			elif mixed and _seam(res[row + c], res[row + c + 1], b - a, offset_m, seam_lim):
				datum[row + c] = 1
				datum[row + c + 1] = 1
		if r < n - 1:
			for c in n:
				var a := heights[row + c]
				var b := heights[row + n + c]
				if is_finite(a) and is_finite(b) and absf(b - a) > lim:
					drop[row + c] = 1
					drop[row + n + c] = 1
				elif mixed and _seam(res[row + c], res[row + n + c], b - a, offset_m, seam_lim):
					datum[row + c] = 1
					datum[row + n + c] = 1
	var grown := _grow(drop, n, GROW_PX)
	if mixed:
		var g1 := _grow(datum, n, GROW_DATUM_PX)
		for i in n * n:
			grown[i] = grown[i] | g1[i]
	var use := PackedByteArray()
	use.resize(n * n)
	for i in n * n:
		use[i] = 2 if water[i] == 1 else 1 - grown[i]
	return use


## Two neighbours' heights less the base grid: one in the base's own datum, the other `off` away from it.
## `step` = the height between them, `base_lim` the most the base grid may climb over one pixel there.
static func _seam(a: float, b: float, step: float, off: float, base_lim: float) -> bool:
	if absf(absf(step) - absf(off)) > absf(off) * SEAM_STEP or absf(step - (b - a)) > base_lim:
		return false
	var q := absf(off) * SEAM_FIT
	return (absf(a) < q and absf(b - off) < q) or (absf(b) < q and absf(a - off) < q)


## One of the four neighbours is at the same height: water, or ground as flat as it.
static func _level(h: PackedFloat32Array, n: int, r: int, c: int) -> bool:
	var i := r * n + c
	return (c > 0 and absf(h[i - 1] - h[i]) < LEVEL_M) or (c < n - 1 and absf(h[i + 1] - h[i]) < LEVEL_M) \
			or (r > 0 and absf(h[i - n] - h[i]) < LEVEL_M) or (r < n - 1 and absf(h[i + n] - h[i]) < LEVEL_M)


## A mask (1 = set) grown by `r` pixels in x, then in y (a square).
static func _grow(mask: PackedByteArray, n: int, r: int) -> PackedByteArray:
	var a := _grow_rows(mask, n, r, false)
	return _grow_rows(a, n, r, true)


static func _grow_rows(mask: PackedByteArray, n: int, r: int, columns: bool) -> PackedByteArray:
	var out := mask.duplicate()
	var step := n if columns else 1
	for line in n:
		var base := line if columns else line * n
		var last := -1000000
		for k in n:
			if mask[base + k * step] == 1:
				last = k
			if k - last <= r:
				out[base + k * step] = 1
		last = 1000000
		for k in range(n - 1, -1, -1):
			if mask[base + k * step] == 1:
				last = k
			if last - k <= r:
				out[base + k * step] = 1
	return out


## One tile as sums over the texture's texels: {rect (texels, in the texture of side px), bare (sum of the
## bare share), n (pixels counted, capped at 255), hrect (texels of the half resolution map), h (sum of
## heights), hn, pxm (ground metres of a pixel), land, dropped (land pixels inside the map, and those the
## cleaning took)}. A pixel not in `use` counts for nothing. Slope: central differences, one-sided at the
## tile's edge. Not the mean slope: the mean of `bare` (D2).
static func tile_partial(heights: PackedFloat32Array, tile: Vector2i, z: int, lat: float, lon: float,
		half_m: float, px: int, use: PackedByteArray) -> Dictionary:
	var n := TILE_PX
	var side := 2.0 * half_m
	var ax := tile_axes(tile, z, lat, lon)
	var xs: PackedFloat32Array = ax["x"]
	var zs: PackedFloat32Array = ax["z"]
	var pm: PackedFloat32Array = ax["pm"]
	var tcol := PackedInt32Array()
	var trow := PackedInt32Array()
	tcol.resize(n)
	trow.resize(n)
	var c_min := 1 << 30
	var c_max := -1
	var r_min := 1 << 30
	var r_max := -1
	for c in n:
		var t := int(floor((xs[c] / side + 0.5) * float(px)))
		if t < 0 or t >= px:
			t = -1
		else:
			c_min = mini(c_min, t)
			c_max = maxi(c_max, t)
		tcol[c] = t
	for r in n:
		var t := int(floor((zs[r] / side + 0.5) * float(px)))
		if t < 0 or t >= px:
			t = -1
		else:
			r_min = mini(r_min, t)
			r_max = maxi(r_max, t)
		trow[r] = t
	var pxm := 0.0
	for r in n:
		pxm += pm[r]
	pxm /= float(n)
	if c_max < 0 or r_max < 0:
		return {"rect": Rect2i(0, 0, 0, 0), "bare": PackedFloat32Array(), "n": PackedByteArray(),
				"hrect": Rect2i(0, 0, 0, 0), "h": PackedFloat32Array(), "hn": PackedByteArray(),
				"pxm": pxm, "land": 0, "dropped": 0}
	var w := c_max - c_min + 1
	var hh := r_max - r_min + 1
	var hx0 := c_min >> 1
	var hy0 := r_min >> 1
	var hw := (c_max >> 1) - hx0 + 1
	var hhh := (r_max >> 1) - hy0 + 1
	var bare := PackedFloat32Array()
	var cnt := PackedByteArray()
	var hs := PackedFloat32Array()
	var hn := PackedByteArray()
	bare.resize(w * hh)
	cnt.resize(w * hh)
	hs.resize(hw * hhh)
	hn.resize(hw * hhh)
	var g30 := tan(deg_to_rad(BARE_FROM_DEG))
	var g45 := tan(deg_to_rad(BARE_TO_DEG))
	var land := 0
	var dropped := 0
	for r in n:
		var tr := trow[r]
		if tr < 0:
			continue
		var r0 := maxi(r - 1, 0)
		var r1 := mini(r + 1, n - 1)
		var inv_x := 1.0 / pm[r]
		var inv_y := 1.0 / (float(r1 - r0) * pm[r])
		var row := r * n
		var kr := (tr - r_min) * w
		var hr := ((tr >> 1) - hy0) * hw
		for c in n:
			var tc := tcol[c]
			if tc < 0:
				continue
			var i := row + c
			var h := heights[i]
			if h > 0.5 and use[i] != 2:
				land += 1
				if use[i] == 0:
					dropped += 1
			if use[i] != 1:
				continue
			var c0 := maxi(c - 1, 0)
			var c1 := mini(c + 1, n - 1)
			var dzdx := (heights[row + c1] - heights[row + c0]) * inv_x / float(c1 - c0)
			var dzdy := (heights[r1 * n + c] - heights[r0 * n + c]) * inv_y
			var g := sqrt(dzdx * dzdx + dzdy * dzdy)
			var b := 0.0
			if g >= g45:
				b = 1.0
			elif g > g30:
				b = bare_of_deg(rad_to_deg(atan(g)))
			var k := kr + tc - c_min
			bare[k] += b
			if cnt[k] < 255:
				cnt[k] += 1
			var hk := hr + (tc >> 1) - hx0
			hs[hk] += h
			if hn[hk] < 255:
				hn[hk] += 1
	return {"rect": Rect2i(c_min, r_min, w, hh), "bare": bare, "n": cnt,
			"hrect": Rect2i(hx0, hy0, hw, hhh), "h": hs, "hn": hn,
			"pxm": pxm, "land": land, "dropped": dropped}


## The sums of the tiles' partials as they arrive (so a worker adds one at a time and none are kept).
## Sums are float64 so the order the tiles come in does not change a byte.
class Acc extends RefCounted:
	var px := 0
	var hpx := 0
	var bare := PackedFloat64Array()
	var cnt := PackedInt32Array()
	var hs := PackedFloat64Array()
	var hn := PackedInt32Array()
	var pxm_sum := 0.0
	var pxm_n := 0
	var land := 0
	var dropped := 0
	var tiles := 0

	func _init(p_px: int = 0) -> void:
		px = p_px
		hpx = (p_px + 1) / 2
		bare.resize(px * px)
		cnt.resize(px * px)
		hs.resize(hpx * hpx)
		hn.resize(hpx * hpx)

	func add(p: Dictionary) -> void:
		tiles += 1
		pxm_sum += float(p.get("pxm", 0.0))
		pxm_n += 1
		land += int(p.get("land", 0))
		dropped += int(p.get("dropped", 0))
		var rc: Rect2i = p["rect"]
		if rc.size.x > 0:
			var pb: PackedFloat32Array = p["bare"]
			var pn: PackedByteArray = p["n"]
			for yy in rc.size.y:
				var src := yy * rc.size.x
				var dst := (rc.position.y + yy) * px + rc.position.x
				for xx in rc.size.x:
					bare[dst + xx] += pb[src + xx]
					cnt[dst + xx] += pn[src + xx]
		var hr: Rect2i = p["hrect"]
		if hr.size.x > 0:
			var ph: PackedFloat32Array = p["h"]
			var phn: PackedByteArray = p["hn"]
			for yy in hr.size.y:
				var src2 := yy * hr.size.x
				var dst2 := (hr.position.y + yy) * hpx + hr.position.x
				for xx in hr.size.x:
					hs[dst2 + xx] += ph[src2 + xx]
					hn[dst2 + xx] += phn[src2 + xx]

	## The texture. A texel with under a quarter of the pixels it should hold is not ground (A = 0).
	func rgba(half_m: float) -> PackedByteArray:
		var pxm := pxm_sum / float(maxi(pxm_n, 1))
		var texel_m := 2.0 * half_m / float(px)
		var ratio := texel_m / maxf(pxm, 0.1)
		var need := maxf(0.25 * ratio * ratio, 1.0)
		var b := PackedFloat32Array()
		b.resize(px * px)
		for i in px * px:
			b[i] = float(bare[i] / float(cnt[i])) if float(cnt[i]) >= need else NAN
		var hm := PackedFloat32Array()
		hm.resize(hpx * hpx)
		for i in hpx * hpx:
			hm[i] = float(hs[i] / float(hn[i])) if hn[i] > 0 else NAN
		return SnowHold.assemble(b, px, hm, hpx, 2.0 * texel_m)


## The texture from the tiles' partials, in any order: RGBA8, premultiplied (see the top).
static func finish(partials: Array, px: int, half_m: float) -> PackedByteArray:
	var acc := Acc.new(px)
	for p: Dictionary in partials:
		acc.add(p)
	return acc.rgba(half_m)


## From a height grid (`res` x `res` vertices, north row first, vertices on the square's edges,
## `extent_m` across, as every DEM here): the same texture. Used for the near layer (the detail DEM at its
## full size) and as the far layer's stand-in before the tiles land, or for good where the grid is fine.
static func from_grid(grid: PackedFloat32Array, res: int, extent_m: float, px: int) -> PackedByteArray:
	var hpx := (px + 1) / 2
	var sp := extent_m / float(maxi(res - 1, 1))
	var bare_v := PackedFloat32Array()
	bare_v.resize(res * res)
	var g30 := tan(deg_to_rad(BARE_FROM_DEG))
	var g45 := tan(deg_to_rad(BARE_TO_DEG))
	for r in res:
		var r0 := maxi(r - 1, 0)
		var r1 := mini(r + 1, res - 1)
		for c in res:
			var c0 := maxi(c - 1, 0)
			var c1 := mini(c + 1, res - 1)
			var dzdx := (grid[r * res + c1] - grid[r * res + c0]) / (float(c1 - c0) * sp)
			var dzdy := (grid[r1 * res + c] - grid[r0 * res + c]) / (float(r1 - r0) * sp)
			var g := sqrt(dzdx * dzdx + dzdy * dzdy)
			var b := 0.0
			if g >= g45:
				b = 1.0
			elif g > g30:
				b = bare_of_deg(rad_to_deg(atan(g)))
			bare_v[r * res + c] = b
	var bare := _resample(bare_v, res, px)
	var hm := _resample(grid, res, hpx)
	return assemble(bare, px, hm, hpx, 2.0 * extent_m / float(px))


## A res x res grid sampled bilinearly at the centres of an n x n set of texels over the same square
## (vertices on its edges). Separable, so a 2048 map from a 256 grid is a few million steps.
static func _resample(src: PackedFloat32Array, res: int, n: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n * n)
	var x0 := PackedInt32Array()
	var x1 := PackedInt32Array()
	var tx := PackedFloat32Array()
	x0.resize(n)
	x1.resize(n)
	tx.resize(n)
	for i in n:
		var f := clampf((float(i) + 0.5) / float(n) * float(res - 1), 0.0, float(res - 1))
		var a := mini(int(floor(f)), res - 1)
		x0[i] = a
		x1[i] = mini(a + 1, res - 1)
		tx[i] = f - float(a)
	var tmp := PackedFloat32Array()
	tmp.resize(res)
	for j in n:
		var fy := clampf((float(j) + 0.5) / float(n) * float(res - 1), 0.0, float(res - 1))
		var y0 := mini(int(floor(fy)), res - 1)
		var y1 := mini(y0 + 1, res - 1)
		var ty := fy - float(y0)
		for x in res:
			tmp[x] = lerpf(src[y0 * res + x], src[y1 * res + x], ty)
		var row := j * n
		for i in n:
			out[row + i] = lerpf(tmp[x0[i]], tmp[x1[i]], tx[i])
	return out


## Bare share (px x px, NAN where there is no ground) and mean height (hpx x hpx, NAN likewise) to the
## RGBA8 the shader reads. `texel_half_m` is the side of one cell of the half resolution map.
static func assemble(bare: PackedFloat32Array, px: int, h: PackedFloat32Array, hpx: int, texel_half_m: float) -> PackedByteArray:
	var cells := hpx * hpx
	var hv := PackedFloat32Array()
	var vv := PackedFloat32Array()
	hv.resize(cells)
	vv.resize(cells)
	for i in cells:
		var v := h[i]
		if is_finite(v):
			hv[i] = v
			vv[i] = 1.0
	var hollow_mean := _blur(hv, vv, hpx, HOLLOW_RADIUS_M / maxf(texel_half_m, 0.1))
	var scour_mean := _blur(hv, vv, hpx, SCOUR_RADIUS_M / maxf(texel_half_m, 0.1))
	var gb := PackedByteArray()
	gb.resize(cells * 3)
	for i in cells:
		var k := i * 3
		if vv[i] > 0.0:
			var x := clampf((hollow_mean[i] - hv[i]) / HOLLOW_RANGE_M, -1.0, 1.0)
			var s := clampf((hv[i] - scour_mean[i]) / SCOUR_RANGE_M, 0.0, 1.0)
			gb[k + 1] = int(round((0.5 + 0.5 * x) * 255.0))
			gb[k + 2] = int(round(s * 255.0))
		else:
			gb[k + 1] = 128
	var img := Image.create_from_data(hpx, hpx, false, Image.FORMAT_RGB8, gb)
	if hpx != px:
		img.resize(px, px, Image.INTERPOLATE_BILINEAR)
	var gdata := img.get_data()
	var out := PackedByteArray()
	out.resize(px * px * 4)
	for i in px * px:
		var b := bare[i]
		if not is_finite(b):
			continue
		var k := i * 4
		out[k] = int(round(clampf(b, 0.0, 1.0) * 255.0))
		out[k + 1] = gdata[i * 3 + 1]
		out[k + 2] = gdata[i * 3 + 2]
		out[k + 3] = 255
	return out


## The mean of a map over about `radius_texels`, taking only the cells that hold ground into it
## (normalised convolution: a mean of the cells that are there, not pulled toward zero by the ones that are not).
static func _blur(hv: PackedFloat32Array, vv: PackedFloat32Array, n: int, radius_texels: float) -> PackedFloat32Array:
	var f := maxi(2, int(round(radius_texels)))
	var m := maxi(n / f, 1)
	var a := Image.create_from_data(n, n, false, Image.FORMAT_RF, hv.to_byte_array())
	var b := Image.create_from_data(n, n, false, Image.FORMAT_RF, vv.to_byte_array())
	a.resize(m, m, Image.INTERPOLATE_BILINEAR)
	b.resize(m, m, Image.INTERPOLATE_BILINEAR)
	a.resize(n, n, Image.INTERPOLATE_BILINEAR)
	b.resize(n, n, Image.INTERPOLATE_BILINEAR)
	var ah := a.get_data().to_float32_array()
	var bh := b.get_data().to_float32_array()
	var out := PackedFloat32Array()
	out.resize(n * n)
	for i in n * n:
		out[i] = ah[i] / bh[i] if bh[i] > 1e-4 else hv[i]
	return out


# --------------------------------------------------------------------------
# The cache file: header + zstd RGBA8
# --------------------------------------------------------------------------

## magic u32, version u16, flags u16 (1 = every tile arrived), px u32, zoom i32 (0 = made from a grid),
## stamp i64 (what the layer was made from: a grid's hash for the near layer, 0 for the far one),
## raw size u32, packed size u32, then the packed bytes.
static func encode_cache(rgba: PackedByteArray, px: int, zoom: int, complete: bool, stamp: int) -> PackedByteArray:
	var packed := rgba.compress(FileAccess.COMPRESSION_ZSTD)
	var sp := StreamPeerBuffer.new()
	sp.put_u32(CACHE_MAGIC)
	sp.put_u16(VERSION)
	sp.put_u16(FLAG_COMPLETE if complete else 0)
	sp.put_u32(px)
	sp.put_32(zoom)
	sp.put_64(stamp)
	sp.put_u32(rgba.size())
	sp.put_u32(packed.size())
	sp.put_data(packed)
	return sp.data_array


## {px, zoom, complete, stamp, rgba}, or {} for anything that is not a whole, current file.
static func decode_cache(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < CACHE_HEADER:
		return {}
	var sp := StreamPeerBuffer.new()
	sp.data_array = bytes
	if sp.get_u32() != CACHE_MAGIC or sp.get_u16() != VERSION:
		return {}
	var flags := sp.get_u16()
	var px := sp.get_u32()
	var zoom := sp.get_32()
	var stamp := sp.get_64()
	var raw := sp.get_u32()
	var psize := sp.get_u32()
	if px < 16 or px > 8192 or raw != px * px * 4 or bytes.size() != CACHE_HEADER + psize:
		return {}
	var packed := bytes.slice(CACHE_HEADER)
	var rgba := packed.decompress(raw, FileAccess.COMPRESSION_ZSTD)
	if rgba.size() != raw:
		return {}
	return {"px": px, "zoom": zoom, "complete": (flags & FLAG_COMPLETE) != 0, "stamp": stamp, "rgba": rgba}
