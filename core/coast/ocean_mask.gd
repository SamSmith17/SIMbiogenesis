class_name OceanMask
extends RefCounted

## Where the ocean is on a height grid, and a seabed for DEMs that have none —
## pure and worker-thread safe.
##
## The DEMs a keyed player gets flatten the sea: OpenTopography's USGS 3DEP /
## COP90 / SRTMGL1 at exactly 0 (NAVD88 or EGM ≈ MSL), SRTMGL3 as NoData. At
## South Beach OR the USGS sea is 1.12 m BELOW local mean sea level, so a tide
## drawn on it shows no low water at all (Phase 0: 0 % wet at MLLW). Only the
## keyless Terrarium tiles carry ETOPO-class bathymetry (~1.8 km cells).
##
## THE SEA is the set of cells at or below `sea_y` + `tol` (or NoData) that are
## 4-connected to the grid's border — edge-seeded, so a sub-zero basin behind a
## ridge (a polder, a closed sea) is not ocean. A DEM whose sea is mostly deeper
## than SEA_DEEP_M has real bathymetry and is left alone.
##
## THE SEABED under a flat DEM sea (tier "schematic") is Dean's equilibrium
## beach profile h = A·d^(2/3) (Dean 1991; A = 0.1 m^(1/3) for fine sand,
## D50 ≈ 0.2 mm) out to the depth of closure HC (Hallermeier 1981; ~8 m on a
## moderate-energy coast), then a gentle inner-shelf slope. d is the distance
## from the nearest land cell. Offshore it blends into Terrarium depths where
## those are known (1–3 km out — Terrarium is too coarse to trust nearshore).
## Only sea cells move; land is never touched, and the result is never higher
## than the DEM.
##
## Grids are row-major, row = z (north first), column = x, centred on the
## site — the layout of every TerrainLoader grid.

const TOL_M := 0.05
## A seeded sea mostly deeper than this is real bathymetry.
const SEA_DEEP_M := 2.0
## Fewer seeds than this share = no sea on the grid.
const MIN_SEA_FRACTION := 0.005
const DEAN_A := 0.1
const CLOSURE_DEPTH_M := 8.0
const SHELF_SLOPE := 0.0033
## Terrarium is used only past this distance from shore, fully past the next.
const BATHY_BLEND_FROM_M := 1000.0
const BATHY_BLEND_TO_M := 3000.0
const MAX_DEPTH_M := 200.0


## Seed cells: NaN, or ≤ sea_y + tol, 4-connected to the border.
static func edge_seeds(h: PackedFloat32Array, cols: int, rows: int, sea_y: float = 0.0,
		tol: float = TOL_M) -> PackedByteArray:
	var s := PackedByteArray()
	s.resize(cols * rows)
	# A grid not loaded yet (Walton's base DEM during the bench) has no sea.
	if cols <= 0 or rows <= 0 or h.size() < cols * rows:
		return s
	var q := PackedInt32Array()
	for c in cols:
		q.append(c)
		q.append((rows - 1) * cols + c)
	for r in rows:
		q.append(r * cols)
		q.append(r * cols + cols - 1)
	var head := 0
	var lim := sea_y + tol
	while head < q.size():
		var i := q[head]
		head += 1
		if s[i] == 1:
			continue
		var v := h[i]
		if not (is_nan(v) or v <= lim):
			continue
		s[i] = 1
		var r := i / cols
		var c := i - r * cols
		if c > 0: q.append(i - 1)
		if c < cols - 1: q.append(i + 1)
		if r > 0: q.append(i - cols)
		if r < rows - 1: q.append(i + cols)
	return s


## {seeds, count, fraction, sea, bathy (real seabed already), flat}.
## Edge-connected low ground alone is not sea: the Imperial Valley reaches
## Bombay Beach's grid border at −40 to −70 m. It is sea when it is a DEM's
## FLAT sea (most seeds NoData or within TOL_M of sea level) or real ocean
## bathymetry (somewhere deeper than OCEAN_DEEP_M). A Terrarium coast whose
## window never gets that deep is left to the network to confirm (a tide
## station or a marine model answering for the site).
const OCEAN_DEEP_M := 150.0


static func analyse(h: PackedFloat32Array, cols: int, rows: int, sea_y: float = 0.0) -> Dictionary:
	var seeds := edge_seeds(h, cols, rows, sea_y)
	var count := 0
	var deep := 0
	var flatn := 0
	var lo := INF
	for i in seeds.size():
		if seeds[i] == 1:
			count += 1
			var v := h[i]
			if is_nan(v) or absf(v - sea_y) <= TOL_M:
				flatn += 1
			elif v < sea_y - SEA_DEEP_M:
				deep += 1
			if not is_nan(v):
				lo = minf(lo, v)
	var frac := float(count) / float(maxi(cols * rows, 1))
	var enough := count >= 8 and frac >= MIN_SEA_FRACTION
	var flat := enough and float(flatn) >= 0.3 * float(count)
	var bathy := enough and not flat and float(deep) >= 0.5 * float(count)
	var ocean_deep := bathy and lo < sea_y - OCEAN_DEEP_M
	return {"seeds": seeds, "count": count, "fraction": frac, "sea": flat or ocean_deep,
		"bathy": bathy, "flat": flat, "low_component": enough}


