extends RefCounted

## What is drawn in a world, by where it hangs in the tree (RunScript, read only):
##   tools\harness.ps1 -World <world> -RunScript res://tools/diag/geometry_census_probe.gd

func run(main: Node, _harness: Node) -> Dictionary:
	var by := {}
	for v in main.find_children("*", "GeometryInstance3D", true, false):
		var g: GeometryInstance3D = v
		var p := main.get_path_to(g)
		var key := g.get_class()
		for i in mini(p.get_name_count() - 1, 3):
			key += "/" + str(p.get_name(i)).rstrip("0123456789").left(28)
		if p.get_name_count() <= 2:
			key += "/" + str(g.name)
		var e: Dictionary = by.get(key, {"n": 0, "vis": 0, "layers": {}, "eg": ""})
		e["n"] += 1
		if g.is_visible_in_tree():
			e["vis"] += 1
		e["layers"][g.layers] = true
		e["eg"] = str(p).right(80)
		by[key] = e
	var keys := by.keys()
	keys.sort()
	for k in keys:
		print("census %s n=%d vis=%d layers=%s eg=%s" % [k, by[k]["n"], by[k]["vis"], by[k]["layers"].keys(), by[k]["eg"]])
	return {"ok": true, "passed": 1, "failed": 0}
