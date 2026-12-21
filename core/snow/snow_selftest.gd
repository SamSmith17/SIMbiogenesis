extends SceneTree

## Offline deterministic selftest for the snow hold map (F-051 Phase 1): the pure maths in SnowHold
## (the tile plan, the cleaning, the pooling, the texture, the cache file, the rule), the service on
## synthetic grids with the network switched off, and the files that must agree with them, parsed as
## text because nothing headless compiles a shader (the include, the terrain body, project.godot).
##
## Run: Godot.exe.exe --headless --path . --script core/snow/snow_selftest.gd
## (after --import once, so the class_names register).
##
## Carries EXPECTED_CHECKS: a Godot runtime error aborts the enclosing test function while the
## suite still prints PASS.

const EXPECTED_CHECKS := 133

const ELEV := preload("res://core/terrain/elevation_service.gd")
const IMG := preload("res://core/terrain/imagery_service.gd")
const P_INC := "res://core/snow/snow_map.gdshaderinc"
const P_BODY := "res://core/terrain/terrain_detail_body.gdshaderinc"

# A made-up place (the plan's test coordinates).
const LAT := 48.4321
const LON := -122.1234

var _fails := 0
var _checks := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _initialize() -> void:
	_test_plan()
	_test_rule()
	_test_offset_and_clean()
	_test_other_datum_water()
	_test_tile_pool()
	_test_from_grid()
	_test_order_and_missing()
	_test_cache()
	_test_service()
	_test_finishes_once()
	_test_noise()
	_test_shader_text()
	_check("expected check count", _checks == EXPECTED_CHECKS,
		"ran %d, expected %d: a runtime error aborted a test function, or update EXPECTED_CHECKS" % [_checks, EXPECTED_CHECKS])
	print("snow selftest: %d checks, %d failure(s) -> %s" % [_checks, _fails, "PASS" if _fails == 0 else "FAIL"])
	quit(1 if _fails > 0 else 0)


## Land 65 m too high beside a sea stored at 3 m (as real tiles have it): the shore is not a cliff.
func _test_other_datum_water() -> void:
	var z := 11
	var n := SnowHold.TILE_PX
	var tile := _site_tile(z)
	# True ground: 20 m of plain, the sea at 3 m, the shore down the middle of the tile.
	var base := _base(65, 20000.0, func(_x: float, _z: float) -> float: return 12.0)
	var h := PackedFloat32Array()
	h.resize(n * n)
	for r in n:
		for c in n:
			h[r * n + c] = 3.0 if c < n / 2 else 85.0 + 0.01 * float((r * 7 + c * 13) % 40)
	var use := SnowHold.clean(h, tile, z, base, 65.0)
	var row := 100 * n
	_check("the sea of the other datum is water, not ground", use[row + 10] == 2 and use[row + n / 2 - 1] == 2)
	_check("the plain is kept, all but its first pixel", use[row + n / 2] == 0 and use[row + n / 2 + 1] == 1 and use[row + n - 5] == 1)
	var p := SnowHold.tile_partial(h, tile, z, LAT, LON, 20000.0, 512, use)
	var bare := 0.0
	for b in (p["bare"] as PackedFloat32Array):
		bare += b
	_check("so no shore texel is rock", is_zero_approx(bare), "bare %.3f" % bare)
	_check("and the sea is not counted as land thrown away", float(p["dropped"]) / float(maxi(int(p["land"]), 1)) < 0.05,
		"%d of %d" % [int(p["dropped"]), int(p["land"])])
	# The same seam on sloping ground, where nothing is level; and a real cliff of the same height.
	var hs := PackedFloat32Array()
	var hk := PackedFloat32Array()
	hs.resize(n * n)
	hk.resize(n * n)
	for r in n:
		for c in n:
			var slope := 12.0 + 0.3 * float(c - n / 2) + 0.2 * float(r - 100)
			hs[r * n + c] = slope + (65.0 if c >= n / 2 else 0.0)
			hk[r * n + c] = 77.0 + 0.3 * float(c - n / 2) + 0.2 * float(r - 100) + (32.0 if c >= n / 2 else -32.0)
	var us := SnowHold.clean(hs, tile, z, base, 65.0)
	_check("a seam between the datums on a slope is dropped", us[row + n / 2 - 1] == 0 and us[row + n / 2] == 0 and us[row + n / 2 + 4] == 1)
	var uk := SnowHold.clean(hk, tile, z, base, 65.0)
	_check("a real cliff nearly as high as the offset is kept", uk[row + n / 2 - 1] == 1 and uk[row + n / 2] == 1)
	# Steep country in the base grid too: the same step there is a face, not a seam.
	_check("on a steep base the step is a face", not SnowHold._seam(0.0, 65.0, 65.0 + 9.0, 65.0, 2.8)
		and SnowHold._seam(0.0, 65.0, 65.0 + 1.0, 65.0, 2.8))
	# Mostly sea: the land alone says what the offset is.
	var coast := _base(65, 20000.0, func(x: float, _z: float) -> float: return 20.0 if x > 2000.0 else 0.0)
	var ax := SnowHold.tile_axes(tile, z, LAT, LON)
	var hc := PackedFloat32Array()
	hc.resize(n * n)
	for r in n:
		for c in n:
			hc[r * n + c] = SnowHold.base_at(coast, ax["x"][c], ax["z"][r]) + 65.0 if ax["x"][c] > 2000.0 else 3.0
	var off := SnowHold.robust_offset(SnowHold.offset_samples(hc, tile, z, coast))
	_check("the sea does not vote on the offset", absf(off - 65.0) < 1.0, "%.2f" % off)
	var one := SnowHold.clean(h, tile, z, base, 0.0)
	_check("with one datum nothing is called water", one.count(2) == 0)


## The last job runs once, and the service then rests (it once summed the same tiles for ever). A grid
## of the same size with other heights starts the work again.
func _test_finishes_once() -> void:
	var s := SnowHoldService.new()
	s._acc = SnowHold.Acc.new(16)
	s._acc.tiles = 1
	s._tiles = [{"t": Vector2i.ZERO, "state": 3, "fails": 0, "retry_at": 0.0}]
	s._offset = 0.0
	s._maybe_finish()
	_check("the last job is queued when every tile is in", s._jobs.size() == 1 and s._finishing)
	s._jobs = []
	s._results = [{"name": "finish", "image": Image.create_empty(16, 16, true, Image.FORMAT_RGBA8), "px": 16, "dropped": 0.0, "ms": 1}]
	s._drain()
	_check("its answer is the far layer", s.has_far() and str(s.state()["far"]) == "dem")
	s._maybe_finish()
	_check("it is not queued a second time", s._jobs.is_empty() and not s._finishing)
	_check("and the service rests", not s.busy())
	s.free()
	var src := _txt("res://core/snow/snow_hold_service.gd")
	_check("the key holds the heights, not only their count", src.contains("hash(_detail.get(\"grid\"") and src.contains("hash(_base.get(\"grid\""))


func _txt(path: String) -> String:
	return FileAccess.get_file_as_string(path)


## A square base grid over `half_m` made by `f(x_m, z_m)` (north row first).
func _grid(cols: int, half_m: float, f: Callable) -> PackedFloat32Array:
	var g := PackedFloat32Array()
	g.resize(cols * cols)
	for r in cols:
		for c in cols:
			var x := (float(c) / float(cols - 1) - 0.5) * 2.0 * half_m
			var z := (float(r) / float(cols - 1) - 0.5) * 2.0 * half_m
			g[r * cols + c] = float(f.call(x, z))
	return g


func _base(cols: int, half_m: float, f: Callable) -> Dictionary:
	return {"grid": _grid(cols, half_m, f), "cols": cols, "rows": cols, "half_m": half_m, "lat": LAT, "lon": LON}


## The tile that holds the site at a zoom.
func _site_tile(z: int) -> Vector2i:
	return Vector2i(int(floor(ELEV.terrarium_tile_xf(LON, z))), int(floor(ELEV.terrarium_tile_yf(LAT, z))))


