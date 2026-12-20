extends RefCounted

## What a placed house is drawn with: every mesh under the prop, its surfaces and their materials
## (shader path or StandardMaterial3D colours), and every light. Read-only.
##   tools\harness.ps1 -World <world> -RunScript res://tools/diag/house_material_probe.gd
## Env HMP_PROP = the prop id (default: the first parametric building).


func run(main: Node, _harness: Node) -> Dictionary:
	var pid := OS.get_environment("HMP_PROP")
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if pid == "" and loader != null:
		for rec: Dictionary in loader.call("placed_prop_records"):
			if rec.has("building_spec"):
				pid = str(rec.get("id", ""))
				break
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	if prop == null:
		print("matprobe FAIL: no prop %s" % pid)
		return {"ok": false}
	var seen := {}
	for n in prop.find_children("*", "", true, false):
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh == null:
				continue
			for s in mi.mesh.get_surface_count():
				var m: Material = mi.get_active_material(s)
				var d := "none"
				if m is ShaderMaterial and (m as ShaderMaterial).shader != null:
					d = (m as ShaderMaterial).shader.resource_path
				elif m is StandardMaterial3D:
					var sm := m as StandardMaterial3D
					d = "Standard albedo %s rough %.2f metal %.2f transp %d tex %s" % [str(sm.albedo_color), sm.roughness, sm.metallic, sm.transparency, str(sm.albedo_texture != null)]
				var key := "%s | %s" % [str(prop.get_path_to(mi)).get_slice("/", 0) + "/…/" + str(mi.name), d]
				seen[key] = int(seen.get(key, 0)) + 1
		elif n is Light3D:
			var key2 := "light %s energy %.2f visible %s" % [n.get_class(), (n as Light3D).light_energy, str((n as Light3D).visible)]
			seen[key2] = int(seen.get(key2, 0)) + 1
	var keys := seen.keys()
	keys.sort()
	for k: String in keys:
		print("matprobe %3d x %s" % [int(seen[k]), k])
	print("matprobe PASS")
	return {"ok": true}