## Metres from each seed cell to the nearest non-seed (land) cell: a two-pass
## 3-4 chamfer (Borgefors 1986), within ~8 % of Euclidean. 0 on land.
static func distance_to_land(seeds: PackedByteArray, cols: int, rows: int, cell_m: float) -> PackedFloat32Array:
	var big := 1.0e9
	var d := PackedFloat32Array()
	d.resize(cols * rows)
	var any_land := false
	for i in d.size():
		if seeds[i] == 1:
			d[i] = big
		else:
			d[i] = 0.0
			any_land = true
	if not any_land:
		d.fill(big)
		return d
	var a := 1.0
	var b := 1.4
	for r in rows:
		for c in cols:
			var i := r * cols + c
			var v := d[i]
			if v == 0.0:
				continue
			if c > 0: v = minf(v, d[i - 1] + a)
			if r > 0:
				v = minf(v, d[i - cols] + a)
				if c > 0: v = minf(v, d[i - cols - 1] + b)
				if c < cols - 1: v = minf(v, d[i - cols + 1] + b)
			d[i] = v
	for r in range(rows - 1, -1, -1):
		for c in range(cols - 1, -1, -1):
			var i := r * cols + c
			var v := d[i]
			if v == 0.0:
				continue
			if c < cols - 1: v = minf(v, d[i + 1] + a)
			if r < rows - 1:
				v = minf(v, d[i + cols] + a)
				if c < cols - 1: v = minf(v, d[i + cols + 1] + b)
				if c > 0: v = minf(v, d[i + cols - 1] + b)
			d[i] = v
	for i in d.size():
		d[i] = d[i] * cell_m
	return d


## Schematic depth below sea level (m, positive) at d metres from shore.
static func schematic_depth(d: float) -> float:
	var dc := pow(CLOSURE_DEPTH_M / DEAN_A, 1.5)
	if d <= dc:
		return DEAN_A * pow(maxf(d, 0.0), 2.0 / 3.0)
	return minf(CLOSURE_DEPTH_M + SHELF_SLOPE * (d - dc), MAX_DEPTH_M)


## A seabed under a flat DEM sea. `bathy` (optional) = {grid, n, half} of
## known depths (NAN unknown) in the same world frame; `half` is this grid's
## half-extent (m). Returns {grid, changed, sea, bathy_used, tier}; the input
## grid unchanged when there is no flat sea.
static func seabed(h: PackedFloat32Array, cols: int, rows: int, half: float,
		sea_y: float = 0.0, bathy: Dictionary = {}) -> Dictionary:
	var an := analyse(h, cols, rows, sea_y)
	if not bool(an["flat"]):
		return {"grid": h, "changed": 0, "sea": bool(an["sea"]), "flat": false, "bathy_used": false,
			"tier": "measured" if bool(an["bathy"]) else "none", "seeds": an["seeds"]}
	var cell := 2.0 * half / float(maxi(cols - 1, 1))
	var seeds: PackedByteArray = an["seeds"]
	var dist := distance_to_land(seeds, cols, rows, cell)
	var out := h.duplicate()
	var bg: PackedFloat32Array = bathy.get("grid", PackedFloat32Array())
	var bn := int(bathy.get("n", 0))
	var bh := float(bathy.get("half", 0.0))
	var have_b := bg.size() == bn * bn and bn > 1 and bh > 0.0
	var changed := 0
	var used := false
	for r in rows:
		var z := -half + float(r) * cell
		for c in cols:
			var i := r * cols + c
			if seeds[i] != 1:
				continue
			var d := dist[i]
			var y := sea_y - schematic_depth(d)
			if have_b:
				var w := smoothstep(BATHY_BLEND_FROM_M, BATHY_BLEND_TO_M, d)
				if w > 0.0:
					var bv := sample(bg, bn, bh, -half + float(c) * cell, z)
					if not is_nan(bv) and bv < sea_y - 0.5:
						y = lerpf(y, maxf(bv, sea_y - MAX_DEPTH_M), w)
						used = true
			var v := out[i]
			if is_nan(v) or y < v:
				out[i] = y
				changed += 1
	return {"grid": out, "changed": changed, "sea": true, "flat": true, "bathy_used": used,
		"tier": "schematic", "seeds": seeds}


## Bilinear sample of an n×n grid of half-extent `half` at world (x, z); NAN
## outside or where a corner is NAN.
static func sample(g: PackedFloat32Array, n: int, half: float, x: float, z: float) -> float:
	var cell := 2.0 * half / float(n - 1)
	var fx := (x + half) / cell
	var fz := (z + half) / cell
	if fx < 0.0 or fz < 0.0 or fx > float(n - 1) or fz > float(n - 1):
		return NAN
	var c0 := mini(int(floor(fx)), n - 2)
	var r0 := mini(int(floor(fz)), n - 2)
	var tx := fx - float(c0)
	var tz := fz - float(r0)
	var a := g[r0 * n + c0]
	var b := g[r0 * n + c0 + 1]
	var cc := g[(r0 + 1) * n + c0]
	var dd := g[(r0 + 1) * n + c0 + 1]
	if is_nan(a) or is_nan(b) or is_nan(cc) or is_nan(dd):
		return NAN
	return lerpf(lerpf(a, b, tx), lerpf(cc, dd, tx), tz)


## The coarse ocean mask as R8 bytes (255 = ocean), for the plane's shader.
static func mask_bytes(seeds: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(seeds.size())
	for i in seeds.size():
		out[i] = 255 if seeds[i] == 1 else 0
	return out


## A site is coastal when the grid finds sea (edge-connected, at sea level) —
## not when its ground is merely low: Bombay Beach is 72 m below sea level
## and 140 km from the ocean.
static func is_coastal(h: PackedFloat32Array, cols: int, rows: int, sea_y: float = 0.0) -> bool:
	if h.size() != cols * rows or cols < 3 or rows < 3:
		return false
	return bool(analyse(h, cols, rows, sea_y)["sea"])