func _rgba(rgba: PackedByteArray, px: int, x: int, y: int) -> Array:
	var i := (y * px + x) * 4
	return [rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3]]


# --------------------------------------------------------------------------

func _test_plan() -> void:
	# 45 km half-extent at 65 N: the pixel is about 32 m at zoom 11 and the tiles fit the larger cap.
	var p := SnowHold.plan(65.0, -18.0, 45000.0, SnowHold.FAR_PX_M, SnowHold.FAR_MAX_TILES)
	_check("45 km at 65 N plans zoom 11 within 144 tiles", int(p["z"]) == 11 and (p["tiles"] as Array).size() <= 144
		and (p["tiles"] as Array).size() >= 100, str([p["z"], (p["tiles"] as Array).size()]))
	_check("that pixel is under 35 m", float(p["px_m"]) <= 35.0 and bool(p["fits"]), str(p["px_m"]))
	# 15 km at 37 N: a pixel of 35 m or finer inside the cap.
	var q := SnowHold.plan(37.0, -100.0, 15000.0, SnowHold.FAR_PX_M, SnowHold.FAR_MAX_TILES)
	_check("15 km at 37 N: a pixel of 35 m or finer inside the cap", float(q["px_m"]) <= 35.0
		and (q["tiles"] as Array).size() <= 144, str([q["px_m"], (q["tiles"] as Array).size()]))
	# The DEM's own plan is unchanged: no third argument is the old 36-tile cap.
	var bb := GeoMath.bbox_for(65.0, -18.0, 45000.0)
	var d1: Dictionary = ELEV.terrarium_plan(bb, 353)
	var d2: Dictionary = ELEV.terrarium_plan(bb, 353, ELEV.TERRARIUM_MAX_TILES)
	_check("terrarium_plan with no cap is the old plan", d1["z"] == d2["z"] and (d1["tiles"] as Array).size() == (d2["tiles"] as Array).size()
		and (d1["tiles"] as Array).size() <= ELEV.TERRARIUM_MAX_TILES)
	var d3: Dictionary = ELEV.terrarium_plan(bb, 2573, 144)
	var d4: Dictionary = ELEV.terrarium_plan(bb, 2573)
	_check("a bigger cap reaches a finer zoom than the default", int(d3["z"]) > int(d4["z"]), str([d3["z"], d4["z"]]))
	_check("a texture side is the map over 1.3 pixels, even, between 256 and the cap",
		SnowHold.side_for(90000.0, 32.3, 4096) == 2144 and SnowHold.side_for(90000.0, 32.3, 4096) % 2 == 0)
	_check("the side is capped by the tier", SnowHold.side_for(90000.0, 32.3, 1024) == 1024
		and SnowHold.side_for(900.0, 35.0, 2048) == 256)


