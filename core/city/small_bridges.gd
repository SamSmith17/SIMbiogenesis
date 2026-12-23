class_name SmallBridges
extends RefCounted

## The crossings no road bridge covers (F-058 phase 5b), pure and worker-safe:
## mapped footbridges as narrow decks landing on plain ground, and culverts where a
## street crosses a carved stream on a level: the street stays its own earth bank
## and the stream goes through it, in pipes when the bed is under PIPE_BED_M wide,
## else in a row of box openings.

const PIPE_BED_M := 4.0
const CELL_M := 3.0           # one box opening (estimate)
## The end wall stands this far past the street's edge: where its level bank ends.
const WALL_OUT := StreetGrader.MARGIN + 0.9
const WALL_T := 0.3
const COVER_M := 0.45         # road over the top of an opening (estimate)
const FOOT_HALF := {"cycleway": 1.5, "bridleway": 1.5, "pedestrian": 2.0, "steps": 1.0, "path": 1.0}
const FOOT_GRADE := 0.12
const FOOT_DEPTH := 0.45
## A mapped footbridge with less than this under it stays a path (m).
const FOOT_MIN_GAP := 0.5
const STEP := 1.5
## Steps up to a footbridge that ends in the air: rise over run (estimate).
const STAIR := 0.5


static func is_foot_bridge(tags: Dictionary) -> bool:
	return not str(tags.get("bridge", "no")) in ["no", ""] and not StreetRules.drawn(tags) \
		and not RoadRules.is_tunnel(tags) and str(tags.get("highway", "")) in \
		["footway", "path", "pedestrian", "steps", "cycleway", "bridleway", "corridor"]


## The mapped bridges the streets stand up by themselves, by the streets' own rule of
## how far they reach (`rule`: {centre, max_m, max_tiles}).
static func standing(roads: Array, rule: Dictionary) -> Array:
	var c: Vector2 = rule["centre"]
	var reach := StreetNet.reach_for(roads, c, float(rule["max_m"]), int(rule["max_tiles"])) - 20.0
	var out: Array = []
	for r: Variant in roads:
		if not (r is Dictionary) or not (r as Dictionary).get("tags") is Dictionary:
			continue
		var t: Dictionary = r["tags"]
		if str(t.get("bridge", "no")) in ["no", ""] or not (StreetRules.drawn(t) or is_foot_bridge(t)):
			continue
		var inside := true
		for p: Vector2 in r["points"]:
			inside = inside and maxf(absf(p.x - c.x), absf(p.y - c.y)) <= reach
		if inside:
			out.append(r)
	return out


## Names the bridges over a rectangle; 0 = none.
static func sig_over(list: Array, rect: Rect2) -> int:
	var h := PackedInt64Array()
	for r: Dictionary in list:
		var pts := PackedVector2Array(r["points"])
		var bb := Rect2(pts[0], Vector2.ZERO)
		for p in pts:
			bb = bb.expand(p)
		if bb.grow(1.0).intersects(rect):
			h.append(hash(pts))
	return 0 if h.is_empty() else hash(h)


## Deck records for the mapped footbridges within reach, like DeckProfile.run's.
static func footbridges(roads: Array, centre: Vector2, reach: float, net: StreetNet, gr: StreetGround, under: Array, stats: Dictionary) -> Array:
	var ways: Array = []
	for r: Variant in roads:
		if not (r is Dictionary) or not (r as Dictionary).has("tags"):
			continue
		var t: Dictionary = r["tags"]
		if not is_foot_bridge(t):
			continue
		var pts := PackedVector2Array(r["points"])
		if pts.size() < 2 or maxf(absf(pts[0].x - centre.x), absf(pts[0].y - centre.y)) > reach - 20.0:
			continue
		var w := float(FOOT_HALF.get(str(t["highway"]), 1.25))
		var v := str(t.get("width", "")).to_float()
		if v >= 1.0 and v <= 12.0:
			w = v * 0.5
		ways.append({"pts": pts, "w": w, "layer": clampi(int(str(t.get("layer", "1")).to_float()), 1, 5)})
	ways = _joined(ways)
	stats["foot_mapped"] = ways.size()
	var out: Array = []
	for q: Dictionary in ways:
		var d := _foot_deck(q, net, gr, under)
		if d.is_empty():
			stats["foot_flat"] = int(stats.get("foot_flat", 0)) + 1
		else:
			out.append(d)
	stats["foot_decks"] = out.size()
	return out


