extends RefCounted

## Puts the mapped solar array on the hillside house's roof onto the system graph (F-057):
## what the House designer's Look -> Roof solar -> "Add to the system graph" button does.
##
##   dry run (sandbox):  tools\harness.ps1 -World w6b24f99c4545 -RunScript res://tools/fixes/house_roof_solar_to_graph.gd -Label roof_solar_dry -Timeout 900
##   keep it:            the same with -Persist (only with the game closed)
## Safe to run again: an array already on the graph is replaced by tag, never doubled.

const PROP_ID := "prop_1797585446_344624"


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader == null:
		print("house_roof_solar_to_graph: FAIL (no terrain loader)")
		return {"ok": false}
	var on: Array = []
	for _i in 60:
		on = loader.call("solar_arrays_on_house", PROP_ID)
		if not on.is_empty():
			break
		for _k in 20:
			await tree.process_frame
	if on.is_empty():
		print("house_roof_solar_to_graph: FAIL (no array on the house's roof)")
		return {"ok": false}
	var gv := ServiceLocator.graph()
	var before := _panel_w(gv)
	var added := 0
	var notes: Array = []
	for i: int in on:
		var info: Dictionary = loader.call("get_solar_array_info", i)
		if bool(loader.call("add_solar_array_to_graph", i)):
			added += 1
		notes.append("%d panels, %.2f kW, tilt %.0f, facing %.0f" % [int(info.get("panel_count", 0)),
			float(info.get("capacity_kw", 0.0)), float(info.get("tilt", 0.0)), float(info.get("azimuth", 0.0))])
	for _k in 40:
		await tree.process_frame
	var after := _panel_w(gv)
	var ok := added > 0 and after > before
	print("house_roof_solar_to_graph: %s (added %d: %s; graph PV %.0f W -> %.0f W)" % [
		"PASS" if ok else "FAIL", added, "; ".join(notes), before, after])
	return {"ok": ok, "added": added}


## Peak watts of every panel on the graph, groups included.
func _panel_w(gv: Node) -> float:
	if gv == null or gv.get("model") == null:
		return 0.0
	var total := 0.0
	for it: Variant in GraphNesting.walk_items(gv.get("model"), "root"):
		if it is Dictionary and str((it as Dictionary).get("type", "")) == "panel":
			var sp: Dictionary = (it as Dictionary).get("specs", {})
			total += float(sp.get("wmp", sp.get("watts", 0.0))) * float(maxi(int(sp.get("panel_count", 1)), 1))
	return total