func _test_rule() -> void:
	var a := SnowHold.hold(0.9, 0.0, 0.0, 0.0, 0.0)
	var b := SnowHold.hold(0.6, 0.0, 0.0, 0.0, 0.0)
	var c := SnowHold.hold(0.3, 0.0, 0.0, 0.0, 0.0)
	_check("hold falls as the mesh gets steeper", a > b and b > c and c == 0.0, str([a, b, c]))
	_check("more rock holds less", SnowHold.hold(0.9, 0.0, 0.0, 0.0, 0.0) > SnowHold.hold(0.9, 0.5, 0.0, 0.0, 0.0)
		and SnowHold.hold(0.9, 1.0, 0.0, 0.0, 0.0) == 0.0)
	_check("a hollow holds more, a rib less", SnowHold.hold(0.9, 0.0, 1.0, 0.0, 0.0) > SnowHold.hold(0.9, 0.0, 0.0, 0.0, 0.0)
		and SnowHold.hold(0.9, 0.0, -1.0, 0.0, 0.0) < SnowHold.hold(0.9, 0.0, 0.0, 0.0, 0.0))
	_check("scour thins a ridge, and a deep pack buries it", SnowHold.hold(0.9, 0.0, 0.0, 1.0, 0.0) < SnowHold.hold(0.9, 0.0, 0.0, 0.0, 0.0)
		and absf(SnowHold.hold(0.9, 0.0, 0.0, 1.0, 1.5) - SnowHold.hold(0.9, 0.0, 0.0, 0.0, 1.5)) < 1e-6)
	_check("hold is capped", SnowHold.hold(1.0, 0.0, 1.0, 0.0, 0.0) <= SnowHold.HOLD_MAX)
	_check("a flat meadow with no map holds exactly the old rule's full hold", is_equal_approx(SnowHold.hold(1.0, 0.0, 0.0, 0.0, 0.0), 1.0))
	# The include's constants are the same numbers.
	var inc := _txt(P_INC)
	var want := {"SNM_HOLLOW_GAIN": SnowHold.HOLLOW_GAIN, "SNM_SCOUR_GAIN": SnowHold.SCOUR_GAIN, "SNM_MAX_HOLD": SnowHold.HOLD_MAX,
		"SNM_NEAR_BLEND": SnowHold.NEAR_BLEND, "SNM_DEPTH_FULL_M": SnowHold.DEPTH_FULL_M,
		"SNM_NOISE_PX": float(SnowHold.NOISE_PX), "SNM_TILE_BROAD_M": SnowHold.TILE_BROAD_M, "SNM_TILE_MID_M": SnowHold.TILE_MID_M,
		"SNM_TILE_FINE_M": SnowHold.TILE_FINE_M, "SNM_TILE_GRAIN_M": SnowHold.TILE_GRAIN_M, "SNM_W_MID": SnowHold.W_MID,
		"SNM_W_FINE": SnowHold.W_FINE, "SNM_W_GRAIN": SnowHold.W_GRAIN, "SNM_LOD_FROM": SnowHold.LOD_FROM, "SNM_LOD_TO": SnowHold.LOD_TO,
		"SNM_BIG_HOLLOW": SnowHold.BIG_HOLLOW, "SNM_BROAD_GAIN": SnowHold.BROAD_GAIN, "SNM_BROAD_REACH": SnowHold.BROAD_REACH,
		"SNM_FINE_GAIN": SnowHold.FINE_GAIN, "SNM_FINE_REACH": SnowHold.FINE_REACH, "SNM_EDGE_NEAR": SnowHold.EDGE_NEAR,
		"SNM_EDGE_PX": SnowHold.EDGE_PX, "SNM_EDGE_FAR": SnowHold.EDGE_FAR, "SNM_MID_THIN": SnowHold.MID_THIN,
		"SNM_MID_DEEP": SnowHold.MID_DEEP, "SNM_STRATA_M": SnowHold.STRATA_M, "SNM_STRATA_WARP_M": SnowHold.STRATA_WARP_M,
		"SNM_STRATA_LONG": SnowHold.STRATA_LONG, "SNM_STRATA_DIP": SnowHold.STRATA_DIP,
		"SNM_LEDGE_FROM": SnowHold.LEDGE_FROM, "SNM_LEDGE_TO": SnowHold.LEDGE_TO, "SNM_LEDGE_SNOW": SnowHold.LEDGE_SNOW,
		"SNM_STEEP_FROM": SnowHold.STEEP_FROM, "SNM_STEEP_TO": SnowHold.STEEP_TO, "SNM_RIB_M": SnowHold.RIB_M,
		"SNM_RIB_LONG": SnowHold.RIB_LONG, "SNM_RIB_AMP": SnowHold.RIB_AMP,
		"SNM_LEDGE_HOLD": SnowHold.LEDGE_HOLD, "SNM_POCKET_HOLD": SnowHold.POCKET_HOLD, "SNM_SHELF_LONG": SnowHold.SHELF_LONG,
		"SNM_SHELF_M": SnowHold.SHELF_M, "SNM_SHELF_DIP": SnowHold.SHELF_DIP, "SNM_JOINT_M": SnowHold.JOINT_M,
		"SNM_JOINT_TALL": SnowHold.JOINT_TALL, "SNM_ROCK_SHARP": SnowHold.ROCK_SHARP, "SNM_CATCH_AT": SnowHold.CATCH_AT, "SNM_CATCH_DEEP": SnowHold.CATCH_DEEP,
		"SNM_CATCH_REACH": SnowHold.CATCH_REACH, "SNM_CATCH_GRAIN": SnowHold.CATCH_GRAIN, "SNM_CATCH_EDGE": SnowHold.CATCH_EDGE,
		"SNM_SHELF_CATCH": SnowHold.SHELF_CATCH,
		"SNM_LINE_RISE_M": SnowHold.LINE_RISE_M, "SNM_LINE_DEPTH_M": SnowHold.LINE_DEPTH_M, "SNM_PATCH_NOISE": SnowHold.PATCH_NOISE,
		"SNM_PATCH_HOLLOW": SnowHold.PATCH_HOLLOW, "SNM_PATCH_SCOUR": SnowHold.PATCH_SCOUR, "SNM_PATCH_MIN": SnowHold.PATCH_MIN,
		"SNM_PATCH_THIN": SnowHold.PATCH_THIN,
		"SNM_GULLY_GAIN": SnowHold.GULLY_GAIN, "SNM_FLAT_BARE": SnowHold.FLAT_BARE, "SNM_ROCK_BAND": SnowHold.ROCK_BAND,
		"SNM_ROCK_MIX": SnowHold.ROCK_MIX, "SNM_ROCK_VAR": SnowHold.ROCK_VAR,
		"SNM_ROCK_HUE": SnowHold.ROCK_HUE, "SNM_ROCK_ROUGH": SnowHold.ROCK_ROUGH, "SNM_WHITEN": SnowHold.WHITEN,
		"SNM_SHADE_HOLLOW": SnowHold.SHADE_HOLLOW, "SNM_SHADE_STEEP": SnowHold.SHADE_STEEP, "SNM_SNOW_VAR": SnowHold.SNOW_VAR,
		"SNM_OPAQUE_M": SnowHold.OPAQUE_M, "SNM_ROUGH_CRUST": SnowHold.ROUGH_CRUST, "SNM_ROUGH_POWDER": SnowHold.ROUGH_POWDER}
	var rx := RegEx.new()
	rx.compile("const float (SNM_[A-Z_]+) = ([0-9.]+);")
	var got := {}
	for m in rx.search_all(inc):
		got[m.get_string(1)] = float(m.get_string(2))
	var same := true
	for k: String in want.keys():
		if not got.has(k) or not is_equal_approx(float(got[k]), float(want[k])):
			same = false
	_check("the shader include's constants are SnowHold's", same, str(got))
	_check("the rule's own text is the GD rule's: hollow, scour, depth",
		inc.contains("(1.0 + SNM_HOLLOW_GAIN * hollow)") and inc.contains("(1.0 - SNM_SCOUR_GAIN * scour * (1.0 - depth_t))")
		and inc.contains("clamp(mix(slope_hold, h"))
	_check("every mirrored constant is declared once", got.size() >= want.size() and inc.count("const float SNM_FINE_REACH") == 1)
	# Phase 1b: rock or snow, not a blend.
	var flat_ok := true
	var decide_ok := true
	for bd: float in [-0.5, -0.1, 0.0, 0.1, 0.5]:
		for dt: float in [0.0, 0.5, 1.0]:
			for bs: float in [-0.3, 0.0, 0.3, 0.9]:
				var dc := SnowHold.decide(bd, dt, bs)
				if dc.y >= dc.z or dc.y < 0.0 or dc.z > 1.0:
					decide_ok = false
				for fn: float in [-0.5, -0.1, 0.0, 0.1, 0.5]:
					for lost: float in [0.0, 0.5, 1.0]:
						for px: float in [0.0, 0.05, 0.5]:
							if SnowHold.cover_of(1.0, dc.x, fn, lost, px) < 0.999 or SnowHold.cover_of(0.0, dc.x, fn, lost, px) > 0.001:
								flat_ok = false
							if SnowHold.cover_of(dc.z, dc.x, fn, lost, px) < 0.9999 or SnowHold.cover_of(dc.y, dc.x, fn, lost, px) > 0.0001:
								decide_ok = false
	_check("flat ground is all snow and a hold of 0 all rock, whatever the noise, the bias, the distance and the depth", flat_ok)
	_check("the broad noise alone settles a pixel: at or over hi it is snow and at or under lo rock whatever the finer scales read", decide_ok)
	var d0 := SnowHold.decide(0.0, 0.0)
	_check("only a hold within FINE_REACH of the broad threshold reads the finer scales",
		is_equal_approx(d0.x, SnowHold.MID_THIN) and is_equal_approx(d0.z - d0.x, SnowHold.FINE_REACH) and is_equal_approx(d0.x - d0.y, SnowHold.FINE_REACH)
		and SnowHold.decide(0.5, 0.0).x - d0.x <= SnowHold.BROAD_REACH + 1e-6 and SnowHold.decide(-0.5, 0.0).x < d0.x)
	_check("near the camera the edge is crisp: a small change of hold flips rock to snow",
		SnowHold.cover_of(0.70 - 0.04, d0.x, 0.0, 0.0, 0.0) < 0.02 and SnowHold.cover_of(0.70 + 0.04, d0.x, 0.0, 0.0, 0.0) > 0.98)
	_check("far away the same rule is a soft curve about the same middle",
		absf(SnowHold.cover_of(0.70, d0.x, 0.0, 1.0, 0.0) - 0.5) < 1e-6 and SnowHold.cover_of(0.63, d0.x, 0.0, 1.0, 0.0) > 0.1
		and SnowHold.cover_of(0.63, d0.x, 0.0, 1.0, 0.0) < 0.4)
	_check("the noise moves the edge, and a deeper pack covers more",
		SnowHold.cover_of(0.7, d0.x, -0.1, 0.0, 0.0) > SnowHold.cover_of(0.7, d0.x, 0.1, 0.0, 0.0)
		and SnowHold.cover_of(0.7, SnowHold.decide(-0.1, 0.0).x, 0.0, 0.0, 0.0) > SnowHold.cover_of(0.7, SnowHold.decide(0.1, 0.0).x, 0.0, 0.0, 0.0)
		and SnowHold.cover_of(0.62, SnowHold.decide(0.0, 1.0).x, 0.0, 0.0, 0.0) > SnowHold.cover_of(0.62, d0.x, 0.0, 0.0, 0.0))
	var mono := true
	var prev := -1.0
	for i in 101:
		var cv := SnowHold.cover_of(i / 100.0 * SnowHold.HOLD_MAX, SnowHold.decide(0.07, 0.3).x, 0.05, 0.4, 0.05)
		if cv < prev - 1e-6:
			mono = false
		prev = cv
	_check("cover never falls as the hold rises", mono)
	var texel := SnowHold.TILE_MID_M / SnowHold.NOISE_PX
	_check("a scale is whole to mip level LOD_FROM and not read past LOD_TO, where its broadest cells are under a pixel: nothing shimmers",
		SnowHold.scale_keep(SnowHold.noise_lod(texel * pow(2.0, SnowHold.LOD_FROM) * 0.99, SnowHold.TILE_MID_M)) == 1.0
		and SnowHold.scale_keep(SnowHold.noise_lod(texel * pow(2.0, SnowHold.LOD_TO), SnowHold.TILE_MID_M)) < 1e-6
		and pow(2.0, SnowHold.LOD_TO) >= float(SnowHold.NOISE_CELL_PX) and SnowHold.noise_lod(0.0001, SnowHold.TILE_MID_M) == 0.0
		and SnowHold.noise_lost(0.01) < 1e-6 and SnowHold.noise_lost(500.0) > 0.999
		and SnowHold.noise_lost(2.0) < SnowHold.noise_lost(20.0))
	_check("a quarter metre of snow hides the ground; a dusting keeps the old strength",
		SnowHold.opacity_of(0.5, SnowHold.OPAQUE_M / SnowHold.DEPTH_FULL_M) > 0.999 and is_equal_approx(SnowHold.opacity_of(0.4, 0.01), 0.4))
	_check("the look's own text is the GD rule's", inc.contains("snm_mid + clamp(snm_bd * SNM_BROAD_GAIN, -SNM_BROAD_REACH, SNM_BROAD_REACH) - snm_bias")
		and inc.contains("min(max(snm_tc - SNM_FINE_REACH, 0.0), 1.0 - 2.0 * SNM_EDGE_FAR)") and inc.contains("max(min(snm_tc + SNM_FINE_REACH, 1.0), 2.0 * SNM_EDGE_FAR)")
		and inc.contains("snm_tc + clamp(snm_fz.x * SNM_FINE_GAIN, -snm_reach, snm_reach)")
		and inc.contains("clamp(snm_t, snm_e, 1.0 - snm_e)")
		and inc.contains("max(snm_k, snm_slope * (1.0 - clamp(snm_bare * SNM_FLAT_BARE, 0.0, 1.0)))")
		and inc.contains("smoothstep(snm_t - snm_e, snm_t + snm_e, snm_k)")
		and inc.contains("SNM_EDGE_NEAR + SNM_EDGE_PX * snm_fz.z + SNM_EDGE_FAR * snm_fz.y * snm_fz.y")
		and inc.contains("log2(max(snm_foot * SNM_NOISE_PX / snm_tile_m, 1.0))") and inc.contains("1.0 - smoothstep(SNM_LOD_FROM, SNM_LOD_TO, snm_l)")
		and inc.contains("snm_depth_t * SNM_DEPTH_FULL_M / SNM_OPAQUE_M"))
	_check("no arithmetic noise is left: the look reads one texture, by level, and has no hash and no sine",
		not inc.contains("sin(") and not inc.contains("snm_hash") and not inc.contains("snm_vnoise") and not inc.contains("texture(snow_noise_tex")
		and inc.count("textureLod(snow_noise_tex") == 10)
	_check("a gully or a ledge turns rock to snow and a rib snow to rock",
		SnowHold.cover_of(0.4, SnowHold.decide(0.0, 1.0, 0.0).x, 0.0, 0.0, 0.0) < 0.01 and SnowHold.cover_of(0.4, SnowHold.decide(0.0, 1.0, 0.3).x, 0.0, 0.0, 0.0) > 0.99
		and SnowHold.cover_of(0.7, SnowHold.decide(0.0, 1.0, 0.0).x, 0.0, 0.0, 0.0) > 0.99 and SnowHold.cover_of(0.7, SnowHold.decide(0.0, 1.0, -0.2).x, 0.0, 0.0, 0.0) < 0.01)
	_check("rock-free flat ground is snow whatever ridge the map sees; rocky ground keeps the rule's hold",
		SnowHold.look_hold(0.4, 1.0, 0.0) == 1.0 and SnowHold.look_hold(0.4, 1.0, 1.0 / SnowHold.FLAT_BARE) == 0.4
		and SnowHold.look_hold(0.9, 0.5, 0.0) == 0.9)
	var rib_ok := true
	for rib_i in 36:
		var rw := SnowHold.rib_weights(Vector2.from_angle(deg_to_rad(rib_i * 10.0 + 3.0)))
		var rib_n := int(rw.x > 0.0) + int(rw.y > 0.0) + int(rw.z > 0.0)
		if absf(rw.length() - 1.0) > 1e-4 or rib_n < 1 or rib_n > 2:
			rib_ok = false
	var rw0 := SnowHold.rib_weights(Vector2(1.0, 0.0))
	_check("ribs: one or two of three fixed directions, squares summing to 1, the slope's own direction alone when it is one of them",
		rib_ok and is_equal_approx(rw0.x, 1.0) and rw0.y == 0.0 and rw0.z == 0.0
		and inc.contains("max(snm_c * snm_c - 0.25, vec3(0.0))"))
	_check("ledges and ribs never read a per-pixel frame times a world position, and strata are gated to rock",
		inc.contains("snm_xz.x / SNM_RIB_LONG") and not inc.contains("STRATA_BIG") and inc.contains("float snm_strata(vec3 snm_pos, float snm_foot, vec3 snm_bn)"))
	var patch_ok := true
	for dv: float in [-1.0, -0.1, 0.0, 0.1, 1.0]:
		for hl: float in [-1.0, 0.0, 1.0]:
			for lost: float in [0.0, 0.5, 1.0]:
				if SnowHold.patch_of(1.0, dv, -dv, lost, 0.3, hl, 1.0) < 0.999 or SnowHold.patch_of(0.0, dv, dv, lost, 0.3, hl, 0.0) > 0.001:
					patch_ok = false
	_check("thin snow as patches: a full pack is all snow and none is bare whatever the noise; a hollow keeps snow a ridge has lost",
		patch_ok and SnowHold.patch_of(0.4, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0) > 0.99 and SnowHold.patch_of(0.4, 0.0, 0.0, 0.0, 0.0, -1.0, 1.0) < 0.01
		and SnowHold.patch_of(0.5, -0.05, 0.0, 0.0, 0.0, 0.0, 0.0) > SnowHold.patch_of(0.5, 0.05, 0.0, 0.0, 0.0, 0.0, 0.0)
		and SnowHold.patch_of(0.5, 0.0, -0.05, 0.0, 0.0, 0.0, 0.0) > SnowHold.patch_of(0.5, 0.0, 0.05, 0.0, 0.0, 0.0, 0.0))
	_check("patches only in a snowline (deeper snow higher up); the finer scales and the close rock are read once, inside their tests",
		inc.contains("float snm_line(vec3 snm_pos, vec3 snm_n, float snm_sd)") and inc.contains("snm_sd >= SNM_OPAQUE_M")
		and inc.contains("(snm_up - snm_sd) / SNM_LINE_DEPTH_M")
		and _txt(P_BODY).contains("if ((snm_kt > snm_dc.y && snm_kt < snm_dc.z) || snm_ln > 0.001) {") and _txt(P_BODY).count("snm_breakup(") == 1
		and _txt(P_BODY).count("snm_broad(") == 1 and _txt(P_BODY).contains("if (snm_hs < 0.995) {")
		and _txt(P_BODY).contains("if (snm_ln > 0.001) {") and _txt(P_BODY).count("snm_patch(") == 1 and _txt(P_BODY).count("snm_rock_detail(") == 1)
	_check("snow on a rock face is a one-sided threshold of the bed's profile (no band about a value, no warp), rarer the deeper in rock",
		inc.contains("smoothstep(snm_at, snm_at + SNM_CATCH_EDGE, snm_s.r + SNM_CATCH_GRAIN * (snm_s.b - 0.5))")
		and inc.contains("SNM_CATCH_AT + SNM_CATCH_DEEP * clamp(snm_deep, 0.0, 1.0)") and not inc.contains("abs(snm_n")
		and SnowHold.CATCH_AT + SnowHold.CATCH_DEEP > 0.5 + 3.0 * SnowHold.NOISE_SD
		and _txt(P_BODY).contains("snm_rock_detail(v_world_pos, snm_nfoot, (snm_dc.x - snm_kt) / SNM_CATCH_REACH)"))
	_check("the bare shares come from smoothstep(BARE_FROM_DEG, BARE_TO_DEG)", SnowHold.bare_of_deg(SnowHold.BARE_FROM_DEG) == 0.0 and SnowHold.bare_of_deg(SnowHold.BARE_TO_DEG) == 1.0
		and SnowHold.bare_of_deg(60.0) == 1.0 and SnowHold.bare_of_deg(34.5) > 0.4 and SnowHold.bare_of_deg(34.5) < 0.6)


