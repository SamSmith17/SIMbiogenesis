extends SceneTree

## The peak-wind map (offline, F-048 slice 6a).
##   Godot --headless --path . --script core/storms/storm_swath_selftest.gd

const EXPECTED_CHECKS := 16
const H0 := 17758000.0

var _n := 0
var _fails := 0


func _initialize() -> void:
	_test()
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("STORM SWATH SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _n])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String, got: Variant = null) -> void:
	_n += 1
	if not cond:
		_fails += 1
		print("FAIL %s%s" % [what, "" if got == null else "  (got %s)" % str(got)])


func _tor() -> Dictionary:
	return StormEvent.clean({"id": "tn", "kind": "tornado", "peak_ms": 65.0, "gust_ratio": 1.0, "rain_mmh": 50.0,
		"temp_drop_c": 5.0, "pressure_drop_hpa": 60.0, "radius_m": 150.0, "path_m": 15000.0, "seed": 5,
		"track": StormEvent.straight_track(H0, 0.0, 0.0, 225.0, 15.0, 60000.0)})


func _test() -> void:
	var ev := _tor()
	var tp := StormEvent.tornado_at(ev, H0)
	var c := Vector2(float(tp["x"]), float(tp["z"]))
	var dir := (tp["vel"] as Vector2).normalized()
	var t0 := Time.get_ticks_usec()
	var map := StormSwath.build(ev, c, 2000.0, 128)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("swath build 128x128: %.0f ms" % ms)
	_ok(ms < 700.0, "built in good time", ms)
	var n := int(map["n"])
	var g: PackedFloat32Array = map["gust"]
	var h: PackedFloat32Array = map["hour_off"]
	var d: PackedFloat32Array = map["dir"]
	_ok(g.size() == n * n and h.size() == n * n and d.size() == n * n and n == 128, "one value a cell")
	var best := 0.0
	var bi := 0
	for k in g.size():
		if g[k] > best:
			best = g[k]
			bi = k
	_ok(absf(best - 65.0) / 65.0 < 0.1, "the strongest gust is about the peak", best)
	var line := func(p: Vector2) -> float:
		var q := p - c
		return absf(q.x * dir.y - q.y * dir.x)
	var bp := StormSwath.cell_xz(map, bi % n, bi / n)
	var near := INF
	for i in range(-1800, 1801):
		var cc := StormEvent.core_at(ev, H0 + float(i) / 3600.0)
		if bool(cc["on"]):
			near = minf(near, bp.distance_to(Vector2(float(cc["x"]), float(cc["z"]))))
	_ok(near < 80.0, "and stands on the path", near)
	var far := 0
	for k in g.size():
		if g[k] >= 20.0 and float(line.call(StormSwath.cell_xz(map, k % n, k / n))) > 1500.0:
			far += 1
	_ok(far == 0, "nothing strong far from the path", far)
	var strong := 0
	for k in g.size():
		if g[k] >= 20.0:
			strong += 1
	_ok(strong > 200, "a swath, not a dot", strong)
	# Against the field itself at 30 cells near the path.
	var picks: Array = []
	for k in range(0, g.size(), 17):
		var p := StormSwath.cell_xz(map, k % n, k / n)
		var ld := float(line.call(p))
		if g[k] > 25.0 and ld > 120.0 and ld < 700.0:
			picks.append(k)
		if picks.size() >= 30:
			break
	_ok(picks.size() >= 20, "cells to compare", picks.size())
	var worst := 0.0
	for k in picks:
		var p := StormSwath.cell_xz(map, int(k) % n, int(k) / n)
		var brute := 0.0
		for i in range(-1600, 1601):
			brute = maxf(brute, float(StormEvent.field_at(ev, p.x, p.y, H0 + float(i) * 0.25 / 3600.0 + (p - c).dot(dir) / 15.0 / 3600.0)["gust_ms"]))
		worst = maxf(worst, absf(g[int(k)] - brute) / maxf(brute, 1.0))
	_ok(worst < 0.05, "within 5 % of sampling the field itself", worst)
	var hh := h[bi]
	_ok(hh > 0.0 and hh < 3.0 and absf(hh - (H0 - StormEvent.start_h(ev))) < 0.2, "the hour is after the track's start", hh)
	_ok(d[bi] >= 0.0 and d[bi] < 360.0, "a compass bearing")
	_ok(absf(StormSwath.at(map, bp.x, bp.y) - g[bi]) < 0.5, "at() reads the cell it is in")
	var mid := StormSwath.at(map, bp.x + 0.5 * 31.25, bp.y)
	_ok(mid >= minf(g[bi], g[bi + 1]) - 1e-3 and mid <= maxf(g[bi], g[bi + 1]) + 1e-3, "and blends between two")
	_ok(StormSwath.at(map, 1.0e6, 0.0) == 0.0, "nothing outside")
	var img := StormSwath.image(map)
	_ok(img.get_width() == n and img.get_pixel(bi % n, bi / n).a > 0.5 and img.get_pixel(0, 0).a == 0.0, "the picture is clear under 20 m/s")
	_ok(StormSwath.color_of(28.0) != StormSwath.color_of(30.0) and StormSwath.color_of(88.0) != StormSwath.color_of(90.0), "and steps at the EF thresholds")
	# A kind with no object is scanned in time.
	var ws := StormEvent.clean({"id": "w", "kind": "windstorm", "peak_ms": 40.0, "gust_ratio": 1.5, "radius_m": 8000.0,
		"track": StormEvent.straight_track(H0, 0.0, 0.0, 270.0, 20.0, 72000.0)})
	var m2 := StormSwath.build(ws, Vector2.ZERO, 2000.0, 6)
	var mx := 0.0
	for v in (m2["gust"] as PackedFloat32Array):
		mx = maxf(mx, v)
	_ok(mx > 45.0, "any kind can be mapped", mx)
