class_name RampJoin
extends RefCounted

## How a street leaves another one at grade (F-058 phase 5b), pure. Where a ramp and
## its road overlap they are one surface: the ramp takes the road's height and tilt
## until their edges have parted (StreetProfile._ride). From there it has its own
## heights: these helpers keep them within its grade and lean it into its bends.

## A ramp's end this near a road it should share a point with is moved onto it (m, estimate).
const SNAP_M := 2.0
## The most a ramp leans, and the side friction its design speed counts on
## (AASHTO's urban ramps: 6 %, about 0.16 at 40 mph).
const LEAN := 0.06
const FRICTION := 0.16
const TURN_M := 12.0


## The order streets get their heights in: `order` with every host before what rides on it.
static func hosts_first(chains: Array, order: Array) -> Array:
	var out: Array = []
	var state := {}   # 1 = being placed, 2 = placed
	for start: int in order:
		var stack: Array = [start]
		while not stack.is_empty():
			var ci: int = stack[-1]
			if state.get(ci, 0) == 2:
				stack.pop_back()
				continue
			var open := false
			if state.get(ci, 0) == 0:
				state[ci] = 1
				for k in ["ride_a", "ride_b"]:
					var h := int(chains[ci][k])
					if h >= 0 and state.get(h, 0) == 0 and not chains[h]["dead"]:
						stack.append(h)
						open = true
			if not open:
				state[ci] = 2
				out.append(ci)
				stack.pop_back()
	return out


## How many samples `miss` metres are eased off over at grade `lim`.
static func ease_samples(miss: float, lim: float, ds: float, least_m: float) -> int:
	return maxi(1, int(maxf(least_m, 1.5 * absf(miss) / maxf(lim * 0.6, 0.01)) / ds))


## Keeps hs[i0..i1] within `lim`, both ends staying where they are; a stretch too
## short for its climb gets the grade it needs. Returns the grade used.
static func hold_grade(hs: PackedFloat32Array, i0: int, i1: int, ds: float, lim: float) -> float:
	var n := i1 - i0
	if n < 2:
		return lim
	var a := hs[i0]
	var b := hs[i1]
	lim = maxf(lim, absf(b - a) / (float(n) * ds) * 1.02)
	for i in range(i0 + 1, i1):
		var da := lim * ds * float(i - i0)
		var db := lim * ds * float(i1 - i)
		hs[i] = clampf(hs[i], maxf(a - da, b - db), minf(a + da, b + db))
	for i in range(i0 + 1, i1):
		hs[i] = minf(hs[i], hs[i - 1] + lim * ds)
	for i in range(i1 - 1, i0, -1):
		hs[i] = minf(hs[i], hs[i + 1] + lim * ds)
	return lim


## How a ramp leans at `s` (rise per metre along StreetNet.normal_at): the outside
## of a bend is the higher side.
static func lean(c: Dictionary, s: float) -> float:
	var l := float(c["L"])
	if l < TURN_M:
		return 0.0
	var p := StreetNet.point_at(c, clampf(s, 0.0, l))
	var a := StreetNet.point_at(c, clampf(s - TURN_M, 0.0, l))
	var b := StreetNet.point_at(c, clampf(s + TURN_M, 0.0, l))
	var d0 := p - a
	var d1 := b - p
	if d0.length() < 2.0 or d1.length() < 2.0:
		return 0.0
	var turn := d0.angle_to(d1) / ((d0.length() + d1.length()) * 0.5)   # 1 / radius, + toward +z from +x
	var tags: Dictionary = c.get("tags", {})
	var kmh := RoadRules.parse_maxspeed(str(tags["maxspeed"])) if tags.has("maxspeed") else 64.0
	if is_nan(kmh):
		kmh = 64.0
	kmh = minf(kmh, 64.0)
	var tight := kmh * kmh / (127.0 * (LEAN + FRICTION))
	var side := StreetNet.normal_at(c, s)
	var into := signf(d1.dot(side) - d0.normalized().dot(side) * d1.length())
	return -into * LEAN * clampf(absf(turn) * tight, 0.0, 1.0)


## Ramps that miss their road by up to SNAP_M: the road gets a point there and the
## ramp's end moves onto it. `ways` = [{pts, link}], changed in place; returns how many.
static func snap(ways: Array) -> int:
	var at := {}    # centimetre -> how many ways have a point there
	for w: Dictionary in ways:
		for p: Vector2 in w["pts"]:
			var k := Vector2i((p * 100.0).round())
			at[k] = int(at.get(k, 0)) + 1
	var n := 0
	for wi in ways.size():
		var w: Dictionary = ways[wi]
		if not w["link"]:
			continue
		for en in 2:
			var pts: PackedVector2Array = w["pts"]
			var i := 0 if en == 0 else pts.size() - 1
			var p := pts[i]
			if int(at.get(Vector2i((p * 100.0).round()), 0)) > 1:
				continue
			var best := SNAP_M
			var hit: Array = []
			for oi in ways.size():
				if oi == wi:
					continue
				var o: PackedVector2Array = ways[oi]["pts"]
				for k in o.size() - 1:
					if minf(o[k].x, o[k + 1].x) > p.x + SNAP_M or maxf(o[k].x, o[k + 1].x) < p.x - SNAP_M \
							or minf(o[k].y, o[k + 1].y) > p.y + SNAP_M or maxf(o[k].y, o[k + 1].y) < p.y - SNAP_M:
						continue
					var q := Geometry2D.get_closest_point_to_segment(p, o[k], o[k + 1])
					if p.distance_to(q) < best:
						best = p.distance_to(q)
						hit = [oi, k, q]
			if hit.is_empty():
				continue
			var host: PackedVector2Array = ways[hit[0]]["pts"]
			var q: Vector2 = hit[2]
			if q.distance_to(host[hit[1]]) < 0.3:
				q = host[hit[1]]
			elif q.distance_to(host[int(hit[1]) + 1]) < 0.3:
				q = host[int(hit[1]) + 1]
			else:
				host.insert(int(hit[1]) + 1, q)
				ways[hit[0]]["pts"] = host
			pts[i] = q
			w["pts"] = pts
			at[Vector2i((q * 100.0).round())] = 2
			n += 1
	return n