func _test_offset_and_clean() -> void:
	var z := 12
	var tile := _site_tile(z)
	var base := _base(33, 45000.0, func(_x: float, _z: float) -> float: return 100.0)
	var n := SnowHold.TILE_PX
	var h := PackedFloat32Array()
	h.resize(n * n)
	h.fill(107.0)
	_check("a tile 7 m over the base grid has offset 7", absf(SnowHold.offset_of(h, tile, z, base) - 7.0) < 0.01,
		str(SnowHold.offset_of(h, tile, z, base)))
	var use := SnowHold.clean(h, tile, z, base, 7.0)
	var kept := 0
	for v in use:
		kept += int(v)
	_check("a clean flat tile loses nothing", kept == n * n, str(kept))
	# Pooled samples: a third of them from a bad patch do not move the datum.
	var pooled := PackedFloat32Array()
	for i in 70:
		pooled.append(7.0 + float(i % 3) * 0.01)
	for i in 30:
		pooled.append(300.0)
	_check("the median offset over all tiles shrugs off a bad third", absf(SnowHold.robust_offset(pooled) - 7.0) < 0.05,
		str(SnowHold.robust_offset(pooled)))
	_check("no samples is no offset", not is_finite(SnowHold.robust_offset(PackedFloat32Array())))
	# An outlier patch (300 m over what the base grid says) and its growth.
	var o := h.duplicate()
	for r in range(100, 140):
		for c in range(100, 140):
			o[r * n + c] = 107.0 + 300.0
	var uo := SnowHold.clean(o, tile, z, base, 7.0)
	_check("the outlier patch is dropped", uo[120 * n + 120] == 0 and uo[100 * n + 100] == 0)
	_check("and two pixels round it, not six", uo[120 * n + 98] == 0 and uo[120 * n + 90] == 1 and uo[50 * n + 50] == 1)
	# A seam: a 120 m one-pixel step is no cliff, at 25 m a pixel that is 78 degrees.
	var s := h.duplicate()
	for r in n:
		for c in range(100, n):
			s[r * n + c] = 107.0 + 120.0
	var us := SnowHold.clean(s, tile, z, base, 7.0)
	_check("a 120 m one-pixel seam takes both its pixels and the growth", us[50 * n + 99] == 0 and us[50 * n + 100] == 0
		and us[50 * n + 97] == 0 and us[50 * n + 102] == 0 and us[50 * n + 94] == 1)
	# At zoom 13 a pixel is about 13 m: a 60 m step is steeper than 75 degrees there (at zoom 11 it is not).
	var z13 := 13
	var t13 := _site_tile(z13)
	var s60 := h.duplicate()
	for r in n:
		for c in range(100, n):
			s60[r * n + c] = 107.0 + 60.0
	var u60 := SnowHold.clean(s60, t13, z13, base, 7.0)
	_check("a 60 m step between two 13 m pixels is a seam", u60[50 * n + 99] == 0 and u60[50 * n + 100] == 0)
	var z10 := 10
	var u60b := SnowHold.clean(s60, _site_tile(z10), z10, base, 7.0)
	_check("the same 60 m step between two 100 m pixels is nothing", u60b[50 * n + 99] == 1 and u60b[50 * n + 100] == 1)
	# A real 63 degree face is kept: 50 m a pixel at 25 m.
	var f := h.duplicate()
	for r in n:
		f[r * n + 100] = 107.0 + 50.0
		for c in range(101, n):
			f[r * n + c] = 107.0 + 100.0
	var uf := SnowHold.clean(f, tile, z, base, 7.0)
	_check("a steep real face is kept", uf[50 * n + 99] == 1 and uf[50 * n + 100] == 1 and uf[50 * n + 101] == 1)
	# Not a number goes, and its neighbours.
	var nn := h.duplicate()
	nn[60 * n + 60] = NAN
	var un := SnowHold.clean(nn, tile, z, base, 7.0)
	_check("a missing pixel is dropped with its neighbours", un[60 * n + 60] == 0 and un[62 * n + 62] == 0 and un[60 * n + 64] == 1)