## Ways that meet end to end, nothing else joining there, are one bridge.
static func _joined(ways: Array) -> Array:
	var out: Array = ways.duplicate()
	var again := true
	while again:
		again = false
		for i in out.size():
			for j in range(i + 1, out.size()):
				var a: PackedVector2Array = out[i]["pts"]
				var b: PackedVector2Array = out[j]["pts"]
				var n := 0
				for q: Dictionary in out:
					for e: Vector2 in [a[0], a[-1]]:
						if (e.distance_to(b[0]) < 0.05 or e.distance_to(b[-1]) < 0.05) \
								and (e.distance_to(q["pts"][0]) < 0.05 or e.distance_to(q["pts"][-1]) < 0.05):
							n += 1
				if n != 2:
					continue
				if a[0].distance_to(b[0]) < 0.05 or a[0].distance_to(b[-1]) < 0.05:
					a.reverse()
				if a[-1].distance_to(b[-1]) < 0.05:
					b.reverse()
				a.append_array(b.slice(1))
				out[i] = {"pts": a, "w": maxf(out[i]["w"], out[j]["w"]), "layer": maxi(out[i]["layer"], out[j]["layer"])}
				out.remove_at(j)
				again = true
				break
			if again:
				break
	return out


static func _foot_deck(q: Dictionary, net: StreetNet, gr: StreetGround, under: Array) -> Dictionary:
	var c := {"pts": q["pts"], "w": q["w"], "wt": q["w"], "bridge": true, "dead": false, "cls": "footway",
		"tags": {"layer": str(q["layer"])}, "cum": PackedFloat32Array(), "L": 0.0}
	var cum := PackedFloat32Array([0.0])
	for i in range(1, (c["pts"] as PackedVector2Array).size()):
		cum.append(cum[-1] + (c["pts"][i] as Vector2).distance_to(c["pts"][i - 1]))
	c["cum"] = cum
	c["L"] = cum[-1]
	var ln := float(c["L"])
	if ln < 2.0:
		return {}
	var dp := DeckProfile.new()
	dp.net = net
	dp.gr = gr
	dp.under = under
	var near: Array = []
	var bb := DeckProfile._box(c).grow(3.0)
	for ci in net.chains.size():
		var o: Dictionary = net.chains[ci]
		if not o["dead"] and bb.intersects(DeckProfile._box(o).grow(float(o["wt"])), true) and DeckProfile._crosses(c, o):
			near.append(ci)
	var n := maxi(3, ceili(ln / STEP) + 1)
	var ds := ln / float(n - 1)
	var pts: PackedVector2Array = c["pts"]
	var ya := _land(net, gr, pts[0])
	var yb := _land(net, gr, pts[-1])
	var y := PackedFloat32Array()
	y.resize(n)
	var gap := 0.0
	for i in n:
		y[i] = lerpf(ya, yb, float(i) / float(n - 1))
	for i in n:   # what lies below asks for height; the way up to it keeps to a walker's grade
		var p := StreetNet.point_at(c, ds * i)
		var need := maxf(dp._need(c, near, p, FOOT_DEPTH), gr.at(p.x, p.y) + 0.05 if i > 0 and i < n - 1 else -INF)
		if need > y[i]:
			for k in n:
				y[k] = maxf(y[k], need - FOOT_GRADE * maxf(absf(ds * float(k - i)) - 2.0, 0.0))
	y = StreetProfile.average(y, 1)
	for i in n:
		var p := StreetNet.point_at(c, ds * i)
		gap = maxf(gap, y[i] - gr.under(p.x, p.y))
	if gap < FOOT_MIN_GAP:
		return {}
	var out_pts := PackedVector2Array()
	var nn := PackedVector2Array()
	for i in n:
		out_pts.append(StreetNet.point_at(c, ds * i))
		nn.append(StreetNet.normal_at(c, ds * i))
	# An end left in the air comes down in steps, straight on, if the way is free.
	for en in 2:
		var add := _steps(net, gr, out_pts[0 if en == 0 else -1], (nn[0] if en == 0 else nn[-1]), y[0 if en == 0 else -1], ds,
			(out_pts[0] - out_pts[1]) if en == 0 else (out_pts[-1] - out_pts[-2]))
		if add.is_empty():
			continue
		var ap: PackedVector2Array = add[0]
		var ay: PackedFloat32Array = add[1]
		var an := PackedVector2Array()
		an.resize(ap.size())
		an.fill(nn[0] if en == 0 else nn[-1])
		if en == 0:
			ap.reverse()
			ay.reverse()
			ap.append_array(out_pts)
			an.append_array(nn)
			ay.append_array(y)
			out_pts = ap
			nn = an
			y = ay
		else:
			out_pts.append_array(ap)
			nn.append_array(an)
			y.append_array(ay)
	n = out_pts.size()
	ln = ds * float(n - 1)
	var t := PackedFloat32Array()
	t.resize(n)
	return {"pts": out_pts, "n": nn, "y": y, "t": t, "w": float(q["w"]) + 0.12, "depth": FOOT_DEPTH, "cls": "footway",
		"layer": int(q["layer"]), "L": ln, "ds": ds, "foot": true, "ab": [true, true], "ci": -1}


