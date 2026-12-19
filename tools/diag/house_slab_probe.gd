extends RefCounted
## What is drawn inside a box of a placed house (house frame)? One line per
## node / surface / facing, with the triangles' bounds. Env HSP_BOX =
## "x0,x1,y0,y1,z0,z1", HSP_ID = prop id, HSP_TRIS=1 lists each triangle.
const PROP_ID := "prop_1797585446_344624"

func run(main: Node, _harness: Node) -> Dictionary:
	for _i in 20:
		await main.get_tree().process_frame
	var id := OS.get_environment("HSP_ID")
	if id.is_empty():
		id = PROP_ID
	var b := OS.get_environment("HSP_BOX").split_floats(",")
	if b.size() < 6:
		b = PackedFloat64Array([6.0, 8.0, 5.0, 7.6, 2.8, 6.6])
	var each := OS.get_environment("HSP_TRIS") == "1"
	var prop := PlacedPropRuntime.find_by_prop_id(main, id)
	var root := prop.find_child("ModelRoot", true, false) as Node3D
	for mi: Node in prop.find_children("*", "MeshInstance3D", true, false):
		var m := (mi as MeshInstance3D).mesh
		if m == null or not (mi as MeshInstance3D).is_visible_in_tree():
			continue
		var rel: Transform3D = root.global_transform.affine_inverse() * (mi as MeshInstance3D).global_transform
		for s in m.get_surface_count():
			var arr := m.surface_get_arrays(s)
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var cnt := idx.size() if not idx.is_empty() else vs.size()
			var groups := {}
			for t in range(0, cnt - 2, 3):
				var tri: Array = []
				for k in 3:
					tri.append(rel * vs[idx[t + k] if not idx.is_empty() else t + k])
				var c: Vector3 = (tri[0] + tri[1] + tri[2]) / 3.0
				if c.x < b[0] or c.x > b[1] or c.y < b[2] or c.y > b[3] or c.z < b[4] or c.z > b[5]:
					continue
				var nr: Vector3 = (tri[1] - tri[0]).cross(tri[2] - tri[0]).normalized()
				var face := "up" if absf(nr.y) > 0.5 else ("x" if absf(nr.x) > absf(nr.z) else "z")
				var g: Array = groups.get(face, [0, Vector3(INF, INF, INF), -Vector3(INF, INF, INF)])
				g[0] = int(g[0]) + 1
				for v: Vector3 in tri:
					g[1] = Vector3(minf(g[1].x, v.x), minf(g[1].y, v.y), minf(g[1].z, v.z))
					g[2] = Vector3(maxf(g[2].x, v.x), maxf(g[2].y, v.y), maxf(g[2].z, v.z))
				groups[face] = g
				if each:
					print("hsp tri %s s%d %s (%.2f %.2f %.2f) (%.2f %.2f %.2f) (%.2f %.2f %.2f)" % [mi.name, s, face,
						tri[0].x, tri[0].y, tri[0].z, tri[1].x, tri[1].y, tri[1].z, tri[2].x, tri[2].y, tri[2].z])
			for face: String in groups:
				var g: Array = groups[face]
				print("hsp %s s%d %s n=%d  %.2f..%.2f  y %.2f..%.2f  z %.2f..%.2f" % [mi.name, s, face, g[0],
					g[1].x, g[2].x, g[1].y, g[2].y, g[1].z, g[2].z])
	return {"ok": true}
