extends RefCounted

## Reference match pass 6 (F-057): the hillside house's detached garage stood at the
## house's lower ground level, which on this slope is under the hill behind the house.
## It gets a floor height of its own, read from the ground before its door (what the
## House designer's garage card -> "Set it on the ground" does), and the ground is made
## level under it.
##
##   dry run (sandbox):  tools\harness.ps1 -World w6b24f99c4545 -RunScript res://tools/fixes/house_hillside_pass6.gd -Label house_pass6_dry -Timeout 900
##   keep it:            the same with -Persist (only with the game closed)
## Safe to run again: a garage that already has its own floor height is left alone.

const PROP_ID := "prop_1797585446_344624"


func run(main: Node, _harness: Node) -> Dictionary:
	var res: Dictionary = await apply(main, true)
	print("house_hillside_pass6: %s (%s)" % ["PASS" if bool(res.get("ok", false)) else "FAIL", str(res.get("note", ""))])
	return res


func apply(main: Node, save: bool) -> Dictionary:
	var live: Variant = PlacedPropService.get_prop_record(main, PROP_ID)
	if not live is Dictionary or (live as Dictionary).is_empty():
		return {"ok": false, "note": "the house is not in this world"}
	var rec: Dictionary = (live as Dictionary).duplicate(true)
	var spec: Dictionary = rec.get("building_spec", {})
	if not HouseSync.has_plan(spec):
		return {"ok": false, "note": "the house has no floor plan"}
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader == null:
		return {"ok": false, "note": "no terrain"}
	var doc: Dictionary = spec["plan"]
	var notes: Array = []
	for o: Dictionary in HouseGarage.garages(doc):
		if bool(o.get("attached", false)) or HouseGarage.has_own_floor(o):
			continue
		var fr := HouseGarage.frame(o)
		var at := HouseGeo.bounds(HouseOutdoor.poly_of(o)).get_center()
		if not fr.is_empty():
			at = ((fr["p0"] as Vector2) + (fr["p1"] as Vector2)) * 0.5 + (fr["out"] as Vector2) * 0.6
		var g := ground_over_floor(loader, rec, spec, at)
		o["floor_m"] = snappedf(g + HouseGarage.DETACHED_RISE, 0.01)
		HouseGarage.refresh(doc, str(o["id"]), false)
		notes.append("garage floor %.2f m over the house floor" % float(o["floor_m"]))
	var tree := main.get_tree()
	if not notes.is_empty():
		PlacedPropService.update_prop_record(main, PROP_ID, {"building_spec": spec.duplicate(true)}, true)
		HouseSpaces.sync(main, PROP_ID, doc)
	for _i in 6:
		await tree.process_frame
	if save and not notes.is_empty():
		WorldSession.save_now(main)
	return {"ok": true, "note": "already done" if notes.is_empty() else "; ".join(notes), "changed": not notes.is_empty()}


## The ground at a plan point, over the house's lower floor (the designer's own rule).
static func ground_over_floor(loader: Node, rec: Dictionary, spec: Dictionary, p: Vector2) -> float:
	var o := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	var w := StructureEarthworks.to_world(p, o, float(rec.get("yaw", 0.0)))
	var grade := float(loader.call("ground_without_structures", o.x, o.y))
	var floor_y := grade + float(rec.get("y_offset", 0.0)) + HouseInteriorBuilder.house_lift_m(spec)
	if HouseSite.has_hillside(spec):
		floor_y -= float(HouseSite.resolve(spec.get(HouseSite.KEY)).get("sink_m", 0.0))
	return float(loader.call("ground_without_structures", w.x, w.y)) - floor_y
