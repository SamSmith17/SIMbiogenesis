class_name StreetJunctions
extends RefCounted

## The shape of a junction (F-058 phase 3a), pure. Each arm is cut back until the
## kerb corners between neighbouring arms fit, corners are rounded (4 m on local
## streets, 8 m where both are arterials, estimates), and an arm that leaves within
## MERGE_DEG of a bigger one rides on it instead (a slip road onto a motorway).
## A ring that comes out crossed is tried again with square corners, then with the
## mouths narrowed; what is still crossed falls back to its convex hull, and every
## fallback is counted.

const MERGE_DEG := 20.0
## An arm gives up at most this share of its length to one junction.
const CUT_SHARE := 0.4
const R_LOCAL := 4.0
const R_ARTERIAL := 8.0


## Where arm (chain, end) runs from: [its first point, the way it leaves].
static func arm(net: StreetNet, a: Array, at: float = 7.0) -> Array:
	var c: Dictionary = net.chains[a[0]]
	var p := StreetNet.point_at(c, 0.0 if a[1] == 0 else float(c["L"]))
	var d := minf(at, float(c["L"]) * 0.5)
	var q := StreetNet.point_at(c, d if a[1] == 0 else float(c["L"]) - d)
	return [p, (q - p).normalized()]


## The arms in order round the junction, each with the length it gives up (t) and
## the kerb corner between it and the next. `dry`: measure only, mark nothing.
static func arms(net: StreetNet, cl: Dictionary, dry: bool) -> Array:
	var list: Array = []
	for a: Array in cl["arms"]:
		var ar := arm(net, a)
		if (ar[1] as Vector2).length_squared() < 0.5:
			continue
		var ch: Dictionary = net.chains[a[0]]
		list.append({"a": a, "p": ar[0], "d": ar[1], "w": ch["wt"], "rank": ch["rank"], "t": 1.5,
			"ang": (ar[1] as Vector2).angle(),
			"at": ((ar[0] as Vector2) + (ar[1] as Vector2) * 14.0 - (cl["c"] as Vector2)).angle()})
	list.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return x["at"] < y["at"])
	var again := true
	while again and list.size() > 2:
		again = false
		for i in list.size():
			var j := (i + 1) % list.size()
			var x: Dictionary = list[i]
			var y: Dictionary = list[j]
			var th := fposmod(float(y["ang"]) - float(x["ang"]), TAU)
			if th < deg_to_rad(MERGE_DEG) and _overlap(x, y):
				var small := i if [x["rank"], x["w"]] < [y["rank"], y["w"]] else j
				var big := j if small == i else i
				var sa: Array = list[small]["a"]
				if not dry:
					net.chains[sa[0]]["ride_a" if sa[1] == 0 else "ride_b"] = int(list[big]["a"][0])
					net.stats["merges"] = int(net.stats.get("merges", 0)) + 1
				list.remove_at(small)
				again = true
				break
	var n := list.size()
	var corners: Array = []
	for i in n:
		var x: Dictionary = list[i]
		var y: Dictionary = list[(i + 1) % n]
		var dx: Vector2 = x["d"]
		var dy: Vector2 = y["d"]
		var th := fposmod(float(y["ang"]) - float(x["ang"]), TAU)
		corners.append(null)
		if n < 2 or th > PI - 0.12 or th < 1e-3 or (th < deg_to_rad(MERGE_DEG) and not _overlap(x, y)):
			continue
		# Arm i's edge on its counter-clockwise side, arm i+1's on its clockwise side.
		var pa: Vector2 = x["p"] + dx.orthogonal() * -float(x["w"])
		var pb: Vector2 = y["p"] + dy.orthogonal() * float(y["w"])
		var det := dx.cross(dy)
		if absf(det) < 1e-4:
			continue
		var s := (pb - pa).cross(dy) / det
		var u := (pb - pa).cross(dx) / det
		var r := R_ARTERIAL if mini(x["rank"], y["rank"]) >= 4 else R_LOCAL
		var rt := minf(r / tan(th * 0.5), r * 1.5)
		x["t"] = maxf(x["t"], s + rt)
		y["t"] = maxf(y["t"], u + rt)
		corners[i] = pa + dx * s
	for i in n:
		list[i]["corner"] = corners[i]
	return list


## Two arms leaving the same way lie on each other (a slip road), rather than run
## side by side (the two carriageways of one street).
static func _overlap(x: Dictionary, y: Dictionary) -> bool:
	var d := ((x["d"] as Vector2) + (y["d"] as Vector2)).normalized()
	var a: Vector2 = x["p"] + (x["d"] as Vector2) * 4.0
	var b: Vector2 = y["p"] + (y["d"] as Vector2) * 4.0
	return absf((a - b).cross(d)) < (float(x["w"]) + float(y["w"])) * 0.8


