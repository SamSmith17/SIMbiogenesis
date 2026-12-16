extends RefCounted

## Watches the merged street mesh (BuildingMeshes) for 120 s with nothing
## placed and prints each time its mesh object changes. Tells a check whether
## the street is rebuilt on its own after a load (late imagery, a re-drape).
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/diag/street_mesh_watch.gd -Label street_watch


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var last := RID()
	var t0 := Time.get_ticks_msec()
	var changes := 0
	while Time.get_ticks_msec() - t0 < 120000:
		var street := main.find_child("BuildingMeshes", true, false) as MeshInstance3D
		var rid := street.mesh.get_rid() if street != null and street.mesh != null else RID()
		if rid != last:
			var verts := 0
			if street != null and street.mesh != null:
				for s in street.mesh.get_surface_count():
					verts += (street.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			print("streetwatch: %.1f s mesh %s, %d vertices" % [float(Time.get_ticks_msec() - t0) / 1000.0, str(rid), verts])
			if last.is_valid():
				changes += 1
			last = rid
		await tree.create_timer(0.5).timeout
	print("streetwatch: %d rebuild(s) in 120 s with nothing placed" % changes)
	return {"ok": true}
