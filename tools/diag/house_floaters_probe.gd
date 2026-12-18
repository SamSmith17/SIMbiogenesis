extends RefCounted

## How far each thing in a placed house stands off the floor it belongs to
## (RunScript, read only):
##   tools\harness.ps1 -World <world> -RunScript res://tools/diag/house_floaters_probe.gd

func run(main: Node, _harness: Node) -> Dictionary:
	var layer := PlacedPropService._layer_for_main(main)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var worst := 0.0
	var n := 0
	for host_v in layer.props:
		var host: Dictionary = host_v
		var kids := PlacedPropHosts.children_of(layer, str(host.get("id", "")))
		if kids.is_empty():
			continue
		var hn := PlacedPropRuntime.find_by_prop_id(main, str(host["id"]))
		if hn == null:
			continue
		var x := float(host["x"])
		var z := float(host["z"])
		print("floaters host %s %s node_y %.3f record_frame_y %.3f live_ground %.3f grade %.3f foot %.3f" % [host["id"],
			host["model_id"], hn.global_position.y, PlacedPropHosts.record_frame(main, host).origin.y,
			TerrainSurfaceQuery.ground_height_at(main, x, z), float(loader.call("ground_without_structures", x, z)),
			PlacedPropHosts.foot_ws(host)])
		for c_v in kids:
			var c: Dictionary = c_v
			var cn := PlacedPropRuntime.find_by_prop_id(main, str(c["id"]))
			if cn == null:
				continue
			var want := hn.global_position.y + PlacedPropHosts.xf_from_array(PlacedPropHosts.link_of(c)["local"]).origin.y
			var off := cn.global_position.y - want
			n += 1
			worst = maxf(worst, absf(off))
			print("floaters   %s %s %s off %.3f (foot %.3f)" % [c["id"], c["model_id"],
				str((c.get("furniture_spec", {}) as Dictionary).get("kind", c.get("house_room", ""))), off, PlacedPropHosts.foot_ws(c)])
	print("floaters worst %.3f m over %d" % [worst, n])
	return {"ok": worst < 0.02, "n": n, "worst": worst}