func _test_tile_pool() -> void:
	var z := 12
	var tile := _site_tile(z)
	var n := SnowHold.TILE_PX
	var half := 6000.0
	var px := 128
	var all := PackedByteArray()
	all.resize(n * n)
	all.fill(1)
	# Steep sawtooth: |slope| 60 degrees on every pixel but the turning points. Its MEAN slope is zero.
	var pxm := SnowHold.px_m_at(LAT, z)
	var step := pxm * tan(deg_to_rad(60.0))
	var h := PackedFloat32Array()
	h.resize(n * n)
	for r in n:
		for c in n:
			var ph := c % 8
			h[r * n + c] = float(ph if ph <= 4 else 8 - ph) * step
	var part := SnowHold.tile_partial(h, tile, z, LAT, LON, half, px, all)
	_check("the tile lands inside the map", (part["rect"] as Rect2i).size.x > 0 and (part["rect"] as Rect2i).size.y > 0)
	var rgba := SnowHold.finish([part], px, half)
	var rc: Rect2i = part["rect"]
	var sum := 0.0
	var cnt := 0
	for yy in range(rc.position.y + 1, rc.position.y + rc.size.y - 1):
		for xx in range(rc.position.x + 1, rc.position.x + rc.size.x - 1):
			var t := _rgba(rgba, px, xx, yy)
			if int(t[3]) == 255:
				sum += float(t[0]) / 255.0
				cnt += 1
	var mean := sum / float(maxi(cnt, 1))
	# Pixels at the turning points (c % 8 == 0 and 4) are flat: 6 of 8 columns are steep.
	_check("a texel holds the share of steep pixels, not the share of the mean slope", cnt > 0 and absf(mean - 0.75) < 0.05,
		"mean R %.3f over %d texels (the mean slope's share would be 0)" % [mean, cnt])
	_check("a valid texel is premultiplied and fully valid", int(_rgba(rgba, px, rc.position.x + rc.size.x / 2, rc.position.y + rc.size.y / 2)[3]) == 255)
	# North is row 0: the tile south of this one lands on larger rows.
	var south := SnowHold.tile_partial(h, Vector2i(tile.x, tile.y + 1), z, LAT, LON, half, px, all)
	var east := SnowHold.tile_partial(h, Vector2i(tile.x + 1, tile.y), z, LAT, LON, half, px, all)
	_check("the tile to the south is further down the texture (north is row 0)", (south["rect"] as Rect2i).position.y > rc.position.y
		or (rc.position.y + rc.size.y >= px and (south["rect"] as Rect2i).size.x == 0))
	_check("the tile to the east is further right", (east["rect"] as Rect2i).position.x > rc.position.x
		or (rc.position.x + rc.size.x >= px and (east["rect"] as Rect2i).size.x == 0))
	# Flat ground is no rock at all.
	var flat := PackedFloat32Array()
	flat.resize(n * n)
	flat.fill(500.0)
	var pf := SnowHold.tile_partial(flat, tile, z, LAT, LON, half, px, all)
	var rf := SnowHold.finish([pf], px, half)
	var c2 := _rgba(rf, px, rc.position.x + rc.size.x / 2, rc.position.y + rc.size.y / 2)
	_check("flat ground has no bare share and hollow 0.5", int(c2[0]) == 0 and absi(int(c2[1]) - 128) <= 1 and int(c2[3]) == 255, str(c2))
	# A dropped pixel adds nothing to its texel, and is counted.
	var half_use := all.duplicate()
	for i in range(0, n * n, 2):
		half_use[i] = 0
	var ph := SnowHold.tile_partial(flat, tile, z, LAT, LON, half, px, half_use)
	_check("the cleaning's share is counted", int(ph["land"]) > 0 and int(ph["dropped"]) > 0
		and absf(float(ph["dropped"]) / float(ph["land"]) - 0.5) < 0.05, str([ph["land"], ph["dropped"]]))


