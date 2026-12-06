class_name HouseDemo
extends RefCounted

## A small furnished house with its services, built straight from the data (no
## clicking), for the tour stop and the systems check: a 10 x 8 m cottage on a
## crawl space with four rooms, a panel, three outlets, a light, a switch and
## one 15 A circuit, a water entry, a tap, a floor drain and the stack, with the
## water and drain runs drawn. Not used by the game itself.

static func _rect(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


## The plan document: walls, four rooms, the fixtures and the circuit.
static func doc() -> Dictionary:
	var d := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(d, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, 0), Vector2(4.9, 0), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(-4.9, 0), Vector2(0, 0), {"t": 0.12})
	HousePlan.tag_room(plan, Vector2(-2.5, 2.0), "Living", "living")
	HousePlan.tag_room(plan, Vector2(-2.5, -2.0), "Office", "office")
	HousePlan.tag_room(plan, Vector2(2.5, -2.0), "Kitchen", "kitchen")
	HousePlan.tag_room(plan, Vector2(2.5, 2.0), "Bedroom", "bedroom")
	d = HouseDoc.normalize(d)
	for spec: Array in [["panel", Vector2(4.7, -2.0)], ["outlet", Vector2(-4.7, 2.0)], ["outlet", Vector2(-4.7, 3.0)],
			["outlet", Vector2(-2.5, 3.7)], ["light", Vector2(-2.5, 1.2)], ["switch", Vector2(-0.2, 2.6)],
			["entry", Vector2(-4.7, -3.2)], ["tap", Vector2(-4.7, -1.2)], ["drain", Vector2(-3.0, -2.2)],
			["stack", Vector2(-0.2, -3.2)]]:
		HouseFixtures.add(d, 0, str(spec[0]), spec[1] as Vector2)
	return d


## Finds a fixture id of `kind` (the `nth` one).
static func fid(d: Dictionary, kind: String, nth: int = 0) -> String:
	var found := HouseFixtures.of_kind(d, kind)
	if nth >= found.size():
		return ""
	return str((found[nth]["fx"] as Dictionary)["id"])


## Places the house at (x, z) and gives it its services. -> {prop_id, doc}.
static func place(main: Node, x: float, z: float) -> Dictionary:
	var d := doc()
	var panel := fid(d, "panel")
	var members: Array = []
	for k in ["outlet", "light", "switch"]:
		for e: Dictionary in HouseFixtures.of_kind(d, k):
			members.append(str((e["fx"] as Dictionary)["id"]))
	HouseFixtures.add_circuit(d, panel, members)
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), d)
	spec["foundation"] = "stem"
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec, "collision_enabled": true}}, x, z, 0.0)
	if pid.is_empty():
		return {}
	HouseServices.sync(main, pid, d)
	HouseServices.add_run(main, pid, d, fid(d, "entry"), fid(d, "tap"))
	HouseServices.add_run(main, pid, d, fid(d, "drain"), fid(d, "stack"))
	return {"prop_id": pid, "doc": d}