## Cut the arms back, build the ring and its triangles into `cl` (poly, tri), and
## tell each arm's chain where it now starts.
static func shape(net: StreetNet, cl: Dictionary) -> void:
	var list := arms(net, cl, false)
	net.stats["junctions"] = int(net.stats.get("junctions", 0)) + 1
	var n := list.size()
	for x: Dictionary in list:
		var c: Dictionary = net.chains[x["a"][0]]
		var cap := float(c["L"]) * CUT_SHARE
		if x["t"] > cap:
			x["t"] = cap
			x["capped"] = true
	for x: Dictionary in list:
		var c: Dictionary = net.chains[x["a"][0]]
		var at := float(x["t"]) if x["a"][1] == 0 else float(c["L"]) - float(x["t"])
		var p := StreetNet.point_at(c, at)
		var nn := StreetNet.normal_at(c, at) * (1.0 if x["a"][1] == 0 else -1.0)
		x["pr"] = p + nn * float(x["w"])
		x["pl"] = p - nn * float(x["w"])
		c["ca" if x["a"][1] == 0 else "cb"] = x["t"]
	var clean := PackedVector2Array()
	var ok := false
	for attempt in 3:
		clean = ring(list, attempt)
		ok = clean.size() >= 3 and is_simple(clean)
		if ok:
			break
	var tri := Geometry2D.triangulate_polygon(clean) if ok else PackedInt32Array()
	if tri.is_empty():
		net.stats["fallbacks"] = int(net.stats.get("fallbacks", 0)) + 1
		var why := "%d arms, %s%s" % [n, "merged, " if int(cl["span"]) > 1 else "",
			"too short" if list.any(func(x: Dictionary) -> bool: return x.get("capped", false)) else ("crossed" if not ok else "no triangles")]
		if not net.stats.has("why"):
			net.stats["why"] = {}
		net.stats["why"][why] = int(net.stats["why"].get(why, 0)) + 1
		cl["fallback"] = true
		if clean.size() >= 3:
			clean = Geometry2D.convex_hull(clean)
			clean.remove_at(clean.size() - 1)
			tri = Geometry2D.triangulate_polygon(clean)
	if tri.is_empty():
		net.stats["lost"] = int(net.stats.get("lost", 0)) + 1
		return
	cl["poly"] = clean
	cl["tri"] = tri
	for x: Dictionary in list:
		net.chains[x["a"][0]]["poly_a" if x["a"][1] == 0 else "poly_b"] = true
		net.chains[x["a"][0]]["cl_a" if x["a"][1] == 0 else "cl_b"] = cl


## The junction's outline. Attempt 0 rounds every kerb corner; 1 rounds none;
## 2 also pulls each arm's mouth in toward its centre line.
static func ring(list: Array, attempt: int) -> PackedVector2Array:
	var n := list.size()
	var r := PackedVector2Array()
	for i in n:
		var x: Dictionary = list[i]
		var y: Dictionary = list[(i + 1) % n]
		var pr: Vector2 = x["pr"]
		var pl: Vector2 = x["pl"]
		if attempt == 2:
			var mid := pr.lerp(pl, 0.5)
			pr = mid.lerp(pr, 0.6)
			pl = mid.lerp(pl, 0.6)
		r.append(pr)
		r.append(pl)
		if attempt == 0 and x["corner"] != null and not x.get("capped", false) and not y.get("capped", false):
			for k in range(1, 5):
				var f := k / 5.0
				r.append((x["pl"] as Vector2).lerp(x["corner"], f).lerp((x["corner"] as Vector2).lerp(y["pr"], f), f))
	var clean := PackedVector2Array()
	for p in r:
		if clean.is_empty() or clean[clean.size() - 1].distance_to(p) > 0.02:
			clean.append(p)
	while clean.size() > 2 and clean[0].distance_to(clean[clean.size() - 1]) <= 0.02:
		clean.remove_at(clean.size() - 1)
	return clean


static func is_simple(p: PackedVector2Array) -> bool:
	var n := p.size()
	for i in n:
		var a := p[i]
		var b := p[(i + 1) % n]
		for j in range(i + 2, n):
			if i == 0 and j == n - 1:
				continue
			if Geometry2D.segment_intersects_segment(a, b, p[j], p[(j + 1) % n]) != null:
				return false
	return true