func _test_from_grid() -> void:
	var res := 129
	var extent := 12800.0
	var px := 128
	var flat := _grid(res, extent * 0.5, func(_x: float, _z: float) -> float: return 300.0)
	var rf := SnowHold.from_grid(flat, res, extent, px)
	_check("a flat grid is no rock, neutral hollow, no scour", _rgba(rf, px, 64, 64)[0] == 0 and absi(int(_rgba(rf, px, 64, 64)[1]) - 128) <= 1
		and _rgba(rf, px, 64, 64)[2] == 0 and _rgba(rf, px, 64, 64)[3] == 255)
	var tan40 := tan(deg_to_rad(40.0))
	var p40 := _grid(res, extent * 0.5, func(x: float, _z: float) -> float: return x * tan40)
	var r40 := SnowHold.from_grid(p40, res, extent, px)
	var want := int(round(SnowHold.bare_of_deg(40.0) * 255.0))
	_check("a 40 degree plane has the bare share of 40 degrees (%d)" % want, absi(int(_rgba(r40, px, 64, 64)[0]) - want) <= 1,
		str(_rgba(r40, px, 64, 64)))
	var p60 := _grid(res, extent * 0.5, func(x: float, _z: float) -> float: return x * 1.732)
	_check("a 60 degree face is all rock, edges included", _rgba(SnowHold.from_grid(p60, res, extent, px), px, 3, 64)[0] == 255
		and _rgba(SnowHold.from_grid(p60, res, extent, px), px, 124, 64)[0] == 255)
	# North is row 0: a steep slope in the north half only.
	var north := _grid(res, extent * 0.5, func(_x: float, z: float) -> float: return maxf(-z, 0.0) * 1.8)
	var rn := SnowHold.from_grid(north, res, extent, px)
	_check("a steep north half is rock in the top rows only", _rgba(rn, px, 64, 8)[0] == 255 and _rgba(rn, px, 64, 120)[0] == 0)
	# A V valley is a hollow, a rib is not; a cone top is scoured, a plain is not.
	var valley := _grid(res, extent * 0.5, func(x: float, _z: float) -> float: return 0.5 * absf(x))
	var rv := SnowHold.from_grid(valley, res, extent, px)
	_check("the floor of a V valley is a hollow (G above 0.5)", int(_rgba(rv, px, 64, 64)[1]) > 150, str(_rgba(rv, px, 64, 64)))
	var rib := _grid(res, extent * 0.5, func(x: float, _z: float) -> float: return 600.0 - 0.5 * absf(x))
	var rr := SnowHold.from_grid(rib, res, extent, px)
	_check("the crest of a rib is below neutral", int(_rgba(rr, px, 64, 64)[1]) < 105, str(_rgba(rr, px, 64, 64)))
	var cone := _grid(res, extent * 0.5, func(x: float, z: float) -> float: return maxf(0.0, 900.0 - 0.3 * sqrt(x * x + z * z)))
	var rc := SnowHold.from_grid(cone, res, extent, px)
	_check("a cone's top is scoured and the plain round it is not", int(_rgba(rc, px, 64, 64)[2]) > 60 and _rgba(rf, px, 64, 64)[2] == 0
		and int(_rgba(rc, px, 4, 4)[2]) < 10, str([_rgba(rc, px, 64, 64), _rgba(rc, px, 4, 4)]))
	_check("a texture's size is its side squared in four bytes", rf.size() == px * px * 4)
	# A texel of NAN is no ground and stays all zero.
	var bare := PackedFloat32Array()
	bare.resize(16)
	bare.fill(NAN)
	var hh := PackedFloat32Array()
	hh.resize(4)
	hh.fill(NAN)
	var out := SnowHold.assemble(bare, 4, hh, 2, 100.0)
	var zero := true
	for b in out:
		if b != 0:
			zero = false
	_check("no ground at all is all zeros", zero and out.size() == 64)
	# The stand-in for the far layer at a coarser texture than its grid is still ground everywhere.
	var coarse := SnowHold.from_grid(flat, res, extent, 64)
	_check("a texture coarser than its grid is whole", _rgba(coarse, 64, 0, 0)[3] == 255 and _rgba(coarse, 64, 63, 63)[3] == 255)


func _test_order_and_missing() -> void:
	var z := 12
	var tile := _site_tile(z)
	var n := SnowHold.TILE_PX
	var half := 7000.0
	var px := 256
	var all := PackedByteArray()
	all.resize(n * n)
	all.fill(1)
	var h := PackedFloat32Array()
	h.resize(n * n)
	for r in n:
		for c in n:
			h[r * n + c] = 800.0 + 120.0 * sin(float(c) * 0.11) * cos(float(r) * 0.07) + float((r * 7 + c * 13) % 5)
	var tiles := [tile, Vector2i(tile.x + 1, tile.y), Vector2i(tile.x, tile.y + 1), Vector2i(tile.x + 1, tile.y + 1)]
	var parts: Array = []
	for t: Vector2i in tiles:
		parts.append(SnowHold.tile_partial(h, t, z, LAT, LON, half, px, all))
	var fwd := SnowHold.finish(parts, px, half)
	var rev := parts.duplicate()
	rev.reverse()
	var back := SnowHold.finish(rev, px, half)
	_check("the tiles in any order make the same bytes", fwd == back)
	# A tile that never came leaves its texels invalid and all zero.
	var only := SnowHold.finish([parts[0]], px, half)
	var rc: Rect2i = parts[0]["rect"]
	var far_x := rc.position.x + rc.size.x + 6
	var hole_ok := true
	if far_x < px:
		for y in range(rc.position.y, rc.position.y + rc.size.y, 8):
			var t := _rgba(only, px, far_x, y)
			if t != [0, 0, 0, 0]:
				hole_ok = false
	_check("a missing tile is texels with no ground: all zeros, not neutral colour", hole_ok)
	_check("and the one that came is ground", int(_rgba(only, px, rc.position.x + rc.size.x / 2, rc.position.y + rc.size.y / 2)[3]) == 255)
	# A tile's partial is small: its sums are only over the texels it touches.
	_check("a partial holds only its own texels", (parts[0]["bare"] as PackedFloat32Array).size() == rc.size.x * rc.size.y
		and rc.size.x * rc.size.y < px * px)


func _test_cache() -> void:
	var px := 64
	var rgba := PackedByteArray()
	rgba.resize(px * px * 4)
	for i in rgba.size():
		rgba[i] = (i * 7 + i / 13) & 255
	var file := SnowHold.encode_cache(rgba, px, 11, true, 0)
	var back := SnowHold.decode_cache(file)
	_check("a cache file round-trips byte for byte", not back.is_empty() and back["rgba"] == rgba and int(back["px"]) == px
		and int(back["zoom"]) == 11 and bool(back["complete"]))
	_check("an incomplete file says so", not bool(SnowHold.decode_cache(SnowHold.encode_cache(rgba, px, 11, false, 0))["complete"]))
	_check("a truncated file is refused", SnowHold.decode_cache(file.slice(0, file.size() - 5)).is_empty()
		and SnowHold.decode_cache(file.slice(0, 20)).is_empty() and SnowHold.decode_cache(PackedByteArray()).is_empty())
	var wrong := file.duplicate()
	wrong[4] = 99   # the version
	_check("another version is refused", SnowHold.decode_cache(wrong).is_empty())
	var bad := file.duplicate()
	bad[0] = 0
	_check("another magic is refused", SnowHold.decode_cache(bad).is_empty())
	_check("a size that does not match the pixels is refused", SnowHold.decode_cache(SnowHold.encode_cache(rgba, 48, 11, true, 0)).is_empty())
	_check("the cache path carries the site token the cache refresh deletes by",
		SnowHoldService.cache_path(LAT, LON, 45000.0, 2048).contains("_%s_" % TerrainCacheSettings.coord_token(LAT, LON))
		and SnowHoldService.cache_path(LAT, LON, 45000.0, 2048).begins_with("user://terrain_cache/snow/hold_v"))
	# Deleting by the site's token takes the hold files with the DEM (made-up site, nothing real).
	var lat2 := 12.3456
	var lon2 := 65.4321
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SnowHoldService.DIR))
	var p := SnowHoldService.cache_path(lat2, lon2, 45000.0, 1024)
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f != null:
		f.store_buffer(file)
		f.close()
	var existed := FileAccess.file_exists(p)
	TerrainCacheSettings.invalidate_dem(lat2, lon2)
	_check("invalidating a site's DEM deletes its hold files", existed and not FileAccess.file_exists(p))
	if f != null:
		f = FileAccess.open(p, FileAccess.WRITE)
		f.store_buffer(file)
		f.close()
	_check("delete_for_site removes the site's files and no others", SnowHoldService.delete_for_site(lat2, lon2) == 1 and not FileAccess.file_exists(p))


