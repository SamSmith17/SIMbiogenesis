class_name StormSwath
extends RefCounted
## The peak-wind map of a storm (F-048 slice 6a): the strongest gust every cell of a square round
## a point ever feels, when, and which way it blew. Pure.
##
## A kind with an object on the ground (StormEvent.core_at, a tornado) is stamped from the path
## of that object: its wind is only strong near it, so each sample of the path writes the cells
## within reach of it and nothing else. Any other kind is scanned in time cell by cell (slow:
## fine on a worker thread, and `n` of 64 or less).
##
## Map: {n, half_m, centre, gust (m/s), hour_off (hours after the track's start: never absolute
## hours in a float32), dir (compass bearing the wind came FROM, degrees)}, row j (south) x
## column i (east), cell centres at centre + ((i + 0.5) / n - 0.5) * 2 half_m.

## Under this the picture is clear.
const SHOW_MIN_MS := 20.0
## Where each EF band starts (3 s gust, m/s) and its colour: amber to violet.
const EDGES_MS := [29.06, 38.45, 49.62, 60.8, 74.2, 89.4]
const COLORS := [Color(1.0, 0.82, 0.25, 0.55), Color(1.0, 0.72, 0.18, 0.8), Color(1.0, 0.55, 0.12, 0.85),
	Color(0.95, 0.30, 0.18, 0.88), Color(0.85, 0.15, 0.40, 0.9), Color(0.62, 0.15, 0.72, 0.92),
	Color(0.42, 0.20, 0.90, 0.95)]


static func cell_xz(map: Dictionary, i: int, j: int) -> Vector2:
	var n := int(map["n"])
	var half := float(map["half_m"])
	var c: Vector2 = map["centre"]
	return c + Vector2(((float(i) + 0.5) / float(n) - 0.5) * 2.0 * half, ((float(j) + 0.5) / float(n) - 0.5) * 2.0 * half)


static func build(ev: Dictionary, centre: Vector2, half_m: float, n: int) -> Dictionary:
	n = clampi(n, 2, 512)
	var map := {"n": n, "half_m": half_m, "centre": centre, "gust": PackedFloat32Array(),
		"hour_off": PackedFloat32Array(), "dir": PackedFloat32Array()}
	var gust := PackedFloat32Array()
	gust.resize(n * n)
	var hoff := PackedFloat32Array()
	hoff.resize(n * n)
	var dirs := PackedFloat32Array()
	dirs.resize(n * n)
	if not ev.is_empty() and ev.has("track"):
		if StormEvent.has_core(str(ev.get("kind", ""))):
			_stamp_core(ev, map, gust, hoff, dirs)
		else:
			_scan(ev, map, gust, hoff, dirs)
	map["gust"] = gust
	map["hour_off"] = hoff
	map["dir"] = dirs
	return map


static func _stamp_core(ev: Dictionary, map: Dictionary, gust: PackedFloat32Array,
		hoff: PackedFloat32Array, dirs: PackedFloat32Array) -> void:
	var t0 := StormEvent.start_h(ev)
	var t1 := StormEvent.end_h(ev)
	# The time it is on the ground, to 10 s.
	var ta := INF
	var tb := -INF
	var steps := clampi(int(ceil((t1 - t0) * 360.0)), 8, 20000)
	for i in steps + 1:
		var h := t0 + (t1 - t0) * float(i) / float(steps)
		if bool(StormEvent.core_at(ev, h)["on"]):
			ta = minf(ta, h)
			tb = maxf(tb, h)
	if not is_finite(ta):
		return
	ta = maxf(ta - 10.0 / 3600.0, t0)
	tb = minf(tb + 10.0 / 3600.0, t1)
	# Two passes along the path: close in, a sample every 0.3 core radii; further out, where the
	# wind changes slowly, one every 0.75 (the error is second order in the spacing).
	for far in [false, true]:
		_pass(ev, map, gust, hoff, dirs, ta, tb, far)


static func _pass(ev: Dictionary, map: Dictionary, gust: PackedFloat32Array, hoff: PackedFloat32Array,
		dirs: PackedFloat32Array, ta: float, tb: float, far: bool) -> void:
	var n := int(map["n"])
	var half := float(map["half_m"])
	var centre: Vector2 = map["centre"]
	var cell := 2.0 * half / float(n)
	var t0 := StormEvent.start_h(ev)
	var ratio := float(ev.get("gust_ratio", 1.0))
	var south := bool(ev.get("south", false))
	var h := ta
	while h <= tb:
		var c := StormEvent.core_at(ev, h)
		var vel: Vector2 = c["vel"]
		var spd := maxf(vel.length(), 0.5)
		var rm := float(c["rm_m"])
		var vmax := float(c["vmax"])
		var ds := maxf(minf(0.8 * cell, 0.3 * rm), 1.0)
		if far:
			ds = maxf(0.75 * rm, ds)
		var step_h := ds / spd / 3600.0
		if not bool(c["on"]) or vmax <= 0.0:
			h += step_h
			continue
		var cx := float(c["x"])
		var cz := float(c["z"])
		# How far out the wind (the vortex and the motion carried with it) can still show.
		var inner := 2.5 * rm if far else 0.0
		var reach := 2.5 * rm
		if far:
			var lo := rm
			var hi := 6.0 * half
			for _i in 12:
				var mid := 0.5 * (lo + hi)
				var fade := exp(-(mid - rm) / (4.0 * rm))
				if StormEvent.vortex_vt(mid, rm, vmax) + fade * spd >= SHOW_MIN_MS:
					lo = mid
				else:
					hi = mid
			reach = lo
		if far and reach <= inner:
			h += step_h
			continue
		var i0 := maxi(int(floor((cx - reach - centre.x + half) / cell)), 0)
		var i1 := mini(int(floor((cx + reach - centre.x + half) / cell)), n - 1)
		var j0 := maxi(int(floor((cz - reach - centre.y + half) / cell)), 0)
		var j1 := mini(int(floor((cz + reach - centre.y + half) / cell)), n - 1)
		if i0 <= i1 and j0 <= j1:
			var r2 := reach * reach
			var in2 := inner * inner
			var hk := float(h - t0)
			for j in range(j0, j1 + 1):
				var pz := centre.y + ((float(j) + 0.5) / float(n) - 0.5) * 2.0 * half - cz
				for i in range(i0, i1 + 1):
					var px := centre.x + ((float(i) + 0.5) / float(n) - 0.5) * 2.0 * half - cx
					var q := px * px + pz * pz
					if q > r2 or q < in2:
						continue
					var k := j * n + i
					var r := sqrt(q)
					# The most it could be here: if that is not more than the cell has, skip the rest.
					if (StormEvent.vortex_vt(r, rm, vmax) + (1.0 if r <= rm else exp(-(r - rm) / (4.0 * rm))) * spd) * ratio <= gust[k]:
						continue
					var wnd := StormEvent.vortex_wind(Vector2(px, pz), rm, vmax, vel, south)
					var g := wnd.length() * ratio
					if g > gust[k]:
						gust[k] = g
						hoff[k] = hk
						dirs[k] = fposmod(WindMath.from_deg_of(wnd), 360.0)
		h += step_h