## [points, heights] from an end in the air down to the ground, or [] (it is down
## already, or a street is in the way).
static func _steps(net: StreetNet, gr: StreetGround, p0: Vector2, _nn: Vector2, y0: float, ds: float, way: Vector2) -> Array:
	var dir := way.normalized()
	var pts := PackedVector2Array()
	var ys := PackedFloat32Array()
	if y0 - _land(net, gr, p0) < 0.4:
		return []
	for i in range(1, 40):
		var p := p0 + dir * ds * i
		for c: Dictionary in net.chains:
			if not c["dead"] and c.has("hs"):
				var h := StreetNet.nearest(c, p)
				if not h[2] and absf(float(h[1])) < float(c["w"]) + 0.5:
					return []
		var g := gr.at(p.x, p.y)
		var y := maxf(y0 - STAIR * ds * i, g)
		pts.append(p)
		ys.append(y)
		if y <= g + 0.01:
			return [pts, ys]
	return []


## Where a footbridge lands: on a street's surface if one is there, else the ground.
static func _land(net: StreetNet, gr: StreetGround, p: Vector2) -> float:
	var y := gr.at(p.x, p.y)
	for c: Dictionary in net.chains:
		if c["dead"] or not c.has("hs"):
			continue
		var h := StreetNet.nearest(c, p)
		if not h[2] and absf(float(h[1])) < float(c["wt"]) + StreetGrader.MARGIN:
			return StreetProfile.surface(c, h[0], h[1])[0]
	return y


# ---- culverts -------------------------------------------------------------------

## [{p, dir (out along the stream), across, bed, top, w, n, d, pipe}]: one end wall each,
## two to a crossing. `streams` = TerrainLoader.city_stream_lines.
static func culverts(net: StreetNet, gr: StreetGround, streams: Array, stats: Dictionary) -> Array:
	var out: Array = []
	for st: Dictionary in streams:
		var line: PackedVector2Array = st["pts"]
		var cum := PackedFloat32Array([0.0])
		for i in range(1, line.size()):
			cum.append(cum[-1] + line[i].distance_to(line[i - 1]))
		var sc := {"pts": line, "cum": cum, "L": cum[-1]}
		var sb := DeckProfile._box(sc)
		for c: Dictionary in net.chains:
			if c["dead"] or c["bridge"] or not c.has("hs") or not sb.intersects(DeckProfile._box(c), true):
				continue
			var pts: PackedVector2Array = c["pts"]
			var last := -INF
			for i in range(1, pts.size()):
				var x := DeckProfile._cross(pts[i - 1], pts[i], line)
				if x == Vector2.INF:
					continue
				var s := float(StreetNet.nearest(sc, x)[0])
				if absf(s - last) < 1.0:
					continue
				last = s
				stats["culverts"] = int(stats.get("culverts", 0)) + 1
				var road := StreetNet.nearest(c, x)
				for way: float in [1.0, -1.0]:
					var e := _end_wall(c, sc, gr, st, s, way, float(road[0]))
					if e.is_empty():
						stats["culvert_flat"] = int(stats.get("culvert_flat", 0)) + 1
					else:
						out.append(e)
	return out


## Walks the stream away from the street to where its bank ends and stands a wall there.
static func _end_wall(c: Dictionary, sc: Dictionary, gr: StreetGround, st: Dictionary, s: float, way: float, at_road: float) -> Dictionary:
	var out := float(c["wt"]) + WALL_OUT
	var u := s
	var p := Vector2.ZERO
	var hit: Array = []
	while absf(u - s) < out * 3.0:
		u += 0.25 * way
		if u < 0.0 or u > float(sc["L"]):
			return {}
		p = StreetNet.point_at(sc, u)
		hit = StreetNet.nearest(c, p)
		if absf(float(hit[1])) >= out:
			break
	if hit.is_empty() or absf(float(hit[1])) < out:
		return {}    # it runs along the street
	var q := StreetNet.point_at(sc, clampf(u + 1.6 * way, 0.0, float(sc["L"])))
	var bed := gr.under(q.x, q.y)
	var top := float(StreetProfile.surface(c, hit[0], 0.0)[0])
	var open := top - COVER_M - bed
	if open < 0.35:
		return {}
	var pipe := float(st["bed"]) < PIPE_BED_M
	var d := clampf(open, 0.35, 1.5 if pipe else 2.4)
	var n := clampi(roundi(float(st["bed"]) / (d + 0.5)), 1, 3) if pipe else maxi(2, ceili(float(st["bed"]) / CELL_M))
	var side := signf(float(hit[1]))
	return {"p": p, "dir": StreetNet.normal_at(c, hit[0]) * side, "bed": bed, "top": top, "w": float(st["w"]) * 0.5 + 0.6,
		"n": n, "d": d, "pipe": pipe}