func _pump(svc: SnowHoldService, max_ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while svc.busy() and Time.get_ticks_msec() - t0 < max_ms:
		svc._process(0.0)
		OS.delay_msec(5)
	svc._process(0.0)


func _test_service() -> void:
	var was := IMG.offline_for_test
	IMG.offline_for_test = true
	var half := 45000.0
	var cols := 129
	var base := _base(cols, half, func(x: float, z: float) -> float: return 400.0 + 300.0 * sin(x * 0.0003) * cos(z * 0.0003))
	var det_res := 256
	var det_grid := _grid(det_res, 4000.0, func(x: float, _z: float) -> float: return 0.4 * x)
	var svc := SnowHoldService.new()
	svc.set_grids(base, {"grid": det_grid, "res": det_res, "half_m": 4000.0})
	svc.ensure(LAT, LON, half, 4000.0, 2)
	_pump(svc, 20000)
	var st := svc.state()
	_check("offline, the far layer is the base grid's stand-in", str(st["far"]) == "grid" and svc.has_far(), str(st))
	_check("the near layer is the detail DEM at its own size (256)", str(st["near"]) == "dem" and int(st["px_near"]) == 256, str(st))
	_check("nothing was asked of the network", int(st["tiles"]) == 0 and int(st["bytes"]) == 0)
	var far := svc.far_image()
	_check("the far texture is a square the tier allows", int(far["px"]) >= 256 and int(far["px"]) <= 2048
		and svc.far_rgba().size() == int(far["px"]) * int(far["px"]) * 4 and (far["image"] as Image).has_mipmaps())
	var nr := svc.near_image()
	_check("the near layer sees the 22 degree slope as no rock", _rgba(svc.near_rgba(), int(nr["px"]), 100, 100)[0] == 0
		and _rgba(svc.near_rgba(), int(nr["px"]), 100, 100)[3] == 255)
	# Asking again for the same map does nothing; the tier changes the cap.
	var rev := int(far["rev"])
	svc.ensure(LAT, LON, half, 4000.0, 2)
	_check("asking again for the same map changes nothing", int(svc.far_image()["rev"]) == rev)
	svc.invalidate()
	_check("invalidate clears both layers", not svc.has_far() and not svc.has_near() and str(svc.state()["far"]) == "none")
	svc.ensure(LAT, LON, half, 4000.0, 0)
	_pump(svc, 20000)
	_check("at the lowest tier the far texture is at most 1024", svc.has_far() and int(svc.far_image()["px"]) <= 1024)
	# A base grid finer than a Terrarium pixel is the far layer for good, with nothing to fetch.
	var fine := SnowHoldService.new()
	fine.set_grids(_base(257, 4000.0, func(x: float, _z: float) -> float: return 0.1 * x), {})
	fine.ensure(LAT, LON, 4000.0, 0.0, 2)
	_pump(fine, 20000)
	_check("a fine base grid is its own far layer, no near layer", str(fine.state()["far"]) == "grid" and str(fine.state()["near"]) == "none"
		and int(fine.state()["tiles"]) == 0, str(fine.state()))
	# A 24 x 24 detail grid (the no-key fallback) says nothing: no near layer.
	var tiny := SnowHoldService.new()
	tiny.set_grids(base, {"grid": _grid(24, 4000.0, func(_x: float, _z: float) -> float: return 0.0), "res": 24, "half_m": 4000.0})
	tiny.ensure(LAT, LON, half, 4000.0, 2)
	_pump(tiny, 20000)
	_check("a tiny detail grid makes no near layer", str(tiny.state()["near"]) == "none" and str(tiny.state()["far"]) == "grid")
	# No base grid at all: nothing, and no error.
	var none := SnowHoldService.new()
	none.ensure(LAT, LON, half, 4000.0, 2)
	_check("with no grids there is nothing to make", not none.has_far() and not none.has_near() and not none.busy())
	# A whole cache file is the far layer at once, with no fetch; an incomplete one is shown too.
	var lat2 := 12.3456
	var lon2 := 65.4321
	var pl := SnowHold.plan(lat2, lon2, half, SnowHold.FAR_PX_M, SnowHold.FAR_MAX_TILES)
	var side := SnowHold.side_for(2.0 * half, float(pl["px_m"]), SnowHoldService.FAR_CAP_HIGH)
	var bytes := PackedByteArray()
	bytes.resize(side * side * 4)
	for i in range(0, bytes.size(), 4):
		bytes[i + 3] = 255
		bytes[i] = 200
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SnowHoldService.DIR))
	var cp := SnowHoldService.cache_path(lat2, lon2, half, side)
	var cf := FileAccess.open(cp, FileAccess.WRITE)
	cf.store_buffer(SnowHold.encode_cache(bytes, side, int(pl["z"]), true, 0))
	cf.close()
	var cached := SnowHoldService.new()
	cached.set_grids(base, {})
	cached.ensure(lat2, lon2, half, 0.0, 2)
	_pump(cached, 20000)
	_check("a whole cache file is the far layer, with nothing fetched", str(cached.state()["far"]) == "dem" and bool(cached.state()["complete"])
		and cached.far_rgba()[0] == 200 and int(cached.state()["tiles"]) == 0, str(cached.state()))
	cf = FileAccess.open(cp, FileAccess.WRITE)
	cf.store_buffer(SnowHold.encode_cache(bytes, side, int(pl["z"]), false, 0))
	cf.close()
	var part := SnowHoldService.new()
	part.set_grids(base, {})
	part.ensure(lat2, lon2, half, 0.0, 2)
	_pump(part, 20000)
	_check("an incomplete cache file is shown and not trusted", str(part.state()["far"]) == "dem" and not bool(part.state()["complete"]), str(part.state()))
	SnowHoldService.delete_for_site(lat2, lon2)
	for s: Node in [cached, part]:
		s.free()
	for s: Node in [svc, fine, tiny, none]:
		s.free()
	IMG.offline_for_test = was


func _test_noise() -> void:
	var t0 := Time.get_ticks_msec()
	var rgba := SnowHold.noise_rgba()
	var ms := Time.get_ticks_msec() - t0
	var n := SnowHold.NOISE_PX
	print("snow-selftest   noise texture %d x %d made in %d ms" % [n, n, ms])
	_check("the noise texture is 256 x 256 RGBA", rgba.size() == n * n * 4)
	var stats_ok := true
	var seam_ok := true
	var alpha_ok := true
	var detail: Array = []
	for ch in 3:
		var mean := 0.0
		var sq := 0.0
		var step_in := 0.0
		var step_seam := 0.0
		for y in n:
			for x in n:
				var v := float(rgba[(y * n + x) * 4 + ch]) / 255.0
				mean += v
				sq += (v - 0.5) * (v - 0.5)
				var right := float(rgba[(y * n + (x + 1) % n) * 4 + ch]) / 255.0
				if x == n - 1:
					step_seam = maxf(step_seam, absf(right - v))
				else:
					step_in = maxf(step_in, absf(right - v))
			var below := absf(float(rgba[(((y + 1) % n) * n + y) * 4 + ch]) - float(rgba[(y * n + y) * 4 + ch])) / 255.0
			if y == n - 1:
				step_seam = maxf(step_seam, below)
		mean /= float(n * n)
		var sd := sqrt(sq / float(n * n))
		detail.append([mean, sd, step_in, step_seam])
		if absf(mean - 0.5) > 0.01 or absf(sd - SnowHold.NOISE_SD) > 0.012:
			stats_ok = false
		if step_seam > step_in + 0.004:
			seam_ok = false
	for i in n:
		if rgba[i * 37 * 4 + 3] != 255:
			alpha_ok = false
	_check("every channel has mean 0.5 and the spread the gains were set for", stats_ok, str(detail))
	_check("every channel tiles: no step across the seam larger than inside", seam_ok, str(detail))
	_check("alpha is solid (a mip is then the plain mean)", alpha_ok)
	var img := SnowHold.noise_image()
	_check("the image has its mipmaps", img.has_mipmaps() and img.get_width() == n and img.get_format() == Image.FORMAT_RGBA8)
	_check("it is the same bytes every time", SnowHold.noise_rgba() == rgba)