static func _scan(ev: Dictionary, map: Dictionary, gust: PackedFloat32Array,
		hoff: PackedFloat32Array, dirs: PackedFloat32Array) -> void:
	var n := int(map["n"])
	var half := float(map["half_m"])
	var centre: Vector2 = map["centre"]
	var t0 := StormEvent.start_h(ev)
	var t1 := StormEvent.end_h(ev)
	var reach := float(ev["radius_m"]) * 1.6 + 2.0 * half
	# The time the storm is within reach of the square.
	var ta := INF
	var tb := -INF
	var steps := clampi(int(ceil((t1 - t0) * 120.0)), 8, 4000)
	for i in steps + 1:
		var h := t0 + (t1 - t0) * float(i) / float(steps)
		var st := StormEvent.state_at(ev, h)
		if bool(st["active"]) and Vector2(float(st["x"]), float(st["z"])).distance_to(centre) < reach + 60000.0:
			ta = minf(ta, h)
			tb = maxf(tb, h)
	if not is_finite(ta):
		return
	var nt := clampi(int(ceil((tb - ta) * 3600.0 / 30.0)), 8, 48)
	var dt := (tb - ta) / float(nt)
	for j in n:
		for i in n:
			var p := cell_xz(map, i, j)
			var best := -1.0
			var bh := ta
			for s in nt + 1:
				var h := ta + dt * float(s)
				var g := float(StormEvent.field_at(ev, p.x, p.y, h)["gust_ms"])
				if g > best:
					best = g
					bh = h
			if best <= 0.0:
				continue
			for s in range(-4, 5):
				var h := bh + dt * float(s) / 4.0
				var f := StormEvent.field_at(ev, p.x, p.y, h)
				var g := float(f["gust_ms"])
				if g > best:
					best = g
					bh = h
			var f2 := StormEvent.field_at(ev, p.x, p.y, bh)
			var k := j * n + i
			gust[k] = best
			hoff[k] = float(bh - t0)
			var w: Vector2 = f2["wind"]
			dirs[k] = fposmod(WindMath.from_deg_of(w), 360.0) if w.length() > 0.01 else 0.0


## The strongest gust at a point (bilinear between cell centres; the nearest edge value past the
## outermost centres). 0 outside the square.
static func at(map: Dictionary, x: float, z: float) -> float:
	var n := int(map["n"])
	var half := float(map["half_m"])
	var c: Vector2 = map["centre"]
	var fx := (x - c.x + half) / (2.0 * half) * float(n) - 0.5
	var fz := (z - c.y + half) / (2.0 * half) * float(n) - 0.5
	if fx < -0.5 or fz < -0.5 or fx > float(n) - 0.5 or fz > float(n) - 0.5:
		return 0.0
	var g: PackedFloat32Array = map["gust"]
	var i0 := clampi(int(floor(fx)), 0, n - 1)
	var j0 := clampi(int(floor(fz)), 0, n - 1)
	var i1 := mini(i0 + 1, n - 1)
	var j1 := mini(j0 + 1, n - 1)
	var tx := clampf(fx - float(i0), 0.0, 1.0)
	var tz := clampf(fz - float(j0), 0.0, 1.0)
	return lerpf(lerpf(g[j0 * n + i0], g[j0 * n + i1], tx), lerpf(g[j1 * n + i0], g[j1 * n + i1], tx), tz)


## Colour of a gust: clear under SHOW_MIN_MS, then amber to violet in steps at each EF threshold.
static func color_of(gust_ms: float) -> Color:
	if gust_ms < SHOW_MIN_MS:
		return Color(1.0, 0.82, 0.25, 0.0)  # clear, in the first band's colour: no dark rim when filtered
	var band := 0
	for e in EDGES_MS:
		if gust_ms >= float(e):
			band += 1
	return COLORS[band]


## An RGBA picture, one pixel a cell (x east, y south: UV = position over the square).
static func image(map: Dictionary) -> Image:
	var n := int(map["n"])
	var g: PackedFloat32Array = map["gust"]
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for j in n:
		for i in n:
			img.set_pixel(i, j, color_of(g[j * n + i]))
	return img
