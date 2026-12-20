## Hedges laid along a line. A hedge is a row of ordinary planted records, one
## per HEDGE_SECTION_M of its length, each turned along the line and stretched
## a little ("sx") so the sections divide the run exactly. Selecting, tuning,
## deleting and saving a section is the same as for any other plant.
class_name VegHedge
extends RefCounted


## Records {x, z, yaw, scale, sx} along `pts` (world x, z). `closed` joins the
## last point to the first. Every straight piece gets whole sections of its own,
## so a corner stays a corner.
static func sections(pts: PackedVector2Array, closed: bool, scale: float = 1.0) -> Array:
	var out: Array = []
	var line := tidy(pts, closed)
	var n := line.size()
	if n < 2:
		return out
	var step := VegShrubBuilder.HEDGE_SECTION_M
	for i in (n if closed and n > 2 else n - 1):
		var a := line[i]
		var b := line[(i + 1) % n]
		var length := a.distance_to(b)
		if length < 0.4:
			continue
		var dir := (b - a) / length
		var count := maxi(1, roundi(length / step))
		var each := length / float(count)
		# A turn about +Y by yaw sends +X to (cos yaw, -sin yaw) in (x, z).
		var yaw := atan2(-dir.y, dir.x)
		for k in count:
			var p := a + dir * each * (float(k) + 0.5)
			out.append({"x": p.x, "z": p.y, "yaw": yaw, "scale": scale,
				"sx": clampf(each / step, 0.4, 1.6)})
	return out


## The line without the wobble of a hand: points nearer than `min_m` merged, and
## points that lie within `slack_m` of a straight line dropped. Short pieces
## would otherwise each become a squashed section.
static func tidy(pts: PackedVector2Array, closed: bool, min_m: float = 1.2,
		slack_m: float = 0.25) -> PackedVector2Array:
	var p := PackedVector2Array()
	for q in pts:
		if p.is_empty() or p[p.size() - 1].distance_to(q) >= min_m:
			p.append(q)
	if p.size() >= 1 and pts.size() >= 2 and not closed:
		# The far end is where the player put it.
		var last := pts[pts.size() - 1]
		if p.size() > 1 and p[p.size() - 1].distance_to(last) < min_m:
			p[p.size() - 1] = last
		elif p[p.size() - 1] != last:
			p.append(last)
	if closed and p.size() > 2 and p[0].distance_to(p[p.size() - 1]) < min_m:
		p.remove_at(p.size() - 1)
	if p.size() < 3:
		return p
	return _rdp(p, slack_m)


static func _rdp(p: PackedVector2Array, slack: float) -> PackedVector2Array:
	if p.size() < 3:
		return p
	var a := p[0]
	var b := p[p.size() - 1]
	var worst := -1.0
	var at := 0
	for i in range(1, p.size() - 1):
		var q := Geometry2D.get_closest_point_to_segment(p[i], a, b)
		var d := q.distance_to(p[i])
		if d > worst:
			worst = d
			at = i
	if worst <= slack:
		return PackedVector2Array([a, b])
	var left := _rdp(p.slice(0, at + 1), slack)
	var right := _rdp(p.slice(at), slack)
	left.remove_at(left.size() - 1)
	left.append_array(right)
	return left


## Length of the run in metres.
static func length_m(pts: PackedVector2Array, closed: bool) -> float:
	var t := 0.0
	for i in range(1, pts.size()):
		t += pts[i - 1].distance_to(pts[i])
	if closed and pts.size() > 2:
		t += pts[pts.size() - 1].distance_to(pts[0])
	return t