## {concrete: [v, n, uv], dark: [v, n, uv], faces}: every wall of a town in one mesh.
static func culvert_mesh(list: Array) -> Dictionary:
	var g := DeckBuilder.Geo.new()
	var dk := DeckBuilder.Geo.new()
	var up := Vector3.UP
	var faces := DeckBuilder.Geo.new()
	for e: Dictionary in list:
		var o := Vector3((e["dir"] as Vector2).x, 0.0, (e["dir"] as Vector2).y)
		var a := Vector3(-o.z, 0.0, o.x)
		var c := Vector3((e["p"] as Vector2).x, 0.0, (e["p"] as Vector2).y)
		var d := float(e["d"])
		var n := int(e["n"])
		var pitch := d + 0.5 if e["pipe"] else CELL_M + 0.3
		var w := maxf(float(e["w"]), pitch * float(n) * 0.5 + 0.3)
		var y1 := float(e["top"]) + 0.12
		var y0 := float(e["bed"]) - 0.6
		var face := c + o * WALL_T * 0.5
		faces.beam(c + up * y1, c + up * y0, a * w, o * WALL_T * 0.5, true)
		# Top, back and sides; the front is laid round the openings.
		g.quad(c - a * w - o * WALL_T * 0.5 + up * y1, c + a * w - o * WALL_T * 0.5 + up * y1, face + a * w + up * y1, face - a * w + up * y1, up)
		g.quad(c - a * w - o * WALL_T * 0.5 + up * y1, c + a * w - o * WALL_T * 0.5 + up * y1, c + a * w - o * WALL_T * 0.5 + up * y0, c - a * w - o * WALL_T * 0.5 + up * y0, -o)
		for sd: float in [1.0, -1.0]:
			g.quad(c + a * w * sd - o * WALL_T * 0.5 + up * y1, face + a * w * sd + up * y1, face + a * w * sd + up * y0, c + a * w * sd - o * WALL_T * 0.5 + up * y0, a * sd)
		var half := d * 0.5 if e["pipe"] else CELL_M * 0.5
		var x := -w
		for k in n:
			var m := (float(k) - float(n - 1) * 0.5) * pitch
			g.quad(face + a * x + up * y1, face + a * (m - half) + up * y1, face + a * (m - half) + up * y0, face + a * x + up * y0, o)
			x = m + half
			var sill := float(e["bed"])
			g.quad(face + a * (m - half) + up * y1, face + a * x + up * y1, face + a * x + up * (sill + d), face + a * (m - half) + up * (sill + d), o)
			g.quad(face + a * (m - half) + up * sill, face + a * x + up * sill, face + a * x + up * y0, face + a * (m - half) + up * y0, o)
			var inn := face - o * 1.0
			var ring := PackedVector2Array()
			if e["pipe"]:
				for q in 17:
					ring.append(Vector2.from_angle(TAU * float(q) / 16.0) * half)
				# The square of wall round the pipe's mouth.
				for q in 16:
					var r0 := ring[q]
					var r1 := ring[q + 1]
					var s0 := r0 / maxf(absf(r0.x), absf(r0.y)) * half
					var s1 := r1 / maxf(absf(r1.x), absf(r1.y)) * half
					var cy := up * (sill + half) + a * m + face
					g.quad(cy + a * r0.x + up * r0.y, cy + a * r1.x + up * r1.y, cy + a * s1.x + up * s1.y, cy + a * s0.x + up * s0.y, o)
			else:
				ring = PackedVector2Array([Vector2(half, half), Vector2(-half, half), Vector2(-half, -half), Vector2(half, -half), Vector2(half, half)])
			var hh := 1.0 if e["pipe"] else d / CELL_M
			for q in ring.size() - 1:
				var r0 := ring[q] * Vector2(1.0, hh)
				var r1 := ring[q + 1] * Vector2(1.0, hh)
				var cy := up * (sill + d * 0.5) + a * m
				var mid := (r0 + r1) * 0.5
				dk.quad(face + cy + a * r0.x + up * r0.y, face + cy + a * r1.x + up * r1.y, inn + cy + a * r1.x + up * r1.y, inn + cy + a * r0.x + up * r0.y, -(a * mid.x + up * mid.y))
				dk.quad(inn + cy, inn + cy + a * r0.x + up * r0.y, inn + cy + a * r1.x + up * r1.y, inn + cy, o)
		g.quad(face + a * x + up * y1, face + a * w + up * y1, face + a * w + up * y0, face + a * x + up * y0, o)
	return {"concrete": g.arrays(), "dark": dk.arrays(), "faces": PackedVector3Array(faces.v)}
