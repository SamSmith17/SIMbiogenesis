class_name GridPlace
extends RefCounted
## Which country a spot is in, from the world outlines the location picker ships
## (F-058 slice 6, for a worker). Coarse outlines: a spot just off the coast takes the
## nearest country within about 100 km.

const PATH := "res://scenes/ui/location_picker/data/countries-110m.json"
const COAST_DEG := 1.0


## ISO 3166 number, -1 when none.
static func country_at(lat: float, lon: float) -> int:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if not (d is Dictionary) or not (d as Dictionary).has("arcs"):
		return -1
	var sc: Array = d["transform"]["scale"]
	var tr: Array = d["transform"]["translate"]
	var arcs: Array = []
	for a: Array in d["arcs"]:
		var x := 0.0
		var y := 0.0
		var pts := PackedVector2Array()
		for q: Array in a:
			x += float(q[0])
			y += float(q[1])
			pts.append(Vector2(x * float(sc[0]) + float(tr[0]), y * float(sc[1]) + float(tr[1])))
		arcs.append(pts)
	var p := Vector2(lon, lat)
	var near := -1
	var nd := COAST_DEG
	for g: Dictionary in d["objects"]["countries"]["geometries"]:
		var id := str(g.get("id", "-1")).to_int()
		var polys: Array = [g["arcs"]] if g["type"] == "Polygon" else (g["arcs"] if g["type"] == "MultiPolygon" else [])
		for poly: Array in polys:
			var ring := PackedVector2Array()
			for si: Variant in poly[0]:
				var i := int(si)
				var seg: PackedVector2Array = (arcs[i if i >= 0 else ~i] as PackedVector2Array).duplicate()
				if i < 0:
					seg.reverse()
				ring.append_array(seg if ring.is_empty() else seg.slice(1))
			if Geometry2D.is_point_in_polygon(p, ring):
				return id
			for i in ring.size() - 1:
				var c := Geometry2D.get_closest_point_to_segment(p, ring[i], ring[i + 1])
				var e := Vector2((c.x - p.x) * cos(deg_to_rad(lat)), c.y - p.y).length()
				if e < nd:
					nd = e
					near = id
	return near