func _test_shader_text() -> void:
	var inc := _txt(P_INC)
	var body := _txt(P_BODY)
	_check("the hold map's include exists and the terrain includes it", not inc.is_empty() and body.contains("#include \"res://core/snow/snow_map.gdshaderinc\""))
	_check("the old 0.40 floor is gone from the snow cover", not body.contains("(0.40 + 0.60 * slope_hold)") and not body.contains("0.40 + 0.60"))
	_check("the two pinned snow lines are untouched", body.contains("float wxl_sa = wxl_snow_amount(snow_amount);")
		and body.contains("float wxl_sd = wxl_snow_depth(snow_depth_m);"))
	_check("the mesh slope uniforms keep their defaults", body.contains("uniform float snow_slope_min : hint_range(0.0, 1.0) = 0.45;")
		and body.contains("uniform float snow_slope_max : hint_range(0.0, 1.0) = 0.80;"))
	_check("with no snow the block is not entered", body.contains("if (wxl_sa > 0.001 || wxl_sd > 0.001) {"))
	_check("with no map the mesh slope alone is the hold", body.contains("snm_k = slope_hold;")
		and body.contains("snow_map_receive > 0.5 && (snow_hold_rect.w > 0.5 || snow_hold_near_rect.w > 0.5)"))
	# Every name the include declares is snm_ / SNM_ (or one of the four globals and the receive switch).
	var rx := RegEx.new()
	rx.compile("(?m)^(?:const\\s+)?(?:float|vec2|vec3|vec4|int|bool)\\s+([A-Za-z_0-9]+)\\s*[(=]")
	var bad: Array = []
	for m in rx.search_all(inc):
		var nm := m.get_string(1)
		if not (nm.begins_with("snm_") or nm.begins_with("SNM_")):
			bad.append(nm)
	var rg := RegEx.new()
	rg.compile("(?m)^(?:global\\s+)?uniform\\s+\\w+\\s+([A-Za-z_0-9]+)")
	var allowed := ["snow_hold_tex", "snow_hold_near_tex", "snow_hold_rect", "snow_hold_near_rect", "snow_map_receive", "snow_noise_tex"]
	for m in rg.search_all(inc):
		if not allowed.has(m.get_string(1)):
			bad.append(m.get_string(1))
	_check("the include's names are snm_ / SNM_ and the five uniforms only", bad.is_empty(), str(bad))
	var rl := RegEx.new()
	rl.compile("(?:float|vec4)\\s+(snm_[A-Za-z_0-9]+)")
	var locals: Array = []
	for m in rl.search_all(body):
		if not locals.has(m.get_string(1)):
			locals.append(m.get_string(1))
	locals.sort()
	# (Other phases add their own snm_ locals: the rule is that none is a function of the include's.)
	var rf := RegEx.new()
	rf.compile("(?m)^(?:float|vec2|vec3|vec4)\\s+(snm_[A-Za-z_0-9]+)\\s*\\(")
	var funcs: Array = []
	for m in rf.search_all(inc):
		funcs.append(m.get_string(1))
	var clash: Array = []
	for nm: String in locals:
		if funcs.has(nm):
			clash.append(nm)
	_check("the terrain body's snm_ locals include the hold's three, and none is a function of the include's",
		locals.has("snm_foot") and locals.has("snm_k") and locals.has("snm_m") and clash.is_empty() and funcs.size() >= 10, str([locals, clash]))
	var blk := body.substr(body.find("if (wxl_sa > 0.001 || wxl_sd > 0.001) {"))
	blk = blk.substr(0, blk.find("// F-048 1b: hail patches"))
	_check("the look runs only inside the snow block, and only where the map has ground",
		body.count("snm_cover(") == 1 and blk.contains("snm_cover(snm_kt, snm_dc.x, snm_fz)") and blk.contains("if (snm_lw > 0.001) {") and blk.contains("if (snm_hsw.z > 0.001) {")
		and body.count("snm_rock(") == 1 and blk.contains("snm_rock(") and body.count("snm_snow(") == 1 and blk.contains("snm_snow("))
	_check("with no map the old cover line still stands", blk.contains("float cover = clamp(cover_strength * snm_k + n * 0.05 * cover_strength * snm_k, 0.0, 1.0);"))

	var code := ""
	for line in inc.split("\n"):
		code += line.split("//")[0] + "\n"
	_check("no derivatives, no TIME, no instance uniform in the include", not code.contains("dFdx") and not code.contains("dFdy")
		and not code.contains("fwidth") and not code.contains("TIME") and not code.contains("instance uniform"))
	_check("the map is read by level (textureLod), never by a plain lookup", inc.contains("textureLod(snow_hold_tex") and inc.contains("textureLod(snow_hold_near_tex")
		and not inc.contains("texture(snow_hold"))
	_check("the reader divides the premultiplied colour by its alpha", inc.contains("t.rgb / t.a") and inc.contains("SNM_VALID_MIN"))
	_check("the near layer hands over over the last tenth of its own width", inc.contains("smoothstep(0.0, SNM_NEAR_BLEND"))
	_check("the body adds no new snow_amount text after the pinned line", not body.substr(body.find("float wxl_sa = wxl_snow_amount(snow_amount);") + 50).contains("snow_amount"))
	# project.godot declares the four globals, never added at runtime.
	var pg := _txt("res://project.godot")
	_check("project.godot declares the four hold globals", pg.contains("snow_hold_tex={\n\"type\": \"sampler2D\"") and pg.contains("snow_hold_near_tex={\n\"type\": \"sampler2D\"")
		and pg.contains("snow_hold_rect={\n\"type\": \"vec4\"") and pg.contains("snow_hold_near_rect={\n\"type\": \"vec4\""))
	_check("the globals start off (w 0)", pg.contains("snow_hold_rect={\n\"type\": \"vec4\",\n\"value\": Vector4(0, 0, 1, 0)")
		and pg.contains("snow_hold_near_rect={\n\"type\": \"vec4\",\n\"value\": Vector4(0, 0, 1, 0)"))
	var rt := _txt("res://core/snow/snow_runtime.gd")
	_check("the noise texture is a declared global, made on a worker, and the hold map stays off until it is there",
		pg.contains("snow_noise_tex={\n\"type\": \"sampler2D\"") and rt.contains("WorkerThreadPool.add_task(_make_noise)")
		and rt.contains("if not _enabled or _noise_tex == null:") and rt.contains("global_shader_parameter_set(\"snow_noise_tex\", _noise_tex)")
		and rt.contains("WorkerThreadPool.wait_for_task_completion(_noise_task)"))
	_check("the runtime never adds a global", not rt.contains("global_shader_parameter_add"))
	_check("the runtime puts both rects off on exit", rt.contains("func _exit_tree") and rt.contains("_clear_globals()"))
	var tl := _txt("res://core/terrain/terrain_loader.gd")
	_check("the loader hands the detail DEM over before it resamples it, at both sites",
		tl.count("_hand_detail_to_snow(grid, cols, rows)") == 2
		and tl.find("_hand_detail_to_snow(grid, cols, rows)") < tl.find("grid = TerrainBuilder.resample(grid, cols, rows, DETAIL_MESH_RES)"))
	_check("a drape swap gives the edit tiles the new material, and the refresh drops the maps",
		tl.contains("_height_field.set_material(_detail_ground_material(terrain))\n\t_stamp_drape_mercator_bboxes(terrain)")
		and tl.contains("snow().invalidate()") and tl.contains("SnowHoldService.delete_for_site(_lat, _lon)"))
	_check("the harness keeps the snow cache between runs", _txt("res://tools/harness.ps1").contains("\"far\", \"snow\")"))
	_check("the world check exists", FileAccess.file_exists("res://tools/checks/snow_hold_check.gd"))
