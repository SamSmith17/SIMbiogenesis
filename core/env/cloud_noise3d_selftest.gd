extends SceneTree

## Offline deterministic selftest for CloudNoise3D (core/env/cloud_noise3d.gd).
##
## Run: Godot.exe.exe --headless --path . --script core/env/cloud_noise3d_selftest.gd
##
## Pins what a screenshot cannot: the size and format of the volume, that a build is
## deterministic (two builds byte-equal, another seed differs), that both channels use a
## real range of the 8 bits, that it is seamless in x, y and z (the step across the wrap is
## about the size of the steps inside), and that the texture wraps it. Prints the build
## time of the default 64^3 volume: the number the driver's worker task costs.
##
## Carries EXPECTED_CHECKS: a Godot runtime error aborts the enclosing test function while
## the suite still prints PASS.

const EXPECTED_CHECKS := 17

var _fails := 0
var _checks := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _initialize() -> void:
	var t0 := Time.get_ticks_usec()
	var imgs := CloudNoise3D.build_images(64, 1337)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("CloudNoise3D: build_images(64) took %.1f ms" % ms)
	_check("the 64^3 build takes under 5 s", ms < 5000.0, "%.0f ms" % ms)
	_test_shape(imgs)
	_test_range(imgs)
	_test_determinism(imgs)
	_test_seamless(imgs)
	_test_texture(imgs)
	_check("expected check count", _checks == EXPECTED_CHECKS,
		"ran %d, expected %d: a runtime error aborted a test function, or update EXPECTED_CHECKS" % [_checks, EXPECTED_CHECKS])
	if _fails == 0:
		print("CLOUD NOISE3D SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("CLOUD NOISE3D SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(1 if _fails > 0 else 0)


func _test_shape(imgs: Array[Image]) -> void:
	_check("64 slices", imgs.size() == 64, str(imgs.size()))
	var ok := true
	for im in imgs:
		if im.get_width() != 64 or im.get_height() != 64 or im.get_format() != Image.FORMAT_RG8 \
				or im.get_data().size() != 64 * 64 * 2 or im.has_mipmaps():
			ok = false
	_check("every slice is 64 x 64, RG8, no mipmaps", ok)
	var small := CloudNoise3D.build_images(16, 5)
	_check("another size gives that many slices of that size",
		small.size() == 16 and small[0].get_width() == 16 and small[15].get_format() == Image.FORMAT_RG8)


func _stats(imgs: Array[Image], channel: int) -> Dictionary:
	var lo := 255
	var hi := 0
	var sum := 0.0
	var n := 0
	for im in imgs:
		var d := im.get_data()
		var i := channel
		while i < d.size():
			var v := int(d[i])
			lo = mini(lo, v)
			hi = maxi(hi, v)
			sum += float(v)
			n += 1
			i += 2
	return {"min": lo, "max": hi, "mean": sum / float(maxi(n, 1))}


func _test_range(imgs: Array[Image]) -> void:
	for c in 2:
		var st := _stats(imgs, c)
		var nm := "R (bulk)" if c == 0 else "G (billow)"
		_check("%s uses a real range of the 8 bits" % nm, int(st["min"]) < 60 and int(st["max"]) > 195,
			"min %d max %d" % [int(st["min"]), int(st["max"])])
		_check("%s has a mean in the middle" % nm, float(st["mean"]) > 90.0 and float(st["mean"]) < 165.0,
			"mean %.1f" % float(st["mean"]))


func _same(a: Array[Image], b: Array[Image]) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if a[i].get_data() != b[i].get_data():
			return false
	return true


func _test_determinism(imgs: Array[Image]) -> void:
	var again := CloudNoise3D.build_images(64, 1337)
	_check("two builds with one seed are byte-equal", _same(imgs, again))
	var other := CloudNoise3D.build_images(64, 99)
	_check("another seed makes another volume", not _same(imgs, other))
	var bulk_differs := _stats(other, 0) != _stats(imgs, 0)
	_check("the other seed differs in its first channel too", bulk_differs)


func _voxel(data: Array, n: int, x: int, y: int, z: int, c: int) -> int:
	return int((data[z] as PackedByteArray)[(y * n + x) * 2 + c])


## The mean and the largest absolute step between neighbouring voxels along `axis`, inside the
## volume, and the same across the wrap (the last voxel to the first), over `lines` lines.
func _steps(imgs: Array[Image], axis: int, c: int, lines: int) -> Dictionary:
	var n := imgs.size()
	var data: Array = []
	for im in imgs:
		data.append(im.get_data())
	var rng := RandomNumberGenerator.new()
	rng.seed = 424242 + axis * 7 + c
	var in_sum := 0.0
	var in_n := 0
	var in_max := 0
	var w_sum := 0.0
	var w_max := 0
	for l in lines:
		var a := rng.randi_range(0, n - 1)
		var b := rng.randi_range(0, n - 1)
		var prev := 0
		var first := 0
		for k in n:
			var v := 0
			match axis:
				0: v = _voxel(data, n, k, a, b, c)
				1: v = _voxel(data, n, a, k, b, c)
				_: v = _voxel(data, n, a, b, k, c)
			if k == 0:
				first = v
			else:
				var d := absi(v - prev)
				in_sum += float(d)
				in_n += 1
				in_max = maxi(in_max, d)
			prev = v
		var wrap := absi(first - prev)
		w_sum += float(wrap)
		w_max = maxi(w_max, wrap)
	return {"in_mean": in_sum / float(maxi(in_n, 1)), "in_max": in_max,
		"w_mean": w_sum / float(lines), "w_max": w_max}


func _test_seamless(imgs: Array[Image]) -> void:
	var axes := ["x", "y", "z"]
	for axis in 3:
		var worst_mean := 0.0
		var worst_max := 0.0
		for c in 2:
			var s := _steps(imgs, axis, c, 300)
			worst_mean = maxf(worst_mean, float(s["w_mean"]) / maxf(float(s["in_mean"]), 0.01))
			worst_max = maxf(worst_max, float(s["w_max"]) / maxf(float(s["in_max"]), 1.0))
		print("seamless %s: wrap/interior mean step %.2f, max step %.2f" % [axes[axis], worst_mean, worst_max])
		_check("seamless in %s: the wrap step is within 1.5x the steps inside" % axes[axis],
			worst_mean <= 1.5 and worst_max <= 1.5, "mean ratio %.2f, max ratio %.2f" % [worst_mean, worst_max])


func _test_texture(imgs: Array[Image]) -> void:
	var tex := CloudNoise3D.make_texture(imgs)
	_check("the texture is a 64^3 RG8 volume with no mipmaps",
		tex.get_width() == 64 and tex.get_height() == 64 and tex.get_depth() == 64
		and tex.get_format() == Image.FORMAT_RG8 and not tex.has_mipmaps())
	var empty := CloudNoise3D.make_texture([] as Array[Image])
	_check("an empty list makes a texture object and no error", empty != null)
	# A headless run has no renderer, so the texture keeps no slices to read back: that part is
	# only checked where the server does keep them.
	var lay := tex.get_data()
	_check("the texture hands its slices back byte-equal (when the renderer keeps them)",
		lay.is_empty() or (lay.size() == 64 and (lay[10] as Image).get_data() == imgs[10].get_data()))
