class_name TerrainSink
extends RefCounted

## Sinking the broad detail ground under the edit tiles, as pure functions a worker
## can run (TerrainLoader and CityStreets, F-058 phase 3a).

## The pure part of `_detail_mesh_grid_with_sink`, safe on a worker given a clone
## of the composed tiles (CityStreets sinks the ground off the main thread).
static func sink_grid(grid: PackedFloat32Array, res: int, ext: float, composed: TerrainEditTiles,
		headroom: float) -> PackedFloat32Array:
	if composed == null or composed.is_empty():
		return grid
	# Edited-tile membership as a key SET: carved channels can activate a
	# hundred-odd tiles, and the old rect-list scan (every sample × 9
	# neighbours × every rect) grew into tens of millions of tests.
	var keyset := {}
	for key in composed.active_tiles():
		var k: Vector2i = key
		if composed.tile_has_edits(k):
			keyset[k] = true
	if keyset.is_empty():
		return grid
	var span := float(composed.tile_cells) * composed.cell_m
	var out := grid.duplicate()
	var half := ext * 0.5
	var cell := ext / float(maxi(res - 1, 1))
	# Only samples inside the tiles' bounding box can sink: walk that range
	# (the whole grid was ~9 M key lookups on a large patch, seconds a commit).
	var kmin := Vector2i(1 << 30, 1 << 30)
	var kmax := Vector2i(-(1 << 30), -(1 << 30))
	for kv in keyset.keys():
		var kk: Vector2i = kv
		kmin = Vector2i(mini(kmin.x, kk.x), mini(kmin.y, kk.y))
		kmax = Vector2i(maxi(kmax.x, kk.x), maxi(kmax.y, kk.y))
	var step := ext / float(maxi(res - 1, 1))
	var c0 := clampi(floori((float(kmin.x) * span + half) / step) - 1, 0, res - 1)
	var c1 := clampi(ceili((float(kmax.x + 1) * span + half) / step) + 1, 0, res - 1)
	var r0 := clampi(floori((float(kmin.y) * span + half) / step) - 1, 0, res - 1)
	var r1 := clampi(ceili((float(kmax.y + 1) * span + half) / step) + 1, 0, res - 1)
	for r in range(r0, r1 + 1):
		var z := float(r) / float(maxi(res - 1, 1)) * ext - half
		for c in range(c0, c1 + 1):
			var x := float(c) / float(maxi(res - 1, 1)) * ext - half
			var p := Vector2(x, z)
			if not in_keyset(keyset, span, p):
				continue
			# Boundary-ring samples follow the local cut (delta→0 at the union
			# edge, so the surface stays continuous with untouched terrain);
			# fully interior samples (all 8 neighbours covered) drop the whole
			# headroom so a coarse chord can never bridge above a hi-res cut.
			var sink := maxf(0.0, -composed.sample_delta(x, z))
			var interior := true
			for oz in [-1, 0, 1]:
				for ox in [-1, 0, 1]:
					if ox == 0 and oz == 0:
						continue
					if not in_keyset(keyset, span, p + Vector2(float(ox) * cell, float(oz) * cell)):
						interior = false
			if interior:
				sink = headroom
			if sink > 0.0:
				out[r * res + c] -= sink
	return out


static func in_keyset(keyset: Dictionary, span: float, p: Vector2) -> bool:
	return keyset.has(Vector2i(floori(p.x / span), floori(p.y / span)))


## Worker: the sunk grid, its mesh and collider (TerrainLoader.detail_sink_job).
static func run_job(job: Dictionary) -> void:
	var grid: PackedFloat32Array = job["grid"]
	var res := int(job["cols"])
	var mres := int(job["mesh_res"])
	if int(job["cols"]) > mres or int(job["rows"]) > mres:
		grid = TerrainBuilder.resample(grid, int(job["cols"]), int(job["rows"]), mres)
		res = mres
	var sunk := sink_grid(grid, res, float(job["ext"]), job["composed"], float(job["headroom"]))
	job["res"] = res
	job["sunk"] = sunk
	job["mesh"] = TerrainBuilder.build_mesh(sunk, res, float(job["ext"]), float(job["ce"]), grid)
	job["shape"] = TerrainBuilder.build_heightmap_shape(sunk, res, float(job["ce"]))
	job.erase("composed")
